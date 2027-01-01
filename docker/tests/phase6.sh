#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/padm-docker-phase6.XXXXXX")
MOCK_BIN=${TEST_ROOT}/bin
STATE_ROOT=${TEST_ROOT}/state
DOCKER_LOG=${TEST_ROOT}/docker.log
MANIFEST=${TEST_ROOT}/release-manifest.json
CONTROL_SOURCE=${TEST_ROOT}/control-old
CONTROL_BUNDLE=${TEST_ROOT}/control-new.tar.gz
FAILED_CONTROL_BUNDLE=${TEST_ROOT}/control-failed.tar.gz
LEGACY_CONTROL_BUNDLE=${TEST_ROOT}/control-legacy.tar.gz
COMPAT_CONTROL_BUNDLE=${TEST_ROOT}/control-v2.tar.gz
OLD_DIGEST=$(printf '1%.0s' {1..64})
NEW_DIGEST=$(printf '2%.0s' {1..64})
ROLLBACK_DIGEST=$(printf '3%.0s' {1..64})
REF_PREFIX=ghcr.io/example/padm
mkdir -p "${MOCK_BIN}" "${STATE_ROOT}"/{.bundles,backups,config/xray,config/sing-box,config/nginx,config/net,data/subscription,logs,secrets,locks}
trap 'rm -rf -- "${TEST_ROOT}"' EXIT

fail() {
    printf 'docker-phase6-regression-fail: %s\n' "$*" >&2
    exit 1
}

for tool in bash jq sha256sum awk sed find mktemp stat tar readlink; do
    command -v "${tool}" >/dev/null 2>&1 || fail "missing tool: ${tool}"
done

cat >"${MOCK_BIN}/docker" <<'EOF'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >>"${FAKE_DOCKER_LOG:?}"
case "${1:-}" in
compose)
    [[ "${2:-}" == version ]] && { printf 'v2.29.1\n'; exit 0; }
    # 模拟 Compose 默认读取 stdin，防止核心循环漏掉第二个核心。
    if [[ " ${*} " == *' run '* ]]; then
        [[ " ${*} " != *' --add-host '* ]] || exit 1
        cat >/dev/null
    fi
    [[ " ${*} " != *' run --rm --no-deps sing-box version '* ]] ||
        printf 'sing-box version 1.14.0\nTags: with_quic,with_v2ray_api\n'
    [[ " ${*} " != *' run --rm --no-deps xray version '* ]] ||
        printf 'Xray 26.8.29 (Xray, Penetrates Everything.)\n'
    if [[ " ${*} " == *' --project-name padm-docker-assess-'* ]]; then
        [[ -z "${PADM_DOCKER_ROOT:-}${PADM_NET_ROOT:-}${PADM_XRAY_IMAGE:-}${PADM_SINGBOX_IMAGE:-}${PADM_NGINX_IMAGE:-}${PADM_OPS_IMAGE:-}${PADM_NET_IMAGE:-}" ]] ||
            exit 1
        previous=
        for arg in "$@"; do
            if [[ "${previous}" == --file ]]; then
                if [[ "${arg}" == */compose.nginx-check.json ]]; then
                    jq -e '.services.nginx.extra_hosts | index("xray:127.0.0.1") != null' \
                        "${arg}" >/dev/null || exit 1
                else
                    jq -e '.name == .networks.default.name and (.name | startswith("padm-docker-assess-"))' \
                        "${arg}" >/dev/null || exit 1
                fi
            fi
            previous=${arg}
        done
    fi
    if [[ -n "${FAKE_DOCKER_FAIL_CHECK:-}" && " ${*} " == *" ${FAKE_DOCKER_FAIL_CHECK} "* ]]; then
        exit 1
    fi
    if [[ " ${*} " == *' XRAY_JSON_STRICT=true xray -test -config /etc/padm/xray/.assessment-strict-probe.json '* &&
        "${FAKE_DOCKER_STRICT_UNSUPPORTED:-0}" != 1 ]]; then
        printf 'json: unknown field "padm_assessment_unknown_field"\n' >&2
        exit 1
    fi
    if [[ " ${*} " == *' up -d '* && "${FAKE_DOCKER_FAIL_UP:-0}" == 1 &&
        ! -e "${FAKE_DOCKER_FAIL_MARK:?}" ]]; then
        : >"${FAKE_DOCKER_FAIL_MARK}"
        exit 1
    fi
    [[ " ${*} " != *' down '* || "${FAKE_DOCKER_FAIL_DOWN:-0}" != 1 ]] || exit 1
    ;;
ps) ;;
pull) ;;
image) ;;
*) exit 0 ;;
esac
EOF
chmod 0755 "${MOCK_BIN}/docker"
printf '#!/usr/bin/env bash\nexit 0\n' >"${MOCK_BIN}/nsenter"
cat >"${MOCK_BIN}/curl" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == --version ]] || exit 1
printf 'curl 8.0.0\nFeatures: HTTP2 SSL\n'
EOF
chmod 0755 "${MOCK_BIN}/nsenter" "${MOCK_BIN}/curl"

copyControlFixture() {
    local target=$1 marker=$2 relative
    for relative in \
        docker/lib/bootstrap.sh docker/lib/bundle.sh docker/lib/manifest.sh \
        docker/lib/services.sh docker/lib/traffic.sh docker/lib/renewal.sh docker/lib/schedule.sh docker/lib/geo.sh docker/lib/control-sync.sh docker/lib/control.sh docker/lib/lifecycle.sh docker/lib/setup.sh docker/lib/accounts.sh docker/lib/subscriptions.sh docker/lib/business.sh docker/lib/menu.sh docker/lib/reality-targets.sh \
        docker/lib/reality-monitor.sh \
        docker/lib/ssh-source.py docker/lib/ssh-source-client.py docker/lib/ssh-journal.py \
        docker/lib/ssh-runtime.sh docker/lib/ssh-runtime.py docker/lib/ssh-collector.py \
        docker/lib/wireguard.sh docker/lib/wireguard-config.py \
        docker/lib/port-hopping-probe.py docker/lib/port-hopping-supervisor.py docker/lib/recovery.py docker/lib/acme_recovery.py \
        docker/images/net/tun-resources.py \
        docker/contracts/configure.schema.json docker/contracts/deployment.schema.json \
        docker/contracts/features.json shell/core/deployment_mode.sh shell/core/stats_grpc.sh shell/core/locale.sh shell/core/runtime.sh shell/core/reality_targets.sh shell/core/reality_verify.sh shell/core/cores.sh shell/core/static_site_renderer.sh; do
        mkdir -p "${target}/$(dirname -- "${relative}")"
        cp "${PROJECT_ROOT}/${relative}" "${target}/${relative}"
    done
    # 版本兼容夹具也携带声明所要求的完整主题，不能靠删除能力绕过装包校验。
    mkdir -p "${target}/assets"
    cp -R -- "${PROJECT_ROOT}/assets/static-sites" "${target}/assets/"
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s"\n' "${marker}" >"${target}/install-docker.sh"
}
copyControlFixture "${CONTROL_SOURCE}" old-control
jq '.properties.schema_version = {const: 1}' \
    "${CONTROL_SOURCE}/docker/contracts/configure.schema.json" >"${TEST_ROOT}/legacy-schema.json"
mv -- "${TEST_ROOT}/legacy-schema.json" "${CONTROL_SOURCE}/docker/contracts/configure.schema.json"
copyControlFixture "${TEST_ROOT}/control-new" new-control
copyControlFixture "${TEST_ROOT}/control-failed" failed-control
copyControlFixture "${TEST_ROOT}/control-v2" compatible-control
jq '.properties.schema_version = {enum: [1, 2]}' \
    "${TEST_ROOT}/control-v2/docker/contracts/configure.schema.json" >"${TEST_ROOT}/v2-schema.json"
mv -- "${TEST_ROOT}/v2-schema.json" "${TEST_ROOT}/control-v2/docker/contracts/configure.schema.json"
(
    source "${PROJECT_ROOT}/docker/lib/bundle.sh"
    futureRoot="${TEST_ROOT}/control-new"
    futurePath=shell/core/future-bundle-fixture.sh
    pathList="${futureRoot}/docker/contracts/bundle.paths"
    savedPaths="${TEST_ROOT}/new-bundle.paths"
    printf '#!/usr/bin/env bash\n' >"${futureRoot}/${futurePath}"
    dockerBundleDefaultPayloadPaths "${futureRoot}" >"${TEST_ROOT}/default-payload.paths"
    ! grep -qxF "${futurePath}" "${TEST_ROOT}/default-payload.paths" ||
        fail 'future payload fixture is already known to the loaded enumerator'
    awk '$0 != "install-docker.sh" && $0 !~ /^docker\//' \
        "${TEST_ROOT}/default-payload.paths" >"${savedPaths}"
    printf '%s\n' "${futurePath}" >>"${savedPaths}"
    cp -- "${savedPaths}" "${pathList}"
    dockerBundlePayloadPaths "${futureRoot}" >"${TEST_ROOT}/declared-payload.paths" ||
        fail 'declarative payload paths were rejected'
    grep -qxF "${futurePath}" "${TEST_ROOT}/declared-payload.paths" ||
        fail 'target payload paths lost a dependency unknown to the loaded enumerator'
    for invalid in duplicate absolute traversal backslash missing omitted-known symlink parent-link hardlink index-link; do
        case "${invalid}" in
        duplicate) printf '%s\n' "${futurePath}" >>"${pathList}" ;;
        absolute) printf '/outside\n' >>"${pathList}" ;;
        traversal) printf '../outside\n' >>"${pathList}" ;;
        backslash) printf 'shell/core/unsafe\\path\n' >>"${pathList}" ;;
        missing) printf 'shell/core/missing-payload.sh\n' >>"${pathList}" ;;
        omitted-known) grep -vxF shell/core/locale.sh "${savedPaths}" >"${pathList}" ;;
        symlink)
            ln -s -- future-bundle-fixture.sh "${futureRoot}/shell/core/linked-payload.sh"
            printf 'shell/core/linked-payload.sh\n' >>"${pathList}"
            ;;
        parent-link)
            ln -s -- core "${futureRoot}/shell/linked-core"
            printf 'shell/linked-core/future-bundle-fixture.sh\n' >>"${pathList}"
            ;;
        hardlink)
            ln -- "${futureRoot}/${futurePath}" "${futureRoot}/shell/core/linked-payload.sh"
            printf 'shell/core/linked-payload.sh\n' >>"${pathList}"
            ;;
        index-link)
            rm -- "${pathList}"
            ln -s -- "${savedPaths}" "${pathList}"
            ;;
        esac
        if dockerBundlePayloadPaths "${futureRoot}" >/dev/null; then
            fail "unsafe declarative payload paths were accepted: ${invalid}"
        fi
        rm -f -- "${pathList}" "${futureRoot}/shell/core/linked-payload.sh" "${futureRoot}/shell/linked-core"
        cp -- "${savedPaths}" "${pathList}"
    done
) || fail 'declarative payload path boundary checks failed'
tar -czf "${CONTROL_BUNDLE}" -C "${TEST_ROOT}/control-new" install-docker.sh docker shell assets
tar -czf "${FAILED_CONTROL_BUNDLE}" -C "${TEST_ROOT}/control-failed" install-docker.sh docker shell assets
tar -czf "${LEGACY_CONTROL_BUNDLE}" -C "${CONTROL_SOURCE}" install-docker.sh docker shell assets
tar -czf "${COMPAT_CONTROL_BUNDLE}" -C "${TEST_ROOT}/control-v2" install-docker.sh docker shell assets

cat >"${MANIFEST}" <<EOF
$(jq -n --arg old "${OLD_DIGEST}" --arg new "${NEW_DIGEST}" --arg prefix "${REF_PREFIX}" '
  def image($name): {reference: ($prefix + "-" + $name + ":3.2.0@sha256:" + $new), index_digest: ("sha256:" + $new),
    platforms: {"linux/amd64": ("sha256:" + ("4" * 64)), "linux/arm64": ("sha256:" + ("5" * 64))}};
  {schema_version: 1, release: {version: "3.2.0", commit: ("a" * 40), created_at: "2026-08-18T00:00:00Z"},
   control: {bundle_url: "https://example.invalid/bundle.tar.gz", sha256: ("b" * 64), min_version: "3.2.0"},
   images: {xray: image("xray"), "sing-box": image("sing-box"), nginx: image("nginx"), ops: image("ops"), net: image("net")},
   upstream: {alpine: "3", xray: "1", sing_box: "1", nginx: "1", acme_sh: "1"},
   formats: {compose: 1, config: 1, data: 1},
   compatibility: {host: ["linux", "rootful-docker", "compose-v2"], architectures: ["amd64", "arm64"], profiles: ["core-xray"], features_version: 1},
   migrations: []}' )
EOF

MSYS=winsymlinks:sys PATH="${MOCK_BIN}:${PATH}" FAKE_DOCKER_LOG="${DOCKER_LOG}" \
    FAKE_DOCKER_FAIL_MARK="${TEST_ROOT}/fail-up" \
    PHASE6_PROJECT_ROOT="${PROJECT_ROOT}" PHASE6_MANIFEST="${MANIFEST}" \
    PHASE6_CONTROL_SOURCE="${CONTROL_SOURCE}" PHASE6_CONTROL_BUNDLE="${CONTROL_BUNDLE}" \
    PHASE6_FAILED_CONTROL_BUNDLE="${FAILED_CONTROL_BUNDLE}" \
    PHASE6_NEW_CONTROL_SOURCE="${TEST_ROOT}/control-new" PHASE6_LEGACY_CONTROL_BUNDLE="${LEGACY_CONTROL_BUNDLE}" \
    PHASE6_COMPAT_CONTROL_SOURCE="${TEST_ROOT}/control-v2" PHASE6_COMPAT_CONTROL_BUNDLE="${COMPAT_CONTROL_BUNDLE}" \
    PADM_DOCKER_BIN_DIR="${TEST_ROOT}/installed-bin" \
    PADM_DOCKER_INSTALL_DIR="${STATE_ROOT}" PADM_DOCKER_SKIP_CHOWN=1 \
    bash -uc '
        set -Eeuo pipefail
        source "$PHASE6_PROJECT_ROOT/install-docker.sh" help
        trap "printf \"docker-phase6-error: source=%s line=%s stack=%s callers=%s command=%s\\n\" \"\${BASH_SOURCE[*]:-fixture}\" \"\${LINENO}\" \"\${FUNCNAME[*]:-main}\" \"\${BASH_LINENO[*]:-0}\" \"\${BASH_COMMAND}\" >&2" ERR
        root=$(dockerInstallRoot)
        oldCommit=$(printf "f%.0s" {1..40})
        newCommit=$(printf "a%.0s" {1..40})
        failedCommit=$(printf "d%.0s" {1..40})
        dockerInstallBundle "$PHASE6_CONTROL_SOURCE" "$oldCommit"
        dockerInstallCli
        oldBundle=$(readlink "$root/bundle")
        cli="$PADM_DOCKER_BIN_DIR/padm-docker"
        test "$(bash "$cli")" == old-control
        printf "docker\n" >"$root/mode"
        digest=$(printf "1%.0s" {1..64})
        ref="ghcr.io/example/padm-xray:3.1.9@sha256:$digest"
        jq -n --arg d "sha256:$digest" --arg r "$ref" --arg bundle "$oldCommit" "
          {schema_version: 1, mode: \"docker\", padm_version: \"3.1.9\", bundle_version: \$bundle,
           manifest: {sha256: (\"a\" * 64), signature_identity: \"test\"},
           compose: {project: \"padm-docker\", profiles: [\"core-xray\"]}, core: {type: \"xray\", protocol_ids: [1]},
           listeners: [{service: \"xray\", public_port: 24443, container_port: 24443, transport: \"tcp\", address_families: [\"ipv4\"]}],
           images: {xray: {index_digest: \$d}, \"sing-box\": {index_digest: \$d}, nginx: {index_digest: \$d}, ops: {index_digest: \$d}, net: {index_digest: \$d}},
           formats: {compose: 1, config: 1, data: 1}, previous_manifest_sha256: null, host_integrations: []}" >"$root/deployment.json"
        printf "{\"services\":{\"xray\":{\"security_opt\":[\"no-new-privileges:true\"]}}}\n" >"$root/compose.json"
        if dockerComposeSecurityOption <(printf "{\"services\":{}}\n"); then exit 1; fi
        for key in PADM_XRAY_IMAGE PADM_SINGBOX_IMAGE PADM_NGINX_IMAGE PADM_OPS_IMAGE PADM_NET_IMAGE; do
            printf "%s=%s\n" "$key" "ghcr.io/example/padm-test:3.1.9@sha256:$digest"
        done >"$root/images.env"
        printf "PADM_DOCKER_ROOT=%s\nPADM_NET_ROOT=%s\n" "$root" "$root" >>"$root/images.env"
        printf "%s\n" "{\"inbounds\":[{\"protocol\":\"vless\",\"tag\":\"test\",\"settings\":{\"clients\":[{\"id\":\"11111111-1111-4111-8111-111111111111\",\"email\":\"test\"}]}}]}" >"$root/config/xray/config.json"
        source="$PHASE6_MANIFEST"
        dockerManifestValidate "$source"
        jq ".images.xray.reference = \"ghcr.io/example/padm-xray:3.2.0@sha256:$digest\"" "$source" >"$source.bad"
        ! dockerManifestValidate "$source.bad"
        dockerManifestVerifySignature() { return 1; }
        ! dockerManifestVerifySignature "$source" b

        dockerHostPreflight() { :; }
        dockerLockInstalledDeployment() { :; }
        dockerTrafficScheduleCheck() { :; }
        dockerTrafficScheduleInstall() { :; }
        dockerTrafficScheduleRemove() { :; }
        dockerTrafficBeforeChange() { :; }
        dockerRenewalScheduleInstall() { printf "synced\n" >>"$root/renewal-schedule.log"; }
        # 私有续期输入保留最新值，不能被配置更新或回滚快照覆盖。
        renewalBefore=
        if [[ "${EUID}" == 0 ]]; then
            mkdir -p "$root/secrets/renewal/proxy.example.com"
            jq -n "{schema_version:1,domain:\"proxy.example.com\",email:\"admin@example.com\",
              provider:\"dns_test\",enabled:true}" >"$root/secrets/renewal/proxy.example.com/request.json"
            printf "DNS_TOKEN=private-latest-value\n" >"$root/secrets/renewal/proxy.example.com/credentials.env"
            chmod 0700 "$root/secrets/renewal" "$root/secrets/renewal/proxy.example.com"
            chmod 0600 "$root/secrets/renewal/proxy.example.com/"*
            chown -R 0:0 "$root/secrets/renewal"
            renewalBefore=$(find "$root/secrets/renewal" -type f -print0 | sort -z | xargs -0 sha256sum)
        fi
        dockerManifestPrepare() {
            PADM_DOCKER_MANIFEST_FILE=$source
            PADM_DOCKER_MANIFEST_SHA256=$(sha256sum "$source" | awk "{print \$1}")
            PADM_DOCKER_MANIFEST_SIGNATURE_IDENTITY=test
            PADM_DOCKER_MANIFEST_TEMP_DIR="$root/.manifest-fixture"
            mkdir -p "$PADM_DOCKER_MANIFEST_TEMP_DIR"
            PADM_DOCKER_CONTROL_BUNDLE=$control
        }
        dockerManifestImageReference() { jq -er --arg n "$1" ".images[\$n].reference" "$PADM_DOCKER_MANIFEST_FILE"; }
        dockerManifestImageDigest() { jq -er --arg n "$1" ".images[\$n].index_digest" "$PADM_DOCKER_MANIFEST_FILE"; }
        dockerManifestReleaseVersion() { printf "3.2.0\n"; }
        dockerComposeFile() { printf "%s/compose.json\n" "$(dockerInstallRoot)"; }
        dockerRemoveCli() { :; }
        assertCurrent() {
            local bundle=$1 commit=$2 marker=$3 imageDigest=$4 path
            test "$(readlink "$root/bundle")" == "$bundle"
            path=$(dockerCurrentBundlePath)
            test "$(<"$path/$PADM_DOCKER_BUNDLE_REF")" == "$commit"
            test "$(readlink "$cli")" == "$root/bundle/install-docker.sh"
            test "$(bash "$cli")" == "$marker"
            jq -e --arg bundle "$commit" --arg digest "sha256:$imageDigest" \
                ".bundle_version == \$bundle and (.images | length) == 5 and all(.images[]; .index_digest == \$digest)" \
                "$root/deployment.json" >/dev/null
            test "$(grep -c "@sha256:$imageDigest$" "$root/images.env")" -eq 5
            [[ -z "$renewalBefore" ]] ||
                test "$(find "$root/secrets/renewal" -type f -print0 | sort -z | xargs -0 sha256sum)" == "$renewalBefore"
        }
        assertRejectedUpdateCheck() (
            local check=$1 before backupBefore bundleBefore rc=0
            before=$(tar --sort=name --numeric-owner -cf - -C "$root" \
                config secrets deployment.json compose.json images.env | sha256sum)
            backupBefore=$(find "$root/backups" -mindepth 1 -maxdepth 1 -type d -print | sort)
            bundleBefore=$(readlink "$root/bundle")
            export FAKE_DOCKER_LOG="$root/.update-check-${BASHPID}.log" FAKE_DOCKER_FAIL_CHECK="$check"
            dockerMain update --manifest "$source" >"$root/.update-check-result" 2>&1 || rc=$?
            [[ "$rc" == "$PADM_DOCKER_RC_STATE" ]] || {
                printf "候选检查 %s 应返回 %s，实际 %s\n" "$check" "$PADM_DOCKER_RC_STATE" "$rc" >&2
                cat "$root/.update-check-result" >&2
                return 1
            }
            grep -qE " $check( |$)" "$FAKE_DOCKER_LOG" || {
                printf "未执行预期候选检查: %s\n" "$check" >&2
                cat "$root/.update-check-result" "$FAKE_DOCKER_LOG" >&2
                return 1
            }
            ! grep -Eq " (up|down|restart|stop|exec) " "$FAKE_DOCKER_LOG"
            [[ "$before" == "$(tar --sort=name --numeric-owner -cf - -C "$root" \
                config secrets deployment.json compose.json images.env | sha256sum)" ]]
            [[ "$backupBefore" == "$(find "$root/backups" -mindepth 1 -maxdepth 1 -type d -print | sort)" ]]
            [[ "$bundleBefore" == "$(readlink "$root/bundle")" ]]
            [[ "${DOCKER_CONFIG_SWITCHED:-0}" == 0 && -z "${DOCKER_CONFIG_CANDIDATE:-}" ]]
            [[ -z "$(find "$root" -maxdepth 1 -type d -name ".update.*" -print)" ]]
        )
        control=$PHASE6_CONTROL_BUNDLE
        # 无原始规格的旧部署也必须在快照和切换前执行新核心的原生检查。
        assertRejectedUpdateCheck "xray -test"
        dockerUpdateCommand --manifest "$source"
        test "$(grep -c "^pull " "${FAKE_DOCKER_LOG}")" -eq 5
        newBundle=$(readlink "$root/bundle")
        test "$newBundle" != "$oldBundle"
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        currentPath=$(dockerCurrentBundlePath)
        cmp -- "$PHASE6_NEW_CONTROL_SOURCE/shell/core/future-bundle-fixture.sh" \
            "$currentPath/shell/core/future-bundle-fixture.sh"
        grep -qF "  shell/core/future-bundle-fixture.sh" "$currentPath/$PADM_DOCKER_BUNDLE_MANIFEST"
        bash -u -c "source \"\$1/docker/lib/bundle.sh\"; dockerValidateBundle \"\$1\"" \
            bash "$currentPath"
        successfulBackup=$DOCKER_CONFIG_BACKUP
        test "$(<"$successfulBackup/bundle.target")" == "$oldBundle"
        ! grep -qxF bundle.target "$successfulBackup/present"
        # 旧版没有原始规格的部署与快照仍能更新和回滚。
        ! grep -qxF config/spec.json "$successfulBackup/present"
        test ! -e "$root/config/spec.json"
        dockerValidateConfigurationBackup "$successfulBackup"
        ! grep -q "secrets/renewal" "$successfulBackup/present"
        test -s "$root/renewal-schedule.log"
        dockerCleanupStagedBundle

        # 缺原始规格不能将候选 Fail2ban 记录当作未启用；拒绝前不切换旧部署。
        legacyCandidate=$(mktemp -d "$root/.legacy-fail2ban.XXXXXX")
        mkdir -p "$legacyCandidate/config"
        jq ".compose.profiles += [\"net-fail2ban\"] |
          .host_integrations = [{type:\"fail2ban\",profile:\"net-fail2ban\",
            firewall_rules:[\"DOCKER-USER\"],devices:[],schedules:[],settings:{ports:[24443]}}]" \
            "$root/deployment.json" >"$legacyCandidate/deployment.json"
        printf "{\"services\":{\"net-fail2ban\":{}}}\n" >"$legacyCandidate/compose.json"
        dockerDeploymentFileValidate "$legacyCandidate/deployment.json"
        before=$(sha256sum "$root/deployment.json" "$root/compose.json" "$root/images.env")
        logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
        ! dockerInstallCandidate "$legacyCandidate" "$successfulBackup"
        test "$DOCKER_CONFIG_SWITCHED" == 0
        test "$before" == "$(sha256sum "$root/deployment.json" "$root/compose.json" "$root/images.env")"
        test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
        dockerRemoveManagedTree "$root" "$legacyCandidate"

        jq --arg commit "$failedCommit" --arg digest "$(printf 3%.0s {1..64})" \
            ".release.commit = \$commit | .images |= with_entries(.value.index_digest = \"sha256:\" + \$digest |
              .value.reference |= sub(\"@sha256:[0-9a-f]+$\"; \"@sha256:\" + \$digest))" \
            "$source" >"$source.rollback"
        source="$source.rollback"
        control=$PHASE6_FAILED_CONTROL_BUNDLE
        # 所有切换后的故障都必须恢复同一组控制脚本、镜像与部署记录。
        for failure in health schedule activation; do
            case "$failure" in
            health) export FAKE_DOCKER_FAIL_UP=1 ;;
            schedule) dockerTrafficScheduleInstall() { return 1; } ;;
            activation) mkdir "$root/.bundle-link.${BASHPID:-$$}" ;;
            esac
            ! dockerUpdateCommand --manifest "$source"
            assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
            test "$DOCKER_CONFIG_BACKUP" != "$successfulBackup"
            test -d "$DOCKER_CONFIG_BACKUP"
            test "$(<"$DOCKER_CONFIG_BACKUP/bundle.target")" == "$newBundle"
            test ! -e "$root/config/spec.json"
            dockerRemoveManagedTree "$root" "$DOCKER_CONFIG_BACKUP"
            dockerCleanupStagedBundle
            unset FAKE_DOCKER_FAIL_UP
            dockerTrafficScheduleInstall() { :; }
            if [[ "$failure" == activation ]]; then
                dockerRemoveManagedTree "$root" "$root/.bundle-link.${BASHPID:-$$}"
            fi
        done
        # 缺失内容和越界成员在拉取镜像、停止现有服务之前被拒绝。
        mkdir "$root/incomplete-control"
        printf "incomplete\n" >"$root/incomplete-control/install-docker.sh"
        tar -czf "$root/incomplete-control.tar.gz" -C "$root/incomplete-control" install-docker.sh
        tar -czf "$root/unsafe-control.tar.gz" --transform="s|^install-docker.sh$|../outside-control|" \
            -C "$PHASE6_CONTROL_SOURCE" install-docker.sh
        for control in "$root/missing-control.tar.gz" "$root/incomplete-control.tar.gz" "$root/unsafe-control.tar.gz"; do
            logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
            ! dockerUpdateCommand --manifest "$source"
            test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
            assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        done
        # 损坏的新快照不能绕过校验，恢复也不能先停止当前服务。
        printf "../outside-control\n" >"$successfulBackup/bundle.target"
        ! dockerValidateConfigurationBackup "$successfulBackup"
        DOCKER_CONFIG_BACKUP=$successfulBackup
        DOCKER_CONFIG_SWITCHED=1
        logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
        ! dockerRestoreConfiguration
        test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
        ! dockerRollbackCommand
        test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        test ! -e "$root/config/spec.json"
        printf "%s\n" "$oldBundle" >"$successfulBackup/bundle.target"
        DOCKER_CONFIG_SWITCHED=0
        scheduleAttempts=0
        dockerTrafficScheduleInstall() { scheduleAttempts=$((scheduleAttempts + 1)); [[ "$scheduleAttempts" -gt 1 ]]; }
        ! dockerRollbackCommand
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        [[ "$scheduleAttempts" == 2 ]]
        dockerTrafficScheduleInstall() { :; }
        dockerRollbackCommand
        assertCurrent "$oldBundle" "$oldCommit" old-control "$(printf 1%.0s {1..64})"
        test ! -e "$root/config/spec.json"
        dockerValidateConfigurationBackup "$successfulBackup"
        rm -f -- "$successfulBackup/bundle.target"
        dockerValidateConfigurationBackup "$successfulBackup"
        dockerRemoveManagedTree "$root" "$successfulBackup"

        # 受管规格只更新发布输入，其余账号、参数和协议输入必须完整保留。
        oldSpec="$root/.spec-before-update.json"
        newSpec="$root/.spec-after-update.json"
        jq --arg ref "ghcr.io/example/padm-test:3.1.9@sha256:$digest" "
          .release = {version: \"3.1.9\", manifest_sha256: (\"a\" * 64), signature_identity: \"test\"} |
          .core.protocols[0].public_port = 24443 |
          .core.protocols[0].address_families = [\"ipv4\"] |
          .images |= map_values(\$ref)
        " "$PHASE6_PROJECT_ROOT/docker/configure.example.json" >"$oldSpec"
        cp -- "$oldSpec" "$root/config/spec.json"
        chmod 0600 "$oldSpec" "$root/config/spec.json"
        dockerManagedSpecMatchesDeployment "$root/config/spec.json" \
            "$root/deployment.json" "$root/images.env"
        source="$PHASE6_MANIFEST"
        manifestSha=$(sha256sum "$source" | awk "{print \$1}")
        jq --arg sha "$manifestSha" --slurpfile manifest "$source" "
          .release = {version: \$manifest[0].release.version, manifest_sha256: \$sha, signature_identity: \"test\"} |
          .images = (\$manifest[0].images | map_values(.reference))
        " "$oldSpec" >"$newSpec"
        chmod 0600 "$newSpec"
        control=$PHASE6_CONTROL_BUNDLE
        # 评估使用真实候选和验证器；成功、拒绝与失败均不得改变现有配置和账目。
        (
            cp "$root/compose.json" "$root/.assess-compose-original"
            dockerGenerateCompose "$oldSpec" "$root/compose.json"
            jq ".services[].security_opt = [\"no-new-privileges=false\"]" \
                "$root/compose.json" >"$root/.unsafe-compose"
            cp "$root/.unsafe-compose" "$root/compose.json"
            logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
            rc=0
            dockerUpdateCommand --manifest "$source" || rc=$?
            test "$rc" == "$PADM_DOCKER_RC_STATE"
            if tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG" | grep -E " (up|down|restart|stop|exec) "; then exit 1; fi
            cmp -s "$root/.unsafe-compose" "$root/compose.json"
            dockerGenerateCompose "$oldSpec" "$root/compose.json"
            dockerTrafficBeforeChange() { touch "$root/.assess-mutated"; return 1; }
            dockerBackupConfiguration() { touch "$root/.assess-mutated"; return 1; }
            dockerInstallCandidate() { touch "$root/.assess-mutated"; return 1; }
            dockerActivateStagedBundle() { touch "$root/.assess-mutated"; return 1; }
            before=$(sha256sum "$root/deployment.json" "$root/compose.json" "$root/images.env" \
                "$root/config/spec.json" "$root/config/xray/config.json")
            backupBefore=$(find "$root/backups" -type f -print | sort)
            bundleBefore=$(readlink "$root/bundle")
            export PADM_DOCKER_ROOT=/production PADM_NET_ROOT=/production \
                PADM_XRAY_IMAGE=untrusted PADM_SINGBOX_IMAGE=untrusted PADM_NGINX_IMAGE=untrusted \
                PADM_OPS_IMAGE=untrusted PADM_NET_IMAGE=untrusted
            for outcome in success strict-unsupported risk compose core strict unsafe-mount; do
                logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
                case "$outcome" in
                strict-unsupported) export FAKE_DOCKER_STRICT_UNSUPPORTED=1 ;;
                risk)
                    cp "$root/config/xray/config.json" "$root/.assess-config-original"
                    jq ".reverse = {}" "$root/.assess-config-original" >"$root/config/xray/config.json"
                    ;;
                compose) export FAKE_DOCKER_FAIL_CHECK="config --format json" ;;
                core) export FAKE_DOCKER_FAIL_CHECK="xray -test" ;;
                strict) export FAKE_DOCKER_FAIL_CHECK="XRAY_JSON_STRICT=true" ;;
                unsafe-mount)
                    cp "$root/compose.json" "$root/.assess-compose-managed"
                    jq --arg root "$root" ".services.xray.volumes[0].source = \$root" \
                        "$root/.assess-compose-managed" >"$root/compose.json"
                    ;;
                esac
                if [[ "$outcome" == success || "$outcome" == strict-unsupported ]]; then
                    dockerMain assess --manifest "$source" >"$root/.assess-result"
                    grep -q "候选发布: 3.2.0" "$root/.assess-result"
                    grep -q "核心 xray: Xray" "$root/.assess-result"
                    if [[ "$outcome" == success ]]; then
                        grep -q "Xray 严格校验: 通过" "$root/.assess-result"
                    else
                        grep -q "Xray 严格校验: 未启用" "$root/.assess-result"
                    fi
                    grep -q "TLS 校验: 未启用" "$root/.assess-result"
                else
                    rc=0
                    dockerMain assess --manifest "$source" >"$root/.assess-result" 2>&1 || rc=$?
                    [[ "$rc" == "$PADM_DOCKER_RC_STATE" ]]
                fi
                if [[ "$outcome" == risk ]]; then
                    grep -q "legacy reverse" "$root/.assess-result"
                    mv "$root/.assess-config-original" "$root/config/xray/config.json"
                fi
                if [[ "$outcome" == unsafe-mount ]]; then
                    grep -q "现有编排与受管规格不一致" "$root/.assess-result"
                    mv "$root/.assess-compose-managed" "$root/compose.json"
                fi
                unset FAKE_DOCKER_FAIL_CHECK FAKE_DOCKER_STRICT_UNSUPPORTED
                [[ "$before" == "$(sha256sum "$root/deployment.json" "$root/compose.json" "$root/images.env" \
                    "$root/config/spec.json" "$root/config/xray/config.json")" ]]
                [[ "$bundleBefore" == "$(readlink "$root/bundle")" ]]
                [[ "$backupBefore" == "$(find "$root/backups" -type f -print | sort)" ]]
                [[ ! -e "$root/.assess-mutated" && -z "${DOCKER_CONFIG_CANDIDATE:-}" ]]
                [[ -z "${DOCKER_ASSESS_PROJECT:-}" && -z "${DOCKER_ASSESS_CANDIDATE:-}" ]]
                [[ -z "$(find "$root" -maxdepth 1 -type d \( -name ".update.*" -o -name ".bundle-stage.*" \) -print)" ]]
                ! tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG" | grep -Eq " (up|down|restart|stop|exec) "
            done
            ! dockerAssessCommand --manifest --bundle
            mv "$root/config/spec.json" "$root/.assess-spec-original"
            ! dockerAssessCommand --manifest "$source"
            mv "$root/.assess-spec-original" "$root/config/spec.json"
            mv "$root/.assess-compose-original" "$root/compose.json"
            # 取消沿用 CLI 清理，不安装候选或恢复生产服务。
            (
                dockerAssessCandidate() { kill -TERM "${BASHPID}"; }
                dockerMain assess --manifest "$source"
            ) &
            cancelPid=$!
            cancelRc=0
            wait "$cancelPid" || cancelRc=$?
            [[ "$cancelRc" == 143 ]]
            [[ "$bundleBefore" == "$(readlink "$root/bundle")" ]]
            [[ -z "$(find "$root" -maxdepth 1 -type d -name ".update.*" -print)" ]]
        )
        dockerUpdateCommand --manifest "$source"
        newBundle=$(readlink "$root/bundle")
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$newSpec")"
        dockerManagedSpecMatchesDeployment "$root/config/spec.json" \
            "$root/deployment.json" "$root/images.env"
        successfulBackup=$DOCKER_CONFIG_BACKUP
        grep -qxF config/spec.json "$successfulBackup/present"
        test "$(jq -Sc . "$successfulBackup/config/spec.json")" == "$(jq -Sc . "$oldSpec")"
        dockerManagedSpecMatchesDeployment "$successfulBackup/config/spec.json" \
            "$successfulBackup/deployment.json" "$successfulBackup/images.env"
        dockerValidateConfigurationBackup "$successfulBackup"
        dockerCleanupStagedBundle

        # 普通部署也必须在停服前拒绝禁用提权防护的快照。
        (
            cp -p "$successfulBackup/compose.json" "$root/.original-compose"
            cp "$root/.unsafe-compose" "$successfulBackup/compose.json"
            logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
            DOCKER_CONFIG_BACKUP=$successfulBackup
            DOCKER_CONFIG_SWITCHED=1
            if dockerRestoreConfiguration; then exit 1; fi
            if tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG" | grep -E " (up|down|restart|stop|exec) "; then exit 1; fi
            cp -p "$root/.original-compose" "$successfulBackup/compose.json"
        )

        # 停止失败不能覆盖仍被容器使用的配置，也不能切换 bundle 或重新启动。
        (
            before=$(tar --sort=name --numeric-owner -cf - -C "$root" \
                config secrets deployment.json compose.json images.env | sha256sum)
            backupBefore=$(tar --sort=name --numeric-owner -cf - -C "$successfulBackup" . | sha256sum)
            logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
            export FAKE_DOCKER_FAIL_DOWN=1
            DOCKER_CONFIG_BACKUP=$successfulBackup
            DOCKER_CONFIG_SWITCHED=1
            ! dockerRestoreConfiguration
            test "$DOCKER_CONFIG_SWITCHED" == 1
            test -d "$DOCKER_CONFIG_BACKUP"
            test "$before" == "$(tar --sort=name --numeric-owner -cf - -C "$root" \
                config secrets deployment.json compose.json images.env | sha256sum)"
            test "$backupBefore" == "$(tar --sort=name --numeric-owner -cf - -C "$successfulBackup" . | sha256sum)"
            assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
            commands=$(tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG")
            grep -q " down " <<<"$commands"
            ! grep -q " up " <<<"$commands"
        )

        source="$PHASE6_MANIFEST.rollback"
        control=$PHASE6_FAILED_CONTROL_BUNDLE
        rm -f -- "$FAKE_DOCKER_FAIL_MARK"
        export FAKE_DOCKER_FAIL_UP=1
        ! dockerUpdateCommand --manifest "$source"
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$newSpec")"
        dockerManagedSpecMatchesDeployment "$root/config/spec.json" \
            "$root/deployment.json" "$root/images.env"
        test "$DOCKER_CONFIG_BACKUP" != "$successfulBackup"
        dockerValidateConfigurationBackup "$DOCKER_CONFIG_BACKUP"
        dockerRemoveManagedTree "$root" "$DOCKER_CONFIG_BACKUP"
        dockerCleanupStagedBundle
        unset FAKE_DOCKER_FAIL_UP

        # 每种损坏快照都在调用 Docker 前拒绝，不能回退选中另一份有效更新快照。
        cp -- "$successfulBackup/present" "$root/.spec-backup-present"
        for corruption in json release digest reference unlisted deployment-unlisted; do
            cp -- "$root/.spec-backup-present" "$successfulBackup/present"
            case "$corruption" in
            json) printf "{\n" >"$successfulBackup/config/spec.json" ;;
            release)
                jq ".release.version = \"9.9.9\"" "$oldSpec" >"$successfulBackup/config/spec.json"
                ;;
            digest)
                jq ".images.ops |= sub(\"@sha256:[0-9a-f]+$\"; \"@sha256:\" + (\"3\" * 64))" \
                    "$oldSpec" >"$successfulBackup/config/spec.json"
                ;;
            reference)
                jq ".images.ops |= sub(\"padm-test\"; \"padm-wrong\")" \
                    "$oldSpec" >"$successfulBackup/config/spec.json"
                ;;
            unlisted)
                cp -- "$oldSpec" "$successfulBackup/config/spec.json"
                sed "/^config\\/spec\\.json$/d" "$root/.spec-backup-present" >"$successfulBackup/present"
                ;;
            deployment-unlisted)
                cp -- "$oldSpec" "$successfulBackup/config/spec.json"
                sed "/^deployment\\.json$/d" "$root/.spec-backup-present" >"$successfulBackup/present"
                ;;
            esac
            ! dockerValidateConfigurationBackup "$successfulBackup"
            logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
            DOCKER_CONFIG_BACKUP=$successfulBackup
            DOCKER_CONFIG_SWITCHED=1
            ! dockerRestoreConfiguration
            test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
            DOCKER_CONFIG_SWITCHED=0
            ! dockerRollbackCommand
            test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
            assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
            test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$newSpec")"
        done
        cp -- "$oldSpec" "$successfulBackup/config/spec.json"
        cp -- "$root/.spec-backup-present" "$successfulBackup/present"
        dockerValidateConfigurationBackup "$successfulBackup"
        scheduleAttempts=0
        dockerTrafficScheduleInstall() { scheduleAttempts=$((scheduleAttempts + 1)); [[ "$scheduleAttempts" -gt 1 ]]; }
        ! dockerRollbackCommand
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$newSpec")"
        dockerManagedSpecMatchesDeployment "$root/config/spec.json" \
            "$root/deployment.json" "$root/images.env"
        [[ "$scheduleAttempts" == 2 ]]
        dockerTrafficScheduleInstall() { :; }
        dockerRollbackCommand
        assertCurrent "$oldBundle" "$oldCommit" old-control "$(printf 1%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$oldSpec")"
        dockerManagedSpecMatchesDeployment "$root/config/spec.json" \
            "$root/deployment.json" "$root/images.env"
        cp -- "$root/config/spec.json" "$root/.spec-before-invalid-backup"
        jq ".release.version = \"9.9.9\"" "$root/.spec-before-invalid-backup" >"$root/config/spec.json"
        logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
        ! dockerBackupConfiguration configure
        test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
        cp -- "$root/.spec-before-invalid-backup" "$root/config/spec.json"

        # 多入口更新保留稳定身份和累计流量，旧格式控制脚本不能接管 v2。
        legacySpecBackup=$successfulBackup
        dockerInstallBundle "$PHASE6_NEW_CONTROL_SOURCE" "$newCommit"
        newBundle=$(readlink "$root/bundle")
        multiOldSpec="$root/.spec-v2-before-update.json"
        multiNewSpec="$root/.spec-v2-after-update.json"
        dockerConfigureSpecMigrate "$oldSpec" "$root/.spec-v2-migrated.json"
        jq ".schema_version = 2 | del(.core.secondary_type) | .core.protocols |= map(del(.core)) |
          .core.protocols += [(.core.protocols[0] |
          .listener_id = \"entry-secondary\" | .public_port = 25443 | .name = \"secondary\")]" \
            "$root/.spec-v2-migrated.json" >"$multiOldSpec"
        cp -- "$multiOldSpec" "$root/config/spec.json"
        chmod 0600 "$multiOldSpec" "$root/config/spec.json"
        dockerGenerateXrayConfig "$multiOldSpec" "$root/config/xray/config.json"
        cp -- "$root/config/xray/config.json" "$root/config/xray/users.base"
        mkdir -p "$root/data/traffic"
        jq -n --arg account "$(jq -r ".core.protocols[0].uuid" "$multiOldSpec")" "
          {schema_version:1, accounts:{(\$account):{name:\"main-reality\", upload:7,
            download:11, limit_bytes:0, baseline:{}}}}" >"$root/data/traffic/state.json"
        trafficBefore=$(jq -Sc . "$root/data/traffic/state.json")
        dockerTrafficPrepareCandidate "$root"
        dockerGenerateCompose "$multiOldSpec" "$root/compose.json"
        dockerGenerateDeployment "$multiOldSpec" "$root/deployment.json"
        dockerManagedSpecMatchesDeployment "$root/config/spec.json" "$root/deployment.json" "$root/images.env"
        listenersBefore=$(jq -Sc ".listeners" "$root/deployment.json")
        source="$PHASE6_MANIFEST"
        manifestSha=$(sha256sum "$source" | awk "{print \$1}")
        jq --arg sha "$manifestSha" --slurpfile manifest "$source" "
          .release = {version: \$manifest[0].release.version, manifest_sha256: \$sha, signature_identity: \"test\"} |
          .images = (\$manifest[0].images | map_values(.reference))
        " "$multiOldSpec" >"$multiNewSpec"
        control=$PHASE6_CONTROL_BUNDLE
        dockerUpdateCommand --manifest "$source"
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$multiNewSpec")"
        test "$(jq -Sc ".listeners" "$root/deployment.json")" == "$listenersBefore"
        test "$(jq -Sc . "$root/data/traffic/state.json")" == "$trafficBefore"
        multiBackup=$DOCKER_CONFIG_BACKUP
        dockerValidateConfigurationBackup "$multiBackup"
        dockerCleanupStagedBundle

        ! dockerInstallBundle "$PHASE6_CONTROL_SOURCE" "$oldCommit"
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        dockerCleanupStagedBundle
        control=$PHASE6_LEGACY_CONTROL_BUNDLE
        ! dockerUpdateCommand --manifest "$source"
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$multiNewSpec")"
        dockerCleanupStagedBundle

        source="$PHASE6_MANIFEST.rollback"
        control=$PHASE6_FAILED_CONTROL_BUNDLE
        rm -f -- "$FAKE_DOCKER_FAIL_MARK"
        export FAKE_DOCKER_FAIL_UP=1
        ! dockerUpdateCommand --manifest "$source"
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$multiNewSpec")"
        test "$(jq -Sc ".listeners" "$root/deployment.json")" == "$listenersBefore"
        test "$(jq -Sc . "$root/data/traffic/state.json")" == "$trafficBefore"
        dockerRemoveManagedTree "$root" "$DOCKER_CONFIG_BACKUP"
        dockerCleanupStagedBundle
        unset FAKE_DOCKER_FAIL_UP

        # 共存更新保留两核配置、入口和累计流量；旧 bundle 在停服务之前拒绝 v3。
        dockerInstallBundle "$PHASE6_COMPAT_CONTROL_SOURCE" "$(printf c%.0s {1..40})"
        compatBundle=$(readlink "$root/bundle")
        dockerActivateBundle "$newBundle"
        dockerCleanupStagedBundle
        dualOldSpec="$root/.spec-v3-before-update.json"
        dualNewSpec="$root/.spec-v3-after-update.json"
        dockerConfigureSpecMigrate "$multiNewSpec" "$root/.spec-v3-migrated.json"
        jq ".core.secondary_type = \"sing-box\" |
          .routing.socks5 = {server:\"192.0.2.1\",port:1080,username:\"user\",password:\"pass\"} |
          .core.protocols += [(.core.protocols[0] | .core = \"sing-box\" |
            .listener_id = \"entry-sing-box\" | .public_port = 26443 | .name = \"sing-box-secondary\")]" \
            "$root/.spec-v3-migrated.json" >"$dualOldSpec"
        cp -- "$dualOldSpec" "$root/config/spec.json"
        chmod 0600 "$dualOldSpec" "$root/config/spec.json"
        dockerGenerateXrayConfig "$dualOldSpec" "$root/config/xray/config.json"
        dockerGenerateSingBoxConfig "$dualOldSpec" "$root/config/sing-box/config.json"
        cp -- "$root/config/xray/config.json" "$root/config/xray/users.base"
        cp -- "$root/config/sing-box/config.json" "$root/config/sing-box/users.base"
        dockerTrafficPrepareCandidate "$root"
        trafficBefore=$(jq -Sc . "$root/data/traffic/state.json")
        dockerGenerateCompose "$dualOldSpec" "$root/compose.json"
        dockerGenerateDeployment "$dualOldSpec" "$root/deployment.json"
        dockerManagedSpecMatchesDeployment "$root/config/spec.json" "$root/deployment.json" "$root/images.env"
        dualListeners=$(jq -Sc ".listeners" "$root/deployment.json")
        dualProfiles=$(jq -Sc ".compose.profiles" "$root/deployment.json")
        dualXray=$(jq -Sc . "$root/config/xray/config.json")
        dualXrayBase=$(jq -Sc . "$root/config/xray/users.base")
        for xrayFile in "$root/config/xray/"{users.base,config.json}; do
            jq "(.outbounds[] | select(.tag == \"padm-socks5\").settings) |=
              {servers:[{address,port,users:[{user,pass}]}]}" "$xrayFile" >"$root/.xray-legacy"
            cat "$root/.xray-legacy" >"$xrayFile"
        done
        dualLegacyXray=$(jq -Sc . "$root/config/xray/config.json")
        dualLegacyBase=$(jq -Sc . "$root/config/xray/users.base")
        dualSingBox=$(jq -Sc . "$root/config/sing-box/config.json")
        source="$PHASE6_MANIFEST.rollback"
        manifestSha=$(sha256sum "$source" | awk "{print \$1}")
        jq --arg sha "$manifestSha" --slurpfile manifest "$source" "
          .release = {version: \$manifest[0].release.version, manifest_sha256: \$sha, signature_identity: \"test\"} |
          .images = (\$manifest[0].images | map_values(.reference))
        " "$dualOldSpec" >"$dualNewSpec"
        control=$PHASE6_FAILED_CONTROL_BUNDLE
        # Compose 会读取 stdin；第二个核心不能被第一个检查吞掉。
        assertRejectedUpdateCheck "sing-box check"
        dockerUpdateCommand --manifest "$source"
        dualBundle=$(readlink "$root/bundle")
        assertCurrent "$dualBundle" "$failedCommit" failed-control "$(printf 3%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$dualNewSpec")"
        test "$(jq -Sc ".listeners" "$root/deployment.json")" == "$dualListeners"
        test "$(jq -Sc ".compose.profiles" "$root/deployment.json")" == "$dualProfiles"
        jq -e ".core.secondary_type == \"sing-box\"" "$root/deployment.json" >/dev/null
        test "$(jq -Sc . "$root/config/xray/config.json")" == "$dualXray"
        test "$(jq -Sc . "$root/config/xray/users.base")" == "$dualXrayBase"
        test "$(jq -Sc . "$root/config/sing-box/config.json")" == "$dualSingBox"
        test "$(jq -Sc . "$root/data/traffic/state.json")" == "$trafficBefore"
        dualBackup=$DOCKER_CONFIG_BACKUP
        dockerValidateConfigurationBackup "$dualBackup"
        cp -- "$dualBackup/deployment.json" "$root/.dual-backup-deployment.json"
        jq ".compose.profiles += [\"subscription\"]" "$root/.dual-backup-deployment.json" >"$dualBackup/deployment.json"
        ! dockerValidateConfigurationBackup "$dualBackup"
        cp -- "$root/.dual-backup-deployment.json" "$dualBackup/deployment.json"
        dockerCleanupStagedBundle
        source="$PHASE6_MANIFEST"
        control=$PHASE6_CONTROL_BUNDLE
        rm -f -- "$FAKE_DOCKER_FAIL_MARK"
        export FAKE_DOCKER_FAIL_UP=1
        ! dockerUpdateCommand --manifest "$source"
        assertCurrent "$dualBundle" "$failedCommit" failed-control "$(printf 3%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$dualNewSpec")"
        test "$(jq -Sc ".listeners" "$root/deployment.json")" == "$dualListeners"
        test "$(jq -Sc . "$root/config/xray/config.json")" == "$dualXray"
        test "$(jq -Sc . "$root/config/sing-box/config.json")" == "$dualSingBox"
        test "$(jq -Sc . "$root/data/traffic/state.json")" == "$trafficBefore"
        dockerRemoveManagedTree "$root" "$DOCKER_CONFIG_BACKUP"
        dockerCleanupStagedBundle
        unset FAKE_DOCKER_FAIL_UP
        for control in "$PHASE6_LEGACY_CONTROL_BUNDLE" "$PHASE6_COMPAT_CONTROL_BUNDLE"; do
            logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
            ! dockerUpdateCommand --manifest "$source"
            ! tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG" |
                grep -Eq "^pull | (up|down|restart|exec) "
            assertCurrent "$dualBundle" "$failedCommit" failed-control "$(printf 3%.0s {1..64})"
            dockerCleanupStagedBundle
        done
        for target in "$oldBundle" "$compatBundle"; do
            printf "%s\n" "$target" >"$dualBackup/bundle.target"
            ! dockerValidateConfigurationBackup "$dualBackup"
            DOCKER_CONFIG_BACKUP=$dualBackup
            DOCKER_CONFIG_SWITCHED=1
            logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
            ! dockerRestoreConfiguration
            test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
            assertCurrent "$dualBundle" "$failedCommit" failed-control "$(printf 3%.0s {1..64})"
        done
        printf "%s\n" "$newBundle" >"$dualBackup/bundle.target"
        DOCKER_CONFIG_SWITCHED=0
        dockerValidateConfigurationBackup "$dualBackup"
        dockerLatestUpdateBackup() { printf "%s\n" "$dualBackup"; }
        dockerRollbackCommand
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 2%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$dualOldSpec")"
        test "$(jq -Sc ".listeners" "$root/deployment.json")" == "$dualListeners"
        test "$(jq -Sc . "$root/config/xray/config.json")" == "$dualLegacyXray"
        test "$(jq -Sc . "$root/config/xray/users.base")" == "$dualLegacyBase"
        test "$(jq -Sc . "$root/config/sing-box/config.json")" == "$dualSingBox"
        test "$(jq -Sc . "$root/data/traffic/state.json")" == "$trafficBefore"
        dockerLatestUpdateBackup() { printf "%s\n" "$multiBackup"; }
        dockerRollbackCommand
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 1%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$multiOldSpec")"
        test "$(jq -Sc ".listeners" "$root/deployment.json")" == "$listenersBefore"
        test ! -s "$root/config/sing-box/config.json"
        test "$(jq -Sc . "$root/data/traffic/state.json")" == "$trafficBefore"

        # 恢复先验证目标规格与目标 bundle，不能误拿仍在运行的规格限制合法 v1 回滚。
        printf "%s\n" "$oldBundle" >"$multiBackup/bundle.target"
        ! dockerValidateConfigurationBackup "$multiBackup"
        DOCKER_CONFIG_BACKUP=$multiBackup
        DOCKER_CONFIG_SWITCHED=1
        logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
        ! dockerRestoreConfiguration
        test "$(wc -l <"$FAKE_DOCKER_LOG")" == "$logBefore"
        assertCurrent "$newBundle" "$newCommit" new-control "$(printf 1%.0s {1..64})"
        printf "%s\n" "$newBundle" >"$multiBackup/bundle.target"
        DOCKER_CONFIG_SWITCHED=0
        dockerValidateConfigurationBackup "$multiBackup"
        dockerLatestUpdateBackup() { printf "%s\n" "$legacySpecBackup"; }
        dockerRollbackCommand
        assertCurrent "$oldBundle" "$oldCommit" old-control "$(printf 1%.0s {1..64})"
        test "$(jq -Sc . "$root/config/spec.json")" == "$(jq -Sc . "$oldSpec")"
        test "$(jq -Sc . "$root/data/traffic/state.json")" == "$trafficBefore"

        # 普通 WS 更新也要在切换前检查 Nginx 与订阅，不能等启动失败再恢复。
        (
            root="${root}/.service-check-state"
            export PADM_DOCKER_INSTALL_DIR="${root}" PADM_DOCKER_BIN_DIR="${root}/bin"
            dockerInitializeStateRoot
            dockerInstallBundle "$PHASE6_NEW_CONTROL_SOURCE" "$newCommit"
            dockerCreateConfigurationCandidate
            candidate=$DOCKER_CONFIG_CANDIDATE
            mkdir -p "${root}/secrets/tls"
            printf "fixture-cert\n" >"${root}/secrets/tls/proxy.example.com.crt"
            printf "fixture-key\n" >"${root}/secrets/tls/proxy.example.com.key"
            jq --arg ref "ghcr.io/example/padm-test:3.1.9@sha256:$digest" "
              .release = {version: \"3.1.9\", manifest_sha256: (\"a\" * 64), signature_identity: \"test\"} |
              .core.protocols[0].public_port = 24443 |
              .core.protocols[0].address_families = [\"ipv4\"] |
              .images |= map_values(\$ref)
            " "$PHASE6_PROJECT_ROOT/docker/configure-nginx.example.json" >"${root}/service-spec.json"
            dockerGenerateCandidate "${root}/service-spec.json" "${candidate}"
            dockerBackupConfiguration configure
            dockerInstallCandidate "${candidate}" "${DOCKER_CONFIG_BACKUP}"
            DOCKER_CONFIG_SWITCHED=0
            dockerCleanupConfigurationCandidate
            source=$PHASE6_MANIFEST
            control=$PHASE6_CONTROL_BUNDLE
            assertRejectedUpdateCheck "nginx -t"
            assertRejectedUpdateCheck "subscription subscription --check"
        )

        # 旧透明代理只兼容原重启字段；更新与恢复规范化现场，备份原文保持不变。
        for kind in tproxy redirect tun; do
            (
                root="${root}/.transparent-${kind}-state"
                export PADM_DOCKER_INSTALL_DIR="${root}" PADM_DOCKER_BIN_DIR="${root}/bin"
                dockerInitializeStateRoot
                dockerInstallBundle "$PHASE6_NEW_CONTROL_SOURCE" "$newCommit"
                dockerTProxyContainer() { dockerTProxyConfigurationCheck; }
                if [[ "$kind" == tun ]]; then
                    # 内核生命周期另有专项；这里保留真实候选、更新和恢复事务。
                    dockerTunDisablePrepare() { :; }
                    dockerTunStartPrepare() { :; }
                    dockerTunStartVerify() { :; }
                    dockerTunContainer() { dockerTunConfigurationCheck; }
                    jq ".core.type=\"sing-box\" |
                      .host_integrations=[{type:\"tun\",profile:\"net-transparent\",
                        firewall_rules:[\"sing-box-auto-redirect\"],devices:[\"/dev/net/tun\"],schedules:[],
                        settings:{interface:\"padm-tun\",address:\"198.18.0.1/30\"}}]
                    " "$oldSpec" >"${root}/transparent-spec.json"
                else
                    jq --arg kind "$kind" "
                      .host_integrations = [{type:\$kind,profile:\"net-transparent\",
                        firewall_rules:[\"padm-\" + \$kind],devices:[],schedules:[],
                        settings:({port:31298} + if \$kind == \"tproxy\" then {mark:129} else {} end)}]
                    " "$oldSpec" >"${root}/transparent-spec.json"
                fi
                dockerCreateConfigurationCandidate
                candidate=$DOCKER_CONFIG_CANDIDATE
                dockerGenerateCandidate "${root}/transparent-spec.json" "$candidate"
                dockerBackupConfiguration configure
                dockerInstallCandidate "$candidate" "$DOCKER_CONFIG_BACKUP"
                DOCKER_CONFIG_SWITCHED=0
                dockerCleanupConfigurationCandidate
                # Docker 替身不会像真实启动那样创建在线归属的 bind 目录。
                mkdir -p -- "$root/data/net/transparent"
                jq ".services[].security_opt = [\"no-new-privileges:true\"] |
                    if .services[\"net-transparent\"] != null then
                      .services[\"net-transparent\"].restart = \"unless-stopped\" else . end" \
                    "$root/compose.json" >"$root/.legacy-compose.json"
                cp -- "$root/.legacy-compose.json" "$root/compose.json"
                source=$PHASE6_MANIFEST
                control=$PHASE6_CONTROL_BUNDLE
                # 旧快照仍可验证，但缺少新重启门禁的控制包不能接管更新或恢复。
                dockerBackupConfiguration update
                if [[ "$kind" != tun ]]; then
                    (
                        schema="$(dockerCurrentBundlePath)/docker/contracts/configure.schema.json"
                        cp -a -- "$schema" "$root/.marker-schema.json"
                        before=$(tar --sort=name --numeric-owner -cf - -C "$root" \
                            config secrets deployment.json compose.json images.env | sha256sum)
                        logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
                        # 此处隔离包内容摘要，避免改 marker 先触发无关的清单校验。
                        dockerBundlePathForTarget() {
                            [[ "$1" == "$(readlink "$root/bundle")" ]] && printf "%s/%s\n" "$root" "$1"
                        }
                        jq "del(.[\"x-padm-transparent-managed-restart\"])" "$root/.marker-schema.json" >"$schema"
                        dockerValidateConfigurationBackup "$DOCKER_CONFIG_BACKUP"
                        ! dockerUpdateCommand --manifest "$source"
                        DOCKER_CONFIG_SWITCHED=1
                        ! dockerRestoreConfiguration
                        ! tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG" |
                            grep -Eq " (up|down|restart|stop|exec) "
                        test "$before" == "$(tar --sort=name --numeric-owner -cf - -C "$root" \
                            config secrets deployment.json compose.json images.env | sha256sum)"
                        cp -a -- "$root/.marker-schema.json" "$schema"
                    )
                fi
                (
                    features="$(dockerCurrentBundlePath)/docker/contracts/features.json"
                    cp -a -- "$features" "$root/.capabilities-features.json"
                    before=$(tar --sort=name --numeric-owner -cf - -C "$root" \
                        config secrets deployment.json compose.json images.env | sha256sum)
                    logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
                    dockerBundlePathForTarget() {
                        [[ "$1" == "$(readlink "$root/bundle")" ]] && printf "%s/%s\n" "$root" "$1"
                    }
                    # 旧包声明的两能力不能接管三能力部署，历史快照仍可读取。
                    for capabilities in "[\"NET_ADMIN\"]" "[\"NET_ADMIN\",\"DAC_OVERRIDE\"]"; do
                        jq --arg kind "$kind" --argjson capabilities "$capabilities" \
                            ".host_integrations[\$kind].capabilities = \$capabilities" \
                            "$root/.capabilities-features.json" >"$features"
                        dockerValidateConfigurationBackup "$DOCKER_CONFIG_BACKUP"
                        rc=0
                        dockerUpdateCommand --manifest "$source" || rc=$?
                        test "$rc" == "$PADM_DOCKER_RC_STATE"
                        DOCKER_CONFIG_SWITCHED=1
                        ! dockerRestoreConfiguration
                        ! tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG" |
                            grep -Eq " (up|down|restart|stop|exec) "
                        test "$before" == "$(tar --sort=name --numeric-owner -cf - -C "$root" \
                            config secrets deployment.json compose.json images.env | sha256sum)"
                    done
                    cp -a -- "$root/.capabilities-features.json" "$features"
                )
                dockerUpdateCommand --manifest "$source"
                jq -e --arg core "$(jq -r .core.type "$root/config/spec.json")" "
                  all(.services[]; .security_opt == [\"no-new-privileges\"]) and
                  .services[\$core].cap_add == [\"NET_ADMIN\",\"NET_BIND_SERVICE\",\"DAC_OVERRIDE\"] and
                  (.services[\"net-transparent\"].restart // \"no\") == \"no\"
                " "$root/compose.json" >/dev/null
                transparentBackup=$DOCKER_CONFIG_BACKUP
                cmp -s -- "$root/.legacy-compose.json" "$transparentBackup/compose.json"
                cp -a -- "$transparentBackup/compose.json" "$root/.legacy-compose.json"
                backupBefore=$(tar --sort=name --numeric-owner -cf - -C "$transparentBackup" . | sha256sum)
                dockerCleanupStagedBundle

                # 额外漂移不能借旧字段兼容绕过完整模板校验或先停止当前服务。
                jq --arg core "$(jq -r .core.type "$root/config/spec.json")" \
                    ".services[\$core].pids_limit += 1" "$root/.legacy-compose.json" \
                    >"$transparentBackup/compose.json"
                before=$(tar --sort=name --numeric-owner -cf - -C "$root" \
                    config secrets deployment.json compose.json images.env | sha256sum)
                logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
                DOCKER_CONFIG_BACKUP=$transparentBackup
                DOCKER_CONFIG_SWITCHED=1
                ! dockerRestoreConfiguration
                ! tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG" |
                    grep -Eq " (up|down|restart|stop|exec) "
                test "$before" == "$(tar --sort=name --numeric-owner -cf - -C "$root" \
                    config secrets deployment.json compose.json images.env | sha256sum)"
                cp -a -- "$root/.legacy-compose.json" "$transparentBackup/compose.json"
                dockerRestoreConfiguration
                jq -e --arg core "$(jq -r .core.type "$root/config/spec.json")" "
                  all(.services[]; .security_opt == [\"no-new-privileges:true\"]) and
                  .services[\$core].cap_add == [\"NET_ADMIN\",\"NET_BIND_SERVICE\",\"DAC_OVERRIDE\"] and
                  (.services[\"net-transparent\"].restart // \"no\") == \"no\"
                " "$root/compose.json" >/dev/null
                test "$DOCKER_CONFIG_SWITCHED" == 0
                test "$backupBefore" == "$(tar --sort=name --numeric-owner -cf - -C "$transparentBackup" . | sha256sum)"
            )
        done

        test -d "$root"
        ! dockerUninstallCommand --purge
        test -d "$root"
        dockerUninstallCommand
        test -d "$root"
        # 删除镜像后必须如实提示，且只删除记录中的五个引用并保留状态。
        before=$(tar --sort=name --numeric-owner -cf - -C "$root" \
            config secrets data backups deployment.json compose.json images.env mode bundle | sha256sum)
        expectedImages=$(
            for key in PADM_XRAY_IMAGE PADM_SINGBOX_IMAGE PADM_NGINX_IMAGE PADM_OPS_IMAGE PADM_NET_IMAGE; do
                reference=$(sed -n "s/^${key}=//p" "$root/images.env")
                printf "image rm %s\n" "$reference"
            done
        )
        logBefore=$(wc -l <"$FAKE_DOCKER_LOG")
        output=$(dockerUninstallCommand --remove-images)
        test "$output" == "Docker 控制命令及记录的镜像已卸载；状态、配置、数据和备份均已保留"
        commands=$(tail -n "+$((logBefore + 1))" "$FAKE_DOCKER_LOG")
        test "$(printf "%s\n" "$commands" | grep "^image ")" == "$expectedImages"
        test -d "$root"
        test "$before" == "$(tar --sort=name --numeric-owner -cf - -C "$root" \
            config secrets data backups deployment.json compose.json images.env mode bundle | sha256sum)"
        dockerUninstallCommand --purge --confirm PADM-DOCKER-PURGE
        test ! -e "$root"
    ' || fail 'phase 6 transaction contract failed'

(
    source "${PROJECT_ROOT}/install-docker.sh"
    capabilityRoot="${TEST_ROOT}/ssh-capability"
    mkdir -p "${capabilityRoot}/docker/contracts"
    cp "${PROJECT_ROOT}/docker/contracts/"{configure.schema.json,features.json} \
        "${capabilityRoot}/docker/contracts/"
    jq -n '{schema_version:3,core:{type:"xray",protocols:[{id:1,core:"xray"}]},
      host_integrations:[{type:"fail2ban-ssh"}]}' >"${capabilityRoot}/ssh-spec.json"
    # 规格版本相同也不能让旧 bundle 接管尚未实现的 SSH 防护。
    dockerBundleSupportsSpec "${capabilityRoot}" "${capabilityRoot}/ssh-spec.json"
    jq 'del(."x-padm-ssh-fail2ban")' \
        "${capabilityRoot}/docker/contracts/configure.schema.json" >"${capabilityRoot}/legacy-schema.json"
    mv -- "${capabilityRoot}/legacy-schema.json" "${capabilityRoot}/docker/contracts/configure.schema.json"
    if dockerBundleSupportsSpec "${capabilityRoot}" "${capabilityRoot}/ssh-spec.json"; then
        fail '缺少 SSH 能力标记的 bundle 接受 SSH 规格'
    fi
    jq '.host_integrations = []' "${capabilityRoot}/ssh-spec.json" >"${capabilityRoot}/plain-spec.json"
    dockerBundleSupportsSpec "${capabilityRoot}" "${capabilityRoot}/plain-spec.json"
)

(
    source "${PROJECT_ROOT}/install-docker.sh"
    composeRoot="${TEST_ROOT}/compose-stdin"
    mkdir -p "${composeRoot}"
    : >"${composeRoot}/images.env"
    printf '%s\n' '{"services":{},"networks":{}}' >"${composeRoot}/compose.json"
    printf '%s\n' '{"compose":{"profiles":["core-xray","core-sing-box"]}}' >"${composeRoot}/deployment.json"
    dockerInstallRoot() { printf '%s\n' "${composeRoot}"; }
    dockerComposeFile() { printf '%s/compose.json\n' "${composeRoot}"; }
    # 模拟 Compose 默认交互读取 stdin，不能吞掉双核心循环的下一项。
    docker() { [[ "$1" == compose ]]; cat >/dev/null; }
    # 仅接住外部 env 边界，stdin 重定向继续由生产执行层提供。
    env() {
        [[ "${*:1:16}" == '-u PADM_DOCKER_ROOT -u PADM_NET_ROOT -u PADM_XRAY_IMAGE -u PADM_SINGBOX_IMAGE -u PADM_NGINX_IMAGE -u PADM_OPS_IMAGE -u PADM_NET_IMAGE docker compose' ]] || return 1
        shift 14
        "$@"
    }
    processed=()
    while IFS= read -r core; do
        dockerComposeRun exec -T "${core}" true
        processed+=("${core}")
    done <<< $'xray\nsing-box'
    [[ "${processed[*]}" == 'xray sing-box' ]]
)

(
    source "${PROJECT_ROOT}/docker/lib/bootstrap.sh"
    source "${PROJECT_ROOT}/docker/lib/lifecycle.sh"
    source "${PROJECT_ROOT}/docker/lib/schedule.sh"
    scheduleRoot="${TEST_ROOT}/schedule"
    export PADM_DOCKER_SYSTEMD_DIR="${scheduleRoot}/units"
    export PADM_DOCKER_BIN_DIR="${scheduleRoot}/bin"
    mkdir -p "${scheduleRoot}/locks" "${PADM_DOCKER_SYSTEMD_DIR}" "${PADM_DOCKER_BIN_DIR}"
    dockerInstallRoot() { printf '%s\n' "${scheduleRoot}"; }
    dockerError() { printf '%s\n' "$*" >&2; }
    scheduler=systemd
    systemctl() {
        [[ "${scheduler}" == systemd ]] || return 1
        printf '%s\n' "$*" >>"${scheduleRoot}/systemctl.log"
    }
    pgrep() { [[ "${scheduler}" == cron ]]; }
    crontab() {
        if [[ "$1" == -l ]]; then
            if [[ -f "${scheduleRoot}/crontab" ]]; then cat "${scheduleRoot}/crontab";
            else printf 'no crontab for root\n' >&2; return 1; fi
        else
            cat >"${scheduleRoot}/crontab"
        fi
    }
    dockerTrafficScheduleInstall
    dockerTrafficScheduleInstall
    grep -qF "Environment=PADM_DOCKER_INSTALL_DIR=${scheduleRoot}" "${PADM_DOCKER_SYSTEMD_DIR}/padm-docker-traffic.service"
    grep -qF 'traffic collect' "${PADM_DOCKER_SYSTEMD_DIR}/padm-docker-traffic.service"
    grep -qxF 'AccuracySec=1s' "${PADM_DOCKER_SYSTEMD_DIR}/padm-docker-traffic.timer"
    dockerTrafficScheduleRemove
    [[ ! -e "${PADM_DOCKER_SYSTEMD_DIR}/padm-docker-traffic.timer" ]]
    scheduler=cron
    printf '0 0 * * * true # existing-job\n' >"${scheduleRoot}/crontab"
    dockerTrafficScheduleInstall
    dockerTrafficScheduleInstall
    [[ "$(grep -c '# padm-docker-traffic$' "${scheduleRoot}/crontab")" == 1 ]]
    dockerTrafficScheduleRemove
    [[ "$(<"${scheduleRoot}/crontab")" == '0 0 * * * true # existing-job' ]]
    scheduler=none
    ! dockerTrafficScheduleCheck
)

(
    source "${PROJECT_ROOT}/docker/lib/bootstrap.sh"
    source "${PROJECT_ROOT}/docker/lib/services.sh"
    source "${PROJECT_ROOT}/docker/lib/lifecycle.sh"
    rollbackRoot="${TEST_ROOT}/rollback-capability"
    rollbackFixture="${rollbackRoot}/backups/update.test"
    export PADM_DOCKER_INSTALL_DIR="${rollbackRoot}"
    mkdir -p "${rollbackFixture}" "${rollbackRoot}/config/sing-box"
    # 当前部署与备份明确未启用 SSH，保留回滚能力检查的真实前置查询。
    printf '%s\n' '{"core":{"type":"sing-box"},"host_integrations":[]}' >"${rollbackRoot}/deployment.json"
    printf '%s\n' '{"core":{"type":"sing-box"},"host_integrations":[]}' >"${rollbackFixture}/deployment.json"
    printf '{}\n' >"${rollbackRoot}/config/sing-box/users.base"
    dockerHostPreflight() { :; }
    dockerLockInstalledDeployment() { :; }
    dockerComposeFile() { :; }
    dockerLatestUpdateBackup() { printf '%s\n' "${rollbackFixture}"; }
    dockerTrafficBeforeChange() { touch "${rollbackRoot}/changed"; }
    dockerCandidateCompose() { touch "${rollbackRoot}/checked"; printf 'sing-box version 1.14.0\nTags: with_quic\n'; }
    ! dockerRollbackCommand
    [[ -f "${rollbackRoot}/checked" && ! -e "${rollbackRoot}/changed" ]]
    dockerCandidateCompose() { printf 'sing-box version 1.14.0\nTags: with_quic,with_v2ray_api\n'; }
    dockerTrafficRollbackCheck "${rollbackFixture}"
    dockerTrafficRuntimeCheck() { :; }
    dockerTrafficBeforeChange() { :; }
    dockerTrafficScheduleInstall() { return 1; }
    dockerComposeRun() { touch "${rollbackRoot}/changed"; }
    ! dockerLifecycleCommand up
    ! dockerLifecycleCommand restart
    [[ ! -e "${rollbackRoot}/changed" ]]
)

(
    source "${PROJECT_ROOT}/install-docker.sh" help
    assessmentRoot="${TEST_ROOT}/assessment-dual"
    export PADM_DOCKER_INSTALL_DIR="${assessmentRoot}"
    candidate="${assessmentRoot}/candidate"
    mkdir -p "${candidate}/config/"{xray,sing-box,nginx} "${candidate}/secrets/tls"
    dockerConfigureSpecMigrate "${PROJECT_ROOT}/docker/configure-nginx.example.json" \
        "${candidate}/base.json"
    jq --slurpfile reality "${PROJECT_ROOT}/docker/configure.example.json" '
      .core.secondary_type = "sing-box" |
      .core.protocols += [($reality[0].core.protocols[0] |
        .core = "sing-box" | .listener_id = "entry-sing-box" | .public_port = 25443)]
    ' "${candidate}/base.json" >"${candidate}/config/spec.json"
    dockerConfigureSpecValidate "${candidate}/config/spec.json"
    dockerGenerateXrayConfig "${candidate}/config/spec.json" "${candidate}/config/xray/config.json"
    dockerGenerateSingBoxConfig "${candidate}/config/spec.json" "${candidate}/config/sing-box/config.json"
    dockerGenerateCompose "${candidate}/config/spec.json" "${candidate}/compose.json"
    mkdir -p "${assessmentRoot}/bundle"
    dockerCurrentBundlePath() { printf '%s\n' "${assessmentRoot}/bundle"; }
    printf '%040d\n' 0 >"${assessmentRoot}/bundle/${PADM_DOCKER_BUNDLE_REF}"
    dockerGenerateDeployment "${candidate}/config/spec.json" "${candidate}/deployment.json"
    DOCKER_STAGED_BUNDLE_PATH=${PROJECT_ROOT}
    DOCKER_ASSESS_PROJECT=padm-docker-assess-abc123
    DOCKER_ASSESS_CANDIDATE=${candidate}
    calls="${assessmentRoot}/calls"
    # 外部 Compose 读走 stdin 时，候选循环仍必须遍历双核心。
    while IFS= read -r core; do
        DOCKER_ASSESS_PROJECT= PATH="${MOCK_BIN}:${PATH}" FAKE_DOCKER_LOG="${calls}" \
            dockerCandidateCompose "${candidate}" run --rm --no-deps "${core}" version >/dev/null
        printf 'visited %s\n' "${core}" >>"${calls}"
    done < <(printf 'xray\nsing-box\n')
    grep -q '^visited xray$' "${calls}"
    grep -q '^visited sing-box$' "${calls}"
    (
        dockerRealityProbeRun() {
            [[ "$1" == 30 ]] || return 1
            printf 'tls-probe %s\n' "$*" >>"${calls}"
        }
        dockerTlsValidateCandidate fixture "${candidate}/secrets/tls" example.com
        [[ "$(grep -c '^tls-probe ' "${calls}")" == 2 ]]
    )
    dockerCandidateCompose() {
        printf '%s\n' "$*" >>"${calls}"
        if [[ "$*" == *' nginx -t' ]]; then
            [[ "$*" != *'--add-host'* && "$*" == *'--file '* ]] || return 1
            jq -e '.services.nginx.extra_hosts | index("xray:127.0.0.1") != null' \
                "${candidate}/compose.nginx-check.json" >/dev/null || return 1
        fi
        if [[ "$*" == *'XRAY_JSON_STRICT=true xray -test -config /etc/padm/xray/.assessment-strict-probe.json'* ]]; then
            printf 'json: unknown field "padm_assessment_unknown_field"\n' >&2
            return 1
        fi
        if [[ "$*" == *' sing-box version' ]]; then
            printf 'sing-box version 1.14.0\nTags: %s\n' "${assessmentTags}"
        elif [[ "$*" == *' xray version' ]]; then
            printf 'Xray 26.8.29\n'
        fi
        [[ -z "${assessmentFailure:-}" || "$*" != *"${assessmentFailure}"* ]]
    }
    dockerTlsValidateCandidate() { printf 'tls %s\n' "$*" >>"${calls}"; [[ "${tlsFailure:-0}" == 0 ]]; }
    assessmentTags=with_quic,with_v2ray_api
    (
        DOCKER_ASSESS_PROJECT=
        # 普通初装同样不启动后端，校验 overlay 成功和失败都必须清理。
        dockerValidateCandidate "${candidate}/config/spec.json" "${candidate}"
        [[ ! -e "${candidate}/compose.nginx-check.json" ]]
        assessmentFailure='nginx -t'
        ! dockerValidateCandidate "${candidate}/config/spec.json" "${candidate}"
        [[ ! -e "${candidate}/compose.nginx-check.json" ]]
    )
    dockerAssessCandidate "${candidate}" >"${assessmentRoot}/result"
    grep -q '核心 sing-box: sing-box version' "${assessmentRoot}/result"
    grep -q 'TLS 校验: 通过' "${assessmentRoot}/result"
    grep -q '订阅校验: 通过' "${assessmentRoot}/result"
    grep -q 'sing-box check' "${calls}"
    grep -q 'subscription --check' "${calls}"
    grep -q 'nginx -t' "${calls}"
    [[ ! -e "${candidate}/compose.nginx-check.json" ]]
    for assessmentFailure in 'sing-box check' 'nginx -t' 'subscription --check'; do
        ! dockerAssessCandidate "${candidate}"
    done
    assessmentFailure=
    tlsFailure=1
    ! dockerAssessCandidate "${candidate}"
    tlsFailure=0
    assessmentTags=with_quic
    ! dockerAssessCandidate "${candidate}"
    assessmentTags=with_quic,with_v2ray_api
    jq '.core.secondary_type = null |
      .core.protocols |= map(select(.core == "xray")) |
      .host_integrations = [{type:"fail2ban",profile:"net-fail2ban",
        firewall_rules:["DOCKER-USER"],devices:[],schedules:[],
        settings:{ports:[443],chain:"DOCKER-USER"}}]' \
        "${candidate}/config/spec.json" >"${candidate}/host-spec.json"
    cp "${candidate}/config/spec.json" "${candidate}/dual-spec.json"
    cp "${candidate}/host-spec.json" "${candidate}/config/spec.json"
    dockerGenerateCompose "${candidate}/config/spec.json" "${candidate}/compose.json"
    dockerGenerateDeployment "${candidate}/config/spec.json" "${candidate}/deployment.json"
    dockerAssessCandidate "${candidate}" >"${assessmentRoot}/host-result"
    grep -q '宿主集成校验: 通过' "${assessmentRoot}/host-result"
    grep -q 'preflight fail2ban 443' "${calls}"
    assessmentFailure='preflight fail2ban'
    ! dockerAssessCandidate "${candidate}"
    assessmentFailure=
    cp "${candidate}/dual-spec.json" "${candidate}/config/spec.json"
    dockerGenerateCompose "${candidate}/config/spec.json" "${candidate}/compose.json"
    dockerGenerateDeployment "${candidate}/config/spec.json" "${candidate}/deployment.json"
    cp -- "${candidate}/config/sing-box/config.json" "${assessmentRoot}/original.json"
    jq '.outbounds += [{type:"block",tag:"legacy-block"}]' "${assessmentRoot}/original.json" \
        >"${candidate}/config/sing-box/config.json"
    ! dockerAssessCandidate "${candidate}"
    ln -s "${assessmentRoot}/original.json" "${candidate}/config/xray/unsafe.json"
    ! dockerAssessCandidate "${candidate}"
)

printf 'docker-phase6-regression-ok\n'
