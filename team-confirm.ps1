#requires -Version 5.1
<#
刷环辅助 v2 · 上局队友确认入口（房主 + 从机两个窗口）

默认只读预览；加 -Confirm 才点击：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File team-confirm.ps1 -HostHwnd 111 -GuestHwnd 222
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File team-confirm.ps1 -Confirm -HostHwnd 111 -GuestHwnd 222
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File team-confirm.ps1 -Confirm -Pick

结算返回后房主弹「是否邀请上局队友?」，点黄色确认；从机弹「来自上局队友的邀请…」，
点黄色确认；两个都成功后等房主房间人数变 multi（10 秒 × 最多 3 次）。
结果写 out\ui\team_result.json。
#>
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [switch]$Pick,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\team.ps1')

$logFile = Start-V2Log -Tag 'team' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 上局队友确认启动；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
Write-V2Log ("日志文件: {0}" -f $logFile)
if (-not $Confirm) {
    Write-V2Log '只读预览模式：不点击。加 -Confirm 才会点房主/从机黄色「确认」并等房主房间人数 multi。' 'WARN'
} else {
    Write-V2Log '真实执行模式：会点房主黄色确认 → 等从机邀请弹窗点黄色确认 → 等房主房间人数 multi。' 'WARN'
}

function Resolve-V2TeamHwnd {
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

    $hostId = Resolve-V2TeamHwnd -Text $HostHwnd -RoleName 'HostHwnd' -AllowPick:$Pick
    $guestId = Resolve-V2TeamHwnd -Text $GuestHwnd -RoleName 'GuestHwnd' -Exclude $hostId -AllowPick:$Pick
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

    $result = Invoke-V2TeamConfirm -HostHwnd $hostId -GuestHwnd $guestId -Preview:(-not $Confirm)
    if ($null -eq $result) { throw '上局队友确认模块没有返回结果。' }
    if ($Confirm) {
        if ($result.success) {
            Write-V2Log ("上局队友确认完成：房主弹窗={0}（{1}），房主确认={2}（{3}）；从机弹窗={4}（{5}），从机确认={6}（{7}）；房主人数={8}（第{9}次）。" -f $result.hostDialogFound, $result.hostDialogSource, $result.hostConfirmClicked, $result.hostConfirmSource, $result.guestDialogFound, $result.guestDialogSource, $result.guestConfirmClicked, $result.guestConfirmSource, $result.occupancy, $result.occupancyAttempts) 'OK'
        } else {
            $exitCode = 1
            Write-V2Log ("上局队友确认失败({0})：{1}" -f $result.status, $result.reason) 'ERROR'
            if ($result.recoveryHint) { Write-V2Log ("恢复提示：{0} [{1}]" -f $result.recoveryHint, $result.recoveryAction) 'WARN' }
        }
    } else {
        if ($result.status -eq 'would_confirm') { Write-V2Log ("只读预览：房主弹窗已就绪，计划={0}；没有点击。" -f (@(Get-V2TeamPlan -HostDialog $true) -join '→')) }
        elseif ($result.status -eq 'not_ready') { Write-V2Log ("只读预览：{0}" -f $result.reason) 'WARN' }
        else { Write-V2Log ("只读预览：status={0}" -f $result.status) }
    }
} catch {
    $exitCode = 1
    if ($Confirm) { try { Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'failed' -Note ([string]$_.Exception.Message) } catch { } }
    if ($null -eq $result) {
        $result = [pscustomobject]@{
            hostHwnd = [long]$hostId; guestHwnd = [long]$guestId
            preview = [bool](-not $Confirm); success = $false; status = 'error'; reason = [string]$_.Exception.Message
            hostDialogFound = $false; hostDialogSource = ''; hostButtonFound = $false
            hostConfirmClicked = $false; hostDialogCleared = $false; hostConfirmSource = ''
            guestDialogFound = $false; guestDialogSource = ''
            guestConfirmClicked = $false; guestDialogCleared = $false; guestConfirmSource = ''
            occupancy = ''; occupancyAttempts = 0; recoveryAction = ''; recoveryHint = ''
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
                module = 'team'
                hostHwnd = [long]$result.hostHwnd
                guestHwnd = [long]$result.guestHwnd
                preview = [bool]$result.preview
                success = [bool]$result.success
                status = [string]$result.status
                reason = [string]$result.reason
                hostDialogFound = [bool]$result.hostDialogFound
                hostDialogSource = [string]$result.hostDialogSource
                hostButtonFound = [bool]$result.hostButtonFound
                hostConfirmClicked = [bool]$result.hostConfirmClicked
                hostDialogCleared = [bool]$result.hostDialogCleared
                hostConfirmSource = [string]$result.hostConfirmSource
                guestDialogFound = [bool]$result.guestDialogFound
                guestDialogSource = [string]$result.guestDialogSource
                guestConfirmClicked = [bool]$result.guestConfirmClicked
                guestDialogCleared = [bool]$result.guestDialogCleared
                guestConfirmSource = [string]$result.guestConfirmSource
                occupancy = [string]$result.occupancy
                occupancyAttempts = [int]$result.occupancyAttempts
                recoveryAction = [string]$result.recoveryAction
                recoveryHint = [string]$result.recoveryHint
                currentHostCode = [string]$result.currentHostCode
                currentHostLabel = [string]$result.currentHostLabel
                currentGuestCode = [string]$result.currentGuestCode
                currentGuestLabel = [string]$result.currentGuestLabel
                plan = @(Get-V2TeamPlan -HostDialog ([bool]$result.hostDialogFound))
            }
            Write-V2JsonAtomic -Path (Join-Path (Get-V2UiDir) 'team_result.json') -Data $payload
            Write-V2Log ("结果已写入 out\ui\team_result.json（status={0}，success={1}）" -f $payload.status, $payload.success)
        } catch { Write-V2Log ("写 team_result.json 失败（不影响结果）: {0}" -f $_.Exception.Message) 'WARN' }
    }
    Stop-V2OcrDaemon
}
exit $exitCode
