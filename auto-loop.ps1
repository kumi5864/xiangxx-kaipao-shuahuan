#requires -Version 5.1
<#
刷环辅助 v2 · 自动循环入口（UI「开始」按钮）

开始时会先读当前房主+从机的状态，再决定从哪一步接续：
  - 两窗都在主页/基地 → create-room → copy-code → join-room → battle-round；
  - 房主在房间 → 若双人（房间人数 multi 且从机也在房间）直接 battle-round，
    否则 copy-code → join-room → battle-round；
  - 两窗都在战斗/加载/结算 → battle-round -Resume 接续；
  - 上局队友邀请 → 交给正常循环（上局确认/主从切换）；
  - 其它无法判断的两窗状态 → 报错停止。
之后按计数器决定本次循环可新开的局数上限循环；每成功进战斗由 battle-round 计数。
允许主从切换由 UI「允许主从切换」勾选持久化（out\ui\autoloop_settings.json）；
未勾选时房主票不足且从机有票 → 不换主从，直接停止并写明原因。
开始/循环进度写 out\ui\autoloop_progress.json；中断由 UI 终止 worker 进程树。

默认只读预览；加 -Confirm 才执行。
#>
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [string]$Limit = '',
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
# 参数 $Limit 与下面的局部 $limit 在 PowerShell 里是同一个变量（大小写不敏感）；
# 先复制出来，避免自动计算覆盖手动输入。空字符串表示按计数器自动算。
$limitOverrideText = [string]$Limit
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\counter.ps1')
. (Join-Path $PSScriptRoot 'lib\autoloop.ps1')
. (Join-Path $PSScriptRoot 'lib\init-module.ps1')
. (Join-Path $PSScriptRoot 'lib\health.ps1')
. (Join-Path $PSScriptRoot 'lib\unblock.ps1')
. (Join-Path $PSScriptRoot 'ui\UiModel.ps1')
. (Join-Path $PSScriptRoot 'lib\template-maint.ps1')
. (Join-Path $PSScriptRoot 'lib\ai.ps1')

$logFile = Start-V2Log -Tag 'autoloop' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 自动循环启动；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
Write-V2Log ("日志文件: {0}" -f $logFile)

function Quote-V2AutoArg([string]$s) {
    if ($s -match '[\s"]') { return ('"' + ($s -replace '"', '\"') + '"') }
    return $s
}

function Invoke-V2AutoChild {
    param([string]$FileName, [string[]]$Arguments, [string]$Label)
    $psExe = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }
    $scriptPath = Join-Path $PSScriptRoot $FileName
    $allArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Quote-V2AutoArg $scriptPath)) + @($Arguments)
    $p = Start-Process -FilePath $psExe -ArgumentList ($allArgs -join ' ') -WindowStyle Hidden -PassThru -Wait
    $code = $p.ExitCode
    if ($null -eq $code) { $code = 1 }
    if ([int]$code -ne 0) { throw ("{0}失败（{1} 退出码 {2}）。" -f $Label, $FileName, $code) }
    Write-V2Log ("{0}成功。" -f $Label) 'OK'
}

function Invoke-V2AutoRebuildRound {
    param([long]$HostHwnd, [long]$GuestHwnd)
    Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'pending' -Note '自动循环：本轮从建房重开，不走上局确认'
    Report-V2Step -Role 'host' -StepId 'create_room' -Status 'pending' -Note '自动循环：等待从建房开始'
    Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'pending' -Note '自动循环：等待建房后复制邀请码'
    Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'pending' -Note '自动循环：等待复制后从机进房'
    Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'pending' -Note '自动循环：等待进房后检测是否开始'
    Invoke-V2AutoChild -FileName 'create-room.ps1' -Arguments @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '建房'
    Invoke-V2AutoChild -FileName 'copy-code.ps1' -Arguments @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '复制邀请码'
    Invoke-V2AutoChild -FileName 'join-room.ps1' -Arguments @('-Confirm', '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '从机进房'
    Invoke-V2AutoChild -FileName 'battle-round.ps1' -Arguments @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '检测是否开始'
}

function Invoke-V2AutoCopyJoinBattle {
    param([long]$HostHwnd, [long]$GuestHwnd)
    Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'pending' -Note '开始接续（房间）：等待复制邀请码'
    Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'pending' -Note '开始接续（房间）：等待从机进房'
    Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'pending' -Note '开始接续（房间）：等待进房后检测是否开始'
    Invoke-V2AutoChild -FileName 'copy-code.ps1' -Arguments @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '复制邀请码'
    Invoke-V2AutoChild -FileName 'join-room.ps1' -Arguments @('-Confirm', '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '从机进房'
    Invoke-V2AutoChild -FileName 'battle-round.ps1' -Arguments @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '检测是否开始'
}

function Invoke-V2AutoBattleOnly {
    param([long]$HostHwnd, [long]$GuestHwnd)
    Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'pending' -Note '开始接续（房间已双人）：等待检测是否开始'
    Invoke-V2AutoChild -FileName 'battle-round.ps1' -Arguments @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '检测是否开始'
}

function Invoke-V2AutoResumeBattle {
    param([long]$HostHwnd, [long]$GuestHwnd)
    Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'pending' -Note '开始接续：从当前战斗/结算状态继续'
    Invoke-V2AutoChild -FileName 'battle-round.ps1' -Arguments @('-Confirm', '-Resume', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '接续当前战斗/结算'
}

# ---------- 只读预览 ----------
if (-not $Confirm) {
    Write-V2Log '只读预览：不点游戏、不发送 F5。加 -Confirm 才执行。真实开始时还会先读取两窗状态决定接续步骤。' 'WARN'
    $settings = Get-V2AutoLoopSettings
    $allowSwap = [bool]$settings.AllowSwap
    Write-V2Log ("允许主从切换={0}（来自持久化设置）" -f $(if ($allowSwap) { '已勾选' } else { '未勾选' }))
    $st = Get-V2CounterState
    $dec = Get-V2CounterDecision -State $st
    $cap = Get-V2CounterCapacity -State $st
    $limit = Get-V2AutoLoopLimit -State $st -AllowSwap $allowSwap
    if ($limitOverrideText -match '^\d+$') { $limit = [int]$limitOverrideText }
    Write-V2Log ("计数器：已开打={0}；房主票={1} 房主体力={2}；从机票={3} 从机体力={4}；每局房主票={5} 每局每人消耗体力={6}；主+从预计={7}；本次循环上限={8}（按允许主从切换={9} 计算）" -f $st.gamesStarted, $st.hostTickets, $st.hostStamina, $st.guestTickets, $st.guestStamina, $st.ticketCost, $st.staminaCost, $cap.RemainingGames, $limit, $(if ($allowSwap) { '已勾选' } else { '未勾选' }))
    Write-V2Log ("当前判断={0}：{1}" -f $dec.Decision, $dec.Reason) 'STEP'
    if ($dec.ShouldStop) {
        Write-V2Log '预览：真实执行会在资源判断处直接停止，不会点击或 F5。' 'WARN'
    } elseif ($dec.ShouldSwap -and -not $allowSwap) {
        Write-V2Log '预览：房主票不足且未启用主从切换，真实执行会直接停止，不会换主从。' 'WARN'
    } elseif ($dec.ShouldSwap) {
        Write-V2Log '预览：允许主从切换已勾选；真实执行会交换 host/guest 与计数器票/体力，再按新角色走初始化流程（内部 F5/全屏/固定窗口/加载/主界面就绪），最后从建房重开。' 'STEP'
    } else {
        Write-V2Log '预览：真实执行会先读两窗状态：主页/基地→建房；房间→复制/进房或已双人→检测开始；战斗/结算→接续。' 'STEP'
    }
    Stop-V2OcrDaemon
    exit 0
}

$exitCode = 0
$hostId = 0; $guestId = 0
$progressStarted = $false
$finalStatus = 'running'
$finalReason = ''
$startGames = 0
$limit = 0
$initialStage = ''
try {
    if ($HostHwnd -notmatch '^\d+$' -or [long]$HostHwnd -le 0) { throw '-HostHwnd 必须是房主窗口的有效 hwnd。' }
    if ($GuestHwnd -notmatch '^\d+$' -or [long]$GuestHwnd -le 0) { throw '-GuestHwnd 必须是从机窗口的有效 hwnd。' }
    $hostId = [long]$HostHwnd; $guestId = [long]$GuestHwnd
    if ($hostId -eq $guestId) { throw '房主窗口和从机窗口不能是同一个 hwnd。' }
    $hw = Get-V2Window $hostId; $gw = Get-V2Window $guestId
    if (-not ($hw.Title -like '*向僵尸开炮*' -or $hw.Title -like '*向僵*开炮*')) { throw ("房主窗口标题不是《向僵尸开炮》: hwnd={0}" -f $hostId) }
    if (-not ($gw.Title -like '*向僵尸开炮*' -or $gw.Title -like '*向僵*开炮*')) { throw ("从机窗口标题不是《向僵尸开炮》: hwnd={0}" -f $guestId) }
    Write-V2Log ("当前角色：房主 hwnd={0}（{1}），从机 hwnd={2}（{3}）" -f $hostId, $hw.Browser, $guestId, $gw.Browser) 'OK'

    $settings = Get-V2AutoLoopSettings
    $allowSwap = [bool]$settings.AllowSwap
    Write-V2Log ("真实执行模式：允许主从切换={0}（来自持久化设置）。" -f $(if ($allowSwap) { '已勾选' } else { '未勾选' })) 'WARN'

    try {
        Set-V2OcrPause -OwnerPid $PID -Reason 'auto-loop' | Out-Null
        Write-V2Log '已设置 OCR 让位：自动循环期间 UI state-monitor 只做像素检查；掉线/异地登录由定时巡检负责。' 'STEP'
    } catch {
        Write-V2Log ("设置 OCR 让位失败（不中止自动循环）：{0}" -f $_.Exception.Message) 'WARN'
    }

    # 先读两窗状态，再读循环上限。
    $hState = Get-V2PageState -Hwnd $hostId -AllowOcr
    $gState = Get-V2PageState -Hwnd $guestId -AllowOcr
    $occ = ''
    if ($hState.code -eq 'room' -and $gState.code -eq 'room') {
        try { $ro = Get-V2RoomOccupancy -Hwnd $hostId; if ($null -ne $ro) { $occ = [string]$ro.Occupancy } } catch { }
    }
    $plan = Get-V2AutoStartPlan -HostState $hState -GuestState $gState -HostRoomOccupancy $occ
    Write-V2Log ("当前两窗状态：房主 {0}（{1}）；从机 {2}（{3}）；房主房间人数={4}" -f $hState.code, $hState.label, $gState.code, $gState.label, $occ)
    Write-V2Log ("开始点判定：{0}（{1}）：{2}" -f $plan.Plan, $plan.Label, $plan.Reason) 'STEP'
    if ($plan.Plan -eq 'unsupported') {
        $ctx = New-V2AutoLoopProgressContext -HostHwnd $hostId -GuestHwnd $guestId -AllowSwap $allowSwap -StartGames 0 -Limit 0 -StartStage $plan.Stage -StartStageLabel $plan.Label -Status 'failed' -Reason $plan.Reason
        Write-V2AutoLoopProgress -Context $ctx | Out-Null
        $progressStarted = $true; $finalStatus = 'failed'; $finalReason = $plan.Reason
        throw ("无法开始自动循环：{0}" -f $plan.Reason)
    }

    $initial = Get-V2CounterState
    if (-not $initial.initialized) { throw '计数器尚未设置：请先在 UI 的「计数器」面板或 counter.ps1 -Set 输入资源与每局消耗。' }
    $startGames = [int]$initial.gamesStarted
    $limit = Get-V2AutoLoopLimit -State $initial -AllowSwap $allowSwap
    $limitManual = $false
    if ($limitOverrideText -match '^\d+$') { $limit = [int]$limitOverrideText; $limitManual = $true }
    $initialStage = [string]$plan.Stage
    $ctx = New-V2AutoLoopProgressContext -HostHwnd $hostId -GuestHwnd $guestId -AllowSwap $allowSwap -StartGames $startGames -Limit $limit -StartStage $initialStage -StartStageLabel $plan.Label -Status 'running' -Reason $plan.Reason
    Write-V2AutoLoopProgress -Context $ctx | Out-Null
    $progressStarted = $true
    Write-V2Log ("本次循环上限={0} 局（来源={1}；允许主从切换={2}；计数器中已开打={3} 局）；接续步骤={4}" -f $limit, $(if ($limitManual) { '手动设置' } else { '按计数器' }), $(if ($allowSwap) { '已勾选' } else { '未勾选' }), $startGames, $initialStage) 'STEP'

    $round = 0
    $initialDone = $false
    $forceRebuildHome = $false
    $recoveryAttempts = 0
    while ($true) {
        $round++
        $state = Get-V2CounterState
        if (-not $state.initialized) { throw '计数器状态变为未设置，自动循环中止。' }
        $current = Get-V2AutoLoopProgressCount -State $state -StartGames $startGames
        $decision = Get-V2CounterDecision -State $state
        $cap = $decision.Capacity
        Write-V2Log ("第 {0} 轮：本次循环 {1}/{2} 局（累计已开打 {3} 局）；判断 {4} — {5}；房主票 {6}/体力 {7}，从机票 {8}/体力 {9}；房主可打 {10} 局、主+从预计 {11} 局" -f $round, $current, $limit, $state.gamesStarted, $decision.Decision, $decision.Reason, $state.hostTickets, $state.hostStamina, $state.guestTickets, $state.guestStamina, $cap.CurrentRoleGames, $cap.RemainingGames) 'STEP'
        $null = Set-V2CounterLastDecision -Decision ([string]$decision.Decision) -Reason ([string]$decision.Reason)

        try {
            if (-not $initialDone -and $initialStage -eq 'resume_battle') {
                Write-V2Log '开始接续：从当前战斗/结算状态继续（不重新开战、不重复计数）。' 'STEP'
                Invoke-V2AutoResumeBattle -HostHwnd $hostId -GuestHwnd $guestId
                $initialDone = $true
                $recoveryAttempts = 0
                continue
            }

            $gate = Get-V2AutoLoopGate -Decision $decision -AllowSwap $allowSwap -Current $current -Limit $limit -ManualLimit:$limitManual
            if ($gate.Stop) {
                $finalStatus = [string]$gate.Status
                $finalReason = [string]$gate.Reason
                $logLevel = 'WARN'
                if ($gate.Status -eq 'limit_reached') { $logLevel = 'OK' }
                Write-V2Log ("循环停止：{0}" -f $finalReason) $logLevel
                break
            }

            if ($forceRebuildHome) {
                if ($decision.ShouldSwap) {
                    $swForce = Switch-V2AutoLoopRoles -HostHwnd $hostId -GuestHwnd $guestId -SwapCounter
                    $hostId = $swForce.NewHostHwnd; $guestId = $swForce.NewGuestHwnd
                    Write-V2Log ("恢复后重建前再次换主从并重绑：新房主 hwnd={0}，新从机 hwnd={1}；已交换 {2} 次。" -f $hostId, $guestId, $swForce.Swap.Swaps) 'STEP'
                }
                $forceRebuildHome = $false
                Write-V2Log '从当前安全状态重建：create-room → copy-code → join-room → battle-round（不再额外 F5）。' 'STEP'
                Invoke-V2AutoRebuildRound -HostHwnd $hostId -GuestHwnd $guestId
                $initialDone = $true
                $recoveryAttempts = 0
            } elseif ($decision.ShouldSwap) {
                Write-V2Log '允许主从切换=已勾选；房主票不足、从机有票 → 已切换主从并重开。' 'STEP'
                $swRes = Switch-V2AutoLoopRoles -HostHwnd $hostId -GuestHwnd $guestId -SwapCounter
                $oldHost = $hostId; $oldGuest = $guestId
                $hostId = $swRes.NewHostHwnd; $guestId = $swRes.NewGuestHwnd
                Write-V2Log ("已交换角色并重绑：新房主 hwnd={0}（原从机），新从机 hwnd={1}（原房主）；房主票/体力={2}/{3}，从机票/体力={4}/{5}，换主从累计 {6} 次。" -f $hostId, $guestId, $swRes.Swap.After.hostTickets, $swRes.Swap.After.hostStamina, $swRes.Swap.After.guestTickets, $swRes.Swap.After.guestStamina, $swRes.Swap.Swaps) 'OK'
                [void](Invoke-V2AutoLoopInitializeBoth -HostHwnd $hostId -GuestHwnd $guestId)
                $forceRebuildHome = $true
                $initialDone = $true
                continue
            } elseif (-not $initialDone -and ($initialStage -eq 'create_room' -or $initialStage -eq 'copy_code' -or $initialStage -eq 'battle_round')) {
                $initialDone = $true
                if ($initialStage -eq 'create_room') {
                    Write-V2Log '开始接续：主页/基地 → 建房 → 复制 → 进房 → 检测。' 'STEP'
                    Invoke-V2AutoRebuildRound -HostHwnd $hostId -GuestHwnd $guestId
                } elseif ($initialStage -eq 'copy_code') {
                    Write-V2Log '开始接续：房主在房间 → 复制邀请码 → 从机进房 → 检测。' 'STEP'
                    Invoke-V2AutoCopyJoinBattle -HostHwnd $hostId -GuestHwnd $guestId
                } else {
                    Write-V2Log '开始接续：房间已双人 → 直接检测是否开始。' 'STEP'
                    Invoke-V2AutoBattleOnly -HostHwnd $hostId -GuestHwnd $guestId
                }
                $recoveryAttempts = 0
            } else {
                if (-not $initialDone) { $initialDone = $true }
                Write-V2Log ('房主票和两个号体力都够：执行「上局确认→检测是否开始」（team-battle.ps1）。') 'STEP'
                Invoke-V2AutoChild -FileName 'team-battle.ps1' -Arguments @('-Confirm', '-HostHwnd', [string]$hostId, '-GuestHwnd', [string]$guestId, '-LogPath', (Quote-V2AutoArg $logFile)) -Label '上局确认→检测是否开始'
                $recoveryAttempts = 0
            }
        } catch {
            $origErr = [string]$_.Exception.Message
            if ($recoveryAttempts -ge 2) {
                throw ("连续解卡/恢复超过 2 次仍未成功；最后错误：{0}" -f $origErr)
            }
            $recoveryAttempts++
            if (Invoke-V2AutoLoopSettleTimeoutReset -ChildError $origErr -HostHwnd $hostId -GuestHwnd $guestId) {
                Write-V2Log '结算超时后两窗已按初始化流程复位；从建房重开下一轮。' 'STEP'
                $initialDone = $true
                $forceRebuildHome = $true
                continue
            }
            Write-V2Log ("子流程失败：{0}；先做掉线/异地登录巡检和解卡（第 {1}/2 次）…" -f $origErr, $recoveryAttempts) 'WARN'
            $ub = Invoke-V2Unblock -HostHwnd $hostId -GuestHwnd $guestId
            Write-V2Log ("解卡结果：status={0}，health={1}，actions={2}，success={3}，原因={4}" -f $ub.status, $ub.health, (@($ub.actions) -join ','), $ub.success, $ub.reason) 'STEP'
            if ($ub.status -eq 'kicked_stop') {
                throw ("巡检发现异地登录，整个循环立刻停止：{0}" -f $ub.reason)
            } elseif ($ub.status -eq 'network_reset') {
                Write-V2Log '巡检发现掉线，两窗已由解卡模块按初始化流程复位（F5/全屏/固定窗口/加载/主界面就绪）；直接从建房重开。' 'STEP'
                $initialDone = $true
                $forceRebuildHome = $true
                continue
            } elseif ($ub.status -eq 'resolved') {
                Write-V2Log '解卡动作已完成（底栏战斗×5 或单窗初始化）；按解卡后的当前页面从建房重开（不再额外刷新）。' 'STEP'
                $initialDone = $true
                $forceRebuildHome = $true
                continue
            } elseif ($ub.status -eq 'not_blocked') {
                throw ("解卡检查未发现掉线或对话框；原始错误：{0}" -f $origErr)
            } elseif ($ub.status -eq 'still_blocked') {
                throw ("解卡后仍被挡住：{0}；原始错误：{1}" -f $ub.reason, $origErr)
            } else {
                throw ("解卡失败（{0}）：{1}；原始错误：{2}" -f $ub.status, $ub.reason, $origErr)
            }
        }
    }
} catch {
    $exitCode = 1
    $finalStatus = 'failed'
    $finalReason = [string]$_.Exception.Message
    Write-V2Log ("自动循环失败：{0}" -f $finalReason) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
    try {
        $aiCfg = Get-V2AiConfig
        if ([bool]$aiCfg.AutoDiagnoseOnFailure) {
            if ([bool]$aiCfg.Configured) {
                Write-V2Log '自动循环失败：正在调用 AI 诊断（只读建议，不会点击游戏，也不会改变循环结果）…' 'STEP'
                $aiRes = Invoke-V2AiDiagnose -HostHwnd $hostId -GuestHwnd $guestId
                if ($aiRes.ok -and $aiRes.answer) {
                    Write-V2Log ("AI 诊断建议（仅供参考；诊断包：{0}）：`r`n{1}" -f $aiRes.sceneDir, (Limit-V2AiText -Text ([string]$aiRes.answer) -MaxChars 4000)) 'INFO'
                } else {
                    Write-V2Log ("AI 诊断未给出结果：{0}；诊断包：{1}" -f $aiRes.error, $aiRes.sceneDir) 'WARN'
                }
            } else {
                Write-V2Log '自动循环失败：已开启“失败时自动诊断”，但尚未配置 AI 接口；只导出诊断包（不联网）。' 'WARN'
                $aiRes = Invoke-V2AiDiagnose -HostHwnd $hostId -GuestHwnd $guestId -NoApi
                if ($aiRes.ok) { Write-V2Log ("诊断包已导出：{0}" -f $aiRes.sceneDir) 'INFO' }
                else { Write-V2Log ("导出诊断包失败：{0}" -f $aiRes.error) 'WARN' }
            }
        }
    } catch {
        try { Write-V2Log ("AI 自动诊断失败（不影响原始错误）：{0}" -f $_.Exception.Message) 'WARN' } catch { }
    }
} finally {
    try { Clear-V2OcrPause -OwnerPid $PID; Write-V2Log '已清除 OCR 让位标记，UI 常驻 OCR 恢复。' 'INFO' } catch { }
    if ($progressStarted) {
        try {
            $cs = Get-V2CounterState
            $cur = Get-V2AutoLoopProgressCount -State $cs -StartGames $startGames
            $null = Set-V2AutoLoopProgressStopped -Status $finalStatus -Reason $finalReason -Current $cur -Limit $limit -OwnerPid $PID
        } catch { }
    }
    Stop-V2OcrDaemon
}
exit $exitCode
