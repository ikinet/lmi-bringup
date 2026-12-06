#!/bin/bash
# lmi WiFi「profile 钉了过期 MAC」修复脚本
# 适用：ArmadaOS lmi（v1 / v2 rootfs 均可）
#
# 用法（在手机上，需要 root）：
#   sudo bash lmi-wifi-fix.sh
#
# 做三件事：
#   1) 清掉所有 WiFi 连接里的 mac-address 钉（关键：光删文件没用，NM 内存里有副本）
#   2) 同名连接去重（每个名字只留一个）
#   3) 给 lmi-wifi-reconnect.sh 加自愈（幂等，已打过会跳过）
set -u

RECON=/usr/local/sbin/lmi-wifi-reconnect.sh
STAMP=$(date +%Y%m%d-%H%M%S)

echo "=== 0) 备份 ==="
if [ -f "$RECON" ]; then cp -v "$RECON" "$RECON.bak-$STAMP"; fi
mkdir -p "/root/nm-backup-$STAMP"
cp -v /etc/NetworkManager/system-connections/*.nmconnection "/root/nm-backup-$STAMP/" 2>/dev/null
echo "备份：/root/nm-backup-$STAMP/  +  $RECON.bak-$STAMP"

echo
echo "=== 1) 清除所有 WiFi 连接的 mac-address 钉 ==="
for u in $(nmcli -t -f UUID,TYPE connection show | awk -F: '$2=="802-11-wireless"{print $1}'); do
  n=$(nmcli -g connection.id connection show "$u" 2>/dev/null)
  p=$(nmcli -g 802-11-wireless.mac-address connection show "$u" 2>/dev/null)
  if [ -n "$p" ]; then
    echo "清除 [$n] 的钉：$p"
    nmcli con mod "$u" 802-11-wireless.mac-address ""
  else
    echo "[$n] 无钉，跳过"
  fi
done

echo
echo "=== 2) 同名连接去重（每个名字只留一个）==="
for name in $(nmcli -t -f NAME connection show | sort -u); do
  [ "$name" = "lo" ] && continue
  uuids=$(nmcli -t -f UUID,NAME connection show | awk -F: -v n="$name" '$2==n{print $1}')
  first=1
  for u in $uuids; do
    if [ $first -eq 1 ]; then echo "保留 [$name] $u"; first=0
    else echo "删除重复 [$name] $u"; nmcli con delete "$u"; fi
  done
done

echo
echo "=== 3) 给 lmi-wifi-reconnect.sh 加自愈（幂等）==="
if [ ! -f "$RECON" ]; then
  echo "$RECON 不存在，跳过"
elif grep -q "clearing stale mac pin" "$RECON"; then
  echo "已含自愈，跳过"
else
  python3 - "$RECON" <<"PY"
import sys
p = sys.argv[1]
s = open(p).read()
marker = "for i in $(seq 1 8); do"
hook = '''# 清掉 profile 里过期的 mac-address 钉（否则 NM 判定 profile 不可用，连自动连接都不试）
if [ -n "$CONN" ]; then
  PIN=$(nmcli -g 802-11-wireless.mac-address connection show "$CONN" 2>/dev/null)
  CUR=$(cat /sys/class/net/"$DEV"/address 2>/dev/null)
  if [ -n "$PIN" ] && [ "$PIN" != "$CUR" ]; then
    logger -t lmi-wifi "clearing stale mac pin on $CONN ($PIN != $CUR)"
    nmcli con mod "$CONN" 802-11-wireless.mac-address "" 2>/dev/null
  fi
fi

'''
if "clearing stale mac pin" in s:
    print("already patched")
elif marker in s:
    open(p, "w").write(s.replace(marker, hook + marker, 1))
    print("patched OK")
else:
    print("MARKER NOT FOUND - 请人工检查")
PY
  bash -n "$RECON" && echo "语法检查 OK"
fi

echo
echo "=== 4) 重启 NetworkManager 验证自动连接 ==="
systemctl restart NetworkManager
sleep 20
nmcli device status | head -3
ip -br addr show wlp1s0

echo
echo "=== 5) 核查：每个 WiFi 连接的 mac 钉（应为空）==="
for u in $(nmcli -t -f UUID,TYPE connection show | awk -F: '$2=="802-11-wireless"{print $1}'); do
  n=$(nmcli -g connection.id connection show "$u" 2>/dev/null)
  p=$(nmcli -g 802-11-wireless.mac-address connection show "$u" 2>/dev/null)
  echo "[$n] mac-address='${p}'   (空 = 正常)"
done
echo
echo "完成。若没自动连上：nmcli con up <连接名>"
