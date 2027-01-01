#!/usr/bin/env bash
# Bake mainline-specific user-space fixes into an iNextOS rootfs mount.
# Usage: fix-mainline-rootfs.sh <rootfs-mount-dir>
set -euo pipefail
MNT=${1:?usage: fix-mainline-rootfs.sh <rootfs-mount-dir>}

mask_unit() {
    local u=$1
    find "$MNT/etc/systemd/system" -type l -path '*.wants/*' -name "$u" -delete 2>/dev/null || true
    find "$MNT/etc/systemd/system" -type l -path '*.requires/*' -name "$u" -delete 2>/dev/null || true
    mkdir -p "$MNT/etc/systemd/system"
    ln -sfn /dev/null "$MNT/etc/systemd/system/$u"
}

# 1) Disable units that need hardware/features not present on IPQ6018 mainline.
#    Keep NFS, strongSwan, ModemManager, USB serial and roceos-vision (CPU ONNX).
for u in roceos-ai.service serial-getty@ttyFIQ0.service console-setup.service \
         alsa-restore.service alsa-state.service alsa-utils.service; do
    mask_unit "$u"
done

# 2) No sound hardware: remove ALSA udev rule that triggers GOTO label errors.
rm -f "$MNT/usr/lib/udev/rules.d/90-alsa-restore.rules" \
      "$MNT/etc/udev/rules.d/90-alsa-restore.rules"

# 3) WiFi AP interface rejects power_save ioctl; make the rule non-fatal.
mkdir -p "$MNT/etc/udev/rules.d"
cat > "$MNT/etc/udev/rules.d/10-wifi-disable-powermanagement.rules" <<'EOF'
# AP-mode wlan* may reject power_save; ignore errors on IPQ6018 mainline.
KERNEL=="wlan*", ACTION=="add", RUN+="/bin/sh -c '/sbin/iw dev %k set power_save off 2>/dev/null || true'"
EOF

# 4) Bind MiniDLNA to br-lan1 instead of a not-yet-created docker0.
if [ -f "$MNT/etc/minidlna.conf" ]; then
    sed -i '/^[[:space:]]*network_interface=/d' "$MNT/etc/minidlna.conf"
    echo 'network_interface=br-lan1' >> "$MNT/etc/minidlna.conf"
fi

# 5) IPQ6018 has no Rockchip VPU. Hide rkmpp probes from RoceOS so it selects
#    the software FFmpeg path instead of spawning MPP failures.
rm -f "$MNT/usr/local/bin/ffmpeg"
cat > "$MNT/usr/local/bin/ffmpeg" <<'EOF'
#!/bin/sh
# IPQ6018 has no Rockchip MPP VPU: hide rkmpp from capability probes and
# make explicit rkmpp requests fail cleanly so RoceOS selects software FFmpeg.
filter=0
for a in "$@"; do
    case "$a" in
        *rkmpp*) exit 1 ;;
        -encoders|-decoders|-codecs|-hwaccels) filter=1 ;;
    esac
done
if [ "$filter" = 1 ]; then
    out=$(/usr/lib/jellyfin-ffmpeg/ffmpeg "$@" 2>&1)
    rc=$?
    printf '%s\n' "$out" | { grep -v 'rkmpp' || true; }
    exit "$rc"
fi
exec /usr/lib/jellyfin-ffmpeg/ffmpeg "$@"
EOF
chmod 755 "$MNT/usr/local/bin/ffmpeg"
ln -sfn /usr/local/bin/ffmpeg "$MNT/usr/bin/ffmpeg"

# 6) iNextOS API returns tx_rate/rx_rate in 100 kbps units, but its RouterApp
#    frontend appends " Mbps" directly (displaying 10x the real link rate).
#    Patch the bundled assets; tolerate future upstream versions changing hashes.
python3 - "$MNT" <<'PY'
import glob, os, re, sys

root = sys.argv[1]
pat = re.compile(rb'([A-Za-z_$][\w$]*)\.(tx_rate|rx_rate)," Mbps"')
for path in glob.glob(os.path.join(root, "opt/roceos/www/assets/RouterApp-*.js")):
    with open(path, "rb") as f:
        data = f.read()
    fixed, count = pat.subn(
        rb'(Number(\1.\2)/10).toFixed(1)," Mbps"', data
    )
    if count:
        with open(path, "wb") as f:
            f.write(fixed)
        print(f"  patched WiFi rate display: {os.path.basename(path)} ({count} replacements)")
PY

echo "mainline rootfs fixes applied:"
echo "  masked: roceos-ai, serial-getty@ttyFIQ0, console-setup, alsa-*"
echo "  minidlna network_interface=br-lan1"
echo "  ffmpeg wrapper disables rkmpp probes"
