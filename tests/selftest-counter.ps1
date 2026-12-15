#requires -Version 5.1
# 计数器关键函数自测：纯计算、持久化、开打计数/扣减、换主从判断、体力不足停止、换角色。
# 使用临时 out 目录；不抓屏、不点击游戏。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path $env:TEMP ('v2-counter-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'out\ui') | Out-Null
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\counter.ps1')
$script:V2OutDir = Join-Path $tmp 'out'
$script:pass = 0; $script:fail = 0
function Assert-Counter {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function New-TestState {
    param([int]$HostTickets, [int]$HostStamina, [int]$GuestTickets, [int]$GuestStamina, [int]$TicketCost = 1, [int]$StaminaCost = 10)
    $s = New-V2CounterStateObject -Initialized $true
    $s.hostTickets = $HostTickets; $s.hostStamina = $HostStamina
    $s.guestTickets = $GuestTickets; $s.guestStamina = $GuestStamina
    $s.ticketCost = $TicketCost; $s.staminaCost = $StaminaCost
    return $s
}

try {
    Write-Host ''
    Write-Host '=== 初始态 / 持久化 / 计算 ===' -ForegroundColor Cyan
    $s0 = Get-V2CounterState
    Assert-Counter '没有状态文件时按未设置处理' (-not $s0.initialized)
    $cap0 = Get-V2CounterCapacity -State $s0
    Assert-Counter '未设置时预计还能打 0 局' ($cap0.CurrentRoleGames -eq 0 -and $cap0.RemainingGames -eq 0)

    $s = Set-V2CounterValues -HostTickets 12 -HostStamina 80 -GuestTickets 8 -GuestStamina 70 -TicketCost 1 -StaminaCost 10
    $s2 = Get-V2CounterState
    Assert-Counter '手动数值已写入并重新读回' ($s2.initialized -and $s2.hostTickets -eq 12 -and $s2.hostStamina -eq 80 -and $s2.guestTickets -eq 8 -and $s2.guestStamina -eq 70 -and $s2.gamesStarted -eq 0)
    $cap = Get-V2CounterCapacity -State $s2
    Assert-Counter '12/80/8/70，票1体10：房主各自可打=8，从机各自可打=7，上限 8+7=15（旧共同体力限制仍=7）' ($cap.HostTicketGames -eq 12 -and $cap.GuestTicketGames -eq 8 -and $cap.HostStaminaGames -eq 8 -and $cap.GuestStaminaGames -eq 7 -and $cap.StaminaLimitedGames -eq 7 -and $cap.HostRoleGames -eq 8 -and $cap.GuestRoleGames -eq 7 -and $cap.CurrentRoleGames -eq 8 -and $cap.RemainingGames -eq 15) ("实际 " + ($cap | ConvertTo-Json -Compress))

    $sPartial = Set-V2CounterValues -HostTickets 9
    Assert-Counter '只改一个字段时其它字段保留' ($sPartial.hostTickets -eq 9 -and $sPartial.hostStamina -eq 80 -and $sPartial.guestTickets -eq 8 -and $sPartial.guestStamina -eq 70)

    $sA = New-TestState 3 100 7 100 5 10
    $capA = Get-V2CounterCapacity -State $sA
    Assert-Counter '票 3/7、每局5：只够1局（余票不能拼成第2局）' ($capA.HostTicketGames -eq 0 -and $capA.GuestTicketGames -eq 1 -and $capA.RemainingGames -eq 1) ("实际 host=$($capA.HostTicketGames) guest=$($capA.GuestTicketGames) rem=$($capA.RemainingGames)")

    Write-Host ''
    Write-Host '=== 结算后判断：继续 / 换主从 / 体力不足 / 没票 ===' -ForegroundColor Cyan
    $dCont = Get-V2CounterDecision -State (New-TestState 5 20 0 20 1 10)
    Assert-Counter '体力够、房主有票 → continue' ($dCont.Decision -eq 'continue' -and $dCont.ShouldContinue -and -not $dCont.ShouldStop)
    $dSwap = Get-V2CounterDecision -State (New-TestState 0 20 5 20 1 10)
    Assert-Counter '体力够、房主票不够但从机有票 → swap' ($dSwap.Decision -eq 'swap' -and $dSwap.ShouldSwap -and -not $dSwap.ShouldStop -and -not $dSwap.HostTicketsEnough -and $dSwap.GuestTicketsEnough)
    $dStamina = Get-V2CounterDecision -State (New-TestState 5 5 5 20 1 10)
    Assert-Counter '任一号体力不够 → stop_stamina（即使票够）' ($dStamina.Decision -eq 'stop_stamina' -and $dStamina.ShouldStop -and -not $dStamina.ShouldContinue)
    $dNoTicket = Get-V2CounterDecision -State (New-TestState 0 20 0 20 1 10)
    Assert-Counter '两个号都不够票 → stop_no_tickets' ($dNoTicket.Decision -eq 'stop_no_tickets' -and $dNoTicket.ShouldStop -and -not $dNoTicket.ShouldSwap)
    $dUnset = Get-V2CounterDecision -State (New-V2CounterStateObject -Initialized $false)
    Assert-Counter '未设置状态 → not_initialized 且停止' ($dUnset.Decision -eq 'not_initialized' -and $dUnset.ShouldStop)

    Write-Host ''
    Write-Host '=== 成功进入战斗：计数 +1 / 按资源扣减 / 不扣成负数 ===' -ForegroundColor Cyan
    $null = Set-V2CounterValues -HostTickets 10 -HostStamina 30 -GuestTickets 4 -GuestStamina 20 -TicketCost 1 -StaminaCost 10 -ResetGames
    $r1 = Register-V2CounterBattleStarted
    $p1 = Get-V2CounterState
    Assert-Counter '第一次进入战斗：计数=1，房主票 10->9，主体力 30->20，从体力 20->10，从机票不减' ($r1.Enabled -and $r1.Counted -and $r1.GamesStarted -eq 1 -and $p1.gamesStarted -eq 1 -and $p1.hostTickets -eq 9 -and $p1.hostStamina -eq 20 -and $p1.guestStamina -eq 10 -and $p1.guestTickets -eq 4) ("实际 state=" + ($p1 | ConvertTo-Json -Compress))
    $r2 = Register-V2CounterBattleStarted
    $r3 = Register-V2CounterBattleStarted
    $p3 = Get-V2CounterState
    Assert-Counter '第三次：主体力由10扣到0，从体力已经0时不减不报负数' ($p3.gamesStarted -eq 3 -and $p3.hostStamina -eq 0 -and $p3.guestStamina -eq 0 -and $p3.hostTickets -eq 7)
    Assert-Counter '第三次：体力不足的记录在 Shortfall，计数仍 +1' (@($r3.Shortfall).Count -ge 1 -and @($r3.Shortfall | Where-Object { $_.Resource -eq 'guestStamina' }).Count -eq 1)
    $r4 = Register-V2CounterBattleStarted
    $p4 = Get-V2CounterState
    Assert-Counter '第四次：仍然没有任何资源为负数' ($p4.gamesStarted -eq 4 -and $p4.hostTickets -eq 6 -and $p4.hostStamina -eq 0 -and $p4.guestStamina -eq 0)
    $dAfter = Get-V2CounterDecision -State $p4
    Assert-Counter '扣完后判断为体力不足停止' ($dAfter.Decision -eq 'stop_stamina' -and $dAfter.ShouldStop)

    Write-Host ''
    Write-Host '=== 交换主从资源 / 持久化 / 校验 ===' -ForegroundColor Cyan
    $null = Set-V2CounterValues -HostTickets 2 -HostStamina 8 -GuestTickets 9 -GuestStamina 33 -TicketCost 2 -StaminaCost 5 -ResetGames
    $null = Register-V2CounterBattleStarted
    $beforeSwap = Get-V2CounterState
    $sw = Switch-V2CounterRoles
    $afterSwap = Get-V2CounterState
    Assert-Counter '交换主从：票 0/9 -> 9/0，体力 3/28 -> 28/3，已开打局数保留' ($beforeSwap.gamesStarted -eq 1 -and $afterSwap.gamesStarted -eq 1 -and $afterSwap.hostTickets -eq 9 -and $afterSwap.guestTickets -eq 0 -and $afterSwap.hostStamina -eq 28 -and $afterSwap.guestStamina -eq 3) ("实际 " + ($afterSwap | ConvertTo-Json -Compress))
    Assert-Counter '交换主从次数=1' ($afterSwap.swaps -eq 1 -and $sw.Swapped)
    $dAfterSwap = Get-V2CounterDecision -State $afterSwap
    Assert-Counter '交换后票够但从机体力不够 → stop_stamina' ($dAfterSwap.Decision -eq 'stop_stamina' -and $dAfterSwap.ShouldStop)
    $null = Set-V2CounterValues -ResetGames
    $rAfterReset = Get-V2CounterState
    Assert-Counter 'ResetGames 只清零开打局数，不改变资源' ($rAfterReset.gamesStarted -eq 0 -and $rAfterReset.hostTickets -eq 9 -and $rAfterReset.guestTickets -eq 0)
    $bad = $false
    try { $null = Set-V2CounterValues -HostTickets -5 } catch { $bad = $true }
    Assert-Counter '负数资源写入被拒绝' $bad
    $badCost = $false
    try { $null = Set-V2CounterValues -TicketCost 0 } catch { $badCost = $true }
    Assert-Counter '每局票消耗 0 被拒绝' $badCost

    Write-Host ''
    if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
    Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
    exit 1
} finally {
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } } catch { }
}
