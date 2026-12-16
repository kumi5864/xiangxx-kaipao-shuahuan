#requires -Version 5.1
# 从机进房离线自测：固定像素模板、锚点换算、跳过步骤计划。不抓屏、不点击、不改剪贴板。
# 运行: powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\selftest-joinroom.ps1
param([switch]$WithOcr)
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\joinroom.ps1')
$tmpCfg = Join-Path $env:TEMP ('v2-joinroom-selftest-' + [guid]::NewGuid().ToString('N') + '\config')
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $tmpCfg) | Out-Null
Copy-Item -LiteralPath (Join-Path $v2 'config') -Destination $tmpCfg -Recurse -Force
$defProf = Join-Path $tmpCfg 'anchor-profiles\default-2k'
if (Test-Path -LiteralPath $defProf) {
    foreach ($n in @('init.json','state.json','room.json','copycode.json','joinroom.json','battle.json','team.json')) {
        Copy-Item -LiteralPath (Join-Path $defProf $n) -Destination (Join-Path $tmpCfg $n) -Force
    }
    Copy-Item -Path (Join-Path $defProf 'templates\*') -Destination (Join-Path $tmpCfg 'templates') -Recurse -Force
}
$script:V2ConfigDir = $tmpCfg
$root = Split-Path -Parent $v2
$script:pass = 0; $script:fail = 0
function Assert-Join {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

Write-Host ''
Write-Host '=== 进房固定像素模板 ===' -ForegroundColor Cyan
$cases = @(
    @{ f = 'testbed\out\start_20261214_212916\H_03_home.png';
        expect = @{ chatBubble = $true; chatHeader = $false; recruitSelected = $false; recruitInvite = $false; gameInput = $false; gameConfirm = $false; browserOk = $false } },
    @{ f = 'testbed\out\start_20261214_212916\H_02_fullscreen.png';
        expect = @{ chatBubble = $true } },
    @{ f = 'testbed\out\_last_preview_host.png';
        expect = @{ chatBubble = $true } },
    @{ f = 'testbed\out\_last_07_guest_chat.png';
        expect = @{ chatBubble = $false; chatHeader = $true; recruitSelected = $false; recruitInvite = $false; gameInput = $false; gameConfirm = $false; browserOk = $false } },
    @{ f = 'testbed\out\_last_08_guest_recruit.png';
        expect = @{ chatBubble = $false; chatHeader = $true; recruitSelected = $true; recruitInvite = $true; gameInput = $false; gameConfirm = $false; browserOk = $false } },
    @{ f = 'testbed\out\_last_09_guest_invite_dialog.png';
        expect = @{ chatHeader = $false; recruitSelected = $false; recruitInvite = $false; gameInput = $true; gameConfirm = $true; browserOk = $false } },
    @{ f = 'testbed\out\_last_10_guest_pasted.png';
        expect = @{ chatHeader = $false; gameInput = $false; gameConfirm = $false; browserOk = $true } },
    @{ f = 'testbed\out\_last_11_guest_after_prompt.png';
        expect = @{ gameInput = $false; gameConfirm = $true; browserOk = $false } },
    @{ f = 'testbed\out\_last_04_host_room.png';
        expect = @{ chatBubble = $false; chatHeader = $false; recruitInvite = $false; gameConfirm = $false; browserOk = $false } }
)
foreach ($c in $cases) {
    $full = Join-Path $root $c.f
    if (-not (Test-Path -LiteralPath $full)) { Write-Host ("  [SKIP] 缺少截图: {0}" -f $c.f) -ForegroundColor Yellow; continue }
    $names = @($c.expect.Keys)
    $bmp = [System.Drawing.Bitmap]::FromFile($full)
    try {
        $scene = Get-V2JoinSceneFromBitmap -Bitmap $bmp -Markers $names
        $short = Split-Path -Leaf $c.f
        foreach ($n in $names) {
            $got = ($null -ne $scene.Matches[$n])
            Assert-Join ("{0}: {1}={2}" -f $short, $n, $c.expect[$n]) ($got -eq [bool]$c.expect[$n]) ("实际 $got")
        }
    } finally { $bmp.Dispose() }
}

Write-Host ''
Write-Host '=== Edge 浏览器原生输入框模板（白框 / 蓝确定） ===' -ForegroundColor Cyan
$refPath = Join-Path $PSScriptRoot 'refs\browser_prompt_edge_crop.png'
if (Test-Path -LiteralPath $refPath) {
    $ref = [System.Drawing.Bitmap]::FromFile($refPath)
    $canvas = New-Object System.Drawing.Bitmap(740, 1308)
    $g = [System.Drawing.Graphics]::FromImage($canvas)
    try { $g.Clear([System.Drawing.Color]::Black); $g.DrawImage($ref, 61, 422, $ref.Width, $ref.Height) } finally { $g.Dispose() }
    try {
        $scene = Get-V2JoinSceneFromBitmap -Bitmap $canvas -Markers @('browserPrompt', 'browserOkEdge', 'browserOk', 'gameConfirm')
        $mp = $scene.Matches['browserPrompt']; $mo = $scene.Matches['browserOkEdge']
        Assert-Join 'Edge 白框模板命中' ($null -ne $mp)
        Assert-Join 'Edge 蓝确定模板命中' ($null -ne $mo)
        Assert-Join 'Edge 白框模板中心≈(201,578)' ($null -ne $mp -and [Math]::Abs($mp.LocalX - 201) -le 2 -and [Math]::Abs($mp.LocalY - 578) -le 2) ("实际 " + $(if ($mp) { "($($mp.LocalX),$($mp.LocalY))" } else { '无' }))
        Assert-Join 'Edge 蓝确定模板中心≈(575,789)' ($null -ne $mo -and [Math]::Abs($mo.LocalX - 575) -le 2 -and [Math]::Abs($mo.LocalY - 789) -le 2) ("实际 " + $(if ($mo) { "($($mo.LocalX),$($mo.LocalY))" } else { '无' }))
        Assert-Join 'Edge 模板不误命中旧 Chrome 蓝按钮' ($null -eq $scene.Matches['browserOk'])
        Assert-Join 'Edge 模板不误命中游戏黄确认' ($null -eq $scene.Matches['gameConfirm'])
    } finally { $canvas.Dispose(); $ref.Dispose() }
} else { Write-Host ("  [SKIP] 缺少参考图: {0}" -f $refPath) -ForegroundColor Yellow }
$chromePrompt = Join-Path $root 'testbed\out\_last_10_guest_pasted.png'
if (Test-Path -LiteralPath $chromePrompt) {
    $bmp = [System.Drawing.Bitmap]::FromFile($chromePrompt)
    try {
        $scene = Get-V2JoinSceneFromBitmap -Bitmap $bmp -Markers @('browserPrompt', 'browserOkEdge', 'browserOk')
        Assert-Join '旧 Chrome 提示图: 仍由 browserOk 命中' ($null -ne $scene.Matches['browserOk'])
        Assert-Join '旧 Chrome 提示图: 新 Edge 白框模板不误命中' ($null -eq $scene.Matches['browserPrompt'])
        Assert-Join '旧 Chrome 提示图: 新 Edge 蓝按钮模板不误命中' ($null -eq $scene.Matches['browserOkEdge'])
    } finally { $bmp.Dispose() }
}
$invitePrompt = Join-Path $root 'testbed\out\_last_09_guest_invite_dialog.png'
if (Test-Path -LiteralPath $invitePrompt) {
    $bmp = [System.Drawing.Bitmap]::FromFile($invitePrompt)
    try {
        $scene = Get-V2JoinSceneFromBitmap -Bitmap $bmp -Markers @('browserPrompt', 'browserOkEdge')
        Assert-Join '游戏内邀请码提示窗: 新 Edge 白框模板不误命中' ($null -eq $scene.Matches['browserPrompt'])
        Assert-Join '游戏内邀请码提示窗: 新 Edge 蓝按钮模板不误命中' ($null -eq $scene.Matches['browserOkEdge'])
    } finally { $bmp.Dispose() }
}

Write-Host ''
Write-Host '=== 底栏「战斗」回主界面判定（基地/主界面可用，其他页不可用） ===' -ForegroundColor Cyan
$bottomCases = @(
    @{ f = 'testbed\out\_last_02_host_base.png'; want = $true; name = '基地' },
    @{ f = 'testbed\out\start_20261214_212916\H_03_home.png'; want = $true; name = '主界面' },
    @{ f = 'testbed\out\_last_03_host_hall.png'; want = $false; name = '历练大厅' },
    @{ f = 'testbed\out\_last_12_guest_join_wait.png'; want = $false; name = '房间' },
    @{ f = 'testbed\out\round_20261214_201902\G_r2_next_battle.png'; want = $false; name = '战斗' },
    @{ f = 'testbed\out\round_20261214_201902\G_r2_settle.png'; want = $false; name = '结算' }
)
foreach ($c in $bottomCases) {
    $full = Join-Path $root $c.f
    if (-not (Test-Path -LiteralPath $full)) { Write-Host ("  [SKIP] 缺少截图: {0}" -f $c.f) -ForegroundColor Yellow; continue }
    $bmp = [System.Drawing.Bitmap]::FromFile($full)
    try {
        $got = Test-V2JoinBottomBarFromBitmap -Bitmap $bmp
        Assert-Join ("{0}: 底栏判定={1}（期望 {2}）" -f $c.name, $got, $c.want) ($got -eq [bool]$c.want)
    } finally { $bmp.Dispose() }
}
$recoverCases = @(
    @{ code = 'base'; bar = $true; overlay = $false; want = $true },
    @{ code = 'unknown'; bar = $true; overlay = $false; want = $true },
    @{ code = 'base'; bar = $false; overlay = $false; want = $false },
    @{ code = 'unknown'; bar = $false; overlay = $false; want = $false },
    @{ code = 'room'; bar = $true; overlay = $false; want = $false },
    @{ code = 'dialog'; bar = $true; overlay = $false; want = $false },
    @{ code = 'battle'; bar = $true; overlay = $false; want = $false },
    @{ code = 'settle'; bar = $true; overlay = $false; want = $false },
    @{ code = 'loading'; bar = $true; overlay = $false; want = $false },
    @{ code = 'base'; bar = $true; overlay = $true; want = $false }
)
foreach ($c in $recoverCases) {
    $got = Test-V2JoinCanRecoverHomeFromParts -PageCode $c.code -BottomBar $c.bar -OverlaySuspected $c.overlay
    Assert-Join ("回主界面判定: code={0} bar={1} overlay={2} → {3}" -f $c.code, $c.bar, $c.overlay, $c.want) ($got -eq [bool]$c.want)
}

Write-Host ''
Write-Host '=== 点击锚点（画布比例 → 740x1308 窗口坐标） ===' -ForegroundColor Cyan
$fake = [pscustomobject]@{ X = 0; Y = 0; W = 740; H = 1308 }
$anchorChecks = @(
    @{ Name = 'chatBubble'; X = 658; Y = 750 },
    @{ Name = 'recruitTab'; X = 142; Y = 385 },
    @{ Name = 'inputField'; X = 362; Y = 716 },
    @{ Name = 'gameConfirm'; X = 361; Y = 867 },
    @{ Name = 'browserOk'; X = 544; Y = 786 },
    @{ Name = 'recruitInvite'; X = 587; Y = 890 }
)
foreach ($c in $anchorChecks) {
    $anchors = (Get-V2JoinConfig).anchors
    $a = $anchors.PSObject.Properties[$c.Name].Value
    $p = Convert-V2CanvasToWindowLocal -Win $fake -Fx ([double]$a.fx) -Fy ([double]$a.fy)
    Assert-Join ("{0}: ({1:F0},{2:F0})，期望 ({3},{4})" -f $c.Name, $p.LocalX, $p.LocalY, $c.X, $c.Y) ([Math]::Abs($p.LocalX - $c.X) -le 2 -and [Math]::Abs($p.LocalY - $c.Y) -le 2)
}

Write-Host ''
Write-Host '=== 已在聊天/招募/房间时跳过 ===' -ForegroundColor Cyan
$planCases = @(
    @{ chat = $false; recruit = $false; expect = 'bubble,recruit,invite,input,paste,browserOk,gameConfirm' },
    @{ chat = $true; recruit = $false; expect = 'recruit,invite,input,paste,browserOk,gameConfirm' },
    @{ chat = $true; recruit = $true; expect = 'invite,input,paste,browserOk,gameConfirm' },
    @{ chat = $false; recruit = $false; start = 'input'; expect = 'input,paste,browserOk,gameConfirm' },
    @{ chat = $false; recruit = $false; start = 'browserOk'; expect = 'paste,browserOk,gameConfirm' },
    @{ chat = $false; recruit = $false; returnHome = $true; expect = 'return_home,bubble,recruit,invite,input,paste,browserOk,gameConfirm' }
)
foreach ($c in $planCases) {
    $stage = if ($c.ContainsKey('start')) { [string]$c.start } else { 'normal' }
    $rh = if ($c.ContainsKey('returnHome')) { [bool]$c.returnHome } else { $false }
    $steps = @(Get-V2JoinPlanSteps -ChatOpen $c.chat -RecruitOpen $c.recruit -StartStage $stage -ReturnHome $rh)
    $label = if ($stage -ne 'normal') { "起点=$stage" } elseif ($rh) { "基地回主界面+聊天={0} 招募={1}" -f $c.chat, $c.recruit } else { "聊天={0} 招募={1}" -f $c.chat, $c.recruit }
    Assert-Join ("{0} → {1}" -f $label, $c.expect) (($steps -join ',') -eq $c.expect) ("实际 " + ($steps -join ','))
}

if ($WithOcr) {
    Write-Host ''
    Write-Host '=== 浏览器输入框 OCR 兜底（旧 Chrome 参考图） ===' -ForegroundColor Cyan
    try {
        $ref = Join-Path $root 'testbed\out\_last_10_guest_pasted.png'
        if (Test-Path -LiteralPath $ref) {
            $bmp = [System.Drawing.Bitmap]::FromFile($ref)
            try {
                $cfg = Get-V2StateConfig
                $region = $cfg.ocrRegion
                $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $bmp -Hwnd 999999 -Tag 'selftest_joinroom' -Region $region)
                $po = Get-V2JoinBrowserPromptFromBoxes -Boxes $boxes -Region $region -BitmapWidth $bmp.Width -BitmapHeight $bmp.Height
                Assert-Join 'OCR 识别到浏览器输入框（请输入 + 确定/取消）' ($null -ne $po)
                Assert-Join 'OCR 定位蓝色「确定」≈(544,787)' ($null -ne $po -and $null -ne $po.OkLocalX -and [Math]::Abs($po.OkLocalX - 544) -le 2 -and [Math]::Abs($po.OkLocalY - 787) -le 2) ("实际 " + $(if ($po -and $null -ne $po.OkLocalX) { "($($po.OkLocalX),$($po.OkLocalY))" } else { '无' }))
            } finally { $bmp.Dispose() }
        } else { Write-Host ('  [SKIP] 缺少 {0}' -f $ref) -ForegroundColor Yellow }
    } finally { Stop-V2OcrDaemon }
}

Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
