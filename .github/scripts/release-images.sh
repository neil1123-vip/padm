#!/usr/bin/env bash
set -euo pipefail

results="${RUNNER_TEMP}/image-results"
mkdir -p "${results}"

# 每个镜像独立写入索引、签名证据和 Cosign 信任根缓存。
publish_image() {
    local name=$1 previous
    export TUF_ROOT="${RUNNER_TEMP}/sigstore-${name}"
    previous=$(jq -er --arg name "${name}" '.[] | select(.name == $name) | .reference | strings' <<<"${IMAGES}")
    image_ref="${PADM_REGISTRY}/padm-${name}:${PADM_RELEASE_VERSION}"
    raw_file="${results}/imagetools-${name}.json"
    if [[ -n "${previous}" ]]; then
        image_ref=${previous%@*}
        index_digest=${previous##*@}
    else
        refs=()
        for arch in amd64 arm64; do
            result="${RUNNER_TEMP}/platforms/${name}-${arch}.json"
            digest=$(jq -er '.digest | select(test("^sha256:[0-9a-f]{64}$"))' "${result}")
            refs+=("${PADM_REGISTRY}/padm-${name}@${digest}")
        done
        metadata="${RUNNER_TEMP}/index-${name}.json"
        docker buildx imagetools create --tag "${image_ref}" --metadata-file "${metadata}" "${refs[@]}"
        index_digest=$(jq -er '."containerimage.descriptor".digest' "${metadata}")
    fi
    [[ "${index_digest}" =~ ^sha256:[0-9a-f]{64}$ ]] || {
        echo "Unable to resolve index digest" >&2
        exit 1
    }
    docker buildx imagetools inspect "${image_ref}@${index_digest}" --raw >"${raw_file}"
    jq -e '
        [.manifests[]? | select(.platform.os == "linux" and
            (.platform.architecture == "amd64" or .platform.architecture == "arm64"))] |
        length == 2 and (map(.platform.architecture) | sort) == ["amd64", "arm64"] and
        all(.[]; .digest | test("^sha256:[0-9a-f]{64}$"))
    ' "${raw_file}" >/dev/null
    jq -e '
        . as $index |
        all(.manifests[] | select(.platform.os == "linux");
            .digest as $digest | any($index.manifests[];
                .annotations["vnd.docker.reference.type"] == "attestation-manifest" and
                .annotations["vnd.docker.reference.digest"] == $digest))
    ' "${raw_file}" >/dev/null
    if [[ -z "${previous}" ]]; then
        jq -e --slurpfile amd64 "${RUNNER_TEMP}/platforms/${name}-amd64.json" \
            --slurpfile arm64 "${RUNNER_TEMP}/platforms/${name}-arm64.json" '
            [.manifests[] | select(.platform.os == "linux") | {key: .platform.architecture, value: .digest}] |
            from_entries == {amd64: $amd64[0].platform_digest, arm64: $arm64[0].platform_digest}
        ' "${raw_file}" >/dev/null
        cosign sign --yes "${image_ref}@${index_digest}"
    fi
    cosign verify "${image_ref}@${index_digest}" \
        --certificate-identity-regexp "${PADM_COSIGN_IDENTITY_REGEX}" \
        --certificate-oidc-issuer "${PADM_COSIGN_OIDC_ISSUER}" \
        >"${results}/cosign-${name}.json"
    jq -n \
        --arg name "${name}" \
        --arg reference "${image_ref}@${index_digest}" \
        --arg index_digest "${index_digest}" \
        --slurpfile raw "${raw_file}" \
        '{name: $name, reference: $reference, index_digest: $index_digest,
            platforms: ([$raw[0].manifests[]? |
                select(.platform.os == "linux" and
                    (.platform.architecture == "amd64" or .platform.architecture == "arm64")) |
                {key: ("linux/" + .platform.architecture), value: .digest}] | from_entries)}' \
        >"${results}/${name}.json"
}

pids=()
for name in xray sing-box nginx ops net; do
    publish_image "${name}" &
    pids+=("$!")
done
status=0
for pid in "${pids[@]}"; do
    wait "${pid}" || status=$?
done
exit "${status}"
