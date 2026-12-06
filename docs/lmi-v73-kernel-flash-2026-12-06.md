# lmi 换基线到 7.3.0 正式版（2026-12-06 实测）

这次把 lmi 的内核从 7.3.0-rc2 期间的主线（`22098763a10d`）换成 kernel.org 的
`v7.3`（`c03c1a14507d`），重新打包 boot 并落盘。下面是完整过程，包括怎么在**没有
USB 退路**的情况下把风险压到最低。

## 1. 先搞清楚在役镜像是什么

`lmi/images/dualboot/` 下有三代镜像，载荷格式不一样，别拿错模板：

| 镜像 | 载荷 | 说明 |
|---|---|---|
| `boot-lmi-menu-v6-20261113.img` | **KPMF 容器**（解压 128 MB） | MBKP 多条目 + kShimC，带倒计时菜单 |
| `boot-lmi-modem-menu-m435-20261130.img` | **KPMF 容器**（解压 109 MB） | 同上，换了 m435 内核 |
| `boot-lmi-modem-m435onepulse-full.img` | **普通 arm64 Image**（解压 49 MB） | 2026-11-30 起在役的这版：单内核、无菜单 |

判据（`KPMF` 是 `MultiBootKernelPatcher` 的 manifest magic，`inc/manifest.h` 里
`MANIFEST_MAGIC 0x464D504B`）：

```sh
python3 - <<'EOF'
import struct, gzip
d = open('boot.img','rb').read(); ks, = struct.unpack_from('<I', d, 8)
raw = gzip.decompress(d[4096:4096+ks])
print("KPMF 容器" if b'KPMF' in raw else "普通 arm64 Image", len(raw))
EOF
```

在役那版的头部：

```
kernel 17928575   ramdisk 1345563   dtb 130208   page 4096   header v2
cmdline: androidboot.hardware=qcom … systemd.unit=multi-user.target
         systemd.mask=dev-zram0.swap systemd.mask=lmi-wifi-mac.service
```

ramdisk 是 1.35 MB busybox initramfs（`try_mount` ext4 → `switch_root`，里面没有模块），
dtb 是 `sm8250-xiaomi-lmi.dtb`。**没有菜单**，所以切安卓靠 `/var/lib/lmi-switch/`
那套（`boot-android.img` / `boot-return.img` 写分区再重启），不是靠倒计时。

## 2. 打新镜像

普通镜像换内核就是**只换内核段**，ramdisk / dtb / cmdline 全部沿用模板：

```sh
python3 lmi-bringup/scripts/build/repack-mbkp-boot.py \
  build/lmi/out/arch/arm64/boot/Image \
  boot-lmi-v73-20261206.img \
  --template lmi/images/dualboot/boot-lmi-modem-m435onepulse-full.img \
  --total 128M
```

（脚本名里带 `mbkp` 是历史原因，它对普通 Image 同样适用：内核段 = gzip(Image)，
其余字段从模板头里抄，尾部补零到 128 MiB 抹掉 AVB footer。）

打完之后核对，四条都要过：

```
kernel  17931895  (模板 17928575)        ← 只有它变
ramdisk 1345563   相同
dtb     130208    逐字节相同
cmdline 相同
载荷解压后 == build/lmi/out/.../Image
```

这次 dtb 是**逐字节相同**——补丁在 v7.3 上重放出来的设备树和 rc2 的一模一样，
所以 dtb 完全不用动。

## 3. 落盘前先用 kexec 试跑

设备上 `CONFIG_KEXEC=y`、`/usr/bin/kexec` 在位，所以可以先把新内核加载进内存跑一轮，
**boot 分区不动**：

```sh
kexec -l /tmp/Image --dtb=/tmp/boot-dtb.bin \
  --initrd=/tmp/boot-initramfs.cpio.gz --command-line="$(cat /proc/cmdline)"
kexec -e
```

这一步证明了：新内核能起、SSH 通、WiFi 通、`systemctl --failed` 干净、模组 PCIe 能枚举。
不成的话按电源键硬重启就回旧内核。

两个 kexec 特有的坑，别拿它的结果判断功能：

* **花屏**：新内核不重新初始化 DSI，面板还按旧内核的时序在跑。重启就好，不是驱动坏了。
* **模组**：PCIe/MHI 的连续性断了（`1c10000` 报 `Device found, but not active`），
  要用 `rp-aer-off.py` + remove 根口 + rescan 把端点拉回来；拉回来之后 `AT` 会
  90 s 不应答、`CFUN` 卡住。模组的完整流程（PON 复位 + 推镜像）只有冷启动才干净。

## 4. 落盘

`/dev/disk/by-partlabel/boot` 在 Linux 侧不存在，boot 是 `/dev/sde50`
（128 MiB 整，`$(( $(cat /sys/block/sde/sde50/size) / 2048 ))` 能算出来）。流程：

```sh
dd if=/dev/sde50 of=/root/boot-pre-20261206.img bs=4M conv=fsync status=none
dd if=/root/boot-lmi-v73-20261206.img of=/dev/sde50 bs=4M conv=fsync
sync
cmp -n 134217728 /dev/sde50 /root/boot-lmi-v73-20261206.img && echo 回读一致
```

**模块要先装**，否则新内核起得来但 `/lib/modules` 里没有对应版本：

```sh
tar cf - -C build/lmi/out/modules-stage/lib/modules 7.3.0-dirty | ssh lmi 'tar xf - -C /lib/modules'
ssh lmi 'depmod 7.3.0-dirty'
```

五个外挂模块（`smmu_patch` / `rmtfs_map` / `rmnet_ctl_probe` / `mhi_raw` /
`lmi-pon-reset`）也得对着新内核重编——vermagic 对不上直接 `Invalid module format`：

```sh
for d in lmi/kernel/{smmu_patch,rmtfs_map,rmnet_ctl_probe}; do
  make -C <内核树> O=<out> ARCH=arm64 LLVM=1 M=$d modules
done
```

## 5. 结果

| 项 | 结果 |
|---|---|
| 冷启动 | 正常，`systemctl --failed` 只剩 `tuned-ppd`（改动前就有） |
| 显示 | `card0-DSI-1 connected` |
| 模组 | MISSION，`AT+CGATT? +CGATT: 1` |
| 数据 | 40.5 MB / 7.15 MB/s ≈ 57 Mbps（同链路 rc2 上是 4.3 MB/s） |
| 短信 | 正常 |
| GNSS | 起不来（`ExecStartPre` 等 `mhi_raw` 的 `QMI1_stream`，引导脚本只 `insmod chans=EFS`）——rc2 上同样 156 次超时，**不是这次引入的** |

## 6. 中途踩到的两件事（都在设备侧，不在内核）

1. **外挂模块别提前换**。我先把手上的 `/root/*.ko` 换成了 7.3.0 的版本，然后才重启，
   中间那段旧内核上 `insmod` 全是 `Invalid module format`，`smmu_patch` 上不去，
   模组的 DMA 在 PCIe ECAM 窗口取不到完成，`loader rc=0` 但永远到不了 MISSION。
   换模块和换 boot 要在同一次重启里完成。
2. **rfkill 会把 NM 的 WiFi 开关持久化**。有一次 WLAN 被 soft block，NetworkManager
   把 `wifi.enabled=false` 写进 `/var/lib/NetworkManager/`，之后每次启动 WiFi 都是
   `unavailable`，`rfkill unblock` 也没用，得 `nmcli radio wifi on`。
