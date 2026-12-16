#requires -Version 5.1
<#
刷环辅助 v2 · 主从切换测试入口（仅验证用）

执行一次：交换 host/guest 窗口绑定 + 计数器里的房主/从机票和体力 → 按新角色初始化两个窗口
（初始化流程内部发送 F5/最大化/网页全屏/固定窗口/等加载/主界面就绪）→ 报告切换后角色。
只用于验证主从切换。换角色后 F5 实际就是触发初始化流程，因此这里复用 init-module，而不是裸 F5。

默认只读预览；加 -Confirm 才交换绑定/计数器和初始化。结果写 out\ui\swap_test_result.json。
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
. (Join-Path $PSScriptRoot 'lib\counter.ps1')
. (Join-Path $PSScriptRoot 'lib\autoloop.ps1')
. (Join-Path $PSScriptRoot 'lib\init-module.ps1')
. (Join-Path $PSScriptRoot 'ui\UiModel.ps1')

$logFile = Start-V2Log -Tag 'swaptest' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 主从切换测试；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
Write-V2Log ("日志文件: {0}" -f $logFile)
if (-not $Confirm) { Write-V2Log '只读预览：不交换绑定、不 F5、不等待。加 -Confirm 才执行。' 'WARN' }

$exitCode = 0
$result = [pscustomobject]@{
    preview = [bool](-not $Confirm); success = $false; status = ''; reason = ''
    oldHostHwnd = 0; oldGuestHwnd = 0; newHostHwnd = 0; newGuestHwnd = 0
    f5Sent = $false; homeWait = $false; initUsed = $false; counterSwapped = $false; counterAfter = $null
    updatedAt = ''
}
try {
    if ($HostHwnd -notmatch '^\d+$' -or [long]$HostHwnd -le 0) { throw '-HostHwnd 必须是房主窗口的有效 hwnd。' }
    if ($GuestHwnd -notmatch '^\d+$' -or [long]$GuestHwnd -le 0) { throw '-GuestHwnd 必须是从机窗口的有效 hwnd。' }
    $hostId = [long]$HostHwnd; $guestId = [long]$GuestHwnd
    if ($hostId -eq $guestId) { throw '房主窗口和从机窗口不能是同一个 hwnd。' }
    $hw = Get-V2Window $hostId; $gw = Get-V2Window $guestId
    if (-not ($hw.Title -like '*向僵尸开炮*' -or $hw.Title -like '*向僵*开炮*')) { throw ("房主窗口标题不是《向僵尸开炮》: hwnd={0}" -f $hostId) }
    if (-not ($gw.Title -like '*向僵尸开炮*' -or $gw.Title -like '*向僵*开炮*')) { throw ("从机窗口标题不是《向僵尸开炮》: hwnd={0}" -f $guestId) }
    $result.oldHostHwnd = $hostId; $result.oldGuestHwnd = $guestId
    Write-V2Log ("主从切换测试：当前房主 hwnd={0}，当前从机 hwnd={1}。" -f $hostId, $guestId) 'STEP'
    if (-not $Confirm) {
        $result.status = 'would_swap'
        $result.reason = '预览：真实执行会交换窗口绑定和计数器里的房主/从机票/体力，再按新角色初始化两窗（内部 F5/全屏/固定窗口/等加载/主界面就绪）。'
        $result.newHostHwnd = $guestId; $result.newGuestHwnd = $hostId
        Write-V2Log $result.reason 'WARN'
        return
    }

    $sw = Switch-V2AutoLoopRoles -HostHwnd $hostId -GuestHwnd $guestId -SwapCounter
    $result.newHostHwnd = [long]$sw.NewHostHwnd; $result.newGuestHwnd = [long]$sw.NewGuestHwnd
    $result.counterSwapped = [bool]$sw.CounterSwapped
    $result.counterAfter = $sw.Swap.After
    Write-V2Log ("已交换窗口绑定和计数器：新房主 hwnd={0}（原从机），新从机 hwnd={1}（原房主）；房主票/体力={2}/{3}，从机票/体力={4}/{5}，换主从累计 {6} 次。" -f $result.newHostHwnd, $result.newGuestHwnd, $sw.Swap.After.hostTickets, $sw.Swap.After.hostStamina, $sw.Swap.After.guestTickets, $sw.Swap.After.guestStamina, $sw.Swap.Swaps) 'OK'
    Write-V2Log '开始按新角色初始化两窗（内部 F5/全屏/固定窗口/等加载/主界面就绪）。' 'STEP'
    [void](Invoke-V2AutoLoopInitializeBoth -HostHwnd $result.newHostHwnd -GuestHwnd $result.newGuestHwnd)
    $result.f5Sent = $true
    $result.homeWait = $true
    $result.initUsed = $true
    $result.success = $true
    $result.status = 'swapped'
    $result.reason = ("主从切换测试完成：新房主 hwnd={0}，新从机 hwnd={1}；已交换窗口绑定和计数器票/体力，并完成两窗初始化。" -f $result.newHostHwnd, $result.newGuestHwnd)
    Write-V2Log $result.reason 'OK'
} catch {
    $exitCode = 1
    $result.success = $false
    $result.status = 'failed'
    $result.reason = [string]$_.Exception.Message
    Write-V2Log ("主从切换测试失败：{0}" -f $result.reason) 'ERROR'
} finally {
    $result.updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    try { Write-V2JsonAtomic -Path (Join-Path (Get-V2UiDir) 'swap_test_result.json') -Data $result } catch { }
    Stop-V2OcrDaemon
}
exit $exitCode
