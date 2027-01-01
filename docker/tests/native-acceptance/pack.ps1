#requires -Version 7.3
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$ImageManifest,
    [switch]$WorkspaceSnapshot
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not $IsWindows) { throw '请在装有 Docker Desktop 的 Windows 上打包。' }

$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..'))
$outputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
$outputParent = Get-Item -LiteralPath ([IO.Path]::GetDirectoryName($outputPath))
if (-not $outputParent.PSIsContainer -or (Test-Path -LiteralPath $outputPath)) {
    throw '输出目录须为现有目录下尚不存在的路径。'
}

$references = [ordered]@{
    xray = 'padm-local/padm-xray:control-4c4b'
    'sing-box' = 'padm-local/padm-sing-box:tls-3b4'
    nginx = 'padm-local/padm-nginx:control-4c4b'
    ops = 'padm-local/padm-ops:control-4c4b'
    net = 'padm-local/padm-net:control-4c4b'
}
$requested = $null
if ($ImageManifest) {
    $requested = Get-Content -Raw -LiteralPath $ImageManifest | ConvertFrom-Json -AsHashtable
    if ($requested -isnot [Collections.IDictionary] -or
        $requested.Count -ne $references.Count -or
        (Compare-Object @($references.Keys) @($requested.Keys) -CaseSensitive)) {
        throw '镜像清单须包含 xray、sing-box、nginx、ops 和 net。'
    }
}

function Get-LocalImage {
    param([string]$Reference)
    $json = & $docker image inspect $Reference
    if ($LASTEXITCODE -ne 0) { throw "缺少本地镜像 $Reference" }
    $images = ConvertFrom-Json -InputObject ($json -join "`n") -NoEnumerate
    if ($images.Count -ne 1 -or $images[0].Os -cne 'linux' -or
        $images[0].Architecture -cne 'amd64' -or $images[0].Id -cnotmatch '^sha256:[a-f0-9]{64}$') {
        throw "镜像不是单一的 Linux amd64 镜像 $Reference"
    }
    $images[0]
}

$docker = (Get-Command docker.exe -CommandType Application).Source
$platform = & $docker version --format '{{.Server.Os}}/{{.Server.Arch}}'
if ($LASTEXITCODE -ne 0 -or $platform -cne 'linux/amd64') { throw '需要 Linux amd64 Docker 引擎。' }
$toolImage = Get-LocalImage 'padm-regression:local'
$manifest = [ordered]@{}
$tags = [Collections.Generic.List[string]]::new()
foreach ($name in $references.Keys) {
    $tag = $references[$name]
    if ($requested) {
        $entry = $requested[$name]
        if ($entry -isnot [Collections.IDictionary] -or
            (([string]$entry.reference) -cnotmatch '^([a-z0-9][a-z0-9._:/-]*:[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127})@sha256:[a-f0-9]{64}$') -or
            $entry.image_id -cnotmatch '^sha256:[a-f0-9]{64}$') {
            throw "镜像清单条目无效 $name"
        }
        $tag = ([string]$entry.reference -split '@', 2)[0]
    }
    $info = Get-LocalImage $tag
    if ($info.Descriptor.digest -cnotmatch '^sha256:[a-f0-9]{64}$' -or $info.RepoTags -cnotcontains $tag) {
        throw "本地镜像缺少正确的标签或摘要 $tag"
    }
    $reference = "$tag@$($info.Descriptor.digest)"
    if ($requested -and ($reference -cne $entry.reference -or $info.Id -cne $entry.image_id)) {
        throw "本地镜像与清单不一致 $name"
    }
    if ($tags.Contains($tag)) { throw "本地镜像标签重复 $tag" }
    $tags.Add($tag)
    $manifest[$name] = [ordered]@{ reference = $reference; image_id = $info.Id }
}

$overrides = [ordered]@{}
$sourceFiles = @('run.py', 'bridge.py', 'bridge.sh', 'tun.sh', 'timer.sh', 'pack.ps1', 'test.py', 'timer-cleanup-test.sh', 'README.md')
$overlayPaths = @($sourceFiles | ForEach-Object { "docker/tests/native-acceptance/$_" }) + 'docker/tests/tun-real.sh'
Push-Location -LiteralPath $repo
try {
    $commit = C:\Program` Files\Git\cmd\git.exe rev-parse --verify HEAD
    if ($LASTEXITCODE -ne 0 -or $commit -cnotmatch '^[a-f0-9]{40}$') { throw '无法记录源码提交。' }
    $status = C:\Program` Files\Git\cmd\git.exe status --porcelain=v1
    if ($LASTEXITCODE -ne 0) { throw '无法核对 Git 工作区。' }
    if ($status -and -not $WorkspaceSnapshot) { throw '工作区有未提交内容，提交后再打包。' }
    if ($WorkspaceSnapshot) {
        $encoding = [Text.UTF8Encoding]::new($false, $true)
        foreach ($path in $overlayPaths) {
            if (-not (Test-Path -LiteralPath $path)) { continue }
            $item = Get-Item -LiteralPath $path
            if ($item.PSIsContainer -or $item.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint) -or
                $item.Directory.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) {
                throw "拒绝打包非普通文件 $path"
            }
            $content = [IO.File]::ReadAllText($item.FullName, $encoding).Replace("`r`n", "`n")
            $overrides[$path] = [Convert]::ToBase64String($encoding.GetBytes($content))
        }
        Write-Warning "打包工作区验收文件，REVISION 记录基线 $commit。"
    }

    New-Item -ItemType Directory -Path $outputPath | Out-Null
    $inputs = @('src.tar', 'images.tar', 'node-images.json', 'overrides.json', 'REVISION')
    $outputs = @('kit.tar.gz', 'kit.tar.gz.sha256')
    $completed = $false
    try {
        $sourceArchive = Join-Path $outputPath 'src.tar'
        C:\Program` Files\Git\cmd\git.exe -c core.eol=lf -c core.autocrlf=false archive --format=tar --output=$sourceArchive $commit
        if ($LASTEXITCODE -ne 0) { throw '源码归档失败。' }
        $manifestJson = $manifest | ConvertTo-Json -Depth 4 -Compress
        $manifestKey = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
            [Text.Encoding]::UTF8.GetBytes($manifestJson)))
        $userKey = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $cache = Join-Path $repo ".tmp-regression-shared-$userKey/node-images-$manifestKey.tar"
        $imageArchive = Join-Path $outputPath 'images.tar'
        if (Test-Path -LiteralPath $cache -PathType Leaf) {
            Copy-Item -LiteralPath $cache -Destination $imageArchive
        } else {
            & $docker image save --platform linux/amd64 --output $imageArchive @tags
            if ($LASTEXITCODE -ne 0) { throw '本地镜像导出失败。' }
        }
        [IO.File]::WriteAllText((Join-Path $outputPath 'node-images.json'), $manifestJson + "`n")
        [IO.File]::WriteAllText((Join-Path $outputPath 'overrides.json'), ($overrides | ConvertTo-Json -Compress))
        [IO.File]::WriteAllText((Join-Path $outputPath 'REVISION'), $commit + "`n")

        # 在 Linux 归档中保留执行权限，且不写入用于解包的父目录条目。
        $pack = @'
set -euo pipefail
umask 022
export LC_ALL=C
cd "$(mktemp -d)"
mkdir src
tar -xf /out/src.tar -C src
test -z "$(find src ! -type f ! -type d -print -quit)"
python3 - <<'PY'
import base64
import json
from pathlib import Path

for relative, encoded in json.loads(Path("/out/overrides.json").read_text()).items():
    path = Path("src", relative)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(base64.b64decode(encoded, validate=True))
PY
for file in run.py bridge.py bridge.sh tun.sh timer.sh; do test -s "src/docker/tests/native-acceptance/$file"; done
if grep -q $'\r' src/versions.lock; then
    printf 'versions.lock 含有 CR 字节\n' >&2
    exit 1
fi
tar -xOf /out/images.tar index.json | jq -e --slurpfile inputs /out/node-images.json '
    .manifests as $saved |
    ($saved | length) == ($inputs[0] | length) and
    all($inputs[0][];
        (.reference | split("@")) as [$tag, $digest] |
        any($saved[];
            .digest == $digest and (.annotations["io.containerd.image.name"] as $name |
                $name == $tag or $name == "docker.io/\($tag)" or $name == "docker.io/library/\($tag)")))
' >/dev/null
for tool in docker dockerd docker-init docker-proxy ctr containerd-shim-runc-v2 runc; do
    install -Dm755 "/usr/local/bin/$tool" "bin/$tool"
done
for plugin in docker-compose docker-buildx; do
    install -Dm755 "/usr/local/libexec/docker/cli-plugins/$plugin" "libexec/docker/cli-plugins/$plugin"
done
cp /out/REVISION /out/node-images.json /out/images.tar .
files=(REVISION bin images.tar libexec node-images.json src)
find "${files[@]}" -type f -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS
sha256sum --strict --check --status SHA256SUMS
tar --sort=name --numeric-owner --owner=0 --group=0 -czf /out/kit.tar.gz SHA256SUMS "${files[@]}"
cd /out
sha256sum kit.tar.gz >kit.tar.gz.sha256
'@
        $pack = $pack.Replace("`r`n", "`n")
        $mount = 'type=bind,"source={0}",target=/out' -f $outputPath
        & $docker run --rm --pull never --platform linux/amd64 --network none --cap-drop ALL `
            --security-opt no-new-privileges --mount $mount --entrypoint /bin/bash $toolImage.Id -c $pack
        if ($LASTEXITCODE -ne 0 -or
            -not (Test-Path -LiteralPath (Join-Path $outputPath 'kit.tar.gz.sha256'))) {
            throw 'Linux 验收包生成失败。'
        }
        $completed = $true
    } finally {
        foreach ($file in $inputs) { [IO.File]::Delete((Join-Path $outputPath $file)) }
        if (-not $completed) {
            foreach ($file in $outputs) { [IO.File]::Delete((Join-Path $outputPath $file)) }
            if (-not [IO.Directory]::EnumerateFileSystemEntries($outputPath).GetEnumerator().MoveNext()) {
                [IO.Directory]::Delete($outputPath)
            }
        }
    }
} finally {
    Pop-Location
}

Get-Item -LiteralPath (Join-Path $outputPath 'kit.tar.gz'), (Join-Path $outputPath 'kit.tar.gz.sha256')
