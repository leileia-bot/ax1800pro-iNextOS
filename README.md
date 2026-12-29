# ax1800pro-iNextOS 主线测试版

京东云亚瑟 AX1800 Pro（IPQ6000 / `jdcloud_re-ss-01`）的 **iNextOS 主线内核测试版** 构建仓库。

目标是不依赖 OpenWrt 内核构建体系，直接用 kernel.org 主线 Linux 6.18 稳定版启动 iNextOS（Debian 13 trixie 用户态），只把 OpenWrt qualcommax 的板级驱动补丁作为静态输入。

> GitHub 仓库：[`leileia-bot/ax1800pro-iNextOS`](https://github.com/leileia-bot/ax1800pro-iNextOS)；项目展示名称统一为 **ax1800pro-iNextOS 主线测试版**。旧地址 `ax1800pro-iNextOS-mainline` 会自动跳转。
>
> 详细改动、故障修复与维护记录见 [CHANGELOG.md](CHANGELOG.md)。

## 当前状态

- **可启动**：启动约 8 秒循环重启问题已修复，FIT `load/entry` 固定 `0x40200000` 并加入构建门禁。
- **硬件适配**：WAN/LAN 物理端口映射、ath11k WiFi（2.4G/5G AP）已在实机验证。
- **定位**：主线内核实机测试版，实验性质；详细修复与改动记录见 [CHANGELOG.md](CHANGELOG.md)。

## 关键信息

| 项目 | 说明 |
|---|---|
| 设备 | 京东云亚瑟 AX1800 Pro（IPQ6000 / IPQ6018，eMMC） |
| 内核 | Linux 6.18.x 最新 longterm（构建时从 kernel.org 自动解析），arm64 defconfig 完整基线 + 裁剪/功能片段 |
| 用户态 | iNextOS ARM64 原始 rootfs（Debian 13 trixie，含 DaeStudio 与 iNextOS 服务） |
| 默认管理地址 | `http://192.168.1.1` |
| DaeStudio | 固件自带，面板地址 `http://192.168.1.1:2023`；不用可手动卸载 |
| SSH | `root` / `root`（首次登录后请立即修改） |
| 默认 WiFi（新构建） | 首次启动且无线配置为空时写入 5GHz AP：SSID `iNextOS-WiFi`、WPA2 密码 `12345678`、CN 信道 36 / 80MHz；Web 切到 2.4GHz 时固定 CN 信道 1 / 20MHz；同一时间仅启用一个 AP（旧 Release 可能仍为旧默认值） |
| 内核槽 | p16，64MiB；当前 FIT 约 20MB |
| rootfs 分区 | p29，按 eMMC 实际容量自适应（256G 机型约 223.48GiB） |
| 下载分区 | p28，固定 3GiB（p27 为 1GiB 过渡固件槽 B；p18 留给普通固件/IMWrt） |

## 首次初始化注意事项

- 系统尚未初始化时 DHCP 服务未运行，WiFi 可能无法连接或获取不到地址，首次初始化不要依赖 WiFi。
- 请用有线 LAN 口连接，并将用于访问的电脑 IPv4 地址固定为 `192.168.1.X`（例如 `192.168.1.100`，子网掩码 `255.255.255.0`）。
- 默认管理地址：`http://192.168.1.1`。
- 初始化向导中的网口角色按物理口对应设置：物理 LAN 口设为 LAN，物理 WAN 口设为 WAN。

## 从 iNextOS 返回过渡固件（槽 B）

iNextOS 内置 `/usr/local/sbin/switch-bootslot-inextos.py`，SSH 登录 iNextOS 后执行一条命令即可切回槽 B 并重启：

```sh
python3 /usr/local/sbin/switch-bootslot-inextos.py 1 && sync && reboot
```

脚本会同步改写主/备 BOOTCONFIG 的 `0:HLOS`、`rootfs`、`0:WIFIFW`，看到 `bootslot=1 written, matched=3` 后会自动重启进入槽 B（p17+p27）过渡固件。把参数改为 `0` 则切回槽 A（iNextOS）。旧镜像若还没有该脚本，可从过渡固件仓库上传 `scripts/switch-bootslot-inextos.py`，或通过 U-Boot Web failsafe 切回槽 B。

## 内核与系统概览

- 主线 Linux 6.18.x 最新 longterm 完整基线裁剪 + OpenWrt qualcommax 板级补丁与亚瑟 DTS，WiFi 栈保持模块化加载。
- 保留 NFS、L2TP、strongSwan、ModemManager、USB serial、`roceos-vision` 等 iNextOS 服务，构建期自动完成无硬件服务与兼容修复。
- 详细配置、板级适配、rootfs 构建期修复与踩坑记录见 [CHANGELOG.md](CHANGELOG.md)；WiFi 专项记录见 [docs/wifi-fix-2.5.0.1.md](docs/wifi-fix-2.5.0.1.md)，问题汇总见 [docs/inextos-issues-and-fixes.md](docs/inextos-issues-and-fixes.md)。

## 构建与阻断校验

GitHub Actions 工作流：`.github/workflows/build-mainline.yml`，支持 push `main`、手动触发，以及每月 1 日北京时间 08:00 的定时构建（cron `0 0 1 * *`）；每次构建都会：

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
- `inextos-modules-<内核版本>.tar.gz`：独立内核模块包（已刷旧 rootfs 时单独更新模块用）。
- `install-to-emmc.sh`、`mainline-kernel-version.txt`、`build-versions.txt`、`sha256sums.txt`。

只更新内核时，可只写 p16 的 `inextos-kernel.itb`，再解压对应模块包到 `/` 并执行 `depmod -a <内核版本>`。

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
CHANGELOG.md                           修改、故障修复与维护记录
docs/inextos-issues-and-fixes.md       主线测试版问题与修复汇总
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
