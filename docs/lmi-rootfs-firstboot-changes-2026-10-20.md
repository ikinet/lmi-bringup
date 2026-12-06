# lmi rootfs 首启修复与镜像构建记录

日期：2026-10-20  
设备：lmi（Redmi K30 Pro / POCO F2 Pro，SM8250）  
目标：把此前适配中需要手工补的 rootfs 内容固化进镜像，使新 rootfs 第一次启动即可使用音频、SSC 传感器、WiFi、蓝牙、RTC 和 SSH，不再需要逐项修复。

---

## 1. 结论

最终 rootfs 镜像：

~~~
/home/jin/Downloads/lmi-armada/images/armadaos-lmi-20261019-final.img
24G
sha256: dc4258204f5830680bea8327cc9047557d4e45b23949686fae4d752aa716b6a0

/home/jin/Downloads/lmi-armada/images/armadaos-lmi-20261019-final.img.zst
6.4G
sha256: f532f15c2863bf0ea77084c444e422f5e2953c128d29938fd8f96f789272f639
~~~

boot 镜像未改动：

~~~
/home/jin/Downloads/lmi-armada/images/boot-lmi-newkernel-20261019.img
28M
sha256: 9b8ac15f0d7c674ad3b8536b60056bb53dd7dd534ba6e199344088252acdd795
~~~

校验文件：

~~~
/home/jin/Downloads/lmi-armada/images/armadaos-lmi-20261019-final.sha256
~~~

注：最终 rootfs 镜像尚未重新刷入手机验证；当前手机运行的是上一版 fixed 镜像，并在设备上手工修正过 /etc、/usr 属主、时区和蓝牙状态。

---

## 2. 构建源码改动

源码目录：

~~~
/home/jin/armada
~~~

主要文件：

~~~
Containerfile.lmi
system_files/
~~~

Containerfile.lmi 在 COPY system_files/ / 之后增加：

~~~dockerfile
RUN chown -R root:root /etc /usr
~~~

原因：overlay 使用 cp -a 时，system_files 源目录属主是 jin（UID 1000），会把镜像的 /etc、/usr 复制成 armada:armada。系统目录必须归 root:root；否则 timedatectl 会报 Access denied。

构建阶段另外完成：

- 创建 fastrpc 系统用户/组
- 创建 /var/lib/fastrpc
- 写入 /etc/ld.so.conf.d/local.conf 并执行 ldconfig
- 给 /usr/share/qcom/sm8250/Xiaomi/lmi 设置 a+rwX
- 设置 root 密码
- enable lmi-slpi、hexagonrpcd-sdsp、lmi-sensor-gate、lmi-bluetooth-power、lmi-wifi-reconnect、sshd、bluetooth 等服务
- 全局 enable 用户级 lmi-audio-finalize.service

---

## 3. 传感器 / SSC

固件：

~~~
/usr/lib/firmware/qcom/sm8250/xiaomi/lmi/
  adsp.mbn
  slpi.mbn
  venus.mbn
  a650_zap.mbn
  cdsp.mbn
  ipa_fws.mbn
  *.jsn
~~~

HexagonFS：

~~~
/usr/share/qcom/sm8250/Xiaomi/lmi/
  sensors/
  dsp/
  socinfo/
  acdbdata/
  acdb -> acdbdata
  sensors/sns_reg.conf -> sns_reg_config
  socinfo/platform_subtype_id
~~~

用户态：

~~~
/usr/local/bin/hexagonrpcd
/usr/local/bin/ssccli
/usr/local/lib64/libhexagonrpc.so.0.4
/usr/local/lib64/libssc.so.2
/usr/local/libexec/iio-sensor-proxy
~~~

服务与脚本：

~~~
/usr/lib/systemd/system/lmi-slpi.service
/usr/lib/systemd/system/hexagonrpcd-sdsp.service
/usr/lib/systemd/system/lmi-sensor-gate.service
/usr/local/sbin/lmi-slpi-start.sh
/usr/local/sbin/lmi-sensor-gate.sh
~~~

iio-sensor-proxy drop-in：

~~~
/etc/systemd/system/iio-sensor-proxy.service.d/10-lmi.conf
~~~

它把 ExecStart 指向 /usr/local/libexec/iio-sensor-proxy，并允许 AF_QIPCRTR。

udev：

~~~
/etc/udev/rules.d/50-fastrpc.rules
/etc/udev/rules.d/61-lmi-accel-mount-matrix.rules
/usr/lib/udev/rules.d/80-iio-sensor-proxy-libssc.rules
~~~

其他：

~~~
/etc/ld.so.conf.d/local.conf
/usr/lib/sysusers.d/lmi-fastrpc.conf
/usr/lib/tmpfiles.d/lmi-fastrpc.conf
~~~

首启验证（fixed 镜像）：

~~~
lmi-slpi: active
hexagonrpcd-sdsp: active
lmi-sensor-gate: active
iio-sensor-proxy: active
HasAccelerometer=true
ssccli: X=0.026 Y=0.317 Z=8.649 m/s2
~~~

gate 日志显示约开机 67 秒完成 SSC ready。

---

## 4. 音频

保留并启用：

~~~
/usr/lib/systemd/system/lmi-adsp.service
/usr/lib/systemd/system/lmi-audio-repair.service
/usr/lib/systemd/user/lmi-audio-finalize.service
/usr/local/sbin/lmi-adsp-start.sh
/usr/local/sbin/lmi-audio-repair.sh
/usr/local/bin/lmi-audio-finalize.sh
~~~

lmi-audio-finalize.service 从系统级 unit 改为用户级 unit，使用 systemctl --global enable；同时移除旧的系统级 enable symlink。

音频验证：

~~~
card 0: lmi [Xiaomi lmi]
Speaker / 3.5mm Headphones sink 存在
lmi-adsp: active
lmi-audio-repair: active
lmi-audio-finalize: active
~~~

---

## 5. WiFi

已有：

~~~
/usr/lib/systemd/system/lmi-wifi-mac.service
/usr/local/sbin/lmi-wifi-mac.sh
/etc/NetworkManager/conf.d/22-wifi-mac-addr.conf
~~~

全局配置固定 MAC：

~~~
wifi.cloned-mac-address=02:00:00:00:00:01
~~~

### 5.1 MAC 钉问题

实测故障：

~~~
全局 MAC: 02:00:00:00:00:01
profile NeighborWiFi-5G / OtherWiFi: 02:00:00:12:4C:4C
profile 666:            02:00:00:12:69:69
wlp1s0: disconnected
~~~

NetworkManager profile 里的 802-11-wireless.mac-address 优先级高于全局 cloned MAC，导致 NM 判定 profile 不可用，不自动连接。

已加入自愈脚本：

~~~
/usr/local/sbin/lmi-wifi-reconnect.sh
~~~

逻辑：

1. 等待 wlp1s0 出现
2. 调用 lmi-wifi-mac.sh 重新套用稳定 MAC
3. 如果 profile 的 MAC 钉与当前接口 MAC 不一致，清掉该钉
4. 循环执行 nmcli connection up / nmcli device connect，最多 8 次

服务：

~~~
/usr/lib/systemd/system/lmi-wifi-reconnect.service
~~~

已 enable，并在：

~~~
/usr/local/sbin/lmi-resume-recover
~~~

的唤醒恢复末尾调用。

WiFi profile 本身是设备运行时生成的，不在 rootfs 镜像中；新镜像不会带旧 profile 或旧 MAC 钉。

### 5.2 本次运行时修复

在手机上执行过：

~~~bash
nmcli con mod NeighborWiFi-5G 802-11-wireless.mac-address ""
nmcli con mod OtherWiFi 802-11-wireless.mac-address ""
nmcli con mod 666 802-11-wireless.mac-address ""
systemctl restart NetworkManager
~~~

结果：

~~~
wlp1s0 UP 192.168.66.109/24
wlp1s0:connected:NeighborWiFi-5G
接口 MAC: 02:00:00:00:00:01
profile MAC 钉: 空
ping/SSH 正常
~~~

---

## 6. 蓝牙

已加入：

~~~
/usr/lib/systemd/system/lmi-bluetooth-power.service
~~~

作用：启动后执行 bluetoothctl power on，避免首启 Powered: no。

fixed 镜像首启实测：控制器存在、rfkill 未阻止，手动 power on 后 Powered: yes。

---

## 7. RTC / 时区 / SSH

- /etc/localtime -> /usr/share/zoneinfo/Asia/Shanghai
- /etc/modules-load.d/rtc-pm8xxx.conf
- RTC 设备与 hwclock -r 正常
- 默认时区已设为 Asia/Shanghai

SSH：

~~~
/etc/ssh/sshd_config.d/10-lmi.conf
  PermitRootLogin yes
  PasswordAuthentication yes
~~~

并 enable sshd.service。当前 root 密码为设备既定密码。

---

## 8. 休眠 / 唤醒

沿用并固化：

~~~
/usr/lib/systemd/system-sleep/90-lmi-resume
/usr/local/sbin/lmi-resume-recover
/usr/lib/systemd/system/lmi-resume-recover.service
~~~

逻辑：

- pre：unbind ath11k_pci
- post：后台启动 lmi-resume-recover.service
- 恢复 ath11k、USB、sensor gate
- 末尾调用 lmi-wifi-reconnect.sh 清 MAC 钉并重连

---

## 9. 已知问题

首启 systemctl --failed 仍会看到：

~~~
systemd-modules-load.service
tuned.service
armada-controller-type.service
armada-installer-visibility.service
armada-steamapps.service
steamos-manager.service
~~~

其中：

- systemd-modules-load 报基础镜像里其他设备的模块缺失：rsinput、retroid、mangmi_pocket_max、iio_trig_hrtimer
- rtc_pm8xxx 报 Invalid argument，但 RTC 实际可用
- armada-steamapps / armada-installer-visibility / steamos-manager 主要是干净镜像没有用户数据/Steam 库，不是硬件适配问题
- tuned 失败与 lmi 硬件链路无直接关系

---

## 10. 回滚

- rootfs 最终镜像：见上
- 旧 source 镜像压缩包仍保留：armadaos-lmi-20261019-source.img.zst
- 本次新增脚本/服务均已写入 system_files，可通过重新构建回滚到不包含 self-heal 的版本

---

## 11. 构建/刷写注意

- 刷 rootfs 时只写 linuxroot，不要碰 userdata
- 切换 Android/Linux 时需刷：
  - boot-lmi-newkernel-20261019.img
  - dtbo-zero.img
- 切换后如果留在 TWRP/Android，WiFi 不可用；先确认 USB 枚举为 1d6b:0104 LMI Ubuntu ACM
