#requires -Version 5.1
# ============================================================
# v2 / ui / App.ps1
# WinForms 最小 UI 外壳。定时器只读状态文件（out\ui\*.json）和后台任务日志；
# 不抓图、不 OCR、不点击游戏。所有动作交给后台模块进程执行并回写状态/日志。
# ============================================================
$script:UiCtl = @{}
$script:UiState = @{
    Bindings = $null
    Worker = $null
    WorkerKind = ''
    RunningRoles = @()
    WorkerTailSeen = 0
    Monitor = $null
    MonitorSpawnedAt = (Get-Date).AddSeconds(-10)
    MonitorRestarts = @()
    Closing = $false
    LimitManual = $false
    SuppressLimitEvent = $false
}

function Write-UiErrorLog {
    param([string]$Where, $Err)
    try {
        $p = Join-Path (Get-UiWorkerDir) 'ui_errors.log'
        $line = '[' + (Get-Date).ToString('HH:mm:ss.fff') + '] [' + $Where + '] ' + $Err.Exception.Message + ' @ ' + $Err.ScriptStackTrace
        Add-Content -LiteralPath $p -Value $line -Encoding UTF8
    } catch { }
}

function Invoke-UiSafe {
    param([string]$Where, [scriptblock]$Action)
    try { & $Action } catch {
        Write-UiErrorLog -Where $Where -Err $_
        try { Add-UiLogLine ("[UI] {0} 异常: {1}" -f $Where, $_.Exception.Message) } catch { }
    }
}

function Add-UiLogLine {
    param([string]$Line)
    $box = $script:UiCtl.LogBox
    if ($null -eq $box) { return }
    try {
        $s = [string]$Line
        if ($s -notmatch '^\[\d{2}:\d{2}:\d{2}\.\d{3}\]') {
            if ($s -match '^\[[^\]]+\]') { $s = '[' + (Get-Date).ToString('HH:mm:ss.fff') + '] ' + $s }
            else { $s = '[' + (Get-Date).ToString('HH:mm:ss.fff') + '] [UI] ' + $s }
        }
        $box.AppendText($s + "`r`n")
        if ($box.TextLength -gt 500000) { $box.Text = $box.Text.Substring($box.TextLength - 400000) }
        $box.SelectionStart = $box.TextLength
        $box.ScrollToCaret()
    } catch { }
}

function New-UiFont {
    param([double]$Size = 9, [bool]$Bold = $false)
    $style = if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    try { return (New-Object System.Drawing.Font('Microsoft YaHei UI', [single]$Size, $style)) }
    catch { return (New-Object System.Drawing.Font([System.Drawing.SystemFonts]::DefaultFont.FontFamily, [single]$Size, $style)) }
}

function New-UiCard {
    param($Parent, [string]$Role, [string]$Title, [int]$X, [int]$Y, [int]$W)
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Location = New-Object System.Drawing.Point($X, $Y)
    $panel.Size = New-Object System.Drawing.Size($W, 158)
    $panel.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $panel.BackColor = [System.Drawing.Color]::WhiteSmoke

    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Text = '参与初始化/校准'
    $chk.Location = New-Object System.Drawing.Point(10, 8)
    $chk.Size = New-Object System.Drawing.Size(170, 22)
    $chk.Font = New-UiFont 8.5 $false

    $link = New-Object System.Windows.Forms.LinkLabel
    $link.Text = '选择窗口…'
    $link.Location = New-Object System.Drawing.Point(($W - 100), 8)
    $link.Size = New-Object System.Drawing.Size(90, 22)
    $link.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $link.Font = New-UiFont 8.5 $false

    $light = New-Object System.Windows.Forms.Label
    $light.Text = '●'
    $light.Location = New-Object System.Drawing.Point(10, 32)
    $light.Size = New-Object System.Drawing.Size(44, 48)
    $light.Font = New-Object System.Drawing.Font('Segoe UI Symbol', [single]25, [System.Drawing.FontStyle]::Bold)
    $light.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $light.ForeColor = [System.Drawing.Color]::Red
    $light.Cursor = [System.Windows.Forms.Cursors]::Help

    $roleLabel = New-Object System.Windows.Forms.Label
    $roleLabel.Text = $Title
    $roleLabel.Location = New-Object System.Drawing.Point(58, 33)
    $roleLabel.Size = New-Object System.Drawing.Size(($W - 70), 26)
    $roleLabel.Font = New-UiFont 11 $true

    $winLabel = New-Object System.Windows.Forms.Label
    $winLabel.Location = New-Object System.Drawing.Point(58, 60)
    $winLabel.Size = New-Object System.Drawing.Size(($W - 70), 20)
    $winLabel.Font = New-UiFont 8.5 $false
    $winLabel.AutoEllipsis = $true

    $titleLabel = New-Object System.Windows.Forms.Label
    $titleLabel.Location = New-Object System.Drawing.Point(58, 81)
    $titleLabel.Size = New-Object System.Drawing.Size(($W - 70), 20)
    $titleLabel.Font = New-UiFont 8 $false
    $titleLabel.ForeColor = [System.Drawing.Color]::DimGray
    $titleLabel.AutoEllipsis = $true

    $pageLabel = New-Object System.Windows.Forms.Label
    $pageLabel.Location = New-Object System.Drawing.Point(58, 104)
    $pageLabel.Size = New-Object System.Drawing.Size(($W - 70), 26)
    $pageLabel.Font = New-UiFont 10 $true
    $pageLabel.AutoEllipsis = $true

    $reasonLabel = New-Object System.Windows.Forms.Label
    $reasonLabel.Location = New-Object System.Drawing.Point(12, 132)
    $reasonLabel.Size = New-Object System.Drawing.Size(($W - 24), 22)
    $reasonLabel.Font = New-UiFont 8 $false
    $reasonLabel.ForeColor = [System.Drawing.Color]::DimGray
    $reasonLabel.AutoEllipsis = $true

    $panel.Controls.AddRange(@($chk, $link, $light, $roleLabel, $winLabel, $titleLabel, $pageLabel, $reasonLabel))
    $script:UiCtl.Cards[$Role] = @{
        Panel = $panel; Check = $chk; Link = $link; Light = $light; RoleLabel = $roleLabel
        WindowLabel = $winLabel; TitleLabel = $titleLabel; PageLabel = $pageLabel; ReasonLabel = $reasonLabel
    }
    $script:UiCtl.Tip.SetToolTip($chk, '勾选后才参与「初始化」和「重新校准分辨率」；「开始/建房」不受此勾选影响。')
    $script:UiCtl.Tip.SetToolTip($light, '状态灯')
    $script:UiCtl.Tip.SetToolTip($reasonLabel, '状态原因')
    return $panel
}

function New-UiButton {
    param($Parent, [string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Location = New-Object System.Drawing.Point($X, $Y)
    $b.Size = New-Object System.Drawing.Size($W, $H)
    $b.Font = New-UiFont 9.5 $false
    $b.UseVisualStyleBackColor = $true
    return $b
}

function Get-UiSelectedRoles {
    $roles = @()
    $b = $script:UiState.Bindings
    foreach ($role in @('host', 'guest')) {
        $hwnd = if ($role -eq 'host') { [long]$b.Host } else { [long]$b.Guest }
        if ($hwnd -gt 0 -and $script:UiCtl.Cards[$role].Check.Checked) { $roles += $role }
    }
    return $roles
}

function Set-UiActionsBusy {
    param([bool]$Busy)
    foreach ($key in @('BtnInit', 'BtnRecalibrate', 'BtnRoom', 'BtnCopyJoin', 'BtnBattle', 'BtnTeam', 'BtnTeamBattle', 'BtnStart', 'BtnCounter', 'BtnSwapTest', 'BtnTestToggle', 'NumLimit', 'NumBattleMax', 'BtnMaint', 'BtnAi')) {
        if ($null -ne $script:UiCtl[$key]) { $script:UiCtl[$key].Enabled = -not $Busy }
    }
    if ($null -ne $script:UiCtl.ChkAllowSwap) { $script:UiCtl.ChkAllowSwap.Enabled = -not $Busy }
    if ($null -ne $script:UiCtl.BtnStop) { $script:UiCtl.BtnStop.Enabled = [bool]($Busy -and $script:UiState.WorkerKind -eq 'autoloop') }
    if ($null -ne $script:UiCtl.StatusLabel) {
        if ($Busy -and $script:UiState.WorkerKind -eq 'autoloop') { $script:UiCtl.StatusLabel.Text = '自动循环运行中（可中断）' }
        elseif ($Busy) { $script:UiCtl.StatusLabel.Text = '后台任务运行中…' }
        else { $script:UiCtl.StatusLabel.Text = '就绪' }
    }
}

function Start-UiStateMonitor {
    $b = $script:UiState.Bindings
    if ($null -ne $script:UiState.Monitor) {
        Stop-UiProcessTree -Process $script:UiState.Monitor
        $script:UiState.Monitor = $null
    }
    if ([long]$b.Host -le 0 -and [long]$b.Guest -le 0) { return }
    try {
        $script:UiState.Monitor = Start-UiMonitor -HostHwnd ([long]$b.Host) -GuestHwnd ([long]$b.Guest) -IntervalMs 1200
        $script:UiState.MonitorSpawnedAt = Get-Date
    } catch {
        Add-UiLogLine ("[UI] 启动状态监视器失败: {0}" -f $_.Exception.Message)
    }
}

function Update-UiCardBindings {
    $b = $script:UiState.Bindings
    foreach ($role in @('host', 'guest')) {
        $hwnd = if ($role -eq 'host') { [long]$b.Host } else { [long]$b.Guest }
        $card = $script:UiCtl.Cards[$role]
        $card.Check.Enabled = ($hwnd -gt 0)
        $card.Check.Checked = ($hwnd -gt 0)
    }
}

function Update-UiCards {
    $b = $script:UiState.Bindings
    foreach ($role in @('host', 'guest')) {
        $hwnd = if ($role -eq 'host') { [long]$b.Host } else { [long]$b.Guest }
        $running = @($script:UiState.RunningRoles) -contains $role
        $v = Get-UiSlotViewData -Role $role -Hwnd $hwnd -Running $running
        $card = $script:UiCtl.Cards[$role]
        $color = [System.Drawing.Color]::Red
        if ($v.Light -eq 'yellow') { $color = [System.Drawing.Color]::Goldenrod }
        elseif ($v.Light -eq 'green') { $color = [System.Drawing.Color]::ForestGreen }
        $card.Light.ForeColor = $color
        $card.Light.Text = '●'
        $card.Light.Tag = $v.Reason
        $card.WindowLabel.Text = $v.WindowText
        $card.TitleLabel.Text = if ($v.PageCode) { '页面代码：' + $v.PageCode } else { '' }
        $card.PageLabel.Text = '页面：' + $v.PageText
        $card.ReasonLabel.Text = $v.Reason
        $script:UiCtl.Tip.SetToolTip($card.Light, $v.Reason)
        $script:UiCtl.Tip.SetToolTip($card.ReasonLabel, $v.Reason)
        $script:UiCtl.Tip.SetToolTip($card.Panel, $v.Reason)
    }
}

function Update-UiSteps {
    if ($null -eq $script:UiCtl.StepDefs -or @($script:UiCtl.StepDefs).Count -eq 0) { return }
    $data = Read-V2Json -Path (Join-Path (Get-V2UiDir) 'steps.json')
    $views = @(Get-UiStepsViewData -Definitions $script:UiCtl.StepDefs -StatusData $data)
    foreach ($v in $views) {
        if (-not $script:UiCtl.StepRows.ContainsKey($v.Id)) { continue }
        $r = $script:UiCtl.StepRows[$v.Id]
        $color = [System.Drawing.Color]::Gray
        if ($v.Color -eq 'yellow') { $color = [System.Drawing.Color]::Goldenrod }
        elseif ($v.Color -eq 'green') { $color = [System.Drawing.Color]::ForestGreen }
        elseif ($v.Color -eq 'red') { $color = [System.Drawing.Color]::Red }
        $r.Light.ForeColor = $color
        $r.Light.Text = '●'
        $r.Light.Tag = $v.StatusLabel
        $r.Name.Text = $v.DisplayName
        $noteText = $v.StatusLabel
        if ($v.Note) { $noteText = $v.StatusLabel + ' · ' + $v.Note }
        $r.Note.Text = $noteText
        if ($v.Status -eq 'failed') { $r.Note.ForeColor = [System.Drawing.Color]::Firebrick }
        elseif ($v.Status -eq 'running') { $r.Note.ForeColor = [System.Drawing.Color]::DarkGoldenrod }
        else { $r.Note.ForeColor = [System.Drawing.Color]::DimGray }
        $script:UiCtl.Tip.SetToolTip($r.Light, $v.Tooltip)
        $script:UiCtl.Tip.SetToolTip($r.Name, $v.Tooltip)
        $script:UiCtl.Tip.SetToolTip($r.Note, $v.Tooltip)
        $script:UiCtl.Tip.SetToolTip($r.Row, $v.Tooltip)
    }
}

function Invoke-UiAction {
    param([ValidateSet('init', 'recalibrate', 'room', 'copyjoin', 'battle', 'team', 'teambattle', 'autoloop', 'swaptest')][string]$Kind)
    if ($null -ne $script:UiState.Worker) {
        [void][System.Windows.Forms.MessageBox]::Show('已有后台任务在运行，请等它结束。', '提示', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        return
    }
    $b = $script:UiState.Bindings
    $roles = @()
    if ($Kind -eq 'room') {
        if ([long]$b.Host -le 0) {
            [void][System.Windows.Forms.MessageBox]::Show('还没有绑定房主窗口。请先点房主槽位的「选择窗口…」。', '提示', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
            return
        }
        $roles = @('host')
    } elseif ($Kind -in @('copyjoin', 'battle', 'team', 'teambattle', 'autoloop', 'swaptest')) {
        if ([long]$b.Host -le 0 -or [long]$b.Guest -le 0) {
            [void][System.Windows.Forms.MessageBox]::Show('需要同时绑定房主和从机窗口。请先点对应槽位的「选择窗口…」。', '提示', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
            return
        }
        $roles = @('host', 'guest')
    } else {
        $roles = @(Get-UiSelectedRoles)
        if ($roles.Count -eq 0) {
            [void][System.Windows.Forms.MessageBox]::Show('请先勾选至少一个已绑定的窗口。', '提示', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
            return
        }
    }
    $uiDir = Get-UiWorkerDir
    $logPath = Join-Path $uiDir ('worker_{0}_{1}.log' -f $Kind, (Get-Date -Format 'yyyyMMdd_HHmmss_fff'))
    try {
        # 单次战斗最长时间等设置先落盘，battle/auto-loop 子进程启动时读取。
        Save-UiAutoLoopSettingsFromUi
        $limitArg = ''
        if ($Kind -eq 'autoloop' -and $null -ne $script:UiCtl.NumLimit -and [bool]$script:UiState.LimitManual) { $limitArg = [string][int]$script:UiCtl.NumLimit.Value }
        $w = Start-UiWorker -Kind $Kind -HostHwnd ([long]$b.Host) -GuestHwnd ([long]$b.Guest) -Roles $roles -Limit $limitArg -LogPath $logPath
    } catch {
        Add-UiLogLine ("[UI] 启动后台任务失败: {0}" -f $_.Exception.Message)
        [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '启动失败', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return
    }
    $script:UiState.Worker = $w
    $script:UiState.WorkerKind = [string]$Kind
    $script:UiState.RunningRoles = $roles
    $script:UiState.WorkerTailSeen = 0
    $kindName = switch ($Kind) { 'init' { '初始化' } 'recalibrate' { '重新校准分辨率' } 'room' { '开始/建房' } 'copyjoin' { '复制邀请码→从机进房' } 'battle' { '检测是否开始' } 'team' { '上局确认' } 'teambattle' { '上局确认→检测是否开始' } 'autoloop' { '开始自动循环' } 'swaptest' { '主从切换测试' } }
    Add-UiLogLine ("[UI] 启动「{0}」，窗口：{1}；后台日志：{2}" -f $kindName, ($roles -join '+'), $w.LogPath)
    Set-UiActionsBusy -Busy $true
    Update-UiCards
    Update-UiSteps
    Update-UiLoopProgress
}

function Read-UiWorkerTail {
    $w = $script:UiState.Worker
    if ($null -eq $w) { return }
    try {
        $seen = [int]$script:UiState.WorkerTailSeen
        $new = @(Read-UiLogTail -Path $w.LogPath -Seen ([ref]$seen))
        $script:UiState.WorkerTailSeen = $seen
        foreach ($line in $new) { Add-UiLogLine ([string]$line) }
    } catch { Write-UiErrorLog -Where '读取后台日志' -Err $_ }
}

function Update-UiCounterSummary {
    if ($null -eq $script:UiCtl.CounterSummary) { return }
    try {
        $v = Get-UiCounterViewData
        $script:UiCtl.CounterSummary.Text = [string]$v.Text
        if ($null -ne $script:UiCtl.Tip) { $script:UiCtl.Tip.SetToolTip($script:UiCtl.CounterSummary, [string]$v.Tooltip) }
    } catch {
        Write-UiErrorLog -Where '更新计数器摘要' -Err $_
    }
}

function Get-UiLimitEstimate {
    $allow = $true
    if ($null -ne $script:UiCtl.ChkAllowSwap) { $allow = [bool]$script:UiCtl.ChkAllowSwap.Checked }
    try {
        $st = Get-V2CounterState
        if (-not $st.initialized) { return 0 }
        return [int](Get-V2AutoLoopLimit -State $st -AllowSwap $allow)
    } catch { return 0 }
}

function Update-UiLimitView {
    param([switch]$ResetToEstimate)
    $num = $script:UiCtl.NumLimit
    $estLabel = $script:UiCtl.LimitEstimate
    if ($null -eq $num -or $null -eq $estLabel) { return }
    try {
        $allow = $true
        if ($null -ne $script:UiCtl.ChkAllowSwap) { $allow = [bool]$script:UiCtl.ChkAllowSwap.Checked }
        $st = Get-V2CounterState
        $est = 0; $hostGames = 0; $guestGames = 0
        if ($st.initialized) {
            $cap = Get-V2CounterCapacity -State $st
            $hostGames = [int]$cap.HostRoleGames
            $guestGames = [int]$cap.GuestRoleGames
            $est = [int](Get-V2AutoLoopLimit -State $st -AllowSwap $allow)
        }
        if ($ResetToEstimate) { $script:UiState.LimitManual = $false }
        $shouldSync = (-not [bool]$script:UiState.LimitManual) -and ($null -eq $script:UiState.Worker)
        if ($ResetToEstimate) { $shouldSync = $true }
        if ($shouldSync) {
            $script:UiState.SuppressLimitEvent = $true
            try { $num.Value = [decimal]$est } finally { $script:UiState.SuppressLimitEvent = $false }
        }
        $estLabel.Text = $(if ($st.initialized) { "预估：{0} 局" -f $est } else { '预估：--' })
        if ($null -ne $script:UiCtl.Tip) {
            $tip = ("循环上限预估：允许主从切换={0}；房主可打 {1} 局 + 换主从后从机可打 {2} 局 = {3} 局（体力各自按自己的算）。`r`n实际每局两个号都会消耗体力，可能提前按资源停止；可手动改上限，手动值允许超过预估，改回预估值即恢复自动。" -f $(if ($allow) { '已勾选' } else { '未勾选' }), $hostGames, $guestGames, $est)
            $script:UiCtl.Tip.SetToolTip($estLabel, $tip)
            $script:UiCtl.Tip.SetToolTip($num, ("循环上限：默认按计数器算；当前输入 {0} 局，按当前设置预估 {1} 局。可手动改；改回预估值即恢复自动。" -f [int]$num.Value, $est))
        }
    } catch {
        Write-UiErrorLog -Where '更新循环上限' -Err $_
    }
}

function Save-UiAutoLoopSettingsFromUi {
    $allow = $true
    if ($null -ne $script:UiCtl.ChkAllowSwap) { $allow = [bool]$script:UiCtl.ChkAllowSwap.Checked }
    $show = $false
    if ($null -ne $script:UiCtl.TestPanel) { $show = [bool]$script:UiCtl.TestPanel.Visible }
    $battleMax = 20
    if ($null -ne $script:UiCtl.NumBattleMax) { $battleMax = [int]$script:UiCtl.NumBattleMax.Value }
    try { $null = Set-V2AutoLoopSettings -AllowSwap $allow -ShowTest $show -BattleMaxMinutes $battleMax } catch { Write-UiErrorLog -Where '保存自动循环设置' -Err $_ }
}

function Update-UiLoopProgress {
    $lbl = $script:UiCtl.LoopProgress
    if ($null -eq $lbl) { return }
    try {
        $allow = $true
        if ($null -ne $script:UiCtl.ChkAllowSwap) { $allow = [bool]$script:UiCtl.ChkAllowSwap.Checked }
        $idleLimit = -1
        if ($null -ne $script:UiCtl.NumLimit) { $idleLimit = [int]$script:UiCtl.NumLimit.Value }
        $v = Get-UiLoopProgressViewData -AllowSwap $allow -WorkerRunning ($null -ne $script:UiState.Worker) -WorkerKind ([string]$script:UiState.WorkerKind) -IdleLimit $idleLimit
        $lbl.Text = [string]$v.Text
        if ($null -ne $script:UiCtl.Tip) { $script:UiCtl.Tip.SetToolTip($lbl, [string]$v.Tooltip) }
    } catch {
        Write-UiErrorLog -Where '更新循环进度' -Err $_
    }
}

function Stop-UiAutoLoop {
    $w = $script:UiState.Worker
    if ($null -eq $w -or $script:UiState.WorkerKind -ne 'autoloop') { return }
    $rootPid = 0
    try { $rootPid = [int]$w.Process.Id } catch { }
    $wasRunning = $false
    try { $wasRunning = -not $w.Process.HasExited } catch { $wasRunning = $true }
    $stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    $uiMsg = ('[{0}] [UI] 收到「中断」：立即停止自动循环及所有子进程。' -f $stamp)
    Add-UiLogLine '[UI] 收到「中断」：正在终止自动循环 worker 及全部子进程…'
    try { Stop-UiProcessTree -Process $w.Process } catch { }
    try {
        if ($w.LogPath) {
        $tail = "[{0}] [UI] 已中断自动循环：worker 及全部子进程已终止；不再继续刷新/点击。" -f $stamp
            Add-Content -LiteralPath $w.LogPath -Value $tail -Encoding UTF8
        }
    } catch { }
    try { $w.Process.Dispose() } catch { }
    if ($wasRunning) {
        try {
            $ctx = Read-V2AutoLoopProgress
            if ($null -ne $ctx -and $null -ne $ctx.PSObject.Properties['pid'] -and [int]$ctx.pid -eq $rootPid) {
                $cur = 0
                try {
                    $st = Get-V2CounterState
                    $cur = Get-V2AutoLoopProgressCount -State $st -StartGames ([int]$ctx.startGames)
                } catch { }
                $null = Set-V2AutoLoopProgressStopped -Status 'interrupted' -Reason '用户点击中断：已停止自动循环及所有子进程。' -Current $cur -Limit ([int]$ctx.limit)
            }
        } catch { }
    }
    $script:UiState.Worker = $null
    $script:UiState.RunningRoles = @()
    $script:UiState.WorkerTailSeen = 0
    $script:UiState.WorkerKind = ''
    Set-UiActionsBusy -Busy $false
    Update-UiCards
    Update-UiSteps
    Update-UiLoopProgress
        if ($wasRunning) { Add-UiLogLine '[UI] 自动循环已中断，所有自动循环/子进程已停止；后续不再刷新/点击。' }
    else { Add-UiLogLine '[UI] 自动循环已经结束，无需再中断。' }
}

function Sync-UiBindingsFromFile {
    try {
        $cur = $script:UiState.Bindings
        if ($null -eq $cur) { return }
        $file = Read-UiBindings
        $newH = [long]$file.Host; $newG = [long]$file.Guest
        if ($newH -le 0 -and $newG -le 0 -and ([long]$cur.Host -gt 0 -or [long]$cur.Guest -gt 0)) { return }
        if ($newH -eq [long]$cur.Host -and $newG -eq [long]$cur.Guest) { return }
        $oldH = [long]$cur.Host; $oldG = [long]$cur.Guest
        $cur.Host = $newH; $cur.Guest = $newG
        Update-UiCardBindings
        Add-UiLogLine ("[UI] 检测到外部重绑：房主 hwnd {0}->{1}，从机 hwnd {2}->{3}；卡片与监视器按新角色刷新。" -f $oldH, $newH, $oldG, $newG)
        if (-not $script:UiState.Closing) { Start-UiStateMonitor }
    } catch {
        Write-UiErrorLog -Where '同步外部重绑' -Err $_
    }
}

function Invoke-UiTick {
    Sync-UiBindingsFromFile
    $b = $script:UiState.Bindings
    if ($null -ne $script:UiState.Worker) {
        Read-UiWorkerTail
        $w = $script:UiState.Worker
        $exited = $false; $code = $null
        try {
            if ($w.Process.HasExited) { $exited = $true; $code = $w.Process.ExitCode }
        } catch { $exited = $true }
        if ($exited) {
            Read-UiWorkerTail
            if ($null -ne $code -and [int]$code -ne 0) {
                Add-UiLogLine ("[UI] 后台任务退出码 {0}；请查看上面的日志/out\ui 日志目录。" -f $code)
                try {
                    $errLines = @(Get-Content -LiteralPath $w.StderrPath -Encoding UTF8 -Tail 10 -ErrorAction SilentlyContinue)
                    foreach ($el in $errLines) { if ($el -and $el.Trim()) { Add-UiLogLine ('[stderr] ' + $el) } }
                } catch { }
            } else {
                Add-UiLogLine ("[UI] 后台任务完成（退出码 0）。")
            }
            $script:UiState.Worker = $null
            $script:UiState.RunningRoles = @()
            $script:UiState.WorkerTailSeen = 0
            $script:UiState.WorkerKind = ''
            Set-UiActionsBusy -Busy $false
        }
    }
    # 状态监视器：只检查进程句柄/日志，不抓图
    if ($null -ne $script:UiState.Monitor) {
        try {
            if ($script:UiState.Monitor.HasExited) {
                Add-UiLogLine '[UI] 状态监视器进程退出了，准备重启（只读状态会短暂变旧）。'
                Stop-UiProcessTree -Process $script:UiState.Monitor
                $script:UiState.Monitor = $null
                $script:UiState.MonitorSpawnedAt = (Get-Date).AddSeconds(-10)
            }
        } catch { }
    }
    if ($null -eq $script:UiState.Monitor -and (([long]$b.Host -gt 0) -or ([long]$b.Guest -gt 0))) {
        if (((Get-Date) - $script:UiState.MonitorSpawnedAt).TotalSeconds -ge 3) {
            $now = Get-Date
            $script:UiState.MonitorRestarts = @($script:UiState.MonitorRestarts | Where-Object { ($now - $_).TotalSeconds -lt 60 })
            if ($script:UiState.MonitorRestarts.Count -lt 6) {
                Start-UiStateMonitor
                $script:UiState.MonitorRestarts += $now
            }
        }
    }
    Update-UiCards
    Update-UiSteps
    Update-UiCounterSummary
    Update-UiLimitView
    Update-UiLoopProgress
}

function Set-UiRoleWindow {
    param([string]$Role, $NewWin)
    if ($null -ne $script:UiState.Worker) {
        [void][System.Windows.Forms.MessageBox]::Show('后台任务运行中，不能换窗。', '提示', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        return
    }
    $b = $script:UiState.Bindings
    $newId = [long]$NewWin.Hwnd
    $swapped = $false
    if ($Role -eq 'host') {
        if ($newId -eq [long]$b.Guest) {
            $oldHost = [long]$b.Host
            $b.Guest = $oldHost
            $swapped = $true
        }
        $b.Host = $newId
    } else {
        if ($newId -eq [long]$b.Host) {
            $oldGuest = [long]$b.Guest
            $b.Host = $oldGuest
            $swapped = $true
        }
        $b.Guest = $newId
    }
    Save-UiBindings -HostHwnd ([long]$b.Host) -GuestHwnd ([long]$b.Guest)
    Update-UiCardBindings
    Add-UiLogLine ("[UI] {0} 槽位绑定 hwnd={1}（{2}）{3}" -f $Role, $newId, $NewWin.Browser, $(if ($swapped) { '；已交换两个槽位' } else { '' }))
    Start-UiStateMonitor
    Update-UiCards
}

function New-UiStepRow {
    param($Parent, [int]$Index, [string]$DisplayName)
    $row = New-Object System.Windows.Forms.Panel
    $row.Location = New-Object System.Drawing.Point(0, (2 + $Index * 26))
    $row.Size = New-Object System.Drawing.Size(880, 24)
    $row.BackColor = [System.Drawing.Color]::Transparent

    $light = New-Object System.Windows.Forms.Label
    $light.Text = '●'
    $light.Location = New-Object System.Drawing.Point(4, 1)
    $light.Size = New-Object System.Drawing.Size(20, 22)
    $light.Font = New-Object System.Drawing.Font('Segoe UI Symbol', [single]10.5, [System.Drawing.FontStyle]::Bold)
    $light.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $light.ForeColor = [System.Drawing.Color]::Gray
    $light.Cursor = [System.Windows.Forms.Cursors]::Help

    $name = New-Object System.Windows.Forms.Label
    $name.Text = $DisplayName
    $name.Location = New-Object System.Drawing.Point(28, 2)
    $name.Size = New-Object System.Drawing.Size(300, 20)
    $name.Font = New-UiFont 9 $true
    $name.AutoEllipsis = $true

    $note = New-Object System.Windows.Forms.Label
    $note.Text = '未开始'
    $note.Location = New-Object System.Drawing.Point(332, 3)
    $note.Size = New-Object System.Drawing.Size(544, 18)
    $note.Font = New-UiFont 8.5 $false
    $note.ForeColor = [System.Drawing.Color]::DimGray
    $note.AutoEllipsis = $true

    $row.Controls.AddRange(@($light, $name, $note))
    return @{ Row = $row; Light = $light; Name = $name; Note = $note }
}

function Show-UiApp {
    param([string]$HostHwnd = '', [string]$GuestHwnd = '')
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text = '刷环辅助 v2.2（beta） · 状态 / 房主建房'
    $form.ClientSize = New-Object System.Drawing.Size(936, 960)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::Sizable
    $form.MaximizeBox = $true
    $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $form.MinimumSize = New-Object System.Drawing.Size(720, 760)
    $form.Font = New-UiFont 9 $false
    $script:UiCtl.Form = $form

    $tip = New-Object System.Windows.Forms.ToolTip
    $tip.AutoPopDelay = 15000; $tip.InitialDelay = 250; $tip.ReshowDelay = 300
    $script:UiCtl.Tip = $tip
    $script:UiCtl.Cards = @{}

    $hostPanel = New-UiCard -Parent $form -Role 'host' -Title '房主窗口' -X 16 -Y 12 -W 444
    $guestPanel = New-UiCard -Parent $form -Role 'guest' -Title '从机窗口' -X 476 -Y 12 -W 444
    $form.Controls.AddRange(@($hostPanel, $guestPanel))

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = '初始化/校准只用勾选槽位；计数器改票/体力；测试展开辅助；开始读状态并循环。'
    $hint.Location = New-Object System.Drawing.Point(16, 176)
    $hint.Size = New-Object System.Drawing.Size(486, 24)
    $hint.Font = New-UiFont 8 $false
    $hint.ForeColor = [System.Drawing.Color]::DimGray
    $form.Controls.Add($hint)
    $btnMaint = New-Object System.Windows.Forms.Button
    $btnMaint.Text = '模板维护'
    $btnMaint.Location = New-Object System.Drawing.Point(506, 172)
    $btnMaint.Size = New-Object System.Drawing.Size(92, 26)
    $btnMaint.Font = New-UiFont 8.5 $false
    $btnAi = New-Object System.Windows.Forms.Button
    $btnAi.Text = 'AI 诊断'
    $btnAi.Location = New-Object System.Drawing.Point(602, 172)
    $btnAi.Size = New-Object System.Drawing.Size(92, 26)
    $btnAi.Font = New-UiFont 8.5 $false
    $form.Controls.AddRange(@($btnMaint, $btnAi))
    $script:UiCtl.BtnMaint = $btnMaint
    $script:UiCtl.BtnAi = $btnAi
    $script:UiCtl.Tip.SetToolTip($btnMaint, '游戏更新后图标变了：在维护窗口里截取当前窗口画面，选中认不出的模板，框选新图标即可重新保存（自动备份；不点击游戏）。')
    $script:UiCtl.Tip.SetToolTip($btnAi, 'AI 诊断：导出当前现场（截图/OCR/状态/日志/模板匹配），优先调用本机 AI 命令行（Codex / DeepSeek Harness / Claude 等）生成只读排查建议；也可用 HTTP 接口或只导出诊断包。不点击游戏、不改配置。')
    $battleMaxLabel = New-Object System.Windows.Forms.Label
    $battleMaxLabel.Text = '单次战斗最长时间'
    $battleMaxLabel.Location = New-Object System.Drawing.Point(700, 176)
    $battleMaxLabel.Size = New-Object System.Drawing.Size(112, 20)
    $battleMaxLabel.Font = New-UiFont 8.5 $false
    $battleMaxLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $numBattleMax = New-Object System.Windows.Forms.NumericUpDown
    $numBattleMax.Location = New-Object System.Drawing.Point(816, 172)
    $numBattleMax.Size = New-Object System.Drawing.Size(56, 26)
    $numBattleMax.Font = New-UiFont 8.5 $false
    $numBattleMax.Minimum = 1
    $numBattleMax.Maximum = 600
    $numBattleMax.Value = 20
    $numBattleMax.TextAlign = [System.Windows.Forms.HorizontalAlignment]::Right
    $battleMaxUnit = New-Object System.Windows.Forms.Label
    $battleMaxUnit.Text = '分钟'
    $battleMaxUnit.Location = New-Object System.Drawing.Point(876, 176)
    $battleMaxUnit.Size = New-Object System.Drawing.Size(32, 20)
    $battleMaxUnit.Font = New-UiFont 8.5 $false
    $battleMaxUnit.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft

    $btnInit = New-UiButton -Parent $form -Text '初始化' -X 16 -Y 206 -W 100 -H 40
    $btnRecal = New-UiButton -Parent $form -Text '重新校准分辨率' -X 126 -Y 206 -W 140 -H 40
    $btnCounter = New-UiButton -Parent $form -Text '计数器' -X 276 -Y 206 -W 84 -H 40
    $btnTestToggle = New-UiButton -Parent $form -Text '测试 ▾' -X 370 -Y 206 -W 84 -H 40
    $counterSummary = New-Object System.Windows.Forms.Label
    $counterSummary.Location = New-Object System.Drawing.Point(464, 210)
    $counterSummary.Size = New-Object System.Drawing.Size(288, 32)
    $counterSummary.Font = New-UiFont 8 $false
    $counterSummary.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $counterSummary.Text = '计数器读取中…'
    $btnStart = New-UiButton -Parent $form -Text '开始' -X 16 -Y 250 -W 86 -H 40
    $btnStop = New-UiButton -Parent $form -Text '中断' -X 110 -Y 250 -W 86 -H 40
    $btnStop.Enabled = $false
    $chkAllowSwap = New-Object System.Windows.Forms.CheckBox
    $chkAllowSwap.Text = '允许主从切换'
    $chkAllowSwap.Location = New-Object System.Drawing.Point(202, 254)
    $chkAllowSwap.Size = New-Object System.Drawing.Size(158, 28)
    $chkAllowSwap.Font = New-UiFont 9 $false
    $chkAllowSwap.UseVisualStyleBackColor = $true
    $chkAllowSwap.UseMnemonic = $false
    $limitLabel = New-Object System.Windows.Forms.Label
    $limitLabel.Text = '循环上限'
    $limitLabel.Location = New-Object System.Drawing.Point(368, 257)
    $limitLabel.Size = New-Object System.Drawing.Size(62, 20)
    $limitLabel.Font = New-UiFont 9 $false
    $limitLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $numLimit = New-Object System.Windows.Forms.NumericUpDown
    $numLimit.Location = New-Object System.Drawing.Point(432, 252)
    $numLimit.Size = New-Object System.Drawing.Size(62, 26)
    $numLimit.Font = New-UiFont 9 $false
    $numLimit.Minimum = 0
    $numLimit.Maximum = 999999
    $numLimit.Value = 0
    $numLimit.TextAlign = [System.Windows.Forms.HorizontalAlignment]::Right
    $limitEstimate = New-Object System.Windows.Forms.Label
    $limitEstimate.Location = New-Object System.Drawing.Point(498, 257)
    $limitEstimate.Size = New-Object System.Drawing.Size(132, 20)
    $limitEstimate.Font = New-UiFont 8 $false
    $limitEstimate.ForeColor = [System.Drawing.Color]::DimGray
    $limitEstimate.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $limitEstimate.Text = '预估：--'
    $loopProgress = New-Object System.Windows.Forms.Label
    $loopProgress.Location = New-Object System.Drawing.Point(638, 250)
    $loopProgress.Size = New-Object System.Drawing.Size(282, 38)
    $loopProgress.Font = New-UiFont 8 $false
    $loopProgress.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $loopProgress.Text = '循环进度：当前 0 / 上限 0 局'
    $testPanel = New-Object System.Windows.Forms.Panel
    $testPanel.Location = New-Object System.Drawing.Point(16, 294)
    $testPanel.Size = New-Object System.Drawing.Size(904, 44)
    $testPanel.Visible = $false
    $btnRoom = New-UiButton -Parent $testPanel -Text '开始/建房' -X 0 -Y 2 -W 118 -H 40
    $btnCopyJoin = New-UiButton -Parent $testPanel -Text '复制邀请码→从机进房' -X 124 -Y 2 -W 170 -H 40
    $btnBattle = New-UiButton -Parent $testPanel -Text '检测是否开始' -X 300 -Y 2 -W 126 -H 40
    $btnTeam = New-UiButton -Parent $testPanel -Text '上局确认' -X 432 -Y 2 -W 100 -H 40
    $btnTeamBattle = New-UiButton -Parent $testPanel -Text '上局确认→检测是否开始' -X 538 -Y 2 -W 190 -H 40
    $btnSwapTest = New-UiButton -Parent $testPanel -Text '主从切换测试' -X 734 -Y 2 -W 158 -H 40
    $testPanel.Controls.AddRange(@($btnRoom, $btnCopyJoin, $btnBattle, $btnTeam, $btnTeamBattle, $btnSwapTest))
    $script:UiCtl.BtnInit = $btnInit; $script:UiCtl.BtnRecalibrate = $btnRecal; $script:UiCtl.BtnRoom = $btnRoom; $script:UiCtl.BtnCopyJoin = $btnCopyJoin; $script:UiCtl.BtnBattle = $btnBattle; $script:UiCtl.BtnTeam = $btnTeam; $script:UiCtl.BtnTeamBattle = $btnTeamBattle; $script:UiCtl.BtnStart = $btnStart; $script:UiCtl.BtnStop = $btnStop; $script:UiCtl.BtnCounter = $btnCounter; $script:UiCtl.CounterSummary = $counterSummary; $script:UiCtl.ChkAllowSwap = $chkAllowSwap; $script:UiCtl.LimitLabel = $limitLabel; $script:UiCtl.NumLimit = $numLimit; $script:UiCtl.LimitEstimate = $limitEstimate; $script:UiCtl.LoopProgress = $loopProgress; $script:UiCtl.BtnTestToggle = $btnTestToggle; $script:UiCtl.BtnSwapTest = $btnSwapTest; $script:UiCtl.TestPanel = $testPanel; $script:UiCtl.BattleMaxLabel = $battleMaxLabel; $script:UiCtl.NumBattleMax = $numBattleMax; $script:UiCtl.BattleMaxUnit = $battleMaxUnit
    $script:UiCtl.Tip.SetToolTip($btnCopyJoin, '一条龙：先用房主窗口复制邀请码（copy-code -Confirm），成功后立刻让从机窗口进房（join-room -Confirm）。使用已绑定的房主+从机两个窗口，不依赖勾选框；运行中按钮禁用。')
    $script:UiCtl.Tip.SetToolTip($btnBattle, '等待从机到齐（房主房间人数=multi）→ 点房主「开始游戏」→ 确认房主+从机两个窗口画面都变化 → 等6分钟 → 重新开启OCR抓「奖励总览/伤害统计/问题上报」→ 两个窗口点「返回」。使用已绑定的房主+从机两个窗口；运行中会进入禁用状态。')
    $script:UiCtl.Tip.SetToolTip($btnTeam, '结算返回后的上局队友确认：等房主「是否邀请上局队友?」弹窗并点黄色确认 → 等从机「来自上局队友的邀请」弹窗并点黄色确认 → 等房主房间人数 multi（10秒×最多3次）。没弹窗不点；只使用已绑定的房主+从机窗口；结果写 out\ui\team_result.json。')
    $script:UiCtl.Tip.SetToolTip($btnTeamBattle, '先做上局队友确认（房主+从机都确认，等房主多人数），成功后立即调用检测是否开始（battle-round：开始游戏→战斗→6分钟→结算→返回）。任一步失败停止；失败在日志和步骤灯显示。')
    $script:UiCtl.Tip.SetToolTip($btnCounter, '查看/修改计数器：房主票、房主体力、从机票、从机体力、每局房主票消耗、每局每人消耗体力；实时显示房主可打和主+从预计（各自票和各自体力）。本次打开期间写入 out\ui\counter.json；下次打开启动清理会清空，需要重新设置。')
    $script:UiCtl.Tip.SetToolTip($btnStart, '开始自动循环：先读当前两窗状态决定接续步骤（主页/基地→建房；房间→复制/进房或已双人→检测开始；战斗/结算→接续；上局邀请→正常循环），再按「循环上限」一直循环。上限默认按计数器/勾选算，也可手动改；运行中所有动作按钮禁用，可点「中断」。')
    $script:UiCtl.Tip.SetToolTip($btnStop, '立即中断自动循环：终止自动循环 worker 及所有子进程，不再继续任何刷新/点击，并在日志/进度中标记为已中断。')
    $script:UiCtl.Tip.SetToolTip($chkAllowSwap, '允许主从切换：结算后房主票不够、从机还有票时，是否交换主从并按新角色初始化两窗后重开。未勾选时遇到这种情况直接停止并写明原因。本次打开期间会写入设置文件；下次启动清理恢复默认勾选（只保留单次战斗最长时间）。')
    $script:UiCtl.Tip.SetToolTip($numBattleMax, '单次战斗最长时间（分钟）：进战斗后先等 6 分钟，之后每 20 秒查一次结算；超过这个时间还没结算，自动循环会按初始化流程复位两窗，再从建房重开下一轮。默认 20 分钟；持久化（下次启动只保留这一项设置）。')
    $script:UiCtl.Tip.SetToolTip($battleMaxLabel, '单次战斗最长时间（分钟）：默认 20；持久化；作用于 battle 的结算等待上限。')
    $script:UiCtl.Tip.SetToolTip($loopProgress, '循环进度：当前 = 本次循环开始后成功进入战斗的次数；上限 = 「循环上限」输入值（默认按计数器：未勾选主从切换=房主可打，勾选=房主可打+从机可打，体力各自算）。')
    $script:UiCtl.Tip.SetToolTip($btnTestToggle, '展开/收起「测试」折叠区：开始/建房、复制邀请码→从机进房、检测是否开始、上局确认、上局确认→检测是否开始、主从切换测试。默认收起。')
    $script:UiCtl.Tip.SetToolTip($btnSwapTest, '仅验证用：交换房主/从机绑定和计数器票/体力 → 按新角色初始化两窗（初始化内部 F5/全屏/固定窗口/等加载）→ 报告新角色。与自动循环换主从的资源语义一致。')
    $statusLabel = New-Object System.Windows.Forms.Label
    $statusLabel.Location = New-Object System.Drawing.Point(758, 212)
    $statusLabel.Size = New-Object System.Drawing.Size(162, 28)
    $statusLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $statusLabel.Font = New-UiFont 9 $false
    $statusLabel.Text = '就绪'
    $script:UiCtl.StatusLabel = $statusLabel
    $form.Controls.AddRange(@($battleMaxLabel, $numBattleMax, $battleMaxUnit, $btnInit, $btnRecal, $btnCounter, $btnTestToggle, $counterSummary, $statusLabel, $btnStart, $btnStop, $chkAllowSwap, $limitLabel, $numLimit, $limitEstimate, $loopProgress, $testPanel))

    # 读取设置（启动时已清理允许/收起状态；battleMaxMinutes 跨启动保留）。
    try {
        $autoSettings = Get-V2AutoLoopSettings
        $chkAllowSwap.Checked = [bool]$autoSettings.AllowSwap
        $testPanel.Visible = [bool]$autoSettings.ShowTest
        $btnTestToggle.Text = if ($autoSettings.ShowTest) { '测试 ▾' } else { '测试 ▸' }
        $numBattleMax.Value = [decimal][int]$autoSettings.BattleMaxMinutes
    } catch {
        Write-UiErrorLog -Where '读取自动循环设置' -Err $_
    }

    # 流程步骤灯：步骤清单来自 config\steps.json；状态由 out\ui\steps.json 上报（定时器只读）。
    $stepsLabel = New-Object System.Windows.Forms.Label
    $stepsLabel.Text = '流程步骤（灰=未开始 · 黄=进行中 · 绿=完成 · 红=失败；悬停看备注）'
    $stepsLabel.Location = New-Object System.Drawing.Point(16, 342)
    $stepsLabel.Size = New-Object System.Drawing.Size(600, 20)
    $stepsLabel.Font = New-UiFont 8.5 $false
    $form.Controls.Add($stepsLabel)
    $stepsPanel = New-Object System.Windows.Forms.Panel
    $stepsPanel.Location = New-Object System.Drawing.Point(16, 364)
    $stepsPanel.Size = New-Object System.Drawing.Size(904, 190)
    $stepsPanel.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $stepsPanel.BackColor = [System.Drawing.Color]::White
    $stepsPanel.AutoScroll = $true
    $script:UiCtl.StepPanel = $stepsPanel
    $script:UiCtl.StepDefs = @(Get-V2StepDefinitions)
    $script:UiCtl.StepRows = @{}
    $stepIndex = 0
    foreach ($def in $script:UiCtl.StepDefs) {
        if ($null -eq $def -or -not [string]$def.id) { continue }
        $stepRole = [string]$def.role
        $roleLabel = '房主'
        if ($stepRole -eq 'guest') { $roleLabel = '从机' } elseif ($stepRole -eq 'both') { $roleLabel = '双窗' }
        $displayName = ("{0}  [{1}]" -f [string]$def.name, $roleLabel)
        $row = New-UiStepRow -Parent $stepsPanel -Index $stepIndex -DisplayName $displayName
        $stepsPanel.Controls.Add($row.Row)
        $script:UiCtl.StepRows[[string]$def.id] = $row
        $stepIndex++
    }
    if ($stepIndex -eq 0) {
        $noSteps = New-Object System.Windows.Forms.Label
        $noSteps.Text = '缺少 config\steps.json 或步骤清单为空，无法显示步骤灯。'
        $noSteps.Location = New-Object System.Drawing.Point(10, 10)
        $noSteps.Size = New-Object System.Drawing.Size(700, 22)
        $noSteps.Font = New-UiFont 8.5 $false
        $noSteps.ForeColor = [System.Drawing.Color]::Firebrick
        $stepsPanel.Controls.Add($noSteps)
    }
    $form.Controls.Add($stepsPanel)

    $logLabel = New-Object System.Windows.Forms.Label
    $logLabel.Text = '日志（后台模块回传，带毫秒时间戳）'
    $logLabel.Location = New-Object System.Drawing.Point(16, 562)
    $logLabel.Size = New-Object System.Drawing.Size(400, 20)
    $logLabel.Font = New-UiFont 8.5 $false
    $form.Controls.Add($logLabel)
    $logBox = New-Object System.Windows.Forms.TextBox
    $logBox.Location = New-Object System.Drawing.Point(16, 584)
    $logBox.Size = New-Object System.Drawing.Size(904, 360)
    $logBox.Multiline = $true
    $logBox.ReadOnly = $true
    $logBox.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $logBox.WordWrap = $true
    $logBox.BackColor = [System.Drawing.Color]::White
    $logBox.Font = New-Object System.Drawing.Font('Consolas', [single]9)
    $form.Controls.Add($logBox)
    $script:UiCtl.LogBox = $logBox
    Add-UiResponsiveScaling -Form $form -DesignWidth 936 -DesignHeight 960 -MinScale 0.75

    # 事件
    $btnInit.Add_Click({ Invoke-UiSafe '初始化按钮' { Invoke-UiAction -Kind 'init' } })
    $btnRecal.Add_Click({ Invoke-UiSafe '重新校准按钮' { Invoke-UiAction -Kind 'recalibrate' } })
    $btnRoom.Add_Click({ Invoke-UiSafe '开始建房按钮' { Invoke-UiAction -Kind 'room' } })
    $btnCopyJoin.Add_Click({ Invoke-UiSafe '复制并进房按钮' { Invoke-UiAction -Kind 'copyjoin' } })
    $btnBattle.Add_Click({ Invoke-UiSafe '检测是否开始按钮' { Invoke-UiAction -Kind 'battle' } })
    $btnTeam.Add_Click({ Invoke-UiSafe '上局确认按钮' { Invoke-UiAction -Kind 'team' } })
    $btnTeamBattle.Add_Click({ Invoke-UiSafe '上局确认后检测是否开始按钮' { Invoke-UiAction -Kind 'teambattle' } })
    $btnStart.Add_Click({ Invoke-UiSafe '开始按钮' { Update-UiLimitView; Save-UiAutoLoopSettingsFromUi; Invoke-UiAction -Kind 'autoloop' } })
    $btnStop.Add_Click({ Invoke-UiSafe '中断按钮' { Stop-UiAutoLoop } })
    $btnCounter.Add_Click({ Invoke-UiSafe '计数器按钮' { $null = Show-UiCounterDialog -Owner $script:UiCtl.Form; Update-UiCounterSummary; Update-UiLimitView; Update-UiLoopProgress } })
    $btnSwapTest.Add_Click({ Invoke-UiSafe '主从切换测试按钮' { Invoke-UiAction -Kind 'swaptest' } })
    $btnMaint.Add_Click({
        Invoke-UiSafe '模板维护按钮' {
            $b = $script:UiState.Bindings
            Show-UiTemplateDialog -Owner $script:UiCtl.Form -HostHwnd ([long]$b.Host) -GuestHwnd ([long]$b.Guest)
        }
    })
    $btnAi.Add_Click({
        Invoke-UiSafe 'AI 诊断按钮' {
            $b = $script:UiState.Bindings
            Show-UiAiDialog -Owner $script:UiCtl.Form -HostHwnd ([long]$b.Host) -GuestHwnd ([long]$b.Guest)
        }
    })
    $btnTestToggle.Add_Click({
        Invoke-UiSafe '测试区折叠' {
            $show = -not [bool]$script:UiCtl.TestPanel.Visible
            $script:UiCtl.TestPanel.Visible = $show
            $script:UiCtl.BtnTestToggle.Text = if ($show) { '测试 ▾' } else { '测试 ▸' }
            Save-UiAutoLoopSettingsFromUi
            Add-UiLogLine ("[UI] 测试折叠区已{0}。" -f $(if ($show) { '展开' } else { '收起' }))
        }
    })
    $chkAllowSwap.Add_CheckedChanged({
        Invoke-UiSafe '允许主从切换勾选' {
            Save-UiAutoLoopSettingsFromUi
            Update-UiLimitView
            Update-UiLoopProgress
            Add-UiLogLine ("[UI] 允许主从切换 = {0}。" -f $(if ($script:UiCtl.ChkAllowSwap.Checked) { '已勾选' } else { '未勾选' }))
        }
    })
    $numBattleMax.Add_ValueChanged({
        Invoke-UiSafe '单次战斗最长时间输入' {
            Save-UiAutoLoopSettingsFromUi
            Add-UiLogLine ("[UI] 单次战斗最长时间 = {0} 分钟。" -f [int]$script:UiCtl.NumBattleMax.Value)
        }
    })
    $numLimit.Add_ValueChanged({
        Invoke-UiSafe '循环上限输入' {
            if ([bool]$script:UiState.SuppressLimitEvent) { return }
            $est = Get-UiLimitEstimate
            if ($null -ne $script:UiCtl.NumLimit) {
                $script:UiState.LimitManual = ([int]$script:UiCtl.NumLimit.Value -ne [int]$est)
            }
            Update-UiLoopProgress
        }
    })
    $script:UiCtl.Cards['host'].Link.Add_Click({ Invoke-UiSafe '选择房主窗口' { $w = Show-UiWindowPicker -RoleLabel '房主' -ExcludeHwnd 0; if ($null -ne $w) { Set-UiRoleWindow -Role 'host' -NewWin $w } } })
    $script:UiCtl.Cards['guest'].Link.Add_Click({ Invoke-UiSafe '选择从机窗口' { $w = Show-UiWindowPicker -RoleLabel '从机' -ExcludeHwnd 0; if ($null -ne $w) { Set-UiRoleWindow -Role 'guest' -NewWin $w } } })

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 500
    $script:UiCtl.Timer = $timer
    $timer.Add_Tick({ Invoke-UiSafe '定时器' { Invoke-UiTick } })

    $form.Add_Shown({
        Invoke-UiSafe '窗口显示' {
            try {
                $script:UiCtl.Form.TopMost = $true
                $script:UiCtl.Form.TopMost = $false
                $script:UiCtl.Form.Activate()
            } catch { }
            Update-UiCards
            Update-UiSteps
            Update-UiCounterSummary
            Update-UiLimitView -ResetToEstimate
            Update-UiLoopProgress
            Set-UiActionsBusy -Busy $false
            $script:UiCtl.Timer.Start()
            Add-UiLogLine '[UI] 界面已就绪。状态监视器与后台任务在独立进程中运行；本界面定时器只读 out\ui\*.json 和任务日志。'
            Add-UiLogLine '[UI] 窗口可拖动边缘缩放，或双击标题栏最大化/还原；界面内容会按比例自动缩放。'
            if ($null -ne $script:V2UiAnchorSyncInfo) {
                $as = $script:V2UiAnchorSyncInfo
                if ([bool]$as.Changed) {
                    Add-UiLogLine ("[UI] 锚点档案已切换：{0}（{1}，选择方式={2}，屏幕缩放约 {3:F3}）" -f $as.Active, $as.SelectedName, $as.Mode, $as.LayoutScale)
                } elseif ([string]$as.Active) {
                    Add-UiLogLine ("[UI] 锚点档案：{0}（选择方式={1}，屏幕缩放约 {2:F3}）" -f $as.Active, $as.Mode, $as.LayoutScale)
                }
            } elseif ($script:V2UiAnchorSyncError) {
                Add-UiLogLine ("[UI] 锚点档案未切换：{0}" -f $script:V2UiAnchorSyncError)
            }
            if ($null -ne $script:V2UiStartupCleanupInfo -and -not $script:V2UiStartupCleanupInfo.Skipped) {
                Add-UiLogLine ("[UI] 启动时已清理上次运行状态（绑定/计数器/初始化/步骤灯/日志/结果/进度）；保留单次战斗最长时间 {0} 分钟。" -f $script:V2UiStartupCleanupInfo.PreservedBattleMaxMinutes)
            }
        }
    })
    $form.Add_FormClosing({
        param($sender, $e)
        if ($null -ne $script:UiState.Worker) {
            $r = [System.Windows.Forms.MessageBox]::Show('后台任务仍在运行，退出会中止它（可能点到一半）。确定退出？', '退出确认', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
            if ($r -ne [System.Windows.Forms.DialogResult]::Yes) { $e.Cancel = $true; return }
        }
    })
    $form.Add_FormClosed({
        $script:UiState.Closing = $true
        try { $script:UiCtl.Timer.Stop() } catch { }
        if ($null -ne $script:UiState.Worker) {
            try { Stop-UiProcessTree -Process $script:UiState.Worker.Process } catch { }
            try { $script:UiState.Worker.Process.Dispose() } catch { }
        }
        Stop-UiProcessTree -Process $script:UiState.Monitor
    })

    # ---- 初始绑定（首次自动发现，只在这个时点枚举窗口；定时器不枚举/不抓图） ----
    $dpi = Test-V2DpiGate
    Add-UiLogLine ("[UI] " + $dpi.Message)
    if (-not $dpi.Ok) {
        [void][System.Windows.Forms.MessageBox]::Show($dpi.Message, 'DPI 提示', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
    }
    $b = Read-UiBindings
    if ($HostHwnd -match '^\d+$') { $b.Host = [long]$HostHwnd }
    if ($GuestHwnd -match '^\d+$') { $b.Guest = [long]$GuestHwnd }
    if ([long]$b.Host -eq 0 -and [long]$b.Guest -eq 0) {
        try {
            $wins = @(Get-V2GameWindows)
            if ($wins.Count -ge 1) { $b.Host = [long]$wins[0].Hwnd }
            if ($wins.Count -ge 2) { $b.Guest = [long]$wins[1].Hwnd }
            Add-UiLogLine ("[UI] 首次自动发现 {0} 个游戏窗口并绑定；如房主/从机反了，点对应槽位「选择窗口…」选另一个窗口即可交换。" -f $wins.Count)
        } catch { Add-UiLogLine ("[UI] 自动发现窗口失败: {0}" -f $_.Exception.Message) }
    }
    if ([long]$b.Host -eq [long]$b.Guest) { $b.Guest = 0 }
    Save-UiBindings -HostHwnd ([long]$b.Host) -GuestHwnd ([long]$b.Guest)
    $script:UiState.Bindings = $b
    Update-UiCardBindings
    if ([long]$b.Host -gt 0) { Add-UiLogLine ("[UI] 房主窗口 hwnd={0}" -f $b.Host) }
    if ([long]$b.Guest -gt 0) { Add-UiLogLine ("[UI] 从机窗口 hwnd={0}" -f $b.Guest) }
    if ([long]$b.Host -le 0) { Add-UiLogLine '[UI] 还没有绑定房主窗口；初始化不会修改任何游戏窗口。' }
    Start-UiStateMonitor
    Update-UiCards

    [System.Windows.Forms.Application]::Run($form)
}
