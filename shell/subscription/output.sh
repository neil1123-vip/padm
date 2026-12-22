#!/usr/bin/env bash

subscribeLocalOutputSafeCategoryDir() {
    local category=$1
    local targetDir
    targetDir="$(subscribeLocalBaseDir)/${category}"
    targetDir=$(padmResolveManagedAbsolutePath "${targetDir}") || return 1
    padmEnsureSafeDirectory "${targetDir}" || return 1
    printf '%s\n' "${targetDir}"
}

subscribeLocalOutputAppendLine() {
    local targetPath=$1
    local line=$2
    local tmpPath

    padmCreateTempFileForTarget tmpPath "${targetPath}" subscribe || return 1
    if [[ -f "${targetPath}" ]]; then
        cp -p "${targetPath}" "${tmpPath}" || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    fi
    printf '%s\n' "${line}" >>"${tmpPath}" || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    commitGeneratedFile "${tmpPath}" "${targetPath}" 600 || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
}

initSubscribeLocalConfig() {
    cleanDirectoryContent "$(subscribeLocalBaseDir)/default" || return 1
    cleanDirectoryContent "$(subscribeLocalBaseDir)/clashMeta" || return 1
    cleanDirectoryContent "$(subscribeLocalBaseDir)/sing-box" || return 1
}

appendDefaultSubscribeLine() {
    local user=$1
    local line=$2
    local defaultDir
    defaultDir=$(subscribeLocalOutputSafeCategoryDir default) || return 1
    subscribeLocalOutputAppendLine "${defaultDir}/${user}" "${line}"
}

appendClashMetaSubscribeBlock() {
    local user=$1
    local block=$2
    local clashDir
    clashDir=$(subscribeLocalOutputSafeCategoryDir clashMeta) || return 1
    subscribeLocalOutputAppendLine "${clashDir}/${user}" "${block}"
}

appendClashMetaSubscribeLines() {
    local user=$1
    local clashDir
    local tmpPath
    local targetPath

    clashDir=$(subscribeLocalOutputSafeCategoryDir clashMeta) || return 1
    targetPath="${clashDir}/${user}"
    padmCreateTempFileForTarget tmpPath "${targetPath}" subscribe || return 1
    if [[ -f "${targetPath}" ]]; then
        cp -p "${targetPath}" "${tmpPath}" || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    fi
    cat >>"${tmpPath}" || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    commitGeneratedFile "${tmpPath}" "${targetPath}" 600 || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
}

formatUriAuthorityHost() {
    if [[ "$1" == *:* ]]; then
        printf '[%s]' "$1"
    else
        printf '%s' "$1"
    fi
}

encodeUriUserInfoComponent() {
    jq -nr --arg value "$1" '$value | @uri'
}

serializeYamlString() {
    jq -n --arg value "$1" '$value'
}

serializeVmessShareJson() {
    local port=$1
    local email=$2
    local id=$3
    local host=$4
    local path=$5
    local network=$6
    local add=$7

    jq -cn \
        --argjson port "${port}" \
        --arg ps "${email}" \
        --arg id "${id}" \
        --arg host "${host}" \
        --arg path "${path}" \
        --arg network "${network}" \
        --arg add "${add}" \
        '{port:$port,ps:$ps,tls:"tls",id:$id,aid:0,v:2,host:$host,type:"none",path:$path,net:$network,add:$add,method:"aes-128-gcm",scy:"aes-128-gcm",peer:$host,sni:$host}'
}

serializeVlessRealityVisionLink() {
    local id=$1
    local entryHost=$2
    local port=$3
    local sni=$4
    local publicKey=$5
    local pqv=$6
    local email=$7
    local encryption=${8:-none}
    printf 'vless://%s@%s:%s?encryption=%s&security=reality%s&type=tcp&sni=%s&fp=chrome&pbk=%s&sid=6ba85179e30d4fc2&flow=xtls-rprx-vision#%s' "${id}" "$(formatUriAuthorityHost "${entryHost}")" "${port}" "${encryption}" "${pqv:+&pqv=${pqv}}" "${sni}" "${publicKey}" "${email}"
}

serializeVlessRealityGrpcLink() {
    local id=$1
    local entryHost=$2
    local port=$3
    local sni=$4
    local publicKey=$5
    local pqv=$6
    local email=$7
    printf 'vless://%s@%s:%s?encryption=none&security=reality%s&type=grpc&sni=%s&fp=chrome&pbk=%s&sid=6ba85179e30d4fc2&path=grpc&serviceName=grpc#%s' "${id}" "$(formatUriAuthorityHost "${entryHost}")" "${port}" "${pqv:+&pqv=${pqv}}" "${sni}" "${publicKey}" "${email}"
}

xrayRealityXHTTPSetting() {
    local key=$1
    local fallback=$2
    local xrayConfigDir configFile value
    xrayConfigDir="${configPath:-${PADM_XRAY_CONF_DIR:-/etc/padm/xray/conf}}"
    configFile="${PADM_VLESS_XHTTP_CONFIG_FILE:-${xrayConfigDir%/}/12_VLESS_XHTTP_inbounds.json}"
    if [[ ! -e "${configFile}" && ! -L "${configFile}" ]]; then
        printf '%s' "${fallback}"
        return 0
    fi
    [[ -f "${configFile}" && -r "${configFile}" ]] || return 1
    value=$(jq -sr --arg key "${key}" --arg fallback "${fallback}" '
        if length != 1 or (.[0] | type) != "object" then error("invalid configuration") else .[0] end |
        .inbounds[0].streamSettings.xhttpSettings as $settings |
        if $settings == null then
            $fallback
        elif ($settings | type) != "object" then
            error("invalid xhttpSettings")
        elif (($settings | has($key)) | not) then
            $fallback
        elif ($settings[$key] | type) != "string" then
            error("invalid xhttp setting")
        elif any($settings[$key] | explode[]; . < 32 or . == 127) then
            error("invalid xhttp setting")
        else
            $settings[$key]
        end
    ' "${configFile}" 2>/dev/null) || return 1
    printf '%s' "${value}"
}

xrayXHTTPExtra() {
    # 只发布受管的客户端字段，不能把入站密钥或任意嵌套对象带进订阅。
    jq -cer '
        def present: with_entries(select(.value != null));
        def text: if type == "string" and (test("[[:cntrl:]]") | not) then . else error("invalid XHTTP string") end;
        def interval:
            if type == "object" then "\(.from)-\(.to)" else . end |
            if (type == "number" or type == "string") and (tostring | test("^(-?[0-9]+|[0-9]+-[0-9]+)$")) then .
            else error("invalid XHTTP range") end;
        def download($padding):
            if .network != "xhttp" or (.port | type != "number" or . < 1 or . > 65535 or . != floor)
            then error("invalid XHTTP download endpoint") else . end |
            {address:(.address | text),port,network,security,
             xhttpSettings:(.xhttpSettings |
                ({host,path,mode} | present | map_values(text)) +
                ({xPaddingBytes:(.xPaddingBytes // $padding)} | present | map_values(interval)))} +
            if .security == "tls" then
                {tlsSettings:(.tlsSettings |
                    if .alpn != ["h2"] and .alpn != ["h3"] then error("invalid XHTTP ALPN") else
                        ({serverName:(.serverName | text),fingerprint} | present | map_values(text)) + {alpn}
                    end)}
            elif .security == "reality" then
                {realitySettings:(.realitySettings |
                    {serverName:(.serverName | text),publicKey:(.publicKey | text),shortId,fingerprint,spiderX,mldsa65Verify} |
                    present | map_values(text))}
            else error("invalid XHTTP download security") end;
        .inbounds[0].streamSettings.xhttpSettings |
        # 旧混合配置在下次保存前，入站对填充和分包大小只认 extra 内的限制。
        if .extra != null then del(.xPaddingBytes,.scMaxEachPostBytes) else . end |
        '"$(xhttpFlatSettingsFilter)"' |
        if .mode == "stream-one" and .downloadSettings != null then error("stream-one conflicts with downloadSettings") else . end |
        ({xPaddingBytes,scMaxEachPostBytes,scMinPostsIntervalMs,scMaxBufferedPosts,scStreamUpServerSecs} | present | map_values(interval)) +
        ({noGRPCHeader,noSSEHeader} | present | map_values(if type == "boolean" then . else error("invalid XHTTP flag") end)) +
        (if .xmux == null then {} else
            {xmux:(.xmux | ({maxConcurrency,maxConnections,cMaxReuseTimes,hMaxRequestTimes,hMaxReusableSecs} |
                present | map_values(interval)) + ({hKeepAlivePeriod} | present |
                map_values(if type == "number" and . == floor then . else error("invalid XHTTP keepalive") end)))}
        end) +
        (if .downloadSettings == null then {} else .xPaddingBytes as $padding |
            {downloadSettings:(.downloadSettings | download($padding))} end) |
        if length == 0 then "" else . end
    ' "$1"
}

serializeVlessRealityXHTTPLink() {
    local id=$1
    local add=$2
    local port=$3
    local sni=$4
    local path=$5
    local publicKey=$6
    local email=$7
    local encryption=${8:-none}
    local host=${9-${sni}}
    local mode=${10:-}
    local pqv=${11:-}
    local modeParam='' extraParam=''
    [[ -n "${mode}" ]] && modeParam="&mode=${mode}"
    if [[ -n "${12:-}" ]]; then
        extraParam=$(encodeUriUserInfoComponent "${12}") || return 1
    fi
    printf 'vless://%s@%s:%s?encryption=%s&security=reality%s&type=xhttp&sni=%s&host=%s&fp=chrome&path=%s%s&pbk=%s&sid=6ba85179e30d4fc2&support-x25519mlkem768=true%s#%s' "${id}" "$(formatUriAuthorityHost "${add}")" "${port}" "${encryption}" "${pqv:+&pqv=${pqv}}" "${sni}" "${host}" "${path}" "${modeParam}" "${publicKey}" "${extraParam:+&extra=${extraParam}}" "${email}"
}

appendSingBoxSubscribeLocalConfig() {
    local user=$1
    local jqFilter=$2
    local singBoxDir
    local targetPath
    local tmpPath

    singBoxDir=$(subscribeLocalOutputSafeCategoryDir sing-box) || return 1
    targetPath="${singBoxDir}/${user}"
    if [[ ! -f "${targetPath}" ]]; then
        padmCreateTempFileForTarget tmpPath "${targetPath}" subscribe-init || return 1
        printf '[]\n' >"${tmpPath}" || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
        commitGeneratedJsonFile "${tmpPath}" "${targetPath}" || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    fi
    padmCreateTempFileForTarget tmpPath "${targetPath}" subscribe || return 1
    if ! jq -r "${jqFilter}" "${targetPath}" | jq . >"${tmpPath}"; then
        padmRemoveCleanupPath "${tmpPath}"
        return 1
    fi
    commitGeneratedJsonFile "${tmpPath}" "${targetPath}" || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
}

appendStandardTLSSubscribeOutputs() {
    local user=$1
    local defaultLink=$2
    local clashMetaBlock=$3
    local singBoxFilter=$4

    appendDefaultSubscribeLine "${user}" "${defaultLink}" || return 1
    appendClashMetaSubscribeBlock "${user}" "${clashMetaBlock}" || return 1
    appendSingBoxSubscribeLocalConfig "${user}" "${singBoxFilter}" || return 1
}

subscribeOutputSafeLabel() {
    local value=$1
    [[ -n "${value}" && "${value}" =~ ^[A-Za-z0-9._~@+/:=-]+$ ]]
}

subscribeOutputSafeFileName() {
    validAccountNameValue "$1"
}

subscribeOutputSafeRouteValue() {
    local value=$1
    [[ -n "${value}" && "${value}" =~ ^/?[A-Za-z0-9._~/-]+$ ]] || return 1
    [[ "${value}" != *'//'*
        && "${value}" != "."
        && "${value}" != ".."
        && "${value}" != ./*
        && "${value}" != ../*
        && "${value}" != */./*
        && "${value}" != *'/../'*
        && "${value}" != '/../'*
        && "${value}" != *'/..'
        && "${value}" != */.
        && "${value}" != *'/%'* ]]
}

subscribeOutputSafeHostValue() {
    local value=$1
    if declare -F padmIsValidConnectAddress >/dev/null 2>&1; then
        padmIsValidConnectAddress "${value}"
    else
        [[ "${value}" =~ ^[A-Za-z0-9.-]+$ || "${value}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]
    fi
}

subscribeOutputPortIsValid() {
    local type=$1
    local port=$2
    local start end
    if [[ "${type}" == "hysteria" || "${type}" == "tuic" ]] &&
        [[ "${port}" =~ ^([0-9]{1,5})-([0-9]{1,5})$ ]]; then
        start=${BASH_REMATCH[1]}
        end=${BASH_REMATCH[2]}
        validPortNumber "${start}" && validPortNumber "${end}" && ((10#${start} <= 10#${end}))
        return
    fi
    validPortNumber "${port}"
}

subscribeOutputTitle() {
    local title=$1
    echoContent title "\n┌─ ${title} ─────────────────────────────────────────"
    menuClose
}

subscribeOutputReadShortenerConfig() {
    [[ -z "${PADM_QR_SHORTENER_URL:-}" && -z "${PADM_QR_SHORTENER_API_KEY:-}" ]] || return 0
    local configFile="${PADM_INSTALL_DIR:-/etc/padm}/qr-shortener.json"
    local fileOwner fileMode configData
    [[ -e "${configFile}" || -L "${configFile}" ]] || return 0
    [[ -f "${configFile}" && ! -L "${configFile}" && -r "${configFile}" ]] || return 1
    fileOwner=$(stat -c '%u' "${configFile}") || return 1
    fileMode=$(stat -c '%a' "${configFile}") || return 1
    [[ "${fileOwner}" == 0 || "${fileOwner}" == "${EUID}" ]] || return 1
    [[ "${fileMode}" =~ ^[0-7]{3,4}$ ]] && (( (8#${fileMode} & 077) == 0 )) || return 1
    # 只解析数据，不执行配置文件中的 shell 内容。
    configData=$(jq -er '
        if type == "object" and (.url | type == "string") and (.api_key | type == "string")
        then [.url, .api_key] | @tsv else error("invalid shortener config") end
    ' "${configFile}" 2>/dev/null) || return 1
    [[ -n "${configData}" && "${configData}" != *$'\n'* ]] || return 1
    IFS=$'\t' read -r PADM_QR_SHORTENER_URL PADM_QR_SHORTENER_API_KEY <<<"${configData}"
    [[ -n "${PADM_QR_SHORTENER_URL}" && -n "${PADM_QR_SHORTENER_API_KEY}" ]]
}

showShareLinkQRCode() {
    local qr columns width shareLink=$1 shortLink=
    local PADM_QR_SHORTENER_URL=${PADM_QR_SHORTENER_URL:-}
    local PADM_QR_SHORTENER_API_KEY=${PADM_QR_SHORTENER_API_KEY:-}
    if ! command -v qrencode >/dev/null 2>&1; then
        warnCard "二维码不可用" "未安装 qrencode；完整链接仍可复制导入"
        return 0
    fi
    if [[ "${shareLink}" != http://* && "${shareLink}" != https://* ]]; then
        if ! subscribeOutputReadShortenerConfig; then
            warnCard "短链接配置不可用" "请重新运行 Worker 部署脚本；使用完整链接生成二维码"
        elif [[ -z "${PADM_QR_SHORTENER_URL}" && -z "${PADM_QR_SHORTENER_API_KEY}" ]]; then
            :
        elif shortLink=$(subscribeOutputCreateShortLink "$1" 2>/dev/null); then
            shareLink=${shortLink}
            menuLine "二维码地址：${shareLink}"
        else
            warnCard "短链接生成失败" "使用完整链接生成二维码；请检查 Worker 地址和 API Key"
        fi
    fi
    # 半块字符将两行码点合为一行，并显式设置黑白背景。
    if ! qr=$(printf '%s' "${shareLink}" | qrencode -m 2 -t ANSIUTF8); then
        warnCard "二维码生成失败" "完整链接仍可复制导入"
        return 0
    fi
    columns=$(tput cols 2>/dev/null || true)
    [[ "${columns}" =~ ^[1-9][0-9]{0,3}$ ]] || columns=${COLUMNS:-80}
    [[ "${columns}" =~ ^[1-9][0-9]{0,3}$ ]] || columns=80
    ((columns <= 80)) || columns=80
    # shortcut: 半块按单列统计；双宽终端需先调整字符宽度设置。
    width=$(printf '%s\n' "${qr}" | LC_ALL=C awk '
        { gsub(/\033\[[0-9;]*m/, ""); gsub(/▀|▄|█/, "x"); if (length > width) width = length }
        END { print width + 0 }')
    if ((width > columns)); then
        warnCard "二维码超过显示宽度" "该链接需要 ${width} 列，当前最多显示 ${columns} 列；请复制完整链接导入"
        return 0
    fi
    printf '%s\n' "${qr}"
    return 0
}

subscribeOutputCreateShortLink() {
    local link=$1
    local baseUrl=${PADM_QR_SHORTENER_URL:-}
    local apiKey=${PADM_QR_SHORTENER_API_KEY:-}
    local shortId shortUrl headerFile httpCode
    baseUrl=${baseUrl%/}
    [[ "${baseUrl}" =~ ^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?$ ]] || return 1
    [[ "${apiKey}" =~ ^[A-Za-z0-9_-]{32,128}$ ]] || return 1
    shortId=$(initRandomSalt) || return 1
    [[ "${shortId}" =~ ^[0-9a-f]{32}$ ]] || return 1
    shortUrl="${baseUrl}/s/${shortId}"
    padmCreateTmpRootPath headerFile padm-qr-shortener-auth.XXXXXX || return 1
    chmod 600 "${headerFile}" || {
        padmRemoveCleanupPath "${headerFile}"
        return 1
    }
    printf 'Authorization: Bearer %s\n' "${apiKey}" >"${headerFile}" || {
        padmRemoveCleanupPath "${headerFile}"
        return 1
    }
    if ! httpCode=$(printf '%s' "${link}" | curl -q --fail --silent --show-error \
        --proto '=https' --connect-timeout 5 --max-time 15 \
        --request PUT \
        -H "@${headerFile}" \
        -H 'Content-Type: text/plain; charset=utf-8' \
        --data-binary @- --output /dev/null --write-out '%{http_code}' "${shortUrl}" 2>/dev/null); then
        padmRemoveCleanupPath "${headerFile}"
        return 1
    fi
    padmRemoveCleanupPath "${headerFile}"
    [[ "${httpCode}" == 201 ]] || return 1
    printf '%s\n' "${shortUrl}"
}

showProtocolShareLink() {
    [[ "${protocolLinkOutputQuiet:-false}" != true ]] || return 0
    echoContent green "    $1\n"
    showShareLinkQRCode "$1"
}

realityEntryHost() {
    if [[ -n "${realityEntryHost:-}" ]]; then
        printf '%s' "${realityEntryHost}"
    elif [[ -n "${currentHost:-}" ]]; then
        printf '%s' "${currentHost}"
    elif [[ -n "${domain:-}" ]]; then
        printf '%s' "${domain}"
    else
        getPublicIP
    fi
}

# 通用
defaultBase64Code() {
    local type=$1
    local port=$2
    local email=${7:-$3}
    local id=$4
    local add=${5:-}
    local path=${6:-}
    local user=
    local defaultDir clashDir singBoxDir
    user=$(stripClientNameSuffix "$3")
    if ! subscribeOutputPortIsValid "${type}" "${port}"; then
        errorCard "订阅输出生成失败" "协议 ${type} 的端口格式不合法"
        return 1
    fi
    [[ "${port}" == *-* ]] || port=$((10#${port}))
    subscribeOutputSafeLabel "${email}" || return 1
    subscribeOutputSafeFileName "${user}" || return 1
    [[ -z "${path}" ]] || subscribeOutputSafeRouteValue "${path}" || return 1
    [[ -z "${currentPath:-}" ]] || subscribeOutputSafeRouteValue "${currentPath}" || return 1
    [[ -z "${add}" ]] || subscribeOutputSafeHostValue "${add}" || return 1
    [[ -z "${currentHost:-}" ]] || subscribeOutputSafeHostValue "${currentHost}" || return 1
    defaultDir=$(subscribeLocalOutputSafeCategoryDir default) || return 1
    clashDir=$(subscribeLocalOutputSafeCategoryDir clashMeta) || return 1
    singBoxDir=$(subscribeLocalOutputSafeCategoryDir sing-box) || return 1

    case "${type}" in
    vlesstcp)
        emitVlessTcpSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    vmessws)
        emitVmessWsSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    vlessws)
        emitVlessWsSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    vlessXHTTP)
        emitVlessXHTTPSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    vlessXHTTPTls)
        emitVlessXHTTPTlsSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    vlessgrpc)
        emitVlessGrpcSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    trojan)
        emitTrojanSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    trojangrpc)
        emitTrojanGrpcSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    hysteria)
        emitHysteriaSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    vlessReality)
        emitVlessRealitySubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    vlessRealityGRPC)
        emitVlessRealityGrpcSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    tuic)
        emitTuicSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    shadowsocks)
        emitShadowsocksSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    naive)
        emitNaiveSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    vmessHTTPUpgrade)
        emitVmessHTTPUpgradeSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    anytls)
        emitAnyTlsSubscribeOutput "${port}" "${email}" "${id}" "${add}" "${path}" "${user}"
        ;;
    *)
        errorCard "订阅输出生成失败" "不支持的协议输出类型：${type}"
        return 1
        ;;
    esac
}
