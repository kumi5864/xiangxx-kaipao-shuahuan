#requires -Version 5.1
# 内部 UI 编排：房主复制邀请码（copy-code -Confirm）成功后，立刻用同一剪贴板
# 让从机进房（join-room -Confirm）。两步各自写日志/步骤上报；任一步失败立即停止。
# 默认不执行（没有 -Confirm 时只打印预览说明）。
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$Confirm,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
$logFile = Start-V2Log -Tag 'copyjoin' -Path $LogPath
Write-V2Log '一条龙：房主复制邀请码 → 从机进房'

if (-not $Confirm) {
    Write-V2Log '只读预览：未执行。加 -Confirm 才会依次运行 copy-code -Confirm、join-room -Confirm。' 'WARN'
    exit 0
}

function Quote-CopyJoinArg([string]$s) {
    if ($s -match '[\s"]') { return ('"' + ($s -replace '"', '\"') + '"') }
    return $s
}

try {
    if ($HostHwnd -notmatch '^\d+$' -or [long]$HostHwnd -le 0) { throw '-HostHwnd 必须是房主窗口的有效 hwnd。' }
    if ($GuestHwnd -notmatch '^\d+$' -or [long]$GuestHwnd -le 0) { throw '-GuestHwnd 必须是从机窗口的有效 hwnd。' }
    $psExe = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }

    # 这是新的一轮两步流程：先清掉 copy_code / join_room 上轮的状态，
    # 之后由现有 copy-code.ps1 / join-room.ps1 自己上报 running/done/failed。
    Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'pending' -Note '一条龙：等待房主复制邀请码'
    Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'pending' -Note '一条龙：等待复制成功后从机进房'

    Write-V2Log '第 1/2 步：房主复制邀请码（copy-code -Confirm）' 'STEP'
    $copyScript = Join-Path $PSScriptRoot 'copy-code.ps1'
    $copyArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Quote-CopyJoinArg $copyScript), '-Confirm', '-HostHwnd', [string]$HostHwnd, '-LogPath', (Quote-CopyJoinArg $logFile))
    $p1 = Start-Process -FilePath $psExe -ArgumentList ($copyArgs -join ' ') -WindowStyle Hidden -PassThru -Wait
    $copyCode = $p1.ExitCode
    if ($null -eq $copyCode) { $copyCode = 1 }
    if ([int]$copyCode -ne 0) {
        Write-V2Log ("复制邀请码失败（copy-code 退出码 {0}）；已停止，不执行从机进房。" -f $copyCode) 'ERROR'
        exit 1
    }
    Write-V2Log '第 1/2 步成功：邀请码已复制到系统剪贴板。' 'OK'

    Write-V2Log '第 2/2 步：从机进房（join-room -Confirm，沿用同一剪贴板）' 'STEP'
    $joinScript = Join-Path $PSScriptRoot 'join-room.ps1'
    $joinArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Quote-CopyJoinArg $joinScript), '-Confirm', '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-CopyJoinArg $logFile))
    $p2 = Start-Process -FilePath $psExe -ArgumentList ($joinArgs -join ' ') -WindowStyle Hidden -PassThru -Wait
    $joinCode = $p2.ExitCode
    if ($null -eq $joinCode) { $joinCode = 1 }
    if ([int]$joinCode -ne 0) {
        Write-V2Log ("从机进房失败（join-room 退出码 {0}）；停止。" -f $joinCode) 'ERROR'
        exit 1
    }
    Write-V2Log '一条龙完成：复制邀请码 + 从机进房都成功。' 'OK'
    exit 0
} catch {
    Write-V2Log ("一条龙失败：{0}" -f $_.Exception.Message) 'ERROR'
    exit 1
}
