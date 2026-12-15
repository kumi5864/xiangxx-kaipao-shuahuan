#requires -Version 5.1
# 解卡/解挡模块自测：阻挡判定、动作计划（健康优先、底栏可见/不可见）、底栏七宫格模板可见性。
# 解卡动作现在全部走初始化流程（单窗/两窗），不再有裸 F5；测试用 mock 验证调用，不碰真实窗口。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path $env:TEMP ('v2-unblock-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'out\ui') | Out-Null
Add-Type -AssemblyName System.Drawing
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\unblock.ps1')
$script:V2OutDir = Join-Path $tmp 'out'
$script:pass = 0; $script:fail = 0
function Assert-Unblock {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function New-State {
    param([string]$Code, [string]$Dialog = '')
    return [pscustomobject]@{ code = $Code; dialog = $Dialog; label = $Code }
}
try {
    Write-Host ''
    Write-Host '=== 阻挡判定 ===' -ForegroundColor Cyan
    Assert-Unblock 'dialog gift → 被挡' (Test-V2UnblockBlockedState -State (New-State 'dialog' 'gift'))
    Assert-Unblock 'dialog patrol → 被挡' (Test-V2UnblockBlockedState -State (New-State 'dialog' 'patrol'))
    Assert-Unblock 'dialog overlay → 被挡' (Test-V2UnblockBlockedState -State (New-State 'dialog' 'overlay'))
    Assert-Unblock 'dialog chat → 被挡' (Test-V2UnblockBlockedState -State (New-State 'dialog' 'chat'))
    Assert-Unblock 'home → 不被挡' (-not (Test-V2UnblockBlockedState -State (New-State 'home')))
    Assert-Unblock 'dialog network → 不算普通阻挡（先走巡检）' (-not (Test-V2UnblockBlockedState -State (New-State 'dialog' 'network')))
    Assert-Unblock 'dialog kicked → 不算普通阻挡（先走巡检）' (-not (Test-V2UnblockBlockedState -State (New-State 'dialog' 'kicked')))
    Assert-Unblock 'dialog teamInviteHost → 不归解卡（由上局确认处理）' (-not (Test-V2UnblockBlockedState -State (New-State 'dialog' 'teamInviteHost')))
    Assert-Unblock 'dialog teamInviteGuest → 不归解卡' (-not (Test-V2UnblockBlockedState -State (New-State 'dialog' 'teamInviteGuest')))
    Assert-Unblock 'null state → 不被挡' (-not (Test-V2UnblockBlockedState -State $null))

    Write-Host ''
    Write-Host '=== 动作计划 ===' -ForegroundColor Cyan
    $p = Get-V2UnblockPlan -Health 'kicked' -HostBlocked $true -HostBottomBar $true
    Assert-Unblock 'health=kicked 优先：stop_loop' (($p.Actions -join ',') -eq 'stop_loop' -and $p.Stop -and -not $p.Network)
    $p = Get-V2UnblockPlan -Health 'network' -HostBlocked $true -HostBottomBar $true
    Assert-Unblock 'health=network 优先：init_both（不管普通阻挡）' (($p.Actions -join ',') -eq 'init_both' -and $p.Network -and -not $p.Stop)
    $p = Get-V2UnblockPlan -Health 'ok' -HostBlocked $true -HostBottomBar $true
    Assert-Unblock '房主被挡且底栏可见 → battle5_host' (($p.Actions -join ',') -eq 'battle5_host')
    $p = Get-V2UnblockPlan -Health 'ok' -GuestBlocked $true -GuestBottomBar $false
    Assert-Unblock '从机被挡且底栏不可见 → init_guest' (($p.Actions -join ',') -eq 'init_guest')
    $p = Get-V2UnblockPlan -Health 'ok' -HostBlocked $true -HostBottomBar $true -GuestBlocked $true -GuestBottomBar $true
    Assert-Unblock '两窗都被挡且底栏可见 → battle5_host,battle5_guest（固定顺序）' (($p.Actions -join ',') -eq 'battle5_host,battle5_guest')
    $p = Get-V2UnblockPlan -Health 'ok' -HostBlocked $true -HostBottomBar $false -GuestBlocked $true -GuestBottomBar $true
    Assert-Unblock '房主初始化 + 从机底栏 → init_host,battle5_guest' (($p.Actions -join ',') -eq 'init_host,battle5_guest')
    $p = Get-V2UnblockPlan -Health 'ok' -HostBlocked $true -HostBottomBar $false -GuestBlocked $true -GuestBottomBar $false
    Assert-Unblock '两窗底栏都不可见 → init_host,init_guest' (($p.Actions -join ',') -eq 'init_host,init_guest')
    $p = Get-V2UnblockPlan -Health 'ok'
    Assert-Unblock '无阻挡 → 无动作' (@($p.Actions).Count -eq 0 -and -not $p.Stop)

    Write-Host ''
    Write-Host '=== 底栏七宫格模板可见性（真实参考图，只读像素） ===' -ForegroundColor Cyan
    foreach ($case in @(
        @{ File = '_last_reset_main.png'; Expect = $true; Name = '主界面参考：底栏可见' },
        @{ File = '_last_patrol.png'; Expect = $true; Name = '巡逻弹窗参考：底栏仍可见（NCC 达阈值）' },
        @{ File = '_last_r1_host_invite_dialog.png'; Expect = $false; Name = '上局邀请弹窗参考：底栏不可见' }
    )) {
        $path = Join-Path (Split-Path -Parent $v2) ('testbed\out\' + $case.File)
        if (-not (Test-Path -LiteralPath $path)) { Write-Host ("  [SKIP] 缺少 {0}" -f $path) -ForegroundColor Yellow; continue }
        $bmp = [System.Drawing.Bitmap]::FromFile($path)
        try { $vis = Test-V2UnblockBottomBarFromBitmap -Bitmap $bmp } finally { $bmp.Dispose() }
        Assert-Unblock $case.Name ($vis -eq $case.Expect) ("actual=$vis")
    }

    Write-Host ''
    Write-Host '=== 不再有裸 F5：初始化流程调用 ===' -ForegroundColor Cyan
    $src = @(Get-ChildItem -LiteralPath $v2 -Recurse -File | Where-Object { $_.Extension -eq '.ps1' -and $_.FullName -notmatch '\\tests\\' })
    $rawF5 = @($src | Select-String -Pattern '\[V2Win32\]::Key\(0x74\s*,\s*0x3F\)')
    Assert-Unblock '只有 lib\init-module.ps1 里还有原始 F5 按键；其它源码已清零' ($rawF5.Count -eq 1 -and $rawF5[0].Path -like '*\lib\init-module.ps1') ("hits=" + (($rawF5 | ForEach-Object { $_.Path + ':' + $_.LineNumber }) -join ' | '))
    $legacy = @($src | Select-String -Pattern 'Send-V2UnblockF5|Send-V2AutoLoopF5|f5_both|f5_host|f5_guest|f5BothDone')
    Assert-Unblock '源码中不再有 F5 helper/旧动作名' ($legacy.Count -eq 0) ("hits=" + (($legacy | ForEach-Object { $_.Path + ':' + $_.LineNumber }) -join ' | '))

    $script:MockHealth = 'network'; $script:InitBothArgs = $null; $script:InitOneCalls = @()
    function Get-V2HealthPair {
        param([long]$HostHwnd, [long]$GuestHwnd)
        $h = [pscustomobject]@{ Health = [string]$script:MockHealth; Evidence = 'mock' }
        return [pscustomobject]@{ Health = [string]$script:MockHealth; Host = $h; Guest = $h }
    }
    function Initialize-V2All {
        param([long]$HostHwnd, [long]$GuestHwnd)
        $script:InitBothArgs = @([long]$HostHwnd, [long]$GuestHwnd)
    }
    $rPreview = Invoke-V2Unblock -HostHwnd 111 -GuestHwnd 222 -Preview
    Assert-Unblock 'network 只读预览：would_init_both / init_both' ([string]$rPreview.status -eq 'would_init_both' -and (@($rPreview.actions) -join ',') -eq 'init_both')
    $rNet = Invoke-V2Unblock -HostHwnd 111 -GuestHwnd 222 -Preview:$false
    Assert-Unblock 'network 真实分支：调用 Initialize-V2All（两窗），而不是裸 F5' ([string]$rNet.status -eq 'network_reset' -and [bool]$rNet.initBothDone -and [bool]$rNet.initHostDone -and [bool]$rNet.initGuestDone -and (@($rNet.actions) -join ',') -eq 'init_both' -and $null -ne $script:InitBothArgs -and [long]$script:InitBothArgs[0] -eq 111 -and [long]$script:InitBothArgs[1] -eq 222) ("status=$($rNet.status); initBoth=$($rNet.initBothDone); args=$($script:InitBothArgs -join ','); actions=$(@($rNet.actions) -join ',')")

    $script:MockHealth = 'ok'
    function Get-V2UnblockStates {
        param([long]$HostHwnd, [long]$GuestHwnd)
        return [pscustomobject]@{
            Host = [pscustomobject]@{ code = 'dialog'; dialog = 'gift'; label = '礼物' }
            Guest = [pscustomobject]@{ code = 'home'; dialog = ''; label = '主页' }
        }
    }
    function Get-V2Window { param([long]$Hwnd) return [pscustomobject]@{ Hwnd = [long]$Hwnd; Title = 'mock'; Browser = 'mock'; X = 0; Y = 0; W = 740; H = 1308 } }
    function Invoke-V2Grab { param($Win) return [pscustomobject]@{ Bitmap = (New-Object System.Drawing.Bitmap(1, 1)) } }
    function Test-V2UnblockBottomBarFromBitmap { param($Bitmap) return $false }
    function Invoke-V2InitRoleFlow {
        param([long]$Hwnd, [string]$Role, [switch]$OnlyHealth)
        $script:InitOneCalls += [pscustomobject]@{ Hwnd = [long]$Hwnd; Role = [string]$Role; OnlyHealth = [bool]$OnlyHealth }
    }
    function Wait-V2UnblockCleared {
        param([long]$HostHwnd, [long]$GuestHwnd, [int]$TimeoutMs, [int]$PollMs)
        return [pscustomobject]@{ Cleared = $true; HostBlocked = $false; GuestBlocked = $false; States = $null }
    }
    $rOne = Invoke-V2Unblock -HostHwnd 111 -GuestHwnd 222 -Preview:$false
    Assert-Unblock '单窗被挡且底栏不可见：只初始化该窗（host），不初始化从机' ([string]$rOne.status -eq 'resolved' -and [bool]$rOne.initHostDone -and -not [bool]$rOne.initGuestDone -and -not [bool]$rOne.initBothDone -and @($script:InitOneCalls).Count -eq 1 -and [string]$script:InitOneCalls[0].Role -eq 'host' -and [long]$script:InitOneCalls[0].Hwnd -eq 111) ("status=$($rOne.status); calls=" + (@($script:InitOneCalls) | ConvertTo-Json -Compress))

    Write-Host ''
    if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
    Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
    exit 1
} finally {
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } } catch { }
}
