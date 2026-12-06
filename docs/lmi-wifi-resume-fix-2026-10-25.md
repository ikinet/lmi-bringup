# lmi WiFi 唤醒恢复修复记录（2026-10-25）

设备：POCO F2 Pro（lmi），Armada rootfs，内核 `7.3.0-rc2-lmi-release+`  
问题：休眠唤醒后能扫描 WiFi，但无法连接之前连上的 `NeighborWiFi-5G`。

## 根因

1. **NM profile 残留过期 MAC 钉**：ath11k 重新 probe 后接口先拿到随机 MAC（`00:03:7f:12:xx:xx`），profile 里还钉着上一次的随机值；与固定 MAC `02:00:00:00:00:01` 不一致时，NetworkManager 会判定 profile 不可用，连自动连接都不尝试。
2. **快速服务不完整**：旧 `lmi-wifi-recover.sh` 只设置接口 MAC，没有清 profile 的 MAC 钉，也不检查 TX；因此它只能报 `disconnected`，实际靠旧的 `lmi-wifi-reconnect.sh` 兜底。
3. **重连顺序太晚**：旧 `lmi-resume-recover` 先做 USB role + 传感器 gate（最长 180 秒），最后才调用 WiFi 重连；所以即使网卡已恢复，也要等约 2 分钟才连上。
4. **TX 半死未处理**：ath11k 在多次 suspend/rebind 后可能出现“能扫描、`tx_packets` 不增长”的半死状态，必须 `unbind` + `bind`；旧恢复逻辑只 `bind`，无法自愈。
5. **USB 角色回退**：旧 `lmi-resume-recover` 的 USB-C 段执行 `none -> host`，唤醒后 ACM 维护串口不枚举；测试时发现 `/dev/ttyACM0` 消失，改为调用 USB 看门狗的 `--post-resume`（默认 device）后恢复。

## 修改内容

### `/usr/local/sbin/lmi-wifi-recover.sh`

- 等 `wlp1s0` 出现（最多 5 次 bind 重试）。
- 设置固定 MAC `02:00:00:00:00:01`。
- 选择一个 WiFi profile（优先 autoconnect）。
- **清掉 profile 里与当前 MAC 不一致的 `802-11-wireless.mac-address` 钉**。
- 尝试 `nmcli con up`；若仍未连接，读取 `tx_packets`：
  - TX 不增长 → 判定 TX 半死，执行 `unbind` + `bind`，重新设置 MAC 后再次连接。
- 日志标签：`lmi-wifi`。

### `/usr/local/sbin/lmi-resume-recover`

- **WiFi 不再由本脚本处理**，由 `lmi-wifi-recover.service` 并行负责；本脚本只保留 USB-C + 传感器。
- USB-C 段改为：
  - 优先调用 `/usr/local/sbin/lmi-usb-watchdog.sh --post-resume`（默认 `POST_WAKE_PREFER=device`，恢复 ACM gadget）。
  - 看门狗不存在时，回退为 `echo device > /sys/class/usb_role/a600000.usb-role-switch/role`。
- 传感器 gate 完成后，如果 WiFi 仍未连接，再调用一次 `lmi-wifi-recover.sh` 作为最后兜底。

### `/usr/lib/systemd/system-sleep/90-lmi-resume`

未改。`post)` 仍并行启动：

```
systemctl start --no-block lmi-wifi-recover.service
systemctl start --no-block lmi-resume-recover.service
```

## 验证结果

| 时间 | 测试 | 结果 |
|---|---|---|
| 12:15:16 | 连接状态下运行 `lmi-wifi-recover.service` | `mac already fixed` → `recover done: 100 (connected)` |
| 12:15:21 | 手动写入假 MAC 钉 `02:00:00:12:34:56` 后运行服务 | 日志 `clearing stale mac pin ...` → `recover done: 100 (connected)`，钉已清空 |
| 12:17:28–12:17:45 | 运行重构后的 `lmi-resume-recover` | 17 秒完成；WiFi 保持 `connected:NeighborWiFi-5G`；USB role=`device`；宿主机 `/dev/ttyACM0` 存在 |
| 12:20:15–12:20:29 | 真实 suspend/resume #1 | 唤醒后约 12 秒连回 `NeighborWiFi-5G`；快速服务 bind try2 + MAC 修正后 `100 (connected)` |
| 12:20:31–12:20:38 | 真实 suspend/resume #2 | 唤醒后约 5 秒连回；快速服务 `100 (connected)` |

真实 suspend/resume 已验证两次，WiFi 均在唤醒后 15 秒内恢复。第二次唤醒时 `lmi-resume-recover` 的传感器 gate 仍在后台运行，但不影响 WiFi；USB role 保持 `device`，宿主机 `/dev/ttyACM0` 存在。

## 镜像与校验

- 镜像：`/home/jin/lmi/images/armadaos-lmi-20261019-final.img`（24G，ext4）
- 新 SHA256：`5ea19c4f05ded32928b9c34b109ce4dea96099c3a84714637baf24cbff75bc13`
- 校验文件：`/home/jin/lmi/images/armadaos-lmi-20261022-final.sha256` 已更新
- 脚本 MD5：
  - `lmi-wifi-recover.sh` = `cd70cdf3b42be160aa89b52d624978d1`
  - `lmi-resume-recover` = `e1525f2d77a925b468ddfe9d37331a9e`

## 回滚

### 手机

```bash
cp -a /usr/local/sbin/lmi-wifi-recover.sh.bak-20261025-1215 /usr/local/sbin/lmi-wifi-recover.sh
cp -a /usr/local/sbin/lmi-resume-recover.bak-20261025-1217 /usr/local/sbin/lmi-resume-recover
systemctl daemon-reload
```

### 镜像

镜像内保留了：

```
/usr/local/sbin/lmi-wifi-recover.sh.bak-20261025-2
/usr/local/sbin/lmi-resume-recover.bak-20261025-2
```

恢复后重新挂载镜像覆盖即可。
