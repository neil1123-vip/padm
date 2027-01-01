#!/usr/bin/env bash

writeRealityMonitorXrayFixture() {
    local configFile=$1 target=$2 sni=$3 tag=$4
    jq -n --arg target "${target}" --arg sni "${sni}" --arg tag "${tag}" '{
        inbounds: [{tag:"forward", protocol:"dokodemo-door"}, {
            tag:$tag, protocol:"vless", port:443, settings:{clients:[{id:"00000000-0000-4000-8000-000000000001"}]},
            streamSettings: {security:"reality", realitySettings: {
                target:$target, serverNames:[$sni], privateKey:"fixture-private", shortIds:["1234"]
            }}
        }]
    }' >"${configFile}"
}

writeRealityMonitorSingBoxFixture() {
    local configFile=$1 host=$2 sni=$3 tag=$4
    jq -n --arg host "${host}" --arg sni "${sni}" --arg tag "${tag}" '{
        inbounds:[{tag:$tag, type:"vless", listen_port:443, users:[{uuid:"00000000-0000-4000-8000-000000000001"}], tls:{
            enabled:true, server_name:$sni, reality:{enabled:true, private_key:"fixture-private", short_id:["1234"],
                handshake:{server:$host, server_port:443}}
        }}]
    }' >"${configFile}"
}

writeRealityMonitorCandidateFixture() {
    local target=$1 sni=$2 score=${3:-A} risk=${4:-no}
    formatRealityTargetResultLine "${target}" "${sni}" 'Monitor fixture' 'test' "${risk}" '192.0.2.41' "${5:-AS64501}" \
        'Fixture Network' 'unknown' "${score}" 'yes' '4096' 'yes' "${7:-1}" 'TLS fixture' 'Unknown' "${8:-unknown}" "${6:-unknown}"
}

runRealityMonitorCurrentProbeRegression() (
    local probeLog="${TMP_DIR}/reality-monitor-current-probe" handshakeStatus=0
    timeout() {
        printf '%s\n' "$*" >>"${probeLog}"
        return "${handshakeStatus}"
    }

    realityMonitorCurrentHealthy current.example.com:8443 monitor-sni.example.com || return 1
    grep -Eq '^--foreground -k [0-9]+ [0-9]+ openssl s_client -connect current\.example\.com:8443 -servername monitor-sni\.example\.com .*' \
        "${probeLog}" || return 1
    grep -Fq -- '-verify_hostname monitor-sni.example.com -verify_return_error -tls1_3' "${probeLog}" || return 1

    handshakeStatus=1
    regressionExpectStatus 1 realityMonitorCurrentHealthy current.example.com:8443 monitor-sni.example.com || return 1
    regressionExpectStatus 2 realityMonitorCurrentHealthy current.example.com:65536 monitor-sni.example.com || return 1
    [[ "$(wc -l <"${probeLog}")" -eq 2 ]] || return 1
)

runRealityMonitorCandidatesRegression() (
    local fixtureRoot="${TMP_DIR}/reality-monitor-candidates"
    local events="${fixtureRoot}/events" city='test city, test region, test country' index refreshedAt
    mkdir -p "${fixtureRoot}" || return 1
    export PADM_REALITY_TARGET_RESULTS_FILE="${fixtureRoot}/results.tsv"
    export PADM_REALITY_TARGET_SCAN_FILE="${PADM_REALITY_TARGET_RESULTS_FILE}"
    export PADM_REALITY_TARGET_BLOCKED_FILE="${fixtureRoot}/blocked.tsv"
    unset realityMonitorDeadline
    {
        writeRealityMonitorCandidateFixture distant.example.com:443 distant.example.com | cut -f1-16
        writeRealityMonitorCandidateFixture city.example.com:443 city.example.com A no AS64501 "${city}"
        writeRealityMonitorCandidateFixture asn.example.com:443 asn.example.com A no AS64500
        writeRealityMonitorCandidateFixture expired.example.com:443 expired.example.com A no AS64500 "${city}" 1 1
        writeRealityMonitorCandidateFixture both.example.com:443 recorded.example.com A no AS64500 "${city}"
        writeRealityMonitorCandidateFixture both.example.com:443 recorded.example.com A no AS64500 "${city}"
        writeRealityMonitorCandidateFixture blocked.example.com:443 blocked.example.com A unknown AS64500 "${city}"
    } >"${PADM_REALITY_TARGET_RESULTS_FILE}" || return 1

    currentRealityNetworkProfile() { printf '203.0.113.10\tAS64500\tFixture Network\n'; }
    currentRealityTargetCity() { [[ "$1" == 203.0.113.10 ]] && printf '%s\n' "${city}"; }
    realityTargetDetector() { printf 'fixture-detector\n'; }
    probeRealityTargetEndpoint() {
        local score=B
        printf '%s\t%s\n' "$2" "$3" >>"${events}"
        [[ "$2" != both.example.com:443 || "$3" != recorded.example.com ]] || score=A
        printf 'no\t192.0.2.41\tAS64500\tFixture Network\t%s\tyes\t4096\tyes\tTLS fixture\n' "${score}"
    }
    applyRealityMonitorFixtureCandidate() { printf 'apply\t%s\t%s\n' "$1" "$2" >>"${events}"; }

    realityMonitorTryCandidates old.example.com:443 old-sni.example.com applyRealityMonitorFixtureCandidate || return 1
    diff -u - "${events}" <<'EOF' || return 1
both.example.com:443	old-sni.example.com
asn.example.com:443	old-sni.example.com
city.example.com:443	old-sni.example.com
distant.example.com:443	old-sni.example.com
both.example.com:443	recorded.example.com
apply	both.example.com:443	recorded.example.com
EOF

    for ((index = 1; index <= 14; index++)); do
        writeRealityMonitorCandidateFixture "distant-${index}.example.com:443" "distant-${index}.example.com" || return 1
    done >>"${PADM_REALITY_TARGET_RESULTS_FILE}"
    : >"${events}"
    realityMonitorTryCandidates old.example.com:443 old-sni.example.com applyRealityMonitorFixtureCandidate || return 1
    grep -Fxq $'apply\tboth.example.com:443\trecorded.example.com' "${events}" || return 1
    [[ "$(grep -c $'\told-sni.example.com$' "${events}")" -lt 18 ]] || return 1

    refreshedAt=$(date +%s) || return 1
    # 共享候选流程读取当前巡检的成功刷新时间。
    # shellcheck disable=SC2034
    local realityMonitorRefreshedAt=${refreshedAt}
    writeRealityMonitorCandidateFixture fresh.example.com:443 recorded.example.com A no AS64500 "${city}" "${refreshedAt}" \
        >"${PADM_REALITY_TARGET_RESULTS_FILE}" || return 1
    : >"${events}"
    realityMonitorTryCandidates old.example.com:443 old-sni.example.com applyRealityMonitorFixtureCandidate || return 1
    [[ "$(<"${events}")" == $'fresh.example.com:443\told-sni.example.com\napply\tfresh.example.com:443\trecorded.example.com' ]] || return 1
)

runRealityMonitorRecoveryRegression() (
    local scenario=$1
    local fixtureRoot="${TMP_DIR}/reality-monitor-${scenario}"
    local events="${fixtureRoot}/events" configFile="${fixtureRoot}/vision.json"
    local originalTarget=previous.example.com:443 originalSni=previous-sni.example.com
    local savedTarget=saved.example.com:8443 savedSni=saved-sni.example.com
    local freshTarget=fresh.example.com:9443 freshSni=fresh-sni.example.com
    local cfgBefore libraryBefore otherCfgBefore expectedTarget expectedSni eventSequence monitorStatus=0
    local stateFile="${fixtureRoot}/state/state.json" now lockFd publishReady=false
    local accountReads="${fixtureRoot}/account-reads" readerStatus="${fixtureRoot}/reader-status"
    local runningTarget="${fixtureRoot}/running-target" retainedBackup backupManifest readerPid attempt blockedStatus=0
    mkdir -p "${fixtureRoot}" && mkdir -m 700 "${fixtureRoot}/state" || return 1
    export PADM_REALITY_MONITOR_STATE_DIR="${fixtureRoot}/state"
    export PADM_SUBSCRIPTION_GROUPS_DIR="${fixtureRoot}/subscription-groups"
    export PADM_REALITY_TARGET_RESULTS_FILE="${fixtureRoot}/results.tsv"
    export PADM_REALITY_TARGET_SCAN_FILE="${PADM_REALITY_TARGET_RESULTS_FILE}"
    export PADM_REALITY_TARGET_BLOCKED_FILE="${fixtureRoot}/blocked.tsv"
    export PADM_REALITY_XRAY_VISION_CONFIG_FILE="${fixtureRoot}/missing-xray-vision.json"
    export PADM_REALITY_XRAY_GRPC_CONFIG_FILE="${fixtureRoot}/missing-xray-grpc.json"
    export PADM_REALITY_XRAY_XHTTP_CONFIG_FILE="${fixtureRoot}/missing-xray-xhttp.json"
    export PADM_REALITY_SINGBOX_VISION_CONFIG_FILE="${configFile}"
    export PADM_REALITY_SINGBOX_GRPC_CONFIG_FILE="${fixtureRoot}/missing-sing-box-grpc.json"
    printf '1\n' >"${PADM_REALITY_MONITOR_STATE_DIR}/enabled"
    chmod 600 "${PADM_REALITY_MONITOR_STATE_DIR}/enabled" || return 1

    writeRealityMonitorSingBoxFixture "${configFile}" "${originalTarget%:*}" "${originalSni}" vision || return 1
    writeRealityMonitorCandidateFixture "${savedTarget}" "${savedSni}" >"${PADM_REALITY_TARGET_RESULTS_FILE}" || return 1
    if [[ "${scenario}" == multi-entry ]]; then
        writeRealityMonitorSingBoxFixture "${PADM_REALITY_SINGBOX_GRPC_CONFIG_FILE}" "${originalTarget%:*}" "${originalSni}" grpc || return 1
        writeRealityMonitorXrayFixture "${PADM_REALITY_XRAY_VISION_CONFIG_FILE}" 'healthy.example.com:443' 'healthy-sni.example.com' vision || return 1
        otherCfgBefore=$(<"${PADM_REALITY_XRAY_VISION_CONFIG_FILE}")
    fi
    cfgBefore=$(<"${configFile}")
    libraryBefore=$(<"${PADM_REALITY_TARGET_RESULTS_FILE}")
    printf '%s\n' "${originalTarget%:*}" >"${runningTarget}"
    : >"${events}"
    now=$(date +%s) || return 1
    case "${scenario}" in
    refresh-cooldown|witness-rollback)
        jq -n --argjson now "${now}" '{checked_at:0,refresh_at:($now - 30),switches:[],pending:"",result:"fixture"}' >"${stateFile}" || return 1
        ;;
    switch-limit)
        jq -n --argjson now "${now}" '{checked_at:0,refresh_at:0,switches:[($now - 100),($now - 50)],pending:"",result:"fixture"}' >"${stateFile}" || return 1
        ;;
    switch-window-expired)
        jq -n --argjson now "${now}" '{checked_at:0,refresh_at:0,switches:[($now - 3800),($now - 3700)],pending:"",result:"fixture"}' >"${stateFile}" || return 1
        ;;
    esac
    if [[ -e "${stateFile}" ]]; then
        chmod 600 "${stateFile}" || return 1
    fi
    if [[ "${scenario}" == commit-signal ]]; then
        local saveStateDefinition
        saveStateDefinition=$(declare -f realityMonitorSaveState) || return 1
        eval "${saveStateDefinition/realityMonitorSaveState/realityMonitorFixtureSaveState}"
        realityMonitorSaveState() {
            realityMonitorFixtureSaveState "$@" || return 1
            if [[ "${!#}" == '$committed' ]]; then
                printf 'commit-signal\n' >>"${events}"
                kill -TERM "${BASHPID}"
            fi
        }
    fi

    realityMonitorCurrentHealthy() {
        printf 'current\t%s\t%s\n' "$1" "$2" >>"${events}"
        if [[ "${scenario}" == multi-entry && "$1" == healthy.example.com:443 && "$2" == healthy-sni.example.com ]]; then
            return 0
        fi
        [[ "$1" == "${originalTarget}" && "$2" == "${originalSni}" ]] || return 2
        case "${scenario}" in
        healthy) return 0 ;;
        probe-unavailable) return 2 ;;
        *) return 1 ;;
        esac
    }
    realityTargetDetector() {
        [[ "${scenario}" != detector-missing ]] || return 1
        printf 'fixture-detector\n'
    }
    serviceRunning() { [[ "$1" == sing-box || "$1" == xray ]]; }
    currentRealityNetworkProfile() {
        case "${scenario}" in healthy|detector-missing) printf 'unexpected-profile\n' >>"${events}" ;; esac
        printf '203.0.113.10\tAS64500\tFixture Network\n'
    }
    currentRealityTargetCity() {
        case "${scenario}" in healthy|detector-missing) printf 'unexpected-city\n' >>"${events}" ;; esac
        return 1
    }
    lookupRealityTargetAsn() { printf 'unexpected-asn\n' >>"${events}"; return 1; }
    lookupRealityTargetLocation() { printf 'unexpected-location\n' >>"${events}"; return 1; }
    probeRealityTargetEndpoint() {
        local probeRisk=no probeGrade=A
        printf 'probe\t%s\t%s\n' "$2" "$3" >>"${events}"
        [[ "$1" == fixture-detector ]] || return 1
        case "$2" in
        "${savedTarget}")
            case "${scenario}" in
            refresh-after-probe|refresh-recorded|refresh-cooldown) probeGrade=B ;;
            failed-refresh) probeRisk=unknown ;;
            pending-subscriptions|pending-controller|unreadable-role|publication-lock)
                [[ "$3" == "${savedSni}" ]] || probeGrade=B
                ;;
            snapshot-conflict)
                writeRealityMonitorSingBoxFixture "${configFile}" 'manual.example.com' 'manual-sni.example.com' vision || return 1
                ;;
            esac
            if [[ "${scenario}" == @(refresh-after-apply|reload-rollback) && "$3" == "${savedSni}" ]]; then
                probeGrade=B
            fi
            ;;
        "${freshTarget}")
            if [[ "${scenario}" == refresh-recorded && "$3" != "${freshSni}" ]]; then
                probeGrade=B
            fi
            ;;
        *) return 1 ;;
        esac
        printf '%s\t192.0.2.41\tAS64501\tFixture Network\t%s\tyes\t4096\tyes\tTLS fixture\n' "${probeRisk}" "${probeGrade}"
    }
    scanLocalAsnRealityTargets() {
        printf 'refresh\t%s\n' "$1" >>"${events}"
        [[ "$1" == library_only ]] || return 1
        local checkedAt
        checkedAt=$(date +%s) || return 1
        writeRealityMonitorCandidateFixture "${freshTarget}" "${freshSni}" A no AS64500 unknown "${checkedAt}" \
            >"${PADM_REALITY_TARGET_RESULTS_FILE}" || return 1
        [[ "${scenario}" != failed-refresh && "${scenario}" != reload-rollback ]]
    }
    validateRealityTargetConfigAfterChange() {
        local host
        host=$(jq -er '.inbounds[0].tls.reality.handshake.server' "${configFile}") || return 1
        printf 'validate\t%s\n' "${host}" >>"${events}"
        [[ "${scenario}" != refresh-after-apply || "${host}" != "${savedTarget%:*}" ]]
    }
    runServiceAction() {
        local host
        printf 'service\t%s\t%s\n' "$1" "$2" >>"${events}"
        [[ "$1" == sing-box && "$2" == restart ]] || return 1
        host=$(jq -er '.inbounds[0].tls.reality.handshake.server' "${configFile}") || return 1
        if [[ "${scenario}" == reload-rollback ]]; then
            printf 'service-config\t%s\n' "${host}" >>"${events}"
            [[ "${host}" == "${originalTarget%:*}" ]] || return 1
        elif [[ "${scenario}" == kill-recover ]]; then
            printf 'service-config\t%s\n' "${host}" >>"${events}"
        fi
        printf '%s\n' "${host}" >"${runningTarget}"
    }
    realityMonitorVerifyShards() {
        local readerPid
        case "${scenario}" in
        witness-rollback)
            printf 'verify\t%s\t%s\n' "$1" "$2" >>"${events}"
            return 1
            ;;
        publication-lock)
            jq -e --arg sni "${savedSni}" '.inbounds[0].tls.server_name == $sni' "${configFile}" >/dev/null || return 1
            # 新进程通过生产读取入口检查锁和持久状态，不沿用调用方的锁标记。
            (
                unset SUBSCRIPTION_GROUPS_LOCK_HELD
                local PADM_SUBSCRIPTION_GROUPS_LOCK_TIMEOUT=0
                statusCard() { printf '%s\n' "$1" >>"${readerStatus}"; }
                regressionExpectStatus 1 showAccounts && regressionExpectStatus 1 readPublishedSubscriptionLinks list
            ) &
            readerPid=$!
            wait "${readerPid}" || return 1
            grep -Fxq '订阅正在同步或修改' "${readerStatus}" && [[ ! -s "${accountReads}" ]] || return 1
            ! grep -Fxq list-entered "${readerStatus}" || return 1
            printf 'reader-blocked\n' >>"${events}"
            ;;
        kill-recover)
            printf 'verify-kill\n' >>"${events}"
            kill -KILL "${BASHPID}"
            ;;
        esac
    }
    refreshSubscriptionsAfterRealityTargetChange() {
        if [[ "${scenario}" == publication-lock ]]; then
            (unset SUBSCRIPTION_GROUPS_LOCK_HELD; showAccounts >/dev/null) || return 1
        fi
        printf 'subscriptions\n' >>"${events}"
        [[ "${scenario}" != pending-subscriptions ]]
    }
    subscriptionCurrentRoleNormalized() {
        case "${scenario}" in
        pending-controller) printf 'controlled\n' ;;
        unreadable-role)
            [[ "${publishReady}" == true ]] || return 1
            printf 'uninitialized\n'
            ;;
        *) printf 'uninitialized\n' ;;
        esac
    }
    subscriptionWireGuardReadState() { printf '%s\n' '{"peers":[{"id":"main","enabled":true,"address":"192.0.2.55/32"}]}'; }
    subscriptionControlToken() { printf 'fixture-token\n'; }
    subscriptionRemoteControlRequest() {
        [[ "$2" == refresh && "$3" == '{}' ]] || return 1
        jq -e '.host == "192.0.2.55" and .control_token == "fixture-token"' <<<"$1" >/dev/null || return 1
        printf 'controller\n' >>"${events}"
        if [[ "${publishReady}" == true ]]; then
            printf '%s\n' '{"ok":true,"refreshed":true}'
        else
            printf '%s\n' '{"ok":true,"skipped":"automatic_sync_disabled"}'
        fi
    }
    refreshPublishedSubscriptions() { return 0; }
    readNginxSubscribe() { return 0; }
    if [[ "${scenario}" == @(publication-lock|kill-recover) ]]; then
        readInstallType() {
            if [[ "${PADM_TEST_HOLD_REALITY_READER:-}" == 1 ]]; then
                local attempt
                : >"${fixtureRoot}/reader-started"
                for ((attempt = 0; attempt < 300; attempt++)); do
                    [[ ! -e "${fixtureRoot}/reader-release" ]] || break
                    sleep 0.05
                done
                [[ -e "${fixtureRoot}/reader-release" ]] || return 1
            fi
            jq -er '.inbounds[0].tls.server_name' "${configFile}" >>"${accountReads}"
        }
        readInstallProtocolType() { return 0; }
        readConfigHostPathUUID() { return 0; }
        readSingBoxConfig() { return 0; }
        initSubscribeLocalConfig() { return 0; }
        protocolCapabilityRegistry() { return 0; }
        subscriptionActiveEnabledUsersJson() { printf 'list-entered\n' >>"${readerStatus}"; return 1; }
        showAccounts >/dev/null && [[ "$(<"${accountReads}")" == "${originalSni}" ]] || return 1
        : >"${accountReads}"
    else
        showAccounts() { return 0; }
    fi

    if [[ "${scenario}" == publication-lock ]]; then
        PADM_TEST_HOLD_REALITY_READER=1 showAccounts >/dev/null &
        readerPid=$!
        for ((attempt = 0; attempt < 100; attempt++)); do
            [[ ! -e "${fixtureRoot}/reader-started" ]] || break
            sleep 0.05
        done
        if [[ -e "${fixtureRoot}/reader-started" ]]; then
            runRealityMonitor manual || blockedStatus=$?
        fi
        : >"${fixtureRoot}/reader-release"
        wait "${readerPid}" || return 1
        [[ "${blockedStatus}" == 1 && "$(<"${configFile}")" == "${cfgBefore}" && "$(<"${accountReads}")" == "${originalSni}" ]] || return 1
        ! grep -Eq '^(service|validate|subscriptions|reader-blocked)' "${events}" || return 1
        jq -e '.result == "stale_config" and .applying == null and .switches == [] and .pending == ""' "${stateFile}" >/dev/null || return 1
        : >"${events}"
        : >"${accountReads}"
    fi

    if [[ "${scenario}" == locked ]]; then
        : >"${PADM_REALITY_MONITOR_STATE_DIR}/lock"
        chmod 600 "${PADM_REALITY_MONITOR_STATE_DIR}/lock" || return 1
        exec {lockFd}>>"${PADM_REALITY_MONITOR_STATE_DIR}/lock" || return 1
        flock -n "${lockFd}" || return 1
        runRealityMonitor manual || :
        [[ ! -s "${events}" && ! -e "${stateFile}" ]] || return 1
        [[ "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        exec {lockFd}>&-
        return 0
    fi

    runRealityMonitor manual || monitorStatus=$?
    if [[ "${scenario}" == kill-recover ]]; then
        [[ "${monitorStatus}" == 137 && "$(<"${runningTarget}")" == "${savedTarget%:*}" ]] || return 1
        jq -e --arg host "${savedTarget%:*}" '.inbounds[0].tls.reality.handshake.server == $host' "${configFile}" >/dev/null || return 1
        retainedBackup=$(jq -er 'select(.applying.indexes == [3] and .switches == [] and .pending == "") |
            .applying.backup | select(test("^\\.rollback\\.[A-Za-z0-9]+$"))' "${stateFile}") || return 1
        printf '%s\n' "${cfgBefore}" | cmp -s - "${PADM_REALITY_MONITOR_STATE_DIR}/${retainedBackup}/3.json" || return 1
        grep -Fxq verify-kill "${events}" || return 1
        regressionExpectStatus 1 showAccounts && [[ ! -s "${accountReads}" ]] || return 1
        backupManifest="${PADM_REALITY_MONITOR_STATE_DIR}/${retainedBackup}/manifest"
        cp -p -- "${backupManifest}" "${fixtureRoot}/trusted-manifest" || return 1
        printf 'unexpected fixture entry\n' >>"${backupManifest}"
        regressionExpectStatus 1 runRealityMonitor manual || return 1
        jq -e --arg backup "${retainedBackup}" '.applying.backup == $backup and .pending == "" and .switches == []' \
            "${stateFile}" >/dev/null || return 1
        [[ "$(<"${runningTarget}")" == "${savedTarget%:*}" ]] || return 1
        mv -fT -- "${fixtureRoot}/trusted-manifest" "${backupManifest}" || return 1

        realityMonitorCurrentHealthy() {
            printf 'current\t%s\t%s\n' "$1" "$2" >>"${events}"
            [[ "$1" == "${originalTarget}" && "$2" == "${originalSni}" ]]
        }
        runRealityMonitor manual || return 1
        [[ "$(<"${configFile}")" == "${cfgBefore}" && "$(<"${runningTarget}")" == "${originalTarget%:*}" ]] || return 1
        [[ ! -e "${PADM_REALITY_MONITOR_STATE_DIR}/${retainedBackup}" ]] || return 1
        jq -e '.applying == null and .pending == "" and .switches == []' "${stateFile}" >/dev/null || return 1
        grep -E $'^(service-config\t|verify-kill$)' "${events}" | diff -u - <(
            printf 'service-config\t%s\nverify-kill\nservice-config\t%s\n' "${savedTarget%:*}" "${originalTarget%:*}"
        ) || return 1
        ! grep -Eq '^(subscriptions|controller)' "${events}" || return 1
        showAccounts >/dev/null && [[ "$(<"${accountReads}")" == "${originalSni}" ]] || return 1
        printf 'REALITY 巡检拒绝已修改的恢复清单，并在可信清单恢复后回滚 SIGKILL 留下的配置\n'
        return
    fi
    if [[ "${scenario}" == detector-missing ]]; then
        [[ "${monitorStatus}" == 1 && ! -s "${events}" && "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        jq -e '.result == "missing_tools" and .switches == []' "${stateFile}" >/dev/null || return 1
        return 0
    fi
    [[ "$(grep -Fxc "current"$'\t'"${originalTarget}"$'\t'"${originalSni}" "${events}")" == 1 ]] || return 1
    if [[ "${scenario}" == multi-entry ]]; then
        [[ "$(grep -Fxc $'current\thealthy.example.com:443\thealthy-sni.example.com' "${events}")" == 1 ]] || return 1
    else
        [[ "$(grep -c $'^current\t' "${events}")" == 1 ]] || return 1
        [[ "$(head -n 1 "${events}")" == "current"$'\t'"${originalTarget}"$'\t'"${originalSni}" ]] || return 1
    fi
    case "${scenario}" in
    healthy|probe-unavailable)
        [[ "$(wc -l <"${events}")" -eq 1 && "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        return 0
        ;;
    existing|multi-entry|pending-subscriptions|pending-controller|unreadable-role|publication-lock|switch-window-expired)
        expectedTarget=${savedTarget}
        expectedSni=${originalSni}
        ! grep -q $'^refresh\t' "${events}" || return 1
        grep -qFx "probe"$'\t'"${savedTarget}"$'\t'"${originalSni}" "${events}" || return 1
        if [[ "${scenario}" == @(pending-subscriptions|pending-controller|unreadable-role|publication-lock) ]]; then
            expectedSni=${savedSni}
            case "${scenario}" in
            pending-subscriptions) grep -qFx 'subscriptions' "${events}" || return 1 ;;
            pending-controller) grep -qFx 'controller' "${events}" || return 1 ;;
            unreadable-role) ! grep -Eq '^(subscriptions|controller)$' "${events}" || return 1 ;;
            publication-lock)
                [[ "$(<"${accountReads}")" == "${savedSni}" ]] || return 1
                [[ "$(grep -E '^(reader-blocked|subscriptions)$' "${events}")" == $'reader-blocked\nsubscriptions' ]] || return 1
                printf 'REALITY 巡检和订阅读取在握手提交前互斥，提交后读取和发布成功\n'
                ;;
            esac
        else
            ! grep -qFx "probe"$'\t'"${savedTarget}"$'\t'"${savedSni}" "${events}" || return 1
        fi
        ;;
    refresh-after-probe|refresh-after-apply|refresh-recorded)
        expectedTarget=${freshTarget}
        expectedSni=${originalSni}
        [[ "$(grep -cx $'refresh\tlibrary_only' "${events}")" == 1 ]] || return 1
        eventSequence=$(cut -f1 "${events}" | paste -sd ' ' -)
        [[ "${eventSequence}" == current\ probe*\ refresh\ probe*\ validate\ service* ]] || return 1
        if [[ "${scenario}" == refresh-after-apply ]]; then
            [[ "${eventSequence}" == current\ probe\ validate*\ refresh* ]] || return 1
        else
            [[ "${eventSequence%% refresh*}" != *validate* ]] || return 1
        fi
        grep -Fxq "probe"$'\t'"${freshTarget}"$'\t'"${originalSni}" "${events}" || return 1
        ! grep -Fxq "probe"$'\t'"${freshTarget}"$'\t'"${freshSni}" "${events}" || return 1
        [[ "$(realityTargetResultField "$(<"${PADM_REALITY_TARGET_RESULTS_FILE}")" 1)" == "${freshTarget}" ]] || return 1
        jq -e --argjson now "${now}" '.refresh_at >= $now' "${stateFile}" >/dev/null || return 1
        if [[ "${scenario}" == refresh-recorded ]]; then
            expectedSni=${freshSni}
        fi
        ;;
    failed-refresh)
        [[ "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        [[ "$(<"${PADM_REALITY_TARGET_RESULTS_FILE}")" == "${libraryBefore}" ]] || return 1
        grep -Fxq $'refresh\tlibrary_only' "${events}" || return 1
        ! grep -Eq $'^(validate|service|subscriptions)\t?|^probe\tfresh\.example\.com' "${events}" || return 1
        jq -e --argjson now "${now}" '.refresh_at >= $now and .switches == []' "${stateFile}" >/dev/null || return 1
        : >"${events}"
        runRealityMonitor manual || :
        [[ "$(grep -c $'^current\t' "${events}")" == 1 && "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        ! grep -Eq $'^(refresh|validate|service|subscriptions)\t?|^probe\tfresh\.example\.com' "${events}" || return 1
        return 0
        ;;
    snapshot-conflict)
        jq -e '.inbounds[0].tls.reality.handshake.server == "manual.example.com"' "${configFile}" >/dev/null || return 1
        ! grep -Eq $'^(refresh|validate|service|subscriptions)\t?' "${events}" || return 1
        return 0
        ;;
    reload-rollback)
        [[ "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        [[ "$(grep -F 'service-config' "${events}")" == *$'service-config\tsaved.example.com\nservice-config\tprevious.example.com' ]] || return 1
        grep -qFx $'refresh\tlibrary_only' "${events}" || return 1
        ! grep -qxF subscriptions "${events}" || return 1
        return 0
        ;;
    witness-rollback)
        [[ "${monitorStatus}" == 1 && "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        jq -e '.result == "no_candidate" and .switches == [] and .pending == ""' "${stateFile}" >/dev/null || return 1
        [[ "$(grep -Fxc $'service\tsing-box\trestart' "${events}")" == 4 ]] || return 1
        [[ "$(grep -c $'^verify\t' "${events}")" == 2 ]] || return 1
        ! grep -Eq '^(refresh|subscriptions|controller)' "${events}"
        return
        ;;
    commit-signal)
        [[ "${monitorStatus}" == 143 ]] || return 1
        jq -e --arg host "${savedTarget%:*}" --arg sni "${originalSni}" '
            .inbounds[0].tls | .server_name == $sni and .reality.handshake.server == $host
        ' "${configFile}" >/dev/null || return 1
        jq -e '.result == "publish_pending" and .pending == "publish" and (.switches | length) == 1' \
            "${stateFile}" >/dev/null || return 1
        [[ "$(grep -Fxc $'service\tsing-box\trestart' "${events}")" == 1 ]] || return 1
        [[ "$(grep -Fxc commit-signal "${events}")" == 1 ]] || return 1
        ! grep -Eq '^(subscriptions|controller)' "${events}"
        return
        ;;
    refresh-cooldown)
        [[ "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        grep -Fq "probe"$'\t'"${savedTarget}" "${events}" || return 1
        ! grep -Eq '^(refresh|validate|service|subscriptions)' "${events}" || return 1
        jq -e --argjson now "${now}" '.refresh_at == ($now - 30) and .switches == []' "${stateFile}" >/dev/null || return 1
        return 0
        ;;
    switch-limit)
        [[ "$(<"${configFile}")" == "${cfgBefore}" ]] || return 1
        ! grep -Eq '^(refresh|validate|service|subscriptions)' "${events}" || return 1
        jq -e --argjson now "${now}" '.switches == [($now - 100),($now - 50)]' "${stateFile}" >/dev/null || return 1
        return 0
        ;;
    *) return 1 ;;
    esac

    jq -e --arg target "${expectedTarget%:*}" --arg sni "${expectedSni}" --argjson port "${expectedTarget##*:}" '
        .inbounds[0] as $inbound | $inbound.tls as $tls | $tls.server_name == $sni and
        $tls.reality.handshake == {server:$target, server_port:$port} and
        $tls.reality.private_key == "fixture-private" and $tls.reality.short_id == ["1234"] and
        $inbound.listen_port == 443 and $inbound.users == [{uuid:"00000000-0000-4000-8000-000000000001"}]
    ' "${configFile}" >/dev/null || return 1
    if [[ "${scenario}" == multi-entry ]]; then
        jq -e '.inbounds[0] | .tag == "grpc" and .tls.reality.handshake.server == "saved.example.com"' \
            "${PADM_REALITY_SINGBOX_GRPC_CONFIG_FILE}" >/dev/null || return 1
        [[ "$(<"${PADM_REALITY_XRAY_VISION_CONFIG_FILE}")" == "${otherCfgBefore}" ]] || return 1
        ! grep -Fxq $'service\txray\trestart' "${events}" || return 1
    fi
    [[ "$(grep -cx $'service\tsing-box\trestart' "${events}")" == 1 ]] || return 1
    if [[ "${scenario}" == @(pending-subscriptions|pending-controller|unreadable-role) ]]; then
        [[ "${monitorStatus}" == 1 ]] || return 1
        jq -e '.pending == "publish" and (.switches | length) == 1' \
            "${PADM_REALITY_MONITOR_STATE_DIR}/state.json" >/dev/null || return 1
        publishReady=true
        refreshSubscriptionsAfterRealityTargetChange() { printf 'subscriptions\n' >>"${events}"; }
        : >"${events}"
        runRealityMonitor manual || return 1
        if [[ "${scenario}" == pending-controller ]]; then
            [[ "$(<"${events}")" == controller ]] || return 1
        else
            [[ "$(<"${events}")" == subscriptions ]] || return 1
        fi
        jq -e '.pending == "" and (.switches | length) == 1' \
            "${PADM_REALITY_MONITOR_STATE_DIR}/state.json" >/dev/null || return 1
    else
        [[ "${monitorStatus}" == 0 ]] || return 1
        jq -e '.pending == "" and (.switches | length) == 1' \
            "${PADM_REALITY_MONITOR_STATE_DIR}/state.json" >/dev/null || return 1
    fi
)

runRealityMonitorScheduleRegression() (
    local fixtureRoot="${TMP_DIR}/reality-monitor-schedule"
    local crontabFile="${fixtureRoot}/crontab" writes="${fixtureRoot}/cron-writes" once interval
    local damage intervalFile="${fixtureRoot}/state/interval" menuLog="${fixtureRoot}/menu"
    local originalState='{"checked_at":0,"refresh_at":0,"switches":[],"pending":"","result":"never"}'
    local untouched=$'MAILTO=ops@example.invalid\n7 2 * * * /bin/true\n17 2 * * * /opt/other/install.sh RealityMonitor\n# 保留手工注释'
    mkdir -p "${fixtureRoot}"
    export PADM_INSTALL_DIR="${fixtureRoot}/install"
    export PADM_REALITY_MONITOR_STATE_DIR="${fixtureRoot}/state"
    mkdir -p "${PADM_INSTALL_DIR}"
    printf '#!/usr/bin/env bash\n' >"${PADM_INSTALL_DIR}/install.sh"
    chmod 700 "${PADM_INSTALL_DIR}/install.sh"
    printf '%s\n' "${untouched}" >"${crontabFile}"
    : >"${writes}"

    menuLine() { printf '%s\n' "$*"; }
    crontab() {
        if [[ "$1" == -l ]]; then
            cat "${crontabFile}"
        else
            printf 'write\n' >>"${writes}"
            cp -- "$1" "${crontabFile}" || return 1
            if [[ -e "${fixtureRoot}/cron-fail-once" ]]; then
                rm -f -- "${fixtureRoot}/cron-fail-once"
                return 1
            fi
        fi
    }

    [[ "$(realityMonitorStatusLine)" == '自动巡检：已关闭（间隔 5 分钟）' ]] || return 1
    setRealityMonitorSchedule enable || return 1
    [[ -f "${PADM_REALITY_MONITOR_STATE_DIR}/enabled" ]] || return 1
    [[ "$(grep -cF "${PADM_INSTALL_DIR}/install.sh" "${crontabFile}")" == 1 ]] || return 1
    grep -Eq '^\*/5 \* \* \* \* .*RealityMonitor([[:space:]]|$)' "${crontabFile}" || return 1
    grep -Fq "${PADM_INSTALL_DIR}/install.sh" "${crontabFile}" || return 1
    once=$(<"${crontabFile}")
    [[ "$(realityMonitorStatusLine)" == '自动巡检：已开启（每 5 分钟）' ]] || return 1
    setRealityMonitorSchedule enable || return 1
    [[ "$(<"${crontabFile}")" == "${once}" ]] || return 1

    (umask 077; printf '%s\n' "${originalState}" >"${PADM_REALITY_MONITOR_STATE_DIR}/state.json") || return 1
    for interval in 10 15 30; do
        setRealityMonitorSchedule interval "${interval}" || return 1
        [[ "$(realityMonitorStatusLine)" == "自动巡检：已开启（每 ${interval} 分钟）" &&
            "$(<"${crontabFile}")" == "${untouched}"$'\n'"*/${interval} * * * * ${PADM_INSTALL_DIR}/install.sh RealityMonitor >/dev/null" ]] || return 1
    done
    once=$(<"${crontabFile}")
    touch "${fixtureRoot}/cron-fail-once"
    if setRealityMonitorSchedule interval 60; then return 1; fi
    [[ "$(<"${crontabFile}")" == "${once}" &&
        "$(realityMonitorStatusLine)" == '自动巡检：已开启（每 30 分钟）' ]] || return 1
    setRealityMonitorSchedule interval 60 || return 1
    [[ "$(<"${crontabFile}")" == "${untouched}"$'\n'"0 * * * * ${PADM_INSTALL_DIR}/install.sh RealityMonitor >/dev/null" ]] || return 1
    if setRealityMonitorSchedule interval 20; then return 1; fi
    [[ "$(realityMonitorStatusLine)" == '自动巡检：已开启（每 60 分钟）' ]] || return 1

    setRealityMonitorSchedule disable || return 1
    [[ ! -e "${PADM_REALITY_MONITOR_STATE_DIR}/enabled" ]] || return 1
    [[ "$(realityMonitorStatusLine)" == '自动巡检：已关闭（间隔 60 分钟）' ]] || return 1
    [[ "$(<"${crontabFile}")" == "${untouched}" ]] || return 1
    setRealityMonitorSchedule disable || return 1
    [[ "$(<"${crontabFile}")" == "${untouched}" ]] || return 1
    : >"${writes}"
    setRealityMonitorSchedule interval 10 || return 1
    [[ ! -s "${writes}" && "$(realityMonitorStatusLine)" == '自动巡检：已关闭（间隔 10 分钟）' ]] || return 1
    setRealityMonitorSchedule enable || return 1
    [[ "$(<"${crontabFile}")" == "${untouched}"$'\n'"*/10 * * * * ${PADM_INSTALL_DIR}/install.sh RealityMonitor >/dev/null" ]] || return 1
    [[ "$(<"${PADM_REALITY_MONITOR_STATE_DIR}/state.json")" == "${originalState}" ]] || return 1
    setRealityMonitorSchedule disable || return 1

    for damage in empty invalid permissions; do
        setRealityMonitorSchedule enable || return 1
        case "${damage}" in
        empty) : >"${intervalFile}" || return 1 ;;
        invalid) printf '20\n' >"${intervalFile}" || return 1 ;;
        permissions) chmod 644 "${intervalFile}" || return 1 ;;
        esac
        if ! AUTO_INSTALL= showRealityMonitorMenu <<<'1' >"${menuLog}" ||
            ! grep -qF '自动巡检：已开启（间隔异常）' "${menuLog}" ||
            [[ -e "${PADM_REALITY_MONITOR_STATE_DIR}/enabled" ||
                "$(<"${crontabFile}")" != "${untouched}" ||
                "$(realityMonitorStatusLine)" != '自动巡检：已关闭（间隔异常）' ]]; then
            printf 'REALITY 巡检菜单未能关闭异常间隔的任务（%s）\n' "${damage}" >&2
            cat -- "${menuLog}" >&2
            return 1
        fi
        if setRealityMonitorSchedule enable; then return 1; fi
        if [[ "${damage}" == permissions ]]; then
            if setRealityMonitorSchedule interval 15; then return 1; fi
            [[ "$(stat -c '%a' -- "${intervalFile}")" == 644 && "$(<"${intervalFile}")" == 10 ]] || return 1
            chmod 600 "${intervalFile}" || return 1
        fi
        setRealityMonitorSchedule interval 10 || return 1
        [[ "$(realityMonitorStatusLine)" == '自动巡检：已关闭（间隔 10 分钟）' ]] || return 1
    done
    printf '%s\n' '*/5 * * * * /etc/padm/install.sh RealityMonitor' '0 * * * * /etc/padm/install.sh RealityMonitor' >>"${crontabFile}"
    cleanupPadmCronJobsOnUninstall || return 1
    [[ "$(<"${crontabFile}")" == "${untouched}" ]] || return 1
)

runRealityMonitorRegression() {
    local scenario
    runRealityMonitorDescriptorsRegression || return 1
    runRealityMonitorCurrentProbeRegression || return 1
    runRealityMonitorCandidatesRegression || return 1
    for scenario in healthy detector-missing probe-unavailable existing refresh-after-probe refresh-after-apply refresh-recorded failed-refresh snapshot-conflict \
        reload-rollback witness-rollback commit-signal multi-entry pending-subscriptions pending-controller unreadable-role \
        publication-lock kill-recover locked refresh-cooldown switch-limit switch-window-expired; do
        runRealityMonitorRecoveryRegression "${scenario}" || {
            printf 'REALITY 巡检回归失败：%s\n' "${scenario}" >&2
            cat "${TMP_DIR}/reality-monitor-${scenario}/events" >&2
            return 1
        }
    done
    runRealityMonitorScheduleRegression
}

runDockerRealityMonitorRegression() {
    bash "${PROJECT_ROOT}/docker/tests/reality-monitor.sh"
}

runDockerRealityMonitorHandshakeRealRegression() (
    local fixtureRoot="${TMP_DIR}/reality-monitor-handshake" xray=/routing-cores/xray
    local sni=monitor.padm.test uuid=11111111-1111-4111-8111-111111111111
    local privateKey=dwdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LCo
    local publicKey=hSDwCYkwp1R0i33ctD73Wg2_Og0mOBr066SpjqqbTmo shortId=6ba85179e30d4fc2
    local tlsPid= frontPort visionPort targetPort proofPort failedPort attempt scenario now hits status=0
    local configFile="${fixtureRoot}/conf/vision.json" stateFile="${fixtureRoot}/state/state.json"
    local descriptor="${fixtureRoot}/descriptor.json" events="${fixtureRoot}/events"
    local expectedVersion=v26.10.31
    umask 077
    mkdir -p "${fixtureRoot}/"{conf,state,verify-tmp} || return 1
    [[ -f "${xray}" ]] && chmod 0755 "${xray}" || return 1
    "${xray}" version >"${fixtureRoot}/version" || return 1
    if [[ -s /routing-cores/xray.version ]]; then expectedVersion=$(</routing-cores/xray.version); fi
    [[ "$(awk 'NR == 1 && $1 == "Xray" {print "v"$2}' "${fixtureRoot}/version")" == "${expectedVersion}" ]] || return 1
    : >"${fixtureRoot}/hits"
    : >"${events}"

    stopFixtureXray() {
        local pid attempt
        [[ -s "${fixtureRoot}/xray.pid" ]] || return 0
        pid=$(<"${fixtureRoot}/xray.pid")
        kill "${pid}" 2>/dev/null || true
        wait "${pid}" 2>/dev/null || true
        for ((attempt = 0; attempt < 30; attempt++)); do
            if ! kill -0 "${pid}" 2>/dev/null; then
                return 0
            fi
            sleep 0.1
        done
        return 1
    }
    cleanupFixture() {
        local result=$?
        stopFixtureXray || result=1
        if [[ -n "${tlsPid}" ]]; then
            kill "${tlsPid}" 2>/dev/null || true
            wait "${tlsPid}" 2>/dev/null || true
        fi
        if (( result != 0 )); then
            cat "${events}" "${fixtureRoot}/xray.log" "${fixtureRoot}/tls.log" >&2
        fi
        return "${result}"
    }
    trap cleanupFixture EXIT

    # TLS 1.3 伪装证书留出握手所需空间；同一测试证书也用于独立的业务验证端点。
    local san="DNS:${sni}"
    for ((attempt = 0; attempt < 160; attempt++)); do
        san+=",DNS:padding-${attempt}.monitor-fixture.padm.test"
    done
    openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=${sni}" \
        -addext "subjectAltName=${san}" -keyout "${fixtureRoot}/key.pem" -out "${fixtureRoot}/cert.pem" \
        >"${fixtureRoot}/tls.log" 2>&1 || return 1
    python3 -u - "${fixtureRoot}" >"${fixtureRoot}/ports" 2>>"${fixtureRoot}/tls.log" <<'PY' &
import http.server
import pathlib
import socket
import ssl
import sys
import threading

root = pathlib.Path(sys.argv[1])

class Handler(http.server.BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(15)
        self.request = self.server.context.wrap_socket(self.request, server_side=True)
        if self.server.proof:
            print(f"proof: {self.request.version()} established", file=sys.stderr)
        super().setup()

    def do_HEAD(self):
        if self.server.proof:
            with (root / "hits").open("a") as log:
                log.write("proof\n")
        self.send_response(204)
        self.end_headers()

    def log_message(self, *_args):
        pass

class Server(http.server.ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        if self.proof or not isinstance(sys.exc_info()[1], OSError):
            super().handle_error(request, client_address)

def serve(version, proof=False):
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = context.maximum_version = version
    context.set_alpn_protocols(["http/1.1"])
    context.load_cert_chain(root / "cert.pem", root / "key.pem")
    server = Server(("127.0.0.1", 0), Handler)
    server.context = context
    server.proof = proof
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_port

target = serve(ssl.TLSVersion.TLSv1_3)
proof = serve(ssl.TLSVersion.TLSv1_3, proof=True)
failed = serve(ssl.TLSVersion.TLSv1_2)
with socket.socket() as front, socket.socket() as vision:
    front.bind(("127.0.0.1", 0))
    vision.bind(("127.0.0.1", 0))
    front_port, vision_port = front.getsockname()[1], vision.getsockname()[1]
print(front_port, vision_port, target, proof, failed)
threading.Event().wait()
PY
    tlsPid=$!
    for ((attempt = 0; attempt < 40; attempt++)); do
        [[ ! -s "${fixtureRoot}/ports" ]] || break
        kill -0 "${tlsPid}" || return 1
        sleep 0.05
    done
    read -r frontPort visionPort targetPort proofPort failedPort <"${fixtureRoot}/ports" || return 1
    export CURL_CA_BUNDLE="${fixtureRoot}/cert.pem"
    command curl -q --silent --show-error --noproxy '*' --max-time 5 --head --output /dev/null \
        --resolve "${sni}:${proofPort}:127.0.0.1" "https://${sni}:${proofPort}/" || return 1
    command curl -q --silent --show-error --noproxy '*' --max-time 5 --head --output /dev/null \
        --tls-max 1.2 --resolve "${sni}:${failedPort}:127.0.0.1" "https://${sni}:${failedPort}/" || return 1
    export PADM_XRAY_BINARY="${xray}" PADM_XRAY_CONF_DIR="${fixtureRoot}/conf"
    export PADM_REALITY_XRAY_VISION_CONFIG_FILE="${configFile}"
    export PADM_REALITY_XRAY_GRPC_CONFIG_FILE="${fixtureRoot}/missing-xray-grpc.json"
    export PADM_REALITY_XRAY_XHTTP_CONFIG_FILE="${fixtureRoot}/missing-xray-xhttp.json"
    export PADM_REALITY_SINGBOX_VISION_CONFIG_FILE="${fixtureRoot}/missing-sing-box-vision.json"
    export PADM_REALITY_SINGBOX_GRPC_CONFIG_FILE="${fixtureRoot}/missing-sing-box-grpc.json"
    export PADM_REALITY_MONITOR_STATE_DIR="${fixtureRoot}/state"
    export PADM_REALITY_TARGET_RESULTS_FILE="${fixtureRoot}/results.tsv"
    export PADM_REALITY_TARGET_SCAN_FILE="${PADM_REALITY_TARGET_RESULTS_FILE}"
    export PADM_REALITY_TARGET_BLOCKED_FILE="${fixtureRoot}/blocked.tsv"
    # 新版 Xray 默认阻断 VLESS 私网出口，只给本夹具的回环服务端口放行。
    jq -n --argjson front "${frontPort}" --argjson vision "${visionPort}" --arg target "127.0.0.1:${targetPort}" \
        --arg targetPort "${targetPort}" --arg proofPort "${proofPort}" --arg failedPort "${failedPort}" \
        --arg sni "${sni}" --arg id "${uuid}" --arg private "${privateKey}" --arg public "${publicKey}" --arg short "${shortId}" '
        {log:{loglevel:"warning"}, inbounds:[
            {listen:"127.0.0.1",port:$front,tag:"dokodemo-in",protocol:"dokodemo-door",
                settings:{address:"127.0.0.1",port:$vision,network:"tcp"},
                sniffing:{enabled:true,destOverride:["tls"],routeOnly:true}},
            {listen:"127.0.0.1",port:$vision,protocol:"vless",settings:{decryption:"none",
                clients:[{id:$id,flow:"xtls-rprx-vision"}]},streamSettings:{network:"tcp",security:"reality",
                realitySettings:{target:$target,serverNames:[$sni],privateKey:$private,publicKey:$public,shortIds:[$short]}}}],
        routing:{rules:[{inboundTag:["dokodemo-in"],domain:[$sni],outboundTag:"z_direct_outbound"},
            {inboundTag:["dokodemo-in"],outboundTag:"blackhole_out"}]},
        outbounds:[{protocol:"freedom",tag:"z_direct_outbound",settings:{finalRules:(
            [($vision | tostring),$targetPort,$proofPort,$failedPort] |
            map({action:"allow",network:"tcp",ip:["127.0.0.1/32"],port:.}))}},
            {protocol:"blackhole",tag:"blackhole_out"}]}
    ' >"${configFile}" || return 1
    cp -- "${configFile}" "${fixtureRoot}/original.json" || return 1
    jq -n --argjson port "${frontPort}" --argjson proof "${proofPort}" --arg sni "${sni}" \
        --arg id "${uuid}" --arg public "${publicKey}" --arg short "${shortId}" '
        {address:"127.0.0.1",port:$port,id:$id,encryption:"none",flow:"xtls-rprx-vision",
         proofAddress:"127.0.0.1",proofPort:$proof,streamSettings:{network:"tcp",security:"reality",
            realitySettings:{serverName:$sni,fingerprint:"chrome",publicKey:$public,shortId:$short}}}
    ' >"${descriptor}" || return 1

    serviceRunning() {
        [[ "$1" == xray && -s "${fixtureRoot}/xray.pid" ]] && kill -0 "$(<"${fixtureRoot}/xray.pid")" 2>/dev/null
    }
    runServiceAction() {
        local attempt activeTarget
        [[ "$1" == xray && "$2" == restart ]] || return 1
        stopFixtureXray || return 1
        "${xray}" run -confdir "${PADM_XRAY_CONF_DIR}" 9>&- </dev/null >>"${fixtureRoot}/xray.log" 2>&1 &
        printf '%s\n' "$!" >"${fixtureRoot}/xray.pid"
        for ((attempt = 0; attempt < 30; attempt++)); do
            serviceRunning xray || return 1
            if ( : >"/dev/tcp/127.0.0.1/${frontPort}" ) 2>/dev/null; then
                activeTarget=$(jq -er '.inbounds[1].streamSettings.realitySettings.target' "${configFile}") || return 1
                printf 'restart\t%s\n' "${activeTarget}" >>"${events}"
                return 0
            fi
            sleep 0.1
        done
        return 1
    }
    checkFixtureProof() {
        local before
        before=$(wc -l <"${fixtureRoot}/hits")
        TMPDIR="${fixtureRoot}/verify-tmp" PADM_TEST_SHOW_CURL_ERROR=1 realityVerifyLocalXray "${xray}" "${descriptor}" 12 || return 1
        [[ "$(wc -l <"${fixtureRoot}/hits")" == "$((before + 1))" ]] && checkFixtureClientCleanup
    }
    checkFixtureClientCleanup() {
        [[ -z "$(find "${fixtureRoot}/verify-tmp" -mindepth 1 -print -quit)" ]] &&
            ! pgrep -f "^${xray} run -c ${fixtureRoot}/verify-tmp/" >/dev/null
    }
    curl() {
        if [[ "${PADM_TEST_SHOW_CURL_ERROR:-}" == 1 ]]; then
            command curl "$@" --show-error
        else
            command curl "$@"
        fi
    }

    runServiceAction xray restart && checkFixtureProof || return 1
    for scenario in uuid public-key short-id; do
        case "${scenario}" in
        uuid) jq '.id = "22222222-2222-4222-8222-222222222222"' ;;
        public-key) jq '.streamSettings.realitySettings.publicKey |= "i" + .[1:]' ;;
        short-id) jq '.streamSettings.realitySettings.shortId = "7ba85179e30d4fc2"' ;;
        esac <"${descriptor}" >"${fixtureRoot}/invalid.json" || return 1
        hits=$(wc -l <"${fixtureRoot}/hits")
        TMPDIR="${fixtureRoot}/verify-tmp" regressionExpectStatus 1 realityVerifyLocalXray "${xray}" "${fixtureRoot}/invalid.json" 12 || return 1
        checkFixtureClientCleanup || return 1
        [[ "$(wc -l <"${fixtureRoot}/hits")" == "${hits}" ]] && checkFixtureProof || return 1
        printf '拒绝错误凭据 %s，正确凭据仍可访问业务端点\n' "${scenario}"
    done

    printf '1\n' >"${PADM_REALITY_MONITOR_STATE_DIR}/enabled"
    now=$(date +%s) || return 1
    jq -n --argjson now "${now}" '{checked_at:0,refresh_at:$now,switches:[],pending:"",result:"never"}' >"${stateFile}" || return 1
    writeRealityMonitorCandidateFixture "127.0.0.1:${failedPort}" "${sni}" >"${PADM_REALITY_TARGET_RESULTS_FILE}" || return 1
    export PADM_TEST_REALITY_HANDSHAKE_EVENTS="${events}"
    cat >"${fixtureRoot}/xray-verifier" <<'SH' || return 1
#!/usr/bin/env bash
[[ "$1" != run ]] || printf 'verify-client\n' >>"${PADM_TEST_REALITY_HANDSHAKE_EVENTS}" || exit 1
exec "${PADM_XRAY_BINARY}" "$@"
SH
    chmod 0755 "${fixtureRoot}/xray-verifier" || return 1
    # 固定发现阶段的结果，模拟候选在探测通过后只剩 TLS 1.2 的情况。
    realityMonitorCurrentHealthy() { return 1; }
    currentRealityNetworkProfile() { return 1; }
    currentRealityTargetCity() { return 1; }
    realityTargetDetector() { printf '%s\n' "${fixtureRoot}/xray-verifier"; }
    probeRealityTargetEndpoint() {
        [[ "$1" == "${fixtureRoot}/xray-verifier" && "$2" == "127.0.0.1:${failedPort}" && "$3" == "${sni}" ]] || return 1
        printf 'no\t127.0.0.1\tAS64501\tFixture\tA\tyes\t4096\tyes\tTLS fixture\n'
    }
    subscriptionCurrentRoleNormalized() { printf 'uninitialized\n'; }
    refreshPublishedSubscriptions() { return 0; }
    refreshSubscriptionsAfterRealityTargetChange() { printf 'publish\n' >>"${events}"; }
    runRealityMonitor manual || status=$?
    [[ "${status}" == 1 ]] || return 1
    jq -e '.result == "no_candidate" and .pending == "" and .switches == []' "${stateFile}" >/dev/null || return 1
    cmp -s -- "${configFile}" "${fixtureRoot}/original.json" || return 1
    printf 'restart\t127.0.0.1:%s\nrestart\t127.0.0.1:%s\nverify-client\nrestart\t127.0.0.1:%s\n' \
        "${targetPort}" "${failedPort}" "${targetPort}" | diff -u - "${events}" || return 1
    checkFixtureProof || return 1
    printf 'REALITY 真握手失败后恢复原配置和运行服务，未记账或发布订阅\n'
)
