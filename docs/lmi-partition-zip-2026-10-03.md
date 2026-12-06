# lmi-partition 卡刷包（TWRP 分区工具）

用途：在原厂 lmi（只有 34=userdata）上划出 Linux 分区，供 ArmadaOS 使用。
产物：lmi-partition-20261003.zip（3.8 KB，已推送到手机 /sdcard/）

## 交互（音量键）
    音量下 = 下一项      音量上 = 确定      电源 = 取消      10 秒无操作 = 取消
菜单按实际可分配容量过滤（读 GPT 的 last usable sector）：
- 256G 机型（可用 226 GiB）：全部给 Linux / 50 / 100 / 150 GiB
- 128G 机型（可用 ~101 GiB）：全部给 Linux / 50 GiB（100、150 不显示）
- 其余容量自动留给安卓；剩余少于 16 GiB 的档位不显示

## 布局
普通模式:  34 = userdata (A03A)   35 = linuxroot (8300, ext4 label=ubuntu-rootfs)
全部模式:  34 = linuxroot (8300, ext4 label=ubuntu-rootfs)
前面的 super / 系统分区不动；userdata 不格式化（留给安卓首启重建）。

## 可选配置 /sdcard/lmi-part.conf
linux_gib=150      # 直接指定，跳过菜单
mode=all           # 全部给 Linux
yes=1              # 跳过等待直接执行
dry_run=1          # 只打印不写入（自测）
no_mkfs=1          # 跳过格式化（自测）
disk=/tmp/fake.img # 覆盖磁盘（自测）

## 安全
- 刷前自动 sgdisk --backup 存到 /sdcard/lmi-gpt-backup-<时间>.bin
- 已存在 linuxroot / 找不到 userdata / userdata 不是最后一个分区 → 拒绝执行
- 会先卸载 /data（TWRP 里刷完记得重新挂载或直接重启）

## 回滚
adb shell 'sgdisk --load-backup=/sdcard/lmi-gpt-backup-<时间>.bin /dev/block/sda'

## 实测记录（2026-10-03，假磁盘 /tmp/fake.img，226 GiB userdata）
- ALL 模式 → 34=linuxroot 226 GiB 8300 ✓
- linux_gib=100 → 34=userdata 126 GiB A03A + 35=linuxroot 100 GiB 8300 ✓
- 菜单渲染 / 容量过滤 / 已拆分检测 / GPT 备份 / 进度 ✓
- 未实测：真实磁盘写入、mke2fs 格式化、音量键实按（需真机验一次）

## 实现坑（记一下）
1. TWRP 的 /system/bin/sh 是 32 位算术，大容量换算会溢出 → 脚本 exec busybox sh 重新执行自己（busybox 是 64 位）。
2. sgdisk --print 对真实磁盘打印 'Sector size (logical/physical): 4096/4096'，对普通文件打印 'Sector size (logical): 512' → 正则要同时匹配。
3. 音量上/下不在同一个 evdev 设备：音量上=event5(115)，音量下/电源=event1(114/116)。
4. 改完 GPT 后需要 echo 1 > /sys/block/sda/device/rescan 让内核重读；节点尺寸不符时回退 losetup -o/-S 再 mkfs。

======================================================================
# lmi-restore-android 卡刷包（还原安卓分区）

用途：撤销 Linux 拆分，回到原厂单 userdata 布局（安卓可正常开机）。
产物：lmi-restore-android-20261003.zip（3.7 KB，已推到 /sdcard/）

## 交互（音量键，同分区包）
    音量下 = 下一项   音量上 = 确定   电源 = 取消   10s 无操作 = 取消
  [1] 还原分区 + 格式化 userdata(f2fs) + 重置 metadata   ← 推荐，安卓可正常开机
  [2] 仅还原分区（userdata 留空白）

## 动作
删除 linuxroot(34)+userdata(35) → 重建 34 = userdata (A03A) 到磁盘末尾
→ (选项1) make_f2fs -g -l userdata + mke2fs -L metadata /dev/block/sda18
→ 提示重启进安卓（首启=恢复出厂）

## 安全
- 刷前自动备份 GPT 到 /sdcard/lmi-gpt-backup-<时间>.bin
- **原厂布局（无 linuxroot）直接拒绝**，绝不误删 userdata
- 分区未覆盖到盘尾 → 拒绝

## 配置 /sdcard/lmi-restore.conf
mode=1|2          # 直接指定，跳过菜单
yes=1             # 跳过等待
dry_run=1         # 只打印
no_mkfs=1         # 不格式化（自测）
disk=/path        # 覆盖磁盘（自测）

## 实测（假磁盘）
- 拆分(100G) → 还原 → 34=userdata 226 GiB A03A ✓
- 已还原布局再刷 → 'no linuxroot found ... aborted, userdata untouched' ✓
