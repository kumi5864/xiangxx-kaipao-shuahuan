#requires -Version 5.1
# 离线像素自测：不抓屏、不点击、不启动 OCR，只用已有截图验证像素判断。
# 运行: powershell -NoProfile -ExecutionPolicy Bypass -File tests\selftest-pixel.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\core.ps1')
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

$script:pass = 0
$script:fail = 0
function Assert-V2 {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) {
        $script:pass++
        Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green
    } else {
        $script:fail++
        Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red
    }
}

$tests = @(
    @{ Path = 'testbed\out\start_20261214_212916\H_03_home.png'; Loaded = $true; Ready = $true; Mode = 'gameFullscreen' },
    @{ Path = 'testbed\out\start_20261214_212916\H_02_fullscreen.png'; Loaded = $true; Ready = $true; Mode = 'gameFullscreen' },
    @{ Path = 'testbed\out\start_20261214_212916\H_01_unified.png'; Loaded = $true; Ready = $true; Mode = 'gameFullscreen' },
    @{ Path = 'testbed\out\_last_preview_host.png'; Loaded = $true; Ready = $true; Mode = 'gameFullscreen' },
    @{ Path = 'testbed\out\now2_chrome_guest.png'; Loaded = $true; Ready = $true },
    @{ Path = 'testbed\out\guest_patrol_now.png'; Loaded = $true; Ready = $false },
    @{ Path = 'testbed\out\_last_ensure_fs.png'; Loaded = $true; Ready = $false },
    @{ Path = 'testbed\config\refshots\consent.png'; Loaded = $true; Ready = $false },
    @{ Path = 'testbed\out\_last_reset_wait.png'; Loaded = $false; Ready = $false; Mode = 'pageMode' },
    @{ Path = 'testbed\out\_last_patrol.png'; Loaded = $false; Ready = $false; Mode = 'pageMode' },
    @{ Path = 'testbed\out\now2_edge_host.png'; Loaded = $false; Ready = $false; Mode = 'gameFullscreen' },
    @{ Path = 'testbed\out\start_20261214_212334\G_fail.png'; Loaded = $false; Ready = $false }
)

Write-Host ''
Write-Host '=== 截图像素判断 ===' -ForegroundColor Cyan
foreach ($t in $tests) {
    $full = Join-Path $root $t.Path
    if (-not (Test-Path -LiteralPath $full)) {
        Write-Host ("  [SKIP] 缺少截图: {0}" -f $t.Path) -ForegroundColor Yellow
        continue
    }
    $bmp = [System.Drawing.Bitmap]::FromFile($full)
    try {
        $profile = Get-V2PixelProfile -Bitmap $bmp
        $hint = Get-V2ButtonHint -Bitmap $bmp
        $short = Split-Path -Leaf $t.Path
        Assert-V2 ("{0}: 加载特征={1}（实际 {2}；res {3}/{4} nav {5}/{6}）" -f $short, $t.Loaded, $profile.Loaded, $profile.ResNccHits, 2, $profile.NavNccHits, $profile.NavCount) ($profile.Loaded -eq $t.Loaded)
        Assert-V2 ("{0}: 主界面就绪={1}（实际 {2}；resSad {3}/2 navSad {4}/{5} 亮度 {6}）" -f $short, $t.Ready, $profile.Ready, $profile.ResSadHits, $profile.NavSadHits, $profile.NavCount, $profile.NavLuma) ($profile.Ready -eq $t.Ready)
        if ($t.ContainsKey('Mode')) {
            Assert-V2 ("{0}: 右上角按钮模式={1}（实际 {2}）" -f $short, $t.Mode, $hint.Mode) ($hint.Mode -eq $t.Mode)
        }
    } finally {
        $bmp.Dispose()
    }
}

Write-Host ''
Write-Host '=== 布局 / 锚点 ===' -ForegroundColor Cyan
$wa = [pscustomobject]@{ X = 0; Y = 0; Width = 2560; Height = 1392 }
$l = Get-V2LayoutModel -WorkingArea $wa
Assert-V2 ("2560x1392 工作区: 目标 740x1308 并排（实际 {0}x{1} host@{2},{3} guest@{4},{5}）" -f $l.TargetW, $l.TargetH, $l.HostX, $l.HostY, $l.GuestX, $l.GuestY) `
    ($l.TargetW -eq 740 -and $l.TargetH -eq 1308 -and $l.HostX -eq 40 -and $l.HostY -eq 20 -and $l.GuestX -eq 796 -and $l.GuestY -eq 20)

$wa1080 = [pscustomobject]@{ X = 0; Y = 0; Width = 1920; Height = 1040 }
$l2 = Get-V2LayoutModel -WorkingArea $wa1080
Assert-V2 ("1920x1040 工作区: 自动缩到屏幕内（实际 {0}x{1}，缩放={2}）" -f $l2.TargetW, $l2.TargetH, $l2.Scaled) ($l2.Scaled -and $l2.TargetH -le 1000 -and $l2.TargetW -le 912)

$fakeWin = [pscustomobject]@{ X = 0; Y = 0; W = 740; H = 1308 }
$pt = Get-V2FightAnchorPoint -Win $fakeWin
Assert-V2 ("「战斗」锚点换算到 740x1308 窗口内: ({0},{1})，期望约 (361,1190)" -f $pt.X, $pt.Y) ([Math]::Abs($pt.X - 361) -le 2 -and [Math]::Abs($pt.Y - 1190) -le 2)

Write-Host ''
if ($script:fail -eq 0) {
    Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green
    exit 0
}
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
