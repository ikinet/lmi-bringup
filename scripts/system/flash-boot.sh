#!/bin/bash
# 刷入 lmi boot 分区并重启。用法: flash-boot.sh <boot.img>
set -e
IMG="${1:?用法: flash-boot.sh <boot.img>}"
[ -f "$IMG" ] || { echo "找不到 $IMG"; exit 1; }

echo "== 等待 fastboot 设备 =="
for i in $(seq 1 60); do
    if fastboot devices 2>/dev/null | grep -q fastboot; then break; fi
    sleep 1
done
fastboot devices | grep -q fastboot || { echo "没有 fastboot 设备"; exit 2; }

echo "== 当前槽位信息 =="
fastboot getvar unlocked 2>&1 | tail -1
echo "== 刷入 $(basename "$IMG") ($(stat -c%s "$IMG") B) =="
fastboot flash boot "$IMG"
echo "== 校验回读 =="
fastboot getvar partition-size:boot 2>&1 | tail -1
echo "== 重启 =="
fastboot reboot
echo "已下发重启。"
