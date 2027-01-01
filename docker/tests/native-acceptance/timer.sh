#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
unset DBUS_SYSTEM_BUS_ADDRESS SYSTEMD_BUS_ADDRESS SYSTEMD_UNIT_PATH

fail() { printf 'timer: %s\n' "$*" >&2; exit 1; }
exists() { [[ -e "$1" || -L "$1" ]]; }
boot_id() { cat /proc/sys/kernel/random/boot_id; }

select_probe() {
    probe=$1
    name="padm-native-acceptance-renewal-$probe"
    run="$state/$probe"
    want="$units/timers.target.wants/$name.timer"
    stamp="$stamps/stamp-$name.timer"
}
unit_property() { systemctl show -p "$1" --value "$2"; }

assert_free() {
    local suffix unit
    ! exists "$want" && ! exists "$stamp" || fail "已有启用链接或时间戳 $name"
    for suffix in service timer; do
        unit="$name.$suffix"
        ! exists "$units/$unit" && ! exists "$units/$unit.d" && ! exists "$units/.$unit.pending" &&
            [[ "$(unit_property LoadState "$unit")" == not-found &&
                -z "$(unit_property DropInPaths "$unit")" ]] || fail "存在同名调度或覆盖项 $unit"
    done
}

owns_unit() {
    local path=$1 template=$2
    [[ -f "$path" && ! -L "$path" && -O "$path" && -f "$template" && ! -L "$template" && -O "$template" ]] &&
        cmp -s -- "$path" "$template"
}

assert_loaded() {
    local suffix unit
    for suffix in service timer; do
        unit="$name.$suffix"
        owns_unit "$units/$unit" "$run/$unit" &&
            [[ "$(unit_property FragmentPath "$unit")" == "$units/$unit" &&
                "$(unit_property NeedDaemonReload "$unit")" == no &&
                -z "$(unit_property DropInPaths "$unit")" ]] || fail "systemd 加载的单元发生变化 $unit"
    done
    [[ "$(readlink "$want")" == "$units/$name.timer" ]] &&
        systemctl is-enabled --quiet "$name.timer" || fail "本轮定时器没有启用 $name"
}

stamp_epoch() {
    [[ -d "$stamps" && ! -L "$stamps" && -O "$stamps" && -f "$stamp" && ! -L "$stamp" && -O "$stamp" ]] ||
        fail "缺少本轮 systemd 持久时间戳 $name"
    stat -c %Y -- "$stamp"
}

create_units() {
    local timer_calendar=$1 timer_options=$2 suffix unit pending
    cat >"$run/$name.service" <<EOF
# padm-native-acceptance $run
[Unit]
Description=Record padm reboot test renewal trigger ($probe)
After=docker.service
RequiresMountsFor=$run
[Service]
Type=oneshot
TimeoutStartSec=1800
ExecStart=/bin/bash $run/record.sh
EOF
    cat >"$run/$name.timer" <<EOF
# padm-native-acceptance $run
[Unit]
Description=Schedule padm reboot test renewal trigger ($probe)
RequiresMountsFor=$run $stamps
[Timer]
$timer_calendar
$timer_options
Persistent=true
Unit=$name.service
[Install]
WantedBy=timers.target
EOF
    cat >"$run/record.sh" <<'SH'
set -eu
[[ "$EUID" == 0 && "${INVOCATION_ID:-}" =~ ^[0-9a-f]{32}$ ]]
umask 077
printf '%s %s %s %s\n' "$(cat /proc/sys/kernel/random/boot_id)" "$(date +%s)" "$INVOCATION_ID" \
    "$(awk '$1 == "btime" {print $2}' /proc/stat)" >>"${0%/*}/calls"
SH
    : >"$run/calls"
    # 先留下归属文件，再原子发布 unit，处理安装过程中被终止的情况。
    for suffix in service timer; do
        unit="$name.$suffix"
        pending="$units/.$unit.pending"
        (set -o noclobber; cat -- "$run/$unit" >"$pending")
        chmod 0644 -- "$pending"
        ln -T -- "$pending" "$units/$unit"
        rm -- "$pending"
    done
    systemctl daemon-reload
    systemctl enable --now "$name.timer"
    assert_loaded
}

read_call() {
    local boot=$1 minimum=$2
    awk -v boot="$boot" -v minimum="$minimum" '
        NF == 4 && (boot == "" || $1 == boot) && $2 ~ /^[0-9]+$/ && $2 >= minimum && $4 ~ /^[0-9]+$/ &&
        length($3) == 32 && $3 !~ /[^0-9a-f]/ { epoch=$2; invocation=$3; started=$4; hits++ }
        END { if (!hits || (boot != "" && hits != 1)) exit 1; print epoch, invocation, started }
    ' "$run/calls"
}

wait_call() {
    local _
    for _ in {1..15}; do
        if read_call "$@"; then return 0; fi
        sleep 1
    done
    fail "未收到预期的 systemd 调用 $name"
}

start_probe() {
    ! exists "$run" || fail "本轮 $probe 验收已有状态"
    assert_free
    mkdir -m 0700 -- "$run"
    boot_id >"$run/boot"
}

check_run() {
    [[ -d "$run" && ! -L "$run" && "$(stat -c '%u:%a' "$run")" == 0:700 ]] ||
        fail "验收状态目录不属于本轮 $probe"
}

cleanup_probe() {
    local suffix unit pending fragment dropins
    if ! exists "$run"; then return 0; fi
    check_run
    for suffix in service timer; do
        unit="$name.$suffix"
        pending="$units/.$unit.pending"
        if exists "$units/$unit"; then
            fragment=$(unit_property FragmentPath "$unit") && dropins=$(unit_property DropInPaths "$unit") ||
                fail "无法检查调度的加载状态 $unit"
            owns_unit "$units/$unit" "$run/$unit" && [[ -z "$dropins" &&
                ( -z "$fragment" || "$fragment" == "$units/$unit" ) ]] ||
                fail "保留归属不明的调度 $unit"
        fi
        if exists "$pending"; then
            owns_unit "$pending" "$run/$unit" ||
                fail "保留归属不明的暂存单元 $pending"
        fi
    done
    if exists "$want"; then
        [[ "$(readlink "$want")" == "$units/$name.timer" ]] || fail "保留归属不明的启用链接 $want"
    fi
    if exists "$stamp"; then
        [[ -f "$run/$name.timer" ]] || fail "保留归属不明的时间戳 $stamp"
        stamp_epoch >/dev/null || fail "无法校验本轮时间戳 $stamp"
    fi

    if exists "$units/$name.timer"; then systemctl stop "$name.timer" || fail "无法停止 $name.timer"; fi
    if exists "$units/$name.service"; then systemctl stop "$name.service" || fail "无法停止 $name.service"; fi
    rm -f -- "$want" "$units/$name.timer" "$units/$name.service" \
        "$units/.$name.timer.pending" "$units/.$name.service.pending" "$stamp" ||
        fail "无法删除本轮调度 $name"
}

cleanup_all() {
    local target failed=0
    for target in missed natural; do
        (select_probe "$target"; cleanup_probe) || failed=1
    done
    systemctl daemon-reload || failed=1
    (( failed == 0 )) || fail '调度清理未完成，可在排除上述问题后重试'
}

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then return 0; fi

[[ "$#" == 1 ]] || fail '用法为 timer.sh install|natural|arm|after|cleanup'
mode=$1
case "$mode" in install|natural|arm|after|cleanup) ;; *) fail "未知入口 $mode" ;; esac
work=/var/lib/padm-native-acceptance/work
[[ "$EUID" == 0 && "$(uname -s)" == Linux && "$(cat /proc/1/comm)" == systemd &&
    ! -f /.dockerenv && "$(pwd -P)" == "$work" && "$(stat -c '%u:%a' "$work")" == 0:700 ]] ||
    fail "需要原生 Linux、宿主 systemd、root 和私有工作目录 $work"
systemctl show-environment >/dev/null || fail '无法连接宿主 systemd'

source_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
unset PADM_DOCKER_SCHEDULE_LOADED
# shellcheck source=/dev/null
source "$source_root/lib/schedule.sh"
calendar=$PADM_DOCKER_RENEWAL_CALENDAR
state="$work/timer"
units=/etc/systemd/system
stamps=/var/lib/systemd/timers

if ! exists "$state"; then
    case "$mode" in
    cleanup) printf 'timer-cleanup-ok\n'; exit 0 ;;
    natural|after) fail '缺少本轮调度状态' ;;
    *) mkdir -m 0700 -- "$state" ;;
    esac
fi
[[ -d "$state" && ! -L "$state" && "$(stat -c '%u:%a' "$state")" == 0:700 ]] ||
    fail '调度状态目录不属于本轮'
exec 9<"$state"
flock -n 9 || fail '另一个调度验收正在运行'

case "$mode" in
install)
    select_probe natural
    start_probe
    date +%s >"$run/installed"
    create_units "OnCalendar=$calendar" 'RandomizedDelaySec=300'
    systemctl is-active --quiet "$name.timer" || fail '六小时定时器没有运行'
    printf 'timer-install-ok calendar=%s next=%s boot=%s\n' \
        "$calendar" "$(unit_property NextElapseUSecRealtime "$name.timer")" "$(<"$run/boot")"
    ;;
natural)
    select_probe natural
    check_run
    assert_loaded
    installed=$(<"$run/installed")
    read -r fired invocation boot_started < <(read_call '' "$installed") || fail '未观察到本轮自然触发'
    logged_stamp=$(stamp_epoch)
    (( logged_stamp <= fired && fired - logged_stamp <= 15 )) || fail '调用与定时器触发时间戳不符'
    # systemd 默认合并精度为一分钟，另留一分钟给宿主调度。
    earliest=$((logged_stamp - 420))
    window=$(systemd-analyze calendar --base-time="@$earliest" "$calendar" |
        sed -nE 's/^[[:space:]]*Next elapse: [[:alpha:]]+ ([0-9-]+ [0-9:]+).*/\1/p')
    [[ -n "$window" ]] || fail '无法解析六小时日历窗口'
    expected=$(date -d "$window" +%s)
    (( installed < expected && boot_started < expected && expected <= logged_stamp )) ||
        fail '调用未发生在本轮在线期间的六小时日历窗口内'
    printf 'timer-natural-ok window=%s trigger=%s invocation=%s\n' "$window" "$logged_stamp" "$invocation"
    ;;
arm)
    select_probe missed
    start_probe
    start=$(date +%s)
    first=$((start + 12))
    missed=$((start + 30))
    first_calendar=$(date -u -d "@$first" '+%Y-%m-%d %H:%M:%S UTC')
    missed_calendar=$(date -u -d "@$missed" '+%Y-%m-%d %H:%M:%S UTC')
    # 绝对日历只含两个窗口，重启后的调用只能补偿第二个窗口。
    create_units "$(printf 'OnCalendar=%s\nOnCalendar=%s' "$first_calendar" "$missed_calendar")" \
        $'RandomizedDelaySec=0\nAccuracySec=1s'
    wait_call "$(<"$run/boot")" "$first"
    systemctl stop "$name.timer"
    [[ "$(unit_property ActiveState "$name.timer")" == inactive ]] || fail '探针定时器未停用'
    first_stamp=$(stamp_epoch)
    (( first_stamp >= first && first_stamp < missed )) || fail '持久时间戳不在首个窗口内'
    while (( $(date +%s) <= missed )); do sleep 1; done
    [[ "$(stamp_epoch)" == "$first_stamp" && "$(wc -l <"$run/calls")" == 1 ]] || fail '第二个窗口实际已触发'
    printf '%s %s\n' "$missed" "$first_stamp" >"$run/armed"
    printf 'timer-arm-ok boot=%s missed=%s stamp=%s\n' "$(<"$run/boot")" "$missed" "$first_stamp"
    ;;
after)
    select_probe missed
    check_run
    read -r missed first_stamp <"$run/armed" || fail '重启前未确实错过窗口'
    before=$(<"$run/boot")
    after=$(boot_id)
    [[ "$before" != "$after" && "$missed" =~ ^[0-9]+$ && "$first_stamp" =~ ^[0-9]+$ ]] ||
        fail '尚未完成整机重启或准备记录无效'
    assert_loaded
    read -r fired invocation _ < <(wait_call "$after" "$missed") || fail 'systemd 未在重启后补跑'
    logged_stamp=$(stamp_epoch)
    (( logged_stamp > first_stamp && logged_stamp > missed && logged_stamp <= fired && fired - logged_stamp <= 15 )) &&
        [[ "$(wc -l <"$run/calls")" == 2 ]] || fail '补跑时间戳或次数不符'
    printf 'timer-after-ok boot=%s missed=%s trigger=%s invocation=%s\n' "$after" "$missed" "$logged_stamp" "$invocation"
    ;;
cleanup)
    cleanup_all
    printf 'timer-cleanup-ok\n'
    ;;
esac
