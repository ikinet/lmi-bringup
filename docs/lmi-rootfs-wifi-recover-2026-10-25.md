# lmi rootfs 镜像修正记录（2026-10-25）

> 后续修复（2026-10-25 12:15）：见 `lmi-wifi-resume-fix-2026-10-25.md`；本文件记录第一次服务化改造。

## 依据

- 外部修复记录：`docs/lmi-armada-fix-log-2026-10-24.md`（2026-10-21 ~ 2026-10-24）
- 目标镜像：`images/armadaos-lmi-20261019-final.img`（24G，ext4，label `ubuntu-rootfs`）

## 已写入镜像的改动

| 文件 | 权限 | 说明 |
|---|---|---|
| `/usr/local/sbin/lmi-wifi-recover.sh` | 0755 root:root | 独立的 WiFi 快速恢复脚本（bind ath11k + 固定 MAC + 触发 NM 连接） |
| `/etc/systemd/system/lmi-wifi-recover.service` | 0644 root:root | oneshot 服务，`WantedBy=multi-user.target` |
| `/etc/systemd/system/multi-user.target.wants/lmi-wifi-recover.service` | symlink | 开机兜底启用 |
| `/etc/lmi/wifi-mac.conf` | 0644 root:root | `WIFI_FIXED_MAC=02:00:00:00:00:01` |
| `/usr/lib/systemd/system-sleep/90-lmi-resume` | 0755 root:root | `post)` 分支先 `--no-block` 启动 `lmi-wifi-recover.service`，再启动 `lmi-resume-recover.service` |

备份（镜像内）：`/usr/lib/systemd/system-sleep/90-lmi-resume.bak-20261025`

## 与文档的差异

文档“最终状态”写 WiFi MAC 为 `02:00:00:12:34:56`，但镜像内既有配置会把它覆盖：

- `/etc/NetworkManager/conf.d/22-wifi-mac-addr.conf` 设置了 `wifi.cloned-mac-address=02:00:00:00:00:01`
- `/usr/local/sbin/lmi-wifi-mac.sh` 也固定为原厂 MAC `02:00:00:00:00:01`

因此本镜像的 `/etc/lmi/wifi-mac.conf` 采用 `02:00:00:00:00:01`，与 NM 最终生效值一致，避免服务日志与实际 MAC 不符。设备当前 `/etc/lmi/wifi-mac.conf` 仍为 `02:00...`，但实际运行 MAC 同样是 `02:00...`（被 NM 覆盖）。

## 校验值

| 项 | 值 |
|---|---|
| `lmi-wifi-recover.sh` md5 | `5eb012a2294414b63deceb02e372911f` |
| `lmi-wifi-recover.service` md5 | `3af8179bde5e382b30ec1acc41748de2` |
| `wifi-mac.conf` md5 | `63db3bf6c59432f5de6df3b21c4303cc` |
| 镜像 sha256 | `5e7f4c15cb76038e9e365b81cd3baf65b3089ad7a997e040909d650e0a4d8241` |

SELinux：设备 `getenforce` 为 `Disabled`，镜像内也没有 `security.selinux` xattr，未额外处理标签。

## 回滚

镜像内：

```bash
cp -a /usr/lib/systemd/system-sleep/90-lmi-resume.bak-20261025 /usr/lib/systemd/system-sleep/90-lmi-resume
rm -f /usr/local/sbin/lmi-wifi-recover.sh /etc/systemd/system/lmi-wifi-recover.service /etc/lmi/wifi-mac.conf
rm -f /etc/systemd/system/multi-user.target.wants/lmi-wifi-recover.service
```
