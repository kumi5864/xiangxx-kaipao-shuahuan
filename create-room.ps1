#requires -Version 5.1
<#
刷环辅助 v2 · 房主建房入口（只处理房主窗口）

默认只读预览；加 -Confirm 才点击游戏：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File create-room.ps1 -HostHwnd 123456
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File create-room.ps1 -Confirm -HostHwnd 123456
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File create-room.ps1 -Confirm -Pick

入口状态：主界面/基地页 → 建房；已在房间 → 跳过建房并返回房间状态；
其他页面（战斗/结算/对话框/加载中/历练大厅等）→ 报错，不盲点。
日志默认 out\logs\room_*.log，每行带毫秒时间戳；-LogPath 可让 UI 指定。
#>
param(
    [string]$HostHwnd = '',
    [switch]$Confirm,
    [switch]$Pick,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\room.ps1')

$logFile = Start-V2Log -Tag 'room' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 房主建房启动；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
Write-V2Log ("日志文件: {0}" -f $logFile)
if (-not $Confirm) { Write-V2Log '只读预览模式：不点击、不发送按键。加 -Confirm 才真实建房。' 'WARN' }
else { Write-V2Log '真实执行模式：会点击 基地 → 历练大厅 → 寰球救援挑战。' 'WARN' }

$exitCode = 0
try {
    $dpi = Test-V2DpiGate
    if (-not $dpi.Ok) { throw $dpi.Message }
    Write-V2Log $dpi.Message 'OK'
    $hostId = 0
    if ($HostHwnd -ne '') {
        if ($HostHwnd -notmatch '^\d+$') { throw ("-HostHwnd 不是数字: {0}" -f $HostHwnd) }
        $hostId = [long]$HostHwnd
    }
    $win = $null
    if ($hostId -gt 0) {
        $win = Get-V2Window $hostId
    } else {
        $wins = @(Get-V2GameWindows)
        Write-V2Log ("当前可见游戏窗口 {0} 个：" -f $wins.Count)
        foreach ($w in $wins) { Write-V2Log ("  hwnd={0}  {1}  {2}x{3}  {4}" -f $w.Hwnd, $w.Browser, $w.W, $w.H, $w.Title) }
        if ($wins.Count -eq 1) {
            $win = $wins[0]; $hostId = [long]$win.Hwnd
            Write-V2Log ("只发现一个游戏窗口，按房主使用：hwnd={0}" -f $hostId) 'WARN'
        } elseif ($Confirm -or $Pick) {
            $win = Select-V2Window -Prompt '请选择【房主】窗口'
            $hostId = [long]$win.Hwnd
        } else {
            throw '请用 -HostHwnd 指定房主窗口 hwnd（或加 -Pick 点选）。'
        }
    }
    if ($null -eq $win) { $win = Get-V2Window $hostId }
    if (-not ($win.Title -like '*向僵尸开炮*' -or $win.Title -like '*向僵*开炮*')) {
        throw ("窗口标题不是《向僵尸开炮》: hwnd={0} title={1}" -f $hostId, $win.Title)
    }
    $win = Get-V2Window $hostId
    Write-V2Log ("房主窗口：hwnd={0} {1} @({2},{3}) {4}x{5}，标题={6}" -f $win.Hwnd, $win.Browser, $win.X, $win.Y, $win.W, $win.H, $win.Title) 'OK'
    if ($Confirm) {
        Report-V2Step -Role 'host' -StepId 'create_room' -Status 'running' -Note '开始房主建房：检查当前页面'
    }
    try {
        $r = Invoke-V2CreateRoom -HostHwnd $hostId -Preview:(-not $Confirm)
    } catch {
        if ($Confirm) { Report-V2Step -Role 'host' -StepId 'create_room' -Status 'failed' -Note ([string]$_.Exception.Message) }
        throw
    }
    try {
        Write-V2JsonAtomic -Path (Join-Path (Get-V2UiDir) 'room_result.json') -Data ([pscustomobject]@{
            updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
            hostHwnd = $hostId
            startedFrom = $r.StartedFrom
            created = $r.Created
            preview = $r.Preview
            finalState = $(if ($r.FinalState) { $r.FinalState.code } else { '' })
            finalLabel = $(if ($r.FinalState) { $r.FinalState.label } else { '' })
            roomOccupancy = $r.RoomOccupancy
            steps = @($r.Steps)
        })
    } catch { Write-V2Log ("写 room_result.json 失败（不影响结果）: {0}" -f $_.Exception.Message) 'WARN' }
    if (-not $Confirm) {
        Write-V2Log ("只读预览：入口={0}，最终状态={1}，房间人数={2}" -f $r.StartedFrom, $(if ($r.FinalState) { $r.FinalState.code } else { '未变化' }), $r.RoomOccupancy)
        Write-V2Log '只读预览完成。' 'OK'
    } else {
        Report-V2Step -Role 'host' -StepId 'create_room' -Status 'done' -Note $(if ($r.Created) { '建房完成，已进入房间' } else { '已经在房间页，跳过建房' })
        Write-V2Log ("完成：入口={0}，新建房间={1}，最终状态={2}，房间人数={3}" -f $r.StartedFrom, $r.Created, $(if ($r.FinalState) { $r.FinalState.code } else { '' }), $r.RoomOccupancy) 'OK'
    }
} catch {
    $exitCode = 1
    if ($Confirm) { try { Report-V2Step -Role 'host' -StepId 'create_room' -Status 'failed' -Note ([string]$_.Exception.Message) } catch { } }
    Write-V2Log ("失败：{0}" -f $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
} finally {
    Stop-V2OcrDaemon
}
exit $exitCode
