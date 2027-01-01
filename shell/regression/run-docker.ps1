#requires -Version 7.3
[CmdletBinding()]
param(
    [ValidatePattern('^[a-z0-9][a-z0-9-]*$')]
    [string]$Selector = 'fast',
    [ValidateRange(1, 8)]
    [int]$Jobs,
    [string]$XrayImage,
    [string]$SingBoxImage,
    [ValidateSet('rollback-repeat', 'natural-renewal', 'xhttp-samples')]
    [string]$Scenario,
    [switch]$Rebuild,
    [switch]$ForceRun
)

$ErrorActionPreference = 'Stop'
$scenarioEnvironment = @()
if ($Scenario) {
    $scenarioKey = switch ("$Selector/$Scenario") {
        'docker-reality-stream-cli-real/rollback-repeat' { 'PADM_TEST_REALITY_REPEAT' }
        'docker-webroot-recovery-real/natural-renewal' { 'PADM_TEST_ACME_NATURAL' }
        'docker-xhttp-benchmark/xhttp-samples' { 'PADM_TEST_XHTTP_SAMPLES' }
        default { throw "Scenario $Scenario is not supported for $Selector." }
    }
    $scenarioEnvironment = @('--env', "$scenarioKey=1")
}
if ($SingBoxImage -and $Selector -notin @('docker-routing-warp-real', 'docker-tun-real')) {
    throw "sing-box image override is not supported for $Selector."
}
if ($XrayImage -and $Selector -notin @('docker-cdn-entries-real', 'docker-http-relay-real', 'docker-routing-socks5-real',
    'docker-entry-port-alias-real', 'docker-reality-monitor-handshake-real', 'docker-vless-encryption-real',
    'docker-xhttp-real', 'docker-xhttp-front-real', 'docker-xhttp-benchmark',
    'docker-reality-stream-cli-real', 'docker-reality-stream-xhttp-cli-real')) {
    throw "Xray image override is not supported for $Selector."
}
$contractRegression = $Selector -in @('docker-contracts', 'docker-contracts-full')
$fullRegression = $contractRegression -or $Selector -in @('all', 'ci', 'ci-pr')
$memoryWorkspace = $contractRegression
if (-not $PSBoundParameters.ContainsKey('Jobs')) {
    $Jobs = if ($contractRegression) { 6 } elseif ($fullRegression) { 3 } else { 2 }
}
if ($Jobs -gt 4 -and -not $contractRegression) {
    throw 'Only docker-contracts and docker-contracts-full support more than 4 jobs.'
}
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$git = 'C:\Program Files\Git\cmd\git.exe'
$tar = Join-Path $env:SystemRoot 'System32\tar.exe'
$docker = (Get-Command docker -ErrorAction Stop).Source
$image = 'padm-regression:local'
$platform = & $docker version --format '{{.Server.Os}}/{{.Server.Arch}}'
if ($LASTEXITCODE -ne 0) { throw 'Docker Linux engine is unavailable.' }
if ($platform -notmatch '^linux/(amd64|arm64)$') { throw "Unsupported Docker platform: $platform" }
if ($Selector -in @('ci', 'ci-pr') -and $Jobs -lt 2) { throw 'CI selectors require 2 to 4 jobs.' }
$containerDirectory = Join-Path $PSScriptRoot 'container'

$runId = [guid]::NewGuid().ToString('N')
$runDir = Join-Path $root ".tmp-regression-docker-$runId"
New-Item -ItemType Directory -Path $runDir | Out-Null
$manifest = Join-Path $runDir 'files.list'
$snapshot = Join-Path $runDir 'source.tar'
$log = Join-Path $runDir 'regression.log'

# Git 只列路径；归档读取当前文件，保留未提交改动和未忽略的新文件。
$listed = & $git -C $root ls-files --cached --others --exclude-standard -z
if ($LASTEXITCODE -ne 0) { throw 'Cannot list current workspace files.' }
$files = @(
    ([string]::Join("`n", @($listed)) -split "`0") |
        Where-Object {
            $_ -and $_ -notmatch '(^|/)\.tmp-[^/]*(/|$)' -and
            [IO.File]::Exists([IO.Path]::Combine($root, $_))
        } | Sort-Object -Unique
)
if ($files.Count -eq 0) { throw 'The source snapshot is empty.' }
[IO.File]::WriteAllText($manifest, ($files -join "`0") + "`0", [Text.UTF8Encoding]::new($false))
# 二进制流兼容 PowerShell 7.3，避免归档器把输出文件误识别为输入。
$archiveStart = [Diagnostics.ProcessStartInfo]::new($tar)
$archiveStart.UseShellExecute = $false
$archiveStart.RedirectStandardOutput = $true
foreach ($argument in @('-cf', '-', '-C', $root, '--null', '-T', $manifest)) {
    $archiveStart.ArgumentList.Add($argument)
}
$archiveProcess = [Diagnostics.Process]::Start($archiveStart)
try {
    $archiveOutput = [IO.File]::Create($snapshot)
    try { $archiveProcess.StandardOutput.BaseStream.CopyTo($archiveOutput) }
    finally { $archiveOutput.Dispose() }
    $archiveProcess.WaitForExit()
    if ($archiveProcess.ExitCode -ne 0) { throw 'Source snapshot creation failed.' }
}
catch {
    if (-not $archiveProcess.HasExited) {
        $archiveProcess.Kill()
        $archiveProcess.WaitForExit()
    }
    throw
}
finally { $archiveProcess.Dispose() }
$archivedFiles = @(& $tar -tf $snapshot)
if ($LASTEXITCODE -ne 0 -or $archivedFiles.Count -ne $files.Count -or
    (Compare-Object -ReferenceObject $files -DifferenceObject $archivedFiles -CaseSensitive)) {
    throw 'Source snapshot does not match the workspace file list.'
}

$userKey = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$commonDirectory = & $git -C $root rev-parse --path-format=absolute --git-common-dir
if ($LASTEXITCODE -ne 0) { throw 'Cannot locate the shared repository directory.' }
$commonDirectory = [IO.Path]::GetFullPath($commonDirectory)
$repositoryKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
    [Text.Encoding]::UTF8.GetBytes($commonDirectory.ToLowerInvariant())
)).Substring(0, 16)
$queueKey = "$userKey-$repositoryKey"
$sharedDirectory = Join-Path (Split-Path $commonDirectory -Parent) ".tmp-regression-shared-$userKey"
New-Item -ItemType Directory -Path $sharedDirectory -Force | Out-Null
$pendingPath = Join-Path $sharedDirectory "$runId.pending"
$pendingStream = $null
$mutexPrefix = "Global\padm-regression-$queueKey"
$queueGuard = [Threading.Mutex]::new($false, "$mutexPrefix-queue-guard")
$buildGuard = [Threading.Mutex]::new($false, "Global\padm-regression-$userKey-build")
$slotMutexes = @(
    [Threading.Mutex]::new($false, "$mutexPrefix-slot-1")
    [Threading.Mutex]::new($false, "$mutexPrefix-slot-2")
    [Threading.Mutex]::new($false, "$mutexPrefix-slot-3")
)
$requiredSlots = if ($fullRegression) { 2 } else { 1 }
$heldSlots = @()
$slotLabels = @('--label', "padm.regression.queue=$queueKey")
$buildHeld = $false
$queueMessageShown = $false

function Wait-NamedMutex {
    param([Threading.Mutex]$Mutex)
    do {
        try { $entered = $Mutex.WaitOne(200) }
        catch [Threading.AbandonedMutexException] {
            # 放弃的互斥锁已交给当前进程，继续接管。
            return
        }
    } while (-not $entered)
}

function Try-EnterNamedMutex {
    param([Threading.Mutex]$Mutex)
    try {
        return $Mutex.WaitOne(0)
    }
    catch [Threading.AbandonedMutexException] {
        return $true
    }
}

function Get-TextHash {
    param([string]$Text)
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text)))
}

function Get-SnapshotContentHash {
    Add-Type -AssemblyName System.Formats.Tar
    $stream = [IO.File]::OpenRead($snapshot)
    $reader = [System.Formats.Tar.TarReader]::new($stream)
    $entries = [Collections.Generic.List[string]]::new()
    try {
        while ($entry = $reader.GetNextEntry()) {
            $hash = if ($entry.DataStream) {
                [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($entry.DataStream))
            } else { '' }
            $entries.Add((@($entry.Name, [int]$entry.Mode, [string]$entry.EntryType, $entry.LinkName, $hash) |
                ConvertTo-Json -Compress))
        }
    }
    finally { $reader.Dispose(); $stream.Dispose() }
    # 内容、路径、类型和权限都参与匹配，忽略不影响测试的归档时间戳。
    $entries.Sort([StringComparer]::Ordinal)
    return Get-TextHash ($entries -join "`n")
}

function Test-PendingFullRegression {
    foreach ($file in Get-ChildItem -LiteralPath $sharedDirectory -Filter '*.pending') {
        try {
            $probe = [IO.File]::Open($file.FullName, 'Open', 'ReadWrite', 'None')
        }
        catch [IO.IOException] { return $true }
        $probe.Dispose()
        Remove-Item -LiteralPath $file.FullName
    }
    return $false
}

function Enter-RegressionSlots {
    if ($fullRegression) {
        Wait-NamedMutex $queueGuard
        try {
            $script:pendingStream = [IO.File]::Open($pendingPath, 'CreateNew', 'Write', 'None')
        }
        finally { $queueGuard.ReleaseMutex() }
    }
    # ponytail: 完整回归优先排空槽位；同类任务不保证 FIFO，需要严格顺序再加票号。
    while ($true) {
        $granted = $false
        $guardHeld = $false
        $acquired = @()
        try {
            Wait-NamedMutex $queueGuard
            $guardHeld = $true
            if ($fullRegression -or -not (Test-PendingFullRegression)) {
                for ($index = 0; $index -lt $slotMutexes.Count; $index++) {
                    if (Try-EnterNamedMutex $slotMutexes[$index]) {
                        $acquired += $index
                        if ($acquired.Count -eq $requiredSlots) { break }
                    }
                }
            }
            if ($acquired.Count -eq $requiredSlots) {
                $script:heldSlots = $acquired
                $granted = $true
                foreach ($index in $acquired) {
                    $label = "padm.regression.slot-$($index + 1)=true"
                    $script:slotLabels += @('--label', $label)
                    $orphans = @(& $docker ps -aq --filter "label=padm.regression.queue=$queueKey" --filter "label=$label")
                    if ($LASTEXITCODE -ne 0) { throw 'Cannot check abandoned regression containers.' }
                    if ($orphans.Count) {
                        Write-Host "Regression queue: cleaning abandoned container(s): $($orphans -join ', ')"
                        & $docker rm --force --volumes @orphans
                        if ($LASTEXITCODE -ne 0) { throw 'Abandoned regression container cleanup failed.' }
                    }
                }
                if ($pendingStream) {
                    $pendingStream.Dispose()
                    $script:pendingStream = $null
                    Remove-Item -LiteralPath $pendingPath
                }
                return
            }
        }
        finally {
            if (-not $granted) {
                foreach ($index in $acquired) { $slotMutexes[$index].ReleaseMutex() }
            }
            if ($guardHeld) { $queueGuard.ReleaseMutex() }
        }
        if (-not $script:queueMessageShown) {
            Write-Host "Regression queue: waiting for $requiredSlots slot(s)..."
            $script:queueMessageShown = $true
        }
        Start-Sleep -Milliseconds 200
    }
}

$containerContext = Get-ChildItem -LiteralPath $containerDirectory -File -Recurse -Force |
    Sort-Object FullName | ForEach-Object {
    "$([IO.Path]::GetRelativePath($containerDirectory, $_.FullName))`n$((Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash)"
}
$containerContextHash = Get-TextHash ($containerContext -join "`n")
$contextImage = "$image-$($containerContextHash.ToLowerInvariant())"
$buildArgs = @(
    'build', '--load', '--platform', $platform, '--tag', $image, '--tag', $contextImage,
    '--label', "padm.regression.tools-context-sha256=$containerContextHash"
)
if ($Rebuild) { $buildArgs += '--no-cache' }

$container = $null
$exitCode = 1
$successful = $false
$watch = [Diagnostics.Stopwatch]::new()
$queueWatch = [Diagnostics.Stopwatch]::StartNew()
try {
    Enter-RegressionSlots
    $queueWatch.Stop()
    Wait-NamedMutex $buildGuard
    $buildHeld = $true
    try {
        $imageInfo = $null
        if (-not $Rebuild) {
            # 按工具内容保留共享标签，避免其它 worktree 更新 local 后重复构建。
            foreach ($candidateTag in @($contextImage, $image)) {
                $candidate = & $docker image inspect $candidateTag 2>$null
                if ($LASTEXITCODE -ne 0) { continue }
                $candidate = $candidate | ConvertFrom-Json | Select-Object -First 1
                $labels = $candidate.Config.Labels
                if ($candidate.Os -eq 'linux' -and $candidate.Architecture -eq ($platform -replace '^linux/', '') -and
                    $labels.'padm.regression.tools-context-sha256' -eq $containerContextHash) {
                    $imageInfo = $candidate
                    if ($candidateTag -eq $image) {
                        & $docker image tag $candidate.Id $contextImage
                        if ($LASTEXITCODE -ne 0) { throw "Cannot register regression context tag: $contextImage" }
                    }
                    Write-Host "Regression image: reusing $candidateTag ($containerContextHash)"
                    break
                }
            }
        }
        if (-not $imageInfo) {
            & $docker @buildArgs $containerDirectory
            if ($LASTEXITCODE -ne 0) { throw 'Regression image build failed.' }
            $imageInfo = & $docker image inspect $image
            if ($LASTEXITCODE -ne 0) { throw 'Cannot read regression image ID.' }
            $imageInfo = $imageInfo | ConvertFrom-Json | Select-Object -First 1
        }
        $imageId = $imageInfo.Id
        $toolHash = Get-TextHash (@($imageInfo.RootFS, $imageInfo.Config) | ConvertTo-Json -Depth 20 -Compress)
        if ($Selector -eq 'docker-acme-recovery-real') {
            # 只在首次验收时构建旧客户端，使用排队前归档的夹具。
            $legacyAcme = 'padm-local/padm-acme-legacy:3.1.6'
            & $docker image inspect $legacyAcme 2>$null | Out-Null
            if ($LASTEXITCODE -ne 0) {
                $fixture = 'docker/tests/fixtures/acme-legacy'
                & $tar -xf $snapshot -C $runDir "$fixture/Dockerfile"
                if ($LASTEXITCODE -ne 0) { throw 'Cannot extract legacy ACME fixture.' }
                & $docker build --load --platform $platform --tag $legacyAcme (Join-Path $runDir $fixture)
                if ($LASTEXITCODE -ne 0) { throw 'Legacy ACME fixture build failed.' }
            }
        }
    }
    finally {
        if ($buildHeld) {
            $buildGuard.ReleaseMutex() | Out-Null
            $buildHeld = $false
        }
    }

    $resultPath = Join-Path $runDir 'result.json'
    $result = [ordered]@{
        selector = $Selector
        platform = $platform
        jobs = $Jobs
        queue_slots = $requiredSlots
        queue_budget = $slotMutexes.Count
        queue_wait_ms = $queueWatch.ElapsedMilliseconds
        image_id = $imageId
        tool_sha256 = $toolHash
        elapsed_ms = 0
        exit_code = 0
        source_sha256 = (Get-FileHash -LiteralPath $snapshot -Algorithm SHA256).Hash
        cache_hit = $false
        workspace_storage = if ($memoryWorkspace) { 'tmpfs' } else { 'overlay' }
    }
    if ($Scenario) { $result.scenario = $Scenario }
    $cachePath = $null
    if ($fullRegression) {
        $result.source_content_sha256 = Get-SnapshotContentHash
        $cacheKey = Get-TextHash (@('v2', $Selector, $platform, $Jobs, $toolHash, $result.workspace_storage,
            $result.source_content_sha256) -join "`n")
        $cachePath = Join-Path $sharedDirectory "$cacheKey.json"
        if (-not $ForceRun -and (Test-Path -LiteralPath $cachePath)) {
            try {
                $completed = Get-Content -Raw -LiteralPath $cachePath | ConvertFrom-Json
                if ((Test-Path -LiteralPath $completed.result_path) -and (Test-Path -LiteralPath $completed.log_path) -and
                    (Get-FileHash -LiteralPath $completed.result_path).Hash -eq $completed.result_sha256 -and
                    (Get-FileHash -LiteralPath $completed.log_path).Hash -eq $completed.log_sha256) {
                    $original = Get-Content -Raw -LiteralPath $completed.result_path | ConvertFrom-Json
                    if ($original.exit_code -eq 0 -and $original.selector -eq $Selector -and
                        $original.platform -eq $platform -and $original.jobs -eq $Jobs -and
                        $original.workspace_storage -eq $result.workspace_storage -and
                        $original.tool_sha256 -eq $toolHash -and
                        $original.source_content_sha256 -eq $result.source_content_sha256) {
                        Copy-Item -LiteralPath $completed.log_path -Destination $log
                        $result.cache_hit = $true
                        $result.reused_from = $completed.result_path
                        $result | ConvertTo-Json | Set-Content -LiteralPath $resultPath -Encoding utf8
                        Write-Host "Regression: reusing successful $Selector result: $($completed.result_path)"
                        Write-Host "Artifacts: $runDir"
                        $exitCode = 0
                        $successful = $true
                        exit $exitCode
                    }
                }
            }
            catch { Write-Warning "Cannot reuse cached result; rerunning: $($_.Exception.Message)" }
        }
        # 重跑开始前撤销旧成功索引，失败或中断不能重新命中旧证据。
        if (Test-Path -LiteralPath $cachePath) { Remove-Item -LiteralPath $cachePath }
    }

    $nestedNodeSelectors = @(
        'docker-distroless-real',
        'docker-control-two-deployment-real', 'docker-control-remap-real', 'docker-control-log-cron-real',
        'docker-control-rebind-real', 'docker-control-peers-real',
        'docker-routing-ipv6-real', 'docker-wireguard-cli-real', 'docker-wireguard-peers-real', 'docker-wireguard-control-real',
        'docker-wireguard-recovery-real', 'docker-wireguard-peers-recovery-real', 'docker-wireguard-peers-migration-real',
        'docker-wireguard-address-real', 'docker-controller-recovery-real', 'docker-controller-peers-recovery-real',
        'docker-http-relay-published-real', 'docker-entry-port-alias-real', 'docker-port-hopping-target-real',
        'docker-port-hopping-change-real', 'docker-port-hopping-auto-real', 'docker-port-hopping-tuic-real',
        'docker-port-hopping-recovery-real', 'docker-port-hopping-share-real', 'docker-cdn-entries-real',
        'docker-alpn-real', 'docker-xhttp-real', 'docker-xhttp-front-real', 'docker-xhttp-benchmark',
        'docker-hy2-sites-real', 'docker-fail2ban-real',
        'docker-fail2ban-source-real', 'docker-control-fail2ban-real',
        'docker-tproxy-real', 'docker-redirect-real', 'docker-tun-real', 'docker-reboot-test', 'docker-shadowsocks-real',
        'docker-subscription-publication-real', 'docker-subscription-site-real', 'docker-acme-recovery-real',
        'docker-webroot-recovery-real', 'docker-alpn-recovery-real', 'docker-acme-dns-recovery-real',
        'docker-reality-stream-cli-real', 'docker-reality-stream-xhttp-cli-real', 'docker-reality-mldsa65-real'
    )
    # Peer 实测仅在容器的隔离网络空间创建接口，不使用宿主网络或发布端口。
    [string[]]$networkCapabilities = if ($Selector -in @('docker-control-two-node-real', 'docker-routing-warp-real',
        'docker-routing-block-ips-resolved-egress-real')) {
        @('--cap-add', 'NET_ADMIN', '--cap-add', 'SYS_ADMIN')
    } elseif ($Selector -in $nestedNodeSelectors) {
        # 嵌套 daemon 只操作测试容器的隔离空间，不挂宿主 Socket。
        @('--privileged', '--mount', 'type=volume,dst=/n')
    } elseif ($Selector -in @('docker-ssh-driver', 'docker-contracts', 'docker-contracts-full', 'docker-contracts-fast',
        'docker-contracts-fast-rest')) {
        # 仅自建受控子树的 driver 合同需要 ptrace，不挂载宿主进程或 Socket。
        @('--cap-add', 'SYS_PTRACE', '--cap-add', 'SYS_ADMIN')
    } elseif ($Selector -in @('docker-fail2ban-ownership', 'docker-fail2ban-focused')) {
        # SSH guard 夹具只在容器私有 mount 空间验证真实只读挂载。
        @('--cap-add', 'SYS_ADMIN')
    } else { @() }
    $networkMode = if ($Selector -in @('sing-box-local-build-real', 'docker-reality-key-share-real',
        'docker-reality-hybrid-only-real')) { 'bridge' } else { 'none' }
    $networkEnvironment = @()
    if ($networkMode -eq 'bridge') {
        foreach ($name in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY')) {
            $value = [Environment]::GetEnvironmentVariable($name)
            if (-not $value) { continue }
            if ($name -ne 'NO_PROXY') {
                $proxyUri = [UriBuilder]::new($value)
                if ($proxyUri.Host -in @('localhost', '127.0.0.1', '::1')) {
                    $proxyUri.Host = 'host.docker.internal'
                    $value = $proxyUri.Uri.AbsoluteUri
                }
            }
            $networkEnvironment += @('--env', "$name=$value")
        }
    }
    # 完整合同的小文件密集操作在容器内 tmpfs 执行，源码快照与结果仍保留在宿主。
    $workspaceMounts = if ($memoryWorkspace) {
        @('--tmpfs', '/work:rw,exec,mode=0755', '--tmpfs', '/tmp:rw,exec,mode=1777')
    } else { @() }
    $container = & $docker create --name "padm-regression-$runId" --platform $platform @slotLabels @networkCapabilities @workspaceMounts `
        --network $networkMode --init @networkEnvironment @scenarioEnvironment `
        --env "PADM_REGRESSION_PARALLEL_JOBS=$Jobs" `
        --env "PADM_REGRESSION_ALL_PARALLEL_JOBS=$Jobs" `
        --env "PADM_REGRESSION_CI_PARALLEL_JOBS=$Jobs" `
        --env PADM_REGRESSION_VERBOSE=1 $imageId $Selector
    if ($LASTEXITCODE -ne 0) { $container = $null; throw 'Regression container creation failed.' }
    & $docker cp $snapshot "${container}:/snapshot.tar"
    if ($LASTEXITCODE -ne 0) { throw 'Source snapshot copy failed.' }
    if ($Selector -in @('docker-port-hopping-share-real', 'docker-vless-encryption-real',
        'docker-vless-encryption-focused', 'docker-xhttp-real', 'docker-xhttp-front-real')) {
        # 固定实际导入器版本，仅复制到本次容器，不更新共用工具镜像。
        $uriClientReference = 'metacubex/mihomo:v1.19.28@sha256:e6acd921addecfd59a8e2d38203f88356d635b54de6c0673db0e015139989312'
        # v1.19.28 的 URI 导入器不识别项目生成的 REALITY 混合密钥参数。
        if ($Selector -in @('docker-vless-encryption-real', 'docker-vless-encryption-focused', 'docker-xhttp-real')) {
            $uriClientReference = 'metacubex/mihomo:v1.19.31@sha256:739edd73a352d6beb82fad6790ef9d417a4d6f061584cc3cab1bd4536d1c60e5'
        }
        $uriClientInfo = & $docker image inspect $uriClientReference
        if ($LASTEXITCODE -ne 0) { throw 'Required URI client image is missing.' }
        $uriClientInfo = $uriClientInfo | ConvertFrom-Json | Select-Object -First 1
        if ("$($uriClientInfo.Os)/$($uriClientInfo.Architecture)" -ne $platform) {
            throw 'URI client image architecture does not match host.'
        }
        $uriClientDirectory = Join-Path $runDir 'uri-client'
        New-Item -ItemType Directory -Path $uriClientDirectory | Out-Null
        $uriExtractor = & $docker create --network none $uriClientInfo.Id
        if ($LASTEXITCODE -ne 0) { throw 'Cannot create URI client extraction container.' }
        try {
            & $docker cp "${uriExtractor}:/mihomo" (Join-Path $uriClientDirectory 'mihomo')
            if ($LASTEXITCODE -ne 0) { throw 'Cannot extract URI client.' }
        }
        finally {
            & $docker rm --volumes $uriExtractor
            if ($LASTEXITCODE -ne 0) { throw 'URI client extraction cleanup failed.' }
        }
        $result.uri_client = [ordered]@{
            reference = $uriClientReference; image_id = $uriClientInfo.Id; platform = $platform
            binary_sha256 = (Get-FileHash -LiteralPath (Join-Path $uriClientDirectory 'mihomo')).Hash.ToLowerInvariant()
        }
        $result.uri_client | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $uriClientDirectory 'image.json') -Encoding utf8
        & $docker cp $uriClientDirectory "${container}:/uri-client"
        if ($LASTEXITCODE -ne 0) { throw 'URI client copy failed.' }
    }
    if ($Selector -in @('routing-socks5-source-real', 'docker-routing-socks5-real', 'docker-routing-dns-hosts-real',
        'docker-routing-direct-block-real', 'docker-routing-block-ips-real', 'docker-routing-block-ips-resolved-real',
        'docker-routing-block-ips-resolved-egress-real', 'docker-routing-block-bt-real',
        'docker-routing-region-real', 'docker-routing-warp-real', 'docker-http-relay-real',
        'docker-vless-encryption-real', 'docker-vless-encryption-focused', 'docker-reality-hybrid-only-real',
        'docker-reality-monitor-handshake-real')) {
        # 仅复制已有本机镜像的程序到隔离回归容器，不安装宿主工具或挂载 Docker Socket。
        $cores = Join-Path $runDir 'routing-cores'
        New-Item -ItemType Directory -Path $cores | Out-Null
        $coreInputs = [ordered]@{}
        foreach ($entry in @(
            @{ name = 'xray'; reference = 'padm-local/padm-xray:control-4c4b' },
            @{ name = 'sing-box'; reference = 'padm-local/padm-sing-box:tls-3b4' }
        )) {
            if ($entry.name -eq 'sing-box' -and $SingBoxImage) { $entry.reference = $SingBoxImage }
            if ($entry.name -eq 'xray' -and $XrayImage) { $entry.reference = $XrayImage }
            if ($Selector -in @('routing-socks5-source-real', 'docker-routing-block-ips-resolved-real',
                'docker-routing-block-ips-resolved-egress-real') -and
                $entry.name -eq 'xray') { continue }
            if ($Selector -in @('docker-http-relay-real', 'docker-vless-encryption-real',
                'docker-vless-encryption-focused', 'docker-reality-hybrid-only-real', 'docker-reality-monitor-handshake-real') -and
                $entry.name -eq 'sing-box') { continue }
            if (-not $XrayImage -and $Selector -in @('docker-reality-hybrid-only-real', 'docker-reality-monitor-handshake-real')) {
                $entry.reference = 'ghcr.io/neil1123-vip/padm-xray@sha256:0f768569d91783b640b911da2956c7db5f3d4607852a8489968c3a571cd45bf7'
            }
            $info = & $docker image inspect $entry.reference
            if ($LASTEXITCODE -ne 0) { throw "Required routing image is missing: $($entry.reference)" }
            $info = $info | ConvertFrom-Json | Select-Object -First 1
            if ("$($info.Os)/$($info.Architecture)" -ne $platform) {
                throw "Routing image architecture does not match host: $($entry.reference)"
            }
            $coreInputs[$entry.name] = [ordered]@{ reference = $entry.reference; image_id = $info.Id }
            if ($entry.name -eq 'xray' -and $Selector -in @('docker-vless-encryption-real',
                'docker-vless-encryption-focused', 'docker-reality-monitor-handshake-real')) {
                $version = $info.Config.Labels.'io.padm.upstream.version'
                if ($version -notmatch '^v\d+\.\d+\.\d+$') { throw 'Xray version label is missing or invalid.' }
                Set-Content -LiteralPath (Join-Path $cores 'xray.version') -Value $version -Encoding utf8 -NoNewline
            }
            $extractor = & $docker create --network none $info.Id
            if ($LASTEXITCODE -ne 0) { throw 'Cannot create routing binary extraction container.' }
            try {
                & $docker cp "${extractor}:/usr/local/bin/$($entry.name)" (Join-Path $cores $entry.name)
                if ($LASTEXITCODE -ne 0) { throw "Cannot extract routing binary: $($entry.name)" }
            }
            finally {
                & $docker rm --volumes $extractor
                if ($LASTEXITCODE -ne 0) { throw 'Routing extraction container cleanup failed.' }
            }
        }
        & $docker cp $cores "${container}:/routing-cores"
        if ($LASTEXITCODE -ne 0) { throw 'Routing binary copy failed.' }
        $result.routing_images = $coreInputs
    }
    if ($Selector -in $nestedNodeSelectors) {
        # 离线传入实际业务镜像；节点不得借用宿主 daemon 或旧源码。
        $references = [ordered]@{
            xray = 'padm-local/padm-xray:control-4c4b'
            'sing-box' = 'padm-local/padm-sing-box:tls-3b4'
            nginx = 'padm-local/padm-nginx:control-4c4b'
            ops = 'padm-local/padm-ops:control-4c4b'
            net = 'padm-local/padm-net:control-4c4b'
        }
        if ($Selector -eq 'docker-distroless-real') {
            foreach ($name in @($references.Keys)) {
                $references[$name] = "padm-distroless/padm-${name}:local"
            }
        } elseif ($Selector -eq 'docker-reality-mldsa65-real') {
            # 固定核心与 OpenSSL；专用标签让离线导入保留可解析的镜像名。
            $pinnedImages = [ordered]@{
                'padm-local/padm-xray:mldsa65-26.10.31' = 'ghcr.io/neil1123-vip/padm-xray@sha256:0f768569d91783b640b911da2956c7db5f3d4607852a8489968c3a571cd45bf7'
                'padm-local/padm-sing-box:mldsa65-1.14.4-padm.1' = 'ghcr.io/neil1123-vip/padm-sing-box:3.43.0@sha256:aaee34c8dfec06a3bcf3683145a2f63be1171e3919fe9ed826ddd71b6ad56b2e'
                'padm-local/padm-ops:mldsa65-openssl-3.5.9' = 'ghcr.io/neil1123-vip/padm-ops@sha256:3f00355db580fabb2c9eaea8c1cd8fcd43f286acc6bf9499e12870cec03d20a1'
            }
            foreach ($tag in $pinnedImages.Keys) {
                & $docker image tag $pinnedImages[$tag] $tag
                if ($LASTEXITCODE -ne 0) { throw "Cannot tag the pinned ML-DSA image: $tag" }
            }
            $references = [ordered]@{
                xray = 'padm-local/padm-xray:mldsa65-26.10.31'
                'sing-box' = 'padm-local/padm-sing-box:mldsa65-1.14.4-padm.1'
                ops = 'padm-local/padm-ops:mldsa65-openssl-3.5.9'
            }
        } elseif ($Selector -in @('docker-acme-recovery-real', 'docker-webroot-recovery-real', 'docker-alpn-recovery-real',
            'docker-acme-dns-recovery-real')) {
            $references = [ordered]@{
                ops = 'padm-local/padm-ops:control-4c4b'
                pebble = 'ghcr.io/letsencrypt/pebble@sha256:ddf230642b1a584f519f32e347de1b05a6e4c1f6c35c1863b33effeab5f78199'
            }
            if ($Selector -eq 'docker-acme-recovery-real') {
                # 旧版只负责生成历史账户和证书，恢复与续期使用当前 ops。
                $references['acme'] = $legacyAcme
            } else {
                $references['net'] = 'padm-local/padm-net:control-4c4b'
                $references['nginx'] = 'padm-local/padm-nginx:control-4c4b'
                $references['xray'] = 'padm-local/padm-xray:control-4c4b'
                $references['sing-box'] = 'padm-local/padm-sing-box:tls-3b4'
            }
            if ($Selector -eq 'docker-acme-dns-recovery-real') {
                $references['acmedns'] = 'padm-local/acme-dns:glibc-2.0.1'
            }
        } elseif ($Selector -eq 'docker-shadowsocks-real') {
            $references = [ordered]@{
                xray = 'padm-local/padm-xray:control-4c4b'
                'sing-box' = 'padm-local/padm-sing-box:tls-3b4'
                ops = 'padm-local/padm-ops:control-4c4b'
                curl = 'padm-local/padm-static-site-h3-client:20261012'
            }
        } elseif ($Selector -in @('docker-subscription-publication-real', 'docker-subscription-site-real')) {
            $references.Remove('net')
            $references['curl'] = 'padm-local/padm-static-site-h3-client:20261012'
        } elseif ($Selector -eq 'docker-fail2ban-real') {
            $references = [ordered]@{ net = 'padm-local/padm-net:control-4c4b' }
        } elseif ($Selector -eq 'docker-tun-real') {
            $references = [ordered]@{
                'sing-box' = $SingBoxImage ? $SingBoxImage : 'padm-local/padm-sing-box:tls-3b4'
                net = 'padm-local/padm-net:control-4c4b'
            }
            if ($SingBoxImage) {
                $references['sing-box-stable'] = 'padm-local/padm-sing-box:tls-3b4'
            }
        } elseif ($Selector -in @('docker-tproxy-real', 'docker-redirect-real')) {
            $references = [ordered]@{
                xray = 'padm-local/padm-xray:control-4c4b'
                'sing-box' = 'padm-local/padm-sing-box:tls-3b4'
                net = 'padm-local/padm-net:control-4c4b'
            }
        } elseif ($Selector -in @('docker-port-hopping-target-real', 'docker-port-hopping-change-real', 'docker-port-hopping-auto-real', 'docker-port-hopping-tuic-real', 'docker-port-hopping-recovery-real', 'docker-port-hopping-share-real')) {
            $references = [ordered]@{
                'sing-box' = 'padm-local/padm-sing-box:tls-3b4'
                net = 'padm-local/padm-net:control-4c4b'
                ops = 'padm-local/padm-ops:control-4c4b'
            }
        } elseif ($Selector -eq 'docker-hy2-sites-real') {
            $references = [ordered]@{
                xray = 'padm-local/padm-xray:control-4c4b'
                'sing-box' = 'padm-local/padm-sing-box:hy2-site-20261012'
                ops = 'padm-local/padm-ops:control-4c4b'
                curl = 'padm-local/padm-static-site-h3-client:20261012'
            }
        } elseif ($Selector -in @('docker-http-relay-published-real', 'docker-xhttp-real', 'docker-xhttp-front-real', 'docker-xhttp-benchmark')) {
            $references = [ordered]@{
                xray = 'padm-local/padm-xray:control-4c4b'
                ops = 'padm-local/padm-ops:control-4c4b'
            }
            if ($Selector -in @('docker-xhttp-front-real', 'docker-xhttp-benchmark')) {
                $references['nginx'] = 'padm-local/padm-nginx:control-4c4b'
            }
            if ($Selector -eq 'docker-xhttp-benchmark') {
                # 与 v3.44.7 持续传输记录使用同一份 Xray 26.11.9。
                $references['xray'] = 'ghcr.io/neil1123-vip/padm-xray@sha256:60167cebb872a0fed89ea8108e168d3ecf0dab0fff33ea982d97ed3a3d2244f2'
            }
        } elseif ($Selector -eq 'docker-entry-port-alias-real') {
            $references = [ordered]@{
                xray = 'padm-local/padm-xray:control-4c4b'
                'sing-box' = 'padm-local/padm-sing-box:tls-3b4'
                net = 'padm-local/padm-net:control-4c4b'
            }
        } elseif ($Selector -in @('docker-cdn-entries-real', 'docker-alpn-real')) {
            $references.Remove('net')
            if ($Selector -eq 'docker-alpn-real') {
                $references['curl'] = 'padm-local/padm-static-site-h3-client:20261012'
            }
        } elseif ($Selector -eq 'docker-control-fail2ban-real') {
            $references = [ordered]@{
                ops = 'padm-local/padm-ops:control-4c4b'
                net = 'padm-local/padm-net:control-4c4b'
            }
        }
        if ($XrayImage) { $references['xray'] = $XrayImage }
        $nodeInputs = [ordered]@{}
        foreach ($name in @($references.Keys)) {
            $info = & $docker image inspect $references[$name]
            if ($LASTEXITCODE -ne 0) { throw "Required node image is missing: $($references[$name])" }
            $info = $info | ConvertFrom-Json | Select-Object -First 1
            if ("$($info.Os)/$($info.Architecture)" -ne $platform) {
                throw "Node image architecture does not match host: $($references[$name])"
            }
            if ($info.Descriptor.digest -notmatch '^sha256:[a-f0-9]{64}$') {
                throw "Node image has no real manifest digest: $name"
            }
            $tag = ($references[$name] -split '@', 2)[0]
            $reference = "$tag@$($info.Descriptor.digest)"
            $nodeInputs[$name] = [ordered]@{ reference = $reference; image_id = $info.Id }
            if (($name -eq 'sing-box' -and $SingBoxImage) -or ($name -eq 'xray' -and $XrayImage)) {
                # 直接导出 tag@digest 会丢失标签。仅导出同一摘要的标签，内层仍按摘要验收。
                if ($info.RepoTags -cnotcontains $tag) { throw "Candidate image needs a matching local tag: $reference" }
                $references[$name] = $tag
                $nodeInputs[$name].export_tag = $tag
            }
            if ($name -eq 'sing-box' -and $SingBoxImage) {
                $nodeInputs[$name].candidate_version = $info.Config.Labels.'io.padm.upstream.version'
                if (-not $nodeInputs[$name].candidate_version) { throw 'Candidate sing-box version label is missing.' }
            }
        }
        $nodeManifest = Join-Path $runDir 'node-images.json'
        $nodeInputs | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $nodeManifest -Encoding utf8
        $nodeKey = Get-TextHash ($nodeInputs | ConvertTo-Json -Depth 4 -Compress)
        $nodeImages = Join-Path $sharedDirectory "node-images-$nodeKey.tar"
        Wait-NamedMutex $buildGuard
        $buildHeld = $true
        try {
            if (-not (Test-Path -LiteralPath $nodeImages)) {
                $temporary = "$nodeImages.$runId.tmp"
                try {
                    & $docker image save --output $temporary @($references.Values | Select-Object -Unique)
                    if ($LASTEXITCODE -ne 0) { throw 'Nested daemon image export failed.' }
                    foreach ($entry in $nodeInputs.Values) {
                        if (-not $entry.export_tag) { continue }
                        $digest = & $docker image inspect --format '{{.Descriptor.digest}}' $entry.export_tag
                        if ($LASTEXITCODE -ne 0 -or "$($entry.export_tag)@$digest" -cne $entry.reference) {
                            throw "Candidate tag changed during export: $($entry.export_tag)"
                        }
                    }
                    [IO.File]::Move($temporary, $nodeImages)
                }
                finally { [IO.File]::Delete($temporary) }
            }
        }
        finally {
            $buildGuard.ReleaseMutex() | Out-Null
            $buildHeld = $false
        }
        & $docker cp $nodeImages "${container}:/node-images.tar"
        if ($LASTEXITCODE -ne 0) { throw 'Nested daemon image copy failed.' }
        & $docker cp $nodeManifest "${container}:/node-images.json"
        if ($LASTEXITCODE -ne 0) { throw 'Nested daemon image manifest copy failed.' }
        $result.node_images_sha256 = (Get-FileHash -LiteralPath $nodeImages -Algorithm SHA256).Hash
    }

    Write-Host "Regression: $Selector, $Jobs jobs, $platform"
    if ($Selector -eq 'docker-contracts') {
        Write-Host 'Contract scope: frequent core checks; recovery/upgrade/protocol/workflow matrices: docker-contracts-full'
    }
    Write-Host "Artifacts: $runDir"
    $watch.Start()
    & $docker start --attach $container 2>&1 | Tee-Object -FilePath $log
    $attachCode = $LASTEXITCODE
    $watch.Stop()
    $state = & $docker inspect --format '{{json .State}}' $container
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read regression container status.' }
    $state = $state | ConvertFrom-Json
    if ($state.Status -ne 'exited') { throw "Regression container did not exit: $($state.Status)" }
    $exitCode = [int]$state.ExitCode
    if ($attachCode -ne 0 -and $exitCode -eq 0) { $exitCode = $attachCode }
    $result.elapsed_ms = $watch.ElapsedMilliseconds
    $result.exit_code = $exitCode
    $result | ConvertTo-Json | Set-Content -LiteralPath $resultPath -Encoding utf8
    & $docker rm --force --volumes $container
    if ($LASTEXITCODE -ne 0) { throw "Container cleanup failed: $container" }
    $container = $null
    if ($cachePath -and $exitCode -eq 0) {
        [ordered]@{
            result_path = $resultPath
            result_sha256 = (Get-FileHash -LiteralPath $resultPath).Hash
            log_path = $log
            log_sha256 = (Get-FileHash -LiteralPath $log).Hash
        } | ConvertTo-Json | Set-Content -LiteralPath "$cachePath.$runId.tmp" -Encoding utf8
        [IO.File]::Move("$cachePath.$runId.tmp", $cachePath, $true)
    }
    Write-Host "Exit: $exitCode, elapsed: $($watch.ElapsedMilliseconds) ms"
    $successful = $exitCode -eq 0
}
finally {
    try {
        if ($container) {
            & $docker rm --force --volumes $container
            if ($LASTEXITCODE -ne 0) { throw "Container cleanup failed: $container" }
        }
        if ($successful) {
            # 成功仅保留结果与日志；失败输入继续保留，方便直接复现。
            $inputRoot = [IO.Path]::GetFullPath($runDir).TrimEnd('\') + '\'
            foreach ($name in @('source.tar', 'files.list', 'routing-cores', 'uri-client', 'docker/tests/fixtures/acme-legacy')) {
                $inputPath = Join-Path $runDir $name
                if (-not (Test-Path -LiteralPath $inputPath)) { continue }
                $resolvedInput = (Resolve-Path -LiteralPath $inputPath).ProviderPath
                if (-not $resolvedInput.StartsWith($inputRoot, [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Regression input cleanup escaped its result directory: $resolvedInput"
                }
                Remove-Item -LiteralPath $resolvedInput -Recurse -Force
            }
        }
    }
    finally {
        if ($buildHeld) { $buildGuard.ReleaseMutex() }
        foreach ($index in $heldSlots) { $slotMutexes[$index].ReleaseMutex() }
        if ($pendingStream) { $pendingStream.Dispose() }
        $slotMutexes | ForEach-Object { $_.Dispose() }
        $buildGuard.Dispose()
        $queueGuard.Dispose()
    }
}
exit $exitCode
