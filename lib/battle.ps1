# ============================================================
# v2 / battle.ps1
# 功能模块：开战 → 确认两窗进入战斗 → 等 6 分钟 → OCR 抓结算 → 两窗点返回。
#   1) 等房主房间人数变成 multi（从机到齐）且房主「开始游戏」按钮可定位；
#   2) 点击房主「开始游戏」，用两个窗口截图前后变化确认进入战斗；
#   3) 等待 6 分钟（先停自己的常驻 OCR；等待/结算期间每 3~4 分钟巡检一次掉线/异地登录弹窗）；
#   4) 重新开启 OCR，抓「奖励总览 / 伤害统计 / 问题上报」确认是结算页；
#   5) 两个窗口分别定位并点击「返回」，用 OCR 确认结算关键词消失。
#   依赖 core.ps1 + state.ps1。
# ============================================================
$script:V2BattleCfg = $null
$script:V2BattleCfgSig = ''
$script:V2BattleBaseHost = $null
$script:V2BattleBaseGuest = $null
$script:V2BattleStartHostHwnd = 0
$script:V2BattleStartGuestHwnd = 0
$script:V2BattleChangeThreshold = 20.0
$script:V2BattleChangeStep = 4
$script:V2BattleReturnHwnd = 0
$script:V2BattleHealthActive = $false
$script:V2BattleHealthHost = 0
$script:V2BattleHealthGuest = 0
$script:V2BattleHealthNextAt = $null
$script:V2BattleHealthStatus = ''

function Get-V2BattleSettleMaxWaitMs {
    # 单次战斗最长时间（分钟）由 UI 设置持久化；缺省 20 分钟。config 里的原值只作后备，不在这里修改。
    $minutes = 20
    try {
        $p = Join-Path (Get-V2UiDir) 'autoloop_settings.json'
        if (Test-Path -LiteralPath $p) {
            $d = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
            if ($null -ne $d -and $d.PSObject.Properties['battleMaxMinutes']) {
                $v = 0
                if ([int]::TryParse([string]$d.battleMaxMinutes, [ref]$v) -and $v -ge 1 -and $v -le 600) { $minutes = $v }
            }
        }
    } catch { }
    return [int]($minutes * 60 * 1000)
}

function Get-V2BattleFailureStatus {
    param([string]$Reason = '', [string]$HealthStatus = '')
    if ($HealthStatus -eq 'network' -or $HealthStatus -eq 'kicked') { return $HealthStatus }
    if ([string]$Reason -match '等待结算 OCR 超时|接续等待结算 OCR 超时') { return 'settle_timeout' }
    return 'failed'
}

function Get-V2BattleConfig {
    $p = Join-Path $script:V2ConfigDir 'battle.json'
    if (-not (Test-Path -LiteralPath $p)) { throw "找不到战斗流程配置: $p" }
    $sig = Get-V2FileSignature -Path $p
    # 单次战斗最长时间设置也参与签名：运行中修改设置后重新取配置也能生效。
    try {
        $sp = Join-Path (Join-Path $script:V2OutDir 'ui') 'autoloop_settings.json'
        $sig = $sig + '|' + (Get-V2FileSignature -Path $sp)
    } catch { }
    if ($null -eq $script:V2BattleCfg -or $script:V2BattleCfgSig -ne $sig) {
        $script:V2BattleCfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        $script:V2BattleCfg.timing.settleMaxWaitMs = Get-V2BattleSettleMaxWaitMs
        $script:V2BattleCfgSig = $sig
    }
    return $script:V2BattleCfg
}

function Test-V2BattleHealthIfDue {
    param([switch]$Force)
    if (-not $script:V2BattleHealthActive) { return 'ok' }
    if ($null -eq $script:V2BattleHealthNextAt) { $script:V2BattleHealthNextAt = Get-Date }
    if (-not $Force -and (Get-Date) -lt $script:V2BattleHealthNextAt) { return 'ok' }
    $cfg = Get-V2BattleConfig
    $interval = [int]$cfg.healthInspectIntervalMs
    if ($interval -lt 1000) { $interval = 210000 }
    $script:V2BattleHealthNextAt = (Get-Date).AddMilliseconds($interval)
    if ($null -eq (Get-Command 'Get-V2HealthPair' -ErrorAction SilentlyContinue)) { return 'ok' }
    try {
        $pair = Get-V2HealthPair -HostHwnd $script:V2BattleHealthHost -GuestHwnd $script:V2BattleHealthGuest
    } catch {
        Write-V2Log ("健康巡检 OCR 失败（按未发现处理）: {0}" -f $_.Exception.Message) 'WARN'
        return 'ok'
    }
    $h = [string]$pair.Health
    if ($h -eq 'network' -or $h -eq 'kicked') {
        $script:V2BattleHealthStatus = $h
        Write-V2Log ("健康巡检：{0}（房主={1}/{2}，从机={3}/{4}）" -f $h, $pair.Host.Health, $pair.Host.Evidence, $pair.Guest.Health, $pair.Guest.Evidence) 'ERROR'
        return $h
    }
    Write-V2Log ("健康巡检：ok（房主/从机均未发现掉线或异地登录弹窗；下次约 {0} 秒后）" -f [Math]::Round($interval / 1000.0)) 'INFO'
    return 'ok'
}

function Get-V2BattleStartTemplateMatch {
    param($Bitmap)
    $cfg = Get-V2BattleConfig
    $stateCfg = Get-V2StateConfig
    $sx = $Bitmap.Width / [double]$stateCfg.reference.width
    $sy = $Bitmap.Height / [double]$stateCfg.reference.height
    $m = Get-V2StateMetric -Bitmap $Bitmap -TplCfg $cfg.startGame -ScaleX $sx -ScaleY $sy
    if ($m.Sad -le [double]$cfg.startGame.sadMax -and $m.Ncc -ge [double]$cfg.startGame.nccMin) {
        return [pscustomobject]@{
            LocalX = [int]$m.SadCx; LocalY = [int]$m.SadCy
            Sad = [double]$m.Sad; Ncc = [double]$m.Ncc; Source = 'template:startGame'
        }
    }
    return $null
}

function Get-V2BattleGrabBitmap {
    param([long]$Hwnd)
    $g = Invoke-V2Grab (Get-V2Window $Hwnd)
    return $g.Bitmap
}

function Get-V2BattleStartPoint {
    param([long]$Hwnd)
    $cfg = Get-V2BattleConfig
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        try {
            $m = Get-V2BattleStartTemplateMatch -Bitmap $grab.Bitmap
            if ($null -ne $m) {
                return [pscustomobject]@{
                    X = [int]($win.X + $m.LocalX); Y = [int]($win.Y + $m.LocalY)
                    LocalX = [int]$m.LocalX; LocalY = [int]$m.LocalY; Source = $m.Source
                }
            }
        } catch { }
        $region = $cfg.startGameOcrRegion
        $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $grab.Bitmap -Hwnd $Hwnd -Tag 'battlestart' -Region $region)
        $hit = @($boxes | Where-Object { [string]$_.Norm -match '开始游戏' } | Select-Object -First 1)
        if ($hit.Count -gt 0) {
            $stateCfg = Get-V2StateConfig
            $sx = $grab.Bitmap.Width / [double]$stateCfg.reference.width
            $sy = $grab.Bitmap.Height / [double]$stateCfg.reference.height
            $rx = [int][Math]::Round([double]$region.x * $sx)
            $ry = [int][Math]::Round([double]$region.y * $sy)
            $lx = $rx + [int]$hit[0].CX; $ly = $ry + [int]$hit[0].CY
            return [pscustomobject]@{
                X = [int]($win.X + $lx); Y = [int]($win.Y + $ly)
                LocalX = $lx; LocalY = $ly; Source = 'ocr:开始游戏'
            }
        }
        return $null
    } finally { $grab.Bitmap.Dispose() }
}

function Get-V2BattleReadyNow {
    param([long]$HostHwnd, [long]$GuestHwnd)
    $hs = Get-V2PageState -Hwnd $HostHwnd -AllowOcr:$false
    $gs = Get-V2PageState -Hwnd $GuestHwnd -AllowOcr:$false
    $occ = $null; $arrived = $false; $start = $null
    if ($hs.code -eq 'room' -and $gs.code -eq 'room') {
        try { $occ = Get-V2RoomOccupancy -Hwnd $HostHwnd } catch { $occ = $null }
        if ($null -ne $occ -and $occ.Occupancy -eq 'multi') {
            $arrived = $true
            try { $start = Get-V2BattleStartPoint -Hwnd $HostHwnd } catch { $start = $null }
        }
    }
    return [pscustomobject]@{
        HostState = $hs; GuestState = $gs
        Occupancy = $(if ($null -ne $occ) { $occ.Occupancy } else { 'unknown' })
        GuestArrived = $arrived
        StartPoint = $start
        Ready = ($arrived -and $null -ne $start)
    }
}

function Wait-V2BattleReady {
    param([long]$HostHwnd, [long]$GuestHwnd, [int]$TimeoutMs, [int]$PollMs)
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    $lastLog = (Get-Date).AddSeconds(-10)
    $last = $null
    while ((Get-Date) -lt $deadline) {
        $last = Get-V2BattleReadyNow -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
        if ($last.Ready) { return $last }
        if (((Get-Date) - $lastLog).TotalSeconds -ge 10) {
            Write-V2Log ("等待从机到齐/开始按钮：房主 {0}，从机 {1}，房主房间人数 {2}" -f $last.HostState.code, $last.GuestState.code, $last.Occupancy)
            $lastLog = Get-Date
        }
        Start-Sleep -Milliseconds $PollMs
    }
    $last = Get-V2BattleReadyNow -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
    throw ("等待从机到齐/开始游戏按钮超时（房主 {0}，从机 {1}，房主房间人数 {2}）" -f $last.HostState.code, $last.GuestState.code, $last.Occupancy)
}

function Get-V2BattleBitmapDiff {
    param([long]$Hwnd, $Baseline, [int]$Step)
    $bmp = Get-V2BattleGrabBitmap -Hwnd $Hwnd
    try { return [double][V2Pix]::MeanAbsDiff($Baseline, $bmp, $Step) } finally { $bmp.Dispose() }
}

function Wait-V2BattleBothChanged {
    param([long]$HostHwnd, [long]$GuestHwnd, [int]$TimeoutMs, [int]$PollMs, [int]$StablePolls)
    $cfg = Get-V2BattleConfig
    $step = [int]$cfg.changeDetection.sampleStep
    $threshold = [double]$cfg.changeDetection.minMeanAbsDiff
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    $stable = 0; $lastH = 0.0; $lastG = 0.0
    while ((Get-Date) -lt $deadline) {
        $lastH = Get-V2BattleBitmapDiff -Hwnd $HostHwnd -Baseline $script:V2BattleBaseHost -Step $step
        $lastG = Get-V2BattleBitmapDiff -Hwnd $GuestHwnd -Baseline $script:V2BattleBaseGuest -Step $step
        if ($lastH -ge $threshold -and $lastG -ge $threshold) {
            $stable++
            if ($stable -ge [Math]::Max(1, $StablePolls)) {
                return [pscustomobject]@{ HostDiff = [Math]::Round($lastH, 2); GuestDiff = [Math]::Round($lastG, 2) }
            }
        } else {
            $stable = 0
        }
        Start-Sleep -Milliseconds $PollMs
    }
    throw ("等待两个窗口进入战斗超时：房主画面差 {0:F1}，从机画面差 {1:F1}，阈值 {2:F1}" -f $lastH, $lastG, $threshold)
}

function Invoke-V2BattleStartClick {
    param([long]$HostHwnd, [long]$GuestHwnd)
    $cfg = Get-V2BattleConfig
    $script:V2BattleStartHostHwnd = $HostHwnd
    $script:V2BattleStartGuestHwnd = $GuestHwnd
    $script:V2BattleChangeThreshold = [double]$cfg.changeDetection.minMeanAbsDiff
    $script:V2BattleChangeStep = [int]$cfg.changeDetection.sampleStep
    $locate = {
        $info = Get-V2BattleReadyNow -HostHwnd $script:V2BattleStartHostHwnd -GuestHwnd $script:V2BattleStartGuestHwnd
        if ($info.HostState.code -ne 'room') { throw '房主已经不在房间（可能已进入战斗），停止重复点开始游戏。' }
        if ($info.GuestState.code -ne 'room') { throw '从机不在房间，停止点开始游戏。' }
        if (-not $info.GuestArrived) { throw '从机尚未到齐，停止点开始游戏。' }
        if ($null -eq $info.StartPoint) { throw '找不到房主房间里的「开始游戏」按钮。' }
        return $info.StartPoint
    }
    $assert = {
        $d = Get-V2BattleBitmapDiff -Hwnd $script:V2BattleStartHostHwnd -Baseline $script:V2BattleBaseHost -Step $script:V2BattleChangeStep
        return ($d -ge $script:V2BattleChangeThreshold)
    }
    [void](Invoke-V2ClickAssertRetry -Hwnd $HostHwnd -Step '房间「开始游戏」' -AnchorName 'battle.startGame' -Locate $locate -Assert $assert -MaxTries ([int]$cfg.timing.startClickMaxTries) -AssertTimeoutMs ([int]$cfg.timing.startClickAssertTimeoutMs) -AssertPollMs 500 -PostClickMs ([int]$cfg.timing.startClickPostMs) -JitterPx 3)
}

function Get-V2BattleSettleInfoFromBoxes {
    param($Boxes, $Region, [int]$BitmapWidth, [int]$BitmapHeight)
    $cfg = Get-V2BattleConfig
    $stateCfg = Get-V2StateConfig
    $all = (@($Boxes) | ForEach-Object { [string]$_.Norm }) -join '|'
    $hits = @()
    foreach ($kw in @($cfg.settle.keywords)) {
        if ($all -match [regex]::Escape([string]$kw)) { $hits += [string]$kw }
    }
    $isSettle = ($hits.Count -ge [int]$cfg.settle.minKeywordHits)
    $ret = @($Boxes | Where-Object { [string]$_.Norm -match '^返回$' -or [string]$_.Norm -match '返回' } | Select-Object -First 1)
    $retX = $null; $retY = $null
    if ($ret.Count -gt 0 -and $null -ne $Region) {
        $rx = [int][Math]::Round([double]$Region.x * $BitmapWidth / [double]$stateCfg.reference.width)
        $ry = [int][Math]::Round([double]$Region.y * $BitmapHeight / [double]$stateCfg.reference.height)
        $retX = $rx + [int]$ret[0].CX
        $retY = $ry + [int]$ret[0].CY
    }
    return [pscustomobject]@{
        Settle = $isSettle; Hits = $hits; HitCount = $hits.Count
        ReturnLocalX = $retX; ReturnLocalY = $retY; Boxes = $Boxes
    }
}

function Get-V2BattleSettleInfo {
    param([long]$Hwnd)
    $stateCfg = Get-V2StateConfig
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    $bw = [int]$grab.Bitmap.Width; $bh = [int]$grab.Bitmap.Height
    try {
        $region = $stateCfg.ocrRegion
        $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $grab.Bitmap -Hwnd $Hwnd -Tag 'battlesettle' -Region $region)
    } finally { $grab.Bitmap.Dispose() }
    $info = Get-V2BattleSettleInfoFromBoxes -Boxes $boxes -Region $region -BitmapWidth $bw -BitmapHeight $bh
    $info | Add-Member -NotePropertyName Window -NotePropertyValue $win -Force
    return $info
}

function Get-V2BattleReturnPoint {
    param([long]$Hwnd, $SettleInfo = $null)
    $stateCfg = Get-V2StateConfig
    $retTpl = @($stateCfg.pages.settle.templates | Where-Object { [string]$_.file -match 'settle_return' } | Select-Object -First 1)
    if ($null -eq $SettleInfo) { $SettleInfo = Get-V2BattleSettleInfo -Hwnd $Hwnd }
    if ($null -ne $SettleInfo -and -not $SettleInfo.Settle) { return $null }
    $win = Get-V2Window $Hwnd
    if ($null -ne $retTpl -and $retTpl.Count -gt 0) {
        $tpl = $retTpl[0]
        $grab = Invoke-V2Grab $win
        try {
            $sx = $grab.Bitmap.Width / [double]$stateCfg.reference.width
            $sy = $grab.Bitmap.Height / [double]$stateCfg.reference.height
            $m = Get-V2StateMetric -Bitmap $grab.Bitmap -TplCfg $tpl -ScaleX $sx -ScaleY $sy
            if ($m.Sad -le [double]$tpl.sadMax -and $m.Ncc -ge [double]$tpl.nccMin) {
                return [pscustomobject]@{
                    X = [int]($win.X + $m.SadCx); Y = [int]($win.Y + $m.SadCy)
                    LocalX = [int]$m.SadCx; LocalY = [int]$m.SadCy; Source = 'template:settle_return'
                }
            }
        } finally { $grab.Bitmap.Dispose() }
    }
    if ($null -ne $SettleInfo -and $null -ne $SettleInfo.ReturnLocalX) {
        return [pscustomobject]@{
            X = [int]($win.X + $SettleInfo.ReturnLocalX); Y = [int]($win.Y + $SettleInfo.ReturnLocalY)
            LocalX = [int]$SettleInfo.ReturnLocalX; LocalY = [int]$SettleInfo.ReturnLocalY; Source = 'ocr:返回'
        }
    }
    return $null
}

function Invoke-V2BattleReturnClick {
    param([long]$Hwnd, [string]$Role)
    $cfg = Get-V2BattleConfig
    $script:V2BattleReturnHwnd = $Hwnd
    $locate = {
        $info = Get-V2BattleSettleInfo -Hwnd $script:V2BattleReturnHwnd
        if (-not $info.Settle) { throw '当前不是结算页，停止点返回。' }
        $p = Get-V2BattleReturnPoint -Hwnd $script:V2BattleReturnHwnd -SettleInfo $info
        if ($null -eq $p) { throw '结算页找不到「返回」按钮。' }
        return $p
    }
    $assert = {
        $info = Get-V2BattleSettleInfo -Hwnd $script:V2BattleReturnHwnd
        return (-not $info.Settle)
    }
    [void](Invoke-V2ClickAssertRetry -Hwnd $Hwnd -Step ("结算页「返回」({0})" -f $Role) -AnchorName 'battle.settleReturn' -Locate $locate -Assert $assert -MaxTries ([int]$cfg.timing.returnClickMaxTries) -AssertTimeoutMs ([int]$cfg.timing.returnClickAssertTimeoutMs) -AssertPollMs 800 -PostClickMs ([int]$cfg.timing.returnClickPostMs) -JitterPx 3)
}

function Wait-V2BattleMinimum {
    param([int]$Ms, [int]$NoteEveryMs)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    if ($NoteEveryMs -le 0) { $NoteEveryMs = 60000 }
    while ($sw.ElapsedMilliseconds -lt $Ms) {
        $remain = $Ms - [int]$sw.ElapsedMilliseconds
        $chunk = [int][Math]::Min([double]$NoteEveryMs, [double]$remain)
        if ($chunk -lt 50) { $chunk = 50 }
        Start-Sleep -Milliseconds $chunk
        $left = $Ms - [int]$sw.ElapsedMilliseconds
        if ($left -gt 0) {
            $min = [int][Math]::Ceiling($left / 60000.0)
            Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'running' -Note ("等待结算：还需约 {0} 分钟" -f $min)
            Write-V2Log ("等待结算中：还需约 {0} 分钟（只按巡检节奏做健康 OCR）" -f $min)
        }
        $h = Test-V2BattleHealthIfDue
        if ($h -ne 'ok') { return $h }
    }
    return 'ok'
}

function Invoke-V2BattleRound {
    param([long]$HostHwnd, [long]$GuestHwnd, [switch]$Preview, [switch]$Resume)
    $cfg = Get-V2BattleConfig
    $result = [pscustomobject]@{
        hostHwnd = $HostHwnd; guestHwnd = $GuestHwnd; preview = [bool]$Preview
        success = $false; status = ''; reason = ''
        resumed = $false
        guestArrived = $false; startButtonFound = $false; startClicked = $false
        battleEntered = $false; hostDiff = $null; guestDiff = $null
        minWaitDone = $false
        settleHostHits = @(); settleGuestHits = @()
        hostReturnClicked = $false; guestReturnClicked = $false
        currentHostCode = ''; currentHostLabel = ''
        currentGuestCode = ''; currentGuestLabel = ''
        battleAt = ''
        updatedAt = ''
    }
    $battleAt = $null
    try {
        if ($Resume) {
            # 从当前战斗/结算状态接续：不重新等待房间、不点开始、不重复计一次开打。
            $hs = Get-V2PageState -Hwnd $HostHwnd -AllowOcr
            $gs = Get-V2PageState -Hwnd $GuestHwnd -AllowOcr
            $result.currentHostCode = $hs.code; $result.currentHostLabel = $hs.label
            $result.currentGuestCode = $gs.code; $result.currentGuestLabel = $gs.label
            $allowed = @('battle', 'battleLoading', 'settle')
            if (-not (($allowed -contains [string]$hs.code) -and ($allowed -contains [string]$gs.code))) {
                $result.status = 'not_resumable'
                $result.reason = ("当前不是可接续的战斗/结算状态：房主 {0}，从机 {1}" -f $hs.code, $gs.code)
                Write-V2Log ("只读/接续判断：{0}" -f $result.reason) 'WARN'
                return $result
            }
            if ($Preview) {
                $result.resumed = $true
                $result.status = 'would_resume'
                $result.reason = ("可从当前状态接续：房主 {0}，从机 {1}；真实执行会继续战斗等待/结算并点返回，不重新开战。" -f $hs.code, $gs.code)
                Write-V2Log ("只读预览：{0}" -f $result.reason) 'OK'
                return $result
            }
            $result.resumed = $true
            $result.battleEntered = $true
            $battleAt = Get-Date
            $script:V2BattleHealthActive = $true
            $script:V2BattleHealthHost = $HostHwnd
            $script:V2BattleHealthGuest = $GuestHwnd
            $script:V2BattleHealthStatus = ''
            $healthInterval = [int]$cfg.healthInspectIntervalMs
            if ($healthInterval -lt 1000) { $healthInterval = 210000 }
            $script:V2BattleHealthNextAt = (Get-Date).AddMilliseconds($healthInterval)
            Write-V2Log ("从当前战斗/结算状态接续：房主 {0}（{1}），从机 {2}（{3}）；不重新点开始，不重复计数。" -f $hs.code, $hs.label, $gs.code, $gs.label) 'STEP'
            Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'running' -Note '从当前战斗/结算状态接续'

            $hasSettle = ($hs.code -eq 'settle' -or $gs.code -eq 'settle')
            $waitMs = 0
            if (-not $hasSettle) {
                $known = $null
                $lastAt = ''
                try { $lastAt = [string](Get-V2CounterState).lastBattleAt } catch { $lastAt = '' }
                if ($lastAt) {
                    $dt = [datetime]::MinValue
                    if ([datetime]::TryParse($lastAt, [ref]$dt)) {
                        $age = ((Get-Date) - $dt).TotalMilliseconds
                        if ($age -ge 0 -and $age -le 900000) { $known = $dt }
                    }
                }
                if ($null -ne $known) {
                    $age = ((Get-Date) - $known).TotalMilliseconds
                    $waitMs = [int][Math]::Max(0.0, [double]$cfg.timing.minBattleWaitMs - $age)
                    Write-V2Log ("接续等待：计数器上次进入战斗约 {0} 秒前，还需等约 {1} 秒。" -f [Math]::Round($age / 1000.0, 1), [Math]::Round($waitMs / 1000.0, 1)) 'STEP'
                } else {
                    $waitMs = [int]$cfg.timing.minBattleWaitMs
                    Write-V2Log ("接续等待：没有可用的上次进入战斗时间，按完整 {0} 分钟等待。" -f [Math]::Round($waitMs / 60000.0, 1)) 'STEP'
                }
            } else {
                Write-V2Log '接续：已检测到至少一个窗口在结算页，跳过 6 分钟等待，直接进入结算轮询。' 'STEP'
            }
            if ($waitMs -gt 0) {
                Stop-V2OcrDaemon
                $healthWait = Wait-V2BattleMinimum -Ms $waitMs -NoteEveryMs ([int]$cfg.timing.stageNoteEveryMs)
                if ($healthWait -ne 'ok') { throw ("健康巡检发现 {0}，接续等待中止。" -f $healthWait) }
            }
            $result.minWaitDone = $true
            Start-V2OcrDaemon
            $settleDeadline = (Get-Date).AddMilliseconds([int]$cfg.timing.settleMaxWaitMs)
            $hostInfo = $null; $guestInfo = $null; $settled = $false
            while ((Get-Date) -lt $settleDeadline) {
                $healthNow = Test-V2BattleHealthIfDue
                if ($healthNow -ne 'ok') { throw ("健康巡检发现 {0}，接续结算等待中止。" -f $healthNow) }
                $hostInfo = Get-V2BattleSettleInfo -Hwnd $HostHwnd
                $guestInfo = Get-V2BattleSettleInfo -Hwnd $GuestHwnd
                $result.settleHostHits = @($hostInfo.Hits)
                $result.settleGuestHits = @($guestInfo.Hits)
                Write-V2Log ("接续结算 OCR：房主命中 [{0}]，从机命中 [{1}]" -f (@($hostInfo.Hits) -join '、'), (@($guestInfo.Hits) -join '、'))
                if ($hostInfo.Settle -and $guestInfo.Settle) { $settled = $true; break }
                Start-Sleep -Milliseconds ([int]$cfg.timing.settlePollMs)
            }
            if (-not $settled) {
                throw ("接续等待结算 OCR 超时（房主命中 [{0}]，从机命中 [{1}]）" -f (@($hostInfo.Hits) -join '、'), (@($guestInfo.Hits) -join '、'))
            }
            $healthBeforeReturn = Test-V2BattleHealthIfDue -Force
            if ($healthBeforeReturn -ne 'ok') { throw ("健康巡检发现 {0}，暂不点击结算返回。" -f $healthBeforeReturn) }
            Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'running' -Note '接续：结算 OCR 命中，准备点返回'
            Invoke-V2BattleReturnClick -Hwnd $HostHwnd -Role 'host'
            $result.hostReturnClicked = $true
            Write-V2Log '房主已点击「返回」。' 'OK'
            Invoke-V2BattleReturnClick -Hwnd $GuestHwnd -Role 'guest'
            $result.guestReturnClicked = $true
            Write-V2Log '从机已点击「返回」。' 'OK'
            $fh = Get-V2PageState -Hwnd $HostHwnd -AllowOcr:$false
            $fg = Get-V2PageState -Hwnd $GuestHwnd -AllowOcr:$false
            $result.currentHostCode = $fh.code; $result.currentHostLabel = $fh.label
            $result.currentGuestCode = $fg.code; $result.currentGuestLabel = $fg.label
            $result.success = $true
            $result.status = 'returned'
            Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'done' -Note '从当前战斗/结算状态接续，已返回'
            Write-V2Log '接续流程完成：结算已返回。' 'OK'
            return $result
        }
        if ($Preview) {
            $r = Get-V2BattleReadyNow -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
            $result.guestArrived = $r.GuestArrived
            $result.startButtonFound = ($null -ne $r.StartPoint)
            $result.currentHostCode = $r.HostState.code; $result.currentHostLabel = $r.HostState.label
            $result.currentGuestCode = $r.GuestState.code; $result.currentGuestLabel = $r.GuestState.label
            if ($r.Ready) {
                $result.status = 'would_start'
                Write-V2Log ("只读预览：从机已到齐，房主「开始游戏」定位成功（{0}）；真实执行会点开始、确认双窗进战斗、等6分钟后OCR结算并点返回。" -f $r.StartPoint.Source) 'OK'
            } else {
                $result.status = 'not_ready'
                $result.reason = ("当前不满足开始条件：房主 {0}，从机 {1}，房主房间人数 {2}，开始按钮 {3}" -f $r.HostState.code, $r.GuestState.code, $r.Occupancy, $(if ($null -ne $r.StartPoint) { '已找到' } else { '未找到' }))
                Write-V2Log ("只读预览：{0}" -f $result.reason) 'WARN'
            }
            return $result
        }

        Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'running' -Note '等待从机到齐和房主开始按钮'
        Write-V2Log '等待从机到齐（房主房间人数=multi）且房主「开始游戏」可见…' 'STEP'
        $ready = Wait-V2BattleReady -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd -TimeoutMs ([int]$cfg.timing.guestWaitTimeoutMs) -PollMs ([int]$cfg.timing.guestPollMs)
        $result.guestArrived = $true
        $result.startButtonFound = $true
        Write-V2Log ("从机已到齐；开始按钮定位来源={0}" -f $ready.StartPoint.Source) 'OK'

        $script:V2BattleBaseHost = Get-V2BattleGrabBitmap -Hwnd $HostHwnd
        $script:V2BattleBaseGuest = Get-V2BattleGrabBitmap -Hwnd $GuestHwnd
        $script:V2BattleChangeThreshold = [double]$cfg.changeDetection.minMeanAbsDiff
        $script:V2BattleChangeStep = [int]$cfg.changeDetection.sampleStep
        Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'running' -Note '点击房主「开始游戏」，确认双窗进入战斗'
        Invoke-V2BattleStartClick -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
        $result.startClicked = $true
        Write-V2Log '开始游戏已点击；等待两个窗口画面都变化…' 'STEP'
        $changed = Wait-V2BattleBothChanged -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd -TimeoutMs ([int]$cfg.timing.battleEntryTimeoutMs) -PollMs ([int]$cfg.timing.battleEntryPollMs) -StablePolls ([int]$cfg.changeDetection.stablePolls)
        $result.hostDiff = $changed.HostDiff; $result.guestDiff = $changed.GuestDiff
        $result.battleEntered = $true
        $battleAt = Get-Date
        Write-V2Log ("两个窗口画面都已变化（房主差 {0}，从机差 {1}）→ 已进入战斗。" -f $changed.HostDiff, $changed.GuestDiff) 'OK'
        if ($null -ne (Get-Command 'Register-V2CounterBattleStarted' -ErrorAction SilentlyContinue)) {
            try {
                $cu = Register-V2CounterBattleStarted
                if ($cu.Enabled) {
                    Write-V2Log ("计数器：成功进入战斗 +1（累计 {0} 局）；房主票 {1}->{2}，房主体力 {3}->{4}，从机体力 {5}->{6}" -f $cu.GamesStarted, $cu.Before.hostTickets, $cu.After.hostTickets, $cu.Before.hostStamina, $cu.After.hostStamina, $cu.Before.guestStamina, $cu.After.guestStamina) 'OK'
                    if (@($cu.Shortfall).Count -gt 0) {
                        Write-V2Log ("计数器：本次开打有资源不够扣，未扣成负数：{0}" -f ((@($cu.Shortfall) | ForEach-Object { "{0}(需{1}/有{2})" -f $_.Resource, $_.Need, $_.Have }) -join '；')) 'WARN'
                    }
                } else {
                    Write-V2Log '计数器尚未设置（out\ui\counter.json 不存在），本次开打未计数。' 'WARN'
                }
            } catch {
                Write-V2Log ("计数器更新失败（不影响战斗流程）：{0}" -f $_.Exception.Message) 'WARN'
            }
        }
        $script:V2BattleHealthActive = $true
        $script:V2BattleHealthHost = $HostHwnd
        $script:V2BattleHealthGuest = $GuestHwnd
        $script:V2BattleHealthStatus = ''
        $healthInterval = [int]$cfg.healthInspectIntervalMs
        if ($healthInterval -lt 1000) { $healthInterval = 210000 }
        $script:V2BattleHealthNextAt = (Get-Date).AddMilliseconds($healthInterval)
        Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'running' -Note '双窗已进入战斗，等待6分钟（每3~4分钟巡检掉线/异地登录）'

        # 6 分钟等待期间不再常驻 OCR；只每 3~4 分钟巡检掉线和异地登录，6 分钟后再做结算 OCR。
        Stop-V2OcrDaemon
        Write-V2Log '已停止常驻 OCR；等待 6 分钟，期间每 3~4 分钟巡检一次掉线/异地登录。' 'STEP'
        $healthWait = Wait-V2BattleMinimum -Ms ([int]$cfg.timing.minBattleWaitMs) -NoteEveryMs ([int]$cfg.timing.stageNoteEveryMs)
        if ($healthWait -ne 'ok') { throw ("健康巡检发现 {0}，战斗等待中止。" -f $healthWait) }
        $result.minWaitDone = $true
        Write-V2Log '6 分钟到，重新开启 OCR 检测结算…' 'STEP'
        Start-V2OcrDaemon
        Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'running' -Note '6分钟到，重新开启OCR检测结算'

        $settleDeadline = $battleAt.AddMilliseconds([int]$cfg.timing.settleMaxWaitMs)
        $hostInfo = $null; $guestInfo = $null; $settled = $false
        while ((Get-Date) -lt $settleDeadline) {
            $healthNow = Test-V2BattleHealthIfDue
            if ($healthNow -ne 'ok') { throw ("健康巡检发现 {0}，结算等待中止。" -f $healthNow) }
            $hostInfo = Get-V2BattleSettleInfo -Hwnd $HostHwnd
            $guestInfo = Get-V2BattleSettleInfo -Hwnd $GuestHwnd
            $result.settleHostHits = @($hostInfo.Hits)
            $result.settleGuestHits = @($guestInfo.Hits)
            Write-V2Log ("结算 OCR：房主命中 [{0}]，从机命中 [{1}]" -f (@($hostInfo.Hits) -join '、'), (@($guestInfo.Hits) -join '、'))
            if ($hostInfo.Settle -and $guestInfo.Settle) { $settled = $true; break }
            Start-Sleep -Milliseconds ([int]$cfg.timing.settlePollMs)
        }
        if (-not $settled) {
            throw ("等待结算 OCR 超时（房主命中 [{0}]，从机命中 [{1}]）" -f (@($hostInfo.Hits) -join '、'), (@($guestInfo.Hits) -join '、'))
        }
        $healthBeforeReturn = Test-V2BattleHealthIfDue -Force
        if ($healthBeforeReturn -ne 'ok') { throw ("健康巡检发现 {0}，暂不点击结算返回。" -f $healthBeforeReturn) }
        Write-V2Log ("检测到结算：房主 [{0}]，从机 [{1}]" -f (@($hostInfo.Hits) -join '、'), (@($guestInfo.Hits) -join '、')) 'OK'
        Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'running' -Note '结算 OCR 命中，准备点返回'

        Invoke-V2BattleReturnClick -Hwnd $HostHwnd -Role 'host'
        $result.hostReturnClicked = $true
        Write-V2Log '房主已点击「返回」。' 'OK'
        Invoke-V2BattleReturnClick -Hwnd $GuestHwnd -Role 'guest'
        $result.guestReturnClicked = $true
        Write-V2Log '从机已点击「返回」。' 'OK'

        $fh = Get-V2PageState -Hwnd $HostHwnd -AllowOcr:$false
        $fg = Get-V2PageState -Hwnd $GuestHwnd -AllowOcr:$false
        $result.currentHostCode = $fh.code; $result.currentHostLabel = $fh.label
        $result.currentGuestCode = $fg.code; $result.currentGuestLabel = $fg.label
        $result.success = $true
        $result.status = 'returned'
        Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'done' -Note '已从结算页返回（两窗都已点返回）'
        Write-V2Log '战斗流程完成：两窗结算已点返回。' 'OK'
        return $result
    } catch {
        $result.success = $false
        $result.reason = [string]$_.Exception.Message
        $result.status = Get-V2BattleFailureStatus -Reason $result.reason -HealthStatus $script:V2BattleHealthStatus
        try {
            if ($null -ne $battleAt) { $result.battleAt = $battleAt.ToString('yyyy-MM-dd HH:mm:ss.fff') }
        } catch {
            # battleAt 写入失败不能覆盖上面刚记录的原始异常。
        }
        try {
            $fh = Get-V2PageState -Hwnd $HostHwnd -AllowOcr
            $fg = Get-V2PageState -Hwnd $GuestHwnd -AllowOcr
            $result.currentHostCode = $fh.code; $result.currentHostLabel = $fh.label
            $result.currentGuestCode = $fg.code; $result.currentGuestLabel = $fg.label
        } catch { }
        try { Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'failed' -Note ([string]$result.reason) } catch { }
        try { Write-V2Log ("战斗流程失败：{0}" -f $result.reason) 'ERROR' } catch { }
        return $result
    } finally {
        $result.updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        $script:V2BattleHealthActive = $false
        $script:V2BattleHealthHost = 0
        $script:V2BattleHealthGuest = 0
        $script:V2BattleHealthNextAt = $null
        $script:V2BattleHealthStatus = ''
        if ($null -ne $script:V2BattleBaseHost) { try { $script:V2BattleBaseHost.Dispose() } catch { }; $script:V2BattleBaseHost = $null }
        if ($null -ne $script:V2BattleBaseGuest) { try { $script:V2BattleBaseGuest.Dispose() } catch { }; $script:V2BattleBaseGuest = $null }
    }
}
