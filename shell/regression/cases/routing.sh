#!/usr/bin/env bash

runRoutingSignalTransactionRegression() (
    local root="${TMP_DIR}/routing-signal-transaction"
    local action phase signal failure caseRoot targetFile backupDir signalStatus expectedStatus
    local configPath singBoxConfigPath= coreInstallType=1 TMPDIR reloadCalls signalPending signalFailures=0
    local PADM_WARP_DIR PADM_XRAY_DNS_STATE_FILE= stateMode event
    local PADM_DNS_ROUTING_BACKUP_DIR= PADM_ACCESS_CONTROL_BACKUP_DIR=
    local DNS_ROUTING_ACTIVE_BACKUP_DIR= ACCESS_CONTROL_ACTIVE_BACKUP_DIR=
    local REGRESSION_ERROR_CARD_LOG
    eval "$(declare -f padmRestoreManagedFileBackupManifest | sed '1s/^padmRestoreManagedFileBackupManifest/signalRoutingManifestRestore/')"
    eval "$(declare -f writeRoutingJsonConfig | sed '1s/^writeRoutingJsonConfig/signalRoutingWriteConfig/')"
    readInstallType() { :; }
    hasIPv6Connectivity() { return 0; }
    installWarpReg() { :; }
    readConfigWarpReg() { :; }
    getDLCMatchedRuleValue() { printf 'domain:%s\n' "$1"; }
    menuReadChoice() {
        case "$1" in
        bt_menu) printf -v "$3" 1 ;;
        ipv6_menu|warp_ipv4_menu) printf -v "$3" 2 ;;
        access_region_policy|access_remove_menu) printf -v "$3" 1 ;;
        *) return 1 ;;
        esac
    }
    autoRead() {
        case "$1" in
        sni_routing_ip) printf -v "$3" 203.0.113.10 ;;
        dns_routing_server) printf -v "$3" 1.1.1.1 ;;
        access_block_ips) printf -v "$3" 203.0.113.0/24 ;;
        access_region_extra_allow) printf -v "$3" '' ;;
        *) printf -v "$3" example.com ;;
        esac
    }
    validateAccessControlConfig() { return 0; }
    reportAccessControlApplyFailure() { errorCard "$@"; }
    writeRoutingJsonConfig() {
        signalRoutingWriteConfig "$@" || return 1
        if [[ "$1" == "${targetFile}" && "${phase}" == write && "${signalPending}" == true ]]; then
            signalPending=false
            kill "-${signal}" "${BASHPID}"
        fi
    }
    addXrayBTBlockRule() { writeRoutingJsonConfig "${targetFile}" <<<'{"changed":true}'; }
    addXrayOutbound() { :; }
    installSniffing() { :; }
    removeXrayOutbound() { :; }
    addIPv6RoutingConfig() { addXrayBTBlockRule; }
    addWireGuardRoute() { addXrayBTBlockRule; }
    addXrayRouting() { addXrayBTBlockRule; }
    addXrayIPRouting() { addXrayBTBlockRule; }
    removeAccessControlByKind() { addXrayBTBlockRule; }
    reloadCore() {
        printf 'reload\n' >>"${caseRoot}/reload.calls"
        reloadCalls=$((reloadCalls + 1))
        if [[ "${phase}" == reload && "${signalPending}" == true ]]; then
            signalPending=false
            kill "-${signal}" "${BASHPID}"
        fi
        [[ "${phase}" != rollback || "${reloadCalls}" -gt 1 ]] && [[ "${failure}" != reload-fail ]]
    }
    padmRestoreManagedFileBackupManifest() {
        printf '%s\n' "$1" >>"${caseRoot}/restore.calls"
        [[ "${failure}" != restore-fail ]] || return 1
        # 普通回滚收到第二次信号时仍必须完整恢复。
        [[ "${phase}" != rollback ]] || kill "-${signal}" "${BASHPID}"
        signalRoutingManifestRestore "$@"
    }
    checkLogBackupRestore() { padmRestoreManagedFileBackupManifest "$@"; }
    for action in btTools ipv6Routing warpRoutingReg setUnlockDNS setUnlockSNI removeUnlockDNS removeUnlockSNI \
        addBlockedDomains addBlockedIPs addDirectAllowDomains manageRegionalBlockPolicy removeAccessControlMenu; do
        for phase in write reload rollback; do
            for signal in INT TERM; do
                for failure in success restore-fail reload-fail; do
                    [[ "${failure}" == success || "${phase}" != write ]] || continue
                    caseRoot="${root}/${action}-${phase}-${signal}-${failure}"
                    configPath="${caseRoot}/xray/" TMPDIR="${caseRoot}/tmp" PADM_WARP_DIR="${caseRoot}/warp"
                    targetFile="${configPath}09_routing.json"
                    [[ "${action}" != *Unlock* ]] || targetFile="${configPath}11_dns.json"
                    mkdir -p "${configPath}" "${TMPDIR}" || return 1
                    printf '{"old":true}\n' >"${targetFile}"
                    if [[ "${action}" == removeUnlockDNS || "${action}" == removeUnlockSNI ]]; then
                        printf '{"dns":{"servers":["1.1.1.1"],"hosts":{}}}\n' >"${targetFile}"
                        if [[ "${action}" == removeUnlockDNS ]]; then
                            printf '{"version":1,"dns":{"servers":["1.1.1.1"],"hosts":{}},"sni":{"servers":[],"hosts":{}}}\n' >"${configPath}dns_routing.state"
                        else
                            printf '{"version":1,"dns":{"servers":[],"hosts":{}},"sni":{"servers":["1.1.1.1"],"hosts":{}}}\n' >"${configPath}dns_routing.state"
                        fi
                    fi
                    cp "${targetFile}" "${caseRoot}/original.json" || return 1
                    [[ ! -f "${configPath}dns_routing.state" ]] ||
                        cp "${configPath}dns_routing.state" "${caseRoot}/original.state" || return 1
                    signalPending=true reloadCalls=0 signalStatus=0 expectedStatus=130
                    REGRESSION_ERROR_CARD_LOG="${caseRoot}/errors.log"
                    [[ "${signal}" != TERM ]] || expectedStatus=143
                    [[ "${phase}" != rollback ]] || expectedStatus=1
                    if [[ "${action}" == warpRoutingReg ]]; then
                        ( "${action}" 1 IPv4 ) >"${caseRoot}/signal.log" 2>&1 || signalStatus=$?
                    else
                        ( "${action}" ) >"${caseRoot}/signal.log" 2>&1 || signalStatus=$?
                    fi
                    if [[ "${signalStatus}" != "${expectedStatus}" || ! -f "${caseRoot}/restore.calls" ]] ||
                        [[ "$(wc -l <"${caseRoot}/restore.calls")" -ne 1 ]]; then
                        printf 'routing-signal-fail:%s:%s:%s:%s:status=%s\n' "${action}" "${phase}" "${signal}" "${failure}" "${signalStatus}" >&2
                        signalFailures=$((signalFailures + 1))
                        continue
                    fi
                    backupDir=$(<"${caseRoot}/restore.calls")
                    if [[ "${failure}" == restore-fail || "${failure}" == reload-fail ]]; then
                        [[ -f "${backupDir}/manifest" ]] ||
                            { printf 'routing-signal-fail:backup:%s\n' "${caseRoot}" >&2; return 1; }
                        grep -q '备份目录' "${REGRESSION_ERROR_CARD_LOG}" || return 1
                        if [[ "${failure}" == restore-fail ]]; then
                            ! cmp -s "${targetFile}" "${caseRoot}/original.json" || return 1
                            grep -q '恢复失败\|回滚失败' "${REGRESSION_ERROR_CARD_LOG}" || return 1
                            ! grep -q '已恢复旧配置\|已回滚本次修改' "${REGRESSION_ERROR_CARD_LOG}" || return 1
                        else
                            cmp -s "${targetFile}" "${caseRoot}/original.json" || return 1
                            grep -q '重载.*失败' "${REGRESSION_ERROR_CARD_LOG}" || return 1
                        fi
                    else
                        cmp -s "${targetFile}" "${caseRoot}/original.json" || return 1
                        [[ ! -e "${backupDir}" ]] || return 1
                        if [[ -f "${caseRoot}/original.state" ]]; then
                            cmp -s "${configPath}dns_routing.state" "${caseRoot}/original.state" || return 1
                        else
                            [[ ! -e "${configPath}dns_routing.state" ]] || return 1
                        fi
                    fi
                    if [[ "${phase}" == write ]]; then
                        [[ ! -e "${caseRoot}/reload.calls" ]] || return 1
                    elif [[ "${failure}" == restore-fail ]]; then
                        [[ "$(wc -l <"${caseRoot}/reload.calls")" -eq 1 ]] || return 1
                    else
                        [[ "$(wc -l <"${caseRoot}/reload.calls")" -eq 2 ]] || return 1
                    fi
                done
            done
        done
    done
    # 状态路径覆盖是已有功能；原缺失和原存在都必须与 DNS JSON 同步恢复。
    for stateMode in missing present; do
        for event in INT reload-fail; do
            caseRoot="${root}/dns-state-${stateMode}-${event}"
            configPath="${caseRoot}/xray/" TMPDIR="${caseRoot}/tmp"
            PADM_XRAY_DNS_STATE_FILE="${caseRoot}/external.state"
            targetFile="${PADM_XRAY_DNS_STATE_FILE}"
            mkdir -p "${configPath}" "${TMPDIR}" || return 1
            printf '{"dns":{"servers":["custom"],"hosts":{}}}\n' >"${configPath}11_dns.json"
            cp "${configPath}11_dns.json" "${caseRoot}/original.json" || return 1
            if [[ "${stateMode}" == present ]]; then
                printf '{"version":1,"dns":{"servers":[],"hosts":{}},"sni":{"servers":[],"hosts":{}}}\n' >"${targetFile}"
                cp "${targetFile}" "${caseRoot}/original.state" || return 1
            fi
            signal=INT failure=success signalPending=true reloadCalls=0 signalStatus=0 phase=write expectedStatus=130
            [[ "${event}" != reload-fail ]] || { phase=rollback; expectedStatus=1; }
            REGRESSION_ERROR_CARD_LOG="${caseRoot}/errors.log"
            ( setUnlockDNS ) >"${caseRoot}/signal.log" 2>&1 || signalStatus=$?
            [[ "${signalStatus}" == "${expectedStatus}" && "$(wc -l <"${caseRoot}/restore.calls")" -eq 1 ]] || return 1
            cmp -s "${configPath}11_dns.json" "${caseRoot}/original.json" || return 1
            if [[ "${stateMode}" == missing ]]; then
                [[ ! -e "${targetFile}" ]] || return 1
            else
                cmp -s "${targetFile}" "${caseRoot}/original.state" || return 1
            fi
            [[ ! -e "$(<"${caseRoot}/restore.calls")" ]] || return 1
        done
    done
    (
        local PADM_XRAY_DNS_STATE_FILE= coreInstallType=2 previousCallbacks="${#PADM_EXIT_ROLLBACKS[@]}" iteration
        local PADM_ACCESS_CONTROL_BACKUP_DIR= PADM_DNS_ROUTING_BACKUP_DIR=
        rm() {
            if [[ "${phase}" == cleanup && "$1" == -rf && -f "${!#}/manifest" ]]; then
                printf '%s\n' "${!#}" >>"${caseRoot}/cleanup.calls"
                return 1
            fi
            command rm "$@"
        }
        for action in btTools setUnlockSNI addBlockedDomains; do
            caseRoot="${root}/sing-box-${action}"
            configPath="${caseRoot}/xray/" singBoxConfigPath="${caseRoot}/sing-box/" TMPDIR="${caseRoot}/tmp"
            targetFile="${singBoxConfigPath}bt_block_route.json"
            [[ "${action}" != setUnlockSNI ]] || targetFile="${singBoxConfigPath}dns.json"
            [[ "${action}" != addBlockedDomains ]] || targetFile="${singBoxConfigPath}block_domain_route.json"
            mkdir -p "${configPath}" "${singBoxConfigPath}" "${TMPDIR}" || return 1
            printf '{"dns":{"servers":[{"tag":"padm-local","type":"local"}]},"old":true}\n' >"${targetFile}"
            cp "${targetFile}" "${caseRoot}/original.json" || return 1
            phase=write signal=TERM failure=success signalPending=true reloadCalls=0 signalStatus=0
            REGRESSION_ERROR_CARD_LOG="${caseRoot}/errors.log"
            # 外层同名局部变量不能遮蔽事务自己的备份路径。
            ( local backupDir=not-a-real-backup; "${action}" ) >"${caseRoot}/signal.log" 2>&1 || signalStatus=$?
            [[ "${signalStatus}" == 143 && "$(wc -l <"${caseRoot}/restore.calls")" -eq 1 ]] || return 1
            cmp -s "${targetFile}" "${caseRoot}/original.json" || return 1
            [[ ! -e "${caseRoot}/reload.calls" && ! -e "$(<"${caseRoot}/restore.calls")" ]] || return 1
            phase=success signalPending=false
            for iteration in 1 2 3; do
                "${action}" >/dev/null || return 1
                [[ "${#PADM_EXIT_ROLLBACKS[@]}" == "${previousCallbacks}" ]] || return 1
            done
            rm "${caseRoot}/restore.calls" || return 1
            cp "${targetFile}" "${caseRoot}/applied.json" || return 1
            phase=cleanup signalStatus=0
            ( "${action}" ) >"${caseRoot}/cleanup.log" 2>&1 || signalStatus=$?
            [[ "${signalStatus}" == 1 && ! -e "${caseRoot}/restore.calls" ]] || return 1
            cmp -s "${targetFile}" "${caseRoot}/applied.json" || return 1
            backupDir=$(<"${caseRoot}/cleanup.calls")
            [[ -f "${backupDir}/manifest" ]] || return 1
            grep -q '清理失败' "${REGRESSION_ERROR_CARD_LOG}" || return 1
        done
    ) || return 1
    [[ "${signalFailures}" -eq 0 ]]
)

runRoutingRegression() {
    runXrayDNSCustomConfigRegression
    runDNSRoutingCustomConfigRegression
    local routingRootRel="${TMP_DIR}/routing-core"
    local routingRoot
    mkdir -p "${routingRootRel}/xray-conf" "${routingRootRel}/sing-box-conf" "${routingRootRel}/tmp"
    routingRoot=$(cd -- "${routingRootRel}" && pwd -P)
    local configPath="${routingRoot}/xray-conf/"
    local singBoxConfigPath="${routingRoot}/sing-box-conf/"
    local TMPDIR="${routingRoot}/tmp"
    local PADM_ACCESS_CONTROL_BACKUP_DIR="${routingRoot}/access_control_backup"
    export TMPDIR
    cat >"${singBoxConfigPath}dlc.dat_plain.yml" <<'YAML'
- name: "openai"
YAML
    rulesJson=$(initSingBoxRules "openai,example.com,full:api.example.com,keyword:video" "regression")
    jq -e '
      .ruleSet[0].tag == "geosite_openai_regression" and
      .ruleSet[0].http_client == {engine:"go"} and
      (.ruleSet[0] | has("download_detour") | not) and
      .suffixRules == ["example.com"] and
      .domainRules == ["api.example.com"] and
      .keywordRules == ["video"]
    ' <<<"${rulesJson}" >/dev/null || { printf 'routing-keyword-fail:sing-box-init\n' >&2; return 1; }
    local splitDomainRules splitSuffixRules splitRuleSet splitRuleSetTag splitKeywordRules
    if splitSingBoxRules '{bad-json' splitDomainRules splitSuffixRules splitRuleSet splitRuleSetTag splitKeywordRules 2>/dev/null; then
        return 1
    fi
    addSingBoxRouteRule "test_outbound" "openai,example.com,full:api.example.com,keyword:video" "test_route"
    jq -e '
      .route.rules[0].type == "logical" and .route.rules[0].mode == "or" and
      .route.rules[0].outbound == "test_outbound" and
      .route.rules[0].rules[1].rule_set == ["geosite_openai_test_route"] and
      .route.rules[0].rules[0].domain_suffix == ["example.com"] and
      .route.rules[0].rules[0].domain == ["api.example.com"] and
      .route.rules[0].rules[0].domain_keyword == ["video"] and
      (.route.rules[0].domain_regex | not) and
      .route.rule_set[0].url == "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-openai.srs" and
      .route.rule_set[0].http_client == {engine:"go"} and
      (.route.rule_set[0] | has("download_detour") | not)
    ' "${singBoxConfigPath}test_route.json" >/dev/null || { printf 'routing-keyword-fail:sing-box-route\n' >&2; return 1; }
    (
        autoRead() { printf -v "$3" 'y'; }
        addSingBoxRouteRule "test_outbound" "keyword:video,keyword:stream" "test_route"
        jq -e '.route.rules[0].rules[0].domain_keyword == ["stream", "video"] and
          .route.rules[0].rules[0].domain == ["api.example.com"] and
          .route.rules[0].rules[0].domain_suffix == ["example.com"] and
          .route.rules[0].rules[1].rule_set == ["geosite_openai_test_route"]' \
            "${singBoxConfigPath}test_route.json" >/dev/null || { printf 'routing-keyword-fail:sing-box-history\n' >&2; return 1; }
    )
    [[ "$(getDLCMatchedRuleValue example.com "${singBoxConfigPath}")" == "domain:example.com" ]]
    [[ "$(getDLCMatchedRuleValue full:api.example.com "${singBoxConfigPath}")" == "full:api.example.com" ]]
    [[ "$(getDLCMatchedRuleValue openai "${singBoxConfigPath}")" == "geosite:openai" ]]
    [[ "$(getDLCMatchedRuleValue ' KEYWORD:ViDeO ' "${singBoxConfigPath}")" == "video" ]] || { printf 'routing-keyword-fail:xray-explicit\n' >&2; return 1; }
    [[ "$(getDLCMatchedRuleValue no-such-dlc-keyword "${singBoxConfigPath}")" == "no-such-dlc-keyword" ]] || { printf 'routing-keyword-fail:xray-fallback\n' >&2; return 1; }
    ! grep -q 'regexp:' < <(getDLCMatchedRuleValue example.com "${singBoxConfigPath}")
    (
        local configPath="${routingRoot}/regional-policy/xray/"
        local singBoxConfigPath="${routingRoot}/regional-policy/sing-box/"
        local coreInstallType=1
        local dlcLookupMarker="${routingRoot}/regional-policy/dlc-lookup"
        local expectedDefaults='["apple.com","bing.com","dl.google.com","googleapis.cn","googleapis.com","gstatic.com","microsoft.com","xn--ngstr-lra8j.com"]'
        mkdir -p "${configPath}" "${singBoxConfigPath}"
        menuReadChoice() { printf -v "$3" '1'; }
        autoRead() { printf -v "$3" ''; }
        accessControlBackupCreate() { :; }
        applyAccessControlConfigChange() { :; }
        addXrayOutbound() { :; }
        addSingBoxOutbound() { :; }
        getDLCGeositeName() { touch "${dlcLookupMarker}"; return 99; }
        manageRegionalBlockPolicy >/dev/null || return 1
        jq -e --argjson defaults "${expectedDefaults}" '
          any(.routing.rules[]; .outboundTag == "blackhole_out" and .domain == ["geosite:cn"]) and
          any(.routing.rules[]; .outboundTag == "blackhole_ip_out" and .ip == ["geoip:cn"]) and
          any(.routing.rules[]; .outboundTag == "allow_domain_direct_outbound" and
            (.domain | map(ltrimstr("domain:")) | sort) == $defaults)
        ' "${configPath}09_routing.json" >/dev/null || return 1
        jq -e '.route.rules[0].rule_set == ["geosite_cn_cn_block_route"] and
          .route.rules[0].action == "reject"' "${singBoxConfigPath}cn_block_route.json" >/dev/null || return 1
        jq -e --argjson defaults "${expectedDefaults}" '
          .route.rules[0].domain_suffix == $defaults and
          .route.rules[0].outbound == "01_direct_outbound"
        ' "${singBoxConfigPath}00_allow_domain_route.json" >/dev/null || return 1
        [[ ! -e "${dlcLookupMarker}" ]]
    ) || return 1
    (
        local dlcRoot="${routingRoot}/dlc-release"
        local dlcCorePath="${dlcRoot}/core"
        local dlcTarget="${dlcCorePath}/dlc.dat_plain.yml"
        local seenOutputDir= seenRepo= seenVersion= seenAsset=
        mkdir -p "${dlcCorePath}"
        downloadFile() {
            return 1
        }
        downloadGitHubReleaseAsset() {
            [[ "${1:-}" == "-P" ]] || return 1
            seenOutputDir=$2
            seenRepo=$3
            seenVersion=$4
            seenAsset=$5
            [[ "${seenVersion}" == "latest" ]] || return 1
            mkdir -p "${seenOutputDir}"
            printf -- '- name: openai\n' >"${seenOutputDir}/${seenAsset}"
        }
        downloadDLCPlainYAML "${dlcCorePath}" || return 1
        [[ "${seenRepo}" == "v2fly/domain-list-community" ]]
        [[ "${seenAsset}" == "dlc.dat_plain.yml" ]]
        [[ -s "${dlcTarget}" ]]
    )
    (
        local dlcRoot="${routingRoot}/dlc-commit"
        local dlcCorePath="${dlcRoot}/core"
        local dlcTarget="${dlcCorePath}/dlc.dat_plain.yml"
        mkdir -p "${dlcCorePath}"
        downloadGitHubReleaseAsset() {
            [[ "${1:-}" == "-P" ]] || return 1
            mkdir -p "$2"
            printf -- '- name: openai\n' >"$2/$5"
        }
        commitGeneratedFile() {
            return 1
        }
        if downloadDLCPlainYAML "${dlcCorePath}" 2>/dev/null; then
            return 1
        fi
        [[ ! -e "${dlcTarget}" ]]
        [[ ! -e "${dlcTarget}.tmp" ]]
    )
    (
        local unsafeRoot="${routingRoot}/dlc-unsafe"
        local downloadCalled=
        mkdir -p "${unsafeRoot}/child"
        cd "${unsafeRoot}/child"
        downloadFile() {
            downloadCalled=1
            return 1
        }
        if downloadDLCPlainYAML "../outside-core" 2>/dev/null; then
            return 1
        fi
        [[ -z "${downloadCalled}" ]]
        [[ ! -e "${unsafeRoot}/outside-core" ]]
    )
    originalContent=$(<"${singBoxConfigPath}test_route.json")
    if updateRoutingJsonConfig "${singBoxConfigPath}test_route.json" '.route.rules = [' 2>/dev/null; then
        return 1
    fi
    [[ "$(<"${singBoxConfigPath}test_route.json")" == "${originalContent}" ]]
    [[ ! -e "${singBoxConfigPath}test_route.json.tmp" ]]
    ! compgen -G "${singBoxConfigPath}.test_route.json.*" >/dev/null
    (
        autoRead() { printf -v "$3" 'y'; }
        printf '{bad-json\n' >"${singBoxConfigPath}bad_history_route.json"
        if addSingBoxRouteRule "test_outbound" "example.net" "bad_history_route" 2>/dev/null; then
            exit 1
        fi
    )
    rm -f "${singBoxConfigPath}bad_history_route.json"
    addSingBoxIPRouteRule "block_ip_outbound" "1.1.1.0/24,cn" "block_ip_route"
    jq -e '
      .route.rules[0].rule_set == ["geoip_cn_block_ip_route"] and
      .route.rule_set[0].url == "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs" and
      .route.rules[1].ip_cidr == ["1.1.1.0/24"] and
      all(.route.rules[]; .action == "reject") and
      ([.route.rules[]?.ip_cidr[]?] | index("geoip:cn") | not)
    ' "${singBoxConfigPath}block_ip_route.json" >/dev/null
    addSingBoxIPRouteRule "block_ip_outbound" "2.2.2.2" "block_ip_route"
    jq -e '
      .route.rules[0].rule_set == ["geoip_cn_block_ip_route"] and
      .route.rules[1].ip_cidr == ["1.1.1.0/24", "2.2.2.2"]
    ' "${singBoxConfigPath}block_ip_route.json" >/dev/null
    printf '{bad-json\n' >"${singBoxConfigPath}bad_ip_route.json"
    if addSingBoxIPRouteRule "block_ip_outbound" "2.2.2.2" "bad_ip_route" 2>/dev/null; then
        return 1
    fi
    rm -f "${singBoxConfigPath}bad_ip_route.json"
    cat >"${singBoxConfigPath}block_ip_outbound_route.json" <<'JSON'
{"route":{"rules":[{"action":"reject","domain":["example.com"]},{"outbound":"keep_outbound","domain":["keep.example.com"]}]}}
JSON
    removeSingBoxRouteRule "block_ip_outbound"
    jq -e '
      (.route.rules | length) == 1 and
      .route.rules[0].outbound == "keep_outbound"
    ' "${singBoxConfigPath}block_ip_outbound_route.json" >/dev/null
    originalContent=$(<"${singBoxConfigPath}block_ip_outbound_route.json")
    if updateRoutingJsonConfig "${singBoxConfigPath}block_ip_outbound_route.json" '.route.rules = [' 2>/dev/null; then
        return 1
    fi
    [[ "$(<"${singBoxConfigPath}block_ip_outbound_route.json")" == "${originalContent}" ]]
    [[ ! -e "${singBoxConfigPath}block_ip_outbound_route.json.tmp" ]]
    printf '{bad-json\n' >"${singBoxConfigPath}block_ip_outbound_route.json"
    if removeSingBoxRouteRule "block_ip_outbound" 2>/dev/null; then
        return 1
    fi
    rm -f "${singBoxConfigPath}block_ip_outbound_route.json"
    addSingBoxGeoIPRouteRule "block_ip_outbound" "cn" "cn_block_ip_route"
    jq -e '
      .route.rules[0].rule_set == ["geoip_cn_cn_block_ip_route"] and
      .route.rules[0].action == "reject" and
      .route.rule_set[0].format == "binary" and
      .route.rule_set[0].http_client == {engine:"go"} and
      (.route.rule_set[0] | has("download_detour") | not)
    ' "${singBoxConfigPath}cn_block_ip_route.json" >/dev/null
    addSingBoxOutbound "01_direct_outbound"
    jq -e '.outbounds[0].tag == "01_direct_outbound"' "${singBoxConfigPath}01_direct_outbound.json" >/dev/null
    addSingBoxOutbound "IPv6_out"
    jq -e '.outbounds[0].domain_resolver.server == "padm-local" and .outbounds[0].domain_resolver.strategy == "ipv6_only" and (.outbounds[0].domain_strategy | not)' "${singBoxConfigPath}IPv6_out.json" >/dev/null
    jq -e '[.dns.servers[] | select(.tag == "padm-local" and .type == "local")] | length == 1' "${singBoxConfigPath}dns.json" >/dev/null
    addSingBoxOutbound "block_domain_outbound"
    [[ ! -e "${singBoxConfigPath}block_domain_outbound.json" ]]
    addXrayOutbound "IPv4_outbound"
    jq -e '
      .outbounds[0].protocol == "freedom" and
      .outbounds[0].settings.domainStrategy == "ForceIPv4" and
      .outbounds[0].tag == "IPv4_outbound"
    ' "${configPath}IPv4_outbound.json" >/dev/null
    addXrayOutbound "direct_outbound"
    jq -e '
      .outbounds[0].protocol == "freedom" and
      .outbounds[0].settings.domainStrategy == "UseIP"
    ' "${configPath}direct_outbound.json" >/dev/null
    addXrayOutbound "blackhole_outbound"
    jq -e '.outbounds[0].protocol == "blackhole"' "${configPath}blackhole_outbound.json" >/dev/null
    socks5RoutingOutboundIP="127.0.0.1"
    socks5RoutingOutboundPort=1080
    socks5RoutingOutboundUserName="user"
    socks5RoutingOutboundPassword="pass"
    (
        local PADM_XRAY_CONF_DIR="${configPath}/" coreInstallType=1
        local config="${configPath}socks5_outbound.json" version=v25.9.11 expected stageDir
        local stageRoot="${routingRoot}/socks-stage"
        mkdir -p "${stageRoot}" || exit 1
        coreXrayCurrentVersion() { printf '%s\n' "${version}"; }
        menuLine() { printf '%s\n' "$*"; }
        addXrayOutbound "socks5_outbound" || exit 1
        jq -e '
            .outbounds[0].settings == {servers:[{address:"127.0.0.1", port:1080, users:[{user:"user", pass:"pass"}]}]}
        ' "${config}" >/dev/null || exit 1
        cp "${config}" "${stageRoot}/legacy.json" || exit 1
        stageDir=$(stageXrayManagedSocksConfig v26.12.31 "${stageRoot}/upgrade") || exit 1
        [[ "${stageDir}" == "${stageRoot}/upgrade" && ! -L "${stageDir}/socks5_outbound.json" ]] || exit 1
        cmp -s "${config}" "${stageRoot}/legacy.json" || exit 1
        [[ -L "${stageDir}/IPv4_outbound.json" ]] || exit 1
        jq -e '
            .outbounds[0].settings == {address:"127.0.0.1", port:1080, user:"user", pass:"pass"}
        ' "${stageDir}/socks5_outbound.json" >/dev/null || exit 1
        version=v26.12.31
        addXrayOutbound "socks5_outbound" || exit 1
        jq -e --slurp '.[0] == .[1]' "${config}" "${stageDir}/socks5_outbound.json" >/dev/null || exit 1
        expected=$(showXrayRoutingRules socks5_outbound) || exit 1
        [[ "${expected}" == *'127.0.0.1'* && "${expected}" == *'1080'* ]] || exit 1
        stageDir=$(stageXrayManagedSocksConfig v25.9.11 "${stageRoot}/downgrade") || exit 1
        jq -e --slurp '.[0] == .[1]' "${stageRoot}/legacy.json" "${stageDir}/socks5_outbound.json" >/dev/null || exit 1
        updateRoutingJsonConfig "${config}" '.outbounds[0].settings.level = 2' || exit 1
        stageDir=$(stageXrayManagedSocksConfig v25.9.11 "${stageRoot}/custom") || exit 1
        [[ -z "${stageDir}" && ! -e "${stageRoot}/custom" ]]
    ) || return 1
    writeRoutingJsonConfig "${configPath}socks5_outbound.json" <<'JSON'
{"outbounds":[{"protocol":"socks","tag":"old"}]}
JSON
    socks5RoutingOutboundPort=
    if addXrayOutbound "socks5_outbound" 2>/dev/null; then
        return 1
    fi
    jq -e '.outbounds[0].tag == "old"' "${configPath}socks5_outbound.json" >/dev/null
    [[ ! -e "${configPath}socks5_outbound.json.tmp" ]]
    writeSocks5InboundConfig "${singBoxConfigPath}20_socks5_inbounds.json" 1081 "socks-user"
    jq -e '
      .inbounds[0].listen_port == 1081 and
      .inbounds[0].users[0].username == "socks-user" and
      .inbounds[0].users[0].password == "socks-user"
    ' "${singBoxConfigPath}20_socks5_inbounds.json" >/dev/null
    originalContent=$(<"${singBoxConfigPath}20_socks5_inbounds.json")
    if writeSocks5InboundConfig "${singBoxConfigPath}20_socks5_inbounds.json" '' "broken" 2>/dev/null; then
        return 1
    fi
    [[ "$(<"${singBoxConfigPath}20_socks5_inbounds.json")" == "${originalContent}" ]]
    [[ ! -e "${singBoxConfigPath}20_socks5_inbounds.json.tmp" ]]
    readConfigWarpReg() {
        address="172.16.0.2/32"
        secretKeyWarpReg="warp-secret"
        publicKeyWarpReg="warp-public"
        if [[ -z ${reservedWarpReg+x} ]]; then
            reservedWarpReg='[1,2,3]'
        fi
    }
    initHysteria2Network() {
        hysteria2ClientDownloadSpeed=120
        hysteria2ClientUploadSpeed=60
    }
    initXrayClients() {
        printf '[{"password":"user-pass","name":"user-singbox_hysteria2"}]\n'
    }
    addSingBoxWireGuardEndpoints IPv4
    jq -e '
      .endpoints[0].tag == "wireguard_endpoints_IPv4" and
      .endpoints[0].private_key == "warp-secret" and
      .endpoints[0].peers[0].reserved == [1,2,3]
    ' "${singBoxConfigPath}wireguard_endpoints_IPv4.json" >/dev/null
    (
        local sample version
        getSingBoxCurrentVersion() { printf '%s\n' "${version}"; }
        for sample in v1.14.12-padm.2:true v1.15.0-beta.4-padm.1:true v1.15.0-beta.5-padm.1:false v1.15.0:false; do
            version=${sample%:*}
            addSingBoxWireGuardEndpoints IPv4 || exit 1
            jq -e --argjson present "${sample#*:}" '
              .endpoints[0].peers[0] |
              if $present then .allowed_ips == ["0.0.0.0/0","::/0"] else has("allowed_ips") | not end
            ' "${singBoxConfigPath}wireguard_endpoints_IPv4.json" >/dev/null || exit 1
        done
    ) || return 1
    originalContent=$(<"${singBoxConfigPath}wireguard_endpoints_IPv4.json")
    reservedWarpReg=
    if addSingBoxWireGuardEndpoints IPv4 2>/dev/null; then
        return 1
    fi
    [[ "$(<"${singBoxConfigPath}wireguard_endpoints_IPv4.json")" == "${originalContent}" ]]
    [[ ! -e "${singBoxConfigPath}wireguard_endpoints_IPv4.json.tmp" ]]
    unset -f readConfigWarpReg initHysteria2Network initXrayClients
    hysteriaPort=23456
    rm -f "${singBoxConfigPath}dns.json"
    setSniffRouting
    jq -e '.route.rules[0].action == "sniff"' "${singBoxConfigPath}sniff.json" >/dev/null
    jq -e '
      [.dns.servers[] | select(.tag == "padm-local" and .type == "local")] | length == 1
    ' "${singBoxConfigPath}dns.json" >/dev/null
    initSingBoxLocalDNSConfig
    jq -e '
      [.dns.servers[] | select(.tag == "padm-local" and .type == "local")] | length == 1
    ' "${singBoxConfigPath}dns.json" >/dev/null
    printf '%s\n' '{"dns":{"servers":[{"tag":"custom","type":"udp","server":"1.1.1.1"}]},"route":{"final":"direct"}}' >"${singBoxConfigPath}dns.json"
    initSingBoxLocalDNSConfig
    jq -e '
      any(.dns.servers[]; .tag == "custom") and
      any(.dns.servers[]; .tag == "padm-local" and .type == "local") and
      .route.final == "direct"
    ' "${singBoxConfigPath}dns.json" >/dev/null
    rm -f "${singBoxConfigPath}dns.json"
    printf '%s\n' '{"dns":{"servers":[{"tag":"padm-local","type":"udp","server":"1.1.1.1"}]}}' >"${singBoxConfigPath}resolver.json"
    originalContent=$(<"${singBoxConfigPath}resolver.json")
    if initSingBoxLocalDNSConfig 2>/dev/null; then
        return 1
    fi
    [[ "$(<"${singBoxConfigPath}resolver.json")" == "${originalContent}" ]]
    [[ ! -e "${singBoxConfigPath}dns.json" ]]
    printf '%s\n' '{"dns":{"servers":[{"tag":"padm-local","type":"local"}]}}' >"${singBoxConfigPath}resolver.json"
    initSingBoxLocalDNSConfig
    [[ ! -e "${singBoxConfigPath}dns.json" ]]
    addSingBoxDNSConfig "1.1.1.1" "cross-shard.example.com"
    jq -e '
      ([.dns.servers[]? | select(.tag == "padm-local")] | length) == 0 and
      .route.default_domain_resolver == "padm-local"
    ' "${singBoxConfigPath}dns.json" >/dev/null
    jq -s -e '
      [.[].dns.servers[]? | select(.tag == "padm-local" and .type == "local")] | length == 1
    ' "${singBoxConfigPath}"*.json >/dev/null
    (
        local coreInstallType=2 configPath='' reloadCount=0
        local resolverBefore dnsBefore
        resolverBefore=$(<"${singBoxConfigPath}resolver.json")
        reloadCore() {
            reloadCount=$((reloadCount + 1))
            initSingBoxLocalDNSConfig check
        }
        removeUnlockDNS
        [[ "${reloadCount}" == 1 ]]
        jq -e 'all(.dns.servers[]?; .tag != "padm-local" and .tag != "padm-dnsRouting")' "${singBoxConfigPath}dns.json" >/dev/null
        [[ "$(<"${singBoxConfigPath}resolver.json")" == "${resolverBefore}" ]]
        addSingBoxDNSConfig "203.0.113.10" "cross-shard.example.com" predefined
        removeUnlockSNI
        [[ "${reloadCount}" == 2 ]]
        jq -e 'all(.dns.servers[]?; .tag != "padm-local" and .tag != "padm-hosts")' "${singBoxConfigPath}dns.json" >/dev/null
        [[ "$(<"${singBoxConfigPath}resolver.json")" == "${resolverBefore}" ]]

        addSingBoxDNSConfig "1.1.1.1" "cross-shard.example.com"
        dnsBefore=$(<"${singBoxConfigPath}dns.json")
        initSingBoxLocalDNSConfig() { return 1; }
        regressionExpectStatus 1 removeUnlockDNS
        [[ "${reloadCount}" == 2 ]]
        [[ "$(<"${singBoxConfigPath}dns.json")" == "${dnsBefore}" ]]
        [[ "$(<"${singBoxConfigPath}resolver.json")" == "${resolverBefore}" ]]
    )
    printf '%s\n' '{"dns":{"servers":[{"tag":"padm-local","type":"local"}]}}' >"${singBoxConfigPath}resolver-duplicate.json"
    if initSingBoxLocalDNSConfig 2>/dev/null; then
        return 1
    fi
    rm -f "${singBoxConfigPath}resolver-duplicate.json"
    rm -f "${singBoxConfigPath}resolver.json"
    initSingBoxLocalDNSConfig
    setStrategyRouting socks5_inbound ipv6_only
    jq -e '
      .route.rules[0].inbound == "socks5_inbound" and
      .route.rules[0].strategy == "ipv6_only"
    ' "${singBoxConfigPath}strategy_ipv6_only_socks5_inbound.json" >/dev/null
    writeRoutingJsonConfig "${singBoxConfigPath}socks5_outbound.json" <<'JSON'
{"outbounds":[{"type":"socks","tag":"old"}]}
JSON
    if writeRoutingJsonConfig "${singBoxConfigPath}socks5_outbound.json" <<'JSON' 2>/dev/null
{"outbounds":[{"type":"socks","tag":"broken","server_port":}]}
JSON
    then
        return 1
    fi
    jq -e '.outbounds[0].tag == "old"' "${singBoxConfigPath}socks5_outbound.json" >/dev/null
    [[ ! -e "${singBoxConfigPath}socks5_outbound.json.tmp" ]]
    ! compgen -G "${singBoxConfigPath}.socks5_outbound.json.*" >/dev/null
    cat >"${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json" <<'JSON'
{"inbounds":[{"tls":{"reality":{"handshake":{"server":"nodejs.org"}}}}]}
JSON
    cat >"${singBoxConfigPath}socks5_outbound.json" <<'JSON'
{"outbounds":[{"type":"socks","tag":"socks5_outbound","server":"example.net","server_port":1080}]}
JSON
    addSingBoxDNSConfig "1.1.1.1" "openai,example.com"
    jq -e '
      .dns.rules[0].type == "logical" and .dns.rules[0].mode == "or" and
      .dns.rules[0].rules == [{domain_suffix:["example.com"]},{rule_set:["geosite_openai_dns"]}] and
      .dns.rules[0].action == "route" and
      (.dns.servers[] | select(.tag == "padm-local" and .type == "local")) and
      (.dns.servers[] | select(.tag == "padm-dnsRouting" and .type == "udp" and .server == "1.1.1.1")) and
      .route.default_domain_resolver == "padm-local" and
      (.route.rules[]? | select(.action == "resolve" and .server == "padm-dnsRouting")) and
      (.dns.rules[0].domain_regex | not) and
      .route.rule_set[0].format == "binary" and
      .route.rule_set[0].http_client == {engine:"go"} and
      (.route.rule_set[0] | has("download_detour") | not)
    ' "${singBoxConfigPath}dns.json" >/dev/null
    jq -e '.inbounds[0].tls.reality.handshake.domain_resolver? | not' "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json" >/dev/null
    jq -e '.outbounds[0].domain_resolver? | not' "${singBoxConfigPath}socks5_outbound.json" >/dev/null
    addSingBoxDNSConfig "1.1.1.1" "example.com,keyword:video"
    jq -e '.dns.rules[0].domain_keyword == ["video"] and
      .dns.rules[0].domain_suffix == ["example.com"] and
      any(.route.rules[]; .domain_keyword == ["video"] and .action == "resolve")' \
        "${singBoxConfigPath}dns.json" >/dev/null || { printf 'routing-keyword-fail:sing-box-dns\n' >&2; return 1; }
    originalContent=$(<"${singBoxConfigPath}dns.json")
    ! addSingBoxDNSConfig "203.0.113.10" "keyword:video" predefined >/dev/null 2>&1 || { printf 'routing-keyword-fail:sing-box-hosts-accepted\n' >&2; return 1; }
    [[ "$(<"${singBoxConfigPath}dns.json")" == "${originalContent}" ]] || { printf 'routing-keyword-fail:sing-box-hosts-modified\n' >&2; return 1; }
    addSingBoxDNSConfig "203.0.113.10" "example.org" "predefined"
    jq -e '
      .dns.rules[0].domain == ["example.org"] and
      (.dns.rules[0].domain_suffix | not) and
      .route.default_domain_resolver == "padm-local" and
      (.route.rules[]? | select(.action == "resolve" and .server == "padm-hosts")) and
      (.dns.rules[0].domain_regex | not) and
      (.dns.servers[] | select(.tag == "padm-hosts") | .predefined["example.org"] == "203.0.113.10") and
      any(.dns.servers[]; .tag == "padm-dnsRouting") and
      any(.route.rules[]; .server == "padm-dnsRouting" and .type == "logical" and
          .mode == "and" and .rules[1] == {domain:["example.org"],invert:true})
    ' "${singBoxConfigPath}dns.json" >/dev/null
    originalContent=$(<"${singBoxConfigPath}dns.json")
    local invalidHostRule
    for invalidHostRule in 'domain:example.org' 'geosite:openai' 'keyword:video' 'domain:bad"key.example' '127.0.0.10'; do
        regressionExpectStatus 1 addSingBoxDNSConfig "203.0.113.11" "${invalidHostRule}" predefined >/dev/null 2>&1
        [[ "$(<"${singBoxConfigPath}dns.json")" == "${originalContent}" ]] || return 1
    done
    regressionExpectStatus 1 addSingBoxDNSConfig '999.0.0.1' full:example.org predefined >/dev/null 2>&1
    [[ "$(<"${singBoxConfigPath}dns.json")" == "${originalContent}" ]] || return 1
    addSingBoxDNSConfig "2001:db8::10" ' FULL:API.Example.Org , api.example.org ' predefined
    jq -e '.dns.rules[0].domain == ["api.example.org"] and
      any(.dns.servers[]; .tag == "padm-hosts" and .predefined == {"api.example.org":"2001:db8::10"})' \
      "${singBoxConfigPath}dns.json" >/dev/null
    printf '{"dns":{"servers":["old-xray"]}}\n' >"${configPath}11_dns.json"
    if writeRoutingJsonConfig "${configPath}11_dns.json" <<'JSON' 2>/dev/null
{"dns":{"servers":[}
JSON
    then
        return 1
    fi
    jq -e '.dns.servers == ["old-xray"]' "${configPath}11_dns.json" >/dev/null
    [[ ! -e "${configPath}11_dns.json.tmp" ]]
    ! compgen -G "${configPath}.11_dns.json.*" >/dev/null
    printf '{"dns":{"servers":["old-sing"]}}\n' >"${singBoxConfigPath}dns.json"
    if writeRoutingJsonConfig "${singBoxConfigPath}dns.json" <<'JSON' 2>/dev/null
{"dns":{"servers":[}
JSON
    then
        return 1
    fi
    jq -e '.dns.servers == ["old-sing"]' "${singBoxConfigPath}dns.json" >/dev/null
    [[ ! -e "${singBoxConfigPath}dns.json.tmp" ]]
    coreInstallType=1
    printf '{"dns":{"servers":["custom"]}}\n' >"${configPath}11_dns.json"
    rm -f "${configPath}dns_routing.state"
    ( removeUnlockDNS ) || return 1
    jq -e '.dns.servers == ["custom"]' "${configPath}11_dns.json" >/dev/null
    [[ ! -e "${configPath}dns_routing.state" ]]
    coreInstallType=2
    printf '{"dns":{"servers":["custom"]}}\n' >"${singBoxConfigPath}dns.json"
    ( removeUnlockSNI ) || return 1
    jq -e '.dns.servers[0] == "custom" and any(.dns.servers[] | objects; .tag == "padm-local" and .type == "local")' "${singBoxConfigPath}dns.json" >/dev/null
    coreInstallType=1
    cat >"${configPath}02_sniffing_inbounds.json" <<'JSON'
{"inbounds":[
  {"tag":"first","settings":{"network":"tcp"},"sniffing":{"enabled":false,"metadataOnly":true,"routeOnly":true,"destOverride":["http","fakedns"],"domainsExcluded":["keep.example"]}},
  {"tag":"second","settings":{"network":"udp"},"sniffing":{"enabled":false,"metadataOnly":true,"routeOnly":false,"destOverride":["tls"],"domainsExcluded":["second.example"]}}
]}
JSON
    printf '{"inbounds":[{"settings":{}}]}
' >"${configPath}03_sniffing_inbounds.json"
    printf '{"inbounds":[]}\n' >"${configPath}04_empty_inbounds.json"
    printf '{"routing":{"rules":[]}}\n' >"${configPath}05_no_inbounds.json"
    originalContent=$(<"${configPath}02_sniffing_inbounds.json")
    if updateRoutingJsonConfig "${configPath}02_sniffing_inbounds.json" '.inbounds[0].sniffing = [' 2>/dev/null; then
        return 1
    fi
    [[ "$(<"${configPath}02_sniffing_inbounds.json")" == "${originalContent}" ]]
    [[ ! -e "${configPath}02_sniffing_inbounds.json.tmp" ]]
    installSniffing
    jq -e '
      .inbounds == [
        {tag:"first",settings:{network:"tcp"},sniffing:{enabled:true,metadataOnly:false,routeOnly:true,destOverride:["fakedns","http","quic","tls"],domainsExcluded:["keep.example"]}},
        {tag:"second",settings:{network:"udp"},sniffing:{enabled:true,metadataOnly:false,routeOnly:false,destOverride:["http","quic","tls"],domainsExcluded:["second.example"]}}
      ]
    ' "${configPath}02_sniffing_inbounds.json" >/dev/null
    jq -e '
      .inbounds[0].sniffing.enabled == true and
      .inbounds[0].sniffing.metadataOnly == false and
      (.inbounds[0].sniffing.destOverride | sort) == ["http", "quic", "tls"]
    ' "${configPath}03_sniffing_inbounds.json" >/dev/null
    jq -e '.inbounds == []' "${configPath}04_empty_inbounds.json" >/dev/null
    jq -e '. == {routing:{rules:[]}}' "${configPath}05_no_inbounds.json" >/dev/null
    printf '{"inbounds":{}}\n' >"${configPath}06_invalid_inbounds.json"
    regressionExpectStatus 1 installSniffing >/dev/null 2>&1 || return 1
    jq -e '. == {inbounds:{}}' "${configPath}06_invalid_inbounds.json" >/dev/null
    rm -f "${configPath}06_invalid_inbounds.json"
    updateRoutingJsonConfig "${configPath}02_sniffing_inbounds.json" 'del(.inbounds[].sniffing)'
    updateRoutingJsonConfig "${configPath}03_sniffing_inbounds.json" 'del(.inbounds[0].sniffing)'
    jq -e 'all(.inbounds[]; .sniffing | not)' "${configPath}02_sniffing_inbounds.json" >/dev/null
    jq -e '.inbounds[0].sniffing | not' "${configPath}03_sniffing_inbounds.json" >/dev/null
    coreInstallType=
    cat >"${configPath}09_routing.json" <<'JSON'
{"routing":{"rules":[{"outboundTag":"old","domain":["domain:old.example"]}]}}
JSON
    originalContent=$(<"${configPath}09_routing.json")
    if updateRoutingJsonConfig "${configPath}09_routing.json" '.routing.rules = [' 2>/dev/null; then
        return 1
    fi
    [[ "$(<"${configPath}09_routing.json")" == "${originalContent}" ]]
    [[ ! -e "${configPath}09_routing.json.tmp" ]]
    printf '{bad-json\n' >"${configPath}09_routing.json"
    if unInstallRouting blackhole_out outboundTag 2>/dev/null; then
        return 1
    fi
    cat >"${configPath}09_routing.json" <<'JSON'
{"routing":{"rules":[{"outboundTag":"blackhole_out","domain":["geosite:cn","domain:custom.example"]},{"outboundTag":"blackhole_out","domain":["geosite:cn"]},{"outboundTag":"blackhole_ip_out","ip":["geoip:cn","203.0.113.0/24"]},{"outboundTag":"blackhole_ip_out","ip":["geoip:cn"]},{"outboundTag":"keep_out","domain":["domain:keep.example"]}]}}
JSON
    removeXrayRegionalRules
    jq -e '
      (.routing.rules | length) == 3 and
      ([.routing.rules[] | select(.outboundTag == "blackhole_out") | .domain[]] | . == ["domain:custom.example"]) and
      ([.routing.rules[] | select(.outboundTag == "blackhole_ip_out") | .ip[]] | . == ["203.0.113.0/24"]) and
      .routing.rules[2].outboundTag == "keep_out"
    ' "${configPath}09_routing.json" >/dev/null
    addXrayBTBlockRule
    jq -e '.routing.rules[] | select(.outboundTag == "blackhole_out" and (.protocol | index("bittorrent")))' "${configPath}09_routing.json" >/dev/null
    cat >"${configPath}09_routing.json" <<'JSON'
{"routing":{"rules":[
  {"type":"field","outboundTag":"blackhole_out","protocol":["bittorrent","http"],"domain":["full:keep.example"],"network":"tcp"},
  {"outboundTag":"blackhole_out","protocol":["bittorrent"]},
  {"outboundTag":"keep_out","protocol":["bittorrent","http"]},
  {"outboundTag":"blackhole_out","domain":["domain:ordinary.example"]}
]}}
JSON
    unInstallRouting blackhole_out outboundTag bittorrent || return 1
    jq -e '.routing.rules == [
      {type:"field",outboundTag:"blackhole_out",protocol:["http"],domain:["full:keep.example"],network:"tcp"},
      {outboundTag:"keep_out",protocol:["bittorrent","http"]},
      {outboundTag:"blackhole_out",domain:["domain:ordinary.example"]}
    ]' "${configPath}09_routing.json" >/dev/null
    coreInstallType=2
    addSingBoxBTBlockRule
    hasSingBoxBTBlockRule
    accessControlBackupCreate
    [[ -d "$(accessControlBackupDir)/xray" ]]
    [[ -d "$(accessControlBackupDir)/sing-box" ]]
    coreInstallType=1
    cat >"${configPath}09_routing.json" <<'JSON'
{"routing":{"rules":[]}}
JSON
    addXrayRouting blackhole_out outboundTag "example.com"
    jq -e '.routing.rules[] | select(.outboundTag == "blackhole_out") | .domain == ["domain:example.com"]' "${configPath}09_routing.json" >/dev/null
    addXrayRouting allow_domain_direct_outbound outboundTag "full:api.example.com,keyword:video" top
    jq -e '.routing.rules[0].outboundTag == "allow_domain_direct_outbound" and
      (.routing.rules[0].domain | index("full:api.example.com")) and
      (.routing.rules[0].domain | index("video")) and
      (.routing.rules[0].domain | index("keyword:video") | not)' \
        "${configPath}09_routing.json" >/dev/null || { printf 'routing-keyword-fail:xray-route\n' >&2; return 1; }
    addXrayIPRouting blackhole_ip_out outboundTag "cn,1.1.1.0/24"
    jq -e '.routing.rules[] | select(.outboundTag == "blackhole_ip_out") | .ip == ["geoip:cn", "1.1.1.0/24"]' "${configPath}09_routing.json" >/dev/null
    addXrayIPRouting blackhole_ip_out outboundTag "geoip:cn,203.0.113.0/24,203.0.113.0/32,11.1.1.0/24"
    addXrayIPRouting blackhole_ip_out outboundTag " GEOIP:CN ,203.0.113.0/2,203.0.113.0/2,1.1.1.0/24"
    jq -e '
      [.routing.rules[] | select(.outboundTag == "blackhole_ip_out") | .ip] |
      length == 1 and .[0] == ["geoip:cn", "1.1.1.0/24", "203.0.113.0/24", "203.0.113.0/32", "11.1.1.0/24", "203.0.113.0/2"]
    ' "${configPath}09_routing.json" >/dev/null || { printf 'routing-ip-fail:exact-dedupe\n' >&2; return 1; }
    (
        local invalidRoot="${routingRoot}/xray-invalid-ip"
        local configPath="${invalidRoot}/"
        local originalInvalidHash
        mkdir -p "${configPath}"
        printf '{"routing":{"rules":[{"outboundTag":"blackhole_ip_out","ip":["11.1.1.0/24"]}]}}\n' >"${configPath}09_routing.json"
        addXrayIPRouting blackhole_ip_out outboundTag "1.1.1.0/24,11.1.1.0/24" || return 1
        jq -e '.routing.rules[0].ip == ["11.1.1.0/24", "1.1.1.0/24"]' "${configPath}09_routing.json" >/dev/null || return 1
        originalInvalidHash=$(sha256sum "${configPath}09_routing.json")
        for invalidIP in '' ',' ' , , ' 'bad-ip' '1.2.3.4/33' 'geoip:us'; do
            regressionExpectStatus 1 addXrayIPRouting blackhole_ip_out outboundTag "${invalidIP}" >/dev/null 2>&1 || return 1
            [[ "$(sha256sum "${configPath}09_routing.json")" == "${originalInvalidHash}" ]] || return 1
        done
        local configPath="${invalidRoot}/missing/"
        mkdir -p "${configPath}"
        for invalidIP in '' ' , , ' 'bad-ip' '1.2.3.4/33'; do
            regressionExpectStatus 1 addXrayIPRouting blackhole_ip_out outboundTag "${invalidIP}" >/dev/null 2>&1 || return 1
            [[ ! -e "${configPath}09_routing.json" ]] || return 1
        done
    )
    [[ "$(validateAccessIPList '1.1.1.1, 1.1.1.1,2001:db8::/32,cn')" == "1.1.1.1,2001:db8::/32,cn" ]]
    [[ "$(validateAccessIPList 'geoip:cn,CN')" == "cn" ]]
    [[ "$(validateAccessIPList '0.0.0.0/0,255.255.255.255/32,::/0,::1,2001:DB8::/128,1:2:3:4:5:6:7:8/128,CN,cn')" == \
        '0.0.0.0/0,255.255.255.255/32,::/0,::1,2001:db8::/128,1:2:3:4:5:6:7:8/128,cn' ]]
    local invalidIP
    for invalidIP in 'bad-ip' '999.256.1.1/99,2001:::bad/999' '256.0.0.1' '1.2.3.4/33' \
        '1.2.3.4/-1' '1.2.3.4/24/1' '1.2.3' '1.2.3.4.5' '2001:::bad' '2001::db8::1' \
        '2001:db8:1:2:3:4:5' '2001:db8:1:2:3:4:5:6:7' '2001:12345::1' '2001:db8::/129' \
        '2001:db8::/32/1' '2001:db8::/x' ':2001:db8::1' '2001:db8::1:' 'deadbeef' '::ffff:1.2.3.4'; do
        ! validateAccessIPList "${invalidIP}" >/dev/null || return 1
    done
    runRoutingKeywordDNSRegression
    runAccessControlMatcherRegression
    runSocks5InboundMatcherRegression
    runSNIRoutingCancelRegression
}

runSocks5InboundMatcherRegression() (
    local root="${TMP_DIR}/socks5-inbound-matchers"
    local configPath= singBoxConfigPath="${root}/" coreInstallType=2
    local domains="geosite:openai,domain:example.com,full:api.example.com,keyword:track"
    local allowAll=n history=n originalSources='["10.0.0.1","10.0.0.2"]'
    local sourceGuard="${singBoxConfigPath}00_00_socks5_source_route.json"
    local expectedGuard='{"route":{"rules":[{"type":"logical","mode":"and","rules":[{"inbound":["socks5_inbound"]},{"source_ip_cidr":["10.0.0.1","10.0.0.2"],"invert":true}],"action":"reject"}]}}'
    mkdir -p "${singBoxConfigPath}"
    autoRead() {
        case "$1" in
        socks5_inbound_source_ips) printf -v "$3" '10.0.0.1,10.0.0.2' ;;
        socks5_inbound_allow_all) printf -v "$3" '%s' "${allowAll}" ;;
        socks5_inbound_domains) printf -v "$3" '%s' "${domains}" ;;
        singbox_route_history) printf -v "$3" '%s' "${history}" ;;
        *) return 1 ;;
        esac
    }
    setSocks5InboundRouting || return 1
    jq -e --argjson sources "${originalSources}" '
        .route.rules[0].type == "logical" and .route.rules[0].mode == "and" and
        .route.rules[0].outbound == "01_direct_outbound" and
        (.route.rules[0] | has("inbound") or has("source_ip_cidr") | not) and
        .route.rules[0].rules[0] == {inbound:["socks5_inbound"], source_ip_cidr:$sources} and
        .route.rules[0].rules[1].type == "logical" and .route.rules[0].rules[1].mode == "or" and
        .route.rules[0].rules[1].rules[0].domain == ["api.example.com"] and
        .route.rules[0].rules[1].rules[0].domain_suffix == ["example.com"] and
        .route.rules[0].rules[1].rules[0].domain_keyword == ["track"] and
        .route.rules[0].rules[1].rules[1].rule_set == ["geosite_openai_socks5_02_inbound_route"] and
        all(.route.rules[0].rules[] | recurse(.rules[]?); has("action") or has("outbound") | not)
    ' "${singBoxConfigPath}socks5_02_inbound_route.json" >/dev/null || return 1
    jq -e --argjson guard "${expectedGuard}" '. == $guard' "${sourceGuard}" >/dev/null || return 1
    domains=full:new.example.com history=y
    setSocks5InboundRouting addRules || return 1
    jq -e --argjson sources "${originalSources}" '
        .route.rules[0].rules[0].source_ip_cidr == $sources and
        .route.rules[0].rules[1].rules[0].domain == ["api.example.com", "new.example.com"] and
        .route.rules[0].rules[1].rules[1].rule_set == ["geosite_openai_socks5_02_inbound_route"] and
        all(.route.rules[0].rules[] | recurse(.rules[]?); has("action") or has("outbound") | not)
    ' "${singBoxConfigPath}socks5_02_inbound_route.json" >/dev/null || return 1
    jq -e --argjson guard "${expectedGuard}" '. == $guard' "${sourceGuard}" >/dev/null || return 1
    rm "${sourceGuard}"
    domains=domain:example.com history=n
    setSocks5InboundRouting addRules || return 1
    jq -e --argjson sources "${originalSources}" '
        .route.rules == [{domain_suffix:["example.com"], outbound:"01_direct_outbound",
                          inbound:["socks5_inbound"], source_ip_cidr:$sources}]
    ' "${singBoxConfigPath}socks5_02_inbound_route.json" >/dev/null || return 1
    jq -e --argjson guard "${expectedGuard}" '. == $guard' "${sourceGuard}" >/dev/null || return 1
    allowAll=y
    setSocks5InboundRouting addRules || return 1
    jq -e --argjson sources "${originalSources}" '
        .route.rules == [{outbound:"01_direct_outbound", inbound:["socks5_inbound"], source_ip_cidr:$sources}]
    ' "${singBoxConfigPath}socks5_02_inbound_route.json" >/dev/null || return 1
    jq -e --argjson guard "${expectedGuard}" '. == $guard' "${sourceGuard}" >/dev/null || return 1
    (
        addSingBoxRouteRule() { return 0; }
        updateRoutingJsonConfig() { return 0; }
        writeRoutingJsonConfig() { [[ "$1" != "${sourceGuard}" ]]; }
        addSingBoxOutbound() { return 99; }
        regressionExpectStatus 1 setSocks5InboundRouting addRules >/dev/null 2>&1 || return 1
    ) || return 1
    local backupDir=
    socks5RoutingBackupCreate backupDir || return 1
    updateRoutingJsonConfig "${sourceGuard}" '.route.rules = []' || return 1
    regressionExpectStatus 1 socks5RoutingRollback "${backupDir}" regression false >/dev/null 2>&1 || return 1
    jq -e --argjson guard "${expectedGuard}" '. == $guard' "${sourceGuard}" >/dev/null || return 1
    rm "${sourceGuard}"
    socks5RoutingBackupCreate backupDir || return 1
    setSocks5InboundRouting addRules || return 1
    regressionExpectStatus 1 socks5RoutingRollback "${backupDir}" regression false >/dev/null 2>&1 || return 1
    [[ ! -e "${sourceGuard}" ]] || return 1
    setSocks5InboundRouting addRules || return 1
    (
        menuReadChoice() { IFS= read -r "$3"; }
        stopSocks5SingBox() { return 1; }
        reloadCore() { return 0; }
        eval "$(declare -f checkLogBackupRestore | sed '1s/^checkLogBackupRestore/interruptedSocks5BackupRestore/')"
        checkLogBackupRestore() {
            kill -TERM "${BASHPID}"
            interruptedSocks5BackupRestore "$@"
        }
        regressionExpectStatus 1 removeSocks5Routing <<< $'2\n4' >/dev/null 2>&1 || return 1
        jq -e --argjson guard "${expectedGuard}" '. == $guard' "${sourceGuard}" >/dev/null || return 1
        [[ -f "${singBoxConfigPath}socks5_02_inbound_route.json" ]] || return 1
    ) || return 1
    (
        local uninstallChoice
        menuReadChoice() { IFS= read -r "$3"; }
        stopSocks5SingBox() { return 0; }
        reloadCore() { return 0; }
        for uninstallChoice in 1 2 3; do
            setSocks5InboundRouting || return 1
            removeSocks5Routing <<<"${uninstallChoice}"$'\n4' >/dev/null || return 1
            if [[ "${uninstallChoice}" == 1 ]]; then
                jq -e --argjson guard "${expectedGuard}" '. == $guard' "${sourceGuard}" >/dev/null || return 1
            else
                [[ ! -e "${sourceGuard}" && ! -e "${singBoxConfigPath}socks5_02_inbound_route.json" ]] || return 1
            fi
        done
    ) || return 1
    (
        # 主动删除最后入站要重建合并配置，清理或重载失败仍恢复原文件。
        local uninstallChoice failure caseRoot mergedFile= signalFile= oldMerged oldInbound oldOutbound
        local configPath= singBoxConfigPath PADM_SINGBOX_BINARY stopCalls reloadCalls denyCalls removePending signalPending
        local TMPDIR REGRESSION_ERROR_CARD_LOG signalStatus expectedStatus keptBackup backupFile targetFile state mergedRestored inboundRestored
        eval "$(declare -f removeManagedFileIfPresent | sed '1s/^removeManagedFileIfPresent/originalSocks5RemoveManagedFile/')"
        eval "$(declare -f checkLogBackupRestore | sed '1s/^checkLogBackupRestore/originalSocks5CheckLogBackupRestore/')"
        singBoxV2rayApiSupported() { return 0; }
        menuReadChoice() { IFS= read -r "$3"; }
        stopSocks5SingBox() { stopCalls=$((stopCalls + 1)); }
        denyPort() { denyCalls=$((denyCalls + 1)); }
        removeManagedFileIfPresent() {
            if [[ "$1" == "${mergedFile}" && "${failure}" == remove && "${removePending}" == true ]]; then
                removePending=false
                return 1
            fi
            originalSocks5RemoveManagedFile "$@" || return 1
            if [[ "$1" == "${signalFile}" && "${signalPending}" == true ]]; then
                signalPending=false
                kill "-${failure%%-*}" "${BASHPID}"
            fi
        }
        checkLogBackupRestore() {
            printf '%s\n' "$1" >>"${caseRoot}/restore.calls"
            [[ "${failure}" != *-restore ]] || return 1
            originalSocks5CheckLogBackupRestore "$@"
        }
        reloadCore() {
            reloadCalls=$((reloadCalls + 1))
            printf 'reload\n' >>"${caseRoot}/reload.calls"
            singBoxMergeConfig check || return 1
            [[ "${failure}" != reload || "${reloadCalls}" -gt 1 ]]
        }
        for uninstallChoice in 1 2 3; do
            for failure in success remove reload INT TERM INT-restore TERM-restore INT-shard TERM-shard INT-shard-restore TERM-shard-restore; do
                [[ "${uninstallChoice}" != 1 || "${failure}" == *-shard* ]] || continue
                caseRoot="${root}/remove-last-${uninstallChoice}-${failure}"
                singBoxConfigPath="${caseRoot}/config/"
                PADM_SINGBOX_BINARY="${caseRoot}/sing-box"
                TMPDIR="${caseRoot}/tmp"
                REGRESSION_ERROR_CARD_LOG="${caseRoot}/errors.log"
                mkdir -p "${singBoxConfigPath}" "${TMPDIR}" || return 1
                cat >"${PADM_SINGBOX_BINARY}" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$1" in
merge)
    jq -s '{inbounds:[.[] | .inbounds[]?], outbounds:[.[] | .outbounds[]?]}' "$4"*.json >"${6%/}/$2"
    ;;
check) jq -e 'type == "object"' "$3" >/dev/null ;;
*) exit 1 ;;
esac
EOF
                chmod +x "${PADM_SINGBOX_BINARY}" || return 1
                writeSocks5InboundConfig "${singBoxConfigPath}20_socks5_inbounds.json" 1080 fixture-uuid || return 1
                printf '{"outbounds":[{"type":"socks","tag":"socks5_outbound","server":"127.0.0.1","server_port":1080}]}\n' >"${singBoxConfigPath}socks5_outbound.json"
                addSingBoxOutbound 01_direct_outbound || return 1
                singBoxMergeConfig check || return 1
                mergedFile=$(singBoxMergedConfigFile) || return 1
                oldMerged=$(<"${mergedFile}")
                oldInbound=$(<"${singBoxConfigPath}20_socks5_inbounds.json")
                oldOutbound=$(<"${singBoxConfigPath}socks5_outbound.json")
                signalFile=${mergedFile}
                if [[ "${failure}" == *-shard* ]]; then
                    signalFile="${singBoxConfigPath}socks5_outbound.json"
                    [[ "${uninstallChoice}" != 2 ]] || signalFile="${singBoxConfigPath}20_socks5_inbounds.json"
                fi
                stopCalls=0 reloadCalls=0 denyCalls=0 removePending=true signalPending=false
                if [[ "${failure}" == success ]]; then
                    removeSocks5Routing <<<"${uninstallChoice}"$'\n4' >/dev/null || return 1
                    jq -e '.inbounds == [] and (.outbounds | length > 0)' "${mergedFile}" >/dev/null || return 1
                    [[ ! -e "${singBoxConfigPath}20_socks5_inbounds.json" &&
                        "${stopCalls}:${reloadCalls}:${denyCalls}" == 1:1:2 ]] || return 1
                elif [[ "${failure}" == remove || "${failure}" == reload ]]; then
                    regressionExpectStatus 1 removeSocks5Routing <<<"${uninstallChoice}"$'\n4' >/dev/null 2>&1 || return 1
                    [[ "$(<"${mergedFile}")" == "${oldMerged}" &&
                        "$(<"${singBoxConfigPath}20_socks5_inbounds.json")" == "${oldInbound}" &&
                        "${stopCalls}" == 1 && "${denyCalls}" == 0 ]] || return 1
                    [[ "${failure}:${reloadCalls}" == remove:1 || "${failure}:${reloadCalls}" == reload:2 ]] || return 1
                else
                    # 直接中断卸载所在 shell，证明退出恢复发生在临时备份清理之前。
                    cp "${mergedFile}" "${caseRoot}/old-merged.json" || return 1
                    cp "${singBoxConfigPath}20_socks5_inbounds.json" "${caseRoot}/old-inbound.json" || return 1
                    signalPending=true signalStatus=0 expectedStatus=130
                    [[ "${failure%%-*}" != TERM ]] || expectedStatus=143
                    ( removeSocks5Routing <<<"${uninstallChoice}"$'\n4' ) >"${caseRoot}/signal.log" 2>&1 || signalStatus=$?
                    [[ "${signalStatus}" == "${expectedStatus}" && -f "${caseRoot}/restore.calls" &&
                        "$(wc -l <"${caseRoot}/restore.calls")" -eq 1 ]] || return 1
                    keptBackup=$(<"${caseRoot}/restore.calls")
                    if [[ "${failure}" == *-restore ]]; then
                        [[ -f "${keptBackup}/manifest" && ! -e "${signalFile}" &&
                            ! -e "${caseRoot}/reload.calls" ]] || return 1
                        grep -q '且旧配置恢复失败' "${REGRESSION_ERROR_CARD_LOG}" || return 1
                        ! grep -q '已恢复旧配置' "${REGRESSION_ERROR_CARD_LOG}" || return 1
                        mergedRestored=false inboundRestored=false
                        while IFS=$'\t' read -r backupFile targetFile state; do
                            if [[ "${targetFile}" == "${mergedFile}" && "${state}" == file ]]; then
                                cmp -s "${backupFile}" "${caseRoot}/old-merged.json" || return 1
                                mergedRestored=true
                            elif [[ "${targetFile}" == "${singBoxConfigPath}20_socks5_inbounds.json" && "${state}" == file ]]; then
                                cmp -s "${backupFile}" "${caseRoot}/old-inbound.json" || return 1
                                inboundRestored=true
                            fi
                        done <"${keptBackup}/manifest"
                        [[ "${mergedRestored}:${inboundRestored}" == true:true ]] || return 1
                    else
                        cmp -s "${mergedFile}" "${caseRoot}/old-merged.json" || return 1
                        cmp -s "${singBoxConfigPath}20_socks5_inbounds.json" "${caseRoot}/old-inbound.json" || return 1
                        [[ "$(<"${singBoxConfigPath}socks5_outbound.json")" == "${oldOutbound}" && ! -e "${keptBackup}" ]] || return 1
                        if [[ "${failure}" == *-shard* ]]; then
                            [[ ! -e "${caseRoot}/reload.calls" ]] || return 1
                        else
                            [[ -f "${caseRoot}/reload.calls" && "$(wc -l <"${caseRoot}/reload.calls")" -eq 1 ]] || return 1
                        fi
                    fi
                fi
            done
        done
        (
            local singBoxConfigPath="${root}/merged-only/config/" mergedFile originalMerged
            local inputCalls="${root}/merged-only-input"
            mkdir -p "${singBoxConfigPath}" || return 1
            mergedFile=$(singBoxMergedConfigFile) || return 1
            printf '{"inbounds":[{"type":"socks","tag":"keep","listen_port":1081}]}\n' >"${mergedFile}"
            originalMerged=$(<"${mergedFile}")
            readSingBoxPortResult() { printf 'read\n' >>"${inputCalls}"; return 99; }
            autoRead() { printf 'read\n' >>"${inputCalls}"; return 99; }
            regressionExpectStatus 1 setSocks5Inbound >/dev/null 2>&1 || return 1
            [[ "$(<"${mergedFile}")" == "${originalMerged}" &&
                ! -e "${singBoxConfigPath}20_socks5_inbounds.json" && ! -e "${inputCalls}" ]] || return 1
            failure=success stopCalls=0 reloadCalls=0 denyCalls=0
            removeSocks5Routing <<< $'2\n4' >/dev/null || return 1
            [[ "$(<"${mergedFile}")" == "${originalMerged}" &&
                "${stopCalls}:${reloadCalls}:${denyCalls}" == 1:1:0 ]] || return 1
        ) || return 1
    ) || return 1

    (
        local menu choice phase signal caseRoot rc expectedStatus
        local configPath= singBoxConfigPath TMPDIR signalPending targetFile
        eval "$(declare -f checkLogBackupRestore | sed '1s/^checkLogBackupRestore/menuSignalBackupRestore/')"
        menuReadChoice() { IFS= read -r "$3"; }
        readInstallType() { :; }
        installSingBox() { :; }
        installSingBoxService() { :; }
        writeMenuSignalConfig() {
            writeRoutingJsonConfig "${targetFile}" <<<'{"changed":true}' || return 1
            [[ "${phase}" != write ]] || kill "-${signal}" "${BASHPID}"
        }
        setSocks5Inbound() { PADM_PORT_ALLOW_TRANSACTION_KEYS=fixture; writeMenuSignalConfig; }
        setSocks5InboundRouting() { [[ "${choice}" == 1 ]] || writeMenuSignalConfig; }
        setSocks5Outbound() { writeMenuSignalConfig; }
        setSocks5OutboundRouting() { [[ "${choice}" != 4 ]] || writeMenuSignalConfig; }
        setSocks5OutboundRoutingAll() { :; }
        reloadCore() {
            printf 'reload\n' >>"${caseRoot}/reload.calls"
            if [[ "${phase}" == reload && "${signalPending}" == true ]]; then
                signalPending=false
                kill "-${signal}" "${BASHPID}"
            fi
        }
        checkLogBackupRestore() {
            printf '%s\n' "$1" >>"${caseRoot}/restore.calls"
            menuSignalBackupRestore "$@"
        }
        padmRollbackPortAllowTransaction() { printf 'ports\n' >>"${caseRoot}/ports.calls"; }
        for menu in inbound outbound; do
            for choice in 1 2 3 4; do
                [[ "${menu}:${choice}" != inbound:2 && "${menu}:${choice}" != inbound:4 && "${menu}:${choice}" != outbound:3 ]] || continue
                for phase in write reload; do
                    for signal in INT TERM; do
                        caseRoot="${root}/menu-signal-${menu}-${choice}-${phase}-${signal}"
                        singBoxConfigPath="${caseRoot}/config/" TMPDIR="${caseRoot}/tmp"
                        targetFile="${singBoxConfigPath}socks5_outbound.json"
                        [[ "${menu}" != inbound ]] || targetFile="${singBoxConfigPath}20_socks5_inbounds.json"
                        mkdir -p "${singBoxConfigPath}" "${TMPDIR}" || return 1
                        printf '{"old":true}\n' >"${targetFile}"
                        cp "${targetFile}" "${caseRoot}/original.json" || return 1
                        signalPending=true rc=0 expectedStatus=130
                        [[ "${signal}" != TERM ]] || expectedStatus=143
                        ( "socks5${menu^}RoutingMenu" <<<"${choice}"$'\n5' ) >"${caseRoot}/signal.log" 2>&1 || rc=$?
                        [[ "${rc}" == "${expectedStatus}" && -f "${caseRoot}/restore.calls" &&
                            "$(wc -l <"${caseRoot}/restore.calls")" -eq 1 ]] || return 1
                        cmp -s "${targetFile}" "${caseRoot}/original.json" || return 1
                        [[ ! -e "$(<"${caseRoot}/restore.calls")" ]] || return 1
                        if [[ "${menu}:${choice}" == inbound:1 ]]; then
                            [[ "$(wc -l <"${caseRoot}/ports.calls")" -eq 1 ]] || return 1
                        else
                            [[ ! -e "${caseRoot}/ports.calls" ]] || return 1
                        fi
                        if [[ "${phase}" == reload ]]; then
                            [[ "$(wc -l <"${caseRoot}/reload.calls")" -eq 2 ]] || return 1
                        else
                            [[ ! -e "${caseRoot}/reload.calls" ]] || return 1
                        fi
                    done
                done
            done
        done
    ) || return 1
)

runAccessControlMatcherRegression() (
    local root="${TMP_DIR}/access-control-matchers"
    local configPath="${root}/xray/" singBoxConfigPath="${root}/sing-box/" coreInstallType=1
    local input originalConfig originalRule kind
    mkdir -p "${configPath}" "${singBoxConfigPath}"
    printf '{"routing":{"rules":[{"domain":["domain:keep.example"],"outboundTag":"keep_out"}]}}\n' >"${configPath}09_routing.json"
    originalConfig=$(<"${configPath}09_routing.json")
    autoRead() { printf -v "$3" '%s' "${input}"; }
    accessControlBackupCreate() { return 99; }
    for input in '' ',' ' , , ' $' \t\n'; do
        regressionExpectStatus 1 addBlockedDomains >/dev/null 2>&1 || return 1
        regressionExpectStatus 1 addDirectAllowDomains >/dev/null 2>&1 || return 1
        regressionExpectStatus 1 addXrayRouting blackhole_out outboundTag "${input}" >/dev/null 2>&1 || return 1
        regressionExpectStatus 1 addSingBoxRouteRule block_domain_outbound "${input}" block_domain_route >/dev/null 2>&1 || return 1
        regressionExpectStatus 1 addSingBoxRouteRule 01_direct_outbound "${input}" 00_allow_domain_route >/dev/null 2>&1 || return 1
        [[ "$(<"${configPath}09_routing.json")" == "${originalConfig}" &&
            ! -e "${singBoxConfigPath}block_domain_route.json" &&
            ! -e "${singBoxConfigPath}00_allow_domain_route.json" ]] || return 1
    done
    addSingBoxRouteRule 01_direct_outbound "" socks5_02_inbound_route || return 1
    jq -e '.route.rules == [{outbound:"01_direct_outbound"}]' "${singBoxConfigPath}socks5_02_inbound_route.json" >/dev/null || return 1
    printf '{"route":{"rules":[{"rule_set":["geosite_category_ads_block_domain_route"],"domain":["api.example.com"],"domain_suffix":["example.com"],"domain_keyword":["track"],"action":"reject"}]}}\n' >"${singBoxConfigPath}block_domain_route.json"
    input=y
    addSingBoxRouteRule block_domain_outbound "full:new.example.com" block_domain_route || return 1
    jq -e '
        .route.rules[0].type == "logical" and .route.rules[0].mode == "or" and
        .route.rules[0].action == "reject" and
        .route.rules[0].rules[0].domain == ["api.example.com", "new.example.com"] and
        .route.rules[0].rules[0].domain_suffix == ["example.com"] and
        .route.rules[0].rules[0].domain_keyword == ["track"] and
        .route.rules[0].rules[1].rule_set == ["geosite_category_ads_block_domain_route"]
    ' "${singBoxConfigPath}block_domain_route.json" >/dev/null || return 1
    originalRule=$(<"${singBoxConfigPath}block_domain_route.json")
    autoRead() { return 1; }
    regressionExpectStatus 1 addSingBoxRouteRule block_domain_outbound "example.net" block_domain_route || return 1
    [[ "$(<"${singBoxConfigPath}block_domain_route.json")" == "${originalRule}" ]] || return 1
    (
        local configPath= coreInstallType=2 choice=0
        coreNotInstalledErrorCard() { return 99; }
        autoRead() {
            choice=$((choice + 1))
            IFS= read -r "$3"
        }
        accessControlMenu >/dev/null <<<"0" || return 1
        [[ "${choice}" == "1" ]]
    ) || return 1
    singBoxConfigPath=
    addXrayRouting allow_domain_direct_outbound outboundTag "example.com,full:api.example.com" top || return 1
    addXrayRouting allow_domain_direct_outbound outboundTag "full:api.example.com" top || return 1
    jq -e '.routing.rules[0].domain == ["domain:example.com", "full:api.example.com"]' "${configPath}09_routing.json" >/dev/null || return 1
    for kind in domain all; do
        printf '{"routing":{"rules":[{"domain":["domain:block.example"],"outboundTag":"blackhole_out"},{"protocol":["bittorrent"],"outboundTag":"blackhole_out"}]}}\n' >"${configPath}09_routing.json"
        addXrayOutbound blackhole_out || return 1
        removeAccessControlByKind "${kind}" || return 1
        [[ -f "${configPath}blackhole_out.json" ]] || return 1
        jq -e '.routing.rules == [{protocol:["bittorrent"],outboundTag:"blackhole_out"}]' "${configPath}09_routing.json" >/dev/null || return 1
        unInstallRouting blackhole_out outboundTag bittorrent || return 1
        removeAccessControlByKind "${kind}" || return 1
        [[ ! -e "${configPath}blackhole_out.json" ]] || return 1
    done
)

runRoutingKeywordDNSRegression() (
    local root="${TMP_DIR}/routing-keyword-dns"
    local configPath="${root}/xray/" singBoxConfigPath= coreInstallType=1
    local PADM_DNS_ROUTING_BACKUP_DIR="${root}/backup"
    local writeMarker="${root}/write" reloadMarker="${root}/reload"
    local originalConfig originalState originalRoute hostsRule invalidRule
    mkdir -p "${configPath}"
    printf '{"dns":{"servers":["custom"],"hosts":{"domain:custom.example":"192.0.2.1"}}}\n' >"${configPath}11_dns.json"
    addXrayDNSConfig "203.0.113.53" "full:api.example.com,keyword:video"
    jq -e '
      any(.dns.servers[] | objects;
        .address == "203.0.113.53" and .domains == ["full:api.example.com", "video"]) and
      .dns.hosts["domain:custom.example"] == "192.0.2.1"
    ' "${configPath}11_dns.json" >/dev/null || { printf 'routing-keyword-fail:xray-dns\n' >&2; return 1; }
    originalConfig=$(<"${configPath}11_dns.json")
    originalState=$(<"${configPath}dns_routing.state")
    getDLCGeositeName() { :; }
    printf '{"routing":{"rules":[{"outboundTag":"keyword_test","domain":["domain:keep.example"]}]}}\n' >"${configPath}09_routing.json"
    originalRoute=$(<"${configPath}09_routing.json")
    for invalidRule in keyword: keyword:full:example.com no-such:example.com; do
        regressionExpectStatus 1 getDLCMatchedRuleValue "${invalidRule}" "${configPath}" >/dev/null ||
            { printf 'routing-keyword-fail:xray-invalid-helper\n' >&2; return 1; }
        regressionExpectStatus 1 addXrayDNSConfig "203.0.113.53" "${invalidRule}" ||
            { printf 'routing-keyword-fail:xray-invalid-dns\n' >&2; return 1; }
        regressionExpectStatus 1 addXrayRouting keyword_test outboundTag "${invalidRule}" ||
            { printf 'routing-keyword-fail:xray-invalid-route\n' >&2; return 1; }
        [[ "$(<"${configPath}11_dns.json")" == "${originalConfig}" &&
            "$(<"${configPath}dns_routing.state")" == "${originalState}" &&
            "$(<"${configPath}09_routing.json")" == "${originalRoute}" ]] ||
            { printf 'routing-keyword-fail:xray-invalid-modified\n' >&2; return 1; }
    done
    (
        local configPath="${root}/socks-empty/" singBoxConfigPath=
        mkdir -p "${configPath}"
        printf '{"routing":{"rules":[]}}\n' >"${configPath}09_routing.json"
        autoRead() { printf -v "$3" 'keyword:video,,keyword:stream,'; }
        regressionExpectStatus 0 setSocks5OutboundRouting >/dev/null 2>&1 ||
            { printf 'routing-keyword-fail:xray-socks-empty-status\n' >&2; return 1; }
        jq -e '.routing.rules[0].outboundTag == "socks5_outbound" and
          .routing.rules[0].domain == ["video","stream"]' "${configPath}09_routing.json" >/dev/null ||
            { printf 'routing-keyword-fail:xray-socks-empty-domains\n' >&2; return 1; }
    )
    (
        local configPath="${root}/missing/"
        mkdir -p "${configPath}"
        regressionExpectStatus 1 addXrayRouting keyword_test outboundTag "keyword:full:example.com"
        [[ ! -e "${configPath}09_routing.json" ]] ||
            { printf 'routing-keyword-fail:xray-invalid-created\n' >&2; return 1; }
    )
    (
        local singBoxConfigPath="${root}/sing-box/"
        mkdir -p "${singBoxConfigPath}"
        autoRead() { printf -v "$3" 'keyword:full:example.com'; }
        addSingBoxOutbound() { touch "${writeMarker}"; return 99; }
        addSingBoxRouteRule() { touch "${writeMarker}"; return 99; }
        unInstallRouting() { touch "${writeMarker}"; return 99; }
        regressionExpectStatus 1 setSocks5OutboundRouting >/dev/null 2>&1
        [[ ! -e "${writeMarker}" && "$(<"${configPath}09_routing.json")" == "${originalRoute}" ]] ||
            { printf 'routing-keyword-fail:xray-invalid-socks-write\n' >&2; return 1; }
    )
    updateXrayDNSRoutingConfig() { touch "${writeMarker}"; return 99; }
    reloadCore() { touch "${reloadMarker}"; return 0; }
    autoRead() {
        case "$3" in
        setSNIP) printf -v "$3" '203.0.113.10' ;;
        xrayDomainList) printf -v "$3" '%s' "${hostsRule}" ;;
        *) return 1 ;;
        esac
    }
    for hostsRule in ' KEYWORD:ViDeO ' no-such-dlc-keyword keyword:full:example.com; do
        regressionExpectStatus 1 setUnlockSNI >/dev/null 2>&1 || { printf 'routing-keyword-fail:xray-hosts-accepted\n' >&2; return 1; }
        [[ "$(<"${configPath}11_dns.json")" == "${originalConfig}" &&
            "$(<"${configPath}dns_routing.state")" == "${originalState}" &&
            ! -e "${writeMarker}" && ! -e "${reloadMarker}" &&
            ! -e "${PADM_DNS_ROUTING_BACKUP_DIR}" && -z "${DNS_ROUTING_ACTIVE_BACKUP_DIR:-}" ]] ||
            { printf 'routing-keyword-fail:xray-hosts-boundary\n' >&2; return 1; }
    done
)

runXrayDNSCustomConfigRegression() (
    local root="${TMP_DIR}/xray-dns-custom-config"
    local configPath="${root}/xray/"
    local singBoxConfigPath= coreInstallType=1
    local PADM_DNS_ROUTING_BACKUP_DIR="${root}/backup"
    local initial
    mkdir -p "${configPath}"
    reloadCore() { return 0; }
    getDLCMatchedRuleValue() { printf 'domain:%s\n' "$1"; }
    cat >"${configPath}11_dns.json" <<'JSON'
{
  "dns": {
    "servers": ["custom-dns"],
    "hosts": {"domain:custom.example": "192.0.2.1"}
  }
}
JSON
    initial=$(jq -Sc . "${configPath}11_dns.json")
    addXrayDNSConfig "203.0.113.53" "example.com"
    updateXrayDNSRoutingConfig add-sni '{"servers":["8.8.8.8"],"hosts":{"domain:padm.example":"192.0.2.2"}}'
    jq -e '
        (.dns.servers | index("custom-dns")) and
        .dns.hosts["domain:custom.example"] == "192.0.2.1" and
        any(.dns.servers[] | objects; .address == "203.0.113.53") and
        (.dns.servers | index("8.8.8.8")) and
        .dns.hosts["domain:padm.example"] == "192.0.2.2"
    ' "${configPath}11_dns.json" >/dev/null
    jq -e '.dns.servers and .sni.servers and .sni.hosts' "${configPath}dns_routing.state" >/dev/null
    removeUnlockDNS
    jq -e '
        (.dns.servers | index("custom-dns")) and
        .dns.hosts["domain:custom.example"] == "192.0.2.1" and
        (any(.dns.servers[] | objects; .address == "203.0.113.53") | not)
    ' "${configPath}11_dns.json" >/dev/null
    jq -e '(.dns.servers | index("8.8.8.8")) and .dns.hosts["domain:padm.example"] == "192.0.2.2"' "${configPath}11_dns.json" >/dev/null
    removeUnlockSNI
    [[ "$(jq -Sc . "${configPath}11_dns.json")" == "${initial}" ]]
    [[ ! -e "${configPath}dns_routing.state" ]]
)

runDNSRoutingCustomConfigRegression() (
    local coreInstallType=2 configPath=''
    local singBoxConfigPath="${TMP_DIR}/dns-custom-config/"
    local resolverPlacement before afterAdd beforeHosts externalBefore
    mkdir -p "${singBoxConfigPath}"
    for resolverPlacement in local external; do
        cat >"${singBoxConfigPath}dns.json" <<'JSON'
{
  "log":{"level":"warn"},
  "dns":{
    "servers":[{"tag":"custom-dns","type":"udp","server":"9.9.9.9"}],
    "rules":[{"domain_suffix":["internal.example"],"server":"custom-dns"},{"type":"logical","mode":"or","rules":[{"rule_set":"custom-rules"}],"server":"custom-dns"}],
    "final":"custom-dns","strategy":"ipv4_only","disable_cache":true
  },
  "route":{
    "final":"custom-direct","default_domain_resolver":{"server":"custom-dns","strategy":"prefer_ipv4"},
    "rules":[{"domain_suffix":["internal.example"],"outbound":"custom-direct"}],
    "rule_set":[{"tag":"custom-rules","type":"inline","rules":[{"domain_suffix":["example.net"]}]},{"tag":"geosite_shared_dns","type":"inline","rules":[{"domain_suffix":["shared.example"]}]}]
  }
}
JSON
        cat >"${singBoxConfigPath}custom.json" <<'JSON'
{"route":{"rules":[{"type":"logical","mode":"or","rules":[{"rule_set":"geosite_shared_dns"}],"outbound":"custom-direct"}]},"outbounds":[{"tag":"custom-direct","type":"direct"}]}
JSON
        if [[ "${resolverPlacement}" == local ]]; then
            initSingBoxLocalDNSConfig
        else
            updateRoutingJsonConfig "${singBoxConfigPath}custom.json" '.dns.servers = [{tag:"padm-local",type:"local"}] | .route.default_domain_resolver = "custom-dns"'
            updateRoutingJsonConfig "${singBoxConfigPath}dns.json" 'del(.route.default_domain_resolver)'
        fi
        before=$(jq -Sc . "${singBoxConfigPath}dns.json")
        externalBefore=$(<"${singBoxConfigPath}custom.json")

        addSingBoxDNSConfig "1.1.1.1" "geosite:shared,geosite:exclusive,example.com"
        jq -e --argjson before "${before}" '
            .log == $before.log and
            .dns.final == $before.dns.final and .dns.strategy == $before.dns.strategy and .dns.disable_cache and
            .dns.servers[:($before.dns.servers | length)] == $before.dns.servers and
            .dns.rules[:($before.dns.rules | length)] == $before.dns.rules and
            .route.rules[:($before.route.rules | length)] == $before.route.rules and
            .route.final == $before.route.final and .route.default_domain_resolver == $before.route.default_domain_resolver and
            ([.route.rule_set[] | select(.tag == "geosite_shared_dns")]) == [$before.route.rule_set[1]] and
            any(.route.rule_set[]; .tag == "geosite_exclusive_dns")
        ' "${singBoxConfigPath}dns.json" >/dev/null
        afterAdd=$(jq -Sc . "${singBoxConfigPath}dns.json")
        addSingBoxDNSConfig "1.1.1.1" "geosite:shared,geosite:exclusive,example.com"
        [[ "$(jq -Sc . "${singBoxConfigPath}dns.json")" == "${afterAdd}" ]]
        removeUnlockDNS
        [[ "$(jq -Sc . "${singBoxConfigPath}dns.json")" == "${before}" ]]

        addSingBoxDNSConfig "1.1.1.1" "geosite:exclusive,example.com"
        updateRoutingJsonConfig "${singBoxConfigPath}dns.json" '
            (.route.rule_set[] | select(.tag == "geosite_exclusive_dns")).http_client = {detour:"01_direct_outbound"}
        '
        removeUnlockDNS
        [[ "$(jq -Sc . "${singBoxConfigPath}dns.json")" == "${before}" ]]

        addSingBoxDNSConfig "1.1.1.1" "geosite:exclusive,example.com"
        beforeHosts=$(jq -Sc . "${singBoxConfigPath}dns.json")
        addSingBoxDNSConfig "203.0.113.10" "full:api.example.com,example.org" predefined
        jq -e '
            any(.dns.servers[]; .tag == "padm-hosts" and .predefined["api.example.com"] == "203.0.113.10") and
            any(.dns.servers[]; .tag == "padm-dnsRouting") and
            any(.route.rule_set[]; .tag == "geosite_exclusive_dns") and
            [.dns.rules[] | select(.server | startswith("padm-")) | .server] == ["padm-hosts","padm-dnsRouting"] and
            any(.route.rules[]; .server == "padm-dnsRouting" and .mode == "and" and
                .rules[1] == {domain:["api.example.com","example.org"],invert:true})
        ' "${singBoxConfigPath}dns.json" >/dev/null
        addSingBoxDNSConfig "1.1.1.1" "geosite:exclusive,example.com"
        jq -e 'any(.dns.servers[]; .tag == "padm-hosts") and
            any(.route.rules[]; .server == "padm-dnsRouting" and .mode == "and" and
                .rules[1] == {domain:["api.example.com","example.org"],invert:true})' \
            "${singBoxConfigPath}dns.json" >/dev/null
        afterAdd=$(<"${singBoxConfigPath}dns.json")
        (
            reloadCore() { return 1; }
            regressionExpectStatus 1 removeUnlockSNI
            [[ "$(<"${singBoxConfigPath}dns.json")" == "${afterAdd}" ]]
        )
        removeUnlockDNS
        jq -e 'any(.dns.servers[]; .tag == "padm-hosts") and
            all(.dns.servers[]; .tag != "padm-dnsRouting") and
            all(.route.rule_set[]; .tag != "geosite_exclusive_dns") and
            any(.route.rules[]; .server == "padm-hosts")' \
            "${singBoxConfigPath}dns.json" >/dev/null
        addSingBoxDNSConfig "1.1.1.1" "geosite:exclusive,example.com"
        removeUnlockSNI
        [[ "$(jq -Sc . "${singBoxConfigPath}dns.json")" == "${beforeHosts}" ]]
        removeUnlockDNS
        [[ "$(jq -Sc . "${singBoxConfigPath}dns.json")" == "${before}" ]]
        [[ "$(<"${singBoxConfigPath}custom.json")" == "${externalBefore}" ]]
        initSingBoxLocalDNSConfig check

        addSingBoxDNSConfig "1.1.1.1" "geosite:shared,geosite:exclusive,example.com"
        updateRoutingJsonConfig "${singBoxConfigPath}dns.json" '
            (.route.rule_set[] | select(.tag == "geosite_exclusive_dns")).update_interval = "12h" |
            .dns.final = "padm-dnsRouting"
        '
        removeUnlockDNS
        jq -e '
            .dns.final == "padm-dnsRouting" and
            any(.dns.servers[]; .tag == "padm-dnsRouting") and
            any(.route.rule_set[]; .tag == "geosite_exclusive_dns" and .update_interval == "12h")
        ' "${singBoxConfigPath}dns.json" >/dev/null

        updateRoutingJsonConfig "${singBoxConfigPath}dns.json" '.dns.final = "custom-dns"'
        updateRoutingJsonConfig "${singBoxConfigPath}custom.json" '.outbounds[0].domain_resolver = {server:"padm-dnsRouting",strategy:"prefer_ipv4"}'
        removeUnlockDNS
        jq -e 'any(.dns.servers[]; .tag == "padm-dnsRouting")' "${singBoxConfigPath}dns.json" >/dev/null
        updateRoutingJsonConfig "${singBoxConfigPath}custom.json" 'del(.outbounds[0].domain_resolver) | .dns.servers += [{tag:"padm-hosts",type:"hosts",predefined:{"external.example":"203.0.113.20"}}]'
        before=$(<"${singBoxConfigPath}dns.json")
        externalBefore=$(<"${singBoxConfigPath}custom.json")
        regressionExpectStatus 1 addSingBoxDNSConfig "203.0.113.10" "example.com" predefined >/dev/null 2>&1
        [[ "$(<"${singBoxConfigPath}dns.json")" == "${before}" ]]
        [[ "$(<"${singBoxConfigPath}custom.json")" == "${externalBefore}" ]]

        updateRoutingJsonConfig "${singBoxConfigPath}dns.json" '.dns.rules = {}'
        before=$(<"${singBoxConfigPath}dns.json")
        regressionExpectStatus 1 addSingBoxDNSConfig "1.1.1.1" "example.com" >/dev/null 2>&1
        [[ "$(<"${singBoxConfigPath}dns.json")" == "${before}" ]]
        regressionExpectStatus 1 removeUnlockDNS >/dev/null 2>&1
        [[ "$(<"${singBoxConfigPath}dns.json")" == "${before}" ]]
    done
)

runRoutingCoreRejectsUnsafeConfigDirRegression() (
    local root="${TMP_DIR}/routing-core-unsafe-config"
    local rmLog="${root}/rm.log"
    local rc

    mkdir -p "${root}/relative-config" "${root}/relative-sing-box"
    : >"${rmLog}"
    printf '{"routing":{"rules":[]}}\n' >"${root}/relative-config/09_routing.json"
    printf '{"outbounds":[]}\n' >"${root}/relative-sing-box/socks5_outbound.json"

    cd "${root}"
    configPath="relative-config/"
    singBoxConfigPath="relative-sing-box/"
    rm() {
        printf 'rm:%s\n' "$*" >>"${rmLog}"
        command rm "$@"
    }

    set +e
    writeRoutingJsonConfig "${configPath}11_dns.json" <<'JSON' >/dev/null 2>&1
{"dns":{"servers":["localhost"]}}
JSON
    rc=$?
    set -e
    [[ "${rc}" == "1" ]]
    [[ ! -e "${root}/relative-config/11_dns.json" ]]
    ! compgen -G "${root}/relative-config/.11_dns.json.routing.*" >/dev/null

    regressionExpectStatus 1 updateRoutingJsonConfig "${configPath}09_routing.json" '.routing.rules += [{"type":"field"}]' >/dev/null 2>&1
    jq -e '.routing.rules == []' "${root}/relative-config/09_routing.json" >/dev/null
    ! compgen -G "${root}/relative-config/.09_routing.json.routing.*" >/dev/null

    regressionExpectStatus 1 removeXrayOutbound "09_routing" >/dev/null 2>&1
    [[ -f "${root}/relative-config/09_routing.json" ]]

    regressionExpectStatus 1 removeSingBoxConfig "socks5_outbound" >/dev/null 2>&1
    [[ -f "${root}/relative-sing-box/socks5_outbound.json" ]]
    [[ ! -s "${rmLog}" ]]
)

runAccessControlFailureReturnCase() {
    (
    local mode=$1
    local action=$2
    local root="${TMP_DIR}/access-control-return-${mode}"
    local backupMarker="${root}/backup"
    local addMarker="${root}/add"
    local outboundMarker="${root}/outbound"
    local uninstallMarker="${root}/uninstall"
    local removeMarker="${root}/remove"
    local restoreMarker="${root}/restore"
    local cleanupMarker="${root}/cleanup"
    local reloadMarker="${root}/reload"
    local removeChoice=1
    local rc

    configPath="${root}/xray/"
    singBoxConfigPath=
    coreInstallType=1
    mkdir -p "${configPath}"

    errorCard() { return 0; }
    autoRead() {
        case "$1" in
        access_block_domains) printf -v "$3" 'example.com' ;;
        access_remove_menu) printf -v "$3" "${removeChoice}" ;;
        *) printf -v "$3" '' ;;
        esac
    }
    accessControlBackupCreate() {
        printf 'backup\n' >"${backupMarker}"
        [[ "${mode}" != "backup-fail" ]]
    }
    accessControlBackupRestore() {
        printf 'restore\n' >"${restoreMarker}"
        [[ "${mode}" != *"restore-fail" ]]
    }
    accessControlBackupCleanup() {
        printf 'cleanup\n' >"${cleanupMarker}"
        [[ "${mode}" != "cleanup-fail" ]]
    }
    addXrayRouting() {
        printf 'add\n' >"${addMarker}"
        [[ "${mode}" != "add-fail" ]]
    }
    addXrayOutbound() {
        printf 'outbound\n' >"${outboundMarker}"
        [[ "${mode}" != "outbound-fail" ]]
    }
    unInstallRouting() {
        printf 'uninstall\n' >"${uninstallMarker}"
        [[ "${mode}" != "uninstall-fail" ]]
    }
    removeXrayOutbound() {
        printf 'remove\n' >"${removeMarker}"
        [[ "${mode}" != "remove-fail" ]]
    }
    validateAccessControlConfig() {
        [[ "${mode}" != "validate-fail" && "${mode}" != "validate-restore-fail" ]]
    }
    reloadCore() {
        printf 'reload\n' >>"${reloadMarker}"
        [[ "${mode}" != "reload-fail" && "${mode}" != "reload-restore-fail" ]]
    }

    rm -f "${backupMarker}" "${addMarker}" "${outboundMarker}" "${uninstallMarker}" "${removeMarker}" "${restoreMarker}" "${cleanupMarker}" "${reloadMarker}"
    set +e
    if [[ "${action}" == "remove" ]]; then
        removeAccessControlMenu >/dev/null 2>&1
    else
        addBlockedDomains >/dev/null 2>&1
    fi
    rc=$?
    set -e
    [[ "${rc}" == "1" ]]

    case "${mode}" in
    backup-fail)
        [[ -e "${backupMarker}" ]]
        [[ ! -e "${addMarker}" ]]
        [[ ! -e "${reloadMarker}" ]]
        ;;
    add-fail)
        [[ -e "${backupMarker}" ]]
        [[ -e "${addMarker}" ]]
        [[ -e "${restoreMarker}" ]]
        [[ ! -e "${outboundMarker}" ]]
        [[ ! -e "${reloadMarker}" ]]
        ;;
    validate-fail)
        [[ -e "${backupMarker}" ]]
        [[ -e "${addMarker}" ]]
        [[ -e "${outboundMarker}" ]]
        [[ -e "${restoreMarker}" ]]
        [[ -e "${cleanupMarker}" ]]
        [[ ! -e "${reloadMarker}" ]]
        ;;
    validate-restore-fail)
        [[ -e "${backupMarker}" ]]
        [[ -e "${addMarker}" ]]
        [[ -e "${outboundMarker}" ]]
        [[ -e "${restoreMarker}" ]]
        [[ ! -e "${cleanupMarker}" ]]
        [[ ! -e "${reloadMarker}" ]]
        ;;
    reload-fail)
        [[ -e "${backupMarker}" ]]
        [[ -e "${addMarker}" ]]
        [[ -e "${outboundMarker}" ]]
        [[ -e "${restoreMarker}" ]]
        [[ ! -e "${cleanupMarker}" ]]
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "2" ]]
        ;;
    reload-restore-fail)
        [[ -e "${backupMarker}" ]]
        [[ -e "${addMarker}" ]]
        [[ -e "${outboundMarker}" ]]
        [[ -e "${restoreMarker}" ]]
        [[ ! -e "${cleanupMarker}" ]]
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "1" ]]
        ;;
    cleanup-fail)
        [[ -e "${backupMarker}" ]]
        [[ -e "${addMarker}" ]]
        [[ -e "${outboundMarker}" ]]
        [[ ! -e "${restoreMarker}" ]]
        [[ -e "${cleanupMarker}" ]]
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "1" ]]
        ;;
    remove-fail)
        [[ -e "${backupMarker}" ]]
        [[ -e "${uninstallMarker}" ]]
        [[ -e "${removeMarker}" ]]
        [[ -e "${restoreMarker}" ]]
        [[ -e "${cleanupMarker}" ]]
        [[ ! -e "${reloadMarker}" ]]
        ;;
    esac
    )
}

runAccessControlFailureReturnRegression() {
    runAccessControlFailureReturnCase backup-fail add &&
        runAccessControlFailureReturnCase add-fail add &&
        runAccessControlFailureReturnCase validate-fail add &&
        runAccessControlFailureReturnCase validate-restore-fail add &&
        runAccessControlFailureReturnCase reload-fail add &&
        runAccessControlFailureReturnCase reload-restore-fail add &&
        runAccessControlFailureReturnCase cleanup-fail add &&
        runAccessControlFailureReturnCase remove-fail remove
}

runAccessControlConfigTransactionRegression() (
    local rootRel="${TMP_DIR}/access-control-config-transaction"
    local root
    local backupDir
    local statusLog
    local rc reloadCalls=0

    mkdir -p "${rootRel}"
    root=$(cd -- "${rootRel}" && pwd -P)
    statusLog="${root}/status.log"
    configPath="${root}/xray/"
    singBoxConfigPath="${root}/sing-box/"
    unset PADM_ACCESS_CONTROL_BACKUP_DIR
    ACCESS_CONTROL_ACTIVE_BACKUP_DIR=
    coreInstallType=1
    mkdir -p "${rootRel}/xray" "${rootRel}/sing-box"
    : >"${statusLog}"

    echoContent() { printf 'title:%s\n' "$*" >>"${statusLog}"; }
    menuLine() { printf 'menu:%s\n' "$*" >>"${statusLog}"; }
    menuClose() { printf 'close\n' >>"${statusLog}"; }
    errorCard() { printf 'error:%s\n' "$*" >>"${statusLog}"; }
    reloadCore() {
        reloadCalls=$((reloadCalls + 1))
        [[ "${reloadCalls}" -gt 1 ]]
    }

    cat >"${configPath}09_routing.json" <<'JSON'
{"routing":{"rules":[{"outboundTag":"old","domain":["domain:old.example"]}]}}
JSON
    cat >"${singBoxConfigPath}block_domain_route.json" <<'JSON'
{"route":{"rules":[{"domain_suffix":["old.example"],"action":"reject"}]}}
JSON
    accessControlBackupCreate
    backupDir=$(accessControlBackupDir)
    [[ -d "${backupDir}" ]]
    cat >"${configPath}09_routing.json" <<'JSON'
{"routing":{"rules":[{"outboundTag":"new","domain":["domain:new.example"]}]}}
JSON
    cat >"${configPath}blackhole_out.json" <<'JSON'
{"outbounds":[{"tag":"blackhole_out"}]}
JSON
    cat >"${singBoxConfigPath}block_domain_route.json" <<'JSON'
{"route":{"rules":[{"domain_suffix":["new.example"],"action":"reject"}]}}
JSON
    cat >"${singBoxConfigPath}cn_block_route.json" <<'JSON'
{"route":{"rules":[{"rule_set":["geosite-cn"],"action":"reject"}]}}
JSON

    regressionExpectStatus 1 applyAccessControlConfigChange >/dev/null 2>&1
    [[ "${reloadCalls}" == "2" ]]
    jq -e '.routing.rules[0].outboundTag == "old"' "${configPath}09_routing.json" >/dev/null
    [[ ! -e "${configPath}blackhole_out.json" ]]
    jq -e '.route.rules[0].domain_suffix == ["old.example"]' "${singBoxConfigPath}block_domain_route.json" >/dev/null
    [[ ! -e "${singBoxConfigPath}cn_block_route.json" ]]
    [[ ! -e "${backupDir}" ]]
    [[ -z "${ACCESS_CONTROL_ACTIVE_BACKUP_DIR:-}" ]]
    grep -q '核心重载失败，已回滚本次修改' "${statusLog}"

    rm -rf "${rootRel}"
    mkdir -p "${rootRel}/xray" "${rootRel}/sing-box"
    root=$(cd -- "${rootRel}" && pwd -P)
    statusLog="${root}/status.log"
    configPath="${root}/xray/"
    singBoxConfigPath="${root}/sing-box/"
    PADM_ACCESS_CONTROL_BACKUP_DIR="${root}/backup"
    : >"${statusLog}"
    reloadCalls=0
    cat >"${configPath}09_routing.json" <<'JSON'
{"routing":{"rules":[{"outboundTag":"old","domain":["domain:old.example"]}]}}
JSON
    accessControlBackupCreate
    cat >"${configPath}09_routing.json" <<'JSON'
{"routing":{"rules":[{"outboundTag":"new","domain":["domain:new.example"]}]}}
JSON
    cp() {
        if [[ "$1" == "-p" && "$2" == "${PADM_ACCESS_CONTROL_BACKUP_DIR}/xray/09_routing.json" && "$3" == "${root}/xray/.09_routing.json.restore."* ]]; then
            return 1
        fi
        command cp "$@"
    }
    set +e
    applyAccessControlConfigChange >/dev/null 2>&1
    rc=$?
    set -e
    unset -f cp
    [[ "${rc}" == "1" ]]
    [[ "${reloadCalls}" == "1" ]]
    [[ -d "${PADM_ACCESS_CONTROL_BACKUP_DIR}" ]]
    [[ -f "${PADM_ACCESS_CONTROL_BACKUP_DIR}/xray/09_routing.json" ]]
    grep -q '核心重载失败，且回滚失败' "${statusLog}"
)

runRoutingRejectsUnsafeDirRegression() (
    local routing=$1
    local dirType=$2
    local backupDirVar backupCreateFn backupCleanupFn backupRestoreFn configFile
    local root="${TMP_DIR}/${routing}-unsafe-${dirType}"
    local rmLog="${root}/rm.log"
    local backupDir="${root}/backup"
    local rc

    case "${routing}" in
    access-control)
        backupDirVar=PADM_ACCESS_CONTROL_BACKUP_DIR
        backupCreateFn=accessControlBackupCreate
        backupCleanupFn=accessControlBackupCleanup
        backupRestoreFn=accessControlBackupRestore
        configFile=09_routing.json
        ;;
    dns-routing)
        backupDirVar=PADM_DNS_ROUTING_BACKUP_DIR
        backupCreateFn=dnsRoutingBackupCreate
        backupCleanupFn=dnsRoutingBackupCleanup
        backupRestoreFn=dnsRoutingBackupRestore
        configFile=11_dns.json
        ;;
    *) return 1 ;;
    esac

    mkdir -p "${root}"
    : >"${rmLog}"
    singBoxConfigPath=
    if [[ "${dirType}" == "backup" ]]; then
        printf -v "${backupDirVar}" '%s' relative-backup
        configPath="${root}/xray/"
        mkdir -p "${configPath}"
    elif [[ "${dirType}" == "config" ]]; then
        configPath=relative-config/
        printf -v "${backupDirVar}" '%s' "${backupDir}"
    else
        return 1
    fi

    rm() {
        printf 'rm:%s\n' "$*" >>"${rmLog}"
        command rm "$@"
    }

    regressionExpectStatus 1 "${backupCreateFn}" >/dev/null 2>&1
    [[ ! -s "${rmLog}" ]]

    if [[ "${dirType}" == "backup" ]]; then
        regressionExpectStatus 1 "${backupCleanupFn}" >/dev/null 2>&1
        [[ ! -s "${rmLog}" ]]

        mkdir -p "${root}/relative-backup/xray"
        printf 'old\n' >"${root}/relative-backup/xray/${configFile}"
        (
            cd "${root}"
            regressionExpectStatus 1 "${backupRestoreFn}" >/dev/null 2>&1
        )
    else
        [[ ! -s "${rmLog}" ]]
        [[ ! -e "${backupDir}" ]]

        mkdir -p "${backupDir}/xray"
        printf 'old\n' >"${backupDir}/xray/${configFile}"
        regressionExpectStatus 1 "${backupRestoreFn}" >/dev/null 2>&1
    fi
    [[ ! -s "${rmLog}" ]]
)

runSocks5UdpAssociateRegression() (
    local root="${TMP_DIR}/socks5-udp-associate"
    local allowAllMode=true
    local partialKey= inputKey beforePartial ipType=
    local socks5RoutingUUID=keep-uuid socks5InboundDomainStrategyStatus=keep-family
    local socks5InboundRoutingDomainStatus=keep-mode socks5InboundRoutingDomain=keep-domains

    mkdir -p "${root}/xray" "${root}/sing-box"
    configPath="${root}/xray/"
    singBoxConfigPath="${root}/sing-box/"
    coreInstallType=2
    singBoxSocks5Port=

    cat >"${singBoxConfigPath}dlc.dat_plain.yml" <<'YAML'
- name: openai
YAML

    readSingBoxPortResult() {
        local -n resultRef=$1
        resultRef=(10891)
        return 0
    }
    autoRead() {
        case "$1" in
        socks5_inbound_uuid) printf -v "$3" 'udp-associate-user' ;;
        socks5_inbound_ip_type) printf -v "$3" '%s' "${ipType}" ;;
        socks5_inbound_source_ips) printf -v "$3" '10.0.0.1,10.0.0.2' ;;
        socks5_inbound_allow_all)
            if [[ "${allowAllMode}" == "true" ]]; then
                printf -v "$3" 'y'
            else
                printf -v "$3" 'n'
            fi
            ;;
        socks5_inbound_domains) printf -v "$3" 'openai,example.com' ;;
        singbox_route_history) printf -v "$3" 'n' ;;
        *) printf -v "$3" '' ;;
        esac
        [[ "$1" != "${partialKey}" ]]
    }

    ipType=0
    regressionExpectStatus 2 setSocks5Inbound
    [[ ! -e "${singBoxConfigPath}20_socks5_inbounds.json" ]]
    (
        local inputFd nextInput restoreStatus menuStatus viewed rollbackCalls errorText cancelBackup
        unset AUTO_INSTALL
        readInstallType() { :; }
        installSingBox() { :; }
        autoRead() {
            case "$1" in
            socks5_inbound_uuid) printf -v "$3" 'udp-associate-user' ;;
            *) IFS= read -r "$3" ;;
            esac
        }
        readSingBoxPortResult() {
            local -n resultRef=$1
            resultRef=(10891)
            PADM_PORT_ALLOW_TRANSACTION_KEYS=port:ufw:tcp:10891
        }
        padmRollbackPortAllowTransaction() {
            [[ "${PADM_PORT_ALLOW_TRANSACTION_KEYS}" == port:ufw:tcp:10891 ]] || return 1
            rollbackCalls=$((rollbackCalls + 1))
            cancelBackup=${PADM_SOCKS5_BACKUP_DIR}
            return "${restoreStatus}"
        }
        showSingBoxRoutingRules() { viewed=$((viewed + 1)); }
        errorCard() { errorText=$1; }
        for restoreStatus in 0 1; do
            menuStatus=0 viewed=0 rollbackCalls=0 errorText= cancelBackup=
            exec {inputFd}< <(printf '1\n0\n2\n\nnext-parent-action\n')
            socks5InboundRoutingMenu <&"${inputFd}" || menuStatus=$?
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${menuStatus}" == "${restoreStatus}" && "${rollbackCalls}" == 1 &&
                ! -e "${singBoxConfigPath}20_socks5_inbounds.json" ]] || return 1
            if [[ "${restoreStatus}" == 0 ]]; then
                [[ "${viewed}" == 1 && "${nextInput}" == next-parent-action &&
                    -z "${errorText}" && ! -e "${cancelBackup}" ]] || return 1
            else
                [[ "${viewed}" == 0 && "${nextInput}" == 2 &&
                    "${errorText}" == *'防火墙规则回滚失败' ]] || return 1
            fi
        done
    ) || return 1
    ipType=
    setSocks5Inbound
    jq -e '
      .inbounds[0].type == "socks" and
      .inbounds[0].listen == "::" and
      .inbounds[0].listen_port == 10891 and
      .inbounds[0].tag == "socks5_inbound" and
      .inbounds[0].users[0].username == "udp-associate-user" and
      .inbounds[0].users[0].password == "udp-associate-user" and
      (.inbounds[0].network? | not) and
      (.inbounds[0].udp? | not)
    ' "${singBoxConfigPath}20_socks5_inbounds.json" >/dev/null
    jq -e '
      .route.rules[0].inbound == "socks5_inbound" and
      .route.rules[0].action == "resolve" and
      .route.rules[0].strategy == "ipv4_only" and
      (.route.rules[0].network? | not) and
      (.route.rules[0].protocol? | not)
    ' "${singBoxConfigPath}strategy_ipv4_only_socks5_inbound.json" >/dev/null

    setSocks5InboundRouting
    jq -e '
      .route.rules == [{type:"logical", mode:"and",
        rules:[{inbound:["socks5_inbound"]},{source_ip_cidr:["10.0.0.1","10.0.0.2"], invert:true}],
        action:"reject"}]
    ' "${singBoxConfigPath}00_00_socks5_source_route.json" >/dev/null
    jq -e '
      .route.rules[0].inbound == ["socks5_inbound"] and
      (.route.rules[0].source_ip_cidr | sort) == (["10.0.0.1", "10.0.0.2"] | sort) and
      .route.rules[0].outbound == "01_direct_outbound" and
      (.route.rules[0].action? | not) and
      (.route.rules[0].protocol? | not) and
      (.route.rules[0].network? | not) and
      (.route.rules[0].domain? | not) and
      (.route.rules[0].domain_suffix? | not) and
      (.route.rules[0].rule_set? | not)
    ' "${singBoxConfigPath}socks5_02_inbound_route.json" >/dev/null
    jq -e '
      .outbounds[0].type == "direct" and
      .outbounds[0].tag == "01_direct_outbound" and
      (.outbounds[0].network? | not)
    ' "${singBoxConfigPath}01_direct_outbound.json" >/dev/null

    allowAllMode=false
    setSocks5InboundRouting addRules
    jq -e '
      .route.rules == [{type:"logical", mode:"and",
        rules:[{inbound:["socks5_inbound"]},{source_ip_cidr:["10.0.0.1","10.0.0.2"], invert:true}],
        action:"reject"}]
    ' "${singBoxConfigPath}00_00_socks5_source_route.json" >/dev/null
    jq -e '
      .route.rules[0].type == "logical" and .route.rules[0].mode == "and" and
      .route.rules[0].rules[0].inbound == ["socks5_inbound"] and
      (.route.rules[0].rules[0].source_ip_cidr | sort) == (["10.0.0.1", "10.0.0.2"] | sort) and
      .route.rules[0].outbound == "01_direct_outbound" and
      .route.rules[0].rules[1].type == "logical" and .route.rules[0].rules[1].mode == "or" and
      .route.rules[0].rules[1].rules[0].domain_suffix == ["example.com"] and
      .route.rules[0].rules[1].rules[1].rule_set == ["geosite_openai_socks5_02_inbound_route"] and
      all(.route.rules[0].rules[] | recurse(.rules[]?); has("action") or has("outbound") | not) and
      (.route.rules[0].action? | not) and
      (.route.rules[0].protocol? | not) and
      (.route.rules[0].network? | not) and
      (.route.rules[0].domain? | not)
    ' "${singBoxConfigPath}socks5_02_inbound_route.json" >/dev/null

    # 模拟 read 已写入不完整末行却返回 EOF，所有阶段必须在写配置前退出。
    ipType=1
    beforePartial=$(sha256sum "${singBoxConfigPath}"*.json)
    for inputKey in socks5_inbound_uuid socks5_inbound_ip_type socks5_inbound_source_ips \
        socks5_inbound_allow_all socks5_inbound_domains; do
        partialKey="${inputKey}"
        case "${inputKey}" in
        socks5_inbound_uuid | socks5_inbound_ip_type)
            regressionExpectStatus 1 setSocks5Inbound >/dev/null 2>&1 || return 1
            ;;
        *)
            regressionExpectStatus 1 setSocks5InboundRouting >/dev/null 2>&1 || return 1
            ;;
        esac
        [[ "$(sha256sum "${singBoxConfigPath}"*.json)" == "${beforePartial}" ]] || return 1
    done
    [[ "${socks5RoutingUUID}" == keep-uuid && "${socks5InboundDomainStrategyStatus}" == keep-family &&
       "${socks5InboundRoutingDomainStatus}" == keep-mode && "${socks5InboundRoutingDomain}" == keep-domains ]]
)

runSNIRoutingCancelRegression() (
    local rootRel="${TMP_DIR}/sni-routing-cancel"
    local root
    local reloadMarker
    local errorLog
    mkdir -p "${rootRel}"
    root=$(cd -- "${rootRel}" && pwd -P)
    reloadMarker="${root}/reload"
    errorLog="${root}/error.log"
    PADM_DNS_ROUTING_BACKUP_DIR="${root}/backup"
    errorCard() {
        printf '%s\n' "$*" >>"${errorLog}"
        return 0
    }
    getDLCMatchedRuleValue() { printf 'domain:%s\n' "$1"; }
    reloadCore() {
        printf 'reload\n' >>"${reloadMarker}"
        return 1
    }

    local cancelStage
    for cancelStage in xray sing-box restore-fail invalid-ip empty-domains; do
        (
            local cancelRoot="${root}/sni-cancel-${cancelStage}"
            local configPath="${cancelRoot}/xray/" singBoxConfigPath="${cancelRoot}/sing-box/"
            local PADM_DNS_ROUTING_BACKUP_DIR="${cancelRoot}/backup"
            local coreInstallType=1 originalXray originalState originalSingBox originalDirect xrayChanged=false expectedStatus=0
            mkdir -p "${configPath}" "${singBoxConfigPath}"
            printf '{"dns":{"servers":["custom"],"hosts":{"domain:custom.example":"192.0.2.1"}}}\n' >"${configPath}11_dns.json"
            printf '{"version":1,"dns":{"servers":[],"hosts":{}},"sni":{"servers":[],"hosts":{}}}\n' >"${configPath}dns_routing.state"
            printf '{"dns":{"servers":[{"tag":"custom","type":"udp","server":"9.9.9.9"}]}}\n' >"${singBoxConfigPath}dns.json"
            printf '{"outbounds":[{"tag":"01_direct_outbound","type":"direct"}]}\n' >"${singBoxConfigPath}01_direct_outbound.json"
            originalXray=$(<"${configPath}11_dns.json")
            originalState=$(<"${configPath}dns_routing.state")
            originalSingBox=$(<"${singBoxConfigPath}dns.json")
            originalDirect=$(<"${singBoxConfigPath}01_direct_outbound.json")
            autoRead() {
                case "$3" in
                setSNIP)
                    if [[ "${cancelStage}" == invalid-ip ]]; then
                        printf -v "$3" '999.0.0.1'
                    else
                        printf -v "$3" '203.0.113.10'
                    fi
                    ;;
                xrayDomainList)
                    [[ "${cancelStage}" != xray ]] || return 1
                    if [[ "${cancelStage}" == empty-domains ]]; then
                        printf -v "$3" ' ,  '
                    else
                        printf -v "$3" 'example.com'
                    fi
                    ;;
                singboxDomainList)
                    jq -e '.dns.hosts["domain:example.com"] == "203.0.113.10"' "${configPath}11_dns.json" >/dev/null &&
                        xrayChanged=true
                    return 1
                    ;;
                *) return 1 ;;
                esac
            }
            if [[ "${cancelStage}" == restore-fail ]]; then
                dnsRoutingBackupRestore() { return 1; }
                expectedStatus=1
            elif [[ "${cancelStage}" == invalid-ip || "${cancelStage}" == empty-domains ]]; then
                expectedStatus=1
            fi
            rm -f "${reloadMarker}" "${errorLog}"
            regressionExpectStatus "${expectedStatus}" setUnlockSNI >/dev/null 2>&1 ||
                { printf 'routing-sni-cancel-fail:status:%s\n' "${cancelStage}" >&2; return 1; }
            [[ ! -e "${reloadMarker}" && "$(<"${singBoxConfigPath}dns.json")" == "${originalSingBox}" &&
                "$(<"${singBoxConfigPath}01_direct_outbound.json")" == "${originalDirect}" &&
                -z "${DNS_ROUTING_ACTIVE_BACKUP_DIR:-}" ]] ||
                { printf 'routing-sni-cancel-fail:boundary:%s\n' "${cancelStage}" >&2; return 1; }
            [[ "${cancelStage}" == xray || "${cancelStage}" == invalid-ip ||
                "${cancelStage}" == empty-domains || "${xrayChanged}" == true ]] ||
                { printf 'routing-sni-cancel-fail:coexist-not-written\n' >&2; return 1; }
            if [[ "${cancelStage}" == restore-fail ]]; then
                [[ -d "${PADM_DNS_ROUTING_BACKUP_DIR}" ]] || return 1
                grep -q 'DNS/hosts 覆盖已取消，且旧配置恢复失败' "${errorLog}"
            else
                [[ "$(<"${configPath}11_dns.json")" == "${originalXray}" &&
                    "$(<"${configPath}dns_routing.state")" == "${originalState}" &&
                    ! -e "${PADM_DNS_ROUTING_BACKUP_DIR}" ]] ||
                    { printf 'routing-sni-cancel-fail:restore:%s\n' "${cancelStage}" >&2; return 1; }
            fi
        )
    done
)

runDNSRoutingFailureReturnRegression() (
    local rootRel="${TMP_DIR}/dns-routing-failure"
    local root
    local reloadMarker
    local errorLog
    local rc

    mkdir -p "${rootRel}"
    root=$(cd -- "${rootRel}" && pwd -P)
    reloadMarker="${root}/reload"
    errorLog="${root}/error.log"
    PADM_DNS_ROUTING_BACKUP_DIR="${root}/backup"
    errorCard() {
        printf '%s\n' "$*" >>"${errorLog}"
        return 0
    }
    getDLCMatchedRuleValue() { printf 'domain:%s\n' "$1"; }
    reloadCore() {
        printf 'reload\n' >>"${reloadMarker}"
        return 1
    }

    (
        mkdir -p "${rootRel}/dns-empty-rules"
        configPath="${root}/dns-empty-rules/"
        singBoxConfigPath="${root}/dns-empty-rules/"
        coreInstallType=1
        printf '{"dns":{"servers":["old"]}}\n' >"${configPath}11_dns.json"
        printf '{"dns":{"servers":["old"]}}\n' >"${singBoxConfigPath}dns.json"
        getDLCMatchedRuleValue() { return 99; }
        if addXrayDNSConfig "1.1.1.1" ' ,  ' >/dev/null 2>&1; then
            return 1
        fi
        if addSingBoxDNSConfig "1.1.1.1" ',,' >/dev/null 2>&1; then
            return 1
        fi
        jq -e '.dns.servers == ["old"]' "${configPath}11_dns.json" >/dev/null
        jq -e '.dns.servers == ["old"]' "${singBoxConfigPath}dns.json" >/dev/null
    )

    (
        mkdir -p "${rootRel}/dns-sing-box-helper"
        configPath=
        singBoxConfigPath="${root}/dns-sing-box-helper/"
        printf '{"dns":{"servers":["old"]}}\n' >"${singBoxConfigPath}dns.json"
        splitSingBoxRules() { return 1; }
        regressionExpectStatus 1 addSingBoxDNSConfig "1.1.1.1" "example.com" >/dev/null 2>&1
        jq -e '.dns.servers == ["old"]' "${singBoxConfigPath}dns.json" >/dev/null
    )

    (
        local retainedBackup=
        eval "$(declare -f dnsRoutingBackupRestore | sed '1s/^dnsRoutingBackupRestore/dnsFailureBackupRestore/')"
        dnsRoutingBackupRestore() { retainedBackup=$(dnsRoutingSafeBackupDir); dnsFailureBackupRestore "$@"; }
        mkdir -p "${rootRel}/dns-xray"
        configPath="${root}/dns-xray/"
        singBoxConfigPath=
        coreInstallType=1
        printf '{"dns":{"servers":["old-xray"]}}\n' >"${configPath}11_dns.json"
        autoRead() {
            case "$3" in
            setDNS) printf -v "$3" '8.8.8.8' ;;
            domainList) printf -v "$3" 'example.com' ;;
            *) printf -v "$3" '' ;;
            esac
        }
        rm -rf "${PADM_DNS_ROUTING_BACKUP_DIR}"
        unset PADM_DNS_ROUTING_BACKUP_DIR
        DNS_ROUTING_ACTIVE_BACKUP_DIR=
        rm -f "${reloadMarker}" "${errorLog}"
        regressionExpectStatus 1 setUnlockDNS >/dev/null 2>&1
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "2" ]]
        jq -e '.dns.servers == ["old-xray"]' "${configPath}11_dns.json" >/dev/null
        [[ -z "${DNS_ROUTING_ACTIVE_BACKUP_DIR:-}" ]]
        grep -q 'DNS 覆盖核心重载失败，旧配置已恢复但核心重载仍失败' "${errorLog}"
        [[ -f "${retainedBackup}/manifest" ]]
    )

    (
        mkdir -p "${rootRel}/dns-sing-box-outbound"
        configPath=
        singBoxConfigPath="${root}/dns-sing-box-outbound/"
        coreInstallType=2
        autoRead() {
            case "$3" in
            setDNS) printf -v "$3" '8.8.8.8' ;;
            domainList) printf -v "$3" 'example.com' ;;
            *) printf -v "$3" '' ;;
            esac
        }
        addSingBoxOutbound() { return 1; }
        rm -rf "${PADM_DNS_ROUTING_BACKUP_DIR}"
        rm -f "${reloadMarker}" "${errorLog}"
        regressionExpectStatus 1 setUnlockDNS >/dev/null 2>&1
        [[ ! -e "${reloadMarker}" ]]
        [[ ! -e "${singBoxConfigPath}dns.json" ]]
        [[ ! -e "${singBoxConfigPath}01_direct_outbound.json" ]]
        [[ ! -e "${PADM_DNS_ROUTING_BACKUP_DIR}" ]]
    )

    (
        mkdir -p "${rootRel}/sni-xray"
        configPath="${root}/sni-xray/"
        singBoxConfigPath=
        coreInstallType=1
        printf '{"dns":{"servers":["old-sni"]}}\n' >"${configPath}11_dns.json"
        autoRead() {
            case "$3" in
            setSNIP) printf -v "$3" '203.0.113.10' ;;
            xrayDomainList) printf -v "$3" 'example.com' ;;
            *) printf -v "$3" '' ;;
            esac
        }
        rm -rf "${PADM_DNS_ROUTING_BACKUP_DIR}"
        rm -f "${reloadMarker}" "${errorLog}"
        regressionExpectStatus 1 setUnlockSNI >/dev/null 2>&1
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "2" ]]
        jq -e '.dns.servers == ["old-sni"]' "${configPath}11_dns.json" >/dev/null
        [[ -f "${PADM_DNS_ROUTING_BACKUP_DIR}/manifest" ]]
    )

    (
        mkdir -p "${rootRel}/sni-sing-box"
        configPath=
        singBoxConfigPath="${root}/sni-sing-box/"
        coreInstallType=2
        printf '{"dns":{"servers":["old-sing-sni"]}}\n' >"${singBoxConfigPath}dns.json"
        autoRead() {
            case "$3" in
            setSNIP) printf -v "$3" '203.0.113.10' ;;
            singboxDomainList) printf -v "$3" 'example.com' ;;
            *) printf -v "$3" '' ;;
            esac
        }
        addSingBoxDNSConfig() { return 1; }
        rm -rf "${PADM_DNS_ROUTING_BACKUP_DIR}"
        rm -f "${reloadMarker}" "${errorLog}"
        regressionExpectStatus 1 setUnlockSNI >/dev/null 2>&1
        [[ ! -e "${reloadMarker}" ]]
        jq -e '.dns.servers == ["old-sing-sni"]' "${singBoxConfigPath}dns.json" >/dev/null
        [[ ! -e "${PADM_DNS_ROUTING_BACKUP_DIR}" ]]
    )

    (
        mkdir -p "${rootRel}/remove-dns"
        configPath="${root}/remove-dns/"
        singBoxConfigPath=
        coreInstallType=1
        cat >"${configPath}11_dns.json" <<'JSON'
{"dns":{"servers":["8.8.8.8"]}}
JSON
        rm -rf "${PADM_DNS_ROUTING_BACKUP_DIR}"
        rm -f "${reloadMarker}" "${errorLog}"
        regressionExpectStatus 1 removeUnlockDNS >/dev/null 2>&1
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "2" ]]
        jq -e '.dns.servers == ["8.8.8.8"]' "${configPath}11_dns.json" >/dev/null
        [[ -f "${PADM_DNS_ROUTING_BACKUP_DIR}/manifest" ]]
        [[ ! -e "${root}/remove-dns/dns.json" ]]
    )

    (
        mkdir -p "${rootRel}/remove-dns-xray-sing-box-assist/xray" "${rootRel}/remove-dns-xray-sing-box-assist/sing-box"
        configPath="${root}/remove-dns-xray-sing-box-assist/xray/"
        singBoxConfigPath="${root}/remove-dns-xray-sing-box-assist/sing-box/"
        coreInstallType=1
        cat >"${configPath}11_dns.json" <<'JSON'
{"dns":{"servers":["8.8.8.8"]}}
JSON
        cat >"${singBoxConfigPath}dns.json" <<'JSON'
{"dns":{"servers":[{"tag":"hosts","type":"hosts","predefined":{"example.com":"203.0.113.10"}}]}}
JSON
        rm -rf "${PADM_DNS_ROUTING_BACKUP_DIR}"
        rm -f "${reloadMarker}" "${errorLog}"
        regressionExpectStatus 1 removeUnlockDNS >/dev/null 2>&1
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "2" ]]
        jq -e '.dns.servers == ["8.8.8.8"]' "${configPath}11_dns.json" >/dev/null
        jq -e '.dns.servers[0].tag == "hosts"' "${singBoxConfigPath}dns.json" >/dev/null
        [[ -f "${PADM_DNS_ROUTING_BACKUP_DIR}/manifest" ]]
    )

    (
        mkdir -p "${rootRel}/remove-sni-xray-sing-box-assist/xray" "${rootRel}/remove-sni-xray-sing-box-assist/sing-box"
        configPath="${root}/remove-sni-xray-sing-box-assist/xray/"
        singBoxConfigPath="${root}/remove-sni-xray-sing-box-assist/sing-box/"
        coreInstallType=1
        cat >"${configPath}11_dns.json" <<'JSON'
{"dns":{"hosts":{"domain:example.com":"203.0.113.10"},"servers":["8.8.8.8"]}}
JSON
        cat >"${singBoxConfigPath}dns.json" <<'JSON'
{"dns":{"servers":[{"tag":"hosts","type":"hosts","predefined":{"example.com":"203.0.113.10"}}],"rules":[{"domain_suffix":["example.com"],"server":"hosts"}]}}
JSON
        rm -rf "${PADM_DNS_ROUTING_BACKUP_DIR}"
        rm -f "${reloadMarker}" "${errorLog}"
        regressionExpectStatus 1 removeUnlockSNI >/dev/null 2>&1
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "2" ]]
        jq -e '.dns.hosts["domain:example.com"] == "203.0.113.10"' "${configPath}11_dns.json" >/dev/null
        jq -e '.dns.servers[0].tag == "hosts"' "${singBoxConfigPath}dns.json" >/dev/null
        [[ -f "${PADM_DNS_ROUTING_BACKUP_DIR}/manifest" ]]
    )

    (
        mkdir -p "${rootRel}/dns-xray-restore-fail"
        configPath="${root}/dns-xray-restore-fail/"
        singBoxConfigPath=
        coreInstallType=1
        printf '{"dns":{"servers":["old-restore"]}}\n' >"${configPath}11_dns.json"
        autoRead() {
            case "$3" in
            setDNS) printf -v "$3" '8.8.8.8' ;;
            domainList) printf -v "$3" 'example.com' ;;
            *) printf -v "$3" '' ;;
            esac
        }
        cp() {
            if [[ "$1" == "-p" && "$2" == "${PADM_DNS_ROUTING_BACKUP_DIR}/xray/11_dns.json" && "$3" == "${configPath}.11_dns.json.restore."* ]]; then
                return 1
            fi
            command cp "$@"
        }
        rm -rf "${PADM_DNS_ROUTING_BACKUP_DIR}"
        rm -f "${reloadMarker}" "${errorLog}"
        set +e
        setUnlockDNS >/dev/null 2>&1
        rc=$?
        set -e
        unset -f cp
        [[ "${rc}" == "1" ]]
        [[ -e "${reloadMarker}" ]]
        [[ "$(wc -l <"${reloadMarker}")" == "1" ]]
        [[ -d "${PADM_DNS_ROUTING_BACKUP_DIR}" ]]
        [[ -f "${PADM_DNS_ROUTING_BACKUP_DIR}/xray/11_dns.json" ]]
        grep -q 'DNS 覆盖核心重载失败，且旧配置恢复失败' "${errorLog}"
    )
)
