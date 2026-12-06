# lmi vs Y700：一个 boot 引导两个系统的两种做法（2026-11-13）

> 目的：Y700（TB323FU）上 ArmadaOS 的 boot 已经能**只靠一个 boot 分区**在安卓与 Linux 之间选，
> lmi 的双系统镜像却只在 `fastboot boot`（RAM 启动）下验证通过、写进分区起不来。
> 本文把 Y700 那套逐层拆开，再和 lmi 现在的产物做同口径对比，指出差在哪、哪些假设可以排除。
>
> 全程离线分析，**没有连接、没有刷写任何设备**。

---

## 0. 一句话结论

**两者的内核容器是同一套东西（MBKP + kShimC），差别全在"外面的壳"和"runtime 的能力"上。**

| | Y700 | lmi 现状 |
|---|---|---|
| 容器 | MBKP 复合容器，gzip 后放进 boot.img 的 kernel 字段 | 同 |
| 外层 | 原厂 boot v4 容器**原样复用**：整分区 96 MiB、保留 GKI 签名 + 原厂 vbmeta、重写 AVB 尾部 | 裸 v2 头 + payload，59 MiB / 128 MiB，**无 AVB 尾部、无 vbmeta、无签名** |
| 菜单 | LVGL 图形菜单 + 触摸 + 按键，选择写进 ARMADA_BACKUP 分区（记住上次） | 串口菜单（geni UART 0xa90000），无屏无触摸，不落盘 |
| 写入 | 系统内 `dd`（Y700 的 fastboot 根本没有 flash 命令） | `fastboot flash boot` |
| 验证 | 分区启动，日常在用 | 只有 `fastboot boot`（RAM）通过；分区启动从未成功 |

所以对 lmi 而言，"Y700 那样做"具体是：**把同一个已验证的载荷，按原厂 boot 的完整 AVB 结构重新封装成整分区镜像**。
这一步已经做出来了（见 §6），但**它是不是 lmi 分区启动失败的根因，现有证据还不能证明**——Y700 的证据反而排掉了几个我之前最看重的假设（见 §4）。

---

## 1. Y700 的「一个 boot 引导两个系统」到底是怎么做的

### 1.1 引导链

```
PBL → XBL/SBL → ABL（UEFI 风格）→ boot_a 的 boot.img → kShimC → 菜单 → 目标内核
```

关键前提是**免解锁方案**：`efisp` 分区里放了一个 LTBox 通过 EDL 写进去的 PE/COFF EFI 应用，ABL 每次开机都会加载它，
它在内存里给 ABL 打补丁——让 ABL 自认为已解锁（跳过 AVB 校验），对外仍报 `locked`/`green`。
`abl` 分区本身没改，所以 XBL 对 ABL 的签名校验照旧通过。

副作用：`efisp` 是这套方案的"许可证"，擦掉它 `boot_a` 里的镜像就再也起不来。

### 1.2 boot_a 里装的是什么

96 MiB 分区被**正好占满**（`/home/jin/y700-dl/boot-rollback-working.img`，100,663,296 B）：

```
[0x0000] ANDROID! boot v4 header（1584 字节 + 补零到 4096）
[0x1000] kernel = gzip(PackedKernel)                38,434,576 B
[0x24A9000] GKI boot_signature（AVB0 开头）             16,384 B   ← 原厂原样
[0x24AD000] vbmeta blob（AVB0，0x980）                  2,432 B   ← 原厂原样
[0x24AD980] 补零
[0x5FFFFC0] AVBf footer（original_image_size / vbmeta_offset 指向新位置）
```

`PackedKernel` 解压后 111,966,116 B（106.8 MiB）——**比 96 MiB 分区还大**，因为分区里存的是压缩后的。

manifest（8 条，`default=1`，`timeout=8000`）：

| # | 名称 | 类型 | flags | offset | size | DTB |
|---|---|---|---|---|---|---|
| 0 | 原厂 Android | LINUX | BASE\|EXEC | 0x0 | 39,954,944 | – |
| 1 | 机身 ArmadaOS | LINUX | EXEC\|HAS_DTB | 0x2c00000 | 64,506,368 | #4 |
| 2 | TF 卡 ArmadaOS | LINUX | EXEC\|HAS_DTB | 0x2c00000 | 64,506,368 | #5 |
| 3 | Linux 诊断模式 | LINUX | EXEC\|HAS_DTB | 0x2c00000 | 64,506,368 | #6 |
| 4/5/6 | 三份派生 DTB | DTB | – | 0x6a60000… | ~141 KB | – |
| 7 | Attached Shim | SHIM | EXEC | 0x26d0000 | 4,194,304 | – |

注意两点：

1. **三份 Linux 菜单项共用同一份内核载荷**（offset 都是 0x2c00000），只是各配一份 DTB。所以"三个 Linux 入口"不多占空间。
2. **Android 就是容器里的基镜像**（entry 0，`BASE_IMAGE`），不是从 `boot_b` 启动，也不切 A/B slot。
   `boot_b`（/dev/sde54）一直是原厂镜像，只当保险。

### 1.3 容器怎么被"劫持"

`MultiBootKernelPatcher`（`src/pack.c`）对基镜像做四件事：

- `code0` 改成 `bl shim`（`0x94000000 | (shimOffset>>2)`，Y700 的 code0 = `0x949b4000` → 目标 0x26d0000）；
- 原来的第一条 `b` 指令搬到 `code1`（`0x147dfc19`）；
- 0x10/0x18/0x20/0x28/0x30 写 image_size / flags / manifest_offset / manifest_size / shim_offset；
- shim 槽位 = `max(基镜像文件大小, 基镜像 image_size)`，且必须 < 128 MiB（BL 立即数范围，`ARM64_BRANCH_MAX_OFFSET`）。

原始 header 的五个字段另存进 manifest 的 `baseImage` 备份里，UnpackTool 可以原样还原。

### 1.4 runtime 交接（`kshim-success-source/src/core/main.c`）

- Linux 项：`arm64_boot_linux(linux_base + entry->offset, selected_dt, entry_offset)`，
  selected_dt 取该条目 `deviceTreeBlobEntry` 指向的派生 DTB（`/chosen/bootargs` 由 kShimC 用 fdtput 写）。
- Android 项：entry 0 带 `BASE_IMAGE` → `entry_offset` 强制为 4，跳到 `linux_base + 4`，也就是执行搬过去的 `code1`，
  **ramdisk / DTB 仍然是 ABL 装的那一份**（Y700 的安卓 ramdisk 在 `init_boot` 分区，boot.img 里 `ramdisk_size=0`）。
- 任一交接阶段失败 → 回落基镜像（安卓）。

### 1.5 打包链路与签名策略

`star-chart-build/build_offline_boot.py`（编排 + 离线断言）→ `repack_boot_v4.py`（容器封装）。
`repack_boot_v4.py` 的规则很值得抄：

1. `--original` **必须**是同机型同固件的原厂 boot.img，整个 4096 字节 header 原样复制，只改 `kernel_size`；
2. 布局固定：`header | kernel | 对齐 | GKI 签名 | 对齐 | vbmeta | 补零 | footer`；
3. **GKI 签名和 vbmeta 从原厂镜像逐字节复制**，只把 footer 里的 `original_image_size`/`vbmeta_offset`/`vbmeta_size` 改到新位置；
4. 写完再 `verify_signed_metadata()`：候选的 vbmeta / GKI 签名必须与参考完全一致，分区长度必须不变，vbmeta 的 RSA 签名必须能验；
5. 它明确声明：这是**恢复原签名材料**，不是重新生成 OEM 签名，改过的内容本来就不该通过通用 AVB 校验（ABL 已被内存补丁放行）。

也就是说：**镜像在结构上必须和原厂一模一样，只是"内容哈希对不上"**——这是免解锁方案能接受的最小偏离。

### 1.6 写入方式

`dd if=new_boot.img of=/dev/disk/by-partlabel/boot_a bs=1M conv=fsync`，读回校验 sha256。
Y700 的 fastboot **没有 flash / boot / set_active 命令**，只能走 EDL 或系统内 dd。

---

## 2. lmi 现状（同口径）

### 2.1 镜像结构

`/home/jin/lmi/images/dualboot/boot-lmi-dualboot-20261112-android-default.img`（61,919,232 B = 59.06 MiB / 128 MiB 分区）：

```
[0x0000] ANDROID! v2 header（1660 字节 + 补零到 4096）
[0x1000] kernel = gzip(PackedKernel)            58,595,327 B   → 解压 145,705,432 B（139.0 MiB）
[0x37E3000] ramdisk（crDroid 原厂）               1,681,131 B
[0x397E000] dtb（crDroid 原厂多 DTB）             1,634,146 B
[0x3B0D000] 文件结束 —— 没有 AVB 尾部，没有 vbmeta，没有签名
```

manifest（5 条，`default=0/1`，`timeout=3000`）：Android(0)、ArmadaOS(1) + DTB(2)、Initrd(3)、Attached Shim(4) @0x2fcb000。

### 2.2 和 crDroid 原厂 header 的逐字节差异（只有 4 处）

| 偏移 | 原厂 | dualboot | 说明 |
|---|---|---|---|
| 0x08 | 36,775,960 | 58,595,327 | kernel_size，预期内 |
| 0x2C | `0x200001aa`（16.0.0 / 2026-10） | `0x200001a6`（2026-06） | os_version **退回了旧值**（打包时 header 模板取自 installer/linux boot，不是 crDroid） |
| 0x184..0x1EC | cmdline 尾部 | 追加 `androidboot.kshim_probe=pending____…`（105 B） | 诊断槽，预期内 |
| 0x240..0x253 | `e49d1258…` | `2c071176…` | 20 字节 id，算法仍未解出（非阻塞） |

其余 3966 字节完全一致，ramdisk / dtb 与原厂逐字节相同。

### 2.3 已验证 / 未验证

- ✅ `fastboot boot`（只载入内存）：Android 路径、ArmadaOS 路径都通（2026-11-12）。
- ❌ `fastboot flash boot` 后重启：从未成功过一次。
- ⚠️ 同平台的**其它**镜像能分区启动：`boot-lmi-installer-20261103.img`（43.1 MB，解压 68.8 MB）、
  `boot-linux.img`（28.4 MB）——两者**同样没有 AVB 尾部**，这直接否掉了"必须有 AVB 尾部"的假设。

---

## 3. 差异清单

### A. 容器封装（可直接改的）

| 项 | Y700 | lmi | 影响 |
|---|---|---|---|
| 镜像大小 | = 分区 96 MiB | 59 MiB / 128 MiB | ABL 读分区时对"镜像有多长"的判断依据不同 |
| AVB 尾部 | 有，且偏移/大小重写正确 | 无 | lmi 靠"无 footer → 不校验"通过，属于运气而非设计 |
| vbmeta / GKI 签名 | 原厂逐字节保留 | 无 | lmi 上反正 verification 已关（vbmeta 分区 flags=0x3） |
| header 来源 | 原厂原样，只改 kernel_size | 原厂 + 4 处改动（含 os_version 回退） | 小 |
| 分区尾部残留 | 覆盖不到（整分区写满） | 59 MB 之后仍是旧 crDroid 内容 + **旧 footer** | 旧 footer 指向 0x263E000（40.1 MB），落在新镜像内部 → 若 ABL 读 footer 会解析到垃圾。但 installer（43.1 MB）同样跨过该点且能启动，说明 lmi 的 ABL 不看这个 footer |

### B. 平台差异（改不了，别硬套）

| 项 | Y700 | lmi |
|---|---|---|
| boot header | v4（无 load 地址、ramdisk 在 init_boot） | v2（ramdisk/dtb 在 boot.img 里） |
| ABL | 免解锁内存补丁，AVB 被放行 | 解锁 + orange，verification 关闭，unsigned 镜像可启动 |
| 分区 | A/B，`boot_b` 是原厂保险 | 非 A/B，只有 `boot`（sde50），**刷坏就卡 fastboot** |
| fastboot | 没有 flash/boot 命令 | 有，但刷写路径从未被证明可用 |
| 解压落点 | 由 ABL 决定 | 实测 **0xa0000000**（不认 header 的 kernel_addr） |

### C. runtime 能力（决定"菜单能不能用"）

| 项 | Y700 | lmi |
|---|---|---|
| 显示 | framebuffer + LVGL，有图形菜单 | `lmi_serial_defconfig` 关掉 LVGL/帧缓冲/触摸/PMIC 按键 |
| 菜单输出 | 屏幕 | geni UART 0xa90000（不是 USB ttyGS0），**用户看不到** |
| 记住选择 | `CONFIG_KSHIM_UFS_SETTINGS=y`，写 ARMADA_BACKUP（2 GiB 分区） | 未开（lmi 没留这块分区） |
| 菜单项 | 4 项（安卓 / 机身 / TF / 诊断） | 2 项（安卓 / ArmadaOS） |
| 超时/默认 | 8000 ms，默认机身 | 3000 ms，默认随镜像 |

结论：**即使 lmi 的分区启动修好了，现在的 shim 也给不出"开机选系统"的体验**——只能靠改 manifest 默认项重打包。
要做成 Y700 那样，得给 lmi 出一个带 LVGL/帧缓冲的构建，并且先把 payload DTB 的 framebuffer 节点置 `status="disabled"`
（否则 `dt_simplefb_apply()` 会直接返回 -1，整条 Linux 交接被判失败）。

---

## 4. 用 Y700 的证据重新审视 lmi 的失败假设

| 假设 | 结论 | 依据 |
|---|---|---|
| ① 分区尾部必须有 AVB footer / vbmeta | **排除** | installer(43 MB)、boot-linux(28 MB) 都没有 footer，照样分区启动 |
| ② 解压后超过分区大小会失败 | **排除（对 Y700 明确不成立）** | Y700 解压 106.8 MiB 装进 96 MiB 分区，日常在用。lmi 的 139 MiB > 128 MiB 仍可能是 SM8250 ABL 的差异，但不能再当"显然的"理由 |
| ③ 0x240 的 20 字节 id 影响启动 | **排除** | installer/linux 各有不同的 id，都能启动 |
| ④ 分区尾部残留的旧 footer 被解析成垃圾 | **弱化** | 同上，installer 也跨过 0x263E000 |
| ⑤ cmdline 里的 `androidboot.kshim_probe` 槽位 | 待查 | 长度 80 字节是 kShimC 硬要求，超长会被丢弃；不影响 ABL |
| ⑥ ABL 从 UFS 读镜像时有长度/缓冲上限（SM8250 特有） | **仍是最可疑的一条** | 已证明可分区启动的最大解压体积是 68.8 MiB（installer），双系统是它的 2.0 倍；RAM 启动走的是另一条下载路径，不能类比 |
| ⑦ os_version 从 0x200001aa 退回 0x200001a6 | 低风险 | installer 也是 0xa6 且能启动 |

**最关键的缺口**：从来没有抓到过"分区启动失败那一次"的 ABL UEFI 日志。
lmi 有 `logfs` 分区（FAT12，卷标 LOGFS，内含 `UefiLog0..4.txt` 循环缓冲），**失败那次也会写**——
只要事后能回到安卓（或刷回 stock boot 再进系统），就能把那次日志 dd 出来。之前没抓到，是因为设备卡在 fastboot 且 fastboot 的 bulk 通道死锁（`fastboot fetch` 触发），所有主机侧恢复手段（含 VBUS 断电）都无效。

---

## 5. 回来后的实验顺序（建议）

> 前提：设备现在停在 FASTBOOT 画面、`fastboot getvar` 无响应，需要**长按电源键 15 s** 硬复位。

0. **恢复可启动状态**（先保命，再实验）
   ```sh
   fastboot flash boot /home/jin/Downloads/crDroidAndroid-16.0-20261031-lmi-v12.13/boot.img
   fastboot flash dtbo /home/jin/lmi/switch-kit/dtbo-android.img
   fastboot reboot
   ```
   能进 crDroid 才算基线恢复；同时确认 `fastboot getvar product` 有回显（bulk 通道活着）。

1. **抓一次基线日志**（安卓起来后）
   ```sh
   adb shell 'su -c "dd if=/dev/block/by-name/logfs bs=8M count=1"' > /tmp/logfs_base.img
   ```
   确认能解出 `UefiLog*.txt`，并记下正常启动的行格式（后面要对比）。

2. **再试一次分区启动，并且这次一定要留下日志**
   - 优先刷 §6 的整分区 AVB 版（结构最接近原厂）；
   - 若仍失败：长按电源键 → 进 fastboot → 刷回 stock boot → 进安卓 → **立刻 dd logfs**（循环缓冲只有 5×64 KB，别等）。
   - 日志里重点看：`Total Image Read size`、`Decompressing kernel image`、`vbmeta` 相关错误、`pureason`。

3. **尺寸阶梯**（用来验证假设 ⑥）
   在不改 payload 的前提下，用 manifest 里砍掉 initrd（−18.7 MB）或换成更小的 Linux 内核做 2～3 个档位，
   找出"能分区启动的最大解压体积"。这一步只在 2 失败且日志没给出结论时才做。

4. **最后才考虑菜单体验**：出带 LVGL/帧缓冲的 kShimC（先按 §3C 处理 framebuffer 节点）。

---

## 6. 已备好的候选镜像（纯离线，未刷写）

按 §1.5 的 Y700 规则重新封装了同一个已验证载荷：

```
/home/jin/lmi/images/dualboot/boot-lmi-dualboot-20261113-avb-android-default.img   134,217,728 B
```

- 载荷（kernel/ramdisk/dtb）与 2026-11-12 那份 RAM 启动验证过的镜像**逐字节相同**；
- header 只改了 `kernel_size`，并把 `os_version` 恢复成 crDroid 的 `0x200001aa`；
- 尾部由 `avbtool add_hash_footer` 生成：`AVBf` footer + `AVB0` vbmeta（algorithm NONE、沿用 crDroid 的 salt 与两条 prop）；
- 自检：`sha256(salt ‖ 前 61,919,232 B)` = vbmeta 里的 digest，**已核对一致**；
- 生成脚本 `/home/jin/lmi/tools/build_dualboot_avb.py`，avbtool 已复制到 `/home/jin/lmi/tools/avbtool.py`。

> 它改变的是"壳"（§3A），不改变载荷。如果失败原因是 §4⑥ 那种 ABL 尺寸上限，这个镜像不会变好；
> 它的价值是把"结构不像原厂"这个变量彻底消掉，让下一次失败日志更干净。

---

## 7. 仍未解决的问题

1. lmi 分区启动失败的**直接证据**（ABL UEFI 日志）缺失 —— 这是唯一能定案的东西。
2. boot.img 0x240 处 20 字节 id 的原厂算法（已知不影响启动，但重打包时它会变，属"未解释的偏离"）。
3. lmi 要不要引入 ARMADA_BACKUP 那种 2 GiB 设置分区来"记住上次系统"（Y700 靠它，lmi 目前没有）。
4. 带 LVGL 的 kShimC 在 lmi 上的 framebuffer 来源（ABL 的 splash 资源，还是 payload DTB 自带节点）。
