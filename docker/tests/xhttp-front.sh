#!/usr/bin/env bash
set -Eeuo pipefail

# 复用已签名发布和宿主边界夹具，继续执行生产生成器、校验器和编辑事务。
export PADM_DOCKER_TEST_FIXTURE_ONLY=1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/reality.sh"
trap 'printf "docker-xhttp-front-regression-fail: line %s, rc=%s\n" "${LINENO}" "$?" >&2' ERR
ASSET_ARGS=(--manifest "${CONFIGURE_MANIFEST}" --bundle "${CONFIGURE_BUNDLE}" --control-bundle "${CONFIGURE_CONTROL}")
ACCOUNT_ID=aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa
ACCOUNT_UUID=44444444-4444-4444-8444-444444444444
LISTENER=entry-xhttp-tls
GROUP_ID='share-cccccccccccccccc'
GROUP_TOKEN=xhttp-front-share-token
FRONT_SPEC="${TEST_ROOT}/xhttp-front.json"
jq --arg id "${LISTENER}" --arg account "${ACCOUNT_ID}" --arg uuid "${ACCOUNT_UUID}" \
    --arg manifest "${CONFIGURE_MANIFEST_SHA}" --arg identity "${CONFIGURE_IDENTITY}" \
    --slurpfile release "${CONFIGURE_MANIFEST}" '
  .release = {version:"3.1.8",manifest_sha256:$manifest,signature_identity:$identity} |
  .images = ($release[0].images | with_entries(.value = .value.reference)) | .site = {mode:"default"} |
  .routing.socks5 = {server:"192.0.2.1",port:1080,username:"fixture-user",password:"fixture-password"} |
  .core.protocols |= map(select(.id == 21) |
    .id = 32 | .listener_id = $id | .server = "origin.example.com" | .name = "TLS-XHTTP" |
    .xhttp_front = {domain:.websocket.domain,backend_port:31307,tls_port:8443} |
    .xhttp = {path:"/tunnel-xhttp",host:.websocket.domain,mode:"auto"} | del(.websocket)) |
  .accounts = [{id:$account,uuid:$uuid,name:"Client",enabled:true,password:"fixture-client-password",
    shadowsocks_password:null,listeners:[$id]}]
' "${TEST_ROOT}/v3.json" >"${FRONT_SPEC}"
chmod 0600 "${FRONT_SPEC}"

dockerConfigureSpecValidate "${FRONT_SPEC}" || fail '协议 32 的单入口部署规格无效'
for edit in \
    '.tls = null' \
    '.schema_version = 2' \
    '.core.type = "sing-box" | .core.protocols[0].core = "sing-box"' \
    '.core.protocols[0].xhttp_front.domain = "other.example.com"' \
    '.core.protocols[0].xhttp.host = "other.example.com"' \
    '.core.protocols[0].xhttp.path = "/"' \
    '.core.protocols[0].xhttp.path = "/subscriptions/group"' \
    '.core.protocols[0].xhttp.path = "/.well-known/acme-challenge"' \
    '.core.protocols[0].xhttp.path = "/nested//path"' \
    '.core.protocols[0].xhttp.path = "/tunnel/../path"' \
    '.core.protocols[0].xhttp.path = "/tunnel;return"' \
    '.core.protocols[0].xhttp_front.backend_port = 10085' \
    '.tls.http01 = true | .core.protocols[0].xhttp_front.tls_port = 8088' \
    '.core.protocols[0].xhttp_front.tls_port = 8080'; do
    jq "${edit}" "${FRONT_SPEC}" >"${TEST_ROOT}/invalid-front.json"
    if dockerConfigureSpecValidate "${TEST_ROOT}/invalid-front.json" 2>/dev/null; then
        fail "协议 32 接受非法拓扑或参数: ${edit}"
    fi
done
cp "${PROJECT_ROOT}/docker/contracts/"{configure.schema.json,features.json} "${COMPAT_BUNDLE}/docker/contracts/"
dockerBundleSupportsSpec "${COMPAT_BUNDLE}" "${FRONT_SPEC}" || fail '当前 bundle 拒绝协议 32'
jq 'del(."x-padm-xhttp-front")' "${PROJECT_ROOT}/docker/contracts/configure.schema.json" \
    >"${COMPAT_BUNDLE}/docker/contracts/configure.schema.json"
if dockerBundleSupportsSpec "${COMPAT_BUNDLE}" "${FRONT_SPEC}" 2>/dev/null; then
    fail '缺少 XHTTP TLS 能力标记的 bundle 接受协议 32'
fi
jq --arg manifest "${CONFIGURE_MANIFEST_SHA}" '.release.manifest_sha256 = $manifest' \
    "${REALITY_SPEC}" >"${TEST_ROOT}/legacy-reality.json"
dockerBundleSupportsSpec "${COMPAT_BUNDLE}" "${TEST_ROOT}/legacy-reality.json" ||
    fail '缺少 XHTTP TLS 能力标记的 bundle 拒绝既有 REALITY 规格'

newState xhttp-front "${FRONT_SPEC}"
root=${PADM_DOCKER_INSTALL_DIR}
spec="${root}/config/spec.json"
nginx="${root}/config/nginx/default.conf"
main="${root}/data/subscription/${TOKEN}"
share="${root}/data/subscription/${GROUP_TOKEN}"
group=$(jq -cn --arg id "${GROUP_ID}" --arg token "${GROUP_TOKEN}" --arg account "${ACCOUNT_ID}" \
    --arg listener "${LISTENER}" \
    '{id:$id,name:"Front",enabled:true,token:$token,account_ids:[$account],listener_ids:[$listener]}')
dockerSubscriptionStateWrite "${root}/config/share-groups.json" \
    "$(jq -cn --argjson group "${group}" '{schema_version:1,groups:[$group]}')"
dockerSubscriptionRenderGroup "${spec}" "${group}"
: >"${FAKE_REALITY_FAIL_MARKER}"

dockerManagedSpecMatchesDeployment "${spec}" "${root}/deployment.json" "${root}/images.env" ||
    fail 'XHTTP TLS 部署记录与规格不一致'
jq -e --arg listener "${LISTENER}" '.core.protocol_ids == [32] and
    .listeners == [{listener_id:$listener,service:"nginx",public_port:24444,container_port:8443,
      transport:"tcp",address_families:["ipv4"]}]' \
    "${root}/deployment.json" >/dev/null || fail 'XHTTP TLS 部署监听指向错误'
jq -e '.services.xray.ports == [] and
  .services.nginx.ports == ["0.0.0.0:24444:8443/tcp"] and
  .services.nginx.depends_on == {xray:{condition:"service_healthy"},subscription:{condition:"service_healthy"}} and
  any(.services.nginx.volumes[]; .target == "/etc/padm/secrets/tls" and .read_only) and
  all(.services.xray.volumes[]; .target != "/etc/padm/secrets/tls")' \
    "${root}/compose.json" >/dev/null || fail 'XHTTP TLS 发布了后端端口、错误挂载证书或漏掉服务依赖'
jq -e --arg listener "${LISTENER}" --arg uuid "${ACCOUNT_UUID}" '
  [.inbounds[] | select(.tag == $listener)] | length == 1 and (.[0] |
    .port == 31307 and .protocol == "vless" and
    any(.settings.clients[]; .id == $uuid and (has("flow") | not)) and
    .streamSettings.network == "xhttp" and .streamSettings.security == "none" and
    (.streamSettings | has("realitySettings") or has("tlsSettings") | not) and
    .streamSettings.xhttpSettings.host == "ws.example.com" and
    (.streamSettings.xhttpSettings.path | rtrimstr("/")) == "/tunnel-xhttp")' \
    "${root}/config/xray/config.json" >/dev/null || fail 'XHTTP TLS 后端未保留普通 VLESS/XHTTP 账号和传输'
for clause in 'location ^~ /tunnel-xhttp/ {' 'location / {' 'http2 on;' \
    'ssl_certificate /etc/padm/secrets/tls/ws.example.com.crt;' \
    'grpc_pass grpc://xray:31307;' 'grpc_set_header Host ws.example.com;' 'client_max_body_size 0;'; do
    grep -qF "${clause}" "${nginx}" || fail "XHTTP TLS 缺少 Nginx 配置: ${clause}"
done

sed '/if (\$host != /d' "${nginx}" >"${TEST_ROOT}/missing-host-check.conf"
if dockerNginxConfigMatches "${spec}" "${TEST_ROOT}/missing-host-check.conf"; then
    fail '旧配置兼容模式接受缺少 Host 校验的 XHTTP TLS 前端'
fi
runRead 0 xhttp-front-links dockerProtocolCommand links "${LISTENER}"
cmp -s "${STDOUT}" "${main}" || fail '唯一 XHTTP TLS 入口的本地链接与主订阅不一致'
[[ "$(dockerSubscriptionLinks "${spec}" "${root}/config/share-groups.json" "${GROUP_ID}")" == \
    "https://ws.example.com:24444/subscriptions/${GROUP_TOKEN}" ]] || fail 'XHTTP TLS 无法单独发布 HTTPS 分享'
runRead 0 xhttp-front-status dockerProtocolCommand xhttp-status "${LISTENER}"
jq -e '.entries | length == 1 and (.[0] | .protocol == 32 and .mode == "auto" and .explicit == false and .xmux == null)' \
    "${STDOUT}" >/dev/null || fail '协议 32 未复用 XHTTP 配置状态'

xhttpFrontAssertLinks() {
    python3 - "${main}" "${share}" "${UUID}" "${ACCOUNT_UUID}" "$@" <<'PY'
import json
import sys
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

main, share, owner, account, path, mode, xmux, down_port, *addresses = sys.argv[1:]
for file, accounts in ((main, [owner, account]), (share, [account])):
    nodes = [urlsplit(line) for line in Path(file).read_text().splitlines()]
    assert sorted((node.username, node.hostname) for node in nodes) == sorted(
        (user, address) for user in accounts for address in addresses
    )
    for node in nodes:
        assert node.scheme == "vless" and node.port == 24444
        params = parse_qs(node.query, strict_parsing=True)
        assert all(len(value) == 1 for value in params.values())
        assert not params.keys() & {"flow", "pbk", "sid", "pqv", "support-x25519mlkem768"}
        expected = {"encryption": "none", "security": "tls", "sni": "ws.example.com",
                    "type": "xhttp", "host": "ws.example.com", "mode": mode}
        assert all(params.get(key) == [value] for key, value in expected.items())
        assert params["alpn"] == ["h2"]
        assert params["path"][0].rstrip("/") == path
        extra = json.loads(params.get("extra", ["{}"])[0])
        assert extra.get("xmux") == json.loads(xmux)
        if down_port:
            download = extra["downloadSettings"]
            assert download["address"] == "origin.example.com" and download["port"] == int(down_port)
            assert download["network"] == "xhttp" and download["security"] == "tls"
            assert download["tlsSettings"]["serverName"] == "ws.example.com"
            assert download["tlsSettings"]["alpn"] == ["h2"] and "realitySettings" not in download
        else:
            assert "downloadSettings" not in extra
PY
}
xhttpFrontAssertLinks /tunnel-xhttp auto null '' origin.example.com

xhttpFrontEdit() {
    local expected=$1 actual=0
    shift
    : >"${EVENTS}"
    bash -u "${CLI}" edit "$@" "${ASSET_ARGS[@]}" </dev/null >"${STDOUT}" 2>"${STDERR}" || actual=$?
    [[ "${actual}" == "${expected}" ]] || fail "协议 32 编辑 $*: 预期 ${expected}，实际 ${actual}"
    [[ ! -e "${root}/locks/deployment.lock" ]] || fail '协议 32 编辑残留部署锁'
    [[ -z "$(find "${root}" -maxdepth 1 \( -name '.candidate.*' -o -name '.edit.*' \) -print -quit)" ]] ||
        fail '协议 32 编辑残留候选'
}

baseline=$(liveSnapshot)
xhttpFrontEdit 0 --xhttp-path-host "${LISTENER}" /new-xhttp ws.example.com --preview
xhttpFrontEdit 15 --xhttp-path-host "${LISTENER}" /subscriptions/item ws.example.com --preview
xhttpFrontEdit 15 --protocol-add "${LISTENER}" 32 24444 --preview
[[ "$(liveSnapshot)" == "${baseline}" ]] || fail '预览或冲突请求改变运行部署'

rm -- "${FAKE_REALITY_FAIL_MARKER}"
xhttpFrontEdit 14 --xhttp-path-host "${LISTENER}" /new-xhttp ws.example.com --confirm PADM-DOCKER-EDIT
[[ -e "${FAKE_REALITY_FAIL_MARKER}" && "$(liveSnapshot)" == "${baseline}" ]] ||
    fail 'Nginx 路径变更启动失败后没有恢复 Xray、Nginx、规格和订阅'
xhttpFrontEdit 0 --xhttp-path-host "${LISTENER}" /new-xhttp ws.example.com --confirm PADM-DOCKER-EDIT
grep -qF 'location ^~ /new-xhttp/ {' "${nginx}" || fail '前置路径编辑未更新 Nginx'
xhttpFrontAssertLinks /new-xhttp auto null '' origin.example.com

xhttpFrontEdit 0 --port-alias "${LISTENER}" 34444 --confirm PADM-DOCKER-EDIT
xhttpFrontEdit 0 --xhttp-download "${LISTENER}" 34444 --confirm PADM-DOCKER-EDIT
jq -e 'any(.services.nginx.ports[]; . == "0.0.0.0:34444:8443/tcp") and .services.xray.ports == []' \
    "${root}/compose.json" >/dev/null || fail 'TLS 下行端口未复用 Nginx'

# 模拟旧部署中仍在运行的 SOCKS5 格式，两个受管文件均须原样保留。
xray="${root}/config/xray"
expectedXray="${TEST_ROOT}/flat-xray"
cp -a -- "${xray}" "${expectedXray}"
for file in users.base config.json; do
    jq -e '
      if any(.outbounds[]; .tag == "padm-socks5" and .settings.address == "192.0.2.1") then
        (.outbounds[] | select(.tag == "padm-socks5").settings) |= {servers:[{address,port,users:[{user,pass}]}]}
      else error("缺少扁平 SOCKS5 出站") end
    ' "${expectedXray}/${file}" >"${xray}/${file}"
done

# 模拟运行态容器边界，实际执行生产挂载校验、规格替换与主/分享订阅发布。
jq -c --arg root "${root}" --slurpfile spec "${spec}" '
  .services as $services | ["xray","nginx","subscription"] | to_entries | map(
    .value as $name | {Id:(.key | tostring)*64,RestartCount:0,
      State:{Status:"running",Running:true,Health:{Status:"healthy"},StartedAt:"2026-01-01T00:00:00Z"},
      Config:{Image:$spec[0].images[if $name == "subscription" then "ops" else $name end],
        Labels:{"com.docker.compose.project":"padm-docker","com.docker.compose.service":$name,
          "com.docker.compose.project.working_dir":$root,"com.docker.compose.project.config_files":($root+"/compose.json")}},
      Mounts:[$services[$name].volumes[] | {Type:"bind",Destination:.target,RW:(.read_only | not),
        Source:($root + (.source | ltrimstr("${PADM_DOCKER_ROOT}")))}]})
' "${root}/compose.json" >"${TEST_ROOT}/running-front"
runtimeBefore=$(sha256sum "${root}/"{config/xray/users.base,config/xray/config.json,config/nginx/default.conf,compose.json})
inodeBefore=$(stat -c '%d:%i' "${root}/data/subscription")
xmux='{"maxConnections":"2-4","hMaxRequestTimes":0,"hMaxReusableSecs":17}'
FAKE_XHTTP_RUNTIME="${TEST_ROOT}/running-front" xhttpFrontEdit 0 \
    --xhttp-connections "${LISTENER}" 2-4 0 17 --confirm PADM-DOCKER-EDIT
! grep -Eq '^compose .* (up|down|restart|stop) ' "${EVENTS}" && grep -q '容器未重建' "${STDOUT}" ||
    fail '协议 32 的 XMUX 专项修改重建了容器'
xhttpFrontAssertLinks /new-xhttp auto "${xmux}" 34444 origin.example.com
FAKE_XHTTP_RUNTIME="${TEST_ROOT}/running-front" xhttpFrontEdit 0 \
    --cdn-entry "${LISTENER}" 'edge.example.com,2001:0db8:0:0:0:0:0:32' --confirm PADM-DOCKER-EDIT
! grep -Eq '^compose .* (up|down|restart|stop) ' "${EVENTS}" && grep -q '容器未重建' "${STDOUT}" ||
    fail '协议 32 的 CDN 地址修改重建了容器'
xhttpFrontAssertLinks /new-xhttp auto "${xmux}" 34444 edge.example.com 2001:0db8:0:0:0:0:0:32
[[ "$(sha256sum "${root}/"{config/xray/users.base,config/xray/config.json,config/nginx/default.conf,compose.json})" == "${runtimeBefore}" &&
    "$(stat -c '%d:%i' "${root}/data/subscription")" == "${inodeBefore}" ]] ||
    fail '客户端修改改变运行配置或替换订阅目录'

# 文件名例外仅适用于 Xray 受管文件，不能忽略同名子目录文件的差异。
legacyXray="${TEST_ROOT}/legacy-xray"
cp -a -- "${xray}" "${legacyXray}"
mkdir -p -- "${expectedXray}/geo" "${legacyXray}/geo"
printf '%s\n' before >"${expectedXray}/geo/config.json"
printf '%s\n' after >"${legacyXray}/geo/config.json"
if dockerClientEditXrayMatches "${spec}" "${expectedXray}" "${legacyXray}"; then
    fail '原位编辑忽略了 Xray 子目录中的配置漂移'
fi
cp -- "${expectedXray}/geo/config.json" "${legacyXray}/geo/config.json"
dockerClientEditXrayMatches "${spec}" "${expectedXray}" "${legacyXray}" ||
    fail '原位编辑误拒一致的 Xray 子目录'
cp -- "${legacyXray}/config.json" "${TEST_ROOT}/legacy-xray.json"
jq '.log.loglevel = "debug"' "${TEST_ROOT}/legacy-xray.json" >"${legacyXray}/config.json"
if dockerClientEditXrayMatches "${spec}" "${expectedXray}" "${legacyXray}"; then
    fail '原位编辑忽略了旧 SOCKS5 之外的核心配置漂移'
fi
cat "${legacyXray}/config.json" >"${xray}/config.json"
drifted=$(liveSnapshot)
FAKE_XHTTP_RUNTIME="${TEST_ROOT}/running-front" xhttpFrontEdit 15 \
    --cdn-entry-clear "${LISTENER}" --confirm PADM-DOCKER-EDIT
grep -qF '核心账号或参数与完整规格不一致' "${STDERR}" || fail '未命中 Xray 配置漂移检查'
[[ "$(liveSnapshot)" == "${drifted}" ]] && ! grep -Eq '^compose .* (up|down|restart|stop) ' "${EVENTS}" ||
    fail '拒绝漂移时修改了运行配置、订阅或容器'
cat "${TEST_ROOT}/legacy-xray.json" >"${xray}/config.json"

diagnosticBaseline=$(snapshot)
diagnosticLog='2026/12/22 01:02:03.123456 [Info] [4040404040] transport/internet/splithttp: XHTTP is dialing to tcp:[2001:db8::32]:24444, mode packet-up, HTTP version 2, host ws.example.com'
FAKE_XHTTP_RUNTIME="${TEST_ROOT}/running-front" dockerProtocolCommand xhttp-diagnose "${LISTENER}" \
    --client-log-stdin <<<"${diagnosticLog}" >"${STDOUT}" 2>"${STDERR}"
jq -e --arg listener "${LISTENER}" '.entries | length == 1 and (.[0] |
    .listener_id == $listener and .protocol == 32 and .configured_mode == "auto" and
    .expected_mode == "packet-up" and .observed_mode == "packet-up" and .expected_download_http == "h2" and
    .expected_http == "h2" and .observed_http == "h2" and .observation == "matched" and .cdn_override and
    .checks == {xray_running:true,nginx_running:true,config_match:true})' "${STDOUT}" >/dev/null ||
    fail '协议 32 诊断未匹配 CDN 地址、Nginx、下行 ALPN 或客户端观测'
! grep -Eq '4040404040|XHTTP is dialing|fixture-client-password' "${STDOUT}" "${STDERR}" ||
    fail '协议 32 诊断暴露原始日志或账号凭据'
jq 'map(if .Config.Labels["com.docker.compose.service"] == "nginx" then .State.Health.Status = "unhealthy" else . end)' \
    "${TEST_ROOT}/running-front" >"${TEST_ROOT}/unhealthy-front"
cp -- "${nginx}" "${TEST_ROOT}/front-before-diagnosis.conf"
printf '\n# 漂移测试\n' >>"${nginx}"
FAKE_XHTTP_RUNTIME="${TEST_ROOT}/unhealthy-front" dockerProtocolCommand xhttp-diagnose "${LISTENER}" \
    >"${STDOUT}" 2>"${STDERR}"
cat "${TEST_ROOT}/front-before-diagnosis.conf" >"${nginx}"
jq -e '.entries[0] | .observation == "unavailable" and
    .checks == {xray_running:true,nginx_running:false,config_match:false}' "${STDOUT}" >/dev/null ||
    fail '协议 32 诊断漏报配置漂移或 Nginx 不健康'
[[ "$(snapshot)" == "${diagnosticBaseline}" ]] || fail '协议 32 诊断修改了部署或遗留私密候选'

xhttpFrontEdit 0 --protocol-add "${LISTENER}" 32 24445 --confirm PADM-DOCKER-EDIT
newId=$(jq -er --arg listener "${LISTENER}" '.core.protocols[] | select(.listener_id != $listener) |
  select(.id == 32 and .public_port == 24445 and .xhttp_front.backend_port != 31307 and
    .xhttp_front.tls_port != 8443 and .xhttp.download_port == null) | .listener_id' "${spec}") ||
    fail '增量新增 XHTTP TLS 重用了内部端口或继承了来源的下行绑定'
xhttpFrontEdit 0 --protocol-remove "${newId}" --confirm PADM-DOCKER-EDIT
jq -e --arg listener "${LISTENER}" '.tls.domain == "ws.example.com" and .subscription.enabled and
  (.core.protocols | map(.listener_id)) == [$listener]' "${spec}" >/dev/null ||
    fail '删除其他协议 32 入口破坏了现有证书和订阅'
xhttpFrontAssertLinks /new-xhttp auto "${xmux}" 34444 edge.example.com 2001:0db8:0:0:0:0:0:32
changed="${TEST_ROOT}/migrated.json"
dockerEditTlsDomainChange "${spec}" migrated.example.com "${changed}"
dockerConfigureSpecValidate "${changed}"
jq -e --slurpfile before "${spec}" '. == ($before[0] | .tls.domain = "migrated.example.com" |
  .core.protocols[0] |= (.xhttp.host = "migrated.example.com" | .xhttp_front.domain = .xhttp.host))' \
    "${changed}" >/dev/null || fail '迁移证书域名未同步 XHTTP Host 或改变了独立入口地址'
dockerGenerateNginxConfig "${changed}" "${TEST_ROOT}/migrated.conf"
grep -qF 'grpc_set_header Host migrated.example.com;' "${TEST_ROOT}/migrated.conf" || fail '迁移后 Nginx 仍发送旧 Host'
printf 'docker-xhttp-front-regression-ok\n'
