# ax1800pro-iNextOS 主线测试版

京东云亚瑟 AX1800 Pro（IPQ6000 / `jdcloud_re-ss-01`）的 **iNextOS 主线内核测试版** 构建仓库。

目标是不依赖 OpenWrt 内核构建体系，直接用 kernel.org 主线 Linux 6.18 稳定版启动 iNextOS（Debian 13 trixie 用户态），只把 OpenWrt qualcommax 的板级驱动补丁作为静态输入。

> GitHub 仓库：[`leileia-bot/ax1800pro-iNextOS`](https://github.com/leileia-bot/ax1800pro-iNextOS)；项目展示名称统一为 **ax1800pro-iNextOS 主线测试版**。旧地址 `ax1800pro-iNextOS-mainline` 会自动跳转。

## 当前状态

- **可启动**：已定位并修复启动约 8 秒循环重启问题。
- **循环重启根因**：全量内核配置下未压缩 `Image` 约 58MB，旧 FIT 加载地址 `0x41000000` 距 U-Boot 槽缓冲 `0x44000000` 仅 48MiB，解压尾部会覆盖槽缓冲。现 FIT `load/entry` 固定为 `0x40200000`（到 `0x44000000` 共 62MiB），并加入构建门禁。
- **硬件适配**：WAN/LAN 物理端口映射、ath11k WiFi（2.4G/5G AP）已在实机验证。
- **定位**：主线内核实机测试版，实验性质，功能修复优先于稳定性承诺。

## 关键信息

| 项目 | 说明 |
|---|---|
| 设备 | 京东云亚瑟 AX1800 Pro（IPQ6000 / IPQ6018，eMMC） |
| 内核 | Linux 6.18.70（kernel.org longterm），arm64 defconfig 完整基线 + 裁剪/功能片段 |
| 用户态 | iNextOS ARM64 原始 rootfs（Debian 13 trixie，含 DaeStudio 与 iNextOS 服务） |
| 默认管理地址 | 初始化完成后 `http://192.168.1.1`；恢复出厂设置后可能变为 RoceOS 默认 `http://192.168.100.1` |
| SSH | `root` / `root`（首次登录后请立即修改） |
| 内核槽 | p16，64MiB；当前 FIT 约 20MB |
| rootfs 分区 | p29，按 eMMC 实际容量自适应（256G 机型约 223.48GiB） |
| 下载分区 | p28，固定 3GiB（p27 为 1GiB 过渡固件槽 B；p18 留给普通固件/IMWrt） |

## 内核与系统改动

### 主线内核

- 以 arm64 `defconfig` 为完整基线：
  - `kernel.unsupported.config`：关闭其他非高通 arm64 SoC 平台，仅保留 `ARCH_QCOM`。
  - `kernel.trim.config`：关闭无硬件或不需要的子系统（显示/DRM/FB、音频 SOUND/SND/ALSA、摄像头 MEDIA、蓝牙、CAN、NFC、IIO、STAGING、VFIO/KVM/VIRTIO、MTD/SPI/ATA/NVMe、HID、非高通网卡/无线厂商驱动等）。
  - `kernel.config`：开启 BBR、IPv6 多路由表、netkit、IPSec/XFRM、WireGuard、PPP/PPPoE、L2TP/L2TPv3/PPPoL2TP、NFS、XFS/F2FS/CIFS、BTF/eBPF、USB/存储、QRTR、Netfilter/NAT 等。
- 其余驱动默认内建（`=y`）；**WiFi 栈保持模块（`=m`）**：`cfg80211`、`mac80211`、`ath`、`ath11k`、`ath11k_ahb`、`ath11k_pci`、`wcn36xx`、`qcom_q6v5_wcss_sec`，以及与 `pci` 相关的 `pci-pwrctrl-pwrseq`（完整清单以 `Config/kernel-module-baseline.txt` 为准），确保 rootfs 挂载后再加载固件/regulatory.db。
- 禁用无硬件或不需要的内核项：`CONFIG_IPMI_HANDLER`、`CONFIG_QCOM_QSEECOM` / `CONFIG_QCOM_QSEECOM_UEFISECAPP`（无 UEFI secure app，避免 `qseecom: scm call failed with error -5`）。
- 禁用 NSS 保留内存节点 `&nss_region`，避免与 `0x40200000` 解压区重叠。

### 板级适配与 WiFi

- 固化 134 个 OpenWrt qualcommax 补丁 + 24 个 generic pending-6.18 补丁（bridge/DSA、phylink/PCS、WCSS secure PIL、ath11k 840–844 等）+ 7 个 backport 补丁。
- 叠加 `files/kernel/` 驱动（QCA EDMA、PPE、PCS uniphy 等）与 `files/dts/ipq6000-re-ss-01.dts`。
- DTS 修正物理端口标签：`port@2=lan3`、`port@4=lan1`，使物理 LAN1=`lan1`、LAN2=`lan2`、LAN3=`lan3`、WAN=`wan`。
- WiFi 固件固定为 `WLAN.HK.2.5.0.1-03982`，配合 ath11k 的 FW memory mode / coldboot / M3 dump / WMM 兼容补丁，构建时校验固件哈希；详细记录见 [`docs/wifi-fix-2.5.0.1.md`](docs/wifi-fix-2.5.0.1.md)。
- 防系统更新覆盖：rootfs 内置 2.5.0.1-03982 固件只读母本与 SHA256 清单，开机在 `systemd-modules-load` 前、ath11k 加载前及 apt/dpkg 更新后自动恢复；同时恢复 `/usr/sbin/hostapd` 包装器，避免更新把固件换回 2.7/2.8 或覆盖 hostapd 修复。

### 保留的服务

- **L2TP**：内核启用 `L2TP`、`L2TP_V3`、`L2TP_IP`、`L2TP_ETH`、`PPPoL2TP`；用户态保留 iNextOS 原有的 `accel-ppp`（含 L2TP 模块）与相关配置，不屏蔽服务。
- NFS、strongSwan、ModemManager、USB serial、`roceos-vision`（CPU ONNX）保持启用。

### rootfs 构建期修复

构建时由 `scripts/fix-mainline-rootfs.sh` 自动处理，无需手工改 rootfs：

- 屏蔽无硬件/不兼容单元：`roceos-ai`（依赖 RK3588 NPU/RKLLM）、`serial-getty@ttyFIQ0`、`console-setup`、`alsa-restore`/`alsa-state`/`alsa-utils`。
- 删除 ALSA udev 规则，写入带 `|| true` 容错的 wlan power_save 规则。
- `minidlna` 固定 `network_interface=br-lan1`。
- 为 `/usr/local/bin/ffmpeg` 安装包装脚本（`/usr/bin/ffmpeg` 指向它）：拦截显式 `rkmpp` 请求，并在能力列表中过滤 `rkmpp`，让 RoceOS 走软件 FFmpeg，消除无 Rockchip MPP 硬件的报错。

旧 rootfs 如需临时套用同样修复，可手动运行 `scripts/fix-mainline-noise.sh`（不会自动重启）。

## 构建与阻断校验

GitHub Actions 工作流：`.github/workflows/build-mainline.yml`，push `main` 或手动触发；每次构建都会：

1. 下载主线内核源码、应用补丁并合并配置，核对关键配置项与补丁生效情况。
2. 编译 `Image`、`ipq6000-re-ss-01.dtb` 与模块，并用 `scripts/verify-mainline-artifacts.py` 做三表强校验：
   - `Config/kernel-config-baseline.txt`：配置契约；
   - `Config/kernel-builtin-baseline.txt`：`modules.builtin` 内建清单；
   - `Config/kernel-module-baseline.txt`：独立 `.ko` 模块清单。
   任一不一致直接阻断。
3. 强制门禁：
   - 未压缩 `Image < 65,011,712` bytes（62MiB，对应 `0x40200000`–`0x44000000`）；
   - FIT `Load Address` / `Entry Point` 均为 `0x40200000`；
   - FIT 小于 p16 槽 64MiB。
4. 组装 rootfs 并执行 `scripts/fix-mainline-rootfs.sh`，随后校验屏蔽单元、ALSA 规则、minidlna、ffmpeg 包装器和 power_save 规则。
5. 打包 rootfs、模块包与校验和并发布 Release；随后 `cleanup` 作业只保留最新一条 Release、Tag 与工作流运行记录。

## 发布产物

- `inextos-kernel.itb`：主线内核 FIT。
- `inextos-rootfs-ax1800pro.ext4.xz`：完整 rootfs 压缩镜像。
- `inextos-modules-6.18.70.tar.gz`：独立内核模块包（已刷旧 rootfs 时单独更新模块用）。
- `install-to-emmc.sh`、`mainline-kernel-version.txt`、`build-versions.txt`、`sha256sums.txt`。

只更新内核时，可只写 p16 的 `inextos-kernel.itb`，再解压对应模块包到 `/` 并执行 `depmod -a 6.18.70`。

## 仓库结构

```text
.github/workflows/build-mainline.yml   构建、门禁与 Release
Config/                                配置/内建模块/独立模块三表基线
files/dts/ipq6000-re-ss-01.dts         板级 DTS
files/kernel/                          OpenWrt qualcommax 板级驱动文件
files/firmware/                        IPQ6018 ath11k 固件与 board-2.bin
files/rootfs/                          iNextOS rootfs overlay
patches/backport/                      7 个 API backport 补丁
patches/qualcommax/                    134 个固化的 qualcommax 补丁
patches/generic/                       24 个 generic pending-6.18 补丁
scripts/prepare-mainline-kernel.sh     内核准备、补丁与配置合并
scripts/verify-mainline-artifacts.py   三表强校验
scripts/fix-mainline-rootfs.sh         构建期 rootfs 修复
scripts/fix-mainline-noise.sh          旧 rootfs 手动修复脚本
scripts/hotfix-wifi-fw-2.5.sh          旧 rootfs 的 WiFi 固件热修脚本
scripts/install-to-emmc.sh             过渡固件安装器调用/SSH 手动写入 p16 内核 + p29 rootfs
scripts/resolve-inext-source.py        解析最新 iNextOS 源码镜像
scripts/extract-rootfs.py              提取 rootfs
scripts/cleanup-github.sh              发布后清理旧 Release / Tag / 工作流记录
repartition/LAYOUT.txt                 GPT 分区布局说明
docs/wifi-fix-2.5.0.1.md               WiFi 故障修复记录
```

## 刷机与分区

- 统一刷机入口、GPT 分区与过渡固件安装步骤见 **[ax1800pro-transition](https://github.com/leileia-bot/ax1800pro-transition)**。
- 本仓库只发布 iNextOS 主线测试版资产，不维护独立刷机流程。
- 分区布局：p16 内核槽、p27 过渡固件 rootfs（1GiB）、p28 固定 3GiB 下载分区、p29 自适应剩余空间 rootfs；p18 空出给 IMWrt/普通固件 `rootfs`；安装器只写 p16+p29，保留槽 B 与 p18。
- p16 槽 64MiB，FIT 约 20MB，余量充足；p29 在 256G 机型约 223.48GiB，rootfs 解压后自动扩展，容量充足。

## 已知限制

- 这是主线内核测试版，IPQ6000 控制器驱动与 OpenWrt 内核可能存在细节行为差异；遇到异常请保留串口/系统日志继续迭代。
- AX1800 Pro 512MB/1GB RAM 下运行完整 iNextOS 仍偏紧。
- `qcom_scm` 的 QSEECOM 用户态消费者不存在；本轮已直接禁用该驱动。
- L2TP 内核支持与用户态服务已保留，实际拨号场景仍需实机按配置验证。
