#!/bin/sh
# lmi: 切到 Linux(ArmadaOS) — 在 TWRP 终端里执行: sh flash-to-linux.sh
D="$(cd "$(dirname "$0")" && pwd)"
[ -r "$D/boot-linux.img" ] || { echo "ERROR: 找不到 $D/boot-linux.img"; exit 1; }
echo "刷入 Linux 引导 (boot + dtbo零)..."
dd if="$D/boot-linux.img" of=/dev/block/by-name/boot bs=4M
dd if="$D/dtbo-zero.img" of=/dev/block/by-name/dtbo bs=4M
sync
echo "完成 ✓ 重启后将进入 ArmadaOS。"
