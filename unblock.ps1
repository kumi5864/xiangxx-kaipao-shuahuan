#requires -Version 5.1
<#
刷环辅助 v2 · 独立「解卡/解挡」入口（给定房主+从机两个窗口）

默认只读预览；加 -Confirm 才动：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File unblock.ps1 -HostHwnd 111 -GuestHwnd 222
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File unblock.ps1 -Confirm -HostHwnd 111 -GuestHwnd 222

顺序：先巡检 OCR 掉线/异地登录（network→两窗按初始化流程复位；kicked→停止信号）；
都不是再看被挡窗口底栏七宫格是否可见：可见→底栏战斗×5，关弹窗；不可见→该窗口走初始化流程
（刷新→最大化→网页全屏→固定窗口位置→像素等加载→连点战斗×5→像素确认主界面）。
处理后仍被挡→still_blocked。结果写 out\ui\unblock_result.json。
#>
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\health.ps1')
. (Join-Path $PSScriptRoot 'lib\unblock.ps1')

$logFile = Start-V2Log -Tag 'unblock' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 解卡/解挡启动；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
Write-V2Log ("日志文件: {0}" -f $logFile)
if (-not $Confirm) { Write-V2Log '只读预览模式：仍会 OCR 检查，但不点击、不初始化。加 -Confirm 才执行动作。' 'WARN' }
else { Write-V2Log '真实执行模式：按巡检结果执行两窗初始化 / 底栏战斗×5 / 单窗初始化；仍被挡则 stopped。' 'WARN' }

$exitCode = 0
$result = $null
$hostId = 0; $guestId = 0
try {
    $dpi = Test-V2DpiGate
    if (-not $dpi.Ok) { throw $dpi.Message }
    Write-V2Log $dpi.Message 'OK'
    if ($HostHwnd -notmatch '^\d+$' -or [long]$HostHwnd -le 0) { throw '-HostHwnd 必须是房主窗口的有效 hwnd。' }
    if ($GuestHwnd -notmatch '^\d+$' -or [long]$GuestHwnd -le 0) { throw '-GuestHwnd 必须是从机窗口的有效 hwnd。' }
    $hostId = [long]$HostHwnd; $guestId = [long]$GuestHwnd
    if ($hostId -eq $guestId) { throw '房主窗口和从机窗口不能是同一个 hwnd。' }
    $hw = Get-V2Window $hostId; $gw = Get-V2Window $guestId
    if (-not ($hw.Title -like '*向僵尸开炮*' -or $hw.Title -like '*向僵*开炮*')) { throw ("房主窗口标题不是《向僵尸开炮》: hwnd={0}" -f $hostId) }
    if (-not ($gw.Title -like '*向僵尸开炮*' -or $gw.Title -like '*向僵*开炮*')) { throw ("从机窗口标题不是《向僵尸开炮》: hwnd={0}" -f $guestId) }
    Write-V2Log ("房主窗口 hwnd={0}（{1}）；从机窗口 hwnd={2}（{3}）" -f $hostId, $hw.Browser, $guestId, $gw.Browser) 'OK'

    $result = Invoke-V2Unblock -HostHwnd $hostId -GuestHwnd $guestId -Preview:(-not $Confirm)
    if ($null -eq $result) { throw '解卡模块没有返回结果。' }
    if ($Confirm) {
        Write-V2Log ("解卡结果：status={0}，success={1}，health={2}（房主={3}，从机={4}），actions={5}，房主被挡 {6}->{7}，从机被挡 {8}->{9}" -f $result.status, $result.success, $result.health, $result.hostHealth, $result.guestHealth, (@($result.actions) -join ','), $result.hostBlocked, $result.hostBlockedAfter, $result.guestBlocked, $result.guestBlockedAfter) 'STEP'
        if (-not $result.success) { $exitCode = 1 }
    } else {
        Write-V2Log ("只读预览：status={0}，health={1}，房主被挡={2}（底栏={3}），从机被挡={4}（底栏={5}），计划/动作={6}；未点击、未初始化。" -f $result.status, $result.health, $result.hostBlocked, $result.hostBottomBar, $result.guestBlocked, $result.guestBottomBar, (@($result.actions) -join ',')) 'STEP'
    }
} catch {
    $exitCode = 1
    if ($null -eq $result) {
        $result = [pscustomobject]@{
            hostHwnd = [long]$hostId; guestHwnd = [long]$guestId; preview = [bool](-not $Confirm)
            success = $false; status = 'error'; reason = [string]$_.Exception.Message
            health = ''; hostHealth = ''; guestHealth = ''
            hostBlocked = $false; guestBlocked = $false; hostDialog = ''; guestDialog = ''
            hostBottomBar = $false; guestBottomBar = $false
            actions = @(); initBothDone = $false; initHostDone = $false; initGuestDone = $false
            hostBlockedAfter = $false; guestBlockedAfter = $false
            currentHostCode = ''; currentHostLabel = ''; currentGuestCode = ''; currentGuestLabel = ''
            updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        }
    }
    Write-V2Log ("解卡入口失败：{0}" -f $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
} finally {
    if ($null -ne $result) {
        try {
            $payload = [pscustomobject]@{
                updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
                module = 'unblock'
                hostHwnd = [long]$result.hostHwnd; guestHwnd = [long]$result.guestHwnd
                preview = [bool]$result.preview
                success = [bool]$result.success
                status = [string]$result.status
                reason = [string]$result.reason
                health = [string]$result.health
                hostHealth = [string]$result.hostHealth; guestHealth = [string]$result.guestHealth
                hostBlocked = [bool]$result.hostBlocked; guestBlocked = [bool]$result.guestBlocked
                hostDialog = [string]$result.hostDialog; guestDialog = [string]$result.guestDialog
                hostBottomBar = [bool]$result.hostBottomBar; guestBottomBar = [bool]$result.guestBottomBar
                actions = @($result.actions)
                initBothDone = [bool]$result.initBothDone
                initHostDone = [bool]$result.initHostDone
                initGuestDone = [bool]$result.initGuestDone
                hostBlockedAfter = [bool]$result.hostBlockedAfter; guestBlockedAfter = [bool]$result.guestBlockedAfter
                currentHostCode = [string]$result.currentHostCode; currentHostLabel = [string]$result.currentHostLabel
                currentGuestCode = [string]$result.currentGuestCode; currentGuestLabel = [string]$result.currentGuestLabel
            }
            Write-V2JsonAtomic -Path (Join-Path (Get-V2UiDir) 'unblock_result.json') -Data $payload
            Write-V2Log ("结果已写入 out\ui\unblock_result.json（status={0}，success={1}）" -f $payload.status, $payload.success)
        } catch { Write-V2Log ("写 unblock_result.json 失败（不影响结果）: {0}" -f $_.Exception.Message) 'WARN' }
    }
    Stop-V2OcrDaemon
}
exit $exitCode
