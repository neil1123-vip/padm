#!/usr/bin/env bash
# 普通回归和原生重启测试共用同一份受管 TUN 规格。
tunFixtureSeed() {
    local testRoot=$1 singImage=$2 netImage=$3 keepBase=${4:-false} root
    root=$(dockerInstallRoot) || return 1
    mkdir -p "${root}/config/sing-box" "${root}/data/sing-box" "${root}/data/net/transparent" || return 1
    chmod 0750 "${root}/data/net/transparent" || return 1
    jq -n --arg sing "${singImage}" --arg net "${netImage}" '
  {schema_version:3,release:{version:"3.1.8",manifest_sha256:("a"*64),signature_identity:"fixture"},
   core:{type:"sing-box",secondary_type:null,protocols:[{
     id:1,core:"sing-box",listener_id:"entry-reality",server:"proxy.example.com",public_port:35441,
     address_families:["ipv4"],name:"tun-test",uuid:"11111111-1111-4111-8111-111111111111",
     reality:{server_name:"www.debian.org",target_host:"www.debian.org",target_port:443,
       private_key:"dwdtCnMYpX08FsFyUbJmRd9ML4frwJkqsXf7pR25LCo",
       public_key:"hSDwCYkwp1R0i33ctD73Wg2_Og0mOBr066SpjqqbTmo",short_id:"1234"}}]},
   tls:null,subscription:{enabled:false,token:"0123456789abcdef"},
   images:(["xray","sing-box","nginx","ops","net"] | map({key:.,value:
     ("ghcr.io/example/padm-"+.+":test@sha256:"+("a"*64))}) | from_entries |
     .["sing-box"]=$sing | .net=$net),
   host_integrations:[{type:"tun",profile:"net-transparent",firewall_rules:["sing-box-auto-redirect"],
     devices:["/dev/net/tun"],schedules:[],settings:{interface:"padm-tun",address:"198.18.0.1/30"}}]}
    ' >"${root}/config/spec.json" || return 1
    dockerConfigureSpecValidate "${root}/config/spec.json" || return 1
    dockerGenerateSingBoxConfig "${root}/config/spec.json" "${testRoot}/base.json" || return 1
    if [[ "${keepBase}" == true ]]; then
        cp -- "${testRoot}/base.json" "${root}/config/sing-box/users.base" || return 1
    fi
    dockerTrafficRender sing-box "${testRoot}/base.json" '{"schema_version":1,"accounts":{}}' \
        >"${root}/config/sing-box/config.json" || return 1
    dockerGenerateCompose "${root}/config/spec.json" "${root}/compose.json" "${root}" || return 1
    dockerGenerateImagesEnv "${root}/config/spec.json" "${root}/images.env" "${root}" || return 1
    dockerGenerateDeployment "${root}/config/spec.json" "${root}/deployment.json" || return 1
    # 受管首配即使禁用订阅也会创建空目录，更新备份和回滚应保留该运行布局。
    mkdir -p "${root}/data/subscription" || return 1
    dockerEnsureRuntimeDataPermissions || return 1
    dockerTunConfigurationCheck
}

tunFixtureNetImage() {
    local project=$1 testRoot=$2 baseImage=$3 variant=$4 dir=$2/net-image digest
    mkdir -p "${dir}" || return 1
    cp -- "${project}/docker/images/net/"{entrypoint.sh,tun-resources.py} "${dir}/" || return 1
    if [[ "${variant}" == legacy ]]; then
        # 模拟不认识清理协议的旧镜像，只有挂载控制包的脚本才能完成两阶段清理。
        sed -i '/^def main(argv):/a\    if argv and argv[0] in ("prepare-cleanup", "cleanup-target", "finish-cleanup"): usage()' \
            "${dir}/tun-resources.py" || return 1
    fi
    printf 'FROM %s\nRUN mkdir -p /usr/local/lib/padm && chmod 0755 /usr/local/lib/padm\nCOPY --chmod=0755 entrypoint.sh /usr/local/bin/padm-entrypoint\nCOPY --chmod=0644 tun-resources.py /usr/local/lib/padm/tun-resources.py\n' \
        "${baseImage}" >"${dir}/Dockerfile" || return 1
    docker build --pull=false --network none --tag padm-tun-real-net:fixture \
        "${dir}" >"${testRoot}/build.log" 2>&1 || return 1
    digest=$(docker image inspect --format '{{.Descriptor.digest}}' padm-tun-real-net:fixture) || return 1
    printf 'padm-tun-real-net:fixture@%s\n' "${digest}"
}

[[ "${BASH_SOURCE[0]}" == "$0" ]] || return 0
set -Eeuo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
[[ "$(id -u)" == 0 && "$(uname -s)" == Linux && -f /.dockerenv &&
    "${DOCKER_HOST:-}" == unix:///n/.tmp-fail2ban-real.*/docker.sock &&
    -S "${DOCKER_HOST#unix://}" ]] || exit 1
TEST_ROOT=$(mktemp -d /n/.tmp-tun-real.XXXXXX)
export PADM_DOCKER_INSTALL_DIR="${TEST_ROOT}/state" PADM_DOCKER_HEALTH_TIMEOUT=30
export PYTHONDONTWRITEBYTECODE=1
root=${PADM_DOCKER_INSTALL_DIR}
cronPid=
cleanup() {
    local status=$? ids defaultNamespace
    if [[ -n "${cronPid}" ]]; then
        kill "${cronPid}" || status=1
        wait "${cronPid}" || true
    fi
    ids=$(docker ps -aq --filter label=com.docker.compose.project=padm-docker) || status=1
    if [[ -n "${ids}" ]]; then
        if [[ "${status}" -ne 0 ]]; then
            while IFS= read -r id; do docker logs "${id}" >&2 || true; done <<<"${ids}"
        fi
        docker rm --force --volumes ${ids} >/dev/null || status=1
    fi
    defaultNamespace="${DOCKER_HOST#unix://}"
    defaultNamespace="${defaultNamespace%/docker.sock}/run/netns/default"
    if mountpoint -q "${defaultNamespace}"; then
        [[ "$(findmnt -n -o FSTYPE --target "${defaultNamespace}")" == nsfs &&
            "$(stat -Lc '%i' "${defaultNamespace}")" == "$(stat -Lc '%i' /proc/self/ns/net)" ]] &&
            umount "${defaultNamespace}" || status=1
    fi
    if [[ "${status}" -ne 0 ]]; then
        for path in "${TEST_ROOT}"/*.log "${TEST_ROOT}"/icmp-*-diagnosis.json; do
            if [[ -f "${path}" ]]; then
                printf 'tun-real-evidence: %s\n' "${path}" >&2
                cat -- "${path}" >&2
            fi
        done
        [[ ! -f "${root}/data/net/transparent/tun.state" ]] ||
            cat -- "${root}/data/net/transparent/tun.state" >&2
    fi
    rm -rf -- "${TEST_ROOT}"
    return "${status}"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'printf "tun-real-fail: line=%s rc=%s\n" "${LINENO}" "$?" >&2' ERR
fail() { printf 'tun-real: %s\n' "$*" >&2; exit 1; }

# host 仅为外层隔离回归容器；生命周期门禁与真实流量均在其中验证。
[[ -c /dev/net/tun ]] || {
    mkdir -p /dev/net
    mknod /dev/net/tun c 10 200
    chmod 0600 /dev/net/tun
}
ip link set lo up
netImage=$(tunFixtureNetImage "${PROJECT_ROOT}" "${TEST_ROOT}" "${PADM_TEST_NET_IMAGE:?}" legacy)
singImage=$(jq -er '."sing-box".reference' /node-images.json)
candidateImageId=$(jq -er '."sing-box".image_id' /node-images.json)
[[ "$(docker image inspect --format '{{.Id}}' "${singImage}")" == "${candidateImageId}" ]] ||
    fail 'wrong offline sing-box image'
docker run --rm --network none "${singImage}" version >"${TEST_ROOT}/sing-box-version.log"
cat -- "${TEST_ROOT}/sing-box-version.log"
stableVersion=$(sed -n 's/^PADM_LOCK_SING_BOX_VERSION=v//p' "${PROJECT_ROOT}/versions.lock")
expectedVersion=$(jq -er --arg lock "${stableVersion}" '."sing-box".candidate_version // $lock' /node-images.json)
grep -Fxq "sing-box version ${expectedVersion#v}" "${TEST_ROOT}/sing-box-version.log" ||
    fail 'TUN test core does not match the selected version'
stableImage=
if jq -e 'has("sing-box-stable")' /node-images.json >/dev/null; then
    stableImage=$(jq -er '."sing-box-stable".reference' /node-images.json)
    stableImageId=$(jq -er '."sing-box-stable".image_id' /node-images.json)
    [[ "$(docker image inspect --format '{{.Id}}' "${stableImage}")" == "${stableImageId}" ]] ||
        fail 'wrong offline stable sing-box image'
    if [[ "${stableImageId}" == "${candidateImageId}" ]]; then stableImage=; fi
fi
if [[ -n "${stableImage}" ]]; then
    docker run --rm --network none "${stableImage}" version >"${TEST_ROOT}/sing-box-stable-version.log"
    grep -Fxq "sing-box version ${stableVersion}" "${TEST_ROOT}/sing-box-stable-version.log" ||
        fail 'TUN transition did not load the locked starting version'
    for versionLog in "${TEST_ROOT}/sing-box-version.log" "${TEST_ROOT}/sing-box-stable-version.log"; do
        grep -Eq '(^|[^[:alnum:]_])with_v2ray_api([^[:alnum:]_]|$)' "${versionLog}" ||
            fail 'TUN transition image lacks v2ray statistics support'
    done
fi
docker run --rm --network none --entrypoint sh "${netImage}" \
    -c 'python3 --version; nft --version; ip -V; ls -ld /usr/local/lib/padm; ls -l /usr/local/lib/padm/tun-resources.py'
# shellcheck source=/dev/null
source "${PROJECT_ROOT}/install-docker.sh"
if [[ -n "${stableImage}" ]]; then
    targetCompat=$(dockerSingBoxCompatFlags "${expectedVersion}") || fail 'unsupported TUN transition version'
    targetOmitsStack=$(jq -c '.tun' <<<"${targetCompat}")
fi
# 核心仅在 trace 记录 ICMP 发包缺权；夹具与基线统一开启，生产模板仍为 warn。
eval "$(declare -f dockerGenerateSingBoxConfig |
    sed '1s/dockerGenerateSingBoxConfig/tunRealGenerateSingBoxConfig/')"
dockerGenerateSingBoxConfig() {
    local rendered
    tunRealGenerateSingBoxConfig "$@" || return 1
    rendered=$(jq '.log.level = "trace"' "$2") || return 1
    printf '%s\n' "${rendered}" >"$2"
}
dockerInitializeStateRoot
export PADM_DOCKER_BIN_DIR="${TEST_ROOT}/bin" PADM_DOCKER_SYSTEMD_DIR="${TEST_ROOT}/systemd"
dockerInstallBundle "${PROJECT_ROOT}" "$(printf '%040d' 1)"
dockerInstallCli
cron -f >"${TEST_ROOT}/cron.log" 2>&1 &
cronPid=$!
for _ in {1..20}; do
    if dockerTrafficScheduleCheck 2>/dev/null; then break; fi
    kill -0 "${cronPid}"
    sleep 0.1
done
dockerTrafficScheduleCheck
keepBase=false
[[ -z "${stableImage}" ]] || keepBase=true
tunFixtureSeed "${TEST_ROOT}" "${stableImage:-${singImage}}" "${netImage}" "${keepBase}"

nft add table inet outside_tun
nft add chain inet outside_tun keep
nft add rule inet outside_tun keep counter comment outside-tun
ip link add outside-tun type dummy
ip link set outside-tun up
ip -4 rule add pref 30110 fwmark 245 table 242 protocol 187
ip -4 route add 198.51.101.0/24 dev lo table 242 proto 187 realm 4321
snapshot() {
    ip -j -d link show | jq -cS 'map(del(.stats,.stats64))'
    ip -j -N -4 route show table all | jq -cS .
    ip -j -N -6 route show table all | jq -cS .
    ip -j -N -4 rule show | jq -cS .
    ip -j -N -6 rule show | jq -cS .
    nft -j -a list ruleset | jq -cS .
}
compareSnapshots() {
    # 报文会推进计数器，复用生产比较语义；原始快照仍保留计数和 handle。
    python3 - "${PROJECT_ROOT}" "$1" "$2" <<'PY'
import json
import pathlib
import runpy
import sys

tun = runpy.run_path(str(pathlib.Path(sys.argv[1]) / "docker/images/net/tun-resources.py"))
before, after = [
    [json.loads(line) for line in pathlib.Path(path).read_text().splitlines()]
    for path in sys.argv[2:]
]
assert tun["multiset"](before[0], "links") == tun["multiset"](after[0], "links"), "links changed"
assert tun["stable"](before[1:]) == tun["stable"](after[1:]), "network resources changed"
for left, right in zip(before[-1]["nftables"], after[-1]["nftables"]):
    if left != right:
        rule = right["rule"]
        print(json.dumps({"snapshot": pathlib.Path(sys.argv[3]).name,
                          "table": rule["table"], "chain": rule["chain"], "handle": rule["handle"],
                          "before": [e["counter"] for e in left["rule"]["expr"] if "counter" in e],
                          "after": [e["counter"] for e in rule["expr"] if "counter" in e]},
                         sort_keys=True))
PY
}
baseline=$(snapshot)
nft add rule inet outside_tun keep queue num 100 bypass
queueBaseline=$(snapshot)
if dockerComposeRun up --no-deps sing-box >"${TEST_ROOT}/queue-conflict.log" 2>&1; then
    fail 'TUN accepted a foreign NFQUEUE 100 consumer'
fi
[[ "$(snapshot)" == "${queueBaseline}" &&
    ! -e "${root}/data/net/transparent/tun.state" ]] ||
    fail 'NFQUEUE rejection changed resources or created ownership'
handle=$(nft -j -a list chain inet outside_tun keep |
    jq -er '.nftables[] | .rule? // empty | select(any(.expr[]; has("queue"))) | .handle')
nft delete rule inet outside_tun keep handle "${handle}"
[[ "$(snapshot)" == "${baseline}" ]] || fail 'queue fixture did not restore the baseline'
if dockerComposeRun up --no-deps sing-box >"${TEST_ROOT}/up.log" 2>&1; then
    :
else
    status=$?
    printf '%s\n' "${baseline}" >"${TEST_ROOT}/bind-before.log"
    snapshot >"${TEST_ROOT}/bind-failed.log" || true
    exit "${status}"
fi
cid=$(dockerTunContainer running)
stateFile="${root}/data/net/transparent/tun.state"
jq -e --arg cid "${cid}" '.phase == "active" and .cid == $cid' "${stateFile}" >/dev/null
token=$(jq -er .token "${stateFile}")
stateHash=$(sha256sum "${stateFile}")
dockerValidateHostIntegrations "${root}/config/spec.json" "${root}"
[[ "$(sha256sum "${stateFile}")" == "${stateHash}" ]] ||
    fail 'read-only candidate preflight changed the live owner'

# An off candidate must not add its bridge before the active owner's cleanup audit.
offCandidate="${TEST_ROOT}/off-candidate"
mkdir -p "${offCandidate}"
jq '.host_integrations = []' "${root}/config/spec.json" >"${offCandidate}/spec.json"
dockerGenerateCompose "${offCandidate}/spec.json" "${offCandidate}/compose.json" "${root}"
dockerGenerateImagesEnv "${offCandidate}/spec.json" "${offCandidate}/images.env" "${root}"
snapshot >"${TEST_ROOT}/candidate-before.log"
for argument in version --invalid-candidate-check; do
    status=0
    dockerCandidateCompose "${offCandidate}" run --rm --no-deps sing-box "${argument}" \
        >"${TEST_ROOT}/candidate-${argument}.log" 2>&1 || status=$?
    [[ ("${argument}" == version && "${status}" == 0) ||
        ("${argument}" != version && "${status}" != 0) ]] || fail 'wrong candidate check result'
    snapshot >"${TEST_ROOT}/candidate-after.log"
    compareSnapshots "${TEST_ROOT}/candidate-before.log" "${TEST_ROOT}/candidate-after.log"
    dockerTunContainer running >/dev/null
done
[[ -z "$(docker network ls --quiet --filter label=com.docker.compose.project=padm-docker)" &&
    "$(sha256sum "${stateFile}")" == "${stateHash}" ]] ||
    fail 'candidate check created a project network or changed the live owner'

# 本测试插入的规则只有恢复后才允许重启，拒绝时容器及归属证据保持原样。
snapshot >"${TEST_ROOT}/drift-before.log"
nft add rule inet sing-box output counter comment tun-real-drift
snapshot >"${TEST_ROOT}/drift-after.log"
if compareSnapshots "${TEST_ROOT}/drift-before.log" "${TEST_ROOT}/drift-after.log" \
    >"${TEST_ROOT}/drift-compare.log" 2>&1; then
    fail 'snapshot comparison accepted an added nft rule'
fi
stateHash=$(sha256sum "${stateFile}")
if dockerComposeRun restart --no-deps sing-box >"${TEST_ROOT}/drift.log" 2>&1; then
    fail 'restart accepted foreign nft drift'
fi
snapshot >"${TEST_ROOT}/drift-rejected.log"
compareSnapshots "${TEST_ROOT}/drift-after.log" "${TEST_ROOT}/drift-rejected.log" &&
[[ "$(sha256sum "${stateFile}")" == "${stateHash}" &&
    "$(docker inspect --format '{{.State.Running}}' "${cid}")" == true ]] ||
    fail 'drift rejection changed resources, evidence or core'
handle=$(nft -j -a list chain inet sing-box output |
    jq -er '.nftables[] | .rule? | select(.comment == "tun-real-drift") | .handle')
nft delete rule inet sing-box output handle "${handle}"
dockerComposeRun restart --no-deps sing-box >"${TEST_ROOT}/restart.log" 2>&1
nextCid=$(dockerTunContainer running)
[[ "${nextCid}" != "${cid}" && "$(jq -er .token "${stateFile}")" != "${token}" ]] ||
    fail 'restart reused the previous container or ownership token'
nextStarted=$(docker inspect --format '{{.State.StartedAt}}' "${nextCid}")
if (
    # 对精确 CID 注入一次 rm 失败，停止和内核清理仍由真实容器执行。
    docker() {
        if [[ "${1:-}" == rm && "${2:-}" == "${nextCid}" ]]; then
            printf 'fixture: docker rm failed\n' >&2
            return 1
        fi
        command docker "$@"
    }
    dockerComposeRun down
) >"${TEST_ROOT}/rm-failed.log" 2>&1; then
    fail 'down ignored docker rm failure'
fi
grep -Fq 'fixture: docker rm failed' "${TEST_ROOT}/rm-failed.log" &&
    jq -e --arg cid "${nextCid}" --arg started "${nextStarted}" \
        '.cid == $cid and .started_at == $started' "${stateFile}" >/dev/null &&
    [[ "$(docker inspect --format '{{.State.Running}} {{.State.StartedAt}}' "${nextCid}")" == "false ${nextStarted}" &&
        "$(snapshot)" == "${baseline}" ]] ||
    fail 'failed rm did not preserve the exited core and ownership on a clean baseline'
dockerComposeRun down >"${TEST_ROOT}/down.log" 2>&1
[[ ! -e "${stateFile}" && "$(snapshot)" == "${baseline}" ]] ||
    fail 'retried down did not restore the baseline or preserve outside resources'
if docker container inspect "${nextCid}" >/dev/null 2>&1; then fail 'retried down left the exited core'; fi
printf 'docker-tun-compose-ok: bind=verified drift=rejected restart=new-owner rm-failure=recovered off=clean outside=preserved\n'

if [[ -z "${stableImage}" ]]; then
    (
        # 用真实更新快照和普通 bridge 部署验证 CLI 不会因预检拒绝而重建在线核心。
        dockerBackupConfiguration update
        tunBackup=${DOCKER_CONFIG_BACKUP}
        cp -- "${offCandidate}/spec.json" "${root}/config/spec.json"
        cp -- "${offCandidate}/compose.json" "${root}/compose.json"
        cp -- "${offCandidate}/images.env" "${root}/images.env"
        dockerGenerateDeployment "${root}/config/spec.json" "${root}/deployment.json"
        dockerGenerateSingBoxConfig "${root}/config/spec.json" "${root}/config/sing-box/config.json"
        dockerEnsureRuntimeDataPermissions
        dockerComposeRun up -d --wait --wait-timeout "${PADM_DOCKER_HEALTH_TIMEOUT}" --no-deps sing-box \
            >"${TEST_ROOT}/rollback-bridge-up.log" 2>&1
        bridgeCid=$(docker inspect --format '{{.Id}}' "$(dockerComposeExecute ps -q sing-box)")
        bridgeStarted=$(docker inspect --format '{{.State.StartedAt}}' "${bridgeCid}")
        configFiles=("${root}/"{config/spec.json,config/sing-box/config.json,compose.json,images.env,deployment.json})
        sha256sum -- "${configFiles[@]}" >"${TEST_ROOT}/rollback-bridge.sha256"
        [[ ! -e "${stateFile}" && "$(docker inspect --format '{{.HostConfig.NetworkMode}}' "${bridgeCid}")" != host ]]

        nft add rule inet outside_tun keep queue num 100 bypass
        snapshot >"${TEST_ROOT}/rollback-conflict-before.log"
        status=0
        (dockerMain rollback) >"${TEST_ROOT}/rollback-conflict.log" 2>&1 || status=$?
        [[ "${status}" == "${PADM_DOCKER_RC_COMPOSE}" ]] &&
            grep -Fq 'external NFQUEUE selector intersects TUN queue 100' "${TEST_ROOT}/rollback-conflict.log" ||
            fail 'rollback did not reject the target NFQUEUE conflict before stopping the bridge core'
        snapshot >"${TEST_ROOT}/rollback-conflict-after.log"
        compareSnapshots "${TEST_ROOT}/rollback-conflict-before.log" "${TEST_ROOT}/rollback-conflict-after.log"
        sha256sum --check --status "${TEST_ROOT}/rollback-bridge.sha256" &&
            [[ ! -e "${stateFile}" &&
                "$(docker inspect --format '{{.State.Running}} {{.State.StartedAt}}' "${bridgeCid}")" == "true ${bridgeStarted}" ]] ||
            fail 'rollback refusal changed the bridge core, configuration or ownership'

        handle=$(nft -j -a list chain inet outside_tun keep |
            jq -er '.nftables[] | .rule? // empty | select(any(.expr[]; has("queue"))) | .handle')
        nft delete rule inet outside_tun keep handle "${handle}"
        (dockerMain rollback) >"${TEST_ROOT}/rollback-bridge-to-tun.log" 2>&1 ||
            fail 'rollback to TUN failed after removal of the competing queue'
        restoredCid=$(dockerTunContainer running)
        [[ "${restoredCid}" != "${bridgeCid}" ]] &&
            cmp -s -- "${tunBackup}/config/spec.json" "${root}/config/spec.json" ||
            fail 'rollback did not activate the target TUN spec and owner'
        if docker container inspect "${bridgeCid}" >/dev/null 2>&1; then fail 'rollback left the bridge core'; fi
        dockerComposeRun down >"${TEST_ROOT}/rollback-tun-down.log" 2>&1
        [[ ! -e "${stateFile}" && "$(snapshot)" == "${baseline}" ]] ||
            fail 'TUN shutdown after cross-topology rollback did not restore the original baseline'
        printf 'docker-tun-cross-topology-rollback-ok: conflict=preserved-bridge recovery=verified-tun outside=preserved\n'
    )
fi

tunTransitionProbe() {
    local stage=$1 expectedImageId=$2 previousCid=$3 previousToken=$4 activeId activeStarted pid ownerHash
    activeId=$(dockerTunContainer running) || return 1
    activeStarted=$(docker inspect --format '{{.State.StartedAt}}' "${activeId}") || return 1
    [[ "$(docker inspect --format '{{.Image}}' "${activeId}")" == "${expectedImageId}" &&
        "${activeId}" != "${previousCid}" ]] || return 1
    if [[ -n "${previousCid}" ]] && docker container inspect "${previousCid}" >/dev/null 2>&1; then
        return 1
    fi
    jq -e --arg cid "${activeId}" --arg started "${activeStarted}" --arg previous "${previousToken}" '
        .phase == "active" and .cid == $cid and .started_at == $started and .token != $previous
    ' "${stateFile}" >/dev/null || return 1
    ownerHash=$(sha256sum "${stateFile}") || return 1
    dockerValidateHostIntegrations "${root}/config/spec.json" "${root}" &&
        [[ "$(sha256sum "${stateFile}")" == "${ownerHash}" ]] || return 1
    pid=$(docker inspect --format '{{.State.Pid}}' "${activeId}") &&
        dockerTrafficQuery sing-box "${pid}" >"${TEST_ROOT}/transition-${stage}-stats.log" || return 1
    python3 "${icmpProbe}" direct && python3 "${icmpProbe}" ipv6-reject || return 1
    printf 'docker-tun-transition-stage-ok: %s image=%s owner=verified stats=ok ipv4=TCP/UDP/ICMP ipv6=rejected\n' \
        "${stage}" "${expectedImageId}"
}

tunTransition() (
    local oldCid oldToken oldBundle baseFile oldConfig updateCid updateToken name original
    local manifestFixture controlFixture signatureFixture controlSha
    oldCid=$(dockerTunContainer running)
    oldToken=$(jq -er '.token' "${stateFile}")
    oldBundle=$(readlink "${root}/bundle")
    baseFile="${TEST_ROOT}/transition-users.base"
    oldConfig="${TEST_ROOT}/transition-config.json"
    cp -- "${root}/config/sing-box/users.base" "${baseFile}"
    cp -- "${root}/config/sing-box/config.json" "${oldConfig}"
    cp -- "${root}/config/spec.json" "${TEST_ROOT}/transition-spec.json"
    jq -e 'any(.inbounds[]; .tag == "tun-in" and .stack == "system")' "${baseFile}" >/dev/null
    tunTransitionProbe stable "${stableImageId}" '' '' || fail 'stable TUN transition baseline failed'

    manifestFixture="${TEST_ROOT}/transition-manifest.json"
    controlFixture="${TEST_ROOT}/transition-control.tar.gz"
    signatureFixture="${TEST_ROOT}/transition-signature"
    dockerBundlePayloadPaths "${PROJECT_ROOT}" >"${TEST_ROOT}/transition-payload.list"
    tar -czf "${controlFixture}" -C "${PROJECT_ROOT}" -T "${TEST_ROOT}/transition-payload.list"
    controlSha=$(sha256sum "${controlFixture}")
    printf '%s\n' 'isolated TUN release fixture' >"${signatureFixture}"
    jq --arg ref "${singImage}" --arg sha "${controlSha%% *}" '
        .images["sing-box"] = $ref |
        {schema_version:1, release:{version:"3.1.9",commit:("0"*39+"2"),created_at:"2026-01-01T00:00:00Z"},
         control:{bundle_url:"https://example.invalid/control.tar.gz",sha256:$sha,min_version:"3.1.8"},
         images:(.images | with_entries(.value |= (split("@") as $ref | {reference:.,index_digest:$ref[1],
             platforms:{"linux/amd64":$ref[1],"linux/arm64":$ref[1]}}))),
         upstream:{alpine:"fixture",xray:"fixture",sing_box:"fixture",nginx:"fixture",acme_sh:"fixture"},
         formats:{compose:1,config:1,data:1}, migrations:[],
         compatibility:{host:["linux","rootful-docker","compose-v2"],architectures:["amd64","arm64"],
             profiles:["net-transparent"],features_version:1}}
    ' "${root}/config/spec.json" >"${manifestFixture}"
    # 仅替换隔离夹具的外部信任和拉取入口；事务、候选、归属和回退均走生产代码。
    dockerManifestVerifierCheck() { :; }
    dockerManifestVerifySignature() { cmp -s -- "$1" "${manifestFixture}" && cmp -s -- "$2" "${signatureFixture}"; }
    dockerPullManifestImages() {
        [[ "$(dockerManifestImageReference sing-box)" == "${singImage}" &&
            "$(dockerManifestImageReference net)" == "${netImage}" &&
            "$(docker image inspect --format '{{.Id}}' "${singImage}")" == "${candidateImageId}" ]] &&
            docker image inspect "${netImage}" >/dev/null
    }
    (dockerMain update --manifest "${manifestFixture}" --bundle "${signatureFixture}" \
        --control-bundle "${controlFixture}") >"${TEST_ROOT}/transition-update.log" 2>&1 || fail 'TUN update failed'
    [[ "$(readlink "${root}/bundle")" != "${oldBundle}" ]] || fail 'TUN update did not switch the control bundle'
    updateCid=$(dockerTunContainer running)
    updateToken=$(jq -er '.token' "${stateFile}")
    for name in users.base config.json; do
        original=${oldConfig}
        [[ "${name}" != users.base ]] || original=${baseFile}
        jq -e --slurpfile old "${original}" --argjson omitStack "${targetOmitsStack}" '
            . == ($old[0] | if $omitStack then (.inbounds[] | select(.tag == "tun-in")) |= del(.stack) else . end)
        ' "${root}/config/sing-box/${name}" >/dev/null || fail "TUN update did not migrate ${name} exactly"
    done
    tunTransitionProbe candidate "${candidateImageId}" "${oldCid}" "${oldToken}" || fail 'candidate TUN traffic failed'

    (dockerMain rollback) >"${TEST_ROOT}/transition-rollback.log" 2>&1 || fail 'TUN rollback failed'
    [[ "$(readlink "${root}/bundle")" == "${oldBundle}" ]] &&
        cmp -s -- "${TEST_ROOT}/transition-spec.json" "${root}/config/spec.json" &&
        cmp -s -- "${baseFile}" "${root}/config/sing-box/users.base" &&
        cmp -s -- "${oldConfig}" "${root}/config/sing-box/config.json" ||
        fail 'TUN rollback did not restore the original bundle, spec and configurations'
    tunTransitionProbe rollback "${stableImageId}" "${updateCid}" "${updateToken}" || fail 'rollback TUN traffic failed'
    printf 'docker-tun-transition-ok: %s -> %s -> %s\n' "${stableVersion}" "${expectedVersion#v}" "${stableVersion}"
)

(
    # 只在外层隔离命名空间构造真实远端，不挂宿主网络或修改生产 sysctl。
    targetServer=
    pingRange=$(</proc/sys/net/ipv4/ping_group_range)
    cleanupIcmp() {
        local status=$?
        printf '%s\n' "${pingRange}" >/proc/sys/net/ipv4/ping_group_range || status=1
        dockerComposeRun down >"${TEST_ROOT}/icmp-clean.log" 2>&1 || status=1
        if [[ "${status}" -ne 0 ]]; then
            printf 'tun-icmp-failure: IPv6 addresses and local routes\n' >&2
            ip -j -6 addr show dev icmp-uplink | jq -c . >&2 || true
            ip -j -N -6 route show table all |
                jq -c 'map(select(.dev == "icmp-uplink" or .dev == "padm-tun"))' >&2 || true
        fi
        if [[ -n "${targetServer}" ]]; then
            kill -TERM "${targetServer}" 2>/dev/null || true
            wait "${targetServer}" 2>/dev/null || true
        fi
        ip link del icmp-uplink || status=1
        ip netns del padm-icmp-target || status=1
        exit "${status}"
    }
    ip netns add padm-icmp-target
    ip link add icmp-uplink type veth peer name icmp-peer
    trap cleanupIcmp EXIT
    ip link set icmp-peer netns padm-icmp-target
    # IPv4 夹具不生成 IPv6 链路地址，避免 DAD 完成后改变已采集的资源基线。
    ip link set icmp-uplink addrgenmode none
    ip netns exec padm-icmp-target ip link set icmp-peer addrgenmode none
    ip addr add 192.0.2.1/30 dev icmp-uplink
    ip link set icmp-uplink up
    ip netns exec padm-icmp-target ip link set lo up
    ip netns exec padm-icmp-target ip addr add 192.0.2.2/30 dev icmp-peer
    ip netns exec padm-icmp-target ip link set icmp-peer up
    ip netns exec padm-icmp-target ip addr add 203.0.113.200/32 dev lo
    ip route add default via 192.0.2.2 dev icmp-uplink
    # 固定地址关闭 DAD，三次探测共用同一路由和真实远端。
    ip -6 addr add 2001:db8:1::1/64 dev icmp-uplink nodad
    ip netns exec padm-icmp-target ip -6 addr add 2001:db8:1::2/64 dev icmp-peer nodad
    ip netns exec padm-icmp-target ip -6 addr add 2001:db8:2::200/128 dev lo nodad
    ip -6 route add 2001:db8:2::200/128 via 2001:db8:1::2 dev icmp-uplink
    # 禁止 IPv6 时邻居发现也可能被拒绝。固定夹具邻居，单独观测 Echo 和路由恢复。
    uplinkMac=$(ip -j link show dev icmp-uplink | jq -er '.[0].address')
    peerMac=$(ip netns exec padm-icmp-target ip -j link show dev icmp-peer | jq -er '.[0].address')
    ip -6 neigh replace 2001:db8:1::2 lladdr "${peerMac}" nud permanent dev icmp-uplink
    ip netns exec padm-icmp-target ip -6 neigh replace 2001:db8:1::1 lladdr "${uplinkMac}" nud permanent dev icmp-peer
    printf '0 2147483647\n' >/proc/sys/net/ipv4/ping_group_range
    icmpProbe="${PROJECT_ROOT}/docker/tests/tun-icmp-real.py"
    ip netns exec padm-icmp-target python3 "${icmpProbe}" \
        serve "${TEST_ROOT}/icmp-ready" >"${TEST_ROOT}/icmp-target.log" 2>&1 &
    targetServer=$!
    for _ in {1..50}; do
        [[ ! -f "${TEST_ROOT}/icmp-ready" ]] || break
        kill -0 "${targetServer}"
        sleep 0.1
    done
    [[ -f "${TEST_ROOT}/icmp-ready" ]] || fail 'ICMP target did not become ready'
    ip -j -6 route get 2001:db8:2::200 >"${TEST_ROOT}/icmp-v6-route-baseline.log"
    python3 "${icmpProbe}" ipv6-baseline
    dockerComposeRun up --no-deps sing-box >"${TEST_ROOT}/icmp-v6-up.log" 2>&1
    snapshot >"${TEST_ROOT}/icmp-v6-before.log"
    python3 "${icmpProbe}" ipv6-reject
    snapshot >"${TEST_ROOT}/icmp-v6-after.log"
    compareSnapshots "${TEST_ROOT}/icmp-v6-before.log" "${TEST_ROOT}/icmp-v6-after.log"
    ipv6RejectPackets() {
        # 新旧布局分别从 output 和 output_udp_icmp 拒绝本机 IPv6 Echo。
        tail -n 1 "$1" | jq -er '[.nftables[] | .rule? | select(.family == "inet" and .table == "sing-box" and
          (.chain == "output_udp_icmp" or .chain == "output")) |
          .expr | select(any(.[]; .reject?.type == "icmpv6" and .reject?.expr == "no-route")) |
          .[] | .counter?.packets // empty] | select(length > 0) | add'
    }
    rejectBefore=$(ipv6RejectPackets "${TEST_ROOT}/icmp-v6-before.log")
    rejectAfter=$(ipv6RejectPackets "${TEST_ROOT}/icmp-v6-after.log")
    ((rejectAfter > rejectBefore)) || fail 'IPv6 Echo did not hit the managed reject rule'
    printf 'docker-tun-ipv6-reject-ok: counter=%s→%s\n' "${rejectBefore}" "${rejectAfter}"
    if [[ -n "${stableImage}" ]]; then tunTransition; fi
    dockerComposeRun down >"${TEST_ROOT}/icmp-v6-down.log" 2>&1
    [[ ! -e "${stateFile}" ]] || fail 'IPv6 scenario left TUN ownership'
    ip -j -6 route get 2001:db8:2::200 >"${TEST_ROOT}/icmp-v6-route-restored.log"
    cmp -s "${TEST_ROOT}/icmp-v6-route-baseline.log" "${TEST_ROOT}/icmp-v6-route-restored.log" ||
        fail 'IPv6 route differs after TUN cleanup'
    ip -j -6 neigh show dev icmp-uplink >"${TEST_ROOT}/icmp-v6-neighbors.log"
    python3 "${icmpProbe}" ipv6-restored
    ip -6 neigh del 2001:db8:1::2 dev icmp-uplink
    ip netns exec padm-icmp-target ip -6 neigh del 2001:db8:1::1 dev icmp-peer
    python3 "${icmpProbe}" ipv6-restored
    ip -j -6 neigh show to 2001:db8:1::2 dev icmp-uplink |
        jq -e --arg mac "${peerMac}" 'length == 1 and .[0].lladdr == $mac and
          (.[0].state | any(. == "REACHABLE" or . == "STALE" or . == "DELAY"))' >/dev/null
    printf 'docker-tun-ipv6-neighbor-recovery-ok\n'
    ip -6 route del 2001:db8:2::200/128 via 2001:db8:1::2 dev icmp-uplink
    ip -6 addr del 2001:db8:1::1/64 dev icmp-uplink
    for mode in direct filtered denied; do
        if [[ "${mode}" != denied ]]; then
            printf '0 2147483647\n' >/proc/sys/net/ipv4/ping_group_range
        else
            printf '10001 10001\n' >/proc/sys/net/ipv4/ping_group_range
        fi
        if [[ "${mode}" == filtered ]]; then
            # 权限允许但远端不回应时，不能用本地合成回复冒充 Echo 可达。
            ip netns exec padm-icmp-target nft add table inet icmp_target
            ip netns exec padm-icmp-target nft \
                'add chain inet icmp_target input { type filter hook input priority 0; policy accept; }'
            ip netns exec padm-icmp-target nft add rule inet icmp_target input \
                ip daddr 203.0.113.200 icmp type echo-request counter drop
        fi
        dockerComposeRun up --no-deps sing-box >"${TEST_ROOT}/icmp-${mode}-up.log" 2>&1
        cid=$(dockerTunContainer running)
        diagnosticState=$(sha256sum "${stateFile}")
        snapshot >"${TEST_ROOT}/icmp-${mode}-diagnosis-before.log"
        dockerTunDiagnose "${root}/config/spec.json" "${TEST_ROOT}" \
            >"${TEST_ROOT}/icmp-${mode}-diagnosis.json"
        jq -e --arg mode "${mode}" '.enabled and .runtime == "observed" and .policy == "direct" and
          .uid == 0 and .gid == 0 and .net_raw_effective == false and
          .ping_group_allowed == ($mode != "denied") and
          .socket_probe == "not_tested" and .echo_roundtrip == "not_tested" and
          .capture == "not_verified"' "${TEST_ROOT}/icmp-${mode}-diagnosis.json" >/dev/null ||
            fail 'ICMP diagnosis did not observe the actual core identity'
        snapshot >"${TEST_ROOT}/icmp-${mode}-diagnosis-after.log"
        [[ "$(sha256sum "${stateFile}")" == "${diagnosticState}" ]] ||
            fail 'ICMP diagnosis changed ownership evidence'
        if ! compareSnapshots "${TEST_ROOT}/icmp-${mode}-diagnosis-before.log" \
            "${TEST_ROOT}/icmp-${mode}-diagnosis-after.log"; then
            diff -u "${TEST_ROOT}/icmp-${mode}-diagnosis-before.log" \
                "${TEST_ROOT}/icmp-${mode}-diagnosis-after.log" >&2 || true
            fail 'ICMP diagnosis changed network resources'
        fi
        docker exec --env LD_PRELOAD= "${cid}" sh -c \
            'grep -E "^(Gid|Groups|CapEff):" /proc/1/status' \
            >"${TEST_ROOT}/icmp-${mode}-caps.log"
        python3 - "${TEST_ROOT}/icmp-${mode}-caps.log" <<'PY'
import pathlib
import sys

lines = pathlib.Path(sys.argv[1]).read_text().splitlines()
assert len(lines) == 3, lines
status = dict(line.split(":", 1) for line in lines)
assert not int(status["CapEff"], 16) & (1 << 13), status
assert int(status["Gid"].split()[1]) == 0 and 10001 not in map(int, status["Groups"].split()), status
PY
        snapshot >"${TEST_ROOT}/icmp-${mode}-traffic-before.log"
        python3 "${PROJECT_ROOT}/docker/tests/tun-icmp-real.py" "${mode}" |
            tee "${TEST_ROOT}/icmp-${mode}.log"
        snapshot >"${TEST_ROOT}/icmp-${mode}-traffic-after.log"
        ! cmp -s "${TEST_ROOT}/icmp-${mode}-traffic-before.log" \
            "${TEST_ROOT}/icmp-${mode}-traffic-after.log" ||
            fail 'live traffic did not update the raw snapshot'
        compareSnapshots "${TEST_ROOT}/icmp-${mode}-traffic-before.log" \
            "${TEST_ROOT}/icmp-${mode}-traffic-after.log"
        printf 'docker-tun-snapshot-control-ok: mode=%s raw=changed resources=unchanged\n' "${mode}"
        if [[ "${mode}" == filtered ]]; then
            ip netns exec padm-icmp-target nft -j list table inet icmp_target \
                >"${TEST_ROOT}/icmp-filtered-target.log"
            jq -e '[.nftables[] | .rule? // empty | .expr[] | .counter? // empty] |
              length == 1 and .[0].packets == 1' "${TEST_ROOT}/icmp-filtered-target.log" >/dev/null ||
                fail 'filtered Echo did not reach the target drop rule exactly once'
            ip netns exec padm-icmp-target nft delete table inet icmp_target
            printf 'docker-tun-icmp-filtered-ok: target-drop=1 echo-replies=0 tcp=ok udp=ok\n'
        fi
        if [[ "${mode}" == denied ]]; then
            docker logs "${cid}" >"${TEST_ROOT}/icmp-denied-core.log" 2>&1
            grep -Eiq 'permission denied|operation not permitted' "${TEST_ROOT}/icmp-denied-core.log" ||
                fail 'denied Echo had no core permission error'
        fi
        dockerComposeRun down >"${TEST_ROOT}/icmp-${mode}-down.log" 2>&1
        [[ ! -e "${stateFile}" ]] || fail 'ICMP scenario left TUN ownership'
    done
)
[[ "$(snapshot)" == "${baseline}" ]] || fail 'ICMP scenarios did not restore the network baseline'
printf 'docker-tun-icmp-real-ok: raw=absent direct=remote filtered=no-reply denied=no-wire tcp=ok udp=ok diagnosis=read-only\n'

# SIGKILL 不等同于核心正常清理，后续 down 必须保留现场供人工核对。
dockerComposeRun up --no-deps sing-box >"${TEST_ROOT}/kill-up.log" 2>&1
cid=$(dockerTunContainer running)
docker kill --signal KILL "${cid}" >/dev/null
stateHash=$(sha256sum "${stateFile}")
killed=$(snapshot)
if dockerComposeRun down >"${TEST_ROOT}/kill-down.log" 2>&1; then
    fail 'down accepted an abnormal core exit'
fi
[[ "$(snapshot)" == "${killed}" && "$(sha256sum "${stateFile}")" == "${stateHash}" &&
    "$(docker inspect --format '{{.State.ExitCode}}' "${cid}")" == 137 ]] ||
    fail 'abnormal exit rejection changed resources, evidence or container'
printf 'docker-tun-real-ok: abnormal-exit=rejected evidence=preserved\n'
