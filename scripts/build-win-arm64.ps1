#Requires -Version 5.1
<#
.SYNOPSIS
    在 Windows ARM64 上构建 MAA + 鸿蒙控制单元。

.DESCRIPTION
    顺序：环境检查 → 拉依赖 → 编 MaaFramework（含 uinput 改造）→ 编 MAA
    （含 MaaHarmonyOSControlUnit 接入）→ 拷 DLL → dumpbin 校验架构与依赖。
    任一步失败即停，并给出下一步该查什么。

.PARAMETER Root
    含 MaaFramework 与 MaaAssistantArknights 的父目录，默认脚本上级目录。

.PARAMETER SkipDeps
    跳过依赖下载（已解压过 MaaDeps 时用）。

.PARAMETER SkipFramework
    跳过 MaaFramework 编译，直接用已有产物里的 MaaHarmonyOSControlUnit.dll。

.PARAMETER SkipGui
    不构建 WPF 界面。

.EXAMPLE
    .\build-win-arm64.ps1
    .\build-win-arm64.ps1 -SkipDeps -SkipFramework
#>
[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$SkipDeps,
    [switch]$SkipFramework,
    [switch]$SkipGui
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Step([string]$m) { Write-Host "`n=== $m ===" -ForegroundColor Cyan }
function Note([string]$m) { Write-Host "    $m" -ForegroundColor DarkGray }
function Fail([string]$m) { Write-Host "`n[失败] $m" -ForegroundColor Red; exit 1 }

$FwDir = Join-Path $Root 'MaaFramework'
$MaaDir = Join-Path $Root 'MaaAssistantArknights'
$MaaInstall = Join-Path $MaaDir 'install'

# ---------------------------------------------------------------- 0. 环境检查
Step '0. 环境检查'

if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64' -and $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') {
    Note 'x64 模拟进程跑在 ARM64 上，可交叉编译 ARM64 目标'
} elseif ($env:PROCESSOR_ARCHITECTURE -ne 'ARM64') {
    Fail '未检测到 ARM64 主机'
}

if (-not (Get-Command cmake -ErrorAction SilentlyContinue)) { Fail '未找到 cmake，需要 3.28+' }
$verLine = (& cmake --version | Select-Object -First 1)
if ($verLine -match '(\d+)\.(\d+)\.(\d+)') { $cv = [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])" }
else { Fail "无法解析 cmake 版本: $verLine" }
Note "cmake $cv"
if ($cv -lt [version]'3.28.0') { Fail "MAA 要求 CMake 3.28+，当前 $cv。winget install Kitware.CMake" }

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) { Fail '未找到 vswhere，请安装 Visual Studio 2026' }

$vsVersion = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.ARM64 -property installationVersion
if (-not $vsVersion) {
    Fail @'
没有找到带「MSVC v143/v144 - ARM64 生成工具」的 Visual Studio。
VS Installer 里需要勾选：使用 C++ 的桌面开发 + MSVC ... ARM64 生成工具 + Windows 11 SDK (10.0.26100)
'@
}
Note "Visual Studio $vsVersion"
if (($vsVersion -split '\.')[0] -ne '18') {
    Fail "MAA 的预设写死生成器「Visual Studio 18 2026」，当前是 VS $(($vsVersion -split '\.')[0])。必须装 VS2026"
}

if (-not (Test-Path $FwDir)) { Fail "未找到 $FwDir，先跑 prepare.ps1" }
if (-not (Test-Path $MaaDir)) { Fail "未找到 $MaaDir，先跑 prepare.ps1" }

# ---------------------------------------------------------------- 1. 依赖
if (-not $SkipDeps) {
    Step '1. 下载 MaaDeps（arm64-windows）'
    & (Join-Path $PSScriptRoot 'download-maadeps.ps1') -RepoDir $FwDir -DepsPath 'source/MaaUtils/MaaDeps' -Triplet 'arm64-windows'
    if ($LASTEXITCODE -ne 0) { exit 1 }
    & (Join-Path $PSScriptRoot 'download-maadeps.ps1') -RepoDir $MaaDir -DepsPath 'src/MaaUtils/MaaDeps' -Triplet 'arm64-windows'
    if ($LASTEXITCODE -ne 0) { exit 1 }
}

# ---------------------------------------------------- 2. MaaFramework（含 uinput）
if (-not $SkipFramework) {
    Step '2. 编译 MaaFramework（MSVC 2022 ARM）'
    Push-Location $FwDir
    try {
        Step '2.1 configure'
        & cmake --preset 'MSVC 2022 ARM' `
            '-DMAADEPS_TRIPLET=maa-arm64-windows' `
            '-DCMAKE_SYSTEM_VERSION=10.0.26100.0'
        if ($LASTEXITCODE -ne 0) { Fail 'configure 失败：确认 Windows SDK 10.0.26100' }

        Step '2.2 build'
        & cmake --build build --preset 'MSVC 2022 ARM - RelWithDebInfo' --parallel
        if ($LASTEXITCODE -ne 0) { Fail 'MaaFramework 编译失败' }
    } finally { Pop-Location }
}

Step '2.3 定位 MaaHarmonyOSControlUnit.dll'
$fwDll = Get-ChildItem -Path (Join-Path $FwDir 'build') -Filter 'MaaHarmonyOSControlUnit.dll' -Recurse -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $fwDll) { Fail '未找到 MaaHarmonyOSControlUnit.dll，先完成第 2 步' }
Note $fwDll.FullName

# --------------------------------------------------------------- 3. MAA
Step '3. 编译 MAA（windows-publish-arm64）'
Push-Location $MaaDir
try {
    Step '3.1 configure'
    & cmake -B build --preset windows-publish-arm64
    if ($LASTEXITCODE -ne 0) { Fail 'configure 失败' }

    Step '3.2 build'
    & cmake --build build --preset windows-publish-arm64 --parallel
    if ($LASTEXITCODE -ne 0) { Fail 'MaaCore 编译失败' }
    & cmake --build build --target MAA.Updater --config RelWithDebInfo --parallel
    if ($LASTEXITCODE -ne 0) { Fail 'MAA.Updater 编译失败' }

    Step '3.3 install'
    & cmake --install build --config RelWithDebInfo
    if ($LASTEXITCODE -ne 0) { Fail 'install 失败' }
} finally { Pop-Location }

# ------------------------------------------------------------------ 4. WPF
if (-not $SkipGui) {
    Step '4. 构建 WPF 界面（ARM64）'
    Push-Location $MaaDir
    try {
        $gj = Join-Path $MaaDir 'global.json'
        if (-not (Test-Path $gj)) {
            '{"sdk":{"version":"10.0.302","rollForward":"disable"}}' | Set-Content -Path $gj -Encoding ascii
            Note '已写入 global.json（要求 .NET SDK 10.0.302）'
        }
        if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { Fail '未找到 dotnet，装 .NET SDK 10.0.302' }
        & dotnet publish 'src/MaaWpfGui/MaaWpfGui.csproj' -c Release -p:Platform=ARM64 -o install
        if ($LASTEXITCODE -ne 0) { Fail 'WPF 构建失败' }
    } finally { Pop-Location }
}

# --------------------------------------------------- 5. 放置鸿蒙控制单元
Step '5. 拷 MaaHarmonyOSControlUnit.dll 到 install'
if (-not (Test-Path $MaaInstall)) { Fail "install 目录不存在: $MaaInstall" }
Copy-Item $fwDll.FullName (Join-Path $MaaInstall 'MaaHarmonyOSControlUnit.dll') -Force
Note $MaaInstall

# --------------------------------------------------------------- 6. 校验
Step '6. 校验架构与依赖'
$dumpbin = & $vswhere -latest -find '**\Hostx64\x64\dumpbin.exe' | Select-Object -First 1
if (-not $dumpbin) { $dumpbin = & $vswhere -latest -find '**\Hostx64\arm64\dumpbin.exe' | Select-Object -First 1 }

if ($dumpbin) {
    foreach ($f in @('MaaCore.dll', 'MaaHarmonyOSControlUnit.dll')) {
        $p = Join-Path $MaaInstall $f
        if (Test-Path $p) {
            $line = & $dumpbin /headers $p 2>$null | Select-String -Pattern 'machine \(' | Select-Object -First 1
            if ($line -match 'ARM64') {
                Write-Host ("    {0,-32} ARM64 OK" -f $f) -ForegroundColor Green
            } else {
                Write-Host ("    {0,-32} {1}" -f $f, $line.Line.Trim()) -ForegroundColor Red
            }
        }
    }

    $dep = Join-Path $MaaInstall 'MaaHarmonyOSControlUnit.dll'
    if (Test-Path $dep) {
        Write-Host "`n    MaaHarmonyOSControlUnit.dll 依赖检查：" -ForegroundColor Yellow
        & $dumpbin /dependents $dep 2>$null | Select-String -Pattern '\.dll' | ForEach-Object {
            $name = $_.Line.Trim()
            if (Test-Path (Join-Path $MaaInstall $name)) {
                Write-Host ("      [就绪] {0}" -f $name) -ForegroundColor DarkGray
            } else {
                Write-Host ("      [缺失] {0}" -f $name) -ForegroundColor Red
            }
        }
        Note '有 [缺失] 的，从 MaaFramework\build\bin\RelWithDebInfo 拷同名 DLL 到 install'
    }
} else {
    Note '未找到 dumpbin，跳过架构校验'
}

Step '完成'
Write-Host @"
产物：$MaaInstall

最后一步（连设备）：
  1. 编辑 $MaaDir\resource\config.json，在 connection 数组里加一项，configName 必须是 MaaFw，
     extras 填 control_unit / hdc_path / hdc_serial
  2. 先用 hdc list targets 确认设备可见
  3. MAA 界面触控模式选「MaaFw」
"@ -ForegroundColor Green
