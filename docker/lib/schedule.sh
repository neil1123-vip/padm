#!/usr/bin/env bash

if [[ "${PADM_DOCKER_SCHEDULE_LOADED:-}" == 1 ]]; then
    return 0 2>/dev/null || exit 0
fi
PADM_DOCKER_SCHEDULE_LOADED=1

DOCKER_MAINTENANCE_JOB=
DOCKER_MAINTENANCE_SNAPSHOT=
DOCKER_MAINTENANCE_CHANGED=0
DOCKER_MAINTENANCE_KEEP_SERVICE=0

readonly PADM_DOCKER_RENEWAL_SCHEDULE_VERSION=2
readonly PADM_DOCKER_RENEWAL_CALENDAR='*-*-* 03,09,15,21:17:00'
readonly PADM_DOCKER_RENEWAL_CRON='17 3,9,15,21 * * *'
readonly PADM_DOCKER_RENEWAL_TIMER_DESCRIPTION='Check padm Docker TLS renewal every six hours'
readonly PADM_DOCKER_RENEWAL_LEGACY_CALENDAR='*-*-* 03:17:00'
readonly PADM_DOCKER_RENEWAL_LEGACY_CRON='17 3 * * *'
readonly PADM_DOCKER_RENEWAL_LEGACY_TIMER_DESCRIPTION='Renew padm Docker TLS daily'

dockerRenewalScheduleBundleVersion() {
    local scheduleFile=$1/docker/lib/schedule.sh
    # 旧进程只接受每日 cron。切换 bundle 时按目标声明选择可识别的模板。
    if [[ -f "${scheduleFile}" && ! -L "${scheduleFile}" ]] &&
        grep -qxF 'readonly PADM_DOCKER_RENEWAL_SCHEDULE_VERSION=2' "${scheduleFile}"; then
        printf '2\n'
    else
        printf '1\n'
    fi
}

dockerMaintenanceScheduleRestore() {
    local snapshot=$1 unitDir=$2 systemdReady=$3 timerEnabled=$4 timerActive=$5 job=$6 file failed=0
    local keepService=${7:-0} recoveryRoot=${8:-}
    case "${job}" in renewal|geo|traffic|control-log|control-sync|reality-monitor) ;; *) return 1 ;; esac
    if [[ "${systemdReady}" == 1 ]]; then
        [[ ! -f "${unitDir}/padm-docker-${job}.timer" ]] ||
            systemctl disable --now "padm-docker-${job}.timer" >/dev/null 2>&1 || return 1
        if [[ "${keepService}" != 1 ]]; then
            [[ ! -f "${unitDir}/padm-docker-${job}.service" ]] ||
                systemctl stop "padm-docker-${job}.service" >/dev/null 2>&1 || return 1
        fi
    fi
    for file in "padm-docker-${job}.service" "padm-docker-${job}.timer"; do
        [[ "${job}:${keepService}:${file##*.}" != reality-monitor:1:service ]] || continue
        if [[ -n "${recoveryRoot}" ]]; then
            python3 -B "${DOCKER_LIB_DIR}/recovery.py" transaction-unit-publish \
                --root "${recoveryRoot}" --project "${PADM_DOCKER_PROJECT}" --job "${job}" \
                --kind "${file##*.}" --restore || failed=1
        elif [[ -f "${snapshot}/${file}" ]]; then
            install -m 0644 "${snapshot}/${file}" "${unitDir}/${file}" || failed=1
        else
            rm -f -- "${unitDir}/${file}" || failed=1
        fi
    done
    if [[ "${systemdReady}" == 1 ]]; then
        systemctl daemon-reload || failed=1
    fi
    if [[ "${timerEnabled}" == 1 ]]; then
        systemctl enable "padm-docker-${job}.timer" >/dev/null || failed=1
    fi
    if [[ "${systemdReady}" == 1 && "${timerActive}" == 1 ]]; then
        systemctl start "padm-docker-${job}.timer" >/dev/null || failed=1
    fi
    if [[ -f "${snapshot}/crontab" ]]; then
        crontab - <"${snapshot}/crontab" || failed=1
    fi
    [[ "${failed}" == 0 ]]
}

dockerRecoveryScheduleRestore() {
    local root=$1 schedule=$2 job=${3:-traffic} checkOnly=${4:-0} withGeo=${5:-0} withRenewal=${6:-0} snapshot
    local metadata unitDir systemdReady timerEnabled timerActive file target mode fragment dropIns
    local cli bashPath service timer legacyTimer cronLine geoLine= renewalLine= renewalLegacyLine=
    local currentCron savedCron currentOther savedOther renewalCommand
    local marker command calendar description timerDescription timeout timerOptions
    case "${job}" in
    traffic)
        marker='# padm-docker 流量采集'; command='traffic collect'
        calendar='*-*-* *:*:00'
        description='padm Docker traffic accounting'
        timerDescription='Collect padm Docker traffic every minute'
        timeout=90; timerOptions='AccuracySec=1s' ;;
    geo)
        marker='# padm-docker Geo 自动更新'; command='geo auto-update'
        calendar='*-*-* 01:35:00'
        description='padm Docker Xray Geo update'
        timerDescription='Update padm Docker Xray Geo daily'
        timeout=1800; timerOptions='RandomizedDelaySec=300' ;;
    renewal)
        marker='# padm-docker TLS 自动续期'; command='acme auto-renew'
        calendar=${PADM_DOCKER_RENEWAL_CALENDAR}
        description='padm Docker TLS renewal'
        timerDescription=${PADM_DOCKER_RENEWAL_TIMER_DESCRIPTION}
        timeout=1800; timerOptions='RandomizedDelaySec=300' ;;
    *) return 1 ;;
    esac
    [[ "${checkOnly}" == 0 || "${checkOnly}" == 1 ]] || return 1
    snapshot="${root}/.restore-pending/${job}-schedule"
    [[ "${schedule}" != null ]] || return 0
    metadata=$(jq -er '[.unit_dir,.systemd_ready,.timer_enabled,.timer_active] | @tsv' <<<"${schedule}") ||
        return 1
    IFS=$'\t' read -r unitDir systemdReady timerEnabled timerActive <<<"${metadata}" || return 1
    dockerTrafficSafePath "${root}" "${snapshot}" &&
        [[ -d "${snapshot}" && ! -L "${snapshot}" ]] || return 1
    if [[ -e "${unitDir}" || -L "${unitDir}" ]]; then
        [[ -d "${unitDir}" && ! -L "${unitDir}" && -O "${unitDir}" &&
            "$(cd -- "${unitDir}" && pwd -P)" == "${unitDir}" ]] || return 1
        mode=$(stat -c %a -- "${unitDir}") &&
            (( (8#${mode} & 022) == 0 )) || return 1
    else
        [[ "${systemdReady}" == 0 &&
            ! -e "${snapshot}/padm-docker-${job}.service" &&
            ! -e "${snapshot}/padm-docker-${job}.timer" ]] || return 1
    fi
    if [[ "${systemdReady}" == 1 ]]; then
        command -v systemctl >/dev/null 2>&1 &&
            systemctl show-environment >/dev/null 2>&1 || return 1
    elif command -v systemctl >/dev/null 2>&1 &&
        systemctl show-environment >/dev/null 2>&1; then
        return 1
    fi
    cli="${PADM_DOCKER_BIN_DIR:-/usr/local/bin}/padm-docker"
    bashPath=$(command -v bash) || return 1
    service=$(cat <<EOF
${marker}
# padm-docker root=${root}
[Unit]
Description=${description}
After=docker.service
[Service]
Type=oneshot
Environment=PADM_DOCKER_INSTALL_DIR=${root}
ExecStart=${bashPath} ${cli} ${command}
TimeoutStartSec=${timeout}
EOF
)
    timer=$(cat <<EOF
${marker}
# padm-docker root=${root}
[Unit]
Description=${timerDescription}
[Timer]
OnCalendar=${calendar}
${timerOptions}
Persistent=true
Unit=padm-docker-${job}.service
[Install]
WantedBy=timers.target
EOF
)
    if [[ "${job}" == renewal ]]; then
        legacyTimer=${timer/"OnCalendar=${calendar}"/"OnCalendar=${PADM_DOCKER_RENEWAL_LEGACY_CALENDAR}"}
        legacyTimer=${legacyTimer/"Description=${timerDescription}"/"Description=${PADM_DOCKER_RENEWAL_LEGACY_TIMER_DESCRIPTION}"}
    fi
    # 新进程恢复前先核对全部调度，不能用旧快照覆盖中断后新增的外部内容。
    for file in "padm-docker-${job}.service" "padm-docker-${job}.timer"; do
        target="${unitDir}/${file}"
        [[ ! -L "${target}" && ! -e "${target}.d" && ! -L "${target}.d" ]] || return 1
        if [[ "${systemdReady}" == 1 ]]; then
            fragment=$(systemctl show --property=FragmentPath --value "${file}" 2>/dev/null) || return 1
            [[ -z "${fragment}" || ( "${fragment}" == "${target}" && -f "${target}" ) ]] || return 1
            dropIns=$(systemctl show --property=DropInPaths --value "${file}" 2>/dev/null) || return 1
            [[ -z "${dropIns}" ]] || return 1
        fi
        [[ -e "${target}" ]] || continue
        [[ -f "${target}" && -O "${target}" && "$(stat -c %h -- "${target}")" == 1 ]] ||
            return 1
        mode=$(stat -c %a -- "${target}") &&
            (( (8#${mode} & ~8#644) == 0 )) || return 1
        if [[ -f "${snapshot}/${file}" ]] && cmp -s -- "${snapshot}/${file}" "${target}"; then
            continue
        fi
        if [[ "${file}" == *.service ]]; then
            printf '%s\n' "${service}" | cmp -s - "${target}" || return 1
        else
            printf '%s\n' "${timer}" | cmp -s - "${target}" ||
                { [[ "${job}" == renewal ]] && printf '%s\n' "${legacyTimer}" | cmp -s - "${target}"; } || return 1
        fi
    done
    if [[ -f "${snapshot}/crontab" ]]; then
        command -v crontab >/dev/null 2>&1 || return 1
        currentCron=$(dockerTrafficReadCrontab) || return 1
        savedCron=$(<"${snapshot}/crontab")
        cronLine="* * * * * PADM_DOCKER_INSTALL_DIR=${root} ${bashPath} ${cli} traffic collect # padm-docker-traffic"
        if [[ "${withGeo}" == 1 ]]; then
            geoLine="35 1 * * * PADM_DOCKER_INSTALL_DIR=${root} ${bashPath} ${cli} geo auto-update # padm-docker Geo 自动更新 root=${root}"
        fi
        if [[ "${withRenewal}" == 1 ]]; then
            renewalCommand="PADM_DOCKER_INSTALL_DIR=${root} ${bashPath} ${cli} acme auto-renew # padm-docker TLS 自动续期 root=${root}"
            renewalLine="${PADM_DOCKER_RENEWAL_CRON} ${renewalCommand}"
            renewalLegacyLine="${PADM_DOCKER_RENEWAL_LEGACY_CRON} ${renewalCommand}"
        fi
        currentOther=$(printf '%s\n' "${currentCron}" |
            awk -v owned="${cronLine}" -v geo="${geoLine}" \
                -v renewal="${renewalLine}" -v oldRenewal="${renewalLegacyLine}" \
                '$0 != owned && (geo == "" || $0 != geo) && (renewal == "" || ($0 != renewal && $0 != oldRenewal))') ||
            return 1
        savedOther=$(printf '%s\n' "${savedCron}" |
            awk -v owned="${cronLine}" -v geo="${geoLine}" \
                -v renewal="${renewalLine}" -v oldRenewal="${renewalLegacyLine}" \
                '$0 != owned && (geo == "" || $0 != geo) && (renewal == "" || ($0 != renewal && $0 != oldRenewal))') ||
            return 1
        [[ "${currentOther}" == "${savedOther}" ]] || return 1
    fi
    python3 -B "${DOCKER_LIB_DIR}/recovery.py" transaction-unit-check \
        --root "${root}" --project "${PADM_DOCKER_PROJECT}" --job "${job}" || return 1
    [[ "${checkOnly}" != 1 ]] || return 0
    dockerMaintenanceScheduleRestore "${snapshot}" "${unitDir}" "${systemdReady}" \
        "${timerEnabled}" "${timerActive}" "${job}" 0 "${root}"
}

dockerMaintenanceScheduleInterrupted() {
    local job=$1 snapshot=${DOCKER_MAINTENANCE_SNAPSHOT:-} root recoveryRoot=
    [[ -n "${snapshot}" && "${DOCKER_MAINTENANCE_JOB:-}" == "${job}" ]] || return 0
    root=$(dockerInstallRoot) || return 1
    if [[ "${DOCKER_MAINTENANCE_CHANGED:-0}" == 1 ]]; then
        if [[ ( "${job}" == traffic || "${job}" == geo || "${job}" == renewal ) && "${DOCKER_RECOVERY_STARTED:-0}" == 1 &&
            "${snapshot}" == "${root}/.restore-pending/${job}-source" ]]; then
            recoveryRoot=${root}
        fi
        dockerMaintenanceScheduleRestore "${snapshot}" "${DOCKER_MAINTENANCE_UNIT_DIR}" \
            "${DOCKER_MAINTENANCE_SYSTEMD_READY}" "${DOCKER_MAINTENANCE_TIMER_ENABLED}" \
            "${DOCKER_MAINTENANCE_TIMER_ACTIVE}" "${job}" "${DOCKER_MAINTENANCE_KEEP_SERVICE:-0}" \
            "${recoveryRoot}" || {
            dockerError "${job} 调度恢复失败，请检查: ${snapshot}"
            return 1
        }
    fi
    dockerRemoveManagedTree "${root}" "${snapshot}" || return 1
    DOCKER_MAINTENANCE_SNAPSHOT= DOCKER_MAINTENANCE_JOB= DOCKER_MAINTENANCE_CHANGED=0 \
        DOCKER_MAINTENANCE_KEEP_SERVICE=0
}

dockerMaintenanceScheduleCommit() {
    local job=$1
    [[ -z "${DOCKER_MAINTENANCE_SNAPSHOT:-}" || "${DOCKER_MAINTENANCE_JOB:-}" == "${job}" ]] || return 1
    # 登记与调度同时结束恢复窗口，TERM 不能只回退其中一份。
    case "${job}" in
    renewal) DOCKER_MAINTENANCE_CHANGED=0 DOCKER_RENEWAL_SWITCHED=0 ;;
    geo) DOCKER_MAINTENANCE_CHANGED=0 DOCKER_GEO_SWITCHED=0 ;;
    control-log) DOCKER_MAINTENANCE_CHANGED=0 DOCKER_CONTROL_LOG_SWITCHED=0 ;;
    control-sync) DOCKER_MAINTENANCE_CHANGED=0 DOCKER_CONTROL_SYNC_SCHEDULE_SWITCHED=0 ;;
    reality-monitor) DOCKER_MAINTENANCE_CHANGED=0 DOCKER_REALITY_MONITOR_SCHEDULE_HELD=0 ;;
    traffic) DOCKER_MAINTENANCE_CHANGED=0 ;;
    *) return 1 ;;
    esac
    dockerMaintenanceScheduleInterrupted "${job}"
}

dockerMaintenanceScheduleApply() {
    [[ "$#" == 2 || ( "$#" == 3 && "$1" == install && ( "$2" == reality-monitor || "$2" == renewal ) ) ]] || return 1
    local action=$1 job=$2 root cli bashPath sleepPath unitDir file fragment snapshot= cronText= cronLine cronLegacyLine line
    local marker cronMarker command calendar cronSchedule otherCronSchedule= description timerDescription expected legacyExpected
    local managedService= managedTimer= dropIns= loaded= prefix= backend=none active=false
    local serviceOptions otherCalendar otherDescription installedUnit
    local timeout=1800 timerOptions='RandomizedDelaySec=300' legacy=0 syncLegacy=0 keepService=0
    local systemdReady=0 cronReady=0 timerEnabled=0 timerActive=0 haveUnits=0 haveCron=0 recoverySnapshot=0
    local pendingDevice unitDevice
    local newInterval interval realityCronSuffix verifiedCronMarker= scheduleChanged=0
    local -A realityCron=() realityCalendar=() realityTimerDescription=()
    local -a unitCheck=()
    case "${action}" in install|remove) ;; check) [[ "${job}" == control-log || "${job}" == control-sync || "${job}" == reality-monitor || "${job}" == renewal ]] || return 1 ;; *) return 1 ;; esac
    case "${job}" in
    renewal)
        marker='# padm-docker TLS 自动续期'
        command='acme auto-renew'
        description='padm Docker TLS renewal'
        case "${3:-${PADM_DOCKER_RENEWAL_SCHEDULE_VERSION}}" in
        1)
            calendar=${PADM_DOCKER_RENEWAL_LEGACY_CALENDAR}
            cronSchedule=${PADM_DOCKER_RENEWAL_LEGACY_CRON}
            otherCronSchedule=${PADM_DOCKER_RENEWAL_CRON}
            timerDescription=${PADM_DOCKER_RENEWAL_LEGACY_TIMER_DESCRIPTION}
            otherCalendar=${PADM_DOCKER_RENEWAL_CALENDAR}
            otherDescription=${PADM_DOCKER_RENEWAL_TIMER_DESCRIPTION}
            ;;
        2)
            calendar=${PADM_DOCKER_RENEWAL_CALENDAR}
            cronSchedule=${PADM_DOCKER_RENEWAL_CRON}
            otherCronSchedule=${PADM_DOCKER_RENEWAL_LEGACY_CRON}
            timerDescription=${PADM_DOCKER_RENEWAL_TIMER_DESCRIPTION}
            otherCalendar=${PADM_DOCKER_RENEWAL_LEGACY_CALENDAR}
            otherDescription=${PADM_DOCKER_RENEWAL_LEGACY_TIMER_DESCRIPTION}
            ;;
        *) return 1 ;;
        esac
        ;;
    geo)
        marker='# padm-docker Geo 自动更新'
        command='geo auto-update'
        calendar='*-*-* 01:35:00'
        cronSchedule='35 1 * * *'
        description='padm Docker Xray Geo update'
        timerDescription='Update padm Docker Xray Geo daily'
        ;;
    traffic)
        marker='# padm-docker 流量采集'
        command='traffic collect'
        calendar='*-*-* *:*:00'
        cronSchedule='* * * * *'
        description='padm Docker traffic accounting'
        timerDescription='Collect padm Docker traffic every minute'
        timeout=90
        timerOptions='AccuracySec=1s'
        ;;
    control-log)
        marker='# padm-docker 控制认证日志自动轮转'
        command='control auto-log-rotate'
        calendar='*-*-* *:19:00'
        cronSchedule='19 * * * *'
        description='padm Docker control authentication log rotation'
        timerDescription='Check padm Docker control authentication log hourly'
        timeout=0
        ;;
    control-sync)
        marker='# padm-docker 被控账号自动同步'
        command='control auto-sync'
        calendar='*-*-* *:0/5:15'
        cronSchedule='*/5 * * * *'
        description='padm Docker controlled account synchronization'
        timerDescription='Synchronize padm Docker controlled accounts every five minutes'
        timeout=0
        timerOptions='AccuracySec=1s'
        ;;
    reality-monitor)
        marker='# padm-docker REALITY 自动检测'
        command='protocol target-monitor run'
        description='padm Docker REALITY target monitoring'
        timerOptions='AccuracySec=1s'
        ;;
    *) return 1 ;;
    esac
    [[ -z "${DOCKER_MAINTENANCE_SNAPSHOT:-}" ]] || return 1
    root=$(dockerInstallRoot) || return 1
    if [[ "${job}" == reality-monitor ]]; then
        newInterval=${3:-5}
        if [[ "${action}" != remove && "$#" == 2 ]]; then
            newInterval=$(dockerRealityMonitorInterval "${root}") || return 1
        fi
        dockerRealityMonitorIntervalValid "${newInterval}" || return 1
        for interval in 5 10 15 30; do
            realityCalendar[${interval}]="*-*-* *:0/${interval}:00"
            realityCron[${interval}]="*/${interval} * * * *"
        done
        realityCalendar[60]='*-*-* *:00:00' realityCron[60]='0 * * * *'
        for interval in "${!realityCalendar[@]}"; do
            realityTimerDescription[${interval}]="Check padm Docker REALITY targets every ${interval} minutes"
        done
        realityTimerDescription[5]='Check padm Docker REALITY targets every five minutes'
        calendar=${realityCalendar[${newInterval}]} cronSchedule=${realityCron[${newInterval}]}
        timerDescription=${realityTimerDescription[${newInterval}]}
    fi
    cli="${PADM_DOCKER_BIN_DIR:-/usr/local/bin}/padm-docker"
    bashPath=$(command -v bash) || return 1
    if [[ "${job}" == control-sync ]]; then
        sleepPath=$(command -v sleep) || return 1
        [[ "${sleepPath}" =~ ^/[A-Za-z0-9._/-]+$ ]] || return 1
    fi
    unitDir=${PADM_DOCKER_SYSTEMD_DIR:-/etc/systemd/system}
    [[ "${root}" =~ ^/[A-Za-z0-9._/-]+$ && "${cli}" =~ ^/[A-Za-z0-9._/-]+$ &&
        "${bashPath}" =~ ^/[A-Za-z0-9._/-]+$ && "${unitDir}" =~ ^/[A-Za-z0-9._/-]+$ ]] || return 1
    if [[ "${job}" == control-log || "${job}" == control-sync || "${job}" == reality-monitor || "${job}" == renewal ]]; then
        # 核对与安装共用模板，不接管保留了标记的自定义命令或时间表。
        serviceOptions=$'TimeoutStartSec=0\nTimeoutStopSec=0\nSuccessExitStatus=12'
        [[ "${job}" != renewal ]] || serviceOptions="TimeoutStartSec=${timeout}"
        managedService=$(cat <<EOF
${marker}
# padm-docker root=${root}
[Unit]
Description=${description}
After=docker.service
[Service]
Type=oneshot
Environment=PADM_DOCKER_INSTALL_DIR=${root}
ExecStart=${bashPath} ${cli} ${command}
${serviceOptions}
EOF
)
        managedTimer=$(cat <<EOF
${marker}
# padm-docker root=${root}
[Unit]
Description=${timerDescription}
[Timer]
OnCalendar=${calendar}
${timerOptions}
Persistent=true
Unit=padm-docker-${job}.service
[Install]
WantedBy=timers.target
EOF
)
    fi
    if command -v systemctl >/dev/null 2>&1 && systemctl show-environment >/dev/null 2>&1; then
        systemdReady=1
    fi
    if command -v crontab >/dev/null 2>&1; then
        cronText=$(dockerTrafficReadCrontab) || return 1
        if command -v pgrep >/dev/null 2>&1 && { pgrep -x cron >/dev/null || pgrep -x crond >/dev/null; }; then
            cronReady=1
        fi
    fi
    cronMarker=${marker}
    if [[ "${job}" == traffic ]]; then
        cronMarker='# padm-docker-traffic'
        cronLine="${cronSchedule} PADM_DOCKER_INSTALL_DIR=${root} ${bashPath} ${cli} ${command} ${cronMarker}"
    elif [[ "${job}" == control-sync ]]; then
        cronLine="${cronSchedule} ${sleepPath} 15 && PADM_DOCKER_INSTALL_DIR=${root} ${bashPath} ${cli} ${command} ${cronMarker} root=${root}"
        cronLegacyLine="${cronSchedule} PADM_DOCKER_INSTALL_DIR=${root} ${bashPath} ${cli} ${command} ${cronMarker} root=${root}"
    else
        cronLine="${cronSchedule} PADM_DOCKER_INSTALL_DIR=${root} ${bashPath} ${cli} ${command} ${cronMarker} root=${root}"
        [[ -z "${otherCronSchedule}" ]] || cronLegacyLine="${otherCronSchedule}${cronLine#"${cronSchedule}"}"
    fi
    realityCronSuffix=${cronLine#"${cronSchedule}"}
    # 全部来源先确认归本部署所有，不能覆盖同名外部 unit 或其它 root 的任务。
    while IFS= read -r line; do
        [[ "${line}" == *"${cronMarker}"* ]] || continue
        if [[ "${job}" == reality-monitor ]]; then
            # 中断可能先写入调度，再保存所选间隔。只接受本部署的完整档位模板。
            for interval in "${!realityCron[@]}"; do
                [[ "${line}" != "${realityCron[${interval}]}${realityCronSuffix}" ]] || break
            done
            [[ "${line}" == "${realityCron[${interval}]}${realityCronSuffix}" ]] || return 1
            [[ "${line}" == "${cronLine}" && "${haveCron}" == 0 ]] || scheduleChanged=1
            verifiedCronMarker=${cronMarker}
        else
            [[ "${line}" == "${cronLine}" || "${line}" == "${cronLegacyLine:-}" ]] || return 1
            [[ "${line}" != "${cronLegacyLine:-}" ]] || syncLegacy=1
        fi
        haveCron=1
    done <<<"${cronText}"
    if [[ -e "${unitDir}" || -L "${unitDir}" ]]; then
        [[ -d "${unitDir}" && ! -L "${unitDir}" && -O "${unitDir}" &&
            "$(cd -- "${unitDir}" && pwd -P)" == "${unitDir}" ]] || return 1
    fi
    for file in "padm-docker-${job}.service" "padm-docker-${job}.timer"; do
        legacy=0
        [[ ! -L "${unitDir}/${file}" ]] || return 1
        if [[ -n "${managedService}" || "${DOCKER_RECOVERY_STARTED:-0}" == 1 ]]; then
            [[ ! -e "${unitDir}/${file}.d" && ! -L "${unitDir}/${file}.d" ]] || return 1
        fi
        if [[ -e "${unitDir}/${file}" ]]; then
            [[ -f "${unitDir}/${file}" && -O "${unitDir}/${file}" ]] &&
                grep -qxF "${marker}" "${unitDir}/${file}" || return 1
            if [[ -n "${managedService}" ]]; then
                [[ "$(stat -c '%u:%g:%a:%h' "${unitDir}/${file}")" == 0:0:644:1 ]] || return 1
                installedUnit=$(<"${unitDir}/${file}") || return 1
                if [[ "${job}" == renewal ]]; then
                    # 历史续期 unit 可能附有注释，原始字节仍由恢复快照保存。
                    installedUnit=$(sed '3,$ { /^#/d; /^$/d; }' "${unitDir}/${file}") || return 1
                fi
                if [[ "${file}" == *.service ]]; then
                    [[ "${installedUnit}" == "${managedService}" ]] || return 1
                else
                    if [[ "${installedUnit}" != "${managedTimer}" ]]; then
                        if [[ "${job}" == reality-monitor ]]; then
                            for interval in "${!realityCalendar[@]}"; do
                                expected=${managedTimer/"OnCalendar=${calendar}"/"OnCalendar=${realityCalendar[${interval}]}"}
                                expected=${expected/"Description=${timerDescription}"/"Description=${realityTimerDescription[${interval}]}"}
                                [[ "${installedUnit}" != "${expected}" ]] || break
                            done
                            [[ "${installedUnit}" == "${expected}" ]] || return 1
                            scheduleChanged=1
                        elif [[ "${job}" == renewal ]]; then
                            expected=${managedTimer/"OnCalendar=${calendar}"/"OnCalendar=${otherCalendar}"}
                            expected=${expected/"Description=${timerDescription}"/"Description=${otherDescription}"}
                            [[ "${installedUnit}" == "${expected}" ]] || return 1
                        elif [[ "${job}" == control-sync ]]; then
                            legacyExpected=${managedTimer/"OnCalendar=${calendar}"/'OnCalendar=*-*-* *:0/5:00'}
                            [[ "${installedUnit}" == "${legacyExpected}" ]] || return 1
                            syncLegacy=1
                        else
                            return 1
                        fi
                    fi
                fi
            fi
            if [[ "${job}" == traffic ]] &&
                ! grep -q '^# padm-docker root=' "${unitDir}/${file}"; then
                # 旧流量模板只凭精确内容迁移，默认同名 timer 必须仍绑定本 root 的 service。
                if [[ "${file}" == *.service ]]; then
                    expected=$(cat <<EOF
${marker}
[Unit]
Description=${description}
After=docker.service
[Service]
Type=oneshot
Environment=PADM_DOCKER_INSTALL_DIR=${root}
ExecStart=${bashPath} ${cli} ${command}
TimeoutStartSec=${timeout}
EOF
)
                else
                    grep -qxF "Environment=PADM_DOCKER_INSTALL_DIR=${root}" \
                        "${unitDir}/padm-docker-traffic.service" &&
                        grep -qxF "ExecStart=${bashPath} ${cli} ${command}" \
                            "${unitDir}/padm-docker-traffic.service" || return 1
                    expected=$(cat <<EOF
${marker}
[Unit]
Description=${timerDescription}
[Timer]
OnCalendar=${calendar}
${timerOptions}
Persistent=true
[Install]
WantedBy=timers.target
EOF
)
                fi
                [[ "$(<"${unitDir}/${file}")" == "${expected}" ]] || return 1
                legacy=1
            else
                grep -qxF "# padm-docker root=${root}" "${unitDir}/${file}" || return 1
            fi
            if [[ "${file}" == *.service ]]; then
                grep -qxF "Environment=PADM_DOCKER_INSTALL_DIR=${root}" "${unitDir}/${file}" &&
                    grep -qxF "ExecStart=${bashPath} ${cli} ${command}" "${unitDir}/${file}" || return 1
            else
                [[ "${legacy}" == 1 ]] ||
                    grep -qxF "Unit=padm-docker-${job}.service" "${unitDir}/${file}" || return 1
            fi
            haveUnits=1
        fi
        if [[ "${systemdReady}" == 1 ]]; then
            fragment=$(systemctl show --property=FragmentPath --value "${file}" 2>/dev/null) || return 1
            [[ -z "${fragment}" ||
                ( "${fragment}" == "${unitDir}/${file}" && -f "${unitDir}/${file}" ) ]] || return 1
            if [[ -n "${managedService}" || "${DOCKER_RECOVERY_STARTED:-0}" == 1 ]]; then
                dropIns=$(systemctl show --property=DropInPaths --value "${file}" 2>/dev/null) || return 1
                [[ -z "${dropIns}" ]] || return 1
            fi
            if [[ ( "${job}" == control-sync || "${job}" == renewal ) && -n "${fragment}" ]]; then
                # 磁盘模板已恢复时，systemd 仍可能缓存另一份定义。
                loaded=$(systemctl show --property=NeedDaemonReload --value "${file}" 2>/dev/null) || return 1
                [[ "${loaded}" == no ]] || return 1
            fi
            if [[ "${job}" == control-sync && -n "${fragment}" && "${file}" == *.service ]]; then
                # 文件模板正确仍可能加载旧命令；确认实际执行定义后才允许幂等跳过。
                [[ "$(systemctl show --property=Environment --value "${file}" 2>/dev/null)" == "PADM_DOCKER_INSTALL_DIR=${root}" ]] ||
                    return 1
                loaded=$(systemctl show --property=ExecStart --value "${file}" 2>/dev/null) || return 1
                prefix="{ path=${bashPath} ; argv[]=${bashPath} ${cli} ${command} ; ignore_errors=no ; "
                [[ "${loaded}" == "${prefix}"* ]] || return 1
                loaded=${loaded#"${prefix}"}
                [[ "${loaded}" != *'path='* && "${loaded}" != *'argv[]='* ]] || return 1
            fi
        fi
    done
    if [[ "${action}" == install ]]; then
        if [[ "${systemdReady}" == 1 ]]; then
            [[ -d "${unitDir}" ]] || return 1
        elif [[ "${cronReady}" != 1 ]]; then
            dockerError "${marker#'# padm-docker '}需要正在运行的 systemd 或 cron"
            return 1
        fi
    elif [[ "${action}" == remove && "${haveUnits}" == 0 && "${haveCron}" == 0 ]]; then
        return 0
    fi
    [[ "${haveUnits}" == 0 ]] || command -v systemctl >/dev/null 2>&1 || return 1
    if [[ -f "${unitDir}/padm-docker-${job}.timer" ]]; then
        if systemctl is-enabled --quiet "padm-docker-${job}.timer"; then timerEnabled=1; fi
        if [[ "${systemdReady}" == 1 ]] && systemctl is-active --quiet "padm-docker-${job}.timer"; then timerActive=1; fi
    fi
    if [[ "${action}" == check ]]; then
        if [[ "${haveUnits}" == 1 ]]; then
            [[ -f "${unitDir}/padm-docker-${job}.service" &&
                -f "${unitDir}/padm-docker-${job}.timer" ]] || return 1
            backend=systemd
            [[ "${timerActive}" != 1 ]] || active=true
        fi
        if [[ "${haveCron}" == 1 ]]; then
            if [[ "${backend}" == none ]]; then backend=cron; else backend=mixed; fi
            [[ "${cronReady}" != 1 ]] || active=true
        fi
        jq -cn --arg backend "${backend}" --argjson active "${active}" \
            '{backend:$backend,installed:($backend != "none"),active:$active}'
        return $?
    fi
    if [[ "${action}" == install && ( "${job}" == control-sync || "${job}" == reality-monitor ) &&
        "${syncLegacy}" == 0 && "${scheduleChanged}" == 0 ]]; then
        # 同步提交和失败恢复均会重装调度；完整核验后的原任务不得停止自身。
        if [[ "${systemdReady}" == 1 && "${haveCron}" == 0 &&
            -f "${unitDir}/padm-docker-${job}.service" && -f "${unitDir}/padm-docker-${job}.timer" &&
            "${timerEnabled}" == 1 && "${timerActive}" == 1 ]]; then return 0; fi
        if [[ "${systemdReady}" == 0 && "${cronReady}" == 1 &&
            "${haveUnits}" == 0 && "${haveCron}" == 1 ]]; then return 0; fi
    fi
    dockerManagedPathIsSafe "${root}" "${root}/locks" &&
        [[ -d "${root}/locks" && ! -L "${root}/locks" && -O "${root}/locks" ]] || return 1
    # 受管 service 命令未变，迁移 timer 和失败恢复都不能终止当前任务。
    if [[ "${action}" == install && "${systemdReady}" == 1 && -f "${unitDir}/padm-docker-${job}.service" &&
        ( "${job}" == reality-monitor || ( "${job}" == control-sync && "${haveCron}" == 0 ) ) ]]; then
        keepService=1
    fi
    if [[ ( "${job}" == traffic || "${job}" == geo || "${job}" == renewal ) && "${DOCKER_RECOVERY_STARTED:-0}" == 1 ]]; then
        if [[ "${haveUnits}" == 1 || ( "${action}" == install && "${systemdReady}" == 1 ) ]]; then
            pendingDevice=$(stat -c %d -- "${root}/.restore-pending") &&
                unitDevice=$(stat -c %d -- "${unitDir}") || return 1
            if [[ "${pendingDevice}" != "${unitDevice}" ]]; then
                dockerError '恢复写入 systemd unit 需要调度目录与私密暂存位于同一文件系统'
                return 1
            fi
        fi
        # 原始快照从创建起归持久登记所有，硬杀不会遗留未登记的随机目录。
        snapshot="${root}/.restore-pending/${job}-source"
        dockerTrafficSafePath "${root}" "${root}/.restore-pending" &&
            [[ -d "${root}/.restore-pending" &&
                "$(stat -c '%u:%g:%a' "${root}/.restore-pending")" == 0:0:700 &&
                ! -e "${snapshot}" && ! -L "${snapshot}" ]] &&
            mkdir -m 0700 -- "${snapshot}" || return 1
        recoverySnapshot=1
    else
        snapshot=$(mktemp -d "${root}/locks/${job}-schedule.XXXXXX") || return 1
    fi
    DOCKER_MAINTENANCE_JOB=${job} DOCKER_MAINTENANCE_SNAPSHOT=${snapshot} \
        DOCKER_MAINTENANCE_UNIT_DIR=${unitDir} DOCKER_MAINTENANCE_SYSTEMD_READY=${systemdReady} \
        DOCKER_MAINTENANCE_TIMER_ENABLED=${timerEnabled} DOCKER_MAINTENANCE_TIMER_ACTIVE=${timerActive} \
        DOCKER_MAINTENANCE_CHANGED=0 DOCKER_MAINTENANCE_KEEP_SERVICE=${keepService}
    chmod 0700 "${snapshot}" || return 1
    (
        [[ "${recoverySnapshot}" != 1 ]] || umask 077
        for file in "padm-docker-${job}.service" "padm-docker-${job}.timer"; do
            [[ -f "${unitDir}/${file}" ]] || continue
            if [[ "${recoverySnapshot}" == 1 ]]; then
                cat -- "${unitDir}/${file}" >"${snapshot}/${file}" || exit 1
            else
                cp -- "${unitDir}/${file}" "${snapshot}/${file}" || exit 1
            fi
        done
        [[ "${haveCron}" == 0 && ( "${action}" == remove || "${systemdReady}" == 1 ) ]] ||
            printf '%s\n' "${cronText}" >"${snapshot}/crontab" || exit 1
    ) || return 1
    if [[ "${recoverySnapshot}" == 1 ]]; then
        # 外层恢复提交前保留原调度，SIGKILL 后新进程仍能撤销首写。
        python3 -B "${DOCKER_LIB_DIR}/recovery.py" transaction-schedule-save \
            --root "${root}" --project "${PADM_DOCKER_PROJECT}" --snapshot "${snapshot}" \
            --job "${job}" \
            --unit-dir "${unitDir}" --systemd-ready "${systemdReady}" \
            --timer-enabled "${timerEnabled}" --timer-active "${timerActive}" || return 1
        unitCheck=(transaction-unit-check --root "${root}" --project "${PADM_DOCKER_PROJECT}" --job "${job}")
        [[ "${action}" != install || "${systemdReady}" != 1 ]] || unitCheck+=(--install)
        python3 -B "${DOCKER_LIB_DIR}/recovery.py" "${unitCheck[@]}" || return 1
    fi
    DOCKER_MAINTENANCE_CHANGED=1
    if (
    trap 'exit 130' INT
    trap 'exit 143' TERM
    [[ "${recoverySnapshot}" != 1 ]] || umask 077
    if [[ "${haveUnits}" == 1 ]]; then
        if [[ "${systemdReady}" == 1 ]]; then
            [[ ! -f "${unitDir}/padm-docker-${job}.timer" ]] ||
                systemctl disable --now "padm-docker-${job}.timer" >/dev/null || exit 1
            if [[ "${keepService}" != 1 ]]; then
                [[ ! -f "${unitDir}/padm-docker-${job}.service" ]] ||
                    systemctl stop "padm-docker-${job}.service" >/dev/null || exit 1
            fi
        else
            [[ ! -f "${unitDir}/padm-docker-${job}.timer" ]] ||
                systemctl disable "padm-docker-${job}.timer" >/dev/null || exit 1
        fi
    fi
    if [[ "${haveCron}" == 1 ]]; then
        printf '%s\n' "${cronText}" | awk -v owned="${cronLine}" -v legacy="${cronLegacyLine:-}" \
            -v verifiedMarker="${verifiedCronMarker}" \
            '$0 != owned && ($0 != legacy || legacy == "") && (verifiedMarker == "" || !index($0, verifiedMarker))' |
            crontab - || exit 1
    fi
    if [[ "${action}" == install && "${systemdReady}" == 1 ]]; then
        if [[ -n "${managedService}" ]]; then
            printf '%s\n' "${managedService}" >"${snapshot}/new.service" &&
                printf '%s\n' "${managedTimer}" >"${snapshot}/new.timer" || exit 1
        else
        cat >"${snapshot}/new.service" <<EOF
${marker}
# padm-docker root=${root}
[Unit]
Description=${description}
After=docker.service
[Service]
Type=oneshot
Environment=PADM_DOCKER_INSTALL_DIR=${root}
ExecStart=${bashPath} ${cli} ${command}
TimeoutStartSec=${timeout}
EOF
        cat >"${snapshot}/new.timer" <<EOF
${marker}
# padm-docker root=${root}
[Unit]
Description=${timerDescription}
[Timer]
OnCalendar=${calendar}
${timerOptions}
Persistent=true
Unit=padm-docker-${job}.service
[Install]
WantedBy=timers.target
EOF
        fi
        if [[ "${recoverySnapshot}" == 1 ]]; then
            for file in service timer; do
                python3 -B "${DOCKER_LIB_DIR}/recovery.py" transaction-unit-publish \
                    --root "${root}" --project "${PADM_DOCKER_PROJECT}" --job "${job}" \
                    --kind "${file}" || exit 1
            done
        else
            { [[ "${job}:${keepService}" == reality-monitor:1 ]] ||
                install -m 0644 "${snapshot}/new.service" "${unitDir}/padm-docker-${job}.service"; } &&
                install -m 0644 "${snapshot}/new.timer" "${unitDir}/padm-docker-${job}.timer" || exit 1
        fi
        systemctl daemon-reload &&
            systemctl enable --now "padm-docker-${job}.timer" >/dev/null || exit 1
    else
        rm -f -- "${unitDir}/padm-docker-${job}.service" "${unitDir}/padm-docker-${job}.timer" || exit 1
        [[ "${systemdReady}" == 0 || "${haveUnits}" == 0 ]] || systemctl daemon-reload || exit 1
        if [[ "${action}" == install ]]; then
            { printf '%s\n' "${cronText}" | awk -v owned="${cronLine}" -v legacy="${cronLegacyLine:-}" \
                -v verifiedMarker="${verifiedCronMarker}" \
                '$0 != owned && ($0 != legacy || legacy == "") && (verifiedMarker == "" || !index($0, verifiedMarker))'
              printf '%s\n' "${cronLine}"; } | crontab - || exit 1
        fi
    fi
    ); then
        if [[ "${recoverySnapshot}" == 1 ]]; then
            # 可信副本归外层恢复事务所有，释放内存槽位后才能安装下一项调度。
            dockerMaintenanceScheduleCommit "${job}"
            return $?
        fi
        case "${job}" in
        renewal)
            [[ -z "${DOCKER_RENEWAL_STAGE:-}" || "${DOCKER_RENEWAL_SWITCHED:-0}" != 1 ]] || return 0
            dockerRenewalScheduleCommit
            ;;
        geo)
            [[ -z "${DOCKER_GEO_STAGE:-}" || "${DOCKER_GEO_SWITCHED:-0}" != 1 ]] || return 0
            dockerGeoScheduleCommit
            ;;
        control-log)
            [[ -z "${DOCKER_CONTROL_LOG_STAGE:-}" || "${DOCKER_CONTROL_LOG_SWITCHED:-0}" != 1 ]] || return 0
            dockerMaintenanceScheduleCommit control-log
            ;;
        control-sync)
            [[ -z "${DOCKER_CONTROL_SYNC_SCHEDULE_STAGE:-}" ||
                "${DOCKER_CONTROL_SYNC_SCHEDULE_SWITCHED:-0}" != 1 ]] || return 0
            dockerMaintenanceScheduleCommit control-sync
            ;;
        reality-monitor)
            [[ "${DOCKER_REALITY_MONITOR_SCHEDULE_HELD:-0}" != 1 ]] || return 0
            dockerMaintenanceScheduleCommit reality-monitor
            ;;
        traffic)
            [[ "${DOCKER_RECOVERY_STARTED:-0}" != 1 ]] || return 0
            dockerMaintenanceScheduleCommit traffic
            ;;
        esac
    else
        dockerMaintenanceScheduleInterrupted "${job}" || true
        return 1
    fi
}

dockerGeoScheduleApply() {
    dockerMaintenanceScheduleApply "$1" geo
}

dockerGeoScheduleInterrupted() {
    dockerMaintenanceScheduleInterrupted geo
}

dockerGeoScheduleCommit() {
    dockerMaintenanceScheduleCommit geo
}
