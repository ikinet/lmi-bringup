# lmi Initramfs 安装 / 救援 / 更新方案（2026-10-25）

## 1. 目标

- 一份 `boot` 镜像同时承担：**安装器 + 救援环境 + 正常启动菜单**。
- 首次安装 Linux 只需要刷这一份 boot；分区、装 rootfs、更新、回滚、救援都在 initramfs 里完成。
- 界面文字使用中文。
- 预留 **20 GiB** 的 `lmi-images` 分区，存放一份压缩 rootfs、备份和分区配置。
- 默认不保留本地旧版 rootfs（只留一份压缩包）；如需回滚，预留 28 GiB 存两份。

## 2. 总体结构

```text
boot 分区（128 MiB）
  ├─ Linux 7.3 kernel（gzip vmlinuz）
  ├─ initramfs（本方案的安装/救援环境）
  └─ lmi DTB

磁盘分区
  ├─ linuxroot    130 GiB  ext4  label=ubuntu-rootfs
  ├─ lmi-images    20 GiB  ext4  label=lmi-images
  └─ userdata      其余     Android 数据
```

`lmi-images` 目录：

```text
lmi-images/
  rootfs/
    armadaos-lmi-current.img.zst
    armadaos-lmi-current.img.zst.sha256
  backups/
    gpt-20261025.bin
    boot-20261025.img
    dtbo-20261025.img
    persist-20261025.img
  config/
    partitions.json
    installer.conf
  updates/
    staging/
```

## 3. 启动流程

```text
ABL 加载 boot
  → kernel 启动
  → initramfs /init
      → 挂 proc/sys/dev/run
      → 读 DTB model / 分区标签，确认是 lmi
      → 读 /etc/lmi/installer.conf
      → 显示中文启动菜单（默认 5 秒倒计时）
          ├─ 启动 Linux 系统
          ├─ 安装 Linux 系统
          ├─ 更新 Linux 系统
          ├─ 分区管理
          ├─ 备份与恢复
          ├─ 救援终端
          ├─ 重启
          └─ 关机
```

正常启动：

```text
找到 label=ubuntu-rootfs 的 linuxroot
  → e2fsck（可选）
  → mount /newroot
  → switch_root /newroot /sbin/init
```

安装/更新/救援：不 switch_root，停留在 initramfs。

## 4. 中文界面

### 4.1 显示方案

首选：`lmi-ui`，一个小的 C 程序，直接写 `/dev/fb0`（或 DRM/KMS），使用 **预生成的 24×24 中文位图字库**。

- 字库只包含菜单、状态、提示需要的汉字，约 200–1000 字，体积 20–100 KiB。
- UTF-8 解码后按位图渲染，不依赖 freetype/fontconfig。
- 支持中文、数字、英文、进度条。
- 备用方案：`fbterm` + Noto Sans CJK 子集；再备用：串口 ASCII。

### 4.2 输入

- 音量上/下：移动光标
- 电源键：确认 / 进入
- 长按电源：返回 / 取消
- 触摸（可选）：evdev 读取触摸屏，映射为点击
- USB 键盘（可选，host 模式）：方向键 + Enter

### 4.3 主菜单文案

```text
LMI 启动菜单

  启动 Linux 系统
  安装 Linux 系统
  更新 Linux 系统
  分区管理
  备份与恢复
  救援终端
  重启
  关机

音量键选择，电源键确认
```

### 4.4 安装菜单

```text
安装 Linux 系统

  目标分区：linuxroot（130 GiB）
  镜像来源：U 盘 / USB 网络 / 本机 lmi-images
  镜像文件：armadaos-lmi-current.img.zst（约 7 GiB）

  警告：将格式化 linuxroot，原有 Linux 数据会丢失。
  请接电源，输入 INSTALL 确认：
```

### 4.5 分区管理菜单

```text
分区管理（只读）

  设备：/dev/sda（237.2 GiB）
  #   名称        大小       文件系统   说明
  33  super       8.5 GiB    -          Android 动态分区（受保护）
  34  linuxroot   130 GiB    ext4       Linux 根文件系统
  35  lmi-images  20 GiB     ext4       镜像/备份
  36  userdata    76 GiB     f2fs       Android 数据（受保护）

  [导出 GPT 备份]  [进入编辑模式]  [返回]
```

编辑模式只允许：

- 在未分配空间新建分区
- 调整明确标记为可调整的 `linuxroot` / `lmi-images`
- 缩小 `userdata`（需要二次确认 + 备份）

受保护分区：`xbl`、`abl`、`boot`、`dtbo`、`persist`、`modemst1/2`、`fsg`、`devinfo`、`super`。

### 4.6 更新菜单

```text
更新 Linux 系统

  当前版本：2026-10-25
  新镜像：armadaos-lmi-20261025.img.zst
  校验：sha256 通过 / 签名通过

  将写入 linuxroot（先备份 GPT/boot/dtbo）
  输入 UPDATE 确认：
```

### 4.7 备份/恢复菜单

```text
备份与恢复

  备份 GPT
  备份 boot
  备份 dtbo
  备份 persist
  导出备份到 U 盘
  恢复 Android boot/dtbo
  返回
```

## 5. 分区管理

### 5.1 首次安装（从 Android 原厂分区开始）

推荐布局：

```text
linuxroot   130 GiB  ext4  ubuntu-rootfs
lmi-images   20 GiB  ext4  lmi-images
userdata     其余    f2fs  Android 数据
```

流程：

1. 读取 GPT，显示当前分区和空闲空间。
2. 如果没有空闲空间，建议缩小 `userdata`（强警告 + 备份）。
3. 创建 `linuxroot` 和 `lmi-images`，设置 PARTLABEL。
4. `mkfs.ext4 -L ubuntu-rootfs /dev/disk/by-partlabel/linuxroot`
5. `mkfs.ext4 -L lmi-images /dev/disk/by-partlabel/lmi-images`
6. `partprobe`，回读 GPT 校验。

### 5.2 已有 Linux，增加 lmi-images

当前 `linuxroot` 150 GiB 只用了 15 GiB，可以从它缩出 20 GiB：

```text
linuxroot 150 → 130 GiB
新建 lmi-images 20 GiB
userdata 不变
```

步骤：

1. 在 initramfs（linuxroot 未挂载）中执行 `e2fsck -f`。
2. `parted /dev/sda resizepart 34 130GiB`（按实际分区号）。
3. `resize2fs /dev/disk/by-partlabel/linuxroot`。
4. 用剩余空间创建 `lmi-images`，`mkfs.ext4`。
5. `partprobe`，回读校验。

### 5.3 安全规则

- 默认只读；编辑模式需要输入确认词。
- 写前自动 `sgdisk --backup` 到 `lmi-images/backups/` 或 U 盘。
- 要求接电源、电量 >50%。
- 不碰受保护分区；不自动执行 `wipefs`。
- 所有操作写日志到 `/dev/pmsg0` 和 `lmi-images/config/install.log`。

## 6. 安装 rootfs

### 6.1 镜像格式

推荐：`.img.zst` + `manifest.json` + `sha256` + `minisign/ed25519` 签名。

```json
{
  "device": "xiaomi,lmi",
  "version": "2026-10-25",
  "kernel": "7.3.0-rc2-lmi-release+",
  "rootfs": "armadaos-lmi-current.img.zst",
  "sha256": "...",
  "signature": "..."
}
```

### 6.2 写入流程

```text
选择来源（U 盘 / USB 网络 / HTTP / 本机）
  → 下载到 lmi-images/updates/staging/
  → 校验签名 + sha256
  → 确认目标分区和大小
  → 可选：备份 GPT/boot/dtbo
  → zstd -dc image.img.zst | dd of=/dev/disk/by-partlabel/linuxroot bs=4M conv=fsync
  → e2fsck -f
  → resize2fs（扩展到分区大小）
  → 回读 sha256 / 文件系统检查
  → 完成，重启
```

### 6.3 首次安装

1. 刷入本方案的 boot：`fastboot flash boot lmi-installer.img`。
2. 启动进入“安装 Linux 系统”。
3. 分区向导创建 `linuxroot` / `lmi-images`。
4. 从 U 盘/USB 网络/HTTP 选择 rootfs 镜像。
5. 校验并写入。
6. 重启，菜单默认“启动 Linux 系统”。

## 7. 更新与回滚

- 新镜像先放 `lmi-images/updates/staging/`，校验后替换 `rootfs/` 里的压缩包。
- 只保留一份压缩 rootfs 时，没有本地回滚；更新前建议把旧包复制到 U 盘，或把 `lmi-images` 设为 28 GiB 保留两份。
- 更新 boot/kernel 前必须备份当前 boot 到 `lmi-images/backups/`；boot 写坏时用 fastboot/TWRP 恢复。
- 支持 `lmi/next-root` 机制：安装器设置下一次启动目标，启动菜单读取并切换。

## 8. 备份与恢复

### 必备份

- GPT（`sgdisk --backup`）
- boot（128 MiB）
- dtbo（32 MiB）
- persist（64 MiB，只备份，不乱写）
- 分区配置/日志

### 可选

- modemst1/2、fsg（高风险，只备份）
- rootfs 压缩备份（若保留两份）

### 恢复

- 恢复 GPT：`sgdisk --load-backup`。
- 恢复 boot/dtbo：`dd` 回对应分区。
- 恢复 Android 启动：刷回 `boot-android.img` + `dtbo-android.img`。

## 9. 救援终端

- USB ACM 串口（115200）和可选 dropbear SSH。
- 功能：`fsck`、挂载 linuxroot 到 `/mnt`、`chroot`、重置密码、查看 pstore/安装日志、重新安装 boot。
- 默认不自动开网络 shell；需要手动启用。

## 10. 安全与电源

- 设备校验：DTB `xiaomi,lmi` / `qcom,sm8250`，不匹配直接拒绝。
- 电量 >50% 且接电源才允许写分区/rootfs。
- 所有写操作二次确认；破坏性操作输入确认词。
- 镜像签名 + sha256；默认 HTTPS，不用明文 HTTP。
- 写入 `conv=fsync`，完成后 `sync` + 回读校验。
- 日志写 pstore，重启后可查。

## 11. 体积估算

| 项目 | 估算 |
|---|---:|
| 当前 initramfs raw | 14.6 MiB |
| 增加 parted/sgdisk/e2fsprogs/zstd/curl | 8–12 MiB |
| lmi-ui + 中文字库 | 0.1–1 MiB |
| 可选 wpa_supplicant/固件 | 10–20 MiB |
| 目标 ramdisk raw | 25–40 MiB |
| boot 分区 | 128 MiB（足够） |

`lmi-images` 20 GiB：一份压缩 rootfs ~7 GiB + 备份/配置 ~2 GiB + 更新临时 ~7 GiB + 余量。

## 12. 实施阶段

### Phase 1：只读 + 启动 + 救援

- 中文主菜单、启动 Linux、只读分区查看、救援 shell、日志。
- 不写分区，先验证显示、按键、启动链路。

### Phase 2：安装 + 分区

- 创建 `linuxroot` / `lmi-images`，格式化。
- 从 U 盘/USB 网络/HTTP 安装 rootfs。
- 自动备份 GPT/boot/dtbo/persist。

### Phase 3：更新 + 签名 + 回滚

- 签名 manifest、staging、更新 rootfs/boot。
- 28 GiB 双压缩包回滚（可选）。
- 可选 USB 网页 UI。

## 13. 风险与应对

| 风险 | 应对 |
|---|---|
| 单 boot 分区写坏 | 更新前备份 boot 到 lmi-images/U 盘；保留 fastboot/TWRP 恢复路径 |
| 缩小 userdata 丢 Android 数据 | 强警告 + 备份；默认只缩 linuxroot |
| 24G rootfs 写入断电 | 电量/充电检查；`conv=fsync`；回读校验；日志 |
| 内核/模块/boot 不匹配 | manifest 锁定 kernel/version；安装器校验 |
| 中文显示失败 | 预生成位图字库；失败回退串口 ASCII |
| 误写受保护分区 | 受保护清单 + 二次确认 + 只读默认 |

## 14. 验收清单

- [ ] 能显示中文主菜单，音量/电源键可操作
- [ ] 能识别 lmi DTB，拒绝其他机型
- [ ] 能只读显示 GPT/分区/文件系统
- [ ] 能创建 linuxroot + lmi-images 并格式化
- [ ] 能从 U 盘/HTTP 安装 rootfs 并校验
- [ ] 能备份/恢复 GPT、boot、dtbo、persist
- [ ] 能正常启动 Linux（switch_root）
- [ ] 更新失败可回到旧 boot/旧 rootfs（按预留空间）
- [ ] 救援 shell 可用，日志可导出
