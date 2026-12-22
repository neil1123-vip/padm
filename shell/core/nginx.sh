#!/usr/bin/env bash

nginxConfigFilePath() {
    local fileName=$1
    local configDir="${nginxConfigPath:-}"
    local targetPath
    [[ -n "${configDir}" && -n "${fileName}" && "${fileName}" != */* ]] || return 1
    targetPath="${configDir%/}/${fileName}"
    padmIsSafeAbsolutePath "${targetPath}" || return 1
    printf '%s\n' "${targetPath}"
}

# 清理本脚本管理的 Nginx 配置
cleanAgentNginxConf() {
    local status=0
    local file targetPath streamConf streamState
    for file in alone.conf sing_box_VMess_HTTPUpgrade.conf subscribe.conf checkPortOpen.conf; do
        if ! targetPath=$(nginxConfigFilePath "${file}"); then
            padmShowUnsafePathError "清理 Nginx 配置"
            return 1
        fi
        removeManagedFileIfPresent "${targetPath}" || status=1
    done
    streamConf=$(realityStreamSplitConfFile)
    streamState=$(realityStreamSplitStateFile)
    if ! padmIsSafeAbsolutePath "${streamConf}" || ! padmIsSafeAbsolutePath "${streamState}"; then
        padmShowUnsafePathError "清理 Nginx 配置"
        return 1
    fi
    removeManagedFilesIfPresent "${streamConf}" "${streamState}" || status=1
    removeRealityStreamNginxInclude || status=1
    return "${status}"
}


# Reality 443 共存分流配置
realityStreamSplitStateFile() {
    echo "${PADM_REALITY_STREAM_STATE_FILE:-/etc/padm/reality_stream_split.json}"
}

realityStreamSplitConfFile() {
    echo "${PADM_REALITY_STREAM_CONF_FILE:-/etc/nginx/stream.d/padm-reality.conf}"
}

realityStreamSplitNginxConf() {
    if [[ -n "${PADM_REALITY_STREAM_NGINX_CONF:-}" ]]; then
        echo "${PADM_REALITY_STREAM_NGINX_CONF}"
    elif [[ -f "/etc/nginx/nginx.conf" ]]; then
        echo "/etc/nginx/nginx.conf"
    fi
}

nginxTmpTemplate() {
    local template=$1
    padmTmpFilePath "${template}"
}

realityStreamEnableBackupTemplate() {
    nginxTmpTemplate 'padm-reality-stream.XXXXXX'
}

realityStreamDisableBackupTemplate() {
    nginxTmpTemplate 'padm-reality-stream-disable.XXXXXX'
}

aloneNginxTestLog() {
    nginxTmpTemplate 'padm-alone-nginx-test.log'
}

realityStreamXrayBinary() {
    echo "${PADM_REALITY_STREAM_XRAY_BINARY:-/etc/padm/xray/xray}"
}

realityStreamXrayConfDir() {
    echo "${PADM_REALITY_STREAM_XRAY_CONF_DIR:-/etc/padm/xray/conf}"
}

realityStreamVisionConfigFile() {
    echo "${PADM_REALITY_STREAM_VISION_CONFIG_FILE:-${PADM_VLESS_REALITY_CONFIG_FILE:-${configPath}07_VLESS_vision_reality_inbounds.json}}"
}

realityStreamXHTTPConfigFile() {
    echo "${PADM_REALITY_STREAM_XHTTP_CONFIG_FILE:-${PADM_VLESS_XHTTP_CONFIG_FILE:-${configPath}12_VLESS_XHTTP_inbounds.json}}"
}

realityStreamNginxSupportsStream() {
    nginx -V 2>&1 | grep -q -- "--with-stream" && return 0
    nginx -T 2>/dev/null | grep -q "ngx_stream_module" && return 0
    [[ -f /usr/lib/nginx/modules/ngx_stream_module.so || -f /usr/share/nginx/modules/ngx_stream_module.so ]]
}

realityStreamPortListener() {
    local port=$1
    if command -v lsof >/dev/null 2>&1; then
        lsof -nP -iTCP:"${port}" -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {print $1" "$2" "$9}' | head -n 3
        return 0
    fi
    if command -v ss >/dev/null 2>&1; then
        ss -ltnp 2>/dev/null | awk -v port=":${port}" '$4 ~ port"$" {print $0}' | head -n 3
    fi
}

realityStreamWarnPublic443Status() {
    local listener
    listener=$(realityStreamPortListener 443)
    if [[ -z "${listener}" ]]; then
        statusCard "Reality 443 监听建议" "未检测到本机 443 监听" "如果只是使用 Reality，直接让 Reality 使用 443 更简单"
    else
        statusCard "Reality 443 共存提示" "检测到本机 443 已被占用" "配置分流会由 Nginx stream 接管公网 443"
        echoContent yellow "${listener}"
    fi
}

realityStreamDomainRecords() {
    local domain=$1
    local records= aaaaRecords=
    if command -v dig >/dev/null 2>&1; then
        records=$(dig @1.1.1.1 +time=2 +short A "${domain}" 2>/dev/null | grep -E '^[0-9.]+$')
        if [[ -z "${records}" ]]; then
            records=$(dig @8.8.8.8 +time=2 +short A "${domain}" 2>/dev/null | grep -E '^[0-9.]+$')
        fi
        aaaaRecords=$(dig @1.1.1.1 +time=2 +short AAAA "${domain}" 2>/dev/null | grep ':')
    elif command -v getent >/dev/null 2>&1; then
        records=$(getent ahosts "${domain}" | awk '{print $1}' | awk '!seen[$0]++')
    fi
    printf '%s\n%s\n' "${records}" "${aaaaRecords}"
}

realityStreamWarnWebsiteDomainResolve() {
    local domains=$1
    local publicIPv4 publicIPv6 domain records
    publicIPv4=$(getPublicIP 4)
    publicIPv6=$(getPublicIP 6)
    while read -r domain; do
        [[ -n "${domain}" ]] || continue
        records=$(realityStreamDomainRecords "${domain}" | awk 'NF' | awk '!seen[$0]++')
        if [[ -z "${records}" ]]; then
            statusCard "真实网站域名解析" "未解析到 ${domain} 的 A/AAAA 记录" "请确认 DNS 已生效"
            continue
        fi
        if { [[ -n "${publicIPv4}" ]] && echo "${records}" | grep -Fxq "${publicIPv4}"; } || { [[ -n "${publicIPv6}" ]] && echo "${records}" | grep -Fxq "${publicIPv6}"; }; then
            successCard "真实网站域名 ${domain} 解析到本机"
        else
            statusCard "真实网站域名解析" "真实网站域名 ${domain} 当前未解析到本机" "访问该域名可能不会进入本机 443" "本机 IP: ${publicIPv4:-未获取}${publicIPv6:+ / ${publicIPv6}}" "DNS 记录: $(echo "${records}" | tr '\n' ' ')"
        fi
    done <<<"${domains}"
}

realityStreamLocalPortListening() {
    local port=$1
    if command -v ss >/dev/null 2>&1; then
        ss -ltn 2>/dev/null | awk -v port=":${port}" '$4 ~ port"$" {print $4}' | grep -Eq "^(127\.0\.0\.1|0\.0\.0\.0|\*|\[::\]):${port}$" && return 0
    fi
    if command -v lsof >/dev/null 2>&1; then
        lsof -nP -iTCP:"${port}" -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {print $9}' | grep -Eq "^(127\.0\.0\.1|0\.0\.0\.0|\*|\[::\]):${port}$" && return 0
    fi
    return 1
}

realityStreamWarnWebsiteBackend() {
    local port=$1
    if realityStreamLocalPortListening "${port}"; then
        successCard "检测到网站后端端口 127.0.0.1:${port} 已监听"
    else
        statusCard "网站后端端口提示" "未检测到网站后端 127.0.0.1:${port} 监听" "继续配置后，真实网站域名会被转发到该端口" "请先准备网站后端或改用正确端口"
    fi
}

realityStreamRollback() {
    local tmpDir=$1
    local status=0
    [[ -n "${tmpDir}" && -d "${tmpDir}" ]] || return 1
    padmRestoreManagedFileBackupManifest "${tmpDir}" || status=1
    corePortRollbackFiles "${tmpDir}/ports" || status=1
    return "${status}"
}

removeRealityStreamBackup() {
    local tmpDir=$1
    [[ -n "${tmpDir}" && -d "${tmpDir}" ]] && padmRemoveCleanupPath "${tmpDir}"
}

backupRealityStreamState() {
    local backupDir=$1
    padmWriteManagedFileBackupManifest "${backupDir}" \
        vision.json "$(realityStreamVisionConfigFile)" \
        xhttp.json "$(realityStreamXHTTPConfigFile)" \
        stream.conf "$(realityStreamSplitConfFile)" \
        state.json "$(realityStreamSplitStateFile)" \
        nginx.conf "$(realityStreamSplitNginxConf)" || return 1
    corePortBackupFiles "${backupDir}/ports"
}

realityStreamRollbackAndFail() {
    local backupDir=$1
    local reason=$2
    local rollbackMessage
    if padmRunRollback realityStreamRollback "${backupDir}"; then
        realityStreamClearRollback "${backupDir}"
        removeRealityStreamBackup "${backupDir}"
        errorCard "${reason}，已自动恢复本次修改"
    else
        realityStreamClearRollback "${backupDir}"
        padmForgetCleanupPath "${backupDir}"
        coreSetRollbackFailureMessage rollbackMessage "${reason}" "${backupDir}"
        errorCard "${rollbackMessage}"
    fi
    return 1
}

realityStreamRollbackOnExit() {
    [[ "${PADM_REALITY_STREAM_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_REALITY_STREAM_ROLLBACK[active]=false

    local backupDir=${PADM_REALITY_STREAM_ROLLBACK[backup]:-}
    local status=0 rollbackMessage
    [[ -n "${backupDir}" ]] || return 0
    realityStreamRollback "${backupDir}" || status=1
    if [[ "${status}" == 0 && "${PADM_REALITY_STREAM_ROLLBACK[servicesAttempted]:-false}" == true ]]; then
        if ! realityStreamPrepareCoreReload || ! reloadCore; then
            status=1
        fi
        serviceQueueRefresh nginx
        serviceQueueApply || status=1
    fi
    if [[ "${status}" == 0 ]]; then
        removeRealityStreamBackup "${backupDir}"
    else
        padmForgetCleanupPath "${backupDir}"
        coreSetRollbackFailureMessage rollbackMessage "Reality 443 共存分流中断后回滚失败" "${backupDir}"
        errorCard "${rollbackMessage}"
    fi
    return "${status}"
}

realityStreamClearRollback() {
    local backupDir=$1
    if [[ "${PADM_REALITY_STREAM_ROLLBACK[active]:-false}" == true &&
        "${PADM_REALITY_STREAM_ROLLBACK[backup]:-}" == "${backupDir}" ]]; then
        PADM_REALITY_STREAM_ROLLBACK[active]=false
        unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
    fi
}

realityStreamPrepareCoreReload() {
    # 关闭分流时先释放旧 stream 监听，再让核心恢复公网端口。
    if ! realityStreamSplitEnabled && nginxRunning; then
        runServiceAction nginx restart || return 1
    fi
}

realityStreamApplyServicesOrRollback() {
    local backupDir=$1
    local reason=$2
    local rollbackMessage
    local restoreServiceStatus=0
    PADM_REALITY_STREAM_ROLLBACK[servicesAttempted]=true
    if realityStreamPrepareCoreReload && reloadCore; then
        serviceQueueRefresh nginx
        if serviceQueueApply; then
            realityStreamClearRollback "${backupDir}"
            removeRealityStreamBackup "${backupDir}"
            return 0
        fi
    fi
    if ! padmRunRollback realityStreamRollback "${backupDir}"; then
        realityStreamClearRollback "${backupDir}"
        padmForgetCleanupPath "${backupDir}"
        coreSetRollbackFailureMessage rollbackMessage "${reason}" "${backupDir}"
        errorCard "${rollbackMessage}"
        return 1
    fi
    if ! realityStreamPrepareCoreReload || ! reloadCore; then
        restoreServiceStatus=1
    fi
    serviceQueueRefresh nginx
    serviceQueueApply || restoreServiceStatus=1
    realityStreamClearRollback "${backupDir}"
    removeRealityStreamBackup "${backupDir}"
    if [[ "${restoreServiceStatus}" -eq 0 ]]; then
        coreSetRollbackResultMessage rollbackMessage "${reason}" "已回滚本次修改"
    else
        coreSetRollbackResultMessage rollbackMessage "${reason}" "已回滚本次修改；恢复旧配置后服务应用仍失败，请检查核心和 Nginx 服务日志"
    fi
    errorCard "${rollbackMessage}"
    return 1
}

ensureRealityStreamNginxInclude() {
    local nginxMainConf streamConf streamDir includePattern tmpFile
    nginxMainConf=$(realityStreamSplitNginxConf)
    [[ -n "${nginxMainConf}" && -f "${nginxMainConf}" ]] || return 1
    streamConf=$(realityStreamSplitConfFile)
    streamDir=$(dirname -- "${streamConf}")
    includePattern="${streamDir%/}/*.conf"
    mkdir -p "${streamDir}" || return 1

    padmCreateTempFileForTarget tmpFile "${nginxMainConf}" nginx || return 1
    if ! awk '
        /# padm stream include start/ {skip=1; next}
        /# padm stream include end/ {skip=0; next}
        skip != 1 {print}
    ' "${nginxMainConf}" >"${tmpFile}"; then
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi
    if ! cat <<EOF >>"${tmpFile}"

# padm stream include start
include ${includePattern};
# padm stream include end
EOF
    then
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi
    commitGeneratedFile "${tmpFile}" "${nginxMainConf}" 644 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

removeRealityStreamNginxInclude() {
    local nginxMainConf tmpFile
    nginxMainConf=$(realityStreamSplitNginxConf)
    [[ -n "${nginxMainConf}" && -f "${nginxMainConf}" ]] || return 0
    padmCreateTempFileForTarget tmpFile "${nginxMainConf}" nginx || return 1
    if ! awk '
        /# padm stream include start/ {skip=1; next}
        /# padm stream include end/ {skip=0; next}
        skip != 1 {print}
    ' "${nginxMainConf}" >"${tmpFile}"; then
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi
    commitGeneratedFile "${tmpFile}" "${nginxMainConf}" 644 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

normalizeRealityStreamDomains() {
    echo "$1" | tr ',，' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | grep -E '^[A-Za-z0-9.-]+$' | awk '!seen[$0]++'
}

realityStreamSplitEnabled() {
    local stateFile
    stateFile=$(realityStreamSplitStateFile)
    [[ -f "${stateFile}" ]] && jq -e '.enabled == true' "${stateFile}" >/dev/null 2>&1
}

# 读取或修改入口前拒绝不完整状态，不能把读取失败当成关闭。
realityStreamValidateState() {
    local stateFile confFile hasConf=false
    stateFile=$(realityStreamSplitStateFile) || return 1
    confFile=$(realityStreamSplitConfFile) || return 1
    [[ ! -e "${confFile}" && ! -L "${confFile}" ]] || hasConf=true
    if [[ ! -e "${stateFile}" && ! -L "${stateFile}" && "${hasConf}" == false ]]; then
        return 0
    fi
    if ! jq -se --argjson hasConf "${hasConf}" '
        def port: type == "number" and . >= 1 and . <= 65535 and floor == .;
        length == 1 and (.[0] |
            type == "object" and (.enabled | type == "boolean") and
            ((.enabled == false and $hasConf == false) or (.enabled == true and (
                (.default_protocol == "vision" or .default_protocol == "xhttp") and
                (.protocols | type == "object") and
                (.protocols[.default_protocol].internal_port | port) and
                (.protocols | keys - ["vision", "xhttp"] | length == 0) and
                all(.protocols[]; (.internal_port | port) and (.public_port | port) and
                    ((.restore_port // .public_port) | port))
            )))
        )
    ' "${stateFile}" >/dev/null 2>&1; then
        errorCard "Reality 443 共存状态损坏" "请先检查 ${stateFile}"
        return 1
    fi
}

realityStreamPublicPortForProtocol() {
    local protocol=$1
    local stateFile defaultProtocol
    realityStreamValidateState || return 1
    realityStreamSplitEnabled || return 0
    stateFile=$(realityStreamSplitStateFile)
    defaultProtocol=$(jq -r '.default_protocol // empty' "${stateFile}" 2>/dev/null)
    [[ "${defaultProtocol}" == "${protocol}" ]] || return 0
    jq -r --arg protocol "${protocol}" '.protocols[$protocol].public_port // empty' "${stateFile}" 2>/dev/null
}

realityStreamStoredPublicPortForProtocol() {
    local protocol=$1
    local stateFile
    stateFile=$(realityStreamSplitStateFile)
    [[ -f "${stateFile}" ]] || return 0
    jq -r --arg protocol "${protocol}" '.protocols[$protocol].restore_port // .protocols[$protocol].public_port // empty' "${stateFile}" 2>/dev/null
}

realityStreamInternalPortForProtocol() {
    local protocol=$1
    local stateFile
    stateFile=$(realityStreamSplitStateFile)
    [[ -f "${stateFile}" ]] || return 0
    jq -r --arg protocol "${protocol}" '.protocols[$protocol].internal_port // empty' "${stateFile}" 2>/dev/null
}

realityStreamPatchXrayConfig() {
    local internalPort=$2
    local configFile=$3
    local tmpFile previousPort
    [[ -f "${configFile}" ]] || return 1
    previousPort=$(jq -er '.inbounds[0].port' "${configFile}") || return 1
    validPortNumber "${previousPort}" || return 1
    padmCreateTempFileForTarget tmpFile "${configFile}" reality || return 1

    local filter='.inbounds[0].listen = "127.0.0.1" | .inbounds[0].port = ($port | tonumber)'
    if ! jq --arg port "${internalPort}" "${filter}" "${configFile}" >"${tmpFile}"; then
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi
    commitGeneratedJsonFile "${tmpFile}" "${configFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    corePortRetargetFiles "${previousPort}" "${internalPort}"
}

realityStreamRestoreXrayConfig() {
    local protocol=$1
    local publicPort=$2
    local configFile=$3
    local tmpFile previousPort
    [[ -f "${configFile}" ]] || return 0
    previousPort=$(jq -er '.inbounds[0].port' "${configFile}") || return 1
    validPortNumber "${previousPort}" || return 1
    padmCreateTempFileForTarget tmpFile "${configFile}" reality || return 1

    local filter
    if [[ "${protocol}" == "vision" ]]; then
        filter='del(.inbounds[0].listen) | .inbounds[0].port = ($port | tonumber)'
    else
        filter='.inbounds[0].listen = "0.0.0.0" | .inbounds[0].port = ($port | tonumber)'
    fi
    if ! jq --arg port "${publicPort}" "${filter}" "${configFile}" >"${tmpFile}"; then
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi
    commitGeneratedJsonFile "${tmpFile}" "${configFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    corePortRetargetFiles "${previousPort}" "${publicPort}"
}

realityStreamRefreshSubscribeIfInstalled() {
    readNginxSubscribe || return 1
    if [[ -n "${subscribePort}" ]]; then
        subscribe false true
    fi
}

renderRealityStreamSplitNginxConf() {
    local domains=$1
    local websitePort=$2
    local realityPort=$3
    local confFile tmpFile
    confFile=$(realityStreamSplitConfFile)
    padmCreateTempFileForTarget tmpFile "${confFile}" nginx || return 1

    {
        echo "stream {"
        echo "    map \$ssl_preread_server_name \$padm_reality_backend {"
        while read -r domain; do
            [[ -n "${domain}" ]] || continue
            echo "        ${domain} padm_website;"
        done <<<"${domains}"
        echo "        default padm_reality;"
        echo "    }"
        echo
        echo "    upstream padm_website {"
        echo "        server 127.0.0.1:${websitePort};"
        echo "    }"
        echo
        echo "    upstream padm_reality {"
        echo "        server 127.0.0.1:${realityPort};"
        echo "    }"
        echo
        echo "    server {"
        echo "        listen 443 reuseport;"
        echo "        listen [::]:443 reuseport;"
        echo "        ssl_preread on;"
        echo "        proxy_pass \$padm_reality_backend;"
        echo "    }"
        echo "}"
    } >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    commitGeneratedFile "${tmpFile}" "${confFile}" 644 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

showRealityStreamSplitStatus() {
    local stateFile confFile nginxMainConf defaultProtocol internalPort publicPort configFile listenValue portValue values line
    stateFile=$(realityStreamSplitStateFile)
    confFile=$(realityStreamSplitConfFile)
    nginxMainConf=$(realityStreamSplitNginxConf)
    realityStreamValidateState || return 1
    echoContent title "\n┌─ Reality 443 共存分流状态 ─────────────────────────"
    if ! realityStreamSplitEnabled; then
        menuLine "$(uiStyle warn "当前未启用 Reality 443 共存分流")"
        [[ -f "${stateFile}" ]] && menuLine "$(uiStyle warn "检测到状态文件残留:") $(uiStyle value "${stateFile}")"
        [[ -f "${confFile}" ]] && menuLine "$(uiStyle warn "检测到 Nginx stream 配置残留:") $(uiStyle value "${confFile}")"
        return 0
    fi
    values=$(jq -r '
        "公网入口端口: " + ((.public_port // 443) | tostring),
        "网站后端端口: " + ((.website_backend_port // "") | tostring),
        "网站域名: " + (.website_domains |
            if . == null then "" elif type == "array" then join(", ") else error("invalid website domains") end),
        "默认 Reality 后端: " + (.default_protocol // "vision"),
        "Reality Vision 后端端口: " + ((.protocols.vision.internal_port // "未启用") | tostring),
        "Reality XHTTP 后端端口: " + ((.protocols.xhttp.internal_port // "未启用") | tostring)
    ' "${stateFile}" 2>/dev/null) || { errorCard "读取 Reality 443 共存状态失败"; return 1; }
    menuLine "$(uiStyle ok "当前已启用 Reality 443 共存分流")"
    while IFS= read -r line; do
        menuLine "$(uiStyle value "${line}")"
    done <<<"${values}"

    [[ -f "${confFile}" ]] && menuLine "$(uiStyle ok "Nginx stream配置存在:") $(uiStyle value "${confFile}")" || menuLine "$(uiStyle danger "Nginx stream配置缺失:") $(uiStyle value "${confFile}")"
    if [[ -n "${nginxMainConf}" ]] && grep -q "padm stream include start" "${nginxMainConf}"; then
        menuLine "$(uiStyle ok "Nginx主配置已包含 padm stream include")"
    else
        menuLine "$(uiStyle danger "Nginx主配置缺少 padm stream include")"
    fi

    values=$(jq -r '.default_protocol as $protocol |
        [$protocol, .protocols[$protocol].internal_port, .protocols[$protocol].public_port] | @tsv
    ' "${stateFile}" 2>/dev/null) || return 1
    IFS=$'\t' read -r defaultProtocol internalPort publicPort <<<"${values}"
    if [[ "${defaultProtocol}" == "xhttp" ]]; then
        configFile=$(realityStreamXHTTPConfigFile)
    else
        configFile=$(realityStreamVisionConfigFile)
    fi
    if [[ -f "${configFile}" ]]; then
        listenValue=$(jq -r '.inbounds[0].listen // ""' "${configFile}" 2>/dev/null)
        portValue=$(jq -r '.inbounds[0].port // ""' "${configFile}" 2>/dev/null)
        if [[ "${listenValue}" == "127.0.0.1" && "${portValue}" == "${internalPort}" ]]; then
            menuLine "$(uiStyle ok "默认 Reality 后端监听正常:") $(uiStyle value "127.0.0.1:${internalPort}")"
        else
            menuLine "$(uiStyle danger "默认 Reality 后端监听异常:") listen=${listenValue:-0.0.0.0}, port=${portValue}, 期望 $(uiStyle value "127.0.0.1:${internalPort}")"
        fi
    else
        menuLine "$(uiStyle danger "默认 Reality 后端配置缺失:") $(uiStyle value "${configFile}")"
    fi
    [[ -n "${publicPort}" ]] && menuLine "$(uiStyle warn "订阅应输出公网端口:") $(uiStyle value "${publicPort}")"
}


configureRealityStreamSplitApply() {
    local installNginxStatus enableRealityStreamSplit websiteDomainsInput websiteDomains
    local websitePort visionInternalPort= xhttpInternalPort= currentVisionPort currentXHTTPPort
    local stateFile publicPort=443 defaultProtocol defaultInternalPort defaultConfigFile defaultCurrentPort backupDir
    local selectDefaultRealityProtocol previousVisionPort= previousXHTTPPort= otherRealityPort firewallOwned=false
    realityStreamValidateState || return 1
    if [[ "${coreInstallType}" != "1" ]]; then
        statusCard "Reality 443 共存不可用" "443 共存分流当前仅支持 Xray Reality Vision/XHTTP"
        return 1
    fi
    if ! currentProtocolHasAny 1 2; then
        statusCard "Reality 443 共存不可用" "未检测到 Xray Reality Vision 或 Reality XHTTP"
        return 1
    fi
    echoContent title "\n┌─ 配置 Reality 443 共存分流 ───────────────────────"
    echoContent yellow "Reality 不需要本机伪装站点；该功能仅用于同机 443 真实网站共存。"
    echoContent yellow "只需要填写真实网站域名，其他 SNI 默认转给 Reality。"
    echoContent yellow "Reality 的 entry 仍输出公网 443，Reality SNI 仍保持外部伪装目标站。"
    realityStreamWarnPublic443Status
    autoRead reality_stream_enable "是否确实要在本机 443 同时提供真实网站？[y/n]:" enableRealityStreamSplit || return 1
    if [[ "${enableRealityStreamSplit}" != "y" ]]; then
        statusCard "已取消配置" "仅使用 Reality 时建议直接让 Reality 使用 443"
        return 1
    fi
    autoRead reality_stream_domains "请输入真实网站域名，多个用逗号分隔:" websiteDomainsInput || return 1
    websiteDomains=$(normalizeRealityStreamDomains "${websiteDomainsInput}")
    if [[ -z "${websiteDomains}" ]]; then
        errorCard "未填写合法网站域名"
        return 1
    fi

    if currentProtocolHas 1 && currentProtocolHas 2; then
        echoContent title "\n┌─ 默认 Reality 后端 ───────────────────────────────"
        menuLine "公网 443 只能选一个默认 Reality 后端"
        menuRecommendedItem 1 "Reality Vision" "公网 443 默认转发到 Vision"
        menuRecommendedItem 2 "Reality XHTTP" "公网 443 默认转发到 XHTTP"
        menuReturnItem 0 "返回"
        menuClose
        menuReadChoice reality_stream_default_protocol "请选择[默认 Vision]:" selectDefaultRealityProtocol true || return 1
        case "${selectDefaultRealityProtocol}" in
        ""|1) defaultProtocol=vision ;;
        2) defaultProtocol=xhttp ;;
        0) return 1 ;;
        *) errorCard "Reality 默认后端选择不合法"; return 1 ;;
        esac
    elif currentProtocolHas 2; then
        defaultProtocol=xhttp
    else
        defaultProtocol=vision
    fi

    autoRead reality_stream_website_port "请输入网站后端端口，[回车]默认8443:" websitePort || return 1
    websitePort=${websitePort:-8443}
    if ! validPortNumber "${websitePort}"; then
        errorCard "网站后端端口不合法"
        return 1
    fi
    realityStreamWarnWebsiteDomainResolve "${websiteDomains}"
    realityStreamWarnWebsiteBackend "${websitePort}"

    if [[ "${defaultProtocol}" == "vision" ]]; then
        autoRead reality_stream_vision_port "请输入 Reality Vision 后端端口，[回车]默认2443:" visionInternalPort || return 1
        visionInternalPort=${visionInternalPort:-2443}
        if ! validPortNumber "${visionInternalPort}"; then
            errorCard "Reality Vision 后端端口不合法"
            return 1
        fi
        defaultInternalPort=${visionInternalPort}
    fi

    if [[ "${defaultProtocol}" == "xhttp" ]]; then
        autoRead reality_stream_xhttp_port "请输入 Reality XHTTP 后端端口，[回车]默认2444:" xhttpInternalPort || return 1
        xhttpInternalPort=${xhttpInternalPort:-2444}
        if ! validPortNumber "${xhttpInternalPort}"; then
            errorCard "Reality XHTTP 后端端口不合法"
            return 1
        fi
        defaultInternalPort=${xhttpInternalPort}
    fi

    if ((10#${websitePort} == publicPort || 10#${defaultInternalPort} == publicPort ||
        10#${websitePort} == 10#${defaultInternalPort})); then
        errorCard "网站、Reality 后端与公网 443 必须使用不同端口"
        return 1
    fi

    stateFile=$(realityStreamSplitStateFile) || return 1
    if [[ "${defaultProtocol}" == vision ]]; then
        defaultConfigFile=$(realityStreamVisionConfigFile)
    else
        defaultConfigFile=$(realityStreamXHTTPConfigFile)
    fi
    if ! defaultCurrentPort=$(jq -er '.inbounds[0].port' "${defaultConfigFile}" 2>/dev/null) ||
        ! validPortNumber "${defaultCurrentPort}"; then
        errorCard "Reality 默认后端配置缺失或端口不合法" "${defaultConfigFile}"
        return 1
    fi
    if [[ "${defaultProtocol}" == vision ]]; then
        currentVisionPort=${defaultCurrentPort}
        currentXHTTPPort=$(jq -r '.inbounds[0].port // empty' "$(realityStreamXHTTPConfigFile)" 2>/dev/null)
    else
        currentXHTTPPort=${defaultCurrentPort}
        currentVisionPort=$(jq -r '.inbounds[0].port // empty' "$(realityStreamVisionConfigFile)" 2>/dev/null)
    fi
    if realityStreamSplitEnabled; then
        previousVisionPort=$(realityStreamStoredPublicPortForProtocol vision) || return 1
        previousXHTTPPort=$(realityStreamStoredPublicPortForProtocol xhttp) || return 1
        currentVisionPort=${previousVisionPort:-${currentVisionPort}}
        currentXHTTPPort=${previousXHTTPPort:-${currentXHTTPPort}}
    fi
    if [[ "${defaultProtocol}" == vision ]]; then
        otherRealityPort=${currentXHTTPPort}
    else
        otherRealityPort=${currentVisionPort}
    fi
    if validPortNumber "${otherRealityPort}" &&
        ((10#${otherRealityPort} == publicPort || 10#${otherRealityPort} == 10#${defaultInternalPort} ||
            10#${otherRealityPort} == 10#${websitePort})); then
        errorCard "非默认 Reality 的原入口与分流端口冲突；请先关闭分流并调整该协议端口"
        return 1
    fi
    if ! command -v nginx >/dev/null 2>&1; then
        menuLine "$(uiStyle warn "未检测到 Nginx，443 共存分流需要 Nginx stream")"
        autoRead reality_stream_install_nginx "是否安装 Nginx？[y/n]:" installNginxStatus || return 1
        if [[ "${installNginxStatus}" != "y" ]]; then
            errorCard "已取消配置"
            return 1
        fi
        if ! (installNginxTools) || ! command -v nginx >/dev/null 2>&1; then
            errorCard "Nginx 安装失败，已取消 Reality 443 共存配置"
            return 1
        fi
    fi
    checkNginxExecutable || return 1
    if ! realityStreamNginxSupportsStream; then
        statusCard "Nginx stream 模块缺失" "当前 Nginx 未检测到 stream 模块，无法配置 SNI 分流" "可选方案：改用 Reality 8443/高位端口" "或安装带 stream 模块的 Nginx"
        return 1
    fi
    padmCreateTempPath backupDir -d "$(realityStreamEnableBackupTemplate)" || return 1
    if ! backupRealityStreamState "${backupDir}"; then
        removeRealityStreamBackup "${backupDir}"
        errorCard "无法创建 Reality 443 共存分流配置备份"
        return 1
    fi
    local -A PADM_REALITY_STREAM_ROLLBACK=([active]=true [backup]="${backupDir}" [servicesAttempted]=false)
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback realityStreamRollbackOnExit
    if jq -e '.firewall_owned == true' "${stateFile}" >/dev/null 2>&1; then
        firewallOwned=true
    fi
    if ! allowPort "${publicPort}"; then
        realityStreamClearRollback "${backupDir}"
        removeRealityStreamBackup "${backupDir}"
        errorCard "无法开放 Reality 443 共存分流端口"
        return 1
    fi
    [[ "${PADM_LAST_ALLOW_PORT_ADDED:-false}" == "true" ]] && firewallOwned=true

    # 切换默认后端先恢复旧后端，不把它遗留在仅 loopback 可达的端口。
    if [[ "${defaultProtocol}" != vision && -n "${previousVisionPort}" ]] &&
        ! realityStreamRestoreXrayConfig vision "${previousVisionPort}" "$(realityStreamVisionConfigFile)"; then
        realityStreamRollbackAndFail "${backupDir}" "无法恢复原 Reality Vision 后端"
        return 1
    fi
    if [[ "${defaultProtocol}" != xhttp && -n "${previousXHTTPPort}" ]] &&
        ! realityStreamRestoreXrayConfig xhttp "${previousXHTTPPort}" "$(realityStreamXHTTPConfigFile)"; then
        realityStreamRollbackAndFail "${backupDir}" "无法恢复原 Reality XHTTP 后端"
        return 1
    fi
    if ! realityStreamPatchXrayConfig "${defaultProtocol}" "${defaultInternalPort}" "${defaultConfigFile}"; then
        realityStreamRollbackAndFail "${backupDir}" "无法写入 Reality 默认后端配置"
        return 1
    fi

    ensureRealityStreamNginxInclude || {
        realityStreamRollbackAndFail "${backupDir}" "无法写入 Nginx stream include"
        return 1
    }
    if ! renderRealityStreamSplitNginxConf "${websiteDomains}" "${websitePort}" "${defaultInternalPort}"; then
        realityStreamRollbackAndFail "${backupDir}" "无法写入 Reality 443 共存 Nginx stream 配置"
        return 1
    fi

    if ! jq -n \
        --argjson enabled true \
        --argjson firewallOwned "${firewallOwned}" \
        --arg publicPort "${publicPort}" \
        --arg websitePort "${websitePort}" \
        --arg defaultProtocol "${defaultProtocol}" \
        --arg visionRestorePort "${currentVisionPort:-443}" \
        --arg visionInternalPort "${visionInternalPort}" \
        --arg xhttpRestorePort "${currentXHTTPPort:-443}" \
        --arg xhttpInternalPort "${xhttpInternalPort}" \
        --arg domains "${websiteDomains}" '
        {
            enabled: $enabled,
            firewall_owned: $firewallOwned,
            public_port: ($publicPort | tonumber),
            website_backend_port: ($websitePort | tonumber),
            default_protocol: $defaultProtocol,
            website_domains: ($domains | split("\n") | map(select(length > 0))),
            protocols: {}
        }
        | if $visionInternalPort != "" then .protocols.vision = {public_port: ($publicPort | tonumber), restore_port: ($visionRestorePort | tonumber), internal_port: ($visionInternalPort | tonumber)} else . end
        | if $xhttpInternalPort != "" then .protocols.xhttp = {public_port: ($publicPort | tonumber), restore_port: ($xhttpRestorePort | tonumber), internal_port: ($xhttpInternalPort | tonumber)} else . end
    ' >"${stateFile}"; then
        realityStreamRollbackAndFail "${backupDir}" "无法写入 Reality 443 共存状态"
        return 1
    fi

    if ! nginx -t; then
        realityStreamRollbackAndFail "${backupDir}" "Nginx 配置检测失败"
        return 1
    fi
    if ! "$(realityStreamXrayBinary)" -test -confdir "$(realityStreamXrayConfDir)"; then
        realityStreamRollbackAndFail "${backupDir}" "Xray 配置检测失败"
        return 1
    fi
    realityStreamApplyServicesOrRollback "${backupDir}" "Reality 443 共存分流服务应用失败" || return 1
}

configureRealityStreamSplit() {
    padmRunPortAllowTransaction configureRealityStreamSplitApply "$@" || return $?
    if ! realityStreamRefreshSubscribeIfInstalled; then
        errorCard "Reality 443 共存分流已生效，但订阅刷新失败"
        return 1
    fi
    successCard "Reality 443 共存分流配置完成"
}

disableRealityStreamSplit() {
    local stateFile confFile visionPublicPort xhttpPublicPort backupDir firewallOwned=false
    stateFile=$(realityStreamSplitStateFile)
    confFile=$(realityStreamSplitConfFile)
    realityStreamValidateState || return 1
    if ! realityStreamSplitEnabled; then
        statusCard "Reality 443 共存" "分流未启用"
        return
    fi
    if jq -e '.firewall_owned == true' "${stateFile}" >/dev/null 2>&1; then
        firewallOwned=true
    fi

    visionPublicPort=$(realityStreamStoredPublicPortForProtocol vision) || return 1
    xhttpPublicPort=$(realityStreamStoredPublicPortForProtocol xhttp) || return 1
    padmCreateTempPath backupDir -d "$(realityStreamDisableBackupTemplate)" || return 1
    if ! backupRealityStreamState "${backupDir}"; then
        removeRealityStreamBackup "${backupDir}"
        errorCard "无法创建 Reality 443 共存分流配置备份"
        return 1
    fi
    local -A PADM_REALITY_STREAM_ROLLBACK=([active]=true [backup]="${backupDir}" [servicesAttempted]=false)
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback realityStreamRollbackOnExit

    if [[ -n "${visionPublicPort}" ]] && ! realityStreamRestoreXrayConfig vision "${visionPublicPort}" "$(realityStreamVisionConfigFile)"; then
        realityStreamRollbackAndFail "${backupDir}" "无法恢复 Reality Vision 公网端口配置"
        return 1
    fi
    if [[ -n "${xhttpPublicPort}" ]] && ! realityStreamRestoreXrayConfig xhttp "${xhttpPublicPort}" "$(realityStreamXHTTPConfigFile)"; then
        realityStreamRollbackAndFail "${backupDir}" "无法恢复 Reality XHTTP 公网端口配置"
        return 1
    fi

    if ! rm -f "${confFile}" "${stateFile}" >/dev/null 2>&1; then
        realityStreamRollbackAndFail "${backupDir}" "无法删除 Reality 443 共存分流状态"
        return 1
    fi
    if ! removeRealityStreamNginxInclude; then
        realityStreamRollbackAndFail "${backupDir}" "无法移除 Nginx stream include"
        return 1
    fi
    if command -v nginx >/dev/null 2>&1 && ! nginx -t; then
        realityStreamRollbackAndFail "${backupDir}" "Nginx 配置检测失败"
        return 1
    fi
    if ! "$(realityStreamXrayBinary)" -test -confdir "$(realityStreamXrayConfDir)"; then
        realityStreamRollbackAndFail "${backupDir}" "Xray 配置检测失败"
        return 1
    fi
    realityStreamApplyServicesOrRollback "${backupDir}" "关闭 Reality 443 共存分流服务应用失败" || return 1
    if [[ "${firewallOwned}" == "true" && "${visionPublicPort}" != "443" && "${xhttpPublicPort}" != "443" ]] && ! denyPort 443; then
        errorCard "Reality 443 共存分流已关闭，但 443 防火墙规则回收失败"
        return 1
    fi
    if ! realityStreamRefreshSubscribeIfInstalled; then
        errorCard "Reality 443 共存分流已关闭，但订阅刷新失败"
        return 1
    fi
    successCard "已关闭 Reality 443 共存分流"
}

# 删除 Nginx 默认配置
removeNginxDefaultConf() {
    local defaultConf
    if ! defaultConf=$(nginxConfigFilePath default.conf); then
        padmShowUnsafePathError "删除 Nginx 默认配置"
        return 1
    fi

    if [[ -f "${defaultConf}" ]] &&
        [[ "$(grep -c "server_name" <"${defaultConf}")" == "1" ]] &&
        [[ "$(grep -c "server_name  localhost;" <"${defaultConf}")" == "1" ]]; then
        if ! rm -f -- "${defaultConf}" >/dev/null 2>&1; then
            errorCard "删除Nginx默认配置失败"
            return 1
        fi
        successCard "删除Nginx默认配置"
    fi
}

restoreAloneNginxConfigBackup() {
    local backupPath=$1
    local targetPath=$2
    if restoreManagedFileFromBackup "${backupPath}" "${targetPath}" 644; then
        return 0
    fi
    coreSetPairedFileRestoreFailureMessage ALONE_NGINX_CONFIG_ERROR "Nginx 配置检测失败" "旧 alone.conf" "${targetPath}" "${backupPath}"
    errorCard "${ALONE_NGINX_CONFIG_ERROR}"
    return 1
}

aloneNginxConfigWriteError() {
    ALONE_NGINX_CONFIG_ERROR=$1
    errorCard "${ALONE_NGINX_CONFIG_ERROR}"
    return 1
}

aloneNginxConfigWriteManualCheckError() {
    local reason=$1
    local checkTarget=$2
    coreSetManualCheckMessage ALONE_NGINX_CONFIG_ERROR "${reason}" "${checkTarget}"
    errorCard "${ALONE_NGINX_CONFIG_ERROR}"
    return 1
}

writeAloneNginxConfig() {
    local targetPath
    if ! targetPath=$(nginxConfigFilePath alone.conf); then
        aloneNginxConfigWriteError "Nginx 配置路径异常"
        return 1
    fi
    local tmpPath
    local backupPath="${targetPath}.bak"
    local targetDir
    local logFile
    ALONE_NGINX_CONFIG_ERROR=
    if ! padmCommitTargetIsFileLike "${targetPath}"; then
        aloneNginxConfigWriteManualCheckError "Nginx 配置目标异常" " ${targetPath}"
        return 1
    fi
    targetDir=$(dirname -- "${targetPath}")
    padmEnsureSafeDirectory "${targetDir}" || { aloneNginxConfigWriteManualCheckError "Nginx 配置目录创建失败" " ${targetPath}"; return 1; }
    padmCreateTempFileForTarget tmpPath "${targetPath}" nginx || { aloneNginxConfigWriteManualCheckError "Nginx 配置临时文件创建失败" " ${targetPath}"; return 1; }
    cat >"${tmpPath}" || { padmRemoveCleanupPath "${tmpPath}"; aloneNginxConfigWriteManualCheckError "Nginx 配置临时文件写入失败" " ${tmpPath}"; return 1; }
    if command -v nginx >/dev/null 2>&1; then
        if [[ -f "${targetPath}" ]] && ! backupManagedFileToPath "${targetPath}" "${backupPath}" 644; then
            padmRemoveCleanupPath "${tmpPath}"
            aloneNginxConfigWriteManualCheckError "Nginx 配置备份失败" " ${targetPath}"
            return 1
        fi
        if ! commitGeneratedFile "${tmpPath}" "${targetPath}" 644; then
            padmRemoveCleanupPath "${tmpPath}"
            [[ -f "${backupPath}" ]] && removeManagedFileIfPresent "${backupPath}" >/dev/null 2>&1
            aloneNginxConfigWriteManualCheckError "Nginx 配置提交失败" " ${targetPath}"
            return 1
        fi
        logFile=$(aloneNginxTestLog)
        if ! nginx -t >"${logFile}" 2>&1; then
            if [[ -f "${backupPath}" ]]; then
                restoreAloneNginxConfigBackup "${backupPath}" "${targetPath}" || return 1
            else
                removeManagedFileIfPresent "${targetPath}" || { aloneNginxConfigWriteManualCheckError "Nginx 配置检测失败，且新 alone.conf 清理失败" " ${targetPath}"; return 1; }
                aloneNginxConfigWriteError "Nginx 配置检测失败，已删除新 alone.conf"
            fi
            return 1
        fi
        removeManagedFileIfPresent "${backupPath}" || { aloneNginxConfigWriteManualCheckError "Nginx 配置备份清理失败" " ${backupPath}"; return 1; }
    else
        commitGeneratedFile "${tmpPath}" "${targetPath}" 644 || { padmRemoveCleanupPath "${tmpPath}"; aloneNginxConfigWriteManualCheckError "Nginx 配置提交失败" " ${targetPath}"; return 1; }
    fi
}

updateAloneNginxConfig() {
    local targetPath
    if ! targetPath=$(nginxConfigFilePath alone.conf); then
        aloneNginxConfigWriteError "Nginx 配置路径异常"
        return 1
    fi
    local tmpPath
    local backupPath="${targetPath}.bak"
    local logFile
    ALONE_NGINX_CONFIG_ERROR=
    [[ -f "${targetPath}" ]] || { aloneNginxConfigWriteError "未检测到传统 TLS fallback 配置，请先重建 alone.conf"; return 1; }
    padmCommitTargetIsFileLike "${targetPath}" || { aloneNginxConfigWriteManualCheckError "Nginx 配置目标异常" " ${targetPath}"; return 1; }
    padmCreateTempFileForTarget tmpPath "${targetPath}" nginx || { aloneNginxConfigWriteManualCheckError "Nginx 配置临时文件创建失败" " ${targetPath}"; return 1; }
    if ! cp "${targetPath}" "${tmpPath}"; then
        padmRemoveCleanupPath "${tmpPath}"
        aloneNginxConfigWriteManualCheckError "Nginx 配置临时文件创建失败" " ${targetPath}"
        return 1
    fi
    "$@" "${tmpPath}" || {
        padmRemoveCleanupPath "${tmpPath}"
        return 1
    }
    if command -v nginx >/dev/null 2>&1; then
        if ! backupManagedFileToPath "${targetPath}" "${backupPath}" 644; then
            padmRemoveCleanupPath "${tmpPath}"
            aloneNginxConfigWriteManualCheckError "Nginx 配置备份失败" " ${targetPath}"
            return 1
        fi
        if ! commitGeneratedFile "${tmpPath}" "${targetPath}" 644; then
            padmRemoveCleanupPath "${tmpPath}"
            removeManagedFileIfPresent "${backupPath}" >/dev/null 2>&1
            aloneNginxConfigWriteManualCheckError "Nginx 配置提交失败" " ${targetPath}"
            return 1
        fi
        logFile=$(aloneNginxTestLog)
        if ! nginx -t >"${logFile}" 2>&1; then
            restoreAloneNginxConfigBackup "${backupPath}" "${targetPath}" || return 1
            return 1
        fi
        removeManagedFileIfPresent "${backupPath}" || { aloneNginxConfigWriteManualCheckError "Nginx 配置备份清理失败" " ${backupPath}"; return 1; }
    else
        commitGeneratedFile "${tmpPath}" "${targetPath}" 644 || { padmRemoveCleanupPath "${tmpPath}"; aloneNginxConfigWriteManualCheckError "Nginx 配置提交失败" " ${targetPath}"; return 1; }
    fi
}

traditionalTlsFallbackSelection() {
    local selection=
    if currentProtocolHas 25; then
        selection="25"
    fi
    if currentProtocolHas 24; then
        if [[ -n "${selection}" ]]; then
            selection="${selection},24"
        else
            selection="24"
        fi
    fi
    if [[ -z "${selection}" ]]; then
        selection="27"
    elif currentProtocolHas 27; then
        selection="27,${selection}"
    fi
    printf '%s\n' "${selection}"
}

ensureTraditionalTlsFallbackNginxConfig() {
    local targetPath rebuildSelection= recoveryFile= rebuildStatus=0 wasRunning=false
    targetPath=$(nginxConfigFilePath alone.conf) || {
        errorCard "传统 TLS fallback 配置路径异常"
        return 1
    }
    if [[ -z "${coreInstallType:-}" ]]; then
        readInstallType || return 1
    fi
    if [[ -z "${currentInstallProtocolType:-}" ]]; then
        readInstallProtocolType || return 1
    fi
    if [[ -z "${currentHost:-}" || -z "${currentPath:-}" ]]; then
        readConfigHostPathUUID || return 1
    fi
    if [[ -z "${currentPort:-}" ]]; then
        readCustomPort || return 1
    fi
    if ! traditionalTlsFallbackAvailable; then
        errorCard "未检测到传统 TLS fallback 入站配置"
        return 1
    fi
    if ! command -v nginx >/dev/null 2>&1; then
        errorCard "Nginx 工具缺失，无法验证和重建传统 TLS fallback 配置"
        return 1
    fi
    rebuildSelection=$(traditionalTlsFallbackSelection)
    if [[ -z "${domain:-}" ]]; then
        if [[ -n "${currentHost:-}" ]]; then
            domain="${currentHost}"
        else
            errorCard "未读取到本机 TLS 域名，无法重建 traditional TLS fallback 配置"
            return 1
        fi
    fi
    if [[ -z "${port:-}" ]]; then
        if [[ -n "${currentPort:-}" ]]; then
            port="${currentPort}"
        else
            port=443
        fi
    fi
    if protocolSelectionNeedsPath "${rebuildSelection}" && [[ -z "${currentPath:-}" ]]; then
        errorCard "未读取到传统 TLS 路径，无法重建 alone.conf"
        return 1
    fi
    if [[ -z "${nginxStaticPath:-}" ]]; then
        errorCard "未检测到传统 TLS fallback 站点目录，无法重建 alone.conf"
        return 1
    fi
    # 公共写入函数会清理 .bak，服务启动前另存唯一恢复文件。
    if [[ -e "${targetPath}" || -L "${targetPath}" ]]; then
        padmCreateTempFileForTarget recoveryFile "${targetPath}" nginx-rebuild &&
            backupManagedFileToPath "${targetPath}" "${recoveryFile}" 600 || {
            [[ -z "${recoveryFile}" ]] || padmRemoveCleanupPath "${recoveryFile}"
            errorCard "传统 TLS fallback 重建前配置备份失败"
            return 1
        }
        padmForgetCleanupPath "${recoveryFile}"
    fi
    nginxRunning && wasRunning=true
    local -A PADM_NGINX_REBUILD_ROLLBACK=(
        [active]=true [targetPath]="${targetPath}" [recoveryFile]="${recoveryFile}"
        [wasRunning]="${wasRunning}" [serviceAttempted]=false
    )
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback rollbackTraditionalTlsFallbackNginxOnExit
    local selectCustomInstallType="${rebuildSelection}"
    updateRedirectNginxConf || rebuildStatus=1
    if [[ "${rebuildStatus}" == 0 ]]; then
        PADM_NGINX_REBUILD_ROLLBACK[serviceAttempted]=true
        runCoreServiceActionAllowFailure handleNginx refresh || rebuildStatus=2
    fi
    if [[ "${rebuildStatus}" != 0 ]]; then
        padmRunRollback rollbackTraditionalTlsFallbackNginxOnExit || true
        return 1
    fi
    # 提交成功后的备份清理失败不应撤销已生效配置。
    PADM_NGINX_REBUILD_ROLLBACK[active]=false
    if [[ -n "${recoveryFile}" ]] && ! removeManagedFileIfPresent "${recoveryFile}"; then
        errorCard "Nginx 配置已重建，但恢复文件清理失败；请检查 ${recoveryFile}"
        return 1
    fi
    successCard "传统 TLS fallback 配置已重建"
}

rollbackTraditionalTlsFallbackNginxOnExit() {
    [[ "${PADM_NGINX_REBUILD_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_NGINX_REBUILD_ROLLBACK[active]=false
    local targetPath="${PADM_NGINX_REBUILD_ROLLBACK[targetPath]}"
    local recoveryFile="${PADM_NGINX_REBUILD_ROLLBACK[recoveryFile]}"
    if [[ -n "${recoveryFile}" ]]; then
        if ! restoreManagedFileFromBackup "${recoveryFile}" "${targetPath}" 644; then
            errorCard "Nginx 重建失败，且旧配置恢复失败；请检查 ${targetPath} 和 ${recoveryFile}"
            return 1
        fi
    elif ! removeManagedFileIfPresent "${targetPath}"; then
        errorCard "Nginx 重建失败，且本次新配置清理失败；请检查 ${targetPath}"
        return 1
    fi
    if [[ "${PADM_NGINX_REBUILD_ROLLBACK[serviceAttempted]}" == true ]]; then
        if [[ "${PADM_NGINX_REBUILD_ROLLBACK[wasRunning]}" == true ]]; then
            local -a restoreArgs=(refresh)
            nginxRunning || restoreArgs=(start restore)
            if ! runCoreServiceActionAllowFailure handleNginx "${restoreArgs[@]}"; then
                errorCard "旧 Nginx 配置已恢复，但服务重新加载失败；请检查 ${targetPath} 和 ${recoveryFile}"
                return 1
            fi
        elif nginxRunning && ! runCoreServiceActionAllowFailure handleNginx stop; then
            errorCard "旧 Nginx 配置已恢复，但服务停止失败；请检查 ${targetPath} 和 ${recoveryFile}"
            return 1
        fi
    fi
    if [[ -n "${recoveryFile}" ]]; then
        removeManagedFileIfPresent "${recoveryFile}" || {
            errorCard "旧 Nginx 配置已恢复，但恢复文件清理失败；请检查 ${recoveryFile}"
            return 1
        }
        errorCard "Nginx 重建失败，已恢复旧 alone.conf"
    else
        errorCard "Nginx 重建失败，已删除本次新 alone.conf"
    fi
}

removeNginx302FromFile() {
    local targetPath=$1
    local tmpPath="${targetPath}.rewrite"
    awk '!(/return 302/ && $0 !~ /request_uri/)' "${targetPath}" >"${tmpPath}" || { padmRemoveCleanupPath "${tmpPath}"; aloneNginxConfigWriteManualCheckError "Nginx 302 配置编辑失败" " ${targetPath}"; return 1; }
    commitGeneratedFile "${tmpPath}" "${targetPath}" 644 || { padmRemoveCleanupPath "${tmpPath}"; aloneNginxConfigWriteManualCheckError "Nginx 302 配置提交失败" " ${targetPath}"; return 1; }
}

# 按完整版本比较，避免新主版本被误判为旧版本。
nginxVersionAtLeast() {
    local output
    output=$(nginx -v 2>&1) || return 1
    [[ "${output}" =~ nginx/([0-9]+\.[0-9]+\.[0-9]+) ]] || return 1
    [[ "$(printf '%s\n%s\n' "$1" "${BASH_REMATCH[1]}" | sort -V | head -n 1)" == "$1" ]]
}

isXhttpTlsNginxConfig() {
    local configFile
    configFile=$(nginxConfigFilePath alone.conf) || return 1
    [[ -f "${configFile}" ]] && grep -Fxq '# PADM VLESS XHTTP TLS' "${configFile}"
}

readXhttpTlsNginxPort() {
    local configFile listenPort
    configFile=$(nginxConfigFilePath alone.conf) || return 1
    listenPort=$(awk '$1 == "listen" && $2 ~ /^[0-9]+$/ { print $2; exit }' "${configFile}") || return 1
    validPortNumber "${listenPort}" || return 1
    printf '%s\n' "${listenPort}"
}

# 只核对受管模板。重装释放旧端口时仍允许单独读取损坏的前置配置。
xhttpTlsNginxMatches() {
    local configFile=$1 port=$2 host=$3 path=$4
    awk -v port="${port}" -v host="${host}" -v path="${path}" '
        { sub(/[[:space:]]*#.*/, "") }
        $1 == "server" && $2 == "{" { servers++ }
        $1 == "listen" {
            sub(/;[[:space:]]*$/, "")
            if ($2 == port) ipv4++
            else if ($2 != "[::]:" port) invalid = 1
            tls = h2 = 0
            for (i = 3; i <= NF; i++) {
                if ($i == "ssl") tls = 1
                if ($i == "http2") h2 = 1
            }
            if (!tls) invalid = 1
            if (!h2) needsHttp2 = 1
        }
        $1 == "http2" && $2 == "on;" { http2 = 1 }
        $1 == "server_name" && $2 == host ";" { nameMatches = 1 }
        $1 == "location" { inRoute = ($2 == "^~" && $3 == path && $4 == "{") }
        $1 == "}" { inRoute = 0 }
        inRoute && $1 == "grpc_pass" && $2 == "grpc://127.0.0.1:31308;" { backendMatches = 1 }
        END {
            exit !(servers == 1 && ipv4 == 1 && !invalid && (!needsHttp2 || http2) && nameMatches && backendMatches)
        }
    ' "${configFile}"
}

renderXhttpTlsNginxConfig() {
    local tlsDir h2Setting= listenOptions="ssl http2"
    tlsDir=$(tlsManagedDir) || return 1
    if ! padmIsValidHostName "${domain}" || ! validPortNumber "${port}" ||
        ! padmIsSafeRoutePathSegment "${currentPath}" ||
        [[ ! "${tlsDir}" =~ ^/[A-Za-z0-9_./-]+$ || ! "${nginxStaticPath}" =~ ^/[A-Za-z0-9_./-]+$ ]]; then
        errorCard "XHTTP TLS 前端配置参数不合法" >&2
        return 1
    fi
    if nginxVersionAtLeast 1.25.1; then
        listenOptions=ssl
        h2Setting="http2 on;"
    fi
    local listenIPv6=
    if [[ -r /proc/net/if_inet6 ]] && grep -q . /proc/net/if_inet6; then
        listenIPv6="listen [::]:${port} ${listenOptions};"
    fi
    cat <<EOF
# PADM VLESS XHTTP TLS
server {
    listen ${port} ${listenOptions};
    ${listenIPv6}
    ${h2Setting}
    server_name ${domain};
    ssl_certificate ${tlsDir}/${domain}.crt;
    ssl_certificate_key ${tlsDir}/${domain}.key;
    ssl_protocols TLSv1.2 TLSv1.3;
    root ${nginxStaticPath};

    location ^~ /${currentPath}xhttp/ {
        if (\$host != "${domain,,}") { return 421; }
        grpc_pass grpc://127.0.0.1:31308;
        grpc_set_header Host ${domain};
        grpc_set_header X-Forwarded-For \$remote_addr;
        gzip off;
        client_max_body_size 0;
        client_body_timeout 5d;
        grpc_read_timeout 5d;
        grpc_send_timeout 5d;
    }

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
}

updateRedirectNginxConf() {
    if protocolSelectionHasAny "${selectCustomInstallType:-}" 32; then
        local xhttpTlsConfig
        xhttpTlsConfig=$(renderXhttpTlsNginxConfig) || return 1
        writeAloneNginxConfig <<<"${xhttpTlsConfig}"
        return $?
    fi
    local redirectDomain=
    if ! padmIsValidHostName "${domain}" || ! validPortNumber "${port}"; then
        errorCard "Nginx 域名或端口不合法" "${domain}:${port}"
        return 1
    fi
    if { [[ -z "${selectCustomInstallType:-}" ]] || protocolSelectionNeedsPath "${selectCustomInstallType}"; } && ! padmIsSafeRoutePathSegment "${currentPath}"; then
        errorCard "Nginx path 不合法" "${currentPath}"
        return 1
    fi
    redirectDomain=${domain}:${port}

    local nginxH2Conf=
    nginxH2Conf="listen 127.0.0.1:31302 http2 so_keepalive=on proxy_protocol;"
    if nginxVersionAtLeast 1.25.1; then
        nginxH2Conf="listen 127.0.0.1:31302 so_keepalive=on proxy_protocol;http2 on;"
    fi

    if ! writeAloneNginxConfig < <(
        cat <<EOF
    server {
    		listen 127.0.0.1:31300;
    		server_name _;
    		return 403;
    }
EOF

        if { protocolSelectionHasAny "${selectCustomInstallType}" 25 && protocolSelectionHasAny "${selectCustomInstallType}" 24; } || [[ -z "${selectCustomInstallType}" ]]; then
            cat <<EOF
server {
	${nginxH2Conf}
	server_name ${domain};
	root ${nginxStaticPath};

    set_real_ip_from 127.0.0.1;
    real_ip_header proxy_protocol;

	client_header_timeout 1071906480m;
    keepalive_timeout 1071906480m;

    location /${currentPath}grpc {
    	if (\$content_type !~ "application/grpc") {
    		return 404;
    	}
 		client_max_body_size 0;
		grpc_set_header X-Real-IP \$proxy_add_x_forwarded_for;
		client_body_timeout 1071906480m;
		grpc_read_timeout 1071906480m;
		grpc_pass grpc://127.0.0.1:31301;
	}

	location /${currentPath}trojangrpc {
		if (\$content_type !~ "application/grpc") {
            		return 404;
		}
 		client_max_body_size 0;
		grpc_set_header X-Real-IP \$proxy_add_x_forwarded_for;
		client_body_timeout 1071906480m;
		grpc_read_timeout 1071906480m;
		grpc_pass grpc://127.0.0.1:31304;
	}
	location / {
        error_page 404 /404.html;
    }
}
EOF
        elif protocolSelectionHasAny "${selectCustomInstallType}" 24 || [[ -z "${selectCustomInstallType}" ]]; then
            cat <<EOF
server {
	${nginxH2Conf}

	set_real_ip_from 127.0.0.1;
    real_ip_header proxy_protocol;

	server_name ${domain};
	root ${nginxStaticPath};

	location /${currentPath}grpc {
		client_max_body_size 0;
		keepalive_requests 4294967296;
		client_body_timeout 1071906480m;
 		send_timeout 1071906480m;
 		lingering_close always;
 		grpc_read_timeout 1071906480m;
 		grpc_send_timeout 1071906480m;
		grpc_pass grpc://127.0.0.1:31301;
	}
	location / {
        error_page 404 /404.html;
    }
}
EOF
        elif protocolSelectionHasAny "${selectCustomInstallType}" 25 || [[ -z "${selectCustomInstallType}" ]]; then
            cat <<EOF
server {
	${nginxH2Conf}

	set_real_ip_from 127.0.0.1;
    real_ip_header proxy_protocol;

    server_name ${domain};
	root ${nginxStaticPath};

	location /${currentPath}trojangrpc {
		client_max_body_size 0;
				keepalive_requests 4294967296;
		client_body_timeout 1071906480m;
 		send_timeout 1071906480m;
 		lingering_close always;
 		grpc_read_timeout 1071906480m;
 		grpc_send_timeout 1071906480m;
		grpc_pass grpc://127.0.0.1:31304;
	}
	location / {
        error_page 404 /404.html;
    }
}
EOF
        else
            cat <<EOF
server {
	${nginxH2Conf}

	set_real_ip_from 127.0.0.1;
    real_ip_header proxy_protocol;

	server_name ${domain};
	root ${nginxStaticPath};

	location / {
        error_page 404 /404.html;
	}
}
EOF
        fi

        cat <<EOF
server {
	listen 127.0.0.1:31300 proxy_protocol;
	server_name ${domain};

	set_real_ip_from 127.0.0.1;
	real_ip_header proxy_protocol;

	root ${nginxStaticPath};
	location / {
        error_page 404 /404.html;
	}
}
EOF
    ); then
        [[ -n "${ALONE_NGINX_CONFIG_ERROR:-}" ]] || aloneNginxConfigRecoveredErrorCard
        return 1
    fi
}

# 移除 Nginx 302 配置
removeNginx302() {
    if ! updateAloneNginxConfig removeNginx302FromFile; then
        [[ -n "${ALONE_NGINX_CONFIG_ERROR:-}" ]] || aloneNginxConfigRecoveredErrorCard
        return 1
    fi
}


# 检查 302 重定向响应
checkNginx302() {
    local domain302Status=
    domain302Status=$(curl -sS -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 15 "https://${currentHost}:${currentPort}" 2>/dev/null || true)
    if [[ "${domain302Status}" == "302" ]]; then
        successCard "302重定向设置完毕"
        return 0
    fi
    errorCard "302重定向设置失败，请仔细检查是否和示例相同"
    backupNginxConfig restoreBackup || return 1
    serviceQueueRefresh nginx
    if ! serviceQueueApply; then
        errorCard "Nginx 302 回滚配置重载失败" "请手动检查 Nginx 当前运行配置"
        return 1
    fi
    return 1
}


aloneNginxBackupFile() {
    printf '%s' "${PADM_ALONE_NGINX_BACKUP_FILE:-/etc/padm/alone_backup.conf}"
}

# 备份恢复nginx文件
backupNginxConfig() {
    local backupFile targetFile manualCheckMessage
    backupFile=$(aloneNginxBackupFile)
    backupFile=$(padmResolveManagedAbsolutePath "${backupFile}") || { errorCard "nginx配置备份路径异常"; return 1; }
    targetFile=$(padmResolveManagedAbsolutePath "${nginxConfigPath}alone.conf") || { errorCard "nginx配置路径异常"; return 1; }
    if [[ "$1" == "backup" ]]; then
        if ! backupManagedFileToPath "${targetFile}" "${backupFile}" 644; then
            coreSetManualCheckMessage manualCheckMessage "nginx配置文件备份失败" " ${targetFile}"
            errorCard "${manualCheckMessage}"
            return 1
        fi
        successCard "nginx配置文件备份成功"
        return 0
    fi

    if [[ "$1" == "restoreBackup" ]] && [[ -f "${backupFile}" ]]; then
        if ! restoreManagedFileFromBackup "${backupFile}" "${targetFile}" 644; then
            coreSetPairedFileManualCheckMessage manualCheckMessage "nginx配置文件恢复备份失败" "${targetFile}" "${backupFile}"
            errorCard "${manualCheckMessage}"
            return 1
        fi
        successCard "nginx配置文件恢复备份成功"
        if ! removeManagedFileIfPresent "${backupFile}"; then
            coreSetManualCheckMessage manualCheckMessage "nginx配置备份文件删除失败" " ${backupFile}"
            errorCard "${manualCheckMessage}"
            return 1
        fi
        return 0
    fi
    if [[ "$1" == "restoreBackup" ]]; then
        coreSetPairedFileManualCheckMessage manualCheckMessage "nginx配置恢复备份不存在或不是普通文件" "${targetFile}" "${backupFile}"
        errorCard "${manualCheckMessage}"
        return 1
    fi
    errorCard "不支持的 Nginx 配置备份动作: $1"
    return 1
}
