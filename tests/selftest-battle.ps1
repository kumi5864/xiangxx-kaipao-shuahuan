#requires -Version 5.1
# 开战/等待结算离线自测：配置、开始按钮模板、OCR 区域、结算关键词解析、返回模板、截图变化度量。
# 不抓屏、不点击游戏；-WithOcr 会跑 OCR。
# 运行: powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\selftest-battle.ps1 -WithOcr
param([switch]$WithOcr)
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\battle.ps1')
$tmpBattle = Join-Path $env:TEMP ('v2-battle-selftest-' + [guid]::NewGuid().ToString('N'))
$tmpOut = Join-Path $tmpBattle 'out'
New-Item -ItemType Directory -Force -Path (Join-Path $tmpOut 'ui'), (Join-Path $tmpOut 'ocr'), (Join-Path $tmpOut 'logs') | Out-Null
$script:V2OutDir = $tmpOut
$script:V2OcrDir = Join-Path $tmpOut 'ocr'
$script:V2LogDir = Join-Path $tmpOut 'logs'
# 用默认 2K 档案的模板/配置做参考图测试，避免当前已是 1080p 手动档案时断言失真。
$tmpCfg = Join-Path $tmpBattle 'config'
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
function Assert-Battle {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

Write-Host ''
Write-Host '=== 战斗流程配置 ===' -ForegroundColor Cyan
$cfg = Get-V2BattleConfig
Assert-Battle '等待 6 分钟（360000ms）' ([int]$cfg.timing.minBattleWaitMs -eq 360000) ("实际 " + $cfg.timing.minBattleWaitMs)
Assert-Battle '6 分钟后每 20 秒轮询一次' ([int]$cfg.timing.settlePollMs -eq 20000) ("实际 " + $cfg.timing.settlePollMs)
Assert-Battle '结算等待上限默认按单次战斗最长时间 20 分钟（1200000ms）' ([int]$cfg.timing.settleMaxWaitMs -eq 1200000) ("实际 " + $cfg.timing.settleMaxWaitMs)
$settleSetPath = Join-Path (Get-V2UiDir) 'autoloop_settings.json'
[IO.File]::WriteAllText($settleSetPath, (@{ battleMaxMinutes = 25 } | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))
$script:V2BattleCfg = $null
$cfg25 = Get-V2BattleConfig
Assert-Battle '设置单次战斗最长时间=25 分钟 → battle 的 settleMaxWaitMs=1500000ms' ([int]$cfg25.timing.settleMaxWaitMs -eq 1500000) ("实际 " + $cfg25.timing.settleMaxWaitMs)
Remove-Item -LiteralPath $settleSetPath -Force -ErrorAction SilentlyContinue
$script:V2BattleCfg = $null
Assert-Battle '结算超时失败状态：普通等待/接续等待都是 settle_timeout' ((Get-V2BattleFailureStatus -Reason '等待结算 OCR 超时（房主命中 []，从机命中 []）') -eq 'settle_timeout' -and (Get-V2BattleFailureStatus -Reason '接续等待结算 OCR 超时（房主命中 []，从机命中 []）') -eq 'settle_timeout')
Assert-Battle '掉线/异地登录失败状态优先于超时/普通 failed' ((Get-V2BattleFailureStatus -Reason '等待结算 OCR 超时' -HealthStatus 'network') -eq 'network' -and (Get-V2BattleFailureStatus -Reason '等待结算 OCR 超时' -HealthStatus 'kicked') -eq 'kicked' -and (Get-V2BattleFailureStatus -Reason '其他错误') -eq 'failed')
Assert-Battle '结算关键词是 奖励总览/伤害统计/问题上报 且至少命中2个' (@($cfg.settle.keywords).Count -eq 3 -and @($cfg.settle.keywords) -contains '奖励总览' -and @($cfg.settle.keywords) -contains '伤害统计' -and @($cfg.settle.keywords) -contains '问题上报' -and [int]$cfg.settle.minKeywordHits -eq 2) ("实际 " + (@($cfg.settle.keywords) -join ',') + ' min=' + $cfg.settle.minKeywordHits)
Assert-Battle '两窗画面变化阈值约 20（0..255 平均像素差）' ([double]$cfg.changeDetection.minMeanAbsDiff -ge 15 -and [double]$cfg.changeDetection.minMeanAbsDiff -le 30) ("实际 " + $cfg.changeDetection.minMeanAbsDiff)

Write-Host ''
Write-Host '=== 开始按钮模板 ===' -ForegroundColor Cyan
$roomRef = Join-Path $PSScriptRoot 'refs\battle_room_host.png'
Assert-Battle '当前 Chrome 房主房间参考图存在' (Test-Path -LiteralPath $roomRef)
Assert-Battle '开始按钮模板文件存在' (Test-Path -LiteralPath (Join-Path $v2 'config\templates\battle\start_game.png'))
if (Test-Path -LiteralPath $roomRef) {
    $bmp = [System.Drawing.Bitmap]::FromFile($roomRef)
    try {
        $m = Get-V2BattleStartTemplateMatch -Bitmap $bmp
        Assert-Battle '当前房主房间命中「开始游戏」模板' ($null -ne $m)
        Assert-Battle '模板中心≈(364,1170)' ($null -ne $m -and [Math]::Abs($m.LocalX - 364) -le 2 -and [Math]::Abs($m.LocalY - 1170) -le 2) ("实际 " + $(if ($m) { "($($m.LocalX),$($m.LocalY))" } else { '无' }))
    } finally { $bmp.Dispose() }
}
$negCases = @(
    @{ f = 'testbed\out\_last_12_guest_join_wait.png'; name = '从机房间等待开始' },
    @{ f = 'testbed\out\start_20261214_212916\H_03_home.png'; name = '主界面' }
)
foreach ($c in $negCases) {
    $full = Join-Path $root $c.f
    if (-not (Test-Path -LiteralPath $full)) { Write-Host ("  [SKIP] 缺少参考图: {0}" -f $c.f) -ForegroundColor Yellow; continue }
    $bmp = [System.Drawing.Bitmap]::FromFile($full)
    try { Assert-Battle ("{0}不误命中开始按钮模板" -f $c.name) ($null -eq (Get-V2BattleStartTemplateMatch -Bitmap $bmp)) }
    finally { $bmp.Dispose() }
}

Write-Host ''
Write-Host '=== 两窗画面变化度量 ===' -ForegroundColor Cyan
$roomPath = if (Test-Path -LiteralPath $roomRef) { $roomRef } else { Join-Path $root 'testbed\out\_last_04_host_room.png' }
if (Test-Path -LiteralPath $roomPath) {
    $src = [System.Drawing.Bitmap]::FromFile($roomPath)
    try {
        $same = [V2Pix]::MeanAbsDiff($src, $src, 4)
        Assert-Battle '同一张图平均像素差=0' ($same -eq 0) ("实际 " + $same)
        $copy = New-Object System.Drawing.Bitmap($src)
        try {
            $g = [System.Drawing.Graphics]::FromImage($copy)
            try { $g.FillRectangle([System.Drawing.Brushes]::Black, 0, [int]($src.Height * 0.25), $src.Width, [int]($src.Height * 0.6)) } finally { $g.Dispose() }
            $d = [V2Pix]::MeanAbsDiff($src, $copy, 4)
            Assert-Battle '大块画面变化可按阈值判定' ($d -ge [double]$cfg.changeDetection.minMeanAbsDiff) ("实际 " + [Math]::Round($d, 2))
        } finally { $copy.Dispose() }
    } finally { $src.Dispose() }
}
$small = New-Object System.Drawing.Bitmap(8, 8); $large = New-Object System.Drawing.Bitmap(9, 9)
try { Assert-Battle '尺寸不同的截图返回 255（不误判为变化量小）' ([V2Pix]::MeanAbsDiff($small, $large, 4) -eq 255) }
finally { $small.Dispose(); $large.Dispose() }

Write-Host ''
Write-Host '=== 结算关键词解析（模拟 OCR 框） ===' -ForegroundColor Cyan
$region = [pscustomobject]@{ x = 60; y = 160; w = 620; h = 1020 }
$fakeBoxes = @(
    [pscustomobject]@{ Norm = '奖励总览'; CX = 70; CY = 780 },
    [pscustomobject]@{ Norm = '伤害统计'; CX = 244; CY = 781 },
    [pscustomobject]@{ Norm = '问题上报'; CX = 418; CY = 780 },
    [pscustomobject]@{ Norm = '返回'; CX = 230; CY = 838 }
)
$info = Get-V2BattleSettleInfoFromBoxes -Boxes $fakeBoxes -Region $region -BitmapWidth 740 -BitmapHeight 1308
Assert-Battle '三个结算标签命中，判定为结算页' ($info.Settle -and $info.HitCount -eq 3) ("实际 settle=$($info.Settle) hits=$($info.HitCount)")
Assert-Battle '返回 OCR 中心换算到窗口内≈(290,998)' ([Math]::Abs([double]$info.ReturnLocalX - 290) -le 1 -and [Math]::Abs([double]$info.ReturnLocalY - 998) -le 1) ("实际 ($($info.ReturnLocalX),$($info.ReturnLocalY))")
$oneBox = @([pscustomobject]@{ Norm = '奖励总览'; CX = 70; CY = 780 })
$infoOne = Get-V2BattleSettleInfoFromBoxes -Boxes $oneBox -Region $region -BitmapWidth 740 -BitmapHeight 1308
Assert-Battle '只命中1个关键词时不判定为结算页' (-not $infoOne.Settle) ("实际 " + $infoOne.Settle)

Write-Host ''
Write-Host '=== 结算返回按钮模板 / 状态页 ===' -ForegroundColor Cyan
$settleRef = Join-Path $root 'testbed\out\round_20261214_205905\H_r1_settle.png'
if (Test-Path -LiteralPath $settleRef) {
    $bmp = [System.Drawing.Bitmap]::FromFile($settleRef)
    try {
        $stateCfg = Get-V2StateConfig
        $state = Get-V2PageStateFromBitmap -Bitmap $bmp -Hwnd 0 -AllowOcr:$false
        Assert-Battle '整窗结算参考图被状态模块识别为 settle' ($state.code -eq 'settle') ("实际 " + $state.code)
        $retTpl = @($stateCfg.pages.settle.templates | Where-Object { [string]$_.file -match 'settle_return' } | Select-Object -First 1)[0]
        $rm = Get-V2StateMetric -Bitmap $bmp -TplCfg $retTpl -ScaleX 1 -ScaleY 1
        Assert-Battle '结算「返回」模板命中' ($rm.Sad -le [double]$retTpl.sadMax -and $rm.Ncc -ge [double]$retTpl.nccMin) ("实际 sad=$($rm.Sad) ncc=$($rm.Ncc)")
        Assert-Battle '「返回」模板中心≈(362,1148)' ([Math]::Abs($rm.SadCx - 362) -le 2 -and [Math]::Abs($rm.SadCy - 1148) -le 2) ("实际 ($($rm.SadCx),$($rm.SadCy))")
    } finally { $bmp.Dispose() }
} else { Write-Host ("  [SKIP] 缺少 {0}" -f $settleRef) -ForegroundColor Yellow }

Write-Host ''
Write-Host '=== 步骤配置 ===' -ForegroundColor Cyan
$defs = @(Get-V2StepDefinitions)
$battleDef = @($defs | Where-Object { [string]$_.id -eq 'battle_round' })
Assert-Battle 'steps.json 含 battle_round（双窗）' ($battleDef.Count -eq 1 -and [string]$battleDef[0].role -eq 'both' -and [string]$battleDef[0].name -eq '开战/等待结算') ("实际 " + $(if ($battleDef.Count) { "$($battleDef[0].id)/$($battleDef[0].role)/$($battleDef[0].name)" } else { '无' }))
$joinIndex = -1; $battleIndex = -1
for ($i = 0; $i -lt $defs.Count; $i++) {
    if ([string]$defs[$i].id -eq 'join_room') { $joinIndex = $i }
    if ([string]$defs[$i].id -eq 'battle_round') { $battleIndex = $i }
}
Assert-Battle 'battle_round 排在 join_room 之后' ($battleIndex -gt $joinIndex -and $battleIndex -ge 0) ("实际 join=$joinIndex battle=$battleIndex")

if ($WithOcr) {
    Write-Host ''
    Write-Host '=== OCR：旧 Edge 房主开始按钮 / 两窗结算关键词 ===' -ForegroundColor Cyan
    try {
        $oldHost = Join-Path $root 'testbed\out\_last_04_host_room.png'
        if (Test-Path -LiteralPath $oldHost) {
            $bmp = [System.Drawing.Bitmap]::FromFile($oldHost)
            try {
                $cfg2 = Get-V2BattleConfig
                $reg = $cfg2.startGameOcrRegion
                $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $bmp -Hwnd 999998 -Tag 'selftest_battle_start' -Region $reg)
                $hit = @($boxes | Where-Object { [string]$_.Norm -match '开始游戏' } | Select-Object -First 1)
                Assert-Battle '旧 Edge 房主图：OCR 兜底找到「开始游戏」' ($hit.Count -gt 0) ("框数 " + $boxes.Count)
                if ($hit.Count -gt 0) {
                    Assert-Battle '旧 Edge 开始按钮 OCR 中心约在 (362,1168) 附近' ([Math]::Abs(($reg.x + [int]$hit[0].CX) - 362) -le 25 -and [Math]::Abs(($reg.y + [int]$hit[0].CY) - 1168) -le 25) ("实际 " + ($reg.x + [int]$hit[0].CX) + ',' + ($reg.y + [int]$hit[0].CY))
                }
            } finally { $bmp.Dispose() }
        } else { Write-Host ("  [SKIP] 缺少 {0}" -f $oldHost) -ForegroundColor Yellow }
        $stateCfg = Get-V2StateConfig
        foreach ($f in @('H_r1_settle.png', 'G_r1_settle.png')) {
            $p = Join-Path $root ('testbed\out\round_20261214_205905\' + $f)
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $bmp = [System.Drawing.Bitmap]::FromFile($p)
            try {
                $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $bmp -Hwnd 999997 -Tag 'selftest_battle_settle' -Region $stateCfg.ocrRegion)
                $si = Get-V2BattleSettleInfoFromBoxes -Boxes $boxes -Region $stateCfg.ocrRegion -BitmapWidth $bmp.Width -BitmapHeight $bmp.Height
                Assert-Battle ("{0}: OCR 命中奖励总览/伤害统计/问题上报（至少2个）" -f $f) ($si.Settle -and $si.HitCount -ge 2) ("实际 " + (@($si.Hits) -join ',') + '；全部文字=' + ((@($boxes) | ForEach-Object { [string]$_.Norm }) -join '|'))
            } finally { $bmp.Dispose() }
        }
    } finally { Stop-V2OcrDaemon }
}

Write-Host ''
Write-Host '=== 失败路径：保留原始异常，battleAt 可写 ===' -ForegroundColor Cyan
# 模拟 resume 后已经进入战斗、battleAt 已赋值，随后 settle OCR 抛错。
# 真机路径里 catch 曾因 result 没有 battleAt 属性再次抛错，把原始失败原因盖掉。
$script:V2BattleFailureTestReason = '模拟原始错误：结算 OCR 异常（不能丢）'
function Get-V2PageState {
    param([long]$Hwnd, [switch]$AllowOcr)
    return [pscustomobject]@{ code = 'settle'; label = '结算' }
}
function Test-V2BattleHealthIfDue {
    param([switch]$Force)
    return 'ok'
}
function Start-V2OcrDaemon { }
function Stop-V2OcrDaemon { }
function Get-V2BattleSettleInfo {
    param([long]$Hwnd)
    throw $script:V2BattleFailureTestReason
}
$failureResult = $null
$failureThrew = $false
$failureWrapper = ''
try {
    $failureResult = Invoke-V2BattleRound -HostHwnd 1001 -GuestHwnd 1002 -Resume
} catch {
    $failureThrew = $true
    $failureWrapper = [string]$_.Exception.Message
}
Assert-Battle '失败路径返回结果，不因写结果字段二次抛错；原始错误原因保留' ((-not $failureThrew) -and $null -ne $failureResult -and -not [bool]$failureResult.success -and [string]$failureResult.reason -eq $script:V2BattleFailureTestReason -and [string]$failureResult.status -eq 'failed') ("threw=$failureThrew wrapper=$failureWrapper reason=$(if ($null -ne $failureResult) { [string]$failureResult.reason }); status=$(if ($null -ne $failureResult) { [string]$failureResult.status });")
Assert-Battle '失败路径能写入 battleAt（结果里有该字段且为时间字符串）' ($null -ne $failureResult -and -not [string]::IsNullOrWhiteSpace([string]$failureResult.battleAt) -and [string]$failureResult.battleAt -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}$') ("battleAt=$(if ($null -ne $failureResult) { [string]$failureResult.battleAt } else { '<no result>' })")

Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
