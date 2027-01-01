#!/usr/bin/env bash

# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/traffic.sh" || return 1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/renewal.sh" || return 1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/schedule.sh" || return 1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/reality-monitor.sh" || return 1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/geo.sh" || return 1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/control-sync.sh" || return 1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/control.sh" || return 1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/wireguard.sh" || return 1
# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/ssh-runtime.sh" || return 1

if [[ "${PADM_DOCKER_SERVICES_LOADED:-}" == "1" ]]; then
    return 0 2>/dev/null || exit 0
fi
PADM_DOCKER_SERVICES_LOADED=1

readonly PADM_DOCKER_CONTAINER_UID=10001
readonly PADM_DOCKER_CONTAINER_GID=10001
readonly PADM_DOCKER_SUBSCRIPTION_PORT=8081
readonly PADM_DOCKER_REGION_DEFAULT_DOMAINS='["domain:dl.google.com","domain:apple.com","domain:bing.com","domain:microsoft.com","domain:gstatic.com","domain:xn--ngstr-lra8j.com","domain:googleapis.com","domain:googleapis.cn"]'

readonly PADM_DOCKER_XRAY_SOCKS5_JQ='
  def xray_socks5($socks):
    {protocol:"socks", tag:"padm-socks5", settings:{
      address:$socks.server, port:$socks.port, user:$socks.username, pass:$socks.password}};
  def normalize_xray_socks5($socks):
    if $socks == null or (.outbounds | type) != "array" then .
    else
      {protocol:"socks", tag:"padm-socks5", settings:{servers:[{
        address:$socks.server, port:$socks.port,
        users:[{user:$socks.username, pass:$socks.password}]}]}} as $legacy |
      if [.outbounds[] | objects | select(.tag == $legacy.tag)] == [$legacy] then
        .outbounds |= map(if . == $legacy then xray_socks5($socks) else . end)
      else . end
    end;
'

readonly PADM_DOCKER_SING_BOX_COMPAT_JQ='
  def sing_box_warp($warp; $modern):
    {type:"wireguard", tag:"padm-warp", system:false, mtu:1280,
      address:[if $warp.family == "ipv4" then "172.16.0.2/32" else $warp.ipv6_address + "/128" end],
      private_key:$warp.private_key,
      peers:[{address:"162.159.192.1", port:2408, public_key:$warp.peer_public_key, reserved:$warp.reserved} +
        (if $modern then {} else {allowed_ips:["0.0.0.0/0", "::/0"]} end)]};
  def sing_box_tun($settings; $modern):
    {type:"tun", tag:"tun-in", interface_name:$settings.interface, address:[$settings.address],
      dns_mode:"disabled", auto_route:true, auto_redirect:true, strict_route:true} +
      (if $modern then {} else {stack:"system"} end);
  def replace_managed($before; $after):
    if type == "array" and ([.[] | objects | select(.tag == $before.tag)] == [$before]) then
      map(if . == $before then $after else . end)
    else . end;
  def normalize_sing_box($spec; $tun; $warp):
    (if $spec.routing.warp != null and has("endpoints") then
      .endpoints |= replace_managed(sing_box_warp($spec.routing.warp; ($warp | not));
        sing_box_warp($spec.routing.warp; $warp))
    else . end) |
    [$spec.host_integrations[]? | select(.type == "tun") | .settings] as $settings |
    if ($settings | length) == 1 and has("inbounds") then
      .inbounds |= replace_managed(sing_box_tun($settings[0]; ($tun | not)); sing_box_tun($settings[0]; $tun))
    else . end;
'

DOCKER_SPEC_VALIDATED_JSON=
DOCKER_SPEC_VALIDATED_MATRIX=
DOCKER_SPEC_VALIDATED_FLAGS=
export -n DOCKER_SPEC_VALIDATED_JSON DOCKER_SPEC_VALIDATED_MATRIX DOCKER_SPEC_VALIDATED_FLAGS
DOCKER_CONFIG_CANDIDATE=
DOCKER_CONFIG_BACKUP=
DOCKER_CONFIG_SWITCHED=0
DOCKER_CONFIG_IPV6_TOUCHED=0
DOCKER_CONFIG_STREAM_TRANSITION=0
DOCKER_CONFIG_STREAM_HOST_TRANSITION=0
DOCKER_WIREGUARD_INPUT=
DOCKER_CONFIG_WIREGUARD_MIGRATION=0
DOCKER_CONFIG_WIREGUARD_PARENT=
DOCKER_CONFIG_WIREGUARD_OLD=
DOCKER_CONFIG_WIREGUARD_NEW=
DOCKER_CONFIG_WIREGUARD_SOURCE=
export -n DOCKER_WIREGUARD_INPUT DOCKER_CONFIG_WIREGUARD_MIGRATION DOCKER_CONFIG_WIREGUARD_PARENT \
    DOCKER_CONFIG_WIREGUARD_OLD DOCKER_CONFIG_WIREGUARD_NEW DOCKER_CONFIG_WIREGUARD_SOURCE
DOCKER_CONFIG_RELEASE_INPUTS=
DOCKER_RECOVERY_INPUT=
export -n DOCKER_RECOVERY_INPUT
DOCKER_TLS_CANDIDATE=
DOCKER_TLS_BACKUP=
DOCKER_TLS_SWITCHED=0
DOCKER_ACME_STOPPED=()
DOCKER_ACME_CONTAINER=
DOCKER_ACME_BOOTSTRAP_CONTAINER=
DOCKER_ACME_PORT_PUBLISH=0
DOCKER_ACME_RECOVERY=
DOCKER_ACME_RUNNING=null
DOCKER_ACME_WEBROOT=
DOCKER_ACME_WEBROOT_INODE=
DOCKER_ACME_DIAGNOSTIC=

dockerConfigureSchemaFile() {
    printf '%s\n' "${DOCKER_BUNDLE_SOURCE_ROOT}/docker/contracts/configure.schema.json"
}

dockerFeatureMatrixFile() {
    printf '%s\n' "${DOCKER_BUNDLE_SOURCE_ROOT}/docker/contracts/features.json"
}

dockerConfigureSpecValidate() {
    local specFile=$1 schemaFile matrixFile validation hasControlSync hasControl hasSsh
    local specInput specJson matrixJson validationFilter hasCdnEntries hasPortAliases hasRelay hasRouting hasSite hasAccounts
    local snapshot protocolPrefix=if hasReality hasTrojan hasFallbackTls hasHy2 hasAnyTls
    local hasNaive hasShadowsocks hasTuic hasGrpcTls hasWebsocket
    local hasHostIntegrations hasRealityStream hasTls hasPortHopping
    schemaFile=$(dockerConfigureSchemaFile) || return 1
    matrixFile=$(dockerFeatureMatrixFile) || return 1
    [[ -f "${specFile}" && ! -L "${specFile}" && -s "${specFile}" ]] || {
        dockerError "配置规格不是安全的普通文件: ${specFile}"
        return 1
    }
    # 同一次解析同时产生规范化规格与分支标记，后续校验不重新读取可变源文件。
    specInput=$(jq -enrc --slurpfile schema "${schemaFile}" \
        --slurpfile matrix "${matrixFile}" --slurpfile spec "${specFile}" '
      $spec |
      if length == 1 and (.[0] | type) == "object" then
        .[0] as $spec | ($spec | tojson),
        ([$spec | has("cdn_entries"), has("port_aliases"), has("relay"),
          has("routing"), has("site"), has("accounts"),
          .host_integrations != [], has("reality_stream"),
          ((has("tls") and .tls == null) | not), has("port_hopping")] +
          ($spec |
            if (.core | type) != "object" then [range(10) | true]
            elif (.core.protocols | type) != "array" then [range(10) | true]
            elif all(.core.protocols[];
              if type == "object" then (.id | type) == "number" else false end) then
              [.core.protocols[].id] as $ids | [
                any($ids[]; . == 1 or . == 2 or . == 26 or . == 32),
                any($ids[]; . == 28), any($ids[]; . == 27 or . == 29),
                any($ids[]; . == 3), any($ids[]; . == 4), any($ids[]; . == 5),
                any($ids[]; . == 30), any($ids[]; . == 31),
                any($ids[]; . == 24 or . == 25),
                any($ids[]; . == 21 or . == 22 or . == 23)
              ]
            else [range(10) | true] end) | map(tostring) | join("|"))
      else false end
    ' 2>/dev/null) || {
        if [[ "$?" -eq 1 ]]; then
            dockerError '配置规格必须是单个 JSON 对象'
        else
            dockerError '配置规格或阶段 4 契约不是有效 JSON'
        fi
        return 1
    }
    specJson=${specInput%$'\n'*}
    IFS='|' read -r hasCdnEntries hasPortAliases hasRelay hasRouting hasSite hasAccounts \
        hasHostIntegrations hasRealityStream hasTls hasPortHopping \
        hasReality hasTrojan hasFallbackTls hasHy2 hasAnyTls hasNaive hasShadowsocks \
        hasTuic hasGrpcTls hasWebsocket \
        <<<"${specInput##*$'\n'}"
    # 缺失字段的条件恒为 true；保留存在字段的完整原条件与原执行顺序。
    validationFilter='
      def exact($keys): type == "object" and ((keys_unsorted | sort) == ($keys | sort));
      def port: type == "number" and floor == . and . >= 1 and . <= 65535;
      def hostname: type == "string" and test("^(?=.{1,253}$)(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.)+[A-Za-z]{2,63}$");
      def routing_selector:
        type == "string" and . == ascii_downcase and
        if startswith("full:") or startswith("domain:") then
          (split(":") as $parts | ($parts | length) == 2 and ($parts[1] | hostname))
        elif startswith("keyword:") then test("^keyword:[a-z0-9._-]{1,253}$")
        else test("^geosite:[a-z0-9][a-z0-9_-]{0,63}$") end;
      def ipv4: type == "string" and (split(".") as $parts |
        ($parts | length) == 4 and all($parts[]; test("^[0-9]{1,3}$") and (tonumber <= 255)));
      def ipv6: type == "string" and contains(":") and test("^[A-Fa-f0-9:]+$");
      def routing_ipv4:
        type == "string" and (split(".") as $parts |
          ($parts | length) == 4 and
          all($parts[]; test("^(0|[1-9][0-9]{0,2})$") and tonumber <= 255));
      def routing_ipv6:
        type == "string" and contains(":") and (test(":::") | not) and
        (split("::") as $halves |
          ($halves | length) <= 2 and
          all($halves[]; . == "" or test("^(?:[A-Fa-f0-9]{1,4}:)*[A-Fa-f0-9]{1,4}$")) and
          ([ $halves[] | split(":")[] | select(. != "") ] as $parts |
            if ($halves | length) == 2 then ($parts | length) < 8
            else ($parts | length) == 8 end));
      def routing_ip_selector:
        type == "string" and (. == "geoip:cn" or
          (split("/") as $parts | ($parts | length) <= 2 and
            ($parts[0] | routing_ipv4 or routing_ipv6) and
            if ($parts | length) == 2 then
              ($parts[1] | test("^(0|[1-9][0-9]{0,2})$") and
                tonumber <= (if ($parts[0] | contains(":")) then 128 else 32 end))
            else true end));
      # 宿主后端只接受可路由字面地址或 Docker 宿主别名，不能把容器回环当宿主。
      def host_address:
        . == "host.docker.internal" or
        (type == "string" and
          (if contains(":") then
            test("^(?:[23][A-Fa-f0-9]{3}|[fF][cCdD][A-Fa-f0-9]{2}):") and
            (split("::") as $halves |
              ($halves | length) <= 2 and
              all($halves[]; . == "" or test("^(?:[A-Fa-f0-9]{1,4}:)*[A-Fa-f0-9]{1,4}$")) and
              ([ $halves[] | split(":")[] | select(. != "") ] as $parts |
                all($parts[]; test("^[A-Fa-f0-9]{1,4}$")) and
                (if ($halves | length) == 2 then ($parts | length) < 8
                 else ($parts | length) == 8 end))) and
            (test(":::") | not)
           else
            split(".") as $parts |
            ($parts | length) == 4 and
            all($parts[]; test("^(0|[1-9][0-9]{0,2})$") and tonumber <= 255) and
            ($parts[0] | tonumber) > 0 and ($parts[0] | tonumber) < 224 and
            $parts[0] != "127" and ($parts[0:2] != ["169", "254"])
           end));
      def server: hostname or ipv4 or ipv6;
      def uuid: type == "string" and length == 36 and test("^[a-f0-9]{8}-[a-f0-9]{4}-[1-5][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$");
      def name: type == "string" and test("^[A-Za-z0-9._~@+=:-]{1,64}$");
      def wireguard_key: type == "string" and length == 44 and test("^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$");
      def families: type == "array" and length >= 1 and length <= 2 and
        (unique | length) == length and all(.[]; . == "ipv4" or . == "ipv6");
      def transports: if .id == 30 then "tcp", "udp" elif .id == 3 or .id == 31 then "udp" else "tcp" end;
      def image: type == "string" and test("^[a-z0-9][a-z0-9._/:@-]*:[A-Za-z0-9._-]+@sha256:[a-f0-9]{64}$");
      def safe_names($max): type == "array" and length <= $max and
        (unique | length) == length and all(.[]; type == "string" and test("^[A-Za-z0-9._:/-]{1,128}$"));
      def protocol_base: (.server | server) and (.public_port | port) and
        (.address_families | families) and (.name | name) and (.uuid | uuid);
      def listener_id: type == "string" and test("^entry-[a-z0-9][a-z0-9-]{0,47}$");
      def ss_key: type == "string" and length == 24 and test("^[A-Za-z0-9+/]{21}[AQgw]==$");
      def bandwidth: type == "number" and floor == . and . >= 1 and . <= 1000000;
      def duration: type == "string" and test("^[1-9][0-9]{0,5}(ms|s|m|h)$") and
        (explode | all(. > 32 and . != 127));
      def xhttp_value($min; $max):
        if type == "number" then floor == . and . >= $min and . <= $max
        elif type == "string" then
          test("^(0|[1-9][0-9]{0,9})-(0|[1-9][0-9]{0,9})\\z") and
          (split("-") | map(tonumber) |
            .[0] >= $min and .[0] <= .[1] and .[1] <= $max)
        else false end;
      def masquerade: type == "string" and length <= 2048 and
        (. == "" or . == "local" or (test("^https://(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.)+[A-Za-z]{2,63}(?:/[A-Za-z0-9._~/-]*)?$") and
          (ltrimstr("https://") | split("/")[0] | hostname))) and
        (explode | all(. > 32 and . != 127));
      (if length == 1 and (.[0] | type == "object") then .[0]
       else error("配置规格必须是单个 JSON 对象") end) |
      . as $request |
      ($matrix[0]) as $features |
      (([.. | strings] | all(.[]; explode | all(. >= 32 and . != 127))) and
      exact(["schema_version", "release", "core", "tls", "subscription", "images", "host_integrations"] +
        (if has("reality_stream") then ["reality_stream"] else [] end) +
        (if has("accounts") then ["accounts"] else [] end) +
        (if has("control_sync") then ["control_sync"] else [] end) +
        (if has("control") then ["control"] else [] end) +
        (if has("relay") then ["relay"] else [] end) +
        (if has("port_aliases") then ["port_aliases"] else [] end) +
        (if has("cdn_entries") then ["cdn_entries"] else [] end) +
        (if has("routing") then ["routing"] else [] end) +
        (if has("site") then ["site"] else [] end) +
        (if has("port_hopping") then ["port_hopping"] else [] end)) and
      (.schema_version == 1 or .schema_version == 2 or .schema_version == 3) and
    '
    validationFilter+='
      (if has("port_hopping") then
        .schema_version == 3 and .core.type == "sing-box" and
        .core.secondary_type == null and (.core.protocols | length) == 1 and
        .host_integrations == [] and (has("port_aliases") | not) and (has("control") | not) and
        (has("relay") | not) and .subscription.enabled == false and .tls.http01 != true and
        (has("reality_stream") | not) and
        (.port_hopping | exact(["listener_id","range_start","range_end","ipv4","ipv6"]) and
          (.range_start | port) and (.range_end | port) and .range_start <= .range_end and
          (.ipv4 | routing_ipv4) and (.ipv6 | routing_ipv6) and
          (.listener_id | listener_id)) and
        (.core.protocols[0] | (.id == 3 or .id == 31) and .core == "sing-box" and
          (.address_families | sort) == ["ipv4","ipv6"] and
          .listener_id == $request.port_hopping.listener_id and
          (.public_port < $request.port_hopping.range_start or
           .public_port > $request.port_hopping.range_end))
       else true end) and
    '
    if [[ "${hasCdnEntries}" == true ]]; then
        validationFilter+='
      (if has("cdn_entries") then
        .schema_version == 3 and
        (.cdn_entries | type == "array" and length >= 1 and length <= 16 and
          ([.[].listener_id] | length == (unique | length)) and
          all(.[]; exact(["listener_id", "addresses"]) and
            (.listener_id as $id |
              [$request.core.protocols[] | select(.listener_id == $id)] as $entries |
              ($entries | length) == 1 and
              ($entries[0].id == 2 or $entries[0].id == 21 or $entries[0].id == 22 or $entries[0].id == 23 or
               $entries[0].id == 24 or $entries[0].id == 25 or $entries[0].id == 32)) and
            (.addresses | type == "array" and length >= 1 and length <= 16 and
              length == (unique | length) and
              all(.[]; hostname or routing_ipv4 or routing_ipv6))))
       else true end) and
    '
    fi
    if [[ "${hasPortAliases}" == true ]]; then
        validationFilter+='
      (if has("port_aliases") then
        .schema_version == 3 and
        (.port_aliases | type == "array" and length >= 1 and length <= 16 and
          length == (unique | length) and
          ([.[] | select(.share_default == true) | .listener_id] | length == (unique | length)) and
          all(.[]; exact(["listener_id", "public_port"] +
              (if has("share_default") then ["share_default"] else [] end)) and
            (if has("share_default") then .share_default == true else true end) and (.public_port | port) and
            (.listener_id as $id | [$request.core.protocols[] | select(.listener_id == $id)] | length == 1))) and
        all(.host_integrations[]; .type == "wireguard" or .type == "fail2ban-control") and
        .reality_stream.host_website.network_mode != "host" and
        # 别名只占宿主发布端口；共享 SNI 入口的两个基础记录先去重。
        (([.core.protocols[] | transports as $transport |
          (if $request.reality_stream != null and
            (.listener_id == $request.reality_stream.listener_id or .listener_id == $request.reality_stream.website_listener_id)
           then 443 else .public_port end) as $port | [$port, $transport]] | unique) as $base |
        ([$request.port_aliases[] as $alias |
          $request.core.protocols[] | select(.listener_id == $alias.listener_id) |
          transports as $transport | [$alias.public_port, $transport]]) as $aliases |
        ($base + $aliases +
          [if $request.relay.http != null then [$request.relay.http.port, "tcp"] else empty end] +
          [if $request.tls.http01 == true then [80, "tcp"] else empty end] +
          [if $request.control != null then [$request.control.listen.port, "tcp"] else empty end]) as $published |
        ($published | length) == ($published | unique | length))
       else true end) and
    '
    fi
    if [[ "${hasRelay}" == true ]]; then
        validationFilter+='
      (if has("relay") then
        .schema_version == 3 and
        (.relay | exact(["http"]) and
          (.http | exact(["core", "port", "address_families", "username", "password", "source_ips"]) and
            .core == "xray" and
            (.core == $request.core.type or
              ($request.core.secondary_type != null and .core == $request.core.secondary_type)) and
            (.port | port) and (.address_families | families) and
            all([.username, .password][];
              type == "string" and length >= 1 and length <= 255 and
              (explode | all(. >= 33 and . <= 126))) and
            (.username | contains(":") | not) and
            (.source_ips | type == "array" and length >= 1 and length <= 256 and
              length == (unique | length) and
              all(.[]; . != "geoip:cn" and routing_ip_selector)))) and
        all(.host_integrations[]; .type != "tun" and .type != "tproxy" and .type != "redirect") and
        (.relay.http.port as $port |
          all(.core.protocols[]; .public_port != $port and
            (.websocket // .httpupgrade // .grpc_tls // .xhttp_front).backend_port != $port and
            (.websocket // .httpupgrade // .grpc_tls // .xhttp_front).tls_port != $port and
            .fallback_tls.http_port != $port and .fallback_tls.http2_port != $port) and
          $port != 10085 and $port != 10087 and
          (.tls.http01 != true or $port != 80) and
          .control.listen.port != $port and
          (.reality_stream == null or ($port != 443 and $port != 15443)) and
          .reality_stream.host_website.port != $port)
       else true end) and
    '
    fi
    if [[ "${hasRouting}" == true ]]; then
        validationFilter+='
      (if has("routing") then
        .schema_version == 3 and
        (.routing | type == "object" and length >= 1 and
          exact((if has("socks5") then ["socks5"] else [] end) +
            (if has("dns") then ["dns"] else [] end) +
            (if has("hosts") then ["hosts"] else [] end) +
            (if has("direct") then ["direct"] else [] end) +
            (if has("block") then ["block"] else [] end) +
            (if has("block_ips") then ["block_ips"] else [] end) +
            (if has("block_bt") then ["block_bt"] else [] end) +
            (if has("region") then ["region"] else [] end) +
            (if has("warp") then ["warp"] else [] end) +
            (if has("ipv6") then ["ipv6"] else [] end)) and
          (if has("socks5") then
          (.socks5 | exact(["server", "port", "username", "password"] +
              if has("domains") then ["domains"] else [] end) and
            (.server | host_address and . != "host.docker.internal") and
            (.port | port) and
            (.username | type == "string" and length >= 1 and length <= 255 and
              (explode | all(. >= 33 and . <= 126))) and
            (.password | type == "string" and length >= 1 and length <= 255 and
              (explode | all(. >= 33 and . <= 126))) and
            (if has("domains") then
              (.domains | type == "array" and length >= 1 and length <= 256 and
                length == (unique | length) and all(.[]; routing_selector))
             else true end))
           else true end) and
          (if has("dns") then
            (.dns | exact(["server", "port", "domains"]) and
              (.server | host_address and . != "host.docker.internal") and (.port | port) and
              (.domains | type == "array" and length >= 1 and length <= 256 and
                length == (unique | length) and all(.[]; routing_selector)))
           else true end) and
          (if has("hosts") then
            (.hosts | type == "object" and length >= 1 and length <= 256 and
              all(to_entries[]; (.key | hostname and . == ascii_downcase) and
                (.value | host_address and . != "host.docker.internal")))
           else true end) and
          (. as $routing |
            all(["direct", "block"][]; . as $kind |
              ($routing | has($kind) | not) or
              ($routing[$kind] | exact(["domains"]) and
                (.domains | type == "array" and length >= 1 and length <= 256 and
                  length == (unique | length) and all(.[]; routing_selector))))) and
          (if has("block_ips") then
            (.block_ips | exact(["ips"] + if has("resolve_domains") then ["resolve_domains"] else [] end) and
              (if has("resolve_domains") then .resolve_domains == true else true end) and
              (.ips | type == "array" and length >= 1 and length <= 256 and
                length == (unique | length) and all(.[]; routing_ip_selector))) and
            (if .block_ips.resolve_domains == true then
              $request.core.type == "sing-box" and $request.core.secondary_type == null else true end)
           else true end) and
          (if has("block_bt") then .block_bt == true else true end) and
          (if has("region") then
            (.region | exact(["mode", "allow_domains"]) and
              (.mode == "both" or .mode == "domain" or .mode == "ip") and
              (.allow_domains | type == "array" and length <= 256 and
                length == (unique | length) and all(.[]; routing_selector)))
           else true end) and
          (if has("ipv6") then
            (.ipv6 | exact(["mode", "domains"]) and
              (.mode == "selective" or .mode == "global") and
              (.domains | type == "array" and length <= 256 and
                length == (unique | length) and all(.[]; routing_selector)) and
              (if .mode == "selective" then (.domains | length >= 1) else .domains == [] end)) and
            (if .ipv6.mode == "global" and .socks5 != null then
              (.socks5 | has("domains")) else true end)
           else true end) and
          (if has("warp") then
            (.warp | exact(["mode", "family", "private_key", "peer_public_key", "ipv6_address", "reserved", "domains"]) and
              (.mode == "selective" or .mode == "global") and
              (.family == "ipv4" or .family == "ipv6") and
              (.private_key | wireguard_key) and (.peer_public_key | wireguard_key) and
              (.ipv6_address | type == "string" and contains(":") and host_address) and
              (.reserved | type == "array" and length == 3 and
                all(.[]; type == "number" and floor == . and . >= 0 and . <= 255)) and
              (.domains | type == "array" and length <= 256 and
                length == (unique | length) and all(.[]; routing_selector)) and
              (if .mode == "selective" then (.domains | length >= 1) else .domains == [] end)) and
            (if .warp.mode == "global" then
              .ipv6.mode != "global" and
              (if .socks5 != null then (.socks5 | has("domains")) else true end)
             else true end)
           else true end)) and
        all(.host_integrations[]; .type != "tun" and .type != "tproxy" and .type != "redirect")
       else true end) and
    '
    fi
    if [[ "${hasSite}" == true ]]; then
        validationFilter+='
      (if has("site") then
        .schema_version == 3 and
        any(.core.protocols[]; .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 29 or
          (.id == 3 and $request.site.mode == "static")) and
        (.site |
          if .mode == "default" or .mode == "static" then exact(["mode"])
          elif .mode == "redirect" then exact(["mode", "url"]) and
            (.url | type == "string" and length <= 2048 and
              test("^https?://(?:[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?|\\[[A-Fa-f0-9:]+\\])(?::(?:[1-9][0-9]{0,3}|[1-5][0-9]{4}|6[0-4][0-9]{3}|65[0-4][0-9]{2}|655[0-2][0-9]|6553[0-5]))?(?:[/?#][A-Za-z0-9._~:/?#@!&(),%+=-]*)?$"))
          else false end)
       else true end) and
    '
    fi
    if [[ "${hasAccounts}" == true ]]; then
        validationFilter+='
      (if has("accounts") then
        .schema_version == 3 and
        (.accounts | type == "array" and length >= 1 and length <= 256 and
          ([.[].id] | unique | length) == length and
          ([.[].uuid] | unique | length) == length and
          ([.[].password] | unique | length) == length and
          ([.[].shadowsocks_password | select(. != null)] |
            length == (unique | length))) and
        all(.accounts[];
          . as $account |
          exact(["id", "name", "enabled", "uuid", "password", "shadowsocks_password", "listeners"]) and
          (.id | uuid) and (.uuid | uuid) and
          all($request.accounts[]; .id == $account.id or .id != $account.uuid) and
          (.name | type == "string" and length >= 1 and length <= 64) and
          (.enabled | type == "boolean") and
          (.password | type == "string" and test("^[A-Za-z0-9._~@+=:-]{16,128}$")) and
          all($request.core.protocols[];
            .uuid != $account.id and .uuid != $account.uuid and .uuid != $account.password and
            (.id != 30 or (.shadowsocks.user_password != $account.shadowsocks_password and
              .shadowsocks.server_password != $account.shadowsocks_password))) and
          (.listeners | type == "array" and length >= 1 and length <= 16 and
            length == (unique | length) and
            all(.[]; . as $id | any($request.core.protocols[]; .listener_id == $id))) and
          (if any($request.core.protocols[]; .id == 30 and
            (.listener_id as $id | $account.listeners | index($id)) != null) then
            (.shadowsocks_password | ss_key)
           else .shadowsocks_password == null end))
       else true end) and
    '
    fi
    validationFilter+='
      (if has("reality_stream") then .schema_version == 3 else true end) and
    '
    if [[ "${hasRealityStream}" == true ]]; then
        validationFilter+='
      (if .reality_stream != null then
        [.core.protocols[] | select(.listener_id == $request.reality_stream.listener_id)] as $realities |
        [.core.protocols[] | select(.listener_id == $request.reality_stream.website_listener_id)] as $websites |
        $realities[0] as $reality | $websites[0] as $website |
          (.reality_stream | .listener_id | type == "string") and
          ($realities | length) == 1 and
        $reality.core == "xray" and ($reality.id == 1 or $reality.id == 2) and
          (if .reality_stream | has("host_website") then
            (.reality_stream | exact(["listener_id", "host_website"]) and
              (.host_website | exact(["domains", "address", "port"] +
                  if has("network_mode") then ["network_mode"] else [] end) and
                (if has("network_mode") then
                  .network_mode == "host" and (.address == "127.0.0.1" or .address == "::1")
                 else (.address | host_address) end) and
                (.port | port) and .port != 443 and .port != 15443 and
                (.domains | type == "array" and length >= 1 and length <= 16 and
                  (unique | length) == length and
                  all(.[]; hostname and . == ascii_downcase)))) and
            all(.reality_stream.host_website.domains[];
              . != ($reality.reality.server_name | ascii_downcase)) and
            all(.core.protocols[]; .public_port != $request.reality_stream.host_website.port) and
            (if .reality_stream.host_website.network_mode == "host" then
              all(.core.protocols[]; .public_port != 15443 or .listener_id == $reality.listener_id)
             else true end) and
            # 同一 SNI 不得同时指向宿主站点和受管 TLS，避免悄悄绕过协议/订阅入口。
            all(.core.protocols[] | select(.id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32);
              ((.websocket // .httpupgrade // .grpc_tls // .xhttp_front).domain | ascii_downcase) as $domain |
              ($request.reality_stream.host_website.domains | index($domain)) == null)
           else
            (.reality_stream | exact(["listener_id", "website_listener_id"]) and
              (.website_listener_id | type == "string")) and
            ($websites | length) == 1 and
            ($website.id == 21 or $website.id == 22 or $website.id == 23 or $website.id == 24 or $website.id == 25) and
            ($reality.server | ascii_downcase) == ($website.server | ascii_downcase) and
            ($reality.address_families | sort) == ($website.address_families | sort) and
            ($reality.reality.server_name | ascii_downcase) !=
              (($website.websocket // $website.httpupgrade // $website.grpc_tls).domain | ascii_downcase)
           end) and
        .host_integrations == [] and
        all(.core.protocols[]; .public_port != 443 or
          .listener_id == $reality.listener_id or .listener_id == $website.listener_id)
       else true end) and
    '
    fi
    validationFilter+='
      (.release | exact(["version", "manifest_sha256", "signature_identity"]) and
        (.version | type == "string" and length > 0) and
        (.manifest_sha256 | test("^[a-f0-9]{64}$")) and
        (.signature_identity | type == "string" and length > 0)) and
      (.core | exact(["type", "protocols"] +
          if $request.schema_version == 3 then ["secondary_type"] else [] end) and
        (.type == "xray" or .type == "sing-box") and
        (.protocols | type == "array" and length >= 1 and
          (if $request.schema_version == 1 then length <= 2 and
            ([.[].id] | unique | length) == length
           else length <= 16 and ([.[].listener_id] | unique | length) == length end) and
          ([.[].public_port] | unique | length) == length)) and
      (if .schema_version == 3 then
        (.core.secondary_type == null or
          (.core.secondary_type != .core.type and
            (.core.secondary_type == "xray" or .core.secondary_type == "sing-box"))) and
        any(.core.protocols[]; .core == $request.core.type) and
        (if .core.secondary_type != null then
          any(.core.protocols[]; .core == $request.core.secondary_type) and .host_integrations == []
         else true end) and
        all(.core.protocols[]; .core == $request.core.type or
          ($request.core.secondary_type != null and .core == $request.core.secondary_type))
       else true end) and
      all(.core.protocols[];
        protocol_base and
        (if $request.schema_version >= 2 then
          (.listener_id | listener_id) or
          (.id == 1 and .listener_id == "vless-reality") or
          (.id == 21 and .listener_id == "vless-ws")
         else true end) and
    '
    # 协议分支只拼接固定原文；未知 ID 仍进入 else false，畸形输入保留全部分支。
    if [[ "${hasReality}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 1 or .id == 2 or .id == 26 or .id == 32 then
          (if .id == 32 then
            $request.schema_version == 3 and
            exact(["id","core","listener_id","server","public_port","address_families","name","uuid","xhttp_front","xhttp"]) and
            (.xhttp_front | exact(["domain","backend_port","tls_port"]) and
              (.domain | hostname) and (.backend_port | port) and (.tls_port | port) and .tls_port != 8080) and
            .xhttp.host == .xhttp_front.domain and
            (.xhttp.path | ltrimstr("/") | rtrimstr("/") | split("/") |
              length > 0 and .[0] != "subscriptions" and .[0] != ".well-known" and
              all(.[]; . != "" and . != "." and . != ".."))
          else
          exact(["id", "server", "public_port", "address_families", "name", "uuid", "reality"] +
            if $request.schema_version >= 2 then ["listener_id"] else [] end +
            if $request.schema_version == 3 then ["core"] else [] end +
            (if has("vless_encryption") then ["vless_encryption"] else [] end) +
            if .id == 2 then ["xhttp"] elif .id == 26 then ["grpc"] else [] end) and
          (if .id == 1 then true else $request.schema_version == 3 end) and
          (if has("vless_encryption") then
            $request.schema_version == 3 and .core == "xray" and (.id == 1 or .id == 2) and
            (.vless_encryption | exact(["decryption", "encryption"]) and
              (.decryption | type == "string" and
                test("^mlkem768x25519plus\\.native\\.600s\\.[A-Za-z0-9_-]{85}[AQgw](?![\\s\\S])")) and
              (.encryption | type == "string" and
                test("^mlkem768x25519plus\\.native\\.0rtt\\.[A-Za-z0-9_-]{1578}[AEIMQUYcgkosw048](?![\\s\\S])")))
           else true end) and
          (if .reality | has("mldsa65_seed") or has("mldsa65_verify") then
            $request.schema_version == 3 and .core == "xray" and
            (.reality | has("mldsa65_seed") and has("mldsa65_verify") and
              (.mldsa65_seed | type == "string" and test("^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]\\z")) and
              (.mldsa65_verify | type == "string" and test("^[A-Za-z0-9_-]{2602}[AEIMQUYcgkosw048]\\z")))
           else true end) and
          (.reality | exact(["server_name", "target_host", "target_port", "private_key", "public_key", "short_id"] +
            (if has("mldsa65_seed") then ["mldsa65_seed","mldsa65_verify"] else [] end)) and
            (.server_name | hostname) and (.target_host | hostname) and (.target_port | port) and
            (.private_key | test("^[A-Za-z0-9_-]{43}$")) and
            (.public_key | test("^[A-Za-z0-9_-]{43}$")) and
            (.short_id | test("^(?:[a-f0-9]{2}){1,8}$")))
          end) and
          (if .id == 2 or .id == 32 then
             .core == "xray" and
             (. as $entry |
             (.xhttp | exact(["path", "host", "mode"] +
                 (if has("xmux") then ["xmux"] else [] end) +
                 (if has("xPaddingBytes") then ["xPaddingBytes"] else [] end) +
                 (if has("noGRPCHeader") then ["noGRPCHeader"] else [] end) +
                 (if has("noSSEHeader") then ["noSSEHeader"] else [] end) +
                 (if has("headers") then ["headers"] else [] end) +
                 (if has("download_port") then ["download_port"] else [] end) +
                 (if has("download") then ["download"] else [] end) +
                 ([keys[] | select(. == "scMaxEachPostBytes" or . == "scMinPostsIntervalMs" or
                   . == "scMaxBufferedPosts" or . == "scStreamUpServerSecs")])) and
               (.path | type == "string" and test("^/[A-Za-z0-9._~/-]{1,128}$") and
                 (explode | all(. > 32 and . != 127))) and
               (.host | hostname and (explode | all(. > 32 and . != 127))) and
               (.mode == "auto" or .mode == "packet-up" or .mode == "stream-up") and
               (has("download_port") and has("download") | not) and
               (if has("download_port") then
                 (.download_port | port) and
                 (.download_port as $port |
                   any($request.port_aliases[]?; .listener_id == $entry.listener_id and
                     .public_port == $port and .share_default != true))
                else true end) and
               (if has("download") then
                 (.download | exact(["address","port","security","server_name","host","path","mode"] +
                     if .security == "tls" then ["alpn"] else ["public_key","short_id"] end) and
                   (.address | (hostname or routing_ipv4 or routing_ipv6) and
                     (explode | all(. > 32 and . != 127))) and (.port | port) and
                   (.server_name | hostname and (explode | all(. > 32 and . != 127))) and
                   (.host | hostname and (explode | all(. > 32 and . != 127))) and
                   (.path | type == "string" and test("^/[A-Za-z0-9._~/-]{1,128}\\z")) and
                   (.mode == "auto" or .mode == "stream-one" or .mode == "packet-up" or .mode == "stream-up") and
                   (if .security == "tls" then .alpn == ["h2"] or .alpn == ["h3"]
                    elif .security == "reality" then
                      (.public_key | type == "string" and test("^[A-Za-z0-9_-]{43}\\z")) and
                      (.short_id | type == "string" and test("^(?:[a-f0-9]{2}){1,8}\\z"))
                    else false end))
                else true end) and
               (if has("xmux") then
                 (.xmux | (if has("maxConnections") then "maxConnections" else "maxConcurrency" end) as $limit |
                   exact([$limit, "hMaxRequestTimes", "hMaxReusableSecs"]) and
                   (.[$limit] | xhttp_value(1; 2147483647)) and
                   (.hMaxRequestTimes | xhttp_value(0; 2147483647)) and
                   (.hMaxReusableSecs | xhttp_value(0; 2147483647)))
                else true end) and
               (if has("xPaddingBytes") then (.xPaddingBytes | xhttp_value(1; 4096)) else true end) and
               (if has("noGRPCHeader") then (.noGRPCHeader | type == "boolean") else true end) and
               (if has("noSSEHeader") then (.noSSEHeader | type == "boolean") else true end) and
               (if has("headers") then
                 (.headers | type == "object" and length >= 1 and length <= 8 and
                   (keys | map(ascii_downcase) as $names |
                     ($names | unique | length) == ($names | length)) and
                   all(to_entries[];
                     (.key | test("^[A-Za-z0-9][A-Za-z0-9-]{0,63}\\z")) and
                     ((.key | ascii_downcase) as $name |
                       ["host","content-length","transfer-encoding","connection","keep-alive",
                         "proxy-connection","upgrade","te","trailer","content-type","referer"] |
                       index($name) | not)) and
                   all(to_entries[];
                     .value | type == "string" and length <= 256 and
                     (explode | all(. >= 32 and . <= 126))))
               else true end) and
               all(to_entries[] | select(.key == "scMaxEachPostBytes" or
                 .key == "scMinPostsIntervalMs" or .key == "scMaxBufferedPosts");
                 .value | type == "number" and floor == . and . >= 0 and . <= 2147483647) and
               (if has("scStreamUpServerSecs") then (.scStreamUpServerSecs | xhttp_value(0; 2147483647)) else true end)))
           elif .id == 26 then
             (.grpc | exact(["service_name"]) and
               (.service_name | type == "string" and test("^[A-Za-z0-9._-]{1,64}$") and
                 (explode | all(. > 32 and . != 127))))
           else true end)
    '
        protocolPrefix=elif
    fi
    if [[ "${hasTrojan}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 28 then
          $request.schema_version == 3 and
          (.core == "xray" or .core == "sing-box") and
          exact(["id", "core", "listener_id", "server", "public_port", "address_families", "name", "uuid", "trojan"]) and
          (.trojan | exact(["domain"]) and
            (.domain | hostname and (explode | all(. > 32 and . != 127))))
    '
        protocolPrefix=elif
    fi
    if [[ "${hasFallbackTls}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 27 or .id == 29 then
          $request.schema_version == 3 and .core == "xray" and
          exact(["id", "core", "listener_id", "server", "public_port", "address_families", "name", "uuid", "fallback_tls"]) and
          (.fallback_tls | exact(["domain", "http_port", "http2_port"] +
              if has("alpn") then ["alpn"] else [] end) and
            (.domain | hostname) and (.http_port | port) and (.http2_port | port) and
            .http_port != .http2_port and
            (if has("alpn") then
              .alpn == ["h2", "http/1.1"] or .alpn == ["http/1.1", "h2"] or .alpn == ["http/1.1"]
             else true end))
    '
        protocolPrefix=elif
    fi
    if [[ "${hasHy2}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 3 then
          $request.schema_version == 3 and .core == "sing-box" and
          exact(["id", "core", "listener_id", "server", "public_port", "address_families", "name", "uuid", "hy2"]) and
          (.hy2 | exact(["domain", "bandwidth_mode", "up_mbps", "down_mbps", "obfs", "masquerade"]) and
            (.domain | hostname and (explode | all(. > 32 and . != 127))) and
            (.bandwidth_mode == "bbr" or .bandwidth_mode == "brutal") and
            (.up_mbps | bandwidth) and (.down_mbps | bandwidth) and
            (.obfs == null or (.obfs | exact(["type", "password"]) and
              (.type == "salamander" or .type == "gecko") and
              (.password | type == "string" and test("^[A-Za-z0-9_-]{16,128}$") and
                (explode | all(. > 32 and . != 127))))) and
            (.masquerade | masquerade) and
            (if .masquerade == "local" then .obfs == null and $request.site.mode == "static" else true end))
    '
        protocolPrefix=elif
    fi
    if [[ "${hasAnyTls}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 4 then
          $request.schema_version == 3 and .core == "sing-box" and
          exact(["id", "core", "listener_id", "server", "public_port", "address_families", "name", "uuid", "anytls"]) and
          (.anytls | exact(["domain"]) and
            (.domain | hostname and (explode | all(. > 32 and . != 127))))
    '
        protocolPrefix=elif
    fi
    if [[ "${hasNaive}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 5 then
          $request.schema_version == 3 and .core == "sing-box" and
          exact(["id", "core", "listener_id", "server", "public_port", "address_families", "name", "uuid", "naive"]) and
          (.naive | exact(["domain"]) and
            (.domain | hostname and (explode | all(. > 32 and . != 127)))) and
          .server == .naive.domain
    '
        protocolPrefix=elif
    fi
    if [[ "${hasShadowsocks}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 30 then
          $request.schema_version == 3 and .core == "sing-box" and
          exact(["id", "core", "listener_id", "server", "public_port", "address_families", "name", "uuid", "shadowsocks"]) and
          (.shadowsocks | exact(["method", "server_password", "user_password"]) and
            .method == "2022-blake3-aes-128-gcm" and
            (.server_password | ss_key) and (.user_password | ss_key))
    '
        protocolPrefix=elif
    fi
    if [[ "${hasTuic}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 31 then
          $request.schema_version == 3 and .core == "sing-box" and
          exact(["id", "core", "listener_id", "server", "public_port", "address_families", "name", "uuid", "tuic"]) and
          (.tuic | exact(["domain", "congestion_control", "auth_timeout", "heartbeat", "zero_rtt_handshake"]) and
            (.domain | hostname and (explode | all(. > 32 and . != 127))) and
            (.congestion_control == "cubic" or .congestion_control == "new_reno" or .congestion_control == "bbr") and
            (.auth_timeout | duration) and (.heartbeat | duration) and
            (.zero_rtt_handshake | type == "boolean"))
    '
        protocolPrefix=elif
    fi
    if [[ "${hasGrpcTls}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 24 or .id == 25 then
          $request.schema_version == 3 and .core == "xray" and
          exact(["id", "core", "listener_id", "server", "public_port", "address_families", "name", "uuid", "grpc_tls"]) and
          (.grpc_tls | exact(["domain", "service_name", "backend_port", "tls_port"]) and
            (.domain | hostname) and
            (.service_name | type == "string" and test("^[A-Za-z0-9_-]{1,64}$")) and
            (.backend_port | port) and (.tls_port | port) and .tls_port != 8080)
    '
        protocolPrefix=elif
    fi
    if [[ "${hasWebsocket}" == true ]]; then
        validationFilter+="${protocolPrefix}"'
        .id == 21 or .id == 22 or .id == 23 then
          (if .id == 22 then $request.schema_version == 3 and .core == "xray"
           elif .id == 23 then $request.schema_version == 3 else true end) and
          exact(["id", "server", "public_port", "address_families", "name", "uuid"] +
            (if .id == 23 then ["httpupgrade"] else ["websocket"] end) +
            if $request.schema_version >= 2 then ["listener_id"] else [] end +
            if $request.schema_version == 3 then ["core"] else [] end) and
          ((.websocket // .httpupgrade) | exact(["domain", "path"] +
            if $request.schema_version >= 2 then ["backend_port", "tls_port"] else [] end) and
            (if $request.schema_version >= 2 then
              (.backend_port | port) and (.tls_port | port) and .tls_port != 8080
             else true end) and (.domain | hostname) and
            (.path | test("^[A-Za-z0-9_-]{8,64}$")))
    '
        protocolPrefix=elif
    fi
    [[ "${protocolPrefix}" != if ]] || validationFilter+='if false then false'
    validationFilter+='
        else false end) and
      all(.core.protocols[];
        . as $protocol |
        any($features.protocols[];
          .id == $protocol.id and .status == "supported" and
          (.cores | index($protocol.core // $request.core.type)) != null)) and
    '
    if [[ "${hasTls}" == true ]]; then
        validationFilter+='
      (.tls == null or (.tls | exact(["domain"] +
          if has("http01") then ["http01"] else [] end) and (.domain | hostname) and
        (if has("http01") then .http01 == true else true end))) and
      (if .tls.http01 == true then
        .schema_version == 3 and
        any(.core.protocols[]; .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 29) and
        all(.core.protocols[]; .public_port != 80 or .id == 3 or .id == 31) and
        all(.host_integrations[] | select(.type == "tproxy" or .type == "redirect"); .settings.port != 80)
       else true end) and
    '
    fi
    validationFilter+='
      (.subscription | exact(["enabled", "token"]) and (.enabled | type == "boolean") and
        (.token | test("^[A-Za-z0-9_-]{16,128}$"))) and
      (.images | exact(["xray", "sing-box", "nginx", "ops", "net"]) and
        all(.[]; image)) and
      (.host_integrations | type == "array" and length <= 3 and
        ([.[].type] | unique | length) == length and
        ([.[] | select(.type == "tun" or .type == "tproxy" or .type == "redirect")] | length) <= 1) and
    '
    # 只有精确空数组省略逐项条件；缺失、畸形与非空输入仍保留完整宿主校验。
    if [[ "${hasHostIntegrations}" == true ]]; then
        validationFilter+='
      all(.host_integrations[];
        exact(["type", "profile", "firewall_rules", "devices", "schedules", "settings"]) and
        (.firewall_rules | safe_names(16)) and (.devices | safe_names(4)) and
        (.schedules | safe_names(4)) and
        if .type == "wireguard" then
          .profile == "net-wireguard" and .firewall_rules == [] and
          .devices == ["wg-padm"] and .schedules == [] and
          (.settings | exact(["config_file", "interface"]) and
            .config_file == "wg-padm.conf" and .interface == "wg-padm")
        elif .type == "fail2ban" then
          .profile == "net-fail2ban" and .firewall_rules == ["DOCKER-USER"] and
          .devices == [] and .schedules == [] and
          (.settings | exact(["log_file", "ports", "max_retry", "find_time", "ban_time"]) and
            .log_file == "access.log" and
            (.ports | type == "array" and length >= 1 and length <= 16 and
              (unique | length) == length and all(.[]; port)) and
            (.max_retry | type == "number" and floor == . and . >= 1 and . <= 20) and
            (.find_time | type == "number" and floor == . and . >= 60 and . <= 86400) and
            (.ban_time | type == "number" and floor == . and . >= 60 and . <= 604800))
        elif .type == "fail2ban-control" then
          .profile == "net-fail2ban-control" and .firewall_rules == ["INPUT"] and
          .devices == [] and .schedules == [] and
          (.settings | exact(["max_retry", "find_time", "ban_time"]) and
            (.max_retry | type == "number" and floor == . and . >= 1 and . <= 20) and
            (.find_time | type == "number" and floor == . and . >= 60 and . <= 86400) and
            (.ban_time | type == "number" and floor == . and . >= 60 and . <= 604800)) and
          $request.control.role == "main" and
          any($request.host_integrations[]; .type == "wireguard")
        elif .type == "fail2ban-ssh" then
          $request.schema_version == 3 and
          .profile == "net-fail2ban-ssh" and .firewall_rules == ["INPUT"] and
          .devices == [] and .schedules == [] and
          all($request.host_integrations[]; .type != "fail2ban-control")
        elif .type == "tun" then
          .profile == "net-transparent" and
          .firewall_rules == ["sing-box-auto-redirect"] and
          .devices == ["/dev/net/tun"] and .schedules == [] and
          (.settings | exact(["interface", "address"]) and
            .interface == "padm-tun" and .address == "198.18.0.1/30")
        elif .type == "tproxy" or .type == "redirect" then
          . as $integration |
          .profile == "net-transparent" and .firewall_rules == ["padm-" + .type] and
          .devices == [] and .schedules == [] and
          (.settings | (del(.family, .output_uid, .output_all) |
              exact(["port"] + if $integration.type == "tproxy" then ["mark"] else [] end)) and
            (if has("family") then .family | IN("ipv4", "ipv6", "dual") else true end) and (.port | port) and
            (if has("output_uid") then .output_uid |
              type == "number" and floor == . and . >= 1 and . <= 2147483647 and . != 10001
             else true end) and
            (if has("output_all") then
              .output_all == true and (has("output_uid") | not)
             else true end) and
            (if $integration.type == "tproxy" then
              .mark | type == "number" and floor == . and . >= 1 and . <= 2147483647 and
                . != 253 and . != 254 and . != 255
             else true end))
        else false end) and
    '
    fi
    validationFilter+='
      if any(.core.protocols[]; .id == 3 or .id == 4 or .id == 5 or .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 28 or .id == 29 or .id == 31) then
        .tls != null and
        all(.core.protocols[] | select(.id == 21 or .id == 22); (.core // $request.core.type) == "xray") and
        all(.core.protocols[] | select(.id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32); (.websocket // .httpupgrade // .grpc_tls // .xhttp_front).domain == $request.tls.domain) and
        all(.core.protocols[] | select(.id == 3); .hy2.domain == $request.tls.domain) and
        all(.core.protocols[] | select(.id == 4); .anytls.domain == $request.tls.domain) and
        all(.core.protocols[] | select(.id == 5); .naive.domain == $request.tls.domain) and
        all(.core.protocols[] | select(.id == 27 or .id == 29); .fallback_tls.domain == $request.tls.domain) and
        all(.core.protocols[] | select(.id == 28); .trojan.domain == $request.tls.domain) and
        all(.core.protocols[] | select(.id == 31); .tuic.domain == $request.tls.domain)
      else
        .tls == null and .subscription.enabled == false
      end and
      if .subscription.enabled then
        any(.core.protocols[]; .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 29)
      else true end and
      if any(.core.protocols[]; .id == 3 or .id == 4 or .id == 5 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 28 or .id == 29 or .id == 30 or .id == 31) then .host_integrations == [] else true end and
    '
    if [[ "${hasHostIntegrations}" == true ]]; then
        validationFilter+='
      if any(.host_integrations[]; .type == "fail2ban") then
        any(.core.protocols[]; .id == 21) and
        all(.host_integrations[] | select(.type == "fail2ban") | .settings.ports[];
          . as $port | any($request.core.protocols[]; .id == 21 and .public_port == $port))
      else true end and
      if any(.host_integrations[]; .type == "tun") then
        .core.type == "sing-box" and .core.secondary_type == null and
        (.host_integrations | length) == 1 and (.core.protocols | length) == 1 and
        all(.core.protocols[]; .id == 1 and .address_families == ["ipv4"])
      else true end and
      if any(.host_integrations[]; .type == "redirect") then
        .core.secondary_type == null and
        (.host_integrations | length) == 1 and
        all(.core.protocols[]; .id == 1 or .id == 2 or .id == 26)
      else true end and
      if any(.host_integrations[]; .type == "tproxy" and .settings.output_all == true) then
        (.host_integrations | length) == 1 and
        all(.core.protocols[]; .id == 1 or .id == 2 or .id == 26)
      else true end and
      if any(.host_integrations[]; .type == "tun" or .type == "tproxy" or .type == "redirect") then
        .core.secondary_type == null and
        all(.core.protocols[]; .id != 21 and .id != 22 and .id != 23 and .id != 24 and .id != 25 and .id != 32)
      else true end and
      all(.host_integrations[] | select(.type == "tproxy" or .type == "redirect");
        .settings.port as $port | all($request.core.protocols[]; .public_port != $port)) and
    '
    fi
    validationFilter+='
      # 内部监听按实际核心网络空间检查，公开端口仍在宿主全局唯一。
      (all([.core.type, .core.secondary_type] | map(select(. != null))[];
        . as $core |
        ([$request.core.protocols[] | select((.core // $request.core.type) == $core) |
            if .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 then
              ((.websocket // .httpupgrade // .grpc_tls // .xhttp_front).backend_port // 31297) else .public_port end] +
          [if $request.relay.http.core == $core then $request.relay.http.port else empty end] +
          [$request.host_integrations[] | select(.type == "tproxy" or .type == "redirect") | .settings.port] +
          [if $core == "xray" then 10085 else 10087 end]) as $corePorts |
        ($corePorts | unique | length) == ($corePorts | length)) and
      (([.core.protocols[] | select(.id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32) |
          ((.websocket // .httpupgrade // .grpc_tls // .xhttp_front).tls_port // 8443)] +
        ([.core.protocols[] | select(.id == 27 or .id == 29) |
          [.fallback_tls.http_port, .fallback_tls.http2_port]] | unique | flatten) +
        [8080] + [if .tls.http01 == true then 8088 else empty end] +
        [if .reality_stream != null then 15443 else empty end]) as $tlsPorts |
      ($tlsPorts | unique | length) == ($tlsPorts | length)))) |
      if . then
        [$request | has("control_sync"), has("control"),
          any(.host_integrations[]; .type == "fail2ban-ssh")] |
        map(tostring) | join("|")
      else false end
    '
    if declare -F jq >/dev/null; then
        validation=$(jq -ers --slurpfile matrix "${matrixFile}" \
            "${validationFilter}" <<<"${specJson}" 2>/dev/null) || {
            dockerError '配置规格不满足阶段 4 schema、支持矩阵或拓扑约束'
            return 1
        }
    else
        # 每次重读完整输入；仅复用最近一次纯谓词结果，不缓存文件、权限或辅助校验。
        if [[ -n "${DOCKER_SPEC_VALIDATED_FLAGS}" &&
            "${specJson}" == "${DOCKER_SPEC_VALIDATED_JSON}" ]]; then
            matrixJson=$(jq -nc --slurpfile matrix "${matrixFile}" '$matrix' 2>/dev/null) || {
                dockerError '配置规格不满足阶段 4 schema、支持矩阵或拓扑约束'
                return 1
            }
            if [[ "${matrixJson}" == "${DOCKER_SPEC_VALIDATED_MATRIX}" ]]; then
                validation=${DOCKER_SPEC_VALIDATED_FLAGS}
            else
                validation=$(jq -ers '.[0][0] as $matrix | .[0][1:] | '"${validationFilter}" \
                    <<<"[${matrixJson},${specJson}]" 2>/dev/null) || {
                    dockerError '配置规格不满足阶段 4 schema、支持矩阵或拓扑约束'
                    return 1
                }
            fi
        else
            # 新规格必然未命中；同次谓词校验取得晚读矩阵，末项仍决定 jq 的退出码。
            validation=$(jq -ers --slurpfile matrix "${matrixFile}" \
                '('"${validationFilter}"') as $flags | ($matrix | tojson), $flags' \
                <<<"${specJson}" 2>/dev/null) || {
                dockerError '配置规格不满足阶段 4 schema、支持矩阵或拓扑约束'
                return 1
            }
            matrixJson=${validation%$'\n'*}
            validation=${validation##*$'\n'}
        fi
        DOCKER_SPEC_VALIDATED_JSON=${specJson}
        DOCKER_SPEC_VALIDATED_MATRIX=${matrixJson}
        DOCKER_SPEC_VALIDATED_FLAGS=${validation}
    fi
    IFS='|' read -r hasControlSync hasControl hasSsh <<<"${validation}"
    if [[ "${hasPortHopping}" == true ]]; then
        dockerPortHoppingAddressesValidate \
            "$(jq -er '.port_hopping.ipv4' <<<"${specJson}")" \
            "$(jq -er '.port_hopping.ipv6' <<<"${specJson}")" || return 1
    fi
    [[ "${hasControlSync}" != false || "${hasControl}" != false || "${hasSsh}" != false ]] || return 0
    (
        umask 077
        snapshot=$(mktemp "${TMPDIR:-/tmp}/padm-spec-validate.XXXXXX") || return 1
        trap 'rm -f -- "${snapshot}"' EXIT
        printf '%s\n' "${specJson}" >"${snapshot}" || return 1
        [[ "${hasControlSync}" == false ]] || dockerControlSyncSpecValidate "${snapshot}" || {
            dockerError '被控同步角色、归属或入口映射不合法'
            return 1
        }
        [[ "${hasControl}" == false ]] || dockerControlSpecValidate "${snapshot}" || {
            dockerError '主控角色、监听、授权或版本元数据不合法'
            return 1
        }
        [[ "${hasSsh}" == false ]] || dockerSshFail2banSpecValidate "${snapshot}" || {
            dockerError 'SSH 防护只接受单 unit、单目标地址与端口及有限参数，不能与控制 jail 共存'
            return 1
        }
    )
}

dockerSshFail2banSpecValidate() {
    local specFile=$1 target
    jq -e 'any(.host_integrations[]; .type == "fail2ban-ssh")' "${specFile}" >/dev/null || return 0
    target=$(jq -er '
      def exact($keys): type == "object" and ((keys_unsorted | sort) == ($keys | sort));
      . as $spec | [.host_integrations[] | select(.type == "fail2ban-ssh")] as $ssh |
      select(($ssh | length) == 1 and all(.host_integrations[]; .type != "fail2ban-control")) |
      $ssh[0] | select(
        exact(["type","profile","firewall_rules","devices","schedules","settings"]) and
        .profile == "net-fail2ban-ssh" and .firewall_rules == ["INPUT"] and
        .devices == [] and .schedules == [] and
        (.settings | exact(["unit","target","port","max_retry","find_time","ban_time"]) and
          (.unit | type == "string" and length <= 255 and
            test("^[A-Za-z0-9][A-Za-z0-9_.@:-]*\\.service$")) and
          (.target | type == "string") and
          (.port | type == "number" and floor == . and . >= 1 and . <= 65535) and
          (.max_retry | type == "number" and floor == . and . >= 1 and . <= 20) and
          (.find_time | type == "number" and floor == . and . >= 60 and . <= 86400) and
          (.ban_time | type == "number" and floor == . and . >= 60 and . <= 604800))) |
      .settings.target
    ' "${specFile}") || return 1
    # 目标字节须与内核动作一致，拒绝别名、特殊地址和非标准拼写。
    python3 - "${target}" <<'PY'
import ipaddress
import sys

try:
    target = sys.argv[1]
    address = ipaddress.ip_address(target)
    if (str(address) != target or "%" in target or address.is_unspecified
            or address.is_loopback or address.is_link_local or address.is_multicast
            or getattr(address, "ipv4_mapped", None)
            or (address.version == 4 and (int(address) >> 24 == 0 or int(address) >> 24 >= 224))):
        raise ValueError("invalid SSH target")
except ValueError:
    raise SystemExit(1)
PY
}

dockerControlSpecValidate() {
    jq -e '
      def exact($keys): type == "object" and ((keys_unsorted | sort) == ($keys | sort));
      def uuid: type == "string" and
        test("^[a-f0-9]{8}-[a-f0-9]{4}-[1-5][a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$");
      def count: type == "number" and floor == . and . >= 0 and . <= 9007199254740991;
      def private_address: type == "string" and
        (split(".") as $parts | ($parts | length) == 4 and
         all($parts[]; test("^(0|[1-9][0-9]{0,2})$") and tonumber <= 255)) and
        test("^(10\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|192\\.168\\.)");
      def peer: exact(["id","address","enabled","expires_at","token_sha256"]) and
        (.id | uuid) and (.address | private_address) and (.enabled | type == "boolean") and
        (.expires_at | count and . > 0) and
        (.token_sha256 | type == "string" and test("^[a-f0-9]{64}$"));
      . as $spec |
      if has("control") then
        .schema_version == 3 and (has("control_sync") | not) and
        any(.host_integrations[]; .type == "wireguard") and
        (.control |
          . as $control |
          (if .schema_version == 1 then
            exact(["schema_version","role","node_id","listen","peer","revision","last_digest"]) and
            (.peer | peer) and .node_id != .peer.id and .listen.address != .peer.address
           elif .schema_version == 2 then
            exact(["schema_version","role","node_id","listen","peers","revision","last_digest"]) and
            (.peers | type == "array" and length > 0 and all(.[]; peer) and
              (map(.id) | unique | length) == length and
              (map(.address) | unique | length) == length and
              (map(.token_sha256) | unique | length) == length) and
            all(.peers[]; .id != $control.node_id and .address != $control.listen.address)
           else false end) and
          .role == "main" and (.node_id | uuid) and
          (.listen | exact(["interface","address","port"]) and .interface == "wg-padm" and
            (.address | private_address) and
            (.port | count and . >= 1024 and . <= 65535)) and
          (.revision | count) and
          (if .last_digest == null then .revision == 0
           else (.last_digest | type == "string" and test("^[a-f0-9]{64}$")) end)) and
        all(.core.protocols[]; .public_port != $spec.control.listen.port) and
        ($spec.control.schema_version != 2 or all(.host_integrations[]; .type != "fail2ban-control")) and
        all(.host_integrations[] | select(.type == "tproxy" or .type == "redirect"); .settings.port != $spec.control.listen.port)
      else true end
    ' "$1" >/dev/null 2>&1
}

dockerControlTransitionValidate() {
    local source=$1 root
    root=$(dockerInstallRoot) || return 1
    dockerTrafficSafePath "${root}" "${root}/config/spec.json" || return 1
    if [[ -f "${root}/config/spec.json" ]] &&
        jq -e 'has("control")' "${root}/config/spec.json" >/dev/null; then
        dockerManagedSpecMatchesDeployment "${root}/config/spec.json" \
            "${root}/deployment.json" "${root}/images.env" || return 1
    fi
    [[ "${DOCKER_CONTROL_TRANSACTION:-0}" != 1 ]] || return 0
    if [[ -f "${root}/config/spec.json" ]]; then
        jq -en --slurpfile current "${root}/config/spec.json" --slurpfile next "${source}" \
            '$current[0].control == $next[0].control' >/dev/null 2>&1 && return 0
    else
        jq -e 'has("control") | not' "${source}" >/dev/null 2>&1 && return 0
    fi
    dockerError '主控身份、监听、授权和发布元数据只能通过控制事务修改'
    return 1
}

dockerControlPlan() {
    local directory=$1 image=$2
    shift 2
    dockerRealityProbeRun 30 --user 0:0 --network none \
        --tmpfs /tmp:rw,noexec,nosuid,nodev,size=8m \
        --label io.padm.mode=docker --label io.padm.project="${PADM_DOCKER_PROJECT}" \
        --mount "type=bind,src=${directory},dst=/input,readonly" \
        --entrypoint python3 "${image}" /opt/padm/control_state.py --spec /input/spec.json "$@"
}

dockerControlStateCheck() (
    local directory=$1 input image metadata mode hasControl parent
    dockerTrafficSafePath "${directory}" "${directory}/config/spec.json" || return 1
    hasControl=$(jq -er 'if type == "object" then has("control") | tostring
        else error("invalid spec") end' "${directory}/config/spec.json") || return 1
    if [[ -e "${directory}/config/control" || -L "${directory}/config/control" ]]; then
        dockerTrafficSafePath "${directory}" "${directory}/config/control" &&
            [[ -d "${directory}/config/control" ]] || return 1
        metadata=$(stat -c '%u:%a' "${directory}/config/control") || return 1
        [[ "${metadata}" == 0:* ]] || return 1
        mode=${metadata#*:}
        (( (8#${mode} & 8#022) == 0 )) || return 1
    fi
    if [[ "${hasControl}" == false ]]; then
        [[ ! -d "${directory}/config/control" ||
            -z "$(find "${directory}/config/control" -mindepth 1 -print -quit)" ]]
        return $?
    fi
    # 复制到私有输入前检查受管根内的父目录，避免安全副本掩盖原目录可被替换。
    for parent in "${directory}" "${directory}/config"; do
        [[ -d "${parent}" ]] || return 1
        metadata=$(stat -c '%u:%a' "${parent}") || return 1
        [[ "${metadata}" == 0:* ]] || return 1
        mode=${metadata#*:}
        (( (8#${mode} & 8#022) == 0 )) || return 1
    done
    [[ -f "${directory}/config/spec.json" && -O "${directory}/config/spec.json" ]] &&
        dockerPrivateFileIsRestricted "${directory}/config/spec.json" || return 1
    dockerTrafficSafePath "${directory}" "${directory}/config/control/state.json" &&
        [[ -f "${directory}/config/control/state.json" &&
            -z "$(find "${directory}/config/control" -mindepth 1 \
                ! -path "${directory}/config/control/state.json" -print -quit)" ]] || return 1
    metadata=$(stat -c '%u:%a' "${directory}/config/control/state.json") || return 1
    [[ "${metadata}" == 0:* ]] || return 1
    mode=${metadata#*:}
    (( (8#${mode} & ~8#640) == 0 )) || return 1
    input=$(mktemp -d "${directory}/.control-check.XXXXXX") || return 1
    trap 'dockerRemoveManagedTree "$directory" "$input"' EXIT
    chmod 0700 "${input}" &&
        cp -- "${directory}/config/spec.json" "${input}/spec.json" &&
        cp -- "${directory}/config/control/state.json" "${input}/state.json" &&
        chmod 0600 "${input}/spec.json" "${input}/state.json" || return 1
    image=$(jq -er '.images.ops' "${input}/spec.json") || return 1
    if [[ "${2:-}" == revoke ]]; then
        dockerRealityProbeRun 30 --user 0:0 --network none \
            --tmpfs /tmp:rw,noexec,nosuid,nodev,size=8m \
            --label io.padm.mode=docker --label io.padm.project="${PADM_DOCKER_PROJECT}" \
            --mount "type=bind,src=${input},dst=/input,readonly" \
            --entrypoint python3 "${image}" -c '
import sys
sys.path.insert(0, "/opt/padm")
from control_state import published_state
from control_api import MAX_STATE_BYTES, validate_state, state_peers
from control_sync import read_input
try:
    expected = published_state(read_input(sys.argv[1], 16 * MAX_STATE_BYTES))
    actual = validate_state(read_input(sys.argv[2], MAX_STATE_BYTES))
    # 撤销中断只补齐开关与有效期；严格解析后的身份、摘要及账号仍须一致。
    selected = sys.argv[3] or (actual["peer"]["id"] if actual["schema_version"] == 1 else None)
    for peer in state_peers(actual):
        if peer["id"] == selected and not peer["enabled"] and peer["expires_at"] == 1:
            for target in state_peers(expected):
                if target["id"] == selected:
                    target.update(enabled=False, expires_at=1)
    if actual != expected:
        raise ValueError("state mismatch")
except (OSError, ValueError, KeyError, TypeError, AttributeError, RecursionError):
    sys.exit("主控状态、账号摘要或发布版本不一致")
' /input/spec.json /input/state.json "${3:-}"
    else
        dockerControlPlan "${input}" "${image}" --check-state /input/state.json
    fi
)

dockerControlRecoveryCheck() {
    local root directory plan mode=${1:-}
    if [[ "${mode}" != current && "${DOCKER_CONFIG_SWITCHED:-0}" == 1 ]]; then
        dockerError "配置恢复未完成，拒绝新发布: ${DOCKER_CONFIG_CANDIDATE:-当前事务}"
        return 1
    fi
    root=$(dockerInstallRoot) || return 1
    for directory in "${root}"/.candidate.* "${root}"/.update.*; do
        [[ -e "${directory}" || -L "${directory}" ]] || continue
        dockerTrafficSafePath "${root}" "${directory}" && [[ -d "${directory}" ]] || return 1
        [[ "${directory}" != "${DOCKER_CONFIG_CANDIDATE:-}" ]] || continue
        # 新进程没有事务变量，遗留版本计划不能被低版本在线规格掩盖。
        for plan in "${directory}/control-plan.json" "${directory}/control-restore/control-plan.json"; do
            dockerTrafficSafePath "${root}" "${plan}" || return 1
            [[ -e "${plan}" || -L "${plan}" ]] || continue
            dockerError "发现未完成的主控恢复计划，拒绝新发布，请先恢复并检查: ${directory}"
            return 1
        done
    done
}

dockerControlPrepareCandidate() (
    local source=$1 candidate=$2 previous=${3:-} input image
    local -a previousArgs=()
    [[ "${source}" == "${candidate}/config/spec.json" ]] ||
        cp -- "${source}" "${candidate}/config/spec.json" || return 1
    chmod 0600 "${candidate}/config/spec.json" || return 1
    jq -e 'has("control")' "${source}" >/dev/null || return 0
    input=$(mktemp -d "${candidate}/.control-input.XXXXXX") || return 1
    trap 'dockerRemoveManagedTree "$candidate" "$input"' EXIT
    chmod 0700 "${input}" &&
        cp -- "${source}" "${input}/spec.json" &&
        chmod 0600 "${input}/spec.json" || return 1
    if [[ -n "${previous}" ]]; then
        [[ -f "${previous}" && ! -L "${previous}" ]] &&
            dockerConfigureSpecValidate "${previous}" &&
            cp -- "${previous}" "${input}/previous.json" &&
            chmod 0600 "${input}/previous.json" || return 1
        previousArgs=(--previous /input/previous.json)
    fi
    image=$(jq -er '.images.ops' "${source}") || return 1
    (umask 077; dockerControlPlan "${input}" "${image}" "${previousArgs[@]}" >"${candidate}/control-plan.json") &&
        jq '.spec' "${candidate}/control-plan.json" >"${candidate}/config/spec.json" &&
        mkdir -p "${candidate}/config/control" &&
        jq '.state' "${candidate}/control-plan.json" >"${candidate}/config/control/state.json" &&
        chmod 0600 "${candidate}/config/spec.json" "${candidate}/control-plan.json" &&
        chmod 0640 "${candidate}/config/control/state.json" &&
        dockerConfigureSpecValidate "${candidate}/config/spec.json" || return 1
)

dockerControlRestorePrepare() {
    local backup=$1 root candidate directory
    DOCKER_CONTROL_RESTORE_PLAN=
    [[ -f "${backup}/config/spec.json" ]] &&
        jq -e 'has("control")' "${backup}/config/spec.json" >/dev/null || return 0
    root=$(dockerInstallRoot) || return 1
    if [[ -z "${DOCKER_CONFIG_CANDIDATE:-}" ]]; then
        DOCKER_CONFIG_CANDIDATE=$(mktemp -d "${root}/.candidate.XXXXXX") || return 1
    fi
    candidate=${DOCKER_CONFIG_CANDIDATE}
    dockerTrafficSafePath "${root}" "${candidate}" &&
        [[ -d "${candidate}" && ! -L "${candidate}" ]] || return 1
    directory="${candidate}/control-restore"
    mkdir -p -- "${directory}/config/control" &&
        chmod 0700 "${directory}" || return 1
    (
        local input source image index=0 comparisons='[]'
        local -a floors=()
        input=$(mktemp -d "${candidate}/.control-restore-input.XXXXXX") || return 1
        trap 'dockerRemoveManagedTree "$candidate" "$input"' EXIT
        chmod 0700 "${input}" &&
            jq 'if .control.schema_version == 1 then
                  .control.peer |= (.enabled = false | .expires_at = 1)
                elif .control.schema_version == 2 then
                  .control.peers |= map(.enabled = false | .expires_at = 1)
                else error("unsupported control version") end' \
                "${backup}/config/spec.json" >"${input}/spec.json" &&
            chmod 0600 "${input}/spec.json" || return 1
        source="${root}/config/spec.json"
        if [[ -e "${source}" || -L "${source}" ]]; then
            dockerTrafficSafePath "${root}" "${source}" &&
                [[ -f "${source}" && ! -L "${source}" && -O "${source}" ]] &&
                dockerPrivateFileIsRestricted "${source}" &&
                dockerConfigureSpecValidate "${source}" &&
                jq -e 'has("control")' "${source}" >/dev/null &&
                cp -- "${source}" "${input}/previous.json" &&
                chmod 0600 "${input}/previous.json" || return 1
            floors+=(--previous /input/previous.json)
            comparisons=$(jq -cn --slurpfile spec "${source}" '[$spec[0].control]') || return 1
        fi
        # 恢复可能先复制旧规格；重试仍须综合未完成候选与此前恢复计划的最高版本。
        for source in "${candidate}/control-plan.json" "${directory}/control-plan.json"; do
            [[ -e "${source}" || -L "${source}" ]] || continue
            dockerTrafficSafePath "${candidate}" "${source}" &&
                [[ -f "${source}" && ! -L "${source}" && -O "${source}" ]] &&
                dockerPrivateFileIsRestricted "${source}" &&
                cp -- "${source}" "${input}/plan${index}.json" &&
                chmod 0600 "${input}/plan${index}.json" &&
                jq '.spec' "${source}" >"${input}/floor-spec.json" &&
                chmod 0600 "${input}/floor-spec.json" &&
                dockerConfigureSpecValidate "${input}/floor-spec.json" &&
                jq -e 'has("control")' "${input}/floor-spec.json" >/dev/null || return 1
            floors+=(--plan-floor "/input/plan${index}.json")
            comparisons=$(jq -cn --argjson previous "${comparisons}" \
                --slurpfile spec "${input}/floor-spec.json" '$previous + [$spec[0].control]') || return 1
            index=$((index + 1))
        done
        [[ "${#floors[@]}" -gt 0 ]] || {
            dockerError '在线主控版本与候选恢复版本均缺失，保留现场并拒绝降低版本'
            return 1
        }
        if jq -e '.control.schema_version == 2' "${backup}/config/spec.json" >/dev/null; then
            # 仅保留所有可信快照均未变化的授权；缺少候选证据时全部禁用。
            jq --argjson controls "${comparisons}" --argjson plans "${index}" '
              .control as $old |
              .control.peers |= map(. as $peer |
                if $plans > 0 and all($controls[];
                  .schema_version == 2 and .node_id == $old.node_id and .listen == $old.listen and
                  any(.peers[]; . == $peer))
                then . else .enabled = false | .expires_at = 1 end)
            ' "${backup}/config/spec.json" >"${input}/spec.json" || return 1
            chmod 0600 "${input}/spec.json" || return 1
        fi
        image=$(jq -er '.images.ops' "${input}/spec.json") || return 1
        (umask 077; dockerControlPlan "${input}" "${image}" "${floors[@]}" >"${directory}/control-plan.next.json") &&
            jq '.spec' "${directory}/control-plan.next.json" >"${directory}/config/spec.json" &&
            jq '.state' "${directory}/control-plan.next.json" >"${directory}/config/control/state.json" &&
            chmod 0600 "${directory}/config/spec.json" &&
            chmod 0640 "${directory}/config/control/state.json" &&
            dockerConfigureSpecValidate "${directory}/config/spec.json" &&
            mv -- "${directory}/control-plan.next.json" "${directory}/control-plan.json" || return 1
    ) || return 1
    DOCKER_CONTROL_RESTORE_PLAN=${directory}
}

dockerConfigureSpecMigrate() (
    local source=$1 target=$2 snapshot version
    [[ -f "${source}" && ! -L "${source}" && -s "${source}" ]] || return 1
    snapshot=$(mktemp "${TMPDIR:-/tmp}/padm-spec-migrate.XXXXXX") || return 1
    trap 'rm -f -- "${snapshot}"' EXIT
    cp -- "${source}" "${snapshot}" &&
        dockerConfigureSpecValidate "${snapshot}" || return 1
    version=$(jq -r '.schema_version' "${snapshot}") || return 1
    # 当前格式仅重新排版；转换前后的校验使用同一私密快照。
    jq '
      (if .schema_version == 1 then
        .schema_version = 2 |
        .core.protocols |= map(
          .listener_id = (if .id == 1 then "vless-reality" else "vless-ws" end) |
          if .id == 21 then .websocket += {backend_port: 31297, tls_port: 8443} else . end)
       else . end) |
      if .schema_version == 2 then
        .schema_version = 3 | .core.type as $core |
        .core.secondary_type = null | .core.protocols |= map(.core = $core)
      else . end
    ' "${snapshot}" >"${target}" &&
        chmod 0600 "${target}" || return 1
    [[ "${version}" == 3 ]] || dockerConfigureSpecValidate "${target}"
)

dockerConfigureReleasePrepare() {
    local siteTemplate=${4:-} stagingParent=${5:-} status=0
    DOCKER_CONFIG_RELEASE_INPUTS=
    dockerManifestPrepare "${1:-}" "${2:-}" "${3:-}" "${stagingParent}" || return "${PADM_DOCKER_RC_MANIFEST}"
    dockerStageReleaseBundle "${siteTemplate}" "${stagingParent}" >&2 || status=$?
    if [[ "${status}" -ne 0 ]]; then
        [[ -n "${siteTemplate}" && "${status}" -eq "${PADM_DOCKER_RC_STATE}" ]] &&
            return "${status}"
        return "${PADM_DOCKER_RC_BUNDLE}"
    fi
    dockerPullManifestImages >&2 || return "${PADM_DOCKER_RC_COMPOSE}"
}

dockerConfigureReleaseReuseInstalled() {
    local root specFile bundlePath inputs
    root=$(dockerInstallRoot) || return 1
    dockerRequireInstalledBundle || return "${PADM_DOCKER_RC_STATE}"
    specFile="${root}/config/spec.json"
    [[ -f "${specFile}" && ! -L "${specFile}" && -O "${specFile}" ]] || {
        dockerError '当前 Docker 服务尚未接入完整配置规格'
        return "${PADM_DOCKER_RC_STATE}"
    }
    dockerPrivateFileIsRestricted "${specFile}" || return "${PADM_DOCKER_RC_STATE}"
    dockerManagedSpecMatchesDeployment "${specFile}" \
        "${root}/deployment.json" "${root}/images.env" || {
        dockerError '当前 spec、deployment.json 或 images.env 不一致，拒绝复用发布输入'
        return "${PADM_DOCKER_RC_STATE}"
    }
    bundlePath=$(dockerCurrentBundlePath) || return "${PADM_DOCKER_RC_BUNDLE}"
    dockerBundleSupportsSpec "${bundlePath}" "${specFile}" || return "${PADM_DOCKER_RC_BUNDLE}"
    inputs=$(jq -ce '
      {release: .release, images: .images} |
      if (.release | type == "object" and
        (.version | type == "string" and length > 0) and
        (.manifest_sha256 | type == "string" and test("^[a-f0-9]{64}$")) and
        (.signature_identity | type == "string" and length > 0)) and
      (.images | type == "object" and
        (keys | sort) == ["net", "nginx", "ops", "sing-box", "xray"] and
        all(.[]; type == "string"))
      then . else error("当前发布输入不完整") end
    ' "${specFile}") || return "${PADM_DOCKER_RC_STATE}"
    dockerCleanupStagedBundle || return "${PADM_DOCKER_RC_BUNDLE}"
    DOCKER_STAGED_BUNDLE_PATH=${bundlePath}
    DOCKER_CONFIG_RELEASE_INPUTS=${inputs}
}

dockerConfigureReleaseValidate() {
    local specFile=$1 inputs
    if [[ -n "${DOCKER_CONFIG_RELEASE_INPUTS:-}" ]]; then
        inputs=${DOCKER_CONFIG_RELEASE_INPUTS}
    else
        inputs=$(dockerManifestConfigurationInputs)
    fi
    [[ -n "${inputs}" ]] || {
        dockerError '可信发布输入缺失或已变更，拒绝配置'
        return 1
    }
    jq -e --argjson trusted "${inputs}" '
      .release == $trusted.release and .images == $trusted.images
    ' "${specFile}" >/dev/null 2>&1 || {
        dockerError '配置中的版本、签名摘要或镜像与已验证发布清单不一致'
        return 1
    }
    dockerBundleSupportsSpec "${DOCKER_STAGED_BUNDLE_PATH}" "${specFile}" || return 1
    dockerBundleSupportsSpec "$(dockerCurrentBundlePath)" "${specFile}"
}

dockerManagedSpecMatchesDeployment() {
    local specFile=$1 deployment=$2 imagesEnv=$3
    dockerConfigureSpecValidate "${specFile}" || return 1
    [[ -f "${deployment}" && ! -L "${deployment}" &&
        -f "${imagesEnv}" && ! -L "${imagesEnv}" ]] || return 1
    jq -e --slurpfile deployment "${deployment}" --rawfile imagesEnv "${imagesEnv}" '
      $deployment[0] as $d |
      . as $request |
      .release.version == $d.padm_version and
      .release.manifest_sha256 == $d.manifest.sha256 and
      .release.signature_identity == $d.manifest.signature_identity and
      .core.type == $d.core.type and
      (if .schema_version == 3 then
        ($d.core | has("secondary_type")) and .core.secondary_type == $d.core.secondary_type
       else ($d.core | has("secondary_type") | not) end) and
      (([.core.type, .core.secondary_type] | map(select(. != null) | "core-\(.)")) +
        [if (.reality_stream != null and .reality_stream.host_website.network_mode != "host") or
          any(.core.protocols[]; .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 29) then "nginx" else empty end] +
        [if .reality_stream.host_website.network_mode == "host" then "nginx-stream" else empty end] +
        [if .subscription.enabled then "subscription" else empty end] +
        [if .control != null then "control" else empty end] +
        [.host_integrations[].profile] | sort) == ($d.compose.profiles | sort) and
      (.host_integrations | sort_by(.type)) == ($d.host_integrations | sort_by(.type)) and
      .port_hopping == $d.port_hopping and
      ([.core.protocols[].id] | unique) == ($d.core.protocol_ids | sort) and
      (if .schema_version >= 2 then
        [.core.protocols[] |
          (if .id == 30 then "tcp", "udp" elif .id == 3 or .id == 31 then "udp" else "tcp" end) as $transport |
          (if $request.reality_stream != null and
            (.listener_id == $request.reality_stream.listener_id or .listener_id == $request.reality_stream.website_listener_id)
           then {listener_id, service:(if $request.reality_stream.host_website.network_mode == "host" then "nginx-stream" else "nginx" end),
             public_port:443, container_port:(if $request.reality_stream.host_website.network_mode == "host" then 443 else 15443 end)}
           else {listener_id, service: (if .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 then "nginx" else (.core // $d.core.type) end),
            public_port, container_port: (if .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 then (.websocket // .httpupgrade // .grpc_tls // .xhttp_front).tls_port else .public_port end)} end) +
          {
          transport: $transport, address_families}] | sort_by(.listener_id, .transport) as $expected |
        $expected == ([$d.listeners[] | select((.listener_id | startswith("host-") | not) and
          (.listener_id | startswith("alias-") | not) and
          .listener_id != "relay-http")] | sort_by(.listener_id, .transport))
       else true end) and
      ([$d.listeners[] | select(.listener_id // "" | startswith("alias-"))] | sort_by(.listener_id)) ==
        ([$request.port_aliases[]? as $alias |
          $request.core.protocols[] | select(.listener_id == $alias.listener_id) |
          (if .id == 30 then "tcp", "udp" elif .id == 3 or .id == 31 then "udp" else "tcp" end) as $transport |
          (if $request.reality_stream != null and
            (.listener_id == $request.reality_stream.listener_id or .listener_id == $request.reality_stream.website_listener_id)
           then {service:"nginx",container_port:15443}
           elif .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 then
             {service:"nginx",container_port:(.websocket // .httpupgrade // .grpc_tls // .xhttp_front).tls_port}
           else {service:(.core // $request.core.type),container_port:.public_port} end) +
          {listener_id:("alias-\($alias.public_port)-\($transport)"),target_listener_id:.listener_id,
           public_port:$alias.public_port,transport:$transport,address_families}] | sort_by(.listener_id)) and
      ([$d.listeners[] | select(.listener_id == "relay-http")] ==
        [if .relay.http != null then {
          listener_id: "relay-http", service: "xray",
          public_port: .relay.http.port, container_port: .relay.http.port,
          transport: "tcp", address_families: .relay.http.address_families
        } else empty end]) and
      ([$d.listeners[] | select(.listener_id == "host-control")] ==
        [if .control != null then {
          listener_id: "host-control", service: "control",
          public_port: .control.listen.port, container_port: .control.listen.port,
          transport: "tcp", address_families: ["ipv4"]
        } else empty end]) and
      ([$d.listeners[] | select(.listener_id == "host-acme-http")] ==
        [if .tls.http01 == true then {
          listener_id: "host-acme-http", service: "nginx",
          public_port: 80, container_port: 8088,
          transport: "tcp", address_families: ["ipv4", "ipv6"]
        } else empty end]) and
      all(.images | to_entries[];
        (.value | split("@") | last) == $d.images[.key].index_digest) and
      all([
        ["PADM_XRAY_IMAGE", "xray"], ["PADM_SINGBOX_IMAGE", "sing-box"],
        ["PADM_NGINX_IMAGE", "nginx"], ["PADM_OPS_IMAGE", "ops"], ["PADM_NET_IMAGE", "net"]
      ][]; . as [$key, $name] |
        [$imagesEnv | split("\n")[] | select(startswith($key + "="))] ==
          [$key + "=" + $request.images[$name]])
    ' "${specFile}" >/dev/null 2>&1 || return 1
}

dockerEditNginxRepairInputsValidate() {
    local specFile=$1 root=$2 listener=$3 path metadata owner group mode links expectedOwner expectedGroup expectedMode
    jq -e --arg listener "${listener}" '
      .schema_version == 3 and
      ([.core.protocols[] | select(.listener_id == $listener and
        (.id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 29))] |
        length == 1) and all(.host_integrations[]; .type != "fail2ban")
    ' "${specFile}" >/dev/null 2>&1 || {
        dockerError 'Nginx 修复需要 v3 受管 TLS 入口；站点 Fail2ban 依赖原配置的来源见证，不能在此修复'
        return 1
    }
    for path in config data/subscription secrets/tls; do
        dockerTrafficSafePath "${root}" "${root}/${path}" &&
            [[ -d "${root}/${path}" && ! -L "${root}/${path}" ]] || return 1
    done
    [[ ! -e "${root}/config/nginx/default.conf" ||
        ( -f "${root}/config/nginx/default.conf" && ! -L "${root}/config/nginx/default.conf" ) ]] || return 1
    # 只修正文或缺失文件，不借重建接管其它属主、链接或权限漂移。
    while IFS= read -r -d '' path; do
        metadata=$(stat -c '%u:%g:%a:%h' -- "${path}") || return 1
        IFS=: read -r owner group mode links <<<"${metadata}"
        expectedOwner=0 expectedGroup=${PADM_DOCKER_CONTAINER_GID} expectedMode=640
        if [[ -d "${path}" ]]; then
            expectedMode=750
        elif [[ -f "${path}" && ! -L "${path}" && "${links}" == 1 ]]; then
            case "${path}" in
            "${root}/compose.json"|"${root}/deployment.json"|"${root}/images.env") expectedGroup=0 ;;
            "${root}/config/spec.json"|"${root}/config/share-groups.json"|*/users.base) expectedMode=600 expectedGroup=0 ;;
            "${root}/secrets/tls/"*.key) expectedMode=600 expectedOwner=${PADM_DOCKER_CONTAINER_UID} ;;
            esac
        else return 1; fi
        [[ "${mode}" == "${expectedMode}" ]] || return 1
        if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != 1 ]]; then
            [[ "${owner}" == "${expectedOwner}" && "${group}" == "${expectedGroup}" ]] || return 1
        else
            [[ -O "${path}" ]] || return 1
        fi
    done < <(find "${root}/config" "${root}/data/subscription" "${root}/secrets/tls" \
        "${root}/compose.json" "${root}/deployment.json" "${root}/images.env" -print0)
}

dockerEditBaselineValidate() {
    local specFile=$1 workspace=$2 alpnListener=${3:-} nginxRepairListener=${4:-} root baseline core directory state token invalidPath
    local metadata http01 subscriptionEnabled integrationTypes realityStream hostStream coreTypes legacySubscriptions cipher
    local -a managedPaths=()
    root=$(dockerInstallRoot) || return 1
    [[ -z "${alpnListener}" ]] || jq -e --arg listener "${alpnListener}" '
      [.core.protocols[] | select(.listener_id == $listener and .core == "xray" and
        (.id == 27 or .id == 29))] | length == 1
    ' "${specFile}" >/dev/null 2>&1 || return 1
    for token in config data/subscription data/xray data/sing-box data/static data/acme data/net \
        secrets/tls secrets/net/wireguard logs/nginx logs/subscription logs/acme \
        compose.json deployment.json images.env; do
        dockerTrafficSafePath "${root}" "${root}/${token}" || return 1
        if [[ -e "${root}/${token}" ]]; then
            managedPaths+=("${root}/${token}")
        fi
    done
    if [[ -n "${nginxRepairListener}" ]]; then
        [[ -z "${alpnListener}" ]] &&
            dockerEditNginxRepairInputsValidate "${specFile}" "${root}" "${nginxRepairListener}" || return 1
    fi
    if ((${#managedPaths[@]} > 0)); then
        invalidPath=$(find "${managedPaths[@]}" ! -type f ! -type d -print -quit) || return 1
        [[ -z "${invalidPath}" ]] || return 1
    fi
    dockerManagedSpecMatchesDeployment "${specFile}" "${root}/deployment.json" "${root}/images.env" || {
        dockerError '完整原始规格与部署记录不一致，不能接入编辑'
        return 1
    }
    metadata=$(jq -r '[
      (.tls.http01 == true), (.subscription.enabled == true), .subscription.token,
      ([.core.type, .core.secondary_type] | map(select(. != null)) | join(",")),
      ([.host_integrations[].type] | join(",")),
      (.reality_stream != null), (.reality_stream.host_website.network_mode == "host")
    ] | map(tostring) |
      if any(.[]; contains("|") or contains("\n") or contains("\r")) then
        error("基线元数据包含非法分隔符")
      else join("|") end' "${specFile}") || return 1
    IFS='|' read -r http01 subscriptionEnabled token coreTypes integrationTypes realityStream hostStream <<<"${metadata}"
    if [[ "${http01}" == true ]]; then
        dockerAcmeWebrootTreeValidate "${root}" "${root}/data/acme-webroot" || return 1
    fi
    baseline="${workspace}/baseline"
    mkdir -p -- "${baseline}/config/"{xray,sing-box,nginx,control,net/fail2ban,net/transparent} \
        "${baseline}/data/subscription" "${baseline}/logs/nginx" || return 1
    state=$(dockerTrafficReadState) || return 1
    while IFS= read -r core; do
        case "${core}" in
        xray) dockerGenerateXrayConfig "${specFile}" "${baseline}/config/xray/config.json" || return 1 ;;
        sing-box) dockerGenerateSingBoxConfig "${specFile}" "${baseline}/config/sing-box/config.json" || return 1 ;;
        *) return 1 ;;
        esac
        if [[ -e "${root}/config/${core}/users.base" ]]; then
            cp -- "${baseline}/config/${core}/config.json" "${baseline}/config/${core}/users.base" || return 1
            dockerTrafficRender "${core}" "${baseline}/config/${core}/users.base" "${state}" \
                >"${baseline}/config/${core}/config.json" || return 1
        elif [[ -e "${root}/data/traffic/state.json" ]]; then
            dockerError '旧部署有流量记录但缺少完整账号输入，不能无损接入编辑'
            return 1
        fi
    done <<<"${coreTypes//,/$'\n'}"
    dockerGenerateNginxConfig "${specFile}" "${baseline}/config/nginx/default.conf" || return 1
    [[ "${realityStream}" != true ]] ||
        dockerGenerateRealityStreamConfig "${specFile}" "${baseline}/config/nginx/stream/reality.conf" || return 1
    [[ "${hostStream}" != true ]] ||
        dockerGenerateRealityStreamMain "${specFile}" "${baseline}/config/nginx/stream/host-main" || return 1
    [[ ",${integrationTypes}," != *,fail2ban,* ]] ||
        dockerGenerateFail2banConfig "${specFile}" "${baseline}" || return 1
    [[ ",${integrationTypes}," != *,fail2ban-control,* ]] ||
        dockerGenerateControlFail2banConfig "${specFile}" "${baseline}" || return 1
    [[ ",${integrationTypes}," != *,fail2ban-ssh,* ]] ||
        dockerGenerateSshFail2banConfig "${specFile}" "${baseline}" || return 1
    dockerGeoPrepareCandidate "${root}" "${baseline}" || return 1
    dockerControlPrepareCandidate "${specFile}" "${baseline}" || return 1
    if [[ "${subscriptionEnabled}" == true ]]; then
        dockerGenerateSubscription "${specFile}" "${baseline}/data/subscription/${token}" || return 1
    fi
    dockerSubscriptionPrepareCandidate "${specFile}" "${baseline}" || return 1
    # 整目录替换前核对所有受影响的输入，不把额外账号、路由或手写配置默默丢弃。
    for directory in config/xray config/sing-box config/nginx config/net config/control data/subscription; do
        if [[ "${directory}" == config/control && ! -e "${root}/${directory}" ]]; then
            [[ -z "$(find "${baseline}/${directory}" -mindepth 1 -print -quit)" ]] && continue
        fi
        dockerTrafficSafePath "${root}" "${root}/${directory}" &&
            [[ -d "${root}/${directory}" &&
                -z "$(find "${root}/${directory}" ! -type f ! -type d -print -quit)" ]] || return 1
        if [[ -f "${baseline}/${directory}/config.json" ]]; then
            while IFS= read -r token; do
                [[ "${token}" == "${root}/${directory}/config.json" ||
                    "${token}" == "${root}/${directory}/users.base" ||
                    ( "${directory}" == config/xray &&
                        ( "${token}" == "${root}/config/xray/geo" ||
                        "${token}" == "${root}/config/xray/geo/geoip.dat" ||
                        "${token}" == "${root}/config/xray/geo/geosite.dat" ||
                        "${token}" == "${root}/config/xray/geo/state.json" ) ) ]] || {
                    dockerError '核心含未纳入完整规格的文件，不能无损接入编辑'
                    return 1
                }
            done < <(find "${root}/${directory}" -mindepth 1 -print)
            for token in config.json users.base; do
                [[ -e "${baseline}/${directory}/${token}" ]] || continue
                [[ -f "${root}/${directory}/${token}" ]] &&
                    jq -e -n --arg alpn "${alpnListener}" --arg directory "${directory}" \
                        --arg integrations "${integrationTypes}" \
                        --slurpfile spec "${specFile}" \
                        --slurpfile expected "${baseline}/${directory}/${token}" \
                        --slurpfile actual "${root}/${directory}/${token}" \
                        "${PADM_DOCKER_XRAY_SOCKS5_JQ}${PADM_DOCKER_SING_BOX_COMPAT_JQ}"'
                          # ALPN 专项仅忽略选中入站字段，完整账号输入与运行配置都要核对。
                          def comparable:
                            if $directory == "config/xray" then
                              normalize_xray_socks5($spec[0].routing.socks5)
                            else normalize_sing_box($spec[0]; false; false) end |
                            if $alpn != "" and $directory == "config/xray" then
                              .inbounds |= map(if .tag == $alpn then
                                del(.streamSettings.tlsSettings.alpn) else . end)
                            else . end;
                          ($expected | map(comparable)) as $e |
                          ($actual | map(comparable)) as $a |
                          $e == $a or (
                            # 仅兼容旧 TUN 模板缺少此规则，其余字段仍严格比对。
                            $directory == "config/sing-box" and
                            ($integrations | split(",") | index("tun") != null) and
                            ($e | map(if .route.rules == [{
                              inbound:["tun-in"],network:"icmp",action:"route",outbound:"direct"
                            }] then del(.route.rules) else . end)) == $a
                          )
                        ' >/dev/null 2>&1 || {
                    dockerError '核心账号或参数与完整规格不一致，不能无损接入编辑'
                    return 1
                }
            done
        else
            if [[ "${directory}" == config/nginx && -n "${nginxRepairListener}" ]]; then
                # 仅忽略被修复的顶层正文，其余文件仍须符合已知生成结果。
                if [[ -f "${root}/${directory}/default.conf" ]]; then
                    cp -- "${root}/${directory}/default.conf" "${baseline}/${directory}/default.conf" || return 1
                else
                    rm -f -- "${baseline}/${directory}/default.conf" || return 1
                fi
                dockerNginxDirectoryMatches "${specFile}" "${baseline}/${directory}" "${root}/${directory}"
            elif [[ "${directory}" == config/nginx ]]; then
                dockerNginxDirectoryMatches "${specFile}" "${baseline}/${directory}" "${root}/${directory}"
            elif [[ "${directory}" == data/subscription ]] &&
                ! diff -qr -- "${baseline}/${directory}" "${root}/${directory}" >/dev/null 2>&1 &&
                jq -e 'any(.core.protocols[]; .id == 22 or .id == 23 or
                  (.id == 2 and .xhttp.download != null and .xhttp.xPaddingBytes != null))' "${specFile}" >/dev/null; then
                # 主订阅和各分享组可能独立刷新，只接受完整的新旧生成正文。
                legacySubscriptions="${workspace}/legacy-subscriptions"
                mkdir -p -- "${legacySubscriptions}/data/subscription" "${legacySubscriptions}/config" || return 1
                for cipher in aes-128-gcm auto; do
                    if [[ "${subscriptionEnabled}" == true ]]; then
                        token=$(jq -er '.subscription.token' "${specFile}") || return 1
                        dockerGenerateSubscription "${specFile}" "${legacySubscriptions}/${directory}/${token}" published "${cipher}" false || return 1
                    fi
                    dockerSubscriptionPrepareCandidate "${specFile}" "${legacySubscriptions}" '' "${cipher}" false || return 1
                    for token in "${legacySubscriptions}/${directory}/"*; do
                        [[ -f "${token}" ]] || continue
                        if cmp -s -- "${token}" "${root}/${directory}/${token##*/}"; then
                            cp -- "${token}" "${baseline}/${directory}/${token##*/}" || return 1
                        fi
                    done
                    diff -qr -- "${baseline}/${directory}" "${root}/${directory}" >/dev/null 2>&1 && break
                done
                diff -qr -- "${baseline}/${directory}" "${root}/${directory}" >/dev/null 2>&1
            else
                diff -qr -- "${baseline}/${directory}" "${root}/${directory}" >/dev/null 2>&1
            fi || {
                dockerError '存在完整规格之外的站点、订阅或宿主配置，不能无损接入编辑'
                return 1
            }
        fi
    done
    dockerGenerateCompatibleControlCompose "${specFile}" "${root}/compose.json" "${root}" \
        >"${baseline}/compose.json" &&
        dockerGenerateDeployment "${specFile}" "${baseline}/deployment.json" || return 1
    : >"${baseline}/images.env"
    dockerGenerateImagesEnv "${specFile}" "${baseline}/images.env" "${root}" || return 1
    LC_ALL=C sort "${root}/images.env" >"${baseline}/images.actual.env" &&
        LC_ALL=C sort "${baseline}/images.env" >"${baseline}/images.expected.env" &&
        cmp -s -- "${baseline}/images.expected.env" "${baseline}/images.actual.env" || {
        dockerError '镜像环境文件或挂载根路径与部署不一致，已拒绝编辑'
        return 1
    }
    jq -en --slurpfile expected "${baseline}/compose.json" --slurpfile actual "${root}/compose.json" '
      def comparable: .services |= with_entries(.value.labels |= del(."io.padm.release"));
      ($actual | length) == 1 and ($expected[0] | comparable) == ($actual[0] | comparable)
    ' >/dev/null 2>&1 &&
        jq -en --slurpfile expected "${baseline}/deployment.json" \
            --slurpfile actual "${root}/deployment.json" '
          def input: {core: (.core | .protocol_ids |= sort),
            listeners: (.listeners | sort_by(.service, .public_port, .transport)),
              profiles: (.compose.profiles | sort), host_integrations, formats, port_hopping};
          ($actual | length) == 1 and ($expected[0] | input) == ($actual[0] | input)
        ' >/dev/null 2>&1 || {
        dockerError '监听器、编排或宿主集成不能从完整规格无损重建，已拒绝编辑'
        return 1
    }
}

dockerFallbackAlpnStatus() {
    local specFile=$1 workspace=$2 listener=${3:-} root selected key repairable nginxMatches=false token
    root=$(dockerInstallRoot) || return 1
    for token in config/xray/config.json config/nginx; do
        dockerTrafficSafePath "${root}" "${root}/${token}" || return 1
    done
    [[ -f "${root}/config/xray/config.json" && -d "${root}/config/nginx" &&
        -z "$(find "${root}/config/nginx" ! -type f ! -type d -print -quit)" ]] || return 1
    jq -es 'length == 1 and (.[0] | type == "object" and (.inbounds | type == "array"))' \
        "${root}/config/xray/config.json" >/dev/null 2>&1 || {
        dockerError '实际 Xray 配置缺失或损坏，不能读取 ALPN'
        return 1
    }
    selected="${workspace}/alpn-selected.json"
    jq --arg listener "${listener}" '
      [.core.protocols[] | select((.id == 27 or .id == 29) and
        ($listener == "" or .listener_id == $listener))] |
      if length > 0 then . else error("没有匹配的传统 TLS fallback 入口") end
    ' "${specFile}" >"${selected}" 2>/dev/null || {
        dockerError '没有匹配的传统 TLS fallback 入口'
        return 1
    }
    mkdir -p -- "${workspace}/alpn-nginx" || return 1
    dockerGenerateNginxConfig "${specFile}" "${workspace}/alpn-nginx/default.conf" &&
        dockerGenerateRealityStreamConfig "${specFile}" "${workspace}/alpn-nginx/stream/reality.conf" &&
        dockerGenerateRealityStreamMain "${specFile}" "${workspace}/alpn-nginx/stream/host-main" || return 1
    dockerNginxDirectoryMatches "${specFile}" "${workspace}/alpn-nginx" "${root}/config/nginx" &&
        nginxMatches=true
    : >"${workspace}/alpn-status.jsonl"
    while IFS= read -r key; do
        repairable=false
        dockerEditBaselineValidate "${specFile}" "${workspace}" "${key}" >/dev/null 2>&1 &&
            repairable=true
        jq -en --arg listener "${key}" --argjson repairable "${repairable}" \
            --argjson nginx "${nginxMatches}" --slurpfile entries "${selected}" \
            --slurpfile actual "${root}/config/xray/config.json" '
          ($entries[0][] | select(.listener_id == $listener)) as $entry |
          [$actual[0].inbounds[] | select(.tag == $listener)] as $inbounds |
          if ($inbounds | length) != 1 then error("入站缺失或重复") else
            $inbounds[0] as $inbound |
            ($entry.fallback_tls.alpn // ["h2","http/1.1"]) as $configured |
            $inbound.streamSettings.tlsSettings.alpn as $running |
            {listener_id:$listener, protocol:$entry.id,
             configured_alpn:$configured,
             running_alpn:(if ($running | type) == "array" then
               if ($running | length <= 3 and all(.[]; . == "h2" or . == "http/1.1"))
               then $running else null end
               else null end),
             recommended_alpn:["h2","http/1.1"],
             runtime_matches_spec:($running == $configured),
             recommended:($running == ["h2","http/1.1"]),
             h2_fallback:($inbound.settings.fallbacks == [
               {dest:("nginx:" + ($entry.fallback_tls.http_port | tostring)),xver:1},
               {alpn:"h2",dest:("nginx:" + ($entry.fallback_tls.http2_port | tostring)),xver:1}]),
             nginx_matches_spec:$nginx, repairable:$repairable}
          end
        ' >>"${workspace}/alpn-status.jsonl" 2>/dev/null || {
            dockerError '实际 Xray 入站缺失、重复或损坏，无法诊断 ALPN'
            return 1
        }
    done < <(jq -r '.[].listener_id' "${selected}")
    jq -s '.' "${workspace}/alpn-status.jsonl"
}

dockerRealityProbeRun() (
    local seconds=$1 directory cidFile status=0 cid=
    local -a network=()
    shift
    if [[ -n "${dockerRealityProbeNetwork:-}" ]]; then
        [[ "${dockerRealityProbeNetwork}" == host || "${dockerRealityProbeNetwork}" =~ ^container:[0-9a-f]{64}$ ]] || return 1
        network=(--network "${dockerRealityProbeNetwork}")
    fi
    directory=$(mktemp -d "${TMPDIR:-/tmp}/padm-reality-probe.XXXXXX") || return 1
    cidFile="${directory}/cid"
    trap 'status=$?; if [[ -f "${cidFile}" && ! -L "${cidFile}" ]]; then cid=$(<"${cidFile}"); fi; if [[ "${cid}" =~ ^[a-f0-9]{64}$ ]]; then docker rm -f "${cid}" >/dev/null 2>&1 || true; fi; rm -f -- "${cidFile}"; rmdir -- "${directory}"; exit "${status}"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    # 保留终端信号组；私有 cidfile 仅用于退出时清理本次容器。
    timeout --foreground -k 2 "${seconds}" docker run --rm --cidfile "${cidFile}" --read-only \
        --cap-drop ALL --security-opt no-new-privileges "${network[@]}" "$@" || status=$?
    return "${status}"
)

dockerRealityTargetNetworkRecords() {
    local opsImage=$1 host=$2
    shift 2
    dockerRealityProbeRun 60 --entrypoint python3 "${opsImage}" -c '
import json
import socket
import sys
import urllib.parse
import urllib.request

host = sys.argv[1]
addresses = []
missing_codes = {socket.EAI_NONAME}
if hasattr(socket, "EAI_NODATA"):
    missing_codes.add(socket.EAI_NODATA)
for family in (socket.AF_INET, socket.AF_INET6):
    try:
        records = socket.getaddrinfo(host, None, family, socket.SOCK_STREAM)
    except socket.gaierror as error:
        if error.errno not in missing_codes:
            raise
        continue
    for record in records:
        ip = record[4][0]
        if ip not in addresses:
            addresses.append(ip)
if not addresses:
    raise SystemExit(2)
if len(sys.argv) > 2 and sys.argv[2] == "addresses":
    print("\n".join(addresses))
    raise SystemExit(0)

for ip in addresses:
    asn = org = ""
    encoded = urllib.parse.quote(ip, safe="")
    request = urllib.request.Request(
        "https://api.bgpview.io/ip/" + encoded,
        headers={"User-Agent": "padm-reality-check/1"},
    )
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            prefixes = json.load(response).get("data", {}).get("prefixes") or []
        if prefixes:
            data = prefixes[0].get("asn") or {}
            if data.get("asn"):
                asn = "AS" + str(data["asn"])
                org = str(data.get("name") or "")
    except Exception:
        pass
    if not asn:
        request = urllib.request.Request(
            "https://ipinfo.io/" + encoded + "/org",
            headers={"User-Agent": "padm-reality-check/1"},
        )
        try:
            with urllib.request.urlopen(request, timeout=5) as response:
                value = response.read(4096).decode("utf-8", "replace").strip()
            fields = value.split(maxsplit=1)
            if fields and fields[0].startswith("AS") and fields[0][2:].isdigit():
                asn = fields[0]
                org = fields[1] if len(fields) > 1 else ""
        except Exception:
            pass
    org = " ".join(org.split())
    org = "".join(char for char in org if ord(char) >= 32 and ord(char) != 127)[:256]
    print(ip, asn or "unknown", org or "unknown", sep="\t")
' "${host}" "$@"
}

dockerRealityTargetTlsPing() {
    local xrayImage=$1 ip=$2 sni=$3 port=$4
    local timeoutSeconds=${PADM_DOCKER_REALITY_TLS_TIMEOUT:-20}
    [[ "${timeoutSeconds}" =~ ^[0-9]+$ && "${timeoutSeconds}" -gt 0 ]] || timeoutSeconds=20
    dockerRealityProbeRun "${timeoutSeconds}" "${xrayImage}" tls ping -ip "${ip}" "${sni}:${port}" 2>&1 || true
}

dockerRealityTargetsValidate() {
    local specFile=$1
    jq -e 'any(.core.protocols[]; .id == 1 or .id == 2 or .id == 26)' "${specFile}" >/dev/null || return 0
    # 安全门与菜单复用当前原生评分和风险算法，只读验证不更新目标库。
    source "${DOCKER_BUNDLE_SOURCE_ROOT}/docker/lib/reality-targets.sh" || return 1
    dockerRealityTargetAction "${specFile}" validate
}

dockerCurrentOwnsPort() {
    local root port transport=${2:-tcp}
    root=$(dockerInstallRoot) || return 1
    port=$1
    [[ -f "${root}/deployment.json" && ! -L "${root}/deployment.json" ]] || return 1
    if jq -e --argjson port "${port}" --arg transport "${transport}" \
        'any(.listeners[]?; .public_port == $port and .transport == $transport)' \
        "${root}/deployment.json" >/dev/null 2>&1; then
        return 0
    fi
    [[ "${port}" == 15443 && "${transport}" == tcp ]] &&
        jq -e '.reality_stream.host_website.network_mode == "host"' \
            "${root}/config/spec.json" >/dev/null 2>&1
}

dockerTcpPortIsListening() {
    local port=$1 hexPort
    hexPort=$(printf '%04X' "${port}") || return 1
    awk -v port=":${hexPort}" '
      $2 ~ port "$" && $4 == "0A" { found = 1 }
      END { exit(found ? 0 : 1) }
    ' /proc/net/tcp /proc/net/tcp6 2>/dev/null
}

dockerConfigurePortsAvailable() {
    local specFile=$1 port transport projects wireguardPort key
    local -A desiredPorts=()
    while IFS='|' read -r port transport; do
        key="${port}|${transport}"
        if [[ -n "${desiredPorts[${key}]+x}" ]]; then
            dockerError "配置内重复使用 ${transport^^} 端口: ${port}"
            return 1
        fi
        desiredPorts[${key}]=1
        dockerCurrentOwnsPort "${port}" "${transport}" && continue
        if { [[ "${transport}" == "tcp" ]] && dockerTcpPortIsListening "${port}"; } ||
            { [[ "${transport}" == "udp" ]] && dockerUdpPortIsListening "${port}"; }; then
            dockerError "宿主 ${transport^^} 端口已被占用: ${port}"
            return 1
        fi
        projects=$(docker ps --filter "publish=${port}/${transport}" \
            --format '{{.Label "com.docker.compose.project"}}' 2>/dev/null) || return 1
        if [[ -n "${projects//[[:space:]]/}" ]]; then
            dockerError "Docker 已发布宿主端口: ${port}"
            return 1
        fi
    done < <(
        jq -r '
          . as $request |
          ([.core.protocols[] |
              (if .id == 30 then "tcp", "udp" elif .id == 3 or .id == 31 then "udp" else "tcp" end) as $transport |
              if $request.reality_stream != null and
                (.listener_id == $request.reality_stream.listener_id or .listener_id == $request.reality_stream.website_listener_id)
              then .public_port = 443 else . end |
              "\(.public_port)|\($transport)"] +
          [.host_integrations[] | select(.type == "tproxy" or .type == "redirect") |
            "\(.settings.port)|tcp", (if .type == "tproxy" then "\(.settings.port)|udp" else empty end)] +
          [if .tls.http01 == true then "80|tcp" else empty end] +
          [if .relay.http != null then "\(.relay.http.port)|tcp" else empty end] +
          [.port_aliases[]? as $alias | $request.core.protocols[] |
            select(.listener_id == $alias.listener_id) |
            (if .id == 30 then "tcp", "udp" elif .id == 3 or .id == 31 then "udp" else "tcp" end) as $transport |
            "\($alias.public_port)|\($transport)"] +
          [if .reality_stream.host_website.network_mode == "host" then "15443|tcp" else empty end]) | unique[]
        ' "${specFile}"
        if jq -e 'any(.host_integrations[]; .type == "wireguard")' "${specFile}" >/dev/null; then
            wireguardPort=$(dockerWireGuardListenPort) || exit 1
            printf '%s|udp\n' "${wireguardPort}"
        fi
        jq -r 'if .control != null then "\(.control.listen.port)|tcp" else empty end' "${specFile}"
    )
}

dockerUdpPortIsListening() {
    local port=$1 hexPort
    hexPort=$(printf '%04X' "${port}") || return 1
    awk -v port=":${hexPort}" '
      $2 ~ port "$" && $4 == "07" { found = 1 }
      END { exit(found ? 0 : 1) }
    ' /proc/net/udp /proc/net/udp6 2>/dev/null
}

dockerCreateConfigurationCandidate() {
    local root candidate directory
    local -a directories=()
    root=$(dockerInstallRoot) || return 1
    if [[ -n "${DOCKER_RECOVERY_CANDIDATE:-}" &&
        "${FUNCNAME[1]:-}" == dockerConfigureApply &&
        "${FUNCNAME[2]:-}" == dockerRecoveryCommand ]]; then
        candidate=${DOCKER_RECOVERY_CANDIDATE}
        [[ "${candidate}" == "${root}/.candidate."* &&
            ! -e "${candidate}" && ! -L "${candidate}" ]] &&
            mkdir -m 0700 -- "${candidate}" || return 1
    else
        candidate=$(mktemp -d "${root}/.candidate.XXXXXX") || return 1
    fi
    dockerManagedPathIsSafe "${root}" "${candidate}" || return 1
    for directory in \
        config/xray config/sing-box config/nginx config/control config/net/fail2ban config/net/transparent \
        data/xray data/sing-box data/static data/subscription data/acme \
        data/net/wireguard data/net/fail2ban data/net/control-fail2ban data/net/ssh-fail2ban data/net/transparent data/control-source \
        secrets/tls secrets/net/wireguard logs/nginx logs/subscription logs/acme logs/control; do
        directories+=("${candidate}/${directory}")
    done
    mkdir -p -- "${directories[@]}" || {
        dockerRemoveManagedTree "${root}" "${candidate}" || true
        return 1
    }
    chmod 0750 "${candidate}" || return 1
    DOCKER_CONFIG_BACKUP=
    DOCKER_CONFIG_SWITCHED=0
    DOCKER_CONFIG_IPV6_TOUCHED=0
    DOCKER_CONFIG_STREAM_TRANSITION=0
    DOCKER_CONFIG_CANDIDATE=${candidate}
}

dockerWireGuardConfigFile() {
    local root
    root=$(dockerInstallRoot) || return 1
    if [[ -n "${DOCKER_WIREGUARD_INPUT:-}" ]]; then
        printf '%s\n' "${DOCKER_WIREGUARD_INPUT}/wg-padm.conf"
        return 0
    fi
    printf '%s\n' "${root}/secrets/net/wireguard/wg-padm.conf"
}

dockerWireGuardMigrationRoleCheck() {
    local spec=$1 directory=$2 role addresses
    role=$(jq -er 'if has("control") then "main"
        elif has("control_sync") then "controlled" else "standalone" end' "${spec}") || return 1
    [[ "${role}" != standalone ]] || return 0
    if jq -e '.control.schema_version == 2 and .control_sync == null' "${spec}" >/dev/null; then
        addresses=$(python3 -B "${DOCKER_LIB_DIR}/wireguard-config.py" peers --directory "${directory}") &&
            jq -en --argjson addresses "${addresses}" --slurpfile spec "${spec}" '
              $spec[0].control as $control |
              $addresses.address == $control.listen.address and
              all($control.peers[]; .address as $address |
                any($addresses.peers[]; .address == $address))
            ' >/dev/null || {
            dockerError 'v2 控制地址必须全部对应现有 canonical WireGuard Peer，暂不支持关联改址'
            return 1
        }
        return 0
    fi
    addresses=$(python3 -B "${DOCKER_LIB_DIR}/wireguard-config.py" addresses \
        --directory "${directory}") &&
        jq -en --argjson addresses "${addresses}" --slurpfile spec "${spec}" '
          $spec[0] as $s |
          if $s.control.role == "main" then
            $s.control_sync == null and
            $addresses == {address:$s.control.listen.address,peer_address:$s.control.peer.address}
          else
            $s.control == null and $s.control_sync.role == "controlled" and
            $addresses == {address:$s.control_sync.connection.peer_address,
              peer_address:$s.control_sync.connection.listen.address}
          end
        ' >/dev/null 2>&1 || {
        dockerError '控制角色迁移必须保持本机与唯一 Peer 的隧道地址不变'
        return 1
    }
}

dockerWireGuardMigrationSpecRole() {
    local previous=$1 source=$2 input=$3 root directory
    root=$(dockerInstallRoot) || return 1
    directory=${input%/wireguard}
    [[ "${directory#"${root}/.wireguard."}" =~ ^[A-Za-z0-9]{6}$ &&
        "${source}" == "${directory}/spec.json" &&
        -f "${source}" && ! -L "${source}" &&
        "$(stat -c '%u:%g:%a:%h' -- "${source}")" == 0:0:600:1 ]] &&
        dockerTrafficSafePath "${root}" "${source}" || return 1
    # 关联改址只能改角色地址；主控同时撤权，其余身份、版本和业务输入全部冻结。
    jq -ern --slurpfile current "${previous}" --slurpfile next "${source}" '
      select(($current | length) == 1 and ($next | length) == 1) |
      $current[0] as $old | $next[0] as $new |
      if $old.control.role == "main" and $new.control.role == "main" and
        $old.control.schema_version == 1 and $new.control.schema_version == 1 and
        $old.control_sync == null and $new.control_sync == null and
        $new.control.peer.enabled == false and $new.control.peer.expires_at == 1 and
        ($old.control.listen.address != $new.control.listen.address or
          $old.control.peer.address != $new.control.peer.address) and
        ($old | del(.control.listen.address,.control.peer.address,
          .control.peer.enabled,.control.peer.expires_at)) ==
        ($new | del(.control.listen.address,.control.peer.address,
          .control.peer.enabled,.control.peer.expires_at))
      then "main"
      elif $old.control == null and $new.control == null and
        $old.control_sync.role == "controlled" and $new.control_sync.role == "controlled" and
        ($old.control_sync.connection | type) == "object" and
        ($new.control_sync.connection | type) == "object" and
        ($old.control_sync.connection.listen.address != $new.control_sync.connection.listen.address or
          $old.control_sync.connection.peer_address != $new.control_sync.connection.peer_address) and
        ($old | del(.control_sync.connection.listen.address,.control_sync.connection.peer_address)) ==
        ($new | del(.control_sync.connection.listen.address,.control_sync.connection.peer_address))
      then "controlled"
      else empty end
    ' 2>/dev/null
}

dockerWireGuardMigrationDependenciesCheck() {
    local spec=$1 root directory role
    role=$(jq -er 'if has("control") then "main"
        elif has("control_sync") then "controlled" else "standalone" end' "${spec}") || return 1
    [[ "${role}" != standalone ]] || return 0
    root=$(dockerInstallRoot) || return 1
    if [[ "${role}" == main ]]; then
        dockerControlLogScheduleValidate "${root}" || return 1
        if [[ -f "${root}/data/control-log/schedule.json" ]] &&
            jq -e '.enabled == true' "${root}/data/control-log/schedule.json" >/dev/null; then
            dockerError '迁移前请先停用控制日志自动轮转'
            return 1
        fi
        jq -e 'all(.host_integrations[]; .type != "fail2ban-control")' "${spec}" >/dev/null || {
            dockerError '迁移前请先停用控制面 Fail2ban，迁移后重新核验来源再启用'
            return 1
        }
        directory="${root}/data/control-source"
        dockerTrafficSafePath "${root}" "${directory}" || return 1
        if [[ -e "${directory}" || -L "${directory}" ]]; then
            [[ -d "${directory}" &&
                "$(stat -c '%a:%u:%g' "${directory}")" == "750:0:${PADM_DOCKER_CONTAINER_GID}" &&
                -z "$(find "${directory}" -mindepth 1 -print -quit)" ]] || {
                dockerError '控制来源挑战未完成或登记目录不安全，拒绝迁移'
                return 1
            }
        fi
    else
        dockerControlSyncScheduleValidate "${root}" || return 1
        [[ ! -e "${root}/secrets/control-sync" && ! -L "${root}/secrets/control-sync" ]] || {
            dockerError '迁移前请先停用被控账号自动同步，连通恢复后可用原邀请重新启用'
            return 1
        }
    fi
}

dockerWireGuardMigrationDirectoryCheck() {
    local directory=$1 expected=${2:-} reference=${3:-} public name
    [[ -z "${expected}" || "$(stat -c '%d:%i' "${directory}")" == "${expected}" ]] || return 1
    public=$(python3 -B "${DOCKER_LIB_DIR}/wireguard-config.py" status --directory "${directory}") &&
        jq -e '.configured == true' <<<"${public}" >/dev/null || return 1
    if [[ -n "${reference}" ]]; then
        for name in identity.json private.key wg-padm.conf; do
            cmp -s -- "${directory}/${name}" "${reference}/${name}" || return 1
        done
    fi
}

dockerWireGuardRecoveryInputCheck() {
    local candidate=$1 state=$2 root metadata stage
    root=$(dockerInstallRoot) || return 1
    [[ -n "${DOCKER_RECOVERY_INPUT:-}" && -n "${DOCKER_RECOVERY_CANDIDATE:-}" &&
        "${candidate}" == "${DOCKER_RECOVERY_CANDIDATE}" &&
        "${DOCKER_WIREGUARD_INPUT:-}" == "${DOCKER_RECOVERY_INPUT}/secrets/net/wireguard" ]] || return 1
    metadata=$(python3 -B "${DOCKER_LIB_DIR}/recovery.py" transaction-metadata \
        --root "${root}" --project "${PADM_DOCKER_PROJECT}") &&
        stage=$(jq -er '.input_stage' <<<"${metadata}") &&
        jq -e --arg state "${state}" --arg candidate "${candidate#"${root}/"}" \
            '.state == $state and .candidate == $candidate' <<<"${metadata}" >/dev/null &&
        [[ "${DOCKER_RECOVERY_INPUT}" == "${root}/${stage}/input" &&
            "$(stat -c '%u:%g:%a' "${root}/${stage}")" == 0:0:700 &&
            "$(stat -c '%u:%g:%a' "${DOCKER_RECOVERY_INPUT}")" == 0:0:700 ]] &&
        dockerTrafficSafePath "${root}" "${candidate}" &&
        dockerTrafficSafePath "${root}" "${DOCKER_WIREGUARD_INPUT}" &&
        dockerWireGuardMigrationDirectoryCheck "${DOCKER_WIREGUARD_INPUT}"
}

dockerControllerRecoveryInputCheck() {
    local sourceSpec=$1 mode=$2 root draft file
    [[ "${FUNCNAME[1]:-}" == dockerConfigureApply &&
        "${FUNCNAME[2]:-}" == dockerRecoveryCommand && "${rebuildController:-0}" == 1 &&
        -n "${DOCKER_RECOVERY_CONTROLLER_SPEC:-}" ]] || return 1
    case "${mode}:${action:-}" in
    preview:preview) ;;
    recovery:apply)
        [[ "${confirm:-}" == PADM-DOCKER-RESTORE-CONTROLLER-ISOLATED ]] || return 1
        ;;
    *) return 1 ;;
    esac
    dockerWireGuardRecoveryInputCheck "${DOCKER_RECOVERY_CANDIDATE:-}" preparing || return 1
    root=$(dockerInstallRoot) || return 1
    draft="${DOCKER_RECOVERY_INPUT%/input}/draft"
    [[ "${sourceSpec}" == "${draft}/spec.json" &&
        "${DOCKER_RECOVERY_CONTROLLER_SPEC}" == "${draft}/controller-spec.json" &&
        -d "${draft}" && ! -L "${draft}" &&
        "$(stat -c '%u:%g:%a' -- "${draft}")" == 0:0:700 ]] &&
        dockerTrafficSafePath "${root}" "${draft}" || return 1
    for file in "${DOCKER_RECOVERY_INPUT}/config/spec.json" \
        "${DOCKER_RECOVERY_CONTROLLER_SPEC}" "${sourceSpec}"; do
        [[ -f "${file}" && ! -L "${file}" &&
            "$(stat -c '%u:%g:%a:%h' -- "${file}")" == 0:0:600:1 ]] &&
            dockerTrafficSafePath "${root}" "${file}" || return 1
    done
    python3 -B "${DOCKER_LIB_DIR}/recovery.py" controller-inputs \
        --directory "${DOCKER_RECOVERY_INPUT}" >/dev/null || return 1
    # 重建只换身份并撤销旧授权；业务草稿仅接受既有的空账号规范化。
    jq -en --slurpfile previous "${DOCKER_RECOVERY_INPUT}/config/spec.json" \
        --slurpfile rebuilt "${DOCKER_RECOVERY_CONTROLLER_SPEC}" --slurpfile draft "${sourceSpec}" '
      def business_normalized:
        if (.accounts // [] | length) == 0 then del(.accounts) else . end;
      def controller_peers:
        if .control.schema_version == 1 then [.control.peer]
        elif .control.schema_version == 2 then .control.peers
        else error("主控版本不支持") end;
      def controller_normalized:
        .control |= (del(.node_id,.revision,.last_digest) |
          if .schema_version == 1 then
            .peer |= del(.id,.token_sha256,.enabled,.expires_at)
          elif .schema_version == 2 then
            .peers |= map(del(.id,.token_sha256,.enabled,.expires_at))
          else error("主控版本不支持") end);
      ($previous | length) == 1 and ($rebuilt | length) == 1 and ($draft | length) == 1 and
      ($previous[0] as $old | $rebuilt[0] as $new |
        ($old | controller_peers) as $oldPeers | ($new | controller_peers) as $newPeers |
        ([$old.control.node_id] + [$oldPeers[].id] +
          [$old.accounts[]? | .id,.uuid]) as $occupied |
        ([$new.control.node_id] + [$newPeers[].id]) as $newIds |
        [$oldPeers[].token_sha256] as $oldTokens | [$newPeers[].token_sha256] as $newTokens |
        $old.control.role == "main" and $new.control.role == "main" and
        $old.control_sync == null and $new.control_sync == null and
        ($newIds | length) == ($newIds | unique | length) and
        all($newIds[]; . as $id | ($occupied | index($id)) == null) and
        ($newTokens | length) == ($newTokens | unique | length) and
        all($newTokens[]; . as $token | ($oldTokens | index($token)) == null) and
        all($newPeers[]; .enabled == false and .expires_at == 1) and
        $new.control.revision == 0 and $new.control.last_digest == null and
        ($old | controller_normalized) == ($new | controller_normalized) and
        ($new | business_normalized) == ($draft[0] | business_normalized))
    ' >/dev/null
}

dockerWireGuardMigrationInstall() {
    local candidate=$1 root directory previous ids audited pending=0 intTrap termTrap result=0
    local DOCKER_WIREGUARD_INPUT=
    root=$(dockerInstallRoot) || return 1
    directory="${root}/secrets/net/wireguard"
    previous="${candidate}/wireguard.previous"
    dockerWireGuardMigrationDirectoryCheck "${directory}" '' "${DOCKER_CONFIG_BACKUP}/secrets/net/wireguard" &&
        dockerWireGuardMigrationDirectoryCheck "${candidate}/secrets/net/wireguard" '' \
            "${DOCKER_CONFIG_WIREGUARD_SOURCE}" &&
        [[ ! -e "${previous}" && ! -L "${previous}" ]] || return 1
    ids=$(dockerWireGuardContainer running) || return 1
    DOCKER_CONFIG_WIREGUARD_PARENT=$(stat -c '%d:%i' "${root}/secrets/net") &&
        DOCKER_CONFIG_WIREGUARD_OLD=$(stat -c '%d:%i' "${directory}") &&
        DOCKER_CONFIG_WIREGUARD_NEW=$(stat -c '%d:%i' "${candidate}/secrets/net/wireguard") || return 1
    # 停止与登记之间暂存信号，恢复只能操作本次审计的目录和容器。
    intTrap=$(trap -p INT)
    termTrap=$(trap -p TERM)
    trap 'pending=130' INT
    trap 'pending=143' TERM
    if docker stop -t 30 "${ids}" >/dev/null; then
        DOCKER_CONFIG_SWITCHED=1
        DOCKER_CONFIG_WIREGUARD_MIGRATION=1
        if audited=$(dockerWireGuardContainer exited) && [[ "${audited}" == "${ids}" ]] &&
            dockerWireGuardMigrationDirectoryCheck "${directory}" "${DOCKER_CONFIG_WIREGUARD_OLD}" \
                "${DOCKER_CONFIG_BACKUP}/secrets/net/wireguard" &&
            mv -- "${directory}" "${previous}" &&
            mv -- "${candidate}/secrets/net/wireguard" "${directory}"; then
            :
        else
            result=1
        fi
    else
        result=1
    fi
    if [[ -n "${intTrap}" ]]; then eval "${intTrap}"; else trap - INT; fi
    if [[ -n "${termTrap}" ]]; then eval "${termTrap}"; else trap - TERM; fi
    if [[ "${pending}" != 0 ]]; then
        if [[ "${pending}" == 130 ]]; then kill -INT "${BASHPID}"; else kill -TERM "${BASHPID}"; fi
        return 1
    fi
    return "${result}"
}

dockerWireGuardMigrationRuntimeCheck() {
    local mode=${1:-current} root ids source image
    local DOCKER_WIREGUARD_INPUT=
    root=$(dockerInstallRoot) || return 1
    ids=$(docker ps -aq --no-trunc --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=net-wireguard \
        --filter label=com.docker.compose.oneoff=False) || return 1
    if [[ -z "${ids}" ]]; then
        image=$(jq -er '.images.net' "${DOCKER_CONFIG_BACKUP}/config/spec.json") || return 1
        docker run --rm --network host --read-only --cap-drop ALL \
            --security-opt no-new-privileges --pids-limit 16 --user 0:0 \
            --entrypoint /bin/sh "${image}" -ec \
            'ip -o link show >/dev/null && ! ip link show dev wg-padm >/dev/null 2>&1' </dev/null
        return $?
    fi
    [[ "${ids}" =~ ^[a-f0-9]{64}$ ]] || return 1
    for source in "${root}/secrets/net/wireguard" "${DOCKER_CONFIG_BACKUP}/secrets/net/wireguard"; do
        DOCKER_WIREGUARD_INPUT=${source}
        if [[ "${mode}" == current ]] && dockerWireGuardContainer running >/dev/null 2>&1; then
            return 0
        fi
        dockerWireGuardContainer exited 0 >/dev/null 2>&1 && return 0
    done
    dockerError 'WireGuard 恢复前容器或接口归属变化，保留私密目录和现场'
    return 1
}

dockerWireGuardMigrationRestore() {
    local action=$1 root directory previous
    [[ "${DOCKER_CONFIG_WIREGUARD_MIGRATION:-0}" == 1 ]] || return 0
    root=$(dockerInstallRoot) || return 1
    directory="${root}/secrets/net/wireguard"
    previous="${DOCKER_CONFIG_CANDIDATE}/wireguard.previous"
    dockerTrafficSafePath "${root}" "${directory}" &&
        dockerTrafficSafePath "${root}" "${previous}" &&
        [[ "$(stat -c '%d:%i' "${root}/secrets/net")" == "${DOCKER_CONFIG_WIREGUARD_PARENT}" ]] || return 1
    if [[ -e "${previous}" || -L "${previous}" ]]; then
        dockerWireGuardMigrationDirectoryCheck "${previous}" "${DOCKER_CONFIG_WIREGUARD_OLD}" \
            "${DOCKER_CONFIG_BACKUP}/secrets/net/wireguard" || return 1
        if [[ -e "${directory}" || -L "${directory}" ]]; then
            dockerWireGuardMigrationDirectoryCheck "${directory}" "${DOCKER_CONFIG_WIREGUARD_NEW}" \
                "${DOCKER_CONFIG_WIREGUARD_SOURCE}" || return 1
        fi
        [[ "${action}" != apply ]] || {
            if [[ -e "${directory}" ]]; then
                dockerRemoveManagedTree "${root}" "${directory}" || return 1
            fi
            mv -- "${previous}" "${directory}" || return 1
        }
    else
        dockerWireGuardMigrationDirectoryCheck "${directory}" "${DOCKER_CONFIG_WIREGUARD_OLD}" \
            "${DOCKER_CONFIG_BACKUP}/secrets/net/wireguard" || return 1
    fi
}

dockerWireGuardListenPort() {
    local configFile port
    configFile=$(dockerWireGuardConfigFile) || return 1
    port=$(awk -F= '
      /^[[:space:]]*ListenPort[[:space:]]*=/ {
        value=$2; gsub(/[[:space:]]/, "", value); print value
      }
    ' "${configFile}") || return 1
    [[ "${port}" =~ ^[0-9]+$ && "${port}" -ge 1 && "${port}" -le 65535 ]] || return 1
    [[ "$(grep -Ec '^[[:space:]]*ListenPort[[:space:]]*=' "${configFile}")" == "1" ]] || return 1
    printf '%s\n' "${port}"
}

dockerHostIntegrationInputsValidate() {
    local specFile=$1 configFile
    jq -e 'any(.host_integrations[]; .type == "wireguard")' "${specFile}" >/dev/null || return 0
    configFile=$(dockerWireGuardConfigFile) || return 1
    [[ -f "${configFile}" && ! -L "${configFile}" && -O "${configFile}" ]] &&
        dockerPrivateFileIsRestricted "${configFile}" || {
        dockerError "WireGuard 配置必须是 root 持有且组/其他用户无权限的普通文件: ${configFile}"
        return 1
    }
    if grep -Eiq '^[[:space:]]*(PreUp|PostUp|PreDown|PostDown|SaveConfig|DNS)[[:space:]]*=' "${configFile}" ||
        [[ "$(grep -Ec '^[[:space:]]*\[Interface\][[:space:]]*$' "${configFile}")" != "1" ]] ||
        [[ "$(grep -Ec '^[[:space:]]*PrivateKey[[:space:]]*=' "${configFile}")" != "1" ]] ||
        ! dockerWireGuardListenPort >/dev/null; then
        dockerError 'WireGuard 配置无效，或包含不允许在容器中执行的 hook/DNS/SaveConfig'
        return 1
    fi
}

dockerStageHostIntegrationFiles() {
    local specFile=$1 candidate=$2 configFile
    jq -e 'any(.host_integrations[]; .type == "wireguard")' "${specFile}" >/dev/null || return 0
    configFile=$(dockerWireGuardConfigFile) || return 1
    cp -- "${configFile}" "${candidate}/secrets/net/wireguard/wg-padm.conf" &&
        chmod 0600 "${candidate}/secrets/net/wireguard/wg-padm.conf" || return 1
    if [[ -n "${DOCKER_WIREGUARD_INPUT:-}" ]]; then
        cp -- "${DOCKER_WIREGUARD_INPUT}/"{identity.json,private.key} \
            "${candidate}/secrets/net/wireguard/" &&
            chmod 0700 "${candidate}/secrets/net/wireguard" &&
            chmod 0600 "${candidate}/secrets/net/wireguard/"{identity.json,private.key} &&
            dockerWireGuardMigrationDirectoryCheck "${candidate}/secrets/net/wireguard" ||
            return 1
    fi
}

dockerGenerateControlFail2banConfig() {
    local specFile=$1 candidate=$2 maxRetry=${3:-} findTime=${4:-} banTime=${5:-} address port directory metadata
    if [[ "$#" -eq 2 ]]; then
        jq -e 'any(.host_integrations[]; .type == "fail2ban-control")' "${specFile}" >/dev/null || return 0
        metadata=$(jq -er '
          . as $spec |
          .host_integrations[] | select(.type == "fail2ban-control") | .settings as $settings |
          ($spec.control | select(.role == "main" and .listen.interface == "wg-padm") |
            .listen.address | select(type == "string")) as $address |
          ($spec.control.listen.port |
            select(type == "number" and floor == . and . >= 1024 and . <= 65535)) as $port |
          [$settings.max_retry, $settings.find_time, $settings.ban_time, $address, $port] |
          map(tostring) |
          if any(.[]; contains("|") or contains("\n") or contains("\r")) then
            error("控制防护元数据包含非法分隔符")
          else join("|") end' "${specFile}") || return 1
        [[ "${metadata}" != *$'\n'* ]] || return 1
        IFS='|' read -r maxRetry findTime banTime address port <<<"${metadata}"
    elif [[ "$#" -ne 5 ]]; then
        return 1
    fi
    [[ "${maxRetry}" =~ ^[1-9][0-9]*$ && "${findTime}" =~ ^[1-9][0-9]*$ &&
        "${banTime}" =~ ^[1-9][0-9]*$ &&
        "${#maxRetry}" -le 2 && "${#findTime}" -le 5 && "${#banTime}" -le 6 ]] &&
        ((maxRetry <= 20 && findTime >= 60 && findTime <= 86400 &&
          banTime >= 60 && banTime <= 604800)) || return 1
    if [[ "$#" -eq 5 ]]; then
        metadata=$(jq -er '
          . as $spec |
          (.control | select(.role == "main" and .listen.interface == "wg-padm") |
            .listen.address | select(type == "string")) as $address |
          ($spec.control.listen.port |
            select(type == "number" and floor == . and . >= 1024 and . <= 65535)) as $port |
          [$address, $port] | map(tostring) |
          if any(.[]; contains("|") or contains("\n") or contains("\r")) then
            error("控制防护元数据包含非法分隔符")
          else join("|") end' "${specFile}") || return 1
        [[ "${metadata}" != *$'\n'* ]] || return 1
        IFS='|' read -r address port <<<"${metadata}"
    fi
    dockerControlPrivateAddressIsValid "${address}" || return 1
    directory="${candidate}/config/net/control-fail2ban"
    mkdir -p -- "${directory}" || return 1
    # 只读取独立认证日志；目标和端口精确绑定，不把来源回执当作认证失败。
    cat >"${directory}/padm-control.conf" <<EOF
[Definition]
datepattern = {^LN-BEG}%%Y-%%m-%%dT%%H:%%M:%%S.%%fZ
failregex = ^ control-request status=401 source=<HOST> target=${address//./\\.} port=${port}$
ignoreregex =
EOF
    cat >"${directory}/padm-control-input.conf" <<'EOF'
[INCLUDES]
before = iptables.conf

[Definition]
actionstart_on_demand = false
actionstart = sh /usr/local/bin/padm-entrypoint fail2ban-control-action start "$PADM_FAIL2BAN_CONTROL_TOKEN" <iptables>
actionstop = sh /usr/local/bin/padm-entrypoint fail2ban-control-action stop "$PADM_FAIL2BAN_CONTROL_TOKEN" <iptables>
actionflush = sh /usr/local/bin/padm-entrypoint fail2ban-control-action flush "$PADM_FAIL2BAN_CONTROL_TOKEN" <iptables>
actioncheck = sh /usr/local/bin/padm-entrypoint fail2ban-control-action check "$PADM_FAIL2BAN_CONTROL_TOKEN" <iptables>
actionban = sh /usr/local/bin/padm-entrypoint fail2ban-control-action ban "$PADM_FAIL2BAN_CONTROL_TOKEN" <iptables> '<ip>'
actionunban = sh /usr/local/bin/padm-entrypoint fail2ban-control-action unban "$PADM_FAIL2BAN_CONTROL_TOKEN" <iptables> '<ip>'
EOF
    cat >"${directory}/padm.local" <<EOF
[DEFAULT]
backend = polling
bantime = ${banTime}
findtime = ${findTime}
maxretry = ${maxRetry}

[sshd]
enabled = false

[sshd-ddos]
enabled = false

[padm-control]
enabled = true
filter = padm-control
logpath = /var/log/padm/control/auth.log
port = ${port}
action = padm-control-input[port="${port}", protocol=tcp]
EOF
    cat >"${directory}/fail2ban.local" <<'EOF'
[Definition]
allowipv6 = no
logtarget = STDOUT
socket = /run/fail2ban/fail2ban.sock
pidfile = /run/fail2ban/fail2ban.pid
dbfile = /var/lib/padm/net/control-fail2ban.sqlite3
EOF
}

dockerGenerateSshFail2banConfig() {
    local specFile=$1 candidate=$2 directory port maxRetry findTime banTime allowIPv6 metadata
    jq -e 'any(.host_integrations[]; .type == "fail2ban-ssh")' "${specFile}" >/dev/null || return 0
    dockerSshFail2banSpecValidate "${specFile}" || return 1
    metadata=$(jq -er '
      .host_integrations[] | select(.type == "fail2ban-ssh") | .settings |
      [.port, .max_retry, .find_time, .ban_time,
       (if .target | contains(":") then "yes" else "no" end)] | map(tostring) |
      if any(.[]; contains("|") or contains("\n") or contains("\r")) then
        error("SSH 防护元数据包含非法分隔符")
      else join("|") end' "${specFile}") || return 1
    [[ "${metadata}" != *$'\n'* ]] || return 1
    IFS='|' read -r port maxRetry findTime banTime allowIPv6 <<<"${metadata}"
    directory="${candidate}/config/net/ssh-fail2ban"
    mkdir -p -- "${directory}" "${candidate}/data/net/ssh-fail2ban" \
        "${candidate}/data/net/ssh-collector" &&
        chmod 0700 "${candidate}/data/net/ssh-collector" || return 1
    # 只消费 collector 验证后的固定格式，不让原始认证正文进入 jail。
    cat >"${directory}/padm-ssh.conf" <<'EOF'
[Definition]
datepattern = {^LN-BEG}%%Y-%%m-%%d %%H:%%M:%%S[ ]
failregex = ^padm-ssh source=<HOST>$
ignoreregex =
EOF
    cat >"${directory}/padm-ssh-input.conf" <<'EOF'
[INCLUDES]
before = iptables.conf

[Definition]
actionstart_on_demand = false
actionstart = sh /usr/local/bin/padm-entrypoint fail2ban-ssh-action start "$PADM_FAIL2BAN_SSH_TOKEN" <iptables>
actionstop = sh /usr/local/bin/padm-entrypoint fail2ban-ssh-action stop "$PADM_FAIL2BAN_SSH_TOKEN" <iptables>
actionflush = sh /usr/local/bin/padm-entrypoint fail2ban-ssh-action flush "$PADM_FAIL2BAN_SSH_TOKEN" <iptables>
actioncheck = sh /usr/local/bin/padm-entrypoint fail2ban-ssh-action check "$PADM_FAIL2BAN_SSH_TOKEN" <iptables>
actionban = sh /usr/local/bin/padm-entrypoint fail2ban-ssh-action ban "$PADM_FAIL2BAN_SSH_TOKEN" <iptables> '<ip>'
actionunban = sh /usr/local/bin/padm-entrypoint fail2ban-ssh-action unban "$PADM_FAIL2BAN_SSH_TOKEN" <iptables> '<ip>'
EOF
    cat >"${directory}/padm.local" <<EOF
[DEFAULT]
backend = polling
bantime = ${banTime}
findtime = ${findTime}
maxretry = ${maxRetry}

[sshd]
enabled = false

[sshd-ddos]
enabled = false

[padm-sshd]
enabled = true
filter = padm-ssh
logpath = /run/padm/ssh-collector/auth.log
port = ${port}
action = padm-ssh-input[port="${port}", protocol=tcp]
EOF
    # SSH 每次启用都从新来源证明开始，不恢复旧数据库封禁。
    cat >"${directory}/fail2ban.local" <<EOF
[Definition]
allowipv6 = ${allowIPv6}
logtarget = STDOUT
socket = /run/fail2ban/fail2ban.sock
pidfile = /run/fail2ban/fail2ban.pid
dbfile = None
EOF
}

dockerGenerateFail2banConfig() {
    local specFile=$1 candidate=$2 ports maxRetry findTime banTime allowIPv6 metadata
    jq -e 'any(.host_integrations[]; .type == "fail2ban")' "${specFile}" >/dev/null || return 0
    metadata=$(jq -r '
      . as $spec |
      .host_integrations[] | select(.type == "fail2ban") | .settings as $settings |
      [($settings.ports | join(",")), $settings.max_retry, $settings.find_time, $settings.ban_time,
       (if any($spec.core.protocols[]; .id == 21 and
         (.public_port as $port | ($settings.ports | index($port)) != null) and
         (.address_families | index("ipv6")) != null) then "yes" else "no" end)] | map(tostring) |
      if any(.[]; contains("|") or contains("\n") or contains("\r")) then
        error("Web 防护元数据包含非法分隔符")
      else join("|") end' "${specFile}") || return 1
    [[ "${metadata}" != *$'\n'* ]] || return 1
    IFS='|' read -r ports maxRetry findTime banTime allowIPv6 <<<"${metadata}"
    cat >"${candidate}/config/net/fail2ban/padm-nginx.conf" <<'EOF'
[Definition]
failregex = ^<HOST> - .* "(GET|POST|HEAD) /(?:\.env(?:\.[^/?"]+)?|\.git|wp-login\.php|wp-admin|phpmyadmin|cgi-bin|manager/html|actuator|boaform)(?:/[^ ?"]*)?(?:\?[^ "]*)? HTTP/[^"]*" (40[34]|444)\b
ignoreregex =
EOF
    cat >"${candidate}/config/net/fail2ban/padm-docker-user.conf" <<'EOF'
[INCLUDES]
before = iptables.conf

[Definition]
actionstart = sh /usr/local/bin/padm-entrypoint fail2ban-action start "$PADM_FAIL2BAN_TOKEN" <iptables>
actionstop = sh /usr/local/bin/padm-entrypoint fail2ban-action stop "$PADM_FAIL2BAN_TOKEN" <iptables>
actionflush = sh /usr/local/bin/padm-entrypoint fail2ban-action flush "$PADM_FAIL2BAN_TOKEN" <iptables>
actioncheck = sh /usr/local/bin/padm-entrypoint fail2ban-action check "$PADM_FAIL2BAN_TOKEN" <iptables>
actionban = sh /usr/local/bin/padm-entrypoint fail2ban-action ban "$PADM_FAIL2BAN_TOKEN" <iptables> '<ip>'
actionunban = sh /usr/local/bin/padm-entrypoint fail2ban-action unban "$PADM_FAIL2BAN_TOKEN" <iptables> '<ip>'
EOF
    cat >"${candidate}/config/net/fail2ban/padm.local" <<EOF
[DEFAULT]
backend = polling
bantime = ${banTime}
findtime = ${findTime}
maxretry = ${maxRetry}

[sshd]
enabled = false

[sshd-ddos]
enabled = false

[padm-nginx]
enabled = true
filter = padm-nginx
logpath = /var/log/padm/nginx/access.log
port = ${ports}
action = padm-docker-user[port="${ports}", protocol=tcp]
EOF
    cat >"${candidate}/config/net/fail2ban/fail2ban.local" <<EOF
[Definition]
allowipv6 = ${allowIPv6}
logtarget = STDOUT
socket = /run/fail2ban/fail2ban.sock
pidfile = /run/fail2ban/fail2ban.pid
dbfile = /var/lib/padm/net/fail2ban.sqlite3
EOF
    : >"${candidate}/logs/nginx/access.log"
}

dockerXrayManagedConfigMatches() {
    jq -en --slurpfile spec "$1" --slurpfile want "$2" --slurpfile have "$3" \
      "${PADM_DOCKER_XRAY_SOCKS5_JQ}"'
        $want == ($have | map(normalize_xray_socks5($spec[0].routing.socks5)))
      ' >/dev/null
}

dockerGenerateXrayConfig() {
    local specFile=$1 target=$2
    jq -n --slurpfile request "${specFile}" --argjson region_defaults "${PADM_DOCKER_REGION_DEFAULT_DOMAINS}" \
      "${PADM_DOCKER_XRAY_SOCKS5_JQ}"'
      # 区域预设只在生成时展开，关闭不会删除用户手工配置的相同规则。
      ($request[0] | if .routing.region != null then
        .routing.region as $region |
        .routing.direct.domains = ((.routing.direct.domains // []) +
          $region_defaults + $region.allow_domains | unique) |
        if $region.mode == "both" or $region.mode == "domain" then
          .routing.block.domains = ((.routing.block.domains // []) + ["geosite:cn"] | unique)
        else . end |
        if $region.mode == "both" or $region.mode == "ip" then
          .routing.block_ips.ips = ((.routing.block_ips.ips // []) + ["geoip:cn"] | unique)
        else . end
      else . end) as $r |
      if $r.relay.http != null and ($r.relay.http.core != "xray" or
        ([$r.core.type, $r.core.secondary_type] | index("xray") == null)) then
        error("HTTP 中继仅支持已受管的 Xray") else . end |
      ($r.relay.http != null) as $http_relay |
      (($r.routing.socks5 // {}) | has("domains")) as $selective |
      (($r.routing.socks5.domains // []) | map(
        if startswith("keyword:") then ltrimstr("keyword:") else . end)) as $domains |
      ($r.routing.dns != null or $r.routing.hosts != null) as $resolve |
      ($r.routing.ipv6 != null) as $ipv6 |
      ($r.routing.ipv6.mode == "global") as $ipv6_global |
      (($r.routing.ipv6.domains // []) | map(
        if startswith("keyword:") then ltrimstr("keyword:") else . end)) as $ipv6_domains |
      ($r.routing.warp != null) as $warp |
      ($r.routing.warp.mode == "global") as $warp_global |
      (($r.routing.warp.domains // []) | map(
        if startswith("keyword:") then ltrimstr("keyword:") else . end)) as $warp_domains |
      ($resolve or $ipv6 or $warp) as $dns_enabled |
      (($r.routing.dns.domains // []) | map(
        if startswith("keyword:") then ltrimstr("keyword:") else . end)) as $dns_domains |
      (($r.routing.direct.domains // []) | map(
        if startswith("keyword:") then ltrimstr("keyword:") else . end)) as $direct_domains |
      (($r.routing.block.domains // []) | map(
        if startswith("keyword:") then ltrimstr("keyword:") else . end)) as $block_domains |
      ($r.routing.block_ips.ips // []) as $block_ips |
      ($r.routing.block_bt == true) as $block_bt |
      ($r.routing.direct != null or $r.routing.block != null or $r.routing.block_ips != null or $block_bt or $ipv6 or $warp) as $actions |
      ({protocol: "freedom", tag: "direct"} +
        if $resolve then {settings: {domainStrategy: "ForceIP"}} else {} end) as $direct |
      {protocol: "freedom", tag: "padm-ipv6", settings: {domainStrategy: "ForceIPv6"}} as $ipv6_outbound |
      # WireGuard 的域名 UDP 须在 dispatch 前解析成目的 IP，仍使用核心 hosts/DNS。
      {protocol: "wireguard", tag: "padm-warp",
        targetStrategy: (if $r.routing.warp.family == "ipv4" then "ForceIPv4" else "ForceIPv6" end),
        settings: {
        secretKey: $r.routing.warp.private_key,
        address: [(if $r.routing.warp.family == "ipv4" then "172.16.0.2/32"
          else $r.routing.warp.ipv6_address + "/128" end)],
        peers: [{publicKey: $r.routing.warp.peer_public_key,
          allowedIPs: ["0.0.0.0/0", "::/0"], endpoint: "162.159.192.1:2408"}],
        reserved: $r.routing.warp.reserved, mtu: 1280, noKernelTun: true
      }} as $warp_outbound |
      {
        log: {loglevel: "warning"},
        inbounds: ([
          $r.core.protocols[] | select((.core // $r.core.type) == "xray") |
          if .id == 1 or .id == 2 or .id == 26 then {
            listen: "0.0.0.0",
            port: .public_port,
            protocol: "vless",
            tag: (.listener_id // "vless-reality"),
            settings: {
              clients: [{id: .uuid, email: .name} +
                if .id == 1 then {flow: "xtls-rprx-vision"} else {} end],
              decryption: (.vless_encryption.decryption // "none")
            },
            streamSettings: ({
              network: (if .id == 1 then "tcp" elif .id == 2 then "xhttp" else "grpc" end),
              security: "reality",
              realitySettings: ({
                show: false,
                target: "\(.reality.target_host):\(.reality.target_port)",
                xver: 0,
                serverNames: [.reality.server_name],
                privateKey: .reality.private_key,
                shortIds: ["", .reality.short_id]
              } + (if .reality.mldsa65_seed != null then
                {mldsa65Seed:.reality.mldsa65_seed,mldsa65Verify:.reality.mldsa65_verify} else {} end))
            } + (if .id == 2 then {
              xhttpSettings: ((.xhttp | del(.xmux,.download_port,.download)) +
                {xmux: {maxConcurrency: "16-32", hMaxRequestTimes: "600-900", hMaxReusableSecs: "1800-3000"}})
            } elif .id == 26 then {grpcSettings: {serviceName: .grpc.service_name}} else {} end)),
            sniffing: {enabled: true, destOverride: ["http", "tls", "quic"], routeOnly: true}
          } elif .id == 32 then {
            listen:"0.0.0.0", port:.xhttp_front.backend_port, protocol:"vless", tag:.listener_id,
            settings:{clients:[{id:.uuid,email:.name}],decryption:"none"},
            streamSettings:{network:"xhttp",security:"none",
              xhttpSettings:(.xhttp | del(.xmux,.download_port,.download,.headers))},
            sniffing:{enabled:true,destOverride:["http","tls","quic"],routeOnly:true}
          } elif .id == 27 or .id == 28 or .id == 29 then {
            listen: "::",
            port: .public_port,
            protocol: (if .id == 27 then "vless" else "trojan" end),
            tag: .listener_id,
            settings: ((if .id == 27 then {
              clients: [{id: .uuid, email: .name, flow: "xtls-rprx-vision"}], decryption: "none"
            } else {clients: [{password: .uuid, email: .uuid}]} end) +
              if .id == 27 or .id == 29 then {fallbacks: [
                {dest: ("nginx:" + (.fallback_tls.http_port | tostring)), xver: 1},
                {alpn: "h2", dest: ("nginx:" + (.fallback_tls.http2_port | tostring)), xver: 1}
              ]} else {} end),
            streamSettings: {
              network: "tcp",
              security: "tls",
              tlsSettings: {
                serverName: (.fallback_tls // .trojan).domain,
                alpn: (if .id == 28 then ["http/1.1"] else .fallback_tls.alpn // ["h2", "http/1.1"] end),
                rejectUnknownSni: true,
                minVersion: "1.2",
                certificates: [{
                  certificateFile: "/etc/padm/secrets/tls/\((.fallback_tls // .trojan).domain).crt",
                  keyFile: "/etc/padm/secrets/tls/\((.fallback_tls // .trojan).domain).key"
                }]
              }
            }
          } elif .id == 24 or .id == 25 then {
            listen: "0.0.0.0",
            port: .grpc_tls.backend_port,
            protocol: (if .id == 24 then "vless" else "trojan" end),
            tag: .listener_id,
            settings: (if .id == 24 then {
              clients: [{id: .uuid, email: .name}], decryption: "none"
            } else {clients: [{password: .uuid, email: .uuid}]} end),
            streamSettings: {
              network: "grpc", security: "none",
              grpcSettings: {serviceName: .grpc_tls.service_name}
            }
          } elif .id == 21 or .id == 22 or .id == 23 then {
            listen: "0.0.0.0",
            port: ((.websocket // .httpupgrade).backend_port // 31297),
            protocol: (if .id == 21 then "vless" else "vmess" end),
            tag: (.listener_id // "vless-ws"),
            settings: ({
              clients: [{id: .uuid, email: .name} +
                if .id == 22 or .id == 23 then {alterId: 0} else {} end]
            } + (if .id == 21 then {decryption: "none"} else {} end)),
            streamSettings: ({
              network: (if .id == 23 then "httpupgrade" else "ws" end),
              security: "none"
            } + (if .id == 23 then {
              httpupgradeSettings: {path: ("/" + .httpupgrade.path), host: .httpupgrade.domain}
            } else {wsSettings: {path: "/\(.websocket.path)ws"}} end))
          } else empty end
        ] + [
          $r.host_integrations[] |
          select(.type == "tproxy" or .type == "redirect") |
          {
            listen: (if (.settings.family // "ipv4") == "ipv4" then "0.0.0.0" else "::" end),
            port: .settings.port,
            protocol: "dokodemo-door",
            tag: (.type + "-in"),
            settings: {network: (if .type == "tproxy" then "tcp,udp" else "tcp" end), followRedirect: true},
            streamSettings: {sockopt: {tproxy: .type}},
            sniffing: {enabled: true, destOverride: ["http", "tls", "quic"], routeOnly: true}
          }
        ] + [if $http_relay then {
          listen: "::", port: $r.relay.http.port, protocol: "http", tag: "padm-relay-http",
          settings: {userLevel: 1,
            accounts: [{user: $r.relay.http.username, pass: $r.relay.http.password}]}
        } else empty end]),
        outbounds: [
          (if $ipv6_global then $ipv6_outbound else empty end),
          (if $warp_global then $warp_outbound else empty end),
          (if $selective then $direct else empty end),
          (if $r.routing.socks5 != null then xray_socks5($r.routing.socks5) else empty end),
          (if $selective then empty else $direct end),
          (if $ipv6 and ($ipv6_global | not) then $ipv6_outbound else empty end),
          (if $warp and ($warp_global | not) then $warp_outbound else empty end),
          {protocol: "blackhole", tag: "blocked"},
          (if $http_relay then {protocol: "freedom", tag: "padm-relay-http-direct",
            settings: {domainStrategy: "AsIs"}} else empty end)
        ]
      } + (if $http_relay then {
        # 中继使用独立等级，避免同名认证用户计入业务流量。
        policy: {levels: {"1": {statsUserUplink: false, statsUserDownlink: false}}}
      } else {} end) + (if $dns_enabled then {
        dns: {tag: "padm-dns", disableFallbackIfMatch: true,
          hosts: (($r.routing.hosts // {}) | with_entries(.key = "full:" + .key)),
          servers: ([(if $r.routing.dns != null then {
            address: $r.routing.dns.server, port: $r.routing.dns.port,
            domains: $dns_domains, skipFallback: true, finalQuery: true
          } else empty end), "localhost"])}
      } else {} end) +
      (if $r.routing.socks5 != null or $dns_enabled or $actions or $http_relay then {
        routing: ({rules: ((if $http_relay then [
          # 来源拒绝先于所有全局规则，HTTP 中继只走独立直连。
          {type: "field", inboundTag: ["padm-relay-http"], source: $r.relay.http.source_ips,
            outboundTag: "padm-relay-http-direct"},
          {type: "field", inboundTag: ["padm-relay-http"], outboundTag: "blocked"}
        ] else [] end) + (if $dns_enabled then [
          {type: "field", inboundTag: ["padm-dns"], outboundTag: "direct"}
        ] else [] end) +
        (if ($direct_domains | length) > 0 then [
          {type: "field", domain: $direct_domains, outboundTag: "direct"}
        ] else [] end) +
        (if ($block_domains | length) > 0 then [
          {type: "field", domain: $block_domains, outboundTag: "blocked"}
        ] else [] end) +
        (if ($block_ips | length) > 0 then [
          {type: "field", ip: $block_ips, outboundTag: "blocked"}
        ] else [] end) +
        (if $block_bt then [
          {type: "field", protocol: ["bittorrent"], outboundTag: "blocked"}
        ] else [] end) +
        (if ($ipv6_domains | length) > 0 then [
          {type: "field", domain: $ipv6_domains, outboundTag: "padm-ipv6"}
        ] else [] end) +
        (if ($warp_domains | length) > 0 then [
          {type: "field", domain: $warp_domains, outboundTag: "padm-warp"}
        ] else [] end) + (if $selective then [
          {type: "field", domain: $domains, network: "udp", outboundTag: "blocked"},
          {type: "field", domain: $domains, network: "tcp", outboundTag: "padm-socks5"}
        ] elif $r.routing.socks5 != null then [
          {type: "field", network: "udp", outboundTag: "blocked"}
        ] else [] end))} +
          # 仅匹配客户端字面目的 IP，不能为 IP 阻断本地解析 SOCKS 域名。
          if ($block_ips | length) > 0 then {domainStrategy: "AsIs"} else {} end)
      } else {} end) |
      if $selective or $actions then
        .inbounds |= map(if .tag == "padm-relay-http" then . else
          .sniffing = {enabled: true, destOverride: ["http", "tls", "quic"], routeOnly: true} end)
      else . end |
      if $r.accounts != null then
        # 独立账号按入口关联；统计身份不随认证凭据轮换。
        .inbounds |= map(. as $inbound |
          [$r.core.protocols[] | select(.listener_id == $inbound.tag)] as $entries |
          if ($entries | length) == 1 and .settings.clients != null then
            .settings.clients += [
              $r.accounts[] | select(.listeners | index($inbound.tag) != null) | . as $account |
              $inbound.settings.clients[0] +
                {padm_account:$account.id, padm_enabled:$account.enabled, padm_name:$account.name, email:$account.name} |
              if has("password") then .password = $account.password else .id = $account.uuid end
            ]
          else . end)
      else . end
    ' >"${target}"
}

dockerSingBoxCompatVersion() {
    local reference version
    reference=$(jq -r '
      if ([.core.type, .core.secondary_type] | index("sing-box")) != null and
        (.routing.warp != null or any(.host_integrations[]?; .type == "tun"))
      then .images["sing-box"] // empty else empty end
    ' "$1") || return 1
    [[ "${reference}" =~ @sha256:[a-f0-9]{64}$ ]] || return 0
    version=$(docker image inspect --format '{{index .Config.Labels "io.padm.upstream.version"}}' "${reference}" 2>/dev/null) ||
        return 0
    printf '%s\n' "${version}"
}

dockerSingBoxCompatFlags() {
    local version=${1#v} tun=false warp=false major minor patch stage serial
    if [[ "${version}" =~ ^(.+)-padm\.[0-9]+$ ]]; then
        version=${BASH_REMATCH[1]}
    fi
    [[ "${version}" =~ ^(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})\.(0|[1-9][0-9]{0,5})(-(alpha|beta|rc)\.(0|[1-9][0-9]{0,5}))?$ ]] ||
        return 1
    major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}
    stage=${BASH_REMATCH[5]} serial=${BASH_REMATCH[6]:-0}
    if ((major > 1 || (major == 1 && (minor > 15 || (minor == 15 && patch > 0))))) ||
        [[ "${major}.${minor}.${patch}" == 1.15.0 && ( -z "${stage}" || "${stage}" == rc ) ]]; then
        tun=true warp=true
    elif [[ "${major}.${minor}.${patch}" == 1.15.0 ]]; then
        if [[ "${stage}" == beta ]]; then
            tun=true
            if ((serial >= 5)); then warp=true; fi
        elif ((serial >= 3)); then
            tun=true
        fi
    fi
    printf '{"tun":%s,"warp":%s}\n' "${tun}" "${warp}"
}

dockerGenerateSingBoxConfig() {
    local specFile=$1 target=$2 version=${3-} compat
    if [[ "$#" -lt 3 ]]; then
        version=$(dockerSingBoxCompatVersion "${specFile}") || return 1
    fi
    compat=$(dockerSingBoxCompatFlags "${version}") || compat='{"tun":false,"warp":false}'
    jq -n --slurpfile request "${specFile}" --argjson region_defaults "${PADM_DOCKER_REGION_DEFAULT_DOMAINS}" \
      --argjson compat "${compat}" "${PADM_DOCKER_SING_BOX_COMPAT_JQ}"'
      def domain_matches($rules):
        {
          domain: [$rules[] | select(startswith("full:")) | ltrimstr("full:")],
          domain_suffix: [$rules[] | select(startswith("domain:")) | ltrimstr("domain:")],
          domain_keyword: [$rules[] | select(startswith("keyword:")) | ltrimstr("keyword:")],
          rule_set: [$rules[] | select(startswith("geosite:")) | "padm-geosite-" + ltrimstr("geosite:")]
        } | to_entries | map(select(.value | length > 0) | {(.key): .value});
      def exclude_direct($match; $direct):
        if ($direct | length) > 0 then
          {type: "logical", mode: "and", rules: [$match,
            {type: "logical", mode: "or", rules: $direct, invert: true}]}
        else $match end;
      # 出站选中流量仍用原 hosts/DNS 来源；WARP 只解析隧道地址族，失败不换源。
      def resolved_routes($matches; $direct; $hosts; $dns; $outbound; $strategy; $fallback_local):
        if ($matches | length) == 0 then [] else
          (if $strategy == null then {} else {strategy: $strategy} end) as $resolve_options |
          (if ($matches | length) == 1 then $matches[0]
           else {type: "logical", mode: "or", rules: $matches} end) as $match |
          (if ($hosts | length) > 0 then
            exclude_direct({type: "logical", mode: "and", rules: [$match, {domain: $hosts}]}; $direct) as $host_match |
            [$host_match + {action: "resolve", server: "padm-hosts"} + $resolve_options,
             $host_match + {action: "route", outbound: $outbound}]
           else [] end) +
          # WARP 的指定 DNS 解析后立即选路，避免再次 resolve 覆盖来源和目的地址。
          [$dns[] | exclude_direct({type: "logical", mode: "and", rules: [$match, .]}; $direct) as $dns_match |
            ($dns_match + {action: "resolve", server: "padm-dns"} + $resolve_options),
            (if $fallback_local then $dns_match + {action: "route", outbound: $outbound}
             else empty end)] +
          (if $fallback_local then
            [exclude_direct($match; $direct) + {action: "resolve", server: "padm-local"} +
              $resolve_options,
             exclude_direct($match; $direct) + {action: "route", outbound: $outbound}]
           else
            [exclude_direct($match; $direct) + {action: "route", outbound: $outbound}]
           end)
        end;
      # 按所选出站地址族解析后立即阻断并选路，避免后续解析覆盖已经检查的目的。
      def checked_routes($matches; $direct; $outbound; $strategy; $ips):
        if ($matches | length) == 0 then [] else
          (if ($matches | length) == 1 then $matches[0]
           else {type: "logical", mode: "or", rules: $matches} end) as $match |
          exclude_direct($match; $direct) as $selected |
          [$selected + {action: "resolve"} +
            if $strategy == null then {} else {strategy: $strategy} end] +
          [$ips[] | exclude_direct(.; $direct) + {action: "reject"}] +
          [$selected + {action: "route", outbound: $outbound}]
        end;
      # 区域预设只在生成时展开，关闭不会删除用户手工配置的相同规则。
      ($request[0] | if .routing.region != null then
        .routing.region as $region |
        .routing.direct.domains = ((.routing.direct.domains // []) +
          $region_defaults + $region.allow_domains | unique) |
        if $region.mode == "both" or $region.mode == "domain" then
          .routing.block.domains = ((.routing.block.domains // []) + ["geosite:cn"] | unique)
        else . end |
        if $region.mode == "both" or $region.mode == "ip" then
          .routing.block_ips.ips = ((.routing.block_ips.ips // []) + ["geoip:cn"] | unique)
        else . end
      else . end) as $r |
      if $r.relay.http != null and ($r.relay.http.core != "xray" or
        ([$r.core.type, $r.core.secondary_type] | index("xray") == null)) then
        error("HTTP 中继仅支持已受管的 Xray") else . end |
      (($r.routing.socks5 // {}) | has("domains")) as $selective |
      ($r.routing.socks5.domains // []) as $domains |
      (domain_matches($domains)) as $matches |
      ($r.routing.ipv6 != null) as $ipv6 |
      ($r.routing.ipv6.mode == "global") as $ipv6_global |
      (domain_matches($r.routing.ipv6.domains // [])) as $ipv6_matches |
      ($r.routing.warp != null) as $warp |
      ($r.routing.warp.mode == "global") as $warp_global |
      (domain_matches($r.routing.warp.domains // [])) as $warp_matches |
      (if $r.routing.warp.family == "ipv4" then "ipv4_only" else "ipv6_only" end) as $warp_strategy |
      (domain_matches($r.routing.dns.domains // [])) as $dns_matches |
      (domain_matches($r.routing.direct.domains // [])) as $direct_matches |
      (domain_matches($r.routing.block.domains // [])) as $block_matches |
      ($r.routing.block_ips.ips // []) as $block_ips |
      ($block_ips | index("geoip:cn") != null) as $geoip_cn |
      ($r.routing.block_ips.resolve_domains == true) as $resolve_ips |
      ([({ip_cidr: [$block_ips[] | select(. != "geoip:cn")]} | select(.ip_cidr | length > 0)),
        (if $geoip_cn then {rule_set: ["padm-geoip-cn"]} else empty end)]) as $ip_matches |
      ($r.routing.block_bt == true) as $block_bt |
      ($r.routing.direct != null or $r.routing.block != null or $r.routing.block_ips != null or $block_bt or $ipv6 or $warp) as $actions |
      (($r.routing.hosts // {}) | keys) as $host_domains |
      ($r.routing.dns != null or $r.routing.hosts != null) as $resolve |
      ($resolve or $ipv6 or $warp or $resolve_ips) as $dns_enabled |
      (any($r.host_integrations[]; .type == "tun")) as $tun |
      (($domains + ($r.routing.dns.domains // []) +
        ($r.routing.direct.domains // []) + ($r.routing.block.domains // []) +
        ($r.routing.ipv6.domains // []) + ($r.routing.warp.domains // [])) |
        map(select(startswith("geosite:")) | ltrimstr("geosite:")) | unique) as $sets |
      {
        log: {disabled: false, level: "warn", timestamp: true},
        inbounds: ([
          $r.core.protocols[] | select((.core // $r.core.type) == "sing-box") |
          if .id == 23 then {
            type: "vmess",
            tag: .listener_id,
            listen: "::",
            listen_port: .httpupgrade.backend_port,
            users: [{uuid: .uuid, name: .name, alterId: 0}],
            transport: {type: "httpupgrade", host: .httpupgrade.domain, path: ("/" + .httpupgrade.path)}
          }
          elif .id == 28 then {
            type: "trojan",
            tag: .listener_id,
            listen: "::",
            listen_port: .public_port,
            users: [{name: .uuid, password: .uuid}],
            tls: {
              enabled: true,
              server_name: .trojan.domain,
              alpn: ["http/1.1"],
              certificate_path: "/etc/padm/secrets/tls/\(.trojan.domain).crt",
              key_path: "/etc/padm/secrets/tls/\(.trojan.domain).key"
            }
          }
          elif .id == 3 then {
            type: "hysteria2",
            tag: .listener_id,
            listen: "::",
            listen_port: .public_port,
            # 密码和统计名称都固定为 UUID，使多入口共享现有流量账号。
            users: [{name: .uuid, password: .uuid}],
            tls: {
              enabled: true,
              server_name: .hy2.domain,
              alpn: ["h3"],
              certificate_path: "/etc/padm/secrets/tls/\(.hy2.domain).crt",
              key_path: "/etc/padm/secrets/tls/\(.hy2.domain).key"
            }
          } + (if .hy2.bandwidth_mode == "bbr" then {ignore_client_bandwidth: true}
            else {up_mbps: .hy2.up_mbps, down_mbps: .hy2.down_mbps} end) +
            (if .hy2.obfs != null then {obfs: .hy2.obfs} else {} end) +
            (if .hy2.masquerade == "local" then {masquerade: "file:///srv/padm/"}
             elif .hy2.masquerade != "" then {masquerade: .hy2.masquerade} else {} end)
          elif .id == 4 then {
            type: "anytls",
            tag: .listener_id,
            listen: "::",
            listen_port: .public_port,
            users: [{name: .uuid, password: .uuid}],
            tls: {
              enabled: true,
              server_name: .anytls.domain,
              certificate_path: "/etc/padm/secrets/tls/\(.anytls.domain).crt",
              key_path: "/etc/padm/secrets/tls/\(.anytls.domain).key"
            }
          }
          elif .id == 5 then {
            type: "naive",
            tag: .listener_id,
            listen: "::",
            listen_port: .public_port,
            network: "tcp",
            users: [{username: .uuid, password: .uuid}],
            tls: {
              enabled: true,
              server_name: .naive.domain,
              certificate_path: "/etc/padm/secrets/tls/\(.naive.domain).crt",
              key_path: "/etc/padm/secrets/tls/\(.naive.domain).key"
            }
          }
          elif .id == 30 then {
            type: "shadowsocks",
            tag: .listener_id,
            listen: "::",
            listen_port: .public_port,
            method: .shadowsocks.method,
            password: .shadowsocks.server_password,
            users: [{name: .uuid, password: .shadowsocks.user_password}]
          }
          elif .id == 31 then {
            type: "tuic",
            tag: .listener_id,
            listen: "::",
            listen_port: .public_port,
            users: [{name: .uuid, uuid: .uuid, password: .uuid}],
            congestion_control: .tuic.congestion_control,
            auth_timeout: .tuic.auth_timeout,
            heartbeat: .tuic.heartbeat,
            zero_rtt_handshake: .tuic.zero_rtt_handshake,
            tls: {
              enabled: true,
              server_name: .tuic.domain,
              alpn: ["h3"],
              certificate_path: "/etc/padm/secrets/tls/\(.tuic.domain).crt",
              key_path: "/etc/padm/secrets/tls/\(.tuic.domain).key"
            }
          }
          else {
            type: "vless",
            tag: (.listener_id // "vless-reality"),
            listen: "::",
            listen_port: .public_port,
            users: [{uuid: .uuid, name: .name} +
              if .id == 1 then {flow: "xtls-rprx-vision"} else {} end],
            tls: {
              enabled: true,
              server_name: .reality.server_name,
              reality: {
                enabled: true,
                handshake: {server: .reality.target_host, server_port: .reality.target_port},
                private_key: .reality.private_key,
                short_id: ["", .reality.short_id]
              }
            }
          } + (if .id == 26 then {transport: {type: "grpc", service_name: .grpc.service_name}} else {} end) end
        ] + [
          $r.host_integrations[] |
          if .type == "tun" then sing_box_tun(.settings; $compat.tun)
          elif .type == "tproxy" or .type == "redirect" then {
            type: .type,
            tag: (.type + "-in"),
            listen: (if (.settings.family // "ipv4") == "ipv4" then "0.0.0.0" else "::" end),
            listen_port: .settings.port
          } else empty end
        ]),
        outbounds: [
          (if $r.routing.socks5 != null then {
            type: "socks", tag: "padm-socks5",
            server: $r.routing.socks5.server, server_port: $r.routing.socks5.port,
            version: "5", username: $r.routing.socks5.username, password: $r.routing.socks5.password
          } else empty end),
          (if $ipv6 then {type: "direct", tag: "padm-ipv6",
            domain_resolver: {server: "padm-local", strategy: "ipv6_only"}} else empty end),
          {type: "direct", tag: "direct"}
        ],
        route: ({final: (if $ipv6_global then "padm-ipv6"
          elif $warp_global then "padm-warp"
          elif $r.routing.socks5 != null and ($selective | not) then "padm-socks5" else "direct" end),
          auto_detect_interface: true} +
          (if $tun or $r.routing.socks5 != null or $resolve or $actions then
            # 先排除直连例外再阻断或代理；例外在 hosts/DNS 解析后选路，避免跳过解析。
            {rules: ((if $tun then
                # 受管 TUN 与 routing 互斥，Echo 明确交给支持 ICMP 的 direct，避免未接管时合成回复。
                [{inbound: ["tun-in"], network: "icmp", action: "route", outbound: "direct"}]
              else [] end) +
              (if $selective or $actions then [{action: "sniff", timeout: "1s"}]
                else [] end) +
              [$block_matches[] | exclude_direct(.; $direct_matches) + {action: "reject"}] +
              [$ip_matches[] | exclude_direct(.; $direct_matches) + {action: "reject"}] +
              (if $block_bt then [
                exclude_direct({protocol: ["bittorrent"]}; $direct_matches) + {action: "reject"}
              ] else [] end) +
              (if $resolve_ips then
                checked_routes($ipv6_matches; $direct_matches; "padm-ipv6"; "ipv6_only"; $ip_matches) +
                checked_routes($warp_matches; $direct_matches; "padm-warp"; $warp_strategy; $ip_matches) +
                (if $selective then
                  [$matches[] | exclude_direct(. + {network: "udp"}; $direct_matches) + {action: "reject"}] +
                  checked_routes([$matches[] | . + {network: "tcp"}]; $direct_matches;
                    "padm-socks5"; null; $ip_matches)
                 elif $r.routing.socks5 != null then
                  [exclude_direct({network: "udp"}; $direct_matches) + {action: "reject"}] +
                  checked_routes([{network: "tcp"}]; $direct_matches; "padm-socks5"; null; $ip_matches)
                 else [] end) +
                (if $ipv6_global then
                  checked_routes([{network: ["tcp", "udp"]}]; $direct_matches; "padm-ipv6"; "ipv6_only"; $ip_matches)
                 elif $warp_global then
                  checked_routes([{network: ["tcp", "udp"]}]; $direct_matches; "padm-warp"; $warp_strategy; $ip_matches)
                 else [] end) +
                [{action: "resolve"}] +
                [$ip_matches[] | exclude_direct(.; $direct_matches) + {action: "reject"}]
               else
              resolved_routes($ipv6_matches; $direct_matches; $host_domains; $dns_matches; "padm-ipv6"; "ipv6_only"; false) +
              resolved_routes($warp_matches; $direct_matches; $host_domains; $dns_matches; "padm-warp"; $warp_strategy; true) +
              (if $selective then
              [$matches[] | exclude_direct(. + {network: "udp"}; $direct_matches) + {action: "reject"}] +
              [$matches[] | exclude_direct(. + {network: "tcp"}; $direct_matches) +
                {action: "route", outbound: "padm-socks5"}]
             elif $r.routing.socks5 != null then
               [exclude_direct({network: "udp"}; $direct_matches) + {action: "reject"}] +
               if $resolve or ($direct_matches | length) > 0 then
                 [exclude_direct({network: "tcp"}; $direct_matches) +
                   {action: "route", outbound: "padm-socks5"}] else [] end
             else [] end) +
              (if $ipv6_global then
                resolved_routes([{network: ["tcp", "udp"]}]; $direct_matches; $host_domains; $dns_matches; "padm-ipv6"; "ipv6_only"; false)
               else [] end) +
              (if $warp_global then
                resolved_routes([{network: ["tcp", "udp"]}]; $direct_matches; $host_domains; $dns_matches; "padm-warp"; $warp_strategy; true)
               else [] end) +
              (if ($host_domains | length) > 0 then [
                {domain: $host_domains, action: "resolve", server: "padm-hosts"},
                {domain: $host_domains, action: "route", outbound: "direct"}
              ] else [] end) +
              [$dns_matches[] | . + {action: "resolve", server: "padm-dns"}]
              end) +
              [$direct_matches[] | . + {action: "route", outbound: "direct"}])}
           else {} end) +
          (if $dns_enabled then {default_domain_resolver: "padm-local"} else {} end) +
          if ($sets | length) > 0 or $geoip_cn then
              {rule_set: ([$sets[] |
                {tag: ("padm-geosite-" + .), type: "remote", format: "binary",
                  url: ("https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-" + . + ".srs"),
                  http_client: {engine: "go"}}] +
                if $geoip_cn then [{
                  tag: "padm-geoip-cn", type: "remote", format: "binary",
                  url: "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs",
                  http_client: {engine: "go"}
                }] else [] end)}
          else {} end)
      } + (if $warp then {
        endpoints: [sing_box_warp($r.routing.warp; $compat.warp)]
      } else {} end) + (if $dns_enabled then {
        dns: ({servers: [{type: "local", tag: "padm-local"},
          (if $r.routing.hosts != null then
            {type: "hosts", tag: "padm-hosts", predefined: $r.routing.hosts} else empty end),
          (if $r.routing.dns != null then {type: "udp", tag: "padm-dns",
            server: $r.routing.dns.server, server_port: $r.routing.dns.port} else empty end)],
          final: "padm-local"} +
          (if $resolve_ips then {rules:
            ((if ($host_domains | length) > 0 then
              [{domain: $host_domains, server: "padm-hosts"}] else [] end) +
            [$dns_matches[] | . + {server: "padm-dns"}])}
           else {} end))
      } else {} end) |
      if $r.accounts != null then
        .inbounds |= map(. as $inbound |
          if .users != null then
            .users += [
              $r.accounts[] | select(.listeners | index($inbound.tag) != null) | . as $account |
              $inbound.users[0] +
                {padm_account:$account.id, padm_enabled:$account.enabled, padm_name:$account.name} |
              (if has("username") then .username = $account.id else .name = $account.name end) |
              (if has("uuid") then .uuid = $account.uuid else . end) |
              if has("password") then
                .password = (if $inbound.type == "shadowsocks" then $account.shadowsocks_password else $account.password end)
              else . end
            ]
          else . end)
      else . end
    ' >"${target}"
}

dockerStageTlsFiles() {
    local specFile=$1 candidate=$2 sourceDir=${3:-} root domain extension unsafe
    root=$(dockerInstallRoot) || return 1
    [[ -z "${sourceDir}" || ( -d "${sourceDir}" && ! -L "${sourceDir}" ) ]] || return 1
    [[ -n "${sourceDir}" ]] || sourceDir="${root}/secrets/tls"
    if [[ -e "${sourceDir}" || -L "${sourceDir}" ]]; then
        dockerManagedPathIsSafe "${root}" "${sourceDir}" &&
            [[ -d "${sourceDir}" && ! -L "${sourceDir}" ]] &&
            unsafe=$(find "${sourceDir}" -type l -print -quit) &&
            [[ -z "${unsafe}" ]] || return 1
        cp -a -- "${sourceDir}/." "${candidate}/secrets/tls/" || return 1
    fi
    jq -e '.tls != null' "${specFile}" >/dev/null || return 0
    domain=$(jq -r '.tls.domain' "${specFile}") || return 1
    for extension in crt key; do
        [[ -f "${candidate}/secrets/tls/${domain}.${extension}" &&
            ! -L "${candidate}/secrets/tls/${domain}.${extension}" ]] || {
            dockerError "候选 TLS 文件缺失: ${domain}.${extension}"
            return 1
        }
    done
}

dockerSiteTreeValidate() {
    local directory=$1 unsafe
    [[ -d "${directory}" && ! -L "${directory}" ]] &&
        unsafe=$(find "${directory}" \( \( ! -type f ! -type d \) -o \
            \( -type f -links +1 \) \) -print -quit) &&
        [[ -z "${unsafe}" ]]
}

dockerSiteSourceValidate() {
    local source=$1 root path mode relative file recoveryStage
    while [[ "${source}" == */ ]]; do source=${source%/}; done
    [[ -n "${source}" ]] || return 1
    [[ "${source}" == /* ]] || source="${PWD}/${source}"
    dockerPathIsSafeAbsolute "${source}" && [[ -d "${source}" ]] || return 1
    path=${source}
    while [[ "${path}" != / ]]; do
        [[ -d "${path}" && ! -L "${path}" ]] &&
            [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 || -O "${path}" ]] || return 1
        mode=$(stat -c %a -- "${path}") || return 1
        # root 所有的 sticky 临时目录不能被其它用户重命名；下级仍须禁止外部写入。
        (( (8#${mode} & 022) == 0 || (8#${mode} & 01000) != 0 )) || return 1
        path=$(dirname -- "${path}")
    done
    source=$(cd -- "${source}" && pwd -P) || return 1
    mode=$(stat -c %a -- "${source}") || return 1
    (( (8#${mode} & 022) == 0 )) || return 1
    root=$(dockerInstallRoot) || return 1
    if [[ -n "${DOCKER_RECOVERY_INPUT:-}" && "${source}" == "${DOCKER_RECOVERY_INPUT}/data/static" ]]; then
        # 只有本次已验证的私密恢复暂存可以从受管根导入，公开资源仍走相同内容检查。
        recoveryStage=${DOCKER_RECOVERY_INPUT%/input}
        [[ "${DOCKER_RECOVERY_INPUT}" == "${recoveryStage}/input" &&
            "${recoveryStage%/*}" == "${root}" &&
            "${recoveryStage##*/}" == .recovery.?* ]] || return 1
        dockerTrafficSafePath "${root}" "${source}" &&
            [[ -f "${DOCKER_RECOVERY_INPUT}/manifest.json" ]] || return 1
    else
        [[ "${source}" != "${root}" && "${source}" != "${root%/}/"* &&
            "${root}" != "${source%/}/"* ]] || return 1
    fi
    dockerSiteTreeValidate "${source}" &&
        [[ -f "${source}/index.html" && -s "${source}/index.html" ]] || return 1
    while IFS= read -r -d '' file; do
        [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 || -O "${file}" ]] || return 1
        mode=$(stat -c %a -- "${file}") || return 1
        (( (8#${mode} & 022) == 0 )) || return 1
        relative=${file#"${source}/"}
        [[ "${relative}" =~ ^[A-Za-z0-9_-][A-Za-z0-9._~@+=,-]*(/[A-Za-z0-9_-][A-Za-z0-9._~@+=,-]*)*$ ]] || return 1
        case "/${relative,,}/" in
        */secrets/*|*/acme/*|*/control/*|*/spec.json/*|*/state.json/*|*/deployment.json/*|*/accounts.json/*) return 1 ;;
        esac
        if [[ -f "${file}" ]]; then
            case "${file##*.}" in
            html|htm|css|js|mjs|json|txt|xml|svg|png|jpg|jpeg|gif|webp|avif|ico|woff|woff2|ttf|otf|eot|wasm|pdf|mp3|mp4|webm|map) ;;
            *) return 1 ;;
            esac
            # 静态资源也不能包含可识别的 PEM 私钥，不能把公开扩展名当保密证明。
            if grep -aqE -- '-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY-----' "${file}"; then
                return 1
            elif [[ "$?" -ne 1 ]]; then
                return 1
            fi
        fi
    done < <(find "${source}" -mindepth 1 -print0)
    printf '%s\n' "${source}"
}

dockerSiteStateValidate() {
    local specFile=$1 directory=$2
    dockerSiteTreeValidate "${directory}/data/static" || return 1
    if jq -e '.site.mode == "static"' "${specFile}" >/dev/null; then
        [[ -f "${directory}/data/static/index.html" && -s "${directory}/data/static/index.html" ]] || return 1
    fi
}

dockerSiteTemplateInputsValidate() {
    local specFile=$1 siteTemplate=$2 bundlePath=$3
    case "${siteTemplate}" in notes|photos|docs) ;; *) return 1 ;; esac
    jq -e '
      .schema_version == 3 and
      any(.core.protocols[]; (.core == "xray" and
        (.id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 29)) or
        (.core == "sing-box" and (.id == 3 or .id == 23)))
    ' "${specFile}" >/dev/null 2>&1 || {
        dockerError '内置模板需要已有 v3 Nginx TLS、Xray fallback 或 Hysteria2 入口'
        return 1
    }
    [[ -n "${bundlePath}" ]] &&
        dockerBundleSiteTemplatePaths "${bundlePath}" >/dev/null || {
        dockerError '受管 bundle 缺少静态站点模板能力或完整安全资源，未提交配置'
        return 1
    }
}

dockerStageSiteFiles() {
    local specFile=$1 candidate=$2 source=${3:-} siteTemplate=${4:-} siteTitle=${5:-} root bundlePath
    [[ -z "${siteTitle}" || -n "${siteTemplate}" ]] || return 1
    root=$(dockerInstallRoot) || return 1
    if [[ -n "${siteTemplate}" ]]; then
        bundlePath=${DOCKER_STAGED_BUNDLE_PATH:-}
        [[ -z "${source}" ]] &&
            jq -e '.site.mode == "static"' "${specFile}" >/dev/null &&
            dockerSiteTemplateInputsValidate "${specFile}" "${siteTemplate}" "${bundlePath}" || return 1
        cp -a -- "${bundlePath}/assets/static-sites/sites/${siteTemplate}/." \
            "${candidate}/data/static/" || return 1
        (
            # 未传站名采用主题默认值，不继承宿主或原生菜单的自定义内容。
            local staticSiteTitle=${siteTitle} staticSiteAccent= nginxStaticPath="${candidate}/data/static"
            local PADM_STATIC_SITE_RENDERER_LOADED=0
            source "${bundlePath}/shell/core/static_site_renderer.sh" &&
                nginxStaticTemplateDefaults "${siteTemplate}" &&
                renderNginxStaticTemplate
        ) || return 1
        dockerSiteStateValidate "${specFile}" "${candidate}"
        return $?
    elif [[ -n "${source}" ]]; then
        jq -e '.site.mode == "static"' "${specFile}" >/dev/null &&
            source=$(dockerSiteSourceValidate "${source}") || return 1
    else
        source="${root}/data/static"
    fi
    if [[ -e "${source}" || -L "${source}" ]]; then
        dockerSiteTreeValidate "${source}" &&
            cp -a -- "${source}/." "${candidate}/data/static/" || return 1
    fi
    dockerSiteStateValidate "${specFile}" "${candidate}"
}

dockerGenerateSiteLocations() {
    local specFile=$1 target=$2 legacy=${3:-tls} mode url
    mode=$(jq -r '.site.mode // "legacy"' "${specFile}") || return 1
    [[ "${mode}" != legacy || "${legacy}" == fallback ]] || return 0
    if [[ "${legacy}" == fallback ]]; then
        [[ "${mode}" != legacy ]] || printf '    root /srv/padm;\n' >>"${target}" || return 1
        printf '    access_log /var/log/nginx/access.log padm_fallback;\n' >>"${target}" || return 1
    fi
    if [[ "${mode}" == redirect ]]; then
        url=$(jq -er '.site.url' "${specFile}") || return 1
        printf '\n    location / {\n        return 302 "%s";\n    }\n' "${url}" >>"${target}" || return 1
    elif [[ "${mode}" == default ]]; then
        printf '%s\n' "
    location / {
        default_type text/html;
        return 200 '<!doctype html><title>Welcome</title><h1>Welcome</h1>';
    }" >>"${target}" || return 1
    else
        if [[ "${mode}" == static ]]; then
            printf '%s\n' '    root /srv/padm;

    location ~ (^|/)\. {
        return 404;
    }' >>"${target}" || return 1
        fi
        printf '%s\n' '
    location = / {
        try_files /index.html @padm_fallback;
    }

    location / {
        try_files $uri =404;
    }' >>"${target}" || return 1
        if [[ "${mode}" == static ]]; then
            printf '\n    location @padm_fallback {\n        return 404;\n    }\n' >>"${target}" || return 1
        else
            printf '%s\n' "
    location @padm_fallback {
        default_type text/html;
        return 200 '<!doctype html><title>Welcome</title><h1>Welcome</h1>';
    }" >>"${target}" || return 1
        fi
    fi
}

dockerGenerateAcmeWebrootServer() {
    local domain=$1 target=$2
    printf '%s\n' "
server {
    listen 8088;
    listen [::]:8088;
    server_name ${domain};
    root /srv/padm-acme/active;
    disable_symlinks on;
    autoindex off;
    default_type text/plain;

    if (\$host != ${domain,,}) { return 404; }
    if (\$request_uri !~ \"^/\\.well-known/acme-challenge/[A-Za-z0-9_-]{1,128}\$\") { return 404; }

    location ~ \"^/\\.well-known/acme-challenge/[A-Za-z0-9_-]{1,128}\$\" {
        try_files \$uri =404;
    }

    location / { return 404; }
}" >>"${target}"
}

dockerGenerateSubscriptionLocation() {
    local target=$1 legacyPublication=${2:-0}
    printf '%s\n' "
    location ~ \"^/subscriptions/(?<padm_subscription_token>[A-Za-z0-9_-]{16,128})\$\" {
        access_log off;" >>"${target}" || return 1
    if [[ "${legacyPublication}" == 0 ]]; then
        printf '%s\n' '        resolver 127.0.0.11 ipv6=off valid=30s;
        resolver_timeout 5s;' >>"${target}" || return 1
    fi
    printf '%s\n' "        proxy_pass http://subscription:${PADM_DOCKER_SUBSCRIPTION_PORT}/\$padm_subscription_token;
        proxy_pass_request_headers off;
    }" >>"${target}"
}

dockerGenerateNginxConfig() {
    local specFile=$1 target=$2 domain path token subscriptionEnabled fail2banEnabled backendPort tlsPort backendCore protocolId hostHeader
    local httpPort http2Port hostMode=${3:-strict} legacyPublication=0 legacyFallbackPublication=0 metadata enabled sourceLogEnabled http01 fallbackEnabled
    local fallbackSite= tlsSite= grpcLocation
    case "${hostMode}" in
    strict|legacy-host) ;;
    legacy-fallback-publish) hostMode=strict; legacyFallbackPublication=1 ;;
    legacy-host-fallback-publish) hostMode=legacy-host; legacyFallbackPublication=1 ;;
    legacy-publish) hostMode=strict; legacyPublication=1; legacyFallbackPublication=1 ;;
    legacy-host-publish) hostMode=legacy-host; legacyPublication=1; legacyFallbackPublication=1 ;;
    *) return 1 ;;
    esac
    if [[ "${legacyPublication}" == 1 ]]; then
        jq -e '.subscription.enabled == true and any(.core.protocols[]; .id == 21)' \
            "${specFile}" >/dev/null || return 1
    elif [[ "${legacyFallbackPublication}" == 1 ]]; then
        jq -e '.subscription.enabled == true and
          any(.core.protocols[]; .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32) and
          any(.core.protocols[]; .id == 27 or .id == 29)' "${specFile}" >/dev/null || return 1
    fi
    metadata=$(jq -r '[
      (.reality_stream != null or any(.core.protocols[]; .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 29)),
      .tls.domain, .subscription.token, .subscription.enabled,
      any(.host_integrations[]; .type == "fail2ban"),
      any(.core.protocols[]; .id == 21), (.tls.http01 == true),
      any(.core.protocols[]; .id == 27 or .id == 29)
    ] | map(tostring) |
      if any(.[]; contains("|") or contains("\n") or contains("\r")) then
        error("Nginx 元数据包含非法分隔符")
      else join("|") end' "${specFile}") || return 1
    IFS='|' read -r enabled domain token subscriptionEnabled fail2banEnabled sourceLogEnabled http01 fallbackEnabled <<<"${metadata}"
    [[ "${enabled}" == true ]] || return 0
    : >"${target}" || return 1
    if [[ "${sourceLogEnabled}" == true ]]; then
        printf '%s\n' "log_format padm_source escape=json 'padm-source {\"source\":\"\$remote_addr\",\"port\":\"\$server_port\",\"host\":\"\$host\",\"method\":\"\$request_method\",\"uri\":\"\$request_uri\"}';" \
            >>"${target}" || return 1
    fi
    printf '%s\n' 'server {
    listen 8080;
    listen [::]:8080;
    server_name _;

    location = /healthz {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }
}' >>"${target}" || return 1
    if [[ "${http01}" == true ]]; then
        dockerGenerateAcmeWebrootServer "${domain}" "${target}" || return 1
    fi
    if [[ "${fallbackEnabled}" == true ]]; then
        printf '%s\n' "
log_format padm_fallback '\$proxy_protocol_addr - \$remote_user [\$time_local] \"\$request\" '
                         '\$status \$body_bytes_sent \"\$http_referer\" \"\$http_user_agent\"';" >>"${target}" || return 1
    fi
    while IFS=$'\t' read -r httpPort http2Port; do
        # 哨兵保留正文末尾换行；同次生成的所有入口复用各自模式的完整站点片段。
        [[ -n "${fallbackSite}" ]] ||
            fallbackSite=$(dockerGenerateSiteLocations "${specFile}" /dev/stdout fallback &&
                printf '.') || return 1
        printf '%s\n' "
server {
    listen ${httpPort} proxy_protocol;
    listen [::]:${httpPort} proxy_protocol;
    server_name ${domain};" >>"${target}" || return 1
        if [[ "${subscriptionEnabled}" == true && "${legacyFallbackPublication}" == 0 ]]; then
            dockerGenerateSubscriptionLocation "${target}" || return 1
        fi
        printf '%s' "${fallbackSite%.}" >>"${target}" || return 1
        printf '%s\n' "}

server {
    listen ${http2Port} proxy_protocol;
    listen [::]:${http2Port} proxy_protocol;
    http2 on;
    server_name ${domain};" >>"${target}" || return 1
        if [[ "${subscriptionEnabled}" == true && "${legacyFallbackPublication}" == 0 ]]; then
            dockerGenerateSubscriptionLocation "${target}" || return 1
        fi
        printf '%s' "${fallbackSite%.}" >>"${target}" || return 1
        printf '}\n' >>"${target}" || return 1
    done < <(jq -r '[.core.protocols[] | select(.id == 27 or .id == 29) |
      [.fallback_tls.http_port, .fallback_tls.http2_port]] | unique[] | @tsv' "${specFile}")
    while IFS=$'\t' read -r path backendPort tlsPort backendCore protocolId; do
        [[ -n "${tlsSite}" ]] ||
            tlsSite=$(dockerGenerateSiteLocations "${specFile}" /dev/stdout &&
                printf '.') || return 1
        hostHeader='$host'
        [[ "${protocolId}" != 23 ]] || hostHeader=${domain}
        printf '%s\n' "
server {
    listen ${tlsPort} ssl;
    listen [::]:${tlsPort} ssl;
    server_name ${domain};

    ssl_certificate /etc/padm/secrets/tls/${domain}.crt;
    ssl_certificate_key /etc/padm/secrets/tls/${domain}.key;
    ssl_protocols TLSv1.2 TLSv1.3;" >>"${target}" || return 1
        if [[ "${protocolId}" == 32 || ( "${hostMode}" == strict &&
            ( "${protocolId}" == 21 || "${protocolId}" == 22 || "${protocolId}" == 23 ) ) ]]; then
            # 旧版无 Host 校验的兼容模式不适用于新加入的 XHTTP TLS。
            printf '\n    if ($host != %s) { return 404; }\n' "${domain,,}" >>"${target}" || return 1
        fi
        if [[ "${protocolId}" == 21 ]]; then
            printf '%s\n' '
    location ~ "^/\.well-known/padm-source/[a-f0-9]{48}$" {
        access_log /dev/stdout padm_source;
        return 204;
    }' >>"${target}" || return 1
        fi
    if [[ "${protocolId}" == 24 || "${protocolId}" == 25 || "${protocolId}" == 32 ]]; then
        printf '    http2 on;\n' >>"${target}" || return 1
    fi
    if [[ "${fail2banEnabled}" == "true" ]]; then
        printf '    access_log /var/log/nginx/access.log combined;\n\n' >>"${target}" || return 1
    fi
    if [[ "${protocolId}" == 24 || "${protocolId}" == 25 || "${protocolId}" == 32 ]]; then
        # XHTTP 的 stream-up 需要将流式请求通过 HTTP/2 转发到 Xray。
        grpcLocation='^~ '
        # 同名 gRPC 入口须让订阅 token 正则先匹配，Tun/TunMulti 仍走前缀。
        [[ "${subscriptionEnabled}" != true || "${path}" != /subscriptions/ ||
            "${legacyPublication}" == 1 ]] || grpcLocation=
        printf '%s\n' "    location ${grpcLocation}${path} {
        grpc_pass grpc://${backendCore}:${backendPort};
        grpc_set_header Host ${domain};
        client_max_body_size 0;
        client_body_timeout 5d;
        grpc_read_timeout 5d;
        grpc_send_timeout 5d;
    }" >>"${target}" || return 1
    else
        printf '%s\n' "    location = ${path} {
        proxy_pass http://${backendCore}:${backendPort};
        proxy_http_version 1.1;
        proxy_read_timeout 5d;
        proxy_set_header Host ${hostHeader};
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \"upgrade\";
    }" >>"${target}" || return 1
    fi
    if [[ "${subscriptionEnabled}" == "true" ]]; then
        dockerGenerateSubscriptionLocation "${target}" "${legacyPublication}" || return 1
    fi
        printf '%s' "${tlsSite%.}" >>"${target}" || return 1
        printf '}\n' >>"${target}" || return 1
    done < <(jq -r '.core.type as $core |
      .core.protocols[] | select(.id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32) |
      (.websocket // .httpupgrade // .grpc_tls // .xhttp_front) as $transport |
      [(if .id == 32 then (.xhttp.path | rtrimstr("/")) + "/"
        elif .id == 24 or .id == 25 then "/" + $transport.service_name + "/"
        else "/" + $transport.path + (if .id == 23 then "" else "ws" end) end),
       ($transport.backend_port // 31297), ($transport.tls_port // 8443), (.core // $core), .id] | @tsv' "${specFile}")
}

dockerNginxConfigMatches() {
    local specFile=$1 actual=$2 mode
    for mode in strict legacy-fallback-publish legacy-publish legacy-host legacy-host-fallback-publish legacy-host-publish; do
        [[ "${mode}" != legacy-host* ]] ||
            jq -e 'has("cdn_entries") | not' "${specFile}" >/dev/null || continue
        if [[ "${mode}" == *-fallback-publish ]]; then
            jq -e '.subscription.enabled == true and
              any(.core.protocols[]; .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32) and
              any(.core.protocols[]; .id == 27 or .id == 29)' "${specFile}" >/dev/null || continue
        elif [[ "${mode}" == *publish ]]; then
            jq -e '.subscription.enabled == true and any(.core.protocols[]; .id == 21)' \
                "${specFile}" >/dev/null || continue
        fi
        # 仅接受整份已知旧正文；旧 fallback 发布模式还须有当时支持的普通 TLS 入口。
        cmp -s -- "${actual}" <(dockerGenerateNginxConfig "${specFile}" /dev/stdout "${mode}") && return 0
    done
    return 1
}

dockerNginxDirectoryMatches() {
    local specFile=$1 expected=$2 actual=$3
    diff -qr -- "${expected}" "${actual}" >/dev/null 2>&1 && return 0
    # 只在私有校验草稿复用已精确核验的旧正文，其余文件仍逐一比较。
    if [[ -f "${expected}/default.conf" ]] &&
        ! cmp -s -- "${actual}/default.conf" "${expected}/default.conf"; then
        dockerNginxConfigMatches "${specFile}" "${actual}/default.conf" &&
            cp -- "${actual}/default.conf" "${expected}/default.conf" || return 1
    fi
    if [[ -f "${expected}/stream/reality.conf" ]] &&
        ! cmp -s -- "${actual}/stream/reality.conf" "${expected}/stream/reality.conf"; then
        dockerRealityStreamConfigMatches "${specFile}" "${actual}/stream/reality.conf" &&
            cp -- "${actual}/stream/reality.conf" "${expected}/stream/reality.conf" || return 1
    fi
    diff -qr -- "${expected}" "${actual}" >/dev/null 2>&1
}

dockerGenerateRealityStreamConfig() {
    local specFile=$1 target=$2 mode=${3:-current}
    local domains address tlsPort realityPort domain backend=xray listenPort=15443 families
    jq -e '.reality_stream != null' "${specFile}" >/dev/null || return 0
    IFS=$'\t' read -r domains address tlsPort realityPort < <(jq -er '
      .reality_stream as $split |
      [.core.protocols[] | select(.listener_id == $split.listener_id)][0] as $reality |
      [.core.protocols[] | select(.listener_id == $split.website_listener_id)][0] as $website |
      ($website.websocket // $website.httpupgrade // $website.grpc_tls) as $tls |
      [($split.host_website.domains // [$tls.domain] | join(",")),
       ($split.host_website.address // "127.0.0.1"),
       ($split.host_website.port // $tls.tls_port), $reality.public_port] | @tsv
    ' "${specFile}") || return 1
    [[ "${address}" != *:* ]] || address="[${address}]"
    if jq -e '.reality_stream.host_website.network_mode == "host"' "${specFile}" >/dev/null; then
        backend=127.0.0.1 realityPort=15443 listenPort=443
    fi
    mkdir -p -- "$(dirname -- "${target}")" || return 1
    printf 'stream {\n' >"${target}" || return 1
    # 给最长 253 字节的 SNI 及哈希项开销预留空间，避免依赖宿主缓存行大小。
    if [[ "${mode}" != legacy ]]; then
        printf '    map_hash_bucket_size 512;\n' >>"${target}" || return 1
    fi
    cat >>"${target}" <<EOF
    upstream padm_website {
        server ${address}:${tlsPort};
    }
    upstream padm_reality {
        server ${backend}:${realityPort};
    }
    map \$ssl_preread_server_name \$padm_backend {
EOF
    while IFS= read -r domain; do
        printf '        %s padm_website;\n' "${domain}" >>"${target}" || return 1
    done < <(printf '%s\n' "${domains}" | tr ',' '\n')
    cat >>"${target}" <<'EOF'
        default padm_reality;
    }
    server {
EOF
    if [[ "${listenPort}" == 443 ]]; then
        families=$(jq -c '.reality_stream.listener_id as $id |
          .core.protocols[] | select(.listener_id == $id) | .address_families' "${specFile}") || return 1
        if jq -e 'index("ipv4") != null' <<<"${families}" >/dev/null; then
            printf '        listen 0.0.0.0:443;\n' >>"${target}" || return 1
        fi
        if jq -e 'index("ipv6") != null' <<<"${families}" >/dev/null; then
            printf '        listen [::]:443 ipv6only=on;\n' >>"${target}" || return 1
        fi
    else
        printf '        listen 15443;\n        listen [::]:15443;\n' >>"${target}" || return 1
    fi
    cat >>"${target}" <<'EOF'
        ssl_preread on;
        proxy_connect_timeout 10s;
        proxy_timeout 5d;
        proxy_pass $padm_backend;
    }
}
EOF
}

dockerRealityStreamConfigMatches() {
    local specFile=$1 actual=$2
    [[ -s "${actual}" ]] &&
        { cmp -s -- "${actual}" <(dockerGenerateRealityStreamConfig "${specFile}" /dev/stdout) ||
            cmp -s -- "${actual}" <(dockerGenerateRealityStreamConfig "${specFile}" /dev/stdout legacy); }
}

dockerGenerateRealityStreamMain() {
    local specFile=$1 target=$2
    jq -e '.reality_stream.host_website.network_mode == "host"' "${specFile}" >/dev/null || return 0
    mkdir -p -- "$(dirname -- "${target}")" || return 1
    # 专用宿主入口不加载 HTTP 配置，不占宿主 8080 或扩大其它监听。
    cat >"${target}" <<'EOF'
user padm padm;
worker_processes auto;
error_log /dev/stderr notice;
pid /tmp/nginx.pid;
events { worker_connections 1024; }
include /etc/nginx/stream.d/reality.conf;
EOF
}

dockerGenerateSubscription() {
    local specFile=$1 target=$2 mode=${3:-published} vmessCipher=${4:-aes-128-gcm}
    case "${mode}" in
    published) jq -e '.subscription.enabled == true' "${specFile}" >/dev/null || return 0 ;;
    local) ;;
    *) return 1 ;;
    esac
    jq -r --arg vmessCipher "${vmessCipher}" --argjson downloadPadding "${5:-true}" '
      def authority: if contains(":") then "[\(.)]" else . end;
      . as $request |
      .core.protocols[] | . as $entry |
      ((if ($request.subscription.include_base != false) then . else empty end),
       (if $request.accounts != null then
        $request.accounts[] | select(.enabled and (.listeners | index($entry.listener_id) != null)) |
        . as $account | $entry + {
          uuid: (if ($entry.id == 3 or $entry.id == 4 or $entry.id == 28 or $entry.id == 25 or $entry.id == 29)
            then $account.password else $account.uuid end),
          account_id:$account.id, account_password:$account.password,
          name: ($entry.name + "-" + $account.name)} |
        if .id == 30 then .shadowsocks.user_password = $account.shadowsocks_password else . end
       else empty end)) |
      if $request.reality_stream != null and
        (.listener_id == $request.reality_stream.listener_id or .listener_id == $request.reality_stream.website_listener_id)
      then .public_port = 443 else . end |
      .listener_id as $listener |
      .public_port = ([$request.port_aliases[]? |
        select(.listener_id == $listener and .share_default == true) | .public_port][0] // .public_port) |
      .server as $downloadServer |
      # CDN 只替换分享连接地址，保留原入口的端口、认证与 TLS/HTTP 域名。
      ([$request.cdn_entries[]? | select(.listener_id == $listener) | .addresses][0] // []) as $addresses |
      if ($addresses | length) > 0 then
        . as $entry | range(0; $addresses | length) as $index |
        $entry | .server = $addresses[$index] |
        if ($addresses | length) > 1 then .name += "-" + (($index + 1) | tostring) else . end
      else . end |
      if .id == 1 then
        "vless://\(.uuid)@\(.server | authority):\(.public_port)?encryption=\((.vless_encryption.encryption // "none") | @uri)&flow=xtls-rprx-vision&security=reality&sni=\(.reality.server_name | @uri)&fp=chrome&pbk=\(.reality.public_key | @uri)&sid=\(.reality.short_id)" +
          (if .reality.mldsa65_verify != null then "&pqv=\(.reality.mldsa65_verify | @uri)" else "" end) +
          (if (.core // $request.core.type) == "xray" then "&support-x25519mlkem768=true" else "" end) +
          "&type=tcp#\(.name | @uri)"
      elif .id == 2 or .id == 32 then
        "vless://\(.uuid)@\(.server | authority):\(.public_port)?encryption=\((.vless_encryption.encryption // "none") | @uri)" +
          (if .id == 32 then "&security=tls&sni=\(.xhttp_front.domain | @uri)&fp=chrome&alpn=h2"
           else "&security=reality&sni=\(.reality.server_name | @uri)&fp=chrome&pbk=\(.reality.public_key | @uri)&sid=\(.reality.short_id)" +
          (if .reality.mldsa65_verify != null then "&pqv=\(.reality.mldsa65_verify | @uri)" else "" end) +
          (if (.core // $request.core.type) == "xray" then "&support-x25519mlkem768=true" else "" end) end) +
          "&type=xhttp&host=\(.xhttp.host | @uri)&path=\(.xhttp.path | @uri)&mode=\(.xhttp.mode)" +
          ((. as $entry | .xhttp | del(.path,.host,.mode,.download_port,.download) |
            if $entry.xhttp.download_port != null and $entry.id == 32 then
              .downloadSettings = {
                address:$downloadServer,port:$entry.xhttp.download_port,network:"xhttp",security:"tls",
                tlsSettings:{serverName:$entry.xhttp_front.domain,alpn:["h2"],fingerprint:"chrome"},
                xhttpSettings:($entry.xhttp | del(.download_port,.download) | .mode = "auto")}
            elif $entry.xhttp.download_port != null then
              .downloadSettings = {
                address:$downloadServer,port:$entry.xhttp.download_port,network:"xhttp",security:"reality",
                realitySettings:({serverName:$entry.reality.server_name,fingerprint:"chrome",
                  publicKey:$entry.reality.public_key,shortId:$entry.reality.short_id} +
                  (if $entry.reality.mldsa65_verify != null then
                    {mldsa65Verify:$entry.reality.mldsa65_verify} else {} end)),
                xhttpSettings:($entry.xhttp | del(.download_port,.download) | .mode = "auto")}
            elif $entry.xhttp.download != null then
              $entry.xhttp.download as $down |
              .downloadSettings = ({
                address:$down.address,port:$down.port,network:"xhttp",security:$down.security,
                xhttpSettings:(($down | {path,host,mode}) +
                  (if $downloadPadding and .xPaddingBytes != null then {xPaddingBytes} else {} end))} +
                if $down.security == "tls" then
                  {tlsSettings:{serverName:$down.server_name,alpn:$down.alpn,fingerprint:"chrome"}}
                else
                  {realitySettings:{serverName:$down.server_name,publicKey:$down.public_key,
                    shortId:$down.short_id,fingerprint:"chrome"}}
                end)
            else . end) |
            if length > 0 then "&extra=\(. | tojson | @uri)" else "" end) +
          "#\(.name | @uri)"
      elif .id == 26 then
        "vless://\(.uuid)@\(.server | authority):\(.public_port)?encryption=none&security=reality&sni=\(.reality.server_name | @uri)&fp=chrome&pbk=\(.reality.public_key | @uri)&sid=\(.reality.short_id)" +
          (if .reality.mldsa65_verify != null then "&pqv=\(.reality.mldsa65_verify | @uri)" else "" end) +
          (if (.core // $request.core.type) == "xray" then "&support-x25519mlkem768=true" else "" end) +
          "&type=grpc&alpn=h2&path=\(.grpc.service_name | @uri)&serviceName=\(.grpc.service_name | @uri)#\(.name | @uri)"
      elif .id == 28 then
        "trojan://\(.uuid | @uri)@\(.server | authority):\(.public_port)?peer=\(.trojan.domain | @uri)&fp=chrome&sni=\(.trojan.domain | @uri)&alpn=\("http/1.1" | @uri)#\(.name | @uri)"
      elif .id == 27 then
        "vless://\(.uuid)@\(.server | authority):\(.public_port)?encryption=none&flow=xtls-rprx-vision&security=tls&sni=\(.fallback_tls.domain | @uri)&fp=chrome&alpn=\((.fallback_tls.alpn // ["h2", "http/1.1"]) | join(",") | @uri)&type=tcp#\(.name | @uri)"
      elif .id == 29 then
        "trojan://\(.uuid | @uri)@\(.server | authority):\(.public_port)?peer=\(.fallback_tls.domain | @uri)&security=tls&fp=chrome&sni=\(.fallback_tls.domain | @uri)&alpn=\((.fallback_tls.alpn // ["h2", "http/1.1"]) | join(",") | @uri)&type=tcp#\(.name | @uri)"
      elif .id == 3 then
        # 交换服务端带宽方向，并兼容分别读取 upmbps/downmbps 和 up/down 的客户端。
        "hysteria2://\(.uuid | @uri)@\(.server | authority):\(.public_port)?peer=\(.hy2.domain | @uri)&insecure=0&sni=\(.hy2.domain | @uri)&alpn=h3" +
          (if .hy2.bandwidth_mode == "brutal" then "&upmbps=\(.hy2.down_mbps)&downmbps=\(.hy2.up_mbps)&up=\(.hy2.down_mbps)&down=\(.hy2.up_mbps)" else "" end) +
          (if .hy2.obfs != null then "&obfs=\(.hy2.obfs.type | @uri)&obfs-password=\(.hy2.obfs.password | @uri)" else "" end) +
          "#\(.name | @uri)"
      elif .id == 4 then
        "anytls://\(.uuid | @uri)@\(.server | authority):\(.public_port)?security=tls&sni=\(.anytls.domain | @uri)#\(.name | @uri)"
      elif .id == 5 then
        "naive+https://\((.account_id // .uuid) | @uri):\((.account_password // .uuid) | @uri)@\(.server | authority):\(.public_port)?padding=true#\(.name | @uri)"
      elif .id == 30 then
        # SIP002 的 AEAD-2022 凭据必须分别百分号编码，不整段 Base64。
        "ss://\(.shadowsocks.method | @uri):\((.shadowsocks.server_password + ":" + .shadowsocks.user_password) | @uri)@\(.server | authority):\(.public_port)#\(.name | @uri)"
      elif .id == 31 then
        "tuic://\(.uuid | @uri):\((.account_password // .uuid) | @uri)@\(.server | authority):\(.public_port)?congestion_control=\(.tuic.congestion_control | @uri)&alpn=h3&sni=\(.tuic.domain | @uri)&udp_relay_mode=native&allow_insecure=0#\(.name | @uri)"
      elif .id == 21 then
        "vless://\(.uuid)@\(.server | authority):\(.public_port)?encryption=none&security=tls&sni=\(.websocket.domain | @uri)&type=ws&host=\(.websocket.domain | @uri)&path=\("/" + .websocket.path + "ws" | @uri)#\(.name | @uri)"
      elif .id == 24 then
        "vless://\(.uuid)@\(.server | authority):\(.public_port)?encryption=none&security=tls&sni=\(.grpc_tls.domain | @uri)&type=grpc&alpn=h2&serviceName=\(.grpc_tls.service_name | @uri)#\(.name | @uri)"
      elif .id == 25 then
        "trojan://\(.uuid | @uri)@\(.server | authority):\(.public_port)?peer=\(.grpc_tls.domain | @uri)&fp=chrome&sni=\(.grpc_tls.domain | @uri)&type=grpc&alpn=h2&serviceName=\(.grpc_tls.service_name | @uri)#\(.name | @uri)"
      elif .id == 22 or .id == 23 then
        (.websocket // .httpupgrade) as $transport |
        "vmess://" + ({
          v: "2", ps: .name, add: .server, port: (.public_port | tostring), id: .uuid,
          aid: "0", scy: $vmessCipher, net: (if .id == 23 then "httpupgrade" else "ws" end),
          type: "none", host: $transport.domain,
          path: ("/" + $transport.path + (if .id == 23 then "" else "ws" end)),
          tls: "tls", sni: $transport.domain
        } | tojson | @base64)
      else empty end
    ' "${specFile}" >"${target}"
}

dockerGenerateImagesEnv() {
    local specFile=$1 target=$2 rootValue=$3 netRootValue=${4:-$3}
    jq -r '.images |
      "PADM_XRAY_IMAGE=\(.xray)", "PADM_SINGBOX_IMAGE=\(."sing-box")",
      "PADM_NGINX_IMAGE=\(.nginx)", "PADM_OPS_IMAGE=\(.ops)", "PADM_NET_IMAGE=\(.net)"
    ' "${specFile}" >>"${target}" || return 1
    printf 'PADM_DOCKER_ROOT=%s\n' "${rootValue}" >>"${target}"
    printf 'PADM_NET_ROOT=%s\n' "${netRootValue}" >>"${target}"
}

dockerComposeSecurityOption() {
    jq -ers '
      if length != 1 or (.[0].services | type != "object" or length == 0) then error("编排服务无效")
      elif all(.[0].services[]; .security_opt == ["no-new-privileges"]) then "no-new-privileges"
      elif all(.[0].services[]; .security_opt == ["no-new-privileges:true"]) then "no-new-privileges:true"
      else error("容器安全选项与受管编排不一致") end
    ' "$1"
}

dockerGenerateCompose() {
    local specFile=$1 target=$2 core domains cores directory=${3:-}
    local metadata specJson hostIntegrations composeFilter securityOpt=no-new-privileges reference=${4:-}
    local -a tlsCores=()
    [[ -n "${directory}" ]] || directory=$(dirname -- "${target}")
    # 旧编排只接受所有服务统一使用原安全选项，仍逐项校验完整模板。
    if [[ -z "${reference}" && "${target}" == /dev/stdout ]]; then
        reference="${directory}/compose.json"
    fi
    if [[ -f "${reference}" && ! -L "${reference}" ]] &&
        [[ "$(dockerComposeSecurityOption "${reference}")" == no-new-privileges:true ]]; then
        securityOpt=no-new-privileges:true
    fi
    metadata=$(jq -r -s 'tojson, (.[0].host_integrations != [] | tostring),
      (.[] | [.core.type, .core.secondary_type] | .[] | select(. != null))
    ' "${specFile}") || return 1
    specJson=${metadata%%$'\n'*}
    metadata=${metadata#*$'\n'}
    hostIntegrations=${metadata%%$'\n'*}
    cores=
    [[ "${metadata}" != *$'\n'* ]] || cores=${metadata#*$'\n'}
    while IFS= read -r core; do
        [[ -e "${directory}/config/${core}/config.json" ]] || continue
        domains=$(dockerCoreTlsDomains "${core}" "${directory}/config/${core}/config.json") || return 1
        if [[ "${domains}" != '[]' ]]; then
            tlsCores+=("${core}")
        fi
    done <<<"${cores}"
    local managedGeo=false
    if [[ -e "${directory}/config/xray/geo" || -L "${directory}/config/xray/geo" ]]; then
        dockerGeoStateValidate "${directory}/config/xray/geo" || return 1
        managedGeo=true
    fi
    composeFilter='
      . as $request |
      $ARGS.positional as $tlsCores |
      $request[0] as $r |
      def defaults: {
        init: true,
        read_only: true,
        restart: "unless-stopped",
        cap_drop: ["ALL"],
        security_opt: [$securityOpt],
        pids_limit: 256,
        ulimits: {nofile: {soft: 65536, hard: 65536}},
        logging: {driver: "json-file", options: {"max-size": "10m", "max-file": "3"}}
      };
      def labels($component): {
        "io.padm.mode": "docker",
        "io.padm.project": "padm-docker",
        "io.padm.component": $component,
        "io.padm.release": $r.release.version
      };
      def mounts($name; $target; $readonly): [{
        type: "bind",
        source: "${PADM_DOCKER_ROOT}/\($name)",
        target: $target,
        read_only: $readonly
      }];
      def net_mounts($name; $target; $readonly): [{
        type: "bind",
        source: "${PADM_NET_ROOT}/\($name)",
        target: $target,
        read_only: $readonly
      }];
      def ports($protocol; $containerPort): [
        ([$protocol.public_port] + [$r.port_aliases[]? |
          select(.listener_id == $protocol.listener_id or
            ($r.reality_stream != null and $protocol.listener_id == $r.reality_stream.listener_id and
              .listener_id == $r.reality_stream.website_listener_id)) | .public_port])[] as $port |
        $protocol.address_families[] |
        (if $protocol.id == 30 then "tcp", "udp" elif $protocol.id == 3 or $protocol.id == 31 then "udp" else "tcp" end) as $transport |
        if . == "ipv4" then "0.0.0.0:\($port):\($containerPort)/\($transport)"
        else "[::]:\($port):\($containerPort)/\($transport)" end
      ];
      def relay_ports($core): [
        if $r.relay.http.core == $core then $r.relay.http as $relay |
          $relay.address_families[] |
          if . == "ipv4" then "0.0.0.0:\($relay.port):\($relay.port)/tcp"
          else "[::]:\($relay.port):\($relay.port)/tcp" end
        else empty end
      ];
      [$r.core.type, $r.core.secondary_type] | map(select(. != null)) as $cores |
      ($r.core.protocols | map(select(.id == 1 or .id == 2 or .id == 3 or .id == 4 or .id == 5 or .id == 26 or .id == 27 or .id == 28 or .id == 29 or .id == 30 or .id == 31))) as $direct |
      ($r.core.protocols | map(select(.id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32))) as $websocket |
      ($r.core.protocols | map(select(.id == 27 or .id == 29))) as $fallback |
      ($r.host_integrations | map(select(.type == "wireguard"))) as $wireguard |
      ($r.host_integrations | map(select(.type == "fail2ban"))) as $fail2ban |
      ($r.host_integrations | map(select(.type == "fail2ban-control"))) as $controlFail2ban |
      ($r.host_integrations | map(select(.type == "fail2ban-ssh"))) as $sshFail2ban |
      (any($websocket[]; .id == 21 and (.address_families | index("ipv6")) != null and
        (.public_port as $port | any($fail2ban[].settings.ports[]; . == $port)))) as $fail2banIPv6 |
      ($r.host_integrations | map(select(.type == "tun"))) as $tun |
      ($r.host_integrations | map(select(.type == "tproxy" or .type == "redirect"))) as $tproxy |
      ($r.routing.ipv6 != null) as $ipv6 |
      (($r.relay.http.address_families // []) | index("ipv6") != null) as $relayIPv6 |
        ($r.reality_stream.host_website.network_mode == "host") as $hostStream |
      (($tun | length) + ($tproxy | length) == 1) as $transparent |
      ({
        name: "padm-docker",
        services: {},
        networks: {
          default: {
            name: "padm-docker",
            labels: {"io.padm.mode": "docker", "io.padm.project": "padm-docker"}
          }
        }
      }
      | if $r.port_hopping != null then
          .["x-padm-port-hopping"] = $r.port_hopping
        else . end
      | if $ipv6 or $relayIPv6 or $fail2banIPv6 then
          .networks.ipv6 = {
            name: "padm-docker-ipv6", enable_ipv6: true,
            labels: {"io.padm.mode": "docker", "io.padm.project": "padm-docker",
              "io.padm.component": "routing-ipv6"}
          }
        else . end
      | if ($cores | index("xray")) != null then
          .services.xray = (defaults + {
            image: "${PADM_XRAY_IMAGE:?PADM_XRAY_IMAGE is required}",
            profiles: ["core-xray"],
            labels: labels("xray"),
            volumes: (mounts("config/xray"; "/etc/padm/xray"; true) +
                mounts("data/xray"; "/var/lib/padm/xray"; false) +
                if ($tlsCores | index("xray")) != null then
                  mounts("secrets/tls"; "/etc/padm/secrets/tls"; true) else [] end),
            ports: ([$direct[] | select((.core // $r.core.type) == "xray" and
              ($r.reality_stream == null or .listener_id != $r.reality_stream.listener_id)) |
                . as $protocol | ports($protocol; $protocol.public_port)[]] +
                [if $hostStream then $r.core.protocols[] | select(.listener_id == $r.reality_stream.listener_id) |
                  "127.0.0.1:15443:\(.public_port)/tcp" else empty end] + relay_ports("xray")),
            tmpfs: ["/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: ["CMD", "/usr/local/bin/xray", "-test", "-confdir", "/etc/padm/xray"],
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          } + if $managedGeo then {environment:{XRAY_LOCATION_ASSET:"/etc/padm/xray/geo"}} else {} end)
        else . end
      | if ($cores | index("sing-box")) != null then
          .services["sing-box"] = (defaults + {
            image: "${PADM_SINGBOX_IMAGE:?PADM_SINGBOX_IMAGE is required}",
            profiles: ["core-sing-box"],
            labels: labels("sing-box"),
            volumes: (mounts("config/sing-box"; "/etc/padm/sing-box"; true) +
                mounts("data/sing-box"; "/var/lib/padm/sing-box"; false) +
                (if ($tlsCores | index("sing-box")) != null then
                  mounts("secrets/tls"; "/etc/padm/secrets/tls"; true) else [] end) +
                (if any($r.core.protocols[]; .id == 3 and .hy2.masquerade == "local") then
                  mounts("data/static"; "/srv/padm"; true) else [] end)),
            ports: [$direct[] | select((.core // $r.core.type) == "sing-box") |
              . as $protocol | ports($protocol; $protocol.public_port)[]],
            tmpfs: ["/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: ["CMD", "/usr/local/bin/sing-box", "check", "-D", "/var/lib/padm/sing-box", "-c", "/etc/padm/sing-box/config.json"],
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          })
        else . end
      | if $ipv6 then
          reduce $cores[] as $core (.;
            .services[$core].networks = ["default", "ipv6"])
        elif $relayIPv6 then
          # 发布 IPv6 时保留真实来源；仅中继核心接网，不改变其它核心的出站策略。
          .services[$r.relay.http.core].networks = ["default", "ipv6"]
        else . end
      | if $transparent then
          .services[$r.core.type].profiles += ["net-transparent"]
          | .services[$r.core.type].network_mode = "host"
          | .services[$r.core.type].user =
              (if $tproxy[0].settings.output_all == true then "0:10001" else "0:0" end)
          # root 已清空默认能力，仍须访问 UID 10001 的私密运行目录和密钥。
          # 宿主低端口 Reality 监听和透明 UDP 原目的端口绑定还需 NET_BIND_SERVICE。
          | .services[$r.core.type].cap_add = ["NET_ADMIN", "NET_BIND_SERVICE", "DAC_OVERRIDE"]
          | del(.services[$r.core.type].ports)
          | if ($tun | length) == 1 then
              .services[$r.core.type].restart = "no"
              | .services[$r.core.type].devices = [{
                source: "/dev/net/tun", target: "/dev/net/tun", permissions: "rwm"
              }]
            else . end
        else . end
      | if (($websocket | length) + ($fallback | length)) > 0 or ($r.reality_stream != null and ($hostStream | not)) then
          .services.nginx = (defaults + {
            image: "${PADM_NGINX_IMAGE:?PADM_NGINX_IMAGE is required}",
            profiles: ["nginx"],
            labels: labels("nginx"),
            depends_on: (reduce ($websocket[] | (.core // $r.core.type)) as $core
              ({}; .[$core] = {condition: "service_healthy"}) +
                if $r.reality_stream != null and ($hostStream | not) then {xray:{condition:"service_healthy"}} else {} end),
            volumes: (mounts("config/nginx"; "/etc/nginx/http.d"; true) +
              (if $r.reality_stream != null and ($hostStream | not) then
                mounts("config/nginx/stream"; "/etc/nginx/stream.d"; true) else [] end) +
              mounts("data/static"; "/srv/padm"; true) +
              (if $r.tls.http01 == true then mounts("data/acme-webroot"; "/srv/padm-acme"; true) else [] end) +
              (if ($websocket | length) > 0 then mounts("secrets/tls"; "/etc/padm/secrets/tls"; true) else [] end) +
              mounts("logs/nginx"; "/var/log/nginx"; false)),
            ports: ([$websocket[] | select($r.reality_stream == null or
                .listener_id != $r.reality_stream.website_listener_id) | . as $protocol |
                ports($protocol; (($protocol.websocket // $protocol.httpupgrade // $protocol.grpc_tls // $protocol.xhttp_front).tls_port // 8443))[]] +
              [if $r.reality_stream != null and ($hostStream | not) then
                $r.core.protocols[] | select(.listener_id == $r.reality_stream.listener_id) |
                .public_port = 443 | ports(.; 15443)[] else empty end] +
              [if $r.tls.http01 == true then "0.0.0.0:80:8088/tcp", "[::]:80:8088/tcp" else empty end]),
            tmpfs: ["/tmp:rw,noexec,nosuid,nodev,size=32m"]
          } + (if $fail2banIPv6 then {networks: ["default", "ipv6"]} else {} end)
          + if $r.reality_stream.host_website.address == "host.docker.internal" then
            {extra_hosts: ["host.docker.internal:host-gateway"]} else {} end)
        else . end
      | if $hostStream then
          .services["nginx-stream"] = (defaults + {
            image: "${PADM_NGINX_IMAGE:?PADM_NGINX_IMAGE is required}",
            profiles: ["nginx-stream"],
            labels: labels("nginx-stream"),
            network_mode: "host",
            user: "0:0",
            cap_add: ["NET_BIND_SERVICE", "SETGID", "SETUID", "KILL"],
            depends_on: {xray:{condition:"service_healthy"}},
            volumes: mounts("config/nginx/stream"; "/etc/nginx/stream.d"; true),
            command: ["-c", "/etc/nginx/stream.d/host-main", "-g", "daemon off;"],
            tmpfs: ["/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: ["CMD", "/usr/sbin/nginx", "-t", "-c", "/etc/nginx/stream.d/host-main"],
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          })
        else . end
      | if $r.subscription.enabled then
          .services.subscription = (defaults + {
            image: "${PADM_OPS_IMAGE:?PADM_OPS_IMAGE is required}",
            profiles: ["subscription"],
            command: ["subscription", "--bind", "0.0.0.0", "--port", "8081"],
            labels: labels("subscription"),
            volumes: mounts("data/subscription"; "/var/lib/padm/subscription"; true),
            tmpfs: ["/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: ["CMD", "/usr/local/bin/padm-entrypoint", "subscription-health"],
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          })
          | .services.nginx.depends_on.subscription = {condition: "service_healthy"}
        else . end
      | .services.acme = (defaults + {
          image: "${PADM_OPS_IMAGE:?PADM_OPS_IMAGE is required}",
          profiles: ["acme"],
          command: ["acme", "--version"],
          restart: "no",
          labels: labels("acme"),
          volumes: (mounts("data/acme"; "/var/lib/padm/acme"; false) +
            mounts("secrets/tls"; "/etc/padm/secrets/tls"; true)),
          tmpfs: ["/tmp:rw,noexec,nosuid,nodev,size=16m"]
        })
    '
    # 精确空数组时网络服务恒为关闭，仅省去固定分支的编译。
    if [[ "${hostIntegrations}" == true ]]; then
        composeFilter+='
      | if ($wireguard | length) == 1 then
          .services["net-wireguard"] = (defaults + {
            image: "${PADM_NET_IMAGE:?PADM_NET_IMAGE is required}",
            profiles: ["net-wireguard"],
            command: ["wireguard", "/etc/wireguard/wg-padm.conf", "wg-padm"],
            network_mode: "host",
            cap_add: ["NET_ADMIN"],
            labels: labels("net-wireguard"),
            volumes: (net_mounts("secrets/net/wireguard/wg-padm.conf"; "/etc/wireguard/wg-padm.conf"; true) +
              net_mounts("data/net/wireguard"; "/var/lib/padm/net"; false)),
            tmpfs: ["/run:rw,nosuid,nodev,size=16m", "/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: ["CMD", "/usr/local/bin/padm-entrypoint", "wireguard-health", "wg-padm"],
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          })
        else . end
    '
    fi
    composeFilter+='
      | if $r.control != null then
          .services.control = (defaults + {
            image: "${PADM_OPS_IMAGE:?PADM_OPS_IMAGE is required}",
            profiles: ["control"],
            user: "10001:10001",
            network_mode: "host",
            command: ["control", "--state", "/etc/padm/control/state.json",
              "--access-log", "/var/log/padm/control/auth.log",
              "--access-lock", "/var/log/padm/control/auth.lock",
              "--source-challenge", "/run/padm/control-source/challenge.json",
              "--source-receipt", "/var/log/padm/control/source.receipt"],
            labels: labels("control"),
            depends_on: {"net-wireguard": {condition: "service_healthy"}},
            volumes: (mounts("config/control"; "/etc/padm/control"; true) +
              mounts("logs/control"; "/var/log/padm/control"; false) +
              mounts("data/control-source"; "/run/padm/control-source"; true)),
            tmpfs: ["/tmp:rw,noexec,nosuid,nodev,size=8m"],
            healthcheck: {
              test: ["CMD", "/usr/local/bin/padm-entrypoint", "control-health",
                "--state", "/etc/padm/control/state.json"],
              interval: "30s", timeout: "8s", start_period: "5s", retries: 3
            }
          })
        else . end
    '
    if [[ "${hostIntegrations}" == true ]]; then
        composeFilter+='
      | if ($fail2ban | length) == 1 then
          .services["net-fail2ban"] = (defaults + {
            image: "${PADM_NET_IMAGE:?PADM_NET_IMAGE is required}",
            restart: "no",
            profiles: ["net-fail2ban"],
            user: "0:10001",
            command: ["fail2ban", ($fail2ban[0].settings.ports | join(","))],
            network_mode: "host",
            cap_add: ["NET_ADMIN"],
            labels: labels("net-fail2ban"),
            depends_on: {nginx: {condition: "service_started"}},
            volumes: (net_mounts("config/net/fail2ban/padm.local"; "/etc/fail2ban/jail.d/padm.local"; true) +
              net_mounts("config/net/fail2ban/fail2ban.local"; "/etc/fail2ban/fail2ban.local"; true) +
              net_mounts("config/net/fail2ban/padm-nginx.conf"; "/etc/fail2ban/filter.d/padm-nginx.conf"; true) +
              net_mounts("config/net/fail2ban/padm-docker-user.conf"; "/etc/fail2ban/action.d/padm-docker-user.conf"; true) +
              net_mounts("logs/nginx"; "/var/log/padm/nginx"; true) +
              net_mounts("data/net/fail2ban"; "/var/lib/padm/net"; false)),
            tmpfs: ["/run:rw,nosuid,nodev,size=16m", "/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: ["CMD", "/usr/local/bin/padm-entrypoint", "fail2ban-health"],
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          })
        else . end
      | if ($controlFail2ban | length) == 1 then
          .services["net-fail2ban-control"] = (defaults + {
            image: "${PADM_NET_IMAGE:?PADM_NET_IMAGE is required}",
            restart: "no",
            profiles: ["net-fail2ban-control"],
            user: "0:10001",
            command: ["fail2ban-control", $r.control.listen.address, ($r.control.listen.port | tostring)],
            network_mode: "host",
            cap_add: ["NET_ADMIN"],
            labels: labels("net-fail2ban-control"),
            depends_on: {control: {condition: "service_healthy"},
              "net-wireguard": {condition: "service_healthy"}},
            volumes: (net_mounts("config/net/control-fail2ban/padm.local"; "/etc/fail2ban/jail.d/padm.local"; true) +
              net_mounts("config/net/control-fail2ban/fail2ban.local"; "/etc/fail2ban/fail2ban.local"; true) +
              net_mounts("config/net/control-fail2ban/padm-control.conf"; "/etc/fail2ban/filter.d/padm-control.conf"; true) +
              net_mounts("config/net/control-fail2ban/padm-control-input.conf"; "/etc/fail2ban/action.d/padm-control-input.conf"; true) +
              net_mounts("logs/control"; "/var/log/padm/control"; true) +
              net_mounts("data/net/control-fail2ban"; "/var/lib/padm/net"; false)),
            tmpfs: ["/run:rw,nosuid,nodev,size=16m", "/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: ["CMD", "/usr/local/bin/padm-entrypoint", "fail2ban-control-health"],
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          })
        else . end
      | if ($sshFail2ban | length) == 1 then
          .services["net-fail2ban-ssh"] = (defaults + {
            image: "${PADM_NET_IMAGE:?PADM_NET_IMAGE is required}",
            restart: "no",
            profiles: ["net-fail2ban-ssh"],
            command: ["fail2ban-ssh", $sshFail2ban[0].settings.unit, $sshFail2ban[0].settings.target,
              ($sshFail2ban[0].settings.port | tostring)],
            environment: {
              PADM_SSH_COLLECTOR_TOKEN: "${PADM_SSH_COLLECTOR_TOKEN:-}",
              PADM_SSH_COLLECTOR_UNIT: $sshFail2ban[0].settings.unit,
              PADM_SSH_COLLECTOR_TARGET: $sshFail2ban[0].settings.target,
              PADM_SSH_COLLECTOR_PORT: ($sshFail2ban[0].settings.port | tostring)
            },
            network_mode: "host",
            cap_add: ["NET_ADMIN"],
            labels: labels("net-fail2ban-ssh"),
            volumes: (net_mounts("config/net/ssh-fail2ban/padm.local"; "/etc/fail2ban/jail.d/padm.local"; true) +
              net_mounts("config/net/ssh-fail2ban/fail2ban.local"; "/etc/fail2ban/fail2ban.local"; true) +
              net_mounts("config/net/ssh-fail2ban/padm-ssh.conf"; "/etc/fail2ban/filter.d/padm-ssh.conf"; true) +
              net_mounts("config/net/ssh-fail2ban/padm-ssh-input.conf"; "/etc/fail2ban/action.d/padm-ssh-input.conf"; true) +
              net_mounts("data/net/ssh-collector"; "/run/padm/ssh-collector"; true) +
              net_mounts("data/net/ssh-fail2ban"; "/var/lib/padm/net"; false)),
            tmpfs: ["/run:rw,nosuid,nodev,size=16m", "/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: ["CMD", "/usr/local/bin/padm-entrypoint", "fail2ban-ssh-health"],
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          })
        else . end
      | if ($tproxy | length) == 1 then
          .services["net-transparent"] = (defaults + {
            image: "${PADM_NET_IMAGE:?PADM_NET_IMAGE is required}",
            restart: "no",
            profiles: ["net-transparent"],
            command: ([$tproxy[0].type, ($tproxy[0].settings.port | tostring)] +
              (if $tproxy[0].type == "tproxy" then [($tproxy[0].settings.mark | tostring)] else [] end) +
              (if ($tproxy[0].settings.family // "ipv4") == "ipv4" then [] else [$tproxy[0].settings.family] end) +
              (if $tproxy[0].settings.output_all == true then ["--output-all"]
               elif $tproxy[0].settings | has("output_uid") then ["--output-uid", ($tproxy[0].settings.output_uid | tostring)] else [] end)),
            network_mode: "host",
            cap_add: ["NET_ADMIN"],
            labels: labels("net-transparent"),
            depends_on: {($r.core.type): {condition: "service_healthy"}},
            volumes: net_mounts("data/net/transparent"; "/var/lib/padm/net"; false),
            tmpfs: ["/run:rw,nosuid,nodev,size=16m", "/tmp:rw,noexec,nosuid,nodev,size=16m"],
            healthcheck: {
              test: (["CMD", "/usr/local/bin/padm-entrypoint", ($tproxy[0].type + "-health"),
                ($tproxy[0].settings.port | tostring)] +
                (if $tproxy[0].type == "tproxy" then [($tproxy[0].settings.mark | tostring)] else [] end) +
                (if ($tproxy[0].settings.family // "ipv4") == "ipv4" then [] else [$tproxy[0].settings.family] end) +
                (if $tproxy[0].settings.output_all == true then ["--output-all"]
                 elif $tproxy[0].settings | has("output_uid") then ["--output-uid", ($tproxy[0].settings.output_uid | tostring)] else [] end)),
              interval: "30s", timeout: "5s", start_period: "5s", retries: 3
            }
          })
        else . end
      | if ($tun | length) == 1 then
          .services["net-tun-check"] = (defaults + {
            image: "${PADM_NET_IMAGE:?PADM_NET_IMAGE is required}",
            profiles: ["net-check"],
            command: ["idle"],
            restart: "no",
            network_mode: "host",
            cap_add: ["NET_ADMIN"],
            devices: [{source: "/dev/net/tun", target: "/dev/net/tun", permissions: "rwm"}],
            labels: labels("net-tun-check"),
            volumes: net_mounts("data/net/transparent"; "/var/lib/padm/net"; false),
            tmpfs: ["/run:rw,nosuid,nodev,size=16m", "/tmp:rw,noexec,nosuid,nodev,size=16m"]
          })
        else . end
    '
    fi
    composeFilter+='
      )
    '
    jq --argjson managedGeo "${managedGeo}" --arg securityOpt "${securityOpt}" --args "${composeFilter}" \
        "${tlsCores[@]}" <<<"${specJson}" >"${target}"
}

dockerGenerateCompatibleControlCompose() {
    local specFile=$1 actualFile=$2 directory=$3 expected
    expected=$(dockerGenerateCompose "${specFile}" /dev/stdout "${directory}" "${actualFile}") || return 1
    # release 标签沿用既有编辑规则；四代主控只接受各自完整的固定参数与挂载。
    jq -en --argjson expected "${expected}" --slurpfile actual "${actualFile}" '
      def source_legacy:
        .services.control.command = ["control", "--state", "/etc/padm/control/state.json",
          "--access-log", "/var/log/padm/control/auth.log",
          "--source-challenge", "/run/padm/control-source/challenge.json",
          "--source-receipt", "/var/log/padm/control/source.receipt"];
      def logged_legacy:
        .services.control.command = ["control", "--state", "/etc/padm/control/state.json",
          "--access-log", "/var/log/padm/control/auth.log"] |
        .services.control.volumes = .services.control.volumes[:2];
      def legacy:
        .services.control.command = ["control", "--state", "/etc/padm/control/state.json"] |
        .services.control.volumes = [.services.control.volumes[0]];
      def release_metadata($actual):
        .services |= with_entries(.key as $service |
          if (.value.labels | type) == "object" and
            ($actual.services[$service].labels | type) == "object" then
            .value.labels |= del(."io.padm.release") |
            if $actual.services[$service].labels | has("io.padm.release") then
              .value.labels["io.padm.release"] = $actual.services[$service].labels["io.padm.release"]
            else . end
          else . end);
      if ($actual | length) != 1 then error("invalid control compose")
      else ($expected | release_metadata($actual[0])) as $compatible |
        if $actual[0].services.control == $compatible.services.control then $compatible
          elif $compatible.services.control != null and
            $actual[0].services.control == ($compatible | source_legacy | .services.control)
          then $compatible | source_legacy
        elif $compatible.services.control != null and
          $actual[0].services.control == ($compatible | logged_legacy | .services.control)
        then $compatible | logged_legacy
        elif $compatible.services.control != null and
          $actual[0].services.control == ($compatible | legacy | .services.control)
        then $compatible | legacy
        else error("unmanaged control compose") end
      end
    '
}

dockerGenerateDeployment() {
    local specFile=$1 target=$2 bundlePath bundleVersion previous= wireguardPort=0
    local root
    bundlePath=$(dockerCurrentBundlePath) || return 1
    bundleVersion=$(<"${bundlePath}/${PADM_DOCKER_BUNDLE_REF}") || return 1
    root=$(dockerInstallRoot) || return 1
    if [[ -f "${root}/deployment.json" && ! -L "${root}/deployment.json" ]]; then
        previous=$(jq -r '.manifest.sha256 // empty' "${root}/deployment.json" 2>/dev/null || true)
    fi
    if jq -e 'any(.host_integrations[]; .type == "wireguard")' "${specFile}" >/dev/null; then
        wireguardPort=$(dockerWireGuardListenPort) || return 1
    fi
    jq -n --slurpfile request "${specFile}" --arg bundle "${bundleVersion}" \
        --arg previous "${previous}" --argjson wireguardPort "${wireguardPort}" '
      $request[0] as $r |
      def digest: capture("@(?<value>sha256:[a-f0-9]{64})$").value;
      def profiles:
        ([[$r.core.type, $r.core.secondary_type][] | select(. != null) | "core-\(.)"] +
        [if ($r.reality_stream != null and $r.reality_stream.host_website.network_mode != "host") or
          any($r.core.protocols[]; .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 or .id == 27 or .id == 29) then "nginx" else empty end] +
        [if $r.reality_stream.host_website.network_mode == "host" then "nginx-stream" else empty end] +
        [if $r.subscription.enabled then "subscription" else empty end] +
        [if $r.control != null then "control" else empty end] +
        [$r.host_integrations[].profile]);
      {
        schema_version: 1,
        mode: "docker",
        padm_version: $r.release.version,
        bundle_version: $bundle,
        manifest: {
          sha256: $r.release.manifest_sha256,
          signature_identity: $r.release.signature_identity
        },
        compose: {project: "padm-docker", profiles: profiles},
        core: ({type: $r.core.type, protocol_ids: ([$r.core.protocols[].id] | unique)} +
          if $r.schema_version == 3 then {secondary_type: $r.core.secondary_type} else {} end),
        listeners: (
          [
          $r.core.protocols[] |
          (if .id == 30 then "tcp", "udp" elif .id == 3 or .id == 31 then "udp" else "tcp" end) as $transport |
          ((if $r.reality_stream != null and
            (.listener_id == $r.reality_stream.listener_id or .listener_id == $r.reality_stream.website_listener_id)
           then {service:(if $r.reality_stream.host_website.network_mode == "host" then "nginx-stream" else "nginx" end),
             public_port:443, container_port:(if $r.reality_stream.host_website.network_mode == "host" then 443 else 15443 end)}
           else {
            service: (if .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 then "nginx" else (.core // $r.core.type) end),
            public_port: .public_port,
            container_port: (if .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 then
              ((.websocket // .httpupgrade // .grpc_tls // .xhttp_front).tls_port // 8443) else .public_port end)
           } end) + {
            transport: $transport,
            address_families: .address_families
          } + if $r.schema_version >= 2 then {listener_id: .listener_id} else {} end)
          ] + [$r.port_aliases[]? as $alias |
            $r.core.protocols[] | select(.listener_id == $alias.listener_id) |
            (if .id == 30 then "tcp", "udp" elif .id == 3 or .id == 31 then "udp" else "tcp" end) as $transport |
            (if $r.reality_stream != null and
              (.listener_id == $r.reality_stream.listener_id or .listener_id == $r.reality_stream.website_listener_id)
             then {service:"nginx",container_port:15443}
             elif .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32 then
               {service:"nginx",container_port:(.websocket // .httpupgrade // .grpc_tls // .xhttp_front).tls_port}
             else {service:(.core // $r.core.type),container_port:.public_port} end) +
            {listener_id:("alias-\($alias.public_port)-\($transport)"),target_listener_id:.listener_id,
             public_port:$alias.public_port,transport:$transport,address_families}
          ] + [if $r.relay.http != null then {
            listener_id: "relay-http", service: "xray",
            public_port: $r.relay.http.port, container_port: $r.relay.http.port,
            transport: "tcp", address_families: $r.relay.http.address_families
          } else empty end] + [
          $r.host_integrations[] |
          if .type == "wireguard" then {
            service: "net-wireguard", public_port: $wireguardPort,
            container_port: $wireguardPort, transport: "udp",
            address_families: ["ipv4", "ipv6"]
          } + if $r.schema_version >= 2 then {listener_id: "host-wireguard"} else {} end
          elif .type == "tproxy" or .type == "redirect" then
            .type as $kind |
            (if (.settings.family // "ipv4") == "dual" then ["ipv4", "ipv6"]
             else [(.settings.family // "ipv4")] end) as $families |
            ({service: $r.core.type, public_port: .settings.port,
              container_port: .settings.port, transport: "tcp", address_families: $families} +
              if $r.schema_version >= 2 then {listener_id: ("host-" + $kind + "-tcp")} else {} end),
            (if $kind == "tproxy" then {service: $r.core.type, public_port: .settings.port,
              container_port: .settings.port, transport: "udp", address_families: $families} +
              (if $r.schema_version >= 2 then {listener_id: "host-tproxy-udp"} else {} end)
             else empty end)
          else empty end
          ] + [if $r.control != null then {
            listener_id: "host-control", service: "control",
            public_port: $r.control.listen.port, container_port: $r.control.listen.port,
            transport: "tcp", address_families: ["ipv4"]
          } else empty end] + [if $r.tls.http01 == true then {
            listener_id: "host-acme-http", service: "nginx",
            public_port: 80, container_port: 8088,
            transport: "tcp", address_families: ["ipv4", "ipv6"]
          } else empty end]
        ),
        images: {
          xray: {index_digest: ($r.images.xray | digest)},
          "sing-box": {index_digest: ($r.images["sing-box"] | digest)},
          nginx: {index_digest: ($r.images.nginx | digest)},
          ops: {index_digest: ($r.images.ops | digest)},
          net: {index_digest: ($r.images.net | digest)}
        },
        formats: {compose: 1, config: 1, data: 1},
        previous_manifest_sha256: (if $previous == "" then null else $previous end),
        host_integrations: [$r.host_integrations[] | {
          type, profile, firewall_rules, devices, schedules, settings
        }]
      } + if $r.port_hopping != null then {port_hopping:$r.port_hopping} else {} end
    ' >"${target}"
}

dockerDeploymentFileValidate() {
    jq -e '
      def exact($keys): type == "object" and ((keys_unsorted | sort) == ($keys | sort));
      type == "object" and .schema_version == 1 and .mode == "docker" and
      .compose.project == "padm-docker" and
      (.compose.profiles | type == "array" and (unique | length) == length) and
      (.core.type == "xray" or .core.type == "sing-box") and
      (if .core.secondary_type != null then
        (.core.secondary_type == "xray" or .core.secondary_type == "sing-box") and
        .core.secondary_type != .core.type and .host_integrations == [] and
        (.compose.profiles | index("core-xray")) != null and
        (.compose.profiles | index("core-sing-box")) != null
       else true end) and
      (.core.protocol_ids | type == "array" and length >= 1 and (unique | length) == length) and
      (if has("port_hopping") then
        .core.type == "sing-box" and .core.secondary_type == null and
        (.core.protocol_ids == [3] or .core.protocol_ids == [31]) and .host_integrations == [] and
        (.port_hopping | exact(["listener_id","range_start","range_end","ipv4","ipv6"]) and
          (.range_start | type == "number" and floor == . and . >= 1) and
          (.range_end | type == "number" and floor == . and . <= 65535) and
          .range_start <= .range_end and
          (.ipv4 | type == "string") and (.ipv6 | type == "string")) and
        (. as $d | .listeners | length == 1 and
          .[0].listener_id == $d.port_hopping.listener_id and
          .[0].service == "sing-box" and .[0].transport == "udp" and
          (.[0].address_families | sort) == ["ipv4","ipv6"] and
          (.[0].public_port < $d.port_hopping.range_start or
           .[0].public_port > $d.port_hopping.range_end))
       else true end) and
      (.listeners | type == "array" and length >= 1 and
        all(.[]; (.public_port | type == "number" and floor == . and . >= 1 and . <= 65535) and
          (.container_port | type == "number" and floor == . and . >= 1 and . <= 65535) and
          (.transport == "tcp" or .transport == "udp")) and
        (if any(.[]; has("listener_id")) then
          ([.[] | [.listener_id, .transport]] | unique | length) == length and
          all(.[]; .listener_id | type == "string" and
            test("^(entry-[a-z0-9][a-z0-9-]{0,47}|vless-reality|vless-ws|alias-[1-9][0-9]{0,4}-(tcp|udp)|host-wireguard|host-tproxy-tcp|host-tproxy-udp|host-redirect-tcp|host-control|host-acme-http|relay-http)$"))
         else true end)) and
      (. as $deployment | all(.listeners[] | select(.listener_id // "" | startswith("alias-"));
        exact(["listener_id", "target_listener_id", "service", "public_port", "container_port", "transport", "address_families"]) and
        .listener_id == "alias-\(.public_port)-\(.transport)" and
        (.target_listener_id | type == "string" and
          test("^(entry-[a-z0-9][a-z0-9-]{0,47}|vless-reality|vless-ws)$")) and
        (. as $alias | any($deployment.listeners[];
          .listener_id == $alias.target_listener_id and .service == $alias.service and
          .container_port == $alias.container_port and .transport == $alias.transport and
          .address_families == $alias.address_families)))) and
      all(.listeners[] | select(.listener_id // "" | startswith("alias-") | not);
        has("target_listener_id") | not) and
      (. as $deployment | all(.listeners[] | select(.listener_id == "relay-http");
        exact(["listener_id", "service", "public_port", "container_port", "transport", "address_families"]) and
        .service == "xray" and
        (.service == $deployment.core.type or
          ($deployment.core.secondary_type != null and .service == $deployment.core.secondary_type)) and
        .public_port == .container_port and .transport == "tcp" and
        (.address_families | type == "array" and length >= 1 and length <= 2 and
          length == (unique | length) and all(.[]; . == "ipv4" or . == "ipv6")))) and
      all(.listeners[] | select(.listener_id == "host-acme-http");
        .service == "nginx" and .public_port == 80 and .container_port == 8088 and
        .transport == "tcp" and .address_families == ["ipv4", "ipv6"]) and
      (.images | keys | sort) == (["xray", "sing-box", "nginx", "ops", "net"] | sort) and
      all(.images[]; .index_digest | test("^sha256:[a-f0-9]{64}$")) and
      (.host_integrations | type == "array" and length <= 3 and
        ([.[].type] | unique | length) == length) and
      (. as $deployment | all(.host_integrations[];
        exact(["type", "profile", "firewall_rules", "devices", "schedules", "settings"]) and
        (.profile as $profile | ($deployment.compose.profiles | index($profile)) != null) and
        if .type == "wireguard" then
          .profile == "net-wireguard" and .firewall_rules == [] and .devices == ["wg-padm"] and
          (.settings.config_file == "wg-padm.conf" and .settings.interface == "wg-padm")
        elif .type == "fail2ban" then
          .profile == "net-fail2ban" and .firewall_rules == ["DOCKER-USER"] and .devices == []
        elif .type == "fail2ban-control" then
          .profile == "net-fail2ban-control" and .firewall_rules == ["INPUT"] and
          .devices == [] and .schedules == [] and
          (.settings | exact(["max_retry", "find_time", "ban_time"]) and
            (.max_retry | type == "number" and floor == . and . >= 1 and . <= 20) and
            (.find_time | type == "number" and floor == . and . >= 60 and . <= 86400) and
            (.ban_time | type == "number" and floor == . and . >= 60 and . <= 604800)) and
          any($deployment.host_integrations[]; .type == "wireguard") and
          ($deployment.compose.profiles | index("control")) != null and
          any($deployment.listeners[]; .listener_id == "host-control" and
            .service == "control" and .transport == "tcp" and .address_families == ["ipv4"])
        elif .type == "fail2ban-ssh" then
          .profile == "net-fail2ban-ssh" and .firewall_rules == ["INPUT"] and
          .devices == [] and .schedules == [] and
          all($deployment.host_integrations[]; .type != "fail2ban-control")
        elif .type == "tun" then
          .profile == "net-transparent" and .devices == ["/dev/net/tun"]
        elif .type == "tproxy" or .type == "redirect" then
          .profile == "net-transparent" and .firewall_rules == ["padm-" + .type] and .devices == []
        else false end))
    ' "$1" >/dev/null 2>&1 &&
        dockerSshFail2banSpecValidate "$1"
}

dockerTlsRuntimePermissions() {
    local directory=$1 unsafe
    local -a ownership=()
    [[ -e "${directory}" || -L "${directory}" ]] || return 0
    [[ -d "${directory}" && ! -L "${directory}" ]] &&
        unsafe=$(find "${directory}" -type l -print -quit) &&
        [[ -z "${unsafe}" ]] || return 1
    if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != "1" ]]; then
        # 私钥仅供实际运行的容器用户读取，不赋予整个容器组读取权限。
        ownership=(, '(' '(' ! -name '*.key' -exec chown "0:${PADM_DOCKER_CONTAINER_GID}" '{}' + ')'
            -o '(' -type f -name '*.key'
            -exec chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" '{}' + ')' ')')
    fi
    find "${directory}" \
        \( \( -type d -exec chmod 0750 {} + \) -o \
            \( -type f ! -name '*.key' -exec chmod 0640 {} + \) -o \
            \( -type f -name '*.key' -exec chmod 0600 {} + \) \) \
        "${ownership[@]}" || return 1
}

dockerAcmeRuntimePermissions() {
    local directory=$1
    [[ -e "${directory}" || -L "${directory}" ]] || return 0
    dockerSiteTreeValidate "${directory}" || return 1
    # 账户、域名私钥和续期配置全部私密，不能沿用业务文件的组可读权限。
    find "${directory}" \
        \( -type d -exec chmod u=rwx,g=rx,o=,a-s {} + \) -o \
        \( -type f -exec chmod 0600 {} + \) || return 1
    [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 ]] ||
        chown -R "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${directory}" || return 1
}

dockerPrepareCandidatePermissions() {
    local candidate=$1 directory privateFile
    local -a privateFiles=()
    [[ -d "${candidate}" && ! -L "${candidate}" &&
        -z "$(find "${candidate}" -type l -print -quit)" ]] || {
        dockerError '候选权限准备拒绝符号链接'
        return 1
    }
    for directory in logs/control data/control-source; do
        if [[ -e "${candidate}/${directory}" || -L "${candidate}/${directory}" ]]; then
            [[ -d "${candidate}/${directory}" &&
                -z "$(find "${candidate}/${directory}" -mindepth 1 -print -quit)" ]] || return 1
        fi
    done
    dockerSiteTreeValidate "${candidate}/data/static" &&
        dockerAcmeRuntimePermissions "${candidate}/data/acme" || return 1
    if jq -e '.tls.http01 == true' "${candidate}/config/spec.json" >/dev/null 2>&1; then
        [[ -d "${candidate}/data/acme-webroot" && ! -L "${candidate}/data/acme-webroot" ]] || return 1
        chmod 0750 "${candidate}/data/acme-webroot" || return 1
        [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == "1" ]] ||
            chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${candidate}/data/acme-webroot" || return 1
        dockerAcmeWebrootTreeValidate "${candidate}" "${candidate}/data/acme-webroot" true || return 1
    fi
    if [[ -e "${candidate}/config/spec.json" || -L "${candidate}/config/spec.json" ]]; then
        [[ -f "${candidate}/config/spec.json" && ! -L "${candidate}/config/spec.json" ]] || return 1
        chmod 0600 "${candidate}/config/spec.json" || return 1
    fi
    # 透明网络锁和归属登记由运行时校验，通用权限准备不得改写或修复其证据。
    find "${candidate}/config" "${candidate}/data" "${candidate}/logs" \
        \( -path "${candidate}/data/acme" -o -path "${candidate}/data/net/transparent" \) -prune -o \
        \( -type d -exec chmod 0750 {} + \) -o \
        \( -type f ! -path "${candidate}/config/spec.json" ! -name share-groups.json ! -name users.base \
            -exec chmod 0640 {} + \) || return 1
    find "${candidate}/secrets" \( -type d -exec chmod 0750 {} + \) -o \
        \( -type f -exec chmod 0640 {} + \) || return 1
    if [[ -d "${candidate}/data/net/ssh-collector" ]]; then
        chmod 0700 "${candidate}/data/net/ssh-collector" || return 1
    fi
    chmod 0640 "${candidate}/deployment.json" "${candidate}/compose.json" \
        "${candidate}/images.env" "${candidate}/images.runtime.env" || return 1
    if [[ -f "${candidate}/secrets/net/wireguard/wg-padm.conf" ]]; then
        chmod 0600 "${candidate}/secrets/net/wireguard/wg-padm.conf" || return 1
    fi
    if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != "1" ]]; then
        find "${candidate}/config" ! -path "${candidate}/config/spec.json" ! -name share-groups.json ! -name users.base \
            -exec chown "0:${PADM_DOCKER_CONTAINER_GID}" {} + || return 1
        chown -R "0:${PADM_DOCKER_CONTAINER_GID}" "${candidate}/data/subscription" "${candidate}/data/static" \
            "${candidate}/logs" "${candidate}/secrets" || return 1
        if [[ -d "${candidate}/data/control-source" ]]; then
            chown "0:${PADM_DOCKER_CONTAINER_GID}" "${candidate}/data/control-source" || return 1
        fi
        chown -R "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" \
            "${candidate}/data/xray" "${candidate}/data/sing-box" \
            "${candidate}/logs/nginx" || return 1
    fi
    # 完整输入含停用账号凭据，只允许宿主 root 读取，不交给容器组。
    for privateFile in config/spec.json config/share-groups.json config/xray/users.base config/sing-box/users.base; do
        [[ -e "${candidate}/${privateFile}" || -L "${candidate}/${privateFile}" ]] || continue
        [[ -f "${candidate}/${privateFile}" && ! -L "${candidate}/${privateFile}" ]] || return 1
        privateFiles+=("${candidate}/${privateFile}")
    done
    if ((${#privateFiles[@]} > 0)); then
        chmod 0600 "${privateFiles[@]}" || return 1
        [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == "1" ]] ||
            chown 0:0 "${privateFiles[@]}" || return 1
    fi
    if [[ -n "${DOCKER_WIREGUARD_INPUT:-}" ]]; then
        chmod 0700 "${candidate}/secrets/net/wireguard" &&
            chmod 0600 "${candidate}/secrets/net/wireguard/"{identity.json,private.key,wg-padm.conf} || return 1
        [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == "1" ]] ||
            chown -R 0:0 "${candidate}/secrets/net/wireguard" || return 1
        dockerWireGuardMigrationDirectoryCheck "${candidate}/secrets/net/wireguard" || return 1
    fi
    dockerTlsRuntimePermissions "${candidate}/secrets/tls"
}

dockerGenerateCandidate() {
    local specFile=$1 candidate=$2 tlsSource=${3:-} acmeSource=${4:-} businessSource=${5:-} siteSource=${6:-} siteTemplate=${7:-} sharesSource=${8:-} siteTitle=${9:-} root core token
    local metadata http01 subscriptionEnabled coreTypes integrationTypes realityStream hostStream
    local -a cores=()
    root=$(dockerInstallRoot) || return 1
    local previous=
    if jq -e 'has("control")' "${specFile}" >/dev/null &&
        [[ -e "${root}/config/spec.json" || -L "${root}/config/spec.json" ]]; then
        dockerControlStateCheck "${root}" || return 1
        previous="${root}/config/spec.json"
    fi
    dockerControlPrepareCandidate "${specFile}" "${candidate}" "${previous}" || return 1
    specFile="${candidate}/config/spec.json"
    metadata=$(jq -r '
      . as $spec |
      ([.core.type, .core.secondary_type] | map(select(. != null))) as $cores |
      if all($cores[]; . == "xray" or . == "sing-box") then $spec
      else error("候选核心类型无效") end |
      [
      (.tls.http01 == true), (.subscription.enabled == true), .subscription.token,
      ($cores | join(",")),
      ([.host_integrations[].type] | join(",")),
      (.reality_stream != null), (.reality_stream.host_website.network_mode == "host")
    ] | map(tostring) |
      if any(.[]; contains("|") or contains("\n") or contains("\r")) then
        error("候选元数据包含非法分隔符")
      else join("|") end' "${specFile}") || return 1
    IFS='|' read -r http01 subscriptionEnabled token coreTypes integrationTypes realityStream hostStream <<<"${metadata}"
    IFS=',' read -r -a cores <<<"${coreTypes}"
    if [[ "${http01}" == true ]]; then
        mkdir -p -- "${candidate}/data/acme-webroot" || return 1
    fi
    for core in "${cores[@]}"; do
        case "${core}" in
        xray) dockerGenerateXrayConfig "${specFile}" "${candidate}/config/xray/config.json" || return 1 ;;
        sing-box) dockerGenerateSingBoxConfig "${specFile}" "${candidate}/config/sing-box/config.json" || return 1 ;;
        *) return 1 ;;
        esac
    done
    [[ ",${integrationTypes}," != *,wireguard,* ]] ||
        dockerStageHostIntegrationFiles "${specFile}" "${candidate}" || return 1
    [[ ",${integrationTypes}," != *,fail2ban,* ]] ||
        dockerGenerateFail2banConfig "${specFile}" "${candidate}" || return 1
    [[ ",${integrationTypes}," != *,fail2ban-control,* ]] ||
        dockerGenerateControlFail2banConfig "${specFile}" "${candidate}" || return 1
    [[ ",${integrationTypes}," != *,fail2ban-ssh,* ]] ||
        dockerGenerateSshFail2banConfig "${specFile}" "${candidate}" || return 1
    dockerStageTlsFiles "${specFile}" "${candidate}" "${tlsSource}" || return 1
    [[ -z "${acmeSource}" || ( -d "${acmeSource}" && ! -L "${acmeSource}" ) ]] || return 1
    [[ -n "${acmeSource}" ]] || acmeSource="${root}/data/acme"
    if [[ -e "${acmeSource}" || -L "${acmeSource}" ]]; then
        dockerManagedPathIsSafe "${root}" "${acmeSource}" &&
            [[ -d "${acmeSource}" && ! -L "${acmeSource}" ]] &&
            [[ -z "$(find "${acmeSource}" -type l -print -quit)" ]] || return 1
        cp -a -- "${acmeSource}/." "${candidate}/data/acme/" || return 1
    fi
    dockerStageSiteFiles "${specFile}" "${candidate}" "${siteSource}" "${siteTemplate}" "${siteTitle}" || return 1
    dockerGenerateNginxConfig "${specFile}" "${candidate}/config/nginx/default.conf" || return 1
    [[ "${realityStream}" != true ]] ||
        dockerGenerateRealityStreamConfig "${specFile}" "${candidate}/config/nginx/stream/reality.conf" || return 1
    [[ "${hostStream}" != true ]] ||
        dockerGenerateRealityStreamMain "${specFile}" "${candidate}/config/nginx/stream/host-main" || return 1
    if [[ "${subscriptionEnabled}" == true ]]; then
        dockerGenerateSubscription "${specFile}" "${candidate}/data/subscription/${token}" || return 1
    fi
    if [[ -n "${businessSource}" ]]; then
        sharesSource="${candidate}/business-shares.json"
        jq '.shares' "${businessSource}" >"${sharesSource}" &&
            chmod 0600 "${sharesSource}" || return 1
    fi
    dockerSubscriptionPrepareCandidate "${specFile}" "${candidate}" "${sharesSource}" || return 1
    dockerGeoPrepareCandidate "${root}" "${candidate}" || return 1
    : >"${candidate}/images.env"
    : >"${candidate}/images.runtime.env"
    dockerGenerateImagesEnv "${specFile}" "${candidate}/images.env" "${candidate}" || return 1
    dockerGenerateImagesEnv "${specFile}" "${candidate}/images.runtime.env" "${root}" || return 1
    # 仅更新订阅或同步账号时不要因安全选项的等价拼写重建在线容器。
    local composeReference=
    if [[ "${DOCKER_CONTROL_SYNC_TRANSACTION:-0}" == 1 || -n "${xhttpAction:-}${cdnAction:-}" ]]; then
        composeReference="${root}/compose.json"
    fi
    dockerGenerateCompose "${specFile}" "${candidate}/compose.json" "${candidate}" "${composeReference}" || return 1
    dockerGenerateDeployment "${specFile}" "${candidate}/deployment.json" || return 1
    if [[ -n "${businessSource}" ]]; then
        dockerBusinessPrepareCandidate "${businessSource}" "${candidate}" || return 1
    else
        dockerTrafficPrepareCandidate "${candidate}" || return 1
    fi
    dockerPrepareCandidatePermissions "${candidate}"
}

dockerCandidateCompose() (
    local candidate=$1 composeFile="${1}/compose.json" checkFile
    local -a extraFiles=()
    shift
    while [[ "${1:-}" == --file ]]; do
        [[ $# -ge 2 ]] || return 1
        extraFiles+=(--file "$2")
        shift 2
    done
    # 候选只使用已验证的 env-file，宿主导出变量不能覆盖镜像和挂载根。
    unset PADM_DOCKER_ROOT PADM_NET_ROOT PADM_XRAY_IMAGE PADM_SINGBOX_IMAGE \
        PADM_NGINX_IMAGE PADM_OPS_IMAGE PADM_NET_IMAGE
    case "${1:-}" in
    run|up)
        if jq -e '.networks.ipv6 != null' "${candidate}/compose.json" >/dev/null; then
            dockerIPv6NetworkManage check "${DOCKER_ASSESS_PROJECT:-${PADM_DOCKER_PROJECT}}" || return 1
        fi
        ;;
    esac
    if [[ "${1:-}" == run ]]; then
        # Configuration checks must not create a bridge in an active TUN owner's interface baseline.
        checkFile=$(mktemp "${candidate}/.compose-check.XXXXXX") || return 1
        trap 'rm -f -- "${checkFile}"' EXIT
        jq '.services |= with_entries(.value |=
          if (.network_mode // "bridge") == "bridge"
          then .network_mode = "none" | del(.networks) else . end)' \
            "${composeFile}" >"${checkFile}" || return 1
        composeFile=${checkFile}
    fi
    docker compose --project-name "${DOCKER_ASSESS_PROJECT:-${PADM_DOCKER_PROJECT}}" \
        --project-directory "${candidate}" --env-file "${candidate}/images.env" \
        --file "${composeFile}" "${extraFiles[@]}" --profile '*' "$@" </dev/null
)

dockerCurrentOwnsHostIntegration() {
    local type=$1 root
    root=$(dockerInstallRoot) || return 1
    [[ -f "${root}/deployment.json" && ! -L "${root}/deployment.json" ]] || return 1
    jq -e --arg type "${type}" 'any(.host_integrations[]?; .type == $type)' \
        "${root}/deployment.json" >/dev/null 2>&1
}

dockerFail2banRuntimeAudit() {
    local container=$1 scope=${2:-ws}
    [[ "${container}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
    case "${scope}" in ws|control|ssh) ;; *) return 1 ;; esac
    # 只通过 Fail2ban 原生只读协议核验已加载动作，不调用任何动作方法。
    docker exec -i "${container}" python3 - "${scope}" <<'PY'
import re
import sys

from fail2ban.client.configurator import Configurator
from fail2ban.client.csocket import CSocket
from fail2ban.server.action import CommandAction
from fail2ban.server.server import Server

JAIL, ACTION = {
    "ws": ("padm-nginx", "padm-docker-user"),
    "control": ("padm-control", "padm-control-input"),
    "ssh": ("padm-sshd", "padm-ssh-input"),
}[sys.argv[1]]


def fail():
    raise SystemExit(1)


try:
    config = Configurator()
    config.setBaseDir("/etc/fail2ban")
    config.readAll()
    if not config.getOptions(JAIL, ignoreWrong=False):
        fail()
    config.convertToProtocol(allow_no_files=False)
    stream = config.getConfigStream()

    configured_actions = []
    expected_action = CommandAction(None, ACTION)
    for command in stream:
        if len(command) == 3 and command[:2] == ["set", "allowipv6"]:
            Server.setIPv6IsAllowed(command[2])
        if len(command) >= 4 and command[:3] == ["set", JAIL, "addaction"]:
            if command != ["set", JAIL, "addaction", ACTION]:
                fail()
            configured_actions.append(command[3])
        if len(command) == 6 and command[:4] == ["set", JAIL, "action", ACTION]:
            setattr(expected_action, command[4], command[5])
        if len(command) == 5 and command[:3] == ["multi-set", JAIL, "action"] and command[3] == ACTION:
            for item in command[4]:
                if not isinstance(item, (list, tuple)) or len(item) != 2:
                    fail()
                setattr(expected_action, item[0], item[1])
    if configured_actions != [ACTION]:
        fail()
    expected = dict(expected_action._properties)
    expected_action._hasCondSection
    expected_action._families
    expected_action._startOnDemand
    derived = {
        "__hasCondSection": expected_action._properties["__hasCondSection"],
        "__families": expected_action._properties["__families"],
        "actionstart_on_demand": expected_action._properties["actionstart_on_demand"],
    }

    socket = CSocket("/run/fail2ban/fail2ban.sock", timeout=5)

    def get(command):
        response = socket.send(command)
        if not isinstance(response, (list, tuple)) or len(response) != 2 or response[0] != 0:
            fail()
        return response[1]

    loaded_actions = get(["get", JAIL, "actions"])
    if loaded_actions != [ACTION]:
        fail()
    loaded_class = get(["get", JAIL, "action", ACTION, "__class__"])
    if loaded_class is not CommandAction:
        fail()
    properties = get(["get", JAIL, "actionproperties", ACTION])
    if not isinstance(properties, list) or set(properties) != set(expected):
        fail()
    loaded_values = get(["get", JAIL, "action", ACTION, "_properties"])
    if not isinstance(loaded_values, dict) or set(loaded_values) - set(expected) - set(derived):
        fail()
    for name, value in derived.items():
        if name in loaded_values and loaded_values[name] != value:
            fail()
    for name, value in expected.items():
        # banEpoch 仅记录动作重建轮次，不参与命令正文或参数插值。
        if name == "banEpoch":
            continue
        if name not in loaded_values:
            fail()
        cached = loaded_values[name]
        if isinstance(value, re.Pattern):
            if not isinstance(cached, re.Pattern) or (cached.pattern, cached.flags) != (value.pattern, value.flags):
                fail()
        elif cached != value:
            fail()
        actual = get(["get", JAIL, "action", ACTION, name])
        if isinstance(value, re.Pattern):
            if not isinstance(actual, re.Pattern) or (actual.pattern, actual.flags) != (value.pattern, value.flags):
                fail()
        elif actual != value:
            fail()
    socket.close()
except Exception:
    raise SystemExit(1)
PY
}

dockerFail2banAddressIsValid() (
    local address=$1 ipv4=$1 converted
    local -a octets=()
    # 隔离原生运行时的初始化变量，仅复用已有地址校验。
    # shellcheck source=/dev/null
    source "${DOCKER_BUNDLE_SOURCE_ROOT}/shell/core/runtime.sh" || return 1
    if [[ "${address}" == *.* ]]; then
        ipv4=${address##*:}
        [[ "${ipv4}" =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] &&
            padmIsValidHostName "${ipv4}" || return 1
        [[ "${address}" == *:* ]] || return 0
        IFS=. read -r -a octets <<<"${ipv4}"
        printf -v converted '%x:%x' \
            "$((10#${octets[0]} * 256 + 10#${octets[1]}))" \
            "$((10#${octets[2]} * 256 + 10#${octets[3]}))"
        address="${address%:*}:${converted}"
    fi
    padmIsValidIPv6Address "${address}"
)

dockerFail2banSourceAddress() (
    local address=$1 normalized first
    # 只接受能指向独立客户端的原生地址，不把映射地址或特殊范围用于封禁见证。
    # shellcheck source=/dev/null
    source "${DOCKER_BUNDLE_SOURCE_ROOT}/shell/core/runtime.sh" || return 1
    if [[ "${address}" == *:* ]]; then
        normalized=$(padmNormalizeIPv6Address "${address}") || return 1
        [[ "${normalized}" != 0000:0000:0000:0000:0000:0000:0000:0000 &&
            "${normalized}" != 0000:0000:0000:0000:0000:0000:0000:0001 &&
            "${normalized}" != 0000:0000:0000:0000:0000:ffff:* &&
            "${normalized}" != ff* ]] || return 1
        printf '%s\n' "${normalized}"
    else
        [[ "${address}" =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] &&
            padmIsValidHostName "${address}" || return 1
        first=${address%%.*}
        [[ "${first}" != 0 && "${first}" != 127 && "${first}" -lt 224 ]] || return 1
        printf '%s\n' "${address}"
    fi
)

dockerPortHoppingAddressesValidate() {
    python3 - "$@" <<'PY'
import ipaddress
import sys

if len(sys.argv) != 3:
    raise SystemExit("跳跃配置需要原生双族地址")
for raw, version in zip(sys.argv[1:], (4, 6)):
    address = ipaddress.ip_address(raw)
    if (address.version != version or str(address) != raw or "%" in raw or
            address.is_unspecified or address.is_multicast or address.is_loopback or
            address.is_link_local or getattr(address, "ipv4_mapped", None) is not None):
        raise SystemExit("跳跃配置需要规范原生双族地址")
PY
}

dockerPortHoppingTargetWitness() {
    dockerPortHoppingTargetInspect snapshot "$@"
}

dockerPortHoppingTargetStartupWitness() {
    dockerPortHoppingTargetInspect startup "$@"
}

dockerPortHoppingTargetSnapshot() {
    local mode=${1:-} owner=${2:-} domain=${3:-} started=${4:-} expected=${5:-} root
    case "${mode}:$#" in lock:2|files:4|start:5) ;; *) return 1 ;; esac
    [[ "${mode}" == files || "${owner}" =~ ^[1-9][0-9]*$ ]] || return 1
    root=$(dockerInstallRoot) || return 1
    if [[ "${mode}" != files ]]; then
        [[ "${DOCKER_DEPLOYMENT_LOCK_DIR:-}" == "${root}/locks/deployment.lock" ]] || return 1
        dockerRequireCommand python3 || return 1
    fi
    python3 - "${mode}" "${root}" "${owner}" "${domain}" "${started}" "${expected}" <<'PY'
import json
from pathlib import Path, PurePosixPath
import stat
import sys


def lock_snapshot(root, owner):
    import os

    if (root != str(PurePosixPath(root)) or PurePosixPath(root).anchor != "/" or
            root == "/"):
        raise SystemExit("部署锁根路径必须规范且不能为 /")
    parts = PurePosixPath(root).parts[1:]
    if any(part in (".", "..") for part in parts):
        raise SystemExit("部署锁根路径不能含相对路径")
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
    held = []

    def identity(metadata):
        return [metadata.st_dev, metadata.st_ino, metadata.st_mode,
                metadata.st_uid, metadata.st_gid]

    def pid_identity(metadata):
        return [*identity(metadata), metadata.st_nlink, metadata.st_size,
                metadata.st_mtime_ns, metadata.st_ctime_ns]

    def snapshot():
        rows = []
        descriptor = os.open("/", flags)
        held.append(descriptor)
        rows.append(["/", *identity(os.fstat(descriptor))])
        path = ""
        for part in [*parts, "locks", "deployment.lock"]:
            descriptor = os.open(part, flags, dir_fd=descriptor)
            held.append(descriptor)
            path += "/" + part
            metadata = os.fstat(descriptor)
            if path in (root, root + "/locks", root + "/locks/deployment.lock"):
                if metadata.st_uid != os.geteuid() or stat.S_IMODE(metadata.st_mode) != 0o750:
                    raise SystemExit("部署锁受管目录 owner 或权限无效")
            rows.append([path, *identity(metadata)])
        pid = os.open("pid", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC,
                      dir_fd=descriptor)
        held.append(pid)
        metadata = os.fstat(pid)
        if (not stat.S_ISREG(metadata.st_mode) or metadata.st_nlink != 1 or
                metadata.st_uid != os.geteuid() or stat.S_IMODE(metadata.st_mode) != 0o640):
            raise SystemExit("部署锁 pid 必须是当前 owner 的单链接普通文件")
        expected_pid = (owner + "\n").encode("ascii")
        if metadata.st_size != len(expected_pid) or os.read(pid, len(expected_pid) + 1) != expected_pid:
            raise SystemExit("部署锁不属于当前 Bash 进程")
        if pid_identity(metadata) != pid_identity(os.fstat(pid)):
            raise SystemExit("读取部署锁 pid 时文件发生变化")
        rows.append([root + "/locks/deployment.lock/pid", *pid_identity(metadata), owner])
        return rows

    try:
        before = snapshot()
        if snapshot() != before:
            raise SystemExit("读取部署锁时路径身份发生变化")
        return json.dumps(before, separators=(",", ":"))
    except OSError as error:
        raise SystemExit("部署锁路径读取失败: " + str(error))
    finally:
        for descriptor in reversed(held):
            os.close(descriptor)


def file_snapshot(root, domain, started):
    import hashlib

    root = Path(root)
    started_ns = None
    if started:
        import calendar
        import datetime
        import re

        match = re.fullmatch(r"(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,9}))?Z",
                             started)
        if not match:
            raise SystemExit("目标启动时间格式无效")
        try:
            timestamp = datetime.datetime(*map(int, match.groups()[:6]))
        except ValueError:
            raise SystemExit("目标启动时间日期无效")
        started_ns = (calendar.timegm(timestamp.timetuple()) * 1_000_000_000 +
                      int((match[7] or "").ljust(9, "0")))
    if not domain or "/" in domain or domain in (".", ".."):
        raise SystemExit("TLS 域名路径无效")
    files = ["config/spec.json", "deployment.json", "images.env", "compose.json",
             "config/sing-box/users.base", "config/sing-box/config.json",
             "data/traffic/state.json", "secrets/tls/" + domain + ".crt",
             "secrets/tls/" + domain + ".key"]
    dirs = ["", "config", "config/sing-box", "secrets", "secrets/tls",
            "data", "data/sing-box", "data/traffic", "data/static"]
    startup_files = ["config/sing-box/config.json", "secrets/tls/" + domain + ".crt",
                     "secrets/tls/" + domain + ".key"]
    rows = []
    for parent in root.parents:
        metadata = parent.lstat()
        if parent.is_symlink():
            raise SystemExit("受管根目录祖先不能含符号链接")
        rows.append(["@ancestor:" + str(parent), metadata.st_dev, metadata.st_ino,
                     metadata.st_mode, metadata.st_uid, metadata.st_gid])
    for name in [*dirs, *files]:
        path = root / name
        for parent in [path, *path.parents]:
            if parent.is_symlink():
                raise SystemExit("目标路径不能含符号链接")
        try:
            metadata = path.lstat()
        except FileNotFoundError:
            if name in ("data/traffic/state.json", "data/traffic", "data/static"):
                rows.append([name, None])
                continue
            raise SystemExit("目标快照缺少受管文件或目录")
        row = [name, metadata.st_dev, metadata.st_ino, metadata.st_mode,
               metadata.st_uid, metadata.st_gid]
        if name in files:
            if not stat.S_ISREG(metadata.st_mode):
                raise SystemExit("目标配置与 TLS 必须是普通文件")
            if (started_ns is not None and name in startup_files and
                    max(metadata.st_mtime_ns, metadata.st_ctime_ns) > started_ns):
                raise SystemExit("目标启动后核心配置或 TLS 发生改动")
            row += [metadata.st_nlink, metadata.st_size, metadata.st_mtime_ns, metadata.st_ctime_ns,
                    hashlib.sha256(path.read_bytes()).hexdigest()]
        elif not stat.S_ISDIR(metadata.st_mode):
            raise SystemExit("目标受管路径必须是目录")
        rows.append(row)
    config = root / "config/sing-box"
    for path in sorted(config.rglob("*")):
        metadata = path.lstat()
        if not (stat.S_ISREG(metadata.st_mode) or stat.S_ISDIR(metadata.st_mode)):
            raise SystemExit("核心配置不能含特殊文件或符号链接")
        if path.suffix == ".json" and path != config / "config.json":
            raise SystemExit("核心配置含额外 JSON")
        rows.append([str(path.relative_to(root)), metadata.st_dev, metadata.st_ino,
                     metadata.st_mode, metadata.st_uid, metadata.st_gid])
    return rows


mode, root, owner, domain, started, expected = sys.argv[1:]
if mode in ("lock", "start"):
    current = lock_snapshot(root, owner)
    print(current, flush=True)
    if mode == "start" and current != expected:
        raise SystemExit(1)
if mode in ("files", "start"):
    print(json.dumps(file_snapshot(root, domain, started), separators=(",", ":")))
PY
}

dockerPortHoppingTargetLockSnapshot() {
    [[ "$#" -eq 1 ]] || return 1
    dockerPortHoppingTargetSnapshot lock "$1"
}

dockerPortHoppingTargetLockedWitness() {
    local owner=${BASHPID:-$$} before after witness
    [[ "$#" -eq 3 ]] || return 1
    before=$(dockerPortHoppingTargetLockSnapshot "${owner}") &&
        witness=$(dockerPortHoppingTargetStartupWitness "$@") &&
        after=$(dockerPortHoppingTargetLockSnapshot "${owner}") &&
        [[ "${after}" == "${before}" ]] || return 1
    # 锁快照仅在本次调用内使用；后续启停事务须在每个写入节点继续复验。
    printf '%s\n' "${witness}"
}

dockerPortHoppingTargetFileSnapshot() {
    [[ "$#" -eq 2 ]] || return 1
    dockerPortHoppingTargetSnapshot files '' "$1" "$2"
}

dockerPortHoppingTargetInspect() (
    local mode=${1:-} listener=${2:-} ipv4=${3:-} ipv6=${4:-} stage=${5:-} root spec entry domain before after
    local baseline actualBase state rendered count expectedCompose expectedEnv image ids container imageInfo
    local networks networkInfo hostAddresses fixed previous= round sourcePath startedAt=
    local checkpoint=arguments
    local -a networkIds=()
    local entryFilter='
      . as $s | [.core.protocols[] | select(.listener_id == $listener)] |
      if $s.schema_version == 3 and length == 1 and (.[0].id == 3 or .[0].id == 31) and
        (.[0].core // $s.core.type) == "sing-box" and
        (.[0].address_families | sort) == ["ipv4","ipv6"] and
        all($s.host_integrations[]; .type != "tun" and .type != "tproxy" and .type != "redirect")
      then .[0] | {port:.public_port,protocol_id:.id,
        domain:(if .id == 3 then .hy2.domain else .tuic.domain end),
        type:(if .id == 3 then "hysteria2" else "tuic" end)}
      else error("目标见证仅支持受管双族 Hy2/TUIC bridge 入口") end'
    trap 'status=$?; [[ "${status}" == 0 || "${mode}" != start-* ]] ||
        dockerError "目标启动见证检查失败: ${checkpoint}"; exit "${status}"' EXIT
    case "${mode}:$#" in snapshot:4|startup:4|start-before:5|start-after:5) ;; *) return 1 ;; esac
    dockerHostPreflight && dockerRequireCommand python3 && dockerRequireCommand ip || return 1
    root=$(dockerInstallRoot) || return 1
    spec="${root}/config/spec.json"
    dockerTrafficSafePath "${root}" "${spec}" && [[ -f "${spec}" ]] || return 1
    if [[ -n "${stage}" ]]; then
        dockerTrafficSafePath "${root}" "${stage}" && [[ -d "${stage}" && -O "${stage}" ]] &&
            jq -e '.core.type == "sing-box" and .core.secondary_type == null and
              (.core.protocols | length) == 1 and
              (.host_integrations | length) == 0' "${spec}" >/dev/null &&
            jq -e '(.services | del(.acme) | keys) == ["sing-box"] and
              .services.acme.profiles == ["acme"]' "${root}/compose.json" >/dev/null || {
                dockerError '启动事务只支持无宿主集成的单 sing-box 单 Hy2/TUIC 入口部署'
                return 1
            }
    fi
    entry=$(jq -ec --arg listener "${listener}" "${entryFilter}" "${spec}") || return 1
    domain=$(jq -er '.domain' <<<"${entry}") || return 1
    before=$(dockerPortHoppingTargetFileSnapshot "${domain}" "") || return 1
    checkpoint=deployment
    dockerManagedSpecMatchesDeployment "${spec}" "${root}/deployment.json" "${root}/images.env" &&
        dockerDeploymentFileValidate "${root}/deployment.json" || return 1
    [[ "$(jq -c --arg listener "${listener}" "${entryFilter}" "${spec}")" == "${entry}" ]] || return 1
    expectedCompose=$(dockerGenerateCompose "${spec}" /dev/stdout "${root}") &&
        expectedEnv=$(dockerGenerateImagesEnv "${spec}" /dev/stdout "${root}") &&
        jq -es --argjson expected "${expectedCompose}" 'length == 1 and .[0] == $expected' \
            "${root}/compose.json" >/dev/null &&
        [[ "$(LC_ALL=C sort "${root}/images.env")" == "$(LC_ALL=C sort <<<"${expectedEnv}")" ]] || return 1
    jq -e '.services["sing-box"].network_mode == null' "${root}/compose.json" >/dev/null || return 1
    checkpoint=accounts
    while IFS= read -r sourcePath; do
        sourcePath=${sourcePath/'${PADM_DOCKER_ROOT}'/${root}}
        dockerTrafficSafePath "${root}" "${sourcePath}" && [[ -d "${sourcePath}" ]] || return 1
    done < <(jq -r '.services["sing-box"].volumes[].source' "${root}/compose.json")
    actualBase=$(cat -- "${root}/config/sing-box/users.base") || return 1
    if [[ "${mode}" == start-after ]]; then
        baseline=$(cat -- "${stage}/users.base.expected") &&
            rendered=$(cat -- "${stage}/config.safe.expected") || return 1
    else
        baseline=$(dockerGenerateSingBoxConfig "${spec}" /dev/stdout) &&
            state=$(dockerTrafficReadState) &&
            rendered=$(dockerTrafficRender sing-box /dev/stdin "${state}" <<<"${actualBase}") || return 1
    fi
    jq -es --slurpfile expected <(printf '%s\n' "${baseline}") --slurpfile spec "${spec}" --arg mode "${mode}" \
            "${PADM_DOCKER_SING_BOX_COMPAT_JQ}"'
              def comparable:
                if $mode == "start-after" then . else normalize_sing_box($spec[0]; false; false) end;
              length == 1 and ($expected | length) == 1 and
                (.[0] | comparable) == ($expected[0] | comparable)
            ' <<<"${actualBase}" >/dev/null &&
        jq -es --slurpfile expected <(printf '%s\n' "${rendered}") \
            'length == 1 and ($expected | length) == 1 and .[0] == $expected[0]' \
            "${root}/config/sing-box/config.json" >/dev/null || return 1
    count=$(jq -er --arg listener "${listener}" --argjson entry "${entry}" '
      [.inbounds[] | select(.tag == $listener)] |
      if length == 1 and .[0].type == $entry.type and .[0].listen == "::" and
        .[0].listen_port == $entry.port and (.[0].users | type == "array" and length > 0)
      then .[0].users | length else error("目标 Hy2/TUIC 没有启用账号") end
    ' <<<"${rendered}") &&
        image=$(jq -er '.images["sing-box"]' "${spec}") || return 1
    for round in 1 2; do
        checkpoint=runtime
        hostAddresses=$(ip -j address show) || return 1
        python3 - "${ipv4}" "${ipv6}" "${hostAddresses}" <<'PY' || return 1
import ipaddress
import json
import sys

host = json.loads(sys.argv[3])
if not isinstance(host, list):
    raise SystemExit("主机地址查询无效")
local = set()
for interface in host:
    for item in interface["addr_info"]:
        if item["family"] not in ("inet", "inet6"):
            raise SystemExit("主机地址族无效")
        local.add(str(ipaddress.ip_address(item["local"])))
for raw, version in zip(sys.argv[1:3], (4, 6)):
    address = ipaddress.ip_address(raw)
    if (address.version != version or str(address) != raw or "%" in raw or
            address.is_unspecified or address.is_multicast or address.is_loopback or
            address.is_link_local or getattr(address, "ipv4_mapped", None) is not None or
            raw not in local):
        raise SystemExit("目标地址必须是本机规范原生双族地址")
PY
        ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
            --filter label=com.docker.compose.service=sing-box --filter label=com.docker.compose.oneoff=False) ||
            return 1
        [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
        container=$(docker container inspect "${ids}") &&
            imageInfo=$(docker image inspect "${image}") || return 1
        jq -e --arg root "${root}" --arg image "${image}" --arg id "${ids}" \
            --argjson imageInfo "${imageInfo}" --slurpfile spec "${spec}" \
            --slurpfile compose "${root}/compose.json" '
          def bindings:
            map(capture("^(?<host>0\\.0\\.0\\.0|\\[::\\]):(?<public>[0-9]+):(?<private>[0-9]+)/(?<proto>tcp|udp)$") |
              {key:(.private + "/" + .proto),
               value:{HostIp:(.host | if . == "[::]" then "::" else . end),HostPort:.public}}) |
            group_by(.key) | map({key:.[0].key,value:map(.value) | sort_by(.HostIp,.HostPort)}) |
            from_entries;
          def sorted_bindings: with_entries(.value |= sort_by(.HostIp,.HostPort));
          length == 1 and ($imageInfo | length == 1) and
          (.[0] as $c | $c.Config.Labels as $labels | $compose[0] as $compose |
            $compose.services["sing-box"] as $service |
            ($c.Id | type == "string" and test("^[a-f0-9]{64}$") and startswith($id)) and
            ($c.Image | type == "string" and test("^sha256:[a-f0-9]{64}$")) and
            $c.Image == $imageInfo[0].Id and
            $c.State.Status == "running" and $c.State.Running == true and
            $c.State.Restarting == false and $c.State.Paused == false and $c.State.Dead == false and
            $c.State.Health.Status == "healthy" and
            ($c.State.Pid | type == "number" and floor == . and . > 1) and
            ($c.State.StartedAt | type == "string" and
              test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]{1,9})?Z$")) and
            ($c.RestartCount | type == "number" and floor == . and . >= 0) and
            $labels["com.docker.compose.project"] == "padm-docker" and
            $labels["com.docker.compose.project.working_dir"] == $root and
            $labels["com.docker.compose.project.config_files"] == ($root + "/compose.json") and
            $labels["com.docker.compose.service"] == "sing-box" and
            $labels["com.docker.compose.oneoff"] == "False" and
            $labels["io.padm.mode"] == "docker" and $labels["io.padm.project"] == "padm-docker" and
            $labels["io.padm.component"] == "sing-box" and
            $labels["io.padm.release"] == $spec[0].release.version and
            $c.Config.Image == $image and $c.Config.User == "10001:10001" and
            $c.Config.Entrypoint == ["/usr/local/bin/sing-box"] and
            $c.Config.Cmd == ["run","-D","/var/lib/padm/sing-box","-c","/etc/padm/sing-box/config.json"] and
            $c.Config.Healthcheck.Test == $service.healthcheck.test and
            $imageInfo[0].Config.User == $c.Config.User and
            $imageInfo[0].Config.Entrypoint == $c.Config.Entrypoint and
            $imageInfo[0].Config.Cmd == $c.Config.Cmd and
            $c.HostConfig.NetworkMode == $compose.networks.default.name and
            $c.HostConfig.ReadonlyRootfs == true and $c.HostConfig.Privileged == false and
            ($c.HostConfig.CapAdd // []) == [] and ($c.HostConfig.CapDrop | sort) == ["ALL"] and
            ($c.HostConfig.SecurityOpt | sort) == ($service.security_opt | sort) and
            $c.HostConfig.Init == $service.init and $c.HostConfig.PidsLimit == $service.pids_limit and
            $c.HostConfig.PublishAllPorts == false and
            $c.HostConfig.RestartPolicy == {Name:$service.restart,MaximumRetryCount:0} and
            ($c.HostConfig.Devices // []) == [] and ($c.HostConfig.DeviceRequests // []) == [] and
            $c.HostConfig.LogConfig.Type == $service.logging.driver and
            $c.HostConfig.LogConfig.Config == $service.logging.options and
            $c.HostConfig.Tmpfs ==
              ($service.tmpfs | map(split(":") | {key:.[0],value:.[1]}) | from_entries) and
            all($c.Mounts[]; .Type == "bind") and
            ($c.Mounts | map({source:.Source,target:.Destination,read_only:(.RW | not)}) | sort_by(.target)) ==
              ($service.volumes | map({source:(.source | sub("^\\$\\{PADM_DOCKER_ROOT\\}"; $root)),
                target,read_only}) | sort_by(.target)) and
            ($c.HostConfig.PortBindings | sorted_bindings) == ($service.ports | bindings) and
            ($c.NetworkSettings.Ports | sorted_bindings) == ($service.ports | bindings) and
            ($c.NetworkSettings.Networks | keys | sort) ==
              ([($service.networks // ["default"])[] | $compose.networks[.].name] | sort) and
            all($c.NetworkSettings.Networks[];
              (.NetworkID | type == "string" and test("^[a-f0-9]{64}$")) and
              (.IPAddress | type == "string") and (.Gateway | type == "string") and
              (.GlobalIPv6Address | type == "string") and (.IPv6Gateway | type == "string")))
        ' <<<"${container}" >/dev/null || return 1
        networks=$(jq -r '.[0].NetworkSettings.Networks | [.[] | .NetworkID] | unique | join(" ")' \
            <<<"${container}") || return 1
        read -r -a networkIds <<<"${networks}"
        [[ "${#networkIds[@]}" -ge 1 ]] || return 1
        networkInfo=$(docker network inspect "${networkIds[@]}") || return 1
        jq -e --slurpfile compose "${root}/compose.json" --argjson container "${container}" '
          length == ($container[0].NetworkSettings.Networks | length) and
          all(.[]; . as $n |
            ([($compose[0].services["sing-box"].networks // ["default"])[] as $key |
              $compose[0].networks[$key] | select(.name == $n.Name)] | length) == 1 and
            $n.Id == $container[0].NetworkSettings.Networks[$n.Name].NetworkID and
            $n.Driver == "bridge" and $n.Scope == "local" and
            $n.Internal == false and $n.Ingress == false and $n.Attachable == false and
            ([($compose[0].services["sing-box"].networks // ["default"])[] as $key |
              $compose[0].networks[$key] | select(.name == $n.Name)][0] as $expected |
              $n.EnableIPv6 == ($expected.enable_ipv6 // false) and
              all($expected.labels | to_entries[]; $n.Labels[.key] == .value)))
        ' <<<"${networkInfo}" >/dev/null || return 1
        fixed=$(jq -Scn --argjson c "${container}" --argjson i "${imageInfo}" \
            --argjson n "${networkInfo}" '
          $c[0] | {Id,Image,RestartCount,started_at:.State.StartedAt,pid:.State.Pid,
            Config,HostConfig:(.HostConfig |
              .CapDrop |= sort | .SecurityOpt |= sort |
              .PortBindings |= with_entries(.value |= sort_by(.HostIp,.HostPort)) |
              if .Binds != null then .Binds |= sort else . end),
            Mounts:(.Mounts | sort_by(.Destination)),
            Networks:.NetworkSettings.Networks,
            Ports:(.NetworkSettings.Ports | with_entries(.value |= sort_by(.HostIp,.HostPort))),
            image:$i[0],networks:($n | map({Id,Name,Driver,Scope,Labels,EnableIPv6,Internal,Ingress,Attachable}) |
              sort_by(.Id))}
        ') || return 1
        if [[ "${round}" == 1 ]]; then previous=${fixed}
        else [[ "${fixed}" == "${previous}" ]] || return 1
        fi
    done
    if [[ "${mode}" != snapshot ]]; then
        startedAt=$(jq -er '.[0].State.StartedAt' <<<"${container}") || return 1
    fi
    # shortcut: 时间边界只拒绝启动后的文件改动，不能独立证明进程内存或挂载视图。
    checkpoint=files
    after=$(dockerPortHoppingTargetFileSnapshot "${domain}" "${startedAt}") || return 1
    [[ "${after}" == "${before}" ]] || return 1
    if [[ "${mode}" == start-before ]]; then
        checkpoint=materials
        printf '%s\n' "${actualBase}" >"${stage}/users.base.expected" &&
            printf '%s\n' "${state}" >"${stage}/state.initial.json" &&
            printf '%s\n' "${rendered}" >"${stage}/config.initial.expected" || {
                dockerError '启动事务初始材料写入失败'
                return 1
            }
    fi
    jq -cn --arg listener "${listener}" --arg ipv4 "${ipv4}" --arg ipv6 "${ipv6}" \
        --argjson c "${container}" --argjson entry "${entry}" --argjson count "${count}" '
      {schema_version:1,listener_id:$listener,protocol_id:$entry.protocol_id,core:"sing-box",
       container_id:$c[0].Id,image_id:$c[0].Image,started_at:$c[0].State.StartedAt,
       restart_count:$c[0].RestartCount,target_port:$entry.port,
       ipv4:$ipv4,ipv6:$ipv6,enabled_accounts:$count}
    '
)

dockerFail2banSourceContainer() (
    local listener=$1 family=$2 root spec ids container image entry sourcePath hostAddresses networks networkInfo
    local addresses address
    local -a networkIds=() canonical=()
    [[ "$#" -eq 2 ]] || return 1
    case "${family}" in ipv4|ipv6) ;; *) return 1 ;; esac
    root=$(dockerInstallRoot) || return 1
    spec="${root}/config/spec.json"
    for sourcePath in config/spec.json deployment.json images.env compose.json config/nginx/default.conf; do
        dockerTrafficSafePath "${root}" "${root}/${sourcePath}" &&
            [[ -f "${root}/${sourcePath}" && ! -L "${root}/${sourcePath}" ]] || return 1
    done
    dockerManagedSpecMatchesDeployment "${spec}" "${root}/deployment.json" "${root}/images.env" &&
        cmp -s -- "${root}/compose.json" <(dockerGenerateCompose "${spec}" /dev/stdout "${root}") &&
        [[ -z "$(find "${root}/config/nginx" ! -type f ! -type d -print -quit)" ]] &&
        [[ -z "$(find "${root}/config/nginx" -name '*.conf' ! -name default.conf -print -quit)" ]] &&
        dockerNginxConfigMatches "${spec}" "${root}/config/nginx/default.conf" || {
        dockerError '来源见证需要完整且一致的受管 Nginx 配置'
        return 1
    }
    entry=$(jq -ec --arg listener "${listener}" --arg family "${family}" '
      . as $spec | [.core.protocols[] | select(.listener_id == $listener)] |
      if length == 1 and .[0].id == 21 and
        (.[0].address_families | index($family)) != null and
        $spec.reality_stream == null and
        all($spec.port_aliases[]?; .listener_id != $listener)
      then {public_port:.[0].public_port,internal_port:(.[0].websocket.tls_port // 8443),
        domain:($spec.tls.domain | ascii_downcase)}
      else error("source witness requires a direct WS listener") end
    ' "${spec}") || {
        dockerError '来源见证仅接受无别名、无 Reality 共用入口的直接发布 WS 地址族'
        return 1
    }
    while IFS= read -r sourcePath; do
        sourcePath=${sourcePath/'${PADM_DOCKER_ROOT}'/${root}}
        dockerTrafficSafePath "${root}" "${sourcePath}" || return 1
    done < <(jq -r '.services.nginx.volumes[].source' "${root}/compose.json")
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=nginx --filter label=com.docker.compose.oneoff=False) || return 1
    [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
    container=$(docker container inspect "${ids}") &&
        image=$(jq -er '.images.nginx' "${spec}") || return 1
    jq -e --arg root "${root}" --arg image "${image}" --arg id "${ids}" \
        --slurpfile spec "${spec}" --slurpfile compose "${root}/compose.json" '
      def bindings:
        map(capture("^(?<host>0\\.0\\.0\\.0|\\[::\\]):(?<public>[0-9]+):(?<private>[0-9]+)/(?<proto>tcp|udp)$") |
          {key:(.private + "/" + .proto),
           value:{HostIp:(.host | if . == "[::]" then "::" else . end),HostPort:.public}}) |
        group_by(.key) | map({key:.[0].key,value:map(.value) | sort_by(.HostIp,.HostPort)}) |
        from_entries;
      length == 1 and
      (.[0] as $c | $c.Config.Labels as $labels | $compose[0] as $compose |
        $compose.services.nginx as $service |
        ($c.Id | type == "string" and test("^[a-f0-9]{64}$") and startswith($id)) and
        $c.State.Status == "running" and $c.State.Running == true and
        $c.State.Restarting == false and $c.State.Paused == false and $c.State.Dead == false and
        ($c.State.StartedAt | type == "string" and
          test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]{1,9})?Z$")) and
        ($c.RestartCount | type == "number" and floor == . and . >= 0) and
        $labels["com.docker.compose.project"] == "padm-docker" and
        $labels["com.docker.compose.project.working_dir"] == $root and
        $labels["com.docker.compose.project.config_files"] == ($root + "/compose.json") and
        $labels["com.docker.compose.service"] == "nginx" and
        $labels["com.docker.compose.oneoff"] == "False" and
        $labels["io.padm.mode"] == "docker" and $labels["io.padm.project"] == "padm-docker" and
        $labels["io.padm.component"] == "nginx" and
        $labels["io.padm.release"] == $spec[0].release.version and
        $c.Config.Image == $image and $c.Config.User == "10001:10001" and
        $c.Config.Entrypoint == ["/usr/sbin/nginx","-e","/dev/stderr"] and
        $c.Config.Cmd == ["-g","daemon off;"] and
        $c.HostConfig.NetworkMode == $compose.networks.default.name and
        $c.HostConfig.ReadonlyRootfs == true and $c.HostConfig.Privileged == false and
        ($c.HostConfig.CapAdd // []) == [] and
        ($c.HostConfig.CapDrop | sort) == ["ALL"] and
        ($c.HostConfig.SecurityOpt | sort) == ($service.security_opt | sort) and
        $c.HostConfig.LogConfig.Type == $service.logging.driver and
        $c.HostConfig.LogConfig.Config == $service.logging.options and
        (($c.HostConfig.Tmpfs // {}) | keys | sort) ==
          ([$service.tmpfs[] | split(":")[0]] | sort) and
        all($c.Mounts[]; .Type == "bind") and
        ($c.Mounts | map({source:.Source,target:.Destination,read_only:(.RW | not)}) | sort_by(.target)) ==
          ($service.volumes | map({source:(.source | sub("^\\$\\{PADM_DOCKER_ROOT\\}"; $root)),
            target,read_only}) | sort_by(.target)) and
        ($c.HostConfig.PortBindings | with_entries(.value |= sort_by(.HostIp,.HostPort))) ==
          ($service.ports | bindings) and
        ($c.NetworkSettings.Networks | keys | sort) ==
          ([($service.networks // ["default"])[] | $compose.networks[.].name] | sort) and
        all($c.NetworkSettings.Networks[];
          (.NetworkID | type == "string" and test("^[a-f0-9]{64}$")) and
          (.IPAddress | type == "string") and (.Gateway | type == "string") and
          (.GlobalIPv6Address | type == "string") and (.IPv6Gateway | type == "string")))
    ' <<<"${container}" >/dev/null || {
        dockerError '受管 Nginx 容器状态、配置或发布归属漂移，未发出来源挑战'
        return 1
    }
    networks=$(jq -r '.[0].NetworkSettings.Networks | [.[] | .NetworkID] | unique | join(" ")' \
        <<<"${container}") || return 1
    read -r -a networkIds <<<"${networks}"
    [[ "${#networkIds[@]}" -ge 1 ]] || return 1
    networkInfo=$(docker network inspect "${networkIds[@]}") || return 1
    jq -e --slurpfile compose "${root}/compose.json" --argjson container "${container}" '
      length == ($container[0].NetworkSettings.Networks | length) and
      all(.[]; . as $n |
        ([($compose[0].services.nginx.networks // ["default"])[] as $key |
          $compose[0].networks[$key] | select(.name == $n.Name)] | length) == 1 and
        $n.Id == $container[0].NetworkSettings.Networks[$n.Name].NetworkID and
        $n.Driver == "bridge" and $n.Labels["io.padm.mode"] == "docker" and
        $n.Labels["io.padm.project"] == "padm-docker" and
        ([($compose[0].services.nginx.networks // ["default"])[] as $key |
          $compose[0].networks[$key] | select(.name == $n.Name)][0] as $expected |
          $n.EnableIPv6 == ($expected.enable_ipv6 // false) and
          all($expected.labels | to_entries[]; $n.Labels[.key] == .value)))
    ' <<<"${networkInfo}" >/dev/null || return 1
    command -v ip >/dev/null 2>&1 || {
        dockerError '来源见证缺少 ip 工具，请先通过系统软件源安装 iproute2'
        return 1
    }
    hostAddresses=$(ip -j address show) &&
        jq -e 'type == "array" and all(.[]; (.addr_info | type == "array") and
          all(.addr_info[]; (.family == "inet" or .family == "inet6") and
            (.local | type == "string" and length > 0)))' <<<"${hostAddresses}" >/dev/null || return 1
    # shellcheck source=/dev/null
    source "${DOCKER_BUNDLE_SOURCE_ROOT}/shell/core/runtime.sh" || return 1
    addresses=$(jq -r --argjson host "${hostAddresses}" '
      [$host[].addr_info[].local] +
      [.[0].NetworkSettings.Networks[] | .IPAddress,.Gateway,.GlobalIPv6Address,.IPv6Gateway] |
      map(select(length > 0)) | unique[]
    ' <<<"${container}") || return 1
    while IFS= read -r address; do
        if [[ "${address}" == *:* ]]; then
            address=$(padmNormalizeIPv6Address "${address}") || return 1
        else
            [[ "${address}" =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] &&
                padmIsValidHostName "${address}" || return 1
        fi
        canonical+=("${address}")
    done <<<"${addresses}"
    addresses=$(printf '%s\n' "${canonical[@]}" | jq -Rsc 'split("\n") | map(select(length > 0)) | unique') ||
        return 1
    jq -cn --argjson container "${container}" --argjson entry "${entry}" --argjson addresses "${addresses}" '
      $container[0] as $c |
      {id:$c.Id,started_at:$c.State.StartedAt,restart_count:$c.RestartCount,
       public_port:$entry.public_port,internal_port:$entry.internal_port,domain:$entry.domain,
       addresses:$addresses,networks:($c.NetworkSettings.Networks | to_entries |
         map({name:.key,id:.value.NetworkID}) | sort_by(.name))}
    '
)

dockerFail2banSourceWitness() (
    local listener=$1 expected=$2 family snapshot current uri nonce since started logs matches record address own
    local id publicPort internalPort domain found=false
    [[ "$#" -eq 2 ]] || return 1
    expected=$(dockerFail2banSourceAddress "${expected}") || {
        dockerError '来源见证只接受独立客户端的原生 IPv4/IPv6 字面地址'
        return 1
    }
    family=ipv4
    [[ "${expected}" != *:* ]] || family=ipv6
    snapshot=$(dockerFail2banSourceContainer "${listener}" "${family}") || return 1
    # 宿主、容器与网关都不能充当独立客户端；IPv6 统一值后比较。
    # shellcheck source=/dev/null
    source "${DOCKER_BUNDLE_SOURCE_ROOT}/shell/core/runtime.sh" || return 1
    while IFS= read -r own; do
        if [[ "${own}" == *:* ]]; then
            own=$(padmNormalizeIPv6Address "${own}") || return 1
        else
            [[ "${own}" =~ ^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$ ]] &&
                padmIsValidHostName "${own}" || return 1
        fi
        [[ "${own}" != "${expected}" ]] || {
            dockerError '来源地址属于本机、容器或网关，未发出来源挑战'
            return 1
        }
    done < <(jq -r '.addresses[]' <<<"${snapshot}")
    id=$(jq -er '.id' <<<"${snapshot}") &&
        publicPort=$(jq -er '.public_port' <<<"${snapshot}") &&
        internalPort=$(jq -er '.internal_port' <<<"${snapshot}") &&
        domain=$(jq -er '.domain' <<<"${snapshot}") || return 1
    since=$(date -u '+%Y-%m-%dT%H:%M:%S.%NZ') || return 1
    nonce=$(dockerSubscriptionRandomHex) || return 1
    [[ "${nonce}" =~ ^[a-f0-9]{48}$ ]] || return 1
    uri="/.well-known/padm-source/${nonce}"
    started=${SECONDS}
    printf 'source-challenge=%s\n' "$(jq -cn --arg uri "${uri}" --argjson public_port "${publicPort}" \
        --arg family "${family}" --arg domain "${domain}" '{uri:$uri,public_port:$public_port,
        family:$family,domain:$domain}')" || return 1
    printf '请让外部客户端使用 curl %s --fail --show-error "https://%s:%s%s"（不要使用 -k）访问上述挑战 URI。\n' \
        "$(if [[ "${family}" == ipv6 ]]; then printf '%s' '-6'; else printf '%s' '-4'; fi)" \
        "${domain}" "${publicPort}" "${uri}" >&2
    while ((SECONDS - started < 30)); do
        current=$(dockerFail2banSourceContainer "${listener}" "${family}") &&
            [[ "${current}" == "${snapshot}" ]] || {
            dockerError '挑战期间受管 Nginx 快照变化，来源见证已拒绝'
            return 1
        }
        logs=$(docker logs --since "${since}" "${id}" 2>&1) || return 1
        matches=$(jq -Rsc --arg uri "${uri}" '
          [split("\n")[] | select(startswith("padm-source ")) |
            .[12:] | fromjson | select(.uri == $uri)]
        ' <<<"${logs}") || return 1
        while IFS= read -r record; do
            [[ -n "${record}" ]] || continue
            jq -e --arg uri "${uri}" --arg port "${internalPort}" --arg domain "${domain}" '
              type == "object" and (keys | sort) == ["host","method","port","source","uri"] and
              all(.[]; type == "string") and .uri == $uri and .port == $port and
              .host == $domain and .method == "GET"
            ' <<<"${record}" >/dev/null &&
                address=$(dockerFail2banSourceAddress "$(jq -er '.source' <<<"${record}")") &&
                [[ "${address}" == "${expected}" ]] || {
                dockerError '当前挑战的来源、端口、域名或请求字段不一致，见证已拒绝'
                return 1
            }
            found=true
        done < <(jq -c '.[]' <<<"${matches}")
        if [[ "${found}" == true ]]; then
            current=$(dockerFail2banSourceContainer "${listener}" "${family}") &&
                [[ "${current}" == "${snapshot}" ]] && ((SECONDS - started < 30)) || return 1
            printf 'source-verified=%s\n' "$(jq -cn --arg listener_id "${listener}" \
                --arg family "${family}" --arg source "${expected}" --argjson public_port "${publicPort}" \
                --argjson internal_port "${internalPort}" '{listener_id:$listener_id,family:$family,
                source:$source,public_port:$public_port,internal_port:$internal_port}')"
            return $?
        fi
        sleep 1
    done
    dockerError '30 秒内未收到当前挑战的真实来源记录，未形成启用证据'
    return 1
)

dockerFail2banConfigurationCheck() (
    local root sourcePath candidate status mode=${1:-current} scope=${2:-ws}
    local type=fail2ban service=net-fail2ban directory=fail2ban
    local -a files=(padm.local fail2ban.local padm-nginx.conf padm-docker-user.conf)
    case "${mode}" in current|owner) ;; *) return 1 ;; esac
    case "${scope}" in
    ws) ;;
    control)
        type=fail2ban-control service=net-fail2ban-control directory=control-fail2ban
        files=(padm.local fail2ban.local padm-control.conf padm-control-input.conf)
        ;;
    ssh)
        type=fail2ban-ssh service=net-fail2ban-ssh directory=ssh-fail2ban
        files=(padm.local fail2ban.local padm-ssh.conf padm-ssh-input.conf)
        ;;
    *) return 1 ;;
    esac
    root=$(dockerInstallRoot) || return 1
    for sourcePath in config/spec.json deployment.json images.env compose.json; do
        dockerTrafficSafePath "${root}" "${root}/${sourcePath}" || return 1
    done
    dockerComposeFile >/dev/null &&
        dockerManagedSpecMatchesDeployment "${root}/config/spec.json" \
            "${root}/deployment.json" "${root}/images.env" &&
        { cmp -s -- "${root}/compose.json" \
            <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}") ||
            { [[ "${mode}" == owner && "${scope}" == ws ]] && cmp -s -- "${root}/compose.json" \
                <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}" |
                  jq '.services["net-fail2ban"].restart = "unless-stopped"'); } ||
            { [[ "${mode}" == owner && "${scope}" == ws ]] && cmp -s -- "${root}/compose.json" \
                <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}" |
                  jq 'del(.services["net-fail2ban"].user)'); } ||
            { [[ "${mode}" == owner && "${scope}" == ws ]] && cmp -s -- "${root}/compose.json" \
                <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}" |
                  jq 'del(.services["net-fail2ban"].user) |
                    .services["net-fail2ban"].restart = "unless-stopped"'); }; } &&
        jq -e --arg type "${type}" 'any(.host_integrations[]; .type == $type)' \
            "${root}/config/spec.json" >/dev/null || {
        dockerError '当前部署未配置 Fail2ban 或受管配置不一致'
        return 1
    }
    umask 077
    candidate=$(mktemp -d "${root}/.fail2ban-check.XXXXXX") || return 1
    trap 'status=$?; dockerRemoveManagedTree "${root}" "${candidate}" || status=1; exit "${status}"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    mkdir -p -- "${candidate}/config/net/${directory}" "${candidate}/logs/nginx" || return 1
    if [[ "${scope}" == ssh ]]; then
        dockerGenerateSshFail2banConfig "${root}/config/spec.json" "${candidate}" || return 1
    elif [[ "${scope}" == control ]]; then
        dockerGenerateControlFail2banConfig "${root}/config/spec.json" "${candidate}" || return 1
    else
        dockerGenerateFail2banConfig "${root}/config/spec.json" "${candidate}" || return 1
    fi
    # 固定 jail 的配置正文也须受管，不能通过挂载漂移改写解封动作。
    for sourcePath in "${files[@]}"; do
        dockerTrafficSafePath "${root}" "${root}/config/net/${directory}/${sourcePath}" &&
            [[ -f "${root}/config/net/${directory}/${sourcePath}" ]] &&
            cmp -s -- "${root}/config/net/${directory}/${sourcePath}" \
                "${candidate}/config/net/${directory}/${sourcePath}" || {
            dockerError 'Fail2ban 配置正文漂移，未执行维护操作'
            return 1
        }
    done
    while IFS= read -r sourcePath; do
        sourcePath=${sourcePath/'${PADM_NET_ROOT}'/${root}}
        dockerTrafficSafePath "${root}" "${sourcePath}" || return 1
    done < <(jq -r --arg service "${service}" '.services[$service].volumes[].source' "${root}/compose.json")
)

dockerControlFail2banConfigurationCheck() {
    dockerFail2banConfigurationCheck "${1:-current}" control
}

dockerSshFail2banConfigurationCheck() {
    dockerFail2banConfigurationCheck "${1:-current}" ssh
}

dockerFail2banSourcePlan() {
    local spec=$1
    dockerConfigureSpecValidate "${spec}" || return 1
    jq -ec '
      . as $spec | [.host_integrations[] | select(.type == "fail2ban")] as $jails |
      if $jails | length == 0 then [] else
        [$jails[0].settings.ports[] as $port |
          [$spec.core.protocols[] | select(.id == 21 and .public_port == $port)] as $entries |
          if ($entries | length) != 1 or $spec.reality_stream != null or
            ($entries[0].listener_id | type) != "string" or
            any($spec.port_aliases[]?; .listener_id == $entries[0].listener_id)
          then error("source verification requires direct WS listeners") else
            $entries[0] as $entry | $entry.address_families[] |
            {listener_id:$entry.listener_id,family:.,public_port:$port,
             internal_port:($entry.websocket.tls_port // 8443),
             domain:($spec.tls.domain | ascii_downcase)}
          end] | sort_by(.public_port,.family)
      end
    ' "${spec}"
}

dockerFail2banSourceInputsPrepare() {
    local spec plan family address variable families=''
    for spec in "$@"; do
        [[ -e "${spec}" || -L "${spec}" ]] || continue
        plan=$(dockerFail2banSourcePlan "${spec}") || return 1
        families+=$(jq -r '.[].family' <<<"${plan}")$'\n'
    done
    for family in ipv4 ipv6; do
        grep -qxF "${family}" <<<"${families}" || continue
        variable="DOCKER_FAIL2BAN_SOURCE_${family^^}"
        address=${!variable:-}
        if [[ -z "${address}" ]]; then
            variable="PADM_DOCKER_FAIL2BAN_SOURCE_${family^^}"
            address=${!variable:-}
        fi
        if [[ -z "${address}" ]]; then
            [[ -t 0 ]] || {
                dockerError "Fail2ban 需要本次外部 ${family} 来源输入，尚未停止或修改服务"
                return 1
            }
            printf '本次外部客户端 %s（0 取消）: ' "${family}" >&2
            IFS= read -r address || return 1
        fi
        address=$(dockerFail2banSourceAddress "${address}") &&
            { [[ "${family}" == ipv4 && "${address}" != *:* ]] ||
                [[ "${family}" == ipv6 && "${address}" == *:* ]]; } || {
            dockerError "外部 ${family} 来源地址无效，尚未停止或修改服务"
            return 1
        }
        printf -v "DOCKER_FAIL2BAN_SOURCE_${family^^}" '%s' "${address}"
    done
}

dockerFail2banCleanCheck() {
    local root ids ports scope=${1:-ws} service=net-fail2ban directory=fail2ban state=fail2ban.state
    local -a arguments=()
    case "${scope}" in
    ws) ;;
    control) service=net-fail2ban-control directory=control-fail2ban state=fail2ban-control.state ;;
    ssh) service=net-fail2ban-ssh directory=ssh-fail2ban state=fail2ban-ssh.state ;;
    *) return 1 ;;
    esac
    root=$(dockerInstallRoot) || return 1
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter "label=com.docker.compose.service=${service}" \
        --filter label=com.docker.compose.oneoff=False) || return 1
    [[ -z "${ids}" && ! -e "${root}/data/net/${directory}/${state}" &&
        ! -L "${root}/data/net/${directory}/${state}" ]] || {
        dockerError 'Fail2ban 仍有容器或状态，保留现场并拒绝启动'
        return 1
    }
    if [[ "${scope}" == ssh ]]; then
        arguments=("$(jq -er '.host_integrations[] | select(.type == "fail2ban-ssh") |
          .settings.target' "${root}/config/spec.json")") || return 1
        arguments+=("$(jq -er '.host_integrations[] | select(.type == "fail2ban-ssh") |
          .settings.port' "${root}/config/spec.json")") || return 1
    elif [[ "${scope}" == control ]]; then
        arguments=("$(jq -er '.control.listen.address' "${root}/config/spec.json")") || return 1
        arguments+=("$(jq -er '.control.listen.port' "${root}/config/spec.json")") || return 1
    else
        ports=$(jq -er '.host_integrations[] | select(.type == "fail2ban") |
          .settings.ports | join(",")' "${root}/config/spec.json") || return 1
        arguments=("${ports}")
    fi
    dockerComposeExecute run --rm --no-deps "${service}" \
        preflight "${service#net-}" "${arguments[@]}" unowned >/dev/null
}

dockerControlFail2banCleanCheck() {
    dockerFail2banCleanCheck control
}

dockerSshFail2banCleanCheck() {
    dockerFail2banCleanCheck ssh
}

dockerFail2banSourceInputsCheck() {
    local spec=$1 plan family source
    plan=$(dockerFail2banSourcePlan "${spec}") || return 1
    for family in ipv4 ipv6; do
        jq -e --arg family "${family}" 'any(.[]; .family == $family)' <<<"${plan}" >/dev/null || continue
        source="DOCKER_FAIL2BAN_SOURCE_${family^^}"
        source=${!source:-}
        [[ -n "${source}" ]] &&
            source=$(dockerFail2banSourceAddress "${source}") &&
            { [[ "${family}" == ipv4 && "${source}" != *:* ]] ||
                [[ "${family}" == ipv6 && "${source}" == *:* ]]; } || {
            dockerError 'Fail2ban 缺少本次来源输入，不停止或启动 jail'
            return 1
        }
    done
}

dockerFail2banStartVerified() {
    local root spec hash plan tuple listener family source snapshot current services i
    local -a starts=() tuples=() snapshots=() recreate=()
    case "${1:-}" in ''|restart) ;; recreate) recreate=(--force-recreate) ;; *) return 1 ;; esac
    root=$(dockerInstallRoot) || return 1
    spec="${root}/config/spec.json"
    jq -e 'all(.host_integrations[]; .type != "fail2ban-control" and .type != "fail2ban-ssh")' \
        "${spec}" >/dev/null || return 1
    dockerFail2banSourceInputsCheck "${spec}" &&
        plan=$(dockerFail2banSourcePlan "${spec}") &&
        hash=$(sha256sum -- "${spec}") || return 1
    [[ "$(jq 'length' <<<"${plan}")" -gt 0 ]] || return 1
    while IFS= read -r tuple; do
        tuples+=("${tuple}")
    done < <(jq -c '.[]' <<<"${plan}")
    dockerFail2banConfigurationCheck && dockerFail2banCleanCheck || return 1
    services=$(jq -er --slurpfile deployment "${root}/deployment.json" '
      [.services | to_entries[] | select(.key != "net-fail2ban") |
        select((.value.profiles // [] | index("net-check")) == null) |
        select((.value.profiles // [] | length) == 0 or
          any(.value.profiles[]; . as $p | $deployment[0].compose.profiles | index($p))) |
        select((.value.depends_on // {} | has("net-fail2ban")) | not) | .key] |
      if length > 0 and index("nginx") != null then .[] else error("missing runtime nginx") end
    ' "${root}/compose.json") || return 1
    mapfile -t starts <<<"${services}"
    # 见证前启动长期服务；显式服务列表不能带入 acme 或一次性内核检查。
    if [[ "${1:-}" == restart ]]; then
        dockerComposeExecute restart --no-deps "${starts[@]}" >/dev/null || return 1
    fi
    dockerComposeExecute up -d "${recreate[@]}" --wait \
        --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT:-60}" "${starts[@]}" >/dev/null || return 1
    for tuple in "${tuples[@]}"; do
        listener=$(jq -er '.listener_id' <<<"${tuple}") &&
            family=$(jq -er '.family' <<<"${tuple}") || return 1
        snapshot=$(dockerFail2banSourceContainer "${listener}" "${family}") || return 1
        snapshots+=("${snapshot}")
    done
    for tuple in "${tuples[@]}"; do
        listener=$(jq -er '.listener_id' <<<"${tuple}") &&
            family=$(jq -er '.family' <<<"${tuple}") || return 1
        source="DOCKER_FAIL2BAN_SOURCE_${family^^}"
        dockerFail2banSourceWitness "${listener}" "${!source}" >&2 || return 1
    done
    # 后续挑战不能掩盖先前入口的重建、启动代次或网络变化。
    for ((i = 0; i < ${#tuples[@]}; i++)); do
        listener=$(jq -er '.listener_id' <<<"${tuples[i]}") &&
            family=$(jq -er '.family' <<<"${tuples[i]}") &&
            current=$(dockerFail2banSourceContainer "${listener}" "${family}") &&
            [[ "${current}" == "${snapshots[i]}" ]] || return 1
    done
    [[ "$(sha256sum -- "${spec}")" == "${hash}" ]] &&
        dockerFail2banConfigurationCheck && dockerFail2banCleanCheck || return 1
    # 最后一段禁止启动依赖，Nginx 重建会让刚取得的全部现场证明失效。
    dockerComposeExecute up -d --no-deps --wait \
        --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT:-60}" net-fail2ban >/dev/null &&
        dockerFail2banContainer >/dev/null
}

dockerFail2banContainer() (
    local root ids container image mode=${1:-running} scope=${2:-ws} service=net-fail2ban user=0:10001
    [[ "$#" -le 2 ]] || return 1
    case "${mode}" in running|exited) ;; *) return 1 ;; esac
    case "${scope}" in
    ws) ;;
    control) service=net-fail2ban-control user=0:10001 ;;
    ssh) service=net-fail2ban-ssh user=0:0 ;;
    *) return 1 ;;
    esac
    root=$(dockerInstallRoot) || return 1
    dockerFail2banConfigurationCheck owner "${scope}" || return 1
    # 仅整份旧模板验证通过后，才按固定镜像身份审计未声明用户的旧 WS owner。
    if [[ "${scope}" == ws ]] &&
        jq -e '.services["net-fail2ban"] | has("user") | not' "${root}/compose.json" >/dev/null; then
        user=0:0
    fi
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter "label=com.docker.compose.service=${service}" \
        --filter label=com.docker.compose.oneoff=False) || return 1
    [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || {
        dockerError '未找到唯一受管 Fail2ban 容器，请先启动已配置的服务'
        return 1
    }
    container=$(docker container inspect "${ids}") || return 1
    image=$(jq -er '.images.net' "${root}/config/spec.json") || return 1
    jq -e --arg root "${root}" --arg image "${image}" --arg mode "${mode}" --arg id "${ids}" \
        --arg service "${service}" --arg user "${user}" --arg scope "${scope}" \
        --slurpfile spec "${root}/config/spec.json" --slurpfile compose "${root}/compose.json" '
      length == 1 and
      (.[0] as $c | $c.Config.Labels as $labels | $service as $name |
        $compose[0].services[$name] as $service |
        ($c.Id | type == "string" and test("^[a-f0-9]{64}$") and startswith($id)) and
        (if $mode == "running" then
          $c.State.Running == true and $c.State.Restarting != true
        else
          $c.State.Status == "exited" and $c.State.Running == false and
          $c.State.Restarting == false and $c.State.Paused == false and
          $c.State.Dead == false and $c.State.OOMKilled == false and
          $c.State.ExitCode == 0 and $c.State.Error == ""
        end) and
        $labels["com.docker.compose.project"] == "padm-docker" and
        $labels["com.docker.compose.project.working_dir"] == $root and
        $labels["com.docker.compose.project.config_files"] == ($root + "/compose.json") and
        $labels["com.docker.compose.service"] == $name and
        $labels["com.docker.compose.oneoff"] == "False" and
        $labels["io.padm.mode"] == "docker" and $labels["io.padm.project"] == "padm-docker" and
        $labels["io.padm.component"] == $name and
        $labels["io.padm.release"] == $spec[0].release.version and
        $c.Config.Image == $image and $c.Config.Cmd == $service.command and
        $c.Config.Entrypoint == ["/usr/local/bin/padm-entrypoint"] and $c.Config.User == $user and
        $c.HostConfig.NetworkMode == "host" and
        $c.HostConfig.RestartPolicy.Name == $service.restart and
        $c.HostConfig.ReadonlyRootfs == $service.read_only and $c.HostConfig.Privileged == false and
        ($c.HostConfig.CapAdd | map(sub("^CAP_"; "")) | sort) == ($service.cap_add | sort) and
        ($c.HostConfig.CapDrop | map(sub("^CAP_"; "")) | sort) == ($service.cap_drop | sort) and
        (if $scope == "control" or $scope == "ssh" then
          $c.State.Paused == false and $c.State.Dead == false and
          $c.HostConfig.SecurityOpt == $service.security_opt and
          $c.HostConfig.LogConfig.Type == $service.logging.driver and
          $c.HostConfig.LogConfig.Config == $service.logging.options
        else true end) and
        all($c.Mounts[]; .Type == "bind") and
        (($c.HostConfig.Tmpfs // {}) | keys | sort) ==
          ([$service.tmpfs[] | split(":")[0]] | sort) and
        ($c.Mounts | map({source:.Source,target:.Destination,read_only:(.RW | not)}) | sort_by(.target)) ==
          ($service.volumes | map({source:(.source | sub("^\\$\\{PADM_NET_ROOT\\}"; $root)),
            target,read_only}) | sort_by(.target)))
    ' <<<"${container}" >/dev/null || {
        dockerError 'Fail2ban 容器状态或归属漂移，未执行操作'
        return 1
    }
    if [[ "${mode}" == running ]]; then
        dockerFail2banRuntimeAudit "${ids}" "${scope}" || {
            dockerError 'Fail2ban 已加载动作漂移或运行时审计失败，未执行维护操作'
            return 1
        }
        docker exec "${ids}" sh /usr/local/bin/padm-entrypoint "${service#net-}-health" </dev/null || {
            dockerError 'Fail2ban 状态或内核规则归属漂移，未执行维护操作'
            return 1
        }
        [[ "${scope}" != ssh ]] || dockerSshCollectorCheck "${ids}" || return 1
    fi
    printf '%s\n' "${ids}"
)

dockerControlFail2banContainer() {
    dockerFail2banContainer "${1:-running}" control
}

dockerSshFail2banContainer() {
    dockerFail2banContainer "${1:-running}" ssh
}

dockerFail2banDisablePrepare() {
    local nextSpec=$1 restoreMode=${2:-normal} scope=${3:-ws}
    local root oldEnabled newEnabled ids before mode audited ports corruptSpec=0
    local type=fail2ban service=net-fail2ban directory=fail2ban state=fail2ban.state
    local -a arguments=()
    case "${scope}" in
    ws) ;;
    control) type=fail2ban-control service=net-fail2ban-control directory=control-fail2ban state=fail2ban-control.state ;;
    ssh) type=fail2ban-ssh service=net-fail2ban-ssh directory=ssh-fail2ban state=fail2ban-ssh.state ;;
    *) return 1 ;;
    esac
    root=$(dockerInstallRoot) || return 1
    case "${restoreMode}" in normal|restore) ;; *) return 1 ;; esac
    newEnabled=$(jq -r --arg type "${type}" 'any(.host_integrations[]; .type == $type)' "${nextSpec}") || return 1
    [[ "${newEnabled}" == true || "${newEnabled}" == false ]] || return 1
    # 每次转换都审计旧保护，不能借新规格仍启用而跳过停止证明。
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter "label=com.docker.compose.service=${service}" \
        --filter label=com.docker.compose.oneoff=False) || return 1
    if [[ "${restoreMode}" == restore &&
        ( -e "${root}/config/spec.json" || -L "${root}/config/spec.json" ) ]]; then
        dockerTrafficSafePath "${root}" "${root}/config/spec.json" &&
            [[ -f "${root}/config/spec.json" && ! -L "${root}/config/spec.json" ]] || return 1
        jq -e 'type == "object" and (.host_integrations | type == "array")' \
            "${root}/config/spec.json" >/dev/null 2>&1 || corruptSpec=1
    fi
    if [[ "${corruptSpec}" == 1 ||
        ( ! -e "${root}/config/spec.json" && ! -L "${root}/config/spec.json" ) ]]; then
        # 当前规格损坏时只接受可证明的 disabled 元数据，不能借恢复备份冒充旧 owner。
        if [[ -e "${root}/deployment.json" || -L "${root}/deployment.json" ]]; then
            dockerTrafficSafePath "${root}" "${root}/deployment.json" &&
                [[ -f "${root}/deployment.json" && ! -L "${root}/deployment.json" ]] &&
                dockerTrafficSafePath "${root}" "${root}/compose.json" &&
                [[ -f "${root}/compose.json" && ! -L "${root}/compose.json" ]] &&
                jq -e --slurpfile deployment "${root}/deployment.json" \
                    --arg type "${type}" --arg service "${service}" '
                  def enabled:
                    if type == "object" and (.host_integrations | type == "array")
                    then any(.host_integrations[]; .type == $type)
                    else error("invalid host integration state") end;
                  ($deployment | map(enabled | tostring) | join("\n")) == "false" and
                  (.services | type == "object") and (.services | has($service) | not)
                ' "${root}/compose.json" >/dev/null || return 1
        else
            [[ "${corruptSpec}" == 0 ]] || return 1
        fi
        [[ -z "${ids}" ]] || {
                dockerError '存在未审计的受管 Fail2ban 遗留容器，未修改配置'
                return 1
        }
          [[ ! -e "${root}/data/net/${directory}/${state}" &&
                  ! -L "${root}/data/net/${directory}/${state}" ]] || {
                dockerError '存在未清理的 Fail2ban 状态，保留证据并拒绝修改配置'
                return 1
        }
        if [[ "${scope}" == ssh &&
            ( -e "${root}/data/net/ssh-collector" || -L "${root}/data/net/ssh-collector" ) ]]; then
            dockerSshCollectorStop || return 1
        fi
        return 0
    fi
    dockerTrafficSafePath "${root}" "${root}/config/spec.json" &&
        [[ -f "${root}/config/spec.json" && ! -L "${root}/config/spec.json" ]] || return 1
    oldEnabled=$(jq -r --arg type "${type}" '
      if type == "object" and (.host_integrations | type == "array")
      then any(.host_integrations[]; .type == $type)
      else error("invalid host integration state") end
    ' "${root}/config/spec.json") || return 1
    if [[ -e "${root}/deployment.json" || -L "${root}/deployment.json" ]]; then
        # 未启用的结论也须与旧部署和编排一致，不能借改写 spec 绕过停用审计。
        dockerTrafficSafePath "${root}" "${root}/deployment.json" &&
            [[ -f "${root}/deployment.json" && ! -L "${root}/deployment.json" ]] &&
            dockerTrafficSafePath "${root}" "${root}/compose.json" &&
            [[ -f "${root}/compose.json" && ! -L "${root}/compose.json" ]] &&
            jq -en --slurpfile deployment "${root}/deployment.json" \
                --slurpfile compose "${root}/compose.json" --arg enabled "${oldEnabled}" \
                --arg type "${type}" --arg service "${service}" '
              def enabled:
                if type == "object" and (.host_integrations | type == "array")
                then any(.host_integrations[]; .type == $type)
                else error("invalid host integration state") end;
              def composed:
                if type == "object" and (.services | type == "object")
                then .services | has($service) else error("invalid compose state") end;
              ($deployment | map(enabled | tostring) | join("\n")) == $enabled and
              ($compose | map(composed | tostring) | join("\n")) == $enabled
            ' >/dev/null || {
            dockerError '旧规格、部署或编排的 Fail2ban 状态不一致，未修改配置'
            return 1
        }
    fi
    if [[ "${oldEnabled}" == false ]]; then
        [[ -z "${ids}" ]] || {
            dockerError '存在未审计的受管 Fail2ban 遗留容器，未修改配置'
            return 1
        }
        [[ ! -e "${root}/data/net/${directory}/${state}" &&
            ! -L "${root}/data/net/${directory}/${state}" ]] || {
            dockerError '存在未清理的 Fail2ban 状态，保留证据并拒绝修改配置'
            return 1
        }
        if [[ "${scope}" == ssh &&
            ( -e "${root}/data/net/ssh-collector" || -L "${root}/data/net/ssh-collector" ) ]]; then
            dockerSshCollectorStop || return 1
        fi
        return 0
    fi
    dockerFail2banConfigurationCheck owner "${scope}" || return 1
    if [[ -z "${ids}" ]]; then
        if [[ "${scope}" == ssh ]]; then
            dockerComposeExecute run --rm --no-deps "${service}" fail2ban-ssh-clean \
                "$(jq -er '.host_integrations[] | select(.type == "fail2ban-ssh") |
                  .settings.target' "${root}/config/spec.json")" \
                "$(jq -er '.host_integrations[] | select(.type == "fail2ban-ssh") |
                  .settings.port' "${root}/config/spec.json")" >/dev/null &&
                dockerSshCollectorStop
        elif [[ "${scope}" == control ]]; then
            dockerComposeExecute run --rm --no-deps "${service}" fail2ban-control-clean \
                "$(jq -er '.control.listen.address' "${root}/config/spec.json")" \
                "$(jq -er '.control.listen.port' "${root}/config/spec.json")" >/dev/null
        else
            dockerFail2banCleanCheck
        fi
        return $?
    fi
    [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || {
        dockerError '停用需要唯一的旧受管 Fail2ban 容器，未修改配置'
        return 1
    }
    before=$(docker container inspect "${ids}") || return 1
    mode=$(jq -er --arg id "${ids}" '
      if length == 1 and (.[0].Id | type == "string" and startswith($id)) then
        if .[0].State.Running == true then "running"
        elif .[0].State.Running == false then "exited"
        else error("unknown container state") end
      else error("container identity changed") end
    ' <<<"${before}") || return 1
    audited=$(dockerFail2banContainer "${mode}" "${scope}") && [[ "${audited}" == "${ids}" ]] || return 1
    if [[ "${mode}" == running ]]; then
        # 先保留旧编排与配置，只停止刚审计的 CID；失败不能借恢复事务覆盖现场。
        docker stop "${ids}" >/dev/null || return 1
    fi
    audited=$(dockerFail2banContainer exited "${scope}") && [[ "${audited}" == "${ids}" ]] || {
        dockerError 'Fail2ban 未正常退出或容器归属变化，保留旧配置与恢复状态'
        return 1
    }
    if [[ "${scope}" == ssh ]]; then
        arguments=("$(jq -er '.host_integrations[] | select(.type == "fail2ban-ssh") |
          .settings.target' "${root}/config/spec.json")") || return 1
        arguments+=("$(jq -er '.host_integrations[] | select(.type == "fail2ban-ssh") |
          .settings.port' "${root}/config/spec.json")") || return 1
    elif [[ "${scope}" == control ]]; then
        arguments=("$(jq -er '.control.listen.address' "${root}/config/spec.json")") || return 1
        arguments+=("$(jq -er '.control.listen.port' "${root}/config/spec.json")") || return 1
    else
        ports=$(jq -r '.host_integrations[] | select(.type == "fail2ban") | .settings.ports | join(",")' \
            "${root}/config/spec.json") || return 1
        arguments=("${ports}")
    fi
    local -a checkArgs=(preflight "${service#net-}" "${arguments[@]}" unowned)
    [[ "${scope}" != control ]] || checkArgs=(fail2ban-control-clean "${arguments[@]}")
    [[ "${scope}" != ssh ]] || checkArgs=(fail2ban-ssh-clean "${arguments[@]}")
    dockerComposeRun run --rm --no-deps "${service}" "${checkArgs[@]}" >/dev/null || {
        dockerError 'Fail2ban 停止后仍有状态或规则，保留旧配置与恢复证据'
        return 1
    }
    # 只移除刚证明正常退出且清理完成的容器，下一阶段不借旧 release 接管。
    docker rm "${ids}" >/dev/null || return 1
    [[ "${scope}" != ssh ]] || dockerSshCollectorStop
}

dockerControlFail2banDisablePrepare() {
    dockerFail2banDisablePrepare "$1" "${2:-normal}" control
}

dockerSshFail2banDisablePrepare() {
    dockerFail2banDisablePrepare "$1" "${2:-normal}" ssh
}

dockerTProxyConfigurationCheck() {
    local root path kind other mode=${1:-current}
    [[ "$#" -le 1 && ( "${mode}" == current || "${mode}" == owner ) ]] || return 1
    root=$(dockerInstallRoot) || return 1
    for path in config/spec.json deployment.json images.env compose.json data/net/transparent \
        data/net/transparent/tproxy.state data/net/transparent/redirect.state; do
        dockerTrafficSafePath "${root}" "${root}/${path}" || return 1
    done
    dockerComposeFile >/dev/null &&
        dockerManagedSpecMatchesDeployment "${root}/config/spec.json" \
            "${root}/deployment.json" "${root}/images.env" &&
        { cmp -s -- "${root}/compose.json" \
            <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}") ||
            { [[ "${mode}" == owner ]] && cmp -s -- "${root}/compose.json" \
                <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}" |
                  jq '.services["net-transparent"].restart = "unless-stopped"'); }; } &&
        kind=$(jq -er '[.host_integrations[] | select(.type == "tproxy" or .type == "redirect")] |
          if length == 1 then .[0].type else error("透明集成不唯一") end' \
            "${root}/config/spec.json") || {
        dockerError 'TProxy/Redirect 规格、部署或编排漂移，未执行操作'
        return 1
    }
    if [[ "${kind}" == tproxy ]]; then other=redirect; else other=tproxy; fi
    [[ ! -e "${root}/data/net/transparent/${other}.state" &&
        ! -L "${root}/data/net/transparent/${other}.state" ]] || {
        dockerError '存在另一种透明代理的未审计状态，保留现场并拒绝操作'
        return 1
    }
}

dockerTProxyContainer() (
    local root ids container mode=${1:-running} scope=${2:-current} health core coreIds coreContainer
    local -a healthArgs=()
    [[ "$#" -le 2 && ( "${mode}" == running || "${mode}" == exited ) &&
        ( "${scope}" == current || "${scope}" == owner ) ]] || return 1
    root=$(dockerInstallRoot) || return 1
    dockerTProxyConfigurationCheck "${scope}" || return 1
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=net-transparent \
        --filter label=com.docker.compose.oneoff=False) || return 1
    [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
    container=$(docker container inspect "${ids}") || return 1
    jq -e --arg root "${root}" --arg mode "${mode}" --arg scope "${scope}" --arg id "${ids}" \
        --slurpfile spec "${root}/config/spec.json" --slurpfile compose "${root}/compose.json" '
      length == 1 and (.[0] as $c | $c.Config.Labels as $labels |
        $compose[0].services["net-transparent"] as $service |
        ($c.Id | type == "string" and test("^[a-f0-9]{64}$") and startswith($id)) and
        $c.State.Restarting == false and $c.State.Paused == false and $c.State.Dead == false and
        $c.State.OOMKilled == false and $c.State.Error == "" and
        (if $mode == "running" then $c.State.Running == true and $c.State.Status == "running"
         else $c.State.Running == false and $c.State.Status == "exited" and $c.State.ExitCode == 0 end) and
        $labels["com.docker.compose.project"] == "padm-docker" and
        $labels["com.docker.compose.project.working_dir"] == $root and
        $labels["com.docker.compose.project.config_files"] == ($root + "/compose.json") and
        $labels["com.docker.compose.service"] == "net-transparent" and
        $labels["com.docker.compose.oneoff"] == "False" and
        all($service.labels | to_entries[]; $labels[.key] == .value) and
        $c.Config.Image == $spec[0].images.net and $c.Config.Cmd == $service.command and
        $c.Config.Entrypoint == ["/usr/local/bin/padm-entrypoint"] and $c.Config.User == "0:0" and
        $c.Config.Healthcheck.Test == $service.healthcheck.test and
        $c.HostConfig.NetworkMode == "host" and $c.HostConfig.Init == $service.init and
        ($c.HostConfig.RestartPolicy.Name == $service.restart or
          ($scope == "owner" and $service.restart == "unless-stopped" and
            $c.HostConfig.RestartPolicy.Name == "no")) and
        $c.HostConfig.ReadonlyRootfs == $service.read_only and $c.HostConfig.Privileged == false and
        $c.HostConfig.PidsLimit == $service.pids_limit and
        ($c.HostConfig.PortBindings // {} | length) == 0 and
        ($c.HostConfig.CapAdd | map(sub("^CAP_"; "")) | sort) == ($service.cap_add | sort) and
        ($c.HostConfig.CapDrop | map(sub("^CAP_"; "")) | sort) == ($service.cap_drop | sort) and
        $c.HostConfig.SecurityOpt == $service.security_opt and
        $c.HostConfig.LogConfig.Type == $service.logging.driver and
        $c.HostConfig.LogConfig.Config == $service.logging.options and
        all($c.Mounts[]; .Type == "bind") and
        (($c.HostConfig.Tmpfs // {}) | keys | sort) ==
          ([$service.tmpfs[] | split(":")[0]] | sort) and
        ($c.Mounts | map({source:.Source,target:.Destination,read_only:(.RW | not)}) | sort_by(.target)) ==
          ($service.volumes | map({source:(.source | sub("^\\$\\{PADM_NET_ROOT\\}"; $root)),
            target,read_only}) | sort_by(.target)))
    ' <<<"${container}" >/dev/null || {
        dockerError 'TProxy/Redirect 容器状态或归属漂移，未执行操作'
        return 1
    }
    if [[ "${mode}" == running ]]; then
        if jq -e 'any(.host_integrations[]; .settings.output_all == true)' \
            "${root}/config/spec.json" >/dev/null; then
            core=$(jq -er '.core.type' "${root}/config/spec.json") || return 1
            coreIds=$(docker ps -q --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
                --filter "label=com.docker.compose.service=${core}" \
                --filter label=com.docker.compose.oneoff=False) || return 1
            [[ "${coreIds}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
            coreContainer=$(docker container inspect "${coreIds}") || return 1
            jq -e --arg core "${core}" --arg root "${root}" --arg id "${coreIds}" \
                --slurpfile spec "${root}/config/spec.json" --slurpfile compose "${root}/compose.json" '
              length == 1 and (.[0] as $c |
                ($c.Id | startswith($id)) and $c.State.Running == true and
                $c.State.Restarting == false and $c.State.Paused == false and
                $c.Config.User == "0:10001" and $c.Config.Image == $spec[0].images[$core] and
                $c.Config.Entrypoint == ["/usr/local/bin/" + $core] and
                $c.Config.Cmd == (if $core == "xray" then ["run","-confdir","/etc/padm/xray"]
                  else ["run","-D","/var/lib/padm/sing-box","-c","/etc/padm/sing-box/config.json"] end) and
                $c.HostConfig.NetworkMode == "host" and
                all($compose[0].services[$core].labels | to_entries[];
                  $c.Config.Labels[.key] == .value) and
                $c.Config.Labels["com.docker.compose.project.working_dir"] == $root and
                $c.Config.Labels["com.docker.compose.project.config_files"] == ($root + "/compose.json"))
            ' <<<"${coreContainer}" >/dev/null || return 1
            # 绕过依赖实际核心身份，不能只凭编排中的 user 字段放行。
            docker exec "${coreIds}" sh -ec '
              count=0
              for status in /proc/[0-9]*/status; do
                [ "$(awk "/^Name:/ {print \$2}" "$status" 2>/dev/null)" = "$1" ] || continue
                awk "/^Uid:/ {u=(\$2==0 && \$3==0 && \$4==0 && \$5==0)}
                     /^Gid:/ {g=(\$2==10001 && \$3==10001 && \$4==10001 && \$5==10001)}
                     END {exit !(u && g)}" "$status" || exit 1
                count=$((count + 1))
              done
              [ "$count" = 1 ]
            ' sh "${core}" </dev/null || {
                dockerError '全主机 OUTPUT 核心运行身份漂移，未执行操作'
                return 1
            }
        fi
        # 编排已与生成器精确一致，复用其健康参数避免两种透明模式再次拼装。
        health=$(jq -er '.services["net-transparent"].healthcheck.test[2:][]' \
            "${root}/compose.json") || return 1
        mapfile -t healthArgs <<<"${health}"
        [[ "${#healthArgs[@]}" -ge 2 ]] &&
            docker exec "${ids}" /usr/local/bin/padm-entrypoint "${healthArgs[@]}" </dev/null || {
            dockerError 'TProxy/Redirect 状态或内核规则归属漂移，未执行操作'
            return 1
        }
    fi
    printf '%s\n' "${ids}"
)

dockerTProxyDisablePrepare() {
    local nextSpec=$1 restoreMode=${2:-normal} root ids enabled=false corrupt=0 before mode audited path command
    local -a commandArgs=()
    case "${restoreMode}" in normal|restore) ;; *) return 1 ;; esac
    jq -e 'type == "object" and (.host_integrations | type == "array")' "${nextSpec}" >/dev/null || return 1
    root=$(dockerInstallRoot) || return 1
    for path in tproxy redirect; do
        dockerTrafficSafePath "${root}" "${root}/data/net/transparent/${path}.state" || return 1
    done
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=net-transparent \
        --filter label=com.docker.compose.oneoff=False) || return 1
    if [[ -e "${root}/config/spec.json" || -L "${root}/config/spec.json" ]]; then
        dockerTrafficSafePath "${root}" "${root}/config/spec.json" &&
            [[ -f "${root}/config/spec.json" && ! -L "${root}/config/spec.json" ]] || return 1
        enabled=$(jq -er '
          if type == "object" and (.host_integrations | type == "array")
          then any(.host_integrations[]; .type == "tproxy" or .type == "redirect") | tostring
          else error("invalid transparent specification") end
        ' "${root}/config/spec.json") || {
            [[ "${restoreMode}" == restore ]] || return 1
            enabled=false corrupt=1
        }
    fi
    if [[ -e "${root}/deployment.json" || -L "${root}/deployment.json" ||
        -e "${root}/compose.json" || -L "${root}/compose.json" ]]; then
        dockerTrafficSafePath "${root}" "${root}/deployment.json" &&
            [[ -f "${root}/deployment.json" && ! -L "${root}/deployment.json" ]] &&
            dockerTrafficSafePath "${root}" "${root}/compose.json" &&
            [[ -f "${root}/compose.json" && ! -L "${root}/compose.json" ]] &&
            jq -en --slurpfile deployment "${root}/deployment.json" \
                --slurpfile compose "${root}/compose.json" --argjson enabled "${enabled}" '
              ($deployment | length) == 1 and ($compose | length) == 1 and
              ($deployment[0].host_integrations | type == "array") and
              any($deployment[0].host_integrations[]; .type == "tproxy" or .type == "redirect") == $enabled and
              ($compose[0].services | type == "object") and
              ($compose[0].services | has("net-transparent")) == $enabled
            ' >/dev/null || {
            dockerError '旧规格、部署或编排的 TProxy/Redirect 状态不一致，未修改配置'
            return 1
        }
    else
        [[ "${enabled}" == false && "${corrupt}" == 0 ]] || return 1
    fi
    if [[ "${enabled}" == false ]]; then
        [[ -z "${ids}" && ! -e "${root}/data/net/transparent/tproxy.state" &&
            ! -L "${root}/data/net/transparent/tproxy.state" &&
            ! -e "${root}/data/net/transparent/redirect.state" &&
            ! -L "${root}/data/net/transparent/redirect.state" ]] || {
            dockerError '存在未审计的 TProxy/Redirect 容器或状态，保留现场并拒绝修改配置'
            return 1
        }
        return 0
    fi
    dockerTProxyConfigurationCheck owner || return 1
    command=$(jq -er '.services["net-transparent"].command[]' "${root}/compose.json") || return 1
    mapfile -t commandArgs <<<"${command}"
    [[ "${#commandArgs[@]}" -ge 2 ]] || return 1
    if [[ -n "${ids}" ]]; then
        [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
        before=$(docker container inspect "${ids}") || return 1
        mode=$(jq -er --arg id "${ids}" '
          if length == 1 and (.[0].Id | type == "string" and startswith($id)) then
            if .[0].State.Running == true then "running"
            elif .[0].State.Running == false then "exited"
            else error("unknown container state") end
          else error("container identity changed") end
        ' <<<"${before}") || return 1
        audited=$(dockerTProxyContainer "${mode}" owner) && [[ "${audited}" == "${ids}" ]] || return 1
        # 旧配置仍完整时只停止刚审计的 CID，异常退出不能借恢复覆盖规则证据。
        [[ "${mode}" != running ]] || docker stop "${ids}" >/dev/null || return 1
        audited=$(dockerTProxyContainer exited owner) && [[ "${audited}" == "${ids}" ]] || return 1
    fi
    [[ ! -e "${root}/data/net/transparent/tproxy.state" &&
        ! -L "${root}/data/net/transparent/tproxy.state" &&
        ! -e "${root}/data/net/transparent/redirect.state" &&
        ! -L "${root}/data/net/transparent/redirect.state" ]] &&
        dockerComposeExecute run --rm --no-deps net-transparent \
            preflight "${commandArgs[@]}" unowned >/dev/null || {
        dockerError 'TProxy/Redirect 停止后仍有状态或规则，保留旧配置与恢复证据'
        return 1
    }
    [[ -z "${ids}" ]] || docker rm "${ids}" >/dev/null
}

dockerTunConfigurationCheck() {
    local root path
    root=$(dockerInstallRoot) || return 1
    for path in config/spec.json deployment.json images.env compose.json data/net/transparent; do
        dockerTrafficSafePath "${root}" "${root}/${path}" || return 1
    done
    dockerComposeFile >/dev/null &&
        dockerManagedSpecMatchesDeployment "${root}/config/spec.json" \
            "${root}/deployment.json" "${root}/images.env" &&
        cmp -s -- "${root}/compose.json" \
            <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}") &&
        jq -e 'any(.host_integrations[]; .type == "tun")' \
            "${root}/config/spec.json" >/dev/null || {
        dockerError 'TUN 规格、部署或编排漂移，未执行操作'
        return 1
    }
}

dockerTunContainer() (
    local root ids container mode=${1:-running} verification=${2:-audit} cid started
    [[ "$#" -le 2 && ( "${mode}" == running || "${mode}" == exited ) &&
        ( "${verification}" == audit || "${verification}" == metadata || "${verification}" == transition ) ]] || return 1
    root=$(dockerInstallRoot) || return 1
    if [[ "${verification}" == transition ]]; then
        jq -e '.core.type == "sing-box" and .core.secondary_type == null and
          all(.host_integrations[]; .type != "tun")' "${root}/config/spec.json" >/dev/null &&
            dockerManagedSpecMatchesDeployment "${root}/config/spec.json" \
                "${root}/deployment.json" "${root}/images.env" &&
            cmp -s -- "${root}/compose.json" \
                <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}") || return 1
    else
        dockerTunConfigurationCheck || return 1
    fi
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=sing-box \
        --filter label=com.docker.compose.oneoff=False) || return 1
    [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
    container=$(docker container inspect "${ids}") || return 1
    jq -e --arg root "${root}" --arg mode "${mode}" --arg id "${ids}" --arg verification "${verification}" \
        --slurpfile spec "${root}/config/spec.json" --slurpfile compose "${root}/compose.json" '
      def bindings:
        map(capture("^(?<host>0\\.0\\.0\\.0|\\[::\\]):(?<public>[0-9]+):(?<private>[0-9]+)/(?<proto>tcp|udp)$") |
          {key:(.private + "/" + .proto),
           value:{HostIp:(.host | if . == "[::]" then "::" else . end),HostPort:.public}}) |
        group_by(.key) | map({key:.[0].key,value:map(.value) | sort_by(.HostIp,.HostPort)}) | from_entries;
      length == 1 and (.[0] as $c | $c.Config.Labels as $labels |
        $compose[0].services["sing-box"] as $service |
        ($c.Id | type == "string" and test("^[a-f0-9]{64}$") and startswith($id)) and
        ($c.State.StartedAt | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")) and
        $c.State.Restarting == false and $c.State.Paused == false and $c.State.Dead == false and
        $c.State.OOMKilled == false and $c.State.Error == "" and
        (if $mode == "running" then $c.State.Running == true and $c.State.Status == "running"
         else $c.State.Running == false and $c.State.Status == "exited" and $c.State.ExitCode == 0 end) and
        $labels["com.docker.compose.project"] == "padm-docker" and
        $labels["com.docker.compose.project.working_dir"] == $root and
        $labels["com.docker.compose.project.config_files"] == ($root + "/compose.json") and
        $labels["com.docker.compose.service"] == "sing-box" and
        $labels["com.docker.compose.oneoff"] == "False" and
        all($service.labels | to_entries[]; $labels[.key] == .value) and
        $c.Config.Image == $spec[0].images["sing-box"] and
        $c.Config.Cmd == ["run", "-D", "/var/lib/padm/sing-box", "-c", "/etc/padm/sing-box/config.json"] and
        $c.Config.Entrypoint == ["/usr/local/bin/sing-box"] and
        $c.Config.User == ($service.user // "10001:10001") and
        $c.Config.Healthcheck.Test == $service.healthcheck.test and
        $c.HostConfig.NetworkMode == ($service.network_mode //
          $compose[0].networks[($service.networks[0] // "default")].name) and
        $c.HostConfig.Init == $service.init and
        ($verification == "transition" or $service.restart == "no") and
        $c.HostConfig.RestartPolicy.Name == $service.restart and
        $c.HostConfig.ReadonlyRootfs == $service.read_only and $c.HostConfig.Privileged == false and
        $c.HostConfig.PidsLimit == $service.pids_limit and
        (($c.HostConfig.PortBindings // {}) | with_entries(.value |= sort_by(.HostIp,.HostPort))) ==
          (($service.ports // []) | bindings) and
        ($c.HostConfig.CapAdd // [] | map(sub("^CAP_"; "")) | sort) == ($service.cap_add // [] | sort) and
        ($c.HostConfig.CapDrop | map(sub("^CAP_"; "")) | sort) == ($service.cap_drop | sort) and
        $c.HostConfig.SecurityOpt == $service.security_opt and
        ($c.HostConfig.Devices // []) ==
          [($service.devices // [])[] | {PathOnHost:.source,PathInContainer:.target,CgroupPermissions:.permissions}] and
        $c.HostConfig.LogConfig.Type == $service.logging.driver and
        $c.HostConfig.LogConfig.Config == $service.logging.options and
        all($c.Mounts[]; .Type == "bind") and
        (($c.HostConfig.Tmpfs // {}) | keys | sort) ==
          ([$service.tmpfs[] | split(":")[0]] | sort) and
        ($c.Mounts | map({source:.Source,target:.Destination,read_only:(.RW | not)}) | sort_by(.target)) ==
          ($service.volumes | map({source:(.source | sub("^\\$\\{PADM_DOCKER_ROOT\\}"; $root)),
            target,read_only}) | sort_by(.target)))
    ' <<<"${container}" >/dev/null || {
        dockerError 'TUN 容器状态或归属漂移，未执行操作'
        return 1
    }
    cid=$(jq -er '.[0].Id' <<<"${container}") &&
        started=$(jq -er '.[0].State.StartedAt' <<<"${container}") || return 1
    if [[ "${verification}" == audit ]]; then
        dockerComposeExecute run --rm --no-deps net-tun-check \
            tun-resources audit "${cid}" "${started}" >/dev/null || {
            dockerError 'TUN 状态或内核资源归属漂移，未执行操作'
            return 1
        }
    fi
    printf '%s\n' "${cid}"
)

dockerTunTransitionPrepare() {
    local nextSpec=$1 root ids container mode cid
    jq -e 'any(.host_integrations[]; .type == "tun")' "${nextSpec}" >/dev/null || return 0
    root=$(dockerInstallRoot) || return 1
    [[ -e "${root}/config/spec.json" ]] || return 0
    jq -e 'any(.host_integrations[]; .type == "tun")' "${root}/config/spec.json" >/dev/null && return 0
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=sing-box \
        --filter label=com.docker.compose.oneoff=False) || return 1
    [[ -n "${ids}" ]] || return 0
    [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
    container=$(docker container inspect "${ids}") || return 1
    mode=$(jq -er 'if length == 1 then
      if .[0].State.Running then "running" else "exited" end
      else error("nonunique container") end' <<<"${container}") || return 1
    cid=$(dockerTunContainer "${mode}" transition) && [[ "${cid}" == "${ids}"* ]] || return 1
    [[ "${mode}" != running ]] || docker stop "${cid}" >/dev/null || return 1
    DOCKER_CONFIG_SWITCHED=1
    docker rm "${cid}" >/dev/null
}

dockerTunMarkLayout() {
    local version
    version=$(dockerSingBoxCompatVersion "$1") || return 1
    # 1.14.5/6 使用 0x2027；1.14.7 起的受支持布局使用 0x2025。
    version=${version#v}
    case "${version%-padm.*}" in
    1.14.[2-4]) printf '%s\n' legacy ;;
    1.14.[56])
        [[ "${2:-}" != cleanup ]] || { printf '%s\n' unknown; return; }
        dockerError 'sing-box 1.14.5/1.14.6 的 TUN 标记布局尚未验证，拒绝启动目标'
        return 1 ;;
    1.14.[7-9]|1.14.1[0-2]|1.15.0-beta.7) printf '%s\n' masked ;;
    *)
        if [[ -z "${version}" && "${2:-}" == restore ]]; then
            dockerError '无法从本地 sing-box 目标镜像确认 TUN 布局，按严格掩码规则预检'
        fi
        printf '%s\n' unknown ;;
    esac
}

dockerTunBackupCheck() {
    local backup=$1 root=$2 spec="${1}/config/spec.json" expected
    # 回滚的版本探测也会执行备份编排，须先核对镜像和全部挂载根。
    expected=$(dockerGenerateImagesEnv "${spec}" /dev/stdout "${root}") &&
        cmp -s -- <(LC_ALL=C sort "${backup}/images.env") <(LC_ALL=C sort <<<"${expected}") &&
        cmp -s -- "${backup}/compose.json" <(dockerGenerateCompose "${spec}" /dev/stdout "${backup}") || {
        dockerError 'TUN 恢复编排、镜像或挂载根不受管，尚未停止或修改服务'
        return 1
    }
}

dockerTunRestorePreflight() (
    local backup=$1 root=$2 layout=$3 mount directory image
    local -a layoutArgs=() preflightArgs=(--masked)
    # 透明代理的受管规则尚在使用，由对应停用入口先核验归属和清理基线。
    if dockerCurrentOwnsHostIntegration tun || dockerCurrentOwnsHostIntegration tproxy ||
        dockerCurrentOwnsHostIntegration redirect; then
        return 0
    fi
    dockerTrafficSafePath "${root}" "${root}/data/net/transparent/tun.state" &&
        [[ ! -e "${root}/data/net/transparent/tun.state" ]] || return 1
    image=$(jq -er '.images["sing-box"]' "${backup}/config/spec.json") &&
        docker image inspect --format '{{.Id}}' "${image}" >/dev/null || return 1
    mount=$(dockerTunBundledHelperMount) || return 1
    # 普通部署没有在线归属目录，预置私有锁供只读检查，不创建或接管宿主状态。
    directory=$(mktemp -d "${root}/.tun-preflight.XXXXXX") || return 1
    trap 'rm -f -- "${directory}/.tun.lock"; rmdir -- "${directory}"' EXIT
    (umask 077; : >"${directory}/.tun.lock") || return 1
    if [[ "${layout}" == legacy ]]; then
        layoutArgs=(--env PADM_TUN_LEGACY_MARKS=1)
        preflightArgs=()
    fi
    dockerCandidateCompose "${backup}" run --rm --no-deps --pull never \
        --volume "${directory}:/var/lib/padm/net:ro" --volume "${mount}" "${layoutArgs[@]}" \
        net-tun-check tun-resources preflight "${preflightArgs[@]}" >/dev/null
)

dockerTunStartPrepare() {
    local root token ids layout
    local -a layoutArgs=()
    DOCKER_TUN_START_TOKEN=
    root=$(dockerInstallRoot) || return 1
    dockerTunConfigurationCheck || return 1
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=sing-box \
        --filter label=com.docker.compose.oneoff=False) || return 1
    [[ -z "${ids}" ]] || {
        dockerError 'TUN 启动前仍有核心容器，未覆盖归属证据'
        return 1
    }
    layout=$(dockerTunMarkLayout "${root}/config/spec.json") || return 1
    if [[ "${layout}" == legacy ]]; then
        layoutArgs=(--env PADM_TUN_LEGACY_MARKS=1)
    fi
    token=$(dockerComposeExecute run --rm --no-deps "${layoutArgs[@]}" net-tun-check tun-resources capture) &&
        [[ "${token}" =~ ^[a-f0-9]{32}$ ]] || return 1
    DOCKER_TUN_START_TOKEN=${token}
}

dockerTunStartVerify() {
    local cid started attempt failure=
    [[ "${DOCKER_TUN_START_TOKEN:-}" =~ ^[a-f0-9]{32}$ ]] || return 1
    cid=$(dockerTunContainer running metadata) &&
        started=$(docker container inspect --format '{{.State.StartedAt}}' "${cid}") || return 1
    # 核心健康仅校验配置；短暂等待接口和规则全部就绪，失败不停止或认领现场。
    for attempt in 1 2 3 4 5; do
        if failure=$(dockerComposeExecute run --rm --no-deps net-tun-check \
            tun-resources bind "${cid}" "${started}" "${DOCKER_TUN_START_TOKEN}" 2>&1); then
            DOCKER_TUN_START_TOKEN=
            dockerTunContainer running >/dev/null
            return
        fi
        [[ "${attempt}" == 5 ]] || sleep 1
    done
    [[ -z "${failure}" ]] || printf '%s\n' "${failure}" >&2
    dockerError 'TUN 启动资源未通过完整归属证明，保留现场'
    return 1
}

dockerTunStartAbort() {
    local ids cid started
    [[ -n "${DOCKER_TUN_START_TOKEN:-}" ]] || return 0
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=sing-box \
        --filter label=com.docker.compose.oneoff=False) || return 1
    [[ "${DOCKER_TUN_START_TOKEN}" =~ ^[a-f0-9]{32}$ ]] || return 1
    if [[ -n "${ids}" ]]; then
        [[ "${1:-}" == exited && "${ids}" =~ ^[a-f0-9]{12,64}$ ]] &&
            started=$(docker container inspect --format '{{.State.StartedAt}}' "${ids}") &&
            cid=$(dockerTunContainer exited metadata) && [[ "${cid}" == "${ids}"* ]] &&
            dockerTunCleanupExited "${cid}" "${started}" "${DOCKER_TUN_START_TOKEN}" || {
            dockerError 'TUN 启动失败后无法安全回收剩余容器，保留现场'
            return 1
        }
    else
        dockerTunCleanupAbsent "${DOCKER_TUN_START_TOKEN}" || return 1
    fi
    DOCKER_TUN_START_TOKEN=
}

dockerTunBundledHelperMount() {
    local helper="${DOCKER_BUNDLE_SOURCE_ROOT}/docker/images/net/tun-resources.py"
    [[ -f "${helper}" && "${helper}" != *:* ]] &&
        dockerTrafficSafePath "${DOCKER_BUNDLE_SOURCE_ROOT}" "${helper}" || return 1
    printf '%s\n' "${helper}:/usr/local/lib/padm/tun-resources.py:ro"
}

dockerTunCleanupRun() {
    local mount
    # 清理协议来自当前已校验的 bundle，旧网络镜像仍提供相同的运行环境。
    mount=$(dockerTunBundledHelperMount) || return 1
    dockerComposeExecute run --rm --no-deps --volume "${mount}" net-tun-check tun-resources "$@"
}

dockerTunCleanupFinish() {
    local cid=$1 remaining
    [[ "${cid}" =~ ^[a-f0-9]{64}$ ]] &&
        remaining=$(docker ps -aq --no-trunc --filter "id=${cid}") && [[ -z "${remaining}" ]] &&
        dockerTunCleanupRun finish-cleanup "${cid}" >/dev/null || {
        dockerError 'TUN 容器缺席或内核基线未得到确认，保留归属证据'
        return 1
    }
}

dockerTunCleanupAbsent() {
    local target ids
    target=$(dockerTunCleanupRun cleanup-target "$@") &&
        ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
            --filter label=com.docker.compose.service=sing-box \
            --filter label=com.docker.compose.oneoff=False) && [[ -z "${ids}" ]] || return 1
    if [[ "${target}" == intent ]]; then
        dockerTunCleanupRun abort "$@" >/dev/null
    else
        dockerTunCleanupFinish "${target}"
    fi
}

dockerTunCleanupContainerMatches() {
    local cid=$1 started=$2 current
    current=$(dockerTunContainer exited metadata) && [[ "${current}" == "${cid}" ]] &&
        [[ "$(docker container inspect --format '{{.State.StartedAt}}' "${cid}")" == "${started}" ]]
}

dockerTunCleanupExited() {
    local cid=$1 started=$2
    shift 2
    dockerTunCleanupContainerMatches "${cid}" "${started}" &&
        dockerTunCleanupRun prepare-cleanup "${cid}" "${started}" "$@" >/dev/null &&
        dockerTunCleanupContainerMatches "${cid}" "${started}" || {
        dockerError 'TUN 退出容器或内核基线核验失败，保留配置与归属证据'
        return 1
    }
    docker rm "${cid}" >/dev/null || {
        dockerError 'TUN 容器删除失败，保留归属证据供下次重试'
        return 1
    }
    dockerTunCleanupFinish "${cid}"
}

dockerTunDisablePrepare() {
    local nextSpec=$1 restoreMode=${2:-normal} root path enabled=false deployed=false composed=false
    local ids before mode cid started targetLayout=${3:-} stateCleared=false
    local -a layoutArgs=() preflightArgs=() cleanupArgs=()
    case "${restoreMode}" in normal|install|restart|restore) ;; *) return 1 ;; esac
    jq -e 'type == "object" and (.host_integrations | type == "array")' "${nextSpec}" >/dev/null || return 1
    root=$(dockerInstallRoot) || return 1
    for path in config/spec.json deployment.json compose.json data/net/transparent/tun.state; do
        dockerTrafficSafePath "${root}" "${root}/${path}" || return 1
    done
    if [[ ! -e "${root}/data/net/transparent/tun.state" ]] &&
        ! jq -e 'any(.host_integrations[]?; .type == "tun")' \
            "${root}/config/spec.json" >/dev/null 2>&1 &&
        ! jq -e 'any(.host_integrations[]?; .type == "tun")' \
            "${root}/deployment.json" >/dev/null 2>&1 &&
        ! jq -e '.services | has("net-tun-check")' "${root}/compose.json" >/dev/null 2>&1; then
        return 0
    fi
    if [[ -e "${root}/config/spec.json" ]]; then
        enabled=$(jq -er 'if type == "object" and (.host_integrations | type == "array")
          then any(.host_integrations[]; .type == "tun") | tostring else error("invalid specification") end' \
            "${root}/config/spec.json") || return 1
    fi
    if [[ -e "${root}/deployment.json" ]]; then
        deployed=$(jq -er 'if type == "object" and (.host_integrations | type == "array")
          then any(.host_integrations[]; .type == "tun") | tostring else error("invalid deployment") end' \
            "${root}/deployment.json") || return 1
    fi
    if [[ -e "${root}/compose.json" ]]; then
        composed=$(jq -er 'if .services | type == "object"
          then .services | has("net-tun-check") | tostring else error("invalid compose") end' \
            "${root}/compose.json") || return 1
    fi
    [[ "${enabled}" == "${deployed}" && "${enabled}" == "${composed}" ]] || {
        dockerError '旧规格、部署或编排的 TUN 状态不一致，未修改配置'
        return 1
    }
    if [[ "${enabled}" == false ]]; then
        [[ ! -e "${root}/data/net/transparent/tun.state" ]] || {
            dockerError '存在未审计的 TUN 状态，保留现场并拒绝修改配置'
            return 1
        }
        return 0
    fi
    dockerTunConfigurationCheck || return 1
    if [[ -z "${targetLayout}" && ( "${restoreMode}" == restart || "${restoreMode}" == restore ) ]] &&
        jq -e 'any(.host_integrations[]; .type == "tun")' "${nextSpec}" >/dev/null; then
        targetLayout=$(dockerTunMarkLayout "${nextSpec}" "${restoreMode}") || return "${PADM_DOCKER_RC_STATE}"
    fi
    if [[ "${targetLayout}" == legacy ]]; then
        layoutArgs=(--env PADM_TUN_LEGACY_MARKS=1)
    elif [[ "${targetLayout}" == unknown ||
        ( "${targetLayout}" == masked && "$(dockerTunMarkLayout "${root}/config/spec.json" cleanup)" != masked ) ]]; then
        # 已审计的同布局核心继续兼容旧 helper。切换到掩码时必须明确使用新检查。
        preflightArgs=(--masked)
    fi
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
        --filter label=com.docker.compose.service=sing-box \
        --filter label=com.docker.compose.oneoff=False) || return 1
    if [[ -z "${ids}" ]]; then
        if [[ -e "${root}/data/net/transparent/tun.state" ]]; then
            [[ -z "${DOCKER_TUN_START_TOKEN:-}" ]] || cleanupArgs=("${DOCKER_TUN_START_TOKEN}")
            dockerTunCleanupAbsent "${cleanupArgs[@]}" || return 1
            DOCKER_TUN_START_TOKEN=
            stateCleared=true
        fi
        if [[ -z "${targetLayout}" && "$(dockerTunMarkLayout "${root}/config/spec.json" cleanup)" == legacy ]]; then
            layoutArgs=(--env PADM_TUN_LEGACY_MARKS=1)
        fi
        if dockerComposeExecute run --rm --no-deps "${layoutArgs[@]}" net-tun-check \
            tun-resources preflight "${preflightArgs[@]}" >/dev/null; then
            return 0
        fi
        [[ "${restoreMode}" != restore || "${stateCleared}" == true ]] || return "${PADM_DOCKER_RC_STATE}"
        return 1
    fi
    [[ "${ids}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
    before=$(docker container inspect "${ids}") || return 1
    mode=$(jq -er 'if length == 1 then
      if .[0].State.Running == true then "running"
      elif .[0].State.Running == false then "exited" else error("unknown container state") end
      else error("nonunique container") end' <<<"${before}") || return 1
    started=$(jq -er '.[0].State.StartedAt' <<<"${before}") || return 1
    if [[ "${mode}" == running ]]; then
        cid=$(dockerTunContainer running) && [[ "${cid}" == "${ids}"* ]] || return 1
        # 重启和恢复继续启用 TUN 时，停服前核验目标核心能否使用清理后的基线。
        if [[ -n "${targetLayout}" ]]; then
            dockerComposeExecute run --rm --no-deps "${layoutArgs[@]}" net-tun-check \
                tun-resources preflight "${preflightArgs[@]}" >/dev/null || return "${PADM_DOCKER_RC_STATE}"
        fi
        [[ "$(docker container inspect --format '{{.State.StartedAt}}' "${cid}")" == "${started}" ]] || return 1
        # 资源证明仍有效时仅停止该 CID；漂移或异常退出不借恢复清除现场。
        docker stop "${cid}" >/dev/null || return 1
        # 后续清理失败也需要由配置事务补偿，不能等到删除容器后才登记。
        [[ "${restoreMode}" != install ]] || DOCKER_CONFIG_SWITCHED=1
    else
        cid=$(dockerTunContainer exited metadata) && [[ "${cid}" == "${ids}"* ]] || return 1
        if [[ "${restoreMode}" == restore && -n "${DOCKER_TUN_START_TOKEN:-}" ]]; then
            cleanupArgs=("${DOCKER_TUN_START_TOKEN}")
        fi
    fi
    dockerTunCleanupExited "${cid}" "${started}" "${cleanupArgs[@]}" || return 1
    if ((${#cleanupArgs[@]})); then
        DOCKER_TUN_START_TOKEN=
    fi
}

dockerSshLogFileReadable() {
    local path=${1:-} parent metadata owner mode
    [[ "$#" -eq 1 && "${path}" == /* && -f "${path}" && ! -L "${path}" && -r "${path}" ]] || return 1
    parent=${path%/*}
    while [[ -n "${parent}" && "${parent}" != / ]]; do
        [[ -d "${parent}" && ! -L "${parent}" ]] || return 1
        parent=${parent%/*}
    done
    metadata=$(stat -c '%u %a' -- "${path}" 2>/dev/null) || return 1
    read -r owner mode <<<"${metadata}"
    [[ "${owner}" == 0 && "${mode}" =~ ^[0-7]{1,4}$ && -f "${path}" && ! -L "${path}" ]] &&
        (( (8#${mode} & 8#22) == 0 ))
}

dockerSshFixedLogCandidates() {
    local auth=false secure=false
    dockerSshLogFileReadable /var/log/auth.log && auth=true
    dockerSshLogFileReadable /var/log/secure && secure=true
    jq -cn --argjson auth "${auth}" --argjson secure "${secure}" \
        '{auth_log:$auth,secure:$secure}'
}

dockerSshLogCandidates() {
    local journal=false records files
    # 历史记录只证明日志可读，不证明当前客户端来源；正文不进入输出。
    if command -v journalctl >/dev/null 2>&1 &&
        records=$(journalctl --quiet --no-pager --boot --output=json --lines=1 _COMM=sshd _COMM=sshd-session 2>/dev/null) &&
        jq -se 'length == 1 and (.[0] | type == "object" and
          (._COMM == "sshd" or ._COMM == "sshd-session") and
          (.MESSAGE | type == "string"))' <<<"${records}" >/dev/null 2>&1; then
        journal=true
    fi
    files=$(dockerSshFixedLogCandidates) || return 1
    jq -cn --argjson files "${files}" --argjson journal "${journal}" \
        '$files + {systemd:$journal}'
}

dockerSshPreflight() {
    local output=${1:-} tool config listeners configured observed candidates result
    [[ "$#" -eq 0 || ( "$#" -eq 1 && "${output}" == --json ) ]] || return "${PADM_DOCKER_RC_USAGE}"
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    for tool in sshd ss awk stat; do
        dockerRequireCommand "${tool}" || return "${PADM_DOCKER_RC_HOST}"
    done
    config=$(sshd -T 2>/dev/null) || {
        dockerError '无法读取宿主 SSH 默认配置端口'
        return "${PADM_DOCKER_RC_HOST}"
    }
    configured=$(set -o pipefail; awk '
      $1 == "port" {
        if (NF != 2 || $2 !~ /^[0-9]+$/ || $2 + 0 < 1 || $2 + 0 > 65535) exit 1
        printf "%d\n", $2 + 0
        count++
      }
      END { if (!count) exit 1 }
    ' <<<"${config}" | jq -sc 'unique | sort') || {
        dockerError '宿主 SSH 默认配置端口为空或非法'
        return "${PADM_DOCKER_RC_HOST}"
    }
    listeners=$(ss -H -ltnp 2>/dev/null) || {
        dockerError '无法读取宿主 SSH TCP 监听'
        return "${PADM_DOCKER_RC_HOST}"
    }
    observed=$(set -o pipefail; awk -v expected="${configured//[\[\] ]/}" '
      BEGIN {
        split(expected, values, ",")
        for (i in values) if (values[i] != "") wanted[values[i] + 0] = 1
      }
      {
        owned=$NF ~ /^users:\(\("sshd",pid=[1-9][0-9]*,fd=[0-9]+\)(,\("sshd",pid=[1-9][0-9]*,fd=[0-9]+\))*\)$/
        if ($1 != "LISTEN" || $4 !~ /:[0-9]+$/) {
          if (owned) exit 1
          next
        }
        port=$4
        sub(/^.*:/, "", port)
        if (port + 0 < 1 || port + 0 > 65535) exit 1
        port += 0
        if (wanted[port] && !owned) exit 1
        if (owned) {
          seen[port] = 1
          printf "%d\n", port
        }
      }
      END {
        for (port in wanted) if (!seen[port]) exit 1
      }
    ' <<<"${listeners}" | jq -sc 'unique | sort') || {
        dockerError '宿主没有可核验的 sshd TCP 监听'
        return "${PADM_DOCKER_RC_HOST}"
    }
    [[ "${configured}" == "${observed}" ]] || {
        dockerError '宿主 sshd 监听端口与默认配置端口不一致'
        return "${PADM_DOCKER_RC_HOST}"
    }
    candidates=$(dockerSshLogCandidates) &&
        jq -e 'any(.[]; . == true)' <<<"${candidates}" >/dev/null || {
        dockerError '未发现可读的宿主 SSH 候选日志'
        return "${PADM_DOCKER_RC_HOST}"
    }
    # 默认配置与端口集合相同，仍不能证明启动参数、端点地址族或实时来源。
    result=$(jq -cn --argjson configured "${configured}" --argjson observed "${observed}" \
        --argjson candidates "${candidates}" '{
          scope:"host-preflight-only",configured_default_ports:$configured,observed_sshd_ports:$observed,
          log_candidates:$candidates,candidate_backends:[
            if $candidates.systemd then "systemd" else empty end,
            if $candidates.auth_log or $candidates.secure then "polling" else empty end],
          source_verified:false,runtime_configuration_verified:false,jail_ready:false
        }') || return "${PADM_DOCKER_RC_HOST}"
    if [[ "${output}" == --json ]]; then
        printf '%s\n' "${result}"
    else
        jq -r '"宿主 SSH 只读预检（默认配置端口核对）",
          "默认配置端口: \(.configured_default_ports | map(tostring) | join(","))",
          "观察到的 sshd 端口: \(.observed_sshd_ports | map(tostring) | join(","))",
          "候选日志后端: \(.candidate_backends | join(","))",
          "实时来源未证明，运行配置未完整核验；本次预检不启用 SSH 防护。"' <<<"${result}"
    fi
}

dockerSshSourceWitness() (
    local LC_ALL=C
    local target=${1:-} port=${2:-} expected=${3:-} unit=${4:-} nonce tool helper
    local -a helperArgs=()
    [[ ( "$#" -eq 3 || "$#" -eq 4 ) && "${port}" =~ ^[1-9][0-9]{0,4}$ ]] &&
        ((port <= 65535)) || return "${PADM_DOCKER_RC_USAGE}"
    if [[ "$#" -eq 4 ]]; then
        [[ "${#unit}" -le 255 && "${unit}" =~ ^[A-Za-z0-9][A-Za-z0-9_.@:-]*\.service$ ]] ||
            return "${PADM_DOCKER_RC_USAGE}"
    fi
    target=$(dockerFail2banSourceAddress "${target}") &&
        expected=$(dockerFail2banSourceAddress "${expected}") || return "${PADM_DOCKER_RC_USAGE}"
    [[ ( "${target}" == *:* && "${expected}" == *:* ) ||
        ( "${target}" != *:* && "${expected}" != *:* ) ]] || return "${PADM_DOCKER_RC_USAGE}"
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    for tool in python3 ss ip journalctl; do
        dockerRequireCommand "${tool}" || return "${PADM_DOCKER_RC_HOST}"
    done
    helper="${DOCKER_BUNDLE_SOURCE_ROOT}/docker/lib/ssh-source.py"
    if [[ "$#" -eq 4 ]]; then
        dockerRequireCommand systemctl || return "${PADM_DOCKER_RC_HOST}"
        helper="${DOCKER_BUNDLE_SOURCE_ROOT}/docker/lib/ssh-journal.py"
        helperArgs=("${unit}")
    fi
    [[ -f "${helper}" && ! -L "${helper}" ]] || return "${PADM_DOCKER_RC_BUNDLE}"
    nonce=$(dockerSubscriptionRandomHex) &&
        [[ "${nonce}" =~ ^[a-f0-9]{48}$ ]] || return "${PADM_DOCKER_RC_STATE}"
    # 来源证明只读宿主，不保存跨事务凭证，也不取得部署锁或启用 jail。
    python3 -B "${helper}" "${helperArgs[@]}" "${target}" "${port}" "${expected}" "${nonce}"
)

dockerFail2banCommand() {
    local scope=ws type=fail2ban jail=padm-nginx
    local action=${1:-} address='' container
    local ports maxRetry findTime banTime required unit target port
    if [[ "${action}" == ssh ]]; then
        [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"
        action=$2
        shift 2
        case "${action}" in
        preflight) dockerSshPreflight "$@"; return $? ;;
        verify-source)
            [[ "$#" -eq 3 ]] || return "${PADM_DOCKER_RC_USAGE}"
            dockerSshSourceWitness "$@"
            return $?
            ;;
        verify-unit)
            [[ "$#" -eq 4 ]] || return "${PADM_DOCKER_RC_USAGE}"
            dockerSshSourceWitness "$2" "$3" "$4" "$1"
            return $?
            ;;
        status|unban|disable|enable|settings)
            scope=ssh type=fail2ban-ssh jail=padm-sshd
            ;;
        *) return "${PADM_DOCKER_RC_USAGE}" ;;
        esac
        set -- "${action}" "$@"
    fi
    if [[ "${action}" == control ]]; then
        shift
        scope=control type=fail2ban-control jail=padm-control action=${1:-}
    fi
    [[ "$#" -gt 0 ]] && shift
    case "${action}" in
    status) [[ "$#" -eq 0 ]] || return "${PADM_DOCKER_RC_USAGE}" ;;
    verify-source)
        [[ "${scope}" == ws ]] || return "${PADM_DOCKER_RC_USAGE}"
        [[ "$#" -eq 2 ]] || return "${PADM_DOCKER_RC_USAGE}"
        dockerFail2banSourceAddress "$2" >/dev/null || return "${PADM_DOCKER_RC_USAGE}"
        dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
        dockerLockInstalledDeployment || return $?
        dockerFail2banSourceWitness "$@" || return "${PADM_DOCKER_RC_STATE}"
        return 0
        ;;
    disable)
        if ! [[ "$#" -eq 0 || ( "$#" -eq 1 && "$1" == --preview ) ||
            ( "$#" -eq 2 && "$1" == --confirm && "$2" == PADM-DOCKER-EDIT ) ]]; then
            return "${PADM_DOCKER_RC_USAGE}"
        fi
        dockerEditCommand "--${type}-off" "$@"
        return $?
        ;;
    enable|settings)
        required=3
        [[ "${scope}" != ws ]] || required=4
        [[ "${scope}" != ssh ]] || required=6
        [[ "$#" -ge "${required}" ]] || return "${PADM_DOCKER_RC_USAGE}"
        if [[ "${scope}" == ws ]]; then ports=$1; shift; fi
        if [[ "${scope}" == ssh ]]; then unit=$1 target=$2 port=$3; shift 3; fi
        maxRetry=$1 findTime=$2 banTime=$3
        shift 3
        if ! [[ "$#" -eq 0 || ( "$#" -eq 1 && "$1" == --preview ) ||
            ( "$#" -eq 2 && "$1" == --confirm && "$2" == PADM-DOCKER-EDIT ) ]]; then
            return "${PADM_DOCKER_RC_USAGE}"
        fi
        if [[ "${scope}" == ws ]]; then
            dockerEditCommand "--${type}-${action}" "${ports}" "${maxRetry}" \
                "${findTime}" "${banTime}" "$@"
        elif [[ "${scope}" == ssh ]]; then
            dockerEditCommand "--${type}-${action}" "${unit}" "${target}" "${port}" \
                "${maxRetry}" "${findTime}" "${banTime}" "$@"
        else
            dockerEditCommand "--${type}-${action}" "${maxRetry}" "${findTime}" "${banTime}" "$@"
        fi
        return $?
        ;;
    unban)
        [[ "$#" -eq 1 ]] || return "${PADM_DOCKER_RC_USAGE}"
        address=$1
        dockerFail2banAddressIsValid "${address}" || {
            dockerError '解封只接受单个 IPv4/IPv6 字面地址，不接受 CIDR、zone 或选项'
            return "${PADM_DOCKER_RC_USAGE}"
        }
        [[ "${scope}" != control || "${address}" != *:* ]] || return "${PADM_DOCKER_RC_USAGE}"
        ;;
    *) return "${PADM_DOCKER_RC_USAGE}" ;;
    esac
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    dockerLockInstalledDeployment || return $?
    container=$(dockerFail2banContainer running "${scope}") || return "${PADM_DOCKER_RC_STATE}"
    # 只操作刚核验的运行容器和固定 jail，不能临时创建服务或触碰宿主全局规则。
    if [[ "${action}" == status ]]; then
        docker exec "${container}" fail2ban-client status "${jail}" </dev/null
    else
        docker exec "${container}" fail2ban-client set "${jail}" unbanip "${address}" </dev/null
    fi
}

dockerValidateHostIntegrations() {
    local specFile=$1 candidate=$2 ownership port mark ports family outputUid root metadata integrationTypes kind
    metadata=$(jq -r '[
      ([.host_integrations[].type] | join(",")),
      ([.host_integrations[] | select(.type == "fail2ban") | .settings.ports | join(",")] | join(",")),
      ([.host_integrations[] | select(.type == "tproxy" or .type == "redirect") | .settings.port | tostring] | join(",")),
      ([.host_integrations[] | select(.type == "tproxy") | .settings.mark | tostring] | join(",")),
      ([.host_integrations[] | select(.type == "tproxy" or .type == "redirect") | .settings.family // "ipv4"] | join(",")),
      ([.host_integrations[] | select(.type == "tproxy" or .type == "redirect") |
        if .settings.output_all == true then "all" else .settings.output_uid // empty | tostring end] | join(","))
    ] |
      if any(.[]; contains("|") or contains("\n") or contains("\r")) then
        error("宿主集成元数据包含非法分隔符")
      else join("|") end' "${specFile}") || return 1
    IFS='|' read -r integrationTypes ports port mark family outputUid <<<"${metadata}"
    if [[ ",${integrationTypes}," == *,wireguard,* ]]; then
        ownership=unowned
        local -a ownershipMount=()
        if dockerCurrentOwnsHostIntegration wireguard; then
            root=$(dockerInstallRoot) || return 1
            dockerTrafficSafePath "${root}" "${root}/data/net/wireguard" || return 1
            [[ -d "${root}/data/net/wireguard" ]] || return 1
            ownership=owned
            # 候选保持自己的配置，只读核对在线接口的当前归属。
            ownershipMount=(--volume "${root}/data/net/wireguard:/run/padm-wireguard-owner:ro")
        fi
        dockerCandidateCompose "${candidate}" run --rm --no-deps "${ownershipMount[@]}" net-wireguard \
            preflight wireguard /etc/wireguard/wg-padm.conf wg-padm "${ownership}" \
            /run/padm-wireguard-owner >/dev/null || {
            dockerError 'WireGuard 内核、配置或接口前置检查失败'
            return 1
        }
    fi
    if [[ ",${integrationTypes}," == *,fail2ban,* ]]; then
        ownership=unowned
        local -a ownershipMount=() ownershipArgs=("${ownership}")
        if dockerCurrentOwnsHostIntegration fail2ban; then
            root=$(dockerInstallRoot) || return 1
            dockerTrafficSafePath "${root}" "${root}/data/net/fail2ban" || return 1
            [[ -d "${root}/data/net/fail2ban" ]] || return 1
            ownership=owned
            ownershipMount=(--volume "${root}/data/net/fail2ban:/run/padm-fail2ban-owner:ro")
            ownershipArgs=("${ownership}" /run/padm-fail2ban-owner)
        fi
        dockerCandidateCompose "${candidate}" run --rm --no-deps "${ownershipMount[@]}" net-fail2ban \
            preflight fail2ban "${ports}" "${ownershipArgs[@]}" >/dev/null || {
            dockerError 'Fail2ban 配置、DOCKER-USER 链、日志或归属前置检查失败'
            return 1
        }
    fi
    if [[ ",${integrationTypes}," == *,fail2ban-control,* ]]; then
        # 候选不要求尚未启动的 WireGuard，也不运行 action；现场门禁在普通服务就绪后执行。
        dockerCandidateCompose "${candidate}" run --rm --no-deps net-fail2ban-control \
            exec sh -c 'set -eu
                cp -R /etc/fail2ban /tmp/padm-control-check
                sed -i "s|^logpath = /var/log/padm/control/auth.log$|logpath = /tmp/padm-control-auth.log|" \
                    /tmp/padm-control-check/jail.d/padm.local
                : > /tmp/padm-control-auth.log
                fail2ban-client -c /tmp/padm-control-check -t' >/dev/null || {
            dockerError '控制 Fail2ban 候选配置解析失败'
            return 1
        }
    fi
    if [[ ",${integrationTypes}," == *,fail2ban-ssh,* ]]; then
        # 候选只解析配置，collector 的宿主证明与日志在运行事务中创建。
        dockerCandidateCompose "${candidate}" run --rm --no-deps net-fail2ban-ssh \
            exec sh -c 'set -eu
                cp -R /etc/fail2ban /tmp/padm-ssh-check
                sed -i "s|^logpath = /run/padm/ssh-collector/auth.log$|logpath = /tmp/padm-ssh-auth.log|" \
                    /tmp/padm-ssh-check/jail.d/padm.local
                : > /tmp/padm-ssh-auth.log
                fail2ban-client -c /tmp/padm-ssh-check -t' >/dev/null || {
            dockerError 'SSH Fail2ban 候选配置解析失败'
            return 1
        }
    fi
    if [[ ",${integrationTypes}," == *,tun,* ]]; then
        local -a ownershipMount=() layoutArgs=() preflightArgs=()
        local tunLayout currentTunLayout
        root=$(dockerInstallRoot) || return 1
        tunLayout=$(dockerTunMarkLayout "${specFile}") || return 1
        if dockerCurrentOwnsHostIntegration tun; then
            dockerTunConfigurationCheck || return 1
            if [[ -e "${root}/data/net/transparent/tun.state" ||
                -L "${root}/data/net/transparent/tun.state" ]]; then
                dockerTunContainer running >/dev/null || return 1
                currentTunLayout=$(dockerTunMarkLayout "${root}/config/spec.json" cleanup) || return 1
                if [[ "${tunLayout}" == unknown || ( "${tunLayout}" == masked && "${currentTunLayout}" != masked ) ]]; then
                    preflightArgs=(--masked)
                fi
            fi
        fi
        if [[ -e "${root}/data/net/transparent/tun.state" ||
            -L "${root}/data/net/transparent/tun.state" ]] ||
            dockerCurrentOwnsHostIntegration tun; then
            dockerTrafficSafePath "${root}" "${root}/data/net/transparent" &&
                [[ -d "${root}/data/net/transparent" ]] || return 1
            # 归属证明留在在线目录；候选只读审计，不能复制 state 接管旧实例。
            ownershipMount=(--volume "${root}/data/net/transparent:/var/lib/padm/net:ro")
        fi
        if [[ "${tunLayout}" == legacy ]]; then
            layoutArgs=(--env PADM_TUN_LEGACY_MARKS=1)
        fi
        dockerCandidateCompose "${candidate}" run --rm --no-deps "${ownershipMount[@]}" "${layoutArgs[@]}" net-tun-check \
            tun-resources preflight "${preflightArgs[@]}" >/dev/null || {
            dockerError 'TUN 设备、内核资源或当前归属前置检查失败'
            return 1
        }
    fi
    if [[ ",${integrationTypes}," == *,tproxy,* || ",${integrationTypes}," == *,redirect,* ]]; then
        if [[ ",${integrationTypes}," == *,tproxy,* ]]; then kind=tproxy; else kind=redirect; fi
        ownership=unowned
        local -a ownershipMount=() ownershipArgs=("${ownership}") familyArgs=() commandArgs=("${port}")
        [[ "${kind}" != tproxy ]] || commandArgs+=("${mark}")
        [[ "${family}" == ipv4 ]] || familyArgs=("${family}")
        if [[ "${outputUid}" == all ]]; then familyArgs+=(--output-all)
        elif [[ -n "${outputUid}" ]]; then familyArgs+=(--output-uid "${outputUid}"); fi
        if dockerCurrentOwnsHostIntegration "${kind}"; then
            root=$(dockerInstallRoot) || return 1
            dockerTrafficSafePath "${root}" "${root}/data/net/transparent" || return 1
            [[ -d "${root}/data/net/transparent" ]] || return 1
            ownership=owned
            ownershipMount=(--volume "${root}/data/net/transparent:/run/padm-${kind}-owner:ro")
            ownershipArgs=("${ownership}" "/run/padm-${kind}-owner")
        fi
        dockerCandidateCompose "${candidate}" run --rm --no-deps "${ownershipMount[@]}" net-transparent \
            preflight "${kind}" "${commandArgs[@]}" "${familyArgs[@]}" "${ownershipArgs[@]}" >/dev/null || {
            dockerError 'TProxy/Redirect 转发、路由或防火墙前置检查失败'
            return 1
        }
    fi
}

dockerRealityMldsa65Validate() {
    local specFile=$1 image=$2 pairs
    pairs=$(jq -c '[.core.protocols[] | .reality | select(.mldsa65_seed != null) |
      {mldsa65_seed,mldsa65_verify}]' "${specFile}") || return 1
    [[ "${pairs}" != '[]' ]] || return 0
    # ML-DSA 的 PKCS8 seed 经 stdin 派生公钥，不使用会暴露秘密的 Xray -i 参数。
    printf '%s\n' "${pairs}" |
        docker run --rm -i --read-only --network none --log-driver none --cap-drop ALL \
            --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,nodev,size=8m \
            --label io.padm.mode=docker --label io.padm.project="${PADM_DOCKER_PROJECT}" \
            --entrypoint python3 "${image}" -c '
import base64
import json
import subprocess
import sys

def raw(value, length):
    decoded = base64.b64decode(value + "=" * (-len(value) % 4), altchars=b"-_", validate=True)
    if len(decoded) != length or base64.urlsafe_b64encode(decoded).decode().rstrip("=") != value:
        raise ValueError("ML-DSA 编码无效")
    return decoded

try:
    for pair in json.load(sys.stdin):
        seed = raw(pair["mldsa65_seed"], 32)
        public = raw(pair["mldsa65_verify"], 1952)
        result = subprocess.run(
            ["openssl", "pkey", "-inform", "DER", "-pubout", "-outform", "DER"],
            input=bytes.fromhex("3034020100300b060960864801650304031204228020") + seed,
            capture_output=True, check=True, timeout=10,
        ).stdout
        if result != bytes.fromhex("308207b2300b0609608648016503040312038207a100") + public:
            raise ValueError("ML-DSA 公私材料不匹配")
except Exception:
    sys.exit(1)
' >/dev/null 2>&1
}

dockerVlessEncryptionValidate() {
    local specFile=$1 image=$2 pairs
    pairs=$(jq -c '[.core.protocols[] | .vless_encryption | select(. != null)]' "${specFile}") || return 1
    [[ "${pairs}" != '[]' ]] || return 0
    # OpenSSL 从标准 PKCS8 seed 派生公钥，秘密只经标准输入，不用 Xray 的 -i 参数。
    printf '%s\n' "${pairs}" |
        docker run --rm -i --read-only --network none --cap-drop ALL \
            --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,nodev,size=8m \
            --label io.padm.mode=docker --label io.padm.project="${PADM_DOCKER_PROJECT}" \
            --entrypoint python3 "${image}" -c '
import base64
import json
import subprocess
import sys

def raw(value, length):
    value = value.rsplit(".", 1)[-1]
    decoded = base64.b64decode(value + "=" * (-len(value) % 4), altchars=b"-_", validate=True)
    if len(decoded) != length or base64.urlsafe_b64encode(decoded).decode().rstrip("=") != value:
        raise ValueError("密钥编码无效")
    return decoded

try:
    for pair in json.load(sys.stdin):
        seed = raw(pair["decryption"], 64)
        public = raw(pair["encryption"], 1184)
        result = subprocess.run(
            ["openssl", "pkey", "-inform", "DER", "-pubout", "-outform", "DER"],
            input=bytes.fromhex("3054020100300b060960864801650304040204428040") + seed,
            capture_output=True, check=True, timeout=10,
        ).stdout
        if result != bytes.fromhex("308204b2300b0609608648016503040402038204a100") + public:
            raise ValueError("加密公私材料不匹配")
except Exception:
    sys.exit(1)
' >/dev/null 2>&1
}

dockerValidateCandidate() {
    local specFile=$1 candidate=$2 core domain jsonFile image tlsDomains='' domains jsonPaths
    local metadata http01 hasSite hasTls subscriptionEnabled hasControl coreTypes nginxEnabled streamEnabled tlsDomain
    local -a cores=() jsonFiles=()
    local nginxCheckFile="${2}/compose.nginx-check.json" nginxStatus=0
    local -a nginxCheckArgs=()
    metadata=$(jq -r '
      . as $spec |
      ([.core.type, .core.secondary_type] | map(select(. != null))) as $cores |
      if all($cores[]; . == "xray" or . == "sing-box") then $spec
      else error("候选核心类型无效") end |
      [
      (.tls.http01 == true), has("site"), (.tls != null), .tls.domain, .images.ops,
      (.subscription.enabled == true), has("control"),
      ($cores | join(","))
    ] | map(tostring) |
      if any(.[]; contains("|") or contains("\n") or contains("\r")) then
        error("候选元数据包含非法分隔符")
      else join("|") end' "${specFile}") || return 1
    IFS='|' read -r http01 hasSite hasTls tlsDomain image subscriptionEnabled hasControl coreTypes <<<"${metadata}"
    IFS=',' read -r -a cores <<<"${coreTypes}"
    dockerRealityMldsa65Validate "${specFile}" "${image}" || {
        dockerError 'Reality ML-DSA-65 配对校验失败；需要支持 ML-DSA-65 的受信 ops OpenSSL'
        return 1
    }
    dockerVlessEncryptionValidate "${specFile}" "${image}" || {
        dockerError 'VLESS Encryption 配对校验失败；需要支持 ML-KEM-768 的受信 ops OpenSSL'
        return 1
    }
    if [[ "${http01}" == true ]]; then
        dockerAcmeWebrootTreeValidate "${candidate}" "${candidate}/data/acme-webroot" true || {
            dockerError '候选 ACME webroot 目录不安全或非空'
            return 1
        }
    fi
    if [[ -e "${candidate}/data/static" || -L "${candidate}/data/static" ]] ||
        [[ "${hasSite}" == true ]]; then
        dockerSiteStateValidate "${specFile}" "${candidate}" || {
            dockerError '候选站点目录或静态首页无效'
            return 1
        }
    fi
    jsonPaths=$(find "${candidate}/config" -type f -name '*.json' -print) || return 1
    while IFS= read -r jsonFile; do
        [[ -n "${jsonFile}" ]] || continue
        [[ -s "${jsonFile}" ]] || {
            dockerError "候选 JSON 配置无效: ${jsonFile}"
            return 1
        }
        jsonFiles+=("${jsonFile}")
    done <<<"${jsonPaths}"
    # 同一次解析检查全部候选 JSON，并读取 Compose 开关；任何后段文件错误都必须拒绝。
    [[ -s "${candidate}/compose.json" && -s "${candidate}/deployment.json" ]] &&
        metadata=$(jq -r --arg compose "${candidate}/compose.json" '
          if input_filename == $compose then
            [.services | has("nginx"), has("nginx-stream")] | map(tostring) | join("|")
          else empty end
        ' "${jsonFiles[@]}" "${candidate}/compose.json" "${candidate}/deployment.json" 2>/dev/null) || {
        dockerError '候选 JSON 配置无效'
        return 1
    }
    IFS='|' read -r nginxEnabled streamEnabled <<<"${metadata}"
    dockerDeploymentFileValidate "${candidate}/deployment.json" || {
        dockerError '候选 deployment.json 无效'
        return 1
    }
    dockerControlStateCheck "${candidate}" || {
        dockerError '候选主控状态、账号摘要或发布版本不一致'
        return 1
    }
    dockerCandidateCompose "${candidate}" config --format json >/dev/null || {
        dockerError '候选 Compose 配置校验失败'
        return 1
    }
    dockerValidateHostIntegrations "${specFile}" "${candidate}" || return 1
    for core in "${cores[@]}"; do
        domains=$(dockerCoreTlsDomains "${core}" "${candidate}/config/${core}/config.json") || return 1
        tlsDomains+="${domains}"$'\n'
        case "${core}" in
        xray)
            if [[ -n "${DOCKER_RECOVERY_INPUT:-}" && -d "${candidate}/config/xray/geo" ]]; then
                dockerGeoDataProbe "${candidate}/config/xray/geo" \
                    "$(jq -er '.images.xray' "${specFile}")" "${candidate}/geo-probe.json" || {
                    dockerError '恢复 Geo 数据的无网络 Xray 解析校验失败'
                    return 1
                }
            fi
            dockerCandidateCompose "${candidate}" run --rm --no-deps xray \
                -test -confdir /etc/padm/xray >/dev/null || {
                dockerError 'Xray 候选配置校验失败'
                return 1
            }
            ;;
        sing-box)
            dockerCandidateCompose "${candidate}" run --rm --no-deps sing-box \
                check -D /var/lib/padm/sing-box -c /etc/padm/sing-box/config.json >/dev/null || {
                dockerError 'sing-box 候选配置校验失败'
                return 1
            }
            ;;
        *) return 1 ;;
        esac
    done
    domains=$(jq -rs --arg domain "${tlsDomain}" --arg hasTls "${hasTls}" '
      (add // []) + (if $hasTls == "true" then [$domain] else [] end) | unique | .[]
    ' <<<"${tlsDomains}") || return 1
    while IFS= read -r domain; do
        [[ -n "${domain}" ]] || continue
        dockerTlsValidateCandidate "${image}" "${candidate}/secrets/tls" "${domain}" || {
            dockerError 'TLS 证书、私钥或域名校验失败'
            return 1
        }
    done <<<"${domains}"
    if [[ -n "${DOCKER_RECOVERY_INPUT:-}" && -f "${candidate}/data/acme/account.conf" ]]; then
        dockerRecoveryAcmeValidate "${specFile}" "${candidate}" || {
            dockerError 'ACME 恢复的账户、证书链或固定 TLS 输出绑定校验失败'
            return 1
        }
    fi
    if [[ "${nginxEnabled}" == true ]]; then
        # 仅解析候选配置，不启动候选核心；实际后端仍由项目网络解析。
        jq '{services:{nginx:{extra_hosts:
          ((.services.nginx.extra_hosts // []) +
            [.services.nginx.depends_on | keys[] | . + ":127.0.0.1"])}}}' \
            "${candidate}/compose.json" >"${nginxCheckFile}" || return 1
        nginxCheckArgs=(--file "${nginxCheckFile}")
        dockerCandidateCompose "${candidate}" "${nginxCheckArgs[@]}" run --rm --no-deps nginx -t \
            >/dev/null || nginxStatus=$?
        rm -f -- "${nginxCheckFile}" || return 1
        [[ "${nginxStatus}" == 0 ]] || {
            dockerError 'Nginx 候选配置校验失败'
            return 1
        }
    fi
    if [[ "${subscriptionEnabled}" == true ]]; then
        dockerCandidateCompose "${candidate}" run --rm --no-deps subscription \
            subscription --check >/dev/null || {
            dockerError '订阅控制服务候选配置校验失败'
            return 1
        }
    fi
    if [[ "${hasControl}" == true ]]; then
        dockerCandidateCompose "${candidate}" run --rm --no-deps control \
            control --state /etc/padm/control/state.json \
            --access-log /var/log/padm/control/auth.log \
            --access-lock /var/log/padm/control/auth.lock \
            --source-challenge /run/padm/control-source/challenge.json \
            --source-receipt /var/log/padm/control/source.receipt --check >/dev/null || {
            dockerError '主控私网服务候选配置校验失败'
            return 1
        }
    fi
    if [[ "${streamEnabled}" == true ]]; then
        dockerCandidateCompose "${candidate}" run --rm --no-deps nginx-stream \
            -t -c /etc/nginx/stream.d/host-main >/dev/null || {
            dockerError '宿主分流入口候选配置校验失败'
            return 1
        }
        dockerRealityStreamHostProbe "${specFile}" backend || return 1
    fi
}

dockerRealityStreamHostProbe() {
    local specFile=$1 mode=$2 image address port domains families
    jq -e '.reality_stream.host_website.network_mode == "host"' "${specFile}" >/dev/null || return 0
    dockerRealityStreamHostRuntimeCheck || return 1
    case "${mode}" in backend|ports|listener) ;; *) return 1 ;; esac
    image=$(jq -er '.images.ops' "${specFile}") &&
        address=$(jq -er '.reality_stream.host_website.address' "${specFile}") &&
        port=$(jq -er '.reality_stream.host_website.port' "${specFile}") &&
        domains=$(jq -c '.reality_stream.host_website.domains' "${specFile}") &&
        families=$(jq -c '.reality_stream.listener_id as $id |
          .core.protocols[] | select(.listener_id == $id) | .address_families' "${specFile}") || return 1
    # 同一宿主网络实测回环 TLS；释放旧拥有者之后才检测新入口的真实绑定。
    dockerRealityProbeRun 45 --network host --user 0:0 --cap-add NET_BIND_SERVICE \
        --entrypoint python3 "${image}" -c '
import json
import socket
import ssl
import sys

mode, address, port, domains, families = sys.argv[1:]
if mode == "backend":
    context = ssl.create_default_context()
    for domain in json.loads(domains):
        with socket.create_connection((address, int(port)), timeout=5) as connection:
            with context.wrap_socket(connection, server_hostname=domain):
                pass
else:
    sockets = []
    try:
        for family in json.loads(families):
            ip_family = socket.AF_INET if family == "ipv4" else socket.AF_INET6
            connection = socket.socket(ip_family, socket.SOCK_STREAM)
            sockets.append(connection)
            connection.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if ip_family == socket.AF_INET6:
                connection.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
            connection.bind(("0.0.0.0" if family == "ipv4" else "::", 443))
            connection.listen(1)
        if mode == "ports":
            connection = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sockets.append(connection)
            connection.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            connection.bind(("127.0.0.1", 15443))
            connection.listen(1)
    finally:
        for connection in sockets:
            connection.close()
' "${mode}" "${address}" "${port}" "${domains}" "${families}" || {
        dockerError "宿主回环网站 TLS 或 host 网络端口检查失败: ${mode}"
        return 1
    }
}

dockerRealityStreamListenerState() {
    local families=$1 witness state
    witness=$(dockerRealityMonitorCoreNetwork nginx-stream) || return 1
    # host 网络共享端口表，只有 Nginx 主进程持有的通配监听才算恢复。
    state=$(docker exec -i "${witness%%$'\t'*}" /bin/sh -eu -s -- "${families}" <<'SH'
case "$1" in
    ipv4) set -- /proc/net/tcp ;;
    ipv6) set -- /proc/net/tcp6 ;;
    ipv4,ipv6|ipv6,ipv4) set -- /proc/net/tcp /proc/net/tcp6 ;;
    *) exit 1 ;;
esac
pid=$(cat /tmp/nginx.pid)
case "$pid" in ''|*[!0-9]*) exit 1 ;; esac
[ "$(/bin/busybox readlink "/proc/$pid/exe")" = /usr/sbin/nginx ] || exit 1
sockets=$(
    for fd in /proc/"$pid"/fd/*; do
        /bin/busybox readlink "$fd" || exit 1
    done
)
awk -v sockets="$sockets" -v required="$#" '
    BEGIN { n = split(sockets, fd, "\n"); for (i = 1; i <= n; i++) owned[fd[i]] = 1 }
    FNR == 1 && $2 == "local_address" { tables++ }
    $4 == "0A" && $2 ~ /:01BB$/ {
        if ($2 !~ /^0+:01BB$/ || !(("socket:[" $10 "]") in owned)) blocked = 1
        else if (!seen[FILENAME]++) ready++
    }
    END {
        if (tables != required) exit 1
        if (blocked || (ready && ready != required)) print "blocked"
        else print (ready ? "ready" : "empty")
    }
' "$@"
SH
    ) || return 1
    [[ "$(dockerRealityMonitorCoreNetwork nginx-stream)" == "${witness}" ]] || return 1
    printf '%s\n' "${state}"
}

dockerRealityStreamRestoreListener() {
    local specFile=$1 families state
    families=$(jq -er '.reality_stream.listener_id as $id |
      .core.protocols[] | select(.listener_id == $id) | .address_families | join(",")' "${specFile}") || return 1
    state=$(dockerRealityStreamListenerState "${families}") || return 1
    [[ "${state}" != ready ]] || return 0
    dockerError "nginx-stream 未持有受管 443 监听: ${families} (${state})"
    # IPv6 双栈套接字也能占用 IPv4；重建前实测 443 可绑定，保留已运行的 15443 后端。
    [[ "${state}" == empty ]] &&
        dockerRealityStreamHostProbe "${specFile}" listener &&
        dockerComposeRun up -d --no-deps --force-recreate --wait \
            --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT:-60}" nginx-stream >/dev/null &&
        [[ "$(dockerRealityStreamListenerState "${families}")" == ready ]]
}

dockerRealityStreamHostRuntimeCheck() {
    local version
    version=$(docker info --format '{{.ServerVersion}}') || return 1
    # 仅宿主回环拓扑要求新版 Engine，避免旧版本的 loopback 发布隔离缺口。
    if [[ ! "${version}" =~ ^([0-9]+)[.] || "${BASH_REMATCH[1]}" -lt 28 ]]; then
        dockerError '宿主回环网站要求 Docker Engine 28 或更新版本'
        return 1
    fi
}

dockerBackupConfiguration() {
    local root backup relative source bundlePath unsafe prefix=${1:-configure}
    local wireguardInput=${DOCKER_WIREGUARD_INPUT:-}
    local DOCKER_WIREGUARD_INPUT=
    local -a sources=() payloads=()
    root=$(dockerInstallRoot) || return 1
    [[ "${prefix}" =~ ^[a-z][a-z0-9_-]*$ ]] || return 1
    dockerControlRecoveryCheck || return 1
    if [[ -e "${root}/data/static" || -L "${root}/data/static" ]]; then
        dockerSiteTreeValidate "${root}/data/static" || return 1
    fi
    if [[ -e "${root}/data/acme-webroot" || -L "${root}/data/acme-webroot" ]]; then
        dockerAcmeWebrootTreeValidate "${root}" "${root}/data/acme-webroot" || return 1
    fi
    if [[ -e "${root}/config/spec.json" || -L "${root}/config/spec.json" ]]; then
        dockerTrafficSafePath "${root}" "${root}/config/spec.json" || return 1
        if jq -e 'has("control")' "${root}/config/spec.json" >/dev/null; then
            dockerControlStateCheck "${root}" || return 1
        fi
    fi
    backup=$(mktemp -d "${root}/backups/${prefix}.XXXXXX") || return 1
    if [[ "${prefix}" == update || "${prefix}" == rollback ]]; then
        bundlePath=$(dockerCurrentBundlePath) || return 1
        printf '%s\n' "${bundlePath#"${root}/"}" >"${backup}/bundle.target" || return 1
    fi
    : >"${backup}/present"
    while IFS= read -r relative; do
        source="${root}/${relative}"
        [[ -e "${source}" || -L "${source}" ]] || continue
        [[ ! -L "${source}" ]] || return 1
        sources+=("${source}")
        payloads+=("${relative}")
    done <<'EOF'
deployment.json
deployment.previous.json
images.env
compose.json
config/xray
config/sing-box
config/nginx
config/net
config/control
config/spec.json
config/share-groups.json
data/subscription
data/static
secrets/tls
data/acme
EOF
    if [[ -n "${wireguardInput}" ]]; then
        source="${root}/secrets/net/wireguard"
        dockerTrafficSafePath "${root}" "${source}" &&
            dockerWireGuardMigrationDirectoryCheck "${source}" || return 1
        sources+=("${source}")
        payloads+=(secrets/net/wireguard)
    fi
    if ((${#sources[@]} > 0)); then
        unsafe=$(find "${sources[@]}" -type l -print -quit 2>/dev/null) &&
            [[ -z "${unsafe}" ]] || return 1
        (cd -- "${root}" && cp -a --parents -- "${payloads[@]}" "${backup}") || return 1
        printf '%s\n' "${payloads[@]}" >"${backup}/present" || return 1
    fi
    if [[ "${prefix}" == business ]]; then
        mkdir -p -- "${backup}/data/traffic" || return 1
        dockerTrafficReadState >"${backup}/data/traffic/state.json" || return 1
        printf '%s\n' data/traffic/state.json >>"${backup}/present" || return 1
    fi
    chmod -R go-rwx "${backup}" || return 1
    # 备份是宿主 root 的私有快照，运行时属主在恢复后按目录用途重建。
    [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == "1" ]] || chown -R 0:0 "${backup}" || return 1
    if [[ -e "${backup}/deployment.json" || -L "${backup}/deployment.json" ]]; then
        dockerValidateConfigurationBackup "${backup}" || return 1
    fi
    DOCKER_CONFIG_BACKUP=${backup}
}

dockerUpdateRenderImagesEnv() {
    local source=$1 target=$2 rootValue=$3
    local xray singBox nginx ops net
    [[ -f "${source}" && ! -L "${source}" ]] || return 1
    xray=$(dockerManifestImageReference xray) || return 1
    singBox=$(dockerManifestImageReference sing-box) || return 1
    nginx=$(dockerManifestImageReference nginx) || return 1
    ops=$(dockerManifestImageReference ops) || return 1
    net=$(dockerManifestImageReference net) || return 1
    awk -v xray="${xray}" -v singBox="${singBox}" -v nginx="${nginx}" \
        -v ops="${ops}" -v net="${net}" -v rootValue="${rootValue}" '
      BEGIN { FS = "="; OFS = "=" }
      /^PADM_XRAY_IMAGE=/ { print "PADM_XRAY_IMAGE", xray; seen["xray"] = 1; next }
      /^PADM_SINGBOX_IMAGE=/ { print "PADM_SINGBOX_IMAGE", singBox; seen["sing-box"] = 1; next }
      /^PADM_NGINX_IMAGE=/ { print "PADM_NGINX_IMAGE", nginx; seen["nginx"] = 1; next }
      /^PADM_OPS_IMAGE=/ { print "PADM_OPS_IMAGE", ops; seen["ops"] = 1; next }
      /^PADM_NET_IMAGE=/ { print "PADM_NET_IMAGE", net; seen["net"] = 1; next }
      /^PADM_DOCKER_ROOT=/ { print "PADM_DOCKER_ROOT", rootValue; seen["root"] = 1; next }
      /^PADM_NET_ROOT=/ { print "PADM_NET_ROOT", rootValue; seen["netroot"] = 1; next }
      { print }
      END {
        if (!seen["xray"] || !seen["sing-box"] || !seen["nginx"] || !seen["ops"] ||
            !seen["net"] || !seen["root"] || !seen["netroot"]) exit 1
      }
    ' "${source}" >"${target}"
}

dockerUpdateMigrateCoreConfig() {
    local candidate=$1 core=$2 filter=$3 path temporary unchanged
    shift 3
    for path in "${candidate}/config/${core}/"{users.base,config.json}; do
        dockerTrafficSafePath "${candidate}" "${path}" || return 1
        [[ -e "${path}" ]] || continue
        [[ -f "${path}" ]] || return 1
        temporary=$(mktemp "${candidate}/.core-migrate.XXXXXX") || return 1
        jq -es --slurpfile spec "${candidate}/config/spec.json" "$@" \
          "${PADM_DOCKER_XRAY_SOCKS5_JQ}${PADM_DOCKER_SING_BOX_COMPAT_JQ}"'
          if length != 1 or (.[0] | type) != "object" then error("无效的核心配置") else .[0] end |
        '"${filter}" "${path}" >"${temporary}" || return 1
        # 保留未变更的文件，候选目录会统一设定权限。
        unchanged=$(jq -n --slurpfile old "${path}" --slurpfile new "${temporary}" '$old == $new') || return 1
        if [[ "${unchanged}" == true ]]; then
            rm -- "${temporary}" || return 1
        else
            mv -- "${temporary}" "${path}" || return 1
        fi
    done
}

dockerUpdateMigrateXraySocks5() {
    local candidate=$1 wanted
    wanted=$(jq -r '(.routing.socks5 != null) and
      (.core.type == "xray" or .core.secondary_type == "xray")' "${candidate}/config/spec.json") || return 1
    [[ "${wanted}" == true ]] || return 0
    dockerUpdateMigrateCoreConfig "${candidate}" xray 'normalize_xray_socks5($spec[0].routing.socks5)'
}

dockerUpdateMigrateSingBox() {
    local candidate=$1 version compat
    version=$(dockerSingBoxCompatVersion "${candidate}/config/spec.json") || return 1
    # 无法确认目标版本时保留候选原样，交由目标核心校验。
    compat=$(dockerSingBoxCompatFlags "${version}") || return 0
    dockerUpdateMigrateCoreConfig "${candidate}" sing-box \
        'normalize_sing_box($spec[0]; $compat.tun; $compat.warp)' --argjson compat "${compat}"
}

dockerCreateUpdateCandidate() {
    local root candidate relative source target version manifestSha previous expected
    root=$(dockerInstallRoot) || return 1
    dockerControlRecoveryCheck || return 1
    DOCKER_CONFIG_CANDIDATE=
    DOCKER_CONFIG_IPV6_TOUCHED=0
    candidate=$(mktemp -d "${root}/.update.XXXXXX") || return 1
    dockerManagedPathIsSafe "${root}" "${candidate}" || {
        dockerRemoveManagedTree "${root}" "${candidate}" || true
        return 1
    }
    DOCKER_CONFIG_CANDIDATE=${candidate}
    for relative in \
        config/xray config/sing-box config/nginx config/net config/control data/subscription \
        data/xray data/sing-box data/static data/acme \
        data/net/wireguard data/net/fail2ban data/net/transparent \
        secrets/tls secrets/net/wireguard logs/nginx logs/subscription logs/acme; do
        source="${root}/${relative}"
        target="${candidate}/${relative}"
        if [[ -e "${source}" || -L "${source}" ]]; then
            [[ -d "${source}" && ! -L "${source}" ]] || return 1
            if [[ "${relative}" == data/net/transparent ]]; then
                # 动态实例归属不能随配置更新复制，预检只读挂载当前 owner 目录。
                mkdir -p -- "${target}" &&
                    find "${source}" -mindepth 1 -maxdepth 1 ! -name tun.state \
                        -exec cp -a --target-directory="${target}" -- '{}' + || return 1
            else
                mkdir -p -- "$(dirname -- "${target}")" && cp -a -- "${source}" "${target}" || return 1
            fi
        else
            mkdir -p -- "${target}" || return 1
        fi
    done
    [[ -f "${root}/compose.json" && ! -L "${root}/compose.json" &&
        -f "${root}/images.env" && ! -L "${root}/images.env" &&
        -f "${root}/deployment.json" && ! -L "${root}/deployment.json" ]] || return 1
    dockerComposeSecurityOption "${root}/compose.json" >/dev/null || return 1
    if jq -e '.control != null' "${root}/config/spec.json" >/dev/null 2>&1; then
        expected=$(dockerGenerateCompatibleControlCompose "${root}/config/spec.json" \
            "${root}/compose.json" "${root}") || return 1
        { cmp -s -- "${root}/compose.json" <(printf '%s\n' "${expected}") ||
            cmp -s -- "${root}/compose.json" \
                <(jq -e 'select(.services["net-fail2ban"] != null) |
                    .services["net-fail2ban"].restart = "unless-stopped"' <<<"${expected}") ||
            cmp -s -- "${root}/compose.json" \
                <(jq -e 'select(.services["net-fail2ban"] != null) |
                    del(.services["net-fail2ban"].user)' <<<"${expected}") ||
            cmp -s -- "${root}/compose.json" \
                <(jq -e 'select(.services["net-fail2ban"] != null) |
                    del(.services["net-fail2ban"].user) |
                    .services["net-fail2ban"].restart = "unless-stopped"' <<<"${expected}"); } || return 1
        mkdir -p -- "${candidate}/logs/control" "${candidate}/data/control-source" || return 1
    fi
    dockerUpdateRenderImagesEnv "${root}/images.env" "${candidate}/images.env" "${candidate}" || return 1
    dockerUpdateRenderImagesEnv "${root}/images.env" "${candidate}/images.runtime.env" "${root}" || return 1
    version=$(dockerManifestReleaseVersion) || return 1
    # 同步发布标签并迁移旧版统一的安全选项，保留其余编排和原始回滚快照。
    jq --arg version "${version}" '.services |= with_entries(
      .value.labels["io.padm.release"] = $version | .value.security_opt = ["no-new-privileges"])' \
        "${root}/compose.json" >"${candidate}/compose.json" || return 1
    manifestSha=${PADM_DOCKER_MANIFEST_SHA256:-}
    [[ "${manifestSha}" =~ ^[0-9a-f]{64}$ ]] || return 1
    previous=$(jq -r '.manifest.sha256 // empty' "${root}/deployment.json") || return 1
    jq -n --slurpfile deployment "${root}/deployment.json" \
        --arg version "${version}" --arg manifestSha "${manifestSha}" \
        --arg bundleRef "$(jq -er '.release.commit' "${PADM_DOCKER_MANIFEST_FILE}")" \
        --arg identity "${PADM_DOCKER_MANIFEST_SIGNATURE_IDENTITY}" \
        --arg previous "${previous}" \
        --arg xray "$(dockerManifestImageDigest xray)" \
        --arg singBox "$(dockerManifestImageDigest sing-box)" \
        --arg nginx "$(dockerManifestImageDigest nginx)" \
        --arg ops "$(dockerManifestImageDigest ops)" \
        --arg net "$(dockerManifestImageDigest net)" '
      $deployment[0] |
      .padm_version = $version |
      .bundle_version = $bundleRef |
      .manifest = {sha256: $manifestSha, signature_identity: $identity} |
      .previous_manifest_sha256 = (if $previous == "" then null else $previous end) |
      .images.xray.index_digest = $xray |
      .images["sing-box"].index_digest = $singBox |
      .images.nginx.index_digest = $nginx |
      .images.ops.index_digest = $ops |
      .images.net.index_digest = $net
    ' >"${candidate}/deployment.json" || return 1
    if [[ -e "${root}/config/spec.json" || -L "${root}/config/spec.json" ]]; then
        [[ -f "${root}/config/spec.json" && ! -L "${root}/config/spec.json" ]] || return 1
        dockerManagedSpecMatchesDeployment "${root}/config/spec.json" \
            "${root}/deployment.json" "${root}/images.env" || return 1
        jq --argjson inputs "$(dockerManifestConfigurationInputs)" '
          .release = $inputs.release | .images = $inputs.images
        ' "${root}/config/spec.json" >"${candidate}/config/spec.json" || return 1
        chmod 0600 "${candidate}/config/spec.json" || return 1
        if jq -e 'any(.host_integrations[]; .type == "fail2ban-ssh")' \
            "${candidate}/config/spec.json" >/dev/null; then
            mkdir -p -- "${candidate}/data/net/ssh-fail2ban" "${candidate}/data/net/ssh-collector" &&
                chmod 0700 "${candidate}/data/net/ssh-collector" || return 1
        fi
        if jq -e '.control != null or any(.host_integrations[];
            .type == "fail2ban" or .type == "fail2ban-ssh" or .type == "tun" or .type == "tproxy" or .type == "redirect")' \
            "${candidate}/config/spec.json" >/dev/null; then
            dockerGenerateCompose "${candidate}/config/spec.json" "${candidate}/compose.json" "${root}" || return 1
        fi
        dockerConfigureSpecValidate "${candidate}/config/spec.json" &&
            dockerConfigureReleaseValidate "${candidate}/config/spec.json" &&
            dockerControlStateCheck "${root}" &&
            dockerControlStateCheck "${candidate}" || return 1
        dockerControlPrepareCandidate "${candidate}/config/spec.json" "${candidate}" \
            "${root}/config/spec.json" || return 1
        dockerUpdateMigrateXraySocks5 "${candidate}" &&
            dockerUpdateMigrateSingBox "${candidate}" || return 1
        if jq -e '.tls.http01 == true' "${candidate}/config/spec.json" >/dev/null; then
            dockerAcmeWebrootTreeValidate "${root}" "${root}/data/acme-webroot" &&
                mkdir -p -- "${candidate}/data/acme-webroot" || return 1
        fi
    fi
    if [[ -e "${root}/config/share-groups.json" || -L "${root}/config/share-groups.json" ]]; then
        dockerSubscriptionReadState >"${candidate}/config/share-groups.json" || return 1
        chmod 0600 "${candidate}/config/share-groups.json" || return 1
    fi
    dockerTrafficPrepareCandidate "${candidate}" || return 1
    dockerPrepareCandidatePermissions "${candidate}" || return 1
    DOCKER_CONFIG_CANDIDATE=${candidate}
}

dockerValidateUpdateCandidate() {
    local candidate=$1 core cores
    dockerDeploymentFileValidate "${candidate}/deployment.json" || return 1
    if [[ -f "${candidate}/config/spec.json" ]]; then
        dockerBundleSupportsSpec "${DOCKER_STAGED_BUNDLE_PATH}" "${candidate}/config/spec.json" &&
            dockerValidateCandidate "${candidate}/config/spec.json" "${candidate}"
        return $?
    fi
    dockerCandidateCompose "${candidate}" config --format json >/dev/null 2>&1 || return 1
    # 旧部署可能没有原始规格，仍须用新镜像验证已记录的全部核心。
    cores=$(jq -r '[.core.type, .core.secondary_type] | .[] | select(. != null)' \
        "${candidate}/deployment.json") || return 1
    while IFS= read -r core; do
        case "${core}" in
        xray)
            dockerCandidateCompose "${candidate}" run --rm --no-deps xray \
                -test -confdir /etc/padm/xray >/dev/null || {
                dockerError 'Xray 候选配置校验失败'
                return 1
            }
            ;;
        sing-box)
            dockerCandidateCompose "${candidate}" run --rm --no-deps sing-box \
                check -D /var/lib/padm/sing-box -c /etc/padm/sing-box/config.json >/dev/null || {
                dockerError 'sing-box 候选配置校验失败'
                return 1
            }
            ;;
        *) return 1 ;;
        esac
    done <<<"${cores}"
}

dockerRemoveConfigurationTargets() {
    local root relative target includeStatic=${1:-1} deferSubscription=${2:-0}
    local -a targets=()
    root=$(dockerInstallRoot) || return 1
    while IFS= read -r relative; do
        [[ "${relative}" != data/static || "${includeStatic}" == 1 ]] || continue
        [[ "${relative}" != data/subscription || "${deferSubscription}" == 0 ]] || continue
        target="${root}/${relative}"
        [[ -e "${target}" || -L "${target}" ]] || continue
        [[ ! -L "${target}" ]] &&
            dockerManagedPathIsSafe "${root}" "${target}" || return 1
        targets+=("${target}")
    done <<'EOF'
deployment.json
deployment.previous.json
images.env
compose.json
config/xray
config/sing-box
config/nginx
config/net
config/control
config/spec.json
config/share-groups.json
data/subscription
data/static
secrets/tls
data/acme
EOF
    ((${#targets[@]} == 0)) || rm -rf -- "${targets[@]}"
}

dockerInstallCandidate() {
    local candidate=$1 backup=$2 deferSubscription=${3:-0} root relative source target
    local intTrap termTrap pending=0 prepareStatus=1 integrationInput
    root=$(dockerInstallRoot) || return 1
    dockerRealityStreamDeploymentCheck "${candidate}/config/spec.json" "${root}/config/spec.json" || return 1
    dockerManagedPathIsSafe "${root}" "${candidate}" &&
        dockerManagedPathIsSafe "${root}" "${backup}" &&
        [[ -d "${candidate}" && ! -L "${candidate}" && -d "${backup}" && ! -L "${backup}" ]] || return 1
    for source in "${candidate}/compose.json" "${backup}/compose.json"; do
        [[ -e "${source}" || -L "${source}" ]] || continue
        [[ -f "${source}" && ! -L "${source}" ]] || return 1
        if jq -e '.networks.ipv6 != null' "${source}" >/dev/null; then
            # 编排随后会移动，事务保留开启/关闭及失败恢复需要的网络清理依据。
            DOCKER_CONFIG_IPV6_TOUCHED=1
        fi
    done
    integrationInput="${candidate}/config/spec.json"
    dockerTrafficSafePath "${root}" "${integrationInput}" || return 1
    if [[ -e "${integrationInput}" || -L "${integrationInput}" ]]; then
        [[ -f "${integrationInput}" && ! -L "${integrationInput}" ]] || return 1
    else
        # 旧版更新可缺原始规格，但不能借部署记录接管需要归属证明的规则。
        integrationInput="${candidate}/deployment.json"
        dockerTrafficSafePath "${root}" "${integrationInput}" &&
            [[ -f "${integrationInput}" && ! -L "${integrationInput}" ]] &&
            dockerDeploymentFileValidate "${integrationInput}" &&
            dockerTrafficSafePath "${root}" "${candidate}/compose.json" &&
            jq -en --slurpfile deployment "${integrationInput}" \
                --slurpfile compose "${candidate}/compose.json" '
              ($deployment | length) == 1 and ($compose | length) == 1 and
              ($deployment[0].host_integrations | any(.[]; .type == "fail2ban" or .type == "fail2ban-control" or .type == "fail2ban-ssh" or .type == "tproxy" or .type == "redirect" or .type == "tun")) == false and
              ($compose[0].services | type == "object") and
              ($compose[0].services | has("net-fail2ban") or has("net-fail2ban-control") or has("net-fail2ban-ssh") or has("net-transparent") or has("net-tun-check")) == false
            ' >/dev/null || {
            dockerError '缺少原始规格的候选不能启用 Fail2ban/TProxy/Redirect/TUN 或存在部署编排漂移'
            return 1
        }
    fi
    if [[ -f "${candidate}/config/spec.json" ]] &&
        jq -e '.tls.http01 == true' "${candidate}/config/spec.json" >/dev/null; then
        # 挑战根独立于配置事务，不能移动候选空目录或替换在线 inode。
        dockerAcmeWebrootEnsure "${root}" || return 1
    fi
    # 停用证明完成后先登记可恢复事务，再处理暂存信号，不能留下旧规格配停服。
    intTrap=$(trap -p INT)
    termTrap=$(trap -p TERM)
    trap 'pending=130' INT
    trap 'pending=143' TERM
    if dockerTProxyDisablePrepare "${integrationInput}"; then
        # 仅确证停止了旧透明代理才提前登记，未启用时保留原 Fail2ban 失败门禁。
        if jq -e 'any(.host_integrations[]; .type == "tproxy" or .type == "redirect")' \
            "${root}/config/spec.json" >/dev/null 2>&1; then
            DOCKER_CONFIG_SWITCHED=1
        fi
        if dockerTunDisablePrepare "${integrationInput}" install; then
            if dockerFail2banDisablePrepare "${integrationInput}"; then
                DOCKER_CONFIG_SWITCHED=1
                dockerControlFail2banDisablePrepare "${integrationInput}" &&
                    dockerSshFail2banDisablePrepare "${integrationInput}" &&
                    dockerTunTransitionPrepare "${integrationInput}" && prepareStatus=0
            fi
        fi
    fi
    if [[ -n "${intTrap}" ]]; then eval "${intTrap}"; else trap - INT; fi
    if [[ -n "${termTrap}" ]]; then eval "${termTrap}"; else trap - TERM; fi
    if [[ "${pending}" != 0 ]]; then
        if [[ "${pending}" == 130 ]]; then kill -INT "${BASHPID}"; else kill -TERM "${BASHPID}"; fi
        return 1
    fi
    [[ "${prepareStatus}" == 0 ]] || return 1
    if [[ -f "${candidate}/business-traffic.json" ]]; then
        dockerTrafficWriteState <"${candidate}/business-traffic.json" || return 1
    fi
    dockerRealityStreamTransitionPrepare "${candidate}/config/spec.json" || return 1
    if [[ -n "${DOCKER_WIREGUARD_INPUT:-}" ]]; then
        if [[ -n "${DOCKER_RECOVERY_INPUT:-}" ]]; then
            dockerWireGuardRecoveryInputCheck "${candidate}" active &&
                dockerWireGuardMigrationDirectoryCheck "${candidate}/secrets/net/wireguard" '' \
                    "${DOCKER_WIREGUARD_INPUT}" &&
                dockerTrafficSafePath "${root}" "${root}/secrets/net" || return 1
            if [[ ! -e "${root}/secrets/net" && ! -L "${root}/secrets/net" ]]; then
                mkdir -m 0700 -- "${root}/secrets/net" || return 1
            fi
            [[ -d "${root}/secrets/net" &&
                "$(stat -c '%u:%g:%a' "${root}/secrets/net")" == 0:0:700 &&
                -z "$(find "${root}/secrets/net" -mindepth 1 -print -quit)" ]] &&
                mv -- "${candidate}/secrets/net/wireguard" "${root}/secrets/net/" || return 1
        else
            DOCKER_CONFIG_WIREGUARD_SOURCE=${DOCKER_WIREGUARD_INPUT}
            dockerWireGuardMigrationInstall "${candidate}" || return 1
        fi
    fi
    dockerRemoveConfigurationTargets 1 "${deferSubscription}" || return 1
    if grep -qxF deployment.json "${backup}/present"; then
        cp -- "${backup}/deployment.json" "${root}/deployment.previous.json" || return 1
        chmod 0640 "${root}/deployment.previous.json" || return 1
    fi
    # 各目标已清理；同一父目录一起移动，任何失败仍进入原恢复流程。
    mkdir -p -- "${root}/config" "${root}/data" "${root}/secrets" &&
        mv -- "${candidate}/config/"{xray,sing-box,nginx,net,control} "${root}/config/" &&
        mv -- "${candidate}/data/"{static,acme} "${root}/data/" &&
        mv -- "${candidate}/secrets/tls" "${root}/secrets/" || return 1
    [[ "${deferSubscription}" == 1 ]] ||
        mv -- "${candidate}/data/subscription" "${root}/data/" || return 1
    if [[ -f "${candidate}/config/spec.json" && ! -L "${candidate}/config/spec.json" ]]; then
        mv -- "${candidate}/config/spec.json" "${root}/config/spec.json" || return 1
    fi
    if [[ -f "${candidate}/config/share-groups.json" && ! -L "${candidate}/config/share-groups.json" ]]; then
        mv -- "${candidate}/config/share-groups.json" "${root}/config/share-groups.json" || return 1
    fi
    mv -- "${candidate}/compose.json" "${root}/compose.json" || return 1
    mv -- "${candidate}/images.runtime.env" "${root}/images.env" || return 1
    mv -- "${candidate}/deployment.json" "${root}/deployment.json" || return 1
    chmod 0640 "${root}/compose.json" "${root}/images.env" "${root}/deployment.json" || return 1
}

dockerControlAccessLogEnsure() {
    local root=$1 directory logFile cursor mode
    local logDirectory="${1}/logs/control" sourceDirectory="${1}/data/control-source"
    local specFile=${2:-"${1}/config/spec.json"}
    jq -e '.control != null and .control.role == "main"' "${specFile}" >/dev/null 2>&1 || return 0
    for directory in "${logDirectory}" "${sourceDirectory}"; do
        dockerTrafficSafePath "${root}" "${directory}" || return 1
        cursor=${directory%/*}
        [[ -e "${cursor}" || -L "${cursor}" ]] || cursor=${root}
        while [[ -n "${cursor}" ]]; do
            [[ -d "${cursor}" && ! -L "${cursor}" && "$(stat -c %u -- "${cursor}")" == 0 ]] || return 1
            mode=$(stat -c %a -- "${cursor}") || return 1
            # 只允许部署根外的 root sticky 临时目录，受管父目录不能由其它用户替换。
            (( (8#${mode} & 022) == 0 )) ||
                { [[ "${cursor}" != "${root}" && "${cursor}" != "${root}/"* ]] &&
                    (( (8#${mode} & 01000) != 0 )); } || return 1
            [[ "${cursor}" != / ]] || break
            cursor=${cursor%/*}
            [[ -n "${cursor}" ]] || cursor=/
        done
    done
    # 先核对已有证据，不得在坏日志或登记上修饰权限、复制回滚或清空内容。
    if [[ -e "${logDirectory}" || -L "${logDirectory}" ]]; then
        [[ -d "${logDirectory}" &&
            "$(stat -c '%a:%u:%g' -- "${logDirectory}")" == "750:0:${PADM_DOCKER_CONTAINER_GID}" &&
            -z "$(find "${logDirectory}" -mindepth 1 -maxdepth 1 \
                ! -path "${logDirectory}/auth.log" ! -path "${logDirectory}/source.receipt" \
                ! -path "${logDirectory}/auth.lock" ! -path "${logDirectory}/auth.log.1" \
                ! -path "${logDirectory}/auth.log.2" -print -quit)" ]] || return 1
    fi
    for logFile in "${logDirectory}/auth.log" "${logDirectory}/source.receipt" \
        "${logDirectory}/auth.log.1" "${logDirectory}/auth.log.2"; do
        [[ -e "${logFile}" || -L "${logFile}" ]] || continue
        [[ -f "${logFile}" && ! -L "${logFile}" &&
            "$(stat -c '%a:%u:%g:%h' -- "${logFile}")" == \
                "640:${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}:1" ]] || return 1
    done
    if [[ -e "${logDirectory}/auth.lock" || -L "${logDirectory}/auth.lock" ]]; then
        [[ -f "${logDirectory}/auth.lock" && ! -L "${logDirectory}/auth.lock" &&
            "$(stat -c '%a:%u:%g:%h' -- "${logDirectory}/auth.lock")" == \
                "640:0:${PADM_DOCKER_CONTAINER_GID}:1" ]] || return 1
    fi
    if [[ -e "${sourceDirectory}" || -L "${sourceDirectory}" ]]; then
        [[ -d "${sourceDirectory}" &&
            "$(stat -c '%a:%u:%g' -- "${sourceDirectory}")" == "750:0:${PADM_DOCKER_CONTAINER_GID}" &&
            -z "$(find "${sourceDirectory}" -mindepth 1 -maxdepth 1 \
                ! -path "${sourceDirectory}/challenge.json" -print -quit)" ]] || return 1
    fi
    if [[ -e "${sourceDirectory}/challenge.json" || -L "${sourceDirectory}/challenge.json" ]]; then
        [[ -f "${sourceDirectory}/challenge.json" && ! -L "${sourceDirectory}/challenge.json" &&
            "$(stat -c '%a:%u:%g:%h' -- "${sourceDirectory}/challenge.json")" == \
                "640:0:${PADM_DOCKER_CONTAINER_GID}:1" &&
            "$(stat -c %s -- "${sourceDirectory}/challenge.json")" -le 4096 ]] || return 1
    fi
    for directory in "${root}/logs" "${root}/data" "${logDirectory}" "${sourceDirectory}"; do
        if [[ ! -e "${directory}" && ! -L "${directory}" ]]; then
            mkdir -- "${directory}" && chmod 0750 "${directory}" &&
                chown "0:${PADM_DOCKER_CONTAINER_GID}" "${directory}" || return 1
        fi
    done
    for logFile in "${logDirectory}/auth.log" "${logDirectory}/source.receipt"; do
        if [[ ! -e "${logFile}" && ! -L "${logFile}" ]]; then
            # 仅首启提供 API 可追加的单链接文件，挑战登记始终由宿主事务短期创建。
            (umask 027; set -C; : >"${logFile}") &&
                chmod 0640 "${logFile}" &&
                chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${logFile}" || return 1
        fi
    done
    if [[ ! -e "${logDirectory}/auth.lock" && ! -L "${logDirectory}/auth.lock" ]]; then
        # 固定 root 锁由 API 只读持有，轮转和追加共用同一 inode，已有锁不得重建。
        (umask 027; set -C; : >"${logDirectory}/auth.lock") &&
            chmod 0640 "${logDirectory}/auth.lock" &&
            chown "0:${PADM_DOCKER_CONTAINER_GID}" "${logDirectory}/auth.lock" || return 1
    fi
}

dockerEnsureRuntimeDataPermissions() {
    local root directory privateFile unsafe
    local -a directories=() missingDirectories=() privateFiles=()
    root=$(dockerInstallRoot) || return 1
    dockerControlAccessLogEnsure "${root}" || return 1
    if jq -e '.tls.http01 == true' "${root}/config/spec.json" >/dev/null 2>&1; then
        dockerAcmeWebrootEnsure "${root}" || return 1
    fi
    for directory in \
        data/xray data/sing-box data/static data/acme \
        data/net/wireguard data/net/fail2ban data/net/control-fail2ban data/net/ssh-fail2ban data/net/transparent \
        logs/nginx logs/subscription logs/acme; do
        if [[ -e "${root}/${directory}" || -L "${root}/${directory}" ]]; then
            [[ -d "${root}/${directory}" && ! -L "${root}/${directory}" ]] || return 1
            [[ "${directory}" != data/net/transparent ]] || continue
        else
            missingDirectories+=("${root}/${directory}")
        fi
        directories+=("${root}/${directory}")
    done
    ((${#missingDirectories[@]} == 0)) ||
        mkdir -p -- "${missingDirectories[@]}" || return 1
    chmod 0750 "${directories[@]}" || return 1
    dockerAcmeRuntimePermissions "${root}/data/acme" || return 1
    if jq -e 'any(.host_integrations[]; .type == "fail2ban-ssh")' "${root}/config/spec.json" >/dev/null 2>&1; then
        # collector 只允许宿主 root 访问，未启用 SSH 时不创建其运行状态。
        dockerTrafficSafePath "${root}" "${root}/data/net/ssh-collector" &&
            mkdir -p -- "${root}/data/net/ssh-collector" &&
            chmod 0700 "${root}/data/net/ssh-collector" || return 1
    fi
    dockerSiteTreeValidate "${root}/data/static" &&
        find "${root}/data/static" \( -type d -exec chmod 0750 {} + \) -o \
            \( -type f -exec chmod 0640 {} + \) || return 1
    if jq -e 'any(.host_integrations[]; .type == "fail2ban")' "${root}/config/spec.json" >/dev/null 2>&1; then
        dockerTrafficSafePath "${root}" "${root}/logs/nginx/access.log" || return 1
        if [[ ! -e "${root}/logs/nginx/access.log" && ! -L "${root}/logs/nginx/access.log" ]]; then
            # 首启先提供日志文件供只读 preflight 核验，不能截断已有访问证据。
            (set -C; : >"${root}/logs/nginx/access.log") || return 1
        fi
        [[ -f "${root}/logs/nginx/access.log" && ! -L "${root}/logs/nginx/access.log" ]] &&
            chmod 0640 "${root}/logs/nginx/access.log" || return 1
    fi
    for directory in config data/subscription; do
        [[ -d "${root}/${directory}" && ! -L "${root}/${directory}" ]] || return 1
    done
    unsafe=$(find "${root}/config" "${root}/data/subscription" -type l -print -quit) &&
        [[ -z "${unsafe}" ]] || return 1
    find "${root}/config" "${root}/data/subscription" \
        \( -type d -exec chmod 0750 {} + \) -o \
        \( -type f ! -path "${root}/config/spec.json" ! -name share-groups.json ! -name users.base \
            -exec chmod 0640 {} + \) || return 1
    if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != "1" ]]; then
        chown -R "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" \
            "${root}/data/xray" "${root}/data/sing-box" \
            "${root}/logs/nginx" || return 1
        find "${root}/config" ! -path "${root}/config/spec.json" ! -name share-groups.json ! -name users.base \
            -exec chown "0:${PADM_DOCKER_CONTAINER_GID}" {} + || return 1
        chown -R "0:${PADM_DOCKER_CONTAINER_GID}" "${root}/data/static" \
            "${root}/logs/subscription" "${root}/logs/acme" \
            "${root}/data/subscription" || return 1
        find "${root}/data/net" -path "${root}/data/net/transparent" -prune -o \
            -exec chown -h 0:0 {} + || return 1
    fi
    for privateFile in config/spec.json config/share-groups.json config/xray/users.base config/sing-box/users.base; do
        [[ -e "${root}/${privateFile}" || -L "${root}/${privateFile}" ]] || continue
        [[ -f "${root}/${privateFile}" && ! -L "${root}/${privateFile}" ]] || return 1
        privateFiles+=("${root}/${privateFile}")
    done
    if ((${#privateFiles[@]} > 0)); then
        chmod 0600 "${privateFiles[@]}" || return 1
        [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == "1" ]] ||
            chown 0:0 "${privateFiles[@]}" || return 1
    fi
    dockerTlsRuntimePermissions "${root}/secrets/tls"
}

dockerRestoreConfiguration() {
    local root backup=${DOCKER_CONFIG_BACKUP:-} relative core bundleTarget= savedTraffic currentTraffic restoredTraffic includeStatic=0
    local alpnListener=${DOCKER_CONFIG_RESTORE_ALPN_LISTENER:-} alpnTemporary= ipv6Cleanup=0
    local legacyCompose=0 expectedCompose= parent bundlePath= mode=${1:-} profile profiles tunTargetLayout=
    local renewalScheduleVersion=${PADM_DOCKER_RENEWAL_SCHEDULE_VERSION}
    local DOCKER_WIREGUARD_INPUT=
    local -a restorePaths=() restoreParents=() backupCompose=()
    if [[ "${DOCKER_CONFIG_SWITCHED:-0}" == client ]]; then
        root=$(dockerInstallRoot) || return 1
        local restore="${DOCKER_CONFIG_CANDIDATE}/restore-spec.json" failed=0
        dockerSubscriptionPublishPrepared "${root}" "${backup}/data/subscription" || failed=1
        cp -- "${backup}/config/spec.json" "${restore}" && chmod 0600 "${restore}" &&
            mv -fT -- "${restore}" "${root}/config/spec.json" || failed=1
        return "${failed}"
    fi
    if [[ "${mode}" == rollback ]]; then
        [[ -n "${2:-}" && -n "${backup}" ]] || return 1
        backup=$2
    else
        [[ "${DOCKER_CONFIG_SWITCHED:-0}" == "1" && -n "${backup}" ]] || return 0
    fi
    root=$(dockerInstallRoot) || return 1
    if grep -qxF secrets/net/wireguard "${backup}/present"; then
        if [[ "${DOCKER_CONFIG_WIREGUARD_MIGRATION:-0}" == 1 ]]; then
            dockerWireGuardMigrationRestore check &&
                dockerWireGuardMigrationRuntimeCheck || return 1
        else
            dockerWireGuardMigrationDirectoryCheck "${root}/secrets/net/wireguard" '' \
                "${backup}/secrets/net/wireguard" || {
                dockerError 'WireGuard 迁移快照与当前身份不同，请显式迁移，未停止或修改服务'
                return 1
            }
        fi
    fi
    # 首配空恢复点也不能绕过本机自动同步的身份门禁。
    dockerControlSyncScheduleSpecCheck "${backup}/config/spec.json" || return 1
    if [[ -e "${backup}/bundle.target" || -L "${backup}/bundle.target" ]]; then
        [[ -f "${backup}/bundle.target" && ! -L "${backup}/bundle.target" && -O "${backup}/bundle.target" ]] || return 1
        bundleTarget=$(<"${backup}/bundle.target")
        bundlePath=$(dockerBundlePathForTarget "${bundleTarget}") || return 1
        renewalScheduleVersion=$(dockerRenewalScheduleBundleVersion "${bundlePath}") || return 1
    fi
    # 已配置快照须先验证完整输入，损坏恢复点不能先停止现有服务。
    if [[ "${mode}" == monitor-recovery || -e "${backup}/deployment.json" || -L "${backup}/deployment.json" ]] ||
        grep -qxF deployment.json "${backup}/present"; then
        dockerValidateConfigurationBackup "${backup}" || return 1
    fi
    if jq -e '.tls.http01 == true' "${backup}/config/spec.json" >/dev/null 2>&1; then
        dockerAcmeWebrootEnsure "${root}" || return 1
    fi
    if [[ -f "${backup}/config/spec.json" ]]; then
        [[ -n "${bundlePath}" ]] || bundlePath=$(dockerCurrentBundlePath) || return 1
        dockerBundleSupportsSpec "${bundlePath}" "${backup}/config/spec.json" || return 1
        dockerFail2banSourceInputsCheck "${backup}/config/spec.json" || return 1
        if jq -e '.control != null' "${backup}/config/spec.json" >/dev/null; then
            expectedCompose=$(dockerGenerateCompatibleControlCompose "${backup}/config/spec.json" \
                "${backup}/compose.json" "${root}") || return 1
        elif jq -e 'any(.host_integrations[]; .type == "fail2ban" or .type == "tproxy" or .type == "redirect")' \
            "${backup}/config/spec.json" >/dev/null; then
            expectedCompose=$(dockerGenerateCompose "${backup}/config/spec.json" /dev/stdout "${root}" \
                "${backup}/compose.json") || return 1
        fi
        if jq -e '.control != null' "${backup}/config/spec.json" >/dev/null &&
            ! jq -e 'any(.host_integrations[]; .type == "fail2ban" or .type == "tproxy" or .type == "redirect")' \
                "${backup}/config/spec.json" >/dev/null; then
            cmp -s -- "${backup}/compose.json" <(printf '%s\n' "${expectedCompose}") || {
                dockerError '主控恢复编排不受管，尚未停止或修改服务'
                return 1
            }
        fi
        if jq -e 'any(.host_integrations[]; .type == "fail2ban")' "${backup}/config/spec.json" >/dev/null; then
            if ! cmp -s -- "${backup}/compose.json" \
                <(printf '%s\n' "${expectedCompose}"); then
                cmp -s -- "${backup}/compose.json" \
                    <(jq '.services["net-fail2ban"].restart = "unless-stopped"' <<<"${expectedCompose}") ||
                cmp -s -- "${backup}/compose.json" \
                    <(jq 'del(.services["net-fail2ban"].user)' <<<"${expectedCompose}") ||
                cmp -s -- "${backup}/compose.json" \
                    <(jq 'del(.services["net-fail2ban"].user) |
                      .services["net-fail2ban"].restart = "unless-stopped"' <<<"${expectedCompose}") || {
                    dockerError 'Fail2ban 恢复编排不受管，尚未停止或修改服务'
                    return 1
                }
                legacyCompose=1
            fi
        fi
        if jq -e 'any(.host_integrations[]; .type == "tproxy" or .type == "redirect")' \
            "${backup}/config/spec.json" >/dev/null &&
            ! cmp -s -- "${backup}/compose.json" <(printf '%s\n' "${expectedCompose}"); then
            cmp -s -- "${backup}/compose.json" \
                <(jq '.services["net-transparent"].restart = "unless-stopped"' <<<"${expectedCompose}") || {
                dockerError 'TProxy/Redirect 恢复编排不受管，尚未停止或修改服务'
                return 1
            }
            legacyCompose=1
        fi
        if jq -e 'any(.host_integrations[]; .type == "tun")' "${backup}/config/spec.json" >/dev/null; then
            dockerTunBackupCheck "${backup}" "${root}" || return "${PADM_DOCKER_RC_STATE}"
            tunTargetLayout=$(dockerTunMarkLayout "${backup}/config/spec.json" restore) || return "${PADM_DOCKER_RC_STATE}"
            dockerTunRestorePreflight "${backup}" "${root}" "${tunTargetLayout}" || {
                dockerError 'TUN 恢复目标预检失败，未停止当前服务'
                return "${PADM_DOCKER_RC_STATE}"
            }
        fi
    elif [[ -e "${backup}/deployment.json" || -e "${backup}/compose.json" ]]; then
        jq -en --slurpfile deployment "${backup}/deployment.json" \
            --slurpfile compose "${backup}/compose.json" '
          ($deployment | length) == 1 and ($compose | length) == 1 and
          ($deployment[0].host_integrations | type == "array") and
          ($deployment[0].host_integrations | any(.[]; .type == "fail2ban" or .type == "fail2ban-control" or .type == "fail2ban-ssh" or .type == "tproxy" or .type == "redirect" or .type == "tun")) == false and
          ($compose[0].services | type == "object") and
          ($compose[0].services | has("net-fail2ban") or has("net-fail2ban-control") or has("net-fail2ban-ssh") or has("net-transparent") or has("net-tun-check")) == false
        ' >/dev/null || {
            dockerError '恢复点缺少可验证的 Fail2ban/TProxy/Redirect/TUN 原始规格，尚未停止或修改服务'
            return 1
        }
    fi
    [[ "${mode}" != rollback ]] || DOCKER_CONFIG_SWITCHED=1
    dockerControlAccessLogEnsure "${root}" "${backup}/config/spec.json" || return 1
    dockerControlRestorePrepare "${backup}" || return 1
    # 当前配置可能只安装了一部分，恢复授权只取自已验证的备份。
    dockerRealityStreamDeploymentCheck "${backup}/config/spec.json" || return 1
    if [[ -f "${backup}/config/spec.json" ]]; then
        dockerTProxyDisablePrepare "${backup}/config/spec.json" restore || return 1
        dockerTunDisablePrepare "${backup}/config/spec.json" restore "${tunTargetLayout}" || return "$?"
        dockerFail2banDisablePrepare "${backup}/config/spec.json" restore || return 1
        dockerControlFail2banDisablePrepare "${backup}/config/spec.json" restore || return 1
        dockerSshFail2banDisablePrepare "${backup}/config/spec.json" restore || return 1
    elif [[ -f "${backup}/deployment.json" ]]; then
        dockerTProxyDisablePrepare "${backup}/deployment.json" restore || return 1
        dockerTunDisablePrepare "${backup}/deployment.json" restore || return 1
        dockerFail2banDisablePrepare "${backup}/deployment.json" restore || return 1
        dockerControlFail2banDisablePrepare "${backup}/deployment.json" restore || return 1
        dockerSshFail2banDisablePrepare "${backup}/deployment.json" restore || return 1
    else
        dockerTProxyDisablePrepare <(printf '{"host_integrations":[]}') restore || return 1
        dockerTunDisablePrepare <(printf '{"host_integrations":[]}') restore || return 1
        dockerFail2banDisablePrepare <(printf '{"host_integrations":[]}') restore || return 1
        dockerControlFail2banDisablePrepare <(printf '{"host_integrations":[]}') restore || return 1
        dockerSshFail2banDisablePrepare <(printf '{"host_integrations":[]}') restore || return 1
    fi
    if [[ -f "${root}/compose.json" && ! -L "${root}/compose.json" ]] &&
        jq -e '.networks.ipv6 != null' "${root}/compose.json" >/dev/null &&
        ! { [[ -f "${backup}/compose.json" && ! -L "${backup}/compose.json" ]] &&
            jq -e '.networks.ipv6 != null' "${backup}/compose.json" >/dev/null; }; then
        ipv6Cleanup=1
    fi
    if grep -qxF data/traffic/state.json "${backup}/present"; then
        dockerTrafficBeforeChange
        savedTraffic=$(jq -c . "${backup}/data/traffic/state.json") &&
            currentTraffic=$(dockerTrafficReadState) &&
            restoredTraffic=$(dockerBusinessMergeTraffic "${savedTraffic}" "${currentTraffic}") &&
            dockerTrafficWriteState <<<"${restoredTraffic}" || return 1
    fi
    if [[ -f "${backup}/deployment.json" ]] &&
        { [[ "${DOCKER_CONFIG_STREAM_TRANSITION:-0}" == 1 ]] ||
        { [[ -f "${backup}/config/spec.json" ]] &&
            jq -e '.reality_stream != null' "${backup}/config/spec.json" >/dev/null; } ||
        { [[ -f "${root}/config/spec.json" ]] &&
            jq -e '.reality_stream != null' "${root}/config/spec.json" >/dev/null; }; }; then
        # 仅释放交接相关服务；部分安装失败时用受管标签找到已有容器。
        if [[ "${DOCKER_CONFIG_STREAM_HOST_TRANSITION:-0}" == 1 ]] ||
            jq -e '.reality_stream.host_website.network_mode == "host"' "${backup}/config/spec.json" >/dev/null 2>&1 ||
            jq -e '.reality_stream.host_website.network_mode == "host"' "${root}/config/spec.json" >/dev/null 2>&1; then
            dockerRealityStreamStopServices nginx xray nginx-stream || return 1
        else
            dockerRealityStreamStopServices nginx xray || return 1
        fi
    elif [[ "${mode}" == monitor-recovery ]]; then
        # 巡检可能中断在部署元数据换入之前，以已验证的旧快照定位同一受管项目。
        if jq -e '.networks.ipv6 != null' "${backup}/compose.json" >/dev/null; then
            dockerIPv6NetworkManage check || return 1
        fi
        profiles=$(jq -r '.compose.profiles[]' "${backup}/deployment.json") || return 1
        backupCompose=(env -u PADM_DOCKER_ROOT -u PADM_NET_ROOT
            -u PADM_XRAY_IMAGE -u PADM_SINGBOX_IMAGE -u PADM_NGINX_IMAGE
            -u PADM_OPS_IMAGE -u PADM_NET_IMAGE docker compose --project-name "${PADM_DOCKER_PROJECT}"
            --project-directory "${root}" --env-file "${backup}/images.env" --file "${backup}/compose.json")
        while IFS= read -r profile; do
            [[ -z "${profile}" ]] || backupCompose+=(--profile "${profile}")
        done <<<"${profiles}"
        "${backupCompose[@]}" down --remove-orphans </dev/null >/dev/null || return 1
    else
        # 同次恢复已完成 owner 门禁，停止不能再依赖可能损坏的当前规格。
        dockerComposeExecute down >/dev/null || return 1
    fi
    if [[ "${DOCKER_CONFIG_WIREGUARD_MIGRATION:-0}" == 1 ]]; then
        dockerWireGuardMigrationRuntimeCheck stopped &&
            dockerWireGuardMigrationRestore apply || return 1
    fi
    # 旧快照未记录站点内容时保留现有目录，不能把它当作空站点删除。
    grep -qxF data/static "${backup}/present" && includeStatic=1
    dockerRemoveConfigurationTargets "${includeStatic}" || return 1
    while IFS= read -r relative; do
        # 业务恢复点已恢复额度并合并最新累计，不能再用旧文件覆盖账目。
        [[ "${relative}" != data/traffic/state.json ]] || continue
        [[ "${relative}" != secrets/net/wireguard ]] || continue
        # 旧授权不能先复制再覆盖，存活的控制进程可能在窗口内接受已撤销凭据。
        if [[ -n "${DOCKER_CONTROL_RESTORE_PLAN:-}" &&
            ( "${relative}" == config/spec.json || "${relative}" == config/control ) ]]; then
            continue
        fi
        [[ -e "${backup}/${relative}" ]] || return 1
        parent=${relative%/*}
        [[ "${parent}" != "${relative}" ]] || parent=.
        restorePaths+=("${relative}")
        restoreParents+=("${root}/${parent}")
    done <"${backup}/present"
    if ((${#restorePaths[@]} > 0)); then
        mkdir -p -- "${restoreParents[@]}" || return 1
        for relative in "${restorePaths[@]}"; do
            cp -a -- "${backup}/${relative}" "${root}/${relative}" || return 1
        done
    fi
    if [[ -n "${DOCKER_CONTROL_RESTORE_PLAN:-}" ]]; then
        mkdir -p -- "${root}/config/control" &&
            cp -- "${DOCKER_CONTROL_RESTORE_PLAN}/config/spec.json" "${root}/config/spec.json" &&
            cp -- "${DOCKER_CONTROL_RESTORE_PLAN}/config/control/state.json" \
                "${root}/config/control/state.json" || return 1
    fi
    if [[ "${legacyCompose}" == 1 ]]; then
        # 备份原文不变，仅规范化已验证的旧用户与重启策略，再走受管启动门禁。
        printf '%s\n' "${expectedCompose}" >"${root}/compose.json" || return 1
    fi
    [[ -z "${bundleTarget}" ]] || dockerActivateBundle "${bundleTarget}" || return 1
    if [[ -f "${root}/deployment.json" && -f "${root}/compose.json" && -f "${root}/images.env" ]]; then
        if [[ -f "${root}/config/xray/users.base" || -f "${root}/config/sing-box/users.base" ||
            -f "${root}/data/traffic/state.json" ]]; then
            dockerTrafficPrepareCandidate "${root}" || return 1
        fi
        if [[ -n "${alpnListener}" ]]; then
            # 额度重渲染会覆盖运行配置，专项恢复要保留原先仅运行文件里的 ALPN 漂移。
            alpnTemporary=$(mktemp "${root}/config/xray/.alpn-restore.XXXXXX") || return 1
            jq -e --arg listener "${alpnListener}" \
                --slurpfile saved "${backup}/config/xray/config.json" '
              ($saved[0].inbounds[] | select(.tag == $listener) |
                .streamSettings.tlsSettings) as $tls |
              .inbounds |= map(if .tag == $listener then
                if $tls | has("alpn") then .streamSettings.tlsSettings.alpn = $tls.alpn
                else del(.streamSettings.tlsSettings.alpn) end
              else . end)
            ' "${root}/config/xray/config.json" >"${alpnTemporary}" &&
                mv -f -- "${alpnTemporary}" "${root}/config/xray/config.json" || {
                rm -f -- "${alpnTemporary}"
                return 1
            }
        fi
        dockerEnsureRuntimeDataPermissions || return 1
        # 私密备份统一收紧为 0600，恢复后重建部署元数据的运行权限。
        chmod 0640 "${root}/compose.json" "${root}/images.env" "${root}/deployment.json" || return 1
        dockerComposeRun up -d --force-recreate --wait --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT:-60}" >/dev/null || {
            dockerError "配置文件已恢复，但服务或 Fail2ban 来源复验未完成，保留备份: ${backup}"
            return 1
        }
        if jq -e '.reality_stream.host_website.network_mode == "host"' "${root}/config/spec.json" >/dev/null 2>&1 &&
            ! dockerRealityStreamRestoreListener "${root}/config/spec.json"; then
            dockerError "配置文件已恢复，但 nginx-stream 443 监听复验失败，保留备份: ${backup}"
            return 1
        fi
    else
        dockerTlsRuntimePermissions "${root}/secrets/tls" || return 1
        if [[ -e "${root}/data/acme" || -L "${root}/data/acme" ]]; then
            [[ -d "${root}/data/acme" && ! -L "${root}/data/acme" ]] &&
                [[ -z "$(find "${root}/data/acme" -type l -print -quit)" ]] || return 1
            [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == "1" ]] ||
                chown -R "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${root}/data/acme" || return 1
        fi
        dockerTrafficScheduleRemove || return 1
    fi
    # 中继恢复可能只停止部分服务；关闭 IPv6 后再清理已无容器的受管网络。
    [[ "${ipv6Cleanup}" != 1 ]] || dockerIPv6NetworkManage cleanup || return 1
    dockerRenewalScheduleInstall "${renewalScheduleVersion}" && dockerGeoScheduleInstall &&
        dockerControlLogScheduleInstall && dockerControlSyncScheduleInstall || return 1
    DOCKER_CONFIG_SWITCHED=0
    DOCKER_CONFIG_STREAM_TRANSITION=0
    DOCKER_CONFIG_STREAM_HOST_TRANSITION=0
    DOCKER_CONFIG_WIREGUARD_MIGRATION=0
    [[ -z "${DOCKER_CONTROL_RESTORE_PLAN:-}" ]] ||
        printf '主控恢复完成；请查看 control peers list，为已禁用的 Peer 重新生成邀请。\n' >&2
    DOCKER_CONTROL_RESTORE_PLAN=
}

dockerCleanupConfigurationCandidate() {
    local root candidate=${DOCKER_CONFIG_CANDIDATE:-}
    [[ -n "${candidate}" ]] || return 0
    # 恢复预览须先按持久登记回收隔离资源，再删除候选及其中的私密材料。
    if [[ "${DOCKER_RECOVERY_STARTED:-0}" == 1 && "${action:-}" == preview &&
        "${candidate}" == "${DOCKER_RECOVERY_CANDIDATE:-}" ]]; then
        return 0
    fi
    if [[ "${DOCKER_CONFIG_SWITCHED:-0}" == 1 && "${DOCKER_CONFIG_WIREGUARD_MIGRATION:-0}" == 1 ]]; then
        dockerError "WireGuard 恢复未完成，保留原私密目录和候选: ${candidate}"
        return 1
    fi
    if [[ "${DOCKER_CONFIG_SWITCHED:-0}" == 1 &&
        ( -e "${candidate}/control-plan.json" ||
          -L "${candidate}/control-plan.json" ||
          -e "${candidate}/control-restore/control-plan.json" ||
          -L "${candidate}/control-restore/control-plan.json" ) ]]; then
        dockerError "配置恢复未完成，保留候选和版本计划: ${candidate}"
        return 1
    fi
    root=$(dockerInstallRoot) || return 1
    if [[ -z "${DOCKER_ASSESS_PROJECT:-}" ]] &&
        { [[ "${DOCKER_CONFIG_IPV6_TOUCHED:-0}" == 1 ]] ||
            { [[ -f "${candidate}/compose.json" && ! -L "${candidate}/compose.json" ]] &&
                jq -e --arg project "${PADM_DOCKER_PROJECT}" \
                    '.name == $project and .networks.ipv6 != null' "${candidate}/compose.json" >/dev/null; }; } &&
        ! { [[ -f "${root}/compose.json" && ! -L "${root}/compose.json" ]] &&
            jq -e '.networks.ipv6 != null' "${root}/compose.json" >/dev/null; }; then
        dockerIPv6NetworkManage cleanup || return 1
    fi
    if [[ -d "${candidate}" ]]; then
        dockerRemoveManagedTree "${root}" "${candidate}" || return 1
    fi
    DOCKER_CONFIG_CANDIDATE=
    DOCKER_CONFIG_IPV6_TOUCHED=0
}

dockerConfigurationInterrupted() {
    dockerRestoreConfiguration || dockerError "中断恢复未完成，保留恢复证据: ${DOCKER_CONFIG_BACKUP:-}"
    dockerCleanupConfigurationCandidate || true
    dockerRestoreTlsFiles || true
    dockerCleanupTlsCandidate || true
}

dockerRealityStreamDeploymentCheck() {
    local specFile realityStream
    for specFile in "$@"; do
        [[ -e "${specFile}" || -L "${specFile}" ]] || continue
        if ! [[ -f "${specFile}" && ! -L "${specFile}" ]] ||
            ! realityStream=$(jq -r -s '
                if length == 1 and (.[0] | type == "object")
                then (.[0].reality_stream != null)
                else error("规格必须是单个对象")
                end
            ' "${specFile}" 2>/dev/null); then
            dockerError '受管配置规格损坏或不安全，拒绝部署'
            return 1
        fi
        if [[ "${realityStream}" == true ]]; then
            dockerConfigureSpecValidate "${specFile}" || return 1
            jq -e '.["x-padm-reality-stream-deployment"] == true' \
                "$(dockerConfigureSchemaFile)" >/dev/null || return 1
            if jq -e '.reality_stream.host_website != null' "${specFile}" >/dev/null; then
                jq -e '.["x-padm-reality-stream-host-website"] == true' \
                    "$(dockerConfigureSchemaFile)" >/dev/null || return 1
            fi
            if jq -e '.reality_stream.host_website.network_mode == "host"' "${specFile}" >/dev/null; then
                jq -e '.["x-padm-reality-stream-host-network"] == true' \
                    "$(dockerConfigureSchemaFile)" >/dev/null || return 1
                dockerRealityStreamHostRuntimeCheck || return 1
            fi
        fi
    done
}

dockerRealityStreamStopServices() {
    local service ids id
    local -a containers=()
    # 使用项目和服务双标签限定已有容器，不依赖可能安装到一半的 Compose 文件。
    for service in "$@"; do
        case "${service}" in xray|nginx|nginx-stream) ;; *) return 1 ;; esac
        ids=$(docker ps -q --filter "label=com.docker.compose.project=${PADM_DOCKER_PROJECT}" \
            --filter "label=com.docker.compose.service=${service}") || return 1
        while IFS= read -r id; do
            [[ -n "${id}" ]] || continue
            [[ "${id}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
            containers+=("${id}")
        done <<<"${ids}"
    done
    [[ "${#containers[@]}" -eq 0 ]] || docker stop "${containers[@]}" >/dev/null
}

dockerRealityStreamTransitionPrepare() {
    local sourceSpec=$1 root currentSpec services service
    local -a owners=()
    root=$(dockerInstallRoot) || return 1
    currentSpec="${root}/config/spec.json"
    if ! jq -e '.reality_stream != null' "${sourceSpec}" >/dev/null 2>&1 &&
        ! { [[ -f "${currentSpec}" ]] && jq -e '.reality_stream != null' "${currentSpec}" >/dev/null; }; then
        return 0
    fi
    DOCKER_CONFIG_STREAM_TRANSITION=1
    if jq -e '.reality_stream.host_website.network_mode == "host"' "${sourceSpec}" >/dev/null 2>&1 ||
        jq -e '.reality_stream.host_website.network_mode == "host"' "${currentSpec}" >/dev/null 2>&1; then
        DOCKER_CONFIG_STREAM_HOST_TRANSITION=1
    fi
    if [[ ! -f "${root}/deployment.json" ]]; then
        dockerRealityStreamHostProbe "${sourceSpec}" ports
        return $?
    fi
    services=$(jq -r '[.listeners[] | select(.public_port == 443 and .transport == "tcp") | .service] |
      unique | .[]' "${root}/deployment.json") || {
        return 1
    }
    while IFS= read -r service; do
        [[ -n "${service}" ]] || continue
        case "${service}" in xray|nginx|nginx-stream) owners+=("${service}") ;; *) return 1 ;; esac
    done <<<"${services}"
    if [[ "${DOCKER_CONFIG_STREAM_HOST_TRANSITION}" == 1 ]]; then
        # 中继端口也由 Xray 发布，网络切换不能只停止公开 443 拥有者。
        dockerRealityStreamStopServices nginx xray nginx-stream || return 1
    elif [[ "${#owners[@]}" -gt 0 ]]; then
        dockerRealityStreamStopServices "${owners[@]}" || return 1
    fi
    dockerRealityStreamHostProbe "${sourceSpec}" ports
}

dockerClientEditXrayMatches() (
    local spec=$1 expected=$2 actual=$3 path name
    diff -qr -- "${expected}" "${actual}" >/dev/null && return 0
    [[ -d "${expected}" && ! -L "${expected}" && -d "${actual}" && ! -L "${actual}" ]] || return 1
    shopt -s dotglob nullglob
    for path in "${actual}"/*; do
        name=${path##*/}
        [[ -e "${expected}/${name}" || -L "${expected}/${name}" ]] || return 1
    done
    for path in "${expected}"/*; do
        name=${path##*/}
        case "${name}" in
        config.json|users.base)
            # 仅比较受管旧 SOCKS5 的等价字段，保留在线配置的原始文件。
            [[ -f "${path}" && ! -L "${path}" &&
                -f "${actual}/${name}" && ! -L "${actual}/${name}" ]] || return 1
            cmp -s -- "${path}" "${actual}/${name}" ||
                dockerXrayManagedConfigMatches "${spec}" "${path}" "${actual}/${name}" || return 1
            ;;
        *)
            [[ ! -L "${path}" && ! -L "${actual}/${name}" ]] || return 1
            if [[ -d "${path}" && -d "${actual}/${name}" ]]; then
                diff -qr --no-dereference -- "${path}" "${actual}/${name}" >/dev/null || return 1
            else
                [[ -f "${path}" && -f "${actual}/${name}" ]] &&
                    cmp -s -- "${path}" "${actual}/${name}" || return 1
            fi
            ;;
        esac
    done
    return 0
)

dockerClientEditMatches() {
    local root=$1 candidate=$2 directory groups
    # 只接受订阅字段的差异。流量采集可能改变可用账号，仍要比较最终渲染的运行文件。
    jq -es '
      def server:
        del(.cdn_entries) | .core.protocols |= map(
          if .id == 2 or .id == 32 then del(.xhttp.xmux, .xhttp.download, .xhttp.download_port) else . end);
      length == 2 and (.[0] | server) == (.[1] | server)
    ' "${root}/config/spec.json" "${candidate}/config/spec.json" >/dev/null || return 1
    cmp -s -- "${root}/compose.json" "${candidate}/compose.json" &&
        cmp -s -- "${root}/images.env" "${candidate}/images.runtime.env" &&
        jq -es 'length == 2 and (map(del(.previous_manifest_sha256)) | .[0] == .[1])' \
            "${root}/deployment.json" "${candidate}/deployment.json" >/dev/null || return 1
    dockerClientEditXrayMatches "${candidate}/config/spec.json" \
        "${candidate}/config/xray" "${root}/config/xray" || return 1
    for directory in config/{sing-box,nginx,net,control} secrets/tls data/{static,acme}; do
        diff -qr -- "${root}/${directory}" "${candidate}/${directory}" >/dev/null || return 1
    done
    groups=$(dockerSubscriptionReadState) &&
        jq -e --slurpfile expected "${candidate}/config/share-groups.json" \
            '$expected == [.]' <<<"${groups}" >/dev/null || return 1
    # 不在此路径新增或撤销 token，确保可用同一发布操作回滚。
    local oldTokens newTokens
    oldTokens=$(find "${root}/data/subscription" -mindepth 1 -printf '%P\n' | LC_ALL=C sort) &&
        newTokens=$(find "${candidate}/data/subscription" -mindepth 1 -printf '%P\n' | LC_ALL=C sort) &&
        [[ "${oldTokens}" == "${newTokens}" ]]
}

dockerClientEditRuntime() {
    local root=$1 ids id snapshot subscription mounted
    local -a containers
    ids=$(dockerComposeRun ps --all -q) && [[ -n "${ids}" ]] || return 1
    mapfile -t containers <<<"${ids}"
    for id in "${containers[@]}"; do [[ "${id}" =~ ^[a-f0-9]{12,64}$ ]] || return 1; done
    # 同名容器可能来自其他 Compose 覆盖文件，必须核对实际镜像、挂载和启动代次。
    snapshot=$(docker container inspect "${containers[@]}" | jq -ce --arg root "${root}" --arg project "${PADM_DOCKER_PROJECT}" \
        --slurpfile compose "${root}/compose.json" --slurpfile deployment "${root}/deployment.json" \
        --rawfile envFile "${root}/images.env" '
      def service: .Config.Labels["com.docker.compose.service"];
      ($envFile | split("\n") | map(select(length > 0) | split("=") | {key:.[0],value:.[1]}) | from_entries) as $env |
      $deployment[0].compose.profiles as $profiles |
      [$compose[0].services | to_entries[] |
        select((.value.profiles // [] | length) == 0 or
          any(.value.profiles[]; . as $profile | $profiles | index($profile))) | .key] as $expected |
      sort_by(service) | select(length > 0 and map(service) == ($expected | sort) and
        all(.[]; $compose[0].services[service] as $s |
          .State.Status == "running" and .State.Running and (.State.StartedAt | length > 0) and
          (if $s.healthcheck != null or .State.Health != null then .State.Health.Status == "healthy" else true end) and
          .Config.Labels["com.docker.compose.project"] == $project and
          .Config.Labels["com.docker.compose.project.working_dir"] == $root and
          .Config.Labels["com.docker.compose.project.config_files"] == ($root + "/compose.json") and
          .Config.Image == $env[($s.image | split(":")[0] | ltrimstr("${"))] and
          ([.Mounts[] | {type:.Type,source:.Source,target:.Destination,read_only:(.RW | not)}] | sort_by(.target)) ==
          ([$s.volumes[] | .source |= (sub("^\\$\\{PADM_(DOCKER|NET)_ROOT\\}"; $root))] | sort_by(.target)))) |
      map({Id, RestartCount, started_at:.State.StartedAt, service:service})
    ') || return 1
    subscription=$(jq -r '.[] | select(.service == "subscription") | .Id' <<<"${snapshot}") || return 1
    if [[ -n "${subscription}" ]]; then
        # 同名目录被替换后，inspect 仍显示旧挂载的原始路径。
        mounted=$(docker exec "${subscription}" python3 -c \
            'import os; s = os.stat("/var/lib/padm/subscription"); print(f"{s.st_dev}:{s.st_ino}")') &&
            [[ -n "${mounted}" && "${mounted}" == "$(stat -c '%d:%i' "${root}/data/subscription")" ]] || return 1
    fi
    printf '%s\n' "${snapshot}"
}

dockerClientEditCommit() {
    local root=$1 candidate=$2 backup=$3 runtime=$4 current
    # 让持锁进程的中断处理只恢复订阅和规格，避免整机回滚导致停机。
    local DOCKER_CONFIG_SWITCHED=client
    if dockerSubscriptionPublishPrepared "${root}" "${candidate}/data/subscription" &&
        mv -fT -- "${candidate}/config/spec.json" "${root}/config/spec.json" &&
        current=$(dockerClientEditRuntime "${root}") && [[ "${current}" == "${runtime}" ]]; then
        return 0
    fi
    dockerRestoreConfiguration || dockerError "客户端配置恢复未完成，请检查备份: ${backup}"
    return 1
}

dockerConfigureApply() {
    local sourceSpec=$1 tlsSource=${2:-} acmeSource=${3:-} mode=${4:-configure} businessSource=${5:-} siteSource=${6:-} siteTemplate=${7:-} sharesSource=${8:-} siteTitle=${9:-}
    local specFile candidate backup answer root managedFile wireguardRole backupPrefix=configure geoEnabled=false renewalEnabled=false
    local wireguardContainer='' recreateServices realityMonitorApply=0 clientRuntime
    local -a recreateTargets=()
    local DOCKER_WIREGUARD_INPUT=${10:-}
    local DOCKER_CONTROL_TRANSACTION=${DOCKER_CONTROL_TRANSACTION:-0}
    local DOCKER_CONTROL_SYNC_TRANSACTION=${DOCKER_CONTROL_SYNC_TRANSACTION:-0}
    # 来源输入仅在本次调用栈共享，恢复复用输入但不复用来源证明。
    # shellcheck disable=SC2034
    local DOCKER_FAIL2BAN_SOURCE_IPV4='' DOCKER_FAIL2BAN_SOURCE_IPV6=''
    [[ -z "${businessSource}" ]] || backupPrefix=business
    if [[ -n "${DOCKER_WIREGUARD_INPUT}" ]]; then
        root=$(dockerInstallRoot) || return "${PADM_DOCKER_RC_STATE}"
        if [[ "${FUNCNAME[1]:-}" == dockerRecoveryCommand ]]; then
            [[ ( "${mode}" == preview && "${action:-}" == preview ) ||
                ( "${mode}" == recovery && "${action:-}" == apply ) ]] &&
                [[ "${sourceSpec}" == "${DOCKER_RECOVERY_INPUT%/input}/draft/spec.json" ]] &&
                dockerWireGuardRecoveryInputCheck "${DOCKER_RECOVERY_CANDIDATE:-}" preparing &&
                dockerWireGuardMigrationRoleCheck "${sourceSpec}" "${DOCKER_WIREGUARD_INPUT}" ||
                return "${PADM_DOCKER_RC_STATE}"
        else
            [[ "${FUNCNAME[1]:-}" == dockerWireGuardMigrate &&
                "${DOCKER_WIREGUARD_INPUT}" == "${root}/.wireguard."*/wireguard &&
                "${DOCKER_WIREGUARD_INPUT%/wireguard}" != "${root}/.wireguard." &&
                "$(stat -c '%u:%a' "${DOCKER_WIREGUARD_INPUT%/wireguard}")" == 0:700 ]] &&
                dockerTrafficSafePath "${root}" "${DOCKER_WIREGUARD_INPUT}" &&
                dockerWireGuardMigrationDirectoryCheck "${DOCKER_WIREGUARD_INPUT}" &&
                jq -e 'any(.host_integrations[]; .type == "wireguard")' "${sourceSpec}" >/dev/null ||
                return "${PADM_DOCKER_RC_STATE}"
            if [[ "${sourceSpec}" == "${root}/config/spec.json" ]]; then
                dockerWireGuardMigrationRoleCheck "${sourceSpec}" "${root}/secrets/net/wireguard" &&
                    dockerWireGuardMigrationRoleCheck "${sourceSpec}" "${DOCKER_WIREGUARD_INPUT}" &&
                    dockerWireGuardMigrationDependenciesCheck "${sourceSpec}" ||
                    return "${PADM_DOCKER_RC_CONFLICT}"
            else
                [[ "${sourceSpec}" == "${DOCKER_WIREGUARD_INPUT%/wireguard}/spec.json" ]] ||
                    return "${PADM_DOCKER_RC_STATE}"
                wireguardRole=$(dockerWireGuardMigrationSpecRole "${root}/config/spec.json" \
                    "${sourceSpec}" "${DOCKER_WIREGUARD_INPUT}") &&
                    dockerWireGuardMigrationRoleCheck "${root}/config/spec.json" "${root}/secrets/net/wireguard" &&
                    dockerWireGuardMigrationRoleCheck "${sourceSpec}" "${DOCKER_WIREGUARD_INPUT}" &&
                    dockerWireGuardMigrationDependenciesCheck "${root}/config/spec.json" ||
                    return "${PADM_DOCKER_RC_CONFLICT}"
                # 只在完整差异与双端地址均核准后授权本次调用，继承的控制事务继续有效。
                case "${wireguardRole}" in
                main) DOCKER_CONTROL_TRANSACTION=1 ;;
                controlled) DOCKER_CONTROL_SYNC_TRANSACTION=1 ;;
                *) return "${PADM_DOCKER_RC_CONFLICT}" ;;
                esac
            fi
        fi
    fi
    case "${mode}" in
    configure|preview|interactive|confirmed) ;;
    recovery)
        [[ "${FUNCNAME[1]:-}" == dockerRecoveryCommand &&
            "${action:-}" == apply && -n "${DOCKER_RECOVERY_INPUT:-}" ]] ||
            return "${PADM_DOCKER_RC_USAGE}"
        ;;
    *) return "${PADM_DOCKER_RC_USAGE}" ;;
    esac
    if [[ -n "${DOCKER_RECOVERY_CONTROLLER_SPEC:-}" ]]; then
        dockerControllerRecoveryInputCheck "${sourceSpec}" "${mode}" ||
            return "${PADM_DOCKER_RC_STATE}"
        DOCKER_CONTROL_TRANSACTION=1
    fi
    [[ -z "${siteTitle}" || -n "${siteTemplate}" ]] || return "${PADM_DOCKER_RC_USAGE}"
    if [[ -n "${siteTemplate}" ]]; then
        [[ -z "${siteSource}" ]] &&
            dockerSiteTemplateInputsValidate "${sourceSpec}" "${siteTemplate}" "$(dockerCurrentBundlePath)" &&
            dockerSiteTemplateInputsValidate "${sourceSpec}" "${siteTemplate}" "${DOCKER_STAGED_BUNDLE_PATH:-}" ||
            return "${PADM_DOCKER_RC_STATE}"
    fi
    dockerControlRecoveryCheck || return "${PADM_DOCKER_RC_STATE}"
    dockerConfigureSpecValidate "${sourceSpec}" || return "${PADM_DOCKER_RC_STATE}"
    dockerAcmeWebrootTransitionValidate "${sourceSpec}" || return "${PADM_DOCKER_RC_CONFLICT}"
    dockerControlSyncTransitionValidate "${sourceSpec}" || return "${PADM_DOCKER_RC_CONFLICT}"
    dockerControlSyncScheduleSpecCheck "${sourceSpec}" || return "${PADM_DOCKER_RC_CONFLICT}"
    dockerControlTransitionValidate "${sourceSpec}" || return "${PADM_DOCKER_RC_CONFLICT}"
    root=$(dockerInstallRoot) || return "${PADM_DOCKER_RC_STATE}"
    if [[ "${mode}" == configure ]] &&
        jq -e 'any(.core.protocols[]; .id == 3 and .hy2.masquerade == "local")' "${sourceSpec}" >/dev/null; then
        for managedFile in config/spec.json deployment.json images.env compose.json; do
            dockerTrafficSafePath "${root}" "${root}/${managedFile}" &&
                [[ -f "${root}/${managedFile}" && -O "${root}/${managedFile}" ]] || {
                dockerError 'configure local 需要已有受管部署，不能首次导入本地网页入口'
                return "${PADM_DOCKER_RC_STATE}"
            }
        done
        dockerPrivateFileIsRestricted "${root}/config/spec.json" &&
            dockerComposeFile >/dev/null &&
            dockerManagedSpecMatchesDeployment "${root}/config/spec.json" "${root}/deployment.json" "${root}/images.env" &&
            dockerTrafficSafePath "${root}" "${root}/data/static" &&
            dockerSiteStateValidate "${root}/config/spec.json" "${root}" &&
            jq -en --slurpfile current "${root}/config/spec.json" --slurpfile next "${sourceSpec}" '
              $current[0].site.mode == "static" and
              all($next[0].core.protocols[] | select(.id == 3 and .hy2.masquerade == "local");
                . as $entry | any($current[0].core.protocols[];
                  .id == 3 and .core == "sing-box" and .listener_id == $entry.listener_id))
            ' >/dev/null 2>&1 || {
            dockerError 'configure local 仅支持已有 Hysteria2 入口及已发布的受管静态网页'
            return "${PADM_DOCKER_RC_STATE}"
        }
    fi
    dockerRealityStreamDeploymentCheck "${sourceSpec}" "${root}/config/spec.json" ||
        return "${PADM_DOCKER_RC_STATE}"
    dockerTrafficRuntimeCheck "$(jq -r '[.core.type, .core.secondary_type] | .[] | select(. != null)' "${sourceSpec}")" ||
        return "${PADM_DOCKER_RC_HOST}"
    [[ "${mode}" != configure ]] || dockerTrafficBeforeChange
    dockerCreateConfigurationCandidate || return "${PADM_DOCKER_RC_STATE}"
    candidate=${DOCKER_CONFIG_CANDIDATE}
    specFile="${candidate}/request.json"
    cp -- "${sourceSpec}" "${specFile}" && chmod 0600 "${specFile}" || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    }
    dockerConfigureSpecValidate "${specFile}" || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    }
    dockerConfigureReleaseValidate "${specFile}" || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_MANIFEST}"
    }
    # 精确撤销不依赖未改动目标在线；冻结后再次比较，不能夹带其它规格变更。
    if [[ "${FUNCNAME[1]:-}" == dockerRealityMonitorApplyCandidate ]]; then
        realityMonitorApply=1
        dockerRealityMonitorValidateDraft "${sourceSpec}" "${specFile}"
    elif [[ "${FUNCNAME[1]:-}" == dockerEditCommand &&
        ( "${tproxyAction:-}" == off || "${tunAction:-}" == off ) ]]; then
        dockerEditCompatibilityValidate "${normalized:-}" "${specFile}"
    else
        dockerRealityTargetsValidate "${specFile}"
    fi || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    }
    dockerHostIntegrationInputsValidate "${specFile}" || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    }
    dockerConfigurePortsAvailable "${specFile}" || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_CONFLICT}"
    }
    if ! dockerGenerateCandidate "${specFile}" "${candidate}" "${tlsSource}" "${acmeSource}" "${businessSource}" "${siteSource}" "${siteTemplate}" "${sharesSource}" "${siteTitle}"; then
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    fi
    specFile="${candidate}/config/spec.json"
    # 生成器权限准备完成后复制私密库，普通配置更新不能接管在线库。
    if [[ -n "${DOCKER_RECOVERY_INPUT:-}" ]] &&
        ! python3 -B "${DOCKER_LIB_DIR}/recovery.py" reality-inputs \
            --directory "${DOCKER_RECOVERY_INPUT}" --destination "${candidate}" >/dev/null; then
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    fi
    if [[ -n "${DOCKER_RECOVERY_INPUT:-}" ]] &&
        ! { python3 -B "${DOCKER_LIB_DIR}/recovery.py" renewal-inputs \
            --directory "${DOCKER_RECOVERY_INPUT}" --destination "${candidate}" >/dev/null &&
            dockerRenewalRegistryValidate "${candidate}/secrets/renewal"; }; then
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    fi
    if [[ -n "${DOCKER_RECOVERY_INPUT:-}" ]] &&
        ! { [[ -d "${candidate}/data/acme" && ! -L "${candidate}/data/acme" &&
                -z "$(find "${candidate}/data/acme" -mindepth 1 -print -quit)" ]] &&
            chown 0:0 "${candidate}/data/acme" && chmod 0700 "${candidate}/data/acme" &&
            python3 -B "${DOCKER_LIB_DIR}/recovery.py" acme-inputs \
                --directory "${DOCKER_RECOVERY_INPUT}" --destination "${candidate}" >/dev/null; }; then
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    fi
    if [[ "${mode}" == preview && "${FUNCNAME[1]:-}" == dockerRecoveryCommand ]] &&
        ! dockerRecoveryPreviewIsolate "${candidate}"; then
        return "${PADM_DOCKER_RC_STATE}"
    fi
    if ! dockerValidateCandidate "${specFile}" "${candidate}"; then
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    fi
    if [[ "${mode}" == preview ]]; then
        printf '候选配置校验通过，预览未提交。\n'
        dockerCleanupConfigurationCandidate || return "${PADM_DOCKER_RC_STATE}"
        return 0
    fi
    if [[ "${mode}" == recovery ]]; then
        # 空目标没有旧配置快照；先持久保存停机输入，再允许首次业务写入。
        if [[ -d "${candidate}/config/xray/geo" ]]; then
            geoEnabled=$(jq -er '.enabled | select(type == "boolean") | tostring' \
                "${candidate}/config/xray/geo/state.json") || return "${PADM_DOCKER_RC_STATE}"
        fi
        if dockerRenewalEnabled "${candidate}/secrets/renewal"; then
            renewalEnabled=true
        else
            [[ "$?" == 1 ]] || return "${PADM_DOCKER_RC_STATE}"
        fi
        backup="${candidate}/empty-backup"
        mkdir -m 0700 -- "${backup}" && : >"${backup}/present" &&
            chmod 0600 "${backup}/present" || return "${PADM_DOCKER_RC_STATE}"
        python3 -B "${DOCKER_LIB_DIR}/recovery.py" transaction-prepare \
            --root "${root}" --project "${PADM_DOCKER_PROJECT}" --candidate "${candidate}" \
            --input-stage "${DOCKER_RECOVERY_INPUT%/input}" || return "${PADM_DOCKER_RC_STATE}"
        if [[ -n "${DOCKER_RECOVERY_CONTROLLER_SPEC:-}" ]] &&
            ! dockerControlAccessLogEnsure "${root}" "${specFile}"; then
            return "${PADM_DOCKER_RC_STATE}"
        fi
        if ! dockerInstallCandidate "${candidate}" "${backup}" ||
            { [[ -d "${candidate}/data/reality-targets" ]] &&
                ! mv -- "${candidate}/data/reality-targets" "${root}/data/"; } ||
            { [[ -d "${candidate}/secrets/renewal" ]] &&
                ! mv -- "${candidate}/secrets/renewal" "${root}/secrets/"; } ||
            ! dockerEnsureRuntimeDataPermissions ||
            ! dockerComposeRun up -d --force-recreate --wait --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT:-60}" ||
            ! dockerTrafficScheduleInstall ||
            { [[ "${geoEnabled}" == true ]] &&
                ! dockerGeoScheduleInstall; } ||
            { [[ "${renewalEnabled}" == true ]] &&
                ! dockerRenewalScheduleInstall; }; then
            dockerError '灾备恢复安装或健康检查失败，正在撤销本次恢复'
            return "${PADM_DOCKER_RC_COMPOSE}"
        fi
        python3 -B "${DOCKER_LIB_DIR}/recovery.py" transaction-commit \
            --root "${root}" --project "${PADM_DOCKER_PROJECT}" || return "${PADM_DOCKER_RC_STATE}"
        DOCKER_CONFIG_SWITCHED=0
        dockerRecoveryRecover || return "${PADM_DOCKER_RC_STATE}"
        printf '灾备恢复已提交。\n'
        return 0
    fi
    if [[ "${mode}" == interactive ]]; then
        dockerSetupRead answer '候选配置已验证，确认提交？[y/N]: ' n || answer=n
        case "${answer}" in
        y|Y|yes|YES) ;;
        *)
            printf '已取消配置编辑。\n'
            dockerCleanupConfigurationCandidate || return "${PADM_DOCKER_RC_STATE}"
            return 0
            ;;
        esac
    fi
    dockerFail2banSourceInputsPrepare "${specFile}" "${root}/config/spec.json" || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    }
    if [[ "${mode}" != configure ]]; then
        # 确认后才采集旧核心，并以最新额度状态重渲染候选账号。
        dockerTrafficBeforeChange
        if [[ -n "${businessSource}" ]]; then
            dockerBusinessPrepareCandidate "${businessSource}" "${candidate}"
        else
            dockerTrafficPrepareCandidate "${candidate}"
        fi &&
            dockerPrepareCandidatePermissions "${candidate}" &&
            dockerValidateCandidate "${specFile}" "${candidate}" || {
            dockerCleanupConfigurationCandidate || true
            return "${PADM_DOCKER_RC_STATE}"
        }
    fi
    dockerControlAccessLogEnsure "${root}" "${specFile}" || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    }
    dockerBackupConfiguration "${backupPrefix}" || {
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    }
    backup=${DOCKER_CONFIG_BACKUP}
    if [[ "${FUNCNAME[1]:-}" == dockerEditCommand && -n "${xhttpAction:-}${cdnAction:-}" &&
        -z "${tlsSource}${acmeSource}${businessSource}${siteSource}${siteTemplate}${sharesSource}${DOCKER_WIREGUARD_INPUT}" ]] &&
        dockerClientEditMatches "${root}" "${candidate}" &&
        clientRuntime=$(dockerClientEditRuntime "${root}"); then
        if ! dockerClientEditCommit "${root}" "${candidate}" "${backup}" "${clientRuntime}"; then
            dockerError "订阅更新失败，已尝试原位恢复，回滚快照: ${backup}"
            dockerCleanupConfigurationCandidate || true
            return "${PADM_DOCKER_RC_COMPOSE}"
        fi
        dockerCleanupConfigurationCandidate || return "${PADM_DOCKER_RC_STATE}"
        printf '客户端配置和订阅已更新，容器未重建，回滚快照: %s\n' "${backup}"
        return 0
    fi
    if [[ "${realityMonitorApply}" == 1 ]]; then
        dockerRealityMonitorRecordBackup "${backup}" || {
            dockerCleanupConfigurationCandidate || true
            return "${PADM_DOCKER_RC_STATE}"
        }
    fi
    # A controlled peer can rely on an endpoint learned by the live WireGuard interface.
    if [[ "${DOCKER_CONTROL_SYNC_TRANSACTION}" == 1 && -z "${DOCKER_WIREGUARD_INPUT}" ]] &&
        cmp -s -- "${root}/compose.json" "${candidate}/compose.json" &&
        cmp -s -- "${root}/images.env" "${candidate}/images.runtime.env" &&
        recreateServices=$(jq -er --slurpfile deployment "${candidate}/deployment.json" '
          .services as $services | $deployment[0].compose.profiles as $profiles |
          if $services["net-wireguard"] == null or ($profiles | index("net-wireguard")) == null or
             ($deployment[0].host_integrations | map(.type)) != ["wireguard"] or
             any($services[]; (.depends_on // {} | has("net-wireguard")))
          then empty
          else $services | to_entries[] | select(.key != "net-wireguard") |
            select((.value.profiles // [] | length) == 0 or
              any(.value.profiles[]; . as $profile | $profiles | index($profile))) | .key
          end
        ' "${candidate}/compose.json") &&
        wireguardContainer=$(dockerWireGuardContainer running 2>/dev/null); then
        mapfile -t recreateTargets <<<"${recreateServices}"
    fi
    if ! dockerInstallCandidate "${candidate}" "${backup}" "${realityMonitorApply}" ||
        ! dockerEnsureRuntimeDataPermissions ||
        ! dockerComposeRun up -d --force-recreate --wait --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT:-60}" "${recreateTargets[@]}" ||
        { [[ -n "${wireguardContainer}" ]] && [[ "$(dockerWireGuardContainer running)" != "${wireguardContainer}" ]]; } ||
        ! dockerTrafficScheduleInstall ||
        ! dockerRenewalScheduleInstall ||
        ! dockerGeoScheduleInstall ||
        ! dockerControlLogScheduleInstall ||
        ! dockerControlSyncScheduleInstall ||
        { [[ "${realityMonitorApply}" == 1 ]] &&
            ! dockerRealityMonitorVerifyCommit "${root}" "${candidate}"; }; then
        if [[ "${DOCKER_CONFIG_SWITCHED:-0}" == 1 ]]; then
            dockerError '候选部署启动或提交前验证失败，正在恢复旧配置'
            if ! dockerRestoreConfiguration; then
                dockerError "旧配置恢复失败，请检查备份: ${backup}"
            fi
        else
            dockerError '部署前检查失败，旧配置与恢复证据已保留'
        fi
        dockerCleanupConfigurationCandidate || true
        return "${PADM_DOCKER_RC_COMPOSE}"
    fi
    DOCKER_CONFIG_SWITCHED=0
    DOCKER_CONFIG_STREAM_TRANSITION=0
    DOCKER_CONFIG_STREAM_HOST_TRANSITION=0
    DOCKER_CONFIG_WIREGUARD_MIGRATION=0
    dockerCleanupConfigurationCandidate || return "${PADM_DOCKER_RC_STATE}"
    printf 'Docker 配置已提交，回滚快照: %s\n' "${backup}"
}

dockerConfigureCommand() {
    local specFile= manifest= bundle= controlBundle=
    while [[ "$#" -gt 0 ]]; do
        case "$1" in
        --spec)
            [[ "$#" -ge 2 && -n "$2" && "$2" != --* ]] || return "${PADM_DOCKER_RC_USAGE}"
            specFile=$2
            shift 2
            ;;
        --manifest|--bundle|--control-bundle)
            [[ "$#" -ge 2 && -n "$2" && "$2" != --* ]] || return "${PADM_DOCKER_RC_USAGE}"
            case "$1" in
            --manifest) manifest=$2 ;;
            --bundle) bundle=$2 ;;
            --control-bundle) controlBundle=$2 ;;
            esac
            shift 2
            ;;
        *) return "${PADM_DOCKER_RC_USAGE}" ;;
        esac
    done
    [[ -n "${specFile}" ]] || {
        dockerError 'configure 需要 --spec <JSON 文件>'
        return "${PADM_DOCKER_RC_USAGE}"
    }
    specFile=$(cd -- "$(dirname -- "${specFile}")" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$(basename -- "${specFile}")") ||
        return "${PADM_DOCKER_RC_USAGE}"
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    dockerLockInstalledDeployment || return $?
    dockerConfigureSpecValidate "${specFile}" || return "${PADM_DOCKER_RC_STATE}"
    dockerAcmeWebrootTransitionValidate "${specFile}" || return "${PADM_DOCKER_RC_CONFLICT}"
    dockerConfigureReleasePrepare "${manifest}" "${bundle}" "${controlBundle}" || return $?
    dockerConfigureReleaseValidate "${specFile}" || return "${PADM_DOCKER_RC_MANIFEST}"
    dockerConfigureApply "${specFile}"
}

dockerDomainIsValid() {
    jq -en --arg value "$1" '
      $value | test("^(?=.{1,253}$)(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.)+[A-Za-z]{2,63}$")
    ' >/dev/null 2>&1
}

dockerEmailIsValid() {
    local regex=$'^[A-Za-z0-9.!#$%&\'*+/=?^_\x60{|}~-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,63}$'
    [[ "$1" =~ ${regex} ]]
}

dockerImageReferenceIsValid() {
    [[ "$1" =~ ^[a-z0-9][a-z0-9._/:@-]*:[A-Za-z0-9._-]+@sha256:[a-f0-9]{64}$ ]]
}

dockerResolveOpsImage() {
    local requested=${1:-} root value count
    root=$(dockerInstallRoot) || return 1
    dockerTrafficSafePath "${root}" "${root}/deployment.json" &&
        dockerTrafficSafePath "${root}" "${root}/config/spec.json" &&
        dockerTrafficSafePath "${root}" "${root}/images.env" || return 1
    if [[ -n "${requested}" && ! -e "${root}/deployment.json" ]]; then
        dockerImageReferenceIsValid "${requested}" || return 1
        printf '%s\n' "${requested}"
        return 0
    fi
    [[ -f "${root}/images.env" && ! -L "${root}/images.env" ]] || return 1
    count=$(grep -c '^PADM_OPS_IMAGE=' "${root}/images.env" 2>/dev/null || true)
    [[ "${count}" == "1" ]] || return 1
    value=$(sed -n 's/^PADM_OPS_IMAGE=//p' "${root}/images.env") || return 1
    dockerImageReferenceIsValid "${value}" || return 1
    [[ -z "${requested}" || "${requested}" == "${value}" ]] || return 1
    if [[ -e "${root}/deployment.json" ]]; then
        padmDockerDeploymentIdentityValid "${root}/deployment.json" &&
            jq -e --arg digest "${value##*@}" '.images.ops.index_digest == $digest' \
                "${root}/deployment.json" >/dev/null || return 1
        if [[ -e "${root}/config/spec.json" ]]; then
            dockerManagedSpecMatchesDeployment "${root}/config/spec.json" \
                "${root}/deployment.json" "${root}/images.env" || return 1
        fi
    fi
    printf '%s\n' "${value}"
}

dockerResolveRegularFile() {
    local path=$1 resolved
    [[ -f "${path}" && ! -L "${path}" ]] || return 1
    resolved=$(cd -- "$(dirname -- "${path}")" 2>/dev/null &&
        printf '%s/%s\n' "$(pwd -P)" "$(basename -- "${path}")") || return 1
    [[ -f "${resolved}" && ! -L "${resolved}" ]] || return 1
    printf '%s\n' "${resolved}"
}

dockerPrivateFileIsRestricted() {
    local path=$1 mode
    mode=$(stat --format=%a -- "${path}" 2>/dev/null) || return 1
    [[ "${mode}" =~ ^[0-7]{3,4}$ ]] || return 1
    (( (8#${mode} & 077) == 0 ))
}

dockerCreateTlsCandidate() {
    local root candidate
    root=$(dockerInstallRoot) || return 1
    candidate=$(mktemp -d "${root}/.tls.XXXXXX") || return 1
    DOCKER_TLS_CANDIDATE=${candidate}
    dockerManagedPathIsSafe "${root}" "${candidate}" || return 1
    chmod 0750 "${candidate}" || return 1
    if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != "1" ]]; then
        chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${candidate}" || return 1
    fi
    DOCKER_TLS_BACKUP=
    DOCKER_TLS_SWITCHED=0
}

dockerCleanupTlsCandidate() {
    local root candidate=${DOCKER_TLS_CANDIDATE:-}
    [[ "${#DOCKER_ACME_STOPPED[@]}" == 0 && -z "${DOCKER_ACME_CONTAINER:-}" &&
        -z "${DOCKER_ACME_BOOTSTRAP_CONTAINER:-}" && -z "${DOCKER_ACME_WEBROOT:-}" ]] || {
        dockerError 'ACME 服务尚未恢复，保留候选账户以便重试'
        return 1
    }
    [[ -n "${candidate}" ]] || return 0
    root=$(dockerInstallRoot) || return 1
    [[ ! -d "${candidate}" ]] || dockerRemoveManagedTree "${root}" "${candidate}" || return 1
    DOCKER_TLS_CANDIDATE=
    DOCKER_ACME_RUNNING=null
}

dockerRecoveryAcmeValidate() {
    local specFile=$1 candidate=$2 domain image helper credentials credentialsCopy= status=0
    local -a credentialMount=() credentialArgs=()
    domain=$(jq -er '.tls.domain' "${specFile}") &&
        image=$(jq -er '.images.ops' "${specFile}") || return 1
    dockerDomainIsValid "${domain}" || return 1
    helper="${DOCKER_LIB_DIR}/acme_recovery.py"
    [[ -f "${helper}" && ! -L "${helper}" ]] || return 1
    [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 ]] ||
        chown -R "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" \
            "${candidate}/data/acme" || return 1
    credentials="${candidate}/secrets/renewal/${domain}/credentials.env"
    dockerTrafficSafePath "${candidate}" "${credentials}" || return 1
    if [[ -e "${credentials}" ]]; then
        dockerRenewalCredentialsValidate "${credentials}" || return 1
        # 登记保持 root 私密权限，容器只读校验一次性副本。
        credentialsCopy=$(mktemp "${candidate}/.acme-credentials.XXXXXX") || return 1
        if ! cat -- "${credentials}" >"${credentialsCopy}" ||
            { [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != 1 ]] &&
                ! chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${credentialsCopy}"; }; then
            rm -f -- "${credentialsCopy}"
            return 1
        fi
        credentialMount=(--volume "${credentialsCopy}:/credentials:ro")
        credentialArgs=(--credentials /credentials)
    fi
    # 私密材料只读挂载且不联网；容器内使用可信 OpenSSL，不执行归档配置。
    docker run -i --rm --pull=never --network none --read-only \
        --user "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" \
        --cap-drop ALL --security-opt no-new-privileges \
        --tmpfs /tmp:rw,noexec,nosuid,nodev,size=8m \
        --label io.padm.mode=docker --label io.padm.project="${PADM_DOCKER_PROJECT}" \
        --volume "${candidate}/data/acme:/acme:ro" \
        --volume "${candidate}/secrets/tls:/tls:ro" \
        "${credentialMount[@]}" \
        --entrypoint python3 "${image}" -B - check \
        --home /acme --domain "${domain}" --tls-directory /tls \
        "${credentialArgs[@]}" <"${helper}" >/dev/null || status=$?
    [[ -z "${credentialsCopy}" ]] || rm -f -- "${credentialsCopy}" || status=1
    return "${status}"
}

dockerTlsValidateCandidate() {
    local image=$1 candidate=$2 domain=$3
    local -a runner=(docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges)
    [[ -z "${DOCKER_ASSESS_PROJECT:-}" ]] || runner=(dockerRealityProbeRun 30)
    "${runner[@]}" --tmpfs /tmp:rw,noexec,nosuid,nodev,size=8m \
        --label io.padm.mode=docker --label io.padm.project="${PADM_DOCKER_PROJECT}" \
        --volume "${candidate}:/candidate:ro" --entrypoint python3 "${image}" -c '
import ssl
import subprocess
import sys
import time

path = sys.argv[1]
text = subprocess.run(
    ["openssl", "x509", "-in", path, "-noout", "-startdate", "-enddate"],
    check=True, capture_output=True, text=True,
).stdout.splitlines()
values = {}
for line in text:
    name, value = line.split("=", 1)
    values[name] = ssl.cert_time_to_seconds(value)
now = time.time()
if not (values["notBefore"] <= now < values["notAfter"]):
    raise SystemExit(1)
' "/candidate/${domain}.crt" >/dev/null || {
        dockerError '候选证书尚未生效或已过期'
        return 1
    }
    "${runner[@]}" --tmpfs /tmp:rw,noexec,nosuid,nodev,size=8m \
        --label io.padm.mode=docker --label io.padm.project="${PADM_DOCKER_PROJECT}" \
        --volume "${candidate}:/candidate:ro" "${image}" tls-check \
        "/candidate/${domain}.crt" "/candidate/${domain}.key" "${domain}" >/dev/null || {
        dockerError '候选证书、私钥或域名校验失败'
        return 1
    }
}

dockerCoreTlsDomains() {
    local core=$1 config=$2
    [[ "${core}" == xray || "${core}" == sing-box ]] &&
        [[ -f "${config}" && ! -L "${config}" ]] || return 1
    jq -ces --arg core "${core}" '
      def domain: type == "string" and test("^(?=.{1,253}$)(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\\.)+[A-Za-z]{2,63}$");
      def pair:
        if (.cert | type) != "string" or (.key | type) != "string" then
          error("核心 TLS 必须使用受管文件")
        else
          . as $pair |
          ($pair.cert | ltrimstr("/etc/padm/secrets/tls/") | rtrimstr(".crt")) as $d |
          if ($d | domain) and
            $pair.cert == ("/etc/padm/secrets/tls/" + $d + ".crt") and
            $pair.key == ("/etc/padm/secrets/tls/" + $d + ".key") then $d
          else error("核心 TLS 证书和私钥必须属于同一受管域名") end
        end;
      if length != 1 or (.[0] | type) != "object" or (.[0].inbounds | type) != "array" then
        error("核心 TLS 输入必须是单个核心配置")
      else .[0] end |
      [if $core == "xray" then
        .inbounds[] | select(.streamSettings.security == "tls") |
        .streamSettings.tlsSettings.certificates |
        if type != "array" or length == 0 then error("Xray TLS 缺少证书") else .[] end |
        select((.usage // "encipherment") == "encipherment") |
        {cert: .certificateFile, key: .keyFile} | pair
       else
        .inbounds[] | select(.tls.enabled == true and .tls.reality.enabled != true) |
        {cert: .tls.certificate_path, key: .tls.key_path} | pair
       end] | unique
    ' "${config}"
}

dockerTlsConsumers() {
    local domain=$1 root core cores domains consumers='[]' image config nginxDomain count imageKey unsafe
    local nginxTlsExpected=true specFile
    root=$(dockerInstallRoot) || return 1
    dockerDomainIsValid "${domain}" &&
        dockerTrafficSafePath "${root}" "${root}/deployment.json" || return 1
    [[ -e "${root}/deployment.json" ]] || { printf '[]\n'; return 0; }
    dockerTrafficSafePath "${root}" "${root}/compose.json" &&
        dockerTrafficSafePath "${root}" "${root}/images.env" &&
        [[ -f "${root}/compose.json" && ! -L "${root}/compose.json" ]] &&
        dockerDeploymentFileValidate "${root}/deployment.json" || return 1
    [[ -f "${root}/images.env" && ! -L "${root}/images.env" ]] || return 1
    count=$(grep -c '^PADM_DOCKER_ROOT=' "${root}/images.env" || true)
    [[ "${count}" == 1 && "$(sed -n 's/^PADM_DOCKER_ROOT=//p' "${root}/images.env")" == "${root}" ]] || return 1
    cores=$(dockerTrafficCore) || return 1
    while IFS= read -r core; do
        config="${root}/config/${core}/config.json"
        jq -e --arg core "${core}" '
          [.services[$core].volumes[]? |
            select(.target == ("/etc/padm/" + $core) or
              (.target | startswith("/etc/padm/" + $core + "/")))] |
          length == 1 and .[0].target == ("/etc/padm/" + $core) and
          .[0].type == "bind" and .[0].read_only == true and
          .[0].source == ("${PADM_DOCKER_ROOT}/config/" + $core)
        ' "${root}/compose.json" >/dev/null || return 1
        dockerTrafficSafePath "${root}" "${config}" &&
            unsafe=$(find "${root}/config/${core}" ! -type f ! -type d -print -quit) &&
            [[ -z "${unsafe}" ]] || return 1
        if [[ "${core}" == xray && -d "${root}/config/xray/geo" ]]; then
            dockerGeoStateValidate "${root}/config/xray/geo" || return 1
        fi
        unsafe=$(find "${root}/config/${core}" -name '*.json' ! -name config.json \
            ! -path "${root}/config/xray/geo/state.json" -print -quit) &&
            [[ -z "${unsafe}" ]] || return 1
        domains=$(dockerCoreTlsDomains "${core}" "${config}") || return 1
        jq -e --arg domain "${domain}" 'index($domain) != null' <<<"${domains}" >/dev/null || continue
        jq -e --arg core "${core}" '.compose.profiles | index("core-" + $core) != null' \
            "${root}/deployment.json" >/dev/null || return 1
        if [[ "${core}" == xray ]]; then
            image='${PADM_XRAY_IMAGE:?PADM_XRAY_IMAGE is required}'
        else
            image='${PADM_SINGBOX_IMAGE:?PADM_SINGBOX_IMAGE is required}'
        fi
        jq -e --arg core "${core}" --arg image "${image}" '
          .services[$core] |
          .image == $image and (.profiles | index("core-" + $core)) != null and
          ([.volumes[]? | select(.target == "/etc/padm/secrets/tls" or
              (.target | startswith("/etc/padm/secrets/tls/")))] |
            length == 1 and .[0].type == "bind" and .[0].read_only == true and
            .[0].target == "/etc/padm/secrets/tls" and
            .[0].source == "${PADM_DOCKER_ROOT}/secrets/tls")
        ' "${root}/compose.json" >/dev/null || return 1
        consumers=$(jq -c --arg core "${core}" '. + [$core]' <<<"${consumers}") || return 1
    done <<<"${cores}"
    specFile="${root}/config/spec.json"
    if [[ -f "${specFile}" ]] &&
        jq -e '.reality_stream.host_website.network_mode == "host"' "${specFile}" >/dev/null; then
        dockerTrafficSafePath "${root}" "${specFile}" &&
            dockerConfigureSpecValidate "${specFile}" &&
            dockerManagedSpecMatchesDeployment "${specFile}" "${root}/deployment.json" "${root}/images.env" &&
            dockerTrafficSafePath "${root}" "${root}/config/nginx/stream/host-main" &&
            unsafe=$(find "${root}/config/nginx" ! -type f ! -type d -print -quit) &&
            [[ -z "${unsafe}" ]] &&
            cmp -s -- "${root}/config/nginx/stream/host-main" \
                <(dockerGenerateRealityStreamMain "${specFile}" /dev/stdout) &&
            dockerRealityStreamConfigMatches "${specFile}" "${root}/config/nginx/stream/reality.conf" &&
            jq -e --slurpfile expected <(dockerGenerateCompose "${specFile}" /dev/stdout "${root}") '
              def stream: .services["nginx-stream"] | .labels |= del(."io.padm.release");
              stream == ($expected[0] | stream) and
              .services.xray.ports == $expected[0].services.xray.ports and
              .services.xray.network_mode == $expected[0].services.xray.network_mode
            ' "${root}/compose.json" >/dev/null || return 1
    elif jq -e '.services | has("nginx-stream")' "${root}/compose.json" >/dev/null; then
        return 1
    fi
    if jq -e '.compose.profiles | index("nginx") != null' "${root}/deployment.json" >/dev/null; then
        jq -e '[.services.nginx.volumes[]? |
          select(.target == "/etc/nginx/http.d" or (.target | startswith("/etc/nginx/http.d/")))] |
          length == 1 and .[0].type == "bind" and .[0].read_only == true and
          .[0].target == "/etc/nginx/http.d" and .[0].source == "${PADM_DOCKER_ROOT}/config/nginx"
        ' "${root}/compose.json" >/dev/null || return 1
        dockerTrafficSafePath "${root}" "${root}/config/nginx/default.conf" || return 1
        [[ -f "${root}/config/nginx/default.conf" && ! -L "${root}/config/nginx/default.conf" ]] || return 1
        unsafe=$(find "${root}/config/nginx" ! -type f ! -type d -print -quit) &&
            [[ -z "${unsafe}" ]] || return 1
        specFile="${root}/config/spec.json"
        if [[ -e "${specFile}" || -L "${specFile}" ]]; then
            dockerTrafficSafePath "${root}" "${specFile}" &&
                dockerConfigureSpecValidate "${specFile}" || return 1
            nginxTlsExpected=$(jq -r 'any(.core.protocols[];
              .id == 21 or .id == 22 or .id == 23 or .id == 24 or .id == 25 or .id == 32)' "${specFile}") || return 1
        fi
        if [[ -f "${specFile}" ]] && jq -e '.reality_stream != null' "${specFile}" >/dev/null; then
            unsafe=$(find "${root}/config/nginx" -name '*.conf' ! -name default.conf \
                ! -path "${root}/config/nginx/stream/reality.conf" -print -quit) &&
            [[ -z "${unsafe}" ]] &&
                dockerRealityStreamConfigMatches "${specFile}" "${root}/config/nginx/stream/reality.conf" &&
                dockerNginxConfigMatches "${specFile}" "${root}/config/nginx/default.conf" &&
                jq -e --slurpfile expected <(dockerGenerateCompose "${specFile}" /dev/stdout "${root}") '
                  (.services.nginx.volumes | sort_by(.target)) ==
                    ($expected[0].services.nginx.volumes | sort_by(.target)) and
                  .services.nginx.extra_hosts == $expected[0].services.nginx.extra_hosts and
                  .services.nginx.network_mode == null' \
                    "${root}/compose.json" >/dev/null || return 1
        else
            unsafe=$(find "${root}/config/nginx" -name '*.conf' ! -name default.conf -print -quit) &&
                [[ -z "${unsafe}" ]] || return 1
        fi
        if [[ "${nginxTlsExpected}" == true ]]; then
        nginxDomain=$(awk '
          $1 == "ssl_certificate" {
            if ($2 !~ /^\/etc\/padm\/secrets\/tls\/[A-Za-z0-9.-]+\.crt;$/) bad=1
            else { value=$2; sub(/^\/etc\/padm\/secrets\/tls\//, "", value); sub(/\.crt;$/, "", value);
              if (cert != "" && cert != value) bad=1; cert=value }
          }
          $1 == "ssl_certificate_key" {
            if ($2 !~ /^\/etc\/padm\/secrets\/tls\/[A-Za-z0-9.-]+\.key;$/) bad=1
            else { value=$2; sub(/^\/etc\/padm\/secrets\/tls\//, "", value); sub(/\.key;$/, "", value);
              if (key != "" && key != value) bad=1; key=value }
          }
          END { if (bad || cert == "" || key == "" || cert != key) exit 1; print cert }
        ' "${root}/config/nginx/default.conf") || return 1
        dockerDomainIsValid "${nginxDomain}" || return 1
        if [[ "${domain}" == "${nginxDomain}" ]]; then
            jq -e '.services.nginx |
              .image == "${PADM_NGINX_IMAGE:?PADM_NGINX_IMAGE is required}" and
              (.profiles | index("nginx")) != null and
              ([.volumes[]? | select(.target == "/etc/padm/secrets/tls" or
                  (.target | startswith("/etc/padm/secrets/tls/")))] |
                length == 1 and .[0].type == "bind" and .[0].read_only == true and
                .[0].target == "/etc/padm/secrets/tls" and
                .[0].source == "${PADM_DOCKER_ROOT}/secrets/tls")
            ' "${root}/compose.json" >/dev/null || return 1
            consumers=$(jq -c '. + ["nginx"]' <<<"${consumers}") || return 1
        fi
        elif ! jq -e '.reality_stream != null' "${specFile}" >/dev/null; then
            # 明文 fallback 只接受受管生成结果和固定挂载，拒绝配置漂移及主配置覆盖。
            dockerNginxConfigMatches "${specFile}" "${root}/config/nginx/default.conf" &&
                jq -e --slurpfile expected <(dockerGenerateCompose "${specFile}" /dev/stdout "${root}") '
                  (.services.nginx.volumes | sort_by(.target)) ==
                    ($expected[0].services.nginx.volumes | sort_by(.target))' \
                    "${root}/compose.json" >/dev/null || return 1
        fi
    fi
    while IFS= read -r core; do
        [[ -n "${core}" ]] || continue
        case "${core}" in
        xray) imageKey=PADM_XRAY_IMAGE ;;
        sing-box) imageKey=PADM_SINGBOX_IMAGE ;;
        nginx) imageKey=PADM_NGINX_IMAGE ;;
        esac
        count=$(grep -c "^${imageKey}=" "${root}/images.env" || true)
        image=$(sed -n "s/^${imageKey}=//p" "${root}/images.env") || return 1
        [[ "${count}" == 1 ]] && dockerImageReferenceIsValid "${image}" &&
            jq -e --arg core "${core}" --arg digest "${image##*@}" \
                '.images[$core].index_digest == $digest' "${root}/deployment.json" >/dev/null || return 1
    done < <(jq -r '.[]' <<<"${consumers}")
    printf '%s\n' "${consumers}"
}

dockerReloadTlsConsumers() {
    local backup=$1 restore=${2:-} service failed=0 consumers
    consumers=$(jq -r '.[]' "${backup}/consumers") || return 1
    [[ -n "${consumers}" ]] || return 0
    # 所有核心先校验，再重建；恢复时不因首个服务失败遗漏其它消费者。
    while IFS= read -r service; do
        case "${service}" in
        xray) dockerComposeRun run --rm --no-deps xray -test -confdir /etc/padm/xray >/dev/null || failed=1 ;;
        sing-box) dockerComposeRun run --rm --no-deps sing-box check -D /var/lib/padm/sing-box -c /etc/padm/sing-box/config.json >/dev/null || failed=1 ;;
        nginx) dockerComposeRun exec -T nginx nginx -e /dev/stderr -t >/dev/null || failed=1 ;;
        *) return 1 ;;
        esac
    done <<<"${consumers}"
    [[ "${failed}" == 0 || "${restore}" == restore ]] || return 1
    while IFS= read -r service; do
        if [[ "${service}" == nginx ]]; then
            dockerComposeRun exec -T nginx nginx -e /dev/stderr -s reload >/dev/null &&
                dockerComposeRun up -d --no-deps --wait --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT:-60}" nginx >/dev/null || failed=1
        else
            dockerComposeRun up -d --force-recreate --no-deps --wait \
                --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT:-60}" "${service}" >/dev/null || failed=1
        fi
        [[ "${failed}" == 0 || "${restore}" == restore ]] || return 1
    done <<<"${consumers}"
    [[ "${failed}" == 0 ]]
}

dockerBackupTlsFiles() {
    local domain=$1 candidate=${2:-} root backup extension source consumers unsafe
    root=$(dockerInstallRoot) || return 1
    consumers=$(dockerTlsConsumers "${domain}") || return 1
    if [[ "${DOCKER_ACME_RUNNING}" != null ]]; then
        consumers=$(jq -c --argjson running "${DOCKER_ACME_RUNNING}" \
            '[.[] | select(. as $service | $running | index($service) != null)]' <<<"${consumers}") || return 1
    fi
    dockerTrafficSafePath "${root}" "${root}/secrets/tls" &&
        dockerTrafficSafePath "${root}" "${root}/backups" || return 1
    backup=$(mktemp -d "${root}/backups/tls.XXXXXX") || return 1
    : >"${backup}/present"
    printf '%s\n' "${domain}" >"${backup}/domain" || return 1
    printf '%s\n' "${consumers}" >"${backup}/consumers" || return 1
    for extension in crt key; do
        source="${root}/secrets/tls/${domain}.${extension}"
        [[ -e "${source}" || -L "${source}" ]] || continue
        [[ -f "${source}" && ! -L "${source}" ]] || return 1
        cp -- "${source}" "${backup}/${domain}.${extension}" || return 1
        printf '%s\n' "${extension}" >>"${backup}/present" || return 1
    done
    if [[ -n "${candidate}" && -d "${candidate}/acme" ]]; then
        source="${root}/data/acme"
        dockerTrafficSafePath "${root}" "${source}" || return 1
        if [[ -e "${source}" ]]; then
            [[ -d "${source}" ]] &&
                unsafe=$(find "${source}" ! -type f ! -type d -print -quit) &&
                [[ -z "${unsafe}" ]] || return 1
            cp -a -- "${source}" "${backup}/acme" || return 1
            printf 'present\n' >"${backup}/acme.changed" || return 1
        else
            printf 'absent\n' >"${backup}/acme.changed" || return 1
        fi
    fi
    [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 ]] || chown -R 0:0 "${backup}" || return 1
    chmod -R go-rwx "${backup}" || return 1
    DOCKER_TLS_BACKUP=${backup}
}

dockerCommitTlsCandidate() {
    local candidate=$1 domain=$2 root targetDir extension tempFile unsafe
    # TLS 失败恢复通过动态作用域读取本次来源输入。
    # shellcheck disable=SC2034
    local DOCKER_FAIL2BAN_SOURCE_IPV4='' DOCKER_FAIL2BAN_SOURCE_IPV6=''
    root=$(dockerInstallRoot) || return 1
    dockerFail2banSourceInputsPrepare "${root}/config/spec.json" || return 1
    targetDir="${root}/secrets/tls"
    dockerDomainIsValid "${domain}" &&
        dockerTrafficSafePath "${root}" "${candidate}" &&
        dockerTrafficSafePath "${root}" "${targetDir}" || return 1
    [[ -d "${candidate}" && ! -L "${candidate}" ]] &&
        unsafe=$(find "${candidate}" ! -type f ! -type d -print -quit) &&
        [[ -z "${unsafe}" ]] || return 1
    dockerAcmeRuntimePermissions "${candidate}/acme" || return 1
    if [[ -e "${targetDir}" || -L "${targetDir}" ]]; then
        [[ -d "${targetDir}" && ! -L "${targetDir}" ]] &&
            unsafe=$(find "${targetDir}" ! -type f ! -type d -print -quit) &&
            [[ -z "${unsafe}" ]] || return 1
    else
        mkdir -- "${targetDir}" || return 1
    fi
    for extension in crt key; do
        tempFile="${targetDir}/.${domain}.${extension}.${BASHPID:-$$}"
        [[ ! -e "${tempFile}" && ! -L "${tempFile}" ]] || return 1
    done
    chmod 0750 "${targetDir}" || return 1
    if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != "1" ]]; then
        chown "0:${PADM_DOCKER_CONTAINER_GID}" "${targetDir}" || return 1
    fi
    dockerBackupTlsFiles "${domain}" "${candidate}" || return 1
    if jq -e 'any(.[]; . == "xray" or . == "sing-box")' "${DOCKER_TLS_BACKUP}/consumers" >/dev/null; then
        dockerTrafficSnapshot || {
            dockerError '核心 TLS 轮换前流量采集失败，已拒绝替换证书'
            return 1
        }
    fi
    DOCKER_TLS_SWITCHED=1
    for extension in crt key; do
        tempFile="${targetDir}/.${domain}.${extension}.${BASHPID:-$$}"
        [[ ! -e "${tempFile}" && ! -L "${tempFile}" ]] || {
            dockerRestoreTlsFiles || true
            return 1
        }
        cp -- "${candidate}/${domain}.${extension}" "${tempFile}" || {
            dockerRestoreTlsFiles || true
            return 1
        }
        if [[ "${extension}" == "key" ]]; then
            chmod 0600 "${tempFile}" || { dockerRestoreTlsFiles || true; return 1; }
        else
            chmod 0640 "${tempFile}" || { dockerRestoreTlsFiles || true; return 1; }
        fi
        if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != "1" ]]; then
            chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${tempFile}" || {
                dockerRestoreTlsFiles || true
                return 1
            }
        fi
        mv -f -- "${tempFile}" "${targetDir}/${domain}.${extension}" || {
            dockerRestoreTlsFiles || true
            return 1
        }
    done
    dockerTlsRuntimePermissions "${targetDir}" || { dockerRestoreTlsFiles || true; return 1; }
    if [[ -d "${candidate}/acme" ]]; then
        dockerRemoveManagedTree "${root}" "${root}/data/acme" &&
            cp -a -- "${candidate}/acme" "${root}/data/acme" || {
            dockerRestoreTlsFiles || true
            return 1
        }
    fi
    if ! dockerReloadTlsConsumers "${DOCKER_TLS_BACKUP}"; then
        dockerError 'TLS 消费者校验、重载或健康检查失败，正在恢复旧证书与 ACME 状态'
        dockerRestoreTlsFiles || return 1
        return 1
    fi
    DOCKER_TLS_SWITCHED=0
    printf 'TLS 证书已安装，回滚快照: %s\n' "${DOCKER_TLS_BACKUP}"
}

dockerRestoreTlsFiles() {
    local root backup=${DOCKER_TLS_BACKUP:-} domain extension target unsafe
    [[ "${DOCKER_TLS_SWITCHED:-0}" == "1" && -n "${backup}" ]] || return 0
    root=$(dockerInstallRoot) || return 1
    dockerTrafficSafePath "${root}" "${backup}" &&
        dockerTrafficSafePath "${root}" "${root}/secrets/tls" &&
        dockerTrafficSafePath "${root}" "${root}/data/acme" || return 1
    [[ "${backup}" == "${root}/backups/tls."* && -d "${backup}" && -O "${backup}" ]] &&
        unsafe=$(find "${backup}" ! -type f ! -type d -print -quit) &&
        [[ -z "${unsafe}" ]] &&
        [[ -f "${backup}/present" && ! -L "${backup}/present" &&
            -f "${backup}/consumers" ]] || return 1
    jq -es 'length == 1 and (.[0] | type == "array" and
      length == (unique | length) and all(.[]; . == "xray" or . == "sing-box" or . == "nginx"))' \
        "${backup}/consumers" >/dev/null || return 1
    [[ -f "${backup}/domain" && ! -L "${backup}/domain" ]] || return 1
    domain=$(<"${backup}/domain")
    dockerDomainIsValid "${domain}" || return 1
    [[ -z "$(grep -vxE 'crt|key' "${backup}/present")" &&
        -z "$(sort "${backup}/present" | uniq -d)" ]] || return 1
    unsafe=$(find "${root}/secrets/tls" ! -type f ! -type d -print -quit) &&
        [[ -z "${unsafe}" ]] || return 1
    # 先检查整份备份，缺失私钥或账户不能触发部分恢复。
    for extension in crt key; do
        target="${root}/secrets/tls/${domain}.${extension}"
        [[ ! -e "${target}" || -f "${target}" ]] && [[ ! -L "${target}" ]] || return 1
        if grep -qxF "${extension}" "${backup}/present"; then
            [[ -f "${backup}/${domain}.${extension}" ]] || return 1
        fi
    done
    if [[ -e "${backup}/acme.changed" ]]; then
        [[ -f "${backup}/acme.changed" ]] || return 1
        case "$(<"${backup}/acme.changed")" in
        present) [[ -d "${backup}/acme" ]] || return 1 ;;
        absent) [[ ! -e "${backup}/acme" ]] || return 1 ;;
        *) return 1 ;;
        esac
    else
        [[ ! -e "${backup}/acme" ]] || return 1
    fi
    if jq -e 'any(.[]; . == "xray" or . == "sing-box")' "${backup}/consumers" >/dev/null; then
        dockerTrafficSnapshot || dockerError 'TLS 恢复前采集失败，已保留累计流量并继续恢复服务'
    fi
    for extension in crt key; do
        target="${root}/secrets/tls/${domain}.${extension}"
        [[ ! -L "${target}" ]] || return 1
        rm -f -- "${root}/secrets/tls/.${domain}.${extension}.${BASHPID:-$$}" || return 1
        if grep -qxF "${extension}" "${backup}/present"; then
            [[ -f "${backup}/${domain}.${extension}" ]] || return 1
            cp -- "${backup}/${domain}.${extension}" "${target}" || return 1
            if [[ "${extension}" == "key" ]]; then
                chmod 0600 "${target}" || return 1
            else
                chmod 0640 "${target}" || return 1
            fi
            if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != "1" ]]; then
                chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${target}" || return 1
            fi
        else
            rm -f -- "${target}" || return 1
        fi
    done
    dockerTlsRuntimePermissions "${root}/secrets/tls" || return 1
    if [[ -f "${backup}/acme.changed" ]]; then
        dockerRemoveManagedTree "${root}" "${root}/data/acme" || return 1
        if [[ -d "${backup}/acme" ]]; then
            cp -a -- "${backup}/acme" "${root}/data/acme" || return 1
            if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != 1 ]]; then
                chown -R "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${root}/data/acme" || return 1
            fi
            find "${root}/data/acme" -type d -exec chmod 0750 {} + &&
                find "${root}/data/acme" -type f -exec chmod 0600 {} + || return 1
        fi
    fi
    dockerReloadTlsConsumers "${backup}" restore || return 1
    DOCKER_TLS_SWITCHED=0
}

dockerTlsValidateCommand() {
    local domain= root image
    [[ "$#" -eq 2 && "$1" == --domain ]] || return "${PADM_DOCKER_RC_USAGE}"
    domain=$2
    dockerDomainIsValid "${domain}" || return "${PADM_DOCKER_RC_USAGE}"
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    dockerLockInstalledDeployment || return $?
    root=$(dockerInstallRoot) || return "${PADM_DOCKER_RC_STATE}"
    image=$(dockerResolveOpsImage) || return "${PADM_DOCKER_RC_STATE}"
    dockerTrafficSafePath "${root}" "${root}/secrets/tls" &&
        [[ -f "${root}/secrets/tls/${domain}.crt" && ! -L "${root}/secrets/tls/${domain}.crt" &&
            -f "${root}/secrets/tls/${domain}.key" && ! -L "${root}/secrets/tls/${domain}.key" ]] &&
        dockerTlsValidateCandidate "${image}" "${root}/secrets/tls" "${domain}" ||
        return "${PADM_DOCKER_RC_STATE}"
    printf '受管 TLS 证书校验通过: %s\n' "${domain}"
}

dockerTlsInstallCommand() {
    local domain= certFile= keyFile= requestedImage= image candidate
    while [[ "$#" -gt 0 ]]; do
        case "$1" in
        --domain) [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"; domain=$2; shift 2 ;;
        --cert) [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"; certFile=$2; shift 2 ;;
        --key) [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"; keyFile=$2; shift 2 ;;
        --ops-image) [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"; requestedImage=$2; shift 2 ;;
        *) return "${PADM_DOCKER_RC_USAGE}" ;;
        esac
    done
    dockerDomainIsValid "${domain}" && [[ -n "${certFile}" && -n "${keyFile}" ]] || {
        dockerError 'tls install 需要合法的 --domain、--cert 和 --key'
        return "${PADM_DOCKER_RC_USAGE}"
    }
    certFile=$(dockerResolveRegularFile "${certFile}") || return "${PADM_DOCKER_RC_USAGE}"
    keyFile=$(dockerResolveRegularFile "${keyFile}") || return "${PADM_DOCKER_RC_USAGE}"
    dockerPrivateFileIsRestricted "${keyFile}" || {
        dockerError '私钥文件不能允许 group/other 读取'
        return "${PADM_DOCKER_RC_STATE}"
    }
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    dockerLockInstalledDeployment || return $?
    image=$(dockerResolveOpsImage "${requestedImage}") || {
        dockerError '缺少有效的 ops tag@digest 镜像引用'
        return "${PADM_DOCKER_RC_STATE}"
    }
    dockerCreateTlsCandidate || return "${PADM_DOCKER_RC_STATE}"
    candidate=${DOCKER_TLS_CANDIDATE}
    cp -- "${certFile}" "${candidate}/${domain}.crt" &&
        cp -- "${keyFile}" "${candidate}/${domain}.key" || return "${PADM_DOCKER_RC_STATE}"
    chmod 0640 "${candidate}/${domain}.crt" && chmod 0600 "${candidate}/${domain}.key" ||
        return "${PADM_DOCKER_RC_STATE}"
    if [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" != "1" ]]; then
        chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" \
            "${candidate}/${domain}.crt" "${candidate}/${domain}.key" || return "${PADM_DOCKER_RC_STATE}"
    fi
    if ! dockerTlsValidateCandidate "${image}" "${candidate}" "${domain}" ||
        ! dockerCommitTlsCandidate "${candidate}" "${domain}"; then
        dockerCleanupTlsCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    fi
    dockerCleanupTlsCandidate || return "${PADM_DOCKER_RC_STATE}"
}

dockerAcmeWebrootParentValidate() {
    local root=$1 directory=$2 cursor mode metadata
    local -a parents=() metadataRows=()
    [[ "${directory}" == "${root}/data/acme-webroot" ]] &&
        dockerTrafficSafePath "${root}" "${directory}" || return 1
    cursor=${directory%/*}
    while [[ -n "${cursor}" ]]; do
        [[ -d "${cursor}" && ! -L "${cursor}" ]] || return 1
        parents+=("${cursor}")
        [[ "${cursor}" != / ]] || break
        cursor=${cursor%/*}
        [[ -n "${cursor}" ]] || cursor=/
    done
    metadata=$(stat -c %u:%a -- "${parents[@]}") || return 1
    mapfile -t metadataRows <<<"${metadata}"
    ((${#metadataRows[@]} == ${#parents[@]})) || return 1
    for metadata in "${metadataRows[@]}"; do
        [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 || "${metadata%%:*}" == 0 ]] || return 1
        mode=${metadata#*:}
        # root 所有的 sticky 临时目录保护下级归属，部署目录仍禁止外部写入。
        (( (8#${mode} & 022) == 0 || (8#${mode} & 01000) != 0 )) || return 1
    done
}

dockerAcmeWebrootTreeValidate() {
    local root=$1 directory=$2 empty=${3:-false} entry relative owner group mode value unsafe metadata links size
    dockerAcmeWebrootParentValidate "${root}" "${directory}" &&
        [[ -d "${directory}" ]] || return 1
    unsafe=$(find "${directory}" ! -type d ! -type f -print -quit) &&
        [[ -z "${unsafe}" ]] || return 1
    if [[ "${empty}" == true ]]; then
        unsafe=$(find "${directory}" -mindepth 1 -print -quit) &&
            [[ -z "${unsafe}" ]] || return 1
    fi
    while IFS= read -r -d '' entry; do
        relative=${entry#"${directory}"}
        metadata=$(stat -c %u:%g:%a:%h:%s -- "${entry}") || return 1
        IFS=: read -r owner group mode links size <<<"${metadata}"
        [[ "${owner}:${group}" == "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" ||
            "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 ]] || return 1
        (( (8#${mode} & 022) == 0 )) || return 1
        if [[ -d "${entry}" ]]; then
            case "${relative}" in ''|/active|/active/.well-known|/active/.well-known/acme-challenge) ;; *) return 1 ;; esac
        else
            [[ "${relative}" =~ ^/active/\.well-known/acme-challenge/[A-Za-z0-9_-]{1,128}$ &&
                "${links}" == 1 && "${size}" -le 512 ]] || return 1
            value=$(<"${entry}")
            [[ "${value}" =~ ^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$ ]] || return 1
            # 原始字节只允许 key authorization 和最多一个换行，不能接受 Bash 丢弃的 NUL。
            { cmp -s -- "${entry}" <(printf '%s' "${value}") ||
                cmp -s -- "${entry}" <(printf '%s\n' "${value}"); } || return 1
        fi
    done < <(find "${directory}" -print0)
}

dockerAcmeWebrootEnsure() {
    local root=$1 directory="${1}/data/acme-webroot" intTrap termTrap pending=0 status=1
    dockerAcmeWebrootParentValidate "${root}" "${directory}" || return 1
    if [[ ! -e "${directory}" && ! -L "${directory}" ]]; then
        # 首次根目录也须完成权限初始化后才处理信号，不能遗留不可接管的半成品。
        intTrap=$(trap -p INT)
        termTrap=$(trap -p TERM)
        trap 'pending=130' INT
        trap 'pending=143' TERM
        if mkdir -- "${directory}" && chmod 0750 "${directory}" &&
            { [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 ]] ||
                chown "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${directory}"; }; then
            status=0
        fi
        if [[ -n "${intTrap}" ]]; then eval "${intTrap}"; else trap - INT; fi
        if [[ -n "${termTrap}" ]]; then eval "${termTrap}"; else trap - TERM; fi
        if [[ "${pending}" != 0 ]]; then
            if [[ "${pending}" == 130 ]]; then kill -INT "${BASHPID}"; else kill -TERM "${BASHPID}"; fi
            return 1
        fi
        [[ "${status}" == 0 ]] || return 1
    fi
    dockerAcmeWebrootTreeValidate "${root}" "${directory}"
}

dockerAcmeWebrootCleanup() {
    local root directory=${DOCKER_ACME_WEBROOT:-}
    [[ -n "${directory}" ]] || return 0
    root=$(dockerInstallRoot) || return 1
    [[ "${directory}" == "${root}/data/acme-webroot/active" &&
        "$(stat -c %d:%i -- "${directory}")" == "${DOCKER_ACME_WEBROOT_INODE}" ]] &&
        dockerAcmeWebrootTreeValidate "${root}" "${root}/data/acme-webroot" &&
        dockerRemoveManagedTree "${root}" "${directory}" || {
        dockerError '本次 ACME webroot 清理失败，保留候选与挑战目录'
        return 1
    }
    DOCKER_ACME_WEBROOT=
    DOCKER_ACME_WEBROOT_INODE=
}

dockerAcmeChallengeRestore() {
    local id ids variable handle failed=0 containerFailed
    local -a pending=()
    for variable in DOCKER_ACME_CONTAINER DOCKER_ACME_BOOTSTRAP_CONTAINER; do
        handle=${!variable}
        [[ -n "${handle}" ]] || continue
        containerFailed=0
        if ! ids=$(docker ps -aq --filter "label=io.padm.challenge=${handle}" \
            --filter "label=io.padm.project=${PADM_DOCKER_PROJECT}"); then
            failed=1
            continue
        fi
        while IFS= read -r id; do
            [[ -n "${id}" ]] || continue
            [[ "${id}" =~ ^[a-f0-9]{12,64}$ ]] &&
                docker rm -f "${id}" >/dev/null || containerFailed=1
        done <<<"${ids}"
        if [[ "${containerFailed}" != 0 ]]; then
            failed=1
            dockerError "ACME 挑战容器清理失败，恢复记录: ${DOCKER_ACME_RECOVERY:-}"
        else
            printf -v "${variable}" '%s' ''
        fi
    done
    # 挑战容器仍占端口时不能启动原服务，也不能丢弃恢复记录。
    [[ "${failed}" == 0 ]] || return 1
    dockerAcmeWebrootCleanup || return 1
    for id in "${DOCKER_ACME_STOPPED[@]}"; do
        if ! docker start "${id}" >/dev/null ||
            ! docker container inspect "${id}" | jq -e '
              length == 1 and .[0].State.Running == true and .[0].State.Restarting != true
            ' >/dev/null; then
            pending+=("${id}")
            failed=1
        fi
    done
    DOCKER_ACME_STOPPED=("${pending[@]}")
    if [[ "${failed}" == 0 ]]; then
        [[ -z "${DOCKER_ACME_RECOVERY}" ]] || rm -f -- "${DOCKER_ACME_RECOVERY}" || return 1
        DOCKER_ACME_RECOVERY=
        DOCKER_ACME_STOPPED=()
        DOCKER_ACME_PORT_PUBLISH=0
    else
        dockerError "ACME 挑战服务恢复失败，已保留容器恢复记录: ${DOCKER_ACME_RECOVERY:-}"
    fi
    return "${failed}"
}

dockerAcmeRuntimeSnapshot() {
    local root ids containers consumers
    local -a runningIds=()
    root=$(dockerInstallRoot) || return 1
    consumers=$(dockerTlsConsumers "${1}") || return 1
    ids=$(docker ps -q) || return 1
    while IFS= read -r id; do
        [[ -n "${id}" ]] || continue
        [[ "${id}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
        runningIds+=("${id}")
    done <<<"${ids}"
    DOCKER_ACME_RUNNING='[]'
    [[ "${#runningIds[@]}" -gt 0 ]] || return 0
    containers=$(docker container inspect "${runningIds[@]}") || return 1
    DOCKER_ACME_RUNNING=$(jq -ce --arg root "${root}" --argjson consumers "${consumers}" '
      map(select(.Config.Labels["com.docker.compose.project"] == "padm-docker" and
        .Config.Labels["com.docker.compose.project.working_dir"] == $root)) |
      if all(.[]; .State.Running == true and
        .Config.Labels["io.padm.mode"] == "docker" and
        .Config.Labels["io.padm.project"] == "padm-docker")
      then [.[] | .Config.Labels["com.docker.compose.service"] |
        select(. as $service | $consumers | index($service) != null)] | unique
      else error("运行容器归属漂移") end
    ' <<<"${containers}") || return 1
}

dockerAcmePortOwners() {
    local port=${1:-80} ids id containers
    local -a runningIds=()
    [[ "${port}" == 80 || "${port}" == 443 ]] || return 1
    ids=$(docker ps -q) || return 1
    while IFS= read -r id; do
        [[ -n "${id}" ]] || continue
        [[ "${id}" =~ ^[a-f0-9]{12,64}$ ]] || return 1
        runningIds+=("${id}")
    done <<<"${ids}"
    [[ "${#runningIds[@]}" -gt 0 ]] || { printf '[]\n'; return 0; }
    containers=$(docker container inspect "${runningIds[@]}") || return 1
    # Docker 的 publish 过滤不是宿主端口证明，必须读取实际 HostPort。
    jq -ce --arg port "${port}" 'map(select(.State.Running == true and
      any(.HostConfig.PortBindings // {} | to_entries[];
        (.key | endswith("/tcp")) and any(.value[]?; .HostPort == $port))))' <<<"${containers}"
}

dockerAcmeHostPortOwned() {
    local owners=$1 hostPort=${2:-80} listeners line pid arguments ip port
    [[ "${hostPort}" == 80 || "${hostPort}" == 443 ]] || return 1
    dockerTcpPortIsListening "${hostPort}" || return 0
    command -v ss >/dev/null || {
        dockerError "缺少 ss，不能确认宿主 ${hostPort} 端口进程归属"
        return 1
    }
    listeners=$(ss -H -ltnp "sport = :${hostPort}") || return 1
    [[ -n "${listeners}" ]] || return 1
    while IFS= read -r line; do
        [[ "${line}" =~ users:\(\(\"docker-proxy\",pid=([0-9]+),fd=[0-9]+\)\)$ ]] || return 1
        pid=${BASH_REMATCH[1]}
        [[ -f "/proc/${pid}/cmdline" ]] || return 1
        arguments=$(tr '\0' '\n' <"/proc/${pid}/cmdline") || return 1
        [[ "$(sed -n '/^-proto$/{n;p;}' <<<"${arguments}")" == tcp &&
            "$(sed -n '/^-host-port$/{n;p;}' <<<"${arguments}")" == "${hostPort}" ]] || return 1
        ip=$(sed -n '/^-container-ip$/{n;p;}' <<<"${arguments}") || return 1
        port=$(sed -n '/^-container-port$/{n;p;}' <<<"${arguments}") || return 1
        jq -e --arg ip "${ip}" --arg port "${port}/tcp" --arg hostPort "${hostPort}" '
          any(.[]; any(.NetworkSettings.Networks[]; .IPAddress == $ip or .GlobalIPv6Address == $ip) and
            any(.HostConfig.PortBindings[$port][]?; .HostPort == $hostPort))
        ' <<<"${owners}" >/dev/null || return 1
    done <<<"${listeners}"
}

dockerAcmeOwnersValidate() {
    local owners=$1 port=${2:-80} root container service image
    [[ "${port}" == 80 || "${port}" == 443 ]] || return 1
    root=$(dockerInstallRoot) || return 1
    dockerTrafficSafePath "${root}" "${root}/config/spec.json" &&
        dockerTrafficSafePath "${root}" "${root}/compose.json" &&
        dockerTrafficSafePath "${root}" "${root}/deployment.json" &&
        dockerConfigureSpecValidate "${root}/config/spec.json" &&
        dockerManagedSpecMatchesDeployment "${root}/config/spec.json" \
            "${root}/deployment.json" "${root}/images.env" &&
        cmp -s -- "${root}/compose.json" \
            <(dockerGenerateCompose "${root}/config/spec.json" /dev/stdout "${root}") || return 1
    while IFS= read -r container; do
        [[ -n "${container}" ]] || continue
        container="[${container}]"
        jq -e 'length == 1 and .[0].State.Running == true and .[0].State.Restarting != true' \
            <<<"${container}" >/dev/null || return 1
        service=$(jq -er '.[0].Config.Labels["com.docker.compose.service"]' <<<"${container}") || return 1
        case "${service}" in xray|sing-box|nginx) ;; *) return 1 ;; esac
        image=$(jq -er --arg service "${service}" '.images[$service]' "${root}/config/spec.json") || return 1
        jq -e --arg root "${root}" --arg service "${service}" --arg image "${image}" --argjson port "${port}" \
            --slurpfile deployment "${root}/deployment.json" --slurpfile compose "${root}/compose.json" '
          .[0] as $c | $c.Config.Labels as $labels |
          $labels["com.docker.compose.project"] == "padm-docker" and
          $labels["com.docker.compose.project.working_dir"] == $root and
          $labels["com.docker.compose.project.config_files"] == ($root + "/compose.json") and
          $labels["io.padm.mode"] == "docker" and $labels["io.padm.project"] == "padm-docker" and
          $labels["io.padm.component"] == $service and $c.Config.Image == $image and
          $c.HostConfig.NetworkMode != "host" and
          all($c.Mounts[]; .Type == "bind") and
          (($c.HostConfig.Tmpfs // {}) | keys | sort) ==
            ([$compose[0].services[$service].tmpfs[]? | split(":")[0]] | sort) and
            any($deployment[0].listeners[]; .service == $service and .public_port == $port and .transport == "tcp") and
          ([$c.HostConfig.PortBindings | to_entries[] | . as $binding | .value[] |
            ((if (.HostIp | contains(":")) then "[" + .HostIp + "]"
              else (if .HostIp == "" then "0.0.0.0" else .HostIp // "0.0.0.0" end) end) +
              ":" + .HostPort + ":" + $binding.key)] | sort) ==
            ($compose[0].services[$service].ports | sort) and
          ($c.Mounts | map(select(.Type == "bind") | {source:.Source,target:.Destination,read_only:(.RW | not)}) |
            sort_by(.target)) ==
          ($compose[0].services[$service].volumes |
            map({source:(.source | sub("^\\$\\{PADM_DOCKER_ROOT\\}"; $root)),target,read_only}) | sort_by(.target))
        ' <<<"${container}" >/dev/null || {
            dockerError "${port} 端口容器不属于当前受管部署，未停止任何服务"
            return 1
        }
    done < <(jq -c '.[]' <<<"${owners}")
    dockerAcmeHostPortOwned "${owners}" "${port}" || {
        dockerError "宿主 ${port} 端口存在外部或无法归属的监听，未停止任何服务"
        return 1
    }
}

dockerAcmeWebrootDeploymentCheck() {
    local domain=$1 root owners unsafe
    root=$(dockerInstallRoot) || return 1
    dockerTrafficSafePath "${root}" "${root}/config/spec.json" &&
        [[ -f "${root}/config/spec.json" ]] &&
        jq -e --arg domain "${domain}" '.tls.http01 == true and .tls.domain == $domain' \
            "${root}/config/spec.json" >/dev/null || {
        dockerError 'webroot 需要先显式启用该域名的受管 HTTP 挑战入口'
        return 1
    }
    dockerAcmeWebrootTreeValidate "${root}" "${root}/data/acme-webroot" &&
        dockerTrafficSafePath "${root}" "${root}/config/nginx/default.conf" &&
        [[ -f "${root}/config/nginx/default.conf" ]] &&
        unsafe=$(find "${root}/config/nginx" ! -type f ! -type d -print -quit) &&
        [[ -z "${unsafe}" ]] &&
        dockerNginxConfigMatches "${root}/config/spec.json" "${root}/config/nginx/default.conf" || return 1
    owners=$(dockerAcmePortOwners) || return 1
    jq -e 'length == 1 and .[0].Config.Labels["com.docker.compose.service"] == "nginx"' \
        <<<"${owners}" >/dev/null && dockerAcmeOwnersValidate "${owners}" || {
        dockerError 'webroot 需要正在运行且归属、挂载和双栈端口均一致的受管 Nginx'
        return 1
    }
}

dockerAcmeWebrootActivePrepare() {
    local root=$1 directory="${1}/data/acme-webroot" intTrap termTrap pending=0 status=1
    [[ -z "${DOCKER_ACME_WEBROOT}" ]] &&
        dockerAcmeWebrootTreeValidate "${root}" "${directory}" true || return 1
    # 初始化完成后才处理信号，清理必须看到本次 inode 和可验证的归属。
    intTrap=$(trap -p INT)
    termTrap=$(trap -p TERM)
    trap 'pending=130' INT
    trap 'pending=143' TERM
    if mkdir -- "${directory}/active"; then
        DOCKER_ACME_WEBROOT="${directory}/active"
        if DOCKER_ACME_WEBROOT_INODE=$(stat -c %d:%i -- "${DOCKER_ACME_WEBROOT}") &&
            chmod 0750 "${DOCKER_ACME_WEBROOT}" &&
            mkdir -p -- "${DOCKER_ACME_WEBROOT}/.well-known/acme-challenge" &&
            find "${DOCKER_ACME_WEBROOT}" -type d -exec chmod 0750 {} + &&
            { [[ "${PADM_DOCKER_SKIP_CHOWN:-0}" == 1 ]] ||
                chown -R "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" "${DOCKER_ACME_WEBROOT}"; } &&
            dockerAcmeWebrootTreeValidate "${root}" "${directory}"; then
            status=0
        fi
    fi
    if [[ -n "${intTrap}" ]]; then eval "${intTrap}"; else trap - INT; fi
    if [[ -n "${termTrap}" ]]; then eval "${termTrap}"; else trap - TERM; fi
    if [[ "${pending}" != 0 ]]; then
        if [[ "${pending}" == 130 ]]; then kill -INT "${BASHPID}"; else kill -TERM "${BASHPID}"; fi
        return 1
    fi
    return "${status}"
}

dockerAcmeWebrootPrepare() {
    local domain=$1 candidate=$2 root
    root=$(dockerInstallRoot) || return 1
    [[ -z "${DOCKER_ACME_WEBROOT}" && -z "${DOCKER_ACME_CONTAINER}" &&
        -z "${DOCKER_ACME_BOOTSTRAP_CONTAINER}" ]] &&
        dockerTrafficSafePath "${root}" "${candidate}" && [[ -d "${candidate}" ]] &&
        dockerAcmeWebrootDeploymentCheck "${domain}" || {
        dockerError 'ACME webroot 未就绪或已有未完成挑战，本次未修改服务'
        return 1
    }
    dockerAcmeWebrootActivePrepare "${root}"
}

dockerAcmeBootstrapPrepare() {
    local domain=$1 candidate=$2 image=$3 root config state deadline
    root=$(dockerInstallRoot) || return 1
    [[ -z "${DOCKER_ACME_WEBROOT}" && -z "${DOCKER_ACME_CONTAINER}" &&
        -z "${DOCKER_ACME_BOOTSTRAP_CONTAINER}" && "${#DOCKER_ACME_STOPPED[@]}" == 0 &&
        "${DOCKER_ACME_PORT_PUBLISH}" == 0 ]] &&
        dockerDomainIsValid "${domain}" && dockerImageReferenceIsValid "${image}" &&
        dockerTrafficSafePath "${root}" "${candidate}" && [[ -d "${candidate}" ]] &&
        dockerTrafficSafePath "${root}" "${root}/data" || return 1
    config="${candidate}/acme-bootstrap.conf"
    dockerTrafficSafePath "${root}" "${config}" && [[ ! -e "${config}" ]] || return 1
    if [[ ! -e "${root}/data" ]]; then
        mkdir -m 0700 -- "${root}/data" || return 1
    fi
    dockerAcmeWebrootEnsure "${root}" &&
        dockerAcmeWebrootActivePrepare "${root}" || return 1
    printf '%s\n' 'server {
    listen 8080;
    listen [::]:8080;
    server_name _;

    location = /healthz {
        access_log off;
        default_type text/plain;
        return 200 "ok\n";
    }
}' >"${config}" &&
        dockerGenerateAcmeWebrootServer "${domain}" "${config}" &&
        chmod 0644 "${config}" &&
        dockerAcmeChallengePrepare standalone "${candidate}" || {
        dockerAcmeChallengeRestore || true
        return 1
    }
    # 80 端口只由临时 Nginx 发布，ops 仅挂载本轮挑战目录。
    DOCKER_ACME_PORT_PUBLISH=0
    DOCKER_ACME_BOOTSTRAP_CONTAINER="padm-acme-webroot-${BASHPID:-$$}-${RANDOM}"
    if docker run -d --rm --read-only --cap-drop ALL --security-opt no-new-privileges \
        --user "${PADM_DOCKER_CONTAINER_UID}:${PADM_DOCKER_CONTAINER_GID}" \
        --tmpfs /tmp:rw,noexec,nosuid,nodev,size=32m \
        --publish 0.0.0.0:80:8088/tcp --publish '[::]:80:8088/tcp' \
        --name "${DOCKER_ACME_BOOTSTRAP_CONTAINER}" \
        --label "io.padm.challenge=${DOCKER_ACME_BOOTSTRAP_CONTAINER}" \
        --label io.padm.mode=docker --label "io.padm.project=${PADM_DOCKER_PROJECT}" \
        --volume "${config}:/etc/nginx/http.d/default.conf:ro" \
        --volume "${root}/data/acme-webroot:/srv/padm-acme:ro" \
        --health-interval 1s --health-start-period 0s --health-timeout 2s --health-retries 3 \
        "${image}" >/dev/null; then
        deadline=$((SECONDS + ${PADM_DOCKER_HEALTH_TIMEOUT:-60}))
        while (( SECONDS <= deadline )); do
            state=$(docker container inspect "${DOCKER_ACME_BOOTSTRAP_CONTAINER}") || break
            jq -e --arg image "${image}" --arg name "${DOCKER_ACME_BOOTSTRAP_CONTAINER}" '
              length == 1 and .[0].State.Running == true and .[0].State.Restarting != true and
              .[0].Config.Image == $image and .[0].Config.Labels["io.padm.challenge"] == $name and
              .[0].Config.Labels["io.padm.project"] == "padm-docker"
            ' <<<"${state}" >/dev/null || break
            jq -e '.[0].State.Health.Status == "healthy"' <<<"${state}" >/dev/null && return 0
            jq -e '.[0].State.Health.Status == "starting"' <<<"${state}" >/dev/null || break
            sleep 1
        done
    fi
    dockerError 'ACME webroot 临时 Nginx 未能健康启动，正在恢复原服务'
    dockerAcmeChallengeRestore || true
    return 1
}

dockerAcmeChallengePrepare() {
    local provider=$1 candidate=$2 root owners port=80 challenge=HTTP-01
    if [[ "${provider}" == webroot ]]; then
        dockerAcmeWebrootPrepare "${3}" "${candidate}"
        return $?
    fi
    case "${provider}" in
    standalone) ;;
    alpn) port=443 challenge=TLS-ALPN-01 ;;
    *) return 0 ;;
    esac
    [[ "${#DOCKER_ACME_STOPPED[@]}" == 0 && "${DOCKER_ACME_PORT_PUBLISH}" == 0 ]] || return 1
    root=$(dockerInstallRoot) || return 1
    dockerTrafficSafePath "${root}" "${candidate}" &&
        [[ -d "${candidate}" && ! -L "${candidate}" ]] || return 1
    owners=$(dockerAcmePortOwners "${port}") || return 1
    # 首次自监听申请没有部署，只有发现拥有者时才要求受管配置证明。
    if [[ "${owners}" != '[]' ]]; then
        dockerAcmeOwnersValidate "${owners}" "${port}" || return 1
    else
        dockerAcmeHostPortOwned "${owners}" "${port}" || return 1
    fi
    if [[ "$(jq 'length' <<<"${owners}")" != 0 ]]; then
        if jq -e 'any(.[]; .Config.Labels["com.docker.compose.service"] == "nginx")' \
            <<<"${owners}" >/dev/null &&
            jq -e 'any(.host_integrations[]; .type == "fail2ban")' \
                "${root}/config/spec.json" >/dev/null; then
            dockerError 'Fail2ban 保护的 Nginx 不能用自监听挑战停启，请使用 DNS-01 或 HTTP-01 webroot'
            return 1
        fi
        printf '%s 临时暂停 %s 端口服务: %s；同容器其它端口也会短暂停机。\n' "${challenge}" "${port}" \
            "$(jq -r 'map(.Config.Labels["com.docker.compose.service"]) | unique | join(",")' <<<"${owners}")"
        # 停止前登记，部分停止失败或信号到达时仍恢复全部原运行容器。
        DOCKER_ACME_RECOVERY="${candidate}/challenge.json"
        jq '[.[] | {id:.Id,service:.Config.Labels["com.docker.compose.service"]}]' \
            <<<"${owners}" >"${DOCKER_ACME_RECOVERY}" &&
            chmod 0600 "${DOCKER_ACME_RECOVERY}" || return 1
        mapfile -t DOCKER_ACME_STOPPED < <(jq -r '.[].Id' <<<"${owners}")
        docker stop "${DOCKER_ACME_STOPPED[@]}" >/dev/null || {
            dockerAcmeChallengeRestore || true
            return 1
        }
    fi
    owners=$(dockerAcmePortOwners "${port}") || {
        dockerAcmeChallengeRestore || true
        return 1
    }
    if dockerTcpPortIsListening "${port}" || [[ "${owners}" != '[]' ]]; then
        dockerError "挑战前 ${port} 端口未完全释放，正在恢复原运行容器"
        dockerAcmeChallengeRestore || true
        return 1
    fi
    if [[ "${provider}" == alpn ]]; then DOCKER_ACME_PORT_PUBLISH=443
    else DOCKER_ACME_PORT_PUBLISH=1; fi
}

dockerAcmeRenewProbe() {
    local image=$1 credentials=$2 account=$3 output=$4 domain=$5 config hook status=0
    local DOCKER_ACME_RENEW_PROBE=1
    shift 5
    DOCKER_ACME_DIAGNOSTIC=
    config="${account}/${domain}/${domain}.conf"
    [[ -f "${config}" ]] || config="${account}/${domain}_ecc/${domain}.conf"
    [[ -f "${config}" && ! -L "${config}" &&
        "$(grep -c '^Le_PreHook=' "${config}")" -le 1 ]] || return 1
    hook=$(grep '^Le_PreHook=' "${config}" || true)
    # 用工具自己的到期及 ARI 判断，只在真正进入挑战时留下无秘密标记。
    sed '/^Le_PreHook=/d' "${config}" >"${output}/renew-probe.conf" || return 1
    printf "Le_PreHook='printf due > /var/lib/padm/tls-output/renew.due; exit 1'\n" \
        >>"${output}/renew-probe.conf" || return 1
    cp -- "${output}/renew-probe.conf" "${config}" || return 1
    if dockerAcmeRun "${image}" "${credentials}" "${account}" "${output}" \
        --renew -d "${domain}" "$@" >/dev/null 2>&1; then status=0; else status=$?; fi
    sed '/^Le_PreHook=/d' "${config}" >"${output}/renew-probe.conf" || return 1
    [[ -z "${hook}" ]] || printf '%s\n' "${hook}" >>"${output}/renew-probe.conf" || return 1
    cp -- "${output}/renew-probe.conf" "${config}" &&
        rm -f -- "${output}/renew-probe.conf" || return 1
    if [[ -f "${output}/renew.due" && ! -L "${output}/renew.due" &&
        "$(<"${output}/renew.due")" == due && "${status}" != 0 ]]; then
        rm -f -- "${output}/renew.due" || return 1
        return 0
    fi
    [[ "${status}" != 2 ]] || return 2
    [[ "${status}" != 0 ]] || status=1
    return "${status}"
}

dockerAcmeDiagnosticPrepare() {
    local root directory cursor mode logFile
    root=$(dockerInstallRoot) || return 1
    directory="${root}/logs/acme/diagnostics"
    logFile="${directory}/last-error.log"
    dockerTrafficSafePath "${root}" "${logFile}" || return 1
    cursor=${directory}
    while [[ -n "${cursor}" ]]; do
        if [[ -e "${cursor}" ]]; then
            [[ -d "${cursor}" && ! -L "${cursor}" &&
                "$(stat -c %u -- "${cursor}")" == 0 ]] || return 1
            mode=$(stat -c %a -- "${cursor}") || return 1
            # 受管父目录不能被其它用户替换，根外只允许 root 的 sticky 临时目录。
            (( (8#${mode} & 022) == 0 )) ||
                { [[ "${cursor}" != "${root}" && "${cursor}" != "${root}/"* ]] &&
                    (( (8#${mode} & 01000) != 0 )); } || return 1
        fi
        [[ "${cursor}" != / ]] || break
        cursor=${cursor%/*}
        [[ -n "${cursor}" ]] || cursor=/
    done
    if [[ -e "${directory}" ]]; then
        [[ "$(stat -c %a -- "${directory}")" == 700 ]] || return 1
    fi
    if [[ -e "${logFile}" || -L "${logFile}" ]]; then
        [[ -f "${logFile}" && ! -L "${logFile}" &&
            "$(stat -c '%a:%u:%h' -- "${logFile}")" == 600:0:1 ]] || return 1
    fi
    for cursor in "${root}/logs" "${root}/logs/acme" "${directory}"; do
        if [[ ! -e "${cursor}" ]]; then
            (umask 077; mkdir -- "${cursor}") || return 1
        fi
    done
    if [[ ! -e "${logFile}" ]]; then
        (umask 077; set -C; : >"${logFile}") || return 1
    fi
    printf '%s\n' "${logFile}"
}

dockerAcmeFailure() {
    dockerError "$3 (阶段: $1, 底层 rc: $2, 私密日志: ${DOCKER_ACME_DIAGNOSTIC:-不可用})"
}

dockerAcmeRun() {
    local image=$1 credentials=$2 acmeData=$3 output=$4
    local status diagnostic input=/dev/null
    local -a ports=() containerArgs=() webrootMount=() stdinArgs=()
    shift 4
    DOCKER_ACME_DIAGNOSTIC=
    if [[ -n "${credentials}" ]]; then
        dockerRenewalCredentialsValidate "${credentials}" || return 1
        input=${credentials}
        stdinArgs=(-i)
    fi
    case "${DOCKER_ACME_PORT_PUBLISH}" in
    0) ;;
    1) ports=(--publish 0.0.0.0:80:8080/tcp --publish '[::]:80:8080/tcp') ;;
    443) ports=(--publish 0.0.0.0:443:8443/tcp --publish '[::]:443:8443/tcp') ;;
    *) return 1 ;;
    esac
    if [[ -n "${DOCKER_ACME_WEBROOT}" ]]; then
        webrootMount=(--volume "${DOCKER_ACME_WEBROOT}:/var/lib/padm/acme-webroot")
    fi
    if [[ "${DOCKER_ACME_PORT_PUBLISH}" != 0 || -n "${DOCKER_ACME_WEBROOT}" ]]; then
        DOCKER_ACME_CONTAINER="padm-acme-${BASHPID:-$$}-${RANDOM}"
        containerArgs=(--name "${DOCKER_ACME_CONTAINER}" --label "io.padm.challenge=${DOCKER_ACME_CONTAINER}")
    fi
    diagnostic=$(dockerAcmeDiagnosticPrepare) || return 1
    # 无凭据时关闭容器 stdin，避免暂停业务后仍等待 Docker 的交互管道 EOF。
    if docker run --rm "${stdinArgs[@]}" --read-only --cap-drop ALL "${ports[@]}" "${containerArgs[@]}" \
        --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,nodev,size=16m \
        --label io.padm.mode=docker --label io.padm.project="${PADM_DOCKER_PROJECT}" \
        --volume "${acmeData}:/var/lib/padm/acme" \
        --volume "${output}:/var/lib/padm/tls-output" \
        "${webrootMount[@]}" \
        --entrypoint python3 "${image}" -c '
import os
import re
import sys

env = os.environ.copy()
seen = set()
for line in sys.stdin.read().splitlines():
    if not line or line.startswith("#"):
        continue
    name, value = line.split("=", 1)
    if (not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name) or "\0" in value
        or name in seen or name in {
            "PATH", "HOME", "ENV", "BASH_ENV", "IFS", "SHELLOPTS", "BASHOPTS",
            "CDPATH", "GLOBIGNORE", "PS4", "DEBUG", "TMPDIR"}
        or name.startswith(("PYTHON", "LD_", "PADM_", "LE_", "ACME_", "Le_"))):
        raise SystemExit(1)
    seen.add(name)
    env[name] = value
os.umask(0o077)
os.execvpe("/opt/acme/acme.sh",
    ["acme.sh", "--home", "/var/lib/padm/acme", *sys.argv[1:]], env)
' "$@" <"${input}" >"${diagnostic}" 2>&1; then status=0; else status=$?; fi
    if [[ "${status}" == 0 || ( "${status}" == 2 && "${1:-}" == --renew ) ]] ||
        { [[ "${DOCKER_ACME_RENEW_PROBE:-0}" == 1 && "${status}" != 0 &&
            -f "${output}/renew.due" && ! -L "${output}/renew.due" ]] &&
            [[ "$(<"${output}/renew.due")" == due ]]; }; then
        rm -f -- "${diagnostic}" || return 1
    else
        DOCKER_ACME_DIAGNOSTIC=${diagnostic}
    fi
    return "${status}"
}

dockerAcmeCommand() {
    local action=${1:-} domain= email= provider= credentials= requestedImage=
    local image status
    [[ "$#" -gt 0 ]] && shift
    [[ "${action}" == "issue" || "${action}" == "renew" ]] || return "${PADM_DOCKER_RC_USAGE}"
    while [[ "$#" -gt 0 ]]; do
        case "$1" in
        --domain) [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"; domain=$2; shift 2 ;;
        --email) [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"; email=$2; shift 2 ;;
        --dns) [[ "$#" -ge 2 && -z "${provider}" && "$2" =~ ^dns_[a-z0-9_]+$ ]] || return "${PADM_DOCKER_RC_USAGE}"; provider=$2; shift 2 ;;
        --standalone) [[ -z "${provider}" ]] || return "${PADM_DOCKER_RC_USAGE}"; provider=standalone; shift ;;
        --alpn) [[ -z "${provider}" ]] || return "${PADM_DOCKER_RC_USAGE}"; provider=alpn; shift ;;
        --webroot) [[ -z "${provider}" ]] || return "${PADM_DOCKER_RC_USAGE}"; provider=webroot; shift ;;
        --credentials) [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"; credentials=$2; shift 2 ;;
        --ops-image) [[ "$#" -ge 2 ]] || return "${PADM_DOCKER_RC_USAGE}"; requestedImage=$2; shift 2 ;;
        *) return "${PADM_DOCKER_RC_USAGE}" ;;
        esac
    done
    dockerDomainIsValid "${domain}" && dockerEmailIsValid "${email}" &&
        { [[ "${provider}" =~ ^dns_[a-z0-9_]+$ && -n "${credentials}" ]] ||
            [[ ( "${provider}" == standalone || "${provider}" == webroot || "${provider}" == alpn ) && -z "${credentials}" ]]; } || {
        dockerError 'acme 需要合法 domain/email 与互斥的 --dns/--credentials、--standalone、--webroot 或 --alpn'
        return "${PADM_DOCKER_RC_USAGE}"
    }
    if [[ "${provider}" =~ ^dns_ ]]; then
        credentials=$(dockerResolveRegularFile "${credentials}") || return "${PADM_DOCKER_RC_USAGE}"
        dockerRenewalCredentialsValidate "${credentials}" || {
            dockerError 'DNS 凭据必须为仅持有者读取的 NAME=value 文件，不得改写工具运行环境'
            return "${PADM_DOCKER_RC_STATE}"
        }
    fi
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    dockerLockInstalledDeployment || return $?
    image=$(dockerResolveOpsImage "${requestedImage}") || {
        dockerError '缺少有效的 ops tag@digest 镜像引用'
        return "${PADM_DOCKER_RC_STATE}"
    }
    if dockerAcmeApply "${action}" "${domain}" "${email}" "${provider}" "${credentials}" "${image}"; then
        return 0
    else
        status=$?
        [[ "${status}" != 2 ]] || { printf '证书未到续期时间: %s\n' "${domain}"; return 0; }
        return "${status}"
    fi
}

dockerAcmeApply() {
    local action=$1 domain=$2 email=$3 provider=$4 credentials=$5 image=$6
    local root candidate status
    local -a keyArgs=() issueKeyArgs=(--keylength 2048) challengeArgs=(--dns "${provider}")
    root=$(dockerInstallRoot) || return "${PADM_DOCKER_RC_STATE}"
    if [[ "${action}" == renew &&
        -f "${root}/data/acme/${domain}_ecc/${domain}.conf" &&
        ! -f "${root}/data/acme/${domain}/${domain}.conf" ]]; then
        keyArgs=(--ecc)
    fi
    if [[ "${action}" == issue && ! -f "${root}/data/acme/${domain}/${domain}.conf" ]]; then
        keyArgs=(--ecc)
        issueKeyArgs=(--keylength ec-384)
    fi
    dockerCreateTlsCandidate || return "${PADM_DOCKER_RC_STATE}"
    candidate=${DOCKER_TLS_CANDIDATE}
    # ACME 工具只能改候选账户，校验和重载失败时旧账户与其它域名不受影响。
    dockerTrafficSafePath "${root}" "${root}/data/acme" || return "${PADM_DOCKER_RC_STATE}"
    mkdir -- "${candidate}/acme" || return "${PADM_DOCKER_RC_STATE}"
    if [[ -e "${root}/data/acme" ]]; then
        dockerSiteTreeValidate "${root}/data/acme" || return "${PADM_DOCKER_RC_STATE}"
        cp -a -- "${root}/data/acme/." "${candidate}/acme/" || return "${PADM_DOCKER_RC_STATE}"
    fi
    dockerAcmeRuntimePermissions "${candidate}/acme" || return "${PADM_DOCKER_RC_STATE}"
    if [[ "${provider}" == standalone || "${provider}" == webroot || "${provider}" == alpn ]]; then
        dockerAcmeRuntimeSnapshot "${domain}" || return "${PADM_DOCKER_RC_STATE}"
        case "${provider}" in
        standalone) challengeArgs=(--standalone --httpport 8080) ;;
        alpn) challengeArgs=(--alpn --tlsport 8443) ;;
        webroot) challengeArgs=(--webroot /var/lib/padm/acme-webroot) ;;
        esac
        if [[ "${action}" == renew ]]; then
            dockerRenewalAccountCheck "${root}" "${domain}" "${provider}" || return "${PADM_DOCKER_RC_STATE}"
            if dockerAcmeRenewProbe "${image}" "${credentials}" "${candidate}/acme" "${candidate}" \
                "${domain}" "${keyArgs[@]}"; then status=0; else status=$?; fi
            if [[ "${status}" != 0 ]]; then
                [[ "${status}" == 2 ]] ||
                    dockerAcmeFailure renew-probe "${status}" '候选 ACME 续期预检失败，服务未暂停'
                dockerCleanupTlsCandidate || return "${PADM_DOCKER_RC_STATE}"
                [[ "${status}" != 2 ]] || return 2
                return "${PADM_DOCKER_RC_STATE}"
            fi
        fi
    fi
    dockerAcmeChallengePrepare "${provider}" "${candidate}" "${domain}" || return "${PADM_DOCKER_RC_STATE}"
    if [[ "${action}" == "issue" ]]; then
        dockerAcmeRun "${image}" "${credentials}" "${candidate}/acme" "${candidate}" \
            --issue "${challengeArgs[@]}" "${issueKeyArgs[@]}" -d "${domain}" --accountemail "${email}" >/dev/null 2>&1 || {
            status=$?
            dockerAcmeFailure issue "${status}" '候选 ACME 申请失败，现有证书和 ACME 账户未修改'
            dockerAcmeChallengeRestore || return "${PADM_DOCKER_RC_STATE}"
            dockerCleanupTlsCandidate || true
            return "${PADM_DOCKER_RC_STATE}"
        }
    else
        challengeArgs=()
        case "${provider}" in
        standalone) challengeArgs=(--httpport 8080) ;;
        alpn) challengeArgs=(--tlsport 8443) ;;
        esac
        if dockerAcmeRun "${image}" "${credentials}" "${candidate}/acme" "${candidate}" \
            --renew -d "${domain}" "${keyArgs[@]}" "${challengeArgs[@]}" >/dev/null 2>&1; then
            status=0
        else
            status=$?
        fi
        if [[ "${status}" != 0 ]]; then
            [[ "${status}" == 2 ]] ||
                dockerAcmeFailure renew "${status}" '候选 ACME 续期失败，现有证书和 ACME 账户未修改'
            dockerAcmeChallengeRestore || return "${PADM_DOCKER_RC_STATE}"
            dockerCleanupTlsCandidate || return "${PADM_DOCKER_RC_STATE}"
            [[ "${status}" != 2 ]] || return 2
            return "${PADM_DOCKER_RC_STATE}"
        fi
    fi
    dockerAcmeChallengeRestore || return "${PADM_DOCKER_RC_STATE}"
    dockerAcmeRun "${image}" "${credentials}" "${candidate}/acme" "${candidate}" \
        --install-cert -d "${domain}" "${keyArgs[@]}" \
        --fullchain-file "/var/lib/padm/tls-output/${domain}.crt" \
        --key-file "/var/lib/padm/tls-output/${domain}.key" >/dev/null 2>&1 || {
        status=$?
        dockerAcmeFailure install-cert "${status}" '候选证书导出失败，现有证书和 ACME 账户未修改'
        dockerCleanupTlsCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    }
    if ! dockerTlsValidateCandidate "${image}" "${candidate}" "${domain}" ||
        ! dockerCommitTlsCandidate "${candidate}" "${domain}"; then
        dockerCleanupTlsCandidate || true
        return "${PADM_DOCKER_RC_STATE}"
    fi
    dockerCleanupTlsCandidate || return "${PADM_DOCKER_RC_STATE}"
}

dockerValidateInstalledCommand() {
    local root core integration port mark ports family controlEnabled deployedControl specControl
    [[ "$#" -eq 0 ]] || return "${PADM_DOCKER_RC_USAGE}"
    dockerHostPreflight || return "${PADM_DOCKER_RC_HOST}"
    dockerLockInstalledDeployment || return $?
    root=$(dockerInstallRoot) || return "${PADM_DOCKER_RC_STATE}"
    dockerComposeFile >/dev/null || return "${PADM_DOCKER_RC_COMPOSE}"
    controlEnabled=$(jq -ers 'if length == 1 and (.[0].services | type) == "object"
      then .[0].services | has("control") | tostring else error("invalid compose") end' \
        "${root}/compose.json") || return "${PADM_DOCKER_RC_STATE}"
    deployedControl=$(jq -ers 'if length == 1 and (.[0].compose.profiles | type) == "array"
      then (.[0].compose.profiles | index("control") != null) | tostring
      else error("invalid deployment") end' "${root}/deployment.json") ||
        return "${PADM_DOCKER_RC_STATE}"
    [[ "${controlEnabled}" == "${deployedControl}" ]] || return "${PADM_DOCKER_RC_STATE}"
    # 先拒绝孤立或漂移的主控投影，不能把损坏输入当成未启用。
    dockerTrafficSafePath "${root}" "${root}/config/spec.json" &&
        dockerTrafficSafePath "${root}" "${root}/config/control" || return "${PADM_DOCKER_RC_STATE}"
    if [[ -e "${root}/config/spec.json" || -L "${root}/config/spec.json" ]]; then
        [[ -f "${root}/config/spec.json" && ! -L "${root}/config/spec.json" ]] ||
            return "${PADM_DOCKER_RC_STATE}"
        specControl=$(jq -ers 'if length == 1 and (.[0] | type) == "object"
          then .[0] | has("control") | tostring else error("invalid spec") end' \
            "${root}/config/spec.json") || return "${PADM_DOCKER_RC_STATE}"
        [[ "${specControl}" == "${controlEnabled}" ]] &&
            dockerControlStateCheck "${root}" || return "${PADM_DOCKER_RC_STATE}"
    else
        [[ "${controlEnabled}" == false ]] || return "${PADM_DOCKER_RC_STATE}"
        if [[ -e "${root}/config/control" || -L "${root}/config/control" ]]; then
            [[ -d "${root}/config/control" &&
                -z "$(find "${root}/config/control" -mindepth 1 -print -quit)" ]] ||
                return "${PADM_DOCKER_RC_STATE}"
        fi
    fi
    dockerComposeRun config --format json >/dev/null || return "${PADM_DOCKER_RC_COMPOSE}"
    while IFS= read -r core; do
        case "${core}" in
        xray)
            dockerComposeRun run --rm --no-deps xray -test -confdir /etc/padm/xray >/dev/null ||
                return "${PADM_DOCKER_RC_STATE}"
            ;;
        sing-box)
            dockerComposeRun run --rm --no-deps sing-box \
                check -D /var/lib/padm/sing-box -c /etc/padm/sing-box/config.json >/dev/null ||
                return "${PADM_DOCKER_RC_STATE}"
            ;;
        *) return "${PADM_DOCKER_RC_STATE}" ;;
        esac
    done < <(jq -r '[.core.type, .core.secondary_type] | .[] | select(. != null)' "${root}/deployment.json")
    if jq -e '.compose.profiles | index("nginx") != null' "${root}/deployment.json" >/dev/null; then
        dockerComposeRun run --rm --no-deps nginx -t >/dev/null || return "${PADM_DOCKER_RC_STATE}"
    fi
    if jq -e '.compose.profiles | index("nginx-stream") != null' "${root}/deployment.json" >/dev/null; then
        dockerComposeRun run --rm --no-deps nginx-stream -t -c /etc/nginx/stream.d/host-main \
            >/dev/null || return "${PADM_DOCKER_RC_STATE}"
    fi
    if jq -e '.compose.profiles | index("subscription") != null' "${root}/deployment.json" >/dev/null; then
        dockerComposeRun run --rm --no-deps subscription subscription --check >/dev/null ||
            return "${PADM_DOCKER_RC_STATE}"
    fi
    if [[ "${controlEnabled}" == true ]]; then
        dockerComposeRun run --rm --no-deps control \
            control --state /etc/padm/control/state.json \
            --access-log /var/log/padm/control/auth.log \
            --access-lock /var/log/padm/control/auth.lock \
            --source-challenge /run/padm/control-source/challenge.json \
            --source-receipt /var/log/padm/control/source.receipt --check >/dev/null ||
            return "${PADM_DOCKER_RC_STATE}"
    fi
    while IFS= read -r integration; do
        case "${integration}" in
        wireguard)
            dockerComposeRun run --rm --no-deps net-wireguard \
                preflight wireguard /etc/wireguard/wg-padm.conf wg-padm owned >/dev/null ||
                return "${PADM_DOCKER_RC_STATE}"
            ;;
        fail2ban)
            ports=$(jq -r '.host_integrations[] | select(.type == "fail2ban") | .settings.ports | join(",")' \
                "${root}/deployment.json") || return "${PADM_DOCKER_RC_STATE}"
            dockerComposeRun run --rm --no-deps net-fail2ban preflight fail2ban "${ports}" owned >/dev/null ||
                return "${PADM_DOCKER_RC_STATE}"
            ;;
        fail2ban-control)
            dockerControlFail2banContainer >/dev/null || return "${PADM_DOCKER_RC_STATE}"
            ;;
        tun)
            dockerTunContainer running >/dev/null ||
                return "${PADM_DOCKER_RC_STATE}"
            ;;
        tproxy|redirect)
            local outputUid
            local -a familyArgs=()
            port=$(jq -r --arg kind "${integration}" '.host_integrations[] | select(.type == $kind) | .settings.port' \
                "${root}/deployment.json") || return "${PADM_DOCKER_RC_STATE}"
            mark=$(jq -r --arg kind "${integration}" '.host_integrations[] | select(.type == $kind) | .settings.mark // empty' \
                "${root}/deployment.json") || return "${PADM_DOCKER_RC_STATE}"
            family=$(jq -er --arg kind "${integration}" '.host_integrations[] | select(.type == $kind) | .settings.family // "ipv4"' \
                "${root}/deployment.json") || return "${PADM_DOCKER_RC_STATE}"
            [[ "${family}" == ipv4 ]] || familyArgs=("${family}")
            outputUid=$(jq -r --arg kind "${integration}" '.host_integrations[] | select(.type == $kind) |
              if .settings.output_all == true then "all" else .settings.output_uid // empty end' \
                "${root}/deployment.json") || return "${PADM_DOCKER_RC_STATE}"
            if [[ "${outputUid}" == all ]]; then familyArgs+=(--output-all)
            elif [[ -n "${outputUid}" ]]; then familyArgs+=(--output-uid "${outputUid}"); fi
            local -a commandArgs=("${port}")
            [[ "${integration}" != tproxy ]] || commandArgs+=("${mark}")
            dockerComposeRun run --rm --no-deps net-transparent \
                preflight "${integration}" "${commandArgs[@]}" "${familyArgs[@]}" owned >/dev/null ||
                return "${PADM_DOCKER_RC_STATE}"
            ;;
        *) return "${PADM_DOCKER_RC_STATE}" ;;
        esac
    done < <(jq -r '.host_integrations[].type' "${root}/deployment.json")
    printf 'Docker 部署配置校验通过\n'
}
