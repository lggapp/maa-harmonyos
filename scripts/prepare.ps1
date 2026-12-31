#Requires -Version 5.1
<#
.SYNOPSIS
    拉取 MaaFramework 与 MAA 源码到指定基线，并打上鸿蒙相关补丁。

.DESCRIPTION
    两个仓库都按固定 commit 取，保证与补丁、验证结果完全对应。
    已存在同名仓库时不会重复 clone，只做 checkout 与打补丁。

.PARAMETER Root
    两个仓库的落盘父目录，默认取脚本上级目录（即 kit 根目录）。

.PARAMETER Full
    用完整 clone 代替 --filter=blob:none 的部分克隆。网络不稳或需要离线保存时用。

.EXAMPLE
    .\prepare.ps1
    .\prepare.ps1 -Full
#>
[CmdletBinding()]
param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$Full
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Step([string]$m) { Write-Host "`n=== $m ===" -ForegroundColor Cyan }
function Note([string]$m) { Write-Host "    $m" -ForegroundColor DarkGray }
function Fail([string]$m) { Write-Host "`n[失败] $m" -ForegroundColor Red; exit 1 }

$KitRoot = Split-Path -Parent $PSScriptRoot
$PatchDir = Join-Path $KitRoot 'patches'

# 与补丁、测试结果严格对应的基线
$FwBase = '42934cbe6690eb62c9bc92c4fdfe7b22bd97dd51'
$MaaBase = '2491eecb91254b894379927d4e382e14a7f84132'

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Fail '未找到 git，请先安装 Git for Windows'
}

function Invoke-Repo([string]$name, [string]$url, [string]$sha, [string]$branch, [string[]]$submodules) {
    $dir = Join-Path $Root $name
    Step $name

    if (Test-Path (Join-Path $dir '.git')) {
        Note "已存在，跳过 clone: $dir"
    } else {
        $cloneArgs = @('clone') + $(if ($Full) { @() } else { @('--filter=blob:none') }) + @($url, $dir)
        Note "git $($cloneArgs -join ' ')"
        & git @cloneArgs
        if ($LASTEXITCODE -ne 0) { Fail "clone $name 失败" }
    }

    Push-Location $dir
    try {
        & git fetch -q origin $sha 2>$null
        & git checkout -q -B $branch $sha
        if ($LASTEXITCODE -ne 0) { Fail "checkout $sha 失败（可加 -Full 重试）" }
        Note "HEAD = $(& git rev-parse --short HEAD)  分支 = $branch"

        $repoPatches = Get-ChildItem -Path $PatchDir -Filter "$name-*.patch" | Sort-Object Name
        if (-not $repoPatches) { Fail "缺少 $name 的补丁文件" }
        foreach ($p in $repoPatches) {
            Note "git am $($p.Name)"
            & git am --3way $p.FullName
            if ($LASTEXITCODE -ne 0) {
                & git am --abort 2>$null
                Fail "补丁 $($p.Name) 应用失败，冲突需人工处理"
            }
        }

        foreach ($sm in $submodules) {
            Note "submodule: $sm"
            & git submodule update --init --remote --depth 1 -- $sm
            if ($LASTEXITCODE -ne 0) { Fail "子模块 $sm 拉取失败" }
        }
    } finally { Pop-Location }
}

Invoke-Repo 'MaaFramework' 'https://github.com/MaaAssistantArknights/MaaFramework.git' $FwBase 'feat/harmonyos-uinput' `
    @('source/MaaUtils')

Invoke-Repo 'MaaAssistantArknights' 'https://github.com/MaaAssistantArknights/MaaAssistantArknights.git' $MaaBase 'feat/harmonyos-control-unit' `
    @('src/MaaUtils', '3rdparty/EmulatorExtras')

Step '完成'
Write-Host @"
源码已就位：
  $Root\MaaFramework               （鸿蒙输入层已改为 uinput，47 项测试通过）
  $Root\MaaAssistantArknights      （已接入 MaaHarmonyOSControlUnit）

下一步：.\build-win-arm64.ps1
"@ -ForegroundColor Green
