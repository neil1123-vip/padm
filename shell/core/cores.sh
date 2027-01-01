#!/usr/bin/env bash

coreArchiveEntryIsSafe() {
    local entryPath=$1
    local normalizedPath segment
    local -a pathSegments
    [[ -n "${entryPath}" ]] || return 1
    normalizedPath="${entryPath}"
    while [[ "${normalizedPath}" == ./* ]]; do
        normalizedPath="${normalizedPath#./}"
    done
    normalizedPath="${normalizedPath%/}"
    [[ -n "${normalizedPath}" && "${normalizedPath}" != /* ]] || return 1
    IFS='/' read -r -a pathSegments <<<"${normalizedPath}"
    for segment in "${pathSegments[@]}"; do
        [[ -n "${segment}" && "${segment}" != "." && "${segment}" != ".." ]] || return 1
    done
}

coreArchiveExpandedSizeIsSafe() {
    local archiveType=$1
    local archiveFile=$2
    local entryList=$3
    local maxEntries=${4:-4096} maxBytes=${5:-268435456}
    local entryCount expandedBytes

    entryCount=$(wc -l <"${entryList}") || return 1
    [[ "${entryCount}" =~ ^[[:space:]]*[0-9]+[[:space:]]*$ ]] || return 1
    entryCount=${entryCount//[[:space:]]/}
    ((entryCount <= maxEntries)) || return 1
    case "${archiveType}" in
    zip) expandedBytes=$(set -o pipefail; { unzip -p "${archiveFile}" 2>/dev/null || true; } | head -c 268435457 | wc -c) || return 1 ;;
    tar) expandedBytes=$(set -o pipefail; { tar -xOzf "${archiveFile}" 2>/dev/null || true; } | head -c "$((maxBytes + 1))" | wc -c) || return 1 ;;
    *) return 1 ;;
    esac
    [[ "${expandedBytes}" =~ ^[[:space:]]*[0-9]+[[:space:]]*$ ]] || return 1
    expandedBytes=${expandedBytes//[[:space:]]/}
    ((expandedBytes <= maxBytes))
}

validateCoreZipArchive() {
    local archiveFile=$1
    local entryList detailList entry entryCount detailCount
    padmCreateTempPath entryList "$(coreTmpFilePath padm-core-zip-entries.XXXXXX)" || return 1
    padmCreateTempPath detailList "$(coreTmpFilePath padm-core-zip-details.XXXXXX)" || { padmRemoveCleanupPath "${entryList}"; return 1; }
    if ! unzip -Z1 "${archiveFile}" >"${entryList}" 2>/dev/null; then
        padmRemoveCleanupPath "${entryList}"
        padmRemoveCleanupPath "${detailList}"
        return 1
    fi
    while IFS= read -r entry; do
        coreArchiveEntryIsSafe "${entry}" || { padmRemoveCleanupPath "${entryList}"; padmRemoveCleanupPath "${detailList}"; return 1; }
    done <"${entryList}"
    if ! unzip -Z -l "${archiveFile}" >"${detailList}" 2>/dev/null; then
        padmRemoveCleanupPath "${entryList}"
        padmRemoveCleanupPath "${detailList}"
        return 1
    fi
    entryCount=$(wc -l <"${entryList}") || { padmRemoveCleanupPath "${entryList}"; padmRemoveCleanupPath "${detailList}"; return 1; }
    [[ "${entryCount}" =~ ^[[:space:]]*[0-9]+[[:space:]]*$ ]] || { padmRemoveCleanupPath "${entryList}"; padmRemoveCleanupPath "${detailList}"; return 1; }
    entryCount=${entryCount//[[:space:]]/}
    detailCount=$(awk 'length($1) == 10 && $1 ~ /^[-d][rwxStTs-]+$/ { count++ } END { print count + 0 }' "${detailList}") || { padmRemoveCleanupPath "${entryList}"; padmRemoveCleanupPath "${detailList}"; return 1; }
    [[ "${detailCount}" == "${entryCount}" ]] || { padmRemoveCleanupPath "${entryList}"; padmRemoveCleanupPath "${detailList}"; return 1; }
    if ! coreArchiveExpandedSizeIsSafe zip "${archiveFile}" "${entryList}"; then
        padmRemoveCleanupPath "${entryList}"
        padmRemoveCleanupPath "${detailList}"
        return 1
    fi
    padmRemoveCleanupPath "${entryList}"
    padmRemoveCleanupPath "${detailList}"
}

validateCoreTarArchive() {
    local archiveFile=$1
    local maxEntries=${2:-4096} maxBytes=${3:-268435456}
    local entryList detailList entry line lineType
    padmCreateTempPath entryList "$(coreTmpFilePath padm-core-tar-entries.XXXXXX)" || return 1
    padmCreateTempPath detailList "$(coreTmpFilePath padm-core-tar-details.XXXXXX)" || { padmRemoveCleanupPath "${entryList}"; return 1; }
    if ! tar -tzf "${archiveFile}" >"${entryList}" 2>/dev/null; then
        padmRemoveCleanupPath "${entryList}"
        padmRemoveCleanupPath "${detailList}"
        return 1
    fi
    while IFS= read -r entry; do
        coreArchiveEntryIsSafe "${entry}" || { padmRemoveCleanupPath "${entryList}"; padmRemoveCleanupPath "${detailList}"; return 1; }
    done <"${entryList}"
    if ! tar -tvzf "${archiveFile}" >"${detailList}" 2>/dev/null; then
        padmRemoveCleanupPath "${entryList}"
        padmRemoveCleanupPath "${detailList}"
        return 1
    fi
    while IFS= read -r line; do
        lineType="${line:0:1}"
        case "${lineType}" in
        - | d) ;;
        *) padmRemoveCleanupPath "${entryList}"; padmRemoveCleanupPath "${detailList}"; return 1 ;;
        esac
    done <"${detailList}"
    coreArchiveExpandedSizeIsSafe tar "${archiveFile}" "${entryList}" "${maxEntries}" "${maxBytes}" || { padmRemoveCleanupPath "${entryList}"; padmRemoveCleanupPath "${detailList}"; return 1; }
    padmRemoveCleanupPath "${entryList}"
    padmRemoveCleanupPath "${detailList}"
}

coreExtractedFileIsRegular() {
    [[ -f "$1" && ! -L "$1" ]]
}

downloadXrayReleaseBinaryToTempDir() {
    local version=$1
    local tmpDir=$2
    local binary="${tmpDir}/xray"
    local actualVersion

    if ! downloadGitHubReleaseAsset -P "${tmpDir}/" XTLS/Xray-core "${version}" "${xrayCoreCPUVendor}.zip"; then
        return 1
    fi
    if ! validateCoreZipArchive "${tmpDir}/${xrayCoreCPUVendor}.zip"; then
        return 2
    fi
    if ! unzip -o "${tmpDir}/${xrayCoreCPUVendor}.zip" -d "${tmpDir}" >/dev/null 2>&1; then
        return 2
    fi
    coreExtractedFileIsRegular "${binary}" && [[ -x "${binary}" ]] || return 3
    actualVersion=$(xrayBinaryVersion "${binary}" || true)
    if [[ -z "${actualVersion}" || "${actualVersion#v}" != "${version#v}" ]]; then
        errorCard "Xray-core 版本校验失败: 目标 ${version}，实际 ${actualVersion:-无法解析}"
        return 4
    fi
}

downloadSingBoxReleaseBinaryToTempDir() {
    local version=$1
    local tmpDir=$2
    local asset="sing-box-${version/v/}${singBoxCoreCPUVendor}.tar.gz"
    local extractedDir="${tmpDir}/sing-box-${version/v/}${singBoxCoreCPUVendor}"
    local binary="${extractedDir}/sing-box"

    if ! downloadGitHubReleaseAsset -P "${tmpDir}/" neil1123-vip/padm "sing-box-${version}" "${asset}"; then
        errorCard "sing-box 统计版安装包不可用: ${version}，请检查该版本的构建发布状态"
        return 1
    fi
    if ! validateCoreTarArchive "${tmpDir}/${asset}"; then
        return 2
    fi
    if ! tar zxf "${tmpDir}/${asset}" -C "${tmpDir}" >/dev/null 2>&1; then
        return 2
    fi
    coreExtractedFileIsRegular "${extractedDir}/libcronet.so" || return 3
    coreExtractedFileIsRegular "${binary}" && [[ -x "${binary}" ]] || return 4
    if [[ "$(singBoxBinaryVersion "${binary}")" != "${version}" ||
        "$(singBoxV2rayApiCapability "${binary}")" != supported ]]; then
        errorCard "sing-box 统计版版本或 with_v2ray_api 能力校验失败"
        return 4
    fi
}

checkSingBoxStatsReleaseAsset() {
    local version=$1 tmpDir=$2 metadata count
    local asset="sing-box-${version#v}${singBoxCoreCPUVendor}.tar.gz"
    local url="https://api.github.com/repos/neil1123-vip/padm/releases/tags/sing-box-${version}"
    singBoxUpstreamVersion "${version}" >/dev/null || return 1
    # 只有明确的 404 或缺资产才提供编译入口，网络、限流和校验失败不能改走来源。
    if ! metadata=$(fetchUrlToStdout "${url}" 1); then
        local status
        status=$(curl -sSL --connect-timeout 10 --max-time 30 -o /dev/null -w '%{http_code}' "${url}") || return 1
        [[ "${status}" == 404 ]] && return 5
        return 1
    fi
    count=$(jq -ser --arg tag "sing-box-${version}" --arg asset "${asset}" '
        select(length == 1) | .[0] |
        select(type == "object" and .tag_name == $tag and .draft == false and
            (.assets | type) == "array") |
        [.assets[] | select(.name == $asset)] | length
    ' <<<"${metadata}") || return 1
    [[ "${count}" == 0 ]] && return 5
    [[ "${count}" == 1 ]]
}

prepareSingBoxUpgradeBinary() {
    local version=$1 tmpDir=$2 status=0 answer=
    checkSingBoxStatsReleaseAsset "${version}" "${tmpDir}" || status=$?
    case "${status}" in
    0) downloadSingBoxReleaseBinaryToTempDir "${version}" "${tmpDir}" ;;
    5)
        statusCard "sing-box 本机编译" "该版本尚无统计包：${version}" "编译期间当前服务继续运行，失败保留当前核心"
        autoRead sing_box_local_build_confirm "是否下载源码和 Go 工具链并在本机编译？[y/N]:" answer || return 1
        [[ "${answer}" == y ]] || { coreCancelledStatusCard "未更新 sing-box"; return 1; }
        local logFile
        padmCreateTmpRootPath logFile padm-sing-box-build.XXXXXX || return 1
        padmForgetCleanupPath "${logFile}"
        statusCard "sing-box 本机编译" "目标版本：${version}" "构建日志：${logFile}"
        if ! padmRunCancelableCommand buildSingBoxReleaseBinaryToTempDir "${version}" "${tmpDir}" >"${logFile}" 2>&1; then
            errorCard "sing-box 本机编译失败，已保留当前核心" "排查日志：${logFile}"
            return 1
        fi
        ;;
    *) errorCard "sing-box 统计包状态查询失败，已取消更新"; return 1 ;;
    esac
}

ensureSingBoxBuildGo() {
    local sourceDir=$1 cacheDir=$2 arch=$3 outVar=$4
    local minimum goVersion metadata selected digest= archive toolRoot cachedPath
    [[ ! -L "${cacheDir}/toolchains" ]] || return 1
    minimum=$(singBoxMinimumGoVersion "${sourceDir}") || return 1
    if metadata=$(fetchUrlToStdout 'https://go.dev/dl/?mode=json&include=all' 3); then
        selected=$(singBoxGoArchive "${minimum}" "${arch}" <<<"${metadata}") || return 1
        read -r goVersion digest <<<"${selected}"
    else
        # 离线只复用满足源码最低要求的现有工具链。
        goVersion=$(
            {
                printf '%s\n' "${minimum}"
                for cachedPath in "${cacheDir}/toolchains/go${minimum%.*}."*-"${arch}"; do
                    cachedPath=${cachedPath##*/go}
                    cachedPath=${cachedPath%-"${arch}"}
                    [[ ! "${cachedPath}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || printf '%s\n' "${cachedPath}"
                done
            } | sort -V | tail -n 1
        ) || return 1
    fi
    toolRoot="${cacheDir}/toolchains/go${goVersion}-${arch}"
    for cachedPath in "${toolRoot}" "${toolRoot}/go" "${toolRoot}/go/bin" "${toolRoot}/go/bin/go"; do
        [[ ! -L "${cachedPath}" ]] || return 1
    done
    if [[ ! -x "${toolRoot}/go/bin/go" ]]; then
        [[ -n "${digest}" ]] || return 1
        padmCreateTempPath archive "${cacheDir}/.go-download.XXXXXX" || return 1
        downloadUrlToFileBounded "https://go.dev/dl/go${goVersion}.linux-${arch}.tar.gz" "${archive}" 134217728 300 || return 1
        printf '%s  %s\n' "${digest}" "${archive}" | sha256sum --check --strict - || return 1
        validateCoreTarArchive "${archive}" 30000 805306368 || return 1
        local stage
        padmCreateTempPath stage -d "${cacheDir}/.go.XXXXXX" || return 1
        tar -xzf "${archive}" -C "${stage}" || return 1
        padmEnsureSafeDirectory "$(dirname -- "${toolRoot}")" || return 1
        [[ ! -e "${toolRoot}" ]] || return 1
        mv -T -- "${stage}" "${toolRoot}" || return 1
        padmForgetCleanupPath "${stage}"
        rm -f -- "${archive}" || return 1
    fi
    [[ ! -L "${toolRoot}" && ! -L "${toolRoot}/go" && ! -L "${toolRoot}/go/bin" &&
        -f "${toolRoot}/go/bin/go" && ! -L "${toolRoot}/go/bin/go" ]] || return 1
    [[ "$("${toolRoot}/go/bin/go" version)" == "go version go${goVersion} linux/${arch}" ]] || return 1
    printf -v "${outVar}" '%s' "${toolRoot}/go/bin"
}

buildSingBoxReleaseBinaryToTempDir() (
    set -euo pipefail
    local version=$1 tmpDir=$2 arch sourceCommit sourceDir goBin cacheParent cacheMode cachePath upstreamVersion upstreamAsset
    case "$(uname -s):$(uname -m):${singBoxCoreCPUVendor}" in
    Linux:x86_64:-linux-amd64) arch=amd64 ;;
    Linux:aarch64:-linux-arm64) arch=arm64 ;;
    *) errorCard "本机编译仅支持原生 Linux amd64/arm64"; return 1 ;;
    esac
    upstreamVersion=$(singBoxUpstreamVersion "${version}") || return 1
    [[ "$(singBoxBuildVersion "${version}")" == "${version}" ]] || return 1
    local cacheDir="${PADM_SINGBOX_BUILD_CACHE:-/etc/padm/cache/sing-box-build}"
    local asset="sing-box-${version#v}-linux-${arch}.tar.gz"
    upstreamAsset="sing-box-${upstreamVersion#v}-linux-${arch}.tar.gz"
    local extractedDir="${tmpDir}/${asset%.tar.gz}"
    cacheDir=$(padmRequireSafeAbsolutePath "${cacheDir}") || return 1
    cacheParent="${cacheDir}"
    while [[ "${cacheParent}" != / ]]; do
        [[ ! -L "${cacheParent}" ]] || return 1
        cacheParent=$(dirname -- "${cacheParent}")
    done
    for cachePath in "${cacheDir}" "${cacheDir}/toolchains" "${cacheDir}/modules" "${cacheDir}/build" "${cacheDir}/gopath"; do
        [[ ! -L "${cachePath}" ]] || return 1
        padmEnsureSafeDirectory "${cachePath}" || return 1
        [[ "$(stat -c %u -- "${cachePath}")" == "${EUID}" ]] || return 1
        cacheMode=$(stat -c %a -- "${cachePath}") || return 1
        (( (8#${cacheMode} & 0022) == 0 )) || return 1
        chmod 700 "${cachePath}" || return 1
    done
    sourceCommit=$(resolveGitHubCommitRef SagerNet/sing-box "${upstreamVersion}") || return 1
    sourceDir="${tmpDir}/source"
    downloadUrlToFileBounded "https://codeload.github.com/SagerNet/sing-box/tar.gz/${sourceCommit}" \
        "${tmpDir}/source.tar.gz" 52428800 300 || return 1
    validateCoreTarArchive "${tmpDir}/source.tar.gz" || return 1
    padmEnsureSafeDirectory "${sourceDir}" || return 1
    tar -xzf "${tmpDir}/source.tar.gz" --strip-components=1 -C "${sourceDir}" || return 1
    ensureSingBoxBuildGo "${sourceDir}" "${cacheDir}" "${arch}" goBin || return 1
    downloadGitHubReleaseAsset -P "${tmpDir}/" SagerNet/sing-box "${upstreamVersion}" "${upstreamAsset}" || return 1
    validateCoreTarArchive "${tmpDir}/${upstreamAsset}" || return 1
    padmEnsureSafeDirectory "${extractedDir}" || return 1
    tar -xOzf "${tmpDir}/${upstreamAsset}" "${upstreamAsset%.tar.gz}/libcronet.so" >"${extractedDir}/libcronet.so" || return 1
    [[ -s "${extractedDir}/libcronet.so" ]] || return 1
    chmod 644 "${extractedDir}/libcronet.so" || return 1
    # 工具链和 Go 缓存独立保存，候选源码与二进制仍随本次事务清理。
    export PATH="${goBin}:${PATH}" GOMODCACHE="${cacheDir}/modules" GOCACHE="${cacheDir}/build"
    export GOPATH="${cacheDir}/gopath" TMPDIR="${tmpDir}"
    buildSingBoxStatsBinary "${version}" "${arch}" "${sourceDir}" "${extractedDir}/sing-box" || return 1
    [[ "$(singBoxBinaryVersion "${extractedDir}/sing-box")" == "${version}" ]] || return 1
    [[ "$(singBoxV2rayApiCapability "${extractedDir}/sing-box")" == supported ]] || return 1
    printf '目标版本：%s\n源码提交：%s\n' "${version}" "${sourceCommit}"
)

downloadXrayGeoFilesToStage() {
    local stageDir=$1
    local geoVersion=$2

    mkdir -p "${stageDir}" || return 1
    if ! downloadGitHubReleaseAsset -P "${stageDir}/" Loyalsoldier/v2ray-rules-dat "${geoVersion}" geosite.dat; then
        return 1
    fi
    if ! downloadGitHubReleaseAsset -P "${stageDir}/" Loyalsoldier/v2ray-rules-dat "${geoVersion}" geoip.dat; then
        return 1
    fi
    [[ -s "${stageDir}/geosite.dat" && -s "${stageDir}/geoip.dat" ]]
}

rollbackXrayGeoCommitOnExit() {
    [[ "${PADM_XRAY_GEO_COMMIT[active]:-false}" == true ]] || return 0
    PADM_XRAY_GEO_COMMIT[active]=false
    if padmRestoreManagedFileBackupManifest "${PADM_XRAY_GEO_COMMIT[backup]}"; then
        padmRemoveCleanupPath "${PADM_XRAY_GEO_COMMIT[backup]}"
    else
        padmForgetCleanupPath "${PADM_XRAY_GEO_COMMIT[backup]}"
        errorCard "Xray Geo 文件恢复失败，请手动检查备份目录: ${PADM_XRAY_GEO_COMMIT[backup]}"
        return 1
    fi
}

commitXrayGeoFilesFromStage() {
    local stageDir=$1
    local targetDir=$2
    local geoVersion=$3
    local backupDir=
    local geositeStage
    local geoipStage
    local versionStage
    local geositeTarget
    local geoipTarget
    local versionTarget

    geositeTarget=$(padmManagedFilePath "${targetDir}" "geosite.dat") || return 1
    geoipTarget=$(padmManagedFilePath "${targetDir}" "geoip.dat") || return 1
    versionTarget=$(padmManagedFilePath "${targetDir}" "geo.version") || return 1

    padmCreateTempFileForTarget geositeStage "${geositeTarget}" geo || return 1
    if ! cp -p "${stageDir}/geosite.dat" "${geositeStage}"; then
        padmRemoveCleanupPath "${geositeStage}"
        return 1
    fi
    padmCreateTempFileForTarget geoipStage "${geoipTarget}" geo || { padmRemoveCleanupPath "${geositeStage}"; return 1; }
    if ! cp -p "${stageDir}/geoip.dat" "${geoipStage}"; then
        padmRemoveCleanupPath "${geositeStage}"
        padmRemoveCleanupPath "${geoipStage}"
        return 1
    fi
    padmCreateTempFileForTarget versionStage "${versionTarget}" geo || {
        padmRemoveCleanupPath "${geositeStage}"
        padmRemoveCleanupPath "${geoipStage}"
        return 1
    }
    if ! printf '%s\n' "${geoVersion}" >"${versionStage}"; then
        padmRemoveCleanupPath "${geositeStage}"
        padmRemoveCleanupPath "${geoipStage}"
        padmRemoveCleanupPath "${versionStage}"
        return 1
    fi
    padmCreateTempPath backupDir -d "$(padmTmpFilePath padm-xray-geo-backup.XXXXXX)" || {
        padmRemoveCleanupPath "${geositeStage}"
        padmRemoveCleanupPath "${geoipStage}"
        padmRemoveCleanupPath "${versionStage}"
        return 1
    }
    if ! padmWriteManagedFileBackupManifest "${backupDir}" \
        geosite.dat "${geositeTarget}" geoip.dat "${geoipTarget}" geo.version "${versionTarget}"; then
        padmRemoveCleanupPath "${backupDir}"
        padmRemoveCleanupPath "${geositeStage}"
        padmRemoveCleanupPath "${geoipStage}"
        padmRemoveCleanupPath "${versionStage}"
        return 1
    fi
    local -A PADM_XRAY_GEO_COMMIT=(
        [active]=true [backup]="${backupDir}"
    )
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback rollbackXrayGeoCommitOnExit
    if ! commitGeneratedFile "${geositeStage}" "${geositeTarget}" 644 ||
        ! commitGeneratedFile "${geoipStage}" "${geoipTarget}" 644 ||
        ! commitGeneratedFile "${versionStage}" "${versionTarget}" 644; then
        padmRunRollback rollbackXrayGeoCommitOnExit || true
        padmRemoveCleanupPath "${geositeStage}"
        padmRemoveCleanupPath "${geoipStage}"
        padmRemoveCleanupPath "${versionStage}"
        return 1
    fi
    PADM_XRAY_GEO_COMMIT[active]=false
    padmRemoveCleanupPath "${backupDir}"
}

ensureXrayGeoFiles() {
    local targetDir=$1
    local force=${2:-}

    if [[ "${force}" != "force" && -s "${targetDir}/geosite.dat" && -s "${targetDir}/geoip.dat" ]]; then
        return 0
    fi

    local geoVersion
    if ! padmCaptureCancelableCommand geoVersion coreLatestReleaseTag Loyalsoldier/v2ray-rules-dat; then
        errorCard "获取 Geo 数据版本失败，请稍后重试"
        return 1
    fi
    echoContent title "\n┌─ Geo 数据版本 ─────────────────────────────────────"
    menuLine "version:${geoVersion}"
    menuClose
    local stageDir
    padmCreateTempPath stageDir -d /etc/padm/tmp.geo.XXXXXX || return 1
    if ! downloadXrayGeoFilesToStage "${stageDir}" "${geoVersion}"; then
        padmRemoveCleanupPath "${stageDir}"
        errorCard "geo文件下载失败"
        return 1
    fi
    if ! commitXrayGeoFilesFromStage "${stageDir}" "${targetDir}" "${geoVersion}"; then
        padmRemoveCleanupPath "${stageDir}"
        errorCard "geo文件写入失败"
        return 1
    fi
    padmRemoveCleanupPath "${stageDir}"
}

xrayGeoDisplayVersion() {
    local targetDir=${1:-/etc/padm/xray}
    if [[ -s "${targetDir}/geo.version" ]]; then
        printf '版本 %s' "$(tr -d '\r\n' <"${targetDir}/geo.version")"
        return
    fi
    if [[ -s "${targetDir}/geosite.dat" || -s "${targetDir}/geoip.dat" ]]; then
        local newest=0 file mtime
        for file in "${targetDir}/geosite.dat" "${targetDir}/geoip.dat"; do
            [[ -e "${file}" ]] || continue
            mtime=$(stat -c %Y "${file}" 2>/dev/null || stat -f %m "${file}" 2>/dev/null || printf '0')
            [[ ${mtime} =~ ^[0-9]+$ ]] || mtime=0
            ((mtime > newest)) && newest=${mtime}
        done
        if ((newest > 0)); then
            date -d "@${newest}" '+更新时间 %Y-%m-%d' 2>/dev/null || date -r "${newest}" '+更新时间 %Y-%m-%d' 2>/dev/null || printf '版本未知'
            return
        fi
    fi
    printf '版本未知'
}

showXrayGeoStatus() {
    local targetDir="${1:-$(coreXrayInstallDir)}"
    local geoipStatus="缺失"
    local geositeStatus="缺失"
    local cronStatus="未设置"
    [[ -s "${targetDir}/geoip.dat" ]] && geoipStatus="已安装"
    [[ -s "${targetDir}/geosite.dat" ]] && geositeStatus="已安装"
    if crontab -l 2>/dev/null | padmMaintenanceCronActive UpdateGeo; then
        cronStatus="已设置"
    fi
    statusCard "Xray Geo 状态" "geoip.dat：${geoipStatus}" "geosite.dat：${geositeStatus}" "版本：$(xrayGeoDisplayVersion "${targetDir}")" "自动更新：${cronStatus}"
}

# 安装 sing-box
installSingBoxApply() {
    local version
    local prereleaseStatus=${prereleaseStatus:-false}
    local tmpDir=
    local extractedDir=
    local targetBinary=
    local targetCronet=
    local cronetBackup=
    local binaryBackup=
    local needsStatsBuild=false
    readInstallType
    progressCard "$1" "安装 sing-box"

    if singBoxInstalled && [[ "$(singBoxV2rayApiCapability)" != supported ]]; then
        needsStatsBuild=true
    fi
    if ! singBoxInstalled || { [[ "${needsStatsBuild}" == true ]] && ! singBoxConfigInstalled; }; then

        padmCaptureCancelableCommand version coreLatestReleaseTag SagerNet/sing-box "${prereleaseStatus}"
        checkVersionNotEmpty "${version}"

        successCard "最新版本:${version}"

        padmCreateTempPath tmpDir -d /etc/padm/tmp.sing-box.install.XXXXXX || exit 1
        downloadSingBoxReleaseBinaryToTempDir "${version}" "${tmpDir}"
        local rc=$?
        if [[ "${rc}" -ne 0 ]]; then
            padmRemoveCleanupPath "${tmpDir}"
            case "${rc}" in
            2) errorCard "sing-box解压失败" ;;
            3) errorCard "sing-box安装包缺少libcronet.so" ;;
            4) errorCard "sing-box安装失败" ;;
            *) errorCard "sing-box下载失败" ;;
            esac
            exit 1
        fi

        extractedDir="${tmpDir}/sing-box-${version/v/}${singBoxCoreCPUVendor}"
        targetBinary=$(coreSingBoxBinaryPath)
        targetCronet=$(coreSingBoxCronetPath)
        validateCoreInstallTargetPath "${targetBinary}" "sing-box" || { padmRemoveCleanupPath "${tmpDir}"; exit 1; }
        validateCoreInstallTargetPath "${targetCronet}" "sing-box cronet依赖" || { padmRemoveCleanupPath "${tmpDir}"; exit 1; }
        if [[ -f "${targetBinary}" ]]; then
            binaryBackup="${tmpDir}/sing-box.bak"
            local binaryMode
            if ! binaryMode=$(stat -c %a "${targetBinary}") ||
                ! backupManagedFileToPath "${targetBinary}" "${binaryBackup}" "${binaryMode}"; then
                padmRemoveCleanupPath "${tmpDir}"
                errorCard "sing-box 旧二进制备份失败"
                exit 1
            fi
        fi
        if [[ -f "${targetCronet}" ]]; then
            cronetBackup="${tmpDir}/libcronet.so.bak"
            cp "${targetCronet}" "${cronetBackup}" || {
                padmRemoveCleanupPath "${tmpDir}"
                errorCard "sing-box cronet依赖备份失败"
                exit 1
            }
        fi
        local -A PADM_CORE_BINARY_INSTALL=(
            [active]=true [name]=sing-box [binary]="${targetBinary}" [binaryBackup]="${binaryBackup}"
            [cronet]="${targetCronet}" [cronetBackup]="${cronetBackup}" [backupRoot]="${tmpDir}"
            [action]=handleSingBox [running]=singBoxRunning [wasRunning]=false
        )
        local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
        local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
        if singBoxRunning; then PADM_CORE_BINARY_INSTALL[wasRunning]=true; fi
        padmRegisterExitRollback rollbackDownloadedCoreBinaryInstallOnExit
        if ! commitStagedCoreInstallFile "${extractedDir}/libcronet.so" "${targetCronet}" 644; then
            padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
            errorCard "sing-box cronet依赖安装失败"
            exit 1
        fi
        if ! commitStagedCoreInstallFile "${extractedDir}/sing-box" "${targetBinary}" 755; then
            padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
            errorCard "sing-box安装失败"
            exit 1
        fi
        PADM_CORE_BINARY_INSTALL[active]=false
        [[ -n "${cronetBackup}" && -e "${cronetBackup}" ]] && removeManagedFilesIfPresentIgnoreFailure "${cronetBackup}"
        padmRemoveCleanupPath "${tmpDir}"
    else
        successCard "当前版本:$(getSingBoxCurrentVersion)"

        if [[ "${needsStatsBuild}" == true ]] ||
            [[ "${PADM_CORE_SWITCH_TRANSACTION_ACTIVE:-}" != true && -z "${lastInstallationConfig:-}" ]]; then
            if [[ "${needsStatsBuild}" == true ]]; then
                statusCard "sing-box 用户统计" "当前核心缺少统计能力，将升级到已发布的统计版"
                reInstallSingBoxStatus=y
            else
                menuReadChoice singbox_reinstall "是否更新、升级？[y/N]:" reInstallSingBoxStatus true || exit 1
            fi
            if [[ "$(normalizeYesNo "${reInstallSingBoxStatus}")" == "y" ]]; then
                padmCaptureCancelableCommand version coreLatestReleaseTag SagerNet/sing-box "${prereleaseStatus}" || exit 1
                checkVersionNotEmpty "${version}"
                successCard "最新版本:${version}"
                installDownloadedSingBoxBinary "${version}" || exit 1
            fi
        fi
    fi

}

installSingBox() (
    installSingBoxApply "$@"
)


# 安装 Xray-core
installXrayApply() {
    readInstallType
    local version
    local prereleaseStatus=false
    local tmpDir=
    local targetDir=
    local targetBinary=
    local binaryBackup=
    if [[ "${2:-}" == "true" ]]; then
        prereleaseStatus=true
    fi

    progressCard "$1" "安装 Xray"

    if ! xrayInstalled; then

        padmCaptureCancelableCommand version coreLatestReleaseTag XTLS/Xray-core "${prereleaseStatus}"
        checkVersionNotEmpty "${version}"
        successCard "Xray-core版本:${version}"
        padmCreateTempPath tmpDir -d /etc/padm/tmp.xray.install.XXXXXX || exit 1
        downloadXrayReleaseBinaryToTempDir "${version}" "${tmpDir}"
        local rc=$?
        if [[ "${rc}" -ne 0 ]]; then
            padmRemoveCleanupPath "${tmpDir}"
            case "${rc}" in
            2) errorCard "Xray-core解压失败" ;;
            3) errorCard "Xray-core安装失败" ;;
            4) ;;
            *) errorCard "Xray-core下载失败" ;;
            esac
            exit 1
        fi

        targetDir=$(coreXrayInstallDir)
        targetBinary=$(coreXrayBinaryPath)
        validateCoreInstallTargetPath "${targetBinary}" "Xray-core" || { padmRemoveCleanupPath "${tmpDir}"; exit 1; }
        if [[ -f "${targetBinary}" ]]; then
            binaryBackup="${tmpDir}/xray.bak"
            local binaryMode
            if ! binaryMode=$(stat -c %a "${targetBinary}") ||
                ! backupManagedFileToPath "${targetBinary}" "${binaryBackup}" "${binaryMode}"; then
                padmRemoveCleanupPath "${tmpDir}"
                errorCard "Xray-core 旧二进制备份失败"
                exit 1
            fi
        fi
        local -A PADM_CORE_BINARY_INSTALL=(
            [active]=true [name]=Xray-core [binary]="${targetBinary}" [binaryBackup]="${binaryBackup}"
            [backupRoot]="${tmpDir}" [action]=handleXray [running]=xrayRunning [wasRunning]=false
        )
        local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
        local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
        if xrayRunning; then PADM_CORE_BINARY_INSTALL[wasRunning]=true; fi
        padmRegisterExitRollback rollbackDownloadedCoreBinaryInstallOnExit
        if ! commitStagedCoreInstallFile "${tmpDir}/xray" "${targetBinary}" 755; then
            padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
            errorCard "Xray-core安装失败"
            exit 1
        fi
        if ! ensureXrayGeoFiles "${targetDir}" force; then
            padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
            exit 1
        fi
        PADM_CORE_BINARY_INSTALL[active]=false
        padmRemoveCleanupPath "${tmpDir}"
    else
        successCard "Xray-core版本:$(coreXrayCurrentVersion)"
        local reInstallXrayStatus=n
        if [[ "${PADM_CORE_SWITCH_TRANSACTION_ACTIVE:-}" != true && -z "${lastInstallationConfig:-}" ]]; then
            menuReadChoice xray_reinstall "是否更新、升级？[y/N]:" reInstallXrayStatus true || exit 1
        fi
        ensureXrayGeoFiles "$(coreXrayInstallDir)" || exit 1
        if [[ "$(normalizeYesNo "${reInstallXrayStatus}")" == "y" ]]; then
            padmCaptureCancelableCommand version coreLatestReleaseTag XTLS/Xray-core "${prereleaseStatus}"
            checkVersionNotEmpty "${version}"
            installDownloadedXrayBinary "${version}" || exit 1
        fi
    fi
}

installXray() (
    installXrayApply "$@"
)


# Core lifecycle helpers
coreReleaseTags() {
    local repo=$1
    local prerelease=${2:-false}
    local limit=${3:-20}
    local source=${4:-stats}
    local metadata page=1 pageSize=5 pageCount tagCount=0 tag
    local releaseRepo=${repo} tagPrefix= collectedTags=
    [[ "${repo}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || return 1
    [[ "${prerelease}" == "true" || "${prerelease}" == "false" || "${prerelease}" == "all" ]] || return 1
    [[ "${limit}" =~ ^[0-9]+$ && "${limit}" -gt 0 && "${limit}" -le 100 ]] || return 1
    if [[ "${repo}" == "SagerNet/sing-box" && "${source}" != upstream ]]; then
        releaseRepo=neil1123-vip/padm
        tagPrefix=sing-box-
        pageSize=50
    fi
    while ((tagCount < limit && page <= 20)); do
        metadata=$(fetchUrlToStdout "https://api.github.com/repos/${releaseRepo}/releases?per_page=${pageSize}&page=${page}" 3) || return 1
        pageCount=$(jq -ser 'if length == 1 and (.[0] | type == "array") then .[0] | length else error("release metadata is not a single array") end' <<<"${metadata}") || return 1
        tag=$(jq -r --arg prerelease "${prerelease}" --arg prefix "${tagPrefix}" '
          .[] | select(.draft != true and (.prerelease == true or .prerelease == false)) |
          select($prerelease != "all" or .draft == false) |
          select($prerelease == "all" or .prerelease == ($prerelease == "true")) |
          . as $release | .tag_name |
          select(type == "string" and length > 0 and startswith($prefix)) | ltrimstr($prefix) |
          select($prefix == "" or test("^v[0-9]+\\.[0-9]+\\.[0-9]+(-[A-Za-z0-9.-]+)?$")) |
          if $prerelease == "all" then
            select(test("^[A-Za-z0-9._+-]{1,128}$")) + "|" + ($release.prerelease | tostring)
          else . end
        ' <<<"${metadata}") || return 1
        while IFS= read -r tag; do
            [[ -n "${tag}" ]] || continue
            if [[ -n "${tagPrefix}" ]]; then
                collectedTags+="${tag}"$'\n'
                continue
            fi
            printf '%s\n' "${tag}"
            tagCount=$((tagCount + 1))
            ((tagCount >= limit)) && break
        done <<<"${tag}"
        ((pageCount < pageSize)) && break
        page=$((page + 1))
    done
    if [[ -n "${tagPrefix}" ]]; then
        [[ -n "${collectedTags}" ]] || return 1
        printf '%s' "${collectedTags}" | sort -Vr -u | sed -n "1,${limit}p"
        return
    fi
    ((tagCount > 0))
}

coreUpstreamReleaseTags() {
    coreReleaseTags "$1" "${2:-false}" "${3:-20}" upstream
}

coreLatestReleaseTag() {
    local repo=$1
    local prerelease=${2:-false}
    local metadata
    [[ "${repo}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || return 1
    if [[ "${prerelease}" == "false" && "${repo}" != "SagerNet/sing-box" ]]; then
        metadata=$(fetchUrlToStdout "https://api.github.com/repos/${repo}/releases/latest" 3) || metadata=
        if [[ -n "${metadata}" ]]; then
            jq -ser 'select(length == 1) | .[0].tag_name | select(type == "string" and length > 0)' <<<"${metadata}" && return 0
        fi
    fi
    coreReleaseTags "${repo}" "${prerelease}" 1
}

xrayInstalled() {
    coreExecutableFile "$(coreXrayBinaryPath)"
}

singBoxInstalled() {
    coreExecutableFile "$(coreSingBoxBinaryPath)"
}

coreXrayInstallDir() {
    dirname -- "$(coreXrayBinaryPath)"
}

coreSingBoxInstallDir() {
    dirname -- "$(coreSingBoxBinaryPath)"
}

coreSingBoxCronetPath() {
    printf '%s/libcronet.so\n' "$(coreSingBoxInstallDir)"
}

validateCoreInstallTargetPath() {
    local targetFile=$1
    local description=$2
    local targetDir
    targetDir=$(dirname -- "${targetFile}")
    if ! padmIsSafeAbsolutePath "${targetFile}" || ! padmIsSafeAbsolutePath "${targetDir}"; then
        errorCard "${description}安装路径异常"
        return 1
    fi
    if [[ -e "${targetDir}" && ! -d "${targetDir}" ]]; then
        local manualCheckMessage
        coreSetManualCheckMessage manualCheckMessage "${description}安装目录异常" " ${targetDir}"
        errorCard "${manualCheckMessage}"
        return 1
    fi
    if ! padmCommitTargetIsFileLike "${targetFile}"; then
        local manualCheckMessage
        coreSetManualCheckMessage manualCheckMessage "${description}安装目标异常" " ${targetFile}"
        errorCard "${manualCheckMessage}"
        return 1
    fi
}

commitStagedCoreInstallFile() {
    local stagedFile=$1
    local targetFile=$2
    local mode=$3
    local tmpFile

    padmIsSafeAbsolutePath "${targetFile}" || return 1
    padmCreateTempFileForTarget tmpFile "${targetFile}" install || return 1
    cp "${stagedFile}" "${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    commitGeneratedFile "${tmpFile}" "${targetFile}" "${mode}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

xrayConfigInstalled() {
    local configDir file
    configDir=$(coreXrayConfigDir)
    [[ -d "${configDir}" ]] || return 1
    for file in "${configDir}"/*.json; do
        [[ -f "${file}" ]] && return 0
    done
    return 1
}

coreXrayCurrentVersion() {
    if xrayInstalled; then
        xrayBinaryVersion "$(coreXrayBinaryPath)"
    else
        echo "未安装"
    fi
}

xrayBinaryVersion() {
    local versionOutput
    versionOutput=$("${1}" --version 2>/dev/null) || return 1
    awk 'NR == 1 && $1 == "Xray" { print "v"$2; exit }' <<<"${versionOutput}"
}

xraySocksFlatSettingsSupported() {
    [[ "$1" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+([+-].+)?$ ]] && xrayVersionAtLeast "$1" 25.10.15
}

getSingBoxCurrentVersion() {
    if singBoxInstalled; then
        singBoxBinaryVersion "$(coreSingBoxBinaryPath)"
    else
        echo "未安装"
    fi
}

singBoxBinaryVersion() {
    local versionOutput
    versionOutput=$("${1}" version 2>/dev/null) || return 1
    awk 'NR == 1 && $1 == "sing-box" && $2 == "version" { print "v"$3; exit }' <<<"${versionOutput}"
}

singBoxV2rayApiCapability() {
    local binary=${1:-$(coreSingBoxBinaryPath 2>/dev/null || true)}
    local versionOutput
    [[ -x "${binary}" ]] || { printf 'unknown\n'; return 0; }
    versionOutput=$("${binary}" version 2>/dev/null) || { printf 'unknown\n'; return 0; }
    if grep -Eq '(^|[^[:alnum:]_])with_v2ray_api([^[:alnum:]_]|$)' <<<"${versionOutput}"; then
        printf 'supported\n'
    else
        printf 'unsupported\n'
    fi
}

singBoxV2rayApiSupported() {
    [[ "$(singBoxV2rayApiCapability "${1:-}")" != 'unsupported' ]]
}

runXrayConfigValidation() {
    local binary=$1
    local mode=$2
    local logFile=$3
    local configDir=${4:-$(coreXrayConfigDir)}

    : >"${logFile}" || return 1
    printf '核心: Xray\n二进制: %s\n配置目录: %s\n阶段: %s\n' "${binary}" "${configDir}" "${mode}" >>"${logFile}" || return 1
    case "${mode}" in
    normal | strict) ;;
    *)
        printf '失败: 未知校验模式\n' >>"${logFile}"
        return 1
        ;;
    esac
    if [[ ! -x "${binary}" ]]; then
        printf '无法检查: 二进制不存在或不可执行\n' >>"${logFile}"
        return 2
    fi
    if [[ ! -d "${configDir}" ]]; then
        printf '无法检查: 配置目录不存在\n' >>"${logFile}"
        return 2
    fi
    if [[ "${mode}" == "strict" ]]; then
        XRAY_JSON_STRICT=true "${binary}" -test -confdir "${configDir}" >>"${logFile}" 2>&1
    else
        "${binary}" -test -confdir "${configDir}" >>"${logFile}" 2>&1
    fi
}

validateXrayConfigWithBinary() {
    runXrayConfigValidation "${1:-/etc/padm/xray/xray}" normal "${2:-$(coreTmpFilePath padm-core-xray-test.log)}" "${3:-}"
}

validateXrayConfigStrictWithBinary() {
    runXrayConfigValidation "${1:-/etc/padm/xray/xray}" strict "${2:-$(coreTmpFilePath padm-core-xray-strict-test.log)}" "${3:-}"
}

coreTmpFilePath() {
    local fileName=$1
    padmTmpFilePath "${fileName}"
}

singBoxConfigInstalled() {
    local mergedFile shardDir file
    mergedFile=$(singBoxMergedConfigFile)
    shardDir=$(singBoxConfigShardDir)
    [[ -s "${mergedFile}" ]] && return 0
    for file in "${shardDir}"*.json; do
        [[ -f "${file}" ]] && return 0
    done
    return 1
}

validateSingBoxConfigWithBinary() {
    local binary=${1:-/etc/padm/sing-box/sing-box}
    local logFile=${2:-$(coreTmpFilePath padm-core-sing-box-test.log)}

    : >"${logFile}" || return 1
    printf '核心: sing-box\n二进制: %s\n配置目录: %s\n阶段: 当前配置检查\n' "${binary}" "$(singBoxConfigShardDir)" >>"${logFile}" || return 1
    if [[ ! -x "${binary}" ]]; then
        printf '无法检查: 二进制不存在或不可执行\n' >>"${logFile}"
        return 2
    fi
    if ! singBoxConfigInstalled; then
        printf '无法检查: 配置不存在\n' >>"${logFile}"
        return 2
    fi
    singBoxMergeConfigForValidation "${binary}" "${logFile}" check || { appendSingBoxCompatibilityHints "${logFile}"; return 1; }
}

singBoxCompatibilityAuditCard() {
    local result=$1 version
    shift
    version=$(getSingBoxCurrentVersion) || version=未知
    statusCard "sing-box 兼容提示" "${result}" "当前版本: ${version:-未知}" "$@"
}

singBoxPrereleaseCompatibilityCard() {
    statusCard "sing-box 预发布版试跑" "$@"
}

xrayCompatibilityAuditCard() {
    statusCard "Xray 升级风险扫描" "$@"
}

xrayPrereleaseCompatibilityCard() {
    statusCard "Xray 预发布版试跑" "$@"
}

xrayConfigValidationCard() {
    statusCard "Xray 当前配置检查" "$@"
}

singBoxConfigValidationCard() {
    statusCard "sing-box 当前配置检查" "$@"
}

skipTlsCertificateStatusCard() {
    statusCard "跳过 TLS 证书" "$@"
}

coreCompatibilityAuditReset() {
    : >"${1}"
}

coreCompatibilityAuditStatusAdd() {
    local file=$1
    local level=$2
    local message=$3
    printf '%s:%s\n' "${level}" "${message}" >>"${file}"
}

coreCompatibilityAuditWarn() {
    local warnFile=$1
    local logFile=$2
    local message=$3
    printf '%s\n' "${message}" >>"${warnFile}" &&
        printf '[WARN] %s\n' "${message}" >>"${logFile}"
}

coreCompatibilityAuditFail() {
    local statusFile=$1
    local logFile=$2
    local message=$3
    coreCompatibilityAuditStatusAdd "${statusFile}" fail "${message}" &&
        printf '[FAIL] %s\n' "${message}" >>"${logFile}"
}

coreCompatibilityAuditPass() {
    local statusFile=$1
    local logFile=$2
    local message=$3
    coreCompatibilityAuditStatusAdd "${statusFile}" pass "${message}" &&
        printf '[PASS] %s\n' "${message}" >>"${logFile}"
}

singBoxCompatibilityAuditScanJsonFile() {
    local file=$1
    local statusFile=$2
    local logFile=$3
    local warnFile=${4:-/dev/null}
    local defaultHttpClientConfigured=${5:-false}
    local mode=${6:-upgrade}
    local finding findings= message level

    if ! findings=$(jq -r --argjson defaultHttpClientConfigured "${defaultHttpClientConfigured}" '
        . as $config |
        def dns_configs: .. | objects | .dns? | select(type == "object");
        def dns_rules: .rules[]? | recurse(.rules[]?);
        def tls_configs: .. | objects | .tls? | select(type == "object");
        def cache_files: .. | objects | .cache_file? | select(type == "object");
        def referenced_rule_set_tags:
            [dns_rules | .rule_set? | if type == "array" then .[] else . end | select(type == "string")];
        def pure_ip_rule_set_tags:
            [$config.route.rule_set[]?
             | select((.type? // "inline") == "inline" and (.tag? | type) == "string" and (.rules? | type) == "array")
             | [.rules[] | recurse(.rules[]?) | select(type == "object" and ((.rules? | type) != "array"))] as $leaves
             | select(($leaves | length) > 0 and all($leaves[]; has("ip_cidr") or has("ip_is_private")))
             | .tag];
        def response_enabled: .match_response? == true;
        def uses_query_filter:
            any(dns_rules; has("ip_version") or has("query_type")) or
            (referenced_rule_set_tags as $tags |
                any($config.route.rule_set[]?;
                    ((.type? // "inline") == "inline") and
                    (.tag? as $tag | ($tag | type) == "string" and ($tags | index($tag)) != null) and
                    any(.rules[]? | recurse(.rules[]?); has("query_type"))
                ));
        def uses_legacy_dns_filter: any(
            dns_rules;
            has("strategy") or
            has("rule_set_ip_cidr_accept_empty") or
            ((has("ip_cidr") or has("ip_is_private")) and (response_enabled | not)) or
            (([.rule_set? | if type == "array" then .[] else . end | select(type == "string")] | any(.[]; . as $tag | (pure_ip_rule_set_tags | index($tag)) != null)) and
                (response_enabled | not))
        );
        def uses_legacy_dns_strategy: any(dns_rules; has("strategy"));
        def uses_legacy_dns_rule_set_ip_cidr_accept_empty:
            any(dns_rules; has("rule_set_ip_cidr_accept_empty"));
        def uses_legacy_dns_address_filter: any(
            dns_rules;
            ((has("ip_cidr") or has("ip_is_private")) and (response_enabled | not)) or
            (([.rule_set? | if type == "array" then .[] else . end | select(type == "string")] | any(.[]; . as $tag | (pure_ip_rule_set_tags | index($tag)) != null)) and
                (response_enabled | not))
        );
        [
            if any(.outbounds[]?; .type? == "wireguard") then "wireguard-outbound" else empty end,
            if any(.outbounds[]?; .type? == "block" or .type? == "dns") then "special-outbound" else empty end,
            if any(.. | objects; has("domain_strategy")) then "domain-strategy" else empty end,
            if any(.. | objects | select(.dns? and ((.dns.rules? // []) | type == "array")) | .dns.rules[]?; has("outbound")) then "dns-rule-outbound" else empty end,
            if any(
                .. | objects | select(.dns? and ((.dns.servers? // []) | type == "array")) | .dns.servers[]?;
                type == "string" or (type == "object" and (has("address") or has("detour") or has("strategy")) and (has("type") | not))
            ) then "dns-server-format" else empty end,
            if any(dns_configs; uses_query_filter and uses_legacy_dns_filter) then "dns-rule-mix" else empty end,
            if any(dns_configs; uses_legacy_dns_strategy) then "dns-rule-strategy" else empty end,
            if any(dns_configs; uses_legacy_dns_rule_set_ip_cidr_accept_empty) then "dns-rule-set-ip-cidr-empty" else empty end,
            if any(dns_configs; uses_legacy_dns_address_filter) then "dns-address-filter" else empty end,
            if any(dns_configs; has("independent_cache")) then "independent-cache" else empty end,
            if any(.route.rule_set[]?; .type? == "remote" and has("download_detour")) then "download-detour" else empty end,
            if any(tls_configs; has("acme")) then "tls-acme" else empty end,
            if any(cache_files; has("store_rdrc")) then "store-rdrc" else empty end,
            if any(.inbounds[]?; .type? == "tun" and has("stack")) then "tun-stack" else empty end,
            if (($defaultHttpClientConfigured or ((.route.default_http_client? // "") != "")) | not) and
                any(.route.rule_set[]?; .type? == "remote" and
                    (((has("http_client") | not) or (.http_client? == "")) and ((.download_detour? // "") == "")))
            then "implicit-http-client" else empty end
        ] | unique[]
    ' "${file}" 2>>"${logFile}"); then
        coreCompatibilityAuditFail "${statusFile}" "${logFile}" "JSON 无法解析：${file}" || return 1
        return 0
    fi

    while IFS= read -r finding; do
        level=warn
        case "${finding}" in
        wireguard-outbound) level=fail; message="检测到旧 WireGuard outbound，请改用 endpoints[type=wireguard]" ;;
        special-outbound) level=fail; message="检测到 legacy special outbound，请改用 route action" ;;
        domain-strategy) level=fail; message="检测到旧 domain_strategy，请按字段所在位置迁移到 route action 或 domain_resolver/default_domain_resolver" ;;
        dns-rule-outbound) level=fail; message="检测到旧 DNS rule outbound，请迁移到 domain_resolver 或 route resolve" ;;
        dns-server-format) level=fail; message="检测到旧 DNS server 格式，请迁移到 typed DNS servers" ;;
        dns-rule-mix) level=fail; message="检测到 1.14 不兼容的 DNS 规则混搭，请检查 ip_version/query_type 与 legacy address filter" ;;
        dns-rule-strategy) level=fail; message="检测到无法自动迁移的 DNS 规则 strategy，请改用 rule items 后重试（1.16 将移除）" ;;
        dns-rule-set-ip-cidr-empty) message="检测到已弃用的 DNS 规则 rule_set_ip_cidr_accept_empty，请迁移到 response matching（1.16 将移除）" ;;
        dns-address-filter) message="检测到未带 match_response 的 DNS 地址过滤字段 ip_cidr/ip_is_private，请迁移到 evaluate + match_response（1.16 将移除）" ;;
        independent-cache) message="检测到 1.14 已弃用的 independent_cache，可直接删除（1.16 将移除）" ;;
        download-detour) message="检测到 1.14 已弃用的 download_detour，请迁移到 http_client（1.16 将移除）" ;;
        tls-acme) message="检测到已弃用的内嵌 tls.acme，请迁移到 certificate_provider（1.16 将移除）" ;;
        store-rdrc) message="检测到已弃用的 store_rdrc，请改用 store_dns（1.16 将移除）" ;;
        implicit-http-client) message="检测到远程 rule-set 使用隐式默认 HTTP client，请配置 http_client 或 route.default_http_client（1.16 将移除旧行为）" ;;
        tun-stack) message="检测到 TUN stack（1.15 起弃用，1.17 移除），升级到 1.15+ 时删除该选项以使用新协议栈" ;;
        *) continue ;;
        esac
        if [[ "${mode}" == diagnostic ]]; then
            case "${finding}" in
            wireguard-outbound | special-outbound | domain-strategy | dns-rule-outbound | dns-server-format) message="历史兼容提示：${message}" ;;
            dns-rule-strategy) message="检测到 1.14 已弃用的 DNS 规则 strategy，请人工迁移到 rule items（1.16 将移除）" ;;
            esac
            if grep -qFx -- "${message}" "${warnFile}"; then
                printf '[WARN 来源] %s：%s\n' "${message}" "${file}" >>"${logFile}" || return 1
                continue
            fi
            coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "${message}" || return 1
            printf '  来源: %s\n' "${file}" >>"${logFile}" || return 1
        elif [[ "${level}" == fail ]]; then
            coreCompatibilityAuditFail "${statusFile}" "${logFile}" "${message}：${file}" || return 1
        else
            coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "${message}：${file}" || return 1
        fi
    done <<<"${findings}"
}

singBoxUpgradeMigrationRollback() {
    local backupDir=$1

    [[ -n "${backupDir}" ]] || return 0
    if checkLogBackupRestore "${backupDir}"; then
        padmRemoveCleanupPath "${backupDir}"
        return 0
    fi
    padmForgetCleanupPath "${backupDir}"
    errorCard "sing-box 升级失败，迁移后的配置恢复失败，请手动检查备份目录: ${backupDir}"
    return 1
}

rollbackSingBoxMigrationOnExit() {
    [[ "${PADM_SINGBOX_MIGRATION[active]:-false}" == true ]] || return 0
    PADM_SINGBOX_MIGRATION[active]=false
    singBoxUpgradeMigrationRollback "${PADM_SINGBOX_MIGRATION[backup]}"
}

singBoxHasWarpShards() {
    local shardDir
    shardDir=$(singBoxConfigShardDir) || return 1
    [[ -f "${shardDir}wireguard_endpoints_IPv4.json" || -f "${shardDir}wireguard_endpoints_IPv6.json" ]]
}

singBoxWarpShardNeedsAllowedIpsChange() {
    local file=$1 tag=${1##*/} implicit=$2
    case "${tag}" in
        wireguard_endpoints_IPv4.json | wireguard_endpoints_IPv6.json) ;;
        *) return 1 ;;
    esac
    [[ ! -L "${file}" ]] || return 1
    jq -es --arg tag "${tag%.json}" --argjson implicit "${implicit}" '
        def nonempty: type == "string" and length > 0;
        select(length == 1) | .[0] |
        type == "object" and keys == ["endpoints"] and
        (.endpoints | type == "array" and length == 1) and
        (.endpoints[0] |
            type == "object" and keys == ["address","peers","private_key","tag","type"] and
            .tag == $tag and .type == "wireguard" and (.private_key | nonempty) and
            (if $tag == "wireguard_endpoints_IPv4" then .address == ["172.16.0.2/32"]
             else (.address | type == "array" and length == 1 and
                    (.[0] | strings | contains(":") and endswith("/128"))) end) and
            (.peers | type == "array" and length == 1) and
            (.peers[0] |
                type == "object" and .address == "162.159.192.1" and .port == 2408 and
                (.public_key | nonempty) and
                (.reserved | type == "array" and length == 3 and
                    all(.[]; type == "number" and floor == . and . >= 0 and . <= 255)) and
                (if $implicit then
                    keys == ["address","allowed_ips","port","public_key","reserved"] and
                    .allowed_ips == ["0.0.0.0/0","::/0"]
                 else keys == ["address","port","public_key","reserved"] end)))
    ' "${file}" >/dev/null
}

migrateSingBox116DeprecatedConfig() {
    local resultVar=$1
    local logFile=${2:-$(coreTmpFilePath padm-sing-box-116-migration.log)}
    local targetVersion=${3:-} originalWarpDir=${4:-}
    local mergedFile shardDir file facts='{}' backupDir tmpFile needsMigration mode
    local hasShard=false migrateLegacy=true implicitWarpAllowedIps=false
    local carrierFile= defaultOutbound generatedHttpTag
    local -a targets=() backupTargets=() warpTargets=() backupFlags=()

    printf -v "${resultVar}" '%s' ''
    : >"${logFile}" || return 1
    if ! command -v jq >/dev/null 2>&1; then
        printf '失败: 缺少 jq，无法迁移 sing-box 1.16 弃用配置\n' >>"${logFile}"
        return 1
    fi

    mergedFile=$(singBoxMergedConfigFile)
    shardDir=$(singBoxConfigShardDir)
    if [[ -n "${targetVersion}" ]]; then
        if ! singBoxVersionAtLeast "${targetVersion}" 1.14.0; then migrateLegacy=false; fi
        if singBoxWarpImplicitAllowedIps "${targetVersion}"; then implicitWarpAllowedIps=true; fi
    fi
    for file in "${shardDir}"*.json; do
        [[ -f "${file}" ]] || continue
        targets+=("${file}")
        if [[ -n "${targetVersion}" && ( -z "${originalWarpDir}" || ! -L "${originalWarpDir%/}/${file##*/}" ) ]] &&
            singBoxWarpShardNeedsAllowedIpsChange "${file}" "${implicitWarpAllowedIps}" 2>>"${logFile}"; then
            warpTargets+=("${file}")
        fi
        hasShard=true
    done
    if [[ "${hasShard}" != "true" && -f "${mergedFile}" ]]; then
        targets+=("${mergedFile}")
    fi
    if [[ "${#targets[@]}" -eq 0 ]]; then
        printf '无法检查: 未找到 sing-box JSON 配置文件\n' >>"${logFile}"
        return 2
    fi
    if [[ "${migrateLegacy}" == true ]] && ! facts=$(jq -s '
        def nonempty: type == "string" and length > 0;
        def dns_rules: .[] | .dns.rules[]? | recurse(.rules[]?);
        def dns_configs: .[] | .. | objects | .dns? | select(type == "object");
        def tls_configs: .[] | .. | objects | .tls? | select(type == "object");
        def cache_files: .[] | .. | objects | .cache_file? | select(type == "object");
        def typed_dns_servers:
            .[] | .. | objects | .dns? | select(type == "object") |
            .servers? | select(type == "array") | .[]? | select(type == "object");
        def rule_sets: .[] | .route.rule_set[]? | select(type == "object");
        def rule_set_tags:
            .rule_set? | if type == "array" then .[] else . end | select(type == "string");
        def response_enabled: .match_response? == true;
        def pure_ip_rule_set:
            select((.type? // "inline") == "inline" and (.tag? | type) == "string" and (.rules? | type) == "array")
            | . as $set
            | [$set.rules[] | recurse(.rules[]?) | select(type == "object" and ((.rules? | type) != "array"))] as $leaves
            | select(($leaves | length) > 0 and all($leaves[]; has("ip_cidr") or has("ip_is_private")))
            | .tag;
        ([rule_sets | pure_ip_rule_set] | unique) as $pureTags |
        ([.[].route.default_http_client? | select(nonempty)] | unique) as $routeDefaults |
        ([.[].dns.final? | select(nonempty)] | unique) as $dnsFinals |
        ([.[].dns.servers[]? | select(type == "object") | .tag? | select(nonempty)] | unique) as $dnsServers |
        ([.[].http_clients[]? | select(type == "object") | .tag? | select(nonempty)] | unique) as $httpTags |
        ([.[].route.final? | select(nonempty)] | .[0] // "") as $routeFinal |
        ([.[].outbounds[]? | select(type == "object") | .tag? | select(nonempty)] | .[0] // "") as $firstOutbound |
        (any(.[] | .. | objects; has("domain_strategy"))) as $hasDomainStrategy |
        (any(typed_dns_servers; .tag? == "padm-local" and .type? == "local")) as $hasLocalResolver |
        (any(typed_dns_servers; .tag? == "padm-local" and .type? != "local")) as $hasLocalResolverConflict |
        (any(rule_sets; .type? == "remote" and
            (((has("http_client") | not) or (.http_client? == "")) and ((.download_detour? // "") == "")))) as $needsHttpDefault |
        (any(dns_rules; has("strategy"))) as $hasStrategy |
        (any(dns_rules;
            has("rule_set_ip_cidr_accept_empty") or
            ((has("ip_cidr") or has("ip_is_private")) and (response_enabled | not)) or
            (([rule_set_tags] | any(.[]; . as $tag | ($pureTags | index($tag)) != null)) and (response_enabled | not)))) as $hasDNSResponseMigration |
        {
            route_defaults: $routeDefaults,
            dns_finals: $dnsFinals,
            dns_servers: $dnsServers,
            pure_rule_set_tags: $pureTags,
            http_tags: $httpTags,
            route_final: $routeFinal,
            first_outbound: $firstOutbound,
            has_domain_strategy: $hasDomainStrategy,
            has_local_resolver: $hasLocalResolver,
            has_local_resolver_conflict: $hasLocalResolverConflict,
            needs_domain_strategy: ($hasDomainStrategy and ($hasLocalResolver | not)),
            needs_http_default: ($needsHttpDefault and ($routeDefaults | length) == 0),
            has_strategy: $hasStrategy,
            has_dns_response_migration: $hasDNSResponseMigration,
            has_download_detour: any(rule_sets; .type? == "remote" and has("download_detour")),
            has_tls_acme: any(tls_configs; has("acme")),
            has_independent_cache: any(dns_configs; has("independent_cache")),
            has_store_rdrc: any(cache_files; has("store_rdrc"))
        }
        | . + {needs_migration: (.has_domain_strategy or .has_strategy or .has_dns_response_migration or .has_download_detour or .has_tls_acme or .has_independent_cache or .has_store_rdrc or .needs_http_default)}
    ' "${targets[@]}"); then
        printf '失败: JSON 无法解析，迁移已取消\n' >>"${logFile}"
        return 1
    fi

    if [[ "$(jq -r '.has_strategy' <<<"${facts}")" == "true" ]]; then
        printf '失败: 检测到 DNS 规则 strategy，官方尚未提供可验证的 1.16 等价迁移，请人工改用 rule items 后重试\n' >>"${logFile}"
        return 1
    fi
    if [[ "$(jq -r '.has_domain_strategy and .has_local_resolver_conflict' <<<"${facts}")" == "true" ]]; then
        printf '失败: padm-local DNS resolver 已存在但不是 local 类型，无法迁移 domain_strategy\n' >>"${logFile}"
        return 1
    fi
    needsMigration=$(jq -r '.needs_migration // false' <<<"${facts}") || return 1
    if [[ "${needsMigration}" != "true" ]]; then
        [[ "${#warpTargets[@]}" -gt 0 ]] || return 0
        targets=("${warpTargets[@]}")
    fi
    backupTargets=("${targets[@]}")
    if [[ "${hasShard}" == "true" && -f "${mergedFile}" ]]; then
        backupTargets+=("${mergedFile}")
    fi

    if [[ "$(jq -r '.needs_http_default' <<<"${facts}")" == "true" ]]; then
        defaultOutbound=$(jq -r 'if .route_final != "" then .route_final else .first_outbound end' <<<"${facts}")
        if [[ -z "${defaultOutbound}" ]]; then
            printf '失败: 无法推导远程 rule-set 的默认 HTTP client，请配置 route.final 或 outbounds 后重试\n' >>"${logFile}"
            return 1
        fi
        generatedHttpTag=padm-migrated-http-client
        if jq -e --arg tag "${generatedHttpTag}" '.http_tags | index($tag) != null' <<<"${facts}" >/dev/null; then
            printf '失败: 迁移所需 HTTP client tag 已存在：%s\n' "${generatedHttpTag}" >>"${logFile}"
            return 1
        fi
        facts=$(jq --arg tag "${generatedHttpTag}" --arg detour "${defaultOutbound}" '. + {generated_http_tag: $tag, default_outbound: $detour}' <<<"${facts}") || return 1
    fi

    carrierFile=${targets[0]}
    for file in "${targets[@]}"; do
        if jq -e '(.route? | type) == "object"' "${file}" >/dev/null 2>&1; then
            carrierFile=${file}
            break
        fi
    done
    if [[ "${carrierFile}" == "${targets[0]}" ]]; then
        for file in "${targets[@]}"; do
            if jq -e '(.dns? | type) == "object"' "${file}" >/dev/null 2>&1; then
                carrierFile=${file}
                break
            fi
        done
    fi

    # WARP 分片含私钥，保留本机已有的访问权限。
    if [[ "${#warpTargets[@]}" -gt 0 ]]; then backupFlags=(--preserve-mode); fi
    checkLogBackupCreate backupDir "${backupFlags[@]}" "${backupTargets[@]}" || {
        printf '失败: 迁移前配置备份失败\n' >>"${logFile}"
        return 1
    }
    local -A PADM_SINGBOX_MIGRATION=([active]=true [backup]="${backupDir}")
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback rollbackSingBoxMigrationOnExit

    for file in "${targets[@]}"; do
        mode=644
        if [[ "${#backupFlags[@]}" -gt 0 ]] && ! mode=$(stat -Lc %a -- "${file}"); then
            printf '失败: 无法读取配置权限：%s\n' "${file}" >>"${logFile}"
            padmRunRollback rollbackSingBoxMigrationOnExit || true
            return 1
        fi
        padmCreateTempFileForTarget tmpFile "${file}" migrate || {
            printf '失败: 无法创建迁移临时文件：%s\n' "${file}" >>"${logFile}"
            padmRunRollback rollbackSingBoxMigrationOnExit || true
            return 1
        }
        if ! jq --argjson facts "${facts}" --arg carrierFile "${carrierFile}" --arg currentFile "${file}" \
            --argjson implicitWarpAllowedIps "${implicitWarpAllowedIps}" \
            --args '
            def nonempty: type == "string" and length > 0;
            def response_enabled: .match_response? == true;
            def rule_set_tags:
                .rule_set? | if type == "array" then .[] else . end | select(type == "string");
            def references_pure_ip_rule_set:
                [rule_set_tags] as $tags |
                any($tags[]?; . as $tag | ($facts.pure_rule_set_tags | index($tag)) != null);
            def first_server:
                [.. | objects | .server? | select(type == "string" and length > 0)] | .[0] // "";
            def transform_rule:
                if type != "object" then
                    [., false, ""]
                elif has("strategy") then
                    error("DNS 规则 strategy 无法自动迁移")
                elif (.type? == "logical" and (.rules? | type) == "array") then
                    [ .rules[] | transform_rule ] as $children |
                    ([ $children[] | .[0] ]) as $newRules |
                    (any($children[]; .[1])) as $childNeeds |
                    [ $children[] | .[2] | select(type == "string" and length > 0) ] as $childServers |
                    ($childServers | unique) as $uniqueChildServers |
                    if $childNeeds and (($uniqueChildServers | length) > 1) then
                        error("logical DNS 规则包含多个 server，无法自动迁移")
                    else
                        ([ $uniqueChildServers[], (. | first_server) ] | map(select(type == "string" and length > 0)) | .[0] // "") as $server |
                        [(. | del(.rule_set_ip_cidr_accept_empty)), $childNeeds, $server]
                        | .[0].rules = $newRules
                    end
                else
                    . as $before |
                    (has("rule_set_ip_cidr_accept_empty") and (.rule_set_ip_cidr_accept_empty == true)) as $acceptEmpty |
                    ((has("ip_cidr") or has("ip_is_private")) and (response_enabled | not)) as $legacyAddress |
                    (references_pure_ip_rule_set and (response_enabled | not)) as $pureAddress |
                    ((del(.rule_set_ip_cidr_accept_empty) |
                        if ($acceptEmpty or $legacyAddress or $pureAddress) then .match_response = true else . end)) as $newRule |
                    [$newRule, ($acceptEmpty or $legacyAddress or $pureAddress), ($before | first_server)]
                end;
            def default_eval_server:
                if ($facts.dns_finals | length) == 1 then $facts.dns_finals[0]
                elif ($facts.dns_servers | length) == 1 then $facts.dns_servers[0]
                else "" end;
            def migrate_dns_rules:
                [ .dns.rules[] | transform_rule ] as $items |
                (reduce $items[] as $item
                    ({rules: []};
                     ($item[0]) as $rule |
                     ($item[1]) as $needs |
                     (($item[2] | select(type == "string" and length > 0)) // default_eval_server) as $server |
                     if $needs then
                         if ($server | length) == 0 then error("DNS response matching 缺少可推导的 DNS server")
                         elif (.rules | length) > 0 and
                             (.rules[-1].action? == "evaluate") and
                             ((.rules[-1].tag? // "") == "") and
                             (.rules[-1].server == $server) then
                             .rules += [$rule]
                         else
                             .rules += [{action: "evaluate", server: $server}, $rule]
                         end
                     else .rules += [$rule]
                     end) | .rules);
            def migrate_deprecated: walk(
                if type == "object" and has("domain_strategy") then
                    if has("domain_resolver") then error("domain_strategy 与 domain_resolver 冲突")
                    elif (.domain_strategy | type) != "string" then error("domain_strategy 不是字符串")
                    elif .domain_strategy == "" then error("domain_strategy 为空")
                    else .domain_resolver = {server: "padm-local", strategy: .domain_strategy} | del(.domain_strategy)
                    end
                elif type == "object" and (.tls? | type) == "object" and (.tls | has("acme")) then
                    if (.tls | has("certificate_provider")) then error("tls.acme 与 tls.certificate_provider 冲突")
                    elif (.tls.acme | type) != "object" then error("tls.acme 不是对象，无法迁移")
                    else .tls.certificate_provider = ({type: "acme"} + .tls.acme) | del(.tls.acme)
                    end
                elif type == "object" and (.dns? | type) == "object" and (.dns | has("independent_cache")) then
                    .dns |= del(.independent_cache)
                elif type == "object" and (.cache_file? | type) == "object" and (.cache_file | has("store_rdrc")) then
                    if (.cache_file | has("store_dns")) and (.cache_file.store_dns != .cache_file.store_rdrc) then
                        error("store_rdrc 与 store_dns 冲突")
                    else .cache_file.store_dns = .cache_file.store_rdrc | del(.cache_file.store_rdrc)
                    end
                elif type == "object" and .type? == "remote" and has("download_detour") then
                    if has("http_client") then error("download_detour 与 http_client 冲突")
                    elif (.download_detour | type) != "string" then error("download_detour 不是字符串")
                    elif .download_detour == "" then del(.download_detour)
                    else .http_client = {detour: .download_detour} | del(.download_detour)
                    end
                else .
                end
            )
            | if (.dns? | type) == "object" and (.dns.rules? | type) == "array" then
                .dns.rules = migrate_dns_rules
              else . end
            | if $currentFile == $carrierFile and $facts.needs_domain_strategy and (($facts.has_local_resolver | not)) then
                if ((.dns? | type) == "null") then
                    .dns = {servers: [{tag: "padm-local", type: "local"}]}
                elif ((.dns? | type) != "object") then
                    error("DNS 配置不是对象，无法初始化 padm-local resolver")
                elif ((.dns.servers? | type) == "null") then
                    .dns.servers = [{tag: "padm-local", type: "local"}]
                elif ((.dns.servers | type) != "array") then
                    error("DNS servers 不是数组，无法初始化 padm-local resolver")
                elif any(.dns.servers[]?; type == "object" and .tag? == "padm-local") then
                    .
                else
                    .dns.servers += [{tag: "padm-local", type: "local"}]
                end
              else . end
            | if $currentFile == $carrierFile and $facts.needs_http_default then
                .route = (.route // {})
                | .http_clients = ((.http_clients // []) + [{tag: $facts.generated_http_tag, detour: $facts.default_outbound}])
                | .route.default_http_client = $facts.generated_http_tag
              else . end;
            (if $facts.needs_migration then migrate_deprecated else . end)
            | if ($ARGS.positional | index($currentFile)) != null then
                if $implicitWarpAllowedIps then del(.endpoints[0].peers[0].allowed_ips)
                else .endpoints[0].peers[0].allowed_ips = ["0.0.0.0/0","::/0"] end
              else . end
        ' "${warpTargets[@]}" <"${file}" >"${tmpFile}" 2>>"${logFile}"; then
            padmRemoveCleanupPath "${tmpFile}"
            printf '失败: 迁移配置失败：%s\n' "${file}" >>"${logFile}"
            padmRunRollback rollbackSingBoxMigrationOnExit || true
            return 1
        fi
        if ! commitGeneratedJsonFile "${tmpFile}" "${file}" "${mode}"; then
            padmRemoveCleanupPath "${tmpFile}"
            printf '失败: 写入迁移配置失败：%s\n' "${file}" >>"${logFile}"
            padmRunRollback rollbackSingBoxMigrationOnExit || true
            return 1
        fi
        printf '已迁移: %s\n' "${file}" >>"${logFile}"
    done

    if [[ "${needsMigration}" == true ]] && ! jq -s -e '
        def nonempty: type == "string" and length > 0;
        def dns_rules: .[] | .dns.rules[]? | recurse(.rules[]?);
        def rule_sets: .[] | .route.rule_set[]? | select(type == "object");
        def rule_set_tags:
            .rule_set? | if type == "array" then .[] else . end | select(type == "string");
        def needs_http_default:
            .type? == "remote" and
            (((has("http_client") | not) or (.http_client? == "")) and ((.download_detour? // "") == ""));
        ([rule_sets
          | select((.type? // "inline") == "inline" and (.tag? | type) == "string" and (.rules? | type) == "array")
          | [.rules[] | recurse(.rules[]?) | select(type == "object" and ((.rules? | type) != "array"))] as $leaves
          | select(($leaves | length) > 0 and all($leaves[]; has("ip_cidr") or has("ip_is_private")))
          | .tag] | unique) as $pureTags |
        ([.[].route.default_http_client? | select(nonempty)] | length > 0) as $has_http_default |
        ((any(dns_rules; has("strategy") or has("rule_set_ip_cidr_accept_empty") or
            ((has("ip_cidr") or has("ip_is_private")) and ((.match_response? // false) != true)) or
            (([rule_set_tags] | any(.[]; . as $tag | ($pureTags | index($tag)) != null)) and ((.match_response? // false) != true)))) | not) and
        ((any(rule_sets; .type? == "remote" and has("download_detour"))) | not) and
        ((any(.[] | .. | objects; has("domain_strategy"))) | not) and
        ($has_http_default or ((any(rule_sets; needs_http_default)) | not)) and
        ((any(.[] | .. | objects; ((.tls? | type) == "object" and (.tls | has("acme"))))) | not) and
        ((any(.[] | .. | objects; ((.dns? | type) == "object" and (.dns | has("independent_cache"))))) | not) and
        ((any(.[] | .. | objects; ((.cache_file? | type) == "object" and (.cache_file | has("store_rdrc"))))) | not)
    ' "${targets[@]}" >/dev/null 2>>"${logFile}"; then
        printf '失败: 迁移后检查仍发现 1.16 弃用字段，正在恢复旧配置\n' >>"${logFile}"
        padmRunRollback rollbackSingBoxMigrationOnExit || true
        return 1
    fi
    printf -v "${resultVar}" '%s' "${backupDir}"
    PADM_SINGBOX_MIGRATION[active]=false
    return 0
}

collectSingBoxCompatibilityFindings() {
    local statusFile=$1
    local logFile=$2
    local warnFile=$3
    local mode=${4:-upgrade}
    local file mergedFile shardDir defaultHttpClientConfigured=false
    local -a files=()

    coreCompatibilityAuditReset "${statusFile}" || return 1
    coreCompatibilityAuditReset "${warnFile}" || return 1
    : >"${logFile}" || return 1
    printf '核心: sing-box\n配置目录: %s\n阶段: 兼容扫描（%s）\n' "$(singBoxConfigShardDir)" "${mode}" >>"${logFile}" || return 1

    if ! singBoxConfigInstalled; then
        coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "未检测到 sing-box 配置" || return 1
        return 2
    fi
    if ! command -v jq >/dev/null 2>&1; then
        coreCompatibilityAuditFail "${statusFile}" "${logFile}" "缺少 jq，无法扫描 sing-box 配置" || return 1
        return 1
    fi

    mergedFile=$(singBoxMergedConfigFile)
    shardDir=$(singBoxConfigShardDir)
    for file in "${shardDir}"*.json; do
        [[ -f "${file}" ]] || continue
        files+=("${file}")
    done
    # 菜单诊断与 merge + check 使用同一配置源，严格预检保留原有扫描范围。
    if [[ "${mode}" != diagnostic || "${#files[@]}" -eq 0 ]] && [[ -f "${mergedFile}" ]]; then
        files=("${mergedFile}" "${files[@]}")
    fi
    if [[ "${#files[@]}" -eq 0 ]]; then
        coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "未找到 sing-box JSON 配置文件" || return 1
        return 2
    fi
    for file in "${files[@]}"; do
        if jq -e '(.route.default_http_client? // "") != ""' "${file}" >/dev/null 2>&1; then
            defaultHttpClientConfigured=true
            break
        fi
    done
    for file in "${files[@]}"; do
        singBoxCompatibilityAuditScanJsonFile "${file}" "${statusFile}" "${logFile}" "${warnFile}" "${defaultHttpClientConfigured}" "${mode}" || return 1
    done

    if [[ ! -s "${statusFile}" ]]; then
        if [[ "${mode}" == diagnostic ]]; then
            coreCompatibilityAuditPass "${statusFile}" "${logFile}" "兼容提示扫描完成，配置有效性以当前核心 merge + check 为准" || return 1
        else
            coreCompatibilityAuditPass "${statusFile}" "${logFile}" "未检测到需拦截的已知兼容风险" || return 1
        fi
    fi
    coreCompatibilityAuditHasFailures "${statusFile}" && return 1
    return 0
}

coreCompatibilityAuditHasFailures() {
    local statusFile=$1
    grep -q '^fail:' "${statusFile}" 2>/dev/null
}

summarizeCoreCompatibilityAudit() {
    local statusFile=$1
    local warnFile=$2
    local failCount=0 passCount=0 warnCount=0

    [[ -f "${statusFile}" ]] && failCount=$(grep -c '^fail:' "${statusFile}" 2>/dev/null || true)
    [[ -f "${statusFile}" ]] && passCount=$(grep -c '^pass:' "${statusFile}" 2>/dev/null || true)
    [[ -f "${warnFile}" ]] && warnCount=$(grep -c '.' "${warnFile}" 2>/dev/null || true)
    printf 'FAIL=%s WARN=%s PASS=%s' "${failCount}" "${warnCount}" "${passCount}"
}

showCoreCompatibilityAudit() {
    local collectFn=$1 cardFn=$2 missingMessage=$3 failureHint=$4 successMessage=$5
    local logFile=$6 statusFile=$7 warnFile=$8 rc=0

    "${collectFn}" "${statusFile}" "${logFile}" "${warnFile}" "${9:-upgrade}" || rc=$?
    if [[ "${rc}" -eq 2 ]]; then
        "${cardFn}" "无法检查" "${missingMessage}" "排查日志: ${logFile}"
    elif [[ "${rc}" -ne 0 ]]; then
        "${cardFn}" "失败" "排查日志: ${logFile}" "${failureHint}"
    elif [[ -s "${warnFile}" ]]; then
        "${cardFn}" "需关注" "提示: $(head -n 1 "${warnFile}")" "完整日志: ${logFile}"
    else
        "${cardFn}" "通过" "${successMessage}"
    fi
    return "${rc}"
}

showSingBoxCompatibilityAudit() {
    showCoreCompatibilityAudit collectSingBoxCompatibilityFindings singBoxCompatibilityAuditCard \
        "未检测到 sing-box 配置" "配置来源无法解析或扫描失败；配置有效性以当前核心 merge + check 为准" "未发现已知兼容提示" \
        "${1:-$(coreTmpFilePath padm-sing-box-compat-audit.log)}" "${2:-$(coreTmpFilePath padm-sing-box-compat-audit.status)}" "${3:-$(coreTmpFilePath padm-sing-box-compat-audit.warn)}" diagnostic
}

showSingBoxConfigValidation() {
    local logFile=${1:-$(coreTmpFilePath padm-core-sing-box-test.log)}
    local rc=0

    validateSingBoxConfigWithBinary "$(coreSingBoxBinaryPath)" "${logFile}" || rc=$?
    case "${rc}" in
    0) singBoxConfigValidationCard "通过" ;;
    2) singBoxConfigValidationCard "无法检查" "缺少 sing-box 二进制或配置" "排查日志: ${logFile}" ;;
    *) singBoxConfigValidationCard "失败" "排查日志: ${logFile}" ;;
    esac
    return "${rc}"
}

downloadSingBoxReleaseBinaryToTemp() {
    local version=$1
    local outVar=$2
    local tmpDirVar=${3:-}
    local tmpDir extractedDir binary

    padmCreateTempPath tmpDir -d "$(coreTmpFilePath padm-sing-box-compat-download.XXXXXX)" || return 1
    downloadSingBoxReleaseBinaryToTempDir "${version}" "${tmpDir}"
    local rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        padmRemoveCleanupPath "${tmpDir}"
        case "${rc}" in
        2) errorCard "sing-box 预发布包解压失败" ;;
        3|4) errorCard "sing-box 预发布包中未找到二进制" ;;
        esac
        return 1
    fi
    extractedDir="${tmpDir}/sing-box-${version/v/}${singBoxCoreCPUVendor}"
    binary="${extractedDir}/sing-box"
    printf -v "${outVar}" '%s' "${binary}"
    if [[ -n "${tmpDirVar}" ]]; then
        printf -v "${tmpDirVar}" '%s' "${tmpDir}"
    fi
}

validateSingBoxPrereleaseConfigWithMigration() {
    local binary=$1
    local version=$2
    local logFile=$3
    local originalConfDir originalShardDir shardName stagingRoot stagingConfDir migrationLog file
    local migrationBackup= validationRc=0 auditLegacy=true

    if ! singBoxVersionAtLeast "${version}" 1.14.0; then
        if ! singBoxHasWarpShards; then
            validateSingBoxConfigWithBinary "${binary}" "${logFile}"
            return $?
        fi
        auditLegacy=false
    fi
    originalConfDir=$(singBoxConfigConfDir) || return 1
    originalShardDir=$(singBoxConfigShardDir) || return 1
    shardName=$(basename -- "${originalShardDir%/}") || return 1
    padmCreateTmpRootPath stagingRoot padm-sing-box-prerelease-config.XXXXXX -d || return 1
    stagingConfDir="${stagingRoot}/conf"
    if ! padmEnsureSafeDirectory "${stagingConfDir}" || ! cp -aL "${originalConfDir}/." "${stagingConfDir}/"; then
        padmRemoveCleanupPath "${stagingRoot}"
        return 1
    fi
    migrationLog="${logFile}.migration"
    (
        singBoxConfigPath="${stagingConfDir}/${shardName}/"
        for file in "${singBoxConfigPath}"*.json; do
            [[ -f "${file}" ]] || continue
            removeManagedFileIfPresent "${stagingConfDir}/config.json" || exit 1
            break
        done
        if ! migrateSingBox116DeprecatedConfig migrationBackup "${migrationLog}" "${version}" "${originalShardDir}"; then
            [[ -n "${migrationBackup}" ]] && padmRemoveCleanupPath "${migrationBackup}"
            exit 1
        fi
        if [[ "${auditLegacy}" == true ]]; then
            collectSingBoxCompatibilityFindings "${stagingRoot}/risk.status" "${stagingRoot}/risk.log" "${stagingRoot}/risk.warn" || validationRc=$?
            cat "${stagingRoot}/risk.log" >>"${migrationLog}" || validationRc=1
        fi
        if [[ "${validationRc}" -eq 0 ]]; then
            validateSingBoxConfigWithBinary "${binary}" "${logFile}" || validationRc=$?
        fi
        [[ -n "${migrationBackup}" ]] && padmRemoveCleanupPath "${migrationBackup}"
        exit "${validationRc}"
    )
    validationRc=$?
    {
        printf '\n[目标版本配置迁移]\n'
        cat "${migrationLog}" 2>/dev/null || true
    } >>"${logFile}" || validationRc=1
    removeManagedFilesIfPresentIgnoreFailure "${migrationLog}"
    padmRemoveCleanupPath "${stagingRoot}" || true
    return "${validationRc}"
}

checkSingBoxPrereleaseCompatibility() {
    local version=${1:-}
    local logFile=${2:-$(coreTmpFilePath padm-core-sing-box-prerelease-audit.log)}
    local retainedTmpDirVar=${3:-}
    local downloadTmpDir=${4:-}
    local downloadedBinary= resolvedVersion= actualVersion=
    local validateLog="${logFile}.validate"
    local validateRc=0

    : >"${logFile}" || return 1
    printf '核心: sing-box\n配置目录: %s\n阶段: 预发布版试跑\n' "$(singBoxConfigShardDir)" >>"${logFile}" || return 1
    if ! singBoxConfigInstalled; then
        singBoxPrereleaseCompatibilityCard "无法检查" "未检测到 sing-box 配置" "排查日志: ${logFile}"
        return 2
    fi

    if [[ -n "${version}" ]]; then
        resolvedVersion=${version}
    else
        padmCaptureCancelableCommand resolvedVersion coreLatestReleaseTag SagerNet/sing-box true 2>/dev/null || resolvedVersion=
    fi
    if [[ -z "${resolvedVersion}" || "${resolvedVersion}" == "null" ]]; then
        printf '\n失败: 无法获取目标版本\n' >>"${logFile}"
        singBoxPrereleaseCompatibilityCard "失败" "无法获取预发布版本" "排查日志: ${logFile}"
        return 1
    fi
    printf '\n目标版本: %s\n' "${resolvedVersion}" >>"${logFile}" || return 1
    if [[ -n "${downloadTmpDir}" ]]; then
        downloadedBinary="${downloadTmpDir}/sing-box-${resolvedVersion#v}${singBoxCoreCPUVendor}/sing-box"
    elif ! downloadSingBoxReleaseBinaryToTemp "${resolvedVersion}" downloadedBinary downloadTmpDir; then
        printf '失败: 预发布二进制下载失败\n' >>"${logFile}"
        singBoxPrereleaseCompatibilityCard "失败" "预发布二进制下载失败" "排查日志: ${logFile}"
        return 1
    fi
    actualVersion=$(singBoxBinaryVersion "${downloadedBinary}" || true)
    printf '目标二进制: %s\n实际版本: %s\n' "${downloadedBinary}" "${actualVersion:-无法解析}" >>"${logFile}" || true
    if [[ -z "${actualVersion}" || "${actualVersion#v}" != "${resolvedVersion#v}" ]]; then
        [[ -n "${downloadTmpDir}" ]] && padmRemoveCleanupPath "${downloadTmpDir}"
        singBoxPrereleaseCompatibilityCard "失败" "下载二进制版本不匹配" "目标版本: ${resolvedVersion}" "实际版本: ${actualVersion:-无法解析}" "排查日志: ${logFile}"
        return 1
    fi
    validateSingBoxPrereleaseConfigWithMigration "${downloadedBinary}" "${resolvedVersion}" "${validateLog}" || validateRc=$?
    {
        printf '\n[目标二进制配置校验]\n'
        cat "${validateLog}" 2>/dev/null || true
    } >>"${logFile}"
    removeManagedFilesIfPresentIgnoreFailure "${validateLog}"
    if [[ "${validateRc}" -ne 0 ]]; then
        [[ -n "${downloadTmpDir}" ]] && padmRemoveCleanupPath "${downloadTmpDir}"
        if [[ "${validateRc}" -eq 2 ]]; then
            singBoxPrereleaseCompatibilityCard "无法检查" "配置在试跑期间不可用" "排查日志: ${logFile}"
            return 2
        fi
        singBoxPrereleaseCompatibilityCard "失败" "目标二进制无法加载当前配置" "排查日志: ${logFile}"
        return 1
    fi
    if [[ -n "${retainedTmpDirVar}" ]]; then
        printf -v "${retainedTmpDirVar}" '%s' "${downloadTmpDir}"
        singBoxPrereleaseCompatibilityCard "通过" "目标版本: ${resolvedVersion}" "预检通过，确认后安装本次已校验文件"
    else
        [[ -n "${downloadTmpDir}" ]] && padmRemoveCleanupPath "${downloadTmpDir}"
        singBoxPrereleaseCompatibilityCard "通过" "目标版本: ${resolvedVersion}" "仅执行 dry-run，未替换本机二进制"
    fi
    return 0
}

appendXrayCompatibilityHints() {
    local logFile=$1
    [[ -f "${logFile}" ]] || return 0
    if grep -Eqi 'echForceQuery|trustedXForwardedFor|settings\.clients|settings\.accounts|legacy reverse|unknown field.*users|unknown field.*clients|unknown field.*accounts|reverse' "${logFile}"; then
        {
            printf '\n[padm 兼容性提示]\n'
            printf -- '- 当前预发布仍兼容 settings.clients/settings.accounts，users 是建议迁移方向。\n'
            printf -- '- XHTTP / WS / HTTPUpgrade 如前置 CDN 或反代，建议显式复核 sockopt.trustedXForwardedFor。\n'
            printf -- '- Xray 26.5.9 起 echForceQuery 不再控制 ECH 行为；legacy reverse 会被拒绝，请迁移到 VLESS Reverse Proxy。\n'
        } >>"${logFile}"
    fi
    if grep -Fq 'SOCKS outbound "settings.servers"' "${logFile}"; then
        printf '\n[padm 兼容性提示]\n- 请将自定义 SOCKS 出站的 address、port、user、pass 移到 settings 下。\n' >>"${logFile}"
    fi
}

stageXrayManagedSocksConfig() {
    local version=$1 stageDir=$2 socksSource=${3:-}
    local configDir configFile file converted flatSettings=false
    configDir=$(coreXrayConfigDir) || return 1
    configFile=$(padmManagedFilePath "${configDir}" socks5_outbound.json) || return 1
    [[ -f "${configFile}" && ! -L "${configFile}" ]] || return 0
    if [[ -n "${socksSource}" ]]; then
        cat -- "${configFile}" >"${socksSource}" || return 1
        configFile=${socksSource}
    fi
    if xraySocksFlatSettingsSupported "${version}"; then flatSettings=true; fi

    # 仅转换与菜单生成结构完全一致的文件，避免丢失自定义字段。
    # 含注释等格式由候选 Xray 校验，迁移不改写原分片。
    converted=$(jq -Rsc --argjson flat "${flatSettings}" '
        def legacy: {servers:[{address, port, users:[{user, pass}]}]};
        def managed:
            keys == ["address","pass","port","user"] and
            all(.address, .user, .pass; type == "string" and length > 0) and
            (.port | type == "number" and . >= 1 and . <= 65535 and floor == .);
        (try fromjson catch empty) as $config
        | $config.outbounds[0].settings? | objects | . as $settings
        | select($config == {outbounds:[{tag:"socks5_outbound", protocol:"socks", settings:$settings}]})
        | if $flat then
            .servers[0]? | objects | {address, port} + (.users[0]? | objects)
            | select(managed and legacy == $settings)
          else select(managed) | legacy end
        | {outbounds:[{protocol:"socks", tag:"socks5_outbound", settings:.}]}
    ' "${configFile}") || return 1
    [[ -n "${converted}" ]] || return 0

    mkdir -m 0700 -- "${stageDir}" || return 1
    # 其余分片沿用原路径的内容及符号链接解析。
    for file in "${configDir}"/* "${configDir}"/.[!.]* "${configDir}"/..?*; do
        [[ -e "${file}" || -L "${file}" ]] || continue
        [[ "${file##*/}" != socks5_outbound.json && ( ! -d "${file}" || -L "${file}" ) ]] || continue
        ln -s -- "${file}" "${stageDir}/${file##*/}" || return 1
    done
    (umask 077; set -C; printf '%s\n' "${converted}" >"${stageDir}/socks5_outbound.json") || return 1
    printf '%s\n' "${stageDir}"
}

xraySocksConfigState() {
    local file=$1
    if [[ ! -e "${file}" && ! -L "${file}" ]]; then
        printf 'absent\n'
        return 0
    fi
    # 核对分片及链接目标的类型、权限、文件身份和内容。
    stat -c '%f %d:%i' -- "${file}" || return 1
    if [[ -f "${file}" ]]; then
        stat -Lc '%f %d:%i' -- "${file}" && sha256sum <"${file}"
    fi
}

xrayReplaceSocksConfig() {
    local staged=$1 target=$2 expected=$3 publishing=${4:-false}
    local displaced signal='' intTrap termTrap status=1 captured=false installed=false keep=false
    padmCreateTempFileForTarget displaced "${target}" displaced || return 1
    # 先验证同目录允许硬链接，失败时正式分片尚未移动。
    if ! ln -fT -- "${staged}" "${displaced}"; then
        padmRemoveCleanupPath "${displaced}"
        return 1
    fi

    if [[ "${publishing}" == true ]]; then
        # 等分片就位和事务状态明确后，再让退出回滚接手。
        intTrap=$(trap -p INT)
        termTrap=$(trap -p TERM)
        trap 'signal=INT' INT
        trap 'signal=TERM' TERM
    fi
    if [[ "$(xraySocksConfigState "${target}")" != "${expected}" ]]; then
        status=2
    elif mv -fT -- "${target}" "${displaced}"; then
        captured=true
        # 移存后核对实际取走的分片，再用硬链接发布，避免覆盖新到达的编辑。
        if [[ "$(xraySocksConfigState "${displaced}")" != "${expected}" ]]; then
            status=2
        elif [[ -z "${signal}" ]] && ln -T -- "${staged}" "${target}"; then
            status=0
            installed=true
        elif [[ ! -L "${target}" && "${target}" -ef "${staged}" ]]; then
            # 命令可能在链接成功后被中断，仍须回滚已发布的分片。
            installed=true
        fi
    elif [[ -L "${displaced}" || ( -e "${displaced}" && ! "${displaced}" -ef "${staged}" ) ]]; then
        captured=true
    elif [[ "$(xraySocksConfigState "${target}")" != "${expected}" ]]; then
        status=2
    fi
    if [[ "${installed}" == true ]]; then
        [[ "${publishing}" != true ]] || PADM_CORE_BINARY_INSTALL[socksPublished]=true
        if [[ "$(xraySocksConfigState "${displaced}")" != "${expected}" ]]; then
            keep=true
        fi
    elif [[ "${captured}" == true ]] && ! ln -T -- "${displaced}" "${target}"; then
        keep=true
    fi
    if [[ "${keep}" == true ]]; then
        padmForgetCleanupPath "${displaced}"
        errorCard "无法将 SOCKS 分片安全放回原路径，已保留移存分片: ${displaced}"
        [[ "${publishing}" != true ]] || PADM_CORE_BINARY_INSTALL[socksConflict]=true
        status=3
    else
        padmRemoveCleanupPath "${displaced}" || status=1
    fi
    if [[ "${publishing}" == true ]]; then
        eval "${intTrap:-trap - INT}"
        eval "${termTrap:-trap - TERM}"
        [[ -z "${signal}" ]] || kill -s "${signal}" "${BASHPID}"
    fi
    return "${status}"
}

xrayCompatibilityAuditScanJsonFile() {
    local file=$1
    local statusFile=$2
    local logFile=$3
    local warnFile=$4
    local finding findings=

    if ! findings=$(jq -r '
        [
            if any(.. | objects; has("settings") and (.settings | type == "object") and ((.settings | has("clients")) or (.settings | has("accounts")))) then "settings-alias" else empty end,
            if any(.. | objects; has("echForceQuery")) then "ech-force-query" else empty end,
            if (type == "object" and has("reverse")) then "legacy-reverse" else empty end,
            if any(
                .inbounds[]?;
                ((.streamSettings.network? == "ws") or
                 (.streamSettings.network? == "httpupgrade") or
                 (.streamSettings.network? == "xhttp") or
                 (.streamSettings.wsSettings? != null) or
                 (.streamSettings.httpupgradeSettings? != null) or
                 (.streamSettings.xhttpSettings? != null)) and
                ((((.streamSettings.sockopt.trustedXForwardedFor? // .sockopt.trustedXForwardedFor?) // "") | tostring | length) == 0)
            ) then "trusted-xff" else empty end,
            if any(.inbounds[]?; .protocol? == "tunnel") then "tunnel-inbound" else empty end,
            if any(.outbounds[]?; .protocol? == "dns") then "dns-outbound" else empty end
        ] | unique[]
    ' "${file}" 2>>"${logFile}"); then
        coreCompatibilityAuditFail "${statusFile}" "${logFile}" "JSON 无法解析：${file}" || return 1
        return 0
    fi

    while IFS= read -r finding; do
        case "${finding}" in
        settings-alias) coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "检测到兼容别名 settings.clients/accounts；当前预发布仍兼容，建议后续迁移到 users：${file}" || return 1 ;;
        ech-force-query) coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "检测到 echForceQuery；Xray 26.5.9 起该字段不再控制 ECH，配置 ECH 时将强制查询：${file}" || return 1 ;;
        legacy-reverse) coreCompatibilityAuditFail "${statusFile}" "${logFile}" "检测到 legacy reverse；Xray 26.5.9 起会拒绝该配置，请迁移到 VLESS Reverse Proxy：${file}" || return 1 ;;
        trusted-xff) coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "检测到 XHTTP/WS/HTTPUpgrade 入站未设置 trustedXForwardedFor；如前置 CDN/反代请专项复核：${file}" || return 1 ;;
        tunnel-inbound) coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "检测到 tunnel inbound；Xray 26.5.9+ 已调整相关字段，请复核 network/address/port 新 schema：${file}" || return 1 ;;
        dns-outbound) coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "检测到 DNS outbound；Xray 26.5.9+ 已调整相关字段，请复核 network/address/port 新 schema：${file}" || return 1 ;;
        esac
    done <<<"${findings}"
}

collectXrayCompatibilityFindings() {
    local statusFile=$1
    local logFile=$2
    local warnFile=$3
    local file foundJson=false configDir

    coreCompatibilityAuditReset "${statusFile}" || return 1
    coreCompatibilityAuditReset "${warnFile}" || return 1
    : >"${logFile}" || return 1
    printf '核心: Xray\n配置目录: %s\n阶段: 升级风险扫描\n' "$(coreXrayConfigDir)" >>"${logFile}" || return 1

    if ! xrayConfigInstalled; then
        coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "未检测到 Xray 配置" || return 1
        return 2
    fi
    if ! command -v jq >/dev/null 2>&1; then
        coreCompatibilityAuditFail "${statusFile}" "${logFile}" "缺少 jq，无法扫描 Xray 配置" || return 1
        return 1
    fi

    configDir=$(coreXrayConfigDir)
    for file in "${configDir}"/*.json; do
        [[ -f "${file}" ]] || continue
        foundJson=true
        xrayCompatibilityAuditScanJsonFile "${file}" "${statusFile}" "${logFile}" "${warnFile}" || return 1
    done

    if [[ "${foundJson}" != "true" ]]; then
        coreCompatibilityAuditWarn "${warnFile}" "${logFile}" "未找到 Xray JSON 配置文件" || return 1
        return 2
    fi

    if [[ ! -s "${statusFile}" ]] && [[ ! -s "${warnFile}" ]]; then
        coreCompatibilityAuditPass "${statusFile}" "${logFile}" "未检测到当前预发布已知兼容风险" || return 1
    fi
    coreCompatibilityAuditHasFailures "${statusFile}" && return 1
    return 0
}

showXrayCompatibilityAudit() {
    showCoreCompatibilityAudit collectXrayCompatibilityFindings xrayCompatibilityAuditCard \
        "未检测到 Xray 配置" "重点检查 JSON 解析 / legacy reverse" "未检测到当前预发布已知兼容风险" \
        "${1:-$(coreTmpFilePath padm-xray-compat-audit.log)}" "${2:-$(coreTmpFilePath padm-xray-compat-audit.status)}" "${3:-$(coreTmpFilePath padm-xray-compat-audit.warn)}"
}

downloadXrayReleaseBinaryToTemp() {
    local version=$1
    local outVar=$2
    local tmpDirVar=${3:-}
    local tmpDir binary

    padmCreateTempPath tmpDir -d "$(coreTmpFilePath padm-xray-compat-download.XXXXXX)" || return 1
    downloadXrayReleaseBinaryToTempDir "${version}" "${tmpDir}"
    local rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        padmRemoveCleanupPath "${tmpDir}"
        case "${rc}" in
        2) errorCard "Xray 预发布包解压失败" ;;
        3) errorCard "Xray 预发布包中未找到二进制" ;;
        esac
        return 1
    fi
    binary="${tmpDir}/xray"
    printf -v "${outVar}" '%s' "${binary}"
    if [[ -n "${tmpDirVar}" ]]; then
        printf -v "${tmpDirVar}" '%s' "${tmpDir}"
    fi
}

showXrayConfigHealthCheck() {
    local binary validateLog strictLog
    local validateRc=0 strictRc=0

    if ! xrayInstalled; then
        xrayConfigValidationCard "无法检查" "未检测到 Xray 二进制"
        return 2
    fi
    if ! xrayConfigInstalled; then
        xrayConfigValidationCard "无法检查" "未检测到 Xray 配置"
        return 2
    fi

    binary=$(coreXrayBinaryPath)
    validateLog=$(coreTmpFilePath padm-core-xray-test.log)
    strictLog=$(coreTmpFilePath padm-core-xray-strict-test.log)

    validateXrayConfigWithBinary "${binary}" "${validateLog}" || validateRc=$?
    if [[ "${validateRc}" -ne 0 ]]; then
        if [[ "${validateRc}" -eq 2 ]]; then
            xrayConfigValidationCard "无法检查" "运行检查缺少前提" "排查日志: ${validateLog}"
        else
            xrayConfigValidationCard "失败" "运行检查未通过" "排查日志: ${validateLog}"
        fi
        return "${validateRc}"
    fi

    validateXrayConfigStrictWithBinary "${binary}" "${strictLog}" || strictRc=$?
    if [[ "${strictRc}" -ne 0 && "${strictRc}" -ne 2 ]]; then
        appendXrayCompatibilityHints "${strictLog}"
        xrayConfigValidationCard "需关注" "运行检查: 通过" "严格检查未通过，日志: ${strictLog}"
        return 0
    fi
    if [[ "${strictRc}" -eq 2 ]]; then
        xrayConfigValidationCard "无法检查" "严格检查缺少前提" "排查日志: ${strictLog}"
        return 2
    fi
    xrayConfigValidationCard "通过" "运行检查: 通过" "严格检查: 通过"
}

checkXrayPrereleaseCompatibility() {
    local version=${1:-}
    local logFile=${2:-$(coreTmpFilePath padm-core-xray-prerelease-audit.log)}
    local retainedTmpDirVar=${3:-}
    local downloadedBinary= downloadTmpDir= resolvedVersion= actualVersion= validationDir=
    local riskStatus="${logFile}.risk.status"
    local riskLog="${logFile}.risk.log"
    local riskWarn="${logFile}.risk.warn"
    local validateLog="${logFile}.validate"
    local strictLog="${logFile}.strict"
    local scanRc=0 validateRc=0 strictRc=0
    local completionMessage="仅执行 dry-run，未替换本机二进制"

    : >"${logFile}" || return 1
    collectXrayCompatibilityFindings "${riskStatus}" "${riskLog}" "${riskWarn}" || scanRc=$?
    {
        printf '核心: Xray\n配置目录: %s\n阶段: 预发布版试跑\n' "$(coreXrayConfigDir)"
        printf '\n[本地升级风险扫描]\n'
        cat "${riskLog}" 2>/dev/null || true
    } >"${logFile}" || { removeManagedFilesIfPresentIgnoreFailure "${riskStatus}" "${riskLog}" "${riskWarn}"; return 1; }
    removeManagedFilesIfPresentIgnoreFailure "${riskStatus}" "${riskLog}" "${riskWarn}"
    if [[ "${scanRc}" -eq 2 ]]; then
        xrayPrereleaseCompatibilityCard "无法检查" "未检测到 Xray 配置" "排查日志: ${logFile}"
        return 2
    fi
    if [[ "${scanRc}" -ne 0 ]]; then
        xrayPrereleaseCompatibilityCard "失败" "本地升级风险扫描未通过" "排查日志: ${logFile}"
        return 1
    fi

    if [[ -n "${version}" ]]; then
        resolvedVersion=${version}
    else
        padmCaptureCancelableCommand resolvedVersion coreLatestReleaseTag XTLS/Xray-core true 2>/dev/null || resolvedVersion=
    fi
    if [[ -z "${resolvedVersion}" || "${resolvedVersion}" == "null" ]]; then
        printf '\n失败: 无法获取目标版本\n' >>"${logFile}"
        xrayPrereleaseCompatibilityCard "失败" "无法获取预发布版本" "排查日志: ${logFile}"
        return 1
    fi
    printf '\n目标版本: %s\n' "${resolvedVersion}" >>"${logFile}" || return 1
    if ! downloadXrayReleaseBinaryToTemp "${resolvedVersion}" downloadedBinary downloadTmpDir; then
        printf '失败: 预发布二进制下载失败\n' >>"${logFile}"
        xrayPrereleaseCompatibilityCard "失败" "预发布二进制下载失败" "排查日志: ${logFile}"
        return 1
    fi
    actualVersion=$(xrayBinaryVersion "${downloadedBinary}" || true)
    printf '目标二进制: %s\n实际版本: %s\n' "${downloadedBinary}" "${actualVersion:-无法解析}" >>"${logFile}" || true
    if [[ -z "${actualVersion}" || "${actualVersion#v}" != "${resolvedVersion#v}" ]]; then
        [[ -n "${downloadTmpDir}" ]] && padmRemoveCleanupPath "${downloadTmpDir}"
        xrayPrereleaseCompatibilityCard "失败" "下载二进制版本不匹配" "目标版本: ${resolvedVersion}" "实际版本: ${actualVersion:-无法解析}" "排查日志: ${logFile}"
        return 1
    fi

    if ! validationDir=$(stageXrayManagedSocksConfig "${actualVersion}" "${downloadTmpDir}/config" 2>>"${logFile}"); then
        padmRemoveCleanupPath "${downloadTmpDir}"
        xrayPrereleaseCompatibilityCard "失败" "无法准备目标 SOCKS 配置" "排查日志: ${logFile}"
        return 1
    fi
    validateXrayConfigWithBinary "${downloadedBinary}" "${validateLog}" "${validationDir}" || validateRc=$?
    {
        printf '\n[运行校验]\n'
        cat "${validateLog}" 2>/dev/null || true
    } >>"${logFile}"
    if [[ "${validateRc}" -ne 0 ]]; then
        removeManagedFilesIfPresentIgnoreFailure "${validateLog}" "${strictLog}"
        appendXrayCompatibilityHints "${logFile}"
        [[ -n "${downloadTmpDir}" ]] && padmRemoveCleanupPath "${downloadTmpDir}"
        if [[ "${validateRc}" -eq 2 ]]; then
            xrayPrereleaseCompatibilityCard "无法检查" "配置在试跑期间不可用" "排查日志: ${logFile}"
            return 2
        fi
        xrayPrereleaseCompatibilityCard "失败" "运行校验失败" "目标版本: ${resolvedVersion}" "排查日志: ${logFile}"
        return 1
    fi
    validateXrayConfigStrictWithBinary "${downloadedBinary}" "${strictLog}" "${validationDir}" || strictRc=$?
    {
        printf '\n[严格校验]\n'
        cat "${strictLog}" 2>/dev/null || true
    } >>"${logFile}"
    removeManagedFilesIfPresentIgnoreFailure "${validateLog}" "${strictLog}"
    if [[ "${strictRc}" -ne 0 ]]; then
        appendXrayCompatibilityHints "${logFile}"
        [[ -n "${downloadTmpDir}" ]] && padmRemoveCleanupPath "${downloadTmpDir}"
        if [[ "${strictRc}" -eq 2 ]]; then
            xrayPrereleaseCompatibilityCard "无法检查" "配置在试跑期间不可用" "排查日志: ${logFile}"
            return 2
        fi
        xrayPrereleaseCompatibilityCard "失败" "严格校验失败" "目标版本: ${resolvedVersion}" "排查日志: ${logFile}"
        return 1
    fi
    if [[ -n "${retainedTmpDirVar}" ]]; then
        [[ -z "${validationDir}" ]] || padmRemoveCleanupPath "${validationDir}" || return 1
        printf -v "${retainedTmpDirVar}" '%s' "${downloadTmpDir}"
        completionMessage="预检通过，确认后安装本次已校验文件"
    else
        [[ -n "${downloadTmpDir}" ]] && padmRemoveCleanupPath "${downloadTmpDir}"
    fi
    xrayPrereleaseCompatibilityCard "通过" "目标版本: ${resolvedVersion}" "已通过运行校验和严格校验" "${completionMessage}"
    return 0
}

appendSingBoxCompatibilityHints() {
    local logFile=$1
    [[ -f "${logFile}" ]] || return 0
    if grep -Eqi 'legacy DNS servers|legacy special outbounds|legacy domain strategy|domain_resolver|default_domain_resolver|wireguard.*outbound|domain_strategy|independent_cache|download_detour|default_http_client|隐式默认 HTTP client|默认 HTTP client|tls\.acme|store_rdrc|certificate_provider|store_dns|rule_set_ip_cidr_accept_empty|match_response|DNS 规则 strategy' "${logFile}"; then
        {
            printf '\n[padm 兼容性提示]\n'
            printf -- '- sing-box 1.13+ 已移除 legacy special outbounds；阻断规则应使用 route action: reject，不再使用 type=block 出站。\n'
            printf -- '- sing-box 1.13+ 已移除旧 WireGuard outbound；请迁移到 endpoints[type=wireguard]。\n'
            printf -- '- sing-box 1.14 已移除旧 DNS server 格式与拨号字段 domain_strategy；请使用 typed DNS servers 与 domain_resolver/default_domain_resolver。入站 domain_strategy 自 1.13 移除，应迁移到 route action。\n'
            printf -- '- sing-box 1.14 已弃用 independent_cache、download_detour 与隐式默认 HTTP client；请在 1.16 前迁移。\n'
            printf -- '- sing-box 1.14 已弃用内嵌 tls.acme 与 store_rdrc；请迁移到 certificate_provider 与 store_dns。\n'
            printf -- '- sing-box 1.14 已弃用 DNS 规则 strategy、rule_set_ip_cidr_accept_empty 及未带 match_response 的 ip_cidr/ip_is_private；请迁移到 domain_resolver 或 evaluate + match_response。\n'
        } >>"${logFile}"
    fi
}

runCoreServiceActionAllowFailure() {
    "$@"
}

runCoreInstall() {
    local core=$1 operation=$2 inputVariable installStatus=0 previousDomain=${domain:-}
    shift 2
    local selectCoreType
    case "${core}" in
    xray) selectCoreType=1 ;;
    sing-box) selectCoreType=2 ;;
    *) return 1 ;;
    esac
    local PADM_INSTALL_RESET_HISTORY=false PADM_INSTALL_CLIENTS_PREPARED=false
    local PADM_INSTALL_HY2_DNS_PENDING=
    local PADM_INSTALL_REALITY_PROFILE_CACHE=
    local realityPort= realityGrpcPort= xHTTPort=
    local -A PADM_INSTALL_SINGBOX_PORTS=()
    local PADM_INSTALL_HY2_INPUTS_PREPARED=false PADM_INSTALL_TUIC_INPUTS_PREPARED=false
    local hysteria2BandwidthMode="${hysteria2BandwidthMode:-}"
    local hysteria2ClientDownloadSpeed="${hysteria2ClientDownloadSpeed:-}" hysteria2ClientUploadSpeed="${hysteria2ClientUploadSpeed:-}"
    local hysteria2ObfsType="${hysteria2ObfsType:-}" hysteria2ObfsPassword="${hysteria2ObfsPassword:-}" hysteria2Masquerade="${hysteria2Masquerade:-}"
    local tuicAlgorithm="${tuicAlgorithm:-}"
    local dnsAPIStatus dnsAPIType cfAPIToken cfZoneID aliKey aliSecret sslIPv6
    local AUTO_UUID="${AUTO_UUID:-}" AUTO_USER="${AUTO_USER:-}" AUTO_PORT="${AUTO_PORT:-}"
    local PADM_CORE_INSTALL_HAS_XHTTP_FRONT=false PADM_CORE_INSTALL_XHTTP_FRONT_PORT=
    if isXhttpTlsNginxConfig; then
        if ! PADM_CORE_INSTALL_XHTTP_FRONT_PORT=$(readXhttpTlsNginxPort); then
            [[ "${PADM_XHTTP_TLS_REINSTALL_REQUIRED:-false}" == true ]] || return 1
        fi
        PADM_CORE_INSTALL_HAS_XHTTP_FRONT=true
    fi
    local -A previousInputs=()
    for inputVariable in "${PADM_INSTALL_INPUT_VARIABLES[@]}" lastInstallationConfig; do
        [[ ! -v "${inputVariable}" ]] || previousInputs["${inputVariable}"]=${!inputVariable}
    done
    if ! prepareCoreInstallInputs "${core}"; then
        installStatus=1
    else
        coreSwitchConfigTransaction "${core}" padmRunPortAllowTransaction "${operation}" "$@" || installStatus=$?
    fi
    if [[ "${installStatus}" != 0 && "${PADM_INSTALL_RESET_HISTORY:-false}" == true ]]; then
        for inputVariable in "${PADM_INSTALL_INPUT_VARIABLES[@]}" lastInstallationConfig; do
            if [[ -v "previousInputs[${inputVariable}]" ]]; then
                printf -v "${inputVariable}" '%s' "${previousInputs[${inputVariable}]}"
            else
                unset "${inputVariable}"
            fi
        done
    elif [[ "${installStatus}" != 0 ]]; then
        domain=${previousDomain}
    fi
    return "${installStatus}"
}

coreInstallServiceAction() {
    local failureMessage=$1
    shift
    if ! runCoreServiceActionAllowFailure "$@"; then
        errorCard "${failureMessage}"
        return 1
    fi
}

restoreCoreBinaryBackup() {
    local backupBinary=$1
    local targetBinary=$2
    local mode
    [[ -f "${backupBinary}" ]] || return 1
    mode=$(stat -c %a "${backupBinary}") || return 1
    restoreManagedFileFromBackup "${backupBinary}" "${targetBinary}" "${mode}"
}

restoreCoreOptionalFileBackup() {
    local backupFile=$1
    local targetFile=$2
    local mode=${3:-644}
    if [[ ! -e "${backupFile}" ]]; then
        padmCommitTargetIsFileLike "${targetFile}" || return 1
        removeManagedFileIfPresent "${targetFile}" || return 1
        return 0
    fi
    restoreManagedFileFromBackup "${backupFile}" "${targetFile}" "${mode}"
}

rollbackDownloadedCoreBinaryInstallOnExit() {
    [[ "${PADM_CORE_BINARY_INSTALL[active]:-false}" == true ]] || return 0
    PADM_CORE_BINARY_INSTALL[active]=false
    local status=0 backup

    # 未替换核心时只恢复配置和原运行态，不触碰运行中的旧文件。
    if [[ "${PADM_CORE_BINARY_INSTALL[prepared]:-true}" != true ]]; then
        if [[ -n "${PADM_CORE_BINARY_INSTALL[migrationBackup]:-}" ]]; then
            singBoxUpgradeMigrationRollback "${PADM_CORE_BINARY_INSTALL[migrationBackup]}" || status=1
        fi
        if [[ "${status}" == 0 && -n "${PADM_CORE_BINARY_INSTALL[action]:-}" ]]; then
            checkPortOpenRestoreCoreServiceState "${PADM_CORE_BINARY_INSTALL[wasRunning]}" \
                "${PADM_CORE_BINARY_INSTALL[running]}" "${PADM_CORE_BINARY_INSTALL[action]}" || status=1
        fi
    elif runCoreServiceActionAllowFailure "${PADM_CORE_BINARY_INSTALL[action]}" stop; then
        # 新服务含待启动任务必须先停止，之后才允许恢复旧文件。
        if [[ "${PADM_CORE_BINARY_INSTALL[socksPublished]:-false}" == true ]]; then
            local socksConfig=${PADM_CORE_BINARY_INSTALL[socksConfig]}
            local socksBackup=${PADM_CORE_BINARY_INSTALL[socksBackup]} socksRestore=
            if [[ ! -f "${socksBackup}" || -L "${socksBackup}" ]] ||
                ! padmCreateTempFileForTarget socksRestore "${socksConfig}" restore ||
                ! cp -p -- "${socksBackup}" "${socksRestore}" ||
                ! chmod "${PADM_CORE_BINARY_INSTALL[socksMode]}" "${socksRestore}"; then
                status=1
            elif ! xrayReplaceSocksConfig "${socksRestore}" "${socksConfig}" "${PADM_CORE_BINARY_INSTALL[socksStageState]}"; then
                errorCard "无法安全恢复 SOCKS 分片，已保留现场和备份"
                status=1
            fi
            [[ -z "${socksRestore}" ]] || padmRemoveCleanupPath "${socksRestore}" || status=1
        fi
        [[ "${PADM_CORE_BINARY_INSTALL[socksConflict]:-false}" != true ]] || status=1
        if [[ -n "${PADM_CORE_BINARY_INSTALL[migrationBackup]:-}" ]]; then
            if ! checkLogBackupRestore "${PADM_CORE_BINARY_INSTALL[migrationBackup]}"; then
                status=1
                statusCard "sing-box 更新失败" "迁移配置恢复失败，已跳过旧服务启动" \
                    "配置备份: ${PADM_CORE_BINARY_INSTALL[migrationBackup]}"
            fi
        fi
        if [[ -n "${PADM_CORE_BINARY_INSTALL[cronet]:-}" ]]; then
            if [[ -n "${PADM_CORE_BINARY_INSTALL[cronetBackup]}" ]]; then
                restoreManagedFileFromBackup "${PADM_CORE_BINARY_INSTALL[cronetBackup]}" \
                    "${PADM_CORE_BINARY_INSTALL[cronet]}" 644 || status=1
            else
                restoreCoreOptionalFileBackup "" "${PADM_CORE_BINARY_INSTALL[cronet]}" 644 || status=1
            fi
        fi
        if [[ -n "${PADM_CORE_BINARY_INSTALL[binaryBackup]}" ]]; then
            restoreCoreBinaryBackup "${PADM_CORE_BINARY_INSTALL[binaryBackup]}" \
                "${PADM_CORE_BINARY_INSTALL[binary]}" || status=1
        else
            restoreCoreOptionalFileBackup "" "${PADM_CORE_BINARY_INSTALL[binary]}" 755 || status=1
        fi
        if [[ "${status}" == 0 ]]; then
            checkPortOpenRestoreCoreServiceState "${PADM_CORE_BINARY_INSTALL[wasRunning]}" \
                "${PADM_CORE_BINARY_INSTALL[running]}" "${PADM_CORE_BINARY_INSTALL[action]}" || status=1
        fi
    else
        status=1
    fi
    for backup in "${PADM_CORE_BINARY_INSTALL[binaryBackup]:-}" \
        "${PADM_CORE_BINARY_INSTALL[cronetBackup]:-}" "${PADM_CORE_BINARY_INSTALL[migrationBackup]:-}" \
        "${PADM_CORE_BINARY_INSTALL[socksBackup]:-}" \
        "${PADM_CORE_BINARY_INSTALL[backupRoot]:-}"; do
        [[ -n "${backup}" ]] || continue
        if [[ "${status}" == 0 ]]; then
            padmRemoveCleanupPath "${backup}" || { status=1; padmForgetCleanupPath "${backup}"; }
        else
            padmForgetCleanupPath "${backup}"
        fi
    done
    [[ "${status}" == 0 ]] || errorCard "${PADM_CORE_BINARY_INSTALL[name]} 安装失败或取消后恢复失败，请手动检查服务和备份: ${PADM_CORE_BINARY_INSTALL[binaryBackup]:-} ${PADM_CORE_BINARY_INSTALL[cronetBackup]:-} ${PADM_CORE_BINARY_INSTALL[migrationBackup]:-} ${PADM_CORE_BINARY_INSTALL[socksBackup]:-}"
    return "${status}"
}

installDownloadedXrayBinary() {
    local version=$1
    local tmpDir=${2:-}
    local oldBinary backupBinary= newBinary logFile installedVersion actualVersion
    local validationDir= socksConfig socksSource socksState socksBackup= socksMode= socksStage= socksStageState=
    local reusedPreparedDir=false
    local rc commitError=
    logFile=$(coreTmpFilePath padm-core-xray-upgrade-test.log)
    [[ -n "${tmpDir}" ]] && reusedPreparedDir=true
    if [[ -z "${tmpDir}" ]]; then
        padmCreateTempPath tmpDir -d /etc/padm/tmp.xray.XXXXXX || return 1
        downloadXrayReleaseBinaryToTempDir "${version}" "${tmpDir}"
        rc=$?
        if [[ "${rc}" -ne 0 ]]; then
            padmRemoveCleanupPath "${tmpDir}"
            case "${rc}" in
            2) errorCard "Xray-core 解压失败" ;;
            3) errorCard "Xray-core 资产中未找到 xray 二进制" ;;
            esac
            return 1
        fi
    fi
    newBinary="${tmpDir}/xray"
    if ! coreExtractedFileIsRegular "${newBinary}" || [[ ! -x "${newBinary}" ]]; then
        padmRemoveCleanupPath "${tmpDir}"
        errorCard "Xray-core 已校验临时文件不可用"
        return 1
    fi
    if [[ "${reusedPreparedDir}" == "true" ]]; then
        actualVersion=$(xrayBinaryVersion "${newBinary}" || true)
        if [[ -z "${actualVersion}" || "${actualVersion#v}" != "${version#v}" ]]; then
            padmRemoveCleanupPath "${tmpDir}"
            statusCard "Xray-core 更新失败" "已校验二进制版本发生变化" "目标版本: ${version}" "实际版本: ${actualVersion:-无法解析}"
            return 1
        fi
    fi
    if ! socksConfig=$(padmManagedFilePath "$(coreXrayConfigDir)" socks5_outbound.json) ||
        ! socksState=$(xraySocksConfigState "${socksConfig}") ||
        ! socksSource=$(mktemp -- "${tmpDir}/socks5-source.XXXXXX") ||
        ! validationDir=$(stageXrayManagedSocksConfig "${version}" "${tmpDir}/config" "${socksSource}" 2>"${logFile}"); then
        padmRemoveCleanupPath "${tmpDir}"
        xrayConfigValidationFailureCard "无法准备目标 SOCKS 配置" "排查日志: ${logFile}"
        return 1
    fi
    if xrayConfigInstalled && ! validateXrayConfigWithBinary "${newBinary}" "${logFile}" "${validationDir}"; then
        padmRemoveCleanupPath "${tmpDir}"
        appendXrayCompatibilityHints "${logFile}"
        xrayConfigValidationFailureCard "已取消升级" "排查日志: ${logFile}"
        return 1
    fi
    if [[ "${reusedPreparedDir}" == "true" ]] && xrayConfigInstalled &&
        ! validateXrayConfigStrictWithBinary "${newBinary}" "${logFile}" "${validationDir}"; then
        padmRemoveCleanupPath "${tmpDir}"
        appendXrayCompatibilityHints "${logFile}"
        xrayConfigValidationFailureCard "已取消升级" "严格校验失败，排查日志: ${logFile}"
        return 1
    fi
    if [[ "$(xraySocksConfigState "${socksConfig}")" != "${socksState}" ]]; then
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "Xray-core 更新失败" "SOCKS 配置在校验期间发生变化，请重试"
        return 1
    fi

    oldBinary=$(coreXrayBinaryPath)
    validateCoreInstallTargetPath "${oldBinary}" "Xray-core" || { padmRemoveCleanupPath "${tmpDir}"; return 1; }
    if ! padmEnsureSafeDirectory "$(dirname "${oldBinary}")"; then
        padmRemoveCleanupPath "${tmpDir}"
        errorCard "Xray-core 安装目录创建失败"
        return 1
    fi
    if [[ -f "${oldBinary}" ]]; then
        if ! padmCreateTempFileForTarget backupBinary "${oldBinary}" bak ||
            ! backupManagedFileToPath "${oldBinary}" "${backupBinary}" 755; then
            [[ -z "${backupBinary}" ]] || padmRemoveCleanupPath "${backupBinary}" || true
            padmRemoveCleanupPath "${tmpDir}"
            errorCard "Xray-core 旧二进制备份失败"
            return 1
        fi
    fi
    if [[ -n "${validationDir}" ]]; then
        if [[ -L "${socksConfig}" ]] || ! socksMode=$(stat -c %a -- "${socksConfig}") ||
            ! padmCreateTempFileForTarget socksBackup "${socksConfig}" bak ||
            ! backupManagedFileToPath "${socksConfig}" "${socksBackup}" "${socksMode}" ||
            ! cmp -s -- "${socksSource}" "${socksBackup}"; then
            [[ -z "${socksBackup}" ]] || padmRemoveCleanupPath "${socksBackup}" || true
            [[ -z "${backupBinary}" ]] || padmRemoveCleanupPath "${backupBinary}" || true
            padmRemoveCleanupPath "${tmpDir}"
            errorCard "Xray-core SOCKS 配置已变化或无法备份，请重试"
            return 1
        fi
    fi
    local -A PADM_CORE_BINARY_INSTALL=([active]=true [prepared]=false [name]=Xray-core [binary]="${oldBinary}" [binaryBackup]="${backupBinary}" \
        [socksConfig]="${socksConfig}" [socksBackup]="${socksBackup}" [socksMode]="${socksMode}" \
        [action]=handleXray [running]=xrayRunning [wasRunning]=false)
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    if xrayRunning; then PADM_CORE_BINARY_INSTALL[wasRunning]=true; fi
    padmRegisterExitRollback rollbackDownloadedCoreBinaryInstallOnExit
    if ! runCoreServiceActionAllowFailure handleXray stop; then
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "Xray-core 更新失败" "Xray 服务停止失败，已取消替换" "排查日志: ${logFile}"
        return 1
    fi
    if [[ "$(xraySocksConfigState "${socksConfig}")" != "${socksState}" ]]; then
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "Xray-core 更新失败" "SOCKS 配置在停服期间发生变化，请重试"
        return 1
    fi
    PADM_CORE_BINARY_INSTALL[prepared]=true
    if ! commitStagedCoreInstallFile "${newBinary}" "${oldBinary}" 755; then
        commitError="核心二进制提交失败"
    elif [[ -n "${validationDir}" ]] &&
        ! { padmCreateTempFileForTarget socksStage "${socksConfig}" install &&
            cp -- "${validationDir}/socks5_outbound.json" "${socksStage}" &&
            chmod "${socksMode}" "${socksStage}" &&
            socksStageState=$(xraySocksConfigState "${socksStage}"); }; then
        commitError="SOCKS 配置提交失败"
    elif [[ "$(xraySocksConfigState "${socksConfig}")" != "${socksState}" ]]; then
        commitError="SOCKS 配置在替换核心期间发生变化，请重试"
    elif [[ -n "${socksStage}" ]]; then
        PADM_CORE_BINARY_INSTALL[socksStageState]=${socksStageState}
        rc=0
        xrayReplaceSocksConfig "${socksStage}" "${socksConfig}" "${socksState}" true || rc=$?
        case "${rc}" in
            0) padmRemoveCleanupPath "${socksStage}" || commitError="SOCKS 暂存分片清理失败" ;;
            2) commitError="SOCKS 配置在发布期间发生变化，已保留编辑，请重试" ;;
            3) commitError="SOCKS 配置发布冲突，已保留分片和备份，请手动检查服务" ;;
            *) commitError="SOCKS 配置提交失败" ;;
        esac
    fi
    if [[ -n "${commitError}" ]]; then
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        [[ -z "${socksStage}" ]] || padmRemoveCleanupPath "${socksStage}"
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "Xray-core 更新失败" "${commitError}" "排查日志: ${logFile}"
        return 1
    fi
    runCoreServiceActionAllowFailure handleXray start || true
    installedVersion=$(coreXrayCurrentVersion)
    if xrayInstalled && xrayRunning && [[ "${installedVersion}" == "${version}" ]]; then
        PADM_CORE_BINARY_INSTALL[active]=false
        successCard "Xray-core更新成功" "当前版本: ${installedVersion}"
        padmRemoveCleanupPath "${tmpDir}"
        [[ -n "${backupBinary}" ]] && padmRemoveCleanupPath "${backupBinary}" || true
        [[ -z "${socksBackup}" ]] || padmRemoveCleanupPath "${socksBackup}" || true
        return 0
    fi
    if [[ "${installedVersion}" != "${version}" ]]; then
        printf '目标版本: %s\n实际版本: %s\n' "${version}" "${installedVersion}" >>"${logFile}"
    fi
    padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
    padmRemoveCleanupPath "${tmpDir}"
    statusCard "Xray-core 更新失败" "核心未按目标版本运行" "目标版本: ${version}" "实际版本: ${installedVersion}" "排查日志: ${logFile}"
    return 1
}

installDownloadedSingBoxBinary() {
    local version=$1
    local tmpDir=${2:-}
    local singBoxConfigPath=${singBoxConfigPath:-$(singBoxConfigShardDir)}
    local oldBinary backupBinary= extractedDir newBinary logFile cronetPath cronetBackup= actualVersion migrationBackupDir=
    local rc
    logFile=$(coreTmpFilePath padm-core-sing-box-upgrade-test.log)
    if [[ -z "${tmpDir}" ]]; then
        padmCreateTempPath tmpDir -d /etc/padm/tmp.sing-box.XXXXXX || return 1
        downloadSingBoxReleaseBinaryToTempDir "${version}" "${tmpDir}"
        rc=$?
        if [[ "${rc}" -ne 0 ]]; then
            padmRemoveCleanupPath "${tmpDir}"
            case "${rc}" in
            2) errorCard "sing-box 解压失败" ;;
            3) errorCard "sing-box 资产中缺少 libcronet.so" ;;
            4) errorCard "sing-box 资产中未找到 sing-box 二进制" ;;
            esac
            return 1
        fi
    fi
    extractedDir="${tmpDir}/sing-box-${version/v/}${singBoxCoreCPUVendor}"
    newBinary="${extractedDir}/sing-box"
    if ! coreExtractedFileIsRegular "${newBinary}" || [[ ! -x "${newBinary}" ]] || ! coreExtractedFileIsRegular "${extractedDir}/libcronet.so"; then
        padmRemoveCleanupPath "${tmpDir}"
        errorCard "sing-box 已校验临时文件不可用"
        return 1
    fi
    actualVersion=$(singBoxBinaryVersion "${newBinary}" || true)
    if [[ -z "${actualVersion}" || "${actualVersion#v}" != "${version#v}" ]]; then
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "sing-box 更新失败" "已校验二进制版本发生变化" "目标版本: ${version}" "实际版本: ${actualVersion:-无法解析}"
        return 1
    fi
    if [[ "$(singBoxV2rayApiCapability "${newBinary}")" != supported ]]; then
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "sing-box 更新失败" "目标二进制未通过 with_v2ray_api 能力检查，已保留当前核心" \
            "请使用本项目发布的 sing-box 统计版"
        return 1
    fi
    local -A PADM_CORE_BINARY_INSTALL=([active]=true [prepared]=false [name]=sing-box [migrationBackup]=)
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback rollbackDownloadedCoreBinaryInstallOnExit
    if singBoxConfigInstalled && { singBoxVersionAtLeast "${version}" 1.14.0 || singBoxHasWarpShards; } &&
        ! migrateSingBox116DeprecatedConfig 'PADM_CORE_BINARY_INSTALL[migrationBackup]' "${logFile}.migration" "${version}"; then
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "sing-box 配置迁移失败" "已取消升级" "排查日志: ${logFile}.migration"
        return 1
    fi
    migrationBackupDir=${PADM_CORE_BINARY_INSTALL[migrationBackup]}
    if singBoxConfigInstalled && ! validateSingBoxConfigWithBinary "${newBinary}" "${logFile}"; then
        padmRemoveCleanupPath "${tmpDir}"
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        statusCard "sing-box 配置校验失败" "已取消升级" "排查日志: ${logFile}"
        return 1
    fi

    oldBinary=$(coreSingBoxBinaryPath)
    validateCoreInstallTargetPath "${oldBinary}" "sing-box" || {
        padmRemoveCleanupPath "${tmpDir}"
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        return 1
    }
    cronetPath=$(coreSingBoxCronetPath)
    validateCoreInstallTargetPath "${cronetPath}" "sing-box cronet依赖" || {
        padmRemoveCleanupPath "${tmpDir}"
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        return 1
    }
    if ! padmEnsureSafeDirectory "$(dirname "${oldBinary}")"; then
        padmRemoveCleanupPath "${tmpDir}"
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        errorCard "sing-box 安装目录创建失败"
        return 1
    fi
    if [[ -f "${oldBinary}" ]]; then
        if ! padmCreateTempFileForTarget backupBinary "${oldBinary}" bak ||
            ! backupManagedFileToPath "${oldBinary}" "${backupBinary}" 755; then
            [[ -z "${backupBinary}" ]] || padmRemoveCleanupPath "${backupBinary}" || true
            padmRemoveCleanupPath "${tmpDir}"
            padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
            errorCard "sing-box 旧二进制备份失败"
            return 1
        fi
    fi
    if [[ -f "${cronetPath}" ]]; then
        if ! padmCreateTempFileForTarget cronetBackup "${cronetPath}" bak ||
            ! backupManagedFileToPath "${cronetPath}" "${cronetBackup}" 644; then
            [[ -z "${cronetBackup}" ]] || padmRemoveCleanupPath "${cronetBackup}" || true
            padmRemoveCleanupPath "${tmpDir}"
            [[ -n "${backupBinary}" ]] && padmRemoveCleanupPath "${backupBinary}" || true
            padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
            errorCard "sing-box 旧 cronet 依赖备份失败"
            return 1
        fi
    fi
    PADM_CORE_BINARY_INSTALL[binary]=${oldBinary}
    PADM_CORE_BINARY_INSTALL[binaryBackup]=${backupBinary}
    PADM_CORE_BINARY_INSTALL[cronet]=${cronetPath}
    PADM_CORE_BINARY_INSTALL[cronetBackup]=${cronetBackup}
    PADM_CORE_BINARY_INSTALL[action]=handleSingBox
    PADM_CORE_BINARY_INSTALL[running]=singBoxRunning
    PADM_CORE_BINARY_INSTALL[wasRunning]=false
    if singBoxRunning; then PADM_CORE_BINARY_INSTALL[wasRunning]=true; fi
    if ! runCoreServiceActionAllowFailure handleSingBox stop; then
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "sing-box 更新失败" "sing-box 服务停止失败，已取消替换" "排查日志: ${logFile}"
        return 1
    fi
    PADM_CORE_BINARY_INSTALL[prepared]=true
    if ! commitStagedCoreInstallFile "${newBinary}" "${oldBinary}" 755 ||
        ! commitStagedCoreInstallFile "${extractedDir}/libcronet.so" "${cronetPath}" 644; then
        padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
        padmRemoveCleanupPath "${tmpDir}"
        statusCard "sing-box 更新失败" "安装文件提交失败" "排查日志: ${logFile}"
        return 1
    fi
    runCoreServiceActionAllowFailure handleSingBox start || true
    if singBoxInstalled && singBoxRunning; then
        if (
            # Statistics recovery must not restart the Xray primary core.
            reloadCore() { runServiceAction sing-box restart; }
            ensureSingBoxTrafficStatsConfig
        ); then
            PADM_CORE_BINARY_INSTALL[active]=false
            successCard "sing-box更新成功"
            padmRemoveCleanupPath "${tmpDir}"
            [[ -n "${backupBinary}" ]] && padmRemoveCleanupPath "${backupBinary}" || true
            [[ -n "${cronetBackup}" ]] && padmRemoveCleanupPath "${cronetBackup}" || true
            [[ -n "${migrationBackupDir}" ]] && padmRemoveCleanupPath "${migrationBackupDir}"
            return 0
        fi
    fi
    padmRunRollback rollbackDownloadedCoreBinaryInstallOnExit || true
    padmRemoveCleanupPath "${tmpDir}"
    statusCard "sing-box 更新失败" "核心未能启动或统计配置恢复失败" "排查日志: ${logFile}"
    return 1
}

confirmCoreUpgrade() {
    local core=$1
    local version=$2
    local channel=$3
    local confirmVar currentVersion currentTag repo metadata currentChannel=类型未知
    if [[ "${core}" == "sing-box" ]]; then
        repo=SagerNet/sing-box
        currentVersion=$(getSingBoxCurrentVersion) || currentVersion=
    else
        repo=XTLS/Xray-core
        currentVersion=$(coreXrayCurrentVersion) || currentVersion=
    fi
    if [[ -n "${currentVersion}" && "${currentVersion}" != 未安装 ]]; then
        currentTag="${currentVersion}"
        if [[ "${core}" == sing-box && "${currentVersion}" == *-padm.* ]]; then
            repo=neil1123-vip/padm
            currentTag="sing-box-${currentVersion}"
        fi
        if [[ "${currentVersion}" =~ ^[A-Za-z0-9._+-]{1,128}$ ]] &&
            padmCaptureCancelableCommand metadata fetchUrlToStdout "https://api.github.com/repos/${repo}/releases/tags/${currentTag}" 1 10; then
            currentChannel=$(jq -ser --arg tag "${currentTag}" '
                select(length == 1) | .[0] |
                select(type == "object" and .tag_name == $tag and .draft == false) |
                if .prerelease == true then "预发布版"
                elif .prerelease == false then "正式版" else empty end
            ' <<<"${metadata}" 2>/dev/null) || currentChannel=类型未知
        fi
        currentVersion="${currentChannel} ${currentVersion}"
    fi
    autoRead core_upgrade_confirm "${core} 将 ${currentVersion:-未知} 切换到 ${channel} ${version}，是否继续？[y/n]:" confirmVar || return 1
    [[ "${confirmVar}" == "y" ]]
}

upgradeCore() {
    local core=$1
    local repo=$2
    local auditName=$3
    local compatibilityFn=$4
    local installFn=$5
    shift 5
    local prerelease=${1:-false}
    local version=${2:-}
    local preparedDir=${3:-}
    local channel="正式版"
    [[ "${prerelease}" == "true" ]] && channel="预发布版"
    [[ -n "${version}" ]] || padmCaptureCancelableCommand version coreLatestReleaseTag "${repo}" "${prerelease}" || version=
    if [[ -z "${version}" || "${version}" == "null" ]]; then
        errorCard "无法获取 ${core} 目标版本"
        return 1
    fi
    if [[ "${prerelease}" == "true" ]]; then
        if ! "${compatibilityFn}" "${version}" "$(coreTmpFilePath "padm-core-${auditName}-prerelease-audit.log")" preparedDir "${preparedDir}"; then
            [[ -z "${preparedDir}" ]] || padmRemoveCleanupPath "${preparedDir}"
            return 1
        fi
    fi
    if ! confirmCoreUpgrade "${core}" "${version}" "${channel}"; then
        [[ -n "${preparedDir}" ]] && padmRemoveCleanupPath "${preparedDir}"
        coreCancelledStatusCard "未更新 ${core}"
        return 0
    fi
    "${installFn}" "${version}" "${preparedDir}"
}

upgradeXrayCore() {
    upgradeCore "Xray-core" XTLS/Xray-core xray checkXrayPrereleaseCompatibility installDownloadedXrayBinary "$@"
}

upgradeSingBoxCore() {
    local prerelease=${1:-false} version=${2:-} candidateDir
    [[ -n "${version}" ]] || padmCaptureCancelableCommand version coreUpstreamReleaseTags SagerNet/sing-box "${prerelease}" 1 || version=
    [[ -n "${version}" ]] || { errorCard "无法获取 sing-box 目标版本"; return 1; }
    version=$(singBoxBuildVersion "${version}") || return 1
    padmCreateTempPath candidateDir -d "$(coreTmpFilePath padm-sing-box-upgrade.XXXXXX)" || return 1
    if ! prepareSingBoxUpgradeBinary "${version}" "${candidateDir}"; then
        padmRemoveCleanupPath "${candidateDir}"
        return 1
    fi
    upgradeCore "sing-box" SagerNet/sing-box sing-box checkSingBoxPrereleaseCompatibility installDownloadedSingBoxBinary \
        "${prerelease}" "${version}" "${candidateDir}"
}

selectCoreVersion() {
    local repo=$1
    local title=$2
    local resultVar=$3
    local prereleaseResultVar=$4
    local selection selectedVersion selectedPrerelease versions
    printf -v "${resultVar}" '%s' ""
    printf -v "${prereleaseResultVar}" '%s' false
    local listFn=coreReleaseTags
    [[ "${repo}" != SagerNet/sing-box ]] || listFn=coreUpstreamReleaseTags
    if ! padmCaptureCancelableCommand versions "${listFn}" "${repo}" all 20 || [[ -z "${versions}" ]]; then
        errorCard "获取版本列表失败，请稍后重试"
        return 2
    fi
    echoContent title "\n┌─ ${title} 选择版本 ─────────────────────────────────"
    menuLine "回车使用最新正式版，输入编号可升级或回退"
    awk -F'|' '{printf "│ %d. %s [%s]\n", NR, $1, $2 == "true" ? "预发布版" : "正式版"}' <<<"${versions}"
    menuReturnItem 0 "返回"
    menuClose
    menuReadChoice core_upgrade_version "请选择版本编号 [回车最新正式版/0 返回]:" selection true || return 3
    case "${selection}" in
    "") return 0 ;;
    0) return 3 ;;
    *)
        [[ "${selection}" =~ ^[1-9][0-9]{0,2}$ ]] || return 1
        IFS='|' read -r selectedVersion selectedPrerelease <<<"$(awk -v selected="${selection}" 'NR==selected {print $0}' <<<"${versions}")"
        [[ -n "${selectedVersion}" && ("${selectedPrerelease}" == true || "${selectedPrerelease}" == false) ]] || return 1
        ;;
    esac
    printf -v "${resultVar}" '%s' "${selectedVersion}"
    printf -v "${prereleaseResultVar}" '%s' "${selectedPrerelease}"
}

updateGeoSite() {
    local targetDir newVersion reloadPending pendingTmp
    targetDir=$(coreXrayInstallDir)
    reloadPending=$(padmManagedFilePath "${targetDir}" geo.reload.pending) || return 1
    if ! ensureXrayGeoFiles "${targetDir}" force; then
        if [[ -f "${reloadPending}" ]] && runServiceAction xray restart; then
            removeManagedFileIfPresent "${reloadPending}" || return 1
            statusCard "Geo 数据" "更新失败，已恢复上次更新后的 Xray 服务"
        fi
        return 1
    fi

    newVersion=$(xrayGeoDisplayVersion "${targetDir}")
    if [[ -f "${reloadPending}" ]] || xrayRunning; then
        padmCreateTempFileForTarget pendingTmp "${reloadPending}" geo || return 1
        commitGeneratedFile "${pendingTmp}" "${reloadPending}" 644 || { padmRemoveCleanupPath "${pendingTmp}"; return 1; }
        if ! runServiceAction xray restart; then
            statusCard "Geo 数据" "Geo 数据已更新，但 Xray 重载失败，请检查核心服务日志"
            return 1
        fi
        removeManagedFileIfPresent "${reloadPending}" || return 1
        statusCard "Geo 数据" "更新完毕" "当前版本：${newVersion}"
    else
        statusCard "Geo 数据" "文件已更新" "Xray 当前未运行，启动后生效；当前版本：${newVersion}"
    fi
}

# 验证整个服务是否可用
checkGFWStatue() {
    local serviceCheckAttempts=${PADM_CHECK_GFW_SERVICE_ATTEMPTS:-30}
    local serviceCheckInterval=${PADM_CHECK_GFW_SERVICE_INTERVAL:-0.2}
    local checkFunction
    case "$2" in
    xray) checkFunction=xrayRunning ;;
    sing-box) checkFunction=singBoxRunning ;;
    *) errorCard "安装目标核心不合法"; return 1 ;;
    esac
    progressCard "$1" "验证服务启动状态"
    if waitForServiceState "${checkFunction}" running "${serviceCheckAttempts}" "${serviceCheckInterval}"; then
        successCard "服务启动成功"
    else
        errorCard "服务启动失败，请检查终端是否有日志打印"
        return 1
    fi
}


coreServicePathArgument() {
    local path=$1
    if ! padmIsSafeAbsolutePath "${path}" || [[ ! "${path}" =~ ^/[a-zA-Z0-9_./\ -]+$ ]]; then
        errorCard "服务路径无效" "路径必须为绝对路径，且仅包含字母、数字、空格或 _ . / -"
        return 1
    fi
    printf '"%s"' "${path}"
}

# 安装alpine开机启动
installAlpineStartup() {
    local serviceName=$1
    local tmpFile
    padmCreateTempPath tmpFile "$(coreTmpFilePath "padm-${serviceName}.init.XXXXXX")" || return 1

    if [[ "${serviceName}" == "sing-box" ]]; then
        local singBoxBinary singBoxConfig
        singBoxBinary=$(coreServicePathArgument "$(coreSingBoxBinaryPath)") || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
        singBoxConfig=$(coreServicePathArgument "$(singBoxMergedConfigFile)") || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
        cat <<EOF >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
#!/sbin/openrc-run

description="sing-box service"
command=${singBoxBinary}
command_args='run -c ${singBoxConfig}'
command_background=true
pidfile="/var/run/sing-box.pid"
EOF
    elif [[ "${serviceName}" == "xray" ]]; then
        local xrayBinary xrayConfigDir
        xrayBinary=$(coreServicePathArgument "$(coreXrayBinaryPath)") || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
        xrayConfigDir=$(coreServicePathArgument "$(coreXrayConfigDir)") || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
        cat <<EOF >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
#!/sbin/openrc-run

description="xray service"
command=${xrayBinary}
command_args='run -confdir ${xrayConfigDir}'
command_background=true
pidfile="/var/run/xray.pid"
EOF
    else
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi

    local serviceFile="/etc/init.d/${serviceName}"
    if [[ "${serviceName}" == "sing-box" ]]; then
        serviceFile=${PADM_SINGBOX_OPENRC_SERVICE_FILE:-${serviceFile}}
    elif [[ "${serviceName}" == "xray" ]]; then
        serviceFile=${PADM_XRAY_OPENRC_SERVICE_FILE:-${serviceFile}}
    fi
    commitGeneratedFile "${tmpFile}" "${serviceFile}" 755 || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

coreStartupServiceEnabled() {
    local serviceName=$1
    if [[ "${release:-}" == "alpine" ]]; then
        command -v rc-update >/dev/null 2>&1 || return 1
        rc-update show default 2>/dev/null | awk '{print $1}' | grep -qx "${serviceName}"
    else
        command -v systemctl >/dev/null 2>&1 || return 1
        systemctl is-enabled --quiet "${serviceName}.service" >/dev/null 2>&1
    fi
}

coreSetStartupServiceEnabled() {
    local serviceName=$1 serviceEnabled=$2
    if [[ "${release:-}" == "alpine" ]]; then
        if command -v rc-update >/dev/null 2>&1; then
            if [[ "${serviceEnabled}" == true ]]; then
                rc-update add "${serviceName}" default >/dev/null 2>&1
            elif coreStartupServiceEnabled "${serviceName}"; then
                rc-update del "${serviceName}" default >/dev/null 2>&1
            fi
        else
            [[ "${serviceEnabled}" != true ]]
        fi
    elif [[ "${serviceEnabled}" == true ]]; then
        systemctl enable "${serviceName}.service" >/dev/null 2>&1
    elif coreStartupServiceEnabled "${serviceName}"; then
        systemctl disable "${serviceName}.service" >/dev/null 2>&1
    fi
}

coreStartupServiceBackupCreate() {
    local resultVar=$1 serviceFile=$2 serviceMode= backupDir=
    if [[ -f "${serviceFile}" ]]; then
        serviceMode=$(stat -Lc %a -- "${serviceFile}") || return 1
        [[ "${serviceMode}" =~ ^[0-7]{1,4}$ ]] || return 1
    fi
    checkLogBackupCreate backupDir "${serviceFile}" || return 1
    # 通用配置备份固定为 644，启动脚本另存原权限。
    if [[ -n "${serviceMode}" ]] &&
        ! printf '%s\t%s\n' "${serviceMode}" "${serviceFile}" >"${backupDir}/service.mode"; then
        padmRemoveCleanupPath "${backupDir}"
        return 1
    fi
    printf -v "${resultVar}" '%s' "${backupDir}"
}

restoreCoreStartupServiceInstall() {
    local backupDir=$1
    local serviceName=$2
    local serviceWasEnabled=$3
    local rollbackFailed=false serviceMode= serviceFile=

    if [[ -e "${backupDir}/service.mode" || -L "${backupDir}/service.mode" ]]; then
        if [[ ! -f "${backupDir}/service.mode" || -L "${backupDir}/service.mode" ]] ||
            ! IFS=$'\t' read -r serviceMode serviceFile <"${backupDir}/service.mode" ||
            [[ ! "${serviceMode}" =~ ^[0-7]{1,4}$ ]] ||
            ! padmIsSafeAbsolutePath "${serviceFile}"; then
            padmForgetCleanupPath "${backupDir}"
            return 1
        fi
    fi

    if ! checkLogBackupRestore "${backupDir}"; then
        padmForgetCleanupPath "${backupDir}"
        return 1
    fi
    if [[ -n "${serviceMode}" ]] && ! chmod "${serviceMode}" -- "${serviceFile}"; then
        padmForgetCleanupPath "${backupDir}"
        return 1
    fi
    if [[ "${release:-}" != "alpine" ]]; then
        systemctl daemon-reload >/dev/null 2>&1 || rollbackFailed=true
    fi
    coreSetStartupServiceEnabled "${serviceName}" "${serviceWasEnabled}" || rollbackFailed=true
    if [[ "${rollbackFailed}" == "true" ]]; then
        padmForgetCleanupPath "${backupDir}"
        return 1
    fi
    padmRemoveCleanupPath "${backupDir}"
}

failCoreStartupServiceInstall() {
    local backupDir=$1
    local reason=$4
    # 外层事务先停止新核心，再统一恢复模板和运行状态。
    if [[ "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == true ]]; then
        errorCard "${reason}"
        return 1
    fi
    if padmRunRollback rollbackCoreStartupServiceInstallOnExit; then
        errorCard "${reason}，已恢复安装前服务状态"
    else
        errorCard "${reason}，且安装前服务状态恢复失败" "请手动检查备份目录: ${backupDir}"
    fi
    return 1
}

rollbackCoreStartupServiceInstallOnExit() {
    [[ "${PADM_CORE_SERVICE_INSTALL_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_CORE_SERVICE_INSTALL_ROLLBACK[active]=false
    if ! restoreCoreStartupServiceInstall "${PADM_CORE_SERVICE_INSTALL_ROLLBACK[backupDir]}" \
        "${PADM_CORE_SERVICE_INSTALL_ROLLBACK[name]}" "${PADM_CORE_SERVICE_INSTALL_ROLLBACK[enabled]}"; then
        errorCard "安装前服务状态恢复失败" "备份目录: ${PADM_CORE_SERVICE_INSTALL_ROLLBACK[backupDir]}"
        return 1
    fi
}

registerCoreStartupServiceInstallRollback() {
    [[ -n "$1" ]] || return 0
    if [[ "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == true ]]; then
        coreInstallServiceBackupFinalize "$@"
    else
        PADM_CORE_SERVICE_INSTALL_ROLLBACK=([active]=true [backupDir]="$1" [name]="$2" [enabled]="$3")
        padmRegisterExitRollback rollbackCoreStartupServiceInstallOnExit
    fi
}

coreInstallServiceBackupFinalize() {
    local backupDir=$1
    local serviceName=$2
    local serviceWasEnabled=$3
    [[ -n "${backupDir}" ]] || return 0
    if [[ "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == "true" ]]; then
        PADM_CORE_INSTALL_SERVICE_BACKUP_DIR=${backupDir} PADM_CORE_INSTALL_SERVICE_NAME=${serviceName} \
            PADM_CORE_INSTALL_SERVICE_WAS_ENABLED=${serviceWasEnabled}
    else
        padmRemoveCleanupPath "${backupDir}"
    fi
}


# sing-box开机自启
installSingBoxService() {
    progressCard "$1" "配置 sing-box 开机自启"
    local binaryArg configArg execStart
    binaryArg=$(coreServicePathArgument "$(coreSingBoxBinaryPath)") || return 1
    configArg=$(coreServicePathArgument "$(singBoxMergedConfigFile)") || return 1
    execStart="${binaryArg} run -c ${configArg}"
    local serviceFile=
    local serviceBackupDir=
    local serviceWasEnabled=false
    local -A PADM_CORE_SERVICE_INSTALL_ROLLBACK=([active]=false)
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")

    if [[ "${release}" != "alpine" ]] && padmCommandExists systemctl; then
        serviceFile=${PADM_SINGBOX_SYSTEMD_SERVICE_FILE:-/etc/systemd/system/sing-box.service}
        local tmpFile
        padmCreateTempPath tmpFile "$(coreTmpFilePath padm-sing-box.service.XXXXXX)" || return 1
        cat <<EOF >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
[Unit]
Description=Sing-Box Service
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target

[Service]
User=root
WorkingDirectory=/root
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
ExecStart=${execStart}
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10
LimitNPROC=infinity
LimitNOFILE=infinity

[Install]
WantedBy=multi-user.target
EOF
        coreStartupServiceEnabled sing-box && serviceWasEnabled=true
        coreStartupServiceBackupCreate serviceBackupDir "${serviceFile}" || { padmRemoveCleanupPath "${tmpFile}"; errorCard "sing-box systemd 模板备份失败"; return 1; }
        registerCoreStartupServiceInstallRollback "${serviceBackupDir}" sing-box "${serviceWasEnabled}" || return 1
        if ! commitGeneratedFile "${tmpFile}" "${serviceFile}" 644; then
            padmRemoveCleanupPath "${tmpFile}"
            failCoreStartupServiceInstall "${serviceBackupDir}" sing-box "${serviceWasEnabled}" "sing-box systemd 模板提交失败"
            return 1
        fi
        if ! bootStartup "sing-box.service"; then
            failCoreStartupServiceInstall "${serviceBackupDir}" sing-box "${serviceWasEnabled}" "sing-box 开机自启配置失败"
            return 1
        fi
    elif [[ "${release}" == "alpine" ]]; then
        serviceFile=${PADM_SINGBOX_OPENRC_SERVICE_FILE:-/etc/init.d/sing-box}
        coreStartupServiceEnabled sing-box && serviceWasEnabled=true
        coreStartupServiceBackupCreate serviceBackupDir "${serviceFile}" || { errorCard "sing-box OpenRC 模板备份失败"; return 1; }
        registerCoreStartupServiceInstallRollback "${serviceBackupDir}" sing-box "${serviceWasEnabled}" || return 1
        if ! installAlpineStartup "sing-box"; then
            failCoreStartupServiceInstall "${serviceBackupDir}" sing-box "${serviceWasEnabled}" "sing-box OpenRC 模板提交失败"
            return 1
        fi
        if ! bootStartup "sing-box"; then
            failCoreStartupServiceInstall "${serviceBackupDir}" sing-box "${serviceWasEnabled}" "sing-box 开机自启配置失败"
            return 1
        fi
    else
        errorCard "sing-box 开机自启配置失败：缺少可用的服务管理器"
        return 1
    fi

    PADM_CORE_SERVICE_INSTALL_ROLLBACK[active]=false
    coreInstallServiceBackupFinalize "${serviceBackupDir}" sing-box "${serviceWasEnabled}" || return 1
    successCard "配置sing-box开机启动完毕"
}


# Xray-core 开机自启
installXrayService() {
    progressCard "$1" "配置 Xray 开机自启"
    local binaryArg configArg execStart
    binaryArg=$(coreServicePathArgument "$(coreXrayBinaryPath)") || return 1
    configArg=$(coreServicePathArgument "$(coreXrayConfigDir)") || return 1
    execStart="${binaryArg} run -confdir ${configArg}"
    local serviceFile=
    local serviceBackupDir=
    local serviceWasEnabled=false
    local -A PADM_CORE_SERVICE_INSTALL_ROLLBACK=([active]=false)
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    if [[ "${release}" != "alpine" ]] && padmCommandExists systemctl; then
        serviceFile=${PADM_XRAY_SYSTEMD_SERVICE_FILE:-/etc/systemd/system/xray.service}
        local tmpFile
        padmCreateTempPath tmpFile "$(coreTmpFilePath padm-xray.service.XXXXXX)" || return 1
        cat <<EOF >"${tmpFile}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
[Unit]
Description=Xray Service
Documentation=https://github.com/xtls
After=network.target nss-lookup.target
[Service]
User=root
ExecStart=${execStart}
Restart=on-failure
RestartPreventExitStatus=23
LimitNPROC=infinity
LimitNOFILE=infinity
[Install]
WantedBy=multi-user.target
EOF
        coreStartupServiceEnabled xray && serviceWasEnabled=true
        coreStartupServiceBackupCreate serviceBackupDir "${serviceFile}" || { padmRemoveCleanupPath "${tmpFile}"; errorCard "Xray systemd 模板备份失败"; return 1; }
        registerCoreStartupServiceInstallRollback "${serviceBackupDir}" xray "${serviceWasEnabled}" || return 1
        if ! commitGeneratedFile "${tmpFile}" "${serviceFile}" 644; then
            padmRemoveCleanupPath "${tmpFile}"
            failCoreStartupServiceInstall "${serviceBackupDir}" xray "${serviceWasEnabled}" "Xray systemd 模板提交失败"
            return 1
        fi
        if ! bootStartup "xray.service"; then
            failCoreStartupServiceInstall "${serviceBackupDir}" xray "${serviceWasEnabled}" "Xray 开机自启配置失败"
            return 1
        fi
    elif [[ "${release}" == "alpine" ]]; then
        serviceFile=${PADM_XRAY_OPENRC_SERVICE_FILE:-/etc/init.d/xray}
        coreStartupServiceEnabled xray && serviceWasEnabled=true
        coreStartupServiceBackupCreate serviceBackupDir "${serviceFile}" || { errorCard "Xray OpenRC 模板备份失败"; return 1; }
        registerCoreStartupServiceInstallRollback "${serviceBackupDir}" xray "${serviceWasEnabled}" || return 1
        if ! installAlpineStartup "xray"; then
            failCoreStartupServiceInstall "${serviceBackupDir}" xray "${serviceWasEnabled}" "Xray OpenRC 模板提交失败"
            return 1
        fi
        if ! bootStartup "xray"; then
            failCoreStartupServiceInstall "${serviceBackupDir}" xray "${serviceWasEnabled}" "Xray 开机自启配置失败"
            return 1
        fi
    else
        errorCard "Xray 开机自启配置失败：缺少可用的服务管理器"
        return 1
    fi
    PADM_CORE_SERVICE_INSTALL_ROLLBACK[active]=false
    coreInstallServiceBackupFinalize "${serviceBackupDir}" xray "${serviceWasEnabled}" || return 1
    successCard "配置Xray开机自启成功"
}


# 读取 Xray 用户数据并初始化
CORE_CLIENT_NAME_SUFFIXES=(
    'VLESS_TCP/TLS_Vision'
    'VLESS_WS'
    'VLESS_Reality_XHTTP'
    'VLESS_XHTTP_TLS'
    'Trojan_gRPC'
    'VMess_WS'
    'trojan_tcp'
    'Trojan_TCP'
    'vless_grpc'
    'singbox_hysteria2'
    'vless_reality_vision'
    'vless_reality_grpc'
    'VLESS_Reality_Vision'
    'VLESS_Reality_gPRC'
    'singbox_tuic'
    'singbox_naive'
    'VMess_HTTPUpgrade'
    'Trojan_TCP_direct'
    'shadowsocks'
    'anytls'
)

clientNameSuffixRegex() {
    local IFS='|'
    printf '%s\n' "${CORE_CLIENT_NAME_SUFFIXES[*]}"
}

stripClientNameSuffix() {
    local label=$1
    local suffix
    for suffix in "${CORE_CLIENT_NAME_SUFFIXES[@]}"; do
        suffix="-${suffix}"
        if [[ "${label}" == *"${suffix}" ]]; then
            printf '%s' "${label%"${suffix}"}"
            return 0
        fi
    done
    printf '%s' "${label}"
}

appendJsonObject() {
    local json=$1
    local objectFilter=$2
    shift 2
    jq -c "$@" ". + [${objectFilter}]" <<<"${json}"
}

appendSelectedCoreClient() {
    local -n usersRef=$1
    local selection=$2 protocol=$3 objectFilter=$4
    shift 4
    protocolSelectionIncludes "${selection}" "${protocol}" || return 0
    usersRef=$(appendJsonObject "${usersRef}" "${objectFilter}" "$@")
}

shadowsocks2022KeyFromSeed() {
    local seed=$1
    local hex escaped

    hex=$(printf '%s' "${seed}" | sha256sum | awk '{print substr($1, 1, 32)}') || return 1
    escaped=$(printf '%s' "${hex}" | sed 's/../\\x&/g') || return 1
    printf '%b' "${escaped}" | base64 | tr -d '\n'
}

initXrayClients() {
    local type=",$1,"
    local newUUID=${2:-}
    local newEmail=${3:-}
    local clientRows user uuid email
    jq -e 'type == "array"' <<<"${currentClients}" >/dev/null 2>&1 || return 1
    if [[ -n "${newUUID}" ]]; then
        currentClients=$(appendJsonObject "${currentClients}" '{id:$uuid,flow:"xtls-rprx-vision",email:$email}' --arg uuid "${newUUID}" --arg email "${newEmail}-VLESS_TCP/TLS_Vision") || return 1
    fi
    local users=
    users=[]
    clientRows=$(jq -c '.[]' <<<"${currentClients}") || return 1
    while IFS= read -r user; do
        [[ -n "${user}" ]] || continue
        uuid=$(jq -r '.id // .uuid // .password // empty' <<<"${user}") || return 1
        email=$(jq -r '.email // .name // .username // empty' <<<"${user}") || return 1
        [[ -n "${uuid}" && -n "${email}" ]] || return 1
        email=$(stripClientNameSuffix "${email}") || return 1
        appendSelectedCoreClient users "${type}" 27 '{id:$uuid,flow:"xtls-rprx-vision",email:$email}' --arg uuid "${uuid}" --arg email "${email}-VLESS_TCP/TLS_Vision" || return 1

        # VLESS WS
        appendSelectedCoreClient users "${type}" 21 '{id:$uuid,email:$email}' --arg uuid "${uuid}" --arg email "${email}-VLESS_WS" || return 1
        # VLESS XHTTP
        appendSelectedCoreClient users "${type}" 2 '{id:$uuid,email:$email}' --arg uuid "${uuid}" --arg email "${email}-VLESS_Reality_XHTTP" || return 1
        appendSelectedCoreClient users "${type}" 32 '{id:$uuid,email:$email}' --arg uuid "${uuid}" --arg email "${email}-VLESS_XHTTP_TLS" || return 1
        # Trojan gRPC
        appendSelectedCoreClient users "${type}" 25 '{password:$password,email:$email}' --arg password "${uuid}" --arg email "${email}-Trojan_gRPC" || return 1
        # VMess WS
        appendSelectedCoreClient users "${type}" 22 '{id:$uuid,email:$email,alterId:0}' --arg uuid "${uuid}" --arg email "${email}-VMess_WS" || return 1
        # VMess HTTPUpgrade
        appendSelectedCoreClient users "${type}" 23 '{id:$uuid,email:$email,alterId:0}' --arg uuid "${uuid}" --arg email "${email}-VMess_HTTPUpgrade" || return 1

        # Trojan TCP
        appendSelectedCoreClient users "${type}" 28 '{password:$password,email:$email}' --arg password "${uuid}" --arg email "${email}-Trojan_TCP_direct" || return 1

        appendSelectedCoreClient users "${type}" 29 '{password:$password,email:$email}' --arg password "${uuid}" --arg email "${email}-trojan_tcp" || return 1

        # VLESS gRPC
        appendSelectedCoreClient users "${type}" 24 '{id:$uuid,email:$email}' --arg uuid "${uuid}" --arg email "${email}-vless_grpc" || return 1

        # VLESS Reality Vision
        appendSelectedCoreClient users "${type}" 1 '{id:$uuid,email:$email,flow:"xtls-rprx-vision"}' --arg uuid "${uuid}" --arg email "${email}-vless_reality_vision" || return 1

        # VLESS Reality gRPC
        appendSelectedCoreClient users "${type}" 26 '{id:$uuid,email:$email}' --arg uuid "${uuid}" --arg email "${email}-vless_reality_grpc" || return 1
    done <<<"${clientRows}"
    printf '%s\n' "${users}"
}

# 读取 sing-box 用户数据并初始化
initSingBoxClients() {
    local type=",$1,"
    local newUUID=${2:-}
    local newName=${3:-}
    local clientRows user uuid name password

    jq -e 'type == "array"' <<<"${currentClients}" >/dev/null 2>&1 || return 1
    if [[ -n "${newUUID}" ]]; then
        currentClients=$(appendJsonObject "${currentClients}" '{uuid:$uuid,flow:"xtls-rprx-vision",name:$name}' --arg uuid "${newUUID}" --arg name "${newName}-VLESS_TCP/TLS_Vision") || return 1
    fi
    local users=
    users=[]
    clientRows=$(jq -c '.[]' <<<"${currentClients}") || return 1
    while IFS= read -r user; do
        [[ -n "${user}" ]] || continue
        uuid=$(jq -r '.uuid // .id // .password // empty' <<<"${user}") || return 1
        name=$(jq -r '.name // .email // .username // empty' <<<"${user}") || return 1
        [[ -n "${uuid}" && -n "${name}" ]] || return 1
        name=$(stripClientNameSuffix "${name}") || return 1
        # VLESS Vision
        appendSelectedCoreClient users "${type}" 27 '{uuid:$uuid,flow:"xtls-rprx-vision",name:$name}' --arg uuid "${uuid}" --arg name "${name}-VLESS_TCP/TLS_Vision" || return 1
        # VLESS WS
        appendSelectedCoreClient users "${type}" 21 '{uuid:$uuid,name:$name}' --arg uuid "${uuid}" --arg name "${name}-VLESS_WS" || return 1
        # VMess WS
        appendSelectedCoreClient users "${type}" 22 '{uuid:$uuid,name:$name,alterId:0}' --arg uuid "${uuid}" --arg name "${name}-VMess_WS" || return 1

        # Trojan TCP
        appendSelectedCoreClient users "${type}" 28 '{password:$password,name:$name}' --arg password "${uuid}" --arg name "${name}-Trojan_TCP" || return 1

        # Shadowsocks
        if protocolSelectionIncludes "${type}" 30; then
            local ssPassword
            ssPassword=$(shadowsocks2022KeyFromSeed "user:${uuid}") || return 1
            users=$(appendJsonObject "${users}" '{password:$password,name:$name}' --arg password "${ssPassword}" --arg name "${name}-shadowsocks") || return 1
        fi

        # VLESS Reality Vision
        appendSelectedCoreClient users "${type}" 1 '{uuid:$uuid,flow:"xtls-rprx-vision",name:$name}' --arg uuid "${uuid}" --arg name "${name}-VLESS_Reality_Vision" || return 1
        # VLESS Reality gRPC
        appendSelectedCoreClient users "${type}" 26 '{uuid:$uuid,name:$name}' --arg uuid "${uuid}" --arg name "${name}-VLESS_Reality_gPRC" || return 1

        # Hysteria2
        appendSelectedCoreClient users "${type}" 3 '{password:$password,name:$name}' --arg password "${uuid}" --arg name "${name}-singbox_hysteria2" || return 1

        # TUIC
        if protocolSelectionIncludes "${type}" 31; then
            password=$(jq -r '.password // .uuid // .id // empty' <<<"${user}") || return 1
            users=$(appendJsonObject "${users}" '{uuid:$uuid,password:$password,name:$name}' --arg uuid "${uuid}" --arg password "${password}" --arg name "${name}-singbox_tuic") || return 1
        fi

        # Naive
        appendSelectedCoreClient users "${type}" 5 '{password:$password,username:$username}' --arg password "${uuid}" --arg username "${name}-singbox_naive" || return 1
        # VMess HTTPUpgrade
        appendSelectedCoreClient users "${type}" 23 '{uuid:$uuid,name:$name,alterId:0}' --arg uuid "${uuid}" --arg name "${name}-VMess_HTTPUpgrade" || return 1
        # AnyTLS
        appendSelectedCoreClient users "${type}" 4 '{password:$password,name:$name}' --arg password "${uuid}" --arg name "${name}-anytls" || return 1

        appendSelectedCoreClient users "${type}" 201 '{username:$username,password:$password}' --arg username "${uuid}" --arg password "${uuid}" || return 1

    done <<<"${clientRows}"
    printf '%s\n' "${users}"
}


# Reality 严格域名模式仅支持单选 Vision。
configureRealityDomainMode() {
    local selection=$1
    local preselectedMode=${2:-}
    local strictRequested=false
    local realityOnlyInstallType=
    realityOnlyWithDomain=

    if [[ "${preselectedMode}" == "domain" || "$(normalizeYesNo "${AUTO_REALITY_DOMAIN:-}")" == "y" ]]; then
        strictRequested=true
    fi
    if [[ "${strictRequested}" == "true" ]] && ! protocolSelectionSupportsStrictRealityDomain "${selection}"; then
        errorCard "严格域名 Reality 仅支持单选 Reality Vision 协议 1"
        return 1
    fi
    protocolSelectionSupportsStrictRealityDomain "${selection}" || return 0

    if [[ "${strictRequested}" != "true" ]]; then
        echoContent title "\n┌─ Reality 安装方式 ─────────────────────────────────"
        menuItem 1 "普通 Reality" "使用服务器 IP、上次的入口或 --entry-host"
        menuItem 2 "严格域名 Reality" "使用解析到本机的自有域名"
        menuLine "entry 是客户端连接地址，target 和 SNI 用于 REALITY 握手"
        menuReturnItem 0 "返回"
        menuClose
        while true; do
            menuReadChoice reality_domain "请选择[默认1]:" realityOnlyInstallType true || return 1
            case "${realityOnlyInstallType:-1}" in
            1) break ;;
            2)
                strictRequested=true
                break
                ;;
            0) return 1 ;;
            esac
            coreSelectionErrorCard "选择错误"
            [[ -z "${AUTO_INSTALL:-}" ]] || return 1
        done
    fi
    if [[ "${strictRequested}" == "true" ]]; then
        realityOnlyWithDomain=true
        statusCard "Reality 安装方式" "严格域名模式：entry 使用自有域名，target/SNI 仍是外部伪装目标"
    fi
}

# 安装输入在事务外确认，取消时不备份或恢复服务。
prepareCoreInstallInputs() {
    local core=$1 nextPath hysteria2Host
    if protocolSelectionHasAny "${selectCustomInstallType:-}" 32; then
        if [[ -n "${btDomain:-}" ]]; then
            errorCard "VLESS XHTTP TLS 需要 PADM 管理 Nginx 的 HTTPS 入口"
            return 1
        fi
        realityStreamValidateState || return 1
        if realityStreamSplitEnabled; then
            errorCard "请先关闭原生 Reality 443 共存，再安装 VLESS XHTTP TLS"
            return 1
        fi
    fi
    readLastInstallationConfig || return 1
    if [[ -z "${selectCustomInstallType:-}" ]] || protocolSelectionNeedsPath "${selectCustomInstallType}"; then
        if [[ -n "${currentPath:-}" ]] && ! padmIsSafeRoutePathSegment "${currentPath}"; then
            errorCard "path 不合法" "${currentPath}"
            [[ -z "${AUTO_INSTALL:-}" ]] || return 1
            while true; do
                menuReadChoice install_path_repair "请输入新的 path[回车随机，0 返回]:" nextPath true || return 1
                [[ "${nextPath}" != 0 ]] || return 1
                if [[ -z "${nextPath}" ]]; then
                    initRandomPath
                    nextPath=${customPath}
                fi
                padmIsSafeRoutePathSegment "${nextPath}" && break
                errorCard "path 不合法" "${nextPath}"
            done
            currentPath=${nextPath}
        fi
    fi
    if [[ -z "${selectCustomInstallType:-}" ]]; then
        [[ -n "${btDomain:-}" ]] || readInstallTLSDomain domain || return 1
    else
        if protocolSelectionHasAny "${selectCustomInstallType}" 1 2 26; then
            collectEntryProfile || return 1
        fi
        if protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}" &&
            [[ "${core}" == "sing-box" || -z "${btDomain:-}" ]]; then
            readInstallTLSDomain domain || return 1
        fi
    fi
    if [[ "${core}" == sing-box ]] &&
        { [[ -z "${selectCustomInstallType:-}" ]] || protocolSelectionHasAny "${selectCustomInstallType}" 3; }; then
        hysteria2Host=$(collectTLSProfile && printf '%s' "${tlsCertDomain}") || return 1
        if [[ -z "${hysteria2Host}" ]] || command -v dig >/dev/null 2>&1; then
            checkHysteria2InstallDNS "${hysteria2Host}" || return 1
        else
            PADM_INSTALL_HY2_DNS_PENDING=${hysteria2Host}
        fi
    fi
    coreTemplateCollectInitialClients "${core}" false true || return 1
    PADM_INSTALL_CLIENTS_PREPARED=true
    if [[ "${core}" == xray ]]; then
        prepareXrayInstallInputs || return 1
    else
        prepareSingBoxInstallInputs || return 1
    fi
    return 0
}

# 完整和增量安装共用账号输出备份，失败时由外层事务统一恢复。
coreInstallSubscriptionOutputBackupCreate() {
    [[ "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == true ]] || return 0
    local localBase outputBackupDir=
    localBase=$(subscribeLocalBaseDir) || return 1
    padmCreateTmpRootPath outputBackupDir padm-core-install-subscriptions.XXXXXX -d || return 1
    if ! subscriptionSyncBackupPath "${localBase}" "${outputBackupDir}" local; then
        padmRemoveCleanupPath "${outputBackupDir}"
        errorCard "安装账号输出备份失败，已取消生成"
        return 1
    fi
    PADM_CORE_TEMPLATE_ROLLBACK[subscribeLocalBase]=${localBase}
    PADM_CORE_TEMPLATE_ROLLBACK[subscribeOutputBackupDir]=${outputBackupDir}
}

# 先释放旧核心端口，验证目标核心后才清理旧文件。
completeCoreInstall() {
    local core=$1 checkStep=$2 accountStep=$3 oldCore oldHandler cleanupType
    case "${core}" in
    xray) oldCore=sing-box; oldHandler=handleSingBox; cleanupType=singBoxDel ;;
    sing-box) oldCore=xray; oldHandler=handleXray; cleanupType=xrayDel ;;
    *) return 1 ;;
    esac
    coreInstallServiceAction "旧 ${oldCore} 服务停止失败，已取消核心切换" "${oldHandler}" stop || return 1
    if [[ "${PADM_CORE_INSTALL_HAS_XHTTP_FRONT:-false}" == true ]]; then
        # 新核心启动前先释放原来由 Nginx 持有的公网端口。
        coreInstallServiceAction "旧 XHTTP TLS 前端停止失败，已取消入口切换" handleNginx stop || return 1
        if ! protocolSelectionHasAny "${selectCustomInstallType:-}" 32 && isXhttpTlsNginxConfig; then
            removeManagedFileIfPresent "$(nginxConfigFilePath alone.conf)" || return 1
        fi
    fi
    serviceQueueRestart "${core}"
    if [[ "${PADM_CORE_INSTALL_HAS_XHTTP_FRONT:-false}" == true ]] &&
        ! protocolSelectionHasAny "${selectCustomInstallType:-}" 32; then
        serviceQueueRefresh nginx
    elif [[ -z "${selectCustomInstallType:-}" ]]; then
        serviceQueueStart nginx
    elif [[ "${core}" == "sing-box" ]] && nginxRuntimeRequired; then
        serviceQueueRestart nginx
    fi
    serviceQueueApply || return 1
    if protocolSelectionHasAny "${selectCustomInstallType:-}" 32; then
        coreInstallServiceAction "Nginx XHTTP TLS 前端启用失败，已取消安装" runServiceAction nginx restart || return 1
        if [[ "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == true ]] && ! coreStartupServiceEnabled nginx; then
            coreSetStartupServiceEnabled nginx true || {
                errorCard "Nginx 开机自启配置失败，已取消安装"
                return 1
            }
        fi
    fi
    if protocolSelectionHasAny "${selectCustomInstallType:-}" 1 2 26; then
        persistRealityEntryProfile || return 1
    fi
    checkGFWStatue "${checkStep}" "${core}" || return 1
    if [[ "${PADM_CORE_INSTALL_TRANSACTION_ACTIVE:-}" == true &&
        "${PADM_CORE_TEMPLATE_ROLLBACK[oldStartupWasEnabled]:-false}" == true ]]; then
        PADM_CORE_TEMPLATE_ROLLBACK[oldStartupChanged]=true
        coreSetStartupServiceEnabled "${oldCore}" false || {
            errorCard "旧 ${oldCore} 开机自启关闭失败，已取消核心切换"
            return 1
        }
    fi
    cleanUp "${cleanupType}" || return 1
    coreInstallSubscriptionOutputBackupCreate || return 1
    showAccounts "${accountStep}"
}

# 安装 Xray-core
installXrayRealityApply() {
    totalProgress=6
    installTools 1 || return 1

    (installXray 2 false) || return 1
    initXrayConfig custom 3 || return 1
    installXrayService 4 || return 1
    completeCoreInstall xray 5 6
}

installXrayReality() {
    selectCustomInstallType=",1,"
    realityOnlyWithDomain=
    [[ "$(normalizeYesNo "${AUTO_REALITY_DOMAIN:-}")" == "y" ]] && realityOnlyWithDomain=true
    runCoreInstall xray installXrayRealityApply "$@"
}

# 安装 sing-box Reality
installSingBoxRealityApply() {
    totalProgress=6
    installTools 1 || return 1

    installSingBox 2 || return 1
    initSingBoxConfig custom 3 || return 1
    installSingBoxService 4 || return 1
    completeCoreInstall sing-box 5 6
}

installSingBoxReality() {
    selectCustomInstallType=",1,"
    realityOnlyWithDomain=
    [[ "$(normalizeYesNo "${AUTO_REALITY_DOMAIN:-}")" == "y" ]] && realityOnlyWithDomain=true
    runCoreInstall sing-box installSingBoxRealityApply "$@"
}

# 自定义输入原地纠错，避免重复进入安装事务。
selectCoreInstallProtocols() {
    local core=$1
    local preselectedProtocols=${2:-}
    local allowedIds unsupportedReason= choice
    local -a protocolIdsByChoice=(0) inputChoices=()
    allowedIds=$(protocolSelectionCurrentIdsForCore "${core}") || return 1
    selectCustomInstallType=
    if [[ -z "${preselectedProtocols}" ]]; then
        echoContent title "\n┌─ ${core} · 选择协议 ──────────────────────────────────"
        menuLine "输入协议编号，可用中英文逗号分隔多个编号"
        if [[ "${core}" == "xray" ]]; then
            menuLine "直连可选 Reality Vision 或 Reality XHTTP，HTTPS CDN 回源可选 VLESS XHTTP TLS"
        else
            menuLine "首次安装可选 1 或 2。XHTTP 需使用 Xray。"
        fi
        menuLine "旧客户端兼容或迁移时可选传统 TLS"
        menuLine "严格域名模式仅支持单选 Reality Vision"
        menuLine "推荐协议"
        protocolRegistryMenuByLifecycle "${allowedIds}" recommended protocolIdsByChoice
        menuLine "高级协议"
        protocolRegistryMenuByLifecycle "${allowedIds}" advanced protocolIdsByChoice
        menuReturnItem 0 "取消"
        menuClose
    fi
    while true; do
        if [[ -n "${preselectedProtocols}" ]]; then
            selectCustomInstallType=${preselectedProtocols}
        else
            menuReadChoice protocols "请选择协议[逗号分隔多选，回车或 0 取消]:" selectCustomInstallType interactive || return 1
            if [[ "${selectCustomInstallType}" == 0 ]]; then
                selectCustomInstallType=
                return 1
            fi
        fi
        selectCustomInstallType=$(protocolSelectionNormalizeCsv "${selectCustomInstallType}") || return 1
        if [[ -z "${preselectedProtocols}${AUTO_INSTALL:-}" ]]; then
            IFS=',' read -ra inputChoices <<<"${selectCustomInstallType#,}"
            selectCustomInstallType=,
            for choice in "${inputChoices[@]}"; do
                if [[ ! "${choice}" =~ ^[1-9][0-9]?$ || -z "${protocolIdsByChoice[choice]:-}" ]]; then
                    selectCustomInstallType=
                    break
                fi
                selectCustomInstallType+="${protocolIdsByChoice[choice]},"
            done
        fi
        unsupportedReason=$(protocolCoreUnsupportedReason "${core}" "${selectCustomInstallType}" 2>/dev/null || true)
        if [[ -z "${unsupportedReason}" && "${selectCustomInstallType//,/}" =~ ^[0-9]+$ ]] &&
            protocolSelectionIdsValid "${selectCustomInstallType}" "${allowedIds}"; then
            if [[ -n "${preselectedProtocols}" ]]; then
                statusCard "推荐安装" "已选择协议编号: ${selectCustomInstallType}"
                protocolRegistryMenu "${selectCustomInstallType}"
                menuClose
            fi
            return 0
        fi
        if [[ -n "${unsupportedReason}" ]]; then
            errorCard "${unsupportedReason}"
        else
            errorCard "输入不合法"
        fi
        if [[ -n "${preselectedProtocols}" || -n "${AUTO_INSTALL:-}" ]]; then
            selectCustomInstallType=
            return 1
        fi
    done
}

# Xray-core个性化安装
customXrayInstallApply() {
    protocolSelectionShowRiskNotes "${selectCustomInstallType}"
    # checkBTPanel
    # check1Panel
    totalProgress=12
    installTools 1 || return 1
    if protocolSelectionHasAny "${selectCustomInstallType}" 32; then
        progressCard 2 "配置 XHTTP TLS 前端"
        readInstallTLSPort || return 1
        statusCard "XHTTP TLS 入口" "${domain}:${port}"
        allowPort "${port}" || return 1
        installTLS 3 || return 1
        # 切换到 Xray 后，这个站点不会再有 sing-box 后端。
        local oldNginxSite
        oldNginxSite=$(nginxConfigFilePath sing_box_VMess_HTTPUpgrade.conf) || return 1
        removeManagedFileIfPresent "${oldNginxSite}" || return 1
    elif [[ -n "${btDomain:-}" ]]; then
        if protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
            skipTlsCertificateStatusCard "检测到宝塔面板/1Panel"
            customPortFunction || return 1
            coreInstallServiceAction "Xray 服务停止失败，已取消端口配置" handleXray stop || return 1
        else
            skipTlsCertificateStatusCard "Reality 不需要本机 TLS 证书"
        fi
    else
        # 申请tls
        if protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
            initTLSNginxConfig 2 "${domain}" || return 1
            installTLS 3 || return 1
        else
            skipTlsCertificateStatusCard "Reality 不需要本机 TLS 证书"
        fi
    fi

    if protocolSelectionNeedsPath "${selectCustomInstallType}"; then
        randomPathFunction 4 || return 1
    fi
    if [[ -n "${btDomain:-}" ]] && protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
        statusCard "跳过伪装网站" "检测到宝塔面板/1Panel"
    elif protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
        nginxBlog 6 || return 1
    fi
    if protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
        updateRedirectNginxConf || return 1
        if ! protocolSelectionHasAny "${selectCustomInstallType}" 32; then
            coreInstallServiceAction "Nginx 服务启动失败，已取消 Xray 安装" handleNginx start || return 1
        fi
    fi

    # 安装 Xray
    installXray 7 false || return 1
    initXrayConfig custom 8 || return 1
    installXrayService 9 || return 1
    if protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
        installCronTLS 10 || return 1
    fi

    completeCoreInstall xray 11 12
}

customXrayInstall() {
    selectCoreInstallProtocols xray "${1:-}" || return 1
    configureRealityDomainMode "${selectCustomInstallType}" "${2:-}" || return 1
    runCoreInstall xray customXrayInstallApply
}


# sing-box 个性化安装
customSingBoxInstallApply() {
    protocolSelectionShowRiskNotes "${selectCustomInstallType}"
    totalProgress=9
    installTools 1 "${PADM_INSTALL_HY2_DNS_PENDING:-}" || return 1
    # 申请tls
    if protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
        initTLSNginxConfig 2 "${domain}" || return 1
        installTLS 3 || return 1
        coreInstallServiceAction "Nginx 服务停止失败，已取消 sing-box 安装" handleNginx stop || return 1
    fi

    installSingBox 4 || return 1
    initSingBoxConfig custom 5 || return 1
    installSingBoxService 6 || return 1
    if protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
        installCronTLS 7 || return 1
    fi
    completeCoreInstall sing-box 8 9
}

customSingBoxInstall() {
    selectCoreInstallProtocols sing-box "${1:-}" || return 1
    configureRealityDomainMode "${selectCustomInstallType}" "${2:-}" || return 1
    runCoreInstall sing-box customSingBoxInstallApply
}


# 选择核心安装 sing-box 或 Xray-core
selectCoreInstall() {
    progressCard "1" "选择核心安装"
    while true; do
        echoContent title "\n┌─ 选择核心 ─────────────────────────────────────────"
        menuRecommendedItem 1 "Xray-core" "推荐用于 Reality Vision 或 Reality XHTTP"
        menuItem 2 "sing-box" "适合 Hysteria2、Tuic、NaiveProxy 与 AnyTLS"
        menuReturnItem 0 "返回安装与重装"
        menuClose
        selectCoreType=
        menuReadChoice core "请选择:" selectCoreType interactive || return 0
        case "${selectCoreType}" in
        1)
            if [[ "${selectInstallType}" == "1" ]]; then
                xrayCoreInstall
            elif [[ "${selectInstallType}" == "2" ]]; then
                customXrayInstall || return $?
            elif [[ "${selectInstallType}" == "3" ]]; then
                installXrayReality
            fi
            return $?
            ;;
        2)
            if [[ "${selectInstallType}" == "1" ]]; then
                singBoxInstall
            elif [[ "${selectInstallType}" == "2" ]]; then
                customSingBoxInstall || return $?
            elif [[ "${selectInstallType}" == "3" ]]; then
                installSingBoxReality
            fi
            return $?
            ;;
        0) return 0 ;;
        *)
            coreSelectionErrorCard "选择错误"
            ;;
        esac
    done
}


# Xray-core 个性化安装
xrayCoreInstallApply() {
    # checkBTPanel
    # check1Panel
    totalProgress=12
    installTools 2 || return 1
    if [[ -n "${btDomain}" ]]; then
        skipTlsCertificateStatusCard "检测到宝塔面板/1Panel"
        customPortFunction || return 1
        coreInstallServiceAction "Xray 服务停止失败，已取消端口配置" handleXray stop || return 1
    else
        # 申请tls
        initTLSNginxConfig 3 "${domain}" || return 1
        installTLS 4 || return 1
    fi

    randomPathFunction 5 || return 1

    # 安装 Xray
    installXray 6 false || return 1
    initXrayConfig all 7 || return 1
    installXrayService 8 || return 1
    installCronTLS 9 || return 1
    if [[ -n "${btDomain}" ]]; then
        statusCard "跳过伪装网站" "检测到宝塔面板/1Panel"
    else
        nginxBlog 10 || return 1
    fi
    updateRedirectNginxConf || return 1
    completeCoreInstall xray 11 12
}

xrayCoreInstall() {
    selectCustomInstallType=
    runCoreInstall xray xrayCoreInstallApply "$@"
}


# sing-box 全部安装
singBoxInstallApply() {
    # checkBTPanel
    # check1Panel
    totalProgress=10
    installTools 2 "${PADM_INSTALL_HY2_DNS_PENDING:-}" || return 1

    if [[ -n "${btDomain}" ]]; then
        skipTlsCertificateStatusCard "检测到宝塔面板/1Panel"
        coreInstallServiceAction "Xray 服务停止失败，已取消端口配置" handleXray stop || return 1
    else
        # 申请tls
        initTLSNginxConfig 3 "${domain}" || return 1
        installTLS 4 || return 1
    fi

    coreInstallServiceAction "Nginx 服务停止失败，已取消 sing-box 安装" handleNginx stop || return 1

    installSingBox 5 || return 1
    initSingBoxConfig all 6 || return 1
    installSingBoxService 7 || return 1
    installCronTLS 8 || return 1

    completeCoreInstall sing-box 9 10
}

singBoxInstall() {
    selectCustomInstallType=
    runCoreInstall sing-box singBoxInstallApply "$@"
}


singBoxLogConfigFile() {
    printf '%s\n' "${PADM_SINGBOX_LOG_CONFIG_FILE:-$(singBoxConfigShardDir)log.json}"
}

singBoxLogOutputFile() {
    local configFile outputPath
    configFile=$(singBoxLogConfigFile)
    outputPath=$(jq -r '.log.output // empty' "${configFile}" 2>/dev/null || true)
    if [[ "${outputPath}" == /* ]]; then
        printf '%s\n' "${outputPath}"
    else
        printf '%s/box.log\n' "$(singBoxConfigConfDir)"
    fi
}

singBoxLogRollbackOnExit() {
    [[ "${PADM_SINGBOX_LOG_ROLLBACK[active]:-false}" == true ]] || return 0
    PADM_SINGBOX_LOG_ROLLBACK[active]=false

    local reason=${1:-sing-box 日志配置中断} status=0
    local backupPath=${PADM_SINGBOX_LOG_ROLLBACK[backup]:-}
    local targetPath=${PADM_SINGBOX_LOG_ROLLBACK[target]}
    local hadBackup=${PADM_SINGBOX_LOG_ROLLBACK[hadBackup]:-false}
    local serviceWasRunning=${PADM_SINGBOX_LOG_ROLLBACK[serviceWasRunning]:-false}
    local reloadAttempted=${PADM_SINGBOX_LOG_ROLLBACK[reloadAttempted]:-false}
    local restoreMessage

    if [[ "${hadBackup}" == true ]]; then
        restoreManagedFileFromBackup "${backupPath}" "${targetPath}" 644 || status=1
    else
        removeManagedPathIfPresent "${targetPath}" || status=1
    fi
    if [[ "${status}" != 0 ]]; then
        [[ -z "${backupPath}" ]] || padmForgetCleanupPath "${backupPath}"
        if [[ "${hadBackup}" == true ]]; then
            coreSetSingleRestoreResultMessage restoreMessage "${reason}" false \
                "已恢复旧配置" "旧配置" " ${targetPath}，备份文件：${backupPath}" || true
        else
            coreSetNewConfigCleanupFailureMessage restoreMessage "${reason}" "${targetPath}"
        fi
        errorCard "${restoreMessage}"
        return 1
    fi
    if [[ "${status}" == 0 && "${serviceWasRunning}" == true && "${reloadAttempted}" == true ]]; then
        serviceQueueRestart sing-box
        serviceQueueApply || status=1
    fi
    if [[ "${status}" == 0 ]]; then
        [[ -z "${backupPath}" ]] || padmRemoveCleanupPath "${backupPath}"
    elif [[ -n "${backupPath}" ]]; then
        padmForgetCleanupPath "${backupPath}"
    fi
    if [[ "${status}" != 0 ]]; then
        coreSetRollbackResultMessage restoreMessage "${reason}" \
            "已恢复旧配置，但 sing-box 重载仍失败，备份文件：${backupPath}"
        errorCard "${restoreMessage}"
    fi
    return "${status}"
}

# sing-box 日志
singBoxLog() {
    local SERVICE_ACTIONS=
    local targetPath
    local tmpPath backupPath= hadBackup=false
    local rollbackMessage serviceWasRunning=false
    case "${1:-}" in
    true | false) ;;
    *) errorCard "sing-box 日志开关无效"; return 1 ;;
    esac
    singBoxRequireShardSource || return 1
    singBoxRunning && serviceWasRunning=true
    targetPath=$(singBoxLogConfigFile)
    targetPath=$(padmResolveManagedAbsolutePath "${targetPath}") || { errorCard "sing-box 日志配置路径异常"; return 1; }
    padmEnsureSafeDirectory "$(dirname "${targetPath}")" || { errorCard "sing-box 日志目录创建失败"; return 1; }
    padmCreateTempFileForTarget tmpPath "${targetPath}" log || return 1
    local outputPath
    outputPath=$(singBoxLogOutputFile) || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    jq -n --argjson disabled "$1" --arg output "${outputPath}" \
        '{log:{disabled:$disabled,level:"debug",output:$output,timestamp:true}}' >"${tmpPath}" ||
        { padmRemoveCleanupPath "${tmpPath}"; return 1; }
    if [[ -f "${targetPath}" ]]; then
        padmCreateTempFileForTarget backupPath "${targetPath}" bak || { padmRemoveCleanupPath "${tmpPath}"; return 1; }
        backupManagedFileToPath "${targetPath}" "${backupPath}" 644 || {
            padmRemoveCleanupPath "${backupPath}" || true
            padmRemoveCleanupPath "${tmpPath}"
            return 1
        }
        hadBackup=true
    fi
    local -A PADM_SINGBOX_LOG_ROLLBACK=(
        [active]=true [target]="${targetPath}" [backup]="${backupPath}" [hadBackup]="${hadBackup}"
        [serviceWasRunning]="${serviceWasRunning}" [reloadAttempted]=false
    )
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback singBoxLogRollbackOnExit
    if ! commitGeneratedJsonFile "${tmpPath}" "${targetPath}"; then
        PADM_SINGBOX_LOG_ROLLBACK[active]=false
        unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
        if [[ -n "${backupPath}" ]]; then
            padmRemoveCleanupPath "${backupPath}" || true
        fi
        padmRemoveCleanupPath "${tmpPath}"
        errorCard "sing-box 日志配置写入失败"
        return 1
    fi

    if [[ "${serviceWasRunning}" == false ]]; then
        PADM_SINGBOX_LOG_ROLLBACK[active]=false
        unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
        if [[ -n "${backupPath}" ]]; then
            padmRemoveCleanupPath "${backupPath}" || true
        fi
        return 0
    fi
    PADM_SINGBOX_LOG_ROLLBACK[reloadAttempted]=true
    if {
        serviceQueueRestart sing-box
        serviceQueueApply
    }; then
        PADM_SINGBOX_LOG_ROLLBACK[active]=false
        unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
        [[ -n "${backupPath}" ]] && padmRemoveCleanupPath "${backupPath}" || true
        return 0
    fi
    if padmRunRollback singBoxLogRollbackOnExit "sing-box 日志配置重载失败"; then
        coreSetRollbackResultMessage rollbackMessage "sing-box 日志配置重载失败" "已回滚日志配置"
        errorCard "${rollbackMessage}"
    fi
    unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
    return 1
}
