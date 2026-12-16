# ============================================================
# v2 / joinroom.ps1
# 功能模块：从机进房。
#   主界面聊天气泡 → 聊天面板「招募」→ 招募频道邀请码按钮 → 游戏提示输入框
#   → 浏览器输入框 Ctrl+V → 蓝色确定 → 游戏黄色确认 → 房间页。
#   每一步点击走 core 的 Invoke-V2ClickAssertRetry；断言用固定像素模板，
#   剪贴板邀请码做必要校验；已在房间/聊天/招募频道时按当前状态跳过。
#   依赖 core.ps1 + state.ps1。
# ============================================================
$script:V2JoinCfg = $null
$script:V2JoinCfgSig = ''
$script:V2JoinHwnd = 0
$script:V2JoinMode = ''

function Get-V2JoinConfig {
    $p = Join-Path $script:V2ConfigDir 'joinroom.json'
    if (-not (Test-Path -LiteralPath $p)) { throw "找不到进房配置: $p" }
    $sig = Get-V2FileSignature -Path $p
    if ($null -eq $script:V2JoinCfg -or $script:V2JoinCfgSig -ne $sig) {
        $script:V2JoinCfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        $script:V2JoinCfgSig = $sig
    }
    return $script:V2JoinCfg
}

function Get-V2JoinMarkerMatch {
    param($Bitmap, [string]$Name)
    $cfg = Get-V2JoinConfig
    $entry = $cfg.templates.$Name
    if ($null -eq $entry) { throw "找不到进房模板配置: $Name" }
    $stateCfg = Get-V2StateConfig
    $sx = $Bitmap.Width / [double]$stateCfg.reference.width
    $sy = $Bitmap.Height / [double]$stateCfg.reference.height
    $m = Get-V2StateMetric -Bitmap $Bitmap -TplCfg $entry -ScaleX $sx -ScaleY $sy
    if ($m.Sad -le [double]$entry.sadMax -and $m.Ncc -ge [double]$entry.nccMin) {
        return [pscustomobject]@{
            Name = $Name; LocalX = [int]$m.SadCx; LocalY = [int]$m.SadCy
            Sad = [double]$m.Sad; Ncc = [double]$m.Ncc
        }
    }
    return $null
}

function Get-V2JoinSceneFromBitmap {
    param($Bitmap, [string[]]$Markers)
    $matches = @{}
    foreach ($name in @($Markers)) { $matches[$name] = Get-V2JoinMarkerMatch -Bitmap $Bitmap -Name $name }
    return [pscustomobject]@{ Matches = $matches }
}

function Get-V2JoinScene {
    param([long]$Hwnd, [string[]]$Markers)
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        $scene = Get-V2JoinSceneFromBitmap -Bitmap $grab.Bitmap -Markers $Markers
        $scene | Add-Member -NotePropertyName Window -NotePropertyValue $win -Force
        return $scene
    } finally { $grab.Bitmap.Dispose() }
}

function Get-V2JoinAnchorLocalPoint {
    param($Win, [string]$Name)
    $cfg = Get-V2JoinConfig
    $a = $cfg.anchors.$Name
    if ($null -eq $a) { throw "缺少进房锚点: $Name" }
    return (Convert-V2CanvasToWindowLocal -Win $Win -Fx ([double]$a.fx) -Fy ([double]$a.fy))
}

function Get-V2JoinPointFromScene {
    param($Scene, [string]$MarkerName, [string]$AnchorName)
    $win = $Scene.Window
    if ($MarkerName -and $Scene.Matches.ContainsKey($MarkerName)) {
        $m = $Scene.Matches[$MarkerName]
        if ($null -ne $m) {
            return [pscustomobject]@{
                X = [int]($win.X + $m.LocalX); Y = [int]($win.Y + $m.LocalY)
                LocalX = [int]$m.LocalX; LocalY = [int]$m.LocalY
                Source = ('template:' + $MarkerName)
            }
        }
    }
    $p = Get-V2JoinAnchorLocalPoint -Win $win -Name $AnchorName
    return [pscustomobject]@{
        X = [int][Math]::Round($win.X + $p.LocalX); Y = [int][Math]::Round($win.Y + $p.LocalY)
        LocalX = [int][Math]::Round($p.LocalX); LocalY = [int][Math]::Round($p.LocalY)
        Source = ('anchor:' + $AnchorName)
    }
}

function Read-V2JoinRoomCode {
    param([long]$Hwnd)
    $cfg = Get-V2JoinConfig
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $grab.Bitmap -Hwnd $Hwnd -Tag 'joinroom' -Region $cfg.inviteCodeRegion)
    } finally { $grab.Bitmap.Dispose() }
    return (Find-V2CopyCodeInBoxes -Boxes $boxes)
}

function Get-V2JoinBrowserPromptOcr {
    # Edge/Chrome 原生输入框兜底：模板没命中时用状态模块同一块 OCR 区域识别
    # 「请输入」+「确定/取消」，并返回蓝色「确定」在窗口内的坐标。
    param([long]$Hwnd)
    try {
        $stateCfg = Get-V2StateConfig
        $win = Get-V2Window $Hwnd
        $grab = Invoke-V2Grab $win
        $bw = [int]$grab.Bitmap.Width; $bh = [int]$grab.Bitmap.Height
        try {
            $region = $stateCfg.ocrRegion
            $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $grab.Bitmap -Hwnd $Hwnd -Tag 'joinroomprompt' -Region $region)
        } finally { $grab.Bitmap.Dispose() }
        return (Get-V2JoinBrowserPromptFromBoxes -Boxes $boxes -Region $region -BitmapWidth $bw -BitmapHeight $bh)
    } catch { return $null }
}

function Get-V2JoinBrowserPromptFromBoxes {
    param($Boxes, $Region, [int]$BitmapWidth, [int]$BitmapHeight)
    $stateCfg = Get-V2StateConfig
    $all = (@($Boxes) | ForEach-Object { [string]$_.Norm }) -join '|'
    $isPrompt = (($all -match '请输入') -and ($all -match '确定|取消') -and ($all -notmatch '通过玩家分享') -and ($all -notmatch '请输入邀请码'))
    if (-not $isPrompt) { return $null }
    $ok = @($Boxes | Where-Object { [string]$_.Norm -match '确定' } | Select-Object -First 1)
    $rx = [int][Math]::Round([double]$Region.x * $BitmapWidth / [double]$stateCfg.reference.width)
    $ry = [int][Math]::Round([double]$Region.y * $BitmapHeight / [double]$stateCfg.reference.height)
    $okX = $null; $okY = $null
    if ($ok.Count -gt 0) { $okX = [int]($rx + $ok[0].CX); $okY = [int]($ry + $ok[0].CY) }
    return [pscustomobject]@{ Prompt = $true; OkLocalX = $okX; OkLocalY = $okY; Boxes = $Boxes }
}

function Test-V2JoinBottomBarFromBitmap {
    param($Bitmap)
    try {
        $cfg = Get-V2InitConfig
        $profile = Get-V2PixelProfile -Bitmap $Bitmap
        return ([int]$profile.NavNccHits -ge [int]$cfg.pixels.loadedNavMinHits)
    } catch { return $false }
}

function Test-V2JoinBottomBar {
    param([long]$Hwnd)
    try {
        $grab = Invoke-V2Grab (Get-V2Window $Hwnd)
        try { return (Test-V2JoinBottomBarFromBitmap -Bitmap $grab.Bitmap) } finally { $grab.Bitmap.Dispose() }
    } catch { return $false }
}

function Test-V2JoinCanRecoverHomeFromParts {
    param([string]$PageCode, [bool]$BottomBar, [bool]$OverlaySuspected = $false)
    if ($OverlaySuspected) { return $false }
    if ($PageCode -in @('home', 'room', 'dialog', 'battle', 'battleLoading', 'settle', 'loading')) { return $false }
    return [bool]$BottomBar
}

function Test-V2JoinCanRecoverHome {
    param([long]$Hwnd, [string]$PageCode, [bool]$OverlaySuspected = $false)
    if (-not (Test-V2JoinCanRecoverHomeFromParts -PageCode $PageCode -BottomBar $true -OverlaySuspected $OverlaySuspected)) { return $false }
    return (Test-V2JoinBottomBar -Hwnd $Hwnd)
}

function Get-V2JoinPlanSteps {
    param([bool]$ChatOpen, [bool]$RecruitOpen, [string]$StartStage = 'normal', [bool]$ReturnHome = $false)
    if ($StartStage -eq 'input') { return @('input', 'paste', 'browserOk', 'gameConfirm') }
    if ($StartStage -eq 'browserOk') { return @('paste', 'browserOk', 'gameConfirm') }
    $steps = @()
    if ($ReturnHome) { $steps += 'return_home' }
    if (-not $ChatOpen) { $steps += 'bubble' }
    if (-not $ChatOpen -or -not $RecruitOpen) { $steps += 'recruit' }
    $steps += @('invite', 'input', 'paste', 'browserOk', 'gameConfirm')
    return @($steps)
}

function Get-V2JoinLocatePoint {
    param([string]$Mode, [long]$Hwnd)
    switch ($Mode) {
        'return_home' {
            $st = Get-V2PageState -Hwnd $Hwnd -AllowOcr:$false
            if ($st.code -eq 'home') { throw '已经回到主界面，但 home 断言未通过，停止重复点底栏「战斗」。' }
            if (-not (Test-V2JoinCanRecoverHome -Hwnd $Hwnd -PageCode $st.code -OverlaySuspected ([bool]$st.overlaySuspected))) {
                throw ("当前页面 {0}（{1}）不能通过底栏「战斗」回主界面。" -f $st.label, $st.code)
            }
            return (Get-V2FightAnchorPoint -Win (Get-V2Window $Hwnd))
        }
        'bubble' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('chatHeader', 'chatBubble')
            if ($null -ne $s.Matches['chatHeader']) { throw '聊天面板已经打开，但像素断言未通过，停止重复点气泡。' }
            return (Get-V2JoinPointFromScene -Scene $s -MarkerName 'chatBubble' -AnchorName 'chatBubble')
        }
        'recruit' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('chatHeader')
            if ($null -eq $s.Matches['chatHeader']) { throw '聊天面板不在画面里，无法点击「招募」标签。' }
            return (Get-V2JoinPointFromScene -Scene $s -MarkerName '' -AnchorName 'recruitTab')
        }
        'invite' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('recruitInvite', 'gameConfirm', 'browserOk', 'browserOkEdge', 'browserPrompt')
            if ($null -ne $s.Matches['gameConfirm'] -or $null -ne $s.Matches['browserOk'] -or $null -ne $s.Matches['browserOkEdge'] -or $null -ne $s.Matches['browserPrompt']) {
                throw '已经出现邀请码提示窗/浏览器输入框，但这一步断言未通过，停止重复点邀请码按钮。'
            }
            if ($null -eq $s.Matches['recruitInvite']) { throw '不在招募频道（找不到招募频道邀请码按钮）。' }
            return (Get-V2JoinPointFromScene -Scene $s -MarkerName 'recruitInvite' -AnchorName 'recruitInvite')
        }
        'input' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('gameConfirm', 'gameInput', 'browserOk', 'browserOkEdge', 'browserPrompt')
            if ($null -ne $s.Matches['browserOk'] -or $null -ne $s.Matches['browserOkEdge'] -or $null -ne $s.Matches['browserPrompt']) {
                throw '浏览器输入框已经出现，但这一步断言未通过，停止重复点游戏输入框。'
            }
            if ($null -eq $s.Matches['gameConfirm']) {
                $po = Get-V2JoinBrowserPromptOcr -Hwnd $Hwnd
                if ($null -ne $po) { throw '浏览器输入框已经出现（OCR），但这一步断言未通过，停止重复点游戏输入框。' }
                throw '邀请码提示窗不在画面里，无法点击输入框。'
            }
            return (Get-V2JoinPointFromScene -Scene $s -MarkerName 'gameInput' -AnchorName 'inputField')
        }
        'browserOk' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('browserOk', 'browserOkEdge', 'browserPrompt', 'gameConfirm')
            if ($null -ne $s.Matches['browserOk']) { return (Get-V2JoinPointFromScene -Scene $s -MarkerName 'browserOk' -AnchorName 'browserOk') }
            if ($null -ne $s.Matches['browserOkEdge']) { return (Get-V2JoinPointFromScene -Scene $s -MarkerName 'browserOkEdge' -AnchorName 'browserOk') }
            if ($null -ne $s.Matches['browserPrompt']) {
                $m = $s.Matches['browserPrompt']; $off = (Get-V2JoinConfig).clickOffsets.browserPrompt
                $win = $s.Window
                return [pscustomobject]@{
                    X = [int]($win.X + $m.LocalX + [int]$off.dx)
                    Y = [int]($win.Y + $m.LocalY + [int]$off.dy)
                    LocalX = [int]($m.LocalX + [int]$off.dx); LocalY = [int]($m.LocalY + [int]$off.dy)
                    Source = 'template:browserPrompt+offset'
                }
            }
            $po = Get-V2JoinBrowserPromptOcr -Hwnd $Hwnd
            if ($null -ne $po -and $null -ne $po.OkLocalX) {
                $win = Get-V2Window $Hwnd
                return [pscustomobject]@{
                    X = [int]($win.X + $po.OkLocalX); Y = [int]($win.Y + $po.OkLocalY)
                    LocalX = [int]$po.OkLocalX; LocalY = [int]$po.OkLocalY; Source = 'ocr:确定'
                }
            }
            throw '浏览器输入框不在画面里，无法点蓝色「确定」。'
        }
        'gameConfirm' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('gameConfirm', 'browserOk', 'browserOkEdge', 'browserPrompt')
            if ($null -ne $s.Matches['browserOk'] -or $null -ne $s.Matches['browserOkEdge'] -or $null -ne $s.Matches['browserPrompt']) { throw '浏览器输入框还没关闭，不点游戏内「确认」。' }
            if ($null -eq $s.Matches['gameConfirm']) { throw '找不到游戏内黄色「确认」，提示窗可能已关闭或页面已变。' }
            return (Get-V2JoinPointFromScene -Scene $s -MarkerName 'gameConfirm' -AnchorName 'gameConfirm')
        }
        default { throw ('未知进房步骤: ' + $Mode) }
    }
}

function Test-V2JoinStep {
    param([string]$Mode, [long]$Hwnd)
    switch ($Mode) {
        'return_home' {
            $st = Get-V2PageState -Hwnd $Hwnd -AllowOcr:$false
            return ($st.code -eq 'home')
        }
        'bubble' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('chatHeader')
            return ($null -ne $s.Matches['chatHeader'])
        }
        'recruit' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('recruitSelected', 'recruitInvite')
            return ($null -ne $s.Matches['recruitSelected'] -and $null -ne $s.Matches['recruitInvite'])
        }
        'invite' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('gameConfirm', 'browserOk')
            return ($null -ne $s.Matches['gameConfirm'] -and $null -eq $s.Matches['browserOk'])
        }
        'input' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('browserOk', 'browserOkEdge', 'browserPrompt')
            if ($null -ne $s.Matches['browserOk'] -or $null -ne $s.Matches['browserOkEdge'] -or $null -ne $s.Matches['browserPrompt']) { return $true }
            return ($null -ne (Get-V2JoinBrowserPromptOcr -Hwnd $Hwnd))
        }
        'browserOk' {
            $s = Get-V2JoinScene -Hwnd $Hwnd -Markers @('browserOk', 'browserOkEdge', 'browserPrompt', 'gameConfirm')
            return ($null -eq $s.Matches['browserOk'] -and $null -eq $s.Matches['browserOkEdge'] -and $null -eq $s.Matches['browserPrompt'] -and $null -ne $s.Matches['gameConfirm'])
        }
        'gameConfirm' {
            $st = Get-V2PageState -Hwnd $Hwnd -AllowOcr:$false
            return ($st.code -eq 'room')
        }
        default { return $false }
    }
}

function Invoke-V2JoinClickStep {
    param([long]$Hwnd, [string]$Mode, [string]$StepLabel, [int]$TimeoutMs, [string]$AnchorName, [int]$MaxTries = 0)
    $cfg = Get-V2JoinConfig
    if ($MaxTries -le 0) { $MaxTries = [int]$cfg.timing.maxTries }
    $script:V2JoinHwnd = $Hwnd
    $script:V2JoinMode = $Mode
    $locate = { Get-V2JoinLocatePoint -Mode $script:V2JoinMode -Hwnd $script:V2JoinHwnd }
    $assert = { Test-V2JoinStep -Mode $script:V2JoinMode -Hwnd $script:V2JoinHwnd }
    [void](Invoke-V2ClickAssertRetry -Hwnd $Hwnd -Step $StepLabel -AnchorName $AnchorName -Locate $locate -Assert $assert -MaxTries $MaxTries -AssertTimeoutMs $TimeoutMs -AssertPollMs ([int]$cfg.timing.assertPollMs) -PostClickMs ([int]$cfg.timing.postClickMs) -JitterPx 3)
}

function Send-V2JoinPaste {
    param([long]$Hwnd)
    $cfg = Get-V2JoinConfig
    $win = Get-V2Window $Hwnd
    $focused = Invoke-V2Focus $win
    if (-not $focused) { throw '无法把浏览器窗口置前，Ctrl+V 可能贴错窗口；已停止。' }
    Start-Sleep -Milliseconds 180
    [V2Win32]::CtrlA()
    Start-Sleep -Milliseconds 80
    [V2Win32]::CtrlV()
    Start-Sleep -Milliseconds ([int]$cfg.timing.afterPasteMs)
}

function Invoke-V2JoinRoom {
    param([long]$Hwnd, [switch]$Preview)
    $cfg = Get-V2JoinConfig
    $result = [pscustomobject]@{
        hwnd = $Hwnd
        preview = [bool]$Preview
        startedFrom = ''
        initialLabel = ''
        clipboardCode = ''
        success = $false
        status = ''
        roomCode = ''
        currentState = $null
        currentLabel = ''
        steps = @()
        reason = ''
    }
    $doneSteps = New-Object System.Collections.ArrayList
    try {
        $sta = ([System.Threading.Thread]::CurrentThread.GetApartmentState() -eq [System.Threading.ApartmentState]::STA)
        $clipCode = ''; $clipError = ''
        if ($sta) {
            try { $clipCode = ConvertTo-V2InviteCode -Value (Get-V2ClipboardRaw) } catch { $clipError = [string]$_.Exception.Message }
        } else {
            $clipError = '当前线程不是 STA（剪贴板需要 STA；请用 powershell -STA 运行）。'
        }
        $result.clipboardCode = $clipCode

        $initial = Get-V2PageState -Hwnd $Hwnd -AllowOcr
        $result.startedFrom = $initial.code
        $result.initialLabel = $initial.label
        $result.currentState = $initial
        $result.currentLabel = $initial.label
        if ($initial.code -eq 'room') {
            $roomCode = ''
            try { $roomCode = Read-V2JoinRoomCode -Hwnd $Hwnd } catch { $roomCode = '' }
            if (-not $roomCode -and $clipCode) { $roomCode = $clipCode }
            $result.status = 'already_in_room'
            $result.success = $true
            $result.roomCode = $roomCode
            Write-V2Log ("从机进房：已经在房间页，跳过所有进房步骤；房间码={0}" -f $roomCode) 'OK'
            return $result
        }
        $scene = Get-V2JoinScene -Hwnd $Hwnd -Markers @('chatHeader', 'recruitSelected', 'recruitInvite', 'browserOk', 'browserOkEdge', 'browserPrompt')
        $browserPromptNow = ($null -ne $scene.Matches['browserOk'] -or $null -ne $scene.Matches['browserOkEdge'] -or $null -ne $scene.Matches['browserPrompt'])
        $specialStage = ''
        if ($browserPromptNow -or ($initial.code -eq 'dialog' -and $initial.dialog -eq 'browserPrompt')) {
            $specialStage = 'browserOk'
        } elseif ($initial.code -eq 'dialog' -and $initial.dialog -eq 'inviteInput') {
            $specialStage = 'input'
        } elseif ($initial.code -eq 'dialog' -and $initial.dialog -ne 'chat') {
            $result.status = 'not_ready'
            $result.reason = ("当前有对话框挡着，不能开始进房：{0}" -f $initial.label)
            Write-V2Log ("从机进房：{0}" -f $result.reason) 'WARN'
            return $result
        }
        if ($specialStage) {
            $plan = @(Get-V2JoinPlanSteps -StartStage $specialStage)
            $result.steps = $plan
            Write-V2Log ("从机进房入口：{0}（{1}）；从半途继续，计划步骤：{2}" -f $initial.label, $initial.code, ($plan -join ' → '))
        } else {
            $chatOpen = ($null -ne $scene.Matches['chatHeader']) -or ($initial.code -eq 'dialog' -and $initial.dialog -eq 'chat')
            $recruitOpen = $chatOpen -and (($null -ne $scene.Matches['recruitSelected']) -or ($null -ne $scene.Matches['recruitInvite']))
            $needsReturnHome = $false
            if (-not $chatOpen -and $initial.code -ne 'home') {
                $needsReturnHome = Test-V2JoinCanRecoverHome -Hwnd $Hwnd -PageCode $initial.code -OverlaySuspected ([bool]$initial.overlaySuspected)
                if (-not $needsReturnHome) {
                    $result.status = 'not_ready'
                    $result.reason = ("当前页面是 {0}（{1}），不能通过底栏「战斗」回主界面，也不是主界面/聊天/房间，不能自动进房。" -f $initial.label, $initial.code)
                    Write-V2Log ("从机进房：{0}" -f $result.reason) 'WARN'
                    return $result
                }
                Write-V2Log ("入口页面是 {0}（{1}），底栏「战斗」可见：先点它回主界面，再按原流程进房。" -f $initial.label, $initial.code) 'STEP'
            }
            $plan = @(Get-V2JoinPlanSteps -ChatOpen $chatOpen -RecruitOpen $recruitOpen -ReturnHome $needsReturnHome)
            $result.steps = $plan
            Write-V2Log ("从机进房入口：{0}（{1}）；聊天面板={2}，招募频道={3}；计划步骤：{4}" -f $initial.label, $initial.code, $(if ($chatOpen) { '已打开' } else { '未打开' }), $(if ($recruitOpen) { '已打开' } else { '未打开' }), ($plan -join ' → '))
        }

        if (-not $clipCode) {
            $result.status = 'not_ready'
            $result.reason = ("系统剪贴板里没有 8 位邀请码，无法进房。{0}" -f $(if ($clipError) { '（' + $clipError + '）' } else { '' }))
            if ($Preview) { Write-V2Log ("只读预览：{0}" -f $result.reason) 'WARN' }
            else { Write-V2Log ("从机进房失败：{0}" -f $result.reason) 'ERROR' }
            return $result
        }
        $result.roomCode = $clipCode

        if ($Preview) {
            $result.status = 'would_join'
            Write-V2Log ("只读预览：剪贴板邀请码={0}；将按计划步骤执行；未点击、未发送 Ctrl+V。" -f $clipCode) 'OK'
            return $result
        }
        if (-not $sta) {
            $result.status = 'failed'
            $result.reason = $clipError
            Write-V2Log ("从机进房失败：{0}" -f $result.reason) 'ERROR'
            return $result
        }

        $timing = $cfg.timing
        if ($plan -contains 'return_home') {
            $returnTimeout = if ($null -ne $timing.returnHomeTimeoutMs) { [int]$timing.returnHomeTimeoutMs } else { [int]$timing.stepTimeoutMs }
            Invoke-V2JoinClickStep -Hwnd $Hwnd -Mode 'return_home' -StepLabel '底栏「战斗」回主界面' -AnchorName 'init.json:anchors.fight（底栏「战斗」）' -TimeoutMs $returnTimeout
            [void]$doneSteps.Add('return_home')
            Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note '已点底栏「战斗」回主界面'
            Write-V2Log '像素确认：已回到主界面（home）。' 'OK'
        } else { Write-V2Log '无需回主界面（当前已经在主界面/聊天/半途）。' }
        if ($plan -contains 'bubble') {
            Invoke-V2JoinClickStep -Hwnd $Hwnd -Mode 'bubble' -StepLabel '主界面聊天气泡' -AnchorName 'chatBubble' -TimeoutMs ([int]$timing.stepTimeoutMs)
            [void]$doneSteps.Add('bubble')
            Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note '已打开聊天面板'
            Write-V2Log '像素确认：聊天面板已打开（世界/招募频道头部模板）。' 'OK'
        } else { Write-V2Log '跳过点聊天气泡（按当前状态/阶段）。' }
        if ($plan -contains 'recruit') {
            Invoke-V2JoinClickStep -Hwnd $Hwnd -Mode 'recruit' -StepLabel '聊天面板左栏「招募」' -AnchorName 'recruitTab' -TimeoutMs ([int]$timing.stepTimeoutMs)
            [void]$doneSteps.Add('recruit')
            Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note '已切到招募频道'
            Write-V2Log '像素确认：招募标签已橙色高亮、招募频道右侧出现邀请码按钮。' 'OK'
        } else { Write-V2Log '跳过点「招募」（按当前状态/阶段）。' }
        if ($plan -contains 'invite') {
            Invoke-V2JoinClickStep -Hwnd $Hwnd -Mode 'invite' -StepLabel '招募频道邀请码按钮' -AnchorName 'recruitInvite' -TimeoutMs ([int]$timing.stepTimeoutMs)
            [void]$doneSteps.Add('invite')
            Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note '已弹出邀请码提示窗'
            Write-V2Log '像素确认：已弹出游戏内邀请码提示窗。' 'OK'
        } else { Write-V2Log '跳过点邀请码按钮（已经在提示窗或浏览器输入框阶段）。' }
        if ($plan -contains 'input') {
            $inputTimeout = if ($null -ne $timing.promptTimeoutMs) { [int]$timing.promptTimeoutMs } else { [int]$timing.stepTimeoutMs }
            Invoke-V2JoinClickStep -Hwnd $Hwnd -Mode 'input' -StepLabel '提示窗「请输入邀请码」输入框' -AnchorName 'inputField' -TimeoutMs $inputTimeout
            [void]$doneSteps.Add('input')
            Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note '已弹出浏览器输入框'
            Write-V2Log '确认：浏览器输入框已出现（白框/蓝按钮模板，或 OCR 兜底）。' 'OK'
        } else { Write-V2Log '跳过点游戏输入框（浏览器输入框已经打开）。' }

        # Ctrl+V 前再校验一次剪贴板，使用最新的 8 位码
        $rawNow = ''; $nowCode = ''
        try { $rawNow = Get-V2ClipboardRaw; $nowCode = ConvertTo-V2InviteCode -Value $rawNow } catch { throw ("Ctrl+V 前读取剪贴板失败: {0}" -f $_.Exception.Message) }
        if (-not $nowCode) { throw 'Ctrl+V 前系统剪贴板里没有 8 位邀请码了。' }
        if ($nowCode -ne $clipCode) {
            Write-V2Log ("剪贴板邀请码在流程中变了：{0} → {1}；按最新码继续粘贴。" -f $clipCode, $nowCode) 'WARN'
            $clipCode = $nowCode; $result.clipboardCode = $clipCode; $result.roomCode = $clipCode
        }
        $sceneBeforePaste = Get-V2JoinScene -Hwnd $Hwnd -Markers @('browserOk', 'browserOkEdge', 'browserPrompt')
        $promptStillOpen = ($null -ne $sceneBeforePaste.Matches['browserOk'] -or $null -ne $sceneBeforePaste.Matches['browserOkEdge'] -or $null -ne $sceneBeforePaste.Matches['browserPrompt'])
        if (-not $promptStillOpen) {
            $poNow = Get-V2JoinBrowserPromptOcr -Hwnd $Hwnd
            if ($null -eq $poNow) { throw '准备 Ctrl+V 时浏览器输入框不见了，停止粘贴。' }
        }
        Write-V2Log ("发送 Ctrl+A、Ctrl+V 粘贴邀请码 {0}（窗口置前后）" -f $clipCode)
        Send-V2JoinPaste -Hwnd $Hwnd
        [void]$doneSteps.Add('paste')
        Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note ("已 Ctrl+V 粘贴邀请码 {0}，准备点蓝确定" -f $clipCode)
        Invoke-V2JoinClickStep -Hwnd $Hwnd -Mode 'browserOk' -StepLabel '浏览器输入框蓝色「确定」' -AnchorName 'browserOk' -TimeoutMs ([int]$timing.stepTimeoutMs)
        [void]$doneSteps.Add('browserOk')
        Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note '浏览器输入框已关闭，准备点游戏黄确认'
        Write-V2Log '像素确认：浏览器输入框已消失，游戏提示窗回来了。' 'OK'
        Invoke-V2JoinClickStep -Hwnd $Hwnd -Mode 'gameConfirm' -StepLabel '游戏内黄色「确认」' -AnchorName 'gameConfirm' -TimeoutMs ([int]$timing.finalTimeoutMs) -MaxTries 2
        [void]$doneSteps.Add('gameConfirm')
        Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note '已点游戏黄色确认，确认进入房间页'
        $final = Get-V2PageState -Hwnd $Hwnd -AllowOcr
        $result.currentState = $final
        $result.currentLabel = $final.label
        if ($final.code -ne 'room') { throw ("点了游戏内「确认」后最后确认不是房间页：{0}（{1}）" -f $final.label, $final.code) }
        $result.steps = @($doneSteps)
        $result.success = $true
        $result.status = 'joined'
        $result.roomCode = $clipCode
        Write-V2Log ("从机进房成功：已进入房间，房间码={0}" -f $clipCode) 'OK'
        return $result
    } catch {
        $result.success = $false
        $result.status = 'failed'
        $result.steps = @($doneSteps)
        $result.reason = [string]$_.Exception.Message
        try {
            $stNow = Get-V2PageState -Hwnd $Hwnd -AllowOcr
            $result.currentState = $stNow; $result.currentLabel = $stNow.label
        } catch { }
        try { Write-V2Log ("从机进房失败：{0}" -f $result.reason) 'ERROR' } catch { }
        return $result
    }
}
