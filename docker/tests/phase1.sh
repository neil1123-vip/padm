#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/padm-docker-phase1.XXXXXX")
MOCK_BIN="${TEST_ROOT}/bin"
CONTROL_LOG="${TEST_ROOT}/control.log"
DOCKER_CALL_LOG="${TEST_ROOT}/docker.log"
mkdir -p "${MOCK_BIN}" "${TEST_ROOT}/systemd"
trap 'rm -rf -- "${TEST_ROOT}"' EXIT

fail() {
    printf 'docker-phase1-regression-fail: %s\n' "$*" >&2
    exit 1
}

# 路径拆分改为模式匹配，保留原有空段、点段及空白拒绝边界。
(
    source "${PROJECT_ROOT}/install-docker.sh" help
    source "${PROJECT_ROOT}/docker/lib/bundle.sh"
    for path in docker/lib/bundle.sh docker/.keep .hidden 'a/.../b' 'a/'; do
        dockerBundleRelativePathIsSafe "${path}" || fail "safe bundle path rejected: ${path}"
    done
    for path in '' /absolute a//b a/./b a/../b . .. ./a ../a 'a b' $'a\tb' $'a\nb'; do
        if dockerBundleRelativePathIsSafe "${path}"; then fail "unsafe bundle path accepted: ${path}"; fi
    done
)

cat >"${MOCK_BIN}/uname" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
-s) printf 'Linux\n' ;;
-m) printf '%s\n' "${FAKE_UNAME_ARCH:-x86_64}" ;;
*) printf 'Linux\n' ;;
esac
EOF

cat >"${MOCK_BIN}/id" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == "-u" ]] && printf '0\n'
EOF

cat >"${MOCK_BIN}/docker" <<'EOF'
#!/usr/bin/env bash
set -u
mode=${FAKE_DOCKER_MODE:-ok}
case "${1:-}" in
info)
    printf '%s\n' "$*" >>"${FAKE_DOCKER_LOG:?}"
    [[ "${mode}" != "daemon-fail" ]] || exit 1
    if [[ "${2:-}" == "--format" ]]; then
        case "${3:-}" in
        '{{json .}}')
            if [[ -v FAKE_DOCKER_INFO ]]; then
                printf '%s\n' "${FAKE_DOCKER_INFO}"
                exit 0
            fi
            securityOptions='["name=seccomp,profile=builtin"]'
            if [[ "${mode}" == "rootless" ]]; then
                securityOptions='["name=rootless"]'
            fi
            printf '{"OSType":"linux","Architecture":"%s","SecurityOptions":%s}\n' \
                "${FAKE_DAEMON_ARCH:-x86_64}" "${securityOptions}"
            ;;
        *) exit 1 ;;
        esac
    fi
    ;;
context)
    [[ "${2:-}" == "inspect" ]] || exit 1
    printf '%s\n' "${FAKE_DOCKER_ENDPOINT:-unix:///var/run/docker.sock}"
    ;;
compose)
    if [[ "${2:-}" == "version" ]]; then
        printf '%s\n' "${FAKE_COMPOSE_VERSION:-v2.29.1}"
        exit 0
    fi
    if [[ "${mode}" == compose-env-isolation ]]; then
        for name in PADM_DOCKER_ROOT PADM_NET_ROOT PADM_XRAY_IMAGE PADM_SINGBOX_IMAGE \
            PADM_NGINX_IMAGE PADM_OPS_IMAGE PADM_NET_IMAGE; do
            [[ ! -v "${name}" ]] || {
                printf 'Compose 收到了可覆盖受管输入的环境变量: %s\n' "${name}" >&2
                exit 1
            }
        done
    fi
    printf '%s\n' "$*" >>"${FAKE_DOCKER_LOG:?}"
    [[ "${mode}" != "compose-slow" ]] || exec sleep 30
    [[ "${mode}" != "compose-fail" ]]
    ;;
ps)
    if [[ "$*" != 'ps -aq --filter label=com.docker.compose.project=padm-docker --filter label=com.docker.compose.service=net-fail2ban --filter label=com.docker.compose.oneoff=False' &&
        "$*" != 'ps -aq --filter label=com.docker.compose.project=padm-docker --filter label=com.docker.compose.service=net-fail2ban-control --filter label=com.docker.compose.oneoff=False' &&
        "$*" != 'ps -aq --filter label=com.docker.compose.project=padm-docker --filter label=com.docker.compose.service=net-fail2ban-ssh --filter label=com.docker.compose.oneoff=False' &&
        "$*" != 'ps -aq --filter label=com.docker.compose.project=padm-docker --filter label=com.docker.compose.service=net-transparent --filter label=com.docker.compose.oneoff=False' ]]; then
        [[ "${mode}" != "active" ]] || printf 'container-id\n'
    fi
    ;;
*) exit 1 ;;
esac
EOF
chmod 0755 "${MOCK_BIN}/uname" "${MOCK_BIN}/id" "${MOCK_BIN}/docker"
printf '#!/usr/bin/env bash\nexit 0\n' >"${MOCK_BIN}/systemctl"
chmod 0755 "${MOCK_BIN}/systemctl"

export FAKE_DOCKER_LOG="${DOCKER_CALL_LOG}"

# 用推进 SECONDS 压缩生产预算，仍由真实 timeout 终止 wget 子进程。
DOWNLOAD_BIN="${TEST_ROOT}/download-bin"
mkdir -- "${DOWNLOAD_BIN}"
cat >"${DOWNLOAD_BIN}/wget" <<'EOF'
#!/usr/bin/env bash
printf 'called\n' >>"${PHASE1_DOWNLOAD_MARKER:?}"
sleep 3
printf 'downloaded\n'
EOF
chmod 0755 "${DOWNLOAD_BIN}/wget"
downloadFailures=0
for downloadCase in spent wget-remaining missing-timeout; do
    if (
        source "${PROJECT_ROOT}/install-docker.sh" help
        export PATH="${DOWNLOAD_BIN}:${PATH}"
        export PHASE1_DOWNLOAD_MARKER="${TEST_ROOT}/download-${downloadCase}.called"
        curl() {
            case "${downloadCase}" in
            spent) SECONDS=$((SECONDS + 120)) ;;
            wget-remaining) SECONDS=$((SECONDS + 119)) ;;
            esac
            return 22
        }
        command() {
            if [[ "${downloadCase}" == missing-timeout && "$*" == '-v timeout' ]]; then
                return 1
            fi
            builtin command "$@"
        }
        downloadStatus=0
        dockerEntryDownloadFile 'https://fixture.invalid/bundle' \
            "${TEST_ROOT}/download-${downloadCase}.out" 1024 || downloadStatus=$?
        [[ "${downloadStatus}" -ne 0 ]] || fail "download-${downloadCase}: unbounded fallback succeeded"
        if [[ "${downloadCase}" == wget-remaining ]]; then
            [[ -s "${PHASE1_DOWNLOAD_MARKER}" ]] || fail 'download-wget-remaining: fallback was not exercised'
        else
            [[ ! -e "${PHASE1_DOWNLOAD_MARKER}" ]] || fail "download-${downloadCase}: unbounded wget was started"
        fi
    ); then
        :
    else
        printf 'docker-phase1-boundary-fail: download-%s\n' "${downloadCase}" >&2
        downloadFailures=$((downloadFailures + 1))
    fi
done
[[ "${downloadFailures}" == 0 ]] || fail "download deadlines failed: ${downloadFailures}"

# 裸入口不能把计数工具失败或算式输出当作有效大小。
sizeFailures=0
printf 'fixture\n' >"${TEST_ROOT}/size-source"
tar -czf "${TEST_ROOT}/size-archive.tar.gz" -C "${TEST_ROOT}" size-source
for sizeCase in curl wget manifest archive-entries archive-expanded archive-head; do
    for sizeMode in normal empty-failure full-failure invalid-success oversized; do
        [[ "${sizeCase}" != archive-head || "${sizeMode}" == empty-failure ||
            "${sizeMode}" == full-failure ]] || continue
        if (
            source "${PROJECT_ROOT}/install-docker.sh" help
            source "${PROJECT_ROOT}/docker/lib/manifest.sh"
            set +o pipefail
            wc() {
                if [[ ( "${sizeCase}" != archive-* && "$*" == -c ) ||
                    ( "${sizeCase}" == archive-entries && "$*" == -l ) ||
                    ( "${sizeCase}" == archive-expanded && "$*" == -c ) ]]; then
                    case "${sizeMode}" in
                    empty-failure) command cat >/dev/null; return 17 ;;
                    full-failure) command wc "$@" || return $?; return 17 ;;
                    invalid-success) command cat >/dev/null; printf '1+1\n'; return 0 ;;
                    oversized) command cat >/dev/null; printf '104857601\n'; return 0 ;;
                    esac
                fi
                command wc "$@"
            }
            head() {
                if [[ "${sizeCase}" == archive-head ]]; then
                    if [[ "${sizeMode}" == full-failure ]]; then command head "$@"; else command cat >/dev/null; fi
                    return 17
                fi
                command head "$@"
            }
            curl() {
                [[ "${sizeCase}" != wget ]] || return 22
                while [[ "$#" -gt 0 ]]; do
                    if [[ "$1" == -o ]]; then printf 'downloaded\n' >"$2"; return 0; fi
                    shift
                done
                return 1
            }
            wget() { printf 'downloaded\n'; }
            timeout() { shift 3; "$@"; }
            command() {
                [[ "${sizeCase}" != curl || "$*" != '-v wget' ]] || return 1
                builtin command "$@"
            }
            sizeStatus=0
            case "${sizeCase}" in
            curl|wget)
                dockerEntryDownloadFile 'https://fixture.invalid/bundle' \
                    "${TEST_ROOT}/size-${sizeCase}.out" 1024 || sizeStatus=$?
                ;;
            manifest)
                dockerManifestInputCopy "${TEST_ROOT}/size-source" \
                    "${TEST_ROOT}/size-manifest.out" 1024 || sizeStatus=$?
                ;;
            archive-entries|archive-expanded|archive-head)
                dockerEntryArchiveIsSafe "${TEST_ROOT}/size-archive.tar.gz" \
                    "${TEST_ROOT}/size-entries" "${TEST_ROOT}/size-details" || sizeStatus=$?
                ;;
            esac
            if [[ "${sizeMode}" == normal ]]; then
                [[ "${sizeStatus}" == 0 ]] || fail "size-${sizeCase}: normal count was rejected"
            else
                [[ "${sizeStatus}" -ne 0 ]] || fail "size-${sizeCase}-${sizeMode}: invalid count was accepted"
            fi
        ); then
            :
        else
            printf 'docker-phase1-boundary-fail: size-%s-%s\n' "${sizeCase}" "${sizeMode}" >&2
            sizeFailures=$((sizeFailures + 1))
        fi
    done
done
[[ "${sizeFailures}" == 0 ]] || fail "size count failures: ${sizeFailures}"

runControl() {
    local expected=$1 name=$2 dockerRoot=$3 nativeRoot=$4 binDir=$5
    local actual=0
    shift 5
    : >"${CONTROL_LOG}"
    env \
        MSYS=winsymlinks:sys \
        PATH="${MOCK_BIN}:${PATH}" \
        DOCKER_HOST= \
        PADM_DOCKER_INSTALL_DIR="${dockerRoot}" \
        PADM_NATIVE_INSTALL_DIR="${nativeRoot}" \
        PADM_DOCKER_BIN_DIR="${binDir}" \
        PADM_DOCKER_SYSTEMD_DIR="${TEST_ROOT}/systemd" \
        PADM_DOCKER_LOCK_TIMEOUT="${PADM_DOCKER_LOCK_TIMEOUT:-2}" \
        FAKE_DOCKER_LOG="${DOCKER_CALL_LOG}" \
        FAKE_DOCKER_MODE="${FAKE_DOCKER_MODE:-ok}" \
        FAKE_UNAME_ARCH="${FAKE_UNAME_ARCH:-x86_64}" \
        FAKE_DAEMON_ARCH="${FAKE_DAEMON_ARCH:-x86_64}" \
        FAKE_COMPOSE_VERSION="${FAKE_COMPOSE_VERSION:-v2.29.1}" \
        bash -u "${PROJECT_ROOT}/install-docker.sh" "$@" >"${CONTROL_LOG}" 2>&1 || actual=$?
    if [[ "${actual}" -ne "${expected}" ]]; then
        sed 's/^/  /' "${CONTROL_LOG}" >&2
        fail "${name}: expected rc=${expected}, got rc=${actual}"
    fi
}

runEnginePromptCase() {
    local name=$1 input=$2 expected=$3 installStatus=$4
    local marker="${TEST_ROOT}/${name}.installed"
    local actual=0
    rm -f -- "${marker}"
    env \
        PHASE1_PROJECT_ROOT="${PROJECT_ROOT}" \
        PHASE1_INPUT="${input}" \
        PHASE1_EXPECTED="${expected}" \
        PHASE1_INSTALL_STATUS="${installStatus}" \
        PHASE1_INSTALL_MARKER="${marker}" \
        bash -u -c '
            set -u
            source "$PHASE1_PROJECT_ROOT/install-docker.sh"
            dockerEntryDockerAvailable() { return 1; }
            dockerEntryInstallDockerEngine() {
                : >"$PHASE1_INSTALL_MARKER"
                return "$PHASE1_INSTALL_STATUS"
            }
            actual=0
            if [[ "$PHASE1_INPUT" == __EOF__ ]]; then
                dockerEntryEnsureDockerForInstall </dev/null || actual=$?
            else
                dockerEntryEnsureDockerForInstall <<<"$PHASE1_INPUT" || actual=$?
            fi
            [[ "$actual" -eq "$PHASE1_EXPECTED" ]]
        ' || fail "${name}: unexpected Docker prompt result"
    if [[ "${input}" == 'y' ]]; then
        [[ -f "${marker}" ]] || fail "${name}: install hook was not called"
    else
        [[ ! -e "${marker}" ]] || fail "${name}: install hook was called unexpectedly"
    fi
}

runEnginePromptCase prompt-no n 10 0
runEnginePromptCase prompt-yes y 0 0
runEnginePromptCase prompt-eof __EOF__ 10 0
runEnginePromptCase prompt-install-fail y 10 1

# 参数错误必须在引擎探测或安装确认前退出，合法参数仍进入原流程。
runEngineArgumentCase() {
    local expected=$1 name=$2 marker="${TEST_ROOT}/engine-args.log"
    shift 2
    : >"${marker}"
    (
        command() {
            if [[ "$*" == '-v docker' ]]; then
                printf 'probe\n' >>"${PHASE1_ENGINE_ARGS_LOG}"
                return 1
            fi
            builtin command "$@"
        }
        export -f command
        export PHASE1_ENGINE_ARGS_LOG="${marker}"
        runControl "${expected}" "${name}" "${TEST_ROOT}/engine-args-state" \
            "${TEST_ROOT}/engine-args-native" "${TEST_ROOT}/engine-args-bin" \
            install "$@" </dev/null
    )
    if [[ "${expected}" -ne 10 ]]; then
        [[ ! -s "${marker}" ]] || fail "${name}: invalid arguments reached Docker bootstrap"
    else
        [[ -s "${marker}" ]] || fail "${name}: valid arguments skipped Docker bootstrap"
    fi
}
runEngineArgumentCase 10 engine-args-valid --no-menu --source "${PROJECT_ROOT}"
runEngineArgumentCase 10 engine-args-valid-ref --ref ffffffffffffffffffffffffffffffffffffffff
runEngineArgumentCase 10 engine-args-local-digest --source "${PROJECT_ROOT}" --ref "sha256:$(printf 'a%.0s' {1..64})"
runEngineArgumentCase 2 engine-args-remote-digest --ref "sha256:$(printf 'a%.0s' {1..64})"
runEngineArgumentCase 2 engine-args-invalid-ref --ref typo
runEngineArgumentCase 2 engine-args-missing-ref --ref
runEngineArgumentCase 2 engine-args-missing-source --source
runEngineArgumentCase 2 engine-args-unknown --unknown
runEngineArgumentCase 2 engine-args-source-latest --source "${PROJECT_ROOT}" --ref latest
runEngineArgumentCase 13 engine-args-missing-directory --source "${TEST_ROOT}/missing-source"
mkdir -- "${TEST_ROOT}/empty-source"
runEngineArgumentCase 13 engine-args-empty-directory --source "${TEST_ROOT}/empty-source"
(
    find() {
        if [[ "$*" == "${PHASE1_SOURCE_ROOT}/docker -type l -print -quit" ]]; then
            return 17
        fi
        command find "$@"
    }
    export -f find
    export PHASE1_SOURCE_ROOT="${PROJECT_ROOT}"
    runEngineArgumentCase 13 engine-args-source-enumeration-failure --source "${PROJECT_ROOT}"
)

env \
    PHASE1_PROJECT_ROOT="${PROJECT_ROOT}" \
    bash -u -c '
        set -u
        source "$PHASE1_PROJECT_ROOT/install-docker.sh"
        dockerEntryDockerAvailable() { return 0; }
        dockerEntryInstallDockerEngine() { return 99; }
        dockerEntryEnsureDockerForInstall </dev/null
    ' || fail 'existing Docker installation prompted or failed unexpectedly'
NATIVE_PROMPT_ROOT="${TEST_ROOT}/native-prompt"
mkdir -p "${NATIVE_PROMPT_ROOT}"
printf 'native\n' >"${NATIVE_PROMPT_ROOT}/mode"
env \
    PHASE1_PROJECT_ROOT="${PROJECT_ROOT}" \
    PADM_NATIVE_INSTALL_DIR="${NATIVE_PROMPT_ROOT}" \
    bash -u -c '
        set -u
        source "$PHASE1_PROJECT_ROOT/install-docker.sh"
        dockerEntryDockerAvailable() { return 1; }
        dockerEntryInstallDockerEngine() { return 99; }
        actual=0
        dockerEntryEnsureDockerForInstall <<<yes || actual=$?
        [[ "$actual" -eq 10 ]]
    ' || fail 'native installation conflict was not rejected before Docker bootstrap'

NATIVE_RESIDUE_PROMPT_ROOT="${TEST_ROOT}/native-residue-prompt"
NATIVE_RESIDUE_ENGINE_MARKER="${TEST_ROOT}/native-residue-engine-called"
mkdir -p "${NATIVE_RESIDUE_PROMPT_ROOT}"
printf 'keep\n' >"${NATIVE_RESIDUE_PROMPT_ROOT}/residue"
env PHASE1_PROJECT_ROOT="${PROJECT_ROOT}" PADM_NATIVE_INSTALL_DIR="${NATIVE_RESIDUE_PROMPT_ROOT}" \
    PHASE1_ENGINE_MARKER="${NATIVE_RESIDUE_ENGINE_MARKER}" bash -u -c '
        source "$PHASE1_PROJECT_ROOT/install-docker.sh"
        dockerEntryDockerAvailable() { return 1; }
        dockerEntryInstallDockerEngine() { : >"$PHASE1_ENGINE_MARKER"; }
        actual=0
        dockerEntryEnsureDockerForInstall <<<yes || actual=$?
        [[ "$actual" == 10 && ! -e "$PHASE1_ENGINE_MARKER" &&
            "$(<"$PADM_NATIVE_INSTALL_DIR/residue")" == keep ]]
    ' || fail 'unknown native residue reached Docker engine installation'

copyBundleFixture() {
    local target=$1
    mkdir -p "${target}/docker/images/net" "${target}/shell/core" "${target}/documents"
    cp -- "${PROJECT_ROOT}/docker/images/net/tun-resources.py" "${target}/docker/images/net/"
    cp "${PROJECT_ROOT}/install-docker.sh" "${target}/install-docker.sh"
    cp -R "${PROJECT_ROOT}/docker/"{lib,contracts} "${target}/docker/"
    if [[ -f "${PROJECT_ROOT}/docker/compose.yaml" ]]; then
        cp "${PROJECT_ROOT}/docker/compose.yaml" "${target}/docker/compose.yaml"
    fi
    cp "${PROJECT_ROOT}/shell/core/deployment_mode.sh" "${target}/shell/core/deployment_mode.sh"
    cp "${PROJECT_ROOT}/shell/core/stats_grpc.sh" "${target}/shell/core/stats_grpc.sh"
    cp "${PROJECT_ROOT}/shell/core/"{locale.sh,runtime.sh,reality_targets.sh,reality_verify.sh,cores.sh,static_site_renderer.sh} "${target}/shell/core/"
    mkdir -p "${target}/assets"
    cp -R "${PROJECT_ROOT}/assets/static-sites" "${target}/assets/"
    find "${PROJECT_ROOT}/documents" -maxdepth 1 -type f -name 'docker*.md' -exec cp {} "${target}/documents/" \;
}

DOCKER_ROOT="${TEST_ROOT}/state"
NATIVE_ROOT="${TEST_ROOT}/native"
CLI_DIR="${TEST_ROOT}/usr-local-bin"
mkdir -p "${NATIVE_ROOT}"
NO_COMPOSE_SOURCE="${TEST_ROOT}/no-compose-source"
copyBundleFixture "${NO_COMPOSE_SOURCE}"
rm -f -- "${NO_COMPOSE_SOURCE}/docker/compose.yaml"

# 单文件入口应尊重完整本地源，不下载 latest 或其它模块。
STANDALONE_ROOT="${TEST_ROOT}/standalone"
FETCH_LOG="${TEST_ROOT}/standalone-fetch.log"
mkdir -p "${STANDALONE_ROOT}"
cp -- "${PROJECT_ROOT}/install-docker.sh" "${STANDALONE_ROOT}/install-docker.sh"
(
    curl() { printf '%s\n' "$*" >>"${PHASE1_FETCH_LOG}"; return 99; }
    wget() { curl "$@"; }
    export -f curl wget
    export PHASE1_FETCH_LOG="${FETCH_LOG}"
    PROJECT_ROOT="${STANDALONE_ROOT}" runControl 0 standalone-local-source \
        "${TEST_ROOT}/standalone-state" "${NATIVE_ROOT}" "${TEST_ROOT}/standalone-bin" \
        install --no-menu --source "${NO_COMPOSE_SOURCE}"
    [[ ! -s "${FETCH_LOG}" ]] || fail 'standalone local source attempted a download'
    PROJECT_ROOT="${STANDALONE_ROOT}" runControl 2 standalone-source-latest \
        "${TEST_ROOT}/standalone-invalid" "${NATIVE_ROOT}" "${TEST_ROOT}/standalone-invalid-bin" \
        install --source "${NO_COMPOSE_SOURCE}" --ref latest
    [[ ! -s "${FETCH_LOG}" && ! -e "${TEST_ROOT}/standalone-invalid" ]] ||
        fail 'invalid standalone source/ref performed installation work'
)

# 指定 SHA 只取一次匹配归档，不访问 latest 元数据。
FETCH_ARCHIVE="${TEST_ROOT}/standalone-source.tar.gz"
FETCH_REF=ffffffffffffffffffffffffffffffffffffffff
tar -czf "${FETCH_ARCHIVE}" -C "${TEST_ROOT}" no-compose-source
(
    curl() {
        local url=${!#} target=
        printf '%s\n' "${url}" >>"${PHASE1_FETCH_LOG}"
        [[ "${url}" == "https://github.com/neil1123-vip/padm/archive/${PHASE1_FETCH_REF}.tar.gz" ]] || return 99
        while [[ "$#" -gt 0 ]]; do
            if [[ "$1" == -o ]]; then target=$2; break; fi
            shift
        done
        [[ -n "${target}" ]] && command cp -- "${PHASE1_FETCH_ARCHIVE}" "${target}"
    }
    wget() { return 99; }
    export -f curl wget
    export PHASE1_FETCH_LOG="${FETCH_LOG}" PHASE1_FETCH_ARCHIVE="${FETCH_ARCHIVE}" PHASE1_FETCH_REF="${FETCH_REF}"
    PROJECT_ROOT="${STANDALONE_ROOT}" runControl 0 standalone-fixed-ref \
        "${TEST_ROOT}/standalone-ref-state" "${NATIVE_ROOT}" "${TEST_ROOT}/standalone-ref-bin" \
        install --no-menu --ref "${FETCH_REF}"
    [[ "$(wc -l <"${FETCH_LOG}")" -eq 1 ]] || fail 'standalone fixed ref downloaded more than once'
    [[ "$(<"${TEST_ROOT}/standalone-ref-state/bundle/.padm-docker-bundle-ref")" == "${FETCH_REF}" ]] ||
        fail 'standalone fixed ref did not preserve the requested version'
)

# 候选目录完整输出后 find 失败，不能发布远端源或初始化状态。
(
    candidateTemp="${TEST_ROOT}/standalone-candidate-failure-tmp"
    candidateState="${TEST_ROOT}/standalone-candidate-failure-state"
    mkdir -- "${candidateTemp}"
    curl() {
        local target=
        while [[ "$#" -gt 0 ]]; do
            if [[ "$1" == -o ]]; then target=$2; break; fi
            shift
        done
        [[ -n "${target}" ]] && command cp -- "${PHASE1_FETCH_ARCHIVE}" "${target}"
    }
    wget() { return 99; }
    find() {
        if [[ "$*" == *'/extract -mindepth 2 -maxdepth 2 -type f -name install-docker.sh -print' ]]; then
            command find "$@" || return $?
            return 17
        fi
        command find "$@"
    }
    export -f curl wget find
    export TMPDIR="${candidateTemp}" PHASE1_FETCH_ARCHIVE="${FETCH_ARCHIVE}"
    PROJECT_ROOT="${STANDALONE_ROOT}" runControl 13 standalone-candidate-failure \
        "${candidateState}" "${NATIVE_ROOT}" "${TEST_ROOT}/standalone-candidate-failure-bin" \
        install --no-menu --ref "${FETCH_REF}"
    [[ ! -e "${candidateState}" && -z "$(command find "${candidateTemp}" -mindepth 1 -print -quit)" ]] ||
        fail 'candidate enumeration failure published installation state or kept temporary source'
) || fail 'candidate enumeration failure was accepted'

# 加载控制模块前中断下载或解包，也必须清理本次临时源。
for signal in INT TERM; do
    signalStatus=130
    [[ "${signal}" != TERM ]] || signalStatus=143
    for stage in download extract; do
        interruptedTemp="${TEST_ROOT}/standalone-${stage}-${signal}-tmp"
        interruptedState="${TEST_ROOT}/standalone-${stage}-${signal}-state"
        mkdir -- "${interruptedTemp}"
        (
            curl() {
                local target=
                if [[ "${PHASE1_FETCH_STAGE}" == download ]]; then
                    kill -"${PHASE1_FETCH_SIGNAL}" "${BASHPID:-$$}"
                fi
                while [[ "$#" -gt 0 ]]; do
                    if [[ "$1" == -o ]]; then target=$2; break; fi
                    shift
                done
                [[ -n "${target}" ]] && command cp -- "${PHASE1_FETCH_ARCHIVE}" "${target}"
            }
            tar() {
                if [[ "${PHASE1_FETCH_STAGE}" == extract && "${1:-}" == -xzf ]]; then
                    kill -"${PHASE1_FETCH_SIGNAL}" "${BASHPID:-$$}"
                fi
                command tar "$@"
            }
            wget() { return 99; }
            export -f curl wget tar
            export TMPDIR="${interruptedTemp}" PHASE1_FETCH_ARCHIVE="${FETCH_ARCHIVE}"
            export PHASE1_FETCH_SIGNAL="${signal}" PHASE1_FETCH_STAGE="${stage}"
            PROJECT_ROOT="${STANDALONE_ROOT}" runControl "${signalStatus}" \
                "standalone-${stage}-${signal}" "${interruptedState}" "${NATIVE_ROOT}" \
                "${TEST_ROOT}/standalone-${stage}-${signal}-bin" install --no-menu --ref "${FETCH_REF}"
        )
        [[ ! -e "${interruptedState}" &&
            -z "$(find "${interruptedTemp}" -mindepth 1 -print -quit)" ]] ||
            fail "standalone-${stage}-${signal}: interruption kept bootstrap source"
    done
done

# 预加载只供本次安装使用，同进程的后续 latest 必须重新解析。
(
    source "${PROJECT_ROOT}/install-docker.sh"
    DOCKER_ENTRY_SOURCE_DIR=${NO_COMPOSE_SOURCE}
    DOCKER_ENTRY_FETCHED_REF=${FETCH_REF}
    DOCKER_ENTRY_BOOTSTRAP_REF=latest
    fetches=0
    dockerEntryFetchBundle() {
        [[ "$1" == latest ]] || return 1
        fetches=$((fetches + 1))
        DOCKER_ENTRY_FETCHED_REF=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    }
    dockerPrepareInstallSource "" latest || fail 'prefetched install source was rejected'
    [[ "${fetches}" -eq 0 && -z "${DOCKER_ENTRY_BOOTSTRAP_REF}" &&
        "${DOCKER_INSTALL_SOURCE_REF}" == "${FETCH_REF}" ]] || fail 'bootstrap ref was not consumed once'
    dockerPrepareInstallSource "" latest || fail 'subsequent latest source was rejected'
    [[ "${fetches}" -eq 1 && "${DOCKER_INSTALL_SOURCE_REF}" != "${FETCH_REF}" ]] ||
        fail 'subsequent latest reused the bootstrap ref'
)

runControl 0 install "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" install --source "${NO_COMPOSE_SOURCE}"
[[ "$(<"${DOCKER_ROOT}/mode")" == "docker" ]] || fail 'mode marker was not initialized'
for directory in bundle config data secrets logs backups locks; do
    [[ -d "${DOCKER_ROOT}/${directory}" ]] || fail "missing state directory: ${directory}"
done
[[ -L "${DOCKER_ROOT}/bundle" ]] || fail 'bundle pointer is not a symbolic link'
[[ -f "${DOCKER_ROOT}/bundle/shell/core/stats_grpc.sh" ]] || fail 'bundle lacks the shared stats decoder'
[[ -f "${DOCKER_ROOT}/bundle/shell/core/locale.sh" &&
    ! -L "${DOCKER_ROOT}/bundle/shell/core/locale.sh" ]] || fail 'bundle lacks the shared menu renderer'
[[ -f "${DOCKER_ROOT}/bundle/shell/core/reality_targets.sh" &&
    -f "${DOCKER_ROOT}/bundle/shell/core/runtime.sh" ]] || fail 'bundle lacks the shared Reality target module'
[[ -f "${DOCKER_ROOT}/bundle/docker/lib/reality-monitor.sh" ]] || fail 'bundle lacks the Docker Reality monitor module'
[[ -f "${DOCKER_ROOT}/bundle/shell/core/reality_verify.sh" ]] || fail 'bundle lacks the Reality handshake verification module'
[[ -f "${DOCKER_ROOT}/bundle/shell/core/static_site_renderer.sh" &&
    -f "${DOCKER_ROOT}/bundle/assets/static-sites/sites.sha256" &&
    "$(find "${DOCKER_ROOT}/bundle/assets/static-sites/sites" -type f | wc -l)" -eq 43 ]] ||
    fail 'bundle lacks the shared site renderer or complete template resources'
[[ -L "${CLI_DIR}/padm-docker" ]] || fail 'padm-docker command link is missing'
[[ "$(readlink "${CLI_DIR}/padm-docker")" == "${DOCKER_ROOT}/bundle/install-docker.sh" ]] ||
    fail 'padm-docker command link has an unexpected target'
(
    cd "${DOCKER_ROOT}/bundle"
    sha256sum -c "./.padm-docker-bundle-manifest" >/dev/null
) || fail 'installed bundle manifest does not validate'

(
    source "${PROJECT_ROOT}/docker/lib/bundle.sh"
    validationRoot="${TEST_ROOT}/bundle-validation"
    mkdir -- "${validationRoot}"
    cp -R "${DOCKER_ROOT}/bundle/." "${validationRoot}/"
    manifest="${validationRoot}/${PADM_DOCKER_BUNDLE_MANIFEST}"
    printf 'hash fixture\n' >"${validationRoot}/docker/-hash-fixture"
    dockerWriteBundleManifest "${validationRoot}" || fail 'batch manifest generation failed'
    referenceManifest="${TEST_ROOT}/bundle-manifest-reference"
    : >"${referenceManifest}"
    while IFS= read -r relativePath; do
        sha256sum "${validationRoot}/${relativePath}" |
            awk -v path="${relativePath}" '{print $1 "  " path}' >>"${referenceManifest}"
    done < <({ dockerBundlePayloadPaths "${validationRoot}"; printf '%s\n' "${PADM_DOCKER_BUNDLE_REF}"; } | LC_ALL=C sort -u)
    cmp -s "${referenceManifest}" "${manifest}" || fail 'batch manifest differs from per-file hashes'
    : >"${referenceManifest}"
    while IFS= read -r relativePath; do
        sha256sum "${validationRoot}/${relativePath}" |
            awk -v path="${relativePath}" '{print $1 "  " path}' >>"${referenceManifest}"
    done < <(dockerBundlePayloadPaths "${validationRoot}")
    expectedDigest="sha256:$(sha256sum "${referenceManifest}" | cut -d ' ' -f 1)"
    [[ "$(dockerBundleSourceDigest "${validationRoot}")" == "${expectedDigest}" ]] ||
        fail 'batch source digest differs from per-file hashes'
    cp -- "${manifest}" "${TEST_ROOT}/bundle-manifest"
    dockerValidateBundle "${validationRoot}" || fail 'valid bundle was rejected'
    (
        export TMPDIR="${TEST_ROOT}/bundle-hash-tmp"
        mkdir -- "${TMPDIR}"
        sha256sum() {
            # 资源预检正常通过，只在写入外层摘要时模拟部分输出和非零退出。
            if [[ "${1:-}" == --check ]]; then command sha256sum "$@"; return $?; fi
            printf 'partial hash output\n'
            return 17
        }
        if dockerWriteBundleManifest "${validationRoot}"; then
            fail 'partial hash failure was accepted'
        fi
        [[ ! -e "${manifest}" ]] || fail 'partial manifest was retained'
        if dockerBundleSourceDigest "${validationRoot}"; then
            fail 'partial source hash failure was accepted'
        fi
        [[ -z "$(find "${TMPDIR}" -mindepth 1 -print -quit)" ]] ||
            fail 'hash failure leaked temporary files'
    ) || fail 'batch hash failure cleanup failed'
    hashFailures=0
    for hashCase in source target staged existing; do
        if (
            # 生产入口未启用 pipefail；完整摘要但工具非零不能被管道末端吞掉。
            set +o pipefail
            source "${PROJECT_ROOT}/install-docker.sh" help
            export PADM_DOCKER_INSTALL_DIR="${DOCKER_ROOT}" PADM_NATIVE_INSTALL_DIR="${NATIVE_ROOT}"
            export PADM_DOCKER_BIN_DIR="${CLI_DIR}" PATH="${MOCK_BIN}:${PATH}"
            target=$(readlink "${DOCKER_ROOT}/bundle")
            manifestPath="${DOCKER_ROOT}/${target}/${PADM_DOCKER_BUNDLE_MANIFEST}"
            sha256sum() {
                local last="${!#}" output
                output=$(command sha256sum "$@") || return $?
                printf '%s\n' "${output}"
                case "${hashCase}" in
                source) [[ "${last}" != *padm-docker-source-hashes.* ]] || return 17 ;;
                target) [[ "${last}" != "${manifestPath}" ]] || return 17 ;;
                staged) [[ "${last}" != "${DOCKER_STAGED_BUNDLE_PATH:-}/${PADM_DOCKER_BUNDLE_MANIFEST}" ]] || return 17 ;;
                existing)
                    [[ -z "${DOCKER_STAGED_BUNDLE_DIR:-}" || "${last}" != "${manifestPath}" ]] || return 17
                    ;;
                esac
            }
            status=0
            case "${hashCase}" in
            source) dockerBundleSourceDigest "${validationRoot}" >/dev/null || status=$? ;;
            target) dockerBundlePathForTarget "${target}" >/dev/null || status=$? ;;
            staged|existing)
                dockerMain install --no-menu --source "${NO_COMPOSE_SOURCE}" >"${CONTROL_LOG}" 2>&1 || status=$?
                [[ "${status}" == 13 && "$(readlink "${DOCKER_ROOT}/bundle")" == "${target}" &&
                    "$(readlink "${CLI_DIR}/padm-docker")" == "${DOCKER_ROOT}/bundle/install-docker.sh" &&
                    ! -e "${DOCKER_ROOT}/locks/deployment.lock" &&
                    -z "$(command find "${DOCKER_ROOT}/.bundles" -maxdepth 1 -name '.stage.*' -print)" ]] ||
                    fail "${hashCase}: failed hash committed or leaked installation state"
                ;;
            esac
            [[ "${status}" -ne 0 ]] || fail "${hashCase}: complete hash output with tool failure was accepted"
        ); then
            :
        else
            printf 'docker-phase1-boundary-fail: complete-hash-%s\n' "${hashCase}" >&2
            hashFailures=$((hashFailures + 1))
        fi
    done
    [[ "${hashFailures}" == 0 ]] || fail "complete hash failure propagation failed: ${hashFailures}"
    cp -- "${TEST_ROOT}/bundle-manifest" "${manifest}"
    manifestText=$(<"${manifest}")
    printf '%s' "${manifestText//  /$'\t\t'}" >"${manifest}"
    dockerValidateBundle "${validationRoot}" ||
        fail 'tab-separated manifest without a final newline was rejected'
    cp -- "${TEST_ROOT}/bundle-manifest" "${manifest}"
    printf 'changed\n' >>"${validationRoot}/install-docker.sh"
    if dockerValidateBundle "${validationRoot}"; then
        fail 'bundle with changed contents was accepted'
    fi
    rm -f -- "${validationRoot}/install-docker.sh"
    if dockerValidateBundle "${validationRoot}"; then
        fail 'bundle with a missing file was accepted'
    fi
    (
        cd -- "${validationRoot}"
        sha256sum -- "${PADM_DOCKER_BUNDLE_REF}" >"${manifest}"
        if dockerValidateBundle "${validationRoot}"; then
            fail 'incomplete bundle with a matching partial manifest was accepted'
        fi
    ) || fail 'partial manifest completeness check failed'
    cp -- "${TEST_ROOT}/bundle-manifest" "${manifest}"
    cp -- "${DOCKER_ROOT}/bundle/install-docker.sh" "${validationRoot}/install-docker.sh"
    (
        rm -f -- "${validationRoot}/docker/lib/bootstrap.sh"
        dockerWriteBundleManifest "${validationRoot}" || fail 'incomplete module manifest fixture failed'
        if dockerValidateBundle "${validationRoot}"; then
            fail 'bundle missing a required module with a matching manifest was accepted'
        fi
    ) || fail 'required module completeness check failed'
    cp -- "${DOCKER_ROOT}/bundle/docker/lib/bootstrap.sh" "${validationRoot}/docker/lib/bootstrap.sh"
    cp -- "${TEST_ROOT}/bundle-manifest" "${manifest}"
    (
        find() {
            if [[ "$*" == "${validationRoot}/docker -type f -print" ]]; then
                return 1
            fi
            command find "$@"
        }
        dockerBundlePayloadPaths "${validationRoot}" >"${referenceManifest}" || true
        printf '%s\n' "${PADM_DOCKER_BUNDLE_REF}" >>"${referenceManifest}"
        dockerBundleHashPaths "${validationRoot}" "${referenceManifest}" "${manifest}" ||
            fail 'enumeration failure partial manifest fixture failed'
        if dockerValidateBundle "${validationRoot}"; then
            fail 'bundle file enumeration failure with a matching partial manifest was accepted'
        fi
    ) || fail 'bundle enumeration failure propagation failed'
    cp -- "${TEST_ROOT}/bundle-manifest" "${manifest}"
    head -n 1 "${TEST_ROOT}/bundle-manifest" >>"${manifest}"
    if dockerValidateBundle "${validationRoot}"; then
        fail 'bundle with a duplicate manifest entry was accepted'
    fi
    cp -- "${TEST_ROOT}/bundle-manifest" "${manifest}"
    printf 'invalid manifest entry\n' >>"${manifest}"
    if dockerValidateBundle "${validationRoot}"; then
        fail 'bundle with an invalid manifest entry was accepted'
    fi
    cp -- "${TEST_ROOT}/bundle-manifest" "${manifest}"
    printf '%064d  ../outside\n' 0 >>"${manifest}"
    if dockerValidateBundle "${validationRoot}"; then
        fail 'bundle with an unsafe manifest path was accepted'
    fi
) || fail 'bundle checksum validation cases failed'

if [[ "$(/usr/bin/env uname -s 2>/dev/null || true)" == "Linux" ]]; then
    [[ "$(stat -c %a "${DOCKER_ROOT}")" == "750" ]] || fail 'state root mode is not 0750'
    [[ "$(stat -c %a "${DOCKER_ROOT}/secrets")" == "700" ]] || fail 'secrets mode is not 0700'
    [[ "$(stat -c %a "${DOCKER_ROOT}/mode")" == "640" ]] || fail 'mode file mode is not 0640'
fi

printf 'keep\n' >"${DOCKER_ROOT}/data/sentinel"
bundleBefore=$(readlink "${DOCKER_ROOT}/bundle")
runControl 0 repeat-install "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" install --source "${NO_COMPOSE_SOURCE}"
[[ "$(readlink "${DOCKER_ROOT}/bundle")" == "${bundleBefore}" ]] || fail 'repeat install changed an identical bundle'
[[ "$(<"${DOCKER_ROOT}/data/sentinel")" == "keep" ]] || fail 'repeat install changed persistent data'

# stage 复制中断不能遗留半份 bundle，也不能影响旧指针和持久数据。
for signal in INT TERM; do
    signalStatus=130
    [[ "${signal}" != TERM ]] || signalStatus=143
    (
        cp() {
            command cp "$@" || return $?
            if [[ "${*: -1}" == "${PADM_DOCKER_INSTALL_DIR}/.bundles/.stage."*/bundle/install-docker.sh ]]; then
                kill -"${PHASE1_STAGE_SIGNAL}" "${BASHPID:-$$}"
            fi
        }
        export -f cp
        export PHASE1_STAGE_SIGNAL=${signal}
        runControl "${signalStatus}" "stage-copy-${signal}" "${DOCKER_ROOT}" \
            "${NATIVE_ROOT}" "${CLI_DIR}" install --source "${NO_COMPOSE_SOURCE}" \
            --ref aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    )
    [[ -z "$(find "${DOCKER_ROOT}/.bundles" -maxdepth 1 -name '.stage.*' -print)" &&
        "$(readlink "${DOCKER_ROOT}/bundle")" == "${bundleBefore}" &&
        "$(<"${DOCKER_ROOT}/data/sentinel")" == keep &&
        ! -e "${DOCKER_ROOT}/locks/deployment.lock" ]] ||
        fail "stage-copy-${signal}: interrupted staging left temporary bundle or changed state"
done

# 批量复制中途失败仍须清理候选，保留旧指针和持久数据。
(
    cp() {
        if [[ "${1:-}" == --parents ]]; then
            command cp --parents -- "$3" "${*: -1}" || return $?
            printf 'partial-copy\n' >"${PHASE1_BATCH_COPY_MARKER}"
            return 1
        fi
        command cp "$@"
    }
    export -f cp
    export PHASE1_BATCH_COPY_MARKER="${TEST_ROOT}/batch-copy-failed"
    runControl 13 stage-batch-copy-failure "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" \
        install --source "${NO_COMPOSE_SOURCE}" --ref aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
)
[[ -f "${TEST_ROOT}/batch-copy-failed" &&
    -z "$(find "${DOCKER_ROOT}/.bundles" -maxdepth 1 -name '.stage.*' -print)" &&
    "$(readlink "${DOCKER_ROOT}/bundle")" == "${bundleBefore}" &&
    "$(<"${DOCKER_ROOT}/data/sentinel")" == keep &&
    ! -e "${DOCKER_ROOT}/locks/deployment.lock" ]] ||
    fail 'stage-batch-copy-failure: partial copying changed persistent deployment'

# 激活临时链接创建后中断，首装撤回指针，重装保留旧控制版本。
for signal in INT TERM; do
    signalStatus=130
    [[ "${signal}" != TERM ]] || signalStatus=143
    for installKind in first repeat; do
        TRANSACTION_ROOT="${TEST_ROOT}/install-bundle-temp-${signal}-${installKind}"
        TRANSACTION_BIN="${TEST_ROOT}/install-bundle-temp-${signal}-${installKind}-bin"
        previousTarget=
        if [[ "${installKind}" == repeat ]]; then
            runControl 0 "install-bundle-temp-${signal}-prepare" "${TRANSACTION_ROOT}" \
                "${NATIVE_ROOT}" "${TRANSACTION_BIN}" install --source "${NO_COMPOSE_SOURCE}"
            previousTarget=$(readlink "${TRANSACTION_ROOT}/bundle")
            printf 'keep\n' >"${TRANSACTION_ROOT}/data/sentinel"
        fi
        (
            ln() {
                command ln "$@" || return $?
                if [[ "${*: -1}" == "${PADM_DOCKER_INSTALL_DIR}/.bundle-link."* ]]; then
                    kill -"${PHASE1_BUNDLE_TEMP_SIGNAL}" "${BASHPID:-$$}"
                fi
            }
            export -f ln
            export PHASE1_BUNDLE_TEMP_SIGNAL=${signal}
            runControl "${signalStatus}" "install-bundle-temp-${signal}-${installKind}" \
                "${TRANSACTION_ROOT}" "${NATIVE_ROOT}" "${TRANSACTION_BIN}" \
                install --source "${NO_COMPOSE_SOURCE}" --ref aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
        )
        [[ ! -e "${TRANSACTION_ROOT}/locks/deployment.lock" &&
            -z "$(find "${TRANSACTION_ROOT}/.bundles" -maxdepth 1 -name '.stage.*' -print)" &&
            -z "$(find "${TRANSACTION_ROOT}" -maxdepth 1 -name '.bundle-link.*' -print)" ]] ||
            fail "install-bundle-temp-${signal}-${installKind}: interrupted activation left temporary state"
        if [[ "${installKind}" == repeat ]]; then
            [[ "$(readlink "${TRANSACTION_ROOT}/bundle")" == "${previousTarget}" &&
                "$(<"${TRANSACTION_ROOT}/data/sentinel")" == keep &&
                "$(readlink "${TRANSACTION_BIN}/padm-docker")" == "${TRANSACTION_ROOT}/bundle/install-docker.sh" ]] ||
                fail "install-bundle-temp-${signal}: interrupted activation changed the old deployment"
        else
            [[ ! -e "${TRANSACTION_ROOT}/bundle" && ! -L "${TRANSACTION_ROOT}/bundle" &&
                ! -e "${TRANSACTION_BIN}/padm-docker" ]] ||
                fail "install-bundle-temp-${signal}: interrupted first activation kept installed state"
        fi
    done
done

# 同名普通文件只在本次测试根创建，激活不能删除未知内容。
TRANSACTION_ROOT="${TEST_ROOT}/install-bundle-temp-conflict"
TRANSACTION_BIN="${TEST_ROOT}/install-bundle-temp-conflict-bin"
runControl 0 install-bundle-temp-conflict-prepare "${TRANSACTION_ROOT}" "${NATIVE_ROOT}" \
    "${TRANSACTION_BIN}" install --source "${NO_COMPOSE_SOURCE}"
env PHASE1_PROJECT_ROOT="${PROJECT_ROOT}" PADM_DOCKER_INSTALL_DIR="${TRANSACTION_ROOT}" \
    PHASE1_BUNDLE_TARGET="$(readlink "${TRANSACTION_ROOT}/bundle")" bash -u -c '
        source "$PHASE1_PROJECT_ROOT/install-docker.sh" help
        rm -f -- "$PADM_DOCKER_INSTALL_DIR/bundle"
        temp="$PADM_DOCKER_INSTALL_DIR/.bundle-link.${BASHPID:-$$}"
        printf "keep\n" >"$temp"
        status=0
        dockerActivateBundle "$PHASE1_BUNDLE_TARGET" || status=$?
        [[ "$status" == 1 && -f "$temp" && "$(<"$temp")" == keep &&
            ! -L "$PADM_DOCKER_INSTALL_DIR/bundle" ]]
    ' || fail 'install-bundle-temp-conflict: activation removed an unknown temporary file'

# CLI 完成前收到信号，首装撤销本次指针，重装恢复旧控制版本。
for signal in INT TERM; do
    signalStatus=130
    [[ "${signal}" != TERM ]] || signalStatus=143
    for installKind in first repeat; do
        TRANSACTION_ROOT="${TEST_ROOT}/install-${signal}-${installKind}"
        TRANSACTION_BIN="${TEST_ROOT}/install-${signal}-${installKind}-bin"
        previousTarget=
        if [[ "${installKind}" == repeat ]]; then
            runControl 0 "install-${signal}-prepare" "${TRANSACTION_ROOT}" "${NATIVE_ROOT}" \
                "${TRANSACTION_BIN}" install --source "${NO_COMPOSE_SOURCE}"
            previousTarget=$(readlink "${TRANSACTION_ROOT}/bundle")
            printf 'keep\n' >"${TRANSACTION_ROOT}/data/sentinel"
        fi
        (
            mv() {
                if [[ "${*: -1}" == "${PADM_DOCKER_BIN_DIR}/padm-docker" ]]; then
                    command mv "$@"
                    kill -"${PHASE1_INSTALL_SIGNAL}" "${BASHPID:-$$}"
                    return
                fi
                command mv "$@"
            }
            export -f mv
            export PHASE1_INSTALL_SIGNAL=${signal}
            runControl "${signalStatus}" "install-${signal}-${installKind}" "${TRANSACTION_ROOT}" \
                "${NATIVE_ROOT}" "${TRANSACTION_BIN}" install --source "${NO_COMPOSE_SOURCE}" \
                --ref aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
        )
        [[ ! -e "${TRANSACTION_ROOT}/locks/deployment.lock" ]] ||
            fail "install-${signal}-${installKind}: deployment lock leaked"
        if [[ "${installKind}" == repeat ]]; then
            [[ "$(readlink "${TRANSACTION_ROOT}/bundle")" == "${previousTarget}" &&
                "$(<"${TRANSACTION_ROOT}/data/sentinel")" == keep &&
                "$(readlink "${TRANSACTION_BIN}/padm-docker")" == "${TRANSACTION_ROOT}/bundle/install-docker.sh" ]] ||
                fail "install-${signal}: old deployment was not restored"
        else
            [[ ! -e "${TRANSACTION_ROOT}/bundle" && ! -L "${TRANSACTION_ROOT}/bundle" &&
                ! -e "${TRANSACTION_BIN}/padm-docker" ]] ||
                fail "install-${signal}: first installation kept an active bundle"
        fi
    done
done

# CLI 临时链接创建后中断或读取 inode 失败，不保留本次临时命令。
for failure in INT TERM stat; do
    TRANSACTION_ROOT="${TEST_ROOT}/install-cli-temp-${failure}"
    TRANSACTION_BIN="${TEST_ROOT}/install-cli-temp-${failure}-bin"
    expectedStatus=130
    case "${failure}" in
    TERM) expectedStatus=143 ;;
    stat) expectedStatus=15 ;;
    esac
    (
        ln() {
            command ln "$@" || return $?
            if [[ "${PHASE1_CLI_TEMP_FAILURE}" != stat &&
                "${*: -1}" == "${PADM_DOCKER_BIN_DIR}/.padm-docker."* ]]; then
                kill -"${PHASE1_CLI_TEMP_FAILURE}" "${BASHPID:-$$}"
            fi
        }
        stat() {
            [[ "${PHASE1_CLI_TEMP_FAILURE}" != stat ||
                "${*: -1}" != "${PADM_DOCKER_BIN_DIR}/.padm-docker."* ]] || return 1
            command stat "$@"
        }
        export -f ln stat
        export PHASE1_CLI_TEMP_FAILURE=${failure}
        runControl "${expectedStatus}" "install-cli-temp-${failure}" "${TRANSACTION_ROOT}" \
            "${NATIVE_ROOT}" "${TRANSACTION_BIN}" install --source "${NO_COMPOSE_SOURCE}"
    )
    [[ ! -e "${TRANSACTION_ROOT}/bundle" && ! -L "${TRANSACTION_ROOT}/bundle" &&
        ! -e "${TRANSACTION_BIN}/padm-docker" &&
        ! -e "${TRANSACTION_ROOT}/locks/deployment.lock" &&
        -z "$(find "${TRANSACTION_BIN}" -maxdepth 1 -name '.padm-docker.*' -print)" ]] ||
        fail "install-cli-temp-${failure}: temporary command or installed pointer leaked"
done

# 激活指针已移动但安装尚未返回时，仍使用提前登记的精确目标恢复。
TRANSACTION_ROOT="${TEST_ROOT}/install-activation"
TRANSACTION_BIN="${TEST_ROOT}/install-activation-bin"
mkdir -p -- "${TRANSACTION_BIN}"
ln -s "${TRANSACTION_ROOT}/bundle/install-docker.sh" "${TRANSACTION_BIN}/padm-docker"
(
    mv() {
        if [[ "${*: -1}" == "${PADM_DOCKER_INSTALL_DIR}/bundle" ]]; then
            command mv "$@"
            kill -TERM "${BASHPID:-$$}"
            return
        fi
        command mv "$@"
    }
    export -f mv
    runControl 143 install-activation "${TRANSACTION_ROOT}" "${NATIVE_ROOT}" "${TRANSACTION_BIN}" \
        install --source "${NO_COMPOSE_SOURCE}"
)
[[ ! -e "${TRANSACTION_ROOT}/bundle" && ! -L "${TRANSACTION_ROOT}/bundle" &&
    -L "${TRANSACTION_BIN}/padm-docker" &&
    "$(readlink "${TRANSACTION_BIN}/padm-docker")" == "${TRANSACTION_ROOT}/bundle/install-docker.sh" &&
    ! -e "${TRANSACTION_ROOT}/locks/deployment.lock" ]] ||
    fail 'install-activation: exact activation cleanup or old CLI preservation failed'

# 中断前本次指针或命令被替换时，不删除用户的新状态。
for installKind in first repeat; do
    TRANSACTION_ROOT="${TEST_ROOT}/install-changed-${installKind}"
    TRANSACTION_BIN="${TEST_ROOT}/install-changed-${installKind}-bin"
    if [[ "${installKind}" == repeat ]]; then
        runControl 0 install-changed-prepare "${TRANSACTION_ROOT}" "${NATIVE_ROOT}" \
            "${TRANSACTION_BIN}" install --source "${NO_COMPOSE_SOURCE}"
    fi
    (
        mv() {
            if [[ "${*: -1}" == "${PADM_DOCKER_BIN_DIR}/padm-docker" ]]; then
                command mv "$@"
                rm -f -- "${PADM_DOCKER_INSTALL_DIR}/bundle" "${PADM_DOCKER_BIN_DIR}/padm-docker"
                printf 'user-bundle\n' >"${PADM_DOCKER_INSTALL_DIR}/bundle"
                printf 'user-command\n' >"${PADM_DOCKER_BIN_DIR}/padm-docker"
                kill -TERM "${BASHPID:-$$}"
                return
            fi
            command mv "$@"
        }
        export -f mv
        runControl 143 "install-changed-${installKind}" "${TRANSACTION_ROOT}" "${NATIVE_ROOT}" \
            "${TRANSACTION_BIN}" install --source "${NO_COMPOSE_SOURCE}" \
            --ref aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    )
    [[ "$(<"${TRANSACTION_ROOT}/bundle")" == user-bundle &&
        "$(<"${TRANSACTION_BIN}/padm-docker")" == user-command &&
        ! -e "${TRANSACTION_ROOT}/locks/deployment.lock" ]] ||
        fail "install-changed-${installKind}: interrupted cleanup changed user state"
done

runControl 0 status-without-configuration "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" status
grep -q '^configured=no$' "${CONTROL_LOG}" || fail 'status did not expose missing configuration state'
for operation in up down restart logs; do
    runControl 14 "${operation}-without-compose" "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" "${operation}"
done

CONFLICT_NATIVE="${TEST_ROOT}/native-conflict"
CONFLICT_DOCKER="${TEST_ROOT}/docker-conflict"
mkdir -p "${CONFLICT_NATIVE}"
printf 'native\n' >"${CONFLICT_NATIVE}/mode"
runControl 11 native-conflict "${CONFLICT_DOCKER}" "${CONFLICT_NATIVE}" "${TEST_ROOT}/conflict-bin" install --source "${PROJECT_ROOT}"
[[ ! -e "${CONFLICT_DOCKER}" ]] || fail 'native conflict wrote Docker state'

RESIDUE_NATIVE="${TEST_ROOT}/native-residue"
RESIDUE_DOCKER="${TEST_ROOT}/docker-native-residue"
mkdir -p "${RESIDUE_NATIVE}"
printf 'unknown\n' >"${RESIDUE_NATIVE}/residue"
runControl 11 native-residue "${RESIDUE_DOCKER}" "${RESIDUE_NATIVE}" "${TEST_ROOT}/residue-bin" \
    install --source "${PROJECT_ROOT}"
[[ ! -e "${RESIDUE_DOCKER}" ]] || fail 'unknown native residue wrote Docker state'

AMBIGUOUS_ROOT="${TEST_ROOT}/ambiguous"
mkdir -p "${AMBIGUOUS_ROOT}"
printf 'unknown\n' >"${AMBIGUOUS_ROOT}/residue"
runControl 11 ambiguous-root "${AMBIGUOUS_ROOT}" "${NATIVE_ROOT}" "${TEST_ROOT}/ambiguous-bin" install --source "${PROJECT_ROOT}"
[[ "$(<"${AMBIGUOUS_ROOT}/residue")" == "unknown" ]] || fail 'ambiguous state was modified'
[[ ! -e "${AMBIGUOUS_ROOT}/mode" ]] || fail 'ambiguous state received a mode marker'

# 初始化部分失败后，保留归属标记并允许下一次完整安装恢复。
RETRY_ROOT="${TEST_ROOT}/initialize-retry"
RETRY_BIN="${TEST_ROOT}/initialize-retry-bin"
(
    mkdir() {
        [[ "$*" != "-- ${PADM_DOCKER_INSTALL_DIR}/config" ]] || return 1
        command mkdir "$@"
    }
    export -f mkdir
    runControl 15 initialize-failure "${RETRY_ROOT}" "${NATIVE_ROOT}" "${RETRY_BIN}" \
        install --source "${NO_COMPOSE_SOURCE}"
)
[[ "$(<"${RETRY_ROOT}/mode")" == docker && -d "${RETRY_ROOT}/.bundles" &&
    ! -e "${RETRY_ROOT}/config" ]] || fail 'initialization failure lost its managed state'
runControl 0 initialize-retry "${RETRY_ROOT}" "${NATIVE_ROOT}" "${RETRY_BIN}" \
    install --source "${NO_COMPOSE_SOURCE}"
[[ -d "${RETRY_ROOT}/config" && -L "${RETRY_ROOT}/bundle" &&
    -L "${RETRY_BIN}/padm-docker" ]] || fail 'retry did not finish initialization'

# 写入归属标记前中断，只清理本次临时文件，并允许同根重试。
for signal in INT TERM; do
    INTERRUPTED_ROOT="${TEST_ROOT}/initialize-${signal}"
    INTERRUPTED_BIN="${TEST_ROOT}/initialize-${signal}-bin"
    signalStatus=130
    [[ "${signal}" != TERM ]] || signalStatus=143
    (
        chmod() {
            if [[ "$1" == 0640 && "${2:-}" == "${PADM_DOCKER_INSTALL_DIR}/.mode."* ]]; then
                kill -"${PHASE1_INITIALIZE_SIGNAL}" "${BASHPID:-$$}"
            fi
            command chmod "$@"
        }
        export -f chmod
        export PHASE1_INITIALIZE_SIGNAL=${signal}
        runControl "${signalStatus}" "initialize-${signal}" "${INTERRUPTED_ROOT}" \
            "${NATIVE_ROOT}" "${INTERRUPTED_BIN}" install --source "${NO_COMPOSE_SOURCE}"
    )
    [[ ! -e "${INTERRUPTED_ROOT}/mode" &&
        ! -e "${INTERRUPTED_ROOT}/locks/deployment.lock" &&
        -z "$(find "${INTERRUPTED_ROOT}" -maxdepth 1 -name '.mode.*' -print)" ]] ||
        fail "initialize-${signal}: interruption left bootstrap residue"
    runControl 0 "initialize-${signal}-retry" "${INTERRUPTED_ROOT}" "${NATIVE_ROOT}" \
        "${INTERRUPTED_BIN}" install --source "${NO_COMPOSE_SOURCE}"
    [[ -L "${INTERRUPTED_ROOT}/bundle" && -L "${INTERRUPTED_BIN}/padm-docker" ]] ||
        fail "initialize-${signal}: retry did not finish installation"
done

for failureMode in daemon-fail rootless; do
    export FAKE_DOCKER_MODE=${failureMode}
    failedRoot="${TEST_ROOT}/host-${failureMode}"
    runControl 10 "host-${failureMode}" "${failedRoot}" "${NATIVE_ROOT}" "${TEST_ROOT}/host-bin" install --source "${PROJECT_ROOT}"
    [[ ! -e "${failedRoot}" ]] || fail "${failureMode} preflight wrote state"
done
unset FAKE_DOCKER_MODE

# 每次预检只读一次 daemon，拒绝损坏字段，后续调用必须重新查询。
(
    export PATH="${MOCK_BIN}:${PATH}" DOCKER_HOST=
    source "${PROJECT_ROOT}/docker/lib/bootstrap.sh"
    : >"${DOCKER_CALL_LOG}"
    dockerHostPreflight || fail 'single-info: valid daemon was rejected'
    [[ "$(grep -c '^info' "${DOCKER_CALL_LOG}")" == 1 &&
        "$(<"${DOCKER_CALL_LOG}")" == 'info --format {{json .}}' ]] ||
        fail 'single-info: preflight queried daemon more than once'
    for FAKE_DOCKER_INFO in '' not-json null '[]' '{}' \
        '{"OSType":"linux"} {"Architecture":"x86_64"} {"SecurityOptions":[]}' \
        '{"OSType":1,"Architecture":"x86_64","SecurityOptions":[]}' \
        '{"OSType":"windows","Architecture":"x86_64","SecurityOptions":[]}' \
        '{"OSType":"linux","Architecture":null,"SecurityOptions":[]}' \
        '{"OSType":"linux","Architecture":"arm64","SecurityOptions":[]}' \
        '{"OSType":"linux","Architecture":"riscv64","SecurityOptions":[]}' \
        '{"OSType":"linux","Architecture":"x86_64"}' \
        '{"OSType":"linux","Architecture":"x86_64","SecurityOptions":null}' \
        '{"OSType":"linux","Architecture":"x86_64","SecurityOptions":{}}' \
        '{"OSType":"linux","Architecture":"x86_64","SecurityOptions":"rootful"}' \
        '{"OSType":"linux","Architecture":"x86_64","SecurityOptions":["name=Rootless"]}'; do
        export FAKE_DOCKER_INFO
        if dockerHostPreflight >"${CONTROL_LOG}" 2>&1; then
            fail "single-info: invalid daemon information accepted: ${FAKE_DOCKER_INFO}"
        fi
    done
    unset FAKE_DOCKER_INFO
    export FAKE_DOCKER_MODE=daemon-fail
    if dockerHostPreflight >"${CONTROL_LOG}" 2>&1; then
        fail 'single-info: preflight reused stale daemon information'
    fi
    unset FAKE_DOCKER_MODE
    export FAKE_UNAME_ARCH=aarch64 FAKE_DAEMON_ARCH=arm64
    dockerHostPreflight || fail 'single-info: matching arm64 daemon was rejected'
) || fail 'single-info preflight checks failed'

export FAKE_DOCKER_MODE=active
runControl 11 unlabeled-active-containers "${TEST_ROOT}/active-without-state" "${NATIVE_ROOT}" \
    "${TEST_ROOT}/active-bin" install --source "${PROJECT_ROOT}"
[[ ! -e "${TEST_ROOT}/active-without-state" ]] || fail 'unlabeled active deployment wrote state'
runControl 15 status-unlabeled-active "${TEST_ROOT}/active-status-without-state" "${NATIVE_ROOT}" \
    "${TEST_ROOT}/active-status-bin" status
[[ ! -e "${TEST_ROOT}/active-status-without-state" ]] || fail 'status on an unlabeled active deployment wrote state'
unset FAKE_DOCKER_MODE

export FAKE_COMPOSE_VERSION=v1.29.2
runControl 10 compose-v1 "${TEST_ROOT}/compose-v1" "${NATIVE_ROOT}" "${TEST_ROOT}/compose-v1-bin" install --source "${PROJECT_ROOT}"
[[ ! -e "${TEST_ROOT}/compose-v1" ]] || fail 'Compose v1 preflight wrote state'
unset FAKE_COMPOSE_VERSION

export FAKE_COMPOSE_VERSION=5.6.0
runControl 0 compose-v5 "${TEST_ROOT}/compose-v5" "${NATIVE_ROOT}" "${TEST_ROOT}/compose-v5-bin" install --source "${PROJECT_ROOT}"
[[ -f "${TEST_ROOT}/compose-v5/mode" ]] || fail 'Compose v5 preflight did not initialize state'
unset FAKE_COMPOSE_VERSION

export FAKE_UNAME_ARCH=riscv64
runControl 10 unsupported-arch "${TEST_ROOT}/bad-arch" "${NATIVE_ROOT}" "${TEST_ROOT}/bad-arch-bin" install --source "${PROJECT_ROOT}"
[[ ! -e "${TEST_ROOT}/bad-arch" ]] || fail 'unsupported architecture preflight wrote state'
unset FAKE_UNAME_ARCH

INVALID_REF_ROOT="${TEST_ROOT}/invalid-ref"
runControl 2 invalid-ref "${INVALID_REF_ROOT}" "${NATIVE_ROOT}" "${TEST_ROOT}/invalid-ref-bin" \
    install --source "${PROJECT_ROOT}" --ref not-a-commit
[[ ! -e "${INVALID_REF_ROOT}" ]] || fail 'invalid ref wrote state'

LOCK_ROOT="${TEST_ROOT}/locked"
mkdir -p "${LOCK_ROOT}/locks/deployment.lock"
printf '%s\n' "$$" >"${LOCK_ROOT}/locks/deployment.lock/pid"
PADM_DOCKER_LOCK_TIMEOUT=0 runControl 12 deployment-lock "${LOCK_ROOT}" "${NATIVE_ROOT}" "${TEST_ROOT}/lock-bin" install --source "${PROJECT_ROOT}"

# 无 PID 的过期锁含残留文件时，清理失败也必须遵守超时。
ORPHAN_LOCK_ROOT="${TEST_ROOT}/orphan-lock"
mkdir -p "${ORPHAN_LOCK_ROOT}/locks/deployment.lock"
printf 'keep\n' >"${ORPHAN_LOCK_ROOT}/locks/deployment.lock/residual"
touch -d '10 seconds ago' "${ORPHAN_LOCK_ROOT}/locks/deployment.lock"
lockStatus=0
PADM_DOCKER_INSTALL_DIR="${ORPHAN_LOCK_ROOT}" PADM_DOCKER_LOCK_TIMEOUT=0 \
    timeout 3 bash -c 'source "$1/docker/lib/bootstrap.sh"; dockerAcquireDeploymentLock' \
    bash "${PROJECT_ROOT}" >"${CONTROL_LOG}" 2>&1 || lockStatus=$?
[[ "${lockStatus}" == 1 ]] || fail "orphan-lock: expected timeout failure, got ${lockStatus}"
grep -q '等待 Docker 部署锁超时' "${CONTROL_LOG}" || fail 'orphan-lock: timeout diagnostic missing'
[[ "$(<"${ORPHAN_LOCK_ROOT}/locks/deployment.lock/residual")" == keep ]] || fail 'orphan-lock: removed unknown file'

LINK_LOCK_ROOT="${TEST_ROOT}/link-lock"
LINK_LOCK_TARGET="${TEST_ROOT}/external-lock"
mkdir -p "${LINK_LOCK_ROOT}/locks" "${LINK_LOCK_TARGET}"
printf '99999999\n' >"${LINK_LOCK_TARGET}/pid"
ln -s "${LINK_LOCK_TARGET}" "${LINK_LOCK_ROOT}/locks/deployment.lock"
lockStatus=0
PADM_DOCKER_INSTALL_DIR="${LINK_LOCK_ROOT}" PADM_DOCKER_LOCK_TIMEOUT=0 \
    bash -c 'source "$1/docker/lib/bootstrap.sh"; dockerAcquireDeploymentLock' \
    bash "${PROJECT_ROOT}" >"${CONTROL_LOG}" 2>&1 || lockStatus=$?
[[ "${lockStatus}" == 1 && -L "${LINK_LOCK_ROOT}/locks/deployment.lock" &&
    "$(<"${LINK_LOCK_TARGET}/pid")" == 99999999 ]] || fail 'lock symlink changed external state'
PADM_DOCKER_INSTALL_DIR="${TEST_ROOT}/released-lock" PADM_DOCKER_LOCK_TIMEOUT=1 \
    timeout 3 bash -c '
        source "$1/docker/lib/bootstrap.sh"
        # 此项只验证路径消失后的重试，外层真实超时负责阻止死循环。
        unset SECONDS
        SECONDS=0
        sleep() {
            :
        }
        raced=false
        mkdir() {
            if [[ "$*" == "-- ${PADM_DOCKER_INSTALL_DIR}/locks/deployment.lock" && "$raced" == false ]]; then
                raced=true
                return 1
            fi
            command mkdir "$@"
        }
        dockerAcquireDeploymentLock && dockerReleaseDeploymentLock &&
            [[ "$raced" == true && ! -e "${PADM_DOCKER_INSTALL_DIR}/locks/deployment.lock" ]]
    ' bash "${PROJECT_ROOT}" || fail 'released lock was treated as an unsafe path'

BROKEN_SOURCE="${TEST_ROOT}/broken-source"
copyBundleFixture "${BROKEN_SOURCE}"
rm -f -- "${BROKEN_SOURCE}/docker/lib/lifecycle.sh"
runControl 13 broken-bundle "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" install --source "${BROKEN_SOURCE}"
[[ "$(readlink "${DOCKER_ROOT}/bundle")" == "${bundleBefore}" ]] || fail 'failed bundle refresh changed the active bundle'
[[ "$(<"${DOCKER_ROOT}/data/sentinel")" == "keep" ]] || fail 'failed bundle refresh changed persistent data'

for missing in docker/lib/reality-targets.sh docker/lib/reality-monitor.sh shell/core/runtime.sh shell/core/reality_targets.sh shell/core/reality_verify.sh shell/core/cores.sh shell/core/locale.sh \
    docker/lib/schedule.sh docker/lib/geo.sh docker/lib/control-sync.sh docker/lib/control.sh \
    docker/lib/ssh-source.py docker/lib/ssh-source-client.py docker/lib/ssh-journal.py \
    docker/lib/ssh-runtime.sh docker/lib/ssh-runtime.py docker/lib/ssh-collector.py \
    docker/lib/port-hopping-probe.py docker/lib/port-hopping-supervisor.py docker/lib/recovery.py \
    docker/lib/wireguard.sh docker/lib/wireguard-config.py docker/images/net/tun-resources.py; do
    incompleteSource="${TEST_ROOT}/incomplete-${missing//\//-}"
    copyBundleFixture "${incompleteSource}"
    rm -f -- "${incompleteSource}/${missing}"
    (
        source "${PROJECT_ROOT}/install-docker.sh" help
        ! dockerEntryBundleModulesPresent "${incompleteSource}" &&
            ! dockerBundleSourceIsComplete "${incompleteSource}"
    ) || fail "incomplete module passed a bundle gate: ${missing}"
    runControl 13 incomplete-target-module "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" \
        install --source "${incompleteSource}"
    [[ "$(readlink "${DOCKER_ROOT}/bundle")" == "${bundleBefore}" ]] ||
        fail 'incomplete target module changed the active bundle'
done

(
    source "${PROJECT_ROOT}/install-docker.sh" help
    legacySource="${TEST_ROOT}/legacy-without-recovery"
    copyBundleFixture "${legacySource}"
    rm -- "${legacySource}/docker/lib/recovery.py"
    printf '#!/usr/bin/env bash\n' >"${legacySource}/docker/lib/lifecycle.sh"
    dockerEntryBundleModulesPresent "${legacySource}" &&
        dockerBundleSourceIsComplete "${legacySource}"
) || fail '不引用灾备 helper 的旧包被拒绝'

(
    source "${PROJECT_ROOT}/install-docker.sh" help
    legacySource="${TEST_ROOT}/legacy-without-locale"
    copyBundleFixture "${legacySource}"
    rm -- "${legacySource}/shell/core/locale.sh"
    printf '#!/usr/bin/env bash\n' >"${legacySource}/docker/lib/menu.sh"
    dockerEntryBundleModulesPresent "${legacySource}" &&
        dockerBundleSourceIsComplete "${legacySource}"
) || fail '不引用共享菜单绘制器的旧包被拒绝'

(
    source "${PROJECT_ROOT}/install-docker.sh" help
    linkedSource="${TEST_ROOT}/linked-locale"
    copyBundleFixture "${linkedSource}"
    rm -- "${linkedSource}/shell/core/locale.sh"
    ln -s -- "${PROJECT_ROOT}/shell/core/locale.sh" "${linkedSource}/shell/core/locale.sh"
    ! dockerEntryBundleModulesPresent "${linkedSource}" &&
        ! dockerBundleSourceIsComplete "${linkedSource}"
) || fail '共享菜单绘制器链接通过 bundle 校验'

(
    source "${PROJECT_ROOT}/install-docker.sh" help
    # 二进制源码中的引用仍要求依赖，枚举工具失败不能被视作无引用。
    binarySource="${TEST_ROOT}/binary-services-source"
    copyBundleFixture "${binarySource}"
    printf 'before\0/renewal.sh"\0after\n' >"${binarySource}/docker/lib/services.sh"
    dockerBundleSourceIsComplete "${binarySource}" || fail 'binary reference lost a complete source'
    rm -- "${binarySource}/docker/lib/renewal.sh"
    ! dockerBundleSourceIsComplete "${binarySource}" || fail 'binary reference accepted a missing dependency'
    printf 'no optional module reference\n' >"${binarySource}/docker/lib/services.sh"
    dockerBundleSourceIsComplete "${binarySource}" || fail 'no-match scan rejected an optional-free source'
    cp -- "${PROJECT_ROOT}/docker/lib/renewal.sh" "${binarySource}/docker/lib/renewal.sh"
    grep() {
        [[ "${1:-}" != -aoF ]] || {
            printf '/renewal.sh"\n'
            return 2
        }
        command grep "$@"
    }
    ! dockerBundleSourceIsComplete "${binarySource}" || fail 'reference scan failure was accepted'
) || fail 'bundle reference scan contract failed'

# 新能力包必须完整携带清单和资源；缺省旧包不要求模板资源。
for missing in shell/core/static_site_renderer.sh assets/static-sites/sites.sha256 \
    assets/static-sites/sites/docs/backups-and-exports.html; do
    incompleteSource="${TEST_ROOT}/incomplete-template-${missing//\//-}"
    copyBundleFixture "${incompleteSource}"
    rm -f -- "${incompleteSource}/${missing}"
    (
        source "${PROJECT_ROOT}/install-docker.sh" help
        ! dockerBundleSourceIsComplete "${incompleteSource}"
    ) || fail "incomplete template passed a bundle gate: ${missing}"
    runControl 13 incomplete-template "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" \
        install --source "${incompleteSource}"
    [[ "$(readlink "${DOCKER_ROOT}/bundle")" == "${bundleBefore}" ]] ||
        fail 'incomplete template changed the active bundle'
done

# 三类失败逐项取证，不能让首个失败掩盖其它边界。
boundaryFailures=0
for scope in root locks lock; do
    boundaryRoot="${TEST_ROOT}/bootstrap-enumeration-${scope}"
    boundaryBin="${TEST_ROOT}/bootstrap-enumeration-${scope}-bin"
    boundaryPath=${boundaryRoot}
    mkdir -p "${boundaryRoot}/locks/deployment.lock"
    case "${scope}" in
    root) printf 'keep\n' >"${boundaryRoot}/residue" ;;
    locks)
        boundaryPath="${boundaryRoot}/locks"
        printf 'keep\n' >"${boundaryPath}/residue"
        ;;
    lock)
        boundaryPath="${boundaryRoot}/locks/deployment.lock"
        printf 'keep\n' >"${boundaryPath}/residue"
        ;;
    esac
    if (
        find() {
            [[ "$*" != "${PHASE1_ENUMERATION_PATH} -mindepth 1 -maxdepth 1 -print" ]] || return 1
            command find "$@"
        }
        export -f find
        export PHASE1_ENUMERATION_PATH=${boundaryPath}
        runControl 11 "bootstrap-enumeration-${scope}" "${boundaryRoot}" "${NATIVE_ROOT}" \
            "${boundaryBin}" install --source "${NO_COMPOSE_SOURCE}"
        [[ "$(<"${boundaryPath}/residue")" == keep && ! -e "${boundaryRoot}/mode" &&
            ! -L "${boundaryRoot}/bundle" && ! -L "${boundaryBin}/padm-docker" ]] ||
            fail "bootstrap-enumeration-${scope}: failed enumeration claimed unknown state"
    ); then
        :
    else
        printf 'docker-phase1-boundary-fail: bootstrap-enumeration-%s\n' "${scope}" >&2
        boundaryFailures=$((boundaryFailures + 1))
    fi
done

if (
    source "${PROJECT_ROOT}/install-docker.sh" help
    export PADM_DOCKER_INSTALL_DIR="${DOCKER_ROOT}" PADM_NATIVE_INSTALL_DIR="${NATIVE_ROOT}"
    export PADM_DOCKER_BIN_DIR="${CLI_DIR}" PATH="${MOCK_BIN}:${PATH}"
    stageFailureSource="${TEST_ROOT}/stage-enumeration-source"
    copyBundleFixture "${stageFailureSource}"
    printf 'keep source document\n' >"${stageFailureSource}/documents/docker-enumeration.md"
    stageFindCount="${TEST_ROOT}/stage-enumeration-count"
    find() {
        if [[ "$*" == "${stageFailureSource}/documents -maxdepth 1 -type f -name docker*.md -print" ]]; then
            count=$(<"${stageFindCount}")
            count=$((count + 1))
            printf '%s\n' "${count}" >"${stageFindCount}"
            [[ "${count}" != 2 ]] || return 1
        fi
        command find "$@"
    }
    printf '0\n' >"${stageFindCount}"
    status=0
    dockerMain install --source "${stageFailureSource}" \
        --ref aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa >"${CONTROL_LOG}" 2>&1 || status=$?
    [[ "${status}" == 13 && "$(readlink "${DOCKER_ROOT}/bundle")" == "${bundleBefore}" &&
        "$(<"${DOCKER_ROOT}/data/sentinel")" == keep &&
        ! -e "${DOCKER_ROOT}/locks/deployment.lock" &&
        -z "$(command find "${DOCKER_ROOT}/.bundles" -maxdepth 1 -name '.stage.*' -print)" ]] ||
        fail 'stage-enumeration: failed copying enumeration was committed'
); then
    :
else
    printf 'docker-phase1-boundary-fail: stage-enumeration\n' >&2
    boundaryFailures=$((boundaryFailures + 1))
fi

for signal in INT TERM; do
    boundaryRoot="${TEST_ROOT}/lock-pid-${signal}"
    boundaryBin="${TEST_ROOT}/lock-pid-${signal}-bin"
    signalStatus=130
    [[ "${signal}" != TERM ]] || signalStatus=143
    if (
        chmod() {
            command chmod "$@" || return $?
            if [[ "$1" == 0640 && "${2:-}" == "${PADM_DOCKER_INSTALL_DIR}/locks/deployment.lock/pid" ]]; then
                kill -"${PHASE1_LOCK_PID_SIGNAL}" "${BASHPID:-$$}"
            fi
        }
        export -f chmod
        export PHASE1_LOCK_PID_SIGNAL=${signal}
        runControl "${signalStatus}" "lock-pid-${signal}" "${boundaryRoot}" "${NATIVE_ROOT}" \
            "${boundaryBin}" install --source "${NO_COMPOSE_SOURCE}"
        [[ ! -e "${boundaryRoot}/mode" && ! -L "${boundaryRoot}/bundle" &&
            ! -L "${boundaryBin}/padm-docker" && ! -e "${boundaryRoot}/locks/deployment.lock" ]] ||
            fail "lock-pid-${signal}: interrupted acquisition left its recorded lock"
    ); then
        :
    else
        printf 'docker-phase1-boundary-fail: lock-pid-%s\n' "${signal}" >&2
        boundaryFailures=$((boundaryFailures + 1))
    fi
done
[[ "${boundaryFailures}" == 0 ]] || fail "new installation boundaries failed: ${boundaryFailures}"

COMPOSE_SOURCE="${TEST_ROOT}/compose-source"
copyBundleFixture "${COMPOSE_SOURCE}"
printf 'services: {}\n' >"${COMPOSE_SOURCE}/docker/compose.yaml"
runControl 0 install-compose-fixture "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" install --source "${COMPOSE_SOURCE}"
cat >"${DOCKER_ROOT}/deployment.json" <<'EOF'
{
  "schema_version": 1,
  "mode": "docker",
  "padm_version": "test",
  "core": {"type": "xray"},
  "host_integrations": [],
  "compose": {"project": "padm-docker", "profiles": ["core-xray"]}
}
EOF
cat >"${DOCKER_ROOT}/images.env" <<EOF
PADM_XRAY_IMAGE=ghcr.io/example/padm-xray:test@sha256:$(printf '1%.0s' {1..64})
PADM_DOCKER_ROOT=${DOCKER_ROOT}
EOF
printf '{"name":"padm-docker","services":{}}\n' >"${DOCKER_ROOT}/compose.json"
: >"${DOCKER_CALL_LOG}"
runControl 0 compose-status "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" status
runControl 0 compose-up "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" up
runControl 0 compose-down "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" down
runControl 0 compose-restart "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" restart
runControl 0 compose-logs "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" logs --tail 5
grep -q ' ps$' "${DOCKER_CALL_LOG}" || fail 'status did not call Compose ps'
grep -q ' up -d --remove-orphans$' "${DOCKER_CALL_LOG}" || fail 'up did not remove Compose orphans'
grep -q ' down --remove-orphans$' "${DOCKER_CALL_LOG}" || fail 'down did not remove Compose orphans'
grep -q ' restart$' "${DOCKER_CALL_LOG}" || fail 'restart did not call Compose restart'
grep -q ' logs --tail 5$' "${DOCKER_CALL_LOG}" || fail 'logs arguments were not forwarded'

# 镜像和挂载根只取受管 env-file，隔离不能清空调用者环境。
(
    export PADM_DOCKER_ROOT=/outside/root PADM_NET_ROOT=/outside/net \
        PADM_XRAY_IMAGE=outside:xray PADM_SINGBOX_IMAGE=outside:sing-box \
        PADM_NGINX_IMAGE=outside:nginx PADM_OPS_IMAGE=outside:ops PADM_NET_IMAGE=outside:net
    FAKE_DOCKER_MODE=compose-env-isolation runControl 0 compose-env-isolation \
        "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" status
    [[ "${PADM_DOCKER_ROOT}" == /outside/root && "${PADM_XRAY_IMAGE}" == outside:xray ]] ||
        fail 'Compose 隔离改变了调用者环境'
)

# 使用生产 Compose 入口核验有界执行，不只断言调用方设置了超时变量。
DOCKER_COMPOSE_TIMEOUT=10 runControl 0 compose-bounded "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" status
for invalidTimeout in 0 31 invalid; do
    DOCKER_COMPOSE_TIMEOUT=${invalidTimeout} runControl 2 compose-invalid-timeout \
        "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" status
done
started=${SECONDS}
FAKE_DOCKER_MODE=compose-slow DOCKER_COMPOSE_TIMEOUT=1 \
    runControl 14 compose-timeout "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" status
((SECONDS - started < 6)) || fail 'bounded Compose command did not terminate promptly'

runControl 0 uninstall "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" uninstall
[[ ! -e "${CLI_DIR}/padm-docker" && ! -L "${CLI_DIR}/padm-docker" ]] || fail 'uninstall kept the CLI link'
[[ "$(<"${DOCKER_ROOT}/data/sentinel")" == "keep" ]] || fail 'uninstall removed persistent data'
[[ "$(<"${DOCKER_ROOT}/mode")" == "docker" ]] || fail 'uninstall removed the mode marker'
runControl 0 repeat-uninstall "${DOCKER_ROOT}" "${NATIVE_ROOT}" "${CLI_DIR}" uninstall

if grep -ERn 'docker[[:space:]]+build' \
    "${PROJECT_ROOT}/install-docker.sh" "${PROJECT_ROOT}/docker/lib" >/dev/null; then
    fail 'Docker control path contains a build command'
fi
grep -Fq 'docker-ce' "${PROJECT_ROOT}/install-docker.sh" || fail 'Docker installer lacks Docker CE packages'
grep -Fq 'docker-compose-plugin' "${PROJECT_ROOT}/install-docker.sh" ||
    fail 'Docker installer lacks the Compose v2 plugin'
grep -Fq '是否使用 Docker 官方软件源安装' "${PROJECT_ROOT}/install-docker.sh" ||
    fail 'Docker installer lacks the explicit confirmation prompt'
if grep -Fq 'get.docker.com' "${PROJECT_ROOT}/install-docker.sh"; then
    fail 'Docker installer uses the convenience script'
fi

printf 'docker-phase1-regression-ok\n'
