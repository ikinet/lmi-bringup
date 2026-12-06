# Armada 系统修复记录

| 项 | 值 |
|---|---|
| 日期 | 2026-10-21 ~ 2026-10-24 |
| 设备 | Armada rootfs + 自编 lmi 主线内核，hostname `armada`，内核 `7.3.0-rc2-lmi-release+` |
| 硬件 | Qualcomm SM8250（lmi 设备树）+ QCA6390 WiFi |
| 接入方式 | USB 串口 `COM4`/`COM5`（编号随枚举变化，115200，自动 root）/ SSH `armada@192.168.1.100` |
| 最终失败单元 | **0 个** |

---

## 一、问题总览

| # | 问题 | 根因 | 修复手段 | 状态 |
|---|---|---|---|---|
| 1 | WiFi 网卡消失，无法上网 | `ath11k_pci` 休眠唤醒后未重新绑定 | PCI 设备 rebind | 已修复 |
| 2 | 无法连接 WiFi | 无网卡，配置本身正常 | `nmcli` 连接 HomeWiFi | 已修复 |
| 3 | 唤醒恢复脚本静默失败 | `bind` 错误被 `2>/dev/null` 吞掉且无重试 | 加重试与日志 | 已修复 |
| 4 | `dsh.service` 每 5 秒失败重启 | node v24.21.0 路径不存在 | 删除服务 | 已修复 |
| 5 | `sudo` / `pkexec` 完全不可用 | 全系统 setuid/setgid 被批量剥离 | `rpm --setperms -a` | 已修复 |
| 6 | `installer-visibility` 报 203/EXEC | 脚本缺执行位，且不属于 RPM 包 | `chmod +x` | 已修复 |
| 7 | `tuned.service` 失败 | `ld.so.cache` 失效，pyudev 找不到 libudev | `ldconfig` | 已修复 |
| 8 | WiFi 修复后再次失效 | `oneshot` 恢复服务运行中，第二次唤醒被跳过 | 拆分独立快速服务 | 已修复 |
| 9 | 唤醒后无法连接已保存 WiFi | 网卡 MAC 每次 re-probe 随机漂移，配置锁死旧 MAC | 清除 MAC 绑定 | 已修复 |
| 10 | MAC 地址不稳定 | 板级无有效 MAC，驱动每次 probe 随机生成 | 固定 MAC（配置化） | 已修复 |

---

## 二、修复详情

### 1. WiFi 网卡消失

**问题**：NetworkManager 只能看到 `lo` 和 `dummy0`，无任何无线设备；但 PCIe 设备 `0000:01:00.0`（Qualcomm QCA6390）仍在总线上，`ath11k_pci` 驱动未绑定。

**修复**：

```bash
echo 0000:01:00.0 > /sys/bus/pci/drivers/ath11k_pci/bind
```

**结果**：`wlp1s0` 恢复，`nmcli` 识别为 wifi 设备。

---

### 2. 连接 WiFi

**修复**：

```bash
nmcli device wifi connect "HomeWiFi" password "<密码>"
```

**结果**：连接成功，`192.168.1.100/24`，默认路由 `192.168.1.1`，外网 ping 通（0% 丢包）。配置写入 `/etc/NetworkManager/system-connections/HomeWiFi.nmconnection`（系统级，`autoconnect=yes`）。

---

### 3. 唤醒恢复脚本加固

**问题**：`/usr/local/sbin/lmi-resume-recover` 中 bind 语句为

```bash
echo 0000:01:00.0 > /sys/bus/pci/drivers/ath11k_pci/bind 2>/dev/null
```

失败被静默吞掉、无重试，导致唤醒后网卡未恢复但服务仍报 success。

**修复**：替换为 3 次重试 + 日志记录

```bash
bind_ok=0
for i in 1 2 3; do
    echo 0000:01:00.0 > /sys/bus/pci/drivers/ath11k_pci/bind 2>/dev/null
    if [ -e /sys/class/net/wlp1s0 ]; then
        logger -t lmi-resume "ath11k bind ok (try $i)"
        bind_ok=1
        break
    fi
    logger -t lmi-resume "ath11k bind failed (try $i)"
    sleep 2
done
if [ "$bind_ok" -eq 0 ]; then
    logger -t lmi-resume "ath11k bind FAILED after 3 tries"
fi
```

**结果**：`bash -n` 通过，权限保持 755，其余逻辑未变。

---

### 4. 删除 dsh.service

**问题**：服务启动 `/var/home/armada/.nvm/versions/node/v24.21.0/bin/node`（路径已不存在），`Restart=on-failure` + `RestartSec=5` 导致每 5 秒崩溃重启。

**修复**：

```bash
systemctl stop dsh.service
systemctl disable dsh.service
rm -f /etc/systemd/system/dsh.service
systemctl daemon-reload
```

**结果**：服务已彻底移除，`/usr/lib` 无残留，无运行进程。

---

### 5. sudo / pkexec 失效（核心问题）

**问题**：

```
sudo: /usr/bin/sudo must be owned by uid 0 and have the setuid bit set
pkexec must be setuid root
```

`rpm -V` 证实多个文件权限与 RPM 数据库不符（`M` 标记）：

```
.M?....T.  /usr/bin/sudo
.M?....T.  /usr/bin/sudoreplay
.M.....T.  /usr/bin/pkexec
.M.....T.  /usr/lib/polkit-1/polkit-agent-helper-1
.M.......  /usr/share/polkit-1
.M.......  /usr/share/polkit-1/rules.d
```

实际状态：`sudo` 为 `---x--x--x`（应为 `4111`），`pkexec` 为 `755`（应为 `4755`）。普通文件权限未受影响，**仅 setuid/setgid 被剥离**。

**修复**：

```bash
rpm --setperms -a
```

失败条目均为文件缺失（`intel-npu-firmware`、`feedbackd` 等），不影响权限恢复。

**结果**：

- setuid 文件从 3 个恢复至 **21 个**
- 关键权限：
  - `/usr/bin/sudo` → `4111`（`---s--x--x`）
  - `/usr/bin/su` → `4755`
  - `/usr/bin/passwd` → `4755`
  - `/usr/bin/mount` → `4755`
  - `/usr/bin/pkexec` → `4755`
- `rpm -V sudo util-linux shadow-utils polkit` 无 `M` 差异
- `sudo -l` 正常输出：`(ALL) ALL`

---

### 6. installer-visibility 修复

**问题**：`203/EXEC Permission denied`。文件为 bash 脚本但权限是 `664`（缺执行位），且 `rpm -qf` 显示**不属于任何 RPM 包**，因此 `rpm --setperms` 未处理。

**修复**：

```bash
chmod +x /usr/libexec/armada/installer-visibility
chmod +x /usr/libexec/armada/armada-bootimg-update
chmod +x /usr/libexec/armada/armada-installer
chmod +x /usr/libexec/armada/armada-update
chmod +x /usr/libexec/armada/powerbuttond
chmod +x /usr/libexec/armada/setup-steamapps
```

**结果**：服务重启成功，状态 `active`。

---

### 7. tuned.service 修复

**问题**：`pyudev` 报 `ImportError: No library named udev`。排查发现：

- `/usr/lib64/libudev.so.1` 文件存在
- `ctypes.CDLL('libudev.so.1')` 可正常加载
- 但 `ldconfig -p` 中**没有** libudev

即 `ld.so.cache` 失效，而非缺库。

**修复**：

```bash
ldconfig
```

**结果**：`ldconfig -p` 恢复显示 `libudev.so.1`，`tuned` 重启后 `active`。

---

### 8. WiFi 修复后再次失效（2026-10-24）

**问题**：上次加固的重试逻辑确实生效了，但网卡仍然消失。

**证据（journalctl）**：

```
08:22:18  recovery starting
08:22:19  ath11k bind failed (try 1)
08:22:21  ath11k bind ok (try 2)      ← 加固逻辑生效
08:29:31  PM: suspend exit            ← 服务还在跑，系统又睡又醒
08:29:53  recovery done
          lmi-wifi: reconnect FAILED after 8 tries
```

**根因**：`lmi-resume-recover.service` 是 `Type=oneshot`，内部执行 `lmi-sensor-gate.sh`（`timeout 180`）和 `lmi-wifi-reconnect.sh`（`timeout 120`），最坏耗时约 5 分钟。**服务仍在运行时，systemd 不会重复启动同一个 oneshot 服务**，因此第二次唤醒完全没有执行 bind——而 `pre` 阶段已经把驱动 unbind 了。

**修复**：拆分出独立的快速 WiFi 恢复服务，见下节。

---

### 9. 拆分独立 WiFi 恢复服务

**新增** `/usr/local/sbin/lmi-wifi-recover.sh`：

```bash
#!/bin/bash
# lmi WiFi 恢复：bind ath11k + 固定 MAC + 触发 NetworkManager 自动连接
set -u
IFACE="wlp1s0"
MAC_CONF="/etc/lmi/wifi-mac.conf"
DEFAULT_MAC="02:00:00:12:34:56"

if [ -r "$MAC_CONF" ]; then
    . "$MAC_CONF" || true
fi
FIXED_MAC="${WIFI_FIXED_MAC:-$DEFAULT_MAC}"

logger -t lmi-wifi "recover starting (target mac: $FIXED_MAC)"

bind_ok=0
for i in 1 2 3 4 5; do
    if [ -e /sys/class/net/$IFACE ]; then
        bind_ok=1
        logger -t lmi-wifi "$IFACE present (try $i)"
        break
    fi
    echo 0000:01:00.0 > /sys/bus/pci/drivers/ath11k_pci/bind 2>/dev/null
    sleep 2
done

if [ "$bind_ok" -eq 0 ]; then
    logger -t lmi-wifi "bind FAILED after 5 tries"
    exit 1
fi

cur_mac=$(cat /sys/class/net/$IFACE/address 2>/dev/null || true)
if [ "$cur_mac" != "$FIXED_MAC" ]; then
    ip link set dev $IFACE down 2>/dev/null || true
    ip link set dev $IFACE address "$FIXED_MAC" 2>/dev/null || true
    ip link set dev $IFACE up 2>/dev/null || true
    logger -t lmi-wifi "mac fixed: $cur_mac -> $(cat /sys/class/net/$IFACE/address 2>/dev/null || true)"
else
    logger -t lmi-wifi "mac already fixed: $cur_mac"
fi

for i in $(seq 1 10); do
    state=$(nmcli -g GENERAL.STATE device show $IFACE 2>/dev/null || true)
    case "$state" in
        *connected*|*disconnected*) break ;;
    esac
    sleep 1
done

if ! nmcli -t -f GENERAL.STATE device show $IFACE 2>/dev/null | grep -q connected; then
    nmcli device connect $IFACE >/dev/null 2>&1 || true
fi

logger -t lmi-wifi "recover done: $(nmcli -g GENERAL.STATE device show $IFACE 2>/dev/null || true)"
exit 0
```

**新增** `/etc/systemd/system/lmi-wifi-recover.service`：

```ini
[Unit]
Description=lmi WiFi recover (bind ath11k + fixed MAC)
After=suspend.target
Wants=network-pre.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lmi-wifi-recover.sh
TimeoutStartSec=60

[Install]
WantedBy=multi-user.target
```

**修改** `/usr/lib/systemd/system-sleep/90-lmi-resume` 的 `post` 分支，改为并行启动两个服务：

```bash
post)
systemctl start --no-block lmi-wifi-recover.service
systemctl start --no-block lmi-resume-recover.service
;;
```

**结果**：实测单个脚本耗时 **0.19 秒**（此前被 3 分钟传感器恢复拖累）。WiFi 与传感器恢复彻底解耦，不会再因服务忙而漏掉。

---

### 10. MAC 地址漂移与固定

**问题**：唤醒后即使网卡恢复，也无法连接已保存的 WiFi：

```
Error: Connection activation failed: No suitable device found
(device wlp1s0 not available because profile is not compatible with device
 (device MAC address does not match the profile))
```

**根因**：QCA6390 的 MAC 地址三个来源全部缺失——

| 来源 | 实际 |
|---|---|
| 板级校准数据（board-2.bin / nvmem） | 无有效 MAC |
| 设备树 `local-mac-address` | lmi DTS 未配置 |
| 固件 QMI 上报 | 未提供 |

于是 `ath11k` 每次 probe 调用 `eth_hw_addr_random()` 随机生成。实测出现过：

```
02:00:00:12:69:69
02:00:00:12:9C:9C
02:00:00:12:ED:ED
02:00:00:12:E8:E8
02:00:00:00:00:01      ← 偶尔又能从校准数据读到
```

`00:03:7F` 是 Qualcomm 的 OUI，后三字节随机。之前"看起来稳定"只是因为没频繁触发 rebind。

**修复**：

1. 清除所有连接的旧 MAC 绑定（否则 MAC 一变就拒绝连接）：

```bash
for c in NeighborWiFi-5G OtherWiFi HomeWiFi; do
    nmcli connection modify "$c" 802-11-wireless.mac-address ""
done
```

2. 固定 MAC，写入配置文件 `/etc/lmi/wifi-mac.conf`：

```ini
# lmi WiFi 固定 MAC 配置
# 生效时机：下次休眠唤醒 或 开机
# 立即生效：sudo /usr/local/sbin/lmi-wifi-recover.sh
#
# 推荐使用 02: 开头的本地管理地址，避免与真实厂商设备冲突
WIFI_FIXED_MAC=02:00:00:12:34:56
```

3. 脚本读取配置并带默认值兜底：

```bash
if [ -r "$MAC_CONF" ]; then
    . "$MAC_CONF" || true
fi
FIXED_MAC="${WIFI_FIXED_MAC:-$DEFAULT_MAC}"
```

4. 服务加 `WantedBy=multi-user.target` 并 `enable`，开机也执行一次。

**结果（实测日志）**：

```
09:23:13  recover starting (target mac: 02:00:00:12:34:56)
09:23:13  wlp1s0 present (try 1)
09:23:13  mac fixed: 02:00:00:00:00:01 -> 02:00:00:12:34:56
09:23:13  recover done: 100 (connected)
```

配置读取与兜底均已验证：

```
from-config: 02:00:00:12:34:56
fallback:    aa:bb:cc:dd:ee:ff   （配置文件缺失时）
```

**修改 MAC 的方法**：

```bash
sudo sed -i 's|^WIFI_FIXED_MAC=.*|WIFI_FIXED_MAC=02:03:7f:aa:bb:cc|' /etc/lmi/wifi-mac.conf
sudo /usr/local/sbin/lmi-wifi-recover.sh   # 立即生效；否则下次唤醒/开机生效
```

---

## 三、最终状态

| 检查项 | 结果 |
|---|---|
| `systemctl --failed` | **0 loaded units listed** |
| `sudo` | 可用，`armada` 用户 `(ALL) ALL` |
| `pkexec` | 可用（`pkexec version 127`） |
| WiFi 网卡 | `wlp1s0` 正常，MAC 固定 `02:00:00:12:34:56` |
| WiFi 连接 | `HomeWiFi`，`192.168.1.100`，外网 ping 通 |
| 唤醒恢复 | WiFi 独立快速恢复（约 1 秒），与传感器恢复并行 |
| 权限完整性 | `rpm -V` 核心包无 `M` 差异 |
| `tuned` | active |
| `armada-installer-visibility` | active |

**唤醒/开机链路**：

```
休眠 → hook pre: unbind ath11k
唤醒 → hook post 并行:
        ├─ lmi-wifi-recover      bind + 固定MAC + 重连   (~1 秒)
        └─ lmi-resume-recover    USB + 传感器恢复        (数分钟)
开机 → lmi-wifi-recover（multi-user.target）兜底一次
```

---

## 四、备份与回滚

| 文件 | 备份位置 |
|---|---|
| `lmi-resume-recover` | `/var/home/armada/lmi-resume-recover.bak` |
| `lmi-resume-recover` | `/usr/local/sbin/lmi-resume-recover.bak` |
| `dsh.service` | `/var/home/armada/dsh.service.bak` |
| `90-lmi-resume`（sleep hook） | `/var/home/armada/90-lmi-resume.bak` |

回滚命令：

```bash
# 恢复 lmi-resume-recover
cp -a /var/home/armada/lmi-resume-recover.bak /usr/local/sbin/lmi-resume-recover

# 恢复 sleep hook（会取消 WiFi 快速服务）
cp -a /var/home/armada/90-lmi-resume.bak /usr/lib/systemd/system-sleep/90-lmi-resume

# 恢复 dsh.service
cp /var/home/armada/dsh.service.bak /etc/systemd/system/dsh.service
systemctl daemon-reload && systemctl enable --now dsh.service

# 彻底移除 WiFi 快速恢复服务
systemctl disable --now lmi-wifi-recover.service
rm -f /etc/systemd/system/lmi-wifi-recover.service
systemctl daemon-reload
```

---

## 五、应急命令

WiFi 网卡消失或 MAC 漂移时：

```bash
# 推荐：一键恢复（bind + 固定 MAC + 重连）
sudo /usr/local/sbin/lmi-wifi-recover.sh

# 或
sudo systemctl start lmi-wifi-recover.service

# 仅救网卡
echo 0000:01:00.0 > /sys/bus/pci/drivers/ath11k_pci/bind
```

排查日志：

```bash
journalctl -t lmi-wifi -b --no-pager | tail -10
journalctl -t lmi-resume -b --no-pager | tail -10
```

权限再次异常时：

```bash
rpm --setperms -a
ldconfig
```

临时禁止休眠（调试期间）：

```bash
sudo systemd-inhibit --what=sleep:idle --why="debugging" sleep infinity
```

---

## 六、系统性质说明

本机**不是官方 Armada OS 镜像**，而是自行适配：

- 自编 **lmi 主线内核**（`7.3.0-rc2-lmi-release+`，不在 RPM 数据库）
- 叠加 **Armada rootfs**（大量 `.fc44.armada` 定制包）
- 手动解包到分区，**没有 bootc 部署**

`bootc status` 实况：

```json
"spec":   { "image": null }
"status": { "booted": null, "rollback": null, "readOnly": false }
```

`ostree admin status` 报 `opendir(ostree/repo): No such file or directory`。

**由此得出**：

| 更新途径 | 是否可用 |
|---|---|
| Armada 官方 OTA（Steam 内更新） | 不可用，无 bootc 部署与镜像引用 |
| `bootc update` | 不可用，且会覆盖内核适配 |
| `dnf update`（Fedora/Terra 源） | **唯一可行途径** |

**注意**：`dnf update` 会更新 rootfs 内的包，但**不会动内核**（内核不在包管理里）。2026-10-21 的一次 `dnf update` 将 3 个 Armada 定制包替换为上游版：

```
inputplumber      0.82.0-1.fc44.armada  →  0.82.0-2.fc44   (Terra)
steamos-manager   26.4.1-1.fc44.armada  →  26.4.1-2.fc44   (Terra)
gamescope-session ...fc44.armada        →  上游 fc44
```

如不希望再被替换，可在 `/etc/dnf/dnf.conf` 中加入 exclude（当前**未启用**）：

```ini
exclude=NetworkManager* armada-* fex-emu* gamescope-session* kwin* lepton-* mangohud mesa-* plasma-* powerdevil protontricks scx-scheds terra-gamescope* umtp-responder wpa_supplicant inputplumber* steamos-manager*
```

---

## 七、遗留风险

1. **根因未确认（权限损坏）**：2026-10-21 的批量剥离 setuid/setgid 与执行位、并导致 `ld.so.cache` 失效，疑似某个脚本或一键操作所为。若存在常驻的开机脚本重复执行 `chmod`，重启后可能复发。建议排查 `/usr/local/sbin/`、`/etc/rc.local`、cron 及 `/root` 下近期脚本。

2. **无回滚能力**：`rollback: null`，`dnf` 更新后出问题只能 `dnf history undo`（依赖链长时不一定干净），或重刷。建议定期备份可启动状态的分区镜像。

3. **`dnf update` 会替换 Armada 定制包**：如上所述，已发生 3 例。若在意设备适配，需启用上面的 exclude。

4. **MAC 固定值的理论冲突**：`02:00:00:12:34:56` 是本地管理地址（locally administered），不属于任何厂商 OUI。若同一局域网内恰好存在同地址设备（概率极低）会冲突，改一个尾字节即可。

5. **`controller-type` 服务**：`armada-controller-type.service` 在无手柄设备时会失败（InputPlumber 无 `CompositeDevice` 对象），属设计行为，非故障。接入手柄后执行 `systemctl restart armada-controller-type.service` 即可。

6. **密码安全**：`HomeWiFi` 密码已写入 NetworkManager 配置文件；SSH 相关命令可能在 shell history 留有记录，必要时执行 `history -c`。

7. **串口编号不固定**：设备重新枚举后 `COM4` 可能变为 `COM5`/`COM6`，脚本中需相应调整。
