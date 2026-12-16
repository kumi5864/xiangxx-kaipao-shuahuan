#requires -Version 5.1
# 鲁棒性自测（离线）：浏览器网页内容区/画布几何归一化、无锁读图、原子保存、识别模式目标尺寸、删除重试。
# 不访问真实游戏窗口，不抓屏，不点击。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
$tmpOut = Join-Path $v2 ('out\selftest_robust_' + [guid]::NewGuid().ToString('N'))
$script:V2OutDir = $tmpOut
New-Item -ItemType Directory -Force -Path $tmpOut | Out-Null

$script:pass = 0; $script:fail = 0
function Assert-Rob {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

try {
    Write-Host ''
    Write-Host '=== 网页内容区 → 游戏画布（不同浏览器 UI 布局） ===' -ForegroundColor Cyan
    $ref = Get-V2ReferenceCanvas
    Assert-Rob '参考画布 = 722x1203.33（宽高比 0.6）' ([Math]::Abs($ref.Width - 722) -lt 0.01 -and [Math]::Abs($ref.Height - 1203.3333) -lt 0.1 -and [Math]::Abs($ref.Aspect - 0.6) -lt 0.0001)

    # 参考环境：网页内容区 740 宽、1203 高，位于窗口 y=90
    $fitRef = Get-V2CanvasFitRect -ViewportX 0 -ViewportY 90 -ViewportW 740 -ViewportH 1203 -Aspect 0.6
    Assert-Rob ("参考布局: 画布 {0}x{1} @({2},{3})，应约 722x1203 @(9,90)" -f $fitRef.W, $fitRef.H, $fitRef.X, $fitRef.Y) ($fitRef.W -eq 722 -and $fitRef.H -eq 1203 -and [Math]::Abs($fitRef.X - 9) -le 1 -and $fitRef.Y -eq 90)

    # 模拟用户侧边栏/底部栏压缩：内容区又窄又矮 → 画布保持 0.6 居中缩放
    $fitSide = Get-V2CanvasFitRect -ViewportX 120 -ViewportY 180 -ViewportW 500 -ViewportH 900 -Aspect 0.6
    Assert-Rob ("侧边栏压缩: 画布 {0}x{1} @({2},{3})，应宽 500 高 833 居中" -f $fitSide.W, $fitSide.H, $fitSide.X, $fitSide.Y) ($fitSide.W -eq 500 -and [Math]::Abs($fitSide.H - 833) -le 1 -and $fitSide.X -eq 120 -and [Math]::Abs($fitSide.Y - 213) -le 1)

    # 宽屏内容区（比较高）：按高度适配，左右黑边
    $fitWide = Get-V2CanvasFitRect -ViewportX 0 -ViewportY 0 -ViewportW 1000 -ViewportH 600 -Aspect 0.6
    Assert-Rob ("宽内容区: 画布 {0}x{1} @({2},{3})，应按高 600 宽 360 居中" -f $fitWide.W, $fitWide.H, $fitWide.X, $fitWide.Y) ($fitWide.W -eq 360 -and $fitWide.H -eq 600 -and $fitWide.X -eq 320 -and $fitWide.Y -eq 0)

    Write-Host ''
    Write-Host '=== 浏览器界面压缩时的窗口自适应计划 ===' -ForegroundColor Cyan
    # 用户现场：浏览器外框 740x1309，但网页内容区被侧边栏压成 495x1224（浏览器 UI 额外占用 245x85）。
    $wa2k = [pscustomobject]@{ X = 0; Y = 0; Width = 2560; Height = 1392 }
    $layout2k = Get-V2LayoutModel -WorkingArea $wa2k
    $planHost = Get-V2FixedCanvasPlan -Layout $layout2k -ChromeW 245 -ChromeH 85 -WorkingArea $wa2k -Role 'host'
    Assert-Rob ("侧边栏压缩现场：把网页内容区调回 {0:F0}x{1:F0}（缩放 {2:F2}），外框应为 {3:F0}x{4:F0}" -f $planHost.CanvasW, $planHost.CanvasH, $planHost.Scale, $planHost.OuterW, $planHost.OuterH) ($planHost.Ok -and [Math]::Abs($planHost.Scale - 1.0) -lt 0.001 -and [Math]::Abs($planHost.CanvasW - 722) -lt 1 -and [Math]::Abs($planHost.CanvasH - 1203.3333) -lt 1 -and [Math]::Abs($planHost.OuterW - 967) -lt 1 -and [Math]::Abs($planHost.OuterH - 1288.3333) -lt 1)
    Assert-Rob ("侧边栏压缩现场：内容区宽高比恢复 0.6（{0:F3}），房主仍贴左({1})" -f ($planHost.CanvasW / $planHost.CanvasH), $planHost.FrameX) ([Math]::Abs(($planHost.CanvasW / $planHost.CanvasH) - 0.6) -lt 0.001 -and [Math]::Abs($planHost.FrameX - 40) -lt 0.01 -and [Math]::Abs($planHost.FrameY - 20) -lt 0.01)
    $minGuestX = $planHost.FrameX + $planHost.OuterW + $layout2k.Gap
    $planGuest = Get-V2FixedCanvasPlan -Layout $layout2k -ChromeW 245 -ChromeH 85 -WorkingArea $wa2k -Role 'guest' -MinFrameX $minGuestX
    Assert-Rob ("从机紧挨房主右侧（x={0:F1}）且不与加宽的房主重叠" -f $planGuest.FrameX) ([Math]::Abs($planGuest.FrameX - $minGuestX) -lt 0.01 -and ($planHost.FrameX + $planHost.OuterW) -lt ($planGuest.FrameX - 1))
    # 没有侧边栏时（浏览器 UI 只额外占 10x85）：窗口位置应和最开始的排法一致（房主 40,20；从机 796,20）。
    $planHostNarrow = Get-V2FixedCanvasPlan -Layout $layout2k -ChromeW 10 -ChromeH 85 -WorkingArea $wa2k -Role 'host'
    $origGuestMinX = $planHostNarrow.FrameX + $planHostNarrow.OuterW + $layout2k.Gap
    $planGuestNarrow = Get-V2FixedCanvasPlan -Layout $layout2k -ChromeW 10 -ChromeH 85 -WorkingArea $wa2k -Role 'guest' -MinFrameX $origGuestMinX
    Assert-Rob ("普通浏览器：房主({0},{1})、从机({2},{3}) 与最早排法一致" -f $planHostNarrow.FrameX, $planHostNarrow.FrameY, $planGuestNarrow.FrameX, $planGuestNarrow.FrameY) ([Math]::Abs($planHostNarrow.FrameX - 40) -lt 0.01 -and [Math]::Abs($planHostNarrow.FrameY - 20) -lt 0.01 -and [Math]::Abs($planGuestNarrow.FrameX - 796) -lt 0.01 -and [Math]::Abs($planGuestNarrow.FrameY - 20) -lt 0.01)
    $wa1080 = [pscustomobject]@{ X = 0; Y = 0; Width = 1920; Height = 1040 }
    $layout1080 = Get-V2LayoutModel -WorkingArea $wa1080
    $planSmall = Get-V2FixedCanvasPlan -Layout $layout1080 -ChromeW 245 -ChromeH 85 -WorkingArea $wa1080 -Role 'host'
    Assert-Rob ("小屏：仍保持 0.6 画布并缩到能放下（内容区 {0:F0}x{1:F0}，外框 {2:F0}x{3:F0}）" -f $planSmall.CanvasW, $planSmall.CanvasH, $planSmall.OuterW, $planSmall.OuterH) ($planSmall.Ok -and [Math]::Abs(($planSmall.CanvasW / $planSmall.CanvasH) - 0.6) -lt 0.001 -and $planSmall.OuterW -le $planSmall.SlotW -and $planSmall.OuterH -le ($planSmall.MaxOuterH + 1))
    $planHuge = Get-V2FixedCanvasPlan -Layout $layout2k -ChromeW 1100 -ChromeH 85 -WorkingArea $wa2k -Role 'host'
    Assert-Rob '浏览器 UI 占太宽：明确失败并给出可操作原因' (-not $planHuge.Ok -and [string]$planHuge.Reason -match '侧边栏|开发者工具|下载栏')

    Write-Host ''
    Write-Host '=== 虚拟参考坐标与点击映射 ===' -ForegroundColor Cyan
    $geoRef = New-V2GeometryFromViewport -Viewport ([pscustomobject]@{ X = 0; Y = 90; W = 740; H = 1203; Source = 'test' }) -Reference $ref
    Assert-Rob '虚拟窗口 = 740x1308 @(0,0)（和原参考帧一致）' ($geoRef.Ok -and $geoRef.VirtualW -eq 740 -and $geoRef.VirtualH -eq 1308 -and $geoRef.Virtual.X -eq 0 -and $geoRef.Virtual.Y -eq 0)
    Assert-Rob '画布抓取矩形 = 实际画布 (9,90,722,1203)' ($geoRef.Capture.X -eq 9 -and $geoRef.Capture.Y -eq 90 -and $geoRef.Capture.W -eq 722 -and $geoRef.Capture.H -eq 1203)

    $fakeReal = [pscustomobject]@{
        Hwnd = 0; Title = '向僵尸开炮 - Chrome'; Browser = 'Chrome'
        X = 40; Y = 20; W = 740; H = 1308; RawX = 32; RawY = 12; RawW = 756; RawH = 1316; IsZoomed = $false
    }
    $geoSide = New-V2GeometryFromViewport -Viewport ([pscustomobject]@{ X = 127; Y = 120; W = 600; H = 900; Source = 'test' }) -Reference $ref
    $winSide = New-V2CanvasWindowObject -Real $fakeReal -Geo $geoSide
    Assert-Rob ("侧边栏窗口虚拟尺寸 {0}x{1}（缩放 {2:F3}）" -f $winSide.W, $winSide.H, $winSide.Scale) ($winSide.W -lt 740 -and $winSide.H -lt 1308 -and $winSide.Mode -eq 'canvas')

    $pt = Get-V2FightAnchorPoint -Win $winSide
    # 画布实际屏幕位置 = (127 + (600-540)/2, 120) = (157,120)；宽 540 高 900
    $expX = 157 + 0.487535 * 540
    $expY = 120 + 0.914128 * 900
    Assert-Rob ("「战斗」点击坐标映射 @({0},{1})，期望约 ({2:F0},{3:F0})" -f $pt.X, $pt.Y, $expX, $expY) ([Math]::Abs($pt.X - $expX) -le 2 -and [Math]::Abs($pt.Y - $expY) -le 2)

    $ptRef = Get-V2FightAnchorPoint -Win (New-V2CanvasWindowObject -Real $fakeReal -Geo $geoRef)
    Assert-Rob ("参考布局「战斗」点击 @({0},{1})，期望约 (361,1190)" -f $ptRef.X, $ptRef.Y) ([Math]::Abs($ptRef.X - 361) -le 2 -and [Math]::Abs($ptRef.Y - 1190) -le 2)

    # 截图归一化：只有真实游戏画布进入虚拟帧，浏览器 UI 区域是黑边
    $rawTest = New-Object System.Drawing.Bitmap(540, 900, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $rg = [System.Drawing.Graphics]::FromImage($rawTest); $rg.Clear([System.Drawing.Color]::FromArgb(0, 200, 0)); $rg.Dispose()
    $comp = New-V2CanvasCompositeBitmap -Bitmap $rawTest -Capture $geoSide.Capture
    $inCanvas = $comp.GetPixel([int]$geoSide.Capture.DestX + 5, [int]$geoSide.Capture.DestY + 5)
    $inBorder = $comp.GetPixel(1, 1)
    Assert-Rob ("归一化截图尺寸 {0}x{1}，画布放在参考位置，黑边填充" -f $comp.Width, $comp.Height) ($comp.Width -eq $geoSide.VirtualW -and $comp.Height -eq $geoSide.VirtualH -and $inCanvas.G -gt 180 -and $inCanvas.R -lt 30 -and $inBorder.R -lt 10)
    $comp.Dispose(); $rawTest.Dispose()

    Write-Host ''
    Write-Host '=== 识别模式文件 / 目标尺寸 ===' -ForegroundColor Cyan
    $hId = 987654
    $fakeLayout = [pscustomobject]@{ TargetW = 740; TargetH = 1308 }
    $rawWin = [pscustomobject]@{ Hwnd = $hId; Mode = 'raw'; W = 741; H = 1309 }
    Assert-Rob 'raw 模式仍按 740x1308 判定窗口尺寸' (Test-V2WindowSizeOk -Win $rawWin -Layout $fakeLayout)
    Set-V2CaptureMode -Hwnd $hId -Mode 'canvas' -TargetW 553 -TargetH 978
    $modeInfo = Get-V2CaptureModeInfo -Hwnd $hId
    Assert-Rob 'canvas 模式保存目标虚拟尺寸' ($modeInfo.Mode -eq 'canvas' -and $modeInfo.TargetW -eq 553 -and $modeInfo.TargetH -eq 978)
    $canvasWin = [pscustomobject]@{ Hwnd = $hId; Mode = 'canvas'; W = 553; H = 978 }
    $canvasWinBad = [pscustomobject]@{ Hwnd = $hId; Mode = 'canvas'; W = 700; H = 1100 }
    Assert-Rob 'canvas 模式下窗口尺寸按记录的目标判定（正常=True，变动=False）' ((Test-V2WindowSizeOk -Win $canvasWin -Layout $fakeLayout) -and (-not (Test-V2WindowSizeOk -Win $canvasWinBad -Layout $fakeLayout)))
    $exp = Get-V2WindowExpectedSize -Win $canvasWin -Layout $fakeLayout
    Assert-Rob 'canvas 模式期望尺寸来自 mode 文件' ($exp.W -eq 553 -and $exp.H -eq 978 -and $exp.Source -eq 'capture-mode')
    Set-V2CaptureMode -Hwnd $hId -Mode 'raw'
    Assert-Rob '切回 raw 后目标尺寸恢复布局值' ((Get-V2CaptureModeInfo -Hwnd $hId).Mode -eq 'raw' -and (Get-V2WindowExpectedSize -Win $canvasWin -Layout $fakeLayout).Source -eq 'layout')

    Write-Host ''
    Write-Host '=== 图片无锁读取 / 原子保存 / 删除重试 ===' -ForegroundColor Cyan
    $srcPng = Join-Path $v2 'config\templates\nav_base.png'
    $tmpPng = Join-Path $tmpOut 'locktest.png'
    Copy-Item -LiteralPath $srcPng -Destination $tmpPng -Force
    $bmp = Get-V2BitmapFromFile -Path $tmpPng
    $bmpW = $bmp.Width; $bmpH = $bmp.Height
    $lockOk = $false
    try {
        # 位图还在内存里时，源文件应该能被独占打开/删除（旧代码 FromFile 会锁住）。
        $fs = [IO.File]::Open($tmpPng, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        $fs.Dispose()
        $lockOk = $true
    } catch { $lockOk = $false }
    Assert-Rob ("读取后源文件不被锁住（{0}x{1}）" -f $bmpW, $bmpH) ($lockOk -and $bmpW -gt 0 -and $bmpH -gt 0)
    $bmp.Dispose()
    $tmpPng2 = Join-Path $tmpOut 'savetest.png'
    $b1 = New-Object System.Drawing.Bitmap(32, 16)
    $g = [System.Drawing.Graphics]::FromImage($b1); $g.Clear([System.Drawing.Color]::Red); $g.Dispose()
    Save-V2Bitmap -Bitmap $b1 -Path $tmpPng2
    Save-V2Bitmap -Bitmap $b1 -Path $tmpPng2
    $b1.Dispose()
    $b2 = Get-V2BitmapFromFile -Path $tmpPng2
    $px = $b2.GetPixel(3, 3)
    Assert-Rob ("重复原子覆盖保存成功（{0}x{1}，红={2}）" -f $b2.Width, $b2.Height, $px.R) ($b2.Width -eq 32 -and $b2.Height -eq 16 -and $px.R -gt 200)
    $b2.Dispose()

    # 共享读取：别的进程以共享方式打开时仍能读取
    $sharedOk = $false
    $fs2 = [IO.File]::Open($tmpPng2, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
        $bytes = Read-V2FileBytesShared -Path $tmpPng2
        $sharedOk = ($bytes.Length -gt 0)
    } finally { $fs2.Dispose() }
    Assert-Rob '共享方式读取文件成功（不阻塞、不独占）' $sharedOk

    $tmpDir = Join-Path $tmpOut 'delme'
    New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
    Set-Content -LiteralPath (Join-Path $tmpDir 'a.txt') -Value 'x' -Encoding UTF8
    $delOk = Remove-V2ItemWithRetry -Path $tmpDir -Retries 2 -DelayMs 20
    Assert-Rob '带重试删除目录成功' ($delOk -and -not (Test-Path -LiteralPath $tmpDir))

    Write-Host ''
    Write-Host '=== 子进程清理定位安全 ===' -ForegroundColor Cyan
    # 不应把当前进程/无关进程当作残留清理对象（只检查命令匹配函数，不真正杀进程）
    $selfList = @(Get-V2ProcessesForRoot -Root $v2)
    $selfHit = @($selfList | Where-Object { [int]$_.ProcessId -eq [int]$PID })
    Assert-Rob '残留进程枚举不会返回当前进程' ($selfHit.Count -eq 0)
    $fakeCl = 'powershell.exe -NoProfile -File "D:\Other\刷环辅助\auto-loop.ps1"'
    $rootPat = [regex]::Escape(([IO.Path]::GetFullPath($v2)).TrimEnd('\', '/'))
    Assert-Rob '残留进程按本目录路径精确匹配（不同目录不误杀）' (-not ($fakeCl -match $rootPat))

    Write-Host ''
    Write-Host '=== 初始化顺序：不允许在网页全屏状态直接 F5 ===' -ForegroundColor Cyan
    $initText = [IO.File]::ReadAllText((Join-Path $v2 'lib\init-module.ps1'), [System.Text.Encoding]::UTF8)
    $idxExitFs = $initText.IndexOf('Exit-V2GameWebFullscreenIfNeeded -Hwnd $Hwnd -Role $Role')
    $idxF5 = $initText.IndexOf('[V2Win32]::Key(0x74')
    Assert-Rob '初始化先退出网页全屏（如有），再发送 F5' ($idxExitFs -gt 0 -and $idxF5 -gt 0 -and $idxExitFs -lt $idxF5)
    Assert-Rob '「退出全屏」按钮坐标来自 OCR 框（不再固定 0,0）' ($initText -match 'ExitFound' -and $initText -match 'X = \[int\]\(\$w\.X \+ \$top\.OriginX \+ \$hit\.ExitBox\.CX\)')
} finally {
    try { if ($null -ne $bmp) { $bmp.Dispose() } } catch { }
    try { if (Test-Path -LiteralPath $tmpOut) { Remove-Item -LiteralPath $tmpOut -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
}

Write-Host ''
if ($script:fail -eq 0) {
    Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green
    exit 0
}
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
