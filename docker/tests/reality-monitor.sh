#!/usr/bin/env bash
set -euo pipefail
umask 077

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/padm-docker-reality-monitor.XXXXXX")
trap 'rm -rf -- "${TEST_ROOT}"' EXIT
export PADM_DOCKER_INSTALL_ROOT="${TEST_ROOT}/docker"
export PADM_DOCKER_ROOT="${PADM_DOCKER_INSTALL_ROOT}"
# shellcheck source=/dev/null
source "${ROOT}/docker/lib/bootstrap.sh"
# shellcheck source=/dev/null
source "${ROOT}/docker/lib/services.sh"
# shellcheck source=/dev/null
source "${ROOT}/docker/lib/subscriptions.sh"
# shellcheck source=/dev/null
source "${ROOT}/shell/core/reality_targets.sh"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
dockerInstallRoot() { printf '%s\n' "${PADM_DOCKER_INSTALL_ROOT}"; }
STATE="${PADM_DOCKER_INSTALL_ROOT}/data/reality-targets"
mkdir -p "${STATE}" "${PADM_DOCKER_INSTALL_ROOT}/config" "${PADM_DOCKER_INSTALL_ROOT}/locks"
EVENTS="${TEST_ROOT}/events"
dockerRemoveManagedTree() { [[ "$2" == "$1/"* ]] && rm -rf -- "$2"; }

(
    # 模拟调度结果，但实际登记、回滚和暂存清理走生产实现。
    dockerMaintenanceScheduleApply() {
        printf '%s\n' "$*" >>"${EVENTS}"
        [[ "${scheduleFailure:-0}" == 0 ]]
    }
    dockerRealityMonitorChangeSchedule "${PADM_DOCKER_INSTALL_ROOT}" enable
    dockerRealityMonitorBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${ROOT}" || fail '当前 bundle 不支持监控状态'
    if dockerRealityMonitorBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${TEST_ROOT}"; then fail '启用时允许切换到不支持监控的 bundle'; fi
    mkdir -p -- "${TEST_ROOT}/old-bundle/docker/lib"
    printf 'readonly PADM_DOCKER_REALITY_MONITOR_STATE_VERSION=1\n' >"${TEST_ROOT}/old-bundle/docker/lib/reality-monitor.sh"
    dockerRealityMonitorBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${TEST_ROOT}/old-bundle" || fail '旧控制包未兼容 5 分钟巡检'
    dockerRealityMonitorEnabled "${PADM_DOCKER_INSTALL_ROOT}" || fail '启用没有保留私有登记'
    scheduleFailure=1
    if dockerRealityMonitorChangeSchedule "${PADM_DOCKER_INSTALL_ROOT}" disable; then fail '调度失败仍宣告关闭'; fi
    dockerRealityMonitorScheduleInterrupted
    dockerRealityMonitorEnabled "${PADM_DOCKER_INSTALL_ROOT}" || fail '关闭失败丢失了旧登记'
    scheduleFailure=0
    dockerRealityMonitorChangeSchedule "${PADM_DOCKER_INSTALL_ROOT}" disable
    [[ ! -e "${STATE}/monitor.enabled" ]] || fail '关闭后仍有启用登记'
    dockerRealityMonitorChangeSchedule "${PADM_DOCKER_INSTALL_ROOT}" enable
)

(
    export PADM_DOCKER_SYSTEMD_DIR="${TEST_ROOT}/units"
    mkdir -- "${PADM_DOCKER_SYSTEMD_DIR}"
    cronFile="${TEST_ROOT}/scheduled-cron"
    printf '%s\n' '7 4 * * * /bin/true # external' >"${cronFile}"
    systemd=1
    timer="${PADM_DOCKER_SYSTEMD_DIR}/padm-docker-reality-monitor.timer"
    service="${PADM_DOCKER_SYSTEMD_DIR}/padm-docker-reality-monitor.service"
    dockerHostPreflight() { :; }
    dockerLockInstalledDeployment() { :; }
    systemctl() {
        case "$1" in
        show-environment) [[ "${systemd}" == 1 ]] ;;
        show)
            if [[ "$2" == --property=FragmentPath && -f "${PADM_DOCKER_SYSTEMD_DIR}/$4" ]]; then
                printf '%s\n' "${PADM_DOCKER_SYSTEMD_DIR}/$4"
            fi
            ;;
        is-enabled|is-active) [[ -f "${PADM_DOCKER_SYSTEMD_DIR}/${*: -1}" ]] ;;
        enable)
            if [[ -f "${TEST_ROOT}/timer-fail" ]]; then
                rm -- "${TEST_ROOT}/timer-fail"
                return 1
            fi
            ;;
        stop) touch "${TEST_ROOT}/service-stopped" ;;
        disable|daemon-reload|start) return 0 ;;
        *) fail "意外的 systemctl 调用: $*" ;;
        esac
    }
    crontab() { [[ "$1" == - ]] && cat >"${cronFile}"; }
    dockerTrafficReadCrontab() { cat -- "${cronFile}"; }
    pgrep() { [[ "$*" == '-x cron' ]]; }
    dockerMaintenanceScheduleApply install reality-monitor
    grep -qxF 'OnCalendar=*-*-* *:0/5:00' "${timer}" || fail 'systemd 调度周期错误'
    grep -qxE 'ExecStart=.* padm-docker protocol target-monitor run|ExecStart=.*/padm-docker protocol target-monitor run' \
        "${service}" || fail 'systemd 执行入口错误'
    cp -- "${timer}" "${TEST_ROOT}/timer-five"
    invalidStatus=0
    dockerRealityMonitorCommand interval 25 || invalidStatus=$?
    [[ "${invalidStatus}" == "${PADM_DOCKER_RC_USAGE}" ]] || fail '接受了不受支持的巡检间隔'
    dockerRealityMonitorCommand interval 15
    [[ "$(<"${STATE}/monitor.interval")" == 15 ]] &&
        grep -qxF 'OnCalendar=*-*-* *:0/15:00' "${timer}" || fail 'systemd 换档未同步策略和 timer'
    dockerRealityMonitorCommand status | jq -e '.enabled and .interval_minutes==15 and .schedule.backend=="systemd"' >/dev/null ||
        fail '状态未报告实时的 systemd 巡检间隔'
    if dockerRealityMonitorBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${TEST_ROOT}/old-bundle"; then
        fail '启用定制档时允许切换到旧控制包'
    fi
    cp -- "${timer}" "${TEST_ROOT}/timer-fifteen"
    touch "${TEST_ROOT}/timer-fail"
    if dockerRealityMonitorCommand interval 30; then fail 'timer 启用失败仍宣告换档成功'; fi
    [[ "$(<"${STATE}/monitor.interval")" == 15 ]] && cmp -s "${timer}" "${TEST_ROOT}/timer-fifteen" ||
        fail '换档失败没有恢复旧设置及 timer'
    cp -- "${TEST_ROOT}/timer-five" "${timer}"
    dockerRealityMonitorScheduleInstall
    cmp -s "${timer}" "${TEST_ROOT}/timer-fifteen" || fail '旧版重新启用的精确 5 分钟 timer 未迁移'
    # 模拟已经写入新 timer、尚未保存间隔的中断窗口。
    sed -e 's/:0\/15:00/:0\/10:00/' -e 's/every 15 minutes/every 10 minutes/' \
        "${TEST_ROOT}/timer-fifteen" >"${timer}"
    dockerRealityMonitorCommand interval 15
    cmp -s "${timer}" "${TEST_ROOT}/timer-fifteen" || fail '中断后无法用已保存的档位恢复 timer'
    [[ ! -e "${TEST_ROOT}/service-stopped" ]] || fail '换档时无故终止了巡检 service'
    sed 's/^AccuracySec=1s$/AccuracySec=4s/' "${TEST_ROOT}/timer-fifteen" >"${timer}"
    if dockerMaintenanceScheduleApply install reality-monitor; then fail '改写过的 timer 被覆盖'; fi
    cp -- "${TEST_ROOT}/timer-fifteen" "${timer}"
    printf '\n# external override\n' >>"${service}"
    if dockerMaintenanceScheduleApply remove reality-monitor; then fail '改写过的 unit 被删除'; fi
    sed -i '$d' "${service}"
    dockerRealityMonitorCommand disable
    [[ ! -e "${timer}" && "$(<"${STATE}/monitor.interval")" == 15 ]] || fail '关闭后未移除 timer 或丢失所选档位'
    mkdir -p -- "${TEST_ROOT}/rollback"
    printf 'old-bundle\n' >"${TEST_ROOT}/rollback/bundle.target"
    dockerBundlePathForTarget() { [[ "$1" == old-bundle ]] && printf '%s\n' "${TEST_ROOT}/old-bundle"; }
    if dockerRealityMonitorBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${TEST_ROOT}/old-bundle" ||
        dockerRealityMonitorRollbackBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${TEST_ROOT}/rollback"; then
        fail '关闭后仍保留自定义档位时允许切换到旧控制包'
    fi
    dockerRealityMonitorBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${ROOT}" || fail '新版控制包不能保留已关闭的自定义档位'
    dockerRealityMonitorCommand interval 5
    dockerRealityMonitorBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${TEST_ROOT}/old-bundle" &&
        dockerRealityMonitorRollbackBundleCheck "${PADM_DOCKER_INSTALL_ROOT}" "${TEST_ROOT}/rollback" || fail '关闭并设回 5 分钟后不能切换到旧控制包'
    systemd=0
    dockerRealityMonitorCommand interval 30
    dockerRealityMonitorCommand status | jq -e '(.enabled|not) and .interval_minutes==30 and .schedule.backend=="none"' >/dev/null ||
        fail '关闭时换档未保存，或创建了巡检任务'
    dockerRealityMonitorChangeSchedule "${PADM_DOCKER_INSTALL_ROOT}" enable
    grep -q '^\*/30 \* \* \* \* .* protocol target-monitor run # padm-docker REALITY 自动检测' "${cronFile}" ||
        fail '重新启用未使用所选间隔或 cron 命令错误'
    dockerRealityMonitorCommand interval 60
    [[ "$(<"${STATE}/monitor.interval")" == 60 ]] && grep -q '^0 \* \* \* \* .* protocol target-monitor run' "${cronFile}" ||
        fail '60 分钟未转换成每小时整点 cron'
    cp -- "${cronFile}" "${TEST_ROOT}/cron-hourly"
    sed 's/^0 /\*\/5 /' "${TEST_ROOT}/cron-hourly" >"${cronFile}"
    dockerRealityMonitorScheduleInstall
    cmp -s "${cronFile}" "${TEST_ROOT}/cron-hourly" || fail '旧版重新启用的精确 5 分钟 cron 未迁移'
    mv() {
        if [[ "${*: -2:1}" == */next && "${*: -1}" == "${STATE}/monitor.interval" ]]; then return 1; fi
        command mv "$@"
    }
    if dockerRealityMonitorCommand interval 10; then fail '策略发布失败仍宣告 cron 换档成功'; fi
    [[ "$(<"${STATE}/monitor.interval")" == 60 ]] && cmp -s "${cronFile}" "${TEST_ROOT}/cron-hourly" ||
        fail '策略发布失败未恢复旧值和原 crontab'
    # 较旧的策略不能阻止停止精确匹配本部署的其他档位。
    sed 's/^0 /\*\/30 /' "${TEST_ROOT}/cron-hourly" >"${cronFile}"
    dockerRealityMonitorCommand disable
    [[ "$(<"${cronFile}")" == '7 4 * * * /bin/true # external' ]] || fail '移除失败或覆盖外部任务'
    [[ "$(<"${STATE}/monitor.interval")" == 60 ]] || fail '移除中断留下的 cron 时丢失所选档位'
    unset -f mv
    intervalFile="${STATE}/monitor.interval"
    dockerRealityMonitorChangeSchedule "${PADM_DOCKER_INSTALL_ROOT}" enable
    printf 'invalid\n' >"${intervalFile}"
    dockerRealityMonitorCommand disable
    [[ "$(<"${intervalFile}")" == invalid && "$(<"${cronFile}")" == '7 4 * * * /bin/true # external' ]] ||
        fail '格式异常的间隔阻止关闭巡检或被关闭操作改写'
    dockerRealityMonitorCommand interval 15
    [[ "$(<"${intervalFile}")" == 15 ]] || fail '安全的间隔文件格式异常后不能通过指定档位修复'
    dockerRealityMonitorChangeSchedule "${PADM_DOCKER_INSTALL_ROOT}" enable
    mv -- "${intervalFile}" "${TEST_ROOT}/saved-interval"
    ln -s -- "${TEST_ROOT}/saved-interval" "${intervalFile}"
    if dockerRealityMonitorCommand interval 30; then fail '换档没有拒绝间隔文件符号链接'; fi
    dockerRealityMonitorCommand disable
    [[ -L "${intervalFile}" && "$(<"${TEST_ROOT}/saved-interval")" == 15 &&
        "$(<"${cronFile}")" == '7 4 * * * /bin/true # external' ]] || fail '关闭未清除调度或改动了符号链接指向的文件'
    rm -- "${STATE}/monitor.interval"
    (umask 077; printf '1\n' >"${STATE}/monitor.enabled")
)

SPEC="${PADM_DOCKER_INSTALL_ROOT}/config/spec.json"
cat >"${SPEC}" <<'JSON'
{"core":{"type":"xray","protocols":[
  {"id":1,"listener_id":"vision","core":"xray","reality":{"target_host":"down.example","target_port":443,"server_name":"sni.example","short_id":"keep"}},
  {"id":26,"listener_id":"grpc","core":"sing-box","reality":{"target_host":"healthy.example","target_port":443,"server_name":"healthy.example"}}
]},"subscription":{"enabled":true}}
JSON
SNAPSHOT="${TEST_ROOT}/snapshot.json"
cp -- "${SPEC}" "${SNAPSHOT}"
ORIGINAL="${TEST_ROOT}/original.json"
cp -- "${SPEC}" "${ORIGINAL}"
PADM_REALITY_TARGET_RESULTS_FILE="${STATE}/results.tsv"
printf 'fixture\n' >"${PADM_REALITY_TARGET_RESULTS_FILE}"
targetXrayImage=fixture-xray targetOpsImage=fixture-ops
docker() { [[ "$*" == 'image inspect fixture-xray fixture-ops' ]]; }
dockerLockInstalledDeployment() { :; }
dockerReleaseDeploymentLock() { :; }
dockerConfigureSpecValidate() { jq -e '.core.protocols | length == 2' "$1" >/dev/null; }
dockerEditBaselineValidate() { [[ "$1" == "${SPEC}" && -d "$2" ]]; }
realityTargetDetector() { printf '%s\n' "${targetXrayImage}"; }
realityMonitorWithinBudget() { "$@"; }
dockerRealityMonitorCoreNetwork() {
    local id
    case "$1" in
    xray)
        if [[ -e "${TEST_ROOT}/core-restarted" ]]; then printf -v id '%064d' 3; else printf -v id '%064d' 1; fi
        ;;
    sing-box) printf -v id '%064d' 2 ;;
    *) return 1 ;;
    esac
    printf '%s\tstarted\tcontainer:%s\n' "${id}" "${id}"
}
dockerRealityTargetNetworkRecords() {
    [[ "$3" == addresses ]] || fail '正常巡检获取了 ASN 或 Geo'
    printf 'lookup %s %s\n' "$2" "${dockerRealityProbeNetwork}" >>"${EVENTS}"
    case "$2" in
    down.example) printf '192.0.2.1\n' ;;
    healthy.example) printf '192.0.2.2\n' ;;
    *) return 1 ;;
    esac
}
probeRealityTargetTls() {
    printf 'tls %s %s\n' "$2" "$3" >>"${EVENTS}"
    [[ "$2" != 192.0.2.1 ]] || return 1
    printf 'success\n'
}
scoreRealityTargetFromTlsPing() { printf 'A\tyes\t1000\tyes\tok\n'; }
probeRealityTargetCertificateExpiry() { printf '4000000000\n'; }
realityMonitorTryCandidates() {
    printf 'candidates %s %s\n' "$1" "$2" >>"${EVENTS}"
    [[ -e "${TEST_ROOT}/refreshed" ]] || return 1
    if [[ "${fixtureDrift:-}" == spec ]]; then
        jq '.core.protocols[0].reality.short_id="manually-changed"' "${SPEC}" >"${TEST_ROOT}/manual.json"
        mv -- "${TEST_ROOT}/manual.json" "${SPEC}"
    elif [[ "${fixtureDrift:-}" == core ]]; then
        touch "${TEST_ROOT}/core-restarted"
    fi
    "$3" 'backup.example:8443' "$2"
}
dockerRealityTargetAction() {
    [[ "$2" == refresh && "$3" == library_only ]] || fail '刷新范围超出现有目标库'
    [[ "${PADM_REALITY_SECONDARY_JOBS}" == 2 && "${PADM_REALITY_GEO_JOBS}" == 2 ]] || fail '监控刷新未使用独立并发预算'
    printf 'refresh\n' >>"${EVENTS}"
    touch "${TEST_ROOT}/refreshed"
}
dockerConfigureApply() {
    [[ "$4" == confirmed ]] || fail '自动切换未进入确认过的部署事务'
    cp -- "$1" "${TEST_ROOT}/frozen.json"
    dockerRealityMonitorValidateDraft "$1" "${TEST_ROOT}/frozen.json" || fail '合法目标修改被拒绝'
    jq '.core.protocols[1].reality.server_name="changed.example"' "$1" >"${TEST_ROOT}/unrelated.json"
    if dockerRealityMonitorValidateDraft "$1" "${TEST_ROOT}/unrelated.json"; then fail '允许夹带第二个入口的配置'; fi
    printf 'apply\n' >>"${EVENTS}"
    cp -- "$1" "${SPEC}"
    [[ "${fixtureApplyResult:-}" != pending ]]
}

(
    spec="${TEST_ROOT}/descriptor-spec.json"
    runtime="${TEST_ROOT}/descriptor-runtime.json"
    cat >"${spec}" <<'JSON'
{"core":{"type":"xray","protocols":[
  {"id":1,"listener_id":"vision","public_port":10443,"address_families":["ipv4"],
    "reality":{"server_name":"vision.example","target_host":"origin.example","target_port":8443,"public_key":"public","short_id":"1234","mldsa65_verify":"verify"},
    "vless_encryption":{"encryption":"encrypted"}},
  {"id":2,"listener_id":"xhttp","public_port":21443,"address_families":["ipv6"],
    "reality":{"server_name":"xhttp.example","target_host":"origin.example","target_port":9443,"public_key":"public","short_id":"5678"},
    "xhttp":{"mode":"stream-up","host":"upload.example","path":"/upload","download_port":24443,"xPaddingBytes":"100-200"}},
  {"id":26,"listener_id":"grpc","core":"sing-box","public_port":30443,"address_families":["ipv4"],
    "reality":{"server_name":"grpc.example","target_host":"origin.example","target_port":10443,"public_key":"public","short_id":"9abc"},
    "grpc":{"service_name":"service"}}
]},"reality_stream":{"listener_id":"vision"}}
JSON
    cat >"${runtime}" <<'JSON'
{"inbounds":[
  {"tag":"vision","port":10443,"protocol":"vless","settings":{"clients":[{"id":"enabled","flow":"xtls-rprx-vision"}]},
   "streamSettings":{"security":"reality","realitySettings":{"serverNames":["vision.example"],"target":"origin.example:8443"}}},
  {"tag":"xhttp","port":21443,"protocol":"vless","settings":{"clients":[{"id":"also-enabled"}]},
   "streamSettings":{"security":"reality","realitySettings":{"serverNames":["xhttp.example"],"target":"origin.example:9443"}}},
  {"tag":"grpc","listen_port":30443,"type":"vless","users":[{"uuid":"enabled-grpc"}],
   "tls":{"server_name":"grpc.example","reality":{"enabled":true,"handshake":{"server":"origin.example","server_port":10443}}}}
]}
JSON
    dockerRealityMonitorClientDescriptor "${spec}" "${runtime}" vision xray | jq -e '
      .id == "enabled" and .port == 443 and .flow == "xtls-rprx-vision" and .encryption == "encrypted" and
      .proofAddress == "origin.example" and .proofPort == 8443 and .streamSettings.realitySettings.mldsa65Verify == "verify"
    ' >/dev/null || fail 'Vision 未采用运行账号、分流端口或候选认证参数'
    dockerRealityMonitorClientDescriptor "${spec}" "${runtime}" xhttp xray | jq -e '
      .address == "::1" and .id == "also-enabled" and (.streamSettings.xhttpSettings.extra |
      .xPaddingBytes == "100-200" and .downloadSettings.port == 24443 and .downloadSettings.address == "::1")
    ' >/dev/null || fail 'XHTTP 未保留下载设置或 IPv6 发布地址'
    jq '(.core.protocols[] | select(.id == 2) | .xhttp) |= (del(.download_port) +
      {download:{address:"cdn.example",port:443,security:"tls",server_name:"cdn.example",alpn:["h2"],
        host:"upload.example",path:"/upload",mode:"auto"}})' "${spec}" >"${spec}.down"
    dockerRealityMonitorClientDescriptor "${spec}.down" "${runtime}" xhttp xray | jq -e '
      .streamSettings.xhttpSettings.extra.downloadSettings.xhttpSettings.xPaddingBytes == "100-200"
    ' >/dev/null || fail '独立下行未继承入口填充'
    dockerRealityMonitorClientDescriptor "${spec}" "${runtime}" grpc sing-box | jq -e '
      .id == "enabled-grpc" and .port == 30443 and .streamSettings.grpcSettings.serviceName == "service"
    ' >/dev/null || fail 'gRPC 未采用运行账号或传输参数'
    jq '(.inbounds[] | select(.tag == "vision") | .settings.clients) = []' "${runtime}" >"${runtime}.empty"
    if dockerRealityMonitorClientDescriptor "${spec}" "${runtime}.empty" vision xray >/dev/null; then
        fail '无运行账号仍生成了验证配置'
    fi

    proofRoot="${TEST_ROOT}/versioned-proof"
    mkdir -p "${proofRoot}/config/xray" "${proofRoot}/work"
    cp -- "${spec}" "${proofRoot}/config/spec.json"
    cp -- "${runtime}" "${proofRoot}/config/xray/config.json"
    DOCKER_BUNDLE_SOURCE_ROOT="${ROOT}" monitorWork="${proofRoot}/work"
    dockerRealityMonitorCoreNetwork() { printf '%s\n' fixture-witness; }
    dockerRealityProbeRun() {
        case "$1" in
        5)
            if [[ "${!#}" == version ]]; then
                [[ "$5" == /usr/local/bin/xray && "$6" == "${targetXrayImage}" ]] || return 1
                printf 'Xray %s\n' "${fixtureVersion}"
            else
                printf '18080\n'
            fi ;;
        13) printf '204\n' ;;
        *) return 1 ;;
        esac
    }
    timeout() {
        local arg clientConfig=
        for arg in "$@"; do
            case "${arg}" in
            type=bind,source=*,target=/run/padm-proof.json,readonly)
                clientConfig=${arg#type=bind,source=}
                clientConfig=${clientConfig%,target=*}
                ;;
            esac
        done
        [[ -n "${clientConfig}" ]] || return 1
        jq -e --arg version "${fixtureVersion}" '
          .outbounds[0].settings |
          if $version == "26.12.31" then
            .id == "enabled" and .port == 443 and .encryption == "encrypted" and (has("vnext") | not)
          else .vnext[0].users[0].id == "enabled" and .vnext[0].port == 443
          end
        ' "${clientConfig}" >/dev/null
    }
    for fixtureVersion in 25.9.5 26.12.31; do
        dockerRealityMonitorVerifyRuntime "${proofRoot}" vision xray ||
            fail "REALITY 验证客户端与 Xray ${fixtureVersion} 不兼容"
    done
)

(
    export PADM_DOCKER_SKIP_CHOWN=1
    root="${PADM_DOCKER_INSTALL_ROOT}"
    candidate="${TEST_ROOT}/release"
    token=fixture-subscription
    output="${root}/data/subscription/${token}"
    mkdir -p -- "${candidate}/data/subscription" "${output%/*}"
    printf 'old\n' >"${output}"
    printf 'new\n' >"${candidate}/data/subscription/${token}"
    monitorListener=vision monitorCore=xray monitorNetworkWitness=previous
    dockerRealityMonitorVerifyRuntime() {
        [[ "$*" == "${root} vision xray previous" && "$(<"${output}")" == old ]] ||
            fail '入口验证未绑定旧核心见证或订阅过早发布'
        [[ "${proofResult:-}" == success ]]
    }
    if dockerRealityMonitorVerifyCommit "${root}" "${candidate}"; then fail '握手失败仍通过提交门禁'; fi
    [[ "$(<"${output}")" == old ]] || fail '握手失败替换了旧订阅'
    proofResult=success
    dockerRealityMonitorVerifyCommit "${root}" "${candidate}"
    [[ "$(<"${output}")" == new && "$(stat -c %a -- "${output}")" == 640 ]] || fail '握手通过未发布候选订阅'
)

: >"${EVENTS}"
(dockerRealityMonitorRun "${SNAPSHOT}" "${TEST_ROOT}")
[[ "$(grep -c '^tls 192.0.2.1 ' "${EVENTS}")" == 1 ]] || fail '当前失败目标被重复探测'
[[ "$(grep -E '^(candidates|refresh|apply)' "${EVENTS}")" == $'candidates down.example:443 sni.example\nrefresh\ncandidates down.example:443 sni.example\napply' ]] ||
    fail '未先查已有库再刷新并重试'
grep -q 'lookup down.example container:0*1$' "${EVENTS}" || fail 'Vision 未使用 Xray 的核心网络'
grep -q 'lookup healthy.example container:0*2$' "${EVENTS}" || fail 'gRPC 未使用 sing-box 的核心网络'
jq -e '.core.protocols[0].reality == {target_host:"backup.example",target_port:8443,server_name:"sni.example",short_id:"keep"}
       and .core.protocols[1].reality.server_name == "healthy.example"' "${SPEC}" >/dev/null || fail 'SNI、身份或其他入口被改写'
jq -e '.pending == "" and .result == "switched" and (.switches | length == 1)' "${STATE}/monitor.json" >/dev/null || fail '切换状态未完整发布'

for fixtureDrift in spec core; do
    cp -- "${ORIGINAL}" "${SPEC}"
    cp -- "${ORIGINAL}" "${SNAPSHOT}"
    rm -f -- "${STATE}/monitor.json" "${TEST_ROOT}/core-restarted"
    : >"${EVENTS}"
    if (dockerRealityMonitorRun "${SNAPSHOT}" "${TEST_ROOT}"); then fail '运行见证过期仍宣告成功'; fi
    jq -e '.result == "snapshot_changed" and (.switches | length == 0)' "${STATE}/monitor.json" >/dev/null || fail '未阻止过期切换'
    if grep -qx apply "${EVENTS}"; then fail '过期见证进入部署事务'; fi
    jq -e '.core.protocols[0].reality.target_host == "down.example"' "${SPEC}" >/dev/null || fail '过期运行覆盖了入口'
done
fixtureDrift=
rm -f -- "${TEST_ROOT}/core-restarted" "${STATE}/monitor.json"
cp -- "${ORIGINAL}" "${SPEC}"
cp -- "${ORIGINAL}" "${SNAPSHOT}"
: >"${EVENTS}"
fixtureApplyResult=pending
if (dockerRealityMonitorRun "${SNAPSHOT}" "${TEST_ROOT}"); then fail '待发布状态被当成完整成功'; fi
jq -e '.pending != "" and .listener == "vision" and .result == "publication_pending" and .pending_at > 0 and .switches == []' \
    "${STATE}/monitor.json" >/dev/null || fail '未持久记录待发布'
dockerRealityMonitorVerifyRuntime() {
    [[ "$*" == "${PADM_DOCKER_INSTALL_ROOT} vision xray" ]] || fail '恢复错误地验证其他入口'
    printf 'verify\n' >>"${EVENTS}"
    [[ "${fixtureVerifyResult:-}" == success ]]
}
dockerRealityMonitorPublishSubscriptions() {
    printf 'publish\n' >>"${EVENTS}"
    [[ "$1" == "${SPEC}" && "${fixturePublishResult:-}" == success ]]
}
cp -- "${SPEC}" "${SNAPSHOT}"
# 模拟新规格已安装、进程在握手前中断。下一轮必须验证，失败时保留证据且不会发布。
jq '.result="applying"' "${STATE}/monitor.json" >"${TEST_ROOT}/interrupted.json"
cp -- "${TEST_ROOT}/interrupted.json" "${STATE}/monitor.json"
if (dockerRealityMonitorRun "${SNAPSHOT}" "${TEST_ROOT}"); then fail '中断后跳过了业务验证'; fi
jq -e '.pending != "" and .result == "handshake_failed"' "${STATE}/monitor.json" >/dev/null || fail '业务验证失败丢失待处理证据'
if grep -qx publish "${EVENTS}"; then fail '中断恢复发布了未经验证的新订阅'; fi
fixtureVerifyResult=success
if (dockerRealityMonitorRun "${SNAPSHOT}" "${TEST_ROOT}"); then fail '补发失败却清除了待发布'; fi
jq -e '.pending != ""' "${STATE}/monitor.json" >/dev/null || fail '补发失败丢失待发布信息'
fixturePublishResult=success
(dockerRealityMonitorRun "${SNAPSHOT}" "${TEST_ROOT}")
jq -e '.pending == "" and .pending_at == null and .result == "published" and (.switches | length == 1)' \
    "${STATE}/monitor.json" >/dev/null || fail '补发没有完成'
[[ "$(grep -c '^apply$' "${EVENTS}")" == 1 && "$(grep -E '^(verify|publish)$' "${EVENTS}")" == $'verify\nverify\npublish\nverify\npublish' ]] ||
    fail '恢复期间重复切换或在验证通过前发布'

(
    backup="${PADM_DOCKER_INSTALL_ROOT}/backups/configure.ABC123"
    mkdir -p -- "${backup}/config"
    cp -- "${ORIGINAL}" "${backup}/config/spec.json"
    monitorStateFile="${STATE}/monitor.json"
    generation=$(dockerRealityMonitorGeneration "${SPEC}")
    monitorStatus=$(jq -c --arg generation "${generation}" '.pending=$generation | .listener="vision" | .result="applying"' "${monitorStateFile}")
    dockerRealityMonitorRecordBackup "${backup}"
    dockerValidateConfigurationBackup() { [[ "$1" == "${backup}" ]]; }
    dockerRestoreConfiguration() {
        [[ "$1" == monitor-recovery && "${DOCKER_CONFIG_SWITCHED}" == 1 && "${DOCKER_CONFIG_BACKUP}" == "${backup}" ]] ||
            fail '没有使用中断前登记的回滚备份'
        cp -- "${backup}/config/spec.json" "${SPEC}"
        DOCKER_CONFIG_SWITCHED=0
    }
    fixtureVerifyResult=reject
    : >"${EVENTS}"
    if (dockerRealityMonitorRun "${SNAPSHOT}" "${TEST_ROOT}"); then fail '候选恢复失败被当成成功'; fi
    cmp -s -- "${ORIGINAL}" "${SPEC}" || fail '恢复握手失败后没有撤销候选规格'
    jq -e '.pending == "" and .result == "apply_failed" and .backup == null and (.switches | length == 0)' \
        "${monitorStateFile}" >/dev/null || fail '握手失败撤销后遗留待发布状态'
    [[ "$(<"${EVENTS}")" == verify ]] || fail '恢复握手失败仍执行订阅发布'
)

(
    # 旧规格仍在线时，撤销旧格式和新格式里尚未落地的意图。
    generation=$(dockerRealityMonitorGeneration "${SNAPSHOT}")
    cp -- "${ORIGINAL}" "${SPEC}"
    cp -- "${ORIGINAL}" "${SNAPSHOT}"
    now=$(date +%s)
    realityMonitorTryCandidates() { return 1; }
    for format in legacy current; do
        jq -n --arg format "${format}" --arg generation "${generation}" --argjson now "${now}" '
          {checked_at:$now,refresh_at:$now,pending:$generation,result:"applying",switches:[$now - 60]} |
          if $format == "legacy" then .switches += [$now] else .pending_at=$now end
        ' >"${STATE}/monitor.json"
        (dockerRealityMonitorRun "${SNAPSHOT}" "${TEST_ROOT}") && fail '未落地的切换被当成成功'
        jq -e --argjson prior "$((now - 60))" '.pending == "" and .pending_at == null and .switches == [$prior]' \
            "${STATE}/monitor.json" >/dev/null || fail '未落地的切换占用了成功配额或删掉了较早的成功记录'
    done
)

(
    # 模拟部署文件尚未搬完，通过 CLI 进入实际恢复函数。
    export PADM_DOCKER_INSTALL_ROOT="${TEST_ROOT}/interrupted" PADM_MONITOR_TEST_COMPOSE="${TEST_ROOT}/interrupted-compose.log"
    root="${PADM_DOCKER_INSTALL_ROOT}"
    state="${root}/data/reality-targets"
    backup="${root}/backups/configure.MNO456"
    mkdir -p -- "${state}" "${root}/config" "${backup}/config" "${TEST_ROOT}/bin"
    printf '1\n' >"${state}/monitor.enabled"
    jq '.host_integrations=[]' "${ORIGINAL}" >"${backup}/config/spec.json"
    printf '{"compose":{"profiles":["core-xray","core-sing-box"]}}\n' >"${backup}/deployment.json"
    printf 'PADM_DOCKER_ROOT=%s\n' "${root}" >"${backup}/images.env"
    printf '{"name":"padm-docker","services":{}}\n' >"${backup}/compose.json"
    printf '%s\n' config/spec.json compose.json deployment.json images.env >"${backup}/present"
    cat >"${TEST_ROOT}/bin/docker" <<'SCRIPT'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${PADM_MONITOR_TEST_COMPOSE}"
SCRIPT
    chmod +x "${TEST_ROOT}/bin/docker"
    export PATH="${TEST_ROOT}/bin:${PATH}"
    original=$(dockerRealityMonitorGeneration "${backup}/config/spec.json")
    jq '.core.protocols[0].reality.target_host="backup.example"' "${backup}/config/spec.json" >"${TEST_ROOT}/candidate-spec.json"
    generation=$(dockerRealityMonitorGeneration "${TEST_ROOT}/candidate-spec.json")
    dockerHostPreflight() { :; }
    dockerManagedSpecMatchesDeployment() {
        dockerConfigureSpecValidate "$1" &&
            cmp -s -- "$2" "${backup}/deployment.json" && cmp -s -- "$3" "${backup}/images.env"
    }
    dockerValidateConfigurationBackup() {
        [[ "$1" == "${backup}" ]] &&
            dockerManagedSpecMatchesDeployment "$1/config/spec.json" "$1/deployment.json" "$1/images.env"
    }
    dockerControlSyncScheduleSpecCheck() { :; }
    dockerCurrentBundlePath() { printf '%s\n' "${ROOT}"; }
    dockerBundleSupportsSpec() { :; }
    dockerFail2banSourceInputsCheck() { :; }
    dockerControlAccessLogEnsure() { :; }
    dockerRealityStreamDeploymentCheck() { :; }
    dockerTProxyDisablePrepare() { :; }
    dockerTunDisablePrepare() { :; }
    dockerFail2banDisablePrepare() { :; }
    dockerControlFail2banDisablePrepare() { :; }
    dockerSshFail2banDisablePrepare() { :; }
    dockerComposeExecute() { fail '中断恢复尝试读取不完整的在线部署元数据'; }
    dockerEnsureRuntimeDataPermissions() { :; }
    dockerComposeRun() {
        cmp -s -- "${root}/config/spec.json" "${backup}/config/spec.json" &&
            cmp -s -- "${root}/deployment.json" "${backup}/deployment.json" &&
            [[ "$*" == 'up -d --force-recreate --wait --wait-timeout 60' ]] ||
            fail '启动前未恢复旧规格与部署元数据'
        [[ "${restoreStartFails:-0}" == 0 ]]
    }
    dockerRenewalScheduleInstall() { :; }
    dockerGeoScheduleInstall() { :; }
    dockerControlLogScheduleInstall() { :; }
    dockerControlSyncScheduleInstall() { :; }
    for scenario in missing candidate restored-metadata manual-spec manual-compose manual-images; do
        rm -f -- "${root}/config/spec.json" "${root}/deployment.json" "${root}/images.env" "${root}/compose.json" \
            "${PADM_MONITOR_TEST_COMPOSE}"
        jq -n --arg original "${original}" --arg generation "${generation}" '
          {checked_at:1,refresh_at:0,pending:$generation,original:$original,backup:"configure.MNO456",
           listener:"vision",result:"applying",pending_at:20,switches:[10]}
        ' >"${state}/monitor.json"
        case "${scenario}" in
        candidate) cp -- "${TEST_ROOT}/candidate-spec.json" "${root}/config/spec.json" ;;
        restored-metadata)
            cp -- "${backup}/config/spec.json" "${root}/config/spec.json"
            cp -- "${backup}/"{compose.json,deployment.json,images.env} "${root}/"
            cp -- "${root}/config/spec.json" "${TEST_ROOT}/restored-spec.json"
            ;;
        manual-spec)
            jq '.core.protocols[0].reality.target_host="operator.example"' "${backup}/config/spec.json" >"${root}/config/spec.json"
            ;;
        manual-compose) printf '{"name":"operator","services":{}}\n' >"${root}/compose.json" ;;
        manual-images) printf 'PADM_DOCKER_ROOT=/operator\n' >"${root}/images.env" ;;
        esac
        if [[ "${scenario}" == manual-* ]]; then
            if dockerRealityMonitorCommand run; then fail '中断恢复覆盖了人工修改'; fi
            case "${scenario}" in
            manual-spec)
                jq -e '.core.protocols[0].reality.target_host == "operator.example"' "${root}/config/spec.json" >/dev/null ||
                    fail '人工规格已被覆盖'
                ;;
            manual-compose) jq -e '.name == "operator"' "${root}/compose.json" >/dev/null || fail '人工编排已被覆盖' ;;
            manual-images) grep -qxF 'PADM_DOCKER_ROOT=/operator' "${root}/images.env" || fail '人工镜像变量已被覆盖' ;;
            esac
            [[ ! -e "${PADM_MONITOR_TEST_COMPOSE}" ]] || fail '检测到人工修改时仍然停服'
            jq -e '.result == "applying" and .pending != ""' "${state}/monitor.json" >/dev/null ||
                fail '拒绝覆盖人工修改时丢失待处理证据'
            continue
        fi
        if [[ "${scenario}" == restored-metadata ]]; then
            # 磁盘已完成回滚，但核心还未恢复。启动失败后保留事务，下轮继续。
            dockerRealityMonitorCoreNetwork() { return 1; }
            if (restoreStartFails=1 dockerRealityMonitorRun "${TEST_ROOT}/restored-spec.json" "${TEST_ROOT}"); then
                fail '旧服务没有启动却宣告回滚成功'
            fi
            [[ -f "${PADM_MONITOR_TEST_COMPOSE}" ]] || fail '已有旧规格时跳过了恢复'
            jq -e '.pending != "" and .pending_at == 20 and .switches == [10]' "${state}/monitor.json" >/dev/null ||
                fail '旧服务恢复失败时丢失待处理状态'
            (dockerRealityMonitorRun "${TEST_ROOT}/restored-spec.json" "${TEST_ROOT}") || fail '未重试启动旧服务'
        else
            dockerRealityMonitorCommand run || fail '未从已登记的备份恢复中断部署'
        fi
        [[ "$(<"${PADM_MONITOR_TEST_COMPOSE}")" == "$(printf '%s\n' compose --project-name "${PADM_DOCKER_PROJECT}" \
            --project-directory "${root}" --env-file "${backup}/images.env" --file "${backup}/compose.json" \
            --profile core-xray --profile core-sing-box down --remove-orphans)" ]] ||
            fail '恢复停服使用了错误的 Compose 项目、配置或环境'
        cmp -s -- "${backup}/config/spec.json" "${root}/config/spec.json" || fail '中断恢复未还原旧规格'
        jq -e '.pending == "" and .pending_at == null and .result == "apply_failed" and .switches == [10]' \
            "${state}/monitor.json" >/dev/null || fail '中断恢复后遗留切换意图或错误扣除成功记录'
    done
)

printf 'Docker REALITY 自动检测回归通过\n'
