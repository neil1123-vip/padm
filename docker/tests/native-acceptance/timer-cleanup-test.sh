#!/usr/bin/env bash
set -euo pipefail

# shellcheck source-path=SCRIPTDIR
# shellcheck source=timer.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/timer.sh"
test_root=$(mktemp -d "$PWD/.timer-cleanup-test.XXXXXX")
trap 'rm -rf -- "$test_root"' EXIT
state="$test_root/state"
units="$test_root/units"
stamps="$test_root/stamps"
mkdir -p "$state" "$units/timers.target.wants" "$stamps"

systemctl() {
    case "$1" in
    show)
        if [[ "$3" == FragmentPath && -f "$units/$5" ]]; then printf '%s\n' "$units/$5"; fi
        ;;
    stop)
        printf 'stop %s\n' "$2" >>"$test_root/calls"
        [[ ! -e "$test_root/refuse-$2" ]]
        ;;
    daemon-reload) printf 'reload\n' >>"$test_root/calls" ;;
    *) fail "意外的 systemctl 测试调用 $1" ;;
    esac
}

seed_cleanup() {
    select_probe "$1"
    mkdir -m 0700 -- "$run"
    for type in service timer; do
        printf '# 本轮测试 %s %s\n' "$name" "$type" >"$run/$name.$type"
        cp -- "$run/$name.$type" "$units/$name.$type"
    done
    ln -s "$units/$name.timer" "$want"
    touch -- "$stamp"
}

seed_cleanup natural
natural_stamp=$stamp
natural_unit="$units/$name.timer"
seed_cleanup missed
pending="$units/.$name.timer.pending"
printf '其他任务的暂存文件\n' >"$pending"
if (cleanup_all) 2>"$test_root/first.err"; then fail '归属不明的暂存文件导致误报通过'; fi
grep -qF '保留归属不明的暂存单元' "$test_root/first.err"
grep -qxF '其他任务的暂存文件' "$pending"
[[ ! -e "$natural_stamp" && ! -e "$natural_unit" && -e "$stamp" && -e "$units/$name.timer" ]]
grep -qxF reload "$test_root/calls"

# 完整的本轮暂存文件可能来自原子发布前中断，停止失败后应能重试。
cp -- "$run/$name.timer" "$pending"
touch "$test_root/refuse-$name.timer"
if (cleanup_all) 2>"$test_root/retry.err"; then fail '停止失败导致误报通过'; fi
grep -qF "无法停止 $name.timer" "$test_root/retry.err"
[[ -f "$pending" && -e "$stamp" && -L "$want" ]]
rm -- "$test_root/refuse-$name.timer"
cleanup_all
cleanup_all
[[ ! -e "$pending" && ! -e "$stamp" && ! -L "$want" &&
    ! -e "$units/$name.timer" && ! -e "$units/$name.service" ]]
printf 'timer-cleanup-test-ok\n'
