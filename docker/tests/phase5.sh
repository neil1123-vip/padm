#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/padm-docker-phase5.XXXXXX")
RESULTS_DIR=${TEST_ROOT}/results
MANIFEST=${TEST_ROOT}/release-manifest.json
IMAGE_DIGEST=$(printf '1%.0s' {1..64})
PLATFORM_DIGEST=$(printf '2%.0s' {1..64})
COMMIT=$(printf 'a%.0s' {1..40})
CURRENT_VERSION=$(sed -n 's/^SCRIPT_VERSION="\([^"]*\)"$/\1/p' "${PROJECT_ROOT}/shell/core/version.sh")
mkdir -p "${RESULTS_DIR}"
trap 'rm -rf -- "${TEST_ROOT}"' EXIT

fail() {
    printf 'docker-phase5-regression-fail: %s\n' "$*" >&2
    exit 1
}

for tool in bash cmp git jq grep node sha256sum tar; do
    command -v "${tool}" >/dev/null 2>&1 || fail "missing tool: ${tool}"
done

RELEASE_SCRIPT=${PROJECT_ROOT}/docker/release.sh
SCHEMA_FILE=${PROJECT_ROOT}/docker/contracts/release-manifest.schema.json
BUILD_WORKFLOW=${PROJECT_ROOT}/.github/workflows/build-images.yml
CONTRACT_WORKFLOW=${PROJECT_ROOT}/.github/workflows/docker-contracts.yml
PR_WORKFLOW=${PROJECT_ROOT}/.github/workflows/docker-ci.yml
RELEASE_WORKFLOW=${PROJECT_ROOT}/.github/workflows/create_release.yml
UPSTREAM_WORKFLOW=${PROJECT_ROOT}/.github/workflows/refresh-upstreams.yml
SING_BOX_WORKFLOW=${PROJECT_ROOT}/.github/workflows/build-sing-box.yml
FAST_CASES=${PROJECT_ROOT}/shell/regression/cases/fast.sh
FAST_SUITE=${PROJECT_ROOT}/shell/regression/suites/fast.sh
for file in "${RELEASE_SCRIPT}" "${SCHEMA_FILE}" "${BUILD_WORKFLOW}" "${CONTRACT_WORKFLOW}" "${PR_WORKFLOW}" "${RELEASE_WORKFLOW}" \
    "${UPSTREAM_WORKFLOW}" "${SING_BOX_WORKFLOW}" \
    "${PROJECT_ROOT}/docker/tests/image-smoke.sh"; do
    [[ -f "${file}" && ! -L "${file}" ]] || fail "required phase 5 file is missing: ${file}"
done

# 实际执行发布工作流的装包命令，避免测试夹具完整而正式归档漏掉共享资源。
CONTROL_PACK_SCRIPT="${TEST_ROOT}/pack-control.sh"
awk '
    /^      - name: Build control bundle and release manifest$/ {step = 1; next}
    step && /^          bundleStage=/ {packing = 1}
    packing {
        sub(/^          /, ""); print
        if ($0 ~ /[|] gzip -n /) exit
    }
' "${RELEASE_WORKFLOW}" >"${CONTROL_PACK_SCRIPT}"
[[ -s "${CONTROL_PACK_SCRIPT}" ]] || fail 'release control packaging command is missing'
mkdir -p "${TEST_ROOT}/workflow-assets" "${TEST_ROOT}/workflow-control"
(
    cd -- "${PROJECT_ROOT}"
    export assets="${TEST_ROOT}/workflow-assets"
    bash -euo pipefail "${CONTROL_PACK_SCRIPT}"
) || fail 'release workflow could not package current control source'
tar -xzf "${TEST_ROOT}/workflow-assets/padm-docker-bundle.tar.gz" \
    -C "${TEST_ROOT}/workflow-control"
[[ -f "${TEST_ROOT}/workflow-control/docker/contracts/bundle.paths" ]] ||
    fail 'release workflow omitted the declarative payload paths'
bash -u -c 'source "$1/install-docker.sh"; dockerBundleSourceIsComplete "$2"' \
    bash "${PROJECT_ROOT}" "${TEST_ROOT}/workflow-control" ||
    fail 'release workflow packaged incomplete control source'

bash -n "${RELEASE_SCRIPT}" "${PROJECT_ROOT}/docker/tests/image-smoke.sh" || fail 'phase 5 shell syntax is invalid'
jq empty "${SCHEMA_FILE}" || fail 'release manifest schema is invalid JSON'
bash "${RELEASE_SCRIPT}" validate-lock | grep -qx 'release-lock-ok' || fail 'release lock validation failed'
bash "${PROJECT_ROOT}/docker/tests/refresh-upstreams.sh"
node --test "${PROJECT_ROOT}/docker/tests/dependabot-automation.cjs"
node "${PROJECT_ROOT}/docker/tests/sing-box-build.cjs"
bash "${PROJECT_ROOT}/docker/tests/preflight.sh"

INPUT_ROOT=${TEST_ROOT}/image-inputs
mkdir -p "${INPUT_ROOT}/docker/tests" "${INPUT_ROOT}/.github/workflows" "${INPUT_ROOT}/shell"
cp "${RELEASE_SCRIPT}" "${INPUT_ROOT}/docker/release.sh"
cp "${PROJECT_ROOT}/versions.lock" "${PROJECT_ROOT}/docker-bake.hcl" "${INPUT_ROOT}/"
cp -R "${PROJECT_ROOT}/docker/images" "${INPUT_ROOT}/docker/images"
cp -R "${PROJECT_ROOT}/docker/runtime" "${INPUT_ROOT}/docker/runtime"
cp "${BUILD_WORKFLOW}" "${INPUT_ROOT}/.github/workflows/build-images.yml"
cp "${PROJECT_ROOT}/docker/tests/image-smoke.sh" "${INPUT_ROOT}/docker/tests/image-smoke.sh"
git -C "${INPUT_ROOT}" init -q
git -C "${INPUT_ROOT}" config core.autocrlf false
git -C "${INPUT_ROOT}" config user.name 'padm phase5'
git -C "${INPUT_ROOT}" config user.email 'padm-phase5@example.invalid'
input_commit() {
    git -C "${INPUT_ROOT}" add --all
    git -C "${INPUT_ROOT}" -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm fixture
    git -C "${INPUT_ROOT}" rev-parse HEAD
}
IMAGE_PLAN_SCRIPT=${TEST_ROOT}/image-plan.sh
awk '
    /^      - name: Resolve changed image inputs$/ {step = 1; next}
    step && /^        run: \|$/ {code = 1; next}
    code {
        if ($0 !~ /^          / && $0 !~ /^[[:space:]]*$/) exit
        sub(/^          /, ""); print
    }
' "${BUILD_WORKFLOW}" >"${IMAGE_PLAN_SCRIPT}"
grep -q '^baseline=' "${IMAGE_PLAN_SCRIPT}" || fail 'image input plan is missing'
assert_pr_image_plan() (
    local base=$1 affected=$2 names expected required
    local planRoot=${TEST_ROOT}/image-plan
    mkdir -p "${planRoot}"
    : >"${planRoot}/output"
    : >"${planRoot}/summary"
    : >"${planRoot}/remote-calls"
    # PR 筛选不能下载发布清单或调用验签工具。
    gh() { printf 'gh\n' >>"${planRoot}/remote-calls"; return 99; }
    cosign() { printf 'cosign\n' >>"${planRoot}/remote-calls"; return 99; }
    export -f gh cosign
    export planRoot
    cd "${INPUT_ROOT}"
    PADM_PUSH=false PADM_BASE_REF="${base}" PADM_REGISTRY=ghcr.io/example \
        RUNNER_TEMP="${planRoot}" GITHUB_OUTPUT="${planRoot}/output" \
        GITHUB_STEP_SUMMARY="${planRoot}/summary" bash "${IMAGE_PLAN_SCRIPT}"
    names=$(sed -n 's/^build_images=//p' "${planRoot}/output" |
        jq -ce 'select(all(.[]; (.targets | length) == 1)) | map(.targets[]) | sort')
    case "${affected}" in
    all) expected='["net","nginx","ops","sing-box","xray"]' ;;
    none) expected='[]' ;;
    *) expected=$(jq -nc --arg name "${affected}" '[$name]') ;;
    esac
    [[ "${names}" == "${expected}" ]] || fail "PR image plan ${affected}: ${names}"
    required=true
    [[ "${affected}" != none ]] || required=false
    grep -qx "build_required=${required}" "${planRoot}/output" || fail 'wrong PR image build gate'
    [[ ! -s "${planRoot}/remote-calls" ]] || fail 'PR image plan accessed release signatures'
)
assert_image_impact() {
    local base=$1 head=$2 affected=$3 image actual expected
    for image in xray sing-box nginx ops net; do
        expected=unchanged
        if [[ "${affected}" == all || "${affected}" == "${image}" ]]; then
            expected=changed
        fi
        if bash "${INPUT_ROOT}/docker/release.sh" image-inputs-unchanged "${base}" "${head}" "${image}"; then
            actual=unchanged
        else
            actual=changed
        fi
        [[ "${actual}" == "${expected}" ]] || fail "${affected} input reported ${image} as ${actual}"
    done
    assert_pr_image_plan "${base}" "${4:-${affected}}"
}
inputBase=$(input_commit)
# 无可复用基线时验证完整发布矩阵，每组的锁定参数用实际 Bake 解析。
(
    cd "${INPUT_ROOT}"
    gh() { return 1; }
    export -f gh
    export RUNNER_TEMP="${TEST_ROOT}/batches" GITHUB_REPOSITORY=example/padm PADM_REGISTRY=ghcr.io/example
    mkdir -p "${RUNNER_TEMP}"
    PADM_PUSH=true GITHUB_OUTPUT="${RUNNER_TEMP}/plan" GITHUB_STEP_SUMMARY="${RUNNER_TEMP}/summary" \
        bash "${IMAGE_PLAN_SCRIPT}"
    groups=$(sed -n 's/^build_images=//p' "${RUNNER_TEMP}/plan")
    jq -e 'length == 2 and all(.[]; (.targets | length) <= 3) and
        (map(.targets[]) | sort) == ["net","nginx","ops","sing-box","xray"]' <<<"${groups}" >/dev/null ||
        fail '完整重建的镜像分组存在遗漏或重复'
    awk '
        /^      - name: Export locked build inputs$/ {step = 1; next}
        step && /^        run: \|$/ {code = 1; next}
        code && /^          / {sub(/^          /, ""); print; next}
        code && NF {exit}
    ' "${BUILD_WORKFLOW}" >"${RUNNER_TEMP}/overrides.sh"
    export GITHUB_ENV="${RUNNER_TEMP}/env" GITHUB_OUTPUT="${RUNNER_TEMP}/overrides" REGISTRY=${PADM_REGISTRY}
    while read -r targets; do
        : >"${GITHUB_OUTPUT}"
        PADM_TARGETS="${targets}" ARCH=arm64 PUSH=true bash "${RUNNER_TEMP}/overrides.sh"
        read -ra batch <<<"${targets}"
        flags=()
        while read -r override; do flags+=(--set "${override}"); done < <(sed '1d;$d' "${GITHUB_OUTPUT}")
        set -a
        # shellcheck source=/dev/null
        source "${GITHUB_ENV}"
        set +a
        docker buildx bake --print --set '*.platform=linux/arm64' "${flags[@]}" "${batch[@]}" |
            jq -e --arg targets "${targets}" --arg registry "${REGISTRY}" '
                (.target | keys) == ($targets | split(" ") | sort) and
                all(.target | to_entries[]; .key as $name |
                    .value.tags == [($registry + "/padm-" + $name)] and .value.platforms == ["linux/arm64"] and
                    (.value["cache-to"][0].scope == ("padm-" + $name + "-arm64")))' >/dev/null ||
            fail "分组构建参数错误：${targets}"
    done < <(jq -r '.[].targets | join(" ")' <<<"${groups}")
)

# 同批第一个冒烟失败时仍须等其它镜像结束，失败镜像不能留下通过证据。
(
    cd "${INPUT_ROOT}"
    export RUNNER_TEMP="${TEST_ROOT}/smoke" PADM_REGISTRY=ghcr.io/example PADM_RELEASE_VERSION=dev
    export PADM_PLATFORM_NAME=arm64 PADM_PLATFORM=linux/arm64 PADM_PUSH=true PADM_TARGETS='xray net'
    export IMAGE_DIGEST PLATFORM_DIGEST
    BUILD_METADATA=$(jq -cn --arg d "sha256:${IMAGE_DIGEST}" '{xray:{"containerimage.digest":$d},net:{"containerimage.digest":$d}}')
    export BUILD_METADATA
    docker() {
        case "$1" in
        pull) [[ "$4" == "${PADM_REGISTRY}/padm-"*@"sha256:${IMAGE_DIGEST}" ]] ;;
        run) [[ "$4" == "${PADM_REGISTRY}/padm-net@sha256:${IMAGE_DIGEST}" ]] || return 7 ;;
        buildx) printf '{"manifests":[{"platform":{"os":"linux","architecture":"arm64"},"digest":"sha256:%s"}]}\n' "${PLATFORM_DIGEST}" ;;
        *) return 8 ;;
        esac
    }
    export -f docker
    awk '
        /^      - name: Test the exact image$/ {step = 1; next}
        step && /^        run: \|$/ {code = 1; next}
        code && /^          / {sub(/^          /, ""); print; next}
        code && NF {exit}
    ' "${BUILD_WORKFLOW}" >"${TEST_ROOT}/smoke.sh"
    status=0
    bash "${TEST_ROOT}/smoke.sh" || status=$?
    [[ "${status}" == 7 && ! -e "${RUNNER_TEMP}/tested/xray-arm64.json" ]] &&
        jq -e --arg p "sha256:${PLATFORM_DIGEST}" '.platform_digest == $p' "${RUNNER_TEMP}/tested/net-arm64.json" >/dev/null ||
        fail '同批冒烟未正确传播失败或收集平台证据'
)
sed 's/^PADM_LOCK_VERSION=.*/PADM_LOCK_VERSION=99.0.0/' "${INPUT_ROOT}/versions.lock" >"${INPUT_ROOT}/lock.next"
mv "${INPUT_ROOT}/lock.next" "${INPUT_ROOT}/versions.lock"
printf ':\n' >"${INPUT_ROOT}/shell/control.sh"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" none
inputBase=${inputHead}
printf '\n# 补充运行验证\n' >>"${INPUT_ROOT}/docker/tests/image-smoke.sh"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" none all

# 按实际 Bake 参数覆盖独立依赖与共享基础镜像，避免遗漏必须重建的镜像。
for dependency in xray:PADM_LOCK_XRAY_AMD64_SHA256 sing-box:PADM_LOCK_SING_BOX_AMD64_SHA256 \
    nginx:PADM_LOCK_NGINX_BASE ops:PADM_LOCK_ACME_SH_SHA256 ops:PADM_LOCK_PYTHON_BASE \
    all:PADM_LOCK_DISTROLESS_STATIC_BASE; do
    inputBase=${inputHead}
    inputKey=${dependency#*:}
    awk -v key="${inputKey}" 'index($0, key "=") == 1 {$0 = key "=changed"} {print}' \
        "${INPUT_ROOT}/versions.lock" >"${INPUT_ROOT}/lock.next"
    mv "${INPUT_ROOT}/lock.next" "${INPUT_ROOT}/versions.lock"
    inputHead=$(input_commit)
    assert_image_impact "${inputBase}" "${inputHead}" "${dependency%%:*}"
done
inputBase=${inputHead}
printf '\n# 订阅容器变更\n' >>"${INPUT_ROOT}/docker/images/ops/control_server.py"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" ops

inputBase=${inputHead}
printf '\n# 网络工具变更\n' >>"${INPUT_ROOT}/docker/images/net/Dockerfile"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" net
inputBase=${inputHead}
sed 's/^PADM_LOCK_DEBIAN_SNAPSHOT=.*/PADM_LOCK_DEBIAN_SNAPSHOT=changed/' \
    "${INPUT_ROOT}/versions.lock" >"${INPUT_ROOT}/lock.next"
mv "${INPUT_ROOT}/lock.next" "${INPUT_ROOT}/versions.lock"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" all
inputBase=${inputHead}
printf '\n# 共享运行时变更\n' >>"${INPUT_ROOT}/docker/runtime/export-runtime.py"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" all
inputBase=${inputHead}
printf '\nPADM_LOCK_FUTURE_DEPENDENCY=1\n' >>"${INPUT_ROOT}/versions.lock"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" all
inputBase=${inputHead}
printf '\n# 构建输入变更\n' >>"${INPUT_ROOT}/.github/workflows/build-images.yml"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" all
inputBase=${inputHead}
cp "${PROJECT_ROOT}/.github/workflows/actions.lock" "${INPUT_ROOT}/.github/workflows/actions.lock"
inputHead=$(input_commit)
assert_image_impact "${inputBase}" "${inputHead}" all

# 无法证明祖先关系时，不能根据相同文件内容认定已有镜像可复用。
if bash "${INPUT_ROOT}/docker/release.sh" image-inputs-unchanged missing-ref "${inputHead}" xray ||
    bash "${INPUT_ROOT}/docker/release.sh" image-inputs-unchanged "${inputHead}" "${inputBase}" xray; then
    fail 'image reuse accepted an unknown or non-ancestor baseline'
fi
assert_pr_image_plan '' all
assert_pr_image_plan missing-ref all
assert_pr_image_plan "${inputHead}" none
git -C "${INPUT_ROOT}" checkout -q "${inputBase}"
assert_pr_image_plan "${inputHead}" all
git -C "${INPUT_ROOT}" checkout -q "${inputHead}"

UPDATER_ROOT=${TEST_ROOT}/updater
MOCK_BIN=${TEST_ROOT}/mock-bin
mkdir -p "${UPDATER_ROOT}/docker" "${UPDATER_ROOT}/shell/core" "${MOCK_BIN}"
cp "${RELEASE_SCRIPT}" "${UPDATER_ROOT}/docker/release.sh"
# 模拟升级使用固定起点，避免真实锁升级后超过模拟上游；真实锁已在前面单独验证。
sed -E \
    -e 's/^PADM_LOCK_ACME_SH_VERSION=.*/PADM_LOCK_ACME_SH_VERSION=0.0.1/' \
    -e 's/^PADM_LOCK_NGINX_VERSION=.*/PADM_LOCK_NGINX_VERSION=1.30.1/' \
    -e "s|^PADM_LOCK_NGINX_BASE=.*|PADM_LOCK_NGINX_BASE=nginx:1.30.1-trixie@sha256:${IMAGE_DIGEST}|" \
    -e 's/^PADM_LOCK_PYTHON3_VERSION=.*/PADM_LOCK_PYTHON3_VERSION=3.14.1/' \
    -e "s|^PADM_LOCK_PYTHON_BASE=.*|PADM_LOCK_PYTHON_BASE=python:3.14.1-slim-trixie@sha256:${IMAGE_DIGEST}|" \
    -e 's/^(PADM_LOCK_(XRAY|SING_BOX)_VERSION)=.*/\1=v0.0.1/' \
    -e 's/^PADM_LOCK_SING_BOX_AMD64_ASSET=.*/PADM_LOCK_SING_BOX_AMD64_ASSET=sing-box-0.0.1-linux-amd64.tar.gz/' \
    -e 's/^PADM_LOCK_SING_BOX_ARM64_ASSET=.*/PADM_LOCK_SING_BOX_ARM64_ASSET=sing-box-0.0.1-linux-arm64.tar.gz/' \
    -e 's|^PADM_LOCK_ACME_SH_URL=.*|PADM_LOCK_ACME_SH_URL=https://codeload.github.com/acmesh-official/acme.sh/tar.gz/refs/tags/0.0.1|' \
    "${PROJECT_ROOT}/versions.lock" >"${UPDATER_ROOT}/versions.lock"
cp "${UPDATER_ROOT}/versions.lock" "${UPDATER_ROOT}/versions.lock.original"
cp "${PROJECT_ROOT}/shell/core/version.sh" "${UPDATER_ROOT}/shell/core/version.sh"
for mode in normal next; do
    jq -n --arg mode "${mode}" '{schemaVersion: 2, mediaType: "application/vnd.oci.image.index.v1+json",
        annotations: {fixture: $mode}, manifests: [
          {digest: ("sha256:" + ("a" * 64)), platform: {os: "linux", architecture: "amd64"}},
          {digest: ("sha256:" + ("b" * 64)), platform: {os: "linux", architecture: "arm64"}}]}' \
        >"${TEST_ROOT}/${mode}-index.json"
done
BASE_DIGEST=$(sha256sum "${TEST_ROOT}/normal-index.json" | awk '{print $1}')
BASE_NEXT_DIGEST=$(sha256sum "${TEST_ROOT}/next-index.json" | awk '{print $1}')
export PADM_TEST_IMAGE_FIXTURES="${TEST_ROOT}"
cat >"${MOCK_BIN}/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
'api repos/SagerNet/sing-box/releases/latest')
    [[ "${PADM_TEST_LATEST_FAILURE:-}" != api ]] || exit 22
    cat "${PADM_TEST_LATEST_RELEASE}" ;;
*repos/XTLS/Xray-core/releases/latest*) printf '%s\n' '{"tag_name":"v99.1.2","draft":false,"prerelease":false}' ;;
*'repos/neil1123-vip/padm/releases?per_page=100 --paginate --slurp'*)
    if [[ "${PADM_TEST_STATS_FAILURE:-}" == no-stable ]]; then
        printf '%s\n' '[[{"tag_name":"sing-box-v9.8.7","draft":true,"prerelease":false}]]'
    else
        version=${PADM_TEST_STATS_VERSION:-9.8.7}
        jq -n --arg version "${version}" --arg base "${version%%-padm.*}" \
            --arg older "${PADM_TEST_STATS_OLDER_VERSION:-9.7.0}" '
          [[{"tag_name":"v99.0.0","draft":false,"prerelease":false},
          {"tag_name":("sing-box-v" + $older),"draft":false,"prerelease":false},
          {"tag_name":"sing-box-v99.0.0","draft":true,"prerelease":false},
          {"tag_name":"sing-box-v98.0.0","draft":false,"prerelease":true},
          {"tag_name":"sing-box-v97.0.0-alpha.1","draft":false,"prerelease":false},
          {"tag_name":"sing-box-v96.0.0-padm.0","draft":false,"prerelease":false},
          {"tag_name":"sing-box-v96.0.0-padm.01","draft":false,"prerelease":false},
          {"tag_name":"sing-box-v96.0.0-padm.1-extra","draft":false,"prerelease":false},
          {"tag_name":("sing-box-v" + $base + "-padm.99"),"draft":true,"prerelease":false},
          {"tag_name":("sing-box-v" + $base + "-padm.98"),"draft":false,"prerelease":true}],
          [{"tag_name":("sing-box-v" + $version),"draft":false,"prerelease":false}]]'
    fi ;;
*repos/neil1123-vip/padm/releases/tags/sing-box-v*|*repos/SagerNet/sing-box/releases/tags/v*)
    prefix=sing-box
    version=${PADM_TEST_STATS_VERSION:-9.8.7}
    tag=sing-box-v${version}
    [[ "$2" == "repos/neil1123-vip/padm/releases/tags/${tag}" ]] ||
        [[ "$*" == *repos/SagerNet/* ]] || exit 1
    if [[ "$*" == *repos/SagerNet/* ]]; then
        prefix=upstream
        version=${version%%-padm.*}
        tag=v${version}
        [[ "$2" == "repos/SagerNet/sing-box/releases/tags/${tag}" ]] || exit 1
    fi
    jq -n --arg tag "${tag}" --arg version "${version}" --arg prefix "${prefix}" \
        --arg failure "${PADM_TEST_STATS_FAILURE:-}" \
        --arg amd64 "$(printf '%s' "${prefix}-amd64" | sha256sum | awk '{print $1}')" \
        --arg arm64 "$(printf '%s' "${prefix}-arm64" | sha256sum | awk '{print $1}')" '
      {tag_name: $tag, draft: false, prerelease: false, assets: [
        {name: ("sing-box-" + $version + "-linux-amd64.tar.gz"), size: 100, digest: ("sha256:" + $amd64)},
        {name: ("sing-box-" + $version + "-linux-arm64.tar.gz"), size: 100, digest: ("sha256:" + $arm64)},
        {name: ("sing-box-" + $version + "-source.tar.gz"), size: 100, digest: ("sha256:" + $amd64)},
        {name: "SHA256SUMS", size: 100, digest: ("sha256:" + $amd64)}]} |
      if $failure == "missing-asset" then .assets |= map(select(.name != "SHA256SUMS"))
      elif $failure == "missing-source" then .assets |= map(select(.name | endswith("-source.tar.gz") | not))
      elif $failure == "missing-arch" then .assets |= map(select(.name | endswith("-linux-arm64.tar.gz") | not))
      elif $failure == "missing-digest" then .assets[1].digest = null
      elif $failure == "duplicate-asset" then .assets += [.assets[0]]
      elif $failure == ($prefix + "-draft") then .draft = true
      elif $failure == ($prefix + "-prerelease") then .prerelease = true
      elif $failure == "upstream-missing-digest" and $prefix == "upstream" then .assets[1].digest = null
      else . end' ;;
*repos/acmesh-official/acme.sh/releases/latest*) printf '%s\n' '{"tag_name":"v8.7.6","draft":false,"prerelease":false}' ;;
*) exit 1 ;;
esac
EOF
cat >"${MOCK_BIN}/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
output=
url=
while [[ "$#" -gt 0 ]]; do
    case "$1" in
    --output | -o) output=${2:-}; shift 2 ;;
    *) url=$1; shift ;;
    esac
done
[[ -n "${url}" ]] || exit 1
case "${url}" in
https://auth.docker.io/token\?*)
    [[ "${PADM_TEST_STATS_FAILURE:-}" != image-auth ]] || { printf '{}\n'; exit; }
    printf '{"token":"fixture-token"}\n'
    ;;
https://hub.docker.com/v2/repositories/library/python/tags*|https://hub.docker.com/v2/repositories/library/nginx/tags*)
    [[ "${PADM_TEST_STATS_FAILURE:-}" != tags-api ]] || exit 22
    if [[ "${url}" == *library/python/* ]]; then version=3.14.7; suffix=slim-trixie
    else version=1.30.5; suffix=trixie; fi
    if [[ "${PADM_TEST_BASE_MODE:-normal}" == next ]]; then
        if [[ "${suffix}" == trixie ]]; then version=1.30.6; else version=3.14.8; fi
    elif [[ "${PADM_TEST_BASE_MODE:-normal}" == downgrade ]]; then
        if [[ "${suffix}" == trixie ]]; then version=1.30.1; else version=3.14.1; fi
    fi
    jq -n --arg tag "${version}-${suffix}" '{results: [{name: $tag}, {name: "99.0.0-rc1-trixie"}]}'
    ;;
*/manifests/*)
    [[ "${PADM_TEST_STATS_FAILURE:-}" != image-api ]] || exit 22
    mode=${PADM_TEST_BASE_MODE:-normal}
    [[ "${mode}" != downgrade ]] || mode=normal
    cp "${PADM_TEST_IMAGE_FIXTURES}/${mode}-index.json" "${output}"
    case "${PADM_TEST_STATS_FAILURE:-}" in
    image-index) printf '{}\n' >"${output}" ;;
    image-arch)
        jq '.manifests |= map(select(.platform.architecture != "arm64"))' "${output}" >"${output}.next"
        mv "${output}.next" "${output}" ;;
    esac
    ;;
https://snapshot.debian.org/archive/*/InRelease)
    [[ "${PADM_TEST_STATS_FAILURE:-}" != snapshot-api ]] || exit 22
    suite=${url%/InRelease}
    suite=${suite##*/}
    {
        printf '%s\n' '-----BEGIN PGP SIGNED MESSAGE-----' 'Hash: SHA256' ''
        printf 'Codename: %s\nArchitectures: amd64 arm64\n' "${suite}"
        printf '%s\n' '-----BEGIN PGP SIGNATURE-----' fixture '-----END PGP SIGNATURE-----'
    } >"${output}"
    [[ "${PADM_TEST_STATS_FAILURE:-}" != snapshot-invalid ]] ||
        sed -i 's/Codename:.*/Codename: bookworm/' "${output}"
    ;;
*Xray-linux-64.zip) printf '%s' xray-amd64 >"${output}" ;;
*Xray-linux-arm64-v8a.zip) printf '%s' xray-arm64 >"${output}" ;;
https://github.com/neil1123-vip/padm/releases/download/sing-box-v*/sing-box-*-linux-*.tar.gz)
    version=${PADM_TEST_STATS_VERSION:-9.8.7}
    arch=${url##*-linux-}
    arch=${arch%.tar.gz}
    [[ "${arch}" == amd64 || "${arch}" == arm64 ]] || exit 1
    [[ "${url}" == "https://github.com/neil1123-vip/padm/releases/download/sing-box-v${version}/sing-box-${version}-linux-${arch}.tar.gz" ]] ||
        exit 1
    if [[ "${arch}" == arm64 && "${PADM_TEST_STATS_FAILURE:-}" == download ]]; then exit 22; fi
    printf '%s' "sing-box-${arch}" >"${output}"
    if [[ "${arch}" == arm64 && "${PADM_TEST_STATS_FAILURE:-}" == checksum ]]; then
        printf '%s' corrupt >>"${output}"
    fi ;;
*acmesh-official/acme.sh/tar.gz/refs/tags/v8.7.6) printf '%s' acme-sh >"${output}" ;;
*) exit 1 ;;
esac
EOF
chmod +x "${MOCK_BIN}/gh" "${MOCK_BIN}/curl"
# 执行工作流实际检测脚本，异常响应不得向后续构建传递版本。
LATEST_SCRIPT=${TEST_ROOT}/latest-sing-box.sh
awk '
    /^        id: resolve$/ {step = 1; next}
    step && /^        run: \|$/ {code = 1; next}
    code {
        if ($0 !~ /^          / && $0 !~ /^[[:space:]]*$/) exit
        sub(/^          /, ""); print
    }
' "${UPSTREAM_WORKFLOW}" >"${LATEST_SCRIPT}"
[[ -s "${LATEST_SCRIPT}" ]] || fail 'upstream sing-box detection script is missing'
for scenario in stable draft prerelease alpha invalid empty api; do
    jq -n --arg scenario "${scenario}" '
        {tag_name: "v1.14.1", draft: false, prerelease: false} |
        if $scenario == "draft" then .draft = true
        elif $scenario == "prerelease" then .prerelease = true
        elif $scenario == "alpha" then .tag_name = "v1.15.0-alpha.1"
        elif $scenario == "invalid" then .tag_name = "v1.14.1/invalid"
        elif $scenario == "empty" then .tag_name = ""
        else . end
    ' >"${TEST_ROOT}/latest-sing-box.json"
    : >"${TEST_ROOT}/latest-output"
    actual=success
    PATH="${MOCK_BIN}:${PATH}" PADM_TEST_LATEST_RELEASE="${TEST_ROOT}/latest-sing-box.json" \
        PADM_TEST_LATEST_FAILURE="${scenario}" GITHUB_OUTPUT="${TEST_ROOT}/latest-output" \
        bash "${LATEST_SCRIPT}" >"${TEST_ROOT}/latest.log" 2>&1 || actual=failure
    if [[ "${scenario}" == stable ]]; then
        [[ "${actual}" == success && "$(cat "${TEST_ROOT}/latest-output")" == version=v1.14.1 ]] ||
            { cat "${TEST_ROOT}/latest.log"; fail 'stable upstream sing-box was not selected'; }
    else
        [[ "${actual}" == failure && ! -s "${TEST_ROOT}/latest-output" ]] ||
            fail "upstream sing-box detection accepted ${scenario}"
    fi
done

PATH="${MOCK_BIN}:${PATH}" \
    bash "${UPDATER_ROOT}/docker/release.sh" refresh-upstreams >/dev/null ||
    fail 'upstream lock refresh failed'
(
    set -a
    # shellcheck disable=SC1091
    . "${UPDATER_ROOT}/versions.lock"
    set +a
    [[ "${PADM_LOCK_XRAY_VERSION}" == v99.1.2 ]]
    [[ "${PADM_LOCK_XRAY_AMD64_SHA256}" == "$(printf '%s' xray-amd64 | sha256sum | awk '{print $1}')" ]]
    [[ "${PADM_LOCK_XRAY_ARM64_SHA256}" == "$(printf '%s' xray-arm64 | sha256sum | awk '{print $1}')" ]]
    [[ "${PADM_LOCK_SING_BOX_VERSION}" == v9.8.7 ]]
    [[ "${PADM_LOCK_SING_BOX_AMD64_ASSET}" == sing-box-9.8.7-linux-amd64.tar.gz ]]
    [[ "${PADM_LOCK_SING_BOX_ARM64_ASSET}" == sing-box-9.8.7-linux-arm64.tar.gz ]]
    [[ "${PADM_LOCK_SING_BOX_AMD64_SHA256}" == "$(printf '%s' sing-box-amd64 | sha256sum | awk '{print $1}')" ]]
    [[ "${PADM_LOCK_SING_BOX_ARM64_SHA256}" == "$(printf '%s' sing-box-arm64 | sha256sum | awk '{print $1}')" ]]
    [[ "${PADM_LOCK_SING_BOX_AMD64_UPSTREAM_SHA256}" == "$(printf '%s' upstream-amd64 | sha256sum | awk '{print $1}')" ]]
    [[ "${PADM_LOCK_SING_BOX_ARM64_UPSTREAM_SHA256}" == "$(printf '%s' upstream-arm64 | sha256sum | awk '{print $1}')" ]]
    [[ "${PADM_LOCK_ACME_SH_VERSION}" == 8.7.6 ]]
    [[ "${PADM_LOCK_ACME_SH_URL}" == */refs/tags/v8.7.6 ]]
    [[ "${PADM_LOCK_DEBIAN_BASE}" == "debian:trixie-slim@sha256:${BASE_DIGEST}" ]]
    [[ "${PADM_LOCK_DISTROLESS_STATIC_BASE}" == "gcr.io/distroless/static-debian13@sha256:${BASE_DIGEST}" ]]
    [[ "${PADM_LOCK_DEBIAN_SNAPSHOT}" == "$(date -u -d yesterday +%Y%m%dT000000Z)" ]]
    [[ "${PADM_LOCK_NGINX_VERSION}" == 1.30.5 ]]
    [[ "${PADM_LOCK_NGINX_BASE}" == "nginx:1.30.5-trixie@sha256:${BASE_DIGEST}" ]]
    [[ "${PADM_LOCK_PYTHON3_VERSION}" == 3.14.7 ]]
    [[ "${PADM_LOCK_PYTHON_BASE}" == "python:3.14.7-slim-trixie@sha256:${BASE_DIGEST}" ]]
) || fail 'upstream lock refresh produced wrong values'
cp "${UPDATER_ROOT}/versions.lock" "${UPDATER_ROOT}/versions.lock.once"
PATH="${MOCK_BIN}:${PATH}" \
    bash "${UPDATER_ROOT}/docker/release.sh" refresh-upstreams >/dev/null ||
    fail 'idempotent upstream lock refresh failed'
cmp -s "${UPDATER_ROOT}/versions.lock.once" "${UPDATER_ROOT}/versions.lock" ||
    fail 'current upstream lock was rewritten'

grep -E '^PADM_LOCK_(XRAY|SING_BOX|ACME_SH)_' "${UPDATER_ROOT}/versions.lock" \
    >"${TEST_ROOT}/core-lock.before"
PATH="${MOCK_BIN}:${PATH}" PADM_TEST_BASE_MODE=next \
    bash "${UPDATER_ROOT}/docker/release.sh" refresh-upstreams >/dev/null ||
    fail 'base-only upstream refresh failed'
grep -E '^PADM_LOCK_(XRAY|SING_BOX|ACME_SH)_' "${UPDATER_ROOT}/versions.lock" \
    >"${TEST_ROOT}/core-lock.after"
cmp -s "${TEST_ROOT}/core-lock.before" "${TEST_ROOT}/core-lock.after" ||
    fail 'base-only refresh changed core locks'
(
    set -a
    # shellcheck disable=SC1091
    . "${UPDATER_ROOT}/versions.lock"
    set +a
    [[ "${PADM_LOCK_DEBIAN_BASE}" == "debian:trixie-slim@sha256:${BASE_NEXT_DIGEST}" ]]
    [[ "${PADM_LOCK_DISTROLESS_STATIC_BASE}" == "gcr.io/distroless/static-debian13@sha256:${BASE_NEXT_DIGEST}" ]]
    [[ "${PADM_LOCK_NGINX_VERSION}" == 1.30.6 ]]
    [[ "${PADM_LOCK_NGINX_BASE}" == "nginx:1.30.6-trixie@sha256:${BASE_NEXT_DIGEST}" ]]
    [[ "${PADM_LOCK_PYTHON3_VERSION}" == 3.14.8 ]]
    [[ "${PADM_LOCK_PYTHON_BASE}" == "python:3.14.8-slim-trixie@sha256:${BASE_NEXT_DIGEST}" ]]
) || fail 'base-only refresh produced wrong values'

# 固定模拟起点后，官方镜像版本降级仍必须拒绝且保留原锁。
cp "${UPDATER_ROOT}/versions.lock" "${UPDATER_ROOT}/versions.lock.newer"
if PATH="${MOCK_BIN}:${PATH}" PADM_TEST_BASE_MODE=downgrade \
    bash "${UPDATER_ROOT}/docker/release.sh" refresh-upstreams >"${TEST_ROOT}/downgrade.log" 2>&1; then
    fail 'upstream refresh accepted a base image downgrade'
fi
grep -Fq 'official nginx patch tag is older than lock' \
    "${TEST_ROOT}/downgrade.log" || fail 'upstream refresh did not reach the base version downgrade guard'
cmp -s "${UPDATER_ROOT}/versions.lock.newer" "${UPDATER_ROOT}/versions.lock" ||
    fail 'upstream refresh changed the lock after a base image downgrade'

# 同一上游的稳定修订按数字递增，新上游仍高于旧上游的任意修订。
refresh_stats_version() {
    PATH="${MOCK_BIN}:${PATH}" \
        PADM_TEST_STATS_VERSION="$1" PADM_TEST_STATS_OLDER_VERSION="${2:-9.7.0}" \
        bash "${UPDATER_ROOT}/docker/release.sh" refresh-upstreams
}
cp "${UPDATER_ROOT}/versions.lock.once" "${UPDATER_ROOT}/versions.lock"
previousStatsVersion=9.8.7
for statsVersion in 9.8.7-padm.1 9.8.7-padm.2 9.8.7-padm.10 9.8.8; do
    refresh_stats_version "${statsVersion}" "${previousStatsVersion}" >"${TEST_ROOT}/stats-revision.log" 2>&1 ||
        { cat "${TEST_ROOT}/stats-revision.log"; fail "stats revision ${statsVersion} refresh failed"; }
    (
        # shellcheck disable=SC1091
        . "${UPDATER_ROOT}/versions.lock"
        [[ "${PADM_LOCK_SING_BOX_VERSION}" == "v${statsVersion}" &&
            "${PADM_LOCK_SING_BOX_AMD64_ASSET}" == "sing-box-${statsVersion}-linux-amd64.tar.gz" &&
            "${PADM_LOCK_SING_BOX_ARM64_ASSET}" == "sing-box-${statsVersion}-linux-arm64.tar.gz" &&
            "${PADM_LOCK_SING_BOX_AMD64_SHA256}" == "$(printf '%s' sing-box-amd64 | sha256sum | awk '{print $1}')" &&
            "${PADM_LOCK_SING_BOX_ARM64_SHA256}" == "$(printf '%s' sing-box-arm64 | sha256sum | awk '{print $1}')" &&
            "${PADM_LOCK_SING_BOX_AMD64_UPSTREAM_SHA256}" == "$(printf '%s' upstream-amd64 | sha256sum | awk '{print $1}')" &&
            "${PADM_LOCK_SING_BOX_ARM64_UPSTREAM_SHA256}" == "$(printf '%s' upstream-arm64 | sha256sum | awk '{print $1}')" ]]
    ) || fail "stats revision ${statsVersion} lock identity drifted"
    cp "${UPDATER_ROOT}/versions.lock" "${UPDATER_ROOT}/versions.lock.revision"
    refresh_stats_version "${statsVersion}" "${previousStatsVersion}" >"${TEST_ROOT}/stats-revision.log" 2>&1 ||
        fail "stats revision ${statsVersion} idempotent refresh failed"
    grep -Fxq 'upstream-lock-current' "${TEST_ROOT}/stats-revision.log" ||
        fail "stats revision ${statsVersion} was not current"
    cmp -s "${UPDATER_ROOT}/versions.lock.revision" "${UPDATER_ROOT}/versions.lock" ||
        fail "stats revision ${statsVersion} current lock was rewritten"
    if refresh_stats_version "${previousStatsVersion}" >"${TEST_ROOT}/stats-downgrade.log" 2>&1; then
        fail "stats revision ${statsVersion} accepted downgrade to ${previousStatsVersion}"
    fi
    grep -Fq "sing-box latest release v${previousStatsVersion} is older than lock v${statsVersion}" \
        "${TEST_ROOT}/stats-downgrade.log" || fail 'stats revision downgrade guard was not reached'
    cmp -s "${UPDATER_ROOT}/versions.lock.revision" "${UPDATER_ROOT}/versions.lock" ||
        fail "stats revision ${statsVersion} downgrade changed the lock"
    previousStatsVersion=${statsVersion}
done

for invalidVersion in 9.8.7-padm.0 9.8.7-padm.01 9.8.7-padm1 9.8.7-padm.1-extra 9.8.7-alpha.1; do
    sed -E \
        -e "s/^PADM_LOCK_SING_BOX_VERSION=.*/PADM_LOCK_SING_BOX_VERSION=v${invalidVersion}/" \
        -e "s/^PADM_LOCK_SING_BOX_AMD64_ASSET=.*/PADM_LOCK_SING_BOX_AMD64_ASSET=sing-box-${invalidVersion}-linux-amd64.tar.gz/" \
        -e "s/^PADM_LOCK_SING_BOX_ARM64_ASSET=.*/PADM_LOCK_SING_BOX_ARM64_ASSET=sing-box-${invalidVersion}-linux-arm64.tar.gz/" \
        "${UPDATER_ROOT}/versions.lock.once" >"${UPDATER_ROOT}/versions.lock"
    if bash "${UPDATER_ROOT}/docker/release.sh" validate-lock >"${TEST_ROOT}/invalid-stats-version.log" 2>&1; then
        fail "stats lock accepted invalid version ${invalidVersion}"
    fi
    grep -Fq 'invalid sing-box version' "${TEST_ROOT}/invalid-stats-version.log" ||
        fail "stats lock rejected ${invalidVersion} for the wrong reason"
done

# 发布不完整或下载失败时，任何核心的锁值都必须保持原样。
for failure in no-stable missing-asset missing-source missing-arch missing-digest duplicate-asset download checksum \
    sing-box-draft sing-box-prerelease upstream-draft upstream-prerelease upstream-missing-digest \
    tags-api image-auth image-api image-index image-arch snapshot-api snapshot-invalid; do
    cp "${UPDATER_ROOT}/versions.lock.original" "${UPDATER_ROOT}/versions.lock"
    if PATH="${MOCK_BIN}:${PATH}" \
        PADM_TEST_STATS_VERSION=9.8.7-padm.1 \
        PADM_TEST_STATS_FAILURE="${failure}" \
        bash "${UPDATER_ROOT}/docker/release.sh" refresh-upstreams >"${TEST_ROOT}/refresh-failure.log" 2>&1; then
        fail "upstream refresh accepted ${failure}"
    fi
    cmp -s "${UPDATER_ROOT}/versions.lock.original" "${UPDATER_ROOT}/versions.lock" ||
        fail "upstream refresh changed the lock after ${failure}"
done

for name in xray sing-box nginx ops net; do
    jq -n --arg name "${name}" --arg digest "sha256:${IMAGE_DIGEST}" \
        --arg platform "sha256:${PLATFORM_DIGEST}" \
        --arg reference "ghcr.io/neil1123-vip/padm-${name}:${CURRENT_VERSION}@sha256:${IMAGE_DIGEST}" \
        '{name: $name, reference: $reference, index_digest: $digest,
          platforms: {"linux/amd64": $platform, "linux/arm64": $platform}}' \
        >"${RESULTS_DIR}/${name}.json"
done

generate_manifest() {
    bash "${RELEASE_SCRIPT}" manifest \
        --version "${CURRENT_VERSION}" \
        --commit "${COMMIT}" \
        --created-at 2026-08-18T00:00:00Z \
        --registry ghcr.io/neil1123-vip \
        --bundle-url "https://github.com/neil1123-vip/padm/releases/download/v${CURRENT_VERSION}/padm-docker-bundle.tar.gz" \
        --bundle-sha256 "${IMAGE_DIGEST}" \
        --results-dir "${RESULTS_DIR}" \
        --output "${MANIFEST}"
}
generate_manifest || fail 'manifest generation failed'
mv "${RESULTS_DIR}/net.json" "${TEST_ROOT}/net.original.json"
if generate_manifest >"${TEST_ROOT}/manifest-error.log" 2>&1; then
    fail 'manifest accepted missing image evidence'
fi
mv "${TEST_ROOT}/net.original.json" "${RESULTS_DIR}/net.json"
bash "${RELEASE_SCRIPT}" validate-manifest "${MANIFEST}" | grep -qx 'release-manifest-ok' ||
    fail 'generated manifest does not validate'
jq -e --arg version "${CURRENT_VERSION}" '
  .schema_version == 1 and .release.version == $version and
  (.images | keys | sort) == ["net", "nginx", "ops", "sing-box", "xray"] and
  (.upstream | keys | sort) == ["acme_sh", "alpine", "nginx", "sing_box", "xray"] and
  .upstream.alpine == "none" and
  .compatibility.architectures == ["amd64", "arm64"] and
  (.compatibility.profiles | index("nginx-stream") != null) and
  .migrations == []
' "${MANIFEST}" >/dev/null || fail 'generated manifest fields are wrong'
# 验证器保持迁移前 HEAD 原样，直接验证现有客户端可读取新的 none 清单。
bash -c 'source "$1"; dockerManifestValidate "$2"' bash "${PROJECT_ROOT}/docker/lib/manifest.sh" "${MANIFEST}" ||
    fail 'historical runtime rejected the distroless upgrade manifest'
jq '.upstream.alpine = "3.24.4"' "${MANIFEST}" >"${MANIFEST}.legacy"
bash "${RELEASE_SCRIPT}" validate-manifest "${MANIFEST}.legacy" >/dev/null &&
    bash -c 'source "$1"; dockerManifestValidate "$2"' bash "${PROJECT_ROOT}/docker/lib/manifest.sh" "${MANIFEST}.legacy" ||
    fail 'historical Alpine manifest no longer supports rollback'
for upstream in '.upstream.debian = "trixie"' 'del(.upstream.alpine)' '.upstream.unexpected = "value"'; do
    jq "${upstream}" "${MANIFEST}" >"${MANIFEST}.bad"
    if bash "${RELEASE_SCRIPT}" validate-manifest "${MANIFEST}.bad" >/dev/null 2>&1 ||
        bash -c 'source "$1"; dockerManifestValidate "$2"' bash "${PROJECT_ROOT}/docker/lib/manifest.sh" "${MANIFEST}.bad" >/dev/null 2>&1; then
        fail 'manifest validator accepted incomplete or unknown upstream fields'
    fi
done

cp "${RESULTS_DIR}/xray.json" "${TEST_ROOT}/xray.original.json"
reusedReference="ghcr.io/neil1123-vip/padm-xray:0.0.1@sha256:${IMAGE_DIGEST}"
jq --arg reference "${reusedReference}" '.reference = $reference' \
    "${TEST_ROOT}/xray.original.json" >"${RESULTS_DIR}/xray.json"
generate_manifest || fail 'manifest rejected a reused image version'
jq -e --arg version "${CURRENT_VERSION}" --arg reference "${reusedReference}" \
    '.release.version == $version and .images.xray.reference == $reference' "${MANIFEST}" >/dev/null ||
    fail 'manifest changed the reused image reference'

for invalidReference in \
    "ghcr.io/other/padm-xray:0.0.1@sha256:${IMAGE_DIGEST}" \
    "ghcr.io/neil1123-vip/padm-sing-box:0.0.1@sha256:${IMAGE_DIGEST}" \
    "ghcr.io/neil1123-vip/padm-xray:latest@sha256:${IMAGE_DIGEST}" \
    "ghcr.io/neil1123-vip/padm-xray:0.0.1@sha256:${PLATFORM_DIGEST}"; do
    jq --arg reference "${invalidReference}" '.reference = $reference' \
        "${TEST_ROOT}/xray.original.json" >"${RESULTS_DIR}/xray.json"
    if generate_manifest >"${TEST_ROOT}/manifest-error.log" 2>&1; then
        fail "manifest accepted an invalid image reference: ${invalidReference}"
    fi
done
cp "${TEST_ROOT}/xray.original.json" "${RESULTS_DIR}/xray.json"
jq --arg digest "sha256:${PLATFORM_DIGEST}" '.images.xray.index_digest = $digest' \
    "${MANIFEST}" >"${MANIFEST}.bad"
if bash "${RELEASE_SCRIPT}" validate-manifest "${MANIFEST}.bad" >/dev/null 2>&1; then
    fail 'manifest validator accepted an inconsistent image digest'
fi

jq '.unexpected = true' "${MANIFEST}" >"${MANIFEST}.bad"
if bash "${RELEASE_SCRIPT}" validate-manifest "${MANIFEST}.bad" >/dev/null 2>&1; then
    fail 'manifest validator accepted an unknown field'
fi

# 同一发布任务并行处理重建和复用镜像，任一路失败都必须阻断清单生成。
(
    export PADM_RELEASE_VERSION=3.8.0 PADM_REGISTRY=ghcr.io/example
    export PADM_COSIGN_IDENTITY_REGEX=example PADM_COSIGN_OIDC_ISSUER=https://example.invalid
    export index="sha256:${IMAGE_DIGEST}" platform="sha256:${PLATFORM_DIGEST}"
    docker() {
        case "$1 $2 $3" in
        'buildx imagetools create')
            [[ "$4" == --tag && "$6" == --metadata-file && "$8" == *@${index} && "$9" == *@${index} ]] || return 8
            jq -n --arg digest "${index}" '{"containerimage.descriptor":{digest:$digest}}' >"$7" ;;
        'buildx imagetools inspect')
            [[ "$4" == *@${index} && "$5" == --raw ]] || return 9
            jq -n --arg digest "${platform}" '{manifests:[
                {platform:{os:"linux",architecture:"amd64"},digest:$digest},
                {platform:{os:"linux",architecture:"arm64"},digest:$digest},
                {annotations:{"vnd.docker.reference.type":"attestation-manifest","vnd.docker.reference.digest":$digest}}]}' ;;
        *) return 10 ;;
        esac
    }
    cosign() {
        printf '%s\n' "$1" >>"${TUF_ROOT}.calls"
        [[ "${TUF_ROOT}" != */sigstore-xray || "$1" != "${scenario}" ]] || return 11
        printf '[]\n'
    }
    export -f docker cosign
    IMAGES=$(jq -cn --arg digest "${index}" '["xray","sing-box","nginx","ops","net"] |
        map({name:.,reference:(if . == "xray" then "" else "ghcr.io/example/padm-\(.):3.7.0@\($digest)" end)})')
    export IMAGES
    for scenario in mixed sign verify mismatch; do
        export scenario RUNNER_TEMP="${TEST_ROOT}/indexes-${scenario}"
        mkdir -p "${RUNNER_TEMP}/platforms"
        for arch in amd64 arm64; do
            expected=${platform}
            if [[ "${scenario}:${arch}" == mismatch:arm64 ]]; then expected=${index}; fi
            jq -n --arg digest "${index}" --arg p "${expected}" '{digest:$digest,platform_digest:$p}' \
                >"${RUNNER_TEMP}/platforms/xray-${arch}.json"
        done
        status=0
        bash "${PROJECT_ROOT}/.github/scripts/release-images.sh" >"${RUNNER_TEMP}/output" 2>&1 || status=$?
        for name in sing-box nginx ops net; do
            [[ "$(<"${RUNNER_TEMP}/sigstore-${name}.calls")" == verify && -s "${RUNNER_TEMP}/image-results/${name}.json" ]] ||
                fail "复用镜像未独立验签：${name}"
        done
        if [[ "${scenario}" == mixed ]]; then
            [[ "${status}" == 0 && "$(<"${RUNNER_TEMP}/sigstore-xray.calls")" == $'sign\nverify' &&
                -s "${RUNNER_TEMP}/image-results/xray.json" ]] || fail '混合发布缺少签名或证据'
        else
            [[ "${status}" != 0 && ! -e "${RUNNER_TEMP}/image-results/xray.json" ]] || fail "镜像发布漏报错误：${scenario}"
            [[ "${scenario}" != mismatch || ! -e "${RUNNER_TEMP}/sigstore-xray.calls" ]] || fail '平台摘要不符仍签名'
        fi
    done
)

# 执行工作流中的实际 Bash 块，模拟无标签草稿及部分上传失败后的重试。
PUBLISH_SCRIPT=${TEST_ROOT}/publish.sh
awk '
    /^      - name: Create or update GitHub Release$/ {step = 1; next}
    step && /^        run: \|$/ {code = 1; next}
    code {
        if ($0 !~ /^          / && $0 !~ /^[[:space:]]*$/) exit
        sub(/^          /, ""); print
    }
' "${RELEASE_WORKFLOW}" >"${PUBLISH_SCRIPT}"
[[ -s "${PUBLISH_SCRIPT}" ]] || fail 'release publication script is missing'
bash -n "${PUBLISH_SCRIPT}" || fail 'release publication script is invalid'
cat >"${MOCK_BIN}/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${RUNNER_TEMP}/calls"
remote=${RUNNER_TEMP}/remote.json
case "$*" in
'api repos/'*'/releases?per_page=100 --paginate --slurp')
    if [[ "${SCENARIO}" == new && ! -f "${RUNNER_TEMP}/created" ]]; then
        printf '[[]]\n'
    elif [[ "${SCENARIO}" == duplicate ]]; then
        jq '[[., (. | .id = 43)]]' "${remote}"
    else
        jq '[[.]]' "${remote}"
    fi ;;
'api --method POST repos/'*'/releases '*)
    touch "${RUNNER_TEMP}/created"
    printf '42\n' ;;
'api repos/'*'/releases/42') cat "${remote}" ;;
'api repos/'*'/git/matching-refs/tags/'*)
    if [[ "${SCENARIO}" == conflicting-tag ]]; then
        jq -n --arg ref "refs/tags/v${RELEASE_VERSION}" '[{ref: $ref, object: {type: "commit", sha: "other"}}]'
    else
        printf '[]\n'
    fi ;;
'api --method DELETE repos/'*'/releases/assets/'*)
    [[ "${SCENARIO}" != delete-failed ]] || exit 22
    jq --argjson id "${4##*/}" '.assets |= map(select(.id != $id))' "${remote}" >"${remote}.next"
    mv "${remote}.next" "${remote}" ;;
'api --method POST https://uploads.github.com/repos/'*'/releases/42/assets?name='*)
    asset=${4##*name=}
    [[ "$5" == --header && "$6" == 'Content-Type: application/octet-stream' &&
        "$7" == --input && "$8" == "${asset}" && -s "$8" ]]
    jq -e --arg name "${asset}" '[.assets[] | select(.name == $name)] | length == 0' "${remote}" >/dev/null
    if [[ "${SCENARIO}" == upload-failed && "${asset}" == release-manifest.sigstore.json &&
        ! -f "${RUNNER_TEMP}/failed-once" ]]; then
        jq --arg name "${asset}" '.assets += [{id: 8, name: $name, size: 0, state: "starter"}]' \
            "${remote}" >"${remote}.next"
        mv "${remote}.next" "${remote}"
        touch "${RUNNER_TEMP}/failed-once"
        exit 22
    fi
    [[ "${SCENARIO}" != missing-asset || "${asset}" != padm-docker-bundle.tar.gz ]] || exit 0
    digest="sha256:$(sha256sum "${asset}" | cut -d ' ' -f 1)"
    [[ "${SCENARIO}" != wrong-digest ]] || digest=sha256:wrong
    jq --arg name "${asset}" --arg digest "${digest}" --argjson size "$(wc -c <"${asset}")" '
        .assets += [{id: (([.assets[].id, 100] | max) + 1), name: $name,
                     size: $size, digest: $digest, state: "uploaded"}]
    ' "${remote}" >"${remote}.next"
    mv "${remote}.next" "${remote}" ;;
'api --method PATCH repos/'*'/releases/42 '*)
    [[ "$*" == *" -f tag_name=v${RELEASE_VERSION} "* &&
        "$*" == *" -f target_commitish=${RELEASE_SHA} "* &&
        "$*" == *' -F draft=false -F prerelease=false -f make_latest=true'* ]]
    jq --arg tag "v${RELEASE_VERSION}" --arg commit "${RELEASE_SHA}" '
        .tag_name = $tag | .target_commitish = $commit | .draft = false | .prerelease = false
    ' "${remote}" >"${remote}.next"
    mv "${remote}.next" "${remote}"
    cat "${remote}" ;;
*) printf 'unexpected gh command: %s\n' "$*" >&2; exit 99 ;;
esac
EOF
chmod +x "${MOCK_BIN}/gh"
for scenario in new draft untagged stale-untagged duplicate published conflicting-tag \
    upload-failed delete-failed wrong-digest missing-asset; do
    publishRoot=${TEST_ROOT}/publish-${scenario}
    mkdir -p "${publishRoot}/release-assets"
    for asset in release-manifest.json release-manifest.sigstore.json padm-docker-bundle.tar.gz; do
        printf '%s\n' "${asset}" >"${publishRoot}/release-assets/${asset}"
    done
    jq -n --arg commit "${COMMIT}" --arg scenario "${scenario}" '
        {id: 42, tag_name: "v3.8.0", name: "v3.8.0", draft: true, prerelease: false,
         body: "Automated Docker release v3.8.0", author: {login: "github-actions[bot]"},
         target_commitish: $commit, assets: [{id: 7, name: "release-manifest.json"},
                                           {id: 99, name: "unrelated.txt"}]} |
        if $scenario == "new" then .assets = []
        elif $scenario == "published" then .draft = false
        elif $scenario == "untagged" then .tag_name = "untagged-abc123"
        elif $scenario == "stale-untagged" then .tag_name = "untagged-abc123" | .target_commitish = "old"
        else . end
    ' >"${publishRoot}/remote.json"
    expected=failure
    case "${scenario}" in new | draft | untagged | stale-untagged) expected=success ;; esac
    actual=success
    (cd "${publishRoot}" && PATH="${MOCK_BIN}:${PATH}" RUNNER_TEMP="${publishRoot}" SCENARIO="${scenario}" \
        RELEASE_VERSION=3.8.0 RELEASE_SHA="${COMMIT}" GH_REPO=example/padm bash "${PUBLISH_SCRIPT}") \
        >"${publishRoot}/output" 2>&1 || actual=failure
    [[ "${actual}" == "${expected}" ]] || { cat "${publishRoot}/output"; fail "publish ${scenario}: ${actual}"; }
    if [[ "${expected}" == failure ]]; then
        jq -e '.draft == true' "${publishRoot}/remote.json" >/dev/null || [[ "${scenario}" == published ]] ||
            fail "publish ${scenario} exposed an incomplete release"
    fi
    if [[ "${scenario}" == upload-failed ]]; then
        (cd "${publishRoot}" && PATH="${MOCK_BIN}:${PATH}" RUNNER_TEMP="${publishRoot}" SCENARIO="${scenario}" \
            RELEASE_VERSION=3.8.0 RELEASE_SHA="${COMMIT}" GH_REPO=example/padm bash "${PUBLISH_SCRIPT}") \
            >"${publishRoot}/retry-output" 2>&1 || { cat "${publishRoot}/retry-output"; fail 'publish retry failed'; }
        grep -Fq '/releases/assets/8 --silent' "${publishRoot}/calls" || fail 'retry kept an incomplete upload'
        expected=success
    fi
    if [[ "${expected}" == success ]]; then
        jq -e --arg commit "${COMMIT}" '.draft == false and .tag_name == "v3.8.0" and
            .target_commitish == $commit and ([.assets[] | select(.size > 0)] | length == 3)' \
            "${publishRoot}/remote.json" >/dev/null || fail "publish ${scenario} is incomplete"
        [[ "${scenario}" == new ]] || jq -e '.assets | any(.id == 99)' "${publishRoot}/remote.json" >/dev/null ||
            fail 'publication removed an unrelated asset'
    fi
    [[ "${scenario}" == new || ! -f "${publishRoot}/created" ]] || fail "publish ${scenario} created a duplicate release"
done

# 公开操作已成功但响应丢失时，局部重跑不得重写镜像；草稿仍可续发。
awk '
    /^        with: &check-release$/ {step = 1; next}
    step && /^          script: \|$/ {code = 1; next}
    code && /^            / {sub(/^            /, ""); print; next}
    code && NF {exit}
' "${RELEASE_WORKFLOW}" >"${TEST_ROOT}/recheck.js"
node --input-type=module - "${TEST_ROOT}/recheck.js" <<'JS'
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const check = new (async () => {}).constructor('github', 'context', readFileSync(process.argv[2], 'utf8'));
process.env.RELEASE_TAG = 'v3.8.0';
process.env.CANDIDATE_SHA = 'a'.repeat(40);
const data = {draft: false, prerelease: false, assets: [
  'release-manifest.json', 'release-manifest.sigstore.json', 'padm-docker-bundle.tar.gz'
].map(name => ({name, size: 1, digest: 'sha256:' + '1'.repeat(64)}))};
const object = {type: 'commit', sha: process.env.CANDIDATE_SHA};
const run = () => check({rest: {
  repos: {getReleaseByTag: async () => ({data})},
  git: {getRef: async ({ref}) => {assert.equal(ref, 'tags/v3.8.0'); return {data: {object}};}}
}}, {repo: {owner: 'example', repo: 'padm'}});
assert.equal(await run(), 'true');
object.sha = 'b'.repeat(40);
await assert.rejects(run, /does not match/);
data.assets.pop();
await assert.rejects(run, /incomplete/);
data.draft = true;
assert.equal(await run(), 'false');
JS

# 执行版本 bump 的实际 Bash 块，确认正常推送后继续本次发布，竞争时不覆盖主分支。
BUMP_SCRIPT=${TEST_ROOT}/bump.sh
awk '
    /^      - name: Bump script and lock version$/ {step = 1; next}
    step && /^      - name:/ {exit}
    step && /^        run: \|$/ {code = 1; next}
    code {
        if ($0 !~ /^          / && $0 !~ /^[[:space:]]*$/) exit
        sub(/^          /, ""); print
    }
' "${RELEASE_WORKFLOW}" >"${BUMP_SCRIPT}"
[[ -s "${BUMP_SCRIPT}" ]] || fail 'release bump script is missing'
bash -n "${BUMP_SCRIPT}" || fail 'release bump script is invalid'
HANDOFF_SCRIPT=${TEST_ROOT}/handoff.sh
awk '
    /^      - name: Use latest workflow revision$/ {step = 1; next}
    step && /^        run: \|$/ {code = 1; next}
    code && /^          / {sub(/^          /, ""); print; next}
    code && NF {exit}
' "${RELEASE_WORKFLOW}" >"${HANDOFF_SCRIPT}"
[[ -s "${HANDOFF_SCRIPT}" ]] || fail '发布移交步骤缺失'
BUMP_BIN=${TEST_ROOT}/bump-bin
mkdir -p "${BUMP_BIN}"
cat >"${BUMP_BIN}/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"${BUMP_LOG}"
[[ "${BUMP_SCENARIO}" != push-race-dispatch-failed ]] || exit 22
[[ "$*" == "workflow run create_release.yml --repo example/padm --ref main -F force_release=true" ]]
EOF
chmod +x "${BUMP_BIN}/gh"
make_bump_fixture() {
    local root=$1
    mkdir -p "${root}/docker" "${root}/shell/core"
    cp "${RELEASE_SCRIPT}" "${root}/docker/release.sh"
    cp "${PROJECT_ROOT}/versions.lock" "${root}/versions.lock"
    cp "${PROJECT_ROOT}/shell/core/version.sh" "${root}/shell/core/version.sh"
    git init --bare "${root}/remote.git" >/dev/null
    git init --initial-branch=main "${root}/work" >/dev/null
    mkdir -p "${root}/work/.github/scripts"
    cp "${PROJECT_ROOT}/.github/scripts/release-candidate.sh" "${root}/work/.github/scripts/"
    cp -R "${root}/docker" "${root}/work/docker"
    cp -R "${root}/shell" "${root}/work/shell"
    cp "${root}/versions.lock" "${root}/work/versions.lock"
    git -C "${root}/work" config user.name 'padm bump regression'
    git -C "${root}/work" config user.email padm-bump@example.invalid
    git -C "${root}/work" config commit.gpgsign false
    git -C "${root}/work" add .
    git -C "${root}/work" -c commit.gpgsign=false commit -qm base
    git -C "${root}/work" remote add origin "${root}/remote.git"
    git -C "${root}/work" push origin HEAD:main >/dev/null
}
for scenario in success retry mismatch missing-images push-race push-race-dispatch-failed; do
    bumpRoot=${TEST_ROOT}/bump-${scenario}
    make_bump_fixture "${bumpRoot}"
    baseSha=$(git -C "${bumpRoot}/work" rev-parse HEAD)
    bumpTime=1780000000
    version=3.8.1
    if [[ "${scenario}" == retry ]]; then
        bumpTime=
        version=${CURRENT_VERSION}
    fi
    # 候选和正式提交在独立检出中生成，浅克隆也必须产生同一对象。
    git clone -q --no-local --depth 1 --branch main "${bumpRoot}/remote.git" "${bumpRoot}/candidate"
    candidateSha=$(cd "${bumpRoot}/candidate" && bash .github/scripts/release-candidate.sh "${version}" "${bumpTime}")
    [[ "$(git --git-dir="${bumpRoot}/remote.git" rev-parse main)" == "${baseSha}" ]] ||
        fail '候选构建提前修改了 main'
    images=$(jq -cn '["net","nginx","ops","sing-box","xray"] | map({name:.})')
    [[ "${scenario}" != mismatch ]] || bumpTime=1780000001
    [[ "${scenario}" != missing-images ]] || images=
    if [[ "${scenario}" == push-race* ]]; then
        git clone --branch main "${bumpRoot}/remote.git" "${bumpRoot}/race" >/dev/null
        git -C "${bumpRoot}/race" config user.name 'concurrent change'
        git -C "${bumpRoot}/race" config user.email concurrent@example.invalid
        printf 'concurrent\n' >"${bumpRoot}/race/concurrent.txt"
        git -C "${bumpRoot}/race" add concurrent.txt
        git -C "${bumpRoot}/race" -c commit.gpgsign=false commit -qm concurrent
        git -C "${bumpRoot}/race" push origin HEAD:main >/dev/null
        raceSha=$(git -C "${bumpRoot}/race" rev-parse HEAD)
    fi
    outputFile=${bumpRoot}/output
    : >"${bumpRoot}/calls"
    actual=success
    (cd "${bumpRoot}/work" && PATH="${BUMP_BIN}:${PATH}" \
        BUMP_LOG="${bumpRoot}/calls" BUMP_SCENARIO="${scenario}" \
        GITHUB_REPOSITORY=example/padm FORCE_RELEASE=true RELEASE_VERSION="${version}" \
        BUMP_TIME="${bumpTime}" CANDIDATE_SHA="${candidateSha}" IMAGES="${images}" \
        GITHUB_OUTPUT="${bumpRoot}/output.env" GITHUB_STEP_SUMMARY="${bumpRoot}/summary" \
        bash "${BUMP_SCRIPT}") >"${outputFile}" 2>&1 || actual=failure
    case "${scenario}" in
    mismatch|missing-images)
        [[ "${actual}" == failure && ! -s "${bumpRoot}/calls" &&
            ! -s "${bumpRoot}/output.env" && "$(git --git-dir="${bumpRoot}/remote.git" rev-parse main)" == "${baseSha}" ]] ||
            fail "无效候选未阻止版本提交: ${scenario}" ;;
    retry)
        [[ "${actual}" == success && "${candidateSha}" == "${baseSha}" &&
            "$(<"${bumpRoot}/output.env")" == "release_sha=${baseSha}" ]] ||
            fail '已存在的版本提交重跑时没有复用原 SHA' ;;
    success)
        [[ "${actual}" == success ]] || { cat "${outputFile}"; fail 'release bump failed'; }
        [[ ! -s "${bumpRoot}/calls" ]] || fail 'release bump dispatched a duplicate release run'
        if grep -q '^handoff=' "${bumpRoot}/output.env"; then
            fail 'release bump still stops the current release run'
        fi
        pushedSha=$(git --git-dir="${bumpRoot}/remote.git" rev-parse main)
        [[ "${pushedSha}" == "${candidateSha}" ]] || fail '推送的版本提交与镜像实测版本不一致'
        grep -Fxq "release_sha=${pushedSha}" "${bumpRoot}/output.env" ||
            fail 'release bump did not expose the pushed build commit'
        [[ "$(git --git-dir="${bumpRoot}/remote.git" diff-tree --no-commit-id --name-only -r main)" == \
            $'shell/core/version.sh\nversions.lock' ]] || fail 'release bump changed more than version metadata'
        git --git-dir="${bumpRoot}/remote.git" show main:shell/core/version.sh | grep -Fxq 'SCRIPT_VERSION="3.8.1"' ||
            fail 'release bump did not push the script version'
        git --git-dir="${bumpRoot}/remote.git" show main:versions.lock | grep -Fxq 'PADM_LOCK_VERSION=3.8.1' ||
            fail 'release bump did not push the version commit' ;;
    push-race | push-race-dispatch-failed)
        [[ "${actual}" == success && "$(<"${bumpRoot}/output.env")" == handoff=true && ! -s "${bumpRoot}/calls" ]] ||
            fail '版本竞争后必须仅移交，不得继续发布'
        PATH="${BUMP_BIN}:${PATH}" BUMP_LOG="${bumpRoot}/calls" BUMP_SCENARIO="${scenario}" \
            GITHUB_REPOSITORY=example/padm FORCE_RELEASE=true GITHUB_STEP_SUMMARY="${bumpRoot}/summary" \
            bash "${HANDOFF_SCRIPT}" || actual=failure
        grep -q '^workflow run create_release.yml ' "${bumpRoot}/calls" || fail 'race recovery did not dispatch successor'
        [[ "$(git --git-dir="${bumpRoot}/remote.git" rev-parse main)" == "${raceSha}" ]] ||
            fail 'race recovery changed the concurrent main head'
        if [[ "${scenario}" == push-race ]]; then
            [[ "${actual}" == success && "$(cat "${bumpRoot}/output.env")" == handoff=true ]] ||
                fail 'successful dispatch did not hand off the release'
        else
            [[ "${actual}" == failure ]] ||
                fail 'failed dispatch was reported as a successful handoff'
        fi ;;
    esac
done

# 执行正式准备步骤，确认瞬断可重试且连续失败不能保存工具镜像。
TOOLS_PREPARE_SCRIPT=${TEST_ROOT}/prepare-contract-tools.sh
awk '
    /^      - name: Prepare control and site contract tools$/ {step = 1; next}
    step && /^        run: \|$/ {code = 1; next}
    code {
        if ($0 !~ /^          / && $0 !~ /^[[:space:]]*$/) exit
        sub(/^          /, ""); print
    }
' "${CONTRACT_WORKFLOW}" >"${TOOLS_PREPARE_SCRIPT}"
[[ -s "${TOOLS_PREPARE_SCRIPT}" ]] || fail '工具镜像准备步骤缺失'
(
    toolsCalls=${TEST_ROOT}/tools-calls
    docker() {
        printf '%s\n' "$1" >>"${toolsCalls}"
        [[ "$1" != build ]] || [[ "$(grep -c '^build$' "${toolsCalls}")" -gt "${toolsFailures}" ]]
    }
    sleep() { printf 'sleep:%s\n' "$1" >>"${toolsCalls}"; }
    for scenario in first retry exhausted cached; do
        export RUNNER_TEMP=${TEST_ROOT}/tools-${scenario}
        mkdir -p "${RUNNER_TEMP}"
        : >"${toolsCalls}"
        toolsFailures=0
        expected=$'build\nsave'
        case "${scenario}" in
        retry) toolsFailures=2; expected=$'build\nsleep:10\nbuild\nsleep:20\nbuild\nsave' ;;
        exhausted) toolsFailures=3; expected=$'build\nsleep:10\nbuild\nsleep:20\nbuild' ;;
        cached) : >"${RUNNER_TEMP}/padm-contract-tools.tar"; expected=load ;;
        esac
        actual=success
        (source "${TOOLS_PREPARE_SCRIPT}") || actual=failure
        if [[ "${scenario}" == exhausted ]]; then
            [[ "${actual}" == failure ]] || fail '连续构建失败被忽略'
        else
            [[ "${actual}" == success ]] || fail "工具镜像准备失败：${scenario}"
        fi
        [[ "$(cat "${toolsCalls}")" == "${expected}" ]] || fail "工具镜像重试或缓存行为错误：${scenario}"
    done
)

# 执行正式原生包装，验证测试失败仍回收进程，适配器失败仍运行原入口。
HOPPING_NATIVE_SCRIPT=${TEST_ROOT}/hopping-native.sh
awk '
    /bash -s -- "\$\{SELECTOR\}"/ {code = 1; next}
    code {
        if ($0 == "          SH") exit
        sub(/^          /, ""); print
    }
' "${CONTRACT_WORKFLOW}" >"${HOPPING_NATIVE_SCRIPT}"
[[ -s "${HOPPING_NATIVE_SCRIPT}" ]] || fail '原生快照包装缺失'
(
    export HOPPING_FIXTURE_ROOT=${TEST_ROOT}/hopping-native
    mkdir -p "${HOPPING_FIXTURE_ROOT}/shell/regression/container"
    cd "${HOPPING_FIXTURE_ROOT}"
    cat >shell/regression/container/snapshot-fork-runtime.sh <<'SH'
padmSnapshotForkStart() {
    [[ "${HOPPING_CASE}" != fallback ]] || return 1
    sleep 60 &
    export PADM_SNAPSHOT_FORK_PID=$! PADM_SNAPSHOT_FORK_CLIENT=fixture
    printf '%s\n' "${PADM_SNAPSHOT_FORK_PID}" >"${HOPPING_FIXTURE_ROOT}/pid"
}
SH
    cat >shell/subscription_groups_regression.sh <<'SH'
[[ "$1" == docker-port-hopping-preflight ]] || exit 8
printf '%s\n' "${PADM_SNAPSHOT_FORK_CLIENT:-fallback}" >"${HOPPING_FIXTURE_ROOT}/mode"
[[ "${HOPPING_CASE}" != test-failed ]] || exit 7
SH
    for scenario in success fallback test-failed; do
        rm -f -- pid mode
        status=0
        HOPPING_CASE=${scenario} bash "${HOPPING_NATIVE_SCRIPT}" docker-port-hopping-preflight || status=$?
        if [[ "${scenario}" == test-failed ]]; then
            [[ "${status}" -eq 7 ]] || fail '原生跳跃包装吞掉测试失败'
        else
            [[ "${status}" -eq 0 ]] || fail '原生跳跃包装失败'
        fi
        expected=fixture
        [[ "${scenario}" != fallback ]] || expected=fallback
        [[ "$(<mode)" == "${expected}" ]] || fail '快照适配器失败未回退'
        if [[ -f pid ]] && kill -0 "$(<pid)" 2>/dev/null; then
            kill "$(<pid)"
            fail '原生跳跃包装残留快照进程'
        fi
    done
)

# 执行工作流命令，确保只有 fast-rest 获得真实挂载与 ptrace 夹具所需能力。
CONTRACT_RUN_SCRIPT=${TEST_ROOT}/run-contract-shard.sh
awk '
    /^      - name: Run contract shard$/ {step = 1; next}
    step && /^        run: \|$/ {code = 1; next}
    code {
        if ($0 !~ /^          / && $0 !~ /^[[:space:]]*$/) exit
        sub(/^          /, ""); print
    }
' "${CONTRACT_WORKFLOW}" >"${CONTRACT_RUN_SCRIPT}"
[[ -s "${CONTRACT_RUN_SCRIPT}" ]] || fail '合同分片执行步骤缺失'
(
    git() { :; }
    tar() { cat >/dev/null; }
    docker() {
        [[ "$1" == run ]] || return 1
        local -a permissions=()
        while [[ "$#" -gt 0 ]]; do
            case "$1" in
            --cap-add|--security-opt) permissions+=("$1" "$2"); shift ;;
            --privileged) return 1 ;;
            esac
            shift
        done
        if [[ "${SELECTOR}" == docker-contracts-fast-rest ]]; then
            [[ "${permissions[*]}" == '--cap-add SYS_PTRACE --cap-add SYS_ADMIN --security-opt apparmor=unconfined' ]]
        else
            [[ "${#permissions[@]}" -eq 0 ]]
        fi
    }
    export CONTRACT_TOOLS=true RUNNER_TEMP=${TEST_ROOT}
    for SELECTOR in docker-contracts-fast-{rest,menu,state} docker-contracts-reality-{migration,ports} \
        docker-contracts-phase3-protocol-{a,b}; do
        export SELECTOR
        (source "${CONTRACT_RUN_SCRIPT}") || fail "合同分片能力配置错误：${SELECTOR}"
    done
)

# 执行真实门禁包装，覆盖混合复用、架构错误、缺失摘要和容器失败。
RUNTIME_SCRIPT=${TEST_ROOT}/runtime-candidates.sh
awk '
    /^      - name: Test pinned runtime candidates$/ {step = 1; next}
    step && /^        run: \|$/ {code = 1; next}
    code {
        if ($0 !~ /^          / && $0 !~ /^[[:space:]]*$/) exit
        sub(/^          /, ""); print
    }
' "${BUILD_WORKFLOW}" >"${RUNTIME_SCRIPT}"
[[ -s "${RUNTIME_SCRIPT}" ]] || fail 'ARM64 真实运行门禁缺失'
bash -n "${RUNTIME_SCRIPT}" || fail 'ARM64 真实运行门禁语法错误'
(
    export GITHUB_WORKSPACE=${PROJECT_ROOT} PADM_REGISTRY=example.invalid/padm
    export RUNTIME_DIGEST="sha256:${IMAGE_DIGEST}"
    docker() {
        printf '%s\n' "$*" >>"${RUNNER_TEMP}/calls"
        case "$1 $2" in
        'info --format')
            case "${RUNTIME_CASE}" in
            unsupported-store) printf 'vfs\n' ;;
            containerd) printf 'overlayfs\n' ;;
            *) printf 'overlay2\n' ;;
            esac ;;
        'load --input')
            [[ "${RUNTIME_CASE}" != failed-load && -f "$3" ]] ;;
        'build --target')
            [[ "${RUNTIME_CASE}" != failed-build && "$*" == 'build --target full --tag padm-regression:runtime shell/regression/container' ]] ;;
        'pull --platform')
            [[ "${RUNTIME_CASE}" != failed-pull || "$4" != */padm-xray@* ]] || return 9
            [[ "$3" == linux/arm64 && "$4" == "${PADM_REGISTRY}/padm-"*"@${RUNTIME_DIGEST}" ]] ;;
        'image inspect')
            local architecture=arm64
            [[ "${RUNTIME_CASE}" != wrong-arch ]] || architecture=amd64
            jq -n --arg id "${RUNTIME_DIGEST}" --arg arch "${architecture}" \
                '[{Id: $id, Os: "linux", Architecture: $arch}]' ;;
        'tag '*)
            [[ "${RUNTIME_CASE}" != failed-tag ]] || return 9
            [[ "$2" == "${RUNTIME_DIGEST}" && "$3" == padm-runtime/padm-*:pinned ]] ;;
        'save --output')
            if [[ "$3" == "${RUNNER_TEMP}/padm-runtime-tools.tar" ]]; then
                [[ "$4" == padm-regression:runtime ]] || return 1
                : >"$3"
                return
            fi
            [[ "${*:4}" == 'padm-runtime/padm-xray:pinned padm-runtime/padm-sing-box:pinned padm-runtime/padm-nginx:pinned padm-runtime/padm-ops:pinned padm-runtime/padm-net:pinned' ]] ||
                return 1
            : >"$3" ;;
        'create --privileged')
            [[ "$*" == *'--network none --init --mount type=volume,dst=/n'* &&
               "$*" == *"--env PADM_TEST_DOCKER_DRIVER=${driver}"* &&
               "$*" == *'padm-regression:runtime docker-distroless-real' &&
               "$*" != *docker.sock* ]] || return 1
            printf 'runtime-fixture\n' ;;
        cp*) [[ -f "$2" && "$3" == runtime-fixture:/* ]] ;;
        'start --attach')
            [[ "${RUNTIME_CASE}" != failed-start ]] || return 7
            printf 'distroless-runtime-fixture-ok\n' ;;
        'inspect --format')
            if [[ "${RUNTIME_CASE}" == failed-exit ]]; then printf '7\n'; else printf '0\n'; fi ;;
        'rm --force') [[ "$*" == 'rm --force --volumes runtime-fixture' ]] ;;
        *) return 1 ;;
        esac
    }
    git() { [[ "$*" == 'ls-files -z' ]] && printf 'install-docker.sh\0'; }
    export -f docker git
    for scenario in built mixed containerd unsupported-store wrong-arch missing-digest failed-tag failed-start failed-exit \
        failed-load failed-build failed-pull; do
        export RUNTIME_CASE=${scenario} RUNNER_TEMP=${TEST_ROOT}/runtime-${scenario}
        mkdir -p "${RUNNER_TEMP}/platforms"
        if [[ "${scenario}" != built && "${scenario}" != failed-build ]]; then
            : >"${RUNNER_TEMP}/padm-runtime-tools.tar"
        fi
        PADM_IMAGES='[]'
        for name in xray sing-box nginx ops net; do
            reference=
            if [[ "${scenario}" == mixed && "${name}" != net ]]; then
                reference="${PADM_REGISTRY}/padm-${name}@${RUNTIME_DIGEST}"
            fi
            PADM_IMAGES=$(jq -c --arg name "${name}" --arg reference "${reference}" \
                '. + [{name: $name, reference: $reference}]' <<<"${PADM_IMAGES}")
            if [[ "${scenario}" != missing-digest ]]; then
                jq -n --arg digest "${RUNTIME_DIGEST}" '{digest: $digest}' \
                    >"${RUNNER_TEMP}/platforms/${name}-arm64.json"
            fi
        done
        export PADM_IMAGES
        status=0
        bash "${RUNTIME_SCRIPT}" >"${RUNNER_TEMP}/output" 2>&1 || status=$?
        case "${scenario}" in
        built|mixed|containerd)
            [[ "${status}" -eq 0 ]] || { cat "${RUNNER_TEMP}/output" >&2; fail "运行门禁误拒绝：${scenario}"; }
            [[ "$(grep -c '^pull --platform linux/arm64 ' "${RUNNER_TEMP}/calls")" == 5 &&
                -f "${RUNNER_TEMP}/padm-runtime-tools.tar" ]] || fail "候选或工具镜像准备不完整：${scenario}"
            jq -e --arg id "${RUNTIME_DIGEST}" 'length == 5 and all(.[]; .reference == $id and .image_id == $id)' \
                "${RUNNER_TEMP}/node-images.json" >/dev/null || fail '运行门禁未绑定精确镜像 ID'
            ;;
        *) [[ "${status}" -ne 0 ]] || fail "运行门禁未拒绝：${scenario}" ;;
        esac
        case "${scenario}" in
        built|mixed|containerd|failed-start|failed-exit)
            grep -qx 'rm --force --volumes runtime-fixture' "${RUNNER_TEMP}/calls" ||
                fail "运行门禁未清场：${scenario}"
            ;;
        *)
            if grep -Eq '^create |^save --output .*node-images[.]tar ' "${RUNNER_TEMP}/calls"; then
                fail "准备失败后仍导出或运行候选：${scenario}"
            fi ;;
        esac
    done
)

grep -Fq 'workflow_call:' "${BUILD_WORKFLOW}" || fail 'build workflow is not reusable'
grep -Fq 'sudo env TMPDIR=/tmp PADM_DOCKER_CONTRACTS_SHARED_CHECKS="${PADM_DOCKER_CONTRACTS_SHARED_CHECKS}" bash shell/subscription_groups_regression.sh "${SELECTOR}"' "${CONTRACT_WORKFLOW}" ||
    fail 'contract shards do not use root-safe temp directories and shared checks'
if grep -Fq 'PADM_REGRESSION_PARALLEL_JOBS' "${CONTRACT_WORKFLOW}"; then
    fail '工作流覆盖了分片注册时的并发上限'
fi
for siteContract in \
    'docker build --target contracts --tag padm-regression:contracts shell/regression/container' \
    'git ls-files -z | tar --null -T - -cf' \
    'docker run --rm --network none --init' \
    '--tmpfs /work:rw,exec,mode=0755 --tmpfs /tmp:rw,exec,mode=1777' \
    '--env PADM_DOCKER_CONTRACTS_SHARED_CHECKS' \
    '--env PADM_REGRESSION_VERBOSE=1' \
    'padm-regression:contracts "${SELECTOR}"'; do
    grep -Fq -- "${siteContract}" "${CONTRACT_WORKFLOW}" ||
        fail '站点合同未复用隔离工具镜像、当前源码快照或有界并发'
done
grep -Fq 'listRegressionDockerContractsFastChildSelectors 4' "${FAST_SUITE}" ||
    fail 'docker-contracts-fast does not use four workers'
grep -Fq 'listRegressionDockerContractsFastRestChildSelectors 4' "${FAST_SUITE}" ||
    fail 'fast rest 分片没有保留有界并发'
grep -Fq 'listRegressionDockerContractsFastHeavyChildSelectors 2' "${FAST_SUITE}" ||
    fail 'fast heavy 分片没有保留有界并发'
grep -Fq 'listRegressionDockerContractsFastSitesChildSelectors 2' "${FAST_SUITE}" ||
    fail 'fast sites 分片没有保留有界并发'
grep -Fq "hashFiles('shell/regression/container/Dockerfile', 'shell/regression/container/entrypoint.sh')" "${CONTRACT_WORKFLOW}" ||
    fail '工具缓存必须仅绑定实际镜像构建输入'
grep -Fq 'FROM contracts AS full' "${PROJECT_ROOT}/shell/regression/container/Dockerfile" ||
    fail '本机完整工具镜像没有继承 CI 合同依赖'
grep -Fq "CONTRACT_TOOLS: \${{ startsWith(matrix.selector, 'docker-contracts-fast-') || startsWith(matrix.selector, 'docker-contracts-reality-') || startsWith(matrix.selector, 'docker-contracts-phase3-protocol-') }}" "${CONTRACT_WORKFLOW}" &&
    [[ "$(grep -Fc "if: env.CONTRACT_TOOLS == 'true'" "${CONTRACT_WORKFLOW}")" -eq 2 ]] &&
    grep -Fq "if: env.CONTRACT_TOOLS != 'true'" "${CONTRACT_WORKFLOW}" &&
    grep -Fq 'elif [[ "${CONTRACT_TOOLS}" == true ]]; then' "${CONTRACT_WORKFLOW}" ||
    fail '工具分片的缓存、准备和执行条件没有保持一致'
grep -Fq "sudo python3 -c 'import jsonschema'" "${CONTRACT_WORKFLOW}" &&
    grep -Fq 'sudo apt-get install -y python3-jsonschema' "${CONTRACT_WORKFLOW}" ||
    fail '原生分片缺少 Schema 校验器依赖保障'
grep -Fq "startsWith(matrix.selector, 'docker-contracts-reality-')" "${CONTRACT_WORKFLOW}" ||
    fail 'Reality 元数据和轮换分片未沿用新版 OpenSSL'
for hoppingContract in \
    'if [[ "${SELECTOR}" == docker-port-hopping-preflight ]]; then' \
    'source shell/regression/container/snapshot-fork-runtime.sh' \
    'if ! padmSnapshotForkStart; then' \
    'kill "${PADM_SNAPSHOT_FORK_PID}"' \
    'wait "${PADM_SNAPSHOT_FORK_PID}"' \
    'bash shell/subscription_groups_regression.sh "$1"'; do
    grep -Fq "${hoppingContract}" "${CONTRACT_WORKFLOW}" ||
        fail '原生端口跳跃分片缺少快照复用、回退或进程回收'
done
grep -Fq "      PADM_DOCKER_CONTRACTS_SHARED_CHECKS: '1'" "${CONTRACT_WORKFLOW}" ||
    fail 'CI 合同矩阵没有共享已独立覆盖的传统 TLS 祖先合同'
# 按实际注册关系展开矩阵，检查全部协议及其它叶子恰好派发一次。
PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 \
    bash "${PROJECT_ROOT}/shell/subscription_groups_regression.sh" regression-docker-contracts-matrix
if grep -Fq 'subscription_groups_regression.sh docker-contracts' "${BUILD_WORKFLOW}"; then
    fail 'image workflow repeats the contract suite'
fi
grep -Fq "base_ref: \${{ github.event.pull_request.base.sha || '' }}" "${PR_WORKFLOW}" ||
    fail 'PR workflow does not pass its base commit to image validation'
smokeRunner=$(awk '
    /^  smoke:$/ { inSmoke = 1; next }
    inSmoke && /^    steps:$/ { exit }
    inSmoke && /^    runs-on:/ { print }
' "${BUILD_WORKFLOW}")
[[ "${smokeRunner}" == "    runs-on: \${{ matrix.platform.runner }}" ]] ||
    fail 'build workflow does not select one runner per platform'
grep -Fq 'runner: ubuntu-latest' "${BUILD_WORKFLOW}" || fail 'amd64 smoke runner is missing'
grep -Fq 'runner: ubuntu-24.04-arm' "${BUILD_WORKFLOW}" || fail 'arm64 smoke runner is not native'
if grep -Fq 'docker/setup-qemu-action' "${BUILD_WORKFLOW}"; then
    fail 'build workflow still relies on QEMU for platform smoke'
fi
grep -Fq 'linux/amd64' "${BUILD_WORKFLOW}" || fail 'build workflow lacks amd64'
grep -Fq 'linux/arm64' "${BUILD_WORKFLOW}" || fail 'build workflow lacks arm64'
grep -Eq '^[[:space:]]+provenance:.*mode=max' "${BUILD_WORKFLOW}" || fail 'provenance attestation is not enabled'
grep -Eq '^[[:space:]]+sbom:.*inputs[.]push' "${BUILD_WORKFLOW}" || fail 'SBOM attestation is not enabled'
if grep -Eq 'cosign sign|imagetools create|id-token: write|git push' "${BUILD_WORKFLOW}"; then
    fail '回归完成前候选任务不能签名、发布标签或推送版本'
fi
grep -Fq 'push-by-digest=true,name-canonical=true,push=true' "${BUILD_WORKFLOW}" ||
    fail '候选镜像没有按摘要暂存'
grep -Fq 'name: padm-runtime-arm64-${{ github.run_id }}-${{ github.run_attempt }}' "${BUILD_WORKFLOW}" ||
    fail '重跑时运行日志与上次尝试同名'
grep -FA1 "name: padm-platform-\${{ join(matrix.batch.targets, '-') }}-\${{ matrix.platform.name }}-\${{ github.run_id }}-\${{ needs.contract.outputs.candidate_sha }}" "${BUILD_WORKFLOW}" |
    grep -Fq 'overwrite: true' || fail '重跑时无法替换同一候选的平台证据'
grep -FA1 'name: padm-images-${{ github.run_id }}-${{ steps.bump.outputs.release_sha }}' "${RELEASE_WORKFLOW}" |
    grep -Fq 'overwrite: true' || fail '重跑时无法替换同一版本的镜像证据'
grep -Fq 'Preflight pinned distroless dependencies' "${BUILD_WORKFLOW}" ||
    fail 'image workflow does not preflight pinned distroless dependencies'
grep -Fq 'max-parallel: 10' "${BUILD_WORKFLOW}" ||
    fail 'smoke matrix does not allow all ten native platform builds'
grep -Fq 'needs: [contract, smoke]' "${BUILD_WORKFLOW}" &&
    grep -Fq "needs.smoke.result == 'success' && steps.test.outcome == 'success' && needs.contract.outputs.images" "${BUILD_WORKFLOW}" &&
    grep -Fq "jobs.contract.outputs.build_required == 'false' && jobs.contract.outputs.images || jobs.runtime.outputs.images" "${BUILD_WORKFLOW}" ||
    fail '候选镜像没有等待双架构和真实运行通过，或错误接受有新构建的跳过结果'
releaseDefinition=$(awk '
    /^  release:$/ {inside = 1; next}
    inside && /^  [^ ]/ {exit}
    inside {print}
' "${RELEASE_WORKFLOW}")
for requirement in \
    '    needs: [static, native, tls, long_contracts, contracts, plan, candidates]' \
    'with: *check-release' \
    "if: github.run_attempt == '1' || steps.recheck.outputs.result == 'false'" \
    '      contents: write' '      packages: write' '      id-token: write' \
    'pattern: padm-platform-*-${{ github.run_id }}-${{ steps.bump.outputs.release_sha }}' \
    'timeout-minutes: 15' 'run: bash .github/scripts/release-images.sh' \
    'path: ${{ runner.temp }}/image-results/*.json' \
    'PADM_RELEASE_VERSION: ${{ needs.plan.outputs.release_version }}' \
    'PADM_SOURCE_REF: ${{ steps.bump.outputs.release_sha }}' \
    'assets=release-assets' \
    'bash docker/release.sh manifest \' \
    '--results-dir "${RUNNER_TEMP}/image-results"' \
    '--output "${assets}/release-manifest.json"'; do
    grep -Fq -- "${requirement}" <<<"${releaseDefinition}" ||
        fail "最终发布的资产组装合同缺失: ${requirement}"
done
if grep -Eq '^  assemble:|jobs[.]assemble|needs[.]images[.]outputs' "${BUILD_WORKFLOW}" "${RELEASE_WORKFLOW}"; then
    fail '发布资产仍经过重复的组装 job 或附件传输'
fi
grep -Fq 'cosign sign-blob --yes --bundle "${bundle}" "${manifest}"' "${RELEASE_WORKFLOW}" ||
    fail 'Release does not sign the manifest into a Sigstore bundle'
grep -Fq 'application/vnd.dev.sigstore.bundle.v0.3+json' "${RELEASE_WORKFLOW}" ||
    fail 'Release does not validate the Sigstore v0.3 bundle media type'
grep -Fq 'cosign verify-blob --bundle' "${RELEASE_WORKFLOW}" || fail 'Release does not verify the bundle directly'
grep -Fq 'cosign verify-blob --bundle' "${PROJECT_ROOT}/docker/lib/manifest.sh" ||
    fail 'runtime does not verify the manifest bundle directly'
if grep -Fq -- '--output-signature' "${RELEASE_WORKFLOW}" ||
    grep -Fq -- '--signature' "${RELEASE_WORKFLOW}" ||
    grep -Fq -- '--signature' "${PROJECT_ROOT}/docker/lib/manifest.sh" "${PROJECT_ROOT}/docker/lib/lifecycle.sh"; then
    fail 'Release still depends on a detached manifest signature'
fi
grep -Fq 'uses: ./.github/workflows/build-images.yml' "${RELEASE_WORKFLOW}" ||
    fail 'Release workflow does not call reusable image workflow'
grep -Fq 'concurrency:' "${RELEASE_WORKFLOW}" || fail 'Release workflow lacks concurrency'
grep -Fq 'build_images: ${{ steps.plan.outputs.build_images }}' "${BUILD_WORKFLOW}" ||
    fail 'image contract does not expose build-only images'
grep -Fq 'build_required: ${{ steps.plan.outputs.build_required }}' "${BUILD_WORKFLOW}" ||
    fail 'image contract does not expose build-required state'
grep -Fq 'batch: ${{ fromJSON(needs.contract.outputs.build_images) }}' "${BUILD_WORKFLOW}" &&
    grep -Fq "targets: \${{ join(matrix.batch.targets, ',') }}" "${BUILD_WORKFLOW}" &&
    grep -Fq 'for name in ${PADM_TARGETS}; do' "${BUILD_WORKFLOW}" ||
    fail 'smoke matrix still includes reused images'
grep -Fq "needs.contract.outputs.build_required == 'true'" "${BUILD_WORKFLOW}" ||
    fail 'smoke job is not skipped when every image is reused'
# 推送发生竞争时不产生 release_sha，后续步骤必须全部停下。镜像失败不能继续组装。
awk '
    /^      - name: Bump script and lock version$/ {bump = 1; next}
    bump && /^      - name:/ {
        if ($0 ~ /Publish and verify image indexes$/) images = 1
        if ($0 ~ /Build control bundle and release manifest$/) {if (!images) exit 1; bundle = 1}
        if ($0 ~ /Create or update GitHub Release$/) {if (!bundle) exit 1; publish = 1}
        if (getline <= 0 || $0 != "        if: steps.bump.outputs.release_sha != \047\047") exit 1
    }
    END {if (!publish) exit 1}
' <<<"${releaseDefinition}" || fail '正式发布没有按已确认的提交、镜像、清单顺序执行'
if grep -Eq 'actions: write|continue-on-error: true|docker/setup-buildx-action' <<<"${releaseDefinition}"; then
    fail '正式发布权限、失败处理或工具初始化不符合要求'
fi
# 测试和发布流程修复必须进入检查，是否发布由相对已发布版本的运行差异决定。
grep -Fq "      - '.github/workflows/**'" "${RELEASE_WORKFLOW}" ||
    fail 'main workflow does not receive workflow changes'
grep -Fxq "      - '.github/scripts/release-candidate.sh'" "${RELEASE_WORKFLOW}" &&
    grep -Fxq "      - '.github/scripts/release-images.sh'" "${RELEASE_WORKFLOW}" ||
    fail '候选提交脚本变更没有触发 main 检查'
grep -Fq "      - 'docker/**'" "${RELEASE_WORKFLOW}" ||
    fail 'main workflow does not receive Docker changes'
if grep -Eq "^      - '!(docker/tests/\*\*|docker/release[.]sh)'$" "${RELEASE_WORKFLOW}"; then
    fail 'main workflow filters out Docker tests or release fixes'
fi
grep -Fq "if: \${{ !inputs.contracts_only }}" "${BUILD_WORKFLOW}" ||
    fail 'contracts-only validation does not gate image work'
grep -Fq -- "-F force_release=\"\${FORCE_RELEASE}\"" "${RELEASE_WORKFLOW}" ||
    fail 'automatic workflow handoff loses release intent'
grep -Fq 'is_release_commit' "${RELEASE_WORKFLOW}" || fail 'Release workflow lacks release commit guard'
grep -Fq 'docker/release.sh set-version' "${PROJECT_ROOT}/.github/scripts/release-candidate.sh" ||
    fail 'lock/version bump is not unified'
grep -Fq 'GIT_REVISION: ${{ needs.contract.outputs.candidate_sha || inputs.source_ref }}' "${BUILD_WORKFLOW}" &&
    [[ "$(grep -Fc '      - *restore-candidate' "${BUILD_WORKFLOW}")" == 1 ]] &&
    grep -Fq '[[ "${sha}" == "${EXPECTED_SHA}" ]]' "${BUILD_WORKFLOW}" ||
    fail '镜像构建与实测必须使用同一候选版本'
grep -Eq '^  static:' "${RELEASE_WORKFLOW}" || fail 'Release static gate is not a separate job'
grep -Eq '^  native:' "${RELEASE_WORKFLOW}" || fail 'Release native gate is not a separate job'
# 只读发布计划与回归并行，版本提交仍等待计划和全部回归成功。
planDefinition=$(awk '
    /^  plan:$/ {inside = 1; next}
    inside && /^  [^ ]/ {exit}
    inside {print}
' "${RELEASE_WORKFLOW}")
for requirement in \
    '    needs: static' \
    '      contents: read' \
    "      deferred: \${{ steps.revision.outputs.deferred == 'true' }}" \
    "      skip: \${{ steps.revision.outputs.deferred == 'true' || steps.scope.outputs.changed != 'true' || steps.existing.outputs.result == 'true' }}" \
    '      bump_time: ${{ steps.resolve.outputs.bump_time }}'; do
    grep -Fxq "${requirement}" <<<"${planDefinition}" ||
        fail "Release 只读计划合同缺失: ${requirement}"
done
if grep -Eq ':[[:space:]]*write$|gh workflow run |git (commit|push)|cosign sign' <<<"${planDefinition}"; then
    fail 'Release 只读计划包含发布权限或外部写入'
fi
# 版本提交必须等全部回归成功，失败或取消时保留主分支版本。
handoffDefinition=$(sed -n '/^  handoff:$/,$p' "${RELEASE_WORKFLOW}")
for gate in static native tls long_contracts plan; do
    grep -Fq "needs.${gate}.result == 'success'" <<<"${releaseDefinition}" &&
        grep -Fq "needs.${gate}.result == 'success'" <<<"${handoffDefinition}" ||
        fail "Release 没有要求 ${gate} 成功"
done
grep -Fq "needs.contracts.result == 'success'" <<<"${releaseDefinition}" &&
    grep -Fq "needs.plan.outputs.skip == 'false' && needs.candidates.result == 'success'" <<<"${releaseDefinition}" &&
    grep -Fq "needs.plan.outputs.deferred == 'true' && needs.check_contracts.result == 'success'" <<<"${handoffDefinition}" &&
    grep -Fq "needs.release.result == 'success' && needs.release.outputs.handoff == 'true'" <<<"${handoffDefinition}" &&
    grep -Fq 'actions: write' <<<"${handoffDefinition}" ||
    fail '工作流移交或正式发版绕过了对应的第二批回归或候选检查'
for requirement in \
    '      handoff: ${{ steps.bump.outputs.handoff }}' \
    '          CANDIDATE_SHA: ${{ needs.candidates.outputs.candidate_sha }}' \
    '          IMAGES: ${{ needs.candidates.outputs.images }}' \
    '          BUMP_TIME: ${{ needs.plan.outputs.bump_time }}' \
    '          RELEASE_VERSION: ${{ needs.plan.outputs.release_version }}'; do
    grep -Fxq "${requirement}" <<<"${releaseDefinition}" ||
        fail "Release 提交没有使用已通过的只读计划: ${requirement}"
done
# 拆分 job 后固定到静态门槛检出的提交，避免并发推送绕过原生回归。
grep -Fq 'source_sha: ${{ steps.checked.outputs.source_sha }}' "${RELEASE_WORKFLOW}" ||
    fail 'Release static gate does not expose the checked source commit'
grep -Fq "git rev-parse HEAD | sed 's/^/source_sha=/'" "${RELEASE_WORKFLOW}" ||
    fail 'Release static gate does not record its checkout commit'
for job in native tls plan release; do
    jobDefinition=$(awk -v job="${job}" '
        $0 == "  " job ":" {inside = 1; next}
        inside && /^  [^ ]/ {exit}
        inside {print}
    ' "${RELEASE_WORKFLOW}")
    grep -Fq 'ref: ${{ needs.static.outputs.source_sha }}' <<<"${jobDefinition}" ||
        fail "Release ${job} does not use the checked source commit"
done
for workflow in "${RELEASE_WORKFLOW}" "${PR_WORKFLOW}"; do
    tlsDefinition=$(awk '
        /^  tls:$/ {inside = 1; next}
        inside && /^  [^ ]/ {exit}
        inside {print}
    ' "${workflow}")
    grep -Fxq '    needs: static' <<<"${tlsDefinition}" ||
        fail "TLS 回归不能与原生回归同时启动: ${workflow}"
    grep -Fq 'ref: ${{ needs.static.outputs.source_sha }}' <<<"${tlsDefinition}" ||
        fail "TLS 回归没有固定到已检查源码: ${workflow}"
    grep -Fq 'shell/subscription_groups_regression.sh docker-tls-focused' <<<"${tlsDefinition}" ||
        fail "TLS 门槛没有执行事务与续期回归: ${workflow}"
    contractJobs=(long_contracts contracts)
    if [[ "${workflow}" == "${RELEASE_WORKFLOW}" ]]; then contractJobs+=(check_contracts); fi
    for contractJob in "${contractJobs[@]}"; do
        contractDefinition=$(awk -v job="${contractJob}" '
            $0 == "  " job ":" {inside = 1; next}
            inside && /^  [^ ]/ {exit}
            inside {print}
        ' "${workflow}")
        contractSubset=remaining
        contractNeeds='    needs: static'
        contractCondition=
        contractRef='      source_ref: ${{ needs.static.outputs.source_sha }}'
        if [[ "${contractJob}" == long_contracts ]]; then
            contractSubset=long
            if [[ "${workflow}" == "${PR_WORKFLOW}" ]]; then
                contractNeeds=
                contractRef='      source_ref: ${{ github.sha }}'
            fi
        elif [[ "${contractJob}" == check_contracts ]]; then
            contractNeeds='    needs: [static, plan]'
            contractCondition="    if: \${{ !cancelled() && needs.static.result == 'success' && needs.plan.outputs.skip != 'false' }}"
        elif [[ "${workflow}" == "${RELEASE_WORKFLOW}" ]]; then
            contractNeeds='    needs: [static, plan, tls]'
            contractCondition="    if: \${{ !cancelled() && needs.static.result == 'success' && needs.plan.outputs.skip == 'false' }}"
        fi
        if [[ -n "${contractNeeds}" ]]; then
            grep -Fxq "${contractNeeds}" <<<"${contractDefinition}" ||
                fail "unexpected contract shard dependencies: ${workflow} ${contractJob}"
        elif grep -q '^    needs:' <<<"${contractDefinition}"; then
            fail "long contract shards must start with static checks: ${workflow}"
        fi
        if [[ -n "${contractCondition}" ]]; then
            grep -Fxq "${contractCondition}" <<<"${contractDefinition}" ||
                fail "remaining contract shards must run after successful static checks: ${workflow}"
        fi
        for requirement in '    uses: ./.github/workflows/docker-contracts.yml' \
            "${contractRef}" "      subset: ${contractSubset}"; do
            grep -Fxq "${requirement}" <<<"${contractDefinition}" ||
                fail "contract shard workflow is missing ${requirement}: ${workflow} ${contractJob}"
        done
    done
done
releaseImageDefinition=$(awk '
    /^  candidates:$/ {inside = 1; next}
    inside && /^  [^ ]/ {exit}
    inside {print}
' "${RELEASE_WORKFLOW}")
grep -Fxq '    needs: [static, plan]' <<<"${releaseImageDefinition}" &&
    grep -Fxq '      source_ref: ${{ needs.static.outputs.source_sha }}' <<<"${releaseImageDefinition}" &&
    grep -Fxq '      bump_time: ${{ needs.plan.outputs.bump_time }}' <<<"${releaseImageDefinition}" ||
    fail '候选镜像必须在静态检查与发布计划通过后并行构建'
grep -Fxq "    if: needs.plan.outputs.skip == 'false'" <<<"${releaseImageDefinition}" ||
    fail '无需发布或需要移交时仍然调用镜像工作流'
grep -Fxq '      push: true' <<<"${releaseImageDefinition}" ||
    fail '真正发布没有开启镜像推送'
if grep -Fq 'contracts_only:' <<<"${releaseImageDefinition}"; then
    fail 'Release 仍在重复执行无需发布的镜像合同检查'
fi
grep -Fq '.github/workflows/docker-contracts.yml; then' "${RELEASE_WORKFLOW}" ||
    fail 'latest workflow revision check omits the contract workflow'

# PR 与 main 都必须覆盖原生源码、回归自身和所有工作流；纯测试变化仍由运行范围判断避免发布。
for workflow in "${PR_WORKFLOW}" "${RELEASE_WORKFLOW}"; do
    grep -Fxq '        run: sudo env TMPDIR=/tmp bash shell/subscription_groups_regression.sh docker-tls-focused' "${workflow}" ||
        fail "Docker TLS and renewal gate does not use a root-safe temp directory: ${workflow}"
    for job in native tls; do
        jobDefinition=$(awk -v job="${job}" '
            $0 == "  " job ":" {inside = 1; next}
            inside && /^  [^ ]/ {exit}
            inside {print}
        ' "${workflow}")
        grep -Fq 'run: sudo bash shell/regression/install-ci-jq.sh' <<<"${jobDefinition}" ||
            fail "CI ${job} 没有安装固定版本的 jq: ${workflow}"
    done
    triggerPaths=$(awk '/^jobs:/ {exit} {print}' "${workflow}")
    for path in '.github/workflows/**' 'install.sh' 'shell/**' 'assets/**'; do
        grep -Fxq "      - '${path}'" <<<"${triggerPaths}" || fail "CI trigger misses ${path}: ${workflow}"
    done
    if grep -Eq "^[[:space:]]+- ['\"]!shell/" <<<"${triggerPaths}"; then
        fail "CI trigger excludes native tests: ${workflow}"
    fi
done
grep -Fq 'run: sudo bash shell/regression/install-ci-jq.sh' "${CONTRACT_WORKFLOW}" ||
    fail 'CI 合同分片没有安装固定版本的 jq'
grep -Fq 'run: bash shell/regression/lint-ci-workflows.sh' "${PR_WORKFLOW}" || fail 'PR workflow lint gate is missing'
grep -Fq 'bash shell/subscription_groups_regression.sh "${selector}"' "${PR_WORKFLOW}" ||
    fail 'PR native selector dispatch is missing'
grep -Fq 'selector=ci-pr' "${PR_WORKFLOW}" || fail 'PR fast native profile is missing'
grep -Fq 'selector=ci' "${PR_WORKFLOW}" || fail 'PR heavy native fallback is missing'
grep -Fq 'run: bash shell/regression/lint-ci-workflows.sh' "${RELEASE_WORKFLOW}" || fail 'Release workflow lint gate is missing'
for lintContract in \
    '/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz' \
    '8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8' \
    'sha256sum --check' \
    '"${directory}/actionlint" -color' \
    '/gh-actions-lock/releases/download/v0.5.1/linux-amd64' \
    '94009f287cfcc046ff371824824c203a8a44c981ca2dac344052744897c29c3a' \
    '"${lock_tool}" --verify'; do
    grep -Fq -- "${lintContract}" "${PROJECT_ROOT}/shell/regression/lint-ci-workflows.sh" ||
        fail '工作流检查缺少固定版本、摘要校验或实际验证'
done
grep -Fq 'bash shell/subscription_groups_regression.sh ci' "${RELEASE_WORKFLOW}" || fail 'Release native CI gate is missing'
grep -Fq 'native_parallel_jobs:' "${PR_WORKFLOW}" || fail 'PR workflow lacks reproducible native concurrency input'
grep -Fq 'PADM_REGRESSION_CI_PARALLEL_JOBS' "${PR_WORKFLOW}" ||
    fail 'PR workflow does not pass native concurrency to the selector'
prImages=$(sed -n '/^  images:$/,$p' "${PR_WORKFLOW}")
grep -Fxq '    needs: [static, signing]' <<<"${prImages}" &&
    grep -Fxq "    if: \${{ !cancelled() && needs.static.result == 'success' }}" <<<"${prImages}" &&
    grep -Fxq '      push: false' <<<"${prImages}" ||
    fail '镜像矩阵必须在签名检查结束且静态验证通过后执行，并禁止推送'
grep -Fxq '      - name: Bump script and lock version' <<<"${releaseDefinition}" ||
    fail '版本提交不在全部门禁之后'
preflightStep=$(awk '
    /^      - name: Preflight pinned distroless dependencies$/ {step = 1; next}
    step && /^      - / {exit}
    step {print}
' <<<"${planDefinition}")
grep -Fq "if: steps.scope.outputs.changed == 'true' && steps.existing.outputs.result != 'true'" <<<"${preflightStep}" ||
    fail 'distroless preflight must cover new releases and failed-release retries'
grep -Fq 'run: bash docker/release.sh preflight' <<<"${preflightStep}" || fail 'distroless preflight command is missing'

grep -Fq "cron: '17 3 * * *'" "${UPSTREAM_WORKFLOW}" || fail 'upstream refresh is not scheduled daily'
singBoxCall=$(awk '
    /^  workflow_call:$/ {event = 1; next}
    event && /^[^ ]|^  [^ ]/ {exit}
    event {print}
' "${SING_BOX_WORKFLOW}")
for requirement in '      version:' '        required: true' '        type: string'; do
    grep -Fxq "${requirement}" <<<"${singBoxCall}" || fail "reusable sing-box workflow lacks: ${requirement}"
done
grep -Fq "version: \${{ steps.resolve.outputs.version }}" "${UPSTREAM_WORKFLOW}" ||
    fail 'upstream workflow does not expose the resolved version'
singBoxJob=$(awk '
    /^  sing_box:$/ {job = 1; next}
    job && /^  [^ ]/ {exit}
    job {print}
' "${UPSTREAM_WORKFLOW}")
for requirement in '    needs: latest' '    uses: ./.github/workflows/build-sing-box.yml' \
    "      version: \${{ needs.latest.outputs.version }}" '      contents: write'; do
    grep -Fxq "${requirement}" <<<"${singBoxJob}" || fail "upstream sing-box job lacks: ${requirement}"
done
refreshNeeds=$(awk '/^  refresh:$/ {job = 1; next} job && /^    needs:/ {print; exit}' "${UPSTREAM_WORKFLOW}")
[[ "${refreshNeeds}" == '    needs: sing_box' ]] || fail 'upstream lock refresh does not wait for sing-box publication'
grep -Fq "    if: \${{ !cancelled() && (needs.sing_box.result == 'success' || needs.sing_box.result == 'failure') }}" "${UPSTREAM_WORKFLOW}" ||
    fail 'upstream refresh cannot recover published dependency locks after a failed candidate build'
grep -Fq 'docker/release.sh refresh-upstreams' "${UPSTREAM_WORKFLOW}" ||
    fail 'upstream workflow does not refresh the lock'
if grep -Eq 'pull-requests:|gh pr |action_required|assert_pr_head' "${UPSTREAM_WORKFLOW}"; then
    fail 'upstream refresh still depends on PR approval'
fi
grep -Fq 'actions: write' "${UPSTREAM_WORKFLOW}" || fail 'upstream workflow cannot dispatch Docker CI'
grep -Fq 'contents: write' "${UPSTREAM_WORKFLOW}" || fail 'upstream workflow cannot promote the validated lock'
grep -Fq 'gh workflow run docker-ci.yml' "${UPSTREAM_WORKFLOW}" ||
    fail 'upstream workflow does not dispatch Docker CI'
grep -Fq 'gh run watch' "${UPSTREAM_WORKFLOW}" || fail 'upstream workflow does not wait for Docker CI'
grep -Fq 'git push origin "${COMMIT_SHA}:refs/heads/main"' "${UPSTREAM_WORKFLOW}" ||
    fail 'upstream workflow does not promote the validated commit'
grep -Fq 'gh workflow run create_release.yml --repo "${GITHUB_REPOSITORY}" --ref main -F force_release=false' "${UPSTREAM_WORKFLOW}" ||
    fail 'upstream workflow does not hand off to the gated release'
grep -Fq 'permissions: {}' "${UPSTREAM_WORKFLOW}" || fail 'upstream workflow keeps broad top-level write permissions'
grep -Fq 'timeout-minutes: 30' "${UPSTREAM_WORKFLOW}" || fail 'upstream refresh has no timeout'
grep -Fq 'Preflight refreshed distroless dependencies' "${UPSTREAM_WORKFLOW}" ||
    fail 'upstream refresh does not preflight the refreshed distroless lock'
grep -Fq 'Preflight pinned distroless dependencies' "${SING_BOX_WORKFLOW}" ||
    fail 'sing-box workflow does not preflight the candidate distroless runtime'
grep -Fq 'cancel-in-progress: ${{ github.event_name == '\''push'\'' }}' "${SING_BOX_WORKFLOW}" ||
    fail 'sing-box workflow does not cancel stale push builds'
grep -Fq 'PADM_REGRESSION_CI_PARALLEL_JOBS:-3' "${FAST_SUITE}" ||
    fail 'native CI selector does not expose the measured concurrency default'
grep -Fq 'uses: ./.github/workflows/build-images.yml' "${PR_WORKFLOW}" ||
    fail 'PR workflow does not reuse image workflow'
grep -Fq 'runDockerPhase5Regression' "${FAST_CASES}" || fail 'phase 5 is not in fast regression cases'
grep -Fq 'docker-phase5' "${FAST_SUITE}" || fail 'phase 5 is not registered in fast suite'
LATEST_IMAGE_PATTERN=':latest([^A-Za-z0-9_.-]|$)'
# 镜像标签的冒号后不能有空格，不能把 YAML 步骤标识 id: latest 判为镜像。
for safeLine in 'id: latest' 'runs-on: ubuntu-latest' 'image: alpine:latest-dev'; do
    if grep -Eq "${LATEST_IMAGE_PATTERN}" <<<"${safeLine}"; then
        fail "latest image check rejected a non-latest reference: ${safeLine}"
    fi
done
for unsafeLine in 'image: alpine:latest' 'image: "alpine:latest"' "image: 'alpine:latest'" \
    'docker run alpine:latest sh' "image: alpine:latest@sha256:${IMAGE_DIGEST}"; do
    grep -Eq "${LATEST_IMAGE_PATTERN}" <<<"${unsafeLine}" ||
        fail "latest image check missed an unpinned tag: ${unsafeLine}"
done
if grep -En "${LATEST_IMAGE_PATTERN}" \
    "${BUILD_WORKFLOW}" "${PR_WORKFLOW}" "${RELEASE_WORKFLOW}" "${UPSTREAM_WORKFLOW}" "${SING_BOX_WORKFLOW}"; then
    fail 'phase 5 workflow contains latest image tags'
fi

printf 'docker-phase5-regression-ok\n'
