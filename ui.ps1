#requires -Version 5.1
# 刷环辅助 v2 · 最小 UI 入口（WinForms）
# 运行: powershell -NoProfile -STA -ExecutionPolicy Bypass -File ui.ps1
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\anchor-profiles.ps1')
. (Join-Path $PSScriptRoot 'lib\counter.ps1')
. (Join-Path $PSScriptRoot 'lib\autoloop.ps1')
. (Join-Path $PSScriptRoot 'ui\UiModel.ps1')
. (Join-Path $PSScriptRoot 'ui\UiWorker.ps1')
. (Join-Path $PSScriptRoot 'ui\UiBindDialog.ps1')
. (Join-Path $PSScriptRoot 'ui\UiScale.ps1')
. (Join-Path $PSScriptRoot 'ui\App.ps1')
. (Join-Path $PSScriptRoot 'ui\UiCounterDialog.ps1')
. (Join-Path $PSScriptRoot 'lib\template-maint.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\health.ps1')
. (Join-Path $PSScriptRoot 'lib\ai.ps1')
. (Join-Path $PSScriptRoot 'ui\UiTemplateDialog.ps1')
. (Join-Path $PSScriptRoot 'ui\UiAiDialog.ps1')
. (Join-Path $PSScriptRoot 'ui\UiStartupNotice.ps1')

# 单实例：同一个目录只允许一个 UI；避免多个 UI/后台任务同时抓图、互相锁文件。
$script:V2UiMutex = Enter-V2UiSingleInstance
if ($null -eq $script:V2UiMutex) {
    try { [void][System.Windows.Forms.MessageBox]::Show('刷环辅助界面已经在运行。请切换到已打开的窗口；如果窗口找不到，请在任务管理器结束残留的 powershell 进程后再打开。', '刷环辅助') }
    catch { Write-Host '[UI] 已有一个刷环辅助界面在运行，请先关闭它。' -ForegroundColor Yellow }
    exit 2
}
$existingUi = @(Get-V2ProcessesForRoot -IncludeUi | Where-Object { $_.IsUi })
if ($existingUi.Count -gt 0) {
    try { [void][System.Windows.Forms.MessageBox]::Show('检测到旧版本/残留的刷环辅助界面进程正在运行。请先关闭那个窗口（或等它退出）后再打开。', '刷环辅助') }
    catch { Write-Host ('[UI] 检测到已有界面进程: ' + (($existingUi | ForEach-Object { $_.ProcessId }) -join ',')) -ForegroundColor Yellow }
    try { $script:V2UiMutex.ReleaseMutex() } catch { }
    try { $script:V2UiMutex.Dispose() } catch { }
    exit 2
}

$script:V2UiStartupCleanupInfo = $null
try {
    $killed = @(Stop-V2LeftoverProcesses)
    if ($killed.Count -gt 0) { Write-Host ("[UI] 已清理上次残留的后台进程: {0}" -f ($killed -join ',')) }
    $script:V2UiStartupCleanupInfo = Invoke-V2UiStartupCleanup
    if ($script:V2UiStartupCleanupInfo -and -not $script:V2UiStartupCleanupInfo.Skipped) {
        Write-Host ("[UI] 已清理上次运行状态，保留单次战斗最长时间 {0} 分钟。" -f $script:V2UiStartupCleanupInfo.PreservedBattleMaxMinutes)
    }
} catch {
    Write-Host ("[UI] 启动清理失败（继续打开 UI）：{0}" -f $_.Exception.Message) -ForegroundColor Yellow
}

# 锚点档案：按屏幕工作区自动选 default-2k / 1920x1080；手动选择由 锚点切换.bat 写入。
# UI 自测会跳过，避免测试临时副本被自动切换；生产环境可用 V2_SKIP_ANCHOR_SYNC=1 临时跳过。
$script:V2UiAnchorSyncInfo = $null
$script:V2UiAnchorSyncError = ''
try {
    if (-not $env:V2_UI_TEST_DRIVER -and $env:V2_SKIP_ANCHOR_SYNC -ne '1') {
        $script:V2UiAnchorSyncInfo = Sync-V2AnchorProfile
    }
} catch {
    $script:V2UiAnchorSyncError = [string]$_.Exception.Message
    Write-Host ("[UI] 锚点档案自动切换失败（继续使用当前配置）：{0}" -f $script:V2UiAnchorSyncError) -ForegroundColor Yellow
}

try {
    # 首次启动注意事项（勾选永久关闭后保存在 config\ui-prefs.json）；UI 自测通过环境变量跳过。
    Show-UiStartupNotice
    Show-UiApp -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
} finally {
    try { $script:V2UiMutex.ReleaseMutex() } catch { }
    try { $script:V2UiMutex.Dispose() } catch { }
}
