#requires -Version 5.1
# UI 后台进程启动/日志尾读自测：用临时 dummy 脚本，绝不调用真实游戏脚本/窗口。
$ErrorActionPreference = 'Stop'
$actualV2 = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path $env:TEMP ('v2-ui-worker-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
. (Join-Path $actualV2 'lib\core.ps1')
. (Join-Path $actualV2 'ui\UiWorker.ps1')
$script:V2Root = $tmp
$script:V2OutDir = Join-Path $tmp 'out'
New-Item -ItemType Directory -Force -Path (Join-Path $script:V2OutDir 'ui') | Out-Null

$script:pass = 0; $script:fail = 0
function Assert-Worker {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function Write-Dummy([string]$Name, [string]$OutName, [string]$Body) {
    $out = (Join-Path $tmp $OutName).Replace("'", "''")
    $src = @"
$Body
`$__out = '$out'
`$__data = @{}
foreach (`$k in `$PSBoundParameters.Keys) { `$__data[`$k] = `$PSBoundParameters[`$k] }
[IO.File]::WriteAllText(`$__out, (`$__data | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding(`$false)))
"@
    [IO.File]::WriteAllText((Join-Path $tmp $Name), $src, (New-Object System.Text.UTF8Encoding($true)))
}
Write-Dummy 'init.ps1' 'init-args.json' "param([string]`$HostHwnd='',[string]`$GuestHwnd='',[string]`$SingleRole='both',[switch]`$Confirm,[switch]`$RecalibrateOnly,[switch]`$CheckOnly,[switch]`$NoOcr,[string]`$LogPath='')"
Write-Dummy 'create-room.ps1' 'room-args.json' "param([string]`$HostHwnd='',[switch]`$Confirm,[switch]`$Pick,[string]`$LogPath='')"
Write-Dummy 'copy-join.ps1' 'copyjoin-args.json' "param([string]`$HostHwnd='',[string]`$GuestHwnd='',[switch]`$Confirm,[string]`$LogPath='')"
Write-Dummy 'battle-round.ps1' 'battle-args.json' "param([string]`$HostHwnd='',[string]`$GuestHwnd='',[switch]`$Confirm,[switch]`$Pick,[string]`$LogPath='')"
Write-Dummy 'team-confirm.ps1' 'team-args.json' "param([string]`$HostHwnd='',[string]`$GuestHwnd='',[switch]`$Confirm,[switch]`$Pick,[string]`$LogPath='')"
Write-Dummy 'team-battle.ps1' 'teambattle-args.json' "param([string]`$HostHwnd='',[string]`$GuestHwnd='',[switch]`$Confirm,[string]`$LogPath='')"
Write-Dummy 'auto-loop.ps1' 'autoloop-args.json' "param([string]`$HostHwnd='',[string]`$GuestHwnd='',[switch]`$Confirm,[string]`$Limit='',[string]`$LogPath='')"
Write-Dummy 'swap-test.ps1' 'swaptest-args.json' "param([string]`$HostHwnd='',[string]`$GuestHwnd='',[switch]`$Confirm,[string]`$LogPath='')"
Write-Dummy 'state-monitor.ps1' 'monitor-args.json' "param([string]`$HostHwnd='',[string]`$GuestHwnd='',[int]`$IntervalMs=1500,[string]`$LogPath='')"

function Wait-File([string]$p, [int]$TimeoutMs = 8000) {
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ((Get-Date) -lt $deadline) { if (Test-Path -LiteralPath $p) { return $true }; Start-Sleep -Milliseconds 150 }
    return $false
}

Write-Host ''
Write-Host '=== 后台进程参数拼装 ===' -ForegroundColor Cyan
$log = Join-Path $script:V2OutDir 'ui\test-worker.log'
$w = Start-UiWorker -Kind 'init' -HostHwnd 111 -GuestHwnd 222 -Roles @('host', 'guest') -LogPath $log
[void]$w.Process.WaitForExit(8000)
$argsFile = Join-Path $tmp 'init-args.json'
Assert-Worker 'init 双窗口: 进程能启动并退出' ((Wait-File $argsFile) -and $w.Process.HasExited)
$a = Get-Content -Raw -Encoding UTF8 $argsFile | ConvertFrom-Json
Assert-Worker ("init 双窗口参数: Host={0} Guest={1} Confirm={2} 无 SingleRole" -f $a.HostHwnd, $a.GuestHwnd, $a.Confirm.IsPresent) ([string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and $a.Confirm.IsPresent -eq $true -and -not $a.PSObject.Properties['SingleRole'])
Remove-Item -LiteralPath $argsFile -Force

$w = Start-UiWorker -Kind 'init' -HostHwnd 111 -GuestHwnd 222 -Roles @('host') -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File $argsFile)
$a = Get-Content -Raw -Encoding UTF8 $argsFile | ConvertFrom-Json
Assert-Worker ("init 只房主参数: SingleRole={0} Host={1} 无 GuestHwnd" -f $a.SingleRole, $a.HostHwnd) ([string]$a.SingleRole -eq 'host' -and [string]$a.HostHwnd -eq '111' -and -not $a.PSObject.Properties['GuestHwnd'])
Remove-Item -LiteralPath $argsFile -Force

$w = Start-UiWorker -Kind 'recalibrate' -HostHwnd 0 -GuestHwnd 222 -Roles @('guest') -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File $argsFile)
$a = Get-Content -Raw -Encoding UTF8 $argsFile | ConvertFrom-Json
Assert-Worker ("recalibrate 只从机参数: RecalibrateOnly={0} SingleRole={1} Guest={2}" -f $a.RecalibrateOnly.IsPresent, $a.SingleRole, $a.GuestHwnd) ($a.RecalibrateOnly.IsPresent -eq $true -and [string]$a.SingleRole -eq 'guest' -and [string]$a.GuestHwnd -eq '222')
Remove-Item -LiteralPath $argsFile -Force

$w = Start-UiWorker -Kind 'room' -HostHwnd 111 -GuestHwnd 222 -Roles @('host') -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File (Join-Path $tmp 'room-args.json'))
$a = Get-Content -Raw -Encoding UTF8 (Join-Path $tmp 'room-args.json') | ConvertFrom-Json
Assert-Worker ("room 参数: 调用 create-room.ps1 且 Host={0} Confirm={1}" -f $a.HostHwnd, $a.Confirm.IsPresent) ([string]$a.HostHwnd -eq '111' -and $a.Confirm.IsPresent -eq $true)

$w = Start-UiWorker -Kind 'copyjoin' -HostHwnd 111 -GuestHwnd 222 -Roles @('host', 'guest') -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File (Join-Path $tmp 'copyjoin-args.json'))
$a = Get-Content -Raw -Encoding UTF8 (Join-Path $tmp 'copyjoin-args.json') | ConvertFrom-Json
Assert-Worker ("copyjoin 参数: Host={0} Guest={1} Confirm={2} 有 LogPath" -f $a.HostHwnd, $a.GuestHwnd, $a.Confirm.IsPresent) ([string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and $a.Confirm.IsPresent -eq $true -and [string]$a.LogPath -eq $log)
$threw = $false
try { [void](Start-UiWorker -Kind 'copyjoin' -HostHwnd 111 -GuestHwnd 0 -Roles @('host', 'guest') -LogPath $log) } catch { $threw = $true }
Assert-Worker 'copyjoin 缺少从机绑定时拒绝启动' $threw

$w = Start-UiWorker -Kind 'battle' -HostHwnd 111 -GuestHwnd 222 -Roles @('host', 'guest') -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File (Join-Path $tmp 'battle-args.json'))
$a = Get-Content -Raw -Encoding UTF8 (Join-Path $tmp 'battle-args.json') | ConvertFrom-Json
Assert-Worker ("battle 参数: Host={0} Guest={1} Confirm={2} 有 LogPath" -f $a.HostHwnd, $a.GuestHwnd, $a.Confirm.IsPresent) ([string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and $a.Confirm.IsPresent -eq $true -and [string]$a.LogPath -eq $log)
$threw = $false
try { [void](Start-UiWorker -Kind 'battle' -HostHwnd 111 -GuestHwnd 0 -Roles @('host', 'guest') -LogPath $log) } catch { $threw = $true }
Assert-Worker 'battle 缺少从机绑定时拒绝启动' $threw

$w = Start-UiWorker -Kind 'team' -HostHwnd 111 -GuestHwnd 222 -Roles @('host', 'guest') -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File (Join-Path $tmp 'team-args.json'))
$a = Get-Content -Raw -Encoding UTF8 (Join-Path $tmp 'team-args.json') | ConvertFrom-Json
Assert-Worker ("team 参数: Host={0} Guest={1} Confirm={2} 有 LogPath" -f $a.HostHwnd, $a.GuestHwnd, $a.Confirm.IsPresent) ([string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and $a.Confirm.IsPresent -eq $true -and [string]$a.LogPath -eq $log)
$threw = $false
try { [void](Start-UiWorker -Kind 'team' -HostHwnd 111 -GuestHwnd 0 -Roles @('host', 'guest') -LogPath $log) } catch { $threw = $true }
Assert-Worker 'team 缺少从机绑定时拒绝启动' $threw

$w = Start-UiWorker -Kind 'teambattle' -HostHwnd 111 -GuestHwnd 222 -Roles @('host', 'guest') -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File (Join-Path $tmp 'teambattle-args.json'))
$a = Get-Content -Raw -Encoding UTF8 (Join-Path $tmp 'teambattle-args.json') | ConvertFrom-Json
Assert-Worker ("teambattle 参数: Host={0} Guest={1} Confirm={2}" -f $a.HostHwnd, $a.GuestHwnd, $a.Confirm.IsPresent) ([string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and $a.Confirm.IsPresent -eq $true -and [string]$a.LogPath -eq $log)

$w = Start-UiWorker -Kind 'autoloop' -HostHwnd 111 -GuestHwnd 222 -Roles @('host', 'guest') -Limit '5' -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File (Join-Path $tmp 'autoloop-args.json'))
$a = Get-Content -Raw -Encoding UTF8 (Join-Path $tmp 'autoloop-args.json') | ConvertFrom-Json
Assert-Worker ("autoloop 参数: Host={0} Guest={1} Confirm={2} Limit={3}" -f $a.HostHwnd, $a.GuestHwnd, $a.Confirm.IsPresent, $a.Limit) ([string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and $a.Confirm.IsPresent -eq $true -and [string]$a.Limit -eq '5' -and [string]$a.LogPath -eq $log)
$threw = $false
try { [void](Start-UiWorker -Kind 'autoloop' -HostHwnd 111 -GuestHwnd 0 -Roles @('host', 'guest') -LogPath $log) } catch { $threw = $true }
Assert-Worker 'autoloop 缺少从机绑定时拒绝启动' $threw

$w = Start-UiWorker -Kind 'swaptest' -HostHwnd 111 -GuestHwnd 222 -Roles @('host', 'guest') -LogPath $log
[void]$w.Process.WaitForExit(8000); [void](Wait-File (Join-Path $tmp 'swaptest-args.json'))
$a = Get-Content -Raw -Encoding UTF8 (Join-Path $tmp 'swaptest-args.json') | ConvertFrom-Json
Assert-Worker ("swaptest 参数: Host={0} Guest={1} Confirm={2}" -f $a.HostHwnd, $a.GuestHwnd, $a.Confirm.IsPresent) ([string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and $a.Confirm.IsPresent -eq $true -and [string]$a.LogPath -eq $log)
$threw = $false
try { [void](Start-UiWorker -Kind 'swaptest' -HostHwnd 111 -GuestHwnd 0 -Roles @('host', 'guest') -LogPath $log) } catch { $threw = $true }
Assert-Worker 'swaptest 缺少从机绑定时拒绝启动' $threw

Write-Host ''
Write-Host '=== 日志尾读 ===' -ForegroundColor Cyan
[IO.File]::WriteAllLines($log, @('line-1', 'line-2'), (New-Object System.Text.UTF8Encoding($false)))
$seen = 0
$lines = @(Read-UiLogTail -Path $log -Seen ([ref]$seen))
Assert-Worker ("首次读到 2 行（实际 {0}，seen={1}）" -f $lines.Count, $seen) ($lines.Count -eq 2 -and $seen -eq 2)
$lines = @(Read-UiLogTail -Path $log -Seen ([ref]$seen))
Assert-Worker ("没有新行时不重复（实际 {0} 行）" -f $lines.Count) ($lines.Count -eq 0)
Add-Content -LiteralPath $log -Value 'line-3' -Encoding UTF8
$lines = @(Read-UiLogTail -Path $log -Seen ([ref]$seen))
Assert-Worker ("追加后只读到新行（实际 {0} 行，内容 {1}）" -f $lines.Count, ($lines -join '|')) ($lines.Count -eq 1 -and $lines[0] -eq 'line-3')

Write-Host ''
Write-Host '=== 状态监视器启动 ===' -ForegroundColor Cyan
$mon = Start-UiMonitor -HostHwnd 111 -GuestHwnd 0 -IntervalMs 100
[void](Wait-File (Join-Path $tmp 'monitor-args.json'))
$ma = Get-Content -Raw -Encoding UTF8 (Join-Path $tmp 'monitor-args.json') | ConvertFrom-Json
Assert-Worker ("monitor 参数: Host={0} Guest 不传 / Interval={1}" -f $ma.HostHwnd, $ma.IntervalMs) ([string]$ma.HostHwnd -eq '111' -and -not $ma.PSObject.Properties['GuestHwnd'])
Stop-UiProcessSafe -Process $mon

Write-Host ''
Write-Host '=== 中断：终止整棵进程树 ===' -ForegroundColor Cyan
$treeScript = Join-Path $tmp 'tree-spawn.ps1'
$childPidFile = Join-Path $tmp 'tree-child.pid'
$treeSrc = @'
$f = Join-Path $PSScriptRoot 'tree-child.pid'
$p = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoProfile','-Command','Start-Sleep -Seconds 60') -WindowStyle Hidden -PassThru
[IO.File]::WriteAllText($f, [string]$p.Id)
Start-Sleep -Seconds 60
'@
[IO.File]::WriteAllText($treeScript, $treeSrc, (New-Object System.Text.UTF8Encoding($true)))
$treeProc = $null; $childPid = 0
try {
    $treeProc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Quote-UiArg $treeScript)) -WindowStyle Hidden -PassThru
    [void](Wait-File $childPidFile 8000)
    $okFile = Test-Path -LiteralPath $childPidFile
    if ($okFile) { $childPid = [int](Get-Content -Raw -Encoding UTF8 -LiteralPath $childPidFile) }
    $rootAlive = $false; $childAlive = $false
    if ($null -ne $treeProc) { try { $rootAlive = -not $treeProc.HasExited } catch { } }
    if ($childPid -gt 0) { try { $childAlive = $null -ne (Get-Process -Id $childPid -ErrorAction SilentlyContinue) } catch { } }
    Assert-Worker ("中断前 root/child 进程都在（root={0}, child={1}）" -f $(if ($null -ne $treeProc) { $treeProc.Id } else { 0 }), $childPid) ($rootAlive -and $childAlive)
    if ($null -ne $treeProc) { Stop-UiProcessTree -Process $treeProc }
    $deadline = (Get-Date).AddSeconds(5)
    do {
        $rAlive = $false; $cAlive = $false
        if ($null -ne $treeProc) { try { $rAlive = -not $treeProc.HasExited } catch { $rAlive = $false } }
        if ($childPid -gt 0) { try { $cAlive = $null -ne (Get-Process -Id $childPid -ErrorAction SilentlyContinue) } catch { $cAlive = $false } }
        if (-not $rAlive -and -not $cAlive) { break }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    Assert-Worker '中断后 root 与 child 都已退出' (-not $rAlive -and -not $cAlive) ("rootAlive=$rAlive childAlive=$cAlive childPid=$childPid")
} finally {
    if ($null -ne $treeProc) { try { if (-not $treeProc.HasExited) { Stop-UiProcessTree -Process $treeProc } } catch { }; try { $treeProc.Dispose() } catch { } }
    if ($childPid -gt 0) { try { $cp = Get-Process -Id $childPid -ErrorAction SilentlyContinue; if ($null -ne $cp) { Stop-Process -Id $childPid -Force -ErrorAction SilentlyContinue } } catch { } }
}

Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
