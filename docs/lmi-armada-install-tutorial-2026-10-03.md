# lmi（POCO F2 Pro / Redmi K30 Pro）刷 ArmadaOS Linux —— 完整教程

> 版本：2026-10-03 · 实测机型 lmi（256 GB）· 全部步骤在本机真机验证过
> 配套文件：~`~/Downloads/lmi-armada/`（镜像/U盘/文档）· 本文档也在 U 盘 `lmi-armada/` 里

---

## 总览：一共 4 个文件

| 文件 | 大小 | 作用 |
|---|---|---|
| `lmi-partition-20261003.zip` | 4,448 B | **分割分区**：userdata → userdata + linuxroot（只改 GPT） |
| `lmi-flash-linux-20261003.zip` | 28,919,206 B | **刷 Linux**：rootfs → linuxroot，boot → boot，**自动清 dtbo** |
| `armadaos-lmi-20261003.img.zst` | 6,051,622,096 B | **rootfs 镜像**（必须与上面那个 zip **放同一目录**） |
| `lmi-restore-android-20261003.zip` | 4,061 B | **回安卓**：合并回单分区 + 重格 userdata（带 encrypt）+ 重置 metadata |

校验值（务必先核对）：

```
525066011f945b88021c4d14dc9967afe9a590edd7de43c64da96ffce63dddb6  lmi-flash-linux-20261003.zip
91a0ef2d922bb8691dcbdd922f4603e13f18fcaeb8e39612c1158026758a7b95  lmi-partition-20261003.zip
188602a35ded66fd6535e52509c671da95c4a97a248980823055ebf9f26cfc0b  lmi-restore-android-20261003.zip
1ed514db3ed219c8050cef4332d5b9f92d85660db4d0a8a528e6e7bb44a69d04  armadaos-lmi-20261003.img.zst
```

---

## 0. 准备

**手机**：bootloader 已解锁；recovery 分区已刷 TWRP（kit 里 `lmi-twrp-A15.img`）。

**电脑**：装好 `adb` / `fastboot`。

```bash
adb devices           # 应看到 <序列号>  recovery
# 没反应就换 USB 3.0 口 / 换线（USB 1.1 口只有 12Mbps，传 5.6G 会等到天荒地老）
```

**做备份**（重要，能救命）：

```bash
adb shell 'dd if=/dev/block/sda bs=4096 count=5 2>/dev/null' > gpt-lba1-5.bin   # 现用分区表
adb shell 'sgdisk --backup=/sdcard/gpt-backup.bin /dev/block/sda'               # sgdisk 备份
adb pull /sdcard/gpt-backup.bin .
```

> ⚠️ 本机 UFS **逻辑扇区 = 4096 字节**。手动读 GPT 时 header 在偏移 4096、分区项在 8192；
> 按 512 去读只会得到一堆 0。

---

## 1. 进 TWRP

```bash
adb reboot recovery          # 已有 adb 时
```
没有 adb：长按 **音量上 + 电源** 开机 → 看到开机第一屏后松手，选 recovery。

---

## 2. 把文件放进手机

**方式 A：U 盘（推荐，payload 5.6 GB 不用另传）**

1. U 盘格式 exFAT（>4 GB 文件必须）
2. 整个 `lmi-armada/` 文件夹拷到 U 盘根目录（三个 zip + payload + 文档）
3. U 盘插 OTG 转接头 → 手机
4. TWRP →「挂载」→ 勾选 **USB OTG**
5. 路径就是 `/usb-otg/lmi-armada/`

**方式 B：adb push 到 /sdcard**

```bash
adb push lmi-partition-20261003.zip  /sdcard/
adb push lmi-flash-linux-20261003.zip /sdcard/
adb push armadaos-lmi-20261003.img.zst /sdcard/     # 5.6G，USB3 口约 3-10 分钟
adb push lmi-restore-android-20261003.zip /sdcard/
```

> ⚠️ `armadaos-lmi-*.img.zst` 必须和 `lmi-flash-linux-*.zip` **在同一个目录**，
> 脚本会在 zip 所在目录、`/sdcard`、`/usb-otg` 等位置自动找它。

---

## 3. 分割分区（`lmi-partition-20261003.zip`）

TWRP →「安装」→ 选中 zip → 滑动确认。

会出现**音量键菜单**（10 秒无操作 = 取消）：

| 键 | 作用 |
|---|---|
| 音量下 | 下一项 |
| 音量上 | 确定 |
| 电源 | 取消 |

按机器容量给出档位，256 GB 机型可选：

- `全部剩余`：只建 linuxroot，**不留安卓 userdata**（单系统）
- `100 GiB`：userdata ≈126 GiB + linuxroot 100 GiB（**双系统，推荐**）
- `50 / 150 GiB`：其他分配

脚本做的事：
1. 把当前 GPT 备份到 `/sdcard/lmi-gpt-backup-<时间>.bin`
2. 删除用户区并重建 **34=userdata / 35=linuxroot**
3. `blockdev --rereadpt` 让内核重读
4. 对新 linuxroot 尝试 mkfs ext4（**失败也无所谓**，rootfs 镜像是 raw dd 覆盖）
5. 打印新分区表

**验证**（可选，刷完就想确认）：

```bash
adb shell 'sgdisk --print /dev/block/sda | tail -4'
#  34  2883584  35960828  126.2 GiB  A03A  userdata
#  35 35960830 62175228  100.0 GiB  8300  linuxroot
```

> ✅ 设计如此：**分区包只改分区表，绝不动你的数据**。改 GPT 可以回滚（有备份），格式化不行。
> 所以刷完分区后安卓照样能开机 —— 这是故意的安全网。

### ⚠️ 一个必须知道的后遗症

userdata 的文件系统还是**原来那么大**（例如 226.2 GiB），但分区已经缩到 126.2 GiB。
安卓短期能正常用，但**当安卓写入超过新分区的部分，会直接写进 linuxroot，把 Linux 冲掉**。

三种处理：
1. **只想装 Linux 先跑起来** → 先按第 5 步刷完 Linux，之后有空再处理（推荐，不浪费 payload 传输）
2. **现在就要双系统稳定** → 见下一步
3. **不要安卓** → 下次分区用「全部剩余」

处理 userdata 尺寸，二选一：

```bash
# 方式 1：用分区包自带的选项（会清空 /sdcard，payload 得重推）
#   写 /sdcard/lmi-part.conf:   format_userdata=1
#   然后重刷 lmi-partition-*.zip

# 方式 2：TWRP 里手动（先重启一次 TWRP 拿干净内核，否则可能报 In use by the system）
adb shell 'umount /sdcard; umount /data'
adb shell 'make_f2fs -O encrypt,extra_attr,inode_checksum,sb_checksum -l userdata -f /dev/block/sda34'
```

---

## 4. 刷 Linux（`lmi-flash-linux-20261003.zip`）

TWRP →「安装」→ 选中 zip → 音量键菜单：

| 选项 | 含义 |
|---|---|
| **[1] flash rootfs + boot** | **完整安装（就用这个）** |
| [2] rootfs only | 只写 rootfs，不动 boot/dtbo |
| [3] boot only | 只写 boot + 清 dtbo |

选 **[1]** 后脚本会：

1. 在 zip 同目录找 `armadaos-lmi-*.img.zst`
2. **边解压边写**：`zstd -dc | dd bs=8M` → `/dev/block/by-name/linuxroot`
3. `dd` 自带的 `payload/boot.img`（主线 Linux 启动镜像，内含改好的 DTB）→ `boot`
4. **把 `dtbo` 清零**（关键！见下）
5. 打印完成信息

耗时：rootfs 5.6 GB 解压 + 写入，几分钟（进度条会走）。

> 想跳过清 dtbo（不推荐）：`/sdcard/lmi-flash.conf` 写 `no_dtbo=1`。
> 只想预演：`dry_run=1`。
> 想指定 payload：`img=/usb-otg/lmi-armada/armadaos-lmi-20261003.img.zst`。

---

## 5. 首启进 ArmadaOS

```bash
adb reboot          # 或直接长按电源重启
```

首次启动 30–60 秒。之后：

- Linux 桌面 / 游戏模式
- 维护通道：SSH（`root@<手机IP>`，免密 `id_ed25519`）+ USB 串口
- 手机 root 密码：`147147`

### 如果黑屏 / 重启直接掉进 fastboot

**99% 是 dtbo 没清**（或 boot 不是 Linux 镜像）。补救：

```bash
# 进 TWRP 后
adb shell 'dd if=/dev/zero of=/dev/block/by-name/dtbo bs=1M count=32'
adb shell 'sync'
adb reboot
```

原理：主线内核不走高通 DTB overlay；dtbo 里若还有原厂内容，内核会拿到**错误的硬件描述**，
在启动早期就挂 → 黑屏或掉 fastboot。所以安装 Linux 时 **dtbo 必须全零**。

---

## 6. 回安卓（`lmi-restore-android-20261003.zip`）

TWRP →「安装」→ 选中 zip → 选 **[1]**：

1. 删除 linuxroot，把 userdata 恢复成整块（回到单分区）
2. **重新格式化 userdata**（`-O encrypt,...`）
3. **重格 metadata**（清掉旧加密密钥）
4. 校验新分区表

然后重启 → 进 MIUI（全新首启，等同恢复出厂）。

> ⚠️ 这两步（encrypt 特性 + 重置 metadata）是必须的。否则 MIUI 会在启动 9 秒时
> `vdc: cryptfs enablefilecrypto Failed` → **自动重启回 recovery**，表现为"进不了安卓"。

**连原厂 boot / dtbo 一起还原**（可选）：

```bash
adb push backups/lmi-backups-2026-09-13/boot-current-20260913.img /tmp/boot.img
adb push backups/lmi-backups-2026-09-13/dtbo-current-20260913.img /tmp/dtbo.img
adb shell 'dd if=/tmp/boot.img of=/dev/block/by-name/boot bs=8M'
adb shell 'dd if=/tmp/dtbo.img of=/dev/block/by-name/dtbo bs=8M'
adb shell sync
```
（大文件先 `zstd` 压一下再 push 快 7 倍；`boot` 28M→22M、`dtbo` 32M→0.7M）

---

## 7. 排错速查

| 现象 | 原因 | 处理 |
|---|---|---|
| 刷完就掉进 fastboot / 黑屏 | dtbo 没清 | 见第 5 步清零 |
| 安卓启动 9 秒后回 recovery | userdata 缺 f2fs `encrypt` 特性 / metadata 残留旧密钥 | 带 `-O encrypt` 重格 userdata + 重置 metadata |
| `make_f2fs ... In use by the system` | 分区被占/节点陈旧 | **重启一次 TWRP** 再格 |
| 分区包最后报 `mke2fs failed` | TWRP 在 rereadpt 后新建的节点 EBUSY | 无害（新版已改成非致命） |
| 分区包不认（拒绝执行） | 分区表里有别的分区在目标之后 | 先还原成单分区再分区 |
| U 盘 unmount 说 `target is busy` | 还有进程在读写（例如 sha256sum 在读大文件） | 等它读完，或 `lsof +D <挂载点>` 找出进程 |
| adb 传 5.6G 慢到 1 MB/s | 插在 USB 1.1/2.0 慢口 | 换 USB 3.0 口 |

**读 GPT 的正确姿势**（本机 4096 字节扇区）：

```bash
adb shell 'dd if=/dev/block/sda bs=4096 skip=1 count=5 2>/dev/null' > gpt.bin
#  header @0 (EFI PART) · 分区项 @4096 · 每项 128 字节
```

---

## 8. 回滚 / 恢复

- **分区表**：`adb shell 'sgdisk --load-backup=/sdcard/lmi-gpt-backup-<时间>.bin /dev/block/sda'`
  （或 `sgdisk -l` 看备份，注意本机扇区 4096）
- **boot / dtbo**：见第 6 步（原厂镜像在 `backups/lmi-backups-2026-09-13/`）
- **安卓单分区**：直接刷 `lmi-restore-android-*.zip`
- **整套 Linux 重装**：再刷一次 `lmi-flash-linux-*.zip`（会覆盖 linuxroot）

---

## 附：一次完整成功流程（实测记录）

```
1. TWRP 里刷 lmi-partition-*.zip，选 100 GiB
   → 34 userdata 126.2 GiB + 35 linuxroot 100.0 GiB
2. TWRP 里刷 lmi-flash-linux-*.zip，选 [1]
   → rootfs 写入 linuxroot（ext4 超级块 magic 53 ef ✓）
   → boot = v21 主线镜像（sha256 6f37d093… ✓）
   → dtbo 全零（清零前是原厂 d7b7ab1e ✗ → 掉 fastboot）
3. adb reboot → 首启约 40 秒 → ArmadaOS ✅
4. 回安卓：刷 lmi-restore-android-*.zip 选 [1]
   → userdata 重格（带 encrypt）+ metadata 重置 → MIUI 全新首启 ✅
```
