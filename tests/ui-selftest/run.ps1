#requires -Version 5.1
# 临时 UI 自测：复制 v2 到临时目录，离屏启动 UI，调用 dummy auto-loop，检查新按钮/摘要/重绑；
# 再单独验证计数器设置面板（模态）能读值、改值、保存。绝不访问真实游戏窗口。
$ErrorActionPreference = 'Stop'
$env:V2_UI_SKIP_STARTUP_CLEANUP = '1'   # 此自测在启动前预置计数器/绑定；不执行真实启动清理（另有 selftest-ui-settings 覆盖清理）
$here = $PSScriptRoot
$v2 = Split-Path -Parent (Split-Path -Parent $here)
$tmp = Join-Path $env:TEMP ('v2-ui-newselftest-' + [guid]::NewGuid().ToString('N'))
$summary = [ordered]@{
    temp = $tmp; startedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    checks = [ordered]@{}; app = $null; dialog = $null; error = ''
}
function Set-Check {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    $summary.checks[$Name] = [pscustomobject]@{ Pass = $Cond; Detail = $Detail }
}
function Kill-TestProcesses {
    param([string]$PathPrefix)
    try {
        foreach ($p in @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.Contains($PathPrefix) })) {
            try { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue } catch { }
        }
    } catch { }
}
try {
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    foreach ($d in @('config', 'lib', 'ui')) {
        Copy-Item -LiteralPath (Join-Path $v2 $d) -Destination $tmp -Recurse -Force
    }
    Get-ChildItem -LiteralPath $v2 -File -Filter '*.ps1' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $tmp -Force }
    Copy-Item -LiteralPath (Join-Path $here 'state-monitor-stub.ps1') -Destination (Join-Path $tmp 'state-monitor.ps1') -Force
    Copy-Item -LiteralPath (Join-Path $here 'auto-loop-stub.ps1') -Destination (Join-Path $tmp 'auto-loop.ps1') -Force
    Copy-Item -LiteralPath (Join-Path $here 'swap-test-stub.ps1') -Destination (Join-Path $tmp 'swap-test.ps1') -Force
    Copy-Item -LiteralPath (Join-Path $here 'driver.ps1') -Destination (Join-Path $tmp 'driver.ps1') -Force
    Copy-Item -LiteralPath (Join-Path $here 'dialog-driver.ps1') -Destination (Join-Path $tmp 'dialog-driver.ps1') -Force
    $outUi = Join-Path $tmp 'out\ui'
    New-Item -ItemType Directory -Force -Path $outUi | Out-Null

    # 预置计数器（新口径：主可打 6、主+从 10；未勾选上限 6，勾选上限 10）
    $counterLog = Join-Path $tmp 'counter-prep.log'
    & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $tmp 'counter.ps1') -Set -HostTickets 6 -HostStamina 80 -GuestTickets 4 -GuestStamina 70 -TicketCost 1 -StaminaCost 10 2>&1 | Out-File -LiteralPath $counterLog -Encoding UTF8
    if ($LASTEXITCODE -ne 0) { throw ('计数器预置失败，退出码 {0}' -f $LASTEXITCODE) }
    $bindings = [pscustomobject]@{ host = 111; guest = 222; savedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') }
    [IO.File]::WriteAllText((Join-Path $outUi 'bindings.json'), ($bindings | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))

    # 仅在临时副本里：跳过抢焦点、关闭时免确认，并在 Show-UiApp 末尾注入测试 driver。
    $appPath = Join-Path $tmp 'ui\App.ps1'
    $appText = [IO.File]::ReadAllText($appPath, [Text.Encoding]::UTF8)
    if ($appText.Contains('$script:UiCtl.Form.Activate()')) {
        $appText = $appText.Replace('$script:UiCtl.Form.Activate()', 'if (-not $env:V2_UI_TEST_DRIVER) { $script:UiCtl.Form.Activate() }')
    }
    $closePattern = 'if \(\$null -ne \$script:UiState\.Worker\) \{(\r?\n\s*)\$r = \[System\.Windows\.Forms\.MessageBox\]::Show\(''后台任务仍在运行'
    if ($appText -match $closePattern) {
        $appText = [regex]::Replace($appText, $closePattern, { param($m) 'if ($null -ne $script:UiState.Worker -and -not $env:V2_UI_TEST_DRIVER) {' + $m.Groups[1].Value + '$r = [System.Windows.Forms.MessageBox]::Show(''后台任务仍在运行' })
    }
    $runOld = '    [System.Windows.Forms.Application]::Run($form)'
    if (-not $appText.Contains($runOld)) { throw '找不到 App.ps1 的 Application.Run 注入点。' }
    $hook = @'
    if ($env:V2_UI_TEST_DRIVER) {
        $script:UiCtl.Form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
        $script:UiCtl.Form.Location = New-Object System.Drawing.Point(-3200, 0)
        $script:UiCtl.Form.ShowInTaskbar = $false
        . $env:V2_UI_TEST_DRIVER
    }
    [System.Windows.Forms.Application]::Run($form)
'@
    $appText = $appText.Replace($runOld, $hook)
    [IO.File]::WriteAllText($appPath, $appText, (New-Object System.Text.UTF8Encoding($true)))

    # ---- 1) App UI 自测 ----
    $env:V2_UI_TEST_DRIVER = Join-Path $tmp 'driver.ps1'
    $env:V2_UI_TEST_RESULT = Join-Path $tmp 'app-result.json'
    $env:V2_UI_TEST_SCREENSHOT = Join-Path $tmp 'app-shot.png'
    $env:V2_UI_TEST_COPYROOT = $tmp
    $appOut = Join-Path $tmp 'app-stdout.txt'; $appErr = Join-Path $tmp 'app-stderr.txt'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = ('-NoProfile -STA -ExecutionPolicy Bypass -File "' + (Join-Path $tmp 'ui.ps1') + '" -HostHwnd 111 -GuestHwnd 222')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $appOutTask = $p.StandardOutput.ReadToEndAsync()
    $appErrTask = $p.StandardError.ReadToEndAsync()
    $exited = $p.WaitForExit(45000)
    if (-not $exited) {
        try { & taskkill.exe /PID $p.Id /T /F | Out-Null } catch { }
        throw '临时 UI 进程 45 秒内未退出。'
    }
    [void]$p.WaitForExit()
    $appStdOutText = $appOutTask.Result
    $appStdErrText = $appErrTask.Result
    [IO.File]::WriteAllText($appOut, $appStdOutText, (New-Object System.Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText($appErr, $appStdErrText, (New-Object System.Text.UTF8Encoding($false)))
    if (-not (Test-Path -LiteralPath $env:V2_UI_TEST_RESULT)) { throw 'App UI 自测没有产出 app-result.json。' }
    $app = Get-Content -Raw -Encoding UTF8 -LiteralPath $env:V2_UI_TEST_RESULT | ConvertFrom-Json
    $summary.app = $app
    $summary.appStdErrTail = @(Get-Content -LiteralPath $appErr -Encoding UTF8 -ErrorAction SilentlyContinue -Tail 10)
    $summary.appStdOutTail = @(Get-Content -LiteralPath $appOut -Encoding UTF8 -ErrorAction SilentlyContinue -Tail 10)

    Set-Check 'app_exited_0' ($p.ExitCode -eq 0) ("exit=$($p.ExitCode)")
    Set-Check 'app_result_completed' ([bool]$app.completed)
    Set-Check 'app_errors_empty' (@($app.errors).Count -eq 0) ("errors=" + (@($app.errors) -join ' | '))
    Set-Check 'app_form_size' (($app.clientSize[0] -eq 936) -and ($app.clientSize[1] -eq 960)) ("size=$($app.clientSize -join 'x')")
    $appChecks = @($app.checks)
    foreach ($c in $appChecks) { Set-Check ('app: ' + [string]$c.Name) ([bool]$c.Pass) ([string]$c.Detail) }
    Set-Check 'app_check_count' ($appChecks.Count -ge 20) ("checks=$($appChecks.Count)")
    $shotInitial = [string]$app.screenshot_initial
    $shotRunning = [string]$app.screenshot_running
    $shotFinal = [string]$app.screenshot_final
    $shotTestPanel = [string]($app.PSObject.Properties['screenshot_test-panel'] | ForEach-Object { $_.Value })
    Set-Check 'app_initial_screenshot_exists' ([bool]($shotInitial -and (Test-Path -LiteralPath $shotInitial))) ("shot=$shotInitial")
    Set-Check 'app_running_screenshot_exists' ([bool]($shotRunning -and (Test-Path -LiteralPath $shotRunning))) ("shot=$shotRunning")
    Set-Check 'app_final_screenshot_exists' ([bool]($shotFinal -and (Test-Path -LiteralPath $shotFinal))) ("shot=$shotFinal")
    Set-Check 'app_test_panel_screenshot_exists' ([bool]($shotTestPanel -and (Test-Path -LiteralPath $shotTestPanel))) ("shot=$shotTestPanel")
    if ($shotInitial -and (Test-Path -LiteralPath $shotInitial)) { Copy-Item -LiteralPath $shotInitial -Destination (Join-Path $v2 'out\ui-v2-new-buttons-screenshot.png') -Force }
    if ($shotRunning -and (Test-Path -LiteralPath $shotRunning)) { Copy-Item -LiteralPath $shotRunning -Destination (Join-Path $v2 'out\ui-v2-autoloop-running-screenshot.png') -Force }
    if ($shotFinal -and (Test-Path -LiteralPath $shotFinal)) { Copy-Item -LiteralPath $shotFinal -Destination (Join-Path $v2 'out\ui-v2-autoloop-final-screenshot.png') -Force }
    if ($shotTestPanel -and (Test-Path -LiteralPath $shotTestPanel)) { Copy-Item -LiteralPath $shotTestPanel -Destination (Join-Path $v2 'out\ui-v2-test-panel-screenshot.png') -Force }

    # App 自测里模拟了一次“成功进入战斗”计数；重置计数器，保证后面的计数器面板测试从干净状态开始。
    $resetLog = Join-Path $tmp 'counter-reset.log'
    & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $tmp 'counter.ps1') -Set -HostTickets 6 -HostStamina 80 -GuestTickets 4 -GuestStamina 70 -TicketCost 1 -StaminaCost 10 -ResetGames 2>&1 | Out-File -LiteralPath $resetLog -Encoding UTF8
    if ($LASTEXITCODE -ne 0) { throw ('计数器重置失败，退出码 {0}' -f $LASTEXITCODE) }

    # ---- 2) 计数器设置面板自测 ----
    $env:V2_UI_TEST_DIALOG_RESULT = Join-Path $tmp 'dialog-result.json'
    $env:V2_UI_TEST_DIALOG_SCREENSHOT = Join-Path $tmp 'dialog-shot.png'
    $env:V2_UI_TEST_COPYROOT = $tmp
    $dlgOut = Join-Path $tmp 'dialog-stdout.txt'; $dlgErr = Join-Path $tmp 'dialog-stderr.txt'
    $psi2 = New-Object System.Diagnostics.ProcessStartInfo
    $psi2.FileName = 'powershell.exe'
    $psi2.Arguments = ('-NoProfile -STA -ExecutionPolicy Bypass -File "' + (Join-Path $tmp 'dialog-driver.ps1') + '"')
    $psi2.UseShellExecute = $false
    $psi2.CreateNoWindow = $true
    $psi2.RedirectStandardOutput = $true
    $psi2.RedirectStandardError = $true
    $p2 = [System.Diagnostics.Process]::Start($psi2)
    $dlgOutTask = $p2.StandardOutput.ReadToEndAsync()
    $dlgErrTask = $p2.StandardError.ReadToEndAsync()
    $exited2 = $p2.WaitForExit(30000)
    if (-not $exited2) {
        try { & taskkill.exe /PID $p2.Id /T /F | Out-Null } catch { }
        throw '计数器对话框自测进程 30 秒内未退出。'
    }
    [void]$p2.WaitForExit()
    $dlgStdOutText = $dlgOutTask.Result
    $dlgStdErrText = $dlgErrTask.Result
    [IO.File]::WriteAllText($dlgOut, $dlgStdOutText, (New-Object System.Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText($dlgErr, $dlgStdErrText, (New-Object System.Text.UTF8Encoding($false)))
    if (-not (Test-Path -LiteralPath $env:V2_UI_TEST_DIALOG_RESULT)) { throw '对话框自测没有产出 dialog-result.json。' }
    $dlg = Get-Content -Raw -Encoding UTF8 -LiteralPath $env:V2_UI_TEST_DIALOG_RESULT | ConvertFrom-Json
    $summary.dialog = $dlg
    $summary.dialogStdErrTail = @(Get-Content -LiteralPath $dlgErr -Encoding UTF8 -ErrorAction SilentlyContinue -Tail 10)
    Set-Check 'dialog_exited_0' ($p2.ExitCode -eq 0) ("exit=$($p2.ExitCode)")
    Set-Check 'dialog_error_empty' ([string]::IsNullOrEmpty([string]$dlg.error)) ("error=$($dlg.error)")
    Set-Check 'dialog_initial_values' ([int]$dlg.initial.hostTickets -eq 6 -and [int]$dlg.initial.hostStamina -eq 80 -and [int]$dlg.initial.guestTickets -eq 4 -and [int]$dlg.initial.guestStamina -eq 70 -and [int]$dlg.initial.ticketCost -eq 1 -and [int]$dlg.initial.staminaCost -eq 10) ("initial=" + ($dlg.initial | ConvertTo-Json -Compress))
    Set-Check 'dialog_preview_capacity' (([string]$dlg.preview).Contains('3 局') -and ([string]$dlg.preview).Contains('5 局') -and ([string]$dlg.preview).Contains('已成功开打：0 局')) ("preview=$($dlg.preview)")
    Set-Check 'dialog_save_values' ([bool]$dlg.saved.initialized -and [int]$dlg.saved.hostTickets -eq 7 -and [int]$dlg.saved.hostStamina -eq 90 -and [int]$dlg.saved.guestTickets -eq 5 -and [int]$dlg.saved.guestStamina -eq 60 -and [int]$dlg.saved.ticketCost -eq 2 -and [int]$dlg.saved.staminaCost -eq 15) ("saved=" + ($dlg.saved | ConvertTo-Json -Compress))
    Set-Check 'dialog_save_button' ([bool]$dlg.saveButtonFound -and [string]$dlg.showDialogResult -eq 'OK') ("button=$($dlg.saveButtonFound); show=$($dlg.showDialogResult)")
    Set-Check 'dialog_screenshot_exists' ([bool]($dlg.screenshot -and (Test-Path -LiteralPath $dlg.screenshot))) ("shot=$($dlg.screenshot)")
    if ($dlg.screenshot -and (Test-Path -LiteralPath $dlg.screenshot)) { Copy-Item -LiteralPath $dlg.screenshot -Destination (Join-Path $v2 'out\ui-v2-counter-dialog-screenshot.png') -Force }
} catch {
    $summary.error = [string]$_.Exception.Message
    Set-Check 'harness_error' $false $summary.error
} finally {
    $summary.finishedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    try { [IO.File]::WriteAllText((Join-Path $v2 'out\ui-v2-new-buttons-test.json'), ($summary | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false))) } catch { }
    Kill-TestProcesses -PathPrefix $tmp
    if (Test-Path -LiteralPath $tmp) {
        try { Remove-Item -LiteralPath $tmp -Recurse -Force } catch { }
    }
}
$failed = @($summary.checks.GetEnumerator() | Where-Object { -not $_.Value.Pass })
if ($failed.Count -eq 0 -and -not $summary.error) {
    Write-Host ("UI 自测全部通过：{0} 项" -f $summary.checks.Count) -ForegroundColor Green
    exit 0
}
Write-Host ("UI 自测失败 {0} 项 / 共 {1} 项" -f $failed.Count, $summary.checks.Count) -ForegroundColor Red
if ($summary.error) { Write-Host ("harness: " + $summary.error) -ForegroundColor Red }
foreach ($f in $failed) { Write-Host ("[FAIL] {0} {1}" -f $f.Key, $f.Value.Detail) -ForegroundColor Red }
exit 1
