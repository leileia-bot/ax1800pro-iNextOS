# ax1800pro-iNextOS-mainline

> **主线测试版状态：可启动**
>
> 已定位并修复启动约 8 秒循环重启的根因：全量配置下未压缩 Image 约 58MB，原 FIT 加载地址 `0x41000000` 距 U-Boot 槽缓冲 `0x44000000` 仅 48MiB，解压覆盖槽缓冲导致失败。现 FIT `load/entry` 已下移到 `0x40200000`（62MiB 空间），并加入 Image 解压大小门禁。
> 当前版本同时启用 L2TP 并修复 WiFi `regulatory.db` 加载时机、NSS 保留内存重叠及无硬件服务噪声；实机启动、WAN/LAN 映射与 WiFi 已验证。

京东云亚瑟 AX1800 Pro（IPQ6000 / `jdcloud_re-ss-01`）的 **iNextOS 主线内核测试版** 构建仓库。

目标是验证：**不依赖 OpenWrt 内核构建体系，直接用 kernel.org 主线 Linux 6.18 稳定版启动 iNextOS（Debian 13 trixie 用户态）**。

> 这是首次启动验证版，实验性质；旧版 OpenWrt 内核构建仓库 `ax1800pro-iNextOS-edge` 保持不变。

## 与 `ax1800pro-iNextOS-edge` 的区别

| 项目 | edge 旧版 | 本仓库 mainline 测试版 |
|---|---|---|
| 内核源码/构建 | OpenWrt master `qualcommax` 内核构建系统 | kernel.org 主线 Linux `6.18.70`，arm64 defconfig 完整基线 + `kernel.unsupported.config`（关闭非高通平台）+ `kernel.trim.config`（按 iNextOS 需求裁剪无硬件/无用子系统）+ `kernel.config`（功能内建） |
| 板级适配来源 | OpenWrt target 自带 | 仓库内固化：OpenWrt qualcommax 板级补丁 134 个 + generic pending 830 系列 5 个 + `files/kernel` 驱动文件 + `files/dts/ipq6000-re-ss-01.dts` |
| iNextOS 用户态 | Debian 13 trixie 原始 rootfs | **相同**，原样保留完整 rootfs（含 DaeStudio、hostapd 包装、网络/存储脚本 overlay） |
| OpenWrt 依赖 | 需要下载并编译 OpenWrt | **不需要 OpenWrt 构建系统**；OpenWrt 仅作为驱动补丁来源（静态固化） |
| 主要驱动形态 | OpenWrt kmod 包 | 主线内核内建（EDMA/PPE/PCS/QRTR/Netfilter/USB 等）；ath11k / ath11k_ahb / qcom_q6v5_wcss_sec 为模块，rootfs 挂载后加载固件 |
| 输出产物 | FIT 内核 + ext4 rootfs | **相同**：`inextos-kernel.itb` + `inextos-rootfs-ax1800pro.ext4.xz` + 安装脚本 |

## 内核做了什么

1. 下载主线 Linux `${KERNEL_VERSION}`（当前 `6.18.70`，kernel.org longterm）。
2. 应用静态补丁清单（`scripts/prepare-mainline-kernel.sh`）：
   - `patches/generic/830-01..05`：WCSS secure PIL remoteproc 驱动与 WLAN 分片固件支持；
   - `patches/qualcommax/*.patch`：134 个 OpenWrt qualcommax 补丁（EDMA/PPE/QCA uniphy/WCSS secure/ath11k/clock/reset/regulator 等）；
   - 跳过 `0911`（cmdline replacement，不需要）、`0955/0956`（qca-etype/qca8k，亚瑟不需要）。
3. 覆盖 `files/kernel/`（OpenWrt qualcommax target files：QCA EDMA、PPE、PCS uniphy、IPQ6018 DTSI 等）。
4. 放入 `files/dts/ipq6000-re-ss-01.dts`（物理端口标签已修正：port@2=`lan3`、port@4=`lan1`，即物理 LAN1=`lan1`、LAN2=`lan2`、LAN3=`lan3`、WAN=`wan`）。
5. 以 arm64 `defconfig` 为完整基线，用 `kernel.unsupported.config` 关闭 AX1800 Pro（IPQ6018）不支持的其他 arm64 SoC 平台（ARCH_ACTIONS、ARCH_BCM2835、ARCH_MEDIATEK、ARCH_ROCKCHIP 等 51 项，仅保留 `ARCH_QCOM`），再用 `kernel.trim.config` 关闭亚瑟无硬件或 iNextOS 不用的子系统（DRM/FB/显示、SOUND/SND 音频、MEDIA 摄像头/DVB、BT、CAN、NFC、IIO、STAGING、VFIO/KVM/VIRTIO、MTD、SPI、ATA、NVMe、SCSI 低级驱动、HID、非高通以太网/无线厂商驱动等），再合并 `kernel.config`（BBR、IPv6 多路由表、netkit、IPSec/XFRM、cgroup io、dma-buf heap、NFS server、WireGuard、PPP/PPPoE、L2TP/L2TPv3/PPPoL2TP、XFS/F2FS/CIFS、systemd/Debian 用户态、BTF/eBPF、USB/存储、板载外设、QRTR、Netfilter/NAT/iptables 等），并把剩余所有模块转为内建（=y）；**仅 WiFi 栈（cfg80211 / mac80211 / ath11k / ath11k_ahb / ath11k_pci / qcom_q6v5_wcss_sec）保持模块（=m）**，避免内建驱动/regulatory.db 在 rootfs 挂载前请求固件返回 `-2/-110` 并拖慢启动约 4 分钟。p16 内核槽为 64MiB，FIT 不再按 12MiB 精简，工作流上限 64MiB。
6. 编译 `Image`、`ipq6000-re-ss-01.dtb` 与模块；编译后由 `scripts/verify-mainline-artifacts.py` 做三表强校验（配置功能契约、`modules.builtin` 内建清单、`.ko` 独立模块清单，与 `Config/` 基线不一致直接阻断）；再用仓库内 IPQ6018 `hw1.0` 固件与 `board-2.bin`（来自 `board-jdcloud_re-ss-01.ipq6018`）打包 FIT。

## 仓库结构

- `.github/workflows/build-mainline.yml`：GitHub Actions 构建与发布（push main / 手动触发；保留“发一版清一版”清理流程）。
- `scripts/prepare-mainline-kernel.sh`：主线源码补丁、板级文件叠加、配置与强校验（配置阶段调用统一基线校验）。
- `scripts/verify-mainline-artifacts.py`：移植自 IMWrt 三表强校验思路的主线阻断式校验（配置契约 + 内建模块 + 独立模块双向对账）。
- `Config/`：主线强校验基线表：`kernel-config-baseline.txt`（必需/禁用配置契约）、`kernel-builtin-baseline.txt`（`modules.builtin` 实测基线）、`kernel-module-baseline.txt`（独立 `.ko` 基线）。
- `scripts/resolve-inext-source.py`、`extract-rootfs.py`、`install-to-emmc.sh`、`cleanup-github.sh`：复用旧版 iNextOS rootfs 解析与安装/清理脚本。
- `files/rootfs/`：iNextOS rootfs overlay（网络/无线/SSH/USB/LED/下载分区/DaeStudio 等）。
- `files/kernel/`、`files/dts/`、`files/firmware/`：主线内核板级驱动、亚瑟 DTS、ath11k 固件与 board 数据；无线固件固定为在亚瑟 secure PIL 上实测可用的 `WLAN.HK.2.5.0.1-03982`（`2.7.0.1-02409 evalQ` 会在本机启动时 fatal error），构建时做哈希强校验。
- `patches/qualcommax/`、`patches/generic/`：固化的驱动补丁集。
- `kernel.config`：主线内核配置片段（全功能内建）；`kernel.unsupported.config`：关闭非高通 arm64 平台；`kernel.trim.config`：按 iNextOS 需求裁剪无用子系统。
- `repartition/LAYOUT.txt`：容量自适应 GPT 布局说明。
- `docs/wifi-fix-2.5.0.1.md`：主线 ath11k WiFi 故障修复记录与 2.5 固件验证结论。

## 刷机与已知事项

- 本仓库只负责编译并发布主线内核测试版资产（内核、rootfs、模块包），不维护独立刷机流程。统一刷机入口、GPT 分区和过渡固件安装步骤见 **[ax1800pro-transition 统一刷机流程](https://github.com/leileia-bot/ax1800pro-transition#统一刷机流程)**。
- 分区布局（p16 内核槽 / p27 下载分区 / p28 rootfs）、默认管理地址 `http://192.168.1.1`、SSH 账号与 edge 版一致。
- 内核 FIT 必须小于 64MiB（p16 槽实际容量），工作流会强制检查。
- 这是主线内核实机测试版；若串口日志显示缺驱动或网络/WiFi 异常，请保留串口日志继续迭代。
- 新构建已在 rootfs 构建阶段固化用户态修复（`scripts/fix-mainline-rootfs.sh`）：屏蔽 `roceos-ai`(RK3588 NPU)、`serial-getty@ttyFIQ0`、`console-setup`、ALSA 单元/udev 规则，`roceos` 的 rkmpp 探测改走软件 FFmpeg，`minidlna` 绑定 `br-lan1`，wlan power_save 规则容错；NFS、strongSwan、ModemManager、USB serial、`roceos-vision` 保持启用。旧 rootfs 可手动运行 `scripts/fix-mainline-noise.sh` 临时清理（不会自动重启）。
