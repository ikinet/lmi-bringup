#!/bin/bash
# lmi-deploy-linux-boot.sh — 把新的 Linux(ArmadaOS) boot 镜像同步到所有位置
#
# 用法:
#   lmi-deploy-linux-boot.sh <new-boot.img> [--flash] [--modules <staging-modules-dir>]
#     --flash     顺便写入当前 boot 分区（在手机 Linux 本机运行时用）
#     --modules   顺便把模块目录 rsync 到手机 /lib/modules/<dir名> 并 depmod
#
# 说明: dtbo 不用动 —— Linux 永远配 dtbo-zero.img(全零)
set -euo pipefail

IMG=""; FLASH=0; MODULES=""
while [ $# -gt 0 ]; do
  case "$1" in
    --flash)   FLASH=1 ;;
    --modules) MODULES="$2"; shift ;;
    -*)        echo "unknown arg $1" >&2; exit 2 ;;
    *)         IMG="$1" ;;
  esac
  shift || true
done
[ -n "$IMG" ] && [ -f "$IMG" ] || { echo "usage: $0 <new-boot.img> [--flash] [--modules DIR]" >&2; exit 2; }

SIZE=$(stat -c%s "$IMG")
SHA=$(sha256sum "$IMG" | awk '{print $1}')
echo "== new Linux boot =="
echo "   file : $IMG"
echo "   size : $SIZE  (boot 分区 134217728)"
echo "   sha  : $SHA"
[ "$SIZE" -le 134217728 ] || { echo "!! 镜像大于 boot 分区" >&2; exit 1; }
printf '%s' "$(head -c 8 "$IMG")" | grep -q "ANDROID!" || { echo "!! 不是 Android boot 镜像(缺 ANDROID! 头)" >&2; exit 1; }

# ---------- 1) 安卓侧 /sdcard/lmi-switch/boot-linux.img ----------
if command -v adb >/dev/null 2>&1 && adb get-state >/dev/null 2>&1; then
  echo "== [android] push /sdcard/lmi-switch/boot-linux.img =="
  adb push "$IMG" /sdcard/lmi-switch/boot-linux.img
  adb shell 'su -c "chown media_rw:media_rw /sdcard/lmi-switch/boot-linux.img; chmod 660 /sdcard/lmi-switch/boot-linux.img"' || true
  adb shell 'sha256sum /sdcard/lmi-switch/boot-linux.img'
  # ---------- 2) 顺带更新 Linux 分区里的副本(经 root 挂 linuxroot) ----------
  echo "== [android->linux] 更新 linuxroot:/var/lib/lmi-switch/boot-linux.img =="
  adb shell 'su -c "
    mkdir -p /mnt/lr &&
    mount -t ext4 /dev/block/by-name/linuxroot /mnt/lr &&
    cp -f /sdcard/lmi-switch/boot-linux.img /mnt/lr/var/lib/lmi-switch/boot-linux.img &&
    sync && sha256sum /mnt/lr/var/lib/lmi-switch/boot-linux.img &&
    umount /mnt/lr"' || echo "   (跳过: linuxroot 挂载/复制失败)"
elif [ -d /var/lib/lmi-switch ]; then
  # 直接在手机 Linux 上跑
  echo "== [linux] cp -> /var/lib/lmi-switch/boot-linux.img =="
  cp -f "$IMG" /var/lib/lmi-switch/boot-linux.img
  sha256sum /var/lib/lmi-switch/boot-linux.img
else
  echo "!! 既没有 adb 设备，也不在手机 Linux 上 —— 只完成了本地文件操作" >&2
fi

# ---------- 3) 刷当前 boot 分区 ----------
if [ "$FLASH" = 1 ]; then
  if [ -b /dev/disk/by-partlabel/boot ] && [ "$(id -u)" = 0 ]; then
    BAK="/root/boot-pre-$(date +%Y%m%d-%H%M).img"
    echo "== [flash] 备份当前 boot -> $BAK =="
    dd if=/dev/disk/by-partlabel/boot of="$BAK" bs=1M conv=fsync status=none
    echo "   backup sha: $(sha256sum "$BAK" | awk '{print $1}')"
    echo "== [flash] 写入新 boot =="
    dd if="$IMG" of=/dev/disk/by-partlabel/boot bs=4M conv=fsync
    sync
    cmp -n "$SIZE" /dev/disk/by-partlabel/boot "$IMG" && echo "   readback OK"
  else
    echo "!! --flash 需要以 root 在手机 Linux 上运行" >&2
  fi
fi

# ---------- 4) 模块 ----------
if [ -n "$MODULES" ]; then
  [ -d "$MODULES" ] || { echo "!! 模块目录不存在: $MODULES" >&2; exit 1; }
  KREL=$(basename "$(dirname "$MODULES")")   # .../lib/modules/<KREL>
  echo "== [modules] rsync -> lmi:/lib/modules/$KREL =="
  rsync -rltz --chown=root:root --exclude build --delete "$MODULES/" "lmi:/lib/modules/$KREL/"
  ssh lmi "depmod $KREL" && echo "   depmod ok"
fi

echo
echo "完成。要点回顾："
echo "  - Linux 配 dtbo-zero.img(全零) —— 不用改"
echo "  - 三处镜像保持一致: boot 分区 / /sdcard/lmi-switch / linuxroot:/var/lib/lmi-switch"
echo "  - 分享用 rootfs 镜像内也有一份 /var/lib/lmi-switch，重新打包时记得更新"
