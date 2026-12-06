# lmi 双系统内核更新与重打包指南

> 2026-11-14 整理，全部命令为本机实际跑通版本。设备 = 红米 K30 Pro（lmi，SM8250），
> boot 分区 `sde50`（128 MiB），dtbo 分区 `sde47`（32 MiB）。
> 双系统方案：MBKP 容器（crDroid 内核 + kShimC 菜单 + ArmadaOS 内核/DTB/initrd）。

> **2026-12-06 补**：这里写的 MBKP/KPMF 打包流程只适用于 `*-menu-*.img` 那几代镜像。
> 在役的 `boot-lmi-modem-m435onepulse-full.img` 是**普通 arm64 Image**（无菜单、无容器），换内核只替换内核段即可，见
> [`lmi-v73-kernel-flash-2026-12-06.md`](lmi-v73-kernel-flash-2026-12-06.md)。

## 0. 当前在役镜像

| 用途 | 文件 | sha256 前缀 |
|---|---|---|
| **安卓默认**（当前刷在机上） | `lmi/images/dualboot/boot-lmi-menu-v6-android-default-20261114.img` | `35f60d8b` |
| Linux 默认（同容器，仅 Default 不同） | `lmi/images/dualboot/boot-lmi-menu-v6-20261113.img` | `b3582126` |
| crDroid 原厂 boot（救砖用） | `~/Downloads/crDroidAndroid-16.0-20261031-lmi-v12.13/boot.img` | `6cfe88fe` |
| crDroid 原厂 dtbo | 同目录 `dtbo.img` | `c07c5fbc` |

菜单条目：Android 原厂 / Linux 系统 / 高级启动模式 / 设置 / 设备信息 / 重启 / 关机。
高级启动模式里 Fastboot / Recovery 重启已实测有效（kona PON SOFT_RB_SPARE 机制）。

## 1. 三条硬约束（违反任何一条都会翻车）

1. **解压后容器 ≤ ~122 MiB**。139 MiB 会触发 Android init 的
   `netbpfload-missing` 主动重启（ABL 日志看不出异常，只有 pstore 能看到）。
   当前容器 127,941,488 B（≈122.0 MiB），几乎没有余量——换的新内核若变大，
   要从别处省（initrd 已经压到 932 KB，Shim 4 MiB 固定）。
2. **dtbo 常驻 crDroid 原厂，永远不要再刷 dtbo-zero**。
   ABL 启动 MBKP 容器前要 "Apply Overlay"，全零 dtbo 没有 dt_table magic，
   ABL 直接回落 fastboot（表现为"镜像没坏却循环进 fastboot"）。
   "Linux 必须全零 dtbo" 是旧单内核流程的规则，MBKP 下 Linux 用 payload DT，
   不依赖 dtbo。**日常切换/更新只动 boot 分区。**
3. **刷写一律 `dd` + sha256 校验，不用 fastboot flash**（128 MiB 大镜像在这台机器
   的 USB 链路上出过传输损坏）。刷完必须回读哈希比对，不一致重刷。

## 2. 工作目录重建（`/tmp` 被清后从在役镜像恢复）

```bash
mkdir -p /tmp/lmi-122 && cd /tmp/lmi-122

# 2.1 从 boot.img 提取 gzip 载荷（v2 头：kernel_size 在偏移 8，载荷从 4096 开始）
python3 - <<'EOF'
import struct
f = open('/home/jin/lmi/images/dualboot/boot-lmi-menu-v6-20261113.img','rb')
f.seek(8); ks, = struct.unpack('<I', f.read(4))
open('payload.gz','wb').write(f.read()[4096-8-4:][:0] or b'')  # 见下
EOF
# 实操直接用 dd：
dd if=boot.img of=payload.gz bs=1 skip=4096 count=<kernel_size>   # kernel_size 用上面的值

# 2.2 解压得容器，再解包成条目
gunzip -c payload.gz > container.bin
UnpackTool container.bin unpacked/
# → unpacked/ 里有 BaseImage / Shim.bin / Image-01-Linux / Image-02-DTB / Image-03-Blob

# 2.3 cfg 文件照抄本文 §5（或从旧会话记录恢复）
```

工具位置（都在 Y700 源码树里，lmi 直接复用）：

```
Packer=/home/jin/CodeBuddy/home/jin/y700/armadaos-freedom/devices/lenovo-tb323fu/boot/MultiBootKernelPatcher/output/MultiBootKernelPatcher
UnpackTool=…/MultiBootKernelPatcher/output/UnpackTool
Shim 源码=/home/jin/CodeBuddy/home/jin/y700/armadaos-freedom/devices/lenovo-tb323fu/boot/kshim-success-source
```

## 3. 更新 Linux 内核

1. **新内核 Image** → 覆盖 `Image-01-Linux`（当前 68,823,048 B，7.3.0-rc2-lmi-release+）。
2. **payload DTB**：若新内核的 DTB 有实质变化，需要重新派生 `Image-02-DTB`：

   ```bash
   dtc -I dtb -O dts -o Image-02-DTB.dts <新内核的 DTB>
   # 三处补丁（行号会漂，按语义定位）：
   # ① /chosen/framebuffer@9c000000 的 status 改 "disabled"
   #    （dt_simplefb_apply() 硬校验；shim 运行时用 ABL 真实显示信息重写置回 okay）
   # ② /chosen 加 kshim,initrd-entry = <0x03>;   （指向 Image-03 initrd）
   # ③ /chosen 加 armada,root-medium = "internal";
   #    （决定条目角色 INTERNAL —— 没有它永不倒计时、焦点落 Android 原厂）
   dtc -I dts -O dtb -o Image-02-DTB Image-02-DTB.dts
   ```
   DTB 无变化就直接复用旧的（当前 129,161 B）。
3. **initrd**：精简版 busybox initramfs（busybox 919K musl 动态 + `/init`，
   cpio.gz 932 KB）。注意 busybox `--install -s` 要求 cpio 里含
   `/bin /sbin /usr/bin /usr/sbin /usr/lib`，否则 switch_root 静默失败 → 内核 panic。
4. **Shim**（只在改了 kShimC 时重编）：

   ```bash
   cd kshim-success-source
   cp configs/lmi_fb_defconfig build/lmi-fb/.config   # 先拷 defconfig
   cmake -S . -B build/lmi-fb -G Ninja -DCMAKE_BUILD_TYPE=Release   # 必须显式 -G Ninja
   ninja -C build/lmi-fb
   # 产物 build/lmi-fb/kShimC.bin 恰 4 MiB → 拷成工作目录的 Shim.bin
   ```

## 4. cfg 文件格式（`/tmp/lmi-122/xxx.cfg`）

```ini
[Pack]
Shim=Shim.bin
Output=TinyInitrdKernel        # 打包产物名，随便起
Default=Image-01               # 倒计时默认项：Image-01=Linux / Image-00=Android
Timeout=3000                   # ms；测试镜像一律 3000，0 = 永不超时

[Image-00]
Name=Android
Path=BaseImage
Type=Linux
BaseImage=true
Align=21

[Image-01]
Name=ArmadaOS
Path=Image-01-Linux
Type=Linux
BaseImage=false
Align=21
EntryOffset=0x0
DeviceTreeBlob=Image-02

[Image-02]
Name=ArmadaOS-DTB
Path=Image-02-DTB
Type=DTB
BaseImage=false
Align=3

[Image-03]
Name=ArmadaOS-Initrd
Path=Image-03-Blob
Type=Blob
BaseImage=false
Align=16

[Manifest]
Type=Manifest
```

## 5. 打包（两步）

```bash
cd /tmp/lmi-122
$Packer xxx.cfg                 # 产出 xxx.cfg 里 Output= 指定的容器文件
# 检查输出行：Output size ≈ 0x7a03b70（≈122 MiB），超了就回 §1.1 减料

python3 /home/jin/lmi/scripts/repack-mbkp-boot.py <容器文件> <输出boot.img>
# 脚本自动：gzip(-n) 容器 → 按 template 套 crDroid 原厂头（ramdisk/dtb 原样）
# → 补齐 128 MiB 全零尾（抹掉 AVB footer，不抹会被 ABL 判坏镜像）
sha256sum <输出boot.img>        # 记下，刷写后必须对上
```

产物命名惯例：`boot-lmi-menu-v<N>[-android-default]-<日期>.img`，放
`/home/jin/lmi/images/dualboot/`。

## 6. 刷写与验证

### 6.1 安卓侧（推荐，系统起来后）

```bash
adb push <boot.img> /data/local/tmp/newboot.img
adb shell 'su 0 sh -c "dd if=/data/local/tmp/newboot.img of=/dev/block/bootdevice/by-name/boot bs=4194304 conv=fsync && sync && sha256sum /dev/block/bootdevice/by-name/boot"'
# sha256 必须与本地一致，再 reboot
adb reboot
```

### 6.2 Linux 侧（ArmadaOS 跑着时）

```bash
scp <boot.img> root@192.168.66.139:/tmp/
ssh root@192.168.66.139 'dd if=/tmp/newboot.img of=/dev/disk/by-partlabel/boot bs=4194304 conv=fsync && sha256sum /dev/disk/by-partlabel/boot && reboot'
```

### 6.3 recovery 侧（安卓/Linux 都进不去时）

```bash
fastboot reboot recovery        # 这台 ABL 支持，直接进 crDroid recovery（root adb）
adb wait-for-recovery
adb push <boot.img> /tmp/
adb shell 'dd if=/tmp/newboot.img of=/dev/block/sde50 bs=4194304 conv=fsync && sha256sum /dev/block/sde50'
adb reboot                      # 普通 reboot
```

### 6.4 验证

- RTSP 摄像头全程观察：`ffmpeg -rtsp_transport tcp -i rtsp://admin:123456@192.168.66.204/stream0 -frames:v 1 snap.jpg`（菜单渲染、焦点、倒计时逐项确认）
- Linux：`ssh root@192.168.66.139`；Android：`adb shell getprop sys.boot_completed` = 1

## 7. 排错速查

| 症状 | 原因 | 处理 |
|---|---|---|
| 直接回落 fastboot | dtbo 全零（§1.2）或 boot 镜像损坏 | `fastboot reboot recovery` → dd 刷回配对镜像 |
| 安卓无限重启（bootloop） | boot 与 system 不配对（如 MIUI boot 配 crDroid） | 刷 crDroid 原厂 boot.img + dtbo.img |
| 起来后 10 s 二次重启 | 容器解压体积超限，netbpfload-missing | 读 pstore 确认，回 §1.1 减体积 |
| 菜单不倒计时、焦点在 Android 原厂 | payload DTB 缺 `armada,root-medium="internal"` 或板型未识别 | 检查 §3.2 三补丁、Shim 里 DEVICE_BOARD_LMI |
| fastboot 卡死（bulk 通道超时） | 执行过 ABL 不支持的 `fastboot fetch` | 只能长按电源键 15 s 硬复位 |
| 误用 `fastboot flash` 后怀疑损坏 | — | 永远用 dd + sha256 校验（§1.3） |

## 8. 日志通道

1. **pstore**（每次启动重置，只留最近一次）：
   `adb exec-out 'su -c "cat /sys/fs/pstore/console-ramoops-0"'`；
   ArmadaOS 里 systemd-pstore 会搬到 `/var/lib/systemd/pstore/console-ramoops-0`。
   内核启动日志/panic 现场看这里。
2. **屏幕**：RTSP 摄像头抓帧（唯一能实时看菜单和 panic 画面的渠道）。
3. **logfs**（sda13，FAT12 8 MiB）：精简 initramfs 会写 `LMIINIT.TXT`。
4. ArmadaOS：USB 复合设备 `1d6b:0104`（RNDIS 192.168.7.2 + ACM 串口）+ WiFi SSH。

---

## 9. 当日追加：开机性能 + 蓝牙三重修复（19:00 完成）

在役镜像已更新为 **`boot-lmi-menu-v6-android-default-fixbt2-20261114.img`**
（sha256 `4b919e73bb0f73b7dcfc30d0d3190b9b401a0aaccf907919b652d56b7cf90456`，已 dd 刷入并回读校验）。
修复前 67.5s → **修复后 27.8s**，failed 服务 2 → 0。

三个根因与修法：

1. **GPU zap 固件缺失**（gamescope 每次开机崩溃 4 轮，体感黑屏 ~80s）：
   从 Android super 分区（sda32 → vendor.img）提取 `a650_zap.mdt` + `.b00/.b01/.b02/.elf`，
   放入设备 `/usr/lib/firmware/qcom/sm8250/xiaomi/lmi/`（与现有 `a650_zap.mbn` 并存）。
2. **蓝牙固件时序竞争**：内建驱动 initcall 比 rootfs 挂载早 ~7.7ms，
   `/lib/firmware` 尚不存在 → 开机必 ENOENT。修法：
   `htbtfw20.tlv`（210704 B）+ `htnv20.bin`（5857 B）加入精简 initrd
   （`Image-03-Blob` 的 `/lib/firmware/qca/`），initcall 阶段即可读到。
   initrd 932,313 → 1,082,933 B（容器 122.0 → 122.15 MiB，远低于 139 危险线）。
3. **蓝牙 MAC 缺失**（QCA6390 OTP 为空，Android 侧 MAC 在 persist，Linux 无人设置）：
   `btqca.c` 在 NVM 地址与芯片读回一致时设 `HCI_QUIRK_USE_BDADDR_PROPERTY`，
   内核要求设备树提供 **`local-bd-address`**，缺失则判 UNCONFIGURED 并 `hci_dev_do_close`。
   修法：DTB bluetooth 节点（`qcom,qca6390-bt`）加
   `local-bd-address = [02 00 00 00 00 01];`（WLAN MAC `wlan_mac.bin` 的值）。

产物与源文件（持久归档，`/tmp` 清理后可恢复）：

| 文件 | 位置 |
|---|---|
| 在役镜像 fixbt2 | `lmi/images/dualboot/boot-lmi-menu-v6-android-default-fixbt2-20261114.img` |
| 中间版 fixbt（仅修固件时序，8ece043c） | 同目录 |
| 修改后 DTB（含 local-bd-address） | `lmi/kernel/boot-fixbt-20261114/Image-02-DTB-local-bdaddr.dtb/.dts` |
| 原始 DTB 备份 | `lmi/kernel/boot-fixbt-20261114/Image-02-DTB.orig.dtb` |
| 含蓝牙固件的 initrd | `lmi/kernel/boot-fixbt-20261114/Image-03-Blob-btfix.initrd` |
| 蓝牙固件原件 | `lmi/kernel/boot-fixbt-20261114/htbtfw20.tlv` `htnv20.bin` |

重放步骤（若 /tmp/lmi-122 被清）：按 §2 恢复工作目录 → 用归档的 DTB/initrd
替换 `Image-02-DTB`/`Image-03-Blob` → §5 打包（and.cfg, Default=Image-00）→ §6.2 刷写。

**遗留（可选）**：蓝牙当前地址 `01:00:00:00:00:02` 是 WLAN MAC 的字节反转
（内核按小端解释 DT 数组）。功能正常；要改为规范值需把 DT 属性写成
`[01 00 00 00 00 02]` 后重打包。