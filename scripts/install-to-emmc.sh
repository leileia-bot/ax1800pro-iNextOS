#!/bin/sh
# 由过渡固件「服务 → 固件安装器」调用，也可在 p17+p27 过渡固件 SSH 中手动执行。
# 前提：已通过过渡固件写入容量自适应 GPT（p27=1GiB 过渡固件，p28=3GiB，p29=实际 eMMC 剩余空间）。
# 用法: sh install-to-emmc.sh /mnt/p28/inextos-kernel.itb /mnt/p28/inextos-rootfs-ax1800pro.ext4.xz
# 可选环境变量 EXPECT_ROOTFS_SHA256 校验 rootfs.xz；脚本不自动 reboot。
set -eu

KERNEL="${1:-/mnt/p28/inextos-kernel.itb}"
ROOTFS="${2:-/mnt/p28/inextos-rootfs-ax1800pro.ext4.xz}"
P28_START=8370176
P28_SIZE=6291456
P29_START=14661632

dev_size() { cat "/sys/class/block/$1/size" 2>/dev/null || echo 0; }
dev_start() { cat "/sys/class/block/$1/start" 2>/dev/null || echo 0; }
gib_from_sectors() { awk -v s="${1:-0}" 'BEGIN { printf "%.2f", s * 512 / 1073741824 }'; }

[ "$(id -u)" = "0" ] || { echo "请用 root 执行"; exit 1; }
[ -b /dev/mmcblk0p16 ] && [ -b /dev/mmcblk0p27 ] && [ -b /dev/mmcblk0p28 ] && [ -b /dev/mmcblk0p29 ] || {
  echo "错误: 缺少 p16/p27/p28/p29，请先通过过渡固件安装器写入兼容 GPT"; exit 1; }
N="$(dev_size mmcblk0)"
case "$N" in ''|*[!0-9]*) echo "错误: 无法读取 eMMC 总扇区"; exit 1 ;; esac
[ "$N" -gt $((P29_START + 2048)) ] || { echo "错误: eMMC 总扇区异常或容量过小: $N"; exit 1; }
P29_SIZE=$((N - P29_START - 33))
P29_GIB="$(gib_from_sectors "$P29_SIZE")"
[ "$(dev_start mmcblk0p28)" = "$P28_START" ] && [ "$(dev_size mmcblk0p28)" = "$P28_SIZE" ] || {
  echo "错误: p28 不是 3GiB 下载分区（start=$(dev_start mmcblk0p28) size=$(dev_size mmcblk0p28)），请先通过过渡固件安装器写入兼容 GPT"; exit 1; }
[ "$(dev_start mmcblk0p29)" = "$P29_START" ] && [ "$(dev_size mmcblk0p29)" = "$P29_SIZE" ] || {
  echo "错误: p29 不是自适应剩余空间分区（期望 start=$P29_START size=$P29_SIZE，实际 start=$(dev_start mmcblk0p29) size=$(dev_size mmcblk0p29)），请先通过过渡固件安装器写入兼容 GPT"; exit 1; }
if grep -q '^/dev/mmcblk0p29 ' /proc/mounts; then
  echo "错误: p29 已挂载，不能从正在运行的 p29 覆盖自己；请在过渡固件中执行"; exit 1
fi

[ -f "$KERNEL" ] || { echo "找不到内核: $KERNEL"; exit 1; }
[ -f "$ROOTFS" ] || { echo "找不到 rootfs: $ROOTFS"; exit 1; }
KSIZE=$(wc -c < "$KERNEL")
PSZ16=$(( $(dev_size mmcblk0p16) * 512 ))
echo "p16=$PSZ16 bytes, kernel=$KSIZE bytes"
[ "$PSZ16" -ge "$KSIZE" ] || { echo "错误: p16 小于内核"; exit 1; }

if [ -n "${EXPECT_ROOTFS_SHA256:-}" ]; then
  ACTUAL=$(sha256sum "$ROOTFS" | awk '{print $1}')
  echo "rootfs.xz SHA256: $ACTUAL"
  [ "$ACTUAL" = "$EXPECT_ROOTFS_SHA256" ] || { echo "错误: rootfs SHA256 不匹配"; exit 1; }
  echo "ROOTFS SHA256 OK"
fi

echo "== 写内核到 p16 =="
dd if="$KERNEL" of=/dev/mmcblk0p16 bs=4M conv=fsync
# p17/p27 保留给槽 B 过渡固件，p18 保留给普通固件/IMWrt rootfs，不能覆盖

echo "== 写 rootfs 到 p29（约${P29_GIB}GiB）=="
case "$ROOTFS" in
  *.xz) command -v xz >/dev/null 2>&1 || { echo "缺少 xz，请先 apk add xz"; exit 1; }; xz -dc "$ROOTFS" | dd of=/dev/mmcblk0p29 bs=4M conv=fsync ;;
  *) dd if="$ROOTFS" of=/dev/mmcblk0p29 bs=4M conv=fsync ;;
esac
sync
echo "写入完成，未自动重启，请手动执行 reboot。首次启动会把 p29 扩展到约${P29_GIB}GiB，并挂载 p28 下载分区到 /downloads。"
