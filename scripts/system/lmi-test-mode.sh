#!/bin/bash
# lmi 测试模式：屏蔽与 modem 调试无关的开机服务，缩短每次测试启动的等待时间。
#
# 用法（在设备上执行）：
#   lmi-test-mode.sh on     屏蔽测试无关服务并立即 stop
#   lmi-test-mode.sh off    恢复（按 on 时记录的状态还原）
#   lmi-test-mode.sh status 只显示当前状态
#
# 优先 systemctl mask（/etc/systemd/system 里指向 /dev/null 的符号链接）；
# 若该单元在 /etc/systemd/system 已有实体文件（mask 会报 File exists），
# 退化为 disable + stop。on 时把原始 is-enabled 状态记到 STATE_FILE，off 照它还原。
set -u

STATE_DIR=/var/lib/lmi-test-mode
STATE_FILE=$STATE_DIR/original-state

# 纯娱乐/桌面栈：与 modem 调试完全无关，且 armada-guestos / gustos mount /
# plugin_loader / steamos-manager 在 lmi 上本来就是 failed。
UNITS_DESKTOP=(
    armada-guestos.service
    usr-share-guestos-android.mount
    plugin_loader.service
    steamos-manager.service
    armada-decky-sync.service
    armada-flatpak-setup.service
    armada-steamapps.service
    armada-controller-type.service
    armada-input-calibration.service
    armada-rgb.service
    armada-rgb-brightness-watch.service
)

# 外设/音频/传感器：modem 测试期间不需要，其中 audio-repair、sensor-gate、
# bluetooth-power 在 blame 里各占 8~20 s（后两者还是直接失败）。
UNITS_PERIPHERAL=(
    bluetooth.service
    lmi-bluetooth-power.service
    lmi-audio-repair.service
    lmi-sensor-gate.service
    iio-sensor-proxy.service
    cups.service
    cups-browsed.service
    avahi-daemon.service
    avahi-daemon.socket
)

# 自愈类：wifi-reconnect 30 s、wifi-recover 12 s，两者在 lmi 上都是 failed；
# 真正把 wifi 拉起来的是 NetworkManager，屏蔽这两个不影响 ssh。
# 注意 lmi-wifi-mac 保留 —— 它固定 wlan MAC，屏蔽后 DHCP 会换 IP，ssh 反而更难找。
UNITS_SELFHEAL=(
    lmi-wifi-reconnect.service
    lmi-wifi-recover.service
)

# 启动过程中直接失败的杂项。
UNITS_BROKEN=(
    armada-splash-early.service
    abrt-journal-core.service
    abrt-oops.service
    abrt-xorg.service
    abrtd.service
    smartd.service
)

ALL_UNITS=(
    "${UNITS_DESKTOP[@]}"
    "${UNITS_PERIPHERAL[@]}"
    "${UNITS_SELFHEAL[@]}"
    "${UNITS_BROKEN[@]}"
)

need_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "需要 root：ssh root@<lmi> 后重跑" >&2
        exit 1
    fi
}

unit_exists() {
    systemctl list-unit-files --no-legend --no-pager 2>/dev/null |
        awk '{print $1}' | grep -qx "$1"
}

do_on() {
    local u state
    mkdir -p "$STATE_DIR"
    : >"$STATE_FILE"

    for u in "${ALL_UNITS[@]}"; do
        unit_exists "$u" || continue
        state=$(systemctl is-enabled "$u" 2>/dev/null || true)
        printf '%s %s\n' "$u" "${state:-unknown}" >>"$STATE_FILE"

        systemctl stop "$u" >/dev/null 2>&1

        if systemctl mask "$u" >/dev/null 2>&1; then
            echo "masked    $u"
        elif systemctl disable "$u" >/dev/null 2>&1; then
            echo "disabled  $u (在 /etc 有实体文件，mask 不可用)"
        else
            echo "SKIPPED   $u (mask/disable 都失败)"
        fi
    done
    systemctl daemon-reload
    echo
    echo "已进入测试模式，原始状态记录在 $STATE_FILE。恢复：$0 off"
}

do_off() {
    local u state
    if [ -r "$STATE_FILE" ]; then
        while read -r u state; do
            systemctl unmask "$u" >/dev/null 2>&1 || true
            case "$state" in
                enabled) systemctl enable "$u" >/dev/null 2>&1 || true ;;
                disabled) systemctl disable "$u" >/dev/null 2>&1 || true ;;
                *) : ;;
            esac
        done <"$STATE_FILE"
        rm -f "$STATE_FILE"
    else
        for u in "${ALL_UNITS[@]}"; do
            systemctl unmask "$u" >/dev/null 2>&1 || true
        done
        echo "没有 $STATE_FILE，只做了 unmask，未还原 enable/disable 状态。"
    fi
    systemctl daemon-reload
    echo "已恢复默认开机服务（下次启动生效）。"
}

do_status() {
    local u state
    printf '%-40s %s\n' UNIT STATE
    for u in "${ALL_UNITS[@]}"; do
        unit_exists "$u" || continue
        state=$(systemctl is-enabled "$u" 2>/dev/null || true)
        printf '%-40s %s\n' "$u" "${state:-unknown}"
    done
}

need_root
case "${1:-status}" in
    on) do_on ;;
    off) do_off ;;
    status) do_status ;;
    *) echo "用法: $0 {on|off|status}" >&2; exit 2 ;;
esac
