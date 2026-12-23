#!/bin/bash
# AX1800 Pro 主线 iNextOS 启动噪声修复脚本（可重复执行，不重启设备）。
# 处理因主线内核裁剪缺失功能导致的用户态服务报错：
#   - NFS / serial-getty@ttyFIQ0 / serial-option-new-id / strongSwan 服务失败
#   - polkitd 规则目录缺失、systemd-tmpfiles vsftpd/legacy 提示
#   - udev 90-alsa-restore 缺少 GOTO 标签、wlan0 powersave 规则退出码 161
#   - minidlna 绑定到不存在的 172.17.0.1 (docker0)
set -u

log() { echo "[fix] $*"; }

mask_unit() {
  local u="$1"
  if systemctl list-unit-files "$u" 2>/dev/null | grep -q "^$u"; then
    systemctl disable --now "$u" >/dev/null 2>&1 || true
    systemctl mask "$u" >/dev/null 2>&1 || true
    log "masked $u"
  fi
}

echo "== 1. 停止并屏蔽依赖未编译内核功能的服务 =="
for u in nfs-server.service nfs-mountd.service nfs-idmapd.service nfsdcld.service \
         nfs-blkmap.service rpc-gssd.service rpc-statd.service rpc-statd-notify.service \
         rpcbind.service rpcbind.socket proc-fs-nfsd.mount run-rpc_pipefs.mount \
         serial-getty@ttyFIQ0.service serial-option-new-id.service \
         strongswan-starter.service; do
  mask_unit "$u"
done
rm -f /etc/systemd/system/getty.target.wants/serial-getty@ttyFIQ0.service \
      /etc/systemd/system/multi-user.target.wants/serial-getty@ttyFIQ0.service \
      /etc/systemd/system/sysinit.target.wants/serial-getty@ttyFIQ0.service
systemctl daemon-reload 2>/dev/null || true
systemctl reset-failed 2>/dev/null || true

echo "== 2. polkit / tmpfiles 修复 =="
install -d -m 0755 /etc/polkit-1/rules.d /usr/local/share/polkit-1/rules.d /run/polkit-1/rules.d /etc/tmpfiles.d
printf 'd /run/polkit-1/rules.d 0755 root root -\n' > /etc/tmpfiles.d/polkit-rules.conf
if [ -f /usr/lib/tmpfiles.d/vsftpd.conf ]; then
  sed -i 's#/var/run/#/run/#g' /usr/lib/tmpfiles.d/vsftpd.conf
  log "fixed vsftpd tmpfiles legacy /var/run path"
fi
if [ -f /usr/lib/tmpfiles.d/legacy.conf ]; then
  awk 'BEGIN{c=0} /^[[:space:]]*d[[:space:]]+\/run\/lock([[:space:]]|$)/{c++; if(c>1){print "#"$0; next}} {print}' \
    /usr/lib/tmpfiles.d/legacy.conf > /etc/tmpfiles.d/legacy.conf
  log "deduplicated /run/lock in legacy.conf"
fi

echo "== 3. udev 规则修复 =="
ALSA_RULE=/usr/lib/udev/rules.d/90-alsa-restore.rules
if [ -f "$ALSA_RULE" ] && ! grep -q 'LABEL="alsa_restore_std"' "$ALSA_RULE"; then
  printf '\nLABEL="alsa_restore_std"\n' >> "$ALSA_RULE"
  log "added missing alsa_restore_std label"
fi
for f in $(grep -rl 'set power_save off' /usr/lib/udev/rules.d /lib/udev/rules.d /etc/udev/rules.d 2>/dev/null); do
  if grep -q '/bin/sh -c' "$f"; then
    continue
  fi
  sed -i -E 's#^(.*RUN[^=]*=)"([^"]*set power_save off[^"]*)"#\1"/bin/sh -c '\''\2 || true'\''"#' "$f"
  log "wrapped power_save rule in $f"
done
udevadm control --reload 2>/dev/null || true

echo "== 4. minidlna 只绑定 br-lan1 =="
if [ -f /etc/minidlna.conf ]; then
  [ -f /etc/minidlna.conf.bak ] || cp -a /etc/minidlna.conf /etc/minidlna.conf.bak
  sed -i '/^[[:space:]]*network_interface=/d' /etc/minidlna.conf
  echo 'network_interface=br-lan1' >> /etc/minidlna.conf
  systemctl try-restart minidlna >/dev/null 2>&1 || true
  log "minidlna bound to br-lan1"
fi

echo "== 5. 清理已失败记录 =="
systemctl reset-failed 2>/dev/null || true

echo "完成。可用以下命令复查："
echo "  systemctl --failed"
echo "  dmesg | grep -iE 'ath11k|wcnss' | tail -5"