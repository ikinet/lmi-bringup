# POCO F2 Pro (lmi) 分区结构报告

- 日期: 2026-09-13
- 设备: POCO F2 Pro (lmi), 256 GB UFS (SK hynix), 序列号 41974e97
- 访问方式: USB (adb) + root (`su`)
- 验证方法: **GPT 原始扇区解析**（EFI 签名 @4096，4K 逻辑扇区）+ 内核 `/proc/partitions` + `/dev/block/by-name` + `/proc/mounts` 四层交叉核对
- 系统状态: 改装系统 —— 自报 V14.0.5.0.SJKCNXM / Android 12；实际 fingerprint V13.0.3.0.SJKMIXM (2022-06)、内核 `4.19.325-cip131-st15-aptusitu-perf` (2026-05-01 构建)、bootloader 已解锁 (verifiedbootstate=orange)、KernelSU 4.1.2 (ksud) + Magisk 模块 + ZygiskSU + LSPosed

## 1. UFS LUN 拓扑（6 个）

| LUN | 大小 | 用途 |
|---|---|---|
| sda | 237.2 GiB | 主分区表（34 个分区，含 super/userdata） |
| sdb | 16 MiB | xbl_4 / xbl_5 引导器 |
| sdc | 16 MiB | xbl_4bak / xbl_5bak（备份槽） |
| sdd | 32 MiB | cdt / ddr / bk31 / mdmddr |
| sde | 1 GiB | 引导链 + 固件（boot/abl/tz/modem/bt/dsp…） |
| sdf | 64 MiB | 基带 NV/EFS（modemst/fsg/mdm1m9kefs） |

## 2. sda（LUN0）34 个分区

| # | 名称 | 大小 | 说明 |
|---|---|---|---|
| 1 | switch | 8 KiB | 启动模式标记 |
| 2 | ssd | 32 KiB | 保留 |
| 3 | dbg | 32 KiB | 调试保留 |
| 4 | bk01 | 32 KiB | OTA 备份 |
| 5 | bk02 | 128 KiB | OTA 备份 |
| 6 | bk03 | 256 KiB | OTA 备份 |
| 7 | bk04 | 512 KiB | OTA 备份 |
| 8 | keystore | 512 KiB | 密钥库 |
| 9 | frp | 512 KiB | 恢复出厂保护 |
| 10 | bk05 | 2 MiB | OTA 备份 |
| 11 | misc | 4 MiB | 启动控制块 |
| 12 | bk06 | 8 MiB | OTA 备份 |
| 13 | logfs | 8 MiB | 日志 FS（挂载 /dev/logfs） |
| 14 | bk07 | 8 MiB | OTA 备份 |
| 15 | oops | 16 MiB | 内核 Oops 转储 |
| 16 | devinfo | 16 MiB | 设备信息 / 解锁状态 |
| 17 | oem_misc1 | 1 MiB | OEM 保留 |
| 18 | metadata | 16 MiB | 元数据（加密） |
| 19 | bk08 | 15 MiB | OTA 备份 |
| 20 | splash | 32 MiB | 开机 splash |
| 21 | bk09 | 32 MiB | OTA 备份 |
| 22 | persist | 64 MiB | 持久校准数据 → /mnt/vendor/persist |
| 23 | persistbak | 64 MiB | persist 备份 |
| 24 | logdump | 64 MiB | 日志转储 |
| 25 | rawdump | 128 MiB | 崩溃原始转储 |
| 26 | minidump | 96 MiB | 最小转储 |
| 27 | mtdblk | 32 MiB | 保留 |
| 28 | recovery | 128 MiB | Recovery 镜像 |
| 29 | cache | 384 MiB | 缓存（ext4） |
| 30 | exaid | 384 MiB | MIUI 扩展分区 |
| 31 | cust | 1024 MiB | 地区定制 → /cust（80% 已用） |
| 32 | super | 8704 MiB | 动态分区容器（8.5 GiB） |
| 33 | bk010 | 32 MiB | OTA 备份 |
| 34 | userdata | 231608 MiB | 用户数据（226.2 GiB，f2fs，FBE） |

## 3. sde（1 GiB，引导链 + 固件）

| 分区（含备份者标 +bak） | 大小 | 说明 |
|---|---|---|
| bk41 / bk42 / bk43 / bk45 | 104K / 256K / 3.6M / 52M | OTA 备份 |
| multiimgoem, multiimgqti (+bak) | 32 KiB ×4 | 多镜像组件 |
| qupfw (+bak) | 128 KiB | QUP 固件 |
| apdp, msadp | 256 KiB | 调试策略 |
| sec, secdata, limits, limits-cdsp | 32 KiB | 安全保留 |
| featenabler (+bak) | 128 KiB | 特性使能 |
| vbmeta, vbmeta_system, vbmeta_vendor, vbmeta_product, vbmeta_odm | 128 KiB ×5 | AVB 校验 |
| storsec | 128 KiB | 存储安全 |
| devcfg (+bak) | 256 KiB | 设备配置 |
| aop (+bak) | 512 KiB | Always-On 固件 |
| uefivarstore | 512 KiB | UEFI 变量 |
| cmnlib, cmnlib64, keymaster (+bak) | 1 MiB ×6 | 安全组件（QSEE） |
| bluetooth | 1 MiB | BT 固件 → /vendor/bt_firmware |
| dip | 1 MiB | 保留 |
| uefisecapp (+bak) | 2 MiB | UEFI 安全应用 |
| abl (+bak) | 2 MiB | bootloader 第二级（fastboot 所在） |
| tz (+bak) | 4 MiB | TrustZone |
| spunvm | 32 MiB | SPU 固件 |
| hyp (+bak) | 8 MiB | Hypervisor |
| gsort | 16 MiB | 保留 |
| dtbo | 32 MiB | 设备树覆盖 |
| logo | 64 MiB | 开机 logo |
| dsp | 64 MiB | DSP 固件 → /vendor/dsp |
| boot | 128 MiB | **内核（自定义 2026-05）** |
| modem | 448 MiB | 基带固件 → /vendor/firmware_mnt |
| mdtp (+bak) | 32 MiB | 调制解调器调试 |
| mdtpsecapp (+bak) | 4 MiB | |
| imagefv (+bak) | 2 MiB | |
| last_parti | ~64 MiB | 空闲填充 |

## 4. 其它 LUN

- **sdb/sdc**: xbl_4/xbl_5 各 7 MiB、xbl_config_4 512 KiB、xbl_config_5 1.46 MiB、last_parti ~1 MiB（sdc 为 bak 版本）
- **sdd**: ALIGN_TO_128K_1 104 KiB、cdt 128 KiB、bk31 1 MiB、ddr 2 MiB、bk32 2 MiB、mdmddr 1 MiB、last_parti 25.7 MiB
- **sdf**: ALIGN_TO_128K_2 104 KiB、modemst1/2 各 2 MiB、fsg 2 MiB、fsc 128 KiB、bk51 768 KiB、mdm1m9kefs1/2/3 各 8 MiB、mdm1m9kefsc 1 MiB、last_parti ~32 MiB

## 5. super 动态分区（LP metadata v10，双槽）

| 逻辑分区 | 大小 | dm 设备 | 挂载 |
|---|---|---|---|
| system | 3.39 GiB | dm-0 | / |
| vendor | 1.78 GiB | dm-1 | /vendor |
| product | 1.37 GiB | dm-2 | /product |
| odm | 128 MiB | dm-3 | /odm |
| system_ext | 591 MiB | dm-4 | /system_ext（叠加 KernelSU overlay） |
| （userdata）| 226.2 GiB | dm-5 | /data（f2fs，FBE，明文卷） |

## 6. 备注 / 发现

1. **bluetooth 分区怪异点**: GPT 实际 1 MiB，但 vfat 文件系统头按 64 MiB 几何制作（bytes/sector=4096, total=16384）。df 显示 64M；实际 4 个 BT 固件文件共 ~320 KiB，全部落在前 1 MiB 内，读取正常。大概率是镜像制作遗留，不影响功能。
2. sdb/sdc/sdd/sdf/sde 尾部均有 `last_parti` 填充空闲空间（小米 GPT 惯例）。
3. A-only 单槽机型：无 _a/_b；有独立 recovery；super 内部双 metadata 槽。
4. userdata 已 FBE 加密（ro.crypto.type=file）；zram0 6 GiB swap 启用中。
5. 系统为改装（KernelSU 4.1.2 + ZygiskSU + LSPosed + Magisk 模块：WorkSettingPro, droidspaces, gpu_driver_v615, im.angry.openeuicc, ipv6_defrtr_fix 等）。
6. 助手操作均为只读；仅向设备推送过一个只读查询脚本 `/data/local/tmp/lmi-parts.sh`（打印 by-name 分区实际大小）。
7. 原厂对照（LineageOS sm8250-common/lmi）: super=9126805504、boot=134217728、recovery=134217728、dtbo=33554432、cache=402653184 —— 与实机 GPT 完全一致，未见分区表改动痕迹。
