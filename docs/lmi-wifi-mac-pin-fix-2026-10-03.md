# lmi WiFi 自动重连修复（profile 钉了过期 MAC）

**日期**：2026-10-03　**适用**：ArmadaOS lmi（v1 / v2 rootfs 均可，无需重刷）
**一键脚本**：`scripts/lmi-wifi-fix.sh`

---

## 一、现象

- 休眠唤醒后 / 重启后 **WiFi 不自动连**，得手动点一次
- `journalctl -t lmi-wifi` 里能看到多次：`reconnect FAILED after 8 tries`
- 每次手动连（桌面小程序点 WiFi）之后，**profile 数量会变多**

## 二、原因

NetworkManager 的连接里有「每条连接」的 `mac-address=` 钉，而**它优先级高于全局的**
`wifi.cloned-mac-address`（`/etc/NetworkManager/conf.d/22-wifi-mac-addr.conf` 里钉的是原厂 MAC）。

钉的值是**过去某次随机 MAC**，和网卡真实 MAC 不一致 → **NM 判定该 profile 不可用，连自动连接都不尝试**。
而每次手动连，NM 又新建一个 profile、钉住「当时那个 MAC」→ 越积越多。

```
profile 里的钉:  02:00:00:12:81:81   ← 过期随机值
网卡真实 MAC:    02:00:00:00:00:01   ← lmi-wifi-mac.sh 从 persist 固定（正确）
全局钉:          02:00:00:00:00:01
→ 冲突 → NM 不自动连
```

顺带一个重要坑：**光删 `/etc/NetworkManager/system-connections/*.nmconnection` 文件没用** ——
NM 内存里有副本，会再写回来。**必须用 `nmcli`**。

## 三、先检查（3 条命令，最容易确认）

```bash
nmcli -t -f NAME,UUID,AUTOCONNECT connection show
nmcli -g 802-11-wireless.mac-address connection show <连接名>   # 非空 且 != 真实 MAC → 中招
cat /sys/class/net/wlp1s0/address                               # 真实 MAC
```

## 四、修复

### 方式 A：一键脚本（推荐，1 分钟）

```bash
# 从电脑推过去（或用 U 盘/scp 任意方式放到手机）
scp scripts/lmi-wifi-fix.sh armada@<手机IP>:/tmp/
ssh armada@<手机IP> 'sudo bash /tmp/lmi-wifi-fix.sh'
```

脚本会：备份 → 清掉所有 mac 钉 → 同名去重 → 给 `lmi-wifi-reconnect.sh` 加自愈（幂等）→ 重启 NM 验证。

### 方式 B：手工三步

```bash
# 1) 清钉
sudo nmcli con mod <连接名> 802-11-wireless.mac-address ""
nmcli -g 802-11-wireless.mac-address connection show <连接名>   # 应为空

# 2) 去重（有几个同名就删掉多余的，按 UUID）
nmcli -t -f NAME,UUID connection show
sudo nmcli con delete <重复的 uuid>

# 3) 验证
sudo systemctl restart NetworkManager
sleep 20; nmcli device status | head -3      # 应显示 connected
```

## 五、验证成功的标志

`journalctl -t lmi-wifi -n 10` 应出现：

```
lmi-wifi: clearing stale mac pin on <连接名> (<旧钉> != <真实MAC>)
lmi-wifi: reconnect ok via <连接名> (try 1)
```

（实测：注入假钉后 2 秒内自愈，第 1 次尝试就连上；修复前是 8 次全失败）

## 六、为什么 v2 镜像没带这个修复

- v2 镜像构建于 **2026-10-03 16:54**，里面含的是当时的 `lmi-wifi-reconnect.sh`（只会「强制拉起连接」）
- 但该脚本够不到「NM 判定 profile 不可用」这一层 → 治标不治本
- 「自愈」逻辑 **22:53 才做出来**，晚于 v2 → 镜像里自然没有
- 另外：WiFi profile 是**设备运行时生成**的，不在镜像里，所以镜像本身无法预置

## 七、回滚

- 脚本：`/usr/local/sbin/lmi-wifi-reconnect.sh.bak-<时间戳>`
- profile：`/root/nm-backup-<时间戳>/`（脚本自动备份）

## 八、根治（可选）

1. **把自愈固化进镜像 → 做 v3**（新设备刷完即自带）
2. **写进镜像构建流程**：构建后务必 `chroot <rootfs> /sbin/ldconfig`（见另一份文档），并把自愈版
   `lmi-wifi-reconnect.sh` 放进 `/usr/local/sbin/`
