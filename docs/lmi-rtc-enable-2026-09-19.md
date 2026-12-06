# lmi RTC（PMIC 实时时钟）适配记录（2026-09-19）

## 结论速览

- **RTC 硬件在**（PM8150 `pmic@0: rtc@6000`，含 alarm 寄存器 `@6100`、IRQ `pm8xxx_rtc_alarm`），驱动也编了——但一直是 **=m 模块且从未安装到系统**，所以以前没有 `/dev/rtc0`，不是"没这颗硬件"。
- 今天完成：模块装机 + 开机自动加载 → **读时间 ✓ / 闹钟 ✓ / 定时唤醒 ✓（实测误差 ~1 秒）**。
- 写时间被 **SPMI 仲裁器**拦（设计如此，见 §4）——这是高通手机的传统架构（RTC 归固件侧所有），upstream 的 offset 机制就是为此准备的。完整修法见 §5。

## 1. 背景

| 项 | 值 |
| --- | --- |
| PMIC 节点 | `c440000.spmi:pmic@0:rtc@6000`（compatible `qcom,pm8941-rtc`） |
| 驱动 | `drivers/rtc/rtc-pm8xxx.c`，`CONFIG_RTC_DRV_PM8XXX=m` |
| 构建产物 | 已有：`src/out/m1-release/modules-stage/.../rtc-pm8xxx.ko`（与 #11 内核同批构建，vermagic 一致，config 与手机零差异）。**2026-09-19：全套 1456 个模块（1.2GB）已从 staging 树部署到手机 `/lib/modules/7.3.0-rc2-lmi-release+/` + depmod** |
| 手机内核 | 7.3.0-rc2-lmi-release+ #11 |

## 2. 今天做了什么

1. **装机**：`/lib/modules/7.3.0-rc2-lmi-release+/kernel/drivers/rtc/rtc-pm8xxx.ko` + `depmod` + `/etc/modules-load.d/rtc-pm8xxx.conf`（开机自动加载）。
2. **补丁模块（实验）**：upstream 驱动有 `allow-set-time`（DT）与 nvmem-offset/UEFI 三套机制，lmi DTB 全没有 → 默认不可写。为测试，编译了强制 `allow_set_time=true` 的补丁模块（patch 在 `hacks/rtc-pm8xxx-allow-set-time.patch`）。
3. **实测结果**：
   - 读：`hwclock -r` / `/sys/class/rtc/rtc0/*` ✅
   - 闹钟：`echo +N > .../wakealarm` 设置/读回/清除 ✅
   - **定时唤醒（核心）**：设 +150s → `systemctl suspend`（s2idle）→ **150 秒后自己醒来，误差 ~1 秒**；`pm8xxx_rtc_alarm` 中断计数 +1（实锤是 RTC 叫醒的）✅
   - 写时间：❌ 被拒：`spmi spmi-0: disallowed SPMI write to sid=0, addr=0x6046`（EPERM）

## 3. 唤醒实测记录

| 轮次 | 闹钟 | 结果 |
| --- | --- | --- |
| 1 | +150s（原始模块手动加载） | 09:26:17 设 → 09:28:48 醒（+151s，精度 ~1s）|
| 2 | +110s（重启后、开机自加载"生产形态"） | 09:40:55 设 → 09:42:41 醒（±数秒内）|

- 唤醒后：WiFi/恢复链/看门狗/USB 串口 全部正常。
- 直接给结论：**"定时唤醒"能力正式可用**（无人值守测试循环从此可行）。

## 4. 为什么写不了时间（根因）

- 内核日志：`spmi spmi-0: disallowed SPMI write to sid=0, addr=0x6046`（驱动 `spmi-pmic-arb.c` 返回 `-EPERM`）。
- 机制：PMIC Arbiter 对每个 APID 记录 **write_ee（写所有者执行环境）**；该表由**固件（bootloader）配置**，RTC 控制寄存器（0x6046）的写所有权**不属于 APPS EE**（高通手机把 RTC 计数器交由固件/调制解调器侧维护）。这不是 bug，是平台设计——也解释了为什么 upstream 维护一个"不写 RTC、用 offset 表示用户时间"的机制。

## 5. 完整修法（建议下一步，不着急做）

**方案 A（推荐）：nvmem offset（upstream 正规路径）**
- DT 给 `rtc@6000` 加：
  ```dts
  nvmem-cells = <&rtc_offset>;
  nvmem-cell-names = "offset";
  ```
  其中 `rtc_offset` 可以是某个可写、掉电不丢的 nvmem cell（如 SDAM；需找/建一个合适节点）。
- 驱动行为：读时间 = raw + offset；写时间→只改 offset（不碰被保护的寄存器）；**闹钟也会减 offset**（源码已确认 `secs -= rtc_dd->offset`）→ 读/写/闹钟/唤醒全功能 + 开机时钟正确。
- 注意：这条路径需要 **原版驱动**（`allow_set_time=false`）才走 offset 逻辑——届时把补丁模块换回 stock。

**方案 B（维持现状）**：时间靠 NTP；RTC 只用来做闹钟/唤醒（已完全可用）。开机会有 ~几十秒 1972 时间窗，直到 chrony 校正。

## 6. 现状与文件

- 当前安装：补丁模块（直写尝试版）。行为差异：写仍失败（仲裁器拒），错误码 EPERM（原版为 ENODEV）。
- 保留：
  - `/root/rtc-pm8xxx.ko`（原版）
  - `/root/rtc-pm8xxx-set.ko`（补丁版）
  - `hacks/rtc-pm8xxx-allow-set-time.patch`
- 源码树：`src/drivers/rtc/rtc-pm8xxx.c` 已带补丁（未提交）。

## 7. 速查命令

```bash
# 读 RTC
hwclock -r
# 设闹钟（+N 秒）/ 查看 / 清除
echo +90 > /sys/class/rtc/rtc0/wakealarm
cat /sys/class/rtc/rtc0/wakealarm
rtcwake -d rtc0 -m disable        # 或把 wakealarm 清空
# 定时唤醒（睡 90 秒自动醒）
rtcwake -d rtc0 -m freeze -s 90
# 验证唤醒是 RTC 干的
grep pm8xxx_rtc_alarm /proc/interrupts
```


---

## 补充（2026-09-19 上午末）：SPMI 写重试风暴 → 回退原版模块

**现象**：补丁模块（allow_set_time=true）在重启后自加载约 1 分钟，内核开始刷屏：
`spmi spmi-0: disallowed SPMI write to sid=0, addr=0x6046`（RTC ctrl 寄存器），速率 ~50-110 次/秒，数小时累计 8.8 万条。

**根因**（kernel/time/ntp.c，`sync_hw_clock()`）：
- 系统时钟被 NTP 同步后（chrony 步进），内核会周期性把系统时间写入 RTC；
- **失败处理有区别**：`-ENODEV` → 直接返回（不重试）；其他错误（如我们补丁触发的 `-EPERM`）→ `retry=true`，2 秒后重试 → 由于 RTC 写被 SPMI 仲裁器永久拒绝，形成持续重试循环 + 日志风暴。
- 原版模块返回 `-ENODEV`（无 nvmem/uefi 时的 offset 路径）→ 安静跳过，所以之前从未见过此现象。

**处置**：换回**原版驱动模块**（`/root/rtc-pm8xxx.ko`，`daf6c690…`；已安装到 /lib/modules 并重启生效）。
补丁版保留在 `/root/rtc-pm8xxx-patched.ko` 供参考；源码树补丁仍未提交。

**教训**：在 RTC 写被硬件/固件拒绝的平台上，**不要启用 allow_set_time**——否则触发内核重试风暴。
当未来上 nvmem offset 方案后，set_time 会"成功"（改 offset），风暴问题自然消失。

## 补充 2：安全闹钟（lmi-sleep-guard）

- 新增 `lmi-sleep-guard.sh/.service/.timer`（5 分钟检查一次）：**始终维持一个 ≤15 分钟的 RTC 闹钟**——
  手机若因闲置自动休眠（实测会发生：约十几分钟无操作后 systemd-logind 收到休眠请求），
  最迟 15 分钟后会被 RTC 闹钟唤醒，不再出现"睡死叫不醒"。
- 已有闹钟（如手动/测试设置）时不干预；`touch /etc/lmi-sleep-guard.off` 可全局关闭；
  `/etc/lmi-sleep-guard.conf` 可改间隔（默认 15 分钟）。


---

## 最终战报（2026-09-19 中午）：nvmem offset 方案上线 = ✅ 全部打通

### 结论
- **v18 镜像已刷**（boot 分区 = `232c83e0…`）：
  - 开机 ~9 秒即从 RTC 设定正确系统时间（**离线也准**；不再是 1972 窗口）：`setting system clock to 2026-09-19T02:39:16 UTC`
  - `hwclock -r` 与系统时间差 ≤1 秒；写时间经由 offset 正常工作；跨重启验证 ×2 均准。
  - SPMI 写风暴 = 0；`Invalid SDAM` = 0。
- 回滚：`rollback-v16.sh`（或刷 v16/v12，见手机 /root/lmi-boot/）。

### 技术事实（备查）
- 存储位置：PM8150(sid0) `sdam@b100`（安卓侧由 FG/tri-led 使用；主线闲置）。
  - **总窗口 0x80（128B）；可用内存区 [0x40..0x7F]（64B）**；0x40/0x41/0x44 只读寄存器；0x80 起越界（EFBIG）。
  - cell：`rtc-offset@7c`（最后 4 字节，LE）。
  - **写入权限实测通过**（仲裁器不拦 SDAM 区；与 RTC ctrl 寄存器被拒不同）。
- offset 语义：`用户时间 = raw + offset`；`写时间`只改 offset；alarm 设置自动减 offset。
- 预写技巧：`offset = epoch(T) - raw(T)` 对同一时刻 T 恒定 → 直接预写后开机即准（±2s 级）。
- 迭代：v17（cell @0xF0）→ `Invalid SDAM offset` -22（超 0x7F）；v18（@0x7C）成功。v17 留档仅作历史。

### ⚠️ 避雷警示
- **严禁读取 `/sys/bus/nvmem/devices/qfprom0/nvmem`** —— `qfprom_reg_read` 内核 oops → panic 重启（实测 1 次）。SDAM nvmem 读取安全（需 seek ≥0x40）。

### 相关文件
- 镜像：`images/boot-mainline-lmi-v18-k73-rtc-offset-release.img`（+MANIFEST；手机 /root/lmi-boot/ 含 flash-v18.sh）
- 打包：`scripts/build-v18.py`（v16 配方 + 新 DTB；内核不变 8c099646…）
- DTS：`sm8250-xiaomi-lmi.dts` 末尾 `&pm8150_0` 块

## 附录：禁休眠（lmi-no-suspend）2026-09-19
- 需求：禁止系统休眠（屏幕熄灭不受影响）。
- 实现：`lmi-no-suspend.service` = `systemd-inhibit --what=sleep --mode=block --who=lmi-no-suspend sleep infinity`（enabled+running；DPMS 熄屏不受影响）。
- 手动放行（测试用）：`systemctl suspend -i`；或临时 `systemctl stop lmi-no-suspend`。
- 双保险：即便意外睡着，`lmi-sleep-guard` 的 ≤15min RTC 闹钟会叫醒它；想长睡眠测试先 `touch /etc/lmi-sleep-guard.off`。

---

## 补充 3：关机后自动开机 = RTC 闹钟（2026-10-28）

**现象**：不接充电器关机，过几分钟到十几分钟手机自己开机（进 Linux）。

**根因**：`lmi-sleep-guard`（每 5 分钟一次）始终维持一个 **+15 分钟**的 RTC `wakealarm`（防睡死）。
PMIC（PM8150）的 RTC 闹钟**在整机断电后依然有效**，到点会直接给整机上电（PON reason = RTC）。
关机流程从不撤销这个闹钟，所以最多 15 分钟内必然被叫醒上电。上电后 ABL 正常启动，
boot 分区是 installer 镜像但 `pureason` 不带 bit6/bit7 → 走正常启动菜单，3 秒后进 Linux。

**验证**：

```bash
cat /sys/class/rtc/rtc0/wakealarm          # 非 0 = 闹钟已挂（epoch 秒，≤15 分钟后）
journalctl -t lmi-sleep-guard -n 5         # 应看到 "armed wakealarm +15min"
```

**修复**（保留防睡死能力，只在关机前撤闹钟）：

- `lmi-rtc-clear.service`（`RemainAfterExit=yes` + `ExecStop` 清 `wakealarm`），
  由 `multi-user.target.wants` 拉起，在 `shutdown.target` 之前执行
- `lmi-sleep-guard.sh` 增加 `[ -e /run/nologin ] && exit 0`：关机过程中不再挂新闹钟（消除最后 5 秒的竞争窗口）
- installer 的「关机」也顺手清一次 `wakealarm`（initramfs 里 rtc0 模块通常没加载，属于兜底）

**另有副作用需注意**：installer 里的 sshd/httpd 若不在 `switch_root` 前停掉，会继续占用
`0.0.0.0:22` / `:80`（端口仍属于 initramfs 的进程），根系统的 sshd 抢不到端口，
表现为连 22 端口立刻被 reset。v30 起 `switch_root` 前会 `lmi-sshd stop` + `killall httpd udhcpd`。

## 补充 4：确凿证据 + 为什么第一版清闹钟没生效（2026-10-28）

### 证据：`pureason` 的 bit2 = RTC

`/proc/device-tree/chosen/pureason` 实测（4 字节，取最后一个字节）：

| 场景 | pureason | 解码 |
|---|---|---|
| 自己开机（无充电器、无人按键） | `00 08 00 04` | `0x04` → **RTC 闹钟** |
| 插着 USB 重启 | `00 08 00 41` | `0x40` 充电器/USB + `0x01` 热重启 |

时间线也对得上：19:53:45 guard 挂 `+15min` → 关机 19:54:15 → 20:08:50 自己开机（= 闹钟点 +5s）。
而且 `lmi-usb-watchdog`、`armada-*` 里没有任何 `WakeSystem=yes` 的 timer，排除了 systemd 自己挂闹钟。

### 第一版为什么没用

第一版是 `WantedBy=multi-user.target` + `RemainAfterExit=yes` + `ExecStop=清闹钟`。
journal 里只有 `SERVICE_START ... unit=lmi-rtc-clear`，**没有对应的 SERVICE_STOP** —— 关机时这个单元根本没被停止，
`ExecStop` 自然没跑。

**改成下面这种写法就好了**（实测关机时日志出现 `before=[<epoch>] after=[]`）：

```ini
[Unit]
DefaultDependencies=no
After=sysinit.target
Before=shutdown.target umount.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lmi-rtc-clear.sh
TimeoutStartSec=20
[Install]
WantedBy=shutdown.target
```

`lmi-rtc-clear.sh` 会：清所有 `/sys/class/rtc/*/wakealarm` → `rtcwake -m disable` → `sync`，
并把 `before=/after=` 写进 `/var/log/lmi-rtc-clear.log`（关机阶段 journald 可能已经停了，所以落文件）。

### 开机原因留档（initramfs + rootfs 两层）

- **initramfs**：每次开机写 `lmi-images/bootlogs/boot-NNNN/`
  （`meta.txt`、`dmesg-boot.txt`、`init-boot.log`、`pureason-boot.hex`、`dmesg-final.txt`、`init-final.log`），
  并在 `bootlogs/index.log` 追加一行：`boot-0007 reason= 电源键 pureason=0x80 charger=0 battery=57%`
- **rootfs**：`lmi-boot-reason.service` 启动时把带墙钟时间的一行追加到 `/var/log/lmi-boot.log`
  （initramfs 阶段没有 RTC 驱动，只能靠 rootfs 侧补时间）
