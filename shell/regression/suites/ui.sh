#!/usr/bin/env bash

runRegressionUiSmokeSuiteRoot() {
    local actions=
    local output=
    local oldCoreInstallType="${coreInstallType:-}"
    coreInstallType=
    recordMenuAction() {
        actions+="$1"$'\n'
    }
    assertMenuAction() {
        grep -qxF "$1" <<<"${actions}"
    }
    resetMenuActions() {
        actions=
    }
    eval "$(declare -f selectCoreInstall | sed '1s/^selectCoreInstall /originalSelectCoreInstall /')"
    eval "$(declare -f manageCDN | sed '1s/^manageCDN /originalManageCDN /')"
    eval "$(declare -f manageHysteria | sed '1s/^manageHysteria /originalManageHysteria /')"
    eval "$(declare -f manageTuic | sed '1s/^manageTuic /originalManageTuic /')"
    eval "$(declare -f addCorePort | sed '1s/^addCorePort /originalAddCorePort /')"
    eval "$(declare -f manageXHTTP | sed '1s/^manageXHTTP /originalManageXHTTP /')"
    eval "$(declare -f manageXHTTPNormal | sed '1s/^manageXHTTPNormal /originalManageXHTTPNormal /')"
    eval "$(declare -f manageXHTTPAdvanced | sed '1s/^manageXHTTPAdvanced /originalManageXHTTPAdvanced /')"
    eval "$(declare -f manageXHTTPExperiment | sed '1s/^manageXHTTPExperiment /originalManageXHTTPExperiment /')"
    eval "$(declare -f manageXHTTPPresets | sed '1s/^manageXHTTPPresets /originalManageXHTTPPresets /')"
    eval "$(declare -f manageXHTTPMode | sed '1s/^manageXHTTPMode /originalManageXHTTPMode /')"
    eval "$(declare -f manageXHTTPXmux | sed '1s/^manageXHTTPXmux /originalManageXHTTPXmux /')"
    eval "$(declare -f manageVlessEncryptionExperiment | sed '1s/^manageVlessEncryptionExperiment /originalManageVlessEncryptionExperiment /')"
    eval "$(declare -f manageTraditionalTlsFallback | sed '1s/^manageTraditionalTlsFallback /originalManageTraditionalTlsFallback /')"
    eval "$(declare -f manageTraditionalTlsStaticSite | sed '1s/^manageTraditionalTlsStaticSite /originalManageTraditionalTlsStaticSite /')"
    eval "$(declare -f manageTraditionalTlsRedirect | sed '1s/^manageTraditionalTlsRedirect /originalManageTraditionalTlsRedirect /')"
    eval "$(declare -f setTraditionalTlsAlpnManual | sed '1s/^setTraditionalTlsAlpnManual /originalSetTraditionalTlsAlpnManual /')"
    eval "$(declare -f bbrInstall | sed '1s/^bbrInstall /originalBbrInstall /')"
    eval "$(declare -f manageFail2ban | sed '1s/^manageFail2ban /originalManageFail2ban /')"
    menu() { recordMenuAction menu; }
    menuLine() { output+="$*"$'\n'; }
    menuItem() { output+="$2 ${3:-}"$'\n'; }
    menuRecommendedItem() { output+="$2 ${3:-}"$'\n'; }
    menuReturnItem() { output+="$2 ${3:-}"$'\n'; }
    statusCard() { recordMenuAction "statusCard:$1"; }
    errorCard() { recordMenuAction "errorCard:$1"; }
    successCard() { recordMenuAction "successCard:$1"; }
    autoRead() {
        local targetVar=$3
        local input=
        IFS= read -r input || {
            printf -v "${targetVar}" '%s' ""
            return 1
        }
        printf -v "${targetVar}" '%s' "${input}"
    }
    selectCoreInstall() { recordMenuAction selectCoreInstall; }
    manageXHTTP() { recordMenuAction manageXHTTP; }
    manageHysteria() { recordMenuAction manageHysteria; }
    manageTuic() { recordMenuAction manageTuic; }
    addCorePort() { recordMenuAction addCorePort; }
    manageCDN() { recordMenuAction manageCDN; }
    manageFail2ban() { recordMenuAction manageFail2ban; }
    updatePadm() { recordMenuAction "updatePadm:$*"; }
    showPadmScriptInstallStatus() { recordMenuAction showPadmScriptInstallStatus; }
    bbrInstall() { recordMenuAction bbrInstall; }

    installMenu <<<"6"
    assertMenuAction selectCoreInstall
    grep -q "推荐直连 Reality Vision" <<<"${output}"
    grep -q "使用服务器 IP 或自定义入口" <<<"${output}"

    (
        local menuRenderLog="${TMP_DIR}/core-select-menu-render.log"
        echoContent() { printf '%s\n' "$*" >>"${menuRenderLog}"; }
        xrayCoreInstall() { recordMenuAction xrayCoreInstall; }
        singBoxInstall() { recordMenuAction singBoxInstall; }
        selectInstallType=1
        : >"${menuRenderLog}"
        resetMenuActions
        originalSelectCoreInstall <<< $'bad\n1'
        assertMenuAction 'errorCard:选择错误'
        assertMenuAction xrayCoreInstall
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]
    )

    (
        local menuRenderLog="${TMP_DIR}/install-menu-render.log"
        echoContent() { printf '%s\n' "$*" >>"${menuRenderLog}"; }
        customXrayInstall() { recordMenuAction customXrayInstall; }
        customSingBoxInstall() { recordMenuAction customSingBoxInstall; }
        selectCoreInstall() { recordMenuAction selectCoreInstall; }
        : >"${menuRenderLog}"
        resetMenuActions
        installMenu <<< $'7\n0'
        assertMenuAction 'errorCard:选择错误'
        ! assertMenuAction customXrayInstall
        ! assertMenuAction customSingBoxInstall
        ! assertMenuAction selectCoreInstall
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]

        selectCoreInstall() { originalSelectCoreInstall; }
        : >"${menuRenderLog}"
        resetMenuActions
        installMenu <<< $'5\n\n0'
        [[ "$(grep -cF '安装与重装 ─' "${menuRenderLog}")" == 2 ]]
        [[ "$(grep -cF '选择核心 ─' "${menuRenderLog}")" == 1 ]]
        ! assertMenuAction 'errorCard:选择错误'
        ! assertMenuAction customXrayInstall
        ! assertMenuAction customSingBoxInstall
    )

    (
        local menuRenderLog="${TMP_DIR}/protocol-child-menu-render.log"
        local oldSingBoxConfigPath="${singBoxConfigPath:-}"
        echoContent() { printf '%s\n' "$*" >>"${menuRenderLog}"; }
        readInstallType() { :; }
        readInstallProtocolType() { :; }
        readConfigHostPathUUID() { :; }
        currentProtocolHas() { return 1; }
        currentProtocolHasAny() { return 1; }
        xrayProtocolName() { printf '2.VLESS Reality XHTTP'; }
        cdnCurrentAddress() { printf '未设置'; }
        singBoxConfigPath=

        : >"${menuRenderLog}"
        resetMenuActions
        originalManageCDN 1 <<< $'4\n0'
        assertMenuAction 'errorCard:选择错误'
        ! assertMenuAction protocolEntryMenu
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]

        : >"${menuRenderLog}"
        resetMenuActions
        coreInstallType=1
        originalAddCorePort 1 <<< $'4\n0'
        assertMenuAction 'errorCard:选择错误'
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]

        : >"${menuRenderLog}"
        resetMenuActions
        originalManageHysteria <<< $'2\n0'
        assertMenuAction 'errorCard:选择错误'
        ! assertMenuAction protocolEntryMenu
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]

        : >"${menuRenderLog}"
        resetMenuActions
        originalManageTuic <<< $'2\n0'
        assertMenuAction 'errorCard:选择错误'
        ! assertMenuAction protocolEntryMenu
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]

        : >"${menuRenderLog}"
        resetMenuActions
        manageTuicCongestionControl <<< $'4\n0'
        assertMenuAction 'errorCard:选择错误'
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]

        : >"${menuRenderLog}"
        resetMenuActions
        manageTuicAdvanced <<< $'5\n0'
        assertMenuAction 'errorCard:选择错误'
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]
        singBoxConfigPath="${oldSingBoxConfigPath}"
    )

    (
        local menuRenderLog="${TMP_DIR}/xhttp-menu-render.log"
        local oldCoreInstallType="${coreInstallType:-}"
        echoContent() { printf '%s\n' "$*" >>"${menuRenderLog}"; }
        readInstallType() { :; }
        readInstallProtocolType() { :; }
        local currentInstallProtocolType=,2,
        xhttpSettingsSummary() { :; }
        setXHTTPPreset() { recordMenuAction "setXHTTPPreset:$*"; }
        setXHTTPMode() { recordMenuAction "setXHTTPMode:$*"; }
        setXHTTPCustomXmux() { recordMenuAction setXHTTPCustomXmux; }
        setXHTTPPathHost() { recordMenuAction setXHTTPPathHost; }
        setXHTTPAdvancedParams() { recordMenuAction setXHTTPAdvancedParams; }
        setXHTTPRecommendedDefaults() { recordMenuAction setXHTTPRecommendedDefaults; }
        setXHTTPDownloadSettings() { recordMenuAction setXHTTPDownloadSettings; }
        disableXHTTPDownloadSettings() { recordMenuAction disableXHTTPDownloadSettings; }
        showXHTTPDiagnostic() { recordMenuAction showXHTTPDiagnostic; }
        protocolEntryMenu() { recordMenuAction protocolEntryMenu; }
        coreInstallType=1

        runMenuLoopSmoke() {
            local handler=$1
            local input=$2
            : >"${menuRenderLog}"
            resetMenuActions
            "${handler}" <<<"${input}"
            assertMenuAction 'errorCard:选择错误'
            [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]
        }
        runMenuLoopSmoke originalManageXHTTP $'6\n0'
        ! assertMenuAction protocolEntryMenu
        resetMenuActions
        originalManageXHTTP <<< $'5\n0'
        assertMenuAction showXHTTPDiagnostic
        runMenuLoopSmoke originalManageXHTTPNormal $'5\n0'
        runMenuLoopSmoke originalManageXHTTPAdvanced $'5\n0'
        runMenuLoopSmoke originalManageXHTTPExperiment $'3\n0'
        runMenuLoopSmoke originalManageXHTTPPresets $'6\n0'
        resetMenuActions
        originalManageXHTTPPresets <<< $'5\n0'
        assertMenuAction 'setXHTTPPreset:kernel'
        runMenuLoopSmoke originalManageXHTTPMode $'4\n0'
        runMenuLoopSmoke originalManageXHTTPXmux $'6\n0'
        coreInstallType="${oldCoreInstallType}"
    )

    (
        local menuRenderLog="${TMP_DIR}/legacy-menu-render.log"
        local oldCoreInstallType="${coreInstallType:-}"
        local oldNginxStaticPath="${nginxStaticPath:-}"
        echoContent() {
            [[ "$*" == *"┌─"* ]] && printf '%s\n' "$*" >>"${menuRenderLog}"
            return 0
        }
        readInstallType() { :; }
        readInstallProtocolType() { :; }
        currentProtocolHas() { return 0; }
        traditionalTlsFallbackAvailable() { return 0; }
        vlessEncryptionStateSummary() { :; }
        coreInstallType=1
        nginxStaticPath=/tmp

        runMenuLoopSmoke() {
            local handler=$1
            local input=$2
            : >"${menuRenderLog}"
            resetMenuActions
            "${handler}" 1 <<<"${input}"
            assertMenuAction 'errorCard:选择错误'
            [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]
        }
        runMenuLoopSmoke originalManageVlessEncryptionExperiment $'3\n0'
        runMenuLoopSmoke originalManageTraditionalTlsFallback $'7\n0'
        runMenuLoopSmoke originalManageTraditionalTlsStaticSite $'4\n0'
        runMenuLoopSmoke originalManageTraditionalTlsRedirect $'3\n0'
        runMenuLoopSmoke originalSetTraditionalTlsAlpnManual $'4\n0'
        coreInstallType="${oldCoreInstallType}"
        nginxStaticPath="${oldNginxStaticPath}"
    )

    (
        local menuRenderLog="${TMP_DIR}/bbr-menu-render.log"
        echoContent() { printf '%s\n' "$*" >>"${menuRenderLog}"; }
        : >"${menuRenderLog}"
        resetMenuActions
        originalBbrInstall <<< $'5\n0'
        assertMenuAction 'errorCard:选择错误'
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]
    )

    (
        local menuRenderLog="${TMP_DIR}/fail2ban-menu-render.log"
        echoContent() { printf '%s\n' "$*" >>"${menuRenderLog}"; }
        fail2banRoleText() { printf '未知'; }
        fail2banControlSurfaceText() { printf '未启用'; }
        fail2banCurrentProfileLabel() { printf '未配置'; }
        fail2banNginxScanStatusText() { printf '关闭'; }
        fail2banRecommendedProfileName() { printf 'sshd'; }
        : >"${menuRenderLog}"
        resetMenuActions
        originalManageFail2ban <<< $'9\n0'
        assertMenuAction 'errorCard:选择错误'
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]
    )

    (
        local menuRenderLog="${TMP_DIR}/top-level-menu-render.log"
        echoContent() { printf '%s\n' "$*" >>"${menuRenderLog}"; }
        updatePadm() { recordMenuAction updatePadm; }
        showPadmScriptInstallStatus() { recordMenuAction showPadmScriptInstallStatus; }
        manageFail2ban() { recordMenuAction manageFail2ban; }
        bbrInstall() { recordMenuAction bbrInstall; }
        unInstall() { recordMenuAction unInstall; }
        manageVlessEncryptionExperiment() { recordMenuAction manageVlessEncryptionExperiment; }
        : >"${menuRenderLog}"
        resetMenuActions
        systemScriptMenu <<< $'5\n0'
        assertMenuAction 'errorCard:选择错误'
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]
        : >"${menuRenderLog}"
        resetMenuActions
        advancedDangerMenu <<< $'3\n0'
        assertMenuAction 'errorCard:选择错误'
        ! assertMenuAction unInstall
        ! assertMenuAction manageVlessEncryptionExperiment
        [[ "$(wc -l <"${menuRenderLog}")" == "2" ]]
    )

    resetMenuActions
    coreStartupServiceEnabled() { return 1; }
    installXray() { recordMenuAction installXray; }
    installXrayService() { recordMenuAction installXrayService; }
    initXrayConfig() { recordMenuAction initXrayConfig; }
    cleanUp() { recordMenuAction cleanUp; }
    checkGFWStatue() { recordMenuAction checkGFWStatue; }
    showAccounts() { recordMenuAction showAccounts; }
    installTools() { recordMenuAction installTools; }
    readLastInstallationConfig() { recordMenuAction readLastInstallationConfig; }
    collectEntryProfile() { realityEntryHost=smoke.example.com; recordMenuAction collectEntryProfile; }
    # 安装输入由专门回归覆盖，菜单 smoke 不读取真实凭据和端口。
    prepareCoreInstallInputs() { recordMenuAction "prepareCoreInstallInputs:$*"; collectEntryProfile; }
    persistRealityEntryProfile() { recordMenuAction persistRealityEntryProfile; }
    unInstallSubscribe() { recordMenuAction unInstallSubscribe; }
    handleNginx() { recordMenuAction "handleNginx:$*"; }
    serviceQueueRestart() { recordMenuAction "serviceQueueRestart:$*"; }
    serviceQueueApply() { recordMenuAction serviceQueueApply; }
    subscriptionWireGuardControlEnabled() { return 0; }
    refreshSubscriptionWireGuardNginxControl() { recordMenuAction refreshSubscriptionWireGuardNginxControl; }
    installXrayReality
    ! grep -q '^handleNginx:' <<<"${actions}"
    ! assertMenuAction refreshSubscriptionWireGuardNginxControl
    assertMenuAction prepareCoreInstallInputs:xray
    assertMenuAction serviceQueueApply
    assertMenuAction persistRealityEntryProfile
    [[ "${actions}" == *$'serviceQueueApply\npersistRealityEntryProfile\ncheckGFWStatue\ncleanUp\nshowAccounts\n'* ]]

    resetMenuActions
    output=
    systemScriptMenu <<<"3"
    assertMenuAction manageFail2ban
    grep -q "Fail2ban 防护" <<<"${output}"
    resetMenuActions
    systemScriptMenu <<<"1"
    assertMenuAction 'updatePadm:1'
    resetMenuActions
    systemScriptMenu <<<"2"
    assertMenuAction showPadmScriptInstallStatus
    resetMenuActions
    systemScriptMenu <<<"4"
    assertMenuAction bbrInstall
    [[ "$(protocolMenuDescription 5)" == "推荐；sing-box / tcp / tls" ]]
    [[ "$(protocolMenuDescription 4)" == "推荐；sing-box / tcp / tls" ]]
    coreInstallType="${oldCoreInstallType}"
}

runUiLeafSelectorListRegression() {
    local orchestrationRoot=$1
    local selectorListFn=$2
    local defaultJobs=$3

    runFrameworkParallelRegressionSelectorListWithJobs \
        "${orchestrationRoot}" \
        "${selectorListFn}" \
        "${PADM_REGRESSION_UI_LEAF_PARALLEL_JOBS:-${PADM_REGRESSION_PARALLEL_JOBS:-${defaultJobs}}}"
}

listRegressionUiFullChildSelectors() {
    printf '%s\n' \
        ui-subscription-workflow \
        ui-full-subscription-main-entry \
        ui-full-subscription-main-publish-service \
        ui-full-subscription-main-publish-user \
        ui-full-subscription-main-publish-sync \
        ui-full-subscription-main-maintenance \
        ui-full-subscription-controlled \
        ui-full-core \
        ui-full-core-maintenance
}

listRegressionUiFullSubscriptionMainChildSelectors() {
    printf '%s\n' \
        ui-subscription-workflow \
        ui-full-subscription-main-entry \
        ui-full-subscription-main-publish-service \
        ui-full-subscription-main-publish-user \
        ui-full-subscription-main-publish-sync \
        ui-full-subscription-main-maintenance
}

listRegressionUiFullSubscriptionMainPublishChildSelectors() {
    printf '%s\n' \
        ui-full-subscription-main-publish-service \
        ui-full-subscription-main-publish-user \
        ui-full-subscription-main-publish-sync
}

listRegressionUiFullSubscriptionMainPublishUserChildSelectors() {
    printf '%s\n' \
        ui-full-subscription-main-publish-user-empty \
        ui-full-subscription-main-publish-user-create \
        ui-full-subscription-main-publish-user-inspect
}

listRegressionUiFullSubscriptionMainPublishSyncChildSelectors() {
    printf '%s\n' \
        ui-full-subscription-main-publish-sync-skip \
        ui-full-subscription-main-publish-sync-enable
}

listRegressionWireGuardMenuFlowChildSelectors() {
    printf '%s\n' \
        wireguard-menu-flow-bootstrap \
        wireguard-menu-flow-invite-receipt \
        wireguard-menu-flow-peer-add-update \
        wireguard-menu-flow-peer-rollback-apply \
        wireguard-menu-flow-peer-rollback-source \
        wireguard-menu-flow-peer-rollback-credential \
        wireguard-menu-flow-peer-source-control \
        wireguard-menu-flow-control-restore
}

listRegressionWireGuardMenuFlowPeerTransactionChildSelectors() {
    printf '%s\n' \
        wireguard-menu-flow-peer-add-update \
        wireguard-menu-flow-peer-rollback \
        wireguard-menu-flow-peer-source-control
}

listRegressionWireGuardMenuFlowPeerRollbackChildSelectors() {
    printf '%s\n' \
        wireguard-menu-flow-peer-rollback-apply \
        wireguard-menu-flow-peer-rollback-source \
        wireguard-menu-flow-peer-rollback-credential
}

listRegressionWireGuardMenuFlowPeerRollbackApplyChildSelectors() {
    printf '%s\n' \
        wireguard-menu-flow-peer-rollback-apply-service \
        wireguard-menu-flow-peer-rollback-apply-restore
}

listRegressionWireGuardMenuFlowPeerRollbackCredentialChildSelectors() {
    printf '%s\n' \
        wireguard-menu-flow-peer-rollback-credential-write \
        wireguard-menu-flow-peer-rollback-credential-groups-restore
}

listRegressionWireGuardMenuFlowPeerSourceControlChildSelectors() {
    printf '%s\n' \
        wireguard-menu-flow-peer-source-control-toggle \
        wireguard-menu-flow-peer-source-control-status
}

listRegressionUiChildSelectors() {
    printf '%s\n' \
        ui-subscription-workflow \
        ui-full-subscription-main-publish-sync-enable \
        wireguard-menu-flow-peer-rollback-apply-service \
        wireguard-menu-flow-peer-rollback-credential-write \
        wireguard-menu-flow-peer-rollback-source \
        ui-full-subscription-main-publish-sync-skip \
        wireguard-menu-flow-peer-rollback-apply-restore \
        wireguard-menu-flow-peer-rollback-credential-groups-restore \
        ui-full-subscription-main-publish-user-inspect \
        wireguard-menu-flow-peer-source-control-toggle \
        ui-full-subscription-main-publish-user-create \
        ui-full-subscription-main-publish-service \
        wireguard-menu-flow-peer-add-update \
        wireguard-menu-flow-peer-source-control-status \
        ui-full-subscription-main-publish-user-empty \
        ui-full-subscription-main-maintenance \
        wireguard-menu-flow-control-restore \
        wireguard-menu-flow-bootstrap \
        wireguard-menu-flow-invite-receipt \
        ui-full-subscription-main-entry \
        ui-full-subscription-controlled \
        ui-full-core \
        ui-full-core-maintenance \
        ui-smoke \
        wireguard-restore-runner
}

listRegressionUiAllProfileChildSelectors() {
    printf '%s\n' \
        ui-subscription-workflow \
        wireguard-menu-flow-peer-rollback-credential \
        wireguard-menu-flow-peer-rollback-apply \
        wireguard-menu-flow-peer-rollback-source \
        wireguard-menu-flow-bootstrap \
        wireguard-menu-flow-invite-receipt \
        wireguard-menu-flow-peer-add-update \
        wireguard-menu-flow-peer-source-control \
        wireguard-menu-flow-control-restore \
        ui-full-subscription-main-publish-sync \
        ui-full-subscription-main-maintenance \
        ui-full-subscription-main-publish-user \
        ui-full-subscription-controlled \
        ui-full-subscription-main-publish-service \
        ui-smoke \
        ui-full-subscription-main-entry \
        ui-full-core \
        ui-full-core-maintenance \
        wireguard-restore-runner
}

runRegressionUiSuiteRoot() {
    if [[ "${PADM_REGRESSION_UI_RESOURCE_PROFILE:-}" == "all" ]]; then
        runFrameworkParallelRegressionSelectorList "${TMP_DIR}/ui-parallel-${BASHPID:-$$}" \
            listRegressionUiAllProfileChildSelectors
        return
    fi

    runFrameworkParallelRegressionSelectorList "${TMP_DIR}/ui-parallel-${BASHPID:-$$}" \
        listRegressionUiChildSelectors
}

listRegressionUiSubscriptionDraftChildSelectors() {
    printf '%s\n' \
        ui-subscription-workflow-draft-editing \
        ui-subscription-workflow-draft-recovery \
        ui-subscription-workflow-draft-conflicts \
        ui-subscription-workflow-draft-validation
}

listRegressionUiSubscriptionWorkflowChildSelectors() {
    printf '%s\n' ui-subscription-workflow-core ui-subscription-workflow-batch
    listRegressionUiSubscriptionDraftChildSelectors
}

listRegressionUiSubscriptionWorkflowFocusedChildSelectors() {
    printf '%s\n' \
        ui-subscription-workflow-core \
        ui-subscription-workflow-batch \
        ui-subscription-workflow-draft-recovery
}

registerRegressionFunctionLeaf ui-smoke runRegressionUiSmokeSuiteRoot
registerRegressionFunctionLeaf ui-subscription-workflow-core runSubscriptionMenuWorkflowCoreRegression
registerRegressionFunctionLeaf ui-subscription-workflow-draft-validation runSubscriptionMenuDraftRegression validation
registerRegressionFunctionLeaf ui-subscription-workflow-draft-editing runSubscriptionMenuDraftRegression editing
registerRegressionFunctionLeaf ui-subscription-workflow-draft-conflicts runSubscriptionMenuDraftRegression conflicts
registerRegressionFunctionLeaf ui-subscription-workflow-draft-recovery runSubscriptionMenuDraftRegression recovery
registerRegressionFunctionLeaf ui-subscription-workflow-batch runSubscriptionMenuBatchRegression
registerRegressionParallelSelectorList ui-subscription-workflow-draft runFrameworkParallelRegressionSelectorListWithJobs \
    "${TMP_DIR}/ui-subscription-draft-parallel-${BASHPID:-$$}" listRegressionUiSubscriptionDraftChildSelectors 4
registerRegressionParallelSelectorList ui-subscription-workflow-focused runFrameworkParallelRegressionSelectorListWithJobs \
    "${TMP_DIR}/ui-subscription-workflow-focused-parallel-${BASHPID:-$$}" \
    listRegressionUiSubscriptionWorkflowFocusedChildSelectors 3
registerRegressionParallelSelectorList ui-subscription-workflow runFrameworkParallelRegressionSelectorListWithJobs \
    "${TMP_DIR}/ui-subscription-workflow-parallel-${BASHPID:-$$}" listRegressionUiSubscriptionWorkflowChildSelectors 4
registerRegressionFunctionLeaf ui-full-core runMenuSmokeRegression core
registerRegressionFunctionLeaf ui-full-subscription-main-entry runMenuSmokeRegression subscription-main-entry
registerRegressionFunctionLeaf ui-full-subscription-main-publish-service runMenuSmokeRegression subscription-main-publish-service
registerRegressionFunctionLeaf ui-full-subscription-main-publish-user-empty runMenuSmokeRegression subscription-main-publish-user-empty
registerRegressionFunctionLeaf ui-full-subscription-main-publish-user-create runMenuSmokeRegression subscription-main-publish-user-create
registerRegressionFunctionLeaf ui-full-subscription-main-publish-user-inspect runMenuSmokeRegression subscription-main-publish-user-inspect
registerRegressionFunctionLeaf ui-full-subscription-main-publish-sync-skip runMenuSmokeRegression subscription-main-publish-sync-skip
registerRegressionFunctionLeaf ui-full-subscription-main-publish-sync-enable runMenuSmokeRegression subscription-main-publish-sync-enable
registerRegressionFunctionLeaf ui-full-subscription-main-maintenance runMenuSmokeRegression subscription-main-maintenance
registerRegressionFunctionLeaf ui-full-subscription-controlled runMenuSmokeRegression subscription-controlled
registerRegressionFunctionLeaf ui-full-core-maintenance runMenuSmokeRegression core-maintenance
registerRegressionFunctionLeaf wireguard-menu-flow-bootstrap runSubscriptionWireGuardMenuFlowBootstrapRegression
registerRegressionFunctionLeaf wireguard-menu-flow-invite-receipt runSubscriptionWireGuardInviteReceiptRegression
registerRegressionFunctionLeaf wireguard-menu-flow-peer-add-update runSubscriptionWireGuardMenuFlowRegression peer-add-update
registerRegressionFunctionLeaf wireguard-menu-flow-peer-rollback-apply-service runSubscriptionWireGuardMenuFlowRegression peer-rollback-apply-service
registerRegressionFunctionLeaf wireguard-menu-flow-peer-rollback-apply-restore runSubscriptionWireGuardMenuFlowRegression peer-rollback-apply-restore
registerRegressionFunctionLeaf wireguard-menu-flow-peer-rollback-source runSubscriptionWireGuardMenuFlowRegression peer-rollback-source
registerRegressionFunctionLeaf wireguard-menu-flow-peer-rollback-credential-write runSubscriptionWireGuardMenuFlowRegression peer-rollback-credential-write
registerRegressionFunctionLeaf wireguard-menu-flow-peer-rollback-credential-groups-restore runSubscriptionWireGuardMenuFlowRegression peer-rollback-credential-groups-restore
registerRegressionFunctionLeaf wireguard-menu-flow-peer-source-control-toggle runSubscriptionWireGuardMenuFlowRegression peer-source-control-toggle
registerRegressionFunctionLeaf wireguard-menu-flow-peer-source-control-status runSubscriptionWireGuardMenuFlowRegression peer-source-control-status
registerRegressionFunctionLeaf wireguard-menu-flow-control-restore runSubscriptionWireGuardMenuFlowRegression control-restore
registerRegressionFunctionLeaf wireguard-restore-runner runSubscriptionWireGuardRestoreRunnerRegression

registerRegressionParallelSelectorList ui-full runFrameworkParallelRegressionSelectorList \
    "${TMP_DIR}/ui-full-parallel-${BASHPID:-$$}" listRegressionUiFullChildSelectors
registerRegressionParallelSelectorList ui-full-subscription-main runFrameworkParallelRegressionSelectorList \
    "${TMP_DIR}/ui-full-subscription-main-parallel-${BASHPID:-$$}" listRegressionUiFullSubscriptionMainChildSelectors
registerRegressionParallelSelectorList ui-full-subscription-main-publish runFrameworkParallelRegressionSelectorList \
    "${TMP_DIR}/ui-full-subscription-main-publish-parallel-${BASHPID:-$$}" listRegressionUiFullSubscriptionMainPublishChildSelectors
registerRegressionParallelSelectorList ui-full-subscription-main-publish-user runUiLeafSelectorListRegression \
    "${TMP_DIR}/ui-full-subscription-main-publish-user-parallel-${BASHPID:-$$}" listRegressionUiFullSubscriptionMainPublishUserChildSelectors 3
registerRegressionParallelSelectorList ui-full-subscription-main-publish-sync runUiLeafSelectorListRegression \
    "${TMP_DIR}/ui-full-subscription-main-publish-sync-parallel-${BASHPID:-$$}" listRegressionUiFullSubscriptionMainPublishSyncChildSelectors 2
registerRegressionParallelSelectorList wireguard-menu-flow runFrameworkParallelRegressionSelectorList \
    "${TMP_DIR}/wireguard-menu-flow-parallel-${BASHPID:-$$}" listRegressionWireGuardMenuFlowChildSelectors
registerRegressionParallelSelectorList wireguard-menu-flow-peer-transaction runFrameworkParallelRegressionSelectorList \
    "${TMP_DIR}/wireguard-menu-flow-peer-transaction-parallel-${BASHPID:-$$}" listRegressionWireGuardMenuFlowPeerTransactionChildSelectors
registerRegressionParallelSelectorList wireguard-menu-flow-peer-rollback runFrameworkParallelRegressionSelectorList \
    "${TMP_DIR}/wireguard-menu-flow-peer-rollback-parallel-${BASHPID:-$$}" listRegressionWireGuardMenuFlowPeerRollbackChildSelectors
registerRegressionParallelSelectorList wireguard-menu-flow-peer-rollback-apply runUiLeafSelectorListRegression \
    "${TMP_DIR}/wireguard-menu-flow-peer-rollback-apply-parallel-${BASHPID:-$$}" listRegressionWireGuardMenuFlowPeerRollbackApplyChildSelectors 2
registerRegressionParallelSelectorList wireguard-menu-flow-peer-rollback-credential runUiLeafSelectorListRegression \
    "${TMP_DIR}/wireguard-menu-flow-peer-rollback-credential-parallel-${BASHPID:-$$}" listRegressionWireGuardMenuFlowPeerRollbackCredentialChildSelectors 2
registerRegressionParallelSelectorList wireguard-menu-flow-peer-source-control runUiLeafSelectorListRegression \
    "${TMP_DIR}/wireguard-menu-flow-peer-source-control-parallel-${BASHPID:-$$}" listRegressionWireGuardMenuFlowPeerSourceControlChildSelectors 3

registerRegressionAggregateRunner parallel ui runRegressionUiSuiteRoot \
    $(listRegressionUiChildSelectors)
