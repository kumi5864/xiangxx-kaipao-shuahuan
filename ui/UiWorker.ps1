# ============================================================
# v2 / ui / UiWorker.ps1
# UI 启动后台 PowerShell 工作进程（初始化/建房/重新校准/复制并进房/检测是否开始）和状态监视器。
# 工作进程自己写日志/状态文件；UI 不抓图、不 OCR。
# ============================================================

function Get-UiPowerShellExe {
    $p = Join-Path $PSHOME 'powershell.exe'
    if (Test-Path -LiteralPath $p) { return $p }
    return 'powershell.exe'
}

function Get-UiWorkerDir {
    $d = Join-Path $script:V2OutDir 'ui'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    return $d
}

function Quote-UiArg([string]$s) {
    if ($s -match '[\s"]') { return ('"' + ($s -replace '"', '\"') + '"') }
    return $s
}

function Start-UiWorker {
    param(
        [ValidateSet('init', 'recalibrate', 'room', 'copyjoin', 'battle', 'team', 'teambattle', 'autoloop', 'swaptest')][string]$Kind,
        [long]$HostHwnd = 0,
        [long]$GuestHwnd = 0,
        [string[]]$Roles = @(),
        [string]$Limit = '',
        [string]$LogPath = ''
    )
    $uiDir = Get-UiWorkerDir
    $tag = '{0}_{1}' -f $Kind, (Get-Date -Format 'yyyyMMdd_HHmmss_fff')
    if (-not $LogPath) { $LogPath = Join-Path $uiDir ('worker_' + $tag + '.log') }
    if (-not (Test-Path -LiteralPath $LogPath)) { [IO.File]::WriteAllText($LogPath, '', (New-Object System.Text.UTF8Encoding($false))) }
    $stdout = Join-Path $uiDir ('worker_' + $tag + '.stdout.txt')
    $stderr = Join-Path $uiDir ('worker_' + $tag + '.stderr.txt')
    $exe = Get-UiPowerShellExe
    $args = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File')
    $useHost = ($Roles -contains 'host' -and $HostHwnd -gt 0)
    $useGuest = ($Roles -contains 'guest' -and $GuestHwnd -gt 0)
    if ($Kind -eq 'room') {
        if ($HostHwnd -le 0) { throw '没有绑定房主窗口，不能建房。' }
        $scriptPath = Join-Path $script:V2Root 'create-room.ps1'
        $args += (Quote-UiArg $scriptPath)
        $args += @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-LogPath', (Quote-UiArg $LogPath))
    } elseif ($Kind -eq 'copyjoin') {
        if ($HostHwnd -le 0 -or $GuestHwnd -le 0) { throw '需要同时绑定房主和从机窗口，才能复制邀请码并进房。' }
        $scriptPath = Join-Path $script:V2Root 'copy-join.ps1'
        $args += (Quote-UiArg $scriptPath)
        $args += @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-UiArg $LogPath))
    } elseif ($Kind -eq 'battle') {
        if ($HostHwnd -le 0 -or $GuestHwnd -le 0) { throw '需要同时绑定房主和从机窗口，才能检测是否开始。' }
        $scriptPath = Join-Path $script:V2Root 'battle-round.ps1'
        $args += (Quote-UiArg $scriptPath)
        $args += @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-UiArg $LogPath))
    } elseif ($Kind -eq 'team') {
        if ($HostHwnd -le 0 -or $GuestHwnd -le 0) { throw '需要同时绑定房主和从机窗口，才能做上局队友确认。' }
        $scriptPath = Join-Path $script:V2Root 'team-confirm.ps1'
        $args += (Quote-UiArg $scriptPath)
        $args += @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-UiArg $LogPath))
    } elseif ($Kind -eq 'teambattle') {
        if ($HostHwnd -le 0 -or $GuestHwnd -le 0) { throw '需要同时绑定房主和从机窗口，才能做上局确认后检测是否开始。' }
        $scriptPath = Join-Path $script:V2Root 'team-battle.ps1'
        $args += (Quote-UiArg $scriptPath)
        $args += @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-UiArg $LogPath))
    } elseif ($Kind -eq 'autoloop') {
        if ($HostHwnd -le 0 -or $GuestHwnd -le 0) { throw '需要同时绑定房主和从机窗口，才能开始自动循环。' }
        $scriptPath = Join-Path $script:V2Root 'auto-loop.ps1'
        $args += (Quote-UiArg $scriptPath)
        $args += @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-UiArg $LogPath))
        if ($Limit -match '^\d+$') { $args += @('-Limit', [string][int]$Limit) }
    } elseif ($Kind -eq 'swaptest') {
        if ($HostHwnd -le 0 -or $GuestHwnd -le 0) { throw '需要同时绑定房主和从机窗口，才能做主从切换测试。' }
        $scriptPath = Join-Path $script:V2Root 'swap-test.ps1'
        $args += (Quote-UiArg $scriptPath)
        $args += @('-Confirm', '-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd, '-LogPath', (Quote-UiArg $LogPath))
    } elseif ($Kind -eq 'init' -or $Kind -eq 'recalibrate') {
        if (-not $useHost -and -not $useGuest) { throw '没有勾选/绑定可初始化的窗口。' }
        $scriptPath = Join-Path $script:V2Root 'init.ps1'
        $args += (Quote-UiArg $scriptPath)
        $args += '-Confirm'
        if ($Kind -eq 'recalibrate') { $args += '-RecalibrateOnly' }
        if ($useHost -and $useGuest) {
            $args += @('-HostHwnd', [string]$HostHwnd, '-GuestHwnd', [string]$GuestHwnd)
        } elseif ($useHost) {
            $args += @('-SingleRole', 'host', '-HostHwnd', [string]$HostHwnd)
        } else {
            $args += @('-SingleRole', 'guest', '-GuestHwnd', [string]$GuestHwnd)
        }
        $args += @('-LogPath', (Quote-UiArg $LogPath))
    } else {
        throw ('未知后台任务: ' + $Kind)
    }
    $argLine = ($args -join ' ')
    try {
        $proc = Start-Process -FilePath $exe -ArgumentList $argLine -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
    } catch {
        throw ('启动后台任务失败: {0}' -f $_.Exception.Message)
    }
    return [pscustomobject]@{
        Kind = $Kind; Process = $proc; LogPath = $LogPath; StdoutPath = $stdout; StderrPath = $stderr
        StartedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff'); Roles = $Roles
    }
}

function Start-UiMonitor {
    param([long]$HostHwnd = 0, [long]$GuestHwnd = 0, [int]$IntervalMs = 1200)
    if ($HostHwnd -le 0 -and $GuestHwnd -le 0) { return $null }
    $uiDir = Get-UiWorkerDir
    $scriptPath = Join-Path $script:V2Root 'state-monitor.ps1'
    $args = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', (Quote-UiArg $scriptPath), '-IntervalMs', [string]$IntervalMs)
    if ($HostHwnd -gt 0) { $args += @('-HostHwnd', [string]$HostHwnd) }
    if ($GuestHwnd -gt 0) { $args += @('-GuestHwnd', [string]$GuestHwnd) }
    $args += @('-LogPath', (Quote-UiArg (Join-Path $uiDir 'state-monitor.log')))
    $proc = Start-Process -FilePath (Get-UiPowerShellExe) -ArgumentList ($args -join ' ') -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $uiDir 'state-monitor.stdout.txt') -RedirectStandardError (Join-Path $uiDir 'state-monitor.stderr.txt')
    return $proc
}

function Stop-UiProcessSafe {
    param($Process)
    if ($null -eq $Process) { return }
    try {
        if (-not $Process.HasExited) { $Process.Kill() }
    } catch { }
    try { $Process.Dispose() } catch { }
}

function Stop-UiProcessTree {
    param($Process)
    if ($null -eq $Process) { return }
    try {
        $pidValue = [int]$Process.Id
        if (-not $Process.HasExited) {
            $taskkill = Join-Path $env:SystemRoot 'System32\taskkill.exe'
            if (-not (Test-Path -LiteralPath $taskkill)) { $taskkill = 'taskkill.exe' }
            try { & $taskkill /PID $pidValue /T /F 2>$null | Out-Null } catch { }
            try { [void]$Process.WaitForExit(3000) } catch { }
            if (-not $Process.HasExited) { try { $Process.Kill() } catch { } }
        }
    } catch { }
}

function Read-UiLogTail {
    param([string]$Path, [ref]$Seen)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    try { $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction Stop) } catch { return @() }
    $count = $lines.Count
    $seenVal = [int]$Seen.Value
    if ($count -le $seenVal) { return @() }
    $out = @($lines[$seenVal..($count - 1)])
    $Seen.Value = $count
    return $out
}
