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

echo "=== configuring mainline kernel ==="
# 以 arm64 defconfig 为完整基线，关闭其他非高通 arm64 平台（kernel.unsupported.config），
# 合并 kernel.config 后把剩余驱动/功能全部编入内核（=y）；
# 仅 WiFi 栈（qcom_q6v5_wcss_sec / ath11k / ath11k_ahb）保持模块，确保 rootfs 挂载后再加载固件。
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

need_y=(
  CONFIG_ARCH_QCOM CONFIG_IPQ_GCC_6018 CONFIG_PINCTRL_IPQ6018 CONFIG_IPQ_CMN_PLL
  CONFIG_QCOM_SMD_RPM CONFIG_REGULATOR_QCOM_SMD_RPM CONFIG_QCOM_CPR4 CONFIG_QCOM_TSENS
  CONFIG_QCOM_WDT CONFIG_QCOM_EDMA CONFIG_QCOM_80211AX_PPE CONFIG_PCS_QCA_UNIPHY
  CONFIG_MDIO_IPQ4019 CONFIG_QCA807X_PHY CONFIG_QCA808X_PHY
  CONFIG_IP_ADVANCED_ROUTER CONFIG_IP_MULTIPLE_TABLES CONFIG_IP_ROUTE_MULTIPATH
  CONFIG_USB_DWC3_HOST CONFIG_LEDS_TRIGGER_NETDEV
  CONFIG_NF_CONNTRACK_PROCFS
  CONFIG_QCOM_NET_PHYLIB CONFIG_QCOM_SCM CONFIG_QCOM_SMEM
  CONFIG_QCOM_SMP2P CONFIG_QCOM_SMEM_STATE CONFIG_QCOM_MDT_LOADER CONFIG_QCOM_RPROC_COMMON
  CONFIG_QCOM_Q6V5_COMMON CONFIG_QCOM_SYSMON
  CONFIG_MMC_SDHCI_MSM CONFIG_PWM_IPQ CONFIG_ARM_PSCI_CPUIDLE_DOMAIN CONFIG_SERIAL_MSM
  CONFIG_SERIAL_MSM_CONSOLE CONFIG_RFKILL CONFIG_CFG80211 CONFIG_MAC80211
  CONFIG_QRTR CONFIG_QRTR_SMD CONFIG_RPMSG_QCOM_GLINK_SMEM
  CONFIG_NET_DSA CONFIG_NET_DSA_TAG_QCA CONFIG_NET_DSA_QCA8K CONFIG_BRIDGE CONFIG_IPV6 CONFIG_LEDS_GPIO
  CONFIG_NETFILTER CONFIG_NF_CONNTRACK CONFIG_NF_NAT CONFIG_NETFILTER_XTABLES_LEGACY CONFIG_INPUT CONFIG_KEYBOARD_GPIO
  CONFIG_NF_TABLES CONFIG_NFT_CT CONFIG_NFT_NAT CONFIG_NFT_MASQ CONFIG_NFT_REDIR CONFIG_NFT_REJECT
  CONFIG_NFT_FIB CONFIG_NFT_FIB_IPV4 CONFIG_NFT_FIB_IPV6 CONFIG_NFT_FIB_INET CONFIG_NFT_FLOW_OFFLOAD
  CONFIG_NF_FLOW_TABLE CONFIG_NETFILTER_INGRESS CONFIG_NETFILTER_XT_MATCH_ADDRTYPE CONFIG_NETFILTER_XT_MATCH_CONNTRACK CONFIG_BRIDGE_NETFILTER
  CONFIG_STMMAC_ETH CONFIG_STMMAC_PLATFORM CONFIG_DWMAC_IPQ5018 CONFIG_NLS_CODEPAGE_437 CONFIG_NLS_ISO8859_1 CONFIG_NLS_UTF8
  CONFIG_DEVTMPFS CONFIG_DEVTMPFS_MOUNT CONFIG_EXT4_FS CONFIG_EXT4_FS_POSIX_ACL
  CONFIG_EXT4_FS_SECURITY CONFIG_AUTOFS_FS CONFIG_FANOTIFY CONFIG_FHANDLE CONFIG_TMPFS
  CONFIG_CGROUPS CONFIG_CGROUP_FREEZER CONFIG_CGROUP_DEVICE CONFIG_CGROUP_PIDS
  CONFIG_CGROUP_CPUACCT CONFIG_CGROUP_BPF CONFIG_CGROUP_SCHED CONFIG_FAIR_GROUP_SCHED
  CONFIG_CFS_BANDWIDTH CONFIG_CPUSETS CONFIG_MEMCG CONFIG_NAMESPACES CONFIG_UTS_NS
  CONFIG_IPC_NS CONFIG_USER_NS CONFIG_PID_NS CONFIG_NET_NS CONFIG_SECCOMP CONFIG_SECCOMP_FILTER
  CONFIG_AIO CONFIG_POSIX_MQUEUE CONFIG_KEYS CONFIG_BPF CONFIG_BPF_SYSCALL CONFIG_BPF_JIT
  CONFIG_BPF_JIT_DEFAULT_ON CONFIG_BPF_STREAM_PARSER CONFIG_DEBUG_INFO CONFIG_DEBUG_INFO_BTF
  CONFIG_KPROBES CONFIG_KPROBE_EVENTS CONFIG_BPF_EVENTS CONFIG_PERF_EVENTS CONFIG_FTRACE
  CONFIG_NET_INGRESS CONFIG_NET_EGRESS CONFIG_NET_CLS_ACT CONFIG_NET_SCH_INGRESS
  CONFIG_NET_CLS_BPF CONFIG_USB_DWC3_QCOM CONFIG_USB_DWC3 CONFIG_USB_XHCI_PLATFORM
  CONFIG_USB_STORAGE CONFIG_USB_UAS CONFIG_EXFAT_FS CONFIG_VFAT_FS CONFIG_NTFS3_FS
  CONFIG_PCIE_QCOM CONFIG_PHY_QCOM_QUSB2 CONFIG_PHY_QCOM_PCIE2
  CONFIG_TCP_CONG_BBR CONFIG_NET_SCH_FQ CONFIG_NET_SCH_FQ_CODEL CONFIG_NET_SCH_DEFAULT CONFIG_DEFAULT_FQ_CODEL CONFIG_IPV6_MULTIPLE_TABLES CONFIG_NETKIT
  CONFIG_NET_KEY CONFIG_XFRM_USER CONFIG_XFRM_INTERFACE
  CONFIG_INET_AH CONFIG_INET_ESP CONFIG_INET_IPCOMP CONFIG_INET6_AH CONFIG_INET6_ESP CONFIG_INET6_IPCOMP
  CONFIG_BLK_CGROUP CONFIG_BLK_DEV_THROTTLING CONFIG_DMABUF_HEAPS CONFIG_DMABUF_HEAPS_SYSTEM
  CONFIG_NFS_FS CONFIG_NFSD CONFIG_NFSD_V4 CONFIG_SUNRPC_GSS
  CONFIG_WIREGUARD CONFIG_PPP CONFIG_PPPOE CONFIG_XFS_FS CONFIG_F2FS_FS CONFIG_CIFS
  CONFIG_OVERLAY_FS CONFIG_OVERLAY_FS_XINO_AUTO CONFIG_SQUASHFS CONFIG_SQUASHFS_XZ
)
missing=()
for opt in "${need_y[@]}"; do
  grep -q "^${opt}=y$" .config || missing+=("$opt")
done
# WiFi 必须编译为模块：内建驱动在 rootfs 挂载前 probe，ath11k/WCSS 会找不到 /lib/firmware 导致 -2/-110 并卡住启动约 4 分钟。
need_m=(
  CONFIG_QCOM_Q6V5_WCSS_SEC CONFIG_ATH11K CONFIG_ATH11K_AHB
)
for opt in "${need_m[@]}"; do
  grep -q "^${opt}=m$" .config || missing+=("${opt}(=m)")
done
if [ "${#missing[@]}" -gt 0 ]; then
  echo "ERROR: missing required mainline kernel options: ${missing[*]}"
  exit 1
fi
grep -q '^CONFIG_CMDLINE="root=/dev/mmcblk0p28 rootfstype=ext4 rootwait rw console=ttyMSM0,115200n8"$' .config || { echo "ERROR: bad CONFIG_CMDLINE"; exit 1; }
grep -q '^CONFIG_CMDLINE_FORCE=y$' .config || { echo "ERROR: CONFIG_CMDLINE_FORCE missing"; exit 1; }
grep -q '^# CONFIG_DEBUG_INFO_REDUCED is not set$' .config || { echo "ERROR: DEBUG_INFO_REDUCED should be off"; exit 1; }
grep -q '^# CONFIG_HSR is not set$' .config || { echo "ERROR: HSR should be off so NET_DSA can be built-in"; exit 1; }
echo "mainline kernel config OK (all ${#need_y[@]} required options =y)"