#requires -Version 5.1
<#
刷环辅助 v2 · 独立「巡检」入口（只读，不点击、不 F5）

给定窗口或 bitmap，跑一次 OCR，只判断两种弹窗：
  network = 网络断开/请重新连接
  kicked  = 在其他地方登录/请下线确认
其它情况一律 ok；结果写 out\ui\health_result.json。

示例：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File health.ps1 -HostHwnd 111 -GuestHwnd 222
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File health.ps1 -Hwnd 111
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File health.ps1 -BitmapPath out\some.png
#>
param(
    [string]$Hwnd = '',
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [string]$BitmapPath = '',
    [string]$Role = '',
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\health.ps1')

$logFile = Start-V2Log -Tag 'health' -Path $LogPath
Write-V2Log ("巡检入口（只读 OCR）；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
$exitCode = 0
$payload = $null
try {
    if ($BitmapPath) {
        $full = if ([IO.Path]::IsPathRooted($BitmapPath)) { $BitmapPath } else { Join-Path (Get-Location) $BitmapPath }
        if (-not (Test-Path -LiteralPath $full)) { throw ("找不到 bitmap: {0}" -f $full) }
        $bmp = [System.Drawing.Bitmap]::FromFile($full)
        try {
            $r = Invoke-V2HealthInspectFromBitmap -Bitmap $bmp -Hwnd 0 -Role $Role -Tag 'health_bitmap'
        } finally { $bmp.Dispose() }
        $payload = [pscustomobject]@{
            updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
            module = 'health'; mode = 'bitmap'; health = [string]$r.Health
            bitmapPath = $full; role = [string]$Role; evidence = [string]$r.Evidence
        }
        Write-V2Log ("巡检 bitmap：health={0}；{1}" -f $r.Health, $r.Evidence) $(if ($r.Health -eq 'ok') { 'OK' } else { 'WARN' })
    } elseif ($HostHwnd -or $GuestHwnd) {
        if ($HostHwnd -notmatch '^\d+$' -or [long]$HostHwnd -le 0) { throw '-HostHwnd 无效（必须成对给出两个窗口 hwnd）。' }
        if ($GuestHwnd -notmatch '^\d+$' -or [long]$GuestHwnd -le 0) { throw '-GuestHwnd 无效（必须成对给出两个窗口 hwnd）。' }
        $pair = Get-V2HealthPair -HostHwnd ([long]$HostHwnd) -GuestHwnd ([long]$GuestHwnd)
        $payload = [pscustomobject]@{
            updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
            module = 'health'; mode = 'pair'; health = [string]$pair.Health
            hostHwnd = [long]$HostHwnd; guestHwnd = [long]$GuestHwnd
            host = [pscustomobject]@{ hwnd = [long]$HostHwnd; health = [string]$pair.Host.Health; evidence = [string]$pair.Host.Evidence }
            guest = [pscustomobject]@{ hwnd = [long]$GuestHwnd; health = [string]$pair.Guest.Health; evidence = [string]$pair.Guest.Evidence }
        }
        Write-V2Log ("巡检双窗：health={0}；房主 hwnd={1} => {2}（{3}）；从机 hwnd={4} => {5}（{6}）" -f $pair.Health, $HostHwnd, $pair.Host.Health, $pair.Host.Evidence, $GuestHwnd, $pair.Guest.Health, $pair.Guest.Evidence) $(if ($pair.Health -eq 'ok') { 'OK' } else { 'WARN' })
    } elseif ($Hwnd) {
        if ($Hwnd -notmatch '^\d+$' -or [long]$Hwnd -le 0) { throw '-Hwnd 无效。' }
        $r = Invoke-V2HealthInspect -Hwnd ([long]$Hwnd) -Role $Role -Tag 'health_window'
        $payload = [pscustomobject]@{
            updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
            module = 'health'; mode = 'window'; health = [string]$r.Health
            hwnd = [long]$Hwnd; role = [string]$Role; evidence = [string]$r.Evidence
        }
        Write-V2Log ("巡检窗口 hwnd={0}：health={1}；{2}" -f $Hwnd, $r.Health, $r.Evidence) $(if ($r.Health -eq 'ok') { 'OK' } else { 'WARN' })
    } else {
        throw '需要 -HostHwnd/-GuestHwnd、-Hwnd 或 -BitmapPath。'
    }
    Write-V2JsonAtomic -Path (Join-Path (Get-V2UiDir) 'health_result.json') -Data $payload
    Write-V2Log ("结果已写入 out\ui\health_result.json（health={0}）" -f $payload.health)
} catch {
    $exitCode = 1
    Write-V2Log ("巡检失败：{0}" -f $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
} finally {
    Stop-V2OcrDaemon
}
exit $exitCode
