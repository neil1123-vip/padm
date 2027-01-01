#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

fail() { printf 'reboot-tun: %s\n' "$*" >&2; exit 1; }
stage=${1:-}
[[ "$#" == 1 && ( "${stage}" == before || "${stage}" == after ||
    ( "${stage}" == daemon && -f /.dockerenv ) ) ]] || fail '用法 bash tun.sh before|after'
project=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)
work=$(pwd -P)
[[ "$(uname -s)" == Linux && "$(id -u)" == 0 &&
    "${work}" == /var/lib/padm-native-acceptance/work && -c /dev/net/tun ]] || fail '需要 Linux root、TUN 设备和专用工作目录'
[[ "${DOCKER_HOST:-}" == "unix://${work}/tun.sock" && -S "${work}/tun.sock" && ! -L "${work}/tun.sock" &&
    -n "${DOCKER_CONFIG:-}" ]] ||
    fail '缺少专用 Docker socket 或客户端配置'
unset DOCKER_CONTEXT
netns=$(readlink /proc/self/ns/net)
hostNetns=$(readlink /proc/1/ns/net)
[[ "${netns}" != "${hostNetns}" ]] || fail '禁止使用宿主网络命名空间'
boot=$(</proc/sys/kernel/random/boot_id)
run="${work}/tun"
if [[ "${stage}" != before ]]; then
    [[ -d "${run}" && ! -L "${run}" && -O "${run}" && -f "${run}/before.ok" ]] || fail '缺少完整的重启前现场'
    oldBoot=$(<"${run}/before.ok")
    if [[ "${stage}" == after ]]; then
        [[ "${boot}" != "${oldBoot}" ]] || fail '宿主 boot ID 未改变'
    else
        [[ "${boot}" == "${oldBoot}" && "${netns}" != "$(jq -er .netns "${run}/before-owner.json")" ]] ||
            fail 'daemon 回归要求同一 boot 内的新网络命名空间'
    fi
fi
jq -e 'map(.ifname) == ["lo"]' < <(ip -j link show) >/dev/null || fail '隔离网络已有其他接口'
[[ "$(docker info --format '{{.DockerRootDir}}')" == "${work}/data-tun" ]] || fail 'Docker 数据根不匹配'
docker compose version
curl --version | grep -Eq '^Features:.*[[:space:]]HTTP2([[:space:]]|$)' || fail '宿主 curl 不支持 HTTP/2'

image_ref() {
    local name=$1 ref id
    ref=$(jq -er --arg name "${name}" '.[$name].reference | select(test("@sha256:[a-f0-9]{64}$"))' "${work}/node-images.json") || return 1
    id=$(jq -er --arg name "${name}" '.[$name].image_id | select(test("^sha256:[a-f0-9]{64}$"))' "${work}/node-images.json") || return 1
    [[ "$(docker image inspect --format '{{.Id}}' "${ref}")" == "${id}" ]] || return 1
    printf '%s\n' "${ref}"
}
netImage=$(image_ref net) || fail '离线 net 镜像引用或 ID 不匹配'
singImage=$(image_ref sing-box) || fail '离线 sing-box 镜像引用或 ID 不匹配'
dockerNet=$(docker run --pull=never --rm --network host --entrypoint sh "${netImage}" -c 'readlink /proc/self/ns/net')
[[ "${dockerNet}" == "${netns}" ]] || fail 'Docker host 网络与隔离网络不一致'
[[ -z "$(docker network ls -q --filter type=custom)" ]] || fail '专用 daemon 已有自定义网络'

if [[ "${stage}" == before ]]; then
    [[ -z "$(docker ps -aq)" ]] || fail '专用 daemon 已有容器'
    mkdir -- "${run}"
    mkdir -- "${run}/tmp" "${run}/schedule-bin"
fi
[[ -d "${run}" && ! -L "${run}" && -O "${run}" ]] || fail '重启测试目录不安全'
exec > >(tee "${run}/${stage}.log") 2>&1
trap 'printf "reboot-tun: stage=%s line=%s rc=%s\n" "${stage}" "${LINENO}" "$?" >&2' ERR
export PADM_DOCKER_INSTALL_DIR="${run}/state" PADM_DOCKER_BIN_DIR="${run}/bin" PADM_DOCKER_SYSTEMD_DIR="${run}/systemd"
export PADM_NATIVE_INSTALL_DIR="${run}/native" PADM_DOCKER_HEALTH_TIMEOUT=30 PADM_DOCKER_SKIP_CHOWN=0
export TMPDIR="${run}/tmp" PYTHONDONTWRITEBYTECODE=1
export PADM_REBOOT_TUN_DIR="${run}"
root=${PADM_DOCKER_INSTALL_DIR}
state="${root}/data/net/transparent/tun.state"
cli="${PADM_DOCKER_BIN_DIR}/padm-docker"
configs=("${root}/"{config/spec.json,config/sing-box/config.json,compose.json,images.env,deployment.json})

# shellcheck source=/dev/null
source "${project}/install-docker.sh" help
dockerHostPreflight

snapshot() {
    python3 -B - "${project}" "$@" <<'PY'
import json
import pathlib
import runpy
import sys

tun = runpy.run_path(str(pathlib.Path(sys.argv[1]) / "docker/images/net/tun-resources.py"))
current = tun["snapshot"]()
print(json.dumps(current, sort_keys=True), flush=True)
if len(sys.argv) > 2:
    baseline = json.loads(pathlib.Path(sys.argv[2]).read_text())
    # 重启前后单独核对 boot ID。这里只比较新命名空间中的实际网络资源。
    baseline.update(netns=current["netns"], boot_id=current["boot_id"])
    tun["compare_clean"](baseline, current)
PY
}

inspect_core() {
    docker inspect "$1" | jq -e --arg root "${root}" --arg ref "${singImage}" '
        .[0] | select(.Config.Labels["com.docker.compose.project"] == "padm-docker" and
            .Config.Labels["com.docker.compose.service"] == "sing-box" and
            .Config.Labels["com.docker.compose.project.working_dir"] == $root and
            .Config.Labels["com.docker.compose.project.config_files"] == ($root + "/compose.json") and
            .Config.Image == $ref and .HostConfig.NetworkMode == "host" and .HostConfig.RestartPolicy.Name == "no") |
        {cid:.Id,image:.Image,state:.State,restart:.HostConfig.RestartPolicy.Name}'
}

record_active() {
    local cid=$1 evidence=$2 started
    inspect_core "${cid}" >"${run}/${evidence}-container.json"
    started=$(jq -er 'select(.state.Running and .state.Health.Status == "healthy") | .state.StartedAt' "${run}/${evidence}-container.json")
    jq -e --arg cid "${cid}" --arg started "${started}" --arg boot "${boot}" --arg ns "${netns}" '
        .phase == "active" and .cid == $cid and .started_at == $started and .boot_id == $boot and .netns == $ns
    ' "${state}" >/dev/null || fail 'TUN 归属与当前开机、容器或命名空间不匹配'
    cp -- "${state}" "${run}/${evidence}-owner.json"
    snapshot >"${run}/${evidence}-network.json"
}

ip link set lo up
if [[ "${stage}" == before ]]; then
    # shellcheck source=/dev/null
    source "${project}/docker/tests/tun-real.sh" fixture
    # 离线基础镜像可能早于新版策略掩码，使用随验收包一同校验的资源检查器。
    netImage=$(tunFixtureNetImage "${project}" "${run}" "${netImage}" current)
    docker run --pull=never --rm --network none "${singImage}" version >"${run}/sing-box-version.log"
    stableVersion=$(sed -n 's/^PADM_LOCK_SING_BOX_VERSION=v//p' "${project}/versions.lock")
    expectedVersion=$(jq -er --arg lock "${stableVersion}" '."sing-box".candidate_version // $lock' "${work}/node-images.json")
    grep -Fxq "sing-box version ${expectedVersion#v}" "${run}/sing-box-version.log" || fail '实际核心版本与目标不一致'
    dockerInitializeStateRoot
    dockerInstallBundle "${project}" "$(printf '%040d' 1)"
    dockerInstallCli
    tunFixtureSeed "${run}" "${singImage}" "${netImage}"
    snapshot >"${run}/baseline.json"
    dockerComposeRun up --no-deps sing-box
    oldCid=$(dockerTunContainer running)
    record_active "${oldCid}" before
    sha256sum -- "${configs[@]}" >"${run}/before-config.sha256"
    printf '%s\n' "${boot}" >"${run}/before.ok"
    printf 'reboot-tun-before-ok boot=%s cid=%s restart=no\n' "${boot}" "${oldCid}"
    exit 0
fi

[[ -x "${cli}" && ! -e "${run}/archived-owner.json" ]] || fail '缺少完整的重启前现场或已执行人工归档'
oldCid=$(jq -er --arg boot "${oldBoot}" 'select(.boot_id == $boot) | .cid | select(test("^[a-f0-9]{64}$"))' "${run}/before-owner.json")

check_stale() {
    local evidence=$1 ids
    ids=$(docker ps --no-trunc -aq)
    [[ "${ids}" == "${oldCid}" ]] || fail '专用 daemon 容器清单与重启前不匹配'
    inspect_core "${oldCid}" >"${run}/${evidence}-container.json"
    jq -e --slurpfile before "${run}/before-container.json" '
        .state.Running == false and .state.Status == "exited" and .cid == $before[0].cid and
        .image == $before[0].image and .state.StartedAt == $before[0].state.StartedAt
    ' "${run}/${evidence}-container.json" >/dev/null || fail '旧容器已自动启动或容器身份变化'
    [[ -f "${state}" && ! -L "${state}" && -O "${state}" && "$(realpath -e -- "${state}")" == "${state}" ]] &&
        cmp -s -- "${state}" "${run}/before-owner.json" || fail '旧归属证据已变化'
    sha256sum --check --status "${run}/before-config.sha256" || fail '部署配置已变化'
    snapshot "${run}/baseline.json" >"${run}/${evidence}-network.json"
}

# 只让产品 CLI 的调度操作写入测试目录，宿主 systemd 及 crontab 不参与。
cat >"${run}/schedule-bin/systemctl" <<'SH'
#!/bin/sh
exit 1
SH
cat >"${run}/schedule-bin/pgrep" <<'SH'
#!/bin/sh
[ "$#" -eq 2 ] && [ "$1" = -x ] && [ "$2" = cron ]
SH
cat >"${run}/schedule-bin/crontab" <<'SH'
#!/bin/sh
set -eu
file="$PADM_REBOOT_TUN_DIR/crontab"
[ "$#" -eq 1 ] || exit 2
case "$1" in
    -l) [ ! -f "$file" ] || cat -- "$file" ;;
    -) cat >"$file.new"; mv -f -- "$file.new" "$file" ;;
    *) exit 2 ;;
esac
SH
chmod 0700 "${run}/schedule-bin/"{systemctl,pgrep,crontab}
export PATH="${run}/schedule-bin:${PATH}"

check_stale after
status=0
bash "${cli}" up >"${run}/refused-up.log" 2>&1 || status=$?
cat -- "${run}/refused-up.log"
[[ "${status}" == "${PADM_DOCKER_RC_STATE}" ]] || fail "旧归属的 up 返回码意外为 ${status}"
if [[ "$(jq -er '.state.ExitCode' "${run}/after-container.json")" == 0 ]]; then
    grep -Fq 'TUN network namespace changed before cleanup' "${run}/refused-up.log" || fail '未看到旧网络归属拒绝'
    reason=namespace
else
    grep -Fq 'TUN 容器状态或归属漂移，未执行操作' "${run}/refused-up.log" || fail '未看到非正常退出的归属拒绝'
    reason=exit-status
fi
check_stale after-refusal
printf '%s\n' "${reason}" >"${run}/refusal"
printf 'reboot-tun-refused-ok reason=%s old_boot=%s new_boot=%s cid=%s\n' "${reason}" "${oldBoot}" "${boot}" "${oldCid}"

# 已核验隔离旧实例、证据及空闲网络。人工归档后通过正式 CLI 重建。
docker rm "${oldCid}"
mv -- "${state}" "${run}/archived-owner.json"
cmp -s -- "${run}/archived-owner.json" "${run}/before-owner.json"
bash "${cli}" up
newCid=$(dockerTunContainer running)
[[ "${newCid}" != "${oldCid}" && "$(docker ps --no-trunc -aq)" == "${newCid}" ]] || fail '人工恢复未生成唯一的新实例'
record_active "${newCid}" recovered
[[ "$(jq -er '.token' "${state}")" != "$(jq -er '.token' "${run}/archived-owner.json")" ]] || fail '人工恢复后沿用了旧归属 token'
bash "${cli}" down
[[ ! -e "${state}" && ! -L "${state}" && -z "$(docker ps -aq)" && -z "$(docker network ls -q --filter type=custom)" ]] ||
    fail '清理后仍有测试容器、网络或归属'
snapshot "${run}/baseline.json" >"${run}/clean-network.json"
[[ -f "${run}/crontab" && "$(<"${run}/crontab")" != *'# padm-docker-traffic'* ]] || fail '流量调度未清理'
if [[ "${stage}" == after ]]; then printf '%s\n' "${boot}" >"${run}/after.ok"; fi
printf 'reboot-tun-%s-ok boot=%s recovery=manual cid=%s cleanup=verified\n' "${stage}" "${boot}" "${newCid}"
