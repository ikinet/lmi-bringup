#!/bin/bash
# 构建 lmi installer/rescue boot 镜像
#
# 输入：
#   installer/work/charger-boot/{kernel,dtb}   原始 kernel/dtb
#   installer/work/charger-initramfs/          initramfs 工作目录（/init + bin + www）
# 输出：
#   images/boot-lmi-installer-<日期>-<tag>.img
#
# 用法：
#   scripts/build-installer-boot.sh [输出文件] [tag]
#   REBUILD_UI=1 scripts/build-installer-boot.sh     # 顺便重生成字库并重编 lmi-ui
set -euo pipefail

LMI_ROOT=${LMI_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
INST=$LMI_ROOT/installer
WORK=$INST/work
RDF=$WORK/charger-initramfs
TAG=${2:-v23}
OUT=${1:-$LMI_ROOT/images/boot-lmi-installer-$(date +%Y%m%d)-$TAG.img}
RAMDISK=$WORK/ramdisk-new.gz

# 与 v22 保持一致的 boot 参数（见 installer/work/charger-boot/header.txt）
CMDLINE="androidboot.hardware=qcom androidboot.init_fatal_reboot_target=recovery androidboot.memcg=1 androidboot.usbcontroller=a600000.dwc3 cgroup.memory=nokmem,nosocket earlycon=msm_geni_serial,0xa90000 kpti=off loop.max_part=7 lpm_levels.sleep_disabled=1 msm_rtb.filter=0x237 reboot=panic_warm service_locator.enable=1 swiotlb=2048 console=ttyGS0 loglevel=7 quiet loglevel=3 vt.global_cursor_default=0 logo.nologo"

echo "== 1/5 检查输入"
for f in "$WORK/charger-boot/kernel" "$WORK/charger-boot/dtb" "$RDF/init" \
         "$RDF/bin/lmi-ui" "$RDF/bin/lmi-act" "$RDF/bin/lmi-conf" "$RDF/www/index.html"; do
  [ -e "$f" ] || { echo "缺少: $f" >&2; exit 1; }
done

if [ ! -x "$RDF/bin/sshd" ]; then
  echo "提示：initramfs 里没有 sshd，可先运行 scripts/install-initramfs-ssh.sh" >&2
fi

if [ "${REBUILD_UI:-0}" = 1 ]; then
  echo "== 重生成中文字库并编译 lmi-ui"
  python3 "$INST/src/gen_font.py"
  gcc -O2 -static -I "$INST/src" -o "$INST/src/lmi-ui" "$INST/src/lmi-ui.c" 2>/dev/null
  cp "$INST/src/lmi-ui" "$RDF/bin/lmi-ui"
fi

echo "== 2/5 打包 initramfs"
( cd "$RDF" && find . -print0 | cpio --null -o -H newc --owner=0:0 2>/dev/null | gzip -9 > "$RAMDISK" )
echo "   ramdisk: $(stat -c %s "$RAMDISK") 字节"

echo "== 3/5 生成 boot 镜像"
mkbootimg \
  --kernel "$WORK/charger-boot/kernel" \
  --ramdisk "$RAMDISK" \
  --dtb "$WORK/charger-boot/dtb" \
  --base 0x00000000 \
  --kernel_offset 0x00008000 \
  --ramdisk_offset 0x01000000 \
  --second_offset 0x00000000 \
  --tags_offset 0x00000100 \
  --dtb_offset 0x01f00000 \
  --pagesize 4096 \
  --header_version 2 \
  --os_version 16.0.0 \
  --os_patch_level 2026-06 \
  --cmdline "$CMDLINE" \
  -o "$OUT"

echo "== 4/5 校验"
unpack_bootimg --boot_img "$OUT" | sed -n '1,14p'
echo "   md5: $(md5sum "$OUT" | cut -d' ' -f1)"
echo "   大小: $(stat -c %s "$OUT") 字节"

echo "== 5/5 完成: $OUT"
echo
echo "刷入（手机已在 Linux）："
echo "  dd if=$OUT of=/dev/disk/by-partlabel/boot bs=4M conv=fsync && sync && reboot"
echo "回滚："
echo "  dd if=<旧 boot 备份> of=/dev/disk/by-partlabel/boot bs=4M conv=fsync"
