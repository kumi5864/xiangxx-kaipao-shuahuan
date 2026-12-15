#requires -Version 5.1
# UI 自测桩：记录主从切换测试按钮传给 swap-test.ps1 的参数，短暂停留后正常退出。
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [string]$LogPath = ''
)
$uiDir = Join-Path $PSScriptRoot 'out\ui'
if (-not (Test-Path -LiteralPath $uiDir)) { New-Item -ItemType Directory -Force -Path $uiDir | Out-Null }
$data = [pscustomobject]@{
    HostHwnd = [string]$HostHwnd
    GuestHwnd = [string]$GuestHwnd
    Confirm = [bool]$Confirm
    LogPath = [string]$LogPath
    StubPid = $PID
}
[IO.File]::WriteAllText((Join-Path $uiDir 'test-swaptest-args.json'), ($data | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))
$sleepMs = 1200
if ($env:V2_UI_TEST_SWAPTEST_SLEEP_MS -match '^\d+$') { $sleepMs = [int]$env:V2_UI_TEST_SWAPTEST_SLEEP_MS }
Start-Sleep -Milliseconds $sleepMs
exit 0
