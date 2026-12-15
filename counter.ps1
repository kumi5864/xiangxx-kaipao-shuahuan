#requires -Version 5.1
<#
刷环辅助 v2 · 计数器独立入口（不绑定游戏窗口）

查看：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File counter.ps1
手动设置（没传的字段保留原值；票/体力 >=0；每局消耗 >=1）：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File counter.ps1 -Set -HostTickets 12 -HostStamina 80 -GuestTickets 8 -GuestStamina 70 -TicketCost 1 -StaminaCost 10
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File counter.ps1 -Set -ResetGames
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File counter.ps1 -SwapRoles
状态写 out\ui\counter.json；gamesStarted 会由 battle-round 成功进入战斗时自动 +1 并扣资源。
#>
param(
    [switch]$Show,
    [switch]$Set,
    [int]$HostTickets = -1,
    [int]$HostStamina = -1,
    [int]$GuestTickets = -1,
    [int]$GuestStamina = -1,
    [int]$TicketCost = -1,
    [int]$StaminaCost = -1,
    [switch]$ResetGames,
    [switch]$SwapRoles,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\counter.ps1')
$logFile = Start-V2Log -Tag 'counter' -Path $LogPath
Write-V2Log ("计数器入口；PowerShell {0}；状态文件 {1}" -f $PSVersionTable.PSVersion.ToString(), (Get-V2CounterStatePath))

function Write-V2CounterReport {
    $s = Get-V2CounterState
    $cap = Get-V2CounterCapacity -State $s
    if (-not $s.initialized) {
        Write-V2Log '计数器尚未设置（out\ui\counter.json 不存在）。用 -Set 输入资源与每局消耗。' 'WARN'
    }
    Write-V2Log ("{0}：房主票={1} 房主体力={2}；从机票={3} 从机体力={4}" -f $(if ($s.initialized) { '当前数值' } else { '默认数值（未保存）' }), $s.hostTickets, $s.hostStamina, $s.guestTickets, $s.guestStamina)
    Write-V2Log ("每局消耗：房主票={0}；两个号各消耗体力={1}" -f $s.ticketCost, $s.staminaCost)
    Write-V2Log ("已成功开打局数={0}；换主从次数={1}" -f $s.gamesStarted, $s.swaps)
    Write-V2Log ("当前房主可打={0} 局；主+从预计={1} 局（房主票/房主体力与从机票/从机体力各自算，余票不合并；体力同时受限值={2}）" -f $cap.CurrentRoleGames, $cap.RemainingGames, $cap.StaminaLimitedGames)
    if ($s.lastDecision) { Write-V2Log ("最近自动判断={0}：{1}（{2}）" -f $s.lastDecision, $s.lastDecisionReason, $s.lastDecisionAt) }
    Write-V2Log ("最近一次进入战斗计数时间={0}" -f $(if ($s.lastBattleAt) { $s.lastBattleAt } else { '无' }))
    return [pscustomobject]@{ State = $s; Capacity = $cap }
}

$exitCode = 0
try {
    $hasValues = ($HostTickets -ne -1 -or $HostStamina -ne -1 -or $GuestTickets -ne -1 -or $GuestStamina -ne -1 -or $TicketCost -ne -1 -or $StaminaCost -ne -1)
    if ($Set -or $hasValues -or $ResetGames) {
        $before = Get-V2CounterState
        $null = Set-V2CounterValues -HostTickets $HostTickets -HostStamina $HostStamina -GuestTickets $GuestTickets -GuestStamina $GuestStamina -TicketCost $TicketCost -StaminaCost $StaminaCost -ResetGames:$ResetGames
        $after = Get-V2CounterState
        Write-V2Log ("已写入计数器：房主票 {0}->{1}，房主体力 {2}->{3}，从机票 {4}->{5}，从机体力 {6}->{7}，票消耗 {8}->{9}，体力消耗 {10}->{11}，开打局数 {12}->{13}" -f $before.hostTickets, $after.hostTickets, $before.hostStamina, $after.hostStamina, $before.guestTickets, $after.guestTickets, $before.guestStamina, $after.guestStamina, $before.ticketCost, $after.ticketCost, $before.staminaCost, $after.staminaCost, $before.gamesStarted, $after.gamesStarted) 'OK'
    }
    if ($SwapRoles) {
        $sw = Switch-V2CounterRoles
        Write-V2Log ("已交换主从资源：房主票 {0}->{1}，房主体力 {2}->{3}，从机票 {4}->{5}，从机体力 {6}->{7}（第 {8} 次换主从）" -f $sw.Before.hostTickets, $sw.After.hostTickets, $sw.Before.hostStamina, $sw.After.hostStamina, $sw.Before.guestTickets, $sw.After.guestTickets, $sw.Before.guestStamina, $sw.After.guestStamina, $sw.Swaps) 'OK'
    }
    if ($Show -or $true) { $null = Write-V2CounterReport }
} catch {
    $exitCode = 1
    Write-V2Log ("计数器入口失败：{0}" -f $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
}
exit $exitCode
