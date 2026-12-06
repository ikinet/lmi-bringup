#!/bin/sh
# lmi: 切到安卓 — 在 TWRP 终端里执行: sh flash-to-android.sh
D="$(cd "$(dirname "$0")" && pwd)"
[ -r "$D/boot-android.img" ] || { echo "ERROR: 找不到 $D/boot-android.img"; exit 1; }
echo "刷入安卓引导 (boot + dtbo)..."
dd if="$D/boot-android.img" of=/dev/block/by-name/boot bs=4M
dd if="$D/dtbo-android.img" of=/dev/block/by-name/dtbo bs=4M
sync
echo "完成 ✓ 重启后将进入安卓 (MIUI)。"
