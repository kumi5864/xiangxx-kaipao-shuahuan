#requires -Version 5.1
# 模板自助维护自测（离线，不访问窗口）：目录扫描、匹配诊断、保存替换、引用配置更新、备份恢复。
# 用临时复制的 config 目录，绝不改真实 config。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\template-maint.ps1')

$tmp = Join-Path $v2 ('out\selftest_tpl_' + [guid]::NewGuid().ToString('N'))
$tmpCfg = Join-Path $tmp 'config'
Copy-Item -LiteralPath (Join-Path $v2 'config') -Destination $tmpCfg -Recurse -Force
$script:V2ConfigDir = $tmpCfg
$script:V2OutDir = Join-Path $tmp 'out'
$script:V2Settings = $null
$script:V2InitConfig = $null
New-Item -ItemType Directory -Force -Path $script:V2OutDir | Out-Null
Clear-V2TemplateMaintCaches

$script:pass = 0; $script:fail = 0
function Assert-Tpl {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

try {
    Write-Host ''
    Write-Host '=== 模板目录 ===' -ForegroundColor Cyan
    $catalog = @(Get-V2TemplateCatalog)
    Assert-Tpl ("扫描到 {0} 个模板" -f $catalog.Count) ($catalog.Count -ge 30)
    $missing = @($catalog | Where-Object { -not $_.Exists })
    Assert-Tpl '所有模板文件都存在' ($missing.Count -eq 0) (($missing | ForEach-Object { $_.File }) -join ', ')
    $noRef = @($catalog | Where-Object { [int]$_.RefCount -eq 0 })
    Assert-Tpl ("配置引用覆盖完整（未引用模板：{0}）" -f (($noRef | ForEach-Object { $_.File }) -join ',')) ($noRef.Count -eq 0)
    $hall = @($catalog | Where-Object { $_.File -eq 'state\hall_chest.png' })[0]
    Assert-Tpl '同一模板多处引用合并显示（hall_chest 有 2 处引用）' ($null -ne $hall -and [int]$hall.RefCount -eq 2)
    $cc = @($catalog | Where-Object { $_.File -eq 'copycode\invite_copy_icon.png' })[0]
    Assert-Tpl '模板有中文名称与使用提示' ($null -ne $cc -and $cc.Label -like '*复制邀请码*' -and $cc.Hint -like '*房间*')

    Write-Host ''
    Write-Host '=== 手动修改配置/锚点后运行中自动重读 ===' -ForegroundColor Cyan
    $initPath = Join-Path $tmpCfg 'init.json'
    $init1 = Get-V2InitConfig
    $origFx = [double]$init1.anchors.fight.fx
    $initObj = Get-Content -Raw -Encoding UTF8 -LiteralPath $initPath | ConvertFrom-Json
    $initObj.anchors.fight.fx = $origFx + 0.01
    Start-Sleep -Milliseconds 60
    Write-V2JsonAtomic -Path $initPath -Data $initObj
    $init2 = Get-V2InitConfig
    Assert-Tpl '同一进程内手动改 init.json 锚点后自动重读（不用重启）' ([Math]::Abs([double]$init2.anchors.fight.fx - ($origFx + 0.01)) -lt 0.000001)
    $initObj.anchors.fight.fx = $origFx
    Start-Sleep -Milliseconds 60
    Write-V2JsonAtomic -Path $initPath -Data $initObj
    [void](Get-V2InitConfig)
    $statePath = Join-Path $tmpCfg 'state.json'
    $state1 = Get-V2StateConfig
    $origStateCx = [int]$state1.pages.home.templates[0].cx
    $stateObj = Get-Content -Raw -Encoding UTF8 -LiteralPath $statePath | ConvertFrom-Json
    $stateObj.pages.home.templates[0].cx = $origStateCx + 5
    Start-Sleep -Milliseconds 60
    Write-V2JsonAtomic -Path $statePath -Data $stateObj
    $state2 = Get-V2StateConfig
    Assert-Tpl '同一进程内手动改 state.json 模板中心后自动重读（不用重启 UI）' ([int]$state2.pages.home.templates[0].cx -eq ($origStateCx + 5))
    $stateObj.pages.home.templates[0].cx = $origStateCx
    Start-Sleep -Milliseconds 60
    Write-V2JsonAtomic -Path $statePath -Data $stateObj
    [void](Get-V2StateConfig)

    Write-Host ''
    Write-Host '=== 当前画面匹配诊断 ===' -ForegroundColor Cyan
    $goldEntry = @($catalog | Where-Object { $_.File -eq 'res_gold.png' })[0]
    $bmp = New-Object System.Drawing.Bitmap(740, 1308, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.Clear([System.Drawing.Color]::Black)
        $tpl = Get-V2CatalogTemplateBitmap -RelFile $goldEntry.File -Scale 1.0
        $ref0 = @($goldEntry.Refs)[0]
        $px = [int][Math]::Round([double]$ref0.Cx - $tpl.Width / 2.0)
        $py = [int][Math]::Round([double]$ref0.Cy - $tpl.Height / 2.0)
        $g.DrawImageUnscaled($tpl, $px, $py)
    } finally { $g.Dispose() }
    $diag = Get-V2TemplateDiagnostic -Entry $goldEntry -Bitmap $bmp -ScaleX 1.0 -ScaleY 1.0
    Assert-Tpl ("把模板贴到配置中心位置后应命中（NCC {0:F2} / SAD {1:F3}）" -f $diag.BestNcc, $diag.BestSad) ([bool]$diag.Ok -and $diag.Passed -ge 1)
    # 把画面换成纯黑，诊断应为未命中
    $black = New-Object System.Drawing.Bitmap(740, 1308, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g2 = [System.Drawing.Graphics]::FromImage($black); $g2.Clear([System.Drawing.Color]::Black); $g2.Dispose()
    $diagBlack = Get-V2TemplateDiagnostic -Entry $goldEntry -Bitmap $black -ScaleX 1.0 -ScaleY 1.0
    Assert-Tpl '黑屏上该模板应判为未命中' (-not [bool]$diagBlack.Ok)
    $bmp.Dispose(); $black.Dispose()

    Write-Host ''
    Write-Host '=== 保存替换 + 配置更新 + 备份恢复 ===' -ForegroundColor Cyan
    $origPng = [IO.File]::ReadAllBytes((Join-Path (Join-Path $tmpCfg 'templates') 'copycode\invite_copy_icon.png'))
    $origCfg = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'copycode.json') | ConvertFrom-Json
    $origCx = [int]$origCfg.copyIcon.cx; $origCy = [int]$origCfg.copyIcon.cy
    $origFx = [double]$origCfg.copyIcon.fx; $origFy = [double]$origCfg.copyIcon.fy
    $newBmp = New-Object System.Drawing.Bitmap(24, 30, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g3 = [System.Drawing.Graphics]::FromImage($newBmp); $g3.Clear([System.Drawing.Color]::Red); $g3.Dispose()
    $ms = New-Object System.IO.MemoryStream
    try { $newBmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $newBytes = $ms.ToArray() } finally { $ms.Dispose() }
    $newBmp.Dispose()
    $res = Save-V2TemplateReplacement -Entry $cc -PngBytes $newBytes -Cx 600 -Cy 700
    $savedPng = [IO.File]::ReadAllBytes((Join-Path (Join-Path $tmpCfg 'templates') 'copycode\invite_copy_icon.png'))
    Assert-Tpl '保存后模板文件像素大小/内容已替换' ($savedPng.Length -eq $newBytes.Length -and [Convert]::ToBase64String($savedPng) -eq [Convert]::ToBase64String($newBytes))
    Assert-Tpl ("备份目录已生成（{0}）" -f $res.BackupDir) (Test-Path -LiteralPath (Join-Path $res.BackupDir 'manifest.json'))
    $savedBackupPng = [IO.File]::ReadAllBytes((Join-Path $res.BackupDir 'template\copycode\invite_copy_icon.png'))
    Assert-Tpl '备份里保存了旧模板原文件' ([Convert]::ToBase64String($savedBackupPng) -eq [Convert]::ToBase64String($origPng))
    $cfgAfter = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'copycode.json') | ConvertFrom-Json
    Assert-Tpl ("配置中心坐标更新为 (600,700)（实际 {0},{1}）" -f $cfgAfter.copyIcon.cx, $cfgAfter.copyIcon.cy) ([int]$cfgAfter.copyIcon.cx -eq 600 -and [int]$cfgAfter.copyIcon.cy -eq 700)
    $expFx = [Math]::Round((600 - 9) / 722.0, 6); $expFy = [Math]::Round((700 - 90) / (722.0 / 0.6), 6)
    Assert-Tpl ("fx/fy 比例锚点同步更新（实际 {0},{1}）" -f $cfgAfter.copyIcon.fx, $cfgAfter.copyIcon.fy) ([Math]::Abs([double]$cfgAfter.copyIcon.fx - $expFx) -lt 0.0001 -and [Math]::Abs([double]$cfgAfter.copyIcon.fy - $expFy) -lt 0.0001)

    $rest = Restore-V2TemplateBackup -Entry $cc
    $restoredPng = [IO.File]::ReadAllBytes((Join-Path (Join-Path $tmpCfg 'templates') 'copycode\invite_copy_icon.png'))
    $cfgRestored = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'copycode.json') | ConvertFrom-Json
    Assert-Tpl '恢复后模板 PNG 回到原图' ([Convert]::ToBase64String($restoredPng) -eq [Convert]::ToBase64String($origPng))
    Assert-Tpl '恢复后配置中心/fx/fy 回到原值' ([int]$cfgRestored.copyIcon.cx -eq $origCx -and [int]$cfgRestored.copyIcon.cy -eq $origCy -and [Math]::Abs([double]$cfgRestored.copyIcon.fx - $origFx) -lt 0.000001 -and [Math]::Abs([double]$cfgRestored.copyIcon.fy - $origFy) -lt 0.000001)

    # 一处模板被两个配置文件引用：state.json + room.json
    $hallEntry = @(Get-V2TemplateCatalog | Where-Object { $_.File -eq 'state\hall_chest.png' })[0]
    $oldRoom = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'room.json') | ConvertFrom-Json
    [void](Save-V2TemplateReplacement -Entry $hallEntry -PngBytes $newBytes -Cx 400 -Cy 900)
    $stateNow = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'state.json') | ConvertFrom-Json
    $roomNow = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'room.json') | ConvertFrom-Json
    Assert-Tpl 'state.json 与 room.json 两处引用都更新为 (400,900)' ([int]$stateNow.pages.hall.templates[0].cx -eq 400 -and [int]$stateNow.pages.hall.templates[0].cy -eq 900 -and [int]$roomNow.hallIcons[0].cx -eq 400 -and [int]$roomNow.hallIcons[0].cy -eq 900)
    [void](Restore-V2TemplateBackup -Entry $hallEntry)
    $stateBack = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'state.json') | ConvertFrom-Json
    $roomBack = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $tmpCfg 'room.json') | ConvertFrom-Json
    Assert-Tpl '恢复多处引用后两处配置都还原' ([int]$stateBack.pages.hall.templates[0].cx -eq [int]$oldRoom.hallIcons[0].cx -and [int]$roomBack.hallIcons[0].cx -eq [int]$oldRoom.hallIcons[0].cx)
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
