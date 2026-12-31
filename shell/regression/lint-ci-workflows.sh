#!/usr/bin/env bash
set -euo pipefail

[[ "$(uname -s)/$(uname -m)" == Linux/x86_64 ]] || {
    echo 'Unsupported Actionlint runner architecture' >&2
    exit 1
}
directory=$(mktemp -d)
trap 'rm -rf -- "${directory}"' EXIT
archive="${directory}/actionlint.tar.gz"
curl -fLSs --retry 3 --connect-timeout 10 --max-time 120 \
    'https://github.com/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz' \
    -o "${archive}"
printf '%s  %s\n' '8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8' "${archive}" |
    sha256sum --check
tar -xzf "${archive}" -C "${directory}" actionlint
"${directory}/actionlint" -color

lock_tool="${directory}/gh-actions-lock"
curl -fLSs --retry 3 --connect-timeout 10 --max-time 120 \
    'https://github.com/github/gh-actions-lock/releases/download/v0.5.1/linux-amd64' \
    -o "${lock_tool}"
printf '%s  %s\n' '94009f287cfcc046ff371824824c203a8a44c981ca2dac344052744897c29c3a' "${lock_tool}" |
    sha256sum --check
chmod +x "${lock_tool}"
"${lock_tool}" --verify
