#requires -Version 5.1
# 刷环辅助 v2 · 最小 UI 入口（WinForms）
# 运行: powershell -NoProfile -STA -ExecutionPolicy Bypass -File ui.ps1
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\counter.ps1')
. (Join-Path $PSScriptRoot 'lib\autoloop.ps1')
. (Join-Path $PSScriptRoot 'ui\UiModel.ps1')
. (Join-Path $PSScriptRoot 'ui\UiWorker.ps1')
. (Join-Path $PSScriptRoot 'ui\UiBindDialog.ps1')
. (Join-Path $PSScriptRoot 'ui\App.ps1')
. (Join-Path $PSScriptRoot 'ui\UiCounterDialog.ps1')

$script:V2UiStartupCleanupInfo = $null
try {
    $script:V2UiStartupCleanupInfo = Invoke-V2UiStartupCleanup
    if ($script:V2UiStartupCleanupInfo -and -not $script:V2UiStartupCleanupInfo.Skipped) {
        Write-Host ("[UI] 已清理上次运行状态，保留单次战斗最长时间 {0} 分钟。" -f $script:V2UiStartupCleanupInfo.PreservedBattleMaxMinutes)
    }
} catch {
    Write-Host ("[UI] 启动清理失败（继续打开 UI）：{0}" -f $_.Exception.Message) -ForegroundColor Yellow
}

Show-UiApp -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
