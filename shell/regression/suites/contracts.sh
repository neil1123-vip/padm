#!/usr/bin/env bash

runRegressionRegistryRunnerArgsContract() (
    set -euo pipefail
    local callLog="${TMP_DIR}/registry-runner-args.log"
    local expectedLog="${TMP_DIR}/registry-runner-args.expected.log"

    : >"${callLog}"

    runContractFunctionFixture() {
        printf 'function:%s\n' "$@" >>"${callLog}"
    }

    runContractSequentialFixture() {
        printf 'sequential:%s\n' "$*" >>"${callLog}"
    }

    runContractParallelFixture() {
        printf 'parallel:%s\n' "$*" >>"${callLog}"
    }

    registerRegressionFunctionLeaf contract-runner-args-function runContractFunctionFixture 'alpha beta' gamma
    registerRegressionFunctionLeaf contract-runner-args-child-a true
    registerRegressionFunctionLeaf contract-runner-args-child-b true
    registerRegressionAggregateRunnerWithArgs sequential \
        contract-runner-args-sequential \
        runContractSequentialFixture \
        one \
        two \
        -- \
        contract-runner-args-child-a \
        contract-runner-args-child-b
    registerRegressionAggregateRunnerWithArgs parallel \
        contract-runner-args-parallel \
        runContractParallelFixture \
        three \
        four \
        -- \
        contract-runner-args-child-a \
        contract-runner-args-child-b

    if registerRegressionAggregateRunnerWithArgs sequential \
        contract-runner-args-sequential \
        runContractSequentialFixture \
        one \
        two \
        -- \
        contract-runner-args-child-a 2>/dev/null; then
        return 1
    fi

    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain contract-runner-args-function
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain contract-runner-args-sequential
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain contract-runner-args-parallel

    printf '%s\n' \
        'function:alpha beta' 'function:gamma' \
        'sequential:one two' \
        'parallel:three four' >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"

)

runRegressionParallelSelectorLimitCompositionRegression() (
    set -euo pipefail
    local callLog="${TMP_DIR}/regression-parallel-selector-limit-composition.log"

    : >"${callLog}"

    runRegressionAllSelector() {
        local selector=$1

        printf '%s-start\n' "${selector}" >>"${callLog}"
        [[ "${selector}" == "first" ]] && sleep 0.1
        printf '%s-finish\n' "${selector}" >>"${callLog}"
    }

    PADM_REGRESSION_PARALLEL_JOBS=1 \
        PADM_REGRESSION_PARALLEL_SELECTOR_RUNNER=runRegressionAllSelector \
        PADM_REGRESSION_PARALLEL_SELECTOR_MODE=selectors \
        runFrameworkParallelRegressionSelectors "${TMP_DIR}/parallel-selector-limit-composition" \
        first \
        second \
        third

    awk '
        $0 == "first-finish" { firstFinish = NR }
        $0 == "second-start" { secondStart = NR }
        $0 == "second-finish" { secondFinish = NR }
        $0 == "third-start" { thirdStart = NR }
        END {
            exit !(firstFinish && secondStart && secondFinish && thirdStart &&
                firstFinish < secondStart && secondFinish < thirdStart)
        }
    ' "${callLog}"
)

runFrameworkParallelInterruptCleansChildrenContract() (
    set -euo pipefail
    local childPidFile="${TMP_DIR}/framework-parallel-interrupt-child.pid"
    local runnerLog="${TMP_DIR}/framework-parallel-interrupt.log"
    local orchestrationPid=
    local childPid=
    local leafPid=
    local startSeconds=${SECONDS}
    local status=0

    cleanupInterruptFixture() {
        trap - EXIT INT TERM
        [[ -z "${orchestrationPid}" ]] || kill -TERM -- "-${orchestrationPid}" 2>/dev/null || true
        [[ -z "${orchestrationPid}" ]] || wait "${orchestrationPid}" 2>/dev/null || true
        [[ -z "${childPid}" ]] || kill -KILL "${childPid}" 2>/dev/null || true
        [[ -z "${leafPid}" ]] || kill -KILL "${leafPid}" 2>/dev/null || true
    }

    runRegisteredRegressionMain() {
        if [[ "$1" == fixture ]]; then
            runFrameworkParallelRegressionSelectors "${TMP_DIR}/framework-parallel-nested" leaf
            return
        fi
        sleep 30 &
        printf '%s %s\n' "${BASHPID:-$$}" "$!" >"${childPidFile}"
        wait
    }

    trap cleanupInterruptFixture EXIT
    : >"${childPidFile}"
    set -m
    PADM_REGRESSION_VERBOSE=1 PADM_REGRESSION_PARALLEL_JOBS=1 PADM_REGRESSION_PARALLEL_SELECTOR_MODE=selectors \
        runFrameworkParallelRegressionSelectors "${TMP_DIR}/framework-parallel-interrupt" fixture >"${runnerLog}" 2>&1 &
    orchestrationPid=$!
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        [[ -s "${childPidFile}" ]] && break
        sleep 0.05
    done
    [[ -s "${childPidFile}" ]]
    read -r childPid leafPid <"${childPidFile}"
    grep -qx 'regression-dispatch:fixture' "${runnerLog}"
    ! grep -q '^regression-ok:fixture:' "${runnerLog}" || return 1

    kill -TERM -- "-${orchestrationPid}"
    set +e
    wait "${orchestrationPid}"
    status=$?
    set -e
    orchestrationPid=
    [[ "${status}" -eq 143 ]]
    (( SECONDS - startSeconds < 5 ))
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        ! kill -0 "${childPid}" 2>/dev/null && ! kill -0 "${leafPid}" 2>/dev/null && break
        sleep 0.05
    done
    ! kill -0 "${childPid}" 2>/dev/null || return 1
    ! kill -0 "${leafPid}" 2>/dev/null || return 1
    childPid=
    leafPid=
    trap - EXIT INT TERM
)

runParallelSelectorCollectsExitedChildWithoutRcContract() (
    set -euo pipefail
    local root="${TMP_DIR}/parallel-selector-exit-without-rc"
    local callLog="${root}/call.log"
    local runnerLog="${root}/runner.log"
    local status=0

    mkdir -p "${root}"
    : >"${callLog}"
    : >"${runnerLog}"

    runRegressionAllSelector() {
        local selector=$1

        printf '%s-start\n' "${selector}" >>"${callLog}"
        case "${selector}" in
        exit-fast) exit 23 ;;
        finish) sleep 0.1 ;;
        esac
        printf '%s-finish\n' "${selector}" >>"${callLog}"
    }

    set +e
    PADM_REGRESSION_PARALLEL_JOBS=2 \
        PADM_REGRESSION_PARALLEL_SELECTOR_RUNNER=runRegressionAllSelector \
        PADM_REGRESSION_PARALLEL_SELECTOR_MODE=selectors \
        runFrameworkParallelRegressionSelectors "${root}/orchestration" exit-fast finish >"${runnerLog}" 2>&1
    status=$?
    set -e

    [[ "${status}" -eq 23 ]]
    grep -Eq '^regression-fail:exit-fast:[0-9]+ms:rc=23$' "${runnerLog}"
    grep -qx 'finish-finish' "${callLog}"

    # 重用目录或同一轮重复标签时，前一次成功不能掩盖后续失败。
    runRegressionAllSelector() { return 17; }
    set +e
    PADM_REGRESSION_PARALLEL_JOBS=1 runParallelRegressionRunners "${root}/orchestration" \
        finish true finish runRegressionAllSelector >"${runnerLog}" 2>&1
    status=$?
    set -e
    [[ "${status}" -eq 17 ]]
)

runTransactionSystemAggregateDispatchesChildrenExactlyOnceContract() (
    set -euo pipefail
    local callLog="${TMP_DIR}/transaction-system-aggregate-dispatch.log"
    local expectedLog="${TMP_DIR}/transaction-system-aggregate-dispatch.expected.log"
    local selector

    : >"${callLog}"

    runFrameworkParallelRegressionSelectors() {
        shift
        printf 'call\n' >>"${callLog}"
        printf 'selector:%s\n' "$@" >>"${callLog}"
    }

    PADM_REGRESSION_PARALLEL_JOBS=1 \
        PADM_REGRESSION_SUPPRESS_DONE=1 \
        runRegisteredRegressionMain transaction-system

    printf 'call\n' >"${expectedLog}"
    while IFS= read -r selector; do
        [[ -n "${selector}" ]] || continue
        printf 'selector:%s\nselector:%s\n' "${selector}" "${selector}" >>"${expectedLog}"
    done < <(listRegressionTransactionSystemChildSelectors)
    cmp -s "${expectedLog}" "${callLog}"
)

runFrameworkParallelSelectorListWithJobsContract() (
    set -euo pipefail
    local callLog="${TMP_DIR}/framework-parallel-selector-list-with-jobs.log"

    listFrameworkParallelSelectorListWithJobsFixtures() {
        printf '%s\n' alpha beta
    }

    runFrameworkParallelRegressionSelectors() {
        printf 'mode=%s jobs=%s %s\n' \
            "${PADM_REGRESSION_PARALLEL_SELECTOR_MODE:-}" \
            "${PADM_REGRESSION_PARALLEL_JOBS:-}" \
            "$*" >>"${callLog}"
    }

    # 隔离外层聚合的临时绑定，避免 unset 后重新暴露继承的并发数。
    local PADM_REGRESSION_PARALLEL_JOBS=''
    : >"${callLog}"
    PADM_REGRESSION_PARALLEL_JOBS=9 \
        runFrameworkParallelRegressionSelectorListWithJobs \
        "${TMP_DIR}/framework-parallel-selector-list-with-jobs-root" \
        listFrameworkParallelSelectorListWithJobsFixtures \
        4
    runFrameworkParallelRegressionSelectorListWithJobs \
        "${TMP_DIR}/framework-parallel-selector-list-with-jobs-root" \
        listFrameworkParallelSelectorListWithJobsFixtures \
        4
    runFrameworkParallelRegressionSelectorListWithJobs \
        "${TMP_DIR}/framework-parallel-selector-list-with-jobs-root" \
        listFrameworkParallelSelectorListWithJobsFixtures

    grep -qx 'mode=pairs jobs=9 .* alpha alpha beta beta' "${callLog}"
    grep -qx 'mode=pairs jobs=4 .* alpha alpha beta beta' "${callLog}"
    grep -qx 'mode=pairs jobs= .* alpha alpha beta beta' "${callLog}"
    [[ "$(wc -l <"${callLog}")" -eq 3 ]] || return 1

    # Geo 需要 root，仅由 Docker 合同覆盖，不能进入普通用户运行的原生 CI。
    ! listRegressionCiChildSelectors | grep -qx docker-geo-data || return 1
    ! listRegressionCiPrChildSelectors | grep -qx docker-geo-data || return 1
    # 消费完整列表，避免 pipefail 将后续列表输出的 SIGPIPE 误判为失败。
    listRegressionDockerContractsFastChildSelectors | grep -x docker-geo-data >/dev/null || return 1
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-geo-data]}" == function ]]
)

runRegressionDockerContractsAggregateContract() (
    set -euo pipefail
    # 该合同也由 fast-rest 启动，独立入口用例不能继承 CI 的共享夹具开关。
    unset PADM_DOCKER_CONTRACTS_SHARED_CHECKS
    local callLog="${TMP_DIR}/docker-contracts-aggregate.log"
    local expectedLog="${TMP_DIR}/docker-contracts-aggregate.expected.log"
    local status=0 selector scope branch group
    local -a expectedSelectors=(
        docker-xhttp-edit docker-xhttp-rollback docker-xhttp-validation
        docker-phase3-edit docker-phase3-entries-management-tls docker-phase3-entries-management-tls-reinstall
        docker-contracts-phase3-protocol-{ports,migrate,lifecycle,1,2,3,4,5}
        docker-phase3-entries-topology
        docker-traditional-tls-transports docker-traditional-tls-base
        docker-setup-transports docker-setup-encrypted-udp docker-port-hopping-preflight
        docker-tproxy-ownership docker-redirect-focused
        docker-phase4-maintenance docker-routing-core-network-lifecycle docker-reality docker-setup-tls docker-phase4-lifecycle
        docker-reality-targets-direct docker-reality-parameters docker-vless-encryption docker-shadowsocks-rotation docker-sites
        docker-routing-direct-block-ip-workflow docker-routing-direct-block-csv-workflow docker-routing-core-policy-lifecycle
        docker-setup-core docker-phase1 docker-menu docker-setup-encrypted-tcp
        docker-routing-dns-hosts-workflow docker-routing-hosts-input docker-phase6 docker-entry-port-alias
        docker-cdn-entries docker-fail2ban-ownership docker-control-state
        docker-reality-targets-selection docker-reality-target-library docker-control-client
        docker-tun-management docker-routing-block-ips-resolved docker-routing-core-contracts docker-http-relay docker-control-cli
        docker-release docker-control-sync docker-phase5 docker-geo-data docker-accounts
        docker-traffic docker-permissions docker-fail2ban-source docker-control-api
        docker-wireguard-runtime docker-subscriptions docker-accounts-cli
        docker-ssh-preflight docker-ssh-driver docker-business docker-backup docker-recovery-preview docker-recovery-apply docker-phase2
    )
    local -a coreSelectors=(
        docker-port-hopping-preflight docker-tproxy-ownership docker-redirect-focused
        docker-wireguard-runtime docker-reality docker-shadowsocks-rotation docker-phase4-maintenance docker-vless-encryption
        docker-reality-parameters docker-phase4-lifecycle
        docker-xhttp-rollback docker-recovery-preview docker-fail2ban-ownership docker-control-state
        docker-tun-management docker-release docker-control-cli docker-routing-core-contracts docker-subscriptions
        docker-phase5 docker-xhttp-validation
        docker-backup docker-control-sync docker-geo-data docker-ssh-driver docker-ssh-preflight
        docker-traffic docker-accounts docker-permissions docker-fail2ban-source docker-control-api
        docker-accounts-cli docker-business docker-phase2
    )

    runFrameworkParallelRegressionSelectors() {
        [[ "${PADM_REGRESSION_PARALLEL_SELECTOR_MODE:-}" == pairs &&
            "${PADM_REGRESSION_PARALLEL_JOBS:-}" == 2 &&
            "${PADM_DOCKER_CONTRACTS_SHARED_CHECKS:-0}" == 1 && "${hoppingChecksShared}" == 1 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }

    : >"${expectedLog}"
    for selector in "${coreSelectors[@]}"; do
        printf '%s\n%s\n' "${selector}" "${selector}" >>"${expectedLog}"
    done
    local PADM_REGRESSION_PARALLEL_JOBS=''
    set +e
    (PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-contracts) >/dev/null 2>&1
    status=$?
    set -e
    [[ "${status}" -eq 7 ]]
    cmp -s "${expectedLog}" "${callLog}"

    : >"${expectedLog}"
    for selector in "${expectedSelectors[@]}"; do
        printf '%s\n%s\n' "${selector}" "${selector}" >>"${expectedLog}"
    done
    set +e
    (PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-contracts-full) >/dev/null 2>&1
    status=$?
    set -e
    [[ "${status}" -eq 7 ]]
    # 调度顺序可随耗时调整，集合及重复次数仍须完全一致。
    sort -o "${expectedLog}" "${expectedLog}"
    sort -o "${callLog}" "${callLog}"
    cmp -s "${expectedLog}" "${callLog}"
    # 精简门禁必须是全量的无重复子集，不能注册后悄悄丢失。
    [[ "${#coreSelectors[@]}" -eq 34 ]]
    [[ "$(printf '%s\n' "${coreSelectors[@]}" | sort -u | wc -l)" -eq 34 ]]
    for selector in "${coreSelectors[@]}"; do
        printf '%s\n' "${expectedSelectors[@]}" | grep -qxF "${selector}"
    done

    # 工作流分片展开 XHTTP 编辑等组合后须覆盖本机 full 套件的同一组用例。
    local workflow="${PROJECT_ROOT}/.github/workflows/docker-contracts.yml"
    local actual="${TMP_DIR}/docker-contract-shards.actual"
    local expected="${TMP_DIR}/docker-contract-shards.expected"
    local kind children child batch longCount=0 remainingCount=0
    local -a workflowAggregates=()
    : >"${actual}"
    while read -r batch selector; do
        case "${batch}" in
        long) longCount=$((longCount + 1)) ;;
        remaining)
            case "${selector}" in
            docker-contracts-transports-tls|docker-port-hopping-preflight|docker-contracts-recovery-topology|\
            docker-routing-core-network|docker-contracts-system-light) ;;
            *) return 1 ;;
            esac
            remainingCount=$((remainingCount + 1))
            ;;
        *) return 1 ;;
        esac
        kind=${PADM_REGRESSION_SELECTOR_KIND[${selector}]:-}
        case "${kind}" in
        function) printf '%s\n' "${selector}" >>"${actual}" ;;
        aggregate-runner)
            children=${PADM_REGRESSION_SELECTOR_CHILDREN[${selector}]:-}
            [[ -n "${children}" ]] || return 1
            workflowAggregates+=("${selector}")
            # 合并后依然要在工具容器中执行协议、菜单和密钥检查。
            while IFS= read -r child; do
                case "${child}" in
                docker-contracts-phase3-protocol-*|docker-phase3-edit|docker-control-cli|docker-menu|docker-entry-port-alias|\
                docker-reality|docker-reality-parameters-*|docker-vless-encryption|docker-shadowsocks-rotation)
                    [[ "${selector}" == docker-contracts-fast-* || "${selector}" == docker-contracts-reality-* ||
                        "${selector}" == docker-contracts-phase3-protocol-* ]] || return 1
                    ;;
                esac
            done <<<"${children}"
            printf '%s\n' "${children}" >>"${actual}"
            ;;
        *) return 1 ;;
        esac
    done < <(awk '
        /^  [a-z]+:$/ {batch = $1; sub(/:$/, "", batch)}
        /^        selector:$/ {inside = 1; next}
        inside && /^          - / {print batch, $2; next}
        inside {inside = 0}
    ' "${workflow}")
    {
        printf '%s\n' "${expectedSelectors[@]}" | grep -vxE 'docker-recovery-apply|docker-reality-parameters|docker-xhttp-edit'
        printf '%s\n' docker-recovery-apply-{core,atomic,variants}
        printf '%s\n' docker-reality-parameters-{regeneration,target-and-mldsa}
        printf '%s\n' docker-xhttp-{preset,headers,front,download,limits,padding}
    } | sort >"${expected}"
    sort -o "${actual}" "${actual}"
    cmp -s "${expected}" "${actual}"
    [[ "${longCount}" -eq 14 && "${remainingCount}" -eq 5 ]]
    [[ "${#expectedSelectors[@]}" -eq 73 ]]
    [[ "$(sort -u "${actual}" | wc -l)" -eq 81 ]]
    ! listRegressionDockerContractsFastRestChildSelectors | grep -qx docker-port-hopping-preflight
    ! listRegressionDockerContractsFastRestChildSelectors | grep -qx docker-recovery-apply
    [[ "$(listRegressionDockerContractsFastChildSelectors | grep -c '^docker-port-hopping-preflight$')" -eq 1 ]]
    [[ "$(listRegressionDockerContractsFastChildSelectors | grep -c '^docker-recovery-apply$')" -eq 1 ]]
    [[ "$(listRegressionDockerContractsRecoveryChildSelectors | head -n 1)" == docker-recovery-apply ]]
    ! listRegressionDockerContractsRealityMetadataChildSelectors | grep -qx docker-xhttp-edit

    # CI 不覆盖注册时的并发数，逐个核对实际派发的 worker 和叶子集合。
    local expectedJobs=2
    runFrameworkParallelRegressionSelectors() {
        [[ "${PADM_REGRESSION_PARALLEL_SELECTOR_MODE:-}" == pairs &&
            "${PADM_REGRESSION_PARALLEL_JOBS:-}" == "${expectedJobs}" && "${hoppingChecksShared}" == 0 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
    }
    for selector in docker-phase3-entries docker-contracts-reality-metadata docker-contracts-reality-rotation \
        docker-contracts-recovery docker-contracts-fast-heavy docker-contracts-fast-sites docker-contracts-setup-transports \
        docker-contracts-phase3-tls docker-contracts-phase3-protocol docker-contracts-phase3-protocol-commands \
        docker-contracts-phase3-topology docker-contracts-policy docker-routing-ip-ownership \
        "${workflowAggregates[@]}"; do
        expectedJobs=2
        case "${selector}" in
        docker-contracts-reality-metadata|docker-contracts-setup-basic|docker-contracts-system-light|docker-routing-dns-csv|docker-routing-core-network|\
        docker-contracts-transports-tls|docker-contracts-recovery-policy|docker-contracts-routing-udp|\
        docker-contracts-reality-ports|docker-contracts-phase3-protocol-[ab]|docker-contracts-xhttp-edit-[ab]) expectedJobs=3 ;;
        docker-contracts-recovery-topology|docker-contracts-reality-migration|\
        docker-contracts-fast-rest|docker-contracts-fast-state|docker-contracts-fast-menu) expectedJobs=4 ;;
        esac
        : >"${callLog}"
        PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain "${selector}"
        : >"${expectedLog}"
        while IFS= read -r children; do
            printf '%s\n%s\n' "${children}" "${children}" >>"${expectedLog}"
        done <<<"${PADM_REGRESSION_SELECTOR_CHILDREN[${selector}]}"
        cmp -s "${expectedLog}" "${callLog}"
    done

    runDockerSetupRegression() { printf '%s\n' "$*" >>"${callLog}"; }
    : >"${callLog}"
    for selector in core encrypted encrypted-udp encrypted-tcp transports tls; do
        PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain "docker-setup-${selector}"
    done
    printf '%s\n' core encrypted encrypted-udp encrypted-tcp transports tls >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    : >"${callLog}"
    unset PADM_DOCKER_SETUP_TRANSPORT_GROUP
    runDockerSetupRegression() {
        printf '%s:%s\n' "${PADM_DOCKER_SETUP_TRANSPORT_GROUP:-all}" "$*" >>"${callLog}"
    }
    runDockerSetupWsVmessRegression
    runDockerSetupTrojanRegression
    runDockerSetupHttpupgradeRegression
    printf '%s\n' ws-vmess:transports trojan:transports httpupgrade:transports >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_SETUP_TRANSPORT_GROUP:-}" ]]

    # 独立 selector 仍执行祖先合同，只有完整集合或 CI 矩阵才共享它们。
    runFrameworkParallelRegressionSelectors() {
        [[ "${PADM_DOCKER_CONTRACTS_SHARED_CHECKS:-0}" == 0 ]]
    }
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-contracts-reality
    bash() {
        printf '%s:%s:%s\n' "${PADM_DOCKER_TEST_FIXTURE_ONLY:-0}" \
            "${PADM_DOCKER_REALITY_TARGETS_SCOPE:-full}" "${1##*/}" >>"${callLog}"
    }
    : >"${callLog}"
    unset PADM_DOCKER_REALITY_TARGETS_SCOPE
    runDockerRealityParametersRegression
    runDockerRealityTargetsRegression
    runDockerRealityTargetsDirectRegression
    runDockerRealityTargetsSelectionRegression
    runDockerTraditionalTlsRegression
    runDockerRealityRegression
    PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerRealityParametersRegression
    PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerRealityTargetsRegression
    PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerRealityTargetsDirectRegression
    PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerRealityTargetsSelectionRegression
    PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerTraditionalTlsRegression
    PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerRealityRegression
    printf '%s\n' 0:full:reality-parameters.sh 0:full:reality-targets.sh \
        0:direct:reality-targets.sh 0:selection:reality-targets.sh \
        0:full:traditional-tls.sh 0:full:reality.sh \
        1:full:reality-parameters.sh 1:full:reality-targets.sh \
        1:direct:reality-targets.sh 1:selection:reality-targets.sh \
        1:full:traditional-tls.sh 0:full:reality.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_CONTRACTS_SHARED_CHECKS:-}" ]]
    [[ -z "${PADM_DOCKER_REALITY_TARGETS_SCOPE:-}" ]]

    (
        bash() { printf '%s\n' "$2" >>"${callLog}"; }
        : >"${callLog}"
        PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-reality-parameters-regeneration
        PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-reality-parameters-target-and-mldsa
        printf '%s\n' regeneration target-and-mldsa >"${expectedLog}"
        cmp -s "${expectedLog}" "${callLog}"
    )

    # 完整菜单保留原集合，定向入口只向同一脚本传入 scope。
    bash() { printf '%s:%s\n' "${PADM_DOCKER_MENU_SCOPE:-full}" "${1##*/}" >>"${callLog}"; }
    : >"${callLog}"
    unset PADM_DOCKER_MENU_SCOPE
    runDockerMenuRegression
    runDockerMenuRoutingRegression
    runDockerMenuPortAliasRegression
    runDockerMenuTunRegression
    runDockerMenuXhttpRegression
    printf '%s\n' full:menu.sh routing:menu.sh port-alias:menu.sh tun:menu.sh xhttp:menu.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_MENU_SCOPE:-}" ]]
    (
        runParallelRegressionRunners() {
            [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 2 && "$2:$4" == menu:routing ]] || return 8
            "$3" && "$5"
        }
        : >"${callLog}"
        PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerMenuRegression
        printf '%s\n' ci-main:menu.sh ci-routing:menu.sh >"${expectedLog}"
        cmp -s "${expectedLog}" "${callLog}"
    )
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-menu-routing]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-menu-port-alias]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-menu-tun]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-menu-xhttp]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-tun-management]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-tun-resources]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-tun-real]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_CHILDREN[docker-tun-focused]}" == $'docker-tun-management\ndocker-menu-tun' ]]
    [[ "${PADM_REGRESSION_SELECTOR_CHILDREN[docker-tproxy-focused]}" == $'docker-tproxy-ownership\ndocker-menu-routing' ]]

    # 注册集合相同还不够，新旧路由入口都必须把正确 scope 传给原脚本。
    bash() {
        printf '%s:%s:%s\n' "${PADM_DOCKER_ROUTING_SCOPE:-full}" \
            "${PADM_DOCKER_ROUTING_BRANCH:-all}" "${1##*/}" >>"${callLog}"
    }
    : >"${callLog}"
    unset PADM_DOCKER_ROUTING_SCOPE
    unset PADM_DOCKER_ROUTING_BRANCH
    runDockerRoutingSocks5Regression
    runDockerRoutingCoreWorkflowRegression
    runDockerRoutingDomainsWorkflowRegression
    runDockerRoutingCoreContractsRegression
    runDockerRoutingCoreLifecycleRegression
    runDockerRoutingWarpLifecycleRegression
    runDockerRoutingIpv6LifecycleRegression
    runDockerRoutingRegionLifecycleRegression
    runDockerRoutingBtLifecycleRegression
    runDockerRoutingSocks5LifecycleRegression
    runDockerRoutingSocks5InputRegression
    runDockerRoutingWarpInputRegression
    runDockerRoutingHostsInputRegression
    runDockerRoutingDnsWorkflowRegression
    runDockerRoutingHostsWorkflowRegression
    runDockerRoutingDirectBlockWorkflowRegression
    runDockerRoutingDirectBlockIpWorkflowRegression
    runDockerRoutingDirectBlockCsvWorkflowRegression
    printf '%s\n' full:all:routing-socks5.sh core-workflow:all:routing-socks5.sh \
        domains-workflow:all:routing-socks5.sh core-contracts:all:routing-socks5.sh \
        core-lifecycle:all:routing-socks5.sh core-network-lifecycle:warp:routing-socks5.sh \
        core-network-lifecycle:ipv6:routing-socks5.sh core-policy-lifecycle:region:routing-socks5.sh \
        core-policy-lifecycle:bt:routing-socks5.sh core-policy-lifecycle:socks5:routing-socks5.sh \
        socks5-input:all:routing-socks5.sh warp-input:all:routing-socks5.sh hosts-input:all:routing-socks5.sh \
        domains-dns-hosts:dns:routing-socks5.sh domains-dns-hosts:hosts:routing-socks5.sh \
        domains-direct-block:all:routing-socks5.sh \
        domains-direct-block-ip:all:routing-socks5.sh domains-direct-block-csv:all:routing-socks5.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_ROUTING_SCOPE:-}" ]]
    [[ -z "${PADM_DOCKER_ROUTING_BRANCH:-}" ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-routing-socks5-input]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-routing-warp-input]}" == function ]]
    [[ "${PADM_REGRESSION_SELECTOR_KIND[docker-routing-hosts-input]}" == function ]]

    bash() {
        printf '%s:%s:%s\n' "${PADM_DOCKER_TRADITIONAL_TLS_SCOPE:-full}" \
            "${PADM_DOCKER_TRADITIONAL_TLS_BASE_GROUP:-all}" "${1##*/}" >>"${callLog}"
    }
    : >"${callLog}"
    unset PADM_DOCKER_TRADITIONAL_TLS_SCOPE
    unset PADM_DOCKER_TRADITIONAL_TLS_BASE_GROUP
    runDockerTraditionalTlsRegression
    runDockerTraditionalTlsBaseRegression
    runDockerTraditionalTlsHy2AnyTlsRegression
    runDockerTraditionalTlsNaiveShadowsocksRegression
    runDockerTraditionalTlsTuicTrojanRegression
    runDockerTraditionalTlsTransportsRegression
    printf '%s\n' full:all:traditional-tls.sh base:all:traditional-tls.sh base:hy2-anytls:traditional-tls.sh \
        base:naive-shadowsocks:traditional-tls.sh base:tuic-trojan:traditional-tls.sh \
        transports:all:traditional-tls.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_TRADITIONAL_TLS_SCOPE:-}" ]]
    [[ -z "${PADM_DOCKER_TRADITIONAL_TLS_BASE_GROUP:-}" ]]

    for selector in full:management edit:topology entries:unknown; do
        if PADM_DOCKER_PHASE3_SCOPE="${selector%%:*}" \
            PADM_DOCKER_PHASE3_ENTRIES_BRANCH="${selector#*:}" \
            command bash "${PROJECT_ROOT}/docker/tests/phase3.sh" >"${callLog}" 2>&1; then
            return 1
        fi
        grep -q 'unknown entries branch' "${callLog}"
    done
    for selector in full:all:protocol edit:all:tls entries:all:protocol entries:topology:tls \
        full:all:protocol-xray edit:all:protocol-sing-box entries:all:protocol-xray \
        entries:topology:protocol-sing-box entries:management:unknown; do
        IFS=: read -r scope branch group <<<"${selector}"
        if PADM_DOCKER_PHASE3_SCOPE="${scope}" PADM_DOCKER_PHASE3_ENTRIES_BRANCH="${branch}" \
            PADM_DOCKER_PHASE3_MANAGEMENT_GROUP="${group}" \
            command bash "${PROJECT_ROOT}/docker/tests/phase3.sh" >"${callLog}" 2>&1; then
            return 1
        fi
        grep -q 'unknown management group' "${callLog}"
    done
    bash() {
        printf '%s:%s:%s:%s\n' "${PADM_DOCKER_PHASE3_SCOPE:-full}" \
            "${PADM_DOCKER_PHASE3_ENTRIES_BRANCH:-all}" "${PADM_DOCKER_PHASE3_MANAGEMENT_GROUP:-all}" \
            "${1##*/}" >>"${callLog}"
    }
    : >"${callLog}"
    unset PADM_DOCKER_PHASE3_SCOPE
    unset PADM_DOCKER_PHASE3_ENTRIES_BRANCH
    unset PADM_DOCKER_PHASE3_MANAGEMENT_GROUP
    runDockerPhase3Regression
    runDockerPhase3EditRegression
    runDockerPhase3EntriesRegression
    runDockerPhase3EntriesTopologyRegression
    runDockerPhase3EntriesManagementRegression
    runDockerPhase3EntriesManagementProtocolRegression
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-phase3-entries-management-protocol-xray
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-phase3-entries-management-protocol-sing-box
    for group in ports migrate; do
        PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain "docker-contracts-phase3-protocol-${group}"
    done
    (
        runFrameworkParallelRegressionSelectors() {
            [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 2 &&
                "${PADM_REGRESSION_PARALLEL_SELECTOR_MODE}" == selectors ]] || return 8
            shift
            local part
            for part in "$@"; do "${PADM_REGRESSION_PARALLEL_SELECTOR_RUNNER}" "${part}" || return; done
        }
        for group in {1..5}; do
            PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain "docker-contracts-phase3-protocol-${group}"
        done
    )
    (
        runParallelRegressionRunners() {
            [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 2 && "$2:$4" == reality:tls ]] || return 8
            "$3" && "$5"
        }
        PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-contracts-phase3-protocol-lifecycle
    )
    runDockerPhase3EntriesManagementTlsRegression
    runDockerPhase3EntriesManagementTlsReinstallRegression
    printf '%s\n' full:all:all:phase3.sh edit:all:all:phase3.sh entries:all:all:phase3.sh \
        entries:topology:all:phase3.sh entries:management:all:phase3.sh \
        entries:management:protocol:phase3.sh entries:management:protocol-xray:phase3.sh \
        entries:management:protocol-sing-box:phase3.sh \
        entries:management:protocol-{ports,migrate}:phase3.sh \
        entries:management:protocol-{1..5}-{1,2}:phase3.sh \
        entries:management:protocol-{lifecycle-reality,lifecycle-tls}:phase3.sh \
        entries:management:tls:phase3.sh \
        entries:management:tls-reinstall:phase3.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_PHASE3_SCOPE:-}" ]]
    [[ -z "${PADM_DOCKER_PHASE3_ENTRIES_BRANCH:-}" ]]
    [[ -z "${PADM_DOCKER_PHASE3_MANAGEMENT_GROUP:-}" ]]

    bash() {
        printf '%s:%s:%s\n' "${PADM_DOCKER_PHASE4_SCOPE:-full}" \
            "${PADM_DOCKER_PHASE4_BRANCH:-all}" "${1##*/}" >>"${callLog}"
    }
    : >"${callLog}"
    unset PADM_DOCKER_PHASE4_SCOPE
    unset PADM_DOCKER_PHASE4_BRANCH
    runDockerPhase4Regression
    runDockerPhase4MaintenanceRegression
    runDockerPhase4SettingsRegression
    runDockerPhase4PortRegression
    runDockerPhase4RecoveryRegression
    printf '%s\n' full:all:phase4.sh maintenance:all:phase4.sh lifecycle:settings:phase4.sh \
        lifecycle:port:phase4.sh lifecycle:recovery:phase4.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_PHASE4_SCOPE:-}" && -z "${PADM_DOCKER_PHASE4_BRANCH:-}" ]]

    # 新旧 XHTTP 入口必须传递独立 scope，不能污染后续真实链路。
    : >"${callLog}"
    bash() {
        [[ "$1" != -n ]] || return 0
        printf '%s:%s\n' "${PADM_DOCKER_XHTTP_SCOPE:-full}" "${1##*/}" >>"${callLog}"
    }
    shellcheck() { :; }
    unset PADM_DOCKER_XHTTP_SCOPE
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-xhttp
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-xhttp-validation
    runDockerXhttpPresetRegression
    runDockerXhttpPaddingRegression
    runDockerXhttpHeadersRegression
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-xhttp-limits
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-xhttp-download
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-xhttp-rollback
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-xhttp-real
    printf '%s\n' full:xhttp.sh validation:xhttp.sh edit-preset:xhttp.sh \
        edit-padding:xhttp.sh edit-headers:xhttp.sh edit-limits:xhttp.sh edit-download:xhttp.sh \
        rollback:xhttp.sh full:xhttp-real.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_XHTTP_SCOPE:-}" ]]

    # TUIC 定向入口继续串接 Hy2 基线，新增管理测试不另建重复 selector。
    : >"${callLog}"
    bash() { printf '%s\n' "${1##*/}" >>"${callLog}"; }
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-tuic
    printf '%s\n' tuic.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"

    : >"${callLog}"
    bash() {
        printf '%s:%s\n' "${PADM_DOCKER_HOPPING_TUIC_ONLY:-0}" "${1##*/}" >>"${callLog}"
    }
    unset PADM_DOCKER_HOPPING_TUIC_ONLY
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-port-hopping-tuic-real
    runDockerPortHoppingTargetRealRegression
    printf '%s\n' 1:port-hopping-target-real.sh 0:port-hopping-target-real.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    [[ -z "${PADM_DOCKER_HOPPING_TUIC_ONLY:-}" ]]

    : >"${callLog}"
    python3() { printf '%s\n' "${*}" >>"${callLog}"; }
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-control-log-cron-real
    printf '%s\n' "${PROJECT_ROOT}/docker/tests/control-two-deployment-real.py --log-schedule-cron-only" >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"

    : >"${callLog}"
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-xhttp-front-real
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-xhttp-benchmark
    printf '%s\n' "${PROJECT_ROOT}/docker/tests/xhttp-front-real.py" \
        "${PROJECT_ROOT}/docker/tests/xhttp-front-real.py --benchmark" >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"

    # 两种共存入口共用矩阵，必须精确选择协议，不能误跑默认 Vision。
    : >"${callLog}"
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-reality-stream-cli-real
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-reality-stream-xhttp-cli-real
    printf '%s\n' "${PROJECT_ROOT}/docker/tests/reality-stream-cli-real.py --selected vision" \
        "${PROJECT_ROOT}/docker/tests/reality-stream-cli-real.py --selected xhttp" >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"

    : >"${callLog}"
    bash() { printf '%s\n' "$1" >>"${callLog}"; }
    PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain docker-reality-mldsa65-real
    printf '%s\n' "${PROJECT_ROOT}/docker/tests/reality-mldsa65-real.sh" >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
)

runRegressionTargetedBatchHelpers() (
    local captureState=
    regressionCaptureFixture() { captureState=changed; return 7; }
    regressionExpectStatus 7 regressionCaptureFixture
    [[ "${captureState}" == "changed" ]]
    regressionExpectFailure false
    regressionExpectStatus 1 regressionExpectFailure true

    runParallelRegressionRunners "${TMP_DIR}/targeted-batch-helpers-parallel-${BASHPID:-$$}" \
        core-selection-retry-action runCoreSelectionRetryActionRegression \
        configured-account-helpers runConfiguredAccountHelpersRegression \
        sync-append-local-user-batch runSubscriptionSyncAppendLocalUserBatchRegression \
        traffic-account-id-map-helper runTrafficAccountIdMapHelperRegression \
        subscription-remote-sources-no-reverse-decode runRemoteSubscribeSourcesAvoidReverseDecodeRegression \
        config-transaction runConfigTransactionRegression \
        padm-bbr-managed-cleanup runPadmBbrManagedCleanupRegression \
        alone-nginx-backup-manual-check runNginxBackupManualCheckRegression
)

runRegressionCaseLoaderContract() (
    set -euo pipefail
    local entry="${PROJECT_ROOT}/shell/subscription_groups_regression.sh"
    local casesDir="${PROJECT_ROOT}/shell/regression/cases"
    local load="${casesDir}/load.sh"
    local sourceLog="${TMP_DIR}/regression-case-loader-top-level-source.log"
    local compatibilityPattern='LegacyLeafWith''Compat|FastLeafWith''Compat|PADM_REGRESSION_LEGACY_FIXTURES_''LOADED|--re''use([[:space:]]|$)'
    local suiteFile caseFile selector runner runnerArgs
    local -a expectedCases=(
        shared fast static_sites protocol_capabilities platform routing runtime reality reality_monitor reality_monitor_descriptor tls ui menu_workflow subscription
        transaction_core transaction_system remote_control subscription_state
    )
    local -a casePaths=()
    local -a runnerArgv=()

    [[ "$(grep -Fxc 'source "${SCRIPT_DIR}/regression/cases/load.sh"' "${entry}")" -eq 1 ]] || return 1
    ! grep -Eq 'source .*regression/cases/(shared|fast|protocol_capabilities|platform|routing|runtime|reality|reality_monitor|reality_monitor_descriptor|tls|ui|menu_workflow|subscription|transaction_core|transaction_system|remote_control|subscription_state)[.]sh' "${entry}" || return 1
    [[ "$(grep -Ec '^source "\$\{REGRESSION_CASES_DIR\}/[^/]+[.]sh"$' "${load}")" -eq "${#expectedCases[@]}" ]] || return 1
    for caseFile in "${expectedCases[@]}"; do
        [[ "$(grep -Fxc "source \"\${REGRESSION_CASES_DIR}/${caseFile}.sh\"" "${load}")" -eq 1 ]] || return 1
        casePaths+=("${casesDir}/${caseFile}.sh")
    done
    : >"${sourceLog}"
    runRegressionCaseLoadBoundaryProbe \
        "${PROJECT_ROOT}" "${sourceLog}" "${casePaths[@]}" || return 1
    [[ ! -s "${sourceLog}" ]] || return 1
    for suiteFile in "${PROJECT_ROOT}"/shell/regression/suites/*.sh; do
        ! grep -Eq '^[[:space:]]*(PADM_REGRESSION_SOURCE_ONLY=1[[:space:]]+)?source[[:space:]]+[^[:space:]=]' "${suiteFile}" || return 1
    done
    ! grep -R -E -- "${compatibilityPattern}" \
        "${PROJECT_ROOT}/shell/regression" "${entry}" || return 1

    validateRegressionRegistry || return 1
    for selector in "${PADM_REGRESSION_REGISTERED_SELECTORS[@]}"; do
        [[ "${PADM_REGRESSION_SELECTOR_KIND[${selector}]}" == function ]] || continue
        runner=${PADM_REGRESSION_SELECTOR_RUNNER[${selector}]}
        declare -F "${runner}" >/dev/null || return 1
        [[ "${runner}" == runRegressionStep ]] || continue
        runnerArgs=${PADM_REGRESSION_SELECTOR_RUNNER_ARGS[${selector}]:-}
        runnerArgv=()
        mapfile -t runnerArgv <<<"${runnerArgs}"
        [[ "${#runnerArgv[@]}" -ge 2 ]] || return 1
        declare -F "${runnerArgv[1]}" >/dev/null || return 1
    done
)

runDockerPortHoppingParallelContract() (
    set -euo pipefail
    local callLog="${TMP_DIR}/hopping-parallel-contract.log"
    local expectedLog="${TMP_DIR}/hopping-parallel-contract.expected"
    local status=0
    runRegressionStep() {
        case "$*" in
        "hopping-config runDockerPortHoppingConfigRegression"|"hopping-read-only python3 ${PROJECT_ROOT}/docker/tests/port-hopping-preflight.py")
            printf '%s\n' "$1" >>"${callLog}" ;;
        *) return 8 ;;
        esac
    }
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 4 && "${hoppingChecksShared}" == 1 ]] || return 8
        shift
        printf '%s\n' "$@" >>"${callLog}"
        return 7
    }
    : >"${callLog}"
    runDockerPortHoppingPreflightRegression || status=$?
    [[ "${status}" == 7 ]]
    printf '%s\n' hopping-read-only \
        hopping-target runDockerPortHoppingTargetRegression \
        hopping-guarded runDockerPortHoppingGuardedRegression \
        hopping-config runDockerPortHoppingConfigRegression \
        hopping-ownership runDockerPortHoppingOwnershipRegression \
        hopping-probe runDockerPortHoppingProbeRegression >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"

    # 定向检查不能漏库；同轮预检与重定向合起来每个文件恰好检查一次。
    bash() { :; }
    sh() { :; }
    python3() { :; }
    runRegressionStep() { :; }
    runParallelRegressionRunners() {
        [[ "$1" == */redirect-focused-* ]] || return 0
        [[ "$2" == ownership && "$4" == management ]] || return 8
        "$3" && "$5"
    }
    shellcheck() {
        [[ "$1" == --severity=error && $# -gt 1 ]] || return 8
        shift
        printf '%s\n' "${@#"${PROJECT_ROOT}/docker/"}"
    }
    runDockerRedirectOwnershipRegression >"${callLog}"
    printf '%s\n' images/net/entrypoint.sh lib/{setup,menu,services,lifecycle}.sh \
        tests/redirect-{ownership,management}.sh >"${expectedLog}"
    cmp -s "${expectedLog}" "${callLog}"
    local hoppingChecksShared=1
    runDockerPortHoppingConfigRegression >"${callLog}"
    runDockerPortHoppingGuardedRegression >>"${callLog}"
    runDockerPortHoppingTargetRegression >>"${callLog}"
    runDockerPortHoppingProbeRegression >>"${callLog}"
    runDockerRedirectOwnershipRegression >>"${callLog}"
    printf '%s\n' lib/bundle.sh tests/port-hopping-{config,target,start,target-real}.sh >>"${expectedLog}"
    cmp -s <(sort "${expectedLog}") <(sort "${callLog}")
    shellcheck() { return 9; }
    regressionExpectStatus 9 runDockerRedirectOwnershipRegression
    regressionExpectStatus 9 runDockerPortHoppingConfigRegression
    regressionExpectStatus 9 runDockerPortHoppingGuardedRegression
)

runDockerPortHoppingTargetParallelContract() (
    local callLog="${TMP_DIR}/hopping-target-parallel.log" status=0
    bash() { [[ "$1" == -n ]]; }
    shellcheck() { :; }
    python3() { :; }
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 2 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }
    runDockerPortHoppingTargetRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'hopping-target-cases\nrunDockerPortHoppingTargetCasesRegression\nhopping-start\nrunDockerPortHoppingStartRegression' ]]
    status=0
    shellcheck() { return 9; }
    : >"${callLog}"
    runDockerPortHoppingTargetRegression || status=$?
    [[ "${status}" == 1 && ! -s "${callLog}" ]]
)

runDockerXhttpParallelContract() (
    local callLog="${TMP_DIR}/xhttp-edit-parallel.log" status=0
    bash() { [[ "$1" == -n ]]; }
    shellcheck() { :; }
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 5 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }
    runDockerXhttpEditRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'xhttp-preset\nrunDockerXhttpPresetRegression\nxhttp-padding\nrunDockerXhttpPaddingRegression\nxhttp-headers\nrunDockerXhttpHeadersRegression\nxhttp-limits\nrunDockerXhttpLimitsRegression\nxhttp-download\nrunDockerXhttpDownloadRegression\nxhttp-front\nrunDockerXhttpFrontRegression' ]] ||
        return 1

    shellcheck() { return 9; }
    runFrameworkParallelRegressionSelectorListWithJobs() {
        printf '%s\n' "$@" >>"${callLog}"
    }
    : >"${callLog}"
    regressionExpectStatus 9 runRegisteredRegressionSelector docker-xhttp-edit &&
        regressionExpectStatus 9 runRegisteredRegressionSelector docker-contracts-xhttp-edit-a &&
        regressionExpectStatus 9 runRegisteredRegressionSelector docker-contracts-xhttp-edit-b &&
        [[ ! -s "${callLog}" ]]
)

runDockerRecoveryParallelContract() (
    local callLog="${TMP_DIR}/recovery-apply-parallel.log" status=0 scope
    bash() {
        [[ "$1" == -n ]] || printf '%s\n' "${PADM_DOCKER_RECOVERY_SCOPE:-all}" >>"${callLog}"
    }
    shellcheck() { :; }
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 3 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }
    unset PADM_DOCKER_RECOVERY_SCOPE
    runDockerRecoveryApplyRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'recovery-core\nrunDockerRecoveryCoreApplyRegression\nrecovery-atomic\nrunDockerRecoveryAtomicApplyRegression\nrecovery-variants\nrunDockerRecoveryVariantsApplyRegression' ]]
    : >"${callLog}"
    for scope in core atomic variants wireguard webroot controller; do
        PADM_DOCKER_RECOVERY_SCOPE="${scope}" runDockerRecoveryApplyRegression
    done
    [[ "$(<"${callLog}")" == $'core\natomic\nvariants\nwireguard\nwebroot\ncontroller' ]]
    : >"${callLog}"
    for scope in core atomic variants; do
        PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain "docker-recovery-apply-${scope}"
    done
    [[ "$(<"${callLog}")" == $'core\natomic\nvariants' ]]
    status=0
    shellcheck() { return 9; }
    : >"${callLog}"
    runDockerRecoveryApplyRegression || status=$?
    [[ "${status}" == 1 && ! -s "${callLog}" ]]

    bash() { [[ "${PADM_DOCKER_RECOVERY_SCOPE}" == "${scope}" && "${PADM_REGRESSION_PARALLEL_JOBS}" == 1 ]]; }
    scope=core
    PADM_REGRESSION_PARALLEL_JOBS=3 runDockerRecoveryCoreApplyRegression
    scope=atomic
    PADM_REGRESSION_PARALLEL_JOBS=3 runDockerRecoveryAtomicApplyRegression
    scope=variants
    PADM_REGRESSION_PARALLEL_JOBS=3 runDockerRecoveryVariantsApplyRegression
)

runDockerTProxyParallelContract() (
    local callLog="${TMP_DIR}/tproxy-ownership-parallel.log" status=0
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 2 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }
    runDockerTProxyOwnershipRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'ownership\nrunDockerTProxyOwnershipOnlyRegression\nmanagement\nrunDockerTProxyManagementRegression' ]]
)

runDockerRoutingParallelContract() (
    local callLog="${TMP_DIR}/routing-lifecycle-parallel.log" status=0
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == "${expectedJobs}" ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }
    local expectedJobs=2
    runDockerRoutingCoreNetworkLifecycleRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'routing-warp\nrunDockerRoutingWarpLifecycleRegression\nrouting-ipv6\nrunDockerRoutingIpv6LifecycleRegression' ]]
    expectedJobs=3
    status=0
    runDockerRoutingCorePolicyLifecycleRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'routing-region\nrunDockerRoutingRegionLifecycleRegression\nrouting-bt\nrunDockerRoutingBtLifecycleRegression\nrouting-socks5\nrunDockerRoutingSocks5LifecycleRegression' ]]
    expectedJobs=2
    status=0
    runDockerRoutingDnsHostsWorkflowRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'routing-dns\nrunDockerRoutingDnsWorkflowRegression\nrouting-hosts\nrunDockerRoutingHostsWorkflowRegression' ]]
)

runDockerTraditionalTlsParallelContract() (
    local callLog="${TMP_DIR}/traditional-tls-base-parallel.log" status=0
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 3 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }
    PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerTraditionalTlsBaseRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'tls-hy2-anytls\nrunDockerTraditionalTlsHy2AnyTlsRegression\ntls-naive-shadowsocks\nrunDockerTraditionalTlsNaiveShadowsocksRegression\ntls-tuic-trojan\nrunDockerTraditionalTlsTuicTrojanRegression' ]]
)

runDockerPhase4ParallelContract() (
    local callLog="${TMP_DIR}/phase4-lifecycle-parallel.log" status=0
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 3 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }
    runDockerPhase4LifecycleRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'lifecycle-settings\nrunDockerPhase4SettingsRegression\nlifecycle-port\nrunDockerPhase4PortRegression\nlifecycle-recovery\nrunDockerPhase4RecoveryRegression' ]]
)

runDockerSetupTransportsParallelContract() (
    local callLog="${TMP_DIR}/setup-transports-parallel.log" status=0
    runParallelRegressionRunners() {
        [[ "${PADM_REGRESSION_PARALLEL_JOBS}" == 3 ]] || return 8
        shift
        printf '%s\n' "$@" >"${callLog}"
        return 7
    }
    PADM_DOCKER_CONTRACTS_SHARED_CHECKS=1 runDockerSetupTransportsRegression || status=$?
    [[ "${status}" == 7 ]]
    [[ "$(<"${callLog}")" == $'setup-ws-vmess\nrunDockerSetupWsVmessRegression\nsetup-trojan\nrunDockerSetupTrojanRegression\nsetup-httpupgrade\nrunDockerSetupHttpupgradeRegression' ]]
)

runRegressionDispatcherContracts() {
    runRegressionStep registry-runner-args runRegressionRegistryRunnerArgsContract
    runRegressionStep parallel-selector-limit runRegressionParallelSelectorLimitCompositionRegression
    runRegressionStep parallel-interrupt-cleans-children runFrameworkParallelInterruptCleansChildrenContract
    runRegressionStep parallel-collects-exited-child runParallelSelectorCollectsExitedChildWithoutRcContract
    runRegressionStep transaction-system-dispatches-children-once runTransactionSystemAggregateDispatchesChildrenExactlyOnceContract
    runRegressionStep parallel-selector-list-with-jobs runFrameworkParallelSelectorListWithJobsContract
    runRegressionStep docker-contracts-aggregate runRegressionDockerContractsAggregateContract
    runRegressionStep hopping-parallel runDockerPortHoppingParallelContract
    runRegressionStep hopping-target-parallel runDockerPortHoppingTargetParallelContract
    runRegressionStep xhttp-parallel runDockerXhttpParallelContract
    runRegressionStep recovery-parallel runDockerRecoveryParallelContract
    runRegressionStep tproxy-parallel runDockerTProxyParallelContract
    runRegressionStep routing-parallel runDockerRoutingParallelContract
    runRegressionStep traditional-tls-parallel runDockerTraditionalTlsParallelContract
    runRegressionStep phase4-parallel runDockerPhase4ParallelContract
    runRegressionStep setup-transports-parallel runDockerSetupTransportsParallelContract
}

registerRegressionFunctionLeaf regression-dispatcher-contract runRegressionDispatcherContracts
registerRegressionFunctionLeaf regression-docker-contracts-matrix runRegressionDockerContractsAggregateContract
registerRegressionFunctionLeaf framework-parallel-selector-list-with-jobs runFrameworkParallelSelectorListWithJobsContract
registerRegressionFunctionLeaf targeted-batch-helpers runRegressionTargetedBatchHelpers
registerRegressionFunctionLeaf regression-case-loader-contract runRegressionCaseLoaderContract
