# lmi Waydroid 网络修复（内核补 IPv6 策略路由）— 2026-10-09

## 根因
自编内核 `7.3.0-rc2-lmi-release+` 未开 **CONFIG_IPV6_MULTIPLE_TABLES**，导致 Android `netd` 启动时添加 IPv6 策略路由规则失败：
```
E netd : Error adding IPv6 rule: Address family not supported by protocol
E netd : Failed to initialize RouteController
```
RouteController 初始化中止 → **netd 不安装任何 IPv4/IPv6 路由**（table 1002 空）→ Waydroid 容器无默认路由 → 整体断网。
（次因：所在网络阻断 Google，Android 联网校验默认探测 google，会判未验证。已改 captive portal 探测地址为 connectivitycheck.gstatic.com。）

## 修复
内核配置基片 `lmi/configs/m1.config` 增加：
```
CONFIG_IPV6_MULTIPLE_TABLES=y
```
全量重编（约 29 分钟）→ 打包 v28 → 刷 boot + rsync 全部模块 + depmod → 重启。

## 验证（workaround 已停用）
```
内核: 7.3.0-rc2-lmi-release+ #2 SMP PREEMPT Fri Oct 9 21:06:34 CST 2026
ip -6 rule add from all lookup 100 pref 12345   → ADD_OK / DEL_OK   （旧内核必然报 Address family not supported）
容器 table 1002: default via 192.168.240.1 dev eth0 proto static      （netd 自己安装）
容器 ip rule: 10000/11000/15998/16000 …                              （标准 Android 策略路由）
容器 ping 8.8.8.8 / www.baidu.com  → 0% loss                         （连通 + DNS 正常）
```

## 产物
- `boot-mainline-lmi-v28-k73-ipv6rt.img`（sha `9629c544…`，28,368,896 B）— 已刷；备份 `/root/boot-pre-v28.img`
- 模块：`/lib/modules/7.3.0-rc2-lmi-release+/`（1454 个，1.2G）；旧模块备份 `/root/modules-v27-backup.tar.gz`
- 切换套件：`/var/lib/lmi-switch/boot-linux.img` 已更新到 v28（安卓侧脚本优先读这里，故安卓→Linux 也会用 v28）

## workaround（已停用，可删）
```
systemctl disable --now waydroid-netfix.service     # 已执行
rm /etc/systemd/system/waydroid-netfix.service /usr/local/bin/waydroid-netfix.sh   # 待删（先留作回滚）
```

## 遗留（与连通性无关）
内核还缺 **CONFIG_NET_KEY**（PF_KEY）：netd 的 TrafficController 报 `create PF_KEY socket failed: Address family not supported`，影响**按 UID 的流量统计**（NetworkStats 换表失败），不影响上网。要彻底消掉可再开 `CONFIG_NET_KEY=y` 编一版。

## Google 受限
主机所在网络对 Google 的 DNS 污染/阻断，Waydroid 共享同一出口，无法绕过（Play 商店/Google 服务受影响，国内站点正常）。
