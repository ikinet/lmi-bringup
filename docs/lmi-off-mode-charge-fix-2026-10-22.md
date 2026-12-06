# 关机充电自动开机问题：定位与修复

设备：POCO F2 Pro（`lmi`，SM8250），Armada 系统，内核 `7.3.0-rc2-lmi-release+`
Bootloader：`unlocked:yes`、`secure:yes`、单槽位 A-only

## 一、结论

**是 bootloader/ABL 控制的。** 而且这台机器的 ABL **不理会** `off-mode-charge` 开关 —— 只要检测到 VBUS，就无条件加载 `boot` 分区。

`boot` 分区（内核 + initramfs）本身不决定"要不要开机"，它只决定"开机之后干什么"。所以单纯改 boot 镜像不可能阻止开机，唯一能在 boot 层面做的事是：**开机后不进入系统，停在充电界面**。

## 二、证据链

### 1. ABL 的开关设了但无效

```
fastboot getvar off-mode-charge        -> 0   （默认，关机插电就完整开机）
fastboot oem off-mode-charge 1         -> OKAY
fastboot getvar off-mode-charge        -> 1   （且重启 bootloader 后仍为 1，已持久化）
fastboot getvar charger-screen-enabled -> 1   （跟随自动置位）
```

设置之后**行为完全没变**。

### 2. ABL 确实知道这是充电器触发的上电，但仍然启动

`/proc/device-tree/chosen/pureason` 是 ABL 写入的开机原因（u32 大端）：

| 启动方式 | pureason | LSB |
|---|---|---|
| 充电器插入（关机状态） | `00 08 00 40` | `0x40` |
| `reboot` 热重启 | `00 08 00 41` | `0x41` |
| 电源键开机（不插线） | `00 08 00 80` | `0x80` |

位定义：

```
BIT7 (0x80) = 电源键 KPDPWR
BIT6 (0x40) = USB / 充电器触发上电
BIT0 (0x01) = 热重启 / 软复位
高 16 位 0x0008 = 恒定基址
```

充电那次的上电原因里**只有 0x40、没有 0x80**，说明 ABL 完全清楚这是充电器触发的，却依然走了正常启动路径。运行时 cmdline 里也**没有任何** `androidboot.mode=charger` / `androidboot.bootreason`。

### 3. 排除的其他可能

| 方向 | 结果 |
|---|---|
| systemd / Linux 服务能控制 | 否。`poweroff.target` disabled，无任何 charger unit |
| `off-mode-charge` 存在 `misc` 分区 | 否。misc 前 2KB 全 0 |
| 存在 `devinfo` / `uefivarstore` | 否。均搜不到 off-mode 相关变量 |
| 从 ABL 二进制逆向 | `abl` 是 ELF 但正文 <1MB 且搜不到 `fastboot`/`OKAY` 明文，不可行 |
| 运行时读 PON 原因寄存器 | 不可行。`pm8941_pwrkey` 在 probe 时已清零 `0x80b/0x80c/0x80d` |

### 4. 关机是真断电，不是假关机

```
shutdown system down  lmi  Thu 21:02 - 21:02 (00:00)
reboot   system boot  lmi  Thu 21:02  still running
```

21:02:16 干净断电，42 秒后完整启动。排除"关机没真断"的干扰。

## 三、修复方案：在 initramfs 里拦截

ABL 不给开关，那就让内核起来后**不进入系统**。

### 判断逻辑

```sh
# /chosen/pureason 第 4 字节即 LSB
LSB = dd(bs=1, skip=3, count=1)
if LSB == 0x40      -> 充电器触发的上电 -> 进充电模式
else                -> 正常启动（电源键 0x80 / 热重启 0x41 都不拦）
```

用 `0x40` 精确匹配而不是位测试，是为了让 `0xC0`（充电时按电源键）和 `0x41`（充电时重启）都走正常启动。

### 改动内容

对 `boot` 分区里的 initramfs `init` 做了两处修改：

1. 新增 `lmi_charger_boot()` / `lmi_charger_read()` / `run_charger_mode()`
2. 在 `setup_acm_gadget || true` 之后插入分流：

```sh
if ! cmdline_has lmi.nochargermode; then
  if lmi_charger_boot; then
    run_charger_mode
    log_msg "charger_mode_done"
  fi
fi
```

充电模式的界面（写 `/dev/tty0`，每 5 秒刷新，读 `qcom-battery/capacity`）：

```
        LMI CHARGING MODE

        Battery : 19%
        Charger : 1

        Press POWER to start the system
```

按电源键 → 退出循环 → 继续正常 `switch_root` 进系统。
加 `lmi.nochargermode` 到 cmdline 可以完全关闭该行为。

### 打包参数

完全对齐原镜像头，只替换 ramdisk：

```
header_version 2 / pagesize 4096 / os_version 16.0.0 / os_patch_level 2026-06
kernel_offset 0x8000 / ramdisk_offset 0x1000000 / tags_offset 0x100 / dtb_offset 0x1f00000
cpio -H newc -R 0:0 + gzip -9
```

写入后回读校验：分区 md5 = 镜像 md5 = `7e6fd29fa04fbaceaee1191974fdccc3`

## 四、验证结果

| 场景 | 结果 |
|---|---|
| `reboot` 热重启（`0x41`） | 正常进系统，未误拦截 ✅ |
| `poweroff` 后自动上电（`0x40`） | 不进系统；USB 仅剩 ACM 两个接口、无网络接口 ✅ |

## 五、回滚

原镜像备份在两个位置：

- 手机：`/root/boot-backup.img`
- 本机：`/tmp/boot-backup.img`（建议另存）

恢复方式（二选一）：

```bash
# 手机还在系统里
dd if=/root/boot-backup.img of=/dev/disk/by-partlabel/boot bs=4M conv=fsync

# 只能进 fastboot 时
fastboot flash boot boot-backup.img
```

## 六、遗留说明

- 该方案下内核仍会启动，功耗高于真正的 ABL 充电模式（后者只跑 bootloader）
- 充电界面是文本控制台（fbcon），不是图形化充电动画
- 如果希望彻底不启动内核，只能改 ABL，但本机 ABL 的 off-mode-charge 实现已确认不可用
