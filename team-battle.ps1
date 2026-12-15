#requires -Version 5.1
# 内部 UI 编排：上局队友确认（team-confirm -Confirm）成功后，立刻调用
# 现有的检测是否开始（battle-round -Confirm）。两步各自写日志/步骤上报；
# 任一步失败立即停止，不自动做资源互换或重开链（计数器模块后续独立处理）。
# 默认不执行（没有 -Confirm 时只打印预览说明）。
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
$logFile = Start-V2Log -Tag 'teambattle' -Path $LogPath
Write-V2Log '一条龙：上局队友确认 → 检测是否开始（battle-round）'

if (-not $Confirm) {
    Write-V2Log '只读预览：未执行。加 -Confirm 才会依次运行 team-confirm -Confirm、battle-round -Confirm。' 'WARN'
    exit 0
}

function Quote-TeamBattleArg([string]$s) {
    if ($s -match '[\s"]') { return ('"' + ($s -replace '"', '\"') + '"') }
    return $s
}

try {
    if ($HostHwnd -notmatch '^\d+$' -or [long]$HostHwnd -le 0) { throw '-HostHwnd 必须是房主窗口的有效 hwnd。' }
    if ($GuestHwnd -notmatch '^\d+$' -or [long]$GuestHwnd -le 0) { throw '-GuestHwnd 必须是从机窗口的有效 hwnd。' }
    $psExe = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }

    # 新的一轮先清掉两步的旧状态；子入口随后各自上报 running/done/failed。
    Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'pending' -Note '一条龙：等待上局队友确认'
    Report-V2Step -Role 'both' -StepId 'battle_round' -Status 'pending' -Note '一条龙：等待上局队友确认成功后检测是否开始'

    Write-V2Log '第 1/2 步：上局队友确认（team-confirm -Confirm）' 'STEP'
    $teamScript = Join-Path $PSScriptRoot 'team-confirm.ps1'
    $teamArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Quote-TeamBattleArg $teamScript), '-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-TeamBattleArg $logFile))
    $p1 = Start-Process -FilePath $psExe -ArgumentList ($teamArgs -join ' ') -WindowStyle Hidden -PassThru -Wait
    $teamCode = $p1.ExitCode
    if ($null -eq $teamCode) { $teamCode = 1 }
    if ([int]$teamCode -ne 0) {
        Write-V2Log ("上局队友确认失败（team-confirm 退出码 {0}）；已停止，不调用检测是否开始。" -f $teamCode) 'ERROR'
        exit 1
    }
    Write-V2Log '第 1/2 步成功：两个上局队友确认完成，房主房间人数 multi。' 'OK'

    Write-V2Log '第 2/2 步：检测是否开始（battle-round -Confirm）' 'STEP'
    $battleScript = Join-Path $PSScriptRoot 'battle-round.ps1'
    $battleArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Quote-TeamBattleArg $battleScript), '-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-TeamBattleArg $logFile))
    $p2 = Start-Process -FilePath $psExe -ArgumentList ($battleArgs -join ' ') -WindowStyle Hidden -PassThru -Wait
    $battleCode = $p2.ExitCode
    if ($null -eq $battleCode) { $battleCode = 1 }
    if ([int]$battleCode -ne 0) {
        Write-V2Log ("检测是否开始失败（battle-round 退出码 {0}）；一条龙停止。" -f $battleCode) 'ERROR'
        exit 1
    }
    Write-V2Log '一条龙完成：上局队友确认 + 检测是否开始都成功。' 'OK'
    exit 0
} catch {
    Write-V2Log ("一条龙失败：{0}" -f $_.Exception.Message) 'ERROR'
    exit 1
}
