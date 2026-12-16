#requires -Version 5.1
# 1920x1080 分辨率支持插件自测（离线）：插件发现/启停、支持分辨率列表、1080p 布局规划、缩放截图模板识别。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\battle.ps1')
. (Join-Path $v2 'lib\team.ps1')

$tmp = Join-Path $v2 ('out\selftest_1080_' + [guid]::NewGuid().ToString('N'))
$script:V2OutDir = Join-Path $tmp 'out'
$script:V2OcrDir = Join-Path $script:V2OutDir 'ocr'
$script:V2LogDir = Join-Path $script:V2OutDir 'logs'
New-Item -ItemType Directory -Force -Path $script:V2OutDir, $script:V2OcrDir, $script:V2LogDir | Out-Null

$script:pass = 0; $script:fail = 0
function Assert-1080 {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

try {
    Write-Host ''
    Write-Host '=== 插件发现 / 支持分辨率 ===' -ForegroundColor Cyan
    $noPluginRoot = Join-Path $tmp 'noplug'
    New-Item -ItemType Directory -Force -Path $noPluginRoot | Out-Null
    $baseList = @(Get-V2SupportedScreenResolutions -Root $noPluginRoot)
    Assert-1080 '没有插件时默认支持 2560x1440 / 2560x1600（16:10 2K）' (($baseList.Count -eq 2) -and ($baseList -contains '2560x1440') -and ($baseList -contains '2560x1600') -and ($baseList -notcontains '1920x1080'))
    $withRoot = Join-Path $tmp 'withplug'
    $pluginDir = Join-Path $withRoot 'plugins\1920x1080'
    New-Item -ItemType Directory -Force -Path $pluginDir | Out-Null
    $pluginJson = '{"id":"1920x1080","name":"1920x1080 分辨率支持","supportedResolutions":["1920x1080"]}'
    [IO.File]::WriteAllText((Join-Path $pluginDir 'plugin.json'), $pluginJson, (New-Object System.Text.UTF8Encoding($false)))
    $plugins = @(Get-V2ResolutionPlugins -Root $withRoot)
    $withList = @(Get-V2SupportedScreenResolutions -Root $withRoot)
    Assert-1080 '放置 plugins\1920x1080\plugin.json 后检测到插件' ($plugins.Count -eq 1 -and [string]$plugins[0].Id -eq '1920x1080')
    Assert-1080 '启用插件后同时支持 2560x1440 和 1920x1080' (($withList -contains '2560x1440') -and ($withList -contains '1920x1080'))
    Assert-1080 '扫描当前程序目录时 1920x1080 插件已生效' (@(Get-V2SupportedScreenResolutions -Root $v2) -contains '1920x1080')
    Assert-1080 '显示格式把 x 换成 ×' ((Format-V2ResolutionList -Resolutions @('2560x1440','1920x1080')) -eq '2560×1440、1920×1080')
    $noticeText = [IO.File]::ReadAllText((Join-Path $v2 'config\first-run-notice.txt'), [Text.Encoding]::UTF8)
    $noticeScript = [IO.File]::ReadAllText((Join-Path $v2 'ui\UiStartupNotice.ps1'), [Text.Encoding]::UTF8)
    Assert-1080 '首次启动注意事项使用支持分辨率占位符并动态替换' ($noticeText.Contains('{SUPPORTED_RESOLUTIONS}') -and $noticeScript.Contains('Get-V2SupportedScreenResolutions') -and $noticeScript.Contains(".Replace('{SUPPORTED_RESOLUTIONS}', `$supportedText)"))

    Write-Host ''
    Write-Host '=== 1080p 布局与窗口自适应 ===' -ForegroundColor Cyan
    $wa = [pscustomobject]@{ X = 0; Y = 0; Width = 1920; Height = 1032 }
    $layout = Get-V2LayoutModel -WorkingArea $wa
    Assert-1080 ("1920x1032 工作区自动缩小布局: {0}x{1}" -f $layout.TargetW, $layout.TargetH) ($layout.Scaled -and $layout.TargetH -le 992 -and $layout.TargetW -lt 740)
    $plan = Get-V2FixedCanvasPlan -Layout $layout -ChromeW 10 -ChromeH 85 -WorkingArea $wa -Role 'host'
    Assert-1080 ("1080p 窗口计划: 画布 {0:F0}x{1:F0}，外框 {2:F0}x{3:F0}，缩放 {4:F3}" -f $plan.CanvasW, $plan.CanvasH, $plan.OuterW, $plan.OuterH, $plan.Scale) ($plan.Ok -and [Math]::Abs(($plan.CanvasW / $plan.CanvasH) - 0.6) -lt 0.001 -and $plan.OuterH -le 993 -and $plan.OuterW -le 912)
    $planSide = Get-V2FixedCanvasPlan -Layout $layout -ChromeW 245 -ChromeH 85 -WorkingArea $wa -Role 'host'
    Assert-1080 '1080p 带浏览器侧边栏时仍能算出可放下的计划' ($planSide.Ok -and $planSide.OuterW -le $planSide.SlotW -and $planSide.OuterH -le $planSide.MaxOuterH + 1)

    Write-Host ''
    Write-Host '=== 缩放参考截图模板识别（约 0.75 倍） ===' -ForegroundColor Cyan
    function Scale-1080Bmp {
        param($Bitmap, [double]$ScaleX, [double]$ScaleY)
        $w = [int][Math]::Round($Bitmap.Width * $ScaleX); $h = [int][Math]::Round($Bitmap.Height * $ScaleY)
        $out = New-Object System.Drawing.Bitmap($w, $h)
        $g = [System.Drawing.Graphics]::FromImage($out)
        try {
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $g.DrawImage($Bitmap, 0, 0, $w, $h)
        } finally { $g.Dispose() }
        return $out
    }
    $sx = 561.0 / 740.0; $sy = 992.0 / 1308.0
    $orig = $null; $scaled = $null
    try {
        $orig = Get-V2BitmapFromFile -Path (Join-Path $v2 'tests\refs\battle_room_host.png')
        $scaled = Scale-1080Bmp -Bitmap $orig -ScaleX $sx -ScaleY $sy
        $start = Get-V2BattleStartTemplateMatch -Bitmap $scaled
        Assert-1080 '缩放后的房间参考图仍能匹配「开始游戏」模板' ($null -ne $start -and $start.Ncc -ge 0.85)
    } finally { if ($null -ne $scaled) { $scaled.Dispose() }; if ($null -ne $orig) { $orig.Dispose() } }
    $orig = $null; $scaled = $null
    try {
        $orig = Get-V2BitmapFromFile -Path (Join-Path $v2 'tests\refs\team_guest_user.png')
        $scaled = Scale-1080Bmp -Bitmap $orig -ScaleX $sx -ScaleY $sy
        $confirm = Get-V2TeamConfirmTemplateMatch -Bitmap $scaled -Role 'guest'
        Assert-1080 '缩放后的从机上局邀请图仍能匹配确认按钮模板' ($null -ne $confirm -and $confirm.Ncc -ge 0.85)
    } finally { if ($null -ne $scaled) { $scaled.Dispose() }; if ($null -ne $orig) { $orig.Dispose() } }
} finally {
    try { Stop-V2OcrDaemon } catch { }
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
}

Write-Host ''
if ($script:fail -eq 0) {
    Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green
    exit 0
}
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
