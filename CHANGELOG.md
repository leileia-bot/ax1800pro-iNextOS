# 修改与维护记录

本文件集中记录 `ax1800pro-iNextOS` 的启动排障、内核配置、板级适配与 rootfs 构建修复；当前使用与构建说明见 [README.md](README.md)，WiFi 专项见 [docs/wifi-fix-2.5.0.1.md](docs/wifi-fix-2.5.0.1.md)，问题汇总见 [docs/inextos-issues-and-fixes.md](docs/inextos-issues-and-fixes.md)。

## 使用注意事项

- 首次初始化时系统 DHCP 尚未运行，WiFi 无法连接或获取不到地址；请用有线 LAN 口连接，将访问电脑 IPv4 固定为 `192.168.1.X`（如 `192.168.1.100/24`），默认管理地址为 `http://192.168.1.1`。
- 初始化向导中的网口角色按物理口对应：LAN 口设为 LAN，WAN 口设为 WAN。
- DaeStudio 面板固件自带，地址为 `http://192.168.1.1:2023`；不用可手动卸载。

## 构建调度

- GitHub Actions 增加每月 1 日北京时间 08:00（cron `0 0 1 * *`）定时构建；push `main` 与手动触发保留。

## 启动排障记录

- **循环重启问题已修复**：全量内核配置下未压缩 `Image` 约 58MB，旧 FIT 加载地址 `0x41000000` 距 U-Boot 槽缓冲 `0x44000000` 仅 48MiB，解压尾部会覆盖槽缓冲。现 FIT `load/entry` 固定为 `0x40200000`（到 `0x44000000` 共 62MiB），并加入构建门禁。
- **硬件适配验证**：WAN/LAN 物理端口映射、ath11k WiFi（2.4G/5G AP）已在实机验证。

## 内核与系统改动

### 主线内核

- 以 arm64 `defconfig` 为完整基线：
  - `kernel.unsupported.config`：关闭其他非高通 arm64 SoC 平台，仅保留 `ARCH_QCOM`。
  - `kernel.trim.config`：关闭无硬件或不需要的子系统（显示/DRM/FB、音频 SOUND/SND/ALSA、摄像头 MEDIA、蓝牙、CAN、NFC、IIO、STAGING、VFIO/KVM/VIRTIO、MTD/SPI/ATA/NVMe、HID、非高通网卡/无线厂商驱动等）。
  - `kernel.config`：开启 BBR、IPv6 多路由表、netkit、IPSec/XFRM、WireGuard、PPP/PPPoE、L2TP/L2TPv3/PPPoL2TP、NFS、XFS/F2FS/CIFS、BTF/eBPF、USB/存储、QRTR、Netfilter/NAT 等。
- 其余驱动默认内建（`=y`）；**WiFi 栈保持模块（`=m`）**：`cfg80211`、`mac80211`、`ath`、`ath11k`、`ath11k_ahb`、`ath11k_pci`、`wcn36xx`、`qcom_q6v5_wcss_sec`，以及与 `pci` 相关的 `pci-pwrctrl-pwrseq`（完整清单以 `Config/kernel-module-baseline.txt` 为准），确保 rootfs 挂载后再加载固件/regulatory.db。
- 禁用无硬件或不需要的内核项：`CONFIG_IPMI_HANDLER`、`CONFIG_QCOM_QSEECOM` / `CONFIG_QCOM_QSEECOM_UEFISECAPP`（无 UEFI secure app，避免 `qseecom: scm call failed with error -5`）。
- 禁用 NSS 保留内存节点 `&nss_region`，避免与 `0x40200000` 解压区重叠。
- 启用 zram 压缩内存 swap：`CONFIG_ZSMALLOC`/`CONFIG_ZRAM`（zstd backend，默认 50% 内存，优先级 100），新增 `/etc/default/zramswap` 与 `inextos-zramswap.service`；保留 p29 上 p26 的 eMMC swap 作兜底。

### 板级适配与 WiFi

- 固化 134 个 OpenWrt qualcommax 补丁 + 24 个 generic pending-6.18 补丁（bridge/DSA、phylink/PCS、WCSS secure PIL、ath11k 840–844 等）+ 7 个 backport 补丁。
- 叠加 `files/kernel/` 驱动（QCA EDMA、PPE、PCS uniphy 等）与 `files/dts/ipq6000-re-ss-01.dts`。
- DTS 修正物理端口标签：`port@2=lan3`、`port@4=lan1`，使物理 LAN1=`lan1`、LAN2=`lan2`、LAN3=`lan3`、WAN=`wan`。
- WiFi 固件固定为 `WLAN.HK.2.5.0.1-03982`，配合 ath11k 的 FW memory mode / coldboot / M3 dump / WMM 兼容补丁，构建时校验固件哈希；详细记录见 [`docs/wifi-fix-2.5.0.1.md`](docs/wifi-fix-2.5.0.1.md)。

### 保留的服务

- **L2TP**：内核启用 `L2TP`、`L2TP_V3`、`L2TP_IP`、`L2TP_ETH`、`PPPoL2TP`；用户态保留 iNextOS 原有的 `accel-ppp`（含 L2TP 模块）与相关配置，不屏蔽服务。
- NFS、strongSwan、ModemManager、USB serial、`roceos-vision`（CPU ONNX）保持启用。

### rootfs 构建期修复

构建时由 `scripts/fix-mainline-rootfs.sh` 自动处理，无需手工改 rootfs：

- 屏蔽无硬件/不兼容单元：`roceos-ai`（依赖 RK3588 NPU/RKLLM）、`serial-getty@ttyFIQ0`、`console-setup`、`alsa-restore`/`alsa-state`/`alsa-utils`。
- 删除 ALSA udev 规则，写入带 `|| true` 容错的 wlan power_save 规则。
- `minidlna` 固定 `network_interface=br-lan1`；增加 `CacheDirectory=minidlna` drop-in，启动时自动创建 `/var/cache/minidlna`，避免 sqlite 数据库打不开。
- `redis-server` 增加 `LogsDirectory=redis` drop-in，启动时自动创建 `/var/log/redis`，避免日志文件无法打开导致服务反复重启失败。
- 为 `/usr/local/bin/ffmpeg` 安装包装脚本（`/usr/bin/ffmpeg` 指向它）：拦截显式 `rkmpp` 请求，并在能力列表中过滤 `rkmpp`，让 RoceOS 走软件 FFmpeg，消除无 Rockchip MPP 硬件的报错。
- 为 `/usr/local/sbin/timedatectl` 安装包装脚本：拦截 RoceOS 每 75 秒执行一次的 `timedatectl show --property=Timezone --value`，直接读取 `/etc/localtime` 返回，避免反复激活 `systemd-timedated` 刷日志；每 10 分钟输出一条 `roceos-tz-poll` 心跳，其他 `timedatectl` 调用原样透传。
- **WiFi 客户端速率显示修复**：构建时修正 iNextOS 前端 `RouterApp-*.js`，将 API 返回的 `tx_rate`/`rx_rate`（100 kbps 单位）除以 10 后再显示为 Mbps，消除速率显示放大 10 倍的问题。

旧 rootfs 如需临时套用同样修复，可手动运行 `scripts/fix-mainline-noise.sh`（不会自动重启）。
- **内核 headers 打包修复**：`scripts/stage-linux-headers.sh` 删除构建机带入的 x86_64 ELF 工具，改用 `aarch64-linux-gnu-gcc` 重新编译并校验 `fixdep`、`mk_elfconfig`、`modpost` 为 AArch64，确保设备端 DKMS 编译 FULLCONENAT 等外部模块时不再报 `Exec format error`。
- **WiFi 默认值对齐 iNextOS 官方**：首次启动 seed 写入 5G CN 信道 157 / 自动频宽（SSID `iNextOS-WiFi`，WPA2 密码 `12345678`）；hostapd 包装脚本将 2.4G 落参固定为 CN / 信道 6 / 20MHz、5G 固定为 CN / 信道 157 / 80MHz。
