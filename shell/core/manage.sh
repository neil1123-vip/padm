#!/usr/bin/env bash

vlessEncryptionConfigFile() {
    local xhttpConfig
    xhttpConfig="${PADM_VLESS_XHTTP_CONFIG_FILE:-${PADM_XRAY_CONF_DIR:-/etc/padm/xray/conf}/12_VLESS_XHTTP_inbounds.json}"
    if [[ -f "${xhttpConfig}" ]]; then
        echo "${xhttpConfig}"
    else
        echo "${PADM_VLESS_REALITY_CONFIG_FILE:-${PADM_XRAY_CONF_DIR:-/etc/padm/xray/conf}/07_VLESS_vision_reality_inbounds.json}"
    fi
}

validateVlessEncryptionConfig() {
    local xrayBinary
    local xrayConfigDir
    xrayBinary=$(manageXrayBinaryPath) || return 1
    xrayConfigDir=$(manageXrayConfigDir) || return 1
    "${xrayBinary}" -test -confdir "${xrayConfigDir}" >"$(padmTmpFilePath padm-xray-test.log)" 2>&1
}

manageXrayBinaryPath() {
    if declare -F coreXrayBinaryPath >/dev/null 2>&1; then
        coreXrayBinaryPath
        return
    fi
    printf '%s\n' "${PADM_XRAY_BINARY:-/etc/padm/xray/xray}"
}

manageXrayConfigDir() {
    if declare -F coreXrayConfigDir >/dev/null 2>&1; then
        coreXrayConfigDir
        return
    fi
    if [[ -n "${PADM_XRAY_CONF_DIR:-}" ]]; then
        printf '%s\n' "${PADM_XRAY_CONF_DIR%/}"
        return
    fi
    printf '%s\n' "${PADM_XRAY_DIR:-/etc/padm/xray}/conf"
}

xrayVersionAtLeast() {
    local current=$1
    local required=$2
    current=${current#v}
    required=${required#v}
    [[ "$(printf '%s\n%s\n' "${required}" "${current}" | sort -V | head -n 1)" == "${required}" ]]
}

extractVlessEncField() {
    local field=$1
    sed -n 's/.*"'"${field}"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1
}

vlessEncryptionStateSummary() {
    local stateFile
    local xrayVersion="未安装"
    local encryptionPrefix="none"
    stateFile="${PADM_VLESS_ENCRYPTION_STATE_FILE:-/etc/padm/xray/vless_encryption.json}"
    if coreExecutableFile "$(coreXrayBinaryPath)"; then
        xrayVersion=$("$(coreXrayBinaryPath)" --version | awk 'NR==1 {print $2}')
    fi
    if [[ -f "${stateFile}" ]]; then
        encryptionPrefix=$(jq -r '.encryption // "none" | split(".")[:3] | join(".")' "${stateFile}" 2>/dev/null)
        [[ -z "${encryptionPrefix}" || "${encryptionPrefix}" == "null" ]] && encryptionPrefix=none
        menuLine "当前状态：已启用；Xray=${xrayVersion}；encryption=${encryptionPrefix}..."
    else
        menuLine "当前状态：未启用；Xray=${xrayVersion}；encryption=none"
    fi
}

refreshProtocolSubscriptions() {
    local label=$1 publicSuccess=$2 localSuccess=$3
    readNginxSubscribe || return 1
    if [[ -n "${subscribePort}" || -f "${nginxConfigPath}subscribe.conf" ]]; then
        if ! refreshPublishedSubscriptions >/dev/null; then
            errorCard "刷新 ${label} 公网订阅失败"
            return 1
        fi
        successCard "${publicSuccess}"
    else
        refreshLocalSubscriptions "${label}" "${localSuccess}"
    fi
}

refreshVlessEncryptionSubscriptions() {
    refreshProtocolSubscriptions "VLESS Encryption" "已刷新公网订阅；default/Mihomo 已写入 encryption，sing-box 因上游不支持仍省略" "已刷新本地订阅；default/Mihomo 已写入 encryption，sing-box 因上游不支持仍省略"
}

restoreLocalSubscribeOutputs() {
    local localBase=$1
    local backupDir=$2
    local reason=$3
    local restoreMessage
    local previousSubscribeSalt=
    local restoreAll=${5:-false}
    local restoredMessage="已恢复旧本地订阅"
    local failedLabel="旧本地订阅"
    local restoreStatus=0

    if [[ $# -ge 4 ]]; then
        previousSubscribeSalt=$4
    fi

    if [[ "${restoreAll}" == "true" ]]; then
        restoredMessage="已恢复旧订阅输出"
        failedLabel="旧订阅输出"
        subscriptionSyncRestoreSubscribeOutputBackups "${backupDir}" || restoreStatus=1
    else
        subscriptionSyncRestoreBackupPath "${localBase}" "${backupDir}" local || restoreStatus=1
    fi
    if [[ "${restoreStatus}" -ne 0 ]]; then
        padmForgetCleanupPath "${backupDir}"
        subscriptionSyncSetSingleRestoreResultMessage restoreMessage "${reason}" false "" "${failedLabel}" "备份目录：${backupDir}" || true
        errorCard "${restoreMessage}"
        return 1
    fi
    padmRemoveCleanupPath "${backupDir}"
    if [[ $# -ge 4 ]]; then
        subscribeSalt=${previousSubscribeSalt}
    fi
    subscriptionSyncSetSingleRestoreResultMessage restoreMessage "${reason}" true "${restoredMessage}" "${failedLabel}" "备份目录：${backupDir}"
    errorCard "${restoreMessage}"
    return 1
}

refreshLocalSubscriptions() {
    local featureName=$1
    local successMessage=$2
    local localBase backupDir

    localBase=$(subscribeLocalBaseDir)
    padmCreateTmpRootPath backupDir padm-refresh-local-subscriptions.XXXXXX -d || {
        errorCard "刷新 ${featureName} 本地订阅失败：创建备份目录失败"
        return 1
    }
    if ! subscriptionSyncBackupPath "${localBase}" "${backupDir}" local; then
        padmRemoveCleanupPath "${backupDir}"
        errorCard "刷新 ${featureName} 本地订阅失败：备份旧本地订阅失败"
        return 1
    fi

    if ! cleanDirectoryContent "${localBase}/default" ||
        ! cleanDirectoryContent "${localBase}/clashMeta" ||
        ! cleanDirectoryContent "${localBase}/sing-box"; then
        restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "刷新 ${featureName} 本地订阅失败：清理本地订阅目录失败"
        return 1
    fi
    if ! protocolLinkOutputQuiet=true showAccounts >/dev/null; then
        restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "刷新 ${featureName} 本地订阅失败：重建本地订阅失败"
        return 1
    fi
    padmRemoveCleanupPath "${backupDir}"
    successCard "${successMessage}"
}

restoreVlessEncryptionBackup() {
    local backupFile=$1
    local configFile=$2
    local stateBackupFile=$3
    local stateFile=$4
    local hadStateBackup=$5
    local stateMode=$6
    local reason=$7
    local restoreMessage
    local restoreFailed=false
    if ! restoreManagedFileFromBackup "${backupFile}" "${configFile}" 644; then
        coreSetDualRestoreResultMessage restoreMessage \
            "${reason}" \
            false \
            "VLESS Encryption 配置" \
            " ${configFile} 和 ${backupFile}" \
            true \
            "VLESS Encryption 状态" \
            " ${stateFile} 和 ${stateBackupFile}" || true
        errorCard "${restoreMessage}"
        return 1
    fi
    removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
    if [[ "${hadStateBackup}" == "true" ]]; then
        if ! restoreManagedFileFromBackup "${stateBackupFile}" "${stateFile}" 600; then
            restoreFailed=true
        else
            removeManagedFilesIfPresentIgnoreFailure "${stateBackupFile}"
        fi
    elif [[ "${stateMode}" == "remove" ]]; then
        if ! removeManagedFileIfPresent "${stateFile}"; then
            restoreFailed=true
        fi
    fi
    if [[ "${restoreFailed}" == "true" ]]; then
        coreSetDualRestoreResultMessage restoreMessage \
            "${reason}" \
            true \
            "VLESS Encryption 配置" \
            " ${configFile} 和 ${backupFile}" \
            false \
            "VLESS Encryption 状态" \
            " ${stateFile} 和 ${stateBackupFile}" || true
        errorCard "${restoreMessage}"
        return 1
    fi
}

setVlessRealityEncryption() {
    local mode=$1
    local configFile
    local stateFile
    local backupFile
    local stateBackupFile
    local xrayBinary
    local xrayVersion
    local vlessEncOutput
    local vlessEncOut
    local vlessEncErr
    local configTmpFile
    local stateStageFile
    local encryption
    local decryption
    local hadStateBackup=false
    configFile=$(vlessEncryptionConfigFile)
    stateFile="${PADM_VLESS_ENCRYPTION_STATE_FILE:-/etc/padm/xray/vless_encryption.json}"
    xrayBinary="${PADM_XRAY_BINARY:-/etc/padm/xray/xray}"
    configFile=$(padmRequireSafeAbsolutePath "${configFile}") || { errorCard "VLESS Encryption 配置路径异常"; return 1; }
    stateFile=$(padmRequireSafeAbsolutePath "${stateFile}") || { errorCard "VLESS Encryption 状态路径异常"; return 1; }

    if [[ "${coreInstallType}" != "1" ]]; then
        errorCard "此实验功能仅支持 Xray-core"
        return 1
    fi
    if [[ ! -x "${xrayBinary}" || ! -f "${configFile}" ]]; then
        errorCard "请先安装 Xray Reality Vision 或 Reality XHTTP"
        return 1
    fi

    backupFile="${configFile}.vlessenc.bak"
    stateBackupFile="${stateFile}.bak"
    if ! backupManagedFileToPath "${configFile}" "${backupFile}" 644; then
        local manualCheckMessage
        coreSetManualCheckMessage manualCheckMessage "创建 VLESS Encryption 配置备份失败" " ${configFile}"
        errorCard "${manualCheckMessage}"
        return 1
    fi
    if [[ -f "${stateFile}" ]]; then
        if ! backupManagedFileToPath "${stateFile}" "${stateBackupFile}" 600; then
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
            local manualCheckMessage
            coreSetManualCheckMessage manualCheckMessage "创建 VLESS Encryption 状态备份失败" " ${stateFile}"
            errorCard "${manualCheckMessage}"
            return 1
        fi
        hadStateBackup=true
    else
        if ! removeManagedFileIfPresent "${stateBackupFile}"; then
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
            local manualCheckMessage
            coreSetManualCheckMessage manualCheckMessage "清理 VLESS Encryption 旧状态备份失败" " ${stateBackupFile}"
            errorCard "${manualCheckMessage}"
            return 1
        fi
    fi
    padmCreateTempFileForTarget configTmpFile "${configFile}" vlessenc || {
        if [[ "${hadStateBackup}" == "true" ]]; then
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}" "${stateBackupFile}"
        else
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
        fi
        return 1
    }

    if [[ "${mode}" == "enable" ]]; then
        xrayVersion=$("${xrayBinary}" --version | awk 'NR==1 {print $2}')
        if ! xrayVersionAtLeast "${xrayVersion}" "25.9.5"; then
            errorCard "当前 Xray-core ${xrayVersion} 不支持 vlessenc，请先升级到 v25.9.5 或更高版本"
            padmRemoveCleanupPath "${configTmpFile}"
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}" "${stateBackupFile}"
            return 1
        fi
        padmCreateTmpRootPath vlessEncOut padm-vlessenc.out.XXXXXX || {
            padmRemoveCleanupPath "${configTmpFile}"
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}" "${stateBackupFile}"
            return 1
        }
        padmCreateTmpRootPath vlessEncErr padm-vlessenc.err.XXXXXX || {
            padmRemoveCleanupPath "${vlessEncOut}"
            padmRemoveCleanupPath "${configTmpFile}"
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}" "${stateBackupFile}"
            return 1
        }
        if ! "${xrayBinary}" vlessenc >"${vlessEncOut}" 2>"${vlessEncErr}"; then
            errorCard "xray vlessenc 执行失败，请先确认当前 Xray-core 支持该命令"
            padmRemoveCleanupPath "${vlessEncOut}"
            padmRemoveCleanupPath "${vlessEncErr}"
            padmRemoveCleanupPath "${configTmpFile}"
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}" "${stateBackupFile}"
            return 1
        fi
        vlessEncOutput=$(cat "${vlessEncOut}")
        encryption=$(printf '%s\n' "${vlessEncOutput}" | extractVlessEncField encryption)
        decryption=$(printf '%s\n' "${vlessEncOutput}" | extractVlessEncField decryption)
        padmRemoveCleanupPath "${vlessEncOut}"
        padmRemoveCleanupPath "${vlessEncErr}"
        if [[ -z "${encryption}" || -z "${decryption}" ]]; then
            errorCard "无法解析 xray vlessenc 输出，已取消启用"
            padmRemoveCleanupPath "${configTmpFile}"
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}" "${stateBackupFile}"
            return 1
        fi
        if ! jq --arg decryption "${decryption}" '
            if has("inbounds") and (.inbounds | length) > 1 then
                del(.inbounds[1].settings.fallbacks) | .inbounds[1].settings.decryption = $decryption
            elif .inbounds[0].streamSettings.network == "xhttp" then
                del(.inbounds[0].settings.fallbacks) | .inbounds[0].settings.decryption = $decryption | .inbounds[0].settings.clients |= map(del(.flow))
            else
                del(.inbounds[0].settings.fallbacks) | .inbounds[0].settings.decryption = $decryption | .inbounds[0].settings.clients |= map(.flow = "xtls-rprx-vision")
            end
        ' "${configFile}" >"${configTmpFile}"; then
            errorCard "写入 Xray 配置失败，已取消启用"
            restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" keep "写入 Xray 配置失败" || return 1
            padmRemoveCleanupPath "${configTmpFile}"
            return 1
        fi
        if ! padmCreateTempFileForTarget stateStageFile "${stateFile}" vlessenc-state; then
            errorCard "创建 VLESS Encryption 状态目录失败，已取消启用"
            padmRemoveCleanupPath "${configTmpFile}"
            restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" keep "创建 VLESS Encryption 状态目录失败" || return 1
            return 1
        fi
        if ! jq -n --arg encryption "${encryption}" --arg decryption "${decryption}" '{enabled:true,encryption:$encryption,decryption:$decryption}' >"${stateStageFile}"; then
            errorCard "写入 VLESS Encryption 状态失败，已取消启用"
            padmRemoveCleanupPath "${configTmpFile}"
            padmRemoveCleanupPath "${stateStageFile}"
            restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" keep "写入 VLESS Encryption 状态失败" || return 1
            return 1
        fi
    else
        if ! jq '
            if has("inbounds") and (.inbounds | length) > 1 then
                .inbounds[1].settings.decryption = "none" | del(.inbounds[1].settings.fallbacks)
            elif .inbounds[0].streamSettings.network == "xhttp" then
                .inbounds[0].settings.decryption = "none" | del(.inbounds[0].settings.fallbacks) | .inbounds[0].settings.clients |= map(del(.flow))
            else
                .inbounds[0].settings.decryption = "none" | del(.inbounds[0].settings.fallbacks)
            end
        ' "${configFile}" >"${configTmpFile}"; then
            errorCard "写入 Xray 配置失败，已取消关闭"
            padmRemoveCleanupPath "${configTmpFile}"
            restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" keep "写入 Xray 配置失败" || return 1
            return 1
        fi
    fi

    if ! commitGeneratedJsonFile "${configTmpFile}" "${configFile}"; then
        local commitFailureMessage
        coreSetPairedFileManualCheckMessage commitFailureMessage "提交 VLESS Encryption 配置失败" "${configFile}" "${backupFile}"
        errorCard "${commitFailureMessage}"
        [[ -n "${stateStageFile:-}" ]] && padmRemoveCleanupPath "${stateStageFile}"
        return 1
    fi
    if [[ "${mode}" == "enable" ]]; then
        if ! commitGeneratedJsonFile "${stateStageFile}" "${stateFile}" 600; then
            if ! restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" remove "提交 VLESS Encryption 状态失败"; then
                padmRemoveCleanupPath "${stateStageFile}"
                return 1
            fi
            padmRemoveCleanupPath "${stateStageFile}"
            local restoreMessage
            coreSetSingleRestoreResultMessage restoreMessage "提交 VLESS Encryption 状态失败" true "已恢复旧配置" "旧配置" "${stateBackupFile}"
            errorCard "${restoreMessage}"
            return 1
        fi
        chmod 600 "${stateFile}" 2>/dev/null || true
    else
        if ! removeManagedFileIfPresent "${stateFile}"; then
            if ! restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" keep "删除 VLESS Encryption 状态失败"; then
                return 1
            fi
            local restoreMessage
            coreSetSingleRestoreResultMessage restoreMessage "删除 VLESS Encryption 状态失败" true "已恢复旧配置" "旧配置" "${stateBackupFile}"
            errorCard "${restoreMessage}"
            return 1
        fi
    fi

    if ! validateVlessEncryptionConfig; then
        if ! restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" remove "$(xrayConfigValidationFailureTitle)"; then
            return 1
        fi
        echoContent title "\n┌─ $(xrayConfigValidationFailureTitle) ─────────────────────────────────"
        menuLine "已回滚本次 VLESS Encryption 修改"
        menuLine "排查日志：$(padmTmpFilePath padm-xray-test.log)"
        menuClose
        return 1
    fi
    if ! reloadCore; then
        if ! restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" remove "核心重载失败"; then
            return 1
        fi
        local rollbackMessage
        coreSetRollbackResultMessage rollbackMessage "核心重载失败" "已回滚 VLESS Encryption 修改" reloadCore "恢复旧配置后核心重载仍失败，请检查核心服务日志"
        errorCard "${rollbackMessage}"
        return 1
    fi
    if ! refreshVlessEncryptionSubscriptions; then
        if ! restoreVlessEncryptionBackup "${backupFile}" "${configFile}" "${stateBackupFile}" "${stateFile}" "${hadStateBackup}" remove "刷新 VLESS Encryption 订阅失败"; then
            return 1
        fi
        local refreshRollbackMessage
        coreSetRollbackResultMessage refreshRollbackMessage "刷新 VLESS Encryption 订阅失败" "已恢复旧配置" reloadCore "恢复旧配置后核心重载失败，请检查核心服务日志"
        removeManagedFilesIfPresentIgnoreFailure "${backupFile}" "${stateBackupFile}"
        errorCard "${refreshRollbackMessage}"
        return 1
    fi
    removeManagedFilesIfPresentIgnoreFailure "${backupFile}" "${stateBackupFile}"
    return 0
}

manageVlessEncryptionExperiment() {
    local selectVlessEncryptionMenu confirmVlessEncryption
    while true; do
        readInstallType || return 1
        readInstallProtocolType || return 1
        echoContent title "\n┌─ VLESS Encryption 实验功能 ─────────────────────────"
        menuLine "Reality Vision 可搭配 XTLS Vision，Reality XHTTP 可再搭配 XMUX"
        menuLine "客户端兼容性有限，需 Mihomo v1.19.13 或更新版本，sing-box 暂不支持"
        vlessEncryptionStateSummary
        menuDangerItem 1 "启用 VLESS Encryption" "优先应用于 Reality XHTTP，其次为 Reality Vision"
        menuItem 2 "关闭 VLESS Encryption" "恢复 decryption=none，移除实验订阅参数"
        menuReturnItem 0 "返回高级与危险操作"
        echoContent title "└──────────────────────────────────────────────────"
        menuReadChoice vless_encryption_menu "请选择:" selectVlessEncryptionMenu interactive || return 0
        case "${selectVlessEncryptionMenu}" in
        1)
            warnCard \
                "这是实验功能，可能只有部分客户端可用" \
                "启用后 default VLESS 链接和 Mihomo 订阅会携带 encryption 参数" \
                "需 Mihomo v1.19.13+；sing-box 订阅因上游不支持仍省略"
            autoConfirm vless_encryption_confirm "确认承担兼容性风险并启用 VLESS Encryption？" n confirmVlessEncryption
            if [[ "${confirmVlessEncryption}" == "y" ]]; then
                setVlessRealityEncryption enable && successCard "VLESS Encryption 实验开关已启用" || true
            else
                coreCancelledStatusCard "操作未执行"
            fi
            ;;
        2)
            setVlessRealityEncryption disable && successCard "VLESS Encryption 实验开关已关闭" || true
            ;;
        0)
            return 0
            ;;
        *)
            coreSelectionErrorCard "选择错误"
            ;;
        esac
    done
}

panelCertDomainList() {
    local certGlob=$1
    local domainDepth=$2
    local certFile=
    local domain=
    local count=0

    for certFile in ${certGlob}; do
        [[ -f "${certFile}" ]] || continue
        if [[ "${domainDepth}" == "2" ]]; then
            domain=$(basename "$(dirname "$(dirname "${certFile}")")")
        else
            domain=$(basename "$(dirname "${certFile}")")
        fi
        count=$((count + 1))
        printf '%s:%s\n' "${count}" "${domain}"
    done
}

selectPanelCertDomain() {
    local title=$1
    local certGlob=$2
    local domainDepth=$3
    local certList=
    local selectBTDomain=

    certList=$(panelCertDomainList "${certGlob}" "${domainDepth}")
    [[ -n "${certList}" ]] || return 1
    if [[ -z "${currentHost}" ]]; then
        echoContent title "\n读取${title}配置\n"
        echo "${certList}"
        menuReturnItem 0 "返回"
        while true; do
            selectBTDomain=
            menuReadChoice bt_domain_select "请输入编号选择:" selectBTDomain interactive || return 2
            [[ "${selectBTDomain}" != 0 ]] || return 2
            btDomain=$(awk -F ':' -v selected="${selectBTDomain}" '$1 == selected {print $2; exit}' <<<"${certList}")
            [[ -n "${btDomain}" ]] && return 0
            coreSelectionErrorCard "选择错误"
        done
    else
        selectBTDomain=$(awk -F ':' -v host="${currentHost}" '$2 == host {print $1; exit}' <<<"${certList}")
    fi

    btDomain=$(awk -F ':' -v selected="${selectBTDomain}" '$1 == selected {print $2; exit}' <<<"${certList}")
    [[ -n "${btDomain}" ]]
}

# 检查是否安装宝塔
checkBTPanel() {
    if [[ -n $(pgrep -f "BT-Panel") ]]; then
        if [[ ! -d '/www/server/panel/vhost/cert/' ]]; then
            return 0
        fi
        local panelCertStatus=0
        selectPanelCertDomain "宝塔" '/www/server/panel/vhost/cert/*/fullchain.pem' 1 || panelCertStatus=$?
        case "${panelCertStatus}" in
        0)
            domain=${btDomain}
            if [[ ! -f "/etc/padm/tls/${btDomain}.crt" && ! -f "/etc/padm/tls/${btDomain}.key" ]]; then
                ln -s "/www/server/panel/vhost/cert/${btDomain}/fullchain.pem" "/etc/padm/tls/${btDomain}.crt"
                ln -s "/www/server/panel/vhost/cert/${btDomain}/privkey.pem" "/etc/padm/tls/${btDomain}.key"
            fi

            nginxStaticPath="/www/wwwroot/${btDomain}/html/"
            mkdir -p "/www/wwwroot/${btDomain}/html/"
            if [[ -f "/www/wwwroot/${btDomain}/.user.ini" ]]; then
                chattr -i "/www/wwwroot/${btDomain}/.user.ini"
            fi
            nginxConfigPath="/www/server/panel/vhost/nginx/"
            ;;
        2) return 0 ;;
        *) return 1 ;;
        esac
    fi
}

check1Panel() {
    if [[ -n $(pgrep -f "1panel") ]]; then
        if [[ ! -d '/opt/1panel/apps/openresty/openresty/www/sites/' ]]; then
            return 0
        fi
        local panelCertStatus=0
        selectPanelCertDomain "1Panel" '/opt/1panel/apps/openresty/openresty/www/sites/*/ssl/fullchain.pem' 2 || panelCertStatus=$?
        case "${panelCertStatus}" in
        0)
            domain=${btDomain}
            if [[ ! -f "/etc/padm/tls/${btDomain}.crt" && ! -f "/etc/padm/tls/${btDomain}.key" ]]; then
                ln -s "/opt/1panel/apps/openresty/openresty/www/sites/${btDomain}/ssl/fullchain.pem" "/etc/padm/tls/${btDomain}.crt"
                ln -s "/opt/1panel/apps/openresty/openresty/www/sites/${btDomain}/ssl/privkey.pem" "/etc/padm/tls/${btDomain}.key"
            fi

            nginxStaticPath="/opt/1panel/apps/openresty/openresty/www/sites/${btDomain}/index/"
            ;;
        2) return 0 ;;
        *) return 1 ;;
        esac
    fi
}



cleanCoreInstallDirectory() {
    local targetDir=$1
    local description=$2
    if ! padmIsSafeAbsolutePath "${targetDir}"; then
        errorCard "${description}路径异常，已取消清理"
        return 1
    fi
    cleanDirectoryContent "${targetDir}" || { errorCard "${description}文件清理失败"; return 1; }
}

cleanCoreInstallFiles() {
    local core=$1 binary targetDir defaultDir description file target
    local -a files=() targets=()
    case "${core}" in
    xray)
        binary=$(coreXrayBinaryPath) || return 1
        defaultDir=/etc/padm/xray
        description=Xray
        files=(geosite.dat geoip.dat geo.version geo.reload.pending)
        ;;
    sing-box)
        binary=$(coreSingBoxBinaryPath) || return 1
        defaultDir=/etc/padm/sing-box
        description=sing-box
        files=(libcronet.so)
        ;;
    *) return 1 ;;
    esac
    binary=$(padmRequireSafeAbsolutePath "${binary}") || return 1
    targetDir=$(dirname -- "${binary}")
    # 默认专用目录保留完整清理；自定义二进制不能代表父目录中的其它文件。
    if [[ "${targetDir}" == "${defaultDir}" && ! -L "${targetDir}" ]]; then
        cleanCoreInstallDirectory "${targetDir}" "${description}"
        return $?
    fi
    targets=("${binary}")
    for file in "${files[@]}"; do
        target=$(padmManagedFilePath "${targetDir}" "${file}") || return 1
        targets+=("${target}")
    done
    removeManagedFilesIfPresent "${targets[@]}" || {
        errorCard "${description}受管文件清理失败"
        return 1
    }
}

singBoxProtocolUninstallRollback() {
    if declare -p PADM_SINGBOX_UNINSTALL_ROLLBACK >/dev/null 2>&1; then
        PADM_SINGBOX_UNINSTALL_ROLLBACK[active]=false
    fi
    local backupDir=$1
    local serviceWasRunning=$2
    local serviceWasEnabled=$3
    local restoreRegistration=$4
    local reason=$5
    local rollbackFailed=false

    checkLogBackupRestore "${backupDir}" || rollbackFailed=true
    if [[ "${restoreRegistration}" == "true" ]]; then
        if [[ "${release:-}" == "alpine" ]]; then
            if [[ "${serviceWasEnabled}" == "true" ]] && ! rc-update add sing-box default >/dev/null 2>&1; then
                rollbackFailed=true
            fi
        else
            if ! systemctl daemon-reload >/dev/null 2>&1; then
                rollbackFailed=true
            fi
            if [[ "${serviceWasEnabled}" == "true" ]] && ! systemctl enable sing-box.service >/dev/null 2>&1; then
                rollbackFailed=true
            fi
        fi
    fi
    readInstallType || rollbackFailed=true
    if [[ "${rollbackFailed}" == false && "${serviceWasRunning}" == "true" ]] &&
        ! runCoreServiceActionAllowFailure handleSingBox start; then
        rollbackFailed=true
    fi
    if [[ "${rollbackFailed}" == "true" ]]; then
        padmForgetCleanupPath "${backupDir}"
        errorCard "${reason}，且回滚失败，请检查备份目录: ${backupDir}"
    else
        padmRemoveCleanupPath "${backupDir}"
        errorCard "${reason}，已恢复旧配置和服务状态"
    fi
    return 1
}

singBoxProtocolUninstallRollbackOnExit() {
    [[ "${PADM_SINGBOX_UNINSTALL_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_SINGBOX_UNINSTALL_ROLLBACK[active]=false
    if ! runCoreServiceActionAllowFailure handleSingBox stop; then
        padmForgetCleanupPath "${PADM_SINGBOX_UNINSTALL_ROLLBACK[backup]}"
        errorCard "sing-box 卸载中断后服务停止失败，请检查备份目录: ${PADM_SINGBOX_UNINSTALL_ROLLBACK[backup]}"
        return 1
    fi
    singBoxProtocolUninstallRollback "${PADM_SINGBOX_UNINSTALL_ROLLBACK[backup]}" \
        "${PADM_SINGBOX_UNINSTALL_ROLLBACK[wasRunning]}" "${PADM_SINGBOX_UNINSTALL_ROLLBACK[wasEnabled]}" \
        "${PADM_SINGBOX_UNINSTALL_ROLLBACK[restoreRegistration]}" "sing-box 卸载中断"
}

singBoxRemoveServiceRegistration() {
    local serviceFile
    if [[ "${release:-}" == "alpine" ]]; then
        serviceFile=${PADM_SINGBOX_OPENRC_SERVICE_FILE:-/etc/init.d/sing-box}
        if coreStartupServiceEnabled sing-box && ! rc-update del sing-box default >/dev/null 2>&1; then
            return 1
        fi
        removeManagedFileIfPresent "${serviceFile}" || return 1
    else
        serviceFile=${PADM_SINGBOX_SYSTEMD_SERVICE_FILE:-/etc/systemd/system/sing-box.service}
        if coreStartupServiceEnabled sing-box && ! systemctl disable sing-box.service >/dev/null 2>&1; then
            return 1
        fi
        removeManagedFileIfPresent "${serviceFile}" || return 1
        systemctl daemon-reload >/dev/null 2>&1 || return 1
    fi
}

# 卸载 sing-box
unInstallSingBox() {
    local type=${1:-}
    local protocolFile protocolPort mergedFile serviceFile uninstallBackupDir
    local serviceWasRunning=false
    local serviceWasEnabled=false
    local portHoppingStart= portHoppingEnd=
    local firewallStatus=0 cleanupStatus=0
    local validationLog

    if [[ -z "${singBoxConfigPath}" ]]; then
        if ! runCoreServiceActionAllowFailure handleSingBox stop; then
            errorCard "sing-box 服务停止失败，已取消卸载"
            return 1
        fi
        singBoxRemoveServiceRegistration || {
            errorCard "sing-box 开机自启清理失败，已取消卸载"
            return 1
        }
        cleanCoreInstallFiles sing-box || return 1
        successCard "sing-box 卸载完成"
        return 0
    fi

    if ! padmIsSafeAbsolutePath "${singBoxConfigPath%/}"; then
        errorCard "sing-box 配置路径异常，已取消卸载"
        return 1
    fi
    case "${type}" in
    tuic) protocolFile=09_tuic_inbounds.json ;;
    hysteria2) protocolFile=06_hysteria2_inbounds.json ;;
    *) errorCard "sing-box 协议类型异常，已取消卸载"; return 1 ;;
    esac
    protocolFile=$(padmManagedFilePath "${singBoxConfigPath}" "${protocolFile}") || return 1
    [[ -f "${protocolFile}" ]] || { errorCard "未找到 sing-box ${type} 配置，已取消卸载"; return 1; }
    protocolPort=$(jq -er '.inbounds[0].listen_port | select(type == "number" and . >= 1 and . <= 65535 and floor == .)' "${protocolFile}") || {
        errorCard "sing-box ${type} 端口读取失败，已取消卸载"
        return 1
    }
    validPortNumber "${protocolPort}" || { errorCard "sing-box ${type} 端口异常，已取消卸载"; return 1; }
    mergedFile=$(singBoxMergedConfigFile) || return 1
    if [[ "${release:-}" == "alpine" ]]; then
        serviceFile=${PADM_SINGBOX_OPENRC_SERVICE_FILE:-/etc/init.d/sing-box}
    else
        serviceFile=${PADM_SINGBOX_SYSTEMD_SERVICE_FILE:-/etc/systemd/system/sing-box.service}
    fi
    if singBoxRunning; then
        serviceWasRunning=true
    fi
    if coreStartupServiceEnabled sing-box; then
        serviceWasEnabled=true
    fi
    if declare -F readPortHopping >/dev/null 2>&1; then
        readPortHopping "${type}" "${protocolPort}" >/dev/null 2>&1 || {
            errorCard "sing-box ${type} 端口跳跃读取失败，已取消卸载"
            return 1
        }
        if [[ "${type}" == "hysteria2" ]]; then
            portHoppingStart=${hysteria2PortHoppingStart:-}
            portHoppingEnd=${hysteria2PortHoppingEnd:-}
        else
            portHoppingStart=${tuicPortHoppingStart:-}
            portHoppingEnd=${tuicPortHoppingEnd:-}
        fi
    fi
    checkLogBackupCreate uninstallBackupDir "${protocolFile}" "${mergedFile}" "${serviceFile}" || {
        errorCard "sing-box 卸载备份失败，已取消卸载"
        return 1
    }
    local -A PADM_SINGBOX_UNINSTALL_ROLLBACK=(
        [active]=true [backup]="${uninstallBackupDir}" [wasRunning]="${serviceWasRunning}"
        [wasEnabled]="${serviceWasEnabled}" [restoreRegistration]=false
    )
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback singBoxProtocolUninstallRollbackOnExit
    if [[ "${serviceWasRunning}" == "true" ]] && ! runCoreServiceActionAllowFailure handleSingBox stop; then
        PADM_SINGBOX_UNINSTALL_ROLLBACK[active]=false
        padmRemoveCleanupPath "${uninstallBackupDir}"
        errorCard "sing-box 服务停止失败，已取消卸载"
        return 1
    fi
    if ! removeManagedFileIfPresent "${protocolFile}"; then
        padmRunRollback singBoxProtocolUninstallRollback "${uninstallBackupDir}" "${serviceWasRunning}" "${serviceWasEnabled}" false "sing-box ${type} 配置删除失败"
        return 1
    fi
    if ! removeManagedFileIfPresent "${mergedFile}"; then
        padmRunRollback singBoxProtocolUninstallRollback "${uninstallBackupDir}" "${serviceWasRunning}" "${serviceWasEnabled}" false "sing-box 主配置删除失败"
        return 1
    fi

    readInstallType || {
        padmRunRollback singBoxProtocolUninstallRollback "${uninstallBackupDir}" "${serviceWasRunning}" "${serviceWasEnabled}" false "sing-box 配置状态刷新失败"
        return 1
    }
    if [[ -n "${singBoxConfigPath}" ]]; then
        if coreExecutableFile "$(coreSingBoxBinaryPath)"; then
            validationLog=$(padmTmpFilePath padm-sing-box-uninstall.log)
            if ! singBoxMergeConfigForValidation "$(coreSingBoxBinaryPath)" "${validationLog}" check; then
                padmRunRollback singBoxProtocolUninstallRollback "${uninstallBackupDir}" "${serviceWasRunning}" "${serviceWasEnabled}" false "sing-box 配置校验失败"
                return 1
            fi
        fi
        if [[ "${serviceWasRunning}" == "true" ]] && ! runCoreServiceActionAllowFailure handleSingBox start; then
            padmRunRollback singBoxProtocolUninstallRollback "${uninstallBackupDir}" true "${serviceWasEnabled}" false "sing-box 服务重启失败"
            return 1
        fi
        PADM_SINGBOX_UNINSTALL_ROLLBACK[active]=false
        statusCard "保留配置" "检测到有其他配置，保留 sing-box 核心"
    else
        PADM_SINGBOX_UNINSTALL_ROLLBACK[restoreRegistration]=true
        if ! singBoxRemoveServiceRegistration; then
            padmRunRollback singBoxProtocolUninstallRollback "${uninstallBackupDir}" "${serviceWasRunning}" "${serviceWasEnabled}" true "sing-box 开机自启清理失败"
            return 1
        fi
        # 核心清理不可回滚，中断或失败时仍需留下备份供手动检查。
        padmForgetCleanupPath "${uninstallBackupDir}"
        PADM_SINGBOX_UNINSTALL_ROLLBACK[active]=false
        if ! cleanCoreInstallFiles sing-box; then
            errorCard "sing-box 核心清理失败，请检查备份目录: ${uninstallBackupDir}"
            cleanupStatus=1
        fi
    fi
    [[ "${cleanupStatus}" != "0" ]] || padmRemoveCleanupPath "${uninstallBackupDir}"

    if [[ "${type}" == hysteria2 ]] && ! corePortSyncHysteriaAliases "${protocolPort}"; then
        errorCard "Hysteria2 已卸载，但 UDP 入口清理失败，请检查入口配置和防火墙"
        cleanupStatus=1
    fi

    while [[ -n "${portHoppingStart}" && -n "${portHoppingEnd}" ]] ||
        padmFirewalldForwardStateKeyForTarget "${protocolPort}" >/dev/null 2>&1 ||
        padmIptablesForwardStateKeyForTarget "${type}" "${protocolPort}" >/dev/null 2>&1; do
        if ! deletePortHoppingRules "${type}" "${portHoppingStart}" "${portHoppingEnd}" "${protocolPort}"; then
            firewallStatus=1
            break
        fi
        portHoppingStart= portHoppingEnd=
    done
    denyPort "${protocolPort}" || firewallStatus=1
    denyPort "${protocolPort}" udp || firewallStatus=1
    if [[ "${firewallStatus}" != "0" ]]; then
        errorCard "sing-box ${type} 已卸载，但防火墙规则回收失败，请检查防火墙状态"
    fi
    if ! refreshManagedProtocolSubscriptions "sing-box ${type}"; then
        errorCard "sing-box ${type} 已卸载，但订阅刷新失败，请手动刷新订阅"
        return 1
    fi
    [[ "${firewallStatus}" == "0" && "${cleanupStatus}" == "0" ]] || return 1
    successCard "删除sing-box ${type}配置成功"
}


# 清理核心安装残留
cleanUp() {
    if [[ "$1" == "xrayDel" ]]; then
        runCoreServiceActionAllowFailure handleXray stop || { errorCard "Xray 服务停止失败，已取消清理旧核心"; return 1; }
        cleanCoreInstallFiles xray || return 1
    elif [[ "$1" == "singBoxDel" ]]; then
        runCoreServiceActionAllowFailure handleSingBox stop || { errorCard "sing-box 服务停止失败，已取消清理旧核心"; return 1; }
        removeManagedFileIfPresent "$(singBoxMergedConfigFile)" || { errorCard "sing-box 主配置清理失败"; return 1; }
        cleanDirectoryContent "$(singBoxConfigShardDir)" || { errorCard "sing-box 分片配置清理失败"; return 1; }
    fi
}

# 传统 TLS fallback 维护
manageTraditionalTlsFallback() {
    if [[ "${coreInstallType}" == "2" ]]; then
        errorCard "此功能仅支持 Xray-core 内核"
        return 1
    fi

    progressCard "$1" "传统 TLS fallback 维护"

    if [[ -z "${coreInstallType}" ]] || ! traditionalTlsFallbackAvailable; then
        errorCard "请先安装有效的 Xray-core 传统 TLS fallback 入口"
        return 1
    fi

    local selectTraditionalTlsMenu=
    while true; do
        echoContent title "\n┌─ 传统 TLS fallback 维护 ───────────────────────────"
        menuMutedLine "适用于传统 TLS fallback、WS、gRPC 与 Trojan 兼容维护"
        menuRecommendedItem 1 "重建 fallback 配置" "在 alone.conf 缺失或不完整时修复 Nginx 配置"
        menuItem 2 "更换静态站点" "更换本机 Nginx fallback 页面"
        menuItem 3 "302 重定向管理" "添加或移除 fallback 根路由重定向"
        menuItem 4 "ALPN 诊断" "检查 h2 fallback、ALPN 与 Nginx 承接层是否匹配"
        menuRecommendedItem 5 "修复为推荐 ALPN" "存在 h2 fallback 时设置 h2,http/1.1"
        menuItem 6 "手动设置 ALPN" "兼容排障时手动调整 ALPN 顺序"
        menuReturnItem 0 "返回站点与证书"
        menuClose
        selectTraditionalTlsMenu=
        menuReadChoice traditional_tls_menu "请选择:" selectTraditionalTlsMenu interactive || return 0

        case "${selectTraditionalTlsMenu}" in
        1) ensureTraditionalTlsFallbackNginxConfig || true ;;
        2) manageTraditionalTlsStaticSite || true ;;
        3) manageTraditionalTlsRedirect || true ;;
        4) diagnoseTraditionalTlsAlpn || true ;;
        5) repairTraditionalTlsAlpn || true ;;
        6) setTraditionalTlsAlpnManual || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

traditionalTlsFallbackConfigFile() {
    echo "${configPath:-/etc/padm/xray/conf/}02_VLESS_TCP_inbounds.json"
}

traditionalTlsFallbackAvailable() {
    local configFile
    configFile=$(traditionalTlsFallbackConfigFile)
    configFile=$(padmRequireSafeAbsolutePath "${configFile}") || return 1
    [[ -f "${configFile}" && ! -L "${configFile}" ]] &&
        jq -e '.inbounds[0] |
          (.protocol == "vless" or .protocol == "trojan") and
          .streamSettings.security == "tls" and
          (.settings.fallbacks | type == "array" and length > 0)
        ' "${configFile}" >/dev/null 2>&1
}

traditionalTlsHasH2Fallback() {
    local configFile
    configFile=$(traditionalTlsFallbackConfigFile)
    [[ -f "${configFile}" ]] && jq -e '.inbounds[0].settings.fallbacks[]? | select(.alpn == "h2")' "${configFile}" >/dev/null 2>&1
}

traditionalTlsAlpnTestLog() {
    padmTmpFilePath padm-alpn-xray-test.log
}

restoreTraditionalTlsAlpnBackup() {
    local backupFile=$1
    local configFile=$2
    local reason=$3
    local restoreMessage
    if restoreManagedFileFromBackup "${backupFile}" "${configFile}" 644; then
        removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
        return 0
    fi
    coreSetSingleRestoreResultMessage restoreMessage "${reason}" false "已恢复旧配置" "旧配置" " ${configFile} 和 ${backupFile}" || true
    errorCard "${restoreMessage}"
    return 1
}

traditionalTlsCurrentAlpn() {
    local configFile
    configFile=$(traditionalTlsFallbackConfigFile)
    if [[ -f "${configFile}" ]]; then
        jq -r '.inbounds[0].streamSettings.tlsSettings.alpn // [] | join(",")' "${configFile}"
    fi
}

manageTraditionalTlsStaticSite() {
    local selectInstallNginxBlogType= sourceDirectory= siteTitle=
    while true; do
        echoContent title "\n┌─ 本地静态站点 ─────────────────────────────────────"
        menuLine "站点目录：${nginxStaticPath}（Nginx 或原生 Hysteria2 file://）"
        menuLine "更换前请备份当前站点"
        menuRecommendedItem import "导入自有网站" "复制静态目录，保留源文件"
        menuItem notes "笔记布局起点" "示例文章、阅读记录和完整内页"
        menuItem photos "摄影布局起点" "示例照片、观察笔记和图集内页"
        menuItem docs "文档布局起点" "示例目录、入门和配置文档"
        menuReturnItem 0 "返回"
        menuClose
        selectInstallNginxBlogType=
        menuReadChoice nginx_blog_menu "请选择操作（回车或 0 返回）：" selectInstallNginxBlogType interactive || return 0

        if [[ "${selectInstallNginxBlogType}" == import ]]; then
            sourceDirectory=
            autoRead nginx_site_source "请输入自有静态目录的绝对路径，例如 /srv/my-site:" sourceDirectory || continue
            if [[ "${sourceDirectory}" != /* ]]; then
                errorCard "请输入独立静态目录的绝对路径"
                continue
            fi
            if installNginxStaticTemplate "${sourceDirectory}" true; then
                successCard "自有网站导入成功，源文件与卸载时的网页均保留"
            fi
        elif [[ "${selectInstallNginxBlogType}" =~ ^(notes|photos|docs)$ ]]; then
            siteTitle=
            autoRead nginx_site_title "请输入站名[2-60 个字符，回车保持已有站名或默认值]:" siteTitle || continue
            if installNginxStaticTemplate "${selectInstallNginxBlogType}" true "${siteTitle}"; then
                successCard "本地站点更新成功"
            fi
        elif [[ "${selectInstallNginxBlogType}" == "0" ]]; then
            return 0
        else
            coreSelectionErrorCard "选择错误"
        fi
    done
}

manageTraditionalTlsRedirect() {
    local redirectStatus='' redirectDomain=''
    while true; do
        echoContent title "\n┌─ 302 重定向管理 ───────────────────────────────────"
        menuLine "启用后，站点首页会跳转。删除重定向可恢复静态首页。"
        menuItem 1 "添加重定向" "设置跳转地址"
        menuItem 2 "删除重定向"
        menuReturnItem 0 "返回传统 TLS fallback 维护"
        menuClose
        redirectStatus=
        menuReadChoice nginx_redirect_menu "请选择:" redirectStatus interactive || return 0

        if [[ "${redirectStatus}" == "1" ]]; then
            redirectDomain=
            autoRead redirect_domain "请输入要重定向的域名,例如 https://www.baidu.com:" redirectDomain || return 1
            if ! padmIsSafeNginxRedirectTarget "${redirectDomain}"; then
                errorCard "Nginx 302 重定向目标不合法，仅支持不含空白、引号、反斜杠或变量的 http/https URL"
                return 1
            fi
            [[ -f "${nginxConfigPath}alone.conf" ]] || ensureTraditionalTlsFallbackNginxConfig || return 1
            backupNginxConfig backup || return 1
            if ! removeNginx302 || ! addNginx302 "${redirectDomain}"; then
                backupNginxConfig restoreBackup
                return 1
            fi
            serviceQueueRefresh nginx
            if ! serviceQueueApply; then
                backupNginxConfig restoreBackup || return 1
                serviceQueueRefresh nginx
                serviceQueueApply || return 1
                return 1
            fi
            if ! checkNginx302; then
                return 1
            fi
        elif [[ "${redirectStatus}" == "2" ]]; then
            [[ -f "${nginxConfigPath}alone.conf" ]] || ensureTraditionalTlsFallbackNginxConfig || return 1
            backupNginxConfig backup || return 1
            removeNginx302 || return 1
            serviceQueueRefresh nginx
            if ! serviceQueueApply; then
                backupNginxConfig restoreBackup || return 1
                serviceQueueRefresh nginx
                serviceQueueApply || return 1
                return 1
            fi
            successCard "移除302重定向成功"
        elif [[ "${redirectStatus}" == "0" ]]; then
            return 0
        else
            coreSelectionErrorCard "选择错误"
        fi
    done
}

diagnoseTraditionalTlsAlpn() {
    local configFile currentAlpn hasH2Fallback nginxH2Status nginxFallbackStatus
    configFile=$(traditionalTlsFallbackConfigFile)
    if [[ ! -f "${configFile}" ]]; then
        statusCard "ALPN 诊断" "未检测到传统 TLS fallback 入站配置"
        return 0
    fi

    currentAlpn=$(traditionalTlsCurrentAlpn)
    if traditionalTlsHasH2Fallback; then
        hasH2Fallback="是"
    else
        hasH2Fallback="否"
    fi
    if [[ -f "${nginxConfigPath}alone.conf" ]] && grep -q "127.0.0.1:31302" "${nginxConfigPath}alone.conf"; then
        nginxH2Status="存在"
    else
        nginxH2Status="未检测到"
    fi
    if [[ -f "${nginxConfigPath}alone.conf" ]]; then
        nginxFallbackStatus="已检测到"
    else
        nginxFallbackStatus="缺失"
    fi

    echoContent title "\n┌─ 传统 TLS ALPN 诊断 ───────────────────────────────"
    menuLine "配置文件：${configFile}"
    menuLine "当前 ALPN：${currentAlpn:-未设置}"
    menuLine "h2 fallback：${hasH2Fallback}"
    menuLine "Nginx fallback：${nginxFallbackStatus}"
    menuLine "Nginx h2 fallback：${nginxH2Status}"
    if [[ "${nginxFallbackStatus}" == "缺失" ]]; then
        menuLine "建议：先执行“重建 fallback 配置”恢复 alone.conf"
    elif [[ "${hasH2Fallback}" == "是" && "${currentAlpn}" != "h2,http/1.1" ]]; then
        menuLine "建议：修复为 h2,http/1.1"
    elif [[ "${hasH2Fallback}" == "是" ]]; then
        menuLine "结论：当前 ALPN 已符合 h2 fallback 推荐顺序"
    else
        menuLine "结论：未发现 h2 fallback，不需要调整 ALPN 顺序"
    fi
    menuClose
}

applyTraditionalTlsAlpn() {
    local alpnJson=$1
    local configFile backupFile tmpFile xrayBinary xrayConfigDir
    configFile=$(traditionalTlsFallbackConfigFile)
    configFile=$(padmRequireSafeAbsolutePath "${configFile}") || { errorCard "传统 TLS fallback 配置路径异常"; return 1; }
    backupFile="${configFile}.alpn.bak"
    if [[ -e "${backupFile}" || -L "${backupFile}" ]]; then
        errorCard "上次 ALPN 配置备份仍未处理，已取消修改" "请先检查 ${configFile} 和 ${backupFile}"
        return 1
    fi
    if [[ ! -f "${configFile}" ]]; then
        errorCard "未检测到传统 TLS fallback 入站配置"
        return 1
    fi
    xrayBinary=$(manageXrayBinaryPath)
    xrayConfigDir=$(manageXrayConfigDir)
    if ! coreExecutableFile "${xrayBinary}"; then
        errorCard "Xray 核心工具缺失或不可执行，无法验证 ALPN 配置"
        return 1
    fi
    backupManagedFileToPath "${configFile}" "${backupFile}" 644 || return 1
    padmCreateTempFileForTarget tmpFile "${configFile}" alpn || {
        removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
        return 1
    }
    if ! jq --argjson alpn "${alpnJson}" '.inbounds[0].streamSettings.tlsSettings.alpn = $alpn' "${configFile}" >"${tmpFile}"; then
        padmRemoveCleanupPath "${tmpFile}"
        removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
        errorCard "写入 ALPN 配置失败"
        return 1
    fi
    if ! commitGeneratedJsonFile "${tmpFile}" "${configFile}"; then
        padmRemoveCleanupPath "${tmpFile}"
        removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
        errorCard "写入 ALPN 配置失败"
        return 1
    fi
    if ! "${xrayBinary}" -test -confdir "${xrayConfigDir}" >"$(traditionalTlsAlpnTestLog)" 2>&1; then
        if ! restoreTraditionalTlsAlpnBackup "${backupFile}" "${configFile}" "$(xrayConfigValidationFailureTitle)"; then
            return 1
        fi
        echoContent title "\n┌─ $(xrayConfigValidationFailureTitle) ─────────────────────────────────"
        menuLine "已回滚本次 ALPN 修改"
        menuLine "排查日志：$(traditionalTlsAlpnTestLog)"
        menuClose
        return 1
    fi
    if ! reloadCore; then
        if ! restoreTraditionalTlsAlpnBackup "${backupFile}" "${configFile}" "核心重载失败"; then
            return 1
        fi
        local rollbackMessage
        coreSetRollbackResultMessage rollbackMessage "核心重载失败" "已回滚 ALPN 修改" reloadCore "恢复旧配置后核心重载仍失败，请检查核心服务日志"
        errorCard "${rollbackMessage}"
        return 1
    fi
    removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
    successCard "ALPN 配置已更新"
}

repairTraditionalTlsAlpn() {
    if traditionalTlsHasH2Fallback; then
        applyTraditionalTlsAlpn '["h2","http/1.1"]'
    else
        statusCard "ALPN 修复" "未发现 h2 fallback，不需要自动调整"
    fi
}

setTraditionalTlsAlpnManual() {
    local selectAlpnManual=
    while true; do
        echoContent title "\n┌─ 手动设置 ALPN ────────────────────────────────────"
        menuLine "仅用于传统 TLS fallback 兼容排障"
        menuRecommendedItem 1 "h2,http/1.1" "推荐用于存在 h2 fallback/gRPC 的场景"
        menuItem 2 "http/1.1,h2" "旧客户端兼容排障"
        menuItem 3 "http/1.1" "仅 HTTP/1.1"
        menuReturnItem 0 "返回传统 TLS fallback 维护"
        menuClose
        selectAlpnManual=
        menuReadChoice traditional_tls_alpn_manual "请选择:" selectAlpnManual interactive || return 0
        case "${selectAlpnManual}" in
        1) applyTraditionalTlsAlpn '["h2","http/1.1"]' || true ;;
        2) applyTraditionalTlsAlpn '["http/1.1","h2"]' || true ;;
        3) applyTraditionalTlsAlpn '["http/1.1"]' || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}



# 入口端口管理
corePortParseList() {
    local input=$1 item seen=,
    local -a items=()
    IFS=',' read -r -a items <<<"${input}"
    for item in "${items[@]}"; do
        item="${item#"${item%%[![:space:]]*}"}"
        item="${item%"${item##*[![:space:]]}"}"
        [[ -z "${item}" ]] && continue
        validPortNumber "${item}" || return 1
        item=$((10#${item}))
        if [[ "${seen}" != *",${item},"* ]]; then
            seen="${seen}${item},"
            printf '%s\n' "${item}"
        fi
    done
    [[ "${seen}" != , ]]
}

corePortSafeConfigDir() {
    [[ -n "${configPath:-}" ]] || return 1
    padmIsSafeAbsolutePath "${configPath%/}" || return 1
    printf '%s\n' "${configPath%/}/"
}

corePortManagedFilesByPattern() (
    local pattern=$1
    local configDir
    configDir=$(corePortSafeConfigDir) || return 1
    [[ -d "${configDir}" ]] || return 0
    set -o pipefail
    find "${configDir}" -maxdepth 1 -type f -name "${pattern}" -print | LC_ALL=C sort
)

corePortManagedFilePath() {
    local fileName=$1
    local configDir
    configDir=$(corePortSafeConfigDir) || return 1
    padmManagedFilePath "${configDir}" "${fileName}"
}

corePortListExtra() {
    local file base port defaultMark files count=0
    files=$(corePortManagedFilesByPattern '02_dokodemodoor_inbounds_*.json') || return 1
    while IFS= read -r file; do
        base=${file##*/}
        if [[ "${base}" =~ ^02_dokodemodoor_inbounds_([0-9]+)(_default)?\.json$ ]]; then
            port=${BASH_REMATCH[1]}
            defaultMark=
            [[ -n "${BASH_REMATCH[2]}" ]] && defaultMark=" 默认"
            count=$((count + 1))
            printf '%s:%s%s\n' "${count}" "${port}" "${defaultMark}"
        fi
    done <<<"${files}"
}

corePortResolveByIndex() {
    local index=$1 entries currentIndex value
    entries=$(corePortListExtra) || return 1
    while IFS=: read -r currentIndex value; do
        if [[ "${currentIndex}" == "${index}" ]]; then
            printf '%s\n' "${value%% *}"
            return 0
        fi
    done <<<"${entries}"
}

corePortDefaultFile() {
    local files aliasPort
    files=$(corePortManagedFilesByPattern '02_dokodemodoor_inbounds_*_default.json') || return 1
    [[ "${files}" != *$'\n'* ]] || return 1
    [[ -n "${files}" ]] || return 0
    [[ "${files##*/}" =~ ^02_dokodemodoor_inbounds_([0-9]+)_default\.json$ ]] || return 1
    aliasPort=${BASH_REMATCH[1]}
    validPortNumber "${aliasPort}" || return 1
    jq -se --arg tag "dokodemo-door-newPort-${aliasPort}" --argjson port "$((10#${aliasPort}))" '
        if length != 1 then false else .[0] end |
        select(.inbounds | type == "array" and length == 1) | .inbounds[0] |
        .protocol == "dokodemo-door" and .settings.network == "tcp" and
        .settings.address == "127.0.0.1" and .tag == $tag and .port == $port and
        (.settings.port | type == "number" and . >= 1 and . <= 65535 and floor == .)
    ' "${files}" >/dev/null || return 1
    printf '%s\n' "${files}"
}

corePortForwardTarget() {
    local protocolId file port defaultFile defaultTarget= ports=,
    # 传统 TLS 取前端监听，不能取 WS/gRPC/Trojan fallback 的内部端口。
    for protocolId in 27 28 1 26 2 32; do
        file=$(corePortManagedFilePath "$(protocolCapabilityMeta "${protocolId}" config_file)") || return 1
        [[ -f "${file}" ]] || continue
        if [[ "${protocolId}" == 32 ]]; then
            # 额外入口必须转发到 Nginx 的 TLS 监听，不能直达明文 Xray 后端。
            port=$(readXhttpTlsEntry "${file}" && printf '%s' "${currentPort}") || return 1
        else
            port=$(jq -r '.inbounds[0].port // empty' "${file}") || return 1
        fi
        validPortNumber "${port}" || return 1
        port=$((10#${port}))
        [[ "${ports}" == *",${port},"* ]] || ports+="${port},"
    done
    defaultFile=$(corePortDefaultFile) || return 1
    if [[ -n "${defaultFile}" ]]; then
        defaultTarget=$(jq -r '.inbounds[0].settings.port // empty' "${defaultFile}") || return 1
        validPortNumber "${defaultTarget}" || return 1
        defaultTarget=$((10#${defaultTarget}))
        [[ "${ports}" == *",${defaultTarget},"* ]] || return 1
        printf '%s\n' "${defaultTarget}"
    else
        ports=${ports#,}
        ports=${ports%,}
        validPortNumber "${ports}" || return 1
        printf '%s\n' "${ports}"
    fi
}

corePortValidateAddition() {
    local ports=$1 defaultPort=$2 targetPort=$3 port
    validPortNumber "${targetPort}" || return 1
    [[ -n "${ports}" ]] || return 1
    while IFS= read -r port; do
        validPortNumber "${port}" || return 1
        ((10#${port} != 10#${targetPort})) || return 1
    done <<<"${ports}"
    [[ -n "${defaultPort}" ]] || return 0
    validPortNumber "${defaultPort}" || return 1
    defaultPort=$((10#${defaultPort}))
    ((defaultPort == 10#${targetPort})) || [[ $'\n'${ports}$'\n' == *$'\n'${defaultPort}$'\n'* ]]
}

corePortSubscriptionPort() {
    local targetPort=$1 fallbackPort=${2:-$1} defaultFile forwardedPort entryPort values
    defaultFile=$(corePortDefaultFile) || return 1
    if [[ -n "${defaultFile}" ]]; then
        values=$(jq -r '.inbounds[0] | [(.settings.port // ""), (.port // "")] | map(tostring) | @tsv' "${defaultFile}" 2>/dev/null) || return 1
        IFS=$'\t' read -r forwardedPort entryPort <<<"${values}"
        if [[ "${values}" != *$'\n'* ]] &&
            validPortNumber "${forwardedPort}" && validPortNumber "${entryPort}" &&
            [[ "${forwardedPort}" == "${targetPort}" ]]; then
            fallbackPort=${entryPort}
        fi
    fi
    printf '%s\n' "${fallbackPort}"
}

corePortRemove() {
    local port=$1
    local status=0
    local targetFile
    targetFile=$(corePortManagedFilePath "02_dokodemodoor_inbounds_${port}.json") || return 1
    removeManagedFileIfPresent "${targetFile}" || status=1
    targetFile=$(corePortManagedFilePath "02_dokodemodoor_inbounds_${port}_default.json") || return 1
    removeManagedFileIfPresent "${targetFile}" || status=1
    targetFile=$(corePortManagedFilePath "02_dokodemodoor_inbounds_hysteria_${port}.json") || return 1
    removeManagedFileIfPresent "${targetFile}" || status=1
    return "${status}"
}

# 只同步本工具生成且指向旧 Hy2 后端的 UDP 别名，保留同端口 TCP 入口。
corePortSyncHysteriaAliases() {
    local oldPort=$1 newPort=${2:-} files file aliasPort matches= matched status=0
    [[ "${coreInstallType:-}" == 1 ]] || return 0
    validPortNumber "${oldPort}" || return 1
    if [[ -n "${newPort}" ]]; then
        validPortNumber "${newPort}" || return 1
        ((10#${oldPort} != 10#${newPort})) || return 0
    fi
    files=$(corePortManagedFilesByPattern '02_dokodemodoor_inbounds_hysteria_*.json') || return 1
    while IFS= read -r file; do
        [[ "${file##*/}" =~ ^02_dokodemodoor_inbounds_hysteria_([0-9]+)\.json$ ]] || continue
        aliasPort=${BASH_REMATCH[1]}
        validPortNumber "${aliasPort}" || return 1
        matched=$(jq -sr --arg tag "dokodemo-door-newPort-hysteria-${aliasPort}" \
            --argjson port "$((10#${aliasPort}))" --argjson target "$((10#${oldPort}))" '
            if length != 1 then error("invalid alias") else .[0] end |
            if (.inbounds | type == "array" and length == 1) then .inbounds[0] else {} end |
            if .protocol == "dokodemo-door" and .settings.network == "udp" and
                .settings.address == "127.0.0.1" and .tag == $tag and
                .port == $port and .settings.port == $target then "true" else "" end
        ' "${file}") || return 1
        [[ "${matched}" == true ]] && matches+="${file}"$'\n'
    done <<<"${files}"
    [[ -n "${matches}" ]] || return 0
    corePortApplyReloadTransaction corePortUpdateHysteriaAliasFiles "${matches}" "${newPort}" || return 1
    [[ -z "${newPort}" ]] || return 0
    while IFS= read -r file; do
        [[ "${file##*/}" =~ ^02_dokodemodoor_inbounds_hysteria_([0-9]+)\.json$ ]] || continue
        denyPort "${BASH_REMATCH[1]}" udp || status=1
    done <<<"${matches}"
    return "${status}"
}

corePortUpdateHysteriaAliasFiles() {
    local files=$1 newPort=$2 file stagedFile
    while IFS= read -r file; do
        [[ -n "${file}" ]] || continue
        if [[ -z "${newPort}" ]]; then
            removeManagedFileIfPresent "${file}" || return 1
            continue
        fi
        padmCreateTempFileForTarget stagedFile "${file}" retarget || return 1
        if ! jq --argjson port "$((10#${newPort}))" '.inbounds[0].settings.port = $port' "${file}" >"${stagedFile}" ||
            ! commitGeneratedJsonFile "${stagedFile}" "${file}"; then
            padmRemoveCleanupPath "${stagedFile}"
            return 1
        fi
    done <<<"${files}"
}

# 分流改变后端端口时同步受管 TCP 别名，不改 UDP 跳跃和其它分片。
corePortRetargetFiles() {
    local oldPort=$1 newPort=$2 files file targetPort stagedFile
    validPortNumber "${oldPort}" && validPortNumber "${newPort}" || return 1
    ((10#${oldPort} != 10#${newPort})) || return 0
    files=$(corePortManagedFilesByPattern '02_dokodemodoor_inbounds_[0-9]*.json') || return 1
    while IFS= read -r file; do
        [[ "${file##*/}" =~ ^02_dokodemodoor_inbounds_([0-9]+)(_default)?\.json$ ]] || continue
        targetPort=$(jq -sr --arg tag "dokodemo-door-newPort-${BASH_REMATCH[1]}" '
            if length != 1 then error("invalid alias") else .[0].inbounds[0] end |
            if .protocol == "dokodemo-door" and .settings.network == "tcp" and
                .settings.address == "127.0.0.1" and .tag == $tag then .settings.port else "" end
        ' "${file}") || return 1
        [[ -n "${targetPort}" ]] || continue
        validPortNumber "${targetPort}" || return 1
        ((10#${targetPort} == 10#${oldPort})) || continue
        padmCreateTempFileForTarget stagedFile "${file}" retarget || return 1
        if ! jq --argjson port "$((10#${newPort}))" '.inbounds[0].settings.port = $port' "${file}" >"${stagedFile}" ||
            ! commitGeneratedJsonFile "${stagedFile}" "${file}"; then
            padmRemoveCleanupPath "${stagedFile}"
            return 1
        fi
    done <<<"${files}"
}

corePortBackupFiles() {
    local backupDir=$1
    local file base files
    local -a manifestArgs=()
    files=$(corePortManagedFilesByPattern '02_dokodemodoor_inbounds_*.json') || return 1
    while IFS= read -r file; do
        [[ -n "${file}" ]] || continue
        base=${file##*/}
        manifestArgs+=("${base}" "${file}")
    done <<<"${files}"
    padmWriteManagedFileBackupManifest "${backupDir}" "${manifestArgs[@]}"
}

corePortRollbackFiles() {
    local backupDir=$1
    local configDir manifest backupPath targetPath state base file files status=0
    local -A seenTargets=()
    configDir=$(corePortSafeConfigDir) || return 1
    backupDir=$(padmRequireSafeAbsolutePath "${backupDir}") || return 1
    backupDir=${backupDir%/}
    [[ -d "${backupDir}" && ! -L "${backupDir}" ]] || return 1
    manifest="${backupDir}/manifest"
    [[ -f "${manifest}" && ! -L "${manifest}" ]] || return 1

    # 完整校验备份后才恢复，缺失备份不能被当成原本不存在的配置。
    while IFS=$'\t' read -r backupPath targetPath state ||
        [[ -n "${backupPath}${targetPath}${state}" ]]; do
        [[ -n "${targetPath}" && ( "${state}" == file || "${state}" == missing ) ]] || return 1
        targetPath=$(padmRequireSafeAbsolutePath "${targetPath}") || return 1
        base=${targetPath##*/}
        [[ "${targetPath}" == "${configDir}${base}" &&
            "${base}" == 02_dokodemodoor_inbounds_*.json ]] || return 1
        padmCommitTargetIsFileLike "${targetPath}" || return 1
        [[ -z "${seenTargets[${base}]+x}" ]] || return 1
        seenTargets["${base}"]=${state}
        if [[ "${state}" == file ]]; then
            [[ -n "${backupPath}" ]] || return 1
            backupPath=$(padmResolvePathWithinRoot "${backupDir}" "${backupPath}") || return 1
            [[ "${backupPath}" == "${backupDir}/${base}" &&
                -f "${backupPath}" && ! -L "${backupPath}" ]] || return 1
        else
            [[ "${backupPath}" == "-" ]] || return 1
        fi
    done <"${manifest}"

    for file in "${backupDir}"/*.json; do
        [[ -e "${file}" || -L "${file}" ]] || continue
        [[ -f "${file}" && ! -L "${file}" ]] || return 1
        base=${file##*/}
        [[ "${seenTargets[${base}]:-}" == file ]] || return 1
    done

    padmRestoreManagedFileBackupManifest "${backupDir}" || return 1
    files=$(corePortManagedFilesByPattern '02_dokodemodoor_inbounds_*.json') || return 1
    while IFS= read -r file; do
        [[ -n "${file}" ]] || continue
        base=${file##*/}
        [[ -n "${seenTargets[${base}]+x}" ]] || removeManagedFileIfPresent "${file}" || status=1
    done <<<"${files}"
    return "${status}"
}

corePortReportBackupFailure() {
    local backupDir=$1
    padmRemoveCleanupPath "${backupDir}"
    errorCard "入口端口配置备份失败"
}

corePortReportRollbackFailure() {
    local backupDir=$1
    local rollbackMessage
    padmForgetCleanupPath "${backupDir}"
    coreSetRollbackFailureMessage rollbackMessage "入口端口配置回滚失败" "${backupDir}" ""
    errorCard "${rollbackMessage}"
}

corePortValidateFiles() {
    local file files
    files=$(corePortManagedFilesByPattern '02_dokodemodoor_inbounds_*.json') || return 1
    while IFS= read -r file; do
        [[ -n "${file}" ]] || continue
        jq empty "${file}" >/dev/null || return 1
    done <<<"${files}"
}

corePortWriteAddFiles() {
    local ports=$1
    local defaultPort=$2
    local settingsPort=$3
    local configDir
    local port fileName hysteriaFileName defaultFile previousEntryFile
    corePortValidateAddition "${ports}" "${defaultPort}" "${settingsPort}" || return 1
    configDir=$(corePortSafeConfigDir) || return 1
    defaultFile=$(corePortDefaultFile) || return 1
    if [[ -n "${defaultPort}" ]]; then
        defaultPort=$((10#${defaultPort}))
        if [[ -n "${defaultFile}" ]]; then
            previousEntryFile="${defaultFile%_default.json}.json"
            [[ ! -e "${previousEntryFile}" && ! -L "${previousEntryFile}" ]] || return 1
            commitGeneratedFile "${defaultFile}" "${previousEntryFile}" 644 || return 1
        fi
    elif [[ -n "${defaultFile}" ]]; then
        defaultPort=$(jq -r '.inbounds[0].port // empty' "${defaultFile}") || return 1
        validPortNumber "${defaultPort}" || return 1
    fi
    while read -r port; do
        corePortRemove "${port}" || return 1
        if [[ -n "${defaultPort}" && "${port}" == "${defaultPort}" ]]; then
            fileName="${configDir}02_dokodemodoor_inbounds_${port}_default.json"
        else
            fileName="${configDir}02_dokodemodoor_inbounds_${port}.json"
        fi
        if [[ -n ${hysteriaPort:-} ]]; then
            hysteriaFileName="${configDir}02_dokodemodoor_inbounds_hysteria_${port}.json"
            writeCoreDokodemoInbound "${hysteriaFileName}" "${port}" "${hysteriaPort}" udp "dokodemo-door-newPort-hysteria-${port}" || return 1
        fi
        writeCoreDokodemoInbound "${fileName}" "${port}" "${settingsPort}" tcp "dokodemo-door-newPort-${port}" || return 1
    done <<<"${ports}"
}

corePortRollbackOnExit() {
    [[ "${PADM_CORE_PORT_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_CORE_PORT_ROLLBACK[active]=false
    local backupDir=${PADM_CORE_PORT_ROLLBACK[backup]}
    local reloadAttempted=${PADM_CORE_PORT_ROLLBACK[reloadAttempted]:-false}
    local reason=${1:-入口端口配置中断} restoreMessage status=0
    if ! corePortRollbackFiles "${backupDir}"; then
        padmForgetCleanupPath "${backupDir}"
        if [[ "${reloadAttempted}" == true ]]; then
            coreSetSingleRestoreResultMessage restoreMessage "${reason}" false "已恢复旧配置" "旧配置" "备份目录: ${backupDir}" || true
            errorCard "${restoreMessage}"
        else
            corePortReportRollbackFailure "${backupDir}"
        fi
        return 1
    fi
    if [[ "${reloadAttempted}" == true ]] && ! reloadXrayProtocolCore; then
        status=1
        padmForgetCleanupPath "${backupDir}"
        coreSetRollbackResultMessage restoreMessage "${reason}" \
            "已恢复旧配置；恢复后核心重载仍失败，请检查核心服务日志；备份目录: ${backupDir}"
    else
        padmRemoveCleanupPath "${backupDir}"
        coreSetRollbackResultMessage restoreMessage "${reason}" "已恢复旧配置"
    fi
    if [[ "${status}" != 0 || -n "${1:-}" ]]; then
        errorCard "${restoreMessage}"
    fi
    return "${status}"
}

corePortApplyReloadTransaction() {
    local action=$1 backupDir
    padmCreateTmpRootPath backupDir padm-core-port.XXXXXX -d || return 1
    if ! corePortBackupFiles "${backupDir}"; then
        corePortReportBackupFailure "${backupDir}"
        return 1
    fi
    local -A PADM_CORE_PORT_ROLLBACK=([active]=true [backup]="${backupDir}" [reloadAttempted]=false)
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback corePortRollbackOnExit
    shift
    if ! "${action}" "$@" || ! corePortValidateFiles; then
        padmRunRollback corePortRollbackOnExit || true
        return 1
    fi
    PADM_CORE_PORT_ROLLBACK[reloadAttempted]=true
    if reloadXrayProtocolCore; then
        PADM_CORE_PORT_ROLLBACK[active]=false
        padmRemoveCleanupPath "${backupDir}"
        return 0
    fi
    padmRunRollback corePortRollbackOnExit "入口端口核心重载失败" || true
    return 1
}

writeCoreDokodemoInbound() {
    local fileName=$1
    local port=$2
    local targetPort=$3
    local network=$4
    local tag=$5
    local tmpFile
    fileName=$(padmRequireSafeAbsolutePath "${fileName}") || return 1
    padmCreateTempFileForTarget tmpFile "${fileName}" dokodemo || return 1
    if ! cat >"${tmpFile}" <<EOF
{
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${port},
      "protocol": "dokodemo-door",
      "settings": {
        "address": "127.0.0.1",
        "port": ${targetPort},
        "network": "${network}",
        "followRedirect": false
      },
      "tag": "${tag}"
    }
  ]
}
EOF
    then
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi
    commitGeneratedJsonFile "${tmpFile}" "${fileName}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

corePortApplyAddition() {
    local ports=$1 port network
    local -a portNetworks=(tcp)
    [[ -z "${hysteriaPort:-}" ]] || portNetworks+=(udp)
    while IFS= read -r port; do
        for network in "${portNetworks[@]}"; do
            allowPort "${port}" "${network}" || return 1
        done
    done <<<"${ports}"
    if ! corePortApplyReloadTransaction corePortWriteAddFiles "$@"; then
        errorCard "入口端口配置写入或重载失败，已尝试恢复旧配置；如上方提示回滚失败，请检查备份目录"
        return 1
    fi
}

addCorePort() {
    local selectNewPortType newPort defaultPort portIndex port portEntries displayPorts displayDefaultPort parsedPorts settingsPort firewallStatus portChanged
    readInstallType || return 1
    if [[ "${coreInstallType:-}" != "1" ]]; then
        errorCard "此功能仅支持Xray-core内核"
        return 1
    fi
    readSingBoxConfig || return 1
    while true; do
        portChanged=false
        firewallStatus=0
        echoContent title "\n┌─ 额外入口端口管理 ─────────────────────────────────"
        menuLine "新增 Xray TCP 端口后，原入口仍可用"
        menuLine "已安装 Hysteria2 时，同时添加 UDP 入口"
        menuLine "可设置订阅默认入口，变更后自动同步订阅"
        menuItem 1 "查看额外入口" "查看端口和订阅默认入口"
        menuItem 2 "添加额外入口" "可一次添加多个端口"
        menuItem 3 "删除额外入口"
        menuReturnItem 0 "返回协议与入口"
        menuClose
        menuReadChoice core_port_menu "请选择:" selectNewPortType interactive || return 0
        case "${selectNewPortType}" in
        2)
            newPort=
            defaultPort=
            autoRead extra_core_ports "请输入端口号[回车取消]:" newPort || return 0
            [[ -n "${newPort}" ]] || return 0
            parsedPorts=$(corePortParseList "${newPort}") || {
                errorCard "端口格式错误"
                return 1
            }
            autoRead extra_core_default_port "请输入订阅默认入口端口（新增端口或原入口）[回车保留]:" defaultPort || return 0
            settingsPort=$(corePortForwardTarget) || { errorCard "无法唯一确定 Xray TCP 入口，请检查已安装协议与默认入口"; return 1; }
            corePortValidateAddition "${parsedPorts}" "${defaultPort}" "${settingsPort}" || {
                errorCard "新增端口不能等于原入口；默认端口必须属于新增列表或等于原入口"
                return 1
            }
            padmRunPortAllowTransaction corePortApplyAddition "${parsedPorts}" "${defaultPort}" "${settingsPort}" || return 1
            portChanged=true
            ;;
        1 | 3)
            portEntries=$(corePortListExtra) || { errorCard "入口端口列表读取失败"; return 1; }
            if [[ -z "${portEntries}" ]]; then
                statusCard "额外入口端口" "暂无额外入口" "原监听端口仍保留"
                continue
            fi
            if [[ "${selectNewPortType}" == 1 ]]; then
                displayPorts=
                displayDefaultPort=
                while IFS=: read -r portIndex port; do
                    if [[ "${port}" == *" 默认" ]]; then
                        displayDefaultPort="${port%% *}"
                    fi
                    port="${port%% *}"
                    [[ -n "${port}" ]] || continue
                    displayPorts+="${displayPorts:+,}${port}"
                done <<<"${portEntries}"
                statusCard "额外入口端口" \
                    "额外入口: ${displayPorts}" \
                    "订阅默认入口: ${displayDefaultPort:-原入口}"
                continue
            fi
            printf '%s\n' "${portEntries}"
            portIndex=
            menuReadChoice extra_core_delete_port "请输入要删除的端口编号[0 或回车取消]:" portIndex interactive || return 0
            [[ "${portIndex}" != 0 ]] || continue
            port=$(corePortResolveByIndex "${portIndex}") || { errorCard "入口端口列表读取失败"; return 1; }
            if [[ -n "${port}" ]]; then
                if ! corePortApplyReloadTransaction corePortRemove "${port}"; then
                    errorCard "入口端口删除或重载失败，已尝试恢复旧配置；如上方提示回滚失败，请检查备份目录"
                    return 1
                fi
                firewallStatus=0
                denyPort "${port}" || firewallStatus=1
                denyPort "${port}" udp || firewallStatus=1
                if [[ "${firewallStatus}" != "0" ]]; then
                    errorCard "入口端口配置已删除，但防火墙规则回收失败，请检查防火墙状态"
                fi
                portChanged=true
            else
                statusCard "输入错误" "编号输入错误，请重新选择"
            fi
            ;;
        0)
            return 0
            ;;
        *)
            coreSelectionErrorCard "选择错误"
            ;;
        esac
        if [[ "${portChanged}" == "true" ]]; then
            if ! refreshManagedProtocolSubscriptions "入口端口" "入口端口已更新，公网订阅已同步" "入口端口已更新，本地订阅已同步"; then
                errorCard "入口端口已生效，但订阅刷新失败，请手动刷新订阅"
                return 1
            fi
        fi
        [[ "${firewallStatus}" == "0" ]] || return 1
    done
}


# 卸载脚本
removeInstallPath() {
    local targetPath=$1
    local description=$2
    local attempt

    if ! padmIsSafeAbsolutePath "${targetPath}"; then
        errorCard "${description}路径异常，已终止: ${targetPath}"
        return 1
    fi

    if [[ ! -e "${targetPath}" && ! -L "${targetPath}" ]]; then
        return 0
    fi

    for attempt in 1 2 3; do
        if removeManagedPathIfPresent "${targetPath}"; then
            if [[ ! -e "${targetPath}" && ! -L "${targetPath}" ]]; then
                return 0
            fi
        fi
        sleep 0.2
    done

    errorCard "${description}删除失败: ${targetPath}"
    return 1
}

removePadmNginxConfigFragments() {
    local failed=false
    local dir name candidate
    local -a dirs=()
    local -a names=(alone.conf checkPortOpen.conf sing_box_VMess_HTTPUpgrade.conf subscribe.conf padm-control-wg.conf)

    [[ -n "${nginxConfigPath:-}" ]] && dirs+=("${nginxConfigPath}")
    dirs+=("${PADM_NGINX_CONF_FALLBACK_DIR:-/etc/nginx/conf.d/}")

    for dir in "${dirs[@]}"; do
        for name in "${names[@]}"; do
            candidate="${dir%/}/${name}"
            removeInstallPath "${candidate}" "Nginx PADM配置" || failed=true
        done
    done
    for candidate in "$(realityStreamSplitConfFile)" "$(realityStreamSplitStateFile)"; do
        removeInstallPath "${candidate}" "Nginx Reality 分流配置" || failed=true
    done
    removeRealityStreamNginxInclude || failed=true

    [[ "${failed}" != "true" ]]
}

cleanupSubscriptionWireGuardControlOnUninstall() {
    local wireGuardDir
    local wireGuardConfigFile
    local wireGuardStateFile
    local wireGuardPrivateKeyFile
    local wireGuardPublicKeyFile
    local controlServiceFile
    local controlServerScript
    local controlTokenFile
    wireGuardDir=$(subscriptionWireGuardSafeDir) || return 1
    wireGuardConfigFile=$(subscriptionWireGuardConfigFile) || return 1
    wireGuardStateFile=$(subscriptionWireGuardStateFile) || return 1
    wireGuardPrivateKeyFile=$(subscriptionWireGuardPrivateKeyFile) || return 1
    wireGuardPublicKeyFile=$(subscriptionWireGuardPublicKeyFile) || return 1
    controlServiceFile=$(subscriptionControlServiceFile) || return 1
    controlServerScript=$(subscriptionControlServerScript) || return 1
    controlTokenFile=$(subscriptionControlTokenFile) || return 1

    if [[ -e "${wireGuardConfigFile}" || -L "${wireGuardConfigFile}" ||
        -e "${wireGuardStateFile}" || -L "${wireGuardStateFile}" ||
        -e "${wireGuardPrivateKeyFile}" || -L "${wireGuardPrivateKeyFile}" ||
        -e "${wireGuardPublicKeyFile}" || -L "${wireGuardPublicKeyFile}" ]]; then
        if ! stopSubscriptionWireGuardControlService true; then
            errorCard "WireGuard 控制面停止失败，已取消删除控制面文件"
            return 1
        fi
    fi
    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet padm-subscription-control.service ||
            systemctl is-enabled --quiet padm-subscription-control.service; then
            if ! systemctl disable --now padm-subscription-control.service >/dev/null 2>&1; then
                errorCard "订阅控制服务停止失败，已取消删除控制面文件"
                return 1
            fi
        fi
    fi
    if ! removeSubscriptionWireGuardNginxSystemdDropIn true; then
        errorCard "WireGuard Nginx systemd 配置清理失败，已取消删除控制面文件"
        return 1
    fi
    removeInstallPath "${wireGuardConfigFile}" "WireGuard控制面配置" || return 1
    removeInstallPath "${wireGuardPrivateKeyFile}" "WireGuard控制面私钥" || return 1
    removeInstallPath "${wireGuardPublicKeyFile}" "WireGuard控制面公钥" || return 1
    removeInstallPath "${controlServiceFile}" "订阅控制面systemd服务" || return 1
    removeInstallPath "${controlServerScript}" "订阅控制服务脚本" || return 1
    removeInstallPath "${controlTokenFile}" "订阅控制Token" || return 1
    removeInstallPath "${wireGuardStateFile}" "WireGuard控制面状态" || return 1
    if [[ -d "${wireGuardDir}" && ! -L "${wireGuardDir}" ]] &&
        [[ -z "$(find "${wireGuardDir}" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
        rmdir -- "${wireGuardDir}" >/dev/null 2>&1 || return 1
    fi
}

cleanupFail2banManagedFilesOnUninstall() {
    local failed=false
    removeInstallPath "$(fail2banManagedJailFile)" "Fail2ban jail 配置" || failed=true
    removeInstallPath "$(fail2banManagedFilterFile)" "Fail2ban filter 配置" || failed=true
    removeInstallPath "$(fail2banManagedNginxScanFilterFile)" "Fail2ban Nginx 扫描 filter 配置" || failed=true
    removeInstallPath "$(fail2banPadmControlLogFile)" "Fail2ban 控制面日志" || failed=true
    if declare -F fail2banReloadServiceIfRunning >/dev/null 2>&1; then
        fail2banReloadServiceIfRunning || failed=true
    fi
    [[ "${failed}" != "true" ]]
}

uninstallShouldStopNginx() {
    if [[ -n "${currentInstallProtocolType:-}" ]] && ! protocolSelectionSkipsNginx "${currentInstallProtocolType}"; then
        return 0
    fi
    [[ -f "${nginxConfigPath:-/etc/nginx/conf.d/}subscribe.conf" ]] && return 0
    [[ -f "${nginxConfigPath:-/etc/nginx/conf.d/}padm-control-wg.conf" ]] && return 0
    [[ -e "$(realityStreamSplitConfFile)" || -L "$(realityStreamSplitConfFile)" ]] && return 0
    return 1
}

uninstallStoppedServicesVerified() {
    local failed=false
    local shouldStopNginx=$1
    local shouldStopXray=$2
    local shouldStopSingBox=$3
    if [[ "${shouldStopNginx}" == "true" ]] && nginxRunning; then
        failed=true
        errorCard "Nginx停止后仍在运行，已取消后续删除"
    fi
    if [[ "${shouldStopXray}" == "true" ]] && xrayRunning; then
        failed=true
        errorCard "Xray停止后仍在运行，已取消后续删除"
    fi
    if [[ "${shouldStopSingBox}" == "true" ]] && singBoxRunning; then
        failed=true
        errorCard "sing-box停止后仍在运行，已取消后续删除"
    fi
    [[ "${failed}" != "true" ]]
}

uninstallReloadSystemdUnits() {
    if padmCommandExists systemctl; then
        systemctl daemon-reload
    fi
}

cleanupPadmCronJobsOnUninstall() {
    local currentCrontab cleanedCrontab
    command -v crontab >/dev/null 2>&1 || return 0
    currentCrontab=$(readUserCrontabContent) || return 1
    cleanedCrontab=$(awk '
      {
        command = ($1 ~ /^@/) ? 2 : 6
        if ($command == "/bin/bash" || $command == "bash") command++
        action = $(command + 1)
        nextArg = $(command + 2)
        if ($1 !~ /^#/ && $command == "/etc/padm/install.sh" &&
            (action == "RenewTLS" || action == "UpdateGeo" || action == "SyncSubscriptionGroups" || action == "RealityMonitor") &&
            (nextArg == "" || nextArg ~ /^(>|2>|#)/)) next
        print
      }' \
        <<<"${currentCrontab}") || return 1
    [[ "${cleanedCrontab}" == "${currentCrontab}" ]] && return 0
    installUserCrontabContent "${cleanedCrontab}"
}

cleanupPadmManagedRootOnUninstall() {
    local installRoot="${PADM_INSTALL_DIR:-/etc/padm}"
    local resolvedRoot
    local failed=false
    local target
    local childPath
    local -a managedPaths=(
        "${installRoot%/}/xray"
        "${installRoot%/}/sing-box"
        "${installRoot%/}/hysteria"
        "${installRoot%/}/tls"
        "${installRoot%/}/subscribe"
        "${installRoot%/}/subscribe_local"
        "${installRoot%/}/subscribe_remote"
        "${installRoot%/}/subscribe_groups"
        "${installRoot%/}/warp"
        "${installRoot%/}/wireguard"
        "${installRoot%/}/shell"
        "${installRoot%/}/documents"
        "${installRoot%/}/assets"
        "${installRoot%/}/install.sh"
        "${installRoot%/}/README.md"
        "${installRoot%/}/install.sh.bak"
        "${installRoot%/}/.padm-ref"
        "${installRoot%/}/.padm-module-manifest"
        "${installRoot%/}/.padm-entry-ref"
        "${installRoot%/}/cdn"
        "${installRoot%/}/reality_entry_host"
        "${installRoot%/}/reality_target_blocked.tsv"
        "${installRoot%/}/reality_targets_results.tsv"
        "${installRoot%/}/reality_monitor"
        "${installRoot%/}/reality_stream_split.json"
        "${installRoot%/}/vless_encryption.json"
        "${installRoot%/}/alone_backup.conf"
        "${installRoot%/}/padm-bbr.state"
        "${installRoot%/}/firewall.state"
        "${installRoot%/}/install.log"
        "${installRoot%/}/install.log.dpkg-recover"
        "${installRoot%/}/nginx_error.log"
        "${installRoot%/}/crontab_tls.log"
        "${installRoot%/}/crontab_subscription_groups.log"
    )

    if ! padmIsSafeAbsolutePath "${installRoot%/}"; then
        errorCard "PADM配置目录路径异常，已终止: ${installRoot}"
        return 1
    fi

    for target in "${managedPaths[@]}"; do
        removeInstallPath "${target}" "PADM配置目录受管项" || failed=true
    done

    if [[ -d "${installRoot}" && ! -L "${installRoot}" ]]; then
        resolvedRoot=$(cd -- "${installRoot}" && pwd -P) || {
            errorCard "PADM配置目录解析失败: ${installRoot}"
            return 1
        }
        while IFS= read -r childPath; do
            [[ -n "${childPath}" ]] || continue
            removeManagedPathWithinRootIfPresent "${resolvedRoot}" "${childPath}" || failed=true
        done < <(find "${resolvedRoot}" -mindepth 1 -maxdepth 1 \( -name 'tmp.geo.*' -o -name 'tmp.xray.*' -o -name 'tmp.sing-box.*' \) -print)
        if [[ -z "$(find "${resolvedRoot}" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
            rmdir "${resolvedRoot}" >/dev/null 2>&1 || {
                errorCard "PADM配置目录删除失败: ${installRoot}"
                failed=true
            }
        fi
    fi

    [[ "${failed}" != "true" ]]
}

unInstall() {
    local unInstallStatus=
    autoRead uninstall_confirm "是否确认卸载安装内容？[y/n]:" unInstallStatus || return 1
    if [[ "${unInstallStatus}" != "y" ]]; then
        successCard "放弃卸载"
        return 0
    fi
    local nginxWasRunning=false
    local uninstallStatus=0
    nginxRunning && nginxWasRunning=true
    unInstallApply "$@" || uninstallStatus=$?
    if [[ "${nginxWasRunning}" == "true" ]] && ! nginxRunning; then
        local restoreErrorLog
        restoreErrorLog=$(padmTmpFilePath padm-nginx-uninstall-restore.log)
        if ! PADM_NGINX_ERROR_LOG="${restoreErrorLog}" runCoreServiceActionAllowFailure handleNginx start restore; then
            rm -f -- "${restoreErrorLog}" >/dev/null 2>&1 || true
            errorCard "卸载后 Nginx 原运行状态恢复失败，请手动检查 Nginx 服务"
            return 1
        fi
        rm -f -- "${restoreErrorLog}" >/dev/null 2>&1 || true
    fi
    return "${uninstallStatus}"
}

unInstallApply() {
    # checkBTPanel
    statusCard "卸载提示" "脚本不会删除 acme 相关配置" "如需删除请手动执行：rm -rf ${HOME:-/root}/.acme.sh"
    local uninstallFailed=false
    local serviceStopFailed=false
    local shouldStopNginx=false
    local shouldStopXray=false
    local shouldStopSingBox=false
    if uninstallShouldStopNginx; then
        shouldStopNginx=true
    fi
    if [[ "${shouldStopNginx}" == "true" ]] && ! runCoreServiceActionAllowFailure handleNginx stop; then
        serviceStopFailed=true
    fi
    if [[ "${shouldStopNginx}" == "true" && -z $(pgrep -f "nginx") ]]; then
        successCard "停止Nginx成功"
    fi
    if [[ "${release}" == "alpine" ]]; then
        if [[ "${coreInstallType}" == "1" || -e /etc/init.d/xray || -L /etc/init.d/xray ]]; then
            shouldStopXray=true
            if ! runCoreServiceActionAllowFailure handleXray stop; then
                serviceStopFailed=true
            fi
        fi
        if [[ "${coreInstallType}" == "2" || -n "${singBoxConfigPath}" || -e /etc/init.d/sing-box || -L /etc/init.d/sing-box ]]; then
            shouldStopSingBox=true
            if ! runCoreServiceActionAllowFailure handleSingBox stop; then
                serviceStopFailed=true
            fi
        fi
        uninstallStoppedServicesVerified "${shouldStopNginx}" "${shouldStopXray}" "${shouldStopSingBox}" || serviceStopFailed=true
        if [[ "${serviceStopFailed}" == "true" ]]; then
            errorCard "卸载未完全完成，请根据上方失败项手动处理；服务停止失败，已取消后续删除"
            return 1
        fi
        if [[ "${coreInstallType}" == "1" || -e /etc/init.d/xray || -L /etc/init.d/xray ]]; then
            if ! rc-update del xray default; then
                errorCard "Xray开机自启删除失败"
                return 1
            elif ! removeInstallPath /etc/init.d/xray "Xray OpenRC服务"; then
                return 1
            else
                successCard "删除Xray开机自启完成"
            fi
        fi
        if [[ "${coreInstallType}" == "2" || -n "${singBoxConfigPath}" || -e /etc/init.d/sing-box || -L /etc/init.d/sing-box ]]; then
            if ! rc-update del sing-box default; then
                errorCard "sing-box开机自启删除失败"
                return 1
            elif ! removeInstallPath /etc/init.d/sing-box "sing-box OpenRC服务"; then
                return 1
            else
                successCard "删除sing-box开机自启完成"
            fi
        fi
    else
        if ! uninstallReloadSystemdUnits; then
            serviceStopFailed=true
            errorCard "systemd 配置重载失败，已取消后续删除"
        fi
        if [[ "${coreInstallType}" == "1" || -e /etc/systemd/system/xray.service || -L /etc/systemd/system/xray.service ]]; then
            shouldStopXray=true
            if ! runCoreServiceActionAllowFailure handleXray stop; then
                serviceStopFailed=true
            fi
        fi
        if [[ "${coreInstallType}" == "2" || -n "${singBoxConfigPath}" || -e /etc/systemd/system/sing-box.service || -L /etc/systemd/system/sing-box.service ]]; then
            shouldStopSingBox=true
            if ! runCoreServiceActionAllowFailure handleSingBox stop; then
                serviceStopFailed=true
            fi
        fi
        uninstallStoppedServicesVerified "${shouldStopNginx}" "${shouldStopXray}" "${shouldStopSingBox}" || serviceStopFailed=true
        if [[ "${serviceStopFailed}" == "true" ]]; then
            errorCard "卸载未完全完成，请根据上方失败项手动处理；服务停止失败，已取消后续删除"
            return 1
        fi
        if [[ "${coreInstallType}" == "1" || -e /etc/systemd/system/xray.service || -L /etc/systemd/system/xray.service ]]; then
            if ! systemctl disable xray.service >/dev/null 2>&1; then
                errorCard "Xray systemd 开机自启删除失败"
                return 1
            elif ! removeInstallPath /etc/systemd/system/xray.service "Xray systemd服务"; then
                return 1
            else
                successCard "删除Xray开机自启完成"
            fi
        fi
        if [[ "${coreInstallType}" == "2" || -n "${singBoxConfigPath}" || -e /etc/systemd/system/sing-box.service || -L /etc/systemd/system/sing-box.service ]]; then
            if ! systemctl disable sing-box.service >/dev/null 2>&1; then
                errorCard "sing-box systemd 开机自启删除失败"
                return 1
            elif ! removeInstallPath /etc/systemd/system/sing-box.service "sing-box systemd服务"; then
                return 1
            else
                successCard "删除sing-box开机自启完成"
            fi
        fi
    fi

    if ! cleanupPadmCronJobsOnUninstall; then
        errorCard "PADM 定时任务清理失败，已取消后续删除"
        return 1
    fi
    if ! cleanupPadmFirewallRules; then
        errorCard "PADM 防火墙规则清理失败，已取消后续删除"
        return 1
    fi
    if ! cleanupSubscriptionWireGuardControlOnUninstall; then
        errorCard "WireGuard 控制面清理失败，已取消后续删除"
        return 1
    fi
    cleanupFail2banManagedFilesOnUninstall || uninstallFailed=true

    if ! removePadmNginxConfigFragments; then
        uninstallFailed=true
    fi
    nginxStaticSiteRemove || uninstallFailed=true
    cleanupPadmManagedRootOnUninstall || uninstallFailed=true

    if ! unInstallSubscribe; then
        uninstallFailed=true
    fi

    removeInstallPath /usr/bin/padm "PADM快捷方式" || uninstallFailed=true
    removeInstallPath /usr/sbin/padm "PADM快捷方式" || uninstallFailed=true
    if [[ "${release}" != "alpine" ]] && ! uninstallReloadSystemdUnits; then
        errorCard "systemd 配置重载失败，卸载未完全完成"
        uninstallFailed=true
    fi
    if [[ "${uninstallFailed}" == "true" ]]; then
        errorCard "卸载未完全完成，请根据上方失败项手动处理"
        return 1
    fi
    successCard "卸载快捷方式完成"
    successCard "卸载管理脚本完成"
}


# CDN 入口管理
cdnCurrentAddress() {
    local address
    address=$(cdnStoredAddress) || return 1
    if [[ -n "${address}" ]]; then
        printf '%s\n' "${address}"
    elif [[ -n "${currentHost:-}" ]]; then
        printf '%s\n' "${currentHost}"
    elif [[ -n "${realityEntryHost:-}" ]]; then
        printf '%s\n' "${realityEntryHost}"
    else
        printf '未设置\n'
    fi
}

cdnWriteAddress() {
    local address=$1
    local targetFile stagedPath

    targetFile=$(padmResolveManagedAbsolutePath "$(cdnAddressFile)") || return 1
    padmCreateTempFileForTarget stagedPath "${targetFile}" cdn || return 1
    if [[ -n "${address}" ]]; then
        printf '%s\n' "${address}" >"${stagedPath}" || { padmRemoveCleanupPath "${stagedPath}"; return 1; }
    fi
    commitGeneratedFile "${stagedPath}" "${targetFile}" 644 || { padmRemoveCleanupPath "${stagedPath}"; return 1; }
}

cdnRefreshSubscriptionsOrRollback() {
    local previousAddress=$1
    if refreshManagedProtocolSubscriptions "CDN 入口"; then
        return 0
    fi
    cdnWriteAddress "${previousAddress}" || {
        errorCard "订阅刷新失败，且 CDN 入口地址恢复失败，请手动检查 $(cdnAddressFile)"
        return 1
    }
    errorCard "订阅刷新失败，已恢复旧 CDN 入口地址"
    return 1
}

showCDNUsageNotes() {
    echoContent title "\n┌─ CDN 使用说明 ─────────────────────────────────────"
    menuLine "1. HTTPS CDN 回源选协议 32（VLESS XHTTP TLS），Reality 直连选协议 2"
    menuLine "2. 这里设置的是客户端订阅里的入口地址，可填 CDN CNAME、优选 IP 或自有域名"
    menuLine "3. Reality SNI/target 不会随入口地址改变；它仍由 Reality 目标站管理维护"
    menuLine "4. Cloudflare WebSocket 可用；gRPC/H2/H3 依赖面板开关、客户端与线路支持"
    menuLine "5. 传统 WS/gRPC/HTTPUpgrade 仅用于旧客户端兼容，新建节点优先迁移到 XHTTP"
    menuClose
}

setCDNEntryAddress() {
    local currentAddress input previousAddress address
    local -a addresses
    currentAddress=$(cdnCurrentAddress) || return 1
    previousAddress=$(cdnStoredAddress) || return 1
    echoContent title "\n┌─ 设置 CDN 入口地址 ─────────────────────────────────"
    menuLine "当前入口地址：${currentAddress}"
    menuLine "可输入多个地址，用英文逗号分隔；订阅会为每个地址生成一条节点"
    menuLine "示例：cdn.example.com,203.0.113.10"
    menuClose
    autoRead custom_cdn_domain "请输入 CDN 入口 IP 或域名[回车取消]:" input || return 1
    if [[ -z "${input}" ]]; then
        coreCancelledStatusCard "未修改 CDN 入口地址"
        return 0
    fi
    if [[ "${input}" == *[[:space:]]* || "${input}" == *, ]]; then
        errorCard "CDN 入口地址不能包含空白或空项"
        return 1
    fi
    IFS=, read -r -a addresses <<<"${input}"
    for address in "${addresses[@]}"; do
        if ! padmIsValidConnectAddress "${address}"; then
            errorCard "CDN 入口地址不合法：${address}，请只填写 IP 或域名"
            return 1
        fi
    done
    if ! cdnWriteAddress "${input}"; then
        errorCard "CDN 入口地址写入失败，未刷新订阅"
        return 1
    fi
    cdnRefreshSubscriptionsOrRollback "${previousAddress}" || return 1
    statusCard "CDN 入口" "已更新为 ${input}"
}

clearCDNEntryAddress() {
    local previousAddress
    previousAddress=$(cdnStoredAddress) || return 1
    if ! cdnWriteAddress ''; then
        errorCard "CDN 入口地址清空失败，未刷新订阅"
        return 1
    fi
    cdnRefreshSubscriptionsOrRollback "${previousAddress}" || return 1
    statusCard "CDN 入口" "已清空，订阅将使用安装入口地址"
}

manageCDN() {
    local selectCDNType= currentAddress
    progressCard "$1" "CDN 入口管理" "1"
    readInstallType || return 1
    readInstallProtocolType || return 1
    readConfigHostPathUUID || {
        errorCard "读取 CDN 入口地址失败"
        return 1
    }
    while true; do
        currentAddress=$(cdnCurrentAddress) || { errorCard "读取 CDN 入口地址失败"; return 1; }

        echoContent title "\n┌─ CDN 入口管理 ─────────────────────────────────────"
        menuLine "入口地址仅用于订阅中的客户端连接"
        menuLine "当前入口地址：${currentAddress}"
        if currentProtocolHas 32; then
            menuLine "当前协议：VLESS XHTTP TLS，Host 与 SNI 沿用证书域名"
            if currentProtocolHas 2; then
                menuLine "同一组入口地址也会用于 Reality XHTTP"
            fi
        elif currentProtocolHas 2; then
            menuLine "当前协议：Reality XHTTP"
        elif currentProtocolHasAny 21 22 23 24 25; then
            menuLine "当前协议：传统 TLS/CDN，适合旧客户端兼容"
        else
            menuLine "未安装 XHTTP。HTTPS CDN 回源可选协议 32（VLESS XHTTP TLS）。"
        fi
        menuItem 1 "设置入口地址" "写入 CDN CNAME、优选 IP 或自有域名"
        menuItem 2 "清空入口地址" "恢复订阅使用安装入口地址"
        menuItem 3 "CDN / H3 使用说明" "查看协议选择和排障提示"
        menuReturnItem 0 "返回协议与入口"
        menuClose
        menuReadChoice cdn_menu "请选择:" selectCDNType interactive || return 0

        case "${selectCDNType}" in
        1)
            if currentProtocolHasAny 2 21 22 23 24 25 32; then
                setCDNEntryAddress || true
            else
                statusCard "不可用" "请先安装 XHTTP 或传统 TLS/CDN 协议"
            fi
            ;;
        2)
            if currentProtocolHasAny 2 21 22 23 24 25 32; then
                clearCDNEntryAddress || true
            else
                statusCard "不可用" "请先安装 XHTTP 或传统 TLS/CDN 协议"
            fi
            ;;
        3)
            showCDNUsageNotes
            ;;
        0)
            return 0
            ;;
        *)
            coreSelectionErrorCard "选择错误"
            ;;
        esac
    done
}

# Clash Meta 配置文件
clashMetaConfig() {
    local url=$1
    local id=$2
    # Public profiles must use the per-account identifier, never the shared salt.
    local subscribeSalt=${id}
    local targetPath=${3:-$(subscribePublicBaseDir)/clashMetaProfiles/${id}}
    [[ "${PADM_FAKE_CLASH_META_CONFIG_MODE:-success}" == "success" ]] || return 1
    cat <<EOF >"${targetPath}"
log-level: debug
mode: rule
ipv6: true
mixed-port: 7890
allow-lan: false
bind-address: "127.0.0.1"
lan-allowed-ips:
  - 0.0.0.0/0
  - ::/0
find-process-mode: strict
external-controller: 127.0.0.1:9090

geox-url:
  geoip: "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.dat"
  geosite: "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geosite.dat"
  mmdb: "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.metadb"
geo-auto-update: true
geo-update-interval: 24

external-controller-cors:
  allow-origins: []
  allow-private-network: false

global-client-fingerprint: chrome

profile:
  store-selected: true
  store-fake-ip: true

sniffer:
  enable: true
  override-destination: false
  sniff:
    QUIC:
      ports: [ 443 ]
    TLS:
      ports: [ 443 ]
    HTTP:
      ports: [80]


dns:
  enable: true
  prefer-h3: false
  listen: 127.0.0.1:1053
  ipv6: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  fake-ip-filter:
    - '*.lan'
    - '*.local'
    - 'dns.google'
    - "localhost.ptlogin2.qq.com"
  use-hosts: true
  nameserver:
    - https://1.1.1.1/dns-query
    - https://8.8.8.8/dns-query
    - 1.1.1.1
    - 8.8.8.8
  proxy-server-nameserver:
    - https://223.5.5.5/dns-query
    - https://1.12.12.12/dns-query
  nameserver-policy:
    "geosite:cn,private":
      - https://doh.pub/dns-query
      - https://dns.alidns.com/dns-query

proxy-providers:
  ${subscribeSalt}_provider:
    type: http
    path: ./${subscribeSalt}_provider.yaml
    url: ${url}
    interval: 3600
    proxy: DIRECT
    health-check:
      enable: true
      url: https://cp.cloudflare.com/generate_204
      interval: 300

proxy-groups:
  - name: 手动切换
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies: null
  - name: 自动选择
    type: url-test
    url: http://www.gstatic.com/generate_204
    interval: 36000
    tolerance: 50
    use:
      - ${subscribeSalt}_provider
    proxies: null

  - name: 全球代理
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择

  - name: 流媒体
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
      - DIRECT
  - name: DNS_Proxy
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 自动选择
      - 手动切换
      - DIRECT

  - name: Telegram
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
  - name: Google
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
      - DIRECT
  - name: YouTube
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
  - name: Netflix
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 流媒体
      - 手动切换
      - 自动选择
  - name: Spotify
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 流媒体
      - 手动切换
      - 自动选择
      - DIRECT
  - name: HBO
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 流媒体
      - 手动切换
      - 自动选择
  - name: Bing
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择


  - name: OpenAI
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择

  - name: ClaudeAI
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择

  - name: Disney
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 流媒体
      - 手动切换
      - 自动选择
  - name: GitHub
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - 手动切换
      - 自动选择
      - DIRECT

  - name: 国内媒体
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - DIRECT
  - name: 本地直连
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - DIRECT
      - 自动选择
  - name: 漏网之鱼
    type: select
    use:
      - ${subscribeSalt}_provider
    proxies:
      - DIRECT
      - 手动切换
      - 自动选择
rule-providers:
  lan:
    type: http
    behavior: classical
    interval: 86400
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Lan/Lan.yaml
    path: ./Rules/lan.yaml
  reject:
    type: http
    behavior: domain
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/reject.txt
    path: ./ruleset/reject.yaml
    interval: 86400
  proxy:
    type: http
    behavior: domain
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/proxy.txt
    path: ./ruleset/proxy.yaml
    interval: 86400
  direct:
    type: http
    behavior: domain
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/direct.txt
    path: ./ruleset/direct.yaml
    interval: 86400
  private:
    type: http
    behavior: domain
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/private.txt
    path: ./ruleset/private.yaml
    interval: 86400
  gfw:
    type: http
    behavior: domain
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/gfw.txt
    path: ./ruleset/gfw.yaml
    interval: 86400
  greatfire:
    type: http
    behavior: domain
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/greatfire.txt
    path: ./ruleset/greatfire.yaml
    interval: 86400
  tld-not-cn:
    type: http
    behavior: domain
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/tld-not-cn.txt
    path: ./ruleset/tld-not-cn.yaml
    interval: 86400
  telegramcidr:
    type: http
    behavior: ipcidr
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/telegramcidr.txt
    path: ./ruleset/telegramcidr.yaml
    interval: 86400
  applications:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/applications.txt
    path: ./ruleset/applications.yaml
    interval: 86400
  Disney:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Disney/Disney.yaml
    path: ./ruleset/disney.yaml
    interval: 86400
  Netflix:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Netflix/Netflix.yaml
    path: ./ruleset/netflix.yaml
    interval: 86400
  YouTube:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/YouTube/YouTube.yaml
    path: ./ruleset/youtube.yaml
    interval: 86400
  HBO:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/HBO/HBO.yaml
    path: ./ruleset/hbo.yaml
    interval: 86400
  OpenAI:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/OpenAI/OpenAI.yaml
    path: ./ruleset/openai.yaml
    interval: 86400
  ClaudeAI:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Claude/Claude.yaml
    path: ./ruleset/claudeai.yaml
    interval: 86400
  Bing:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Bing/Bing.yaml
    path: ./ruleset/bing.yaml
    interval: 86400
  Google:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Google/Google.yaml
    path: ./ruleset/google.yaml
    interval: 86400
  GitHub:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/GitHub/GitHub.yaml
    path: ./ruleset/github.yaml
    interval: 86400
  Spotify:
    type: http
    behavior: classical
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/Spotify/Spotify.yaml
    path: ./ruleset/spotify.yaml
    interval: 86400
  ChinaMaxDomain:
    type: http
    behavior: domain
    interval: 86400
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/ChinaMax/ChinaMax_Domain.yaml
    path: ./Rules/ChinaMaxDomain.yaml
  ChinaMaxIPNoIPv6:
    type: http
    behavior: ipcidr
    interval: 86400
    url: https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Clash/ChinaMax/ChinaMax_IP_No_IPv6.yaml
    path: ./Rules/ChinaMaxIPNoIPv6.yaml
rules:
  - RULE-SET,YouTube,YouTube,no-resolve
  - RULE-SET,Google,Google,no-resolve
  - RULE-SET,GitHub,GitHub
  - RULE-SET,telegramcidr,Telegram,no-resolve
  - RULE-SET,Spotify,Spotify,no-resolve
  - RULE-SET,Netflix,Netflix
  - RULE-SET,HBO,HBO
  - RULE-SET,Bing,Bing
  - RULE-SET,OpenAI,OpenAI
  - RULE-SET,ClaudeAI,ClaudeAI
  - RULE-SET,Disney,Disney
  - RULE-SET,proxy,全球代理
  - RULE-SET,gfw,全球代理
  - RULE-SET,applications,本地直连
  - RULE-SET,ChinaMaxDomain,本地直连
  - RULE-SET,ChinaMaxIPNoIPv6,本地直连,no-resolve
  - RULE-SET,lan,本地直连,no-resolve
  - GEOIP,CN,本地直连
  - MATCH,漏网之鱼
EOF

}

commitSubscribeUserOutputFile() {
    local stagedPath=$1
    local targetPath=$2
    local targetParent
    targetPath=$(padmResolveManagedAbsolutePath "${targetPath}") || return 1
    targetParent=$(dirname -- "${targetPath}")
    padmEnsureSafeDirectory "${targetParent}" || return 1
    if [[ -f "${stagedPath}" ]]; then
        commitSubscribePublicFile "${stagedPath}" "${targetPath}" || return 1
    else
        removeManagedFileIfPresent "${targetPath}" || return 1
    fi
}

readSubscribeSalt() {
    local subscribeSaltFile=$1

    if [[ -f "${subscribeSaltFile}" ]]; then
        head -n 1 "${subscribeSaltFile}"
    fi
}

writeSubscribeSalt() {
    local subscribeSaltFile=$1
    local salt=$2
    local stagedPath

    subscribeSaltFile=$(padmResolveManagedAbsolutePath "${subscribeSaltFile}") || return 1
    padmCreateTempFileForTarget stagedPath "${subscribeSaltFile}" subscribe || return 1
    printf '%s\n' "${salt}" >"${stagedPath}" || { padmRemoveCleanupPath "${stagedPath}"; return 1; }
    commitGeneratedFile "${stagedPath}" "${subscribeSaltFile}" 600 || { padmRemoveCleanupPath "${stagedPath}"; return 1; }
}

resolveSubscribeSalt() {
    local subscribeSaltFile=$1
    local renewSalt=$2
    local existingSalt

    existingSalt=$(readSubscribeSalt "${subscribeSaltFile}")
    if [[ -n "${existingSalt}" ]]; then
        if [[ -z "${renewSalt}" ]]; then
            autoRead subscribe_history_salt "读取到上次安装设置的Salt [${existingSalt}]，是否使用？[y/n]:" historySaltStatus || return 1
            if [[ "${historySaltStatus}" == "y" ]]; then
                subscribeSalt=${existingSalt}
            else
                autoRead subscribe_salt "请输入salt值, [回车]使用随机:" subscribeSalt || return 1
            fi
        else
            subscribeSalt=${existingSalt}
        fi
    elif [[ -n "${renewSalt}" || -n "${AUTO_INSTALL:-}" ]]; then
        subscribeSalt=$(initRandomSalt) || return 1
    else
        autoRead subscribe_salt "请输入salt值, [回车]使用随机:" subscribeSalt || return 1
    fi

    if [[ -z "${subscribeSalt}" ]]; then
        subscribeSalt=$(initRandomSalt) || return 1
    fi
    writeSubscribeSalt "${subscribeSaltFile}" "${subscribeSalt}"
}

resolveSubscribePublicDomain() {
    local domain="${subscribeDomain:-${currentHost:-}}"
    printf '%s' "${domain}"
}

renderAllSubscribeUserOutputs() {
    local localBase=$1
    local renewSalt=$2
    local showStatus=$3
    local publishAccountsOverride=${4:-}
    local skipCleanup=${5:-}
    local remoteSnapshots=${6:-}
    local subscribePortLocal="${subscribePort:-}"
    local email emailMd5 currentDomain account
    local publishAccounts=
    local existingMd5s='[]'
    local remoteScopeEnabled=false
    local currentDomain=

    subscriptionRemoteScopeEnabled && remoteScopeEnabled=true

    SUBSCRIPTION_PUBLISH_ACCOUNTS=
    SUBSCRIPTION_PUBLISH_ACCOUNTS_HAS_REMOTE=
    if [[ -n "${publishAccountsOverride}" ]]; then
        publishAccounts=${publishAccountsOverride}
        SUBSCRIPTION_PUBLISH_ACCOUNTS_HAS_REMOTE=1
        if [[ "${remoteScopeEnabled}" == "true" ]]; then
            while IFS= read -r account; do
                [[ -n "${account}" ]] || continue
                if subscriptionPublishHasRemoteSources "${account}" 2>/dev/null; then
                    SUBSCRIPTION_PUBLISH_ACCOUNTS_HAS_REMOTE=0
                    break
                fi
            done <<<"${publishAccounts}"
        fi
    else
        if ! subscriptionPublishAccounts "${localBase}" >/dev/null 2>&1; then
            return 1
        fi
        publishAccounts=${SUBSCRIPTION_PUBLISH_ACCOUNTS:-}
    fi
    if [[ "${SUBSCRIPTION_PUBLISH_ACCOUNTS_HAS_REMOTE}" == "0" ]]; then
        if [[ -z "${renewSalt}" ]]; then
            autoRead subscribe_update_remote "读取到其他订阅，是否更新？[y/n]" updateOtherSubscribeStatus
        else
            updateOtherSubscribeStatus=y
        fi
    fi
    if [[ -z "${publishAccounts}" ]]; then
        if [[ "${skipCleanup}" != "true" ]]; then
            cleanupStaleSubscribeOutputs "${localBase}" "${existingMd5s}" || return 1
        fi
        return 0
    fi

    currentDomain=$(resolveSubscribePublicDomain)
    if [[ -z "${currentDomain}" ]]; then
        errorCard "订阅地址生成失败" "未读取到订阅服务域名，请进入 我的订阅 检查 HTTPS 发布入口配置"
        return 1
    fi
    if [[ -n "${currentDefaultPort}" && "${currentDefaultPort}" != "443" && -z "${subscribePortLocal}" ]]; then
        currentDomain="${currentDomain}:${currentDefaultPort}"
    fi
    if [[ -n "${subscribePortLocal}" ]]; then
        currentDomain="${currentDomain}:${subscribePortLocal}"
    fi

    while IFS= read -r email; do
        [[ -n "${email}" ]] || continue
        emailMd5=$(printf '%s\n' "${email}${subscribeSalt}" | md5sum | awk '{print $1}')
        existingMd5s=$(jq --arg md5 "${emailMd5}" '. + [$md5]' <<<"${existingMd5s}") || return 1
        echoContent title "\n┌─ 订阅输出 ─────────────────────────────────────────"
        if ! renderSubscribeUserOutputs "${email}" "${emailMd5}" "${currentDomain}" "${updateOtherSubscribeStatus:-}" "${showStatus}" "${remoteSnapshots}"; then
            errorCard "${SUBSCRIBE_USER_OUTPUT_ERROR:-订阅生成失败，已保留旧订阅输出}"
            return 1
        fi

        if [[ -z "${showStatus}" ]]; then
            showSubscriptionUrlCard "默认订阅" "${email}" "${subscribeType}://${currentDomain}/s/default/${emailMd5}"
        fi
        if [[ -f "${localBase}/clashMeta/${email}" && -z "${showStatus}" ]]; then
            showSubscriptionUrlCard "Clash Meta 订阅" "${email}" "${subscribeType}://${currentDomain}/s/clashMetaProfiles/${emailMd5}"
        fi
        if [[ -f "${localBase}/sing-box/${email}" && -z "${showStatus}" ]]; then
            showSubscriptionUrlCard "sing-box 订阅" "${email}" "${subscribeType}://${currentDomain}/s/sing-box/${emailMd5}"
        fi
        if [[ -z "${showStatus}" ]]; then
            menuClose
        else
            successCard "email:${email}，订阅已更新，请使用客户端重新拉取"
        fi
    done <<<"${publishAccounts}"

    if [[ "${skipCleanup}" != "true" ]]; then
        cleanupStaleSubscribeOutputs "${localBase}" "${existingMd5s}" || return 1
    fi
}

subscriptionPublishAccounts() {
    local localBase=$1
    local enabledUsers accountRows hasLocalOutput
    local localAccounts=
    local publishAccounts=
    local account=
    local defaultFile
    local allowsMain
    local hasRemote
    local mainPublishSourceAvailable=false
    local remoteScopeEnabled=false

    SUBSCRIPTION_PUBLISH_ACCOUNTS_HAS_REMOTE=1
    subscriptionRemoteScopeEnabled && remoteScopeEnabled=true
    localBase=${localBase:-$(subscribeLocalBaseDir)}
    if [[ -d "${localBase}/default" ]]; then
        while IFS= read -r defaultFile; do
            [[ -n "${defaultFile}" ]] || continue
            localAccounts+="${defaultFile##*/}"$'\n'
        done < <(find "${localBase}/default" -mindepth 1 -maxdepth 1 -type f | sort)
    fi
    if subscriptionActiveGroupRead -e 'any(.sources[]?; .id == "main" and ((.enabled // true) == true))' >/dev/null 2>&1; then
        mainPublishSourceAvailable=true
    fi
    enabledUsers=$(subscriptionActiveEnabledUsersJson) || return 1
    accountRows=$(subscriptionActiveGroupRead -r --argjson enabledUsers "${enabledUsers}" --arg localAccounts "${localAccounts}" '
      [.user_groups[]?
       | select(.control_managed == true and (.id | test("^padm-admin-[a-f0-9]{32}$")))
       | .id | '"${SUBSCRIPTION_SYNC_ACCOUNT_NAME_FROM_ID_JQ}"'] as $internalAccounts |
      (
        ($localAccounts | split("\n")[] | [., false, false, true]),
        ($enabledUsers[]? | [(.account // ""), (.allows_main // false), (.has_remote // false), false])
      ) |
      select(.[0] as $account | $account != "" and ($internalAccounts | index($account) == null)) |
      @tsv') || return 1
    while IFS=$'\t' read -r account allowsMain hasRemote hasLocalOutput; do
        [[ -n "${account}" ]] || continue
        if [[ "${hasLocalOutput}" == "true" || ( "${allowsMain}" == "true" && "${mainPublishSourceAvailable}" == "true" ) ]]; then
            publishAccounts+="${account}"$'\n'
            continue
        fi
        if [[ "${remoteScopeEnabled}" == "true" && "${hasRemote}" == "true" ]]; then
            SUBSCRIPTION_PUBLISH_ACCOUNTS_HAS_REMOTE=0
            publishAccounts+="${account}"$'\n'
        fi
    done <<<"${accountRows}"
    publishAccounts=$(awk 'length($0) > 0 && !seen[$0]++' <<<"${publishAccounts}")
    if [[ "${remoteScopeEnabled}" == "true" && "${SUBSCRIPTION_PUBLISH_ACCOUNTS_HAS_REMOTE}" != "0" ]]; then
        while IFS= read -r account; do
            [[ -n "${account}" ]] || continue
            if subscriptionPublishHasRemoteSources "${account}"; then
                SUBSCRIPTION_PUBLISH_ACCOUNTS_HAS_REMOTE=0
                break
            fi
        done <<<"${publishAccounts}"
    fi
    SUBSCRIPTION_PUBLISH_ACCOUNTS=${publishAccounts}
    if [[ -n "${publishAccounts}" ]]; then
        printf '%s\n' "${publishAccounts}"
    fi
}

cleanupStaleSubscribeOutputs() {
    local localBase=$1
    local existingMd5s=$2
    local publicBase
    local defaultFile
    local staleMd5
    local currentMd5s='[]'
    local -a staleTargets

    publicBase=$(subscribePublicBaseDir)
    [[ -d "${publicBase}/default" ]] || return 0
    while IFS= read -r defaultFile; do
        [[ -n "${defaultFile}" ]] || continue
        currentMd5s=$(jq --arg md5 "${defaultFile##*/}" '. + [$md5]' <<<"${currentMd5s}") || return 1
    done < <(find "${publicBase}/default" -mindepth 1 -maxdepth 1 -type f | sort)

    while IFS= read -r staleMd5; do
        [[ -n "${staleMd5}" ]] || continue
        staleTargets=(
            "${publicBase}/default/${staleMd5}"
            "${publicBase}/clashMeta/${staleMd5}"
            "${publicBase}/clashMetaProfiles/${staleMd5}"
            "${publicBase}/sing-box/${staleMd5}"
            "${publicBase}/sing-box_profiles/${staleMd5}"
        )
        removeManagedFilesIfPresent "${staleTargets[@]}" || return 1
    done < <(jq -r --argjson existing "${existingMd5s}" --argjson current "${currentMd5s}" '$current - $existing | .[]' <<<"null")
}

renderSubscribeUserOutputs() {
    local email=$1
    local emailMd5=$2
    local currentDomain=$3
    local updateRemoteStatus=$4
    local showStatus=$5
    local remoteSnapshots=${6:-}
    local localBase publicBase stageDir defaultPath clashPath clashProfilePath singBoxProfilePath singBoxPath clashProxyUrl localSingBoxTemplate base64Result singBoxTmpPath clashSourcePath clashContentPath
    local remoteStageStatus=0
    local previousBase

    SUBSCRIBE_USER_OUTPUT_ERROR=
    localBase=$(subscribeLocalBaseDir)
    publicBase=$(subscribePublicBaseDir)
    padmCreateTmpRootPath stageDir padm-subscribe-user.XXXXXX -d || return 1
    mkdir -p "${stageDir}/default" "${stageDir}/clashMeta" "${stageDir}/clashMetaProfiles" "${stageDir}/sing-box" "${stageDir}/sing-box_profiles" || {
        padmRemoveCleanupPath "${stageDir}"
        return 1
    }

    defaultPath="${stageDir}/default/${emailMd5}"
    clashPath="${stageDir}/clashMeta/${emailMd5}"
    clashProfilePath="${stageDir}/clashMetaProfiles/${emailMd5}"
    singBoxProfilePath="${stageDir}/sing-box_profiles/${emailMd5}"
    singBoxPath="${stageDir}/sing-box/${emailMd5}"

    if [[ -f "${localBase}/default/${email}" ]]; then
        if ! cp "${localBase}/default/${email}" "${defaultPath}"; then
            padmRemoveCleanupPath "${stageDir}"
            return 1
        fi
    elif [[ "${updateRemoteStatus}" == "y" ]]; then
        : >"${defaultPath}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
    else
        padmRemoveCleanupPath "${stageDir}"
        return 1
    fi
    if [[ -f "${localBase}/clashMeta/${email}" ]]; then
        cp "${localBase}/clashMeta/${email}" "${clashPath}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
    fi
    if [[ -f "${localBase}/sing-box/${email}" ]]; then
        cp "${localBase}/sing-box/${email}" "${singBoxProfilePath}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
    fi
    if [[ "${updateRemoteStatus}" == "y" ]] && subscriptionRemoteScopeEnabled; then
        remoteStageStatus=0
        PADM_SUBSCRIBE_DIR="${stageDir}" stageRemoteSubscribe "${emailMd5}" "${email}" "${remoteSnapshots}" || remoteStageStatus=$?
        if [[ "${remoteStageStatus}" -ne 0 && "${remoteStageStatus}" -ne 2 ]]; then
            padmRemoveCleanupPath "${stageDir}"
            return 1
        fi
        # 有本机节点时直接发布本轮结果，避免带回已移除的被控节点。
        if [[ "${remoteStageStatus}" -eq 2 && ! -s "${defaultPath}" ]]; then
            previousBase=${PADM_SUBSCRIBE_PREVIOUS_DIR:-}
            if [[ -z "${previousBase}" ]] || ! previousBase=$(padmResolveManagedAbsolutePath "${previousBase}") ||
                [[ ! -s "${previousBase}/default/${emailMd5}" ]]; then
                padmRemoveCleanupPath "${stageDir}"
                return 1
            fi
            if ! cp "${previousBase}/default/${emailMd5}" "${defaultPath}" ||
                ! { if [[ -f "${previousBase}/clashMeta/${emailMd5}" ]]; then cp "${previousBase}/clashMeta/${emailMd5}" "${clashPath}"; else rm -f "${clashPath}"; fi; } ||
                ! { if [[ -f "${previousBase}/clashMetaProfiles/${emailMd5}" ]]; then cp "${previousBase}/clashMetaProfiles/${emailMd5}" "${clashProfilePath}"; else rm -f "${clashProfilePath}"; fi; } ||
                ! { if [[ -f "${previousBase}/sing-box_profiles/${emailMd5}" ]]; then cp "${previousBase}/sing-box_profiles/${emailMd5}" "${singBoxProfilePath}"; else rm -f "${singBoxProfilePath}"; fi; } ||
                ! { if [[ -f "${previousBase}/sing-box/${emailMd5}" ]]; then cp "${previousBase}/sing-box/${emailMd5}" "${singBoxPath}"; else rm -f "${singBoxPath}"; fi; }; then
                padmRemoveCleanupPath "${stageDir}"
                return 1
            fi
            commitSubscribeUserOutputFile "${defaultPath}" "${publicBase}/default/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
            commitSubscribeUserOutputFile "${clashPath}" "${publicBase}/clashMeta/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
            commitSubscribeUserOutputFile "${clashProfilePath}" "${publicBase}/clashMetaProfiles/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
            commitSubscribeUserOutputFile "${singBoxProfilePath}" "${publicBase}/sing-box_profiles/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
            commitSubscribeUserOutputFile "${singBoxPath}" "${publicBase}/sing-box/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
            [[ -n "${showStatus}" ]] || statusCard "订阅输出" "${email} 没有可用来源，已保留上一版输出"
            padmRemoveCleanupPath "${stageDir}"
            return 0
        fi
        if [[ -f "${localBase}/sing-box/${email}" ]]; then
            cp "${localBase}/sing-box/${email}" "${singBoxProfilePath}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
        fi
    fi
    if [[ ! -s "${defaultPath}" ]]; then
        padmRemoveCleanupPath "${stageDir}"
        return 1
    fi
    if ! base64Result=$(base64 -w 0 "${defaultPath}"); then
        padmRemoveCleanupPath "${stageDir}"
        return 1
    fi
    printf '%s\n' "${base64Result}" >"${defaultPath}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }

    clashSourcePath="${clashPath}"
    if [[ -f "${clashSourcePath}" ]]; then
        clashContentPath="${clashSourcePath}"
        if [[ "${clashSourcePath}" == "${clashPath}" ]]; then
            padmCreateTempFileForTarget clashContentPath "${clashPath}" clash || { padmRemoveCleanupPath "${stageDir}"; return 1; }
            cp "${clashPath}" "${clashContentPath}" || { padmRemoveCleanupPath "${clashContentPath}"; padmRemoveCleanupPath "${stageDir}"; return 1; }
        fi
        {
            printf 'proxies:\n'
            cat "${clashContentPath}"
        } >"${clashPath}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
        [[ "${clashContentPath}" != "${clashSourcePath}" ]] && padmRemoveCleanupPath "${clashContentPath}"
        clashProxyUrl="${subscribeType}://${currentDomain}/s/clashMeta/${emailMd5}"
        if ! clashMetaConfig "${clashProxyUrl}" "${emailMd5}" "${clashProfilePath}"; then
            padmRemoveCleanupPath "${stageDir}"
            return 1
        fi
    fi

    if [[ -f "${singBoxProfilePath}" ]]; then
        [[ -z "${showStatus}" ]] && statusCard "sing-box 通用配置" "正在生成 sing-box 通用配置文件"
        localSingBoxTemplate="${SCRIPT_DIR:-/etc/padm}/documents/sing-box.json"
        if [[ ! -f "${localSingBoxTemplate}" ]]; then
            padmRemoveCleanupPath "${stageDir}"
            return 1
        fi
        cp "${localSingBoxTemplate}" "${singBoxPath}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
        padmCreateTempFileForTarget singBoxTmpPath "${singBoxPath}" singbox || { padmRemoveCleanupPath "${stageDir}"; return 1; }
        if ! jq --slurpfile localOutbounds "${singBoxProfilePath}" '
          ($localOutbounds[0] | map(.tag)) as $tags |
          .outbounds |= (map(if has("outbounds") then .outbounds += $tags else . end) + $localOutbounds[0])
        ' "${singBoxPath}" >"${singBoxTmpPath}"; then
            padmRemoveCleanupPath "${singBoxTmpPath}"
            padmRemoveCleanupPath "${stageDir}"
            return 1
        fi
        commitGeneratedJsonFile "${singBoxTmpPath}" "${singBoxPath}" || { padmRemoveCleanupPath "${singBoxTmpPath}"; padmRemoveCleanupPath "${stageDir}"; return 1; }
    fi

    commitSubscribeUserOutputFile "${defaultPath}" "${publicBase}/default/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
    commitSubscribeUserOutputFile "${clashPath}" "${publicBase}/clashMeta/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
    commitSubscribeUserOutputFile "${clashProfilePath}" "${publicBase}/clashMetaProfiles/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
    commitSubscribeUserOutputFile "${singBoxProfilePath}" "${publicBase}/sing-box_profiles/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }
    commitSubscribeUserOutputFile "${singBoxPath}" "${publicBase}/sing-box/${emailMd5}" || { padmRemoveCleanupPath "${stageDir}"; return 1; }

    padmRemoveCleanupPath "${stageDir}"
    return 0
}

# 生成并发布订阅输出
generateSubscribeOutputsUnlocked() {
    if ! readNginxSubscribe; then
        errorCard "订阅生成失败：订阅服务配置读取失败"
        return 1
    fi
    local renewSalt=$1
    local showStatus=$2
    local publishAccountsOverride=${3:-}
    local skipCleanup=${4:-}
    local remoteSnapshots=${5:-}
    if [[ "${coreInstallType}" == "1" || "${coreInstallType}" == "2" ]]; then

        echoContent title "\n┌─ 订阅生成说明 ─────────────────────────────────────"
        menuLine "查看订阅会重新生成本地账号的订阅"
        menuLine "需要手动输入 md5 加密 salt 值；不了解时直接回车随机即可"
        menuLine "不影响已添加的远程订阅内容"
        menuClose

        local localBase publicBase subscribeSaltFile backupDir previousSubscribeSalt publishStage
        localBase=$(subscribeLocalBaseDir)
        publicBase=$(padmResolveManagedAbsolutePath "$(subscribePublicBaseDir)") || return 1
        subscribeSaltFile="${localBase}/subscribeSalt"
        previousSubscribeSalt=$(readSubscribeSalt "${subscribeSaltFile}")
        if ! subscriptionSyncCreateSubscribeOutputBackups backupDir; then
            errorCard "订阅生成失败：备份旧订阅输出失败"
            return 1
        fi
        if ! padmCreateTmpRootPath publishStage padm-subscribe-publish.XXXXXX -d; then
            padmRemoveCleanupPath "${backupDir}"
            errorCard "订阅生成失败：创建发布暂存目录失败"
            return 1
        fi
        if ! mkdir -p \
            "${publishStage}/default" \
            "${publishStage}/clashMeta" \
            "${publishStage}/clashMetaProfiles" \
            "${publishStage}/sing-box" \
            "${publishStage}/sing-box_profiles"; then
            padmRemoveCleanupPath "${publishStage}"
            restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "订阅生成失败：准备发布暂存目录失败" "${previousSubscribeSalt}" true
            return 1
        fi
        if [[ "${skipCleanup}" == "true" && -d "${publicBase}" ]] && ! cp -a "${publicBase}/." "${publishStage}/"; then
            padmRemoveCleanupPath "${publishStage}"
            restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "订阅生成失败：准备发布暂存目录失败" "${previousSubscribeSalt}" true
            return 1
        fi
        if ! resolveSubscribeSalt "${subscribeSaltFile}" "${renewSalt}"; then
            padmRemoveCleanupPath "${publishStage}"
            restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "订阅 Salt 初始化失败" "${previousSubscribeSalt}" true
            return 1
        fi
        statusCard "订阅 Salt" "${subscribeSalt}"
        if ! cleanDirectoryContent "${localBase}/default" ||
            ! cleanDirectoryContent "${localBase}/clashMeta" ||
            ! cleanDirectoryContent "${localBase}/sing-box"; then
            padmRemoveCleanupPath "${publishStage}"
            restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "订阅生成失败：清理本地订阅目录失败" "${previousSubscribeSalt}" true
            return 1
        fi
        if ! protocolLinkOutputQuiet=true showAccounts >/dev/null; then
            padmRemoveCleanupPath "${publishStage}"
            restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "订阅生成失败：重建本地订阅失败" "${previousSubscribeSalt}" true
            return 1
        fi
        if ! PADM_SUBSCRIBE_DIR="${publishStage}" PADM_SUBSCRIBE_PREVIOUS_DIR="${publicBase}" \
            renderAllSubscribeUserOutputs "${localBase}" "${renewSalt}" "${showStatus}" "${publishAccountsOverride}" "${skipCleanup}" "${remoteSnapshots}"; then
            padmRemoveCleanupPath "${publishStage}"
            restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "订阅生成失败：生成订阅输出失败" "${previousSubscribeSalt}" true
            return 1
        fi
        if ! chmod 755 \
            "${publishStage}" \
            "${publishStage}/default" \
            "${publishStage}/clashMeta" \
            "${publishStage}/clashMetaProfiles" \
            "${publishStage}/sing-box" \
            "${publishStage}/sing-box_profiles" ||
            ! syncInstallDirectoryTree "${publishStage}" "${publicBase}"; then
            padmRemoveCleanupPath "${publishStage}"
            restoreLocalSubscribeOutputs "${localBase}" "${backupDir}" "订阅生成失败：发布订阅输出失败" "${previousSubscribeSalt}" true
            return 1
        fi
        padmRemoveCleanupPath "${publishStage}"
        padmRemoveCleanupPath "${backupDir}"
    else
        errorCard "未安装传统 TLS fallback 静态站点，无法使用订阅服务"
        return 1
    fi
}

subscribeUnlocked() {
    readInstallProtocolType || return 1
    installSubscribe || return 1
    generateSubscribeOutputsUnlocked "$@"
}

subscribe() {
    if [[ "$#" -le 2 && "${1:-}" == "false" && "${SUBSCRIPTION_GROUPS_LOCK_HELD:-}" != "1" ]] &&
        subscriptionRemoteScopeEnabled && subscriptionHasEnabledRemoteSources; then
        local syncStatus=0
        readInstallProtocolType || return 1
        installSubscribe || return 1
        refreshPublishedSubscriptions || syncStatus=$?
        if [[ -z "${2:-}" && "${SUBSCRIPTION_SYNC_PUBLISHED:-false}" == "true" ]] &&
            ! showPublishedSubscriptionLinks && [[ "${syncStatus}" == "0" ]]; then
            syncStatus=1
        fi
        return "${syncStatus}"
    fi
    subscriptionGroupsWithLock subscribeUnlocked "$@"
}

refreshPublishedSubscriptions() {
    local remoteSnapshots=${1:-}
    readInstallProtocolType || return 1
    if [[ ( -z "${remoteSnapshots}" || "${remoteSnapshots}" == "null" ) &&
        "${SUBSCRIPTION_GROUPS_LOCK_HELD:-}" != "1" ]] &&
        subscriptionRemoteScopeEnabled &&
        subscriptionHasEnabledRemoteSources; then
        export SUBSCRIPTION_SYNC_PUBLISHED=false
        runSubscriptionGroupSync
        return $?
    fi
    subscriptionGroupsWithLock generateSubscribeOutputsUnlocked false false "" "" "${remoteSnapshots}"
}


showSubscriptionUrlCard() {
    local title=$1
    local email=$2
    local url=$3
    if [[ -n "${email}" && "${email}" != sub_* ]]; then
        title="管理员 · ${title}"
    fi
    echoContent title "\n┌─ ${title} ─────────────────────────────────────────"
    [[ -n "${email}" ]] && menuLine "账号：${email}"
    menuLine "订阅地址：${url}"
    menuClose
    if [[ "${release}" != "alpine" ]] && command -v qrencode >/dev/null 2>&1; then
        showShareLinkQRCode "${url}"
    fi
}


# 随机订阅 salt
initRandomSalt() {
    local salt=
    if command -v openssl >/dev/null 2>&1; then
        salt=$(openssl rand -hex 16 2>/dev/null || true)
        if [[ "${salt}" =~ ^[0-9a-f]{32}$ ]]; then
            printf '%s\n' "${salt}"
            return 0
        fi
    fi
    if [[ -r /dev/urandom ]] && command -v od >/dev/null 2>&1; then
        salt=$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n' || true)
        if [[ "${salt}" =~ ^[0-9a-f]{32}$ ]]; then
            printf '%s\n' "${salt}"
            return 0
        fi
    fi
    return 1
}

manageRealityTarget() {
    local currentTarget selectTargetMenu targetInput sniInput targetAsnSummary networkMatchSummary refreshChoice
    local certificateExpirySummary
    local stateReady=${1:-false} refreshTargetState=true
    if [[ "${stateReady}" == true ]]; then
        refreshTargetState=false
    fi
    while true; do
        if [[ "${refreshTargetState}" == "true" ]]; then
            readInstallProtocolType || return 1
            readConfigHostPathUUID || return 1
            refreshTargetState=false
        fi
        if [[ -n "${realityTargetHost:-}" ]]; then
            currentTarget=$(formatRealityTarget "${realityTargetHost}" "${realityTargetPort:-443}")
            targetAsnSummary=$(realityTargetCachedAsnSummary "${currentTarget}")
            networkMatchSummary=$(realityTargetCachedNetworkSummary "${currentTarget}")
            certificateExpirySummary=$(realityTargetCachedCertificateExpirySummary "${currentTarget}" "${realitySNI:-}")
        else
            currentTarget="未读取到"
            targetAsnSummary="未读取到目标站"
            networkMatchSummary="未读取到目标站"
            certificateExpirySummary=未知
        fi

        echoContent title "\n┌─ REALITY 目标站管理 ───────────────────────────────"
        menuLine "当前目标：${currentTarget}"
        menuLine "当前 SNI：${realitySNI:-未知}"
        menuLine "证书到期时间（缓存）：${certificateExpirySummary}"
        menuLine "目标 ASN（缓存）：${targetAsnSummary}"
        menuLine "网络关系（缓存）：${networkMatchSummary}"
        menuLine "$(realityMonitorStatusLine)"
        showRealityTargetPqcSummary || true
        menuItem 1 "检测当前目标" "复测 TLS/PQC、证书链、ASN 和网络关系"
        menuItem 2 "刷新目标库" "复测已有目标或推荐候选，更新评级"
        menuItem 3 "扫描指定网段" "用 RealiTLScanner 查找并导入目标"
        menuItem 4 "同 ASN 抽样扫描" "从本机 ASN 公告前缀抽样，查找并导入目标"
        menuItem 5 "查看/切换 A 级目标" "浏览目标库中的 A 级目标"
        menuItem 6 "手动设置目标站" "输入 host[:port] 和可选 SNI"
        menuItem 7 "查看目标站黑名单" "查看刷新和扫描时排除的目标"
        menuItem 8 "自动巡检" "设置目标失效时的自动恢复"
        menuReturnItem 0 "返回 REALITY 管理"
        menuClose
        menuReadChoice reality_target_manage_menu "请选择：" selectTargetMenu interactive || return 0
        case "${selectTargetMenu}" in
        1)
            if [[ "${currentTarget}" != "未读取到" ]]; then
                showRealityTargetCachedQuality "${currentTarget}" || true
            fi
            ;;
        2)
            echoContent title "\n┌─ REALITY 刷新范围 ───────────────────────────────"
            menuItem 1 "目标库 + 推荐候选" "复测目标库中的 A 级目标，并补测推荐候选"
            menuItem 2 "推荐候选" "仅复测推荐候选，不额外合并目标库"
            menuReturnItem 0 "返回目标站管理"
            menuClose
            menuReadChoice reality_target_refresh_scope "请选择刷新范围[默认1]：" refreshChoice true || return 0
            case "${refreshChoice:-1}" in
            1) scanLocalAsnRealityTargets || true ;;
            2) scanLocalAsnRealityTargets recommended_only || true ;;
            0) ;;
            *) coreSelectionErrorCard "选择错误" ;;
            esac
            ;;
        3)
            runRealityScannerAdvanced || true
            ;;
        4)
            runRealityScannerSameAsnPrefixes || true
            ;;
        5)
            changeRealityTargetFromScanResults || true
            refreshTargetState=true
            ;;
        6)
            autoRead reality_target "请输入 REALITY 伪装目标 host[:port]：" targetInput || return 1
            [[ -n "${targetInput}" ]] || continue
            autoRead reality_server_name "请输入 SNI[回车默认等于目标 host]：" sniInput || return 1
            changeInstalledRealityTarget "${targetInput}" "${sniInput}"
            refreshTargetState=true
            ;;
        7)
            showRealityTargetBlockedCandidates
            ;;
        8)
            showRealityMonitorMenu || true
            ;;
        0)
            return 0
            ;;
        *)
            coreSelectionErrorCard "选择错误"
            ;;
        esac
    done
}

# reality管理
regenerateRealityProfileApply() {
    local protocolId configFile configDir index filter changed=false
    local selectCoreType=${coreInstallType} realityPrivateKey= realityPublicKey=
    local realityMldsa65Seed= realityMldsa65Verify=
    case "${coreInstallType}" in
    1) configDir=$(xrayTemplateConfigDir) || return 1 ;;
    2) configDir=$(singBoxTemplateConfigDir) || return 1 ;;
    *) return 1 ;;
    esac
    initRealityProfile || return 1
    initRealityKey || return 1
    [[ "${coreInstallType}" != 1 ]] || initRealityMldsa65 || return 1
    for protocolId in 1 2 26; do
        currentProtocolHas "${protocolId}" || continue
        configFile=$(padmManagedFilePath "${configDir}" "$(protocolCapabilityMeta "${protocolId}" config_file)") || return 1
        [[ -f "${configFile}" ]] || continue
        if [[ "${coreInstallType}" == 1 ]]; then
            index=0
            [[ "${protocolId}" != 1 ]] || index=1
            filter='.inbounds[$index].streamSettings.realitySettings |=
                (. + {target:$target, serverNames:[$sni], privateKey:$privateKey, publicKey:$publicKey,
                    mldsa65Seed:$seed, mldsa65Verify:$verify})'
            if [[ "${protocolId}" == 1 ]]; then
                # Vision 前端按 SNI 放行，随身份更新时保留其它路由条件。
                filter='.inbounds[0] as $entry |
                    .inbounds[1].streamSettings.realitySettings.serverNames[0] as $oldSNI |
                    if $entry.protocol == "dokodemo-door" and ($entry.tag | type) == "string" and
                        ($oldSNI | type) == "string" and (.routing.rules | type) == "array"
                    then .routing.rules |= map(
                        if .inboundTag == [$entry.tag] and .outboundTag == "z_direct_outbound" and (.domain | type) == "array"
                        then .domain |= map(if . == $oldSNI then $sni else . end)
                        else . end)
                    else . end | '"${filter}"
            fi
            if [[ "${protocolId}" == 2 ]]; then
                # 下行沿用本入站身份时同步公钥，独立下行身份保持不变。
                filter='.inbounds[0].streamSettings.realitySettings as $oldReality |
                    $oldReality.publicKey as $oldKey |
                    if $oldKey != null and
                        .inbounds[0].streamSettings.xhttpSettings.extra.downloadSettings.realitySettings.publicKey == $oldKey and
                        .inbounds[0].streamSettings.xhttpSettings.extra.downloadSettings.realitySettings.serverName == $oldReality.serverNames[0]
                    then .inbounds[0].streamSettings.xhttpSettings.extra.downloadSettings.realitySettings |=
                        (.serverName = $sni | .publicKey = $publicKey)
                    else . end | '"${filter}"
            fi
        elif [[ "${coreInstallType}" == 2 ]]; then
            index=0
            filter='.inbounds[0].tls.server_name = $sni |
                .inbounds[0].tls.reality.handshake.server = $host |
                .inbounds[0].tls.reality.handshake.server_port = ($port | tonumber) |
                .inbounds[0].tls.reality.private_key = $privateKey'
        else
            return 1
        fi
        updateRoutingJsonConfig "${configFile}" "${filter}" --argjson index "${index}" \
            --arg target "${realityTargetHost}:${realityTargetPort}" --arg sni "${realitySNI}" \
            --arg host "${realityTargetHost}" --arg port "${realityTargetPort}" \
            --arg privateKey "${realityPrivateKey}" --arg publicKey "${realityPublicKey}" \
            --arg seed "${realityMldsa65Seed}" --arg verify "${realityMldsa65Verify}" || return 1
        changed=true
    done
    [[ "${changed}" == true ]] || return 1
    validateRealityTargetConfigAfterChange || return 1
    reloadCore
}

regenerateRealityProfile() {
    local core
    case "${coreInstallType}" in
    1)
        realityStreamValidateState || return 1
        core=xray
        ;;
    2) core=sing-box ;;
    *) return 1 ;;
    esac
    coreTemplateConfigTransaction "${core}" regenerateRealityProfileApply || return 1
    subscribe false || return 1
}

manageReality() {
    local selectRealityManageType= refreshRealityState=true
    readInstallType || return 1
    while true; do
        if [[ "${refreshRealityState}" == true ]]; then
            readInstallProtocolType || return 1
            readConfigHostPathUUID || return 1
            if ! currentProtocolHasAny 1 2 26 || [[ -z "${coreInstallType:-}" ]]; then
                errorCard "请先安装 Reality 协议。新人路径：主菜单 -> 安装与重装 -> 无域名 Reality，或 安装与重装 -> 自定义安装 中选择 Reality 编号"
                return 1
            fi
            refreshRealityState=false
        fi
        echoContent title "\n┌─ REALITY 管理 ─────────────────────────────────────"
        menuMutedLine "443 共存分流按真实网站域名匹配，其他 SNI 转发至 Reality。"
        menuItem 1 "重新生成 Reality 参数" "生成或复用密钥；保留账号、入口与传输设置"
        menuItem 2 "目标站管理" "查看、检测或切换 Reality 伪装目标"
        menuItem 3 "配置 443 共存分流" "同机真实网站与 Reality 共用公网 443"
        menuItem 4 "查看当前分流状态" "检查 Nginx stream 与后端监听"
        menuItem 5 "关闭 443 共存分流" "恢复 Reality 原入口端口并清理分流配置"
        menuReturnItem 0 "返回协议与入口"
        menuClose
        menuReadChoice reality_manage_menu "请选择:" selectRealityManageType interactive || return 0

        case "${selectRealityManageType}" in
        1) regenerateRealityProfile || true; refreshRealityState=true ;;
        2) manageRealityTarget true || refreshRealityState=true ;;
        3) configureRealityStreamSplit || true; refreshRealityState=true ;;
        4) showRealityStreamSplitStatus || true ;;
        5) disableRealityStreamSplit || true; refreshRealityState=true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}


manageXHTTPConfigFile() {
    if [[ "${xhttpProtocol:-}" == 32 || -n "${xhttpTlsPort:-}" ]]; then
        protocolConfigFile 32
        return
    fi
    if [[ -n "${PADM_XHTTP_CONFIG_FILE:-}" ]]; then
        printf '%s\n' "${PADM_XHTTP_CONFIG_FILE}"
        return
    fi
    if [[ -n "${PADM_VLESS_XHTTP_CONFIG_FILE:-}" ]]; then
        printf '%s\n' "${PADM_VLESS_XHTTP_CONFIG_FILE}"
        return
    fi
    local configDir
    configDir=$(manageXrayConfigDir) || return 1
    printf '%s\n' "${configDir%/}/12_VLESS_XHTTP_inbounds.json"
}

xhttpFlatSettingsFilter() {
    # 兼容独立下行曾和外层高级参数混写的配置，内层同名高级参数优先。
    printf '%s' '
        if . == null then {}
        elif type != "object" or (.extra != null and (.extra | type) != "object") then
            error("XHTTP 配置需为对象")
        else del(.extra) + (.extra // {} | del(.host, .path, .mode, .extra)) end
    '
}

xhttpNativeDiagnosticInput() (
    local protocol=${xhttpProtocol:-2} configFile profile port streamPort= candidate
    local configMatch=${xhttpConfigMatch:-null} xrayState=false nginxState=null
    local cdnAddress cdnOverride=false connectionAddresses addresses='[]'
    local -a candidates=() validAddresses=()
    configFile=$(manageXHTTPConfigFile) || return 1
    profile=$(jq -ces --arg fallbackSNI "${xrayVLESSRealityXHTTPSNI:-}" '
        def text: if type == "string" and (test("[[:cntrl:]]") | not) then . else "" end;
        def range: if type == "object" then "\(.from)-\(.to)" else . end |
            select(type == "number" or (type == "string" and test("^(-?[0-9]+|[0-9]+-[0-9]+)$")));
        select(length == 1) | (.[0].inbounds[0] | objects) as $in |
        (try ($in.streamSettings.xhttpSettings | '"$(xhttpFlatSettingsFilter)"') catch null) as $settings |
        {host:(($settings.host | text) | if length > 0 then . else
            ($in.streamSettings.realitySettings.serverNames[0] // $fallbackSNI | text) end),
         mode:(if $settings != null then ($settings.mode // "auto" | text) else null end),
         port:($in.port | if type == "number" and . == floor and . > 0 and . <= 65535 then . else null end),
         config_match:($in.protocol == "vless" and $in.streamSettings.network == "xhttp" and
            $in.streamSettings.security == "reality" and ($in.streamSettings.xhttpSettings | type == "object")),
         xmux:($settings.xmux | if type == "object" then
            {maxConcurrency,maxConnections,cMaxReuseTimes,hMaxRequestTimes,hMaxReusableSecs,hKeepAlivePeriod}
            | map_values(range) else null end),
         download_enabled:($settings.downloadSettings != null),
         download_security:(($settings.downloadSettings | objects | .security | strings) // null),
         download_alpn:(($settings.downloadSettings | objects | .tlsSettings | objects | .alpn | arrays | .[0] | strings) // null),
         extra_keys:($settings // {} | del(.host,.path,.mode) | keys)}
    ' "${configFile}" 2>/dev/null) || return 1
    cdnAddress=$(cdnStoredAddress) || return 1
    [[ -z "${cdnAddress}" ]] || cdnOverride=true
    connectionAddresses=${cdnAddress}
    xrayRunning >/dev/null 2>&1 && xrayState=true

    if [[ "${protocol}" == 32 ]]; then
        port=${currentDefaultPort:-${xhttpTlsPort:-}}
        if [[ "${configMatch}" != true ]]; then
            port=$(readXhttpTlsNginxPort 2>/dev/null) || port=
            if [[ -n "${port}" ]]; then
                port=$(corePortSubscriptionPort "${port}") || port=
            fi
        fi
        connectionAddresses=${cdnAddress:-$(jq -r '.host' <<<"${profile}")}
        nginxState=false
        nginxRunning >/dev/null 2>&1 && nginxState=true
    else
        port=$(jq -r '.port // empty' <<<"${profile}") || return 1
        if [[ "${configMatch}" != false ]]; then
            configMatch=$(jq -r '.config_match and .mode != null' <<<"${profile}") || return 1
        fi
        # 复用订阅读取的 CDN 覆盖、Reality 分流和默认端口别名。
        if readConfigHostPathUUID >/dev/null 2>&1; then
            connectionAddresses=${currentCDNAddress:-}
        fi
        if ! streamPort=$(realityStreamPublicPortForProtocol xhttp 2>/dev/null); then
            configMatch=false
            port=
        elif [[ -n "${port}" ]]; then
            port=$(corePortSubscriptionPort "${port}" "${streamPort:-${port}}") || port=
        fi
        if [[ -n "${streamPort}" ]]; then
            nginxState=false
            nginxRunning >/dev/null 2>&1 && nginxState=true
        fi
        connectionAddresses=${connectionAddresses:-$(realityEntryHost)}
    fi

    IFS=, read -r -a candidates <<<"${connectionAddresses}"
    for candidate in "${candidates[@]}"; do
        subscribeOutputSafeHostValue "${candidate}" || continue
        validAddresses+=("${candidate}")
    done
    addresses=$(printf '%s\n' "${validAddresses[@]}" | jq -Rsc 'split("\n") | map(select(length > 0))') || return 1
    if validPortNumber "${port}"; then port=$((10#${port})); else port=null; fi
    jq -c --argjson protocol "${protocol}" --argjson port "${port}" --argjson addresses "${addresses}" \
        --argjson cdnOverride "${cdnOverride}" --argjson xrayState "${xrayState}" \
        --argjson nginxState "${nginxState}" --argjson configMatch "${configMatch}" '
        . + {listener_id:"native-\($protocol)",protocol:$protocol,port:$port,addresses:$addresses,
             cdn_override:$cdnOverride,xray_running:$xrayState,nginx_running:$nginxState,config_match:$configMatch}
    ' <<<"${profile}"
)

showXHTTPDiagnostic() {
    local LC_ALL=C input clientLog= discarded= report lines line
    input=$(xhttpNativeDiagnosticInput) || { errorCard "读取 XHTTP 诊断配置失败"; return 1; }
    menuLine "可粘贴一行客户端 Xray 日志（XHTTP is dialing to ...），回车跳过"
    IFS= read -rs -n 4097 clientLog || true
    if ((${#clientLog} == 4097)); then
        # 保留超长标记，让诊断器拒绝，并吞掉同一行余下的内容。
        while IFS= read -rs -n 4097 discarded && ((${#discarded} == 4097)); do :; done
    fi
    [[ ! -t 0 ]] || printf '\n'
    # 通过标准输入传递日志，避免出现在进程参数中。
    report=$(printf '%s' "${clientLog}" | jq -Rsc --argjson input "${input}" '$input + {client_log:.}' |
        xhttpDiagnosticReport 2>/dev/null) || { errorCard "生成 XHTTP 诊断失败"; return 1; }
    lines=$(jq -er --argjson input "${input}" '
        def state($yes; $no): if . == true then $yes elif . == false then $no else "不适用或未知" end;
        def value: . // "未知";
        def observation:
            {unavailable:"未提供客户端日志",invalid:"客户端日志格式无效",unmatched:"客户端日志未匹配该入口",
             matched:"客户端拨号选择与预期一致",mismatch:"客户端拨号选择与预期不一致"}[.] // "未知";
        "订阅地址：\($input.addresses | if length > 0 then join("、") else "未知" end)；端口：\($input.port | value)",
        "配置模式：\(.configured_mode | value)",
        "预计客户端拨号：\(.expected_mode | value)，HTTP：\(.expected_http | value)",
        (if $input.download_enabled then "独立下行预计 HTTP：\(.expected_download_http | value)" else empty end),
        "客户端日志观测：\(.observation | observation)",
        (if .observed_mode == null and .observed_http == null then empty else
            "观测拨号：\(.observed_mode | value)，HTTP：\(.observed_http | value)" end),
        "Xray：\(.checks.xray_running | state("运行中"; "未运行"))；Nginx：\(.checks.nginx_running | state("运行中"; "未运行"))",
        "入口配置：\(.checks.config_match | state("一致"; "不一致"))",
        (.compatibility[] | "客户端兼容性：\(.)"),
        (.advice[] | "排查提示：\(.)")
    ' <<<"${report}") || { errorCard "读取 XHTTP 诊断报告失败"; return 1; }
    menuSection '\n┌─ XHTTP 链路诊断与客户端兼容性 ────────────────────'
    while IFS= read -r line; do
        uiPrintLine "│ ${line//\\/\\\\}"
    done <<<"${lines}"
    menuClose
}

xhttpSettingsSummary() {
    local configFile values
    configFile=$(manageXHTTPConfigFile) || return 1
    if [[ ! -f "${configFile}" ]]; then
        menuLine "当前状态：未检测到 VLESS XHTTP 配置"
        return 0
    fi
    local mode xmuxConfigured maxConcurrency maxConnections hMaxRequestTimes hMaxReusableSecs host path port sni xPaddingBytes noGRPCHeader noSSEHeader downloadAddress
    values=$(jq -er '
        def rangeValue: . // 0 | if type == "object" then "\(.from)-\(.to)" else tostring end;
        .inbounds[0] as $in | ($in.streamSettings.xhttpSettings | '"$(xhttpFlatSettingsFilter)"') as $settings |
        [($settings.mode // "auto"), ($settings.host // ""), ($settings.path // ""), ($in.port // ""),
         ($in.streamSettings.realitySettings.serverNames[0] // ""), (($settings.xmux // {}) != {}),
         ($settings.xmux.maxConcurrency | rangeValue), ($settings.xmux.maxConnections | rangeValue), ($settings.xmux.hMaxRequestTimes | rangeValue),
         ($settings.xmux.hMaxReusableSecs | rangeValue), ($settings.xPaddingBytes | rangeValue),
         ($settings.noGRPCHeader // false), ($settings.noSSEHeader // false),
         ($settings.downloadSettings.address // "")] | map(tostring) | join("\u001f")
    ' "${configFile}" 2>/dev/null) || { errorCard "读取 XHTTP 配置失败"; return 1; }
    # 非空白分隔符保留空 host/path，避免后续字段错位。
    IFS=$'\037' read -r mode host path port sni xmuxConfigured maxConcurrency maxConnections hMaxRequestTimes hMaxReusableSecs xPaddingBytes noGRPCHeader noSSEHeader downloadAddress <<<"${values}"
    if [[ -n "${xhttpTlsPort:-}" ]]; then
        menuLine "当前配置：端口=${xhttpTlsPort}；mode=${mode}；TLS SNI=${host}"
    else
        menuLine "当前配置：端口=${port}；mode=${mode}；Reality SNI=${sni}"
    fi
    menuLine "XHTTP：host=${host}；path=${path}"
    if [[ "${xmuxConfigured}" == true ]]; then
        menuLine "XMUX：maxConcurrency=${maxConcurrency}；maxConnections=${maxConnections}；hMaxRequestTimes=${hMaxRequestTimes}；hMaxReusableSecs=${hMaxReusableSecs}"
    else
        menuLine "XMUX：跟随客户端内核默认值"
    fi
    menuLine "高级：xPaddingBytes=${xPaddingBytes}；noGRPCHeader=${noGRPCHeader}；noSSEHeader=${noSSEHeader}"
    if [[ -n "${downloadAddress}" ]]; then
        menuLine "上下行分离：已配置下行 address=${downloadAddress}"
    else
        menuLine "上下行分离：未启用"
    fi
}

refreshXHTTPSubscriptions() {
    refreshManagedProtocolSubscriptions XHTTP
}

configTransactionRollbackOnExit() {
    [[ "${PADM_CONFIG_TRANSACTION_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_CONFIG_TRANSACTION_ROLLBACK[active]=false

    local status=0
    if restoreManagedFileFromBackup "${PADM_CONFIG_TRANSACTION_ROLLBACK[backup]}" \
        "${PADM_CONFIG_TRANSACTION_ROLLBACK[config]}" 644; then
        padmRemoveCleanupPath "${PADM_CONFIG_TRANSACTION_ROLLBACK[staged]}"
        if [[ "${PADM_CONFIG_TRANSACTION_ROLLBACK[reloadAttempted]}" == true ]] &&
            ! "${PADM_CONFIG_TRANSACTION_ROLLBACK[reload]}"; then
            status=1
        fi
        if [[ "${status}" == 0 ]]; then
            padmRemoveCleanupPath "${PADM_CONFIG_TRANSACTION_ROLLBACK[backup]}"
        else
            padmForgetCleanupPath "${PADM_CONFIG_TRANSACTION_ROLLBACK[backup]}"
            errorCard "核心重载中断后恢复旧配置成功，但旧核心重载失败，请检查备份: ${PADM_CONFIG_TRANSACTION_ROLLBACK[backup]}"
        fi
    else
        padmRemoveCleanupPath "${PADM_CONFIG_TRANSACTION_ROLLBACK[staged]}"
        padmForgetCleanupPath "${PADM_CONFIG_TRANSACTION_ROLLBACK[backup]}"
        errorCard "配置事务中断后回滚失败，请手动检查备份: ${PADM_CONFIG_TRANSACTION_ROLLBACK[backup]}"
        return 1
    fi
    return "${status}"
}

configTransactionCommit() {
    local configFile=$1
    local stagedFile=$2
    local backupFile=$3
    local validateFn=$4
    local failureTitle=$5
    local rollbackMessage=$6
    local successMessage=$7
    local refreshFn=$8
    local reloadFn=$9
    local -A PADM_CONFIG_TRANSACTION_ROLLBACK=(
        [active]=false [config]= [staged]= [backup]= [reload]= [reloadAttempted]=false
    )
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")

    if [[ -e "${backupFile}" || -L "${backupFile}" ]]; then
        padmRemoveCleanupPath "${stagedFile}"
        errorCard "上次配置备份仍未处理，已取消修改" "请先检查 ${configFile} 和 ${backupFile}"
        return 1
    fi
    if ! configFile=$(padmRequireSafeAbsolutePath "${configFile}") ||
        ! backupManagedFileToPath "${configFile}" "${backupFile}" 644; then
        padmRemoveCleanupPath "${stagedFile}"
        return 1
    fi
    PADM_CONFIG_TRANSACTION_ROLLBACK[active]=true
    PADM_CONFIG_TRANSACTION_ROLLBACK[config]=${configFile}
    PADM_CONFIG_TRANSACTION_ROLLBACK[staged]=${stagedFile}
    PADM_CONFIG_TRANSACTION_ROLLBACK[backup]=${backupFile}
    PADM_CONFIG_TRANSACTION_ROLLBACK[reload]=${reloadFn}
    padmRegisterExitRollback configTransactionRollbackOnExit
    if ! commitGeneratedJsonFile "${stagedFile}" "${configFile}"; then
        PADM_CONFIG_TRANSACTION_ROLLBACK[active]=false
        removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
        padmRemoveCleanupPath "${stagedFile}"
        return 1
    fi
    if ! "${validateFn}"; then
        if padmRunRollback restoreManagedFileFromBackup "${backupFile}" "${configFile}" 644; then
            PADM_CONFIG_TRANSACTION_ROLLBACK[active]=false
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
            padmRemoveCleanupPath "${stagedFile}"
            echoContent title "\n┌─ ${failureTitle} ────────────────────────────────"
            menuLine "${rollbackMessage}"
            menuClose
        else
            PADM_CONFIG_TRANSACTION_ROLLBACK[active]=false
            padmRemoveCleanupPath "${stagedFile}"
            echoContent title "\n┌─ ${failureTitle} ────────────────────────────────"
            local validateFailureMessage
            coreSetPairedFileManualCheckMessage validateFailureMessage "配置校验失败，且回滚配置失败" "${configFile}" "${backupFile}"
            menuLine "${validateFailureMessage}"
            menuClose
        fi
        return 1
    fi
    PADM_CONFIG_TRANSACTION_ROLLBACK[reloadAttempted]=true
    if ! "${reloadFn}"; then
        if padmRunRollback restoreManagedFileFromBackup "${backupFile}" "${configFile}" 644; then
            echoContent title "\n┌─ 核心重载失败 ────────────────────────────────"
            local rollbackMessage
            padmRunRollback coreSetRollbackResultMessage rollbackMessage "核心重载失败" "已回滚本次修改" "${reloadFn}" "恢复旧配置后重载仍失败，请检查核心服务日志"
            PADM_CONFIG_TRANSACTION_ROLLBACK[active]=false
            removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
            padmRemoveCleanupPath "${stagedFile}"
            menuLine "${rollbackMessage#核心重载失败，}"
            menuClose
        else
            PADM_CONFIG_TRANSACTION_ROLLBACK[active]=false
            padmRemoveCleanupPath "${stagedFile}"
            echoContent title "\n┌─ 核心重载失败 ────────────────────────────────"
            local reloadFailureMessage
            coreSetPairedFileManualCheckMessage reloadFailureMessage "核心重载失败，且回滚配置失败" "${configFile}" "${backupFile}"
            menuLine "${reloadFailureMessage}"
            menuClose
        fi
        return 1
    fi
    PADM_CONFIG_TRANSACTION_ROLLBACK[active]=false
    removeManagedFilesIfPresentIgnoreFailure "${backupFile}"
    if ! "${refreshFn}"; then
        echoContent title "\n┌─ 订阅刷新失败 ────────────────────────────────"
        menuLine "核心配置已更新，但订阅刷新失败，请手动刷新订阅"
        menuClose
        return 1
    fi
    successCard "${successMessage}"
}

validateXHTTPConfigUpdate() {
    local xrayBinary
    local xrayConfigDir
    xrayBinary=$(manageXrayBinaryPath) || return 1
    xrayConfigDir=$(manageXrayConfigDir) || return 1
    coreExecutableFile "${xrayBinary}" || return 0
    "${xrayBinary}" -test -confdir "${xrayConfigDir}" >"$(xhttpConfigTestLog)" 2>&1
}

xhttpConfigTestLog() {
    padmTmpFilePath padm-xhttp-test.log
}

reloadXrayProtocolCore() {
    runServiceAction xray restart
}

commitXHTTPConfigUpdate() {
    local stagedFile=$1
    local successMessage=$2
    local configFile backupFile
    configFile=$(manageXHTTPConfigFile)
    configFile=$(padmResolveManagedAbsolutePath "${configFile}") || { padmRemoveCleanupPath "${stagedFile}"; return 1; }
    if [[ "${coreInstallType}" != "1" || ! -f "${configFile}" ]]; then
        errorCard "未检测到 Xray 的 VLESS XHTTP 配置"
        padmRemoveCleanupPath "${stagedFile}"
        return 1
    fi
    backupFile="${configFile}.xhttp.bak"
    configTransactionCommit "${configFile}" "${stagedFile}" "${backupFile}" validateXHTTPConfigUpdate "XHTTP 配置校验失败" "已回滚本次 XHTTP 修改；排查日志：$(xhttpConfigTestLog)" "${successMessage}" refreshXHTTPSubscriptions reloadXrayProtocolCore
}

applyManagedJsonConfigUpdate() {
    local configFile=$1 stageTag=$2 errorMessage=$3 commitFn=$4 jqFilter=$5 successMessage=$6
    local stagedFile
    shift 6
    padmCreateTempFileForTarget stagedFile "${configFile}" "${stageTag}" || { errorCard "${errorMessage}"; return 1; }
    if ! jq -se "$@" 'if length == 1 and (.[0] | type == "object") then .[0]
        else error("expected one configuration object") end | '"${jqFilter}" "${configFile}" >"${stagedFile}"; then
        errorCard "${errorMessage}"
        padmRemoveCleanupPath "${stagedFile}"
        return 1
    fi
    "${commitFn}" "${stagedFile}" "${successMessage}"
}

applyXHTTPConfigUpdate() {
    local jqFilter=$1 successMessage=$2 configFile
    shift 2
    configFile=$(manageXHTTPConfigFile) || return 1
    applyManagedJsonConfigUpdate "${configFile}" xhttp "写入 XHTTP 配置失败，已取消" commitXHTTPConfigUpdate '
        .inbounds[0].streamSettings.xhttpSettings |= ('"$(xhttpFlatSettingsFilter)"') |
        ('"${jqFilter}"') |
        .inbounds[0].streamSettings.xhttpSettings |= (
            if .downloadSettings == null then .
            elif .mode == "stream-one" then error("stream-one 不支持独立下行，请切换上行模式或先关闭独立下行")
            else
                del(.host, .path, .mode) as $extra |
                with_entries(select(.key == "host" or .key == "path" or .key == "mode")) + {extra:$extra}
            end
        )
    ' "${successMessage}" "$@"
}

setXHTTPMode() {
    local mode=$1
    applyXHTTPConfigUpdate ".inbounds[0].streamSettings.xhttpSettings.mode = \"${mode}\"" "XHTTP mode 已切换为 ${mode}"
}

setXHTTPPreset() {
    local preset=$1 mode=auto maxConcurrency='"16-32"' successMessage
    case "${preset}" in
    daily) successMessage="已应用 XHTTP 日常均衡预设" ;;
    compatible) mode=packet-up; maxConcurrency=null; successMessage="已应用 XHTTP CDN 兼容预设" ;;
    stream) mode=stream-up; maxConcurrency=null; successMessage="已应用 XHTTP 流式上传预设" ;;
    single) maxConcurrency=1; successMessage="已应用 XHTTP 每连接单请求测速预设" ;;
    kernel) maxConcurrency=null; successMessage="已应用 XHTTP 内核默认预设" ;;
    *) return 1 ;;
    esac
    applyXHTTPConfigUpdate '.inbounds[0].streamSettings.xhttpSettings |= (
        .mode = $mode |
        if $maxConcurrency == null then del(.xmux)
        else .xmux = {maxConcurrency:$maxConcurrency,hMaxRequestTimes:"600-900",hMaxReusableSecs:"1800-3000"} end
    )' \
        "${successMessage}" --arg mode "${mode}" --argjson maxConcurrency "${maxConcurrency}"
}

setXHTTPXmux() {
    applyXHTTPConfigUpdate '.inbounds[0].streamSettings.xhttpSettings.xmux |= (
        (. // {hMaxRequestTimes:"600-900",hMaxReusableSecs:"1800-3000"}) | del(.maxConnections) | .maxConcurrency = $maxConcurrency
    )' \
        "XHTTP XMUX 已更新" --argjson maxConcurrency "$1"
}

clearXHTTPXmux() {
    applyXHTTPConfigUpdate 'del(.inbounds[0].streamSettings.xhttpSettings.xmux)' "XHTTP XMUX 已恢复为客户端内核默认值"
}

setXHTTPRecommendedDefaults() {
    applyXHTTPConfigUpdate '.inbounds[0].streamSettings.xhttpSettings.mode = "auto" | .inbounds[0].streamSettings.xhttpSettings.xmux = {"maxConcurrency":"16-32","hMaxRequestTimes":"600-900","hMaxReusableSecs":"1800-3000"} | .inbounds[0].streamSettings.xhttpSettings.xPaddingBytes = "100-1000" | .inbounds[0].streamSettings.xhttpSettings.noGRPCHeader = false | .inbounds[0].streamSettings.xhttpSettings.noSSEHeader = false | .inbounds[0].streamSettings.xhttpSettings.scMaxEachPostBytes = 1000000 | .inbounds[0].streamSettings.xhttpSettings.scMinPostsIntervalMs = 30 | .inbounds[0].streamSettings.xhttpSettings.scMaxBufferedPosts = 30 | .inbounds[0].streamSettings.xhttpSettings.scStreamUpServerSecs = "20-80"' "XHTTP 已恢复推荐默认值"
}

readXHTTPRange() {
    local prompt=$1
    local defaultFrom=$2
    local defaultTo=$3
    local input from to
    autoRead xhttp_range "${prompt}[回车默认 ${defaultFrom}-${defaultTo}]:" input || return 1
    input=${input:-${defaultFrom}-${defaultTo}}
    if [[ "${input}" =~ ^[0-9]{1,10}$ ]]; then
        from=${input}
        to=${input}
    elif [[ "${input}" =~ ^([0-9]{1,10})-([0-9]{1,10})$ ]]; then
        from=${BASH_REMATCH[1]}
        to=${BASH_REMATCH[2]}
    else
        errorCard "范围格式错误，应为数字或 from-to"
        return 1
    fi
    if ((10#${to} < 10#${from})); then
        errorCard "范围不合法"
        return 1
    fi
    # Xray 会将字符串范围转换为 int32，超出上限可能被截断。
    if ((10#${to} > 2147483647)); then
        errorCard "范围上限不能超过 2147483647"
        return 1
    fi
    printf -v "$4" '%s' "${from}"
    printf -v "$5" '%s' "${to}"
}

setXHTTPCustomXmux() {
    local limit=${1:-maxConcurrency} defaultFrom defaultTo limitFrom limitTo requestFrom requestTo reusableFrom reusableTo
    case "${limit}" in
    maxConcurrency) defaultFrom=16 defaultTo=32 ;;
    maxConnections) defaultFrom=3 defaultTo=3 ;;
    *) return 1 ;;
    esac
    readXHTTPRange "请输入 ${limit} 范围" "${defaultFrom}" "${defaultTo}" limitFrom limitTo || return 1
    if ((10#${limitFrom} < 1)); then
        errorCard "${limit} 必须大于 0"
        return 1
    fi
    readXHTTPRange "请输入 hMaxRequestTimes 范围" 600 900 requestFrom requestTo || return 1
    readXHTTPRange "请输入 hMaxReusableSecs 范围" 1800 3000 reusableFrom reusableTo || return 1
    if ((10#${requestTo} > 1000)); then
        echoContent title "\n┌─ XHTTP XMUX 提醒 ──────────────────────────────────"
        menuLine "hMaxRequestTimes 超过 1000 可能触发部分 Nginx/CDN 限制"
        menuClose
    fi
    if ((10#${reusableTo} > 3600)); then
        echoContent title "\n┌─ XHTTP XMUX 提醒 ──────────────────────────────────"
        menuLine "hMaxReusableSecs 超过 3600 可能触发部分中间盒旧连接清理"
        menuClose
    fi
    applyXHTTPConfigUpdate '.inbounds[0].streamSettings.xhttpSettings.xmux |= (
        (. // {}) | del(.maxConcurrency,.maxConnections) |
        . + {($limit):$limitRange,hMaxRequestTimes:$requestTimes,hMaxReusableSecs:$reusableSecs}
    )' "XHTTP XMUX 自定义范围已应用" --arg limit "${limit}" --arg limitRange "${limitFrom}-${limitTo}" \
        --arg requestTimes "${requestFrom}-${requestTo}" --arg reusableSecs "${reusableFrom}-${reusableTo}"
}

setXHTTPPathHost() {
    if [[ -n "${xhttpTlsPort:-}" ]]; then
        statusCard "XHTTP TLS" "路径和 Host 由 Nginx 与 Xray 共同使用，请在重装入口时修改"
        return 0
    fi
    local configFile currentPath currentHost newPath newHost values
    configFile=$(manageXHTTPConfigFile) || return 1
    values=$(jq -er '.inbounds[0].streamSettings.xhttpSettings |
        [.path, .host] | map(if . == null then "" elif type == "string" and
            (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid path or host") end) | join("\u001f")
    ' "${configFile}" 2>/dev/null) || { errorCard "读取 XHTTP 配置失败"; return 1; }
    IFS=$'\037' read -r currentPath currentHost <<<"${values}"
    autoRead xhttp_path "请输入 XHTTP path，[回车保持 ${currentPath}]:" newPath || return 1
    newPath=${newPath:-${currentPath}}
    if ! padmIsSafeRoutePath "${newPath}"; then
        errorCard "path 不合法"
        return 1
    fi
    autoRead xhttp_host "请输入 XHTTP host，[回车保持 ${currentHost}]:" newHost || return 1
    newHost=${newHost:-${currentHost}}
    if [[ -n "${newHost}" ]] && ! padmIsValidHostName "${newHost}"; then
        errorCard "host 不合法"
        return 1
    fi
    echoContent title "\n┌─ XHTTP path/host 提醒 ─────────────────────────────"
    menuLine "通常建议 host 与 Reality SNI 保持一致"
    menuLine "仅 CDN 域前置或特殊反代场景才需要改"
    menuClose
    applyXHTTPConfigUpdate '.inbounds[0].streamSettings.xhttpSettings.path = $path | .inbounds[0].streamSettings.xhttpSettings.host = $host' \
        "XHTTP path/host 已更新" --arg path "${newPath}" --arg host "${newHost}"
}

setXHTTPAdvancedParams() {
    local maxPost minInterval maxBuffered noGrpc noSse pf pt sf st
    readXHTTPRange "请输入 xPaddingBytes 范围" 100 1000 pf pt || return 1
    autoRead xhttp_max_post_bytes "请输入 packet-up 单个 POST 最大字节数[回车默认 1000000]:" maxPost || return 1
    maxPost=${maxPost:-1000000}
    [[ "${maxPost}" =~ ^[0-9]+$ ]] || { errorCard "数值参数必须是非负整数"; return 1; }
    autoRead xhttp_min_posts_interval "请输入 packet-up 客户端 POST 最小间隔毫秒[回车默认 30]:" minInterval || return 1
    minInterval=${minInterval:-30}
    [[ "${minInterval}" =~ ^[0-9]+$ ]] || { errorCard "数值参数必须是非负整数"; return 1; }
    autoRead xhttp_max_buffered_posts "请输入 packet-up 服务端最多缓存 POST 数[回车默认 30]:" maxBuffered || return 1
    maxBuffered=${maxBuffered:-30}
    [[ "${maxBuffered}" =~ ^[0-9]+$ ]] || { errorCard "数值参数必须是非负整数"; return 1; }
    readXHTTPRange "请输入 stream-up 服务端保活秒数范围" 20 80 sf st || return 1
    autoConfirm xhttp_disable_grpc_header "是否关闭 gRPC header 伪装？" n noGrpc || return 1
    autoConfirm xhttp_disable_sse_header "是否关闭 SSE response header？" n noSse || return 1
    applyXHTTPConfigUpdate '.inbounds[0].streamSettings.xhttpSettings.xPaddingBytes = $padding | .inbounds[0].streamSettings.xhttpSettings.scMaxEachPostBytes = $maxPost | .inbounds[0].streamSettings.xhttpSettings.scMinPostsIntervalMs = $minInterval | .inbounds[0].streamSettings.xhttpSettings.scMaxBufferedPosts = $maxBuffered | .inbounds[0].streamSettings.xhttpSettings.scStreamUpServerSecs = $streamSecs | .inbounds[0].streamSettings.xhttpSettings.noGRPCHeader = $noGrpc | .inbounds[0].streamSettings.xhttpSettings.noSSEHeader = $noSse' \
        "XHTTP 高级参数已更新" --arg padding "${pf}-${pt}" --argjson maxPost "${maxPost}" --argjson minInterval "${minInterval}" --argjson maxBuffered "${maxBuffered}" --arg streamSecs "${sf}-${st}" --argjson noGrpc "$([[ "${noGrpc}" == "y" ]] && echo true || echo false)" --argjson noSse "$([[ "${noSse}" == "y" ]] && echo true || echo false)"
}

setXHTTPDownloadSettings() {
    local defaultAlpn=h3
    [[ -z "${xhttpTlsPort:-}" ]] || defaultAlpn=h2
    local configFile address port security serverName host path alpn= mode publicKey shortId currentServerName currentPath values
    configFile=$(manageXHTTPConfigFile) || return 1
    values=$(jq -er '.inbounds[0].streamSettings |
        [(.realitySettings.serverNames[0] // .xhttpSettings.host), .xhttpSettings.path, .realitySettings.publicKey,
         (.realitySettings.shortIds | if .[1] == null then .[0] else .[1] end)] |
        map(if . == null then "" elif type == "string" and
            (any(explode[]; . < 32 or . == 127) | not) then . else error("invalid download defaults") end) | join("\u001f")
    ' "${configFile}" 2>/dev/null) || { errorCard "读取 XHTTP 配置失败"; return 1; }
    IFS=$'\037' read -r currentServerName currentPath publicKey shortId <<<"${values}"
    echoContent title "\n┌─ XHTTP 上下行分离风险 ─────────────────────────────"
    menuLine "上下行分离属于高级功能"
    menuLine "下行配置完全独立，填错会导致连接失败"
    menuClose
    autoRead xhttp_download_address "请输入下行入口 address/IP/域名:" address || return 1
    padmIsValidConnectAddress "${address}" || { errorCard "address 不合法"; return 1; }
    autoRead xhttp_download_port "请输入下行入口端口[回车默认 ${xhttpTlsPort:-443}]:" port || return 1
    port=${port:-${xhttpTlsPort:-443}}
    validPortNumber "${port}" || { errorCard "端口不合法"; return 1; }
    autoRead xhttp_download_security "请输入下行 security[tls/reality，回车默认 tls]:" security || return 1
    security=${security:-tls}
    [[ "${security}" == "tls" || "${security}" == "reality" ]] || { errorCard "security 仅支持 tls 或 reality"; return 1; }
    if [[ "${security}" == "reality" && -z "${publicKey}" ]]; then
        errorCard "下行 Reality 需要 publicKey；当前配置未找到，请先确认 Reality 密钥"
        return 1
    fi
    autoRead xhttp_download_server_name "请输入下行 serverName/SNI[回车默认 ${currentServerName}]:" serverName || return 1
    serverName=${serverName:-${currentServerName}}
    padmIsValidHostName "${serverName}" || { errorCard "serverName 不合法"; return 1; }
    autoRead xhttp_download_host "请输入下行 XHTTP host[回车默认 ${serverName}]:" host || return 1
    host=${host:-${serverName}}
    padmIsValidHostName "${host}" || { errorCard "host 不合法"; return 1; }
    autoRead xhttp_download_path "请输入下行 XHTTP path[回车默认沿用当前 path]:" path || return 1
    path=${path:-${currentPath}}
    padmIsSafeRoutePath "${path}" || { errorCard "path 不合法"; return 1; }
    if [[ "${security}" == "tls" ]]; then
        autoRead xhttp_download_alpn "请输入下行 ALPN[h2/h3，回车默认 ${defaultAlpn}]:" alpn || return 1
        alpn=${alpn:-${defaultAlpn}}
        [[ "${alpn}" == "h2" || "${alpn}" == "h3" ]] || { errorCard "ALPN 仅支持 h2 或 h3"; return 1; }
    fi
    autoRead xhttp_download_mode "请输入下行 mode[auto/stream-one/packet-up/stream-up，回车默认 auto]:" mode || return 1
    mode=${mode:-auto}
    [[ "${mode}" == "auto" || "${mode}" == "stream-one" || "${mode}" == "packet-up" || "${mode}" == "stream-up" ]] || { errorCard "mode 不合法"; return 1; }
    applyXHTTPConfigUpdate '.inbounds[0].streamSettings.xhttpSettings.downloadSettings = (
        {"address":$address,"port":$port,"network":"xhttp","security":$security,"xhttpSettings":{"host":$host,"path":$path,"mode":$mode}} +
        if $security == "reality" then
            {realitySettings:{"serverName":$serverName,"fingerprint":"chrome","show":false,"publicKey":$publicKey,"shortId":$shortId,"spiderX":"/"}}
        else {tlsSettings:{"serverName":$serverName,"alpn":[$alpn],"fingerprint":"chrome"}} end
    )' \
        "XHTTP 上下行分离配置已启用" --arg address "${address}" --argjson port "${port}" --arg security "${security}" --arg serverName "${serverName}" --arg host "${host}" --arg path "${path}" --arg alpn "${alpn}" --arg mode "${mode}" --arg publicKey "${publicKey}" --arg shortId "${shortId}"
}

disableXHTTPDownloadSettings() {
    applyXHTTPConfigUpdate 'del(.inbounds[0].streamSettings.xhttpSettings.downloadSettings)' "XHTTP 上下行分离配置已关闭"
}

manageXHTTPPresets() {
    local selectXHTTPPreset=
    while true; do
        echoContent title "\n┌─ XHTTP 场景预设 ───────────────────────────────────"
        menuLine "切换 mode 后请让客户端刷新订阅，尤其是启用独立下行时"
        menuRecommendedItem 1 "日常均衡" "auto + maxConcurrency=16-32"
        menuItem 2 "CDN 兼容" "packet-up + XMUX 跟随内核"
        menuItem 3 "流式上传" "stream-up + XMUX 跟随内核"
        menuItem 4 "每连接单请求测速" "auto + maxConcurrency=1"
        menuItem 5 "内核默认" "auto + XMUX 跟随内核"
        menuReturnItem 0 "返回 XHTTP 普通设置"
        menuClose
        menuReadChoice xhttp_preset_menu "请选择:" selectXHTTPPreset interactive || return 0
        case "${selectXHTTPPreset}" in
        1) setXHTTPPreset daily || true ;;
        2) setXHTTPPreset compatible || true ;;
        3) setXHTTPPreset stream || true ;;
        4) setXHTTPPreset single || true ;;
        5) setXHTTPPreset kernel || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

manageXHTTPMode() {
    local selectXHTTPMode=
    while true; do
        echoContent title "\n┌─ XHTTP mode 设置 ──────────────────────────────────"
        menuLine "切换 mode 后请让客户端刷新订阅，尤其是启用独立下行时"
        menuRecommendedItem 1 "auto" "推荐默认，由 Xray 自动选择"
        menuItem 2 "packet-up" "兼容性最强"
        menuItem 3 "stream-up" "流式上行，效率更高"
        menuReturnItem 0 "返回 XHTTP 普通设置"
        menuClose
        menuReadChoice xhttp_mode_menu "请选择:" selectXHTTPMode interactive || return 0
        case "${selectXHTTPMode}" in
        1) setXHTTPMode auto || true ;;
        2) setXHTTPMode packet-up || true ;;
        3) setXHTTPMode stream-up || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

manageXHTTPXmux() {
    local selectXHTTPXmux=
    while true; do
        echoContent title "\n┌─ XHTTP XMUX 设置 ──────────────────────────────────"
        menuItem 1 "日常随机复用" "maxConcurrency 16-32"
        menuItem 2 "每连接单请求测速" "maxConcurrency 1"
        menuItem 3 "自定义每连接并发" "maxConcurrency、请求数及复用时长"
        menuItem 4 "跟随内核" "清除客户端 XMUX 配置"
        menuItem 5 "自定义连接数" "maxConnections、请求数及复用时长"
        menuReturnItem 0 "返回 XHTTP 高级设置"
        menuClose
        menuReadChoice xhttp_xmux_menu "请选择:" selectXHTTPXmux interactive || return 0
        case "${selectXHTTPXmux}" in
        1) setXHTTPXmux '"16-32"' || true ;;
        2) setXHTTPXmux 1 || true ;;
        3) setXHTTPCustomXmux || true ;;
        4) clearXHTTPXmux || true ;;
        5) setXHTTPCustomXmux maxConnections || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

manageXHTTPNormal() {
    local selectXHTTPNormal=
    while true; do
        echoContent title "\n┌─ XHTTP 普通设置 ───────────────────────────────────"
        menuLine "日常或 CDN 场景可先选择预设"
        menuItem 1 "查看当前配置" "显示 mode、path、host、XMUX 与高级状态"
        menuItem 2 "场景预设" "日常、兼容、流式、测速、内核默认"
        menuItem 3 "mode 设置" "auto / packet-up / stream-up"
        menuItem 4 "CDN / H3 使用说明" "查看 Cloudflare、H3 和兼容性提示"
        menuReturnItem 0 "返回 XHTTP 管理"
        menuClose
        menuReadChoice xhttp_normal_menu "请选择:" selectXHTTPNormal interactive || return 0
        case "${selectXHTTPNormal}" in
        1) xhttpSettingsSummary || true ;;
        2) manageXHTTPPresets || true ;;
        3) manageXHTTPMode || true ;;
        4) showXHTTPUsageNotes ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

manageXHTTPAdvanced() {
    local selectXHTTPAdvanced=
    while true; do
        echoContent title "\n┌─ XHTTP 高级设置 ───────────────────────────────────"
        menuItem 1 "XMUX 设置" "日常、单并发或自定义范围"
        if [[ -n "${xhttpTlsPort:-}" ]]; then
            menuItem 2 "path / host 说明" "与 Nginx 前端共用，重装时修改"
        else
            menuItem 2 "path / host 设置" "CDN 域前置或特殊反代场景"
        fi
        menuItem 3 "header / packet / stream 参数" "xPadding、sc*、gRPC/SSE header"
        menuRecommendedItem 4 "恢复推荐默认值" "恢复 mode、XMUX 与高级推荐值"
        menuReturnItem 0 "返回 XHTTP 管理"
        menuClose
        menuReadChoice xhttp_advanced_menu "请选择:" selectXHTTPAdvanced interactive || return 0
        case "${selectXHTTPAdvanced}" in
        1) manageXHTTPXmux || true ;;
        2) setXHTTPPathHost || true ;;
        3) setXHTTPAdvancedParams || true ;;
        4) setXHTTPRecommendedDefaults || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

manageXHTTPExperiment() {
    local selectXHTTPExperiment=
    while true; do
        echoContent title "\n┌─ XHTTP 实验功能 ───────────────────────────────────"
        menuLine "请确认客户端和实际链路支持独立下行。下行参数填错会导致连接失败。"
        menuDangerItem 1 "启用上下行分离" "配置独立下行 downloadSettings"
        menuItem 2 "关闭上下行分离" "恢复使用同一个入口"
        menuReturnItem 0 "返回 XHTTP 管理"
        menuClose
        menuReadChoice xhttp_experiment_menu "请选择:" selectXHTTPExperiment interactive || return 0
        case "${selectXHTTPExperiment}" in
        1) setXHTTPDownloadSettings || true ;;
        2) disableXHTTPDownloadSettings || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

showXHTTPUsageNotes() {
    echoContent title "\n┌─ XHTTP 使用说明 ───────────────────────────────────"
    menuLine "1. 默认日常推荐：mode=auto，XMUX maxConcurrency=16-32"
    menuLine "2. 未知 CDN/反代不通时，优先尝试 packet-up"
    menuLine "3. Cloudflare 走 stream-up/H2 时，需确认 CF 面板开启 gRPC"
    menuLine "4. H3/QUIC 需要客户端、CDN 与 UDP 路径同时支持；订阅默认仍偏 H2 兼容"
    menuLine "5. 上下行分离适合上行/下行走不同入口或线路，属于高级功能"
    menuClose
}

manageXHTTP() {
    local selectXHTTPManageType= xhttpProtocol=2 xhttpTlsPort= xhttpConfigMatch=null
    readInstallType || return 1
    readInstallProtocolType || return 1
    if [[ "${coreInstallType}" != "1" ]] || ! currentProtocolHasAny 2 32; then
        errorCard "请先安装 Xray 的 VLESS Reality XHTTP（2）或 VLESS XHTTP TLS（32）"
        return 1
    fi
    if currentProtocolHas 32; then
        xhttpProtocol=32
        if currentProtocolHas 2; then
            echoContent title "\n┌─ 选择 XHTTP 入口 ──────────────────────────────────"
            menuItem 2 "VLESS Reality XHTTP" "Reality 直连"
            menuItem 32 "VLESS XHTTP TLS" "Nginx HTTPS 前端"
            menuReturnItem 0 "返回协议与入口"
            menuClose
            menuReadChoice xhttp_protocol "请选择:" xhttpProtocol interactive || return 0
            case "${xhttpProtocol}" in
            0) return 0 ;;
            2 | 32) ;;
            *) coreSelectionErrorCard "选择错误"; return 1 ;;
            esac
        fi
        if [[ "${xhttpProtocol}" == 32 ]]; then
            if readConfigHostPathUUID && validPortNumber "${currentPort:-}"; then
                xhttpTlsPort=${currentPort}
                xhttpConfigMatch=true
            else
                xhttpConfigMatch=false
            fi
        fi
    fi
    while true; do
        echoContent title "\n┌─ XHTTP 管理 ───────────────────────────────────────"
        menuLine "CDN 连接地址在「协议与入口 → CDN 入口管理」设置"
        if [[ "${xhttpConfigMatch}" != false ]] && ! xhttpSettingsSummary; then
            # 连入口都无法解析时，保留上级菜单的输入。
            xhttpNativeDiagnosticInput >/dev/null 2>&1 || return 1
            xhttpConfigMatch=false
        fi
        if [[ "${xhttpConfigMatch}" != false ]]; then
            menuItem 1 "普通设置" "状态、场景预设、mode 与使用说明"
            menuItem 2 "高级设置" "XMUX、path/host、header/packet/stream 参数"
            menuDangerItem 3 "实验功能" "为下行流量配置独立入口"
            menuRecommendedItem 4 "恢复推荐默认值" "恢复 mode、XMUX 与高级推荐值"
        elif [[ "${xhttpProtocol}" == 32 ]]; then
            menuLine "读取 XHTTP TLS 前端失败，请检查 Nginx 与 Xray 配置"
        else
            menuLine "读取 Reality XHTTP 参数失败，请检查 Xray 配置"
        fi
        menuItem 5 "链路诊断与客户端兼容性" "查看入口状态，可用客户端日志核对拨号模式"
        menuReturnItem 0 "返回协议与入口"
        menuClose
        menuReadChoice xhttp_manage_menu "请选择:" selectXHTTPManageType interactive || return 0

        if [[ "${xhttpConfigMatch}" == false && "${selectXHTTPManageType}" =~ ^[1-4]$ ]]; then
            coreSelectionErrorCard "XHTTP 入口配置不可用"
            continue
        fi
        case "${selectXHTTPManageType}" in
        1) manageXHTTPNormal || true ;;
        2) manageXHTTPAdvanced || true ;;
        3) manageXHTTPExperiment || true ;;
        4) setXHTTPRecommendedDefaults || true ;;
        5) showXHTTPDiagnostic || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}


hysteria2SettingsSummary() {
    local configFile=$1 port bandwidth obfs userCount values
    [[ -f "${configFile}" ]] || return 0
    values=$(jq -er '.inbounds[0] |
        [(.listen_port // ""),
         (if .ignore_client_bandwidth == true and (.up_mbps // 0) == 0 and (.down_mbps // 0) == 0 then "BBR（自适应）"
          else "Brutal（下行 \(.up_mbps // "") Mbps，上行 \(.down_mbps // "") Mbps）" end),
         (.obfs.type // "关闭"), (.users | length)] | map(tostring) | join("\u001f")
    ' "${configFile}" 2>/dev/null) || { errorCard "读取 Hysteria2 配置失败"; return 1; }
    IFS=$'\037' read -r port bandwidth obfs userCount <<<"${values}"
    menuLine "监听端口：${port}"
    menuLine "拥塞控制：${bandwidth}"
    menuLine "混淆：${obfs}"
    menuLine "用户数量：${userCount}"
}

hysteria2ConfigFile() {
    padmManagedFilePath "$(singBoxConfigShardDir)" 06_hysteria2_inbounds.json
}

refreshManagedProtocolSubscriptions() {
    refreshProtocolSubscriptions "$1" "${2:-已刷新公网订阅}" "${3:-已刷新本地订阅}" || return 1
    if [[ "${PADM_SKIP_CONTROLLER_REFRESH:-}" != "1" && "${PADM_CONTROL_SERVER:-}" != "1" ]] &&
        declare -F subscriptionNotifyControllerRefresh >/dev/null 2>&1; then
        subscriptionNotifyControllerRefresh || true
    fi
}

refreshHysteria2Subscriptions() {
    refreshManagedProtocolSubscriptions Hysteria2
}

hysteria2ConfigTestLog() {
    padmTmpFilePath padm-hysteria2-test.log
}

validateHysteria2ConfigUpdate() {
    local binary
    binary=$(coreSingBoxBinaryPath) || return 1
    coreExecutableFile "${binary}" || return 0
    singBoxMergeConfigForValidation "${binary}" "$(hysteria2ConfigTestLog)" check
}

reloadSingBoxProtocolCore() {
    runServiceAction sing-box restart
}

commitHysteria2ConfigUpdate() {
    local stagedFile=$1
    local successMessage=$2
    local configFile backupFile
    configFile=$(hysteria2ConfigFile)
    configFile=$(padmResolveManagedAbsolutePath "${configFile}") || { padmRemoveCleanupPath "${stagedFile}"; return 1; }
    [[ -f "${configFile}" ]] || {
        errorCard "未检测到 Hysteria2 配置，请先安装 Hysteria2"
        padmRemoveCleanupPath "${stagedFile}"
        return 1
    }
    backupFile="${configFile}.hysteria2.bak"
    configTransactionCommit "${configFile}" "${stagedFile}" "${backupFile}" validateHysteria2ConfigUpdate "Hysteria2 配置校验失败" "已回滚本次 Hysteria2 修改；排查日志：$(hysteria2ConfigTestLog)" "${successMessage}" refreshHysteria2Subscriptions reloadSingBoxProtocolCore
}

applyHysteria2ConfigUpdate() {
    local configFile
    configFile=$(hysteria2ConfigFile) || return 1
    applyManagedJsonConfigUpdate "${configFile}" hysteria2 "写入 Hysteria2 配置失败，已取消" commitHysteria2ConfigUpdate "$@"
}

readHysteria2Bandwidth() {
    local prompt=$1 defaultValue=$2 resultVar=$3 input
    while true; do
        autoRead hysteria_bandwidth_value "${prompt}[回车默认 ${defaultValue} Mbps]:" input || return 1
        input=${input:-${defaultValue}}
        if [[ "${input}" =~ ^[0-9]{1,6}$ ]] && ((10#${input} > 0)); then
            printf -v "${resultVar}" '%s' "${input}"
            return 0
        fi
        errorCard "带宽必须是大于 0 的整数 Mbps"
    done
}

setHysteria2BandwidthMode() {
    local mode=$1 download upload values
    case "${mode}" in
    bbr)
        applyHysteria2ConfigUpdate 'del(.inbounds[0].up_mbps, .inbounds[0].down_mbps) | .inbounds[0].ignore_client_bandwidth = true' "Hysteria2 已切换为 BBR 自适应"
        ;;
    brutal)
        values=$(jq -er '.inbounds[0] | [.up_mbps // 100, .down_mbps // 50] | @tsv' "$(hysteria2ConfigFile)") || return 1
        IFS=$'\t' read -r download upload <<<"${values}"
        readHysteria2Bandwidth "客户端下行带宽（服务端→客户端）" "${download}" download || return 1
        readHysteria2Bandwidth "客户端上行带宽（客户端→服务端）" "${upload}" upload || return 1
        applyHysteria2ConfigUpdate ".inbounds[0] |= (del(.ignore_client_bandwidth) | .up_mbps = ${download} | .down_mbps = ${upload})" "Hysteria2 已切换为 Brutal（下行 ${download} Mbps，上行 ${upload} Mbps）"
        ;;
    *)
        return 1
        ;;
    esac
}

manageHysteria2Bandwidth() {
    local configFile selectMode currentMode
    configFile=$(hysteria2ConfigFile) || return 1
    while true; do
        currentMode=$(jq -er '.inbounds[0] | if .ignore_client_bandwidth == true and (.up_mbps // 0) == 0 and (.down_mbps // 0) == 0 then "bbr" else "brutal" end' "${configFile}" 2>/dev/null) ||
            { errorCard "读取 Hysteria2 配置失败"; return 1; }
        echoContent title "\n┌─ Hysteria2 拥塞模式 ───────────────────────────────"
        menuLine "当前模式：${currentMode}"
        menuItem 1 "Brutal" "适合稳定线路，需填写上下行速率"
        menuRecommendedItem 2 "BBR" "适合移动或带宽波动的线路"
        menuReturnItem 0 "返回 Hysteria2 管理"
        menuClose
        menuReadChoice hysteria_bandwidth_manage_menu "请选择:" selectMode interactive || return 0
        case "${selectMode}" in
        1) setHysteria2BandwidthMode brutal || true ;;
        2) setHysteria2BandwidthMode bbr || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

# hysteria管理
manageHysteria() {
    local hysteria2Status installHysteria2Status configFile refreshInstallState=true
    while true; do
        if [[ "${refreshInstallState}" == "true" ]]; then
            readInstallType || return 1
            readInstallProtocolType || return 1
            refreshInstallState=false
        fi
        hysteria2Status=
        echoContent title "\n┌─ Hysteria2 管理 ───────────────────────────────────"
        menuLine "使用 sing-box，可与现有 Xray 并行运行"
        configFile=$(hysteria2ConfigFile) || return 1
        if [[ -n "${singBoxConfigPath}" && -f "${configFile}" ]]; then
            hysteria2SettingsSummary "${configFile}" || return 1
            menuItem 1 "重新安装" "重建 Hysteria2 入站配置"
            menuItem 2 "卸载" "移除 Hysteria2 入站配置"
            menuItem 3 "端口跳跃管理" "配置 UDP 端口跳跃转发"
            menuItem 4 "拥塞模式" "切换 Brutal 固定带宽或 BBR 自适应"
            hysteria2Status=true
        else
            menuItem 1 "安装 Hysteria2"
        fi
        menuReturnItem 0 "返回协议与入口"
        menuClose
        menuReadChoice hysteria_menu "请选择:" installHysteria2Status interactive || return 0
        if [[ "${installHysteria2Status}" == "1" ]]; then
            singBoxHysteria2Install || true
            refreshInstallState=true
        elif [[ "${installHysteria2Status}" == "2" && "${hysteria2Status}" == "true" ]]; then
            unInstallSingBox hysteria2 || true
            refreshInstallState=true
        elif [[ "${installHysteria2Status}" == "3" && "${hysteria2Status}" == "true" ]]; then
            portHoppingMenu hysteria2 || true
        elif [[ "${installHysteria2Status}" == "4" && "${hysteria2Status}" == "true" ]]; then
            manageHysteria2Bandwidth || true
        elif [[ "${installHysteria2Status}" == "0" ]]; then
            return 0
        else
            coreSelectionErrorCard "选择错误"
        fi
    done
}


# TUIC 管理
tuicConfigFile() {
    padmManagedFilePath "$(singBoxConfigShardDir)" 09_tuic_inbounds.json
}

tuicSettingsSummary() {
    local configFile algorithm authTimeout heartbeat zeroRtt port userCount values
    configFile=$(tuicConfigFile) || return 1
    if [[ ! -f "${configFile}" ]]; then
        menuLine "当前状态：未检测到 Tuic 配置"
        return 0
    fi
    values=$(jq -er '.inbounds[0] |
        [(.listen_port // ""), (.congestion_control // "cubic"), (.auth_timeout // "3s"),
         (.heartbeat // "10s"), (.zero_rtt_handshake // false), (.users | length)] |
        map(tostring) | join("\u001f")
    ' "${configFile}" 2>/dev/null) || { errorCard "读取 Tuic 配置失败"; return 1; }
    IFS=$'\037' read -r port algorithm authTimeout heartbeat zeroRtt userCount <<<"${values}"
    menuLine "监听端口：${port}"
    menuLine "拥塞控制：${algorithm}"
    menuLine "连接参数：auth_timeout=${authTimeout}；heartbeat=${heartbeat}"
    menuLine "0-RTT：${zeroRtt}（默认关闭，开启会增加重放风险）"
    menuLine "用户数量：${userCount}"
}

refreshTuicSubscriptions() {
    refreshManagedProtocolSubscriptions Tuic
}

validateTuicConfigUpdate() {
    local binary
    binary=$(coreSingBoxBinaryPath) || return 1
    coreExecutableFile "${binary}" || return 0
    singBoxMergeConfigForValidation "${binary}" "$(tuicConfigTestLog)" check
}

tuicConfigTestLog() {
    padmTmpFilePath padm-tuic-test.log
}

commitTuicConfigUpdate() {
    local stagedFile=$1
    local successMessage=$2
    local configFile backupFile
    configFile=$(tuicConfigFile)
    configFile=$(padmResolveManagedAbsolutePath "${configFile}") || { padmRemoveCleanupPath "${stagedFile}"; return 1; }
    if [[ ! -f "${configFile}" ]]; then
        errorCard "未检测到 Tuic 配置，请先安装 Tuic"
        padmRemoveCleanupPath "${stagedFile}"
        return 1
    fi
    backupFile="${configFile}.tuic.bak"
    configTransactionCommit "${configFile}" "${stagedFile}" "${backupFile}" validateTuicConfigUpdate "Tuic 配置校验失败" "已回滚本次 Tuic 修改；排查日志：$(tuicConfigTestLog)" "${successMessage}" refreshTuicSubscriptions reloadSingBoxProtocolCore
}

applyTuicConfigUpdate() {
    local configFile
    configFile=$(tuicConfigFile) || return 1
    applyManagedJsonConfigUpdate "${configFile}" tuic "写入 Tuic 配置失败，已取消" commitTuicConfigUpdate "$@"
}

setTuicCongestionControl() {
    local algorithm=$1
    applyTuicConfigUpdate ".inbounds[0].congestion_control = \"${algorithm}\"" "Tuic 拥塞控制已切换为 ${algorithm}"
}

readTuicDuration() {
    local prompt=$1
    local defaultValue=$2
    local resultVar=$3 input
    autoRead tuic_duration "${prompt}[回车默认 ${defaultValue}]：" input || return 1
    input=${input:-${defaultValue}}
    if [[ ! "${input}" =~ ^[0-9]+(ms|s|m|h)$ ]]; then
        errorCard "时间格式错误，应为 300ms、3s、10s、1m 这类格式"
        return 1
    fi
    printf -v "${resultVar}" '%s' "${input}"
}

setTuicConnectionParams() {
    local configFile authTimeout heartbeat values
    configFile=$(tuicConfigFile) || return 1
    values=$(jq -er '.inbounds[0] | [.auth_timeout, .heartbeat] |
        if all(.[]; . == null or (type == "string" and (any(explode[]; . < 32 or . == 127) | not))) then
            [.[0] // "3s", .[1] // "10s"] | join("\u001f") else error("invalid connection defaults") end' \
        "${configFile}" 2>/dev/null) || { errorCard "读取 Tuic 配置失败"; return 1; }
    IFS=$'\037' read -r authTimeout heartbeat <<<"${values}"
    readTuicDuration "请输入认证超时时间 auth_timeout" "${authTimeout}" authTimeout || return 1
    readTuicDuration "请输入心跳间隔 heartbeat" "${heartbeat}" heartbeat || return 1
    applyTuicConfigUpdate '.inbounds[0].auth_timeout = $authTimeout | .inbounds[0].heartbeat = $heartbeat' \
        "Tuic 连接参数已更新" --arg authTimeout "${authTimeout}" --arg heartbeat "${heartbeat}"
}

setTuicZeroRtt() {
    local enabled=$1 confirmZeroRtt
    if [[ "${enabled}" == "true" ]]; then
        warnCard \
            "0-RTT 可以减少握手往返，但上游文档明确提示存在重放攻击风险" \
            "除非你清楚客户端兼容性和风险边界，否则建议保持关闭"
        autoConfirm tuic_zero_rtt_confirm "确认启用 Tuic 0-RTT？" n confirmZeroRtt || return 1
        [[ "${confirmZeroRtt}" == "y" ]] || return 0
    fi
    applyTuicConfigUpdate ".inbounds[0].zero_rtt_handshake = ${enabled}" "Tuic 0-RTT 已设置为 ${enabled}"
}

setTuicRecommendedDefaults() {
    applyTuicConfigUpdate '.inbounds[0].congestion_control = "cubic" | .inbounds[0].auth_timeout = "3s" | .inbounds[0].heartbeat = "10s" | .inbounds[0].zero_rtt_handshake = false' "Tuic 已恢复 sing-box 推荐默认值"
}

manageTuicCongestionControl() {
    local selectTuicCongestion=
    while true; do
        echoContent title "\n┌─ Tuic 拥塞控制 ────────────────────────────────────"
        menuRecommendedItem 1 "cubic" "默认推荐"
        menuItem 2 "bbr" "可用于高带宽或长距离链路"
        menuItem 3 "new_reno" "侧重兼容性"
        menuReturnItem 0 "返回 Tuic 管理"
        menuClose
        menuReadChoice tuic_congestion_menu "请选择:" selectTuicCongestion interactive || return 0
        case "${selectTuicCongestion}" in
        1) setTuicCongestionControl cubic || true ;;
        2) setTuicCongestionControl bbr || true ;;
        3) setTuicCongestionControl new_reno || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

manageTuicAdvanced() {
    local selectTuicAdvanced=
    while true; do
        echoContent title "\n┌─ Tuic 高级设置 ────────────────────────────────────"
        menuLine "保存后会校验并重新加载 sing-box 配置"
        menuItem 1 "连接参数" "设置 auth_timeout 与 heartbeat"
        menuDangerItem 2 "启用 0-RTT" "减少握手延迟，增加重放风险"
        menuRecommendedItem 3 "关闭 0-RTT"
        menuRecommendedItem 4 "恢复推荐默认值" "cubic、3s、10s、0-RTT 关闭"
        menuReturnItem 0 "返回 Tuic 管理"
        menuClose
        menuReadChoice tuic_advanced_menu "请选择:" selectTuicAdvanced interactive || return 0
        case "${selectTuicAdvanced}" in
        1) setTuicConnectionParams || true ;;
        2) setTuicZeroRtt true || true ;;
        3) setTuicZeroRtt false || true ;;
        4) setTuicRecommendedDefaults || true ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
}

manageTuic() {
    local tuicStatus installTuicStatus configFile refreshInstallState=true
    while true; do
        if [[ "${refreshInstallState}" == "true" ]]; then
            readInstallType || return 1
            readInstallProtocolType || return 1
            refreshInstallState=false
        fi
        tuicStatus=
        echoContent title "\n┌─ Tuic 管理 ────────────────────────────────────────"
        menuLine "使用 sing-box，可与现有 Xray 并行运行"
        configFile=$(tuicConfigFile) || return 1
        if [[ -n "${singBoxConfigPath}" && -f "${configFile}" ]]; then
            tuicSettingsSummary || return 1
            menuItem 1 "重新安装" "重建 Tuic 入站配置"
            menuItem 2 "卸载" "移除 Tuic 入站配置"
            menuItem 3 "端口范围转发管理" "配置 UDP 端口范围转发；客户端自动换端口仍未开放"
            menuItem 4 "拥塞控制" "cubic / bbr / new_reno"
            menuItem 5 "高级设置" "auth_timeout、heartbeat、0-RTT"
            menuRecommendedItem 6 "恢复推荐默认值" "cubic、3s、10s、0-RTT 关闭"
            tuicStatus=true
        else
            menuItem 1 "安装 Tuic"
        fi
        menuReturnItem 0 "返回协议与入口"
        menuClose
        menuReadChoice tuic_menu "请选择:" installTuicStatus interactive || return 0
        if [[ "${installTuicStatus}" == "1" ]]; then
            singBoxTuicInstall || true
            refreshInstallState=true
        elif [[ "${installTuicStatus}" == "2" && "${tuicStatus}" == "true" ]]; then
            unInstallSingBox tuic || true
            refreshInstallState=true
        elif [[ "${installTuicStatus}" == "3" && "${tuicStatus}" == "true" ]]; then
            portHoppingMenu tuic || true
        elif [[ "${installTuicStatus}" == "4" && "${tuicStatus}" == "true" ]]; then
            manageTuicCongestionControl || true
        elif [[ "${installTuicStatus}" == "5" && "${tuicStatus}" == "true" ]]; then
            manageTuicAdvanced || true
        elif [[ "${installTuicStatus}" == "6" && "${tuicStatus}" == "true" ]]; then
            setTuicRecommendedDefaults || true
        elif [[ "${installTuicStatus}" == "0" ]]; then
            return 0
        else
            coreSelectionErrorCard "选择错误"
        fi
    done
}
