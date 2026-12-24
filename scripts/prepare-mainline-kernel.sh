#!/usr/bin/env bash
# Prepare a mainline Linux source tree for JDCloud AX1800 Pro (IPQ6000 / RE-SS-01).
# - applies the minimal OpenWrt qualcommax + generic 830 patch set on top of vanilla Linux
# - overlays OpenWrt qualcommax board support files and the fixed RE-SS-01 DTS
# - merges the iNextOS mainline kernel config fragment and verifies critical options
set -euo pipefail

KERNEL_DIR=${1:?usage: prepare-mainline-kernel.sh <linux-source-dir>}
REPO=$(cd "$(dirname "$0")/.." && pwd)
KC="$KERNEL_DIR/.config"

cd "$KERNEL_DIR"

echo "=== applying generic backport patches (bitfield/dev_fill_forward_path/DSA TC policer API) ==="
backport_count=0
for p in "$REPO"/patches/backport/*.patch; do
  echo "  $(basename "$p")"
  patch -p1 --forward --batch --no-backup-if-mismatch < "$p" >/dev/null
  backport_count=$((backport_count + 1))
done
[ "$backport_count" -eq 7 ] || { echo "ERROR: expected 7 backport patches, got $backport_count"; exit 1; }

echo "=== applying generic pending-6.18 patches (bridge/DSA + PCS/phylink + WCSS secure PIL) ==="
generic_count=0
for p in "$REPO"/patches/generic/*.patch; do
  echo "  $(basename "$p")"
  patch -p1 --forward --batch --no-backup-if-mismatch < "$p"
  generic_count=$((generic_count + 1))
done
[ "$generic_count" -eq 24 ] || { echo "ERROR: expected 24 generic patches, got $generic_count"; exit 1; }

echo "=== applying qualcommax patches ==="
qc_count=0
for p in "$REPO"/patches/qualcommax/*.patch; do
  patch -p1 --forward --batch --no-backup-if-mismatch < "$p" >/dev/null
  qc_count=$((qc_count + 1))
done
[ "$qc_count" -eq 134 ] || { echo "ERROR: expected 134 qualcommax patches, got $qc_count"; exit 1; }
echo "applied backport=$backport_count generic=$generic_count qualcommax=$qc_count"
grep -q '"qcom,ath11k-fw-memory-mode"' drivers/net/wireless/ath/ath11k/core.c || { echo "ERROR: ath11k FW memory mode DT patch missing"; exit 1; }
grep -q 'WMI_WMM_PARAM_TYPE_LEGACY' drivers/net/wireless/ath/ath11k/wmi.c || { echo "ERROR: ath11k WMM param type fix missing"; exit 1; }
grep -q 'M3_DUMP_REGION_TYPE' drivers/net/wireless/ath/ath11k/qmi.c || { echo "ERROR: ath11k M3 dump region support missing"; exit 1; }

echo "=== overlaying qualcommax board files and RE-SS-01 DTS ==="
cp -a "$REPO/files/kernel/." .
cp -f "$REPO/files/dts/ipq6000-re-ss-01.dts" arch/arm64/boot/dts/qcom/ipq6000-re-ss-01.dts
python3 - <<'PY'
from pathlib import Path
mk = Path('arch/arm64/boot/dts/qcom/Makefile')
s = mk.read_text()
if 'ipq6000-re-ss-01.dtb' not in s:
    old = 'dtb-$(CONFIG_ARCH_QCOM)\t+= ipq6018-cp01-c1.dtb'
    assert old in s, 'unexpected qcom Makefile dtb line'
    s = s.replace(old, old + ' ipq6000-re-ss-01.dtb', 1)
    mk.write_text(s)
PY
grep -q 'ipq6000-re-ss-01.dtb' arch/arm64/boot/dts/qcom/Makefile
grep -A4 'swport2: port@2 {' arch/arm64/boot/dts/qcom/ipq6000-re-ss-01.dts | grep -q 'label = "lan3";'
grep -A4 'swport3: port@3 {' arch/arm64/boot/dts/qcom/ipq6000-re-ss-01.dts | grep -q 'label = "lan2";'
grep -A4 'swport4: port@4 {' arch/arm64/boot/dts/qcom/ipq6000-re-ss-01.dts | grep -q 'label = "lan1";'
grep -A4 'swport5: port@5 {' arch/arm64/boot/dts/qcom/ipq6000-re-ss-01.dts | grep -q 'label = "wan";'
grep -A2 '&nss_region {' arch/arm64/boot/dts/qcom/ipq6000-re-ss-01.dts | grep -q 'status = "disabled";' || { echo 'ERROR: NSS reserved memory not disabled'; exit 1; }

echo "=== configuring mainline kernel ==="
# 以 arm64 defconfig 为完整基线，关闭其他非高通 arm64 平台（kernel.unsupported.config），
# 合并 kernel.config 后把剩余驱动/功能全部编入内核（=y）；
# 仅 WiFi 栈（cfg80211 / mac80211 / qcom_q6v5_wcss_sec / ath11k / ath11k_ahb）保持模块，确保 rootfs 挂载后再加载固件与 regulatory.db。
make ARCH=arm64 defconfig >/dev/null
scripts/kconfig/merge_config.sh -m -O . .config "$REPO/kernel.unsupported.config" "$REPO/kernel.trim.config" "$REPO/kernel.config" >/dev/null
make ARCH=arm64 olddefconfig >/dev/null
python3 - <<'PY'
from pathlib import Path
keep_modules = {
    'CONFIG_QCOM_Q6V5_WCSS_SEC',
    'CONFIG_ATH11K',
    'CONFIG_ATH11K_AHB',
    'CONFIG_ATH11K_PCI',
    'CONFIG_ATH_COMMON',
    'CONFIG_CFG80211',
    'CONFIG_MAC80211',
}
out = []
for line in Path('.config').read_text().splitlines():
    if line.endswith('=m') and not line.startswith('#'):
        sym = line.split('=', 1)[0]
        if sym not in keep_modules:
            line = sym + '=y'
    out.append(line)
Path('.config').write_text('\n'.join(out) + '\n')
PY
make ARCH=arm64 olddefconfig >/dev/null

echo "=== verifying kernel config baseline ==="
python3 "$REPO/scripts/verify-mainline-artifacts.py" --config-only --config "$KC" --baseline "$REPO/Config"
echo "mainline kernel config OK (baseline contract verified)"
