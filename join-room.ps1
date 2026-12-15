#requires -Version 5.1
<#
刷环辅助 v2 · 从机进房入口（可先回主界面 → 聊天气泡 → 招募 → 邀请码 → 输入框 → 房间）

默认只读预览：不点击、不发送 Ctrl+V；只读剪贴板并报告计划。
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File join-room.ps1 -GuestHwnd 123456
真实进房（必须 STA；剪贴板里要有 8 位邀请码）：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File join-room.ps1 -Confirm -GuestHwnd 123456
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File join-room.ps1 -Confirm -Pick

结果写入 out\ui\joinroom_result.json。
已在房间：跳过并成功返回；已在聊天：跳过聊天气泡；已在招募频道：跳过招募。
基地或其它仍显示底栏的页面：先点底栏「战斗」并像素确认回 home，再走原流程；只有回不来才 not_ready。
主界面/聊天/招募频道/房间/可经底栏回主界面的页面以外的页面：not_ready，不点击。
#>
param(
    [Alias('Hwnd')]
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [switch]$Pick,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\joinroom.ps1')

$logFile = Start-V2Log -Tag 'joinroom' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 从机进房启动；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
Write-V2Log ("日志文件: {0}" -f $logFile)
if (-not $Confirm) { Write-V2Log '只读预览模式：不点击、不发送 Ctrl+V；只读剪贴板。加 -Confirm 才真实进房。' 'WARN' }
else { Write-V2Log '真实执行模式：会依次点击 气泡→招募→邀请码→输入框→蓝确定→黄确认。' 'WARN' }

$exitCode = 0
$result = $null
try {
    $dpi = Test-V2DpiGate
    if (-not $dpi.Ok) { throw $dpi.Message }
    Write-V2Log $dpi.Message 'OK'
    $guestId = 0
    if ($GuestHwnd -ne '') {
        if ($GuestHwnd -notmatch '^\d+$') { throw ("-GuestHwnd 不是数字: {0}" -f $GuestHwnd) }
        $guestId = [long]$GuestHwnd
    }
    $win = $null
    if ($guestId -gt 0) {
        $win = Get-V2Window $guestId
    } else {
        $wins = @(Get-V2GameWindows)
        Write-V2Log ("当前可见游戏窗口 {0} 个：" -f $wins.Count)
        foreach ($w in $wins) { Write-V2Log ("  hwnd={0}  {1}  {2}x{3}  {4}" -f $w.Hwnd, $w.Browser, $w.W, $w.H, $w.Title) }
        if ($wins.Count -eq 1) {
            $win = $wins[0]; $guestId = [long]$win.Hwnd
            Write-V2Log ("只发现一个游戏窗口，按从机使用：hwnd={0}" -f $guestId) 'WARN'
        } elseif ($Confirm -or $Pick) {
            $win = Select-V2Window -Prompt '请选择【从机】窗口'
            $guestId = [long]$win.Hwnd
        } else {
            throw '请用 -GuestHwnd 指定从机窗口 hwnd（或加 -Pick 点选）。'
        }
    }
    if ($null -eq $win) { $win = Get-V2Window $guestId }
    if (-not ($win.Title -like '*向僵尸开炮*' -or $win.Title -like '*向僵*开炮*')) {
        throw ("窗口标题不是《向僵尸开炮》: hwnd={0} title={1}" -f $guestId, $win.Title)
    }
    $win = Get-V2Window $guestId
    Write-V2Log ("从机窗口：hwnd={0} {1} @({2},{3}) {4}x{5}，标题={6}" -f $win.Hwnd, $win.Browser, $win.X, $win.Y, $win.W, $win.H, $win.Title) 'OK'
    if ($Confirm) { Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'running' -Note '开始从机进房：检查剪贴板与当前页面' }
    try {
        $result = Invoke-V2JoinRoom -Hwnd $guestId -Preview:(-not $Confirm)
    } catch {
        if ($Confirm) { Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'failed' -Note ([string]$_.Exception.Message) }
        throw
    }
    if ($null -eq $result) { throw '进房模块没有返回结果。' }
    if ($Confirm) {
        if ($result.success) {
            Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'done' -Note $(if ($result.status -eq 'already_in_room') { "已经在房间，跳过进房（房间码 $($result.roomCode)）" } else { "进房成功（房间码 $($result.roomCode)）" })
            Write-V2Log ("进房完成：status={0}，房间码={1}，当前页面={2}（{3}）；实际执行步骤={4}" -f $result.status, $result.roomCode, $result.currentLabel, $(if ($result.currentState) { $result.currentState.code } else { '' }), (@($result.steps) -join '→')) 'OK'
        } else {
            Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'failed' -Note ([string]$result.reason)
            $exitCode = 1
            Write-V2Log ("进房失败：status={0}，原因={1}，当前页面={2}" -f $result.status, $result.reason, $result.currentLabel) 'ERROR'
        }
    } else {
        if ($result.status -eq 'failed') { $exitCode = 1; Write-V2Log ("只读预览发现问题：{0}" -f $result.reason) 'ERROR' }
        elseif ($result.status -eq 'not_ready') { Write-V2Log ("只读预览：{0}" -f $result.reason) 'WARN' }
        elseif ($result.status -eq 'would_join') { Write-V2Log ("只读预览：已具备进房条件，计划步骤={0}" -f (@($result.steps) -join '→')) 'OK' }
        elseif ($result.status -eq 'already_in_room') { Write-V2Log ("只读预览：已经在房间页，实际执行会跳过所有步骤；房间码={0}" -f $result.roomCode) 'OK' }
        else { Write-V2Log ("只读预览：status={0}" -f $result.status) }
    }
} catch {
    $exitCode = 1
    if ($Confirm) { try { Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'failed' -Note ([string]$_.Exception.Message) } catch { } }
    if ($null -eq $result) {
        $result = [pscustomobject]@{
            hwnd = 0; preview = [bool](-not $Confirm); startedFrom = ''; initialLabel = ''
            clipboardCode = ''; success = $false; status = 'error'; roomCode = ''
            currentState = $null; currentLabel = ''; steps = @(); reason = [string]$_.Exception.Message
        }
    }
    Write-V2Log ("失败：{0}" -f $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
} finally {
    if ($null -ne $result) {
        try {
            $payload = [pscustomobject]@{
                updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
                module = 'joinroom'
                hwnd = [long]$result.hwnd
                preview = [bool]$result.preview
                success = [bool]$result.success
                status = [string]$result.status
                startedFrom = [string]$result.startedFrom
                initialLabel = [string]$result.initialLabel
                clipboardCode = [string]$result.clipboardCode
                roomCode = [string]$result.roomCode
                steps = @($result.steps)
                currentLabel = [string]$result.currentLabel
                currentCode = $(if ($null -ne $result.currentState) { [string]$result.currentState.code } else { '' })
                reason = [string]$result.reason
            }
            Write-V2JsonAtomic -Path (Join-Path (Get-V2UiDir) 'joinroom_result.json') -Data $payload
            Write-V2Log ("结果已写入 out\ui\joinroom_result.json（status={0}，success={1}）" -f $payload.status, $payload.success)
        } catch { Write-V2Log ("写 joinroom_result.json 失败（不影响结果）: {0}" -f $_.Exception.Message) 'WARN' }
    }
    Stop-V2OcrDaemon
}
exit $exitCode
