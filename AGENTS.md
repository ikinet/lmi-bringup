# lmi-bringup —— 整机适配（非模组）

本仓只管**与模组无关**的整机部分：音频、触觉、RTC、分区、rootfs、WiFi、
boot 打包与安装镜像。模组相关的一切（驱动补丁、Sahara/MHI、QMI、AT、短信、
数据呼叫、GNSS、设备接入）在 **`sm8250-extmodem`**。

判断规则：这个改动是不是「换一台没有模组的同 SoC 设备就不需要」？
是 → 本仓；否 → 平台仓。

## 提交

`<scope>: <一句话>`，scope 取 `audio` / `haptics` / `rtc` / `boot` /
`rootfs` / `usb` / `serial` / `wifi` / `docs`。正文写为什么，附实测数据。

## 不要提交

厂商固件、分区镜像、`.ko`、日志、真实手机号 / IMSI / ICCID / MAC / SMSC。
