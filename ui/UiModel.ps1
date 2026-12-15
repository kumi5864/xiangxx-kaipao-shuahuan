# ============================================================
# v2 / ui / UiModel.ps1
# UI 只读模型：只读 out\ui 下的状态文件，不抓图、不 OCR、不访问游戏窗口。
# ============================================================

function Get-UiBindingsPath {
    $uiDir = Join-Path $script:V2OutDir 'ui'
    if (-not (Test-Path -LiteralPath $uiDir)) { New-Item -ItemType Directory -Force -Path $uiDir | Out-Null }
    return (Join-Path $uiDir 'bindings.json')
}

function Read-UiBindings {
    $p = Get-UiBindingsPath
    $b = Read-V2Json -Path $p
    if ($null -eq $b) { $b = [pscustomobject]@{} }
    $hostId = 0; $guestId = 0
    if ($b.PSObject.Properties['host'] -and $null -ne $b.host) { try { $hostId = [long]$b.host } catch { } }
    if ($b.PSObject.Properties['guest'] -and $null -ne $b.guest) { try { $guestId = [long]$b.guest } catch { } }
    return [pscustomobject]@{ Host = $hostId; Guest = $guestId }
}

function Save-UiBindings {
    param([long]$HostHwnd, [long]$GuestHwnd)
    $p = Get-UiBindingsPath
    Write-V2JsonAtomic -Path $p -Data ([pscustomobject]@{ host = $HostHwnd; guest = $GuestHwnd; savedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') })
}

function Get-UiSlotViewData {
    param(
        [string]$Role,
        [long]$Hwnd,
        [bool]$Running = $false,
        [double]$StaleSeconds = 12
    )
    $uiDir = Join-Path $script:V2OutDir 'ui'
    $initRec = $null; $stateRec = $null
    if ($Hwnd -gt 0) {
        $initRec = Read-V2Json -Path (Join-Path $uiDir ('init_' + $Hwnd + '.json'))
        $stateRec = Read-V2Json -Path (Join-Path $uiDir ('state_' + $Hwnd + '.json'))
    }
    $light = 'red'; $lightName = '红'; $reason = '未初始化：尚未对该窗口执行初始化'; $pageText = '未绑定'; $windowText = '未绑定窗口'; $pageCode = ''; $stale = $false
    if ($Hwnd -le 0) {
        $light = 'red'; $lightName = '红'; $reason = '未绑定窗口（未初始化）'; $pageText = '未绑定'; $windowText = '尚未绑定游戏窗口'
    } else {
        $title = ''; $browser = ''; $sizeText = ''
        if ($null -ne $stateRec -and $stateRec.exists) {
            $title = [string]$stateRec.window.title; $browser = [string]$stateRec.window.browser
            $sizeText = ('{0}x{1}' -f $stateRec.window.w, $stateRec.window.h)
            if ($stateRec.page) {
                $pageText = [string]$stateRec.page.label; if (-not $pageText) { $pageText = [string]$stateRec.page.code }
                $pageCode = [string]$stateRec.page.code
            }
        } elseif ($null -ne $initRec) {
            $title = [string]$initRec.title; $browser = [string]$initRec.browser
        }
        if ($title) { $windowText = ("hwnd={0}  {1}  {2}" -f $Hwnd, $browser, $title) }
        else { $windowText = ("hwnd={0}  （等待状态文件…）" -f $Hwnd) }
        if ($null -eq $stateRec) {
            $pageText = '等待状态…'; $stale = $true
        } else {
            if (-not $stateRec.exists) { $pageText = '窗口不可用'; $stale = $true }
            try {
                $t = [datetime]::Parse([string]$stateRec.updatedAt)
                if (((Get-Date) - $t).TotalSeconds -gt $StaleSeconds) { $stale = $true }
            } catch { $stale = $true }
        }
        if ($Running) {
            $light = 'yellow'; $lightName = '黄'; $reason = '运行中：正在执行初始化/建房/校准'
        } elseif ($null -eq $initRec) {
            $light = 'red'; $lightName = '红'; $reason = '未初始化：尚未对该窗口执行初始化'
        } elseif ($null -eq $stateRec -or -not $stateRec.exists) {
            $light = 'yellow'; $lightName = '黄'; $reason = '窗口被改动或不可用：找不到该窗口（或状态文件尚未生成）'
        } elseif (-not $stateRec.sizeOk) {
            $light = 'yellow'; $lightName = '黄'
            $reason = ("窗口被改动：分辨率/位置变了（当前 {0}x{1}，目标 {2}x{3}）；可点「重新校准分辨率」" -f $stateRec.window.w, $stateRec.window.h, $stateRec.target.w, $stateRec.target.h)
        } elseif ($stale) {
            $light = 'yellow'; $lightName = '黄'; $reason = '状态监视超时：窗口可能被改动，或状态监视器未运行'
        } else {
            $light = 'green'; $lightName = '绿'; $reason = '初始化成功，分辨率正常'
        }
        if ($stale -and $pageText -notlike '*过期*' -and $light -ne 'red') { $pageText = $pageText + '（状态较旧）' }
    }
    return [pscustomobject]@{
        Role = $Role; Hwnd = $Hwnd; Light = $light; LightName = $lightName; Reason = $reason
        PageText = $pageText; PageCode = $pageCode; WindowText = $windowText
        HasBinding = ($Hwnd -gt 0); Initialized = ($null -ne $initRec); Stale = $stale
        State = $stateRec; Init = $initRec
    }
}

function Get-UiStepsViewData {
    param($Definitions, $StatusData)
    $stepsObj = $null
    if ($null -ne $StatusData -and $null -ne $StatusData.PSObject.Properties['steps']) { $stepsObj = $StatusData.steps }
    $views = @()
    foreach ($def in @($Definitions)) {
        if ($null -eq $def) { continue }
        $id = [string]$def.id
        if (-not $id) { continue }
        $role = [string]$def.role
        $roleLabel = '房主'
        if ($role -eq 'guest') { $roleLabel = '从机' } elseif ($role -eq 'both') { $roleLabel = '双窗' }
        $status = 'pending'; $statusLabel = '未开始'; $color = 'gray'; $note = ''; $at = ''; $hit = $false
        if ($null -ne $stepsObj -and $null -ne $stepsObj.PSObject.Properties[$id]) {
            $e = $stepsObj.$id
            $hit = $true
            $st = [string]$e.status
            if ($st -in @('pending', 'running', 'done', 'failed')) { $status = $st }
            $note = [string]$e.note
            $at = [string]$e.at
            switch ($status) {
                'running' { $statusLabel = '进行中'; $color = 'yellow' }
                'done' { $statusLabel = '完成'; $color = 'green' }
                'failed' { $statusLabel = '失败'; $color = 'red' }
                default { $statusLabel = '未开始'; $color = 'gray' }
            }
        }
        $displayName = ("{0}  [{1}]" -f [string]$def.name, $roleLabel)
        $tipHead = if ($hit) { $statusLabel } else { '未开始' }
        $tipLines = @(("步骤：{0}" -f [string]$def.name), ("角色：{0}" -f $roleLabel), ("状态：{0}" -f $tipHead))
        if ($note) { $tipLines += ("备注：{0}" -f $note) }
        if ($at) { $tipLines += ("更新：{0}" -f $at) }
        if (-not $hit) { $tipLines += '还没有收到该步骤的上报。' }
        $views += [pscustomobject]@{
            Id = $id; Name = [string]$def.name; Role = $role; RoleLabel = $roleLabel
            DisplayName = $displayName
            Status = $status; StatusLabel = $statusLabel; Color = $color
            Note = $note; At = $at; Hit = $hit
            Tooltip = ($tipLines -join "`r`n")
        }
    }
    return @($views)
}

function Get-UiCounterViewData {
    try {
        $s = Get-V2CounterState
        $cap = Get-V2CounterCapacity -State $s
    } catch {
        return [pscustomobject]@{
            Initialized = $false
            Text = "计数器读取失败`r`n查看日志"
            Tooltip = ("计数器读取失败: {0}" -f $_.Exception.Message)
            State = $null; Capacity = $null
        }
    }
    if (-not $s.initialized) {
        return [pscustomobject]@{
            Initialized = $false
            Text = "计数器未设置`r`n点「计数器」输入资源与消耗"
            Tooltip = '计数器尚未设置。点「计数器」输入房主票/房主体力/从机票/从机体力以及每局消耗。'
            State = $s; Capacity = $cap
        }
    }
    $line1 = ("主剩余票 {0} 体力 {1} 主可打{2}次" -f $s.hostTickets, $s.hostStamina, $cap.HostRoleGames)
    $line2 = ("从剩余票 {0} 体力 {1} 从可打{2}次      合计可打{3} 次" -f $s.guestTickets, $s.guestStamina, $cap.GuestRoleGames, $cap.RemainingGames)
    $tip = @(
        ("已成功开打：{0} 局；换主从：{1} 次" -f $s.gamesStarted, $s.swaps),
        ("剩余：房主票 {0}，房主体力 {1}；从机票 {2}，从机体力 {3}" -f $s.hostTickets, $s.hostStamina, $s.guestTickets, $s.guestStamina),
        ("每局消耗：房主票 {0}；每人消耗体力 {1}" -f $s.ticketCost, $s.staminaCost),
        ("当前房主可打：{0} 局；主+从预计：{1} 局（各自票和各自体力）" -f $cap.CurrentRoleGames, $cap.RemainingGames),
        ("票池：房主号 {0} 局 + 从机号 {1} 局；各自体力可打：{2}/{3} 局" -f $cap.HostTicketGames, $cap.GuestTicketGames, $cap.HostStaminaGames, $cap.GuestStaminaGames)
    )
    if ($s.lastDecision) { $tip += ("最近自动判断：{0}（{1}） {2}" -f $s.lastDecision, $s.lastDecisionReason, $s.lastDecisionAt) }
    return [pscustomobject]@{
        Initialized = $true
        Text = ($line1 + "`r`n" + $line2)
        Tooltip = ($tip -join "`r`n")
        State = $s; Capacity = $cap
    }
}

function Get-UiLoopProgressViewData {
    param(
        [bool]$AllowSwap = $true,
        [bool]$WorkerRunning = $false,
        [string]$WorkerKind = '',
        [int]$IdleLimit = -1
    )
    $state = $null; $initialized = $false
    try { $state = Get-V2CounterState; $initialized = [bool]$state.initialized } catch { }
    $projected = 0
    if ($initialized) { try { $projected = [int](Get-V2AutoLoopLimit -State $state -AllowSwap $AllowSwap) } catch { $projected = 0 } }
    $ctx = $null
    try { $ctx = Read-V2AutoLoopProgress } catch { $ctx = $null }
    $idleShown = $projected
    if ($IdleLimit -ge 0) { $idleShown = $IdleLimit }

    if ($WorkerRunning -and $WorkerKind -eq 'autoloop' -and $null -eq $ctx) {
        if ($initialized) {
            return [pscustomobject]@{
                Text = ("循环进度：当前 0 / 上限 {0} 局`r`n状态：正在读取当前两窗状态…" -f $idleShown)
                Tooltip = ("自动循环已启动，正在读取两窗状态并计算本次循环起点。当前输入上限={0} 局；按当前允许主从切换={1} 设置预估 {2} 局。" -f $idleShown, $(if ($AllowSwap) { '已勾选' } else { '未勾选' }), $projected)
                Current = 0; Limit = $idleShown; Status = 'starting'; IsRunning = $true
            }
        }
        return [pscustomobject]@{ Text = '循环进度：正在启动…'; Tooltip = '自动循环已启动，正在读取窗口状态和计数器。'; Current = 0; Limit = 0; Status = 'starting'; IsRunning = $true }
    }

    if ($null -ne $ctx -and $ctx.PSObject.Properties['startGames'] -and $ctx.PSObject.Properties['limit']) {
        $limitCtx = [int]$ctx.limit
        $current = 0
        if ($initialized) { $current = Get-V2AutoLoopProgressCount -State $state -StartGames ([int]$ctx.startGames) }
        $status = [string]$ctx.status
        $ctxAlive = $false
        if ($status -eq 'running') {
            if ($WorkerRunning -and $WorkerKind -eq 'autoloop') { $ctxAlive = $true }
            elseif ($ctx.PSObject.Properties['pid'] -and [int]$ctx.pid -gt 0) {
                try { $ctxAlive = ($null -ne (Get-Process -Id ([int]$ctx.pid) -ErrorAction SilentlyContinue)) } catch { $ctxAlive = $false }
            }
        }
        $short = switch ($status) {
            'running' { if ($ctxAlive) { '运行中' } else { '未运行（进程已结束）' } }
            'limit_reached' { '已达到循环上限' }
            'swap_disabled' { '房主票不足且未启用主从切换' }
            'resources' { '资源不足' }
            'failed' { '失败' }
            'interrupted' { '已中断' }
            default { $status }
        }
        $tip = @(
            ("开始方式：{0}（{1}）" -f [string]$ctx.startStage, [string]$ctx.startStageLabel),
            ("本次循环上限：{0} 局；当前（本次循环成功进战斗）：{1} 局；累计已开打：{2} 局" -f $limitCtx, $current, $(if ($initialized) { [int]$state.gamesStarted } else { 0 })),
            ("允许主从切换：{0}" -f $(if ([bool]$ctx.allowSwap) { '已勾选' } else { '未勾选' })),
            ("状态：{0}；原因：{1}" -f $short, [string]$ctx.reason),
            ("当前勾选设置下的新循环上限预览：{0} 局" -f $projected)
        )
        return [pscustomobject]@{
            Text = ("循环进度：当前 {0} / 上限 {1} 局`r`n状态：{2}" -f $current, $limitCtx, $short)
            Tooltip = ($tip -join "`r`n")
            Current = $current; Limit = $limitCtx; Status = $status; IsRunning = $ctxAlive
            Context = $ctx
        }
    }

    if ($initialized) {
        return [pscustomobject]@{
            Text = ("循环进度：当前 0 / 上限 {0} 局`r`n状态：未运行" -f $idleShown)
            Tooltip = ("循环尚未开始。当前输入上限={0} 局；按当前计数器+允许主从切换={1} 设置预估 {2} 局；启动后每次成功进战斗当前计数 +1。" -f $idleShown, $(if ($AllowSwap) { '已勾选' } else { '未勾选' }), $projected)
            Current = 0; Limit = $idleShown; Status = 'idle'; IsRunning = $false
        }
    }
    return [pscustomobject]@{
        Text = ("循环进度：当前 0 / 上限 {0} 局`r`n状态：未运行" -f $idleShown)
        Tooltip = '计数器尚未设置；在「计数器」面板设置票/体力/每局消耗后，循环上限才有意义。'
        Current = 0; Limit = $idleShown; Status = 'idle'; IsRunning = $false
    }
}
