# AX1800 Pro 主线内核 WiFi（ath11k / IPQ6018）修复记录

适用版本：Linux 6.18.70 + iNextOS mainline（JDCloud RE-SS-01，IPQ6018）。
最终固件：`WLAN.HK.2.5.0.1-03982-QCAHKSWPL_SILICONZ-3`（`files/firmware/ath11k/IPQ6018/hw1.0/`，构建时强制校验哈希）。

## 1. 问题现象

主线 6.18.70 上 ath11k 模块加载后，无法稳定拉起 WiFi：

- 日志出现 `qmi ignore invalid mem req type 3`、`remoteproc crash detected in wcnss`、`failed to wait wlan mode request -110`、`Coldboot Calibration timed out`；
- 缺少 OpenWrt/ImmortalWrt 正常工作日志中必有的 `ath11k c000000.wifi: FW memory mode: 1`；
- 换回 2.7.0.1-02409 固件后，即使 `FW memory mode: 1` 生效，创建 AP peer 时仍立刻固件 fatal error：`failed to find peer ... on vdev 0 after creation`、`failed to vdev 0 create peer for AP: -2`，客户端被踢、5GHz 切换报错。

## 2. 根因与对应修复

| # | 根因 | 修复补丁 |
|---|------|----------|
| 1 | 主线 ath11k 不解析 DTS 的 `qcom,ath11k-fw-memory-mode`，默认按 `fw_mem_mode=0` 初始化，与 IPQ6018 固件内存布局不符 | `840-ath11k-support-setting-FW-memory-mode-via-DT.patch`（移植自 OpenWrt qualcommax 903），DTS 中设置 `qcom,ath11k-fw-memory-mode = <1>` |
| 2 | IPQ6018 在主线驱动下仍尝试冷启动校准（coldboot cal），secure PIL 场景会超时/崩 | `841-ath11k-disable-coldboot-calibration-on-IPQ6018.patch`（对应 OpenWrt 906） |
| 3 | `ath11k_qmi_assign_target_mem_chunk` 用 `resource_size(&res)` 判断资源未初始化，0 大小的 target mem 会被误判 | `842-ath11k-qmi-fix-target-mem-chunk-resource-tracking.patch`（对应 OpenWrt 101，改用 `IORESOURCE_UNSET` 标志判断） |
| 4 | 固件上报 `M3_DUMP_REGION_TYPE` 内存请求时驱动未处理，报 invalid mem req type | `843-ath11k-qmi-support-M3-dump-region-type.patch`（对应 OpenWrt 931） |
| 5 | 驱动向固件发送 11ax EDCA 类型 WMM 参数，老固件不支持该 WMM param type，容易触发固件崩溃 | `844-ath11k-fix-WMM-param-type.patch`（对应 OpenWrt 948，固定 `WMI_WMM_PARAM_TYPE_LEGACY`） |

## 3. 固件版本结论：固定 2.5.0.1-03982

- 对照日志：此前在 OpenWrt 6.18.68 上正常工作的 ath11k 日志加载的即为 `WLAN.HK.2.5.0.1-03982-QCAHKSWPL_SILICONZ-3`（`FW memory mode: 1`）。
- 2.7.0.1-02409（evalQ）在打全 840/841/842/843/844 后仍会在 AP peer create 时固件 fatal error，且与 OpenWrt backports 7.2 的 `ath11k_wmi_send_peer_create_cmd` 结构对照未发现驱动侧差异，判定为 2.7 固件与当前主线驱动/板级校准数据不兼容，不再采用。
- 因此固件固定为 2.5.0.1-03982，工作流在生成 rootfs 时校验 `q6_fw.b03` / `m3_fw.b02` 哈希，并在执行 `prepare-mainline-kernel.sh` 时检查补丁数量与关键改动是否生效。

## 4. 实机验证（2026-12-24，SSH 热修）

- 模块加载：`ath11k c000000.wifi: FW memory mode: 1`，固件 `WLAN.HK.2.5.0.1-03982-QCAHKSWPL_SILICONZ-3`，`phy#0`/`phy#1`、`wlan0`/`wlan1` 正常出现，无 `crash detected in wcnss`。
- 5GHz（`wlan0` → `phy0` Band 2）：`iw dev wlan0 info` 显示 `channel 149 (5745 MHz), width: 80 MHz, center1: 5775 MHz`，SSID `iNextOS-WiFi`，hostapd 状态 `AP-ENABLED`，客户端完成 `authenticated` → `associated` → `AP-STA-CONNECTED` → `EAPOL-4WAY-HS-COMPLETED`。
- 2.4GHz（`wlan1` → `phy1` Band 1）：同一 hostapd 配置切到 2.4G 后同样可正常起 AP 并连接（该板同一时间只起一个 AP）。
- 结论：驱动补丁与 2.5 固件组合下 2.4G/5G 均正常，问题闭环在驱动侧，固件版本固定 2.5。

## 5. 体积与分区说明

p16 内核槽实际为 64MiB，主线 FIT 变大属预期。FIT `load/entry` 固定为 `0x40200000`，避开 `0x44000000` U-Boot 槽缓冲；工作流同时检查未压缩 `Image < 62MiB` 与 FIT `< 64MiB`。