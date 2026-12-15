# ============================================================
# v2 / health.ps1
# 独立「巡检」模块：给定窗口或 bitmap 跑一次 OCR，只判断两种掉线弹窗：
#   network = 网络断开 / 请重新连接
#   kicked  = 在其他地方登录 / 请下线确认
# 找不到这两种 → ok；其它弹窗不判为异常。
# 调用方规则（由调用方执行）：
#   network → 调用方按初始化流程复位（不要裸 F5）；kicked → 整个循环立刻停止。
# 另含自动循环期间的 OCR 让位控制文件 out\ui\ocr_pause.json：
#   auto-loop 持有期间，UI 的 state-monitor 只做像素检查、不做常驻 OCR；
#   自动循环退出或进程消失后自动恢复 OCR。
# 依赖 core.ps1 + state.ps1（OCR 区域/daemon）。
# ============================================================
$script:V2HealthKickedRegex = '在其他地方登录|在其它地方登录|请下线确认|请下线确'
$script:V2HealthNetworkRegex = '网络断开|请重新连接|重新连接'
$script:V2HealthPauseFileName = 'ocr_pause.json'

function Get-V2HealthFromOcrBoxes {
    param($Boxes)
    $all = (@($Boxes) | ForEach-Object { [string]$_.Norm }) -join '|'
    if ($all -match $script:V2HealthKickedRegex) {
        return [pscustomobject]@{
            Health = 'kicked'; Status = 'kicked'
            Evidence = '在其他地方登录/请下线确认'
            MatchedText = $all
        }
    }
    if ($all -match $script:V2HealthNetworkRegex) {
        return [pscustomobject]@{
            Health = 'network'; Status = 'network'
            Evidence = '网络断开/请重新连接'
            MatchedText = $all
        }
    }
    return [pscustomobject]@{
        Health = 'ok'; Status = 'ok'
        Evidence = '未发现掉线/异地登录弹窗'
        MatchedText = $all
    }
}

function Invoke-V2HealthInspectFromBitmap {
    param(
        $Bitmap,
        [long]$Hwnd = 0,
        [string]$Role = '',
        [string]$Tag = 'health',
        $Region = $null
    )
    $stateCfg = Get-V2StateConfig
    if ($null -eq $Region) { $Region = $stateCfg.ocrRegion }
    $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $Bitmap -Hwnd $Hwnd -Tag $Tag -Region $Region)
    $r = Get-V2HealthFromOcrBoxes -Boxes $boxes
    return [pscustomobject]@{
        Health = [string]$r.Health; Status = [string]$r.Status
        Evidence = [string]$r.Evidence; MatchedText = [string]$r.MatchedText
        Hwnd = [long]$Hwnd; Role = [string]$Role
        CheckedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        Boxes = $boxes; Region = $Region
    }
}

function Invoke-V2HealthInspect {
    param([long]$Hwnd, [string]$Role = '', [string]$Tag = 'health')
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        return (Invoke-V2HealthInspectFromBitmap -Bitmap $grab.Bitmap -Hwnd $Hwnd -Role $Role -Tag $Tag)
    } finally { $grab.Bitmap.Dispose() }
}

function Get-V2HealthPair {
    param([long]$HostHwnd, [long]$GuestHwnd)
    $h = Invoke-V2HealthInspect -Hwnd $HostHwnd -Role 'host' -Tag 'health_host'
    $g = Invoke-V2HealthInspect -Hwnd $GuestHwnd -Role 'guest' -Tag 'health_guest'
    $combined = 'ok'
    if ($h.Health -eq 'kicked' -or $g.Health -eq 'kicked') { $combined = 'kicked' }
    elseif ($h.Health -eq 'network' -or $g.Health -eq 'network') { $combined = 'network' }
    return [pscustomobject]@{
        Health = $combined; Status = $combined
        Host = $h; Guest = $g
        CheckedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
}

function Get-V2OcrPausePath {
    return (Join-Path (Get-V2UiDir) $script:V2HealthPauseFileName)
}

function Set-V2OcrPause {
    param([int]$OwnerPid = $PID, [string]$Reason = 'auto-loop')
    $p = Get-V2OcrPausePath
    $data = [pscustomobject]@{
        pid = [int]$OwnerPid; reason = [string]$Reason
        startedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
    Write-V2JsonAtomic -Path $p -Data $data
    return $p
}

function Clear-V2OcrPause {
    param([int]$OwnerPid = $PID)
    $p = Get-V2OcrPausePath
    if (-not (Test-Path -LiteralPath $p)) { return }
    try {
        $d = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        if ($null -ne $d -and [int]$d.pid -eq [int]$OwnerPid) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
    } catch {
        try { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue } catch { }
    }
}

function Test-V2OcrPaused {
    $p = Get-V2OcrPausePath
    if (-not (Test-Path -LiteralPath $p)) { return $false }
    try {
        $d = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        if ($null -eq $d -or $null -eq $d.pid) { return $false }
        $proc = Get-Process -Id ([int]$d.pid) -ErrorAction SilentlyContinue
        return ($null -ne $proc)
    } catch { return $false }
}
