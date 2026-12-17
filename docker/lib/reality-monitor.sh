#!/usr/bin/env bash

if [[ "${PADM_DOCKER_REALITY_MONITOR_LOADED:-}" == 1 ]]; then
    return 0
fi
PADM_DOCKER_REALITY_MONITOR_LOADED=1
readonly PADM_DOCKER_REALITY_MONITOR_STATE_VERSION=1
readonly PADM_DOCKER_REALITY_MONITOR_INTERVAL_VERSION=1

DOCKER_REALITY_MONITOR_SCHEDULE_HELD=0
DOCKER_REALITY_MONITOR_POLICY_STAGE=
DOCKER_REALITY_MONITOR_POLICY_FILE=

dockerRealityMonitorFileSafe() {
    local path=$1 root
    root=$(dockerInstallRoot) && dockerTrafficSafePath "${root}" "${path}" &&
        { [[ ! -e "${path}" ]] || [[ -f "${path}" && -O "${path}" && "$(stat -c '%a:%h' -- "${path}")" == 600:1 ]]; }
}

dockerRealityMonitorEnabled() {
    local root=$1 policy="${1}/data/reality-targets/monitor.enabled"
    dockerRealityMonitorFileSafe "${policy}" || return 2
    [[ -e "${policy}" ]] || return 1
    [[ "$(<"${policy}")" == '1' ]] || return 2
}

dockerRealityMonitorIntervalValid() {
    case "$1" in 5|10|15|30|60) return 0 ;; *) return 1 ;; esac
}

dockerRealityMonitorInterval() {
    local file="${1}/data/reality-targets/monitor.interval" interval=5
    dockerRealityMonitorFileSafe "${file}" || return 1
    [[ ! -e "${file}" ]] || interval=$(<"${file}")
    dockerRealityMonitorIntervalValid "${interval}" || return 1
    printf '%s\n' "${interval}"
}

dockerRealityMonitorStatusLine() {
    local root=$1 interval status=0
    interval=$(dockerRealityMonitorInterval "${root}") || return 1
    dockerRealityMonitorEnabled "${root}" || status=$?
    case "${status}" in
    0) printf '自动巡检已开启（每 %s 分钟）\n' "${interval}" ;;
    1) printf '自动巡检已关闭（间隔 %s 分钟）\n' "${interval}" ;;
    *) return 1 ;;
    esac
}

dockerRealityMonitorScheduleInstall() {
    local root status
    root=$(dockerInstallRoot) || return 1
    dockerRealityMonitorEnabled "${root}" && { dockerMaintenanceScheduleApply install reality-monitor; return $?; }
    status=$?
    [[ "${status}" == 1 ]]
}

dockerRealityMonitorScheduleRemove() {
    local root status
    root=$(dockerInstallRoot) || return 1
    dockerRealityMonitorEnabled "${root}" && { dockerMaintenanceScheduleApply remove reality-monitor; return $?; }
    status=$?
    [[ "${status}" == 1 ]]
}

dockerRealityMonitorBundleCheck() {
    local root=$1 bundle=$2 status=0 module interval
    dockerRealityMonitorEnabled "${root}" || status=$?
    case "${status}" in 0|1) ;; *) return 1 ;; esac
    interval=$(dockerRealityMonitorInterval "${root}") || return 1
    module="${bundle}/docker/lib/reality-monitor.sh"
    if [[ "${interval}" != 5 ]] &&
        { [[ ! -f "${module}" || -L "${module}" ]] ||
            ! grep -qxF "readonly PADM_DOCKER_REALITY_MONITOR_INTERVAL_VERSION=${PADM_DOCKER_REALITY_MONITOR_INTERVAL_VERSION}" "${module}"; }; then
        dockerError '候选控制包不支持自定义 REALITY 巡检间隔，请先设为 5 分钟再重试'
        return 1
    fi
    [[ "${status}" != 1 ]] || return 0
    if [[ -f "${module}" && ! -L "${module}" ]] &&
        grep -qxF "readonly PADM_DOCKER_REALITY_MONITOR_STATE_VERSION=${PADM_DOCKER_REALITY_MONITOR_STATE_VERSION}" "${module}"; then
        return 0
    fi
    dockerError '候选控制包不支持已启用的 REALITY 自动检测，请先关闭后重试'
    return 1
}

dockerRealityMonitorRollbackBundleCheck() {
    local root=$1 backup=$2 status=0 bundle interval
    dockerRealityMonitorEnabled "${root}" || status=$?
    case "${status}" in 0|1) ;; *) return 1 ;; esac
    interval=$(dockerRealityMonitorInterval "${root}") || return 1
    [[ "${status}:${interval}" != 1:5 ]] || return 0
    if [[ -e "${backup}/bundle.target" || -L "${backup}/bundle.target" ]]; then
        [[ -f "${backup}/bundle.target" && ! -L "${backup}/bundle.target" && -O "${backup}/bundle.target" ]] || return 1
        bundle=$(dockerBundlePathForTarget "$(<"${backup}/bundle.target")") || return 1
    else
        bundle=$(dockerCurrentBundlePath) || return 1
    fi
    dockerRealityMonitorBundleCheck "${root}" "${bundle}"
}

dockerRealityMonitorScheduleInterrupted() {
    local stage=${DOCKER_REALITY_MONITOR_POLICY_STAGE:-} policy=${DOCKER_REALITY_MONITOR_POLICY_FILE:-} root
    if [[ -n "${stage}" && "${DOCKER_REALITY_MONITOR_SCHEDULE_HELD:-0}" == 1 ]]; then
        if [[ -f "${stage}/previous" ]]; then
            cp -p -- "${stage}/previous" "${stage}/restore" &&
                mv -fT -- "${stage}/restore" "${policy}" || return 1
        else
            rm -f -- "${policy}" || return 1
        fi
    fi
    dockerMaintenanceScheduleInterrupted reality-monitor || return 1
    [[ -n "${stage}" ]] || return 0
    root=$(dockerInstallRoot) && dockerRemoveManagedTree "${root}" "${stage}" || return 1
    DOCKER_REALITY_MONITOR_POLICY_STAGE= DOCKER_REALITY_MONITOR_POLICY_FILE= DOCKER_REALITY_MONITOR_SCHEDULE_HELD=0
}

dockerRealityMonitorChangeSchedule() {
    local root=$1 action=$2 interval=${3:-} directory="${1}/data/reality-targets" stage policy value schedule status=0
    case "${action}" in
    enable) policy="${directory}/monitor.enabled" value=1 schedule=install ;;
    disable) policy="${directory}/monitor.enabled" value= schedule=remove ;;
    interval)
        dockerRealityMonitorIntervalValid "${interval}" || return 1
        dockerRealityMonitorEnabled "${root}" || status=$?
        case "${status}" in 0) schedule=install ;; 1) schedule= ;; *) return 1 ;; esac
        policy="${directory}/monitor.interval" value=${interval}
        ;;
    *) return 1 ;;
    esac
    dockerRealityMonitorFileSafe "${policy}" && mkdir -p -m 0700 -- "${directory}" || return 1
    stage=$(mktemp -d "${directory}/.monitor-policy.XXXXXX") || return 1
    if [[ -e "${policy}" ]] && ! cp -p -- "${policy}" "${stage}/previous"; then
        dockerRemoveManagedTree "${root}" "${stage}"
        return 1
    fi
    DOCKER_REALITY_MONITOR_POLICY_STAGE=${stage} DOCKER_REALITY_MONITOR_POLICY_FILE=${policy}
    DOCKER_REALITY_MONITOR_SCHEDULE_HELD=1
    local -a scheduleArgs=()
    [[ -z "${interval}" ]] || scheduleArgs+=("${interval}")
    if { [[ -z "${value}" ]] || (umask 077; printf '%s\n' "${value}" >"${stage}/next"); } &&
        { [[ -z "${schedule}" ]] || dockerMaintenanceScheduleApply "${schedule}" reality-monitor "${scheduleArgs[@]}"; } &&
        { if [[ -n "${value}" ]]; then mv -fT -- "${stage}/next" "${policy}"; else rm -f -- "${policy}"; fi; }; then
        dockerMaintenanceScheduleCommit reality-monitor && dockerRealityMonitorScheduleInterrupted
        return
    fi
    dockerRealityMonitorScheduleInterrupted || true
    return 1
}

dockerRealityMonitorUninstall() {
    local root=$1 file
    for file in monitor.enabled monitor.interval monitor.json; do
        dockerRealityMonitorFileSafe "${root}/data/reality-targets/${file}" || return 1
    done
    dockerMaintenanceScheduleApply remove reality-monitor || return 1
    rm -f -- "${root}/data/reality-targets/"{monitor.enabled,monitor.interval,monitor.json}
}

dockerRealityMonitorReadState() {
    local file=$1
    dockerRealityMonitorFileSafe "${file}" || return 1
    if [[ ! -e "${file}" ]]; then
        printf '%s\n' '{"checked_at":0,"refresh_at":0,"switches":[],"pending":"","result":"never"}'
        return 0
    fi
    jq -ce '
      def timestamp: type == "number" and . >= 0 and . < 4102444800 and floor == .;
      select((.checked_at|timestamp) and (.refresh_at|timestamp) and
        (.switches | type == "array" and length <= 2 and all(.[]; timestamp)) and
        (.pending | type == "string" and (. == "" or test("^[a-f0-9]{64}$"))) and
        (.pending_at == null or (.pending != "" and (.pending_at|timestamp))) and
        ((.backup // "") | type == "string" and (. == "" or test("^configure[.][A-Za-z0-9]{6}\\z"))) and
        ((.listener // "") | type == "string") and
        ((.original // "") | type == "string" and (. == "" or test("^[a-f0-9]{64}$"))) and
        (.result | type == "string" and test("^[a-z_]{1,32}$")))
    ' "${file}"
}

dockerRealityMonitorSaveState() {
    local stage next
    next=$(jq -ce "$@" <<<"${monitorStatus}") || return 1
    stage=$(mktemp "${monitorStateFile%/*}/.monitor-state.XXXXXX") || return 1
    if ! printf '%s\n' "${next}" >"${stage}" || ! mv -fT -- "${stage}" "${monitorStateFile}"; then
        rm -f -- "${stage}"
        return 1
    fi
    monitorStatus=${next}
}

dockerRealityMonitorFinishPending() {
    local result=$1
    dockerRealityMonitorSaveState --arg result "${result}" '
      if .pending_at == null then
        # 旧状态在记下切换意图时已登记时间。
        if $result == "apply_failed" then .switches=.switches[0:-1] else . end
      elif $result == "apply_failed" then .
      else .switches=((.switches + [.pending_at])[-2:])
      end |
      .pending="" | .result=$result | del(.pending_at,.listener,.backup,.original)'
}

dockerRealityMonitorRecordEnvironmentError() (
    umask 077
    local monitorStateFile="${1}/data/reality-targets/monitor.json" monitorStatus now fd
    local lock="${1}/data/reality-targets/monitor.lock"
    dockerRealityMonitorFileSafe "${lock}" && command -v flock >/dev/null || return 1
    exec {fd}>>"${lock}" && flock -n "${fd}" || return 1
    monitorStatus=$(dockerRealityMonitorReadState "${monitorStateFile}") && now=$(date +%s) || return 1
    dockerRealityMonitorSaveState --argjson now "${now}" \
        '.checked_at=$now | if .pending == "" then .result="environment_error" else . end'
)

dockerRealityMonitorCoreNetwork() {
    local core=$1 identifier
    case "${core}" in xray|sing-box|nginx|nginx-stream) ;; *) return 1 ;; esac
    identifier=$(dockerComposeRun ps --quiet "${core}") || return 1
    [[ "${identifier}" =~ ^[0-9a-f]{12,64}$ ]] || return 1
    docker inspect --type container "${identifier}" | jq -ers --arg core "${core}" --arg project "${PADM_DOCKER_PROJECT}" '
      select(length == 1 and (.[0] | length == 1)) | .[0][0] |
      select(.State.Running and (.State.Restarting|not) and .State.Pid > 0 and
        .Config.Labels["com.docker.compose.project"] == $project and .Config.Labels["com.docker.compose.service"] == $core and
        (.Id | test("^[a-f0-9]{64}$"))) |
      [.Id, .State.StartedAt, (if .HostConfig.NetworkMode == "host" then "host" else ("container:" + .Id) end)] | @tsv
    '
}

dockerRealityMonitorClientDescriptor() {
    local spec=$1 runtime=$2 listener=$3 core=$4
    jq -en --slurpfile spec "${spec}" --slurpfile runtime "${runtime}" \
        --arg listener "${listener}" --arg core "${core}" '
      $spec[0] as $request |
      [$request.core.protocols[] | select(.listener_id == $listener and (.core // $request.core.type) == $core)] |
      select(length == 1) | .[0] as $entry |
      [$runtime[0].inbounds[] | select(.tag == $listener)] |
      select(length == 1) | .[0] as $inbound |
      (if $core == "xray" then
        select($inbound.protocol == "vless" and $inbound.port == $entry.public_port and
          $inbound.streamSettings.security == "reality" and
          $inbound.streamSettings.realitySettings.serverNames == [$entry.reality.server_name] and
          $inbound.streamSettings.realitySettings.target == "\($entry.reality.target_host):\($entry.reality.target_port)") |
        $inbound.settings.clients[0] | {id, flow}
      else
        select($inbound.type == "vless" and $inbound.listen_port == $entry.public_port and
          $inbound.tls.reality.enabled == true and $inbound.tls.server_name == $entry.reality.server_name and
          $inbound.tls.reality.handshake == {server:$entry.reality.target_host, server_port:$entry.reality.target_port}) |
        $inbound.users[0] | {id:.uuid, flow}
      end) as $user |
      select($user.id | type == "string" and length > 0) |
      (if ($entry.address_families | index("ipv4")) != null then "127.0.0.1" else "::1" end) as $address |
      ($request.reality_stream.listener_id == $listener) as $shared |
      ([$request.port_aliases[]? | select(.listener_id == $listener and .share_default == true) | .public_port][0] //
        if $shared then 443 else $entry.public_port end) as $port |
      ({serverName:$entry.reality.server_name, fingerprint:"chrome",
        publicKey:$entry.reality.public_key, shortId:$entry.reality.short_id} +
        if $entry.reality.mldsa65_verify != null then {mldsa65Verify:$entry.reality.mldsa65_verify} else {} end) as $reality |
      $user + {address:$address, port:$port, encryption:($entry.vless_encryption.encryption // "none"),
        proofAddress:$entry.reality.target_host, proofPort:$entry.reality.target_port,
        streamSettings:({security:"reality", realitySettings:$reality} +
          if $entry.id == 1 then {network:"tcp"}
          elif $entry.id == 26 then {network:"grpc", grpcSettings:{serviceName:$entry.grpc.service_name}}
          elif $entry.id == 2 then
            ($entry.xhttp | del(.path,.host,.mode,.download_port,.download)) as $extra |
            (if $entry.xhttp.download_port != null then
              {downloadSettings:{address:$address, port:$entry.xhttp.download_port, network:"xhttp", security:"reality",
                realitySettings:$reality, xhttpSettings:($entry.xhttp | del(.download_port,.download) | .mode = "auto")}}
            elif $entry.xhttp.download != null then
              $entry.xhttp.download as $d |
              {downloadSettings:({address:$d.address, port:$d.port, network:"xhttp", security:$d.security,
                xhttpSettings:($d | {path,host,mode})} +
                if $d.security == "tls" then {tlsSettings:{serverName:$d.server_name, fingerprint:"chrome", alpn:$d.alpn}}
                else {realitySettings:{serverName:$d.server_name, fingerprint:"chrome", publicKey:$d.public_key, shortId:$d.short_id}}
                end)}
            else {} end) as $download |
            {network:"xhttp", xhttpSettings:(($entry.xhttp | {path,host,mode}) + {extra:($extra + $download)})}
          else error("不支持的 REALITY 入口") end)} |
      with_entries(select(.value != null))
    '
}

dockerRealityMonitorVerifyRuntime() (
    umask 077
    local root=$1 listener=$2 core=$3 previousWitness=${4:-} witness streamService streamWitness=
    local directory cid nonce socksPort response status=0 proof sni proofAddress proofPort
    local spec="${root}/config/spec.json" runtime="${root}/config/${core}/config.json"
    local -a runOptions=(--pull=never --read-only --cap-drop ALL --security-opt no-new-privileges --no-healthcheck)
    witness=$(dockerRealityMonitorCoreNetwork "${core}") && [[ "${witness}" != "${previousWitness}" ]] || return 1
    streamService=$(jq -er --arg listener "${listener}" '
      if .reality_stream.listener_id != $listener then ""
      elif .reality_stream.host_website.network_mode == "host" then "nginx-stream"
      else "nginx" end
    ' "${spec}") || return 1
    if [[ -n "${streamService}" ]]; then
        streamWitness=$(dockerRealityMonitorCoreNetwork "${streamService}") || return 1
    fi
    # shellcheck source=/dev/null
    source "${DOCKER_BUNDLE_SOURCE_ROOT}/shell/core/reality_verify.sh" || return 1
    directory=$(mktemp -d "${monitorWork}/handshake.XXXXXX") || return 1
    trap '
        status=$?
        trap "" INT TERM
        if [[ -f "${directory}/client.cid" && ! -L "${directory}/client.cid" ]]; then
            cid=$(<"${directory}/client.cid")
            if [[ "${cid}" =~ ^[0-9a-f]{64}$ ]]; then
                timeout --foreground -k 1 3s docker rm -f "${cid}" >/dev/null 2>&1 || true
            fi
        fi
        rm -f -- "${directory}/"{client.cid,descriptor.json,auth.json,client.json}
        rmdir -- "${directory}"
        exit "${status}"
    ' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    dockerRealityMonitorClientDescriptor "${spec}" "${runtime}" "${listener}" "${core}" >"${directory}/descriptor.json" &&
        nonce=$(od -An -N 24 -t x1 /dev/urandom | tr -d ' \n') &&
        [[ "${nonce}" =~ ^[0-9a-f]{48}$ ]] &&
        jq -n --arg pass "${nonce}" '{user:"padm",pass:$pass}' >"${directory}/auth.json" &&
        proof=$(jq -er '[.streamSettings.realitySettings.serverName,.proofAddress,(.proofPort | tostring)] | @tsv' \
            "${directory}/descriptor.json") || return 1
    IFS=$'\t' read -r sni proofAddress proofPort <<<"${proof}"
    local dockerRealityProbeNetwork=host
    socksPort=$(dockerRealityProbeRun 5 --pull=never --entrypoint python3 "${targetOpsImage}" -c '
import socket
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    print(sock.getsockname()[1])
    ') && [[ "${socksPort}" =~ ^[1-9][0-9]{3,4}$ ]] || return 1
    realityVerifyXrayClientConfig "${directory}/descriptor.json" "${socksPort}" "${directory}/auth.json" \
        >"${directory}/client.json" || return 1
    timeout --foreground -k 1 5s docker run --rm -d --cidfile "${directory}/client.cid" "${runOptions[@]}" \
        --network host --log-driver none --user 0:0 \
        --mount "type=bind,source=${directory}/client.json,target=/run/padm-proof.json,readonly" \
        --entrypoint /bin/busybox "${targetXrayImage}" timeout -k 2 24 /usr/local/bin/xray run -c /run/padm-proof.json \
        >/dev/null || return 1
    # 先等待本地 SOCKS 就绪，随后经实际入口完成一次带证书校验的业务请求。
    response=$(printf 'proxy-user = "padm:%s"\n' "${nonce}" |
        dockerRealityProbeRun 13 --pull=never --interactive --log-driver none --entrypoint python3 "${targetOpsImage}" -c '
import os
import socket
import sys
import time

deadline = time.monotonic() + 2
while True:
    try:
        with socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=0.2):
            break
    except OSError:
        if time.monotonic() >= deadline:
            raise SystemExit(1)
        time.sleep(0.1)
os.execv("/usr/bin/curl", ["curl"] + sys.argv[2:])
    ' "${socksPort}" -q --config - --noproxy '' --proxy "socks5h://127.0.0.1:${socksPort}" \
            --silent --connect-timeout 3 --max-time 8 --head --output /dev/null --write-out '%{http_code}' \
            --connect-to "${sni}:443:${proofAddress}:${proofPort}" --url "https://${sni}/") || return 1
    [[ "${response}" =~ ^[2345][0-9]{2}$ &&
        "$(dockerRealityMonitorCoreNetwork "${core}")" == "${witness}" ]] || return 1
    [[ -z "${streamService}" || "$(dockerRealityMonitorCoreNetwork "${streamService}")" == "${streamWitness}" ]]
)

dockerRealityMonitorGeneration() {
    local file=$1
    (set -o pipefail; jq -cS . "${file}" | sha256sum | cut -d ' ' -f1)
}

dockerRealityMonitorValidateDraft() {
    local requested=$1 frozen=$2
    # 本轮候选已复检。冻结后核对只有该入口的三项目标字段发生预期变化。
    cmp -s -- "${requested}" "${monitorDraft}" &&
        jq -en --slurpfile before "${monitorSnapshot}" --slurpfile after "${frozen}" \
            --arg listener "${monitorListener}" --arg host "${newHost}" --arg sni "${candidateSni}" --argjson port "${newPort}" '
          ($before[0] | [.core.protocols[] | select(.listener_id == $listener and (.id == 1 or .id == 2 or .id == 26))] | length) == 1 and
          ($before[0] | .core.protocols |= map(if .listener_id == $listener then
            .reality.target_host = $host | .reality.target_port = $port | .reality.server_name = $sni
          else . end)) == $after[0]
        ' >/dev/null
}

dockerRealityMonitorRunCleanup() {
    if [[ "${DOCKER_CONFIG_SWITCHED:-0}" == 1 || -n "${DOCKER_CONFIG_CANDIDATE:-}" ]]; then
        dockerConfigurationInterrupted || return 1
    fi
    dockerReleaseDeploymentLock
}

dockerRealityMonitorPublishPreparedSubscriptions() (
    local root=$1 directory=$2 token target item stage=
    trap '[[ -z "${stage}" ]] || rm -f -- "${stage}"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    dockerTrafficSafePath "${root}" "${root}/data/subscription" &&
        [[ -d "${root}/data/subscription" && -d "${directory}" && ! -L "${directory}" ]] || return 1
    shopt -s nullglob
    for item in "${directory}/"*; do
        token=${item##*/}
        target="${root}/data/subscription/${token}"
        [[ -f "${item}" && ! -L "${item}" ]] && dockerSubscriptionTokenIsValid "${token}" &&
            dockerTrafficSafePath "${root}" "${target}" &&
            { [[ ! -e "${target}" ]] || [[ -f "${target}" && -O "${target}" ]]; } || return 1
    done
    for item in "${directory}/"*; do
        target="${root}/data/subscription/${item##*/}"
        # 保留订阅容器绑定的目录，同目录暂存后替换单个订阅文件。
        stage=$(mktemp "${target%/*}/.monitor-share.XXXXXX") || return 1
        cp -- "${item}" "${stage}" && chmod 0640 "${stage}" &&
            { [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 ]] || chown "0:${PADM_DOCKER_CONTAINER_GID}" "${stage}"; } &&
            mv -fT -- "${stage}" "${target}" || return 1
        stage=
    done
)

dockerRealityMonitorPublishSubscriptions() {
    local spec=$1 directory token
    directory=$(mktemp -d "${monitorWork}/publish.XXXXXX") || return 1
    mkdir -p -- "${directory}/config" "${directory}/data/subscription" || return 1
    dockerSubscriptionPrepareCandidate "${spec}" "${directory}" || return 1
    if jq -e '.subscription.enabled == true' "${spec}" >/dev/null; then
        token=$(jq -er '.subscription.token' "${spec}") && dockerSubscriptionTokenIsValid "${token}" &&
            dockerGenerateSubscription "${spec}" "${directory}/data/subscription/${token}" || return 1
    fi
    dockerRealityMonitorPublishPreparedSubscriptions "${monitorRoot}" "${directory}/data/subscription"
}

dockerRealityMonitorRecordBackup() {
    local backup=$1 original
    [[ "${backup}" =~ /configure[.][A-Za-z0-9]{6}$ ]] &&
        original=$(dockerRealityMonitorGeneration "${backup}/config/spec.json") || return 1
    dockerRealityMonitorSaveState --arg backup "${backup##*/}" --arg original "${original}" \
        '.backup=$backup | .original=$original'
}

dockerRealityMonitorVerifyCommit() {
    local root=$1 candidate=$2
    dockerRealityMonitorVerifyRuntime "${root}" "${monitorListener}" "${monitorCore}" "${monitorNetworkWitness}" || {
        dockerError "REALITY 新入口握手或业务请求失败: ${monitorListener}"
        return 1
    }
    dockerRealityMonitorPublishPreparedSubscriptions "${root}" "${candidate}/data/subscription" || {
        dockerError "REALITY 订阅发布失败: ${monitorListener}"
        return 1
    }
}

dockerRealityMonitorVerifyPending() {
    local listener core storedListener rows
    storedListener=$(jq -r '.listener // ""' <<<"${monitorStatus}") || return 1
    rows=$(jq -r --arg listener "${storedListener}" '
      .core.type as $core | .core.protocols[] |
      select((.id == 1 or .id == 2 or .id == 26) and ($listener == "" or .listener_id == $listener)) |
      [.listener_id, (.core // $core)] | @tsv
    ' "${monitorInstalled}") && [[ -n "${rows}" ]] || return 1
    # 旧状态缺少入口标识时，逐个核验所有受管 REALITY 入口。
    while IFS=$'\t' read -r listener core; do
        dockerRealityMonitorVerifyRuntime "${monitorRoot}" "${listener}" "${core}" || return 1
    done <<<"${rows}"
}

dockerRealityMonitorRecoveryFilesMatch() {
    local root=$1 backup=$2 pending=$3 original=$4 mode=$5 relative current generation missing=0
    local deployment="${backup}/deployment.json" images="${backup}/images.env"
    for relative in config/spec.json deployment.json images.env compose.json; do
        current="${root}/${relative}"
        dockerTrafficSafePath "${root}" "${current}" || return 1
        if [[ -e "${current}" ]]; then
            [[ -f "${current}" && -O "${current}" ]] || return 1
            case "${relative}" in
            config/spec.json)
                generation=$(dockerRealityMonitorGeneration "${current}") &&
                    [[ "${generation}" == "${pending}" || "${generation}" == "${original}" ]] || return 1
                ;;
            deployment.json) deployment=${current} ;;
            images.env)
                cmp -s -- "${current}" "${images}" || return 1
                images=${current}
                ;;
            compose.json) cmp -s -- "${current}" "${backup}/compose.json" || return 1 ;;
            esac
        else
            missing=1
        fi
    done
    [[ "${mode}" != incomplete || "${missing}" == 1 ]] &&
        dockerManagedSpecMatchesDeployment "${backup}/config/spec.json" "${deployment}" "${images}"
}

dockerRealityMonitorRestorePending() {
    local mode=${1:-} id backup original pending
    id=$(jq -r '.backup // ""' <<<"${monitorStatus}") &&
        original=$(jq -r '.original // ""' <<<"${monitorStatus}") &&
        pending=$(jq -r '.pending' <<<"${monitorStatus}") &&
        [[ "${id}" =~ ^configure[.][A-Za-z0-9]{6}$ && "${original}" =~ ^[a-f0-9]{64}$ && -n "${pending}" ]] || return 1
    backup="${monitorRoot}/backups/${id}"
    dockerTrafficSafePath "${monitorRoot}" "${backup}/config/spec.json" &&
        [[ "$(dockerRealityMonitorGeneration "${backup}/config/spec.json")" == "${original}" ]] &&
        dockerValidateConfigurationBackup "${backup}" || return 1
    if [[ -n "${mode}" ]]; then
        dockerRealityMonitorRecoveryFilesMatch "${monitorRoot}" "${backup}" "${pending}" "${original}" "${mode}" || return 1
    fi
    DOCKER_CONFIG_BACKUP=${backup}
    DOCKER_CONFIG_SWITCHED=1
    dockerRestoreConfiguration monitor-recovery || return 1
    dockerRealityMonitorFinishPending apply_failed
}

dockerRealityMonitorRecoverIncomplete() (
    umask 077
    local monitorRoot=$1 monitorStateFile="${1}/data/reality-targets/monitor.json" monitorStatus
    local monitorLock="${monitorStateFile%/*}/monitor.lock" monitorFd now
    dockerRealityMonitorFileSafe "${monitorLock}" && command -v flock >/dev/null || return 1
    # 部署锁已持有，只能尝试巡检锁，避免和正在检查的任务互等。
    exec {monitorFd}>>"${monitorLock}" && flock -n "${monitorFd}" || return 1
    monitorStatus=$(dockerRealityMonitorReadState "${monitorStateFile}") && now=$(date +%s) || return 1
    dockerRealityMonitorRestorePending incomplete &&
        dockerRealityMonitorSaveState --argjson now "${now}" '.checked_at=$now' &&
        dockerCleanupConfigurationCandidate
)

dockerRealityMonitorApplyCandidate() {
    local candidateTarget=$1 candidateSni=$2 newHost newPort coreNow appliedAt result=0 expected actual
    local PADM_DOCKER_LOCK_TIMEOUT=0
    dockerLockInstalledDeployment || return 2
    # 立即核对真实规格和网络见证，避免恢复覆盖菜单修改、停止后的部署或检查期间重建的核心。
    if ! dockerRealityMonitorEnabled "${monitorRoot}" ||
        ! cmp -s -- "${monitorSnapshot}" "${monitorInstalled}" ||
        ! coreNow=$(dockerRealityMonitorCoreNetwork "${monitorCore}") || [[ "${coreNow}" != "${monitorNetworkWitness}" ]]; then
        dockerReleaseDeploymentLock || return 4
        return 2
    fi
    local baseline
    baseline=$(mktemp -d "${monitorWork}/before-apply.XXXXXX") || return 4
    if ! dockerEditBaselineValidate "${monitorInstalled}" "${baseline}"; then
        dockerReleaseDeploymentLock || return 4
        return 2
    fi
    newHost=${candidateTarget%:*} newPort=${candidateTarget##*:}
    if ! dockerDomainIsValid "${newHost}" || ! dockerDomainIsValid "${candidateSni}" ||
        [[ ! "${newPort}" =~ ^[1-9][0-9]{0,4}$ ]] || ((newPort > 65535)); then
        dockerReleaseDeploymentLock || return 4
        return 1
    fi
    if ! jq -e --arg listener "${monitorListener}" --arg host "${newHost}" --arg sni "${candidateSni}" \
        --argjson port "${newPort}" '
          .core.protocols |= map(if .listener_id == $listener then
            .reality.target_host = $host | .reality.target_port = $port | .reality.server_name = $sni
          else . end)
        ' "${monitorSnapshot}" >"${monitorDraft}" ||
        ! dockerConfigureSpecValidate "${monitorDraft}"; then
        dockerReleaseDeploymentLock || return 4
        return 1
    fi
    appliedAt=$(date +%s) && expected=$(dockerRealityMonitorGeneration "${monitorDraft}") || return 4
    # 先记意图，进程中断后按真实已提交规格判断是否需要补发，避免再次盲目换站。
    dockerRealityMonitorSaveState --argjson now "${appliedAt}" --arg expected "${expected}" --arg listener "${monitorListener}" \
        '.pending=$expected | .listener=$listener | .pending_at=$now | .result="applying"' || return 4
    dockerConfigureApply "${monitorDraft}" '' '' confirmed || result=$?
    if [[ "${DOCKER_CONFIG_SWITCHED:-0}" == 1 ]]; then
        dockerError 'REALITY 自动切换配置恢复未完成，停止本轮'
        return 4
    fi
    actual=$(dockerRealityMonitorGeneration "${monitorInstalled}") || return 4
    if ((result == 0)); then
        dockerRealityMonitorFinishPending switched || return 4
        cp -- "${monitorInstalled}" "${monitorSnapshot}" || return 4
        dockerReleaseDeploymentLock || return 4
        printf 'REALITY 自动切换: %s -> %s SNI=%s\n' "${monitorListener}" "${candidateTarget}" "${candidateSni}"
        return 0
    fi
    if [[ "${actual}" == "${expected}" ]] && ! cmp -s -- "${monitorSnapshot}" "${monitorInstalled}"; then
        dockerRealityMonitorSaveState '.result="publication_pending"' || return 4
        dockerReleaseDeploymentLock || return 4
        return 3
    fi
    if ! cmp -s -- "${monitorSnapshot}" "${monitorInstalled}"; then
        dockerReleaseDeploymentLock || return 4
        return 4
    fi
    dockerRealityMonitorFinishPending apply_failed || return 4
    dockerReleaseDeploymentLock || return 4
    return 1
}

dockerRealityMonitorCurrentHealthy() {
    local detector=$1 target=$2 sni=$3 host=${2%:*} port=${2##*:}
    local addresses address result score pqc certLength tls note expiry now
    addresses=$(dockerRealityTargetNetworkRecords "${targetOpsImage}" "${host}" addresses) && [[ -n "${addresses}" ]] || return 1
    while IFS= read -r address; do
        result=$(probeRealityTargetTls "${detector}" "${address}" "${sni}" "${port}") || return 1
        IFS=$'\t' read -r score pqc certLength tls note <<<"$(scoreRealityTargetFromTlsPing "${result}")"
        [[ "${score}" =~ ^[ABC]$ && "${tls}" == yes ]] || return 1
        expiry=$(probeRealityTargetCertificateExpiry "${address}" "${sni}" "${port}") && now=$(date +%s) || return 1
        [[ "${expiry}" =~ ^[1-9][0-9]{0,10}$ ]] && ((expiry > now)) || return 1
    done <<<"${addresses}"
}

dockerRealityMonitorRun() {
    local monitorSnapshot=$1 monitorWork=$2 monitorRoot monitorInstalled monitorStateFile monitorStatus
    local monitorDraft="${2}/replacement.json" monitorListener monitorCore monitorNetworkWitness dockerRealityProbeNetwork
    local monitorLock monitorFd activeRows host port sni detector target stateResult=healthy status now lastRefresh older
    local pending generation original realityMonitorDeadline monitorRunDeadline refreshScope realityMonitorRefreshedAt=0 refreshEligible pair
    local PADM_REALITY_SECONDARY_JOBS PADM_REALITY_GEO_JOBS
    local -A currentHealth=()
    local PADM_DOCKER_LOCK_TIMEOUT=0
    monitorRoot=$(dockerInstallRoot) || return 1
    monitorInstalled="${monitorRoot}/config/spec.json"
    monitorStateFile="${monitorRoot}/data/reality-targets/monitor.json"
    monitorLock="${monitorStateFile%/*}/monitor.lock"
    dockerRealityMonitorFileSafe "${monitorLock}" && command -v flock >/dev/null || return 1
    exec {monitorFd}>>"${monitorLock}" || return 1
    flock -n "${monitorFd}" || { printf 'REALITY 自动检测已有任务运行\n'; return 0; }
    dockerRealityMonitorEnabled "${monitorRoot}" || return 0
    monitorStatus=$(dockerRealityMonitorReadState "${monitorStateFile}") && now=$(date +%s) || return 1
    monitorRunDeadline=$((now + 180))
    realityMonitorDeadline=${monitorRunDeadline}
    PADM_REALITY_SECONDARY_JOBS=$(realityTargetBoundedJobs "${PADM_REALITY_MONITOR_JOBS:-}" 2 4)
    PADM_REALITY_GEO_JOBS=${PADM_REALITY_SECONDARY_JOBS}
    dockerRealityMonitorSaveState --argjson now "${now}" \
        '.checked_at=$now | if .pending == "" then .result="checking" else . end' || return 1
    if ! cmp -s -- "${monitorSnapshot}" "${monitorInstalled}" ||
        ! docker image inspect "${targetXrayImage}" "${targetOpsImage}" >/dev/null ||
        ! detector=$(realityTargetDetector); then
        dockerRealityMonitorSaveState 'if .pending == "" then .result="environment_error" else . end' || return 1
        dockerError 'REALITY 自动检测缺少可用检测镜像或受管规格已变化'
        return 1
    fi
    pending=$(jq -r '.pending' <<<"${monitorStatus}") || return 1
    if [[ -n "${pending}" ]]; then
        dockerLockInstalledDeployment || return 0
        generation=$(dockerRealityMonitorGeneration "${monitorInstalled}") || return 1
        if [[ "${pending}" == "${generation}" ]]; then
            if ! dockerRealityMonitorVerifyPending; then
                dockerError 'REALITY 未完成切换的业务验证失败，尝试恢复旧配置'
                if ! dockerRealityMonitorRestorePending; then
                    dockerRealityMonitorSaveState '.result="handshake_failed"' || return 1
                fi
                return 1
            fi
            if ! dockerRealityMonitorPublishSubscriptions "${monitorInstalled}"; then
                dockerRealityMonitorSaveState '.result="publication_pending"' || return 1
                return 1
            fi
            dockerRealityMonitorFinishPending published || return 1
            return 0
        fi
        original=$(jq -r '.original // ""' <<<"${monitorStatus}") || return 1
        if [[ "${generation}" == "${original}" ]]; then
            # 回滚可能已复制旧规格，但还没有恢复服务。
            dockerRealityMonitorRestorePending original || {
                dockerError 'REALITY 未完成切换的旧服务恢复失败，保留待处理状态'
                return 1
            }
            printf '已恢复中断前的 Docker REALITY 配置\n'
            return 0
        fi
        # 此前计划没有落地或已被手工更改，后续只处理当前快照。
        dockerRealityMonitorFinishPending apply_failed && dockerReleaseDeploymentLock || return 1
    fi
    activeRows=$(jq -r '.core.type as $core | .core.protocols[] | select(.id == 1 or .id == 2 or .id == 26) |
      [.listener_id, (.core // $core), .reality.target_host, .reality.target_port, .reality.server_name] | @tsv' "${monitorSnapshot}") || return 1
    [[ -n "${activeRows}" ]] || { dockerRealityMonitorSaveState '.result="no_listener"'; return $?; }
    while IFS=$'\t' read -r monitorListener monitorCore host port sni; do
        now=$(date +%s) || return 1
        if ((now >= monitorRunDeadline)); then stateResult=deadline; break; fi
        realityMonitorDeadline=${monitorRunDeadline}
        if ! monitorNetworkWitness=$(dockerRealityMonitorCoreNetwork "${monitorCore}"); then
            dockerError "REALITY 自动检测无法核实运行中的核心: ${monitorListener} (${monitorCore})"
            stateResult=environment_error
            continue
        fi
        dockerRealityProbeNetwork=${monitorNetworkWitness##*$'\t'}
        target=$(formatRealityTarget "${host}" "${port}") || return 1
        pair="${monitorNetworkWitness}|${target}|${sni}"
        if [[ ! -v 'currentHealth[$pair]' ]]; then
            status=0
            realityMonitorWithinBudget dockerRealityMonitorCurrentHealthy "${detector}" "${target}" "${sni}" || status=$?
            currentHealth["${pair}"]=${status}
        fi
        status=${currentHealth["${pair}"]}
        if [[ "${status}" == 0 ]]; then continue; fi
        if [[ "${status}" == 124 ]]; then stateResult=deadline; break; fi
        if [[ "$(dockerRealityMonitorCoreNetwork "${monitorCore}")" != "${monitorNetworkWitness}" ]]; then
            stateResult=environment_error
            continue
        fi
        older=$(jq -r 'if (.switches | length) == 2 then .switches[0] else 0 end' <<<"${monitorStatus}") || return 1
        if ! realityMonitorSwitchAllowed "${now}" "${older}"; then stateResult=switch_limit; continue; fi
        lastRefresh=$(jq -r '.refresh_at' <<<"${monitorStatus}") || return 1
        refreshEligible=false
        if realityMonitorRefreshDue "${now}" "${lastRefresh}"; then
            # 为本轮可能的刷新和后续选择保留部分探测时间。
            realityMonitorDeadline=$((now + (monitorRunDeadline - now) / 2))
            refreshEligible=true
        fi
        status=0
        realityMonitorTryCandidates "${target}" "${sni}" dockerRealityMonitorApplyCandidate || status=$?
        realityMonitorDeadline=${monitorRunDeadline}
        if [[ "${status}" == 1 && "${refreshEligible}" == true ]]; then
            now=$(date +%s) || return 1
            if ((now < monitorRunDeadline)) && dockerRealityMonitorEnabled "${monitorRoot}" &&
                cmp -s -- "${monitorSnapshot}" "${monitorInstalled}"; then
                dockerRealityMonitorSaveState --argjson now "${now}" '.refresh_at=$now' || return 1
                refreshScope=library_only
                [[ -s "${PADM_REALITY_TARGET_RESULTS_FILE}" ]] || refreshScope=recommended_only
                # 刷新用独立目标库事务，并继续使用出故障入口的核心网络。
                if realityMonitorWithinBudget dockerRealityTargetAction "${monitorSnapshot}" refresh "${refreshScope}"; then
                    realityMonitorRefreshedAt=${now}
                    status=0
                    realityMonitorTryCandidates "${target}" "${sni}" dockerRealityMonitorApplyCandidate || status=$?
                    realityMonitorRefreshedAt=0
                fi
            fi
        fi
        case "${status}" in
        0) [[ "${stateResult}" != healthy ]] || stateResult=switched ;;
        1) dockerError "REALITY 自动检测无可用备用目标: ${monitorListener}"; stateResult=no_candidate ;;
        2) stateResult=snapshot_changed; break ;;
        3) return 1 ;;
        *) stateResult=recovery_failed; break ;;
        esac
    done <<<"${activeRows}"
    dockerRealityMonitorSaveState --arg result "${stateResult}" '.result=$result' || return 1
    printf 'REALITY 自动检测结果: %s\n' "${stateResult}"
    [[ "${stateResult}" == healthy || "${stateResult}" == switched ]]
}

dockerRealityMonitorCommand() {
    local action=${1:-status} root current status stateSnapshot enabled=false schedule='{"backend":"none","installed":false,"active":false}'
    local interval
    case "${action}" in
    status|enable|disable|run) [[ "$#" -le 1 ]] || return "${PADM_DOCKER_RC_USAGE}" ;;
    interval) [[ "$#" == 2 ]] && dockerRealityMonitorIntervalValid "$2" || return "${PADM_DOCKER_RC_USAGE}" ;;
    *) return "${PADM_DOCKER_RC_USAGE}" ;;
    esac
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    if [[ "${action}" == run ]]; then
        local PADM_DOCKER_LOCK_TIMEOUT=0
    fi
    dockerLockInstalledDeployment || return $?
    root=$(dockerInstallRoot) || return 1
    status=0
    dockerRealityMonitorEnabled "${root}" || status=$?
    case "${status}" in 0) enabled=true ;; 1) ;; *) return "${PADM_DOCKER_RC_STATE}" ;; esac
    case "${action}" in
    status|enable|run) interval=$(dockerRealityMonitorInterval "${root}") || return "${PADM_DOCKER_RC_STATE}" ;;
    esac
    case "${action}" in
    status)
        stateSnapshot=$(dockerRealityMonitorReadState "${root}/data/reality-targets/monitor.json") || return 1
        if [[ "${enabled}" == true ]]; then
            schedule=$(dockerMaintenanceScheduleApply check reality-monitor) || return 1
        fi
        jq --argjson enabled "${enabled}" --argjson interval "${interval}" --argjson schedule "${schedule}" \
            '. + {enabled:$enabled,interval_minutes:$interval,schedule:$schedule} | .pending=(.pending != "") | del(.pending_at)' <<<"${stateSnapshot}"
        ;;
    enable)
        current=$(dockerSubscriptionSpecFile) &&
            jq -e 'any(.core.protocols[]; .id == 1 or .id == 2 or .id == 26)' "${current}" >/dev/null || {
            dockerError '没有可监控的受管 REALITY 入口'
            return "${PADM_DOCKER_RC_STATE}"
        }
        dockerRealityMonitorChangeSchedule "${root}" enable || return "${PADM_DOCKER_RC_STATE}"
        printf '已启用 REALITY 自动检测与切换，每 %s 分钟检测一次\n' "${interval}"
        ;;
    disable)
        dockerRealityMonitorChangeSchedule "${root}" disable || return "${PADM_DOCKER_RC_STATE}"
        printf '已关闭 REALITY 自动检测与切换\n'
        ;;
    interval)
        dockerRealityMonitorChangeSchedule "${root}" interval "$2" || return "${PADM_DOCKER_RC_STATE}"
        printf 'REALITY 自动巡检间隔已设为 %s 分钟\n' "$2"
        ;;
    run)
        [[ "${enabled}" == true ]] || { printf 'REALITY 自动检测未启用\n'; return 0; }
        if [[ ! -f "${root}/config/spec.json" || ! -f "${root}/deployment.json" ||
            ! -f "${root}/images.env" || ! -f "${root}/compose.json" ]] ||
            ! current=$(dockerSubscriptionSpecFile) ||
            ! dockerManagedSpecMatchesDeployment "${current}" "${root}/deployment.json" "${root}/images.env"; then
            if dockerRealityMonitorRecoverIncomplete "${root}"; then
                printf '已恢复中断前的 Docker REALITY 配置\n'
                return 0
            fi
            dockerError 'REALITY 自动检测无法核验当前受管规格'
            dockerRealityMonitorRecordEnvironmentError "${root}" || true
            return 1
        fi
        DOCKER_SETUP_CANDIDATE=$(mktemp -d "${root}/.reality-monitor.XXXXXX") || return 1
        stateSnapshot="${DOCKER_SETUP_CANDIDATE}/spec.json"
        if ! command -v timeout >/dev/null ||
            ! cp -- "${current}" "${stateSnapshot}" || ! chmod 0600 "${stateSnapshot}"; then
            dockerError 'REALITY 自动检测无法核验当前受管规格'
            dockerRealityMonitorRecordEnvironmentError "${root}" || true
            return 1
        fi
        source "${DOCKER_BUNDLE_SOURCE_ROOT}/docker/lib/reality-targets.sh" && dockerReleaseDeploymentLock || return 1
        dockerRealityTargetAction "${stateSnapshot}" monitor
        ;;
    esac
}
