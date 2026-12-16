#requires -Version 5.1
<#
刷环辅助 v2 · AI 只读诊断入口（命令行）
默认：打包现场（截图/OCR/状态/日志/模板诊断）；如果 config\ai.json 已配置接口，则调用 AI 生成建议。
只读，不点击游戏、不改配置、不绕过硬规则。

示例：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File ai-diagnose.ps1 -HostHwnd 111 -GuestHwnd 222
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File ai-diagnose.ps1 -NoApi
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File ai-diagnose.ps1 -TestConnection
#>
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [switch]$NoApi,
    [switch]$TestConnection
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\health.ps1')
. (Join-Path $PSScriptRoot 'lib\template-maint.ps1')
. (Join-Path $PSScriptRoot 'lib\ai.ps1')

$exitCode = 0
try {
    if ($TestConnection) {
        $cfg = Get-V2AiConfig
        $t = Test-V2AiConnection -Config $cfg
        if ($t.Ok) { Write-Host ("AI 连接成功：{0}" -f ([string]$t.Answer).Trim()) -ForegroundColor Green }
        else { Write-Host ("AI 连接失败：{0}" -f $t.Error) -ForegroundColor Red; $exitCode = 1 }
    } else {
        $h = 0; $g = 0
        if ($HostHwnd -match '^\d+$') { $h = [long]$HostHwnd }
        if ($GuestHwnd -match '^\d+$') { $g = [long]$GuestHwnd }
        $r = Invoke-V2AiDiagnose -HostHwnd $h -GuestHwnd $g -NoApi:$NoApi
        if ($r.sceneDir) { Write-Host ("诊断包：{0}" -f $r.sceneDir) }
        if ($r.ok -and $r.answer) { Write-Host ("`n{0}" -f $r.answer) }
        if ($r.error) { Write-Host ("`n{0}" -f $r.error) -ForegroundColor Yellow }
        if (-not $r.ok -and -not $r.error) { $exitCode = 1 }
        if ($NoApi -and $r.ok) { $exitCode = 0 }
        elseif (-not $r.ok) { $exitCode = 1 }
    }
} catch {
    Write-Host ("失败：{0}" -f $_.Exception.Message) -ForegroundColor Red
    $exitCode = 1
} finally {
    try { Stop-V2OcrDaemon } catch { }
}
exit $exitCode
