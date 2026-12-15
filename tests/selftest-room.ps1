#requires -Version 5.1
# 离线建房自测：不抓屏不点击。验证锚点换算、寰球救援图标→挑战相对定位、配置读取。
$ErrorActionPreference = 'Stop'
$lib = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib'
. (Join-Path $lib 'core.ps1')
. (Join-Path $lib 'state.ps1')
. (Join-Path $lib 'room.ps1')
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:pass = 0; $script:fail = 0
function Assert-V2Room {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

Write-Host ''
Write-Host '=== 建房锚点（画布比例 → 740x1308 窗口坐标） ===' -ForegroundColor Cyan
$fake = [pscustomobject]@{ X = 0; Y = 0; W = 740; H = 1308 }
$checks = @(
    @{ Name = 'navBase'; X = 454; Y = 1189 },
    @{ Name = 'trainingHall'; X = 204; Y = 726 },
    @{ Name = 'hallChallengeFallback'; X = 477; Y = 1034 }
)
foreach ($c in $checks) {
    $a = Resolve-V2RoomAnchor -Name $c.Name -Hwnd 0
    $p = Convert-V2CanvasToWindowLocal -Win $fake -Fx $a.Fx -Fy $a.Fy
    Assert-V2Room ("{0}: ({1:F0},{2:F0})，期望约 ({3},{4})" -f $c.Name, $p.LocalX, $p.LocalY, $c.X, $c.Y) ([Math]::Abs($p.LocalX - $c.X) -le 2 -and [Math]::Abs($p.LocalY - $c.Y) -le 2)
}

Write-Host ''
Write-Host '=== 寰球救援行图标 → 下方「挑战」 ===' -ForegroundColor Cyan
$img = Join-Path $root 'testbed\out\_last_03_host_hall.png'
if (Test-Path -LiteralPath $img) {
    $bmp = [System.Drawing.Bitmap]::FromFile($img)
    try {
        $roomCfg = Get-V2RoomConfig
        $pts = @()
        foreach ($ic in @($roomCfg.hallIcons)) {
            $t = [pscustomobject]@{ file = $ic.file; cx = $ic.cx; cy = $ic.cy; radius = $ic.radius; sadMax = $ic.sadMax; nccMin = $ic.nccMin }
            $m = Get-V2StateMetric -Bitmap $bmp -TplCfg $t -ScaleX 1 -ScaleY 1
            if ($m.Sad -le [double]$ic.sadMax -and $m.Ncc -ge [double]$ic.nccMin) {
                $pts += [pscustomobject]@{ LocalX = ([double]$m.SadCx + [double]$ic.dx); LocalY = ([double]$m.SadCy + [double]$ic.dy); Icon = $ic.name }
            }
        }
        Assert-V2Room ("宝箱/钻石/钥匙 3 个固定图标都匹配（实际 {0}）" -f $pts.Count) ($pts.Count -eq 3)
        $lx = ($pts | Measure-Object -Property LocalX -Average).Average
        $ly = ($pts | Measure-Object -Property LocalY -Average).Average
        Assert-V2Room ("相对定位的挑战中心=({0:F1},{1:F1})，期望约 (477,1034)，误差≤3px" -f $lx, $ly) ([Math]::Abs($lx - 477) -le 3 -and [Math]::Abs($ly - 1034) -le 3)
    } finally { $bmp.Dispose() }
} else {
    Write-Host ("  [SKIP] 缺少参考截图: {0}" -f $img) -ForegroundColor Yellow
}

Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
