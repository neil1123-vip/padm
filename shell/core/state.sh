#!/usr/bin/env bash

acmeHomeDir() {
    local homeDir="${HOME:-/root}"
    printf '%s\n' "${homeDir%/}/.acme.sh"
}

acmeSafeHomeDir() {
    local acmeDir
    local resolvedPath=
    acmeDir=$(acmeHomeDir)
    [[ -n "${acmeDir}" ]] || return 1
    if [[ "${acmeDir}" == /* ]]; then
        padmIsSafeAbsolutePath "${acmeDir%/}" || return 1
        printf '%s\n' "${acmeDir%/}"
        return 0
    fi
    if [[ "${acmeDir}" == "." || "${acmeDir}" == ".." ||
        "${acmeDir}" == */./* || "${acmeDir}" == */. ||
        "${acmeDir}" == */../* || "${acmeDir}" == */.. ]]; then
        return 1
    fi
    resolvedPath=$(padmResolveCleanupPath "${acmeDir}" 2>/dev/null || true)
    [[ -n "${resolvedPath}" ]] || return 1
    padmIsSafeAbsolutePath "${resolvedPath%/}" || return 1
    printf '%s\n' "${resolvedPath%/}"
}

# 读取 TLS 证书详情
readAcmeTLS() {
    local readAcmeDomain=${1:-${domain:-${currentHost:-}}}
    installedDNSAPIStatus=
    dnsTLSDomain=${readAcmeDomain#*.}
    [[ "${readAcmeDomain}" == *.* ]] || dnsTLSDomain=
    # 当前域名的完整证书优先，不能被同父域的历史通配符证书遮蔽。
    if [[ -s "$HOME/.acme.sh/${readAcmeDomain}_ecc/${readAcmeDomain}.key" &&
        -s "$HOME/.acme.sh/${readAcmeDomain}_ecc/${readAcmeDomain}.cer" ]]; then
        return 0
    fi
    if [[ -s "$HOME/.acme.sh/*.${dnsTLSDomain}_ecc/*.${dnsTLSDomain}.key" && -s "$HOME/.acme.sh/*.${dnsTLSDomain}_ecc/*.${dnsTLSDomain}.cer" ]]; then
        installedDNSAPIStatus=true
    fi
}

# 读取默认自定义端口
readCustomPort() {
    customPort=
    if [[ "${coreInstallType}" == 1 ]] && protocolSelectionHasAny "${currentInstallProtocolType:-}" 32; then
        validPortNumber "${currentPort:-}" || return 1
        [[ "${currentPort}" == 443 ]] || customPort=${currentPort}
    elif [[ -n "${configPath}" && -n "${frontingType}" && -z "${realityStatus}" && "${coreInstallType}" == "1" ]]; then
        local port=
        port=$(jq -r .inbounds[0].port "${configPath}${frontingType}.json") || return 1
        validPortNumber "${port}" || return 1
        if [[ "${port}" != "443" ]]; then
            customPort=${port}
        fi
    fi
}

# 读取 Nginx 订阅端口
readNginxSubscribe() {
    local subscribeConfig
    local normalizedConfig
    local tlsDir
    local listenEntry listenPort listenSsl
    local -a listenEntries serverNames certificateFiles keyFiles
    subscribePort=
    subscribeDomain=
    subscribeType=
    subscribeCertificateFile=
    subscribeKeyFile=
    subscribeConfigState=missing
    subscribeConfig=$(nginxConfigFilePath subscribe.conf) || {
        subscribeConfigState=invalid
        return 1
    }
    if [[ ! -e "${subscribeConfig}" && ! -L "${subscribeConfig}" ]]; then
        return 0
    fi
    if [[ ! -f "${subscribeConfig}" ]]; then
        subscribeConfigState=invalid
        return 1
    fi
    normalizedConfig=$(sed 's/;/;\n/g' "${subscribeConfig}") || {
        subscribeConfigState=invalid
        return 1
    }
    [[ "$(grep -Ec '^[[:space:]]*server[[:space:]]*\{' <<<"${normalizedConfig}")" == "1" ]] || {
        subscribeConfigState=invalid
        return 1
    }
    mapfile -t listenEntries < <(awk '
      $1 == "listen" {
        value = $2
        gsub(/;/, "", value)
        sub(/^.*:/, "", value)
        ssl = 0
        for (i = 3; i <= NF; i++) {
          token = $i
          gsub(/;/, "", token)
          if (token == "ssl") ssl = 1
        }
        print value "|" ssl
      }
    ' <<<"${normalizedConfig}")
    mapfile -t serverNames < <(awk '$1 == "server_name" { gsub(/;/, "", $2); if (NF == 2) print $2; else print "" }' <<<"${normalizedConfig}")
    mapfile -t certificateFiles < <(awk '$1 == "ssl_certificate" { gsub(/;/, "", $2); if (NF == 2) print $2; else print "" }' <<<"${normalizedConfig}")
    mapfile -t keyFiles < <(awk '$1 == "ssl_certificate_key" { gsub(/;/, "", $2); if (NF == 2) print $2; else print "" }' <<<"${normalizedConfig}")
    if [[ ${#listenEntries[@]} -eq 0 || ${#serverNames[@]} -ne 1 ||
        ${#certificateFiles[@]} -ne 1 || ${#keyFiles[@]} -ne 1 ]] ||
        ! grep -Fq 'sing-box_profiles' <<<"${normalizedConfig}"; then
        subscribeConfigState=invalid
        return 1
    fi
    subscribeDomain=${serverNames[0]}
    subscribeCertificateFile=${certificateFiles[0]}
    subscribeKeyFile=${keyFiles[0]}
    tlsDomainNameIsSafe "${subscribeDomain}" || {
        subscribeConfigState=invalid
        return 1
    }
    for listenEntry in "${listenEntries[@]}"; do
        IFS='|' read -r listenPort listenSsl <<<"${listenEntry}"
        if ! validPortNumber "${listenPort}" || [[ "${listenSsl}" != "1" ]]; then
            subscribeConfigState=invalid
            return 1
        fi
        if [[ -n "${subscribePort}" && "${subscribePort}" != "${listenPort}" ]]; then
            subscribeConfigState=invalid
            return 1
        fi
        subscribePort=${listenPort}
    done
    tlsDir=$(tlsManagedDir) || {
        subscribeConfigState=invalid
        return 1
    }
    if [[ "${subscribeCertificateFile}" != "${tlsDir}/${subscribeDomain}.crt" ||
        "${subscribeKeyFile}" != "${tlsDir}/${subscribeDomain}.key" ]]; then
        subscribeConfigState=invalid
        return 1
    fi
    subscribeType=https
    subscribeConfigState=valid
}

# 检测安装方式
readInstallType() {
    PADM_INSTALL_STATUS_READY=0
    coreInstallType=
    ctlPath=
    configPath=
    realityStatus=
    singBoxConfigPath=
    local configFile
    local xrayBinary="${PADM_XRAY_BINARY:-/etc/padm/xray/xray}"
    local xrayConfigDir
    xrayConfigDir=$(coreXrayConfigDir) || return 1
    local singBoxBinary="${PADM_SINGBOX_BINARY:-/etc/padm/sing-box/sing-box}"
    local singBoxConfigDir="${PADM_SINGBOX_CONFIG_DIR:-/etc/padm/sing-box/conf/config}"
    local singBoxMergedFile="$(dirname -- "${singBoxConfigDir%/}")/config.json"
    local singBoxHasJson=false
    local singBoxHasInbound=false
    if [[ -d "${singBoxConfigDir}" ]]; then
        for configFile in "${singBoxConfigDir%/}"/*.json; do
            [[ -f "${configFile}" ]] || continue
            singBoxHasJson=true
            if [[ "${configFile}" == *inbounds.json ]]; then
                singBoxHasInbound=true
            fi
        done
    fi

    if [[ -f "${xrayBinary}" && -x "${xrayBinary}" && -d "${xrayConfigDir}" ]]; then
        # 检测 Xray-core
        for configFile in $(protocolCapabilityIdsByProjectCore xray | tr ',' ' '); do
            configFile=$(protocolCapabilityMeta "${configFile}" config_file 2>/dev/null || true)
            [[ -n "${configFile}" && -f "${xrayConfigDir%/}/${configFile}" ]] || continue
            coreInstallType=1
            break
        done
        if [[ "${coreInstallType}" == "1" ]]; then
            configPath=${xrayConfigDir%/}/
            ctlPath=${xrayBinary}

            if [[ -f "${configPath}07_VLESS_vision_reality_inbounds.json" ]]; then
                realityStatus=7
            fi
            if [[ -f "${configPath}12_VLESS_XHTTP_inbounds.json" ]]; then
                realityStatus=12
            fi
            if [[ -f "${singBoxBinary}" && -x "${singBoxBinary}" && "${singBoxHasInbound}" == true ]]; then
                singBoxConfigPath=${singBoxConfigDir%/}/
            fi
        fi
    fi
    if [[ "${coreInstallType}" != "1" ]] &&
        [[ -f "${singBoxBinary}" && -x "${singBoxBinary}" ]] &&
        { [[ -f "${singBoxMergedFile}" ]] || [[ "${singBoxHasJson}" == true ]]; }; then
        # 检测 sing-box；分片配置仍然有效，即使合并文件暂时不存在。
        ctlPath=${singBoxBinary}
        coreInstallType=2
        configPath=${singBoxConfigDir%/}/
        singBoxConfigPath=${singBoxConfigDir%/}/
    fi
}

# 只校验受管协议的监听结构，未知自定义入站仍由核心校验。
protocolStateConfigValid() {
    local configFile=$1 core=$2 protocolId=$3
    jq -se --arg core "${core}" --arg id "${protocolId}" '
        length == 1 and (.[0] |
            type == "object" and (.inbounds | type == "array") and
            (if $id == "" then true else
                (.inbounds | length > 0 and all(.[]; type == "object")) and
                (.inbounds[0][if $core == "2" then "listen_port" else "port" end] |
                    type == "number" and . >= 1 and . <= 65535 and floor == .) and
                (if $core == "1" and $id == "1" then (.inbounds | length >= 2) else true end)
            end))
    ' "${configFile}" >/dev/null 2>&1
}

# 读取协议类型
readInstallProtocolType() {
    local configFile configFiles=
    PADM_INSTALL_STATUS_READY=0
    currentInstallProtocolType=
    frontingType=

    xrayVLESSRealityPort=
    xrayVLESSRealitySNI=

    xrayVLESSRealityXHTTPort=
    xrayVLESSRealityXHTTPSNI=
    xrayVLESSRealityGRPCPort=
    xrayVLESSRealityGRPCSNI=

    currentRealityXHTTPPublicKey=
    xrayVLESSRealityGRPCPublicKey=
    xrayVLESSRealityGRPCMldsa65Verify=

    currentRealityPrivateKey=
    currentRealityPublicKey=
    currentRealityMldsa65Seed=
    currentRealityMldsa65Verify=

    realityTargetHost=
    realityTargetPort=
    realitySNI=
    realityEntryHost=

    singBoxVLESSVisionPort=
    singBoxVLESSWSPort=
    singBoxHysteria2Port=
    singBoxTrojanPort=
    singBoxShadowsocksPort=

    frontingTypeReality=
    singBoxVLESSRealityVisionPort=
    singBoxVLESSRealityVisionSNI=
    singBoxVLESSRealityGRPCPort=
    singBoxVLESSRealityGRPCSNI=
    singBoxVLESSRealityPublicKey=
    singBoxAnyTLSPort=
    singBoxTuicPort=
    singBoxNaivePort=
    singBoxVMessWSPort=
    singBoxVMessHTTPUpgradePort=
    singBoxSocks5Port=

    local xrayBinary="${PADM_XRAY_BINARY:-/etc/padm/xray/xray}"
    local derivePublicKeyFromPrivateKey
    derivePublicKeyFromPrivateKey() {
        local privateKey=$1
        [[ -n "${privateKey}" && -x "${xrayBinary}" ]] || return 1
        "${xrayBinary}" x25519 -i "${privateKey}" 2>/dev/null | awk '/Password \(PublicKey\):/ { print $3; exit }'
    }

    if [[ -n "${configPath}" && -d "${configPath}" ]]; then
        configFiles=$(find "${configPath}" -name "*inbounds.json" -print) || return 1
        configFiles=$(sort <<<"${configFiles}") || return 1
    fi
    while IFS= read -r row; do
        [[ -n "${row}" ]] || continue
        local protocolId=
        protocolId=$(protocolCapabilityIdByConfigFile "${row##*/}" 2>/dev/null || true)
        protocolStateConfigValid "${row}" "${coreInstallType}" "${protocolId}" || return 1
        row=${row%.json}
        if [[ "${coreInstallType}" == 1 && "${protocolId}" == 27 ]] &&
            jq -e '.inbounds[0].tag == "TLSFallback"' "${row}.json" >/dev/null 2>&1; then
            protocolId=
        fi
        [[ -z "${protocolId}" ]] || protocolStateAdd "${protocolId}"
        if [[ "${row}" == *VLESS_TCP_inbounds* ]]; then
            frontingType=02_VLESS_TCP_inbounds
            if [[ "${coreInstallType}" == "2" ]]; then
                singBoxVLESSVisionPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if [[ "${row}" == *VLESS_WS_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=03_VLESS_WS_inbounds
                singBoxVLESSWSPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if [[ "${row}" == *VLESS_XHTTP_inbounds* ]]; then
            xrayVLESSRealityXHTTPort=$(jq -r .inbounds[0].port "${row}.json")

            xrayVLESSRealityXHTTPSNI=$(jq -r .inbounds[0].streamSettings.realitySettings.serverNames[0] "${row}.json")
            realitySNI=${xrayVLESSRealityXHTTPSNI}

            local realityXHTTPTarget
            realityXHTTPTarget=$(jq -r '.inbounds[0].streamSettings.realitySettings.target // empty' "${row}.json")
            realityTargetHost=${realityXHTTPTarget%%:*}
            realityTargetPort=${realityXHTTPTarget#*:}

            currentRealityXHTTPPublicKey=$(jq -r .inbounds[0].streamSettings.realitySettings.publicKey "${row}.json")
            currentRealityPublicKey=${currentRealityXHTTPPublicKey}
            currentRealityPrivateKey=$(jq -r '.inbounds[0].streamSettings.realitySettings.privateKey // empty' "${row}.json")
            currentRealityMldsa65Seed=$(jq -r '.inbounds[0].streamSettings.realitySettings.mldsa65Seed // empty' "${row}.json")
            currentRealityMldsa65Verify=$(jq -r '.inbounds[0].streamSettings.realitySettings.mldsa65Verify // empty' "${row}.json")
        fi

        if [[ "${row}" == *VMess_WS_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=05_VMess_WS_inbounds
                singBoxVMessWSPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if [[ "${row}" == *28_trojan_TCP_direct_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=28_trojan_TCP_direct_inbounds
                singBoxTrojanPort=$(jq .inbounds[0].listen_port "${row}.json")
            elif [[ "${coreInstallType}" == "1" ]]; then
                frontingType=28_trojan_TCP_direct_inbounds
                currentPort=$(jq .inbounds[0].port "${row}.json")
            fi
        fi
        if [[ "${row}" == *04_trojan_TCP_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=04_trojan_TCP_inbounds
                singBoxTrojanPort=$(jq .inbounds[0].listen_port "${row}.json")
            elif [[ "${coreInstallType}" == "1" ]]; then
                [[ -n "${frontingType}" ]] || frontingType=04_trojan_TCP_inbounds
                currentPort=$(jq .inbounds[0].port "${row}.json")
            fi
        fi
        if [[ "${row}" == *hysteria2_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=06_hysteria2_inbounds
                singBoxHysteria2Port=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if [[ "${row}" == *VLESS_vision_reality_inbounds* ]]; then
            if [[ "${coreInstallType}" == "1" ]]; then
                xrayVLESSRealitySNI=$(jq -r .inbounds[1].streamSettings.realitySettings.serverNames[0] "${row}.json")
                realitySNI=${xrayVLESSRealitySNI}
                xrayVLESSRealityPort=$(jq -r .inbounds[0].port "${row}.json")

                local realityTarget
                realityTarget=$(jq -r .inbounds[1].streamSettings.realitySettings.target "${row}.json")
                realityTargetHost=${realityTarget%%:*}
                realityTargetPort=${realityTarget#*:}

                currentRealityPublicKey=$(jq -r .inbounds[1].streamSettings.realitySettings.publicKey "${row}.json")
                currentRealityPrivateKey=$(jq -r .inbounds[1].streamSettings.realitySettings.privateKey "${row}.json")

                currentRealityMldsa65Seed=$(jq -r '.inbounds[1].streamSettings.realitySettings.mldsa65Seed // empty' "${row}.json")
                currentRealityMldsa65Verify=$(jq -r '.inbounds[1].streamSettings.realitySettings.mldsa65Verify // empty' "${row}.json")

                frontingTypeReality=07_VLESS_vision_reality_inbounds

            elif [[ "${coreInstallType}" == "2" ]]; then
                frontingTypeReality=07_VLESS_vision_reality_inbounds
                singBoxVLESSRealityVisionPort=$(jq -r .inbounds[0].listen_port "${row}.json")
                singBoxVLESSRealityVisionSNI=$(jq -r .inbounds[0].tls.server_name "${row}.json")
                realityTargetHost=$(jq -r .inbounds[0].tls.reality.handshake.server "${row}.json")
                realityTargetPort=$(jq -r .inbounds[0].tls.reality.handshake.server_port "${row}.json")

                realitySNI=${singBoxVLESSRealityVisionSNI}
                if [[ -f "${configPath}reality_key" ]]; then
                    singBoxVLESSRealityPublicKey=$(grep "publicKey" <"${configPath}reality_key" | awk -F "[:]" '{print $2}')

                    currentRealityPrivateKey=$(jq -r .inbounds[0].tls.reality.private_key "${row}.json")
                    currentRealityPublicKey=$(grep "publicKey" <"${configPath}reality_key" | awk -F "[:]" '{print $2}')
                fi
            fi
        fi
        if [[ "${row}" == *VLESS_vision_gRPC_inbounds* ]]; then
            if [[ "${coreInstallType}" == "1" ]]; then
                frontingTypeReality=08_VLESS_vision_gRPC_inbounds
                xrayVLESSRealityGRPCPort=$(jq -r .inbounds[0].port "${row}.json")
                xrayVLESSRealityGRPCSNI=$(jq -r .inbounds[0].streamSettings.realitySettings.serverNames[0] "${row}.json")
                realitySNI=${xrayVLESSRealityGRPCSNI}
                local realityGrpcTarget
                realityGrpcTarget=$(jq -r .inbounds[0].streamSettings.realitySettings.target "${row}.json")
                realityTargetHost=${realityGrpcTarget%%:*}
                realityTargetPort=${realityGrpcTarget#*:}
                xrayVLESSRealityGRPCPublicKey=$(jq -r .inbounds[0].streamSettings.realitySettings.publicKey "${row}.json")
                xrayVLESSRealityGRPCMldsa65Verify=$(jq -r '.inbounds[0].streamSettings.realitySettings.mldsa65Verify // empty' "${row}.json")
                currentRealityPublicKey=${xrayVLESSRealityGRPCPublicKey}
                currentRealityPrivateKey=$(jq -r .inbounds[0].streamSettings.realitySettings.privateKey "${row}.json")
                currentRealityMldsa65Seed=$(jq -r '.inbounds[0].streamSettings.realitySettings.mldsa65Seed // empty' "${row}.json")
                currentRealityMldsa65Verify=${xrayVLESSRealityGRPCMldsa65Verify}
            elif [[ "${coreInstallType}" == "2" ]]; then
                frontingTypeReality=08_VLESS_vision_gRPC_inbounds
                singBoxVLESSRealityGRPCPort=$(jq -r .inbounds[0].listen_port "${row}.json")
                singBoxVLESSRealityGRPCSNI=$(jq -r .inbounds[0].tls.server_name "${row}.json")
                realitySNI=${singBoxVLESSRealityGRPCSNI}
                realityTargetHost=$(jq -r .inbounds[0].tls.reality.handshake.server "${row}.json")
                realityTargetPort=$(jq -r .inbounds[0].tls.reality.handshake.server_port "${row}.json")
                currentRealityPrivateKey=$(jq -r '.inbounds[0].tls.reality.private_key // empty' "${row}.json")
                if [[ -f "${configPath}reality_key" ]]; then
                    singBoxVLESSRealityPublicKey=$(grep "publicKey" <"${configPath}reality_key" | awk -F "[:]" '{print $2}')
                fi
                if [[ -z "${singBoxVLESSRealityPublicKey:-}" && -n "${currentRealityPrivateKey:-}" ]]; then
                    singBoxVLESSRealityPublicKey=$(derivePublicKeyFromPrivateKey "${currentRealityPrivateKey}" || true)
                fi
                if [[ -n "${singBoxVLESSRealityPublicKey:-}" ]]; then
                    currentRealityPublicKey=${singBoxVLESSRealityPublicKey}
                fi
            fi
        fi
        if [[ "${row}" == *tuic_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=09_tuic_inbounds
                singBoxTuicPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if [[ "${row}" == *naive_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=10_naive_inbounds
                singBoxNaivePort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if [[ "${row}" == *shadowsocks_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=30_shadowsocks_inbounds
                singBoxShadowsocksPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if [[ "${row}" == *anytls_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=13_anytls_inbounds
                singBoxAnyTLSPort=$(jq .inbounds[0].listen_port "${row}.json")
            fi
        fi
        if [[ "${row}" == *VMess_HTTPUpgrade_inbounds* ]]; then
            if [[ "${coreInstallType}" == "2" ]]; then
                frontingType=11_VMess_HTTPUpgrade_inbounds
                singBoxVMessHTTPUpgradePort=$(grep 'listen' <"${nginxConfigPath}sing_box_VMess_HTTPUpgrade.conf" | awk '{print $2}')
            fi
        fi
        if [[ "${row}" == *socks5_inbounds* ]]; then
            protocolStateAdd 20
            singBoxSocks5Port=$(jq .inbounds[0].listen_port "${row}.json")
        fi

    done <<<"${configFiles}"

    if [[ "${coreInstallType}" == "1" && -n "${singBoxConfigPath}" ]]; then
        local protocolId
        while IFS= read -r protocolId; do
            [[ -n "${protocolId}" ]] || continue
            configFile=$(protocolCapabilityMeta "${protocolId}" config_file 2>/dev/null || true)
            [[ -n "${configFile}" && -f "${singBoxConfigPath}${configFile}" ]] || continue
            protocolStateConfigValid "${singBoxConfigPath}${configFile}" 2 "${protocolId}" || return 1
            protocolStateAdd "${protocolId}"
        done < <(protocolCapabilityIdsByProjectCore sing-box | tr ',' '\n')
        if [[ -f "${singBoxConfigPath}06_hysteria2_inbounds.json" ]]; then
            singBoxHysteria2Port=$(jq .inbounds[0].listen_port "${singBoxConfigPath}06_hysteria2_inbounds.json")
        fi
        if [[ -f "${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json" ]]; then
            singBoxVLESSRealityVisionPort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json")
            singBoxVLESSRealityVisionSNI=$(jq -r '.inbounds[0].tls.server_name // empty' "${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json")
            if [[ -f "${singBoxConfigPath}reality_key" ]]; then
                singBoxVLESSRealityPublicKey=$(awk -F ':' '/publicKey/ {print $2; exit}' "${singBoxConfigPath}reality_key")
            fi
        fi
        if [[ -f "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json" ]]; then
            local auxiliaryRealityPrivateKey
            singBoxVLESSRealityGRPCPort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json")
            singBoxVLESSRealityGRPCSNI=$(jq -r '.inbounds[0].tls.server_name // empty' "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json")
            auxiliaryRealityPrivateKey=$(jq -r '.inbounds[0].tls.reality.private_key // empty' "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json")
            if [[ -z "${realityTargetHost:-}" || "${realityTargetHost}" == "null" ]]; then
                realityTargetHost=$(jq -r '.inbounds[0].tls.reality.handshake.server // empty' "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json")
            fi
            if [[ -z "${realityTargetPort:-}" || "${realityTargetPort}" == "null" ]]; then
                realityTargetPort=$(jq -r '.inbounds[0].tls.reality.handshake.server_port // empty' "${singBoxConfigPath}08_VLESS_vision_gRPC_inbounds.json")
            fi
            if [[ -z "${singBoxVLESSRealityPublicKey:-}" && -f "${singBoxConfigPath}reality_key" ]]; then
                singBoxVLESSRealityPublicKey=$(grep "publicKey" <"${singBoxConfigPath}reality_key" | awk -F "[:]" '{print $2}')
            fi
            if [[ -z "${singBoxVLESSRealityPublicKey:-}" && -n "${auxiliaryRealityPrivateKey:-}" ]]; then
                singBoxVLESSRealityPublicKey=$(derivePublicKeyFromPrivateKey "${auxiliaryRealityPrivateKey}" || true)
            fi
            if [[ -z "${currentRealityPublicKey:-}" && -n "${singBoxVLESSRealityPublicKey:-}" ]]; then
                currentRealityPublicKey=${singBoxVLESSRealityPublicKey}
                currentRealityPrivateKey=${auxiliaryRealityPrivateKey}
            fi
        fi
        if [[ -f "${singBoxConfigPath}09_tuic_inbounds.json" ]]; then
            singBoxTuicPort=$(jq .inbounds[0].listen_port "${singBoxConfigPath}09_tuic_inbounds.json")
        fi
        if [[ -f "${singBoxConfigPath}10_naive_inbounds.json" ]]; then
            singBoxNaivePort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}10_naive_inbounds.json")
        fi
        if [[ -f "${singBoxConfigPath}11_VMess_HTTPUpgrade_inbounds.json" ]]; then
            singBoxVMessHTTPUpgradePort=$(awk '
              /listen/ {
                for (i = 1; i <= NF; i++) {
                  value = $i
                  gsub(/;/, "", value)
                  if (value ~ /^[0-9]+$/) {
                    print value
                    exit
                  }
                }
              }
            ' "${nginxConfigPath}sing_box_VMess_HTTPUpgrade.conf" 2>/dev/null | head -n 1)
            if [[ -z "${singBoxVMessHTTPUpgradePort}" || "${singBoxVMessHTTPUpgradePort}" == "null" ]]; then
                singBoxVMessHTTPUpgradePort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}11_VMess_HTTPUpgrade_inbounds.json")
            fi
        fi
        if [[ -f "${singBoxConfigPath}13_anytls_inbounds.json" ]]; then
            singBoxAnyTLSPort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}13_anytls_inbounds.json")
        fi
        if [[ -f "${singBoxConfigPath}28_trojan_TCP_direct_inbounds.json" ]]; then
            singBoxTrojanPort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}28_trojan_TCP_direct_inbounds.json")
        fi
        if [[ -f "${singBoxConfigPath}30_shadowsocks_inbounds.json" ]]; then
            singBoxShadowsocksPort=$(jq -r '.inbounds[0].listen_port' "${singBoxConfigPath}30_shadowsocks_inbounds.json")
        fi
    fi
    if [[ "${currentInstallProtocolType:0:1}" != "," ]]; then
        currentInstallProtocolType=",${currentInstallProtocolType}"
    fi
    PADM_INSTALL_STATUS_READY=1
}


# 读取Tuic配置
readSingBoxConfig() {
    tuicPort=
    tuicAlgorithm=
    tuicAuthTimeout=
    tuicHeartbeat=
    tuicZeroRttHandshake=
    hysteriaPort=
    hysteria2BandwidthMode=
    hysteria2ClientDownloadSpeed=
    hysteria2ClientUploadSpeed=
    hysteria2ObfsType=
    hysteria2ObfsPassword=
    hysteria2Masquerade=
    if [[ -n "${singBoxConfigPath}" ]]; then

        if [[ -f "${singBoxConfigPath}09_tuic_inbounds.json" ]]; then
            tuicPort=$(jq -ser 'select(length == 1) | .[0].inbounds[0].listen_port |
                select(type == "number" and . >= 1 and . <= 65535 and floor == .)' "${singBoxConfigPath}09_tuic_inbounds.json") || return 1
            tuicAlgorithm=$(jq -r '.inbounds[0].congestion_control | if . == null then "cubic" elif . == "cubic" or . == "bbr" or . == "new_reno" then . else error("invalid congestion_control") end' "${singBoxConfigPath}09_tuic_inbounds.json") || return 1
            tuicAuthTimeout=$(jq -r '.inbounds[0].auth_timeout | if . == null then "3s" elif type == "string" and (any(explode[]; . < 32 or . == 127 or . == 34 or . == 92) | not) then . else error("invalid auth_timeout") end' "${singBoxConfigPath}09_tuic_inbounds.json") || return 1
            tuicHeartbeat=$(jq -r '.inbounds[0].heartbeat | if . == null then "10s" elif type == "string" and (any(explode[]; . < 32 or . == 127 or . == 34 or . == 92) | not) then . else error("invalid heartbeat") end' "${singBoxConfigPath}09_tuic_inbounds.json") || return 1
            tuicZeroRttHandshake=$(jq -r '.inbounds[0].zero_rtt_handshake | if . == null then false elif type == "boolean" then . else error("invalid zero_rtt_handshake") end' "${singBoxConfigPath}09_tuic_inbounds.json") || return 1
        fi
        if [[ -f "${singBoxConfigPath}06_hysteria2_inbounds.json" ]]; then
            hysteriaPort=$(jq -ser 'select(length == 1) | .[0].inbounds[0].listen_port |
                select(type == "number" and . >= 1 and . <= 65535 and floor == .)' "${singBoxConfigPath}06_hysteria2_inbounds.json") || return 1
            hysteria2BandwidthMode=brutal
            hysteria2ClientDownloadSpeed=$(jq -r '.inbounds[0].up_mbps // empty' "${singBoxConfigPath}06_hysteria2_inbounds.json")
            hysteria2ClientUploadSpeed=$(jq -r '.inbounds[0].down_mbps // empty' "${singBoxConfigPath}06_hysteria2_inbounds.json")
            if jq -e '.inbounds[0].ignore_client_bandwidth == true and (.inbounds[0].up_mbps // 0) == 0 and (.inbounds[0].down_mbps // 0) == 0' "${singBoxConfigPath}06_hysteria2_inbounds.json" >/dev/null 2>&1; then
                hysteria2BandwidthMode=bbr
            fi
            hysteria2ObfsType=$(jq -r '.inbounds[0].obfs.type | if . == null then "" elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid obfs type") end' "${singBoxConfigPath}06_hysteria2_inbounds.json") || return 1
            hysteria2ObfsPassword=$(jq -r '.inbounds[0].obfs.password | if . == null then "" elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid obfs password") end' "${singBoxConfigPath}06_hysteria2_inbounds.json") || return 1
            hysteria2Masquerade=$(jq -r '.inbounds[0].masquerade // empty | if type == "string" then . else empty end' "${singBoxConfigPath}06_hysteria2_inbounds.json")
        fi
    fi
}


# 显示上次安装配置摘要
showLastInstallationConfig() {
    readInstallProtocolType || return 1
    readConfigHostPathUUID || return 1
    readCustomPort || return 1
    readNginxSubscribe || return 1
    readSingBoxConfig || return 1

    echoContent title "\n┌─ 上次安装配置 ─────────────────────────────────────"
    if [[ "${coreInstallType}" == "1" ]]; then
        menuLine "内核：Xray-core"
    elif [[ "${coreInstallType}" == "2" ]]; then
        menuLine "内核：sing-box"
    fi

    if [[ -n "${currentInstallProtocolType}" ]]; then
        local protocolList=
        while IFS='|' read -r protocolId _ _; do
            if [[ " ${currentInstallProtocolType} " == *",${protocolId},"* ]]; then
                protocolList="${protocolList} $(xrayProtocolName "${protocolId}")"
            fi
        done < <(protocolCapabilityRegistry)
        menuLine "协议：${protocolList}"
    fi

    if [[ -n "${currentHost}" ]]; then
        menuLine "域名：${currentHost}"
    fi
    if [[ -n "${currentDefaultPort}" ]]; then
        menuLine "TLS 类型协议入口端口：${currentDefaultPort}"
    elif [[ -n "${currentPort}" ]]; then
        menuLine "TLS 类型协议入口端口：${currentPort}"
    fi
    if [[ -n "${currentPath}" ]]; then
        menuLine "path：${currentPath}"
    fi
    if [[ -n "${currentUUID}" ]]; then
        menuLine "首个 UUID：${currentUUID}"
    fi
    if [[ -n "${currentCDNAddress}" && "${currentCDNAddress}" != "${currentHost}" ]]; then
        menuLine "CDN 地址：${currentCDNAddress}"
    fi
    if [[ -n "${subscribePort}" ]]; then
        menuLine "订阅：${subscribeType} 端口 ${subscribePort}"
    fi

    local visionInternalPort= visionPublicPort= xhttpInternalPort= xhttpPublicPort=
    if declare -F realityStreamSplitEnabled >/dev/null 2>&1 && realityStreamSplitEnabled; then
        visionInternalPort=$(realityStreamInternalPortForProtocol vision)
        visionPublicPort=$(realityStreamPublicPortForProtocol vision)
        xhttpInternalPort=$(realityStreamInternalPortForProtocol xhttp)
        xhttpPublicPort=$(realityStreamPublicPortForProtocol xhttp)
    fi

    if [[ -n "${xrayVLESSRealityPort}" ]]; then
        if [[ -n "${visionInternalPort}" && "${xrayVLESSRealityPort}" == "${visionInternalPort}" ]]; then
            menuLine "Xray Reality Vision 客户端公网端口：${visionPublicPort:-443}；共存内部端口：${xrayVLESSRealityPort}"
        else
            menuLine "Xray Reality Vision 客户端连接端口：${xrayVLESSRealityPort}"
        fi
    fi
    if [[ -n "${xrayVLESSRealityXHTTPort}" ]]; then
        if [[ -n "${xhttpInternalPort}" && "${xrayVLESSRealityXHTTPort}" == "${xhttpInternalPort}" ]]; then
            menuLine "Xray Reality XHTTP 客户端公网端口：${xhttpPublicPort:-443}；共存内部端口：${xrayVLESSRealityXHTTPort}"
        else
            menuLine "Xray Reality XHTTP 客户端连接端口：${xrayVLESSRealityXHTTPort}"
        fi
    fi
    if [[ -n "${singBoxVLESSVisionPort}" ]]; then
        menuLine "sing-box VLESS Vision 端口：${singBoxVLESSVisionPort}"
    fi
    if [[ -n "${singBoxVLESSRealityVisionPort}" ]]; then
        if [[ -n "${visionInternalPort}" && "${singBoxVLESSRealityVisionPort}" == "${visionInternalPort}" ]]; then
            menuLine "sing-box Reality Vision 客户端公网端口：${visionPublicPort:-443}；共存内部端口：${singBoxVLESSRealityVisionPort}"
        else
            menuLine "sing-box Reality Vision 客户端连接端口：${singBoxVLESSRealityVisionPort}"
        fi
    fi
    if [[ -n "${singBoxVLESSRealityGRPCPort}" ]]; then
        menuLine "sing-box Reality gRPC 客户端连接端口：${singBoxVLESSRealityGRPCPort}"
    fi
    if [[ -n "${singBoxHysteria2Port}" ]]; then
        menuLine "Hysteria2 端口：${singBoxHysteria2Port}"
    fi
    if [[ -n "${singBoxTuicPort}" ]]; then
        menuLine "Tuic 端口：${singBoxTuicPort}"
    fi
    if [[ -n "${singBoxSocks5Port}" ]]; then
        menuLine "Socks5 端口：${singBoxSocks5Port}"
    fi
    if [[ -n "${realitySNI}" ]]; then
        local entryHost="${realityEntryHost:-${currentHost}}"
        if [[ -z "${entryHost}" ]]; then
            entryHost=$(getPublicIP)
        fi
        menuLine "Reality 客户端入口地址：${entryHost}"
        menuLine "Reality 伪装目标：${realityTargetHost}:${realityTargetPort}"
        menuLine "Reality SNI：${realitySNI}"
    fi
    if [[ -n "${currentRealityPublicKey}" ]]; then
        menuLine "Reality PublicKey：${currentRealityPublicKey}"
    fi
    menuClose
}


# 重置和取消恢复共用字段清单，保留磁盘配置供安装事务替换或恢复。
PADM_INSTALL_INPUT_VARIABLES=(
    domain port customPath currentPath currentDefaultPort currentUUID currentClients currentHost
    currentPort currentCDNAddress customPort realityPort realityGrpcPort xHTTPort hysteriaPort
    hysteria2BandwidthMode hysteria2ClientDownloadSpeed hysteria2ClientUploadSpeed hysteria2ObfsType
    hysteria2ObfsPassword hysteria2Masquerade tuicPort tuicAlgorithm tuicAuthTimeout tuicHeartbeat
    tuicZeroRttHandshake singBoxVLESSVisionPort singBoxVLESSWSPort singBoxVMessWSPort
    singBoxVMessHTTPUpgradePort singBoxHysteria2Port singBoxTrojanPort singBoxShadowsocksPort
    singBoxTuicPort singBoxNaivePort singBoxAnyTLSPort singBoxSocks5Port singBoxVMessWSPath
    singBoxVLESSWSPath singBoxVMessHTTPUpgradePath singBoxVLESSRealityVisionPort
    singBoxVLESSRealityVisionSNI singBoxVLESSRealityGRPCPort singBoxVLESSRealityGRPCSNI
    singBoxVLESSRealityPublicKey tlsEnabled tlsCertDomain tlsSNI tlsCertFile tlsKeyFile dnsTLSDomain
    installedDNSAPIStatus realityPrivateKey realityPublicKey realitySNI realityTargetHost realityTargetPort
    realityEntryHost realityDestDomain realityMldsa65Seed realityMldsa65Verify xrayVLESSRealityPort
    xrayVLESSRealityVisionPort xrayVLESSRealitySNI xrayVLESSRealityXHTTPort xrayVLESSRealityXHTTPSNI
    xrayVLESSRealityGRPCPort xrayVLESSRealityGRPCSNI xrayVLESSRealityGRPCPublicKey
    xrayVLESSRealityGRPCMldsa65Verify currentRealityXHTTPPublicKey currentRealityPublicKey
    currentRealityPrivateKey currentRealityMldsa65Seed currentRealityMldsa65Verify
    currentInstallProtocolType frontingType frontingTypeReality
)

resetLastInstallationConfigInputs() {
    local inputVariable
    for inputVariable in "${PADM_INSTALL_INPUT_VARIABLES[@]}"; do
        if [[ "${1:-}" == keep-clients && ( "${inputVariable}" == currentClients || "${inputVariable}" == currentUUID ) ]]; then
            continue
        fi
        printf -v "${inputVariable}" '%s' ''
    done
}

# 读取上次安装的配置
readLastInstallationConfig() {
    local lastInstallationConfigStatus=
    lastInstallationConfig=
    PADM_INSTALL_RESET_HISTORY=false
    [[ -n "${configPath:-}" ]] || return 0
    if [[ "${PADM_XHTTP_TLS_REINSTALL_REQUIRED:-false}" == true ]]; then
        if [[ -n "${AUTO_INSTALL:-}" ]]; then
            lastInstallationConfigStatus=${AUTO_REUSE_LAST:-}
        else
            menuReadChoice reuse_last "旧 XHTTP TLS 前端配置无法复用，输入 n 重新填写，用户另行确认，回车取消：" lastInstallationConfigStatus true || return 1
        fi
        case "${lastInstallationConfigStatus}" in
        n | N | no | NO | No | false | FALSE | False | 0)
            resetLastInstallationConfigInputs keep-clients
            PADM_INSTALL_RESET_HISTORY=true
            return 0
            ;;
        *)
            errorCard "重装需要明确放弃复用旧参数" "交互安装输入 n，自动安装传入 --reuse-last no"
            return 1
            ;;
        esac
    fi
    if [[ -z "${AUTO_INSTALL:-}" ]]; then
        showLastInstallationConfig || return 1
    fi
    while true; do
        if [[ -n "${AUTO_INSTALL:-}" ]]; then
            lastInstallationConfigStatus=${AUTO_REUSE_LAST:-}
        else
            menuReadChoice reuse_last "是否复用以上参数？[Y/n，回车保留；n 重新填写，证书和订阅保留]:" lastInstallationConfigStatus true || return 1
        fi
        case "${lastInstallationConfigStatus}" in
        "" | y | Y | yes | YES | Yes | true | TRUE | True | 1)
            [[ -z "${AUTO_INSTALL:-}" ]] || showLastInstallationConfig || return 1
            lastInstallationConfig=true
            return 0
            ;;
        n | N | no | NO | No | false | FALSE | False | 0)
            resetLastInstallationConfigInputs
            PADM_INSTALL_RESET_HISTORY=true
            return 0
            ;;
        *)
            errorCard "请输入 y 保留参数，或 n 重新填写"
            [[ -z "${AUTO_INSTALL:-}" ]] || return 1
            ;;
        esac
    done
}

cdnAddressFile() {
    printf '%s' "/etc/padm/cdn"
}

cdnStoredAddress() {
    local addressFile
    addressFile=$(cdnAddressFile) || return 1
    if [[ -f "${addressFile}" ]]; then
        head -1 -- "${addressFile}"
    fi
}

readXhttpTlsEntry() {
    local configFile=$1 xhttpTlsFront xhttpTlsIdentity xhttpTlsHost xhttpTlsPath xhttpTlsPublicPort
    xhttpTlsIdentity=$(jq -er '
        .inbounds[0] |
        select(.listen == "127.0.0.1" and .port == 31308 and .protocol == "vless") |
        .streamSettings |
        select(.network == "xhttp" and .security == "none") |
        [.xhttpSettings.host, .xhttpSettings.path] |
        select(all(.[]; type == "string" and length > 0)) | @tsv
    ' "${configFile}") || return 1
    IFS=$'\t' read -r xhttpTlsHost xhttpTlsPath <<<"${xhttpTlsIdentity}"
    padmIsValidHostName "${xhttpTlsHost}" || return 1
    [[ "${xhttpTlsPath}" == /*xhttp/ ]] || return 1
    local xhttpTlsPathPrefix=${xhttpTlsPath#/}
    xhttpTlsPathPrefix=${xhttpTlsPathPrefix%xhttp/}
    padmIsSafeRoutePathSegment "${xhttpTlsPathPrefix}" || return 1
    # 前端损坏时仍可独立复用已校验的 Xray 账号。
    currentClients=$(jq -ec '.inbounds[0].settings.clients | select(type == "array")' "${configFile}") || return 1
    currentUUID=$(jq -r '.[0].id // empty' <<<"${currentClients}") || return 1
    # 仅前置文件缺失或不一致返回 2，允许入口引导放弃复用后重装。
    xhttpTlsFront=$(nginxConfigFilePath alone.conf) || return 1
    [[ -e "${xhttpTlsFront}" || -L "${xhttpTlsFront}" ]] || return 2
    [[ -f "${xhttpTlsFront}" && -r "${xhttpTlsFront}" ]] || return 1
    isXhttpTlsNginxConfig || return 2
    xhttpTlsPublicPort=$(readXhttpTlsNginxPort) || return 2
    [[ "${xhttpTlsPublicPort}" != 31308 ]] || return 2
    xhttpTlsNginxMatches "${xhttpTlsFront}" "${xhttpTlsPublicPort}" "${xhttpTlsHost}" "${xhttpTlsPath}" || return 2
    currentPort=${xhttpTlsPublicPort}
    currentHost=${xhttpTlsHost}
    currentPath=${xhttpTlsPathPrefix}
}

# 检查文件目录以及path路径
readConfigHostPathUUID() {
    local realityEntryHostPath
    local configDir configFile
    currentPath=
    currentDefaultPort=
    currentUUID=
    currentClients=
    currentHost=
    currentPort=
    currentCDNAddress=
    singBoxVMessWSPath=
    singBoxVLESSWSPath=
    singBoxVMessHTTPUpgradePath=

    for configDir in "${configPath:-}" "${singBoxConfigPath:-}"; do
        [[ -n "${configDir}" && -d "${configDir}" ]] || continue
        for configFile in "${configDir%/}"/*.json; do
            [[ -f "${configFile}" ]] || continue
            jq empty "${configFile}" >/dev/null 2>&1 || return 1
        done
    done

    if [[ "${coreInstallType}" == "1" ]]; then

        # 安装
        if [[ -n "${frontingType}" ]]; then
            currentHost=$(jq -r .inbounds[0].streamSettings.tlsSettings.certificates[0].certificateFile "${configPath}${frontingType}.json" | awk -F '[t][l][s][/]' '{print $2}')
            currentHost=${currentHost%.crt}
            if [[ -z "${currentHost}" || "${currentHost}" == "null" ]]; then
                currentHost=$(resolveInstalledTLSDomain 2>/dev/null || true)
            fi

            currentPort=$(jq .inbounds[0].port "${configPath}${frontingType}.json") || return 1

            currentDefaultPort=$(corePortSubscriptionPort "${currentPort}") || return 1
            currentUUID=$(jq -r '.inbounds[0].settings.clients[0] | .id // .password // empty' "${configPath}${frontingType}.json")
            currentClients=$(jq -r .inbounds[0].settings.clients "${configPath}${frontingType}.json")
        fi

        # reality
        if currentProtocolHas 1 && [[ -f "${configPath}07_VLESS_vision_reality_inbounds.json" ]]; then

            currentClients=$(jq -r .inbounds[1].settings.clients "${configPath}07_VLESS_vision_reality_inbounds.json")
            currentUUID=$(jq -r .inbounds[1].settings.clients[0].id "${configPath}07_VLESS_vision_reality_inbounds.json")
            xrayVLESSRealityVisionPort=$(jq -r .inbounds[0].port "${configPath}07_VLESS_vision_reality_inbounds.json")
            if [[ "${currentPort}" == "${xrayVLESSRealityVisionPort}" ]]; then
                xrayVLESSRealityVisionPort="${currentDefaultPort}"
            fi
        fi
        # reality xhttp
        if currentProtocolHas 2; then

            currentClients=$(jq -r .inbounds[0].settings.clients "${configPath}12_VLESS_XHTTP_inbounds.json") || return 1
            currentUUID=$(jq -r .inbounds[0].settings.clients[0].id "${configPath}12_VLESS_XHTTP_inbounds.json")
            xrayVLESSRealityXHTTPort=$(jq -r .inbounds[0].port "${configPath}12_VLESS_XHTTP_inbounds.json")
            if [[ "${currentPort}" == "${xrayVLESSRealityXHTTPort}" ]]; then
                xrayVLESSRealityXHTTPort="${currentDefaultPort}"
            fi
            currentPath=$(jq -r .inbounds[0].streamSettings.xhttpSettings.path "${configPath}12_VLESS_XHTTP_inbounds.json" | awk -F "[/]" '{print $2}')
            currentPath=${currentPath%xHTTP}
        fi
        if currentProtocolHas 32; then
            configFile=$(protocolConfigFile 32) || return 1
            readXhttpTlsEntry "${configFile}" || return $?
            currentDefaultPort=$(corePortSubscriptionPort "${currentPort}") || return 1
        fi
        # 回落前端没有用户时，从实际启用的协议读取，保留重装凭据。
        if ! jq -e 'type == "array" and length > 0' <<<"${currentClients:-[]}" >/dev/null 2>&1; then
            local protocolId storedClients
            for protocolId in 26 21 22 23 24 25 28 29; do
                currentProtocolHas "${protocolId}" || continue
                configFile=$(protocolConfigFile "${protocolId}") || continue
                storedClients=$(jq -c '.inbounds[0].settings.clients // []' "${configFile}") || return 1
                jq -e 'type == "array" and length > 0' <<<"${storedClients}" >/dev/null 2>&1 || continue
                currentClients=${storedClients}
                currentUUID=$(jq -r '.[0] | .id // .password // empty' <<<"${currentClients}") || return 1
                break
            done
        fi
    elif [[ "${coreInstallType}" == "2" ]]; then
        if [[ -n "${frontingType}" ]]; then
            currentHost=$(jq -r '.inbounds[0].tls.server_name | if . == null then "null" elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid server_name") end' "${configPath}${frontingType}.json") || return 1
            if currentProtocolHas 23 && [[ "${currentHost}" == "null" ]]; then
                currentHost=$(grep 'server_name' <"${nginxConfigPath}sing_box_VMess_HTTPUpgrade.conf" | awk '{print $2}')
                currentHost=${currentHost//;/}
            fi
            if [[ -z "${currentHost}" || "${currentHost}" == "null" ]]; then
                if [[ -n "${AUTO_ENTRY_HOST:-}" ]]; then
                    currentHost=${AUTO_ENTRY_HOST}
                elif [[ -n "${domain:-}" ]]; then
                    currentHost=${domain}
                else
                    currentHost=$(getPublicIP)
                fi
            fi
            currentUUID=$(jq -r .inbounds[0].users[0].uuid "${configPath}${frontingType}.json")
            currentClients=$(jq -r .inbounds[0].users "${configPath}${frontingType}.json")
        elif [[ -n "${frontingTypeReality}" ]]; then
            currentUUID=$(jq -r .inbounds[0].users[0].uuid "${configPath}${frontingTypeReality}.json") || return 1
            currentClients=$(jq -r .inbounds[0].users "${configPath}${frontingTypeReality}.json")
        fi
    fi

    [[ "${currentUUID}" != "null" ]] || currentUUID=

    # 读取path
    if [[ -n "${configPath}" && -n "${frontingType}" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            local fallback
            fallback=$(jq -r -c '.inbounds[0].settings.fallbacks[]?|select(.path)' "${configPath}${frontingType}.json" | head -1)

            local path
            path=$(echo "${fallback}" | jq -r .path | awk -F "[/]" '{print $2}')

            if [[ $(echo "${fallback}" | jq -r .dest) == 31297 ]]; then
                currentPath=${path%ws}
            elif [[ $(echo "${fallback}" | jq -r .dest) == 31299 ]]; then
                currentPath=${path%vws}
            elif [[ $(echo "${fallback}" | jq -r .dest) == 31301 ]]; then
                currentPath=${path%grpc}
            elif [[ $(echo "${fallback}" | jq -r .dest) == 31304 ]]; then
                currentPath=${path%trojangrpc}
            elif [[ $(echo "${fallback}" | jq -r .dest) == 31306 ]]; then
                currentPath=${path}
            fi

            # 尝试读取alpn h2 Path
            if [[ -z "${currentPath}" ]]; then
                dest=$(jq -r -c '.inbounds[0].settings.fallbacks[]?|select(.alpn)|.dest' "${configPath}${frontingType}.json" | head -1)
                if [[ "${dest}" == "31302" || "${dest}" == "31304" ]]; then
                    # checkBTPanel
                    # check1Panel
                    if [[ -f "${nginxConfigPath}alone.conf" ]]; then
                        if grep -q "trojangrpc {" <"${nginxConfigPath}alone.conf"; then
                            currentPath=$(grep "trojangrpc {" <"${nginxConfigPath}alone.conf" | awk -F "[/]" '{sub(/[[:space:]].*$/, "", $2); print $2}')
                            currentPath=${currentPath%trojangrpc}
                        elif grep -q "grpc {" <"${nginxConfigPath}alone.conf"; then
                            currentPath=$(grep "grpc {" <"${nginxConfigPath}alone.conf" | head -1 | awk -F "[/]" '{sub(/[[:space:]].*$/, "", $2); print $2}')
                            currentPath=${currentPath%grpc}
                        fi
                    fi
                fi
            fi
            if [[ -z "${currentPath}" && -f "${configPath}12_VLESS_XHTTP_inbounds.json" ]]; then
                currentPath=$(jq -r .inbounds[0].streamSettings.xhttpSettings.path "${configPath}12_VLESS_XHTTP_inbounds.json" | awk -F "[/]" '{print $2}')
                currentPath=${currentPath%xHTTP}
            fi
        elif [[ "${coreInstallType}" == "2" && -f "${singBoxConfigPath}05_VMess_WS_inbounds.json" ]]; then
            singBoxVMessWSPath=$(jq -r .inbounds[0].transport.path "${singBoxConfigPath}05_VMess_WS_inbounds.json")
            currentPath=$(jq -r .inbounds[0].transport.path "${singBoxConfigPath}05_VMess_WS_inbounds.json" | awk -F "[/]" '{print $2}')
        fi
        if [[ "${coreInstallType}" == "2" && -f "${singBoxConfigPath}03_VLESS_WS_inbounds.json" ]]; then
            singBoxVLESSWSPath=$(jq -r '.inbounds[0].transport.path | if . == null then "" elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid path") end' "${singBoxConfigPath}03_VLESS_WS_inbounds.json") || return 1
            currentPath=$(printf '%s\n' "${singBoxVLESSWSPath}" | awk -F "[/]" '{print $2}')
            currentPath=${currentPath%ws}
        fi
    fi
    if [[ -n "${singBoxConfigPath}" && -f "${singBoxConfigPath}11_VMess_HTTPUpgrade_inbounds.json" ]]; then
        singBoxVMessHTTPUpgradePath=$(jq -r .inbounds[0].transport.path "${singBoxConfigPath}11_VMess_HTTPUpgrade_inbounds.json")
        if [[ -z "${currentPath}" || "${coreInstallType}" == "2" ]]; then
            currentPath=$(jq -r .inbounds[0].transport.path "${singBoxConfigPath}11_VMess_HTTPUpgrade_inbounds.json" | awk -F "[/]" '{print $2}')
        fi
    fi
    if declare -F realityEntryHostFile >/dev/null 2>&1; then
        realityEntryHostPath=$(realityEntryHostFile)
    else
        realityEntryHostPath="${PADM_REALITY_ENTRY_HOST_FILE:-/etc/padm/reality_entry_host}"
    fi
    if [[ -f "${realityEntryHostPath}" ]]; then
        realityEntryHost=$(head -1 "${realityEntryHostPath}")
    fi
    currentCDNAddress=$(cdnStoredAddress) || return 1
    # 未指定 CDN 时，协议 32 使用证书域名，协议 2 仍使用自己的 Reality 连接地址。
    if ! protocolSelectionHasAny "${currentInstallProtocolType:-}" 32; then
        currentCDNAddress=${currentCDNAddress:-${currentHost}}
    fi
    if [[ -n "${currentClients}" ]]; then
        jq -e 'type == "array"' <<<"${currentClients}" >/dev/null 2>&1 || return 1
    fi
}


# 状态展示
showInstallStatus() {
    local protocolId name category protocols= coreStatus="未运行"
    local vlessEncryptionStateFile="${PADM_VLESS_ENCRYPTION_STATE_FILE:-/etc/padm/xray/vless_encryption.json}"
    case "${coreInstallType}" in
    1)
        xrayRunning && coreStatus="运行中"
        menuLine "核心：Xray-core · ${coreStatus}"
        ;;
    2)
        singBoxRunning && coreStatus="运行中"
        menuLine "核心：sing-box · ${coreStatus}"
        ;;
    *)
        menuLine "核心：未安装"
        return 0
        ;;
    esac

    # 直接调用默认刷新；菜单首帧可传 cached 复用启动阶段的状态快照。
    [[ "${1:-refresh}" == "cached" ]] || readInstallProtocolType || return 1

    while IFS='|' read -r protocolId name category _; do
        [[ "${category}" == node ]] || continue
        currentProtocolHas "${protocolId}" || continue
        protocols+="${protocols:+、}${name}"
    done < <(protocolCapabilityRegistry)
    menuLine "已安装协议：${protocols:-无}"
    if [[ "${coreInstallType}" == "1" && -f "${vlessEncryptionStateFile}" ]] &&
        currentProtocolHasAny 1 2 &&
        jq -e '.enabled == true' "${vlessEncryptionStateFile}" >/dev/null 2>&1; then
        menuLine "VLESS Encryption：已启用（实验功能）"
    fi
}
