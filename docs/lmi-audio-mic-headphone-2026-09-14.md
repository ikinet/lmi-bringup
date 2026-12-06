# lmi 音频：麦克风 + 耳机孔 UCM 启用（2026-09-14）

> 状态：✅ 已完成并实机验证（UCM + WirePlumber 两层；静默测试通过，无播放测试）
> 前置：7.3.0-rc2 内核（v5 镜像）已启动、ADSP running、7.3 树编译的 DTB。

## 结果
- PipeWire 设备（HiFi profile）：
  - 输出：`Speaker`（扬声器）、`Headphones`（3.5mm 耳机；播放优先级 300；jack 自动检测；JackHWMute=Speaker）
  - 输入：`Mic` =「Internal Microphones (bottom AMIC1 + top AMIC5)」立体声
- 自动切换：插入耳机 → jack=on → 默认输出自动切到 Headphones，Speaker 标记 unavailable（可用性组联动）；拔出 → 回 Speaker。
- jack 状态：`/sys/kernel/debug/asoc/Xiaomi lmi/dapm/Headphone Jack` + `amixer -c0 cget iface=CARD,name="Headphone Jack"`。

## 关键坑（必须记住）
WirePlumber/ACP 启动时会对每个设备映射做「探针」：**仅启用 Verb 级 cset 后，逐个打开各设备 PCM**（`_ucm0001.hw:lmi,X`）。
任何一个 PCM 打不开 → **整个 HiFi profile 直接判定不支持、全部设备消失（只剩 auto_null）**。
- 本案症状：`_ucm0001.hw:lmi,1`（耳机 MM2）打开 EINVAL → profile 被丢。
- 原因：FE→BE 路由（`RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia2` 等）此前只在设备级 cset 里 → 探针时 MM2 无后端 DAI，打不开。
- 结论：**三条 FE→BE 路由必须放在 SectionVerb 的 EnableSequence**：
  - `PRI_MI2S_RX Audio Mixer MultiMedia1`（扬声器，MM1/hw:0,0）
  - `RX_CODEC_DMA_RX_0 Audio Mixer MultiMedia2`（耳机，MM2/hw:0,1）
  - `MultiMedia3 Mixer TX_CODEC_DMA_TX_3`（麦克风，MM3/hw:0,2）
  设备级 Enable/Disable 只放 codec 侧控件（HPH/ADC/DEC 等）。

## 文件（手机）
- `/usr/share/alsa/ucm2/Qualcomm/sm8250/lmi-HiFi.conf`（sha256 `7574bb86e2e797451fbe5e8855d42c6e22e26111dd5ba52726f457740884319e`；备份 `.bak-20260914` 为旧版）
- `/etc/wireplumber/wireplumber.conf.d/51-lmi-audio.conf`（sha256 `93dbf1c087032ff6b71d7339cf3c7371d374fc385cdc77f194f1852130beb795`；备份同）
- 生效：`sudo -u armada env XDG_RUNTIME_DIR=/run/user/1000 systemctl --user restart pipewire pipewire-pulse wireplumber`

## 路由明细
耳机（WCD9380 HPHL/HPHR → hw:0,1 / MM2）EnableSequence：
- `RX_HPH PWR Mode`=LOHIFI
- `RX_MACRO RX0 MUX`=AIF1_PB；`RX_MACRO RX1 MUX`=AIF1_PB
- `RX INT0_1 MIX1 INP0`=RX0；`RX INT1_1 MIX1 INP0`=RX1
- `RX INT0 DEM MUX`=CLSH_DSM_OUT；`RX INT1 DEM MUX`=CLSH_DSM_OUT
- `HPHL_RDAC Switch`=1；`HPHR_RDAC Switch`=1；`HPHL Switch`=1；`HPHR Switch`=1
- `CLSH Switch`=1；`LO Switch`=1；`RX HPH Mode`=CLS_H_LOHIFI

麦克风（AMIC1 + AMIC5 立体声 → hw:0,2 / MM3）EnableSequence：
- `ADC1 Volume`=20；`ADC4 Volume`=20；`ADC4 MUX`=INP5
- `TX DEC0 MUX`=SWR_MIC；`TX DEC1 MUX`=SWR_MIC；`TX SMIC MUX0`=ADC0；`TX SMIC MUX1`=ADC3
- `ADC1 Switch`=1；`ADC1_MIXER Switch`=1；`ADC4 Switch`=1；`ADC4_MIXER Switch`=1
- `TX_AIF1_CAP Mixer DEC0`=1；`TX_AIF1_CAP Mixer DEC1`=1

## 验证记录（静默，无播放测试）
- 麦克风：PCM 直录 6s 双声道 tail_after_1s 非零（L peak=491 rms=96 / R peak=399 rms=96）；PipeWire 经 `parecord` 8s 复测非零（L peak=368 rms=87 / R peak=329 rms=72）。
- 耳机：零数据流（全 0）播放 → DAPM 全链路 On（HPHL_OUT/HPHR_OUT、HPHL/HPHR PGA、HPHL_RDAC/HPHR_RDAC、RDAC1/2、CLS_H_PORT）；无内核报错。aaplay rc=0。
- `pactl`：2 sinks + 1 source 全部出现；jack=on 时默认 sink 自动 = Headphones。

## 未完成 / TODO
- 3.5mm 耳麦麦克风（headset mic）未验证：需要耳麦硬件；上游参考序列 `codecs/wcd938x/HeadphoneMicEnableSeq.conf`（ADC2 路径）。
- 耳机默认音量/听感未调优（软件音量可用；如需硬件音量元素可加 HPHL/HPHR Volume 暴露）。

## 复现步骤（从干净 rootfs）
1. 内核：v5 镜像（7.3.0-rc2）正常启动、ADSP running。
2. 放置上述两个配置文件（kit: `phone-files/ucm/`、`phone-files/wireplumber/`）。
3. 重启 pipewire/wireplumber（armada 用户）。
4. `wpctl status` / `pactl list sinks short` / `pactl list sources short` 核对。
