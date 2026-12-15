#requires -Version 5.1
<#
刷环辅助 v2 · 开战/等待结算/返回入口（同时使用房主 + 从机窗口）

流程：
  1) 等房主房间人数变成 multi（从机到齐）且房主「开始游戏」可见；
  2) 点房主「开始游戏」，确认房主、从机两个窗口画面都发生变化（进入战斗）；
  3) 等 6 分钟。等待期间本进程不调用 OCR，并停掉自己的 OCR daemon；
  4) 6 分钟后重新开启 OCR，抓「奖励总览 / 伤害统计 / 问题上报」确认结算；
  5) 两个窗口分别点结算页「返回」。

默认只读预览；加 -Confirm 才点击游戏：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File battle-round.ps1 -HostHwnd 111 -GuestHwnd 222
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File battle-round.ps1 -Confirm -HostHwnd 111 -GuestHwnd 222
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File battle-round.ps1 -Confirm -Pick

结果写入 out\ui\battle_result.json。UI 的「检测是否开始」按钮启动本入口（-Confirm）。
#>
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [switch]$Resume,
    [switch]$Pick,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\counter.ps1')
. (Join-Path $PSScriptRoot 'lib\health.ps1')
. (Join-Path $PSScriptRoot 'lib\battle.ps1')

$logFile = Start-V2Log -Tag 'battle' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 开战/等待结算启动；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
Write-V2Log ("日志文件: {0}" -f $logFile)
if (-not $Confirm) {
    Write-V2Log '只读预览模式：不点击游戏。加 -Confirm 才会点开始游戏、等6分钟、OCR结算并点返回。' 'WARN'
} else {
    Write-V2Log '真实执行模式：会等从机到齐 → 点开始游戏 → 等6分钟 → OCR结算 → 两窗点返回。' 'WARN'
}

function Resolve-V2BattleHwnd {
    param([string]$Text, [string]$RoleName, [long]$Exclude = 0, [switch]$AllowPick)
    if ($Text -ne '') {
        if ($Text -notmatch '^\d+$') { throw ("-$RoleName 不是数字: {0}" -f $Text) }
        $id = [long]$Text
        if ($id -le 0) { throw ("-$RoleName 必须大于 0。") }
        return $id
    }
    $wins = @(Get-V2GameWindows)
    Write-V2Log ("当前可见游戏窗口 {0} 个：" -f $wins.Count)
    foreach ($w in $wins) { Write-V2Log ("  hwnd={0}  {1}  {2}x{3}  {4}" -f $w.Hwnd, $w.Browser, $w.W, $w.H, $w.Title) }
    if ($AllowPick -or $Confirm) {
        $win = Select-V2Window -Prompt ("请选择【{0}】窗口" -f $RoleName) -Exclude $Exclude
        return [long]$win.Hwnd
    }
    throw ("请用 -{0} 指定窗口 hwnd（或加 -Pick 两次点选房主、从机）。" -f $RoleName)
}

$exitCode = 0
$result = $null
$hostId = 0
$guestId = 0
try {
    $dpi = Test-V2DpiGate
    if (-not $dpi.Ok) { throw $dpi.Message }
    Write-V2Log $dpi.Message 'OK'

    $hostId = Resolve-V2BattleHwnd -Text $HostHwnd -RoleName 'HostHwnd' -AllowPick:$Pick
    $guestId = Resolve-V2BattleHwnd -Text $GuestHwnd -RoleName 'GuestHwnd' -Exclude $hostId -AllowPick:$Pick
    if ($hostId -eq $guestId) { throw '房主窗口和从机窗口不能是同一个 hwnd。' }

    $hw = Get-V2Window $hostId
    $gw = Get-V2Window $guestId
    if (-not ($hw.Title -like '*向僵尸开炮*' -or $hw.Title -like '*向僵*开炮*')) {
        throw ("房主窗口标题不是《向僵尸开炮》: hwnd={0} title={1}" -f $hostId, $hw.Title)
    }
    if (-not ($gw.Title -like '*向僵尸开炮*' -or $gw.Title -like '*向僵*开炮*')) {
        throw ("从机窗口标题不是《向僵尸开炮》: hwnd={0} title={1}" -f $guestId, $gw.Title)
    }
    Write-V2Log ("房主窗口：hwnd={0} {1} @({2},{3}) {4}x{5}" -f $hw.Hwnd, $hw.Browser, $hw.X, $hw.Y, $hw.W, $hw.H) 'OK'
    Write-V2Log ("从机窗口：hwnd={0} {1} @({2},{3}) {4}x{5}" -f $gw.Hwnd, $gw.Browser, $gw.X, $gw.Y, $gw.W, $gw.H) 'OK'

$result = Invoke-V2BattleRound -HostHwnd $hostId -GuestHwnd $guestId -Preview:(-not $Confirm) -Resume:$Resume
    if ($null -eq $result) { throw '战斗流程模块没有返回结果。' }
    if ($Confirm) {
        if ($result.success) {
            Write-V2Log ("战斗流程完成：status={0}，房主当前={1}（{2}），从机当前={3}（{4}）" -f $result.status, $result.currentHostLabel, $result.currentHostCode, $result.currentGuestLabel, $result.currentGuestCode) 'OK'
        } else {
            $exitCode = 1
            Write-V2Log ("战斗流程失败：{0}（房主当前={1}，从机当前={2}）" -f $result.reason, $result.currentHostCode, $result.currentGuestCode) 'ERROR'
        }
    } else {
        if ($result.status -eq 'would_start') { Write-V2Log ("只读预览：已满足条件（从机已到齐，开始按钮已找到），实际执行会点开始并等待结算。") }
        elseif ($result.status -eq 'not_ready') { Write-V2Log ("只读预览：{0}" -f $result.reason) 'WARN' }
        else { Write-V2Log ("只读预览：status={0}" -f $result.status) }
    }
} catch {
    $exitCode = 1
    if ($Confirm) {
        try { Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'failed' -Note ([string]$_.Exception.Message) } catch { }
    }
    if ($null -eq $result) {
        $result = [pscustomobject]@{
            hostHwnd = $(if ($hostId) { [long]$hostId } else { 0 })
            guestHwnd = $(if ($guestId) { [long]$guestId } else { 0 })
            preview = [bool](-not $Confirm); success = $false; status = 'error'; reason = [string]$_.Exception.Message
            guestArrived = $false; startButtonFound = $false; startClicked = $false; battleEntered = $false
            hostDiff = $null; guestDiff = $null; minWaitDone = $false
            settleHostHits = @(); settleGuestHits = @()
            hostReturnClicked = $false; guestReturnClicked = $false
            currentHostCode = ''; currentHostLabel = ''; currentGuestCode = ''; currentGuestLabel = ''
            updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        }
    }
    Write-V2Log ("失败：{0}" -f $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
} finally {
    if ($null -ne $result) {
        try {
            $payload = [pscustomobject]@{
                updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
                module = 'battle'
                hostHwnd = [long]$result.hostHwnd
                guestHwnd = [long]$result.guestHwnd
                preview = [bool]$result.preview
                success = [bool]$result.success
                status = [string]$result.status
                reason = [string]$result.reason
                guestArrived = [bool]$result.guestArrived
                startButtonFound = [bool]$result.startButtonFound
                startClicked = [bool]$result.startClicked
                battleEntered = [bool]$result.battleEntered
                hostDiff = $result.hostDiff
                guestDiff = $result.guestDiff
                minWaitDone = [bool]$result.minWaitDone
                settleHostHits = @($result.settleHostHits)
                settleGuestHits = @($result.settleGuestHits)
                hostReturnClicked = [bool]$result.hostReturnClicked
                guestReturnClicked = [bool]$result.guestReturnClicked
                currentHostCode = [string]$result.currentHostCode
                currentHostLabel = [string]$result.currentHostLabel
                currentGuestCode = [string]$result.currentGuestCode
                currentGuestLabel = [string]$result.currentGuestLabel
            }
            Write-V2JsonAtomic -Path (Join-Path (Get-V2UiDir) 'battle_result.json') -Data $payload
            Write-V2Log ("结果已写入 out\ui\battle_result.json（status={0}，success={1}）" -f $payload.status, $payload.success)
        } catch { Write-V2Log ("写 battle_result.json 失败（不影响结果）: {0}" -f $_.Exception.Message) 'WARN' }
    }
    Stop-V2OcrDaemon
}
exit $exitCode
