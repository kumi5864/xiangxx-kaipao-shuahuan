#requires -Version 5.1
# 后台状态监视器（由 UI 启动，不显示窗口）。只读抓图/必要时小区域 OCR，
# 把每个绑定窗口的当前页面状态写进 out\ui\state_<hwnd>.json。
# UI 的定时器只读这些 JSON，不做抓图/OCR。
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [int]$IntervalMs = 1500,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
. (Join-Path $root 'lib\core.ps1')
. (Join-Path $root 'lib\state.ps1')
. (Join-Path $root 'lib\health.ps1')
if ($LogPath) { $script:V2LogFile = $LogPath }

$targets = @()
if ($HostHwnd -match '^\d+$') { $targets += [pscustomobject]@{ Hwnd = [long]$HostHwnd; Role = 'host' } }
if ($GuestHwnd -match '^\d+$') { $targets += [pscustomobject]@{ Hwnd = [long]$GuestHwnd; Role = 'guest' } }
if ($targets.Count -eq 0) { exit 0 }

$uiDir = Get-V2UiDir
$lastSig = @{}
$layout = Get-V2LayoutModel
$lastOcrPaused = $false

while ($true) {
    foreach ($t in $targets) {
        $hwnd = [long]$t.Hwnd
        $now = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        $data = $null
        try {
            $win = Get-V2Window $hwnd
            if (-not ($win.Title -like '*向僵尸开炮*' -or $win.Title -like '*向僵*开炮*')) {
                throw ("窗口标题不是游戏: {0}" -f $win.Title)
            }
            $layout = Get-V2LayoutModel
            $sizeOk = Test-V2WindowSizeOk -Win $win -Layout $layout -Tolerance 6
            $exp = Get-V2WindowExpectedSize -Win $win -Layout $layout
            $ocrPaused = $false
            try { $ocrPaused = Test-V2OcrPaused } catch { $ocrPaused = $false }
            if ($ocrPaused -ne $lastOcrPaused) {
                $lastOcrPaused = $ocrPaused
                if ($LogPath) { Write-V2Log ("巡检 OCR 让位：常驻 OCR {0}" -f $(if ($ocrPaused) { '暂停（自动循环运行中）' } else { '恢复' })) 'INFO' }
            }
            $st = Get-V2PageState -Hwnd $hwnd -AllowOcr:(-not $ocrPaused)
            $data = [pscustomobject]@{
                hwnd = $hwnd; role = [string]$t.Role; updatedAt = $now; exists = $true
                window = [pscustomobject]@{ title = $win.Title; browser = $win.Browser; x = $win.X; y = $win.Y; w = $win.W; h = $win.H }
                target = [pscustomobject]@{ w = $exp.W; h = $exp.H; hostX = $layout.HostX; guestX = $layout.GuestX; y = $layout.HostY }
                sizeOk = $sizeOk
                page = [pscustomobject]@{
                    code = $st.code; label = $st.label; dialog = $st.dialog
                    source = $st.source; evidence = $st.evidence
                    overlaySuspected = $st.overlaySuspected; roomOccupancy = $st.roomOccupancy
                }
            }
        } catch {
            $data = [pscustomobject]@{
                hwnd = $hwnd; role = [string]$t.Role; updatedAt = $now; exists = $false
                window = [pscustomobject]@{ title = ''; browser = ''; x = 0; y = 0; w = 0; h = 0 }
                target = [pscustomobject]@{ w = $layout.TargetW; h = $layout.TargetH; hostX = $layout.HostX; guestX = $layout.GuestX; y = $layout.HostY }
                sizeOk = $false
                page = [pscustomobject]@{ code = 'unknown'; label = '窗口不可用'; dialog = ''; source = 'monitor'; evidence = [string]$_.Exception.Message; overlaySuspected = $false; roomOccupancy = '' }
            }
        }
        try {
            if ($LogPath) {
                $sig = ('{0}|{1}|{2}' -f [bool]$data.exists, $data.sizeOk, $data.page.code + ':' + $data.page.dialog)
                if (-not $lastSig.ContainsKey($hwnd) -or $lastSig[$hwnd] -ne $sig) {
                    Write-V2Log ("状态 {0}({1}): {2} [{3}] sizeOk={4}" -f $t.Role, $hwnd, $data.page.label, $data.page.code, $data.sizeOk) 'INFO'
                    $lastSig[$hwnd] = $sig
                }
            }
        } catch { }
        Write-V2JsonAtomic -Path (Join-Path $uiDir ('state_' + $hwnd + '.json')) -Data $data
    }
    Start-Sleep -Milliseconds $IntervalMs
}
