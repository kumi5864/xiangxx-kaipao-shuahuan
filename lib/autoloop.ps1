# ============================================================
# v2 / autoloop.ps1
# 自动循环的共享逻辑：
#   - 允许主从切换 / 测试区显示 / 单次战斗最长时间设置（out\ui\autoloop_settings.json）
#   - 循环进度上下文（out\ui\autoloop_progress.json）
#   - 开始点判定（主页/基地、房间、战斗/结算、上局队友邀请）
#   - 循环上限（按当前模式从计数器计算）、当前进度与停止门
#   - 主从切换（绑定+计数器）、调用初始化流程让两窗就绪（F5 是初始化的一部分）
# 依赖 core.ps1 + counter.ps1；Switch-V2AutoLoopRoles 另需 UiModel.ps1；
# Invoke-V2AutoLoopInitializeBoth 需要入口先 dot-source lib\init-module.ps1（F5 属于初始化流程的一部分）。
# ============================================================
$script:V2AutoLoopSettingsFile = 'autoloop_settings.json'
$script:V2AutoLoopProgressFile = 'autoloop_progress.json'

function Get-V2AutoLoopSettingsPath {
    return (Join-Path (Get-V2UiDir) $script:V2AutoLoopSettingsFile)
}

function Get-V2AutoLoopSettings {
    $d = Read-V2Json -Path (Get-V2AutoLoopSettingsPath)
    $allow = $true; $showTest = $false; $battleMax = 20
    if ($null -ne $d) {
        if ($d.PSObject.Properties['allowSwap']) { try { $allow = [bool]$d.allowSwap } catch { } }
        if ($d.PSObject.Properties['showTest']) { try { $showTest = [bool]$d.showTest } catch { } }
        if ($d.PSObject.Properties['battleMaxMinutes']) {
            try {
                $v = 0
                if ([int]::TryParse([string]$d.battleMaxMinutes, [ref]$v) -and $v -ge 1 -and $v -le 600) { $battleMax = $v }
            } catch { }
        }
    }
    return [pscustomobject]@{
        AllowSwap = $allow; ShowTest = $showTest; BattleMaxMinutes = $battleMax
        Path = (Get-V2AutoLoopSettingsPath)
    }
}

function Set-V2AutoLoopSettings {
    param(
        [Nullable[bool]]$AllowSwap = $null,
        [Nullable[bool]]$ShowTest = $null,
        [Nullable[int]]$BattleMaxMinutes = $null
    )
    $cur = Get-V2AutoLoopSettings
    $a = $cur.AllowSwap; $s = $cur.ShowTest; $b = [int]$cur.BattleMaxMinutes
    if ($null -ne $AllowSwap) { $a = [bool]$AllowSwap }
    if ($null -ne $ShowTest) { $s = [bool]$ShowTest }
    if ($null -ne $BattleMaxMinutes) {
        $b = [int]$BattleMaxMinutes
        if ($b -lt 1 -or $b -gt 600) { throw ("单次战斗最长时间必须在 1~600 分钟之间，收到 {0}" -f $b) }
    }
    $data = [pscustomobject]@{
        allowSwap = $a
        showTest = $s
        battleMaxMinutes = $b
        updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
    Write-V2JsonAtomic -Path (Get-V2AutoLoopSettingsPath) -Data $data
    return [pscustomobject]@{ AllowSwap = $a; ShowTest = $s; BattleMaxMinutes = $b }
}

function Invoke-V2UiStartupCleanup {
    param([switch]$Force)
    if (-not $Force -and $env:V2_UI_SKIP_STARTUP_CLEANUP -eq '1') {
        return [pscustomobject]@{ Skipped = $true; PreservedBattleMaxMinutes = 20; RemovedCount = 0; Failed = @(); OutDir = $script:V2OutDir }
    }
    # 进入 UI 时只保留“单次战斗最长时间”；绑定/计数器/初始化/步骤/日志/结果/进度全部清掉。
    $cur = Get-V2AutoLoopSettings
    $battleMax = [int]$cur.BattleMaxMinutes
    $outDir = $script:V2OutDir
    $removed = 0
    $failed = @()
    $dirs = @((Get-V2UiDir), (Join-Path $outDir 'logs'), (Join-Path $outDir 'ocr'))
    foreach ($dir in $dirs) {
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($item in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
            try {
                [void](Remove-V2ItemWithRetry -Path $item.FullName -Retries 6 -DelayMs 120)
                $removed++
            } catch {
                $failed += ("{0}: {1}" -f $item.FullName, $_.Exception.Message)
            }
        }
    }
    foreach ($name in @('last_loaded_host.png', 'last_loaded_guest.png', 'last_init_ready.png')) {
        $p = Join-Path $outDir $name
        if (Test-Path -LiteralPath $p) {
            try {
                [void](Remove-V2ItemWithRetry -Path $p -Retries 6 -DelayMs 120)
                $removed++
            } catch {
                $failed += ("{0}: {1}" -f $p, $_.Exception.Message)
            }
        }
    }
    $data = [pscustomobject]@{
        battleMaxMinutes = $battleMax
        updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
    Write-V2JsonAtomic -Path (Get-V2AutoLoopSettingsPath) -Data $data
    return [pscustomobject]@{
        Skipped = $false
        PreservedBattleMaxMinutes = $battleMax
        RemovedCount = $removed
        Failed = @($failed)
        OutDir = $outDir
    }
}

function Get-V2AutoLoopProgressPath {
    return (Join-Path (Get-V2UiDir) $script:V2AutoLoopProgressFile)
}

function Read-V2AutoLoopProgress {
    return (Read-V2Json -Path (Get-V2AutoLoopProgressPath))
}

function Write-V2AutoLoopProgress {
    param($Context)
    if ($null -eq $Context) { return }
    try {
        if ($Context.PSObject.Properties['updatedAt']) { $Context.updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') }
        else { $Context | Add-Member -NotePropertyName updatedAt -NotePropertyValue (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') -Force }
    } catch { }
    Write-V2JsonAtomic -Path (Get-V2AutoLoopProgressPath) -Data $Context
    return $Context
}

function New-V2AutoLoopProgressContext {
    param(
        [long]$HostHwnd, [long]$GuestHwnd,
        [bool]$AllowSwap = $true,
        [int]$StartGames = 0, [int]$Limit = 0,
        [string]$StartStage = '', [string]$StartStageLabel = '',
        [string]$Status = 'running', [string]$Reason = '',
        [int]$Current = 0
    )
    return [pscustomobject]@{
        running = ($Status -eq 'running')
        status = [string]$Status
        reason = [string]$Reason
        pid = [int]$PID
        hostHwnd = [long]$HostHwnd
        guestHwnd = [long]$GuestHwnd
        allowSwap = [bool]$AllowSwap
        startGames = [int]$StartGames
        limit = [int]$Limit
        current = [int]$Current
        startStage = [string]$StartStage
        startStageLabel = [string]$StartStageLabel
        startedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
}

function Set-V2AutoLoopProgressStopped {
    param(
        [string]$Status,
        [string]$Reason = '',
        [int]$Current = -1,
        [Nullable[int]]$Limit = $null,
        [int]$OwnerPid = -1
    )
    $d = Read-V2AutoLoopProgress
    if ($null -eq $d) {
        $d = New-V2AutoLoopProgressContext -HostHwnd 0 -GuestHwnd 0 -AllowSwap $true -StartGames 0 -Limit 0 -Status $Status -Reason $Reason
    }
    $d | Add-Member -NotePropertyName running -NotePropertyValue $false -Force
    $d | Add-Member -NotePropertyName status -NotePropertyValue ([string]$Status) -Force
    $d | Add-Member -NotePropertyName reason -NotePropertyValue ([string]$Reason) -Force
    if ($Current -ge 0) { $d | Add-Member -NotePropertyName current -NotePropertyValue ([int]$Current) -Force }
    if ($null -ne $Limit) { $d | Add-Member -NotePropertyName limit -NotePropertyValue ([int]$Limit) -Force }
    if ($OwnerPid -ge 0 -and $null -eq $d.PSObject.Properties['pid']) { $d | Add-Member -NotePropertyName pid -NotePropertyValue ([int]$OwnerPid) -Force }
    $d | Add-Member -NotePropertyName updatedAt -NotePropertyValue (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') -Force
    Write-V2JsonAtomic -Path (Get-V2AutoLoopProgressPath) -Data $d
    return $d
}

function Get-V2AutoLoopLimit {
    param($State, [bool]$AllowSwap = $true)
    if ($null -eq $State) { $State = Get-V2CounterState }
    $cap = Get-V2CounterCapacity -State $State
    if ($AllowSwap) { return [int]$cap.RemainingGames }
    return [int]$cap.CurrentRoleGames
}

function Get-V2AutoLoopProgressCount {
    param($State, [int]$StartGames)
    if ($null -eq $State) { return 0 }
    $n = [int]$State.gamesStarted - [int]$StartGames
    if ($n -lt 0) { return 0 }
    return $n
}

function Get-V2AutoLoopGate {
    param(
        $Decision,
        [bool]$AllowSwap = $true,
        [int]$Current = 0,
        [int]$Limit = 0,
        [switch]$ManualLimit
    )
    if ($Decision.ShouldSwap -and -not $AllowSwap) {
        return [pscustomobject]@{
            Stop = $true; Status = 'swap_disabled'
            Reason = '房主票不足且未启用主从切换，循环停止。'
        }
    }
    if ((($ManualLimit -and $Current -ge $Limit) -or (-not $ManualLimit -and $Limit -gt 0 -and $Current -ge $Limit))) {
        return [pscustomobject]@{
            Stop = $true; Status = 'limit_reached'
            Reason = ("达到循环上限：本次循环上限 {0} 局，已成功进战斗 {1} 局。" -f $Limit, $Current)
        }
    }
    if ($Decision.ShouldStop) {
        return [pscustomobject]@{
            Stop = $true; Status = 'resources'
            Reason = [string]$Decision.Reason
        }
    }
    return [pscustomobject]@{
        Stop = $false; Status = 'continue'
        Reason = ''
    }
}

function Get-V2AutoStartPlan {
    param(
        $HostState, $GuestState,
        [string]$HostRoomOccupancy = ''
    )
    $h = ''; $g = ''; $hd = ''; $gd = ''
    if ($null -ne $HostState) { $h = [string]$HostState.code; $hd = [string]$HostState.dialog }
    if ($null -ne $GuestState) { $g = [string]$GuestState.code; $gd = [string]$GuestState.dialog }
    $battleSet = @('battle', 'battleLoading', 'settle')
    $hb = ($battleSet -contains $h); $gb = ($battleSet -contains $g)
    if ($hb -and $gb) {
        $mode = if ($h -eq 'settle' -and $g -eq 'settle') { 'settle' } else { 'battle' }
        return [pscustomobject]@{
            Plan = 'resume'; Stage = 'resume_battle'; ResumeMode = $mode
            Actions = @('battle_round_resume')
            HostCode = $h; GuestCode = $g
            Label = ("从当前{0}状态接续" -f $(if ($mode -eq 'settle') { '结算' } else { '战斗' }))
            Reason = '两窗都在战斗/加载/结算状态：不重新建房/开战，继续等待/结算/返回。'
        }
    }
    if ($hb -or $gb) {
        return [pscustomobject]@{
            Plan = 'unsupported'; Stage = 'unsupported'; ResumeMode = ''
            Actions = @(); HostCode = $h; GuestCode = $g
            Label = '无法接续'
            Reason = ("只有一个窗口在战斗/结算（房主={0}，从机={1}），不强行开新局；请等结算结束或人工处理。" -f $h, $g)
        }
    }
    $teamDialogs = @('teamInviteHost', 'teamInviteGuest')
    $hostTeam = ($h -eq 'dialog' -and ($teamDialogs -contains $hd))
    $guestTeam = ($g -eq 'dialog' -and ($teamDialogs -contains $gd))
    if ($hostTeam -or $guestTeam) {
        return [pscustomobject]@{
            Plan = 'team_flow'; Stage = 'team_flow'; ResumeMode = ''
            Actions = @()
            HostCode = $h; GuestCode = $g
            Label = '接续上局队友确认/正常循环'
            Reason = '当前有上局队友邀请弹窗：交给正常循环的上局确认/主从切换流程处理。'
        }
    }
    $homeBase = @('home', 'base')
    if (($homeBase -contains $h) -and ($homeBase -contains $g)) {
        return [pscustomobject]@{
            Plan = 'create_room'; Stage = 'create_room'; ResumeMode = ''
            Actions = @('create_room', 'copy_code', 'join_room', 'battle_round')
            HostCode = $h; GuestCode = $g
            Label = '主页/基地 → 建房'
            Reason = '两窗都在主页/基地：从建房开始。'
        }
    }
    if ($h -eq 'room') {
        if ($g -eq 'room' -and $HostRoomOccupancy -eq 'multi') {
            return [pscustomobject]@{
                Plan = 'battle_round'; Stage = 'battle_round'; ResumeMode = ''
                Actions = @('battle_round')
                HostCode = $h; GuestCode = $g
                Label = '房间已双人 → 检测是否开始'
                Reason = '房主在房间且房间人数 multi、从机也在房间：直接检测是否开始。'
            }
        }
        return [pscustomobject]@{
            Plan = 'copy_code'; Stage = 'copy_code'; ResumeMode = ''
            Actions = @('copy_code', 'join_room', 'battle_round')
            HostCode = $h; GuestCode = $g
            Label = '房间 → 复制邀请码 → 进房 → 检测是否开始'
            Reason = '房主在房间，尚未确认已双人：复制邀请码、让从机进房、再检测是否开始。'
        }
    }
    if ($homeBase -contains $h) {
        return [pscustomobject]@{
            Plan = 'unsupported'; Stage = 'unsupported'; ResumeMode = ''
            Actions = @(); HostCode = $h; GuestCode = $g
            Label = '无法确定起点'
            Reason = ("房主在 {0}，但从机在 {1}：两窗不在同一阶段，不自动建房/进房；请先把两窗都切到主页/基地或房间。" -f $h, $g)
        }
    }
    return [pscustomobject]@{
        Plan = 'unsupported'; Stage = 'unsupported'; ResumeMode = ''
        Actions = @(); HostCode = $h; GuestCode = $g
        Label = '无法确定起点'
        Reason = ("无法从当前两窗状态确定起点（房主={0}，从机={1}）。" -f $h, $g)
    }
}

function Invoke-V2AutoLoopInitializeBoth {
    param([long]$HostHwnd, [long]$GuestHwnd)
    if ($null -eq (Get-Command 'Initialize-V2All' -ErrorAction SilentlyContinue)) {
        throw '缺少 lib\init-module.ps1：换主从后必须走初始化流程（内部 F5/最大化/网页全屏/固定窗口/等加载/主界面就绪），不能只发裸 F5。'
    }
    Write-V2Log ("按新角色初始化两窗（房主 hwnd={0}，从机 hwnd={1}；初始化内部会 F5、最大化、网页全屏、固定窗口、等待加载并确认主界面就绪）…" -f $HostHwnd, $GuestHwnd) 'STEP'
    Initialize-V2All -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
    Write-V2Log ("两窗初始化完成：房主 hwnd={0}，从机 hwnd={1}。" -f $HostHwnd, $GuestHwnd) 'OK'
    return $true
}

function Get-V2AutoLoopRecentBattleStatus {
    param([int]$MaxAgeSeconds = 30)
    try {
        $p = Join-Path (Get-V2UiDir) 'battle_result.json'
        if (-not (Test-Path -LiteralPath $p)) { return '' }
        $age = ((Get-Date) - (Get-Item -LiteralPath $p).LastWriteTime).TotalSeconds
        if ($age -lt 0 -or $age -gt $MaxAgeSeconds) { return '' }
        $r = Read-V2Json -Path $p
        if ($null -eq $r) { return '' }
        return [string]$r.status
    } catch {
        return ''
    }
}

function Invoke-V2AutoLoopSettleTimeoutReset {
    param(
        [string]$ChildError,
        [long]$HostHwnd,
        [long]$GuestHwnd,
        [int]$MaxAgeSeconds = 30
    )
    if ([string]$ChildError -notmatch 'battle-round\.ps1|team-battle\.ps1|检测是否开始|上局确认|接续当前战斗') { return $false }
    if ((Get-V2AutoLoopRecentBattleStatus -MaxAgeSeconds $MaxAgeSeconds) -ne 'settle_timeout') { return $false }
    Write-V2Log ("结算等待超过「单次战斗最长时间」：按初始化流程复位两窗（房主 hwnd={0}，从机 hwnd={1}）…" -f $HostHwnd, $GuestHwnd) 'STEP'
    [void](Invoke-V2AutoLoopInitializeBoth -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd)
    return $true
}

function Switch-V2AutoLoopRoles {
    param([long]$HostHwnd, [long]$GuestHwnd, [switch]$SwapCounter)
    $sw = $null
    if ($SwapCounter) { $sw = Switch-V2CounterRoles }
    Save-UiBindings -HostHwnd $GuestHwnd -GuestHwnd $HostHwnd
    return [pscustomobject]@{
        NewHostHwnd = [long]$GuestHwnd
        NewGuestHwnd = [long]$HostHwnd
        CounterSwapped = [bool]$SwapCounter
        Swap = $sw
    }
}
