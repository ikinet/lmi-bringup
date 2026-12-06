# 脚本

从 204 个实验脚本里挑出的「别人拿去能跑通主流程」的那部分，按用途分类。
**没有放进来的**：一次性探针（`m<编号>-*.py` 系列）、已被取代的历史脚本、
抓取特定崩溃现场的专用工具——它们在原始工作目录里，需要时按
`docs/MODEM_BRINGUP.md` 的编号去查。

## 设备档案（正在迁移）

设备相关的一切——SSH 目标、PCI 地址、MHI 控制器名、网卡名、AT 口、日志路径——
集中在 `devices/<name>/device.conf`。脚本用 `scripts/lib/device.sh` 读它：

```bash
HERE=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
. "$HERE/../lib/device.sh" || exit 1      # 默认设备 lmi，用 SM_DEV=<name> 切换
DEV=$SSH_TARGET
```

`scripts/lib/device.sh <name>` 直接执行会打印解析结果，用来检查档案有没有漏键。
临时 A/B 不必改档案：`SM_NETDEV=mhi_hwip1 ./m300-up.sh x`。

**已迁移**：`m300-up.sh`、`run_reset.sh`、`flash-modem-kernel.sh`、`daemon/lmi-modemd`、
`m300-hold.py`。其余脚本仍写死 `192.168.7.2` / `/home/jin/lmi`，移植前要先改。

注意 source 时不要传位置参数——bash 会把调用者的 `$@` 透传进来，
脚本自己的第一个参数（比如 `m300-up.sh` 的 tag）会被当成设备名。选设备用 `SM_DEV`。

## 约定

* 默认在**主机**上跑，通过 `ssh $SSH_TARGET` 操作设备（设备侧脚本会注明）。
* 未迁移的脚本仍硬编码本机路径 `/home/jin/lmi`、设备地址 `192.168.7.2`、分区号。
  这些是实际跑过的版本，保持原样以便对照日志。
* 日志写到 `$LOG_DIR`，命名 `lmi-<kind>-<tag>-<YYYYMMDD>.log`。
* 新的专题实验按 `m<编号>-<主题>.py` 命名，并在 `MODEM_BRINGUP.md` 里开一节。

## modem/ — 模组启动与存活（主流程）

| 文件 | 作用 |
|---|---|
| `run_reset.sh` | **核心**：不重启主机，原地复位模组并跑完整 94 MB 喂镜像链，直到 MISSION MODE |
| `run_fast.sh` | 单次快速 Sahara 实验（日志写在设备上，避免 SSH 往返拖慢每包） |
| `run_badtree.sh` | 单次实验：BAD_TRE completion + 快速会话轮换 + mode3 follow |
| `run_sahara.sh` | 早期版本的 Sahara 实验（带 loader 参数） |
| `until-mission.sh` | 反复跑 `run_reset.sh` 直到 MISSION MODE |
| `efs-respond.py` | **必须先起**：应答模组的 EFS hello，不起的话模组 1 秒后 SYS ERROR（M354） |
| `m300-up.sh` | 照 Android 的数据呼叫顺序把模组拉起来 |
| `sms-attempt.sh` | 多轮重试：`wait_ssh` → `run_reset.sh` → `at_sms.py` |
| `ipa-try.sh` | 加载 IPA 模块 + 每秒 fsync 的 dmesg 快照（防崩溃丢日志） |
| `wdt-guard.py` | 武装 APSS 硬件看门狗当崩溃兜底（**注意**：模组正常工作时应该 disarm） |
| `lmi-screen.sh` | 把实验进度镜像到手机屏幕（`/dev/tty0`），批次实验必备 |
| `lmi-kmsg-snap.sh` | 设备端持续把 kmsg 尾部同步到 ext4 |
| `tidy-logs.sh` | 把 `logs/lmi-*-<tag>.log` 归组到 `logs/runs/<tag>/`，幂等 |
| `survival.sh` / `modem-soak.sh` | 无刺激下能活多久 / 保 mission N 分钟并全程轮询 AT |
| `auto-round.sh` / `run_batch.sh` | 批量轮次驱动与汇总 |
| `online-try.sh` / `online-retry.sh` | 等模组上线 / 重试 |
| `power-chain.sh` | 走模组自己的 PMIC 断电重启，再跑链 |
| `reenum-test.sh` | 不复位模组、只重新枚举 PCI function |
| `mhi_timeout_pin.sh` | 把 MHI mission 超时抬到模组真正需要的时间以上 |

## at/ — AT 命令与短信

| 文件 | 作用 |
|---|---|
| `at_sms.py` | **主用**：`CFUN=1` → `CMGF=1` → `CMGS`，等 `+CMGS:` |
| `text-sms.py` | 文本模式发送探针，每步打原始字节（定位 CSCS/CSMP 问题用） |
| `cmgs-probe.py` | PDU 模式提交探针（用来证明这条路径会挂死，见 STATUS §2.2） |
| `at-listen.py` | 写一条命令后长时间监听，判断解析器是否还活着 |
| `at_one.py` | 发一条 AT 命令并打印全部应答 |
| `at_poll.py` | `CFUN=1` 后按秒采样协议栈状态 |
| `at_seq.py` / `at_seq_live.py` | 顺序执行一串 AT 查询（live 版在活的模组上跑） |
| `at_survive.py` | 测量 `CFUN=1` 后 AMSS 还能活多久 |
| `dun-dial.py` | 打 `ATD*99***1#` 看是否进数据模式 |
| `gw-attach.sh` | 轮询到 PS 附着，打印 PDN 参数（`CGCONTRDP`） |

> 日常用 AT 口不再直接开设备：`lmi-atd`（独立仓库）独占 `/dev/wwan0at0`，
> 用 `lmi-at 'AT+CSQ'` 或 `/dev/lmi-at` 串口前端访问，见 STATUS §3.5.3。
> 上面这些脚本是当时的裸口探针，跑之前要先停 `lmi-atd`。

## qmi/ — QMI / QRTR

| 文件 | 作用 |
|---|---|
| `qmi_raw.py` | **主用**：最小 QMI-over-QRTR 客户端（枚举 + 发任意消息） |
| `qmi_scan.py` | 扫某个服务的 message-id 空间 |
| `qmi2.py` / `qmi-probe.py` | 最小 QMI 客户端 / 发一条真实请求并打印应答 |
| `qmi-qrtr.py` | QMI over QRTR 的设备侧版本 |
| `qmi-qmux.py` | 在 MHI QMI pipe 上撑起 QMUX 主机侧 |
| `qmi-keeper.py` | 给模组公告的每个服务注册 client 并保持 |
| `qmi-session.sh` | 顺序跑一串 QMI 查询，一旦无应答立即停 |
| `qrtr-probe.py` / `qrtr-scan.py` | 问名字服务 / 枚举模组公告的服务 |
| `qrtr-watch.py` | 记录 QRTR 名字服务事件 |
| `tftp-qrtr.py` (+ `.service`) | **关键**：TFTP-over-QRTR 把 `modem_pr/so/*.mbn` 喂给模组 |
| `pdmapper.py` / `servreg_test.py` | 最小 pd-mapper（servreg_loc）+ 测试客户端 |
| `pm-qrtr.py` | QMI Peripheral Manager（0x35）服务端 |
| `wds_ep_probe.py` | 找 WDS_Start_Network 需要的 endpoint info TLV |

## mhi/ — MHI / Sahara / PCIe 链路

| 文件 | 作用 |
|---|---|
| `lmi-sahara-server.py` | 主机侧 Sahara 服务器（诊断用，只读镜像源） |
| `lmi-sahara-cmdprobe.py` | Sahara 命令模式探测 |
| `sahara-mode-probe.py` | 逐包驱动 SBL 的 Sahara |
| `mhi_diag.sh` | 模组已在 mission 时的 MHI 通道诊断 |
| `mhi-snap.sh` / `mhi-cap.sh` / `mhi-watch.sh` | MHI 快照 / 周期采样 / 监视 |
| `pcie_watch.sh` | PCIe 链路遥测 |
| `probe_mission_mode.sh` / `probe_modem_state.sh` | mission 后对话 / 转储主机可见状态 |
| `mission-watch.sh` | 进 mission 后静置观察 |
| `bar0-poll.py` | 从用户态采样 MHI BAR0 |
| `aer-off.sh` | 关掉端点与 root port 的 PCIe AER 上报（模组 assert 时别把主机带走） |

## f3/ — F3 / DIAG 崩溃分析

| 文件 | 作用 |
|---|---|
| `f3-run.sh` | **主用**：进 mission + 打开 AMSS F3 + 抓取 |
| `f3-arm.sh` | 进 mission 的瞬间就打开 F3（抢在别的东西之前） |
| `f3cap.py` | 从 mhi_raw 的 debugfs ring 抓原始 DIAG 流 |
| `f3-qsr4.py` | QSR4（0x99）半边的结构化解码器 |
| `f3-decode.py` / `f3-timeline.py` | 解码 / 按 opcode 出时间线 |
| `f3-dict.py` | 从 `qdsp6sw.mbn` 重建 QSR4 字典 |
| `kmsg-timeline.py` | 把 kmsg 抓取和 `f3cap` 的 `.idx` 时间线对齐 |
| `diag-frame.py` | 构造 DIAG/QCDM 帧 |
| `batch-stats.py` | 汇总一批 Sahara 实验每轮停在哪 |

## build/ — 内核与镜像构建

| 文件 | 作用 |
|---|---|
| `repack-mbkp-boot.py` | 把 MBKP 容器内核重新封装成可刷 boot.img（**裸 Image 不能直接用它**） |
| `flash-modem-kernel.sh` | 把 `out/m1` 的 Image 打成 MBKP boot 并刷进 lmi |
| `build-installer-boot.sh` | 构建 installer/rescue boot 镜像 |
| `build-image.sh` | ArmadaOS+lmi rootfs 镜像三段式构建（第一阶段） |
| `lmi-deploy-linux-boot.sh` | 把新 boot 镜像同步到所有位置 |
| `pil-squasher.c` | 把多个 mbn 合成单个固件 |

## system/ — 设备运维与刷机

| 文件 | 作用 |
|---|---|
| `78-mm-mhi.rules` | udev 规则（MHI 设备节点） |
| `lmi-serial-getty.service` | 串口 getty 单元 |
| `lmi-fstab-automount.sh` | 让 modem 分区惰性挂载，避免块设备卡死拖住开机 |
| `lmi-test-mode.sh` | 测试模式：屏蔽与 modem 无关的开机服务，缩短每轮等待 |
| `flash-boot.sh` | 刷 boot 分区并重启 |
| `flash-to-android.sh` / `flash-to-linux.sh` | TWRP 里切换系统 |
| `serial-cli.py` | 极简串口 CLI（termios，不依赖 pyserial） |
| `lmi-wifi-fix.sh` | WiFi profile 里过期 MAC 的修复 |
