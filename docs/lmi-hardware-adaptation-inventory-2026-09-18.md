# lmi 整机硬件适配清单

**设备**: lmi（Redmi K30 Pro / POCO F2 Pro，SM8250）
**内核**: `7.3.0-rc2-lmi-release+`（fork `ccc007ccc/linux-sm8250-xiaomi-lmi` ⊕ torvalds master）
**rootfs**: Fedora 44 aarch64（armada/SteamOS 层）
**日期**: 2026-09-18

> 本文列出「相比一个干净的 Fedora 根文件系统 + 主线内核」多出来的所有硬件适配。
> 分两层：**内核侧**（DTS/config/驱动补丁，随 boot 镜像）和 **rootfs 支持层**（服务/脚本/配置/固件/udev）。

---

## 0. 总览

| 子系统 | 内核侧 | rootfs 侧 | 状态 |
|---|---|---|---|
| 屏幕/DRM | DTS panel + 驱动迁移 | cmdline fbcon | 已支持 |
| GPU | DTS gpu/gmu/zap | firmware | 已支持 |
| 音频 | wcd-mbhc 补丁 + TFA9874 | adsp/audio 服务 + WirePlumber | 部分支持 |
| 传感器(SSC) | `&slpi` + FASTRPC | 固件 + hexagonrpcd + libssc + iio-sensor-proxy | 加速度/磁力/罗盘可用 |
| WiFi | ath11k + sleep hook | wifi-mac 服务 + NM 配置 | 已支持 |
| 蓝牙 | qca6390-bt | firmware | 已支持 |
| USB/Type-C | DTS vbus-supply + 驱动内建 | udev + resume 恢复 | 部分支持 |
| 串口 | USB ACM gadget | serial-getty 服务 | 已支持 |
| 摄像头 | OV13B10/CAMSS/Venus | lmicam 用户态 + initramfs UVC | 部分支持 |
| 电源/电池 | PM8150B charger/FG | armada-powerd 限充 | 部分支持 |
| 双系统 | — | lmi-switch | 已支持 |

---

## 1. 内核侧适配

### 1.1 基线 / 构建
- 源码：`~/Downloads/lmi-kernel-upgrade/src`，fork `ccc007ccc/linux-sm8250-xiaomi-lmi` ⊕ `torvalds/master@22098763a10d`（7.3-rc2）。
- 构建：`KERNEL_PROFILE=release bash lmi/scripts/build-kernel.sh`，合并 `lmi/configs/m1.config` + `m1-release.config`。
- **全 `=y`，不产模块**（boot 镜像 = 内核侧全部状态）。
- 打包：`build-vX.py` 换 bootimg 的 kernel/dtb 段 + 同步 size 字段。

### 1.2 DTS 改动（`arch/arm64/boot/dts/qcom/sm8250-xiaomi-lmi.dts`）
| 项 | 内容 |
|---|---|
| 面板 | `xiaomi,lmi-ams667uu01`（60/77Hz），DSI0 + backlight |
| GPU | `&gmu`、`&gpu` enable；`&gpu_zap_shader` → `qcom/sm8250/xiaomi/lmi/a650_zap.mdt` |
| USB | typec connector `vbus-supply = <&pm8150b_vbus>`（OTG 供电） |
| 触摸 | FocalTech ft3518 @ i2c13，`gpi_dma1` `qcom,gpi-ee-offset = <0x6000>` |
| 相机 | OV13B10 @ `&cci0_i2c1` 0x10，rotation 270 |
| 传感器 | `&slpi { firmware-name = "qcom/sm8250/xiaomi/lmi/slpi.mbn"; status = "okay"; }` |
| 按键 | pwrkey/resin/gpio-keys |

### 1.3 驱动补丁
- `wcd-mbhc-v2.c` ×2：LINEOUT 移除时清 HEADPHONE 位；LINEOUT 上报时置 HEADPHONE 位（修耳机插拔/扬声器锁死）。
- panel 驱动 7.3 迁移：`devm_drm_panel_alloc()` / `drm_of_get_panel_orientation()`。

### 1.4 config 关键项（`m1.config`）
- USB 网卡（RTL8152/8153/8156、AX88179、CDC ECM/NCM、SMSC95XX、USBNET）
- USB 串口（CH341/CP210x/FTDI/PL2303）+ UAS
- 游戏手柄（xpad/betop/sony/playstation/nintendo/steam/joydev）
- `QCOM_Q6V5_PAS=y`、`QCOM_FASTRPC=y`、`QRTR*`、`QCOM_QMI_HELPERS=y`、`QCOM_PD_MAPPER=y`

### 1.5 内核 cmdline（`/proc/cmdline`）
```
clk_ignore_unused pd_ignore_unused fw_devlink=off pstore.backend=ramoops
androidboot.hardware=qcom earlycon=msm_geni_serial,0xa90000 console=tty0
consoleblank=0 systemd.mask=serial-getty@ttyGS0.service loglevel=4 kpti=off
loop.max_part=7 lpm_levels.sleep_disabled=1 reboot=panic_warm swiotlb=2048
cgroup.memory=nokmem,nosocket msm_rtb.filter=0x237 service_locator.enable=1
drm_client_lib.active=fbdev fbcon=font:TER16x32
v4l2loopback.exclusive_caps=1 v4l2loopback.max_buffers=8 lmi.profile=release
```

---

## 2. rootfs 支持层（按子系统）

### 2.1 传感器（SSC）★
- **固件**：`/lib/firmware/qcom/sm8250/xiaomi/lmi/slpi.mbn`（社区版 `yuweiyuan8/firmware-xiaomi-lmi`，sha `72d83a82…`）
- **HexagonFS**：`/usr/share/qcom/sm8250/Xiaomi/lmi/{sensors,dsp,socinfo,acdbdata}`（`sns_reg.conf`→`sns_reg_config`、`acdb`→`acdbdata` symlink）
- **二进制**：`/usr/local/bin/{hexagonrpcd,ssccli}`、`/usr/local/libexec/iio-sensor-proxy`、`/usr/local/lib64/{libssc.so.2,libhexagonrpc.so.0.4}`
- **服务**：`lmi-slpi.service`、`hexagonrpcd-sdsp.service`、`lmi-sensor-gate.service`、`iio-sensor-proxy.service`
- **脚本**：`/usr/local/sbin/{lmi-slpi-start.sh,lmi-sensor-gate.sh}`
- **udev**：`/etc/udev/rules.d/{50-fastrpc.rules,61-lmi-accel-mount-matrix.rules}`、`/usr/lib/udev/rules.d/80-iio-sensor-proxy-libssc.rules`
- **用户/组**：`fastrpc`；`/etc/ld.so.conf.d/local.conf`（/usr/local/lib64）
- **KWin**：`~/.config/kwinoutputconfig.json` `autoRotation=Always`
- 补丁：hexagonrpc v0.4.0 + hotdog 4 补丁 + readdir/refcount/listener 修复；libssc 跳过测试；iio-sensor-proxy +11 补丁 `-Dssc-support=true`
- 详见 `lmi-sensors-ssc-bringup-2026-09-18.md`

### 2.2 音频
- **服务**：`lmi-adsp.service`(sysinit)、`lmi-audio-repair.service`(multi-user)、用户级 `lmi-audio-finalize.service`
- **脚本**：`/usr/local/sbin/{lmi-adsp-start.sh,lmi-audio-repair.sh}`、`/usr/local/bin/{lmi-audio-finalize.sh,lmi-audio-follow.sh}`
- **配置**：`/etc/wireplumber/wireplumber.conf.d/51-lmi-audio.conf`（强制 S16LE/48kHz）
- **固件**：ADSP（`/lib/firmware/qcom/sm8250/adsp.mbn`）+ split 段
- 路由：`PRI_MI2S_RX -> TFA9874`（主扬声器）、`RX_CODEC_DMA_RX_0 -> WCD9380`（听筒/3.5mm）

### 2.3 显示
- 内核 DTS/panel（见 1.2）
- cmdline：`fbcon=font:TER16x32`、`drm_client_lib.active=fbdev`
- bootshim：跳 Linux 前拉低 GPIO46 panel reset（在 boot 镜像里）

### 2.4 WiFi / 蓝牙
- **服务**：`lmi-wifi-mac.service` + `/usr/local/sbin/lmi-wifi-mac.sh`（从 persist 读真实 WLAN MAC）
- **配置**：`/etc/NetworkManager/conf.d/22-wifi-mac-addr.conf`（固定 MAC + 关省电）
- **固件**：QCA6390 Wi-Fi（ath11k）+ BT（qca）
- **挂起**：sleep hook `90-lmi-resume` pre 里 unbind ath11k（绕开 resume 卡 20s），唤醒后由 `lmi-resume-recover` 重 bind

### 2.5 USB / Type-C / 手柄
- **udev**：`/etc/udev/rules.d/61-lmi-usb-nosuspend.rules`（GameSir 手柄禁 autosuspend）
- **挂起恢复**：`lmi-resume-recover` 里 USB role `none`→`host`
- 内核：DTS vbus-supply + USB 网卡/串口/手柄驱动内建

### 2.6 串口调试
- `lmi-serial-getty.service`（USB ACM getty）

### 2.7 摄像头
- **用户态**：`/var/home/armada/lmicam/{lmi-camera,lmi-isp,lmi-uvc-gadget,start.sh}`
  （OV13B10 RAW → 软件 ISP → v4l2loopback `/dev/video20` / UVC）
- **initramfs**：UVC demand-start 支持层（在 boot 镜像 `/run` tmpfs，不落 rootfs）
- 内核：OV13B10 + CAMSS + Venus

### 2.8 电源 / 电池
- `armada-powerd.service`（armada 电源策略；文档里叫 lmi-power，默认 65~70% 停充）
- 内核：PM8150B Type-C/TCPM/SMB5 charger + gen4 fuel-gauge

### 2.9 双系统切换
- `/var/lib/lmi-switch/`（`boot-android.img`/`boot-linux.img`/`dtbo-android.img`/`dtbo-zero.img` + 切换/刷写脚本 + README）
- `/usr/local/sbin/lmi-switch-android.sh`

### 2.10 休眠 / 唤醒（统一服务）
- sleep hook `/usr/lib/systemd/system-sleep/90-lmi-resume`
- `/etc/systemd/system/lmi-resume-recover.service` + `/usr/local/sbin/lmi-resume-recover`
- 处理：ath11k resume 卡顿、USB-C 重新枚举、传感器 SEE 恢复（复用 boot gate）
- 另有 armada 的 `40-armada-wake-ledger`、`50-armada-powerbutton-suspend`

---

## 3. 固件清单（`/lib/firmware/qcom/sm8250/`）
| 文件 | 用途 |
|---|---|
| `xiaomi/lmi/slpi.mbn` | 传感器 DSP（SSC/SEE） |
| `adsp.mbn` | 音频 DSP |
| `cdsp.mbn.xz` | 计算 DSP |
| `a650_zap.mbn.xz` / `xiaomi/lmi/a650_zap.mdt` | GPU zap |
| `xiaomi/lmi/venus.mbn` | 视频编解码 |
| `xiaomi/lmi/ipa_fws.mbn` | IPA |
| QCA6390 Wi-Fi / BT | ath11k / qca bt |

> 这些多为厂商签名固件，放本地 ignored 路径，不提交仓库、不随 release 分发。

---

## 4. 服务清单（lmi 相关）
| 服务 | 位置 | 触发 | 作用 |
|---|---|---|---|
| `lmi-slpi.service` | /etc | multi-user | 起 SLPI remoteproc |
| `hexagonrpcd-sdsp.service` | /etc | After lmi-slpi | FastRPC 文件服务 |
| `lmi-sensor-gate.service` | /etc | Before sddm | 会话前拉起传感器链路 |
| `iio-sensor-proxy.service` | /usr/lib | 由 gate 启动 | SSC→D-Bus |
| `lmi-adsp.service` | /etc | sysinit | 起 ADSP（音频） |
| `lmi-audio-repair.service` | /etc | multi-user | 音频 probe 修复 |
| `lmi-audio-finalize.service` | /etc/user | 用户会话 | 音频 profile/音量 |
| `lmi-wifi-mac.service` | /etc | multi-user | 固定 WLAN MAC |
| `lmi-serial-getty.service` | /etc | multi-user | USB ACM getty |
| `lmi-resume-recover.service` | /etc | sleep post | 唤醒恢复 |
| `lmi-switch-android.sh` | /usr/local/sbin | 手动 | 切回安卓 |

---

## 5. udev 规则清单
| 规则 | 作用 |
|---|---|
| `/etc/udev/rules.d/50-fastrpc.rules` | `/dev/fastrpc-*` → group fastrpc |
| `/etc/udev/rules.d/61-lmi-accel-mount-matrix.rules` | `ACCEL_MOUNT_MATRIX=-1,0,0;0,-1,0;0,0,1` |
| `/etc/udev/rules.d/61-lmi-usb-nosuspend.rules` | GameSir 手柄禁 autosuspend |
| `/usr/lib/udev/rules.d/80-iio-sensor-proxy-libssc.rules` | FastRPC 节点打 `IIO_SENSOR_PROXY_TYPE=ssc-*` |

---

## 6. 非 lmi 硬件（armada / SteamOS 层，仅供参考）
`armada-*.service` 系列、`plugin_loader.service`、`easytier@.service`、`boot.mount`/`boot-efi.mount`、`/var/mnt/{modem,bluetooth,dsp,imagefv,persist}` 挂载点、`99-armada-dhcp-timeout.conf`。

---

## 7. 已知问题 / 待办
- **环境光 / 距离**：配置过滤段匹配（`hw_platform: LMI`、`soc_id: 356`）但 SEE 没把物理传感器带起来（固件层，同 accel 换固件前的症状）。
- **陀螺仪**：LSM6DSO 带陀螺，registry 有 `lsm6dso_0.gyro`，但 libssc 0.4.4 无 gyro 接口。
- **ath11k resume 卡 20s**：目前 sleep hook 绕过，内核根治更好。
- **音频**：本机主扬声器硬件已损（Android 下确认），声学验证需换机。
- **modem(SDX55M)**：仅诊断阶段，无蜂窝。
- **启动 ~70s**：userspace 偏慢（audio-repair/gate/armada 服务），可继续优化。
- `armada-update-reserve.service` failed（非 lmi）。

---

## 8. 参考文档
- `docs/lmi-sensors-ssc-bringup-2026-09-18.md`（传感器 SSC 详细实现，含 boot gate / 休眠恢复）
- `docs/lmi-kernel-changes-and-flashing-2026-09-14.md`（内核改动 + boot 打包刷机）
- `docs/lmi-kernel-suspend-debug-plan-2026-09-15.md`（挂起诊断）
- `sensors-ssc/`（传感器补丁/固件/HexagonFS/configs/源码/二进制）
