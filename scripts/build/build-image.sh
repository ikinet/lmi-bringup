#!/bin/bash
# Build a dd-able ArmadaOS+lmi rootfs image (clean ArmadaOS base + lmi overlay)
# Base   : ~/Downloads/lmi-armada/rootfs/armada-rootfs-20260913.tar.gz (verified pristine, 0 lmi markers)
# Overlay: lmi mods pulled live from the phone (SSH), lmi-switch kept but WITHOUT the android .img files
set -u
KIT=/home/jin/Downloads/lmi-armada
BASE=$KIT/rootfs/armada-rootfs-20260913.tar.gz
OUT=$KIT/images
DATE=$(date +%Y%m%d)
IMG=$OUT/armadaos-lmi-$DATE.img
MNT=/mnt/lmi-armada-build
PHONE=root@192.168.66.109
SSHO="-o BatchMode=yes -o GSSAPIAuthentication=no"
IMG_SIZE=24G

log(){ echo "[$(date +%H:%M:%S)] $*"; }

log "start; free: $(df -h / | awk 'NR==2{print $4}')"
mkdir -p "$OUT"

# 1) create sparse ext4 image
if [ ! -f "$IMG" ]; then
  log "creating $IMG ($IMG_SIZE)"
  truncate -s $IMG_SIZE "$IMG"
  sudo mkfs.ext4 -F -L ubuntu-rootfs -E lazy_itable_init=1 -m 1 "$IMG" >/tmp/mkfs.log 2>&1 || { log "mkfs FAILED"; tail /tmp/mkfs.log; exit 1; }
else
  log "$IMG already exists"
fi

# 2) loop mount
LOOP=$(sudo losetup --find --show --partscan "$IMG") || { log "losetup FAILED"; exit 1; }
log "loop=$LOOP"
sudo mkdir -p "$MNT"
sudo mount "$LOOP" "$MNT" || { log "mount FAILED"; sudo losetup -d $LOOP; exit 1; }
log "mounted"

# 3) extract pristine base rootfs
log "extracting base rootfs (this takes a while)"
sudo tar -xzf "$BASE" -C "$MNT" 2>/tmp/base-extract.err
rc=$?
log "base extract rc=$rc errors=$(wc -l </tmp/base-extract.err)"
[ $rc -ne 0 ] && { log "BASE EXTRACT FAILED"; tail -20 /tmp/base-extract.err; }

# 4) lmi overlay straight from the phone
log "pulling lmi overlay from phone"
sudo bash -c "ssh $SSHO $PHONE 'tar -C / -cf - \
  --exclude=\"./var/lib/lmi-switch/*.img\" \
  ./lib/modules/7.3.0-rc2-lmi-release+ \
  ./lib/firmware/qcom/sm8250/adsp.mbn ./lib/firmware/qcom/sm8250/cdsp.mbn.xz ./lib/firmware/qcom/sm8250/a650_zap.mbn.xz \
  ./lib/firmware/qcom/sm8250/xiaomi ./usr/share/qcom/sm8250/Xiaomi \
  ./usr/local/bin ./usr/local/sbin ./usr/local/lib64 ./usr/local/libexec ./usr/local/include/libssc ./usr/local/share \
  ./etc/systemd/system ./etc/udev/rules.d ./usr/lib/udev/rules.d/80-iio-sensor-proxy-libssc.rules \
  ./etc/NetworkManager/conf.d ./etc/wireplumber/wireplumber.conf.d ./usr/lib/systemd/system-sleep \
  ./etc/ld.so.conf.d/local.conf ./etc/lmi-sleep-guard.conf ./etc/lmi-usb-watchdog.conf ./etc/ssh/sshd_config.d/99-lmi.conf ./etc/fstab \
  ./usr/share/alsa/ucm2 ./var/lib/lmi-switch \
  ./var/home/armada/.config/environment.d ./var/home/armada/.config/kwinoutputconfig.json ./var/home/armada/.config/autostart' | tar -C $MNT -xf -"
rc=$?
log "overlay rc=$rc"

# 5) cleanup overlay junk + fixups
sudo rm -rf "$MNT"/usr/local/lib/bettbox "$MNT"/usr/local/lib64/bettbox* 2>/dev/null
sudo find "$MNT"/usr/local -name '*.bak-*' -o -name '__pycache__' -o -name '*.bak' 2>/dev/null | while read -r f; do sudo rm -rf "$f"; done
# fastrpc user/group
grep -q '^fastrpc:' "$MNT/etc/passwd" || echo 'fastrpc:x:966:965::/:/usr/sbin/nologin' | sudo tee -a "$MNT/etc/passwd" >/dev/null
grep -q '^fastrpc:' "$MNT/etc/group"  || echo 'fastrpc:x:965:' | sudo tee -a "$MNT/etc/group" >/dev/null
# machine-id + ssh host keys -> regenerate on first boot
sudo sh -c ': > "$MNT/etc/machine-id"'; sudo rm -f "$MNT/var/lib/dbus/machine-id" "$MNT"/etc/ssh/ssh_host_* 2>/dev/null
# root password = 147147 (same as phone)
if [ -f "$MNT/etc/shadow" ]; then
  sudo sed -i 's|^root:[^:]*:|root:\$6\$WGuD5l/LrMq4/EJQ\$au/MopaMaergo7crxm0kwocMJNbBY8nk1teVFHvPnp3pV6jn/7PWLcFSP44h1Iw6ImieB3sMEQSzZiTWl6llo/:|' "$MNT/etc/shadow"
fi
# mask bootc/ostree auto-update units (flat deploy)
sudo mkdir -p "$MNT/etc/systemd/system/multi-user.target.wants"
for u in bootc-fetch-apply-updates.service bootc-fetch-apply-updates.timer bootc-finalize-staged.service ostree-finalize-staged.service ostree-remount.service rpm-ostreed-automatic.service rpm-ostreed-automatic.timer rpm-ostree-countme.service rpm-ostree-countme.timer bootc-generic-growpart.service bootc-destructive-cleanup.service; do
  sudo ln -sf /dev/null "$MNT/etc/systemd/system/$u"
done
log "fixups done"

# 6) finish
sync
sudo umount "$MNT" && sudo losetup -d "$LOOP"
log "image built: $(du -h --apparent-size "$IMG" | cut -f1) apparent, $(du -h "$IMG" | cut -f1) on disk"

# 7) compress
log "compressing with zstd"
zstd -T8 -3 -f "$IMG" -o "$IMG.zst" && log "compressed: $(du -h "$IMG.zst" | cut -f1)"

cd "$OUT" && sha256sum "$(basename "$IMG")" "$(basename "$IMG").zst" > "$(basename "$IMG").sha256"
log "ALL DONE"
echo "ARTIFACT $IMG"
echo "ARTIFACT $IMG.zst"
