#!/usr/bin/env bash

realityVerifyXrayClientConfig() {
    local descriptor=$1 socksPort=$2 socksAuth=$3 version=${4#v} flat=false
    [[ "${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+([+-][A-Za-z0-9.+-]+)?$ ]] || return 1
    if [[ "$(printf '%s\n' 25.9.10 "${version}" | sort -V | head -n 1)" == 25.9.10 ]]; then
        flat=true
    fi
    jq -se --argjson socksPort "${socksPort}" --argjson flat "${flat}" --slurpfile auth "${socksAuth}" '
      def text: type == "string" and length > 0 and all(explode[]; . >= 32 and . != 127);
      def port: type == "number" and floor == . and . >= 1 and . <= 65535;
      select(length == 1) | .[0] |
      select(($socksPort | port) and ($auth | length == 1) and
        ($auth[0].user | text) and ($auth[0].pass | text) and (.address | text) and (.port | port) and
        (.id | text) and (.encryption | text) and
        (.streamSettings | .security == "reality" and
          (.network == "raw" or .network == "tcp" or .network == "grpc" or .network == "xhttp") and
          (.realitySettings | (.serverName | text) and (.fingerprint | text) and
            ((.password // .publicKey) | text) and (.shortId | type == "string")))) |
      ({id,encryption} + if (.flow // "") != "" then {flow} else {} end) as $account |
      (if $flat then {address,port} + $account else {vnext:[{address,port,users:[$account]}]} end) as $settings |
      {
        log: {loglevel:"none"},
        inbounds: [{listen:"127.0.0.1",port:$socksPort,protocol:"socks",
          settings:{auth:"password",udp:false,accounts:[$auth[0] | {user,pass}]}}],
        outbounds: [{protocol:"vless",settings:$settings,streamSettings}]
      }
    ' "${descriptor}"
}

realityVerifyStopClient() {
    [[ -n "${verifyClientPid}" ]] || return 0
    kill -KILL "${verifyClientPid}" 2>/dev/null || true
    wait "${verifyClientPid}" 2>/dev/null || true
}

realityVerifyLocalXray() (
    local binary=$1 descriptor=$2 seconds=$3 verifyClientPid= work
    local proof sni proofAddress proofPort credentials socksPort status attempt left deadline version
    [[ -x "${binary}" && "${seconds}" =~ ^[1-9][0-9]?$ ]] || return 1
    proof=$(jq -er '[.streamSettings.realitySettings.serverName,.proofAddress,(.proofPort | tostring)] | @tsv' "${descriptor}") || return 1
    IFS=$'\t' read -r sni proofAddress proofPort <<<"${proof}"
    padmIsValidHostName "${sni}" && padmIsValidHostName "${proofAddress}" && validPortNumber "${proofPort}" || return 1
    umask 077
    padmCreateTempPath work -d || return 1
    padmRegisterExitRollback realityVerifyStopClient
    credentials=$(openssl rand -hex 32) || return 1
    printf '{"user":"%s","pass":"%s"}\n' "${credentials:0:32}" "${credentials:32:32}" >"${work}/auth.json" || return 1
    printf 'proxy-user = "%s:%s"\n' "${credentials:0:32}" "${credentials:32:32}" >"${work}/curl.conf" || return 1
    deadline=$((SECONDS + seconds))
    version=$(xrayBinaryVersion "${binary}") || return 1
    socksPort=$((49152 + RANDOM % 16384))
    realityVerifyXrayClientConfig "${descriptor}" "${socksPort}" "${work}/auth.json" "${version}" >"${work}/client.json" || return 1
    "${binary}" run -c "${work}/client.json" </dev/null >/dev/null 2>&1 &
    verifyClientPid=$!
    for ((attempt = 0; attempt < 20; attempt++)); do
        kill -0 "${verifyClientPid}" 2>/dev/null && (( SECONDS < deadline )) || return 1
        if ( : >"/dev/tcp/127.0.0.1/${socksPort}" ) 2>/dev/null; then
            break
        fi
        sleep 0.1
    done
    left=$((deadline - SECONDS))
    (( attempt < 20 && left > 0 )) || return 1
    # 保留候选 SNI 的证书校验，实际连接本轮选中的站点地址和端口。
    status=$(curl -q --config "${work}/curl.conf" --silent --noproxy '' --retry 0 \
        --proxy "socks5h://127.0.0.1:${socksPort}" --max-time "${left}" --head \
        --connect-to "${sni}:443:${proofAddress}:${proofPort}" --output /dev/null \
        --write-out '%{http_code}' --url "https://${sni}/") || return 1
    [[ "${status}" =~ ^[2345][0-9]{2}$ ]]
)

realityVerifyX25519PublicKey() {
    local privateKey=$1 publicKey
    [[ "${privateKey}" =~ ^[A-Za-z0-9_-]{43}$ ]] || return 1
    # 由当前分片的 32 字节私钥构造 PKCS#8，避免把私钥交给进程参数。
    publicKey=$({
        printf '\x30\x2e\x02\x01\x00\x30\x05\x06\x03\x2b\x65\x6e\x04\x22\x04\x20'
        printf '%s=' "${privateKey}" | tr '_-' '/+' | openssl base64 -d -A
    } | openssl pkey -inform DER -pubout -outform DER 2>/dev/null | tail -c 32 | openssl base64 -A | tr '/+' '_-' | tr -d '=') || return 1
    [[ "${publicKey}" =~ ^[A-Za-z0-9_-]{43}$ ]] || return 1
    printf '%s\n' "${publicKey}"
}
