#!/usr/bin/env bash

subscriptionAccountProfile() {
    local user=$1
    jq -r '[
      (.email // .name // .username // ""),
      (.id // .uuid // ""),
      (.password // ""),
      (.username // .name // .email // ""),
      (.name // .email // .username // ""),
      (.uuid // .id // "")
    ] | if any(.[]; type == "object" or type == "array") then error("invalid account field") else map(tostring) end |
    if any(.[]; any(explode[]; . < 32 or . == 127)) then error("invalid account field") else join("\u001f") end' <<<"${user}"
}

showVlessTcpAccounts() (
    set -o pipefail
    # VLESS TCP
    if currentProtocolHas 27; then

        subscribeSectionTitle "VLESS TCP TLS Vision" "传统 TLS 兼容方案"
        jq -c '(.inbounds[0].settings.clients // .inbounds[0].users) | if type == "array" then .[] else error("invalid clients") end' "${configPath}02_VLESS_TCP_inbounds.json" | while read -r user; do
            local email accountId profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"

            subscribeAccountTitle "${email}"
            echo
            defaultBase64Code vlesstcp "${currentDefaultPort:-${singBoxVLESSVisionPort}}" "${email}" "${accountId}" || return 1
        done
    fi

)

showVlessWsAccounts() (
    set -o pipefail
    # VLESS WS
    if currentProtocolHas 21; then
        subscribeSectionTitle "VLESS WS TLS" "兼容旧客户端，不作为新手推荐"

        jq -c '(.inbounds[0].settings.clients // .inbounds[0].users) | if type == "array" then .[] else error("invalid clients") end' "${configPath}03_VLESS_WS_inbounds.json" | while read -r user; do
            local email accountId profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"

            local vlessWSPort=${currentDefaultPort}
            if [[ "${coreInstallType}" == "2" ]]; then
                vlessWSPort="${singBoxVLESSWSPort}"
            fi
            echo
            local path="${currentPath}ws"

            if [[ ${coreInstallType} == "1" ]]; then
                path="/${currentPath}ws"
            elif [[ "${coreInstallType}" == "2" ]]; then
                path="${singBoxVLESSWSPath}"
            fi

            local count=
            while read -r line; do
                subscribeAccountTitle "${email}${count}"
                if [[ -n "${line}" ]]; then
                    defaultBase64Code vlessws "${vlessWSPort}" "${email}" "${accountId}" "${line}" "${path}" "${email}${count}" || return 1
                    count=$((count + 1))
                    echo
                fi
            done < <(echo "${currentCDNAddress}" | tr ',' '\n')
        done
    fi
)

showTrojanGrpcAccounts() (
    set -o pipefail
    # trojan grpc
    if currentProtocolHas 25; then
        subscribeSectionTitle "Trojan gRPC TLS" "兼容旧客户端，不作为新手推荐"
        jq -c '.inbounds[0].settings.clients | if type == "array" then .[] else error("invalid clients") end' "${configPath}04_trojan_GRPc_inbounds.json" | while read -r user; do
            local email password profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email _ password _ _ _ <<<"${profile}"
            local count=
            while read -r line; do
                subscribeAccountTitle "${email}${count}"
                echo
                if [[ -n "${line}" ]]; then
                    defaultBase64Code trojangrpc "${currentDefaultPort}" "${email}" "${password}" "${line}" "" "${email}${count}" || return 1
                    count=$((count + 1))
                fi
            done < <(echo "${currentCDNAddress}" | tr ',' '\n')

        done
    fi
)

showVmessWsAccounts() (
    set -o pipefail
    # VMess WS
    if currentProtocolHas 22; then
        subscribeSectionTitle "VMess WS TLS" "兼容旧客户端，不作为新手推荐"
        local path="${currentPath}vws"
        if [[ ${coreInstallType} == "1" ]]; then
            path="/${currentPath}vws"
        elif [[ "${coreInstallType}" == "2" ]]; then
            path="${singBoxVMessWSPath}"
        fi
        jq -c '(.inbounds[0].settings.clients // .inbounds[0].users) | if type == "array" then .[] else error("invalid clients") end' "${configPath}05_VMess_WS_inbounds.json" | while read -r user; do
            local email accountId profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"

            local vmessPort=${currentDefaultPort}
            if [[ "${coreInstallType}" == "2" ]]; then
                vmessPort="${singBoxVMessWSPort}"
            fi

            local count=
            while read -r line; do
                subscribeAccountTitle "${email}${count}"
                echo
                if [[ -n "${line}" ]]; then
                    defaultBase64Code vmessws "${vmessPort}" "${email}" "${accountId}" "${line}" "${path}" "${email}${count}" || return 1
                    count=$((count + 1))
                fi
            done < <(echo "${currentCDNAddress}" | tr ',' '\n')
        done
    fi

)

showTrojanAccounts() {
    # trojan tcp
    if currentProtocolHas 28 || currentProtocolHas 29; then
        subscribeSectionTitle "Trojan TLS" "不推荐"
        if currentProtocolHas 28; then
            showTrojanAccountsFromConfig "${configPath}28_trojan_TCP_direct_inbounds.json" "${currentDefaultPort:-${singBoxTrojanPort}}" || return 1
            if [[ "${coreInstallType}" == "1" && -f "${singBoxConfigPath}28_trojan_TCP_direct_inbounds.json" ]]; then
                showTrojanAccountsFromConfig "${singBoxConfigPath}28_trojan_TCP_direct_inbounds.json" "${singBoxTrojanPort}" || return 1
            fi
        fi
        if currentProtocolHas 29; then
            showTrojanAccountsFromConfig "${configPath}04_trojan_TCP_inbounds.json" "${currentDefaultPort}" || return 1
        fi
    fi
}

showTrojanAccountsFromConfig() (
    set -o pipefail
    local trojanConfigFile=$1 port=$2 protocolHost
    [[ -f "${trojanConfigFile}" ]] || return 0
    protocolHost=$(jq -r '.inbounds[0].tls.server_name | if . == null then empty elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid server_name") end' "${trojanConfigFile}") || return 1
    protocolHost=${protocolHost:-${currentHost:-}}
    jq -c '(.inbounds[0].settings.clients // .inbounds[0].users) | if type == "array" then .[] else error("invalid clients") end' "${trojanConfigFile}" | while read -r user; do
            local email password profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email _ password _ _ _ <<<"${profile}"
            subscribeAccountTitle "${email}"

            defaultBase64Code trojan "${port}" "${email}" "${password}" "${protocolHost}" || return 1
        done
)

showVlessGrpcAccounts() (
    set -o pipefail
    # VLESS grpc
    if currentProtocolHas 24; then
        subscribeSectionTitle "VLESS gRPC TLS" "兼容旧客户端，不作为新手推荐"
        jq -c '.inbounds[0].settings.clients | if type == "array" then .[] else error("invalid clients") end' "${configPath}06_VLESS_GRPc_inbounds.json" | while read -r user; do
            local email accountId profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"

            local count=
            while read -r line; do
                subscribeAccountTitle "${email}${count}"
                echo
                if [[ -n "${line}" ]]; then
                    defaultBase64Code vlessgrpc "${currentDefaultPort}" "${email}" "${accountId}" "${line}" "" "${email}${count}" || return 1
                    count=$((count + 1))
                fi
            done < <(echo "${currentCDNAddress}" | tr ',' '\n')

        done
    fi
)

showHysteriaAccounts() (
    set -o pipefail
    # hysteria2
    if currentProtocolHas 3 || [[ -n "${hysteriaPort:-}" ]]; then
        readPortHopping "hysteria2" "${singBoxHysteria2Port}" || return 1
        subscribeSectionTitle "Hysteria2 TLS" "UDP/移动网络可选"
        local configFile currentHost
        configFile=$(protocolConfigFile 3) || return 1
        if ! currentHost=$(jq -er '.inbounds[0].tls.server_name | select(type == "string" and length > 0 and (any(explode[]; . < 32 or . == 127) | not))' "${configFile}") ||
            ! padmIsValidConnectAddress "${currentHost}"; then
            errorCard "Hysteria2 订阅生成失败" "协议配置缺少有效的 TLS 域名"
            return 1
        fi
        local hysteria2DefaultPort=
        if [[ -n "${hysteria2PortHoppingStart}" && -n "${hysteria2PortHoppingEnd}" ]]; then
            hysteria2DefaultPort="${hysteria2PortHopping}"
        else
            hysteria2DefaultPort=${singBoxHysteria2Port}
        fi

        jq -c '.inbounds[] | .users | if type == "array" then .[] else error("invalid users") end' "${configFile}" | while read -r user; do
            local name password profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r _ _ password _ name _ <<<"${profile}"
            subscribeAccountTitle "${name}"
            echo
            defaultBase64Code hysteria "${hysteria2DefaultPort}" "${name}" "${password}" || return 1
        done || return 1

    fi

)

showVlessRealityAccounts() {
    # VLESS Reality Vision
    if currentProtocolHas 1; then
        subscribeSectionTitle "VLESS reality_vision" "推荐"
        local port=${xrayVLESSRealityVisionPort:-${xrayVLESSRealityPort:-}}
        [[ "${coreInstallType}" != 2 ]] || port=${singBoxVLESSRealityVisionPort}
        showVlessRealityAccountsFromConfig "${coreInstallType}" "${configPath}07_VLESS_vision_reality_inbounds.json" "${port}" || return 1
        if [[ "${coreInstallType}" == "1" && -f "${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json" ]]; then
            showVlessRealityAccountsFromConfig 2 "${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json" "${singBoxVLESSRealityVisionPort}" || return 1
        fi
    fi
}

showVlessRealityAccountsFromConfig() (
    set -eo pipefail
    local core=$1 configFile=$2 port=$3
    if [[ "${core}" == "1" && -n "${PADM_VLESS_REALITY_CONFIG_FILE:-}" ]]; then
        configFile=${PADM_VLESS_REALITY_CONFIG_FILE}
        [[ -f "${configFile}" ]] || return 1
    fi
    [[ -f "${configFile}" ]] || return 0
    coreInstallType=${core}
    configPath="$(dirname -- "${configFile}")/"
    local usersFilter='(.inbounds[1].settings.clients // .inbounds[0].users)'
    local realityVisionPort=${port}
    if [[ "${core}" == "1" ]]; then
        local streamPublicPort entryPort
        streamPublicPort=$(realityStreamPublicPortForProtocol vision) || return 1
        [[ -z "${streamPublicPort}" ]] || realityVisionPort=${streamPublicPort}
        entryPort=$(jq -r '.inbounds[0].port' "${configFile}") || return 1
        if [[ -n "${PADM_VLESS_REALITY_CONFIG_FILE:-}" && -z "${streamPublicPort}" ]]; then
            realityVisionPort=${entryPort}
        fi
        realityVisionPort=$(corePortSubscriptionPort "${entryPort}" "${realityVisionPort}") || return 1
    fi
    if [[ "${core}" == "2" ]]; then
        jq -e '.inbounds[0].tls.server_name | . == null or (type == "string" and (any(explode[]; . < 32 or . == 127) | not))' "${configFile}" >/dev/null || return 1
        usersFilter='.inbounds[0].users'
    fi
    jq -c "${usersFilter} | if type == \"array\" then .[] else error(\"invalid clients\") end" "${configFile}" | while read -r user; do
            local email accountId profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"

            subscribeAccountTitle "${email}"
            echo
            defaultBase64Code vlessReality "${realityVisionPort}" "${email}" "${accountId}" || return 1
        done
)

showVlessRealityGrpcAccounts() {
    # VLESS Reality gRPC
    if currentProtocolHas 26; then
        subscribeSectionTitle "VLESS reality_gRPC" "推荐"
        if [[ "${coreInstallType}" == "2" ]]; then
            showVlessRealityGrpcAccountsFromConfig "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json" "${singBoxVLESSRealityGRPCPort:-}" "${singBoxVLESSRealityGRPCSNI:-}" "${singBoxVLESSRealityPublicKey:-}" "" || return 1
        else
            showVlessRealityGrpcAccountsFromConfig "${configPath}08_VLESS_vision_gRPC_inbounds.json" "${xrayVLESSRealityGRPCPort:-}" "${xrayVLESSRealityGRPCSNI:-}" "${xrayVLESSRealityGRPCPublicKey:-${currentRealityPublicKey:-}}" "${xrayVLESSRealityGRPCMldsa65Verify:-}" || return 1
        fi
        if [[ "${coreInstallType}" == "1" && -n "${singBoxConfigPath}" && -f "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json" ]]; then
            showVlessRealityGrpcAccountsFromConfig "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json" "${singBoxVLESSRealityGRPCPort:-}" "${singBoxVLESSRealityGRPCSNI:-}" "${singBoxVLESSRealityPublicKey:-}" "" || return 1
        fi
    fi
}

showVlessRealityGrpcAccountsFromConfig() (
    set -o pipefail
    local configFile=$1
    local realityGRPCPort=$2
    local realityGRPCSNI=$3
    local realityGRPCPublicKey=$4
    local realityGRPCMldsa65Verify=$5
    [[ -f "${configFile}" ]] || return 0
    jq -e '[
        .inbounds[0].streamSettings.realitySettings.publicKey,
        .inbounds[0].streamSettings.realitySettings.mldsa65Verify,
        .inbounds[0].streamSettings.realitySettings.serverNames[0],
        .inbounds[0].tls.server_name,
        .inbounds[0].tls.reality.public_key
    ] | all(.[]; . == null or (type == "string" and (any(explode[]; . < 32 or . == 127) | not)))' "${configFile}" >/dev/null || return 1
    if jq -e '.inbounds[0].port' "${configFile}" >/dev/null 2>&1; then
        realityGRPCPort=$(corePortSubscriptionPort "$(jq -r '.inbounds[0].port' "${configFile}")" "${realityGRPCPort}") || return 1
    fi
    jq -c '(.inbounds[0].settings.clients // .inbounds[0].users) | if type == "array" then .[] else error("invalid clients") end' "${configFile}" | while read -r user; do
            local email accountId profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"

            subscribeAccountTitle "${email}"
            echo
            local xrayVLESSRealitySNI="${realityGRPCSNI}"
            local currentRealityPublicKey="${realityGRPCPublicKey}"
            local currentRealityMldsa65Verify="${realityGRPCMldsa65Verify}"
            local singBoxVLESSRealityGRPCSNI="${realityGRPCSNI}"
            local singBoxVLESSRealityPublicKey="${realityGRPCPublicKey}"
            defaultBase64Code vlessRealityGRPC "${realityGRPCPort}" "${email}" "${accountId}" || return 1
        done
)

showTuicAccounts() (
    set -o pipefail
    # TUIC
    if currentProtocolHas 31 || [[ -n "${tuicPort:-}" ]]; then
        readPortHopping "tuic" "${singBoxTuicPort}" || return 1
        subscribeSectionTitle "Tuic TLS" "UDP/移动网络可选"
        local configFile currentHost
        configFile=$(protocolConfigFile 31) || return 1
        if ! currentHost=$(jq -er '.inbounds[0].tls.server_name | select(type == "string" and length > 0 and (any(explode[]; . < 32 or . == 127) | not))' "${configFile}") ||
            ! padmIsValidConnectAddress "${currentHost}"; then
            errorCard "TUIC 订阅生成失败" "协议配置缺少有效的 TLS 域名"
            return 1
        fi
        local tuicDefaultPort=${singBoxTuicPort}
        if [[ -n "${tuicPortHoppingStart:-}" && -n "${tuicPortHoppingEnd:-}" ]]; then
            tuicDefaultPort="${tuicPortHopping}"
        fi
        jq -c '.inbounds[] | .users | if type == "array" then .[] else error("invalid users") end' "${configFile}" | while read -r user; do
            local name uuid password profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r _ _ password _ name uuid <<<"${profile}"
            subscribeAccountTitle "${name}"
            echo
            defaultBase64Code tuic "${tuicDefaultPort}" "${name}" "${uuid}_${password}" || return 1
        done || return 1

    fi
)

showNaiveAccounts() (
    set -o pipefail
    # Naive
    if currentProtocolHas 5 || [[ -n "${singBoxNaivePort:-}" ]]; then
        subscribeSectionTitle "naive TLS" "推荐，不支持ClashMeta"
        local path="${configPath}" protocolHost
        if [[ "${coreInstallType}" == "1" && -n "${singBoxConfigPath}" && -f "${singBoxConfigPath}10_naive_inbounds.json" ]]; then
            path="${singBoxConfigPath}"
        fi
        protocolHost=$(jq -r '.inbounds[0].tls.server_name | if . == null then empty elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid server_name") end' "${path}10_naive_inbounds.json") || return 1
        protocolHost=${protocolHost:-${currentHost:-}}
        jq -r -c '.inbounds[] | .users | if type == "array" then .[] else error("invalid users") end' "${path}10_naive_inbounds.json" | while read -r user; do
            local username password profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r _ _ password username _ _ <<<"${profile}"
            subscribeAccountTitle "${username}"
            echo
            defaultBase64Code naive "${singBoxNaivePort}" "${username}" "${password}" "${protocolHost}" || return 1
        done || return 1

    fi
)

showShadowsocksAccounts() (
    set -o pipefail
    # Shadowsocks
    if currentProtocolHas 30; then
        subscribeSectionTitle "Shadowsocks" "高级兼容协议"
        local path="${configPath}"
        if [[ "${coreInstallType}" == "1" && -n "${singBoxConfigPath}" && -f "${singBoxConfigPath}30_shadowsocks_inbounds.json" ]]; then
            path="${singBoxConfigPath}"
        fi
        local serverPassword
        serverPassword=$(jq -er '.inbounds[0].password | select(type == "string" and length > 0 and (any(explode[]; . < 32 or . == 127) | not))' "${path}30_shadowsocks_inbounds.json") || return 1
        local protocolHost=${currentHost:-}
        [[ -n "${protocolHost}" ]] || protocolHost=$(realityEntryHost) || return 1
        jq -c '.inbounds[] | .users | if type == "array" then .[] else error("invalid users") end' "${path}30_shadowsocks_inbounds.json" | while read -r user; do
            local name password profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r _ _ password _ name _ <<<"${profile}"
            subscribeAccountTitle "${name}"
            echo
            defaultBase64Code shadowsocks "${singBoxShadowsocksPort}" "${name}" "${serverPassword}:${password}" "${protocolHost}" || return 1
        done || return 1

    fi
)

showVmessHTTPUpgradeAccounts() {
    # VMess HTTPUpgrade
    if currentProtocolHas 23; then
        subscribeSectionTitle "VMess HTTPUpgrade TLS" "兼容旧客户端，不作为新手推荐"
        local path="${currentPath}vws" vmessHTTPUpgradePort="${currentDefaultPort}"
        if [[ ${coreInstallType} == "1" ]]; then
            path="/${currentPath}"
            if [[ -f "${configPath}11_VMess_HTTPUpgrade_inbounds.json" ]]; then
                path=$(jq -r '.inbounds[0].streamSettings.httpupgradeSettings.path // empty' "${configPath}11_VMess_HTTPUpgrade_inbounds.json")
                path=${path:-/${currentPath}}
            fi
        elif [[ "${coreInstallType}" == "2" ]]; then
            path="${singBoxVMessHTTPUpgradePath}"
            vmessHTTPUpgradePort="${singBoxVMessHTTPUpgradePort}"
        fi
        showVmessHTTPUpgradeAccountsFromConfig "${configPath}11_VMess_HTTPUpgrade_inbounds.json" "${vmessHTTPUpgradePort}" "${path}" || return 1
        if [[ "${coreInstallType}" == "1" && -n "${singBoxConfigPath}" && -f "${singBoxConfigPath}11_VMess_HTTPUpgrade_inbounds.json" ]]; then
            local currentHost currentCDNAddress
            currentHost=$(awk '$1 == "server_name" { sub(/;$/, "", $2); print $2; exit }' "${nginxConfigPath}sing_box_VMess_HTTPUpgrade.conf") || return 1
            padmIsValidHostName "${currentHost}" || return 1
            currentCDNAddress=$(cdnStoredAddress) || return 1
            currentCDNAddress=${currentCDNAddress:-${currentHost}}
            showVmessHTTPUpgradeAccountsFromConfig "${singBoxConfigPath}11_VMess_HTTPUpgrade_inbounds.json" "${singBoxVMessHTTPUpgradePort}" "${singBoxVMessHTTPUpgradePath}"
        fi
    fi
}

showVmessHTTPUpgradeAccountsFromConfig() (
    set -o pipefail
    local configFile=$1 vmessHTTPUpgradePort=$2 path=$3
    [[ -f "${configFile}" ]] || return 0
    jq -e '.inbounds[0] | (if .streamSettings.httpupgradeSettings != null then .streamSettings.httpupgradeSettings.path else .transport.path end) |
        . == null or (type == "string" and (any(explode[]; . < 32 or . == 127) | not))' "${configFile}" >/dev/null || return 1
    jq -c '(.inbounds[0].settings.clients // .inbounds[0].users) | if type == "array" then .[] else error("invalid clients") end' "${configFile}" | while read -r user; do
            local email accountId profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"

            local count=
            while read -r line; do
                subscribeAccountTitle "${email}${count}"
                echo
                if [[ -n "${line}" ]]; then
                    defaultBase64Code vmessHTTPUpgrade "${vmessHTTPUpgradePort}" "${email}" "${accountId}" "${line}" "${path}" "${email}${count}" || return 1
                    count=$((count + 1))
                fi
            done < <(echo "${currentCDNAddress}" | tr ',' '\n')
        done
)

showVlessRealityXHTTPAccounts() (
    set -o pipefail
    # VLESS Reality XHTTP
    if currentProtocolHas 2; then
        subscribeSectionTitle "VLESS Reality XHTTP" "Reality 直连"

        local path xhttpPort streamPublicPort xhttpEntryPort xrayConfigDir configFile
        xrayConfigDir="${configPath:-${PADM_XRAY_CONF_DIR:-/etc/padm/xray/conf}}"
        configFile="${PADM_VLESS_XHTTP_CONFIG_FILE:-${xrayConfigDir%/}/12_VLESS_XHTTP_inbounds.json}"
        path=$(xrayRealityXHTTPSetting path "/${currentPath}xHTTP") || return 1
        xhttpEntryPort=$(jq -r '.inbounds[0].port' "${configFile}") || return 1
        xhttpPort=${xrayVLESSRealityXHTTPort}
        [[ -z "${PADM_VLESS_XHTTP_CONFIG_FILE:-}" ]] || xhttpPort=${xhttpEntryPort}
        streamPublicPort=$(realityStreamPublicPortForProtocol xhttp) || return 1
        [[ -z "${streamPublicPort}" ]] || xhttpPort=${streamPublicPort}
        xhttpPort=$(corePortSubscriptionPort "${xhttpEntryPort}" "${xhttpPort}") || return 1
        jq -c '(.inbounds[0].settings.clients // .inbounds[0].users) | if type == "array" then .[] else error("invalid clients") end' "${configFile}" | while read -r user; do
            local email accountId profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"
            echo

            local count=
            while read -r line; do
                subscribeAccountTitle "${email}${count}"
                if [[ -z "${line}" ]]; then
                    line=$(realityEntryHost) || return 1
                    subscribeOutputSafeHostValue "${line}" || return 1
                fi
                if [[ -n "${line}" ]]; then
                    defaultBase64Code vlessXHTTP "${xhttpPort}" "${email}" "${accountId}" "${line}" "${path}" "${email}${count}" || return 1
                    count=$((count + 1))
                    echo
                fi
            done < <(echo "${currentCDNAddress}" | tr ',' '\n')
        done
    fi
)

showVlessXHTTPTlsAccounts() (
    set -o pipefail
    local configFile="${configPath%/}/32_VLESS_XHTTP_TLS_inbounds.json"
    local -a addresses
    padmIsValidHostName "${currentHost}" || return 1
    IFS=, read -r -a addresses <<<"${currentCDNAddress:-${currentHost}}" || return 1
    subscribeSectionTitle "VLESS XHTTP TLS" "Nginx HTTPS 前置"
    jq -c '.inbounds[0].settings.clients | if type == "array" then .[] else error("invalid clients") end' "${configFile}" | while read -r user; do
        local email accountId profile address count=''
        profile=$(subscriptionAccountProfile "${user}") || return 1
        IFS=$'\037' read -r email accountId _ _ _ _ <<<"${profile}"
        for address in "${addresses[@]}"; do
            subscribeAccountTitle "${email}${count}"
            defaultBase64Code vlessXHTTPTls "${currentDefaultPort}" "${email}" "${accountId}" "${address}" "" "${email}${count}" || return 1
            count=$((count + 1))
        done
    done
)

showAnyTlsAccounts() (
    set -o pipefail
    # AnyTLS
    if currentProtocolHas 4; then
        subscribeSectionTitle "AnyTLS" "TLS 兼容协议"
        local path="${configPath}" protocolHost
        if [[ "${coreInstallType}" == "1" && -n "${singBoxConfigPath}" && -f "${singBoxConfigPath}13_anytls_inbounds.json" ]]; then
            path="${singBoxConfigPath}"
        fi
        protocolHost=$(jq -r '.inbounds[0].tls.server_name | if . == null then empty elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid server_name") end' "${path}13_anytls_inbounds.json") || return 1
        protocolHost=${protocolHost:-${currentHost:-}}
        jq -r -c '.inbounds[] | .users | if type == "array" then .[] else error("invalid users") end' "${path}13_anytls_inbounds.json" | while read -r user; do
            local name password profile
            profile=$(subscriptionAccountProfile "${user}") || return 1
            IFS=$'\037' read -r _ _ password _ name _ <<<"${profile}"
            subscribeAccountTitle "${name}"
            echo
            defaultBase64Code anytls "${singBoxAnyTLSPort}" "${name}" "${password}" "${protocolHost}" || return 1
        done || return 1

    fi
)
