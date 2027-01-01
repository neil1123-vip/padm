#requires -Version 7.3
[CmdletBinding()]
param(
    [ValidateSet('all', 'artifacts', 'reality-stream', 'reality-mldsa65', 'distroless', 'reboot')]
    [string]$Scope = 'all'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$fixture = Join-Path $root ".tmp-regression-runner-check-$([guid]::NewGuid().ToString('N'))\workspace with spaces"
$runnerDir = Join-Path $fixture 'shell\regression'
New-Item -ItemType Directory -Path $runnerDir | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'container') -Destination $runnerDir -Recurse
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'run-docker.ps1') -Destination $runnerDir
$git = 'C:\Program Files\Git\cmd\git.exe'
$utf8 = [Text.UTF8Encoding]::new($false)
$entry = Join-Path $fixture 'shell\subscription_groups_regression.sh'
[IO.File]::WriteAllText($entry, 'exit 99', $utf8)
[IO.File]::WriteAllText((Join-Path $fixture '.gitignore'), "ignored.txt`n.tmp-*`n", $utf8)
& $git init --quiet $fixture
if ($LASTEXITCODE -ne 0) { throw 'Fixture Git initialization failed.' }
Push-Location $fixture
try {
    & $git add .
    if ($LASTEXITCODE -ne 0) { throw 'Fixture staging failed.' }
}
finally { Pop-Location }

$probe = @'
#!/usr/bin/env bash
set -euo pipefail
[[ "$(cat 'new file.txt')" == untracked-current ]]
[[ "$(cat probe.lock)" == linux-text ]]
python3 -c 'from pathlib import Path; assert Path("probe.bin").read_bytes() == b"\0\r\n\xff"'
# 只有精确的隔离网络 selector 获得额外能力，普通和近似名称均不能获得。
python3 - "$1" <<'PY'
import sys
import json
import os
import subprocess
from pathlib import Path
status = dict(line.split(":", 1) for line in Path("/proc/self/status").read_text().splitlines())
mask = (1 << 12) | (1 << 21)
nested = sys.argv[1] in ("docker-distroless-real", "docker-control-two-deployment-real", "docker-control-log-cron-real", "docker-routing-ipv6-real",
                       "docker-control-fail2ban-real", "docker-port-hopping-tuic-real", "docker-wireguard-cli-real",
                       "docker-wireguard-peers-real", "docker-control-peers-real",
                       "docker-control-rebind-real", "docker-wireguard-control-real", "docker-wireguard-recovery-real",
                       "docker-controller-recovery-real", "docker-controller-peers-recovery-real",
                       "docker-wireguard-peers-recovery-real",
                       "docker-wireguard-peers-migration-real",
                       "docker-wireguard-address-real", "docker-webroot-recovery-real", "docker-alpn-recovery-real",
                       "docker-acme-dns-recovery-real", "docker-reality-stream-cli-real", "docker-reboot-test",
                       "docker-reality-stream-xhttp-cli-real", "docker-reality-mldsa65-real")
memory_workspace = sys.argv[1] in ("docker-contracts", "docker-contracts-full")

def filesystem_type(path):
    mounts = {}
    for line in Path("/proc/self/mountinfo").read_text().splitlines():
        left, right = line.split(" - ", 1)
        fields = left.split()
        mount = fields[4]
        if path == mount or path.startswith(mount.rstrip("/") + "/"):
            mounts[mount] = right.split()[0]
    return mounts[max(mounts, key=len)]

assert (filesystem_type("/work") == "tmpfs") == memory_workspace
assert (filesystem_type("/tmp") == "tmpfs") == memory_workspace

probe = Path(os.environ["TMPDIR"]) / "runner-probe.sh"
probe.write_text("#!/bin/sh\nexit 0\n")
os.chmod(probe, 0o700)
assert probe.stat().st_mode & 0o777 == 0o700
os.chown(probe, 10001, 10001)
assert (probe.stat().st_uid, probe.stat().st_gid) == (10001, 10001)
os.chown(probe, os.getuid(), os.getgid())
assert subprocess.run([str(probe)], check=False).returncode == 0

driver = sys.argv[1] in ("docker-ssh-driver", "docker-contracts", "docker-contracts-full", "docker-contracts-fast",
                        "docker-contracts-fast-rest")
guard = sys.argv[1] in ("docker-fail2ban-ownership", "docker-fail2ban-focused")
expected = mask if sys.argv[1] in ("docker-control-two-node-real", "docker-routing-warp-real",
                                 "docker-routing-block-ips-resolved-egress-real") or nested \
    else (1 << 21) if driver or guard else 0
assert int(status["CapEff"].strip(), 16) & mask == expected
privileged_mask = (1 << 19) | (1 << 25)
assert int(status["CapEff"].strip(), 16) & privileged_mask == (
    privileged_mask if nested else (1 << 19) if driver else 0)
assert [link["ifname"] for link in json.loads(
    subprocess.check_output(["ip", "-j", "link"])
)] == ["lo"]
assert not Path("/var/run/docker.sock").exists()
assert Path("/node-images.json").is_file() == nested
assert Path("/n").is_mount() == nested
PY
[[ ! -e ignored.txt && ! -e .git ]]
[[ "$HOME" == /tmp/padm-regression-home && "$TMPDIR" == /tmp/padm-regression-tmp ]]
printf 'current-worktree-snapshot-ok\n'
case "$1" in
    hold) sleep 12 ;;
    ci|docker-contracts|docker-contracts-full) sleep 8 ;;
    ci-pr) sleep 60 ;;
esac
[[ "$1" != fail ]] || exit 7
'@
[IO.File]::WriteAllText($entry, $probe.Replace("`r`n", "`n").Replace("`n", "`r`n"), $utf8)
[IO.File]::WriteAllText((Join-Path $fixture 'new file.txt'), 'untracked-current', $utf8)
[IO.File]::WriteAllText((Join-Path $fixture 'probe.lock'), "linux-text`r`n", $utf8)
[IO.File]::WriteAllBytes((Join-Path $fixture 'probe.bin'), [byte[]]@(0, 13, 10, 255))
[IO.File]::WriteAllText((Join-Path $fixture 'ignored.txt'), 'must-not-copy', $utf8)
$runner = Join-Path $runnerDir 'run-docker.ps1'
# 高并发只给完整 Docker 合同，必须在创建快照或接触 daemon 前拒绝其它 selector。
$rejected = $false
try { & $runner -Selector fast -Jobs 5 }
catch {
    if ($_.Exception.Message -notmatch '^Only docker-contracts and docker-contracts-full support more than 4 jobs') { throw }
    $rejected = $true
}
if (-not $rejected -or (Get-ChildItem -Directory -LiteralPath $fixture -Filter '.tmp-regression-docker-*')) {
    throw 'High concurrency was not rejected before creating a snapshot.'
}
$ordinaryCases = if ($Scope -eq 'artifacts') {
    @(
        @{ selector = 'fast'; expected = 0 },
        @{ selector = 'docker-contracts-full'; expected = 0 },
        @{ selector = 'fail'; expected = 7 },
        @{ selector = 'routing-socks5-source-real'; expected = 0 }
    )
} else { @(
    @{ selector = 'fast'; expected = 0 },
    @{ selector = 'docker-contracts-full'; expected = 0 },
    @{ selector = 'docker-contracts-other'; expected = 0 },
    @{ selector = 'fail'; expected = 7 },
    @{ selector = 'docker-control-two-node-real'; expected = 0 },
    @{ selector = 'docker-control-two-node-real-other'; expected = 0 },
    @{ selector = 'docker-control-two-deployment-real'; expected = 0 },
    @{ selector = 'docker-control-two-deployment-real-other'; expected = 0 },
    @{ selector = 'docker-wireguard-cli-real'; expected = 0 },
    @{ selector = 'docker-wireguard-cli-real-other'; expected = 0 },
    @{ selector = 'docker-wireguard-control-real'; expected = 0 },
    @{ selector = 'docker-wireguard-peers-real'; expected = 0 },
    @{ selector = 'docker-wireguard-peers-real-other'; expected = 0 },
    @{ selector = 'docker-control-peers-real'; expected = 0 },
    @{ selector = 'docker-control-peers-real-other'; expected = 0 },
    @{ selector = 'docker-wireguard-control-real-other'; expected = 0 },
    @{ selector = 'docker-wireguard-recovery-real'; expected = 0 },
    @{ selector = 'docker-wireguard-recovery-real-other'; expected = 0 },
    @{ selector = 'docker-wireguard-peers-recovery-real'; expected = 0 },
    @{ selector = 'docker-wireguard-peers-recovery-real-other'; expected = 0 },
    @{ selector = 'docker-wireguard-peers-migration-real'; expected = 0 },
    @{ selector = 'docker-wireguard-peers-migration-real-other'; expected = 0 },
    @{ selector = 'docker-controller-recovery-real'; expected = 0 },
    @{ selector = 'docker-controller-recovery-real-other'; expected = 0 },
    @{ selector = 'docker-controller-peers-recovery-real'; expected = 0 },
    @{ selector = 'docker-controller-peers-recovery-real-other'; expected = 0 },
    @{ selector = 'docker-wireguard-address-real'; expected = 0 },
    @{ selector = 'docker-wireguard-address-real-other'; expected = 0 },
    @{ selector = 'docker-webroot-recovery-real'; expected = 0 },
    @{ selector = 'docker-alpn-recovery-real'; expected = 0 },
    @{ selector = 'docker-acme-dns-recovery-real'; expected = 0 },
    @{ selector = 'docker-acme-dns-recovery-real-other'; expected = 0 },
    @{ selector = 'docker-alpn-recovery-real-other'; expected = 0 },
    @{ selector = 'docker-webroot-recovery-real-other'; expected = 0 },
    @{ selector = 'docker-reality-stream-cli-real'; expected = 0 },
    @{ selector = 'docker-reality-stream-cli-real-other'; expected = 0 },
    @{ selector = 'docker-reboot-test'; expected = 0 },
    @{ selector = 'docker-reboot-test-other'; expected = 0 },
    @{ selector = 'docker-reality-stream-xhttp-cli-real'; expected = 0 },
    @{ selector = 'docker-reality-stream-xhttp-cli-real-other'; expected = 0 },
    @{ selector = 'docker-reality-mldsa65-real'; expected = 0 },
    @{ selector = 'docker-reality-mldsa65-real-other'; expected = 0 },
    @{ selector = 'docker-control-rebind-real'; expected = 0 },
    @{ selector = 'docker-control-rebind-real-other'; expected = 0 },
    @{ selector = 'docker-control-log-cron-real'; expected = 0 },
    @{ selector = 'docker-control-log-cron-real-other'; expected = 0 },
    @{ selector = 'docker-routing-ipv6-real'; expected = 0 },
    @{ selector = 'docker-routing-ipv6-real-other'; expected = 0 },
    @{ selector = 'docker-routing-warp-real'; expected = 0 },
    @{ selector = 'docker-routing-warp-real-other'; expected = 0 },
    @{ selector = 'docker-routing-block-ips-resolved-egress-real'; expected = 0 },
    @{ selector = 'docker-routing-block-ips-resolved-egress-real-other'; expected = 0 },
    @{ selector = 'docker-control-fail2ban-real'; expected = 0 },
    @{ selector = 'docker-control-fail2ban-real-other'; expected = 0 },
    @{ selector = 'docker-port-hopping-tuic-real'; expected = 0 },
    @{ selector = 'docker-port-hopping-tuic-real-other'; expected = 0 },
    @{ selector = 'docker-distroless-real'; expected = 0 },
    @{ selector = 'docker-distroless-real-other'; expected = 0 }
) }
if ($Scope -eq 'reality-stream') {
    $ordinaryCases = @($ordinaryCases | Where-Object { $_.selector -like 'docker-reality-stream-*' })
}
if ($Scope -eq 'reality-mldsa65') {
    $ordinaryCases = @($ordinaryCases | Where-Object { $_.selector -like 'docker-reality-mldsa65-*' })
}
if ($Scope -eq 'distroless') {
    $ordinaryCases = @($ordinaryCases | Where-Object { $_.selector -like 'docker-distroless-*' })
}
if ($Scope -eq 'reboot') {
    $ordinaryCases = @($ordinaryCases | Where-Object { $_.selector -like 'docker-reboot-test*' })
}
foreach ($case in $ordinaryCases) {
    & $runner -Selector $case.selector
    if ($LASTEXITCODE -ne $case.expected) { throw "Wrong exit code for $($case.selector): $LASTEXITCODE" }
    $artifacts = Get-ChildItem -Directory -LiteralPath $fixture -Filter '.tmp-regression-docker-*' |
        Sort-Object CreationTime -Descending | Select-Object -First 1
    $result = Get-Content -Raw -LiteralPath (Join-Path $artifacts.FullName 'result.json') | ConvertFrom-Json
    if ($result.exit_code -ne $case.expected) { throw 'Wrong saved exit code.' }
    $contractCase = $case.selector -eq 'docker-contracts-full'
    $expectedJobs = if ($contractCase) { 6 } else { 2 }
    $expectedStorage = if ($contractCase) { 'tmpfs' } else { 'overlay' }
    $expectedSlots = if ($contractCase) { 2 } else { 1 }
    if ($result.jobs -ne $expectedJobs -or $result.cache_hit -or $result.workspace_storage -ne $expectedStorage) {
        throw 'Wrong ordinary regression defaults.'
    }
    if ($result.queue_slots -ne $expectedSlots -or $result.queue_budget -ne 3 -or $result.image_id -notmatch '^sha256:') {
        throw 'Missing queue or image evidence.'
    }
    if (-not (Select-String -Quiet -LiteralPath (Join-Path $artifacts.FullName 'regression.log') `
        -SimpleMatch 'current-worktree-snapshot-ok')) { throw 'Missing snapshot proof in saved log.' }
    foreach ($name in @('source.tar', 'files.list')) {
        if ((Test-Path -LiteralPath (Join-Path $artifacts.FullName $name)) -ne ($case.expected -ne 0)) {
            throw "Wrong input retention for $($case.selector): $name"
        }
    }
    if ($case.selector -eq 'routing-socks5-source-real' -and
        (Test-Path -LiteralPath (Join-Path $artifacts.FullName 'routing-cores'))) {
        throw 'Successful routing regression retained extracted core binaries.'
    }
}

if ($Scope -eq 'reboot') {
    if ($ordinaryCases.Count -ne 2) { throw '重启验收的选择器覆盖不全。' }
    Write-Host 'regression-docker-reboot-runner-ok'
    exit 0
}
if ($Scope -eq 'reality-stream') {
    Write-Host 'regression-docker-reality-stream-check-ok'
    exit 0
}
if ($Scope -eq 'reality-mldsa65') {
    Write-Host 'regression-docker-reality-mldsa65-check-ok'
    exit 0
}
if ($Scope -eq 'distroless') {
    Write-Host 'regression-docker-distroless-check-ok'
    exit 0
}

if ($Scope -eq 'artifacts') {
    # 复用成功结果后，新快照也必须清理，不重复队列和工具重建矩阵。
    & $runner -Selector ci
    if ($LASTEXITCODE -ne 0) { throw 'Artifact cache baseline failed.' }
    & $runner -Selector ci
    if ($LASTEXITCODE -ne 0) { throw 'Artifact cache reuse failed.' }
    $artifacts = Get-ChildItem -Directory -LiteralPath $fixture -Filter '.tmp-regression-docker-*' |
        Sort-Object CreationTime -Descending | Select-Object -First 1
    $cached = Get-Content -Raw -LiteralPath (Join-Path $artifacts.FullName 'result.json') | ConvertFrom-Json
    if (-not $cached.cache_hit -or
        (Test-Path -LiteralPath (Join-Path $artifacts.FullName 'source.tar')) -or
        (Test-Path -LiteralPath (Join-Path $artifacts.FullName 'files.list')) -or
        -not (Test-Path -LiteralPath $cached.reused_from)) {
        throw 'Cached regression did not clean inputs or retain its original evidence.'
    }
    Write-Host 'regression-docker-artifacts-check-ok'
    exit 0
}

$PSVersionTable.PSVersion
$pwsh = Join-Path $PSHOME 'pwsh.exe'
$processes = @()
$fixtureImage = "padm-regression-runner-check:$([guid]::NewGuid().ToString('N'))"
$fixtureBaseImage = "$fixtureImage-base"

function Start-RunnerCheck {
    param([string]$Selector, [string]$Name, [int]$Jobs = 0, [switch]$ForceRun)
    $run = [pscustomobject]@{
        Output = Join-Path $fixture ".tmp-$Name.log"
        Error = Join-Path $fixture ".tmp-$Name.err"
        Process = $null
    }
    $arguments = @('-NoLogo', '-NoProfile', '-File', "`"$runner`"", '-Selector', $Selector)
    if ($Jobs) { $arguments += @('-Jobs', "$Jobs") }
    if ($ForceRun) { $arguments += '-ForceRun' }
    $run.Process = Start-Process -FilePath $pwsh -ArgumentList $arguments `
        -RedirectStandardOutput $run.Output -RedirectStandardError $run.Error -PassThru -WindowStyle Hidden
    $script:processes += $run.Process
    return $run
}

function Wait-RunnerOutput {
    param($Run, [string]$Text)
    $deadline = (Get-Date).AddSeconds(60)
    do {
        if ((Test-Path -LiteralPath $Run.Output) -and
            (Select-String -Quiet -LiteralPath $Run.Output -SimpleMatch $Text)) { return }
        if ($Run.Process.HasExited) {
            throw "Runner exited before '$Text': $(Get-Content -Raw -LiteralPath $Run.Error)"
        }
        Start-Sleep -Milliseconds 100
    } while ((Get-Date) -lt $deadline)
    throw "Runner output timed out: $Text"
}

function Wait-RunnerExit {
    param($Run)
    if (-not $Run.Process.WaitForExit(60000)) { throw 'Queued runner timed out.' }
    if ($Run.Process.ExitCode -ne 0) {
        throw "Queued runner failed: $(Get-Content -Raw -LiteralPath $Run.Error)"
    }
}

function Get-RunnerResult {
    param($Run)
    $artifactLine = Select-String -LiteralPath $Run.Output -Pattern '^Artifacts: ' | Select-Object -Last 1
    if (-not $artifactLine) { throw 'Runner did not report its artifacts.' }
    $directory = $artifactLine.Line.Substring('Artifacts: '.Length)
    return Get-Content -Raw -LiteralPath (Join-Path $directory result.json) | ConvertFrom-Json
}

try {
    # 队列和复用夹具继承已验证工具，入口变化只重建本次独立镜像。
    $baseImageId = $result.image_id
    if ($baseImageId -cnotmatch '^sha256:[0-9a-f]{64}$') { throw 'Invalid fixture base image ID.' }
    & docker image tag $baseImageId $fixtureBaseImage
    if ($LASTEXITCODE -ne 0) { throw 'Cannot tag fixture base image.' }
    $runnerSource = [IO.File]::ReadAllText($runner)
    $imageAssignment = '$image = ''padm-regression:local'''
    if ([regex]::Matches($runnerSource, [regex]::Escape($imageAssignment)).Count -ne 1) {
        throw 'Fixture runner image assignment did not match exactly once.'
    }
    [IO.File]::WriteAllText($runner,
        $runnerSource.Replace($imageAssignment, "`$image = '$fixtureImage'"), $utf8)
    [IO.File]::WriteAllText((Join-Path $runnerDir 'container\Dockerfile'),
        "FROM $fixtureBaseImage`nCOPY --chmod=0755 entrypoint.sh /usr/local/bin/padm-regression`n", $utf8)

    # 三个普通任务必须重叠；第四个等待，并继续使用排队前的快照。
    $first = Start-RunnerCheck hold queue-first
    Wait-RunnerOutput $first current-worktree-snapshot-ok
    $second = Start-RunnerCheck hold queue-second
    Wait-RunnerOutput $second current-worktree-snapshot-ok
    $third = Start-RunnerCheck hold queue-third
    Wait-RunnerOutput $third current-worktree-snapshot-ok
    if ($first.Process.HasExited -or $second.Process.HasExited) { throw 'Ordinary regressions did not overlap.' }
    $fourth = Start-RunnerCheck fast queue-fourth
    Wait-RunnerOutput $fourth 'Regression queue: waiting'
    [IO.File]::WriteAllText((Join-Path $fixture 'new file.txt'), 'changed-while-queued', $utf8)
    Wait-RunnerExit $first
    Wait-RunnerExit $second
    Wait-RunnerExit $third
    Wait-RunnerExit $fourth
    [IO.File]::WriteAllText((Join-Path $fixture 'new file.txt'), 'untracked-current', $utf8)

    # 完整合同等待时，后来的普通任务不能使用空闲槽位插入。
    $holder = Start-RunnerCheck hold queue-before-heavy
    Wait-RunnerOutput $holder current-worktree-snapshot-ok
    $otherHolder = Start-RunnerCheck hold queue-before-heavy-other
    Wait-RunnerOutput $otherHolder current-worktree-snapshot-ok
    $heavy = Start-RunnerCheck docker-contracts queue-heavy
    Wait-RunnerOutput $heavy 'Regression queue: waiting'
    $queued = Start-RunnerCheck fast queue-after-heavy
    Wait-RunnerOutput $queued 'Regression queue: waiting'
    if ($holder.Process.HasExited -or $otherHolder.Process.HasExited) {
        throw 'Priority check missed the occupied slots.'
    }
    if (Select-String -Quiet -LiteralPath $queued.Output -SimpleMatch current-worktree-snapshot-ok) {
        throw 'Ordinary regression bypassed a waiting full regression.'
    }
    Wait-RunnerExit $holder
    Wait-RunnerExit $otherHolder
    Wait-RunnerOutput $heavy current-worktree-snapshot-ok
    Wait-RunnerOutput $queued current-worktree-snapshot-ok
    if ($heavy.Process.HasExited) { throw 'Full and ordinary regressions did not overlap.' }
    Wait-RunnerExit $heavy
    Wait-RunnerExit $queued
    $heavyResult = Get-RunnerResult $heavy
    if ($heavyResult.jobs -ne 6 -or $heavyResult.queue_slots -ne 2 -or
        $heavyResult.queue_budget -ne 3 -or $heavyResult.cache_hit -or $heavyResult.workspace_storage -ne 'tmpfs') {
        throw 'Wrong Docker contracts defaults.'
    }
    $contractReuse = Start-RunnerCheck docker-contracts cache-contracts
    Wait-RunnerExit $contractReuse
    $contractReuseResult = Get-RunnerResult $contractReuse
    if (-not $contractReuseResult.cache_hit -or $contractReuseResult.workspace_storage -ne 'tmpfs') {
        throw 'Identical Docker contracts were not reused.'
    }

    # 强制结束持有者后，接管槽位必须先移除它留下的容器。
    $orphan = Start-RunnerCheck ci-pr queue-orphan
    Wait-RunnerOutput $orphan current-worktree-snapshot-ok
    $recovery = Start-RunnerCheck all queue-recovery
    Wait-RunnerOutput $recovery 'Regression queue: waiting'
    Stop-Process -Id $orphan.Process.Id -Force
    $orphan.Process.WaitForExit()
    Wait-RunnerExit $recovery
    if (-not (Select-String -Quiet -LiteralPath $recovery.Output -SimpleMatch 'cleaning abandoned container')) {
        throw 'Abandoned regression container was not recovered.'
    }

    # 内容不变、时间戳变化仍复用；参数、内容或工具变化必须重跑。
    $baseline = Get-RunnerResult $recovery
    if ($baseline.jobs -ne 3 -or $baseline.queue_slots -ne 2 -or $baseline.workspace_storage -ne 'overlay') {
        throw 'Wrong full regression defaults.'
    }
    (Get-Item -LiteralPath (Join-Path $fixture 'probe.lock')).LastWriteTime = (Get-Date).AddMinutes(1)
    $reused = Start-RunnerCheck all cache-same-content
    Wait-RunnerExit $reused
    if (-not (Get-RunnerResult $reused).cache_hit) { throw 'Identical full regression was not reused.' }
    $forced = Start-RunnerCheck all cache-forced -ForceRun
    Wait-RunnerExit $forced
    if ((Get-RunnerResult $forced).cache_hit) { throw 'ForceRun did not bypass result reuse.' }
    $parameters = Start-RunnerCheck all cache-new-jobs -Jobs 2
    Wait-RunnerExit $parameters
    if ((Get-RunnerResult $parameters).cache_hit) { throw 'Different parallel jobs reused a result.' }
    [IO.File]::WriteAllText((Join-Path $fixture 'extra.txt'), 'new-source-content', $utf8)
    $content = Start-RunnerCheck all cache-new-content
    Wait-RunnerExit $content
    if ((Get-RunnerResult $content).cache_hit) { throw 'Different source content reused a result.' }
    $fullFirst = Start-RunnerCheck ci cache-concurrent-first
    Wait-RunnerOutput $fullFirst current-worktree-snapshot-ok
    $fullSecond = Start-RunnerCheck ci cache-concurrent-second
    Wait-RunnerOutput $fullSecond 'Regression queue: waiting'
    Wait-RunnerExit $fullFirst
    Wait-RunnerExit $fullSecond
    if ((Get-RunnerResult $fullFirst).cache_hit -or -not (Get-RunnerResult $fullSecond).cache_hit) {
        throw 'Identical concurrent full regressions were not combined.'
    }
    $interrupted = Start-RunnerCheck ci cache-interrupted -ForceRun
    Wait-RunnerOutput $interrupted current-worktree-snapshot-ok
    Stop-Process -Id $interrupted.Process.Id -Force
    $interrupted.Process.WaitForExit()
    $afterInterruption = Start-RunnerCheck ci cache-after-interruption
    Wait-RunnerExit $afterInterruption
    if ((Get-RunnerResult $afterInterruption).cache_hit) { throw 'Interrupted rerun reused an older success.' }
    Remove-Item -LiteralPath (Join-Path $fixture 'extra.txt')

    # 修改工具入口，但不改变测试行为，验证工具内容参与复用匹配。
    $toolEntry = Join-Path $runnerDir 'container\entrypoint.sh'
    $toolOriginal = [IO.File]::ReadAllText($toolEntry)
    [IO.File]::WriteAllText($toolEntry, $toolOriginal + "`n# 自检工具变化`n", $utf8)
    $tools = Start-RunnerCheck all cache-new-tools
    Wait-RunnerExit $tools
    $toolResult = Get-RunnerResult $tools
    if ($toolResult.cache_hit -or $toolResult.tool_sha256 -eq $baseline.tool_sha256 -or
        $toolResult.image_id -eq $baseline.image_id) {
        throw 'Different tool content reused a result.'
    }
    [IO.File]::WriteAllText($toolEntry, $toolOriginal, $utf8)
    # 恢复工具上下文应直接命中原镜像，不能靠 BuildKit 重建得到同一 ID。
    $restoredTools = Start-RunnerCheck all cache-restored-tools
    Wait-RunnerExit $restoredTools
    $restoredToolResult = Get-RunnerResult $restoredTools
    if (-not $restoredToolResult.cache_hit -or $restoredToolResult.image_id -ne $baseline.image_id -or
        -not (Select-String -Quiet -LiteralPath $restoredTools.Output -Pattern '^Regression image: reusing ')) {
        throw 'Restored tool content did not reuse the original image/result.'
    }

    # 失败的完整回归不得进入成功结果复用。
    $originalProbe = [IO.File]::ReadAllText($entry)
    [IO.File]::WriteAllText($entry, $originalProbe + "`nexit 7`n", $utf8)
    foreach ($name in @('cache-failed-first', 'cache-failed-second')) {
        $failed = Start-RunnerCheck all $name
        if (-not $failed.Process.WaitForExit(60000)) { throw 'Failed full regression timed out.' }
        $failedResult = Get-RunnerResult $failed
        if ($failed.Process.ExitCode -ne 7 -or $failedResult.cache_hit) { throw 'Failed regression was reused.' }
    }
    [IO.File]::WriteAllText($entry, $originalProbe, $utf8)

    # 被取消的等待任务不能留下永久的完整回归优先标记。
    $holder = Start-RunnerCheck hold queue-cancel-holder
    Wait-RunnerOutput $holder current-worktree-snapshot-ok
    $otherHolder = Start-RunnerCheck hold queue-cancel-holder-other
    Wait-RunnerOutput $otherHolder current-worktree-snapshot-ok
    $cancelled = Start-RunnerCheck ci queue-cancel-waiter -ForceRun
    Wait-RunnerOutput $cancelled 'Regression queue: waiting'
    Stop-Process -Id $cancelled.Process.Id -Force
    $cancelled.Process.WaitForExit()
    $afterCancel = Start-RunnerCheck fast queue-after-cancel
    Wait-RunnerOutput $afterCancel current-worktree-snapshot-ok
    if ($holder.Process.HasExited -or $otherHolder.Process.HasExited) {
        throw 'Cancelled priority marker blocked the available slot.'
    }
    Wait-RunnerExit $holder
    Wait-RunnerExit $otherHolder
    Wait-RunnerExit $afterCancel
}
finally {
    foreach ($process in $processes) {
        if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
        $process.Dispose()
    }
    foreach ($directory in Get-ChildItem -Directory -LiteralPath $fixture -Filter '.tmp-regression-docker-*') {
        $id = $directory.Name.Substring('.tmp-regression-docker-'.Length)
        if ($id -notmatch '^[0-9a-f]{32}$') { throw 'Invalid fixture container ID.' }
        $leftover = & docker ps -aq --filter "name=^/padm-regression-$id$"
        if ($LASTEXITCODE -ne 0) { throw 'Cannot check fixture container cleanup.' }
        if ($leftover) {
            & docker rm --force --volumes $leftover
            if ($LASTEXITCODE -ne 0) { throw 'Fixture container cleanup failed.' }
        }
    }
    $fixtureContextTags = @(& docker image ls --format '{{.Repository}}:{{.Tag}}' --filter "reference=$fixtureImage-*")
    if ($LASTEXITCODE -ne 0) { throw 'Cannot list fixture context tags for cleanup.' }
    foreach ($tag in $fixtureContextTags) {
        if (-not $tag.StartsWith("$fixtureImage-", [StringComparison]::Ordinal) -or
            $tag.Substring("$fixtureImage-".Length) -cnotmatch '^[0-9a-f]{64}$') {
            if ($tag -eq $fixtureBaseImage) { continue }
            throw "Unexpected fixture context tag: $tag"
        }
    }
    foreach ($tag in @($fixtureImage, $fixtureBaseImage) + $fixtureContextTags | Select-Object -Unique) {
        $fixtureImageId = & docker image ls --quiet --filter "reference=$tag"
        if ($LASTEXITCODE -ne 0) { throw 'Cannot check fixture image cleanup.' }
        if ($fixtureImageId) {
            & docker image rm $tag
            if ($LASTEXITCODE -ne 0) { throw 'Fixture image cleanup failed.' }
        }
    }
}

Write-Host 'regression-docker-queue-check-ok'
Write-Host 'regression-docker-runner-check-ok'
exit 0
