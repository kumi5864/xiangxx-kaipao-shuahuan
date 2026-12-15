#requires -Version 5.1
# UI 自测桩：记录 UI 传参、写循环进度上下文；默认长时间停留并派生子进程，供“中断”测试。
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [string]$Limit = '',
    [string]$LogPath = ''
)
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\counter.ps1')
. (Join-Path $PSScriptRoot 'lib\autoloop.ps1')
$uiDir = Join-Path $PSScriptRoot 'out\ui'
if (-not (Test-Path -LiteralPath $uiDir)) { New-Item -ItemType Directory -Force -Path $uiDir | Out-Null }
$data = [pscustomobject]@{
    HostHwnd = [string]$HostHwnd
    GuestHwnd = [string]$GuestHwnd
    Confirm = [bool]$Confirm
    Limit = [string]$Limit
    LogPath = [string]$LogPath
    StubPid = $PID
}
[IO.File]::WriteAllText((Join-Path $uiDir 'test-autoloop-args.json'), ($data | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))
$state = Get-V2CounterState
$settings = Get-V2AutoLoopSettings
$limitOverrideText = [string]$Limit
$limit = Get-V2AutoLoopLimit -State $state -AllowSwap ([bool]$settings.AllowSwap)
if ($limitOverrideText -match '^\d+$') { $limit = [int]$limitOverrideText }
$ctx = New-V2AutoLoopProgressContext -HostHwnd ([long]$HostHwnd) -GuestHwnd ([long]$GuestHwnd) -AllowSwap ([bool]$settings.AllowSwap) -StartGames ([int]$state.gamesStarted) -Limit $limit -StartStage 'create_room' -StartStageLabel 'UI自测起点' -Status 'running' -Reason 'UI 自测桩'
Write-V2AutoLoopProgress -Context $ctx | Out-Null
if ([string]$env:V2_UI_TEST_AUTOLOOP_SPAWN_CHILD -eq '1') {
    $child = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoProfile', '-Command', ('Start-Sleep -Seconds 60 # ' + $PSScriptRoot)) -WindowStyle Hidden -PassThru
    [IO.File]::WriteAllText((Join-Path $uiDir 'test-autoloop-child.pid'), [string]$child.Id, (New-Object System.Text.UTF8Encoding($false)))
}
$sleepMs = 60000
if ($env:V2_UI_TEST_AUTOLOOP_SLEEP_MS -match '^\d+$') { $sleepMs = [int]$env:V2_UI_TEST_AUTOLOOP_SLEEP_MS }
Start-Sleep -Milliseconds $sleepMs
try {
    $ctx | Add-Member -NotePropertyName running -NotePropertyValue $false -Force
    $ctx | Add-Member -NotePropertyName status -NotePropertyValue 'test_complete' -Force
    $ctx | Add-Member -NotePropertyName reason -NotePropertyValue 'UI 自测桩正常退出' -Force
    Write-V2AutoLoopProgress -Context $ctx | Out-Null
} catch { }
exit 0
