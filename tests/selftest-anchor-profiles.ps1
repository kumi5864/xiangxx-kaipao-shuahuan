#requires -Version 5.1
# 锚点档案自测（离线）：档案完整性、自动/手动选择、切换时快照当前配置、保护非模板配置。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\anchor-profiles.ps1')

$tmp = Join-Path $v2 ('out\selftest_anchor_' + [guid]::NewGuid().ToString('N'))
$tmpCfg = Join-Path $tmp 'config'
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
Copy-Item -LiteralPath (Join-Path $v2 'config') -Destination $tmpCfg -Recurse -Force
$backupDir = Join-Path $tmpCfg 'template-backups'
if (Test-Path -LiteralPath $backupDir) { Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue }
$activePath = Join-Path $tmpCfg 'anchor-profiles\active.json'
if (Test-Path -LiteralPath $activePath) { Remove-Item -LiteralPath $activePath -Force -ErrorAction SilentlyContinue }
$script:V2ConfigDir = $tmpCfg
$script:V2OutDir = Join-Path $tmp 'out'
$script:V2OcrDir = Join-Path $script:V2OutDir 'ocr'
$script:V2LogDir = Join-Path $script:V2OutDir 'logs'
New-Item -ItemType Directory -Force -Path $script:V2OutDir, $script:V2OcrDir, $script:V2LogDir | Out-Null

$script:pass = 0; $script:fail = 0
function Assert-Anchor {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

try {
    Write-Host ''
    Write-Host '=== 档案完整性 / 默认选择 ===' -ForegroundColor Cyan
    $profiles = @(Get-V2AnchorProfileList)
    Assert-Anchor '存在 default-2k 和 1920x1080 两个档案' (($profiles.Id -contains 'default-2k') -and ($profiles.Id -contains '1920x1080') -and $profiles.Count -eq 2)
    $allComplete = $true
    foreach ($p in $profiles) {
        foreach ($n in @('profile.json','init.json','state.json','room.json','copycode.json','joinroom.json','battle.json','team.json')) {
            if (-not (Test-Path -LiteralPath (Join-Path $p.Dir $n))) { $allComplete = $false }
        }
        if (-not (Test-Path -LiteralPath (Join-Path $p.Dir 'templates'))) { $allComplete = $false }
    }
    Assert-Anchor '两个档案都含 profile.json、7 个模板配置和 templates 目录' $allComplete
    $tplCount = @(Get-ChildItem -LiteralPath (Join-Path $profiles[0].Dir 'templates') -Recurse -File).Count
    Assert-Anchor ('档案模板数量完整（{0} 个）' -f $tplCount) ($tplCount -ge 30)
    $defProf = @($profiles | Where-Object { $_.Id -eq 'default-2k' })[0]
    $manProf = @($profiles | Where-Object { $_.Id -eq '1920x1080' })[0]
    $defHash = (Get-FileHash -LiteralPath (Join-Path $defProf.Dir 'templates\state\main_start.png')).Hash
    $manHash = (Get-FileHash -LiteralPath (Join-Path $manProf.Dir 'templates\state\main_start.png')).Hash
    Assert-Anchor '默认 2K 与 1920x1080 手动档案的 main_start 模板不同' ($defHash -ne $manHash)

    $wa2k = [pscustomobject]@{ X = 0; Y = 0; Width = 2560; Height = 1400 }
    $wa1610 = [pscustomobject]@{ X = 0; Y = 0; Width = 2560; Height = 1560 }
    $wa1080 = [pscustomobject]@{ X = 0; Y = 0; Width = 1920; Height = 1032 }
    Set-V2AnchorProfileSelection -Mode auto
    $s2k = Get-V2AnchorSelectedProfile -WorkingArea $wa2k
    $s1610 = Get-V2AnchorSelectedProfile -WorkingArea $wa1610
    $s1080 = Get-V2AnchorSelectedProfile -WorkingArea $wa1080
    Assert-Anchor '自动：2560x1440 选 default-2k' ([string]$s2k.Profile.Id -eq 'default-2k')
    Assert-Anchor '自动：16:10 2K（2560x1600）也选 default-2k' ([string]$s1610.Profile.Id -eq 'default-2k')
    Assert-Anchor '自动：1920x1080 选 1920x1080 档案' ([string]$s1080.Profile.Id -eq '1920x1080')

    Set-V2AnchorProfileSelection -Mode manual -ManualProfile 'default-2k'
    $manual = Get-V2AnchorSelectedProfile -WorkingArea $wa1080
    Assert-Anchor '手动指定 default-2k 时，1080p 屏幕也强制用默认档案' ([string]$manual.Profile.Id -eq 'default-2k' -and [string]$manual.Mode -eq 'manual')
    Set-V2AnchorProfileSelection -Mode auto

    Write-Host ''
    Write-Host '=== 切换与快照保护 ===' -ForegroundColor Cyan
    $settingsHash = (Get-FileHash -LiteralPath (Join-Path $tmpCfg 'settings.json')).Hash
    $sync1 = Sync-V2AnchorProfile -WorkingArea $wa1080
    Assert-Anchor '首次同步：应用 1920x1080 并写入 active' ([bool]$sync1.Changed -and [string]$sync1.Active -eq '1920x1080' -and (Get-V2ActiveAnchorProfile).Id -eq '1920x1080') ("sync=" + $sync1 | ConvertTo-Json -Compress)
    # 模拟用户在 1920x1080 下重新框选了一个模板 / 改了锚点
    $manualStatePath = Join-Path $tmpCfg 'state.json'
    $ms = Get-Content -Raw -Encoding UTF8 -LiteralPath $manualStatePath | ConvertFrom-Json
    $origCx = [int]$ms.pages.home.templates[0].cx
    $ms.pages.home.templates[0].cx = $origCx + 7
    Write-V2JsonAtomic -Path $manualStatePath -Data $ms
    $sync2 = Sync-V2AnchorProfile -WorkingArea $wa2k
    $snapState = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'anchor-profiles\1920x1080\state.json') | ConvertFrom-Json
    $defStatePath = Join-Path $tmpCfg 'anchor-profiles\default-2k\state.json'
    $defState = Get-Content -Raw -Encoding UTF8 -LiteralPath $defStatePath | ConvertFrom-Json
    $curState = Get-Content -Raw -Encoding UTF8 -LiteralPath $manualStatePath | ConvertFrom-Json
    Assert-Anchor '切到 2K 前先把当前 1080p 手动修改快照回 1920x1080 档案' ([string]$sync2.Snapshot -eq '1920x1080' -and [int]$snapState.pages.home.templates[0].cx -eq ($origCx + 7))
    Assert-Anchor '切到 default-2k 后 config 用回默认配置' ([string]$sync2.Active -eq 'default-2k' -and [int]$curState.pages.home.templates[0].cx -eq [int]$defState.pages.home.templates[0].cx)
    $sync3 = Sync-V2AnchorProfile -WorkingArea $wa1080
    $curState2 = Get-Content -Raw -Encoding UTF8 -LiteralPath $manualStatePath | ConvertFrom-Json
    Assert-Anchor '再切回 1920x1080：恢复手动修改后的锚点' ([string]$sync3.Active -eq '1920x1080' -and [int]$curState2.pages.home.templates[0].cx -eq ($origCx + 7))
    Assert-Anchor '切换不会改 settings.json 等非模板配置' ((Get-FileHash -LiteralPath (Join-Path $tmpCfg 'settings.json')).Hash -eq $settingsHash)

    Write-Host ''
    Write-Host '=== 入口 / 手动脚本 ===' -ForegroundColor Cyan
    $uiText = [IO.File]::ReadAllText((Join-Path $v2 'ui.ps1'), [Text.Encoding]::UTF8)
    $batPath = Join-Path $v2 '锚点切换.bat'
    $swPath = Join-Path $v2 'switch-anchors.ps1'
    Assert-Anchor 'ui.ps1 启动时自动同步锚点档案，并在 UI 自测时跳过' ($uiText.Contains('Sync-V2AnchorProfile') -and $uiText.Contains('V2_UI_TEST_DRIVER') -and $uiText.Contains('V2_SKIP_ANCHOR_SYNC'))
    Assert-Anchor '提供手动切换入口 锚点切换.bat / switch-anchors.ps1' ((Test-Path -LiteralPath $batPath) -and (Test-Path -LiteralPath $swPath) -and ([IO.File]::ReadAllText($swPath, [Text.Encoding]::UTF8).Contains('switch-anchors')))
    $sel = Get-V2AnchorProfileSelection
    Assert-Anchor '选择文件可读写（自动模式）' ([string]$sel.Mode -eq 'auto')
} finally {
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
}

Write-Host ''
if ($script:fail -eq 0) {
    Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green
    exit 0
}
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
