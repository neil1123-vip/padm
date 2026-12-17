#!/usr/bin/env bash

if [[ "${PADM_REGRESSION_FRAMEWORK_RUNTIME_LOADED:-}" == "1" ]]; then
    return 0 2>/dev/null || exit 0
fi
PADM_REGRESSION_FRAMEWORK_RUNTIME_LOADED=1

cleanupRegressionProcessGroups() {
    local pid attempt
    local -a groups=()

    trap - EXIT INT TERM
    for pid in "$@"; do
        [[ -z "${pid}" ]] || groups+=("-${pid}")
    done
    (( ${#groups[@]} )) || return 0
    kill -TERM -- "${groups[@]}" 2>/dev/null || true
    # 给嵌套调度器时间向下传递 TERM，所有进程组共用一秒宽限。
    for ((attempt = 0; attempt < 20; attempt++)); do
        kill -0 -- "${groups[@]}" 2>/dev/null || break
        sleep 0.05
    done
    kill -KILL -- "${groups[@]}" 2>/dev/null || true
    for pid in "$@"; do
        [[ -n "${pid}" ]] || continue
        wait "${pid}" 2>/dev/null || true
    done
}

runRegressionRunnerFunction() { "$1"; }

runParallelRegressionRunners() {
    local orchestrationRoot=$1
    shift
    if [[ $# -eq 0 || $(( $# % 2 )) -ne 0 ]]; then
        printf 'runParallelRegressionRunners expects label/runner pairs\n' >&2
        return 2
    fi
    PADM_REGRESSION_PARALLEL_SELECTOR_RUNNER=runRegressionRunnerFunction \
        PADM_REGRESSION_PARALLEL_SELECTOR_MODE=pairs \
        runFrameworkParallelRegressionSelectors "${orchestrationRoot}" "$@"
}

runFrameworkParallelRegressionSelectors() (
    local orchestrationRoot=$1
    shift
    local -a labels=()
    local -a selectors=()
    local -a outputPaths=()
    local -a pids=()
    local selectorRunner="${PADM_REGRESSION_PARALLEL_SELECTOR_RUNNER:-runRegisteredRegressionMain}"
    local selectorMode="${PADM_REGRESSION_PARALLEL_SELECTOR_MODE:-selectors}"
    local status=0
    local maxJobs="${PADM_REGRESSION_PARALLEL_JOBS:-0}"
    local nextIndex=0
    local i rc madeProgress

    if [[ $# -eq 0 ]]; then
        printf 'runFrameworkParallelRegressionSelectors expects at least one selector\n' >&2
        return 2
    fi

    mkdir -p "${orchestrationRoot}"
    case "${selectorMode}" in
    pairs)
        if (( $# % 2 != 0 )); then
            printf 'runFrameworkParallelRegressionSelectors expects label/selector pairs\n' >&2
            return 2
        fi
        while [[ $# -gt 0 ]]; do
            labels+=("$1")
            selectors+=("$2")
            shift 2
        done
        ;;
    selectors)
        labels=("$@")
        selectors=("$@")
        ;;
    *)
        printf 'unknown parallel selector mode: %s\n' "${selectorMode}" >&2
        return 2
        ;;
    esac

    if ! [[ "${maxJobs}" =~ ^[0-9]+$ ]] || [[ "${maxJobs}" -le 0 ]]; then
        maxJobs=${#selectors[@]}
    fi

    set -m
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'cleanupRegressionProcessGroups "${pids[@]}"' EXIT

    set +e
    while (( nextIndex < ${#selectors[@]} || ${#pids[@]} )); do
        while (( nextIndex < ${#selectors[@]} && ${#pids[@]} < maxJobs )); do
            i=${nextIndex}
            # 同一目录可复用，单轮内的显示标签也可能重复。
            outputPaths[$i]="${orchestrationRoot}/${labels[$i]}.${BASHPID}.${i}"
            if [[ "${PADM_REGRESSION_VERBOSE:-}" == "1" ]]; then
                printf 'regression-dispatch:%s\n' "${labels[$i]}"
            fi
            (
                trap - EXIT INT TERM
                set +m
                runRegressionStep "${labels[$i]}" "${selectorRunner}" "${selectors[$i]}"
                rc=$?
                printf '%s\n' "${rc}" >"${outputPaths[$i]}.rc"
                exit "${rc}"
            ) >"${outputPaths[$i]}.log" 2>&1 &
            pids[$i]=$!
            nextIndex=$((nextIndex + 1))
        done

        madeProgress=
        # 只检查运行中的子进程。先回收再读状态文件，避免读到刚创建的空文件。
        for i in "${!pids[@]}"; do
            if [[ ! -f "${outputPaths[$i]}.rc" ]] && kill -0 "${pids[$i]}" 2>/dev/null; then
                continue
            fi
            wait "${pids[$i]}" 2>/dev/null
            rc=$?
            unset 'pids[i]'
            [[ ! -s "${outputPaths[$i]}.rc" ]] || rc=$(<"${outputPaths[$i]}.rc")
            [[ ! -f "${outputPaths[$i]}.log" ]] || cat "${outputPaths[$i]}.log"
            (( status == 0 )) && status=${rc}
            madeProgress=1
        done
        if [[ -z "${madeProgress}" ]]; then
            wait -n 2>/dev/null || :
        fi
    done
    trap - EXIT INT TERM
    return "${status}"
)

runFrameworkParallelRegressionSelectorList() {
    local orchestrationRoot=$1
    local selectorListFn=$2
    shift 2
    local -a selectors=()
    local -a selectorPairs=()
    local selector

    mapfile -t selectors < <("${selectorListFn}" "$@")
    for selector in "${selectors[@]}"; do
        [[ -n "${selector}" ]] || continue
        selectorPairs+=("${selector}" "${selector}")
    done

    PADM_REGRESSION_PARALLEL_SELECTOR_MODE=pairs \
        runFrameworkParallelRegressionSelectors "${orchestrationRoot}" \
        "${selectorPairs[@]}"
}

runFrameworkParallelRegressionSelectorListWithJobs() {
    local orchestrationRoot=$1
    local selectorListFn=$2

    shift 2
    local jobs=${1:-}
    if [[ $# -gt 0 ]]; then
        shift
    fi

    PADM_REGRESSION_PARALLEL_JOBS="${PADM_REGRESSION_PARALLEL_JOBS:-${jobs}}" \
        runFrameworkParallelRegressionSelectorList "${orchestrationRoot}" "${selectorListFn}" "$@"
}

runFrameworkSequentialRegressionSelectorList() {
    local selectorListFn=$1
    local status=0
    local hadErrexit=0
    shift
    local -a selectors=()
    local selector

    mapfile -t selectors < <("${selectorListFn}" "$@")
    case $- in
    *e*) hadErrexit=1; set +e ;;
    esac
    for selector in "${selectors[@]}"; do
        [[ -n "${selector}" ]] || continue
        PADM_REGRESSION_SUPPRESS_DONE=1 runRegisteredRegressionMain "${selector}"
        status=$?
        if (( status != 0 )); then
            break
        fi
    done
    if (( hadErrexit )); then
        set -e
    fi
    return "${status}"
}
