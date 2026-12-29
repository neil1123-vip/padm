#!/usr/bin/env bash
set -euo pipefail

# 各 runner 从相同父提交重建版本提交，固定作者和时间，推送前再核对 SHA。
version=$1
timestamp=$2
if [[ -n "${timestamp}" ]]; then
    [[ "${timestamp}" =~ ^[0-9]+$ ]]
    bash docker/release.sh set-version "${version}"
    git add shell/core/version.sh versions.lock
    export GIT_AUTHOR_DATE="@${timestamp} +0000" GIT_COMMITTER_DATE="@${timestamp} +0000"
    git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
        commit -q -m "chore(release): v${version}" -- shell/core/version.sh versions.lock
else
    bash docker/release.sh validate-lock "${version}" >/dev/null
fi
git rev-parse HEAD
