# lmi — 在 Redmi K30 Pro 上跑 mainline Linux

`lmi` 是小米 Redmi K30 Pro / POCO F2 Pro（SM8250）的代号。这个仓库记录的是
**这台手机本身**的移植：把 mainline Linux（7.3.0 正式版）装上去，以及为相机、音频、
触觉、传感器、WiFi、RTC、双系统做的适配。

> **模组部分已独立出去。** 外挂 SDX55M 的驱动、bring-up 脚本、AT 中继、短信、
> 数据面守护进程都在 [`sm8250-extmodem`](../sm8250-extmodem) —— 那套东西与板子无关，
> lmi 只是它的第一份 `devices/lmi/device.conf`。

---

## 仓库分工

| 仓库 | 内容 |
|---|---|
| **本仓库** `lmi-bringup` | lmi 的整机适配：刷机、分区、音频、触觉、显示、WiFi、双系统 |
| `sm8250-extmodem` | 外挂模组平台：内核补丁、bring-up 脚本、`lmi-atd`/`lmi-sms`/`lmi-modemd`、设备档案 |
| [`linux-sm8250-xiaomi-lmi`](https://github.com/ccc007ccc/linux-sm8250-xiaomi-lmi) | 内核源码 fork（mainline 7.3.0 + lmi 设备树与驱动） |

## 目录

```
docs/       各子系统移植记录
  lmi-flash-linux-*.md            刷 Linux 的完整流程
  lmi-kernel-update-repack-*.md   boot 镜像打包（MBKP 复合容器）
  lmi-partitions-*.md             分区表
  lmi-audio-*  lmi-haptics-*  lmi-sensors-*  lmi-wifi-*
  lmi-vs-y700-dualboot-*.md       与 Y700 的双系统方案对照
patches/    与模组无关的内核补丁：显示、音频、触觉+RTC、充电、相机、qcom 杂项（8 个）
scripts/
  build/    整机镜像构建与刷写
  system/   设备侧服务（刷机切换、WiFi 修复、串口 getty、fstab 自动挂载）
configs/    内核配置变体（m1-release / m1-waydroid）
```

模组相关的补丁、配置、脚本、实验记录都不在这里，见 `sm8250-extmodem`。

## 快速开始（整机）

整棵树 = 主线基线 + 两套补丁，基线钉在 `sm8250-extmodem/kernel/base.lock`。

```sh
git clone https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git
cd linux
git checkout 22098763a10d                              # base.lock 里 lmi 那行

git apply /path/to/sm8250-extmodem/kernel/patches/common/*.patch
git apply /path/to/sm8250-extmodem/kernel/patches/devices/lmi/*.patch
git apply /path/to/lmi-bringup/patches/*.patch         # 整机这半：显示/音频/触觉/充电/相机

cp /path/to/lmi-bringup/configs/m1.config lmi/configs/   # 或 m1-release / m1-waydroid
./lmi/scripts/build-kernel.sh
```

不想手打这三行就直接用平台仓的脚本，它会把两套补丁都叠上并编：

```sh
EXTRA_PATCHES=/path/to/lmi-bringup/patches \
  KERNEL_REPO=/path/to/linux /path/to/sm8250-extmodem/kernel/scripts/build.sh lmi
```

刷机与打包见 `docs/lmi-kernel-update-repack-2026-11-14.md`。

## 硬件与软件基线

| 项 | 值 |
|---|---|
| 设备 | Redmi K30 Pro / POCO F2 Pro（`lmi`，SM8250，认证型号 M2001J11C） |
| 基带 | 外挂 **SDX55M**，PCIe `0002:01:00.0`（17cb:0306），走 MHI |
| 系统 | ArmadaOS（Fedora 系，ostree），mainline Linux 7.3.0（v7.3 标签） |
| 引导 | boot 分区用 MBKP 复合容器 + chooser 安装器，dtbo 全零 |
| 桌面 | KDE Plasma Mobile（Phone 形态） |

## 免责声明

这是个人实验记录，不是产品。脚本里硬编码了本机路径（`/home/jin/lmi`）、
设备地址（`192.168.7.2`）和分区号，照抄前请先改成你自己的。
文档里的手机号、IMEI、MAC 均已脱敏为虚构值。

## License

文档与脚本：[MIT](LICENSE)。`patches/` 下的内核补丁是 Linux 内核的衍生作品，
按 **GPL-2.0** 授权。
