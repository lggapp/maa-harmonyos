#Requires -Version 5.1
<#
.SYNOPSIS
    准备 Windows ARM64 上的 MAA 鸿蒙构建环境。

.DESCRIPTION
    用 winget 装命令行工具，再用 vswhere 核对 Visual Studio 的 ARM64 工具集。
    Visual Studio 2026 目前没有稳定的 winget 包，需要手动装：
      · 下载 VS 2026（x64 版即可，ARM 机器上走模拟运行）
      · 安装器里「导入配置」选择本目录的 vs-components.vsconfig
    装完再跑一次本脚本做核对。

.EXAMPLE
    .\install-env.ps1
    .\install-env.ps1 -CheckOnly
#>
[CmdletBinding()]
param(
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Step([string]$m) { Write-Host "`n=== $m ===" -ForegroundColor Cyan }
function Note([string]$m) { Write-Host "    $m" -ForegroundColor DarkGray }
function Ok([string]$m) { Write-Host "    [OK] $m" -ForegroundColor Green }
function Bad([string]$m) { Write-Host "    [缺] $m" -ForegroundColor Red }

$armHost = $env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64'
Step '0. 主机架构'
if ($armHost) { Ok "ARM64（PROCESSOR_ARCHITECTURE=$env:PROCESSOR_ARCHITECTURE）" }
else { Bad "未检测到 ARM64，产物架构会是 x64" }

# ------------------------------------------------------------ 1. 命令行工具
Step '1. 命令行工具'

$tools = @(
    @{ Id = 'Git.Git';              Cmd = 'git';    Name = 'Git' },
    @{ Id = 'Kitware.CMake';        Cmd = 'cmake';  Name = 'CMake 3.28+' },
    @{ Id = 'Python.Python.3.12';   Cmd = 'python'; Name = 'Python 3' },
    @{ Id = 'Microsoft.DotNet.SDK.10'; Cmd = 'dotnet'; Name = '.NET SDK 10' }
)

foreach ($t in $tools) {
    if (Get-Command $t.Cmd -ErrorAction SilentlyContinue) {
        $v = ''
        try { $v = (& $t.Cmd --version 2>$null | Select-Object -First 1) } catch { }
        Ok "$($t.Name)  $v"
        continue
    }
    if ($CheckOnly) { Bad $t.Name; continue }

    Note "winget install $($t.Id)"
    & winget install --id $t.Id -e --accept-package-agreements --accept-source-agreements --silent
    if ($LASTEXITCODE -ne 0) {
        Bad "$($t.Name) 安装失败，手动装：winget install --id $($t.Id) -e"
    } else {
        Ok "$($t.Name) 已安装（新开终端生效）"
    }
}

# CMake 版本单独卡一道
if (Get-Command cmake -ErrorAction SilentlyContinue) {
    $line = (& cmake --version | Select-Object -First 1)
    if ($line -match '(\d+)\.(\d+)\.(\d+)') {
        $cv = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])"
        if ($cv -lt [version]'3.28.0') { Bad "CMake $cv 低于 3.28，两个仓库都会在 configure 阶段中止" }
    }
}

# ------------------------------------------------------------ 2. Visual Studio
Step '2. Visual Studio 2026 + ARM64 工具集'

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) {
    Bad '未找到 Visual Studio Installer'
    Write-Host @'
    安装步骤：
      1. 下载 Visual Studio 2026（Community 即可，x64 版）
      2. 安装器里「更多」→「导入配置」→ 选 environment\vs-components.vsconfig
      3. 装完重跑本脚本
'@ -ForegroundColor Yellow
    exit 1
}

$vsVersion = & $vswhere -latest -products * -property installationVersion
if ($vsVersion) { Ok "Visual Studio $vsVersion" } else { Bad '未安装 Visual Studio' }
if ($vsVersion -and ($vsVersion -split '\.')[0] -ne '18') {
    Bad "MAA 的 CMake 预设写死生成器「Visual Studio 18 2026」，当前是 VS $(($vsVersion -split '\.')[0])"
}

$armTools = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.ARM64 -property installationPath
if ($armTools) { Ok 'MSVC ARM64 生成工具' }
else { Bad '缺 MSVC ... ARM64 生成工具 —— VS Installer → 修改 → 单个组件 里勾上' }

$sdk = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.Windows11SDK.26100 -property installationPath
if ($sdk) { Ok 'Windows 11 SDK 10.0.26100' }
else { Bad '缺 Windows 11 SDK 10.0.26100 —— 构建脚本传的 CMAKE_SYSTEM_VERSION 依赖它' }

# ------------------------------------------------------------ 3. 汇总
Step '3. 结论'
$blockers = @()
if (-not $armHost) { $blockers += '不是 ARM64 主机' }
if (-not $vsVersion) { $blockers += '无 Visual Studio' }
elseif (($vsVersion -split '\.')[0] -ne '18') { $blockers += 'VS 版本不是 18（2026）' }
if (-not $armTools) { $blockers += '无 ARM64 工具集' }
if (-not $sdk) { $blockers += '无 Windows 11 SDK 10.0.26100' }
if (-not (Get-Command cmake -ErrorAction SilentlyContinue)) { $blockers += '无 cmake' }

if ($blockers.Count -eq 0) {
    Write-Host "`n可以开始构建：..\scripts\build-win-arm64.ps1" -ForegroundColor Green
} else {
    Write-Host "`n还有阻断项：" -ForegroundColor Yellow
    $blockers | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}
