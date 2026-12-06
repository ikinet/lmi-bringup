# lmi-flash-linux 卡刷包（刷入 rootfs + boot）

用途：把压缩的 ArmadaOS rootfs 解压后写进 linuxroot 分区，并刷 boot。
产物：lmi-flash-linux-20261003.zip（28.9 MB，含静态 zstd + boot.img）
payload：armadaos-lmi-20261003.img.zst（5.64 GB）放在 zip 旁边

## 使用顺序
1. 先刷 lmi-partition-*.zip 分区
2. 把 lmi-flash-linux-*.zip 和 armadaos-lmi-*.img.zst 放在同一目录
   - 放 U 盘：TWRP 挂载 OTG（/usb-otg）
   - 或放 userdata：/sdcard/（同一目录即可，脚本会自动找）
3. TWRP 刷 lmi-flash-linux-*.zip，用音量键选：
     [1] flash rootfs + boot   （一键）
     [2] rootfs only           （自己另外刷 boot）
     [3] boot only
4. 重启进 ArmadaOS（root/147147）

## 原理 / 为什么不用中转
- 边解压边写：`zstd -dc payload | dd of=/dev/block/... bs=8M`，不落中转文件、不占内存
- 静态 aarch64 zstd 打包在 zip 里（设备无 zstd；busybox 只有 unxz/gunzip）
- zip 里只放 boot.img（28 MB）+ zstd；rootfs 太大不放包里（避免 Zip64 兼容问题）
- 脚本会从 zip 自己解出 tools/zstd 和 payload/boot.img（TWRP 只解 update-binary 到磁盘）
- 不卸载 /data（payload 可能就在 userdata 上），只写 linuxroot

## 配置 /sdcard/lmi-flash.conf
img=/path/armadaos-lmi-20261003.img.zst   # 手动指定 payload
yes=1                                     # 跳过等待
no_boot=1                                 # 只刷 rootfs
no_resize=1                               # 不 resize2fs
dry_run=1                                 # 只打印

## 实测（假磁盘 + 小 payload，真机逻辑等价）
ROOTFS_OK  流式解压写入 sha256 一致
BOOT_OK    zip 内 boot.img 解出写入 sha256 一致
zstd 静态二进制在 TWRP 上运行正常、解压结果与主机一致


## 2026-10-03 更新：自动清 dtbo

主线 lmi 内核不用高通 DTB overlay；dtbo 里若还有原厂内容，内核会拿到错误的硬件描述 →
黑屏 / 重启直接掉进 fastboot。所以刷 boot 时必须同时把 dtbo 清零。

现在行为：
- 选 [1] rootfs+boot 或 [3] boot only 时：dd boot 之后自动 `dd if=/dev/zero of=<dtbo>`（按分区实际大小，回退 32 MiB）
- 选 [2] rootfs only：不动 boot / dtbo
- conf `no_dtbo=1` 可跳过（仅在你明确知道后果时用）
- dry_run=1 会打印 “would clear dtbo (zero it)”

实测：把 dtbo 从原厂（magic d7b7ab1e）清零后，ArmadaOS 正常启动。
