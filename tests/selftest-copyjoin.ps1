#requires -Version 5.1
# 一条龙编排自测：在临时目录放真实 copy-join.ps1 + 真实 core.ps1，
# 用两个 dummy 子入口替代 copy-code.ps1 / join-room.ps1；不碰游戏、不碰真实剪贴板。
$ErrorActionPreference = 'Stop'
$actualV2 = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path $env:TEMP ('v2-copyjoin-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'lib') | Out-Null
Copy-Item -LiteralPath (Join-Path $actualV2 'copy-join.ps1') -Destination (Join-Path $tmp 'copy-join.ps1')
Copy-Item -LiteralPath (Join-Path $actualV2 'lib\core.ps1') -Destination (Join-Path $tmp 'lib\core.ps1')
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
[IO.File]::WriteAllText((Join-Path $tmp 'copy-code.ps1'), @'
param([string]$HostHwnd='',[switch]$Confirm,[switch]$Pick,[string]$LogPath='')
Add-Content -LiteralPath (Join-Path $PSScriptRoot 'order.txt') -Value ("copy|{0}|{1}|{2}" -f $HostHwnd,$Confirm.IsPresent,$LogPath)
if ($env:V2_TEST_COPY_FAIL -eq '1') { exit 1 }
exit 0
'@, $utf8Bom)
[IO.File]::WriteAllText((Join-Path $tmp 'join-room.ps1'), @'
param([string]$GuestHwnd='',[switch]$Confirm,[switch]$Pick,[string]$LogPath='')
Add-Content -LiteralPath (Join-Path $PSScriptRoot 'order.txt') -Value ("join|{0}|{1}|{2}" -f $GuestHwnd,$Confirm.IsPresent,$LogPath)
if ($env:V2_TEST_JOIN_FAIL -eq '1') { exit 1 }
exit 0
'@, $utf8Bom)

$script:pass = 0; $script:fail = 0
function Assert-CopyJoin {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function Invoke-CopyJoinWrapper {
    param([bool]$Confirm = $true, [string]$HostHwnd = '111', [string]$GuestHwnd = '222', [string]$LogName = 'worker.log')
    $log = Join-Path $tmp $LogName
    $a = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $tmp 'copy-join.ps1'))
    if ($Confirm) { $a += '-Confirm' }
    if ($HostHwnd) { $a += @('-HostHwnd', $HostHwnd) }
    if ($GuestHwnd) { $a += @('-GuestHwnd', $GuestHwnd) }
    $a += @('-LogPath', $log)
    $p = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $a -PassThru -WindowStyle Hidden
    if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch { }; throw 'copy-join 后台编排超时' }
    return [pscustomobject]@{ ExitCode = $p.ExitCode; Log = $log }
}
function Get-OrderLines {
    $p = Join-Path $tmp 'order.txt'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    return @(Get-Content -Encoding UTF8 -LiteralPath $p)
}

try {
    Write-Host ''
    Write-Host '=== 一条龙：顺序 / 成功闸门 / 失败停止 ===' -ForegroundColor Cyan

    $r = Invoke-CopyJoinWrapper -Confirm $false -LogName 'preview.log'
    $order = @(Get-OrderLines)
    Assert-CopyJoin '不加 -Confirm: 不执行任何子入口' ($r.ExitCode -eq 0 -and $order.Count -eq 0)

    Remove-Item -LiteralPath (Join-Path $tmp 'order.txt') -Force -ErrorAction SilentlyContinue
    Remove-Item Env:V2_TEST_COPY_FAIL -ErrorAction SilentlyContinue
    Remove-Item Env:V2_TEST_JOIN_FAIL -ErrorAction SilentlyContinue
    $r = Invoke-CopyJoinWrapper -LogName 'success.log'
    $order = @(Get-OrderLines)
    Assert-CopyJoin '成功：先 copy 后 join' ($r.ExitCode -eq 0 -and $order.Count -eq 2 -and $order[0] -like 'copy|111|True|*' -and $order[1] -like 'join|222|True|*') ("退出码 $($r.ExitCode)，order=$($order -join ' ; ')")
    Assert-CopyJoin '成功：两个子入口收到同一个 LogPath' ($order.Count -eq 2 -and $order[0] -like ('*|' + $r.Log) -and $order[1] -like ('*|' + $r.Log))
    $logText = if (Test-Path -LiteralPath $r.Log) { Get-Content -Raw -Encoding UTF8 -LiteralPath $r.Log } else { '' }
    Assert-CopyJoin '成功：编排日志包含完成标记' ($logText -like '*一条龙完成*')

    Remove-Item -LiteralPath (Join-Path $tmp 'order.txt') -Force -ErrorAction SilentlyContinue
    $env:V2_TEST_COPY_FAIL = '1'
    Remove-Item Env:V2_TEST_JOIN_FAIL -ErrorAction SilentlyContinue
    $r = Invoke-CopyJoinWrapper -LogName 'copyfail.log'
    $order = @(Get-OrderLines)
    $logText = if (Test-Path -LiteralPath $r.Log) { Get-Content -Raw -Encoding UTF8 -LiteralPath $r.Log } else { '' }
    Assert-CopyJoin 'copy-code 失败：退出码非 0' ($r.ExitCode -ne 0)
    Assert-CopyJoin 'copy-code 失败：只调用 copy，not join' ($order.Count -eq 1 -and $order[0] -like 'copy|111|True|*') ("order=$($order -join ' ; ')")
    Assert-CopyJoin 'copy-code 失败：日志明确停止' ($logText -like '*复制邀请码失败*' -or $logText -like '*已停止，不执行从机进房*')

    Remove-Item -LiteralPath (Join-Path $tmp 'order.txt') -Force -ErrorAction SilentlyContinue
    Remove-Item Env:V2_TEST_COPY_FAIL -ErrorAction SilentlyContinue
    $env:V2_TEST_JOIN_FAIL = '1'
    $r = Invoke-CopyJoinWrapper -LogName 'joinfail.log'
    $order = @(Get-OrderLines)
    $logText = if (Test-Path -LiteralPath $r.Log) { Get-Content -Raw -Encoding UTF8 -LiteralPath $r.Log } else { '' }
    Assert-CopyJoin 'join-room 失败：退出码非 0' ($r.ExitCode -ne 0)
    Assert-CopyJoin 'join-room 失败：两个子入口都被调用' ($order.Count -eq 2 -and $order[1] -like 'join|222|True|*')
    Assert-CopyJoin 'join-room 失败：日志明确停止' ($logText -like '*从机进房失败*')

    Write-Host ''
    if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
    Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
    exit 1
} finally {
    Remove-Item Env:V2_TEST_COPY_FAIL -ErrorAction SilentlyContinue
    Remove-Item Env:V2_TEST_JOIN_FAIL -ErrorAction SilentlyContinue
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } } catch { }
}
