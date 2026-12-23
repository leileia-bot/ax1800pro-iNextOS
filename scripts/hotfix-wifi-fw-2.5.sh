#!/bin/sh
# AX1800 Pro 主线 iNextOS WiFi 固件热修：2.7.0.1-02409(evalQ) -> 2.5.0.1-03982
# 仅替换 IPQ6018 q6/m3 固件与 board-2，不刷写任何分区；重启后生效。
set -eu

REPO="leileia-bot/ax1800pro-iNextOS-mainline"
BRANCH="main"
BASE="https://raw.githubusercontent.com/${REPO}/${BRANCH}/files/firmware/ath11k/IPQ6018/hw1.0"
NEST="/lib/firmware/ath11k/IPQ6018/hw1.0"
FLAT="/lib/firmware/IPQ6018"
TMP="/tmp/ax1800pro-wifi-fw-2.5.0.1"
REBOOT=0
[ "${1:-}" = "--reboot" ] && REBOOT=1

[ "$(id -u)" = "0" ] || { echo "ERROR: 请用 root 运行"; exit 1; }

FILES="q6_fw.mdt q6_fw.b00 q6_fw.b01 q6_fw.b02 q6_fw.b03 q6_fw.b04 q6_fw.b05 q6_fw.b07 q6_fw.b08 q6_fw.flist m3_fw.mdt m3_fw.b00 m3_fw.b01 m3_fw.b02 m3_fw.flist board-2.bin"

rm -rf "$TMP"
mkdir -p "$TMP"
echo "==> 下载 2.5.0.1-03982 固件"
for f in $FILES; do
  curl -fsSL --retry 3 --connect-timeout 15 --max-time 120 -o "$TMP/$f" "$BASE/$f"
done

# 强校验：防止下载到 2.7.0.1 或其他版本
Q6_SHA="$(sha256sum "$TMP/q6_fw.b03" | awk '{print $1}')"
M3_SHA="$(sha256sum "$TMP/m3_fw.b02" | awk '{print $1}')"
[ "$Q6_SHA" = "ecb4df2f80d83562e409dc07ff6f9222d82ddde7858919e5e9d02c45a5a6c9e8" ] || {
  echo "ERROR: q6_fw.b03 校验失败: $Q6_SHA"; exit 1;
}
[ "$M3_SHA" = "34f31309c99d4a9068f4e632fdfc83eebe21544b1bd6d69b8667fe6619d57884" ] || {
  echo "ERROR: m3_fw.b02 校验失败: $M3_SHA"; exit 1;
}
grep -aq 'WLAN.HK.2.5.0.1-03982' "$TMP"/q6_fw.b0* || {
  echo "ERROR: 固件版本不是 WLAN.HK.2.5.0.1-03982"; exit 1;
}

BACKUP="/root/wifi-fw-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
echo "==> 备份当前 IPQ6018 固件到 $BACKUP"
mkdir -p /root
tar -czf "$BACKUP" "$NEST" "$FLAT" 2>/dev/null || true

echo "==> 安装到 $NEST 与 $FLAT"
mkdir -p "$NEST" "$FLAT"
for f in $FILES; do
  cp -f "$TMP/$f" "$NEST/$f"
  cp -f "$TMP/$f" "$FLAT/$f"
done
chmod 644 "$NEST"/* "$FLAT"/* 2>/dev/null || true
sync
rm -rf "$TMP"

echo "==> 安装完成："
ls -l "$NEST/q6_fw.mdt" "$NEST/q6_fw.b03" "$NEST/m3_fw.mdt" "$FLAT/q6_fw.mdt" "$FLAT/board-2.bin"

if [ "$REBOOT" = "1" ]; then
  echo "==> 立即重启"
  reboot
else
  echo "==> 现在执行 reboot，重启后查看:"
  echo "    dmesg | grep -E 'ath11k|wcnss' | tail -30"
  echo "    cat /var/log/inextos-wifi-init.log"
fi