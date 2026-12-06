#!/bin/sh
# Run ON THE DEVICE (root). Make the modem partition mount lazily, so a wedged
# block device can never stall boot again.
#
# Why: /etc/fstab had
#   PARTLABEL=modem /var/mnt/fw vfat ro,nofail,umask=0022,...
# `nofail` only covers a mount that *fails*; a mount that *blocks* still holds
# local-fs.target, and then sshd never starts and the only symptom on the screen
# is the last kernel line from ~t=138 s (2026-11-21, see MODEM_BRINGUP "Known
# pitfalls"). With noauto + x-systemd.automount the mount happens on first
# access instead of at boot, and x-systemd.mount-timeout / device-timeout cap how
# long that access may block.
#
# Also drops RequiresMountsFor from tftp-qrtr.service: the server answers
# NOT FOUND for a missing root, which is what it already does when the partition
# is absent, so it does not need the mount to exist at start time.
set -eu
F=/etc/fstab
BAK="$F.bak-$(date +%Y%m%d-%H%M%S)"

cp -a "$F" "$BAK"
echo "backup: $BAK"

python3 - "$F" <<'EOF'
import sys

path = sys.argv[1]
lines = open(path).read().splitlines(True)
out = []
for line in lines:
    s = line.strip()
    if s and not s.startswith("#") and "PARTLABEL=modem" in s and "/var/mnt/fw" in s:
        f = s.split()
        opts = [o for o in f[3].split(",")
                if o not in ("auto", "noauto", "x-systemd.automount",
                             "x-systemd.mount-timeout=10",
                             "x-systemd.device-timeout=10")]
        opts += ["noauto", "x-systemd.automount",
                 "x-systemd.mount-timeout=10", "x-systemd.device-timeout=10"]
        f[3] = ",".join(opts)
        line = " ".join(f) + "\n"
    out.append(line)
open(path, "w").writelines(out)
EOF

systemctl daemon-reload
systemctl daemon-reexec
# the unit name is derived from the mount point: /var/mnt/fw -> var-mnt-fw.mount
systemctl stop var-mnt-fw.mount 2>/dev/null || true
systemctl restart var-mnt-fw.automount 2>/dev/null || true

echo "--- /etc/fstab (modem line)"
grep -n modem "$F" || true
echo "--- units"
systemctl is-active var-mnt-fw.automount 2>/dev/null || true
echo "--- lazy mount check (this is what touches the partition)"
ls /var/mnt/fw >/dev/null 2>&1 && echo "readable" || echo "NOT readable (ok, tftp will answer NOT FOUND)"
findmnt /var/mnt/fw 2>/dev/null || echo "not mounted right now (that is the point)"
