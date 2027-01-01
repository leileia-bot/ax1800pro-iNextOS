# iNextOS 主线测试版问题与修复汇总

适用设备：京东云亚瑟 AX1800 Pro（IPQ6000 / IPQ6018，`jdcloud_re-ss-01`）。
适用固件：`ax1800pro-iNextOS` 主线测试版（Linux 6.18.70 + Debian 13 用户态）。
整理依据：`ax1800pro-iNextOS`、`ax1800pro-transition`、`ax1800pro-IMWrt` 当前仓库代码、README、提交记录与 `docs/wifi-fix-2.5.0.1.md`。

## 一、不同固件/启动环境下的问题总览

| 固件 / 启动环境 | 典型问题 | 修复 / 规避方案 | 状态 |
| --- | --- | --- | --- |
| 原厂固件 / 单槽旧布局 | 没有槽 A/B、p16/p17、p18、p27、p28、p29 这套双启动布局，不能直接刷 iNextOS | 按标准流程：GPT → U-Boot 同一文件刷两次 → 过渡固件刷入槽 B → 过渡固件安装器选择 iNextOS | 已固定为标准流程 |
| 旧双启动 U-Boot（如 204353、221902） | 只更新 `0:APPSBL`（p13），不更新 `0:APPSBL_1`（p14）；不识别新 GPT 的 p29；部分旧版无 BOOTCONFIG 读写/恢复 | 先刷配套 GPT，再刷最新双启动 U-Boot；旧 U-Boot 第一次只写 p13，重启进入修复版后用同一文件再刷一次，同步 p14 | 已修复并写入文档 |
| 旧 GPT / 旧布局 | p27/p28/p29 含义与 iNextOS 新布局不一致；iNextOS 旧版 rootfs 在 p28，和 IMWrt p18、过渡槽 p27 冲突 | 使用过渡仓库最新 GPT 模板，与同批 U-Boot 成对刷入；iNextOS 改为 p29 rootfs、p28 下载区，p18 留给普通固件/IMWrt | 已修复 |
| 过渡固件（OpenWrt 25.12 / 6.12） | 安装 iNextOS 时旧脚本会同步覆盖 p17 过渡内核；旧版本无预检、无备份、无切槽状态校验；旧 iNextOS Release 仍按 p28 布局 | 过渡固件安装器只写 p16+p29，保留 p17/p18/p27；强制预检 GPT 与 `install-to-emmc.sh` 的 p29 布局，拒绝旧 p28 Release；安装后自动 `bootslot 0`；安装前备份旧 p29 `/etc` | 已修复（过渡安装器 1.4.1 及后续提交） |
| 旧过渡固件 Release（如 `20261225-062544`） | 布局兼容，但未包含新版 `fwgpt` 的 BOOTCONFIG 损坏/缺条目恢复逻辑 | 临时测试可用；更新双启动/切槽兜底时刷入重新构建的过渡固件 | 兼容但建议更新 |
| IMWrt（槽 A，p18 rootfs） | 与 iNextOS 共用 p16 内核槽但 rootfs 不同（IMWrt 用 p18，iNextOS 用 p29）；IMWrt 安装会格式化 p28/p29，iNextOS 的 p29 数据会丢失；IMWrt/普通 OpenWrt 直接 `sysupgrade` 可能按 BOOTCONFIG 选到槽 B，覆盖 p17 过渡内核 | IMWrt 从过渡固件安装器刷入，直接解包写 p16+p18，不经 `sysupgrade`；不同系统切换需回到过渡固件槽 B 操作 | 已在过渡安装器修复 |
| 普通 OpenWrt / ImmortalWrt（槽 A） | `sysupgrade` 按 BOOTCONFIG 选槽，可能写入 p27 过渡槽；rootfs 分区口径与 iNextOS 不同 | 统一走过渡固件「刷入普通 OpenWrt 到槽 A」，只写 p16+p18，保留 p17/p27 与 p28/p29 | 已修复 |
| FNOS | 已停止维护、仓库删除；安装器已移除 FNOS 入口；此前实测兼容性差、DHCP 不工作 | 不再作为 iNextOS 安装来源；需要切回时通过 U-Boot 槽 B 进入过渡固件 | 已弃用 |
| iNextOS 自身（最新主线测试版） | 见下文启动、内核、WiFi、rootfs、分区、构建各节 | 均已落到代码或构建门禁 | 除已知限制外已修复 |

> 关键约束：**GPT 与 U-Boot 必须成对使用**。槽 A 是通用槽：普通固件/IMWrt 用 p16+p18，iNextOS 用 p16 内核 + p29 rootfs；槽 B 固定为 p17 内核 + p27 过渡固件。

## 二、启动与内核问题

| 问题 | 根因 | 修复方案 | 验证 / 门禁 |
| --- | --- | --- | --- |
| 启动约 8 秒循环重启 | 全量内核未压缩 `Image` 约 58MiB，旧 FIT 加载地址 `0x41000000` 距 U-Boot 槽缓冲 `0x44000000` 仅 48MiB，解压尾部覆盖槽缓冲 | FIT `load/entry` 固定为 `0x40200000`（到 `0x44000000` 共 62MiB）；禁用与解压区重叠的 `&nss_region` 保留内存 | 构建门禁：`Image < 62MiB`、FIT `< 64MiB`、Load/Entry 必须为 `0x40200000` |
| 内核全量 defconfig 带来非 IPQ6018 默认值 | VA/KASLR/TZMem 等默认值不适合 IPQ6018 | 从完整 defconfig 恢复 IPQ6018-safe 的 VA/KASLR/TZMem 配置 | 内核基线表 + `verify-mainline-artifacts.py` |
| 裁剪后 MDIO/QCA PHY、IPv4 策略路由、`fq_codel` 丢失 | 配置审计发现关键网络项被裁掉 | 在 `kernel.config` 中恢复并加入准备脚本校验 | 配置契约校验 |
| iNextOS 防火墙 NAT/转发不完整 | 缺 nftables NAT/FIB 与 xtables 相关选项 | 补齐 `kernel.config` 中 nftables NAT/FIB、xtables 选项 | 配置契约校验 |
| 需要 L2TP 但裁剪时容易误删 | iNextOS 保留 `xl2tpd`/`accel-ppp` 用户态 | 明确保留 `L2TP`、`L2TP_V3`、`L2TP_IP`、`L2TP_ETH`、`PPPoL2TP` | 构建校验；实机拨号待验证 |
| `qseecom: scm call failed with error -5` | 无 UEFI secure app，QSEECOM 用户态消费者不存在 | 禁用 `CONFIG_QCOM_QSEECOM`、`CONFIG_QCOM_QSEECOM_UEFISECAPP` | 构建配置断言 |
| WiFi 栈加载早于 rootfs 挂载、固件/regulatory.db 找不到 | `ath11k`/WCSS 被编成内建 | `cfg80211`、`mac80211`、`ath11k`、`ath11k_ahb`、`ath11k_pci`、`wcn36xx`、`qcom_q6v5_wcss_sec` 等改为模块，rootfs 挂载后加载 | 模块基线表校验 |
| p16 槽容量判断仍按旧 12MiB | 新 GPT 已把 p16/p17 扩为 64MiB，旧门禁会误拦截大 FIT | FIT 门禁改为 p16 64MiB；README 同步 | 工作流检查 |

## 三、WiFi / 网络问题

### 1. ath11k 驱动与固件

| 问题 | 根因 | 修复方案 |
| --- | --- | --- |
| 无法创建 phy；`qmi ignore invalid mem req type 3`、`remoteproc crash detected in wcnss`、`failed to wait wlan mode request -110` | 主线 ath11k 不解析 DTS 的 `qcom,ath11k-fw-memory-mode`，仍按 `fw_mem_mode=0` 初始化 | 移植 OpenWrt 903 补丁（`840`），DTS 设置 `qcom,ath11k-fw-memory-mode = <1>` |
| `Coldboot Calibration timed out`，secure PIL 场景崩溃 | 主线驱动仍尝试冷启动校准 | 补丁 `841`：IPQ6018 禁用 coldboot calibration |
| target mem chunk 资源判断错误，0 大小内存段被误判 | `ath11k_qmi_assign_target_mem_chunk` 用 `resource_size()` 判断未初始化 | 补丁 `842`：改用 `IORESOURCE_UNSET` 标志 |
| 固件上报 `M3_DUMP_REGION_TYPE` 时报 invalid mem req type | 驱动未处理该内存请求类型 | 补丁 `843`：支持 M3 dump region type |
| 11ax AP 创建 peer 时固件崩溃、客户端被踢 | 驱动发送 11ax EDCA WMM 参数类型，老固件不支持 | 补丁 `844`：WMM param type 固定为 `WMI_WMM_PARAM_TYPE_LEGACY` |
| 2.7.0.1-02409 固件在创建 AP peer 时 fatal error（`create peer ... -2`） | 2.7 evalQ 固件与当前主线驱动/板级校准数据不兼容 | 固定使用 `WLAN.HK.2.5.0.1-03982-QCAHKSWPL_SILICONZ-3`，构建时校验 `q6_fw`/`m3_fw` 哈希；旧 rootfs 可用 `scripts/hotfix-wifi-fw-2.5.sh` 热修 |
| 固件放在非预期目录，主线 WCSS 找不到 | 原镜像使用嵌套 ath11k 目录，主线需要扁平 `IPQ6018` 路径 | 构建时同时安装扁平 `IPQ6018` q6/m3 固件 |
| ART 校准数据未进入 rootfs | 需要从 eMMC p15 ART 偏移 `0x1000` 提取 64KiB 校准数据 | `inextos-ax1800-cal` 开机提取到 `ath11k/IPQ6018/hw1.0` 与扁平 `IPQ6018`；失败保留现有文件并记日志 |

### 2. hostapd / AP 运行期

| 问题 | 根因 | 修复方案 |
| --- | --- | --- |
| Web 从 2.4G 切到 5G 后 AP 起不来或仍停留在旧频段 | `wlan0` 固定在旧的 phy 上 | `inextos-ax1800-hostapd` 按配置 channel 选择对应 phy，必要时删除并重建 `wlan0`，再桥回 `br-lan1` |
| 5GHz 切 80MHz 被裁剪为 20MHz | RoceOS 生成配置时未写 VHT/HE 频宽行 | 包装脚本按 Web 数据库中的 `channel_width` 补齐 5G 20/40/80MHz、2.4G 20/40MHz 配置 |
| AX 客户端周期性掉线、重关联 | hostapd 模板缺 HE 运行参数与 MU EDCA | 补齐 SU/MU Beamformer、MU EDCA、TWT、RTS 阈值等 HE 参数；5GHz 单独加 `ieee80211h=1` |
| 5GHz AX 启动报 `Failed to set beacon parameters` | Debian hostapd 无 OpenWrt random BSS color 补丁，`he_bss_color=128` 超出 1..63 被内核 ERANGE 拒绝 | 随机生成 `1..63` 的 `he_bss_color` |
| HT/VHT 能力被 RoceOS 精简，吞吐/兼容性差 | 配置中的 `ht_capab`/`vht_capab` 未按实际 phy 能力生成 | 按 `iw phy info` 自动重建完整 HT/VHT capability |
| 2.4GHz 40MHz 回退 20MHz | 检测到重叠 BSS（OBSS）后按 802.11n 规范回退 | 属于规范行为，不强行打 `noscan` 补丁 |

### 3. 有线网络与端口映射

| 问题 | 根因 | 修复方案 |
| --- | --- | --- |
| 首次刷入未初始化时 WiFi 连不上、拿不到地址 | 系统尚未初始化，DHCP 服务未运行；无法通过 WiFi 完成首次接入 | 首次请用有线 LAN 口连接；将访问电脑 IPv4 固定为 `192.168.1.X`（如 `192.168.1.100/24`）；默认管理地址 `192.168.1.1`；初始化向导中物理 LAN 口设为 LAN、WAN 口设为 WAN |
| 物理 LAN1/LAN2/LAN3 与系统接口错位 | DTS 端口标签错误 | 修正 `port@2=lan3`、`port@4=lan1`，实测物理 LAN1=`lan1`、LAN2=`lan2`、LAN3=`lan3`、WAN=`wan` |
| LAN 口无法自动组成网桥、WAN 被误桥接 | 启动脚本未按实机校准映射建桥 | `inextos-ax1800-network` 只把 `lan1/lan2/lan3` 加入 `br-lan1`，`wan` 保持独立并拉起 |
| 初始化后管理地址为 `192.168.1.1`，恢复出厂设置后变为 `192.168.100.1` | RoceOS 恢复出厂后按自身默认网络配置覆盖了脚本早期的 1.1；修改 LAN 地址重启后是否保持尚未实测 | 两种默认地址已记录在本汇总；网络脚本暂不改动，待实测改地址后重启是否持久化 |

## 四、系统服务与 rootfs 问题

| 问题 | 根因 | 修复方案 |
| --- | --- | --- |
| 启动时报无硬件服务失败、日志噪声多 | `roceos-ai` 依赖 RK3588 NPU/RKLLM；`serial-getty@ttyFIQ0`、`console-setup`、ALSA 单元在 IPQ6018 无对应硬件 | 构建时 mask `roceos-ai`、`serial-getty@ttyFIQ0`、`console-setup`、`alsa-restore`、`alsa-state`、`alsa-utils` |
| ALSA udev 规则刷 `GOTO` 错误 | 无声音硬件仍加载 ALSA 规则 | 删除 `90-alsa-restore.rules` |
| AP 模式 `wlan*` 设置 power_save 失败 | 驱动拒绝 `power_save` ioctl | udev 规则追加 `2>/dev/null || true` 容错 |
| MiniDLNA 启动失败或绑定到不存在的 `docker0` | 默认配置在 docker 网桥尚未创建时绑定 | 固定 `network_interface=br-lan1` |
| MiniDLNA 启动失败：无法创建 `/var/cache/minidlna`，SQLite 数据库打不开 | 基础 rootfs 缺少 `/var/cache/minidlna`，服务以 `minidlna` 用户运行无法在 `/var/cache` 下创建 | 镜像内置 systemd drop-in `CacheDirectory=minidlna`，启动时自动创建 `/var/cache/minidlna` 并设为 `minidlna:minidlna` |
| `redis-server` 启动失败：日志文件无法打开，反复重启后 failed | 基础 rootfs 缺少 `/var/log/redis`，Redis 配置固定写 `/var/log/redis/redis-server.log` | 镜像内置 systemd drop-in `LogsDirectory=redis`，启动时自动创建 `/var/log/redis` 并设为 `redis:redis`；保留 ARM64 COW 兼容参数 |
| RoceOS 探测 Rockchip rkmpp 报 MPP 错误、硬解不可用 | IPQ6018 没有 Rockchip VPU | `/usr/local/bin/ffmpeg` 包装脚本隐藏 rkmpp 探测、显式 rkmpp 请求返回失败，让 RoceOS 走软件 FFmpeg；`/usr/bin/ffmpeg` 指向包装器 |
| overlay 文件属主不是 root，SSH/系统服务异常 | 打包时文件属主继承错误；CI `chown` 还解引用符号链接报 `No such file or directory` | 构建时对所有 overlay 文件 root 属主断言；CI 对 `/usr/bin/ffmpeg` 使用 `chown -h` |
| SSH 启动失败、host key 丢失 | `/etc/ssh` 属主为 1001，且未生成 host key | `inextos-ax1800-ssh-keygen` 修正属主/权限，缺失时执行 `ssh-keygen -A` |
| 设备无 RTC，开机时间错误影响 HTTPS/日志 | 无 RTC 且无 `systemd-timesyncd` | `inextos-ax1800-timesync` 从 HTTP 响应头 `Date` 校时，设置 `Asia/Shanghai` |
| 首次刷入后没有默认 WiFi 热点 | iNextOS 数据库首次为空，不自动启用 AP | `inextos-ax1800-wifi-seed` 仅在配置表为空时写入默认 5GHz AP（`iNextOS-WiFi` / `12345678` / CN / 信道 157 / 80MHz）；切到 2.4GHz 时 hostapd 包装脚本固定为 CN / 信道 6 / 20MHz |
| 旧 rootfs 需要临时套用修复 | 已刷入的旧镜像未包含构建期修复 | 运行 `scripts/fix-mainline-noise.sh`（不重启）；WiFi 固件问题运行 `scripts/hotfix-wifi-fw-2.5.sh` |

## 五、安装、分区与切槽问题

| 问题 | 根因 | 修复方案 |
| --- | --- | --- |
| 手动安装 iNextOS 后过渡固件无法启动 | 旧 `install-to-emmc.sh` 把 iNextOS 内核同步写入 p17，覆盖槽 B 过渡内核 | 删除 p17 写入，只写 p16 内核；CI 增加禁止写 p17 的断言 |
| 新 GPT 布局与旧 iNextOS 镜像不兼容 | 旧镜像 rootfs 在 p28、下载区在 p27；新布局 p27 为 1GiB 过渡槽、p28 为 3GiB 下载区、p29 为 rootfs、p18 留给 IMWrt/普通固件 | iNextOS 改为 p29 rootfs；同步修改 `fstab`、`growroot`、`download` 脚本；过渡安装器校验 `install-to-emmc.sh` 必须写 p29，拒绝旧 p28 布局 Release |
| 写入 iNextOS 后重启仍进入过渡固件 | 安装时 BOOTCONFIG 仍指向槽 B | 过渡安装器写完 p16+p29 后自动执行 `fwgpt bootslot 0` 切到槽 A |
| iNextOS 内没有 `fwgpt`，无法切回槽 B | iNextOS 是 Debian 用户态，不带过渡固件的 `fwgpt` | 新 rootfs 内置 `/usr/local/sbin/switch-bootslot-inextos.py 0/1`，同时写主/备 BOOTCONFIG 的 `0:HLOS`、`rootfs`、`0:WIFIFW`；旧镜像缺失脚本时可走 U-Boot Web failsafe 或上传该脚本 |
| 旧 BOOTCONFIG 缺条目/损坏时 `fwgpt bootslot` 失败 | 旧 `fwgpt` 未自动修复 bootconfig 表 | U-Boot 与 `fwgpt` 加固：主/备 BOOTCONFIG 校验、损坏回写、缺 `0:HLOS`/`rootfs`/`0:WIFIFW` 条目自动补齐；主备均无效时初始化默认表并同步写两份 |
| p29 首次启动容量没有扩展 | rootfs 镜像小于自适应 p29 分区 | `inextos-ax1800-growroot` 首次启动在线 `resize2fs` 扩展 p29 |
| p28 下载区未挂载/未格式化 | 新装或旧分区无 ext4 | `inextos-ax1800-download` 无 ext4 时格式化并挂载到 `/downloads` |
| 安装前旧配置被格式化丢失 | 安装过程会格式化 p28/p29 | 过渡安装器先把旧 p29 `/etc` 只读备份为 `p28/fwinstaller-backup/inextos-etc-*.tar.gz`，提供 `restore-config inextos` |
| 仅更新内核后模块不匹配（`invalid module format`） | 只写 p16 内核，p29 下模块仍是旧版本 | 安装器「仅更新内核 + 模块」同时更新 p16 与 p29 的 `lib/modules/`；模块包已修正为包含 `lib/modules` 前缀 |
| 旧过渡固件不能校验目标槽就直接切槽 | 无内核 FIT/rootfs 文件系统校验 | 过渡安装器切槽前检查目标槽内核魔数与 rootfs 类型，失败则拒绝切换 |
| 启动失败自动回退未实现 | 需要目标系统启动成功回报，否则正常重启会被误判 | 当前以 p27 过渡固件为兜底：U-Boot Web 手动切槽 + 安装器切槽校验；自动 bootcount 回退暂未启用 |

## 六、构建与发布阶段问题

| 问题 | 根因 | 修复方案 |
| --- | --- | --- |
| CI 判断 FIT 加载地址失败 | `dumpimage` 输出 `Entry Point:  0x40200000` 含两个空格，原 grep 匹配不到 | 改为 `grep -Eq` 容忍空白 |
| CI `chown` 报 `No such file or directory` | `/usr/bin/ffmpeg` 是指向 `/usr/local/bin/ffmpeg` 的符号链接，`chown` 默认解引用 | 改为 `chown -h` |
| 模块包解压路径不对 | 打包时未包含 `lib/modules` 前缀 | 修正模块包目录结构，并同步 README |
| 内核体积增大后仍按 12MiB 校验 | p16 已扩为 64MiB，旧门禁过严 | 门禁改为 FIT `< 64MiB`；同时保留 `Image < 62MiB` 防地址重叠 |
| 构建期修复容易被后续改动破坏 | 缺少断言 | 工作流增加 overlay 属主、`install-to-emmc.sh` 不写 p17、必须写 p29、屏蔽单元、ALSA/minidlna/ffmpeg/power_save 规则等检查 |

## 七、已知限制与待验证项

- 主线内核仍属实验性测试版，IPQ6000 控制器驱动与 OpenWrt 内核存在细节行为差异；异常时需保留串口/系统日志继续迭代。
- 512MB/1GB RAM 下运行完整 iNextOS 内存偏紧。
- L2TP 内核支持与用户态服务已保留，实际拨号场景仍需按真实配置验证。
- 启动失败自动 `bootcount` 回退未启用；依赖槽 B 过渡固件、U-Boot Web 切槽与安装器切槽校验兜底。
- 旧过渡固件 `20261225-062544` 布局兼容，但不包含新版 `fwgpt` 的 bootconfig 损坏恢复逻辑，仅适合临时测试或按需更新。
- 2.4GHz 40MHz 在 OBSS 下回退 20MHz 是规范行为，不作为缺陷修复。

## 八、关键提交与文档索引

- iNextOS 仓库：`README.md`、`docs/wifi-fix-2.5.0.1.md`、`scripts/install-to-emmc.sh`、`scripts/fix-mainline-rootfs.sh`、`scripts/hotfix-wifi-fw-2.5.sh`。
- 启动/布局关键提交：`4ab7569`（FIT 地址）、`2de3691`（NSS 内存/模块化/QSEECOM/rootfs 修复）、`5c0dbaf`（p29 布局）、`ea893be`（保留 p17）、`2d057cc`（内置切槽脚本）、`a637ea1`（overlay 属主）、`e642648`（dumpimage 空白容错）、`1a1ae88`（chown -h）。
- WiFi 关键提交：`ed6db6b`（固定 2.5.0.1-03982）、`779fc7e`（FW memory mode）、`789237e`（840–844 补丁）、`a499a69`（ath11k/WCSS 模块化）、`376e2fa`（扁平固件路径）。
- 过渡仓库：`README.md`、`package/luci-app-fwinstaller/root/usr/sbin/fwinstaller`、`uboot/patches/0001-failsafe-dual-boot-slot.patch`、`package/fwgpt/src/fwgpt.c`；关键提交：`9810eca`（U-Boot/fwgpt 加固）、`cb1f264`（安装器 1.4.1 增强）、`c2f6b80`（镜像输入/模块资产解析修正）、`46219bb`（新布局与 IMWrt 直接写 p16+p18）、`ba0a908`（拒绝旧 p28 iNextOS Release）。