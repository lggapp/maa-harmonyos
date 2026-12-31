#Requires -Version 5.1
<#
.SYNOPSIS
    下载 MaaDeps 预编译依赖并解压到指定仓库。

.DESCRIPTION
    官方 tools/maadeps-download.py 走 api.github.com 取 release 元数据，
    无 token 时返回 403 并无限重试。这里直接走 release 直链，更稳也更快。
    解压用 Windows 自带的 tar.exe（bsdtar，支持 xz）。

.PARAMETER RepoDir
    仓库根目录，例如 <kit>\MaaFramework。

.PARAMETER DepsPath
    相对仓库根的 MaaDeps 目录：MaaFramework 是 source/MaaUtils/MaaDeps，
    MAA 是 src/MaaUtils/MaaDeps。

.PARAMETER Triplet
    arm64-windows / x64-windows / arm64-linux 等。

.EXAMPLE
    .\download-maadeps.ps1 -RepoDir ..\MaaFramework -DepsPath source/MaaUtils/MaaDeps
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RepoDir,
    [Parameter(Mandatory)][string]$DepsPath,
    [string]$Triplet = 'arm64-windows',
    [string]$Version = 'v3.0.2'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Step([string]$m) { Write-Host "`n=== $m ===" -ForegroundColor Cyan }
function Note([string]$m) { Write-Host "    $m" -ForegroundColor DarkGray }
function Fail([string]$m) { Write-Host "`n[失败] $m" -ForegroundColor Red; exit 1 }

$RepoDir = (Resolve-Path $RepoDir).Path
$DepsDir = Join-Path $RepoDir $DepsPath

if (Test-Path (Join-Path $DepsDir 'cmake')) {
    Note "依赖已存在，跳过: $DepsDir"
    exit 0
}

$asset = "MaaDeps-$Triplet.tar.xz"
$url = "https://github.com/MaaXYZ/MaaDeps/releases/download/$Version/$asset"
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) $asset

Step "下载 $asset"
Note $url
$curl = Get-Command curl.exe -ErrorAction SilentlyContinue
if ($curl) {
    & curl.exe -L --fail --retry 3 --retry-delay 2 -o $tmp $url
    if ($LASTEXITCODE -ne 0) { Fail "下载失败，检查网络或改用离线包手动解压到 $DepsDir" }
} else {
    Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
}
$size = [math]::Round((Get-Item $tmp).Length / 1MB)
Note "已下载 $size MB"

Step "解压到 $DepsDir"
New-Item -ItemType Directory -Force -Path $DepsDir | Out-Null
$tar = Get-Command tar.exe -ErrorAction SilentlyContinue
if (-not $tar) { Fail '未找到 tar.exe（Windows 10 1803+ 自带），请手动解压' }
& tar.exe -xf $tmp -C $DepsDir
if ($LASTEXITCODE -ne 0) { Fail '解压失败，可能是下载不完整' }
Remove-Item $tmp -Force -ErrorAction SilentlyContinue

if (-not (Test-Path (Join-Path $DepsDir 'cmake'))) {
    Fail "解压后未找到 $DepsDir\cmake，包结构可能不符预期"
}
Note '完成'
