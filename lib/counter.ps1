# ============================================================
# v2 / counter.ps1
# 独立计数器（不绑定游戏窗口，关键函数可单独调用/测试）：
#   资源：hostTickets / hostStamina / guestTickets / guestStamina
#   每局消耗：ticketCost（房主票）/ staminaCost（两个号各消耗）
#   持久化：out\ui\counter.json
#   每次成功进入战斗（battle-round 调用 Register-V2CounterBattleStarted）：
#     gamesStarted +1；够扣的资源分别按每局消耗扣减，不够扣的不扣、不变负数。
#   每次结算后：Get-V2CounterDecision 返回 continue / swap / stop_stamina / stop_no_tickets。
#   换主从：Switch-V2CounterRoles 交换两个号的主体/从机资源，记录 swaps。
# 说明：每局体力消耗共用一个参数；票消耗只由当前房主号出。
# ============================================================
$script:V2CounterMutexName = 'V2CounterStateFileMutex'

function Get-V2CounterStatePath {
    return (Join-Path (Get-V2UiDir) 'counter.json')
}

function New-V2CounterStateObject {
    param([bool]$Initialized = $false)
    return [pscustomobject]@{
        hostTickets = 0; hostStamina = 0; guestTickets = 0; guestStamina = 0
        ticketCost = 1; staminaCost = 10
        gamesStarted = 0; swaps = 0
        lastDecision = ''; lastDecisionReason = ''; lastDecisionAt = ''; lastBattleAt = ''
        updatedAt = ''
        initialized = $Initialized
    }
}

function Get-V2CounterIntField {
    param($Data, [string]$Name, [int]$Default = 0)
    if ($null -eq $Data) { return $Default }
    $prop = $Data.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $Default }
    try { return [int]$prop.Value } catch { return $Default }
}

function Get-V2CounterStringField {
    param($Data, [string]$Name, [string]$Default = '')
    if ($null -eq $Data) { return $Default }
    $prop = $Data.PSObject.Properties[$Name]
    if ($null -eq $prop -or $null -eq $prop.Value) { return $Default }
    return [string]$prop.Value
}

function ConvertTo-V2CounterStateObject {
    param($Data, [bool]$Initialized = $false)
    $s = New-V2CounterStateObject -Initialized $Initialized
    if ($null -ne $Data) {
        foreach ($name in @('hostTickets', 'hostStamina', 'guestTickets', 'guestStamina', 'gamesStarted', 'swaps')) {
            $v = Get-V2CounterIntField -Data $Data -Name $name -Default 0
            if ($v -lt 0) { $v = 0 }
            $s.$name = $v
        }
        foreach ($name in @('ticketCost', 'staminaCost')) {
            $v = Get-V2CounterIntField -Data $Data -Name $name -Default 1
            if ($v -lt 1) { $v = 1 }
            $s.$name = $v
        }
        $s.lastDecision = Get-V2CounterStringField -Data $Data -Name 'lastDecision' -Default ''
        $s.lastDecisionReason = Get-V2CounterStringField -Data $Data -Name 'lastDecisionReason' -Default ''
        $s.lastDecisionAt = Get-V2CounterStringField -Data $Data -Name 'lastDecisionAt' -Default ''
        $s.lastBattleAt = Get-V2CounterStringField -Data $Data -Name 'lastBattleAt' -Default ''
        $s.updatedAt = Get-V2CounterStringField -Data $Data -Name 'updatedAt' -Default ''
    }
    $s.initialized = $Initialized
    return $s
}

function Read-V2CounterStateRaw {
    $p = Get-V2CounterStatePath
    if (-not (Test-Path -LiteralPath $p)) {
        return (New-V2CounterStateObject -Initialized $false)
    }
    try {
        $data = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        return (ConvertTo-V2CounterStateObject -Data $data -Initialized $true)
    } catch {
        Write-V2Log ("计数器状态文件读取失败，按未设置处理: {0}" -f $_.Exception.Message) 'WARN'
        return (New-V2CounterStateObject -Initialized $false)
    }
}

function Write-V2CounterStateRaw {
    param($State)
    $State.initialized = $true
    $State.updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    Write-V2JsonAtomic -Path (Get-V2CounterStatePath) -Data $State
}

function Lock-V2CounterState {
    $mutex = $null
    try {
        $mutex = New-Object System.Threading.Mutex($false, $script:V2CounterMutexName)
        $got = $false
        try { $got = $mutex.WaitOne(5000) }
        catch [System.Threading.AbandonedMutexException] { $got = $true }
        if (-not $got) {
            try { $mutex.Dispose() } catch { }
            throw '计数器状态文件正被另一个进程占用，稍后重试。'
        }
        return $mutex
    } catch {
        if ($null -ne $mutex) { try { $mutex.Dispose() } catch { } }
        throw
    }
}

function Unlock-V2CounterState {
    param($Mutex)
    if ($null -eq $Mutex) { return }
    try { $Mutex.ReleaseMutex() } catch { }
    try { $Mutex.Dispose() } catch { }
}

function Get-V2CounterState {
    return (Read-V2CounterStateRaw)
}

function Set-V2CounterValues {
    param(
        [int]$HostTickets = -1,
        [int]$HostStamina = -1,
        [int]$GuestTickets = -1,
        [int]$GuestStamina = -1,
        [int]$TicketCost = -1,
        [int]$StaminaCost = -1,
        [switch]$ResetGames
    )
    $lock = Lock-V2CounterState
    try {
        $s = Read-V2CounterStateRaw
        if ($HostTickets -ne -1) {
            if ($HostTickets -lt 0) { throw '房主票不能为负数。' }
            $s.hostTickets = [int]$HostTickets
        }
        if ($HostStamina -ne -1) {
            if ($HostStamina -lt 0) { throw '房主体力不能为负数。' }
            $s.hostStamina = [int]$HostStamina
        }
        if ($GuestTickets -ne -1) {
            if ($GuestTickets -lt 0) { throw '从机票不能为负数。' }
            $s.guestTickets = [int]$GuestTickets
        }
        if ($GuestStamina -ne -1) {
            if ($GuestStamina -lt 0) { throw '从机体力不能为负数。' }
            $s.guestStamina = [int]$GuestStamina
        }
        if ($TicketCost -ne -1) {
            if ($TicketCost -lt 1) { throw '每局房主票消耗必须至少为 1。' }
            $s.ticketCost = [int]$TicketCost
        }
        if ($StaminaCost -ne -1) {
            if ($StaminaCost -lt 1) { throw '每局每人消耗体力必须至少为 1。' }
            $s.staminaCost = [int]$StaminaCost
        }
        if ($ResetGames) { $s.gamesStarted = 0 }
        $s.lastDecision = ''
        $s.lastDecisionReason = ''
        $s.lastDecisionAt = ''
        $s.initialized = $true
        Write-V2CounterStateRaw -State $s
        return $s
    } finally { Unlock-V2CounterState -Mutex $lock }
}

function Get-V2CounterCapacity {
    param($State = $null)
    if ($null -eq $State) { $State = Get-V2CounterState }
    $s = ConvertTo-V2CounterStateObject -Data $State -Initialized ([bool]$State.initialized)
    $ticketCost = [int]$s.ticketCost
    $staminaCost = [int]$s.staminaCost
    $hostTicketGames = [int][Math]::Floor($s.hostTickets / [double]$ticketCost)
    $guestTicketGames = [int][Math]::Floor($s.guestTickets / [double]$ticketCost)
    $hostStaminaGames = [int][Math]::Floor($s.hostStamina / [double]$staminaCost)
    $guestStaminaGames = [int][Math]::Floor($s.guestStamina / [double]$staminaCost)
    $staminaLimited = [Math]::Min($hostStaminaGames, $guestStaminaGames)
    # 循环上限语义（用户口径）：房主按自己的票+自己的体力；换主从后从机按自己的票+自己的体力；
    # 勾选主从切换时把两段相加（"主多少 + 从多少"）。实际开打仍会按每局两个号都消耗体力做停止判断，
    # 所以这里是预估上限，不是保证值；手动上限也允许超过该预估。
    $hostRoleGames = [Math]::Min($hostTicketGames, $hostStaminaGames)
    $guestRoleGames = [Math]::Min($guestTicketGames, $guestStaminaGames)
    $currentRoleGames = $hostRoleGames
    $remainingGames = $hostRoleGames + $guestRoleGames
    return [pscustomobject]@{
        HostTicketGames = $hostTicketGames
        GuestTicketGames = $guestTicketGames
        TicketGamesCombined = $hostTicketGames + $guestTicketGames
        HostStaminaGames = $hostStaminaGames
        GuestStaminaGames = $guestStaminaGames
        StaminaLimitedGames = [int]$staminaLimited
        HostRoleGames = [int]$hostRoleGames
        GuestRoleGames = [int]$guestRoleGames
        CurrentRoleGames = [int]$currentRoleGames
        RemainingGames = [int]$remainingGames
        State = $s
    }
}

function Get-V2CounterDecision {
    param($State = $null)
    if ($null -eq $State) { $State = Get-V2CounterState }
    $s = ConvertTo-V2CounterStateObject -Data $State -Initialized ([bool]$State.initialized)
    $capacity = Get-V2CounterCapacity -State $s
    $hostStaminaEnough = ($s.hostStamina -ge $s.staminaCost)
    $guestStaminaEnough = ($s.guestStamina -ge $s.staminaCost)
    $hostTicketsEnough = ($s.hostTickets -ge $s.ticketCost)
    $guestTicketsEnough = ($s.guestTickets -ge $s.ticketCost)
    $decision = 'continue'; $reason = ''
    $shouldContinue = $false; $shouldSwap = $false; $shouldStop = $false
    if (-not $s.initialized) {
        $decision = 'not_initialized'
        $reason = '计数器尚未设置：请先输入票、体力和每局消耗。'
        $shouldStop = $true
    } elseif (-not ($hostStaminaEnough -and $guestStaminaEnough)) {
        $decision = 'stop_stamina'
        $reason = '体力不足：至少有一个号不够下一局。'
        $shouldStop = $true
    } elseif (-not $hostTicketsEnough -and -not $guestTicketsEnough) {
        $decision = 'stop_no_tickets'
        $reason = '两个号都不够下一局的票。'
        $shouldStop = $true
    } elseif (-not $hostTicketsEnough -and $guestTicketsEnough) {
        $decision = 'swap'
        $reason = '房主票不够，从机还有票：交换主从。'
        $shouldSwap = $true
    } else {
        $decision = 'continue'
        $reason = '房主票和两个号体力都够下一局。'
        $shouldContinue = $true
    }
    return [pscustomobject]@{
        Decision = $decision
        ShouldContinue = $shouldContinue
        ShouldSwap = $shouldSwap
        ShouldStop = $shouldStop
        Reason = $reason
        HostStaminaEnough = $hostStaminaEnough
        GuestStaminaEnough = $guestStaminaEnough
        HostTicketsEnough = $hostTicketsEnough
        GuestTicketsEnough = $guestTicketsEnough
        Capacity = $capacity
        State = $s
        CheckedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
}

function Register-V2CounterBattleStarted {
    $lock = Lock-V2CounterState
    try {
        $s = Read-V2CounterStateRaw
        if (-not $s.initialized) {
            return [pscustomobject]@{
                Enabled = $false; Counted = $false; GamesStarted = 0
                Before = $null; After = $null; Shortfall = @(); Reason = '计数器未设置'
            }
        }
        $before = [pscustomobject]@{
            hostTickets = $s.hostTickets; hostStamina = $s.hostStamina
            guestTickets = $s.guestTickets; guestStamina = $s.guestStamina
        }
        $shortfall = @()
        $s.gamesStarted = [int]$s.gamesStarted + 1
        $s.lastBattleAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        if ($s.hostTickets -ge $s.ticketCost) {
            $s.hostTickets = [int]$s.hostTickets - [int]$s.ticketCost
        } else {
            $shortfall += [pscustomobject]@{ Resource = 'hostTickets'; Need = $s.ticketCost; Have = $s.hostTickets }
        }
        if ($s.hostStamina -ge $s.staminaCost) {
            $s.hostStamina = [int]$s.hostStamina - [int]$s.staminaCost
        } else {
            $shortfall += [pscustomobject]@{ Resource = 'hostStamina'; Need = $s.staminaCost; Have = $s.hostStamina }
        }
        if ($s.guestStamina -ge $s.staminaCost) {
            $s.guestStamina = [int]$s.guestStamina - [int]$s.staminaCost
        } else {
            $shortfall += [pscustomobject]@{ Resource = 'guestStamina'; Need = $s.staminaCost; Have = $s.guestStamina }
        }
        Write-V2CounterStateRaw -State $s
        $after = [pscustomobject]@{
            hostTickets = $s.hostTickets; hostStamina = $s.hostStamina
            guestTickets = $s.guestTickets; guestStamina = $s.guestStamina
        }
        return [pscustomobject]@{
            Enabled = $true; Counted = $true; GamesStarted = [int]$s.gamesStarted
            Before = $before; After = $after; Shortfall = @($shortfall); Reason = ''
        }
    } finally { Unlock-V2CounterState -Mutex $lock }
}

function Switch-V2CounterRoles {
    $lock = Lock-V2CounterState
    try {
        $s = Read-V2CounterStateRaw
        if (-not $s.initialized) { throw '计数器尚未设置，不能交换主从。' }
        $before = [pscustomobject]@{
            hostTickets = $s.hostTickets; hostStamina = $s.hostStamina
            guestTickets = $s.guestTickets; guestStamina = $s.guestStamina
        }
        $oldHostTickets = $s.hostTickets; $oldHostStamina = $s.hostStamina
        $s.hostTickets = $s.guestTickets; $s.hostStamina = $s.guestStamina
        $s.guestTickets = $oldHostTickets; $s.guestStamina = $oldHostStamina
        $s.swaps = [int]$s.swaps + 1
        Write-V2CounterStateRaw -State $s
        $after = [pscustomobject]@{
            hostTickets = $s.hostTickets; hostStamina = $s.hostStamina
            guestTickets = $s.guestTickets; guestStamina = $s.guestStamina
        }
        return [pscustomobject]@{
            Swapped = $true; Swaps = [int]$s.swaps
            Before = $before; After = $after
        }
    } finally { Unlock-V2CounterState -Mutex $lock }
}

function Set-V2CounterLastDecision {
    param([string]$Decision, [string]$Reason = '')
    $lock = Lock-V2CounterState
    try {
        $s = Read-V2CounterStateRaw
        if (-not $s.initialized) { return $false }
        $s.lastDecision = [string]$Decision
        $s.lastDecisionReason = [string]$Reason
        $s.lastDecisionAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        Write-V2CounterStateRaw -State $s
        return $true
    } finally { Unlock-V2CounterState -Mutex $lock }
}
