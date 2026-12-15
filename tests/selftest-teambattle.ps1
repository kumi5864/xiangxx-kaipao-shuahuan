#requires -Version 5.1
# 上局确认→检测是否开始 编排自测：临时目录放真实 team-battle.ps1 + 真实 core.ps1，
# 用 dummy 子入口替代 team-confirm.ps1 / battle-round.ps1；不碰游戏。
$ErrorActionPreference = 'Stop'
$actualV2 = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path $env:TEMP ('v2-teambattle-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'lib') | Out-Null
Copy-Item -LiteralPath (Join-Path $actualV2 'team-battle.ps1') -Destination (Join-Path $tmp 'team-battle.ps1')
Copy-Item -LiteralPath (Join-Path $actualV2 'lib\core.ps1') -Destination (Join-Path $tmp 'lib\core.ps1')
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
[IO.File]::WriteAllText((Join-Path $tmp 'team-confirm.ps1'), @'
param([string]$HostHwnd='',[string]$GuestHwnd='',[switch]$Confirm,[switch]$Pick,[string]$LogPath='')
Add-Content -LiteralPath (Join-Path $PSScriptRoot 'order.txt') -Value ("team|{0}|{1}|{2}|{3}" -f $HostHwnd,$GuestHwnd,$Confirm.IsPresent,$LogPath)
if ($env:V2_TEST_TEAM_FAIL -eq '1') { exit 1 }
exit 0
'@, $utf8Bom)
[IO.File]::WriteAllText((Join-Path $tmp 'battle-round.ps1'), @'
param([string]$HostHwnd='',[string]$GuestHwnd='',[switch]$Confirm,[switch]$Pick,[string]$LogPath='')
Add-Content -LiteralPath (Join-Path $PSScriptRoot 'order.txt') -Value ("battle|{0}|{1}|{2}|{3}" -f $HostHwnd,$GuestHwnd,$Confirm.IsPresent,$LogPath)
if ($env:V2_TEST_BATTLE_FAIL -eq '1') { exit 1 }
exit 0
'@, $utf8Bom)

$script:pass = 0; $script:fail = 0
function Assert-TB {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function Invoke-TBWrapper {
    param([bool]$Confirm = $true, [string]$LogName = 'worker.log')
    $log = Join-Path $tmp $LogName
    $a = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $tmp 'team-battle.ps1'))
    if ($Confirm) { $a += '-Confirm' }
    $a += @('-HostHwnd', '111', '-GuestHwnd', '222', '-LogPath', $log)
    $p = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $a -PassThru -WindowStyle Hidden
    if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch { }; throw 'team-battle 编排超时' }
    return [pscustomobject]@{ ExitCode = $p.ExitCode; Log = $log }
}
function Get-TBOrder {
    $p = Join-Path $tmp 'order.txt'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    return @(Get-Content -Encoding UTF8 -LiteralPath $p)
}

try {
    Write-Host ''
    Write-Host '=== 上局确认→检测是否开始：顺序 / 成功闸门 / 失败停止 ===' -ForegroundColor Cyan
    $r = Invoke-TBWrapper -Confirm $false -LogName 'preview.log'
    Assert-TB '不加 -Confirm: 不执行任何子入口' ($r.ExitCode -eq 0 -and @(Get-TBOrder).Count -eq 0)

    Remove-Item -LiteralPath (Join-Path $tmp 'order.txt') -Force -ErrorAction SilentlyContinue
    Remove-Item Env:V2_TEST_TEAM_FAIL -ErrorAction SilentlyContinue
    Remove-Item Env:V2_TEST_BATTLE_FAIL -ErrorAction SilentlyContinue
    $r = Invoke-TBWrapper -LogName 'success.log'
    $order = @(Get-TBOrder)
    Assert-TB '成功：先 team 后 battle' ($r.ExitCode -eq 0 -and $order.Count -eq 2 -and $order[0] -like 'team|111|222|True|*' -and $order[1] -like 'battle|111|222|True|*') ("退出码 $($r.ExitCode)，order=$($order -join ' ; ')")
    Assert-TB '成功：两个子入口收到同一个 LogPath' ($order.Count -eq 2 -and $order[0] -like ('*|' + $r.Log) -and $order[1] -like ('*|' + $r.Log))
    $logText = if (Test-Path -LiteralPath $r.Log) { Get-Content -Raw -Encoding UTF8 -LiteralPath $r.Log } else { '' }
    Assert-TB '成功：编排日志包含完成标记' ($logText -like '*一条龙完成*')

    Remove-Item -LiteralPath (Join-Path $tmp 'order.txt') -Force -ErrorAction SilentlyContinue
    $env:V2_TEST_TEAM_FAIL = '1'
    Remove-Item Env:V2_TEST_BATTLE_FAIL -ErrorAction SilentlyContinue
    $r = Invoke-TBWrapper -LogName 'teamfail.log'
    $order = @(Get-TBOrder)
    $logText = if (Test-Path -LiteralPath $r.Log) { Get-Content -Raw -Encoding UTF8 -LiteralPath $r.Log } else { '' }
    Assert-TB 'team-confirm 失败：退出码非 0' ($r.ExitCode -ne 0)
    Assert-TB 'team-confirm 失败：只调用 team，不调用 battle' ($order.Count -eq 1 -and $order[0] -like 'team|*') ("order=$($order -join ' ; ')")
    Assert-TB 'team-confirm 失败：日志明确停止' ($logText -like '*上局队友确认失败*' -or $logText -like '*不调用检测是否开始*')

    Remove-Item -LiteralPath (Join-Path $tmp 'order.txt') -Force -ErrorAction SilentlyContinue
    Remove-Item Env:V2_TEST_TEAM_FAIL -ErrorAction SilentlyContinue
    $env:V2_TEST_BATTLE_FAIL = '1'
    $r = Invoke-TBWrapper -LogName 'battlefail.log'
    $order = @(Get-TBOrder)
    $logText = if (Test-Path -LiteralPath $r.Log) { Get-Content -Raw -Encoding UTF8 -LiteralPath $r.Log } else { '' }
    Assert-TB 'battle-round 失败：退出码非 0' ($r.ExitCode -ne 0)
    Assert-TB 'battle-round 失败：两个子入口都被调用' ($order.Count -eq 2 -and $order[1] -like 'battle|*')
    Assert-TB 'battle-round 失败：日志明确停止' ($logText -like '*检测是否开始失败*')

    Write-Host ''
    if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
    Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
    exit 1
} finally {
    Remove-Item Env:V2_TEST_TEAM_FAIL -ErrorAction SilentlyContinue
    Remove-Item Env:V2_TEST_BATTLE_FAIL -ErrorAction SilentlyContinue
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } } catch { }
}
