#!/usr/bin/env bash
# 将已构建的主线内核树整理为标准 linux-headers-<kver> Debian 包。
# 供 iNextOS 运行时 DKMS / 外部模块（如 FULLCONENAT）编译使用。
set -euo pipefail

KERNEL_DIR=${1:?usage: stage-linux-headers.sh <linux-source-dir> <kernel-version> <out.deb>}
KVER=${2:?usage: stage-linux-headers.sh <linux-source-dir> <kernel-version> <out.deb>}
OUT_DEB=${3:?usage: stage-linux-headers.sh <linux-source-dir> <kernel-version> <out.deb>}
PKG="linux-headers-${KVER}"
STAGE=${4:-stage/linux-headers}
ROOT="$STAGE/$PKG"
DEST="$ROOT/usr/src/$PKG"

rm -rf "$STAGE" "$OUT_DEB"
mkdir -p "$DEST/arch/arm64" "$DEST/include" "$DEST/scripts" "$ROOT/DEBIAN"

for f in Makefile Kbuild .config Module.symvers System.map modules.order modules.builtin modules.builtin.modinfo; do
  if [ -e "$KERNEL_DIR/$f" ]; then
    cp -a "$KERNEL_DIR/$f" "$DEST/$f"
  fi
done
[ -s "$DEST/Module.symvers" ] || : > "$DEST/Module.symvers"

# 保留头文件、生成文件与 scripts 下已编译好的辅助二进制；剔除对象/模块/中间命令文件。
RSYNC_EXCLUDES=(
  --exclude='*.o' --exclude='*.a' --exclude='*.ko' --exclude='*.mod'
  --exclude='*.mod.c' --exclude='*.cmd' --exclude='.*.cmd'
  --exclude='.tmp*' --exclude='*.d' --exclude='*.tmp'
)
rsync -a "${RSYNC_EXCLUDES[@]}" "$KERNEL_DIR/include/" "$DEST/include/"
rsync -a "${RSYNC_EXCLUDES[@]}" "$KERNEL_DIR/arch/arm64/" "$DEST/arch/arm64/"
rsync -a "${RSYNC_EXCLUDES[@]}" "$KERNEL_DIR/scripts/" "$DEST/scripts/"

test -f "$DEST/include/linux/netfilter.h"
test -f "$DEST/include/generated/autoconf.h"
test -x "$DEST/scripts/mod/modpost" || test -f "$DEST/scripts/mod/modpost"

cat > "$ROOT/DEBIAN/control" <<CTRL
Package: ${PKG}
Version: ${KVER}-1
Architecture: arm64
Maintainer: leileia-bot <leileia-bot@users.noreply.github.com>
Section: kernel
Priority: optional
Installed-Size: $(du -sk "$DEST" | awk '{print $1}')
Description: Linux kernel headers for ${KVER} (iNextOS AX1800 Pro mainline build)
CTRL

dpkg-deb --root-owner-group --build "$ROOT" "$OUT_DEB" >/dev/null
echo "staged ${PKG}: $(du -sh "$DEST" | awk '{print $1}'), deb=$(du -h "$OUT_DEB" | awk '{print $1}')"
