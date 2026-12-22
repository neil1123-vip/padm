#!/usr/bin/env bash

realityMonitorStateDirectory() {
    padmResolveManagedAbsolutePath "${PADM_REALITY_MONITOR_STATE_DIR:-${PADM_INSTALL_DIR:-/etc/padm}/reality_monitor}"
}

realityMonitorStateFileSafe() {
    local path=$1
    [[ ! -L "${path}" ]] &&
        { [[ ! -e "${path}" ]] || [[ -f "${path}" && "$(stat -c '%a:%h:%u' -- "${path}")" == "600:1:${EUID}" ]]; }
}

realityMonitorStateDirectorySafe() {
    local directory=$1
    [[ ! -L "${directory}" ]] &&
        { [[ ! -e "${directory}" ]] || [[ -d "${directory}" && "$(stat -c '%a:%u' -- "${directory}")" == "700:${EUID}" ]]; }
}

realityMonitorEnabled() {
    local directory=$1
    realityMonitorStateDirectorySafe "${directory}" && realityMonitorStateFileSafe "${directory}/enabled" || return 2
    [[ -e "${directory}/enabled" ]] || return 1
    [[ "$(<"${directory}/enabled")" == 1 ]] || return 2
}

realityMonitorIntervalValid() {
    case "$1" in 5|10|15|30|60) return 0 ;; *) return 1 ;; esac
}

realityMonitorInterval() {
    local directory=$1 interval=5
    realityMonitorStateDirectorySafe "${directory}" && realityMonitorStateFileSafe "${directory}/interval" || return 1
    if [[ -e "${directory}/interval" ]]; then
        interval=$(<"${directory}/interval")
    fi
    realityMonitorIntervalValid "${interval}" && printf '%s\n' "${interval}"
}

realityMonitorStatusLine() {
    local directory interval enabled=0 statusText intervalText=间隔异常
    if ! directory=$(realityMonitorStateDirectory); then
        printf '自动巡检：状态异常\n'
        return
    fi
    realityMonitorEnabled "${directory}" || enabled=$?
    interval=$(realityMonitorInterval "${directory}") || interval=
    case "${enabled}" in
    0) statusText=已开启; [[ -z "${interval}" ]] || intervalText="每 ${interval} 分钟" ;;
    1) statusText=已关闭; [[ -z "${interval}" ]] || intervalText="间隔 ${interval} 分钟" ;;
    *) printf '自动巡检：状态异常\n'; return ;;
    esac
    printf '自动巡检：%s（%s）\n' "${statusText}" "${intervalText}"
}

setRealityMonitorSchedule() (
    local action=$1 requested=${2:-} directory current= next= installed minute installScript stage= status=0
    local policy=enabled value=1 interval enabled=0
    case "${action}" in
    enable|disable) ;;
    interval) realityMonitorIntervalValid "${requested}" || return 1 ;;
    *) return 1 ;;
    esac
    directory=$(realityMonitorStateDirectory) || return 1
    realityMonitorStateDirectorySafe "${directory}" && (umask 077; mkdir -p -- "${directory}") &&
        realityMonitorStateFileSafe "${directory}/lock" || return 1
    umask 077
    exec 9>>"${directory}/lock" && flock -w 5 9 || return 1
    realityMonitorEnabled "${directory}" || enabled=$?
    [[ "${enabled}" != 2 ]] || return 1
    case "${action}" in
    enable) interval=$(realityMonitorInterval "${directory}") || return 1 ;;
    interval)
        realityMonitorStateFileSafe "${directory}/interval" || return 1
        policy=interval value=${requested} interval=${requested}
        ;;
    esac
    if [[ "${action}" != interval || "${enabled}" == 0 ]]; then
        installScript=$(padmResolveManagedAbsolutePath "${PADM_INSTALL_DIR:-/etc/padm}/install.sh") || return 1
        [[ "${installScript}" =~ ^/[A-Za-z0-9_./-]+$ ]] || return 1
        [[ "${action}" == disable || -x "${installScript}" ]] || return 1
        current=$(readUserCrontabContent) || return 1
        next=$(awk -v script="${installScript}" '
          /^#/ || !($6 == script && $7 == "RealityMonitor" && ($8 == "" || $8 == ">/dev/null")) {print}
        ' <<<"${current}") || return 1
        if [[ "${action}" != disable ]]; then
            minute="*/${interval}"
            [[ "${interval}" != 60 ]] || minute=0
            next=${next:+${next}$'\n'}"${minute} * * * * ${installScript} RealityMonitor >/dev/null"
        fi
    fi
    if [[ "${action}" != disable ]]; then
        padmCreateTempPath stage "${directory}/.${policy}.XXXXXX" || return 1
        if ! printf '%s\n' "${value}" >"${stage}"; then
            padmRemoveCleanupPath "${stage}"
            return 1
        fi
    fi
    if [[ "${current}" != "${next}" ]] && ! installUserCrontabContent "${next}"; then
        [[ -z "${stage}" ]] || padmRemoveCleanupPath "${stage}"
        if ! installed=$(readUserCrontabContent) || [[ "${installed}" != "${current}" ]]; then
            installUserCrontabContent "${current}" || printf '恢复原 REALITY 巡检计划失败\n' >&2
        fi
        return 1
    fi
    if [[ "${action}" == disable ]]; then
        rm -f -- "${directory}/${policy}" || status=1
    else
        mv -fT -- "${stage}" "${directory}/${policy}" || status=1
        padmRemoveCleanupPath "${stage}"
    fi
    if (( status != 0 )) && [[ "${current}" != "${next}" ]]; then
        installUserCrontabContent "${current}" || return 1
    fi
    return "${status}"
)

realityMonitorReadState() {
    local file=$1
    realityMonitorStateFileSafe "${file}" || return 1
    if [[ ! -e "${file}" ]]; then
        printf '%s\n' '{"checked_at":0,"refresh_at":0,"switches":[],"pending":"","result":"never"}'
        return 0
    fi
    jq -ces '
      def epoch: type == "number" and . >= 0 and . < 4102444800 and floor == .;
      select(length == 1) | .[0] |
      select((.checked_at | epoch) and (.refresh_at | epoch) and
        (.switches | type == "array" and length <= 2 and all(.[]; epoch)) and
        (.pending == "" or .pending == "publish") and
        (.applying == null or (.pending == "" and (.applying |
          type == "object" and (.backup | type == "string" and test("^\\.rollback\\.[A-Za-z0-9]{6}\\z")) and
          (.indexes | type == "array" and length > 0 and . == unique and
            all(.[]; type == "number" and . >= 0 and . <= 4 and . == floor))))) and
        (.result | type == "string" and test("^[a-z_]{1,32}$")))
    ' "${file}"
}

realityMonitorPublicationReady() {
    local directory state
    directory=$(realityMonitorStateDirectory) && realityMonitorStateDirectorySafe "${directory}" &&
        state=$(realityMonitorReadState "${directory}/state.json") &&
        jq -e '.applying == null' <<<"${state}" >/dev/null
}

realityMonitorSaveState() {
    local next stage
    next=$(jq -ce "$@" <<<"${monitorStatus}") || return 1
    padmCreateTempPath stage "${monitorStateFile%/*}/.state.XXXXXX" || return 1
    if ! printf '%s\n' "${next}" >"${stage}" || ! mv -fT -- "${stage}" "${monitorStateFile}"; then
        padmRemoveCleanupPath "${stage}"
        return 1
    fi
    padmForgetCleanupPath "${stage}"
    monitorStatus=${next}
}

realityMonitorCurrentHealthy() {
    local target=$1 sni=$2 parsed host port status=0
    local -a verify=(-verify_hostname "${sni}")
    parsed=$(parseHostPort "${target}" 443)
    host=${parsed%:*} port=${parsed##*:}
    validateRealityTarget "${host}" "${port}" && padmIsValidHostName "${sni}" || return 2
    [[ ! "${sni}" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || verify=(-verify_ip "${sni}")
    timeout --foreground -k 2 8 openssl s_client -connect "${host}:${port}" -servername "${sni}" \
        "${verify[@]}" -verify_return_error -tls1_3 -brief </dev/null >/dev/null 2>&1 || status=$?
    case "${status}" in
    0) return 0 ;;
    125|126|127|130|143) return 2 ;;
    *) return 1 ;;
    esac
}

realityMonitorReadShard() {
    local index=$1 file=$2
    if (( index < 3 )); then
        jq -ers --argjson index "$((index == 0 ? 1 : 0))" '
          select(length == 1) | .[0].inbounds[$index].streamSettings |
          select(.security == "reality") | .realitySettings |
          [(.target // .dest), .serverNames[0]] |
          select(all(.[]; type == "string" and length > 0)) | @tsv
        ' "${file}"
    else
        jq -ers '
          select(length == 1) | .[0].inbounds[0].tls |
          select(.enabled == true and .reality.enabled == true) |
          [.reality.handshake.server, .reality.handshake.server_port, .server_name] |
          select((.[0] | type == "string" and length > 0) and (.[1] | type == "number" and floor == .) and
            (.[2] | type == "string" and length > 0)) | [(.[0] + ":" + (.[1]|tostring)), .[2]] | @tsv
        ' "${file}"
    fi
}

realityMonitorVerificationDescriptor() {
    local index=$1 file=$2 target=$3 sni=$4 front protocol listen port publicPort= publicKey= privateKey encryption=none
    local configPath="${file%/*}/" coreInstallType=1
    local proofHost proofPort inbound=0
    target=$(parseHostPort "${target}" 443) || return 1
    proofHost=${target%:*} proofPort=${target##*:}
    case "${index}" in
    0) inbound=1; protocol=vision ;;
    1|4) protocol=grpc ;;
    2) protocol=xhttp ;;
    3) protocol=vision ;;
    *) return 1 ;;
    esac
    front=$(jq -er --argjson index "${index}" '.inbounds[0] |
        [(if $index < 3 then .port else .listen_port end),(.listen // "0.0.0.0")] | @tsv' "${file}") || return 1
    IFS=$'\t' read -r port listen <<<"${front}"
    validPortNumber "${port}" || return 1
    if (( index < 3 )); then
        encryption=$(vlessEncryptionForConfig "${file}" "${inbound}") || return 1
        if [[ "${protocol}" != grpc ]]; then
            publicPort=$(realityStreamPublicPortForProtocol "${protocol}") || return 1
        fi
        if [[ -n "${publicPort}" ]]; then
            port=${publicPort} listen=127.0.0.1
        else
            publicPort=$(corePortSubscriptionPort "${port}") || return 1
            [[ "${publicPort}" == "${port}" ]] || listen=127.0.0.1
            port=${publicPort}
        fi
        publicKey=$(jq -er --argjson inbound "${inbound}" '.inbounds[$inbound].streamSettings.realitySettings.publicKey // ""' "${file}") || return 1
    fi
    if [[ -z "${publicKey}" ]]; then
        privateKey=$(jq -er --argjson index "${index}" --argjson inbound "${inbound}" '
          .inbounds[$inbound] | if $index < 3 then .streamSettings.realitySettings.privateKey else .tls.reality.private_key end
        ' "${file}") || return 1
        publicKey=$(realityVerifyX25519PublicKey "${privateKey}") || return 1
    fi
    case "${listen}" in
    ''|0.0.0.0) listen=127.0.0.1 ;;
    ::) listen=::1 ;;
    *)
        if [[ "${listen}" =~ ^[0-9]+(\.[0-9]+){3}$ ]]; then
            padmIsValidHostName "${listen}" || return 1
        else
            padmIsValidIPv6Address "${listen}" || return 1
        fi
        ;;
    esac
    validPortNumber "${port}" && validPortNumber "${proofPort}" || return 1
    jq -e --argjson index "${index}" --argjson inbound "${inbound}" --arg protocol "${protocol}" \
        --arg address "${listen}" --argjson port "$((10#${port}))" --arg sni "${sni}" --arg publicKey "${publicKey}" \
        --arg encryption "${encryption}" --arg proofAddress "${proofHost}" --argjson proofPort "$((10#${proofPort}))" '
      .inbounds[$inbound] as $entry |
      (if $index < 3 then $entry.streamSettings.realitySettings else $entry.tls.reality end) as $identity |
      if $index < 3 then $entry.settings.clients else $entry.users end |
      map(select((.id // .uuid) | type == "string" and length > 0)) | first as $client |
      ($identity.shortIds // $identity.short_id) as $ids |
      (if ($ids | type) == "array" then (($ids | map(select(length > 0)) | first) // $ids[0]) else $ids end) as $shortId |
      {
        address:$address,port:$port,id:($client.id // $client.uuid),flow:($client.flow // ""),
        encryption:$encryption,proofAddress:$proofAddress,proofPort:$proofPort,
        streamSettings: {
          network:(if $protocol == "vision" then "tcp" else $protocol end),security:"reality",
          realitySettings:({serverName:$sni,fingerprint:"chrome",publicKey:$publicKey,shortId:$shortId} +
            if ($identity.mldsa65Verify // "") != "" then {mldsa65Verify:$identity.mldsa65Verify} else {} end)
        }
      } |
      if $protocol == "grpc" then
        .streamSettings.grpcSettings = {serviceName:($entry.streamSettings.grpcSettings.serviceName // $entry.transport.service_name // "grpc")} |
        if ($entry.streamSettings.grpcSettings.multiMode // false) then .streamSettings.grpcSettings.multiMode = true else . end
      elif $protocol == "xhttp" then
        def clientXHTTP:
          if .downloadSettings != null and .xPaddingBytes != null then
            .downloadSettings.xhttpSettings.xPaddingBytes //= .xPaddingBytes
          else . end |
          del(.downloadSettings.realitySettings.privateKey, .downloadSettings.realitySettings.mldsa65Seed,
            .downloadSettings.realitySettings.target, .downloadSettings.realitySettings.dest,
            .downloadSettings.realitySettings.serverNames, .downloadSettings.realitySettings.shortIds);
        .streamSettings.xhttpSettings = (($entry.streamSettings.xhttpSettings // {}) |
          . + {host:(.host // ""),path:(.path // "/"),mode:(.mode // "auto")} |
          if .extra != null then del(.downloadSettings) | .extra |= clientXHTTP else clientXHTTP end)
      else . end
    ' "${file}"
}

realityMonitorVerifyShards() {
    local target=$1 sni=$2 index xray descriptor remaining
    xray=$(realityTargetDetector) || return 1
    for index in "${monitorIndexes[@]}"; do
        remaining=$((monitorRunDeadline - $(date +%s)))
        (( remaining > 0 )) || return 1
        (( remaining <= 15 )) || remaining=15
        descriptor="${monitorBackup}/${index}.client.json"
        realityMonitorVerificationDescriptor "${index}" "${shards[index]}" "${target}" "${sni}" >"${descriptor}" || return 1
        padmRunCancelableCommand --timeout "${remaining}" realityVerifyLocalXray "${xray}" "${descriptor}" "${remaining}" || return 1
    done
}

realityMonitorPublish() {
    local dependency role
    role=$(subscriptionCurrentRoleNormalized) || return 1
    if [[ "${role}" == controlled ]]; then
        for dependency in subscriptionNotifyControllerRefresh subscriptionWireGuardReadState subscriptionControlToken subscriptionRemoteControlRequest; do
            declare -F "${dependency}" >/dev/null || return 1
        done
        subscriptionNotifyControllerRefresh strict
        return
    fi
    for dependency in refreshPublishedSubscriptions showAccounts readNginxSubscribe; do
        declare -F "${dependency}" >/dev/null || return 1
    done
    local SUBSCRIPTION_SYNC_PUBLISHED=false
    refreshSubscriptionsAfterRealityTargetChange
}

realityMonitorStageShards() {
    local target=$1 sni=$2 index
    local PADM_REALITY_XRAY_VISION_CONFIG_FILE="${monitorBackup}/expected/0.json"
    local PADM_REALITY_XRAY_GRPC_CONFIG_FILE="${monitorBackup}/expected/1.json"
    local PADM_REALITY_XRAY_XHTTP_CONFIG_FILE="${monitorBackup}/expected/2.json"
    local PADM_REALITY_SINGBOX_VISION_CONFIG_FILE="${monitorBackup}/expected/3.json"
    local PADM_REALITY_SINGBOX_GRPC_CONFIG_FILE="${monitorBackup}/expected/4.json"
    mkdir -- "${monitorBackup}/expected" || return 1
    for index in "${monitorIndexes[@]}"; do
        cp -- "${monitorWork}/${index}.json" "${monitorBackup}/expected/${index}.json" || return 1
    done
    applyRealityTargetToInstalledConfigs "${target}" "${sni}" "${monitorIndexes[@]}"
}

realityMonitorCheckAppliedShards() {
    local index
    for index in "${monitorIndexes[@]}"; do
        [[ ! -L "${shards[index]}" ]] &&
            cmp -s -- "${shards[index]}" "${monitorBackup}/expected/${index}.json" || return 1
    done
}

realityMonitorRollbackShards() {
    local core index file committedStatus status=0
    [[ "${monitorShardNeedsRollback}" == true ]] || return 0
    monitorShardNeedsRollback=false
    # 信号到达时以本轮预期的落盘状态判断，避免把已经提交的配置回滚。
    if [[ -n "${monitorCommitExpected}" ]] &&
        committedStatus=$(realityMonitorReadState "${monitorStateFile}") && [[ "${committedStatus}" == "${monitorCommitExpected}" ]]; then
        return 0
    fi
    for index in "${monitorAttemptedIndexes[@]}"; do
        file=${shards[index]}
        if [[ ! -L "${file}" ]] && cmp -s -- "${file}" "${monitorBackup}/expected/${index}.json"; then
            restoreManagedFileFromBackup "${monitorBackup}/${index}.json" "${file}" 644 || status=1
        elif [[ -L "${file}" ]] || ! cmp -s -- "${file}" "${monitorWork}/${index}.json"; then
            # 探测期间有其他写入时保留其内容，仍尝试恢复本轮其余分片。
            status=1
        fi
    done
    for core in "${monitorRestartedCores[@]}"; do
        runServiceAction "${core}" restart || status=1
    done
    if (( status == 0 )); then
        monitorStatus=$(realityMonitorReadState "${monitorStateFile}") &&
            realityMonitorSaveState --arg backup "${monitorBackup##*/}" \
                'select(.applying == null or .applying.backup == $backup) | del(.applying)' || status=1
    fi
    if (( status != 0 )); then
        padmForgetCleanupPath "${monitorBackup}"
        printf 'REALITY 巡检回滚失败，备份目录 %s\n' "${monitorBackup}" >&2
    fi
    return "${status}"
}

realityMonitorRestoreInterruptedLocked() {
    local backupName index file manifest= monitorCommitExpected= monitorShardNeedsRollback=true
    local monitorWork monitorBackup
    local -a monitorAttemptedIndexes=() monitorRestartedCores=()
    backupName=$(jq -er '.applying.backup' <<<"${monitorStatus}") &&
        [[ "${backupName}" =~ ^\.rollback\.[A-Za-z0-9]{6}$ ]] || return 1
    monitorBackup="${monitorDirectory}/${backupName}"
    monitorWork=${monitorBackup}
    realityMonitorStateDirectorySafe "${monitorBackup}" && [[ -d "${monitorBackup}" ]] &&
        realityMonitorStateDirectorySafe "${monitorBackup}/expected" && [[ -d "${monitorBackup}/expected" ]] &&
        realityMonitorStateFileSafe "${monitorBackup}/manifest" && [[ -f "${monitorBackup}/manifest" ]] || return 1
    mapfile -t monitorAttemptedIndexes < <(jq -r '.applying.indexes[]' <<<"${monitorStatus}")
    for index in "${monitorAttemptedIndexes[@]}"; do
        for file in "${monitorBackup}/${index}.json" "${monitorBackup}/expected/${index}.json"; do
            [[ -f "${file}" && ! -L "${file}" && "$(stat -c '%h:%u' -- "${file}")" == "1:${EUID}" ]] || return 1
        done
        printf -v manifest '%s%s\t%s\tfile\n' "${manifest}" "${monitorBackup}/${index}.json" "${shards[index]}"
    done
    cmp -s -- "${monitorBackup}/manifest" <(printf '%s' "${manifest}") || return 1
    # 即使磁盘已恢复，掉电仍可能发生在旧核心重启之前。
    for index in "${monitorAttemptedIndexes[@]}"; do
        if (( index < 3 )); then
            [[ " ${monitorRestartedCores[*]} " == *' xray '* ]] || monitorRestartedCores+=(xray)
        else
            [[ " ${monitorRestartedCores[*]} " == *' sing-box '* ]] || monitorRestartedCores+=(sing-box)
        fi
    done
    padmRunRollback realityMonitorRollbackShards &&
        removeManagedPathWithinRootIfPresent "${monitorDirectory}" "${monitorBackup}" &&
        realityMonitorSaveState '.result = "interrupted_recovered"'
}

realityMonitorApplyCandidateLocked() (
    local target=$1 sni=$2 index core switchedAt stage indexes status=0 monitorCommitExpected=
    local -a backups=() cores=() monitorRestartedCores=() monitorAttemptedIndexes=()
    local -A affectedCores=()
    monitorBackup= monitorShardNeedsRollback=false
    for index in "${monitorIndexes[@]}"; do
        core=xray
        (( index < 3 )) || core=sing-box
        if [[ -z "${affectedCores[${core}]:-}" ]]; then
            serviceRunning "${core}" || return 2
            affectedCores["${core}"]=1
            cores+=("${core}")
        fi
        [[ ! -L "${shards[index]}" ]] && cmp -s -- "${shards[index]}" "${monitorWork}/${index}.json" || return 2
        backups+=("${index}.json" "${shards[index]}")
    done
    padmCreateTempPath monitorBackup -d "${monitorDirectory}/.rollback.XXXXXX" || return 4
    padmWriteManagedFileBackupManifest "${monitorBackup}" "${backups[@]}" &&
        realityMonitorStageShards "${target}" "${sni}" || {
        padmRemoveCleanupPath "${monitorBackup}"
        return 4
    }
    for index in "${monitorIndexes[@]}"; do
        if [[ -L "${shards[index]}" ]] || ! cmp -s -- "${shards[index]}" "${monitorWork}/${index}.json" ||
            ! cmp -s -- "${monitorBackup}/${index}.json" "${monitorWork}/${index}.json"; then
            padmRemoveCleanupPath "${monitorBackup}"
            return 2
        fi
    done
    padmRegisterExitRollback realityMonitorRollbackShards
    monitorShardNeedsRollback=true
    # 在任何活动分片写入前登记私有备份，进程无法执行退出处理时由下一轮恢复。
    if ! indexes=$(printf '%s\n' "${monitorIndexes[@]}" | jq -cs '.') ||
        ! realityMonitorSaveState --arg backup "${monitorBackup##*/}" --argjson indexes "${indexes}" \
            '.applying = {backup:$backup,indexes:$indexes}'; then
        return 4
    fi
    for index in "${monitorIndexes[@]}"; do
        if ! padmCreateTempFileForTarget stage "${shards[index]}" padm-reality-monitor ||
            ! cp -- "${monitorBackup}/expected/${index}.json" "${stage}"; then
            status=4
            break
        fi
        if [[ -L "${shards[index]}" ]] || ! cmp -s -- "${shards[index]}" "${monitorWork}/${index}.json"; then
            status=2
            break
        fi
        monitorAttemptedIndexes+=("${index}")
        commitGeneratedJsonFile "${stage}" "${shards[index]}" || { status=4; break; }
    done
    if (( status == 0 )) && validateRealityTargetConfigAfterChange "${cores[@]}"; then
        for core in "${cores[@]}"; do
            monitorRestartedCores+=("${core}")
            runServiceAction "${core}" restart || { status=1; break; }
        done
        if (( status == 0 )) && realityMonitorCheckAppliedShards &&
            realityMonitorVerifyShards "${target}" "${sni}" && realityMonitorCheckAppliedShards; then
            switchedAt=$(date +%s)
            if monitorCommitExpected=$(jq -ce --argjson now "${switchedAt}" '
                .switches |= (map(select($now - . < 3600)) + [$now]) |
                .pending = "publish" | .result = "publish_pending" | del(.applying)
            ' <<<"${monitorStatus}") && realityMonitorSaveState --argjson committed "${monitorCommitExpected}" '$committed'; then
                monitorShardNeedsRollback=false
                padmRemoveCleanupPath "${monitorBackup}"
                return 0
            fi
            status=4
        fi
    fi
    padmRunRollback realityMonitorRollbackShards || return 4
    padmRemoveCleanupPath "${monitorBackup}"
    (( status != 2 )) || return 2
    (( status != 4 )) || return 4
    return 1
)

realityMonitorApplyCandidate() (
    local SUBSCRIPTION_GROUPS_LOCK_SKIPPED=false
    PADM_SUBSCRIPTION_GROUPS_LOCK_TIMEOUT=0 PADM_SUBSCRIPTION_GROUPS_LOCK_SKIP_BUSY=true \
        subscriptionGroupsWithLock realityMonitorApplyCandidateLocked "$@" || return $?
    [[ "${SUBSCRIPTION_GROUPS_LOCK_SKIPPED}" != true ]] || return 2
    # 主控通知可能同步回调本机，提交后先释放本机订阅锁。
    if monitorStatus=$(realityMonitorReadState "${monitorStateFile}") && realityMonitorPublish; then
        realityMonitorSaveState '.pending = "" | .result = "switched"' && return 0
    fi
    return 3
)

realityMonitorRefreshLibrary() {
    local file scope=library_only candidatesFile
    candidatesFile=$(realityTargetManagedCandidatesFile 2>/dev/null) || candidatesFile=
    local PADM_REALITY_TARGET_RESULTS_FILE="${monitorWork}/refreshed.tsv"
    local PADM_REALITY_TARGET_CANDIDATES_FILE=
    local PADM_REALITY_SECONDARY_JOBS PADM_REALITY_GEO_JOBS
    PADM_REALITY_SECONDARY_JOBS=$(realityTargetBoundedJobs "${PADM_REALITY_MONITOR_JOBS:-}" 2 4)
    PADM_REALITY_GEO_JOBS=${PADM_REALITY_SECONDARY_JOBS}
    file=${monitorLibrary}
    if [[ -f "${file}" ]]; then
        cp -- "${file}" "${monitorWork}/original.tsv" &&
            cp -- "${monitorWork}/original.tsv" "${PADM_REALITY_TARGET_RESULTS_FILE}" || return 1
    fi
    if [[ ! -s "${PADM_REALITY_TARGET_RESULTS_FILE}" ]]; then
        scope=recommended_only
        if [[ -n "${candidatesFile}" && -f "${candidatesFile}" ]]; then
            PADM_REALITY_TARGET_CANDIDATES_FILE="${monitorWork}/candidates.txt"
            cp -- "${candidatesFile}" "${PADM_REALITY_TARGET_CANDIDATES_FILE}" || return 1
        fi
    fi
    realityMonitorWithinBudget scanLocalAsnRealityTargets "${scope}" >/dev/null || return 1
    if [[ -f "${monitorWork}/original.tsv" ]]; then
        cmp -s -- "${monitorWork}/original.tsv" "${file}" || return 1
    else
        [[ ! -e "${file}" ]] || return 1
    fi
    [[ -f "${PADM_REALITY_TARGET_RESULTS_FILE}" ]] || return 1
    commitGeneratedFile "${PADM_REALITY_TARGET_RESULTS_FILE}" "${file}" 644
}

runRealityMonitor() (
    local mode=${1:-} monitorDirectory monitorStateFile monitorStatus monitorWork monitorLibrary
    local SUBSCRIPTION_GROUPS_LOCK_SKIPPED=false
    local monitorIndex monitorShard monitorSnapshot monitorCore realityMonitorRefreshedAt=0
    local now pair target sni status older refreshAt=0 refreshed=false result=healthy
    local -A groups=()
    local -a pairs=() monitorIndexes=()
    local -a shards=("$(realityXrayVisionConfigPath)" "$(realityXrayGrpcConfigPath)" "$(realityXrayXhttpConfigPath)"
        "$(realitySingBoxVisionConfigPath)" "$(realitySingBoxGrpcConfigPath)")
    monitorDirectory=$(realityMonitorStateDirectory) || return 1
    status=0
    realityMonitorEnabled "${monitorDirectory}" || status=$?
    case "${status}" in 1) [[ -d "${monitorDirectory}" ]] || return 0 ;; 0) ;; *) return 1 ;; esac
    realityMonitorStateFileSafe "${monitorDirectory}/lock" || return 1
    umask 077
    exec 9>>"${monitorDirectory}/lock" || return 1
    if ! flock -n 9; then
        [[ "${mode}" != recover_only ]]
        return
    fi
    monitorStateFile="${monitorDirectory}/state.json"
    monitorStatus=$(realityMonitorReadState "${monitorStateFile}") || return 1
    if jq -e '.applying != null' <<<"${monitorStatus}" >/dev/null; then
        PADM_SUBSCRIPTION_GROUPS_LOCK_TIMEOUT=0 PADM_SUBSCRIPTION_GROUPS_LOCK_SKIP_BUSY=true \
            subscriptionGroupsWithLock realityMonitorRestoreInterruptedLocked || return 1
        [[ "${SUBSCRIPTION_GROUPS_LOCK_SKIPPED}" != true ]] || return 1
        monitorStatus=$(realityMonitorReadState "${monitorStateFile}") || return 1
    fi
    [[ "${mode}" != recover_only ]] || return 0
    realityMonitorEnabled "${monitorDirectory}" || return 0
    now=$(date +%s)
    local monitorRunDeadline=$((now + 180)) realityMonitorDeadline=$((now + 180))
    realityMonitorSaveState --argjson now "${now}" '.checked_at = $now' || return 1
    if [[ "$(jq -r '.pending' <<<"${monitorStatus}")" == publish ]]; then
        if realityMonitorPublish; then
            realityMonitorSaveState '.pending = "" | .result = "publish_recovered"'
            return
        fi
        return 1
    fi
    if ! command -v timeout >/dev/null || ! command -v openssl >/dev/null ||
        ! command -v curl >/dev/null || ! realityTargetDetector >/dev/null; then
        realityMonitorSaveState '.result = "missing_tools"'
        return 1
    fi
    monitorLibrary=$(realityTargetManagedResultsFile) || return 1
    padmCreateTempPath monitorWork -d "${monitorDirectory}/.work.XXXXXX" || return 1
    for monitorIndex in "${!shards[@]}"; do
        monitorShard=${shards[monitorIndex]}
        [[ -e "${monitorShard}" || -L "${monitorShard}" ]] || continue
        monitorCore=xray
        (( monitorIndex < 3 )) || monitorCore=sing-box
        monitorSnapshot="${monitorWork}/${monitorIndex}.json"
        if [[ -L "${monitorShard}" || ! -f "${monitorShard}" ]] || ! serviceRunning "${monitorCore}" ||
            ! cp -- "${monitorShard}" "${monitorSnapshot}" || ! pair=$(realityMonitorReadShard "${monitorIndex}" "${monitorSnapshot}"); then
            [[ "${result}" != healthy ]] || result=unavailable
            continue
        fi
        [[ -n "${groups[${pair}]:-}" ]] || pairs+=("${pair}")
        groups["${pair}"]+="${monitorIndex} "
    done
    (( ${#pairs[@]} > 0 )) || result=unavailable
    for pair in "${pairs[@]}"; do
        now=$(date +%s)
        if (( now + 8 >= monitorRunDeadline )); then
            result=budget_exhausted
            break
        fi
        IFS=$'\t' read -r target sni <<<"${pair}"
        status=0
        realityMonitorCurrentHealthy "${target}" "${sni}" || status=$?
        case "${status}" in
        0) continue ;;
        1|124|137) ;;
        *) [[ "${result}" != healthy ]] || result=unavailable; continue ;;
        esac
        read -r -a monitorIndexes <<<"${groups[${pair}]}"
        now=$(date +%s)
        older=$(jq -r 'if (.switches | length) == 2 then (.switches | min) else 0 end' <<<"${monitorStatus}")
        if ! realityMonitorSwitchAllowed "${now}" "${older}"; then
            result=rate_limited
            continue
        fi
        if (( now >= monitorRunDeadline )); then
            result=budget_exhausted
            break
        fi
        status=0
        if [[ "${refreshed}" != true ]]; then
            realityMonitorDeadline=$((now + 55))
            (( realityMonitorDeadline <= monitorRunDeadline )) || realityMonitorDeadline=${monitorRunDeadline}
        fi
        realityMonitorTryCandidates "${target}" "${sni}" realityMonitorApplyCandidate || status=$?
        case "${status}" in 130|137|143) return "${status}" ;; esac
        monitorStatus=$(realityMonitorReadState "${monitorStateFile}") || return 1
        realityMonitorDeadline=${monitorRunDeadline}
        if (( status == 1 )) && [[ "${refreshed}" != true ]]; then
            refreshed=true
            refreshAt=$(date +%s)
            if (( refreshAt + 25 < monitorRunDeadline )) &&
                realityMonitorRefreshDue "${refreshAt}" "$(jq -r '.refresh_at' <<<"${monitorStatus}")"; then
                realityMonitorSaveState --argjson now "${refreshAt}" '.refresh_at = $now' || return 1
                realityMonitorDeadline=$((monitorRunDeadline - 25))
                if realityMonitorRefreshLibrary; then
                    realityMonitorRefreshedAt=${refreshAt}
                    realityMonitorDeadline=${monitorRunDeadline}
                    status=0
                    realityMonitorTryCandidates "${target}" "${sni}" realityMonitorApplyCandidate || status=$?
                    case "${status}" in 130|137|143) return "${status}" ;; esac
                    monitorStatus=$(realityMonitorReadState "${monitorStateFile}") || return 1
                else
                    result=refresh_failed
                fi
                realityMonitorDeadline=${monitorRunDeadline}
            fi
        fi
        case "${status}" in
        0)
            [[ "${result}" != healthy ]] || result=switched
            ;;
        1) [[ "${result}" == refresh_failed ]] || result=no_candidate ;;
        2) result=stale_config ;;
        3) return 1 ;;
        *) result=recovery_failed; break ;;
        esac
    done
    realityMonitorSaveState --arg result "${result}" '.result = $result' || return 1
    [[ "${result}" == healthy || "${result}" == switched ]]
)

showRealityMonitorMenu() {
    local directory enabled=false applying=false status=0 choice state checked result interval
    local -a intervals=(5 10 15 30 60)
    directory=$(realityMonitorStateDirectory) || return 1
    realityMonitorEnabled "${directory}" || status=$?
    case "${status}" in 0) enabled=true ;; 1) ;; *) errorCard "REALITY 巡检状态文件异常"; return 1 ;; esac
    state=$(realityMonitorReadState "${directory}/state.json") || { errorCard "REALITY 巡检结果读取失败"; return 1; }
    if jq -e '.applying != null' <<<"${state}" >/dev/null; then applying=true; fi
    checked=$(jq -r 'if .checked_at > 0 then (.checked_at | strftime("%Y-%m-%d %H:%M:%S UTC")) else "尚未检查" end' <<<"${state}")
    case "$(jq -r '.result' <<<"${state}")" in
    never) result="暂无结果" ;;
    healthy) result="当前目标正常" ;;
    switched) result="已自动切换" ;;
    publish_pending) result="待发布订阅，已暂停换站" ;;
    publish_recovered) result="已补发订阅" ;;
    interrupted_recovered) result="已恢复中断前的配置" ;;
    no_candidate) result="暂无可用备用目标" ;;
    refresh_failed) result="目标库刷新失败" ;;
    rate_limited) result="已达到每小时切换上限" ;;
    budget_exhausted) result="本轮检测超时" ;;
    stale_config) result="检测期间配置已变更" ;;
    unavailable|missing_tools) result="配置、核心或检测工具不可用" ;;
    *) result="自动恢复失败" ;;
    esac
    echoContent title "\n┌─ REALITY 自动巡检 ───────────────────────────────"
    menuLine "$(realityMonitorStatusLine)"
    if [[ "${enabled}" == true ]]; then
        menuItem 1 "关闭自动巡检" "移除计划任务"
    else
        menuItem 1 "启用自动巡检" "目标失效时优先用现有目标库，恢复失败再刷新"
    fi
    if [[ "${applying}" == true ]]; then
        menuItem 2 "恢复未完成切换" "使用本轮备份恢复旧配置"
    fi
    menuItem 3 "设置巡检间隔"
    menuLine "切换时优先保留当前 SNI，必要时更新 SNI 和订阅"
    menuLine "最近检查：${checked} | ${result}"
    menuReturnItem 0 "返回目标站管理"
    menuClose
    menuReadChoice reality_monitor "请选择：" choice true || return 0
    if [[ "${choice}" == 2 && "${applying}" == true ]]; then
        runRealityMonitor recover_only || { errorCard "恢复未完成切换失败"; return 1; }
        successCard "已恢复中断前的配置"
        return 0
    fi
    if [[ "${choice}" == 3 ]]; then
        local index
        echoContent title "\n┌─ 设置 REALITY 巡检间隔 ───────────────────────────"
        for index in "${!intervals[@]}"; do
            menuItem "$((index + 1))" "${intervals[index]} 分钟"
        done
        menuReturnItem 0 "返回目标站管理"
        menuClose
        menuReadChoice reality_monitor_interval "请选择巡检间隔：" choice true || return 0
        case "${choice}" in
        0) return 0 ;;
        1|2|3|4|5) interval=${intervals[choice-1]} ;;
        *) errorCard "巡检间隔选择错误"; return 1 ;;
        esac
        setRealityMonitorSchedule interval "${interval}" || { errorCard "设置 REALITY 巡检间隔失败"; return 1; }
        successCard "已将 REALITY 巡检间隔设为 ${interval} 分钟"
        return 0
    fi
    [[ "${choice}" == 1 ]] || return 0
    if [[ "${enabled}" == true ]]; then
        setRealityMonitorSchedule disable || { errorCard "关闭 REALITY 巡检失败"; return 1; }
        successCard "已关闭 REALITY 自动巡检"
    else
        setRealityMonitorSchedule enable || { errorCard "启用 REALITY 巡检失败"; return 1; }
        successCard "已启用 REALITY 自动巡检"
    fi
}
