#!/usr/bin/env bash

runRuntimeTempDirRegression() (
    local oldTmpDir="${TMPDIR:-}"
    local tmpRoot="${TMP_DIR}/runtime-tmp"
    local targetRoot="${TMP_DIR}/runtime-tempdir-target"
    local crontabPathMarker="${TMP_DIR}/runtime-crontab-path.txt"
    local jsonFile="${targetRoot}/state.json"
    local nestedJsonFile="${targetRoot}/missing/parent/state.json"
    local mkdirToolsLog="${TMP_DIR}/runtime-mkdir-tools.log"
    local mkdirStatus

    mkdir -p "${tmpRoot}" "${targetRoot}"
    TMPDIR="${tmpRoot}"

    : >"${mkdirToolsLog}"
    set +e
    (
        mkdir() {
            printf '%s\n' "$*" >>"${mkdirToolsLog}"
            [[ "$*" == "-p /etc/padm/xray/conf" ]] && return 1
            return 0
        }
        mkdirTools
    )
    mkdirStatus=$?
    set -e
    [[ "${mkdirStatus}" == "1" ]]
    grep -qx -- '-p /etc/padm/xray/conf' "${mkdirToolsLog}"
    grep -qx -- "-p ${tmpRoot}/padm-tls" "${mkdirToolsLog}"
    grep -qx -- '-p /usr/share/nginx/html/' "${mkdirToolsLog}"

    : >"${mkdirToolsLog}"
    (
        mkdir() {
            printf 'mkdir:%s\n' "$*" >>"${mkdirToolsLog}"
            return 0
        }
        chmod() {
            printf 'chmod:%s\n' "$*" >>"${mkdirToolsLog}"
            return 0
        }
        mkdirTools
    )
    grep -q -- 'chmod:700 .*subscribe_local' "${mkdirToolsLog}"
    grep -q -- 'chmod:700 .* /etc/padm/xray/conf' "${mkdirToolsLog}"
    grep -q -- 'chmod:700 .* /etc/padm/sing-box/conf' "${mkdirToolsLog}"
    grep -q -- 'chmod:700 .*subscribe_local/default' "${mkdirToolsLog}"
    grep -q -- 'chmod:700 .*subscribe_local/clashMeta' "${mkdirToolsLog}"
    grep -q -- 'chmod:700 .*subscribe_local/sing-box' "${mkdirToolsLog}"

    [[ "$(padmTmpFilePath padm-runtime-direct.log)" == "${tmpRoot}/padm-runtime-direct.log" ]]
    [[ "$(traditionalTlsAlpnTestLog)" == "${tmpRoot}/padm-alpn-xray-test.log" ]]
    [[ "$(xhttpConfigTestLog)" == "${tmpRoot}/padm-xhttp-test.log" ]]
    [[ "$(tuicConfigTestLog)" == "${tmpRoot}/padm-tuic-test.log" ]]
    [[ "$(coreTmpFilePath padm-core-xray-test.log)" == "${tmpRoot}/padm-core-xray-test.log" ]]
    [[ "$(coreTmpFilePath padm-core-xray-upgrade-test.log)" == "${tmpRoot}/padm-core-xray-upgrade-test.log" ]]
    [[ "$(coreTmpFilePath padm-core-sing-box-test.log)" == "${tmpRoot}/padm-core-sing-box-test.log" ]]
    [[ "$(coreTmpFilePath padm-core-sing-box-upgrade-test.log)" == "${tmpRoot}/padm-core-sing-box-upgrade-test.log" ]]
    [[ "$(coreTmpFilePath padm-xray.init.XXXXXX)" == "${tmpRoot}/padm-xray.init.XXXXXX" ]]
    [[ "$(coreTmpFilePath padm-sing-box.service.XXXXXX)" == "${tmpRoot}/padm-sing-box.service.XXXXXX" ]]
    [[ "$(coreTmpFilePath padm-xray.service.XXXXXX)" == "${tmpRoot}/padm-xray.service.XXXXXX" ]]
    [[ "$(adapterTmpPath padm-packages.XXXXXX)" == "${tmpRoot}/padm-packages.XXXXXX" ]]
    [[ "$(adapterTmpPath padm-tls)" == "${tmpRoot}/padm-tls" ]]
    [[ "$(adapterTmpPath padm-tls)/acme.sh" == "${tmpRoot}/padm-tls/acme.sh" ]]
    [[ "$(adapterTmpPath padm-tls/acme.sh.download.XXXXXX)" == "${tmpRoot}/padm-tls/acme.sh.download.XXXXXX" ]]
    [[ "$(adapterNginxRepoTemplate)" == "${tmpRoot}/padm-nginx-repo.XXXXXX" ]]
    [[ "$(adapterNginxPinTemplate)" == "${tmpRoot}/padm-nginx-pin.XXXXXX" ]]
    [[ "$(adapterNginxYumRepoTemplate)" == "${tmpRoot}/padm-nginx-yum-repo.XXXXXX" ]]
    [[ "$(adapterTmpPath padm-warp-repo.XXXXXX)" == "${tmpRoot}/padm-warp-repo.XXXXXX" ]]
    [[ "$(adapterTmpPath padm-warp-yum-repo.XXXXXX)" == "${tmpRoot}/padm-warp-yum-repo.XXXXXX" ]]
    [[ "$(accessControlXrayTestLog)" == "${tmpRoot}/padm-access-xray-test.log" ]]
    [[ "$(accessControlSingBoxTestLog)" == "${tmpRoot}/padm-access-sing-box-test.log" ]]
    [[ "$(aloneNginxTestLog)" == "${tmpRoot}/padm-alone-nginx-test.log" ]]
    [[ "$(realityStreamEnableBackupTemplate)" == "${tmpRoot}/padm-reality-stream.XXXXXX" ]]
    [[ "$(realityStreamDisableBackupTemplate)" == "${tmpRoot}/padm-reality-stream-disable.XXXXXX" ]]
    [[ "$(bbrSysctlLog)" == "${tmpRoot}/padm-bbr-sysctl.log" ]]
    [[ "$(bbrStateTempTemplate)" == "${tmpRoot}/padm-bbr-state.XXXXXX" ]]
    [[ "$(bbrSysctlTempTemplate)" == "${tmpRoot}/padm-bbr-sysctl.XXXXXX" ]]
    [[ "$(singBoxVMessHTTPUpgradeNginxTestLog)" == "${tmpRoot}/padm-sing-box-vmess-httpupgrade-nginx-test.log" ]]
    [[ "$(thirdPartyTcpScriptPath)" == "${tmpRoot}/padm-tcpx.sh" ]]
    [[ "$(realityScannerOutputPath 123)" == "${tmpRoot}/padm-realitlscanner-123.csv" ]]
    [[ "$(realityScannerOutputPath 123 sample-2)" == "${tmpRoot}/padm-realitlscanner-123-sample-2.csv" ]]
    [[ "$(realityTargetTmpPath padm-reality-target-xray-test.log)" == "${tmpRoot}/padm-reality-target-xray-test.log" ]]
    [[ "$(realityTargetTmpPath padm-reality-target-sing-box-test.log)" == "${tmpRoot}/padm-reality-target-sing-box-test.log" ]]
    [[ "$(realityTargetTmpPath padm-reality-target.XXXXXX)" == "${tmpRoot}/padm-reality-target.XXXXXX" ]]

    mv() {
        local sourceFile=${@: -2:1} targetFile=${@: -1}
        # 配置提交必须同目录重命名，不能依赖跨文件系统复制。
        [[ "${sourceFile%/*}" == "${targetFile%/*}" ]] || return 1
        command mv "$@"
    }
    printf '{"ok":true}\n' | writeGeneratedJsonFile "${jsonFile}" padm-runtime-json
    jq -e '.ok == true' "${jsonFile}" >/dev/null
    if regressionFindHasMatches "${tmpRoot}" -mindepth 1 -maxdepth 1 -name 'padm-runtime-json.*'; then
        return 1
    fi
    printf '{"nested":true}\n' | writeGeneratedJsonFile "${nestedJsonFile}" padm-runtime-json
    jq -e '.nested == true' "${nestedJsonFile}" >/dev/null
    unset -f mv
    ! regressionFindHasMatches "${targetRoot}" -name '*.padm-runtime-json.*'

    crontab() {
        printf '%s\n' "$1" >"${crontabPathMarker}"
        grep -qxF '15 1 * * * echo ok' "$1"
    }
    installUserCrontabContent $'\n15 1 * * * echo ok\n'
    [[ "$(<"${crontabPathMarker}")" == "${tmpRoot}"/padm-crontab.* ]]
    if regressionFindHasMatches "${tmpRoot}" -mindepth 1 -maxdepth 1 -name 'padm-crontab.*'; then
        return 1
    fi

    if [[ -n "${oldTmpDir}" ]]; then export TMPDIR="${oldTmpDir}"; else unset TMPDIR; fi
)

runAutoReadUnsetAutoInstallRegression() (
    local value=
    unset AUTO_INSTALL AUTO_INSTALL_TYPE
    autoRead regression_unset_auto_install "请输入:" value <<<"manual-value"
    [[ "${value}" == "manual-value" ]]
)

runMenuReadChoiceRegression() (
    local value=previous
    set +e
    menuReadChoice regression_menu_eof "请选择:" value </dev/null
    local readStatus=$?
    set -e
    [[ "${readStatus}" -ne 0 ]]
    [[ -z "${value}" ]]

    value=previous
    set +e
    menuReadChoice regression_menu_empty "请选择:" value < <(printf '\n')
    readStatus=$?
    set -e
    [[ "${readStatus}" -ne 0 ]]
    [[ -z "${value}" ]]

    value=previous
    menuReadChoice regression_menu_allow_empty "请选择:" value true < <(printf '\n')
    [[ -z "${value}" ]]
    menuReadChoice regression_menu_empty "请选择:" value interactive < <(printf '\n')
    [[ "${value}" == 0 ]]
    regressionExpectStatus 1 menuReadChoice regression_menu_eof "请选择:" value interactive </dev/null

    AUTO_INSTALL=true
    AUTO_INSTALL_TYPE=reality
    AUTO_INSTALL_SUMMARY_SHOWN=
    value=previous
    menuReadChoice install_type "请选择:" value </dev/null
    [[ "${value}" == "3" ]]
    regressionExpectStatus 1 menuReadChoice regression_menu_empty "请选择:" value interactive </dev/null
    [[ -z "${value}" ]]
    unset AUTO_INSTALL AUTO_INSTALL_TYPE AUTO_INSTALL_SUMMARY_SHOWN

    (
        tuicAlgorithm=
        lastInstallationConfig=
        initTuicProtocol <<<""
        [[ "${tuicAlgorithm}" == "cubic" ]]
        tuicAlgorithm=
        regressionExpectStatus 1 initTuicProtocol </dev/null
        [[ -z "${tuicAlgorithm}" ]]
    )
    (
        realityEntryHost=entry.example.com
        realityTargetHost=
        AUTO_REALITY_TARGET=
        regressionExpectStatus 1 collectRealityProfile </dev/null
        [[ -z "${realityTargetHost}" ]]
    )
)

runInstallWorkflowRegression() (
    local release=debian
    local renderedIds= errors=0 shown=0
    local answer inputFd nextInput output apply
    unset AUTO_INSTALL AUTO_INSTALL_TYPE AUTO_INSTALL_SUMMARY_SHOWN AUTO_PROTOCOLS AUTO_REUSE_LAST AUTO_DOMAIN AUTO_PORT
    echoContent() { :; }
    menuLine() { :; }
    menuMutedLine() { :; }
    menuSection() { :; }
    menuClose() { :; }
    statusCard() { :; }
    menuItem() { renderedIds+="$1"$'\n'; }
    menuReturnItem() { renderedIds+="$1"$'\n'; }
    protocolMenuDescription() { printf 'regression'; }
    errorCard() { errors=$((errors + 1)); }
    showAutoInstallSummary() { :; }
    showLastInstallationConfig() { shown=$((shown + 1)); }
    # 流程用例使用占位域名，DNS 结果由协议回归单独验证。
    dig() { return 0; }
    checkHysteria2InstallDNS() { return 0; }

    (
        # 同一会话重新检测安装状态，不能沿用旧核心路径或 Reality 标记。
        # shellcheck source=/dev/null
        source "${PROJECT_ROOT}/shell/core/state.sh"
        local root="${TMP_DIR}/install-state-refresh"
        local coreInstallType= ctlPath=stale realityStatus=12 customPort=
        local configPath= singBoxConfigPath= frontingType=02_VLESS_TCP_inbounds
        local PADM_XRAY_BINARY="${root}/xray"
        local PADM_XRAY_CONF_DIR="${root}/reality"
        local PADM_SINGBOX_BINARY="${root}/sing-box"
        local PADM_SINGBOX_CONFIG_DIR="${root}/sing-box-config"
        mkdir -p "${PADM_XRAY_CONF_DIR}" "${root}/tls" "${PADM_SINGBOX_CONFIG_DIR}"
        cp /usr/bin/true "${PADM_XRAY_BINARY}"
        cp /usr/bin/true "${PADM_SINGBOX_BINARY}"
        printf '{}\n' >"${PADM_XRAY_CONF_DIR}/07_VLESS_vision_reality_inbounds.json"
        printf '{}\n' >"${PADM_XRAY_CONF_DIR}/12_VLESS_XHTTP_inbounds.json"
        readInstallType
        [[ "${coreInstallType}" == 1 && "${ctlPath}" == "${PADM_XRAY_BINARY}" && "${realityStatus}" == 12 ]]

        PADM_XRAY_CONF_DIR="${root}/tls"
        printf '{"inbounds":[{"port":8443}]}\n' >"${PADM_XRAY_CONF_DIR}/02_VLESS_TCP_inbounds.json"
        readInstallType
        [[ "${coreInstallType}" == 1 && -z "${realityStatus}" ]]
        readCustomPort
        [[ "${customPort}" == 8443 ]]
        printf '{"inbounds":[{"port":443}]}\n' >"${PADM_XRAY_CONF_DIR}/02_VLESS_TCP_inbounds.json"
        readCustomPort
        [[ -z "${customPort}" ]]

        PADM_XRAY_CONF_DIR="${root}/grpc"
        mkdir -p "${PADM_XRAY_CONF_DIR}"
        local storedClients='[{"id":"11111111-1111-4111-8111-111111111111","email":"alice"},{"id":"22222222-2222-4222-8222-222222222222","email":"bob"}]'
        printf '{"inbounds":[{"settings":{"clients":%s}}]}\n' "${storedClients}" >"${PADM_XRAY_CONF_DIR}/08_VLESS_vision_gRPC_inbounds.json"
        readInstallType
        currentInstallProtocolType=",26,"
        frontingType=
        customPort=8443
        readCustomPort
        [[ -z "${customPort}" ]]
        readConfigHostPathUUID
        [[ "${currentUUID}" == 11111111-1111-4111-8111-111111111111 ]]
        [[ "$(jq -c . <<<"${currentClients}")" == "${storedClients}" ]]
        lastInstallationConfig=true
        local inputFd nextInput
        exec {inputFd}< <(printf 'next-parent-action\n')
        coreTemplateCollectInitialClients xray <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action && "$(jq -c . <<<"${currentClients}")" == "${storedClients}" ]]
        exec {inputFd}<&-

        PADM_XRAY_CONF_DIR="${root}/missing-xray"
        printf '{}\n' >"${PADM_SINGBOX_CONFIG_DIR}/07_VLESS_vision_reality_inbounds.json"
        readInstallType
        [[ "${coreInstallType}" == 2 && "${ctlPath}" == "${PADM_SINGBOX_BINARY}" && -z "${realityStatus}" ]]

        PADM_SINGBOX_CONFIG_DIR="${root}/missing-sing-box"
        readInstallType
        [[ -z "${coreInstallType}${ctlPath}${configPath}${singBoxConfigPath}${realityStatus}" ]]
        customPort=8443
        readCustomPort
        [[ -z "${customPort}" ]]
    )

    (
        # CDN 可以保留代理，且新入口须等旧核心释放端口后生效。
        set -E
        trap 'printf "原生 XHTTP TLS 安装回归失败：%s:%s\n" "${BASH_SOURCE[0]}" "${LINENO}" >&2' ERR
        source "${PROJECT_ROOT}/shell/core/services.sh"
        local root="${TMP_DIR}/native-xhttp-front"
        local PADM_XRAY_CONF_DIR="${root}/xray" PADM_TLS_DIR="${root}/tls"
        local nginxConfigPath="${root}/nginx/" nginxStaticPath="${root}/static"
        local configPath="${PADM_XRAY_CONF_DIR}/" singBoxConfigPath=
        local domain=edge.example.com currentHost= currentPath=entry customPath= currentPort= customPort= btDomain=
        local currentInstallProtocolType= frontingType= coreInstallType=1
        local selectCustomInstallType=,32, AUTO_PORT=8443 PADM_INSTALL_CLIENTS_PREPARED=true
        local currentClients='[{"id":"11111111-1111-4111-8111-111111111111","email":"alice"},
            {"id":"22222222-2222-4222-8222-222222222222","email":"bob"}]'
        local xhttpConfig="${configPath}32_VLESS_XHTTP_TLS_inbounds.json"
        local nginxConfig="${nginxConfigPath}alone.conf"
        local events= SERVICE_ACTIONS= failedService=
        mkdir -p "${PADM_XRAY_CONF_DIR}" "${PADM_TLS_DIR}" "${nginxConfigPath}" "${nginxStaticPath}"
        installTools() { :; }
        installTLS() { events+=$'tls\n'; }
        allowPort() { events+="allow:$1"$'\n'; }
        checkPortOpen() { return 61; }
        nginxBlog() { :; }
        nginx() { [[ "$1" != -v ]] || printf 'nginx version: nginx/1.26.3\n' >&2; }
        installXray() { :; }
        addXrayOutbound() { :; }
        installSniffing() { :; }
        initXrayConfig() { initXrayConfigApply "$@"; }
        installXrayService() { :; }
        installCronTLS() { :; }
        handleSingBox() { events+="sing-box:$1"$'\n'; }
        handleNginx() { events+="nginx:$1"$'\n'; }
        runServiceAction() {
            events+="$1:$2"$'\n'
            [[ "$1" != "${failedService}" ]]
        }
        persistRealityEntryProfile() { :; }
        checkGFWStatue() { :; }
        cleanUp() { :; }
        showAccounts() { events+=$'accounts\n'; }

        AUTO_PORT=31308
        regressionExpectStatus 1 prepareXrayInstallInputs
        AUTO_PORT=8443
        local oldUpgrade="${nginxConfigPath}sing_box_VMess_HTTPUpgrade.conf"
        printf 'listen 8443 ssl;\n' >"${oldUpgrade}"
        printf 'listen 8443 ssl;\n' >"${nginxConfigPath}subscribe.conf"
        regressionExpectStatus 1 prepareXrayInstallInputs
        rm -f -- "${nginxConfigPath}subscribe.conf"
        prepareXrayInstallInputs
        customXrayInstallApply
        [[ ! -e "${oldUpgrade}" ]]
        [[ "${events}" == $'allow:8443\ntls\nsing-box:stop\nxray:restart\nnginx:restart\naccounts\n' ]] || {
            printf '原生 XHTTP TLS 安装服务顺序异常：%q\n' "${events}" >&2
            return 1
        }
        grep -Fxq '    listen 8443 ssl;' "${nginxConfig}"
        grep -Fxq '    http2 on;' "${nginxConfig}"
        grep -Fxq '    location ^~ /entryxhttp/ {' "${nginxConfig}"
        grep -Fxq '        grpc_pass grpc://127.0.0.1:31308;' "${nginxConfig}"
        grep -Fxq '        grpc_set_header Host edge.example.com;' "${nginxConfig}"
        grep -Fxq '        grpc_read_timeout 5d;' "${nginxConfig}"
        (
            # 使用回归镜像内的真实版本选择 HTTP/2 指令，并校验证书和整份配置。
            unset -f nginx
            command openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 \
                -subj "/CN=${domain}" -keyout "${PADM_TLS_DIR}/${domain}.key" -out "${PADM_TLS_DIR}/${domain}.crt"
            printf 'pid %s/nginx.pid;\nerror_log stderr;\nevents {}\nhttp {\naccess_log off;\n' "${root}" >"${root}/test.conf"
            renderXhttpTlsNginxConfig >>"${root}/test.conf"
            printf '}\n' >>"${root}/test.conf"
            nginx -t -p "${root}/" -c "${root}/test.conf"
        )
        jq -e '.inbounds[0] | .listen == "127.0.0.1" and .port == 31308 and
            .settings.clients[0].email == "alice-VLESS_XHTTP_TLS" and
            (.streamSettings | .network == "xhttp" and .security == "none" and .xhttpSettings.mode == "auto")' "${xhttpConfig}" >/dev/null
        readInstallProtocolType
        readConfigHostPathUUID
        readCustomPort
        [[ "${currentHost}" == edge.example.com && "${currentPort}" == 8443 && "${customPort}" == 8443 &&
            "${currentPath}" == entry && "${currentUUID}" == 11111111-1111-4111-8111-111111111111 ]]
        (
            # 从菜单新增的默认入口转到 TLS 前端，刷新订阅时读取别名端口。
            local refreshedPort= hysteriaPort= aliasFile="${configPath}02_dokodemodoor_inbounds_5443_default.json"
            local directFile="${configPath}12_VLESS_XHTTP_inbounds.json"
            readInstallType() { :; }
            readSingBoxConfig() { :; }
            reloadXrayProtocolCore() { :; }
            refreshManagedProtocolSubscriptions() {
                readConfigHostPathUUID || return 1
                refreshedPort=${currentDefaultPort}
            }
            addCorePort <<< $'2\n5443\n5443\n0'
            [[ "${refreshedPort}" == 5443 ]]
            jq -e '.inbounds[0] | .port == 5443 and .settings.port == 8443' "${aliasFile}" >/dev/null
            printf '%s\n' '{"inbounds":[{"port":9443}]}' >"${directFile}"
            [[ "$(corePortForwardTarget)" == 8443 ]]
            rm -- "${aliasFile}"
            regressionExpectStatus 1 corePortForwardTarget
            rm -- "${directFile}"
        )
        cp "${nginxConfig}" "${root}/original.conf"
        sed -i '/http2 on;/d' "${nginxConfig}"
        regressionExpectStatus 2 readConfigHostPathUUID
        sed '/grpc_pass /i\    }\n    location /other/ {' "${root}/original.conf" >"${nginxConfig}"
        regressionExpectStatus 2 readConfigHostPathUUID
        regressionExpectStatus 1 corePortForwardTarget
        cp "${root}/original.conf" "${nginxConfig}"
        sed -i 's|location \^~ /entryxhttp/|location ^~ /wrongxhttp/|' "${nginxConfig}"
        regressionExpectStatus 2 readConfigHostPathUUID
        (
            # 启动只能进入重装，旧配置需明确放弃复用。
            local cronName= PADM_XHTTP_TLS_REINSTALL_REQUIRED=false menuMode= AUTO_REUSE_LAST=
            local unrelatedReadInvalid=false
            eval "$(awk '/^initScriptRuntime\(\)/,/^}/ { print } /^runMainMenu\(\)/,/^}/ { print }' "${PROJECT_ROOT}/install.sh")"
            parseInstallArgs() { :; }
            autoInstallValidateRequiredInputs() { :; }
            initVar() { :; }
            checkSystem() { :; }
            checkCPUVendor() { :; }
            readInstallType() { :; }
            readCustomPort() { return 1; }
            readSingBoxConfig() { [[ "${unrelatedReadInvalid}" == false ]]; }
            checkRoot() { :; }
            handleScriptCommand() { :; }
            menu() { menuMode=${1:-}; }

            unrelatedReadInvalid=true
            regressionExpectStatus 1 initScriptRuntime fixture
            unrelatedReadInvalid=false
            cronName=InstallSubscription
            regressionExpectStatus 1 initScriptRuntime fixture
            cronName=RenewTLS
            initScriptRuntime fixture
            cronName=
            initScriptRuntime fixture
            [[ "${PADM_XHTTP_TLS_REINSTALL_REQUIRED}" == true ]]
            runMainMenu fixture
            [[ "${menuMode}" == install ]]
            local nginxConfigPath="${root}/missing/"
            regressionExpectStatus 2 readConfigHostPathUUID
            initScriptRuntime fixture
            [[ "${PADM_XHTTP_TLS_REINSTALL_REQUIRED}" == true ]]
            regressionExpectStatus 1 readLastInstallationConfig <<< ''
            readLastInstallationConfig <<< n
            [[ "${PADM_INSTALL_RESET_HISTORY}" == true && -z "${lastInstallationConfig}" ]]
            coreTemplateCollectInitialClients xray false true <<< y
            jq -e --slurpfile original "${xhttpConfig}" \
                'length == 2 and . == $original[0].inbounds[0].settings.clients' <<<"$(initXrayClients 32)" >/dev/null
            local AUTO_INSTALL=true
            regressionExpectStatus 1 readLastInstallationConfig
            AUTO_REUSE_LAST=no
            readLastInstallationConfig
            [[ "${PADM_INSTALL_RESET_HISTORY}" == true && "$(jq length <<<"${currentClients}")" == 2 ]]
        )

        events=
        failedService=xray
        regressionExpectStatus 1 completeCoreInstall xray 11 12
        [[ "${events}" == $'sing-box:stop\nxray:restart\n' ]]
        events=
        failedService=nginx
        regressionExpectStatus 1 completeCoreInstall xray 11 12
        [[ "${events}" == $'sing-box:stop\nxray:restart\nnginx:restart\n' ]]
        events=
        failedService=
        local PADM_CORE_INSTALL_HAS_XHTTP_FRONT=true
        selectCustomInstallType=,1,
        (
            # 原 Nginx 的端口检查在 Xray 模板生成期间即可通过。
            local PADM_CORE_TEMPLATE_TRANSACTION_ACTIVE=true PADM_CORE_INSTALL_XHTTP_FRONT_PORT=8443
            local realityPort=8443 oldFrontRunning=true AUTO_PORT=8443
            nginxRunning() { [[ "${oldFrontRunning}" == true ]]; }
            handleNginx() { [[ "$1" == stop ]] && oldFrontRunning=false; }
            checkPort() { [[ "$1" == 8443 ]] && ! nginxRunning; }
            realityStreamValidateState() { :; }
            realityStreamSplitEnabled() { return 1; }
            initXrayRealityPort
        )
        completeCoreInstall xray 11 12
        [[ ! -e "${nginxConfig}" && "${events}" == $'sing-box:stop\nnginx:stop\nxray:restart\nnginx:refresh\naccounts\n' ]]
    )

    # 菜单连续编号，中文逗号多选映射为协议 ID，旧的跳号输入原地纠错。
    exec {inputFd}< <(printf '999\n0,1\n21\n1，10\nnext-parent-action\n')
    selectCoreInstallProtocols xray <&"${inputFd}"
    [[ "${selectCustomInstallType}" == ",1,28," && "${errors}" == "3" ]]
    [[ "${renderedIds}" == $'1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n0\n' ]] || {
        printf 'Xray 协议菜单编号与预期不符：%q\n' "${renderedIds}" >&2
        return 1
    }
    read -r -u "${inputFd}" nextInput
    [[ "${nextInput}" == "next-parent-action" ]]
    exec {inputFd}<&-
    renderedIds=
    selectCoreInstallProtocols sing-box <<<"2,9"
    [[ "${selectCustomInstallType}" == ",3,31," ]]
    [[ "${renderedIds}" == $'1\n2\n3\n4\n5\n6\n7\n8\n9\n0\n' ]]

    renderedIds=
    exec {inputFd}< <(printf 'next-parent-action\n')
    selectCoreInstallProtocols xray "1,21" <&"${inputFd}"
    [[ "${selectCustomInstallType}" == ",1,21," ]]
    [[ "${renderedIds}" == $'1\n21\n' ]]
    read -r -u "${inputFd}" nextInput
    [[ "${nextInput}" == "next-parent-action" ]]
    exec {inputFd}<&-
    regressionExpectStatus 1 selectCoreInstallProtocols sing-box 2 </dev/null
    [[ -z "${selectCustomInstallType}" ]]

    (
        # 冲突组合在选择页纠正；预选和自动安装失败时不消费后续输入。
        local protocolId core inputFd nextInput errors=0
        for protocolId in 21 22 23 24 25 27 29; do
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 selectCoreInstallProtocols xray "28,${protocolId}" <&"${inputFd}"
            [[ -z "${selectCustomInstallType}" ]]
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action ]]
            exec {inputFd}<&-
        done
        exec {inputFd}< <(printf '10,7\n11,7\nnext-parent-action\n')
        selectCoreInstallProtocols xray <&"${inputFd}"
        [[ "${selectCustomInstallType}" == ,29,25, && "${errors}" == 8 ]]
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action ]]
        exec {inputFd}<&-
        local AUTO_INSTALL=true AUTO_PROTOCOLS=28,27
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 selectCoreInstallProtocols xray <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ -z "${selectCustomInstallType}" && "${nextInput}" == next-parent-action ]]
        exec {inputFd}<&-
        for core in xray sing-box; do
            selectCoreInstallProtocols "${core}" 1,28 </dev/null
            [[ "${selectCustomInstallType}" == ,1,28, ]]
        done
    )

    selectCustomInstallType=previous
    regressionExpectStatus 1 selectCoreInstallProtocols xray </dev/null
    [[ -z "${selectCustomInstallType}" ]]
    selectCustomInstallType=previous
    regressionExpectStatus 1 selectCoreInstallProtocols xray < <(printf 'invalid')
    [[ -z "${selectCustomInstallType}" ]]
    local cancelKey
    for cancelKey in "" 0; do
        exec {inputFd}< <(printf '%s\nnext-parent-action\n' "${cancelKey}")
        regressionExpectStatus 1 selectCoreInstallProtocols xray <&"${inputFd}"
        [[ -z "${selectCustomInstallType}" ]]
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == "next-parent-action" ]]
        exec {inputFd}<&-
    done

    AUTO_PROTOCOLS=999
    for AUTO_INSTALL in true 1 false; do
        exec {inputFd}< <(printf '1\nnext-parent-action\n')
        regressionExpectStatus 1 selectCoreInstallProtocols xray <&"${inputFd}"
        [[ -z "${selectCustomInstallType}" ]]
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == "1" ]]
        exec {inputFd}<&-
    done
    AUTO_PROTOCOLS="1，31"
    selectCoreInstallProtocols sing-box </dev/null
    [[ "${selectCustomInstallType}" == ",1,31," ]]
    unset AUTO_INSTALL AUTO_PROTOCOLS

    configPath=
    lastInstallationConfig=true
    exec {inputFd}< <(printf 'next-parent-action\n')
    readLastInstallationConfig <&"${inputFd}"
    [[ -z "${lastInstallationConfig}" && "${shown}" == "0" ]]
    read -r -u "${inputFd}" nextInput
    [[ "${nextInput}" == "next-parent-action" ]]
    exec {inputFd}<&-

    configPath=/regression/installed/
    for answer in "" y Y yes YES true True 1; do
        lastInstallationConfig=previous
        readLastInstallationConfig <<<"${answer}"
        [[ "${lastInstallationConfig}" == "true" ]]
    done
    for answer in n N no NO false False 0; do
        lastInstallationConfig=previous
        currentHost=old.example.com
        currentUUID=old-user
        currentClients='[{"id":"old-user"}]'
        customPort=8443
        hysteria2BandwidthMode=bbr
        hysteria2ClientDownloadSpeed=240
        hysteria2ClientUploadSpeed=90
        hysteria2ObfsType=salamander
        hysteria2ObfsPassword=old-secret
        hysteria2Masquerade=https://old.example.com
        readLastInstallationConfig <<<"${answer}"
        [[ -z "${lastInstallationConfig}${currentHost}${currentUUID}${currentClients}${customPort}" ]]
        [[ -z "${hysteria2BandwidthMode}${hysteria2ClientDownloadSpeed}${hysteria2ClientUploadSpeed}${hysteria2ObfsType}${hysteria2ObfsPassword}${hysteria2Masquerade}" ]]
        [[ "${PADM_INSTALL_RESET_HISTORY}" == true ]]
    done
    shown=0
    exec {inputFd}< <(printf 'maybe\n\nnext-parent-action\n')
    readLastInstallationConfig <&"${inputFd}"
    [[ "${lastInstallationConfig}" == "true" && "${shown}" == "1" ]]
    read -r -u "${inputFd}" nextInput
    [[ "${nextInput}" == "next-parent-action" ]]
    exec {inputFd}<&-
    lastInstallationConfig=previous
    regressionExpectStatus 1 readLastInstallationConfig </dev/null
    [[ -z "${lastInstallationConfig}" ]]
    lastInstallationConfig=previous
    regressionExpectStatus 1 readLastInstallationConfig < <(printf 'n')
    [[ -z "${lastInstallationConfig}" ]]
    readLastInstallationConfig <<<"n"
    [[ -z "${lastInstallationConfig}" ]]

    for AUTO_INSTALL in true 1 false; do
        unset AUTO_REUSE_LAST
        readLastInstallationConfig </dev/null
        [[ "${lastInstallationConfig}" == "true" ]]
    done
    AUTO_REUSE_LAST=maybe
    for AUTO_INSTALL in true 1 false; do
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 readLastInstallationConfig <&"${inputFd}"
        [[ -z "${lastInstallationConfig}" ]]
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == "next-parent-action" ]]
        exec {inputFd}<&-
    done
    AUTO_REUSE_LAST=yes
    readLastInstallationConfig </dev/null
    [[ "${lastInstallationConfig}" == "true" ]]
    AUTO_REUSE_LAST=no
    readLastInstallationConfig </dev/null
    [[ -z "${lastInstallationConfig}" ]]
    unset AUTO_INSTALL AUTO_REUSE_LAST

    (
        # 历史读取失败不阻断显式重填；复用和交互仍失败且不消费上级输入。
        showLastInstallationConfig() { shown=$((shown + 1)); return 1; }
        for AUTO_INSTALL in true 1 false; do
            for AUTO_REUSE_LAST in n N no NO false False 0; do
                shown=0 currentHost=old.example.com currentUUID=old-user customPort=8443
                readLastInstallationConfig </dev/null
                [[ "${shown}" == 0 && "${PADM_INSTALL_RESET_HISTORY}" == true &&
                    -z "${lastInstallationConfig}${currentHost}${currentUUID}${customPort}" ]]
            done
            AUTO_REUSE_LAST=yes
            regressionExpectStatus 1 readLastInstallationConfig </dev/null
            [[ -z "${lastInstallationConfig}" && "${PADM_INSTALL_RESET_HISTORY}" == false ]]
        done
        unset AUTO_INSTALL AUTO_REUSE_LAST
        exec {inputFd}< <(printf 'n\nnext-parent-action\n')
        regressionExpectStatus 1 readLastInstallationConfig <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == n ]]
        exec {inputFd}<&-
    )

    (
        # 重新填写后取消两核安装，证书、订阅、服务和 ACME 文件必须原样保留。
        local root="${TMP_DIR}/install-reset-inputs" file before core protocols events= inputBefore
        local PADM_INSTALL_RESET_HISTORY=false
        local PADM_REALITY_ENTRY_HOST_FILE="${root}/reality_entry_host"
        mkdir -p "${root}/tls" "${root}/subscribe" "${root}/services" "${root}/home/.acme.sh" "${root}/conf"
        for file in tls/example.crt tls/example.key subscribe/user services/xray.service home/.acme.sh/account.conf conf/inbound.json reality_entry_host; do
            printf 'old.example.com\n' >"${root}/${file}"
        done
        before=$(find "${root}" -type f -exec sha256sum {} + | LC_ALL=C sort)
        configPath="${root}/conf/"
        showLastInstallationConfig() {
            currentHost=old.example.com
            currentUUID=11111111-1111-4111-8111-111111111111
            currentClients='[{"id":"11111111-1111-4111-8111-111111111111"}]'
            currentPath=old-path
            customPort=8443
            realityPort=10001
            realityGrpcPort=10002
            xHTTPort=10003
            singBoxVLESSRealityVisionSNI=old-target.example.com
        }
        installTools() { events+=$'tools\n'; return 1; }
        coreTemplateConfigBackupCreate() { events+=$'backup\n'; return 1; }
        nginxRunning() { return 1; }
        for core in xray sing-box; do
            apply=customXrayInstall
            protocols=21
            [[ "${core}" != sing-box ]] || { protocols=3; apply=customSingBoxInstall; }
            domain=previous.example.com currentHost=previous.example.com currentUUID=previous-user
            currentClients='[{"id":"previous-user"}]' currentPath=previous-path customPort=7443
            realityPort=10011 realityGrpcPort=10012 xHTTPort=10013
            singBoxVLESSRealityVisionSNI=previous-target.example.com lastInstallationConfig=previous
            unset tuicHeartbeat
            inputBefore=$(declare -p domain currentHost currentUUID currentClients currentPath customPort \
                realityPort realityGrpcPort xHTTPort singBoxVLESSRealityVisionSNI lastInstallationConfig)
            regressionExpectStatus 1 "${apply}" "${protocols}" < <(printf 'n\n\n')
            [[ -z "${events}" ]]
            [[ ! -v tuicHeartbeat ]]
            [[ "$(declare -p domain currentHost currentUUID currentClients currentPath customPort \
                realityPort realityGrpcPort xHTTPort singBoxVLESSRealityVisionSNI lastInstallationConfig)" == "${inputBefore}" ]]
            [[ "${PADM_INSTALL_RESET_HISTORY}" == false && "${configPath}" == "${root}/conf/" ]]
            [[ "$(find "${root}" -type f -exec sha256sum {} + | LC_ALL=C sort)" == "${before}" ]]
        done

        # 重填不能从磁盘捡回旧入口；显式自动参数仍优先，管理路径仍可读取原入口。
        readLastInstallationConfig <<<"n"
        realityOnlyWithDomain=true
        unset AUTO_ENTRY_HOST AUTO_DOMAIN
        regressionExpectStatus 1 collectEntryProfile <<<""
        [[ -z "${realityEntryHost}" ]]
        AUTO_DOMAIN=new.example.com
        AUTO_UUID=22222222-2222-4222-8222-222222222222
        AUTO_USER=new-user
        AUTO_PORT=9443
        readLastInstallationConfig <<<"n"
        collectEntryProfile </dev/null
        coreTemplateCollectInitialClients xray </dev/null
        [[ "${realityEntryHost}" == new.example.com && "$(jq -r '.[0].id' <<<"${currentClients}")" == "${AUTO_UUID}" && "${AUTO_PORT}" == 9443 ]]
        currentClients=
        coreTemplateCollectInitialClients sing-box </dev/null
        [[ "$(jq -r '.[0].uuid' <<<"${currentClients}")" == "${AUTO_UUID}" ]]
        currentClients=
        coreTemplateCollectInitialClients sing-box true </dev/null
        [[ "$(jq -r '.[0].password' <<<"${currentClients}")" == "${AUTO_UUID}" ]]
        unset AUTO_DOMAIN AUTO_UUID AUTO_USER AUTO_PORT
        PADM_INSTALL_RESET_HISTORY=false
        collectEntryProfile </dev/null
        [[ "${realityEntryHost}" == old.example.com ]]
    )

    (
        # 协议和模式在事务外确认；取消不能触发原事务的备份、回滚或服务恢复。
        local core install input mode events= selectionErrors=0 inputFd nextInput xrayState=true singBoxState=true
        local PADM_CORE_TEMPLATE_TRANSACTION_ACTIVE=
        unset AUTO_INSTALL AUTO_PROTOCOLS AUTO_REALITY_DOMAIN
        coreSelectionErrorCard() { selectionErrors=$((selectionErrors + 1)); }
        protocolSelectionShowRiskNotes() { :; }
        coreTemplateConfigBackupCreate() {
            events+=$'backup\n'
            printf -v "$1" '%s' "${TMP_DIR}/install-selection-backup"
        }
        coreSwitchCleanupBackupCreate() { printf -v "$1" '%s' ""; }
        checkLogBackupRestore() { events+=$'rollback\n'; }
        padmRemoveCleanupPath() { :; }
        nginxRunning() { return 0; }
        xrayRunning() { [[ "${xrayState}" == true ]]; }
        singBoxRunning() { [[ "${singBoxState}" == true ]]; }
        handleXray() { events+="xray:$1"$'\n'; xrayState=false; [[ "$1" != start ]] || xrayState=true; }
        handleSingBox() { events+="sing-box:$1"$'\n'; singBoxState=false; [[ "$1" != start ]] || singBoxState=true; }
        handleNginx() { events+="nginx:$1"$'\n'; }
        padmRunPortAllowTransaction() { "$@"; }
        readLastInstallationConfig() { events+=$'read-last\n'; return 0; }
        collectEntryProfile() { events+=$'entry\n'; }
        coreTemplateCollectInitialClients() { events+=$'clients\n'; }
        prepareXrayInstallInputs() { :; }
        prepareSingBoxInstallInputs() { :; }
        installTools() { events+=$'tools\n'; return 1; }
        for core in xray sing-box; do
            install=customXrayInstall
            [[ "${core}" != sing-box ]] || install=customSingBoxInstall
            for input in "" $'0\n' $'1\n' $'1\n2' $'1\n0\n'; do
                events=
                regressionExpectStatus 1 "${install}" < <(printf '%s' "${input}")
                [[ -z "${events}" ]]
            done
            exec {inputFd}< <(printf '0\nnext-parent-action\n')
            regressionExpectStatus 1 "${install}" <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ -z "${events}" && "${nextInput}" == next-parent-action ]]
            exec {inputFd}<&-

            # 纠错只读取当前字段；回车保留普通模式，后续 Apply 不再重复选择。
            for mode in "" 2; do
                events=
                selectionErrors=0
                exec {inputFd}< <(printf '999\n1\n9\n%s\nnext-parent-action\n' "${mode}")
                regressionExpectStatus 1 "${install}" <&"${inputFd}"
                read -r -u "${inputFd}" nextInput
                [[ "${selectCustomInstallType}" == ,1, && "${nextInput}" == next-parent-action && "${selectionErrors}" == 1 ]]
                [[ "${events}" == $'read-last\nentry\nclients\nbackup\ntools\n'"${core}:stop"$'\nrollback\n'"${core}:start"$'\n' ]]
                if [[ "${mode}" == 2 ]]; then
                    [[ "${realityOnlyWithDomain}" == true ]]
                else
                    [[ -z "${realityOnlyWithDomain}" ]]
                fi
                exec {inputFd}<&-
            done
        done
    )

    (
        # 双核心尚未清理时只验证安装目标，不能误读旧核心的运行状态。
        local checks= detections=0 state=false core
        local PADM_CHECK_GFW_SERVICE_ATTEMPTS=1 PADM_CHECK_GFW_SERVICE_INTERVAL=0
        readInstallType() { detections=$((detections + 1)); coreInstallType=1; }
        xrayRunning() { checks+=xray; [[ "${core}" == xray && "${state}" == true || "${core}" == sing-box ]]; }
        singBoxRunning() { checks+=sing-box; [[ "${core}" == sing-box && "${state}" == true || "${core}" == xray ]]; }
        for core in xray sing-box; do
            checks=
            state=false
            regressionExpectStatus 1 checkGFWStatue 1 "${core}"
            [[ "${checks}" == "${core}" && "${detections}" == 0 ]]
            checks=
            state=true
            checkGFWStatue 1 "${core}"
            [[ "${checks}" == "${core}" && "${detections}" == 0 ]]
        done
    )

    (
        # 收尾按实际入口决定 Nginx 依赖，不能让直连安装因未安装 Nginx 回滚。
        source "${PROJECT_ROOT}/shell/core/services.sh"
        local root="${TMP_DIR}/install-nginx-dependencies"
        local nginxConfigPath="${root}/nginx/" currentInstallProtocolType= selectCustomInstallType=
        local PADM_NGINX_ERROR_LOG="${root}/nginx-error.log"
        local events= nginxStatus=127 id file
        mkdir -p "${nginxConfigPath}"
        realityStreamSplitConfFile() { printf '%s\n' "${root}/stream.conf"; }
        realityStreamSplitEnabled() { return 1; }
        subscriptionWireGuardControlEnabled() { return 1; }
        singBoxMergeConfig() { return 0; }
        handleXray() { events+="xray:$1"$'\n'; }
        handleSingBox() { events+="sing-box:$1"$'\n'; }
        handleNginx() { events+="nginx:$1"$'\n'; }
        nginx() { events+="nginx:$1"$'\n'; return "${nginxStatus}"; }
        persistRealityEntryProfile() { return 0; }
        checkGFWStatue() { events+="check:$1:$2"$'\n'; }
        cleanUp() { events+="cleanup:$1"$'\n'; }
        showAccounts() { events+="accounts:$1"$'\n'; }
        local coreEvents=$'xray:stop\nsing-box:stop\nsing-box:start\n'
        local finishEvents=$'check:8:sing-box\ncleanup:xrayDel\naccounts:9\n'

        for id in 1 26 3 4 5 28 30 31 201; do
            selectCustomInstallType=",${id},"
            events=
            completeCoreInstall sing-box 8 9
            [[ "${events}" == "${coreEvents}${finishEvents}" && -z "${SERVICE_ACTIONS}" ]]
        done

        # 有证书不等于依赖 Nginx；HTTPUpgrade、已有订阅及共存入口仍须恢复。
        nginxStatus=0
        selectCustomInstallType=,23,
        events=
        completeCoreInstall sing-box 8 9
        [[ "${events}" == "${coreEvents}"$'nginx:-t\nnginx:stop\nnginx:start\n'"${finishEvents}" ]]
        for id in 1 3; do
            selectCustomInstallType=",${id},"
            for file in "${nginxConfigPath}subscribe.conf" "${root}/stream.conf"; do
                : >"${file}"
                events=
                completeCoreInstall sing-box 8 9
                [[ "${events}" == "${coreEvents}"$'nginx:-t\nnginx:stop\nnginx:start\n'"${finishEvents}" ]]
                nginxStatus=1
                events=
                regressionExpectStatus 1 completeCoreInstall sing-box 8 9
                [[ "${events}" == "${coreEvents}"$'nginx:-t\n' && -z "${SERVICE_ACTIONS}" ]]
                nginxStatus=0
                rm -f "${file}"
            done
        done
        selectCustomInstallType=
        nginxRunning() { return 1; }
        events=
        completeCoreInstall sing-box 8 9
        [[ "${events}" == "${coreEvents}"$'nginx:start\n'"${finishEvents}" ]]
    )

    (
        # 坏历史路径只纠正本字段；自动安装仍拒绝，无需路径的协议不受影响。
        local core selection events= currentPath= lastInstallationConfig=
        local selectCustomInstallType= configPath=/regression/installed/ btDomain= AUTO_INSTALL=true AUTO_REUSE_LAST=
        showLastInstallationConfig() { currentPath='../unsafe'; }
        collectEntryProfile() { events+=$'entry\n'; }
        readInstallTLSDomain() { events+=$'domain\n'; }
        coreTemplateCollectInitialClients() { events+=$'users\n'; }
        prepareXrayInstallInputs() { events+=$'ports\n'; }
        prepareSingBoxInstallInputs() { events+=$'ports\n'; }
        coreSwitchConfigTransaction() { events+=$'transaction\n'; }
        for core in xray sing-box; do
            for selection in '' ,21, ,22, ,23,; do
                selectCustomInstallType=${selection}
                events=
                regressionExpectStatus 1 runCoreInstall "${core}" true </dev/null
                [[ -z "${events}" && "${currentPath}" == '../unsafe' ]]
            done
            selectCustomInstallType=,1,
            events=
            runCoreInstall "${core}" true </dev/null
            [[ "${events}" == $'entry\nusers\nports\ntransaction\n' ]]
            AUTO_REUSE_LAST=no selectCustomInstallType=,23, events=
            runCoreInstall "${core}" true </dev/null
            [[ -z "${currentPath}" && "${events}" == $'domain\nusers\nports\ntransaction\n' ]]
            AUTO_REUSE_LAST=
            (
                local AUTO_INSTALL= input inputFd nextInput oldUsers='[{"uuid":"saved-id","name":"saved"}]'
                local currentClients="${oldUsers}"
                local lastInstallationConfig=true
                readLastInstallationConfig() { currentPath='../unsafe'; }
                for selection in '' ,21, ,22, ,23,; do
                    selectCustomInstallType=${selection}
                    events=
                    exec {inputFd}< <(printf 'bad/path\nfixed-path\nnext-parent-action\n')
                    runCoreInstall "${core}" true <&"${inputFd}"
                    IFS= read -r nextInput <&"${inputFd}"
                    exec {inputFd}<&-
                    [[ "${currentPath}" == fixed-path && "${currentClients}" == "${oldUsers}" &&
                        "${nextInput}" == next-parent-action && "${events}" == $'domain\nusers\nports\ntransaction\n' ]]
                done
                for input in '' 0; do
                    events=
                    regressionExpectStatus 1 runCoreInstall "${core}" true < <(printf '%s' "${input}")
                    [[ "${currentPath}" == '../unsafe' && -z "${events}" && "${currentClients}" == "${oldUsers}" ]]
                done
                events=
                runCoreInstall "${core}" true <<<""
                padmIsSafeRoutePathSegment "${currentPath}"
                [[ "${events}" == $'domain\nusers\nports\ntransaction\n' && "${currentClients}" == "${oldUsers}" ]]
            )
        done
    )

    # 六个入口先确认历史和连接地址；取消不进入事务，重填标记只在本次安装可见。
    (
        local install input events= historyReads=0 inputFd nextInput oldEntry
        local configPath=/regression/installed/ currentHost= btDomain= domain=
        local PADM_INSTALL_RESET_HISTORY=parent-value
        unset AUTO_INSTALL AUTO_PROTOCOLS AUTO_REUSE_LAST AUTO_DOMAIN AUTO_ENTRY_HOST
        AUTO_REALITY_DOMAIN=yes
        showLastInstallationConfig() {
            historyReads=$((historyReads + 1))
            currentHost=old.example.com
            realityEntryHost=old.example.com
        }
        nginxRunning() { events+=$'nginx\n'; return 0; }
        handleNginx() { events+=$'service\n'; }
        coreTemplateCollectInitialClients() { :; }
        readInstallTLSPort() { :; }
        prepareXrayInstallInputs() { :; }
        prepareSingBoxInstallInputs() { :; }
        coreSwitchConfigTransaction() { events+="transaction:${PADM_INSTALL_RESET_HISTORY}"$'\n'; return 17; }
        for install in installXrayReality installSingBoxReality customXrayInstall customSingBoxInstall xrayCoreInstall singBoxInstall; do
            for input in "" n $'n\n' $'n\n\n'; do
                events=
                historyReads=0
                regressionExpectStatus 1 "${install}" 1 domain < <(printf '%s' "${input}")
                [[ -z "${events}" && "${historyReads}" == 1 && "${PADM_INSTALL_RESET_HISTORY}" == parent-value ]]
            done
            AUTO_INSTALL=false
            AUTO_REUSE_LAST=no
            AUTO_ENTRY_HOST=new.example.com
            AUTO_DOMAIN=new.example.com
            events=
            historyReads=0
            oldEntry=${realityEntryHost}
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 17 "${install}" 1 domain <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${events}" == $'transaction:true\n' && "${historyReads}" == 0 ]]
            [[ "${nextInput}" == next-parent-action && "${PADM_INSTALL_RESET_HISTORY}" == parent-value ]]
            if [[ "${selectCustomInstallType}" == ,1, ]]; then
                [[ "${realityEntryHost}" == "${oldEntry}" ]]
            else
                [[ -z "${domain}" ]]
            fi
            exec {inputFd}<&-
            unset AUTO_INSTALL AUTO_REUSE_LAST AUTO_ENTRY_HOST AUTO_DOMAIN
        done

        # 面板路径仍跳过全量和 Xray 域名页；sing-box 自定义 TLS 仍需确认域名。
        btDomain=panel.example.com
        unset AUTO_REALITY_DOMAIN
        local tlsReads=0
        readLastInstallationConfig() { return 0; }
        readInstallTLSDomain() { tlsReads=$((tlsReads + 1)); return 1; }
        for install in xrayCoreInstall singBoxInstall customXrayInstall; do
            regressionExpectStatus 17 "${install}" 21 </dev/null
            [[ "${tlsReads}" == 0 && "${PADM_INSTALL_RESET_HISTORY}" == parent-value ]]
        done
        events=
        regressionExpectStatus 1 customSingBoxInstall 3 </dev/null
        [[ "${tlsReads}" == 1 && -z "${events}" && "${PADM_INSTALL_RESET_HISTORY}" == parent-value ]]
    )

    (
        # 自动重装确认复用后无需重复传域名；重新填写或首次缺域名仍在事务前失败。
        local core events= inputFd nextInput configPath=/regression/installed/ btDomain=
        local currentHost= currentPort= customPort= domain= port= lastInstallationConfig=
        local singBoxTrojanPort= currentClients= currentUUID= selectCustomInstallType=,28,
        local AUTO_INSTALL=true AUTO_DOMAIN= AUTO_PORT= AUTO_UUID= AUTO_USER= AUTO_REUSE_LAST=
        local AUTO_INSTALL_TYPE=custom AUTO_PROTOCOLS=28 AUTO_CORE= AUTO_REALITY_DOMAIN=
        showLastInstallationConfig() { currentHost=old.example.com; currentPort=9443; singBoxTrojanPort=9443; }
        coreTemplateCollectInitialClients() { :; }
        coreSwitchConfigTransaction() {
            [[ "${domain}" == "${AUTO_DOMAIN:-old.example.com}" ]] || return 1
            if [[ "$1" == xray ]]; then
                [[ "${AUTO_PORT}" == 9443 ]] || return 1
            else
                [[ "${PADM_INSTALL_SINGBOX_PORTS[28]}" == 9443 ]] || return 1
            fi
            events+="$1"$'\n'
        }
        for core in xray sing-box; do
            AUTO_CORE=${core} AUTO_REUSE_LAST= AUTO_DOMAIN= events=
            autoInstallValidateRequiredInputs
            exec {inputFd}< <(printf 'next-parent-action\n')
            runCoreInstall "${core}" true <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${nextInput}" == next-parent-action && "${events}" == "${core}"$'\n' && -z "${AUTO_DOMAIN}" ]]
            AUTO_DOMAIN=new.example.com
            runCoreInstall "${core}" true </dev/null
            [[ "${domain}" == new.example.com ]]
            AUTO_DOMAIN= AUTO_REUSE_LAST=no events=
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 runCoreInstall "${core}" true <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${nextInput}" == next-parent-action && -z "${events}" && "${domain}" == new.example.com ]]
        done
        configPath= currentHost= currentPort= singBoxTrojanPort= domain=
        regressionExpectStatus 1 runCoreInstall xray true </dev/null
        [[ -z "${events}${domain}" ]]
    )

    (
        # 取消或失败后的 TLS 域名不能覆盖下一次 Reality 安装的已存入口。
        local core failure inputFd nextInput currentHost= currentPath= currentClients= currentUUID=
        local domain= lastInstallationConfig= btDomain= configPath=/regression/installed/
        local selectCustomInstallType= AUTO_INSTALL= AUTO_DOMAIN= AUTO_ENTRY_HOST=
        local entryFile="${TMP_DIR}/install-retry-entry" transactions=0 clientStatus=0 transactionStatus=0
        printf 'saved-entry.example.com\n' >"${entryFile}"
        realityEntryHostFile() { printf '%s\n' "${entryFile}"; }
        realityStrictDomainModeEnabled() { return 1; }
        showLastInstallationConfig() { currentHost=; currentPath=; }
        coreTemplateCollectInitialClients() { return "${clientStatus}"; }
        prepareXrayInstallInputs() { :; }
        prepareSingBoxInstallInputs() { :; }
        coreSwitchConfigTransaction() { transactions=$((transactions + 1)); return "${transactionStatus}"; }
        for core in xray sing-box; do
            for failure in inputs transaction; do
                domain= clientStatus=0 transactionStatus=0 transactions=0
                selectCustomInstallType=,1,28,
                [[ "${failure}" != inputs ]] || clientStatus=1
                [[ "${failure}" != transaction ]] || transactionStatus=17
                exec {inputFd}< <(printf '\ncancelled.example.com\nnext-parent-action\n')
                regressionExpectStatus "$([[ "${failure}" == inputs ]] && printf 1 || printf 17)" \
                    runCoreInstall "${core}" true <&"${inputFd}"
                read -r -u "${inputFd}" nextInput
                exec {inputFd}<&-
                [[ -z "${domain}" && "${nextInput}" == next-parent-action ]] || {
                    printf '安装域名失败恢复断言失败: %s/%s, domain=%s\n' "${core}" "${failure}" "${domain}" >&2
                    return 1
                }
                selectCustomInstallType=,1, clientStatus=0 transactionStatus=0
                runCoreInstall "${core}" true <<<""
                [[ "${realityEntryHost}" == saved-entry.example.com ]] || return 1
            done
            domain=parent.example.com selectCustomInstallType=,28, clientStatus=1
            regressionExpectStatus 1 runCoreInstall "${core}" true < <(printf '\nfailed.example.com\n')
            [[ "${domain}" == parent.example.com ]] || return 1
            clientStatus=0
            runCoreInstall "${core}" true < <(printf '\nsuccess.example.com\n')
            [[ "${domain}" == success.example.com ]] || return 1
        done
    )

    (
        # 历史用户缺字段在事务前拒绝，已有订阅用户名和协议后缀仍可复用。
        local core field nameField failure events= errors= oldClients= currentClients= currentUUID=
        local savedUuid=11111111-1111-4111-8111-111111111111
        local configPath=/regression/installed/ btDomain= currentPath= lastInstallationConfig= selectCustomInstallType=
        local AUTO_INSTALL=true AUTO_REUSE_LAST= AUTO_UUID= AUTO_USER= PADM_INSTALL_CLIENTS_PREPARED=parent-value
        showLastInstallationConfig() { currentClients=${oldClients}; currentUUID=${savedUuid}; }
        collectEntryProfile() { :; }
        readInstallTLSDomain() { domain=tls.example.com; }
        prepareXrayInstallInputs() { events+=$'ports\n'; }
        prepareSingBoxInstallInputs() { events+=$'ports\n'; }
        installTools() { events+=$'tools\n'; }
        errorCard() { errors+="$*"$'\n'; }
        padmRunPortAllowTransaction() { "$@"; }
        coreSwitchConfigTransaction() {
            [[ "${PADM_INSTALL_CLIENTS_PREPARED}" == true ]] || return 1
            events+=$'transaction\n'
            shift
            "$@"
        }
        for core in xray sing-box; do
            field=id nameField=email
            [[ "${core}" != sing-box ]] || { field=uuid; nameField=name; }
            for failure in name credential tuic-password; do
                selectCustomInstallType=,1,
                printf -v oldClients '[{"%s":"%s"}]' "${field}" "${savedUuid}"
                if [[ "${failure}" == credential ]]; then
                    selectCustomInstallType=,28,
                    oldClients='[{"password":"","name":"alice"}]'
                elif [[ "${failure}" == tuic-password ]]; then
                    [[ "${core}" == sing-box ]] || continue
                    selectCustomInstallType=,31,
                    oldClients='[{"uuid":"11111111-1111-4111-8111-111111111111","password":"","name":"alice"}]'
                fi
                events= errors=
                regressionExpectStatus 1 runCoreInstall "${core}" installTools </dev/null
                [[ -z "${events}" && "${errors}" == *"--reuse-last no"* ]]
                [[ "${currentClients}" == "${oldClients}" && "${currentUUID}" == "${savedUuid}" &&
                    "${PADM_INSTALL_CLIENTS_PREPARED}" == parent-value ]]
            done
            selectCustomInstallType=,1, events= errors=
            printf -v oldClients '[{"%s":"%s","%s":"sub_reserved-VLESS_WS"}]' "${field}" "${savedUuid}" "${nameField}"
            runCoreInstall "${core}" installTools </dev/null
            [[ "${events}" == $'ports\ntransaction\ntools\n' && -z "${errors}" ]]
            [[ "${currentClients}" == "${oldClients}" && "${currentUUID}" == "${savedUuid}" &&
                "${PADM_INSTALL_CLIENTS_PREPARED}" == parent-value ]]
            if [[ "${core}" == sing-box ]]; then
                selectCustomInstallType=,31, events= errors=
                runCoreInstall "${core}" installTools </dev/null
                [[ "${events}" == $'ports\ntransaction\ntools\n' && -z "${errors}" ]]
            fi
        done
    )

    (
        # 显式初始用户必须匹配同一历史用户，不能静默忽略或覆盖已有多用户。
        local core selection inputFd nextInput result= events= errors=
        local configPath=/regression/installed/ btDomain= currentUUID= currentClients= lastInstallationConfig=
        local AUTO_INSTALL=true AUTO_UUID= AUTO_USER= AUTO_REUSE_LAST= AUTO_REALITY_DOMAIN=
        local alice=11111111-1111-4111-8111-111111111111 bob=22222222-2222-4222-8222-222222222222
        local oldClients='[{"id":"11111111-1111-4111-8111-111111111111","email":"alice-VLESS_WS"},{"uuid":"22222222-2222-4222-8222-222222222222","name":"bob-singbox_tuic"}]'
        local selectCustomInstallType=,1,
        errorCard() { errors+="$*"$'\n'; }
        showLastInstallationConfig() { currentClients=${oldClients}; currentUUID=${alice}; }
        collectEntryProfile() { return 0; }
        readInstallTLSDomain() { return 0; }
        prepareXrayInstallInputs() { return 0; }
        prepareSingBoxInstallInputs() { return 0; }
        coreSwitchConfigTransaction() { events+=$'transaction\n'; }
        for core in xray sing-box; do
            for selection in ,1, ,28,; do
                selectCustomInstallType=${selection}
                AUTO_REUSE_LAST=
                for result in both uuid user crossed wrong-uuid wrong-user; do
                    AUTO_UUID=${alice} AUTO_USER=alice events= errors=
                    case "${result}" in
                    uuid) AUTO_USER= ;;
                    user) AUTO_UUID=; AUTO_USER=bob ;;
                    crossed) AUTO_USER=bob ;;
                    wrong-uuid) AUTO_UUID=33333333-3333-4333-8333-333333333333 ;;
                    wrong-user) AUTO_USER=unknown ;;
                    esac
                    exec {inputFd}< <(printf 'next-parent-action\n')
                    case "${result}" in
                    both | uuid | user)
                        runCoreInstall "${core}" true <&"${inputFd}"
                        [[ "${events}" == $'transaction\n' && -z "${errors}" ]]
                        ;;
                    *)
                        regressionExpectStatus 1 runCoreInstall "${core}" true <&"${inputFd}"
                        [[ -z "${events}" && "${errors}" == *"--reuse-last no"* ]]
                        ;;
                    esac
                    read -r -u "${inputFd}" nextInput
                    exec {inputFd}<&-
                    [[ "${nextInput}" == next-parent-action && "${currentClients}" == "${oldClients}" ]]
                done
            done
        done
        (
            # 预检、显式匹配与模板采用同一目标核心字段，不能被另一套别名遮蔽。
            local savedClients currentClients currentUUID= AUTO_UUID AUTO_USER lastInstallationConfig=true
            local selectCustomInstallType=,1,
            savedClients=$(jq -nc --arg id "${alice}" --arg uuid "${bob}" \
                '[{id:$id,email:"xray-user",uuid:$uuid,name:"singbox-user"}]')
            for core in xray sing-box; do
                currentClients=${savedClients}
                AUTO_UUID=${alice} AUTO_USER=xray-user
                [[ "${core}" != sing-box ]] || { AUTO_UUID=${bob}; AUTO_USER=singbox-user; }
                coreTemplateCollectInitialClients "${core}" false true </dev/null
                [[ "${currentClients}" == "${savedClients}" ]]
                AUTO_UUID=${bob} AUTO_USER=singbox-user
                [[ "${core}" != sing-box ]] || { AUTO_UUID=${alice}; AUTO_USER=xray-user; }
                regressionExpectStatus 1 coreTemplateCollectInitialClients "${core}" false true </dev/null
                [[ "${currentClients}" == "${savedClients}" ]]
            done
            AUTO_UUID= AUTO_USER=
            currentClients=$(jq -nc --arg uuid "${bob}" '[{id:"not-a-uuid",email:"xray-user",uuid:$uuid,name:"singbox-user"}]')
            coreTemplateCollectInitialClients sing-box false true </dev/null
            regressionExpectStatus 1 coreTemplateCollectInitialClients xray false true </dev/null
            currentClients=$(jq -nc --arg id "${alice}" '[{id:$id,email:"xray-user",uuid:"not-a-uuid",name:"singbox-user"}]')
            coreTemplateCollectInitialClients xray false true </dev/null
            regressionExpectStatus 1 coreTemplateCollectInitialClients sing-box false true </dev/null
        )
        # 密码型用户也按 password/username 核对，复用不生成新用户。
        currentClients='[{"password":"stored-secret","username":"alice-singbox_hysteria2"}]'
        AUTO_UUID=stored-secret AUTO_USER=alice lastInstallationConfig=true
        coreTemplateCollectInitialClients sing-box true </dev/null
        [[ "${currentClients}" == '[{"password":"stored-secret","username":"alice-singbox_hysteria2"}]' ]]
        AUTO_UUID=${bob} AUTO_USER=new-user AUTO_REUSE_LAST=no
        readLastInstallationConfig </dev/null
        coreTemplateCollectInitialClients xray </dev/null
        jq -e --arg uuid "${bob}" 'length == 1 and .[0].id == $uuid and .[0].email == "new-user"' <<<"${currentClients}" >/dev/null
    )

    (
        # 自动与交互共用凭据规则，普通密码跨两阶段采集保持原值。
        local core selection installType inputFd nextInput currentClients= currentUUID= lastInstallationConfig=
        local selectCustomInstallType= AUTO_UUID= AUTO_USER= add=
        local secret='ordinary password+test'
        for core in xray sing-box; do
            for selection in 3 4 5 25 28 29 30 '3，4，5，28，30'; do
                [[ -z "$(protocolCoreUnsupportedReason "${core}" "${selection}" 2>/dev/null || true)" ]] || continue
                for installType in '' custom any 任意组合 2; do
                    parseInstallArgs --core "${core}" --protocols "${selection}" --uuid "${secret}" --user password-user
                    AUTO_INSTALL_TYPE=${installType}
                    autoInstallValidateRequiredInputs
                    exec {inputFd}< <(printf 'next-parent-action\n')
                    selectCoreInstallProtocols "${core}" <&"${inputFd}"
                    currentClients= currentUUID=
                    coreTemplateCollectInitialClients "${core}" false true <&"${inputFd}"
                    [[ "${AUTO_UUID}" == "${secret}" && "${AUTO_USER}" == password-user && -z "${currentClients}" ]]
                    coreTemplateCollectInitialClients "${core}" false <&"${inputFd}"
                    jq -e --arg secret "${secret}" 'length == 1 and (.[0].id // .[0].uuid) == $secret' <<<"${currentClients}" >/dev/null
                    read -r -u "${inputFd}" nextInput
                    exec {inputFd}<&-
                    [[ "${nextInput}" == next-parent-action ]]
                done
            done
        done
        # 中英文逗号混选仍校验 UUID；传统和固定 Reality 不采用传入的密码协议。
        for selection in '' 1 2 21 22 23 24 26 27 31 '3,31' '3，31' '28，1'; do
            parseInstallArgs --protocols "${selection}" --uuid "${secret}"
            regressionExpectStatus 1 autoInstallValidateRequiredInputs
            selectCustomInstallType=${selection}
            currentClients= currentUUID=
            regressionExpectStatus 1 coreTemplateCollectInitialClients sing-box false true </dev/null
            [[ -z "${currentClients}${currentUUID}" && "${AUTO_UUID}" == "${secret}" ]]
        done
        for installType in install full traditional 1 reality reality-only no-domain-reality 3; do
            parseInstallArgs --install-type "${installType}" --protocols 28 --uuid "${secret}"
            regressionExpectStatus 1 autoInstallValidateRequiredInputs
        done
        AUTO_UUID=11111111-1111-4111-8111-111111111111
        autoInstallValidateRequiredInputs
    )

    (
        # 账号在六个入口的事务前确认；取消不动服务，模板阶段不再读取同一份输入。
        local install input inputFd nextInput events= currentUUID= currentClients= lastInstallationConfig=
        local configPath= btDomain= PADM_INSTALL_CLIENTS_PREPARED=parent-value
        local -a installs=(installXrayReality installSingBoxReality customXrayInstall customSingBoxInstall xrayCoreInstall singBoxInstall)
        unset AUTO_INSTALL AUTO_UUID AUTO_USER AUTO_REALITY_DOMAIN
        readLastInstallationConfig() { currentUUID=; currentClients=; lastInstallationConfig=; }
        configureRealityDomainMode() { :; }
        collectEntryProfile() { :; }
        readInstallTLSDomain() { :; }
        readInstallTLSPort() { :; }
        prepareXrayInstallInputs() { :; }
        prepareSingBoxInstallInputs() { :; }
        nginxRunning() { events+=$'nginx\n'; return 1; }
        coreSwitchConfigTransaction() {
            [[ "${PADM_INSTALL_CLIENTS_PREPARED}" == true ]]
            events+=$'transaction\n'
            shift
            "$@"
        }
        padmRunPortAllowTransaction() { "$@"; }
        collectTLSProfile() { tlsCertDomain=tls.example.com; }
        writeGeneratedJsonFile() { events+=$'write\n'; return 1; }
        addXrayOutbound() { events+=$'write\n'; return 1; }
        readSingBoxPortResult() { events+=$'write\n'; return 1; }
        installTools() {
            unset -f jq
            events+=$'tools\n'
            selectCustomInstallType=,27,
            if [[ "${install}" == *SingBox* || "${install}" == singBox* ]]; then
                initSingBoxConfigApply custom 1
            else
                initXrayConfigApply custom 1
            fi
        }
        for install in "${installs[@]}"; do
            jq() { return 127; }
            for input in "" $'11111111-1111-4111-8111-111111111111\n' $'11111111-1111-4111-8111-111111111111\ninvalid/name\n'; do
                events=
                regressionExpectStatus 1 "${install}" 28 < <(printf '%s' "${input}")
                [[ -z "${events}${currentClients}" && "${PADM_INSTALL_CLIENTS_PREPARED}" == parent-value ]]
            done
            events=
            exec {inputFd}< <(printf '11111111-1111-4111-8111-111111111111\nalice\nnext-parent-action\n')
            regressionExpectStatus 1 "${install}" 28 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action && "${events}" == $'transaction\ntools\nwrite\n' ]]
            [[ "${PADM_INSTALL_CLIENTS_PREPARED}" == parent-value ]]
            [[ -z "${AUTO_UUID:-}${AUTO_USER:-}" ]]
            jq -e '.[0] | (.id // .uuid) == "11111111-1111-4111-8111-111111111111" and (.email // .name) == "alice"' <<<"${currentClients}" >/dev/null
            exec {inputFd}<&-
        done
    )

    (
        # 公共 TLS 端口先确认；取消或非法自动参数不能备份、下载或改动服务。
        local install input inputFd nextInput events= port= btDomain= domain=
        local currentHost= currentPort= customPort= lastInstallationConfig=
        local AUTO_PORT= AUTO_DOMAIN=tls.example.com
        readLastInstallationConfig() { lastInstallationConfig=; }
        coreTemplateCollectInitialClients() { :; }
        configureRealityDomainMode() { :; }
        protocolSelectionShowRiskNotes() { :; }
        nginxRunning() { return 1; }
        coreSwitchConfigTransaction() { events+=$'backup\n'; shift; "$@"; }
        padmRunPortAllowTransaction() { "$@"; }
        installTools() { events+=$'tools\n'; }
        installTLS() { events+=$'tls\n'; return 1; }
        installSingBox() { events+=$'download\n'; return 1; }
        prepareXrayInstallInputs() { readInstallTLSPort || return 1; AUTO_PORT=${port}; }
        prepareSingBoxInstallInputs() { :; }
        handleNginx() { events+="nginx:$1"$'\n'; }
        handleXray() { events+="xray:$1"$'\n'; }
        allowPort() { events+="allow:$1"$'\n'; }
        checkDNSIP() { :; }
        removeNginxDefaultConf() { :; }
        checkPortOpen() { :; }
        for install in customXrayInstall xrayCoreInstall; do
            btDomain= selectCoreType=1
            for input in "" $'1+2\n'; do
                events=
                regressionExpectStatus 1 "${install}" 28 < <(printf '%s' "${input}")
                [[ -z "${events}${AUTO_PORT}" ]]
            done
            AUTO_PORT=1+2
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 "${install}" 28 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action && -z "${events}" && "${AUTO_PORT}" == 1+2 ]]
            exec {inputFd}<&-
            AUTO_PORT=
            events=
            exec {inputFd}< <(printf '1+2\n8443\nnext-parent-action\n')
            regressionExpectStatus 1 "${install}" 28 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action && "${port}" == 8443 && -z "${AUTO_PORT}" ]]
            [[ "${events}" == $'backup\ntools\nallow:8443\n'* ]]
            exec {inputFd}<&-
        done
        # sing-box 全量只使用各协议端口，面板分支不再采集或开放无监听的公共端口。
        btDomain=panel.example.com selectCoreType=2 events= port=previous
        prepareSingBoxInstallInputs() { events+=$'inputs\n'; }
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 singBoxInstall <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action && "${port}" == previous && -z "${AUTO_PORT}" ]]
        [[ "${events}" == $'inputs\nbackup\ntools\nxray:stop\nnginx:stop\ndownload\n' ]]
        exec {inputFd}<&-
    )

    (
        local events= expected input inputFd nextInput
        local currentHost= currentPort= customPort= domain= port=
        local lastInstallationConfig= btDomain= xrayVLESSRealityPort= selectCoreType=1
        progressCard() { :; }
        handleNginx() { events+="nginx:$1"$'\n'; }
        allowPort() { events+="allow:$1"$'\n'; }
        checkDNSIP() { events+="dns:$1"$'\n'; }
        removeNginxDefaultConf() { events+=$'clean\n'; }
        checkPortOpen() { events+="check:$1:$2"$'\n'; }

        # 取消、截断和非法输入不能停服务或继续检测，也不能吃掉上级菜单输入。
        for input in "" tls.example.com; do
            regressionExpectStatus 1 initTLSNginxConfig 1 < <(printf '%s' "${input}")
            [[ -z "${events}" ]]
        done
        exec {inputFd}< <(printf '\nnext-parent-action\n')
        regressionExpectStatus 1 initTLSNginxConfig 1 <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action && -z "${events}" ]]
        exec {inputFd}<&-
        regressionExpectStatus 1 initTLSNginxConfig 1 < <(printf 'tls.example.com\n')
        [[ -z "${events}" ]]
        regressionExpectStatus 1 initTLSNginxConfig 1 < <(printf 'tls.example.com\n8443')
        [[ -z "${events}" ]]
        AUTO_DOMAIN=invalid/domain
        regressionExpectStatus 1 initTLSNginxConfig 1 </dev/null
        AUTO_DOMAIN=tls.example.com
        AUTO_PORT=1+2
        regressionExpectStatus 1 initTLSNginxConfig 1 </dev/null
        [[ -z "${events}" ]]
        unset AUTO_DOMAIN AUTO_PORT
        exec {inputFd}< <(printf 'invalid/domain\ntls.example.com\n1+2\n8443\nnext-parent-action\n')
        initTLSNginxConfig 1 <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${domain}" == tls.example.com && "${port}" == 8443 && "${nextInput}" == next-parent-action ]]
        [[ "${events}" == $'allow:8443\ndns:tls.example.com\nclean\ncheck:8443:tls.example.com\n' ]]
        exec {inputFd}<&-
        events=
        regressionExpectStatus 1 initTLSNginxConfig 1 < <(printf 'invalid/domain\n')
        [[ -z "${domain}" && -z "${events}" ]]
        regressionExpectStatus 1 initTLSNginxConfig 1 < <(printf 'tls.example.com\n1+2\n')
        [[ -z "${port}" && -z "${events}" ]]

        # 不再先问是否复用，再分别问域名和端口是否复用。
        currentHost=old.example.com
        currentPort=443
        exec {inputFd}< <(printf '\n\nnext-parent-action\n')
        initTLSNginxConfig 1 <&"${inputFd}"
        [[ "${domain}" == old.example.com && "${port}" == 443 && "${events}" == $'allow:443\n' ]]
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action ]]
        exec {inputFd}<&-
        events=
        exec {inputFd}< <(printf 'invalid/domain\n\n1+2\n\nnext-parent-action\n')
        initTLSNginxConfig 1 <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${domain}" == old.example.com && "${port}" == 443 &&
            "${nextInput}" == next-parent-action && "${events}" == $'allow:443\n' ]]
        exec {inputFd}<&-
        events=
        currentHost=invalid/domain
        AUTO_INSTALL=false
        AUTO_DOMAIN=
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 initTLSNginxConfig 1 <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action && -z "${domain}" && -z "${events}" ]]
        exec {inputFd}<&-
        unset AUTO_INSTALL AUTO_DOMAIN
        currentHost=old.example.com
        lastInstallationConfig=true
        initTLSNginxConfig 1 </dev/null
        [[ "${domain}" == old.example.com && "${port}" == 443 && "${events}" == $'allow:443\n' ]]
        events=
        currentPort=1+2
        regressionExpectStatus 1 initTLSNginxConfig 1 </dev/null
        [[ -z "${events}" ]]
        currentPort=443

        (
            # 坏历史字段原地修正，不清空用户，也不能在取消或纠错期间改服务。
            local currentHost=invalid/domain currentPort=1+2 domain= port= events=
            local currentClients='[{"id":"11111111-1111-4111-8111-111111111111","email":"alice"}]'
            local beforeClients=${currentClients}
            exec {inputFd}< <(printf 'still/invalid\nfixed.example.com\n1+2\n8443\nnext-parent-action\n')
            initTLSNginxConfig 1 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action && "${currentClients}" == "${beforeClients}" ]]
            [[ "${domain}" == fixed.example.com && "${port}" == 8443 ]]
            [[ "${events}" == $'allow:8443\ndns:fixed.example.com\nclean\ncheck:8443:fixed.example.com\n' ]]
            exec {inputFd}<&-
            events=
            exec {inputFd}< <(printf '\nnext-parent-action\n')
            regressionExpectStatus 1 initTLSNginxConfig 1 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action && -z "${events}" && "${currentClients}" == "${beforeClients}" ]]
            exec {inputFd}<&-
            regressionExpectStatus 1 initTLSNginxConfig 1 < <(printf 'fixed.example.com\n')
            [[ -z "${events}" && "${currentClients}" == "${beforeClients}" ]]
            AUTO_DOMAIN=invalid/domain AUTO_PORT=1+2
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 initTLSNginxConfig 1 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action && -z "${events}" ]]
            exec {inputFd}<&-
        )

        # 显式参数覆盖历史值；仅改域名也重新验证，不提前停 Nginx 等待证书输入。
        AUTO_DOMAIN=new.example.com
        AUTO_PORT=8443
        initTLSNginxConfig 1 </dev/null
        expected=$'allow:8443\ndns:new.example.com\nclean\ncheck:8443:new.example.com\n'
        [[ "${domain}" == new.example.com && "${port}" == 8443 && "${events}" == "${expected}" ]]
        events=
        unset AUTO_PORT
        initTLSNginxConfig 1 </dev/null
        expected=$'allow:443\ndns:new.example.com\nclean\ncheck:443:new.example.com\n'
        [[ "${port}" == 443 && "${events}" == "${expected}" ]]
        events=
        checkPortOpen() { events+="check:$1:$2"$'\n'; return 1; }
        regressionExpectStatus 1 initTLSNginxConfig 1 </dev/null
        [[ "${events}" == "${expected}" ]]
        unset AUTO_DOMAIN

        events=
        currentHost=
        currentPort=
        domain=panel.example.com
        btDomain=panel.example.com
        lastInstallationConfig=
        customPortFunction <<<""
        validPortNumber "${port}"
        [[ "${port}" -ge 10000 && "${port}" -le 30000 && "${events}" == "allow:${port}"$'\n' ]]
        events=
        btDomain=
        currentHost=${domain}
        customPort=8443
        lastInstallationConfig=true
        customPortFunction </dev/null
        [[ "${port}" == 8443 && "${events}" == $'allow:8443\n' ]]
        (
            # 同参重装也补开防火墙；失败必须回传，但不重做 DNS 和服务操作。
            events=
            allowPort() { events+="allow:$1"$'\n'; return 1; }
            regressionExpectStatus 1 customPortFunction </dev/null
            [[ "${events}" == $'allow:8443\n' ]]
        )
    )

    (
        # 四个 TLS 安装入口先确认域名；取消或参数错误不能创建备份或开始依赖安装。
        local apply events= currentHost= currentPort= customPort= btDomain= domain=
        local lastInstallationConfig= selectCoreType= selectCustomInstallType=,28, inputFd nextInput
        unset AUTO_INSTALL AUTO_DOMAIN AUTO_PORT
        readLastInstallationConfig() { :; }
        coreTemplateCollectInitialClients() { :; }
        prepareXrayInstallInputs() { readInstallTLSPort || return 1; AUTO_PORT=${port}; }
        prepareSingBoxInstallInputs() { :; }
        configureRealityDomainMode() { :; }
        protocolSelectionShowRiskNotes() { :; }
        installTools() { events+="tools:${domain}"$'\n'; }
        installTLS() { events+=$'tls\n'; return 1; }
        coreSwitchConfigTransaction() { events+=$'backup\n'; shift; "$@"; }
        padmRunPortAllowTransaction() { "$@"; }
        nginxRunning() { return 1; }
        handleNginx() { events+="nginx:$1"$'\n'; }
        allowPort() { events+="allow:$1"$'\n'; }
        checkDNSIP() { :; }
        removeNginxDefaultConf() { :; }
        checkPortOpen() { :; }
        for apply in customXrayInstall customSingBoxInstall xrayCoreInstall singBoxInstall; do
            events=
            selectCoreType=2
            [[ "${apply}" != *Xray* && "${apply}" != xray* ]] || selectCoreType=1
            regressionExpectStatus 1 "${apply}" 28 </dev/null
            [[ -z "${events}" && -z "${domain}" ]]
            AUTO_DOMAIN=invalid/domain
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 "${apply}" 28 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action && -z "${events}" && -z "${domain}" ]]
            exec {inputFd}<&-
            unset AUTO_DOMAIN
            if [[ "${selectCoreType}" == 1 ]]; then
                exec {inputFd}< <(printf 'invalid/domain\ntls.example.com\n443\nnext-parent-action\n')
            else
                exec {inputFd}< <(printf 'invalid/domain\ntls.example.com\nnext-parent-action\n')
            fi
            regressionExpectStatus 1 "${apply}" 28 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ -z "${domain}" && "${nextInput}" == next-parent-action ]]
            [[ "${events}" == $'backup\ntools:tls.example.com\n'* && "${events}" == *$'tls\n' && "${events}" != *nginx:stop* ]]
            exec {inputFd}<&-
        done
    )

    (
        local installCalls=0
        readLastInstallationConfig() { :; }
        readInstallTLSDomain() { domain=tls.example.com; }
        collectEntryProfile() { :; }
        configureRealityDomainMode() { :; }
        protocolSelectionShowRiskNotes() { :; }
        installTools() { installCalls=$((installCalls + 1)); return 1; }
        installXray() { printf 'unexpected-install\n'; }
        installSingBox() { printf 'unexpected-install\n'; }
        initTLSNginxConfig() { printf 'unexpected-install\n'; }
        customPortFunction() { printf 'unexpected-install\n'; }
        coreInstallServiceAction() { printf 'unexpected-install\n'; }
        for apply in installXrayRealityApply installSingBoxRealityApply customXrayInstallApply customSingBoxInstallApply xrayCoreInstallApply singBoxInstallApply; do
            output=$(
                installCalls=0
                selectCustomInstallType=,1,
                regressionExpectStatus 1 "${apply}" 1 || exit 1
                printf 'install-calls:%s\n' "${installCalls}"
            )
            grep -qxF 'install-calls:1' <<<"${output}"
            ! grep -qF 'unexpected-install' <<<"${output}" || exit 1
        done
    )

    (
        local serviceCalls=0 allowCalls=0
        local btDomain=panel.example.com domain=panel.example.com
        local currentHost= currentPort= customPort= lastInstallationConfig= xrayVLESSRealityPort=
        readLastInstallationConfig() { :; }
        configureRealityDomainMode() { :; }
        protocolSelectionShowRiskNotes() { :; }
        installTools() { :; }
        handleXray() { serviceCalls=$((serviceCalls + 1)); }
        allowPort() { allowCalls=$((allowCalls + 1)); }
        for apply in customXrayInstallApply xrayCoreInstallApply; do
            selectCustomInstallType=,21,
            unset AUTO_PORT
            regressionExpectStatus 1 "${apply}" 21 </dev/null
            AUTO_PORT=1+2
            regressionExpectStatus 1 "${apply}" 21 </dev/null
            [[ "${serviceCalls}" == 0 && "${allowCalls}" == 0 ]]
        done
    )

    (
        local networkReads=0 invalidKey
        lastInstallationConfig=true
        hysteria2BandwidthMode=brutal
        hysteria2ClientDownloadSpeed=240
        hysteria2ClientUploadSpeed=90
        hysteria2ObfsType=salamander
        hysteria2ObfsPassword=stored-secret
        hysteria2Masquerade=https://masquerade.example.com
        getSingBoxCurrentVersion() { printf '1.14.0'; }
        autoRead() { networkReads=$((networkReads + 1)); return 1; }
        initHysteria2Network </dev/null
        [[ "${networkReads}" == "0" && "${hysteria2ClientDownloadSpeed}" == "240" && "${hysteria2ClientUploadSpeed}" == "90" ]]
        [[ "${hysteria2ObfsPassword}" == stored-secret && "${hysteria2Masquerade}" == https://masquerade.example.com ]]
        hysteria2ClientDownloadSpeed=invalid
        regressionExpectStatus 1 initHysteria2Network
        hysteria2BandwidthMode=bbr
        hysteria2ClientDownloadSpeed=
        hysteria2ClientUploadSpeed=
        initHysteria2Network
        getSingBoxCurrentVersion() { printf '1.10.0'; }
        regressionExpectStatus 1 initHysteria2Network
        getSingBoxCurrentVersion() { printf '1.14.0'; }

        # 复用其他协议时新增 Hysteria2，仍需采集新协议参数。
        hysteria2BandwidthMode=
        hysteria2ObfsType=
        hysteria2ObfsPassword=
        hysteria2Masquerade=
        autoRead() {
            networkReads=$((networkReads + 1))
            case "$1" in
            hysteria_bandwidth_mode) printf -v "$3" '%s' 2 ;;
            *) printf -v "$3" '%s' "" ;;
            esac
        }
        initHysteria2Network
        [[ "${networkReads}" == "3" && "${hysteria2BandwidthMode}" == bbr ]]

        hysteria2BandwidthMode=
        autoRead() { return 1; }
        regressionExpectStatus 1 initHysteria2Network </dev/null
        AUTO_INSTALL=true
        autoRead() {
            if [[ "$1" == "${invalidKey}" ]]; then
                printf -v "$3" '%s' invalid
            elif [[ "$1" == hysteria_bandwidth_mode ]]; then
                printf -v "$3" '%s' 1
            else
                printf -v "$3" '%s' 100
            fi
        }
        for invalidKey in hysteria_bandwidth_mode hysteria_download_speed hysteria_upload_speed; do
            hysteria2BandwidthMode=
            regressionExpectStatus 1 initHysteria2Network
        done
    )

    (
        # 重装编辑回车保留原值；非法字段原地纠正，不重新填写已确认的带宽和密码。
        local inputFd nextInput errors=0
        unset AUTO_INSTALL
        lastInstallationConfig=
        hysteria2BandwidthMode=brutal
        hysteria2ClientDownloadSpeed=240
        hysteria2ClientUploadSpeed=90
        hysteria2ObfsType=salamander
        hysteria2ObfsPassword=stored-secret
        hysteria2Masquerade=https://masquerade.example.com
        getSingBoxCurrentVersion() { printf '1.14.0'; }
        errorCard() { errors=$((errors + 1)); }
        exec {inputFd}< <(printf '\ninvalid\n\n\ninvalid\n\n\ninvalid\n\nnext-parent-action\n')
        initHysteria2Network <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${errors}" == 2 ]]
        [[ "${hysteria2BandwidthMode}" == brutal && "${hysteria2ClientDownloadSpeed}" == 240 && "${hysteria2ClientUploadSpeed}" == 90 ]]
        [[ "${hysteria2ObfsType}" == salamander && "${hysteria2ObfsPassword}" == stored-secret && "${hysteria2Masquerade}" == https://masquerade.example.com ]]
        exec {inputFd}< <(printf '2\noff\noff\nnext-parent-action\n')
        initHysteria2Network <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${hysteria2BandwidthMode}" == bbr &&
            -z "${hysteria2ClientDownloadSpeed}${hysteria2ClientUploadSpeed}${hysteria2ObfsType}${hysteria2ObfsPassword}${hysteria2Masquerade}" ]]
        hysteria2Masquerade=https://masquerade.example.com
        regressionExpectStatus 1 initHysteria2Network < <(printf '\n\ninvalid')
        [[ "${hysteria2Masquerade}" == https://masquerade.example.com ]]

        AUTO_INSTALL=true
        local invalidKey
        autoRead() {
            case "$1" in
            hysteria_bandwidth_mode) printf -v "$3" '%s' 2 ;;
            "${invalidKey}") printf -v "$3" '%s' invalid ;;
            *) printf -v "$3" '%s' "" ;;
            esac
        }
        for invalidKey in hysteria_obfs_type hysteria_masquerade; do
            hysteria2ObfsType=
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 initHysteria2Network <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${nextInput}" == next-parent-action ]]
        done
    )

    (
        # 一个选择同时完成算法保留或修改；错误编号不再静默降为 cubic。
        local inputFd nextInput errors=0 algorithm
        unset AUTO_INSTALL
        lastInstallationConfig=
        errorCard() { errors=$((errors + 1)); }
        for algorithm in cubic bbr new_reno; do
            tuicAlgorithm=${algorithm}
            exec {inputFd}< <(printf '\nnext-parent-action\n')
            initTuicProtocol <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${tuicAlgorithm}" == "${algorithm}" && "${nextInput}" == next-parent-action ]]
            regressionExpectStatus 1 initTuicProtocol < <(printf '2')
            [[ "${tuicAlgorithm}" == "${algorithm}" ]]
            lastInstallationConfig=true
            initTuicProtocol </dev/null
            [[ "${tuicAlgorithm}" == "${algorithm}" ]]
            lastInstallationConfig=
        done
        exec {inputFd}< <(printf '9\n2\nnext-parent-action\n')
        initTuicProtocol <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${tuicAlgorithm}" == bbr && "${nextInput}" == next-parent-action && "${errors}" == 1 ]]
        tuicAlgorithm=invalid
        lastInstallationConfig=true
        initTuicProtocol <<<"3"
        [[ "${tuicAlgorithm}" == new_reno && "${errors}" == 2 ]]
        AUTO_INSTALL=true
        tuicAlgorithm=invalid
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 initTuicProtocol <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${tuicAlgorithm}" == invalid ]]
    )

    (
        local sourceKind hysteriaJson= AUTO_INSTALL= lastInstallationConfig=
        local PADM_INSTALL_CLIENTS_PREPARED=true PADM_INSTALL_HY2_INPUTS_PREPARED=false
        local selectCustomInstallType=,3, hysteria2BandwidthMode=brutal
        local hysteria2ClientDownloadSpeed=0100 hysteria2ClientUploadSpeed=0050
        local hysteria2ObfsType= hysteria2ObfsPassword= hysteria2Masquerade=
        local currentUUID=11111111-1111-4111-8111-111111111111
        local currentClients='[{"uuid":"11111111-1111-4111-8111-111111111111","name":"regression"}]'
        local -a result=()
        collectTLSProfile() { tlsCertDomain=tls.example.com; }
        readSingBoxProtocolPort() { local -n ports=$1; ports=(443); }
        getSingBoxCurrentVersion() { printf '1.14.2'; }
        setSniffRouting() { :; }
        writeGeneratedJsonFile() { hysteriaJson=$(cat); }
        # 原始模板字节必须是十进制；jq 数值比较会掩盖非标准 JSON 前导零。
        for sourceKind in interactive history prepared; do
            lastInstallationConfig= PADM_INSTALL_HY2_INPUTS_PREPARED=false
            hysteria2ClientDownloadSpeed=0100 hysteria2ClientUploadSpeed=0050
            [[ "${sourceKind}" != history ]] || lastInstallationConfig=true
            [[ "${sourceKind}" != prepared ]] || PADM_INSTALL_HY2_INPUTS_PREPARED=true
            initSingBoxConfigApply custom 1 true <<< $'1\n0100\n0050\noff\noff' >/dev/null || return 1
            if ! grep -Eq '"up_mbps":[[:space:]]*100,' <<<"${hysteriaJson}" ||
                ! grep -Eq '"down_mbps":[[:space:]]*50,' <<<"${hysteriaJson}"; then
                printf 'Hysteria2 模板带宽未规范化: %s\n%s\n' "${sourceKind}" "${hysteriaJson}" >&2
                return 1
            fi
        done
    ) || return 1

    (
        # 多协议共享监听准备，各端口仍检测；失败与重试不能沿用准备标记。
        local domain=tls.example.com currentPath=path currentClients='[{"uuid":"11111111-1111-4111-8111-111111111111","name":"alice"}]'
        local PADM_INSTALL_CLIENTS_PREPARED=true singBoxTemplateTLSListenerPrepared=parent
        local selectCustomInstallType=,27,21,22,23, failure= events= checks= writes=0
        local protocolId result=() singBoxConfigPath= nginxConfigPath="${TMP_DIR}/install-tls-listener/"
        mkdir -p "${nginxConfigPath}"
        collectTLSProfile() { tlsCertDomain=${domain}; }
        readSingBoxProtocolPort() {
            protocolId=$2
            events+="port:${protocolId} "
            [[ "${failure}" != port ]] || return 1
            result=("$((15000 + protocolId))")
        }
        checkDNSIP() { events+="dns "; [[ "${failure}" != dns ]]; }
        removeNginxDefaultConf() { events+="nginx "; [[ "${failure}" != nginx ]]; }
        runCoreServiceActionAllowFailure() {
            [[ "$1" == handleSingBox && "$2" == stop ]] || return 0
            events+="stop "
            [[ "${failure}" != stop ]]
        }
        checkPortOpen() { checks+="$1 "; [[ "${failure}" != probe ]]; }
        randomPathFunction() { :; }
        singBoxNginxConfig() { :; }
        bootStartup() { :; }
        setSniffRouting() { :; }
        writeGeneratedJsonFile() { jq -e . >/dev/null || return 1; writes=$((writes + 1)); }

        initSingBoxConfigApply custom 1 true >/dev/null
        [[ "${events}" == "port:27 dns nginx stop port:21 port:22 port:23 " &&
            "${checks}" == "15027 15021 15022 15023 " && "${writes}" == 4 &&
            "${singBoxTemplateTLSListenerPrepared}" == parent ]]
        for failure in port dns nginx stop probe; do
            events= checks= writes=0
            regressionExpectStatus 1 initSingBoxConfigApply custom 1 true >/dev/null
            [[ "${writes}" == 0 && "${singBoxTemplateTLSListenerPrepared}" == parent ]]
            case "${failure}" in
            port) [[ "${events}" == "port:27 " ]] ;;
            dns) [[ "${events}" == "port:27 dns " ]] ;;
            nginx) [[ "${events}" == "port:27 dns nginx " ]] ;;
            *) [[ "${events}" == "port:27 dns nginx stop " ]] ;;
            esac
            failure= events= checks= writes=0
            initSingBoxConfigApply custom 1 true >/dev/null
            [[ "${events}" == "port:27 dns nginx stop port:21 port:22 port:23 " && "${writes}" == 4 ]]
        done
        selectCustomInstallType=,28, events= checks= writes=0
        initSingBoxConfigApply custom 1 true >/dev/null
        [[ "${events}" == "port:28 " && -z "${checks}" && "${writes}" == 1 ]]
    )

    (
        local tuicJson=
        lastInstallationConfig=true
        currentUUID=11111111-1111-4111-8111-111111111111
        currentClients='[{"uuid":"11111111-1111-4111-8111-111111111111","name":"regression"}]'
        selectCustomInstallType=",31,"
        singBoxTuicPort=
        tuicAlgorithm=bbr
        tuicAuthTimeout=8s
        tuicHeartbeat=20s
        tuicZeroRttHandshake=true
        collectTLSProfile() { tlsCertDomain=tls.example.com; }
        readSingBoxPortResult() { local -n ports=$1; ports=(443); }
        setSniffRouting() { return 0; }
        autoRead() { return 1; }
        writeGeneratedJsonFile() { tuicJson=$(cat); }
        initSingBoxConfigApply custom 1 true >/dev/null
        jq -e '.inbounds[0] | .congestion_control == "bbr" and .auth_timeout == "8s" and .heartbeat == "20s" and .zero_rtt_handshake == true' <<<"${tuicJson}" >/dev/null
        tuicAuthTimeout=
        tuicHeartbeat=
        tuicZeroRttHandshake=
        initSingBoxConfigApply custom 1 true >/dev/null
        jq -e '.inbounds[0] | .auth_timeout == "3s" and .heartbeat == "10s" and .zero_rtt_handshake == false' <<<"${tuicJson}" >/dev/null
    )

    (
        # 安装目标优先于旧核心；切换 Xray 不写 sing-box 密钥，选择也不泄漏到父菜单。
        local core targetType input inputFd nextInput calls="${TMP_DIR}/install-target-key-calls"
        local selectCoreType=parent-choice coreInstallType= targetCore=
        local currentRealityPrivateKey= currentRealityPublicKey= realityPrivateKey= realityPublicKey=
        local lastInstallationConfig= keyFile="${TMP_DIR}/install-target-reality-key"
        unset AUTO_INSTALL
        prepareCoreInstallInputs() {
            [[ "$1" == "${targetCore}" && "${selectCoreType}" == "${targetType}" &&
                "${coreInstallType}" != "${targetType}" ]]
        }
        coreSwitchConfigTransaction() { shift; "$@"; }
        padmRunPortAllowTransaction() { "$@"; }
        coreXrayBinaryPath() { printf xrayKeyTool; }
        coreSingBoxBinaryPath() { printf singBoxKeyTool; }
        realityKeyFile() { printf '%s\n' "${keyFile}"; }
        xrayKeyTool() {
            [[ "$*" == "x25519 -i manual-seed" ]] || return 1
            printf 'xray\n' >>"${calls}"
            printf 'PrivateKey: xray-private\nPassword (PublicKey): xray-public\n'
        }
        singBoxKeyTool() {
            [[ "$*" == "generate reality-keypair" ]] || return 1
            printf 'sing-box\n' >>"${calls}"
            printf 'PrivateKey: singbox-private\nPublicKey: singbox-public\n'
        }
        for core in xray sing-box; do
            targetCore=${core}
            targetType=1
            coreInstallType=2
            [[ "${core}" != sing-box ]] || { targetType=2; coreInstallType=1; }
            printf 'old-public\n' >"${keyFile}"
            : >"${calls}"
            realityPrivateKey=
            realityPublicKey=
            exec {inputFd}< <(printf 'manual-seed\nnext-parent-action\n')
            runCoreInstall "${core}" initRealityKey <&"${inputFd}"
            [[ "${selectCoreType}" == parent-choice && "${coreInstallType}" != "${targetType}" && "$(<"${calls}")" == "${core}" ]]
            if [[ "${core}" == xray ]]; then
                [[ "${realityPrivateKey}" == xray-private && "${realityPublicKey}" == xray-public && "$(<"${keyFile}")" == old-public ]]
            else
                read -r -u "${inputFd}" nextInput
                [[ "${nextInput}" == manual-seed && "$(<"${keyFile}")" == publicKey:singbox-public ]]
            fi
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${nextInput}" == next-parent-action ]]
        done
        selectCoreType=
        coreInstallType=2
        realityPrivateKey=
        realityPublicKey=
        : >"${calls}"
        initRealityKey </dev/null
        [[ "$(<"${calls}")" == sing-box && "$(<"${keyFile}")" == publicKey:singbox-public ]]

        # 管理入口直接调用模板，也必须忽略父菜单残留的选择。
        local template PADM_INSTALL_CLIENTS_PREPARED=false
        local selectCustomInstallType=,1,
        currentClients=
        collectTLSProfile() { :; }
        coreTemplateCollectInitialClients() {
            [[ "${selectCoreType}" == "${targetType}" ]] || return 1
            initRealityKey || return 1
            return 1
        }
        for template in initXrayConfigApply initSingBoxConfigApply; do
            selectCoreType=2
            targetType=1
            [[ "${template}" != initSingBoxConfigApply ]] || { selectCoreType=1; targetType=2; }
            local parentType=${selectCoreType}
            realityPrivateKey=
            realityPublicKey=
            : >"${calls}"
            regressionExpectStatus 1 "${template}" custom 1 true <<<"manual-seed"
            [[ "${selectCoreType}" == "${parentType}" && -s "${calls}" ]]
        done

        # EOF 或无换行的输入都不能生成密钥、写文件或保留截断的私钥。
        selectCoreType=1
        coreInstallType=2
        realityPrivateKey=
        realityPublicKey=
        : >"${calls}"
        for input in "" manual-seed; do
            regressionExpectStatus 1 initRealityKey < <(printf '%s' "${input}")
            [[ -z "${realityPrivateKey}${realityPublicKey}" && ! -s "${calls}" ]]
        done
        currentRealityPrivateKey=stored-private
        currentRealityPublicKey=stored-public
        regressionExpectStatus 1 initRealityKey </dev/null
        [[ -z "${realityPrivateKey}${realityPublicKey}" && ! -s "${calls}" ]]
    )

    (
        # 多协议仅在本次完整安装内复用成功检测；上下文变化或失败必须重验。
        local AUTO_REALITY_TARGET=first.example.com AUTO_REALITY_SERVER_NAME=first.example.com
        local AUTO_DOMAIN= AUTO_ENTRY_HOST= AUTO_REALITY_DOMAIN= AUTO_INSTALL=
        local realityTargetHost= realityTargetPort= realitySNI= realityEntryHost=entry.example.com
        local realityOnlyWithDomain= domain= currentHost= coreInstallType=1 selectCustomInstallType=,1,2,26,
        local validations=0 dnsChecks=0 targetStatus=0 dnsStatus=0 core
        unset PADM_INSTALL_REALITY_PROFILE_CACHE
        prepareCoreInstallInputs() { :; }
        coreSwitchConfigTransaction() { shift; "$@"; }
        padmRunPortAllowTransaction() { "$@"; }
        validateRealityTargetSelection() { validations=$((validations + 1)); return "${targetStatus}"; }
        checkDNSIP() { dnsChecks=$((dnsChecks + 1)); return "${dnsStatus}"; }
        printRealityTargetProfile() { :; }
        repeatedRealityProfiles() {
            initRealityProfile || return 1
            initRealityProfile || return 1
            initRealityProfile || return 1
        }
        for core in xray sing-box; do
            runCoreInstall "${core}" repeatedRealityProfiles </dev/null
        done
        [[ "${validations}" == 2 && -z "${PADM_INSTALL_REALITY_PROFILE_CACHE+x}" ]]
        repeatedRealityProfiles </dev/null
        [[ "${validations}" == 5 ]]

        changingRealityProfiles() {
            repeatedRealityProfiles || return 1
            [[ "${validations}" == 6 ]] || return 1
            AUTO_REALITY_TARGET=changed.example.com
            repeatedRealityProfiles || return 1
            [[ "${validations}" == 7 ]] || return 1
            AUTO_REALITY_SERVER_NAME=sni.example.com
            repeatedRealityProfiles || return 1
            [[ "${validations}" == 8 ]] || return 1
            realityEntryHost=changed-entry.example.com
            realityOnlyWithDomain=true
            repeatedRealityProfiles || return 1
            [[ "${validations}" == 9 && "${dnsChecks}" == 1 ]] || return 1
            domain=changed-domain.example.com
            coreInstallType=2
            repeatedRealityProfiles || return 1
            [[ "${validations}" == 10 && "${dnsChecks}" == 2 ]] || return 1

            AUTO_REALITY_TARGET=retry.example.com
            targetStatus=1
            regressionExpectStatus 1 initRealityProfile || return 1
            [[ -z "${PADM_INSTALL_REALITY_PROFILE_CACHE}" ]] || return 1
            targetStatus=0 dnsStatus=1
            regressionExpectStatus 1 initRealityProfile || return 1
            [[ -z "${PADM_INSTALL_REALITY_PROFILE_CACHE}" ]] || return 1
            dnsStatus=0
            repeatedRealityProfiles || return 1
            [[ "${validations}" == 13 && "${dnsChecks}" == 4 ]]
        }
        PADM_INSTALL_REALITY_PROFILE_CACHE=parent-value
        runCoreInstall xray changingRealityProfiles </dev/null
        [[ "${PADM_INSTALL_REALITY_PROFILE_CACHE}" == parent-value ]]
    )

    (
        # 失败重试重新读取 DNS 选择，凭据和通配符状态不能跨安装传播。
        local dnsAPIStatus=y dnsAPIType=cloudflare cfAPIToken=old-token cfZoneID=old-zone
        local aliKey=old-key aliSecret=old-secret sslIPv6=--listen-v6
        local AUTO_INSTALL=true AUTO_DNS_API=n AUTO_DNS_API_TYPE= AUTO_DNS_API_WILDCARD=n
        local AUTO_CLOUDFLARE_API_TOKEN=new-token AUTO_CLOUDFLARE_ZONE_ID=new-zone
        local events= core
        prepareCoreInstallInputs() { :; }
        coreSwitchConfigTransaction() { shift; "$@"; }
        padmRunPortAllowTransaction() { "$@"; }
        installWithDNSInputs() {
            [[ -z "${dnsAPIStatus+x}${dnsAPIType+x}${cfAPIToken+x}${cfZoneID+x}${aliKey+x}${aliSecret+x}${sslIPv6+x}" ]] || return 1
            [[ -n "${dnsAPIStatus+x}" ]] || switchDNSAPI || return 1
            events+="${dnsAPIStatus}:${dnsAPIType}:${cfAPIToken:-}:${cfZoneID:-}"$'\n'
            return 7
        }
        for core in xray sing-box; do
            regressionExpectStatus 7 runCoreInstall "${core}" installWithDNSInputs </dev/null
            AUTO_DNS_API=y
            regressionExpectStatus 7 runCoreInstall "${core}" installWithDNSInputs </dev/null
            AUTO_DNS_API=n
        done
        [[ "${events}" == $'n:::\nn:cloudflare:new-token:new-zone\nn:::\nn:cloudflare:new-token:new-zone\n' ]]
        [[ "${dnsAPIStatus}" == y && "${dnsAPIType}" == cloudflare && "${cfAPIToken}" == old-token &&
            "${cfZoneID}" == old-zone && "${aliKey}" == old-key && "${aliSecret}" == old-secret && "${sslIPv6}" == --listen-v6 ]]
    )

    (
        # 完整安装与独立调用都保留已有网页，不消耗后续菜单输入。
        local nginxStaticPath="${TMP_DIR}/install-existing-static" lastInstallationConfig= AUTO_INSTALL=
        local readCalls=0 installs=0 inputFd nextInput core
        mkdir -p "${nginxStaticPath}"
        printf 'existing\n' >"${nginxStaticPath}/index.html"
        prepareCoreInstallInputs() { :; }
        coreSwitchConfigTransaction() { shift; "$@"; }
        padmRunPortAllowTransaction() { "$@"; }
        autoRead() {
            readCalls=$((readCalls + 1))
            return 1
        }
        installNginxStaticTemplate() { installs=$((installs + 1)); }
        exec {inputFd}< <(printf 'next-parent-action\n')
        for core in xray sing-box; do
            runCoreInstall "${core}" nginxBlog <&"${inputFd}"
            [[ "${readCalls}" == 0 && "${installs}" == 0 ]]
        done
        nginxBlog <&"${inputFd}"
        [[ "${readCalls}" == 0 && "${installs}" == 0 ]]
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action ]]
        exec {inputFd}<&-
    )

    (
        # 协议已删除时，重新读取不能留下本轮会话中的旧参数。
        singBoxConfigPath="${TMP_DIR}/install-without-tuic/"
        mkdir -p "${singBoxConfigPath}"
        tuicAlgorithm=bbr
        tuicAuthTimeout=8s
        tuicHeartbeat=20s
        tuicZeroRttHandshake=true
        readSingBoxConfig
        [[ -z "${tuicAlgorithm}${tuicAuthTimeout}${tuicHeartbeat}${tuicZeroRttHandshake}" ]]
    )

    (
        # 无 jq 的完整安装先纠正两种端口冲突，取消无副作用，模板消费时不重复输入。
        local selectCustomInstallType=,3,28,31,4, currentClients= currentUUID= btDomain=
        local AUTO_UUID=11111111-1111-4111-8111-111111111111 AUTO_USER=alice AUTO_PORT= AUTO_INSTALL=
        local lastInstallationConfig= hysteria2BandwidthMode=brutal hysteria2ClientDownloadSpeed=100 hysteria2ClientUploadSpeed=50
        local hysteria2ObfsType= hysteria2ObfsPassword= hysteria2Masquerade= tuicAlgorithm=cubic
        local PADM_INSTALL_HY2_INPUTS_PREPARED=parent PADM_INSTALL_TUIC_INPUTS_PREPARED=parent
        local -A PADM_INSTALL_SINGBOX_PORTS=([4]=parent)
        local events= allowLog= featureChecks=0 inputFd nextInput
        local -a ports=()
        jq() { return 127; }
        readLastInstallationConfig() { lastInstallationConfig=; }
        readInstallTLSDomain() { domain=tls.example.com; }
        resolveRealityInstallCoexistPort() { return 1; }
        allowPort() { allowLog+="${2:-tcp}:$1"$'\n'; }
        allowPortTcpAndUdp() { allowLog+="tcp+udp:$1"$'\n'; }
        hysteria2RequireSingBoxField() { featureChecks=$((featureChecks + 1)); }
        coreSwitchConfigTransaction() { events+=$'transaction\n'; shift; "$@"; }
        padmRunPortAllowTransaction() { "$@"; }
        consumePreparedSingBoxInputs() {
            local -A singBoxInstallListeners=()
            [[ -z "${lastInstallationConfig}" && "${hysteria2BandwidthMode}" == bbr && "${tuicAlgorithm}" == bbr ]] || return 1
            [[ "${PADM_INSTALL_SINGBOX_PORTS[3]}" == 15000 && "${PADM_INSTALL_SINGBOX_PORTS[28]}" == 15000 &&
                "${PADM_INSTALL_SINGBOX_PORTS[31]}" == 15001 && "${PADM_INSTALL_SINGBOX_PORTS[4]}" == 15002 ]] || return 1
            [[ "${featureChecks}" == 0 && -z "${allowLog}" ]] || return 1
            readSingBoxProtocolPort ports 3 "" || return 1
            initHysteria2Network || return 1
            readSingBoxProtocolPort ports 28 "" || return 1
            readSingBoxProtocolPort ports 31 "" || return 1
            initTuicProtocol || return 1
            readSingBoxProtocolPort ports 4 "" || return 1
            [[ "${featureChecks}" == 2 &&
                "${allowLog}" == $'udp:15000\ntcp:15000\nudp:15001\ntcp:15002\n' ]]
        }
        exec {inputFd}< <(printf '15000\n2\noff\noff\n15000\n15000\n15001\n2\n15000\n15002\nnext-parent-action\n')
        runCoreInstall sing-box consumePreparedSingBoxInputs <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${events}" == $'transaction\n' ]]
        [[ "${PADM_INSTALL_SINGBOX_PORTS[4]}" == parent && "${PADM_INSTALL_HY2_INPUTS_PREPARED}" == parent &&
            "${PADM_INSTALL_TUIC_INPUTS_PREPARED}" == parent && "${hysteria2BandwidthMode}" == brutal && "${tuicAlgorithm}" == cubic ]]
        events= allowLog= featureChecks=0 currentClients= currentUUID=
        regressionExpectStatus 1 runCoreInstall sing-box consumePreparedSingBoxInputs < <(printf '15000\n2\noff\noff\n15000')
        [[ -z "${events}${allowLog}" && "${featureChecks}" == 0 && "${PADM_INSTALL_SINGBOX_PORTS[4]}" == parent ]]
    )

    (
        # 共存内部端口先于历史端口；多选不能用公共 --port 误拒绝，模板只消费采集结果。
        local selectCustomInstallType=,1,28, AUTO_INSTALL=true AUTO_PORT=8443 lastInstallationConfig=true
        local checks=0 allowLog= inputFd nextInput
        local -A PADM_INSTALL_SINGBOX_PORTS=() singBoxInstallListeners=()
        local -a ports=()
        realityStreamSplitEnabled() { return 0; }
        realityStreamInternalPortForProtocol() { [[ "$1" != vision ]] || printf '15443'; }
        realityStreamPublicPortForProtocol() { printf '443'; }
        checkPort() { checks=$((checks + 1)); }
        allowPort() { allowLog+="tcp:$1"$'\n'; }
        exec {inputFd}< <(printf 'next-parent-action\n')
        readSingBoxProtocolPort ports 1 9443 true <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${ports[-1]}" == 15443 && "${checks}" == 0 && -z "${allowLog}" &&
            "${nextInput}" == next-parent-action && "${AUTO_PORT}" == 8443 ]]
        PADM_INSTALL_SINGBOX_PORTS[1]=${ports[-1]}
        singBoxInstallListeners=()
        readSingBoxProtocolPort ports 1 9443 </dev/null
        [[ "${ports[-1]}" == 15443 && "${checks}" == 1 && "${allowLog}" == $'tcp:15443\n' && "${AUTO_PORT}" == 8443 ]]
        selectCustomInstallType=,1, AUTO_PORT=443 checks=0 allowLog= singBoxInstallListeners=()
        readSingBoxProtocolPort ports 1 9443 true </dev/null
        [[ "${ports[-1]}" == 15443 && "${checks}" == 0 && -z "${allowLog}" && "${AUTO_PORT}" == 443 ]]
        AUTO_PORT=8443 singBoxInstallListeners=()
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 readSingBoxProtocolPort ports 1 9443 true <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && -z "${allowLog}" && "${checks}" == 0 && "${AUTO_PORT}" == 8443 ]]
    )

    (
        # 双监听和 HTTPUpgrade 固定后端也要参与本次端口检查。
        local selectCustomInstallType=,5,30, AUTO_PORT= AUTO_INSTALL= lastInstallationConfig= inputFd nextInput
        local -A singBoxInstallListeners=() PADM_INSTALL_SINGBOX_PORTS=()
        local -a ports=()
        resolveRealityInstallCoexistPort() { return 1; }
        allowPort() { return 1; }
        allowPortTcpAndUdp() { return 1; }
        exec {inputFd}< <(printf '08443\n8443\n15001\nnext-parent-action\n')
        readSingBoxProtocolPort ports 5 "" true <&"${inputFd}"
        readSingBoxProtocolPort ports 30 "" true <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${ports[-1]}" == 15001 &&
            "${singBoxInstallListeners[tcp:8443]}" == 5 && "${singBoxInstallListeners[udp:8443]}" == 5 &&
            "${singBoxInstallListeners[tcp:15001]}" == 30 && "${singBoxInstallListeners[udp:15001]}" == 30 ]]
        singBoxInstallListeners=([tcp:31306]=httpupgrade)
        selectCustomInstallType=,23,28,
        exec {inputFd}< <(printf '31306\n15002\nnext-parent-action\n')
        readSingBoxProtocolPort ports 28 "" true <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${ports[-1]}" == 15002 ]]
        lastInstallationConfig=true
        exec {inputFd}< <(printf '15003\nnext-parent-action\n')
        readSingBoxProtocolPort ports 28 31306 true <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${ports[-1]}" == 15003 ]]
        AUTO_INSTALL=true
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 readSingBoxProtocolPort ports 28 31306 true <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${singBoxInstallListeners[tcp:31306]}" == httpupgrade ]]
    )

    (
        local core targetCore passwordMode nextInput inputFd result selectCustomInstallType=,1,
        local oldClients='[{"id":"11111111-1111-4111-8111-111111111111","email":"old-user"}]'
        local testUuid=22222222-2222-4222-8222-222222222222
        local generationLog="${TMP_DIR}/install-initial-client-generation.log"
        generateRandomUuidValue() { printf 'generated\n' >>"${generationLog}"; printf '%s' "${testUuid}"; }
        for core in xray sing-box password; do
            targetCore=${core}
            passwordMode=false
            if [[ "${core}" == password ]]; then
                targetCore=sing-box
                passwordMode=true
            fi
            currentClients=${oldClients}
            currentUUID=11111111-1111-4111-8111-111111111111
            lastInstallationConfig=true
            coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" </dev/null
            [[ "${currentClients}" == "${oldClients}" ]]
            lastInstallationConfig=
            exec {inputFd}< <(printf 'maybe\n\nnext-parent-action\n')
            coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${currentClients}" == "${oldClients}" && "${nextInput}" == next-parent-action ]]
            exec {inputFd}<&-

            # 原地纠正当前字段；用户名纠错不能重读已经确认的 UUID。
            if [[ "${passwordMode}" == true ]]; then
                exec {inputFd}< <(printf 'n\narbitrary-secret\ninvalid/name\nsub_reserved\nalice\nnext-parent-action\n')
            else
                exec {inputFd}< <(printf 'n\nnot-a-uuid\n%s\ninvalid/name\nsub_reserved\nalice\nnext-parent-action\n' "${testUuid}")
            fi
            coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action ]]
            if [[ "${core}" == xray ]]; then
                jq -e --arg uuid "${testUuid}" '.[0].id == $uuid and .[0].email == "alice"' <<<"${currentClients}" >/dev/null
            elif [[ "${passwordMode}" == true ]]; then
                jq -e '.[0].password == "arbitrary-secret" and .[0].name == "alice"' <<<"${currentClients}" >/dev/null
            else
                jq -e --arg uuid "${testUuid}" '.[0].uuid == $uuid and .[0].name == "alice"' <<<"${currentClients}" >/dev/null
            fi
            exec {inputFd}<&-

            currentClients=${oldClients}
            regressionExpectStatus 1 coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" </dev/null
            [[ "${currentClients}" == "${oldClients}" ]]
            regressionExpectStatus 1 coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" < <(printf 'n\n%s\ninvalid/name\n' "${testUuid}")
            [[ "${currentClients}" == "${oldClients}" ]]
            if [[ "${passwordMode}" != true ]]; then
                regressionExpectStatus 1 coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" < <(printf 'n\nnot-a-uuid\n')
                [[ "${currentClients}" == "${oldClients}" ]]
            fi

            currentClients='[]'
            currentUUID=
            : >"${generationLog}"
            regressionExpectStatus 1 coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" </dev/null
            regressionExpectStatus 1 coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" < <(printf '%s' "${testUuid}")
            regressionExpectStatus 1 coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" <<<"${testUuid}"
            regressionExpectStatus 1 coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" < <(printf '%s\nalice' "${testUuid}")
            [[ "${currentClients}" == '[]' && ! -s "${generationLog}" ]]

            coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" < <(printf '\n\n')
            [[ "$(grep -c '^generated$' "${generationLog}")" == 1 ]]
            if [[ "${core}" == xray ]]; then
                jq -e --arg uuid "${testUuid}" '.[0].id == $uuid and .[0].email == "padm-22222222-VLESS_TCP/TLS_Vision"' <<<"${currentClients}" >/dev/null
            elif [[ "${passwordMode}" == true ]]; then
                jq -e --arg uuid "${testUuid}" '.[0].password == $uuid and .[0].name == "padm-22222222-singbox_hysteria2"' <<<"${currentClients}" >/dev/null
            else
                jq -e --arg uuid "${testUuid}" '.[0].uuid == $uuid and .[0].name == "padm-22222222-VLESS_TCP/TLS_Vision"' <<<"${currentClients}" >/dev/null
            fi
            currentClients='[]'
            AUTO_INSTALL=true
            : >"${generationLog}"
            coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" </dev/null
            [[ "$(grep -c '^generated$' "${generationLog}")" == 1 ]]
            result=${currentClients}
            currentUUID=${testUuid}
            : >"${generationLog}"
            coreTemplateCollectInitialClients "${targetCore}" "${passwordMode}" </dev/null
            [[ "${currentClients}" == "${result}" && ! -s "${generationLog}" ]]
            unset AUTO_INSTALL
        done

        currentClients='[{"password":"stored-secret","name":"old-user"}]'
        currentUUID=
        lastInstallationConfig=true
        : >"${generationLog}"
        coreTemplateCollectInitialClients sing-box true </dev/null
        jq -e '.[0].password == "stored-secret" and .[0].name == "old-user"' <<<"${currentClients}" >/dev/null
        [[ ! -s "${generationLog}" ]]
        # 两核重装复用密码型用户，不依赖不存在的 UUID 字段。
        selectCustomInstallType=,28,
        currentClients='[{"password":"alice-secret","name":"alice"},{"password":"bob-secret","name":"bob"}]'
        result=${currentClients}
        for core in xray sing-box; do
            coreTemplateCollectInitialClients "${core}" </dev/null
            [[ "${currentClients}" == "${result}" && ! -s "${generationLog}" ]]
        done
        selectCustomInstallType=,1,
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 coreTemplateCollectInitialClients sing-box <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action && "${currentClients}" == "${result}" && ! -s "${generationLog}" ]]
        exec {inputFd}<&-
        # 首个 UUID 不能掩盖其余用户的不兼容凭据。
        currentUUID=11111111-1111-4111-8111-111111111111
        currentClients='[{"id":"11111111-1111-4111-8111-111111111111","email":"alice"},{"password":"bob-secret","name":"bob"}]'
        result=${currentClients}
        regressionExpectStatus 1 coreTemplateCollectInitialClients xray </dev/null
        [[ "${currentClients}" == "${result}" && ! -s "${generationLog}" ]]
        currentUUID=
        currentClients='[{"password":"11111111-1111-4111-8111-111111111111","name":"alice"},{"password":"22222222-2222-4222-8222-222222222222","name":"bob"}]'
        result=${currentClients}
        coreTemplateCollectInitialClients sing-box </dev/null
        [[ "${currentClients}" == "${result}" && ! -s "${generationLog}" ]]
        lastInstallationConfig=
        currentClients='[]'
        coreTemplateCollectInitialClients sing-box true < <(printf 'arbitrary-secret\nalice\n')
        jq -e '.[0].password == "arbitrary-secret" and .[0].name == "alice"' <<<"${currentClients}" >/dev/null
        currentClients='[]'
        AUTO_UUID=${testUuid}
        AUTO_USER=alice
        coreTemplateCollectInitialClients xray </dev/null
        jq -e --arg uuid "${testUuid}" '.[0].id == $uuid and .[0].email == "alice"' <<<"${currentClients}" >/dev/null
        result=${currentClients}
        AUTO_USER=sub_reserved
        regressionExpectStatus 1 coreTemplateCollectInitialClients xray <<<"n"
        [[ "${currentClients}" == "${result}" ]]
        AUTO_UUID=invalid
        AUTO_USER=alice
        exec {inputFd}< <(printf 'n\n%s\nnext-parent-action\n' "${testUuid}")
        regressionExpectStatus 1 coreTemplateCollectInitialClients xray <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == "${testUuid}" && "${currentClients}" == "${result}" ]]
        exec {inputFd}<&-
        AUTO_UUID=${testUuid}
        AUTO_USER=alice
        (
            jq() { return 1; }
            regressionExpectStatus 1 coreTemplateCollectInitialClients xray </dev/null
            [[ "${currentClients}" == "${result}" ]]
        )
        unset AUTO_UUID AUTO_USER
    )

    (
        # 密码型安装允许普通密码；含 UUID 协议的组合仍拒绝且不消费后续输入。
        local core selection protocolId inputFd nextInput AUTO_UUID= AUTO_USER= AUTO_INSTALL= currentUUID=
        local currentClients= lastInstallationConfig= selectCustomInstallType=
        local secret='ordinary password: with spaces' result
        local -a protocolIds=()
        for core in xray sing-box; do
            for selection in ,28, ,25,29, ,3, ,4,5, ,3,4,28,; do
                [[ "${core}" != xray || "${selection}" == ,28, || "${selection}" == ,25,29, ]] || continue
                [[ "${core}" != sing-box || "${selection}" != ,25,29, ]] || continue
                selectCustomInstallType=${selection}
                currentClients='[]'
                exec {inputFd}< <(printf '%s\nalice\nnext-parent-action\n' "${secret}")
                coreTemplateCollectInitialClients "${core}" <&"${inputFd}"
                read -r -u "${inputFd}" nextInput
                [[ "${nextInput}" == next-parent-action ]]
                exec {inputFd}<&-
                if [[ "${core}" == xray ]]; then
                    jq -e --arg password "${secret}" '.[0].id == $password and .[0].email == "alice"' <<<"${currentClients}" >/dev/null
                else
                    jq -e --arg password "${secret}" '.[0].uuid == $password and .[0].name == "alice"' <<<"${currentClients}" >/dev/null
                fi
                IFS=',' read -ra protocolIds <<<"${selection}"
                for protocolId in "${protocolIds[@]}"; do
                    [[ -n "${protocolId}" ]] || continue
                    if [[ "${core}" == xray ]]; then
                        result=$(initXrayClients "${protocolId}") || return 1
                    else
                        result=$(initSingBoxClients "${protocolId}") || return 1
                    fi
                    jq -e --arg password "${secret}" 'length == 1 and .[0].password == $password' <<<"${result}" >/dev/null
                done
            done
            for selection in '' ,1, ,28,1, ,3,31, ,4,23,; do
                selectCustomInstallType=${selection}
                currentClients='[]'
                AUTO_UUID=${secret}
                exec {inputFd}< <(printf 'next-parent-action\n')
                regressionExpectStatus 1 coreTemplateCollectInitialClients "${core}" <&"${inputFd}"
                read -r -u "${inputFd}" nextInput
                [[ "${currentClients}" == '[]' && "${nextInput}" == next-parent-action ]]
                exec {inputFd}<&-
                AUTO_UUID=
            done
        done
        selectCustomInstallType=,4,
        exec {inputFd}< <(printf '%s\n\nnext-parent-action\n' "${secret}")
        coreTemplateCollectInitialClients sing-box false true <&"${inputFd}"
        [[ "${AUTO_UUID}" == "${secret}" && -n "${AUTO_USER}" && -z "${currentClients}" ]]
        coreTemplateCollectInitialClients sing-box </dev/null
        jq -e --arg password "${secret}" '.[0].uuid == $password and .[0].name != ""' <<<"${currentClients}" >/dev/null
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action ]]
        exec {inputFd}<&-
    )

    (
        local apply writeCalls=0
        currentUUID=
        currentClients='[]'
        lastInstallationConfig=
        collectTLSProfile() { tlsCertDomain=tls.example.com; }
        writeGeneratedJsonFile() { writeCalls=$((writeCalls + 1)); return 1; }
        for apply in initXrayConfigApply initSingBoxConfigApply; do
            regressionExpectStatus 1 "${apply}" custom 1 true </dev/null
            regressionExpectStatus 1 "${apply}" custom 1 true <<<"11111111-1111-4111-8111-111111111111"
        done
        [[ "${writeCalls}" == 0 && "${currentClients}" == '[]' ]]
    )

    (
        # 子安装取消后仍可操作主面板；自动安装保留原失败码且不读后续输入。
        local nextInput inputFd followupCalls=0 installCalls=0 coreInstallType=
        unset AUTO_INSTALL AUTO_PROTOCOLS AUTO_INSTALL_TYPE
        mkdirTools() { :; }
        aliasInstall() { :; }
        checkWgetShowProgress() { :; }
        getScriptVersion() { :; }
        showInstallStatus() { :; }
        customXrayInstall() { selectCoreInstallProtocols xray; }
        manageSubscription() { followupCalls=$((followupCalls + 1)); }
        menu < <(printf '1\n5\n1\n0\n2\n0\n')
        [[ "${followupCalls}" == 1 ]]
        installMenu() { installCalls=$((installCalls + 1)); return 17; }
        for AUTO_INSTALL in true 1 false; do
            installCalls=0
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 17 menu <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${installCalls}" == 1 && "${nextInput}" == next-parent-action ]]
            exec {inputFd}<&-
        done
        unset AUTO_INSTALL
    )

    (
        local route= value= nextInput inputFd invalid flag core alias coreInstallType=
        customXrayInstall() { route=xray; }
        customSingBoxInstall() { route=sing-box; }
        xrayCoreInstall() { route=traditional-xray; }
        singBoxInstall() { route=traditional-sing-box; }
        for core in xray sing-box; do
            parseInstallArgs --core "${core}" --protocols 1
            autoInstallValidateRequiredInputs
            autoRead install_type "请选择:" value </dev/null
            [[ "${value}" == 5 ]]
            exec {inputFd}< <(printf 'next-parent-action\n')
            installMenu <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            [[ "${route}" == "${core}" && "${nextInput}" == next-parent-action ]]
            exec {inputFd}<&-
            for alias in install full traditional 1; do
                parseInstallArgs --core "${core}" --install-type "${alias}"
                [[ -z "${AUTO_PROTOCOLS}" ]]
                autoInstallValidateRequiredInputs
                [[ "$(autoValueForKey install_type)" == 6 ]]
                exec {inputFd}< <(printf 'next-parent-action\n')
                installMenu <&"${inputFd}"
                read -r -u "${inputFd}" nextInput
                [[ "${route}" == "traditional-${core}" && "${nextInput}" == next-parent-action ]]
                exec {inputFd}<&-
            done
        done
        for flag in --install-type --core; do
            for invalid in typo 4 6; do
                parseInstallArgs "${flag}" "${invalid}"
                regressionExpectStatus 1 autoInstallValidateRequiredInputs
            done
        done
    )

    (
        local result= outputFile nextInput inputFd transport expected
        local allowLog= selectCustomInstallType=",5,"
        unset AUTO_INSTALL AUTO_PORT
        statusCard() { :; }
        showAutoInstallSummary() { :; }
        errorCard() { :; }
        corePortInputErrorCard() { :; }
        checkPort() { :; }
        allowPort() { allowLog+="${2:-tcp}:${1}"$'\n'; }
        allowPortTcpAndUdp() { allowLog+="tcp+udp:${1}"$'\n'; }

        # 已确认复用时不再询问；未确认时回车保留、显式输入替换，EOF 不开放端口。
        outputFile="${TMP_DIR}/runtime-singbox-port-result"
        lastInstallationConfig=true
        initSingBoxPort 9443 true tcp singbox_custom_port </dev/null >"${outputFile}"
        result=$(<"${outputFile}")
        [[ "${result}" == "9443" && -z "${allowLog}" ]]
        exec {inputFd}< <(printf '1+2\n8443\nnext-parent-action\n')
        initSingBoxPort invalid true tcp singbox_custom_port <&"${inputFd}" >"${outputFile}"
        result=$(<"${outputFile}")
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${result}" == 8443 && "${nextInput}" == next-parent-action && "${allowLog}" == $'tcp:8443\n' ]]
        allowLog=
        regressionExpectStatus 1 initSingBoxPort invalid true tcp singbox_custom_port </dev/null
        [[ -z "${allowLog}" ]]
        AUTO_INSTALL=true
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 initSingBoxPort invalid true tcp singbox_custom_port <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && -z "${allowLog}" ]]
        unset AUTO_INSTALL
        lastInstallationConfig=
        exec {inputFd}< <(printf '\nnext-parent-action\n')
        initSingBoxPort 9443 true tcp singbox_custom_port <&"${inputFd}" >"${outputFile}"
        result=$(<"${outputFile}")
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${result}" == "9443" && "${nextInput}" == "next-parent-action" && -z "${allowLog}" ]]
        exec {inputFd}< <(printf '8443\nnext-parent-action\n')
        initSingBoxPort 9443 true tcp singbox_custom_port <&"${inputFd}" >"${outputFile}"
        result=$(<"${outputFile}")
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${result}" == "8443" && "${nextInput}" == next-parent-action && "${allowLog}" == $'tcp:8443\n' ]]
        allowLog=
        for result in 9443 ""; do
            regressionExpectStatus 1 initSingBoxPort "${result}" true tcp singbox_custom_port </dev/null
            regressionExpectStatus 1 initSingBoxPort "${result}" true tcp singbox_custom_port < <(printf '8443')
            [[ -z "${allowLog}" ]]
        done
        regressionExpectStatus 1 initSingBoxPort 9443 true tcp singbox_custom_port <<<"1+2"
        [[ -z "${allowLog}" ]]
        for result in "" 8443; do
            exec {inputFd}< <(printf '1+2\n%s\nnext-parent-action\n' "${result}")
            initSingBoxPort 9443 true tcp singbox_custom_port <&"${inputFd}" >"${outputFile}"
            expected=${result:-9443}
            result=$(<"${outputFile}")
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${result}" == "${expected}" && "${nextInput}" == next-parent-action ]]
            if [[ "${expected}" == 9443 ]]; then
                [[ -z "${allowLog}" ]]
            else
                [[ "${allowLog}" == $'tcp:8443\n' ]]
            fi
            allowLog=
        done
        initSingBoxPort "" true tcp singbox_custom_port <<<"" >"${outputFile}"
        result=$(<"${outputFile}")
        [[ "${result}" =~ ^[0-9]+$ && "${result}" -ge 10000 && "${result}" -le 60000 &&
            "${allowLog}" == "tcp:${result}"$'\n' ]]
        allowLog=

        # 单选自动参数覆盖历史端口；固定端口和 Reality 共存内部端口优先。
        AUTO_INSTALL=true
        AUTO_PORT=1+2
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 initSingBoxPort 9443 true tcp singbox_custom_port <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && -z "${allowLog}" ]]
        AUTO_PORT=8443
        lastInstallationConfig=true
        initSingBoxPort 9443 true tcp+udp singbox_custom_port </dev/null >"${outputFile}"
        result=$(<"${outputFile}")
        [[ "${result}" == "8443" && "${allowLog}" == $'tcp+udp:8443\n' ]]
        allowLog=
        initSingBoxPort 9443 false tcp singbox_custom_port </dev/null >"${outputFile}"
        result=$(<"${outputFile}")
        [[ "${result}" == "9443" && "${allowLog}" == $'tcp:9443\n' ]]
        allowLog=
        selectCustomInstallType=",1,"
        resolveRealityInstallCoexistPort() {
            printf -v "$1" '%s' 31300
            return 0
        }
        initSingBoxPort "" true tcp reality_subport 1 vision </dev/null >"${outputFile}"
        result=$(<"${outputFile}")
        [[ "${result}" == "31300" && "${allowLog}" == $'tcp:31300\n' ]]
        allowLog=

        # 多选安装不能把同一个 --port 反复套给新入口，且历史入口仍可直接复用。
        selectCustomInstallType=",3,5,"
        lastInstallationConfig=true
        initSingBoxPort 9443 true tcp+udp singbox_custom_port </dev/null >"${outputFile}"
        result=$(<"${outputFile}")
        [[ "${result}" == "9443" && -z "${allowLog}" ]]
        lastInstallationConfig=
        (
            local autoPortSeen= autoReads=0
            autoRead() {
                autoReads=$((autoReads + 1))
                autoPortSeen=${AUTO_PORT:-}
                printf -v "$3" '%s' 15555
            }
            initSingBoxPort "" true tcp+udp singbox_custom_port </dev/null >"${outputFile}"
            result=$(<"${outputFile}")
            [[ "${result}" == "15555" && -z "${autoPortSeen}" && "${autoReads}" == 1 &&
                "${AUTO_PORT}" == "8443" && "${allowLog}" == $'tcp+udp:15555\n' ]]
        )
        unset AUTO_INSTALL AUTO_PORT selectCustomInstallType

        # 三种传输类型分别只开放匹配的协议。
        for transport in tcp udp tcp+udp; do
            allowLog=
            case "${transport}" in
            tcp) expected='tcp:15556' ;;
            udp) expected='udp:15556' ;;
            tcp+udp) expected='tcp+udp:15556' ;;
            esac
            initSingBoxPort "" true "${transport}" singbox_custom_port <<<"15556" >"${outputFile}"
            result=$(<"${outputFile}")
            [[ "${result}" == "15556" && "${allowLog}" == "${expected}"$'\n' ]]
        done
    )

    (
        local -a applies=(initXrayRealityPort initXrayXHTTPort initXrayRealityGrpcPort)
        local -a portVars=(realityPort xHTTPort realityGrpcPort)
        local -a protocolIds=(1 2 26)
        local -a transports=(tcp tcp+udp tcp)
        local index apply portVar answer inputFd nextInput expected checkCalls=0 allowLog=
        local realityPort= xHTTPort= realityGrpcPort= selectCustomInstallType=
        local xrayVLESSRealityPort=9443 xrayVLESSRealityXHTTPort=9443 xrayVLESSRealityGRPCPort=9443
        local lastInstallationConfig=
        unset AUTO_INSTALL AUTO_PORT
        statusCard() { :; }
        errorCard() { :; }
        showAutoInstallSummary() { :; }
        resolveRealityInstallCoexistPort() { return 1; }
        checkPort() { checkCalls=$((checkCalls + 1)); }
        allowPort() { allowLog+="tcp:${1}"$'\n'; }
        allowPortTcpAndUdp() { allowLog+="tcp+udp:${1}"$'\n'; }

        # 三个入口原地纠错；EOF 或截断不能检查、开放端口。
        for index in "${!applies[@]}"; do
            apply=${applies[index]}
            portVar=${portVars[index]}
            selectCustomInstallType=",${protocolIds[index]},"
            for answer in "" 8443; do
                printf -v "${portVar}" '%s' ""
                regressionExpectStatus 1 "${apply}" < <(printf '%s' "${answer}")
                [[ -z "${!portVar}" && "${checkCalls}" == 0 && -z "${allowLog}" ]]
            done
            printf -v "${portVar}" '%s' ""
            regressionExpectStatus 1 "${apply}" < <(printf '1+2\n')
            [[ -z "${!portVar}" && "${checkCalls}" == 0 && -z "${allowLog}" ]]
            for answer in "" 8443; do
                printf -v "${portVar}" '%s' ""
                checkCalls=0
                allowLog=
                exec {inputFd}< <(printf '1+2\n%s\nnext-parent-action\n' "${answer}")
                "${apply}" <&"${inputFd}"
                read -r -u "${inputFd}" nextInput
                exec {inputFd}<&-
                expected="${transports[index]}:${answer:-9443}"
                [[ "${!portVar}" == "${answer:-9443}" && "${checkCalls}" == 1 &&
                    "${allowLog}" == "${expected}"$'\n' && "${nextInput}" == next-parent-action ]]
            done

            # 单选显式端口优先于历史；自动参数不能落入后续交互。
            printf -v "${portVar}" '%s' ""
            checkCalls=0
            allowLog=
            AUTO_INSTALL=true
            AUTO_PORT=1+2
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 "${apply}" <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${nextInput}" == next-parent-action && "${checkCalls}" == 0 && -z "${allowLog}" ]]
            printf -v "${portVar}" '%s' ""
            AUTO_PORT=8443
            "${apply}" </dev/null
            [[ "${!portVar}" == 8443 && "${checkCalls}" == 1 &&
                "${allowLog}" == "${transports[index]}:8443"$'\n' ]]
            unset AUTO_INSTALL AUTO_PORT
            checkCalls=0
            allowLog=
        done

        # 坏历史端口可在当前字段补正；自动安装仍拒绝并保留原历史值。
        for index in "${!applies[@]}"; do
            apply=${applies[index]}
            portVar=${portVars[index]}
            selectCustomInstallType=",${protocolIds[index]},"
            xrayVLESSRealityPort=invalid
            xrayVLESSRealityXHTTPort=invalid
            xrayVLESSRealityGRPCPort=invalid
            lastInstallationConfig=true
            printf -v "${portVar}" '%s' ""
            exec {inputFd}< <(printf '1+2\n8443\nnext-parent-action\n')
            "${apply}" <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${!portVar}" == 8443 && "${nextInput}" == next-parent-action && "${checkCalls}" == 1 &&
                "${allowLog}" == "${transports[index]}:8443"$'\n' && "${xrayVLESSRealityPort}" == invalid ]]
            checkCalls=0
            allowLog=
            printf -v "${portVar}" '%s' ""
            regressionExpectStatus 1 "${apply}" </dev/null
            [[ -z "${!portVar}" && "${checkCalls}" == 0 && -z "${allowLog}" ]]
            AUTO_INSTALL=true
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 "${apply}" <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${nextInput}" == next-parent-action && "${checkCalls}" == 0 && -z "${allowLog}" ]]
            unset AUTO_INSTALL
            printf -v "${portVar}" '%s' ""
        done
        lastInstallationConfig=

        # 多选使用各入口的内部端口默认值，不能套用公共 --port。
        AUTO_INSTALL=true
        AUTO_PORT=8443
        selectCustomInstallType=",1,2,26,"
        xrayVLESSRealityPort=
        xrayVLESSRealityXHTTPort=
        xrayVLESSRealityGRPCPort=
        for index in "${!applies[@]}"; do
            portVar=${portVars[index]}
            printf -v "${portVar}" '%s' ""
            checkCalls=0
            allowLog=
            "${applies[index]}" </dev/null
            [[ "${!portVar}" =~ ^[0-9]+$ && "${!portVar}" -ge 10000 && "${!portVar}" -le 30000 &&
                "${checkCalls}" == 1 && "${allowLog}" == "${transports[index]}:${!portVar}"$'\n' ]]
        done
    )

    (
        # Reality 输入全部在事务前完成；模板复用结果，失败重试不继承临时端口。
        local events= input inputFd nextInput expectedXHTTP expectedVision expectedGrpc checks=0
        local realityPort=7001 xHTTPort=7002 realityGrpcPort=7003
        local xrayVLESSRealityPort= xrayVLESSRealityXHTTPort= xrayVLESSRealityGRPCPort=
        local lastInstallationConfig= currentPort= customPort= port= btDomain=
        local AUTO_PORT= AUTO_DOMAIN=tls.example.com
        unset AUTO_INSTALL AUTO_PROTOCOLS
        readLastInstallationConfig() { lastInstallationConfig=; }
        configureRealityDomainMode() { :; }
        collectEntryProfile() { :; }
        coreTemplateCollectInitialClients() { :; }
        protocolSelectionShowRiskNotes() { :; }
        statusCard() { :; }
        errorCard() { :; }
        realityStreamSplitEnabled() { return 1; }
        checkPort() { checks=$((checks + 1)); }
        allowPort() { events+="tcp:$1"$'\n'; }
        allowPortTcpAndUdp() { events+="tcp+udp:$1"$'\n'; }
        coreSwitchConfigTransaction() {
            events+=$'backup\n'
            [[ "${xHTTPort}" == "${expectedXHTTP}" && "${realityPort}" == "${expectedVision}" &&
                "${realityGrpcPort}" == "${expectedGrpc}" ]]
            initXrayXHTTPort </dev/null
            initXrayRealityPort </dev/null
            initXrayRealityGrpcPort </dev/null
            return 17
        }
        for input in "" $'08443\n' $'08443\n9443'; do
            regressionExpectStatus 1 customXrayInstall 1,2,26 < <(printf '%s' "${input}")
            [[ -z "${events}" && "${checks}" == 0 &&
                "${xHTTPort}" == 7002 && "${realityPort}" == 7001 && "${realityGrpcPort}" == 7003 ]]
        done
        for input in $'08443\n08443\n45987\n9443\n9443\n10443\n' $'12001\n12002\n12003\n'; do
            events= checks=0
            expectedXHTTP=8443 expectedVision=9443 expectedGrpc=10443
            [[ "${input}" != 12001* ]] || { expectedXHTTP=12001; expectedVision=12002; expectedGrpc=12003; }
            exec {inputFd}< <(printf '%snext-parent-action\n' "${input}")
            regressionExpectStatus 17 customXrayInstall 1,2,26 <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${nextInput}" == next-parent-action && "${checks}" == 3 &&
                "${events}" == $'backup\n'"tcp+udp:${expectedXHTTP}"$'\n'"tcp:${expectedVision}"$'\n'"tcp:${expectedGrpc}"$'\n' ]]
            [[ "${xHTTPort}" == 7002 && "${realityPort}" == 7001 && "${realityGrpcPort}" == 7003 && -z "${AUTO_PORT}" ]]
        done

        # TLS、固定后端及其它 Reality 端口冲突均在当前字段修正。
        realityPort= xHTTPort= realityGrpcPort= events= checks=0
        selectCustomInstallType=,1,27,26,
        lastInstallationConfig=true currentPort=45987 xrayVLESSRealityPort=8443
        exec {inputFd}< <(printf '45987\n31300\n8443\n8443\n45987\n9443\n9443\n10443\nnext-parent-action\n')
        prepareXrayInstallInputs <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${port}" == 8443 && "${realityPort}" == 9443 && "${realityGrpcPort}" == 10443 &&
            "${nextInput}" == next-parent-action && -z "${events}" && "${checks}" == 0 ]]

        # 自动冲突立即失败，不能读取后续菜单输入。
        AUTO_INSTALL=true AUTO_PORT= currentPort=45987 lastInstallationConfig=true
        selectCustomInstallType=,1,27,
        exec {inputFd}< <(printf 'next-parent-action\n')
        regressionExpectStatus 1 prepareXrayInstallInputs <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        exec {inputFd}<&-
        [[ "${nextInput}" == next-parent-action && "${currentPort}" == 45987 && -z "${events}" && "${checks}" == 0 ]]
        AUTO_INSTALL=true lastInstallationConfig=
        for input in 1:45987 25:31304; do
            selectCustomInstallType=",${input%%:*},"
            AUTO_PORT=${input#*:}
            realityPort=
            exec {inputFd}< <(printf 'next-parent-action\n')
            regressionExpectStatus 1 prepareXrayInstallInputs <&"${inputFd}"
            read -r -u "${inputFd}" nextInput
            exec {inputFd}<&-
            [[ "${nextInput}" == next-parent-action && -z "${events}" && "${checks}" == 0 ]]
        done

        # 多选 TLS 的公共端口不能被共存解析器误当作 Reality 公共端口。
        realityStreamSplitEnabled() { return 0; }
        realityStreamInternalPortForProtocol() {
            case "$1" in vision) printf '15443' ;; xhttp) printf '15444' ;; esac
        }
        realityStreamPublicPortForProtocol() { printf '443'; }
        selectCustomInstallType=,1,2,27,
        AUTO_PORT=8443 realityPort= xHTTPort=
        prepareXrayInstallInputs </dev/null
        [[ "${port}" == 8443 && "${realityPort}" == 15443 && "${xHTTPort}" == 15444 && -z "${events}" && "${checks}" == 0 ]]
    )

    (
        # 两种 gRPC 单选和共选必须转发到各自实际监听的后端。
        local selectCustomInstallType= domain=tls.example.com port=443 currentPath=path nginxStaticPath=/regression/www
        local selection outputFile="${TMP_DIR}/xray-grpc-nginx.conf"
        nginx() { printf 'nginx version: nginx/1.24.0\n' >&2; }
        writeAloneNginxConfig() { cat >"${outputFile}"; }
        for selection in ,24, ,25, ,24,25,; do
            selectCustomInstallType=${selection}
            updateRedirectNginxConf
            if protocolSelectionHasAny "${selection}" 24; then
                grep -qF 'grpc_pass grpc://127.0.0.1:31301;' "${outputFile}"
            else
                ! grep -qF 'grpc_pass grpc://127.0.0.1:31301;' "${outputFile}"
            fi
            if protocolSelectionHasAny "${selection}" 25; then
                grep -qF 'grpc_pass grpc://127.0.0.1:31304;' "${outputFile}"
            else
                ! grep -qF 'grpc_pass grpc://127.0.0.1:31304;' "${outputFile}"
            fi
        done
    )

    (
        # 依赖完整时绕过锁和源刷新；实际缺包或坏 dpkg 状态仍完整准备。
        local events= preparation expectedPrepare=false prepareStatus=1
        local nginxAvailable=true qrAvailable=true nginxTestVersion=1.24.0 acmeReady=true
        local auditOutput= auditStatus=0 qrStatus=0
        local PADM_INSTALL_STEP_INDEX= PADM_INSTALL_STEP_TOTAL= PADM_INSTALL_PROGRESS_TITLE=
        local -a fixtureMissingBasePackages=()
        local release=debian packageManager=apt upgrade=update rhelLike=false
        local removeType='DEBIAN_FRONTEND=noninteractive apt-get -y autoremove'
        local selectCustomInstallType=,27, selectCoreType=1
        padmAssertNativeInstallAllowed() { :; }
        acmeInstallTargetIsSafe() { :; }
        progressCard() { :; }
        nginx() { printf 'nginx version: nginx/%s\n' "${nginxTestVersion}" >&2; }
        command() {
            case "$*" in
            "-v nginx") [[ "${nginxAvailable}" == true ]] ;;
            "-v qrencode") [[ "${qrAvailable}" == true ]] ;;
            *) builtin command "$@" ;;
            esac
        }
        collectMissingBasePackages() {
            local -n result=$1
            result=("${fixtureMissingBasePackages[@]}")
        }
        dpkg() { [[ "$*" == --audit ]]; printf '%s' "${auditOutput}"; return "${auditStatus}"; }
        beginPackageInstallTransaction() { events+=$'begin\n'; PADM_PACKAGE_TRANSACTION_STARTED=true; }
        endPackageInstallTransaction() { events+=$'end\n'; }
        waitAptProcess() { events+=$'wait\n'; return "${prepareStatus}"; }
        initInstallProgress() {
            PADM_INSTALL_STEP_INDEX=0
            PADM_INSTALL_STEP_TOTAL=1
            [[ "${2:-true}" == "${expectedPrepare}" ]]
        }
        adapterInstallLogPath() { printf '%s' "${TMP_DIR}/install-tools-reuse.log"; }
        runWithTimeout() { events+="timeout:$*"$'\n'; }
        runPackageCommandWithProgress() {
            events+=$'update\n'
            nextInstallProgressTitle "$1"
            [[ "${PADM_INSTALL_PROGRESS_TITLE}" == "工具依赖 1/1：$1" ]] || return 1
            return "${prepareStatus}"
        }
        installBasePackages() { events+=$'base\n'; }
        installOptionalPackageTracked() { events+=$'qr\n'; return "${qrStatus}"; }
        installNginxTools() { events+=$'nginx-install\n'; }
        installAcmeTool() { [[ "${acmeReady}" == true ]] || events+=$'acme\n'; }
        failPackageInstallTransaction() { printf 'failed:%s\n%s' "$1" "${events}" >&2; exit 1; }

        for selectCustomInstallType in ,1, ,27,; do
            events=
            installTools 1 </dev/null
            [[ "${events}" == $'begin\nbase\nend\n' ]] || {
                printf 'complete dependency reuse mismatch: %s\n' "${events}" >&2
                return 1
            }
        done
        (
            # 依赖 Nginx 的协议应在包事务前失败，直连 Reality 不依赖该程序。
            nginx() { printf 'nginx: CPU ISA level is lower than required\n' >&2; return 127; }
            errorCard() { events+="error:$1"$'\n'; }
            events= selectCustomInstallType=,27,
            regressionExpectStatus 1 installTools 1 </dev/null
            [[ "${events}" == $'error:Nginx 所需 CPU 指令集不可用\n' ]] || return 1
            events= selectCustomInstallType=,1,
            installTools 1 </dev/null
            [[ "${events}" == $'begin\nbase\nend\n' ]]
        )
        events= acmeReady=false
        checkHysteria2InstallDNS() { events+="dns:$1"$'\n'; return 1; }
        regressionExpectStatus 1 installTools 1 missing.h2.example </dev/null
        [[ "${events}" == $'begin\nbase\ndns:missing.h2.example\nend\n' ]]
        events=
        installTools 1 </dev/null
        [[ "${events}" == $'begin\nbase\nacme\nend\n' ]]
        acmeReady=true prepareStatus=0 expectedPrepare=true

        for preparation in base nginx audit-dirty audit-failure nginx-reinstall; do
            local expected=$'begin\nwait\ntimeout:120 dpkg --configure -a\nupdate\nbase\n'
            events= fixtureMissingBasePackages=() qrAvailable=true nginxAvailable=true
            auditOutput= auditStatus=0 nginxTestVersion=1.24.0 selectCustomInstallType=,27,
            case "${preparation}" in
            base) fixtureMissingBasePackages=(socat) ;;
            nginx) nginxAvailable=false; expected+=$'nginx-install\n' ;;
            audit-dirty) auditOutput='fixture package is only half configured' ;;
            audit-failure) auditStatus=1 ;;
            nginx-reinstall)
                selectCustomInstallType=,24, nginxTestVersion=1.13.12
                expected+=$'nginx-install\n'
                ;;
            esac
            installTools 1 <<<y
            [[ "${events}" == "${expected}"$'end\n' ]] || {
                printf 'dependency preparation mismatch: %s events=%s\n' "${preparation}" "${events}" >&2
                return 1
            }
        done

        nextInstallProgressTitle "安装WireGuard"
        [[ "${PADM_INSTALL_PROGRESS_TITLE}" == "安装WireGuard" ]]
        (
            nextInstallProgressTitle "安装Nginx依赖"
            [[ "${PADM_INSTALL_PROGRESS_TITLE}" == "安装Nginx依赖" ]]
        )

        # 可选二维码失败仍允许安装，也不触发无关的 apt 锁和源刷新。
        events= auditStatus=0 nginxTestVersion=1.24.0 selectCustomInstallType=,27,
        qrAvailable=false qrStatus=1 prepareStatus=1 expectedPrepare=false
        installTools 1 </dev/null
        [[ "${events}" == $'begin\nbase\nqr\nend\n' ]]
        events= release=centos packageManager=yum rhelLike=true
        prepareStatus=1 expectedPrepare=false
        installTools 1 </dev/null
        [[ "${events}" == $'begin\nbase\nend\n' ]]
        events= release=alpine packageManager=apk qrAvailable=true auditStatus=1
        installTools 1 </dev/null
        [[ "${events}" == $'begin\nbase\nend\n' ]]
    )

    (
        local events= answer output inputFd nextInput
        local nginxTestVersion=1.13.12 nginxAvailable=true
        local release=debian packageManager=apt upgrade=update rhelLike=false
        local removeType='DEBIAN_FRONTEND=noninteractive apt-get -y autoremove'
        local selectCustomInstallType=",24," selectCoreType=1
        padmAssertNativeInstallAllowed() { :; }
        progressCard() { :; }
        nginx() { printf 'nginx version: nginx/%s\n' "${nginxTestVersion}" >&2; }
        command() {
            if [[ "$*" == "-v nginx" ]]; then
                [[ "${nginxAvailable}" == true ]]
            elif [[ "$*" == "-v qrencode" ]]; then
                return 0
            else
                builtin command "$@"
            fi
        }
        collectMissingBasePackages() { local -n result=$1; result=(socat); }
        dpkg() { [[ "$*" == --audit ]]; }
        beginPackageInstallTransaction() { events+=$'begin\n'; PADM_PACKAGE_TRANSACTION_STARTED=true; }
        endPackageInstallTransaction() { events+=$'end\n'; }
        waitAptProcess() { :; }
        initInstallProgress() { :; }
        adapterInstallLogPath() { printf '%s' "${TMP_DIR}/install-tools-preflight.log"; }
        runWithTimeout() { events+="timeout:$*"$'\n'; }
        runPackageCommandWithProgress() { events+=$'update\n'; }
        installBasePackages() { events+=$'base\n'; }
        installOptionalPackageTracked() { :; }
        installNginxTools() { events+=$'nginx-install\n'; }
        installAcmeTool() { events+=$'acme\n'; }

        # 结束标记能识别旧 exit 0；取消不能开始包事务或消费上级输入。
        for answer in n "" yes; do
            output=$(
                local status=0
                events=
                installTools 1 < <(printf '%s' "${answer}") || status=$?
                printf 'result:%s:%s\n' "${status}" "${events}"
            )
            grep -qxF 'result:1:' <<<"${output}"
        done
        events=
        exec {inputFd}< <(printf 'n\nnext-parent-action\n')
        regressionExpectStatus 1 installTools 1 <&"${inputFd}"
        read -r -u "${inputFd}" nextInput
        [[ "${nextInput}" == next-parent-action && -z "${events}" ]]
        exec {inputFd}<&-
        output=$(
            status=0
            installTools 1 <<<"" || status=$?
            printf 'result:%s:%s\n' "${status}" "${events}"
        )
        grep -qxF 'result:1:' <<<"${output}"
        for answer in y Y yes YES true 1; do
            events=
            installTools 1 <<<"${answer}"
            [[ "${events}" == $'begin\ntimeout:120 dpkg --configure -a\nupdate\nbase\nnginx-install\nacme\nend\n' ]]
        done
        events=
        selectCustomInstallType=",1,"
        installTools 1 </dev/null
        [[ "${events}" == $'begin\ntimeout:120 dpkg --configure -a\nupdate\nbase\nend\n' ]]
        events=
        selectCustomInstallType=",24,"
        nginxTestVersion=1.24.0
        installTools 1 </dev/null
        [[ "${events}" == $'begin\ntimeout:120 dpkg --configure -a\nupdate\nbase\nacme\nend\n' ]]
        events=
        nginxAvailable=false
        installTools 1 </dev/null
        [[ "${events}" == $'begin\ntimeout:120 dpkg --configure -a\nupdate\nbase\nnginx-install\nacme\nend\n' ]]

        (
            # 非 gRPC 安装复用旧 Nginx，不消费上级输入；跨主版本不会误判为过旧。
            local selection nextInput
            nginxAvailable=true
            nginxTestVersion=1.13.12
            for selection in ,21, ,23, ,27, ,29,; do
                events= selectCustomInstallType=${selection}
                exec {inputFd}< <(printf 'next-parent-action\n')
                installTools 1 <&"${inputFd}"
                IFS= read -r nextInput <&"${inputFd}"
                exec {inputFd}<&-
                [[ "${nextInput}" == next-parent-action &&
                    "${events}" == $'begin\ntimeout:120 dpkg --configure -a\nupdate\nbase\nacme\nend\n' ]]
            done
            events= selectCustomInstallType= selectCoreType=2
            installTools 1 </dev/null
            [[ "${events}" == $'begin\ntimeout:120 dpkg --configure -a\nupdate\nbase\nacme\nend\n' ]]
            selectCoreType=1 selectCustomInstallType=,24,
            for nginxTestVersion in 1.14.0 1.26.2 2.0.0 1.26.2-ubuntu; do
                events=
                installTools 1 </dev/null
                [[ "${events}" == $'begin\ntimeout:120 dpkg --configure -a\nupdate\nbase\nacme\nend\n' ]]
            done
            for selection in '' ,24, ,25, ,21,24,; do
                events= selectCustomInstallType=${selection} nginxTestVersion=1.13.12
                regressionExpectStatus 1 installTools 1 <<<n
                [[ -z "${events}" ]]
            done
        )

        (
            # yum 原位更新同样不预先卸载已有 Nginx。
            local packageManager=yum release=centos removeType='yum -y remove'
            events= selectCustomInstallType=,24, nginxTestVersion=1.13.12 nginxAvailable=true
            installTools 1 <<<y
            [[ "${events}" == $'begin\nupdate\nbase\nnginx-install\nacme\nend\n' ]]
        )

        (
            # apt 的 release 信息变更只在刷新失败时重试，不能吞掉其它源错误。
            local refreshStatus=100 recoveryStatus=0
            local updateReleaseInfoChange=update-release-info
            local refreshMessage="E: Repository 'https://example.com/debian InRelease' changed its 'Suite' value from 'stable' to 'oldstable'"
            selectCustomInstallType=",1,"
            runPackageCommandWithProgress() {
                events+=$'update\n'
                printf '%s\n' "${refreshMessage}" >"$4"
                return "${refreshStatus}"
            }
            runWithTimeout() {
                events+="timeout:$*"$'\n'
                [[ "$2" != "${updateReleaseInfoChange} >/dev/null 2>&1" ]] || return "${recoveryStatus}"
                return 0
            }
            diagnosePackageInstallFailure() { events+=$'diagnose\n'; }
            failPackageInstallTransaction() { printf 'failed:%s\n%s' "$1" "${events}"; exit 1; }

            events=
            output=$(
                (installTools 1 </dev/null; printf 'result:0\n%s' "${events}") || printf 'result:1\n'
            )
            [[ "${output}" == $'result:0\nbegin\ntimeout:120 dpkg --configure -a\nupdate\ntimeout:300 update-release-info >/dev/null 2>&1\nbase\nend' ]] || {
                printf 'release-info recovery mismatch: %s\n' "${output}" >&2
                return 1
            }
            refreshStatus=0
            events=
            installTools 1 </dev/null
            [[ "${events}" == $'begin\ntimeout:120 dpkg --configure -a\nupdate\nbase\nend\n' ]]

            refreshStatus=100
            refreshMessage='E: Failed to fetch https://example.com/debian Connection timed out'
            events=
            output=$(
                (installTools 1 </dev/null; printf 'unexpected-continue\n') || printf 'result:1\n'
            )
            [[ "${output}" == $'failed:系统软件源刷新失败\nbegin\ntimeout:120 dpkg --configure -a\nupdate\ndiagnose\nresult:1' ]]

            refreshMessage="E: Repository 'https://example.com/debian InRelease' changed its 'Suite' value from 'stable' to 'oldstable'"
            recoveryStatus=1
            events=
            output=$(
                (installTools 1 </dev/null; printf 'unexpected-continue\n') || printf 'result:1\n'
            )
            [[ "${output}" == $'failed:系统软件源 release 信息刷新失败\nbegin\ntimeout:120 dpkg --configure -a\nupdate\ntimeout:300 update-release-info >/dev/null 2>&1\ndiagnose\nresult:1' ]]

            release=alpine packageManager=apk recoveryStatus=0
            events=
            output=$(
                (installTools 1 </dev/null; printf 'unexpected-continue\n') || printf 'result:1\n'
            )
            [[ "${output}" == $'failed:系统软件源刷新失败\nbegin\nupdate\ndiagnose\nresult:1' ]]
        )

        (
            # 修复 dpkg 前先等锁，任何准备失败都不能进入后续安装。
            local waitStatus=0 dpkgStatus=0
            selectCustomInstallType=",1,"
            waitAptProcess() { events+=$'wait\n'; return "${waitStatus}"; }
            runWithTimeout() {
                events+="timeout:$*"$'\n'
                [[ "$2" != "dpkg --configure -a" ]] || return "${dpkgStatus}"
                return 0
            }
            diagnosePackageInstallFailure() { events+=$'diagnose\n'; }
            failPackageInstallTransaction() { printf 'failed:%s\n%s' "$1" "${events}"; exit 1; }

            events=
            installTools 1 </dev/null
            [[ "${events}" == $'begin\nwait\ntimeout:120 dpkg --configure -a\nupdate\nbase\nend\n' ]] || {
                printf 'dpkg preparation order mismatch: %s\n' "${events}" >&2
                return 1
            }
            waitStatus=1
            events=
            output=$(
                (installTools 1 </dev/null; printf 'unexpected-continue\n') || printf 'result:1\n'
            )
            [[ "${output}" == $'failed:等待 apt/dpkg 锁释放失败\nbegin\nwait\nresult:1' ]]

            waitStatus=0
            dpkgStatus=1
            events=
            output=$(
                (installTools 1 </dev/null; printf 'unexpected-continue\n') || printf 'result:1\n'
            )
            [[ "${output}" == $'failed:dpkg 状态修复失败\nbegin\nwait\ntimeout:120 dpkg --configure -a\ndiagnose\nresult:1' ]]

            release=alpine packageManager=apk
            events=
            installTools 1 </dev/null
            [[ "${events}" == $'begin\nwait\nupdate\nbase\nend\n' ]]
        )

        installNginxTools() { return 1; }
        failPackageInstallTransaction() { printf 'failed:%s\n' "$1"; exit 1; }
        for nginxAvailable in true false; do
            nginxTestVersion=1.13.12
            output=$(
                (installTools 1 <<<y; printf 'unexpected-continue\n') || printf 'result:1\n'
            )
            [[ "${output}" == $'failed:Nginx安装失败\nresult:1' ]]
        done
    )

    (
        # 两核实际配置生成器共享 HTTP/2 版本边界，补丁后缀和新主版本均正确。
        local nginxTestVersion outputFile="${TMP_DIR}/install-nginx-h2.conf" writer modern
        local domain=example.com port=443 currentPath=padm nginxStaticPath=/tmp/static
        local selectCustomInstallType=,24,
        nginx() { printf 'nginx version: nginx/%s\n' "${nginxTestVersion}" >&2; }
        writeAloneNginxConfig() { cat >"${outputFile}"; }
        writeSingBoxVMessHTTPUpgradeNginxConfig() { cat >"${outputFile}"; }
        for nginxTestVersion in 1.24.0 1.25.0 1.25.1 1.26.2 1.26.2-ubuntu 2.0.0 invalid; do
            modern=false
            case "${nginxTestVersion}" in 1.25.1 | 1.26.* | 2.0.0) modern=true ;; esac
            for writer in xray sing-box; do
                if [[ "${writer}" == xray ]]; then
                    selectCustomInstallType=,24,
                    updateRedirectNginxConf
                else
                    selectCustomInstallType=,23,
                    singBoxNginxConfig 23 443
                fi
                if [[ "${modern}" == true ]]; then
                    grep -q 'http2 on;' "${outputFile}"
                    ! grep -q 'listen .* http2 ' "${outputFile}"
                else
                    grep -q 'listen .* http2 ' "${outputFile}"
                    ! grep -q 'http2 on;' "${outputFile}"
                fi
            done
        done
    )

    (
        # 两个 apt 发行版共用源准备，探测失败回退系统源，提交失败不继续安装。
        local release packageManager=apt repoAvailable=true commitFails=false calls= output
        local codename=fixture-code arch=amd64 cpuV3=true aptPolicyStatus=0 upstreamUrl=
        local upgrading expectedNginxPackage
        local repoRoot="${TMP_DIR}/install-nginx-apt" repoFile pinFile
        mkdir -p "${repoRoot}"
        beginPackageInstallTransaction() { calls+=$'begin\n'; PADM_PACKAGE_TRANSACTION_STARTED=true; }
        endPackageInstallTransaction() { calls+="end:$1"$'\n'; }
        installPackageTracked() { calls+="package:$*"$'\n'; }
        lsb_release() { printf '%s\n' "${codename}"; }
        dpkg() {
            if [[ "$*" == --print-architecture ]]; then
                printf '%s\n' "${arch}"
            else
                command dpkg "$@"
            fi
        }
        nginxCpuSupportsX86_64V3() { [[ "${cpuV3}" == true ]]; }
        nginx() { [[ "$*" == -v ]] && printf 'nginx version: nginx/1.28.3 (Ubuntu)\n' >&2; }
        apt-cache() {
            [[ "$*" == 'policy nginx' ]] || return 2
            (( aptPolicyStatus == 0 )) || return "${aptPolicyStatus}"
            printf 'nginx:\n  Candidate: 1.28.3-2ubuntu1\n  Version table:\n     1.28.3-2ubuntu1 500\n'
            printf '        500 http://archive.ubuntu.com/ubuntu resolute/main amd64 Packages\n'
            if [[ -n "${upstreamUrl}" ]]; then
                printf '     1.29.8-1~resolute 900\n        900 %s resolute/nginx amd64 Packages\n' "${upstreamUrl}"
            fi
        }
        curl() { calls+="probe:${*: -1}"$'\n'; [[ "${repoAvailable}" == true ]]; }
        adapterNginxAptKeyringFile() { printf '%s/key' "${repoRoot}"; }
        adapterNginxAptRepoFile() { printf '%s/repo' "${repoRoot}"; }
        adapterNginxAptPinFile() { printf '%s/pin' "${repoRoot}"; }
        adapterNginxRepoTemplate() { printf '%s/repo.XXXXXX' "${repoRoot}"; }
        adapterNginxPinTemplate() { printf '%s/pin.XXXXXX' "${repoRoot}"; }
        adapterCreateManagedRollbackBackup() { printf -v "$1" '%s' "${repoRoot}/backup"; calls+="backup:${*:2}"$'\n'; }
        adapterRegisterPackageManagedRollback() { calls+="register:$1"$'\n'; }
        installAptKeyringFromUrl() { calls+="key:$*"$'\n'; }
        commitRepoFile() { [[ "${commitFails}" != true ]] || return 1; cp "$1" "$2"; padmRemoveCleanupPath "$1"; }
        refreshAptAfterRepoChange() { calls+=$'refresh\n'; }
        nginxServiceInstalled() { return 0; }
        bootStartup() { calls+="boot:$1"$'\n'; }
        failPackageInstallTransaction() { printf 'failed:%s\n%s' "$1" "${calls}"; exit 1; }
        for release in debian ubuntu; do
            calls=
            installNginxTools
            grep -qxF "deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/mainline/${release} fixture-code nginx" "${repoRoot}/repo"
            grep -qxF 'Pin-Priority: 900' "${repoRoot}/pin"
            [[ "${calls}" == $'begin\npackage:Nginx依赖 gnupg2 ca-certificates lsb-release\n'"probe:https://nginx.org/packages/mainline/${release}/dists/fixture-code/Release"$'\n'"backup:${repoRoot}/key ${repoRoot}/repo ${repoRoot}/pin"$'\n'"register:${repoRoot}/backup"$'\n'"key:${PADM_NGINX_SIGNING_KEY_URL} ${repoRoot}/key Nginx ${PADM_NGINX_SIGNING_KEY_SHA256}"$'\nrefresh\npackage:nginx nginx\nboot:nginx\nend:true\n' ]]
            repoAvailable=false calls=
            installNginxTools
            [[ "${calls}" == $'begin\npackage:Nginx依赖 gnupg2 ca-certificates lsb-release\n'"probe:https://nginx.org/packages/mainline/${release}/dists/fixture-code/Release"$'\npackage:nginx nginx\nboot:nginx\nend:true\n' ]]
            repoAvailable=true commitFails=true calls=
            output=$(
                (installNginxTools; printf 'unexpected-continue\n') || printf 'result:1\n'
            )
            [[ "${output}" == failed:Nginx\ apt\ 源提交失败* && "${output}" == *result:1 &&
                "${output}" != *package:nginx* && "${output}" != *unexpected-continue* ]]
            commitFails=false
        done

        release=ubuntu codename=resolute cpuV3=false calls=
        repoRoot="${TMP_DIR}/install-nginx-apt-cpu"
        mkdir -p "${repoRoot}"
        for upgrading in false true; do
            calls=
            expectedNginxPackage='nginx nginx libnginx-mod-stream'
            [[ "${upgrading}" != true ]] || expectedNginxPackage='nginx --upgrade nginx libnginx-mod-stream'
            installNginxTools "${upgrading}"
            [[ "${calls}" != *probe:* && "${calls}" == *"package:${expectedNginxPackage}"$'\nboot:nginx\nend:true\n' ]]
            [[ ! -e "${repoRoot}/repo" && ! -e "${repoRoot}/pin" ]]

            calls=
            for upstreamUrl in 'https://nginx.org/packages/mainline/ubuntu' 'https://packages.nginx.org/ubuntu'; do
                output=$(
                    (installNginxTools "${upgrading}"; printf 'unexpected-continue\n') || printf 'result:1\n'
                )
                [[ "${output}" == *'仍有已启用的 nginx.org 软件源'* && "${output}" == *result:1 &&
                    "${output}" != *package:nginx* && "${output}" != *boot:nginx* && "${output}" != *unexpected-continue* ]]
            done
            upstreamUrl= aptPolicyStatus=100
            output=$(
                (installNginxTools "${upgrading}"; printf 'unexpected-continue\n') || printf 'result:1\n'
            )
            [[ "${output}" == *'无法检查 Nginx apt 软件源'* && "${output}" == *result:1 &&
                "${output}" != *package:nginx* && "${output}" != *boot:nginx* && "${output}" != *unexpected-continue* ]]
            aptPolicyStatus=0
        done

        for arch in arm64 amd64; do
            [[ "${arch}" != amd64 ]] || cpuV3=true
            calls=
            installNginxTools
            [[ "${calls}" == *'probe:https://nginx.org/packages/mainline/ubuntu/dists/resolute/Release'* ]]
            grep -qxF 'deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/mainline/ubuntu resolute nginx' "${repoRoot}/repo"
        done

        cpuV3=false calls=
        installNginxTools
        [[ ! -e "${repoRoot}/repo" && "${calls}" != *probe:* ]]
        [[ "${calls}" == *"backup:${repoRoot}/repo"$'\n'"register:${repoRoot}/backup"$'\nrefresh\npackage:nginx nginx libnginx-mod-stream\n'* ]]

        ensureSubscriptionWireGuardNginx
        calls=
        errorCard() { calls+="error:$1"$'\n'; }
        nginx() {
            [[ "$*" == -v ]] || return 2
            printf 'nginx: CPU ISA level is lower than required\n' >&2
            return 127
        }
        regressionExpectFailure ensureSubscriptionWireGuardNginx
        [[ "${calls}" == $'error:Nginx 所需 CPU 指令集不可用\n' ]]
    )

    (
        # 真实入口不启用 pipefail；密钥摘要已输出后的失败必须保留原文件。
        set +o pipefail
        local root="${TMP_DIR}/install-signing-key-hash-failure"
        local expectedSha256 operation targetFile status=0
        local TMPDIR="${root}/tmp"
        mkdir -p "${TMPDIR}"
        printf 'fixture-signing-key\n' >"${root}/downloaded-key"
        expectedSha256=$(command sha256sum "${root}/downloaded-key")
        expectedSha256=${expectedSha256%% *}
        downloadUrlToFileBounded() { cp "${root}/downloaded-key" "$2"; }
        sha256sum() {
            command sha256sum "$@" || return $?
            return 17
        }
        gpg() { printf 'unexpected-gpg\n' >>"${root}/gpg.calls"; cat; }
        failPackageInstallTransaction() { printf '%s\n' "$1" >&2; exit 1; }
        for operation in installAptKeyringFromUrl installVerifiedSigningKeyFile; do
            targetFile="${root}/${operation}.key"
            printf 'original-key\n' >"${targetFile}"
            if ("${operation}" fixture-url "${targetFile}" Nginx "${expectedSha256}"); then
                printf '%s 摘要工具失败后仍提交密钥\n' "${operation}" >&2
                status=1
            fi
            [[ "$(<"${targetFile}")" == original-key ]] || status=1
        done
        [[ ! -e "${root}/gpg.calls" ]] || status=1
        ! regressionFindHasMatches "${TMPDIR}" -mindepth 1 || status=1
        ! regressionFindHasMatches "${root}" -maxdepth 1 -name '.*.aptkey.*' -o -name '.*.rpmkey.*' || status=1
        [[ "${status}" == 0 ]]
    )

    (
        # 已齐全的依赖不调用包管理器，缺包时保留完整安装命令和新增包记录。
        local packageManager missingPackage= packageCompleted=false install
        local installType=install-fixture installCalls=0 recordedTimeout= packageCommand=
        local PADM_INSTALLED_PACKAGES= PADM_PACKAGE_TRANSACTION_ACTIVE=true
        local TMPDIR="${TMP_DIR}/install-package-reuse"
        mkdir -p "${TMPDIR}"
        adapterInstallLogPath() { printf '%s' "${TMPDIR}/install.log"; }
        packageInstalled() { [[ "$1" != "${missingPackage}" || "${packageCompleted}" == true ]]; }
        dpkg-query() { packageInstalled "${@: -1}" && printf 'install ok installed'; }
        runPackageCommandWithProgress() {
            installCalls=$((installCalls + 1))
            recordedTimeout=$2
            packageCommand=$3
            packageCompleted=true
        }

        for packageManager in apt yum apk; do
            installOptionalPackageTracked "fixture" existing missing
            installPackageTracked "fixture" existing missing
            [[ "${installCalls}" == 0 && -z "${PADM_INSTALLED_PACKAGES}" ]] || {
                printf 'installed package reuse mismatch: %s calls=%s tracked=%s\n' \
                    "${packageManager}" "${installCalls}" "${PADM_INSTALLED_PACKAGES}" >&2
                return 1
            }
            ! regressionFindHasMatches "${TMPDIR}" -mindepth 1 -maxdepth 1 -name 'padm-packages.*'
        done

        missingPackage=missing
        for packageManager in apt yum apk; do
            for install in installPackageTracked installOptionalPackageTracked; do
                packageCompleted=false installCalls=0 PADM_INSTALLED_PACKAGES=
                "${install}" "fixture" existing missing
                [[ "${installCalls}" == 1 && "${packageCommand}" == "install-fixture existing missing" ]]
                [[ "${PADM_INSTALLED_PACKAGES}" == " missing" ]]
                if [[ "${packageManager}" == apt ]]; then
                    [[ "${recordedTimeout}" == 900 ]]
                else
                    [[ "${recordedTimeout}" == 300 ]]
                fi
                ! regressionFindHasMatches "${TMPDIR}" -mindepth 1 -maxdepth 1 -name 'padm-packages.*'
            done
        done

        runPackageCommandWithProgress() { return 1; }
        recoverAptInstallAfterTimeout() { return 1; }
        diagnosePackageInstallFailure() { :; }
        failPackageInstallTransaction() { printf 'failed:%s\n' "$1"; exit 1; }
        packageCompleted=false
        output=$(
            (installPackageTracked "fixture" existing missing; printf 'unexpected-continue\n') || printf 'result:1\n'
        )
        [[ "${output}" == $'failed:fixture安装失败\nresult:1' ]]
        ! regressionFindHasMatches "${TMPDIR}" -mindepth 1 -maxdepth 1 -name 'padm-packages.*'

        # 包命令部分成功后失败，也只记录本次新增包，供事务回滚使用。
        packageInstalled() {
            [[ "$1" == existing || ( "$1" == partial && "${packageCompleted}" == true ) ]]
        }
        runPackageCommandWithProgress() { packageCompleted=true; return 1; }
        failPackageInstallTransaction() { printf 'tracked:%s\n' "${PADM_INSTALLED_PACKAGES}"; exit 1; }
        packageCompleted=false PADM_INSTALLED_PACKAGES=
        output=$(
            (installPackageTracked "fixture" existing partial missing; printf 'unexpected-continue\n') || printf 'result:1\n'
        )
        [[ "${output}" == $'tracked: partial\nresult:1' ]]
        ! regressionFindHasMatches "${TMPDIR}" -mindepth 1 -maxdepth 1 -name 'padm-packages.*'
        regressionExpectStatus 1 installOptionalPackageTracked "fixture" existing partial missing
        [[ "${PADM_INSTALLED_PACKAGES}" == ' partial' ]]
        ! regressionFindHasMatches "${TMPDIR}" -mindepth 1 -maxdepth 1 -name 'padm-packages.*'
    )

    (
        # 包回滚不得清理历史自动依赖；失败记录和非 apt 路径仍保留。
        local packageManager removeType PADM_INSTALLED_PACKAGES PADM_PACKAGE_ROLLBACK_FAILURES
        local calls= expected
        runWithTimeout() { calls+="$2"$'\n'; [[ "$2" != *' failed-package' ]]; }
        unset removeType
        PADM_INSTALLED_PACKAGES=
        rollbackPackageInstallTransaction
        [[ -z "${calls}${PADM_PACKAGE_ROLLBACK_FAILURES}" ]]
        for packageManager in apt yum apk; do
            removeType="${packageManager} -y remove"
            [[ "${packageManager}" != apt ]] || removeType='DEBIAN_FRONTEND=noninteractive apt-get -y autoremove'
            [[ "${packageManager}" != apk ]] || removeType='apk del'
            calls= PADM_INSTALLED_PACKAGES=' new-tool failed-package'
            regressionExpectStatus 1 rollbackPackageInstallTransaction
            [[ -z "${PADM_INSTALLED_PACKAGES}" && "${PADM_PACKAGE_ROLLBACK_FAILURES}" == failed-package ]]
            case "${packageManager}" in
            apt) expected='DEBIAN_FRONTEND=noninteractive apt-get -y -o APT::Get::AutomaticRemove=false remove' ;;
            yum) expected='yum -y remove --setopt=clean_requirements_on_remove=False' ;;
            apk) expected='apk del' ;;
            esac
            [[ "${calls}" == "${expected} new-tool"$'\n'"${expected} failed-package"$'\n' ]]
        done
    )

    (
        # 中断包命令后恢复系统源并追踪已落盘的新包，不能删除历史依赖。
        local root="${TMP_DIR}/install-package-interrupt" fixture signal operation failure status owner backup
        local release=alpine packageManager=apk installType=fixture-install removeType=fixture-remove
        local TMPDIR="${root}/tmp" PADM_PACKAGE_PENDING_FILE= PADM_PACKAGE_TRANSACTION_ACTIVE=
        mkdir -p "${TMPDIR}"
        eval "$(declare -f adapterRestoreManagedRollbackBackup | sed '1s/^adapterRestoreManagedRollbackBackup/packageInterruptRestoreBackup/')"
        adapterManagedRollbackTemplate() { printf '%s/backup.XXXXXX' "${fixture}"; }
        adapterInstallLogPath() { printf '%s/install.log' "${fixture}"; }
        nginxConfigFilePath() { printf '%s/default.conf' "${fixture}"; }
        nginxServiceInstalled() { return 1; }
        errorCard() { printf '%s\n' "$@" >>"${fixture}/errors"; }
        packageInstalled() { [[ "$1" == existing || -e "${fixture}/installed" ]]; }
        runWithTimeout() {
            printf '%s\n' "$2" >>"${fixture}/removed"
            [[ "$2" != *' existing' ]]
            rm -f "${fixture}/installed"
        }
        runPackageCommandWithProgress() {
            : >"${fixture}/installed"
            [[ "${signal}" != RETURN ]] || return 7
            [[ "${signal}" == SUCCESS ]] || { kill -"${signal}" "${BASHPID}"; :; }
        }

        for operation in installNginxTools installPackageTracked installOptionalPackageTracked; do
            for signal in INT TERM RETURN SUCCESS; do
                for failure in normal restore-failure restore-signal; do
                    [[ "${operation}" == installNginxTools || "${failure}" == normal ]] || continue
                    [[ "${failure}" != restore-signal || "${signal}" == RETURN ]] || continue
                    [[ "${failure}" != restore-failure || "${signal}" == INT || "${signal}" == TERM ]] || continue
                    fixture="${root}/${operation}-${signal}-${failure}"
                    mkdir -p "${fixture}"
                    printf 'old\n' >"${fixture}/default.conf"
                    status=0
                    (
                        local PADM_CLEANUP_TRAP_INSTALLED= PADM_CLEANUP_PATHS=()
                        local PADM_EXIT_ROLLBACK_OWNER= PADM_EXIT_ROLLBACKS=()
                        if [[ "${failure}" == restore-failure ]]; then
                            adapterRestoreManagedRollbackBackup() { return 1; }
                        elif [[ "${failure}" == restore-signal ]]; then
                            # 普通失败恢复时忽略再次中断，旧文件恢复与包回滚必须完成。
                            adapterRestoreManagedRollbackBackup() {
                                kill -TERM "${BASHPID}"
                                packageInterruptRestoreBackup "$@"
                            }
                        fi
                        if [[ "${operation}" == installNginxTools ]]; then
                            installNginxTools
                        else
                            beginPackageInstallTransaction
                            owner=${PADM_PACKAGE_TRANSACTION_STARTED}
                            "${operation}" fixture existing added || exit $?
                            endPackageInstallTransaction "${owner}"
                        fi
                        [[ -z "${PADM_PACKAGE_PENDING_FILE}${PADM_PACKAGE_TRANSACTION_ACTIVE}${PADM_INSTALLED_PACKAGES}" ]]
                        : >"${fixture}/continued"
                    ) || status=$?
                    case "${signal}" in
                    INT) [[ "${status}" == 130 ]] ;;
                    TERM) [[ "${status}" == 143 ]] ;;
                    RETURN) [[ "${status}" == 1 ]] ;;
                    SUCCESS) [[ "${status}" == 0 ]] ;;
                    esac
                    if [[ "${signal}" == SUCCESS ]]; then
                        [[ -e "${fixture}/continued" && -e "${fixture}/installed" && ! -e "${fixture}/removed" ]]
                    else
                        [[ ! -e "${fixture}/continued" && ! -e "${fixture}/installed" ]]
                        [[ "$(<"${fixture}/removed")" == "fixture-remove $([[ "${operation}" == installNginxTools ]] && printf nginx || printf added)" ]]
                        if [[ "${operation}" == installNginxTools && "${failure}" == restore-failure ]]; then
                            [[ ! -e "${fixture}/default.conf" && -s "${fixture}/errors" ]]
                            backup=$(find "${fixture}" -maxdepth 1 -type d -name 'backup.*' -print)
                            [[ -n "${backup}" && -f "${backup}/manifest" ]]
                            continue
                        fi
                        [[ "$(<"${fixture}/default.conf")" == old ]]
                    fi
                    ! regressionFindHasMatches "${fixture}" -maxdepth 1 -name 'backup.*'
                    ! regressionFindHasMatches "${TMPDIR}" -maxdepth 1 -name 'padm-packages.*'
                done
            done
        done
    )

    (
        # 旧 Nginx 原位更新，包已配置也必须尝试升级；失败不能先移除旧服务。
        local root="${TMP_DIR}/install-nginx-upgrade" fixture mode status=0
        local release=fedora packageManager=yum rhelLike=true centosVersion=40 installType=fixture-install removeType=fixture-remove
        local selectCustomInstallType=,24, selectCoreType=1
        local PADM_PACKAGE_TRANSACTION_ACTIVE= PADM_PACKAGE_TRANSACTION_STARTED= PADM_INSTALLED_PACKAGES=
        local PADM_PACKAGE_PENDING_FILE= PADM_PACKAGE_ROLLBACK_FAILURES= PADM_PACKAGE_MANAGED_ROLLBACK_FAILURES=
        local -a PADM_PACKAGE_MANAGED_ROLLBACK_DIRS=()
        padmAssertNativeInstallAllowed() { :; }
        acmeInstallTargetIsSafe() { :; }
        progressCard() { :; }
        collectMissingBasePackages() { local -n result=$1; result=(); }
        waitAptProcess() { :; }
        adapterInstallLogPath() { printf '%s/install.log' "${fixture}"; }
        packageInstalled() { [[ "$1" == nginx && -f "${fixture}/nginx" ]]; }
        command() {
            case "$*" in
            "-v nginx") [[ -f "${fixture}/nginx" ]] ;;
            "-v qrencode") return 0 ;;
            *) builtin command "$@" ;;
            esac
        }
        nginx() { printf 'nginx version: nginx/%s\n' "$(<"${fixture}/nginx")" >&2; }
        nginxServiceInstalled() { return 0; }
        bootStartup() { printf 'boot:%s\n' "$1" >>"${fixture}/events"; }
        installAcmeTool() { :; }
        runWithTimeout() {
            printf 'remove:%s\n' "$2" >>"${fixture}/events"
            rm -f "${fixture}/nginx"
        }
        runPackageCommandWithProgress() {
            printf 'install:%s\n' "$3" >>"${fixture}/events"
            [[ "${mode}" != failure ]] || return 7
            [[ "${mode}" != success ]] || printf '1.24.0\n' >"${fixture}/nginx"
        }

        fixture="${root}/configured"
        mkdir -p "${fixture}"
        printf '1.13.12\n' >"${fixture}/nginx"
        : >"${fixture}/events"
        mode=configured
        beginPackageInstallTransaction
        installPackageTracked nginx nginx || return 1
        endPackageInstallTransaction "${PADM_PACKAGE_TRANSACTION_STARTED}"
        [[ ! -s "${fixture}/events" && "$(<"${fixture}/nginx")" == 1.13.12 ]] || return 1

        for mode in failure unchanged success; do
            fixture="${root}/${mode}"
            mkdir -p "${fixture}"
            printf '1.13.12\n' >"${fixture}/nginx"
            : >"${fixture}/events"
            status=0
            (
                installTools 1 <<<y
                [[ -z "${PADM_INSTALLED_PACKAGES}${PADM_PACKAGE_TRANSACTION_ACTIVE}" ]] || exit 1
                printf 'completed\n' >>"${fixture}/events"
            ) || status=$?
            [[ -f "${fixture}/nginx" ]] || {
                printf '旧 Nginx 在更新 %s 后丢失\n' "${mode}" >&2
                return 1
            }
            ! grep -q '^remove:' "${fixture}/events" || return 1
            grep -qxF 'install:fixture-install nginx' "${fixture}/events" || return 1
            if [[ "${mode}" == success ]]; then
                [[ "${status}" == 0 && "$(<"${fixture}/nginx")" == 1.24.0 ]] || return 1
                [[ "$(<"${fixture}/events")" == $'install:fixture-install nginx\nboot:nginx\ncompleted' ]] || return 1
            else
                [[ "${status}" == 1 && "$(<"${fixture}/nginx")" == 1.13.12 ]] || return 1
                [[ "$(<"${fixture}/events")" == 'install:fixture-install nginx' ]] || return 1
            fi
        done

        fixture="${root}/apk"
        mkdir -p "${fixture}"
        printf '1.13.12\n' >"${fixture}/nginx"
        : >"${fixture}/events"
        packageManager=apk installType='fixture-apk add' mode=success
        beginPackageInstallTransaction
        installPackageTracked nginx --upgrade nginx || return 1
        endPackageInstallTransaction "${PADM_PACKAGE_TRANSACTION_STARTED}"
        [[ "$(<"${fixture}/events")" == 'install:fixture-apk add --upgrade nginx' &&
            "$(<"${fixture}/nginx")" == 1.24.0 ]] || return 1
    )

    (
        # ACME 安全检查先于任何安装副作用；准备失败仍通过包事务回滚退出。
        local events= selectCustomInstallType=,21, acmeSafe=false
        local release=alpine packageManager=apk upgrade=update rhelLike=false
        local PADM_PACKAGE_TRANSACTION_ACTIVE= PADM_INSTALLED_PACKAGES= PADM_PACKAGE_TRANSACTION_STARTED=
        padmAssertNativeInstallAllowed() { :; }
        acmeInstallTargetIsSafe() { [[ "${acmeSafe}" == true ]]; }
        beginPackageInstallTransaction() { events+=$'begin\n'; PADM_PACKAGE_TRANSACTION_ACTIVE=true; PADM_PACKAGE_TRANSACTION_STARTED=true; }
        command() { [[ "$*" != '-v nginx' ]] && builtin command "$@"; }
        collectMissingBasePackages() { local -n result=$1; result=(socat); }
        waitAptProcess() { :; }
        runWithTimeout() { :; }
        initInstallProgress() { :; }
        adapterInstallLogPath() { printf '%s' "${TMP_DIR}/acme-preflight-install.log"; }
        runPackageCommandWithProgress() { events+=$'update\n'; }
        installBasePackages() { events+=$'base\n'; }
        installOptionalPackageTracked() { :; }
        installNginxTools() { :; }
        installAcmeTool() { return 1; }
        failPackageInstallTransaction() { printf 'failed:%s\n%s' "$1" "${events}"; exit 1; }
        regressionExpectStatus 1 installTools 1 </dev/null
        [[ -z "${events}${PADM_PACKAGE_TRANSACTION_ACTIVE}${PADM_INSTALLED_PACKAGES}" ]]
        acmeSafe=true
        output=$(
            (installTools 1 </dev/null; printf 'unexpected-continue\n') || printf 'result:1\n'
        )
        [[ "${output}" == $'failed:acme.sh 工具准备失败\nbegin\nupdate\nbase\nresult:1' ]]
    )

    (
        # 工具就绪与安装目标安全分开；坏文件可重装，不安全路径不能开始写入。
        local HOME="${TMP_DIR}/install-acme-ready" component status=0
        local acmeDir="${HOME}/.acme.sh" events=
        mkdir -p "${acmeDir}/dnsapi"
        printf '#!/bin/sh\nexit 0\n' >"${acmeDir}/acme.sh"
        chmod 755 "${acmeDir}/acme.sh"
        printf 'provider\n' >"${acmeDir}/dnsapi/dns_cf.sh"
        printf 'provider\n' >"${acmeDir}/dnsapi/dns_ali.sh"
        beginPackageInstallTransaction() { printf 'install-started\n'; exit 73; }
        acmeInstallIsComplete
        installAcmeTool
        [[ -z "${events}" ]]
        chmod 644 "${acmeDir}/acme.sh"
        acmeInstallTargetIsSafe
        regressionExpectStatus 1 acmeInstallIsComplete
        output=$(installAcmeTool) || status=$?
        [[ "${status}" == 73 && "${output}" == install-started ]]
        chmod 755 "${acmeDir}/acme.sh"
        for component in acme.sh dnsapi/dns_cf.sh dnsapi/dns_ali.sh; do
            cp -p "${acmeDir}/${component}" "${acmeDir}/saved"
            : >"${acmeDir}/${component}"
            acmeInstallTargetIsSafe
            regressionExpectStatus 1 acmeInstallIsComplete
            mv "${acmeDir}/saved" "${acmeDir}/${component}"
        done
        chmod 777 "${acmeDir}/acme.sh"
        regressionExpectStatus 1 installAcmeTool
        [[ -z "${events}" ]]
        chmod 755 "${acmeDir}/acme.sh"
        printf "ACCOUNT_EMAIL='fixture@example.com'\n" >"${acmeDir}/saved-account"
        ln -s "${acmeDir}/saved-account" "${acmeDir}/account.conf"
        chmod 644 "${acmeDir}/acme.sh"
        regressionExpectStatus 1 installAcmeTool
        [[ -z "${events}" ]]
        chmod 755 "${acmeDir}/acme.sh"
        rm "${acmeDir}/account.conf"
        mv "${acmeDir}/dnsapi/dns_cf.sh" "${acmeDir}/saved"
        ln -s "${acmeDir}/saved" "${acmeDir}/dnsapi/dns_cf.sh"
        regressionExpectStatus 1 installAcmeTool
        [[ -z "${events}" ]]
        rm "${acmeDir}/dnsapi/dns_cf.sh"
        mv "${acmeDir}/saved" "${acmeDir}/dnsapi/dns_cf.sh"
        mv "${acmeDir}" "${HOME}/saved"
        ln -s "${HOME}/saved" "${acmeDir}"
        regressionExpectStatus 1 installAcmeTool
        [[ -z "${events}" ]]
    )

    (
        # dpkg 记录决定回滚所有权，只有配置完成的包才能跳过安装。
        local packageManager=apt installType=install-fixture
        local dpkgRoot="${TMP_DIR}/install-package-status" originalStatus
        local TMPDIR="${dpkgRoot}/tmp" PADM_INSTALLED_PACKAGES=
        local installCalls=0 configureCalls=0 configureCompletes=true install
        mkdir -p "${dpkgRoot}/updates" "${TMPDIR}"
        dpkg() { command /usr/bin/dpkg --admindir="${dpkgRoot}" "$@"; }
        dpkg-query() { command /usr/bin/dpkg-query --admindir="${dpkgRoot}" "$@"; }
        setFixturePackageStatus() {
            printf 'Package: fixture\nStatus: %s\nMaintainer: Fixture <fixture@example.com>\nArchitecture: all\nVersion: 1\nDescription: fixture\n' "$1" >"${dpkgRoot}/status"
        }
        adapterInstallLogPath() { printf '%s' "${TMPDIR}/install.log"; }
        adapterInstallLogRecoverPath() { printf '%s' "${TMPDIR}/recover.log"; }
        runPackageCommandWithProgress() {
            installCalls=$((installCalls + 1))
            setFixturePackageStatus 'install ok installed'
        }
        runWithTimeout() {
            configureCalls=$((configureCalls + 1))
            [[ "${configureCompletes}" != true ]] || setFixturePackageStatus 'install ok installed'
            return 0
        }
        pkill() { :; }

        for originalStatus in 'install ok installed' 'hold ok installed' \
            'deinstall ok config-files' 'install ok half-configured' 'install reinstreq installed'; do
            for install in installPackageTracked installOptionalPackageTracked; do
                setFixturePackageStatus "${originalStatus}"
                installCalls=0 PADM_INSTALLED_PACKAGES=
                packageInstalled fixture
                "${install}" "fixture" fixture
                if [[ "${originalStatus}" == *' ok installed' ]]; then
                    [[ "${installCalls}" == 0 ]]
                else
                    [[ "${installCalls}" == 1 ]] || {
                        printf 'dpkg record readiness mismatch: %s calls=%s\n' "${originalStatus}" "${installCalls}" >&2
                        return 1
                    }
                fi
                [[ -z "${PADM_INSTALLED_PACKAGES}" ]]
            done
        done

        : >"${dpkgRoot}/status"
        regressionExpectStatus 1 packageInstalled fixture
        installCalls=0 PADM_INSTALLED_PACKAGES=
        installPackageTracked "fixture" fixture
        [[ "${installCalls}" == 1 && "${PADM_INSTALLED_PACKAGES}" == ' fixture' ]]

        setFixturePackageStatus 'install ok half-configured'
        configureCalls=0
        recoverAptInstallAfterTimeout "fixture" fixture
        [[ "${configureCalls}" == 1 && "$(dpkg-query -W -f='${Status}' fixture)" == 'install ok installed' ]]

        setFixturePackageStatus 'install ok half-configured'
        configureCompletes=false configureCalls=0
        regressionExpectStatus 1 recoverAptInstallAfterTimeout "fixture" fixture
        [[ "${configureCalls}" == 1 ]]

        : >"${dpkgRoot}/status"
        configureCalls=0
        regressionExpectStatus 1 recoverAptInstallAfterTimeout "fixture" fixture
        [[ "${configureCalls}" == 0 ]]
    )

    (
        local core action expected status history
        local PADM_CORE_SWITCH_TRANSACTION_ACTIVE= geoStatus=0
        local statsCapability=supported reInstallXrayStatus=y reInstallSingBoxStatus=y
        lastInstallationConfig=
        readInstallType() { :; }
        progressCard() { :; }
        successCard() { :; }
        xrayInstalled() { return 0; }
        singBoxInstalled() { return 0; }
        singBoxV2rayApiCapability() { printf '%s' "${statsCapability}"; }
        singBoxConfigInstalled() { return 0; }
        coreXrayCurrentVersion() { printf 1.0.0; }
        getSingBoxCurrentVersion() { printf 1.0.0; }
        coreXrayInstallDir() { printf '%s' "${TMP_DIR}"; }
        ensureXrayGeoFiles() { printf 'geo\n'; return "${geoStatus}"; }
        coreLatestReleaseTag() { printf v1.0.1; }
        checkVersionNotEmpty() { [[ -n "$1" ]]; }
        installDownloadedXrayBinary() { printf 'upgrade\n'; }
        installDownloadedSingBoxBinary() { printf 'upgrade\n'; }
        for core in Xray SingBox; do
            action="install${core}"
            # EOF 和截断肯定输入不能准备 Geo、升级核心或继续配置。
            for answer in "" y yes; do
                output=$(
                    status=0
                    "${action}" 1 < <(printf '%s' "${answer}") || status=$?
                    printf 'result:%s\n' "${status}"
                )
                [[ "${output}" == result:1 ]]
            done
            for answer in "" n y Y yes YES true 1; do
                expected=
                [[ "${core}" == Xray ]] && expected+=$'geo\n'
                [[ "$(normalizeYesNo "${answer}")" == y ]] && expected+=$'upgrade\n'
                output=$(
                    "${action}" 1 <<<"${answer}" || exit 1
                    printf 'result:0\n'
                )
                [[ "${output}" == "${expected}result:0" ]]
            done
            lastInstallationConfig=true
            exec {inputFd}< <(printf 'next-parent-action\n')
            output=$("${action}" 1 <&"${inputFd}") || exit 1
            expected=
            [[ "${core}" != Xray ]] || expected=geo
            [[ "${output}" == "${expected}" ]]
            read -r -u "${inputFd}" nextInput
            [[ "${nextInput}" == next-parent-action ]]
            exec {inputFd}<&-
            # 完整重装跳过升级选择；即使重填参数或上次选择 y，也不改变版本。
            PADM_CORE_SWITCH_TRANSACTION_ACTIVE=true
            for history in "" true; do
                lastInstallationConfig=${history}
                exec {inputFd}< <(printf 'next-parent-action\n')
                output=$("${action}" 1 <&"${inputFd}") || exit 1
                [[ "${output}" == "${expected}" ]]
                read -r -u "${inputFd}" nextInput
                [[ "${nextInput}" == next-parent-action ]]
                exec {inputFd}<&-
            done
            PADM_CORE_SWITCH_TRANSACTION_ACTIVE= lastInstallationConfig=
        done
        PADM_CORE_SWITCH_TRANSACTION_ACTIVE=true
        statsCapability=unsupported
        [[ "$(installSingBox 1 </dev/null)" == upgrade ]]
        geoStatus=1
        output=$(installXray 1 </dev/null) && return 1
        [[ "${output}" == geo ]]
    )

    (
        # 自定义二进制可能与其它工具共用目录，清理只删除明确归属的核心文件。
        local root="${TMP_DIR}/core-custom-cleanup" branch failed=0
        local PADM_XRAY_BINARY="${root}/bin/xray" PADM_XRAY_CONF_DIR="${root}/xray-conf"
        local PADM_SINGBOX_BINARY="${root}/bin/sing-box"
        local PADM_SINGBOX_CONFIG_DIR="${root}/sing-box-conf/config"
        local PADM_SINGBOX_SYSTEMD_SERVICE_FILE="${root}/sing-box.service"
        local configPath= singBoxConfigPath= coreInstallType= ctlPath= realityStatus=
        mkdir -p "${root}/bin"
        printf 'keep\n' >"${root}/bin/other-tool"
        printf 'old-xray\n' >"${PADM_XRAY_BINARY}"
        handleXray() { return 0; }
        if ! cleanUp xrayDel || [[ -e "${PADM_XRAY_BINARY}" || ! -f "${root}/bin/other-tool" ]]; then
            printf '自定义 Xray 清理删除了共享目录或留下二进制\n' >&2
            failed=$((failed + 1))
        fi

        source "${PROJECT_ROOT}/shell/core/state.sh"
        singBoxRunning() { return 1; }
        coreStartupServiceEnabled() { return 1; }
        handleSingBox() { return 0; }
        systemctl() { return 0; }
        readPortHopping() { tuicPortHoppingStart=; tuicPortHoppingEnd=; }
        denyPort() { return 0; }
        refreshManagedProtocolSubscriptions() { return 0; }
        # 旧实现会清理固定系统目录；测试只隔离该边界，不触碰容器其它夹具。
        cleanCoreInstallDirectory() { return 0; }
        for branch in empty last; do
            singBoxConfigPath=
            printf 'keep\n' >"${root}/bin/other-tool"
            printf '#!/bin/sh\nexit 0\n' >"${PADM_SINGBOX_BINARY}"
            chmod 755 "${PADM_SINGBOX_BINARY}"
            printf 'old-cronet\n' >"${root}/bin/libcronet.so"
            printf 'old-unit\n' >"${PADM_SINGBOX_SYSTEMD_SERVICE_FILE}"
            if [[ "${branch}" == last ]]; then
                mkdir -p "${PADM_SINGBOX_CONFIG_DIR}"
                printf '{"inbounds":[{"type":"tuic","listen_port":26451}]}\n' \
                    >"${PADM_SINGBOX_CONFIG_DIR}/09_tuic_inbounds.json"
                cp "${PADM_SINGBOX_CONFIG_DIR}/09_tuic_inbounds.json" "${root}/sing-box-conf/config.json"
                readInstallType || return 1
            fi
            if ! unInstallSingBox tuic ||
                [[ -e "${PADM_SINGBOX_BINARY}" || -e "${root}/bin/libcronet.so" ||
                    ! -f "${root}/bin/other-tool" ]]; then
                printf '自定义 sing-box %s 清理没有按文件归属完成\n' "${branch}" >&2
                failed=$((failed + 1))
            fi
        done
        [[ "${failed}" == 0 ]]
    ) || return 1

    (
        # 清理旧核心前必须完整枚举；失败不能删除已列出的文件或报告成功。
        local root="${TMP_DIR}/install-clean-enumeration" failure operation status failed=0
        eval "$(awk '/^cleanDirectoryContent\(\)/ { capture=1 } capture { print } capture && /^}/ { exit }' \
            "${PROJECT_ROOT}/shell/core/runtime.sh")"
        # 本夹具只检验专用目录枚举，实际自定义目录归属由前一夹具检查。
        cleanCoreInstallFiles() { cleanCoreInstallDirectory "${root}" Xray; }
        handleXray() { return 0; }
        find() {
            if [[ "${failure}" == success ]]; then
                command find "$@"
            else
                if [[ "${failure}" == partial ]]; then
                    [[ "${*: -1}" != -print0 ]] && printf '%s\n' "${root}/first" ||
                        printf '%s\0' "${root}/first"
                fi
                return 7
            fi
        }
        mkdir -p "${root}"
        for operation in directory core; do
            for failure in zero partial; do
                printf 'old\n' >"${root}/first"
                printf 'old\n' >"${root}/second"
                status=0
                if [[ "${operation}" == directory ]]; then
                    cleanCoreInstallDirectory "${root}" Xray || status=$?
                else
                    cleanUp xrayDel || status=$?
                fi
                if [[ "${status}" == 0 || ! -f "${root}/first" || ! -f "${root}/second" ]]; then
                    printf 'cleanup enumeration escaped: %s %s status=%s\n' "${operation}" "${failure}" "${status}" >&2
                    failed=$((failed + 1))
                fi
            done
        done
        failure=success
        printf 'old\n' >"${root}/space name"
        printf 'old\n' >"${root}/"$'line\nname'
        cleanUp xrayDel || failed=$((failed + 1))
        [[ -z "$(command find "${root}" -mindepth 1 -maxdepth 1 -print)" ]] || failed=$((failed + 1))
        [[ "${failed}" == 0 ]]
    )
)

runRuntimeAndRealityRegression() {
    local oldCurrentClients="${currentClients:-}"
    local xhttpClients
    local realityGrpcClients
    local visionClients

    (
        # 真实入口不启用 pipefail，长度工具失败或输出异常不能放行下载。
        local root="${TMP_DIR}/runtime-download-count-failure" mode failure status failed=0
        set +o pipefail
        set +u
        mkdir -p "${root}"
        for mode in curl wget; do
            for failure in empty complete invalid; do
                (
                    command() {
                        if [[ "$1" == -v ]]; then
                            case "$2" in
                            curl) [[ "${mode}" == curl ]]; return ;;
                            wget) [[ "${mode}" == wget ]]; return ;;
                            esac
                        fi
                        builtin command "$@"
                    }
                    curl() {
                        local target=
                        while [[ $# -gt 0 ]]; do
                            if [[ "$1" == -o ]]; then target=$2; break; fi
                            shift
                        done
                        printf payload >"${target}"
                    }
                    wget() { printf payload; }
                    wc() {
                        case "${failure}" in
                        complete) command wc "$@" || return $? ;;
                        invalid) printf 'invalid\n'; return 0 ;;
                        esac
                        return 17
                    }
                    status=0
                    downloadUrlToFileBounded fixture "${root}/${mode}-${failure}" 16 10 || status=$?
                    if [[ "${status}" != 1 ]]; then
                        printf '下载长度校验失守: %s/%s status=%s\n' "${mode}" "${failure}" "${status}" >&2
                        return 1
                    fi
                ) || failed=$((failed + 1))
            done
        done
        [[ "${failed}" == 0 ]]
    )

    (
        # wget 持续收到数据时，下载仍必须遵守整次调用的时间预算。
        local root="${TMP_DIR}/download-total-time" downloadMode downloadStatus downloadStarted workerPid workerState
        local failed=0 downloadFailure=false budget
        mkdir -p "${root}"
        command() {
            [[ "$*" != "-v curl" ]] || return 1
            builtin command "$@"
        }
        wget() {
            local chunk
            [[ "${downloadFailure}" != true ]] || return 7
            printf '%s\n' "${BASHPID}" >"${root}/${downloadMode}.pid"
            trap '' TERM
            for ((chunk=0; chunk < 20; chunk++)); do
                printf x
                sleep 0.2
            done
        }
        for downloadMode in top nested; do
            downloadStatus=0
            downloadStarted=$(date +%s%N)
            if [[ "${downloadMode}" == nested ]]; then
                padmRunCancelableCommand downloadUrlToFileBounded fixture "${root}/${downloadMode}.out" 1024 1 || downloadStatus=$?
            else
                downloadUrlToFileBounded fixture "${root}/${downloadMode}.out" 1024 1 || downloadStatus=$?
            fi
            workerPid=$(<"${root}/${downloadMode}.pid")
            workerState=$(ps -o stat= -p "${workerPid}" 2>/dev/null || true)
            if [[ "${downloadStatus}" != 124 || "${workerState}" == *[RS]* ||
                $(( ($(date +%s%N) - downloadStarted) / 1000000 )) -ge 3800 ]]; then
                printf 'download budget escaped: %s status=%s state=%s\n' \
                    "${downloadMode}" "${downloadStatus}" "${workerState}" >&2
                failed=$((failed + 1))
                kill -KILL "${workerPid}" 2>/dev/null || true
            fi
        done
        downloadFailure=true
        regressionExpectStatus 1 downloadUrlToFileBounded fixture "${root}/failed.out" 1024 1
        for budget in 0 -1 bad 01 1000000000; do
            printf unchanged >"${root}/invalid.out"
            regressionExpectStatus 1 downloadUrlToFileBounded fixture "${root}/invalid.out" 1024 "${budget}"
            [[ "$(<"${root}/invalid.out")" == unchanged ]]
        done
        wget() { printf payload; }
        downloadUrlToFileBounded fixture "${root}/success.out" 1024
        [[ "$(<"${root}/success.out")" == payload ]]
        [[ "${failed}" == 0 ]]
    )

    (
        # 严格校验返回任意失败码时，不能把运行校验成功显示为严格校验通过。
        local root="${TMP_DIR}/xray-health-strict-status"
        local PADM_XRAY_BINARY="${root}/xray"
        local PADM_XRAY_CONF_DIR="${root}/conf"
        local TMPDIR="${root}"
        local REGRESSION_STATUS_CARD_LOG="${root}/cards.log"
        mkdir -p "${PADM_XRAY_CONF_DIR}"
        printf '{}\n' >"${PADM_XRAY_CONF_DIR}/config.json"
        printf '#!/usr/bin/env bash\n[[ "${XRAY_JSON_STRICT:-}" != true ]] || exit 23\nexit 0\n' >"${PADM_XRAY_BINARY}"
        chmod 755 "${PADM_XRAY_BINARY}"
        showXrayConfigHealthCheck
        grep -q '需关注.*严格检查未通过' "${REGRESSION_STATUS_CARD_LOG}"
        ! grep -q '严格检查: 通过' "${REGRESSION_STATUS_CARD_LOG}"
    )

    visionLink=$(serializeVlessRealityVisionLink "uuid-a" "node.example.com" "443" "www.microsoft.com" "pubkey" "pqv" "user-a")
    [[ "${visionLink}" == "vless://uuid-a@node.example.com:443?encryption=none&security=reality&pqv=pqv&type=tcp&sni=www.microsoft.com&fp=chrome&pbk=pubkey&sid=6ba85179e30d4fc2&flow=xtls-rprx-vision#user-a" ]]
    visionEncLink=$(serializeVlessRealityVisionLink "uuid-a" "node.example.com" "443" "www.microsoft.com" "pubkey" "pqv" "user-a" "mlkem768x25519plus.native.0rtt.test")
    [[ "${visionEncLink}" == "vless://uuid-a@node.example.com:443?encryption=mlkem768x25519plus.native.0rtt.test&security=reality&pqv=pqv&type=tcp&sni=www.microsoft.com&fp=chrome&pbk=pubkey&sid=6ba85179e30d4fc2&flow=xtls-rprx-vision#user-a" ]]
    visionLink=$(serializeVlessRealityVisionLink "uuid-a" "2001:db8::10" "443" "www.microsoft.com" "pubkey" "pqv" "user-a")
    [[ "${visionLink}" == "vless://uuid-a@[2001:db8::10]:443?encryption=none&security=reality&pqv=pqv&type=tcp&sni=www.microsoft.com&fp=chrome&pbk=pubkey&sid=6ba85179e30d4fc2&flow=xtls-rprx-vision#user-a" ]]
    grpcLink=$(serializeVlessRealityGrpcLink "uuid-a" "node.example.com" "8443" "www.microsoft.com" "pubkey" "" "user-a")
    [[ "${grpcLink}" == "vless://uuid-a@node.example.com:8443?encryption=none&security=reality&type=grpc&sni=www.microsoft.com&fp=chrome&pbk=pubkey&sid=6ba85179e30d4fc2&path=grpc&serviceName=grpc#user-a" ]]
    grpcLink=$(serializeVlessRealityGrpcLink "uuid-a" "2001:db8::10" "8443" "www.microsoft.com" "pubkey" "pqv" "user-a")
    [[ "${grpcLink}" == "vless://uuid-a@[2001:db8::10]:8443?encryption=none&security=reality&pqv=pqv&type=grpc&sni=www.microsoft.com&fp=chrome&pbk=pubkey&sid=6ba85179e30d4fc2&path=grpc&serviceName=grpc#user-a" ]]
    xhttpLink=$(serializeVlessRealityXHTTPLink "uuid-a" "cdn.example.com" "443" "www.microsoft.com" "/xHTTP" "pubkey" "user-a")
    [[ "${xhttpLink}" == "vless://uuid-a@cdn.example.com:443?encryption=none&security=reality&type=xhttp&sni=www.microsoft.com&host=www.microsoft.com&fp=chrome&path=/xHTTP&pbk=pubkey&sid=6ba85179e30d4fc2&support-x25519mlkem768=true#user-a" ]]
    xhttpLink=$(serializeVlessRealityXHTTPLink "uuid-a" "cdn.example.com" "443" "www.microsoft.com" "/custom" "pubkey" "user-a" none "front.example.com" "stream-one")
    [[ "${xhttpLink}" == "vless://uuid-a@cdn.example.com:443?encryption=none&security=reality&type=xhttp&sni=www.microsoft.com&host=front.example.com&fp=chrome&path=/custom&mode=stream-one&pbk=pubkey&sid=6ba85179e30d4fc2&support-x25519mlkem768=true#user-a" ]]
    xhttpLink=$(serializeVlessRealityXHTTPLink "uuid-a" "cdn.example.com" "443" "www.microsoft.com" "/custom" "pubkey" "user-a" none "front.example.com" "stream-one" "pqv")
    [[ "${xhttpLink}" == "vless://uuid-a@cdn.example.com:443?encryption=none&security=reality&pqv=pqv&type=xhttp&sni=www.microsoft.com&host=front.example.com&fp=chrome&path=/custom&mode=stream-one&pbk=pubkey&sid=6ba85179e30d4fc2&support-x25519mlkem768=true#user-a" ]]
    xhttpLink=$(serializeVlessRealityXHTTPLink "uuid-a" "2001:db8::10" "443" "www.microsoft.com" "/xHTTP" "pubkey" "user-a")
    [[ "${xhttpLink}" == "vless://uuid-a@[2001:db8::10]:443?encryption=none&security=reality&type=xhttp&sni=www.microsoft.com&host=www.microsoft.com&fp=chrome&path=/xHTTP&pbk=pubkey&sid=6ba85179e30d4fc2&support-x25519mlkem768=true#user-a" ]]
    realityEntryHost=
    currentHost=
    domain=2001:db8::30
    [[ "$(realityEntryHost)" == "2001:db8::30" ]]
    currentClients='[{"id":"uuid-a","email":"user-a"}]'
    xhttpClients=$(initXrayClients 2)
    jq -e '.[0].email == "user-a-VLESS_Reality_XHTTP" and (.[0].flow | not)' <<<"${xhttpClients}" >/dev/null
    realityGrpcClients=$(initXrayClients 26)
    jq -e '.[0].email == "user-a-vless_reality_grpc" and (.[0].flow | not)' <<<"${realityGrpcClients}" >/dev/null
    visionClients=$(initXrayClients 27)
    jq -e '.[0].email == "user-a-VLESS_TCP/TLS_Vision" and .[0].flow == "xtls-rprx-vision"' <<<"${visionClients}" >/dev/null
    currentClients="${oldCurrentClients}"
    domain=tls.example.com
    currentHost=
    collectTLSProfile
    [[ "${tlsCertDomain}" == "tls.example.com" ]]
    [[ "${tlsSNI}" == "tls.example.com" ]]
    protocolMeta 1 security | grep -qx reality
    protocolMeta 1 transport | grep -qx tcp
    protocolMeta 1 needs_reality | grep -qx 1
    ! protocolSelectionNeedsCertificate 1
    protocolSelectionNeedsCertificate 3
    protocolMeta 3 needs_udp | grep -qx 1
    protocolCapabilityMeta 1 transport | grep -qx tcp
    protocolCapabilityMeta 1 security | grep -qx reality

    parseInstallArgs --install-type custom --core xray --protocols 1 --domain node.example.com --reality-target www.microsoft.com:443 --reality-server-name www.microsoft.com --entry-host node.example.com --reuse-last no
    [[ "${AUTO_REALITY_TARGET}" == "www.microsoft.com:443" ]]
    [[ "${AUTO_REALITY_SERVER_NAME}" == "www.microsoft.com" ]]
    [[ "${AUTO_ENTRY_HOST}" == "node.example.com" ]]
    [[ "$(autoValueForKey reality_target)" == "www.microsoft.com:443" ]]
    [[ "$(autoValueForKey install_type)" == "5" ]]
    validateGitHubReleaseTag "v26.3.27"
    validateGitHubReleaseTag "202605082251"
    validateGitHubReleaseTag "release-2026.05.08"
    ! validateGitHubReleaseTag "../bad"
    ! validateGitHubReleaseTag "bad/tag"
    geoTmpDir="${TMP_DIR}/geo"
    mkdir -p "${geoTmpDir}"
    printf 'geoip' >"${geoTmpDir}/geoip.dat"
    printf 'geosite' >"${geoTmpDir}/geosite.dat"
    ensureXrayGeoFiles "${geoTmpDir}"
    [[ "$(<"${geoTmpDir}/geoip.dat")" == "geoip" ]]
    [[ "$(<"${geoTmpDir}/geosite.dat")" == "geosite" ]]
    printf 'v20260513' >"${geoTmpDir}/geo.version"
    [[ "$(xrayGeoDisplayVersion "${geoTmpDir}")" == "版本 v20260513" ]]
    rm -f "${geoTmpDir}/geo.version"
    [[ "$(xrayGeoDisplayVersion "${geoTmpDir}")" == 更新时间* || "$(xrayGeoDisplayVersion "${geoTmpDir}")" == "版本未知" ]]

    padmIsValidConnectAddress "example.org"
    padmIsValidConnectAddress "203.0.113.10"
    padmIsValidConnectAddress "2001:db8::1"
    ! padmIsValidConnectAddress "bad host"
    ! padmIsValidConnectAddress $'bad\nhost'
    ! padmIsValidConnectAddress "2001:::1"

    AUTO_REALITY_SERVER_NAME=
    parseRealityTargetInput "example.com"
    [[ "${realityTargetHost}" == "example.com" ]]
    [[ "${realityTargetPort}" == "443" ]]
    parseRealityTargetInput "example.org:8443"
    [[ "${realityTargetHost}" == "example.org" ]]
    [[ "${realityTargetPort}" == "8443" ]]
    ! parseRealityTargetInput $'bad","extra":"x:443'
    ! parseRealityTargetInput "bad host:443"
    AUTO_REALITY_SERVER_NAME=$'bad"\nname'
    ! parseRealityTargetInput "example.net:443"
    AUTO_REALITY_SERVER_NAME=www.example.net
    parseRealityTargetInput "example.net:443"
    [[ "${realitySNI}" == "www.example.net" ]]
    AUTO_ENTRY_HOST=$'bad\nentry'
    ! collectEntryProfile
    AUTO_ENTRY_HOST=entry.example.com
    collectEntryProfile
    [[ "${realityEntryHost}" == "entry.example.com" ]]
    AUTO_ENTRY_HOST=
    AUTO_REALITY_SERVER_NAME=
    parseRealityTargetInput "example.org:8443"
    ! parseRealityTargetInput "bad.example.org:70000"
    [[ "${realityTargetHost}" == "example.org" ]]
    [[ "${realityTargetPort}" == "8443" ]]
    [[ "${realitySNI}" == "example.org" ]]
    scoreLine=$(scoreRealityTargetFromTlsPing $'Pinging with SNI\nTLS Post-Quantum key exchange: X25519MLKEM768\nTLS version: TLS 1.3\nCertificate chain total length: 4096')
    [[ "$(printf '%s\n' "${scoreLine}" | awk -F'\t' '{print $1}')" == "A" ]]
    showRealityTargetQuality "runtime.example.com:443"
    [[ "$(realityTargetResultCount)" -ge "1" ]]
    cachedLine=$(awk -F'\t' '$1 == "runtime.example.com:443" {print; found=1; exit} END {exit found ? 0 : 1}' "${PADM_REALITY_TARGET_RESULTS_FILE}")
    [[ "$(realityTargetResultField "${cachedLine}" 6)" == "192.0.2.1" ]]
    [[ "$(realityTargetResultField "${cachedLine}" 7)" == "AS64500" ]]
    [[ "$(realityTargetResultField "${cachedLine}" 8)" == "ExampleNet" ]]
    [[ "$(realityTargetResultField "${cachedLine}" 9)" == "same_asn" ]]
    [[ "$(printf '%s\n' "${cachedLine}" | awk -F'\t' '{print $10}')" == "A" ]]
    grep -qxF "tls ping -ip 192.0.2.1 runtime.example.com:443" "${REALITY_TLS_PING_ARGS_FILE}"
    scoreLine=$(scoreRealityTargetFromTlsPing $'Pinging with SNI\nTLS Post-Quantum key exchange: X25519MLKEM768\nTLS version: TLS 1.3\nCertificate chain total length: 2048')
    [[ "$(printf '%s\n' "${scoreLine}" | awk -F'\t' '{print $1}')" == "B" ]]
    scoreLine=$(scoreRealityTargetFromTlsPing $'Pinging with SNI\nTLS version: TLS 1.3\nCertificate chain total length: 4096')
    [[ "$(printf '%s\n' "${scoreLine}" | awk -F'\t' '{print $1}')" == "C" ]]
    scoreLine=$(scoreRealityTargetFromTlsPing $'Pinging with SNI\nTLS version: TLS 1.2\nCertificate chain total length: 4096')
    [[ "$(printf '%s\n' "${scoreLine}" | awk -F'\t' '{print $1}')" == "FAIL" ]]
    scoreLine=$(scoreRealityTargetFromTlsPing $'Pinging without SNI\nTLS Post-Quantum key exchange: X25519MLKEM768\nTLS version: TLS 1.3\nCertificate chain total length: 4096\nPinging with SNI\nTLS version: TLS 1.3\nCertificate chain total length: 4096')
    [[ "$(printf '%s\n' "${scoreLine}" | awk -F'\t' '{print $1}')" == "C" ]]
    scoreLine=$(scoreRealityTargetFromTlsPing $'Pinging without SNI\nTLS Post-Quantum key exchange: X25519MLKEM768\nTLS version: TLS 1.3\nCertificate chain total length: 4096\nPinging with SNI\nTLS version: TLS 1.2\nCertificate chain total length: 4096')
    [[ "$(printf '%s\n' "${scoreLine}" | awk -F'\t' '{print $1}')" == "FAIL" ]]
}

runAutoInstallRealityRouteRegression() (
    local actions=
    local output=
    local oldCoreInstallType="${coreInstallType:-}"

    recordMenuAction() {
        actions+="$1"$'\n'
    }
    assertMenuAction() {
        grep -qxF "$1" <<<"${actions}"
    }

    parseInstallArgs --install-type reality --core xray --reality-target www.microsoft.com:443 --reality-server-name www.microsoft.com --reuse-last no
    AUTO_INSTALL_SUMMARY_SHOWN=
    selectInstallType=
    coreInstallType=

    uiStyle() { printf '%s' "$2"; }
    menuLine() { output+="$*"$'\n'; }
    menuMutedLine() { output+="$*"$'\n'; }
    menuSection() { :; }
    menuItem() { output+="$2 $3"$'\n'; }
    menuRecommendedItem() { output+="$2 $3"$'\n'; }
    menuDangerItem() { output+="$2 $3"$'\n'; }
    menuReturnItem() { output+="$2 ${3:-}"$'\n'; }
    statusCard() { recordMenuAction "statusCard:$1"; }
    successCard() { recordMenuAction "successCard:$1"; }
    runSubscriptionGroupSync() { recordMenuAction "runSubscriptionGroupSync:$*"; }
    errorCard() { recordMenuAction "errorCard:$1"; }
    showInstallStatus() { recordMenuAction showInstallStatus; }
    checkWgetShowProgress() { return 0; }
    mkdirTools() { recordMenuAction mkdirTools; return 0; }
    aliasInstall() { recordMenuAction aliasInstall; return 0; }
    getScriptVersion() { printf 'test\n'; }
    installXrayReality() { recordMenuAction installXrayReality; }
    installSingBoxReality() { recordMenuAction installSingBoxReality; }
    xrayCoreInstall() { recordMenuAction xrayCoreInstall; }
    singBoxInstall() { recordMenuAction singBoxInstall; }
    customXrayInstall() { recordMenuAction "customXrayInstall:$*"; }
    customSingBoxInstall() { recordMenuAction "customSingBoxInstall:$*"; }
    manageSubscription() { recordMenuAction manageSubscription; }
    protocolEntryMenu() { recordMenuAction protocolEntryMenu; }
    siteCertificateMenu() { recordMenuAction siteCertificateMenu; }
    routingAccessMenu() { recordMenuAction routingAccessMenu; }
    coreVersionManageMenu() { recordMenuAction coreVersionManageMenu; }
    systemScriptMenu() { recordMenuAction systemScriptMenu; }
    advancedDangerMenu() { recordMenuAction advancedDangerMenu; }

    menu

    assertMenuAction showInstallStatus
    assertMenuAction mkdirTools
    assertMenuAction aliasInstall
    assertMenuAction installXrayReality
    [[ "$(autoValueForKey main_menu)" == "1" ]]
    [[ "$(autoValueForKey install_type)" == "3" ]]
    [[ "$(autoValueForKey core)" == "1" ]]
    [[ "${selectInstallType}" == "3" ]]
    ! grep -qxF 'installSingBoxReality' <<<"${actions}"
    ! grep -qxF 'xrayCoreInstall' <<<"${actions}"
    ! grep -qxF 'singBoxInstall' <<<"${actions}"
    ! grep -q '^errorCard:' <<<"${actions}"
    coreInstallType="${oldCoreInstallType}"
)
