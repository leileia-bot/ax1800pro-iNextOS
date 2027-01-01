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
CROSS_HOSTCC=${CROSS_HOSTCC:-aarch64-linux-gnu-gcc}

command -v "$CROSS_HOSTCC" >/dev/null || { echo "ERROR: 缺少 aarch64 交叉编译器: $CROSS_HOSTCC" >&2; exit 1; }

rm -rf "$STAGE" "$OUT_DEB"
mkdir -p "$DEST/arch/arm64" "$DEST/include" "$DEST/scripts" "$ROOT/DEBIAN"

for f in Makefile Kbuild .config Module.symvers System.map modules.order modules.builtin modules.builtin.modinfo; do
  if [ -e "$KERNEL_DIR/$f" ]; then
    cp -a "$KERNEL_DIR/$f" "$DEST/$f"
  fi
done
[ -s "$DEST/Module.symvers" ] || : > "$DEST/Module.symvers"

# 保留头文件、生成文件与 scripts 源码；剔除对象/模块/中间命令文件。
RSYNC_EXCLUDES=(
  --exclude='*.o' --exclude='*.a' --exclude='*.ko' --exclude='*.mod'
  --exclude='*.mod.c' --exclude='*.cmd' --exclude='.*.cmd'
  --exclude='.tmp*' --exclude='*.d' --exclude='*.tmp'
)
rsync -a "${RSYNC_EXCLUDES[@]}" "$KERNEL_DIR/include/" "$DEST/include/"
rsync -a "${RSYNC_EXCLUDES[@]}" "$KERNEL_DIR/arch/arm64/" "$DEST/arch/arm64/"
rsync -a "${RSYNC_EXCLUDES[@]}" "$KERNEL_DIR/scripts/" "$DEST/scripts/"

# 构建机是 x86_64，scripts/ 下由内核构建生成的 fixdep/modpost 等宿主程序是 x86_64 ELF；
# headers 包最终在 arm64 设备的 DKMS 构建中运行，必须替换成 AArch64 可执行文件。
while IFS= read -r -d '' f; do
  if [ "$(od -An -tx1 -N4 "$f" | tr -d ' \n')" = "7f454c46" ]; then
    rm -f "$f"
  fi
done < <(find "$DEST/scripts" -type f -print0)

TMP_HOST=$(mktemp -d)
trap 'rm -rf "$TMP_HOST"' EXIT
HOST_CFLAGS=(-O2 -fomit-frame-pointer -std=gnu11 -I "$KERNEL_DIR/scripts/include")

"$CROSS_HOSTCC" "${HOST_CFLAGS[@]}" -o "$DEST/scripts/basic/fixdep" "$KERNEL_DIR/scripts/basic/fixdep.c"
"$CROSS_HOSTCC" "${HOST_CFLAGS[@]}" -o "$DEST/scripts/mod/mk_elfconfig" "$KERNEL_DIR/scripts/mod/mk_elfconfig.c"
for f in modpost file2alias sumversion symsearch; do
  "$CROSS_HOSTCC" "${HOST_CFLAGS[@]}" -c -o "$TMP_HOST/$f.o" "$KERNEL_DIR/scripts/mod/$f.c"
done
"$CROSS_HOSTCC" -o "$DEST/scripts/mod/modpost" \
  "$TMP_HOST/modpost.o" "$TMP_HOST/file2alias.o" "$TMP_HOST/sumversion.o" "$TMP_HOST/symsearch.o"
chmod 755 "$DEST/scripts/basic/fixdep" "$DEST/scripts/mod/mk_elfconfig" "$DEST/scripts/mod/modpost"

for f in "$DEST/scripts/basic/fixdep" "$DEST/scripts/mod/mk_elfconfig" "$DEST/scripts/mod/modpost"; do
  machine=$(readelf -h "$f" | awk -F: '/Machine:/{gsub(/^ +/, "", $2); print $2}')
  case "$machine" in
    *AArch64*) ;;
    *) echo "ERROR: $f 不是 AArch64 可执行文件: $machine" >&2; exit 1 ;;
  esac
done

test -f "$DEST/include/linux/netfilter.h"
test -f "$DEST/include/generated/autoconf.h"
test -x "$DEST/scripts/mod/modpost"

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
