#requires -Version 5.1
# 上局队友确认离线自测：配置、状态检测/OCR 兜底、固定像素确认按钮模板、计划、恢复提示、步骤配置。
# 不抓屏、不点击游戏；-WithOcr 会跑 OCR。
# 运行: powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\selftest-team.ps1 -WithOcr
param([switch]$WithOcr)
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\team.ps1')
$root = Split-Path -Parent $v2
$script:pass = 0; $script:fail = 0
function Assert-Team {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

Write-Host ''
Write-Host '=== 配置 / 步骤灯 / 恢复提示 ===' -ForegroundColor Cyan
$cfg = Get-V2TeamConfig
Assert-Team '房主/从机确认按钮模板文件存在' ((Test-Path -LiteralPath (Join-Path $v2 'config\templates\team\host_confirm.png')) -and (Test-Path -LiteralPath (Join-Path $v2 'config\templates\team\guest_confirm.png')))
Assert-Team '房主确认按钮中心≈(623,957)、从机≈(596,975)' ([Math]::Abs([double]$cfg.buttons.host.cx - 623) -le 1 -and [Math]::Abs([double]$cfg.buttons.host.cy - 957) -le 1 -and [Math]::Abs([double]$cfg.buttons.guest.cx - 596) -le 1 -and [Math]::Abs([double]$cfg.buttons.guest.cy - 975) -le 1)
Assert-Team '房主人数检查是 10 秒 × 最多 3 次' ([int]$cfg.timing.multiCheckTimeoutMs -eq 10000 -and [int]$cfg.timing.multiCheckAttempts -eq 3)
$advHost = Get-V2TeamRecoveryAdvice -Status 'host_dialog_missing'
Assert-Team '房主弹窗缺失的恢复动作=刷新从机回主界面后重走进房' ([string]$advHost.Action -eq 'refresh_guest_to_home_then_rejoin' -and [string]$advHost.Hint -like '*刷新从机窗口回主界面*')
$advOther = Get-V2TeamRecoveryAdvice -Status 'guest_dialog_missing'
Assert-Team '其它失败只给通用检查提示' ([string]$advOther.Action -eq 'manual_check')
$planYes = @(Get-V2TeamPlan -HostDialog $true)
$planNo = @(Get-V2TeamPlan -HostDialog $false)
Assert-Team '有房主弹窗时计划：确认房主→等从机→确认从机→等房主multi' (($planYes -join ',') -eq 'host_confirm,wait_guest_dialog,guest_confirm,wait_host_multi') ("实际 " + ($planYes -join ','))
Assert-Team '没有房主弹窗时计划为空（不乱点）' ($planNo.Count -eq 0) ("实际 " + ($planNo -join ','))
$defs = @(Get-V2StepDefinitions)
$teamDef = @($defs | Where-Object { [string]$_.id -eq 'team_confirm' })
Assert-Team 'steps.json 含 team_confirm（上局队友确认，双窗）' ($teamDef.Count -eq 1 -and [string]$teamDef[0].role -eq 'both' -and [string]$teamDef[0].name -eq '上局队友确认') ("实际 " + $(if ($teamDef.Count) { "$($teamDef[0].id)/$($teamDef[0].role)/$($teamDef[0].name)" } else { '无' }))
$battleIndex = -1; $teamIndex = -1
for ($i = 0; $i -lt $defs.Count; $i++) {
    if ([string]$defs[$i].id -eq 'battle_round') { $battleIndex = $i }
    if ([string]$defs[$i].id -eq 'team_confirm') { $teamIndex = $i }
}
Assert-Team 'team_confirm 排在 battle_round 之后' ($teamIndex -gt $battleIndex -and $teamIndex -ge 0) ("实际 battle=$battleIndex team=$teamIndex")

Write-Host ''
Write-Host '=== 状态检测 / 固定确认按钮模板 ===' -ForegroundColor Cyan
$tbHost = Join-Path $root 'testbed\out\_last_r1_host_invite_dialog.png'
$tbGuest = Join-Path $root 'testbed\out\_last_r1_guest_invite_dialog.png'
$roomHost = Join-Path $root 'testbed\out\_last_04_host_room.png'
$roomGuest = Join-Path $root 'testbed\out\_last_12_guest_join_wait.png'
$userHost = Join-Path $PSScriptRoot 'refs\team_host_user.png'
$userGuest = Join-Path $PSScriptRoot 'refs\team_guest_user.png'
if (Test-Path -LiteralPath $tbHost) {
    $bmp = [System.Drawing.Bitmap]::FromFile($tbHost)
    try {
        $di = Get-V2TeamDialogInfoFromBitmap -Bitmap $bmp -Hwnd 0
        Assert-Team '整窗房主邀请图=teamInviteHost（像素）' ($di.HostDialog -and [string]$di.DialogSource -eq 'pixels')
        $m = Get-V2TeamConfirmTemplateMatch -Bitmap $bmp -Role 'host'
        Assert-Team '房主确认按钮模板命中且中心≈(623,957)' ($null -ne $m -and [Math]::Abs($m.LocalX - 623) -le 2 -and [Math]::Abs($m.LocalY - 957) -le 2) ("实际 " + $(if ($m) { "($($m.LocalX),$($m.LocalY))" } else { '无' }))
        Assert-Team '房主图不误命中从机确认模板' ($null -eq (Get-V2TeamConfirmTemplateMatch -Bitmap $bmp -Role 'guest'))
    } finally { $bmp.Dispose() }
} else { Write-Host ("  [SKIP] 缺少 {0}" -f $tbHost) -ForegroundColor Yellow }
if (Test-Path -LiteralPath $tbGuest) {
    $bmp = [System.Drawing.Bitmap]::FromFile($tbGuest)
    try {
        $di = Get-V2TeamDialogInfoFromBitmap -Bitmap $bmp -Hwnd 0
        Assert-Team '整窗从机邀请图=teamInviteGuest（像素）' ($di.GuestDialog -and [string]$di.DialogSource -eq 'pixels')
        $m = Get-V2TeamConfirmTemplateMatch -Bitmap $bmp -Role 'guest'
        Assert-Team '从机确认按钮模板命中且中心≈(596,975)' ($null -ne $m -and [Math]::Abs($m.LocalX - 596) -le 2 -and [Math]::Abs($m.LocalY - 975) -le 2) ("实际 " + $(if ($m) { "($($m.LocalX),$($m.LocalY))" } else { '无' }))
    } finally { $bmp.Dispose() }
} else { Write-Host ("  [SKIP] 缺少 {0}" -f $tbGuest) -ForegroundColor Yellow }
foreach ($pair in @(@{f=$roomHost;n='房主房间（无弹窗）'}, @{f=$roomGuest;n='从机房间（无弹窗）'})) {
    if (-not (Test-Path -LiteralPath $pair.f)) { continue }
    $bmp = [System.Drawing.Bitmap]::FromFile($pair.f)
    try {
        $di = Get-V2TeamDialogInfoFromBitmap -Bitmap $bmp -Hwnd 0
        Assert-Team ("{0}：不识别成上局队友弹窗" -f $pair.n) (-not $di.HostDialog -and -not $di.GuestDialog)
        $mh = Get-V2TeamConfirmTemplateMatch -Bitmap $bmp -Role 'host'; $mg = Get-V2TeamConfirmTemplateMatch -Bitmap $bmp -Role 'guest'
        Assert-Team ("{0}：开始按钮/确认按钮模板都不命中" -f $pair.n) ($null -eq $mh -and $null -eq $mg)
    } finally { $bmp.Dispose() }
}
Assert-Team '用户截图参考文件存在（房主/从机）' ((Test-Path -LiteralPath $userHost) -and (Test-Path -LiteralPath $userGuest))

Write-Host ''
Write-Host '=== OCR 坐标解析（模拟框 / 不误点） ===' -ForegroundColor Cyan
$stateCfg = Get-V2StateConfig
$region = $stateCfg.ocrRegion
$hostBox = [pscustomobject]@{ Norm = '确认'; CX = 623 - [int]$region.x; CY = 957 - [int]$region.y }
$guestBox = [pscustomobject]@{ Norm = '确认'; CX = 596 - [int]$region.x; CY = 975 - [int]$region.y }
$ph = Get-V2TeamConfirmPointFromBoxes -Boxes @($hostBox) -Role 'host' -BitmapWidth 740 -BitmapHeight 1308
$pg = Get-V2TeamConfirmPointFromBoxes -Boxes @($guestBox) -Role 'guest' -BitmapWidth 740 -BitmapHeight 1308
Assert-Team '模拟 OCR 框：房主确认坐标≈(623,957)' ($null -ne $ph -and [Math]::Abs($ph.LocalX - 623) -le 2 -and [Math]::Abs($ph.LocalY - 957) -le 2 -and $ph.Source -eq 'ocr')
Assert-Team '模拟 OCR 框：从机确认坐标≈(596,975)' ($null -ne $pg -and [Math]::Abs($pg.LocalX - 596) -le 2 -and [Math]::Abs($pg.LocalY - 975) -le 2 -and $pg.Source -eq 'ocr')
$cancelBox = [pscustomobject]@{ Norm = '取消'; CX = 623 - [int]$region.x; CY = 957 - [int]$region.y }
Assert-Team 'OCR「取消」不会被当成确认' ($null -eq (Get-V2TeamConfirmPointFromBoxes -Boxes @($cancelBox) -Role 'host' -BitmapWidth 740 -BitmapHeight 1308))
$farBox = [pscustomobject]@{ Norm = '确认'; CX = 80; CY = 80 }
Assert-Team '离预期位置过远的「确认」不点' ($null -eq (Get-V2TeamConfirmPointFromBoxes -Boxes @($farBox) -Role 'host' -BitmapWidth 740 -BitmapHeight 1308))

if ($WithOcr) {
    Write-Host ''
    Write-Host '=== OCR 兜底：用户截图 + 整窗确认坐标 ===' -ForegroundColor Cyan
    try {
        if (Test-Path -LiteralPath $userHost) {
            $bmp = [System.Drawing.Bitmap]::FromFile($userHost)
            try {
                $di = Get-V2TeamDialogInfoFromBitmap -Bitmap $bmp -Hwnd 0 -AllowOcrFallback
                Assert-Team '用户房主图：像素不中时 OCR 兜底识别成 teamInviteHost' ($di.HostDialog -and [string]$di.DialogSource -eq 'ocr') ("实际 host=$($di.HostDialog) src=$($di.DialogSource)")
                $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $bmp -Hwnd 0 -Tag 'selftest_team_user_host' -Region $stateCfg.ocrRegion)
                $p = Get-V2TeamConfirmPointFromBoxes -Boxes $boxes -Role 'host' -BitmapWidth $bmp.Width -BitmapHeight $bmp.Height
                Assert-Team '用户房主图：OCR 找到确认按钮≈(609,868)' ($null -ne $p -and [Math]::Abs($p.LocalX - 609) -le 2 -and [Math]::Abs($p.LocalY - 868) -le 2) ("实际 " + $(if ($p) { "($($p.LocalX),$($p.LocalY))" } else { '无' }))
            } finally { $bmp.Dispose() }
        }
        if (Test-Path -LiteralPath $userGuest) {
            $bmp = [System.Drawing.Bitmap]::FromFile($userGuest)
            try {
                $di = Get-V2TeamDialogInfoFromBitmap -Bitmap $bmp -Hwnd 0 -AllowOcrFallback
                Assert-Team '用户从机图：识别成 teamInviteGuest' ($di.GuestDialog)
                $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $bmp -Hwnd 0 -Tag 'selftest_team_user_guest' -Region $stateCfg.ocrRegion)
                $p = Get-V2TeamConfirmPointFromBoxes -Boxes $boxes -Role 'guest' -BitmapWidth $bmp.Width -BitmapHeight $bmp.Height
                Assert-Team '用户从机图：OCR 找到确认按钮≈(605,975)' ($null -ne $p -and [Math]::Abs($p.LocalX - 605) -le 2 -and [Math]::Abs($p.LocalY - 975) -le 2) ("实际 " + $(if ($p) { "($($p.LocalX),$($p.LocalY))" } else { '无' }))
            } finally { $bmp.Dispose() }
        }
        foreach ($pair in @(@{f=$tbHost;role='host';expect=@(622,958)}, @{f=$tbGuest;role='guest';expect=@(596,976)})) {
            if (-not (Test-Path -LiteralPath $pair.f)) { continue }
            $bmp = [System.Drawing.Bitmap]::FromFile($pair.f)
            try {
                $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $bmp -Hwnd 0 -Tag ('selftest_team_' + $pair.role) -Region $stateCfg.ocrRegion)
                $p = Get-V2TeamConfirmPointFromBoxes -Boxes $boxes -Role $pair.role -BitmapWidth $bmp.Width -BitmapHeight $bmp.Height
                Assert-Team ("整窗 {0} 图：OCR 兜底找到确认≈({1},{2})" -f $pair.role, $pair.expect[0], $pair.expect[1]) ($null -ne $p -and [Math]::Abs($p.LocalX - $pair.expect[0]) -le 2 -and [Math]::Abs($p.LocalY - $pair.expect[1]) -le 2)
            } finally { $bmp.Dispose() }
        }
    } finally { Stop-V2OcrDaemon }
}

Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
