#!/usr/bin/env bash

regressionLoadInstallFunctions() {
    eval "$(awk '
        /^scriptTmpPath\(\)/ { capture = 1 }
        /^loadScriptModules\(\)/ { capture = 0 }
        capture { print }
    ' "${PROJECT_ROOT}/install.sh")"
}

regressionConfigureInstallRefreshFixture() {
    SCRIPT_DIR=$1
    REPO_ARCHIVE_DIR=padm-main
    SCRIPT_REF_FILE="${SCRIPT_DIR}/.padm-ref"
    SCRIPT_EXPECTED_REF_FILE="${SCRIPT_DIR}/.padm-entry-ref"
    SCRIPT_MANIFEST_FILE="${SCRIPT_DIR}/.padm-module-manifest"
    REPO_ZIP_URL=fixture.tar.gz
}

regressionCreateInstallModuleFixture() {
    local fixtureDir=$1
    mkdir -p "${fixtureDir}/shell/core" "${fixtureDir}/documents" "${fixtureDir}/assets"
    printf '#!/usr/bin/env bash\n' >"${fixtureDir}/install.sh"
    printf 'fixture\n' >"${fixtureDir}/README.md"
    printf 'document\n' >"${fixtureDir}/documents/template.json"
    printf 'asset\n' >"${fixtureDir}/assets/template.txt"
    printf '#!/usr/bin/env bash\nsource "${CORE_DIR}/version.sh"\n' >"${fixtureDir}/shell/core/bootstrap.sh"
    printf '#!/usr/bin/env bash\n' >"${fixtureDir}/shell/core/version.sh"
    printf '#!/usr/bin/env bash\n' >"${fixtureDir}/shell/validate_install.sh"
}

runRegressionBootstrapLocalEnvFallbackRegression() {
    local root="${TMP_DIR}/bootstrap-local-env-fallback"
    local outputFile="${root}/output"
    local missingTmp="${root}/missing-tmp"
    local missingHome="${root}/missing-home"

    mkdir -p "${root}"
    TMPDIR="${missingTmp}" HOME="${missingHome}" bash -c '
        set -euo pipefail
        source "$1"
        printf "TMPDIR=%s\n" "${TMPDIR}" >"$2"
        printf "HOME=%s\n" "${HOME}" >>"$2"
        [[ -d "${TMPDIR}" && -w "${TMPDIR}" ]]
        [[ -d "${HOME}" && -w "${HOME}" ]]
    ' _ "${PROJECT_ROOT}/shell/regression/bootstrap.sh" "${outputFile}"

    grep -q "^TMPDIR=${PROJECT_ROOT}/.tmp-msys/tmp$" "${outputFile}"
    grep -q "^HOME=${PROJECT_ROOT}/.tmp-msys/home$" "${outputFile}"
}

runRegressionCaseLoadBoundaryProbe() {
    local projectRoot=$1
    local sourceLog=$2
    shift 2

    bash -c '
        set -euo pipefail
        projectRoot=$1
        sourceLog=$2
        shift 2
        source "${projectRoot}/shell/regression/framework/env.sh"
        source "${projectRoot}/shell/regression/framework/runtime.sh"
        source "${projectRoot}/shell/regression/framework/registry.sh"
        source() { printf "source:%s\n" "$1" >>"${sourceLog}"; }
        recordCaseRegistration() { printf "%s\n" "${FUNCNAME[1]}" >>"${sourceLog}"; }
        for registerFn in $(compgen -A function registerRegression); do
            eval "${registerFn}() { recordCaseRegistration; }"
        done
        for caseFile in "$@"; do
            builtin source "${caseFile}"
        done
    ' _ "${projectRoot}" "${sourceLog}" "$@"
}

runCleanupTrapRegression() {
    local tmpDir exitProbe intProbe intOutput termProbe termOutput

    tmpDir=$(mktemp -d)
    exitProbe="${tmpDir}/exit.XXXXXX"
    intProbe="${tmpDir}/int.XXXXXX"
    termProbe="${tmpDir}/term.XXXXXX"
    intOutput="${tmpDir}/int.out"
    termOutput="${tmpDir}/term.out"
    exitProbe=$(bash -c 'source "$1"; padmCreateTempPath p "$2" || exit 1; printf "%s\n" "$p"; exit 0' _ "${PROJECT_ROOT}/shell/core/runtime.sh" "${exitProbe}")
    [[ -n "${exitProbe}" ]]
    [[ ! -e "${exitProbe}" ]]
    set +e
    bash -c 'source "$1"; padmCreateTempPath p "$2" || exit 1; printf "%s\n" "$p"; kill -INT $$; exit 99' _ "${PROJECT_ROOT}/shell/core/runtime.sh" "${intProbe}" >"${intOutput}"
    local intStatus=$?
    bash -c 'source "$1"; padmCreateTempPath p "$2" || exit 1; printf "%s\n" "$p"; kill -TERM $$; exit 99' _ "${PROJECT_ROOT}/shell/core/runtime.sh" "${termProbe}" >"${termOutput}"
    local termStatus=$?
    set -e
    intProbe=$(<"${intOutput}")
    termProbe=$(<"${termOutput}")
    [[ -n "${intProbe}" && -n "${termProbe}" ]]
    [[ ${intStatus} -eq 130 ]]
    [[ ${termStatus} -eq 143 ]]
    [[ ! -e "${intProbe}" ]]
    [[ ! -e "${termProbe}" ]]

    (
        local retainedPath="${tmpDir}/retained"
        printf 'keep\n' >"${retainedPath}"
        PADM_CLEANUP_PATHS=()
        padmRegisterCleanupPath "${retainedPath}"
        rm() { return 1; }
        padmRemoveCleanupPath "${retainedPath}"
        [[ -e "${retainedPath}" ]]
        [[ "${PADM_CLEANUP_PATHS[*]}" == *"${retainedPath}"* ]]
        unset -f rm
        padmRemoveCleanupPath "${retainedPath}"
        [[ ! -e "${retainedPath}" ]]
        [[ -z "${PADM_CLEANUP_PATHS[*]}" ]]
    )
    rm -rf "${tmpDir}"
}

runCleanupTrapRelativePathRegression() {
    local rootRel="${TMP_DIR}/cleanup-trap-relative"
    local root
    local keepDir
    local trapScript
    local createdPath
    local rc

    mkdir -p "${rootRel}/base" "${rootRel}/other"
    root=$(cd -- "${rootRel}" && pwd -P)
    keepDir="${root}/other"
    trapScript="${root}/run.sh"
    printf 'keep\n' >"${keepDir}/sentinel"

    cat >"${trapScript}" <<'SH'
#!/usr/bin/env bash
set -e
source "$1"
mkdir -p base
cd base
padmCreateTempPath p ./relative-cleanup.XXXXXX
printf '%s\n' "$(cd -- "$(dirname -- "$p")" && pwd -P)/$(basename -- "$p")" >created.path
cd ../other
exit 0
SH
    chmod +x "${trapScript}"

    set +e
    (
        cd -- "${root}" &&
            "${trapScript}" "${PROJECT_ROOT}/shell/core/runtime.sh"
    ) >/dev/null 2>&1
    rc=$?
    set -e
    createdPath=$(<"${root}/base/created.path")
    [[ "${rc}" == "0" ]]
    [[ -f "${keepDir}/sentinel" ]]
    [[ "${createdPath}" == "${root}/base/relative-cleanup."* ]]
    [[ ! -e "${createdPath}" ]]
}

runCommitGeneratedFileRejectsDirectoryTargetRegression() (
    local root="${TMP_DIR}/commit-generated-file-directory-target"
    local targetPath="${root}/target.conf"
    local tmpFile
    local status

    mkdir -p "${targetPath}"
    padmCreateTempPath tmpFile "${root}/.target.write.XXXXXX"
    printf 'new\n' >"${tmpFile}"

    regressionExpectFailure commitGeneratedFile "${tmpFile}" "${targetPath}" 644
    [[ -f "${tmpFile}" ]]
    [[ -d "${targetPath}" ]]
    [[ ! -e "${targetPath}/$(basename -- "${tmpFile}")" ]]
    padmRemoveCleanupPath "${tmpFile}"
)

runGitHubReleaseAssetDirectFallbackRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        local root="${TMP_DIR}/github-release-direct-fallback"
        local outputDir="${root}/out"
        local downloadLog="${root}/download.calls"
        local expectedAssetSha256
        local expectedAssetSize
        mkdir -p "${outputDir}"
        expectedAssetSha256=$(printf 'asset-content\n' | sha256sum | awk '{print $1}')
        expectedAssetSize=$(printf 'asset-content\n' | wc -c | tr -d ' ')
        [[ "$(githubReleaseAssetPinnedDigest badafans/warp-reg v1.0 main-linux-amd64)" == 'sha256:95e97d92bda8f343e0ba0b7a7402c5947fb4204fdb0d368fd53dbddb664de895' ]]
        [[ "$(githubReleaseAssetPinnedDigest badafans/warp-reg v1.0 main-linux-arm64)" == 'sha256:eb7a29853466f805755caddcebeedfbfb36cccd73a4eb950a1eb82915fa17f9b' ]]
        ! githubReleaseAssetPinnedDigest example/repo v1.2.4 asset.tar.gz
        fetchUrlToStdout() {
            case "$1" in
            */v1.2.3)
                return 1
                ;;
            */v1.2.4)
                printf '{"assets":[{"name":"asset.tar.gz","browser_download_url":"https://github.com/example/repo/releases/download/v1.2.4/asset.tar.gz","size":%s}]}\n' "${expectedAssetSize}"
                ;;
            */v1.2.5)
                printf '{"assets":[{"name":"asset.tar.gz","browser_download_url":"https://github.com/example/repo/releases/download/v1.2.5/asset.tar.gz","size":%s,"digest":"sha256:%s"}]}\n' "${expectedAssetSize}" "${expectedAssetSha256}"
                ;;
            */v1.2.6)
                printf '{"assets":[{"name":"asset.tar.gz","browser_download_url":"https://github.com/example/repo/releases/download/v1.2.6/asset.tar.gz","size":%s,"digest":"sha256:%s"}]}\n' "${expectedAssetSize}" "${expectedAssetSha256}"
                ;;
            */releases/latest)
                printf '{"assets":[{"name":"asset.tar.gz","browser_download_url":"https://github.com/example/repo/releases/download/v2.0.0/asset.tar.gz","size":%s,"digest":"sha256:%s"}]}\n' "${expectedAssetSize}" "${expectedAssetSha256}"
                ;;
            */tags/latest)
                return 1
                ;;
            *)
                return 1
                ;;
            esac
        }
        downloadFile() {
            printf '%s\n' "${3:-}" >>"${downloadLog}"
            mkdir -p "${2}"
            printf 'asset-content\n' >"${2%/}/asset.tar.gz"
            return 0
        }
        if downloadGitHubReleaseAsset -P "${outputDir}" example/repo v1.2.3 asset.tar.gz; then
            return 1
        fi
        [[ ! -e "${downloadLog}" ]] || return 1
        if downloadGitHubReleaseAsset -P "${outputDir}" example/repo v1.2.4 asset.tar.gz; then
            return 1
        fi
        [[ ! -e "${downloadLog}" ]] || return 1
        githubReleaseAssetPinnedDigest() {
            [[ "$1:$2:$3" == 'example/repo:v1.2.4:asset.tar.gz' ]] || return 1
            printf 'sha256:%s\n' "${expectedAssetSha256}"
        }
        downloadGitHubReleaseAsset -P "${outputDir}" example/repo v1.2.4 asset.tar.gz || return 1
        unset -f githubReleaseAssetPinnedDigest
        downloadGitHubReleaseAsset -P "${outputDir}" example/repo v1.2.5 asset.tar.gz || return 1
        [[ "$(<"${outputDir}/asset.tar.gz")" == "asset-content" ]] || return 1
        grep -qxF 'https://github.com/example/repo/releases/download/v1.2.5/asset.tar.gz' "${downloadLog}" || return 1
        command() {
            if [[ "${1:-}" == "-v" && "${2:-}" == "sha256sum" ]]; then
                return 1
            fi
            builtin command "$@"
        }
        if downloadGitHubReleaseAsset -P "${outputDir}" example/repo v1.2.6 asset.tar.gz; then
            return 1
        fi
        [[ ! -e "${outputDir}/asset.tar.gz" ]] || return 1
        unset -f command
        downloadGitHubReleaseAsset -P "${outputDir}" example/repo latest asset.tar.gz || return 1
        grep -qxF 'https://github.com/example/repo/releases/download/v2.0.0/asset.tar.gz' "${downloadLog}" || return 1
        # 真实入口不启用 pipefail；摘要已输出后的工具失败也不能接受资产。
        set +o pipefail
        sha256sum() {
            command sha256sum "$@" || return $?
            return 17
        }
        if downloadGitHubReleaseAsset -P "${outputDir}" example/repo v1.2.5 asset.tar.gz; then
            printf 'Release 摘要工具失败后仍接受资产\n' >&2
            return 1
        fi
        [[ ! -e "${outputDir}/asset.tar.gz" ]] || return 1
        unset -f sha256sum
        local countFailure
        for countFailure in empty complete invalid; do
            (
                wc() {
                    case "${countFailure}" in
                    complete) command wc "$@" || return $? ;;
                    invalid) printf '1+1\n'; return 0 ;;
                    esac
                    return 17
                }
                if downloadGitHubReleaseAsset -P "${outputDir}" example/repo v1.2.5 asset.tar.gz; then
                    printf 'Release 计数工具失败后仍接受资产: %s\n' "${countFailure}" >&2
                    return 1
                fi
                [[ ! -e "${outputDir}/asset.tar.gz" ]]
            ) || return 1
        done
    )
}

runDownloadArgumentMissingValueRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        local root="${TMP_DIR}/download-arg-missing-value"
        local calls="${root}/wget.calls"
        mkdir -p "${root}"
        cd "${root}"
        curl() { return 1; }
        wget() {
            printf '%s\n' "$*" >>"${calls}"
            printf 'payload\n'
        }
        downloadFile -O https://example.invalid/file.tar.gz
        grep -qx -- '-T 30 -t 2 -qO- https://example.invalid/file.tar.gz' "${calls}"
        [[ "$(<"${root}/file.tar.gz")" == "payload" ]]
        downloadFile -O relative-output https://example.invalid/file.tar.gz
        [[ "$(<relative-output)" == payload ]]
        printf 'old-payload\n' >file.tar.gz
        downloadFile -P . https://example.invalid/file.tar.gz
        [[ "$(<file.tar.gz)" == payload ]]
        # 目录目标不能让 mv 把临时文件移入目录并误报成功。
        local mode
        mkdir -p directory-target.tar.gz
        for mode in explicit prefix default; do
            case "${mode}" in
            explicit) regressionExpectStatus 1 downloadFile -O directory-target.tar.gz https://example.invalid/file.tar.gz || return 1 ;;
            prefix) regressionExpectStatus 1 downloadFile -P "${root}" https://example.invalid/directory-target.tar.gz || return 1 ;;
            default) regressionExpectStatus 1 downloadFile https://example.invalid/directory-target.tar.gz || return 1 ;;
            esac
            [[ -d directory-target.tar.gz && -z "$(find directory-target.tar.gz -mindepth 1 -print -quit)" ]] || return 1
            ! compgen -G "${root}/.*.download.*" >/dev/null || return 1
        done
    )
}

runFetchUrlWgetHardLimitRegression() (
    set -euo pipefail
    # shellcheck source=/dev/null
    source "${PROJECT_ROOT}/shell/core/runtime.sh"
    local outputFile="${TMP_DIR}/fetch-url-wget-hard-limit.out"
    local curlArgsFile="${TMP_DIR}/fetch-url-curl-timeout.args"
    local wgetArgsFile="${TMP_DIR}/fetch-url-wget-timeout.args"
    curl() { printf '%s\n' "$*" >"${curlArgsFile}"; return 63; }
    wget() { printf '%s\n' "$*" >"${wgetArgsFile}"; head -c 6291456 /dev/zero; }

    if fetchUrlToStdout https://example.invalid/oversized 1 5 >"${outputFile}"; then
        return 1
    fi
    [[ ! -s "${outputFile}" ]]
    grep -q -- '--max-time 5' "${curlArgsFile}"
    grep -qx -- '-T 5 -t 2 -qO- https://example.invalid/oversized' "${wgetArgsFile}"

    # 下载成功后输出失败，仍须保留失败码并清理临时文件。
    local fetchedTmpFile=
    downloadUrlToFileBounded() {
        fetchedTmpFile=$2
        printf 'payload\n' >"${fetchedTmpFile}"
    }
    cat() { return 7; }
    regressionExpectStatus 7 fetchUrlToStdout https://example.invalid/success 1 5 >"${outputFile}"
    [[ -n "${fetchedTmpFile}" && ! -e "${fetchedTmpFile}" && ! -s "${outputFile}" ]]
)

runGitHubReleaseArgumentMissingValueRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        local root="${TMP_DIR}/github-release-arg-missing-value"
        mkdir -p "${root}"
        cd "${root}"
        fetchUrlToStdout() {
            printf '{"assets":[{"name":"asset.tar.gz","browser_download_url":"https://example.invalid/asset.tar.gz"}]}\n'
        }
        downloadFile() {
            printf 'download:%s\n' "$*" >download.calls
            return 0
        }
        ! downloadGitHubReleaseAsset -P --bad-dir example/repo v1.2.3 asset.tar.gz
        [[ ! -e "${root}/--bad-dir" ]]
        [[ ! -e "${root}/download.calls" ]]
    )
}

runCleanDirectoryContentSafetyRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        local rootRel="${TMP_DIR}/clean-directory-safety"
        local root safeDir unsafeDir
        mkdir -p "${rootRel}/safe" "${rootRel}/unsafe"
        root=$(cd -- "${rootRel}" && pwd -P)
        safeDir="${root}/safe"
        unsafeDir="${root}/unsafe"
        printf 'keep\n' >"${unsafeDir}/sentinel"
        printf 'remove\n' >"${safeDir}/child"
        padmIsSafeAbsolutePath() { [[ "$1" == "${safeDir}" ]]; }
        (
            cd "${unsafeDir}"
            ! cleanDirectoryContent "."
            ! cleanDirectoryContent ".."
            ! cleanDirectoryContent "relative"
            [[ -f sentinel ]]
        )
        cleanDirectoryContent "${safeDir}"
        [[ -d "${safeDir}" ]]
        [[ ! -e "${safeDir}/child" ]]
    )
}

runRemoveNginxDefaultConfSafetyRegression() {
    (
        set -euo pipefail
        local root="${TMP_DIR}/remove-nginx-default-conf-safety"
        local unsafeRoot="${root}/unsafe"
        local nginxRoot="${root}/nginx conf.d"
        local successLog="${root}/success.log"
        mkdir -p "${unsafeRoot}" "${nginxRoot}"

        writeDefaultNginxConf() {
            printf 'server {\n    listen 80 default_server;\n    server_name  localhost;\n}\n' >"$1"
        }

        writeDefaultNginxConf "${unsafeRoot}/default.conf"
        (
            cd "${unsafeRoot}"
            nginxConfigPath=
            ! removeNginxDefaultConf
            [[ -f default.conf ]]
        )

        REGRESSION_SUCCESS_CARD_LOG="${successLog}"
        writeDefaultNginxConf "${nginxRoot}/default.conf"
        nginxConfigPath="${nginxRoot}/"
        removeNginxDefaultConf
        [[ ! -e "${nginxRoot}/default.conf" ]]
        grep -qx '删除Nginx默认配置' "${successLog}"

        writeDefaultNginxConf "${nginxRoot}/default.conf"
        (
            : >"${successLog}"
            rm() {
                if [[ "$1" == "-f" && "$2" == "--" && "$3" == "${nginxRoot}/default.conf" ]]; then
                    return 1
                fi
                command rm "$@"
            }
            ! removeNginxDefaultConf
            [[ -f "${nginxRoot}/default.conf" ]]
            [[ ! -s "${successLog}" ]] || {
                printf 'nginx-delete-failure-reported-success\n' >&2
                return 1
            }
        )
    )
}

runCleanAgentNginxConfSafetyRegression() {
    (
        set -euo pipefail
        local root="${TMP_DIR}/clean-agent-nginx-conf-safety"
        local unsafeRoot="${root}/unsafe"
        local nginxRoot="${root}/nginx conf.d"
        local managedFiles=(alone.conf sing_box_VMess_HTTPUpgrade.conf subscribe.conf checkPortOpen.conf)
        local file
        mkdir -p "${unsafeRoot}" "${nginxRoot}"
        PADM_REALITY_STREAM_CONF_FILE="${root}/stream.conf"
        PADM_REALITY_STREAM_STATE_FILE="${root}/stream-state.json"
        PADM_REALITY_STREAM_NGINX_CONF="${root}/missing-nginx.conf"

        for file in "${managedFiles[@]}"; do
            printf 'managed\n' >"${unsafeRoot}/${file}"
        done
        (
            cd "${unsafeRoot}"
            nginxConfigPath=
            ! cleanAgentNginxConf
            for file in "${managedFiles[@]}"; do
                [[ -f "${file}" ]]
            done
        )

        for file in "${managedFiles[@]}"; do
            printf 'managed\n' >"${nginxRoot}/${file}"
        done
        printf 'stream\n' >"${PADM_REALITY_STREAM_CONF_FILE}"
        printf 'state\n' >"${PADM_REALITY_STREAM_STATE_FILE}"
        nginxConfigPath="${nginxRoot}/"
        cleanAgentNginxConf
        for file in "${managedFiles[@]}"; do
            [[ ! -e "${nginxRoot}/${file}" ]]
        done
        [[ ! -e "${PADM_REALITY_STREAM_CONF_FILE}" ]]
        [[ ! -e "${PADM_REALITY_STREAM_STATE_FILE}" ]]
    )
}

runUninstallSubscribeNginxPathSafetyRegression() {
    (
        set -euo pipefail
        local root="${TMP_DIR}/uninstall-subscribe-nginx-path-safety"
        local unsafeRoot="${root}/unsafe"
        local nginxRoot="${root}/nginx conf.d"
        local firewallLog="${root}/firewall.log"
        mkdir -p "${unsafeRoot}" "${nginxRoot}"

        printf 'subscribe\n' >"${unsafeRoot}/subscribe.conf"
        (
            cd "${unsafeRoot}"
            nginxConfigPath=
            ! unInstallSubscribe
            [[ -f subscribe.conf ]]
        )

        printf 'server {\n    listen 39778 ssl;\n}\n' >"${nginxRoot}/subscribe.conf"
        nginxConfigPath="${nginxRoot}/"
        denyPort() { printf '%s:%s\n' "$1" "${2:-tcp}" >>"${firewallLog}"; }
        : >"${firewallLog}"
        unInstallSubscribe
        [[ ! -e "${nginxRoot}/subscribe.conf" ]]
        grep -qx '39778:tcp' "${firewallLog}"
        grep -qx '39778:udp' "${firewallLog}"
    )
}

runCheckPortOpenNginxPathSafetyRegression() {
    (
        set -euo pipefail
        local root="${TMP_DIR}/check-port-open-nginx-path-safety"
        local unsafeRoot="${root}/unsafe"
        local nginxRoot="${root}/nginx conf.d"
        mkdir -p "${unsafeRoot}" "${nginxRoot}"

        nginx() { return 0; }

        (
            cd "${unsafeRoot}"
            nginxConfigPath=
            ! writeCheckPortOpenNginxConfig 2443 example.com ""
            [[ ! -e checkPortOpen.conf ]]
            [[ ! -e checkPortOpen.conf.tmp ]]
        )

        nginxConfigPath="${nginxRoot}/"
        writeCheckPortOpenNginxConfig 2443 example.com ""
        grep -q 'listen 2443;' "${nginxRoot}/checkPortOpen.conf"
        removeCheckPortOpenNginxConfig
        [[ ! -e "${nginxRoot}/checkPortOpen.conf" ]]
    )
}

runWriteNginxPathSafetyRegression() (
    set -euo pipefail
    local writer=$1
    local config=$2
    local root="${TMP_DIR}/write-${config%.conf}-nginx-path-safety"
    local unsafeRoot="${root}/unsafe"
    local nginxRoot="${root}/nginx conf.d"
    mkdir -p "${unsafeRoot}" "${nginxRoot}"

    nginx() { return 0; }

    (
        cd "${unsafeRoot}"
        nginxConfigPath=
        ! "${writer}" <<'EOF'
server {}
EOF
        [[ ! -e "${config}" ]]
        [[ ! -e "${config}.tmp" ]]
    )

    nginxConfigPath="${nginxRoot}/"
    "${writer}" <<'EOF'
server {}
EOF
    grep -q 'server {}' "${nginxRoot}/${config}"
)

runWriteWireGuardControlNginxPathSafetyRegression() {
    (
        set -euo pipefail
        local root="${TMP_DIR}/write-wireguard-control-nginx-path-safety"
        local unsafeRoot="${root}/unsafe"
        local nginxRoot="${root}/nginx conf.d"
        local subscribeRoot="${root}/public-subscribe"
        mkdir -p "${unsafeRoot}" "${nginxRoot}" "${root}/static" "${subscribeRoot}"

        nginx() { return 0; }
        subscriptionWireGuardReadState() { printf '%s\n' '{"address":"10.77.0.1/24","control_port":39778}'; }
        fail2banPadmControlLogFile() { printf '%s\n' "${TMP_DIR}/wg-control-access.log"; }
        subscriptionControlPort() { printf '%s\n' 39999; }
        nginxStaticPath="${root}/static"
        export PADM_SUBSCRIBE_DIR="${subscribeRoot}"

        (
            cd "${unsafeRoot}"
            nginxConfigPath='relative-nginx/'
            ! ensureSubscriptionWireGuardNginxConfig
            [[ ! -e relative-nginx ]]
            [[ ! -e padm-control-wg.conf ]]
        )

        nginxConfigPath="${nginxRoot}/"
        rm -f "${nginxRoot}/padm-control-wg.conf"
        ensureSubscriptionWireGuardNginxConfig
        grep -q 'listen 10.77.0.1:39778;' "${nginxRoot}/padm-control-wg.conf"
        grep -q 'proxy_connect_timeout 5s;' "${nginxRoot}/padm-control-wg.conf"
        grep -q 'proxy_send_timeout 20s;' "${nginxRoot}/padm-control-wg.conf"
        grep -q 'proxy_read_timeout 45s;' "${nginxRoot}/padm-control-wg.conf"
        grep -q "alias ${subscribeRoot}/\\\$1/\\\$2;" "${nginxRoot}/padm-control-wg.conf"

        subscriptionWireGuardReadState() { printf '%s\n' '{"address":"10.77.0.1/24","control_port":"39778;\nserver{}"}'; }
        ! ensureSubscriptionWireGuardNginxConfig

        local wireGuardRoot="${root}/wireguard"
        mkdir -p "${wireGuardRoot}"
        export PADM_WIREGUARD_CONTROL_DIR="${wireGuardRoot}"
        subscriptionWireGuardConfigFile() { printf '%s\n' "${wireGuardRoot}/wg-padm.conf"; }
        printf 'private-key\n' >"${wireGuardRoot}/private.key"
        subscriptionWireGuardReadState() {
            printf '%s\n' '{"address":"10.77.0.1/24","listen_port":51820,"peers":[{"id":"edge","address":"10.77.0.2/32","public_key":"pub\nkey","enabled":true}]}'
        }
        ! writeSubscriptionWireGuardConfig
        [[ ! -e "${wireGuardRoot}/wg-padm.conf" ]]

        (
            set -euo pipefail
            local rollbackRoot="${root}/rollback-failure"
            local rollbackNginx="${rollbackRoot}/nginx"
            local rollbackPublic="${rollbackRoot}/public"
            local rollbackTarget
            local rollbackBackup
            mkdir -p "${rollbackNginx}" "${rollbackPublic}"
            nginx() { return 1; }
            nginxConfigPath="${rollbackNginx}/"
            export PADM_SUBSCRIBE_DIR="${rollbackPublic}"
            fail2banPadmControlLogFile() { printf '%s/access.log\n' "${rollbackRoot}"; }
            subscriptionWireGuardReadState() { printf '%s\n' '{"address":"10.77.0.1/24","control_port":39778}'; }
            rollbackTarget="${rollbackNginx}/padm-control-wg.conf"
            printf 'old config\n' >"${rollbackTarget}"
            eval "$(declare -f commitGeneratedFile | sed '1s/^commitGeneratedFile/originalCommitGeneratedFile/')"
            local commitCount=0
            commitGeneratedFile() {
                commitCount=$((commitCount + 1))
                [[ "${commitCount}" != "3" ]] || return 1
                originalCommitGeneratedFile "$@"
            }
            ! ensureSubscriptionWireGuardNginxConfig
            rollbackBackup=$(find "${rollbackNginx}" -maxdepth 1 -type f -name '.padm-control-wg.conf.backup.*' -print)
            [[ -n "${rollbackBackup}" ]]
            grep -qxF 'old config' "${rollbackBackup}"
            ! grep -qxF 'old config' "${rollbackTarget}"
        )
    )
}

runSubscriptionWireGuardNginxSystemdDropInRegression() (
    set -euo pipefail
    # shellcheck source=/dev/null
    source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

    local root="${TMP_DIR}/wireguard-nginx-systemd-dropin"
    local dropIn="${root}/systemd/nginx.service.d/10-padm-wg.conf"
    local reloadLog="${root}/systemctl.log"
    mkdir -p "${root}"
    export PADM_WIREGUARD_NGINX_SYSTEMD_DROPIN_FILE="${dropIn}"
    systemctl() {
        printf '%s\n' "$*" >>"${reloadLog}"
        [[ "$1" == "daemon-reload" ]]
    }

    ensureSubscriptionWireGuardNginxSystemdDropIn
    grep -qx '\[Unit\]' "${dropIn}"
    grep -qx 'Requires=wg-quick@wg-padm.service' "${dropIn}"
    grep -qx 'After=wg-quick@wg-padm.service' "${dropIn}"
    removeSubscriptionWireGuardNginxSystemdDropIn
    [[ ! -e "${dropIn}" ]]
    [[ "$(grep -c '^daemon-reload$' "${reloadLog}")" == "2" ]]
)

runSubscriptionWireGuardFirewallLifecycleRegression() (
    set -euo pipefail
    # shellcheck source=/dev/null
    source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

    local root="${TMP_DIR}/wireguard-firewall-lifecycle"
    local actions=
    local allowAdds=true
    local applyFail=true
    local status
    mkdir -p "${root}/wireguard" "${root}/nginx"
    export PADM_WIREGUARD_CONTROL_DIR="${root}/wireguard"
    nginxConfigPath="${root}/nginx/"

    subscriptionWireGuardConfigFile() { printf '%s\n' "${root}/wg-padm.conf"; }
    autoRead() { printf -v "$3" '%s' main.example.com; }
    installSubscriptionWireGuardTools() { return 0; }
    subscriptionWireGuardEnsureKeys() {
        printf 'private-key\n' >"$(subscriptionWireGuardPrivateKeyFile)"
        printf 'public-key\n' >"$(subscriptionWireGuardPublicKeyFile)"
    }
    subscriptionWireGuardPublicKey() { printf '%s\n' 'MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE='; }
    allowPort() {
        actions+="allow:$1:${2:-tcp}"$'\n'
        PADM_LAST_ALLOW_PORT_ADDED=false
        [[ "${allowAdds}" == "true" ]] || return 0
        PADM_LAST_ALLOW_PORT_ADDED=true
        padmTrackPortAllowTransactionKey "port:ufw:${2:-tcp}:$1"
    }
    padmRollbackPortAllowTransaction() {
        actions+="rollback"$'\n'
        PADM_PORT_ALLOW_TRANSACTION_KEYS=
    }
    applySubscriptionWireGuardService() {
        [[ "${applyFail}" != "true" ]] || return 1
        printf 'wireguard\n' >"$(subscriptionWireGuardConfigFile)"
    }
    subscriptionWireGuardWaitForAddress() { return 0; }
    stopSubscriptionWireGuardControlService() {
        actions+="stop"$'\n'
    }
    refreshSubscriptionWireGuardNginxControl() { actions+="refresh"$'\n'; }
    serviceQueueApply() { actions+="queue-apply"$'\n'; }
    installSubscriptionControlService() { actions+="install-control"$'\n'; }
    nginxRunning() { return 1; }
    denyPort() {
        actions+="deny:$1:${2:-tcp}"$'\n'
    }

    regressionExpectFailure initSubscriptionWireGuardMain >/dev/null 2>&1
    grep -qx 'allow:51820:udp' <<<"${actions}"
    grep -qx 'rollback' <<<"${actions}"
    subscriptionWireGuardReadState | jq -e '.enabled == false and .firewall_owned == false' >/dev/null

    actions=
    applyFail=false
    initSubscriptionWireGuardMain >/dev/null
    grep -qx 'allow:51820:udp' <<<"${actions}"
    subscriptionWireGuardReadState | jq -e '.enabled == true and .role == "main" and .firewall_owned == true' >/dev/null

    actions=
    disableSubscriptionWireGuardControl >/dev/null
    grep -qx 'stop' <<<"${actions}"
    grep -qx 'deny:51820:udp' <<<"${actions}"
    subscriptionWireGuardReadState | jq -e '.enabled == false and .firewall_owned == false' >/dev/null

    actions=
    restartSubscriptionWireGuardControl >/dev/null
    grep -qx 'allow:51820:udp' <<<"${actions}"
    subscriptionWireGuardReadState | jq -e '.enabled == true and .role == "main" and .firewall_owned == true' >/dev/null

    disableSubscriptionWireGuardControl >/dev/null
    actions=
    allowAdds=false
    initSubscriptionWireGuardMain >/dev/null
    subscriptionWireGuardReadState | jq -e '.enabled == true and .role == "main" and .firewall_owned == false' >/dev/null

    actions=
    disableSubscriptionWireGuardControl >/dev/null
    ! grep -q '^deny:' <<<"${actions}"
)

runSubscriptionWireGuardNginxDisableLifecycleRegression() (
    set -euo pipefail
    # shellcheck source=/dev/null
    source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

    local root="${TMP_DIR}/wireguard-nginx-disable-lifecycle"
    local actions=
    local nginxRuntimeState=true
    local queueFail=false
    local status
    local nginxTarget
    mkdir -p "${root}/wireguard" "${root}/nginx"
    export PADM_WIREGUARD_CONTROL_DIR="${root}/wireguard"
    nginxConfigPath="${root}/nginx/"
    nginxTarget="${nginxConfigPath}padm-control-wg.conf"

    subscriptionWireGuardConfigFile() { printf '%s\n' "${root}/wg-padm.conf"; }
    stopSubscriptionWireGuardControlService() { actions+="stop-wireguard"$'\n'; }
    applySubscriptionWireGuardService() {
        actions+="restore-wireguard"$'\n'
        printf 'restored-wireguard\n' >"$(subscriptionWireGuardConfigFile)"
    }
    nginxRunning() { [[ "${nginxRuntimeState}" == "true" ]]; }
    serviceQueueRefresh() { actions+="queue:$1:refresh"$'\n'; }
    serviceQueueApply() {
        actions+="queue-apply"$'\n'
        nginxRuntimeState=false
        [[ "${queueFail}" != "true" ]] || return 1
        nginxRuntimeState=true
    }
    handleNginx() {
        actions+="nginx:$1"$'\n'
        [[ "$1" == "start" ]] && nginxRuntimeState=true
        [[ "$1" == "stop" ]] && nginxRuntimeState=false
    }

    resetWireGuardNginxDisableFixture() {
        actions=
        nginxRuntimeState=true
        subscriptionWireGuardWriteState --arg publicKey 'MDEyMzQ1Njc4OTAxMjM0NTY3ODkwMTIzNDU2Nzg5MDE=' \
            '.enabled = true | .role = "controlled" | .address = "10.77.0.2/24" | .public_key = $publicKey' >/dev/null
        printf 'old-wireguard\n' >"$(subscriptionWireGuardConfigFile)"
        printf 'old-nginx\n' >"${nginxTarget}"
    }

    resetWireGuardNginxDisableFixture
    disableSubscriptionWireGuardControl >/dev/null
    subscriptionWireGuardReadState | jq -e '.enabled == false' >/dev/null
    [[ ! -e "${nginxTarget}" ]]
    [[ "${nginxRuntimeState}" == "true" ]]
    grep -qx 'stop-wireguard' <<<"${actions}"
    grep -qx 'queue:nginx:refresh' <<<"${actions}"
    grep -qx 'queue-apply' <<<"${actions}"

    resetWireGuardNginxDisableFixture
    queueFail=true
    regressionExpectFailure disableSubscriptionWireGuardControl >/dev/null 2>&1
    subscriptionWireGuardReadState | jq -e '.enabled == true and .role == "controlled"' >/dev/null
    grep -qx 'restored-wireguard' "$(subscriptionWireGuardConfigFile)"
    grep -qx 'old-nginx' "${nginxTarget}"
    [[ "${nginxRuntimeState}" == "true" ]]
    grep -qx 'nginx:start' <<<"${actions}"
)

runInstallNginxAlpineDefaultPathSafetyRegression() {
    (
        set -euo pipefail
        local root="${TMP_DIR}/install-nginx-alpine-default-path-safety"
        local unsafeRoot="${root}/unsafe"
        local nginxRoot="${root}/nginx conf.d"
        local openRcServiceFile="${root}/init.d/nginx"
        local bootLog="${root}/boot.log"
        local rc
        mkdir -p "${unsafeRoot}" "${nginxRoot}" "$(dirname -- "${openRcServiceFile}")"
        printf 'default\n' >"${unsafeRoot}/default.conf"
        printf 'nginx-openrc\n' >"${openRcServiceFile}"

        release=alpine
        export PADM_NGINX_OPENRC_SERVICE_FILE="${openRcServiceFile}"
        beginPackageInstallTransaction() { PADM_PACKAGE_TRANSACTION_STARTED=true; }
        endPackageInstallTransaction() { return 0; }
        installPackageTracked() { return 0; }
        bootStartup() { printf '%s\n' "$*" >>"${bootLog}"; }
        failPackageInstallTransaction() { exit 77; }

        (
            cd "${unsafeRoot}"
            nginxConfigPath=
            set +e
            ( installNginxTools )
            rc=$?
            set -e
            [[ "${rc}" == "77" ]]
            [[ -f default.conf ]]
        )

        printf 'default\n' >"${nginxRoot}/default.conf"
        nginxConfigPath="${nginxRoot}/"
        installNginxTools
        [[ ! -e "${nginxRoot}/default.conf" ]]
        grep -qx 'nginx' "${bootLog}"
    )
}

runInstallNginxStaticRejectsUnsafePathRegression() {
    (
        set -euo pipefail
        local root="${TMP_DIR}/install-nginx-static-unsafe-path"
        local staticDir="${root}/relative-static"
        local copyLog="${root}/copy.log"
        mkdir -p "${staticDir}"
        printf 'keep\n' >"${staticDir}/index.html"
        cd "${root}"

        SCRIPT_DIR="${PROJECT_ROOT}"
        nginxStaticPath="relative-static/"
        cp() {
            printf 'copy\n' >"${copyLog}"
            return 1
        }
        renderNginxStaticTemplate() {
            printf 'render\n' >"${root}/render.log"
        }

        ! installNginxStaticTemplate notes
        [[ "$(<"${staticDir}/index.html")" == keep ]]
        [[ ! -e "${copyLog}" && ! -e "${root}/render.log" ]]
    )
}

runInstallNginxStaticPreservesLiveSiteOnPreparationFailureRegression() {
    (
        set -euo pipefail
        local release=debian
        local root="${TMP_DIR}/install-nginx-static-preparation-failure"
        local scriptDir="${PROJECT_ROOT}"
        local staticDir="${root}/static"
        SCRIPT_DIR="${scriptDir}"
        nginxStaticPath="${staticDir}"
        PADM_STATIC_SITE_STATE_FILE="${root}/state.json"
        installNginxStaticTemplate notes
        local oldIndex oldState
        oldIndex=$(sha256sum "${staticDir}/index.html")
        oldState=$(cat "${PADM_STATIC_SITE_STATE_FILE}")
        cp() {
            if [[ "$2" == */assets/static-sites/sites/* ]]; then
                mkdir -p "$3"
                printf 'partial\n' >"$3/index.html"
                return 1
            fi
            command cp "$@"
        }
        ! installNginxStaticTemplate photos
        [[ "$(sha256sum "${staticDir}/index.html")" == "${oldIndex}" ]]
        [[ "$(cat "${PADM_STATIC_SITE_STATE_FILE}")" == "${oldState}" ]]
        ! compgen -G "${root}/.padm-site.*" >/dev/null
        SCRIPT_DIR="${root}/missing-source"
        ! installNginxStaticTemplate photos
        [[ "$(sha256sum "${staticDir}/index.html")" == "${oldIndex}" ]]
    )

    (
        set -euo pipefail
        local root staticDir rendererFailure oldIndex oldState
        local release=debian
        sed() {
            if [[ "${rendererFailure:-}" == sed ]]; then
                printf 'failed\n' >>"${root}/sed.log"
                return 1
            fi
            command sed "$@"
        }
        find() {
            if [[ "${rendererFailure:-}" == find && "$1" == */.padm-site.*/site ]]; then
                printf 'partial\n' >"${root}/find.log"
                printf '%s\n' "${nginxStaticPath}/index.html"
                return 1
            fi
            command find "$@"
        }

        for rendererFailure in sed find; do
            root="${TMP_DIR}/install-nginx-static-render-${rendererFailure}-failure"
            staticDir="${root}/static"
            local pendingFailure=${rendererFailure}
            rendererFailure=
            SCRIPT_DIR="${PROJECT_ROOT}"
            nginxStaticPath="${staticDir}"
            PADM_STATIC_SITE_STATE_FILE="${root}/state.json"
            installNginxStaticTemplate notes
            oldIndex=$(sha256sum "${staticDir}/index.html")
            oldState=$(cat "${PADM_STATIC_SITE_STATE_FILE}")
            rendererFailure=${pendingFailure}

            if installNginxStaticTemplate photos; then
                return 1
            fi
            [[ "${nginxStaticPath}" == "${staticDir}" ]] || return 1
            [[ "$(sha256sum "${staticDir}/index.html")" == "${oldIndex}" ]] || return 1
            [[ "$(cat "${PADM_STATIC_SITE_STATE_FILE}")" == "${oldState}" ]] || return 1
            [[ ! -e "${staticDir}/site.css" ]] || return 1
            if compgen -G "${root}/.padm-site.*" >/dev/null; then
                return 1
            fi
            if [[ "${rendererFailure}" == sed ]]; then
                [[ -s "${root}/sed.log" ]] || return 1
            else
                [[ ! -e "${root}/sed.log" ]] || return 1
                [[ -s "${root}/find.log" ]] || return 1
            fi
        done
    )
}

runAutoInstallGeneratedIdentityRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        AUTO_INSTALL=true
        AUTO_UUID=
        AUTO_USER=
        uuidgen() { printf 'ABCDEF12-3456-7890-ABCD-EF1234567890\n'; }
        local generatedUUID generatedUser
        generatedUUID=$(autoValueForKey core_init_uuid)
        generatedUser=$(autoValueForKey core_init_username)
        [[ "${generatedUUID}" == "abcdef12-3456-7890-abcd-ef1234567890" ]]
        [[ "${generatedUser}" == "padm-abcdef12" ]]
    )
}

runRandomUuidEntropyFallbackRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        local uuid syncUuid autoValue=
        uuidgen() { return 1; }
        od() { printf ' 00 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f\n'; }

        uuid=$(generateRandomUuidValue)
        [[ "${uuid}" == "00010203-0405-4607-8809-0a0b0c0d0e0f" ]]
        validUuidValue "${uuid}"
        [[ "$(declare -f generateRandomUuidValue)" != *'$RANDOM'* ]]

        coreInstallType=
        ctlPath="${TMP_DIR}/missing-core"
        syncUuid=$(subscriptionSyncGenerateUUID)
        [[ "${syncUuid}" == "${uuid}" ]]
        [[ "$(declare -f subscriptionSyncGenerateUUID)" != *'$RANDOM'* ]]

        generateRandomUuidValue() { return 1; }
        AUTO_INSTALL=true
        AUTO_UUID=
        AUTO_USER=
        if autoValueForKey core_init_uuid >/dev/null; then
            return 1
        fi
        if defaultRandomUserNameFromUuid >/dev/null; then
            return 1
        fi
        if autoRead core_init_username '用户名:' autoValue >/dev/null; then
            return 1
        fi
        if subscriptionSyncGenerateUUID >/dev/null; then
            return 1
        fi
    )
}

runAutoInstallUuidValidationRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        local errorLog="${TMP_DIR}/auto-install-invalid-uuid.log"
        errorCard() { printf '%s\n' "$*" >>"${errorLog}"; }
        AUTO_INSTALL=true
        AUTO_UUID=not-a-uuid
        if autoInstallValidateRequiredInputs; then
            return 1
        fi
        grep -q -- '--uuid 格式不合法' "${errorLog}"
        validUuidValue 11111111-1111-1111-1111-111111111111
        ! validUuidValue not-a-uuid
    )
}

runAutoInstallUserValidationRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        local errorLog="${TMP_DIR}/auto-install-invalid-user.log"
        errorCard() { printf '%s\n' "$*" >>"${errorLog}"; }
        AUTO_INSTALL=true
        AUTO_USER='valid.user+ops'
        autoInstallValidateRequiredInputs
        validAccountNameValue 'sub_managed'
        subscribeOutputSafeFileName 'sub_managed'
        coreTemplateValidateManualAccountName 'padm-abcdef12-VLESS_TCP/TLS_Vision'

        AUTO_USER='bad user'
        if autoInstallValidateRequiredInputs; then
            return 1
        fi
        grep -q -- '--user 格式不合法' "${errorLog}"

        : >"${errorLog}"
        AUTO_USER='sub_managed'
        if autoInstallValidateRequiredInputs; then
            return 1
        fi
        grep -q -- '--user 不能使用 sub_ 开头' "${errorLog}"
        ! validAccountNameValue '中文用户'
        ! subscribeOutputSafeFileName 'bad user'
        ! coreTemplateValidateManualAccountName 'bad user-VLESS_TCP/TLS_Vision'
    )
}

runAutoInstallAllowsEmptyDefaultRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        AUTO_INSTALL=true
        AUTO_PORT=
        AUTO_REALITY_SERVER_NAME=
        local value=
        autoRead reality_port "端口:" value
        [[ -z "${value:-}" ]]
        autoRead reality_server_name "请输入SNI[回车默认等于目标 host]:" value
        [[ -z "${value:-}" ]]
    )
}

runAutoInstallDoesNotReadMissingRequiredValueRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        AUTO_INSTALL=true
        AUTO_INSTALL_TYPE=custom
        AUTO_DOMAIN=
        local value=unset
        autoRead domain "请输入要配置的域名" value <<<"rc=\$?"
        [[ -z "${value:-}" ]]
    )
}

runAutoInstallTlsDomainMissingReturnsRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local logFile="${TMP_DIR}/auto-install-tls-domain-missing.log"

        parseInstallArgs --install-type custom --core sing-box --protocols 4 --entry-host 45.221.113.40 --reuse-last no
        errorCard() { printf 'error:%s\n' "$*" >>"${logFile}"; }
        initVar() { printf 'initVar\n' >>"${logFile}"; }
        mkdirTools() { printf 'mkdirTools\n' >>"${logFile}"; }

        autoInstallValidateRequiredInputs
        local currentHost= lastInstallationConfig= inputFd nextInput domain=
        exec {inputFd}< <(printf 'next-parent-action\n')
        set +e
        readInstallTLSDomain domain <&"${inputFd}"
        local status=$?
        set -e
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-

        [[ "${status}" -ne 0 && "${nextInput}" == next-parent-action && -z "${domain}" ]]
        grep -q '域名不可为空' "${logFile}"
        ! grep -q 'initVar' "${logFile}"
        ! grep -q 'mkdirTools' "${logFile}"

        local protocols
        for protocols in 2 26 1,2; do
            : >"${logFile}"
            parseInstallArgs --install-type custom --core xray --protocols "${protocols}" --reality-domain yes --entry-host strict.example.com
            regressionExpectFailure autoInstallValidateRequiredInputs
            grep -q '仅支持单选 Reality Vision' "${logFile}"
            ! grep -q 'initVar' "${logFile}"
            ! grep -q 'mkdirTools' "${logFile}"
        done

        parseInstallArgs --install-type custom --core sing-box --protocols 1 --reality-domain yes --entry-host strict.example.com
        autoInstallValidateRequiredInputs
    )
}

runAutoInstallTwoDigitSingleProtocolRegression() {
    local outputFile
    outputFile="${TMP_DIR}/auto-install-two-digit-single-protocol.txt"
    (
        source "${PROJECT_ROOT}/shell/core/locale.sh"
        AUTO_INSTALL=true
        installTools() { :; }
        initTLSNginxConfig() { return 1; }
        readAcmeTLS() { :; }
        errorCard() { printf 'ERROR:%s\n' "$*"; }
        statusCard() { :; }
        progressCard() { printf 'PROGRESS:%s\n' "$*"; }
        successCard() { :; }
        readLastInstallationConfig() { :; }
        unInstallSubscribe() { :; }
        protocolSelectionShowRiskNotes() { :; }
        selectCoreInstallProtocols sing-box 31
        customSingBoxInstallApply
    ) >"${outputFile}" 2>&1 || true
    ! grep -q '多选请使用英文逗号分隔' "${outputFile}"
    grep -q 'TUIC' "${outputFile}"
}

runParseInstallArgsMissingValueRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/runtime.sh"
        parseInstallArgs --domain --port 443 --core sing-box --unknown-option ignored --user alice
        [[ -z "${AUTO_DOMAIN}" ]]
        [[ "${AUTO_PORT}" == "443" ]]
        [[ "${AUTO_CORE}" == "sing-box" ]]
        [[ "${AUTO_USER}" == "alice" ]]
    )
}

runClientNameSuffixPreservesRandomPrefixRegression() {
    (
        set -euo pipefail
        currentClients='[{"id":"11111111-1111-1111-1111-111111111111","email":"padm-abcdef12-VLESS_TCP/TLS_Vision"},{"uuid":"22222222-2222-2222-2222-222222222222","name":"padm-abcdef12-VLESS_Reality_Vision"}]'
        protocolSelectionIncludes() {
            local type=$1
            local target=$2
            [[ ",${type}," == *",${target},"* ]]
        }
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/cores.sh"
        local xrayUsers singboxUsers
        xrayUsers=$(initXrayClients 27)
        singboxUsers=$(initSingBoxClients 1)
        jq -e '.[0].email == "padm-abcdef12-VLESS_TCP/TLS_Vision"' <<<"${xrayUsers}" >/dev/null
        jq -e '.[0].name == "padm-abcdef12-VLESS_Reality_Vision"' <<<"${singboxUsers}" >/dev/null

        currentClients='[{"password":"trojan-secret","email":"padm-abcdef12-Trojan_gRPC"}]'
        xrayUsers=$(initXrayClients 25)
        jq -e '.[0].password == "trojan-secret" and .[0].email == "padm-abcdef12-Trojan_gRPC"' <<<"${xrayUsers}" >/dev/null
        xrayUsers=$(initXrayClients 29)
        jq -e '.[0].password == "trojan-secret" and .[0].email == "padm-abcdef12-trojan_tcp"' <<<"${xrayUsers}" >/dev/null

        currentClients='{}'
        if initXrayClients 1 >/dev/null 2>&1 || initSingBoxClients 1 >/dev/null 2>&1; then
            return 1
        fi
        currentClients='[{"id":"11111111-1111-1111-1111-111111111111"}]'
        if initXrayClients 1 >/dev/null 2>&1 || initSingBoxClients 1 >/dev/null 2>&1; then
            return 1
        fi
    )
}

resolveReleaseWorkflowVersionForRegression() {
    local isReleaseCommit=$1
    local currentVersion=$2
    local latestTag=$3
    local commits=$4
    local releaseVersion needsBump
    local baseVersion major minor patch bump commitMessage

    releaseWorkflowCommitRequiresMajorBump() {
        local commitMessage=$1
        echo "${commitMessage}" | grep -qE '^[a-zA-Z]+(\([^)]*\))?!:|BREAKING CHANGE:'
    }

    releaseWorkflowCommitRequiresMinorBump() {
        local commitMessage=$1
        echo "${commitMessage}" | grep -qE '^feat(\([^)]*\))?:'
    }

    releaseWorkflowCommitRequiresPatchBump() {
        local commitMessage=$1
        echo "${commitMessage}" | grep -qE '^(fix|perf|refactor|docs|test|build|ci|chore)(\([^)]*\))?:'
    }

    if [[ "${isReleaseCommit}" == "true" ]]; then
        releaseVersion="${currentVersion}"
        needsBump=false
    else
        baseVersion=${latestTag#v}
        major=${baseVersion%%.*}
        minor=${baseVersion#*.}
        minor=${minor%%.*}
        patch=${baseVersion##*.}
        bump=none

        while IFS= read -r commitMessage; do
            if releaseWorkflowCommitRequiresMajorBump "${commitMessage}"; then
                bump=major
                break
            elif [[ "${bump}" != "minor" ]] && releaseWorkflowCommitRequiresMinorBump "${commitMessage}"; then
                bump=minor
            elif [[ "${bump}" == "none" ]] && releaseWorkflowCommitRequiresPatchBump "${commitMessage}"; then
                bump=patch
            fi
        done <<<"${commits}"

        case "${bump}" in
        major)
            major=$((major + 1))
            minor=0
            patch=0
            ;;
        minor)
            minor=$((minor + 1))
            patch=0
            ;;
        patch)
            patch=$((patch + 1))
            ;;
        esac

        releaseVersion="v${major}.${minor}.${patch}"
        if [[ "${releaseVersion}" != "${currentVersion}" ]]; then
            needsBump=true
        else
            needsBump=false
        fi
    fi
    printf '%s %s\n' "${releaseVersion}" "${needsBump}"
}

runReleaseWorkflowVersionRegression() {
    local result
    result=$(resolveReleaseWorkflowVersionForRegression false v1.2.0 v1.2.0 $'fix(update): harden script refresh rollback')
    [[ "${result}" == "v1.2.1 true" ]]
    result=$(resolveReleaseWorkflowVersionForRegression false v1.2.0 v1.2.0 $'feat(subscription): add new flow')
    [[ "${result}" == "v1.3.0 true" ]]
    result=$(resolveReleaseWorkflowVersionForRegression false v1.2.0 v1.2.0 $'style: whitespace only')
    [[ "${result}" == "v1.2.0 false" ]]
    result=$(resolveReleaseWorkflowVersionForRegression false v0.0.0 v0.0.0 $'feat(core): initial release')
    [[ "${result}" == "v0.1.0 true" ]]
    result=$(resolveReleaseWorkflowVersionForRegression true v1.3.0 v1.2.0 $'chore(release): v1.3.0')
    [[ "${result}" == "v1.3.0 false" ]]
}

runVersionHelpersRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/version.sh"

        local nextVersion versionFile standaloneVersionFile
        nextVersion=$(nextScriptVersionFromCommits v1.2.0 $'fix(update): harden script refresh rollback')
        [[ "${nextVersion}" == "1.2.1" ]]
        nextVersion=$(nextScriptVersionFromCommits v1.2.0 $'feat(subscription): add new flow')
        [[ "${nextVersion}" == "1.3.0" ]]
        nextVersion=$(nextScriptVersionFromCommits v1.2.0 $'style: whitespace only')
        [[ "${nextVersion}" == "1.2.0" ]]

        versionFile="${TMP_DIR}/version-helper-version.sh"
        cat >"${versionFile}" <<'EOF'
#!/usr/bin/env bash
SCRIPT_VERSION="1.2.0"
EOF
        setScriptVersion v1.2.3 "${versionFile}"
        grep -q '^SCRIPT_VERSION="1\.2\.3"$' "${versionFile}"

        standaloneVersionFile="${TMP_DIR}/version-helper-standalone-version.sh"
        cat >"${standaloneVersionFile}" <<'EOF'
#!/usr/bin/env bash
SCRIPT_VERSION="1.2.0"
EOF
        bash -c '
            set -euo pipefail
            source "$1"
            setScriptVersion v1.2.4 "$2"
            grep -q "^SCRIPT_VERSION=\"1\\.2\\.4\"$" "$2"
        ' _ "${PROJECT_ROOT}/shell/core/version.sh" "${standaloneVersionFile}"
    )
}

runPortHoppingWithoutPersistentRegression() (
    set -euo pipefail
    AUTO_INSTALL=
    lastInstallationConfig=
    source "${PROJECT_ROOT}/shell/core/network.sh"
    source "${PROJECT_ROOT}/shell/core/protocol_runtime.sh"
    padmFirewallStateWithLock() { "$@"; }

    local natStateFile="${TMP_DIR}/port-hopping-nat.state"
    local allowCalls=0
    local denyCalls=0
    local allowPortShouldFail=false
    local downloadCount=0
    local inputCount=0
    local rangeMode=invalid-hyphen
    local iptablesWriteCalls=0
    local iptablesDeleteShouldFail=false
    local iptablesSaveShouldFail=false
    local rc
    local uploadCount=0
    local hysteriaNetworkMode=1
    local warnLog="${TMP_DIR}/port-hopping-warn.log"
    : >"${warnLog}"
    : >"${natStateFile}"

    statusCard() {
        printf '%s|%s|%s\n' "$1" "$2" "${3:-}" >>"${warnLog}"
    }
    autoRead() {
        case "$1" in
        port_hopping_range)
            inputCount=$((inputCount + 1))
            if [[ "${rangeMode}" == "single" && "${inputCount}" == "1" ]]; then
                printf -v "$3" '%s' '33001'
            elif [[ "${inputCount}" == "1" ]]; then
                printf -v "$3" '%s' '33000-33002x'
            else
                printf -v "$3" '%s' '33000-33002'
            fi
            ;;
        port_hopping_menu)
            printf -v "$3" '%s' "${hoppingMenuChoice:-2}"
            ;;
        hysteria_download_speed)
            downloadCount=$((downloadCount + 1))
            if [[ "${downloadCount}" == "1" ]]; then
                printf -v "$3" '%s' '120abc'
            else
                printf -v "$3" '%s' '120'
            fi
            ;;
        hysteria_upload_speed)
            uploadCount=$((uploadCount + 1))
            if [[ "${uploadCount}" == "1" ]]; then
                printf -v "$3" '%s' '60abc'
            else
                printf -v "$3" '%s' '60'
            fi
            ;;
        hysteria_bandwidth_mode)
            printf -v "$3" '%s' "${hysteriaNetworkMode}"
            ;;
        *)
            printf -v "$3" '%s' ''
            ;;
        esac
    }
    allowPort() {
        printf 'allow:%s:%s\n' "$1" "${2:-tcp}" >>"${warnLog}"
        allowCalls=$((allowCalls + 1))
        [[ "${allowPortShouldFail}" != "true" ]]
    }
    denyPort() {
        printf 'deny:%s:%s\n' "$1" "${2:-tcp}" >>"${warnLog}"
        denyCalls=$((denyCalls + 1))
    }
    readSingBoxConfig() {
        hysteriaPort=
        tuicPort=
    }
    hysteria2RequireSingBoxField() { return 0; }
    command() {
        if [[ "${1:-}" == "-v" && "${2:-}" == "netfilter-persistent" ]]; then
            return 1
        fi
        builtin command "$@"
    }
    sudo() { "$@"; }
    iptables() {
        if [[ "$*" == *"-A PREROUTING"* || "$*" == *"-D PREROUTING"* ]]; then
            iptablesWriteCalls=$((iptablesWriteCalls + 1))
        fi
        if [[ "$*" == *"-A PREROUTING"* ]]; then
            if [[ "$*" == *"neil1123-vip_tuic_portHopping"* ]]; then
                cat >"${natStateFile}" <<'EOF'
-A PREROUTING -p udp -m udp --dport 12000:12005 -m comment --comment keep-other-rule -j DNAT --to-destination :12095
-A PREROUTING -p udp -m udp --dport 33000:33002 -m comment --comment neil1123-vip_tuic_portHopping -j DNAT --to-destination :26451
EOF
            else
                cat >"${natStateFile}" <<'EOF'
-A PREROUTING -p udp -m udp --dport 12000:12005 -m comment --comment keep-other-rule -j DNAT --to-destination :12095
-A PREROUTING -p udp -m udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295
EOF
            fi
            return 0
        fi
        if [[ "$*" == *"-D PREROUTING"* ]]; then
            [[ "${iptablesDeleteShouldFail}" != "true" ]] || return 1
            if [[ "$*" == *"--comment neil1123-vip_hysteria2_portHopping"* ]]; then
                awk '!/neil1123-vip_hysteria2_portHopping/' "${natStateFile}" >"${natStateFile}.tmp"
                mv "${natStateFile}.tmp" "${natStateFile}"
                return 0
            fi
            if [[ "$*" == *"--comment neil1123-vip_tuic_portHopping"* ]]; then
                awk '!/neil1123-vip_tuic_portHopping/' "${natStateFile}" >"${natStateFile}.tmp"
                mv "${natStateFile}.tmp" "${natStateFile}"
                return 0
            fi
            local line=${*: -1}
            if [[ "${line}" == "2" ]]; then
                printf '%s\n' "-A PREROUTING -p udp -m udp --dport 12000:12005 -m comment --comment keep-other-rule -j DNAT --to-destination :12095" >"${natStateFile}"
            elif [[ "${line}" == "1" ]]; then
                : >"${natStateFile}"
            fi
            return 0
        fi
        if [[ "$*" == *"-L PREROUTING --line-numbers"* ]]; then
            if [[ -s "${natStateFile}" ]]; then
                printf '1   DNAT       udp  --  anywhere anywhere udp dpts:12000:12005 /* keep-other-rule */ to::12095\n'
                if grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"; then
                    printf '2   DNAT       udp  --  anywhere anywhere udp dpts:33000:33002 /* neil1123-vip_hysteria2_portHopping */ to::16295\n'
                fi
                if grep -q 'neil1123-vip_tuic_portHopping' "${natStateFile}"; then
                    printf '2   DNAT       udp  --  anywhere anywhere udp dpts:33000:33002 /* neil1123-vip_tuic_portHopping */ to::26451\n'
                fi
            fi
            return 0
        fi
        return 0
    }
    iptables-save() {
        [[ "${iptablesSaveShouldFail}" != "true" ]] || return 1
        [[ -s "${natStateFile}" ]] && cat "${natStateFile}"
        return 0
    }

    rhelLike=false
    downloadCount=0
    uploadCount=0
    : >"${warnLog}"
    initHysteria2Network
    grep -q '带宽不合法' "${warnLog}"
    [[ "${hysteria2ClientDownloadSpeed}" == "120" ]]
    [[ "${hysteria2ClientUploadSpeed}" == "60" ]]

    hysteriaNetworkMode=brutal
    hysteria2BandwidthMode=brutal
    initHysteria2Network
    [[ "${hysteria2BandwidthMode}" == brutal ]]

    hysteriaNetworkMode=2
    hysteria2ObfsType=salamander
    hysteria2ObfsPassword=existing-secret
    initHysteria2Network
    [[ "${hysteria2BandwidthMode}" == bbr ]]
    [[ -z "${hysteria2ClientDownloadSpeed}" && -z "${hysteria2ClientUploadSpeed}" ]]
    [[ "${hysteria2ObfsType}" == salamander && "${hysteria2ObfsPassword}" == existing-secret ]]

    inputCount=0
    : >"${warnLog}"
    portHoppingStart=
    portHoppingEnd=
    addPortHopping hysteria2 16295
    [[ -s "${natStateFile}" ]]
    padmFirewallStateHas 'forward:iptables:hysteria2:33000:33002:16295'
    grep -q '范围不合法' "${warnLog}"
    [[ "${allowCalls}" == "1" ]]
    grep -Eq '端口跳跃持久化|未检测到 netfilter-persistent' "${warnLog}"

    rangeMode=single
    inputCount=0
    hysteria2PortHoppingStart=
    hysteria2PortHoppingEnd=
    : >"${natStateFile}"
    addPortHopping hysteria2 16295
    grep -q '范围不合法' "${warnLog}"
    grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"
    rangeMode=invalid-hyphen

    readPortHopping hysteria2 16295
    [[ "${hysteria2PortHoppingStart}" == "33000" ]]
    [[ "${hysteria2PortHoppingEnd}" == "33002" ]]

    deletePortHoppingRules hysteria2 33000 33002 16295
    grep -q 'keep-other-rule' "${natStateFile}"
    ! grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"
    grep -qx 'deny:33000:33002:udp' "${warnLog}"
    ! padmFirewallStateHas 'forward:iptables:hysteria2:33000:33002:16295'

    : >"${natStateFile}"
    hysteria2PortHoppingStart=33000
    hysteria2PortHoppingEnd=33002
    tuicPortHoppingStart=
    tuicPortHoppingEnd=
    addPortHopping tuic 26451
    grep -q 'neil1123-vip_tuic_portHopping' "${natStateFile}"
    padmFirewallStateHas 'forward:iptables:tuic:33000:33002:26451'
    readPortHopping tuic 26451
    [[ "${tuicPortHoppingStart}" == "33000" ]]
    [[ "${tuicPortHoppingEnd}" == "33002" ]]

    : >"${natStateFile}"
    inputCount=1
    hysteria2PortHoppingStart=
    hysteria2PortHoppingEnd=
    iptablesSaveShouldFail=true
    set +e
    addPortHopping hysteria2 16295 >/dev/null 2>&1
    rc=$?
    set -e
    iptablesSaveShouldFail=false
    [[ "${rc}" == "1" ]]
    ! grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"

    (
        local natStateFile="${TMP_DIR}/port-hopping-guard-nat.state"
        local PADM_FIREWALL_STATE_FILE="${TMP_DIR}/port-hopping-guard-firewall.state"
        local writeCallsBefore=${iptablesWriteCalls}
        local allowCallsBefore=${allowCalls}
        local saveStatus=1 savedRule
        singBoxTuicPort=26451
        rm -f "${PADM_FIREWALL_STATE_FILE}"
        cat >"${natStateFile}" <<'EOF'
-A PREROUTING -p udp --dport 34000:34002 -m comment --comment neil1123-vip_tuic_portHopping -j DNAT --to-destination :26450
EOF
        iptables-save() {
            cat "${natStateFile}"
            return "${saveStatus}"
        }
        inputCount=1
        hysteria2PortHoppingStart=
        hysteria2PortHoppingEnd=
        regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
        grep -q '防火墙转发规则读取失败' "${warnLog}"
        [[ "${iptablesWriteCalls}" == "${writeCallsBefore}" ]]
        [[ "${allowCalls}" == "${allowCallsBefore}" ]]
        [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]
        saveStatus=0
        cat >"${natStateFile}" <<'EOF'
-A PREROUTING -p udp --dport 32000:33000 -m comment --comment "neil1123-vip_tuic_portHopping" -j DNAT --to-destination :26450
EOF
        inputCount=1
        regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
        grep -q '范围与现有端口跳跃规则重叠' "${warnLog}"
        [[ "${iptablesWriteCalls}" == "${writeCallsBefore}" ]]
        [[ "${allowCalls}" == "${allowCallsBefore}" ]]
        [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]
        grep -q 'neil1123-vip_tuic_portHopping' "${natStateFile}"
        ! grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"
        for savedRule in \
            '-A PREROUTING -p udp --dport 32000:33000 -m comment --comment keep-other-rule -j DNAT --to-destination :26450' \
            '-A PREROUTING -p udp -m multiport --dports 32000,33000:33002,34000 -j DNAT --to-destination :26450' \
            '-A PREROUTING -p udp -m multiport --dports 32000:33000,34000 -j DNAT --to-destination :26450' \
            '-A PREROUTING -p udp --dport 33000:33002 -j DNAT --to-destination 192.0.2.1:16295' \
            '-A PREROUTING -p udp --dport 33000:33002 -j DNAT --to-destination [2001:db8::1]:16295'; do
            printf '%s\n' "${savedRule}" >"${natStateFile}"
            inputCount=1
            regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
            [[ "${iptablesWriteCalls}" == "${writeCallsBefore}" && "${allowCalls}" == "${allowCallsBefore}" ]]
            [[ ! -e "${PADM_FIREWALL_STATE_FILE}" && "$(<"${natStateFile}")" == "${savedRule}" ]]
        done
        cat >"${natStateFile}" <<'EOF'
-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_tuic_portHopping-other -j DNAT --to-destination :26450
EOF
        inputCount=1
        regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
        [[ "${iptablesWriteCalls}" == "${writeCallsBefore}" && "${allowCalls}" == "${allowCallsBefore}" ]]
        cat >"${natStateFile}" <<'EOF'
-A PREROUTING -p udp --dport 34000:34002 -m comment --comment neil1123-vip_tuic_portHopping -j DNAT --to-destination :26450
-A PREROUTING -p tcp --dport 33000:33002 -m comment --comment neil1123-vip_tuic_portHopping -j DNAT --to-destination :26450
-A PREROUTING -p udp --dport 33000:33002 -j DNAT --to-destination :16295
-A PREROUTING -p udp -m multiport --dports 33000:33002,34000 -j DNAT --to-destination :16295
EOF
        inputCount=1
        regressionExpectStatus 0 addPortHopping hysteria2 16295 >/dev/null 2>&1
        [[ "${iptablesWriteCalls}" == "$((writeCallsBefore + 1))" ]]
        grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"
    )

    (
        local rhelLike=true forwardFixture
        local queryStatus=0 firewallCalls=0
        hysteria2PortHoppingStart=
        hysteria2PortHoppingEnd=
        systemctl() { return 0; }
        sudo() {
            if [[ "$*" == 'firewall-cmd --zone=public --permanent --list-forward-ports' ]]; then
                printf '%s\n' "${forwardFixture}"
                return "${queryStatus}"
            fi
            firewallCalls=$((firewallCalls + 1))
        }
        for forwardFixture in port=32000-33000:proto=udp:toport=26450 port=33001:proto=udp:toport=16295:toaddr=192.0.2.1 port=33001:proto=udp:toport=16295:toaddr=::1; do
            inputCount=1
            regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
            [[ "${firewallCalls}" == 0 ]]
        done
        forwardFixture=port=34000:proto=udp:toport=26450
        queryStatus=1
        inputCount=1
        regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
        [[ "${firewallCalls}" == 0 ]]
    )

    inputCount=1
    allowPortShouldFail=true
    set +e
    addPortHopping hysteria2 16295 >/dev/null 2>&1
    rc=$?
    set -e
    allowPortShouldFail=false
    [[ "${rc}" == "1" ]]
    ! grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"

    cat >"${natStateFile}" <<'EOF'
-A PREROUTING -p udp -m udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295
EOF
    local denyCallsBeforeDelete=${denyCalls}
    iptablesDeleteShouldFail=true
    set +e
    deletePortHoppingRules hysteria2 33000 33002 16295 >/dev/null 2>&1
    rc=$?
    set -e
    iptablesDeleteShouldFail=false
    [[ "${rc}" == "1" ]]
    grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"
    [[ "${denyCalls}" == "${denyCallsBeforeDelete}" ]]
    cleanupPadmFirewallRules
    ! grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"
    [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]

    (
        local natStateFile="${TMP_DIR}/port-hopping-exact-delete.state"
        local deleteLog="${TMP_DIR}/port-hopping-exact-delete.log"
        local PADM_FIREWALL_STATE_FILE="${TMP_DIR}/port-hopping-exact-delete-firewall.state"
        local readStatus=1 beforeRules
        rm -f "${PADM_FIREWALL_STATE_FILE}"
        : >"${deleteLog}"
        cat >"${natStateFile}" <<'EOF'
-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16294
-A PREROUTING -p udp --dport 33000:33002 -m comment --comment "neil1123-vip_hysteria2_portHopping" -j DNAT --to-destination :16295
-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping-other -j DNAT --to-destination :16295
-A PREROUTING -p tcp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295
-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_tuic_portHopping -j DNAT --to-destination :26451
-A PREROUTING -p udp --dport 34000:34002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295
EOF
        beforeRules=$(<"${natStateFile}")
        iptables-save() {
            [[ "$*" == '-t nat' ]] || return 99
            cat "${natStateFile}"
            return "${readStatus}"
        }
        iptables() {
            [[ "$1 $2 $3 $4" == '-t nat -D PREROUTING' && "$5" =~ ^[0-9]+$ ]] || return 99
            printf '%s\n' "$5" >>"${deleteLog}"
            awk -v line="$5" 'NR != line' "${natStateFile}" >"${natStateFile}.tmp"
            mv "${natStateFile}.tmp" "${natStateFile}"
        }
        regressionExpectStatus 1 deletePortHoppingRules hysteria2 33000 33002 16295
        [[ ! -s "${deleteLog}" && "$(<"${natStateFile}")" == "${beforeRules}" ]]
        readStatus=0
        regressionExpectStatus 0 deletePortHoppingRules hysteria2 33000 33002 16295
        [[ "$(<"${deleteLog}")" == 2 ]]
        grep -q -- '--to-destination :16294' "${natStateFile}"
        grep -q -- '--dport 34000:34002' "${natStateFile}"
        grep -q 'neil1123-vip_hysteria2_portHopping-other' "${natStateFile}"
        grep -q -- '-p tcp' "${natStateFile}"
        grep -q 'neil1123-vip_tuic_portHopping' "${natStateFile}"
        : >"${deleteLog}"
        cleanupPadmFirewallRules
        [[ "$(<"${deleteLog}")" == $'5\n1\n3' ]]
        [[ "$(wc -l <"${natStateFile}")" == 2 ]]
        grep -q 'neil1123-vip_hysteria2_portHopping-other' "${natStateFile}"
        grep -q -- '-p tcp' "${natStateFile}"
    )

    (
        local persistExitStatus=0
        local initialAllowCalls=${allowCalls}
        command() {
            if [[ "${1:-}" == "-v" && "${2:-}" == netfilter-persistent ]]; then
                return 0
            fi
            builtin command "$@"
        }
        netfilter-persistent() {
            [[ "$*" == save ]] || return 99
            return "${persistExitStatus}"
        }
        portHoppingPersistIptablesRules
        for persistExitStatus in 2 3; do
            regressionExpectStatus 1 portHoppingPersistIptablesRules
            inputCount=1
            : >"${warnLog}"
            : >"${natStateFile}"
            regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
            grep -q '端口跳跃添加失败' "${warnLog}"
            ! grep -Eq '添加成功|未检测到 netfilter-persistent' "${warnLog}"
            ! grep -q 'neil1123-vip_hysteria2_portHopping' "${natStateFile}"
            grep -q 'keep-other-rule' "${natStateFile}"
            ! padmFirewallStateHas 'forward:iptables:hysteria2:33000:33002:16295'
            [[ "${allowCalls}" == "${initialAllowCalls}" ]]
            regressionExpectStatus 1 rollbackPortHoppingIptablesRule hysteria2 33000 33002 16295
        done
    )

    (
        local saveLog="${TMP_DIR}/port-hopping-read-save.log"
        local savedRules='-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295
-A PREROUTING -p udp --dport 34001 -m comment --comment neil1123-vip_tuic_portHopping -j DNAT --to-destination :26451'
        iptables-save() {
            printf 'save\n' >>"${saveLog}"
            [[ "${iptablesSaveShouldFail}" != true ]] || return 1
            printf '%s\n' "${savedRules}"
        }
        : >"${saveLog}"
        readPortHopping hysteria2 16295
        [[ "${hysteria2PortHopping}" == "33000-33002" ]]
        [[ "$(wc -l <"${saveLog}")" == 1 ]]
        readPortHopping tuic 26451
        [[ "${tuicPortHopping}" == "34001-34001" ]]
        readPortHopping hysteria2 16296
        [[ -z "${hysteria2PortHopping}" && -z "${hysteria2PortHoppingStart}" && -z "${hysteria2PortHoppingEnd}" ]]
        readPortHopping tuic 16295
        [[ -z "${tuicPortHopping}" ]]
        savedRules='-A PREROUTING -p udp --dport 32000:32002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16294
-A PREROUTING -p udp --dport 33000:33002 -m comment --comment "neil1123-vip_hysteria2_portHopping" -j DNAT --to-destination :16295'
        readPortHopping hysteria2 16295
        [[ "${hysteria2PortHopping}" == "33000-33002" ]]
        local invalidPorts
        for invalidPorts in 0 65536 33002:33000 33000:65536 33000:33002x 33000:33002:33003; do
            savedRules="-A PREROUTING -p udp --dport ${invalidPorts} -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295"
            readPortHopping hysteria2 16295
            [[ -z "${hysteria2PortHopping}" && -z "${hysteria2PortHoppingStart}" && -z "${hysteria2PortHoppingEnd}" ]]
        done
        savedRules='-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping-other -j DNAT --to-destination :16295'
        readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" ]]
        savedRules='-A PREROUTING -p tcp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295'
        readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" ]]
        savedRules='-A OUTPUT -p udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295
-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j SNAT --to-destination :16295'
        readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" ]]
        savedRules=
        readPortHopping tuic 26451
        [[ -z "${tuicPortHopping}" ]]
        savedRules='-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295'
        iptables-save() { printf '%s\n' "${savedRules}"; return 1; }
        hysteria2PortHopping=stale-range
        hysteria2PortHoppingStart=33000
        hysteria2PortHoppingEnd=33002
        regressionExpectStatus 1 readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}${hysteria2PortHoppingStart}${hysteria2PortHoppingEnd}" ]] || return 1
    )

    (
        local PADM_FIREWALL_STATE_FILE="${TMP_DIR}/port-hopping-read-runtime.state"
        local savedRules='-A PREROUTING -p udp --dport 33000:33002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295'
        local queryStatus=0 firewalldActive=true forwardFixture stateBefore
        iptables-save() {
            [[ "$*" == '-t nat' ]] || return 99
            printf '%s\n' "${savedRules}"
            return "${queryStatus}"
        }
        printf '%s\n' 'forward:iptables:hysteria2:33000:33002:16295' >"${PADM_FIREWALL_STATE_FILE}"
        stateBefore=$(<"${PADM_FIREWALL_STATE_FILE}")
        readPortHopping hysteria2 16295
        [[ "${hysteria2PortHopping}" == 33000-33002 ]]
        savedRules+=$'\n'"${savedRules}"
        readPortHopping hysteria2 16295
        [[ "${hysteria2PortHopping}" == 33000-33002 ]]
        savedRules+=$'\n''-A PREROUTING -p udp --dport 34000:34002 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295'
        regressionExpectStatus 1 readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" && "$(<"${PADM_FIREWALL_STATE_FILE}")" == "${stateBefore}" ]]
        rm -f "${PADM_FIREWALL_STATE_FILE}"
        regressionExpectStatus 1 readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" ]]
        printf '%s\n' "${stateBefore}" >"${PADM_FIREWALL_STATE_FILE}"
        savedRules=
        readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" && "$(<"${PADM_FIREWALL_STATE_FILE}")" == "${stateBefore}" ]]
        savedRules='-A PREROUTING -p udp --dport 33000 -m comment --comment neil1123-vip_hysteria2_portHopping -j DNAT --to-destination :16295'
        regressionExpectStatus 1 readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" && "$(<"${PADM_FIREWALL_STATE_FILE}")" == "${stateBefore}" ]]
        queryStatus=1
        regressionExpectStatus 1 readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" && "$(<"${PADM_FIREWALL_STATE_FILE}")" == "${stateBefore}" ]]
        printf '%s\n' 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002' >"${PADM_FIREWALL_STATE_FILE}"
        stateBefore=$(<"${PADM_FIREWALL_STATE_FILE}")
        systemctl() { [[ "${firewalldActive}" == true ]]; }
        sudo() {
            [[ "$*" == 'firewall-cmd --zone=public --list-forward-ports' ]] || return 99
            printf '%s\n' "${forwardFixture}"
            return "${queryStatus}"
        }
        queryStatus=0
        forwardFixture='port=33000:proto=udp:toport=16295 port=33001:proto=udp:toport=16295 port=33002:proto=udp:toport=16295'
        readPortHopping hysteria2 16295
        [[ "${hysteria2PortHopping}" == 33000-33002 ]]
        for forwardFixture in port=33000:proto=udp:toport=16295 'port=33000:proto=udp:toport=16295 port=33002:proto=udp:toport=16295'; do
            regressionExpectStatus 1 readPortHopping hysteria2 16295
            [[ -z "${hysteria2PortHopping}" ]]
        done
        for forwardFixture in '' port=33000:proto=udp:toport=16295:toaddr=192.0.2.1 port=33000:proto=udp:toport=16295:toaddr=::1; do
            readPortHopping hysteria2 16295
            [[ -z "${hysteria2PortHopping}" ]]
        done
        queryStatus=1
        forwardFixture=port=33000:proto=udp:toport=16295
        regressionExpectStatus 1 readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" ]]
        firewalldActive=false
        readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" && "$(<"${PADM_FIREWALL_STATE_FILE}")" == "${stateBefore}" ]]
    )

    (
        # 旧规则消失后，重新添加先回收所有旧范围；清理失败保留归属供重试。
        local PADM_FIREWALL_STATE_FILE="${TMP_DIR}/port-hopping-readd-firewall.state"
        local natStateFile="${TMP_DIR}/port-hopping-readd-nat.state"
        local cleanupLog="${TMP_DIR}/port-hopping-readd-cleanup.log"
        local denyStatus=1 addCalls=0
        local oldKey='forward:iptables:hysteria2:33000:33002:16295'
        local secondKey='forward:iptables:hysteria2:33500:33502:16295'
        printf '%s\n' "${oldKey}" "${secondKey}" >"${PADM_FIREWALL_STATE_FILE}"
        : >"${natStateFile}"
        : >"${cleanupLog}"
        iptables-save() { cat "${natStateFile}"; }
        iptables() {
            [[ "$1 $2 $3 $4" == '-t nat -A PREROUTING' ]] || return 99
            addCalls=$((addCalls + 1))
            printf -- '-A PREROUTING -p udp --dport %s -m comment --comment %s -j DNAT --to-destination %s\n' \
                "${8}" "${12}" "${16}" >>"${natStateFile}"
        }
        autoRead() { printf -v "$3" '%s' '34000-34002'; }
        allowPort() { return 0; }
        denyPort() {
            printf '%s:%s\n' "$1" "${2:-tcp}" >>"${cleanupLog}"
            return "${denyStatus}"
        }
        readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" ]]
        regressionExpectStatus 1 addPortHopping hysteria2 16295
        [[ "${addCalls}" == 0 && ! -s "${natStateFile}" ]]
        padmFirewallStateHas "${oldKey}"
        padmFirewallStateHas "${secondKey}"
        grep -q '旧端口跳跃规则清理失败，已取消添加端口跳跃' "${warnLog}"
        denyStatus=0
        addPortHopping hysteria2 16295
        [[ "${addCalls}" == 1 ]]
        ! padmFirewallStateHas "${oldKey}"
        ! padmFirewallStateHas "${secondKey}"
        padmFirewallStateHas 'forward:iptables:hysteria2:34000:34002:16295'
        grep -qx '33000:33002:udp' "${cleanupLog}"
        grep -qx '33500:33502:udp' "${cleanupLog}"
        readPortHopping hysteria2 16295
        [[ "${hysteria2PortHopping}" == 34000-34002 ]]
    )

    (
        # 未记录的旧规则可按空格或换行输出；只取目标 UDP 规则的数值边界。
        local rhelLike=true forwardFixture separator queryStatus=0
        local readLog="${TMP_DIR}/port-hopping-read-firewalld.log"
        local -a rules=(
            port=33002:proto=udp:toport=16295
            port=33000:proto=udp:toport=16295
            port=33001:proto=udp:toport=16295
            port=32000:proto=tcp:toport=16295
            port=31000:proto=udp:toport=26451
            port=99999:proto=udp:toport=16295
        )
        padmFirewalldForwardStateKeyForTarget() { return 1; }
        padmIptablesForwardStateKeyForTarget() { return 1; }
        systemctl() { return 0; }
        sudo() {
            [[ "$*" == 'firewall-cmd --zone=public --list-forward-ports' ]]
            printf 'query\n' >>"${readLog}"
            [[ "${queryStatus}" == 0 ]] || return 1
            printf '%s\n' "${forwardFixture}"
        }
        for separator in ' ' $'\n'; do
            forwardFixture=$(IFS="${separator}"; printf '%s' "${rules[*]}")
            : >"${readLog}"
            readPortHopping hysteria2 16295
            [[ "${hysteria2PortHopping}" == 33000-33002 && "$(wc -l <"${readLog}")" == 1 ]]
        done
        forwardFixture=port=34001:proto=udp:toport=26451
        readPortHopping tuic 26451
        [[ "${tuicPortHopping}" == 34001-34001 ]]
        for forwardFixture in '' port=32000:proto=tcp:toport=16295; do
            readPortHopping hysteria2 16295
            [[ -z "${hysteria2PortHopping}" ]]
        done
        forwardFixture='port=33000:proto=udp:toport=16295 port=33002:proto=udp:toport=16295'
        regressionExpectStatus 1 readPortHopping hysteria2 16295
        [[ -z "${hysteria2PortHopping}" ]]
        queryStatus=1
        tuicPortHopping=stale-range
        tuicPortHoppingStart=34001
        tuicPortHoppingEnd=34001
        regressionExpectStatus 1 readPortHopping tuic 26451
        [[ -z "${tuicPortHopping}${tuicPortHoppingStart}${tuicPortHoppingEnd}" ]] || return 1
    )

    (
        local firewalldLog="${TMP_DIR}/port-hopping-firewalld.log"
        local masquerade=false
        local firewalldActive=true
        local removeFailurePort=
        local addFailurePort=
        local removeAlwaysFailurePort=
        local removeMasqueradeFailure=false
        local hoppingMenuChoice=2 singBoxHysteria2Port=16295
        local rc
        local port spec
        local -A fixtureForwardPorts=()
        PADM_FIREWALL_STATE_FILE="${TMP_DIR}/port-hopping-firewall.state"
        rm -f "${PADM_FIREWALL_STATE_FILE}"
        : >"${firewalldLog}"
        rhelLike=true
        inputCount=1
        hysteria2PortHoppingStart=
        hysteria2PortHoppingEnd=
        systemctl() {
            if [[ "$*" == "status firewalld" && "${firewalldActive}" == "true" ]]; then
                printf 'Active: active (running)\n'
            fi
            [[ "${firewalldActive}" == "true" ]]
        }
        command() {
            [[ "$*" != "-v iptables" && "$*" != "-v netfilter-persistent" ]] || return 1
            builtin command "$@"
        }
        refreshManagedProtocolSubscriptions() {
            printf 'refresh:%s\n' "$1" >>"${firewalldLog}"
        }
        sudo() { "$@"; }
        firewall-cmd() {
            [[ "${firewalldActive}" == true ]] || return 1
            local originalArgs=" $* "
            local -a filteredArgs=()
            local arg
            if [[ "$*" != "--reload" && "${originalArgs}" != *" --zone=public "* ]]; then
                return 1
            fi
            for arg in "$@"; do
                [[ "${arg}" == "--zone=public" || "${arg}" == "--permanent" ]] || filteredArgs+=("${arg}")
            done
            set -- "${filteredArgs[@]}"
            case "$1" in
            --query-masquerade)
                [[ -z "${masqueradeQueryStatus:-}" ]] || return "${masqueradeQueryStatus}"
                [[ "${masquerade}" == "true" ]]
                ;;
            --query-forward-port=*)
                spec=${1#--query-forward-port=port=}
                port=${spec%%:*}
                [[ -n "${fixtureForwardPorts[${port}]:-}" ]]
                ;;
            --reload) return 0 ;;
            --list-forward-ports)
                for port in "${!fixtureForwardPorts[@]}"; do
                    printf 'port=%s:proto=udp:toport=16295\n' "${port}"
                done
                ;;
            --add-masquerade)
                masquerade=true
                printf 'masquerade:add\n' >>"${firewalldLog}"
                ;;
            --remove-masquerade)
                [[ "${removeMasqueradeFailure}" != true ]] || return 1
                masquerade=false
                printf 'masquerade:remove\n' >>"${firewalldLog}"
                ;;
            --add-forward-port=*)
                spec=${1#--add-forward-port=port=}
                port=${spec%%:*}
                [[ "${port}" != "${addFailurePort}" ]] || return 1
                fixtureForwardPorts[${port}]=1
                ;;
            --remove-forward-port=*)
                spec=${1#--remove-forward-port=port=}
                port=${spec%%:*}
                [[ "${port}" != "${removeAlwaysFailurePort}" ]] || return 1
                [[ "${port}" != "${removeFailurePort}" ]] || { removeFailurePort=; return 1; }
                [[ -n "${fixtureForwardPorts[${port}]:-}" ]] || return 1
                unset 'fixtureForwardPorts['"${port}"']'
                ;;
            esac
        }
        firewall-offline-cmd() {
            printf 'offline:%s\n' "$*" >>"${firewalldLog}"
            local firewalldActive=true
            firewall-cmd "$@"
        }
        allowPort() { padmFirewallStateAdd 'port:firewalld:udp:33000:33002'; }
        denyPort() {
            printf 'deny:%s:%s\n' "$1" "${2:-tcp}" >>"${firewalldLog}"
            padmFirewallStateRemove 'port:firewalld:udp:33000:33002'
        }

        addPortHopping hysteria2 16295
        padmFirewallStateHas masquerade:firewalld
        padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002'
        deletePortHoppingRules hysteria2 33000 33002 16295
        grep -qx 'masquerade:add' "${firewalldLog}"
        grep -qx 'masquerade:remove' "${firewalldLog}"
        grep -qx 'deny:33000:33002:udp' "${firewalldLog}"
        [[ "${masquerade}" == "false" ]]
        [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]

        (
            # 非 RHEL 的活跃 firewalld 同样支持添加和旧运行态读取，不要求 iptables。
            local rhelLike=false inputCount=1 hoppingMenuChoice=1
            iptables() { return 99; }
            iptables-save() { return 99; }
            portHoppingMenu hysteria2 || return 1
            padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002' || return 1
            padmFirewallStateRemove 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002' || return 1
            readPortHopping hysteria2 16295 || return 1
            [[ "${hysteria2PortHopping}" == 33000-33002 ]] || return 1
            hoppingMenuChoice=3
            portHoppingMenu hysteria2 || return 1
            deletePortHoppingRules hysteria2 33000 33002 16295 || return 1
            [[ "${#fixtureForwardPorts[@]}" == 0 && "${masquerade}" == false ]] || return 1
            [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]] || return 1
        ) || return 1

        inputCount=1
        addPortHopping hysteria2 16295
        removeMasqueradeFailure=true
        regressionExpectStatus 1 deletePortHoppingRules hysteria2 33000 33002 16295
        [[ "${#fixtureForwardPorts[@]}" == 0 && "${masquerade}" == true ]]
        padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002'
        padmFirewallStateHas masquerade:firewalld
        removeMasqueradeFailure=false
        deletePortHoppingRules hysteria2 "" "" 16295
        [[ "${masquerade}" == false && ! -e "${PADM_FIREWALL_STATE_FILE}" ]]

        (
            # masquerade 状态读取失败时不得删除原有全局规则或写入端口跳跃状态。
            local masquerade=true masqueradeQueryStatus=2
            allowPort() { return 1; }
            : >"${firewalldLog}"
            regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
            grep -q '防火墙 masquerade 状态读取失败' "${warnLog}"
            [[ "${masquerade}" == true && "${#fixtureForwardPorts[@]}" == 0 ]]
            [[ ! -e "${PADM_FIREWALL_STATE_FILE}" && ! -s "${firewalldLog}" ]]
        )

        (
            # 部分新增与回滚均失败时，只保留本次残留归属，不认领已有转发和 masquerade。
            local initialMasquerade
            local addFailurePort=33002 removeAlwaysFailurePort=33001
            for initialMasquerade in false true; do
                masquerade=${initialMasquerade}
                fixtureForwardPorts=([33000]=1)
                rm -f "${PADM_FIREWALL_STATE_FILE}"
                regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
                [[ "${#fixtureForwardPorts[@]}" == 2 && "${masquerade}" == true ]]
                padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33001'
                if [[ "${initialMasquerade}" == false ]]; then
                    padmFirewallStateHas masquerade:firewalld
                else
                    ! padmFirewallStateHas masquerade:firewalld
                fi
                removeAlwaysFailurePort=
                deletePortHoppingRules hysteria2 "" "" 16295
                [[ "${#fixtureForwardPorts[@]}" == 1 && -n "${fixtureForwardPorts[33000]:-}" ]]
                ! padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33001'
                [[ "${masquerade}" == true ]]
                if [[ "${initialMasquerade}" == false ]]; then
                    padmFirewallStateHas masquerade:firewalld
                else
                    [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]
                fi
                removeAlwaysFailurePort=33001
            done
        )

        (
            # 删除按持久归属选择后端，非 RHEL 同样回收本次 masquerade。
            local rhelLike=false active
            for active in true false; do
                local firewalldActive=${active}
                fixtureForwardPorts=([33000]=1 [33001]=1 [33002]=1)
                masquerade=true
                padmFirewallStateAdd 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002'
                padmFirewallStateAdd masquerade:firewalld
                deletePortHoppingRules hysteria2 "" "" 16295
                [[ "${#fixtureForwardPorts[@]}" == 0 && "${masquerade}" == false ]]
                [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]
            done
        )

        (
            # 回滚状态不可读时保留已知本次新增归属，留档失败必须明确报告。
            local addFailurePort=33002
            local masquerade=false
            local -A fixtureForwardPorts=([33000]=1)
            padmFirewalldPermanentCommand() { return 1; }
            regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
            [[ "${#fixtureForwardPorts[@]}" == 2 && "${masquerade}" == true ]]
            padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33001'
            padmFirewallStateHas masquerade:firewalld
            grep -q '回滚后防火墙状态读取失败' "${warnLog}"
            rm -f "${PADM_FIREWALL_STATE_FILE}"
            fixtureForwardPorts=([33000]=1)
            masquerade=false
            padmFirewallStateAdd() { return 1; }
            : >"${warnLog}"
            regressionExpectStatus 1 addPortHopping hysteria2 16295 >/dev/null 2>&1
            [[ "${#fixtureForwardPorts[@]}" == 2 && ! -e "${PADM_FIREWALL_STATE_FILE}" ]]
            grep -q '残留规则归属记录失败' "${warnLog}"
            grep -q 'masquerade 归属记录失败' "${warnLog}"
            ! grep -q '端口跳跃添加成功' "${warnLog}"
        )

        fixtureForwardPorts[33002]=1
        masquerade=true
        inputCount=1
        addPortHopping hysteria2 16295
        padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001'
        deletePortHoppingRules hysteria2 33000 33002 16295
        [[ -n "${fixtureForwardPorts[33002]:-}" ]]
        [[ "${#fixtureForwardPorts[@]}" == "1" ]]
        [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]
        unset 'fixtureForwardPorts[33002]'
        masquerade=false

        inputCount=1
        addPortHopping hysteria2 16295
        firewalldActive=false
        (
            # 非 RHEL 的离线 firewalld 归属也不能在添加前删除或切换后端。
            local rhelLike=false hoppingMenuChoice=1 singBoxTuicPort=16295 protocol
            local hysteria2PortHoppingStart= hysteria2PortHoppingEnd=
            local tuicPortHoppingStart= tuicPortHoppingEnd=
            local stateBefore inputCountBefore=${inputCount}
            stateBefore=$(<"${PADM_FIREWALL_STATE_FILE}")
            : >"${firewalldLog}"
            for protocol in hysteria2 tuic; do
                regressionExpectStatus 1 addPortHopping "${protocol}" 16295 >/dev/null 2>&1
                regressionExpectStatus 1 portHoppingMenu "${protocol}" >/dev/null 2>&1
            done
            [[ "$(<"${PADM_FIREWALL_STATE_FILE}")" == "${stateBefore}" ]]
            [[ "${#fixtureForwardPorts[@]}" == 3 && "${masquerade}" == true ]]
            [[ "${inputCount}" == "${inputCountBefore}" && ! -s "${firewalldLog}" ]]
        )
        iptablesSaveShouldFail=true
        portHoppingMenu hysteria2
        [[ "${#fixtureForwardPorts[@]}" == "0" ]]
        [[ "${masquerade}" == false ]]
        grep -q '^offline:' "${firewalldLog}"
        grep -qx 'refresh:hysteria2 端口跳跃' "${firewalldLog}"
        [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]
        iptablesSaveShouldFail=false
        firewalldActive=true

        inputCount=1
        addPortHopping hysteria2 16295
        removeFailurePort=33001
        regressionExpectStatus 1 deletePortHoppingRules hysteria2 33000 33002 16295 >/dev/null 2>&1
        padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002'
        hoppingMenuChoice=1
        regressionExpectStatus 1 portHoppingMenu hysteria2 >/dev/null 2>&1
        hoppingMenuChoice=3
        regressionExpectStatus 1 portHoppingMenu hysteria2 >/dev/null 2>&1
        [[ "${#fixtureForwardPorts[@]}" == 1 && -n "${fixtureForwardPorts[33001]:-}" ]]
        hoppingMenuChoice=2
        portHoppingMenu hysteria2
        [[ "${#fixtureForwardPorts[@]}" == "0" ]]
        [[ "$(grep -c '^refresh:hysteria2 端口跳跃$' "${firewalldLog}")" == 2 ]]
        grep -qx 'deny:33000:33002:udp' "${firewalldLog}"
        [[ "${masquerade}" == "false" ]]
        [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]

        inputCount=1
        addPortHopping hysteria2 16295
        cleanupPadmFirewallRules
        [[ "${#fixtureForwardPorts[@]}" == "0" ]]
        [[ "${masquerade}" == "false" ]]
        [[ ! -e "${PADM_FIREWALL_STATE_FILE}" ]]

        # 持久归属完整但运行态只有部分规则时，删除后的清理失败仍需刷新订阅。
        fixtureForwardPorts[33001]=1
        padmFirewallStateAdd 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002'
        denyPort() {
            printf 'deny-failure:%s:%s\n' "$1" "${2:-tcp}" >>"${firewalldLog}"
            return 1
        }
        : >"${firewalldLog}"
        hoppingMenuChoice=2
        regressionExpectStatus 1 portHoppingMenu hysteria2 >/dev/null 2>&1
        [[ "${#fixtureForwardPorts[@]}" == "0" ]]
        grep -qx 'refresh:hysteria2 端口跳跃' "${firewalldLog}"
        padmFirewallStateHas 'forward:firewalld:udp:33000:33002:16295:owned=33000,33001,33002'
    )
)

runPortHoppingMenuUsesCommandLookupRegression() (
    set -euo pipefail
    source "${PROJECT_ROOT}/shell/core/protocol_runtime.sh"

    local actionLog="${TMP_DIR}/port-hopping-menu-command-lookup.log"
    local findLog="${TMP_DIR}/port-hopping-menu-find.log"
    local exitLog="${TMP_DIR}/port-hopping-menu-exit.log"
    : >"${actionLog}"
    : >"${findLog}"
    : >"${exitLog}"

    find() {
        printf 'find-called:%s\n' "$*" >>"${findLog}"
        return 1
    }
    exit() {
        printf 'exit-called:%s\n' "${1:-}" >>"${exitLog}"
        return 97
    }
    command() {
        if [[ "${1:-}" == "-v" && "${2:-}" == "iptables" ]]; then
            return 0
        fi
        builtin command "$@"
    }
    autoRead() {
        printf -v "$3" '%s' '3'
    }
    readPortHopping() {
        hysteria2PortHoppingStart=33000
        hysteria2PortHoppingEnd=33005
    }
    statusCard() {
        printf '%s|%s\n' "$1" "$2" >>"${actionLog}"
    }
    coreSelectionErrorCard() {
        protocolPortHoppingStatusCard "${1:-选择错误，请重新选择}"
    }
    menuItem() { :; }
    menuClose() { :; }
    echoContent() { :; }

    singBoxHysteria2Port=16295
    portHoppingMenu hysteria2
    [[ ! -s "${findLog}" ]]
    [[ ! -s "${exitLog}" ]]
    grep -q '当前端口跳跃范围为: 33000-33005' "${actionLog}"

    : >"${actionLog}"
    : >"${exitLog}"
    command() {
        if [[ "${1:-}" == "-v" && "${2:-}" == "iptables" ]]; then
            return 1
        fi
        builtin command "$@"
    }
    rhelLike=true
    systemctl() { [[ "$*" == "is-active --quiet firewalld" ]]; }
    portHoppingMenu hysteria2
    [[ ! -s "${exitLog}" ]]
    grep -q '当前端口跳跃范围为: 33000-33005' "${actionLog}"

    local menuReadCount=0
    : >"${actionLog}"
    autoRead() {
        menuReadCount=$((menuReadCount + 1))
        if [[ "${menuReadCount}" == "1" ]]; then
            printf -v "$3" '%s' 'invalid'
        else
            printf -v "$3" '%s' '3'
        fi
    }
    readPortHopping() {
        [[ "$1" == "hysteria2" ]]
        hysteria2PortHoppingStart=33000
        hysteria2PortHoppingEnd=33005
    }
    portHoppingMenu hysteria2
    [[ "${menuReadCount}" == "2" ]]
    grep -q '当前端口跳跃范围为: 33000-33005' "${actionLog}"

    (
        local protocol singBoxTuicPort=26451
        menuReadCount=0
        readPortHopping() { return 1; }
        for protocol in hysteria2 tuic; do
            regressionExpectStatus 1 portHoppingMenu "${protocol}"
        done
        [[ "${menuReadCount}" == 0 ]]
    )

    (
        # 范围实际变化才刷新；后置清理或刷新失败仍保留已生效的范围及失败状态。
        local fixtureStart= fixtureEnd= fixtureChoice=1 fixtureFailure=0 fixtureRefreshFailure=0
        local protocol
        readPortHopping() {
            hysteria2PortHoppingStart=${fixtureStart} hysteria2PortHoppingEnd=${fixtureEnd}
            tuicPortHoppingStart=${fixtureStart} tuicPortHoppingEnd=${fixtureEnd}
        }
        autoRead() { printf -v "$3" '%s' "${fixtureChoice}"; [[ "${fixtureChoice}" != eof ]]; }
        addPortHopping() {
            [[ "${fixtureFailure}" == 0 ]] || return "${fixtureFailure}"
            fixtureStart=33000 fixtureEnd=33005
        }
        deletePortHoppingRules() {
            fixtureStart= fixtureEnd=
            return "${fixtureFailure}"
        }
        refreshManagedProtocolSubscriptions() {
            printf 'refresh:%s\n' "$1" >>"${actionLog}"
            return "${fixtureRefreshFailure}"
        }
        singBoxTuicPort=26451
        for protocol in hysteria2 tuic; do
            : >"${actionLog}"
            fixtureStart= fixtureEnd= fixtureChoice=1 fixtureFailure=0
            portHoppingMenu "${protocol}"
            grep -qx "refresh:${protocol} 端口跳跃" "${actionLog}"
            : >"${actionLog}"
            portHoppingMenu "${protocol}"
            ! grep -q '^refresh:' "${actionLog}"
            fixtureChoice=3
            portHoppingMenu "${protocol}"
            fixtureChoice=eof
            portHoppingMenu "${protocol}"
            ! grep -q '^refresh:' "${actionLog}"
            fixtureChoice=2
            portHoppingMenu "${protocol}"
            [[ -z "${fixtureStart}${fixtureEnd}" ]]
            [[ "$(grep -c '^refresh:' "${actionLog}")" == 1 ]]
            : >"${actionLog}"
            fixtureChoice=1 fixtureFailure=1
            regressionExpectStatus 1 portHoppingMenu "${protocol}"
            ! grep -q '^refresh:' "${actionLog}"
            fixtureStart=33000 fixtureEnd=33005 fixtureChoice=2
            regressionExpectStatus 1 portHoppingMenu "${protocol}"
            [[ -z "${fixtureStart}${fixtureEnd}" ]]
            [[ "$(grep -c '^refresh:' "${actionLog}")" == 1 ]]
            : >"${actionLog}"
            fixtureChoice=1 fixtureFailure=0 fixtureRefreshFailure=1
            regressionExpectStatus 1 portHoppingMenu "${protocol}"
            [[ "${fixtureStart}:${fixtureEnd}" == 33000:33005 ]]
            grep -q '订阅刷新失败' "${actionLog}"
            fixtureRefreshFailure=0
        done
    )
)

runXrayTrafficStatsJqCompatibilityRegression() (
    local fakeBin="${TMP_DIR}/fake-xray-stats-bin"
    local jqEmptyMarker="${TMP_DIR}/fake-xray-stats-jq-empty"
    local timeoutMarker="${TMP_DIR}/fake-xray-stats-timeout"
    mkdir -p "${fakeBin}"
    cat >"${fakeBin}/xray" <<'SH'
#!/usr/bin/env bash
if [[ "${PADM_TEST_XRAY_TEXT:-}" == "1" ]]; then
    cat <<'TEXT'
stat: <
  name: "user>>>team-VLESS_WS>>>traffic>>>uplink"
  value: 4294967296
>
stat: <
  name: "user>>>team-downlink-VLESS_WS>>>traffic>>>uplink"
  value: 2
>
stat: <
  name: "user>>>team-downlink-VLESS_WS>>>traffic>>>downlink"
  value: 3
>
TEXT
    exit 0
fi
cat <<'JSON'
{"stat":[{"name":"user>>>team-VLESS_WS>>>traffic>>>uplink","value":3},{"name":"user>>>team-VLESS_WS>>>traffic>>>uplink","value":4},{"name":"user>>>team-VLESS_WS>>>traffic>>>downlink","value":5},{"name":"user>>>team-VLESS_WS>>>traffic>>>downlink","value":"6"},{"name":"user>>>team-downlink-VLESS_WS>>>traffic>>>uplink","value":2},{"name":"user>>>team-downlink-VLESS_WS>>>traffic>>>downlink","value":3},{"name":"user>>>ignored-VLESS_WS>>>traffic>>>uplink","value":7},{"name":"inbound>>>api>>>traffic>>>uplink","value":99}]}
JSON
SH
    chmod +x "${fakeBin}/xray"
    timeout() {
        [[ "$1" == "5" ]] || return 1
        : >"${timeoutMarker}"
        shift
        "$@"
    }
    jq() {
        [[ "${1:-}" != "empty" ]] || : >"${jqEmptyMarker}"
        command jq "$@"
    }
    XRAY_STATS_BINARY="${fakeBin}/xray"
    collectXrayTrafficStatsSnapshot '["team","team-VLESS_WS","team-downlink","missing"]' | jq -e '. == [{"account":"team","upload":7,"download":11},{"account":"team-VLESS_WS","upload":0,"download":0},{"account":"team-downlink","upload":2,"download":3},{"account":"missing","upload":0,"download":0}]' >/dev/null
    [[ -e "${timeoutMarker}" ]]
    [[ ! -e "${jqEmptyMarker}" ]]
    export PADM_TEST_XRAY_TEXT=1
    collectXrayTrafficStatsSnapshot '["team","team-VLESS_WS","team-downlink","missing"]' | jq -e '. == [{"account":"team","upload":4294967296,"download":0},{"account":"team-VLESS_WS","upload":0,"download":0},{"account":"team-downlink","upload":2,"download":3},{"account":"missing","upload":0,"download":0}]' >/dev/null
    unset PADM_TEST_XRAY_TEXT
)

runLocalTrafficAccountsBatchRegression() (
    (
        # 同进程信号必须恢复统计事务，不能让退出清理先删除唯一备份。
        local root="${TMP_DIR}/traffic-stats-signals" caseRoot kind phase signal recovery
        local statsFile policyFile mergedFile firstWrite resultRc expectedRc signalPending backups
        local configPath singBoxConfigPath coreInstallType TMPDIR REGRESSION_ERROR_CARD_LOG
        eval "$(declare -f commitGeneratedFile | sed '1s/^commitGeneratedFile/trafficSignalCommit/')"
        eval "$(declare -f removeManagedFileIfPresent | sed '1s/^removeManagedFileIfPresent/trafficSignalRemove/')"
        eval "$(declare -f checkLogBackupRestore | sed '1s/^checkLogBackupRestore/trafficSignalRestore/')"
        commitGeneratedFile() {
            trafficSignalCommit "$@" || return 1
            if [[ "$2" == "${firstWrite}" && "${signalPending}" == true ]]; then
                signalPending=false
                kill "-${signal}" "${BASHPID}"
            fi
        }
        removeManagedFileIfPresent() {
            trafficSignalRemove "$@" || return 1
            if [[ "${kind}" == singbox-unsupported && "${phase}" == stats && "$1" == "${statsFile}" && "${signalPending}" == true ]]; then
                signalPending=false
                kill "-${signal}" "${BASHPID}"
            fi
        }
        checkLogBackupRestore() {
            printf 'restore\n' >>"${caseRoot}/restore.calls"
            [[ "${recovery}" != fail ]] || return 1
            trafficSignalRestore "$@"
        }
        singBoxV2rayApiSupported() { [[ "${kind}" != singbox-unsupported ]]; }
        singBoxMergedConfigFile() { printf '%s\n' "${mergedFile}"; }
        singBoxMergeConfig() {
            commitGeneratedFile "${caseRoot}/new-merged.json" "${mergedFile}" 644
        }
        reloadCore() {
            printf 'reload\n' >>"${caseRoot}/reload.calls"
            if [[ "${phase}" == reload && "${signalPending}" == true ]]; then
                signalPending=false
                kill "-${signal}" "${BASHPID}"
            fi
            [[ "${signalPending}" != true ]] || return 99
        }
        for kind in xray singbox singbox-unsupported; do
            for phase in stats merged reload; do
                [[ "${phase}" != merged || "${kind}" == singbox ]] || continue
                for signal in INT TERM; do
                    expectedRc=130
                    [[ "${signal}" != TERM ]] || expectedRc=143
                    for recovery in success fail; do
                        caseRoot="${root}/${kind}-${phase}-${signal}-${recovery}"
                        configPath="${caseRoot}/config/" singBoxConfigPath="${caseRoot}/config/" coreInstallType=2
                        [[ "${kind}" != xray ]] || { coreInstallType=1; singBoxConfigPath=; }
                        statsFile="${configPath}14_stats_api.json"
                        [[ "${kind}" != xray ]] || statsFile="${configPath}13_stats_api.json"
                        policyFile="${configPath}12_policy.json" mergedFile="${caseRoot}/config.json"
                        TMPDIR="${caseRoot}/tmp" REGRESSION_ERROR_CARD_LOG="${caseRoot}/errors.log"
                        mkdir -p "${configPath}" "${TMPDIR}" || return 1
                        printf '{"stats":{"custom":true}}\n' >"${statsFile}"
                        printf '{"policy":{"levels":{"0":{"statsUserUplink":false,"statsUserDownlink":false}}}}\n' >"${policyFile}"
                        printf '{"inbounds":[{"type":"tuic","users":[{"name":"fixture-user"}]}]}\n' >"${configPath}09_tuic_inbounds.json"
                        printf '{"inbounds":[{"type":"tuic","users":[{"name":"old-user"}]}]}\n' >"${mergedFile}"
                        printf '{"inbounds":[{"type":"tuic","users":[{"name":"fixture-user"}]}]}\n' >"${caseRoot}/new-merged.json"
                        cp "${statsFile}" "${caseRoot}/old-stats.json" || return 1
                        cp "${policyFile}" "${caseRoot}/old-policy.json" || return 1
                        cp "${mergedFile}" "${caseRoot}/old-merged.json" || return 1
                        firstWrite="${statsFile}"
                        [[ "${phase}" != merged ]] || firstWrite="${mergedFile}"
                        [[ "${phase}" != reload ]] || firstWrite=
                        signalPending=true resultRc=0
                        (
                            if [[ "${kind}" == xray ]]; then
                                ensureXrayTrafficStatsConfig
                            else
                                ensureSingBoxTrafficStatsConfig
                            fi
                        ) >"${caseRoot}/signal.log" 2>&1 || resultRc=$?
                        [[ "${resultRc}" == "${expectedRc}" && -f "${caseRoot}/restore.calls" &&
                            "$(wc -l <"${caseRoot}/restore.calls")" -eq 1 ]] || {
                            printf 'traffic-signal-fail:%s:%s:%s:%s:rc=%s\n' "${kind}" "${phase}" "${signal}" "${recovery}" "${resultRc}" >&2
                            return 1
                        }
                        backups=$(find "${TMPDIR}" -maxdepth 1 -name 'padm-check-log-backup.*' -type d -print)
                        if [[ "${recovery}" == fail ]]; then
                            [[ -n "${backups}" && "${backups}" != *$'\n'* && -f "${backups}/manifest" ]] || return 1
                            cmp -s "${backups}/000000.json" "${caseRoot}/old-stats.json" || return 1
                            grep -q '备份目录' "${REGRESSION_ERROR_CARD_LOG}" || return 1
                            if [[ "${phase}" == reload ]]; then
                                [[ "$(wc -l <"${caseRoot}/reload.calls")" -eq 1 ]] || return 1
                            else
                                [[ ! -e "${caseRoot}/reload.calls" ]] || return 1
                            fi
                        else
                            cmp -s "${statsFile}" "${caseRoot}/old-stats.json" || return 1
                            cmp -s "${policyFile}" "${caseRoot}/old-policy.json" || return 1
                            cmp -s "${mergedFile}" "${caseRoot}/old-merged.json" || return 1
                            [[ -z "${backups}" ]] || return 1
                            if [[ "${phase}" == reload ]]; then
                                [[ "$(wc -l <"${caseRoot}/reload.calls")" -eq 2 ]] || return 1
                            else
                                [[ ! -e "${caseRoot}/reload.calls" ]] || return 1
                            fi
                        fi
                    done
                done
            done
        done
    ) || return 1
    local xrayConfig="${TMP_DIR}/traffic-xray-conf/"
    local singBoxConfig="${TMP_DIR}/traffic-sing-box-conf/"
    local fakeBin="${TMP_DIR}/traffic-fake-bin"
    local grpcResponse="${TMP_DIR}/traffic-sing-box-response.bin"
    local invalidGrpcResponse="${TMP_DIR}/traffic-sing-box-invalid-response.bin"
    local accounts
    local grpcStats
    local snapshot
    local xrayReloadMarker="${TMP_DIR}/traffic-xray-reload"
    local singBoxMergeMarker="${TMP_DIR}/traffic-sing-box-merge"
    local singBoxReloadMarker="${TMP_DIR}/traffic-sing-box-reload"
    local singBoxStatsConfig="${singBoxConfig}14_stats_api.json"
    local singBoxMergedConfig="${TMP_DIR}/traffic-sing-box-merged.json"
    local curlVersionMarker="${TMP_DIR}/traffic-curl-version"
    local originalStats
    local originalPolicy
    local originalSingBoxStats
    local originalSingBoxMerged
    local singBoxCapabilityBinary="${fakeBin}/sing-box"
    mkdir -p "${xrayConfig}" "${singBoxConfig}" "${fakeBin}"
    configPath="${xrayConfig}"
    singBoxConfigPath="${singBoxConfig}"
    coreInstallType=1
    cat >"${xrayConfig}03_VLESS_WS_inbounds.json" <<'JSON'
{"inbounds":[{"protocol":"vless","settings":{"clients":[{"email":"sub_team_a-VLESS_WS"},{"email":"sub_team_b-VLESS_WS"},{"email":"admin-VLESS_TCP/TLS_Vision"}]}}]}
JSON
    cat >"${singBoxConfig}09_tuic_inbounds.json" <<'JSON'
{"inbounds":[{"type":"tuic","users":[{"username":"sub_team_a-singbox_tuic"},{"username":"ops"}]}]}
JSON
    cat >"${singBoxConfig}20_socks5_inbounds.json" <<'JSON'
{"inbounds":[{"type":"socks","users":[{"username":"00000000-0000-0000-0000-000000000001","password":"00000000-0000-0000-0000-000000000001"}]}]}
JSON
    cat >"${fakeBin}/xray" <<'SH'
#!/usr/bin/env bash
[[ "$*" == *10085* ]] || exit 1
[[ "${PADM_TEST_TRAFFIC_FAIL_SERVER:-}" != "10085" ]] || exit 1
cat <<'JSON'
{"stat":[{"name":"user>>>sub_team_a-VLESS_WS>>>traffic>>>uplink","value":7},{"name":"user>>>sub_team_a-VLESS_WS>>>traffic>>>downlink","value":11},{"name":"user>>>admin-VLESS_TCP/TLS_Vision>>>traffic>>>uplink","value":3},{"name":"user>>>admin-VLESS_TCP/TLS_Vision>>>traffic>>>downlink","value":5}]}
JSON
SH
    chmod +x "${fakeBin}/xray"
    printf '%b' '\x00\x00\x00\x00\x93\x0a\x35\x0a\x31\x75\x73\x65\x72\x3e\x3e\x3e\x73\x75\x62\x5f\x74\x65\x61\x6d\x5f\x61\x2d\x73\x69\x6e\x67\x62\x6f\x78\x5f\x74\x75\x69\x63\x3e\x3e\x3e\x74\x72\x61\x66\x66\x69\x63\x3e\x3e\x3e\x75\x70\x6c\x69\x6e\x6b\x10\x0d\x0a\x37\x0a\x33\x75\x73\x65\x72\x3e\x3e\x3e\x73\x75\x62\x5f\x74\x65\x61\x6d\x5f\x61\x2d\x73\x69\x6e\x67\x62\x6f\x78\x5f\x74\x75\x69\x63\x3e\x3e\x3e\x74\x72\x61\x66\x66\x69\x63\x3e\x3e\x3e\x64\x6f\x77\x6e\x6c\x69\x6e\x6b\x10\x11\x0a\x21\x0a\x1d\x75\x73\x65\x72\x3e\x3e\x3e\x6f\x70\x73\x3e\x3e\x3e\x74\x72\x61\x66\x66\x69\x63\x3e\x3e\x3e\x75\x70\x6c\x69\x6e\x6b\x10\x13' >"${grpcResponse}"
    printf '\000' >"${invalidGrpcResponse}"

    curl() {
        local args=" $* "
        local headers=
        local output=
        local request=
        local url=
        if [[ "${1:-}" == "--version" ]]; then
            : >"${curlVersionMarker}"
            printf 'Features: HTTP2\n'
            return 0
        fi
        [[ "${args}" == *" --http2-prior-knowledge "* && "${args}" == *" Content-Type: application/grpc "* && "${args}" == *" TE: trailers "* ]] || return 1
        while (($#)); do
            case "$1" in
            -D) headers=$2; shift 2 ;;
            --data-binary) request=${2#@}; shift 2 ;;
            --output) output=$2; shift 2 ;;
            http://*) url=$1; shift ;;
            *) shift ;;
            esac
        done
        [[ "${url}" == "http://127.0.0.1:10087/v2ray.core.app.stats.command.StatsService/QueryStats" ]] || return 1
        [[ "$(od -An -v -tx1 "${request}" | tr -d '[:space:]')" == "00000000061a0475736572" ]] || return 1
        cp "${grpcResponse}" "${output}" || return 1
        printf 'HTTP/2 200\r\ngrpc-status: %s\r\n\r\n' "${PADM_TEST_GRPC_STATUS:-0}" >"${headers}"
    }
    grpcStats=$(querySingBoxTrafficStatsGrpc)
    jq -e '.stat | map(.value) == [13,17,19]' <<<"${grpcStats}" >/dev/null
    PADM_TEST_GRPC_STATUS=13
    if querySingBoxTrafficStatsGrpc >/dev/null 2>&1; then
        return 1
    fi
    unset PADM_TEST_GRPC_STATUS
    [[ ! -e "${curlVersionMarker}" ]]
    unset -f curl

    accounts=$(collectLocalTrafficAccounts)
    jq -e '. == ["admin","ops","sub_team_a","sub_team_b"]' <<<"${accounts}" >/dev/null

    singBoxConfigPath=
    XRAY_STATS_BINARY="${fakeBin}/xray"
    snapshot=$(collectLocalTrafficSnapshot)
    jq -e '. == {ok:true,items:[{account:"admin",upload:3,download:5,cores:{xray:{upload:3,download:5}}},{account:"sub_team_a",upload:7,download:11,cores:{xray:{upload:7,download:11}}},{account:"sub_team_b",upload:0,download:0,cores:{xray:{upload:0,download:0}}}]}' <<<"${snapshot}" >/dev/null

    configPath="${singBoxConfig}"
    singBoxConfigPath="${singBoxConfig}"
    coreInstallType=2
    XRAY_STATS_BINARY="${TMP_DIR}/traffic-missing-xray"
    querySingBoxTrafficStatsGrpc() {
        [[ "${PADM_TEST_TRAFFIC_FAIL_SERVER:-}" != "10087" ]] || return 1
        singBoxGrpcResponseToStatsJson "${grpcResponse}"
    }
    snapshot=$(collectLocalTrafficSnapshot)
    jq -e '. == {ok:true,items:[{account:"ops",upload:19,download:0,cores:{"sing-box":{upload:19,download:0}}},{account:"sub_team_a",upload:13,download:17,cores:{"sing-box":{upload:13,download:17}}}]}' <<<"${snapshot}" >/dev/null
    if singBoxGrpcResponseToStatsJson "${invalidGrpcResponse}" >/dev/null 2>&1; then
        return 1
    fi

    configPath="${xrayConfig}"
    singBoxConfigPath="${singBoxConfig}"
    coreInstallType=1
    XRAY_STATS_BINARY="${fakeBin}/xray"
    snapshot=$(collectLocalTrafficSnapshot)
    jq -e '. == {ok:true,items:[{account:"admin",upload:3,download:5,cores:{xray:{upload:3,download:5},"sing-box":{upload:0,download:0}}},{account:"ops",upload:19,download:0,cores:{xray:{upload:0,download:0},"sing-box":{upload:19,download:0}}},{account:"sub_team_a",upload:20,download:28,cores:{xray:{upload:7,download:11},"sing-box":{upload:13,download:17}}},{account:"sub_team_b",upload:0,download:0,cores:{xray:{upload:0,download:0},"sing-box":{upload:0,download:0}}}]}' <<<"${snapshot}" >/dev/null
    export PADM_TEST_TRAFFIC_FAIL_SERVER=10087
    if snapshot=$(collectLocalTrafficSnapshot); then
        return 1
    fi
    jq -e '.ok == false and (.items | length) == 0' <<<"${snapshot}" >/dev/null
    export PADM_TEST_TRAFFIC_FAIL_SERVER=10085
    if snapshot=$(collectLocalTrafficSnapshot); then
        return 1
    fi
    jq -e '.ok == false and (.items | length) == 0' <<<"${snapshot}" >/dev/null
    unset PADM_TEST_TRAFFIC_FAIL_SERVER

    printf '{bad-json\n' >"${singBoxConfig}13_anytls_inbounds.json"
    if collectLocalTrafficAccounts >/dev/null 2>&1; then
        return 1
    fi
    if snapshot=$(collectLocalTrafficSnapshot); then
        return 1
    fi
    jq -e '.ok == false and (.items | length) == 0' <<<"${snapshot}" >/dev/null

    rm -f "${singBoxConfig}13_anytls_inbounds.json"
    configPath="${singBoxConfig}"
    singBoxConfigPath="${singBoxConfig}"
    coreInstallType=2
    printf '{"old":true}\n' >"${singBoxMergedConfig}"
    singBoxMergedConfigFile() { printf '%s\n' "${singBoxMergedConfig}"; }
    singBoxMergeConfig() {
        cp "${singBoxStatsConfig}" "${singBoxMergedConfig}"
        printf 'merge\n' >>"${singBoxMergeMarker}"
    }
    reloadCore() { printf 'reload\n' >>"${singBoxReloadMarker}"; }
    ensureSingBoxTrafficStatsConfig
    jq -e '.experimental.v2ray_api.listen == "127.0.0.1:10087" and .experimental.v2ray_api.stats.enabled == true and .experimental.v2ray_api.stats.users == ["ops","sub_team_a-singbox_tuic"]' "${singBoxStatsConfig}" >/dev/null
    [[ "$(wc -l <"${singBoxMergeMarker}")" -eq 1 ]]
    [[ "$(wc -l <"${singBoxReloadMarker}")" -eq 1 ]]
    ensureSingBoxTrafficStatsConfig
    [[ "$(wc -l <"${singBoxMergeMarker}")" -eq 1 ]]
    [[ "$(wc -l <"${singBoxReloadMarker}")" -eq 1 ]]
    printf '{"missing_stats":true}\n' >"${singBoxMergedConfig}"
    ensureSingBoxTrafficStatsConfig
    [[ "$(wc -l <"${singBoxMergeMarker}")" -eq 2 ]]
    [[ "$(wc -l <"${singBoxReloadMarker}")" -eq 2 ]]

    originalSingBoxStats=$(<"${singBoxStatsConfig}")
    originalSingBoxMerged=$(<"${singBoxMergedConfig}")
    jq '.inbounds[0].users += [{"name":"sub_team_b-singbox_hysteria2"}]' "${singBoxConfig}09_tuic_inbounds.json" >"${singBoxConfig}09_tuic_inbounds.json.tmp"
    mv "${singBoxConfig}09_tuic_inbounds.json.tmp" "${singBoxConfig}09_tuic_inbounds.json"
    reloadCore() {
        printf 'reload-failed\n' >>"${singBoxReloadMarker}"
        return 1
    }
    if ensureSingBoxTrafficStatsConfig >/dev/null 2>&1; then
        return 1
    fi
    [[ "$(<"${singBoxStatsConfig}")" == "${originalSingBoxStats}" ]]
    [[ "$(<"${singBoxMergedConfig}")" == "${originalSingBoxMerged}" ]]

    singBoxMergeConfig() {
        printf '{"inbounds":[]}\n' >"${singBoxMergedConfig}"
        printf 'merge-unsupported\n' >>"${singBoxMergeMarker}"
    }
    reloadCore() {
        singBoxMergeConfig || return 1
        printf 'reload-unsupported\n' >>"${singBoxReloadMarker}"
    }
    cat >"${singBoxCapabilityBinary}" <<'SH'
#!/usr/bin/env bash
printf '%s\n' 'build -tags=with_clash_api,with_quic'
SH
    chmod +x "${singBoxCapabilityBinary}"
    PADM_SINGBOX_BINARY="${singBoxCapabilityBinary}"
    printf '%s\n' '{"experimental":{"v2ray_api":{}}}' >"${singBoxStatsConfig}"
    ensureSingBoxTrafficStatsConfig
    [[ ! -e "${singBoxStatsConfig}" ]]
    grep -q '^merge-unsupported$' "${singBoxMergeMarker}"
    grep -q '^reload-unsupported$' "${singBoxReloadMarker}"

    if singBoxV2rayApiSupported; then
        return 1
    fi
    printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\\n" "build -tags=with_v2ray_api,with_quic"' >"${singBoxCapabilityBinary}"
    if ! singBoxV2rayApiSupported; then
        return 1
    fi
    singBoxMergeConfig() {
        cp "${singBoxStatsConfig}" "${singBoxMergedConfig}"
    }
    ensureSingBoxTrafficStatsConfig
    jq -e '.experimental.v2ray_api.stats.users == ["ops","sub_team_a-singbox_tuic","sub_team_b-singbox_hysteria2"]' "${singBoxMergedConfig}" >/dev/null
    snapshot=$(collectLocalTrafficSnapshot)
    jq -e '.ok and any(.items[]; .account == "sub_team_a" and .cores["sing-box"].upload == 13 and .cores["sing-box"].download == 17)' <<<"${snapshot}" >/dev/null
    unset PADM_SINGBOX_BINARY

    configPath="${xrayConfig}"
    singBoxConfigPath=
    coreInstallType=1
    rm -f "${xrayReloadMarker}" "${xrayConfig}13_stats_api.json" "${xrayConfig}12_policy.json"
    printf '{bad-json\n' >"${xrayConfig}12_policy.json"
    if ensureXrayTrafficStatsConfig >/dev/null 2>&1; then
        return 1
    fi
    [[ ! -e "${xrayConfig}13_stats_api.json" ]]
    [[ "$(<"${xrayConfig}12_policy.json")" == "{bad-json" ]]

    cat >"${xrayConfig}13_stats_api.json" <<'JSON'
{"stats":{"old":true}}
JSON
    cat >"${xrayConfig}12_policy.json" <<'JSON'
{"policy":{"levels":{"0":{"statsUserUplink":false,"statsUserDownlink":false}},"system":{"statsInboundUplink":false,"statsInboundDownlink":false,"statsOutboundUplink":false,"statsOutboundDownlink":false}}}
JSON
    originalStats=$(<"${xrayConfig}13_stats_api.json")
    originalPolicy=$(<"${xrayConfig}12_policy.json")
    reloadCore() {
        printf 'reload\n' >"${xrayReloadMarker}"
        return 1
    }
    if ensureXrayTrafficStatsConfig >/dev/null 2>&1; then
        return 1
    fi
    [[ -e "${xrayReloadMarker}" ]]
    [[ "$(<"${xrayConfig}13_stats_api.json")" == "${originalStats}" ]]
    [[ "$(<"${xrayConfig}12_policy.json")" == "${originalPolicy}" ]]

    reloadCore() {
        printf 'reload-success\n' >"${xrayReloadMarker}"
        return 0
    }
    ensureXrayTrafficStatsConfig
    jq -e '
      .policy.levels["0"].statsUserUplink == true and
      .policy.levels["0"].statsUserDownlink == true and
      .policy.system == {
        statsInboundUplink:false,
        statsInboundDownlink:false,
        statsOutboundUplink:false,
        statsOutboundDownlink:false
      }
    ' "${xrayConfig}12_policy.json" >/dev/null
    checkLogBackupCreate() { return 1; }
    ensureXrayTrafficStatsConfig

    local singleReloadLog="${TMP_DIR}/traffic-single-reload.log"
    local statsReloadMode=external
    ensureSingBoxTrafficStatsConfig() {
        printf 'stats\n' >>"${singleReloadLog}"
        if [[ "${statsReloadMode}" == "internal" ]]; then
            printf 'internal-reload\n' >>"${singleReloadLog}"
            SUBSCRIPTION_TRAFFIC_STATS_RELOADED=true
        fi
    }
    reloadCore() { printf 'core-reload\n' >>"${singleReloadLog}"; }
    reloadCoreWithTrafficStatsConfig
    [[ "$(<"${singleReloadLog}")" == $'stats\ncore-reload' ]]
    : >"${singleReloadLog}"
    statsReloadMode=internal
    reloadCoreWithTrafficStatsConfig
    [[ "$(<"${singleReloadLog}")" == $'stats\ninternal-reload' ]]

    local remoteTrafficMarker="${TMP_DIR}/traffic-remote-requested"
    ensureSubscriptionGroupsState() { return 0; }
    readInstallType() { return 0; }
    readInstallProtocolType() { return 0; }
    ensureTrafficStatsConfig() { return 0; }
    collectLocalTrafficSnapshot() { jq -n '{ok:false, items: []}'; return 1; }
    subscriptionCurrentRoleNormalized() { printf 'main\n'; }
    subscriptionRemoteTrafficAll() { : >"${remoteTrafficMarker}"; printf '[]\n'; }
    if collectSubscriptionTrafficUnlocked >/dev/null 2>&1; then
        return 1
    fi
    [[ ! -e "${remoteTrafficMarker}" ]]

    local remoteSourceArgumentMarker="${TMP_DIR}/traffic-remote-source-argument"
    collectLocalTrafficSnapshot() { jq -n '{ok:true, items: []}'; }
    subscriptionRemoteControlSources() { printf '[{"id":"edge"}]\n'; }
    subscriptionRemoteTrafficAll() {
        printf '%s\n' "${1:-}" >"${remoteSourceArgumentMarker}"
        printf '[]\n'
    }
    writeSubscriptionTrafficSnapshot() { return 0; }
    successCard() { :; }
    collectSubscriptionTrafficUnlocked >/dev/null 2>&1
    [[ "$(<"${remoteSourceArgumentMarker}")" == '[{"id":"edge"}]' ]]
)

runSubscriptionOutputRandomUserRegression() (
    local SUBSCRIBE_CAPTURE_DIR="${TMP_DIR}/subscribe-output-random-user"
    export PADM_SUBSCRIBE_LOCAL_DIR="${SUBSCRIBE_CAPTURE_DIR}"
    rm -rf "${SUBSCRIBE_CAPTURE_DIR}"
    currentHost="tls.example.com"
    defaultBase64Code vlesstcp 443 "padm-abcdef12-VLESS_TCP/TLS_Vision" uuid-tls "" ""
    [[ -f "${SUBSCRIBE_CAPTURE_DIR}/default/padm-abcdef12" ]]
    [[ ! -e "${SUBSCRIBE_CAPTURE_DIR}/default/padm" ]]
    [[ -f "${SUBSCRIBE_CAPTURE_DIR}/sing-box/padm-abcdef12" ]]
)

runManagedFileBackupManifestRegression() (
    local rootRel="${TMP_DIR}/managed-file-backup-manifest"
    local root
    local backupDir
    local restoreFn manifestContent

    mkdir -p "${rootRel}/targets"
    root=$(cd -- "${rootRel}" && pwd -P) || return 1
    backupDir="${root}/backup"
    printf 'old-one\n' >"${root}/targets/one.json"

    padmWriteManagedFileBackupManifest "${backupDir}" \
        "xray/one.json" "${root}/targets/one.json" \
        "xray/two.json" "${root}/targets/two.json"
    [[ -f "${backupDir}/xray/one.json" ]]
    [[ -f "${backupDir}/manifest" ]]

    printf 'new-one\n' >"${root}/targets/one.json"
    printf 'new-two\n' >"${root}/targets/two.json"

    padmRestoreManagedFileBackupManifest "${backupDir}"
    [[ "$(<"${root}/targets/one.json")" == "old-one" ]]
    [[ ! -e "${root}/targets/two.json" ]]

    manifestContent=$(<"${backupDir}/manifest")
    for restoreFn in padmRestoreManagedFileBackupManifest adapterRestoreManagedRollbackBackup; do
        printf '%s' "${manifestContent}" >"${backupDir}/manifest"
        printf 'new-one\n' >"${root}/targets/one.json"
        printf 'new-two\n' >"${root}/targets/two.json"
        "${restoreFn}" "${backupDir}"
        [[ "$(<"${root}/targets/one.json")" == "old-one" ]]
        [[ ! -e "${root}/targets/two.json" ]]

        printf 'invalid-record' >"${backupDir}/manifest"
        regressionExpectFailure "${restoreFn}" "${backupDir}"
    done
    printf '%s\n' "${manifestContent}" >"${backupDir}/manifest"
    mv "${backupDir}/xray/one.json" "${root}/outside.json"
    ln -s "${root}/outside.json" "${backupDir}/xray/one.json"
    printf 'unchanged\n' >"${root}/targets/one.json"
    regressionExpectFailure padmRestoreManagedFileBackupManifest "${backupDir}"
    [[ "$(<"${root}/targets/one.json")" == unchanged ]]
)

runManagedFileBackupManifestValidatorRegression() (
    local rootRel="${TMP_DIR}/managed-file-backup-manifest-validator"
    local root
    local backupDir
    local targetFile
    local originalContent
    local status

    mkdir -p "${rootRel}/targets"
    root=$(cd -- "${rootRel}" && pwd -P) || return 1
    backupDir="${root}/backup"
    targetFile="${root}/targets/live.json"
    printf '{"version":"old"}\n' >"${targetFile}"
    originalContent=$(<"${targetFile}")

    padmWriteManagedFileBackupManifest "${backupDir}" "xray/live.json" "${targetFile}"
    printf '{"version":"new"}\n' >"${targetFile}"

    onlyRejectRestoreTarget() {
        [[ "$1" != "${targetFile}" ]]
    }
    set +e
    padmRestoreManagedFileBackupManifest "${backupDir}" onlyRejectRestoreTarget
    status=$?
    set -e
    unset -f onlyRejectRestoreTarget

    [[ "${status}" -ne 0 ]]
    [[ "$(<"${targetFile}")" == '{"version":"new"}' ]]
    [[ "${originalContent}" == '{"version":"old"}' ]]
)

runRemoveManagedFilesIgnoreFailureRegression() (
    local rootRel="${TMP_DIR}/remove-managed-files-ignore-failure"
    local root
    local fileA
    local fileB

    mkdir -p "${rootRel}"
    root=$(cd -- "${rootRel}" && pwd -P) || return 1
    fileA="${root}/a.bak"
    fileB="${root}/b.bak"
    printf 'a\n' >"${fileA}"
    printf 'b\n' >"${fileB}"

    rm() {
        if [[ "$1" == "-f" && "$2" == "--" && "$3" == "${fileA}" ]]; then
            return 1
        fi
        command rm "$@"
    }
    removeManagedFilesIfPresentIgnoreFailure "${fileA}" "${fileB}"
    unset -f rm

    [[ -f "${fileA}" ]]
    [[ ! -e "${fileB}" ]]
)

runRemoveManagedPathIgnoreFailureRegression() (
    local rootRel="${TMP_DIR}/remove-managed-path-ignore-failure"
    local root
    local dirA
    local dirB

    mkdir -p "${rootRel}"
    root=$(cd -- "${rootRel}" && pwd -P) || return 1
    dirA="${root}/a"
    dirB="${root}/b"
    mkdir -p "${dirA}" "${dirB}"

    rm() {
        if [[ "$1" == "-rf" && "$2" == "--" && "$3" == "${dirA}" ]]; then
            return 1
        fi
        command rm "$@"
    }
    removeManagedPathIfPresentIgnoreFailure "${dirA}" "${dirB}"
    unset -f rm

    [[ -d "${dirA}" ]]
    [[ ! -e "${dirB}" ]]
)

runCheckLogBackupMissingRestoreRegression() (
    local root="${TMP_DIR}/check-log-backup-restore"
    local backupDir
    local restoreBackupDir
    mkdir -p "${root}"
    printf 'old-policy\n' >"${root}/policy.json"

    checkLogBackupCreate backupDir "${root}/policy.json"
    [[ -n "${backupDir}" && -d "${backupDir}" ]]
    padmRemoveCleanupPath "${backupDir}"

    checkLogBackupCreate restoreBackupDir "${root}/stats.json" "${root}/policy.json" \
        "${root}/policy.json" "${root}/stats.json"
    [[ "$(cut -f 2 "${restoreBackupDir}/manifest")" == "${root}/stats.json"$'\n'"${root}/policy.json" ]]
    printf 'new-stats\n' >"${root}/stats.json"
    printf 'new-policy\n' >"${root}/policy.json"

    checkLogBackupRestore "${restoreBackupDir}"
    [[ ! -e "${root}/stats.json" ]]
    [[ "$(<"${root}/policy.json")" == "old-policy" ]]
)

runDpkgInstalledPatternRegression() {
    printf 'ii  ufw                             0.36.2-6                                all          program for managing a Netfilter firewall\n' | grep -Eq '^[[:space:]]*ii[[:space:]]+ufw[[:space:]]'
    printf 'ii  netfilter-persistent            1.0.20                                   all          boot-time loader for netfilter rules\n' | grep -Eq '^[[:space:]]*ii[[:space:]]+netfilter-persistent[[:space:]]'
}

runDpkgQueryInstalledPatternRegression() {
    printf 'ii ' | grep -q '^ii'
    if printf 'un ' | grep -q '^ii'; then
        return 1
    fi
}

runRhelLikeDetectionRegression() {
    local osRelease="${TMP_DIR}/alma-os-release"
    local oldOsReleaseFile="${PADM_OS_RELEASE_FILE:-}"

    cat >"${osRelease}" <<'EOF'
NAME="AlmaLinux"
VERSION="9.7 (Moss Jungle Cat)"
ID="almalinux"
ID_LIKE="rhel centos fedora"
VERSION_ID="9.7"
EOF
    PADM_OS_RELEASE_FILE="${osRelease}"
    PADM_YUM_REPOS_DIR="${TMP_DIR}/yum.repos.d"
    initVar
    checkSystem
    [[ "${release}" == "centos" ]]
    [[ "${packageManager}" == "yum" ]]
    [[ "${centosVersion}" == "9" ]]
    [[ "${rhelLike}" == "true" ]]
    [[ "${osReleaseId}" == "almalinux" ]]
    [[ "${installType}" == *"--disablerepo=epel"* ]]
    PADM_OS_RELEASE_FILE="${oldOsReleaseFile}"
    PADM_YUM_REPOS_DIR=
}

runFedoraDetectionRegression() {
    local osRelease="${TMP_DIR}/fedora-os-release"
    local unsupportedOsRelease="${TMP_DIR}/unsupported-os-release"
    local oldOsReleaseFile="${PADM_OS_RELEASE_FILE:-}"
    local rc

    cat >"${osRelease}" <<'EOF'
NAME="Fedora Linux"
VERSION="43 (Cloud Edition)"
ID=fedora
VERSION_ID=43
EOF
    PADM_OS_RELEASE_FILE="${osRelease}"
    PADM_YUM_REPOS_DIR="${TMP_DIR}/fedora-yum.repos.d"
    initVar
    checkSystem
    [[ "${release}" == "fedora" ]]
    [[ "${packageManager}" == "yum" ]]
    [[ "${centosVersion}" == "43" ]]
    [[ "${rhelLike}" == "true" ]]
    [[ "${osReleaseId}" == "fedora" ]]
    [[ "${installType}" == "yum -y install" ]]

    getenforce() { printf 'Enforcing\n'; }
    set +e
    (checkCentosSELinux >/dev/null 2>&1)
    rc=$?
    set -e
    unset -f getenforce
    [[ "${rc}" == "1" ]]

    : >"${unsupportedOsRelease}"
    set +e
    (
        release=
        PADM_OS_RELEASE_FILE="${unsupportedOsRelease}"
        grep() { return 1; }
        checkSystem >/dev/null 2>&1
    )
    rc=$?
    set -e
    [[ "${rc}" == "1" ]]

    PADM_OS_RELEASE_FILE="${oldOsReleaseFile}"
    PADM_YUM_REPOS_DIR=
}
runUpdatePadmVersionPromptRegression() {
    local installDir outputLog errorLog downloadLog oldTmpDir
    local restoreFailureDir restoreFailureErrorLog restoreFailureDownloadLog
    local replaceFailureDir replaceFailureErrorLog replaceFailureDownloadLog
    local stageFailureDir stageFailureErrorLog stageFailureDownloadLog
    local updateTmpRoot
    installDir="${TMP_DIR}/update-padm-install"
    outputLog="${TMP_DIR}/update-padm-output.log"
    errorLog="${TMP_DIR}/update-padm-error.log"
    downloadLog="${TMP_DIR}/update-padm-download.log"
    restoreFailureDir="${TMP_DIR}/update-padm-restore-failure"
    restoreFailureErrorLog="${TMP_DIR}/update-padm-restore-failure-error.log"
    restoreFailureDownloadLog="${TMP_DIR}/update-padm-restore-failure-download.log"
    replaceFailureDir="${TMP_DIR}/update-padm-replace-failure"
    replaceFailureErrorLog="${TMP_DIR}/update-padm-replace-failure-error.log"
    replaceFailureDownloadLog="${TMP_DIR}/update-padm-replace-failure-download.log"
    stageFailureDir="${TMP_DIR}/update-padm-stage-failure"
    stageFailureErrorLog="${TMP_DIR}/update-padm-stage-failure-error.log"
    stageFailureDownloadLog="${TMP_DIR}/update-padm-stage-failure-download.log"
    updateTmpRoot="${TMP_DIR}/update-padm-tmp"
    oldTmpDir="${TMPDIR:-}"
    mkdir -p "${installDir}" "${restoreFailureDir}" "${replaceFailureDir}" "${stageFailureDir}" "${updateTmpRoot}"
    installDir=$(cd -- "${installDir}" && pwd -P)
    restoreFailureDir=$(cd -- "${restoreFailureDir}" && pwd -P)
    replaceFailureDir=$(cd -- "${replaceFailureDir}" && pwd -P)
    stageFailureDir=$(cd -- "${stageFailureDir}" && pwd -P)
    : >"${downloadLog}"
    : >"${errorLog}"
    : >"${restoreFailureErrorLog}"
    : >"${restoreFailureDownloadLog}"
    : >"${replaceFailureErrorLog}"
    : >"${replaceFailureDownloadLog}"
    : >"${stageFailureErrorLog}"
    : >"${stageFailureDownloadLog}"
    fetchRemoteRef() { printf '1111111111111111111111111111111111111111\n'; }
    updatePadmVersionPromptCase() (
        local mode=$1
        local targetDir=$2
        local caseErrorLog=$3
        local caseDownloadLog=$4
        local caseOutputLog=$5
        local exitCode=0
        case "${mode}" in
        initial | restore) exitCode=23 ;;
        replace | stage) ;;
        *) return 2 ;;
        esac

        printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${targetDir}/install.sh"
        chmod 700 "${targetDir}/install.sh"
        REGRESSION_ERROR_CARD_LOG="${caseErrorLog}"
        release=debian
        PADM_INSTALL_DIR="${targetDir}"
        TMPDIR="${updateTmpRoot}"
        downloadFile() {
            local outputDir=
            while [[ $# -gt 0 ]]; do
                case "$1" in
                -P)
                    [[ $# -ge 2 ]] || return 1
                    outputDir=$2
                    mkdir -p "${outputDir}"
                    printf '%s\n' "${outputDir}" >>"${caseDownloadLog}"
                    printf '#!/usr/bin/env bash\nensureScriptModules() { :; }\nprintf "new-entry\\n"\nexit %s\n' "${exitCode}" >"${outputDir%/}/install.sh"
                    return 0
                    ;;
                esac
                shift
            done
            return 1
        }
        case "${mode}" in
        restore)
            eval "$(declare -f commitGeneratedFile | sed '1s/^commitGeneratedFile/originalCommitGeneratedFile/')"
            mv() {
                if [[ "${1:-}" == "-f" && "${2:-}" == "--" &&
                    "${3:-}" == "${targetDir}/install.sh.bak" &&
                    "${4:-}" == "${targetDir}/install.sh" ]]; then
                    return 1
                fi
                command mv "$@"
            }
            ;;
        replace)
            eval "$(declare -f commitGeneratedFile | sed '1s/^commitGeneratedFile/originalCommitGeneratedFile/')"
            commitGeneratedFile() {
                [[ "${2:-}" == "${targetDir}/install.sh" ]] && return 1
                originalCommitGeneratedFile "$@"
            }
            ;;
        stage)
            cp() {
                local targetPath="${@: -1}"
                case "${targetPath}" in
                "${targetDir}"/.install.sh.install.*) return 1 ;;
                esac
                command cp "$@"
            }
            ;;
        esac
        updatePadm 1 >"${caseOutputLog}" 2>&1
    )

    local -a updateCasePids=()
    updatePadmVersionPromptCase initial "${installDir}" "${errorLog}" "${downloadLog}" "${outputLog}" &
    updateCasePids+=("$!")
    updatePadmVersionPromptCase restore "${restoreFailureDir}" "${restoreFailureErrorLog}" "${restoreFailureDownloadLog}" "${TMP_DIR}/update-padm-restore-failure-run.log" &
    updateCasePids+=("$!")
    updatePadmVersionPromptCase replace "${replaceFailureDir}" "${replaceFailureErrorLog}" "${replaceFailureDownloadLog}" "${TMP_DIR}/update-padm-replace-failure-run.log" &
    updateCasePids+=("$!")
    updatePadmVersionPromptCase stage "${stageFailureDir}" "${stageFailureErrorLog}" "${stageFailureDownloadLog}" "${TMP_DIR}/update-padm-stage-failure-run.log" &
    updateCasePids+=("$!")
    local updateCaseFailed=0 updateCasePid
    for updateCasePid in "${updateCasePids[@]}"; do
        if wait "${updateCasePid}"; then
            updateCaseFailed=1
        fi
    done
    [[ "${updateCaseFailed}" == "0" ]] || return 1

    grep -q '新版入口执行失败，已恢复旧入口' "${errorLog}"
    "${installDir}/install.sh" | grep -q 'old-entry'

    grep -q '新版入口执行失败，旧入口恢复失败' "${restoreFailureErrorLog}"
    [[ -f "${restoreFailureDir}/install.sh.bak" ]]

    grep -q '更新入口提交失败，已取消更新' "${replaceFailureErrorLog}"
    [[ ! -e "${replaceFailureDir}/install.sh.bak" ]]
    "${replaceFailureDir}/install.sh" | grep -q 'old-entry'
    ! compgen -G "${replaceFailureDir}/.install.sh.install.*" >/dev/null

    grep -q '更新入口暂存失败，已取消更新' "${stageFailureErrorLog}"
    [[ ! -e "${stageFailureDir}/install.sh.bak" ]]
    "${stageFailureDir}/install.sh" | grep -q 'old-entry'
    ! compgen -G "${stageFailureDir}/.install.sh.install.*" >/dev/null

    (
        local unsafeRoot="${TMP_DIR}/update-padm-unsafe-target"
        local unsafeErrorLog="${TMP_DIR}/update-padm-unsafe-error.log"
        mkdir -p "${unsafeRoot}"
        unsafeRoot=$(cd -- "${unsafeRoot}" && pwd -P)
        unsafeErrorLog="$(cd -- "$(dirname -- "${unsafeErrorLog}")" && pwd -P)/$(basename -- "${unsafeErrorLog}")"
        : >"${unsafeErrorLog}"
        cd "${unsafeRoot}"
        REGRESSION_ERROR_CARD_LOG="${unsafeErrorLog}"
        release=debian
        PADM_INSTALL_DIR="unsafe-target"
        ! updatePadm 1
        [[ ! -e "${unsafeRoot}/unsafe-target/install.sh" ]]
        [[ ! -e "${unsafeRoot}/unsafe-target/install.sh.bak" ]]
        grep -q '更新入口目录异常' "${unsafeErrorLog}"
    )

    (
        local dirTargetRoot="${TMP_DIR}/update-padm-directory-target"
        local dirTargetErrorLog="${TMP_DIR}/update-padm-directory-target-error.log"
        local dirTargetDownloadLog="${TMP_DIR}/update-padm-directory-target-download.log"
        mkdir -p "${dirTargetRoot}"
        dirTargetRoot=$(cd -- "${dirTargetRoot}" && pwd -P)
        dirTargetErrorLog="$(cd -- "$(dirname -- "${dirTargetErrorLog}")" && pwd -P)/$(basename -- "${dirTargetErrorLog}")"
        : >"${dirTargetErrorLog}"
        : >"${dirTargetDownloadLog}"
        mkdir -p "${dirTargetRoot}/install.sh"
        REGRESSION_ERROR_CARD_LOG="${dirTargetErrorLog}"
        release=debian
        PADM_INSTALL_DIR="${dirTargetRoot}"
        helperLog="${dirTargetRoot}/manual-check.log"
        : >"${helperLog}"
        coreSetManualCheckMessage() {
            printf "manual-check:%s|%s\n" "$2" "$3" >>"${helperLog}"
            printf -v "$1" "%s，请手动检查%s" "$2" "$3"
        }
        downloadFile() {
            local outputDir=
            while [[ $# -gt 0 ]]; do
                case "$1" in
                -P)
                    mkdir -p "$2"
                    printf '%s\n' "$2" >>"${dirTargetDownloadLog}"
                    printf '#!/usr/bin/env bash\nensureScriptModules() { :; }\nprintf "new-entry-ok\\n"\nexit 0\n' >"$2/install.sh"
                    return 0
                    ;;
                esac
                shift
            done
            return 1
        }
        ! updatePadm 1
        [[ -d "${dirTargetRoot}/install.sh" ]]
        [[ ! -e "${dirTargetRoot}/install.sh/install.sh" ]]
        [[ ! -e "${dirTargetRoot}/install.sh.bak" ]]
        [[ ! -s "${dirTargetDownloadLog}" ]]
        grep -q "manual-check:更新入口目标异常| ${dirTargetRoot}/install.sh" "${helperLog}"
        grep -q "更新入口目标异常，请手动检查 ${dirTargetRoot}/install.sh" "${dirTargetErrorLog}"
    )
    if [[ -n "${oldTmpDir}" ]]; then export TMPDIR="${oldTmpDir}"; else unset TMPDIR; fi
}
runUpdatePadmSingleRefRegression() {
    local root installDir updateTmpRoot downloadLog execLog errorLog successLog oldTmpDir
    root="${TMP_DIR}/update-padm-single-ref"
    installDir="${root}/install"
    updateTmpRoot="${root}/tmp"
    downloadLog="${root}/download.log"
    execLog="${root}/exec.log"
    errorLog="${root}/error.log"
    successLog="${root}/success.log"
    oldTmpDir="${TMPDIR:-}"
    mkdir -p "${installDir}" "${updateTmpRoot}"
    : >"${downloadLog}"
    : >"${execLog}"
    : >"${errorLog}"
    : >"${successLog}"
    installDir=$(cd -- "${installDir}" && pwd -P)
    updateTmpRoot=$(cd -- "${updateTmpRoot}" && pwd -P)
    printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${installDir}/install.sh"
    chmod 700 "${installDir}/install.sh"

    (
        REGRESSION_ERROR_CARD_LOG="${errorLog}"
        REGRESSION_SUCCESS_CARD_LOG="${successLog}"
        release=debian
        PADM_INSTALL_DIR="${installDir}"
        TMPDIR="${updateTmpRoot}"
        export PADM_UPDATE_SINGLE_REF_EXEC_LOG="${execLog}"
        fetchRemoteRef() { printf '1111111111111111111111111111111111111111\n'; }
        downloadFile() {
            while [[ $# -gt 0 ]]; do
                case "$1" in
                -P)
                    mkdir -p "$2"
                    printf '%s\n' "$*" >>"${downloadLog}"
                    cat >"$2/install.sh" <<'EOF'
#!/usr/bin/env bash
ensureScriptModules() { :; }
printf 'mode:%s\n' "${1:-menu}" >>"${PADM_UPDATE_SINGLE_REF_EXEC_LOG}"
if [[ "${1:-}" == "RefreshScriptModules" ]]; then
    printf 'force:%s\n' "${PADM_FORCE_SCRIPT_MODULE_REFRESH:-}" >>"${PADM_UPDATE_SINGLE_REF_EXEC_LOG}"
    printf 'ref:%s\n' "${PADM_SCRIPT_MODULE_REF:-}" >>"${PADM_UPDATE_SINGLE_REF_EXEC_LOG}"
fi
exit 0
EOF
                    return 0
                    ;;
                esac
                shift
            done
            return 1
        }

        updatePadm 1
    ) >"${root}/run.log" 2>&1

    grep -q 'https://raw.githubusercontent.com/neil1123-vip/padm/1111111111111111111111111111111111111111/install.sh' "${downloadLog}"
    [[ "$(<"${execLog}")" == $'mode:RefreshScriptModules\nforce:1\nref:1111111111111111111111111111111111111111\nmode:RefreshSubscriptionControlService\nmode:menu' ]]
    grep -q 'padm 管理脚本更新成功' "${successLog}"

    local handlerSource commandLog commandStatus serviceState installStatus
    handlerSource=$(awk '/^handleScriptCommand\(\)/,/^}/ { print }' "${PROJECT_ROOT}/install.sh")
    eval "${handlerSource}"
    commandLog="${root}/control-refresh-command.log"
    cronName=RefreshSubscriptionControlService
    serviceState=missing
    installStatus=0
    command() {
        if [[ "${1:-}" == "-v" && "${2:-}" == "systemctl" ]]; then
            [[ "${serviceState}" != "missing" ]]
            return
        fi
        builtin command "$@"
    }
    systemctl() {
        if [[ "${1:-}" == "is-active" ]]; then
            [[ "${serviceState}" == "active" ]]
        elif [[ "${1:-}" == "is-enabled" ]]; then
            [[ "${serviceState}" == "enabled" ]]
        else
            return 1
        fi
    }
    installSubscriptionControlService() {
        printf 'install\n' >>"${commandLog}"
        if [[ "${installStatus}" -ne 0 ]]; then
            SUBSCRIPTION_CONTROL_INSTALL_ERROR="旧控制服务已恢复"
            return "${installStatus}"
        fi
    }
    errorCard() { printf 'error:%s\n' "$*" >>"${commandLog}"; }

    : >"${commandLog}"
    (handleScriptCommand)
    [[ ! -s "${commandLog}" ]]
    serviceState=disabled
    (handleScriptCommand)
    [[ ! -s "${commandLog}" ]]
    serviceState=active
    (handleScriptCommand)
    [[ "$(<"${commandLog}")" == "install" ]]
    : >"${commandLog}"
    serviceState=enabled
    (handleScriptCommand)
    [[ "$(<"${commandLog}")" == "install" ]]
    : >"${commandLog}"
    serviceState=active
    installStatus=23
    commandStatus=0
    (handleScriptCommand) || commandStatus=$?
    [[ "${commandStatus}" == "1" ]]
    [[ "$(<"${commandLog}")" == $'install\nerror:旧控制服务已恢复' ]]
    if [[ -n "${oldTmpDir}" ]]; then export TMPDIR="${oldTmpDir}"; else unset TMPDIR; fi
}

runUpdatePadmSignalRollbackRegression() (
    set -euo pipefail
    local base="${TMP_DIR}/update-padm-signal" root installDir status attempt signal hadEntry
    fetchRemoteRef() { printf '1111111111111111111111111111111111111111\n'; }
    downloadFile() {
        cat >"$2/install.sh" <<'EOF'
#!/usr/bin/env bash
ensureScriptModules() { :; }
trap 'printf stopped >"${PADM_UPDATE_SIGNAL_ROOT}/stopped"; exit 143' TERM
printf ready >"${PADM_UPDATE_SIGNAL_ROOT}/ready"
kill -"${PADM_UPDATE_SIGNAL}" "${PADM_UPDATE_SIGNAL_PID}"
while true; do sleep 0.05; done
EOF
    }
    for hadEntry in true false; do
        for signal in INT TERM; do
            root="${base}/${hadEntry}-${signal}"
            installDir="${root}/install"
            mkdir -p "${installDir}" "${root}/tmp"
            if [[ "${hadEntry}" == true ]]; then
                printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${installDir}/install.sh"
                chmod 700 "${installDir}/install.sh"
            fi
            # 启用作业控制，避免后台 shell 在安装 trap 前继承忽略 INT。
            set -m
            (
                export PADM_UPDATE_SIGNAL_PID=${BASHPID} PADM_UPDATE_SIGNAL_ROOT="${root}" PADM_UPDATE_SIGNAL="${signal}"
                PADM_INSTALL_DIR="${installDir}" TMPDIR="${root}/tmp" updatePadm 1
            ) >"${root}/run.log" 2>&1 &
            local updatePid=$!
            set +m
            for ((attempt=0; attempt < 100; attempt++)); do
                [[ -f "${root}/ready" ]] && break
                sleep 0.05
            done
            [[ -f "${root}/ready" ]] || { kill -TERM "${updatePid}" 2>/dev/null || true; wait "${updatePid}" || true; return 1; }
            for ((attempt=0; attempt < 100; attempt++)); do
                kill -0 "${updatePid}" 2>/dev/null || break
                sleep 0.05
            done
            if kill -0 "${updatePid}" 2>/dev/null; then
                pkill -TERM -P "${updatePid}" 2>/dev/null || true
            fi
            status=0
            wait "${updatePid}" || status=$?
            [[ "${status}" == "$([[ "${signal}" == TERM ]] && printf 143 || printf 130)" ]]
            if [[ "${hadEntry}" == true ]]; then
                [[ "$(<"${installDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
            else
                [[ ! -e "${installDir}/install.sh" ]]
            fi
            [[ -f "${root}/stopped" && ! -e "${installDir}/install.sh.bak" ]]
        done
    done
    (
        # 模块提交已完成但父进程尚未确认时取消，只保留入口与模块完整一致的新版。
        regressionLoadInstallFunctions
        local completed signal hadEntry status root installDir
        fetchRemoteRef() { printf '1111111111111111111111111111111111111111\n'; }
        downloadFile() { printf '#!/usr/bin/env bash\nensureScriptModules() { :; }\n' >"$2/install.sh"; }
        padmRunCancelableCommand() {
            local SCRIPT_DIR="${installDir}"
            local SCRIPT_REF_FILE="${SCRIPT_DIR}/.padm-ref" SCRIPT_EXPECTED_REF_FILE="${SCRIPT_DIR}/.padm-entry-ref"
            local SCRIPT_MANIFEST_FILE="${SCRIPT_DIR}/.padm-module-manifest"
            printf '%s\n' "${PADM_SCRIPT_MODULE_REF}" >"${SCRIPT_REF_FILE}"
            printf '%s\n' "${PADM_SCRIPT_MODULE_REF}" >"${SCRIPT_EXPECTED_REF_FILE}"
            writeModuleManifest "${SCRIPT_MANIFEST_FILE}"
            [[ "${completed}" == true ]] || printf broken >>"${SCRIPT_DIR}/shell/core/version.sh"
            kill -"${signal}" "${BASHPID}"
            return 0
        }
        for completed in true false; do
            for hadEntry in true false; do
                for signal in INT TERM; do
                    root="${base}/committed-${completed}-${hadEntry}-${signal}"
                    installDir="${root}/install"
                    mkdir -p "${root}"
                    regressionCreateInstallModuleFixture "${installDir}"
                    if [[ "${hadEntry}" == true ]]; then
                        printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${installDir}/install.sh"
                    else
                        rm -f "${installDir}/install.sh"
                    fi
                    local SCRIPT_DIR="${base}/other-entry"
                    status=0
                    ( PADM_INSTALL_DIR="${installDir}" updatePadm 1 ) >"${root}/run.log" 2>&1 || status=$?
                    [[ "${status}" == "$([[ "${signal}" == TERM ]] && printf 143 || printf 130)" ]] ||
                        { cat "${root}/run.log"; return 1; }
                    if [[ "${completed}" == true ]]; then
                        ( regressionConfigureInstallRefreshFixture "${installDir}"; scriptModulesReady )
                    elif [[ "${hadEntry}" == true ]]; then
                        [[ "$(<"${installDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
                    else
                        [[ ! -e "${installDir}/install.sh" ]]
                    fi
                    [[ ! -e "${installDir}/install.sh.bak" ]]
                done
            done
        done
    )
)

runInstallRefreshRefFailClosedRegression() (
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local fixtureDir outputLog downloadLog
        fixtureDir="${TMP_DIR}/install-refresh-ref-fail-closed"
        mkdir -p "${fixtureDir}"
        outputLog="${fixtureDir}/refresh.log"
        downloadLog="${fixtureDir}/downloads.log"
        mkdir -p "${fixtureDir}/shell" "${fixtureDir}/documents" "${fixtureDir}/tmp"
        printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${fixtureDir}/install.sh"
        printf 'old-shell\n' >"${fixtureDir}/shell/marker"
        printf 'old-doc\n' >"${fixtureDir}/documents/marker"
        printf 'old-readme\n' >"${fixtureDir}/README.md"

        (
            set +e
            TMPDIR="${fixtureDir}/tmp"
            regressionLoadInstallFunctions
            regressionConfigureInstallRefreshFixture "${fixtureDir}"
            scriptIsSafeAbsolutePath() { return 0; }
            fetchRemoteRef() { printf '2222222222222222222222222222222222222222\n'; }
            downloadRepoArchive() {
                local archiveUrl=$1
                local extractDir=$2
                printf '%s\n' "${archiveUrl}" >>"${downloadLog}"
                if [[ "${archiveUrl}" == *"dddddddddddddddddddddddddddddddddddddddd.tar.gz" ]]; then
                    return 1
                fi
                rm -rf "${extractDir}"
                mkdir -p "${extractDir}/padm-main/shell" "${extractDir}/padm-main/documents" || return 1
                printf 'new-shell\n' >"${extractDir}/padm-main/shell/marker"
                printf 'new-doc\n' >"${extractDir}/padm-main/documents/marker"
                printf 'new-readme\n' >"${extractDir}/padm-main/README.md"
                return 0
            }
            ( refreshScriptModules dddddddddddddddddddddddddddddddddddddddd )
            refreshStatus=$?
            [[ "${refreshStatus}" -ne 0 ]]
        ) >"${outputLog}" 2>&1

        ! grep -q '回退到主分支最新完整安装包' "${outputLog}"
        [[ "$(wc -l <"${downloadLog}" | tr -d ' ')" == "1" ]]
        grep -q 'dddddddddddddddddddddddddddddddddddddddd.tar.gz' "${downloadLog}"
        ! grep -q '回退到主分支最新完整安装包' "${PROJECT_ROOT}/install.sh"
        [[ ! -f "${fixtureDir}/.padm-ref" ]]
        [[ ! -f "${fixtureDir}/.padm-entry-ref" ]]
        [[ "$(<"${fixtureDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
        [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]
        [[ "$(<"${fixtureDir}/documents/marker")" == "old-doc" ]]
        [[ "$(<"${fixtureDir}/README.md")" == "old-readme" ]]

    )
)

runInstallRefreshKeepsRefWhenRemoteLookupFailsRegression() (
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local fixtureDir archiveRoot outputLog
        fixtureDir="${TMP_DIR}/install-refresh-keep-ref-on-lookup-fail"
        mkdir -p "${fixtureDir}"
        archiveRoot="${fixtureDir}/archive"
        outputLog="${fixtureDir}/refresh.log"
        mkdir -p "${archiveRoot}/padm-main/shell/core" "${archiveRoot}/padm-main/documents" "${archiveRoot}/padm-main/assets" "${fixtureDir}/shell" "${fixtureDir}/tmp"
        printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${fixtureDir}/install.sh"
        printf 'old-shell\n' >"${fixtureDir}/shell/marker"
        printf '3333333333333333333333333333333333333333\n' >"${fixtureDir}/.padm-ref"
        printf '3333333333333333333333333333333333333333\n' >"${fixtureDir}/.padm-entry-ref"
        printf '#!/usr/bin/env bash\n' >"${archiveRoot}/padm-main/install.sh"
        printf '# bootstrap fixture\n' >"${archiveRoot}/padm-main/shell/core/bootstrap.sh"
        printf '#!/usr/bin/env bash\n' >"${archiveRoot}/padm-main/shell/validate_install.sh"
        printf 'new-shell\n' >"${archiveRoot}/padm-main/shell/marker"
        printf 'new-readme\n' >"${archiveRoot}/padm-main/README.md"

        (
            set +e
            TMPDIR="${fixtureDir}/tmp"
            regressionLoadInstallFunctions
            regressionConfigureInstallRefreshFixture "${fixtureDir}"
            scriptIsSafeAbsolutePath() { return 0; }
            regressionMockCurlAvailable
            curl() { tar -czf "${@: -2:1}" -C "${archiveRoot}" padm-main; }
            if refreshScriptModules ""; then
                exit 0
            fi
            exit 1
        ) >"${outputLog}" 2>&1 && return 1

        [[ "$(<"${fixtureDir}/.padm-ref")" == "3333333333333333333333333333333333333333" ]]
        [[ "$(<"${fixtureDir}/.padm-entry-ref")" == "3333333333333333333333333333333333333333" ]]
        [[ "$(<"${fixtureDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
        [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]

    )
)

runInstallRefreshRejectsUnsafeScriptDirRegression() (
    local root archiveRoot outputLog
    root="${TMP_DIR}/install-refresh-unsafe-script-dir"
    archiveRoot="${root}/archive/padm-main"
    outputLog="${root}/refresh.log"
    mkdir -p "${archiveRoot}/shell" "${root}/relative-script/shell" "${root}/tmp"
    printf '#!/usr/bin/env bash\n' >"${archiveRoot}/install.sh"
    printf 'new-shell\n' >"${archiveRoot}/shell/marker"
    printf 'keep\n' >"${root}/relative-script/shell/sentinel"

    (
        set +e
        cd "${root}"
        TMPDIR="${root}/tmp"
        regressionLoadInstallFunctions
        regressionConfigureInstallRefreshFixture relative-script
        regressionMockCurlAvailable
        curl() { tar -czf "${@: -2:1}" -C "${root}/archive" padm-main; }
        refreshScriptModules 4444444444444444444444444444444444444444
    ) >"${outputLog}" 2>&1 && return 1

    grep -q '脚本目录异常' "${outputLog}"
    [[ -f "${root}/relative-script/shell/sentinel" ]]
)

runInstallRefreshRejectsUnsafeArchiveRegression() (
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local fixtureDir archiveRoot outputLog
        fixtureDir="${TMP_DIR}/install-refresh-unsafe-archive"
        mkdir -p "${fixtureDir}"
        archiveRoot="${fixtureDir}/archive"
        outputLog="${fixtureDir}/refresh.log"
        mkdir -p "${archiveRoot}/padm-main/shell/core" "${fixtureDir}/shell" "${fixtureDir}/tmp"
        printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${fixtureDir}/install.sh"
        printf 'old-shell\n' >"${fixtureDir}/shell/marker"
        printf '#!/usr/bin/env bash\n' >"${archiveRoot}/padm-main/install.sh"
        printf '# bootstrap fixture\n' >"${archiveRoot}/padm-main/shell/core/bootstrap.sh"
        printf '#!/usr/bin/env bash\n' >"${archiveRoot}/padm-main/shell/validate_install.sh"
        printf 'new-shell\n' >"${archiveRoot}/padm-main/shell/marker"
        printf 'escape\n' >"${archiveRoot}/escape.txt"

        (
            set +e
            TMPDIR="${fixtureDir}/tmp"
            regressionLoadInstallFunctions
            regressionConfigureInstallRefreshFixture "${fixtureDir}"
            scriptIsSafeAbsolutePath() { return 0; }
            regressionMockCurlAvailable
            curl() { tar -czf "${@: -2:1}" -C "${archiveRoot}" padm-main --transform='s#^escape.txt$#../escape.txt#' escape.txt; }
            refreshScriptModules 4444444444444444444444444444444444444444
        ) >"${outputLog}" 2>&1 && return 1

        grep -q '完整安装包结构异常，请重新执行安装命令' "${outputLog}"
        [[ "$(<"${fixtureDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
        [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]
        [[ ! -e "${fixtureDir}/escape.txt" ]]
    )
)

runInstallRefreshRejectsUnsupportedArchiveEntriesRegression() {
    runInstallArchiveCountFailureRegression || return 1
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local fixtureDir archiveRoot outputLog oldTmpDir
        fixtureDir="${TMP_DIR}/install-refresh-unsupported-archive-entry"
        mkdir -p "${fixtureDir}"
        archiveRoot="${fixtureDir}/archive"
        outputLog="${fixtureDir}/refresh.log"
        oldTmpDir="${TMPDIR:-}"
        mkdir -p "${archiveRoot}/padm-main/shell/core" "${fixtureDir}/shell" "${fixtureDir}/tmp"
        printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${fixtureDir}/install.sh"
        printf 'old-shell\n' >"${fixtureDir}/shell/marker"
        printf '#!/usr/bin/env bash\n' >"${archiveRoot}/padm-main/install.sh"
        printf '# bootstrap fixture\n' >"${archiveRoot}/padm-main/shell/core/bootstrap.sh"
        printf '#!/usr/bin/env bash\n' >"${archiveRoot}/padm-main/shell/validate_install.sh"
        printf 'new-shell\n' >"${archiveRoot}/padm-main/shell/marker"
        mkfifo "${archiveRoot}/padm-main/unsupported.pipe"

        runFixtureRefresh() (
            set +e
            TMPDIR="${fixtureDir}/tmp"
            regressionLoadInstallFunctions
            regressionConfigureInstallRefreshFixture "${fixtureDir}"
            scriptIsSafeAbsolutePath() { return 0; }
            regressionMockCurlAvailable
            curl() { tar -czf "${@: -2:1}" -C "${archiveRoot}" padm-main; }
            refreshScriptModules 4444444444444444444444444444444444444444
        )

        runFixtureRefresh >"${outputLog}" 2>&1 && return 1

        grep -q '完整安装包结构异常，请重新执行安装命令' "${outputLog}"
        [[ "$(<"${fixtureDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
        [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]
        [[ ! -e "${fixtureDir}/unsupported.pipe" ]]

        rm "${archiveRoot}/padm-main/unsupported.pipe"
        truncate -s 104857601 "${archiveRoot}/padm-main/oversized.bin"
        runFixtureRefresh >"${outputLog}" 2>&1 && return 1

        grep -q '完整安装包结构异常，请重新执行安装命令' "${outputLog}"
        [[ "$(<"${fixtureDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
        [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]
        [[ ! -e "${fixtureDir}/oversized.bin" ]]
        if [[ -n "${oldTmpDir}" ]]; then export TMPDIR="${oldTmpDir}"; else unset TMPDIR; fi
    )
}

runInstallArchiveCountFailureRegression() (
    local root="${TMP_DIR}/install-archive-count-failure" stage failure status failed=0
    set +o pipefail
    mkdir -p "${root}/payload"
    printf payload >"${root}/payload/file"
    tar -czf "${root}/archive.tar.gz" -C "${root}" payload || return 1
    regressionLoadInstallFunctions
    for stage in entries bytes head; do
        for failure in empty complete; do
            (
                wc() {
                    if [[ ( "${stage}" == entries && "$1" == -l ) ||
                        ( "${stage}" == bytes && "$1" == -c ) ]]; then
                        [[ "${failure}" != complete ]] || command wc "$@" || return $?
                        return 1
                    fi
                    command wc "$@"
                }
                head() {
                    if [[ "${stage}" == head ]]; then
                        [[ "${failure}" != complete ]] || command head "$@" || return $?
                        return 1
                    fi
                    command head "$@"
                }
                ! validateRepoArchive "${root}/archive.tar.gz"
            ) || {
                printf 'archive count failure accepted: %s %s\n' "${stage}" "${failure}" >&2
                failed=$((failed + 1))
            }
        done
    done
    [[ "${failed}" == 0 ]]
)

runRemoveInstallPathRetryRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local rootRel="${TMP_DIR}/remove-install-path-retry"
        local root
        local target
        local attemptsFile
        mkdir -p "${rootRel}/target/child"
        root=$(cd -- "${rootRel}" && pwd -P)
        target="${root}/target"
        attemptsFile="${root}/attempts.log"
        printf 'data\n' >"${target}/child/file"
        : >"${attemptsFile}"

        rm() {
            printf '%s\n' "$*" >>"${attemptsFile}"
            if [[ "$1" == "-rf" && "$2" == "--" && "$3" == "${target}" ]]; then
                local count
                count=$(wc -l <"${attemptsFile}")
                if [[ "${count}" == "1" ]]; then
                    return 1
                fi
                command rm -rf -- "${target}"
                return 0
            fi
            command rm "$@"
        }

        removeInstallPath "${target}" "目标目录"
        [[ ! -e "${target}" ]]
        [[ "$(wc -l <"${attemptsFile}")" == "2" ]]
    )
}

runRemoveInstallPathFileModeRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local rootRel="${TMP_DIR}/remove-install-path-file-mode"
        local root
        local target
        local rmLog
        mkdir -p "${rootRel}"
        root=$(cd -- "${rootRel}" && pwd -P)
        target="${root}/target.service"
        rmLog="${root}/rm.log"
        printf 'unit\n' >"${target}"
        : >"${rmLog}"

        rm() {
            printf '%s\n' "$*" >>"${rmLog}"
            command rm "$@"
        }

        removeInstallPath "${target}" "服务文件"
        [[ ! -e "${target}" ]]
        grep -qxF -- "-f -- ${target}" "${rmLog}"
        ! grep -q -- "-rf ${target}" "${rmLog}"
    )
}

runUninstallPadmRootScopeRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local rootRel="${TMP_DIR}/remove-install-path-padm-root-scope"
        local root
        local padmRoot
        local rmLog
        local serviceLog
        local errorLog
        local successLog
        mkdir -p "${rootRel}/etc/padm/xray/conf" "${rootRel}/etc/padm/custom"
        root=$(cd -- "${rootRel}" && pwd -P)
        padmRoot="${root}/etc/padm"
        rmLog="${root}/rm.log"
        serviceLog="${root}/service.log"
        errorLog="${root}/error.log"
        successLog="${root}/success.log"
        printf 'managed\n' >"${padmRoot}/xray/conf/00_log.json"
        printf 'managed\n' >"${padmRoot}/README.md"
        printf 'keep\n' >"${padmRoot}/custom/keep"
        : >"${rmLog}"
        : >"${serviceLog}"
        : >"${errorLog}"
        : >"${successLog}"

        PADM_INSTALL_DIR="${padmRoot}"
        PADM_SUBSCRIPTION_GROUPS_DIR="${padmRoot}/subscribe_groups"
        PADM_SUBSCRIBE_LOCAL_DIR="${padmRoot}/subscribe_local"
        PADM_SUBSCRIBE_DIR="${padmRoot}/subscribe"
        PADM_REALITY_TARGET_RESULTS_FILE="${padmRoot}/reality_targets_results.tsv"
        PADM_REALITY_TARGET_BLOCKED_FILE="${padmRoot}/reality_target_blocked.tsv"
        PADM_REALITY_ENTRY_HOST_FILE="${padmRoot}/reality_entry_host"
        PADM_VLESS_ENCRYPTION_STATE_FILE="${padmRoot}/vless_encryption.json"
        PADM_WARP_DIR="${padmRoot}/warp"
        REGRESSION_ERROR_CARD_LOG="${errorLog}"
        REGRESSION_SUCCESS_CARD_LOG="${successLog}"

        rm() {
            printf '%s\n' "$*" >>"${rmLog}"
            command rm "$@"
        }

        autoRead() { printf -v "$3" 'y'; }
        menu() { return 0; }
        pgrep() { return 1; }
        runCoreServiceActionAllowFailure() {
            printf '%s:%s\n' "$1" "$2" >>"${serviceLog}"
            return 0
        }
        systemctl() {
            printf 'systemctl:%s\n' "$*" >>"${serviceLog}"
            return 0
        }
        cleanupPadmFirewallRules() { printf 'firewall-cleanup\n' >>"${serviceLog}"; }
        cleanupSubscriptionWireGuardControlOnUninstall() { return 0; }
        cleanupFail2banManagedFilesOnUninstall() { return 0; }
        removePadmNginxConfigFragments() { return 0; }
        unInstallSubscribe() { return 0; }

        release=centos
        coreInstallType=1
        singBoxConfigPath=
        nginxStaticPath="${root}/static"

        unInstall >/dev/null
        [[ ! -e "${padmRoot}/xray/conf/00_log.json" ]]
        [[ ! -e "${padmRoot}/README.md" ]]
        [[ -f "${padmRoot}/custom/keep" ]]
        ! grep -qxF -- "-rf ${padmRoot}" "${rmLog}"
        ! grep -qx 'handleNginx:stop' "${serviceLog}" || return 1
        grep -qx 'handleXray:stop' "${serviceLog}"
        grep -qx firewall-cleanup "${serviceLog}"
        [[ ! -s "${errorLog}" ]]
    )
}

runRemoveInstallPathSafetyRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local rootRel="${TMP_DIR}/remove-install-path-safety"
        local root
        local safeTarget
        local errorLog
        local status
        mkdir -p "${rootRel}/safe-target" "${rootRel}/cwd"
        root=$(cd -- "${rootRel}" && pwd -P)
        safeTarget="${root}/safe-target"
        errorLog="${root}/errors.log"
        printf 'safe\n' >"${safeTarget}/file"
        printf 'keep\n' >"${root}/cwd/sentinel"
        : >"${errorLog}"
        errorCard() { printf '%s\n' "$*" >>"${errorLog}"; }
        (
            cd "${root}/cwd"
            regressionExpectFailure removeInstallPath "." "当前目录"
            [[ -f sentinel ]]
            regressionExpectFailure removeInstallPath ".." "父目录"
            [[ -f sentinel ]]
            regressionExpectFailure removeInstallPath "relative" "相对目录"
            [[ -f sentinel ]]
        )
        removeInstallPath "${safeTarget}" "安全目标"
        [[ ! -e "${safeTarget}" ]]
        grep -q '路径异常' "${errorLog}"
    )
}

runInstallRefreshRestoresBackupRegression() (
    local fixtureDir archiveRoot outputLog archiveDirName refreshTmpRoot restoreFailureDir restoreFailureArchiveRoot restoreFailureOutputLog restoreFailureTmpRoot
    local realityLibraryLine=$'custom.example.com:443\tcustom.example.com\tCustom Target\tscanner\tno\t192.0.2.80\tAS64500\tExampleNet\tsame_asn\tA\tyes\t4096\tyes\t1234567890\tpreserve across update'
    fixtureDir="${TMP_DIR}/install-refresh-restore"
    archiveDirName="padm-main"
    mkdir -p "${fixtureDir}"
    archiveRoot="${fixtureDir}/archive/${archiveDirName}"
    outputLog="${fixtureDir}/refresh.log"
    refreshTmpRoot="${fixtureDir}/tmp"
    restoreFailureDir="${TMP_DIR}/install-refresh-restore-failure"
    mkdir -p "${restoreFailureDir}"
    restoreFailureArchiveRoot="${restoreFailureDir}/archive/${archiveDirName}"
    restoreFailureOutputLog="${restoreFailureDir}/refresh.log"
    restoreFailureTmpRoot="${restoreFailureDir}/tmp"
    mkdir -p "${fixtureDir}/shell" "${fixtureDir}/documents" "${fixtureDir}/assets" "${archiveRoot}/shell" "${archiveRoot}/documents" "${archiveRoot}/assets" "${refreshTmpRoot}"
    printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${fixtureDir}/install.sh"
    printf 'old-shell\n' >"${fixtureDir}/shell/marker"
    printf 'old-doc\n' >"${fixtureDir}/documents/marker"
    printf 'old-readme\n' >"${fixtureDir}/README.md"
    printf '%s\n' "${realityLibraryLine}" >"${fixtureDir}/reality_targets_results.tsv"
    command cp "${fixtureDir}/install.sh" "${archiveRoot}/install.sh"
    printf 'new-shell\n' >"${archiveRoot}/shell/marker"
    printf 'new-doc\n' >"${archiveRoot}/documents/marker"
    printf 'new-readme\n' >"${archiveRoot}/README.md"

    if (
        set +e
        TMPDIR="${refreshTmpRoot}"
        regressionLoadInstallFunctions
        SCRIPT_DIR="${fixtureDir}"
        REPO_ARCHIVE_DIR="${archiveDirName}"
        SCRIPT_REF_FILE="${fixtureDir}/.padm-ref"
        SCRIPT_MANIFEST_FILE="${fixtureDir}/.padm-module-manifest"
        SCRIPT_MODULE_LOCK_DIR="${fixtureDir}/.padm-module-lock"
        REPO_ZIP_URL="fixture.tar.gz"
        scriptIsSafeAbsolutePath() { return 0; }
        scriptModuleLockAcquire || exit 1
        regressionMockCurlAvailable
        curl() { tar -czf "${@: -2:1}" -C "${fixtureDir}/archive" "${REPO_ARCHIVE_DIR}"; }
        cp() {
            if [[ "$1" == "-R" && "$2" == */"${REPO_ARCHIVE_DIR}"/documents ]]; then
                return 1
            fi
            command cp "$@"
        }
        refreshScriptModules 5555555555555555555555555555555555555555
    ) >"${outputLog}" 2>&1; then
        return 1
    fi
    grep -q '完整安装包替换失败，已恢复旧模块' "${outputLog}"
    [[ "$(<"${fixtureDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
    [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]
    [[ "$(<"${fixtureDir}/documents/marker")" == "old-doc" ]]
    [[ "$(<"${fixtureDir}/README.md")" == "old-readme" ]]
    [[ "$(<"${fixtureDir}/reality_targets_results.tsv")" == "${realityLibraryLine}" ]]
    [[ ! -e "${fixtureDir}/.padm-module-lock" ]]

    (
        set -e
        TMPDIR="${refreshTmpRoot}"
        regressionLoadInstallFunctions
        regressionConfigureInstallRefreshFixture "${fixtureDir}"
        scriptIsSafeAbsolutePath() { return 0; }
        regressionMockCurlAvailable
        curl() { tar -czf "${@: -2:1}" -C "${fixtureDir}/archive" "${REPO_ARCHIVE_DIR}"; }
        writeModuleManifest() { : >"$1"; }
        refreshScriptModules 6666666666666666666666666666666666666666
    ) >"${outputLog}" 2>&1
    [[ "$(<"${fixtureDir}/shell/marker")" == "new-shell" ]]
    [[ "$(<"${fixtureDir}/reality_targets_results.tsv")" == "${realityLibraryLine}" ]]

    mkdir -p "${restoreFailureDir}/shell" "${restoreFailureDir}/documents" "${restoreFailureDir}/assets" "${restoreFailureArchiveRoot}/shell" "${restoreFailureArchiveRoot}/documents" "${restoreFailureArchiveRoot}/assets" "${restoreFailureTmpRoot}"
    printf '#!/usr/bin/env bash\nprintf "old-entry\\n"\n' >"${restoreFailureDir}/install.sh"
    printf 'old-shell\n' >"${restoreFailureDir}/shell/marker"
    printf 'old-doc\n' >"${restoreFailureDir}/documents/marker"
    printf 'old-readme\n' >"${restoreFailureDir}/README.md"
    command cp "${restoreFailureDir}/install.sh" "${restoreFailureArchiveRoot}/install.sh"
    printf 'new-shell\n' >"${restoreFailureArchiveRoot}/shell/marker"
    printf 'new-doc\n' >"${restoreFailureArchiveRoot}/documents/marker"
    printf 'new-readme\n' >"${restoreFailureArchiveRoot}/README.md"

    if (
        set +e
        TMPDIR="${restoreFailureTmpRoot}"
        regressionLoadInstallFunctions
        SCRIPT_DIR="${restoreFailureDir}"
        REPO_ARCHIVE_DIR="${archiveDirName}"
        SCRIPT_REF_FILE="${restoreFailureDir}/.padm-ref"
        SCRIPT_MANIFEST_FILE="${restoreFailureDir}/.padm-module-manifest"
        REPO_ZIP_URL="fixture.tar.gz"
        scriptIsSafeAbsolutePath() { return 0; }
        regressionMockCurlAvailable
        curl() { tar -czf "${@: -2:1}" -C "${restoreFailureDir}/archive" "${REPO_ARCHIVE_DIR}"; }
        cp() {
            if [[ "$1" == "-R" && "$2" == */"${REPO_ARCHIVE_DIR}"/documents ]]; then
                return 1
            fi
            command cp "$@"
        }
        mv() {
            if [[ "$1" == "${restoreFailureDir}/.padm-update-backup/documents" && "$2" == "${restoreFailureDir}/documents" ]]; then
                return 1
            fi
            command mv "$@"
        }
        refreshScriptModules 5555555555555555555555555555555555555555
    ) >"${restoreFailureOutputLog}" 2>&1; then
        return 1
    fi
    grep -q '完整安装包替换失败，旧模块恢复失败，请手动检查备份目录' "${restoreFailureOutputLog}"
    [[ "$(<"${restoreFailureDir}/install.sh")" == $'#!/usr/bin/env bash\nprintf "old-entry\\n"' ]]
    [[ -d "${restoreFailureDir}/.padm-update-backup" ]]
)

runInstallRefreshSignalRestoresAndExitsRegression() (
    set -euo pipefail
    local root="${TMP_DIR}/install-refresh-signal"
    local fixtureDir="${root}/target"
    local archiveRoot="${root}/archive/padm-main"
    local status

    mkdir -p \
        "${fixtureDir}/shell" "${fixtureDir}/documents" "${fixtureDir}/assets" "${root}/tmp" \
        "${archiveRoot}/shell" "${archiveRoot}/documents" "${archiveRoot}/assets"
    printf '#!/usr/bin/env bash\n' >"${fixtureDir}/install.sh"
    printf 'old-shell\n' >"${fixtureDir}/shell/marker"
    printf 'old-docs\n' >"${fixtureDir}/documents/marker"
    printf 'old-assets\n' >"${fixtureDir}/assets/marker"
    printf 'old-readme\n' >"${fixtureDir}/README.md"
    command cp "${fixtureDir}/install.sh" "${archiveRoot}/install.sh"
    printf 'new-shell\n' >"${archiveRoot}/shell/marker"
    printf 'new-docs\n' >"${archiveRoot}/documents/marker"
    printf 'new-assets\n' >"${archiveRoot}/assets/marker"
    printf 'new-readme\n' >"${archiveRoot}/README.md"

    TMPDIR="${root}/tmp"
    regressionLoadInstallFunctions
    regressionConfigureInstallRefreshFixture "${fixtureDir}"
    scriptIsSafeAbsolutePath() { return 0; }
    downloadRepoArchive() {
        local _url=$1
        local extractDir=$2
        mkdir -p "${extractDir}"
        command cp -R "${archiveRoot}" "${extractDir}/padm-main"
    }
    cp() {
        if [[ "${1:-}" == "-R" && "${2:-}" == */extract/padm-main/shell ]]; then
            kill -TERM "${BASHPID:-$$}"
            printf 'continued\n' >"${root}/continued"
        fi
        command cp "$@"
    }

    set +e
    ( refreshScriptModules 7777777777777777777777777777777777777777 ) >"${root}/output.log" 2>&1
    status=$?
    set -e

    [[ "${status}" == "143" ]]
    [[ ! -e "${root}/continued" ]]
    [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]
    [[ "$(<"${fixtureDir}/documents/marker")" == "old-docs" ]]
    [[ "$(<"${fixtureDir}/assets/marker")" == "old-assets" ]]
    [[ "$(<"${fixtureDir}/README.md")" == "old-readme" ]]
    [[ ! -e "${fixtureDir}/.padm-update-backup" ]]
)

runInstallModuleLockSerializesLoadRegression() (
    set -euo pipefail
    local root="${TMP_DIR}/install-module-lock"
    local firstReady="${root}/first-ready"
    local releaseFirst="${root}/release-first"
    local secondReady="${root}/second-ready"
    local firstPid secondPid

    mkdir -p "${root}"
    eval "$(awk '
        /^scriptTmpPath\(\)/ { capture = 1 }
        /^scriptDownloadUrlToFileBounded\(\)/ { capture = 0 }
        capture { print }
    ' "${PROJECT_ROOT}/install.sh")"
    SCRIPT_MODULE_LOCK_DIR="${root}/lock"
    scriptIsSafeAbsolutePath() { return 0; }

    (
        scriptModuleLockAcquire
        : >"${firstReady}"
        while [[ ! -e "${releaseFirst}" ]]; do sleep 0.05; done
        scriptModuleLockRelease
    ) &
    firstPid=$!
    while [[ ! -e "${firstReady}" ]]; do sleep 0.05; done

    (
        scriptModuleLockAcquire
        : >"${secondReady}"
        scriptModuleLockRelease
    ) &
    secondPid=$!
    sleep 0.2
    [[ ! -e "${secondReady}" ]]
    : >"${releaseFirst}"
    wait "${firstPid}"
    wait "${secondPid}"
    [[ -e "${secondReady}" && ! -e "${SCRIPT_MODULE_LOCK_DIR}" ]]

    (
        SCRIPT_MODULE_LOCK_DIR="${root}/released-during-check"
        command mkdir -- "${SCRIPT_MODULE_LOCK_DIR}"
        released=false
        mkdir() {
            if [[ "$*" == "-- ${SCRIPT_MODULE_LOCK_DIR}" && "${released}" == false ]]; then
                released=true
                rmdir -- "${SCRIPT_MODULE_LOCK_DIR}"
                return 1
            fi
            command mkdir "$@"
        }
        scriptModuleLockAcquire && scriptModuleLockRelease || exit 1
        [[ ! -e "${SCRIPT_MODULE_LOCK_DIR}" ]]
    )

    # 残留锁无法删除时仍须返回超时，不能跳过 deadline 无限重试。
    export -f scriptModuleLockAcquire scriptIsSafeAbsolutePath
    export SCRIPT_MODULE_LOCK_DIR PADM_SCRIPT_MODULE_LOCK_TIMEOUT=0
    mkdir -p "${SCRIPT_MODULE_LOCK_DIR}/unexpected"
    printf '2147483647\n' >"${SCRIPT_MODULE_LOCK_DIR}/pid"
    regressionExpectStatus 1 timeout 2 bash -c scriptModuleLockAcquire
    [[ -d "${SCRIPT_MODULE_LOCK_DIR}/unexpected" ]]
    touch -d '10 seconds ago' "${SCRIPT_MODULE_LOCK_DIR}"
    regressionExpectStatus 1 timeout 2 bash -c scriptModuleLockAcquire
    [[ -d "${SCRIPT_MODULE_LOCK_DIR}/unexpected" ]]

    local boundary failures=0
    for boundary in acquire release; do
        if (
            local external="${root}/external-${boundary}"
            local expectedPid=2147483647 status=0
            SCRIPT_MODULE_LOCK_DIR="${root}/linked-${boundary}"
            [[ "${boundary}" != release ]] || expectedPid=${BASHPID:-$$}
            mkdir -- "${external}"
            printf '%s\n' "${expectedPid}" >"${external}/pid"
            ln -s "${external}" "${SCRIPT_MODULE_LOCK_DIR}"
            if [[ "${boundary}" == acquire ]]; then
                scriptModuleLockAcquire || status=$?
            else
                scriptModuleLockRelease || status=$?
            fi
            [[ "${status}" == 1 && -L "${SCRIPT_MODULE_LOCK_DIR}" && -f "${external}/pid" ]] &&
                [[ "$(<"${external}/pid")" == "${expectedPid}" ]]
        ); then
            :
        else
            printf 'install-module-lock-boundary-fail: symlink-%s\n' "${boundary}" >&2
            failures=$((failures + 1))
        fi
    done
    [[ "${failures}" == 0 ]]
)

runInstallRefreshRejectsEntryMismatchRegression() (
    set -euo pipefail
    local root="${TMP_DIR}/install-refresh-entry-mismatch"
    local fixtureDir="${root}/target"
    local archiveRoot="${root}/archive/padm-main"
    local oldTmpDir="${TMPDIR:-}"

    mkdir -p \
        "${fixtureDir}/shell" "${fixtureDir}/documents" "${fixtureDir}/assets" "${root}/tmp" \
        "${archiveRoot}/shell" "${archiveRoot}/documents" "${archiveRoot}/assets"
    printf '#!/usr/bin/env bash\nprintf old\n' >"${fixtureDir}/install.sh"
    printf 'old-shell\n' >"${fixtureDir}/shell/marker"
    printf 'old-readme\n' >"${fixtureDir}/README.md"
    printf '#!/usr/bin/env bash\nprintf new\n' >"${archiveRoot}/install.sh"
    printf 'new-shell\n' >"${archiveRoot}/shell/marker"
    printf 'new-readme\n' >"${archiveRoot}/README.md"

    set +e
    (
        TMPDIR="${root}/tmp"
        regressionLoadInstallFunctions
        SCRIPT_PATH="${fixtureDir}/install.sh"
        regressionConfigureInstallRefreshFixture "${fixtureDir}"
        scriptIsSafeAbsolutePath() { return 0; }
        downloadRepoArchive() { mkdir -p "$2" && command cp -R "${archiveRoot}" "$2/"; }
        refreshScriptModules 8888888888888888888888888888888888888888
    ) >"${root}/output.log" 2>&1
    local status=$?
    set -e

    [[ "${status}" -ne 0 ]]
    grep -q '入口脚本与完整安装包版本不一致' "${root}/output.log"
    [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]
    [[ ! -e "${fixtureDir}/.padm-ref" && ! -e "${fixtureDir}/.padm-entry-ref" ]]
    if [[ -n "${oldTmpDir}" ]]; then export TMPDIR="${oldTmpDir}"; else unset TMPDIR; fi
)

runInstallRefreshRefCommitRollbackRegression() (
    set -euo pipefail
    local root="${TMP_DIR}/install-refresh-ref-rollback"
    local fixtureDir="${root}/target"
    local archiveRoot="${root}/archive/padm-main"
    local newRef=9999999999999999999999999999999999999999

    mkdir -p \
        "${fixtureDir}/shell" "${fixtureDir}/documents" "${fixtureDir}/assets" "${root}/tmp" \
        "${archiveRoot}/shell" "${archiveRoot}/documents" "${archiveRoot}/assets"
    printf '#!/usr/bin/env bash\n' >"${fixtureDir}/install.sh"
    command cp "${fixtureDir}/install.sh" "${archiveRoot}/install.sh"
    printf 'old-shell\n' >"${fixtureDir}/shell/marker"
    printf 'old-readme\n' >"${fixtureDir}/README.md"
    printf 'old-manifest\n' >"${fixtureDir}/.padm-module-manifest"
    printf '1111111111111111111111111111111111111111\n' >"${fixtureDir}/.padm-ref"
    printf '1111111111111111111111111111111111111111\n' >"${fixtureDir}/.padm-entry-ref"
    printf 'new-shell\n' >"${archiveRoot}/shell/marker"
    printf 'new-readme\n' >"${archiveRoot}/README.md"

    set +e
    (
        TMPDIR="${root}/tmp"
        regressionLoadInstallFunctions
        regressionConfigureInstallRefreshFixture "${fixtureDir}"
        scriptIsSafeAbsolutePath() { return 0; }
        downloadRepoArchive() { mkdir -p "$2" && command cp -R "${archiveRoot}" "$2/"; }
        writeModuleManifest() { printf 'new-manifest\n' >"$1"; }

        writeScriptModuleRefs "${newRef}"
        [[ "$(<"${SCRIPT_REF_FILE}")" == "${newRef}" ]]
        [[ "$(<"${SCRIPT_EXPECTED_REF_FILE}")" == "${newRef}" ]]
        printf '1111111111111111111111111111111111111111\n' >"${SCRIPT_REF_FILE}"
        printf '1111111111111111111111111111111111111111\n' >"${SCRIPT_EXPECTED_REF_FILE}"
        writeScriptModuleRefs() { printf '%s\n' "$1" >"${SCRIPT_REF_FILE}"; return 1; }

        refreshScriptModules "${newRef}"
    ) >"${root}/output.log" 2>&1
    local status=$?
    set -e

    [[ "${status}" -ne 0 ]]
    grep -q '完整安装包替换失败，已恢复旧模块' "${root}/output.log"
    [[ "$(<"${fixtureDir}/shell/marker")" == "old-shell" ]]
    [[ "$(<"${fixtureDir}/README.md")" == "old-readme" ]]
    [[ "$(<"${fixtureDir}/.padm-module-manifest")" == "old-manifest" ]]
    [[ "$(<"${fixtureDir}/.padm-ref")" == "1111111111111111111111111111111111111111" ]]
    [[ "$(<"${fixtureDir}/.padm-entry-ref")" == "1111111111111111111111111111111111111111" ]]
    [[ ! -e "${fixtureDir}/.padm-update-backup" ]]
)

runNoThirdPartyQrServiceRegression() {
    ! grep -R "api.qrserver.com" \
        "${PROJECT_ROOT}/shell/core" \
        "${PROJECT_ROOT}/shell/subscription"
}

runInstallRefreshDownloadBoundsRegression() (
    set -euo pipefail

    runInstallDownloadCountFailureRegression || return 1
    local root="${TMP_DIR}/install-refresh-download-bounds"
    local archiveRoot="${root}/archive"
    local curlLog="${root}/curl.log"
    local wgetLog="${root}/wget.log"
    local downloadTool=curl
    local refResponse fallbackRef
    local expectedRef=1234567890abcdef1234567890abcdef12345678
    local REPO_REF_URL=https://example.invalid/commits/main

    mkdir -p "${archiveRoot}/padm-main/shell/core" "${root}/tmp"
    printf '#!/usr/bin/env bash\n' >"${archiveRoot}/padm-main/install.sh"
    printf '# bootstrap fixture\n' >"${archiveRoot}/padm-main/shell/core/bootstrap.sh"
    printf '#!/usr/bin/env bash\n' >"${archiveRoot}/padm-main/shell/validate_install.sh"

    TMPDIR="${root}/tmp"
    regressionLoadInstallFunctions

    command() {
        if [[ "$1" == -v ]]; then
            case "$2" in
            curl|wget) [[ "$2" == "${downloadTool}" || "${downloadTool}" == both ]]; return ;;
            esac
        fi
        builtin command "$@"
    }
    installRefreshDownloadFixtureReply() {
        if [[ "$1" != "${REPO_REF_URL}" ]]; then
            tar -cz -C "${archiveRoot}" padm-main
            return
        fi
        case "${refResponse}" in
        sha) printf '%s' "${expectedRef}" ;;
        short) printf '%s' "${expectedRef:0:39}" ;;
        newline) printf '%s\n' "${expectedRef}" ;;
        nonhex) printf '%sg' "${expectedRef:0:39}" ;;
        json) printf '{\n  "sha": "%s"\n}\n' "${expectedRef}" ;;
        multiline) printf '%s\nextra\n' "${expectedRef}" ;;
        failed) printf '%s' "${expectedRef}"; return 7 ;;
        esac
    }
    assertRemoteRefRequest() {
        grep -Fxq -- "${REPO_REF_URL}" "$1" || return 1
        grep -FxA 1 -- '--header' "$1" |
            grep -Fxq 'Accept: application/vnd.github.sha'
    }
    assertRemoteRefFixture() {
        local requestLog=$1 actualRef
        refResponse=sha
        actualRef=$(fetchRemoteRef) || return 1
        [[ "${actualRef}" == "${expectedRef}" ]] || return 1
        assertRemoteRefRequest "${requestLog}" || return 1
        for refResponse in short newline nonhex json multiline failed; do
            if actualRef=$(fetchRemoteRef); then
                printf '错误接受远程引用响应：%s / %s\n' "${downloadTool}" "${refResponse}" >&2
                return 1
            fi
            [[ -z "${actualRef}" ]] || return 1
        done
        ! compgen -G "${TMPDIR}/padm-ref.*" >/dev/null
    }
    curl() {
        local outputFile=
        local url=${!#}
        printf '%s\n' "$@" >"${curlLog}"
        while [[ $# -gt 0 ]]; do
            if [[ "$1" == "-o" && $# -ge 2 ]]; then
                outputFile=$2
                break
            fi
            shift
        done
        [[ -n "${outputFile}" ]] || return 1
        if [[ "${downloadTool}" == both && "${url}" == "${REPO_REF_URL}" ]]; then
            printf '%s' "${expectedRef:0:12}" >"${outputFile}"
            return 7
        fi
        installRefreshDownloadFixtureReply "${url}" >"${outputFile}"
    }
    downloadRepoArchive "https://example.invalid/padm.tar.gz" "${root}/curl-extract"
    grep -q -- '--connect-timeout' "${curlLog}"
    grep -q -- '--max-time' "${curlLog}"
    grep -q -- '--max-filesize' "${curlLog}"
    assertRemoteRefFixture "${curlLog}" || return 1

    downloadTool=wget
    wget() {
        printf '%s\n' "$@" >"${wgetLog}"
        installRefreshDownloadFixtureReply "${!#}"
    }
    timeout() {
        shift 3
        "$@"
    }
    downloadRepoArchive "https://example.invalid/padm.tar.gz" "${root}/wget-extract"
    grep -q -- '-T' "${wgetLog}"
    grep -q -- '-t' "${wgetLog}"
    grep -q -- '-qO-' "${wgetLog}"
    assertRemoteRefFixture "${wgetLog}" || return 1

    # curl 下载中断后，wget 须以相同的 Accept 头重新获取完整提交 ID。
    downloadTool=both
    refResponse=sha
    : >"${curlLog}"
    : >"${wgetLog}"
    fallbackRef=$(fetchRemoteRef) || return 1
    [[ "${fallbackRef}" == "${expectedRef}" ]] || return 1
    assertRemoteRefRequest "${curlLog}" || return 1
    assertRemoteRefRequest "${wgetLog}" || return 1
    ! compgen -G "${TMPDIR}/padm-ref.*" >/dev/null || return 1
    downloadTool=wget

    wget() { head -c 32 /dev/zero; }
    if scriptDownloadUrlToFileBounded "https://example.invalid/oversized" "${root}/oversized" 16; then
        return 1
    fi
    [[ "$(wc -c <"${root}/oversized" | tr -d ' ')" == "17" ]]

    (
        # 入口尚未加载 runtime，必须用独立 PATH 程序验证真实下载总预算。
        local fixture="${root}/standalone" mode downloadMode budget caseRoot bin tool
        local started status workerPid workerState failed=0
        local bashPath wgetDefinition
        bashPath=$(type -P bash)
        wgetDefinition=$(declare -f scriptDownloadUrlToFileBounded)
        mkdir -p "${fixture}/programs"
        cat >"${fixture}/programs/wget" <<'EOF'
#!/bin/bash
printf started >"${PADM_BOOTSTRAP_DOWNLOAD_CASE}/wget.started"
printf '%s\n' "${BASHPID}" >"${PADM_BOOTSTRAP_DOWNLOAD_CASE}/wget.pid"
if [[ "${PADM_BOOTSTRAP_DOWNLOAD_MODE}" == trickle ]]; then
    trap '' TERM
    for ((chunk=0; chunk < 20; chunk++)); do
        printf x
        sleep 0.2
    done
else
    printf payload
fi
EOF
        cat >"${fixture}/programs/curl" <<'EOF'
#!/bin/bash
sleep 1.2
exit 7
EOF
        chmod +x "${fixture}/programs/wget" "${fixture}/programs/curl"
        for mode in trickle spent missing-timeout missing-tools invalid:0 invalid:-1 invalid:bad invalid:01 invalid:1000000000; do
            downloadMode=${mode%%:*}
            budget=1
            [[ "${downloadMode}" != invalid ]] || budget=${mode#*:}
            caseRoot="${fixture}/${mode//:/-}"
            bin="${caseRoot}/bin"
            mkdir -p "${bin}"
            for tool in head wc sleep; do
                ln -s "$(type -P "${tool}")" "${bin}/${tool}"
            done
            [[ "${downloadMode}" == missing-timeout ]] || ln -s "$(type -P timeout)" "${bin}/timeout"
            [[ "${downloadMode}" == missing-tools ]] || ln -s "${fixture}/programs/wget" "${bin}/wget"
            [[ "${downloadMode}" != spent ]] || ln -s "${fixture}/programs/curl" "${bin}/curl"
            printf unchanged >"${caseRoot}/target"
            started=$(date +%s%N)
            if ! BASH_ENV= PATH="${bin}" PADM_BOOTSTRAP_DOWNLOAD_CASE="${caseRoot}" \
                PADM_BOOTSTRAP_DOWNLOAD_MODE="${downloadMode}" "${bashPath}" --noprofile --norc -c '
                    set -uo pipefail
                    eval "$1"
                    ! declare -F padmRunCancelableCommand >/dev/null || exit 2
                    status=0
                    scriptDownloadUrlToFileBounded fixture "$2/target" 1024 "$3" || status=$?
                    printf "%s\n" "${status}" >"$2/status"
                ' _ "${wgetDefinition}" "${caseRoot}" "${budget}" >"${caseRoot}/stdout" 2>"${caseRoot}/stderr"; then
                printf 'bootstrap standalone fixture failed: %s\n' "${mode}" >&2
                failed=$((failed + 1))
                continue
            fi
            status=$(<"${caseRoot}/status")
            if [[ "${downloadMode}" == missing-tools ]]; then
                [[ "${status}" == 127 ]] && continue
            elif [[ "${status}" == 1 ]]; then
                case "${downloadMode}" in
                trickle)
                    workerPid=$(<"${caseRoot}/wget.pid")
                    workerState=$(ps -o stat= -p "${workerPid}" 2>/dev/null || true)
                    if [[ "${workerState}" != *[RS]* &&
                        $(( ($(date +%s%N) - started) / 1000000 )) -lt 3800 ]]; then
                        continue
                    fi
                    kill -KILL "${workerPid}" 2>/dev/null || true
                    ;;
                spent)
                    [[ ! -e "${caseRoot}/wget.started" ]] && continue
                    ;;
                missing-timeout)
                    [[ ! -e "${caseRoot}/wget.started" ]] &&
                        grep -q '缺少 timeout' "${caseRoot}/stderr" && continue
                    ;;
                invalid)
                    [[ "$(<"${caseRoot}/target")" == unchanged &&
                        ! -e "${caseRoot}/wget.started" ]] && continue
                    ;;
                esac
            fi
            printf 'bootstrap download budget escaped: %s status=%s\n' "${mode}" "${status}" >&2
            failed=$((failed + 1))
        done
        [[ "${failed}" == 0 ]]
    )
)

runInstallDownloadCountFailureRegression() (
    local root="${TMP_DIR}/install-download-count-failure" mode failure status
    set +o pipefail
    mkdir -p "${root}"
    regressionLoadInstallFunctions
    for mode in curl wget; do
        for failure in empty complete invalid; do
            (
                command() {
                    if [[ "$1" == -v ]]; then
                        case "$2" in
                        curl) [[ "${mode}" == curl ]]; return ;;
                        wget) [[ "${mode}" == wget ]]; return ;;
                        esac
                    fi
                    builtin command "$@"
                }
                curl() {
                    local target
                    while [[ $# -gt 0 ]]; do
                        if [[ "$1" == -o ]]; then target=$2; break; fi
                        shift
                    done
                    printf payload >"${target}"
                }
                wget() { printf payload; }
                timeout() { shift 3; "$@"; }
                wc() {
                    case "${failure}" in
                    complete) command wc "$@" || return $? ;;
                    invalid) printf 'invalid\n'; return 0 ;;
                    esac
                    return 1
                }
                status=0
                scriptDownloadUrlToFileBounded fixture "${root}/${mode}-${failure}" 16 || status=$?
                [[ "${status}" == 1 ]]
            ) || return 1
        done
    done
)

runInstallEnsureModulesRegression() (
    local fixtureDir marker beforeManifest shellRc
    local latestRef=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    local expectedRef=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
    fixtureDir="${TMP_DIR}/install-entry"
    marker="${fixtureDir}/refresh-called"
    regressionLoadInstallFunctions
    regressionCreateInstallModuleFixture "${fixtureDir}"
    regressionConfigureInstallRefreshFixture "${fixtureDir}"
    printf 'old-ref\n' >"${fixtureDir}/.padm-ref"

    unset PADM_SKIP_REMOTE_REF_CHECK PADM_FORCE_SCRIPT_MODULE_REFRESH PADM_SCRIPT_MODULE_REF
    refreshScriptModules() {
        printf '%s\n' "$1" >"${marker}"
        printf '%s\n' "$1" >"${SCRIPT_REF_FILE}"
        printf '%s\n' "$1" >"${SCRIPT_EXPECTED_REF_FILE}"
        regressionCreateInstallModuleFixture "${SCRIPT_DIR}"
        writeModuleManifest "${SCRIPT_MANIFEST_FILE}"
    }
    fetchRemoteRef() { return 1; }
    if ensureScriptModules; then
        return 1
    fi
    [[ ! -e "${marker}" ]] || return 1

    rm -f "${fixtureDir}/shell/core/bootstrap.sh"
    if ensureScriptModules; then
        return 1
    fi
    [[ ! -e "${marker}" ]] || return 1

    rm -f "${marker}"
    mkdir -p "${fixtureDir}/shell/core"
    touch "${fixtureDir}/shell/core/bootstrap.sh"
    fetchRemoteRef() { printf 'new-ref\n'; }
    if ensureScriptModules; then
        return 1
    fi
    [[ ! -e "${marker}" ]] || return 1

    fetchRemoteRef() { printf '%s\n' "${latestRef}"; }
    ensureScriptModules || return 1
    [[ -f "${marker}" && "$(<"${marker}")" == "${latestRef}" ]] || return 1
    [[ -f "${SCRIPT_EXPECTED_REF_FILE}" && "$(<"${SCRIPT_EXPECTED_REF_FILE}")" == "${latestRef}" ]] || return 1

    rm -f "${marker}"
    ensureScriptModules || return 1
    [[ ! -e "${marker}" ]] || return 1

    printf '%s\n' "${expectedRef}" >"${fixtureDir}/.padm-entry-ref"
    printf '%s\n' "${latestRef}" >"${fixtureDir}/.padm-ref"
    rm -f "${marker}"
    ensureScriptModules || return 1
    [[ -f "${marker}" && "$(<"${marker}")" == "${expectedRef}" ]] || return 1

    printf '%s\n' "${expectedRef}" >"${fixtureDir}/.padm-entry-ref"
    printf '%s\n' "${expectedRef}" >"${fixtureDir}/.padm-ref"
    rm -f "${marker}"
    PADM_SKIP_REMOTE_REF_CHECK=1
    rm -f "${SCRIPT_MANIFEST_FILE}"
    if ensureScriptModules; then
        return 1
    fi
    [[ ! -e "${marker}" ]] || return 1

    unset PADM_SKIP_REMOTE_REF_CHECK

    rm -f "${marker}" "${fixtureDir}/.padm-entry-ref"
    rm -f "${fixtureDir}/shell/core/bootstrap.sh"
    ensureScriptModules || return 1
    [[ -f "${marker}" && "$(<"${marker}")" == "${latestRef}" ]] || return 1

    # 强制刷新也验证目标提交与回归保护，不复用已就绪模块跳过用户要求。
    rm -f "${marker}"
    if PADM_FORCE_SCRIPT_MODULE_REFRESH=1 PADM_SCRIPT_MODULE_REF=invalid ensureScriptModules; then
        return 1
    fi
    [[ ! -e "${marker}" ]] || return 1
    if PADM_FORCE_SCRIPT_MODULE_REFRESH=1 PADM_SCRIPT_MODULE_REF="${latestRef}" \
        PADM_REGRESSION_PROTECT_WORKTREE=1 PADM_REGRESSION_WORKTREE_ROOT="${fixtureDir}" ensureScriptModules; then
        return 1
    fi
    [[ ! -e "${marker}" ]] || return 1
    PADM_FORCE_SCRIPT_MODULE_REFRESH=1 PADM_SCRIPT_MODULE_REF="${latestRef}" ensureScriptModules || return 1
    [[ -f "${marker}" && "$(<"${marker}")" == "${latestRef}" ]] || return 1

    # 真实刷新在下载失败时退出；原清单和提交标记不得改变。
    beforeManifest=$(<"${SCRIPT_MANIFEST_FILE}")
    shellRc=0
    (
        regressionLoadInstallFunctions
        downloadRepoArchive() { return 1; }
        PADM_FORCE_SCRIPT_MODULE_REFRESH=1 PADM_SCRIPT_MODULE_REF="${expectedRef}" ensureScriptModules
    ) >"${fixtureDir}/failed-refresh.log" 2>&1 || shellRc=$?
    [[ "${shellRc}" == 1 && "$(<"${SCRIPT_MANIFEST_FILE}")" == "${beforeManifest}" &&
        "$(<"${SCRIPT_REF_FILE}")" == "${latestRef}" && "$(<"${SCRIPT_EXPECTED_REF_FILE}")" == "${latestRef}" &&
        ! -e "${fixtureDir}/.padm-update-backup" ]] || return 1
    scriptModulesReady
)

runAliasInstallSameTargetRegression() (
    local fixtureDir outputLog cpLog
    fixtureDir="${TMP_DIR}/alias-install-same-target"
    outputLog="${fixtureDir}/output.log"
    cpLog="${fixtureDir}/cp.log"
    mkdir -p "${fixtureDir}"
    cat >"${fixtureDir}/install.sh" <<'EOF'
#!/usr/bin/env bash
ensureScriptModules() { :; }
EOF

    SCRIPT_DIR="${fixtureDir}"
    PADM_INSTALL_DIR="${fixtureDir}"
    HOME="${fixtureDir}/home"
    mkdir -p "${HOME}"

    (
        cp() { printf 'cp %s\n' "$*" >>"${cpLog}"; command cp "$@"; }
        chmod() { :; }
        ln() { :; }
        aliasInstall
    ) >"${outputLog}" 2>&1

    [[ ! -s "${outputLog}" ]]
    [[ ! -e "${cpLog}" ]]
    [[ "$(<"${fixtureDir}/mode")" == "native" ]]

)

runDeploymentModeContractRegression() (
    set -euo pipefail
    local root="${TMP_DIR}/deployment-mode-contract"
    local nativeRoot="${root}/native"
    local dockerRoot="${root}/docker"
    local dockerFixture=none
    local processPid= readyFile="${root}/process.ready" attempt

    trap '[[ -z "${processPid}" ]] || { kill "${processPid}" 2>/dev/null || true; wait "${processPid}" 2>/dev/null || true; }' EXIT

    export PADM_NATIVE_INSTALL_DIR="${nativeRoot}"
    export PADM_DOCKER_INSTALL_DIR="${dockerRoot}"

    docker() {
        [[ "$1" == "ps" ]] || return 1
        if [[ "${dockerFixture}" == "project" && "$*" == *"label=io.padm.project=padm-docker"* ]]; then
            printf 'padm-project-container\n'
        elif [[ "${dockerFixture}" == "compose" && "$*" == *"label=com.docker.compose.project=padm-docker"* ]]; then
            printf 'padm-compose-container\n'
        fi
    }

    [[ "$(padmDeploymentModeAtRoot "${nativeRoot}")" == "missing" ]]
    [[ "$(padmNativeDeploymentState)" == "absent" ]]

    mkdir -p "${nativeRoot}" "${root}/isolated"
    # 真实 chroot 进程在不同根目录使用同名配置路径，不应误判宿主原生安装。
    python3 - "${readyFile}" "${root}/isolated" "${nativeRoot}/xray" <<'PY' &
import ctypes
import os
import signal
import sys

ready = open(sys.argv[1], "w")
os.chroot(sys.argv[2])
os.chdir("/")
if ctypes.CDLL(None).prctl(15, b"xray", 0, 0, 0) != 0:
    raise RuntimeError("cannot set fixture process name")
ready.write("ready\n")
ready.close()
signal.pause()
PY
    processPid=$!
    for ((attempt = 0; attempt < 100; attempt++)); do
        [[ -s "${readyFile}" ]] && break
        kill -0 "${processPid}" 2>/dev/null || return 1
        sleep 0.01
    done
    [[ -s "${readyFile}" && "$(pgrep -x xray)" == "${processPid}" ]]
    if padmNativeManagedProcessActive; then return 1; fi
    [[ "$(padmNativeDeploymentState)" == "absent" ]]
    mkdir -p "${root}/isolated${nativeRoot}/xray"
    if padmNativeManagedProcessActive; then return 1; fi
    kill "${processPid}"
    wait "${processPid}" 2>/dev/null || true
    processPid=
    rm -f "${readyFile}"

    # 外部二进制读取真正宿主受管目录仍属于原生冲突，不能按进程命名空间一概忽略。
    python3 - "${readyFile}" "${nativeRoot}/xray" <<'PY' &
import ctypes
import signal
import sys

if ctypes.CDLL(None).prctl(15, b"xray", 0, 0, 0) != 0:
    raise RuntimeError("cannot set fixture process name")
with open(sys.argv[1], "w") as ready:
    ready.write("ready\n")
signal.pause()
PY
    processPid=$!
    for ((attempt = 0; attempt < 100; attempt++)); do
        [[ -s "${readyFile}" ]] && break
        kill -0 "${processPid}" 2>/dev/null || return 1
        sleep 0.01
    done
    [[ -s "${readyFile}" ]]
    padmNativeManagedProcessActive
    [[ "$(padmNativeDeploymentState)" == "active" ]]
    kill "${processPid}"
    wait "${processPid}" 2>/dev/null || true
    processPid=

    # 原生可执行文件即使命令行隐藏安装路径，仍用真实 inode 识别。
    mkdir -p "${nativeRoot}/xray"
    cp "$(command -v sleep)" "${nativeRoot}/xray/xray"
    bash -c 'exec -a core-worker "$1" 120' _ "${nativeRoot}/xray/xray" &
    processPid=$!
    for ((attempt = 0; attempt < 100; attempt++)); do
        [[ "/proc/${processPid}/exe" -ef "${nativeRoot}/xray/xray" ]] && break
        kill -0 "${processPid}" 2>/dev/null || return 1
        sleep 0.01
    done
    padmNativeManagedProcessActive
    [[ "$(padmNativeDeploymentState)" == "active" ]]
    kill "${processPid}"
    wait "${processPid}" 2>/dev/null || true
    processPid=
    rm -rf "${nativeRoot}"

    mkdir -p "${nativeRoot}"
    printf '#!/usr/bin/env bash\n' >"${nativeRoot}/install.sh"
    [[ "$(padmNativeDeploymentState)" == "installed" ]]
    printf 'native\n' >"${nativeRoot}/mode"
    [[ "$(padmDeploymentMode native)" == "native" ]]
    [[ "$(padmNativeDeploymentState)" == "installed" ]]
    printf 'docker\n' >"${nativeRoot}/mode"
    [[ "$(padmNativeDeploymentState)" == "ambiguous" ]]
    printf 'native\nextra\n' >"${nativeRoot}/mode"
    [[ "$(padmDeploymentMode native)" == "invalid" ]]

    rm -rf "${nativeRoot}"
    mkdir -p "${nativeRoot}"
    printf 'legacy-ref\n' >"${nativeRoot}/.padm-ref"
    [[ "$(padmNativeDeploymentState)" == "installed" ]]
    padmNativeManagedServiceActive() { return 0; }
    [[ "$(padmNativeDeploymentState)" == "active" ]]

    [[ "$(padmDockerDeploymentState)" == "absent" ]]
    mkdir -p "${dockerRoot}"
    printf 'native\n' >"${dockerRoot}/mode"
    printf '{}\n' >"${dockerRoot}/deployment.json"
    [[ "$(padmDockerDeploymentState)" == "ambiguous" ]]
    printf 'invalid\n' >"${dockerRoot}/mode"
    [[ "$(padmDockerDeploymentState)" == "ambiguous" ]]
    printf 'docker\n' >"${dockerRoot}/mode"
    [[ "$(padmDockerDeploymentState)" == "installed" ]]
    rm -f "${dockerRoot}/mode"
    printf '{"schema_version":1,"mode":"docker","compose":{"project":"padm-docker"}}\n' >"${dockerRoot}/deployment.json"
    [[ "$(padmDockerDeploymentState)" == "installed" ]]
    (
        jq() { return 127; }
        [[ "$(padmDockerDeploymentState)" == "ambiguous" ]]
    )
    printf '{}\n' >"${dockerRoot}/deployment.json"
    [[ "$(padmDockerDeploymentState)" == "ambiguous" ]]
    : >"${dockerRoot}/deployment.json"
    [[ "$(padmDockerDeploymentState)" == "ambiguous" ]]

    rm -rf "${dockerRoot}"
    dockerFixture=project
    [[ "$(padmDockerDeploymentState)" == "active" ]]
    dockerFixture=compose
    [[ "$(padmDockerDeploymentState)" == "active" ]]
)

runDeploymentSchemaContractRegression() (
    set -euo pipefail
    local schema="${PROJECT_ROOT}/docker/contracts/deployment.schema.json"

    jq -e '
      ."$schema" == "https://json-schema.org/draft/2020-12/schema" and
      ."$id" == "urn:padm:deployment:1" and
      .type == "object" and .additionalProperties == false and
      ((.required | sort) == ([
        "schema_version", "mode", "padm_version", "bundle_version", "manifest",
        "compose", "core", "listeners", "images", "formats",
        "previous_manifest_sha256", "host_integrations"
      ] | sort)) and
      .properties.schema_version.const == 1 and
      .properties.mode.const == "docker" and
      .properties.compose.properties.project.const == "padm-docker" and
      ((.properties.images.required | sort) == (["xray", "sing-box", "nginx", "ops", "net"] | sort)) and
      ((.properties.listeners.items.required | sort) == ([
        "service", "public_port", "container_port", "transport", "address_families"
      ] | sort)) and
      ((.properties.host_integrations.items.required | sort) == ([
        "type", "profile", "firewall_rules", "devices", "schedules", "settings"
      ] | sort)) and
      ."$defs".port.minimum == 1 and ."$defs".port.maximum == 65535 and
      ."$defs".image.properties.index_digest.pattern == "^sha256:[a-f0-9]{64}$"
    ' "${schema}" >/dev/null
)

runNativeInstallDockerGuardRegression() (
    set -euo pipefail
    local root="${TMP_DIR}/native-install-docker-guard"
    local sourceDir="${root}/source"
    local targetDir="${root}/target"
    local dockerRoot="${root}/docker"
    local packageMutationLog="${root}/package-mutation.log"
    local subscriptionMutationLog="${root}/subscription-mutation.log"
    local commandStatus=0

    mkdir -p "${sourceDir}/shell" "${sourceDir}/documents" "${sourceDir}/assets" "${targetDir}" "${dockerRoot}"
    cat >"${sourceDir}/install.sh" <<'EOF'
#!/usr/bin/env bash
ensureScriptModules() { :; }
EOF
    printf 'keep\n' >"${targetDir}/sentinel"
    printf 'docker\n' >"${dockerRoot}/mode"

    export PADM_DOCKER_INSTALL_DIR="${dockerRoot}"
    SCRIPT_DIR="${sourceDir}"
    PADM_INSTALL_DIR="${targetDir}"
    HOME="${root}/home"
    mkdir -p "${HOME}"
    docker() { return 0; }

    beginPackageInstallTransaction() { : >"${packageMutationLog}"; }
    regressionExpectFailure installTools fixture
    [[ ! -e "${packageMutationLog}" ]]

    regressionExpectFailure aliasInstall
    [[ "$(<"${targetDir}/sentinel")" == "keep" ]]
    [[ ! -e "${targetDir}/mode" ]]

    set +e
    (
        eval "$(awk '/^handleScriptCommand\(\)/,/^}/' "${PROJECT_ROOT}/install.sh")"
        cronName=InstallSubscription
        mkdirTools() { : >"${subscriptionMutationLog}"; }
        installSubscribe() { : >"${subscriptionMutationLog}"; }
        handleScriptCommand
    ) >/dev/null 2>&1
    commandStatus=$?
    set -e
    [[ "${commandStatus}" -eq 1 ]]
    [[ ! -e "${subscriptionMutationLog}" ]]
    [[ "$(<"${dockerRoot}/mode")" == "docker" ]]
)

runAliasInstallModeMarkerRollbackRegression() (
    set -euo pipefail
    local root="${TMP_DIR}/alias-install-mode-rollback"
    local sourceDir="${root}/source"
    local targetDir="${root}/target"

    mkdir -p "${sourceDir}/shell" "${sourceDir}/documents" "${sourceDir}/assets" "${targetDir}/shell"
    cat >"${sourceDir}/install.sh" <<'EOF'
#!/usr/bin/env bash
ensureScriptModules() { :; }
EOF
    printf 'new\n' >"${sourceDir}/shell/sentinel"
    printf 'old\n' >"${targetDir}/shell/sentinel"
    printf 'old-install\n' >"${targetDir}/install.sh"

    SCRIPT_DIR="${sourceDir}"
    PADM_INSTALL_DIR="${targetDir}"
    PADM_DOCKER_INSTALL_DIR="${root}/docker"
    HOME="${root}/home"
    mkdir -p "${HOME}"
    docker() { return 0; }

    (
        eval "$(declare -f commitGeneratedFile | sed '1s/^commitGeneratedFile/originalCommitGeneratedFile/')"
        commitGeneratedFile() {
            [[ "$2" != "${targetDir}/mode" ]] || return 71
            originalCommitGeneratedFile "$@"
        }
        chmod() { :; }
        ln() { :; }
        regressionExpectFailure aliasInstall
    )

    [[ "$(<"${targetDir}/shell/sentinel")" == "old" ]]
    [[ "$(<"${targetDir}/install.sh")" == "old-install" ]]
    [[ ! -e "${targetDir}/mode" ]]
)

runAliasInstallRejectsUnsafeTargetRegression() (
    (
        set -euo pipefail
        local root="${TMP_DIR}/alias-install-unsafe-target"
        local sourceDir="${root}/source"
        local targetDir="${root}/unsafe-target"
        mkdir -p "${sourceDir}/shell" "${sourceDir}/documents" "${sourceDir}/assets" "${targetDir}/shell"
        cat >"${sourceDir}/install.sh" <<'EOF'
#!/usr/bin/env bash
ensureScriptModules() { :; }
EOF
        printf 'keep\n' >"${targetDir}/shell/sentinel"

        SCRIPT_DIR="${sourceDir}"
        PADM_INSTALL_DIR="unsafe-target"
        HOME="${root}/home"
        mkdir -p "${HOME}"
        cd "${root}"

        (
            cp() { :; }
            chmod() { :; }
            ln() { :; }
            ! aliasInstall
        )

        [[ -f "${targetDir}/shell/sentinel" ]]

    )
)

runAliasInstallRejectsUnsafeHomeFallbackRegression() (
    (
        set -euo pipefail
        local root="${TMP_DIR}/alias-install-unsafe-home"
        local sourceDir="${root}/source"
        local targetDir="${root}/target"
        mkdir -p "${sourceDir}" "${targetDir}"
        cat >"${root}/install.sh" <<'EOF'
#!/usr/bin/env bash
ensureScriptModules() { :; }
EOF

        SCRIPT_DIR="${sourceDir}"
        PADM_INSTALL_DIR="${targetDir}"
        HOME="."
        cd "${root}"

        (
            cp() { :; }
            chmod() { :; }
            ln() { :; }
            aliasInstall || true
        )

        [[ -f "${root}/install.sh" ]]

    )
)

runInstallModulePathsRegression() (
    local outputList moduleTmpRoot fixtureDir
    outputList="${TMP_DIR}/install-module-paths.txt"
    moduleTmpRoot="${TMP_DIR}/install-module-paths-tmp"
    fixtureDir="${TMP_DIR}/install-entry-manifest"
    mkdir -p "${moduleTmpRoot}"
    regressionCreateInstallModuleFixture "${fixtureDir}"
    (
        TMPDIR="${moduleTmpRoot}"
        regressionLoadInstallFunctions
        SCRIPT_DIR="${PROJECT_ROOT}"
        SCRIPT_MANIFEST_FILE="${TMP_DIR}/install-module-paths-manifest"
        SCRIPT_EXPECTED_REF_FILE="${TMP_DIR}/install-module-paths-entry-ref"
        SCRIPT_REF_FILE="${TMP_DIR}/install-module-paths-ref"
        modulePaths
    ) | sort >"${outputList}"
    grep -q '^install\.sh$' "${outputList}"
    grep -q '^README\.md$' "${outputList}"
    grep -q '^documents/' "${outputList}"
    grep -q '^assets/' "${outputList}"
    grep -q '^shell/core/bootstrap\.sh$' "${outputList}"
    grep -q '^shell/core/fail2ban\.sh$' "${outputList}"
    grep -q '^shell/validate_install\.sh$' "${outputList}"
    grep -q '^shell/core/menu\.sh$' "${outputList}"
    grep -q '^shell/subscription/wireguard_control\.sh$' "${outputList}"
    ! grep -q '^REQUIRED_MODULE_PATHS' "${PROJECT_ROOT}/install.sh"
    (
        TMPDIR="${moduleTmpRoot}"
        regressionLoadInstallFunctions
        regressionConfigureInstallRefreshFixture "${fixtureDir}"
        writeModuleManifest "${SCRIPT_MANIFEST_FILE}"
        scriptModulesReady >/dev/null
        printf '# changed\n' >>"${fixtureDir}/install.sh"
        ! scriptModulesReady >/dev/null
    )
    ! find "${moduleTmpRoot}" -maxdepth 1 -type f -name 'padm-modules.*' -print -quit | grep -q .
)

runInstallModuleManifestCompleteRegression() {
    local fixtureDir moduleTmpRoot oldTmpDir
    fixtureDir="${TMP_DIR}/install-module-manifest-complete"
    moduleTmpRoot="${TMP_DIR}/install-module-manifest-complete-tmp"
    oldTmpDir="${TMPDIR:-}"
    mkdir -p "${moduleTmpRoot}"
    regressionCreateInstallModuleFixture "${fixtureDir}"
    (
        TMPDIR="${moduleTmpRoot}"
        regressionLoadInstallFunctions
        regressionConfigureInstallRefreshFixture "${fixtureDir}"
        writeModuleManifest "${SCRIPT_MANIFEST_FILE}"
        awk '$2 != "shell/core/version.sh"' "${SCRIPT_MANIFEST_FILE}" >"${SCRIPT_MANIFEST_FILE}.tmp"
        mv "${SCRIPT_MANIFEST_FILE}.tmp" "${SCRIPT_MANIFEST_FILE}"
        ! scriptModulesReady >/dev/null
    )
    if [[ -n "${oldTmpDir}" ]]; then export TMPDIR="${oldTmpDir}"; else unset TMPDIR; fi
    runInstallModuleEnumerationFailureRegression || return 1
    runInstallModuleCountFailureRegression || return 1
    runInstallModuleHashFailureRegression
}

runInstallModuleCountFailureRegression() (
    local fixtureDir="${TMP_DIR}/install-module-count-failure" failure extra
    set +o pipefail
    regressionCreateInstallModuleFixture "${fixtureDir}"
    for extra in 1 2 3 4 5; do printf fixture >"${fixtureDir}/assets/${extra}"; done
    regressionLoadInstallFunctions
    regressionConfigureInstallRefreshFixture "${fixtureDir}"
    writeModuleManifest "${SCRIPT_MANIFEST_FILE}" || return 1
    for failure in empty complete spaced; do
        (
            wc() {
                if [[ "${failure}" == spaced ]]; then
                    local count
                    count=$(command wc "$@") || return $?
                    printf '%s %s\n' "${count:0:1}" "${count:1}"
                    return 0
                fi
                [[ "${failure}" != complete ]] || command wc "$@" || return $?
                return 1
            }
            ! moduleManifestReady "${SCRIPT_MANIFEST_FILE}" || return 1
        ) || return 1
    done
)

runInstallModuleEnumerationFailureRegression() (
    local fixtureDir="${TMP_DIR}/install-module-enumeration-failure" failingTool
    regressionCreateInstallModuleFixture "${fixtureDir}"
    regressionLoadInstallFunctions
    regressionConfigureInstallRefreshFixture "${fixtureDir}"
    writeModuleManifest "${SCRIPT_MANIFEST_FILE}" || return 1
    for failingTool in grep sed find sort; do
        (
            case "${failingTool}" in
            grep) grep() { command grep "$@"; return 2; } ;;
            sed) sed() { command sed "$@"; return 1; } ;;
            find) find() { command find "$@"; return 1; } ;;
            sort) sort() { command sort "$@"; return 1; } ;;
            esac
            ! scriptModuleFilesPresent || return 1
            ! moduleManifestReady "${SCRIPT_MANIFEST_FILE}" || return 1
            ! writeModuleManifest "${fixtureDir}/failed-manifest" || return 1
        ) || return 1
    done
)

runInstallModuleHashFailureRegression() (
    local fixtureDir="${TMP_DIR}/install-module-hash-failure" failure
    set +o pipefail
    regressionCreateInstallModuleFixture "${fixtureDir}"
    regressionLoadInstallFunctions
    regressionConfigureInstallRefreshFixture "${fixtureDir}"
    writeModuleManifest "${SCRIPT_MANIFEST_FILE}" || return 1
    for failure in empty complete invalid; do
        (
            sha256sum() {
                case "${failure}" in
                complete) command sha256sum "$@" || return $? ;;
                invalid) printf 'invalid  %s\n' "$1"; return 0 ;;
                esac
                return 1
            }
            ! moduleManifestReady "${SCRIPT_MANIFEST_FILE}" || return 1
            ! writeModuleManifest "${fixtureDir}/failed-manifest" || return 1
        ) || return 1
    done
)

runInstallModuleManifestRequiresSha256Regression() {
    local fixtureDir moduleTmpRoot oldPath oldTmpDir
    fixtureDir="${TMP_DIR}/install-module-manifest-requires-sha256"
    moduleTmpRoot="${TMP_DIR}/install-module-manifest-requires-sha256-tmp"
    oldPath="${PATH}"
    oldTmpDir="${TMPDIR:-}"
    mkdir -p "${moduleTmpRoot}" "${fixtureDir}/missing-bin"
    regressionCreateInstallModuleFixture "${fixtureDir}"
    (
        TMPDIR="${moduleTmpRoot}"
        regressionLoadInstallFunctions
        regressionConfigureInstallRefreshFixture "${fixtureDir}"
        PATH="${fixtureDir}/missing-bin"
        hash -r
        ! writeModuleManifest "${SCRIPT_MANIFEST_FILE}"
        ! moduleManifestReady "${SCRIPT_MANIFEST_FILE}"
    )
    PATH="${oldPath}"
    if [[ -n "${oldTmpDir}" ]]; then export TMPDIR="${oldTmpDir}"; else unset TMPDIR; fi
}

runSubscribeNginxLocationPatternRegression() {
    local strictPattern='location ~ "^/s/(clashMeta|default|clashMetaProfiles|sing-box|sing-box_profiles)/([A-Fa-f0-9]{32})$" {'
    grep -qF "${strictPattern}" "${PROJECT_ROOT}/shell/subscription/subscription.sh"
    grep -qF "${strictPattern}" "${PROJECT_ROOT}/shell/subscription/wireguard_control.sh"
    grep -A3 -F "${strictPattern}" "${PROJECT_ROOT}/shell/subscription/subscription.sh" | grep -qF 'access_log off;'
    grep -A3 -F "${strictPattern}" "${PROJECT_ROOT}/shell/subscription/wireguard_control.sh" | grep -qF 'access_log off;'
    ! grep -qF 'location ~ ^/s/(clashMeta|default|clashMetaProfiles|sing-box|sing-box_profiles)/(.*) {' "${PROJECT_ROOT}/shell/subscription/subscription.sh"
    ! grep -qF 'location ~ ^/s/(clashMeta|default|clashMetaProfiles|sing-box|sing-box_profiles)/(.*) {' "${PROJECT_ROOT}/shell/subscription/wireguard_control.sh"
}

runInstallEarlyCapabilityListRegression() {
    local outputFile
    outputFile="${TMP_DIR}/install-early-capability-list.txt"
    (
        eval "$(awk '
            /^installEarlyCapabilityRegistry\(\)/ { capture = 1 }
            /^installHandleEarlyCapabilityListArgs "\$@"/ { capture = 0 }
            capture { print }
        ' "${PROJECT_ROOT}/install.sh")"
        installHandleEarlyCapabilityListArgs --list-protocols
    ) >"${outputFile}"
    grep -q '^1[[:space:]]\+VLESS Reality Vision[[:space:]]\+node[[:space:]]\+recommended' "${outputFile}"
    grep -q '^2[[:space:]]\+VLESS Reality XHTTP[[:space:]]\+node[[:space:]]\+recommended' "${outputFile}"
    grep -q '^31[[:space:]]\+TUIC[[:space:]]\+node[[:space:]]\+advanced' "${outputFile}"
    ! grep -q 'padm 管理面板' "${outputFile}"
}

runInstallMenuRecommendedIdsRegression() {
    grep -q 'customXrayInstall 1 domain' "${PROJECT_ROOT}/shell/core/menu.sh"
    grep -q 'customXrayInstall 2' "${PROJECT_ROOT}/shell/core/menu.sh"
    grep -q 'customSingBoxInstall 5' "${PROJECT_ROOT}/shell/core/menu.sh"
    grep -q 'selectCoreType=1' "${PROJECT_ROOT}/shell/core/menu.sh"
    grep -q 'selectCoreType=2' "${PROJECT_ROOT}/shell/core/menu.sh"
    ! grep -q 'customXrayInstall 7 domain' "${PROJECT_ROOT}/shell/core/menu.sh"
    ! grep -q 'customXrayInstall 12' "${PROJECT_ROOT}/shell/core/menu.sh"
    ! grep -q 'customSingBoxInstall 10' "${PROJECT_ROOT}/shell/core/menu.sh"
}

runValidateInstallLoadsRuntimeRegression() {
    grep -q 'shell/core/runtime\.sh' "${PROJECT_ROOT}/shell/validate_install.sh"
    (
        eval "$(awk '/^check_service_manager\(\)/,/^}/' "${PROJECT_ROOT}/shell/validate_install.sh")"
        command() {
            if [[ "$1" == "-v" && "$2" == "systemctl" ]]; then
                return 1
            fi
            if [[ "$1" == "-v" && "$2" == "rc-service" ]]; then
                return 0
            fi
            builtin command "$@"
        }
        check_command() { printf '%s\n' "$1"; }
        [[ "$(check_service_manager)" == "rc-service" ]]
    )
}

runValidateInstallTempRootStaysInParentShellRegression() {
    ! grep -q 'root=$(validate_tmp_root)' "${PROJECT_ROOT}/shell/validate_install.sh"
    grep -q 'validate_tmp_root >/dev/null' "${PROJECT_ROOT}/shell/validate_install.sh"
}

runAliasInstallMetadataCopyRegression() (
    local sourceDir targetDir dockerRoot chmodLog shortcutLog shortcutOutput
    local realityLibraryLine=$'custom.example.com:443\tcustom.example.com\tCustom Target\tscanner\tno\t192.0.2.80\tAS64500\tExampleNet\tsame_asn\tA\tyes\t4096\tyes\t1234567890\tpreserve across update'
    sourceDir="${TMP_DIR}/alias-install-source"
    targetDir="${TMP_DIR}/alias-install-target"
    dockerRoot="${TMP_DIR}/alias-install-docker-root"
    chmodLog="${TMP_DIR}/alias-install-chmod.log"
    shortcutLog="${TMP_DIR}/alias-install-shortcut.log"
    shortcutOutput="${TMP_DIR}/alias-install-shortcut.out"
    mkdir -p "${sourceDir}/shell" "${sourceDir}/documents" "${sourceDir}/assets" "${targetDir}"
    cat >"${sourceDir}/install.sh" <<'EOF'
#!/usr/bin/env bash
ensureScriptModules() { :; }
EOF
    printf 'shell\n' >"${sourceDir}/shell/marker"
    printf 'docs\n' >"${sourceDir}/documents/marker"
    printf 'assets\n' >"${sourceDir}/assets/marker"
    printf 'readme\n' >"${sourceDir}/README.md"
    printf 'manifest\n' >"${sourceDir}/.padm-module-manifest"
    printf 'local-ref\n' >"${sourceDir}/.padm-ref"
    printf 'expected-ref\n' >"${sourceDir}/.padm-entry-ref"
    printf '%s\n' "${realityLibraryLine}" >"${targetDir}/reality_targets_results.tsv"

    SCRIPT_DIR="${sourceDir}"
    PADM_INSTALL_DIR="${targetDir}"
    PADM_DOCKER_INSTALL_DIR="${dockerRoot}"
    HOME="${TMP_DIR}/alias-install-home"
    mkdir -p "${HOME}"

    (
        chmod() { :; }
        ln() { :; }
        aliasInstall
    )

    cmp -s "${sourceDir}/.padm-module-manifest" "${targetDir}/.padm-module-manifest"
    cmp -s "${sourceDir}/README.md" "${targetDir}/README.md"
    cmp -s "${sourceDir}/.padm-ref" "${targetDir}/.padm-ref"
    cmp -s "${sourceDir}/.padm-entry-ref" "${targetDir}/.padm-entry-ref"
    [[ "$(<"${targetDir}/mode")" == "native" ]]
    [[ ! -e "${dockerRoot}" ]]
    [[ "$(<"${targetDir}/reality_targets_results.tsv")" == "${realityLibraryLine}" ]]

    printf 'old-shell\n' >"${targetDir}/shell/marker"
    printf 'old-docs\n' >"${targetDir}/documents/marker"
    printf 'old-assets\n' >"${targetDir}/assets/marker"
    printf 'old-readme\n' >"${targetDir}/README.md"
    printf 'old-manifest\n' >"${targetDir}/.padm-module-manifest"
    printf 'old-ref\n' >"${targetDir}/.padm-ref"
    printf 'old-entry-ref\n' >"${targetDir}/.padm-entry-ref"
    printf 'old-install\n' >"${targetDir}/install.sh"
    chmod 700 "${targetDir}/install.sh"

    (
        eval "$(declare -f syncInstallDirectoryTree | sed '1s/^syncInstallDirectoryTree/originalSyncInstallDirectoryTree/')"
        chmod() {
            printf '%s\n' "$*" >>"${chmodLog}"
        }
        syncInstallDirectoryTree() {
            if [[ "${2}" == "${targetDir}/documents" ]]; then
                return 71
            fi
            originalSyncInstallDirectoryTree "$@"
        }
        ! aliasInstall
    )

    [[ "$(<"${targetDir}/shell/marker")" == "old-shell" ]]
    [[ "$(<"${targetDir}/documents/marker")" == "old-docs" ]]
    [[ "$(<"${targetDir}/assets/marker")" == "old-assets" ]]
    [[ "$(<"${targetDir}/README.md")" == "old-readme" ]]
    [[ "$(<"${targetDir}/.padm-module-manifest")" == "old-manifest" ]]
    [[ "$(<"${targetDir}/.padm-ref")" == "old-ref" ]]
    [[ "$(<"${targetDir}/.padm-entry-ref")" == "old-entry-ref" ]]
    [[ "$(<"${targetDir}/install.sh")" == "old-install" ]]
    [[ "$(<"${targetDir}/mode")" == "native" ]]
    [[ "$(<"${targetDir}/reality_targets_results.tsv")" == "${realityLibraryLine}" ]]
    grep -Fqx "700 ${targetDir}/install.sh" "${chmodLog}"

    : >"${shortcutLog}"
    if (
        ln() {
            printf '%s\n' "$*" >>"${shortcutLog}"
            return 71
        }
        chmod() { :; }
        aliasInstall
    ) >"${shortcutOutput}" 2>&1; then
        return 1
    fi
    grep -Fqx -- "-s ${targetDir}/install.sh /usr/bin/padm" "${shortcutLog}"
    ! grep -q '快捷方式创建成功' "${shortcutOutput}"

)

runInstallSyncSignalRollbackRegression() (
    local base="${TMP_DIR}/install-sync-signal" root sourceDir targetDir signal phase hadTarget status
    for hadTarget in true false; do
        for phase in backup commit; do
            [[ "${hadTarget}" == true || "${phase}" != backup ]] || continue
            for signal in INT TERM; do
                root="${base}/directory-${hadTarget}-${phase}-${signal}"
                sourceDir="${root}/source" targetDir="${root}/target"
                mkdir -p "${sourceDir}"
                printf 'new\n' >"${sourceDir}/marker"
                if [[ "${hadTarget}" == true ]]; then
                    mkdir -p "${targetDir}"
                    printf 'old\n' >"${targetDir}/marker"
                fi
                status=0
                (
                    mv() {
                        command mv "$@" || return
                        if [[ "${phase}" == backup && "$1" == "${targetDir}" ]] ||
                            [[ "${phase}" == commit && "$2" == "${targetDir}" ]]; then
                            kill -"${signal}" "${BASHPID}"
                        fi
                    }
                    syncInstallDirectoryTree "${sourceDir}" "${targetDir}"
                ) >"${root}/run.log" 2>&1 || status=$?
                [[ "${status}" == "$([[ "${signal}" == TERM ]] && printf 143 || printf 130)" ]] || return 1
                if [[ "${hadTarget}" == true ]]; then
                    [[ -f "${targetDir}/marker" && "$(<"${targetDir}/marker")" == old ]] ||
                        { printf '目录同步中断未恢复旧目录：%s\n' "${root}" >&2; return 1; }
                else
                    [[ ! -e "${targetDir}" ]] || return 1
                fi
                [[ -z "$(find "${root}" -maxdepth 1 -name '.target.padm-*' -print)" ]] || return 1
            done
        done
    done
    for phase in sync-return backup commit; do
      for signal in INT TERM; do
        root="${base}/alias-${phase}-${signal}"
        sourceDir="${root}/source" targetDir="${root}/install"
        mkdir -p "${sourceDir}/shell" "${targetDir}/shell"
        printf '#!/usr/bin/env bash\nensureScriptModules() { :; }\n' >"${sourceDir}/install.sh"
        printf 'new-shell\n' >"${sourceDir}/shell/marker"
        printf 'old-shell\n' >"${targetDir}/shell/marker"
        printf 'old-entry\n' >"${targetDir}/install.sh"
        chmod 700 "${targetDir}/install.sh"
        status=0
        (
            local SCRIPT_DIR="${sourceDir}" PADM_INSTALL_DIR="${targetDir}" PADM_DOCKER_INSTALL_DIR="${root}/docker"
            eval "$(declare -f syncInstallDirectoryTree | sed '1s/^syncInstallDirectoryTree/originalSyncInstallDirectoryTree/')"
            syncInstallDirectoryTree() {
                originalSyncInstallDirectoryTree "$@" || return
                [[ "${phase}" != sync-return || "$2" != "${PADM_INSTALL_DIR}/shell" ]] || kill -"${signal}" "${BASHPID}"
            }
            mv() {
                command mv "$@" || return
                if [[ "${phase}" == backup && "$1" == "${PADM_INSTALL_DIR}/shell" ]] ||
                    [[ "${phase}" == commit && "$2" == "${PADM_INSTALL_DIR}/shell" ]]; then
                    kill -"${signal}" "${BASHPID}"
                fi
            }
            aliasInstall
        ) >"${root}/run.log" 2>&1 || status=$?
        [[ "${status}" == "$([[ "${signal}" == TERM ]] && printf 143 || printf 130)" ]] || return 1
        [[ -f "${targetDir}/shell/marker" && "$(<"${targetDir}/shell/marker")" == old-shell ]] ||
            { printf '整组脚本安装中断未恢复旧模块：%s\n' "${root}" >&2; return 1; }
        [[ "$(<"${targetDir}/install.sh")" == old-entry ]]
        [[ "$(stat -c %a "${targetDir}/install.sh")" == 700 ]]
        [[ ! -e "${targetDir}/mode" ]]
      done
    done
)

runInstallEntrySymlinkPathRegression() {
    local fixtureDir realDir linkDir
    fixtureDir="${TMP_DIR}/install-entry-real"
    mkdir -p "${fixtureDir}/real" "${fixtureDir}/link"
    fixtureDir=$(cd -- "${fixtureDir}" && pwd -P)
    realDir="${fixtureDir}/real"
    linkDir="${fixtureDir}/link"
    printf '#!/usr/bin/env bash\n' >"${realDir}/install.sh"
    (
        eval "$(awk '
            /^resolveScriptPath\(\)/ { capture = 1 }
            /^SCRIPT_PATH=\$\(resolveScriptPath / { capture = 0 }
            capture { print }
        ' "${PROJECT_ROOT}/install.sh")"
        readlink() {
            if [[ "$1" == "${linkDir}/padm-rel" ]]; then
                printf '../real/install.sh\n'
                return 0
            fi
            if [[ "$1" == "${linkDir}/padm-abs" ]]; then
                printf '%s/install.sh\n' "${realDir}"
                return 0
            fi
            return 1
        }
        [[ "$(resolveScriptPath "${realDir}/install.sh")" == "${realDir}/install.sh" ]]
        [[ "$(resolveScriptPath "${linkDir}/padm-rel")" == "${realDir}/install.sh" ]]
        [[ "$(resolveScriptPath "${linkDir}/padm-abs")" == "${realDir}/install.sh" ]]
    )
}

runLocaleEchoContentUnsetPrintNRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/locale.sh"
        output=$(echoContent text "locale-smoke")
        [[ "${output}" == *"locale-smoke"* ]]
        NO_COLOR=1
        output=$(successCard "配置已保存")
        [[ "${output}" == *"执行结果"* && "${output}" == *"配置已保存"* && "${output}" != *$'\033'* ]]
        output=$(progressCard 2 "保存配置" 4)
        [[ "${output}" == $'\n  [2/4] 保存配置' && "${output}" != *"┌"* ]]
        unset NO_COLOR PADM_NO_COLOR
        output=$(successCard "配置已保存")
        [[ "${output}" == *$'\033[32m└'* && "${output}" != *$'\033[K'* ]]
        output=$(warnCard "配置待确认")
        [[ "${output}" == *$'\033[33m└'* ]]
        output=$(errorCard "保存失败")
        [[ "${output}" == *$'\033[1;31m└'* ]]
        output=$(menuClose)
        [[ "${output}" == *$'\033[1;36m└'* ]]
        for colorFlag in PADM_NO_COLOR NO_COLOR; do
            (
                export "${colorFlag}=1"
                uiColorCode() { return 9; }
                [[ "$(uiStyle title marker)" == marker ]]
                printN='prefix:' output=$(echoContent title 'marker\nnext')
                [[ "${output}" == $'prefix:marker\nnext ' ]]
                [[ "$(menuItemWithStyle recommended 2 '标题\n下一行' '描述')" == $'│  2. 标题\n下一行  描述' ]]
                [[ "$(menuReturnItem 0 返回)" == '│  0. 返回' ]]
            )
        done
    )
}

runLocalProtocolLinksRegression() (
    set -euo pipefail
    source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
    local root="${TMP_DIR}/local-protocol-links" configRoot output qrLog unexpectedAction before after link
    local PADM_INSTALL_DIR="${root}/padm"
    configRoot="${root}/xray"
    output="${root}/output"
    qrLog="${root}/qr-input"
    unexpectedAction="${root}/unexpected-action"
    mkdir -p "${configRoot}" "${root}/tmp"
    TMPDIR="${root}/tmp"
    PADM_SUBSCRIBE_LOCAL_DIR="${root}/subscribe_local"
    PADM_SUBSCRIBE_DIR="${root}/subscribe"
    export TMPDIR PADM_SUBSCRIBE_LOCAL_DIR PADM_SUBSCRIBE_DIR
    mkdir -p "${PADM_SUBSCRIBE_LOCAL_DIR}/default" "${PADM_SUBSCRIBE_DIR}/default"
    printf 'old-cache\n' >"${PADM_SUBSCRIBE_LOCAL_DIR}/default/self"
    printf 'old-public\n' >"${PADM_SUBSCRIBE_DIR}/default/token"
    cat >"${configRoot}/07_VLESS_vision_reality_inbounds.json" <<'JSON'
{"inbounds":[{"port":443},{"settings":{"clients":[{"email":"self-vless_reality_vision","id":"11111111-1111-1111-1111-111111111111"},{"email":"sub_guest-vless_reality_vision","id":"22222222-2222-2222-2222-222222222222"}]},"streamSettings":{"realitySettings":{"serverNames":["www.ibm.com"],"publicKey":"public-key","privateKey":"private-key","target":"www.ibm.com:443"}}}]}
JSON
    cat >"${configRoot}/12_VLESS_XHTTP_inbounds.json" <<'JSON'
{"inbounds":[{"port":8443,"settings":{"clients":[{"email":"self-vless_xhttp","id":"11111111-1111-1111-1111-111111111111"}]},"streamSettings":{"realitySettings":{"serverNames":["www.ibm.com"],"publicKey":"public-key","privateKey":"private-key","target":"www.ibm.com:443"},"xhttpSettings":{"path":"/testxHTTP","mode":"auto"}}}]}
JSON
    readInstallType() {
        coreInstallType=1
        configPath="${configRoot}/"
        singBoxConfigPath=
    }
    readConfigHostPathUUID() {
        currentHost= currentPath=test currentCDNAddress= currentDefaultPort=
        xrayVLESSRealityVisionPort=443
        realityEntryHost=203.0.113.10
    }
    readSingBoxConfig() { :; }
    realityStreamPublicPortForProtocol() { :; }
    corePortSubscriptionPort() { printf '%s\n' "${2:-$1}"; }
    echoContent() { printf '%b\n' "$2"; }
    tput() { [[ "$*" == cols ]] || return 1; printf '122\n'; }
    qrencode() {
        [[ "$*" == '-m 2 -t ANSIUTF8' ]] || return 1
        local content
        content=$(cat)
        printf '%s\n' "${content}" >>"${qrLog}"
        printf 'qr-rendered\n'
    }
    runSubscriptionGroupSync() { printf 'sync\n' >>"${unexpectedAction}"; return 99; }
    installSubscribe() { printf 'install\n' >>"${unexpectedAction}"; return 99; }
    serviceQueueApply() { printf 'service\n' >>"${unexpectedAction}"; return 99; }

    # 无域名双协议采用当前配置，排除分享账号，并保持已有产物和配置。
    before=$(find "${configRoot}" "${PADM_SUBSCRIBE_LOCAL_DIR}" "${PADM_SUBSCRIBE_DIR}" -type f -exec sha256sum {} + | sort)
    showLocalProtocolLinks >"${output}"
    [[ ! -e "${unexpectedAction}" ]]
    grep -q 'type=tcp' "${output}"
    grep -q 'type=xhttp' "${output}"
    grep -q '@203.0.113.10:443' "${output}"
    grep -q '@203.0.113.10:8443' "${output}"
    ! grep -q 'sub_guest\|22222222-2222-2222-2222-222222222222' "${output}"
    [[ "$(wc -l <"${qrLog}")" == 2 ]]
    [[ "$(sed -n 's/^    \(vless:\/\/.*\)$/\1/p' "${output}")" == "$(<"${qrLog}")" ]]
    after=$(find "${configRoot}" "${PADM_SUBSCRIBE_LOCAL_DIR}" "${PADM_SUBSCRIBE_DIR}" -type f -exec sha256sum {} + | sort)
    [[ "${before}" == "${after}" ]]
    [[ -z "$(find "${TMPDIR}" -mindepth 1 -print -quit)" ]]

    # 安装输出逐节点复用同一函数，二维码内容与完整链接一致。
    : >"${qrLog}"
    showAccounts >"${output}"
    [[ "$(wc -l <"${qrLog}")" == 3 ]]
    [[ "$(sed -n 's/^    \(vless:\/\/.*\)$/\1/p' "${output}")" == "$(<"${qrLog}")" ]]
    : >"${qrLog}"
    protocolLinkOutputQuiet=true showAccounts >"${output}"
    [[ ! -s "${qrLog}" ]]

    # 编码失败或工具缺失都不丢完整链接。
    link=$(serializeVlessRealityVisionLink 11111111-1111-1111-1111-111111111111 203.0.113.10 443 www.ibm.com public-key "" self none)
    : >"${qrLog}"
    showProtocolShareLink "${link}" >"${output}"
    grep -qF "${link}" "${output}"
    [[ "$(<"${qrLog}")" == "${link}" ]]
    # Worker 成功时，上传仍发送完整协议链接，二维码只编码短地址。
    local shortenerRoot="${root}/shortener"
    local shortenerArgs="${shortenerRoot}/curl-args"
    local shortenerBody="${shortenerRoot}/body"
    local shortenerHeader="${shortenerRoot}/header"
    local shortenerMode="${shortenerRoot}/header-mode"
    mkdir -p "${shortenerRoot}"
    curl() {
        printf '%s\n' "$*" >"${shortenerArgs}"
        local headerFile=
        while (($#)); do
            case "$1" in
            -H)
                case "${2:-}" in
                @*) headerFile=${2#@} ;;
                'Content-Type: text/plain; charset=utf-8') ;;
                *) return 91 ;;
                esac
                shift 2
                ;;
            --data-binary)
                [[ "${2:-}" == @- ]] || return 92
                shift 2
                ;;
            *) shift ;;
            esac
        done
        [[ -n "${headerFile}" && -f "${headerFile}" ]] || return 93
        cat "${headerFile}" >"${shortenerHeader}"
        stat -c '%a' "${headerFile}" >"${shortenerMode}"
        cat >"${shortenerBody}"
        printf '201'
    }
    PADM_QR_SHORTENER_URL=https://short.example.test
    PADM_QR_SHORTENER_API_KEY=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
    export PADM_QR_SHORTENER_URL PADM_QR_SHORTENER_API_KEY
    : >"${qrLog}"
    showProtocolShareLink "${link}" >"${output}"
    local shortLink
    shortLink=$(<"${qrLog}")
    [[ "${shortLink}" =~ ^https://short.example.test/s/[0-9a-f]{32}$ ]]
    [[ "$(<"${shortenerBody}")" == "${link}" ]]
    grep -q -- '--request PUT' "${shortenerArgs}"
    ! grep -qF "${PADM_QR_SHORTENER_API_KEY}" "${shortenerArgs}"
    [[ "$(<"${shortenerHeader}")" == "Authorization: Bearer ${PADM_QR_SHORTENER_API_KEY}" ]]
    [[ "$(<"${shortenerMode}")" == 600 ]]
    [[ -z "$(find "${TMPDIR}" -mindepth 1 -print -quit)" ]]
    # 自动配置使用 JSON 数据读取，重连后无需 source；环境变量仍优先。
    mkdir -p "${PADM_INSTALL_DIR}"
    jq -n --arg url https://short.example.test --arg key "${PADM_QR_SHORTENER_API_KEY}" \
        '{url:$url, api_key:$key}' >"${PADM_INSTALL_DIR}/qr-shortener.json"
    chmod 600 "${PADM_INSTALL_DIR}/qr-shortener.json"
    (
        unset PADM_QR_SHORTENER_URL PADM_QR_SHORTENER_API_KEY
        : >"${qrLog}"
        showProtocolShareLink "${link}" >"${output}"
        [[ "$(<"${qrLog}")" =~ ^https://short.example.test/s/[0-9a-f]{32}$ ]]
        [[ "$(<"${shortenerBody}")" == "${link}" ]]
        [[ -z "${PADM_QR_SHORTENER_URL:-}${PADM_QR_SHORTENER_API_KEY:-}" ]]
    )
    : >"${qrLog}"
    PADM_QR_SHORTENER_URL=https://override.example.test showProtocolShareLink "${link}" >"${output}"
    [[ "$(<"${qrLog}")" =~ https://override.example.test/s/[0-9a-f]{32}$ ]]
    (
        unset PADM_QR_SHORTENER_URL PADM_QR_SHORTENER_API_KEY
        warnCard() { printf '%s\n' "$*"; }
        curl() { printf 'unexpected-upload\n' >>"${unexpectedAction}"; return 99; }
        chmod 644 "${PADM_INSTALL_DIR}/qr-shortener.json"
        : >"${qrLog}"
        showProtocolShareLink "${link}" >"${output}"
        [[ "$(<"${qrLog}")" == "${link}" && ! -e "${unexpectedAction}" ]]
        grep -q '短链接配置不可用' "${output}"
        printf '$(touch %s)\n' "${unexpectedAction}" >"${PADM_INSTALL_DIR}/qr-shortener.json"
        chmod 600 "${PADM_INSTALL_DIR}/qr-shortener.json"
        : >"${qrLog}"
        showProtocolShareLink "${link}" >"${output}"
        [[ "$(<"${qrLog}")" == "${link}" && ! -e "${unexpectedAction}" ]]
        grep -q '短链接配置不可用' "${output}"
    )
    rm -f -- "${PADM_INSTALL_DIR}/qr-shortener.json"
    # 已发布的订阅 URL 不得上传成另一条文本 URL。
    local subscriptionUrl=https://subscribe.example.test/s/default/token
    curl() { printf 'unexpected-upload\n' >>"${unexpectedAction}"; return 99; }
    : >"${qrLog}"
    release=debian showSubscriptionUrlCard "订阅" self "${subscriptionUrl}" >"${output}"
    [[ "$(<"${qrLog}")" == "${subscriptionUrl}" && ! -e "${unexpectedAction}" ]]
    grep -qF '管理员 · 订阅' "${output}"
    release=alpine showSubscriptionUrlCard "订阅" sub_guest "${subscriptionUrl}" >"${output}"
    ! grep -qF '管理员 · 订阅' "${output}"
    # 非 HTTPS 地址和换行密钥必须在发请求前拒绝。
    PADM_QR_SHORTENER_URL=http://short.example.test \
        regressionExpectStatus 1 subscribeOutputCreateShortLink "${link}"
    PADM_QR_SHORTENER_API_KEY=$'invalid\nheader' \
        regressionExpectStatus 1 subscribeOutputCreateShortLink "${link}"
    [[ ! -e "${unexpectedAction}" ]]
    warnCard() { printf '%s\n' "$*"; }
    curl() { cat >/dev/null; printf '302'; }
    : >"${qrLog}"
    showProtocolShareLink "${link}" >"${output}"
    [[ "$(<"${qrLog}")" == "${link}" ]]
    grep -q '短链接生成失败' "${output}"
    curl() { return 22; }
    : >"${qrLog}"
    showProtocolShareLink "${link}" >"${output}"
    [[ "$(<"${qrLog}")" == "${link}" ]]
    grep -q '短链接生成失败' "${output}"
    [[ -z "$(find "${TMPDIR}" -mindepth 1 -print -quit)" ]]
    unset PADM_QR_SHORTENER_URL PADM_QR_SHORTENER_API_KEY
    unset -f curl
    (
        # 按可见列数判断，ANSI 转义序列不占宽度，超宽时不得折行输出。
        warnCard() { printf '%s\n' "$@"; }
        qrencode() { cat >/dev/null; printf '\033[47m▀▄█ \033[40m    \033[0m\n'; }
        tput() { printf '8\n'; }
        showProtocolShareLink "${link}" >"${output}"
        grep -q $'\033\\[47m' "${output}"
        ! grep -q '二维码超过显示宽度' "${output}"
        tput() { printf '7\n'; }
        showProtocolShareLink "${link}" >"${output}"
        grep -q '需要 8 列' "${output}"
        ! grep -q $'\033\\[47m' "${output}"
        grep -qF "${link}" "${output}"
        tput() { return 1; }
        COLUMNS=7 showProtocolShareLink "${link}" >"${output}"
        grep -q '需要 8 列' "${output}"
        COLUMNS=invalid showProtocolShareLink "${link}" >"${output}"
        grep -q $'\033\\[47m' "${output}"
        qrencode() { cat >/dev/null; printf '%81s\n' ''; }
        tput() { printf '122\n'; }
        showProtocolShareLink "${link}" >"${output}"
        grep -q '最多显示 80 列' "${output}"
        grep -qF "${link}" "${output}"
    )
    qrencode() { return 1; }
    warnCard() { printf '%s\n' "$1"; }
    showProtocolShareLink "${link}" >"${output}"
    grep -qF "${link}" "${output}"
    grep -q '二维码生成失败' "${output}"
    (
        command() {
            [[ "$*" != '-v qrencode' ]] || return 1
            builtin command "$@"
        }
        showProtocolShareLink "${link}" >"${output}"
        grep -qF "${link}" "${output}"
        grep -q '二维码不可用' "${output}"
    )

    showAccounts() { return 1; }
    regressionExpectStatus 1 showLocalProtocolLinks >"${output}"
    [[ -z "$(find "${TMPDIR}" -mindepth 1 -print -quit)" ]]
    showAccounts() { initSubscribeLocalConfig; }
    statusCard() { printf '%s\n' "$1"; }
    showLocalProtocolLinks >"${output}"
    grep -q '当前没有可用的本机自用协议链接' "${output}"
    [[ -z "$(find "${TMPDIR}" -mindepth 1 -print -quit)" ]]
)

runShortlinkWorkerRegression() {
    npm ci --prefix "${PROJECT_ROOT}/tools/shortlink-worker" --ignore-scripts --no-audit --no-fund
    node "${PROJECT_ROOT}/tools/shortlink-worker/worker.test.mjs"
}

runShortlinkDeployScriptRegression() {
    bash "${PROJECT_ROOT}/tools/shortlink-worker/deploy.test.sh"
}

runShowAccountsOptionalStepRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        readInstallType() { return 0; }
        readInstallProtocolType() { currentInstallProtocolType=; return 0; }
        readConfigHostPathUUID() { return 0; }
        readSingBoxConfig() { return 0; }
        initSubscribeLocalConfig() { return 0; }
        showVlessTcpAccounts() { return 0; }
        showVlessWsAccounts() { return 0; }
        showTrojanGrpcAccounts() { return 0; }
        showVmessWsAccounts() { return 0; }
        showTrojanAccounts() { return 0; }
        showVlessGrpcAccounts() { return 0; }
        showHysteriaAccounts() { return 0; }
        showVlessRealityAccounts() { return 0; }
        showVlessRealityGrpcAccounts() { return 0; }
        showTuicAccounts() { return 0; }
        showNaiveAccounts() { return 0; }
        showVmessHTTPUpgradeAccounts() { return 0; }
        showVlessRealityXHTTPAccounts() { return 0; }
        showAnyTlsAccounts() { return 0; }
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/subscription/accounts.sh"
        showAccounts >/dev/null
        initSubscribeLocalConfig() { return 1; }
        if showAccounts >/dev/null 2>&1; then
            return 1
        fi
    )
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local callLog="${TMP_DIR}/account-display-first-failure.log"
        configPath="${TMP_DIR}/account-display-first-failure/"
        currentDefaultPort=443
        singBoxVLESSVisionPort=
        : >"${callLog}"
        currentProtocolHas() { [[ "$1" == "27" ]]; }
        subscribeSectionTitle() { return 0; }
        subscribeAccountTitle() { return 0; }
        subscriptionAccountProfile() {
            if [[ "$1" == *first* ]]; then
                printf 'first\037id-first\037\037\037\037\037\n'
            else
                printf 'second\037id-second\037\037\037\037\037\n'
            fi
        }
        jq() {
            if [[ " $* " == *" -c "* ]]; then
                printf '%s\n' '{"email":"first","id":"id-first"}' '{"email":"second","id":"id-second"}'
            else
                printf '[]\n'
            fi
        }
        defaultBase64Code() {
            printf '%s\n' "$3" >>"${callLog}"
            [[ "$3" != "first" ]]
        }
        if showVlessTcpAccounts >/dev/null 2>&1; then
            return 1
        fi
        [[ "$(<"${callLog}")" == "first" ]]
    )
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        while IFS='|' read -r protocolId _; do
            subscriptionAccountDisplayFunction "${protocolId}" >/dev/null
        done < <(protocolCapabilityRegistry | awk -F'|' '$3 == "node" { print }')
    )
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        readInstallType() { return 0; }
        readInstallProtocolType() { return 0; }
        readConfigHostPathUUID() { return 0; }
        readSingBoxConfig() { return 0; }
        initSubscribeLocalConfig() { return 0; }
        currentProtocolHas() { return 0; }
        protocolCapabilityRegistry() { printf '%s\n' '999|Missing output mapping|node'; }
        subscriptionAccountDisplayFunction() { return 1; }
        if showAccounts >/dev/null 2>&1; then
            return 1
        fi

        currentHost=example.com
        if defaultBase64Code unsupported 443 safe-user safe-id "" "" >/dev/null 2>&1; then
            return 1
        fi
    )
}

runSubscriptionAccountPortFallbackRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local root="${TMP_DIR}/subscription-account-port-fallback"
        local captureLog="${root}/capture.log"
        mkdir -p "${root}"
        mkdir -p "${root}/config" "${root}/missing"
        : >"${root}/config/28_trojan_TCP_direct_inbounds.json"
        : >"${captureLog}"
        configPath="${root}/config/"
        singBoxConfigPath="${root}/missing/"
        currentHost=example.com
        currentProtocolHas() { [[ "$1" == "27" || "$1" == "28" ]]; }
        subscribeSectionTitle() { return 0; }
        subscribeAccountTitle() { return 0; }
        defaultBase64Code() {
            printf '%s|%s\n' "$1" "$2" >>"${captureLog}"
        }
        jq() {
            case "$*" in
            *02_VLESS_TCP_inbounds.json*)
                printf '{"email":"vless-user","id":"vless-id"}\n'
                ;;
            *28_trojan_TCP_direct_inbounds.json*)
                printf '{"email":"trojan-user","password":"trojan-pass"}\n'
                ;;
            *)
                command jq "$@"
                ;;
            esac
        }

        coreInstallType=1
        currentDefaultPort=443
        singBoxVLESSVisionPort=10890
        singBoxTrojanPort=10990
        showVlessTcpAccounts
        showTrojanAccounts
        grep -qx 'vlesstcp|443' "${captureLog}"
        grep -qx 'trojan|443' "${captureLog}"
        [[ "$(grep -c '^trojan|' "${captureLog}")" == "1" ]]

        : >"${captureLog}"
        coreInstallType=2
        currentDefaultPort=
        showVlessTcpAccounts
        showTrojanAccounts
        grep -qx 'vlesstcp|10890' "${captureLog}"
        grep -qx 'trojan|10990' "${captureLog}"
    )
}

runDualCoreSharedProtocolDispatchRegression() (
    set -euo pipefail
    source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
    source "${PROJECT_ROOT}/shell/subscription/accounts_protocols.sh"
    local root="${TMP_DIR}/dual-core-shared-protocols" log="${TMP_DIR}/dual-core-shared-protocols.log"
    mkdir -p "${root}/xray" "${root}/sing-box"
    : >"${log}"
    for file in 07_VLESS_vision_reality_inbounds.json 28_trojan_TCP_direct_inbounds.json; do
        printf '{"inbounds":[]}\n' >"${root}/xray/${file}"
        printf '{"inbounds":[]}\n' >"${root}/sing-box/${file}"
    done
    configPath="${root}/xray/"; singBoxConfigPath="${root}/sing-box/"
    coreInstallType=1; currentDefaultPort=443; singBoxTrojanPort=24443
    xrayVLESSRealityVisionPort=443; singBoxVLESSRealityVisionPort=14443
    currentCDNAddress=example.com; currentPath=padm
    currentProtocolHas() { [[ "$1" == 1 || "$1" == 28 ]]; }
    subscribeSectionTitle() { :; }; subscribeAccountTitle() { :; }
    subscriptionAccountProfile() { printf 'user\037id\037password\037user\037user\037id\n'; }
    defaultBase64Code() { printf '%s|%s\n' "$1" "$2" >>"${log}"; }
    realityStreamPublicPortForProtocol() { :; }
    jq() {
        case "$*" in
        *07_VLESS_vision_reality_inbounds.json*) printf '{"email":"user","id":"id"}\n' ;;
        *28_trojan_TCP_direct_inbounds.json*) printf '{"email":"user","password":"password"}\n' ;;
        *) command jq "$@" ;;
        esac
    }
    showVlessRealityAccounts; showTrojanAccounts
    [[ "$(grep -c '^vlessReality|' "${log}")" == 2 ]]
    [[ "$(grep -c '^trojan|' "${log}")" == 2 ]]
    grep -qx 'vlessReality|443' "${log}"; grep -qx 'vlessReality|14443' "${log}"
    grep -qx 'trojan|443' "${log}"; grep -qx 'trojan|24443' "${log}"
)

runInitSubscribeLocalConfigCleansAllFormatsRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local root="${TMP_DIR}/subscribe-local-cleanup"
        export PADM_SUBSCRIBE_LOCAL_DIR="${root}/subscribe_local"
        mkdir -p "${PADM_SUBSCRIBE_LOCAL_DIR}/default" "${PADM_SUBSCRIBE_LOCAL_DIR}/clashMeta" "${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box"
        printf '%s\n' old-default >"${PADM_SUBSCRIBE_LOCAL_DIR}/default/main"
        printf '%s\n' old-clash >"${PADM_SUBSCRIBE_LOCAL_DIR}/clashMeta/main"
        printf '[]\n' >"${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box/main"
        cleanDirectoryContent() {
            local targetPath=$1
            mkdir -p "${targetPath}"
            find "${targetPath}" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
        }
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/subscription/subscription.sh"
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/subscription/output.sh"
        initSubscribeLocalConfig
        [[ ! -e "${PADM_SUBSCRIBE_LOCAL_DIR}/default/main" ]]
        [[ ! -e "${PADM_SUBSCRIBE_LOCAL_DIR}/clashMeta/main" ]]
        [[ ! -e "${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box/main" ]]

        local cleanCalls=0
        cleanDirectoryContent() {
            cleanCalls=$((cleanCalls + 1))
            [[ "${cleanCalls}" != "1" ]]
        }
        if initSubscribeLocalConfig >/dev/null 2>&1; then
            return 1
        fi
        [[ "${cleanCalls}" == "1" ]]

        local appendCalls=
        appendDefaultSubscribeLine() { appendCalls=default; return 1; }
        appendClashMetaSubscribeBlock() { appendCalls=clash; return 0; }
        appendSingBoxSubscribeLocalConfig() { appendCalls=sing-box; return 0; }
        if appendStandardTLSSubscribeOutputs user default clash filter; then
            return 1
        fi
        [[ "${appendCalls}" == "default" ]]
    )
}

runSubscriptionSyncPathSafetyRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local rootRel="${TMP_DIR}/subscription-sync-path-safety"
        local root
        local safeSourceRel
        local safeLocalRel
        local safePublicRel
        local safeConfigRel
        local relativeConfigRel
        local safeLocal
        local safePublic
        local safeConfig
        local backupDir
        local configBackupDir
        local restoreConfigBackupDir
        local originalRelativeConfig
        local status
        local tmpRootAbs

        mkdir -p "${rootRel}"
        root=$(cd -- "${rootRel}" && pwd -P)
        tmpRootAbs=$(cd -- "${TMP_DIR}" && pwd -P)
        safeSourceRel="${rootRel}/safe-source"
        safeLocalRel="${rootRel}/safe-local"
        safePublicRel="${rootRel}/safe-public"
        safeConfigRel="${rootRel}/safe-config"
        relativeConfigRel="${rootRel}/relative-config"
        safeLocal="${root}/safe-local"
        safePublic="${root}/safe-public"
        safeConfig="${root}/safe-config"
        mkdir -p "${safeSourceRel}" "${safeLocalRel}/default" "${safeLocalRel}/clashMeta" "${safeLocalRel}/sing-box" "${safePublicRel}/default" "${safeConfigRel}" "${relativeConfigRel}"
        printf 'safe\n' >"${safeSourceRel}/file"
        printf 'local\n' >"${safeLocalRel}/default/user"
        printf 'public\n' >"${safePublicRel}/default/user"
        printf '{"inbounds":[{"settings":{"clients":[{"email":"sub_safe-main"}]}}]}\n' >"${safeConfigRel}/02_VLESS_TCP_inbounds.json"
        printf '{"inbounds":[{"settings":{"clients":[{"email":"sub_relative-main"}]}}]}\n' >"${relativeConfigRel}/02_VLESS_TCP_inbounds.json"

        regressionExpectFailure subscriptionSyncBackupPath "relative-source" "${root}/backup" local

        padmCreateTempPath backupDir -d "${TMP_DIR}/subscription-sync-path-safety-backup.XXXXXX"
        printf 'dir\n' >"${backupDir}/local.exists"
        mkdir -p "${backupDir}/local/default"
        printf 'backup\n' >"${backupDir}/local/default/user"

        regressionExpectFailure subscriptionSyncRestoreBackupPath "relative-target" "${backupDir}" local

        (
            cd -- "${root}"
            TMPDIR="${tmpRootAbs}"
            configPath="relative-config/"
            singBoxConfigPath=
            originalRelativeConfig=$(<"${root}/relative-config/02_VLESS_TCP_inbounds.json")
            subscriptionSyncCreateConfigBackups configBackupDir
            [[ -f "${configBackupDir}/manifest" ]]
            grep -q $'\t'"${root}/relative-config/02_VLESS_TCP_inbounds.json" "${configBackupDir}/manifest"
            padmCreateTempPath restoreConfigBackupDir -d "${tmpRootAbs}/subscription-sync-config-restore-backup.XXXXXX"
            printf '{"inbounds":[]}\n' >"${restoreConfigBackupDir}/000000.json"
            printf '%s\t%s\n' "${restoreConfigBackupDir}/000000.json" "relative-config/02_VLESS_TCP_inbounds.json" >"${restoreConfigBackupDir}/manifest"
            regressionExpectFailure subscriptionSyncRestoreConfigBackups "${restoreConfigBackupDir}"
            [[ "$(<"${root}/relative-config/02_VLESS_TCP_inbounds.json")" == "${originalRelativeConfig}" ]]
            padmRemoveCleanupPath "${restoreConfigBackupDir}"
            padmRemoveCleanupPath "${configBackupDir}"
        )

        PADM_SUBSCRIBE_LOCAL_DIR="${safeLocal}"
        PADM_SUBSCRIBE_DIR="${safePublic}"
        subscriptionSyncCreateSubscribeOutputBackups backupDir
        [[ -d "${backupDir}" ]]
        padmRemoveCleanupPath "${backupDir}"
    )
}

runSubscriptionSyncConfigRestoreRejectsDirectoryTargetRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local root="${TMP_DIR}/subscription-sync-config-directory-target"
        local backupDir
        local targetFile="${root}/safe-config/02_VLESS_TCP_inbounds.json"
        local status

        mkdir -p "${root}/safe-config" "${targetFile}"
        configPath="${root}/safe-config/"
        singBoxConfigPath=
        padmCreateTempPath backupDir -d "${TMP_DIR}/subscription-sync-config-directory-target-backup.XXXXXX"
        printf '{"inbounds":[]}\n' >"${backupDir}/000000.json"
        printf '%s\t%s\n' "${backupDir}/000000.json" "${targetFile}" >"${backupDir}/manifest"

        regressionExpectFailure subscriptionSyncRestoreConfigBackups "${backupDir}"
        [[ -d "${targetFile}" ]]
        [[ ! -e "${targetFile}/000000.json" ]]
        padmRemoveCleanupPath "${backupDir}"
    )
}

runSubscriptionSyncCreateLocalApplyBackupsRollbackRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local root="${TMP_DIR}/subscription-sync-create-local-apply-backups-rollback"
        local configBackupDir=
        local outputBackupDir=
        local expectedConfigBackup="${root}/created-config-backup"
        local status

        mkdir -p "${root}"
        subscriptionSyncCreateConfigBackups() {
            local resultVar=$1
            mkdir -p "${expectedConfigBackup}" || return 1
            printf -v "${resultVar}" '%s' "${expectedConfigBackup}"
        }
        subscriptionSyncCreateSubscribeOutputBackups() {
            return 1
        }

        regressionExpectFailure subscriptionSyncCreateLocalApplyBackups configBackupDir outputBackupDir
        [[ -z "${configBackupDir}" ]]
        [[ -z "${outputBackupDir}" ]]
        [[ ! -e "${expectedConfigBackup}" ]]
    )
}

runStateReadersClearStaleValuesRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/state.sh"
        local root="${TMP_DIR}/state-readers-clear-stale-values"

        mkdir -p "${root}/home" "${root}/nginx" "${root}/probe" "${root}/tls"
        HOME="${root}/home"
        currentHost=missing.example.com
        domain=
        installedDNSAPIStatus=true
        readAcmeTLS
        [[ -z "${installedDNSAPIStatus}" ]]

        nginxConfigPath="${root}/nginx/"
        PADM_TLS_DIR="${root}/tls"
        subscribePort=39778
        subscribeDomain=stale.example.com
        subscribeType=https
        readNginxSubscribe
        [[ -z "${subscribePort}" && -z "${subscribeDomain}" && -z "${subscribeType}" ]]
        [[ "${subscribeConfigState}" == "missing" ]]

        currentHost=reality.example.com
        cat >"${root}/nginx/subscribe.conf" <<EOF
server {
    listen 39778 ssl;
    server_name subscribe.example.com;
    ssl_certificate ${root}/tls/subscribe.example.com.crt;
    ssl_certificate_key ${root}/tls/subscribe.example.com.key;
    location ~ sing-box_profiles { }
}
EOF
        readNginxSubscribe
        [[ "${subscribeConfigState}" == "valid" ]]
        [[ "${subscribeDomain}" == "subscribe.example.com" && "${subscribePort}" == "39778" && "${subscribeType}" == "https" ]]

        sed -i 's/listen 39778 ssl;/listen 39778;/' "${root}/nginx/subscribe.conf"
        if readNginxSubscribe; then
            return 1
        fi
        [[ "${subscribeConfigState}" == "invalid" ]]

        rm -f "${root}/nginx/subscribe.conf"
        readNginxSubscribe
        [[ "${subscribeConfigState}" == "missing" ]]
        [[ -z "${subscribePort}" && -z "${subscribeDomain}" && -z "${subscribeType}" ]]

        cat >"${root}/probe/09_tuic_inbounds.json" <<'JSON'
{"inbounds":[{"listen_port":443}]}
JSON
        (
            cd -- "${root}/probe"
            coreInstallType=2
            configPath=
            singBoxConfigPath=
            currentInstallProtocolType=",9,"
            frontingType=09_tuic_inbounds
            singBoxVLESSWSPort=8443
            singBoxVMessHTTPUpgradePort=9443
            readInstallProtocolType
            [[ "${currentInstallProtocolType}" == "," && -z "${frontingType}" ]]
            [[ -z "${singBoxVLESSWSPort}${singBoxVMessHTTPUpgradePort}" ]]
        )

        mkdir -p "${root}/xray conf"
        cat >"${root}/xray conf/12_VLESS_XHTTP_inbounds.json" <<'JSON'
{"inbounds":[{"port":12606,"settings":{"clients":[{"id":"xhttp-user"}]},"streamSettings":{"network":"xhttp","security":"reality","xhttpSettings":{"path":"/savedxHTTP"},"realitySettings":{"target":"xhttp-target.example:443","serverNames":["xhttp-sni.example"],"privateKey":"private-key","publicKey":"public-key"}}}]}
JSON
        (
            cd -- "${root}/xray conf"
            coreInstallType=1
            configPath="${root}/xray conf/"
            singBoxConfigPath=
            readInstallProtocolType
            [[ "${realityTargetHost}" == "xhttp-target.example" ]]
            [[ "${realityTargetPort}" == "443" ]]
            [[ "${realitySNI}" == "xhttp-sni.example" ]]
            [[ "${xrayVLESSRealityXHTTPSNI}" == "xhttp-sni.example" ]]
            [[ "${currentRealityPublicKey}" == "public-key" ]]
            [[ "${currentRealityPrivateKey}" == "private-key" ]]
            local auxiliaryConfigPath="${root}/auxiliary sing-box conf/"
            mkdir -p "${auxiliaryConfigPath}"
            cat >"${auxiliaryConfigPath}08_VLESS_vision_gRPC_inbounds.json" <<'JSON'
{"inbounds":[{"listen_port":24443,"users":[{"uuid":"grpc-user-b"}],"tls":{"server_name":"grpc-b.example","reality":{"private_key":"private-key-b","handshake":{"server":"grpc-target-b.example","server_port":443}}}}]}
JSON
            printf 'publicKey:public-key-b\n' >"${auxiliaryConfigPath}reality_key"
            singBoxConfigPath="${auxiliaryConfigPath}"
            readInstallProtocolType
            [[ "${singBoxVLESSRealityGRPCPort}" == 24443 && "${singBoxVLESSRealityPublicKey}" == public-key-b ]] || return 1
            [[ "${currentRealityPrivateKey}" == private-key && "${currentRealityPublicKey}" == public-key ]] || return 1
            readConfigHostPathUUID
            [[ "${currentUUID}" == xhttp-user && "${currentPath}" == saved ]]
            [[ "${xrayVLESSRealityXHTTPort}" == 12606 ]]
            jq -e '.[0].id == "xhttp-user"' <<<"${currentClients}" >/dev/null
            printf '%s\n' '{"inbounds":[{"port":12443},{"settings":{"clients":[{"id":"vision-user"}]}}]}' >"${configPath}07_VLESS_vision_reality_inbounds.json"
            currentInstallProtocolType=",1,"
            readConfigHostPathUUID
            [[ "${currentUUID}" == vision-user && "${xrayVLESSRealityVisionPort}" == 12443 ]]
            jq -e '.[0].id == "vision-user"' <<<"${currentClients}" >/dev/null
        )

        mkdir -p "${root}/sing-box conf" "${root}/nginx conf"
        printf '%s\n' '{"inbounds":[{"listen_port":31306,"users":[{"uuid":"upgrade-user"}],"transport":{"type":"httpupgrade","path":"/padmhttp"}}]}' >"${root}/sing-box conf/11_VMess_HTTPUpgrade_inbounds.json"
        printf '%s\n' 'server {' 'listen 24443 so_keepalive=on ssl;http2 on;' 'server_name upgrade.example.com;' '}' >"${root}/nginx conf/sing_box_VMess_HTTPUpgrade.conf"
        (
            coreInstallType=1
            configPath="${root}/xray conf/"
            singBoxConfigPath="${root}/sing-box conf/"
            nginxConfigPath="${root}/nginx conf/"
            getPublicIP() { printf '192.0.2.1\n'; }
            readInstallProtocolType
            [[ -z "${frontingType}" && "${singBoxVMessHTTPUpgradePort}" == 24443 ]]
            singBoxVMessHTTPUpgradePath=/stale
            readConfigHostPathUUID
            [[ "${singBoxVMessHTTPUpgradePath}" == /padmhttp ]]
        )
        (
            coreInstallType=2
            configPath="${root}/sing-box conf/"
            singBoxConfigPath="${configPath}"
            nginxConfigPath="${root}/nginx conf/"
            getPublicIP() { printf '192.0.2.1\n'; }
            readInstallProtocolType
            [[ "${singBoxVMessHTTPUpgradePort}" == 24443 ]]
            readConfigHostPathUUID
            [[ "${currentHost}" == upgrade.example.com && "${currentUUID}" == upgrade-user ]]
            [[ "${singBoxVMessHTTPUpgradePath}" == /padmhttp ]]
            jq -e '.[0].uuid == "upgrade-user"' <<<"${currentClients}" >/dev/null
        )
    )
}

runReadInstallTypeKeepsSingBoxShardsRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/state.sh"
        local root="${TMP_DIR}/read-install-type-sing-box-shards"
        local xrayBinary="${root}/xray/xray"
        local xrayConfigDir="${root}/xray/conf"
        local singBoxBinary="${root}/sing-box/sing-box"
        local singBoxConfigDir="${root}/sing-box/conf/config"

        mkdir -p "${xrayConfigDir}" "${singBoxConfigDir}"
        mkdir -p "${xrayBinary}" "${singBoxBinary}"
        printf '{"inbounds":[]}\n' >"${singBoxConfigDir}/02_other_inbounds.json"
        export PADM_XRAY_BINARY="${xrayBinary}"
        export PADM_XRAY_CONF_DIR="${xrayConfigDir}"
        export PADM_SINGBOX_BINARY="${singBoxBinary}"
        export PADM_SINGBOX_CONFIG_DIR="${singBoxConfigDir}"

        readInstallType
        [[ -z "${coreInstallType}" ]]

        rm -rf "${xrayBinary}" "${singBoxBinary}"
        cp /usr/bin/true "${xrayBinary}"
        cp /usr/bin/true "${singBoxBinary}"
        readInstallType
        [[ "${coreInstallType}" == "2" ]]
        [[ "${singBoxConfigPath}" == "${singBoxConfigDir}/" ]]

        : >"${singBoxConfigDir}/config.json"
        rm -f "${singBoxConfigDir}/02_other_inbounds.json"
        printf '{"inbounds":[]}\n' >"${singBoxConfigDir}/09_tuic_inbounds.json"
        readInstallType
        [[ "${coreInstallType}" == "2" ]]
        [[ "${singBoxConfigPath}" == "${singBoxConfigDir}/" ]]

        PADM_XRAY_DIR="${root}/custom-xray"
        PADM_XRAY_CONF_DIR=
        mkdir -p "${PADM_XRAY_DIR}/conf"
        printf '{"inbounds":[]}\n' >"${PADM_XRAY_DIR}/conf/12_VLESS_XHTTP_inbounds.json"
        readInstallType
        [[ "${coreInstallType}" == 1 && "${configPath}" == "${PADM_XRAY_DIR}/conf/" ]]
        PADM_XRAY_CONF_DIR="${xrayConfigDir}"
        printf '{"inbounds":[]}\n' >"${xrayConfigDir}/12_VLESS_XHTTP_inbounds.json"
        readInstallType
        [[ "${configPath}" == "${xrayConfigDir}/" ]]
    )
}

runCheckLogBackupOutputVariableRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local root="${TMP_DIR}/check-log-backup-output-variable"
        local createdBackupDir=

        mkdir -p "${root}"
        printf 'old\n' >"${root}/target"
        checkLogBackupCreate createdBackupDir "${root}/target"
        [[ -n "${createdBackupDir}" && -d "${createdBackupDir}" ]]
        padmRemoveCleanupPath "${createdBackupDir}"
    )
}

runSuppressedRegressionFailurePropagationRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/framework/registry.sh"
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/framework/runtime.sh"
        regressionSuppressedFailureFixture() { return 23; }
        regressionSuppressedAssertionFixture() {
            false
            : >"${TMP_DIR}/suppressed-assertion-marker"
        }
        listSuppressedFailureFixture() { printf '%s\n' suppressed-failure-fixture; }
        registerRegressionFunctionLeaf suppressed-failure-fixture regressionSuppressedFailureFixture
        registerRegressionFunctionLeaf suppressed-assertion-fixture regressionSuppressedAssertionFixture

        local status
        set +e
        (
            PADM_REGRESSION_SUPPRESS_DONE=1 runFrameworkSequentialRegressionSelectorList listSuppressedFailureFixture
        ) >/dev/null 2>&1
        status=$?
        set -e
        [[ "${status}" == "23" ]] || return 1
        rm -f "${TMP_DIR}/suppressed-assertion-marker"
        listSuppressedAssertionFixture() { printf '%s\n' suppressed-assertion-fixture; }
        set +e
        (
            PADM_REGRESSION_SUPPRESS_DONE=1 runFrameworkSequentialRegressionSelectorList listSuppressedAssertionFixture
        ) >/dev/null 2>&1
        status=$?
        set -e
        [[ "${status}" != "0" ]] || return 1
        [[ ! -e "${TMP_DIR}/suppressed-assertion-marker" ]] || return 1

        if PADM_REGRESSION_SUPPRESS_DONE=1 \
            runRegisteredRegressionMain suppressed-assertion-fixture >/dev/null 2>&1; then
            status=0
        else
            status=$?
        fi
        [[ "${status}" == "2" ]] || return 1
        [[ ! -e "${TMP_DIR}/suppressed-assertion-marker" ]] || return 1
    )
}

runSubscriptionSyncConfigRestoreRejectsUnmanagedFileRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local root="${TMP_DIR}/subscription-sync-config-unmanaged-target"
        local backupDir
        local targetFile="${root}/safe-config/custom.json"
        local originalContent
        local status

        mkdir -p "${root}/safe-config"
        printf '{"custom":"keep"}\n' >"${targetFile}"
        originalContent=$(<"${targetFile}")
        configPath="${root}/safe-config/"
        singBoxConfigPath=
        padmCreateTempPath backupDir -d "${TMP_DIR}/subscription-sync-config-unmanaged-target-backup.XXXXXX"
        printf '{"inbounds":[]}\n' >"${backupDir}/000000.json"
        printf '%s\t%s\n' "${backupDir}/000000.json" "${targetFile}" >"${backupDir}/manifest"

        regressionExpectFailure subscriptionSyncRestoreConfigBackups "${backupDir}"
        [[ "$(<"${targetFile}")" == "${originalContent}" ]]
        padmRemoveCleanupPath "${backupDir}"
    )
}

runRestoreManagedFileFromBackupRejectsDirectoryTargetRegression() (
    local root="${TMP_DIR}/restore-managed-file-directory-target"
    local backupFile="${root}/backup.json"
    local targetFile="${root}/live.json"
    local status

    mkdir -p "${targetFile}"
    printf '{"restored":true}\n' >"${backupFile}"

    regressionExpectFailure restoreManagedFileFromBackup "${backupFile}" "${targetFile}" 644
    [[ -d "${targetFile}" ]]
    ! compgen -G "${targetFile}/.live.json.restore*" >/dev/null
)

runSubscriptionSyncMissingRestoreScopeRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        local root="${TMP_DIR}/subscription-sync-missing-restore-scope"
        local backupDir
        local rmLog

        rmLog="${root}/rm.log"
        padmIsSafeAbsolutePath() { return 0; }
        mkdir -p "${root}"
        : >"${rmLog}"

        padmCreateTempPath backupDir -d "${TMP_DIR}/subscription-sync-missing-restore-scope-backup.XXXXXX"
        subscriptionSyncBackupPath "${root}/subscribe_local" "${backupDir}" local
        subscriptionSyncBackupPath "${root}/subscribe" "${backupDir}" public

        mkdir -p \
            "${root}/subscribe_local/default" \
            "${root}/subscribe_local/clashMeta" \
            "${root}/subscribe_local/sing-box" \
            "${root}/subscribe_local/custom" \
            "${root}/subscribe/default" \
            "${root}/subscribe/clashMeta" \
            "${root}/subscribe/clashMetaProfiles" \
            "${root}/subscribe/sing-box" \
            "${root}/subscribe/sing-box_profiles" \
            "${root}/subscribe/custom"
        printf 'managed\n' >"${root}/subscribe_local/default/generated"
        printf 'managed\n' >"${root}/subscribe_local/clashMeta/generated"
        printf '[]\n' >"${root}/subscribe_local/sing-box/generated"
        printf 'salt\n' >"${root}/subscribe_local/subscribeSalt"
        printf 'keep\n' >"${root}/subscribe_local/custom/keep"
        printf 'managed\n' >"${root}/subscribe/default/generated"
        printf 'managed\n' >"${root}/subscribe/clashMeta/generated"
        printf 'managed\n' >"${root}/subscribe/clashMetaProfiles/generated"
        printf 'managed\n' >"${root}/subscribe/sing-box/generated"
        printf 'managed\n' >"${root}/subscribe/sing-box_profiles/generated"
        printf 'keep\n' >"${root}/subscribe/custom/keep"

        (
            rm() {
                printf 'rm:%s\n' "$*" >>"${rmLog}"
                command rm "$@"
            }
            subscriptionSyncRestoreBackupPath "${root}/subscribe_local" "${backupDir}" local
            subscriptionSyncRestoreBackupPath "${root}/subscribe" "${backupDir}" public
        )

        [[ -f "${root}/subscribe_local/custom/keep" ]]
        [[ -f "${root}/subscribe/custom/keep" ]]
        [[ ! -e "${root}/subscribe_local/default" ]]
        [[ ! -e "${root}/subscribe_local/clashMeta" ]]
        [[ ! -e "${root}/subscribe_local/sing-box" ]]
        [[ ! -e "${root}/subscribe_local/subscribeSalt" ]]
        [[ ! -e "${root}/subscribe/default" ]]
        [[ ! -e "${root}/subscribe/clashMeta" ]]
        [[ ! -e "${root}/subscribe/clashMetaProfiles" ]]
        [[ ! -e "${root}/subscribe/sing-box" ]]
        [[ ! -e "${root}/subscribe/sing-box_profiles" ]]
        ! grep -qxF "rm:-rf -- ${root}/subscribe_local" "${rmLog}"
        ! grep -qxF "rm:-rf -- ${root}/subscribe" "${rmLog}"

        padmRemoveCleanupPath "${backupDir}"
    )
}

runShowAccountsXrayWithSingBoxAssistRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local root="${TMP_DIR}/show-accounts-xray-singbox-assist"
        local xrayRoot="${root}/etc/padm/xray/conf"
        local singBoxRoot="${root}/etc/padm/sing-box/conf/config"
        local nginxRoot="${root}/etc/nginx/conf.d"
        local captureLog="${root}/capture.log"

        mkdir -p "${xrayRoot}" "${singBoxRoot}" "${nginxRoot}"
        : >"${captureLog}"
        export PADM_SUBSCRIBE_LOCAL_DIR="${root}/subscribe_local"
        mkdir -p "${PADM_SUBSCRIBE_LOCAL_DIR}/default" "${PADM_SUBSCRIBE_LOCAL_DIR}/clashMeta" "${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box"

        cat >"${xrayRoot}/07_VLESS_vision_reality_inbounds.json" <<'JSON'
{"inbounds":[{"port":443},{"settings":{"clients":[{"email":"sub_base-vless_reality_vision","id":"11111111-1111-1111-1111-111111111111"}]},"streamSettings":{"realitySettings":{"serverNames":["www.ibm.com"],"publicKey":"pub","privateKey":"priv","target":"www.ibm.com:443","mldsa65Seed":"","mldsa65Verify":""}}}]}
JSON
        cat >"${xrayRoot}/08_VLESS_vision_gRPC_inbounds.json" <<'JSON'
{"inbounds":[{"port":17694,"settings":{"clients":[{"email":"sub_xray_grpc-vless_reality_grpc","id":"44444444-4444-4444-4444-444444444444"}]},"streamSettings":{"realitySettings":{"serverNames":["www.cloudflare.com"],"publicKey":"xray-grpc-public-key","privateKey":"xray-grpc-private-key","target":"www.cloudflare.com:443","mldsa65Seed":"","mldsa65Verify":""},"grpcSettings":{"serviceName":"grpc"}}}]}
JSON
        cat >"${xrayRoot}/04_trojan_GRPc_inbounds.json" <<'JSON'
{"inbounds":[{"listen":"127.0.0.1","port":31304,"protocol":"trojan","settings":{"clients":[{"email":"sub_trojan_grpc-Trojan_gRPC","password":"trojan-grpc-pass"}]},"streamSettings":{"network":"grpc","security":"none","grpcSettings":{"serviceName":"padmtrojangrpc"}}}]}
JSON
        cat >"${singBoxRoot}/08_VLESS_vision_gRPC_inbounds.json" <<'JSON'
{"inbounds":[{"type":"vless","listen_port":20888,"users":[{"uuid":"22222222-2222-2222-2222-222222222222","name":"sub_grpc-VLESS_Reality_gPRC"}],"tls":{"server_name":"nodejs.org","reality":{"private_key":"grpc-private-key","handshake":{"server":"nodejs.org","server_port":443}}},"transport":{"type":"grpc","service_name":"grpc"}}]}
JSON
        cat >"${singBoxRoot}/10_naive_inbounds.json" <<'JSON'
{"inbounds":[{"type":"naive","listen_port":33577,"users":[{"username":"sub_naive-singbox_naive","password":"naive-pass"}],"tls":{"server_name":"naive.example.com"}}]}
JSON
        cat >"${singBoxRoot}/11_VMess_HTTPUpgrade_inbounds.json" <<'JSON'
{"inbounds":[{"type":"vmess","listen_port":31306,"users":[{"uuid":"33333333-3333-3333-3333-333333333333","name":"sub_httpupgrade-VMess_HTTPUpgrade","alterId":0}],"transport":{"type":"httpupgrade","path":"/padmhttp"}}]}
JSON
        cat >"${singBoxRoot}/13_anytls_inbounds.json" <<'JSON'
{"inbounds":[{"type":"anytls","listen_port":40251,"users":[{"name":"sub_anytls-anytls","password":"anytls-pass"}],"tls":{"server_name":"anytls.example.com"}}]}
JSON
        local fakeXray="${root}/etc/padm/xray/xray"
        mkdir -p "$(dirname "${fakeXray}")"
        cat >"${fakeXray}" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "x25519" && "${2:-}" == "-i" ]]; then
    printf 'PrivateKey: %s\n' "${3:-}"
    printf 'Password (PublicKey): grpc-public-key\n'
    exit 0
fi
exit 1
EOF
        chmod +x "${fakeXray}"
        export PADM_XRAY_BINARY="${fakeXray}"
        cat >"${nginxRoot}/sing_box_VMess_HTTPUpgrade.conf" <<'EOF'
server {
    listen 24443 ssl;
    server_name upgrade.example.com;
}
EOF

        readInstallType() {
            coreInstallType=1
            configPath="${xrayRoot}/"
            singBoxConfigPath="${singBoxRoot}/"
            ctlPath="${fakeXray}"
            nginxConfigPath="${nginxRoot}/"
        }
        readConfigHostPathUUID() {
            currentHost=example.com
            currentPath=padm
            currentCDNAddress=cdn.example.com
            currentDefaultPort=443
            singBoxVMessHTTPUpgradePath=/padmhttp
            return 0
        }
        readSingBoxConfig() { return 0; }
        subscribeSectionTitle() { return 0; }
        subscribeAccountTitle() { return 0; }
        subscribeOutputTitle() { return 0; }
        realityEntryHost() { printf 'entry.example.com'; }
        appendDefaultSubscribeLine() {
            printf 'default:%s:%s\n' "$1" "$2" >>"${captureLog}"
        }
        appendClashMetaSubscribeBlock() {
            printf 'clash:%s\n' "$1" >>"${captureLog}"
        }
        appendSingBoxSubscribeLocalConfig() {
            printf 'singbox:%s:%s\n' "$1" "$2" >>"${captureLog}"
        }
        initSubscribeLocalConfig() { return 0; }
        cdnAddressFile() { printf '%s/cdn\n' "${root}"; }

        showAccounts >/dev/null

        grep -q 'default:sub_grpc:' "${captureLog}"
        grep -q 'default:sub_naive:' "${captureLog}"
        grep -q 'default:sub_naive:.*@naive.example.com:33577' "${captureLog}"
        grep -q 'default:sub_httpupgrade:' "${captureLog}"
        grep -q 'default:sub_anytls:' "${captureLog}"
        grep -q 'default:sub_anytls:.*@anytls.example.com:40251' "${captureLog}"
        grep -q 'default:sub_anytls:.*sni=anytls.example.com' "${captureLog}"
        grep -q 'default:sub_xray_grpc:.*@entry.example.com:17694' "${captureLog}"
        grep -q 'default:sub_xray_grpc:.*sni=www.cloudflare.com' "${captureLog}"
        grep -q 'default:sub_trojan_grpc:trojan://trojan-grpc-pass@cdn.example.com:443' "${captureLog}"
        grep -q 'singbox:sub_trojan_grpc:.*"type":"trojan"' "${captureLog}"
        grep -q 'singbox:sub_trojan_grpc:.*"service_name":"padmtrojangrpc"' "${captureLog}"
        grep -q 'singbox:.*"tag":"sub_xray_grpc-vless_reality_grpc"' "${captureLog}"
        grep -q 'singbox:.*"server_port":17694' "${captureLog}"
        grep -q 'singbox:.*"server_name":"www.cloudflare.com"' "${captureLog}"
        grep -q 'default:sub_grpc:.*sni=nodejs.org' "${captureLog}"
        grep -q 'default:sub_grpc:.*pbk=grpc-public-key' "${captureLog}"

        local httpupgradeLink httpupgradeJson
        httpupgradeLink=$(grep '^default:sub_httpupgrade:vmess://' "${captureLog}" | head -n 1)
        httpupgradeJson=$(printf '%s' "${httpupgradeLink#default:sub_httpupgrade:vmess://}" | base64 -d)
        printf '%s\n' "${httpupgradeJson}" | grep -q '"port":24443'
        printf '%s\n' "${httpupgradeJson}" | grep -q '"path":"/padmhttp"'
        printf '%s\n' "${httpupgradeJson}" | grep -q '"add":"upgrade.example.com"'
        printf '%s\n' "${httpupgradeJson}" | grep -q '"sni":"upgrade.example.com"'
        (
            # Reality 主核心没有 TLS 域名时，辅助入口仍使用自己的 Nginx 域名。
            source "${PROJECT_ROOT}/shell/core/state.sh"
            readInstallType() {
                coreInstallType=1 configPath="${xrayRoot}/" singBoxConfigPath="${singBoxRoot}/"
                ctlPath="${fakeXray}" nginxConfigPath="${nginxRoot}/"
            }
            : >"${captureLog}"
            readInstallType
            readInstallProtocolType
            readConfigHostPathUUID
            [[ -z "${currentHost}${currentCDNAddress}" ]]
            showVmessHTTPUpgradeAccounts >/dev/null
            httpupgradeLink=$(grep '^default:sub_httpupgrade:vmess://' "${captureLog}" | head -n 1)
            httpupgradeJson=$(printf '%s' "${httpupgradeLink#default:sub_httpupgrade:vmess://}" | base64 -d)
            jq -e '.add == "upgrade.example.com" and .sni == "upgrade.example.com"' <<<"${httpupgradeJson}" >/dev/null
            : >"${captureLog}"
            showAnyTlsAccounts >/dev/null
            grep -q 'default:sub_anytls:.*@anytls.example.com:40251' "${captureLog}"
            grep -q 'singbox:sub_anytls:.*"server_name":"anytls.example.com"' "${captureLog}"
            : >"${captureLog}"
            showNaiveAccounts >/dev/null
            grep -q 'default:sub_naive:.*@naive.example.com:33577' "${captureLog}"
            [[ -z "${currentHost}" ]]
        )
        (
            # Reality 主核没有 TLS 域名时，Trojan 使用自己的域名，SS 使用连接入口。
            cat >"${singBoxRoot}/28_trojan_TCP_direct_inbounds.json" <<'JSON'
{"inbounds":[{"type":"trojan","listen_port":30443,"users":[{"name":"sub_trojan","password":"trojan-pass"}],"tls":{"server_name":"trojan.example.com"}}]}
JSON
            cat >"${singBoxRoot}/30_shadowsocks_inbounds.json" <<'JSON'
{"inbounds":[{"type":"shadowsocks","listen_port":38443,"method":"2022-blake3-aes-128-gcm","password":"c2VydmVy","users":[{"name":"sub_ss","password":"Y2xpZW50"}]}]}
JSON
            source "${PROJECT_ROOT}/shell/core/state.sh"
            readInstallType() {
                coreInstallType=1 configPath="${xrayRoot}/" singBoxConfigPath="${singBoxRoot}/"
                ctlPath="${fakeXray}" nginxConfigPath="${nginxRoot}/"
            }
            readInstallType
            readInstallProtocolType
            readConfigHostPathUUID
            [[ -z "${currentHost}" ]]
            : >"${captureLog}"
            showTrojanAccounts >/dev/null
            showShadowsocksAccounts >/dev/null
            local addressFailures=0
            grep -q 'default:sub_trojan:.*@trojan.example.com:30443.*sni=trojan.example.com' "${captureLog}" ||
                { printf 'Trojan 辅助入口未使用自身 TLS 域名\n' >&2; addressFailures=$((addressFailures + 1)); }
            grep -q 'default:sub_ss:.*@entry.example.com:38443' "${captureLog}" ||
                { printf 'Shadowsocks 辅助入口没有有效连接地址\n' >&2; addressFailures=$((addressFailures + 1)); }
            [[ "${addressFailures}" == 0 ]]
            grep -q 'singbox:sub_trojan:.*"server":"trojan.example.com".*"server_name":"trojan.example.com"' "${captureLog}"
            grep -q 'singbox:sub_ss:.*"server":"entry.example.com"' "${captureLog}"
            [[ -z "${currentHost}" ]]
            local savedTrojanConfig variant
            savedTrojanConfig=$(<"${singBoxRoot}/28_trojan_TCP_direct_inbounds.json")
            jq 'del(.inbounds[0].tls.server_name)' <<<"${savedTrojanConfig}" >"${singBoxRoot}/28_trojan_TCP_direct_inbounds.json"
            currentHost=legacy.example.com
            : >"${captureLog}"
            showTrojanAccounts >/dev/null
            grep -q 'default:sub_trojan:.*@legacy.example.com:30443.*sni=legacy.example.com' "${captureLog}"
            currentHost=
            : >"${captureLog}"
            regressionExpectStatus 1 showTrojanAccounts >/dev/null 2>&1
            [[ ! -s "${captureLog}" ]]
            currentHost=legacy.example.com
            for variant in true 123 '{}'; do
                jq --argjson host "${variant}" '.inbounds[0].tls.server_name = $host' <<<"${savedTrojanConfig}" >"${singBoxRoot}/28_trojan_TCP_direct_inbounds.json"
                : >"${captureLog}"
                regressionExpectStatus 1 showTrojanAccounts >/dev/null 2>&1
                [[ ! -s "${captureLog}" ]]
            done
            printf '%s\n' "${savedTrojanConfig}" >"${singBoxRoot}/28_trojan_TCP_direct_inbounds.json"
            (
                currentHost=
                realityEntryHost() { return 1; }
                : >"${captureLog}"
                regressionExpectStatus 1 showShadowsocksAccounts >/dev/null 2>&1
                [[ ! -s "${captureLog}" ]]
            )
            : >"${captureLog}"
            showShadowsocksAccounts >/dev/null
            grep -q 'default:sub_ss:.*@legacy.example.com:38443' "${captureLog}"
            (
                set +o pipefail
                local ssConfig="${singBoxRoot}/30_shadowsocks_inbounds.json"
                local savedSSConfig
                savedSSConfig=$(<"${ssConfig}")
                for variant in null '{}'; do
                    jq --argjson users "${variant}" '.inbounds[0].users = $users' <<<"${savedSSConfig}" >"${ssConfig}"
                    : >"${captureLog}"
                    regressionExpectStatus 1 showShadowsocksAccounts >/dev/null 2>&1
                    [[ ! -s "${captureLog}" ]]
                done
                jq 'del(.inbounds[0].users)' <<<"${savedSSConfig}" >"${ssConfig}"
                : >"${captureLog}"
                regressionExpectStatus 1 showShadowsocksAccounts >/dev/null 2>&1
                [[ ! -s "${captureLog}" ]]
                jq '.inbounds[0].users = []' <<<"${savedSSConfig}" >"${ssConfig}"
                showShadowsocksAccounts >/dev/null
                [[ ! -s "${captureLog}" ]]
                for variant in null '""' 123 '{}'; do
                    jq --argjson password "${variant}" '.inbounds[0].password = $password' <<<"${savedSSConfig}" >"${ssConfig}"
                    regressionExpectStatus 1 showShadowsocksAccounts >/dev/null 2>&1
                    [[ ! -s "${captureLog}" ]]
                done
                printf '{invalid\n' >"${ssConfig}"
                regressionExpectStatus 1 showShadowsocksAccounts >/dev/null 2>&1
                [[ ! -s "${captureLog}" ]]
                printf '%s\n' "${savedSSConfig}" >"${ssConfig}"
                appendDefaultSubscribeLine() { printf 'failed-write\n' >>"${captureLog}"; return 1; }
                regressionExpectStatus 1 showShadowsocksAccounts >/dev/null 2>&1
                [[ "$(<"${captureLog}")" == failed-write ]]
            )
        )
        (
            # 无独立 TLS 域名的旧配置仍使用已有入口。
            local savedAnyTlsConfig
            savedAnyTlsConfig=$(<"${singBoxRoot}/13_anytls_inbounds.json")
            currentHost=legacy.example.com
            jq 'del(.inbounds[0].tls.server_name)' "${singBoxRoot}/13_anytls_inbounds.json" >"${root}/legacy-anytls.json"
            mv "${root}/legacy-anytls.json" "${singBoxRoot}/13_anytls_inbounds.json"
            : >"${captureLog}"
            showAnyTlsAccounts >/dev/null
            grep -q 'default:sub_anytls:.*@legacy.example.com:40251' "${captureLog}"
            printf '{invalid\n' >"${singBoxRoot}/13_anytls_inbounds.json"
            regressionExpectStatus 1 showAnyTlsAccounts >/dev/null 2>&1
            printf '%s\n' "${savedAnyTlsConfig}" >"${singBoxRoot}/13_anytls_inbounds.json"
        )
        (
            # 无独立 TLS 域名的 Naive 旧配置仍使用已有入口。
            local savedNaiveConfig
            savedNaiveConfig=$(<"${singBoxRoot}/10_naive_inbounds.json")
            currentHost=legacy.example.com
            jq 'del(.inbounds[0].tls.server_name)' "${singBoxRoot}/10_naive_inbounds.json" >"${root}/legacy-naive.json"
            mv "${root}/legacy-naive.json" "${singBoxRoot}/10_naive_inbounds.json"
            : >"${captureLog}"
            showNaiveAccounts >/dev/null
            grep -q 'default:sub_naive:.*@legacy.example.com:33577' "${captureLog}"
            printf '{invalid\n' >"${singBoxRoot}/10_naive_inbounds.json"
            regressionExpectStatus 1 showNaiveAccounts >/dev/null 2>&1
            printf '%s\n' "${savedNaiveConfig}" >"${singBoxRoot}/10_naive_inbounds.json"
        )
        (
            # Naive/AnyTLS 的 users 读取和逐账号输出失败必须穿过内部管道返回。
            set +o pipefail
            local functionName configName protocolHost userJson variant
            currentInstallProtocolType=",5,4,"
            coreInstallType=1
            singBoxConfigPath="${singBoxRoot}/"
            singBoxNaivePort=33577
            singBoxAnyTLSPort=40251
            for functionName in showNaiveAccounts showAnyTlsAccounts; do
                if [[ "${functionName}" == showNaiveAccounts ]]; then
                    configName=10_naive_inbounds.json
                    protocolHost=naive.example.com
                    userJson='{"username":"sub_naive","password":"naive-pass"}'
                else
                    configName=13_anytls_inbounds.json
                    protocolHost=anytls.example.com
                    userJson='{"name":"sub-anytls","password":"anytls-pass"}'
                fi
                # TLS 域名只接受字符串，缺失值和空串保留旧入口回退。
                currentHost=legacy.example.com
                for variant in true false 123 '[]' '{}'; do
                    jq -n --argjson host "${variant}" --argjson user "${userJson}" \
                        '{inbounds:[{tls:{server_name:$host},users:[$user]}]}' >"${singBoxRoot}/${configName}"
                    : >"${captureLog}"
                    regressionExpectStatus 1 "${functionName}" >/dev/null 2>&1
                    [[ ! -s "${captureLog}" ]]
                done
                for variant in null '""'; do
                    jq -n --argjson host "${variant}" --argjson user "${userJson}" \
                        '{inbounds:[{tls:{server_name:$host},users:[$user]}]}' >"${singBoxRoot}/${configName}"
                    : >"${captureLog}"
                    "${functionName}" >/dev/null
                    grep -q 'default:.*@legacy.example.com:' "${captureLog}"
                done
                for variant in missing null object; do
                    case "${variant}" in
                    missing) jq -n --arg host "${protocolHost}" '{inbounds:[{tls:{server_name:$host}}]}' ;;
                    null) jq -n --arg host "${protocolHost}" '{inbounds:[{tls:{server_name:$host},users:null}]}' ;;
                    object) jq -n --arg host "${protocolHost}" '{inbounds:[{tls:{server_name:$host},users:{}}]}' ;;
                    esac >"${singBoxRoot}/${configName}"
                    : >"${captureLog}"
                    regressionExpectStatus 1 "${functionName}" >/dev/null 2>&1
                    [[ ! -s "${captureLog}" ]]
                done
                jq -n --arg host "${protocolHost}" '{inbounds:[{tls:{server_name:$host},users:[]}]}' >"${singBoxRoot}/${configName}"
                : >"${captureLog}"
                "${functionName}" >/dev/null
                [[ ! -s "${captureLog}" ]]

                jq -n --arg host "${protocolHost}" --argjson user "${userJson}" \
                    '{inbounds:[{tls:{server_name:$host},users:[$user]}]}' >"${singBoxRoot}/${configName}"
                appendDefaultSubscribeLine() { printf '%s\n' failed-write >>"${captureLog}"; return 1; }
                : >"${captureLog}"
                regressionExpectStatus 1 "${functionName}" >/dev/null 2>&1
                [[ "$(<"${captureLog}")" == failed-write ]]
                appendDefaultSubscribeLine() { printf 'default:%s:%s\n' "$1" "$2" >>"${captureLog}"; }
            done
        )
        (
            # 主配置读取或输出失败不能被合法辅助配置覆盖，且不依赖调用方 pipefail。
            set +o pipefail
            local wrapper configFile
            for wrapper in showTrojanAccounts showVlessRealityGrpcAccounts showVmessHTTPUpgradeAccounts; do
                case "${wrapper}" in
                showTrojanAccounts) configFile=28_trojan_TCP_direct_inbounds.json; currentInstallProtocolType=,28, ;;
                showVlessRealityGrpcAccounts) configFile=08_VLESS_vision_gRPC_inbounds.json; currentInstallProtocolType=,26, ;;
                showVmessHTTPUpgradeAccounts) configFile=11_VMess_HTTPUpgrade_inbounds.json; currentInstallProtocolType=,23, ;;
                esac
                printf '{"inbounds":[{"settings":{"clients":{}}}]}\n' >"${xrayRoot}/${configFile}"
                printf '{"inbounds":[{"users":[{"name":"aux-must-not-run","password":"aux","uuid":"aux"}]}]}\n' >"${singBoxRoot}/${configFile}"
                : >"${captureLog}"
                regressionExpectStatus 1 "${wrapper}"
                [[ ! -s "${captureLog}" ]]
            done
        )
    )
}

runXrayVmessHTTPUpgradeSubscriptionPathRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local root="${TMP_DIR}/xray-vmess-httpupgrade-subscription-path"
        local captureLog="${root}/capture.log"
        configPath="${root}/xray/"
        singBoxConfigPath=
        nginxConfigPath="${root}/nginx/"
        mkdir -p "${configPath}" "${nginxConfigPath}"

        cat >"${configPath}02_VLESS_TCP_inbounds.json" <<'JSON'
{"inbounds":[{"port":443,"settings":{"clients":[{"id":"11111111-1111-1111-1111-111111111111","email":"front-user"}],"fallbacks":[{"path":"/padm","dest":31306,"xver":1},{"path":"/padmvws","dest":31299,"xver":1}]},"streamSettings":{"tlsSettings":{"certificates":[{"certificateFile":"/etc/padm/tls/example.com.crt"}]}}}]}
JSON
        cat >"${configPath}05_VMess_WS_inbounds.json" <<'JSON'
{"inbounds":[{"settings":{"clients":[{"id":"22222222-2222-2222-2222-222222222222","email":"ws-user"}]}}]}
JSON
        cat >"${configPath}11_VMess_HTTPUpgrade_inbounds.json" <<'JSON'
{"inbounds":[{"settings":{"clients":[{"id":"33333333-3333-3333-3333-333333333333","email":"httpupgrade-user"}]},"streamSettings":{"httpupgradeSettings":{"path":"/padm"}}}]}
JSON

        coreInstallType=1
        frontingType=02_VLESS_TCP_inbounds
        currentInstallProtocolType=,22,23,27,
        corePortDefaultFile() { return 0; }
        resolveInstalledTLSDomain() { printf 'example.com'; }
        readConfigHostPathUUID
        [[ "${currentPath}" == "padm" ]]

        currentDefaultPort=443
        currentCDNAddress=cdn.example.com
        subscribeSectionTitle() { return 0; }
        subscribeAccountTitle() { return 0; }
        defaultBase64Code() {
            printf '%s|%s|%s\n' "$1" "$2" "$6" >>"${captureLog}"
        }
        showVmessHTTPUpgradeAccounts >/dev/null
        showVmessWsAccounts >/dev/null

        grep -qx 'vmessHTTPUpgrade|443|/padm' "${captureLog}"
        grep -qx 'vmessws|443|/padmvws' "${captureLog}"

        singBoxConfigPath="${root}/sing-box/"
        mkdir -p "${singBoxConfigPath}"
        printf '%s\n' '{"inbounds":[{"users":[{"uuid":"44444444-4444-4444-4444-444444444444","name":"sing-box-httpupgrade-user"}]}]}' >"${singBoxConfigPath}11_VMess_HTTPUpgrade_inbounds.json"
        singBoxVMessHTTPUpgradePort=24443
        singBoxVMessHTTPUpgradePath=/sing-box-upgrade
        printf 'server_name upgrade.example.com;\n' >"${nginxConfigPath}sing_box_VMess_HTTPUpgrade.conf"
        cdnAddressFile() { printf '%s/cdn\n' "${root}"; }
        : >"${captureLog}"
        showVmessHTTPUpgradeAccounts >/dev/null
        grep -qx 'vmessHTTPUpgrade|443|/padm' "${captureLog}"
        grep -qx 'vmessHTTPUpgrade|24443|/sing-box-upgrade' "${captureLog}"

        coreInstallType=2
        configPath="${singBoxConfigPath}"
        currentDefaultPort=
        : >"${captureLog}"
        showVmessHTTPUpgradeAccounts >/dev/null
        grep -qx 'vmessHTTPUpgrade|24443|/sing-box-upgrade' "${captureLog}"
    )
}

runShowAccountsSingBoxRealityGrpcRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local root="${TMP_DIR}/show-accounts-singbox-reality-grpc"
        local singBoxRoot="${root}/etc/padm/sing-box/conf/config"
        local captureLog="${root}/capture.log"

        mkdir -p "${singBoxRoot}"
        : >"${captureLog}"
        cat >"${singBoxRoot}/08_VLESS_vision_gRPC_inbounds.json" <<'JSON'
{"inbounds":[{"type":"vless","listen_port":15210,"users":[{"uuid":"22222222-2222-2222-2222-222222222222","name":"sub_grpc-VLESS_Reality_gPRC"}],"tls":{"server_name":"www.ibm.com","reality":{"private_key":"singbox-private-key","handshake":{"server":"www.ibm.com","server_port":443}}},"transport":{"type":"grpc","service_name":"grpc"}}]}
JSON
        local fakeXray="${root}/etc/padm/xray/xray"
        mkdir -p "$(dirname "${fakeXray}")"
        cat >"${fakeXray}" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "x25519" && "${2:-}" == "-i" ]]; then
    printf 'PrivateKey: %s\n' "${3:-}"
    printf 'Password (PublicKey): grpc-public-key\n'
    exit 0
fi
exit 1
EOF
        chmod +x "${fakeXray}"
        export PADM_XRAY_BINARY="${fakeXray}"

        readInstallType() {
            coreInstallType=2
            configPath="${singBoxRoot}/"
            singBoxConfigPath="${singBoxRoot}/"
            ctlPath="${root}/etc/padm/sing-box/sing-box"
        }
        readConfigHostPathUUID() {
            currentHost=45.221.113.40
            return 0
        }
        readSingBoxConfig() { return 0; }
        subscribeSectionTitle() { return 0; }
        subscribeAccountTitle() { return 0; }
        subscribeOutputTitle() { return 0; }
        realityEntryHost() { printf '45.221.113.40'; }
        appendDefaultSubscribeLine() {
            printf 'default:%s:%s\n' "$1" "$2" >>"${captureLog}"
        }
        appendClashMetaSubscribeBlock() { return 0; }
        appendSingBoxSubscribeLocalConfig() {
            printf 'singbox:%s:%s\n' "$1" "$2" >>"${captureLog}"
        }
        initSubscribeLocalConfig() { return 0; }

        showAccounts >/dev/null

        grep -q 'default:sub_grpc:.*@45.221.113.40:15210' "${captureLog}"
        grep -q 'default:sub_grpc:.*sni=www.ibm.com' "${captureLog}"
        grep -q 'default:sub_grpc:.*pbk=grpc-public-key' "${captureLog}"
        grep -q 'singbox:.*"server_port":15210' "${captureLog}"
        grep -q 'singbox:.*"server_name":"www.ibm.com"' "${captureLog}"
        grep -q 'singbox:.*"public_key":"grpc-public-key"' "${captureLog}"
    )
}

runTrojanGrpcAccountUsesTemplateFilenameRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        if ! grep -q '04_trojan_GRPc_inbounds\.json' "${PROJECT_ROOT}/shell/subscription/accounts_protocols.sh"; then
            printf 'assert-fail:trojan grpc account reader must use generated 04_trojan_GRPc_inbounds.json filename\n' >&2
            return 1
        fi
        if grep -q '04_trojan_gRPC_inbounds\.json' "${PROJECT_ROOT}/shell/subscription/accounts_protocols.sh"; then
            printf 'assert-fail:trojan grpc account reader uses non-generated 04_trojan_gRPC_inbounds.json filename\n' >&2
            return 1
        fi
    )
}

runTrojanFallbackSubscribeUsesTlsEntryRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local root="${TMP_DIR}/trojan-fallback-subscribe-entry"
        local xrayRoot="${root}/etc/padm/xray/conf"
        local tlsRoot="${root}/etc/padm/tls"
        local captureLog="${root}/capture.log"
        local oldTlsDir="${PADM_TLS_DIR:-}"

        mkdir -p "${xrayRoot}" "${tlsRoot}"
        : >"${captureLog}"
        export PADM_SUBSCRIBE_LOCAL_DIR="${root}/subscribe_local"
        export PADM_TLS_DIR="${tlsRoot}"
        mkdir -p "${PADM_SUBSCRIBE_LOCAL_DIR}/default" "${PADM_SUBSCRIBE_LOCAL_DIR}/clashMeta" "${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box"

        cat >"${xrayRoot}/04_trojan_TCP_inbounds.json" <<'JSON'
{"inbounds":[{"port":31296,"listen":"127.0.0.1","protocol":"trojan","settings":{"clients":[{"email":"sub_fallback-trojan_tcp","password":"fallback-pass"}],"fallbacks":[{"dest":"31300","xver":1}]},"streamSettings":{"network":"tcp","security":"none","tcpSettings":{"acceptProxyProtocol":true}}}]}
JSON
        cat >"${xrayRoot}/02_VLESS_TCP_inbounds.json" <<'JSON'
{"inbounds":[{"port":443,"protocol":"vless","settings":{"clients":[{"id":"11111111-1111-4111-8111-111111111111","email":"fronting"}],"fallbacks":[{"dest":31296,"xver":1}]},"streamSettings":{"network":"tcp","security":"tls","tlsSettings":{"certificates":[{"certificateFile":"/etc/padm/tls/tls.example.com.crt","keyFile":"/etc/padm/tls/tls.example.com.key"}]}}}]}
JSON
        printf 'crt\n' >"${tlsRoot}/tls.example.com.crt"
        printf 'key\n' >"${tlsRoot}/tls.example.com.key"

        coreInstallType=1
        configPath="${xrayRoot}/"
        singBoxConfigPath="${root}/etc/padm/sing-box/conf/config/"
        nginxConfigPath="${root}/etc/nginx/conf.d/"
        domain=tls.example.com
        currentInstallProtocolType=
        frontingType=
        currentHost=
        currentDefaultPort=

        subscribeSectionTitle() { return 0; }
        subscribeAccountTitle() { return 0; }
        subscribeOutputTitle() { return 0; }
        appendDefaultSubscribeLine() {
            printf 'default:%s:%s\n' "$1" "$2" >>"${captureLog}"
        }
        appendClashMetaSubscribeBlock() {
            printf 'clash:%s\n' "$1" >>"${captureLog}"
        }

        readInstallProtocolType
        readConfigHostPathUUID
        if [[ "${frontingType}" != "02_VLESS_TCP_inbounds" ]]; then
            printf 'assert-fail:trojan fallback frontingType=%s\n' "${frontingType}" >&2
            return 1
        fi
        if [[ "${currentPort}" != "443" || "${currentDefaultPort}" != "443" ]]; then
            printf 'assert-fail:trojan fallback entry port current=%s default=%s\n' "${currentPort}" "${currentDefaultPort}" >&2
            return 1
        fi
        showTrojanAccounts >/dev/null

        if ! grep -q 'default:sub_fallback:trojan://fallback-pass@tls\.example\.com:443' "${captureLog}"; then
            sed -n '1,120p' "${captureLog}" >&2
            printf 'assert-fail:trojan fallback default subscribe entry missing\n' >&2
            return 1
        fi
        if ! jq -e '.[0].server == "tls.example.com"' "${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box/sub_fallback" >/dev/null; then
            cat "${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box/sub_fallback" >&2
            printf 'assert-fail:trojan fallback sing-box server missing\n' >&2
            return 1
        fi
        if ! jq -e '.[0].server_port == 443' "${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box/sub_fallback" >/dev/null; then
            cat "${PADM_SUBSCRIBE_LOCAL_DIR}/sing-box/sub_fallback" >&2
            printf 'assert-fail:trojan fallback sing-box port missing\n' >&2
            return 1
        fi
        if grep -q 'trojan://fallback-pass@:' "${captureLog}"; then
            printf 'assert-fail:trojan fallback subscribe host/port empty\n' >&2
            return 1
        fi
        if [[ -n "${oldTlsDir}" ]]; then
            export PADM_TLS_DIR="${oldTlsDir}"
        else
            unset PADM_TLS_DIR
        fi
    )
}

runTrojanFallbackTemplateCreatesTlsFrontendRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local root="${TMP_DIR}/trojan-fallback-template-frontend"
        local xrayRoot="${root}/etc/padm/xray/conf"
        local tlsRoot="${root}/etc/padm/tls"
        local vlessFile="${xrayRoot}/02_VLESS_TCP_inbounds.json"
        local trojanFile="${xrayRoot}/04_trojan_TCP_inbounds.json"
        local selection credential protocolId file before
        local -a selectedIds=()
        local uuid=11111111-1111-4111-8111-111111111111
        local password='ordinary password longer than thirty bytes'
        mkdir -p "${xrayRoot}" "${tlsRoot}"
        local PADM_XRAY_BINARY="${root}/xray" PADM_XRAY_CONF_DIR="${xrayRoot}"
        cp /usr/bin/true "${PADM_XRAY_BINARY}"

        selectCustomInstallType=",29,"
        currentUUID="11111111-1111-4111-8111-111111111111"
        currentClients='[{"id":"11111111-1111-4111-8111-111111111111","email":"main"}]'
        currentHost=example.com
        domain=example.com
        port=443
        add=example.com
        customPath=padm
        configPath="${xrayRoot}/"
        lastInstallationConfig=true

        coreInstallType=1
        singBoxConfigPath=
        nginxConfigPath="${root}/nginx/"
        corePortDefaultFile() { :; }
        xrayTemplateConfigDir() { printf '%s\n' "${xrayRoot}"; }
        addXrayOutbound() { return 0; }
        removeXrayOutbound() { return 0; }
        randomPathFunction() { currentPath=padm; customPath=padm; }
        initRealityProfile() { return 0; }
        initXrayXHTTPort() { return 0; }
        initRealityKey() { return 0; }
        initRealityMldsa65() { return 0; }
        writeGeneratedJsonFile() {
            local targetPath=$1
            if [[ "${targetPath}" == /etc/padm/* ]]; then
                targetPath="${root}${targetPath}"
            fi
            mkdir -p "$(dirname -- "${targetPath}")"
            shift 2
            cat >"${targetPath}"
        }

        for selection in 29 25 25,29 21 22 23 24 27 21,27 28; do
            selectCustomInstallType=",${selection},"
            credential=${uuid}
            [[ "${selection}" != 29 && "${selection}" != 25 && "${selection}" != 25,29 && "${selection}" != 28 ]] || credential=${password}
            currentUUID=${credential}
            currentClients=$(jq -nc --arg id "${credential}" '[{id:$id,email:"main"}]')
            initXrayConfig custom 1 >/dev/null

            if [[ "${selection}" == 28 ]]; then
                [[ ! -f "${vlessFile}" ]]
            else
                jq -e '.inbounds[0].port == 443 and .inbounds[0].streamSettings.tlsSettings.certificates[0].certificateFile == "/etc/padm/tls/example.com.crt"' "${vlessFile}" >/dev/null
                if protocolSelectionHasAny "${selectCustomInstallType}" 27; then
                    jq -e '.inbounds[0].tag == "VLESSTCP" and (.inbounds[0].settings.clients | length) == 1' "${vlessFile}" >/dev/null
                else
                    jq -e '.inbounds[0].tag == "TLSFallback" and .inbounds[0].settings.clients == []' "${vlessFile}" >/dev/null
                fi
            fi
            if protocolSelectionHasAny "${selectCustomInstallType}" 29; then
                [[ -f "${trojanFile}" ]]
                jq -e '.inbounds[0].settings.fallbacks[] | select(.dest == 31296 or .dest == "31296")' "${vlessFile}" >/dev/null
            fi

            readInstallProtocolType
            if protocolSelectionHasAny "${selectCustomInstallType}" 27; then
                currentProtocolHas 27
            else
                ! currentProtocolHas 27
            fi
            readConfigHostPathUUID
            [[ "${currentUUID}" == "${credential}" && "${currentHost}" == example.com && "${currentPort}" == 443 ]]
            before=${currentClients}
            coreTemplateCollectInitialClients xray </dev/null
            [[ "${currentClients}" == "${before}" ]]

            # 新用户只加入所选协议，不能把承接前端重新启用为 Vision。
            subscriptionSyncAppendProtocolBatch "${configPath}" "${uuid}" sub_new xray
            IFS=',' read -ra selectedIds <<<"${selection}"
            for protocolId in "${selectedIds[@]}"; do
                file=$(protocolConfigFile "${protocolId}")
                jq -e '.inbounds[0].settings.clients | length == 2' "${file}" >/dev/null
            done
            if [[ -f "${vlessFile}" ]] && ! protocolSelectionHasAny "${selectCustomInstallType}" 27; then
                jq -e '.inbounds[0].settings.clients == []' "${vlessFile}" >/dev/null
            fi
        done

        # 明确选择的 Vision 即使暂时无用户，同步仍可恢复，不能用空数组推断协议未启用。
        selectCustomInstallType=,27,
        currentClients=$(jq -nc --arg id "${uuid}" '[{id:$id,email:"main"}]')
        initXrayConfig custom 1 >/dev/null
        subscriptionSyncSetUsersInFile "${vlessFile}" .inbounds[0].settings.clients '[]'
        readInstallProtocolType
        currentProtocolHas 27
        subscriptionSyncAppendProtocolBatch "${configPath}" "${uuid}" sub_restored xray
        jq -e '.inbounds[0].settings.clients | length == 1' "${vlessFile}" >/dev/null

        # 绕过选择页直接调用模板也必须在写文件前拒绝冲突。
        selectCustomInstallType=,28,27,
        before=$(<"${vlessFile}")
        regressionExpectStatus 1 initXrayConfigApply custom 1 </dev/null >/dev/null
        [[ "$(<"${vlessFile}")" == "${before}" ]]
    )
}

runSingBoxHttpUpgradeIncrementalStartsNginxRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local root="${TMP_DIR}/httpupgrade-incremental-starts-nginx"
        local singBoxRoot="${root}/etc/padm/sing-box/conf/config"
        local nginxRoot="${root}/etc/nginx/conf.d"
        local actionLog="${root}/actions.log"
        mkdir -p "${singBoxRoot}" "${nginxRoot}"
        : >"${actionLog}"

        selectCustomInstallType=",23,"
        currentUUID="11111111-1111-4111-8111-111111111111"
        currentClients='[{"uuid":"11111111-1111-4111-8111-111111111111","name":"main-VMess_HTTPUpgrade"}]'
        lastInstallationConfig=true
        currentHost=example.com
        domain=example.com
        singBoxVMessHTTPUpgradePort=
        singBoxConfigPath="${singBoxRoot}/"
        nginxConfigPath="${nginxRoot}/"

        singBoxTemplateConfigDir() { printf '%s\n' "${singBoxRoot}"; }
        collectTLSProfile() { tlsCertDomain=example.com; }
        readSingBoxPortResult() {
            local -n resultRef=$1
            resultRef=(24443)
        }
        initSingBoxClients() { printf '[]'; }
        checkDNSIP() { return 0; }
        removeNginxDefaultConf() { return 0; }
        prepareSingBoxTemplateTLSListener() { return 0; }
        randomPathFunction() { currentPath=httpup; }
        checkPortOpen() { return 0; }
        singBoxNginxConfig() {
            printf 'server {}\n' >"${nginxRoot}/sing_box_VMess_HTTPUpgrade.conf"
        }
        bootStartup() {
            printf 'boot:%s\n' "$1" >>"${actionLog}"
        }
        handleNginx() {
            printf 'nginx:%s\n' "$1" >>"${actionLog}"
            return 0
        }
        runCoreServiceActionAllowFailure() {
            "$@"
        }
        writeGeneratedJsonFile() {
            local targetPath=$1
            if [[ "${targetPath}" == /etc/padm/* ]]; then
                targetPath="${root}${targetPath}"
            fi
            local targetDir
            targetDir=$(dirname -- "${targetPath}")
            mkdir -p "${targetDir}"
            shift 2
            cat >"${targetPath}"
        }

        initSingBoxConfig custom 1 true >/dev/null

        grep -q 'boot:nginx' "${actionLog}"
        grep -q 'nginx:start' "${actionLog}"
        [[ -f "${singBoxRoot}/11_VMess_HTTPUpgrade_inbounds.json" ]]

        singBoxNginxConfig() { return 1; }
        rm -f "${singBoxRoot}/11_VMess_HTTPUpgrade_inbounds.json"
        : >"${actionLog}"
        set +e
        initSingBoxConfig custom 1 true >/dev/null 2>&1
        local rc=$?
        set -e
        [[ "${rc}" != "0" ]]
        [[ ! -e "${singBoxRoot}/11_VMess_HTTPUpgrade_inbounds.json" ]]
        ! grep -q 'boot:nginx' "${actionLog}"

        singBoxNginxConfig() { printf 'server {}\n' >"${nginxRoot}/sing_box_VMess_HTTPUpgrade.conf"; }
        randomPathFunction() { return 1; }
        regressionExpectFailure initSingBoxConfig custom 1 true >/dev/null 2>&1
        [[ ! -e "${singBoxRoot}/11_VMess_HTTPUpgrade_inbounds.json" ]]
    )
}

runSingBoxHttpUpgradeRejectsUnsafeNginxPathRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"

        local root="${TMP_DIR}/httpupgrade-unsafe-nginx-path"
        local unsafeRoot="${root}/unsafe"
        local singBoxRoot="${root}/etc/padm/sing-box/conf/config"
        local rc
        mkdir -p "${unsafeRoot}" "${singBoxRoot}"
        printf 'stale\n' >"${unsafeRoot}/sing_box_VMess_HTTPUpgrade.conf"
        cd "${unsafeRoot}"

        selectCustomInstallType=",23,"
        currentUUID="11111111-1111-4111-8111-111111111111"
        currentClients='[{"uuid":"11111111-1111-4111-8111-111111111111","name":"main-VMess_HTTPUpgrade"}]'
        lastInstallationConfig=true
        currentHost=example.com
        domain=example.com
        singBoxVMessHTTPUpgradePort=
        singBoxConfigPath="${singBoxRoot}/"
        nginxConfigPath=

        singBoxTemplateConfigDir() { printf '%s\n' "${singBoxRoot}"; }
        collectTLSProfile() { tlsCertDomain=example.com; }
        readSingBoxPortResult() {
            local -n resultRef=$1
            resultRef=(24443)
        }
        initSingBoxClients() { printf '[]'; }
        checkDNSIP() { return 0; }
        prepareSingBoxTemplateTLSListener() { return 0; }
        randomPathFunction() { currentPath=httpup; }
        checkPortOpen() { return 0; }
        singBoxNginxConfig() { return 0; }
        bootStartup() { return 0; }
        handleNginx() { return 0; }
        runCoreServiceActionAllowFailure() {
            "$@"
        }
        writeGeneratedJsonFile() {
            cat >/dev/null
        }

        regressionExpectFailure initSingBoxConfig custom 1 true >/dev/null
        [[ -f sing_box_VMess_HTTPUpgrade.conf ]]
    )
}

runAllowPortOptionalProtocolRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        ufw() { return 1; }
        systemctl() { return 1; }
        rc-update() { return 1; }
        dpkg-query() { return 1; }
        iptables() { return 1; }
        netfilter-persistent() { return 1; }
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/network.sh"
        regressionExpectStatus 0 allowPort 24443

        local tcpAdds=true udpFails=true removed=
        padmFirewallStateAdd "port:firewalld:tcp:24443"
        lsof() { return 0; }
        allowPort() {
            PADM_LAST_ALLOW_PORT_ADDED=false
            if [[ "${2:-tcp}" == udp ]]; then
                [[ "${udpFails}" != true ]]
                return $?
            fi
            [[ "${tcpAdds}" == true ]] || return 0
            padmFirewallStateAdd "port:ufw:tcp:$1"
            padmTrackPortAllowTransactionKey "port:ufw:tcp:$1"
            PADM_LAST_ALLOW_PORT_ADDED=true
        }
        removeFirewallPortRule() { removed+="$1:$2:$3"$'\n'; }
        regressionExpectStatus 1 allowPortTcpAndUdp 24443
        ! padmFirewallStateHas "port:ufw:tcp:24443"
        padmFirewallStateHas "port:firewalld:tcp:24443"
        [[ "${removed}" == $'ufw:24443:tcp\n' ]]

        tcpAdds=false
        removed=
        regressionExpectStatus 1 allowPortTcpAndUdp 24443
        [[ -z "${removed}" ]]
        padmFirewallStateHas "port:firewalld:tcp:24443"

        tcpAdds=true
        udpFails=false
        allowPortTcpAndUdp 24443
        padmFirewallStateHas "port:ufw:tcp:24443"
        [[ -z "${removed}" ]]

        udpFails=true
        nestedPortAllow() {
            allowPort 24444 || return 1
            allowPortTcpAndUdp 24445
        }
        regressionExpectStatus 1 padmRunPortAllowTransaction nestedPortAllow
        ! padmFirewallStateHas "port:ufw:tcp:24444"
        ! padmFirewallStateHas "port:ufw:tcp:24445"
        padmFirewallStateHas "port:ufw:tcp:24443"
        padmFirewallStateHas "port:firewalld:tcp:24443"
    )
}

runCoreClientOptionalArgsRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        currentClients='[{"id":"u1","email":"acct \"one"},{"uuid":"u2","name":"acct \"two"}]'
        protocolSelectionIncludes() {
            local type=$1
            local target=$2
            [[ ",${type}," == *",${target},"* ]]
        }
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/cores.sh"
        local xrayUsers singboxUsers
        xrayUsers=$(initXrayClients 1)
        singboxUsers=$(initSingBoxClients 1)
        jq -e 'any(.[]; .email == "acct \"one-vless_reality_vision" and .id == "u1")' <<<"${xrayUsers}" >/dev/null
        jq -e 'any(.[]; .name == "acct \"two-VLESS_Reality_Vision" and .uuid == "u2")' <<<"${singboxUsers}" >/dev/null
    )
}

runSingBox114CompatibilityAuditRegression() {
    (
        set -euo pipefail
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/regression/bootstrap.sh"
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/cores.sh"
        local root="${TMP_DIR}/sing-box-114-compatibility"
        local configFile="${root}/deprecated.json"
        local legacyOnlyFile="${root}/legacy-only.json"
        local domainStrategyFile="${root}/domain-strategy.json"
        local explicitFile="${root}/explicit.json"
        local statusFile="${root}/status"
        local warnFile="${root}/warn"
        local logFile="${root}/audit.log"

        mkdir -p "${root}"
        cat >"${configFile}" <<'JSON'
{
  "dns": {
    "independent_cache": true,
    "rules": [
      {"rule_set": "query-types"},
      {"ip_is_private": true}
    ]
  },
  "inbounds": [
    {"type": "mixed", "tls": {"acme": {"domain": ["example.com"]}}}
  ],
  "route": {
    "rule_set": [
      {"tag": "query-types", "type": "inline", "rules": [{"query_type": ["A"]}]},
      {"tag": "legacy", "type": "remote", "url": "https://example.com/legacy.srs", "download_detour": "direct"},
      {"tag": "implicit", "type": "remote", "url": "https://example.com/implicit.srs"}
    ]
  },
  "experimental": {
    "cache_file": {"enabled": true, "store_rdrc": true}
  }
}
JSON
        : >"${statusFile}"
        : >"${warnFile}"
        : >"${logFile}"
        singBoxCompatibilityAuditScanJsonFile "${configFile}" "${statusFile}" "${logFile}" "${warnFile}"
        [[ "$(grep -c '^fail:' "${statusFile}")" -eq 1 ]]
        grep -q 'DNS 规则混搭' "${statusFile}"
        [[ "$(grep -c '.' "${warnFile}")" -eq 6 ]]
        grep -q 'independent_cache' "${warnFile}"
        grep -q 'download_detour' "${warnFile}"
        grep -q 'tls.acme' "${warnFile}"
        grep -q 'store_rdrc' "${warnFile}"
        grep -q '默认 HTTP client' "${warnFile}"
        grep -q 'match_response' "${warnFile}"

        printf '%s\n' '{"outbounds":[{"type":"direct","tag":"IPv4_out","domain_strategy":"ipv4_only"}]}' >"${domainStrategyFile}"
        : >"${statusFile}"
        : >"${warnFile}"
        : >"${logFile}"
        singBoxCompatibilityAuditScanJsonFile "${domainStrategyFile}" "${statusFile}" "${logFile}" "${warnFile}"
        [[ "$(grep -c '^fail:' "${statusFile}")" -eq 1 ]]
        grep -q 'domain_strategy' "${statusFile}"

        cat >"${legacyOnlyFile}" <<'JSON'
{
  "dns": {
    "rules": [
      {"strategy": "prefer_ipv4"},
      {"rule_set_ip_cidr_accept_empty": true},
      {"ip_cidr": ["203.0.113.0/24"]},
      {"ip_is_private": true}
    ]
  }
}
JSON
        : >"${statusFile}"
        : >"${warnFile}"
        : >"${logFile}"
        singBoxCompatibilityAuditScanJsonFile "${legacyOnlyFile}" "${statusFile}" "${logFile}" "${warnFile}"
        [[ "$(grep -c '^fail:' "${statusFile}")" -eq 1 ]]
        [[ "$(grep -c '.' "${warnFile}")" -eq 2 ]]
        grep -q 'DNS 规则 strategy' "${statusFile}"
        grep -q 'rule_set_ip_cidr_accept_empty' "${warnFile}"
        grep -q 'match_response' "${warnFile}"

        local pureRuleSetFile="${root}/pure-rule-set.json"
        cat >"${pureRuleSetFile}" <<'JSON'
{
  "dns": {"rules": [{"rule_set": "geoip-inline", "action": "route", "server": "dns-local"}]},
  "route": {"rule_set": [{"tag": "geoip-inline", "type": "inline", "rules": [{"ip_cidr": ["203.0.113.0/24"]}]}]}
}
JSON
        : >"${statusFile}"
        : >"${warnFile}"
        : >"${logFile}"
        singBoxCompatibilityAuditScanJsonFile "${pureRuleSetFile}" "${statusFile}" "${logFile}" "${warnFile}"
        [[ ! -s "${statusFile}" ]]
        [[ "$(grep -c '.' "${warnFile}")" -eq 1 ]]
        grep -q 'match_response' "${warnFile}"

        cat >"${explicitFile}" <<'JSON'
{
  "http_clients": [{"tag": "rules", "detour": "direct"}],
  "inbounds": [
    {"type": "mixed", "tls": {"certificate_provider": "acme"}}
  ],
  "dns": {
    "rules": [
      {"query_type": ["A"]},
      {"match_response": true, "ip_is_private": true}
    ]
  },
  "route": {
    "default_http_client": "rules",
    "rule_set": [
      {"tag": "explicit", "type": "remote", "url": "https://example.com/explicit.srs"}
    ]
  },
  "experimental": {
    "cache_file": {"enabled": true, "store_dns": true}
  }
}
JSON
        : >"${statusFile}"
        : >"${warnFile}"
        : >"${logFile}"
        singBoxCompatibilityAuditScanJsonFile "${explicitFile}" "${statusFile}" "${logFile}" "${warnFile}"
        [[ ! -s "${statusFile}" ]]
        [[ ! -s "${warnFile}" ]]

        local singBoxConfigPath="${root}/merged-default/config/"
        mkdir -p "${singBoxConfigPath}"
        cp -- "${explicitFile}" "${root}/merged-default/config.json"
        printf '%s\n' '{"route":{"rule_set":[{"tag":"implicit","type":"remote","url":"https://example.com/implicit.srs"}]}}' >"${singBoxConfigPath}rules.json"
        collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}"
        [[ ! -s "${warnFile}" ]]

        (
            local diagnosticRoot="${root}/diagnostic"
            local singBoxConfigPath="${diagnosticRoot}/conf/config/"
            local merged="${diagnosticRoot}/conf/config.json"
            local cardLog="${diagnosticRoot}/cards.log" currentVersion
            mkdir -p "${singBoxConfigPath}"
            printf '%s\n' '{"outbounds":[{"type":"wireguard"},{"type":"block"}],"dns":{"servers":[{"address":"local"}],"rules":[{"outbound":"any"},{"strategy":"prefer_ipv4"}]},"inbounds":[{"type":"tun","stack":"system"}]}' >"${merged}"
            cp -- "${merged}" "${singBoxConfigPath}01.json"
            cp -- "${merged}" "${singBoxConfigPath}02.json"
            cp -- "${domainStrategyFile}" "${singBoxConfigPath}03.json"

            collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}" diagnostic
            ! coreCompatibilityAuditHasFailures "${statusFile}"
            [[ "$(grep -c '.' "${warnFile}")" == 7 ]]
            [[ "$(grep -c '历史兼容提示' "${warnFile}")" == 5 ]]
            grep -q 'DNS 规则 strategy.*1.16' "${warnFile}"
            grep -q 'TUN stack.*1.15.*1.17' "${warnFile}"
            ! grep -q '无法自动迁移' "${warnFile}"
            grep -qF "${singBoxConfigPath}02.json" "${logFile}"
            ! grep -qF "${merged}" "${logFile}"
            regressionExpectStatus 1 collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}"
            coreCompatibilityAuditHasFailures "${statusFile}"

            # 分片存在时，失效的旧合并文件不参与菜单诊断。
            printf 'invalid merged JSON\n' >"${merged}"
            collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}" diagnostic
            [[ "$(grep -c '.' "${warnFile}")" == 7 ]]
            printf 'invalid shard JSON\n' >"${singBoxConfigPath}04.json"
            regressionExpectStatus 1 collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}" diagnostic
            grep -qF "JSON 无法解析：${singBoxConfigPath}04.json" "${statusFile}"
            rm -- "${singBoxConfigPath}04.json"

            statusCard() { printf '%s\n' "$*" >>"${cardLog}"; }
            getSingBoxCurrentVersion() { printf '%s\n' "${currentVersion}"; }
            for currentVersion in v1.14.0 v1.15.0-alpha.1 未安装; do
                : >"${cardLog}"
                showSingBoxCompatibilityAudit "${logFile}" "${statusFile}" "${warnFile}"
                grep -qF "sing-box 兼容提示 需关注 当前版本: ${currentVersion}" "${cardLog}"
                ! grep -q '1.13/1.14' "${cardLog}"
            done

            # 跨分片默认 HTTP client 生效，旧合并文件的默认值不能掩盖缺失。
            rm -- "${singBoxConfigPath}"*.json
            cp -- "${explicitFile}" "${merged}"
            printf '%s\n' '{"route":{"rule_set":[{"type":"remote","url":"https://example.com/test.srs"}]}}' >"${singBoxConfigPath}01.json"
            collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}" diagnostic
            grep -q '隐式默认 HTTP client' "${warnFile}"
            printf '%s\n' '{"http_clients":[{"tag":"rules"}],"route":{"default_http_client":"rules"}}' >"${singBoxConfigPath}02.json"
            collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}" diagnostic
            [[ ! -s "${warnFile}" ]]
            : >"${cardLog}"
            showSingBoxCompatibilityAudit "${logFile}" "${statusFile}" "${warnFile}"
            grep -q 'sing-box 兼容提示 通过' "${cardLog}"

            rm -- "${singBoxConfigPath}"*.json
            printf '%s\n' '{"inbounds":[{"type":"tun","stack":"gvisor"},{"type":"mixed","stack":"custom"}]}' >"${merged}"
            collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}" diagnostic
            [[ "$(grep -c '.' "${warnFile}")" == 1 ]]
            grep -qF "${merged}" "${logFile}"
            printf '%s\n' '{"inbounds":[{"type":"tun"},{"type":"mixed","stack":"custom"}]}' >"${merged}"
            collectSingBoxCompatibilityFindings "${statusFile}" "${logFile}" "${warnFile}" diagnostic
            [[ ! -s "${warnFile}" ]]

            printf 'invalid JSON\n' >"${merged}"
            : >"${cardLog}"
            regressionExpectStatus 1 showSingBoxCompatibilityAudit "${logFile}" "${statusFile}" "${warnFile}"
            grep -q 'sing-box 兼容提示 失败' "${cardLog}"
            rm -- "${merged}"
            : >"${cardLog}"
            regressionExpectStatus 2 showSingBoxCompatibilityAudit "${logFile}" "${statusFile}" "${warnFile}"
            grep -q 'sing-box 兼容提示 无法检查' "${cardLog}"
        )

        printf '%s\n' 'store_rdrc tls.acme' >"${logFile}"
        appendSingBoxCompatibilityHints "${logFile}"
        grep -q 'certificate_provider' "${logFile}"
        grep -q 'store_dns' "${logFile}"

        local migrationRoot="${root}/migration"
        local migrationConfigDir="${migrationRoot}/conf/config/"
        local migrationShard="${migrationConfigDir}01_rules.json"
        local migrationMerged="${migrationRoot}/conf/config.json"
        local migrationLog="${migrationRoot}/migration.log"
        local migrationBackup
        local migrationShardBefore migrationMergedBefore

        mkdir -p "${migrationConfigDir}"
        cat >"${migrationShard}" <<'JSON'
{
  "dns": {
    "servers": [{"tag": "dns-local", "type": "local"}],
    "final": "dns-local",
    "independent_cache": true,
    "rules": [
      {"rule_set_ip_cidr_accept_empty": true, "server": "dns-local", "action": "route"},
      {"ip_is_private": true, "server": "dns-local", "action": "route"},
      {"rule_set": "geoip-inline", "server": "dns-local", "action": "route"}
    ]
  },
  "inbounds": [{"type": "mixed", "tls": {"acme": {"domain": ["example.com"]}}}],
  "outbounds": [
    {"type": "direct", "tag": "direct"},
    {"type": "direct", "tag": "IPv4_out", "domain_strategy": "ipv4_only"},
    {"type": "direct", "tag": "IPv6_out", "detour": "direct", "domain_strategy": "ipv6_only"}
  ],
  "route": {
    "rule_set": [
      {"tag": "geoip-inline", "type": "inline", "rules": [{"ip_cidr": ["203.0.113.0/24"]}]},
      {"tag": "legacy", "type": "remote", "url": "https://example.com/legacy.srs", "download_detour": "direct"},
      {"tag": "implicit", "type": "remote", "url": "https://example.com/implicit.srs"}
    ]
  },
  "experimental": {"cache_file": {"enabled": true, "store_rdrc": true}}
}
JSON
        printf '%s\n' '{"stale":true}' >"${migrationMerged}"
        singBoxConfigPath="${migrationConfigDir}"
        migrationShardBefore=$(<"${migrationShard}")
        migrationMergedBefore=$(<"${migrationMerged}")
        migrateSingBox116DeprecatedConfig migrationBackup "${migrationLog}"
        [[ -n "${migrationBackup}" ]]
        [[ "$(<"${migrationMerged}")" == "${migrationMergedBefore}" ]]
        jq -e '
          (.dns | has("independent_cache") | not) and
          .dns.rules[0].action == "evaluate" and .dns.rules[0].server == "dns-local" and
          .dns.rules[1].match_response == true and
          .dns.rules[2].action == "evaluate" and .dns.rules[3].match_response == true and
          .dns.rules[4].action == "evaluate" and .dns.rules[5].match_response == true and
          any(.dns.servers[]; .tag == "padm-local" and .type == "local") and
          .outbounds[1].domain_resolver.server == "padm-local" and
          .outbounds[1].domain_resolver.strategy == "ipv4_only" and
          (.outbounds[1] | has("domain_strategy") | not) and
          .outbounds[2].domain_resolver.server == "padm-local" and
          .outbounds[2].domain_resolver.strategy == "ipv6_only" and
          (.outbounds[2] | has("domain_strategy") | not) and
          .inbounds[0].tls.certificate_provider.type == "acme" and
          .inbounds[0].tls.certificate_provider.domain == ["example.com"] and
          (.inbounds[0].tls | has("acme") | not) and
          .experimental.cache_file.store_dns == true and
          (.experimental.cache_file | has("store_rdrc") | not) and
          .route.rule_set[1].http_client.detour == "direct" and
          all(.route.rule_set[]; has("download_detour") | not) and
          .route.default_http_client == "padm-migrated-http-client" and
          .http_clients[0].tag == "padm-migrated-http-client" and
          .http_clients[0].detour == "direct"
        ' "${migrationShard}" >/dev/null
        singBoxUpgradeMigrationRollback "${migrationBackup}"
        [[ "$(<"${migrationShard}")" == "${migrationShardBefore}" ]]
        [[ "$(<"${migrationMerged}")" == "${migrationMergedBefore}" ]]

        local explicitMigrationRoot="${root}/migration-explicit"
        local explicitMigrationDir="${explicitMigrationRoot}/conf/config/"
        local explicitMigrationFile="${explicitMigrationDir}01_rules.json"
        local explicitMigrationLog="${explicitMigrationRoot}/migration.log"
        local explicitMigrationBackup
        mkdir -p "${explicitMigrationDir}"
        cat >"${explicitMigrationFile}" <<'JSON'
{
  "http_clients": [{"tag": "existing", "detour": "proxy"}],
  "route": {
    "default_http_client": "existing",
    "rule_set": [{"tag": "legacy", "type": "remote", "url": "https://example.com/legacy.srs", "download_detour": "direct"}]
  }
}
JSON
        singBoxConfigPath="${explicitMigrationDir}"
        migrateSingBox116DeprecatedConfig explicitMigrationBackup "${explicitMigrationLog}"
        jq -e '
          .http_clients == [{"tag":"existing","detour":"proxy"}] and
          .route.default_http_client == "existing" and
          .route.rule_set[0].http_client.detour == "direct" and
          (.route.rule_set[0] | has("download_detour") | not) and
          ([.http_clients[] | select(.tag == "padm-migrated-http-client")] | length) == 0
        ' "${explicitMigrationFile}" >/dev/null
        singBoxUpgradeMigrationRollback "${explicitMigrationBackup}"

        local implicitHttpRoot="${root}/migration-implicit-http"
        local implicitHttpDir="${implicitHttpRoot}/conf/config/"
        local implicitHttpFile="${implicitHttpDir}01_rules.json"
        local implicitHttpLog="${implicitHttpRoot}/migration.log"
        local implicitHttpBackup
        mkdir -p "${implicitHttpDir}"
        cat >"${implicitHttpFile}" <<'JSON'
{
  "http_clients": [{"tag": "existing", "detour": "proxy"}],
  "outbounds": [{"type": "direct", "tag": "direct"}],
  "route": {
    "rule_set": [{"tag": "legacy", "type": "remote", "url": "https://example.com/legacy.srs"}]
  }
}
JSON
        singBoxConfigPath="${implicitHttpDir}"
        migrateSingBox116DeprecatedConfig implicitHttpBackup "${implicitHttpLog}"
        jq -e '
          .http_clients == [
            {"tag":"existing","detour":"proxy"},
            {"tag":"padm-migrated-http-client","detour":"direct"}
          ] and
          .route.default_http_client == "padm-migrated-http-client"
        ' "${implicitHttpFile}" >/dev/null
        singBoxUpgradeMigrationRollback "${implicitHttpBackup}"

        local unrelatedResolverRoot="${root}/migration-unrelated-resolver"
        local unrelatedResolverDir="${unrelatedResolverRoot}/conf/config/"
        local unrelatedResolverFile="${unrelatedResolverDir}01_rules.json"
        local unrelatedResolverLog="${unrelatedResolverRoot}/migration.log"
        local unrelatedResolverBackup
        mkdir -p "${unrelatedResolverDir}"
        cat >"${unrelatedResolverFile}" <<'JSON'
{
  "dns": {"servers": [{"tag": "padm-local", "type": "udp", "server": "1.1.1.1"}]},
  "route": {"rule_set": [{"tag": "legacy", "type": "remote", "url": "https://example.com/legacy.srs", "download_detour": "direct"}]}
}
JSON
        singBoxConfigPath="${unrelatedResolverDir}"
        migrateSingBox116DeprecatedConfig unrelatedResolverBackup "${unrelatedResolverLog}"
        jq -e '.route.rule_set[0].http_client.detour == "direct" and (.route.rule_set[0] | has("download_detour") | not)' "${unrelatedResolverFile}" >/dev/null
        singBoxUpgradeMigrationRollback "${unrelatedResolverBackup}"

        local nonBooleanRoot="${root}/migration-nonboolean"
        local nonBooleanDir="${nonBooleanRoot}/conf/config/"
        local nonBooleanFile="${nonBooleanDir}01_dns.json"
        local nonBooleanLog="${nonBooleanRoot}/migration.log"
        local nonBooleanBackup
        mkdir -p "${nonBooleanDir}"
        printf '%s\n' '{"dns":{"servers":[{"tag":"dns-local","type":"local"}],"final":"dns-local","rules":[{"ip_cidr":["203.0.113.0/24"],"match_response":"true"}]}}' >"${nonBooleanFile}"
        singBoxConfigPath="${nonBooleanDir}"
        migrateSingBox116DeprecatedConfig nonBooleanBackup "${nonBooleanLog}"
        jq -e '.dns.rules[0].action == "evaluate" and .dns.rules[1].match_response == true' "${nonBooleanFile}" >/dev/null
        singBoxUpgradeMigrationRollback "${nonBooleanBackup}"

        local strategyRoot="${root}/migration-strategy"
        local strategyDir="${strategyRoot}/conf/config/"
        local strategyFile="${strategyDir}01_dns.json"
        local strategyLog="${strategyRoot}/migration.log"
        local strategyBefore strategyBackup=
        mkdir -p "${strategyDir}"
        printf '%s\n' '{"dns":{"rules":[{"strategy":"prefer_ipv4"}]}}' >"${strategyFile}"
        strategyBefore=$(<"${strategyFile}")
        singBoxConfigPath="${strategyDir}"
        if migrateSingBox116DeprecatedConfig strategyBackup "${strategyLog}"; then
            return 1
        fi
        [[ -z "${strategyBackup}" ]]
        [[ "$(<"${strategyFile}")" == "${strategyBefore}" ]]
        grep -q 'strategy' "${strategyLog}"

        local logicalRoot="${root}/migration-logical"
        local logicalDir="${logicalRoot}/conf/config/"
        local logicalFile="${logicalDir}01_dns.json"
        local logicalLog="${logicalRoot}/migration.log"
        local logicalBefore logicalBackup
        mkdir -p "${logicalDir}"
        cat >"${logicalFile}" <<'JSON'
{"dns":{"rules":[{"type":"logical","mode":"or","rules":[{"ip_is_private":true,"server":"dns-a"},{"ip_cidr":["203.0.113.0/24"],"server":"dns-b"}]}]}}
JSON
        logicalBefore=$(<"${logicalFile}")
        singBoxConfigPath="${logicalDir}"
        if migrateSingBox116DeprecatedConfig logicalBackup "${logicalLog}"; then
            return 1
        fi
        [[ -z "${logicalBackup}" ]]
        [[ "$(<"${logicalFile}")" == "${logicalBefore}" ]]
        grep -q 'logical DNS 规则包含多个 server' "${logicalLog}"

        local conflictRoot="${root}/migration-conflicts"
        local conflictDir conflictFile conflictLog conflictBefore conflictBackup
        assertMigrationFailure() {
            local name=$1
            local needle=$2
            conflictDir="${conflictRoot}/${name}/conf/config"
            conflictFile="${conflictDir}/01.json"
            conflictLog="${conflictRoot}/${name}.log"
            mkdir -p "${conflictDir}"
            conflictBefore=$(<"${conflictFile}")
            conflictBackup=
            singBoxConfigPath="${conflictDir}/"
            if migrateSingBox116DeprecatedConfig conflictBackup "${conflictLog}"; then
                return 1
            fi
            [[ -z "${conflictBackup}" ]]
            [[ "$(<"${conflictFile}")" == "${conflictBefore}" ]]
            grep -q "${needle}" "${conflictLog}"
        }

        conflictDir="${conflictRoot}/tls/conf/config"
        mkdir -p "${conflictDir}"
        printf '%s\n' '{"inbounds":[{"tls":{"acme":{"domain":["example.com"]},"certificate_provider":{"type":"acme"}}}]}' >"${conflictDir}/01.json"
        assertMigrationFailure tls 'tls.acme 与 tls.certificate_provider 冲突'

        conflictDir="${conflictRoot}/cache/conf/config"
        mkdir -p "${conflictDir}"
        printf '%s\n' '{"experimental":{"cache_file":{"store_rdrc":true,"store_dns":false}}}' >"${conflictDir}/01.json"
        assertMigrationFailure cache 'store_rdrc 与 store_dns 冲突'

        conflictDir="${conflictRoot}/http/conf/config"
        mkdir -p "${conflictDir}"
        printf '%s\n' '{"route":{"rule_set":[{"type":"remote","download_detour":"direct","http_client":{"detour":"proxy"}}]}}' >"${conflictDir}/01.json"
        assertMigrationFailure http 'download_detour 与 http_client 冲突'

        conflictDir="${conflictRoot}/domain-resolver/conf/config"
        mkdir -p "${conflictDir}"
        printf '%s\n' '{"outbounds":[{"type":"direct","tag":"IPv4_out","domain_strategy":"ipv4_only","domain_resolver":{"server":"padm-local","strategy":"ipv4_only"}}]}' >"${conflictDir}/01.json"
        assertMigrationFailure domain-resolver 'domain_strategy 与 domain_resolver 冲突'

        local rollbackRoot="${root}/migration-rollback"
        local rollbackDir="${rollbackRoot}/conf/config/"
        local rollbackFirst="${rollbackDir}01_first.json"
        local rollbackSecond="${rollbackDir}02_failure.json"
        local rollbackMerged="${rollbackRoot}/conf/config.json"
        local rollbackLog="${rollbackRoot}/migration.log"
        local rollbackFirstBefore rollbackSecondBefore rollbackMergedBefore rollbackBackup=
        mkdir -p "${rollbackDir}"
        printf '%s\n' '{"route":{"rule_set":[{"type":"remote","download_detour":"direct"}]}}' >"${rollbackFirst}"
        printf '%s\n' '{"inbounds":[{"tls":{"acme":"invalid"}}]}' >"${rollbackSecond}"
        printf '%s\n' '{"stale":true}' >"${rollbackMerged}"
        rollbackFirstBefore=$(<"${rollbackFirst}")
        rollbackSecondBefore=$(<"${rollbackSecond}")
        rollbackMergedBefore=$(<"${rollbackMerged}")
        singBoxConfigPath="${rollbackDir}"
        if migrateSingBox116DeprecatedConfig rollbackBackup "${rollbackLog}"; then
            return 1
        fi
        [[ -z "${rollbackBackup}" ]]
        [[ "$(<"${rollbackFirst}")" == "${rollbackFirstBefore}" ]]
        [[ "$(<"${rollbackSecond}")" == "${rollbackSecondBefore}" ]]
        [[ "$(<"${rollbackMerged}")" == "${rollbackMergedBefore}" ]]
        grep -q '迁移配置失败' "${rollbackLog}"

        (
            local warpRoot="${root}/warp-allowed-ips"
            local singBoxConfigPath="${warpRoot}/conf/config/"
            local ipv4="${singBoxConfigPath}wireguard_endpoints_IPv4.json"
            local ipv6="${singBoxConfigPath}wireguard_endpoints_IPv6.json"
            local custom="${singBoxConfigPath}wireguard-custom.json"
            local backup= target
            mkdir -p "${singBoxConfigPath}"
            cat >"${ipv4}" <<'JSON'
{"endpoints":[{"type":"wireguard","tag":"wireguard_endpoints_IPv4","address":["172.16.0.2/32"],"private_key":"test-private","peers":[{"address":"162.159.192.1","port":2408,"public_key":"test-public","reserved":[1,2,3],"allowed_ips":["0.0.0.0/0","::/0"]}]}]}
JSON
            jq '.endpoints[0] |= (.tag="wireguard_endpoints_IPv6" | .address=["2606:4700::2/128"])' "${ipv4}" >"${ipv6}"
            cp "${ipv4}" "${custom}"
            cp "${ipv6}" "${warpRoot}/before-v6.json"
            chmod 0600 "${ipv4}"
            (
                cat "${custom}" "${custom}" >"${ipv4}"
                migrateSingBox116DeprecatedConfig backup "${warpRoot}/migration.log" v1.15.0-beta.5
                # IPv6 可迁移，含两个 JSON 文档的 IPv4 分片不得自动改动。
                jq -es 'length == 2 and all(.[]; .endpoints[0].peers[0] | has("allowed_ips"))' "${ipv4}" >/dev/null
                singBoxUpgradeMigrationRollback "${backup}"
            )
            cat "${custom}" >"${ipv4}"
            for target in v1.14.12-padm.2 v1.15.0-beta.4-padm.1; do
                migrateSingBox116DeprecatedConfig backup "${warpRoot}/migration.log" "${target}"
                [[ -z "${backup}" ]]
                cmp -s "${ipv4}" "${custom}"
                cmp -s "${ipv6}" "${warpRoot}/before-v6.json"
            done
            (
                local singBoxConfigPath="${warpRoot}/preflight/conf/config/"
                mkdir -p "${singBoxConfigPath}"
                cp "${ipv4}" "${singBoxConfigPath}wireguard_endpoints_IPv4.json"
                ln -s "${ipv6}" "${singBoxConfigPath}wireguard_endpoints_IPv6.json"
                validateSingBoxConfigWithBinary() {
                    jq -e -s '
                      (.[0].endpoints[0].peers[0] | has("allowed_ips") | not) and
                      (.[1].endpoints[0].peers[0].allowed_ips == ["0.0.0.0/0","::/0"])
                    ' "${singBoxConfigPath}wireguard_endpoints_IPv4.json" "${singBoxConfigPath}wireguard_endpoints_IPv6.json" >"$2"
                }
                validateSingBoxPrereleaseConfigWithMigration /unused v1.15.0-beta.5 "${warpRoot}/preflight.log"
                cmp -s "${ipv4}" "${singBoxConfigPath}wireguard_endpoints_IPv4.json"
                [[ -L "${singBoxConfigPath}wireguard_endpoints_IPv6.json" ]]
            )
            (
                eval "$(declare -f commitGeneratedJsonFile | sed '1s/commitGeneratedJsonFile/realWarpCommitGeneratedJsonFile/')"
                commitGeneratedJsonFile() {
                    [[ "$2" != "${ipv6}" ]] || return 1
                    realWarpCommitGeneratedJsonFile "$@"
                }
                regressionExpectStatus 1 migrateSingBox116DeprecatedConfig backup "${warpRoot}/migration.log" v1.15.0-beta.5 || exit 1
                [[ -z "${backup}" ]] || exit 1
                cmp -s "${ipv4}" "${custom}" || exit 1
                cmp -s "${ipv6}" "${warpRoot}/before-v6.json" || exit 1
                [[ "$(stat -c %a "${ipv4}")" == 600 ]] || exit 1
            )
            migrateSingBox116DeprecatedConfig backup "${warpRoot}/migration.log" v1.15.0-beta.5-padm.1
            [[ -n "${backup}" ]]
            padmRemoveCleanupPath "${backup}"
            [[ "$(stat -c %a "${ipv4}")" == 600 ]]
            jq -e -s 'all(.[]; .endpoints[0].peers[0] | has("allowed_ips") | not)' "${ipv4}" "${ipv6}" >/dev/null
            migrateSingBox116DeprecatedConfig backup "${warpRoot}/migration.log" v1.15.0
            [[ -z "${backup}" ]]
            cp "${ipv4}" "${warpRoot}/flattened.json"
            jq -e '.endpoints[0].peers[0].allowed_ips == ["0.0.0.0/0","::/0"]' "${custom}" >/dev/null
            migrateSingBox116DeprecatedConfig backup "${warpRoot}/migration.log" v1.14.12-padm.2
            [[ -n "${backup}" ]]
            jq -es '.[0] == .[1]' "${ipv4}" "${custom}" >/dev/null
            jq -es '.[0] == .[1]' "${ipv6}" "${warpRoot}/before-v6.json" >/dev/null
            singBoxUpgradeMigrationRollback "${backup}"
            cmp -s "${ipv4}" "${warpRoot}/flattened.json"
        )

        (
            local installRoot="${root}/install-version-gate"
            local currentBinary="${installRoot}/sing-box"
            local currentCronet="${installRoot}/libcronet.so"
            local preparedDir preparedVersion
            local migrationCalls=0
            local serviceRunning=false

            mkdir -p "${installRoot}/conf/config"
            printf 'old-binary\n' >"${currentBinary}"
            printf 'old-cronet\n' >"${currentCronet}"
            chmod 755 "${currentBinary}"
            printf '%s\n' '{"legacy":true}' >"${installRoot}/conf/config/01.json"
            PADM_SINGBOX_BINARY="${currentBinary}"
            singBoxConfigPath="${installRoot}/conf/config/"
            singBoxCoreCPUVendor=-linux-amd64

            singBoxConfigInstalled() { return 0; }
            singBoxBinaryVersion() { printf '%s\n' "${preparedVersion}"; }
            ensureSingBoxTrafficStatsConfig() { return 0; }
            validateSingBoxConfigWithBinary() { return 0; }
            migrateSingBox116DeprecatedConfig() {
                migrationCalls=$((migrationCalls + 1))
                return 0
            }
            backupManagedFileToPath() {
                command cp -- "$1" "$2"
            }
            commitStagedCoreInstallFile() {
                command cp -- "$1" "$2" && chmod "$3" "$2"
            }
            runCoreServiceActionAllowFailure() {
                if [[ "${2:-}" == "stop" ]]; then
                    serviceRunning=false
                else
                    serviceRunning=true
                fi
                return 0
            }
            singBoxInstalled() { [[ -x "${currentBinary}" ]]; }
            singBoxRunning() { [[ "${serviceRunning}" == "true" ]]; }
            statusCard() { :; }
            successCard() { :; }
            errorCard() { :; }

            makePreparedDir() {
                local version=$1
                local dir="${installRoot}/prepared-${version}"
                local extracted="${dir}/sing-box-${version/v/}${singBoxCoreCPUVendor}"
                mkdir -p "${extracted}"
                printf '#!/usr/bin/env bash\nprintf "Tags: with_v2ray_api\\n"\n' >"${extracted}/sing-box"
                printf 'cronet\n' >"${extracted}/libcronet.so"
                chmod 755 "${extracted}/sing-box"
                printf '%s\n' "${dir}"
            }

            preparedVersion=v1.16.0
            preparedDir=$(makePreparedDir "${preparedVersion}")
            installDownloadedSingBoxBinary "${preparedVersion}" "${preparedDir}"
            [[ "${migrationCalls}" == "1" ]]

            preparedVersion=v1.14.0
            preparedDir=$(makePreparedDir "${preparedVersion}")
            installDownloadedSingBoxBinary "${preparedVersion}" "${preparedDir}"
            [[ "${migrationCalls}" == "2" ]]

            preparedVersion=v1.13.0
            preparedDir=$(makePreparedDir "${preparedVersion}")
            installDownloadedSingBoxBinary "${preparedVersion}" "${preparedDir}"
            [[ "${migrationCalls}" == "2" ]]

            (
                local failureOrder= installBackupDir="${installRoot}/migration-backup"
                local rollbackRc originalBinary originalCronet failureStatus="${installRoot}/failure-status.log"
                preparedVersion=v1.16.0
                migrateSingBox116DeprecatedConfig() {
                    printf -v "$1" '%s' "${installBackupDir}"
                    return 0
                }
                checkLogBackupRestore() {
                    failureOrder+=$'rollback\n'
                    return "${rollbackRc}"
                }
                runCoreServiceActionAllowFailure() {
                    if [[ "$2" == stop ]]; then
                        serviceRunning=false
                    else
                        failureOrder+=$'start\n'
                        serviceRunning=true
                    fi
                }
                statusCard() { printf '%s\n' "$*" >>"${failureStatus}"; }
                commitStagedCoreInstallFile() { return 1; }
                originalBinary=$(<"${currentBinary}")
                originalCronet=$(<"${currentCronet}")
                for rollbackRc in 0 1; do
                    mkdir -p "${installBackupDir}"
                    preparedDir=$(makePreparedDir "${preparedVersion}")
                    failureOrder=
                    : >"${failureStatus}"
                    regressionExpectStatus 1 installDownloadedSingBoxBinary "${preparedVersion}" "${preparedDir}"
                    [[ "$(<"${currentBinary}")" == "${originalBinary}" && "$(<"${currentCronet}")" == "${originalCronet}" ]]
                    if [[ "${rollbackRc}" == 0 ]]; then
                        [[ "${failureOrder}" == $'rollback\nstart\n' && "${serviceRunning}" == true && ! -e "${installBackupDir}" ]]
                    else
                        [[ "${failureOrder}" == $'rollback\n' && "${serviceRunning}" == false && -d "${installBackupDir}" ]]
                        compgen -G "${currentBinary%/*}/.${currentBinary##*/}.bak.*" >/dev/null
                        compgen -G "${currentCronet%/*}/.${currentCronet##*/}.bak.*" >/dev/null
                        grep -q '迁移配置恢复失败，已跳过旧服务启动' "${failureStatus}"
                    fi
                done
            )
        )

        (
            local preflightRoot="${root}/prerelease-migration"
            local preflightConfigDir="${preflightRoot}/conf/shards[1]*/"
            local preflightFile="${preflightConfigDir}01_rules.json"
            local preflightLog="${preflightRoot}/prerelease.log"
            local preflightMerged="${preflightRoot}/conf/config.json" preflightMergedBefore
            local preflightBefore validationCallsFile="${preflightRoot}/validation-calls" validationConfigDirFile="${preflightRoot}/validation-config-dir"
            mkdir -p "${preflightConfigDir}"
            printf '%s\n' '{"outbounds":[{"type":"direct","tag":"direct","domain_strategy":"prefer_ipv4"}],"route":{"rule_set":[{"type":"remote","tag":"legacy","url":"https://example.com/legacy.srs","download_detour":"direct"}]}}' >"${preflightFile}"
            printf '%s\n' '{"outbounds":[{"type":"wireguard"}]}' >"${preflightMerged}"
            preflightMergedBefore=$(<"${preflightMerged}")
            printf '0\n' >"${validationCallsFile}"
            preflightBefore=$(<"${preflightFile}")
            singBoxConfigPath="${preflightConfigDir}"
            downloadSingBoxReleaseBinaryToTemp() {
                local version=$1
                local binaryVar=$2
                local dirVar=$3
                local dir="${preflightRoot}/download"
                local extracted="${dir}/sing-box-${version/v/}-linux-amd64"
                mkdir -p "${extracted}"
                printf '#!/usr/bin/env bash\nexit 0\n' >"${extracted}/sing-box"
                chmod 755 "${extracted}/sing-box"
                printf -v "${binaryVar}" '%s' "${extracted}/sing-box"
                printf -v "${dirVar}" '%s' "${dir}"
            }
            singBoxBinaryVersion() { printf '%s\n' v1.16.0; }
            validateSingBoxConfigWithBinary() {
                local validationCalls validationConfigDir
                validationCalls=$(<"${validationCallsFile}")
                printf '%s\n' "$((validationCalls + 1))" >"${validationCallsFile}"
                validationConfigDir=$(singBoxConfigShardDir)
                printf '%s\n' "${validationConfigDir}" >"${validationConfigDirFile}"
                [[ -s "${validationConfigDir}01_rules.json" ]] || return 1
                if grep -Eq 'download_detour|domain_strategy' "${validationConfigDir}"*.json; then
                    return 1
                fi
                return 0
            }
            singBoxPrereleaseCompatibilityCard() { :; }

            checkSingBoxPrereleaseCompatibility v1.16.0 "${preflightLog}"
            [[ "$(<"${validationCallsFile}")" == "1" ]]
            [[ "$(<"${validationConfigDirFile}")" != "${preflightConfigDir}" && "$(<"${validationConfigDirFile}")" == *"/conf/shards[1]*/" ]]
            [[ "$(<"${preflightFile}")" == "${preflightBefore}" && "$(<"${preflightMerged}")" == "${preflightMergedBefore}" ]]
            grep -q '已迁移' "${preflightLog}"

            # 分片目录是链接时，预发布迁移仍只能修改独立副本。
            local preflightLinkedDir="${preflightRoot}/linked-shards"
            mv "${preflightConfigDir%/}" "${preflightLinkedDir}"
            ln -s "${preflightLinkedDir}" "${preflightConfigDir%/}"
            checkSingBoxPrereleaseCompatibility v1.16.0 "${preflightLog}"
            [[ "$(<"${validationCallsFile}")" == 2 ]]
            [[ "$(<"${preflightFile}")" == "${preflightBefore}" && "$(<"${preflightMerged}")" == "${preflightMergedBefore}" ]]

            printf '%s\n' '{"outbounds":[{"type":"direct","domain_strategy":"prefer_ipv4","domain_resolver":"dns-conflict"}]}' >"${preflightFile}"
            preflightBefore=$(<"${preflightFile}")
            regressionExpectStatus 1 checkSingBoxPrereleaseCompatibility v1.16.0 "${preflightLog}"
            [[ "$(<"${preflightFile}")" == "${preflightBefore}" && "$(<"${preflightMerged}")" == "${preflightMergedBefore}" && "$(<"${validationCallsFile}")" == 2 ]]
        )

        jq -e '
          (.dns | has("independent_cache") | not) and
          any(.http_clients[]; .tag == "rule-set-proxy" and .detour == "proxy") and
          .route.default_http_client == "rule-set-proxy" and
          .route.default_domain_resolver == "dns-local" and
          all(.route.rule_set[]; has("download_detour") | not)
        ' "${PROJECT_ROOT}/documents/sing-box.json" >/dev/null
    )
}

runRegressionPlatformSmoke() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_PLATFORM_SMOKE_JOBS:-4}" \
        runParallelRegressionRunners "${TMP_DIR}/platform-smoke-${BASHPID:-$$}" \
        archive-safety runInstallRefreshRejectsUnsupportedArchiveEntriesRegression \
        refresh-restore runInstallRefreshRestoresBackupRegression \
        module-lock runInstallModuleLockSerializesLoadRegression \
        module-manifest runInstallModuleManifestCompleteRegression
}

runRegressionFastSmoke() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_FAST_SMOKE_JOBS:-4}" \
        runParallelRegressionRunners "${TMP_DIR}/fast-smoke-${BASHPID:-$$}" \
        commit-generated-file-directory-target runCommitGeneratedFileRejectsDirectoryTargetRegression \
        wireguard-nginx-path-safety runWriteWireGuardControlNginxPathSafetyRegression \
        wireguard-nginx-systemd-dropin runSubscriptionWireGuardNginxSystemdDropInRegression \
        random-uuid-entropy runRandomUuidEntropyFallbackRegression \
        auto-install-user-validation runAutoInstallUserValidationRegression \
        remove-install-path-safety runRemoveInstallPathSafetyRegression \
        subscription-sync-path-safety runSubscriptionSyncPathSafetyRegression
}

runDockerPhase1Regression() {
    bash "${PROJECT_ROOT}/docker/tests/phase1.sh"
}

runDockerMenuRegression() {
    if [[ "${PADM_DOCKER_CONTRACTS_SHARED_CHECKS:-0}" == 1 && "${PADM_DOCKER_MENU_SCOPE:-full}" == full ]]; then
        PADM_REGRESSION_PARALLEL_JOBS=2 runParallelRegressionRunners \
            "${TMP_DIR}/docker-menu-${BASHPID:-$$}" \
            menu runDockerMenuCiMainRegression routing runDockerMenuCiRoutingRegression
        return $?
    fi
    bash "${PROJECT_ROOT}/docker/tests/menu.sh"
}

runDockerMenuCiMainRegression() {
    PADM_DOCKER_MENU_SCOPE=ci-main runDockerMenuRegression
}

runDockerMenuCiRoutingRegression() {
    PADM_DOCKER_MENU_SCOPE=ci-routing runDockerMenuRegression
}

runDockerReleaseRegression() {
    bash "${PROJECT_ROOT}/docker/tests/release.sh"
}

runDockerSetupRegression() {
    bash "${PROJECT_ROOT}/docker/tests/setup.sh" "$@"
}

runDockerProtocolRegression() {
    bash "${PROJECT_ROOT}/docker/tests/protocol.sh"
}

runDockerRealityRegression() {
    bash "${PROJECT_ROOT}/docker/tests/reality.sh"
}

runDockerRealityParametersRegression() {
    PADM_DOCKER_TEST_FIXTURE_ONLY="${PADM_DOCKER_CONTRACTS_SHARED_CHECKS:-0}" \
        bash "${PROJECT_ROOT}/docker/tests/reality-parameters.sh" "${1:-all}"
}

runDockerVlessEncryptionRegression() {
    bash -n "${PROJECT_ROOT}/docker/tests/vless-encryption.sh" &&
        checkDockerScripts lib/{bundle,lifecycle,menu,services,setup}.sh tests/vless-encryption.sh &&
        bash "${PROJECT_ROOT}/docker/tests/vless-encryption.sh"
}

runDockerVlessEncryptionRealRegression() {
    python3 "${PROJECT_ROOT}/docker/tests/vless-encryption-real.py"
}

runDockerRealityTargetsRegression() {
    PADM_DOCKER_TEST_FIXTURE_ONLY="${PADM_DOCKER_CONTRACTS_SHARED_CHECKS:-0}" \
        bash "${PROJECT_ROOT}/docker/tests/reality-targets.sh"
}

runDockerRealityTargetLibraryRegression() {
    bash "${PROJECT_ROOT}/docker/tests/reality-target-library.sh"
}

runDockerHysteria2Regression() {
    bash "${PROJECT_ROOT}/docker/tests/hysteria2.sh"
}

runDockerAnyTlsRegression() {
    bash "${PROJECT_ROOT}/docker/tests/anytls.sh"
}

runDockerNaiveRegression() {
    bash "${PROJECT_ROOT}/docker/tests/naive.sh"
}

runDockerShadowsocksRegression() {
    bash "${PROJECT_ROOT}/docker/tests/shadowsocks.sh"
}

runDockerShadowsocksRotationRegression() {
    bash -n "${PROJECT_ROOT}/docker/tests/shadowsocks-rotation.sh" &&
        checkDockerScripts lib/{accounts,lifecycle,menu,setup}.sh tests/shadowsocks-rotation.sh &&
        bash "${PROJECT_ROOT}/docker/tests/shadowsocks-rotation.sh"
}

runDockerShadowsocksRealRegression() {
    bash -n "${PROJECT_ROOT}/docker/tests/shadowsocks-real.sh" &&
        shellcheck --severity=error "${PROJECT_ROOT}/docker/tests/shadowsocks-real.sh" &&
        bash "${PROJECT_ROOT}/docker/tests/shadowsocks-real.sh"
}

runDockerSubscriptionPublicationRealRegression() {
    bash -n "${PROJECT_ROOT}/docker/tests/subscription-publication-real.sh" &&
        shellcheck --severity=error "${PROJECT_ROOT}/docker/tests/"{subscription-publication-real,vmess-real}.sh &&
        bash "${PROJECT_ROOT}/docker/tests/subscription-publication-real.sh"
}

runDockerSubscriptionSiteRealRegression() {
    PADM_TEST_SUBSCRIPTION_SITE_TEMPLATE=photos runDockerSubscriptionPublicationRealRegression
}

runDockerAcmeRecoveryRealRegression() {
    bash -n "${PROJECT_ROOT}/docker/tests/acme-recovery-real.sh" &&
        shellcheck --severity=error "${PROJECT_ROOT}/docker/tests/acme-recovery-real.sh" &&
        bash "${PROJECT_ROOT}/docker/tests/acme-recovery-real.sh"
}

runDockerTuicRegression() {
    bash "${PROJECT_ROOT}/docker/tests/tuic.sh"
}

runDockerTrojanRegression() {
    bash "${PROJECT_ROOT}/docker/tests/trojan.sh"
}

runDockerVmessRegression() {
    bash "${PROJECT_ROOT}/docker/tests/vmess.sh"
}

runDockerHttpupgradeRegression() {
    bash "${PROJECT_ROOT}/docker/tests/httpupgrade.sh"
}

runDockerGrpcTlsRegression() {
    bash "${PROJECT_ROOT}/docker/tests/grpc-tls.sh"
}

runDockerTraditionalTlsRegression() {
    PADM_DOCKER_TEST_FIXTURE_ONLY="${PADM_DOCKER_CONTRACTS_SHARED_CHECKS:-0}" \
        bash "${PROJECT_ROOT}/docker/tests/traditional-tls.sh"
}

runDockerPermissionsRegression() {
    bash "${PROJECT_ROOT}/docker/tests/permissions.sh"
}

runDockerTlsRegression() {
    bash "${PROJECT_ROOT}/docker/tests/tls.sh"
}

runDockerRenewalRegression() {
    bash "${PROJECT_ROOT}/docker/tests/renewal.sh"
}

runDockerPhase2Regression() {
    bash "${PROJECT_ROOT}/docker/tests/phase2.sh"
}

runDockerPhase3Regression() {
    bash "${PROJECT_ROOT}/docker/tests/phase3.sh"
}

runDockerPhase4Regression() {
    bash "${PROJECT_ROOT}/docker/tests/phase4.sh"
}

runDockerPhase5Regression() {
    bash "${PROJECT_ROOT}/docker/tests/phase5.sh"
}

runDockerPhase6Regression() {
    bash "${PROJECT_ROOT}/docker/tests/phase6.sh"
}

runRegressionPlatformUpdate() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_PLATFORM_UPDATE_JOBS:-2}" \
        runParallelRegressionRunners "${TMP_DIR}/platform-update-parallel-${BASHPID:-$$}" \
        update-padm-version-prompt runUpdatePadmVersionPromptRegression \
        update-padm-single-ref runUpdatePadmSingleRefRegression \
        update-padm-signal-rollback runUpdatePadmSignalRollbackRegression
}

runRegressionPlatformRefresh() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_PLATFORM_REFRESH_JOBS:-3}" \
        runParallelRegressionRunners "${TMP_DIR}/platform-refresh-parallel-${BASHPID:-$$}" \
        install-refresh-ref-fail-closed runInstallRefreshRefFailClosedRegression \
        install-refresh-keep-ref-on-lookup-fail runInstallRefreshKeepsRefWhenRemoteLookupFailsRegression \
        install-refresh-rejects-unsafe-script-dir runInstallRefreshRejectsUnsafeScriptDirRegression \
        install-refresh-rejects-unsafe-archive runInstallRefreshRejectsUnsafeArchiveRegression \
        install-refresh-rejects-unsupported-archive-entry runInstallRefreshRejectsUnsupportedArchiveEntriesRegression \
        install-refresh-restore runInstallRefreshRestoresBackupRegression \
        install-refresh-signal-restores-and-exits runInstallRefreshSignalRestoresAndExitsRegression \
        install-module-lock-serializes-load runInstallModuleLockSerializesLoadRegression \
        install-refresh-rejects-entry-mismatch runInstallRefreshRejectsEntryMismatchRegression \
        install-refresh-ref-commit-rollback runInstallRefreshRefCommitRollbackRegression
}

runRegressionPlatformRestFoundation() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_PLATFORM_REST_JOBS:-3}" \
        runParallelRegressionRunners "${TMP_DIR}/platform-rest-foundation-${BASHPID:-$$}" \
        release-workflow-version runReleaseWorkflowVersionRegression \
        version-helpers runVersionHelpersRegression \
        regression-bootstrap-local-env-fallback runRegressionBootstrapLocalEnvFallbackRegression \
        cleanup-trap runCleanupTrapRegression \
        cleanup-trap-relative-path runCleanupTrapRelativePathRegression \
        clean-directory-safety runCleanDirectoryContentSafetyRegression \
        managed-file-backup-manifest runManagedFileBackupManifestRegression \
        managed-file-backup-manifest-validator runManagedFileBackupManifestValidatorRegression \
        remove-managed-files-ignore-failure runRemoveManagedFilesIgnoreFailureRegression \
        remove-managed-path-ignore-failure runRemoveManagedPathIgnoreFailureRegression \
        check-log-backup-restore runCheckLogBackupMissingRestoreRegression \
        install-entry-refresh runInstallEnsureModulesRegression \
        install-module-paths runInstallModulePathsRegression
}

runRegressionPlatformRestInstall() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_PLATFORM_REST_JOBS:-3}" \
        runParallelRegressionRunners "${TMP_DIR}/platform-rest-install-${BASHPID:-$$}" \
        install-module-manifest-complete runInstallModuleManifestCompleteRegression \
        install-module-manifest-requires-sha256 runInstallModuleManifestRequiresSha256Regression \
        subscribe-nginx-location-pattern runSubscribeNginxLocationPatternRegression \
        install-early-capability-list runInstallEarlyCapabilityListRegression \
        install-menu-recommended-ids runInstallMenuRecommendedIdsRegression \
        validate-install-loads-runtime runValidateInstallLoadsRuntimeRegression \
        validate-install-temp-root-parent-shell runValidateInstallTempRootStaysInParentShellRegression \
        deployment-mode-contract runDeploymentModeContractRegression \
        deployment-schema-contract runDeploymentSchemaContractRegression \
        install-entry-symlink runInstallEntrySymlinkPathRegression \
        alias-install-metadata runAliasInstallMetadataCopyRegression \
        install-sync-signal-rollback runInstallSyncSignalRollbackRegression \
        alias-install-mode-rollback runAliasInstallModeMarkerRollbackRegression \
        alias-install-same-target runAliasInstallSameTargetRegression \
        alias-install-rejects-unsafe-target runAliasInstallRejectsUnsafeTargetRegression \
        alias-install-rejects-unsafe-home runAliasInstallRejectsUnsafeHomeFallbackRegression \
        xray-stats-jq runXrayTrafficStatsJqCompatibilityRegression \
        local-traffic-accounts runLocalTrafficAccountsBatchRegression
}

runRegressionPlatformRestSystem() {
    runRegressionStep dpkg-installed-pattern runDpkgInstalledPatternRegression
    runRegressionStep dpkg-query-installed-pattern runDpkgQueryInstalledPatternRegression
    runRegressionStep rhel-like-detection runRhelLikeDetectionRegression
    runRegressionStep fedora-detection runFedoraDetectionRegression
    runRegressionStep port-hopping-without-persistent runPortHoppingWithoutPersistentRegression
    runRegressionStep port-hopping-menu-command-lookup runPortHoppingMenuUsesCommandLookupRegression
}

runRegressionPlatformRest() {
    runParallelRegressionRunners "${TMP_DIR}/platform-rest-parallel-${BASHPID:-$$}" \
        foundation runRegressionPlatformRestFoundation \
        install runRegressionPlatformRestInstall \
        system runRegressionPlatformRestSystem
}

runWriteSubscribeNginxPathSafetyRegression() { runWriteNginxPathSafetyRegression writeSubscribeNginxConfig subscribe.conf; }
runWriteAloneNginxPathSafetyRegression() { runWriteNginxPathSafetyRegression writeAloneNginxConfig alone.conf; }

runRegressionFastOnlySafety() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_FAST_SAFETY_JOBS:-3}" \
        runParallelRegressionRunners "${TMP_DIR}/fast-safety-parallel-${BASHPID:-$$}" \
        commit-generated-file-directory-target runCommitGeneratedFileRejectsDirectoryTargetRegression \
        restore-managed-file-directory-target runRestoreManagedFileFromBackupRejectsDirectoryTargetRegression \
        github-release-direct-fallback runGitHubReleaseAssetDirectFallbackRegression \
        download-arg-missing-value runDownloadArgumentMissingValueRegression \
        fetch-url-wget-hard-limit runFetchUrlWgetHardLimitRegression \
        github-release-arg-missing-value runGitHubReleaseArgumentMissingValueRegression \
        native-install-docker-guard runNativeInstallDockerGuardRegression \
        remove-install-path-retry runRemoveInstallPathRetryRegression \
        remove-install-path-file-mode runRemoveInstallPathFileModeRegression \
        uninstall-padm-root-scope runUninstallPadmRootScopeRegression \
        remove-install-path-safety runRemoveInstallPathSafetyRegression \
        remove-nginx-default-conf-safety runRemoveNginxDefaultConfSafetyRegression \
        clean-agent-nginx-conf-safety runCleanAgentNginxConfSafetyRegression \
        uninstall-subscribe-nginx-path-safety runUninstallSubscribeNginxPathSafetyRegression \
        check-port-open-nginx-path-safety runCheckPortOpenNginxPathSafetyRegression \
        write-subscribe-nginx-path-safety runWriteSubscribeNginxPathSafetyRegression \
        write-wireguard-control-nginx-path-safety runWriteWireGuardControlNginxPathSafetyRegression \
        wireguard-firewall-lifecycle runSubscriptionWireGuardFirewallLifecycleRegression \
        wireguard-nginx-disable-lifecycle runSubscriptionWireGuardNginxDisableLifecycleRegression \
        write-alone-nginx-path-safety runWriteAloneNginxPathSafetyRegression \
        install-nginx-alpine-default-path-safety runInstallNginxAlpineDefaultPathSafetyRegression \
        install-nginx-static-unsafe-path runInstallNginxStaticRejectsUnsafePathRegression \
        install-nginx-static-preparation-failure runInstallNginxStaticPreservesLiveSiteOnPreparationFailureRegression \
        subscription-sync-path-safety runSubscriptionSyncPathSafetyRegression \
        subscription-sync-config-directory-target runSubscriptionSyncConfigRestoreRejectsDirectoryTargetRegression \
        subscription-sync-create-local-apply-backups-rollback runSubscriptionSyncCreateLocalApplyBackupsRollbackRegression \
        state-readers-clear-stale-values runStateReadersClearStaleValuesRegression \
        read-install-type-keeps-sing-box-shards runReadInstallTypeKeepsSingBoxShardsRegression \
        check-log-backup-output-variable runCheckLogBackupOutputVariableRegression \
        suppressed-regression-failure-propagation runSuppressedRegressionFailurePropagationRegression \
        subscription-sync-config-unmanaged-target runSubscriptionSyncConfigRestoreRejectsUnmanagedFileRegression \
        subscription-sync-missing-restore-scope runSubscriptionSyncMissingRestoreScopeRegression \
        no-third-party-qr-service runNoThirdPartyQrServiceRegression \
        install-refresh-download-bounds runInstallRefreshDownloadBoundsRegression
}

runRegressionFastOnlyOutputAutoInstall() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_FAST_OUTPUT_JOBS:-2}" \
        runParallelRegressionRunners "${TMP_DIR}/fast-output-auto-install-${BASHPID:-$$}" \
        auto-install-generated-identity runAutoInstallGeneratedIdentityRegression \
        random-uuid-entropy-fallback runRandomUuidEntropyFallbackRegression \
        auto-install-uuid-validation runAutoInstallUuidValidationRegression \
        auto-install-user-validation runAutoInstallUserValidationRegression \
        auto-install-empty-defaults runAutoInstallAllowsEmptyDefaultRegression \
        auto-install-missing-required-no-stdin runAutoInstallDoesNotReadMissingRequiredValueRegression \
        auto-install-tls-domain-missing-returns runAutoInstallTlsDomainMissingReturnsRegression \
        auto-install-two-digit-single-protocol runAutoInstallTwoDigitSingleProtocolRegression
}

runRegressionFastOnlyOutputRest() {
    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_FAST_OUTPUT_JOBS:-2}" \
        runParallelRegressionRunners "${TMP_DIR}/fast-output-rest-${BASHPID:-$$}" \
        client-name-suffix-preserves-random-prefix runClientNameSuffixPreservesRandomPrefixRegression \
        subscribe-local-cleanup runInitSubscribeLocalConfigCleansAllFormatsRegression \
        subscription-output-random-user runSubscriptionOutputRandomUserRegression \
        local-protocol-links runLocalProtocolLinksRegression \
        shortlink-worker runShortlinkWorkerRegression \
        shortlink-deploy-script runShortlinkDeployScriptRegression \
        show-accounts-optional-step runShowAccountsOptionalStepRegression \
        subscription-account-port-fallback runSubscriptionAccountPortFallbackRegression \
        dual-core-shared-protocol-dispatch runDualCoreSharedProtocolDispatchRegression \
        show-accounts-xray-singbox-assist runShowAccountsXrayWithSingBoxAssistRegression \
        xray-vmess-httpupgrade-subscription-path runXrayVmessHTTPUpgradeSubscriptionPathRegression \
        show-accounts-singbox-reality-grpc runShowAccountsSingBoxRealityGrpcRegression \
        trojan-grpc-account-template-filename runTrojanGrpcAccountUsesTemplateFilenameRegression \
        trojan-fallback-subscribe-entry runTrojanFallbackSubscribeUsesTlsEntryRegression \
        trojan-fallback-template-frontend runTrojanFallbackTemplateCreatesTlsFrontendRegression \
        parse-install-args-missing-value runParseInstallArgsMissingValueRegression \
        locale-unset-printN runLocaleEchoContentUnsetPrintNRegression \
        httpupgrade-incremental-starts-nginx runSingBoxHttpUpgradeIncrementalStartsNginxRegression \
        httpupgrade-rejects-unsafe-nginx-path runSingBoxHttpUpgradeRejectsUnsafeNginxPathRegression \
        allow-port-optional-protocol runAllowPortOptionalProtocolRegression \
        core-client-optional-args runCoreClientOptionalArgsRegression
}
