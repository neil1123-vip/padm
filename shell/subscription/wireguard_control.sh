#!/usr/bin/env bash

subscriptionWireGuardDir() {
    echo "${PADM_WIREGUARD_CONTROL_DIR:-/etc/padm/wireguard}"
}

subscriptionWireGuardSafeDir() {
    local wireGuardDir
    wireGuardDir=$(subscriptionWireGuardDir)
    wireGuardDir=$(padmRequireSafeAbsolutePath "${wireGuardDir%/}") || return 1
    printf '%s\n' "${wireGuardDir}"
}

subscriptionWireGuardStateFile() {
    local wireGuardDir
    wireGuardDir=$(subscriptionWireGuardSafeDir) || return 1
    printf '%s/control.json\n' "${wireGuardDir}"
}

subscriptionWireGuardInterface() {
    echo "wg-padm"
}

subscriptionWireGuardConfigFile() {
    echo "/etc/wireguard/$(subscriptionWireGuardInterface).conf"
}

subscriptionWireGuardNginxTestLog() {
    padmTmpFilePath padm-wg-control-nginx-test.log
}

subscriptionWireGuardDefaultListenPort() {
    echo 51820
}

subscriptionWireGuardDefaultControlPort() {
    echo 39778
}

subscriptionWireGuardNow() {
    date +%s
}

subscriptionWireGuardRandomInviteId() {
    local inviteId
    if command -v openssl >/dev/null 2>&1; then
        inviteId=$(openssl rand -hex 32 2>/dev/null) || return 1
    else
        inviteId=$(od -An -N32 -tx1 /dev/urandom 2>/dev/null | tr -d '[:space:]') || return 1
    fi
    [[ "${inviteId}" =~ ^[0-9a-f]{64}$ ]] || return 1
    printf '%s\n' "${inviteId}"
}

subscriptionWireGuardReadSecret() {
    local outputVar=$1
    local prompt=$2
    local __padmSecret=
    if [[ -t 0 ]]; then
        IFS= read -r -s -p "${prompt}" __padmSecret || return 1
        printf '\n' >&2
    else
        IFS= read -r __padmSecret || return 1
    fi
    printf -v "${outputVar}" '%s' "${__padmSecret}"
}

subscriptionWireGuardPrivateKeyFile() {
    local wireGuardDir
    wireGuardDir=$(subscriptionWireGuardSafeDir) || return 1
    printf '%s/private.key\n' "${wireGuardDir}"
}

subscriptionWireGuardPublicKeyFile() {
    local wireGuardDir
    wireGuardDir=$(subscriptionWireGuardSafeDir) || return 1
    printf '%s/public.key\n' "${wireGuardDir}"
}

subscriptionWireGuardAddressHost() {
    local address=$1
    echo "${address%%/*}"
}

subscriptionWireGuardValidIPv4Host() {
    local address=$1
    local host octet
    local -a octets
    [[ "${address}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    IFS=. read -r -a octets <<<"${address}"
    for octet in "${octets[@]}"; do
        [[ "${octet}" =~ ^[0-9]+$ ]] && ((10#${octet} >= 0 && 10#${octet} <= 255)) || return 1
    done
}

subscriptionWireGuardValidHostname() {
    local host=$1
    [[ "${host}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$ ]]
}

subscriptionWireGuardValidPort() {
    local port=$1
    [[ "${port}" =~ ^[0-9]+$ ]] && ((10#${port} >= 1 && 10#${port} <= 65535))
}

subscriptionWireGuardValidIPv4Cidr() {
    local address=$1
    local host cidr octet
    local -a octets
    [[ "${address}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$ ]] || return 1
    host=${address%/*}
    cidr=${address#*/}
    ((10#${cidr} >= 0 && 10#${cidr} <= 32)) || return 1
    IFS=. read -r -a octets <<<"${host}"
    for octet in "${octets[@]}"; do
        [[ "${octet}" =~ ^[0-9]+$ ]] && ((10#${octet} >= 0 && 10#${octet} <= 255)) || return 1
    done
}

subscriptionWireGuardIPv4HostValue() {
    local host=$1
    local a b c d
    local IFS=.
    read -r a b c d <<<"${host}"
    printf '%u\n' "$(( (10#${a} << 24) + (10#${b} << 16) + (10#${c} << 8) + 10#${d} ))"
}

subscriptionWireGuardIPv4CidrContains() {
    local network=$1
    local address=$2
    local networkHost=${network%/*}
    local prefix=${network#*/}
    local networkValue addressValue mask

    subscriptionWireGuardValidIPv4Cidr "${network}" || return 1
    subscriptionWireGuardValidIPv4Cidr "${address}" || return 1
    networkValue=$(subscriptionWireGuardIPv4HostValue "${networkHost}") || return 1
    addressValue=$(subscriptionWireGuardIPv4HostValue "${address%%/*}") || return 1
    ((10#${prefix} == 0)) && return 0
    mask=$(( (0xffffffff << (32 - 10#${prefix})) & 0xffffffff ))
    (( (networkValue & mask) == (addressValue & mask) ))
}

subscriptionWireGuardValidEndpointHost() {
    local host=$1
    [[ -n "${host}" && "${host}" != "null" && "${host}" != */* && "${host}" != *:* && ! "${host}" =~ [[:space:]] ]] &&
        (subscriptionWireGuardValidIPv4Host "${host}" || subscriptionWireGuardValidHostname "${host}")
}

subscriptionWireGuardValidTokenValue() {
    local value=$1
    [[ -n "${value}" && "${value}" != "null" && ! "${value}" =~ [[:space:]] ]]
}

subscriptionWireGuardValidReceiptTokenValue() {
    [[ "$1" =~ ^[A-Za-z0-9]{64}$ ]]
}

subscriptionWireGuardValidAlias() {
    [[ "$1" =~ ^[A-Za-z0-9_-]{1,64}$ ]]
}

subscriptionWireGuardValidInviteId() {
    [[ "$1" =~ ^[0-9a-f]{64}$ ]]
}

subscriptionWireGuardValidExpiry() {
    [[ "$1" =~ ^[0-9]+$ ]] && ((10#${1} > 0))
}

subscriptionWireGuardValidPublicKeyValue() {
    local value=$1
    [[ "${value}" =~ ^[A-Za-z0-9+/]{43}=$ ]] && printf '%s' "${value}" | base64 -d >/dev/null 2>&1
}

subscriptionWireGuardValidEndpointValue() {
    local endpoint=$1
    local host port
    [[ -n "${endpoint}" && "${endpoint}" != "null" && "${endpoint}" == *:* && ! "${endpoint}" =~ [[:space:]] ]] || return 1
    host=${endpoint%:*}
    port=${endpoint##*:}
    [[ "${host}" != "${endpoint}" && -n "${host}" && -n "${port}" ]] || return 1
    subscriptionWireGuardValidEndpointHost "${host}" &&
        subscriptionWireGuardValidPort "${port}"
}

subscriptionWireGuardValidateStateForConfig() {
    local state=$1
    local rows kind first second third fourth
    local address network listenPort peerAddress peerPublicKey peerEndpoint peerHost publicKey
    local -A seenAddresses=()
    local -A seenPublicKeys=()
    rows=$(jq -er '
      if type == "object" and
        (.network | type == "string") and
        (.address | type == "string") and
        (.listen_port | type == "number") and
        (.public_key | type == "string") and
        (.peers | type == "array") and
        all(.peers[]?;
          type == "object" and
          (.id | type == "string" and length > 0) and
          (.name | type == "string") and
          (.address | type == "string") and
          (.public_key | type == "string") and
          (.endpoint | type == "string") and
          (.enabled | type == "boolean"))
      then
        (["state", .network, .address, .listen_port, .public_key] | join("\u001f")),
        (.peers[]? | ["peer", .address, .public_key, .endpoint] | join("\u001f"))
      else error("invalid WireGuard config state") end
    ' <<<"${state}" 2>/dev/null) || return 1
    while IFS=$'\x1f' read -r kind first second third fourth; do
        case "${kind}" in
        state)
            network=${first}
            address=${second}
            listenPort=${third}
            publicKey=${fourth}
            subscriptionWireGuardValidIPv4Cidr "${network}" &&
                subscriptionWireGuardValidIPv4Cidr "${address}" &&
                subscriptionWireGuardIPv4CidrContains "${network}" "${address}" &&
                subscriptionWireGuardValidPort "${listenPort}" || return 1
            peerHost=$(subscriptionWireGuardAddressHost "${address}")
            seenAddresses["${peerHost}"]=1
            [[ -z "${publicKey}" ]] || seenPublicKeys["${publicKey}"]=1
            ;;
        peer)
            peerAddress=${first}
            peerPublicKey=${second}
            peerEndpoint=${third}
            subscriptionWireGuardValidIPv4Cidr "${peerAddress}" &&
                subscriptionWireGuardIPv4CidrContains "${network}" "${peerAddress}" &&
                subscriptionWireGuardValidPublicKeyValue "${peerPublicKey}" || return 1
            peerHost=$(subscriptionWireGuardAddressHost "${peerAddress}")
            [[ -z "${seenAddresses[${peerHost}]+x}" && -z "${seenPublicKeys[${peerPublicKey}]+x}" ]] || return 1
            seenAddresses["${peerHost}"]=1
            seenPublicKeys["${peerPublicKey}"]=1
            [[ -z "${peerEndpoint}" || "${peerEndpoint}" == "null" ]] ||
                subscriptionWireGuardValidEndpointValue "${peerEndpoint}" || return 1
            ;;
        esac
    done <<<"${rows}"
}

subscriptionWireGuardValidateState() {
    local state=$1
    local values role enabled endpointHost publicKey network listenPort controlPort address peerCount firewallOwned
    values=$(jq -er --arg interface "$(subscriptionWireGuardInterface)" '
      if type == "object" and
        (.enabled | type == "boolean") and
        (.role | type == "string" and (. == "uninitialized" or . == "main" or . == "controlled")) and
        (.interface | type == "string" and . == $interface) and
        (.network | type == "string") and
        (.listen_port | type == "number") and
        (.control_port | type == "number") and
        (.firewall_owned | type == "boolean") and
        (.address | type == "string") and
        (.endpoint_host | type == "string") and
        (.public_key | type == "string") and
        (.peers | type == "array")
      then [.role, .enabled, .endpoint_host, .public_key, .network, .listen_port,
        .control_port, .address, (.peers | length), .firewall_owned] | map(tostring) | join("\u001f")
      else error("invalid WireGuard state") end
    ' <<<"${state}" 2>/dev/null) || return 1
    IFS=$'\x1f' read -r role enabled endpointHost publicKey network listenPort controlPort address peerCount firewallOwned <<<"${values}"
    subscriptionWireGuardValidIPv4Cidr "${network}" &&
        subscriptionWireGuardValidPort "${listenPort}" &&
        subscriptionWireGuardValidPort "${controlPort}" &&
        subscriptionWireGuardValidateOptionalStateFields "${state}" || return 1

    case "${role}" in
    uninitialized)
        [[ "${enabled}" == "false" &&
            -z "${address}" &&
            -z "${endpointHost}" &&
            -z "${publicKey}" &&
            "${peerCount}" == "0" &&
            "${firewallOwned}" == "false" ]]
        ;;
    main)
        subscriptionWireGuardValidEndpointHost "${endpointHost}" &&
            subscriptionWireGuardValidPublicKeyValue "${publicKey}" &&
            subscriptionWireGuardValidateStateForConfig "${state}"
        ;;
    controlled)
        [[ -z "${endpointHost}" ]] &&
            subscriptionWireGuardValidPublicKeyValue "${publicKey}" &&
            subscriptionWireGuardValidateStateForConfig "${state}"
        ;;
    esac
}

subscriptionWireGuardValidateOptionalStateFields() {
    local state=$1
    local rows kind first second third fourth fifth
    local role network hasPendingInvites hasJoinInviteId joinInviteId inviteId alias address expiresAt
    local -A seenInviteIds=()
    local -A seenAliases=()
    local -A seenAddresses=()

    rows=$(jq -er '
      if ((has("pending_invites") | not) or
          ((.pending_invites | type) == "array" and
           all(.pending_invites[]?;
             type == "object" and
             keys == ["address", "alias", "expires_at", "invite_id"] and
             (.invite_id | type) == "string" and
             (.alias | type) == "string" and
             (.address | type) == "string" and
             (.expires_at | type) == "number"))) and
        ((has("join_invite_id") | not) or (.join_invite_id | type) == "string")
      then
        (["state", .role, .network, has("pending_invites"), has("join_invite_id"), (.join_invite_id // "")] | map(tostring) | join("\u001f")),
        (.pending_invites[]? | ["invite", .invite_id, .alias, .address, .expires_at] | map(tostring) | join("\u001f"))
      else error("invalid optional WireGuard state") end
    ' <<<"${state}" 2>/dev/null) || return 1
    while IFS=$'\x1f' read -r kind first second third fourth fifth; do
        case "${kind}" in
        state)
            role=${first}
            network=${second}
            hasPendingInvites=${third}
            hasJoinInviteId=${fourth}
            joinInviteId=${fifth}
            [[ "${hasPendingInvites}" != "true" || "${role}" == "main" ]] || return 1
            if [[ "${hasJoinInviteId}" == "true" ]]; then
                [[ "${role}" == "controlled" ]] &&
                    subscriptionWireGuardValidInviteId "${joinInviteId}" || return 1
            fi
            ;;
        invite)
            inviteId=${first}
            alias=${second}
            address=${third}
            expiresAt=${fourth}
            subscriptionWireGuardValidInviteId "${inviteId}" &&
                subscriptionWireGuardValidAlias "${alias}" &&
                [[ "${alias,,}" != "main" ]] &&
                subscriptionWireGuardValidIPv4Cidr "${address}" &&
                [[ "${address#*/}" == "24" ]] &&
                subscriptionWireGuardIPv4CidrContains "${network}" "${address}" &&
                subscriptionWireGuardValidExpiry "${expiresAt}" || return 1
            [[ -z "${seenInviteIds[${inviteId}]+x}" &&
                -z "${seenAliases[${alias}]+x}" &&
                -z "${seenAddresses[${address}]+x}" ]] || return 1
            seenInviteIds["${inviteId}"]=1
            seenAliases["${alias}"]=1
            seenAddresses["${address}"]=1
            ;;
        esac
    done <<<"${rows}"
}

subscriptionWireGuardPeerIdentityAvailable() {
    local state=$1
    local id=$2
    local address=$3
    local publicKey=$4
    local network localAddress localPublicKey peer peerId peerAddress peerPublicKey
    network=$(jq -r '.network // empty' <<<"${state}") || return 1
    localAddress=$(jq -r '.address // empty' <<<"${state}") || return 1
    localPublicKey=$(jq -r '.public_key // empty' <<<"${state}") || return 1
    subscriptionWireGuardIPv4CidrContains "${network}" "${address}" || return 1
    [[ "$(subscriptionWireGuardAddressHost "${address}")" != "$(subscriptionWireGuardAddressHost "${localAddress}")" ]] || return 1
    [[ -z "${localPublicKey}" || "${publicKey}" != "${localPublicKey}" ]] || return 1
    while IFS= read -r peer; do
        [[ -n "${peer}" ]] || continue
        peerId=$(jq -r '.id // empty' <<<"${peer}") || return 1
        [[ "${peerId}" == "${id}" ]] && continue
        peerAddress=$(jq -r '.address // empty' <<<"${peer}") || return 1
        peerPublicKey=$(jq -r '.public_key // empty' <<<"${peer}") || return 1
        [[ "$(subscriptionWireGuardAddressHost "${address}")" != "$(subscriptionWireGuardAddressHost "${peerAddress}")" &&
            "${publicKey}" != "${peerPublicKey}" ]] || return 1
    done < <(jq -c '.peers[]?' <<<"${state}")
}

subscriptionWireGuardValidNginxLogPath() {
    local path=$1
    [[ -n "${path}" && "${path}" == /* && "${path}" != *$'\n'* && "${path}" != *$'\r'* ]] &&
        padmIsSafeAbsolutePath "${path}"
}

subscriptionWireGuardValidateMainCredentialJson() {
    local credentialJson=$1
    local endpointHost listenPort network address publicKey
    jq -e '
      type == "object" and
      keys == ["address", "endpoint_host", "kind", "listen_port", "network", "public_key", "version"] and
      .version == 1 and .kind == "main" and
      (.endpoint_host | type) == "string" and
      (.listen_port | type) == "number" and
      (.network | type) == "string" and
      (.address | type) == "string" and
      (.public_key | type) == "string"
    ' <<<"${credentialJson}" >/dev/null 2>&1 || return 1
    endpointHost=$(jq -r '.endpoint_host // empty' <<<"${credentialJson}")
    listenPort=$(jq -r '.listen_port // empty' <<<"${credentialJson}")
    network=$(jq -r '.network // empty' <<<"${credentialJson}")
    address=$(jq -r '.address // empty' <<<"${credentialJson}")
    publicKey=$(jq -r '.public_key // empty' <<<"${credentialJson}")
    subscriptionWireGuardValidEndpointHost "${endpointHost}" &&
        subscriptionWireGuardValidPort "${listenPort}" &&
        subscriptionWireGuardValidIPv4Cidr "${network}" &&
        subscriptionWireGuardValidIPv4Cidr "${address}" &&
        subscriptionWireGuardIPv4CidrContains "${network}" "${address}" &&
        subscriptionWireGuardValidPublicKeyValue "${publicKey}"
}

subscriptionWireGuardValidateControlledCredentialJson() {
    local credentialJson=$1
    local address publicKey controlPort token
    jq -e '
      type == "object" and
      keys == ["address", "control_port", "kind", "public_key", "token", "version"] and
      .version == 1 and .kind == "controlled" and
      (.address | type) == "string" and
      (.public_key | type) == "string" and
      (.control_port | type) == "number" and
      (.token | type) == "string"
    ' <<<"${credentialJson}" >/dev/null 2>&1 || return 1
    address=$(jq -r '.address // empty' <<<"${credentialJson}")
    publicKey=$(jq -r '.public_key // empty' <<<"${credentialJson}")
    controlPort=$(jq -r '.control_port // empty' <<<"${credentialJson}")
    token=$(jq -r '.token // empty' <<<"${credentialJson}")
    subscriptionWireGuardValidIPv4Cidr "${address}" &&
        subscriptionWireGuardValidPublicKeyValue "${publicKey}" &&
        subscriptionWireGuardValidPort "${controlPort}" &&
        subscriptionWireGuardValidTokenValue "${token}"
}

subscriptionWireGuardValidateInviteCredentialJson() {
    local credentialJson=$1
    local values inviteId alias address network mainAddress endpointHost listenPort mainPublicKey expiresAt
    values=$(jq -ers '
      select(length == 1) | .[0] |
      select(type == "object" and
      keys == ["address", "alias", "endpoint_host", "expires_at", "invite_id", "kind", "listen_port", "main_address", "main_public_key", "network", "version"] and
      .version == 1 and .kind == "invite" and
      (.invite_id | type) == "string" and
      (.alias | type) == "string" and
      (.address | type) == "string" and
      (.network | type) == "string" and
      (.main_address | type) == "string" and
      (.endpoint_host | type) == "string" and
      (.listen_port | type) == "number" and
      (.main_public_key | type) == "string" and
      (.expires_at | type) == "number") |
      [.invite_id, .alias, .address, .network, .main_address, .endpoint_host,
       .listen_port, .main_public_key, .expires_at] | @tsv
    ' <<<"${credentialJson}" 2>/dev/null) || return 1
    IFS=$'\t' read -r inviteId alias address network mainAddress endpointHost listenPort mainPublicKey expiresAt <<<"${values}"
    subscriptionWireGuardValidInviteId "${inviteId}" &&
        subscriptionWireGuardValidAlias "${alias}" &&
        subscriptionWireGuardValidIPv4Cidr "${network}" && [[ "${network#*/}" == "24" ]] &&
        subscriptionWireGuardValidIPv4Cidr "${address}" && [[ "${address#*/}" == "24" ]] &&
        subscriptionWireGuardValidIPv4Cidr "${mainAddress}" && [[ "${mainAddress#*/}" == "24" ]] &&
        subscriptionWireGuardIPv4CidrContains "${network}" "${address}" &&
        subscriptionWireGuardIPv4CidrContains "${network}" "${mainAddress}" &&
        [[ "${address%%/*}" != "${mainAddress%%/*}" ]] &&
        subscriptionWireGuardValidEndpointHost "${endpointHost}" &&
        subscriptionWireGuardValidPort "${listenPort}" &&
        subscriptionWireGuardValidPublicKeyValue "${mainPublicKey}" &&
        subscriptionWireGuardValidExpiry "${expiresAt}"
}

subscriptionWireGuardValidateReceiptCredentialJson() {
    local credentialJson=$1
    local inviteId publicKey controlPort token
    jq -e '
      type == "object" and
      keys == ["control_port", "invite_id", "kind", "public_key", "token", "version"] and
      .version == 1 and .kind == "receipt" and
      (.invite_id | type) == "string" and
      (.public_key | type) == "string" and
      (.control_port | type) == "number" and
      (.token | type) == "string"
    ' <<<"${credentialJson}" >/dev/null 2>&1 || return 1
    inviteId=$(jq -r '.invite_id' <<<"${credentialJson}") || return 1
    publicKey=$(jq -r '.public_key' <<<"${credentialJson}") || return 1
    controlPort=$(jq -r '.control_port' <<<"${credentialJson}") || return 1
    token=$(jq -r '.token' <<<"${credentialJson}") || return 1
    subscriptionWireGuardValidInviteId "${inviteId}" &&
        subscriptionWireGuardValidPublicKeyValue "${publicKey}" &&
        subscriptionWireGuardValidPort "${controlPort}" &&
        subscriptionWireGuardValidReceiptTokenValue "${token}"
}

subscriptionWireGuardBase64UrlEncode() {
    base64 -w 0 | tr '+/' '-_' | tr -d '='
}

subscriptionWireGuardBase64UrlDecode() {
    local payload=$1
    local padding
    ((${#payload} % 4 != 1)) || return 1
    payload=$(printf '%s' "${payload}" | tr '_-' '/+')
    padding=$(( (4 - ${#payload} % 4) % 4 ))
    payload="${payload}$(printf '%*s' "${padding}" '' | tr ' ' '=')"
    printf '%s' "${payload}" | base64 -d 2>/dev/null
}

subscriptionWireGuardReadState() {
    local stateFile state
    stateFile=$(subscriptionWireGuardStateFile)
    if [[ ! -e "${stateFile}" && ! -L "${stateFile}" ]]; then
        jq -n \
          --arg interface "$(subscriptionWireGuardInterface)" \
          --arg network "10.77.0.0/24" \
          --argjson listenPort "$(subscriptionWireGuardDefaultListenPort)" \
          --argjson controlPort "$(subscriptionWireGuardDefaultControlPort)" \
          '{enabled:false, role:"uninitialized", interface:$interface, network:$network, listen_port:$listenPort, control_port:$controlPort, firewall_owned:false, address:"", endpoint_host:"", public_key:"", peers:[]}'
        return 0
    fi
    if [[ ! -f "${stateFile}" ]] || ! state=$(jq -e -c '.' "${stateFile}" 2>/dev/null); then
        return 1
    fi
    subscriptionWireGuardValidateState "${state}" || return 1
    printf '%s\n' "${state}"
}

subscriptionWireGuardControlEnabled() {
    [[ "$(subscriptionWireGuardReadState | jq -r '.enabled')" == "true" ]]
}

subscriptionWireGuardWriteState() {
    local stateFile
    local stateDir
    local tmpFile
    local stateJson
    local candidateState
    local filter
    local jqArgs=()
    stateFile=$(subscriptionWireGuardStateFile)
    [[ -n "${stateFile}" ]] || return 1
    stateDir=$(dirname "${stateFile}")
    padmEnsureSafeDirectory "${stateDir}" || return 1
    chmod 700 "${stateDir}" 2>/dev/null || return 1
    padmCreateTempFileForTarget tmpFile "${stateFile}" state || return 1
    while (($# > 1)); do
        jqArgs+=("$1")
        shift
    done
    filter=$1
    stateJson=$(subscriptionWireGuardReadState) || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    if ! jq "${jqArgs[@]}" "${filter}" <<<"${stateJson}" >"${tmpFile}" ||
        ! candidateState=$(jq -e -c '.' "${tmpFile}" 2>/dev/null) ||
        ! subscriptionWireGuardValidateState "${candidateState}"; then
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi
    commitGeneratedJsonFile "${tmpFile}" "${stateFile}" 600 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

subscriptionWireGuardRestoreStateAndConfig() {
    local previousState=$1
    local nginxBackupDir=${2:-}
    local nginxWasRunning=${3:-}
    local peerOnlyAddress=${4:-}
    local previousAddress
    local previousEnabled
    local restoreFailed=false
    if ! previousAddress=$(jq -r '.address // empty' <<<"${previousState}") ||
        ! previousEnabled=$(jq -r '.enabled == true' <<<"${previousState}") ||
        ! subscriptionWireGuardWriteState --argjson previousState "${previousState}" '$previousState' >/dev/null 2>&1; then
        restoreFailed=true
    elif [[ "${previousEnabled}" == "true" && -n "${previousAddress}" ]]; then
        applySubscriptionWireGuardService "${peerOnlyAddress}" >/dev/null 2>&1 || restoreFailed=true
    elif [[ -n "${previousAddress}" ]]; then
        if stopSubscriptionWireGuardControlService true >/dev/null 2>&1; then
            writeSubscriptionWireGuardConfig >/dev/null 2>&1 || restoreFailed=true
        else
            restoreFailed=true
        fi
    else
        if stopSubscriptionWireGuardControlService true >/dev/null 2>&1; then
            removeSubscriptionWireGuardNginxConfig >/dev/null 2>&1 || restoreFailed=true
            rm -f "$(subscriptionWireGuardConfigFile)" >/dev/null 2>&1 || restoreFailed=true
        else
            restoreFailed=true
        fi
    fi
    if [[ -n "${nginxBackupDir}" ]]; then
        checkLogBackupRestore "${nginxBackupDir}" >/dev/null 2>&1 || restoreFailed=true
        subscriptionWireGuardNginxSystemdDaemonReload || restoreFailed=true
        if [[ "${nginxWasRunning}" == "true" ]]; then
            if nginxRunning && ! runCoreServiceActionAllowFailure handleNginx stop; then
                restoreFailed=true
            fi
            if ! nginxRunning && ! runCoreServiceActionAllowFailure handleNginx start restore; then
                restoreFailed=true
            fi
        elif nginxRunning; then
            runCoreServiceActionAllowFailure handleNginx stop || restoreFailed=true
        fi
        if [[ "${restoreFailed}" == "true" ]]; then
            padmForgetCleanupPath "${nginxBackupDir}"
        else
            padmRemoveCleanupPath "${nginxBackupDir}"
        fi
    fi
    [[ "${restoreFailed}" != "true" ]]
}

subscriptionWireGuardRestoreGroupsState() {
    local previousGroupsState=$1
    subscriptionGroupsStateWrite --argjson previousGroupsState "${previousGroupsState}" '$previousGroupsState' >/dev/null 2>&1 || return 1
}

subscriptionWireGuardReportRestoreFailure() {
    local failureTitle=$1
    local nginxBackupDir=${2:-}
    local restoreMessage
    local groupsFile=
    local stateCheckLine
    local configCheckLine
    local groupsCheckLine
    local -a checkLines=()
    subscriptionSyncSetSingleRestoreResultMessage restoreMessage "${failureTitle}" false "" "旧状态" "" false || true
    subscriptionWireGuardAppendManualCheckLine stateCheckLine "请手动检查 WireGuard 状态文件" "$(subscriptionWireGuardStateFile)"
    subscriptionWireGuardAppendManualCheckLine configCheckLine "请手动检查 WireGuard 配置文件" "$(subscriptionWireGuardConfigFile)"
    checkLines+=("${stateCheckLine}" "${configCheckLine}")
    if declare -F subscriptionGroupsFile >/dev/null 2>&1; then
        groupsFile=$(subscriptionGroupsFile)
    fi
    if [[ -n "${groupsFile}" ]]; then
        subscriptionWireGuardAppendManualCheckLine groupsCheckLine "请手动检查订阅组状态文件" "${groupsFile}"
        checkLines+=("${groupsCheckLine}")
    fi
    [[ -n "${nginxBackupDir}" ]] && checkLines+=("请手动检查 Nginx 备份目录：${nginxBackupDir}")
    errorCard "${restoreMessage}" "${checkLines[@]}"
}

subscriptionWireGuardAppendManualCheckLine() {
    local outputVar=$1
    local label=$2
    local path=$3
    printf -v "${outputVar}" '%s：%s' "${label}" "${path}"
}

subscriptionWireGuardRunRestoreSteps() {
    local previousState=$1
    local previousGroupsState=${2:-}
    local failureTitle=$3
    local nginxBackupDir=${4:-}
    local nginxWasRunning=${5:-}
    local peerOnlyAddress=${6:-}
    local restoreFailed=false

    subscriptionWireGuardRestoreStateAndConfig "${previousState}" "${nginxBackupDir}" "${nginxWasRunning}" "${peerOnlyAddress}" >/dev/null 2>&1 || restoreFailed=true
    if [[ -n "${previousGroupsState}" ]]; then
        subscriptionWireGuardRestoreGroupsState "${previousGroupsState}" >/dev/null 2>&1 || restoreFailed=true
    fi
    if [[ "${restoreFailed}" == "true" ]]; then
        subscriptionWireGuardReportRestoreFailure "${failureTitle}" "${nginxBackupDir}"
        return 1
    fi
}

subscriptionWireGuardRestoreStateOrReport() {
    local previousState=$1
    local failureTitle=$2
    local nginxBackupDir=${3:-}
    local nginxWasRunning=${4:-}
    subscriptionWireGuardRunRestoreSteps "${previousState}" "" "${failureTitle}" "${nginxBackupDir}" "${nginxWasRunning}"
}

subscriptionWireGuardRestoreStateAndGroupsOrReport() {
    local previousState=$1
    local previousGroupsState=$2
    local failureTitle=$3
    local peerOnlyAddress=${4:-}
    subscriptionWireGuardRunRestoreSteps "${previousState}" "${previousGroupsState}" "${failureTitle}" "" "" "${peerOnlyAddress}"
}

subscriptionWireGuardRestoreSourceMutationOrReport() {
    local previousState=$1
    local previousGroupsState=$2
    local source=$3
    local originalUsers=$4
    local failureTitle=$5
    local restoreFailed=false

    subscriptionWireGuardRestoreStateAndGroupsOrReport "${previousState}" "${previousGroupsState}" "${failureTitle}" || restoreFailed=true
    if [[ -n "${source}" && -n "${originalUsers}" ]] && ! subscriptionRemoteRestoreSourceUsersIfEnabled "${source}" "${originalUsers}"; then
        errorCard "${failureTitle}，且${SUBSCRIPTION_REMOTE_SOURCE_ERROR:-远端用户恢复失败}"
        restoreFailed=true
    fi
    [[ "${restoreFailed}" == "false" ]]
}

subscriptionWireGuardReadPreviousState() {
    local outputVar=$1
    local errorMessage=${2:-}
    local __padmWireGuardPreviousState
    __padmWireGuardPreviousState=$(subscriptionWireGuardReadState) || {
        [[ -n "${errorMessage}" ]] && errorCard "${errorMessage}"
        return 1
    }
    printf -v "${outputVar}" '%s' "${__padmWireGuardPreviousState}"
}

subscriptionWireGuardReadPreviousStateAndGroups() {
    local stateVar=$1
    local groupsVar=$2
    local stateErrorMessage=${3:-}
    local groupsErrorMessage=${4:-}
    local __padmWireGuardPreviousStateValue
    local __padmWireGuardPreviousGroupsStateValue

    __padmWireGuardPreviousStateValue=$(subscriptionWireGuardReadState) || {
        [[ -n "${stateErrorMessage}" ]] && errorCard "${stateErrorMessage}"
        return 1
    }
    __padmWireGuardPreviousGroupsStateValue=$(subscriptionGroupsStateRead -c '.') || {
        [[ -n "${groupsErrorMessage}" ]] && errorCard "${groupsErrorMessage}"
        return 1
    }
    printf -v "${stateVar}" '%s' "${__padmWireGuardPreviousStateValue}"
    printf -v "${groupsVar}" '%s' "${__padmWireGuardPreviousGroupsStateValue}"
}

subscriptionWireGuardRole() {
    subscriptionWireGuardReadState | jq -r '.role'
}

subscriptionControlledTransitionPreflight() {
    local subscribePort= subscribeDomain= subscribeType= subscribeConfigState=
    local subscribeCertificateFile= subscribeKeyFile=
    local currentCrontab
    if ! readNginxSubscribe; then
        errorCard "订阅 Nginx 配置损坏，不能切换为被控" "请先修复或移除受管 subscribe.conf"
        return 1
    fi
    if [[ "${subscribeConfigState:-}" == "valid" || -n "${subscribePort:-}" ]]; then
        errorCard "检测到活动公网订阅发布服务，不能切换为被控" "请先在本机订阅首页选择「停用发布服务」"
        return 1
    fi
    if ! currentCrontab=$(readUserCrontabContent); then
        errorCard "无法读取订阅同步定时任务，不能切换为被控" "请检查 crontab 后重试"
        return 1
    fi
    if [[ "${currentCrontab}" == *'/etc/padm/install.sh SyncSubscriptionGroups'* ]]; then
        errorCard "检测到受管订阅同步定时任务，不能切换为被控" "请到 本机订阅首页 -> 6. 订阅同步 -> 1. 开启/关闭自动同步，将其关闭"
        return 1
    fi
}

installSubscriptionWireGuardTools() {
    command -v wg >/dev/null 2>&1 && command -v wg-quick >/dev/null 2>&1 && return 0
    if [[ "${packageManager:-}" == "apt" ]]; then
        installOptionalPackageTracked "WireGuard" wireguard-tools || return 1
    elif [[ "${packageManager:-}" == "yum" ]]; then
        installOptionalPackageTracked "WireGuard" wireguard-tools || installOptionalPackageTracked "WireGuard" kmod-wireguard wireguard-tools || return 1
    elif [[ "${packageManager:-}" == "apk" ]]; then
        installOptionalPackageTracked "WireGuard" wireguard-tools || return 1
    else
        return 1
    fi
    command -v wg >/dev/null 2>&1 && command -v wg-quick >/dev/null 2>&1
}

subscriptionWireGuardEnsureKeys() {
    local privateKeyFile
    local publicKeyFile
    local privateKey
    local privateDir
    local privateStage
    local publicStage
    local rollbackDir=
    local privateBackup=
    local publicBackup=
    local rollbackStatus=0
    privateKeyFile=$(subscriptionWireGuardPrivateKeyFile)
    publicKeyFile=$(subscriptionWireGuardPublicKeyFile)
    [[ -n "${privateKeyFile}" && -n "${publicKeyFile}" ]] || return 1
    privateDir=$(dirname "${privateKeyFile}")
    padmEnsureSafeDirectory "${privateDir}" || return 1
    chmod 700 "${privateDir}" 2>/dev/null || return 1
    if [[ ! -s "${privateKeyFile}" ]]; then
        privateKey=$(umask 077 && wg genkey) || return 1
        [[ -n "${privateKey}" ]] || return 1
        padmCreateTempFileForTarget privateStage "${privateKeyFile}" wireguard || return 1
        printf '%s\n' "${privateKey}" >"${privateStage}" || { padmRemoveCleanupPath "${privateStage}"; return 1; }
        padmCreateTempFileForTarget publicStage "${publicKeyFile}" wireguard || { padmRemoveCleanupPath "${privateStage}"; return 1; }
        if ! wg pubkey <"${privateStage}" | tr -d '[:space:]' >"${publicStage}"; then
            padmRemoveCleanupPath "${publicStage}"
            padmRemoveCleanupPath "${privateStage}"
            return 1
        fi
        [[ -s "${publicStage}" ]] || { padmRemoveCleanupPath "${publicStage}"; padmRemoveCleanupPath "${privateStage}"; return 1; }
        padmCreateTmpRootPath rollbackDir padm-wireguard-keys.XXXXXX -d || {
            padmRemoveCleanupPath "${publicStage}"
            padmRemoveCleanupPath "${privateStage}"
            return 1
        }
        if [[ -f "${privateKeyFile}" ]]; then
            privateBackup="${rollbackDir}/private.key"
            backupManagedFileToPath "${privateKeyFile}" "${privateBackup}" 600 || {
                padmRemoveCleanupPath "${rollbackDir}"
                padmRemoveCleanupPath "${publicStage}"
                padmRemoveCleanupPath "${privateStage}"
                return 1
            }
        fi
        if [[ -f "${publicKeyFile}" ]]; then
            publicBackup="${rollbackDir}/public.key"
            backupManagedFileToPath "${publicKeyFile}" "${publicBackup}" 600 || {
                padmRemoveCleanupPath "${rollbackDir}"
                padmRemoveCleanupPath "${publicStage}"
                padmRemoveCleanupPath "${privateStage}"
                return 1
            }
        fi
        if ! commitGeneratedFile "${privateStage}" "${privateKeyFile}" 600; then
            padmRemoveCleanupPath "${privateStage}"
            padmRemoveCleanupPath "${publicStage}"
            padmRemoveCleanupPath "${rollbackDir}"
            return 1
        fi
        if ! commitGeneratedFile "${publicStage}" "${publicKeyFile}" 600; then
            padmRemoveCleanupPath "${publicStage}"
            if [[ -n "${privateBackup}" ]]; then
                restoreManagedFileFromBackup "${privateBackup}" "${privateKeyFile}" 600 || rollbackStatus=1
            else
                removeManagedFileIfPresent "${privateKeyFile}" || rollbackStatus=1
            fi
            if [[ -n "${publicBackup}" ]]; then
                restoreManagedFileFromBackup "${publicBackup}" "${publicKeyFile}" 600 || rollbackStatus=1
            else
                removeManagedFileIfPresent "${publicKeyFile}" || rollbackStatus=1
            fi
            padmRemoveCleanupPath "${rollbackDir}"
            [[ "${rollbackStatus}" == "0" ]] || return 1
            return 1
        fi
        padmRemoveCleanupPath "${rollbackDir}"
    else
        padmCreateTempFileForTarget publicStage "${publicKeyFile}" wireguard || return 1
        if ! wg pubkey <"${privateKeyFile}" | tr -d '[:space:]' >"${publicStage}"; then
            padmRemoveCleanupPath "${publicStage}"
            return 1
        fi
        [[ -s "${publicStage}" ]] || { padmRemoveCleanupPath "${publicStage}"; return 1; }
        commitGeneratedFile "${publicStage}" "${publicKeyFile}" 600 || { padmRemoveCleanupPath "${publicStage}"; return 1; }
    fi
    chmod 600 "${privateKeyFile}" "${publicKeyFile}" 2>/dev/null || return 1
}

subscriptionWireGuardPublicKey() {
    local publicKeyFile
    publicKeyFile=$(subscriptionWireGuardPublicKeyFile)
    if [[ ! -s "${publicKeyFile}" ]]; then
        subscriptionWireGuardEnsureKeys || return 1
    fi
    tr -d '[:space:]' <"${publicKeyFile}"
}

writeSubscriptionWireGuardConfig() {
    local state
    local privateKeyFile
    local configFile
    local tmpFile
    local listenPort
    local address
    local peer
    state=$(subscriptionWireGuardReadState)
    privateKeyFile=$(subscriptionWireGuardPrivateKeyFile)
    configFile=$(subscriptionWireGuardConfigFile)
    listenPort=$(jq -r '.listen_port' <<<"${state}")
    address=$(jq -r '.address' <<<"${state}")
    [[ -n "${address}" && -s "${privateKeyFile}" ]] || return 1
    subscriptionWireGuardValidateStateForConfig "${state}" || return 1
    padmCreateTempFileForTarget tmpFile "${configFile}" wireguard || return 1
    {
        printf '[Interface]\n'
        printf 'Address = %s\n' "${address}"
        printf 'PrivateKey = %s\n' "$(tr -d '[:space:]' <"${privateKeyFile}")"
        printf 'ListenPort = %s\n' "${listenPort}"
        printf '\n'
        while IFS= read -r peer; do
            [[ -n "${peer}" ]] || continue
            printf '[Peer]\n'
            printf 'PublicKey = %s\n' "$(jq -r '.public_key' <<<"${peer}")"
            printf 'AllowedIPs = %s/32\n' "$(subscriptionWireGuardAddressHost "$(jq -r '.address' <<<"${peer}")")"
            if [[ -n "$(jq -r '.endpoint // empty' <<<"${peer}")" ]]; then
                printf 'Endpoint = %s\n' "$(jq -r '.endpoint' <<<"${peer}")"
                printf 'PersistentKeepalive = 25\n'
            fi
            printf '\n'
        done < <(jq -c '.peers[]? | select(.enabled == true)' <<<"${state}")
    } >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    commitGeneratedFile "${tmpFile}" "${configFile}" 600 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

applySubscriptionWireGuardService() {
    local peerOnlyAddress=${1:-}
    local interface
    interface=$(subscriptionWireGuardInterface) || return 1
    writeSubscriptionWireGuardConfig || return 1
    if [[ -n "${peerOnlyAddress}" ]] &&
        { ! command -v systemctl >/dev/null 2>&1 || systemctl is-active --quiet "wg-quick@${interface}"; } &&
        ip -o -4 addr show dev "${interface}" 2>/dev/null | awk -v address="${peerOnlyAddress}" '$4 == address { found = 1 } END { exit !found }'; then
        # 同网段 Peer 已有接口路由，原地同步以保留旧 Peer 的动态 Endpoint 和握手。
        local configFile strippedConfig
        configFile=$(subscriptionWireGuardConfigFile) || return 1
        strippedConfig=$(wg-quick strip "${configFile}" 2>/dev/null) || return 1
        [[ -n "${strippedConfig}" ]] || return 1
        wg syncconf "${interface}" /dev/stdin <<<"${strippedConfig}" >/dev/null 2>&1
        return
    fi
    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet "wg-quick@${interface}"; then
            systemctl restart "wg-quick@${interface}" >/dev/null 2>&1 || return 1
        else
            systemctl enable --now "wg-quick@${interface}" >/dev/null 2>&1 || return 1
        fi
    elif command -v wg-quick >/dev/null 2>&1; then
        wg-quick down "${interface}" >/dev/null 2>&1 || true
        wg-quick up "${interface}" >/dev/null 2>&1 || return 1
    else
        return 1
    fi
}

subscriptionWireGuardNginxConfigFile() {
    local targetPath="${nginxConfigPath:-/etc/nginx/conf.d/}padm-control-wg.conf"
    padmRequireSafeAbsolutePath "${targetPath}"
}

subscriptionWireGuardNginxSystemdDropInFile() {
    padmRequireSafeAbsolutePath "${PADM_WIREGUARD_NGINX_SYSTEMD_DROPIN_FILE:-/etc/systemd/system/nginx.service.d/10-padm-wg.conf}"
}

subscriptionWireGuardNginxSystemdDaemonReload() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl daemon-reload >/dev/null 2>&1
    fi
}

ensureSubscriptionWireGuardNginxSystemdDropIn() {
    local targetPath
    local tmpPath
    command -v systemctl >/dev/null 2>&1 || return 0
    targetPath=$(subscriptionWireGuardNginxSystemdDropInFile) || return 1
    padmCommitTargetIsFileLike "${targetPath}" || return 1
    padmCreateTempFileForTarget tmpPath "${targetPath}" nginx || return 1
    cat >"${tmpPath}" <<'EOF' || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
[Unit]
Requires=wg-quick@wg-padm.service
After=wg-quick@wg-padm.service
EOF
    commitGeneratedFile "${tmpPath}" "${targetPath}" 644 || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    subscriptionWireGuardNginxSystemdDaemonReload
}

removeSubscriptionWireGuardNginxSystemdDropIn() {
    local targetPath
    local targetExists=false
    local allowDaemonReloadFailure=${1:-false}
    targetPath=$(subscriptionWireGuardNginxSystemdDropInFile) || return 1
    if [[ -e "${targetPath}" || -L "${targetPath}" ]]; then
        targetExists=true
    fi
    removeManagedFileIfPresent "${targetPath}" || return 1
    if [[ "${targetExists}" == "true" ]]; then
        subscriptionWireGuardNginxSystemdDaemonReload ||
            [[ "${allowDaemonReloadFailure}" == "true" ]]
    fi
}

removeSubscriptionWireGuardNginxConfig() {
    local targetPath
    targetPath=$(subscriptionWireGuardNginxConfigFile) || return 1
    removeManagedFileIfPresent "${targetPath}"
}

ensureSubscriptionWireGuardNginx() {
    if command -v nginx >/dev/null 2>&1; then
        checkNginxExecutable
        return
    fi
    (installNginxTools) || return 1
}

refreshSubscriptionWireGuardNginxControl() {
    ensureSubscriptionWireGuardNginx &&
        ensureSubscriptionWireGuardNginxConfig &&
        ensureSubscriptionWireGuardNginxSystemdDropIn &&
        serviceQueueRefresh nginx
}

subscriptionWireGuardWaitForAddress() {
    local address=$1
    local host
    local attempts=${2:-20}
    local delay=${3:-0.2}
    local tryIndex
    host=$(subscriptionWireGuardAddressHost "${address}")
    [[ -n "${host}" ]] || return 1
    for ((tryIndex = 0; tryIndex < attempts; tryIndex++)); do
        if ip -4 addr show 2>/dev/null | grep -qE "[[:space:]]${host}/"; then
            return 0
        fi
        sleep "${delay}"
    done
    return 1
}

stopSubscriptionWireGuardControlService() {
    local allowMissingBackend=${1:-false}
    local interface
    local unit
    interface=$(subscriptionWireGuardInterface) || return 1
    unit="wg-quick@${interface}"
    if command -v systemctl >/dev/null 2>&1; then
        if systemctl is-active --quiet "${unit}" ||
            systemctl is-enabled --quiet "${unit}"; then
            systemctl disable --now "${unit}" >/dev/null 2>&1
        else
            return 0
        fi
    elif command -v wg-quick >/dev/null 2>&1; then
        if command -v ip >/dev/null 2>&1 &&
            ! ip link show dev "${interface}" >/dev/null 2>&1; then
            return 0
        fi
        wg-quick down "${interface}" >/dev/null 2>&1
    else
        [[ "${allowMissingBackend}" == "true" ]]
    fi
}

ensureSubscriptionWireGuardNginxConfig() {
    local state
    local listenHost
    local controlPort
    local targetPath
    local tmpPath
    local backupPath=
    local subscribePublicBase
    local controlLog
    state=$(subscriptionWireGuardReadState)
    listenHost=$(subscriptionWireGuardAddressHost "$(jq -r '.address' <<<"${state}")")
    controlPort=$(jq -r '.control_port' <<<"${state}")
    controlLog=$(fail2banPadmControlLogFile)
    subscriptionWireGuardValidIPv4Host "${listenHost}" || return 1
    subscriptionWireGuardValidPort "${controlPort}" || return 1
    subscriptionWireGuardValidNginxLogPath "${controlLog}" || return 1
    subscribePublicBase=$(padmResolveManagedAbsolutePath "$(subscribePublicBaseDir)") || return 1
    subscribePublicBase="${subscribePublicBase%/}"
    targetPath=$(subscriptionWireGuardNginxConfigFile) || return 1
    padmCommitTargetIsFileLike "${targetPath}" || return 1
    padmCreateTempFileForTarget tmpPath "${targetPath}" nginx || return 1
    cat >"${tmpPath}" <<EOF || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
server {
    listen ${listenHost}:${controlPort};
    server_name _;
    root ${nginxStaticPath};

    location / {
        error_page 404 /404.html;
    }

    location /s/control/ {
        access_log ${controlLog};
        client_max_body_size 256k;
        proxy_connect_timeout 5s;
        proxy_send_timeout 20s;
        proxy_read_timeout 45s;
        proxy_pass http://127.0.0.1:$(subscriptionControlPort);
        proxy_set_header Authorization \$http_authorization;
        proxy_set_header Content-Type \$content_type;
    }

    location ~ "^/s/(clashMeta|default|clashMetaProfiles|sing-box|sing-box_profiles)/([A-Fa-f0-9]{32})$" {
        access_log off;
        default_type 'text/plain; charset=utf-8';
        alias ${subscribePublicBase}/\$1/\$2;
    }
}
EOF
    if command -v nginx >/dev/null 2>&1; then
        if [[ -f "${targetPath}" ]]; then
            padmCreateTempFileForTarget backupPath "${targetPath}" backup || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
            backupManagedFileToPath "${targetPath}" "${backupPath}" 644 || {
                padmRemoveCleanupPath "${tmpPath}"
                padmRemoveCleanupPath "${backupPath}"
                return 1
            }
        fi
        commitGeneratedFile "${tmpPath}" "${targetPath}" 644 || { padmRemoveCleanupPath "${tmpPath}"; [[ -n "${backupPath}" ]] && padmRemoveCleanupPath "${backupPath}"; return 1; }
        if ! nginx -t >"$(subscriptionWireGuardNginxTestLog)" 2>&1; then
            if [[ -n "${backupPath}" && -f "${backupPath}" ]]; then
                commitGeneratedFile "${backupPath}" "${targetPath}" 644 || padmForgetCleanupPath "${backupPath}"
            else
                removeManagedFileIfPresent "${targetPath}" || return 1
            fi
            return 1
        fi
        [[ -n "${backupPath}" ]] && padmRemoveCleanupPath "${backupPath}"
        return 0
    else
        commitGeneratedFile "${tmpPath}" "${targetPath}" 644 || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    fi
}

subscriptionWireGuardInstallControlPlane() {
    local previousState=$1
    local roleLabel=$2
    local nginxTarget
    local nginxDropInTarget
    local nginxBackupDir=
    local nginxWasRunning=false
    local previousServiceActions

    nginxTarget=$(subscriptionWireGuardNginxConfigFile) || {
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx 控制面配置路径异常" || return 1
        errorCard "WireGuard Nginx 控制面配置路径异常"
        return 1
    }
    nginxDropInTarget=$(subscriptionWireGuardNginxSystemdDropInFile) || {
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx systemd 配置路径异常" || return 1
        errorCard "WireGuard Nginx systemd 配置路径异常"
        return 1
    }
    checkLogBackupCreate nginxBackupDir "${nginxTarget}" "${nginxDropInTarget}" || {
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx 控制面配置备份失败" || return 1
        errorCard "WireGuard Nginx 控制面配置备份失败"
        return 1
    }
    nginxRunning && nginxWasRunning=true
    previousServiceActions="${SERVICE_ACTIONS:-}"
    refreshSubscriptionWireGuardNginxControl || {
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx 控制面配置失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "WireGuard Nginx 控制面配置失败"
        return 1
    }
    serviceQueueApply || {
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx 控制面重载失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "WireGuard Nginx 控制面重载失败"
        return 1
    }
    installSubscriptionControlService || {
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "${roleLabel}控制服务安装失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "${roleLabel}控制服务安装失败"
        return 1
    }
    padmRemoveCleanupPath "${nginxBackupDir}"
}

subscriptionWireGuardControlUrl() {
    local source=$1
    local endpoint=$2
    jq -er --arg endpoint "${endpoint}" 'select(.transport == "wireguard") | "http://" + .host + ":" + (.port | tostring) + "/s/control/" + $endpoint' <<<"${source}"
}

subscriptionWireGuardCredentialEncode() {
    local kind=$1
    local payload=$2
    printf '%s' "padmwg1:"
    jq -c --arg kind "${kind}" '. + {version:1, kind:$kind}' <<<"${payload}" | subscriptionWireGuardBase64UrlEncode
}

subscriptionWireGuardCredentialDecode() {
    local credential=$1
    local payload
    local kind
    ((${#credential} <= 4096)) || return 1
    [[ "${credential}" == padmwg1:* ]] || return 1
    payload=${credential#padmwg1:}
    [[ -n "${payload}" && "${payload}" =~ ^[A-Za-z0-9_-]+$ ]] || return 1
    payload=$(subscriptionWireGuardBase64UrlDecode "${payload}") || return 1
    payload=$(jq -e -cs 'select(length == 1 and (.[0] | type) == "object") | .[0]' <<<"${payload}") || return 1
    kind=$(jq -r '.kind' <<<"${payload}")
    case "${kind}" in
    main)
        subscriptionWireGuardValidateMainCredentialJson "${payload}" || return 1
        ;;
    controlled)
        subscriptionWireGuardValidateControlledCredentialJson "${payload}" || return 1
        ;;
    invite)
        subscriptionWireGuardValidateInviteCredentialJson "${payload}" || return 1
        ;;
    receipt)
        subscriptionWireGuardValidateReceiptCredentialJson "${payload}" || return 1
        ;;
    *)
        return 1
        ;;
    esac
    printf '%s\n' "${payload}"
}

subscriptionWireGuardReadCredential() {
    local expectedKind=$1
    local label=$2
    local outputVar=$3
    local __padmCredential=
    local __padmCredentialJson=
    printf -v "${outputVar}" '%s' ""
    while true; do
        subscriptionWireGuardReadSecret __padmCredential "请粘贴${label}[回车取消]:" || return 1
        [[ -n "${__padmCredential}" ]] || return 1
        if ! __padmCredentialJson=$(subscriptionWireGuardCredentialDecode "${__padmCredential}" 2>/dev/null); then
            errorCard "${label}无效，请复制完整内容后重试"
            continue
        fi
        if ! jq -e --arg kind "${expectedKind}" '.kind == $kind' <<<"${__padmCredentialJson}" >/dev/null 2>&1; then
            errorCard "请粘贴${label}"
            continue
        fi
        printf -v "${outputVar}" '%s' "${__padmCredentialJson}"
        return 0
    done
}

subscriptionWireGuardActiveSourcesFromGroupsState() {
    local groupsState=$1
    jq -c '[.sources[]?]' <<<"${groupsState}"
}

subscriptionWireGuardCleanPendingInvitesJson() {
    local state=$1
    local groupsState=$2
    local now=$3
    jq -c --argjson now "${now}" --argjson groupsState "${groupsState}" '
      . as $state |
      ($state.peers // []) as $peers |
      ($groupsState.sources // []) as $sources |
      [($state.pending_invites // [])[] as $invite |
        ($invite.address | split("/")[0]) as $host |
        (first($peers[]? | select(.id == $invite.alias)) // null) as $peerById |
        (first($peers[]? | select((.address | split("/")[0]) == $host)) // null) as $peerByAddress |
        (first($sources[]? | select(.id == $invite.alias)) // null) as $sourceById |
        (first($sources[]? | select(.host == $host)) // null) as $sourceByAddress |
        ($peerById != null and (($peerById.address | split("/")[0]) == $host)) as $peerSame |
        ($sourceById != null and $sourceById.role != "main" and $sourceById.host == $host) as $sourceSame |
        ($peerById != null and ($peerSame | not)) as $peerIdConflict |
        ($peerByAddress != null and $peerByAddress.id != $invite.alias) as $peerAddressConflict |
        ($sourceById != null and ($sourceSame | not)) as $sourceIdConflict |
        ($sourceByAddress != null and $sourceByAddress.id != $invite.alias) as $sourceAddressConflict |
        ($peerSame and $sourceSame and
          (($sourceById.transport // $sourceById.scheme // "") == "wireguard") and
          (($sourceById.control_token // "") | length > 0)) as $complete |
        select(($peerIdConflict or $peerAddressConflict or $sourceIdConflict or $sourceAddressConflict or $complete) | not) |
        select(($invite.expires_at > $now) or $peerSame or $sourceSame) |
        $invite
      ]
    ' <<<"${state}"
}

subscriptionWireGuardPersistCleanPendingInvites() {
    local stateVar=$1
    local groupsVar=$2
    local now=$3
    local __padmState __padmGroupsState __padmCurrentPending __padmCleanPending
    __padmState=${!stateVar}
    __padmGroupsState=${!groupsVar}
    __padmCurrentPending=$(jq -c '.pending_invites // []' <<<"${__padmState}") || return 1
    __padmCleanPending=$(subscriptionWireGuardCleanPendingInvitesJson "${__padmState}" "${__padmGroupsState}" "${now}") || return 1
    if [[ "${__padmCleanPending}" != "${__padmCurrentPending}" ]]; then
        subscriptionWireGuardWriteState --argjson pendingInvites "${__padmCleanPending}" '.pending_invites = $pendingInvites' || return 1
        __padmState=$(jq -c --argjson pendingInvites "${__padmCleanPending}" '.pending_invites = $pendingInvites' <<<"${__padmState}") || return 1
        printf -v "${stateVar}" '%s' "${__padmState}"
    fi
}

subscriptionWireGuardAllocateInviteAddress() {
    local state=$1
    local groupsState=$2
    local pendingInvites=$3
    local rows network networkHost networkValue prefix host suffix
    local -a addresses=()
    local -A occupied=()
    rows=$(jq -er --argjson groupsState "${groupsState}" --argjson pendingInvites "${pendingInvites}" '
      .network,
      ((.address, .peers[]?.address, $pendingInvites[]?.address) | split("/")[0]),
      ($groupsState.sources[]? | select(.role != "main") | .host)
    ' <<<"${state}") || return 1
    mapfile -t addresses <<<"${rows}"
    network=${addresses[0]}
    [[ "${network#*/}" == "24" ]] || return 1
    networkHost=${network%/*}
    networkValue=$(subscriptionWireGuardIPv4HostValue "${networkHost}") || return 1
    ((networkValue % 256 == 0)) || return 1
    prefix=${networkHost%.*}
    for host in "${addresses[@]:1}"; do
        if subscriptionWireGuardValidIPv4Host "${host}"; then
            occupied["${host}"]=1
        fi
    done
    for ((suffix = 2; suffix <= 254; suffix++)); do
        host="${prefix}.${suffix}"
        if [[ -z "${occupied[${host}]+x}" ]]; then
            printf '%s/24\n' "${host}"
            return 0
        fi
    done
    return 1
}

subscriptionWireGuardCreateInviteUnlocked() {
    local alias=$1
    local outputVar=$2
    local state groupsState now currentPending cleanPending address inviteId expiresAt payload __padmInviteCredential attempt
    subscriptionWireGuardValidAlias "${alias}" || { errorCard "被控别名无效" "别名只能包含 1 到 64 个英文、数字、短横线或下划线"; return 1; }
    [[ "${alias,,}" != "main" ]] || { errorCard "main 是保留源 ID，不能作为被控服务器别名"; return 1; }
    subscriptionWireGuardReadPreviousStateAndGroups state groupsState "WireGuard 状态读取失败" "订阅组状态读取失败" || return 1
    [[ "$(jq -r '.role' <<<"${state}")" == "main" ]] || { errorCard "只有主控可以创建被控邀请"; return 1; }
    now=$(subscriptionWireGuardNow) || return 1
    subscriptionWireGuardValidExpiry "${now}" || return 1
    currentPending=$(jq -c '.pending_invites // []' <<<"${state}") || return 1
    cleanPending=$(subscriptionWireGuardCleanPendingInvitesJson "${state}" "${groupsState}" "${now}") || return 1
    state=$(jq -c --argjson pendingInvites "${cleanPending}" '.pending_invites = $pendingInvites' <<<"${state}") || return 1
    if jq -e --arg alias "${alias}" --argjson groupsState "${groupsState}" '
      any(.peers[]?; .id == $alias) or any(.pending_invites[]?; .alias == $alias) or
      any($groupsState.sources[]?; .id == $alias)
    ' <<<"${state}" >/dev/null 2>&1; then
        [[ "${cleanPending}" == "${currentPending}" ]] || subscriptionWireGuardWriteState --argjson pendingInvites "${cleanPending}" '.pending_invites = $pendingInvites' || return 1
        errorCard "被控别名已被 Peer、服务器源或待完成邀请占用"
        return 1
    fi
    address=$(subscriptionWireGuardAllocateInviteAddress "${state}" "${groupsState}" "${cleanPending}") || {
        if [[ "${cleanPending}" != "${currentPending}" ]]; then
            subscriptionWireGuardWriteState --argjson pendingInvites "${cleanPending}" '.pending_invites = $pendingInvites' || return 1
        fi
        [[ "$(jq -r '.network | split("/")[1]' <<<"${state}")" == "24" ]] && errorCard "WireGuard 邀请地址池已耗尽" || errorCard "当前 WireGuard 网络不是受支持的 /24" "请修正主控 WireGuard 网络后重试"
        return 1
    }
    inviteId=
    for ((attempt = 0; attempt < 5; attempt++)); do
        inviteId=$(subscriptionWireGuardRandomInviteId) || return 1
        jq -e --arg inviteId "${inviteId}" 'any(.[]?; .invite_id == $inviteId)' <<<"${cleanPending}" >/dev/null 2>&1 || break
        inviteId=
    done
    subscriptionWireGuardValidInviteId "${inviteId}" || return 1
    expiresAt=$((10#${now} + 86400))
    payload=$(jq -c \
      --arg inviteId "${inviteId}" \
      --arg alias "${alias}" \
      --arg address "${address}" \
      --argjson expiresAt "${expiresAt}" \
      '{version:1, kind:"invite", invite_id:$inviteId, alias:$alias, address:$address, network:.network, main_address:.address, endpoint_host:.endpoint_host, listen_port:.listen_port, main_public_key:.public_key, expires_at:$expiresAt}' <<<"${state}") || return 1
    subscriptionWireGuardValidateInviteCredentialJson "${payload}" || return 1
    __padmInviteCredential=$(subscriptionWireGuardCredentialEncode invite "${payload}") || return 1
    cleanPending=$(jq -c --arg inviteId "${inviteId}" --arg alias "${alias}" --arg address "${address}" --argjson expiresAt "${expiresAt}" '. + [{invite_id:$inviteId, alias:$alias, address:$address, expires_at:$expiresAt}]' <<<"${cleanPending}") || return 1
    subscriptionWireGuardWriteState --argjson pendingInvites "${cleanPending}" '.pending_invites = $pendingInvites' || { errorCard "待完成邀请写入失败"; return 1; }
    printf -v "${outputVar}" '%s' "${__padmInviteCredential}"
}

subscriptionWireGuardCreateInvite() {
    subscriptionGroupsWithLock subscriptionWireGuardCreateInviteUnlocked "$@"
}

subscriptionWireGuardListPendingInvitesUnlocked() {
    local state groupsState now invite alias address expiresAt inviteId status result='[]'
    local includeInviteId=${1:-false}
    subscriptionWireGuardReadPreviousStateAndGroups state groupsState "WireGuard 状态读取失败" "订阅组状态读取失败" || return 1
    [[ "$(jq -r '.role' <<<"${state}")" == "main" ]] || return 1
    now=$(subscriptionWireGuardNow) || return 1
    subscriptionWireGuardPersistCleanPendingInvites state groupsState "${now}" || return 1
    while IFS= read -r invite; do
        [[ -n "${invite}" ]] || continue
        alias=$(jq -r '.alias' <<<"${invite}") || return 1
        inviteId=$(jq -r '.invite_id' <<<"${invite}") || return 1
        address=$(jq -r '.address' <<<"${invite}") || return 1
        expiresAt=$(jq -r '.expires_at' <<<"${invite}") || return 1
        status=pending
        if jq -e --arg alias "${alias}" 'any(.peers[]?; .id == $alias)' <<<"${state}" >/dev/null 2>&1 ||
            subscriptionWireGuardActiveSourcesFromGroupsState "${groupsState}" | jq -e --arg alias "${alias}" 'any(.[]?; .id == $alias)' >/dev/null 2>&1; then
            status=incomplete
        fi
        result=$(jq -c --arg alias "${alias}" --arg address "${address}" --arg inviteId "${inviteId}" \
            --argjson expiresAt "${expiresAt}" --arg status "${status}" --argjson now "${now}" \
            --argjson includeInviteId "${includeInviteId}" \
            '. + [{alias:$alias,address:$address,expires_at:$expiresAt,remaining_seconds:($expiresAt-$now),status:$status} |
              if $includeInviteId then .invite_id = $inviteId else . end]' <<<"${result}") || return 1
    done < <(jq -c '.pending_invites[]?' <<<"${state}")
    printf '%s\n' "${result}"
}

subscriptionWireGuardListPendingInvites() {
    subscriptionGroupsWithLock subscriptionWireGuardListPendingInvitesUnlocked "$@"
}

subscriptionWireGuardCancelInviteUnlocked() {
    local alias=$1
    local expectedInviteId=${2:-}
    local previousState previousGroupsState now currentPending cleanPending invite currentInviteId peerExists=false sourceExists=false workingPending
    local source=
    local originalUsers=
    subscriptionWireGuardValidAlias "${alias}" || return 1
    subscriptionWireGuardReadPreviousStateAndGroups previousState previousGroupsState "WireGuard 状态读取失败" "订阅组状态读取失败" || return 1
    [[ "$(jq -r '.role' <<<"${previousState}")" == "main" ]] || return 1
    now=$(subscriptionWireGuardNow) || return 1
    currentPending=$(jq -c '.pending_invites // []' <<<"${previousState}") || return 1
    if [[ -n "${expectedInviteId}" ]]; then
        currentInviteId=$(jq -r --arg alias "${alias}" \
            'first(.pending_invites[]? | select(.alias == $alias)).invite_id // empty' <<<"${previousState}") || return 1
        [[ "${currentInviteId}" == "${expectedInviteId}" ]] || {
            errorCard "待完成邀请已变化，请刷新后重试"
            return 1
        }
    fi
    cleanPending=$(subscriptionWireGuardCleanPendingInvitesJson "${previousState}" "${previousGroupsState}" "${now}") || return 1
    invite=$(jq -c --arg alias "${alias}" 'first(.[]? | select(.alias == $alias)) // empty' <<<"${cleanPending}") || return 1
    if [[ -z "${invite}" ]]; then
        [[ "${cleanPending}" == "${currentPending}" ]] || subscriptionWireGuardWriteState --argjson pendingInvites "${cleanPending}" '.pending_invites = $pendingInvites' || return 1
        errorCard "未找到该待完成邀请" "邀请可能已过期、已取消或已完成"
        return 1
    fi
    jq -e --arg alias "${alias}" 'any(.peers[]?; .id == $alias)' <<<"${previousState}" >/dev/null 2>&1 && peerExists=true
    subscriptionWireGuardActiveSourcesFromGroupsState "${previousGroupsState}" | jq -e --arg alias "${alias}" 'any(.[]?; .id == $alias)' >/dev/null 2>&1 && sourceExists=true
    workingPending=$(jq -c --arg alias "${alias}" '[.[]? | select(.alias != $alias)]' <<<"${cleanPending}") || return 1
    if [[ "${sourceExists}" == "true" ]] && ! subscriptionSourceRemovalAllowed "${alias}"; then
        errorCard "被控服务器仍被用户订阅引用，无法取消" "请先移除该来源的用户范围引用"
        return 1
    fi
    if [[ "${peerExists}" != "true" && "${sourceExists}" != "true" ]]; then
        subscriptionWireGuardWriteState --argjson pendingInvites "${workingPending}" '.pending_invites = $pendingInvites' || return 1
        return 0
    fi
    if [[ "${sourceExists}" == "true" ]]; then
        source=$(jq -ce --arg alias "${alias}" 'first(.sources[]? | select(.id == $alias and .role != "main"))' <<<"${previousGroupsState}") || return 1
        if ! subscriptionRemoteDrainSource "${source}" originalUsers; then
            errorCard "${SUBSCRIPTION_REMOTE_SOURCE_ERROR:-被控服务器远端用户清理失败}" "邀请、服务器源和 WireGuard Peer 均未修改"
            return 1
        fi
    fi
    if ! subscriptionWireGuardWriteState --arg alias "${alias}" --argjson pendingInvites "${cleanPending}" '.pending_invites = $pendingInvites | .peers = [.peers[]? | select(.id != $alias)]'; then
        if [[ -n "${source}" ]] && ! subscriptionRemoteRestoreSourceUsersIfEnabled "${source}" "${originalUsers}"; then
            errorCard "待完成邀请取消失败，且${SUBSCRIPTION_REMOTE_SOURCE_ERROR:-远端用户恢复失败}"
        fi
        return 1
    fi
    if [[ "${peerExists}" == "true" ]] && ! applySubscriptionWireGuardService; then
        subscriptionWireGuardRestoreSourceMutationOrReport "${previousState}" "${previousGroupsState}" "${source}" "${originalUsers}" "待完成邀请取消失败" || true
        return 1
    fi
    if [[ "${sourceExists}" == "true" ]] && ! removeSubscriptionSourceState "${alias}"; then
        subscriptionWireGuardRestoreSourceMutationOrReport "${previousState}" "${previousGroupsState}" "${source}" "${originalUsers}" "待完成邀请取消失败" || true
        return 1
    fi
    if ! subscriptionWireGuardWriteState --argjson pendingInvites "${workingPending}" '.pending_invites = $pendingInvites'; then
        subscriptionWireGuardRestoreSourceMutationOrReport "${previousState}" "${previousGroupsState}" "${source}" "${originalUsers}" "待完成邀请取消失败" || true
        return 1
    fi
}

subscriptionWireGuardCancelInvite() {
    subscriptionGroupsWithLock subscriptionWireGuardCancelInviteUnlocked "$@"
}

subscriptionWireGuardInviteMatchesControlledState() {
    local state=$1
    local credentialJson=$2
    local endpoint
    endpoint="$(jq -r '.endpoint_host' <<<"${credentialJson}"):$(jq -r '.listen_port' <<<"${credentialJson}")"
    jq -e \
      --arg inviteId "$(jq -r '.invite_id' <<<"${credentialJson}")" \
      --arg address "$(jq -r '.address' <<<"${credentialJson}")" \
      --arg network "$(jq -r '.network' <<<"${credentialJson}")" \
      --arg mainAddress "$(jq -r '.main_address' <<<"${credentialJson}")" \
      --arg mainPublicKey "$(jq -r '.main_public_key' <<<"${credentialJson}")" \
      --arg endpoint "${endpoint}" '
      .role == "controlled" and .join_invite_id == $inviteId and
      .address == $address and .network == $network and
      (.peers | length) == 1 and
      (.peers[0].id == "main" and .peers[0].address == $mainAddress and .peers[0].public_key == $mainPublicKey and .peers[0].endpoint == $endpoint and .peers[0].enabled == true)
    ' <<<"${state}" >/dev/null 2>&1
}

subscriptionWireGuardJoinInviteUnlocked() {
    local credentialJson=$1
    local expectedState=$2
    local publicKey=$3
    local currentState expiresAt endpoint controlPort localGroupsState=
    currentState=$(subscriptionWireGuardReadState) || return 1
    [[ "${currentState}" == "${expectedState}" ]] || { errorCard "WireGuard 状态已变化" "请重新执行接入主控"; return 1; }
    expiresAt=$(jq -r '.expires_at' <<<"${credentialJson}") || return 1
    ((10#$(subscriptionWireGuardNow) < 10#${expiresAt})) || { errorCard "被控邀请已过期" "请先校准系统时间或让主控重建邀请"; return 1; }
    endpoint="$(jq -r '.endpoint_host' <<<"${credentialJson}"):$(jq -r '.listen_port' <<<"${credentialJson}")"
    controlPort=$(subscriptionWireGuardDefaultControlPort)
    if [[ "$(jq -r '.role' <<<"${currentState}")" == "uninitialized" ]]; then
        subscriptionControlledTransitionPreflight || return 1
        localGroupsState=$(subscriptionGroupsStateRead -c '.') || return 1
    fi
    subscriptionWireGuardWriteState \
      --arg inviteId "$(jq -r '.invite_id' <<<"${credentialJson}")" \
      --arg address "$(jq -r '.address' <<<"${credentialJson}")" \
      --arg network "$(jq -r '.network' <<<"${credentialJson}")" \
      --arg publicKey "${publicKey}" \
      --arg mainAddress "$(jq -r '.main_address' <<<"${credentialJson}")" \
      --arg mainPublicKey "$(jq -r '.main_public_key' <<<"${credentialJson}")" \
      --arg endpoint "${endpoint}" \
      --argjson controlPort "${controlPort}" '
      .enabled = true | .role = "controlled" | .address = $address | .network = $network |
      .endpoint_host = "" | .public_key = $publicKey | .control_port = $controlPort |
      .join_invite_id = $inviteId |
      .peers = [{id:"main", name:"主控", address:$mainAddress, public_key:$mainPublicKey, endpoint:$endpoint, enabled:true}]
    ' || { errorCard "WireGuard 被控状态写入失败"; return 1; }
    if ! applySubscriptionWireGuardService; then
        subscriptionWireGuardRestoreStateOrReport "${expectedState}" "WireGuard 被控服务启动失败" || return 1
        errorCard "WireGuard 被控服务启动失败"
        return 1
    fi
    if ! subscriptionWireGuardWaitForAddress "$(jq -r '.address' <<<"${credentialJson}")"; then
        subscriptionWireGuardRestoreStateOrReport "${expectedState}" "WireGuard 被控地址就绪失败" || return 1
        errorCard "WireGuard 被控地址就绪失败"
        return 1
    fi
    if [[ ! -f "$(subscriptionWireGuardStateFile)" || ! -f "$(subscriptionWireGuardConfigFile)" ]]; then
        subscriptionWireGuardRestoreStateOrReport "${expectedState}" "WireGuard 被控配置未落地" || return 1
        errorCard "WireGuard 被控配置未落地"
        return 1
    fi
    if [[ -n "${localGroupsState}" ]] &&
        ! subscriptionActiveGroupWrite '.user_groups |= map(.control_managed = false)'; then
        subscriptionWireGuardRestoreStateAndGroupsOrReport "${expectedState}" "${localGroupsState}" "本机分享账号归属记录失败" || return 1
        errorCard "本机分享账号归属记录失败，已取消接入"
        return 1
    fi
    if ! subscriptionWireGuardInstallControlPlane "${expectedState}" "被控"; then
        if [[ -n "${localGroupsState}" ]] &&
            ! subscriptionWireGuardRestoreGroupsState "${localGroupsState}"; then
            subscriptionWireGuardReportRestoreFailure "接入主控失败"
        fi
        return 1
    fi
}

subscriptionWireGuardJoinInvite() {
    local credentialJson=$1
    local replaceConfirmed=${2:-false}
    local expectedState role existingInviteId expiresAt publicKey
    subscriptionWireGuardValidateInviteCredentialJson "${credentialJson}" || { errorCard "被控邀请字段不完整或格式无效"; return 1; }
    expiresAt=$(jq -r '.expires_at' <<<"${credentialJson}") || return 1
    ((10#$(subscriptionWireGuardNow) < 10#${expiresAt})) || { errorCard "被控邀请已过期" "请先校准系统时间或让主控重建邀请"; return 1; }
    expectedState=$(subscriptionWireGuardReadState) || { errorCard "WireGuard 状态读取失败"; return 1; }
    role=$(jq -r '.role' <<<"${expectedState}") || return 1
    [[ "${role}" != "main" ]] || { errorCard "当前机器已初始化为主控" "第一版只支持星型拓扑，主控不能再作为被控"; return 1; }
    if [[ "${role}" == "uninitialized" ]]; then
        subscriptionControlledTransitionPreflight || return 1
    else
        existingInviteId=$(jq -r '.join_invite_id // empty' <<<"${expectedState}") || return 1
        if [[ -n "${existingInviteId}" && "${existingInviteId}" == "$(jq -r '.invite_id' <<<"${credentialJson}")" ]]; then
            subscriptionWireGuardInviteMatchesControlledState "${expectedState}" "${credentialJson}" || { errorCard "同一邀请的身份字段与当前状态不一致" "已拒绝覆盖现有接入"; return 1; }
        elif [[ "${replaceConfirmed}" != "true" ]]; then
            errorCard "当前被控已接入其他主控" "确认替换后才能导入新的邀请"
            return 1
        fi
    fi
    installSubscriptionWireGuardTools || { errorCard "WireGuard 安装失败"; return 1; }
    subscriptionWireGuardEnsureKeys || { errorCard "WireGuard 密钥生成失败"; return 1; }
    subscriptionControlEnsureToken || { errorCard "控制 Token 生成失败"; return 1; }
    publicKey=$(subscriptionWireGuardPublicKey) || { errorCard "WireGuard 公钥读取失败"; return 1; }
    subscriptionWireGuardValidPublicKeyValue "${publicKey}" || return 1
    subscriptionGroupsWithLock subscriptionWireGuardJoinInviteUnlocked "${credentialJson}" "${expectedState}" "${publicKey}"
}

subscriptionWireGuardJoinReceiptCredential() {
    local outputVar=$1
    local state inviteId publicKey controlPort token payload __padmReceiptCredential
    state=$(subscriptionWireGuardReadState) || return 1
    [[ "$(jq -r '.role' <<<"${state}")" == "controlled" ]] || return 1
    jq -e '(.peers | length) == 1 and .peers[0].id == "main" and .peers[0].enabled == true' <<<"${state}" >/dev/null 2>&1 || return 1
    inviteId=$(jq -r '.join_invite_id // empty' <<<"${state}") || return 1
    publicKey=$(jq -r '.public_key' <<<"${state}") || return 1
    controlPort=$(jq -r '.control_port' <<<"${state}") || return 1
    token=$(subscriptionControlToken) || return 1
    payload=$(jq -cn --arg inviteId "${inviteId}" --arg publicKey "${publicKey}" --argjson controlPort "${controlPort}" --arg token "${token}" '{invite_id:$inviteId,public_key:$publicKey,control_port:$controlPort,token:$token}') || return 1
    subscriptionWireGuardValidateReceiptCredentialJson "$(jq -c '. + {version:1,kind:"receipt"}' <<<"${payload}")" || return 1
    __padmReceiptCredential=$(subscriptionWireGuardCredentialEncode receipt "${payload}") || return 1
    printf -v "${outputVar}" '%s' "${__padmReceiptCredential}"
}

showSubscriptionWireGuardJoinReceipt() {
    local credential
    subscriptionWireGuardJoinReceiptCredential credential || { errorCard "当前状态没有可显示的接入回执"; return 1; }
    statusCard "被控接入回执" "接入回执：${credential}" "回执包含长期控制 Token，请只通过可信通道交给主控"
}

subscriptionWireGuardCompleteInviteUnlocked() {
    local receiptJson=$1
    local outputVar=$2
    local previousState previousGroupsState inviteId invite reservedAlias address host expiresAt publicKey controlPort token now cleanPending
    local peer source sources peerCount sourceCount otherSource peerOnlyAddress
    subscriptionWireGuardReadPreviousStateAndGroups previousState previousGroupsState "WireGuard 状态读取失败" "订阅组状态读取失败" || return 1
    [[ "$(jq -r '.role' <<<"${previousState}")" == "main" ]] || { errorCard "只有主控可以完成被控接入"; return 1; }
    inviteId=$(jq -r '.invite_id' <<<"${receiptJson}") || return 1
    invite=$(jq -c --arg inviteId "${inviteId}" 'first(.pending_invites[]? | select(.invite_id == $inviteId)) // empty' <<<"${previousState}") || return 1
    [[ -n "${invite}" ]] || { errorCard "接入回执未知、已取消或已消费"; return 1; }
    expiresAt=$(jq -r '.expires_at' <<<"${invite}") || return 1
    now=$(subscriptionWireGuardNow) || return 1
    ((10#${now} < 10#${expiresAt})) || { errorCard "待完成邀请已过期" "请取消该邀请并重新创建"; return 1; }
    cleanPending=$(subscriptionWireGuardCleanPendingInvitesJson "${previousState}" "${previousGroupsState}" "${now}") || return 1
    cleanPending=$(jq -c --arg inviteId "${inviteId}" '[.[]? | select(.invite_id != $inviteId)]' <<<"${cleanPending}") || return 1
    reservedAlias=$(jq -r '.alias' <<<"${invite}") || return 1
    address=$(jq -r '.address' <<<"${invite}") || return 1
    host=$(subscriptionWireGuardAddressHost "${address}")
    publicKey=$(jq -r '.public_key' <<<"${receiptJson}") || return 1
    controlPort=$(jq -r '.control_port' <<<"${receiptJson}") || return 1
    token=$(jq -r '.token' <<<"${receiptJson}") || return 1
    peerCount=$(jq -r --arg alias "${reservedAlias}" '[.peers[]? | select(.id == $alias)] | length' <<<"${previousState}") || return 1
    ((peerCount <= 1)) || return 1
    peer=$(jq -c --arg alias "${reservedAlias}" 'first(.peers[]? | select(.id == $alias)) // empty' <<<"${previousState}") || return 1
    if [[ -n "${peer}" ]]; then
        jq -e --arg address "${address}" --arg publicKey "${publicKey}" '.address == $address and .public_key == $publicKey and .endpoint == "" and .enabled == true' <<<"${peer}" >/dev/null 2>&1 || { errorCard "已有 Peer 与接入回执不一致"; return 1; }
    else
        subscriptionWireGuardPeerIdentityAvailable "${previousState}" "${reservedAlias}" "${address}" "${publicKey}" || { errorCard "WireGuard 被控地址或公钥与现有 Peer 冲突"; return 1; }
    fi
    sources=$(subscriptionWireGuardActiveSourcesFromGroupsState "${previousGroupsState}") || return 1
    sourceCount=$(jq -r --arg alias "${reservedAlias}" '[.[]? | select(.id == $alias)] | length' <<<"${sources}") || return 1
    ((sourceCount <= 1)) || return 1
    source=$(jq -c --arg alias "${reservedAlias}" 'first(.[]? | select(.id == $alias)) // empty' <<<"${sources}") || return 1
    otherSource=$(jq -c --arg alias "${reservedAlias}" --arg host "${host}" 'first(.[]? | select(.id != $alias and .host == $host)) // empty' <<<"${sources}") || return 1
    [[ -z "${otherSource}" ]] || { errorCard "预留地址已被其他服务器源占用"; return 1; }
    if [[ -n "${source}" ]]; then
        jq -e --arg host "${host}" --argjson port "${controlPort}" --arg token "${token}" '
          .role != "main" and (.transport // .scheme // "") == "wireguard" and
          .host == $host and .port == $port and (((.control_token // "") == "") or .control_token == $token)
        ' <<<"${source}" >/dev/null 2>&1 || { errorCard "已有服务器源或 Token 与接入回执不一致"; return 1; }
    fi
    peerOnlyAddress=$(jq -r '.address' <<<"${previousState}") || return 1
    subscriptionWireGuardIPv4CidrContains "${peerOnlyAddress}" "${address}" || peerOnlyAddress=
    if [[ -z "${peer}" ]]; then
        subscriptionWireGuardWriteState --arg id "${reservedAlias}" --arg address "${address}" --arg publicKey "${publicKey}" '.peers += [{id:$id,name:$id,address:$address,public_key:$publicKey,endpoint:"",enabled:true}]' || return 1
    fi
    if ! applySubscriptionWireGuardService "${peerOnlyAddress}"; then
        subscriptionWireGuardRestoreStateAndGroupsOrReport "${previousState}" "${previousGroupsState}" "WireGuard 被控服务器服务应用失败" "${peerOnlyAddress}" || return 1
        return 1
    fi
    if [[ -z "${source}" ]] && ! addSubscriptionSourceState "${reservedAlias}" "${reservedAlias}" "${host}" "${controlPort}"; then
        subscriptionWireGuardRestoreStateAndGroupsOrReport "${previousState}" "${previousGroupsState}" "订阅来源状态写入失败" "${peerOnlyAddress}" || return 1
        return 1
    fi
    if ! setSubscriptionSourceCredential "${reservedAlias}" "${host}" "${controlPort}" "${token}"; then
        subscriptionWireGuardRestoreStateAndGroupsOrReport "${previousState}" "${previousGroupsState}" "订阅来源凭据写入失败" "${peerOnlyAddress}" || return 1
        return 1
    fi
    if ! subscriptionWireGuardWriteState --argjson pendingInvites "${cleanPending}" '.pending_invites = $pendingInvites'; then
        subscriptionWireGuardRestoreStateAndGroupsOrReport "${previousState}" "${previousGroupsState}" "待完成邀请消费失败" "${peerOnlyAddress}" || return 1
        return 1
    fi
    printf -v "${outputVar}" '%s' "${reservedAlias}"
}

subscriptionWireGuardCompleteInvite() {
    local receiptJson=$1
    local outputVar=$2
    subscriptionWireGuardValidateReceiptCredentialJson "${receiptJson}" || { errorCard "接入回执字段不完整或格式无效"; return 1; }
    subscriptionGroupsWithLock subscriptionWireGuardCompleteInviteUnlocked "${receiptJson}" "${outputVar}"
}

initSubscriptionWireGuardMainApply() {
    local endpointHost=
    local listenPort
    local controlPort
    local address
    local publicKey
    local previousState
    local firewallOwned=false
    subscriptionWireGuardReadPreviousState previousState "WireGuard 状态读取失败" || return 1
    if [[ "$(jq -r '.role' <<<"${previousState}")" == "controlled" ]]; then
        errorCard "当前机器已初始化为被控" "第一版只支持星型拓扑，被控不能再作为主控"
        return 1
    fi
    installSubscriptionWireGuardTools || { errorCard "WireGuard 安装失败"; return 1; }
    subscriptionWireGuardEnsureKeys || { errorCard "WireGuard 密钥生成失败"; return 1; }
    listenPort=$(subscriptionWireGuardDefaultListenPort)
    controlPort=$(subscriptionWireGuardDefaultControlPort)
    address="10.77.0.1/24"
    autoRead wg_main_endpoint_host "请输入主控公网地址或域名[用于被控连接 WireGuard]:" endpointHost
    [[ -n "${endpointHost}" ]] || endpointHost=${currentHost:-}
    if ! subscriptionWireGuardValidEndpointHost "${endpointHost}"; then
        errorCard "主控接入地址无效" "请填写被控能访问到的主控公网 IP 或域名，不要包含协议、路径或空格"
        return 1
    fi
    publicKey=$(subscriptionWireGuardPublicKey) || {
        errorCard "WireGuard 公钥读取失败"
        return 1
    }
    subscriptionWireGuardValidPublicKeyValue "${publicKey}" || {
        errorCard "WireGuard 公钥无效"
        return 1
    }
    firewallOwned=$(jq -r '.firewall_owned == true' <<<"${previousState}") || return 1
    allowPort "${listenPort}" udp || {
        errorCard "WireGuard 公网监听端口开放失败"
        return 1
    }
    if [[ "${PADM_LAST_ALLOW_PORT_ADDED:-false}" == "true" ]]; then
        firewallOwned=true
    fi
    subscriptionWireGuardWriteState \
      --arg endpointHost "${endpointHost}" \
      --arg address "${address}" \
      --arg publicKey "${publicKey}" \
      --argjson listenPort "${listenPort}" \
      --argjson controlPort "${controlPort}" \
      --argjson firewallOwned "${firewallOwned}" \
      '.enabled = true | .role = "main" | .address = $address | .endpoint_host = $endpointHost | .public_key = $publicKey | .listen_port = $listenPort | .control_port = $controlPort | .firewall_owned = $firewallOwned' || {
        errorCard "WireGuard 主控状态写入失败"
        return 1
      }
    applySubscriptionWireGuardService || {
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard 主控服务启动失败" || return 1
        errorCard "WireGuard 主控服务启动失败"
        return 1
    }
    [[ -f "$(subscriptionWireGuardStateFile)" && -f "$(subscriptionWireGuardConfigFile)" ]] || {
        errorCard "WireGuard 主控配置未落地"
        return 1
    }
    subscriptionWireGuardWaitForAddress "${address}" || {
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard 主控地址就绪失败" || return 1
        errorCard "WireGuard 主控地址就绪失败"
        return 1
    }
    subscriptionWireGuardInstallControlPlane "${previousState}" "主控" || return 1
    successCard "WireGuard 主控已初始化" "接口：$(subscriptionWireGuardInterface)" "内网地址：${address}" "监听端口：${listenPort}/udp" "控制服务已通过 WireGuard 内网启用"
}

initSubscriptionWireGuardMain() {
    padmRunPortAllowTransaction initSubscriptionWireGuardMainApply "$@"
}

showSubscriptionWireGuardMainCredential() {
    local state
    local payload
    local credentialJson
    state=$(subscriptionWireGuardReadState)
    if [[ "$(jq -r '.role' <<<"${state}")" != "main" ]]; then
        errorCard "本机还不是主控" "请先初始化本机为主控"
        return 1
    fi
    payload=$(jq -n \
      --arg endpointHost "$(jq -r '.endpoint_host' <<<"${state}")" \
      --argjson listenPort "$(jq -r '.listen_port' <<<"${state}")" \
      --arg network "$(jq -r '.network' <<<"${state}")" \
      --arg address "$(jq -r '.address' <<<"${state}")" \
      --arg publicKey "$(jq -r '.public_key' <<<"${state}")" \
      '{endpoint_host:$endpointHost, listen_port:$listenPort, network:$network, address:$address, public_key:$publicKey}') || {
        errorCard "主控状态读取失败"
        return 1
      }
    credentialJson=$(jq -c '. + {version:1, kind:"main"}' <<<"${payload}") || {
        errorCard "主控状态读取失败"
        return 1
    }
    subscriptionWireGuardValidateMainCredentialJson "${credentialJson}" || {
        errorCard "主控状态不完整，无法导出接入凭据" "请先修复/重启 WireGuard 控制面"
        return 1
    }
    statusCard "本机主控接入凭据" "主控接入凭据：$(subscriptionWireGuardCredentialEncode main "${payload}")" "用途：维护已有被控连接；首次接入请创建邀请" "凭据只包含 WireGuard 入网信息，不包含公网订阅地址"
}

subscriptionWireGuardImportMainCredentialJsonUnlocked() {
    local credentialJson=$1
    local expectedState=$2
    local endpoint
    local currentState
    currentState=$(subscriptionWireGuardReadState) || return 1
    [[ "${currentState}" == "${expectedState}" ]] || { errorCard "WireGuard 状态已变化" "请重新导入主控凭据"; return 1; }
    if [[ "$(jq -r '.role' <<<"${currentState}")" != "controlled" ]]; then
        errorCard "当前机器不是被控" "请先使用主控邀请完成接入"
        return 1
    fi
    endpoint="$(jq -r '.endpoint_host' <<<"${credentialJson}"):$(jq -r '.listen_port' <<<"${credentialJson}")"
    subscriptionWireGuardWriteState \
      --arg network "$(jq -r '.network' <<<"${credentialJson}")" \
      --arg mainAddress "$(jq -r '.address' <<<"${credentialJson}")" \
      --arg mainPublicKey "$(jq -r '.public_key' <<<"${credentialJson}")" \
      --arg endpoint "${endpoint}" \
      '.network = $network | .peers = [{id:"main", name:"主控", address:$mainAddress, public_key:$mainPublicKey, endpoint:$endpoint, enabled:true}] | del(.join_invite_id)' || {
        errorCard "主控接入状态写入失败"
        return 1
      }
    applySubscriptionWireGuardService || {
        subscriptionWireGuardRestoreStateOrReport "${expectedState}" "WireGuard 主控接入服务启动失败" || return 1
        errorCard "WireGuard 主控接入服务启动失败"
        return 1
    }
}

subscriptionWireGuardImportMainCredentialJson() {
    local credentialJson=$1
    local expectedState
    subscriptionWireGuardValidateMainCredentialJson "${credentialJson}" || { errorCard "主控接入凭据字段不完整或格式无效"; return 1; }
    expectedState=$(subscriptionWireGuardReadState) || { errorCard "当前 WireGuard 状态读取失败"; return 1; }
    subscriptionGroupsWithLock subscriptionWireGuardImportMainCredentialJsonUnlocked "${credentialJson}" "${expectedState}"
}

importSubscriptionWireGuardMainCredential() {
    local credentialJson
    local endpoint
    subscriptionWireGuardReadCredential main "主控接入凭据" credentialJson || return 1
    subscriptionWireGuardImportMainCredentialJson "${credentialJson}" || return 1
    endpoint="$(jq -r '.endpoint_host' <<<"${credentialJson}"):$(jq -r '.listen_port' <<<"${credentialJson}")"
    successCard "主控接入凭据已导入" "主控端点：${endpoint}" "如身份信息发生变化，请在主控更新这个已有被控连接"
}

showSubscriptionWireGuardControlledCredential() {
    local state
    local payload
    local credentialJson
    local token
    state=$(subscriptionWireGuardReadState)
    if [[ "$(jq -r '.role' <<<"${state}")" != "controlled" ]]; then
        errorCard "本机还不是被控" "请先使用主控邀请完成接入"
        return 1
    fi
    subscriptionControlEnsureToken || {
        errorCard "控制 Token 生成失败"
        return 1
    }
    token=$(subscriptionControlToken)
    payload=$(jq -n \
      --arg address "$(jq -r '.address' <<<"${state}")" \
      --arg publicKey "$(jq -r '.public_key' <<<"${state}")" \
      --argjson controlPort "$(jq -r '.control_port' <<<"${state}")" \
      --arg token "${token}" \
      '{address:$address, public_key:$publicKey, control_port:$controlPort, token:$token}') || {
        errorCard "被控状态读取失败"
        return 1
      }
    credentialJson=$(jq -c '. + {version:1, kind:"controlled"}' <<<"${payload}") || {
        errorCard "被控状态读取失败"
        return 1
    }
    subscriptionWireGuardValidateControlledCredentialJson "${credentialJson}" || {
        errorCard "被控状态不完整，无法导出接入凭据" "请先修复/重启 WireGuard 控制面"
        return 1
    }
    statusCard "本机被控接入凭据" "被控接入凭据：$(subscriptionWireGuardCredentialEncode controlled "${payload}")" "用途：在主控更新已有被控连接；首次接入请使用回执" "控制接口只通过 WireGuard 内网访问" "无需安装公网订阅服务"
}

subscriptionWireGuardUpdatePeerFromCredentialUnlocked() {
    local id=$1
    local credentialJson=$2
    local address
    local publicKey
    local previousState
    [[ -n "${id}" ]] || return 1
    [[ "$(jq -r '.kind' <<<"${credentialJson}")" == "controlled" ]] || return 1
    subscriptionWireGuardValidateControlledCredentialJson "${credentialJson}" || return 1
    address=$(jq -r '.address' <<<"${credentialJson}")
    publicKey=$(jq -r '.public_key' <<<"${credentialJson}")
    previousState=$(subscriptionWireGuardReadState) || return 1
    subscriptionWireGuardPeerIdentityAvailable "${previousState}" "${id}" "${address}" "${publicKey}" || return 1
    subscriptionWireGuardWriteState \
      --arg id "${id}" \
      --arg address "${address}" \
      --arg publicKey "${publicKey}" \
      'if any(.peers[]?; .id == $id) then
         .peers |= map(if .id == $id then .address = $address | .public_key = $publicKey | .enabled = true else . end)
       else
         .peers += [{id:$id, name:$id, address:$address, public_key:$publicKey, endpoint:"", enabled:true}]
       end'
}

subscriptionWireGuardPeerSnapshotMatches() {
    local state=$1
    local id=$2
    local expected=${3:-}
    [[ -n "${expected}" ]] || return 0
    jq -e --arg id "${id}" --argjson expected "${expected}" '
      def snapshot: {id,address,public_key};
      ($expected == null or ($expected | type == "object" and
        all(["id","address","public_key"][]; . as $key | $expected[$key] | type == "string" and length > 0))) and
      ((first(.peers[]? | select(.id == $id) | snapshot) // null) ==
        (if $expected == null then null else $expected | snapshot end))
    ' <<<"${state}" >/dev/null 2>&1
}

subscriptionWireGuardUpdatePeerAndCredentialUnlocked() {
    local id=$1
    local credentialJson=$2
    local expectedSource=${3:-}
    local expectedPeer=${4:-}
    local source
    local address host controlPort token previousState previousGroupsState
    [[ -n "${id}" ]] || return 1
    subscriptionWireGuardValidateControlledCredentialJson "${credentialJson}" || return 1
    address=$(jq -r '.address' <<<"${credentialJson}") || return 1
    host=$(subscriptionWireGuardAddressHost "${address}")
    controlPort=$(jq -r '.control_port' <<<"${credentialJson}") || return 1
    token=$(jq -r '.token' <<<"${credentialJson}") || return 1
    subscriptionWireGuardReadPreviousStateAndGroups previousState previousGroupsState "WireGuard 状态读取失败" "订阅组状态读取失败" || return 1
    if ! subscriptionSourceExists "${id}" || subscriptionSourceIsMain "${id}"; then
        errorCard "被控服务器源已变化，请刷新后重试"
        return 1
    fi
    source=$(subscriptionActiveGroupRead -ce --arg id "${id}" 'first(.sources[]? | select(.id == $id and .role != "main"))') || return 1
    if ! subscriptionSourceSnapshotMatches "${source}" "${expectedSource}" ||
        ! subscriptionWireGuardPeerSnapshotMatches "${previousState}" "${id}" "${expectedPeer}"; then
        errorCard "被控服务器源已变化，请刷新后重试"
        return 1
    fi
    subscriptionWireGuardUpdatePeerFromCredentialUnlocked "${id}" "${credentialJson}" || return 1
    if ! applySubscriptionWireGuardService; then
        subscriptionWireGuardRestoreStateAndGroupsOrReport "${previousState}" "${previousGroupsState}" "被控服务器 Peer 应用失败" || return 1
        return 1
    fi
    if ! setSubscriptionSourceCredential "${id}" "${host}" "${controlPort}" "${token}"; then
        subscriptionWireGuardRestoreStateAndGroupsOrReport "${previousState}" "${previousGroupsState}" "被控服务器凭据更新失败" || return 1
        return 1
    fi
    if ! subscriptionWireGuardWriteState --arg id "${id}" --arg host "${host}" '
      if has("pending_invites") then
        .pending_invites = [.pending_invites[]? | select(.alias != $id and (.address | split("/")[0]) != $host)]
      else . end
    '; then
        subscriptionWireGuardRestoreStateAndGroupsOrReport "${previousState}" "${previousGroupsState}" "待完成邀请清理失败" || return 1
        return 1
    fi
}

subscriptionWireGuardUpdatePeerAndCredential() {
    subscriptionGroupsWithLock subscriptionWireGuardUpdatePeerAndCredentialUnlocked "$@"
}

SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ACTIVE=false
SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_STATE=
SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_SOURCES='[]'
SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR=

subscriptionWireGuardResetGroupsTransition() {
    SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ACTIVE=false
    SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_STATE=
    SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_SOURCES='[]'
    SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR=
}

subscriptionWireGuardRollbackGroupsTransition() {
    local entry
    local entries
    local source
    local users
    local restoreFailed=false
    [[ "${SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ACTIVE}" == "true" ]] || return 0
    if [[ -n "${SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_STATE}" ]] &&
        ! subscriptionWireGuardRestoreStateAndConfig "${SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_STATE}" >/dev/null 2>&1; then
        restoreFailed=true
    fi
    if ! entries=$(jq -c '.[]?' <<<"${SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_SOURCES}"); then
        restoreFailed=true
        entries=
    fi
    while IFS= read -r entry; do
        [[ -n "${entry}" ]] || continue
        source=$(jq -c '.source' <<<"${entry}") || { restoreFailed=true; continue; }
        users=$(jq -c '.users' <<<"${entry}") || { restoreFailed=true; continue; }
        if ! subscriptionRemoteApplyDesiredUsersForSource "${source}" "${users}"; then
            restoreFailed=true
        fi
    done <<<"${entries}"
    if [[ "${restoreFailed}" == "false" ]]; then
        subscriptionWireGuardResetGroupsTransition
        return 0
    fi
    # shellcheck disable=SC2034
    SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR="旧 WireGuard Peer 或远端用户恢复失败"
    return 1
}

subscriptionWireGuardCleanupRemovedSourcesUnlocked() {
    local previousGroupsState=$1
    local targetGroupsState=$2
    local previousState
    local removedSources
    local source
    local originalUsers
    local transitionSources='[]'
    local workingState
    local removedSourceLines
    subscriptionWireGuardResetGroupsTransition
    previousState=$(subscriptionWireGuardReadState) || return 1
    [[ "$(jq -r '.role // "uninitialized"' <<<"${previousState}")" == "main" ]] || return 0
    removedSources=$(jq -c --argjson target "${targetGroupsState}" '
      [.sources[]? as $source
       | select($source.role != "main")
       | select((any(($target.sources // [])[]?; .id == $source.id) | not))
       | $source]
    ' <<<"${previousGroupsState}") || return 1
    [[ "$(jq -r 'length' <<<"${removedSources}")" != "0" ]] || return 0

    SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_STATE=${previousState}
    SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ACTIVE=true
    removedSourceLines=$(jq -c '.[]' <<<"${removedSources}") || {
        SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR="旧来源清单读取失败"
        subscriptionWireGuardRollbackGroupsTransition >/dev/null 2>&1 || true
        return 1
    }
    while IFS= read -r source; do
        [[ -n "${source}" ]] || continue
        originalUsers=
        if ! subscriptionRemoteDrainSource "${source}" originalUsers "${previousGroupsState}"; then
            SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR="${SUBSCRIPTION_REMOTE_SOURCE_ERROR:-旧来源远端用户清理失败}"
            subscriptionWireGuardRollbackGroupsTransition >/dev/null 2>&1 || true
            return 1
        fi
        transitionSources=$(jq -c --argjson source "${source}" --argjson users "${originalUsers}" '. + [{source:$source,users:$users}]' <<<"${transitionSources}") || {
            SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR="旧来源清理快照写入失败"
            subscriptionWireGuardRollbackGroupsTransition >/dev/null 2>&1 || true
            return 1
        }
        SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_SOURCES=${transitionSources}
    done <<<"${removedSourceLines}"

    workingState=$(jq -c --argjson removed "${removedSources}" '
      .peers = [.peers[]? as $peer | select((any($removed[]?; .id == $peer.id) | not))]
    ' <<<"${previousState}") || {
        SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR="旧 Peer 清理计划生成失败"
        subscriptionWireGuardRollbackGroupsTransition >/dev/null 2>&1 || true
        return 1
    }
    if [[ "${workingState}" != "${previousState}" ]]; then
        subscriptionWireGuardWriteState --argjson state "${workingState}" '$state' || {
            SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR="旧 Peer 状态写入失败"
            subscriptionWireGuardRollbackGroupsTransition >/dev/null 2>&1 || true
            return 1
        }
        applySubscriptionWireGuardService || {
            # shellcheck disable=SC2034
            SUBSCRIPTION_WIREGUARD_GROUPS_TRANSITION_ERROR="旧 Peer 服务应用失败"
            subscriptionWireGuardRollbackGroupsTransition >/dev/null 2>&1 || true
            return 1
        }
    fi
}

subscriptionWireGuardCleanupRemovedSources() {
    subscriptionGroupsWithLock subscriptionWireGuardCleanupRemovedSourcesUnlocked "$@"
}

subscriptionWireGuardRemovePeerAndSourceUnlocked() {
    local id=$1
    local localOnly=${2:-false}
    local expectedSource=${3:-}
    local expectedPeer=${4:-}
    local previousState
    local previousGroupsState
    local source
    local originalUsers=
    SUBSCRIPTION_WIREGUARD_SOURCE_REMOVE_ERROR=
    [[ -n "${id}" ]] || return 1
    if [[ "$(subscriptionWireGuardRole)" != "main" ]]; then
        errorCard "只有主控可以移除被控服务器" "第一版只支持一台主控管理多台被控"
        return 1
    fi
    subscriptionWireGuardReadPreviousStateAndGroups previousState previousGroupsState "" "订阅组状态读取失败" || return 1
    if ! subscriptionSourceExists "${id}" || subscriptionSourceIsMain "${id}"; then
        SUBSCRIPTION_WIREGUARD_SOURCE_REMOVE_ERROR=state
        errorCard "被控服务器源已变化，请刷新后重试"
        return 1
    fi
    source=$(subscriptionActiveGroupRead -ce --arg id "${id}" 'first(.sources[]? | select(.id == $id and .role != "main"))') || return 1
    if ! subscriptionSourceSnapshotMatches "${source}" "${expectedSource}" ||
        ! subscriptionWireGuardPeerSnapshotMatches "${previousState}" "${id}" "${expectedPeer}"; then
        SUBSCRIPTION_WIREGUARD_SOURCE_REMOVE_ERROR=state
        errorCard "被控服务器源已变化，请刷新后重试"
        return 1
    fi
    if [[ "${localOnly}" != "true" ]] && ! subscriptionRemoteDrainSource "${source}" originalUsers "${previousGroupsState}"; then
        # shellcheck disable=SC2034
        SUBSCRIPTION_WIREGUARD_SOURCE_REMOVE_ERROR=remote
        errorCard "${SUBSCRIPTION_REMOTE_SOURCE_ERROR:-被控服务器远端用户清理失败}" "服务器源和 WireGuard Peer 均未修改"
        return 1
    fi
    subscriptionWireGuardWriteState \
      --arg id "${id}" \
      '.peers = ([.peers[]? | select(.id != $id)])' || {
        subscriptionWireGuardRestoreSourceMutationOrReport "${previousState}" "${previousGroupsState}" "${source}" "${originalUsers}" "WireGuard 被控服务器移除失败" || true
        return 1
    }
    if ! applySubscriptionWireGuardService; then
        subscriptionWireGuardRestoreSourceMutationOrReport "${previousState}" "${previousGroupsState}" "${source}" "${originalUsers}" "WireGuard 被控服务器移除失败" || true
        return 1
    fi
    if ! removeSubscriptionSourceState "${id}" true; then
        subscriptionWireGuardRestoreSourceMutationOrReport "${previousState}" "${previousGroupsState}" "${source}" "${originalUsers}" "被控服务器状态移除失败" || true
        return 1
    fi
    if ! subscriptionWireGuardWriteState --arg id "${id}" 'if has("pending_invites") then .pending_invites = [.pending_invites[]? | select(.alias != $id)] else . end'; then
        subscriptionWireGuardRestoreSourceMutationOrReport "${previousState}" "${previousGroupsState}" "${source}" "${originalUsers}" "被控服务器状态移除失败" || true
        return 1
    fi
}

subscriptionWireGuardRemovePeerAndSource() {
    subscriptionGroupsWithLock subscriptionWireGuardRemovePeerAndSourceUnlocked "$1" false "${2:-}" "${3:-}"
}

subscriptionWireGuardRemovePeerAndSourceLocalOnly() {
    subscriptionGroupsWithLock subscriptionWireGuardRemovePeerAndSourceUnlocked "$1" true "${2:-}" "${3:-}"
}

showSubscriptionWireGuardStatus() {
    local state
    local roleText
    state=$(subscriptionWireGuardReadState)
    case "$(jq -r '.role' <<<"${state}")" in
    main) roleText="主控" ;;
    controlled) roleText="被控" ;;
    *) roleText="未初始化" ;;
    esac
    statusCard "WireGuard 控制面" "当前模式：${roleText}" "接口：$(jq -r '.interface' <<<"${state}")" "内网：$(jq -r '.network' <<<"${state}")" "本机内网地址：$(jq -r 'if (.address // "") == "" then "未配置" else .address end' <<<"${state}")" "控制端口：$(jq -r '.control_port' <<<"${state}")"
}

showSubscriptionWireGuardPeers() {
    subscriptionWireGuardReadState | jq -r '.peers[]? | "ID:\(.id)\n名称:\(.name)\n内网地址:\(.address)\n启用:\(.enabled)\n---"'
}

restartSubscriptionWireGuardControlApply() {
    local previousState
    local role
    local listenPort
    local firewallOwned=false
    local nginxTarget
    local nginxDropInTarget
    local nginxBackupDir=
    local nginxWasRunning=false
    local previousServiceActions

    subscriptionWireGuardReadPreviousState previousState "WireGuard 控制面状态读取失败" || return 1
    role=$(jq -r '.role' <<<"${previousState}") || return 1
    firewallOwned=$(jq -r '.firewall_owned == true' <<<"${previousState}") || return 1
    if [[ "${role}" == "main" ]]; then
        listenPort=$(jq -r '.listen_port' <<<"${previousState}")
        subscriptionWireGuardValidPort "${listenPort}" || return 1
        allowPort "${listenPort}" udp || {
            errorCard "WireGuard 公网监听端口开放失败"
            return 1
        }
        if [[ "${PADM_LAST_ALLOW_PORT_ADDED:-false}" == "true" ]]; then
            firewallOwned=true
        fi
    fi
    nginxTarget=$(subscriptionWireGuardNginxConfigFile) || {
        errorCard "WireGuard Nginx 控制面配置路径异常"
        return 1
    }
    nginxDropInTarget=$(subscriptionWireGuardNginxSystemdDropInFile) || {
        errorCard "WireGuard Nginx systemd 配置路径异常"
        return 1
    }
    checkLogBackupCreate nginxBackupDir "${nginxTarget}" "${nginxDropInTarget}" || {
        errorCard "WireGuard Nginx 控制面配置备份失败"
        return 1
    }
    nginxRunning && nginxWasRunning=true
    previousServiceActions="${SERVICE_ACTIONS:-}"

    subscriptionWireGuardWriteState --argjson firewallOwned "${firewallOwned}" '.enabled = true | .firewall_owned = $firewallOwned' || {
        padmRemoveCleanupPath "${nginxBackupDir}"
        errorCard "WireGuard 控制面启用状态写入失败"
        return 1
    }

    applySubscriptionWireGuardService || {
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard 服务重启失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "WireGuard 服务重启失败"
        return 1
    }
    refreshSubscriptionWireGuardNginxControl || {
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx 控制面配置失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "WireGuard Nginx 控制面配置失败"
        return 1
    }
    serviceQueueApply || {
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx 控制面重载失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "WireGuard Nginx 控制面重载失败"
        return 1
    }
    installSubscriptionControlService || {
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "订阅控制服务安装失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "订阅控制服务安装失败"
        return 1
    }

    padmRemoveCleanupPath "${nginxBackupDir}"
    successCard "WireGuard 控制面已修复/重启"
}

restartSubscriptionWireGuardControl() {
    padmRunPortAllowTransaction restartSubscriptionWireGuardControlApply "$@"
}

disableSubscriptionWireGuardControl() {
    local previousState
    local role
    local listenPort
    local firewallOwned=false
    local nginxTarget
    local nginxDropInTarget
    local nginxBackupDir=
    local nginxWasRunning=false
    local previousServiceActions
    subscriptionWireGuardReadPreviousState previousState "WireGuard 控制面状态读取失败" || return 1
    role=$(jq -r '.role' <<<"${previousState}") || return 1
    firewallOwned=$(jq -r '.firewall_owned == true' <<<"${previousState}") || return 1
    if [[ "${role}" == "main" ]]; then
        listenPort=$(jq -r '.listen_port' <<<"${previousState}")
        subscriptionWireGuardValidPort "${listenPort}" || return 1
    fi
    nginxTarget=$(subscriptionWireGuardNginxConfigFile) || {
        errorCard "WireGuard Nginx 控制面配置路径异常"
        return 1
    }
    nginxDropInTarget=$(subscriptionWireGuardNginxSystemdDropInFile) || {
        errorCard "WireGuard Nginx systemd 配置路径异常"
        return 1
    }
    if [[ -e "${nginxTarget}" || -L "${nginxTarget}" || -e "${nginxDropInTarget}" || -L "${nginxDropInTarget}" ]]; then
        checkLogBackupCreate nginxBackupDir "${nginxTarget}" "${nginxDropInTarget}" || {
            errorCard "WireGuard Nginx 控制面配置备份失败"
            return 1
        }
        nginxRunning && nginxWasRunning=true
    fi
    previousServiceActions="${SERVICE_ACTIONS:-}"
    if ! stopSubscriptionWireGuardControlService; then
        [[ -n "${nginxBackupDir}" ]] && padmRemoveCleanupPath "${nginxBackupDir}"
        errorCard "WireGuard 控制面停用失败"
        return 1
    fi
    subscriptionWireGuardWriteState '.enabled = false | .firewall_owned = false' || {
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard 控制面关闭状态写入失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "WireGuard 控制面状态写入失败"
        return 1
    }
    if [[ -n "${nginxBackupDir}" ]]; then
        removeSubscriptionWireGuardNginxConfig || {
            SERVICE_ACTIONS="${previousServiceActions}"
            subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx 控制面配置移除失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
            errorCard "WireGuard Nginx 控制面配置移除失败"
            return 1
        }
        removeSubscriptionWireGuardNginxSystemdDropIn || {
            SERVICE_ACTIONS="${previousServiceActions}"
            subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx systemd 配置移除失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
            errorCard "WireGuard Nginx systemd 配置移除失败"
            return 1
        }
        serviceQueueRefresh nginx
        serviceQueueApply || {
            SERVICE_ACTIONS="${previousServiceActions}"
            subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard Nginx 控制面重载失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
            errorCard "WireGuard Nginx 控制面重载失败"
            return 1
        }
    fi
    if [[ "${role}" == "main" && "${firewallOwned}" == "true" ]] &&
        ! denyPort "${listenPort}" udp; then
        SERVICE_ACTIONS="${previousServiceActions}"
        subscriptionWireGuardRestoreStateOrReport "${previousState}" "WireGuard 公网监听端口回收失败" "${nginxBackupDir}" "${nginxWasRunning}" || return 1
        errorCard "WireGuard 公网监听端口回收失败"
        return 1
    fi
    [[ -n "${nginxBackupDir}" ]] && padmRemoveCleanupPath "${nginxBackupDir}"
    successCard "WireGuard 控制面已关闭"
}

rollbackSubscriptionWireGuardControlUninstallOnExit() {
    [[ "${PADM_CONTROL_UNINSTALL_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_CONTROL_UNINSTALL_ROLLBACK[active]=false
    local failure=${1:-控制面卸载中断}
    local configBackupDir=${PADM_CONTROL_UNINSTALL_ROLLBACK[config]}
    local outputBackupDir=${PADM_CONTROL_UNINSTALL_ROLLBACK[output]}
    local groupsBackupFile=${PADM_CONTROL_UNINSTALL_ROLLBACK[groups]}
    local coreChanged=${PADM_CONTROL_UNINSTALL_ROLLBACK[core_changed]}
    local rollbackFailed=false trafficSnapshot
    if ! subscriptionSyncRollbackLocalApply "${configBackupDir}" "${outputBackupDir}" "${failure}" "${groupsBackupFile}"; then
        failure="${SUBSCRIPTION_SYNC_TRANSACTION_ERROR:-${failure}}"
        rollbackFailed=true
    fi
    if [[ "${coreChanged}" == true && "${SUBSCRIPTION_SYNC_CONFIG_RESTORED:-false}" == true ]] &&
        ! subscriptionSyncReconcileLocalServices; then
        failure="${failure}，恢复配置后核心重载仍失败"
        rollbackFailed=true
    fi
    if [[ "${coreChanged}" == true && "${SUBSCRIPTION_SYNC_CONFIG_RESTORED:-false}" == true ]] &&
        trafficSnapshot=$(collectLocalTrafficSnapshot); then
        writeSubscriptionTrafficSnapshot "${trafficSnapshot}" '[]' >/dev/null 2>&1 || true
    fi
    if [[ "${rollbackFailed}" == true ]]; then
        subscriptionSyncReleaseLocalApplyBackups forget "${configBackupDir}" "${outputBackupDir}" "${groupsBackupFile}"
    else
        subscriptionSyncReleaseLocalApplyBackups remove "${configBackupDir}" "${outputBackupDir}" "${groupsBackupFile}"
    fi
    errorCard "${failure}" "控制面已停止，身份文件仍保留，请修复后重试"
    [[ "${rollbackFailed}" == false ]]
}

uninstallSubscriptionWireGuardControlApply() {
    local expectedState=$1
    local removeIds=$2
    local expectedGroupsState=${3:-}
    local state groupsState role sourceId plan
    local configBackupDir= outputBackupDir= groupsBackupFile=
    local failure=
    local coreChanged=false
    local publishEnabled=false
    local trafficSnapshot= localTrafficBaseline=false
    local -A PADM_CONTROL_UNINSTALL_ROLLBACK=([active]=false)
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    state=$(subscriptionWireGuardReadState) || return 1
    groupsState=$(subscriptionGroupsStateRead -c '.') || return 1
    if [[ "${state}" != "${expectedState}" ||
        ( -n "${expectedGroupsState}" && "${groupsState}" != "${expectedGroupsState}" ) ]]; then
        errorCard "控制面或订阅状态已变化，请重新确认卸载"
        return 1
    fi
    role=$(jq -r '.role' <<<"${state}") || return 1
    [[ "${role}" == "main" || "${role}" == "controlled" ]] || return 1
    jq -e --argjson ids "${removeIds}" --argjson groups "${groupsState}" '
      ($ids | type == "array" and all(.[]; type == "string")) and
      all($ids[]; . as $id | any($groups.user_groups[]?;
        .id == $id and .control_managed != false))
    ' <<<"${state}" >/dev/null || return 1
    if ! readNginxSubscribe; then
        errorCard "订阅发布配置读取失败，未执行卸载"
        return 1
    fi
    if [[ -n "${subscribePort:-}" ]]; then
        publishEnabled=true
    fi
    subscriptionLocalTrafficBaselineExists && localTrafficBaseline=true
    SUBSCRIPTION_TRAFFIC_LOCAL_COMMITTED=false
    if trafficSnapshot=$(collectLocalTrafficSnapshot) &&
        { writeSubscriptionTrafficSnapshot "${trafficSnapshot}" '[]' >/dev/null 2>&1 ||
            [[ "${SUBSCRIPTION_TRAFFIC_LOCAL_COMMITTED:-false}" == true ]]; }; then
        :
    elif [[ "${localTrafficBaseline}" == true ]]; then
        errorCard "卸载前本机流量采集失败，已取消卸载以保留累计流量"
        return 1
    fi
    subscriptionSyncCreateLocalApplyBackups configBackupDir outputBackupDir groupsBackupFile || {
        errorCard "卸载前备份失败，未修改控制面"
        return 1
    }
    if ! disableSubscriptionWireGuardControl; then
        subscriptionSyncReleaseLocalApplyBackups remove "${configBackupDir}" "${outputBackupDir}" "${groupsBackupFile}"
        return 1
    fi
    PADM_CONTROL_UNINSTALL_ROLLBACK=(
        [active]=true [core_changed]=false [config]="${configBackupDir}"
        [output]="${outputBackupDir}" [groups]="${groupsBackupFile}"
    )
    padmRegisterExitRollback rollbackSubscriptionWireGuardControlUninstallOnExit
    if [[ "${role}" == "controlled" ]]; then
        plan=$(jq -cn --argjson ids "${removeIds}" \
            '{create:[], remove:[$ids[] | '"${SUBSCRIPTION_SYNC_ACCOUNT_NAME_FROM_ID_JQ}"']}') || failure="账号清理计划生成失败"
        if [[ "${removeIds}" != '[]' ]]; then
            coreChanged=true
            PADM_CONTROL_UNINSTALL_ROLLBACK[core_changed]=true
        fi
        if [[ -z "${failure}" ]] &&
            { ! subscriptionApplyUserGroupState '[]' "${removeIds}" ||
                ! subscriptionSyncApplyAccountPlan "${plan}"; }; then
            failure="主控下发账号清理失败"
        fi
        if [[ -z "${failure}" && "${removeIds}" != '[]' ]] &&
            ! subscriptionSyncReconcileLocalServices; then
            failure="账号清理后核心重载失败"
        fi
    else
        while IFS= read -r sourceId; do
            [[ -n "${sourceId}" ]] || continue
            if ! removeSubscriptionSourceState "${sourceId}" true; then
                failure="被控连接记录清理失败"
                break
            fi
        done < <(jq -r '.sources[]? | select(.role != "main") | .id' <<<"${groupsState}")
        if [[ -z "${failure}" ]]; then
            if ! subscriptionSyncEnsureEnabledUserUUIDs || ! plan=$(subscriptionSyncPlan); then
                failure="卸载后本机账号同步计划生成失败"
            elif jq -e '(.create | length > 0) or (.remove | length > 0)' <<<"${plan}" >/dev/null; then
                coreChanged=true
                PADM_CONTROL_UNINSTALL_ROLLBACK[core_changed]=true
                if ! subscriptionSyncApplyAccountPlan "${plan}" || ! subscriptionSyncReconcileLocalServices; then
                    failure="卸载后本机账号同步失败"
                fi
            fi
        fi
    fi
    if [[ -z "${failure}" ]]; then
        if [[ "${publishEnabled}" == true ]]; then
            refreshPublishedSubscriptions '{}' || failure="卸载后本机订阅输出刷新失败"
        else
            refreshLocalSubscriptions "控制面卸载" "已刷新本地订阅" || failure="卸载后本机订阅输出刷新失败"
        fi
    fi
    if [[ "${coreChanged}" == true ]] && trafficSnapshot=$(collectLocalTrafficSnapshot); then
        writeSubscriptionTrafficSnapshot "${trafficSnapshot}" '[]' >/dev/null 2>&1 || true
    fi
    if [[ -n "${failure}" ]]; then
        padmRunRollback rollbackSubscriptionWireGuardControlUninstallOnExit "${failure}" || true
        return 1
    fi
    PADM_CONTROL_UNINSTALL_ROLLBACK[active]=false
    subscriptionSyncReleaseLocalApplyBackups remove "${configBackupDir}" "${outputBackupDir}" "${groupsBackupFile}"
    cleanupSubscriptionWireGuardControlOnUninstall || {
        errorCard "控制面文件清理未完成，请修复后重试"
        return 1
    }
    uninstallReloadSystemdUnits || {
        errorCard "控制面已移除，systemd 配置重载失败"
        return 1
    }
    successCard "本机控制面已卸载" "已回到本机模式，代理与独立发布服务保留"
}

uninstallSubscriptionWireGuardControl() {
    local state groupsState role roleName removeIds='[]' legacyIds='[]' confirm=
    state=$(subscriptionWireGuardReadState) || {
        errorCard "控制面状态读取失败，未执行卸载"
        return 1
    }
    groupsState=$(subscriptionGroupsStateRead -c '.') || {
        errorCard "订阅状态读取失败，未执行卸载"
        return 1
    }
    role=$(jq -r '.role' <<<"${state}") || return 1
    case "${role}" in
    main) roleName=主控 ;;
    controlled) roleName=被控 ;;
    *) errorCard "本机尚未安装主控或被控控制面"; return 1 ;;
    esac
    menuLine "将移除本机${roleName}控制服务、WireGuard 密钥、Peer 和接入凭据。"
    menuLine "保留代理内核、协议入口、管理员账号、独立发布服务和本机自建订阅。"
    if [[ "${role}" == "controlled" ]]; then
        removeIds=$(jq -c '[.user_groups[]? | select(.control_managed == true) | .id]' <<<"${groupsState}") || return 1
        legacyIds=$(jq -c '[.user_groups[]? | select(has("control_managed") | not) | .id]' <<<"${groupsState}") || return 1
        if [[ "${legacyIds}" != '[]' ]]; then
            warnCard "以下历史订阅账号没有来源标记，可能包含接入前的本机分享账号" \
                "$(jq -r 'join("、")' <<<"${legacyIds}")"
            menuReadChoice subscription_control_legacy_uninstall_confirm \
                "输入 yes 一并清理上述历史订阅账号，其余输入取消卸载：" confirm true || return 1
            [[ "${confirm}" == "yes" ]] || { coreCancelledStatusCard "控制面未卸载"; return 0; }
            removeIds=$(jq -cn --argjson known "${removeIds}" --argjson legacy "${legacyIds}" '$known + $legacy | unique') || return 1
        fi
        menuLine "将清理的主控下发账号：$(jq -r 'if length == 0 then "无" else join("、") end' <<<"${removeIds}")"
    else
        menuLine "仅清理本机保存的被控连接、邀请、远端凭据和订阅节点。"
    fi
    menuReadChoice subscription_control_uninstall_confirm \
        "输入 yes 确认卸载本机${roleName}控制面：" confirm true || return 1
    [[ "${confirm}" == "yes" ]] || { coreCancelledStatusCard "控制面未卸载"; return 0; }
    subscriptionGroupsWithLock uninstallSubscriptionWireGuardControlApply "${state}" "${removeIds}" "${groupsState}"
}
