#!/usr/bin/env bash

# 核心模板复用运行时目录，写入、备份和服务读取保持一致。
xrayTemplateConfigDir() {
    coreXrayConfigDir
}

xrayTemplateConfigFile() {
    padmManagedFilePath "$(xrayTemplateConfigDir)" "$1"
}

removeCoreTemplateConfigFiles() {
    local fileResolver=$1
    shift
    local fileName targetFile status=0

    for fileName in "$@"; do
        targetFile=$("${fileResolver}" "${fileName}") || return 1
        removeManagedFileIfPresent "${targetFile}" || status=1
    done
    return "${status}"
}

removeXrayTemplateConfigFiles() {
    removeCoreTemplateConfigFiles xrayTemplateConfigFile "$@"
}

singBoxTemplateConfigDir() {
    printf '%s\n' "${PADM_SINGBOX_CONFIG_DIR:-/etc/padm/sing-box/conf/config}"
}

singBoxTemplateConfigFile() {
    padmManagedFilePath "$(singBoxTemplateConfigDir)" "$1"
}

removeSingBoxTemplateConfigFiles() {
    removeCoreTemplateConfigFiles singBoxTemplateConfigFile "$@"
}

coreTemplateValidateManualAccountName() {
    local accountName=$1
    local baseName
    baseName=$(stripClientNameSuffix "${accountName}") || return 1
    if [[ "${baseName}" == sub_* ]]; then
        errorCard "用户名不能使用 sub_ 开头，该前缀由订阅同步保留"
        return 1
    fi
    if ! validAccountNameValue "${baseName}"; then
        errorCard "用户名格式不合法，仅支持英文、数字及 . _ ~ @ + = : -"
        return 1
    fi
}

# 两核共享用户输入；采集成功前不替换现有用户。
coreTemplateCollectInitialClients() {
    local core=$1 passwordMode=${2:-false} inputsOnly=${3:-false}
    local hasExistingClients=false historyChoice= storedCredentials= storedCredential=
    local credential= username= clients label=UUID suffix=VLESS_TCP/TLS_Vision
    local requiresUuid=true requiresTuicPassword=false
    if [[ "${core}" == sing-box ]] && protocolSelectionIncludes "${selectCustomInstallType:-}" 31; then
        requiresTuicPassword=true
    fi
    if [[ "${passwordMode}" == true ]] ||
        ! protocolSelectionRequiresUuid "${selectCustomInstallType:-}"; then
        requiresUuid=false
        label="用户密码"
    fi
    if [[ "${passwordMode}" == "true" ]]; then
        label="Hysteria2 密码"
        suffix=singbox_hysteria2
        jq -e 'type == "array" and length > 0' <<<"${currentClients:-[]}" >/dev/null 2>&1 && hasExistingClients=true
    elif [[ -n "${currentUUID:-}" ]] ||
        jq -e 'type == "array" and length > 0' <<<"${currentClients:-[]}" >/dev/null 2>&1; then
        hasExistingClients=true
    fi

    if [[ "${hasExistingClients}" == "true" ]]; then
        while [[ -z "${lastInstallationConfig:-}" && -z "${AUTO_INSTALL:-}" ]]; do
            menuReadChoice core_history_user "是否复用现有用户配置？[Y/n，回车保留]:" historyChoice true || return 1
            case "${historyChoice}" in
            "" | y | Y | yes | YES | Yes | true | TRUE | True | 1) break ;;
            n | N | no | NO | No | false | FALSE | False | 0) hasExistingClients=false; break ;;
            *)
                errorCard "请输入 y 保留用户配置，或 n 新建用户"
                ;;
            esac
        done
        if [[ "${hasExistingClients}" == "true" ]]; then
            if ! jq -e --arg core "${core}" --argjson tuic "${requiresTuicPassword}" '
                type == "array" and length > 0 and all(.[];
                    type == "object" and
                    ((if $core == "xray" then .id // .uuid // .password else .uuid // .id // .password end) |
                        type == "string" and length > 0) and
                    ((if $core == "xray" then .email // .name // .username else .name // .email // .username end) |
                        type == "string" and length > 0) and
                    ($tuic == false or ((.password // .uuid // .id) | type == "string" and length > 0))
                )
            ' <<<"${currentClients:-[]}" >/dev/null 2>&1; then
                errorCard "现有用户配置不完整；请保留原配置，选择新建用户或指定 --reuse-last no"
                return 1
            fi
            if [[ -n "${AUTO_UUID:-}${AUTO_USER:-}" ]] &&
                ! jq -e --arg uuid "${AUTO_UUID:-}" --arg user "$(stripClientNameSuffix "${AUTO_USER:-}")" \
                    --arg suffixes "$(clientNameSuffixRegex)" --arg core "${core}" '
                    any(.[];
                        ($uuid == "" or (if $core == "xray" then .id // .uuid // .password // "" else .uuid // .id // .password // "" end) == $uuid) and
                        ($user == "" or ((if $core == "xray" then .email // .name // .username // "" else .name // .email // .username // "" end) | sub("-(" + $suffixes + ")$"; "")) == $user)
                    )' <<<"${currentClients}" >/dev/null 2>&1; then
                errorCard "初始用户参数与现有用户不匹配；保留历史用户请省略 --uuid/--user，重新创建用户请指定 --reuse-last no"
                return 1
            fi
            if [[ "${requiresUuid}" == true ]]; then
                storedCredentials=$(jq -r --arg core "${core}" '.[] |
                    if $core == "xray" then .id // .uuid // .password // "" else .uuid // .id // .password // "" end
                ' <<<"${currentClients}") || return 1
                while IFS= read -r storedCredential; do
                    if ! validUuidValue "${storedCredential}"; then
                        errorCard "现有用户密码不是 UUID，不能复用到所选协议；请保留原配置并单独创建兼容用户"
                        return 1
                    fi
                done <<<"${storedCredentials}"
            fi
            successCard "已复用现有用户配置"
            return 0
        fi
    fi

    while true; do
        if [[ -n "${AUTO_UUID:-}" ]]; then
            credential=${AUTO_UUID}
        else
            menuReadChoice core_init_uuid "${label}[回车随机]:" credential true || return 1
        fi
        if [[ -z "${credential}" ]]; then
            credential=$(generateRandomUuidValue) || { errorCard "${label}生成失败"; return 1; }
            [[ "${requiresUuid}" != true ]] || validUuidValue "${credential}" || { errorCard "UUID 生成失败"; return 1; }
        fi
        if [[ "${requiresUuid}" != true ]] || validUuidValue "${credential}"; then
            break
        fi
        errorCard "UUID 格式不合法"
        [[ -z "${AUTO_UUID:-}" && -z "${AUTO_INSTALL:-}" ]] || return 1
    done

    while true; do
        username=
        if [[ -n "${AUTO_USER:-}" ]]; then
            username=${AUTO_USER}
        elif [[ -z "${AUTO_INSTALL:-}" ]]; then
            menuReadChoice core_init_username "用户名[回车随机]:" username true || return 1
        fi
        if [[ -z "${username}" ]]; then
            if validUuidValue "${credential}"; then
                username="$(defaultRandomUserNameFromUuid "${credential}")-${suffix}"
            else
                username="padm-user-${suffix}"
                [[ "${passwordMode}" != true ]] || username="padm-hysteria2-${suffix}"
            fi
        fi
        coreTemplateValidateManualAccountName "${username}" && break
        [[ -z "${AUTO_USER:-}" && -z "${AUTO_INSTALL:-}" ]] || return 1
    done

    # 新机器此时可能没有 jq，先保留本次安装局部输入，工具就绪后再生成 JSON。
    if [[ "${inputsOnly}" == true ]]; then
        AUTO_UUID=${credential}
        AUTO_USER=${username}
        currentUUID=
        currentClients=
        return 0
    fi

    if [[ "${core}" == "xray" ]]; then
        clients=$(jq -nc --arg uuid "${credential}" --arg add "${add:-}" --arg email "${username}" '[{id:$uuid,add:$add,flow:"xtls-rprx-vision",email:$email}]') || return 1
    elif [[ "${passwordMode}" == "true" ]]; then
        clients=$(jq -nc --arg password "${credential}" --arg name "${username}" '[{password:$password,name:$name}]') || return 1
    else
        clients=$(jq -nc --arg uuid "${credential}" --arg name "${username}" '[{uuid:$uuid,flow:"xtls-rprx-vision",name:$name}]') || return 1
    fi
    currentClients=${clients}
    echoContent green "\n ${username}:${credential}"
}

coreTemplateConfigBackupCreate() {
    local resultVar=$1
    local core=$2
    local configDir fileName targetPath
    local -a fileNames=()
    local -a targets=()

    case "${core}" in
    xray)
        configDir=$(xrayTemplateConfigDir)
        fileNames=(
            00_log.json 02_VLESS_TCP_inbounds.json 03_VLESS_WS_inbounds.json
            04_trojan_GRPc_inbounds.json 04_trojan_TCP_inbounds.json 05_VMess_WS_inbounds.json
            06_VLESS_GRPc_inbounds.json 07_VLESS_vision_reality_inbounds.json
            08_VLESS_vision_gRPC_inbounds.json 09_routing.json 11_dns.json
            11_VMess_HTTPUpgrade_inbounds.json 12_policy.json 12_VLESS_XHTTP_inbounds.json
            32_VLESS_XHTTP_TLS_inbounds.json
            28_trojan_TCP_direct_inbounds.json z_direct_outbound.json blackhole_out.json
            wireguard_out_IPv4_route.json wireguard_out_IPv6_route.json wireguard_outbound.json
            IPv4_out.json IPv6_out.json socks5_outbound.json wireguard_out_IPv6.json
            wireguard_out_IPv4.json
        )
        ;;
    sing-box)
        configDir=$(singBoxTemplateConfigDir)
        fileNames=(
            02_VLESS_TCP_inbounds.json 03_VLESS_WS_inbounds.json 05_VMess_WS_inbounds.json
            06_hysteria2_inbounds.json 07_VLESS_vision_reality_inbounds.json
            08_VLESS_vision_gRPC_inbounds.json 09_tuic_inbounds.json 10_naive_inbounds.json
            11_VMess_HTTPUpgrade_inbounds.json 13_anytls_inbounds.json 14_stats_api.json
            28_trojan_TCP_direct_inbounds.json 30_shadowsocks_inbounds.json sniff.json
            wireguard_endpoints_IPv4_route.json wireguard_endpoints_IPv6_route.json
            wireguard_endpoints_IPv4.json wireguard_endpoints_IPv6.json IPv4_out.json
            IPv6_out.json IPv6_route.json block.json cn_block_outbound.json cn_block_route.json
            01_direct_outbound.json socks5_outbound.json block_domain_outbound.json dns.json
        )
        ;;
    *) return 1 ;;
    esac

    configDir=$(padmRequireSafeAbsolutePath "${configDir%/}") || return 1
    if [[ -d "${configDir}" ]]; then
        for targetPath in "${configDir}"/*.json; do
            [[ -f "${targetPath}" || -L "${targetPath}" ]] || continue
            targets+=("${targetPath}")
        done
    fi
    for fileName in "${fileNames[@]}"; do
        targetPath=$(padmManagedFilePath "${configDir}" "${fileName}") || return 1
        targets+=("${targetPath}")
    done

    if [[ "${core}" == "sing-box" ]]; then
        targetPath=$(singBoxMergedConfigFile) || return 1
        targets+=("${targetPath}")
    fi

    if [[ "${core}" == "sing-box" ]] && declare -F realityKeyFile >/dev/null 2>&1; then
        targetPath=$(realityKeyFile) || return 1
        targets+=("${targetPath}")
    fi

    local -a nginxFiles=()
    if [[ "${core}" == "sing-box" ]]; then
        nginxFiles=(default.conf sing_box_VMess_HTTPUpgrade.conf)
    fi
    if [[ "${PADM_CORE_SWITCH_TRANSACTION_ACTIVE:-}" == true ]] &&
        { [[ "${PADM_CORE_INSTALL_HAS_XHTTP_FRONT:-false}" == true || -z "${selectCustomInstallType:-}" ]] ||
            protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; }; then
        # 端口检测成功也会清理入口，外层安装失败仍需恢复整套 Nginx 承接配置。
        nginxFiles=(default.conf alone.conf sing_box_VMess_HTTPUpgrade.conf subscribe.conf checkPortOpen.conf)
        targets+=("$(realityStreamSplitConfFile)" "$(realityStreamSplitStateFile)")
        targetPath=$(realityStreamSplitNginxConf)
        [[ -z "${targetPath}" ]] || targets+=("${targetPath}")
    fi
    if [[ -n "${nginxConfigPath:-}" ]]; then
        for fileName in "${nginxFiles[@]}"; do
            targetPath=$(nginxConfigFilePath "${fileName}") || return 1
            targets+=("${targetPath}")
        done
    fi

    if declare -F realityEntryHostFile >/dev/null 2>&1; then
        targetPath=$(realityEntryHostFile) || return 1
    else
        targetPath=${PADM_REALITY_ENTRY_HOST_FILE:-/etc/padm/reality_entry_host}
    fi
    targets+=("${targetPath}")

    checkLogBackupCreate "${resultVar}" "${targets[@]}"
}

coreTemplateRestoreServiceState() {
    local service=$1
    local wasRunning=$2
    local restartRunning=${3:-false}
    local runningFunction handleFunction
    case "${service}" in
    xray)
        runningFunction=xrayRunning
        handleFunction=handleXray
        ;;
    sing-box)
        runningFunction=singBoxRunning
        handleFunction=handleSingBox
        ;;
    *) return 1 ;;
    esac

    if [[ "${wasRunning}" == "true" ]]; then
        if "${runningFunction}"; then
            [[ "${restartRunning}" == "true" ]] || return 0
            runCoreServiceActionAllowFailure "${handleFunction}" stop || return 1
        fi
        runCoreServiceActionAllowFailure "${handleFunction}" start
    else
        runCoreServiceActionAllowFailure "${handleFunction}" stop
    fi
}

coreSwitchCleanupBackupCreate() {
    local resultVar=$1
    local core=$2
    local targetPath
    local -a targets=()

    case "${core}" in
    xray)
        targets=("$(singBoxMergedConfigFile)" "$(singBoxConfigShardDir)")
        ;;
    sing-box)
        targets=("$(coreXrayInstallDir)")
        ;;
    *) return 1 ;;
    esac

    for targetPath in "${targets[@]}"; do
        if [[ -e "${targetPath}" || -L "${targetPath}" ]]; then
            adapterCreateManagedRollbackBackup "${resultVar}" "${targets[@]}"
            return $?
        fi
    done
    printf -v "${resultVar}" '%s' ''
}

coreSwitchConfigTransaction() {
    local PADM_CORE_SWITCH_TRANSACTION_ACTIVE=true
    local PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR=
    coreInstallConfigTransaction "$@"
}

coreInstallConfigTransaction() {
    local PADM_CORE_INSTALL_TRANSACTION_ACTIVE=true
    local PADM_CORE_INSTALL_SERVICE_BACKUP_DIR=
    local PADM_CORE_INSTALL_SERVICE_NAME=
    local PADM_CORE_INSTALL_SERVICE_WAS_ENABLED=false
    coreTemplateConfigTransaction "$@"
}

coreTemplateConfigTransaction() {
    local core=$1
    local operation=$2
    shift 2
    if [[ "${PADM_CORE_TEMPLATE_TRANSACTION_ACTIVE:-}" == "true" ]]; then
        "${operation}" "$@"
        return $?
    fi

    local backupDir=
    local rc=0
    local xrayWasRunning=false
    local singBoxWasRunning=false
    local xrayRestartRunning=false
    local singBoxRestartRunning=false
    local manageNginx=false nginxWasRunning=false nginxStartupWasEnabled=
    local oldStartupService= oldStartupWasEnabled=false
    local statsBinaryBackupDir= statsBinary= statsCronet=
    local title="Xray 配置初始化"
    [[ "${core}" == "sing-box" ]] && title="sing-box 配置初始化"
    [[ "${core}" == "xray" ]] && xrayRestartRunning=true
    [[ "${core}" == "sing-box" ]] && singBoxRestartRunning=true
    if [[ "${PADM_CORE_SWITCH_TRANSACTION_ACTIVE:-}" == true ]] &&
        { [[ "${PADM_CORE_INSTALL_HAS_XHTTP_FRONT:-false}" == true || -z "${selectCustomInstallType:-}" ]] ||
            protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; }; then
        manageNginx=true
        nginxRunning && nginxWasRunning=true
    fi

    # 统计版自动替换发生在子 shell，外层须保存旧文件供后续安装失败时恢复。
    if [[ "${core}" == "sing-box" && "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == true ]] &&
        singBoxInstalled && [[ "$(singBoxV2rayApiCapability)" != supported ]]; then
        statsBinary=$(coreSingBoxBinaryPath)
        statsCronet=$(coreSingBoxCronetPath)
        validateCoreInstallTargetPath "${statsBinary}" "sing-box" || return 1
        validateCoreInstallTargetPath "${statsCronet}" "sing-box cronet依赖" || return 1
        if ! padmCreateTmpRootPath statsBinaryBackupDir padm-core-install-binary.XXXXXX -d ||
            ! backupManagedFileToPath "${statsBinary}" "${statsBinaryBackupDir}/sing-box" 755 ||
            { [[ -f "${statsCronet}" ]] && ! backupManagedFileToPath "${statsCronet}" "${statsBinaryBackupDir}/libcronet.so" 644; }; then
            [[ -z "${statsBinaryBackupDir}" ]] || padmRemoveCleanupPath "${statsBinaryBackupDir}"
            errorCard "${title}二进制备份失败，已取消修改"
            return 1
        fi
    fi
    coreTemplateConfigBackupCreate backupDir "${core}" || {
        [[ -z "${statsBinaryBackupDir}" ]] || padmRemoveCleanupPath "${statsBinaryBackupDir}"
        errorCard "${title}备份失败，已取消修改"
        return 1
    }
    if [[ "${PADM_CORE_SWITCH_TRANSACTION_ACTIVE:-}" == "true" ]] &&
        ! coreSwitchCleanupBackupCreate PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR "${core}"; then
        padmRemoveCleanupPath "${backupDir}"
        [[ -z "${statsBinaryBackupDir}" ]] || padmRemoveCleanupPath "${statsBinaryBackupDir}"
        errorCard "旧核心备份失败，已取消核心切换"
        return 1
    fi
    if [[ "${core}" == "xray" || "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == "true" ]] && xrayRunning; then
        xrayWasRunning=true
    fi
    if [[ "${core}" == "sing-box" || "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == "true" ]] && singBoxRunning; then
        singBoxWasRunning=true
    fi
    if [[ "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == true ]]; then
        oldStartupService=sing-box
        [[ "${core}" != sing-box ]] || oldStartupService=xray
        coreStartupServiceEnabled "${oldStartupService}" && oldStartupWasEnabled=true
        # 依赖安装阶段可能已经启用 Nginx，须在进入安装操作之前记录原状态。
        if protocolSelectionHasAny "${selectCustomInstallType:-}" 32; then
            nginxStartupWasEnabled=false
            coreStartupServiceEnabled nginx && nginxStartupWasEnabled=true
        fi
    fi

    local PADM_CORE_TEMPLATE_TRANSACTION_ACTIVE=true
    # 信号可能在多层函数内部触发，用独立快照避免同名局部变量遮蔽恢复目标。
    local -A PADM_CORE_TEMPLATE_ROLLBACK=(
        [active]=true [core]="${core}" [backupDir]="${backupDir}" [title]="${title}"
        [xrayWasRunning]="${xrayWasRunning}" [singBoxWasRunning]="${singBoxWasRunning}"
        [xrayRestartRunning]="${xrayRestartRunning}" [singBoxRestartRunning]="${singBoxRestartRunning}"
        [manageNginx]="${manageNginx}" [nginxWasRunning]="${nginxWasRunning}" [nginxStartupWasEnabled]="${nginxStartupWasEnabled}"
        [statsBinaryBackupDir]="${statsBinaryBackupDir}" [statsBinary]="${statsBinary}" [statsCronet]="${statsCronet}"
        [subscribeLocalBase]= [subscribeOutputBackupDir]= [staticSiteBackupDir]= [staticSiteStateFile]=
        [oldStartupService]="${oldStartupService}" [oldStartupWasEnabled]="${oldStartupWasEnabled}" [oldStartupChanged]=false
    )
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback coreTemplateConfigRollback
    "${operation}" "$@" || rc=$?
    if [[ "${rc}" == "0" ]]; then
        PADM_CORE_TEMPLATE_ROLLBACK[active]=false
        unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
        if [[ -n "${PADM_CORE_INSTALL_SERVICE_BACKUP_DIR:-}" ]]; then
            padmRemoveCleanupPath "${PADM_CORE_INSTALL_SERVICE_BACKUP_DIR}"
        fi
        if [[ -n "${PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR:-}" ]]; then
            padmRemoveCleanupPath "${PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR}"
        fi
        if [[ -n "${PADM_CORE_TEMPLATE_ROLLBACK[subscribeOutputBackupDir]}" ]]; then
            padmRemoveCleanupPath "${PADM_CORE_TEMPLATE_ROLLBACK[subscribeOutputBackupDir]}"
        fi
        if [[ -n "${PADM_CORE_TEMPLATE_ROLLBACK[staticSiteBackupDir]}" ]]; then
            padmRemoveCleanupPath "${PADM_CORE_TEMPLATE_ROLLBACK[staticSiteBackupDir]}"
        fi
        [[ -z "${statsBinaryBackupDir}" ]] || padmRemoveCleanupPath "${statsBinaryBackupDir}"
        padmRemoveCleanupPath "${backupDir}"
        return 0
    fi
    padmRunRollback coreTemplateConfigRollback
    unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
    return "${rc}"
}

coreTemplateConfigRollback() {
    [[ "${PADM_CORE_TEMPLATE_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_CORE_TEMPLATE_ROLLBACK[active]=false
    local core=${PADM_CORE_TEMPLATE_ROLLBACK[core]}
    local backupDir=${PADM_CORE_TEMPLATE_ROLLBACK[backupDir]} title=${PADM_CORE_TEMPLATE_ROLLBACK[title]}
    local xrayWasRunning=${PADM_CORE_TEMPLATE_ROLLBACK[xrayWasRunning]}
    local singBoxWasRunning=${PADM_CORE_TEMPLATE_ROLLBACK[singBoxWasRunning]}
    local xrayRestartRunning=${PADM_CORE_TEMPLATE_ROLLBACK[xrayRestartRunning]}
    local singBoxRestartRunning=${PADM_CORE_TEMPLATE_ROLLBACK[singBoxRestartRunning]}
    local manageNginx=${PADM_CORE_TEMPLATE_ROLLBACK[manageNginx]} nginxWasRunning=${PADM_CORE_TEMPLATE_ROLLBACK[nginxWasRunning]}
    local nginxStartupWasEnabled=${PADM_CORE_TEMPLATE_ROLLBACK[nginxStartupWasEnabled]:-}
    local statsBinaryBackupDir=${PADM_CORE_TEMPLATE_ROLLBACK[statsBinaryBackupDir]}
    local statsBinary=${PADM_CORE_TEMPLATE_ROLLBACK[statsBinary]} statsCronet=${PADM_CORE_TEMPLATE_ROLLBACK[statsCronet]}
    local subscribeLocalBase=${PADM_CORE_TEMPLATE_ROLLBACK[subscribeLocalBase]:-}
    local subscribeOutputBackupDir=${PADM_CORE_TEMPLATE_ROLLBACK[subscribeOutputBackupDir]:-}
    local staticSiteBackupDir=${PADM_CORE_TEMPLATE_ROLLBACK[staticSiteBackupDir]:-}
    local oldStartupService=${PADM_CORE_TEMPLATE_ROLLBACK[oldStartupService]:-}
    local oldStartupWasEnabled=${PADM_CORE_TEMPLATE_ROLLBACK[oldStartupWasEnabled]:-false}
    local oldStartupChanged=${PADM_CORE_TEMPLATE_ROLLBACK[oldStartupChanged]:-false}
    local configRestored=true cleanupRestored=true serviceRestored=true newCoreStopped=true nginxStopped=true binaryRestored=true
    local outputRestored=true startupRestored=true

    # 新服务先释放端口，旧配置全部恢复成功后才重启原服务。
    if [[ "${manageNginx}" == true ]] &&
        ! runCoreServiceActionAllowFailure handleNginx stop; then
        nginxStopped=false
        serviceRestored=false
    fi
    if [[ "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == "true" ]] &&
        ! coreTemplateRestoreServiceState "${core}" false; then
        serviceRestored=false
        newCoreStopped=false
    fi
    if [[ -n "${statsBinaryBackupDir}" ]]; then
        if [[ "${nginxStopped}" == true && "${newCoreStopped}" == true ]] &&
            restoreManagedFileFromBackup "${statsBinaryBackupDir}/sing-box" "${statsBinary}" 755 &&
            restoreCoreOptionalFileBackup "${statsBinaryBackupDir}/libcronet.so" "${statsCronet}" 644; then
            padmRemoveCleanupPath "${statsBinaryBackupDir}"
        else
            binaryRestored=false
            padmForgetCleanupPath "${statsBinaryBackupDir}"
        fi
    fi
    if [[ "${nginxStopped}" == true && "${newCoreStopped}" == true ]] &&
        checkLogBackupRestore "${backupDir}"; then
        padmRemoveCleanupPath "${backupDir}"
    else
        configRestored=false
        padmForgetCleanupPath "${backupDir}"
    fi
    if [[ -n "${PADM_CORE_INSTALL_SERVICE_BACKUP_DIR:-}" && -n "${PADM_CORE_INSTALL_SERVICE_NAME:-}" ]]; then
        if [[ "${newCoreStopped}" != true ]]; then
            padmForgetCleanupPath "${PADM_CORE_INSTALL_SERVICE_BACKUP_DIR}"
        elif ! restoreCoreStartupServiceInstall "${PADM_CORE_INSTALL_SERVICE_BACKUP_DIR}" \
            "${PADM_CORE_INSTALL_SERVICE_NAME}" "${PADM_CORE_INSTALL_SERVICE_WAS_ENABLED:-false}"; then
            serviceRestored=false
        fi
    fi
    if [[ -n "${PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR:-}" ]]; then
        if adapterRestoreManagedRollbackBackup "${PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR}"; then
            padmRemoveCleanupPath "${PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR}"
        else
            cleanupRestored=false
            padmForgetCleanupPath "${PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR}"
        fi
    fi
    if [[ -n "${subscribeOutputBackupDir}" ]]; then
        if subscriptionSyncRestoreBackupPath "${subscribeLocalBase}" "${subscribeOutputBackupDir}" local; then
            padmRemoveCleanupPath "${subscribeOutputBackupDir}"
        else
            outputRestored=false
            padmForgetCleanupPath "${subscribeOutputBackupDir}"
        fi
    fi
    if [[ -n "${staticSiteBackupDir}" ]]; then
        local staticSiteStateFile=${PADM_CORE_TEMPLATE_ROLLBACK[staticSiteStateFile]:-}
        if [[ "${nginxStopped}" == true && "${newCoreStopped}" == true ]] &&
            restoreStaticSiteBackup "${staticSiteBackupDir}" "${staticSiteStateFile}"; then
            padmRemoveCleanupPath "${staticSiteBackupDir}"
        else
            cleanupRestored=false
            padmForgetCleanupPath "${staticSiteBackupDir}"
            errorCard "网页或站点状态恢复失败，备份保留在：${staticSiteBackupDir}"
        fi
    fi
    if [[ -n "${nginxStartupWasEnabled}" ]]; then
        local nginxStartupEnabled=false
        coreStartupServiceEnabled nginx && nginxStartupEnabled=true
        if [[ "${nginxStartupEnabled}" != "${nginxStartupWasEnabled}" ]] &&
            ! coreSetStartupServiceEnabled nginx "${nginxStartupWasEnabled}"; then
            errorCard "Nginx 开机自启恢复失败"
            startupRestored=false
        fi
    fi
    if [[ "${oldStartupChanged}" == true && "${configRestored}" == true && "${cleanupRestored}" == true &&
        "${newCoreStopped}" == true && "${binaryRestored}" == true ]] &&
        ! coreSetStartupServiceEnabled "${oldStartupService}" "${oldStartupWasEnabled}"; then
        startupRestored=false
    fi
    if [[ "${configRestored}" == "true" && "${cleanupRestored}" == "true" &&
        "${newCoreStopped}" == "true" && "${serviceRestored}" == "true" && "${binaryRestored}" == true ]]; then
        if [[ "${core}" == "xray" || "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == "true" ]] &&
            ! coreTemplateRestoreServiceState xray "${xrayWasRunning}" "${xrayRestartRunning}"; then
            serviceRestored=false
        fi
        if [[ "${core}" == "sing-box" || "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == "true" ]] &&
            ! coreTemplateRestoreServiceState sing-box "${singBoxWasRunning}" "${singBoxRestartRunning}"; then
            serviceRestored=false
        fi
        if [[ "${manageNginx}" == true && "${nginxWasRunning}" == true ]] &&
            ! runCoreServiceActionAllowFailure handleNginx start restore; then
            serviceRestored=false
        fi
    fi

    if [[ "${nginxStopped}" != true ]]; then
        errorCard "${title}失败，Nginx 停止失败，未覆盖当前配置；备份保留在: ${backupDir}" \
            "二进制备份: ${statsBinaryBackupDir:-未生成}"
    elif [[ "${newCoreStopped}" != true ]]; then
        errorCard "${title}失败，新核心停止失败，未覆盖当前配置；备份保留在: ${backupDir}" \
            "服务模板备份: ${PADM_CORE_INSTALL_SERVICE_BACKUP_DIR:-未生成}" \
            "二进制备份: ${statsBinaryBackupDir:-未生成}"
    elif [[ "${binaryRestored}" != true ]]; then
        errorCard "${title}失败，旧核心或 Cronet 恢复失败，已跳过旧服务启动；备份保留在: ${statsBinaryBackupDir}"
    elif [[ "${configRestored}" != "true" ]]; then
        errorCard "${title}失败，且旧配置恢复失败，请手动检查备份目录: ${backupDir}"
    elif [[ "${cleanupRestored}" != "true" ]]; then
        errorCard "${title}失败，旧核心配置恢复失败，请手动检查备份目录: ${PADM_CORE_SWITCH_CLEANUP_BACKUP_DIR}"
    elif [[ "${startupRestored}" != true ]]; then
        errorCard "${title}失败，旧配置已恢复，但服务开机自启恢复失败"
    elif [[ "${serviceRestored}" != "true" ]]; then
        errorCard "${title}失败，旧配置已恢复，但核心服务运行状态恢复失败"
    else
        errorCard "${title}失败，已恢复旧配置"
    fi
    if [[ "${outputRestored}" != true ]]; then
        errorCard "${title}失败，旧本地订阅恢复失败，请手动检查备份目录: ${subscribeOutputBackupDir}"
    fi
    return 0
}

# 初始化 Xray 配置文件
initXrayConfigApply() {
    set -- "${1:-}" "${2:-}" "${3:-}"
    local configPath selectCoreType=1 unsupportedReason=
    if [[ "$1" != all ]]; then
        unsupportedReason=$(protocolCoreUnsupportedReason xray "${selectCustomInstallType}" 2>/dev/null || true)
        [[ -z "${unsupportedReason}" ]] || { errorCard "${unsupportedReason}"; return 1; }
    fi
    configPath="$(xrayTemplateConfigDir)/" || return 1
    progressCard "$2" "初始化 Xray 配置"
    echo
    [[ "${PADM_INSTALL_CLIENTS_PREPARED:-}" == true && -n "${currentClients:-}" ]] || coreTemplateCollectInitialClients xray || return 1

    # log
    if [[ ! -f "${configPath}00_log.json" ]]; then
        writeGeneratedJsonFile "${configPath}00_log.json" padm-xray-log <<EOF || { errorCard "Xray 日志配置模板提交失败"; return 1; }
{
  "log": {
    "error": "/etc/padm/xray/error.log",
    "loglevel": "warning",
    "dnsLog": false
  }
}
EOF
    fi

    if [[ ! -f "${configPath}12_policy.json" ]]; then
        writeGeneratedJsonFile "${configPath}12_policy.json" padm-xray-policy <<EOF || { errorCard "Xray policy 配置模板提交失败"; return 1; }
{
  "policy": {
      "levels": {
          "0": {
              "handshake": $((1 + RANDOM % 4)),
              "connIdle": $((250 + RANDOM % 51))
          }
      }
  }
}
EOF
    fi

    addXrayOutbound "z_direct_outbound" || return 1
    # dns
    if [[ ! -f "${configPath}11_dns.json" ]]; then
        writeGeneratedJsonFile "${configPath}11_dns.json" padm-xray-dns <<EOF || { errorCard "Xray DNS 配置模板提交失败"; return 1; }
{
    "dns": {
        "servers": [
          "localhost"
        ]
  }
}
EOF
    fi
    # routing
    writeGeneratedJsonFile "${configPath}09_routing.json" padm-xray-routing <<EOF || { errorCard "Xray routing 配置模板提交失败"; return 1; }
{
  "routing": {
    "rules": [
      {
        "type": "field",
        "domain": [
          "domain:gstatic.com",
          "domain:googleapis.com",
          "domain:googleapis.cn"
        ],
        "outboundTag": "z_direct_outbound"
      }
    ]
  }
}
EOF
    # VLESS_TCP_TLS_Vision
    # 回落nginx
    local fallbacksList='{"dest":31300,"xver":1},{"alpn":"h2","dest":31302,"xver":1}'

    # Trojan TCP
    if protocolSelectionIncludes "${selectCustomInstallType}" 29 "$1"; then
        fallbacksList='{"dest":31296,"xver":1},{"alpn":"h2","dest":31302,"xver":1}'
        writeGeneratedJsonFile "${configPath}04_trojan_TCP_inbounds.json" padm-xray-trojan <<EOF || { errorCard "Xray Trojan TCP 入站模板提交失败"; return 1; }
{
"inbounds":[
	{
	  "port": 31296,
	  "listen": "127.0.0.1",
	  "protocol": "trojan",
	  "tag":"trojanTCP",
	  "settings": {
		"clients": $(initXrayClients 29),
		"fallbacks":[
			{
			    "dest":"31300",
			    "xver":1
			}
		]
	  },
	  "streamSettings": {
		"network": "tcp",
		"security": "none",
		"tcpSettings": {
			"acceptProxyProtocol": true
		}
	  }
	}
	]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 04_trojan_TCP_inbounds.json || return 1
    fi

    # VLESS_WS_TLS
    if protocolSelectionIncludes "${selectCustomInstallType}" 21 "$1"; then
        fallbacksList=${fallbacksList}',{"path":"/'${customPath}'ws","dest":31297,"xver":1}'
        writeGeneratedJsonFile "${configPath}03_VLESS_WS_inbounds.json" padm-xray-vless-ws <<EOF || { errorCard "Xray VLESS WS 入站模板提交失败"; return 1; }
{
"inbounds":[
    {
	  "port": 31297,
	  "listen": "127.0.0.1",
	  "protocol": "vless",
	  "tag":"VLESSWS",
	  "settings": {
		"clients": $(initXrayClients 21),
		"decryption": "none"
	  },
	  "streamSettings": {
		"network": "ws",
		"security": "none",
		"wsSettings": {
		  "acceptProxyProtocol": true,
		  "path": "/${customPath}ws"
		}
	  }
	}
]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 03_VLESS_WS_inbounds.json || return 1
    fi
    # VLESS_Reality_XHTTP_TLS
    if protocolSelectionIncludes "${selectCustomInstallType}" 2 "$1"; then
        initRealityProfile || return 1
        initXrayXHTTPort || return 1
        initRealityKey || return 1
        initRealityMldsa65 || return 1
        writeGeneratedJsonFile "${configPath}12_VLESS_XHTTP_inbounds.json" padm-xray-xhttp <<EOF || { errorCard "Xray XHTTP 入站模板提交失败"; return 1; }
{
"inbounds":[
    {
	  "port": ${xHTTPort},
	  "listen": "0.0.0.0",
	  "protocol": "vless",
	  "tag":"VLESSRealityXHTTP",
	  "settings": {
		"clients": $(initXrayClients 2),
		"decryption": "none"
	  },
	  "streamSettings": {
		"network": "xhttp",
		"security": "reality",
		"realitySettings": {
            "show": false,
            "target": "${realityTargetHost}:${realityTargetPort}",
            "xver": 0,
            "serverNames": [
                "${realitySNI}"
            ],
            "privateKey": "${realityPrivateKey}",
            "publicKey": "${realityPublicKey}",
            "mldsa65Seed": "${realityMldsa65Seed}",
            "mldsa65Verify": "${realityMldsa65Verify}",
            "maxTimeDiff": 70000,
            "shortIds": [
                "",
                "6ba85179e30d4fc2"
            ]
        },
        "xhttpSettings": {
            "host": "${realitySNI}",
            "path": "/${customPath}xHTTP",
            "mode": "auto",
            "xmux": {
                "maxConcurrency": "16-32",
                "hMaxRequestTimes": "600-900",
                "hMaxReusableSecs": "1800-3000"
            }
        }
	  }
	}
]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 12_VLESS_XHTTP_inbounds.json || return 1
    fi

    if [[ "$1" != "all" ]] && protocolSelectionIncludes "${selectCustomInstallType}" 32 "$1"; then
        padmIsValidHostName "${domain}" && padmIsSafeRoutePathSegment "${customPath}" || return 1
        local xhttpTlsClients
        xhttpTlsClients=$(initXrayClients 32) || return 1
        writeGeneratedJsonFile "${configPath}32_VLESS_XHTTP_TLS_inbounds.json" padm-xray-xhttp-tls <<EOF || return 1
{
  "inbounds": [{
    "listen": "127.0.0.1",
    "port": 31308,
    "protocol": "vless",
    "tag": "VLESSXHTTPTLS",
    "settings": {"clients": ${xhttpTlsClients}, "decryption": "none"},
    "streamSettings": {
      "network": "xhttp",
      "security": "none",
      "xhttpSettings": {"host": "${domain}", "path": "/${customPath}xhttp/", "mode": "auto"}
    }
  }]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 32_VLESS_XHTTP_TLS_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 23 "$1"; then
        fallbacksList=${fallbacksList}',{"path":"/'${customPath}'","dest":31306,"xver":1}'
        writeGeneratedJsonFile "${configPath}11_VMess_HTTPUpgrade_inbounds.json" padm-xray-vmess-httpupgrade <<EOF || { errorCard "Xray VMess HTTPUpgrade 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "listen": "127.0.0.1",
          "port": 31306,
          "protocol": "vmess",
          "tag":"VMessHTTPUpgrade",
          "settings": {
            "clients": $(initXrayClients 23)
          },
          "streamSettings": {
            "network": "httpupgrade",
            "security": "none",
            "httpupgradeSettings": {
              "acceptProxyProtocol": true,
              "path": "/${customPath}"
            }
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 11_VMess_HTTPUpgrade_inbounds.json || return 1
    fi
    if protocolSelectionIncludes "${selectCustomInstallType}" 22 "$1"; then
        fallbacksList=${fallbacksList}',{"path":"/'${customPath}'vws","dest":31299,"xver":1}'
        writeGeneratedJsonFile "${configPath}05_VMess_WS_inbounds.json" padm-xray-vmess-ws <<EOF || { errorCard "Xray VMess WS 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "listen": "127.0.0.1",
          "port": 31299,
          "protocol": "vmess",
          "tag":"VMessWS",
          "settings": {
            "clients": $(initXrayClients 22)
          },
          "streamSettings": {
            "network": "ws",
            "security": "none",
            "wsSettings": {
              "acceptProxyProtocol": true,
              "path": "/${customPath}vws"
            }
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 05_VMess_WS_inbounds.json || return 1
    fi
    if protocolSelectionIncludes "${selectCustomInstallType}" 24 "$1"; then
        fallbacksList=${fallbacksList}',{"path":"/'${customPath}'grpc","dest":31301,"xver":1}'
        writeGeneratedJsonFile "${configPath}06_VLESS_GRPc_inbounds.json" padm-xray-vless-grpc <<EOF || { errorCard "Xray VLESS gRPC 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "listen": "127.0.0.1",
          "port": 31301,
          "protocol": "vless",
          "tag":"VLESSGRPC",
          "settings": {
            "clients": $(initXrayClients 24),
            "decryption": "none"
          },
          "streamSettings": {
            "network": "grpc",
            "security": "none",
            "grpcSettings": {
              "serviceName": "${customPath}grpc"
            }
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 06_VLESS_GRPc_inbounds.json || return 1
    fi
    if protocolSelectionIncludes "${selectCustomInstallType}" 25 "$1"; then
        fallbacksList=${fallbacksList}',{"path":"/'${customPath}'trojangrpc","dest":31304,"xver":1}'
        writeGeneratedJsonFile "${configPath}04_trojan_GRPc_inbounds.json" padm-xray-trojan-grpc <<EOF || { errorCard "Xray Trojan gRPC 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "listen": "127.0.0.1",
          "port": 31304,
          "protocol": "trojan",
          "tag":"trojanGRPC",
          "settings": {
            "clients": $(initXrayClients 25)
          },
          "streamSettings": {
            "network": "grpc",
            "security": "none",
            "grpcSettings": {
              "serviceName": "${customPath}trojangrpc"
            }
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 04_trojan_GRPc_inbounds.json || return 1
    fi
    # 未选择 Vision 时，TLS 前端只负责回落，不创建额外用户。
    if [[ "$1" == "all" ]] || protocolSelectionHasAny "${selectCustomInstallType}" 21 22 23 24 25 27 29; then
        local frontendClients='[]' frontendTag=TLSFallback
        if protocolSelectionIncludes "${selectCustomInstallType}" 27 "$1"; then
            frontendClients=$(initXrayClients 27) || return 1
            frontendTag=VLESSTCP
        fi
        writeGeneratedJsonFile "${configPath}02_VLESS_TCP_inbounds.json" padm-xray-vless-tcp <<EOF || { errorCard "Xray VLESS TCP 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "port": ${port},
          "protocol": "vless",
          "tag":"${frontendTag}",
          "settings": {
            "clients":${frontendClients},
            "decryption": "none",
            "fallbacks": [
                ${fallbacksList}
            ]
          },
          "add": "${add}",
          "streamSettings": {
            "network": "tcp",
            "security": "tls",
            "tlsSettings": {
              "rejectUnknownSni": true,
              "minVersion": "1.2",
              "certificates": [
                {
                  "certificateFile": "/etc/padm/tls/${domain}.crt",
                  "keyFile": "/etc/padm/tls/${domain}.key",
                  "ocspStapling": 3600
                }
              ]
            }
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 02_VLESS_TCP_inbounds.json || return 1
    fi

    # Trojan TCP direct
    if [[ "$1" != "all" ]] && protocolSelectionIncludes "${selectCustomInstallType}" 28 "$1"; then
        writeGeneratedJsonFile "${configPath}28_trojan_TCP_direct_inbounds.json" padm-xray-trojan-direct <<EOF || { errorCard "Xray Trojan TCP direct 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "port": ${port},
          "protocol": "trojan",
          "tag":"trojanTCPDirect",
          "settings": {
            "clients": $(initXrayClients 28)
          },
          "streamSettings": {
            "network": "tcp",
            "security": "tls",
            "tlsSettings": {
              "rejectUnknownSni": true,
              "minVersion": "1.2",
              "certificates": [
                {
                  "certificateFile": "/etc/padm/tls/${domain}.crt",
                  "keyFile": "/etc/padm/tls/${domain}.key",
                  "ocspStapling": 3600
                }
              ]
            }
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 28_trojan_TCP_direct_inbounds.json || return 1
    fi

    # VLESS_TCP/reality
    if protocolSelectionIncludes "${selectCustomInstallType}" 1 "$1"; then
        echoContent title "\n┌─ 配置 VLESS Reality Vision ───────────────────────────────"
        menuClose

        initRealityProfile || return 1
        initXrayRealityPort || return 1
        initRealityKey || return 1
        initRealityMldsa65 || return 1
        writeGeneratedJsonFile "${configPath}07_VLESS_vision_reality_inbounds.json" padm-xray-reality <<EOF || { errorCard "Xray Reality 入站模板提交失败"; return 1; }
{
  "inbounds": [
    {
      "tag": "dokodemo-in",
      "port": ${realityPort},
      "protocol": "dokodemo-door",
      "settings": {
        "address": "127.0.0.1",
        "port": 45987,
        "network": "tcp"
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "tls"
        ],
        "routeOnly": true
      }
    },
    {
      "listen": "127.0.0.1",
      "port": 45987,
      "protocol": "vless",
      "settings": {
        "clients": $(initXrayClients 1),
        "decryption": "none",
        "fallbacks":[
        ]
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "target": "${realityTargetHost}:${realityTargetPort}",
          "xver": 0,
          "serverNames": [
            "${realitySNI}"
          ],
          "privateKey": "${realityPrivateKey}",
          "publicKey": "${realityPublicKey}",
          "mldsa65Seed": "${realityMldsa65Seed}",
          "mldsa65Verify": "${realityMldsa65Verify}",
          "maxTimeDiff": 70000,
          "shortIds": [
            "",
            "6ba85179e30d4fc2"
          ]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ],
        "routeOnly": true
      }
    }
  ],
  "routing": {
    "rules": [
      {
        "inboundTag": [
          "dokodemo-in"
        ],
        "domain": [
          "${realitySNI}"
        ],
        "outboundTag": "z_direct_outbound"
      },
      {
        "inboundTag": [
          "dokodemo-in"
        ],
        "outboundTag": "blackhole_out"
      }
    ]
  }
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles \
            07_VLESS_vision_reality_inbounds.json \
            08_VLESS_vision_gRPC_inbounds.json || return 1
    fi
    if protocolSelectionIncludes "${selectCustomInstallType}" 26 "$1"; then
        echoContent title "\n┌─ 配置 VLESS Reality gRPC ──────────────────────────"
        menuClose

        initRealityProfile || return 1
        initXrayRealityGrpcPort || return 1
        initRealityKey || return 1
        initRealityMldsa65 || return 1
        writeGeneratedJsonFile "${configPath}08_VLESS_vision_gRPC_inbounds.json" padm-xray-reality-grpc <<EOF || { errorCard "Xray Reality gRPC 入站模板提交失败"; return 1; }
{
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${realityGrpcPort},
      "protocol": "vless",
      "settings": {
        "clients": $(initXrayClients 26),
        "decryption": "none"
      },
      "streamSettings": {
        "network": "grpc",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "target": "${realityTargetHost}:${realityTargetPort}",
          "xver": 0,
          "serverNames": [
            "${realitySNI}"
          ],
          "privateKey": "${realityPrivateKey}",
          "publicKey": "${realityPublicKey}",
          "mldsa65Seed": "${realityMldsa65Seed}",
          "mldsa65Verify": "${realityMldsa65Verify}",
          "maxTimeDiff": 70000,
          "shortIds": [
            "",
            "6ba85179e30d4fc2"
          ]
        },
        "grpcSettings": {
          "serviceName": "grpc"
        }
      }
    }
  ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeXrayTemplateConfigFiles 08_VLESS_vision_gRPC_inbounds.json || return 1
    fi
    installSniffing || return 1
    if [[ -z "$3" ]]; then
        removeXrayOutbound wireguard_out_IPv4_route || return 1
        removeXrayOutbound wireguard_out_IPv6_route || return 1
        removeXrayOutbound wireguard_outbound || return 1
        removeXrayOutbound IPv4_out || return 1
        removeXrayOutbound IPv6_out || return 1
        removeXrayOutbound socks5_outbound || return 1
        removeXrayOutbound blackhole_out || return 1
        removeXrayOutbound wireguard_out_IPv6 || return 1
        removeXrayOutbound wireguard_out_IPv4 || return 1
        addXrayOutbound z_direct_outbound || return 1
        addXrayOutbound blackhole_out || return 1
    fi
}

initXrayConfig() {
    coreTemplateConfigTransaction xray initXrayConfigApply "$@"
}


# 同次模板生成只准备一次 TLS 监听环境，端口输入成功后再执行。
prepareSingBoxTemplateTLSListener() {
    [[ "${singBoxTemplateTLSListenerPrepared:-false}" != true ]] || return 0
    checkDNSIP "${domain}" || return 1
    removeNginxDefaultConf || return 1
    runCoreServiceActionAllowFailure handleSingBox stop || { errorCard "sing-box 服务停止失败，已取消写入配置"; return 1; }
    singBoxTemplateTLSListenerPrepared=true
}

# 初始化 sing-box 配置文件
initSingBoxConfigApply() {
    set -- "${1:-}" "${2:-}" "${3:-}"
    local singBoxConfigPath selectCoreType=2
    local singBoxTemplateTLSListenerPrepared=false
    local -A singBoxInstallListeners=()
    local hysteria2CredentialMode="${singBoxHysteria2CredentialMode:-false}"
    singBoxConfigPath="$(singBoxTemplateConfigDir)/" || return 1
    progressCard "$2" "初始化 sing-box 配置"

    echo
    local sslDomain=
    collectTLSProfile
    sslDomain=${tlsCertDomain}
    [[ "${PADM_INSTALL_CLIENTS_PREPARED:-}" == true && -n "${currentClients:-}" ]] || coreTemplateCollectInitialClients sing-box "${hysteria2CredentialMode}" || return 1
    if protocolSelectionIncludes "${selectCustomInstallType}" 23 "$1"; then
        singBoxInstallListeners[tcp:31306]=httpupgrade
    fi

    # VLESS Vision
    if protocolSelectionIncludes "${selectCustomInstallType}" 27 "$1"; then
        echoContent title "\n┌─ 配置 VLESS Vision ────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 27 "${singBoxVLESSVisionPort}" || return 1
        statusCard "VLESS Vision端口" "${result[-1]}"

        prepareSingBoxTemplateTLSListener || return 1

        checkPortOpen "${result[-1]}" "${domain}" || return 1
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/02_VLESS_TCP_inbounds.json padm-sing-box-vless-tcp <<EOF || { errorCard "sing-box VLESS Vision 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "type": "vless",
          "listen":"::",
          "listen_port":${result[-1]},
          "tag":"VLESSTCP",
          "users":$(initSingBoxClients 27),
          "tls":{
            "server_name": "${sslDomain}",
            "enabled": true,
            "certificate_path": "/etc/padm/tls/${sslDomain}.crt",
            "key_path": "/etc/padm/tls/${sslDomain}.key"
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 02_VLESS_TCP_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 21 "$1"; then
        echoContent title "\n┌─ 配置 VLESS WS ────────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 21 "${singBoxVLESSWSPort}" || return 1
        statusCard "VLESS WS端口" "${result[-1]}"

        prepareSingBoxTemplateTLSListener || return 1
        randomPathFunction || return 1
        checkPortOpen "${result[-1]}" "${domain}" || return 1
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/03_VLESS_WS_inbounds.json padm-sing-box-vless-ws <<EOF || { errorCard "sing-box VLESS WS 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "type": "vless",
          "listen":"::",
          "listen_port":${result[-1]},
          "tag":"VLESSWS",
          "users":$(initSingBoxClients 21),
          "tls":{
            "server_name": "${sslDomain}",
            "enabled": true,
            "certificate_path": "/etc/padm/tls/${sslDomain}.crt",
            "key_path": "/etc/padm/tls/${sslDomain}.key"
          },
          "transport": {
            "type": "ws",
            "path": "/${currentPath}ws",
            "max_early_data": 2048,
            "early_data_header_name": "Sec-WebSocket-Protocol"
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 03_VLESS_WS_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 22 "$1"; then
        echoContent title "\n┌─ 配置 VMess WS ────────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 22 "${singBoxVMessWSPort}" || return 1
        statusCard "VMess ws端口" "${result[-1]}"

        prepareSingBoxTemplateTLSListener || return 1
        randomPathFunction || return 1
        checkPortOpen "${result[-1]}" "${domain}" || return 1
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/05_VMess_WS_inbounds.json padm-sing-box-vmess-ws <<EOF || { errorCard "sing-box VMess WS 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "type": "vmess",
          "listen":"::",
          "listen_port":${result[-1]},
          "tag":"VMessWS",
          "users":$(initSingBoxClients 22),
          "tls":{
            "server_name": "${sslDomain}",
            "enabled": true,
            "certificate_path": "/etc/padm/tls/${sslDomain}.crt",
            "key_path": "/etc/padm/tls/${sslDomain}.key"
          },
          "transport": {
            "type": "ws",
            "path": "/${currentPath}",
            "max_early_data": 2048,
            "early_data_header_name": "Sec-WebSocket-Protocol"
          }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 05_VMess_WS_inbounds.json || return 1
    fi

    # VLESS_Reality_Vision
    if protocolSelectionIncludes "${selectCustomInstallType}" 1 "$1"; then
        echoContent title "\n┌─ 配置 VLESS Reality Vision ────────────────────────"
        menuClose
        initRealityProfile || return 1
        initRealityKey || return 1
        echo
        readSingBoxProtocolPort result 1 "${singBoxVLESSRealityVisionPort}" || return 1
        if declare -F realityStreamSplitEnabled >/dev/null 2>&1 && realityStreamSplitEnabled &&
            [[ "${result[-1]}" == "$(realityStreamInternalPortForProtocol vision)" ]]; then
            statusCard "VLESS Reality Vision 共存内部端口" "${result[-1]}"
        else
            statusCard "VLESS Reality Vision 客户端连接端口" "${result[-1]}"
        fi
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/07_VLESS_vision_reality_inbounds.json padm-sing-box-reality <<EOF || { errorCard "sing-box Reality Vision 入站模板提交失败"; return 1; }
{
  "inbounds": [
    {
      "type": "vless",
      "listen":"::",
      "listen_port":${result[-1]},
      "tag": "VLESSReality",
      "users":$(initSingBoxClients 1),
      "tls": {
        "enabled": true,
        "server_name": "${realitySNI}",
        "reality": {
            "enabled": true,
            "handshake":{
                "server": "${realityTargetHost}",
                "server_port":${realityTargetPort}
            },
            "private_key": "${realityPrivateKey}",
            "short_id": [
                "",
                "6ba85179e30d4fc2"
            ]
        }
      }
    }
  ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 07_VLESS_vision_reality_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 26 "$1"; then
        echoContent title "\n┌─ 配置 VLESS Reality gRPC ──────────────────────────"
        menuClose
        initRealityProfile || return 1
        initRealityKey || return 1
        echo
        readSingBoxProtocolPort result 26 "${singBoxVLESSRealityGRPCPort}" || return 1
        statusCard "VLESS Reality gRPC 客户端连接端口" "${result[-1]}"
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/08_VLESS_vision_gRPC_inbounds.json padm-sing-box-reality-grpc <<EOF || { errorCard "sing-box Reality gRPC 入站模板提交失败"; return 1; }
{
  "inbounds": [
    {
      "type": "vless",
      "listen":"::",
      "listen_port":${result[-1]},
      "users":$(initSingBoxClients 26),
      "tag": "VLESSRealityGRPC",
      "tls": {
        "enabled": true,
        "server_name": "${realitySNI}",
        "reality": {
            "enabled": true,
            "handshake":{
                "server":"${realityTargetHost}",
                "server_port":${realityTargetPort}
            },
            "private_key": "${realityPrivateKey}",
            "short_id": [
                "",
                "6ba85179e30d4fc2"
            ]
        }
      },
      "transport": {
          "type": "grpc",
          "service_name": "grpc"
      }
    }
  ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 08_VLESS_vision_gRPC_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 3 "$1"; then
        echoContent title "\n┌─ 配置 Hysteria2 ───────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 3 "${singBoxHysteria2Port}" || return 1
        statusCard "Hysteria2端口" "${result[-1]}"
        initHysteria2Network || return 1
        hysteria2PrepareLocalSite || return 1
        local hysteria2MasqueradeConfig
        local hysteria2ObfsConfig
        local hysteria2BandwidthConfig
        local hysteria2ObfsJson
        hysteria2MasqueradeConfig=$(hysteria2MasqueradeJson "${hysteria2Masquerade:-}") || return 1
        case "${hysteria2BandwidthMode:-brutal}" in
        bbr)
            hysteria2RequireSingBoxField ignore_client_bandwidth 1.11.0 || return 1
            hysteria2BandwidthConfig='            "ignore_client_bandwidth": true,'
            ;;
        brutal)
            hysteria2BandwidthConfig=$(printf '            "up_mbps": %s,\n            "down_mbps": %s,' "$((10#${hysteria2ClientDownloadSpeed}))" "$((10#${hysteria2ClientUploadSpeed}))")
            ;;
        *)
            errorCard "Hysteria2 拥塞模式不受支持"
            return 1
            ;;
        esac
        hysteria2ObfsConfig=
        if [[ -n "${hysteria2ObfsType:-}" ]]; then
            hysteria2RequireSingBoxField obfs 1.14.0 || return 1
            hysteria2ObfsJson=$(hysteria2ObfsConfigJson "${hysteria2ObfsType}" "${hysteria2ObfsPassword:-}") || return 1
            hysteria2ObfsConfig=$(printf '            "obfs": %s,\n' "${hysteria2ObfsJson}") || return 1
        fi
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/06_hysteria2_inbounds.json padm-sing-box-hysteria2 <<EOF || { errorCard "sing-box Hysteria2 入站模板提交失败"; return 1; }
{
    "inbounds": [
        {
            "type": "hysteria2",
            "listen": "::",
            "listen_port": ${result[-1]},
            "users": $(initSingBoxClients 3),
${hysteria2BandwidthConfig}
${hysteria2ObfsConfig}
            "tls": {
                "enabled": true,
                "server_name":"${sslDomain}",
                "alpn": [
                    "h3"
                ],
                "certificate_path": "/etc/padm/tls/${sslDomain}.crt",
                "key_path": "/etc/padm/tls/${sslDomain}.key"
            },
            "masquerade": ${hysteria2MasqueradeConfig}
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 06_hysteria2_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 28 "$1"; then
        echoContent title "\n┌─ 配置 Trojan ──────────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 28 "${singBoxTrojanPort}" || return 1
        statusCard "Trojan端口" "${result[-1]}"
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/28_trojan_TCP_direct_inbounds.json padm-sing-box-trojan <<EOF || { errorCard "sing-box Trojan TCP 入站模板提交失败"; return 1; }
{
    "inbounds": [
        {
            "type": "trojan",
            "listen": "::",
            "listen_port": ${result[-1]},
            "users": $(initSingBoxClients 28),
            "tls": {
                "enabled": true,
                "server_name":"${sslDomain}",
                "certificate_path": "/etc/padm/tls/${sslDomain}.crt",
                "key_path": "/etc/padm/tls/${sslDomain}.key"
            }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 28_trojan_TCP_direct_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 30 "$1"; then
        echoContent title "\n┌─ 配置 Shadowsocks ─────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 30 "${singBoxShadowsocksPort}" || return 1
        statusCard "Shadowsocks端口" "${result[-1]}"
        local shadowsocksConfigFile shadowsocksCredentials shadowsocksPassword shadowsocksUsers
        shadowsocksConfigFile=$(singBoxTemplateConfigFile 30_shadowsocks_inbounds.json) || return 1
        if [[ -n "${lastInstallationConfig:-}" && -f "${shadowsocksConfigFile}" ]]; then
            # 保留已派生的独立密钥，不能把旧密钥再次作为种子。
            shadowsocksCredentials=$(jq -ce '
                .inbounds[0] |
                select(.type == "shadowsocks" and .method == "2022-blake3-aes-128-gcm") |
                {password,users} |
                select((.password | type == "string" and length > 0) and
                    (.users | type == "array" and length > 0 and all(.[];
                        type == "object" and (.password | type == "string" and length > 0) and
                        (.name | type == "string" and length > 0))))
            ' "${shadowsocksConfigFile}") || {
                errorCard "现有 Shadowsocks 用户配置无效，已取消重装"
                return 1
            }
            shadowsocksPassword=$(jq -c '.password' <<<"${shadowsocksCredentials}") || return 1
            shadowsocksUsers=$(jq -c '.users' <<<"${shadowsocksCredentials}") || return 1
        else
            shadowsocksPassword=$(shadowsocks2022KeyFromSeed "server:${currentClients}") || return 1
            shadowsocksPassword=$(jq -nc --arg password "${shadowsocksPassword}" '$password') || return 1
            shadowsocksUsers=$(initSingBoxClients 30) || return 1
        fi
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/30_shadowsocks_inbounds.json padm-sing-box-shadowsocks <<EOF || { errorCard "sing-box Shadowsocks 入站模板提交失败"; return 1; }
{
    "inbounds": [
        {
            "type": "shadowsocks",
            "listen": "::",
            "tag": "singbox-shadowsocks-in",
            "listen_port": ${result[-1]},
            "method": "2022-blake3-aes-128-gcm",
            "password": ${shadowsocksPassword},
            "users": ${shadowsocksUsers}
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 30_shadowsocks_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 31 "$1"; then
        echoContent title "\n┌─ 配置 Tuic ────────────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 31 "${singBoxTuicPort}" || return 1
        statusCard "Tuic端口" "${result[-1]}"
        initTuicProtocol || return 1
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/09_tuic_inbounds.json padm-sing-box-tuic <<EOF || { errorCard "sing-box TUIC 入站模板提交失败"; return 1; }
{
     "inbounds": [
        {
            "type": "tuic",
            "listen": "::",
            "tag": "singbox-tuic-in",
            "listen_port": ${result[-1]},
            "users": $(initSingBoxClients 31),
            "congestion_control": "${tuicAlgorithm}",
            "auth_timeout": "${tuicAuthTimeout:-3s}",
            "zero_rtt_handshake": ${tuicZeroRttHandshake:-false},
            "heartbeat": "${tuicHeartbeat:-10s}",
            "tls": {
                "enabled": true,
                "server_name":"${sslDomain}",
                "alpn": [
                    "h3"
                ],
                "certificate_path": "/etc/padm/tls/${sslDomain}.crt",
                "key_path": "/etc/padm/tls/${sslDomain}.key"
            }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 09_tuic_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 5 "$1"; then
        echoContent title "\n┌─ 配置 Naive ───────────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 5 "${singBoxNaivePort}" || return 1
        statusCard "Naive端口" "${result[-1]}"
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/10_naive_inbounds.json padm-sing-box-naive <<EOF || { errorCard "sing-box Naive 入站模板提交失败"; return 1; }
{
     "inbounds": [
        {
            "type": "naive",
            "listen": "::",
            "tag": "singbox-naive-in",
            "listen_port": ${result[-1]},
            "users": $(initSingBoxClients 5),
            "tls": {
                "enabled": true,
                "server_name":"${sslDomain}",
                "certificate_path": "/etc/padm/tls/${sslDomain}.crt",
                "key_path": "/etc/padm/tls/${sslDomain}.key"
            }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 10_naive_inbounds.json || return 1
    fi
    if protocolSelectionIncludes "${selectCustomInstallType}" 23 "$1"; then
        echoContent title "\n┌─ 配置 VMess HTTPUpgrade ───────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 23 "${singBoxVMessHTTPUpgradePort}" || return 1
        statusCard "VMess HTTPUpgrade端口" "${result[-1]}"

        prepareSingBoxTemplateTLSListener || return 1
        randomPathFunction || return 1
        local httpUpgradeNginxConf
        if ! httpUpgradeNginxConf=$(nginxConfigFilePath sing_box_VMess_HTTPUpgrade.conf); then
            padmShowUnsafePathError "配置 VMess HTTPUpgrade"
            return 1
        fi
        removeManagedFileIfPresent "${httpUpgradeNginxConf}" || return 1
        checkPortOpen "${result[-1]}" "${domain}" || return 1
        singBoxNginxConfig "$1" "${result[-1]}" || return 1
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/11_VMess_HTTPUpgrade_inbounds.json padm-sing-box-vmess-httpupgrade <<EOF || { errorCard "sing-box VMess HTTPUpgrade 入站模板提交失败"; return 1; }
{
    "inbounds":[
        {
          "type": "vmess",
          "listen":"127.0.0.1",
          "listen_port":31306,
          "tag":"VMessHTTPUpgrade",
          "users":$(initSingBoxClients 23),
          "transport": {
            "type": "httpupgrade",
            "path": "/${currentPath}"
          }
        }
    ]
}
EOF
        if ! bootStartup nginx; then
            errorCard "Nginx 开机自启配置失败"
            return 1
        fi
        if [[ -n "$3" ]] && ! runCoreServiceActionAllowFailure handleNginx start; then
            errorCard "Nginx 服务启动失败，VMess HTTPUpgrade 配置已写入"
            return 1
        fi
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 11_VMess_HTTPUpgrade_inbounds.json || return 1
    fi

    if protocolSelectionIncludes "${selectCustomInstallType}" 4 "$1"; then
        echoContent title "\n┌─ 配置 AnyTLS ──────────────────────────────────────"
        menuClose
        echo
        readSingBoxProtocolPort result 4 "${singBoxAnyTLSPort}" || return 1
        statusCard "AnyTLS端口" "${result[-1]}"
        writeGeneratedJsonFile /etc/padm/sing-box/conf/config/13_anytls_inbounds.json padm-sing-box-anytls <<EOF || { errorCard "sing-box AnyTLS 入站模板提交失败"; return 1; }
{
    "inbounds": [
        {
            "type": "anytls",
            "listen": "::",
            "tag":"anytls",
            "listen_port": ${result[-1]},
            "users": $(initSingBoxClients 4),
            "tls": {
                "enabled": true,
                "server_name":"${sslDomain}",
                "certificate_path": "/etc/padm/tls/${sslDomain}.crt",
                "key_path": "/etc/padm/tls/${sslDomain}.key"
            }
        }
    ]
}
EOF
    elif [[ -z "$3" ]]; then
        removeSingBoxTemplateConfigFiles 13_anytls_inbounds.json || return 1
    fi

    if [[ -z "$3" ]]; then
        removeSingBoxConfig wireguard_endpoints_IPv4_route || return 1
        removeSingBoxConfig wireguard_endpoints_IPv6_route || return 1
        removeSingBoxConfig wireguard_endpoints_IPv4 || return 1
        removeSingBoxConfig wireguard_endpoints_IPv6 || return 1

        removeSingBoxConfig IPv4_out || return 1
        removeSingBoxConfig IPv6_out || return 1
        removeSingBoxConfig IPv6_route || return 1
        removeSingBoxConfig block || return 1
        removeSingBoxConfig cn_block_outbound || return 1
        removeSingBoxConfig cn_block_route || return 1
        removeSingBoxConfig 01_direct_outbound || return 1
        removeSingBoxConfig socks5_outbound.json || return 1
        removeSingBoxConfig block_domain_outbound || return 1
        removeSingBoxConfig dns || return 1
    fi

    setSniffRouting || return 1
}

initSingBoxConfigTransaction() {
    coreTemplateConfigTransaction sing-box initSingBoxConfigApply "$@"
}

initSingBoxConfig() {
    padmRunPortAllowTransaction initSingBoxConfigTransaction "$@"
}
