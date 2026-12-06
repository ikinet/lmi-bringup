# lmi USB 看门狗 & 休眠唤醒 USB 恢复（2026-09-19）

## 一、背景

- 目标：休眠唤醒后 USB（维护串口 ACM gadget）必须可靠恢复；异常时自动修复，修不好自动重启设备兜底。
- 历史问题：唤醒恢复逻辑把 USB-C 直接切到 host 模式（`none→host`），线还插着时 gadget 退场 → 串口/PC 链路断死，需要重插线才能恢复。

## 二、改动前的"唤醒后 USB 启动逻辑"（全貌）

1. **冷启动**：boot 镜像 initramfs 创建 configfs gadget `lmi_ubuntu`
   （ACM，vid:pid `1d6b:0104`，"LMI Ubuntu ACM"，序列号 `11525f89`）→ 绑定 UDC `a600000.usb` → ttyGS0。
   rootfs 侧 `lmi-serial-getty.service` 在 ttyGS0 上 autologin root。
   ⚠️ gadget 只在冷启动时创建；运行期若丢失，rootfs 侧没有任何重建逻辑（只能重启）。
2. **挂起前**（`/usr/lib/systemd/system-sleep/90-lmi-resume` pre）：只 unbind ath11k（避开 MHI 20s 卡顿）；USB 不动。
3. **唤醒后**（post → `lmi-resume-recover.service`，后台）：
   - ath11k 重绑、传感器恢复（boot gate）、~~USB role `none`→`host`~~（已改，见下）。
4. 角色机制：`/sys/class/usb_role/a600000.usb-role-switch/role`（device/host）。
   - device 模式：UDC 出现、gadget 自动回绑、ttyGS0 可用。
   - host 模式：UDC 消失（host 控制器 xhci 接管）；**串口不通**。
   - `echo none` 在插着线时不会停留，TCPM 会立即重判。

## 三、本次改动

### 1. 新增 USB 看门狗（手机侧）

| 文件 | 说明 |
| --- | --- |
| `/usr/local/sbin/lmi-usb-watchdog.sh` | 主脚本 |
| `/etc/systemd/system/lmi-usb-watchdog.service` | oneshot 服务（timer 调用） |
| `/etc/systemd/system/lmi-usb-watchdog.timer` | 15 秒周期，`enabled` |
| `/etc/lmi-usb-watchdog.conf` | 配置（见下） |

**检查项**（device 角色时）：gadget 完整性（ACM 功能 / config 链接 / 序列号）→ UDC 存在 → UDC 已绑定（`udc_attr`）→ ttyGS0 → getty active。
host 角色时不强行干预（只校验 gadget 完整性）。

**修复升级链**：重启 getty → role kick（`none→device`）→ UDC 重绑（重绑后重启 getty 清掉陈旧会话）。

**兜底重启**：连续 `FAIL_LIMIT`（默认 8）次修复失败 → `systemctl reboot`。
护栏：
- `/etc/lmi-usb-watchdog.no-reboot` 存在 → 永不重启；
- 本 boot 从未健康过 → 不重启（防循环）；
- 两次看门狗重启间隔 < `REBOOT_MIN_GAP`（默认 900s）→ 跳过。

**唤醒后处理**（两种触发：定时器检测到时间跳变 / `lmi-resume-recover` 调 `--post-resume`）：
- 检测到 USB-C 有伙伴设备时，按 `POST_WAKE_PREFER` 恢复角色（默认 `device`——保证串口/PC/充电链路）；
- 校验并补绑 UDC；
- `POST_WAKE_PREFER=host` 可恢复旧行为；`keep` 则完全不动角色。

### 2. `lmi-resume-recover` 修改

USB 段由：
```sh
echo none > $role; sleep 1; echo host > $role
```
改为：
```sh
timeout 60 /usr/local/sbin/lmi-usb-watchdog.sh --post-resume || true
```
备份：`/usr/local/sbin/lmi-resume-recover.bak-20260919`。

### 3. 配置文件 `/etc/lmi-usb-watchdog.conf`

```
POST_WAKE_PREFER=device   # device|host|keep
FAIL_LIMIT=8              # 连续失败多少次触发重启
REBOOT_MIN_GAP=900        # 两次看门狗重启最小间隔（秒）
```

## 四、验证记录（2026-09-19）

| 测试 | 结果 |
| --- | --- |
| 手动解绑 UDC（`echo "" > UDC`） | **7 秒**自动修复：重绑 + getty 重启 + 主机重枚举，串口往返 ✅ |
| `systemctl stop lmi-serial-getty` | **5 秒**自动修复 ✅ |
| 主机端口软件重插（xHCI port disable/enable） | 重连正常，串口往返 ✅ |

**休眠/唤醒实测**：
- 08:35:51 进入 s2idle → **09:13:19 唤醒**（约 37.5 分钟）。
- 唤醒恢复链：ath11k 重绑 ~1s；传感器 ~17s（"recovery done" 09:13:36）；USB post-resume 检查 09:13:28：**role=device 保持、gadget 完好、无需修复**。
- Pi 于 09:13:36 枚举手机（`ttyACM0` 09:13:40 创建）；09:18 串口往返 `WAKE_VERIFIED` ✅。
- 注意：手机唤醒（09:13:19）比 Pi 重启（~09:13:39）早 20 秒——**很可能是 Pi 掉电导致 USB VBUS 掉落，把手机电醒的**（typec/充电事件是唤醒源）。

## 五、重要限制与建议

- **睡眠时手机 USB 会整体从主机断开**（D+ 撤下），且 USB 控制器从未作为唤醒源（`active=0`）。
- 手机**没有 RTC**（无 `/sys/class/rtc`）→ 无法定时唤醒。
- ⇒ 当前接线（Genesys 05e3:0610 hub，仅 ganged 供电）**无法远程唤醒**，需要按电源键。
- 💡 **建议**：把手机线插到 **RTS5411 hub（0bda:5411，5 口，带 ACER 鼠标那个）**的空闲口 → 支持 per-port 断电 → 可用 `uhubctl -l 6-1 -p <port> -a cycle` 远程"软拔插"（唤醒 + 复位）。这能解锁无人值守的休眠/唤醒测试循环。

## 六、常用命令速查

```bash
# 状态
ssh lmi 'lmi-usb-watchdog.sh --status'
# 日志
ssh lmi 'journalctl -t lmi-usb-wd -n 50'; ssh lmi 'tail -30 /var/lib/lmi-usb-watchdog/state.log'
# 关兜底重启（保留修复功能）
ssh lmi 'touch /etc/lmi-usb-watchdog.no-reboot'
# 停/起看门狗
ssh lmi 'systemctl disable --now lmi-usb-watchdog.timer'
ssh lmi 'systemctl enable --now lmi-usb-watchdog.timer'
# 回滚唤醒逻辑
ssh lmi 'cp /usr/local/sbin/lmi-resume-recover.bak-20260919 /usr/local/sbin/lmi-resume-recover'
```
