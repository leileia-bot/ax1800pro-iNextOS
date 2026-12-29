#!/bin/bash
# AX1800 Pro 主线 iNextOS 启动噪声修复脚本（可重复执行，不重启设备）。
# 与构建期 scripts/fix-mainline-rootfs.sh 保持一致：
#   - 仅禁用无硬件/不兼容单元：roceos-ai(RK3588 NPU)、serial-getty@ttyFIQ0、
#     console-setup、alsa-*；保留 NFS、strongSwan、ModemManager、USB serial、roceos-vision、accel-ppp
#   - 删除 ALSA udev 规则、wlan power_save 规则容错、minidlna 绑定 br-lan1
#   - ffmpeg 包装器拦截/隐藏 rkmpp 探测，RoceOS 走软件 FFmpeg
set -u

log() { echo "[fix] $*"; }

mask_unit() {
  local u="$1"
  systemctl disable --now "$u" >/dev/null 2>&1 || true
  systemctl mask "$u" >/dev/null 2>&1 || true
  log "masked $u"
}

echo "== 1. 屏蔽无硬件/不兼容单元（保留 NFS/strongSwan/4G）=="
for u in roceos-ai.service serial-getty@ttyFIQ0.service console-setup.service \
         alsa-restore.service alsa-state.service alsa-utils.service; do
  mask_unit "$u"
done

echo "== 2. udev 修复 =="
rm -f /usr/lib/udev/rules.d/90-alsa-restore.rules /etc/udev/rules.d/90-alsa-restore.rules
cat > /etc/udev/rules.d/10-wifi-disable-powermanagement.rules <<'EOF'
# AP-mode wlan* may reject power_save; ignore errors on IPQ6018 mainline.
KERNEL=="wlan*", ACTION=="add", RUN+="/bin/sh -c '/sbin/iw dev %k set power_save off 2>/dev/null || true'"
EOF
udevadm control --reload 2>/dev/null || true

echo "== 3. minidlna 只绑定 br-lan1 =="
if [ -f /etc/minidlna.conf ]; then
  sed -i '/^[[:space:]]*network_interface=/d' /etc/minidlna.conf
  echo 'network_interface=br-lan1' >> /etc/minidlna.conf
  systemctl try-restart minidlna >/dev/null 2>&1 || true
  log "minidlna bound to br-lan1"
fi

echo "== 4. ffmpeg rkmpp 探测包装 =="
rm -f /usr/local/bin/ffmpeg
cat > /usr/local/bin/ffmpeg <<'EOF'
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
chmod 755 /usr/local/bin/ffmpeg
ln -sfn /usr/local/bin/ffmpeg /usr/bin/ffmpeg

echo "== 5. timedatectl 时区轮询包装 =="
cat > /usr/local/sbin/timedatectl <<'EOF'
#!/bin/sh
# Fast path for roceos scheduled-task timezone polling (every 75s):
# avoid activating systemd-timedated / dbus every time.
# Emit a heartbeat log at most once per 10 minutes to prove polling is alive.
if [ "$#" -eq 3 ] && [ "$1" = "show" ] && [ "$2" = "--property=Timezone" ] && [ "$3" = "--value" ]; then
    tz=$(readlink -f /etc/localtime 2>/dev/null)
    case "$tz" in
        */zoneinfo/*) tz="${tz#*/zoneinfo/}" ;;
        *)
            if [ -r /etc/timezone ]; then tz=$(head -n 1 /etc/timezone); else tz=""; fi
            ;;
    esac
    if [ -n "$tz" ]; then
        printf '%s\n' "$tz"
        stamp=/run/roceos-tz-poll.stamp
        now=$(date +%s)
        last=0
        [ -r "$stamp" ] && read -r last < "$stamp" 2>/dev/null
        case "$last" in ''|*[!0-9]*) last=0 ;; esac
        if [ $((now - last)) -ge 600 ]; then
            printf '%s\n' "$now" > "$stamp" 2>/dev/null || true
            /usr/bin/logger -t roceos-tz-poll -p daemon.info "timezone poll alive: $tz" 2>/dev/null || true
        fi
        exit 0
    fi
fi
exec /usr/bin/timedatectl "$@"
EOF
chmod 755 /usr/local/sbin/timedatectl

systemctl daemon-reload 2>/dev/null || true
systemctl reset-failed 2>/dev/null || true
echo "完成。未自动重启；建议手动 reboot 后复查 systemctl --failed 与 dmesg 噪声。"
