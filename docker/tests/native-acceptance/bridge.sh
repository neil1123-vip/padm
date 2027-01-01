#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

if [[ "$#" != 1 || ( "$1" != before && "$1" != after && ( "$1" != daemon || ! -f /.dockerenv ) ) ]]; then
    printf '用法: bash bridge.sh before|after\n' >&2
    exit 2
fi
phase=$1
base=$(pwd -P)
projectRoot=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)
if [[ "${base}" != /var/lib/padm-native-acceptance/work || "${EUID}" != 0 ||
    "${DOCKER_HOST:-}" != "unix://${base}/bridge.sock" || ! -S "${base}/bridge.sock" ||
    -L "${base}/bridge.sock" || "$(readlink /proc/self/ns/net)" == "$(readlink /proc/1/ns/net)" ]]; then
    printf 'bridge 验收需要独立网络命名空间和专用 Docker socket\n' >&2
    exit 2
fi

stateRoot=${base}/bridge
export PADM_DOCKER_INSTALL_DIR=${stateRoot}/deployment PADM_DOCKER_BIN_DIR=${stateRoot}/bin
export PADM_NATIVE_INSTALL_DIR=${stateRoot}/native PADM_DOCKER_SYSTEMD_DIR=${stateRoot}/units
export TMPDIR=${stateRoot}/tmp PYTHONDONTWRITEBYTECODE=1 PADM_DOCKER_SKIP_CHOWN=0 GIT_OPTIONAL_LOCKS=0
unset DOCKER_CONTEXT PYTHONOPTIMIZE HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy

if [[ "${phase}" == before ]]; then
    python3 -B "${projectRoot}/docker/tests/native-acceptance/bridge.py" prepare
    (
        # 只播种本地夹具，不注册宿主调度，也不使用外部发布输入。
        # shellcheck source=/dev/null
        source "${projectRoot}/install-docker.sh" help
        fixtureSpec=${stateRoot}/spec.json
        dockerHostPreflight
        dockerAssertInstallAllowed
        dockerAcquireDeploymentLock
        cleanupSeed() {
            local status=$?
            set +e
            dockerCleanupConfigurationCandidate
            dockerCleanupStagedBundle
            dockerReleaseDeploymentLock
            exit "${status}"
        }
        trap cleanupSeed EXIT
        dockerInitializeStateRoot
        dockerInstallBundle "${projectRoot}"
        dockerInstallCli
        dockerRequireInstalledBundle
        dockerConfigureSpecValidate "${fixtureSpec}"
        cp -a -- "${stateRoot}/secrets/." "${PADM_DOCKER_INSTALL_DIR}/secrets/"
        dockerHostIntegrationInputsValidate "${fixtureSpec}"
        dockerConfigurePortsAvailable "${fixtureSpec}"
        dockerCreateConfigurationCandidate
        dockerGenerateCandidate "${fixtureSpec}" "${DOCKER_CONFIG_CANDIDATE}"
        dockerValidateCandidate "${DOCKER_CONFIG_CANDIDATE}/config/spec.json" "${DOCKER_CONFIG_CANDIDATE}"
        dockerBackupConfiguration
        dockerInstallCandidate "${DOCKER_CONFIG_CANDIDATE}" "${DOCKER_CONFIG_BACKUP}"
        dockerEnsureRuntimeDataPermissions
        dockerComposeRun up -d --wait --wait-timeout 90
        # 事务状态随后由生产清理函数读取。
        # shellcheck disable=SC2034
        DOCKER_CONFIG_SWITCHED=0
        dockerManagedSpecMatchesDeployment "${PADM_DOCKER_INSTALL_DIR}/config/spec.json" \
            "${PADM_DOCKER_INSTALL_DIR}/deployment.json" "${PADM_DOCKER_INSTALL_DIR}/images.env"
        dockerCleanupConfigurationCandidate
        dockerCleanupStagedBundle
        dockerReleaseDeploymentLock
        trap - EXIT
    ) >"${stateRoot}/seed.log" 2>&1
fi

exec python3 -B "${projectRoot}/docker/tests/native-acceptance/bridge.py" "${phase}"
