#requires -Version 5.1
<#
刷环辅助 v2.2 beta · 锚点档案切换（可选手动入口）
默认 UI 启动时会按屏幕工作区自动选 default-2k / 1920x1080；
只有自动选错、或想强制指定时才需要运行本脚本 / 双击 锚点切换.bat。

用法：
  powershell -NoProfile -ExecutionPolicy Bypass -File switch-anchors.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File switch-anchors.ps1 -Profile auto
  powershell -NoProfile -ExecutionPolicy Bypass -File switch-anchors.ps1 -Profile default-2k
  powershell -NoProfile -ExecutionPolicy Bypass -File switch-anchors.ps1 -Profile 1920x1080
#>
param([string]$Profile = '')

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\anchor-profiles.ps1')

try {
    $running = @(Get-V2ProcessesForRoot -IncludeUi)
    if ($running.Count -gt 0) {
        Write-Host '请先关闭刷环辅助界面和后台任务，再切换锚点档案。' -ForegroundColor Yellow
        foreach ($p in $running) { Write-Host ("  仍在运行: PID {0} {1}" -f $p.ProcessId, $p.Name) }
        exit 2
    }

    $profiles = @(Get-V2AnchorProfileList)
    if ($profiles.Count -eq 0) {
        Write-Host '没有找到锚点档案：config\anchor-profiles\*\profile.json。' -ForegroundColor Red
        exit 1
    }
    $selNow = Get-V2AnchorProfileSelection
    $activeNow = Get-V2ActiveAnchorProfile
    $scaleNow = 0.0
    try { $scaleNow = Get-V2AnchorCurrentLayoutScale } catch { }

    $choice = $Profile
    if (-not $choice) {
        Write-Host ''
        Write-Host '刷环辅助 v2.2 beta · 锚点档案切换' -ForegroundColor Cyan
        Write-Host ("当前 screen 缩放约 {0:F3}；选择模式={1}；当前 active={2}" -f $scaleNow, $selNow.Mode, $(if ($activeNow) { $activeNow.Id } else { '(未记录)' }))
        Write-Host ''
        Write-Host '  1. 自动（推荐，默认按屏幕工作区选最接近的档案）'
        $idx = 2
        foreach ($p in $profiles) {
            Write-Host ("  {0}. {1} ({2}, layoutScale={3:F3})" -f $idx, $p.Name, $p.Id, [double]$p.LayoutScale)
            $idx++
        }
        Write-Host '  0. 退出'
        Write-Host ''
        $n = Read-Host '请输入编号或档案 id'
        if ($n -eq '0' -or -not $n) { exit 0 }
        if ($n -eq '1') { $choice = 'auto' }
        elseif ($n -match '^\d+$') {
            $i = [int]$n - 2
            if ($i -ge 0 -and $i -lt $profiles.Count) { $choice = $profiles[$i].Id } else { Write-Host '编号无效。' -ForegroundColor Red; exit 1 }
        } else { $choice = $n }
    }
    $choice = ([string]$choice).Trim()

    if ($choice -ieq 'auto') {
        Set-V2AnchorProfileSelection -Mode auto
        $sync = Sync-V2AnchorProfile
    } else {
        $prof = Get-V2AnchorProfileById -Id $choice
        if ($null -eq $prof) {
            Write-Host ("找不到锚点档案: {0}。可选: auto, {1}" -f $choice, (($profiles | ForEach-Object { $_.Id }) -join ', ')) -ForegroundColor Red
            exit 1
        }
        Set-V2AnchorProfileSelection -Mode manual -ManualProfile ([string]$prof.Id)
        $sync = Sync-V2AnchorProfile
    }
    if ($sync.Error) { throw $sync.Error }
    Write-Host ''
    Write-Host ("已选择：{0}（{1}）；选择方式={2}；屏幕缩放约 {3:F3}" -f $sync.Active, $sync.SelectedName, $sync.Mode, $sync.LayoutScale) -ForegroundColor Green
    if ($sync.Snapshot) { Write-Host ("已先把当前模板/锚点快照回旧档案：{0}" -f $sync.Snapshot) }
    if ($sync.Changed) { Write-Host ("配置已切换到档案：{0}" -f $sync.Active) -ForegroundColor Green }
    else { Write-Host '当前配置已经是所选档案，无需覆盖。' }
    Write-Host '重新打开刷环辅助界面即可。' -ForegroundColor Cyan
    exit 0
} catch {
    Write-Host ("切换失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}
