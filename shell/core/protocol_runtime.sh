#!/usr/bin/env bash

realityKeyFile() {
    printf '%s\n' "${PADM_SINGBOX_REALITY_KEY_FILE:-${singBoxConfigPath:-${PADM_SINGBOX_CONFIG_DIR:-/etc/padm/sing-box/conf/config/}}reality_key}"
}

protocolPortInputStatusCard() {
    statusCard "端口输入" "$@"
}

protocolPortHoppingStatusCard() {
    statusCard "端口跳跃" "$@"
}

protocolPortHoppingRangeStatusCard() {
    statusCard "端口跳跃范围" "$@"
}

tuicAlgorithmStatusCard() {
    statusCard "Tuic 算法" "$@"
}

singBoxVersionAtLeast() {
    local current=$1
    local required=$2
    local currentBase requiredBase
    current=${current#v}
    required=${required#v}
    currentBase=${current%%-*}
    requiredBase=${required%%-*}
    [[ -n "${currentBase}" && -n "${requiredBase}" ]] || return 1
    [[ "$(printf '%s\n%s\n' "${requiredBase}" "${currentBase}" | sort -V | head -n 1)" == "${requiredBase}" ]]
}

hysteria2SingBoxFieldSupported() {
    local field=$1
    local version=${2:-}
    local required=1.11.0
    case "${field}" in
    masquerade|ignore_client_bandwidth)
        required=1.11.0
        ;;
    obfs|obfs_gecko|bbr_profile|realm)
        required=1.14.0
        ;;
    *)
        return 1
        ;;
    esac
    if [[ -z "${version}" ]]; then
        if declare -F getSingBoxCurrentVersion >/dev/null 2>&1; then
            version=$(getSingBoxCurrentVersion)
        else
            return 1
        fi
    fi
    singBoxVersionAtLeast "${version}" "${required}"
}

hysteria2ObfsConfigJson() {
    local type=${1:-} password=${2:-}
    if [[ -z "${type}" ]]; then
        printf '{}'
        return 0
    fi
    [[ "${type}" == "salamander" || "${type}" == "gecko" ]] || return 1
    [[ -n "${password}" ]] || return 1
    jq -nc --arg type "${type}" --arg password "${password}" \
        '{type:$type,password:$password}'
}

hysteria2RequireSingBoxField() {
    local field=$1
    local required=$2
    local version=
    if declare -F getSingBoxCurrentVersion >/dev/null 2>&1; then
        version=$(getSingBoxCurrentVersion)
    fi
    if [[ -n "${version}" && "${version}" != "未安装" ]] && ! hysteria2SingBoxFieldSupported "${field}" "${version}"; then
        errorCard "当前 sing-box ${version} 不支持 Hysteria2 ${field}，请升级到 ${required} 或更高版本"
        return 1
    fi
}

hysteria2ValidateMasquerade() {
    local value=${1:-} allowPending=${2:-false}
    [[ -n "${value}" ]] || return 0
    if [[ "${allowPending}" == true && "${value}" =~ ^(local|notes|photos|docs)$ ]]; then
        return 0
    fi
    case "${value}" in
    http://*|https://*)
        [[ "${value}" =~ ^https?://[^/[:space:]]+(/[^[:space:]]*)?$ &&
            "${value}" != *[\"\'\\]* ]]
        ;;
    file:///*)
        nginxStaticSiteValidateDirectory "${value#file://}"
        ;;
    *) return 1 ;;
    esac
}

hysteria2PrepareLocalSite() {
    local theme=${hysteria2Masquerade:-} sitePath
    case "${theme}" in
    local|notes|photos|docs)
        sitePath=$(nginxStaticSafePath) || { errorCard "本地站点目录异常"; return 1; }
        if [[ "${theme}" != local || ! -s "${sitePath}index.html" ]]; then
            [[ "${theme}" != local ]] || theme=notes
            installNginxStaticTemplate "${theme}" || return 1
        fi
        hysteria2Masquerade="file://${sitePath}"
        ;;
    esac
    if ! hysteria2ValidateMasquerade "${hysteria2Masquerade:-}"; then
        errorCard "认证失败伪装地址不合法，file:// 必须指向有可读 index.html 的本地目录"
        return 1
    fi
}

hysteria2MasqueradeJson() {
    local value=${1:-}
    hysteria2ValidateMasquerade "${value}" || return 1
    if [[ -n "${value}" ]]; then
        jq -n --arg value "${value}" '$value'
        return
    fi
    jq -n '{type:"string",status_code:404,headers:{"content-type":["text/plain; charset=utf-8"]},content:"Not Found"}'
}
# 初始化 Hysteria2 网络信息
initHysteria2Network() {

    local inputsOnly=${1:-false}
    local bandwidthMode existingBandwidthMode=${hysteria2BandwidthMode:-brutal}
    local defaultDownload=${hysteria2ClientDownloadSpeed:-100} defaultUpload=${hysteria2ClientUploadSpeed:-50}
    local parameterInput= existingMasquerade=${hysteria2Masquerade:-}

    if [[ ( -n "${lastInstallationConfig:-}" || "${PADM_INSTALL_HY2_INPUTS_PREPARED:-}" == true ) &&
        -n "${hysteria2BandwidthMode:-}" ]]; then
        case "${hysteria2BandwidthMode:-}" in
        brutal)
            if [[ ! "${hysteria2ClientDownloadSpeed:-}" =~ ^[0-9]{1,6}$ ]] ||
                [[ ! "${hysteria2ClientUploadSpeed:-}" =~ ^[0-9]{1,6}$ ]] ||
                ((10#${hysteria2ClientDownloadSpeed} <= 0 || 10#${hysteria2ClientUploadSpeed} <= 0)); then
                errorCard "上次 Hysteria2 带宽配置不合法"
                return 1
            fi
            ;;
        bbr)
            [[ "${inputsOnly}" == true ]] || hysteria2RequireSingBoxField ignore_client_bandwidth 1.11.0 || return 1
            ;;
        *)
            errorCard "上次 Hysteria2 拥塞模式不受支持"
            return 1
            ;;
        esac
        if [[ -n "${hysteria2ObfsType:-}" ]]; then
            [[ "${inputsOnly}" == true ]] || hysteria2RequireSingBoxField obfs 1.14.0 || return 1
            if [[ "${hysteria2ObfsType}" != salamander && "${hysteria2ObfsType}" != gecko ]] ||
                [[ -z "${hysteria2ObfsPassword:-}" ]]; then
                errorCard "上次 Hysteria2 混淆配置不合法"
                return 1
            fi
        fi
        [[ "${inputsOnly}" == true ]] || hysteria2RequireSingBoxField masquerade 1.11.0 || return 1
        if ! hysteria2ValidateMasquerade "${hysteria2Masquerade:-}" true; then
            errorCard "上次 Hysteria2 masquerade 配置不合法"
            return 1
        fi
        return 0
    fi

    while true; do
        menuLine "Brutal：适合稳定线路，可从实测速率的 70%–80% 起步"
        menuLine "BBR：适合移动网络和共享出口，自动适应带宽波动"
        menuLine "此处设置 Hysteria2 的 QUIC 拥塞控制"
        echoContent yellow "请选择 Hysteria2 拥塞模式：1 Brutal（固定带宽），2 BBR（自适应），0 返回，回车保持 ${existingBandwidthMode}"
        menuReadChoice hysteria_bandwidth_mode "模式[1 Brutal/2 BBR/0 返回，回车保持]:" bandwidthMode true || return 1
        bandwidthMode=${bandwidthMode:-${existingBandwidthMode}}
        case "${bandwidthMode}" in
        1|brutal)
            hysteria2BandwidthMode=brutal
            break
            ;;
        2|bbr)
            hysteria2BandwidthMode=bbr
            hysteria2ClientDownloadSpeed=
            hysteria2ClientUploadSpeed=
            statusCard "Hysteria2 拥塞模式" "BBR 自适应"
            break
            ;;
        0) return 1 ;;
        *)
            statusCard "Hysteria2 拥塞模式" "模式不合法"
            [[ -z "${AUTO_INSTALL:-}" ]] || return 1
            ;;
        esac
    done

    if [[ "${hysteria2BandwidthMode}" == "brutal" ]]; then
        [[ "${defaultDownload}" =~ ^[0-9]{1,6}$ ]] && ((10#${defaultDownload} > 0)) || defaultDownload=100
        [[ "${defaultUpload}" =~ ^[0-9]{1,6}$ ]] && ((10#${defaultUpload} > 0)) || defaultUpload=50
        while true; do
            echoContent yellow "请输入客户端下行带宽峰值（服务端→客户端，回车保持 ${defaultDownload}，单位：Mbps）"
            menuReadChoice hysteria_download_speed "下行速度:" hysteria2ClientDownloadSpeed true || return 1
            hysteria2ClientDownloadSpeed=${hysteria2ClientDownloadSpeed:-${defaultDownload}}
            if [[ "${hysteria2ClientDownloadSpeed}" =~ ^[0-9]{1,6}$ ]] && ((10#${hysteria2ClientDownloadSpeed} > 0)); then
                statusCard "Hysteria2 客户端下行（服务端→客户端）" "${hysteria2ClientDownloadSpeed} Mbps"
                break
            fi
            statusCard "Hysteria2 带宽" "带宽不合法"
            [[ -z "${AUTO_INSTALL:-}" ]] || return 1
        done

        while true; do
            echoContent yellow "请输入客户端上行带宽峰值（客户端→服务端，回车保持 ${defaultUpload}，单位：Mbps）"
            menuReadChoice hysteria_upload_speed "上行速度:" hysteria2ClientUploadSpeed true || return 1
            hysteria2ClientUploadSpeed=${hysteria2ClientUploadSpeed:-${defaultUpload}}
            if [[ "${hysteria2ClientUploadSpeed}" =~ ^[0-9]{1,6}$ ]] && ((10#${hysteria2ClientUploadSpeed} > 0)); then
                statusCard "Hysteria2 客户端上行（客户端→服务端）" "${hysteria2ClientUploadSpeed} Mbps"
                break
            fi
            statusCard "Hysteria2 带宽" "带宽不合法"
            [[ -z "${AUTO_INSTALL:-}" ]] || return 1
        done
    fi

    local existingObfsType=${hysteria2ObfsType:-}
    local existingObfsPassword=${hysteria2ObfsPassword:-}
    if [[ -n "${existingObfsType}" && "${existingObfsType}" != salamander && "${existingObfsType}" != gecko ]]; then
        errorCard "上次 Hysteria2 混淆类型不合法，请重新输入"
        [[ -z "${AUTO_INSTALL:-}" ]] || return 1
        existingObfsType=
    fi
    while true; do
        echoContent yellow "请输入 Hysteria2 混淆类型[回车保持 ${existingObfsType:-关闭}，off 关闭，salamander/gecko]"
        menuReadChoice hysteria_obfs_type "混淆类型:" parameterInput true || return 1
        parameterInput=${parameterInput,,}
        parameterInput=${parameterInput:-${existingObfsType}}
        case "${parameterInput}" in
        off | none) parameterInput=; break ;;
        "" | salamander | gecko) break ;;
        esac
        errorCard "Hysteria2 混淆类型仅支持 salamander 或 gecko"
        [[ -z "${AUTO_INSTALL:-}" ]] || return 1
    done
    hysteria2ObfsType=${parameterInput}
    hysteria2ObfsPassword=
    if [[ -n "${hysteria2ObfsType}" ]]; then
        menuReadChoice hysteria_obfs_password "混淆密码:" hysteria2ObfsPassword true || return 1
        hysteria2ObfsPassword=${hysteria2ObfsPassword:-${existingObfsPassword}}
        if [[ -z "${hysteria2ObfsPassword}" ]]; then
            hysteria2ObfsPassword=$(generateRandomUuidValue) || {
                errorCard "Hysteria2 混淆密码生成失败"
                return 1
            }
        fi
        statusCard "Hysteria2 混淆" "${hysteria2ObfsType}"
    fi

    [[ "${inputsOnly}" == true ]] || hysteria2RequireSingBoxField masquerade 1.11.0 || return 1
    if ! hysteria2ValidateMasquerade "${existingMasquerade}" true; then
        errorCard "上次 Hysteria2 masquerade 不合法，请重新输入"
        [[ -z "${AUTO_INSTALL:-}" ]] || return 1
        existingMasquerade=
    fi
    if [[ -n "${hysteria2ObfsType:-}" ]]; then
        menuLine "启用混淆后，普通浏览器无法以标准 HTTP/3 访问这里的网页"
    fi
    while true; do
        echoContent yellow "请输入 Hysteria2 认证失败伪装[优先 file:///srv/my-site/ 自有静态目录或 http/https 自有网站，local 使用已有本地站点，notes/photos/docs 内置起点，回车保持 ${existingMasquerade:-固定404响应}，off 恢复固定404响应]"
        menuReadChoice hysteria_masquerade "伪装URL:" parameterInput true || return 1
        parameterInput=${parameterInput:-${existingMasquerade}}
        [[ "${parameterInput}" != off && "${parameterInput}" != none ]] || parameterInput=
        if hysteria2ValidateMasquerade "${parameterInput}" true; then
            hysteria2Masquerade=${parameterInput}
            break
        fi
        errorCard "请输入有效的自有网站 URL、file:// 目录或 local、notes、photos、docs；目录需有可读首页且无私有文件、链接或安装标记"
        [[ -z "${AUTO_INSTALL:-}" ]] || return 1
    done
    statusCard "Hysteria2 masquerade" "${hysteria2Masquerade:-固定404响应}"
}


# firewalld 端口跳跃规则
addFirewalldPortHopping() {

    local start=$1
    local end=$2
    local targetPort=$3
    local outputVar=${4:-}
    local port
    local rule
    local queryStatus
    local addedPorts=
    [[ -z "${outputVar}" ]] || printf -v "${outputVar}" '%s' ""
    for port in $(seq "$start" "$end"); do
        rule="port=${port}:proto=udp:toport=${targetPort}"
        if sudo firewall-cmd --zone=public --permanent --query-forward-port="${rule}" >/dev/null 2>&1; then
            continue
        else
            queryStatus=$?
            if [[ "${queryStatus}" != "1" ]]; then
                return 1
            fi
        fi
        if sudo firewall-cmd --zone=public --permanent --add-forward-port="${rule}"; then
            addedPorts="${addedPorts:+${addedPorts},}${port}"
            [[ -z "${outputVar}" ]] || printf -v "${outputVar}" '%s' "${addedPorts}"
        else
            return 1
        fi
    done
    if ! sudo firewall-cmd --reload; then
        return 1
    fi
}

rollbackFirewalldPortHopping() {
    local start=$1 end=$2 targetPort=$3 addedPorts=$4 addedMasquerade=$5 undoAllow=${6:-false}
    local remainingPorts= permanentRules forwardStateKey remainingStateKey
    local status=0
    forwardStateKey=$(padmFirewalldForwardStateKey "${start}" "${end}" "${targetPort}" "${addedPorts}")
    if [[ -n "${addedPorts}" ]]; then
        removeFirewalldForwardPortRange "${start}" "${end}" "${targetPort}" "owned=${addedPorts}" >/dev/null 2>&1 || status=1
        if permanentRules=$(padmFirewalldPermanentCommand --list-forward-ports); then
            remainingPorts=$(awk -v owned="${addedPorts}" -v target="${targetPort}" '
                BEGIN { count = split(owned, ports, ",") }
                {
                    for (i = 1; i <= NF; i++) existing[$i] = 1
                }
                END {
                    separator = ""
                    for (i = 1; i <= count; i++) {
                        if (("port=" ports[i] ":proto=udp:toport=" target) in existing) {
                            printf "%s%s", separator, ports[i]
                            separator = ","
                        }
                    }
                }
            ' <<<"${permanentRules}") || { remainingPorts=${addedPorts}; status=1; }
            # 永久规则已删但 reload 失败时，仍需保留本次归属以便再次同步运行态。
            [[ "${status}" == 0 || -n "${remainingPorts}" ]] || remainingPorts=${addedPorts}
        else
            remainingPorts=${addedPorts}
            status=1
            protocolPortHoppingStatusCard "回滚后防火墙状态读取失败，保留本次新增归属供重试"
        fi
    fi
    if [[ "${undoAllow}" == true ]]; then
        denyPort "${start}:${end}" udp >/dev/null 2>&1 || status=1
    fi
    if [[ -n "${remainingPorts}" ]]; then
        remainingStateKey=$(padmFirewalldForwardStateKey "${start}" "${end}" "${targetPort}" "${remainingPorts}")
        if ! padmFirewallStateAdd "${remainingStateKey}"; then
            protocolPortHoppingStatusCard "端口跳跃回滚失败，残留规则归属记录失败，请手动检查防火墙"
            status=1
        elif [[ "${remainingStateKey}" != "${forwardStateKey}" ]]; then
            padmFirewallStateRemove "${forwardStateKey}" || { protocolPortHoppingStatusCard "端口跳跃旧归属清理失败"; status=1; }
        fi
        status=1
    else
        padmFirewallStateRemove "${forwardStateKey}" || { protocolPortHoppingStatusCard "端口跳跃归属清理失败"; status=1; }
    fi
    if [[ "${addedMasquerade}" == true ]]; then
        if [[ -n "${remainingPorts}" ]] || ! removeFirewalldMasqueradeRule; then
            if ! padmFirewallStateAdd masquerade:firewalld; then
                protocolPortHoppingStatusCard "端口跳跃回滚失败，masquerade 归属记录失败，请手动检查防火墙"
            fi
            status=1
        else
            padmFirewallStateRemove masquerade:firewalld || { protocolPortHoppingStatusCard "masquerade 归属清理失败"; status=1; }
        fi
    fi
    return "${status}"
}

portHoppingPersistIptablesRules() {
    if command -v netfilter-persistent >/dev/null 2>&1; then
        sudo netfilter-persistent save >/dev/null 2>&1 || return 1
        return 0
    fi
    return 2
}

rollbackPortHoppingIptablesRule() {
    local type=$1
    local start=$2
    local end=$3
    local targetPort=$4
    local persistStatus

    iptables -t nat -D PREROUTING -p udp --dport "${start}:${end}" -m comment --comment "neil1123-vip_${type}_portHopping" -j DNAT --to-destination ":${targetPort}" >/dev/null 2>&1 || return 1
    if portHoppingPersistIptablesRules; then
        return 0
    else
        persistStatus=$?
    fi
    [[ "${persistStatus}" == "2" ]]
}

portHoppingWarnIptablesNotPersistent() {
    statusCard "端口跳跃持久化" "未检测到 netfilter-persistent，当前规则仅在本次运行期生效" "如需开机保留，请安装 netfilter-persistent 后重新配置"
}


# 端口跳跃
addPortHopping() {
    local type=$1
    local targetPort=$2
    local currentPortHoppingStart=
    local currentPortHoppingEnd=
    if [[ "${type}" == "hysteria2" ]]; then
        currentPortHoppingStart=${hysteria2PortHoppingStart:-}
        currentPortHoppingEnd=${hysteria2PortHoppingEnd:-}
    elif [[ "${type}" == "tuic" ]]; then
        currentPortHoppingStart=${tuicPortHoppingStart:-}
        currentPortHoppingEnd=${tuicPortHoppingEnd:-}
    fi
    if [[ -n "${currentPortHoppingStart}" || -n "${currentPortHoppingEnd}" ]]; then
        protocolPortHoppingStatusCard "已添加不可重复添加，可删除后重新添加"
        return 0
    fi
    if padmFirewalldForwardStateKeyForTarget "${targetPort}" >/dev/null 2>&1; then
        if ! systemctl is-active --quiet firewalld 2>/dev/null; then
            protocolPortHoppingStatusCard "未启动 firewalld 防火墙，无法设置端口跳跃"
            return 1
        fi
    fi

    echoContent title "\n┌─ 端口跳跃配置 ─────────────────────────────────────"
    menuLine "仅支持 Hysteria2、Tuic"
    menuLine "通过防火墙将指定范围的 UDP 端口转发至协议监听端口"
    menuLine "可在 30000–40000 内选约 1000 个端口，避开其他转发范围"
    menuClose

    echoContent yellow "请输入端口跳跃的范围，例如[30000-31000]"

    local portHoppingRange= portStart= portEnd=
    while true; do
        autoRead port_hopping_range "范围:" portHoppingRange || return 0
        if [[ -z "${portHoppingRange}" ]]; then
            protocolPortHoppingRangeStatusCard "范围不可为空"
            continue
        fi
        if [[ "${portHoppingRange}" != *-* ]]; then
            protocolPortHoppingRangeStatusCard "范围不合法"
            continue
        fi
        portStart=${portHoppingRange%%-*}
        portEnd=${portHoppingRange#*-}

        if [[ -z "${portStart}" || -z "${portEnd}" ]] ||
            ! validPortNumber "${portStart}" || ! validPortNumber "${portEnd}" ||
            ((10#${portStart} < 30000 || 10#${portStart} > 40000 || 10#${portEnd} < 30000 || 10#${portEnd} > 40000 || 10#${portEnd} < 10#${portStart})); then
            protocolPortHoppingRangeStatusCard "范围不合法"
            continue
        fi
        break
    done
    protocolPortHoppingRangeStatusCard "${portHoppingRange}"
    # 运行态为空时先回收旧归属和开放范围，避免旧状态遮住新规则。
    while padmFirewalldForwardStateKeyForTarget "${targetPort}" >/dev/null 2>&1 ||
        padmIptablesForwardStateKeyForTarget "${type}" "${targetPort}" >/dev/null 2>&1; do
        if ! deletePortHoppingRules "${type}" "" "" "${targetPort}"; then
            protocolPortHoppingStatusCard "旧端口跳跃规则清理失败，已取消添加端口跳跃"
            return 1
        fi
    done
    if systemctl is-active --quiet firewalld 2>/dev/null; then
                local existingForwardPorts
                if ! existingForwardPorts=$(sudo firewall-cmd --zone=public --permanent --list-forward-ports); then
                    protocolPortHoppingStatusCard "防火墙转发规则读取失败，已取消添加端口跳跃"
                    return 1
                fi
                if ! awk -v candidateStart="${portStart}" -v candidateEnd="${portEnd}" -v targetPort="${targetPort}" '
                    {
                        for (i = 1; i <= NF; i++) {
                            split($i, rule, ":")
                            if (rule[1] !~ /^port=[0-9]+(-[0-9]+)?$/ || rule[2] != "proto=udp") continue
                            if (rule[3] == "toport=" targetPort && $i !~ /:toaddr=.+/) continue
                            count = split(substr(rule[1], 6), range, "-")
                            start = range[1] + 0
                            end = range[count] + 0
                            if (start < 1 || end > 65535 || start > end) continue
                            if (start <= candidateEnd && end >= candidateStart) exit 1
                        }
                    }
                ' <<<"${existingForwardPorts}"; then
                    protocolPortHoppingStatusCard "范围与现有 UDP 转发规则重叠，已取消添加端口跳跃"
                    return 1
                fi
                local addedMasquerade=
                local addedForwardPorts=
                local forwardStateKey
                if sudo firewall-cmd --zone=public --permanent --query-masquerade >/dev/null 2>&1; then
                    addedMasquerade=
                else
                    local masqueradeQueryStatus=$?
                    if [[ "${masqueradeQueryStatus}" != "1" ]]; then
                        protocolPortHoppingStatusCard "防火墙 masquerade 状态读取失败，已取消添加端口跳跃"
                        return 1
                    fi
                    addedMasquerade=true
                fi
                if ! sudo firewall-cmd --zone=public --permanent --add-masquerade || ! sudo firewall-cmd --reload || ! addFirewalldPortHopping "${portStart}" "${portEnd}" "${targetPort}" addedForwardPorts || ! sudo firewall-cmd --zone=public --list-forward-ports | grep -q "toport=${targetPort}"; then
                    rollbackFirewalldPortHopping "${portStart}" "${portEnd}" "${targetPort}" "${addedForwardPorts}" "${addedMasquerade}" || true
                    protocolPortHoppingStatusCard "端口跳跃添加失败，已尝试回滚本次 firewalld 规则"
                    return 1
                fi
                if ! ( allowPort "${portStart}:${portEnd}" udp ); then
                    rollbackFirewalldPortHopping "${portStart}" "${portEnd}" "${targetPort}" "${addedForwardPorts}" "${addedMasquerade}" || true
                    protocolPortHoppingStatusCard "端口跳跃开放端口失败，已尝试回滚本次 firewalld 规则"
                    return 1
                fi
                forwardStateKey=$(padmFirewalldForwardStateKey "${portStart}" "${portEnd}" "${targetPort}" "${addedForwardPorts}")
                if ! padmFirewallStateAdd "${forwardStateKey}"; then
                    rollbackFirewalldPortHopping "${portStart}" "${portEnd}" "${targetPort}" "${addedForwardPorts}" "${addedMasquerade}" true || true
                    protocolPortHoppingStatusCard "端口跳跃状态记录失败，已尝试回滚本次 firewalld 规则"
                    return 1
                fi
                if [[ "${addedMasquerade}" == "true" ]] && ! padmFirewallStateAdd masquerade:firewalld; then
                    rollbackFirewalldPortHopping "${portStart}" "${portEnd}" "${targetPort}" "${addedForwardPorts}" "${addedMasquerade}" true || true
                    protocolPortHoppingStatusCard "端口跳跃状态记录失败，已尝试回滚本次 firewalld 规则"
                    return 1
                fi
            else
                local existingRules
                if ! existingRules=$(iptables-save -t nat); then
                    protocolPortHoppingStatusCard "防火墙转发规则读取失败，已取消添加端口跳跃"
                    return 1
                fi
                if ! awk -v candidateStart="${portStart}" -v candidateEnd="${portEnd}" -v targetPort="${targetPort}" '
                    $1 == "-A" && $2 == "PREROUTING" {
                        ports = protocol = target = destination = ""
                        for (i = 1; i <= NF; i++) {
                            if ($i == "--dport" || $i == "--dports") ports = $(i + 1)
                            else if ($i == "-p") protocol = $(i + 1)
                            else if ($i == "-j") target = $(i + 1)
                            else if ($i == "--to-destination") destination = $(i + 1)
                        }
                        if (protocol != "udp" || target != "DNAT" || destination == ":" targetPort) next
                        portCount = split(ports, portRanges, ",")
                        for (portIndex = 1; portIndex <= portCount; portIndex++) {
                            if (portRanges[portIndex] !~ /^[0-9]+(:[0-9]+)?$/) continue
                            count = split(portRanges[portIndex], range, ":")
                            start = range[1] + 0
                            end = range[count] + 0
                            if (start < 1 || end > 65535 || start > end) continue
                            if (start <= candidateEnd && end >= candidateStart) exit 1
                        }
                    }
                ' <<<"${existingRules}"; then
                    protocolPortHoppingStatusCard "范围与现有端口跳跃规则重叠，已取消添加端口跳跃"
                    return 1
                fi
                if ! iptables -t nat -A PREROUTING -p udp --dport "${portStart}:${portEnd}" -m comment --comment "neil1123-vip_${type}_portHopping" -j DNAT --to-destination ":${targetPort}"; then
                    rollbackPortHoppingIptablesRule "${type}" "${portStart}" "${portEnd}" "${targetPort}" || true
                    protocolPortHoppingStatusCard "端口跳跃添加失败，已尝试回滚本次 iptables 规则"
                    return 1
                fi
                local persistStatus=0
                local savedRules
                if portHoppingPersistIptablesRules; then
                    persistStatus=0
                else
                    persistStatus=$?
                fi
                if [[ "${persistStatus}" == "1" ]]; then
                    rollbackPortHoppingIptablesRule "${type}" "${portStart}" "${portEnd}" "${targetPort}" || true
                    protocolPortHoppingStatusCard "端口跳跃添加失败，已尝试回滚本次 iptables 规则"
                    return 1
                fi
                if ! savedRules=$(iptables-save) || ! grep -q "neil1123-vip_${type}_portHopping" <<<"${savedRules}"; then
                    rollbackPortHoppingIptablesRule "${type}" "${portStart}" "${portEnd}" "${targetPort}" || true
                    protocolPortHoppingStatusCard "端口跳跃添加失败，已尝试回滚本次 iptables 规则"
                    return 1
                fi
                if ! allowPort "${portStart}:${portEnd}" udp; then
                    rollbackPortHoppingIptablesRule "${type}" "${portStart}" "${portEnd}" "${targetPort}" || true
                    protocolPortHoppingStatusCard "端口跳跃开放端口失败，已尝试回滚本次 iptables 规则"
                    return 1
                fi
                local forwardStateKey
                forwardStateKey=$(padmIptablesForwardStateKey "${type}" "${portStart}" "${portEnd}" "${targetPort}")
                if ! padmFirewallStateAdd "${forwardStateKey}"; then
                    rollbackPortHoppingIptablesRule "${type}" "${portStart}" "${portEnd}" "${targetPort}" || true
                    denyPort "${portStart}:${portEnd}" udp >/dev/null 2>&1 || true
                    protocolPortHoppingStatusCard "端口跳跃状态记录失败，已尝试回滚本次 iptables 规则"
                    return 1
                fi
                if [[ "${persistStatus}" == "2" ]]; then
                    portHoppingWarnIptablesNotPersistent
                fi
            fi
    protocolPortHoppingStatusCard "端口跳跃添加成功"
}


# 读取端口跳跃的配置
readPortHopping() {
    local type=$1
    local targetPort=$2
    local portHoppingStart=
    local portHoppingEnd=
    local portHopping=
    case "${type}" in
    hysteria2) hysteria2PortHoppingStart=; hysteria2PortHoppingEnd=; hysteria2PortHopping= ;;
    tuic) tuicPortHoppingStart=; tuicPortHoppingEnd=; tuicPortHopping= ;;
    *) return 1 ;;
    esac

    local forwardStateKey stateKind stateBackend= stateType stateStart= stateEnd= stateTarget ownership extra
    if forwardStateKey=$(padmFirewalldForwardStateKeyForTarget "${targetPort}"); then
        IFS=: read -r stateKind stateBackend stateType stateStart stateEnd stateTarget ownership extra <<<"${forwardStateKey}"
    elif forwardStateKey=$(padmIptablesForwardStateKeyForTarget "${type}" "${targetPort}"); then
        IFS=: read -r stateKind stateBackend stateType stateStart stateEnd stateTarget <<<"${forwardStateKey}"
    fi
    if [[ -n "${stateBackend}" ]]; then
        validPortNumber "${stateStart}" && validPortNumber "${stateEnd}" &&
            ((10#${stateStart} <= 10#${stateEnd})) || return 1
    fi
    if [[ "${stateBackend}" == firewalld ]]; then
        systemctl is-active --quiet firewalld || return 0
    fi
    if [[ "${stateBackend}" == firewalld ]] ||
        { [[ -z "${stateBackend}" ]] && systemctl is-active --quiet firewalld 2>/dev/null; }; then
        local forwardPorts
        if forwardPorts=$(sudo firewall-cmd --zone=public --list-forward-ports); then
            portHopping=$(awk -v targetPort="${targetPort}" -v stateStart="${stateStart}" -v stateEnd="${stateEnd}" '
                {
                    for (i = 1; i <= NF; i++) {
                        split($i, rule, ":")
                        if (rule[1] !~ /^port=[0-9]+$/ || rule[2] != "proto=udp" || rule[3] != "toport=" targetPort) continue
                        if ($i ~ /:toaddr=.+/) continue
                        port = substr(rule[1], 6) + 0
                        if (port < 1 || port > 65535) continue
                        sawRule = 1
                        if (stateStart != "" && (port < stateStart || port > stateEnd)) continue
                        if (!(port in ports)) { ports[port] = 1; count++ }
                        if (!start || port < start) start = port
                        if (!end || port > end) end = port
                    }
                }
                END {
                    if (!count) { if (sawRule) exit 1; exit }
                    if (count != end - start + 1 || (stateStart != "" && (start != stateStart || end != stateEnd))) exit 1
                    print start ":" end
                }
            ' <<<"${forwardPorts}") || return 1
            portHoppingStart=${portHopping%%:*}
            portHoppingEnd=${portHopping#*:}
        else
            return 1
        fi
    else
        local iptablesRules
        if iptablesRules=$(iptables-save -t nat); then
            portHopping=$(awk -v marker="neil1123-vip_${type}_portHopping" -v targetPort="${targetPort}" -v stateStart="${stateStart}" -v stateEnd="${stateEnd}" '
            $1 == "-A" && $2 == "PREROUTING" {
                comment = destination = ports = protocol = target = ""
                for (i = 1; i <= NF; i++) {
                    if ($i == "--comment") comment = $(i + 1)
                    else if ($i == "--to-destination") destination = $(i + 1)
                    else if ($i == "--dport") ports = $(i + 1)
                    else if ($i == "-p") protocol = $(i + 1)
                    else if ($i == "-j") target = $(i + 1)
                }
                if ((comment != marker && comment != "\"" marker "\"") || destination != ":" targetPort || protocol != "udp" || target != "DNAT") next
                if (ports !~ /^[0-9]+(:[0-9]+)?$/) next
                count = split(ports, range, ":")
                start = range[1] + 0
                end = range[count] + 0
                if (start < 1 || end > 65535 || start > end) next
                if (stateStart != "" && (start != stateStart || end != stateEnd)) { bad = 1; next }
                if (found && (start != firstStart || end != firstEnd)) { bad = 1; next }
                found = 1
                firstStart = start
                firstEnd = end
            }
            END {
                if (bad) exit 1
                if (found) print firstStart ":" firstEnd
            }
            ' <<<"${iptablesRules}") || return 1
            portHoppingStart=${portHopping%%:*}
            portHoppingEnd=${portHopping#*:}
        else
            return 1
        fi
    fi
    if [[ -n "${portHoppingStart}" && -n "${portHoppingEnd}" ]]; then
        portHopping="${portHoppingStart}-${portHoppingEnd}"
    else
        portHopping=
    fi
    if [[ "${type}" == "hysteria2" ]]; then
        hysteria2PortHoppingStart="${portHoppingStart}"
        hysteria2PortHoppingEnd=${portHoppingEnd}
        hysteria2PortHopping="${portHopping}"
    elif [[ "${type}" == "tuic" ]]; then
        tuicPortHoppingStart="${portHoppingStart}"
        tuicPortHoppingEnd="${portHoppingEnd}"
        tuicPortHopping="${portHopping}"
    fi
}

# 删除端口跳跃 iptables 规则
deletePortHoppingRules() {
    local type=$1
    local start=$2
    local end=$3
    local targetPort=$4
    local status=0
    local forwardStateKey stateKind stateBackend stateType stateStart stateEnd stateTarget ownership= extra
    local selectedBackend=
    if forwardStateKey=$(padmFirewalldForwardStateKeyForTarget "${targetPort}"); then
        IFS=: read -r stateKind stateBackend stateType stateStart stateEnd stateTarget ownership extra <<<"${forwardStateKey}"
        start=${stateStart}
        end=${stateEnd}
        selectedBackend=firewalld
    elif forwardStateKey=$(padmIptablesForwardStateKeyForTarget "${type}" "${targetPort}"); then
        IFS=: read -r stateKind stateBackend stateType stateStart stateEnd stateTarget <<<"${forwardStateKey}"
        start=${stateStart}
        end=${stateEnd}
        selectedBackend=iptables
    elif systemctl is-active --quiet firewalld 2>/dev/null; then
        forwardStateKey=$(padmFirewalldForwardStateKey "${start}" "${end}" "${targetPort}")
        selectedBackend=firewalld
    else
        forwardStateKey=$(padmIptablesForwardStateKey "${type}" "${start}" "${end}" "${targetPort}")
        selectedBackend=iptables
    fi
    if [[ "${selectedBackend}" == "firewalld" ]]; then
        if ! removeFirewalldForwardPortRange "${start}" "${end}" "${targetPort}" "${ownership}"; then
            status=1
        fi
    else
        if ! removeIptablesPortHoppingRules "${type}" "${start}" "${end}" "${targetPort}"; then
            status=1
        fi
    fi
    if [[ "${status}" == "0" ]] && ! denyPort "${start}:${end}" udp; then
        status=1
    fi
    if [[ "${status}" == "0" && "${selectedBackend}" == "firewalld" ]] && padmFirewallStateHas masquerade:firewalld; then
        local remainingForwardPorts
        if ! remainingForwardPorts=$(padmFirewalldPermanentCommand --list-forward-ports); then
            status=1
        elif [[ -z "${remainingForwardPorts//[[:space:]]/}" ]]; then
            if removeFirewalldMasqueradeRule; then
                padmFirewallStateRemove masquerade:firewalld || status=1
            else
                status=1
            fi
        fi
    fi
    if [[ "${status}" == "0" ]] && ! padmFirewallStateRemove "${forwardStateKey}"; then
        status=1
    fi
    return "${status}"
}


# 端口跳跃管理
portHoppingMenu() {
    local type=$1
    local targetPort=
    local portHoppingStart=
    local portHoppingEnd=
    local forwardStateKey=
    local stateBackend=
    local stateRangeFallback=false
    local hadForwardState=false

    if [[ "${type}" == "hysteria2" ]]; then
        targetPort=${singBoxHysteria2Port}
    elif [[ "${type}" == "tuic" ]]; then
        targetPort=${singBoxTuicPort}
    else
        return 1
    fi

    if forwardStateKey=$(padmFirewalldForwardStateKeyForTarget "${targetPort}"); then
        stateBackend=firewalld
    elif forwardStateKey=$(padmIptablesForwardStateKeyForTarget "${type}" "${targetPort}"); then
        stateBackend=iptables
    fi
    [[ -n "${stateBackend}" ]] && hadForwardState=true
    # 非 firewalld 后端需要 iptables；已有永久 firewalld 归属时允许离线进入删除流程。
    if [[ "${stateBackend}" != firewalld ]] &&
        { [[ "${stateBackend}" == iptables ]] || ! systemctl is-active --quiet firewalld 2>/dev/null; } &&
        ! command -v iptables >/dev/null 2>&1; then
        protocolPortHoppingStatusCard "无法识别 iptables 工具，无法使用端口跳跃，退出安装"
        return 1
    fi

    if ! readPortHopping "${type}" "${targetPort}"; then
        [[ "${hadForwardState}" == true ]] || return 1
        stateRangeFallback=true
    else
        if [[ "${type}" == "hysteria2" ]]; then
            portHoppingStart=${hysteria2PortHoppingStart}
            portHoppingEnd=${hysteria2PortHoppingEnd}
        else
            portHoppingStart=${tuicPortHoppingStart}
            portHoppingEnd=${tuicPortHoppingEnd}
        fi
    fi

    local selectPortHoppingStatus= actionStatus=0 rangeChanged=
    while true; do
        echoContent title "\n┌─ 端口跳跃 ─────────────────────────────────────────"
        menuItem 1 "添加端口跳跃" "配置 UDP 端口范围转发到当前服务端口"
        menuItem 2 "删除端口跳跃"
        menuItem 3 "查看端口跳跃" "显示当前端口跳跃范围"
        menuReturnItem 0 "返回"
        menuClose
        selectPortHoppingStatus=
        menuReadChoice port_hopping_menu "请选择:" selectPortHoppingStatus interactive || return 0
        case "${selectPortHoppingStatus}" in
        1)
            [[ "${stateRangeFallback}" == false ]] || {
                protocolPortHoppingStatusCard "端口跳跃运行态读取失败，无法添加，请先删除现有归属规则"
                return 1
            }
            addPortHopping "${type}" "${targetPort}" || actionStatus=$?
            break
            ;;
        2)
            if deletePortHoppingRules "${type}" "${portHoppingStart}" "${portHoppingEnd}" "${targetPort}"; then
                protocolPortHoppingStatusCard "删除成功"
            else
                actionStatus=$?
                protocolPortHoppingStatusCard "删除失败，请检查防火墙规则"
            fi
            break
            ;;
        3)
            if [[ "${stateRangeFallback}" == true ]]; then
                protocolPortHoppingStatusCard "端口跳跃运行态读取失败，无法查看，请先删除现有归属规则"
                return 1
            elif [[ -n "${portHoppingStart}" && -n "${portHoppingEnd}" ]]; then
                protocolPortHoppingStatusCard "当前端口跳跃范围为: ${portHoppingStart}-${portHoppingEnd}"
            else
                protocolPortHoppingStatusCard "未设置端口跳跃"
            fi
            return 0
            ;;
        0) return 0 ;;
        *) coreSelectionErrorCard "选择错误" ;;
        esac
    done
    # 取消、重复添加或完整回滚不刷新；规则已变化时，即使后续清理失败也同步订阅。
    if [[ "${selectPortHoppingStatus}" == 2 && "${hadForwardState}" == true &&
        "${stateRangeFallback}" == true ]]; then
        rangeChanged=true
    elif [[ "${selectPortHoppingStatus}" == 2 && "${actionStatus}" == 0 && "${hadForwardState}" == true ]] &&
        ! padmFirewalldForwardStateKeyForTarget "${targetPort}" >/dev/null 2>&1 &&
        ! padmIptablesForwardStateKeyForTarget "${type}" "${targetPort}" >/dev/null 2>&1; then
        rangeChanged=true
    elif readPortHopping "${type}" "${targetPort}"; then
        if [[ "${type}" == "hysteria2" ]]; then
            [[ "${portHoppingStart}:${portHoppingEnd}" == "${hysteria2PortHoppingStart}:${hysteria2PortHoppingEnd}" ]] || rangeChanged=true
        elif [[ "${type}" == "tuic" ]]; then
            [[ "${portHoppingStart}:${portHoppingEnd}" == "${tuicPortHoppingStart}:${tuicPortHoppingEnd}" ]] || rangeChanged=true
        fi
    else
        return 1
    fi
    if [[ "${rangeChanged}" == "true" ]] && ! refreshManagedProtocolSubscriptions "${type} 端口跳跃"; then
        protocolPortHoppingStatusCard "端口跳跃规则已变化，但订阅刷新失败，请手动刷新订阅"
        return 1
    fi
    return "${actionStatus}"
}


# 初始化 TUIC 协议参数
initTuicProtocol() {
    local defaultAlgorithm=${tuicAlgorithm:-cubic} selectedAlgorithm=
    case "${defaultAlgorithm}" in
    cubic | bbr | new_reno) ;;
    *)
        errorCard "上次 Tuic 拥塞算法不合法，请重新选择"
        [[ -z "${AUTO_INSTALL:-}" ]] || return 1
        defaultAlgorithm=cubic
        ;;
    esac
    if [[ -n "${tuicAlgorithm:-}" &&
        "${tuicAlgorithm}" == "${defaultAlgorithm}" &&
        ( -n "${lastInstallationConfig:-}" || "${PADM_INSTALL_TUIC_INPUTS_PREPARED:-}" == true ) ]]; then
        tuicAlgorithmStatusCard "${tuicAlgorithm}"
        return 0
    fi

    echoContent title "\n┌─ Tuic 拥塞控制算法 ─────────────────────────────────"
    menuRecommendedItem 1 "cubic" "sing-box 默认算法"
    menuItem 2 "bbr" "高带宽或长距离链路可尝试"
    menuItem 3 "new_reno" "侧重兼容性"
    menuReturnItem 0 "返回"
    menuClose
    while true; do
        menuReadChoice tuic_algorithm_menu "请选择[回车保持 ${defaultAlgorithm}]:" selectedAlgorithm true || return 1
        case "${selectedAlgorithm:-${defaultAlgorithm}}" in
        1 | cubic) tuicAlgorithm=cubic ;;
        2 | bbr) tuicAlgorithm=bbr ;;
        3 | new_reno) tuicAlgorithm=new_reno ;;
        0) return 1 ;;
        *)
            errorCard "请选择 1、2、3 或 0"
            [[ -z "${AUTO_INSTALL:-}" ]] || return 1
            continue
            ;;
        esac
        tuicAlgorithmStatusCard "${tuicAlgorithm}"
        return 0
    done
}


# 初始化realityKey
initRealityKey() {
    echoContent title "\n┌─ Reality Key ─────────────────────────────────────"
    menuLine "生成 Reality key"
    menuClose
    if [[ -n "${currentRealityPublicKey}" && -z "${lastInstallationConfig}" ]]; then
        menuReadChoice reality_history_key "读取到上次安装记录，PublicKey为 [${currentRealityPublicKey}]，是否复用上次的PublicKey/PrivateKey？[y/n]:" historyKeyStatus true || return 1
        if [[ "${historyKeyStatus}" == "y" ]]; then
            realityPrivateKey=${currentRealityPrivateKey}
            realityPublicKey=${currentRealityPublicKey}
        fi
    elif [[ -n "${currentRealityPublicKey}" && -n "${lastInstallationConfig}" ]]; then
        realityPrivateKey=${currentRealityPrivateKey}
        realityPublicKey=${currentRealityPublicKey}
    fi
    if [[ -z "${realityPrivateKey}" ]]; then
        if [[ "${selectCoreType:-${coreInstallType:-}}" == "2" ]]; then
            local singBoxBinary="$(coreSingBoxBinaryPath)"
            if ! realityX25519Key=$("${singBoxBinary}" generate reality-keypair); then
                errorCard "Reality Key 生成失败"
                return 1
            fi
            realityPrivateKey=$(printf '%s\n' "${realityX25519Key}" | awk '$1 ~ /^PrivateKey:?$/ { print $2; exit }')
            realityPublicKey=$(printf '%s\n' "${realityX25519Key}" | awk '$1 ~ /^PublicKey:?$/ { print $2; exit }')
            if [[ -z "${realityPrivateKey}" || -z "${realityPublicKey}" ]]; then
                errorCard "Reality Key 生成结果不完整"
                return 1
            fi
        else
            menuReadChoice reality_private_key "请输入Private Key[回车自动生成]:" historyPrivateKey true || return 1
            if [[ -n "${historyPrivateKey}" ]]; then
                realityX25519Key=$("$(coreXrayBinaryPath)" x25519 -i "${historyPrivateKey}") || return 1
            else
                realityX25519Key=$("$(coreXrayBinaryPath)" x25519) || return 1
            fi
            realityPrivateKey=$(echo "${realityX25519Key}" | grep "PrivateKey" | awk '{print $2}')
            realityPublicKey=$(echo "${realityX25519Key}" | grep "Password" | awk '{print $3}')
            if [[ -z "${realityPrivateKey}" || -z "${realityPublicKey}" ]]; then
                errorCard "Reality Key 生成结果不完整"
                return 1
            fi
            statusCard "Reality Key" "publicKey:${realityPublicKey}"
        fi
    fi
    if [[ "${selectCoreType:-${coreInstallType:-}}" == "2" ]]; then
        local realityKeyPath realityKeyStage
        realityKeyPath=$(realityKeyFile) || return 1
        padmCreateTempFileForTarget realityKeyStage "${realityKeyPath}" reality || return 1
        printf 'publicKey:%s\n' "${realityPublicKey}" >"${realityKeyStage}" || { padmRemoveCleanupPath "${realityKeyStage}"; return 1; }
        commitGeneratedFile "${realityKeyStage}" "${realityKeyPath}" 600 || { padmRemoveCleanupPath "${realityKeyStage}"; return 1; }
    fi
    [[ -n "${realityPrivateKey}" && -n "${realityPublicKey}" ]]
}

# 初始化 mldsa65Seed
initRealityMldsa65() {
    echoContent title "\n┌─ Reality ML-DSA-65 ───────────────────────────────"
    menuLine "生成 Reality ML-DSA-65"
    menuClose
    local tlsPingResult= length= historyMldsa65Status= realityMldsa65=
    local nextSeed="${realityMldsa65Seed:-}" nextVerify="${realityMldsa65Verify:-}"
    local target="${realityTargetHost}:${realityTargetPort}"
    tlsPingResult=$("$(coreXrayBinaryPath)" tls ping "${target}" 2>/dev/null) || {
        errorCard "Reality ML-DSA-65 目标检测失败"
        return 1
    }
    if echo "${tlsPingResult}" | awk '/Pinging with SNI/{inSni=1; next} inSni && /TLS Post-Quantum key exchange:.*X25519MLKEM768/{found=1} END{exit found ? 0 : 1}'; then
        length=$(echo "${tlsPingResult}" | awk '/Pinging with SNI/{inSni=1; next} inSni && /Certificate chain/{print $5; exit}')

        if [[ "${length}" =~ ^[0-9]+$ ]] && [ "${length}" -gt 3500 ]; then
            if [[ -n "${currentRealityMldsa65Seed}" && -z "${lastInstallationConfig}" ]]; then
                autoRead reality_history_mldsa65 "读取到上次安装记录，Seed为 [${currentRealityMldsa65Seed}]，Verify为 [${currentRealityMldsa65Verify}]，是否复用？[y/n]:" historyMldsa65Status || return 1
                if [[ "${historyMldsa65Status}" == "y" ]]; then
                    nextSeed=${currentRealityMldsa65Seed}
                    nextVerify=${currentRealityMldsa65Verify}
                fi
            elif [[ -n "${currentRealityMldsa65Seed}" && -n "${lastInstallationConfig}" ]]; then
                nextSeed=${currentRealityMldsa65Seed}
                nextVerify=${currentRealityMldsa65Verify}
            fi
            if [[ -z "${nextSeed}" ]]; then
                if ! realityMldsa65=$("$(coreXrayBinaryPath)" mldsa65); then
                    errorCard "Reality ML-DSA-65 生成失败"
                    return 1
                fi
                nextSeed=$(printf '%s\n' "${realityMldsa65}" | awk '$1 ~ /^Seed:?$/ { print $2; exit }')
                nextVerify=$(printf '%s\n' "${realityMldsa65}" | awk '$1 ~ /^Verify:?$/ { print $2; exit }')
            fi
            [[ -n "${nextSeed}" && -n "${nextVerify}" ]] || { errorCard "Reality ML-DSA-65 生成结果不完整"; return 1; }
            realityMldsa65Seed=${nextSeed}
            realityMldsa65Verify=${nextVerify}
        else
            statusCard "Reality ML-DSA-65" "目标域名支持 X25519MLKEM768，但是证书长度不足，忽略 ML-DSA-65"
        fi
    else
        statusCard "Reality ML-DSA-65" "目标域名不支持 X25519MLKEM768，忽略 ML-DSA-65"
    fi
}

parseHostPort() {
    local input=$1
    local defaultPort=${2:-443}
    local host port
    host=${input%:*}
    port=${input##*:}
    if [[ "${host}" == "${input}" || -z "${port}" ]]; then
        port=${defaultPort}
    fi
    printf '%s:%s\n' "${host}" "${port}"
}

validateRealityTarget() {
    local targetHost=$1
    local targetPort=$2
    padmIsValidHostName "${targetHost}" && validPortNumber "${targetPort}"
}

collectTLSProfile() {
    tlsEnabled=true
    if [[ -n "${domain:-}" ]]; then
        tlsCertDomain=${domain%%:*}
    elif [[ -n "${currentHost:-}" ]]; then
        tlsCertDomain=${currentHost}
    elif declare -F resolveInstalledTLSDomain >/dev/null 2>&1; then
        tlsCertDomain=$(resolveInstalledTLSDomain 2>/dev/null || true)
    else
        tlsCertDomain=
    fi
    tlsSNI=${tlsCertDomain}
    tlsCertFile="/etc/padm/tls/${tlsCertDomain}.crt"
    tlsKeyFile="/etc/padm/tls/${tlsCertDomain}.key"
}

collectEntryProfile() {
    local entryHostFile storedEntry= strictDomain=false implicitEntry=false
    realityStrictDomainModeEnabled && strictDomain=true

    if [[ -n "${AUTO_ENTRY_HOST:-}" ]]; then
        realityEntryHost=${AUTO_ENTRY_HOST}
    elif [[ -n "${AUTO_DOMAIN:-}" ]]; then
        realityEntryHost=${AUTO_DOMAIN}
    elif [[ -n "${domain:-}" ]]; then
        realityEntryHost=${domain}
    else
        implicitEntry=true
        realityEntryHost=
        entryHostFile=$(realityEntryHostFile)
        if [[ "${PADM_INSTALL_RESET_HISTORY:-}" != "true" && -f "${entryHostFile}" ]]; then
            storedEntry=$(head -n 1 "${entryHostFile}")
        fi
        if [[ -n "${storedEntry}" ]]; then
            realityEntryHost=${storedEntry}
        elif [[ -n "${currentHost:-}" ]]; then
            realityEntryHost=${currentHost}
        elif [[ "${strictDomain}" != "true" ]]; then
            realityEntryHost=$(getPublicIP)
        fi
    fi

    if [[ "${strictDomain}" == "true" ]]; then
        while ! padmIsValidHostName "${realityEntryHost}" || [[ "${realityEntryHost}" =~ ^[0-9]+(\.[0-9]+){3}$ ]]; do
            if [[ -n "${realityEntryHost}" ]]; then
                errorCard "Reality 入口域名不合法" "${realityEntryHost}"
            elif [[ -n "${AUTO_INSTALL:-}" ]]; then
                errorCard "严格域名 Reality 缺少入口域名，请传 --entry-host 或 --domain"
            fi
            [[ "${implicitEntry}" == "true" && -z "${AUTO_INSTALL:-}" ]] || return 1
            statusCard "Reality 入口域名" "请输入客户端实际连接的域名，回车取消"
            menuReadChoice entry_host "入口域名:" realityEntryHost || return 1
        done
    elif ! padmIsValidConnectAddress "${realityEntryHost}"; then
        errorCard "Reality 客户端入口不合法" "${realityEntryHost}"
        return 1
    fi
}

realityEntryHostFile() {
    printf '%s\n' "${PADM_REALITY_ENTRY_HOST_FILE:-/etc/padm/reality_entry_host}"
}

printRealityTargetProfile() {
    statusCard "Reality 客户端入口" "${realityEntryHost:-未知}" "Reality 伪装目标: ${realityTargetHost}:${realityTargetPort:-443}" "Reality SNI: ${realitySNI:-${realityTargetHost}}"
}

collectRealityProfile() {
    local targetInput=
    local selectRealityTargetMode=
    local selectionPolicy=manual
    local selectedTarget candidateStatus

    [[ -n "${realityEntryHost:-}" ]] || collectEntryProfile || return 1

    if [[ -n "${AUTO_REALITY_TARGET:-}" ]]; then
        parseRealityTargetInput "${AUTO_REALITY_TARGET}" || return 1
    elif [[ -n "${realityTargetHost:-}" ]]; then
        AUTO_REALITY_SERVER_NAME=${AUTO_REALITY_SERVER_NAME:-${realitySNI:-}} \
            parseRealityTargetInput "${realityTargetHost}:${realityTargetPort:-443}" || return 1
    elif [[ -n "${AUTO_INSTALL:-}" ]]; then
        selectionPolicy=auto
        selectAutoRecommendedRealityTarget || return 1
    else
        echoContent title "\n┌─ Reality 伪装目标 ─────────────────────────────────"
        menuLine "入口（entry）：客户端从订阅读取的连接地址"
        menuLine "目标（target）：服务端 REALITY 握手使用的外部 HTTPS 站点"
        menuLine "SNI：REALITY 握手域名，通常沿用目标站域名"
        menuLine "候选列表仅展示通过实测且无 CDN 风险的 A 级目标"
        menuLine "PQC/ML-DSA-65 场景需要目标站支持 X25519MLKEM768 且证书链足够长"
        menuClose
        while true; do
            echoContent title "┌─ REALITY 目标站选择 ───────────────────────────────"
            menuItem 1 "检测候选后选择" "检测全部候选并列出 A 级目标"
            menuItem 2 "手动输入" "输入 host 或 host:port，端口默认 443"
            menuReturnItem 0 "返回"
            menuClose
            menuReadChoice reality_target_mode "请选择编号（回车选 1）：" selectRealityTargetMode true || return 1
            case "${selectRealityTargetMode:-1}" in
            1)
                candidateStatus=0
                selectRealityTargetCandidateInteractive detect-first || candidateStatus=$?
                [[ "${candidateStatus}" != 2 ]] || continue
                [[ "${candidateStatus}" == 0 ]] || return 1
                ;;
            2)
                menuReadChoice reality_target "请输入REALITY伪装目标 host[:port]，默认端口443[回车取消]:" targetInput || return 1
                parseRealityTargetInput "${targetInput}" || return 1
                ;;
            0) return 1 ;;
            *)
                errorCard "选择错误"
                continue
                ;;
            esac
            break
        done
    fi

    if ! validateRealityTarget "${realityTargetHost}" "${realityTargetPort:-443}"; then
        realityTargetStatusBlock red "REALITY 目标站" "伪装目标不合法: ${realityTargetHost}:${realityTargetPort:-443}"
        return 1
    fi
    if ! padmIsValidHostName "${realitySNI:-${realityTargetHost}}"; then
        realityTargetStatusBlock red "Reality SNI" "SNI 不合法: ${realitySNI:-${realityTargetHost}}"
        return 1
    fi
    if [[ "${realityTargetHost}" =~ ^[0-9.]+$ && -z "${AUTO_REALITY_SERVER_NAME:-}" ]]; then
        statusCard "Reality SNI 提醒" "目标站是 IP" "建议在高级场景手动指定 --reality-server-name" "或确认客户端 SNI 行为"
    fi
    selectedTarget=$(formatRealityTarget "${realityTargetHost}" "${realityTargetPort:-443}")
    validateRealityTargetSelection "${selectionPolicy}" "${selectedTarget}" "${realitySNI:-${realityTargetHost}}" || return 1
    printRealityTargetProfile
}

persistRealityEntryProfile() {
    local entryHostFile tmpFile
    [[ -n "${realityEntryHost:-}" ]] || return 0
    entryHostFile=$(realityEntryHostFile)
    padmCreateTempFileForTarget tmpFile "${entryHostFile}" reality-entry || return 1
    printf '%s\n' "${realityEntryHost}" >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    commitGeneratedFile "${tmpFile}" "${entryHostFile}" 600 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

realityInstallProfileKey() {
    printf '%q\n' "${realityTargetHost:-}" "${realityTargetPort:-443}" "${realitySNI:-}" "${realityEntryHost:-}" \
        "${AUTO_REALITY_TARGET:-}" "${AUTO_REALITY_SERVER_NAME:-}" "${AUTO_ENTRY_HOST:-}" \
        "${AUTO_DOMAIN:-}" "${AUTO_REALITY_DOMAIN:-}" "${domain:-}" "${realityOnlyWithDomain:-}" \
        "${selectCoreType:-}" "${coreInstallType:-}" "${selectCustomInstallType:-}"
}

# 初始化REALITY配置
initRealityProfile() {
    local profileKey
    if [[ -n "${PADM_INSTALL_REALITY_PROFILE_CACHE+x}" ]]; then
        profileKey=$(realityInstallProfileKey) || return 1
        # 仅本次完整安装复用成功检测，参数变化或失败后必须重新验证。
        [[ -z "${PADM_INSTALL_REALITY_PROFILE_CACHE}" || "${PADM_INSTALL_REALITY_PROFILE_CACHE}" != "${profileKey}" ]] || return 0
        PADM_INSTALL_REALITY_PROFILE_CACHE=
    fi
    collectRealityProfile || return 1
    if realityStrictDomainModeEnabled; then
        checkDNSIP "${realityEntryHost}" || return 1
    fi
    if [[ -n "${PADM_INSTALL_REALITY_PROFILE_CACHE+x}" ]]; then
        PADM_INSTALL_REALITY_PROFILE_CACHE=$(realityInstallProfileKey) || return 1
    fi
    return 0
}


# 已启用 443 共存时，安装只能继续使用记录的内部端口。
resolveRealityInstallCoexistPort() {
    local -n resultRef=$1
    local protocol=$2
    local label=$3
    local internalPort publicPort

    if declare -F realityStreamValidateState >/dev/null 2>&1; then
        realityStreamValidateState || return 2
    fi
    declare -F realityStreamSplitEnabled >/dev/null 2>&1 && realityStreamSplitEnabled || return 1
    internalPort=$(realityStreamInternalPortForProtocol "${protocol}")
    [[ -n "${internalPort}" ]] || return 1
    publicPort=$(realityStreamPublicPortForProtocol "${protocol}")
    publicPort=${publicPort:-443}
    if [[ -n "${AUTO_PORT:-}" && "${AUTO_PORT}" != "${publicPort}" ]]; then
        errorCard "${label} 已启用 443 共存；端口只能省略或传 ${publicPort}，更换端口请先关闭共存"
        return 2
    fi
    resultRef=${internalPort}
}

# 本次 Xray 的公网 TCP 监听也不能与固定回落后端重叠。
xrayInstallPortAvailable() {
    declare -p xrayInstallListeners >/dev/null 2>&1 || return 0
    local port=$((10#$1))
    [[ -n "${xrayInstallListeners[${port}]:-}" ]] || return 0
    errorCard "${port}/tcp 已用于本次安装的 ${xrayInstallListeners[${port}]}，请选择不同端口"
    return 1
}

# 与模板顺序一致，只采集输入，不停止服务或开放防火墙。
prepareXrayInstallInputs() {
    local mode=custom entry protocolId portVar xhttpTlsFront
    local -A xrayInstallListeners=()
    [[ -n "${selectCustomInstallType:-}" ]] || mode=all
    for entry in 1:45987 21:31297 22:31299 23:31306 24:31301 25:31304 29:31296; do
        protocolSelectionIncludes "${selectCustomInstallType:-}" "${entry%%:*}" "${mode}" || continue
        xrayInstallListeners[${entry#*:}]="协议 ${entry%%:*} 固定后端"
    done
    if protocolSelectionHasAny "${selectCustomInstallType:-}" 32; then
        xrayInstallListeners[31308]="XHTTP TLS 回环后端"
    fi
    if [[ "${mode}" == all ]] || protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
        if ! protocolSelectionHasAny "${selectCustomInstallType:-}" 32; then
            xrayInstallListeners[31300]="Nginx 回落后端"
            xrayInstallListeners[31302]="Nginx HTTP/2 后端"
        fi
        readInstallTLSPort || return 1
        if protocolSelectionHasAny "${selectCustomInstallType:-}" 32; then
            xhttpTlsFront=$(nginxConfigFilePath alone.conf) || return 1
            # 这两个站点会在同一次核心切换中替换或清除，订阅等其他监听仍须避让。
            if subscriptionNginxPortConfiguredElsewhere "${port}" "${xhttpTlsFront}" \
                "${xhttpTlsFront%/*}/sing_box_VMess_HTTPUpgrade.conf"; then
                errorCard "XHTTP TLS 端口 ${port} 已被其他 Nginx 配置使用"
                return 1
            fi
        fi
        AUTO_PORT=${port}
        xrayInstallListeners[$((10#${port}))]="TLS 入口"
    fi
    for entry in 2:xHTTPort 1:realityPort 26:realityGrpcPort; do
        protocolId=${entry%%:*}
        portVar=${entry#*:}
        protocolSelectionIncludes "${selectCustomInstallType:-}" "${protocolId}" "${mode}" || continue
        case "${protocolId}" in
        2) initXrayXHTTPort true || return 1 ;;
        1) initXrayRealityPort true || return 1 ;;
        26) initXrayRealityGrpcPort true || return 1 ;;
        esac
        xrayInstallListeners[${!portVar}]="协议 ${protocolId} 入口"
    done
}

initXrayRealityProtocolPort() {
    local -n portRef=$1
    local historyPort=${2:-}
    local protocolId=$3
    local promptKey=$4
    local label=$5
    local transport=${6:-tcp}
    local streamProtocol=${7:-}
    local inputsOnly=${8:-false}
    local coexistStatus=1 singleProtocol=false
    local AUTO_PORT="${AUTO_PORT:-}"

    protocolSelectionIsExactly "${selectCustomInstallType:-}" "${protocolId}" && singleProtocol=true
    [[ "${singleProtocol}" == true ]] || AUTO_PORT=
    if [[ -n "${streamProtocol}" ]]; then
        if resolveRealityInstallCoexistPort portRef "${streamProtocol}" "${label}"; then
            coexistStatus=0
        else
            coexistStatus=$?
            [[ "${coexistStatus}" == "2" ]] && return 1
        fi
    fi

    if [[ -n "${historyPort}" && -z "${AUTO_INSTALL:-}" &&
        ( "${singleProtocol}" != true || -z "${AUTO_PORT:-}" ) ]] &&
        ! validPortNumber "${historyPort}"; then
        errorCard "${label} 上次端口不合法，请重新输入"
        [[ "${portRef}" != "${historyPort}" ]] || portRef=
        historyPort=
    fi
    if [[ "${coexistStatus}" != "0" && "${singleProtocol}" == "true" && -n "${AUTO_PORT:-}" ]]; then
        portRef=${AUTO_PORT}
    elif [[ "${coexistStatus}" != "0" && -z "${portRef}" && -n "${historyPort}" ]]; then
        if [[ -n "${lastInstallationConfig:-}" || ( "${singleProtocol}" == "true" && -n "${AUTO_INSTALL:-}" ) ]]; then
            portRef=${historyPort}
        fi
    fi
    if validPortNumber "${portRef}" && ! xrayInstallPortAvailable "${portRef}"; then
        [[ -z "${AUTO_INSTALL:-}" && "${coexistStatus}" != 0 &&
            ( "${singleProtocol}" != true || -z "${AUTO_PORT:-}" ) ]] || return 1
        portRef=
        historyPort=
    fi

    if [[ -z "${portRef}" ]]; then
        local defaultPort=${historyPort} prompt
        if [[ -n "${defaultPort}" ]]; then
            prompt="${label} 连接端口[回车保留 ${defaultPort}]:"
        elif [[ "${singleProtocol}" == "true" ]]; then
            defaultPort=443
            prompt="${label} 连接端口[回车默认 443]:"
        else
            prompt="${label} 连接端口[回车随机 10000-30000]:"
        fi
        [[ "${singleProtocol}" == "true" ]] || promptKey="${promptKey}_subport"
        while true; do
            menuReadChoice "${promptKey}" "${prompt}" portRef true || return 1
            portRef=${portRef:-${defaultPort:-$((RANDOM % 20001 + 10000))}}
            if validPortNumber "${portRef}"; then
                xrayInstallPortAvailable "${portRef}" && break
            else
                errorCard "${label} 端口输入错误"
            fi
            portRef=
            [[ -z "${AUTO_INSTALL:-}" ]] || return 1
        done
    fi

    if ! validPortNumber "${portRef}"; then
        errorCard "${label} 端口输入错误"
        return 1
    fi
    portRef=$((10#${portRef}))
    [[ "${inputsOnly}" != true ]] || return 0
    # 只有本次安装已备份的 XHTTP TLS 前端可以提前释放其端口。
    if [[ "${PADM_CORE_TEMPLATE_TRANSACTION_ACTIVE:-false}" == true &&
        "${PADM_CORE_INSTALL_XHTTP_FRONT_PORT:-}" == "${portRef}" ]] && nginxRunning; then
        coreInstallServiceAction "旧 XHTTP TLS 前端停止失败，无法复用 ${portRef} 端口" handleNginx stop || return 1
    fi
    checkPort "${portRef}" || return 1
    if [[ "${transport}" == "tcp+udp" ]]; then
        allowPortTcpAndUdp "${portRef}" || return 1
    else
        allowPort "${portRef}" || return 1
    fi
    if [[ "${coexistStatus}" == "0" ]]; then
        statusCard "${label} 共存内部端口" "${portRef}"
    else
        statusCard "${label} 客户端连接端口" "${portRef}"
    fi
}

initXrayRealityPort() {
    initXrayRealityProtocolPort realityPort "${xrayVLESSRealityPort:-}" 1 reality_port "Reality" tcp vision "${1:-false}"
}

initXrayRealityGrpcPort() {
    initXrayRealityProtocolPort realityGrpcPort "${xrayVLESSRealityGRPCPort:-}" 26 reality_port "Reality gRPC" tcp "" "${1:-false}"
}

initXrayXHTTPort() {
    initXrayRealityProtocolPort xHTTPort "${xrayVLESSRealityXHTTPort:-}" 2 xhttp_port "Reality XHTTP" tcp+udp xhttp "${1:-false}"
}
