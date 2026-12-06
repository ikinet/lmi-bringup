# lmi：Android boot 与 Linux boot 对比（2026-10-25）

样本设备：POCO F2 Pro / Redmi K30 Pro（lmi，SM8250）  
对比对象：Android 11 boot 备份 vs 主线 Linux 7.3 boot。

## 一句话结论

**容器格式相同，里面装的东西完全不同。** 两者都是 Android boot image v2（`ANDROID!` 头、4096 页、相同 load 地址），ABL 都能加载；但 Android 装的是 4.19 内核 + Android init/AVB + 多 DTB，Linux 装的是 7.3 内核 + 自定义 initramfs + 单份 lmi DTB。

## 样本与校验

| 样本 | 文件 | 大小 | MD5 |
|---|---|---:|---|
| Android 当前 boot | `backups/kit/lmi-backups-2026-09-13/boot-current-20260913.img` | 128 MiB | `d4e6e20d847c3a8e30d1cd4a1e0b625f` |
| Android 切换包 boot | `switch-kit/boot-android.img` | 128 MiB | `d4e6e20d847c3a8e30d1cd4a1e0b625f`（与上面完全相同） |
| Linux 新内核 boot | `images/boot-lmi-newkernel-20261019.img` | 27 MiB | `01a9d4ae021582489d1a815dfb631343` |
| Linux tracefs boot | `images/boot-lmi-tracefs-20261020.img` | 30 MiB | `f02d9ccd4747511ec94befd1f991e0fd` |
| Linux 切换包 boot | `switch-kit/boot-linux.img` | 27 MiB | `fcce4dbd2d1573a4c45d2590bf013331` |
| Linux 卡刷包 boot | `partition-zip/flashpkg/payload/boot.img` | 27 MiB | `33d3571b2e05a825400aa95705156d7d` |

> Android 的两个 boot 文件逐字节相同；Linux 各版本内核大小不同，但 boot 头布局一致。

## Boot image 头对比

| 字段 | Android 11 boot | Linux 7.3 boot |
|---|---|---|
| magic | `ANDROID!` | `ANDROID!` |
| header version | 2 | 2 |
| page size | 4096 | 4096 |
| header size | 1660 | 1660 |
| kernel load address | `0x00008000` | `0x00008000` |
| ramdisk load address | `0x01000000` | `0x01000000` |
| tags load address | `0x00000100` | `0x00000100` |
| dtb load address | `0x01f00000` | `0x01f00000` |
| os version / patch | 11.0.0 / 2022-06 | 16.0.0 / 2026-06 |
| kernel size | 49,832,000 | 21,546,890（gzip） |
| ramdisk size | 1,320,883 | 6,632,829 |
| dtb size | 1,613,676 | 129,107 |

**结论：ABL 看到的是同一种 boot image 格式，区别只在 payload。** Linux boot 是“借 Android boot 容器装载 Linux”的做法。

## 内核差异

| 项 | Android | Linux |
|---|---|---|
| 版本 | `4.19.325-cip131-st15-aptusitu-perf-g5eb4db41b631` | `7.3.0-rc2-lmi-release+` |
| 构建 | `#4 SMP PREEMPT Fri May 1 19:54:51 CST 2026` | `# SMP PREEMPT` |
| 编译器 | Ubuntu clang 18.1.3 + GNU ld 2.42 | Ubuntu clang 18.1.3 + LLD 18.1.3 |
| 形态 | 未压缩 ARM64 `Image`（4K pages） | gzip 压缩的 `vmlinuz` |
| 原始大小 | 49,832,000 | 57,198,600（newkernel 解压后） |

Android 是 4.19 的高通/自定义内核（字符串里带 `aptusitu`，是这台机器上实际在用的定制 Android 内核），Linux 是 7.3 的 lmi 主线 fork。两者模块、DTB 绑定、驱动模型都不兼容，不能混用。

## Ramdisk / initramfs 差异

### Android

- gzip 压缩后 1,320,883 字节，解压约 2.9 MiB
- `init`：**ELF 64-bit aarch64 静态可执行文件**，约 1.78 MiB
- 关键内容：
  - `fstab.qcom`
  - `verity_key`
  - `avb/q-gsi.avbpubkey`、`avb/r-gsi.avbpubkey`、`avb/s-gsi.avbpubkey`
  - `system/bin/e2fsck`
  - `debug_ramdisk`、`dev`、`mnt`、`proc`、`sys`、`system`
- `fstab.qcom` 里 `system` / `system_ext` / `product` / `vendor` / `odm` 都是 logical partition，并带 `avb=vbmeta_system`、`first_stage_mount`、`avb_keys=...`；`init` 里能看到 libavb、dm-verity、fs_mgr 的逻辑。
- 作用：Android first-stage init，校验 vbmeta/AVB、挂载 super 分区里的逻辑分区，然后启动 Android。

### Linux

- gzip 压缩后 6,632,829 字节，解压约 14.6 MiB
- `init`：**POSIX shell 脚本**，约 33 KiB；`init.orig` 33 KiB；`bin/busybox` 约 1.9 MiB
- 关键内容：
  - `bin/busybox`（大量 applet）
  - `bin/lmi-blkid`、`bin/lmi-key-wait`、`bin/lmi-reboot-mode`、`bin/lmi-btmgmt-public-addr`
  - `bin/switch_root` 指向 busybox
  - 没有 Android `init`、没有 AVB key、没有 `verity_key`
- `init` 开头会：装 busybox applet、建立 `blkid/findfs` 软链、挂 proc/sys/dev/run/debugfs/configfs/pstore、stage WLAN/BT 固件、设置 ACM gadget，然后按 `ubuntu-rootfs` 标签或 root spec 找到 linuxroot，挂到 `/newroot` 后 `switch_root`。
- 作用：Linux initramfs，负责把 Fedora/Armada rootfs 挂起来并切换根。

## DTB 差异

| 项 | Android | Linux |
|---|---|---|
| dtb 总大小 | 1,613,676 | 129,107 |
| FDT 数量 | **4 个**（offset 0 / 540143 / 1080282 / 1613503） | **1 个** |
| 内容 | 高通 kona 多板型 DTB 集合，首份 540,143 字节 | 单份 lmi DTB |
| 型号字符串 | 首份可见 `qcom,kona`、PCIe 等 | `Xiaomi Redmi K30 Pro / POCO F2 Pro (lmi)`、`xiaomi,lmi`、`qcom,sm8250`、`qcom,kona-mtp` |

Android 的 boot 里带多份 DTB，ABL 按 board ID 选；Linux 的 boot 里只带 lmi 这一份 DTB。

这也解释了一个关键操作：**Linux 必须把 `dtbo` 清零**。Android 启动时 ABL 会叠加 `dtbo` 分区里的 overlay；Linux 的 DTB 已经完整描述 lmi，再叠加 Android dtbo 会冲突，常见表现就是黑屏。

## cmdline 差异

**Android：**

```
console=ttyMSM0,115200n8 androidboot.hardware=qcom androidboot.console=ttyMSM0
androidboot.memcg=1 lpm_levels.sleep_disabled=1 video=vfb:640x400,bpp=32,memsize=3072000
msm_rtb.filter=0x237 service_locator.enable=1 androidboot.usbcontroller=a600000.dwc3
swiotlb=2048 loop.max_part=7 cgroup.memory=nokmem,nosocket reboot=panic_warm buildvariant=user
```

**Linux：**

```
androidboot.hardware=qcom androidboot.init_fatal_reboot_target=recovery
androidboot.memcg=1 androidboot.usbcontroller=a600000.dwc3
cgroup.memory=nokmem,nosocket earlycon=msm_geni_serial,0xa90000 kpti=off
loop.max_part=7 lpm_levels.sleep_disabled=1 msm_rtb.filter=0x237
reboot=panic_warm service_locator.enable=1 swiotlb=2048 console=ttyGS0 loglevel=7
```

主要区别：

- Android 控制台是 `ttyMSM0`，Linux 是 `ttyGS0`（USB ACM 串口）
- Android 有 `video=vfb` 虚拟 framebuffer、`buildvariant=user`；Linux 没有
- Linux 多了 `earlycon=msm_geni_serial,0xa90000`、`loglevel=7`、`kpti=off`、`init_fatal_reboot_target=recovery`
- 两边都保留了 `androidboot.hardware=qcom`、`androidboot.usbcontroller` 等高通参数

## AVB / 签名

| 项 | Android | Linux |
|---|---|---|
| boot 分区镜像 | 128 MiB 完整分区 dump | 27–30 MiB 镜像 |
| AVB 尾部 | `AVBf` 在 `size-64`（134,217,664） | 无有效尾部 |
| VBmeta | `AVB0` 在 offset 52,776,960 | 无 `AVB0` |
| 结论 | AVB 签名/校验 | 未签名（依赖 unlocked bootloader） |

Linux 镜像里也能搜索到 `AVBf` 字符串，但位置在压缩内核 payload 内，不是分区尾部的 AVB footer；也没有 `AVB0` vbmeta。

## 启动流程对比

### Android

```
ABL → boot 分区（4.19 kernel + Android first-stage init + 4 份 DTB）
    → Android init 校验 vbmeta/AVB
    → 挂载 super 里的 system/system_ext/product/vendor/odm（logical + dm-verity）
    → 启动 Android framework
```

### Linux

```
ABL → boot 分区（7.3 kernel + 自定义 initramfs + 单份 lmi DTB）
    → initramfs init：装 busybox、挂 proc/sys/dev、stage 固件、建 ACM gadget
    → 按 ubuntu-rootfs 标签找到 linuxroot
    → mount /newroot && switch_root
    → systemd 启动 Armada/Fedora
```

## 实际影响

1. **刷写位置相同**：两者都写 `boot` 分区（`/dev/disk/by-partlabel/boot`），boot 分区 128 MiB 足够。
2. **Linux 必须清 dtbo**：`dtbo-zero.img`，否则 Android dtbo overlay 会和 Linux DTB 冲突。
3. **内核/模块不能混用**：Android 是 4.19 模块，Linux 是 7.3 模块；rootfs 里的模块必须与 Linux 内核版本匹配。
4. **Android boot 不能启动 Linux rootfs，反之亦然**：init/ramdisk/rootfs 是两套完全不同的用户态。
5. **调试串口不同**：Android 走 `ttyMSM0`，Linux 走 `ttyGS0`；Linux 的 USB ACM 维护通道依赖 gadget/角色配置。
6. **回 Android**：刷回 `boot-current-20260913.img` + `dtbo-android.img`；回 Linux：刷 Linux boot + `dtbo-zero.img`。

## 复现命令

```bash
unpack_bootimg --boot_img <boot.img> --out /tmp/out
file /tmp/out/kernel /tmp/out/ramdisk /tmp/out/dtb
# Linux kernel 是 gzip vmlinuz：
gzip -dc /tmp/out/kernel | strings | grep 'Linux version'
# ramdisk 列表：
gzip -dc /tmp/out/ramdisk | cpio -it | head
# DTB：
fdtdump /tmp/out/dtb | head
```

## 相关文件

- Android 备份：`backups/kit/lmi-backups-2026-09-13/boot-current-20260913.img`
- Linux 最新 boot：`images/boot-lmi-newkernel-20261019.img`、`images/boot-lmi-tracefs-20261020.img`
- 切换套件：`switch-kit/boot-android.img`、`switch-kit/boot-linux.img`、`switch-kit/dtbo-*.img`
- 分区/刷机说明：`docs/lmi-partitions-2026-09-13.md`、`docs/lmi-armada-install-tutorial-2026-10-03.md`
