#!/usr/bin/env bash

singBoxSubscribeAppendFilter() {
    local objectFilter=$1
    shift
    jq -nr "$@" "${objectFilter} | \". += [\" + (. | tojson) + \"]\""
}

vlessEncryptionForConfig() {
    local configFile=$1
    local inboundIndex=$2
    local stateFile=${PADM_VLESS_ENCRYPTION_STATE_FILE:-/etc/padm/xray/vless_encryption.json}
    local enabled

    if [[ "${coreInstallType}" != "1" || ! -f "${configFile}" ]]; then
        printf 'none\n'
        return
    fi
    enabled=$(jq -ser --argjson index "${inboundIndex}" '
        select(length == 1 and (.[0] | type) == "object") |
        (.[0].inbounds[$index].settings.decryption | if . == null then "none" else . end) |
        select(type == "string" and (any(explode[]; . < 32 or . == 127) | not)) |
        if . == "" or . == "none" then "no" else "yes" end
    ' "${configFile}" 2>/dev/null) || return 1
    if [[ "${enabled}" == no ]]; then
        printf 'none\n'
        return
    fi
    # 服务端私密解密材料只在 jq 内比较，命令行仅包含文件路径和入站索引。
    jq -ser --slurpfile config "${configFile}" --argjson index "${inboundIndex}" '
        select(($config | length) == 1 and ($config[0] | type) == "object") |
        $config[0].inbounds[$index].settings.decryption as $decryption |
        select($decryption | type == "string" and . != "" and . != "none" and
            (any(explode[]; . < 32 or . == 127) | not)) |
        select(length == 1 and (.[0] | type) == "object") | .[0] |
        select(.enabled == true and
            .decryption == $decryption and
            (.encryption | type) == "string" and
            (.encryption | any(explode[]; . < 32 or . == 127) | not) and
            .encryption != "" and
            .encryption != "none") |
        .encryption
    ' "${stateFile}" 2>/dev/null
}

emitVlessTcpSubscribeOutput() {
    local port=$1 email=$2 id=$3 user=$6
    local defaultLink clashMetaBlock singBoxFilter

    defaultLink="vless://${id}@$(formatUriAuthorityHost "${currentHost}"):${port}?encryption=none&security=tls&type=tcp&host=${currentHost}&fp=chrome&headerType=none&sni=${currentHost}&flow=xtls-rprx-vision#${email}"
    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: vless
    server: ${currentHost}
    port: ${port}
    uuid: ${id}
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    client-fingerprint: chrome
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"vless",server:$server,server_port:$port,uuid:$uuid,flow:"xtls-rprx-vision",tls:{enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"}},packet_encoding:"xudp"}' --arg tag "${email}" --arg server "${currentHost}" --argjson port "${port}" --arg uuid "${id}" --arg sni "${currentHost}") || return 1

    subscribeOutputTitle "通用格式：VLESS TCP TLS Vision"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：VLESS TCP TLS Vision"
    echoContent green "协议类型:VLESS，地址:${currentHost}，端口:${port}，用户ID:${id}，安全:tls，client-fingerprint: chrome（兼容模拟，不作为抗封锁保证），传输方式:tcp，flow:xtls-rprx-vision，账户名:${email}\n"
    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"

}

emitVmessWsSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 path=$5 user=$6
    local vmessJson qrCodeBase64Default defaultLink clashMetaBlock singBoxFilter
    vmessJson=$(serializeVmessShareJson "${port}" "${email}" "${id}" "${currentHost}" "${path}" ws "${add}") || return 1
    qrCodeBase64Default=$(printf '%s' "${vmessJson}" | base64 -w 0) || return 1
    defaultLink="vmess://${qrCodeBase64Default}"

    subscribeOutputTitle "通用 JSON：VMess WS TLS"
    echoContent green "    ${vmessJson}\n"
    subscribeOutputTitle "通用链接：VMess WS TLS"
    showProtocolShareLink "${defaultLink}"

    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: vmess
    server: ${add}
    port: ${port}
    uuid: ${id}
    alterId: 0
    cipher: aes-128-gcm
    udp: true
    tls: true
    client-fingerprint: chrome
    servername: ${currentHost}
    network: ws
    ws-opts:
      path: ${path}
      headers:
        Host: ${currentHost}
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"vmess",server:$server,server_port:$port,uuid:$uuid,security:"aes-128-gcm",alter_id:0,tls:{enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"}},packet_encoding:"packetaddr",transport:{type:"ws",path:$path,headers:{Host:$host},max_early_data:2048,early_data_header_name:"Sec-WebSocket-Protocol"}}' --arg tag "${email}" --arg server "${add}" --argjson port "${port}" --arg uuid "${id}" --arg sni "${currentHost}" --arg path "${path}" --arg host "${currentHost}") || return 1
    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"

}

emitVlessWsSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 path=$5 user=$6
    local defaultLink clashMetaBlock singBoxFilter

    defaultLink="vless://${id}@$(formatUriAuthorityHost "${add}"):${port}?encryption=none&security=tls&type=ws&host=${currentHost}&sni=${currentHost}&fp=chrome&path=${path}#${email}"
    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: vless
    server: ${add}
    port: ${port}
    uuid: ${id}
    udp: true
    tls: true
    network: ws
    client-fingerprint: chrome
    servername: ${currentHost}
    ws-opts:
      path: ${path}
      headers:
        Host: ${currentHost}
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"vless",server:$server,server_port:$port,uuid:$uuid,tls:{enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"}},multiplex:{enabled:false,protocol:"smux",max_streams:32},packet_encoding:"xudp",transport:{type:"ws",path:$path,headers:{Host:$host}}}' --arg tag "${email}" --arg server "${add}" --argjson port "${port}" --arg uuid "${id}" --arg sni "${currentHost}" --arg path "${path}" --arg host "${currentHost}") || return 1

    subscribeOutputTitle "通用格式：VLESS WS TLS"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：VLESS WS TLS"
    echoContent green "    协议类型:VLESS，地址:${add}，TLS域名/SNI:${currentHost}，端口:${port}，client-fingerprint: chrome（兼容模拟，不作为抗封锁保证）,用户ID:${id}，安全:tls，传输方式:ws，路径:${path}，账户名:${email}\n"
    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"

}

serializeMihomoXHTTPOptions() {
    # Mihomo 下行默认沿用上行身份，普通 TLS 下行要显式清除 REALITY。
    jq -r --arg security "${2:-reality}" '
        def present: with_entries(select(.value != null));
        def reuse:
            ({"max-concurrency":.maxConcurrency,"max-connections":.maxConnections,
             "c-max-reuse-times":.cMaxReuseTimes,"h-max-request-times":.hMaxRequestTimes,
             "h-max-reusable-secs":.hMaxReusableSecs} | present | map_values(tostring)) +
             ({"h-keep-alive-period":.hKeepAlivePeriod} | present);
        def download:
            {server:.address,port,tls:true,path:.xhttpSettings.path,host:.xhttpSettings.host} +
            if .security == "tls" then
                {servername:.tlsSettings.serverName,alpn:.tlsSettings.alpn} +
                (if $security == "reality" then {"reality-opts":{"public-key":""}} else {} end)
            else
                {servername:.realitySettings.serverName,"reality-opts":(.realitySettings |
                    {"public-key":.publicKey,"short-id":.shortId,"support-x25519mlkem768":true} | present)}
            end | present;
        ({"x-padding-bytes":.xPaddingBytes,"sc-max-each-post-bytes":.scMaxEachPostBytes,
          "sc-min-posts-interval-ms":.scMinPostsIntervalMs} | present | map_values(tostring)) +
        {"no-grpc-header":.noGRPCHeader,
         "reuse-settings":(.xmux | if . != null then reuse else null end),
         "download-settings":(.downloadSettings | if . != null then download else null end)} |
        present | to_entries | map("\n      \(.key): \(.value | tojson)") | join("")
    ' <<<"$1"
}

emitVlessXHTTPTlsSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 user=$6
    local configFile="${configPath%/}/32_VLESS_XHTTP_TLS_inbounds.json"
    local values host path mode extra extraParam='' optionsYaml='' defaultLink serverYaml
    validUuidValue "${id}" && padmIsValidHostName "${currentHost}" && subscribeOutputSafeHostValue "${add}" || return 1
    values=$(jq -ser '
        select(length == 1) | .[0].inbounds[0] |
        select(.protocol == "vless" and .settings.decryption == "none") |
        .streamSettings | select(.network == "xhttp" and (.security // "none") == "none") |
        .xhttpSettings | [.host,.path,(.mode // "auto")] |
        select(all(.[]; type == "string" and (test("[[:cntrl:]]") | not))) | join("\u001f")
    ' "${configFile}") || return 1
    IFS=$'\037' read -r host path mode <<<"${values}"
    padmIsValidHostName "${host}" && [[ "${host,,}" == "${currentHost,,}" && "${path}" == /*/ ]] &&
        subscribeOutputSafeRouteValue "${path}" || return 1
    case "${mode}" in auto|packet-up|stream-up) ;; *) return 1 ;; esac
    extra=$(xrayXHTTPExtra "${configFile}") && serverYaml=$(serializeYamlString "${add}") || return 1
    if [[ -n "${extra}" ]]; then
        extraParam=$(encodeUriUserInfoComponent "${extra}") &&
            optionsYaml=$(serializeMihomoXHTTPOptions "${extra}" tls) || return 1
    fi
    printf -v defaultLink 'vless://%s@%s:%s?encryption=none&security=tls&type=xhttp&sni=%s&host=%s&fp=chrome&alpn=h2&path=%s&mode=%s%s#%s' \
        "${id}" "$(formatUriAuthorityHost "${add}")" "${port}" "${currentHost}" "${host}" "${path}" "${mode}" "${extraParam:+&extra=${extraParam}}" "${email}"
    subscribeOutputTitle "通用格式：VLESS XHTTP TLS"
    showProtocolShareLink "${defaultLink}"
    appendDefaultSubscribeLine "${user}" "${defaultLink}" || return 1
    appendClashMetaSubscribeLines "${user}" <<EOF
  - name: "${email}"
    type: vless
    server: ${serverYaml}
    port: ${port}
    uuid: ${id}
    udp: true
    tls: true
    network: xhttp
    client-fingerprint: chrome
    alpn:
      - h2
    servername: ${currentHost}
    xhttp-opts:
      path: ${path}
      host: ${host}
      mode: ${mode}${optionsYaml}
EOF
}

emitVlessXHTTPSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 path=$5 user=$6
    local xrayConfigDir=${configPath:-${PADM_XRAY_CONF_DIR:-/etc/padm/xray/conf}}
    local xhttpConfigFile=${PADM_VLESS_XHTTP_CONFIG_FILE:-${xrayConfigDir%/}/12_VLESS_XHTTP_inbounds.json}
    local vlessEncryption mihomoEncryption=
    local defaultLink xhttpHost xhttpMode publicKeyYaml realityMldsa65Verify='' xhttpExtra='' xhttpOptionsYaml=''
    local realitySNI=${xrayVLESSRealityXHTTPSNI} publicKey=${currentRealityXHTTPPublicKey}
    if ! vlessEncryption=$(vlessEncryptionForConfig "${xhttpConfigFile}" 0); then
        errorCard "订阅输出生成失败" "VLESS Encryption 配置与状态不一致，请重新启用或关闭实验功能后重试"
        return 1
    fi
    if [[ "${vlessEncryption}" != "none" ]]; then
        mihomoEncryption=$(serializeYamlString "${vlessEncryption}") || return 1
    fi
    if [[ -f "${xhttpConfigFile}" ]]; then
        xhttpExtra=$(xrayXHTTPExtra "${xhttpConfigFile}") || { errorCard "订阅输出生成失败" "XHTTP 高级配置读取失败"; return 1; }
        if [[ -n "${xhttpExtra}" ]]; then
            xhttpOptionsYaml=$(serializeMihomoXHTTPOptions "${xhttpExtra}") || return 1
        fi
        realitySNI=$(jq -r --arg fallback "${realitySNI}" '.inbounds[0].streamSettings.realitySettings.serverNames[0] | if . == null then $fallback elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid serverName") end' "${xhttpConfigFile}") || return 1
        publicKey=$(jq -r --arg fallback "${publicKey}" '.inbounds[0].streamSettings.realitySettings.publicKey | if . == null then $fallback elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid publicKey") end' "${xhttpConfigFile}") || return 1
        realityMldsa65Verify=$(jq -r '.inbounds[0].streamSettings.realitySettings.mldsa65Verify | if . == null then empty elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid mldsa65Verify") end' "${xhttpConfigFile}") || return 1
    fi
    subscribeOutputSafeHostValue "${realitySNI}" || return 1
    subscribeOutputSafeLabel "${publicKey}" && [[ "${publicKey}" != *[:@]* ]] || return 1
    [[ -z "${realityMldsa65Verify}" ]] || { subscribeOutputSafeLabel "${realityMldsa65Verify}" && [[ "${realityMldsa65Verify}" != *[:@]* ]]; } || return 1
    publicKeyYaml=$(serializeYamlString "${publicKey}") || return 1
    if ! path=$(xrayRealityXHTTPSetting path "${path}") ||
        ! xhttpHost=$(xrayRealityXHTTPSetting host "${realitySNI}") ||
        ! xhttpMode=$(xrayRealityXHTTPSetting mode auto); then
        errorCard "订阅输出生成失败" "XHTTP 配置读取失败"
        return 1
    fi
    if ! subscribeOutputSafeRouteValue "${path}"; then
        errorCard "订阅输出生成失败" "XHTTP path 格式不合法"
        return 1
    fi
    if [[ -n "${xhttpHost}" ]] && ! subscribeOutputSafeHostValue "${xhttpHost}"; then
        errorCard "订阅输出生成失败" "XHTTP host 格式不合法"
        return 1
    fi
    local xhttpHostYaml="${xhttpHost}"
    [[ -n "${xhttpHostYaml}" ]] || xhttpHostYaml='""'
    case "${xhttpMode}" in
    auto | stream-one | packet-up | stream-up) ;;
    *)
        errorCard "订阅输出生成失败" "XHTTP mode 不受支持"
        return 1
        ;;
    esac
    defaultLink=$(serializeVlessRealityXHTTPLink "${id}" "${add}" "${port}" "${realitySNI}" "${path}" "${publicKey}" "${email}" "${vlessEncryption}" "${xhttpHost}" "${xhttpMode}" "${realityMldsa65Verify}" "${xhttpExtra}") || return 1

    subscribeOutputTitle "通用格式：VLESS Reality XHTTP Vision XMUX"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：VLESS Reality XHTTP Vision XMUX"
    echoContent green "协议类型:VLESS reality，入口地址:${add}，publicKey:${publicKey}，shortId: 6ba85179e30d4fc2${realityMldsa65Verify:+，pqv=${realityMldsa65Verify}}，serverNames：${realitySNI}，端口:${port}，XHTTP host:${xhttpHost}，路径：${path}，mode:${xhttpMode}，Reality SNI:${realitySNI}，用户ID:${id}，传输方式:xhttp，账户名:${email}\n"
    appendDefaultSubscribeLine "${user}" "${defaultLink}" || return 1

    appendClashMetaSubscribeLines "${user}" <<EOF || return 1
  - name: "${email}"
    type: vless
    server: ${add}
    port: ${port}
    uuid: ${id}
${mihomoEncryption:+    encryption: ${mihomoEncryption}
}    udp: true
    tls: true
    network: xhttp
    client-fingerprint: chrome
    alpn:
      - h2
    servername: ${realitySNI}
    xhttp-opts:
      path: ${path}
      host: ${xhttpHostYaml}
      mode: ${xhttpMode}${xhttpOptionsYaml}
    reality-opts:
      public-key: ${publicKeyYaml}
      short-id: 6ba85179e30d4fc2
      support-x25519mlkem768: true
EOF

}

emitVlessGrpcSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 user=$6
    local defaultLink clashMetaBlock singBoxFilter

    defaultLink="vless://${id}@$(formatUriAuthorityHost "${add}"):${port}?encryption=none&security=tls&type=grpc&host=${currentHost}&path=${currentPath}grpc&serviceName=${currentPath}grpc&fp=chrome&alpn=h2&sni=${currentHost}#${email}"
    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: vless
    server: ${add}
    port: ${port}
    uuid: ${id}
    udp: true
    tls: true
    network: grpc
    client-fingerprint: chrome
    servername: ${currentHost}
    grpc-opts:
      grpc-service-name: ${currentPath}grpc
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"vless",server:$server,server_port:$port,uuid:$uuid,tls:{enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"}},packet_encoding:"xudp",transport:{type:"grpc",service_name:$service}}' --arg tag "${email}" --arg server "${add}" --argjson port "${port}" --arg uuid "${id}" --arg sni "${currentHost}" --arg service "${currentPath}grpc") || return 1

    subscribeOutputTitle "通用格式：VLESS gRPC TLS"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：VLESS gRPC TLS"
    echoContent green "    协议类型:VLESS，地址:${add}，TLS域名/SNI:${currentHost}，端口:${port}，用户ID:${id}，安全:tls，传输方式:gRPC，alpn:h2，client-fingerprint: chrome（兼容模拟，不作为抗封锁保证）,serviceName:${currentPath}grpc，账户名:${email}\n"
    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"

}

emitTrojanSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 user=$6
    local host=${add:-${currentHost}}
    subscribeOutputSafeHostValue "${host}" || return 1
    local encodedId yamlPassword defaultLink clashMetaBlock singBoxFilter
    encodedId=$(encodeUriUserInfoComponent "${id}") || return 1
    yamlPassword=$(serializeYamlString "${id}") || return 1
    defaultLink="trojan://${encodedId}@$(formatUriAuthorityHost "${host}"):${port}?peer=${host}&fp=chrome&sni=${host}&alpn=http/1.1#${email}_Trojan"
    subscribeOutputTitle "通用链接：Trojan TLS"
    showProtocolShareLink "${defaultLink}"

    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: trojan
    server: ${host}
    port: ${port}
    password: ${yamlPassword}
    client-fingerprint: chrome
    udp: true
    sni: ${host}
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"trojan",server:$server,server_port:$port,password:$password,tls:{alpn:["http/1.1"],enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"}}}' --arg tag "${email}" --arg server "${host}" --argjson port "${port}" --arg password "${id}" --arg sni "${host}") || return 1
    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"

}

emitTrojanGrpcSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 user=$6
    local encodedId yamlPassword defaultLink clashMetaBlock singBoxFilter
    encodedId=$(encodeUriUserInfoComponent "${id}") || return 1
    yamlPassword=$(serializeYamlString "${id}") || return 1
    defaultLink="trojan://${encodedId}@$(formatUriAuthorityHost "${add}"):${port}?encryption=none&peer=${currentHost}&security=tls&type=grpc&fp=chrome&sni=${currentHost}&alpn=h2&path=${currentPath}trojangrpc&serviceName=${currentPath}trojangrpc#${email}"

    subscribeOutputTitle "通用链接：Trojan gRPC TLS"
    showProtocolShareLink "${defaultLink}"
    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    server: ${add}
    port: ${port}
    type: trojan
    password: ${yamlPassword}
    network: grpc
    sni: ${currentHost}
    udp: true
    grpc-opts:
      grpc-service-name: ${currentPath}trojangrpc
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"trojan",server:$server,server_port:$port,password:$password,tls:{enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"}},transport:{type:"grpc",service_name:$service,idle_timeout:"15s",ping_timeout:"15s",permit_without_stream:false},multiplex:{enabled:false,protocol:"smux",max_streams:32}}' --arg tag "${email}" --arg server "${add}" --argjson port "${port}" --arg password "${id}" --arg sni "${currentHost}" --arg service "${currentPath}trojangrpc") || return 1
    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"

}

emitHysteriaSubscribeOutput() {
    local port=$1 email=$2 id=$3 user=$6
    local clashMetaPortContent="port: ${port}"
    local uriPort=${port}
    local singBoxPortExpression='{server_port:($port|tonumber)}'
    if [[ "${port}" == *-* ]]; then
        clashMetaPortContent="ports: ${port}"
        singBoxPortExpression='{server_ports:[$ports]}'
    fi

    local bandwidthMode=${hysteria2BandwidthMode:-brutal}
    local bandwidthUriParams='' bandwidthClashBlock='' bandwidthSingBoxExpression='{}'
    if [[ "${bandwidthMode}" == "brutal" ]]; then
        if ! [[ "${hysteria2ClientUploadSpeed:-}" =~ ^[0-9]+$ && "${hysteria2ClientDownloadSpeed:-}" =~ ^[0-9]+$ ]] ||
            ((10#${hysteria2ClientUploadSpeed} <= 0 || 10#${hysteria2ClientDownloadSpeed} <= 0)); then
            errorCard "订阅输出生成失败" "Hysteria2 Brutal 带宽配置不合法"
            return 1
        fi
        bandwidthUriParams="&upmbps=${hysteria2ClientUploadSpeed}&downmbps=${hysteria2ClientDownloadSpeed}"
        bandwidthClashBlock=$(printf '    up: "%s Mbps"\n    down: "%s Mbps"\n' "${hysteria2ClientUploadSpeed}" "${hysteria2ClientDownloadSpeed}")
        bandwidthSingBoxExpression='{up_mbps:($up|tonumber),down_mbps:($down|tonumber)}'
    elif [[ "${bandwidthMode}" != "bbr" ]]; then
        errorCard "订阅输出生成失败" "Hysteria2 拥塞模式不受支持"
        return 1
    fi

    local obfsUriParams='' obfsClashBlock='' obfsSingBoxExpression='{}'
    if [[ -n "${hysteria2ObfsType:-}" ]]; then
        local encodedObfsPassword obfsYamlType obfsYamlPassword
        [[ "${hysteria2ObfsType}" == "salamander" || "${hysteria2ObfsType}" == "gecko" ]] || {
            errorCard "订阅输出生成失败" "Hysteria2 混淆类型不受支持"
            return 1
        }
        [[ -n "${hysteria2ObfsPassword:-}" ]] || {
            errorCard "订阅输出生成失败" "Hysteria2 混淆密码为空"
            return 1
        }
        encodedObfsPassword=$(encodeUriUserInfoComponent "${hysteria2ObfsPassword:-}") || return 1
        obfsYamlType=$(serializeYamlString "${hysteria2ObfsType}") || return 1
        obfsYamlPassword=$(serializeYamlString "${hysteria2ObfsPassword:-}") || return 1
        obfsUriParams="&obfs=${hysteria2ObfsType}&obfs-password=${encodedObfsPassword}"
        obfsClashBlock=$(printf '    obfs: %s\n    obfs-password: %s\n' "${obfsYamlType}" "${obfsYamlPassword}")
        obfsSingBoxExpression='{obfs:{type:$obfs_type,password:$obfs_password}}'
    fi

    local encodedId yamlPassword defaultLink clashMetaBlock singBoxFilter
    encodedId=$(encodeUriUserInfoComponent "${id}") || return 1
    yamlPassword=$(serializeYamlString "${id}") || return 1
    defaultLink="hysteria2://${encodedId}@$(formatUriAuthorityHost "${currentHost}"):${uriPort}?peer=${currentHost}&insecure=0&sni=${currentHost}&alpn=h3${bandwidthUriParams}${obfsUriParams}#${email}"
    subscribeOutputTitle "通用链接：Hysteria2 TLS"
    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: hysteria2
    server: ${currentHost}
    ${clashMetaPortContent}
    password: ${yamlPassword}
    alpn:
        - h3
    sni: ${currentHost}
${bandwidthClashBlock}
${obfsClashBlock}
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter \
        "{tag:\$tag,type:\"hysteria2\",server:\$server} + (${singBoxPortExpression}) + (${bandwidthSingBoxExpression}) + {password:\$password,tls:{enabled:true,server_name:\$sni,alpn:[\"h3\"]}} + (${obfsSingBoxExpression})" \
        --arg tag "${email}" --arg server "${currentHost}" --arg port "${port}" --arg ports "${port/-/:}" \
        --arg up "${hysteria2ClientUploadSpeed:-}" --arg down "${hysteria2ClientDownloadSpeed:-}" \
        --arg password "${id}" --arg sni "${currentHost}" --arg obfs_type "${hysteria2ObfsType:-}" --arg obfs_password "${hysteria2ObfsPassword:-}") || return 1

    showProtocolShareLink "${defaultLink}"
    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}" || return 1
    subscribeOutputTitle "v2rayN：Hysteria2 TLS"
    jq -n \
        --arg server "$(formatUriAuthorityHost "${currentHost}"):${port}" \
        --arg auth "${id}" \
        --arg sni "${currentHost}" \
        '{server:$server,socks5:{listen:"127.0.0.1:7798",timeout:300},auth:$auth,tls:{sni:$sni}}'

}

emitVlessRealitySubscribeOutput() {
    local port=$1 email=$2 id=$3 user=$6
    local entryHost
    entryHost=$(realityEntryHost) || return 1
    subscribeOutputSafeHostValue "${entryHost}" || return 1

    local realitySNI=${xrayVLESSRealitySNI}
    local publicKey=${currentRealityPublicKey:-} publicKeyYaml
    local realityMldsa65Verify=
    local xrayConfigDir=${configPath:-${PADM_XRAY_CONF_DIR:-/etc/padm/xray/conf}}
    local realityConfigFile=${PADM_VLESS_REALITY_CONFIG_FILE:-${xrayConfigDir%/}/07_VLESS_vision_reality_inbounds.json}
    local vlessEncryption mihomoEncryption=
    if ! vlessEncryption=$(vlessEncryptionForConfig "${realityConfigFile}" 1); then
        errorCard "订阅输出生成失败" "VLESS Encryption 配置与状态不一致，请重新启用或关闭实验功能后重试"
        return 1
    fi
    if [[ "${vlessEncryption}" != "none" ]]; then
        mihomoEncryption=$(serializeYamlString "${vlessEncryption}") || return 1
    fi

    if [[ "${coreInstallType}" == "2" ]]; then
        realitySNI=${singBoxVLESSRealityVisionSNI}
        publicKey=${singBoxVLESSRealityPublicKey}
    elif [[ -f "${realityConfigFile}" ]]; then
        realitySNI=$(jq -r --arg fallback "${realitySNI}" '.inbounds[1].streamSettings.realitySettings.serverNames[0] | if . == null then $fallback elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid serverName") end' "${realityConfigFile}") || return 1
        publicKey=$(jq -r '.inbounds[1].streamSettings.realitySettings.publicKey | if . == null then empty elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid publicKey") end' "${realityConfigFile}") || return 1
        realityMldsa65Verify=$(jq -r '.inbounds[1].streamSettings.realitySettings.mldsa65Verify | if . == null then empty elif type == "string" and (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid mldsa65Verify") end' "${realityConfigFile}") || return 1
    fi
    subscribeOutputSafeHostValue "${realitySNI}" || return 1
    subscribeOutputSafeLabel "${publicKey}" && [[ "${publicKey}" != *[:@]* ]] || return 1
    [[ -z "${realityMldsa65Verify}" ]] || { subscribeOutputSafeLabel "${realityMldsa65Verify}" && [[ "${realityMldsa65Verify}" != *[:@]* ]]; } || return 1
    publicKeyYaml=$(serializeYamlString "${publicKey}") || return 1
    local defaultLink
    defaultLink=$(serializeVlessRealityVisionLink "${id}" "${entryHost}" "${port}" "${realitySNI}" "${publicKey}" "${realityMldsa65Verify}" "${email}" "${vlessEncryption}") || return 1
    local singBoxFilter
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"vless",server:$server,server_port:$port,uuid:$uuid,flow:"xtls-rprx-vision",tls:{enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"},reality:{enabled:true,public_key:$public_key,short_id:"6ba85179e30d4fc2"}},packet_encoding:"xudp"}' --arg tag "${email}" --arg server "${entryHost}" --argjson port "${port}" --arg uuid "${id}" --arg sni "${realitySNI}" --arg public_key "${publicKey}") || return 1
    subscribeOutputTitle "通用格式：VLESS Reality Vision"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：VLESS Reality Vision"
    echoContent green "协议类型:VLESS reality，地址:${entryHost}，publicKey:${publicKey}，shortId: 6ba85179e30d4fc2${realityMldsa65Verify:+，pqv=${realityMldsa65Verify}}，Reality目标SNI：${realitySNI}，端口:${port}，用户ID:${id}，传输方式:tcp，账户名:${email}\n"
    appendDefaultSubscribeLine "${user}" "${defaultLink}" || return 1
    appendClashMetaSubscribeBlock "${user}" "  - name: \"${email}\"
    type: vless
    server: ${entryHost}
    port: ${port}
    uuid: ${id}
${mihomoEncryption:+    encryption: ${mihomoEncryption}
}    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: ${realitySNI}
    reality-opts:
      public-key: ${publicKeyYaml}
      short-id: 6ba85179e30d4fc2
    client-fingerprint: chrome" || return 1

    appendSingBoxSubscribeLocalConfig "${user}" "${singBoxFilter}" || return 1

}

emitVlessRealityGrpcSubscribeOutput() {
    local port=$1 email=$2 id=$3 user=$6
    local entryHost
    entryHost=$(realityEntryHost) || return 1
    subscribeOutputSafeHostValue "${entryHost}" || return 1
    local realitySNI=${xrayVLESSRealitySNI}
    local publicKey=${currentRealityPublicKey:-} publicKeyYaml
    local realityMldsa65Verify=${currentRealityMldsa65Verify:-}

    if [[ -n "${singBoxVLESSRealityGRPCSNI:-}" ]]; then
        realitySNI=${singBoxVLESSRealityGRPCSNI}
    fi
    if [[ -n "${singBoxVLESSRealityPublicKey:-}" ]]; then
        publicKey=${singBoxVLESSRealityPublicKey}
    fi
    subscribeOutputSafeHostValue "${realitySNI}" || return 1
    subscribeOutputSafeLabel "${publicKey}" && [[ "${publicKey}" != *[:@]* ]] || return 1
    [[ -z "${realityMldsa65Verify}" ]] || { subscribeOutputSafeLabel "${realityMldsa65Verify}" && [[ "${realityMldsa65Verify}" != *[:@]* ]]; } || return 1
    publicKeyYaml=$(serializeYamlString "${publicKey}") || return 1

    local defaultLink
    defaultLink=$(serializeVlessRealityGrpcLink "${id}" "${entryHost}" "${port}" "${realitySNI}" "${publicKey}" "${realityMldsa65Verify}" "${email}") || return 1
    local singBoxFilter
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"vless",server:$server,server_port:$port,uuid:$uuid,tls:{enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"},reality:{enabled:true,public_key:$public_key,short_id:"6ba85179e30d4fc2"}},packet_encoding:"xudp",transport:{type:"grpc",service_name:"grpc"}}' --arg tag "${email}" --arg server "${entryHost}" --argjson port "${port}" --arg uuid "${id}" --arg sni "${realitySNI}" --arg public_key "${publicKey}") || return 1
    subscribeOutputTitle "通用格式：VLESS Reality gRPC"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：VLESS Reality gRPC"
    echoContent green "协议类型:VLESS reality，serviceName:grpc，地址:${entryHost}，publicKey:${publicKey}，shortId: 6ba85179e30d4fc2，Reality目标SNI：${realitySNI}，端口:${port}，用户ID:${id}，传输方式:gRPC，client-fingerprint：chrome（兼容模拟，Reality 伪装不依赖该项），账户名:${email}\n"
    appendDefaultSubscribeLine "${user}" "${defaultLink}" || return 1
    appendClashMetaSubscribeBlock "${user}" "  - name: \"${email}\"
    type: vless
    server: ${entryHost}
    port: ${port}
    uuid: ${id}
    network: grpc
    tls: true
    udp: true
    servername: ${realitySNI}
    reality-opts:
      public-key: ${publicKeyYaml}
      short-id: 6ba85179e30d4fc2
    grpc-opts:
      grpc-service-name: \"grpc\"
    client-fingerprint: chrome" || return 1

    appendSingBoxSubscribeLocalConfig "${user}" "${singBoxFilter}" || return 1

}

emitTuicSubscribeOutput() {
    local port=$1 email=$2 id=$3 user=$6
    local tuicUUID=
    tuicUUID=${id%%_*}

    local tuicPassword=
    tuicPassword=${id#*_}
    local encodedTuicUUID encodedTuicPassword yamlPassword defaultLink clashMetaBlock singBoxFilter
    local singBoxServerPort=${port}
    [[ "${port}" != *-* ]] || singBoxServerPort=${singBoxTuicPort:-${port}}
    encodedTuicUUID=$(encodeUriUserInfoComponent "${tuicUUID}") || return 1
    encodedTuicPassword=$(encodeUriUserInfoComponent "${tuicPassword}") || return 1
    yamlPassword=$(serializeYamlString "${tuicPassword}") || return 1
    defaultLink="tuic://${encodedTuicUUID}:${encodedTuicPassword}@$(formatUriAuthorityHost "${currentHost}"):${port}?congestion_control=${tuicAlgorithm}&alpn=h3&sni=${currentHost}&udp_relay_mode=native&allow_insecure=0#${email}"

    if [[ -z "${email}" ]]; then
        errorCard "读取配置失败，请重新安装"
        exit 0
    fi

    subscribeOutputTitle "通用链接：Tuic TLS"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：Tuic TLS"
    echoContent green "    协议类型:Tuic，地址:${currentHost}，端口：${port}，uuid：${tuicUUID}，password：${tuicPassword}，congestion-controller:${tuicAlgorithm}，alpn: h3，账户名:${email}\n"

    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    server: ${currentHost}
    type: tuic
    port: ${port}
    uuid: ${tuicUUID}
    password: ${yamlPassword}
    alpn:
     - h3
    congestion-controller: ${tuicAlgorithm}
    udp-relay-mode: native
    disable-sni: false
    reduce-rtt: false
    sni: ${currentHost}
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"tuic",server:$server,server_port:$port,uuid:$uuid,password:$password,congestion_control:$congestion,udp_relay_mode:"native",zero_rtt_handshake:false,tls:{enabled:true,server_name:$sni,alpn:["h3"]}}' --arg tag "${email}" --arg server "${currentHost}" --argjson port "${singBoxServerPort}" --arg uuid "${tuicUUID}" --arg password "${tuicPassword}" --arg congestion "${tuicAlgorithm}" --arg sni "${currentHost}") || return 1

    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}" || return 1
    subscribeOutputTitle "v2rayN：Tuic TLS"
    jq -n \
        --arg server "$(formatUriAuthorityHost "${currentHost}"):${port}" \
        --arg uuid "${tuicUUID}" \
        --arg password "${tuicPassword}" \
        --arg ip "${currentHost}" \
        --arg congestion "${tuicAlgorithm}" \
        '{relay:{server:$server,uuid:$uuid,password:$password,ip:$ip,congestion_control:$congestion,alpn:["h3"]},local:{server:"127.0.0.1:7798"},log_level:"warn"}'

}

emitShadowsocksSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 user=$6
    local host=${add:-${currentHost}}
    subscribeOutputSafeHostValue "${host}" || return 1
    local method="2022-blake3-aes-128-gcm"
    local defaultUserInfo defaultLink clashMetaBlock singBoxFilter yamlPassword

    defaultUserInfo=$(printf '%s' "${method}:${id}" | base64 -w 0) || return 1
    defaultLink="ss://${defaultUserInfo}@$(formatUriAuthorityHost "${host}"):${port}#${email}"
    yamlPassword=$(serializeYamlString "${id}") || return 1
    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: ss
    server: ${host}
    port: ${port}
    cipher: ${method}
    password: ${yamlPassword}
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"shadowsocks",server:$server,server_port:$port,method:$method,password:$password}' --arg tag "${email}" --arg server "${host}" --argjson port "${port}" --arg method "${method}" --arg password "${id}") || return 1

    subscribeOutputTitle "通用链接：Shadowsocks"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：Shadowsocks"
    echoContent green "协议类型:Shadowsocks，地址:${host}，端口:${port}，method:${method}，账户名:${email}\n"

    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"
}

emitNaiveSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 user=$6
    local host=${add:-${currentHost}}
    subscribeOutputTitle "通用链接：Naive TLS"
    echoContent green "    NaiveProxy 适合需要 TLS 指纹抗性的场景；需要真实域名和可信证书，不是无域名 Reality 替代。\n"

    local encodedEmail encodedId defaultLink
    encodedEmail=$(encodeUriUserInfoComponent "${email}") || return 1
    encodedId=$(encodeUriUserInfoComponent "${id}") || return 1
    defaultLink="naive+https://${encodedEmail}:${encodedId}@$(formatUriAuthorityHost "${host}"):${port}?padding=true#${email}"

    showProtocolShareLink "${defaultLink}"
    appendDefaultSubscribeLine "${user}" "${defaultLink}"
}

emitVmessHTTPUpgradeSubscribeOutput() {
    local port=$1 email=$2 id=$3 add=$4 path=$5 user=$6
    local vmessJson qrCodeBase64Default defaultLink clashMetaBlock singBoxFilter
    vmessJson=$(serializeVmessShareJson "${port}" "${email}" "${id}" "${currentHost}" "${path}" httpupgrade "${add}") || return 1
    qrCodeBase64Default=$(printf '%s' "${vmessJson}" | base64 -w 0) || return 1
    defaultLink="vmess://${qrCodeBase64Default}"

    subscribeOutputTitle "通用 JSON：VMess HTTPUpgrade TLS"
    echoContent green "    ${vmessJson}\n"
    subscribeOutputTitle "通用链接：VMess HTTPUpgrade TLS"
    showProtocolShareLink "${defaultLink}"

    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: vmess
    server: ${add}
    port: ${port}
    uuid: ${id}
    alterId: 0
    cipher: aes-128-gcm
    udp: true
    tls: true
    client-fingerprint: chrome
    servername: ${currentHost}
    network: ws
    ws-opts:
     path: ${path}
     headers:
       Host: ${currentHost}
     v2ray-http-upgrade: true
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"vmess",server:$server,server_port:$port,uuid:$uuid,security:"aes-128-gcm",alter_id:0,tls:{enabled:true,server_name:$sni,utls:{enabled:true,fingerprint:"chrome"}},packet_encoding:"packetaddr",transport:{type:"httpupgrade",path:$path,host:$host}}' --arg tag "${email}" --arg server "${add}" --argjson port "${port}" --arg uuid "${id}" --arg sni "${currentHost}" --arg path "${path}" --arg host "${currentHost}") || return 1
    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"

}

emitAnyTlsSubscribeOutput() {
    local email=$2 id=$3 add=$4 user=$6
    local host=${add:-${currentHost}}
    local encodedId yamlPassword defaultLink clashMetaBlock singBoxFilter
    encodedId=$(encodeUriUserInfoComponent "${id}") || return 1
    yamlPassword=$(serializeYamlString "${id}") || return 1
    defaultLink="anytls://${encodedId}@$(formatUriAuthorityHost "${host}"):${singBoxAnyTLSPort}?peer=${host}&insecure=0&sni=${host}#${email}"
    subscribeOutputTitle "通用链接：AnyTLS"
    showProtocolShareLink "${defaultLink}"

    subscribeOutputTitle "格式化明文：AnyTLS"
    echoContent green "协议类型:anytls，地址:${host}，端口:${singBoxAnyTLSPort}，用户ID:${id}，传输方式:tcp，账户名:${email}\n"

    clashMetaBlock=$(cat <<EOF
  - name: "${email}"
    type: anytls
    port: ${singBoxAnyTLSPort}
    server: ${host}
    password: ${yamlPassword}
    client-fingerprint: chrome
    udp: true
    sni: ${host}
    alpn:
      - h2
      - http/1.1
EOF
)
    singBoxFilter=$(singBoxSubscribeAppendFilter '{tag:$tag,type:"anytls",server:$server,server_port:$port,password:$password,tls:{enabled:true,server_name:$sni}}' --arg tag "${email}" --arg server "${host}" --argjson port "${singBoxAnyTLSPort}" --arg password "${id}" --arg sni "${host}") || return 1

    appendStandardTLSSubscribeOutputs "${user}" "${defaultLink}" "${clashMetaBlock}" "${singBoxFilter}"

}
