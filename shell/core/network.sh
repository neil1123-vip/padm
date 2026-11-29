#!/usr/bin/env bash

ufwRulePresent() {
    local rule="$1/${2:-tcp}"
    ufw status | awk -v rule="${rule}" '$1 == rule { found = 1 } END { exit !found }'
}

ufwActive() {
    LC_ALL=C ufw status 2>/dev/null | grep -q '^Status: active'
}

ufwConfiguredRulePresent() {
    local rule="$1/${2:-tcp}"
    ufw show added | awk -v rule="${rule}" '$1 == "ufw" && $2 == "allow" && $3 == rule { found = 1 } END { exit !found }'
}

firewalldRulePresent() {
    local rule="$1/${2:-tcp}"
    padmFirewalldPermanentCommand --list-ports | tr ' ' '\n' | grep -Fxq "${rule}"
}

padmFirewallStateFile() {
    local installRoot=${PADM_INSTALL_DIR:-/etc/padm}
    padmRequireSafeAbsolutePath "${PADM_FIREWALL_STATE_FILE:-${installRoot%/}/firewall.state}"
}

padmFirewallStateWithLock() {
    local operation=$1
    shift
    declare -F "${operation}" >/dev/null 2>&1 || return 1
    if [[ "${PADM_FIREWALL_STATE_LOCK_HELD:-}" == "true" ]]; then
        "${operation}" "$@"
        return $?
    fi

    local stateFile lockFile lockTimeout lockFd status
    stateFile=$(padmFirewallStateFile) || return 1
    lockFile=$(padmRequireSafeAbsolutePath "${stateFile}.lock") || return 1
    padmEnsureSafeDirectory "$(dirname -- "${stateFile}")" || return 1
    lockTimeout=${PADM_FIREWALL_STATE_LOCK_TIMEOUT:-30}
    [[ "${lockTimeout}" =~ ^[0-9]+$ ]] || lockTimeout=30

    if command -v flock >/dev/null 2>&1; then
        exec {lockFd}>"${lockFile}" || return 1
        chmod 600 "${lockFile}" 2>/dev/null || { exec {lockFd}>&-; return 1; }
        if ! flock -w "${lockTimeout}" "${lockFd}"; then
            exec {lockFd}>&-
            return 1
        fi
        local PADM_FIREWALL_STATE_LOCK_HELD=true
        if "${operation}" "$@"; then
            status=0
        else
            status=$?
        fi
        flock -u "${lockFd}" >/dev/null 2>&1 || true
        exec {lockFd}>&-
        return "${status}"
    fi

    local lockDir="${lockFile}.d"
    local deadline=$((SECONDS + lockTimeout))
    local ownerPid lockMtime now
    while ! mkdir -- "${lockDir}" 2>/dev/null; do
        ownerPid=$(cat "${lockDir}/pid" 2>/dev/null || true)
        if [[ "${ownerPid}" =~ ^[0-9]+$ ]] && ! kill -0 "${ownerPid}" 2>/dev/null; then
            rm -f -- "${lockDir}/pid" 2>/dev/null || true
            rmdir -- "${lockDir}" 2>/dev/null || true
            continue
        fi
        if [[ -z "${ownerPid}" ]]; then
            now=$(date +%s)
            lockMtime=$(stat --format=%Y -- "${lockDir}" 2>/dev/null || printf '%s\n' "${now}")
            if ((now - lockMtime > 5)); then
                rmdir -- "${lockDir}" 2>/dev/null || true
                continue
            fi
        fi
        ((SECONDS < deadline)) || return 1
        sleep 0.1
    done
    printf '%s\n' "${BASHPID:-$$}" >"${lockDir}/pid" || {
        rmdir -- "${lockDir}" 2>/dev/null || true
        return 1
    }

    local PADM_FIREWALL_STATE_LOCK_HELD=true
    if "${operation}" "$@"; then
        status=0
    else
        status=$?
    fi
    rm -f -- "${lockDir}/pid" 2>/dev/null || true
    rmdir -- "${lockDir}" 2>/dev/null || true
    return "${status}"
}

padmFirewallStateHas() {
    local key=$1
    local stateFile
    stateFile=$(padmFirewallStateFile) || return 1
    [[ -f "${stateFile}" ]] && grep -Fxq -- "${key}" "${stateFile}"
}

padmFirewallStateAddUnlocked() {
    local key=$1
    local stateFile tmpFile
    stateFile=$(padmFirewallStateFile) || return 1
    padmFirewallStateHas "${key}" && return 0
    padmCreateTempFileForTarget tmpFile "${stateFile}" firewall || return 1
    if [[ -f "${stateFile}" ]]; then
        cat "${stateFile}" >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    fi
    printf '%s\n' "${key}" >>"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    commitGeneratedFile "${tmpFile}" "${stateFile}" 600 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

padmFirewallStateAdd() {
    padmFirewallStateWithLock padmFirewallStateAddUnlocked "$@"
}

padmFirewallStateRemoveUnlocked() {
    local key=$1
    local stateFile tmpFile
    stateFile=$(padmFirewallStateFile) || return 1
    [[ -f "${stateFile}" ]] || return 0
    padmCreateTempFileForTarget tmpFile "${stateFile}" firewall || return 1
    awk -v key="${key}" '$0 != key' "${stateFile}" >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    if [[ -s "${tmpFile}" ]]; then
        commitGeneratedFile "${tmpFile}" "${stateFile}" 600 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    else
        padmRemoveCleanupPath "${tmpFile}"
        removeManagedFileIfPresent "${stateFile}"
    fi
}

padmFirewallStateRemove() {
    padmFirewallStateWithLock padmFirewallStateRemoveUnlocked "$@"
}

padmTrackPortAllowTransactionKey() {
    local key=$1
    [[ "${PADM_PORT_ALLOW_TRANSACTION_ACTIVE:-}" == "true" ]] || return 0
    grep -Fxq -- "${key}" <<<"${PADM_PORT_ALLOW_TRANSACTION_KEYS:-}" && return 0
    PADM_PORT_ALLOW_TRANSACTION_KEYS+="${key}"$'\n'
}

padmUntrackPortAllowTransactionKey() {
    local key=$1
    [[ "${PADM_PORT_ALLOW_TRANSACTION_ACTIVE:-}" == "true" ]] || return 0
    PADM_PORT_ALLOW_TRANSACTION_KEYS=$(awk -v key="${key}" '$0 != key' <<<"${PADM_PORT_ALLOW_TRANSACTION_KEYS:-}")
    [[ -z "${PADM_PORT_ALLOW_TRANSACTION_KEYS}" ]] || PADM_PORT_ALLOW_TRANSACTION_KEYS+=$'\n'
}

removeFirewallPortRule() {
    local backend=$1
    local requestedPort=$2
    local type=$3
    local firewallPort=${requestedPort}
    if [[ "${requestedPort}" == *:* ]]; then
        firewallPort="${requestedPort/:/-}"
    fi
    case "${backend}" in
    ufw)
        command -v ufw >/dev/null 2>&1 || return 1
        ufw show added >/dev/null 2>&1 || return 1
        if ufwConfiguredRulePresent "${requestedPort}" "${type}"; then
            sudo ufw delete allow "${requestedPort}/${type}" || return 1
        fi
        ;;
    firewalld)
        command -v firewall-cmd >/dev/null 2>&1 || command -v firewall-offline-cmd >/dev/null 2>&1 || return 1
        padmFirewalldPermanentCommand --list-ports >/dev/null 2>&1 || return 1
        if firewalldRulePresent "${firewallPort}" "${type}"; then
            padmFirewalldPermanentCommand --remove-port="${firewallPort}/${type}" || return 1
        fi
        padmReloadFirewalldIfActive || return 1
        ;;
    iptables)
        command -v iptables >/dev/null 2>&1 || return 1
        iptables -L >/dev/null 2>&1 || return 1
        if iptables -L | grep -Fq "allow ${requestedPort}/${type}(neil1123-vip)"; then
            iptables -D INPUT -p "${type}" --dport "${requestedPort}" -m comment --comment "allow ${requestedPort}/${type}(neil1123-vip)" -j ACCEPT || return 1
        fi
        netfilter-persistent save || return 1
        ;;
    *) return 1 ;;
    esac
}

denyPort() {
    local requestedPort=$1
    local type=${2:-tcp}
    local backend key
    local status=0
    [[ "${type}" == "tcp" || "${type}" == "udp" ]] || return 1
    if [[ "${requestedPort}" == *:* ]]; then
        local portStart=${requestedPort%%:*}
        local portEnd=${requestedPort#*:}
        validPortNumber "${portStart}" && validPortNumber "${portEnd}" && ((10#${portStart} <= 10#${portEnd})) || return 1
    else
        validPortNumber "${requestedPort}" || return 1
    fi
    if command -v lsof >/dev/null 2>&1; then
        if [[ "${type}" == "tcp" ]] &&
            lsof -nP -iTCP:"${requestedPort}" -sTCP:LISTEN >/dev/null 2>&1; then
            return 0
        fi
        if [[ "${type}" == "udp" && "${requestedPort}" != *:* ]] &&
            lsof -nP -iUDP:"${requestedPort}" >/dev/null 2>&1; then
            return 0
        fi
    fi
    for backend in ufw firewalld iptables; do
        key="port:${backend}:${type}:${requestedPort}"
        if padmFirewallStateHas "${key}"; then
            if removeFirewallPortRule "${backend}" "${requestedPort}" "${type}"; then
                padmFirewallStateRemove "${key}" || status=1
            else
                status=1
            fi
        fi
    done
    return "${status}"
}

padmRollbackFirewallStateKeys() {
    local key rest backend type requestedPort
    local portStart portEnd
    local status=0

    for key in "$@"; do
        [[ -n "${key}" ]] || continue
        if [[ "${key}" != port:* ]]; then
            status=1
            continue
        fi
        rest=${key#port:}
        backend=${rest%%:*}
        rest=${rest#*:}
        type=${rest%%:*}
        requestedPort=${rest#*:}
        if [[ "${backend}" != "ufw" && "${backend}" != "firewalld" && "${backend}" != "iptables" ]] ||
            [[ "${type}" != "tcp" && "${type}" != "udp" ]]; then
            status=1
            continue
        fi
        if [[ "${requestedPort}" == *:* ]]; then
            portStart=${requestedPort%%:*}
            portEnd=${requestedPort#*:}
            if ! validPortNumber "${portStart}" || ! validPortNumber "${portEnd}" || ((10#${portStart} > 10#${portEnd})); then
                status=1
                continue
            fi
        elif ! validPortNumber "${requestedPort}"; then
            status=1
            continue
        fi
        if removeFirewallPortRule "${backend}" "${requestedPort}" "${type}"; then
            padmFirewallStateRemove "${key}" || status=1
        else
            status=1
        fi
    done
    return "${status}"
}

padmRollbackPortAllowTransaction() {
    local -a keys=()
    if [[ -n "${PADM_PORT_ALLOW_TRANSACTION_KEYS:-}" ]]; then
        mapfile -t keys <<<"${PADM_PORT_ALLOW_TRANSACTION_KEYS}"
    fi
    if padmRollbackFirewallStateKeys "${keys[@]}"; then
        PADM_PORT_ALLOW_TRANSACTION_KEYS=
        return 0
    fi
    return 1
}

padmRunPortAllowTransaction() {
    local operation=$1
    shift
    declare -F "${operation}" >/dev/null 2>&1 || return 1
    if [[ "${PADM_PORT_ALLOW_TRANSACTION_ACTIVE:-}" == "true" ]]; then
        "${operation}" "$@"
        return $?
    fi

    local PADM_PORT_ALLOW_TRANSACTION_ACTIVE=true
    local PADM_PORT_ALLOW_TRANSACTION_KEYS=
    local PADM_PORT_ALLOW_ROLLBACK_PENDING=true
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback padmRollbackPortAllowOnExit
    local rc=0
    "${operation}" "$@" || rc=$?
    if [[ "${rc}" != "0" ]]; then
        padmRunRollback padmRollbackPortAllowOnExit
    fi
    PADM_PORT_ALLOW_ROLLBACK_PENDING=false
    unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
    return "${rc}"
}

padmRollbackPortAllowOnExit() {
    [[ "${PADM_PORT_ALLOW_ROLLBACK_PENDING:-false}" == true ]] || return 0
    PADM_PORT_ALLOW_ROLLBACK_PENDING=false
    if ! padmRollbackPortAllowTransaction; then
        errorCard "操作失败，且本次新增端口的防火墙规则回滚失败，请检查防火墙状态"
    fi
    return 0
}

padmFirewalldForwardStateKey() {
    local ownedPorts=${4:-}
    if (($# >= 4)); then
        printf 'forward:firewalld:udp:%s:%s:%s:owned=%s' "$1" "$2" "$3" "${ownedPorts:--}"
    else
        printf 'forward:firewalld:udp:%s:%s:%s' "$1" "$2" "$3"
    fi
}

padmFirewalldForwardStateKeyForTarget() {
    local targetPort=$1
    local stateFile
    validPortNumber "${targetPort}" || return 1
    stateFile=$(padmFirewallStateFile) || return 1
    [[ -f "${stateFile}" ]] || return 1
    awk -F: -v targetPort="${targetPort}" '
        (NF == 6 || (NF == 7 && $7 ~ /^owned=/)) && $1 == "forward" && $2 == "firewalld" && $3 == "udp" && $6 == targetPort {
            print
            found = 1
            exit
        }
        END { exit !found }
    ' "${stateFile}"
}

padmFirewalldPermanentCommand() {
    if command -v firewall-cmd >/dev/null 2>&1 &&
        { ! command -v systemctl >/dev/null 2>&1 || systemctl is-active --quiet firewalld; }; then
        firewall-cmd --zone=public --permanent "$@"
    elif command -v firewall-offline-cmd >/dev/null 2>&1; then
        firewall-offline-cmd --zone=public "$@"
    else
        return 1
    fi
}

padmReloadFirewalldIfActive() {
    if command -v systemctl >/dev/null 2>&1 && ! systemctl is-active --quiet firewalld; then
        return 0
    fi
    command -v firewall-cmd >/dev/null 2>&1 || return 1
    firewall-cmd --reload
}

padmIptablesForwardStateKey() {
    printf 'forward:iptables:%s:%s:%s:%s' "$1" "$2" "$3" "$4"
}

padmIptablesForwardStateKeyForTarget() {
    local type=$1
    local targetPort=$2
    local stateFile
    [[ "${type}" == "hysteria2" || "${type}" == "tuic" ]] || return 1
    validPortNumber "${targetPort}" || return 1
    stateFile=$(padmFirewallStateFile) || return 1
    [[ -f "${stateFile}" ]] || return 1
    awk -F: -v type="${type}" -v targetPort="${targetPort}" '
        NF == 6 && $1 == "forward" && $2 == "iptables" && $3 == type && $6 == targetPort {
            print
            found = 1
            exit
        }
        END { exit !found }
    ' "${stateFile}"
}

removeFirewalldForwardPortRange() {
    local start=$1
    local end=$2
    local targetPort=$3
    local ownership=${4:-}
    local permanentRules
    local port rule listedRule
    local -a ports=()
    local -a listedRules=()
    local -A existingRules=()
    local status=0
    validPortNumber "${start}" && validPortNumber "${end}" && validPortNumber "${targetPort}" && ((10#${start} <= 10#${end})) || return 1
    if [[ -z "${ownership}" ]]; then
        for ((port = 10#${start}; port <= 10#${end}; port++)); do
            ports+=("${port}")
        done
    elif [[ "${ownership}" == "owned=-" ]]; then
        return 0
    elif [[ "${ownership}" == owned=* ]]; then
        IFS=, read -r -a ports <<<"${ownership#owned=}"
        for port in "${ports[@]}"; do
            validPortNumber "${port}" && ((10#${port} >= 10#${start} && 10#${port} <= 10#${end})) || return 1
        done
    else
        return 1
    fi
    permanentRules=$(padmFirewalldPermanentCommand --list-forward-ports) || return 1
    read -r -a listedRules <<<"${permanentRules//$'\n'/ }"
    for listedRule in "${listedRules[@]}"; do
        existingRules["${listedRule}"]=1
    done
    for port in "${ports[@]}"; do
        rule="port=${port}:proto=udp:toport=${targetPort}"
        if [[ -n "${existingRules[${rule}]:-}" ]]; then
            padmFirewalldPermanentCommand --remove-forward-port="${rule}" || status=1
        fi
    done
    padmReloadFirewalldIfActive || status=1
    return "${status}"
}

removeFirewalldMasqueradeRule() {
    local queryStatus
    if padmFirewalldPermanentCommand --query-masquerade >/dev/null 2>&1; then
        padmFirewalldPermanentCommand --remove-masquerade || return 1
    else
        queryStatus=$?
        [[ "${queryStatus}" == "1" ]] || return 1
    fi
    padmReloadFirewalldIfActive
}

removeIptablesPortHoppingRules() {
    local type=$1
    local start=${2:-} end=${3:-} targetPort=${4:-}
    local marker="neil1123-vip_${type}_portHopping"
    local line savedRules ruleNumbers
    local status=0
    local -a ruleLines=()
    [[ "${type}" == "hysteria2" || "${type}" == "tuic" ]] || return 1
    if (($# != 1)); then
        (($# == 4)) && validPortNumber "${start}" && validPortNumber "${end}" &&
            validPortNumber "${targetPort}" && ((10#${start} <= 10#${end})) || return 1
    fi
    command -v iptables >/dev/null 2>&1 && command -v iptables-save >/dev/null 2>&1 || return 1
    local matchRules='
        $1 == "-A" && $2 == "PREROUTING" {
            line++
            comment = ports = protocol = target = destination = ""
            for (i = 1; i <= NF; i++) {
                if ($i == "--comment") comment = $(i + 1)
                else if ($i == "--dport") ports = $(i + 1)
                else if ($i == "-p") protocol = $(i + 1)
                else if ($i == "-j") target = $(i + 1)
                else if ($i == "--to-destination") destination = $(i + 1)
            }
            if (comment ~ /^".*"$/) comment = substr(comment, 2, length(comment) - 2)
            if (comment != marker || protocol != "udp" || target != "DNAT" || destination !~ /^:[0-9]+$/) next
            if (ports !~ /^[0-9]+(:[0-9]+)?$/) next
            count = split(ports, range, ":")
            ruleStart = range[1] + 0
            ruleEnd = range[count] + 0
            ruleTarget = substr(destination, 2) + 0
            if (ruleStart < 1 || ruleEnd > 65535 || ruleStart > ruleEnd || ruleTarget < 1 || ruleTarget > 65535) next
            if (targetPort != "" && (ruleStart != start || ruleEnd != end || ruleTarget != targetPort)) next
            print line
        }
    '
    savedRules=$(iptables-save -t nat) || return 1
    ruleNumbers=$(awk -v marker="${marker}" -v start="${start}" -v end="${end}" -v targetPort="${targetPort}" "${matchRules}" <<<"${savedRules}") || return 1
    mapfile -t ruleLines <<<"${ruleNumbers}"
    for ((line = ${#ruleLines[@]} - 1; line >= 0; line--)); do
        [[ -n "${ruleLines[line]}" ]] || continue
        iptables -t nat -D PREROUTING "${ruleLines[line]}" || status=1
    done
    if command -v netfilter-persistent >/dev/null 2>&1; then
        netfilter-persistent save >/dev/null 2>&1 || status=1
    fi
    if ! savedRules=$(iptables-save -t nat); then
        status=1
    elif ! ruleNumbers=$(awk -v marker="${marker}" -v start="${start}" -v end="${end}" -v targetPort="${targetPort}" "${matchRules}" <<<"${savedRules}") || [[ -n "${ruleNumbers}" ]]; then
        status=1
    fi
    return "${status}"
}

cleanupPadmFirewallRules() {
    local stateFile key rest type requestedPort
    local kind backend ruleType start end targetPort ownership extra
    local hopType savedRules
    local remainingForwardPorts=
    local status=0
    local -a keys=()
    stateFile=$(padmFirewallStateFile) || return 1
    if command -v iptables-save >/dev/null 2>&1; then
        if ! savedRules=$(iptables-save -t nat); then
            status=1
        else
            for hopType in hysteria2 tuic; do
                if grep -Fq "neil1123-vip_${hopType}_portHopping" <<<"${savedRules}"; then
                    removeIptablesPortHoppingRules "${hopType}" || status=1
                fi
            done
        fi
    fi
    [[ -f "${stateFile}" ]] || return "${status}"
    mapfile -t keys <"${stateFile}" || return 1
    for key in "${keys[@]}"; do
        if [[ "${key}" == port:* ]]; then
            rest=${key#port:}
            rest=${rest#*:}
            type=${rest%%:*}
            requestedPort=${rest#*:}
            denyPort "${requestedPort}" "${type}" || status=1
        elif [[ "${key}" == forward:* ]]; then
            IFS=: read -r kind backend ruleType start end targetPort ownership extra <<<"${key}"
            case "${backend}" in
            firewalld)
                if [[ "${kind}" != "forward" || "${ruleType}" != "udp" || -n "${extra}" ]]; then
                    status=1
                elif removeFirewalldForwardPortRange "${start}" "${end}" "${targetPort}" "${ownership}"; then
                    padmFirewallStateRemove "${key}" || status=1
                else
                    status=1
                fi
                ;;
            iptables)
                if [[ "${kind}" != "forward" || ( "${ruleType}" != "hysteria2" && "${ruleType}" != "tuic" ) || -n "${ownership}" || -n "${extra}" ]]; then
                    status=1
                elif removeIptablesPortHoppingRules "${ruleType}"; then
                    padmFirewallStateRemove "${key}" || status=1
                else
                    status=1
                fi
                ;;
            *) status=1 ;;
            esac
        fi
    done
    if [[ "${status}" == "0" ]] && padmFirewallStateHas masquerade:firewalld; then
        if ! remainingForwardPorts=$(padmFirewalldPermanentCommand --list-forward-ports); then
            status=1
        elif [[ -z "${remainingForwardPorts//[[:space:]]/}" ]]; then
            removeFirewalldMasqueradeRule || status=1
        fi
        [[ "${status}" != "0" ]] || padmFirewallStateRemove masquerade:firewalld || status=1
    fi
    [[ "${status}" != "0" || ! -f "${stateFile}" ]] || status=1
    return "${status}"
}

# 开放防火墙端口
allowPort() {
    local requestedPort=$1
    local type=${2:-tcp}
    local firewallPort=${requestedPort}
    local portStart portEnd
    local backend= key
    local added=false
    PADM_LAST_ALLOW_PORT_ADDED=false
    [[ "${type}" == "tcp" || "${type}" == "udp" ]] || return 1
    if [[ "${requestedPort}" == *:* ]]; then
        portStart=${requestedPort%%:*}
        portEnd=${requestedPort#*:}
        validPortNumber "${portStart}" && validPortNumber "${portEnd}" && ((10#${portStart} <= 10#${portEnd})) || return 1
        firewallPort="${portStart}-${portEnd}"
    else
        validPortNumber "${requestedPort}" || return 1
    fi
    # 如果防火墙启动状态则添加相应的开放端口
    if command -v dpkg >/dev/null 2>&1 && dpkg -l | grep -Eq "^[[:space:]]*ii[[:space:]]+ufw[[:space:]]" && ufwActive; then
        if ! ufwRulePresent "${requestedPort}" "${type}"; then
            if ! sudo ufw allow "${requestedPort}/${type}" || ! checkUFWAllowPort "${requestedPort}" "${type}"; then
                sudo ufw delete allow "${requestedPort}/${type}" >/dev/null 2>&1 || true
                errorCard "${requestedPort}端口开放失败，已尝试回滚本次 ufw 规则"
                return 1
            fi
            backend=ufw
            added=true
        fi
    elif systemctl is-active --quiet firewalld 2>/dev/null; then
        if ! firewalldRulePresent "${firewallPort}" "${type}"; then
            if ! firewall-cmd --zone=public --permanent --add-port="${firewallPort}/${type}" || ! firewall-cmd --reload || ! checkFirewalldAllowPort "${firewallPort}" "${type}"; then
                firewall-cmd --zone=public --permanent --remove-port="${firewallPort}/${type}" >/dev/null 2>&1 || true
                firewall-cmd --reload >/dev/null 2>&1 || true
                errorCard "${requestedPort}端口开放失败，已尝试回滚本次 firewalld 规则"
                return 1
            fi
            backend=firewalld
            added=true
        fi
    elif rc-update show 2>/dev/null | grep -q ufw && ufwActive; then
        if ! ufwRulePresent "${requestedPort}" "${type}"; then
            if ! sudo ufw allow "${requestedPort}/${type}" || ! checkUFWAllowPort "${requestedPort}" "${type}"; then
                sudo ufw delete allow "${requestedPort}/${type}" >/dev/null 2>&1 || true
                errorCard "${requestedPort}端口开放失败，已尝试回滚本次 ufw 规则"
                return 1
            fi
            backend=ufw
            added=true
        fi
    elif dpkg-query -W -f='${db:Status-Abbrev}' netfilter-persistent 2>/dev/null | grep -q '^ii' && systemctl is-active --quiet netfilter-persistent; then
        if ! iptables -L | grep -Fq "allow ${requestedPort}/${type}(neil1123-vip)"; then
            if ! iptables -I INPUT -p "${type}" --dport "${requestedPort}" -m comment --comment "allow ${requestedPort}/${type}(neil1123-vip)" -j ACCEPT || ! netfilter-persistent save; then
                iptables -D INPUT -p "${type}" --dport "${requestedPort}" -m comment --comment "allow ${requestedPort}/${type}(neil1123-vip)" -j ACCEPT >/dev/null 2>&1 || true
                netfilter-persistent save >/dev/null 2>&1 || true
                errorCard "${requestedPort}端口开放失败，已尝试回滚本次 iptables 规则"
                return 1
            fi
            backend=iptables
            added=true
        fi
    fi
    if [[ "${added}" == "true" ]]; then
        key="port:${backend}:${type}:${requestedPort}"
        if ! padmFirewallStateAdd "${key}"; then
            removeFirewallPortRule "${backend}" "${requestedPort}" "${type}" >/dev/null 2>&1 || true
            errorCard "${requestedPort}端口状态记录失败，已尝试回滚本次防火墙规则"
            return 1
        fi
        padmTrackPortAllowTransactionKey "${key}"
        PADM_LAST_ALLOW_PORT_ADDED=true
    fi
}

allowPortTcpAndUdp() {
    padmRunPortAllowTransaction allowPortTcpAndUdpApply "$@"
}

allowPortTcpAndUdpApply() {
    allowPort "$1" && allowPort "$1" udp
}

validPortNumber() {
    local port=$1
    [[ "${port}" =~ ^[0-9]{1,5}$ ]] && ((10#${port} >= 1 && 10#${port} <= 65535))
}

# 获取公网 IP
fetchPublicIP() {
    local type=$1
    local currentIP
    [[ "${type}" == "4" || "${type}" == "6" ]] || return 1
    currentIP=$(curl -fsS --connect-timeout 5 --max-time 10 "-${type}" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null |
        awk -F= '$1 == "ip" {print $2; exit}') || return 1
    if [[ "${type}" == "4" ]]; then
        [[ "${currentIP}" =~ ^[0-9]+(\.[0-9]+){3}$ ]] && padmIsValidHostName "${currentIP}" || return 1
    else
        padmIsValidIPv6Address "${currentIP}" || return 1
    fi
    printf '%s\n' "${currentIP}"
}

hasIPv6Connectivity() {
    fetchPublicIP 6 >/dev/null 2>&1
}

getPublicIP() {
    local type=${1:-4}
    if [[ -n "${currentHost:-}" && -z "${1:-}" ]] && [[ "${singBoxVLESSRealityVisionSNI:-}" == "${currentHost}" || "${singBoxVLESSRealityGRPCSNI:-}" == "${currentHost}" || "${xrayVLESSRealitySNI:-}" == "${currentHost}" ]]; then
        echo "${currentHost}"
    else
        local currentIP=
        if [[ -z "${1:-}" ]] && declare -F realityTargetPublicIPv4 >/dev/null 2>&1; then
            currentIP=$(realityTargetPublicIPv4 2>/dev/null || true)
        else
            currentIP=$(fetchPublicIP "${type}" 2>/dev/null || true)
        fi
        if [[ -z "${currentIP}" && -z "${1:-}" ]]; then
            currentIP=$(fetchPublicIP 6 2>/dev/null || true)
        fi
        echo "${currentIP}"
    fi

}


# 输出 ufw 端口开放状态
checkUFWAllowPort() {
    if ufwRulePresent "$1" "${2:-tcp}"; then
        successCard "$1端口开放成功"
    else
        errorCard "$1端口开放失败"
        return 1
    fi
}


# 输出 firewalld 端口开放状态
checkFirewalldAllowPort() {
    if firewalldRulePresent "$1" "${2:-tcp}"; then
        successCard "$1端口开放成功"
    else
        errorCard "$1端口开放失败"
        return 1
    fi
}


checkHysteria2InstallDNS() {
    local hostname=$1 resolver recordType response queryFailed=false
    local -a resolvers=() resolverArgs=()
    if ! padmIsValidConnectAddress "${hostname}"; then
        errorCard "Hysteria2 节点地址不合法" "${hostname}"
        return 1
    fi
    if [[ "${hostname}" =~ ^[0-9]+(\.[0-9]+){3}$ || "${hostname}" == *:* ]]; then
        return 0
    fi
    if ! command -v dig >/dev/null 2>&1; then
        errorCard "无法检查 Hysteria2 节点域名" "缺少 dig，请安装 DNS 查询工具后重试"
        return 1
    fi
    if [[ -r /etc/resolv.conf ]] && grep -Eq '^[[:space:]]*nameserver[[:space:]]+127\.0\.0\.53([[:space:]]|$)' /etc/resolv.conf; then
        # systemd-resolved 的 stub 会为本机主机名和 hosts 条目合成地址。
        if [[ -r /run/systemd/resolve/resolv.conf ]]; then
            mapfile -t resolvers < <(awk '$1 == "nameserver" && $2 != "127.0.0.53" {print $2}' /run/systemd/resolve/resolv.conf)
        fi
        [[ ${#resolvers[@]} -gt 0 ]] || resolvers=(1.1.1.1 2606:4700:4700::1111)
    else
        resolvers=("")
    fi
    for resolver in "${resolvers[@]}"; do
        resolverArgs=()
        [[ -z "${resolver}" ]] || resolverArgs=("@${resolver}")
        for recordType in A AAAA; do
            if ! response=$(dig -r "${resolverArgs[@]}" +time=2 +tries=1 +noall +comments +answer "${hostname}." "${recordType}" 2>/dev/null); then
                queryFailed=true
                continue
            fi
            if awk -v type="${recordType}" '$1 !~ /^;/ && $3 == "IN" && $4 == type {found=1} END {exit !found}' <<<"${response}"; then
                return 0
            fi
            if [[ "${response}" != *'status: NOERROR,'* && "${response}" != *'status: NXDOMAIN,'* ]]; then
                queryFailed=true
            fi
        done
    done
    if [[ "${queryFailed}" == true ]]; then
        errorCard "Hysteria2 节点域名解析失败" "未能验证 ${hostname} 的 A/AAAA 记录" "请检查 DNS 服务器后重试"
    else
        errorCard "Hysteria2 节点域名解析失败" "${hostname} 未返回 A/AAAA 地址" "请检查 DNS 记录，解析生效后重试"
    fi
    return 1
}

# 通过 DNS 检查域名 IP
checkDNSIP() {
    local domain=$1
    local dnsIP= dnsAddress
    local dnsResolver=dig
    if ! command -v dig >/dev/null 2>&1; then
        if command -v getent >/dev/null 2>&1; then
            dnsResolver=getent
        else
            errorCard "缺少 DNS 解析工具，无法校验域名" "请安装 dig 或 getent 后重试"
            return 1
        fi
    fi
    ipType=4
    local dnsRetryCount=0
    while [[ ${dnsRetryCount} -lt 3 && -z "${dnsIP}" ]]; do
        if [[ "${dnsResolver}" == "dig" ]]; then
            dnsIP=$(dig @1.1.1.1 +time=2 +short "${domain}" | grep -E "^(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$")
            if [[ -z "${dnsIP}" ]]; then
                dnsIP=$(dig @8.8.8.8 +time=2 +short "${domain}" | grep -E "^(([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])\.){3}([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])$")
            fi
        else
            dnsIP=$(getent ahostsv4 "${domain}" 2>/dev/null | awk '/STREAM/ {print $1}')
        fi
        dnsRetryCount=$((dnsRetryCount + 1))
        if [[ -z "${dnsIP}" && ${dnsRetryCount} -lt 3 ]]; then
            statusCard "DNS 重试" "未获取到域名 IPv4 地址，等待后重试(${dnsRetryCount}/3)"
            sleep 2
        fi
    done
    if [[ "${dnsIP}" == *"timed out"* || -z "${dnsIP}" ]]; then
        echo
        statusCard "DNS 解析回退" "无法通过 DNS 获取域名 IPv4 地址" "尝试检查域名 IPv6 地址"
        if [[ "${dnsResolver}" == "dig" ]]; then
            dnsIP=$(dig @2606:4700:4700::1111 +time=2 aaaa +short "${domain}" | while IFS= read -r dnsAddress; do
                if padmIsValidIPv6Address "${dnsAddress}"; then
                    printf '%s\n' "${dnsAddress}"
                fi
            done)
        else
            dnsIP=$(getent ahostsv6 "${domain}" 2>/dev/null | awk '/STREAM/ {print $1}')
        fi
        ipType=6
        if [[ "${dnsIP}" == *"network unreachable"* || -z "${dnsIP}" ]]; then
            errorCard "无法通过DNS获取域名IPv6地址，退出安装"
            return 1
        fi
    fi
    local publicIP=

    publicIP=$(getPublicIP "${ipType}")
    if [[ -z "${publicIP}" ]]; then
        errorCard "无法获取当前 VPS 公网 IPv${ipType} 地址" "请确认 curl 已安装，并检查 https://www.cloudflare.com/cdn-cgi/trace 是否可访问"
        return 1
    fi
    local normalizedPublicIP=${publicIP}
    local addressMatched=false
    if [[ "${ipType}" == 6 ]]; then
        normalizedPublicIP=$(padmNormalizeIPv6Address "${publicIP}") || return 1
    fi
    while IFS= read -r dnsAddress; do
        if [[ "${ipType}" == 6 ]]; then
            dnsAddress=$(padmNormalizeIPv6Address "${dnsAddress}") || continue
        fi
        if [[ "${normalizedPublicIP}" == "${dnsAddress}" ]]; then
            addressMatched=true
            break
        fi
    done <<<"${dnsIP}"
    if [[ "${addressMatched}" != true ]]; then
        statusCard "域名 IP 不一致" "当前 VPS IP：${publicIP}" "DNS 解析 IP：${dnsIP}" "请检查域名解析是否生效且正确"
        return 1
    else
        successCard "域名IP校验通过"
    fi
    return 0
}

writeCheckPortOpenNginxConfig() {
    local port=$1
    local domain=$2
    local listenIPv6PortConfig=$3
    local targetPath
    local restoreMessage
    if ! targetPath=$(nginxConfigFilePath checkPortOpen.conf); then
        CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 配置路径异常"
        return 1
    fi
    local tmpPath
    local backupPath="${targetPath}.bak"
    local targetDir
    local nginxTestLog
    nginxTestLog="$(padmTmpFilePath padm-check-port-open-nginx-test.log)"
    CHECK_PORT_OPEN_NGINX_CONFIG_ERROR=
    if ! validPortNumber "${port}" || ! padmIsValidHostName "${domain}"; then
        CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 监听端口或域名不合法"
        return 1
    fi
    if ! padmCommitTargetIsFileLike "${targetPath}"; then
        coreSetManualCheckMessage CHECK_PORT_OPEN_NGINX_CONFIG_ERROR "端口检测 Nginx 配置目标异常" " ${targetPath}"
        return 1
    fi
    targetDir=$(dirname -- "${targetPath}")
    padmEnsureSafeDirectory "${targetDir}" || { CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 配置目录创建失败"; return 1; }
    padmCreateTempFileForTarget tmpPath "${targetPath}" nginx || { CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 配置临时文件写入失败"; return 1; }
    cat >"${tmpPath}" <<EOF || { padmRemoveCleanupPath "${tmpPath}"; CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 配置临时文件写入失败"; return 1; }
server {
    listen ${port};
    ${listenIPv6PortConfig}
    server_name ${domain};
    location /checkPort {
        return 200 'fjkvymb6len';
    }
    location /ip {
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header REMOTE-HOST \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        default_type text/plain;
        return 200 \$proxy_add_x_forwarded_for;
    }
}
EOF
    if command -v nginx >/dev/null 2>&1; then
        if [[ -f "${targetPath}" ]] && ! backupManagedFileToPath "${targetPath}" "${backupPath}" 644; then
            padmRemoveCleanupPath "${tmpPath}"
            CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 旧配置备份失败"
            return 1
        fi
        if ! commitGeneratedFile "${tmpPath}" "${targetPath}" 644; then
            padmRemoveCleanupPath "${tmpPath}"
            removeManagedFilesIfPresentIgnoreFailure "${backupPath}"
            CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 配置提交失败"
            return 1
        fi
        if ! nginx -t >"${nginxTestLog}" 2>&1; then
            if [[ -f "${backupPath}" ]]; then
                if ! restoreManagedFileFromBackup "${backupPath}" "${targetPath}" 644; then
                    coreSetSingleRestoreResultMessage restoreMessage "端口检测 Nginx 配置校验失败" false "已恢复旧配置" "旧配置" " ${targetPath} 和 ${backupPath}" || true
                    CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="${restoreMessage}"
                    return 1
                fi
            else
                if ! removeManagedFileIfPresent "${targetPath}"; then
                    coreSetNewConfigCleanupFailureMessage restoreMessage "端口检测 Nginx 配置校验失败" "${targetPath}"
                    CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="${restoreMessage}"
                    return 1
                fi
            fi
            CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 配置校验失败"
            return 1
        fi
        if [[ -f "${backupPath}" ]] && ! removeManagedFileIfPresent "${backupPath}"; then
            coreSetManualCheckMessage CHECK_PORT_OPEN_NGINX_CONFIG_ERROR "端口检测 Nginx 配置备份清理失败" " ${backupPath}"
            return 1
        fi
    else
        if ! commitGeneratedFile "${tmpPath}" "${targetPath}" 644; then
            padmRemoveCleanupPath "${tmpPath}"
            CHECK_PORT_OPEN_NGINX_CONFIG_ERROR="端口检测 Nginx 配置提交失败"
            return 1
        fi
    fi
}

removeCheckPortOpenNginxConfig() {
    local targetPath
    targetPath=$(nginxConfigFilePath checkPortOpen.conf) || return 1
    rm -f -- "${targetPath}" >/dev/null 2>&1
}

checkPortOpenBackupCreate() {
    local resultVar=$1
    local backupRoot targetPath nginxMainConf file
    local -a backupArgs=()

    padmCreateTmpRootPath backupRoot padm-check-port-open.XXXXXX -d || return 1
    for file in alone.conf sing_box_VMess_HTTPUpgrade.conf subscribe.conf checkPortOpen.conf; do
        targetPath=$(nginxConfigFilePath "${file}") || { padmRemoveCleanupPath "${backupRoot}"; return 1; }
        backupArgs+=("nginx/${file}" "${targetPath}")
    done
    backupArgs+=(
        "stream/padm-reality.conf" "$(realityStreamSplitConfFile)"
        "stream/reality-state.json" "$(realityStreamSplitStateFile)"
    )
    nginxMainConf=$(realityStreamSplitNginxConf)
    if [[ -n "${nginxMainConf}" ]]; then
        backupArgs+=("nginx/nginx.conf" "${nginxMainConf}")
    fi
    if ! padmWriteManagedFileBackupManifest "${backupRoot}" "${backupArgs[@]}"; then
        padmRemoveCleanupPath "${backupRoot}"
        return 1
    fi
    printf -v "${resultVar}" '%s' "${backupRoot}"
}

checkPortOpenRestoreCoreServiceState() {
    local wasRunning=$1
    local runningFn=$2
    local actionFn=$3
    shift 3
    if [[ "${wasRunning}" == "true" ]]; then
        "${runningFn}" || runCoreServiceActionAllowFailure "${actionFn}" start "$@"
    elif "${runningFn}"; then
        runCoreServiceActionAllowFailure "${actionFn}" stop
    fi
}

checkPortOpenAbort() {
    local backupDir=$1
    local singBoxWasRunning=$2
    local xrayWasRunning=$3
    local nginxWasRunning=$4
    local nginxConfigChanged=$5
    local reason=$6
    local status=0

    if [[ "${nginxConfigChanged}" == "true" ]] && nginxRunning; then
        runCoreServiceActionAllowFailure handleNginx stop || status=1
    fi
    if [[ "${status}" -eq 0 ]]; then
        padmRestoreManagedFileBackupManifest "${backupDir}" || status=1
    fi
    if [[ "${status}" -eq 0 ]]; then
        checkPortOpenRestoreCoreServiceState "${singBoxWasRunning}" singBoxRunning handleSingBox || status=1
        checkPortOpenRestoreCoreServiceState "${xrayWasRunning}" xrayRunning handleXray || status=1
        if [[ "${nginxConfigChanged}" == "true" ]]; then
            if [[ "${nginxWasRunning}" == "true" ]] && ! nginxRunning; then
                runCoreServiceActionAllowFailure handleNginx start restore || status=1
            fi
        else
            checkPortOpenRestoreCoreServiceState "${nginxWasRunning}" nginxRunning handleNginx restore || status=1
        fi
    fi
    if [[ "${status}" -eq 0 ]]; then
        padmRemoveCleanupPath "${backupDir}"
        errorCard "${reason}，已恢复原配置和服务状态"
    else
        padmForgetCleanupPath "${backupDir}"
        errorCard "${reason}，恢复失败，请手动检查备份目录: ${backupDir}"
    fi
    return 1
}

# 检查端口实际开放状态
checkPortOpen() {
    local port=$1
    local domain=$2
    local checkPortOpenResult=
    local localIP=
    local backupDir=
    local singBoxWasRunning=false
    local xrayWasRunning=false
    local nginxWasRunning=false
    local nginxConfigChanged=false

    allowPort "${port}" || return 1
    checkPortOpenBackupCreate backupDir || { errorCard "端口检测配置备份失败"; return 1; }
    singBoxRunning && singBoxWasRunning=true
    xrayRunning && xrayWasRunning=true
    nginxRunning && nginxWasRunning=true
    if ! runCoreServiceActionAllowFailure handleSingBox stop >/dev/null 2>&1; then
        checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "sing-box 服务停止失败，无法检测端口开放状态"
        return 1
    fi
    if ! runCoreServiceActionAllowFailure handleXray stop >/dev/null 2>&1; then
        checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "Xray 服务停止失败，无法检测端口开放状态"
        return 1
    fi
    nginxConfigChanged=true
    if ! cleanAgentNginxConf; then
        checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "Nginx 配置清理失败，无法检测端口开放状态"
        return 1
    fi

    if [[ -z "${btDomain}" ]]; then

        if ! runCoreServiceActionAllowFailure handleNginx stop; then
            checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "Nginx 停止失败，无法检测 ${port} 端口开放状态"
            return 1
        fi
        # 初始化 Nginx 端口检测配置
        local listenIPv6PortConfig=

        if hasIPv6Connectivity; then
            listenIPv6PortConfig="listen [::]:${port};"
        fi
        if ! writeCheckPortOpenNginxConfig "${port}" "${domain}" "${listenIPv6PortConfig}"; then
            statusCard "Nginx 配置校验失败" "无法检测 ${port} 端口开放状态" "${CHECK_PORT_OPEN_NGINX_CONFIG_ERROR:-请检查上方 Nginx 配置错误}" "也可以执行 nginx -t 查看配置错误"
            checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "端口检测 Nginx 配置写入失败"
            return 1
        fi
        if ! runCoreServiceActionAllowFailure handleNginx start; then
            nginxStartFailureCard "无法检测 ${port} 端口开放状态" "请检查上方 Nginx 启动失败日志" "也可以执行 nginx -t 查看配置错误"
            removeCheckPortOpenNginxConfig || true
            checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "端口检测 Nginx 启动失败"
            return 1
        fi
        if ! nginxRunning; then
            nginxStartFailureCard "无法检测 ${port} 端口开放状态" "请检查上方 Nginx 启动失败日志" "也可以执行 nginx -t 查看配置错误"
            removeCheckPortOpenNginxConfig || true
            checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "端口检测未发现 Nginx 进程"
            return 1
        fi
        # 检查域名和端口开放状态
        checkPortOpenResult=$(curl -s -m 10 "http://${domain}:${port}/checkPort")
        localIP=$(curl -s -m 10 "http://${domain}:${port}/ip")
        removeCheckPortOpenNginxConfig || {
            checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "端口检测 Nginx 配置删除失败"
            return 1
        }
        if ! runCoreServiceActionAllowFailure handleNginx stop; then
            checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "Nginx 服务停止失败，端口检测配置已删除"
            return 1
        fi
        if [[ "${checkPortOpenResult}" == "fjkvymb6len" ]]; then
            successCard "检测到${port}端口已开放"
        else
            successCard "未检测到${port}端口开放，退出安装"
            if [[ "${checkPortOpenResult}" == *cloudflare* ]]; then
                statusCard "端口开放检测失败" "检测到 Cloudflare 响应" "请关闭云朵后等待三分钟重新尝试"
            else
                if [[ -z "${checkPortOpenResult}" ]]; then
                    statusCard "端口开放检测失败" "请检查是否有网页防火墙，例如 Oracle 等云服务商" "请检查是否安装过 Nginx 并存在配置冲突" "仍无法处理时，可以尝试 DD 纯净系统后重新执行"
                else
                    statusCard "端口开放检测失败" "错误日志：${checkPortOpenResult}" "请将此错误日志通过 issues 提交反馈"
                fi
            fi
            checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "未检测到 ${port} 端口开放"
            return 1
        fi
        if ! checkIP "${localIP}"; then
            checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "端口回源 IP 检查失败"
            return 1
        fi
    fi
    if [[ "${nginxWasRunning}" == "true" ]] && ! nginxRunning &&
        ! runCoreServiceActionAllowFailure handleNginx start restore; then
        checkPortOpenAbort "${backupDir}" "${singBoxWasRunning}" "${xrayWasRunning}" "${nginxWasRunning}" "${nginxConfigChanged}" "端口检测后 Nginx 原运行状态恢复失败"
        return 1
    fi
    padmRemoveCleanupPath "${backupDir}"
    return 0
}


# 检查 IP 回源结果
checkIP() {
    statusCard "域名解析检查" "正在检查域名解析结果"
    local localIP=$1
    local normalizedIP
    normalizedIP="${localIP#"${localIP%%[![:space:]]*}"}"
    normalizedIP="${normalizedIP%"${normalizedIP##*[![:space:]]}"}"
    if [[ "${normalizedIP}" == \(*\) ]]; then
        normalizedIP=${normalizedIP:1:${#normalizedIP}-2}
        normalizedIP="${normalizedIP#"${normalizedIP%%[![:space:]]*}"}"
        normalizedIP="${normalizedIP%"${normalizedIP##*[![:space:]]}"}"
    fi

    if [[ "${normalizedIP}" == *,* ]]; then
        statusCard "检测到多个 IP" "请确认 Cloudflare DNS 记录已切换为「仅 DNS」，等待解析生效后重试" "解析结果：${localIP}"
        return 1
    fi
    if ! { [[ "${normalizedIP}" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && padmIsValidHostName "${normalizedIP}" ||
        padmIsValidIPv6Address "${normalizedIP}"; }; then
        errorCard "域名未解析到有效的 IP 地址"
        echoContent title "\n┌─ 域名解析排障 ─────────────────────────────────────"
        menuLine "1. 核对域名拼写及 DNS 的 A 或 AAAA 记录"
        menuLine "2. 如果刚更新 DNS 记录，等待解析生效后重试"
        menuLine "3. 如果 Nginx 启动失败，查看服务日志，排查失败原因"
        [[ -n "${localIP}" ]] && menuLine "解析结果：${localIP}"
        menuClose
        return 1
    fi
    successCard "域名已解析到有效的 IP 地址"
    return 0
}

# 检测端口是否占用
checkPort() {
    if [[ -z "$1" ]] || ! lsof -i "tcp:$1" | grep -q LISTEN; then
        return
    fi

    local port=$1
    local portProcess
    portProcess=$(lsof -nP -i "tcp:${port}" | grep LISTEN)
    errorCard "端口 ${port} 已被占用"
    echoContent yellow "${portProcess}"

    if echo "${portProcess}" | grep -qiE "nginx|openresty"; then
        statusCard "端口占用" "检测到 ${port} 端口被 Nginx/OpenResty 占用"
        errorCard "为保护现有站点，安装不会停止 Nginx/OpenResty；请更换端口后重试"
        return 1
    elif echo "${portProcess}" | grep -qiE "xray|sing-box|/etc/padm"; then
        statusCard "端口占用" "检测到占用进程属于本脚本服务" "尝试自动停止后继续安装"
        if ! runCoreServiceActionAllowFailure handleXray stop >/dev/null 2>&1; then
            errorCard "Xray 服务停止失败，请手动处理${port}端口占用后重新执行"
            return 1
        fi
        if ! runCoreServiceActionAllowFailure handleSingBox stop >/dev/null 2>&1; then
            errorCard "sing-box 服务停止失败，请手动处理${port}端口占用后重新执行"
            return 1
        fi
        sleep 1
    else
        autoRead stop_port_process_confirm "停止占用端口 ${port} 的进程并继续安装？[y/n]：" stopPortProcessStatus
        if [[ "${stopPortProcessStatus}" == "y" ]]; then
            lsof -t -a -i "tcp:${port}" -sTCP:LISTEN | xargs -r kill
            sleep 1
        else
            errorCard "已取消安装，请手动处理${port}端口占用后重新执行"
            return 1
        fi
    fi

    if lsof -i "tcp:${port}" | grep -q LISTEN; then
        errorCard "${port}端口仍被占用，请手动关闭后安装\n"
        lsof -nP -i "tcp:${port}" | grep LISTEN
        return 1
    fi
}
