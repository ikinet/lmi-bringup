# lmi 传感器（SLPI/SSC）内核 + 用户态 实现文档

**日期**: 2026-09-18
**设备**: lmi（Redmi K30 Pro / POCO F2 Pro，SM8250）
**目标**: 让重力/加速度计、磁力计、罗盘可用（自动旋转等）
**结果**: ✅ 加速度计（重力）、磁力计、罗盘工作；自动旋转正常。环境光/距离未起来，陀螺仪 libssc 不暴露。

---

## 0. 结论速览

| 传感器 | 状态 | 说明 |
|---|---|---|
| 加速度计（重力） | ✅ | 自动旋转正常，KWin `autoRotation=Always` |
| 磁力计 | ✅ | ~几十 μT |
| 罗盘 | ✅ | 由磁力计+加速度计融合，输出角度 |
| 环境光 | ❌ | SEE 返回 `No 'ambient_light' sensor available` |
| 距离 | ❌ | SEE 返回 `No 'proximity' sensor available` |
| 陀螺仪 | ⚠️ | LSM6DSO 带陀螺，registry 有 `lsm6dso_0.gyro`，但 libssc 0.4.4 无 gyro 接口 |

**数据流**：
```
传感器硬件(LSM6DSO/...) --I2C/SPI--> SLPI(传感器DSP)固件 SEE
   --QMI over QRTR(service 400)--> libssc --> iio-sensor-proxy --D-Bus(net.hadess.SensorProxy)--> KWin
   同时 SEE 通过 FastRPC 反向隧道向 hexagonrpcd 读写 registry 文件（HexagonFS）
```

**关键结论（血泪）**：
1. **SLPI 固件版本决定物理传感器是否被带起来**。手机 `modem` 分区自带的 `slpi.mbn`（我们提取的 sha `47003a4e…`）不带 lmi 的 accel；换成社区 `yuweiyuan8/firmware-xiaomi-lmi` 的 `slpi.mbn`（sha `72d83a82…`）后 accel/mag 立即出现。
2. **hexagonrpcd 必须用 v0.4.0**：当前主线 hexagonrpc v0.5.0 移除了 `interp2` 方法格式，与 lmi 2022 固件不兼容（报 `Unsupported handle: 0xFFFFFFFF`）。
3. hexagonrpcd 需要**写支持**（hotdog 的 4 个补丁）才能让 SEE 完成 registry 初始化；还需要虚拟目录 `readdir` 和 fd 引用计数修复（否则 SEGV / ENOSYS）。
4. **Fedora 自带的 iio-sensor-proxy 3.8 没链 libssc**，必须自己用 `-Dssc-support=true` + Dylan Van Assche/hotdog 的补丁重编。
5. **KWin `autoRotation` 默认 `InTabletMode`**，手机没有平板模式开关 → 永远不旋转；改成 `Always`。
6. **mount matrix**：lmi 的 LSM6DSO 朝向是 `x:-x y:-y z:+z`（绕 Z 180°），固件给的是全 0，需要用 udev `ACCEL_MOUNT_MATRIX` 修正，否则画面倒着。

---

## 1. 内核侧（v16）

### 1.1 DTS
`arch/arm64/boot/dts/qcom/sm8250-xiaomi-lmi.dts` 增加：
```dts
&slpi {
	firmware-name = "qcom/sm8250/xiaomi/lmi/slpi.mbn";
	status = "okay";
};
```
- `sm8250.dtsi` 里 `slpi: remoteproc@5c00000`（`qcom,sm8250-slpi-pas`）本就存在，`glink-edge/fastrpc`（label=`sdsp`）也齐全，只需在 lmi DTS 里启用。
- `qcom_q6v5_pas` 驱动已支持 `qcom,sm8250-slpi-pas`，无需改驱动。

### 1.2 配置
`lmi/configs/m1.config`：
```
CONFIG_QCOM_FASTRPC=y        # QCOM_Q6V5_PAS=y 原本就有
```
（本项目驱动全用 `=y`，不产模块；详见 `lmi-kernel-changes-and-flashing-2026-09-14.md` §6。）

### 1.3 编译/打包/刷入
```sh
KERNEL_PROFILE=release bash lmi/scripts/build-kernel.sh
# 产物: out/m1-release/arch/arm64/boot/Image.gz
#       out/m1-release/arch/arm64/boot/dts/qcom/sm8250-xiaomi-lmi.dtb
```
照 `build-v16.py` 打 boot 镜像、`dd` 到 `/dev/disk/by-partlabel/boot` + 读回校验。

**v16 副作用**：启用 SLPI 后 remoteproc 索引变化（`slpi=remoteproc0`、`adsp=remoteproc1`），`/usr/local/sbin/lmi-adsp-start.sh` 和 `lmi-audio-repair.sh` 原来硬编码 `remoteproc0` 会导致 ADSP 起不来、音频失效。已改为按 `/sys/class/remoteproc/*/name` 查找。**任何脚本都不要硬编码 remoteprocN**。

---

## 2. 固件（社区版 slpi.mbn）★关键

来源：`https://github.com/yuweiyuan8/firmware-xiaomi-lmi`
```
lib/firmware/qcom/sm8250/xiaomi/lmi/slpi.mbn        # 7,869,796 B, sha256 72d83a82cd49cb37527fc2e5f1c0bd3521aabc021bdd1af2e50660e2708df233
lib/firmware/qcom/sm8250/xiaomi/lmi/slpir.jsn
lib/firmware/qcom/sm8250/xiaomi/lmi/slpiu.jsn
```
安装到设备：
```
/lib/firmware/qcom/sm8250/xiaomi/lmi/slpi.mbn
```

**备选**（不推荐，可能不带传感器）：从手机 `modem` 分区（vfat）`/image/` 取 split 固件 `slpi.mdt`+`slpi.b00..b20`，用 `pil-squasher` 压成 `slpi.mbn`（`~/Downloads/lmi-armada/scripts/pil-squasher`）。我们这样得到的 sha 是 `47003a4e…`，**accel 不出现**。

---

## 3. HexagonFS 树（SEE 通过 FastRPC 读写的文件）

用社区仓库的 `usr/share/qcom/sm8250/Xiaomi/lmi/`：
```
/usr/share/qcom/sm8250/Xiaomi/lmi/
├── sensors/
│   ├── config/            # 47 个 *.json（传感器配置）
│   ├── registry/          # 171 个 registry 条目（含 bmi26x_0.accel.config 等）
│   ├── sns_reg_config     # 主 registry 配置
│   └── sns_reg.conf -> sns_reg_config   # hexagonrpcd 期望的名字（symlink）
├── dsp/
│   ├── sdsp/              # SEE 库（fastrpc_shell_2, sns_bring_to_ear.so, ...）
│   └── cdsp/
├── socinfo/               # soc_id, revision, platform_version, platform_subtype, hw_platform
├── acdbdata/              # adsp_avs_config.acdb
└── acdb -> acdbdata       # hexagonrpcd 期望的名字（symlink）
```

hexagonrpcd 的映射（v0.4.0 + hotdog 布局）：
```
/vendor/etc/sensors/config      -> <prefix>/sensors/config/
/mnt/vendor/persist/sensors/registry/registry -> <prefix>/sensors/registry/   （注：hotdog 布局把 .../registry 直接映射到 <prefix>/sensors/）
/vendor/etc/sensors/sns_reg_config -> <prefix>/sensors/sns_reg.conf
/sys/devices/soc0               -> <prefix>/socinfo/
/usr/lib/qcom/adsp              -> <prefix>/dsp/sdsp
/vendor/etc/acdbdata            -> <prefix>/acdb/
```

**权限**：整棵树要对 `fastrpc` 用户可读写（SEE 会写 registry/temp 文件）：
```
chmod -R a+rwX /usr/share/qcom/sm8250/Xiaomi/lmi
```

---

## 4. hexagonrpcd（FastRPC 反向隧道文件服务）

**必须 v0.4.0**（interp2 兼容）。源码：`https://github.com/linux-msm/hexagonrpc` tag `v0.4.0`。

### 4.1 写支持补丁（来自 `Sr-0w/hotdog-linux-bringup` 的 aport）
`hotdog/aports/main/hexagonrpcd/`：
```
0001-serve-writable-files.patch        # fwrite、可写文件、创建目录、hotdog 布局
0002-implement-fremove.patch           # 文件删除
0003-raise-listener-input-limit.patch  # listener 输入缓冲 256B -> 64KB
0004-support-extended-frename.patch    # rename + 扩展方法
```
按顺序 `git apply`。**没有这些补丁时 SEE 会在 `SNS_REG_INIT` 崩溃，并报 `Could not find local interface sns_registry`。**

### 4.2 额外修复（本项目补充，必需）
- **虚拟目录 readdir**：`hexagonfs_virt_dir.c` 增加 `virt_dir_readdir`，`hexagonfs_fd` 加 `dir_idx` 字段。否则 SEE 枚举目录时 `Could not read from directory: Function not implemented`(ENOSYS) → 崩溃。
- **fd 引用计数**：`hexagonfs.h` 加 `refcount`；`allocate_file_number` 自增、`hexagonfs_close` 减到 0 才释放。修 `hexagonfs_openat` 打开已分配 fd（如 `/`）被重复登记、close 后根 fd 悬挂的 use-after-free（gdb 证实）。
- **listener 空指针防护**：`return_for_next_invoke` 里 `returned==NULL` 时 `outbufs_len=0`，避免未实现方法后 `outbufs_calculate_size(NULL)` 崩溃。
- **虚拟根 `sns_reg_version` 映射**（`rpcd_builder.c`）：可选，SEE 会尝试写它。

构建：
```sh
cd hexagonrpc && git checkout v0.4.0
# 应用 hotdog 4 补丁 + 上述修复
meson setup build && ninja -C build
sudo ninja -C build install      # /usr/local/bin/hexagonrpcd, /usr/local/lib64/libhexagonrpc.so*
```

### 4.3 服务
`/etc/systemd/system/hexagonrpcd-sdsp.service`（来自上游 `data/`）：
```
[Unit]
Description=Server for FastRPC remote procedure calls from Qualcomm SDSP
ConditionPathExists=/dev/fastrpc-sdsp
[Service]
ExecStart=/usr/local/bin/hexagonrpcd -f /dev/fastrpc-sdsp -d sdsp -s
Restart=always
User=fastrpc
Group=fastrpc
[Install]
WantedBy=multi-user.target
```
需要 `fastrpc` 用户/组 + udev 规则让设备可访问：
```
/etc/udev/rules.d/50-fastrpc.rules
KERNEL=="fastrpc-*", GROUP="fastrpc", MODE="0660"
```
`/usr/local/lib64` 要进 ldconfig（`/etc/ld.so.conf.d/local.conf`）。

---

## 5. SLPI 开机自启

boot 早期 rootfs 未挂载，固件读不到 → 需要用户态拉起：
```
/usr/local/sbin/lmi-slpi-start.sh   # 遍历 /sys/class/remoteproc/*/name 找 slpi，echo start
/etc/systemd/system/lmi-slpi.service (WantedBy=multi-user.target)
```

---

## 6. libssc（QMI over QRTR 访问 SSC）

源码：`https://codeberg.org/DylanVanAssche/libssc`（0.4.4）。
- 依赖：`glib2-devel gobject-introspection-devel libqmi-devel protobuf-c-devel protobuf-c-compiler protobuf-compiler`
- 编译时跳过 `mocking`/`tests` 子目录（需要 Python 依赖）：
  编辑 `meson.build` 注释掉 `subdir('mocking')`、`subdir('tests')`。
```sh
meson setup build && ninja -C build && sudo ninja -C build install
# /usr/local/bin/ssccli, /usr/local/lib64/libssc.so*
```

验证：
```sh
sudo ssccli --sensor=accelerometer --timeout=10
# Accelerometer sensor measurement: X=.. Y=.. Z=.. m/s²
```

---

## 7. iio-sensor-proxy（带 SSC，暴露到 D-Bus）

**Fedora 自带的 3.8 没链 libssc**，必须重编。
源码：`https://gitlab.freedesktop.org/hadess/iio-sensor-proxy`，commit `fe56bdba1243cc5f6a652eb75d11ae1d1957ff7e`。
补丁：`hotdog/aports/temp/iio-sensor-proxy/0001..0011`（Dylan Van Assche 的 SSC 支持 + hotdog 修复）：
- `0001` 依赖 libssc、发现 FastRPC 设备
- `0002..0005` proximity/light/accelerometer/compass 的 SSC 驱动
- `0006` udev 规则（FastRPC 节点打上 `IIO_SENSOR_PROXY_TYPE=ssc-*`）
- `0008` service 加 `AF_QIPCRTR`（libssc 用 QRTR，systemd 默认锁地址族）
- `0009..0011` set_polling、先开传感器再导出 D-Bus、别拆没 poll 过的传感器

构建：
```sh
cd iio-sensor-proxy && git checkout fe56bdb...
for p in 0001..0011; do git apply "$p"; done
meson setup build -Dssc-support=true && ninja -C build
sudo ninja -C build install
```
依赖：`glib2-devel libgudev-devel polkit-devel dbus-devel systemd-devel`。

验证：
```sh
udevadm info /dev/fastrpc-sdsp | grep IIO_SENSOR_PROXY_TYPE
# E: IIO_SENSOR_PROXY_TYPE=ssc-accel ssc-light ssc-proximity ssc-compass
busctl --system get-property net.hadess.SensorProxy /net/hadess/SensorProxy net.hadess.SensorProxy HasAccelerometer
# b true
```

---

## 8. 自动旋转（KWin）+ mount matrix

### 8.1 KWin 配置
`~/.config/kwinoutputconfig.json`：
```json
"autoRotation": "Always"
```
（默认 `InTabletMode`，手机无平板模式开关 → 永不旋转。）
**注意**：KWin 只在**启动时**读这个文件；运行时改会被它内存里的默认值覆盖（关机/输出变化时写回）。所以必须在**会话启动前**设置 —— 见附录 B 的 boot gate。

### 8.2 mount matrix（修“画面倒着”）
lmi 的 LSM6DSO 朝向：registry `lsm6dso_0_platform.orient` = `x:-x y:-y z:+z`（绕 Z 180°）。
固件提供的 mount matrix 全 0，iio-sensor-proxy 退回单位矩阵 → 倒着。用 udev 修正：
```
/etc/udev/rules.d/61-lmi-accel-mount-matrix.rules
SUBSYSTEM=="misc", KERNEL=="fastrpc-*", ENV{ACCEL_MOUNT_MATRIX}="-1,0,0;0,-1,0;0,0,1"
```
**格式：行用 `;`、元素用 `,`**（`-1,0,0,0,-1,0,0,0,1` 会解析失败）。
生效：`udevadm control --reload-rules && udevadm trigger --subsystem-match=misc && systemctl restart iio-sensor-proxy`

---

## 9. 复现步骤（从零）

1. **内核**：v16（`&slpi` + `CONFIG_QCOM_FASTRPC=y`）→ 编译 → 打包 → 刷入 → 重启。
2. **固件**：放社区 `slpi.mbn` 到 `/lib/firmware/qcom/sm8250/xiaomi/lmi/slpi.mbn`。
3. **HexagonFS**：放社区 `usr/share/qcom/sm8250/Xiaomi/lmi/`，加 `sns_reg.conf`/`acdb` symlink，`chmod -R a+rwX`。
4. **hexagonrpcd**：v0.4.0 + hotdog 4 补丁 + readdir/refcount/listener 修复 → 装 → 配 `fastrpc` 用户 + udev + service。
5. **libssc**：编译安装（跳过 mocking/tests）。
6. **iio-sensor-proxy**：commit fe56bdb + 11 补丁 + `-Dssc-support=true` → 装。
7. **SLPI 自启**：`lmi-slpi.service`。
8. **KWin**：`autoRotation=Always`；**mount matrix** udev 规则。
9. 重启，`ssccli --sensor=accelerometer` 应有数据；转动手机屏幕应旋转。

---

## 10. 排障关键坑

| 现象 | 原因 | 解决 |
|---|---|---|
| `Unsupported handle: 0xFFFFFFFF` | hexagonrpc v0.5.0 移除 interp2 | 用 v0.4.0 |
| `Could not find local interface sns_registry` | 缺写支持，SEE 退化去查 property | hotdog 4 补丁 |
| `Could not read from directory: Function not implemented` | 虚拟目录无 readdir | 加 `virt_dir_readdir` |
| SEGV / `Bad file descriptor` | 根 fd 被重复登记后 close 释放（UAF） | fd 引用计数 |
| SEGV in `outbufs_calculate_size` | 未实现方法后 `returned=NULL` 但 sc 带 outbufs | listener 空指针防护 |
| 物理 accel 不出现（只有 `registry` SUID） | **SLPI 固件版本** | 换社区 `slpi.mbn`（`72d83a82…`） |
| 画面倒着 | 固件 mount matrix 全 0 | `ACCEL_MOUNT_MATRIX` udev 规则 |
| 永不旋转 | KWin `autoRotation=InTabletMode` | 改 `Always` |

---

## 11. 已知限制 / 后续

- **环境光、距离**：SEE 返回 `No 'ambient_light'/'proximity' sensor available`。配置/registry 文件在（`adux1050_*`、`tsl2560_*`、`dual_als`），但固件没把对应物理传感器带起来。待查（可能该固件版本或该机型 ALS 型号问题）。
- **陀螺仪**：硬件有（LSM6DSO），registry 有 `lsm6dso_0.gyro`，但 libssc 0.4.4 无 gyro 接口。要更底层 QMI 工具才能取。
- **挂起**：SLPI 起来后可能影响 suspend，需复测（本项目本来就有 ath11k resume 卡顿的历史，用 sleep hook 绕过）。

---

## 附录 A. 归档文件清单

全部在编译机 `~/Downloads/lmi-armada/sensors-ssc/`（本文件也在 `~/Downloads/lmi-armada/docs/` 一份）：

```
sensors-ssc/
├── lmi-sensors-ssc-bringup-2026-09-18.md          # 本文档
├── hexagonrpcd-v0.4.0-hotdog-plus-fixes.patch     # hexagonrpcd v0.4.0 -> 可用版 完整 diff（hotdog 4 补丁 + readdir/refcount/listener 修复）
├── hotdog-patches/
│   ├── hexagonrpcd/0001..0004.patch               # 写文件/删除/大缓冲/rename
│   └── iio-sensor-proxy/0001..0011.patch          # SSC 支持（Dylan Van Assche + hotdog）
├── firmware/{slpi.mbn,slpir.jsn,slpius.jsn}       # 社区版固件，slpi.mbn sha 72d83a82…
├── qcom-tree/                                     # HexagonFS：sm8250/Xiaomi/lmi/{sensors,dsp,socinfo,acdbdata}
├── configs/
│   ├── 50-fastrpc.rules                           # /dev/fastrpc-* -> group fastrpc
│   ├── 61-lmi-accel-mount-matrix.rules            # ACCEL_MOUNT_MATRIX=-1,0,0;0,-1,0;0,0,1
│   ├── hexagonrpcd-sdsp.service
│   ├── lmi-slpi.service
│   └── lmi-slpi-start.sh
├── src/
│   ├── hexagonrpc/                                # v0.4.0 + 补丁 + 修复（已应用，含 .git）
│   ├── libssc/                                    # 0.4.4（已改 meson 跳过 mocking/tests）
│   └── iio-sensor-proxy/                          # fe56bdb + 11 补丁（已应用，含 .git）
├── refs/
│   ├── hotdog/                                    # Sr-0w/hotdog-linux-bringup（参考实现/文档/脚本）
│   └── yw-lmi-fw/                                 # yuweiyuan8/firmware-xiaomi-lmi（社区固件+HexagonFS）
└── binaries/usr/local/                            # 编好的二进制（可直接部署）
    ├── bin/hexagonrpcd
    ├── bin/ssccli
    ├── libexec/iio-sensor-proxy
    ├── lib64/libssc.so.2
    └── lib64/libhexagonrpc.so.0.4
```

设备上对应路径：
```
/lib/firmware/qcom/sm8250/xiaomi/lmi/slpi.mbn
/usr/share/qcom/sm8250/Xiaomi/lmi/{sensors,dsp,socinfo,acdb,acdbdata}
/usr/local/bin/{hexagonrpcd,ssccli}
/usr/local/libexec/iio-sensor-proxy
/usr/local/lib64/{libssc.so.2,libhexagonrpc.so.0.4}
/etc/systemd/system/{hexagonrpcd-sdsp.service,lmi-slpi.service}
/usr/local/sbin/lmi-slpi-start.sh
/etc/udev/rules.d/{50-fastrpc.rules,61-lmi-accel-mount-matrix.rules}
~/.config/kwinoutputconfig.json    # autoRotation: Always
```

## 附录 B. 开机自启与 boot gate

### B.1 服务依赖链
```
lmi-slpi.service            (enabled)  开机拉起 SLPI/SDSP remoteproc
   └─ hexagonrpcd-sdsp.service (enabled, After=lmi-slpi, Restart=always)
        └─ lmi-sensor-gate.service (enabled, Before=sddm.service, TimeoutStartSec=120)
             └─ iio-sensor-proxy.service (由 gate 启动，不加入 multi-user.wants)
```
`lmi-slpi-start.sh` / `hexagonrpcd-sdsp.service` 都按 `/sys/class/remoteproc/*/name` 找设备，**不要硬编码 remoteprocN**。

### B.2 boot gate 为什么必须
两个独立问题：
1. **SEE 首次初始化赶不上 hexagonrpcd attach**：SLPI 启动时 SEE 立刻读 registry，而 hexagonrpcd 要等 `/dev/fastrpc-sdsp` 才能 attach；首次 attach 往往太晚，SEE 不会自己重试 → SSC 永远不就绪（`ssccli` 一直 `registry timed out`）。**解决：SLPI running 后再重启一次 hexagonrpcd**，让 SEE 重新读 registry 并成功。gate 里对 SSC 探测失败还会再重启 hexagonrpcd（最多 3 轮）。
2. **KWin claim 竞态**：iio-sensor-proxy 先占 D-Bus 名再枚举；KWin 一看到名字就 `ClaimAccelerometer`，此时驱动没注册，claim 被接受但丢弃，之后不再重试 → 加速度计哑掉。**解决：在会话启动前把链路拉好并等到 `HasAccelerometer=true`**（gate 的 `Before=sddm.service`）。

（注：gate **不再**强制 KWin `autoRotation`——早期为了首次开启自动旋转会设 `Always`，但那样会覆盖用户在系统设置里的选择，已移除。用户的选择由 KWin 自己持久化。）

### B.3 gate 脚本要点（`/usr/local/sbin/lmi-sensor-gate.sh`）
1. `systemctl start lmi-slpi`，等 SLPI `running`
2. `systemctl start hexagonrpcd-sdsp`，等 `/dev/fastrpc-sdsp`
3. **`systemctl restart hexagonrpcd-sdsp`**（关键）
4. 轮询 `ssccli --sensor=accelerometer`，失败则重启 hexagonrpcd（最多 3 轮，每轮 10s）
5. `systemctl start iio-sensor-proxy`
6. 轮询 `HasAccelerometer`（最多 20s）
7. 设 KWin `autoRotation=Always`
全部有超时上限（最坏 ~45s），服务再套 `TimeoutStartSec=120` 兜底。

### B.4 socinfo 补充
社区 tree 的 `socinfo/` 只有 `platform_subtype`，SEE 还会读 `platform_subtype_id`，缺了会走 `sns_registry_get_property()` 兜底（AP 侧没这接口）。补一个：
```
/usr/share/qcom/sm8250/Xiaomi/lmi/socinfo/platform_subtype_id   # 内容同 platform_subtype
```

## 附录 C. 休眠/唤醒恢复（统一服务）

s2idle 唤醒后会坏三样，统一到 `lmi-resume-recover.service` 处理：

1. **ath11k(QCA6390)**：resume 死等 MHI 重启 ~20s 才返回 -110，拖住整个唤醒 → 挂起前 unbind，唤醒后 bind 触发重新 probe + 加载固件。
2. **USB-C**：唤醒后 typec 状态机停在 sink/device，VBUS 关着，已插设备不枚举 → 先写 `none` 再写 `host`。
3. **传感器**：唤醒时 SLPI 的 `sensor_process` 崩溃（`EX:sensor_process:...:frpc_dsp:0x73`），remoteproc 自动把 SLPI 恢复 running。恢复后 SEE 不会自己重来。实测最可靠的办法是**复用开机用的 boot gate**（`/usr/local/sbin/lmi-sensor-gate.sh`）：起 SLPI → 起 hexagonrpcd → **再重启一次 hexagonrpcd**（关键，SEE 只有在这之后才重新初始化）→ 等 SSC 就绪 → **重启** iio-sensor-proxy（注意是 restart 不是 start——唤醒时 iio 已在跑、带着坏掉的传感器，`start` 是空操作，必须 restart 才会重新打开传感器）→ 设 KWin autoRotation。唤醒恢复脚本直接 `timeout 180 lmi-sensor-gate.sh`，实测 ~8s 完成。注意：只重启一次 hexagonrpcd、或只重启 SLPI，都不够。

实现（3 个文件）：
- sleep hook `/usr/lib/systemd/system-sleep/90-lmi-resume`
  - `pre`：`echo 0000:01:00.0 > /sys/bus/pci/drivers/ath11k_pci/unbind`
  - `post`：`systemctl start --no-block lmi-resume-recover.service`（后台启动，立即返回，不拖住 user.slice 解冻/亮屏）
- 服务 `/etc/systemd/system/lmi-resume-recover.service`（oneshot，`TimeoutStartSec=120`，static，由 hook 启动）
- 脚本 `/usr/local/sbin/lmi-resume-recover`（WiFi + USB + 传感器）

实测：手动跑恢复脚本 0~2s 完成；重启 hexagonrpcd + iio-sensor-proxy 后 `ssccli` 恢复出数。

## 12. 参考

- 社区固件：`https://github.com/yuweiyuan8/firmware-xiaomi-lmi`
- hexagonrpc：`https://github.com/linux-msm/hexagonrpc`（v0.4.0）
- hotdog bringup（写支持/布局/iio-sensor-proxy 补丁/固件版本教训）：`https://github.com/Sr-0w/hotdog-linux-bringup`
- libssc：`https://codeberg.org/DylanVanAssche/libssc`
- iio-sensor-proxy：`https://gitlab.freedesktop.org/hadess/iio-sensor-proxy`
- pmOS wiki lmi 页（Sensors: hexagonrpcd libSSC, managed by SDSP-remoteproc, requires signed SDSP firmware）
