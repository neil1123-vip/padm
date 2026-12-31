#!/usr/bin/env bash
set -euo pipefail

project_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
mapfile -t installers < <(
    sed -nE 's/^[[:space:]]*(-[[:space:]]*)?uses:[[:space:]]+sigstore\/cosign-installer@([^[:space:]#]+).*$/\2/p' \
        "${project_root}"/.github/workflows/*.yml | sort -u
)
[[ "${#installers[@]}" -eq 1 ]] || {
    echo 'Cosign installer references must match across workflows.' >&2
    exit 1
}
printf 'Cosign installer: %s\n' "${installers[0]}"
version=$(cosign version --json | jq -er '.gitVersion')
for workflow in build-images docker-ci create_release; do
    expected=$(awk '$1 == "cosign-release:" { print $2 }' "${project_root}/.github/workflows/${workflow}.yml")
    [[ "${version}" == "${expected}" ]] || {
        echo "Cosign ${version} does not match ${workflow}.yml (${expected})" >&2
        exit 1
    }
done
printf 'Cosign: %s\n' "${version}"

umask 077
directory=$(mktemp -d)
trap 'rm -rf -- "${directory}"' EXIT
printf '{"release":"cosign-ci-check"}\n' >"${directory}/manifest.json"
COSIGN_PASSWORD='' cosign generate-key-pair --output-key-prefix "${directory}/cosign"
# 仅离线自测使用无服务配置和本地公钥，不访问 OIDC 或上传透明日志。
cosign signing-config create --out "${directory}/signing-config.json"
COSIGN_PASSWORD='' cosign sign-blob --yes --key "${directory}/cosign.key" \
    --signing-config "${directory}/signing-config.json" \
    --bundle "${directory}/bundle.json" "${directory}/manifest.json"
jq -e '.mediaType == "application/vnd.dev.sigstore.bundle.v0.3+json"' "${directory}/bundle.json" >/dev/null
verify=(cosign verify-blob --rekor-threshold=0 --key "${directory}/cosign.pub"
    --bundle "${directory}/bundle.json" "${directory}/manifest.json")
"${verify[@]}"
printf 'tampered\n' >>"${directory}/manifest.json"
if "${verify[@]}" >"${directory}/tampered.log" 2>&1; then
    echo 'Cosign accepted a tampered manifest.' >&2
    exit 1
fi
printf 'cosign-signature-check-ok\n'
