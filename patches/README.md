# lmi 整机补丁

这台手机（Redmi K30 Pro / SM8250）**除模组之外**的内核差异都在这里：显示、音频、
触觉、充电、相机、相机运行时工具、以及树根下的文档。模组那半在
`sm8250-extmodem/kernel/patches/`，两边合起来才是设备上真正在跑的那棵树。

## 基线

和平台仓**同一个基线**：`22098763a10d`（7.3.0-rc2 期间的主线，见
`sm8250-extmodem/kernel/base.lock`）。补丁是基线到「树现在长什么样」的完整增量。

以前这三个补丁是相对 `0d67227932b6`（fork 的 tip）的，那个 tip 里已经混着厂商提交，
和平台仓的基线对不上，两边没法在同一次 checkout 上叠。现在统一到主线提交。

## 复现整棵树

```sh
git clone https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git linux
cd linux && git checkout 22098763a10d

# 模组那半
git apply /path/to/sm8250-extmodem/kernel/patches/common/*.patch
git apply /path/to/sm8250-extmodem/kernel/patches/devices/lmi/*.patch
# 整机这半
git apply /path/to/lmi-bringup/patches/*.patch
```

两半改的文件不相交，顺序随意。验证和编译都走平台仓那两个脚本：

```sh
# 只验（不检出工作树、不编译），加了 VERIFY 再逐 blob 核对
KERNEL_VERIFY=1 EXTRA_PATCHES=/path/to/lmi-bringup/patches \
  KERNEL_REPO=/path/to/linux sm8250-extmodem/kernel/scripts/check-patches.sh lmi

# 编
EXTRA_PATCHES=/path/to/lmi-bringup/patches \
  KERNEL_REPO=/path/to/linux sm8250-extmodem/kernel/scripts/build.sh lmi
```

2026-12-06 实测：平台 9 个 + 整机 8 个 = 17 个补丁叠在干净基线上，
**158 个文件与 lmi 源码树逐字节一致，没有未覆盖的改动**。

同时完整编了一次（clang 18.1.3，1 h 7 min）：Image.gz 18 MB、`sm8250-xiaomi-lmi.dtb`
128 KB、1503 个 `.ko`。整机这半的驱动确实参与了编译，不是「叠上去没人用过」：

```
CC      sound/soc/codecs/tfa9874.o                    内建
CC      drivers/gpu/drm/panel/panel-samsung-ams667uu01.o
CC      drivers/power/supply/{qcom_fg,qcom_smbx}.o
CC      drivers/media/v4l2loopback/v4l2loopback.o
CC      drivers/media/platform/qcom/camss/camss-vfe-480.o
CC [M]  drivers/input/misc/aw8697.o                   模块
```

## 补丁

| 补丁 | 内容 | 文件 |
|---|---|---|
| `0001-display-msm-dsi-and-ams667uu01-panel.patch` | MSM DSI（PHY 7nm、dsi_host、fbdev）+ 面板驱动 `panel-samsung-ams667uu01.c` | 10 |
| `0002-audio-wcd938x-tfa9874-lpass.patch` | WCD938x / MBHC、`tfa9874` 功放、LPASS macro、qdsp6 路由，加 rootfs 的 PulseAudio 自动启动脚本 | 18 |
| `0003-haptics-aw8697-aw86927-and-rtc.patch` | 触觉马达 `aw8697`（新驱动）/`aw86927`，RTC pm8xxx 闹钟唤醒 | 5 |
| `0004-power-qcom-fg-smbx-and-pm8150b-nodes.patch` | 电量计 `qcom_fg`、充电 `qcom_smbx`，以及 `pm8150b.dtsi` 里 charger/fuel-gauge 两个节点（**平台仓的 DTS 引用它们**） | 7 |
| `0005-camera-camss-ov13b10-v4l2loopback.patch` | CAMSS（VFE480、CSID gen2）、`ov13b10` 传感器、`v4l2loopback`，加 `lmi/scripts/` 里四个相机/编码工具（`lmi-isp.c` 等） | 23 |
| `0006-camera-runtime-tools-and-docs.patch` | `lmi/camera-rs/`（Rust 相机运行时，含 7 400 行的 `network_runtime.rs`）与相机文档 | 38 |
| `0007-qcom-gpi-pinctrl-ufs-soundwire.patch` | GPI DMA、pinctrl-msm、UFS qcom、soundwire | 5 |
| `0008-tree-docs-and-locks.patch` | 树根的 `README.md`、`.gitignore`、`LMI-KERNEL-CHANGES-AND-FLASHING.md`、`lmi/docs/`、`lmi/locks/` | 11 |

`0005`/`0006` 有 3 万行，因为里面是整份新文件（`v4l2loopback`、`camera-rs`），
不是改动行。

## 注意

* `0004` 里的 `pm8150b.dtsi` 是**平台仓 DTS 的依赖**：lmi 的 `sm8250-xiaomi-lmi.dts`
  有 `&pm8150b_charger` / `&pm8150b_fg` 两个引用，只叠平台仓补丁时 dtc 会报
  `Label or path pm8150b_charger not found`。`build.sh lmi` 会提前拦住并提示。
* `0006` 里的 `camera-rs` 和 `lmi/docs/` 不是内核代码，只是**放在树里**的工具和文档。
  算进补丁是为了「一次 apply 就能得到设备上那棵树」，不是要求进内核。
* 补丁是实验快照，不是上游化代码。

## 许可

本目录下的补丁是 Linux 内核（GPL-2.0）的衍生作品，**按 GPL-2.0 使用**，
不受仓库根 `LICENSE`（MIT）约束。补丁头部保留原始的 `From:` / `Subject:` /
`Signed-off-by:`，转发时请一并保留。
