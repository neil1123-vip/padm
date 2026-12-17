#!/usr/bin/env bash

if ! declare -p PADM_NGINX_SIGNING_KEY_URL >/dev/null 2>&1; then
    readonly PADM_NGINX_SIGNING_KEY_URL="https://nginx.org/keys/nginx_signing.key"
fi
if ! declare -p PADM_NGINX_SIGNING_KEY_SHA256 >/dev/null 2>&1; then
    readonly PADM_NGINX_SIGNING_KEY_SHA256="55385da31d198fa6a5012d40ae98ecb272a6c4e8fffffba94719ffd3e87de37a"
fi

adapterTmpPath() {
    local template=$1
    padmTmpFilePath "${template}"
}

adapterNginxRepoTemplate() {
    adapterTmpPath padm-nginx-repo.XXXXXX
}

adapterNginxPinTemplate() {
    adapterTmpPath padm-nginx-pin.XXXXXX
}

adapterNginxYumRepoTemplate() {
    adapterTmpPath padm-nginx-yum-repo.XXXXXX
}

adapterManagedRollbackTemplate() {
    adapterTmpPath padm-package-managed-backup.XXXXXX
}

adapterInstallLogPath() {
    padmResolveManagedAbsolutePath "${PADM_INSTALL_LOG:-/etc/padm/install.log}"
}

adapterInstallLogRecoverPath() {
    local installLog
    installLog=$(adapterInstallLogPath) || return 1
    printf '%s.dpkg-recover\n' "${installLog}"
}

adapterNginxAptKeyringFile() {
    printf '%s\n' "${PADM_NGINX_APT_KEYRING_FILE:-/usr/share/keyrings/nginx-archive-keyring.gpg}"
}

adapterNginxAptRepoFile() {
    printf '%s\n' "${PADM_NGINX_APT_REPO_FILE:-/etc/apt/sources.list.d/nginx.list}"
}

adapterNginxAptPinFile() {
    printf '%s\n' "${PADM_NGINX_APT_PIN_FILE:-/etc/apt/preferences.d/99nginx}"
}

adapterNginxYumRepoFile() {
    local yumReposDir=$1
    printf '%s\n' "${yumReposDir%/}/nginx.repo"
}

adapterNginxRpmKeyFile() {
    printf '%s\n' "${PADM_NGINX_RPM_KEY_FILE:-/etc/pki/rpm-gpg/RPM-GPG-KEY-nginx}"
}

PADM_PACKAGE_MANAGED_ROLLBACK_DIRS=()
PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES=

refreshAptAfterRepoChange() {
    if [[ "${release}" != "ubuntu" && "${release}" != "debian" ]]; then
        return
    fi
    waitAptProcess || return 1
    runWithTimeout 300 "${upgrade} >/dev/null 2>&1"
}

installAptKeyringFromUrl() {
    local url=$1
    local targetFile=$2
    local displayName=$3
    local expectedSha256=${4:-}
    local stagedFile
    local downloadedFile
    local actualSha256

    targetFile=$(padmResolveManagedAbsolutePath "${targetFile}") || failPackageInstallTransaction "${displayName} apt key 路径异常"
    padmCreateTempFileForTarget stagedFile "${targetFile}" aptkey || failPackageInstallTransaction "${displayName} apt key 临时文件创建失败"
    padmCreateTmpRootPath downloadedFile padm-apt-key.XXXXXX || { padmRemoveCleanupPath "${stagedFile}"; failPackageInstallTransaction "${displayName} apt key 下载临时文件创建失败"; }
    if ! downloadUrlToFileBounded "${url}" "${downloadedFile}" 1048576 120 || [[ ! -s "${downloadedFile}" ]]; then
        padmRemoveCleanupPath "${downloadedFile}"
        padmRemoveCleanupPath "${stagedFile}"
        failPackageInstallTransaction "${displayName} apt key 下载失败"
    fi
    if [[ -n "${expectedSha256}" ]]; then
        command -v sha256sum >/dev/null 2>&1 || { padmRemoveCleanupPath "${downloadedFile}"; padmRemoveCleanupPath "${stagedFile}"; failPackageInstallTransaction "${displayName} apt key 缺少 sha256sum"; }
        actualSha256=$(sha256sum "${downloadedFile}") || { padmRemoveCleanupPath "${downloadedFile}"; padmRemoveCleanupPath "${stagedFile}"; failPackageInstallTransaction "${displayName} apt key 校验失败"; }
        actualSha256=${actualSha256%% *}
        if [[ "${actualSha256}" != "${expectedSha256}" ]]; then
            padmRemoveCleanupPath "${downloadedFile}"
            padmRemoveCleanupPath "${stagedFile}"
            failPackageInstallTransaction "${displayName} apt key sha256 校验失败"
        fi
    fi
    if ! gpg --dearmor <"${downloadedFile}" >"${stagedFile}" || [[ ! -s "${stagedFile}" ]]; then
        padmRemoveCleanupPath "${downloadedFile}"
        padmRemoveCleanupPath "${stagedFile}"
        failPackageInstallTransaction "${displayName} apt key 安装失败"
    fi
    padmRemoveCleanupPath "${downloadedFile}"
    commitGeneratedFile "${stagedFile}" "${targetFile}" 644 || {
        padmRemoveCleanupPath "${stagedFile}"
        failPackageInstallTransaction "${displayName} apt key 提交失败"
    }
}

installVerifiedSigningKeyFile() {
    local url=$1
    local targetFile=$2
    local displayName=$3
    local expectedSha256=$4
    local stagedFile
    local actualSha256

    targetFile=$(padmResolveManagedAbsolutePath "${targetFile}") || failPackageInstallTransaction "${displayName} key 路径异常"
    padmCreateTempFileForTarget stagedFile "${targetFile}" rpmkey || failPackageInstallTransaction "${displayName} key 临时文件创建失败"
    if ! downloadUrlToFileBounded "${url}" "${stagedFile}" 1048576 120 || [[ ! -s "${stagedFile}" ]]; then
        padmRemoveCleanupPath "${stagedFile}"
        failPackageInstallTransaction "${displayName} key 下载失败"
    fi
    command -v sha256sum >/dev/null 2>&1 || { padmRemoveCleanupPath "${stagedFile}"; failPackageInstallTransaction "${displayName} key 缺少 sha256sum"; }
    actualSha256=$(sha256sum "${stagedFile}") || { padmRemoveCleanupPath "${stagedFile}"; failPackageInstallTransaction "${displayName} key 校验失败"; }
    actualSha256=${actualSha256%% *}
    if [[ "${actualSha256}" != "${expectedSha256}" ]]; then
        padmRemoveCleanupPath "${stagedFile}"
        failPackageInstallTransaction "${displayName} key sha256 校验失败"
    fi
    commitGeneratedFile "${stagedFile}" "${targetFile}" 644 || { padmRemoveCleanupPath "${stagedFile}"; failPackageInstallTransaction "${displayName} key 提交失败"; }
}

commitRepoFile() {
    local tmpFile=$1
    local targetFile=$2
    local mode=${3:-644}
    local targetDir

    if [[ ! -s "${tmpFile}" ]]; then
        padmRemoveCleanupPath "${tmpFile}"
        return 1
    fi

    targetFile=$(padmResolveManagedAbsolutePath "${targetFile}") || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    targetDir=$(dirname -- "${targetFile}")
    padmEnsureSafeDirectory "${targetDir}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
    commitGeneratedFile "${tmpFile}" "${targetFile}" "${mode}" || { padmRemoveCleanupPath "${tmpFile}"; return 1; }
}

adapterCreateManagedRollbackBackup() {
    local resultVar=$1
    shift
    local backupDir
    local manifest
    local targetPath
    local backupFile
    local backupIndex=0

    padmCreateTempPath backupDir -d "$(adapterManagedRollbackTemplate)" || return 1
    manifest="${backupDir}/manifest"
    : >"${manifest}" || {
        padmRemoveCleanupPath "${backupDir}"
        return 1
    }
    for targetPath in "$@"; do
        [[ -n "${targetPath}" ]] || continue
        targetPath=$(padmResolveManagedAbsolutePath "${targetPath}") || {
            padmRemoveCleanupPath "${backupDir}"
            return 1
        }
        [[ ! -e "${targetPath}" || -f "${targetPath}" || -d "${targetPath}" ]] || {
            padmRemoveCleanupPath "${backupDir}"
            return 1
        }
        if [[ -d "${targetPath}" ]]; then
            printf -v backupFile '%s/%06d.dir' "${backupDir}" "${backupIndex}"
            backupIndex=$((backupIndex + 1))
            mkdir -p "${backupFile}" || {
                padmRemoveCleanupPath "${backupDir}"
                return 1
            }
            cp -a "${targetPath}/." "${backupFile}/" || {
                padmRemoveCleanupPath "${backupDir}"
                return 1
            }
            printf '%s\t%s\tdir\n' "${backupFile}" "${targetPath}" >>"${manifest}" || {
                padmRemoveCleanupPath "${backupDir}"
                return 1
            }
        elif [[ -f "${targetPath}" ]]; then
            printf -v backupFile '%s/%06d.backup' "${backupDir}" "${backupIndex}"
            backupIndex=$((backupIndex + 1))
            backupManagedFileToPath "${targetPath}" "${backupFile}" 644 || {
                padmRemoveCleanupPath "${backupDir}"
                return 1
            }
            printf '%s\t%s\tfile\n' "${backupFile}" "${targetPath}" >>"${manifest}" || {
                padmRemoveCleanupPath "${backupDir}"
                return 1
            }
        else
            printf -- '-\t%s\tmissing\n' "${targetPath}" >>"${manifest}" || {
                padmRemoveCleanupPath "${backupDir}"
                return 1
            }
        fi
    done
    printf -v "${resultVar}" '%s' "${backupDir}"
}

adapterRestoreManagedRollbackDirectory() {
    local backupPath=$1
    local targetPath=$2
    local restoreStage
    local targetParent
    local rollbackDir
    local rollbackPath
    local targetName

    backupPath=$(padmResolveCleanupPath "${backupPath}") || return 1
    targetPath=$(padmRequireSafeAbsolutePath "${targetPath}") || return 1
    [[ -d "${backupPath}" ]] || return 1

    targetParent=$(dirname -- "${targetPath}")
    targetName=$(basename -- "${targetPath}")
    mkdir -p "${targetParent}" || return 1
    padmCreateTempPath restoreStage -d "${targetParent%/}/.${targetName}.restore.XXXXXX" || return 1
    if ! cp -a "${backupPath}/." "${restoreStage}/"; then
        padmRemoveCleanupPath "${restoreStage}"
        return 1
    fi
    if [[ -e "${targetPath}" ]]; then
        padmCreateTempPath rollbackDir -d "${targetParent%/}/.${targetName}.rollback.XXXXXX" || {
            padmRemoveCleanupPath "${restoreStage}"
            return 1
        }
        rollbackPath="${rollbackDir}/${targetName}"
        if ! mv "${targetPath}" "${rollbackPath}"; then
            padmRemoveCleanupPath "${restoreStage}"
            padmRemoveCleanupPath "${rollbackDir}"
            return 1
        fi
        if mv "${restoreStage}" "${targetPath}"; then
            padmForgetCleanupPath "${restoreStage}"
            padmRemoveCleanupPath "${rollbackDir}"
            return 0
        fi
        if ! mv "${rollbackPath}" "${targetPath}" >/dev/null 2>&1; then
            padmRemoveCleanupPath "${restoreStage}"
            padmForgetCleanupPath "${rollbackDir}"
            return 1
        fi
        padmRemoveCleanupPath "${restoreStage}"
        padmRemoveCleanupPath "${rollbackDir}"
        return 1
    fi
    mv "${restoreStage}" "${targetPath}" || { padmRemoveCleanupPath "${restoreStage}"; return 1; }
    padmForgetCleanupPath "${restoreStage}"
}

adapterRestoreManagedRollbackBackup() {
    local backupDir=$1
    local manifest
    local backupFile
    local targetPath
    local state
    local status=0

    manifest="${backupDir}/manifest"
    [[ -f "${manifest}" ]] || return 1
    while IFS=$'\t' read -r backupFile targetPath state || [[ -n "${backupFile}${targetPath}${state}" ]]; do
        [[ -n "${targetPath}" ]] || { status=1; continue; }
        case "${state}" in
        file)
            restoreManagedFileFromBackup "${backupFile}" "${targetPath}" 644 || status=1
            ;;
        dir)
            adapterRestoreManagedRollbackDirectory "${backupFile}" "${targetPath}" || status=1
            ;;
        missing)
            removeManagedPathIfPresent "${targetPath}" || status=1
            ;;
        *)
            status=1
            ;;
        esac
    done <"${manifest}"
    return "${status}"
}

adapterRegisterPackageManagedRollback() {
    local backupDir=$1
    [[ -n "${backupDir}" ]] || return 0
    PADM_PACKAGE_MANAGED_ROLLBACK_DIRS+=("${backupDir}")
}

adapterClearPackageManagedRollback() {
    local backupDir
    for backupDir in "${PADM_PACKAGE_MANAGED_ROLLBACK_DIRS[@]}"; do
        [[ -n "${backupDir}" ]] || continue
        padmRemoveCleanupPath "${backupDir}"
    done
    PADM_PACKAGE_MANAGED_ROLLBACK_DIRS=()
    PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES=
}

adapterRollbackPackageManagedFiles() {
    local failedDirs=()
    local backupDir
    local index
    local rc=0

    PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES=
    for ((index = ${#PADM_PACKAGE_MANAGED_ROLLBACK_DIRS[@]} - 1; index >= 0; index--)); do
        backupDir=${PADM_PACKAGE_MANAGED_ROLLBACK_DIRS[$index]}
        [[ -n "${backupDir}" ]] || continue
        if adapterRestoreManagedRollbackBackup "${backupDir}"; then
            padmRemoveCleanupPath "${backupDir}"
        else
            padmForgetCleanupPath "${backupDir}"
            failedDirs+=("${backupDir}")
            rc=1
        fi
    done
    PADM_PACKAGE_MANAGED_ROLLBACK_DIRS=()
    PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES="${failedDirs[*]}"
    return "${rc}"
}

packageInstalled() {
    local packageName=$1

    case "${packageManager}" in
    apt)
        dpkg -s "${packageName}" >/dev/null 2>&1
        ;;
    yum)
        rpm -q "${packageName}" >/dev/null 2>&1
        ;;
    apk)
        apk info -e "${packageName}" >/dev/null 2>&1
        ;;
    *)
        return 1
        ;;
    esac
}

writeMissingPackages() {
    local tmpFile=$1
    local packageName

    shift
    for packageName in "$@"; do
        if ! packageInstalled "${packageName}"; then
            printf '%s\n' "${packageName}" >>"${tmpFile}" || return 1
        fi
    done
}

trackInstalledPackagesFromFile() {
    local tmpFile=$1
    local packageName

    [[ -f "${tmpFile}" ]] || return 0
    while IFS= read -r packageName; do
        [[ -n "${packageName}" ]] || continue
        if packageInstalled "${packageName}" &&
            [[ " ${PADM_INSTALLED_PACKAGES:-} " != *" ${packageName} "* ]]; then
            PADM_INSTALLED_PACKAGES="${PADM_INSTALLED_PACKAGES:-} ${packageName}"
        fi
    done <"${tmpFile}"
    [[ "${PADM_PACKAGE_PENDING_FILE:-}" != "${tmpFile}" ]] || PADM_PACKAGE_PENDING_FILE=
    padmRemoveCleanupPath "${tmpFile}"
}

beginPackageInstallTransaction() {
    if [[ "${PADM_PACKAGE_TRANSACTION_ACTIVE:-}" == "true" ]]; then
        PADM_PACKAGE_TRANSACTION_STARTED=false
        return 0
    fi

    PADM_PACKAGE_TRANSACTION_ACTIVE=true
    PADM_PACKAGE_TRANSACTION_STARTED=true
    PADM_INSTALLED_PACKAGES=
    PADM_PACKAGE_PENDING_FILE=
    PADM_PACKAGE_ROLLBACK_FAILURES=
    PADM_PACKAGE_MANAGED_ROLLBACK_DIRS=()
    PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES=
    padmRegisterExitRollback rollbackPackageInstallTransactionOnExit
}

endPackageInstallTransaction() {
    if [[ "$1" == "true" ]]; then
        adapterClearPackageManagedRollback
        PADM_INSTALLED_PACKAGES=
        PADM_PACKAGE_PENDING_FILE=
        PADM_PACKAGE_ROLLBACK_FAILURES=
        PADM_PACKAGE_TRANSACTION_ACTIVE=
    fi
}

# 定向卸载不能顺带清理原有自动依赖。
packageRemoveCommand() {
    case "${packageManager:-}" in
    apt) printf '%s' 'DEBIAN_FRONTEND=noninteractive apt-get -y -o APT::Get::AutomaticRemove=false remove' ;;
    yum) printf '%s' "${removeType} --setopt=clean_requirements_on_remove=False" ;;
    *) printf '%s' "${removeType:-}" ;;
    esac
}

rollbackPackageInstallTransaction() {
    local packageName
    local rollbackRemoveType="${removeType:-}"
    local failedPackages=()
    local rc=0
    PADM_PACKAGE_ROLLBACK_FAILURES=

    if [[ -z "${PADM_INSTALLED_PACKAGES:-}" ]]; then
        return 0
    fi

    rollbackRemoveType=$(packageRemoveCommand) || return 1
    for packageName in ${PADM_INSTALLED_PACKAGES}; do
        if ! runWithTimeout 300 "${rollbackRemoveType} ${packageName}" >/dev/null 2>&1; then
            failedPackages+=("${packageName}")
            rc=1
        fi
    done
    PADM_INSTALLED_PACKAGES=
    PADM_PACKAGE_ROLLBACK_FAILURES="${failedPackages[*]}"
    return "${rc}"
}

rollbackPackageInstallTransactionAndReport() {
    local managedRollbackStatus=0
    local rollbackStatus=0
    local managedRollbackCount=${#PADM_PACKAGE_MANAGED_ROLLBACK_DIRS[@]}
    local manualCheckMessage
    PADM_PACKAGE_TRANSACTION_ACTIVE=
    # 命令中断也先收集已落盘的新包，不能只恢复源文件。
    [[ -z "${PADM_PACKAGE_PENDING_FILE:-}" ]] || trackInstalledPackagesFromFile "${PADM_PACKAGE_PENDING_FILE}"
    if [[ "${managedRollbackCount}" -gt 0 ]]; then
        adapterRollbackPackageManagedFiles || managedRollbackStatus=$?
    fi
    rollbackPackageInstallTransaction || rollbackStatus=$?
    if [[ "${managedRollbackStatus}" -ne 0 && "$1" == "依赖安装中断" && -n "${PADM_ACME_INSTALL_BACKUP:-}" ]]; then
        errorCard "acme.sh 安装中断，目录恢复失败，请检查备份目录: ${PADM_ACME_INSTALL_BACKUP}" \
            "其它安装备份: ${PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES}" "软件包回滚失败: ${PADM_PACKAGE_ROLLBACK_FAILURES:-无}"
    elif [[ "${managedRollbackCount}" -eq 0 && "${rollbackStatus}" -eq 0 ]]; then
        errorCard "$1，已尝试回滚本次新增软件包"
    elif [[ "${managedRollbackCount}" -eq 0 ]]; then
        coreSetManualCheckMessage manualCheckMessage "回滚部分软件包失败" "${PADM_PACKAGE_ROLLBACK_FAILURES}"
        errorCard "$1，${manualCheckMessage}"
    elif [[ "${managedRollbackStatus}" -eq 0 && "${rollbackStatus}" -eq 0 ]]; then
        errorCard "$1，已尝试回滚本次新增软件包和系统源改动"
    elif [[ "${managedRollbackStatus}" -eq 0 ]]; then
        coreSetManualCheckMessage manualCheckMessage "已尝试回滚系统源改动，但部分软件包回滚失败" "${PADM_PACKAGE_ROLLBACK_FAILURES}"
        errorCard "$1，${manualCheckMessage}"
    elif [[ "${rollbackStatus}" -eq 0 ]]; then
        coreSetManualCheckMessage manualCheckMessage "已回滚本次新增软件包，但系统源改动恢复失败" "${PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES}"
        errorCard "$1，${manualCheckMessage}"
    else
        errorCard "$1，系统源改动和软件包回滚均存在失败" "软件包：${PADM_PACKAGE_ROLLBACK_FAILURES}" "系统源备份：${PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES}"
    fi
    [[ "${managedRollbackStatus}" == 0 && "${rollbackStatus}" == 0 ]]
}

rollbackPackageInstallTransactionOnExit() {
    [[ "${PADM_PACKAGE_TRANSACTION_ACTIVE:-}" == true ]] || return 0
    rollbackPackageInstallTransactionAndReport "依赖安装中断"
}

failPackageInstallTransaction() {
    padmRunRollback rollbackPackageInstallTransactionAndReport "$1" || true
    exit 1
}

nextInstallProgressTitle() {
    local title=$1
    if [[ -n "${PADM_INSTALL_STEP_TOTAL:-}" ]]; then
        PADM_INSTALL_STEP_INDEX=$((PADM_INSTALL_STEP_INDEX + 1))
        if [[ ${PADM_INSTALL_STEP_INDEX} -gt ${PADM_INSTALL_STEP_TOTAL} ]]; then
            PADM_INSTALL_STEP_TOTAL=${PADM_INSTALL_STEP_INDEX}
        fi
        PADM_INSTALL_PROGRESS_TITLE=$(printf '工具依赖 %d/%d：%s' "${PADM_INSTALL_STEP_INDEX}" "${PADM_INSTALL_STEP_TOTAL}" "${title}")
    else
        PADM_INSTALL_PROGRESS_TITLE="${title}"
    fi
}

printInstallProgressLine() {
    printf '\r\033[K%s\n' "$1"
}

countInstallStep() {
    PADM_INSTALL_STEP_TOTAL=$((PADM_INSTALL_STEP_TOTAL + 1))
}

initInstallProgress() {
    PADM_INSTALL_STEP_INDEX=0
    PADM_INSTALL_STEP_TOTAL=0

    local missingBasePackages=()
    [[ "${rhelLike:-}" != "true" && "${2:-true}" == true ]] && countInstallStep
    collectMissingBasePackages missingBasePackages
    [[ ${#missingBasePackages[@]} -gt 0 ]] && countInstallStep
    if ! protocolSelectionSkipsNginx "${selectCustomInstallType}"; then
        if ! command -v nginx >/dev/null 2>&1; then
            if [[ "${packageManager}" == "apt" || "${packageManager}" == "yum" ]]; then
                countInstallStep
            fi
            countInstallStep
        elif [[ "${1:-false}" == true ]]; then
            countInstallStep
        fi
    fi
    return 0
}

stopPackageCommandWithProgress() {
    [[ "${PADM_PACKAGE_COMMAND_CONTEXT[active]:-false}" == true ]] || return 0
    PADM_PACKAGE_COMMAND_CONTEXT[active]=false
    local padmPackagePid=${PADM_PACKAGE_COMMAND_CONTEXT[pid]:-${!:-}}
    if [[ -n "${padmPackagePid}" && "${padmPackagePid}" != "${PADM_PACKAGE_COMMAND_CONTEXT[previousPid]}" ]]; then
        padmStopCommandGroup "${padmPackagePid}"
    fi
    if [[ -f "${PADM_PACKAGE_COMMAND_CONTEXT[progressFile]}" ]]; then
        cat "${PADM_PACKAGE_COMMAND_CONTEXT[progressFile]}" >>"${PADM_PACKAGE_COMMAND_CONTEXT[logFile]}"
        rm -f "${PADM_PACKAGE_COMMAND_CONTEXT[progressFile]}"
    fi
}

runPackageCommandWithProgress() {
    local title=$1
    local timeoutSeconds=$2
    local commandString=$3
    local logFile=$4
    local progressFile="${logFile}.progress"
    local progressTitle
    local lastLogLine=
    local staleLogCount=0
    local currentLogLine=
    local status=0

    nextInstallProgressTitle "${title}"
    progressTitle=${PADM_INSTALL_PROGRESS_TITLE}
    printInstallProgressLine "${progressTitle} 正在执行；完整日志：${logFile}"
    rm -f "${progressFile}"
    local -A PADM_PACKAGE_COMMAND_CONTEXT=(
        [active]=true [pid]= [previousPid]="${!:-}" [progressFile]="${progressFile}" [logFile]="${logFile}"
    )
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    padmRegisterExitRollback stopPackageCommandWithProgress
    local packageMonitor=
    [[ $- != *m* ]] || packageMonitor=1
    # Bash 原生成组，超时预算不依赖外部工具，也能收回忽略 TERM 的命令。
    set -m
    bash -lc "${commandString}" </dev/null >"${progressFile}" 2>&1 &
    local commandPid=$!
    PADM_PACKAGE_COMMAND_CONTEXT[pid]=${commandPid}
    [[ -n "${packageMonitor}" ]] || set +m
    local elapsed=0
    while kill -0 "${commandPid}" >/dev/null 2>&1; do
        sleep 1
        elapsed=$((elapsed + 1))
        if [[ ${elapsed} -ge ${timeoutSeconds} ]] && kill -0 "${commandPid}" >/dev/null 2>&1; then
            padmStopCommandGroup "${commandPid}"
            status=124
            break
        fi
        [[ $((elapsed % 10)) -eq 0 ]] || continue
        if [[ -s "${progressFile}" ]]; then
            currentLogLine=$(tail -n 1 "${progressFile}")
            if [[ "${currentLogLine}" == "${lastLogLine}" ]]; then
                staleLogCount=$((staleLogCount + 1))
            else
                staleLogCount=0
                lastLogLine=${currentLogLine}
            fi
            if [[ ${staleLogCount} -ge 6 ]]; then
                printInstallProgressLine "${progressTitle} 已执行 ${elapsed}s；日志 60s 未变化，可能卡住：${currentLogLine}"
            else
                printInstallProgressLine "${progressTitle} 已执行 ${elapsed}s；最新日志：${currentLogLine}"
            fi
        elif [[ ${elapsed} -ge 120 ]]; then
            printInstallProgressLine "${progressTitle} 已执行 ${elapsed}s；最新日志：暂无输出，请查看 ${logFile} 或检查 apt/yum 锁和软件源网络"
        else
            printInstallProgressLine "${progressTitle} 已执行 ${elapsed}s；最新日志：暂无输出"
        fi
    done

    [[ ${status} -ne 0 ]] || wait "${commandPid}" || {
        status=$?
        padmStopCommandGroup "${commandPid}"
    }
    PADM_PACKAGE_COMMAND_CONTEXT[active]=false
    unset "PADM_EXIT_ROLLBACKS[$((${#PADM_EXIT_ROLLBACKS[@]} - 1))]"
    cat "${progressFile}" >>"${logFile}"
    if [[ ${status} -eq 124 ]]; then
        if [[ -s "${progressFile}" ]]; then
            printInstallProgressLine "${progressTitle} 超时退出；最后日志：$(tail -n 1 "${progressFile}")"
        else
            printInstallProgressLine "${progressTitle} 超时退出；未产生安装日志"
        fi
    fi
    rm -f "${progressFile}"
    return ${status}
}

allPackagesInstalled() {
    local packageName

    for packageName in "$@"; do
        packageInstalled "${packageName}" || return 1
    done
    return 0
}

allPackagesConfigured() {
    local packageName packageStatus

    # 已有包记录用于回滚归属，跳过安装或恢复成功还需确认包已配置完成。
    for packageName in "$@"; do
        if [[ "${packageManager}" == "apt" ]]; then
            packageStatus=$(dpkg-query -W -f='${Status}' "${packageName}" 2>/dev/null) || return 1
            [[ "${packageStatus}" == *" ok installed" ]] || return 1
        else
            packageInstalled "${packageName}" || return 1
        fi
    done
    return 0
}

recoverAptInstallAfterTimeout() {
    local displayName=$1
    local recoverLog
    local recoverCommand
    shift

    [[ "${packageManager}" == "apt" ]] || return 1
    allPackagesInstalled "$@" || return 1
    recoverLog=$(adapterInstallLogRecoverPath) || return 1
    padmEnsureSafeDirectory "$(dirname -- "${recoverLog}")" || return 1
    printf -v recoverCommand 'DEBIAN_FRONTEND=noninteractive dpkg --configure -a >"%s" 2>&1' "${recoverLog}"

    statusCard "${displayName}安装收尾" "软件包已安装，apt/dpkg 收尾阶段可能卡住，正在尝试恢复"
    pkill -TERM -x mandb >/dev/null 2>&1 || true
    runWithTimeout 120 "${recoverCommand}" || {
        statusCard "${displayName}安装收尾" "dpkg 收尾失败，日志：${recoverLog}"
        return 1
    }
    allPackagesConfigured "$@" || return 1
    statusCard "${displayName}安装收尾" "dpkg 收尾完成，继续后续流程"
    return 0
}

diagnosePackageInstallFailure() {
    local installLog
    if [[ "${packageManager}" != "apt" ]]; then
        return 0
    fi
    installLog=$(adapterInstallLogPath 2>/dev/null || printf '%s\n' "${PADM_INSTALL_LOG:-/etc/padm/install.log}")

    statusCard "软件包安装排障" \
        "可查看日志：${installLog}" \
        "可检查锁：lsof /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/cache/apt/archives/lock" \
        "可检查未完成配置：dpkg --audit" \
        "若卡在 man-db trigger：ps -ef | grep '[m]andb\\|[d]pkg\\|[a]pt'"
}

installPackageTracked() {
    local displayName=$1
    shift
    local upgradePackage=false
    if [[ "${1:-}" == --upgrade ]]; then
        upgradePackage=true
        shift
    fi
    local packages=("$@")
    local missingPackagesFile
    local installLog

    local packageTimeout=300

    installLog=$(adapterInstallLogPath) || failPackageInstallTransaction "${displayName}安装日志路径异常"
    padmEnsureSafeDirectory "$(dirname -- "${installLog}")" || failPackageInstallTransaction "${displayName}安装日志目录创建失败"
    padmCreateTempPath missingPackagesFile "$(adapterTmpPath padm-packages.XXXXXX)" || failPackageInstallTransaction "${displayName}安装状态记录失败"
    writeMissingPackages "${missingPackagesFile}" "${packages[@]}" || { padmRemoveCleanupPath "${missingPackagesFile}"; failPackageInstallTransaction "${displayName}安装状态记录失败"; }
    if [[ "${upgradePackage}" != true && ! -s "${missingPackagesFile}" ]] && allPackagesConfigured "${packages[@]}"; then
        padmRemoveCleanupPath "${missingPackagesFile}"
        return 0
    fi
    [[ "${packageManager}" == "apt" && -s "${missingPackagesFile}" ]] && packageTimeout=900

    local packageInstallType=${installType}
    [[ "${upgradePackage}" != true || "${packageManager}" != apk ]] || packageInstallType+=' --upgrade'
    PADM_PACKAGE_PENDING_FILE=${missingPackagesFile}
    runPackageCommandWithProgress "安装${displayName}" "${packageTimeout}" "${packageInstallType} ${packages[*]}" "${installLog}" || {
        if recoverAptInstallAfterTimeout "${displayName}" "${packages[@]}"; then
            :
        else
            trackInstalledPackagesFromFile "${missingPackagesFile}"
            diagnosePackageInstallFailure
            failPackageInstallTransaction "${displayName}安装失败"
        fi
    }
    trackInstalledPackagesFromFile "${missingPackagesFile}"
}

installOptionalPackageTracked() {
    local displayName=$1
    shift
    local packages=("$@")
    local missingPackagesFile
    local installLog

    local packageTimeout=300

    installLog=$(adapterInstallLogPath) || return 1
    padmEnsureSafeDirectory "$(dirname -- "${installLog}")" || return 1
    padmCreateTempPath missingPackagesFile "$(adapterTmpPath padm-packages.XXXXXX)" || return 1
    writeMissingPackages "${missingPackagesFile}" "${packages[@]}" || { padmRemoveCleanupPath "${missingPackagesFile}"; return 1; }
    if [[ ! -s "${missingPackagesFile}" ]] && allPackagesConfigured "${packages[@]}"; then
        padmRemoveCleanupPath "${missingPackagesFile}"
        return 0
    fi
    [[ "${packageManager}" == "apt" && -s "${missingPackagesFile}" ]] && packageTimeout=900

    PADM_PACKAGE_PENDING_FILE=${missingPackagesFile}
    if ! runPackageCommandWithProgress "安装${displayName}" "${packageTimeout}" "${installType} ${packages[*]}" "${installLog}"; then
        recoverAptInstallAfterTimeout "${displayName}" "${packages[@]}" || {
            trackInstalledPackagesFromFile "${missingPackagesFile}"
            diagnosePackageInstallFailure
            return 1
        }
    fi
    trackInstalledPackagesFromFile "${missingPackagesFile}"
}

collectMissingStaticSitePackages() {
    local -n staticSitePackages=$1
    staticSitePackages=()
    realpath -m -- / >/dev/null 2>&1 || staticSitePackages+=(coreutils)
    find /dev/null -maxdepth 0 -regextype posix-extended -readable -executable \
        -links +1 -printf '' >/dev/null 2>&1 || staticSitePackages+=(findutils)
}

collectMissingBasePackages() {
    local -n packages=$1
    collectMissingStaticSitePackages "$1"

    ! command -v sudo >/dev/null 2>&1 && packages+=(sudo)
    ! command -v wget >/dev/null 2>&1 && packages+=(wget)
    ! command -v curl >/dev/null 2>&1 && packages+=(curl)
    ! command -v unzip >/dev/null 2>&1 && packages+=(unzip)
    ! command -v socat >/dev/null 2>&1 && packages+=(socat)
    ! command -v tar >/dev/null 2>&1 && packages+=(tar)
    if ! command -v crontab >/dev/null 2>&1; then
        if [[ "${release}" == "ubuntu" || "${release}" == "debian" ]]; then
            packages+=(cron)
        else
            packages+=(crontabs)
        fi
    fi
    ! command -v jq >/dev/null 2>&1 && packages+=(jq)
    ! command -v ld >/dev/null 2>&1 && packages+=(binutils)
    ! command -v openssl >/dev/null 2>&1 && packages+=(openssl)
    if ! command -v ping6 >/dev/null 2>&1 && ! command -v ping >/dev/null 2>&1; then
        if [[ "${release}" == "centos" ]]; then
            packages+=(iputils)
        else
            packages+=(inetutils-ping)
        fi
    fi
    if ! command -v lsb_release >/dev/null 2>&1; then
        if [[ "${release}" == "ubuntu" || "${release}" == "debian" || "${release}" != "centos" ]]; then
            packages+=(lsb-release)
        fi
    fi
    ! command -v lsof >/dev/null 2>&1 && packages+=(lsof)
    if ! command -v dig >/dev/null 2>&1; then
        if [[ "${packageManager}" == "apt" ]]; then
            packages+=(dnsutils)
        elif [[ "${packageManager}" == "yum" ]]; then
            packages+=(bind-utils)
        elif [[ "${packageManager}" == "apk" ]]; then
            packages+=(bind-tools)
        fi
    fi
    if ! command -v iptables-save >/dev/null 2>&1; then
        if [[ "${packageManager}" == "apt" ]]; then
            packages+=(iptables)
        elif [[ "${packageManager}" == "yum" ]]; then
            packages+=(iptables)
            [[ "${centosVersion:-}" != "10" ]] && packages+=(iptables-legacy)
        elif [[ "${packageManager}" == "apk" ]]; then
            packages+=(iptables)
        fi
    fi

    return 0
}

installBasePackages() {
    local missingBasePackages=()
    collectMissingBasePackages missingBasePackages
    [[ ${#missingBasePackages[@]} -eq 0 ]] && return 0
    installPackageTracked "基础工具" "${missingBasePackages[@]}"
}

acmeInstallIsComplete() {
    local acmeDir
    acmeDir=$(acmeSafeHomeDir) || return 1
    acmeExecutable >/dev/null || return 1
    [[ -s "${acmeDir}/dnsapi/dns_cf.sh" && -s "${acmeDir}/dnsapi/dns_ali.sh" ]]
}

installAcmeTool() {
    acmeInstallIsComplete && return 0
    acmeInstallTargetIsSafe || { errorCard "acme.sh 安装目标路径、所有者或权限异常"; return 1; }
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    beginPackageInstallTransaction
    local packageTransactionOwner=${PADM_PACKAGE_TRANSACTION_STARTED}
    local acmeArchive
    local acmeDownloadArchive
    local acmeHomeDirPath
    local acmeBackupDir
    local acmeTmpDir
    local acmeSourceDir
    local acmeScriptRef
    local acmeArchiveUrl

    successCard "安装acme.sh"
    acmeHomeDirPath=$(acmeSafeHomeDir) || failPackageInstallTransaction "acme目录路径异常"
    adapterCreateManagedRollbackBackup acmeBackupDir "${acmeHomeDirPath}" || failPackageInstallTransaction "acme目录备份失败"
    adapterRegisterPackageManagedRollback "${acmeBackupDir}"
    local PADM_ACME_INSTALL_BACKUP=${acmeBackupDir}
    padmCreateTmpRootPath acmeTmpDir padm-tls.XXXXXX -d || failPackageInstallTransaction "acme安装脚本临时目录创建失败"
    acmeArchive="${acmeTmpDir}/acme.tar.gz"
    padmCreateTempPath acmeDownloadArchive "${acmeTmpDir}/acme.tar.gz.download.XXXXXX" || { padmRemoveCleanupPath "${acmeTmpDir}"; failPackageInstallTransaction "acme安装包临时文件创建失败"; }
    padmCaptureCancelableCommand acmeScriptRef resolveGitHubCommitRef acmesh-official/acme.sh master || { padmRemoveCleanupPath "${acmeTmpDir}"; failPackageInstallTransaction "acme安装脚本最新提交解析失败"; }
    acmeArchiveUrl="https://github.com/acmesh-official/acme.sh/archive/${acmeScriptRef}.tar.gz"
    if downloadUrlToFileBounded "${acmeArchiveUrl}" "${acmeDownloadArchive}" 5242880 120 &&
        [[ -s "${acmeDownloadArchive}" ]] && validateCoreTarArchive "${acmeDownloadArchive}"; then
        if ! mv "${acmeDownloadArchive}" "${acmeArchive}"; then
            padmRemoveCleanupPath "${acmeTmpDir}"
            failPackageInstallTransaction "acme安装包提交失败"
        fi
        padmForgetCleanupPath "${acmeDownloadArchive}"
    else
        padmRemoveCleanupPath "${acmeTmpDir}"
        failPackageInstallTransaction "acme安装包下载或校验失败"
    fi
    acmeSourceDir="${acmeTmpDir}/acme.sh-${acmeScriptRef}"
    if ! tar -xzf "${acmeArchive}" -C "${acmeTmpDir}" >/dev/null 2>&1 ||
        ! coreExtractedFileIsRegular "${acmeSourceDir}/acme.sh" ||
        ! coreExtractedFileIsRegular "${acmeSourceDir}/dnsapi/dns_cf.sh" ||
        ! coreExtractedFileIsRegular "${acmeSourceDir}/dnsapi/dns_ali.sh" ||
        ! grep -q '^#!/usr/bin/env sh' "${acmeSourceDir}/acme.sh" || ! sh -n "${acmeSourceDir}/acme.sh"; then
        padmRemoveCleanupPath "${acmeTmpDir}"
        failPackageInstallTransaction "acme安装包解压或校验失败"
    fi
    runWithTimeout 600 "cd \"${acmeSourceDir}\" && sh ./acme.sh --install >/etc/padm/tls/acme.log 2>&1" || { padmRemoveCleanupPath "${acmeTmpDir}"; failPackageInstallTransaction "acme.sh安装失败"; }

    if ! acmeInstallIsComplete; then
        padmRemoveCleanupPath "${acmeTmpDir}"
        echoContent title "\n┌─ acme.sh 安装失败 ─────────────────────────────────"
        menuLine "安装日志：/etc/padm/tls/acme.log"
        menuClose
        tail -n 100 /etc/padm/tls/acme.log
        echoContent title "\n┌─ acme.sh 安装排障 ─────────────────────────────────"
        menuLine "获取 GitHub 文件失败时，请等待 GitHub 恢复后重试：https://www.githubstatus.com/"
        menuLine "acme.sh 脚本异常时，可查看 https://github.com/acmesh-official/acme.sh/issues"
        menuLine "纯 IPv6 机器请设置 NAT64；如仍不可用，请尝试更换其他 NAT64"
        menuLine "可尝试写入 NAT64 DNS："
        menuLine "sed -i \"1i\\nameserver 2a00:1098:2b::1\\nnameserver 2a00:1098:2c::1\\nnameserver 2a01:4f8:c2c:123f::1\\nnameserver 2a01:4f9:c010:3f02::1\" /etc/resolv.conf"
        menuClose
        failPackageInstallTransaction "acme.sh安装结果校验失败"
    fi
    padmRemoveCleanupPath "${acmeTmpDir}"
    endPackageInstallTransaction "${packageTransactionOwner}"
}

# 检查二进制能否运行，不读取或修改 Nginx 配置。
checkNginxExecutable() {
    local output
    if output=$(LC_ALL=C nginx -v 2>&1); then
        return 0
    fi
    if [[ "${output}" == *'CPU ISA level is lower than required'* ]]; then
        errorCard "Nginx 所需 CPU 指令集不可用" "请切换到当前发行版提供的 Nginx 软件包，然后重试"
    else
        errorCard "Nginx 无法执行" "${output}"
    fi
    return 1
}

# 安装工具包
installTools() {
    padmAssertNativeInstallAllowed || return 1
    local needsLocalCertificate=false
    if [[ -z "${selectCustomInstallType}" ]] || protocolSelectionNeedsLocalCertificate "${selectCustomInstallType}"; then
        needsLocalCertificate=true
    fi
    if [[ "${needsLocalCertificate}" == true ]] && ! acmeInstallTargetIsSafe; then
        errorCard "acme.sh 安装目标路径、所有者或权限异常"
        return 1
    fi
    progressCard "$1" "安装工具"
    if ! protocolSelectionSkipsNginx "${selectCustomInstallType}" && command -v nginx >/dev/null 2>&1; then
        checkNginxExecutable || return 1
    fi
    local reinstallNginx=false nginxReinstallChoice=
    if { [[ -z "${selectCustomInstallType}" && "${selectCoreType:-1}" == 1 ]] ||
        protocolSelectionHasAny "${selectCustomInstallType}" 24 25; } && command -v nginx >/dev/null 2>&1; then
        if ! nginxVersionAtLeast 1.14.0; then
            menuReadChoice nginx_grpc_reinstall "当前 Nginx 不支持 gRPC，是否重装？[y/N]:" nginxReinstallChoice true || return 1
            if [[ "$(normalizeYesNo "${nginxReinstallChoice}")" != "y" ]]; then
                coreCancelledStatusCard "未重装 Nginx，本次安装未继续"
                return 1
            fi
            reinstallNginx=true
        fi
    fi

    local missingBasePackages=() needsPackagePreparation=false aptAudit=
    collectMissingBasePackages missingBasePackages
    if [[ ${#missingBasePackages[@]} -gt 0 || "${reinstallNginx}" == true ]] ||
        { ! protocolSelectionSkipsNginx "${selectCustomInstallType}" && ! command -v nginx >/dev/null 2>&1; }; then
        needsPackagePreparation=true
    fi
    # 依赖可复用时不等锁或刷新源；apt 半配置仍走原恢复流程。
    if [[ "${needsPackagePreparation}" != true && "${packageManager}" == apt ]]; then
        if ! padmCaptureCancelableCommand aptAudit dpkg --audit || [[ -n "${aptAudit}" ]]; then
            needsPackagePreparation=true
        fi
    fi

    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    beginPackageInstallTransaction
    local packageTransactionOwner=${PADM_PACKAGE_TRANSACTION_STARTED}

    local PADM_INSTALL_STEP_INDEX PADM_INSTALL_STEP_TOTAL PADM_INSTALL_PROGRESS_TITLE
    initInstallProgress "${reinstallNginx}" "${needsPackagePreparation}"
    successCard "检查、安装工具依赖【新机器会很慢，请根据工具依赖进度判断是否仍在执行】"

    local installLog
    installLog=$(adapterInstallLogPath) || failPackageInstallTransaction "安装日志路径异常"
    padmEnsureSafeDirectory "$(dirname -- "${installLog}")" || failPackageInstallTransaction "安装日志目录创建失败"
    : >"${installLog}"
    if [[ "${needsPackagePreparation}" == true ]]; then
        waitAptProcess || failPackageInstallTransaction "等待 apt/dpkg 锁释放失败"
        if [[ "${release}" == "ubuntu" || "${release}" == "debian" ]]; then
            runWithTimeout 120 "dpkg --configure -a" || {
                diagnosePackageInstallFailure
                failPackageInstallTransaction "dpkg 状态修复失败"
            }
        fi
        if [[ "${rhelLike:-}" == "true" ]]; then
            statusCard "系统更新" "RHEL-like/Fedora 基础安装跳过全量系统更新，仅安装所需依赖"
        else
            runPackageCommandWithProgress "检查、安装更新" 600 "${upgrade}" "${installLog}" || {
                if [[ "${packageManager}" == "apt" ]] &&
                    grep -qE "^E: Repository .+ changed its '.+' value from " "${installLog}"; then
                    runWithTimeout 300 "${updateReleaseInfoChange} >/dev/null 2>&1" || {
                        diagnosePackageInstallFailure
                        failPackageInstallTransaction "系统软件源 release 信息刷新失败"
                    }
                else
                    diagnosePackageInstallFailure
                    failPackageInstallTransaction "系统软件源刷新失败"
                fi
            }
        fi
    fi

    if [[ "${rhelLike:-}" == "true" ]]; then
        statusCard "EPEL 仓库" "基础安装不启用 EPEL，避免第三方仓库元数据超时影响安装"
    fi

    installBasePackages
    if [[ -n "${2:-}" ]] && ! checkHysteria2InstallDNS "$2"; then
        endPackageInstallTransaction "${packageTransactionOwner}"
        return 1
    fi

    if ! command -v qrencode >/dev/null 2>&1; then
        if [[ "${packageManager}" == "yum" ]]; then
            statusCard "安装qrencode" "默认仓库未提供 qrencode，跳过本地二维码输出"
        else
            successCard "安装qrencode"
            if ! installOptionalPackageTracked "qrencode" qrencode; then
                warnCard "qrencode 安装失败，跳过本地二维码输出；不影响节点安装和订阅链接"
            fi
        fi
    fi

    if protocolSelectionSkipsNginx "${selectCustomInstallType}"; then
        successCard "检测到无需依赖Nginx的服务，跳过安装"
    else
        if [[ "${reinstallNginx}" == "true" ]] || ! command -v nginx >/dev/null 2>&1; then
            successCard "安装nginx"
            installNginxTools "${reinstallNginx}" || failPackageInstallTransaction "Nginx安装失败"
        fi
    fi

    if [[ "${needsLocalCertificate}" != true ]]; then
        successCard "检测到无需依赖本机 TLS 证书的服务，跳过安装 acme.sh"
    else
        installAcmeTool || failPackageInstallTransaction "acme.sh 工具准备失败"
    fi

    endPackageInstallTransaction "${packageTransactionOwner}"
}

# 开机启动
bootStartup() {
    local serviceName=$1
    if [[ "${release}" == "alpine" ]]; then
        rc-update add "${serviceName}" default
    else
        systemctl daemon-reload && systemctl enable "${serviceName}"
    fi
}

# glibc 探测来宾实际可用的指令集和操作系统支持。
nginxCpuSupportsX86_64V3() {
    local loaderInfo
    loaderInfo=$(LC_ALL=C /lib64/ld-linux-x86-64.so.2 --help 2>/dev/null) || return 1
    [[ "${loaderInfo}" == *'x86-64-v3 (supported, searched)'* ]]
}

# 安装 Nginx
installNginxTools() {
    local upgradeNginx=${1:-false}
    local useDistroNginx=false
    local PADM_EXIT_ROLLBACK_OWNER=${PADM_EXIT_ROLLBACK_OWNER:-}
    local -a PADM_EXIT_ROLLBACKS=("${PADM_EXIT_ROLLBACKS[@]}")
    beginPackageInstallTransaction
    local packageTransactionOwner=${PADM_PACKAGE_TRANSACTION_STARTED}

    if [[ "${release}" == "debian" || "${release}" == "ubuntu" ]]; then
        installPackageTracked "Nginx依赖" gnupg2 ca-certificates lsb-release || return 1
        local nginxRepoCodename nginxRepoLine
        local nginxKeyringFile nginxRepoTarget nginxPinTarget repoBackupDir
        nginxRepoCodename=$(lsb_release -cs)
        nginxRepoTarget=$(adapterNginxAptRepoFile)
        printf -v nginxRepoLine 'deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/mainline/%s %s nginx' "${release}" "${nginxRepoCodename}"
        # nginx.org 的 Ubuntu 26.04 amd64 包要求 x86-64-v3。
        if [[ "${release}" == ubuntu && "${nginxRepoCodename}" == resolute && "$(dpkg --print-architecture)" == amd64 ]] &&
            ! nginxCpuSupportsX86_64V3; then
            useDistroNginx=true
            statusCard "Nginx 源" "当前 CPU 缺少 x86-64-v3 指令集支持，使用 Ubuntu 软件源"
            # 文件内容与 PADM 生成的源完全一致时，才停用残留的上游源。
            if [[ -f "${nginxRepoTarget}" && ! -L "${nginxRepoTarget}" && "$(<"${nginxRepoTarget}")" == "${nginxRepoLine}" ]]; then
                adapterCreateManagedRollbackBackup repoBackupDir "${nginxRepoTarget}" || failPackageInstallTransaction "Nginx apt 源备份失败"
                adapterRegisterPackageManagedRollback "${repoBackupDir}"
                removeManagedFileIfPresent "${nginxRepoTarget}" || failPackageInstallTransaction "停用不兼容的 Nginx apt 源失败"
                refreshAptAfterRepoChange || failPackageInstallTransaction "Nginx apt 源刷新失败"
            fi
            # 新装同样可能被用户自建的源或 pin 引向不兼容包，必须在安装前拒绝。
            local nginxAptPolicy
            nginxAptPolicy=$(LC_ALL=C apt-cache policy nginx) || failPackageInstallTransaction "无法检查 Nginx apt 软件源"
            if [[ "${nginxAptPolicy}" =~ https?://([[:alnum:]-]+\.)*nginx\.org(/|:|[[:space:]]|$) ]]; then
                failPackageInstallTransaction "仍有已启用的 nginx.org 软件源，请停用后再安装 Nginx"
            fi
        elif curl -fsSL --connect-timeout 10 --max-time 30 --max-filesize 1048576 "https://nginx.org/packages/mainline/${release}/dists/${nginxRepoCodename}/Release" >/dev/null 2>&1; then
            nginxKeyringFile=$(adapterNginxAptKeyringFile)
            nginxPinTarget=$(adapterNginxAptPinFile)
            adapterCreateManagedRollbackBackup repoBackupDir "${nginxKeyringFile}" "${nginxRepoTarget}" "${nginxPinTarget}" || failPackageInstallTransaction "Nginx apt 源备份失败"
            adapterRegisterPackageManagedRollback "${repoBackupDir}"
            installAptKeyringFromUrl "${PADM_NGINX_SIGNING_KEY_URL}" "${nginxKeyringFile}" Nginx "${PADM_NGINX_SIGNING_KEY_SHA256}"
            local repoFile
            padmCreateTempPath repoFile "$(adapterNginxRepoTemplate)" || failPackageInstallTransaction "Nginx apt 源临时文件创建失败"
            printf '%s\n' "${nginxRepoLine}" >"${repoFile}"
            commitRepoFile "${repoFile}" "${nginxRepoTarget}" || failPackageInstallTransaction "Nginx apt 源提交失败"
            local pinFile
            padmCreateTempPath pinFile "$(adapterNginxPinTemplate)" || failPackageInstallTransaction "Nginx apt pin 临时文件创建失败"
            printf 'Package: *\nPin: origin nginx.org\nPin: release o=nginx\nPin-Priority: 900\n\n' >"${pinFile}"
            commitRepoFile "${pinFile}" "${nginxPinTarget}" || failPackageInstallTransaction "Nginx apt pin 配置提交失败"
            refreshAptAfterRepoChange || failPackageInstallTransaction "Nginx apt 源刷新失败"
        fi

    elif [[ "${release}" == "centos" ]]; then
        installPackageTracked "yum-utils" yum-utils || return 1
        local yumReposDir=${PADM_YUM_REPOS_DIR:-/etc/yum.repos.d}
        local repoFile repoBackupDir nginxRepoTarget nginxRpmKeyTarget
        nginxRepoTarget=$(adapterNginxYumRepoFile "${yumReposDir}")
        nginxRpmKeyTarget=$(adapterNginxRpmKeyFile)
        adapterCreateManagedRollbackBackup repoBackupDir "${nginxRepoTarget}" "${nginxRpmKeyTarget}" || failPackageInstallTransaction "Nginx yum 源备份失败"
        adapterRegisterPackageManagedRollback "${repoBackupDir}"
        installVerifiedSigningKeyFile "${PADM_NGINX_SIGNING_KEY_URL}" "${nginxRpmKeyTarget}" Nginx "${PADM_NGINX_SIGNING_KEY_SHA256}"
        padmCreateTempPath repoFile "$(adapterNginxYumRepoTemplate)" || failPackageInstallTransaction "Nginx yum 源临时文件创建失败"
        cat <<EOF >"${repoFile}"
[nginx-stable]
name=nginx stable repo
baseurl=https://nginx.org/packages/centos/\$releasever/\$basearch/
gpgcheck=1
enabled=1
gpgkey=file://${nginxRpmKeyTarget}
module_hotfixes=true

[nginx-mainline]
name=nginx mainline repo
baseurl=https://nginx.org/packages/mainline/centos/\$releasever/\$basearch/
gpgcheck=1
enabled=0
gpgkey=file://${nginxRpmKeyTarget}
module_hotfixes=true
EOF
        mkdir -p "${yumReposDir}" || failPackageInstallTransaction "Nginx yum 源目录创建失败"
        commitRepoFile "${repoFile}" "${nginxRepoTarget}" || failPackageInstallTransaction "Nginx yum 源提交失败"
        sudo yum-config-manager --enable nginx-mainline >/dev/null 2>&1 || failPackageInstallTransaction "Nginx yum mainline 源启用失败"
    elif [[ "${release}" == "fedora" ]]; then
        statusCard "Nginx 源" "nginx.org 未提供 Fedora ${centosVersion} 仓库，使用系统默认仓库安装 Nginx"
    elif [[ "${release}" == "alpine" ]]; then
        local defaultNginxConf
        local repoBackupDir
        defaultNginxConf=$(nginxConfigFilePath default.conf) || failPackageInstallTransaction "Nginx 默认配置路径异常"
        adapterCreateManagedRollbackBackup repoBackupDir "${defaultNginxConf}" || failPackageInstallTransaction "Nginx 默认配置备份失败"
        adapterRegisterPackageManagedRollback "${repoBackupDir}"
        rm -f -- "${defaultNginxConf}" || failPackageInstallTransaction "Nginx 默认配置删除失败"
    fi
    local -a nginxPackages=(nginx)
    [[ "${upgradeNginx}" != true ]] || nginxPackages=(--upgrade nginx)
    # Ubuntu 将 stream 拆为独立模块，回退后仍需支持 Reality 443 共存。
    [[ "${useDistroNginx}" != true ]] || nginxPackages+=(libnginx-mod-stream)
    installPackageTracked "nginx" "${nginxPackages[@]}" || return 1
    if [[ "${useDistroNginx}" == true ]] && ! checkNginxExecutable; then
        failPackageInstallTransaction "Nginx 安装结果校验失败，请检查 nginx.org 软件源和 APT 优先级"
    fi
    if [[ "${upgradeNginx}" == true ]] && ! nginxVersionAtLeast 1.14.0; then
        failPackageInstallTransaction "Nginx更新后仍不支持gRPC"
    fi
    if nginxServiceInstalled; then
        bootStartup nginx || failPackageInstallTransaction "Nginx开机自启配置失败"
    else
        statusCard "Nginx 开机自启" "未发现 nginx systemd unit，跳过开机自启配置"
    fi
    endPackageInstallTransaction "${packageTransactionOwner}"
}
