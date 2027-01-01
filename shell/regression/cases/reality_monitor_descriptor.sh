#!/usr/bin/env bash

runRealityMonitorDescriptorsRegression() (
    local root="${TMP_DIR}/reality-monitor-descriptor"
    local privateKey=dwdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LCo publicKey=hSDwCYkwp1R0i33ctD73Wg2_Og0mOBr066SpjqqbTmo
    local account=00000000-0000-4000-8000-000000000001
    local fixtureDecryption=fixture-monitor-decryption-not-in-argv
    mkdir -p -- "${root}" || return 1
    export PADM_VLESS_ENCRYPTION_STATE_FILE="${root}/encryption.json"
    printf '%s\n' "${fixtureDecryption}" | jq -Rn \
        '{enabled:true,decryption:input,encryption:"fixture-encryption"}' >"${PADM_VLESS_ENCRYPTION_STATE_FILE}" || return 1
    realityStreamPublicPortForProtocol() { [[ "$1" != vision ]] || printf '443\n'; }
    corePortSubscriptionPort() { if [[ "$1" == 2444 ]]; then printf '3444\n'; else printf '%s\n' "$1"; fi; }

    printf '%s\n' "${fixtureDecryption}" | jq -Rn --arg id "${account}" --arg public "${publicKey}" '{inbounds:[
      {port:2443,listen:"127.0.0.1",protocol:"dokodemo-door"},
      {port:45987,protocol:"vless",settings:{clients:[{id:$id,flow:"xtls-rprx-vision"}],decryption:input},
        streamSettings:{realitySettings:{publicKey:$public,shortIds:["","1725"],mldsa65Verify:"fixture-verify"}}}
    ]}' >"${root}/vision.json" || return 1
    jq() {
        local arg
        for arg in "$@"; do
            if [[ "${arg}" == *"${fixtureDecryption}"* ]]; then
                printf 'VLESS 服务器解密材料进入 jq 参数\n' >"${root}/argv-leak"
                return 1
            fi
        done
        command jq "$@"
    }
    realityMonitorVerificationDescriptor 0 "${root}/vision.json" preview.example:4443 active.example >"${root}/descriptor.json" &&
        jq -e --arg id "${account}" --arg public "${publicKey}" '
          .address == "127.0.0.1" and .port == 443 and .id == $id and .flow == "xtls-rprx-vision" and
          .encryption == "fixture-encryption" and .proofAddress == "preview.example" and .proofPort == 4443 and
          .streamSettings == {network:"tcp",security:"reality",realitySettings:{serverName:"active.example",fingerprint:"chrome",
            publicKey:$public,shortId:"1725",mldsa65Verify:"fixture-verify"}}
        ' "${root}/descriptor.json" >/dev/null || { cat "${root}/argv-leak" 2>/dev/null || true; return 1; }

    printf '%s\n' '{"user":"fixture-user","pass":"fixture-pass"}' >"${root}/auth.json" || return 1
    realityVerifyXrayClientConfig "${root}/descriptor.json" 1080 "${root}/auth.json" v25.9.5 |
        jq -e --arg id "${account}" '
          .outbounds[0].settings == {vnext:[{address:"127.0.0.1",port:443,users:[
            {id:$id,encryption:"fixture-encryption",flow:"xtls-rprx-vision"}]}]}
        ' >/dev/null || return 1
    realityVerifyXrayClientConfig "${root}/descriptor.json" 1080 "${root}/auth.json" v26.12.31 |
        jq -e --arg id "${account}" '
          .outbounds[0].settings == {address:"127.0.0.1",port:443,id:$id,encryption:"fixture-encryption",flow:"xtls-rprx-vision"}
        ' >/dev/null || return 1

    jq -n --arg id "${account}" --arg private "${privateKey}" '{inbounds:[{listen:"::",listen_port:2444,
      users:[{uuid:$id}],tls:{reality:{private_key:$private,short_id:""}},transport:{type:"grpc",service_name:"configured-grpc"}
    }]}' >"${root}/singbox.json" || return 1
    realityMonitorVerificationDescriptor 4 "${root}/singbox.json" preview.example:443 active.example >"${root}/descriptor.json" &&
        jq -e --arg id "${account}" --arg public "${publicKey}" '
          .address == "::1" and .port == 2444 and .id == $id and .encryption == "none" and .flow == "" and
          .streamSettings == {network:"grpc",security:"reality",grpcSettings:{serviceName:"configured-grpc"},
            realitySettings:{serverName:"active.example",fingerprint:"chrome",publicKey:$public,shortId:""}}
        ' "${root}/descriptor.json" >/dev/null || return 1

    jq -n --arg id "${account}" --arg public "${publicKey}" '{inbounds:[{listen:"0.0.0.0",port:2444,
      settings:{clients:[{id:$id}]},streamSettings:{grpcSettings:{serviceName:"xray-grpc",multiMode:true},
        realitySettings:{publicKey:$public,shortIds:["1725"]}}
    }]}' >"${root}/grpc.json" || return 1
    realityMonitorVerificationDescriptor 1 "${root}/grpc.json" preview.example:443 active.example >"${root}/descriptor.json" &&
        jq -e '.port == 3444 and .streamSettings.grpcSettings == {serviceName:"xray-grpc",multiMode:true}' \
            "${root}/descriptor.json" >/dev/null || return 1

    jq -n --arg id "${account}" --arg public "${publicKey}" '{inbounds:[{listen:"0.0.0.0",port:2445,settings:{clients:[{id:$id}]},
      streamSettings:{realitySettings:{publicKey:$public,shortIds:["1725"]},xhttpSettings:{host:"upload.example",path:"/upload",mode:"auto",
        extra:{xPaddingBytes:"1500-1500",downloadSettings:{address:"download.example",port:9443,security:"reality",realitySettings:{
          serverName:"download.example",publicKey:$public,shortId:"4444",privateKey:"fixture-private",mldsa65Seed:"fixture-seed"}}}}}
    }]}' >"${root}/xhttp.json" || return 1
    realityMonitorVerificationDescriptor 2 "${root}/xhttp.json" preview.example active.example >"${root}/descriptor.json" &&
        jq -e --arg public "${publicKey}" '
          .port == 2445 and .proofPort == 443 and .streamSettings.network == "xhttp" and
          .streamSettings.xhttpSettings == {host:"upload.example",path:"/upload",mode:"auto",
            extra:{xPaddingBytes:"1500-1500",downloadSettings:{address:"download.example",port:9443,security:"reality",
              xhttpSettings:{xPaddingBytes:"1500-1500"},realitySettings:{
              serverName:"download.example",publicKey:$public,shortId:"4444"}}}}
        ' "${root}/descriptor.json" >/dev/null || return 1

    jq '.inbounds[0].streamSettings.xhttpSettings |= (del(.extra) + .extra)' \
        "${root}/xhttp.json" >"${root}/flat.json" || return 1
    realityMonitorVerificationDescriptor 2 "${root}/flat.json" preview.example active.example >"${root}/descriptor.json" &&
        jq -e '.streamSettings.xhttpSettings.downloadSettings |
          .xhttpSettings.xPaddingBytes == "1500-1500" and
          (.realitySettings | has("privateKey") or has("mldsa65Seed") | not)' "${root}/descriptor.json" >/dev/null
)
