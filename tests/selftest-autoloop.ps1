#requires -Version 5.1
# 自动循环共享逻辑自测：设置持久化、换主从（绑定+计数器）、初始化调用、上限/进度、开始点判定、允许/不允许主从切换、停止门。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path $env:TEMP ('v2-autoloop-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'out\ui') | Out-Null
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\counter.ps1')
. (Join-Path $v2 'lib\autoloop.ps1')
. (Join-Path $v2 'ui\UiModel.ps1')
$script:V2OutDir = Join-Path $tmp 'out'
$script:pass = 0; $script:fail = 0
function Assert-Auto {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function New-TestState {
    param([int]$HostTickets, [int]$HostStamina, [int]$GuestTickets, [int]$GuestStamina, [int]$TicketCost = 1, [int]$StaminaCost = 10, [int]$GamesStarted = 0)
    $s = New-V2CounterStateObject -Initialized $true
    $s.hostTickets = $HostTickets; $s.hostStamina = $HostStamina
    $s.guestTickets = $GuestTickets; $s.guestStamina = $GuestStamina
    $s.ticketCost = $TicketCost; $s.staminaCost = $StaminaCost
    $s.gamesStarted = $GamesStarted
    return $s
}
function New-PageState {
    param([string]$Code, [string]$Dialog = '')
    return [pscustomobject]@{ code = $Code; dialog = $Dialog; label = $Code }
}
try {
    Write-Host ''
    Write-Host '=== 设置持久化 ===' -ForegroundColor Cyan
    $s = Get-V2AutoLoopSettings
    Assert-Auto '无设置文件时：默认允许主从切换、测试折叠区收起、单次战斗最长 20 分钟' ($s.AllowSwap -and -not $s.ShowTest -and [int]$s.BattleMaxMinutes -eq 20)
    $null = Set-V2AutoLoopSettings -AllowSwap $false
    $s = Get-V2AutoLoopSettings
    Assert-Auto '保存 allowSwap=False 后再读回' (-not $s.AllowSwap)
    $null = Set-V2AutoLoopSettings -ShowTest $false
    $s = Get-V2AutoLoopSettings
    Assert-Auto '保存 showTest=False 且不覆盖 allowSwap' ((-not $s.AllowSwap) -and (-not $s.ShowTest))
    $null = Set-V2AutoLoopSettings -AllowSwap $true -ShowTest $true
    $s = Get-V2AutoLoopSettings
    Assert-Auto '两个开关一起恢复为 True' ($s.AllowSwap -and $s.ShowTest)
    $null = Set-V2AutoLoopSettings -BattleMaxMinutes 25
    $s = Get-V2AutoLoopSettings
    Assert-Auto '保存单次战斗最长时间=25 分钟后读回，且不覆盖 allowSwap/showTest' ([int]$s.BattleMaxMinutes -eq 25 -and $s.AllowSwap -and $s.ShowTest)

    Write-Host ''
    Write-Host '=== 上限 / 进度 ===' -ForegroundColor Cyan
    $st = New-TestState 5 100 3 80
    Assert-Auto '允许切换：上限=两号票池+体力中的可打局数（8）' ((Get-V2AutoLoopLimit -State $st -AllowSwap $true) -eq 8)
    Assert-Auto '不允许切换：上限=当前房主可打局数（5）' ((Get-V2AutoLoopLimit -State $st -AllowSwap $false) -eq 5)
    $stNoHost = New-TestState 0 100 3 80
    Assert-Auto '房主无票、从机有票：允许切换上限=3；不允许=0' (((Get-V2AutoLoopLimit -State $stNoHost -AllowSwap $true) -eq 3) -and ((Get-V2AutoLoopLimit -State $stNoHost -AllowSwap $false) -eq 0))
    $stSplit = New-TestState 6 80 4 70
    Assert-Auto '主+从上限按各自票/各自体力相加（6/80 + 4/70 -> 6+4=10；不勾=6）' (((Get-V2AutoLoopLimit -State $stSplit -AllowSwap $true) -eq 10) -and ((Get-V2AutoLoopLimit -State $stSplit -AllowSwap $false) -eq 6))
    $stProgress = New-TestState 5 100 3 80 -GamesStarted 10
    Assert-Auto '当前进度 = gamesStarted - startGames' ((Get-V2AutoLoopProgressCount -State $stProgress -StartGames 7) -eq 3)
    Assert-Auto '当前进度不会为负' ((Get-V2AutoLoopProgressCount -State $stProgress -StartGames 99) -eq 0)
    $ctx = New-V2AutoLoopProgressContext -HostHwnd 111 -GuestHwnd 222 -AllowSwap $false -StartGames 10 -Limit 4 -StartStage 'copy_code' -StartStageLabel '房间→复制' -Status 'running' -Reason 'test'
    Write-V2AutoLoopProgress -Context $ctx | Out-Null
    $ctx2 = Read-V2AutoLoopProgress
    Assert-Auto '进度上下文可写可读（pid/上限/状态）' ([int]$ctx2.pid -eq $PID -and [int]$ctx2.limit -eq 4 -and $ctx2.running)
    $null = Set-V2AutoLoopProgressStopped -Status 'interrupted' -Reason '用户中断' -Current 2 -Limit 4
    $ctx3 = Read-V2AutoLoopProgress
    Assert-Auto '停止后上下文 running=False、状态/原因/当前写入' ((-not $ctx3.running) -and $ctx3.status -eq 'interrupted' -and $ctx3.reason -eq '用户中断' -and [int]$ctx3.current -eq 2)

    Write-Host ''
    Write-Host '=== 允许/不允许主从切换与停止门 ===' -ForegroundColor Cyan
    $stSwap = New-TestState 0 100 5 100 1 10
    $decSwap = Get-V2CounterDecision -State $stSwap
    $gAllow = Get-V2AutoLoopGate -Decision $decSwap -AllowSwap $true -Current 0 -Limit 5
    $gDeny = Get-V2AutoLoopGate -Decision $decSwap -AllowSwap $false -Current 0 -Limit 0
    Assert-Auto '勾选允许时，swap 决策不被停止门拦住' (-not $gAllow.Stop)
    Assert-Auto '未勾选时，停止门返回 swap_disabled' ($gDeny.Stop -and $gDeny.Status -eq 'swap_disabled')
    Assert-Auto '未勾选原因明确写“房主票不足且未启用主从切换”' ($gDeny.Reason -like '*房主票不足且未启用主从切换*') ("actual=$($gDeny.Reason)")
    $stLimit = New-TestState 5 100 0 100 1 10
    $decLimit = Get-V2CounterDecision -State $stLimit
    $gLimit = Get-V2AutoLoopGate -Decision $decLimit -AllowSwap $true -Current 5 -Limit 5
    Assert-Auto '当前=上限 → 停止门返回 limit_reached' ($gLimit.Stop -and $gLimit.Status -eq 'limit_reached')
    Assert-Auto '达到上限原因写明本次循环上限/成功进战斗数' ($gLimit.Reason -like '*达到循环上限*5*5*') ("actual=$($gLimit.Reason)")
    $stZero = New-TestState 0 100 0 100 1 10
    $decZero = Get-V2CounterDecision -State $stZero
    $gZero = Get-V2AutoLoopGate -Decision $decZero -AllowSwap $true -Current 0 -Limit 0
    Assert-Auto '上限 0 / 当前 0 时返回资源原因，不盖掉“没票”' ($gZero.Stop -and $gZero.Status -eq 'resources' -and $gZero.Reason -like '*票*') ("actual=$($gZero.Status)/$($gZero.Reason)")
    $gCont = Get-V2AutoLoopGate -Decision (Get-V2CounterDecision -State (New-TestState 5 100 0 100 1 10)) -AllowSwap $true -Current 1 -Limit 5
    Assert-Auto '未到上限且房主有票 → 不停止' (-not $gCont.Stop)
    $gManualZero = Get-V2AutoLoopGate -Decision (Get-V2CounterDecision -State (New-TestState 5 100 0 100 1 10)) -AllowSwap $true -Current 0 -Limit 0 -ManualLimit
    Assert-Auto '手动上限 0 → 直接按达到上限停止（与按计数器自动 0 的资源原因区分）' ($gManualZero.Stop -and $gManualZero.Status -eq 'limit_reached')

    Write-Host ''
    Write-Host '=== 开始点判定（两窗状态） ===' -ForegroundColor Cyan
    function Test-Plan([string]$Name, [string]$HostCode, [string]$GuestCode, [string]$Expect, [string]$HostDialog = '', [string]$GuestDialog = '', [string]$Occ = '') {
        $p = Get-V2AutoStartPlan -HostState (New-PageState $HostCode $HostDialog) -GuestState (New-PageState $GuestCode $GuestDialog) -HostRoomOccupancy $Occ
        Assert-Auto $Name ($p.Plan -eq $Expect) ("actual=$($p.Plan) reason=$($p.Reason)")
        return $p
    }
    $p = Test-Plan '主页+主页 → 建房' 'home' 'home' 'create_room'
    Assert-Auto '建房动作步骤=create→copy→join→battle' ((@($p.Actions) -join ',') -eq 'create_room,copy_code,join_room,battle_round')
    $p = Test-Plan '基地+主页 → 建房' 'base' 'home' 'create_room'
    $p = Test-Plan '房主在房间、从机在主页 → 复制邀请码' 'room' 'home' 'copy_code'
    Assert-Auto '复制邀请码动作步骤=copy→join→battle' ((@($p.Actions) -join ',') -eq 'copy_code,join_room,battle_round')
    $p = Test-Plan '两窗房间且人数 multi → 已双人，直接检测' 'room' 'room' 'battle_round' -Occ 'multi'
    Assert-Auto '已双人动作步骤=battle_round' ((@($p.Actions) -join ',') -eq 'battle_round')
    Test-Plan '两窗房间但人数 single → 仍走复制/进房' 'room' 'room' 'copy_code' -Occ 'single' | Out-Null
    $p = Test-Plan '两窗战斗 → 接续战斗' 'battle' 'battle' 'resume'
    Assert-Auto '两窗战斗 ResumeMode=battle' ($p.ResumeMode -eq 'battle')
    $p = Test-Plan '战斗+战斗加载 → 接续战斗' 'battle' 'battleLoading' 'resume'
    $p = Test-Plan '两窗结算 → 接续结算' 'settle' 'settle' 'resume'
    Assert-Auto '两窗结算 ResumeMode=settle' ($p.ResumeMode -eq 'settle')
    $p = Test-Plan '结算+战斗 → 接续战斗' 'settle' 'battle' 'resume'
    Assert-Auto '结算+战斗 ResumeMode=battle' ($p.ResumeMode -eq 'battle')
    Test-Plan '只有一个窗口在战斗 → 不强行接续' 'battle' 'home' 'unsupported' | Out-Null
    Test-Plan '房主在主页、从机在房间 → 不猜，报错' 'home' 'room' 'unsupported' | Out-Null
    Test-Plan '房主在房间、从机在战斗 → 不猜，报错' 'room' 'battle' 'unsupported' | Out-Null
    Test-Plan '房主被聊天挡住 → unsupported' 'dialog' 'home' 'unsupported' -HostDialog 'chat' | Out-Null
    Test-Plan '上局邀请弹窗 → 走正常循环/上局确认' 'dialog' 'room' 'team_flow' -HostDialog 'teamInviteHost' | Out-Null
    Test-Plan '从机收到上局邀请 → 走正常循环/上局确认' 'home' 'dialog' 'team_flow' -GuestDialog 'teamInviteGuest' | Out-Null

    Write-Host ''
    Write-Host '=== 换主从：绑定 + 计数器 + 初始化 ===' -ForegroundColor Cyan
    $null = Set-V2CounterValues -HostTickets 3 -HostStamina 50 -GuestTickets 7 -GuestStamina 60 -TicketCost 1 -StaminaCost 10 -ResetGames
    $sw = Switch-V2AutoLoopRoles -HostHwnd 111 -GuestHwnd 222 -SwapCounter
    $stAfterSwap = Get-V2CounterState
    $b = Read-UiBindings
    Assert-Auto '换主从后新角色 hwnd 互换（房主=222，从机=111）' ([long]$sw.NewHostHwnd -eq 222 -and [long]$sw.NewGuestHwnd -eq 111) ("newHost=$($sw.NewHostHwnd); newGuest=$($sw.NewGuestHwnd)")
    Assert-Auto '换主从后 bindings.json 同步交换' ([long]$b.Host -eq 222 -and [long]$b.Guest -eq 111) ("host=$($b.Host); guest=$($b.Guest)")
    Assert-Auto '换主从后计数器票/体力交换，CounterSwapped=True' ([bool]$sw.CounterSwapped -and [int]$stAfterSwap.hostTickets -eq 7 -and [int]$stAfterSwap.hostStamina -eq 60 -and [int]$stAfterSwap.guestTickets -eq 3 -and [int]$stAfterSwap.guestStamina -eq 50) ("host=$($stAfterSwap.hostTickets)/$($stAfterSwap.hostStamina); guest=$($stAfterSwap.guestTickets)/$($stAfterSwap.guestStamina); swapped=$($sw.CounterSwapped)")
    $script:InitCalls = @()
    function Initialize-V2All {
        param([long]$HostHwnd, [long]$GuestHwnd)
        $script:InitCalls += [pscustomobject]@{ Host = [long]$HostHwnd; Guest = [long]$GuestHwnd }
    }
    $initOk = Invoke-V2AutoLoopInitializeBoth -HostHwnd 222 -GuestHwnd 111
    Assert-Auto '换主从后调用初始化流程（不是裸 F5），初始化使用新角色' ([bool]$initOk -and @($script:InitCalls).Count -eq 1 -and [long]$script:InitCalls[0].Host -eq 222 -and [long]$script:InitCalls[0].Guest -eq 111) ("initOk=$initOk; calls=" + (@($script:InitCalls) | ConvertTo-Json -Compress))

    Write-Host ''
    Write-Host '=== 结算超时：双窗初始化并重建 ===' -ForegroundColor Cyan
    $br = Join-Path (Get-V2UiDir) 'battle_result.json'
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($br, (@{ status = 'settle_timeout'; success = $false } | ConvertTo-Json), $utf8)
    $script:InitCalls = @()
    $timeoutReset = Invoke-V2AutoLoopSettleTimeoutReset -ChildError '检测是否开始失败（battle-round.ps1 退出码 1）' -HostHwnd 222 -GuestHwnd 111
    Assert-Auto 'battle 返回 settle_timeout → 调初始化，传入房主+从机两个 hwnd' ([bool]$timeoutReset -and @($script:InitCalls).Count -eq 1 -and [long]$script:InitCalls[0].Host -eq 222 -and [long]$script:InitCalls[0].Guest -eq 111) ("reset=$timeoutReset; calls=" + (@($script:InitCalls) | ConvertTo-Json -Compress))
    [IO.File]::SetLastWriteTime($br, (Get-Date).AddMinutes(-5))
    $script:InitCalls = @()
    $timeoutStale = Invoke-V2AutoLoopSettleTimeoutReset -ChildError '接续当前战斗/结算失败（battle-round.ps1 退出码 1）' -HostHwnd 222 -GuestHwnd 111
    Assert-Auto '过期的 battle_result 不会再触发初始化' ((-not $timeoutStale) -and @($script:InitCalls).Count -eq 0)
    [IO.File]::WriteAllText($br, (@{ status = 'settle_timeout'; success = $false } | ConvertTo-Json), $utf8)
    $script:InitCalls = @()
    $timeoutOther = Invoke-V2AutoLoopSettleTimeoutReset -ChildError '初始化失败（init.ps1 退出码 1）' -HostHwnd 222 -GuestHwnd 111
    Assert-Auto '不是 battle 子流程失败时，不因残留 settle_timeout 误初始化' ((-not $timeoutOther) -and @($script:InitCalls).Count -eq 0)
    [IO.File]::WriteAllText($br, (@{ status = 'failed'; success = $false } | ConvertTo-Json), $utf8)
    $script:InitCalls = @()
    $timeoutFailed = Invoke-V2AutoLoopSettleTimeoutReset -ChildError '上局确认→检测是否开始失败（team-battle.ps1 退出码 1）' -HostHwnd 222 -GuestHwnd 111
    Assert-Auto '普通 failed 不触发结算超时初始化' ((-not $timeoutFailed) -and @($script:InitCalls).Count -eq 0)

    Write-Host ''
    Write-Host '=== 主从切换测试入口依赖 ===' -ForegroundColor Cyan
    $swapText = [IO.File]::ReadAllText((Join-Path $v2 'swap-test.ps1'), [Text.Encoding]::UTF8)
    Assert-Auto 'swap-test.ps1 加载 counter.ps1（否则 Switch-V2CounterRoles 找不到）' ($swapText -match 'lib\\counter\.ps1' -and $null -ne (Get-Command Switch-V2CounterRoles -ErrorAction SilentlyContinue))

    Write-Host ''
    if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
    Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
    exit 1
} finally {
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } } catch { }
}
