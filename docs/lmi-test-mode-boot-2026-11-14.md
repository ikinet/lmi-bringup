# lmi 测试模式：精简开机服务（2026-11-14）

modem 调试每轮都要重启设备，开机时间是纯开销。改之前实测：

```
systemd-analyze
  Startup finished in 1.876s (kernel) + 3min 12.6s (userspace) = 3min 14.5s
  graphical.target reached after 1min 51s
```

`systemd-analyze blame` 头部（都是 lmi 自己的 oneshot）：

| 单元 | 耗时 | 结果 |
|---|---|---|
| `lmi-wifi-mac.service` | 30.7 s | ok，但 `Before=NetworkManager.service` 把 NM 一起推迟 |
| `lmi-wifi-reconnect.service` | 30.6 s | failed |
| `lmi-bluetooth-power.service` | 20.2 s | failed（60 s 超时前退出） |
| `lmi-wifi-recover.service` | 11.8 s | failed |
| `lmi-audio-repair.service` | 8.1 s | ok |
| `lmi-sensor-gate.service` | 7.8 s | ok |

失败单元还有 `armada-guestos`、`usr-share-guestos-android.mount`、
`armada-splash-early`、`plugin_loader`、`steamos-manager`。

### 那 3 分 12 秒从哪来的

`lmi-wifi-reconnect.service` 的 `TimeoutStartSec=180`。它的脚本是 8 轮
`nmcli -w 15 connection up` + `nmcli -w 15 device connect`（每轮最多 33 s），
开机时 NetworkManager 其实早就自己连上了，这个单元却在做无用重试，最后被
systemd 在 180 s 上杀掉 —— 3 min 12.6 s ≈ 180 s + 其余并行时间，对得上。

所以做了两件事：

1. **真修**：`rootfs/armada/system_files/usr/local/sbin/lmi-wifi-reconnect.sh`
   开头加一段「已经 connected 就直接 exit 0」。它的用途是 resume 之后 wifi 掉了
   再拉回来，开机时不该干活。保留自愈能力，只去掉无用等待。
2. **测试模式屏蔽**：`lmi-test-mode.sh on` 把它连同其它无关单元一起 mask，
   双重保险。

## 做法

`scripts/lmi-test-mode.sh {on|off|status}`，在设备上用 root 执行：

- `on`：`systemctl mask` 掉测试无关的单元并立刻 `stop`；
- `off`：`unmask` 全部还原；
- `status`：只列当前 enabled 状态。

mask 落在 `/etc/systemd/system`（指向 `/dev/null` 的符号链接），不改 `/usr` 下的
单元文件，重启后仍然生效，`off` 可完全还原。

屏蔽分四组：

- **桌面/游戏栈**：`armada-guestos`、`usr-share-guestos-android.mount`、
  `plugin_loader`、`steamos-manager`、`armada-decky-sync`、`armada-flatpak-setup`、
  `armada-steamapps`、`armada-controller-type`、`armada-input-calibration`、
  `armada-rgb`、`armada-rgb-brightness-watch`。
- **外设/音频/传感器**：`bluetooth`、`lmi-bluetooth-power`、`lmi-audio-repair`、
  `lmi-sensor-gate`、`cups`、`cups-browsed`、`avahi-daemon(.socket)`。
- **自愈类**：`lmi-wifi-reconnect`、`lmi-wifi-recover`（两者都是 failed，
  真正把 wifi 拉起来的是 NetworkManager）。
- **启动即失败**：`armada-splash-early`、`abrt-*`、`smartd`。

## 刻意保留

- `lmi-wifi-mac.service`：它固定 wlan MAC。屏蔽后 MAC 变成驱动默认值，DHCP 会换
  IP，`ssh lmi`（192.168.66.109）就找不到设备了——省 30 s 但可能多花更多时间。
  如果确实要省这 30 s，先确认路由器上有 DHCP 保留，再把
  `lmi-wifi-mac.service` 加进脚本的 `UNITS_SELFHEAL`。
- `lmi-adsp` / `lmi-slpi` / `hexagonrpcd-sdsp`：不在 blame 头部，屏蔽后音频和
  传感器全废，收益不明。
- `NetworkManager` 与 wifi：modem 测试全靠 ssh 进设备。

## 结果

2026-11-14 在设备上实测（`ssh root@192.168.7.2`，USB RNDIS）：

- 屏蔽前 blame 头部：wifi-mac 30.7 / wifi-reconnect 30.6(failed) / bluetooth-power
  20.2(failed) / wifi-recover 11.8(failed) / audio-repair 8.1 / sensor-gate 7.8，
  另有 7 个 failed 单元。
- 屏蔽后 blame 头部：**wifi-mac 30.6 / usb-watchdog 5.3 / powerd 3.6 / udisks2 3.6 /
  upower 3.6 / slpi 3.4**，`systemctl --failed` = **0 loaded units**。
- 从 `systemctl reboot` 到 ssh 可登录约 120 s（含 3 s 菜单倒计时 + USB 网卡枚举）。

两个注意点：

1. `lmi-audio-repair`、`lmi-sensor-gate`、`lmi-wifi-recover`、`plugin_loader` 在
   `/etc/systemd/system` 里有**实体单元文件**（不是符号链接），`systemctl mask`
   会报 `File ... already exists`，所以脚本退化为 `disable` + `stop`，`off` 按
   `on` 时记录在 `/var/lib/lmi-test-mode/original-state` 的原始状态还原。
2. `systemd-analyze` 仍然报 `Bootup is not yet finished`：卡在 `dev-zram0.device`，
   和 modem/服务精简无关，是这套镜像本来就有的 zram swap 问题。
3. `lmi-wifi-mac` 还是 30.6 s（它 `Before=NetworkManager.service`，会连带推迟 NM）。
   这次没屏蔽它，因为要保 IP 稳定。当前镜像里 `ath11k_pci probe failed with error
   -110`，wifi 根本起不来，如果只关心 modem，把它加进 `UNITS_SELFHEAL` 可以再省 30 s。

如果 wifi 起不来导致 ssh 断，用 USB 网卡（192.168.7.2）或 Android 侧 `adb shell`
恢复，脚本本身不会动网络栈。
