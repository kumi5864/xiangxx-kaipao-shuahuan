# 在临时副本的 Show-UiApp 作用域内加载；只操作测试副本 UI，不碰游戏窗口。
$script:V2UiTestResultPath = $env:V2_UI_TEST_RESULT
$script:V2UiTestScreenshotBase = $env:V2_UI_TEST_SCREENSHOT
$script:V2UiTestCopyRoot = $env:V2_UI_TEST_COPYROOT
$script:V2UiTest = @{
    Step = 'init'; Started = Get-Date; ClickedAt = $null; StopClickedAt = $null; SwapClickedAt = $null
    Errors = @(); Checks = @(); Result = [ordered]@{}
}

function script:Add-V2UiTestCheck {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    $script:V2UiTest.Checks += [pscustomobject]@{ Name = $Name; Pass = $Cond; Detail = $Detail }
}

function script:Get-V2UiTestButtons {
    $keys = @('BtnInit', 'BtnRecalibrate', 'BtnRoom', 'BtnCopyJoin', 'BtnBattle', 'BtnTeam', 'BtnTeamBattle', 'BtnCounter', 'BtnStart', 'BtnStop', 'BtnTestToggle', 'BtnSwapTest')
    $o = @()
    foreach ($k in $keys) {
        $b = $script:UiCtl[$k]
        $o += [pscustomobject]@{
            Key = $k
            Text = $(if ($null -ne $b) { [string]$b.Text } else { '' })
            Enabled = $(if ($null -ne $b) { [bool]$b.Enabled } else { $false })
            Visible = $(if ($null -ne $b) { [bool]$b.Visible } else { $false })
            X = $(if ($null -ne $b) { [int]$b.Location.X } else { 0 })
            Y = $(if ($null -ne $b) { [int]$b.Location.Y } else { 0 })
            Width = $(if ($null -ne $b) { [int]$b.Width } else { 0 })
            Height = $(if ($null -ne $b) { [int]$b.Height } else { 0 })
            TextWidth = $(if ($null -ne $b) { [int][System.Windows.Forms.TextRenderer]::MeasureText([string]$b.Text, $b.Font).Width } else { 0 })
        }
    }
    return $o
}

function script:Test-V2UiButtonsFit {
    param($Buttons, [string[]]$Keys, [int]$MaxRight)
    foreach ($b in $Buttons) {
        if ($Keys -notcontains ([string]$b.Key)) { continue }
        if ([int]$b.Width -le 0) { return $false }
        if (([int]$b.X + [int]$b.Width) -gt $MaxRight) { return $false }
        if ([int]$b.TextWidth -gt ([int]$b.Width - 8)) { return $false }
    }
    return $true
}

function script:Get-V2UiTestSettingsRaw {
    try {
        $p = Get-V2AutoLoopSettingsPath
        if (-not (Test-Path -LiteralPath $p)) { return $null }
        return (Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json)
    } catch { return $null }
}

function script:Save-V2UiTestScreenshot {
    param([string]$Suffix)
    try {
        $form = $script:UiCtl.Form
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        try {
            $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
            $path = $script:V2UiTestScreenshotBase -replace '\.png$', ('-' + $Suffix + '.png')
            $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
            $script:V2UiTest.Result['screenshot_' + $Suffix] = $path
        } finally { $bmp.Dispose() }
    } catch {
        $script:V2UiTest.Errors += ('截图失败: ' + $_.Exception.Message)
    }
}

function script:Save-V2UiTestResult {
    try {
        $script:V2UiTest.Result['errors'] = @($script:V2UiTest.Errors)
        $script:V2UiTest.Result['checks'] = @($script:V2UiTest.Checks)
        $text = $script:V2UiTest.Result | ConvertTo-Json -Depth 10
        [IO.File]::WriteAllText($script:V2UiTestResultPath, $text, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

function script:Invoke-V2UiTestFinish {
    try {
        if ($null -ne $script:UiState.Worker) {
            try { Stop-UiProcessTree -Process $script:UiState.Worker.Process } catch { }
            try { $script:UiState.Worker.Process.Dispose() } catch { }
            $script:UiState.Worker = $null
            $script:UiState.WorkerKind = ''
            $script:UiState.RunningRoles = @()
            $script:UiState.WorkerTailSeen = 0
        }
    } catch { }
    $script:V2UiTest.Result['finishedAt'] = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    Save-V2UiTestResult
    try { $script:V2UiTestTimer.Stop() } catch { }
    try { $script:UiCtl.Form.Close() } catch { }
}

function script:Invoke-V2UiTestTick {
    $t = $script:V2UiTest
    try {
        $now = Get-Date
        if ($t.Step -eq 'init') {
            if ((($now - $t.Started).TotalMilliseconds) -lt 900) { return }
            $form = $script:UiCtl.Form
            $t.Result['formTitle'] = [string]$form.Text
            $t.Result['clientSize'] = @([int]$form.ClientSize.Width, [int]$form.ClientSize.Height)
            $t.Result['buttonsInitial'] = @(Get-V2UiTestButtons)
            $t.Result['stepCount'] = [int]$script:UiCtl.StepRows.Count
            $names = @()
            foreach ($d in @($script:UiCtl.StepDefs)) {
                if ($script:UiCtl.StepRows.ContainsKey([string]$d.id)) { $names += [string]$script:UiCtl.StepRows[[string]$d.id].Name.Text }
            }
            $t.Result['stepNames'] = $names
            $maxBottom = 0
            foreach ($r in $script:UiCtl.StepRows.Values) {
                $b = [int]$r.Row.Bottom
                if ($b -gt $maxBottom) { $maxBottom = $b }
            }
            $t.Result['stepPanelHeight'] = [int]$script:UiCtl.StepPanel.ClientSize.Height
            $t.Result['stepLastBottom'] = $maxBottom
            $t.Result['counterSummaryInitial'] = [string]$script:UiCtl.CounterSummary.Text
            $t.Result['loopProgressInitial'] = [string]$script:UiCtl.LoopProgress.Text
            $t.Result['allowSwapInitial'] = [bool]$script:UiCtl.ChkAllowSwap.Checked
            $t.Result['allowSwapEnabledInitial'] = [bool]$script:UiCtl.ChkAllowSwap.Enabled
            $t.Result['testPanelVisibleInitial'] = [bool]$script:UiCtl.TestPanel.Visible
            $t.Result['swapTestVisibleInitial'] = [bool]$script:UiCtl.BtnSwapTest.Visible
            $t.Result['testToggleTextInitial'] = [string]$script:UiCtl.BtnTestToggle.Text
            $t.Result['numLimitInitial'] = [int]$script:UiCtl.NumLimit.Value
            $t.Result['limitEstimateInitial'] = [string]$script:UiCtl.LimitEstimate.Text
            $t.Result['limitManualInitial'] = [bool]$script:UiState.LimitManual
            $t.Result['numBattleMaxInitial'] = [int]$script:UiCtl.NumBattleMax.Value
            $t.Result['battleMaxLabel'] = [string]$script:UiCtl.BattleMaxLabel.Text
            $t.Result['layout'] = [ordered]@{
                clientWidth = [int]$form.ClientSize.Width; clientHeight = [int]$form.ClientSize.Height
                hostCardWidth = [int]$script:UiCtl.Cards['host'].Panel.Width
                guestCardWidth = [int]$script:UiCtl.Cards['guest'].Panel.Width
                guestCardRight = [int]($script:UiCtl.Cards['guest'].Panel.Location.X + $script:UiCtl.Cards['guest'].Panel.Width)
                testPanelWidth = [int]$script:UiCtl.TestPanel.Width
                stepPanelWidth = [int]$script:UiCtl.StepPanel.Width
                logBoxWidth = [int]$script:UiCtl.LogBox.Width
                contentRight = 920
            }
            Save-V2UiTestScreenshot -Suffix 'initial'

            $btns = @($t.Result['buttonsInitial'])
            $labels = @($btns | ForEach-Object { $_.Text })
            $expected = @('初始化', '重新校准分辨率', '开始/建房', '复制邀请码→从机进房', '检测是否开始', '上局确认', '上局确认→检测是否开始', '计数器', '开始', '中断', '测试 ▸', '主从切换测试')
            Add-V2UiTestCheck '按下开始前：12 个按钮和标签' ($btns.Count -eq 12 -and ($labels -join '|') -eq ($expected -join '|')) ("count=$($btns.Count); labels=" + ($labels -join '|'))
            $mainKeys = @('BtnInit', 'BtnRecalibrate', 'BtnCounter', 'BtnTestToggle', 'BtnStart', 'BtnStop')
            $panelKeysEarly = @('BtnRoom', 'BtnCopyJoin', 'BtnBattle', 'BtnTeam', 'BtnTeamBattle', 'BtnSwapTest')
            $lay = $t.Result['layout']
            Add-V2UiTestCheck '窗口缩窄：ClientSize 936x960、卡片各444、内部 panel/log 各904、右边界920' ([int]$lay.clientWidth -eq 936 -and [int]$lay.clientHeight -eq 960 -and [int]$lay.hostCardWidth -eq 444 -and [int]$lay.guestCardWidth -eq 444 -and [int]$lay.guestCardRight -eq 920 -and [int]$lay.testPanelWidth -eq 904 -and [int]$lay.stepPanelWidth -eq 904 -and [int]$lay.logBoxWidth -eq 904) ("layout=" + ($lay | ConvertTo-Json -Compress))
            Add-V2UiTestCheck '窗口缩窄：主按钮全部在 16..920 内、测试区按钮在 904 内、文字都不截断' ((Test-V2UiButtonsFit -Buttons $btns -Keys $mainKeys -MaxRight 920) -and (Test-V2UiButtonsFit -Buttons $btns -Keys $panelKeysEarly -MaxRight 904)) ("mainFit=" + (Test-V2UiButtonsFit -Buttons $btns -Keys $mainKeys -MaxRight 920) + "; panelFit=" + (Test-V2UiButtonsFit -Buttons $btns -Keys $panelKeysEarly -MaxRight 904))
            $mainVisible = @($btns | Where-Object { $_.Visible })
            $row1 = @($mainVisible | Where-Object { $_.Y -eq 206 } | Sort-Object X)
            $row2 = @($mainVisible | Where-Object { $_.Y -eq 250 } | Sort-Object X)
            $row1Labels = @($row1 | ForEach-Object { $_.Text })
            $row2Labels = @($row2 | ForEach-Object { $_.Text })
            Add-V2UiTestCheck '主界面只有两行按钮：第1行 初始化/重新校准分辨率/计数器/测试，第2行 开始/中断' ($mainVisible.Count -eq 6 -and ($row1Labels -join '|') -eq '初始化|重新校准分辨率|计数器|测试 ▸' -and ($row2Labels -join '|') -eq '开始|中断') ("visible=$($mainVisible.Count); row1=$(($row1Labels -join '|')); row2=$(($row2Labels -join '|'))")
            $panelKeys = @('BtnRoom', 'BtnCopyJoin', 'BtnBattle', 'BtnTeam', 'BtnTeamBattle', 'BtnSwapTest')
            $panelVisible = @($btns | Where-Object { $panelKeys -contains $_.Key -and $_.Visible })
            Add-V2UiTestCheck '红框动作全部收进测试折叠区且默认隐藏（6 个）' (-not $t.Result['testPanelVisibleInitial'] -and $panelVisible.Count -eq 0 -and $t.Result['testToggleTextInitial'] -eq '测试 ▸') ("panelVisible=$($t.Result['testPanelVisibleInitial']); visiblePanelButtons=$($panelVisible.Key -join ',')")
            $stopBtn = @($btns | Where-Object { $_.Key -eq 'BtnStop' })[0]
            $startBtn = @($btns | Where-Object { $_.Key -eq 'BtnStart' })[0]
            $otherEnabled = @($btns | Where-Object { $_.Key -notin @('BtnStop') -and -not $_.Enabled })
            Add-V2UiTestCheck '按下开始前：开始可用、中断不可用、其余动作可用' ($startBtn.Enabled -and -not $stopBtn.Enabled -and $otherEnabled.Count -eq 0) ("start=$($startBtn.Enabled); stop=$($stopBtn.Enabled); disabled=$($otherEnabled.Key -join ',')")
            Add-V2UiTestCheck '按下开始前：允许主从切换默认勾选且可用' ($t.Result['allowSwapInitial'] -and $t.Result['allowSwapEnabledInitial'])
            Add-V2UiTestCheck '按下开始前：单次战斗最长时间默认 20 分钟、标签正确' ([int]$t.Result['numBattleMaxInitial'] -eq 20 -and [string]$t.Result['battleMaxLabel'] -eq '单次战斗最长时间') ("value=$($t.Result['numBattleMaxInitial']); label=$($t.Result['battleMaxLabel'])")
            Add-V2UiTestCheck '按下开始前：7 步步骤灯且不超出面板' ($t.Result['stepCount'] -eq 7 -and @($t.Result['stepNames']).Count -eq 7 -and [int]$t.Result['stepLastBottom'] -le [int]$t.Result['stepPanelHeight']) ("steps=$($t.Result['stepCount']); lastBottom=$($t.Result['stepLastBottom']); panel=$($t.Result['stepPanelHeight'])")
            Add-V2UiTestCheck '按下开始前：循环上限输入默认 10 局、预估 10 局、进度显示当前 0 / 上限 10' ([int]$t.Result['numLimitInitial'] -eq 10 -and ([string]$t.Result['limitEstimateInitial']).Contains('10') -and ([string]$t.Result['loopProgressInitial']).Contains('当前 0 / 上限 10 局') -and ([string]$t.Result['loopProgressInitial']).Contains('未运行')) ("limit=$($t.Result['numLimitInitial']); estimate=$($t.Result['limitEstimateInitial']); progress=$($t.Result['loopProgressInitial'])")
            $summaryLines = @(([string]$t.Result['counterSummaryInitial']) -split "`r?`n")
            Add-V2UiTestCheck '按下开始前：计数器摘要为两行（主剩余票/体力/主可打；从剩余票/体力/从可打+合计可打）' ($summaryLines.Count -eq 2 -and $summaryLines[0].Contains('主剩余票 6 体力 80 主可打6次') -and $summaryLines[1].Contains('从剩余票 4 体力 70 从可打4次') -and $summaryLines[1].Contains('合计可打10 次')) ("actual=$($t.Result['counterSummaryInitial'])")

            # 单次战斗最长时间：改值后要落盘持久化。
            $script:UiCtl.NumBattleMax.Value = 25
            $t.Result['numBattleMaxAfterChange'] = [int]$script:UiCtl.NumBattleMax.Value
            $battleMaxSettings = Get-V2UiTestSettingsRaw
            Add-V2UiTestCheck '单次战斗最长时间改成 25 分钟后设置持久化' ([int]$t.Result['numBattleMaxAfterChange'] -eq 25 -and $null -ne $battleMaxSettings -and [int]$battleMaxSettings.battleMaxMinutes -eq 25) ("value=$($t.Result['numBattleMaxAfterChange']); settings=" + ($battleMaxSettings | ConvertTo-Json -Compress))

            # 测试折叠区：展开/收起（默认收起），以及展开后的六个按钮。
            $script:UiCtl.BtnTestToggle.PerformClick()
            $expandedVisible = [bool]$script:UiCtl.TestPanel.Visible
            $expandedButtons = @(Get-V2UiTestButtons | Where-Object { $panelKeys -contains $_.Key -and $_.Visible } | ForEach-Object { $_.Text })
            $expandedSettings = Get-V2UiTestSettingsRaw
            $expandedText = [string]$script:UiCtl.BtnTestToggle.Text
            Save-V2UiTestScreenshot -Suffix 'test-panel'
            Add-V2UiTestCheck '点「测试」展开：6 个辅助按钮出现、文字 测试 ▾、设置持久化 showTest=True' ($expandedVisible -and $expandedButtons.Count -eq 6 -and $expandedText -eq '测试 ▾' -and $null -ne $expandedSettings -and [bool]$expandedSettings.showTest) ("visible=$expandedVisible; buttons=" + ($expandedButtons -join ',') + "; text=$expandedText")
            $script:UiCtl.BtnTestToggle.PerformClick()
            $collapsedVisible = [bool]$script:UiCtl.TestPanel.Visible
            $collapsedSettings = Get-V2UiTestSettingsRaw
            $collapsedText = [string]$script:UiCtl.BtnTestToggle.Text
            Add-V2UiTestCheck '再点「测试」收起：辅助按钮重新隐藏、文字 测试 ▸、设置持久化 showTest=False' (-not $collapsedVisible -and $collapsedText -eq '测试 ▸' -and $null -ne $collapsedSettings -and -not [bool]$collapsedSettings.showTest)

            # 取消/恢复勾选，验证上限按新口径切换并持久化（此时还没有进度上下文）。
            $script:UiCtl.ChkAllowSwap.Checked = $false
            $t.Result['loopProgressSwapOff'] = [string]$script:UiCtl.LoopProgress.Text
            $t.Result['numLimitSwapOff'] = [int]$script:UiCtl.NumLimit.Value
            $t.Result['estimateSwapOff'] = [string]$script:UiCtl.LimitEstimate.Text
            $setOff = Get-V2UiTestSettingsRaw
            $t.Result['settingsAfterSwapOff'] = $setOff
            Add-V2UiTestCheck '未勾选主从切换：上限=房主可打 6 局，输入/预估/进度同步且设置为 False' ([int]$t.Result['numLimitSwapOff'] -eq 6 -and ([string]$t.Result['estimateSwapOff']).Contains('6') -and ([string]$t.Result['loopProgressSwapOff']).Contains('当前 0 / 上限 6') -and $null -ne $setOff -and -not [bool]$setOff.allowSwap) ("limit=$($t.Result['numLimitSwapOff']); progress=$($t.Result['loopProgressSwapOff']); settings=" + ($setOff | ConvertTo-Json -Compress))
            $script:UiCtl.ChkAllowSwap.Checked = $true
            $t.Result['loopProgressSwapOn'] = [string]$script:UiCtl.LoopProgress.Text
            $t.Result['numLimitSwapOn'] = [int]$script:UiCtl.NumLimit.Value
            $t.Result['estimateSwapOn'] = [string]$script:UiCtl.LimitEstimate.Text
            $setOn = Get-V2UiTestSettingsRaw
            $t.Result['settingsAfterSwapOn'] = $setOn
            Add-V2UiTestCheck '重新勾选主从切换：上限=房主可打6 + 从机可打4 = 10 局，设置为 True' ([int]$t.Result['numLimitSwapOn'] -eq 10 -and ([string]$t.Result['estimateSwapOn']).Contains('10') -and ([string]$t.Result['loopProgressSwapOn']).Contains('当前 0 / 上限 10') -and $null -ne $setOn -and [bool]$setOn.allowSwap) ("limit=$($t.Result['numLimitSwapOn']); progress=$($t.Result['loopProgressSwapOn']); settings=" + ($setOn | ConvertTo-Json -Compress))

            # 手动改上限：允许超过/低于预估，界面显示预估值但当前上限采用手动值。
            $script:UiCtl.NumLimit.Value = 5
            $t.Result['numLimitManual'] = [int]$script:UiCtl.NumLimit.Value
            $t.Result['estimateAfterManual'] = [string]$script:UiCtl.LimitEstimate.Text
            $t.Result['progressAfterManual'] = [string]$script:UiCtl.LoopProgress.Text
            $t.Result['limitManualFlag'] = [bool]$script:UiState.LimitManual
            Add-V2UiTestCheck '手动把循环上限改成 5：输入值 5、仍显示预估 10、进度用上限 5' ([int]$t.Result['numLimitManual'] -eq 5 -and ([string]$t.Result['estimateAfterManual']).Contains('10') -and ([string]$t.Result['progressAfterManual']).Contains('当前 0 / 上限 5') -and [bool]$t.Result['limitManualFlag']) ("limit=$($t.Result['numLimitManual']); estimate=$($t.Result['estimateAfterManual']); progress=$($t.Result['progressAfterManual'])")

            $env:V2_UI_TEST_AUTOLOOP_SLEEP_MS = '60000'
            $env:V2_UI_TEST_AUTOLOOP_SPAWN_CHILD = '1'
            $env:V2_UI_TEST_SWAPTEST_SLEEP_MS = '1200'
            $script:UiCtl.BtnStart.PerformClick()
            $t.ClickedAt = $now
            $t.Step = 'workerStart'
            return
        }

        if ($t.Step -eq 'workerStart') {
            $argsFile = Join-Path $script:V2UiTestCopyRoot 'out\ui\test-autoloop-args.json'
            $ctxFile = Join-Path $script:V2UiTestCopyRoot 'out\ui\autoloop_progress.json'
            $childPidFile = Join-Path $script:V2UiTestCopyRoot 'out\ui\test-autoloop-child.pid'
            $w = $script:UiState.Worker
            if ($null -eq $w -or -not (Test-Path -LiteralPath $argsFile) -or -not (Test-Path -LiteralPath $ctxFile) -or -not (Test-Path -LiteralPath $childPidFile)) {
                if (($now - $t.ClickedAt).TotalMilliseconds -gt 15000) { throw '自动循环 worker 未在 15 秒内启动并写出参数/进度/子进程文件。' }
                return
            }
            if (-not ([string]$script:UiCtl.LoopProgress.Text).Contains('当前 0 / 上限 5') -or -not ([string]$script:UiCtl.LoopProgress.Text).Contains('运行中')) {
                if (($now - $t.ClickedAt).TotalMilliseconds -gt 15000) { throw '自动循环启动后 UI 循环进度未在 15 秒内显示当前 0 / 上限 5 / 运行中。' }
                return
            }
            $t.Result['rootPid'] = [int]$w.Process.Id
            $t.Result['childPid'] = [int](Get-Content -Raw -Encoding UTF8 -LiteralPath $childPidFile)
            $t.Result['workerKindDuringAutoLoop'] = [string]$script:UiState.WorkerKind
            $t.Result['buttonsDuringAutoLoop'] = @(Get-V2UiTestButtons)
            $t.Result['allowSwapEnabledDuring'] = [bool]$script:UiCtl.ChkAllowSwap.Enabled
            $t.Result['numBattleMaxEnabledDuring'] = [bool]$script:UiCtl.NumBattleMax.Enabled
            $t.Result['statusLabelDuring'] = [string]$script:UiCtl.StatusLabel.Text
            $a = Get-Content -Raw -Encoding UTF8 -LiteralPath $argsFile | ConvertFrom-Json
            $t.Result['autoLoopArgs'] = [ordered]@{ HostHwnd = [string]$a.HostHwnd; GuestHwnd = [string]$a.GuestHwnd; Confirm = [bool]$a.Confirm; Limit = [string]$a.Limit; LogPath = [string]$a.LogPath }
            $t.WorkerLogPath = [string]$a.LogPath
            $ctx = Get-Content -Raw -Encoding UTF8 -LiteralPath $ctxFile | ConvertFrom-Json
            $t.Result['progressContextAtStart'] = [ordered]@{ running = [bool]$ctx.running; status = [string]$ctx.status; startGames = [int]$ctx.startGames; limit = [int]$ctx.limit; allowSwap = [bool]$ctx.allowSwap }
            $t.Result['loopProgressDuring'] = [string]$script:UiCtl.LoopProgress.Text
            Save-V2UiTestScreenshot -Suffix 'running'

            $btns = @($t.Result['buttonsDuringAutoLoop'])
            $stopBtn = @($btns | Where-Object { $_.Key -eq 'BtnStop' })[0]
            $startBtn = @($btns | Where-Object { $_.Key -eq 'BtnStart' })[0]
            $enabledOthers = @($btns | Where-Object { $_.Key -notin @('BtnStop') -and $_.Enabled })
            Add-V2UiTestCheck '开始后：worker 类型=autoloop，参数 Host=111/Guest=222/Confirm=True/手动上限=5' ($t.Result['workerKindDuringAutoLoop'] -eq 'autoloop' -and [string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and [bool]$a.Confirm -and [string]$a.Limit -eq '5') ("kind=$($t.Result['workerKindDuringAutoLoop']); args=" + ($a | ConvertTo-Json -Compress))
            Add-V2UiTestCheck '自动循环运行中：中断可用、开始和其他动作禁用、勾选框禁用' ($stopBtn.Enabled -and -not $startBtn.Enabled -and $enabledOthers.Count -eq 0 -and -not $t.Result['allowSwapEnabledDuring']) ("stop=$($stopBtn.Enabled); start=$($startBtn.Enabled); enabledOther=$($enabledOthers.Key -join ',')")
            Add-V2UiTestCheck '自动循环运行中：单次战斗最长时间输入禁用' (-not $t.Result['numBattleMaxEnabledDuring']) ("enabled=$($t.Result['numBattleMaxEnabledDuring'])")
            Add-V2UiTestCheck '自动循环运行中：状态条显示可中断' (([string]$t.Result['statusLabelDuring']).Contains('可中断')) ("status=$($t.Result['statusLabelDuring'])")
            Add-V2UiTestCheck '自动循环运行中：进度当前 0 / 上限 5（手动值），状态运行中' (([string]$t.Result['loopProgressDuring']).Contains('当前 0 / 上限 5') -and ([string]$t.Result['loopProgressDuring']).Contains('运行中')) ("progress=$($t.Result['loopProgressDuring'])")
            Add-V2UiTestCheck '自动循环 worker 已写上下文：startGames=0、limit=5、allowSwap=True' ([bool]$ctx.running -and [int]$ctx.startGames -eq 0 -and [int]$ctx.limit -eq 5 -and [bool]$ctx.allowSwap)

            try { $t.Result['registerResult'] = Register-V2CounterBattleStarted } catch { $t.Errors += ('模拟进入战斗计数失败: ' + $_.Exception.Message) }
            $t.Step = 'progress'
            $t.IncrementAt = $now
            return
        }

        if ($t.Step -eq 'progress') {
            if (([string]$script:UiCtl.LoopProgress.Text).Contains('当前 1 / 上限 5')) {
                $t.Result['loopProgressAfterIncrement'] = [string]$script:UiCtl.LoopProgress.Text
                $t.Result['counterSummaryAfterIncrement'] = [string]$script:UiCtl.CounterSummary.Text
                $t.Result['buttonsBeforeStop'] = @(Get-V2UiTestButtons)
                $t.Result['workerStillRunningBeforeStop'] = ($null -ne $script:UiState.Worker)
                $t.Result['workerRootPidBeforeStop'] = $t.Result['rootPid']
                $t.Result['workerChildPidBeforeStop'] = $t.Result['childPid']
                Add-V2UiTestCheck '成功进战斗计数 +1 后进度实时变为当前 1 / 上限 5' (([string]$t.Result['loopProgressAfterIncrement']).Contains('当前 1 / 上限 5')) ("progress=$($t.Result['loopProgressAfterIncrement'])")
                Add-V2UiTestCheck '计数后计数器摘要同步：主可打5次、从可打4次、合计9次' (([string]$t.Result['counterSummaryAfterIncrement']).Contains('主可打5次') -and ([string]$t.Result['counterSummaryAfterIncrement']).Contains('从可打4次') -and ([string]$t.Result['counterSummaryAfterIncrement']).Contains('合计可打9 次')) ("summary=$($t.Result['counterSummaryAfterIncrement'])")
                $t.Step = 'stopClick'
                return
            }
            if (($now - $t.ClickedAt).TotalMilliseconds -gt 20000) { throw '进战斗计数后循环进度未在 20 秒内更新为当前 1 / 上限 5。' }
            return
        }

        if ($t.Step -eq 'stopClick') {
            $t.StopClickedAt = $now
            $t.Result['uiLogBeforeStopHasInterrupt'] = ([string]$script:UiCtl.LogBox.Text -match '中断')
            $script:UiCtl.BtnStop.PerformClick()
            $t.Step = 'stopped'
            return
        }

        if ($t.Step -eq 'stopped') {
            $rootPid = [int]$t.Result['rootPid']; $childPid = [int]$t.Result['childPid']
            $rootAlive = $false; $childAlive = $false
            try { $rootAlive = $null -ne (Get-Process -Id $rootPid -ErrorAction SilentlyContinue) } catch { }
            try { $childAlive = $null -ne (Get-Process -Id $childPid -ErrorAction SilentlyContinue) } catch { }
            if (($null -ne $script:UiState.Worker) -or $rootAlive -or $childAlive) {
                if (($now - $t.StopClickedAt).TotalMilliseconds -gt 6000) { throw '中断后 worker 或子进程仍在运行。' }
                return
            }
            $t.Result['buttonsAfterStop'] = @(Get-V2UiTestButtons)
            $t.Result['allowSwapEnabledAfterStop'] = [bool]$script:UiCtl.ChkAllowSwap.Enabled
            $t.Result['progressAfterStop'] = [string]$script:UiCtl.LoopProgress.Text
            $t.Result['uiLogAfterStop'] = [string]$script:UiCtl.LogBox.Text
            $t.Result['rootPidAfterStop'] = $rootPid; $t.Result['childPidAfterStop'] = $childPid
            $t.Result['rootAliveAfterStop'] = $rootAlive; $t.Result['childAliveAfterStop'] = $childAlive
            $t.Result['workerLogAfterStop'] = ''
            if ($t.WorkerLogPath -and (Test-Path -LiteralPath $t.WorkerLogPath)) {
                try { $t.Result['workerLogAfterStop'] = [string](Get-Content -Raw -Encoding UTF8 -LiteralPath $t.WorkerLogPath) } catch { }
            }
            $ctx = $null
            try { $ctx = Read-V2AutoLoopProgress } catch { }
            if ($null -ne $ctx) { $t.Result['progressContextAfterStop'] = [ordered]@{ running = [bool]$ctx.running; status = [string]$ctx.status; reason = [string]$ctx.reason; current = [int]$ctx.current; limit = [int]$ctx.limit } }

            $btns = @($t.Result['buttonsAfterStop'])
            $stopBtn = @($btns | Where-Object { $_.Key -eq 'BtnStop' })[0]
            $startBtn = @($btns | Where-Object { $_.Key -eq 'BtnStart' })[0]
            $disabledOthers = @($btns | Where-Object { $_.Key -ne 'BtnStop' -and -not $_.Enabled })
            Add-V2UiTestCheck '中断后：worker 与子进程都终止' (-not $rootAlive -and -not $childAlive) ("rootPid=$rootPid rootAlive=$rootAlive; childPid=$childPid childAlive=$childAlive")
            Add-V2UiTestCheck '中断后：worker 清空、开始可用、中断禁用、勾选框恢复' ($null -eq $script:UiState.Worker -and $startBtn.Enabled -and -not $stopBtn.Enabled -and $disabledOthers.Count -eq 0 -and $t.Result['allowSwapEnabledAfterStop']) ("start=$($startBtn.Enabled); stop=$($stopBtn.Enabled); disabled=$($disabledOthers.Key -join ',')")
            Add-V2UiTestCheck '中断后：UI 日志和 worker 日志都说明已中断' (([string]$t.Result['uiLogAfterStop']).Contains('自动循环已中断') -and ([string]$t.Result['workerLogAfterStop']).Contains('已中断')) ("uiLogHit=$(([string]$t.Result['uiLogAfterStop']).Contains('自动循环已中断')); workerLogHit=$(([string]$t.Result['workerLogAfterStop']).Contains('已中断'))")
            Add-V2UiTestCheck '中断后：进度显示当前 1 / 上限 5 且状态已中断' (([string]$t.Result['progressAfterStop']).Contains('当前 1 / 上限 5') -and ([string]$t.Result['progressAfterStop']).Contains('已中断')) ("progress=$($t.Result['progressAfterStop'])")
            Add-V2UiTestCheck '中断后：进度上下文 running=False、status=interrupted、current=1、limit=5' ($null -ne $ctx -and -not [bool]$ctx.running -and [string]$ctx.status -eq 'interrupted' -and [int]$ctx.current -eq 1 -and [int]$ctx.limit -eq 5) ("ctx=" + $(if ($null -ne $ctx) { $ctx | ConvertTo-Json -Compress } else { 'null' }))
            $t.Step = 'checkbox'
            return
        }

        if ($t.Step -eq 'checkbox') {
            $script:UiCtl.ChkAllowSwap.Checked = $false
            $raw = Get-V2UiTestSettingsRaw
            $t.Result['settingsAfterStopSwapOff'] = $raw
            $script:UiCtl.ChkAllowSwap.Checked = $true
            $raw2 = Get-V2UiTestSettingsRaw
            $t.Result['settingsAfterStopSwapOn'] = $raw2
            Add-V2UiTestCheck '停止后勾选框仍可保存：False -> True' ($null -ne $raw -and -not [bool]$raw.allowSwap -and $null -ne $raw2 -and [bool]$raw2.allowSwap)
            $t.Step = 'testToggle'
            return
        }

        if ($t.Step -eq 'testToggle') {
            $script:UiCtl.BtnTestToggle.PerformClick()
            $panelVisible = [bool]$script:UiCtl.TestPanel.Visible
            $panelSettings = Get-V2UiTestSettingsRaw
            $panelText = [string]$script:UiCtl.BtnTestToggle.Text
            $shownPanelButtons = @(Get-V2UiTestButtons | Where-Object { @('BtnRoom', 'BtnCopyJoin', 'BtnBattle', 'BtnTeam', 'BtnTeamBattle', 'BtnSwapTest') -contains $_.Key -and $_.Visible } | ForEach-Object { $_.Text })
            $t.Result['testToggle'] = [ordered]@{
                panelVisible = $panelVisible; panelSettings = $panelSettings; panelText = $panelText; panelButtons = $shownPanelButtons
            }
            Add-V2UiTestCheck '停止后展开「测试」：六个辅助按钮全部出现、文字 测试 ▾、设置 showTest=True' ($panelVisible -and $shownPanelButtons.Count -eq 6 -and $panelText -eq '测试 ▾' -and $null -ne $panelSettings -and [bool]$panelSettings.showTest) ("visible=$panelVisible; text=$panelText; buttons=" + ($shownPanelButtons -join ','))
            $script:UiCtl.BtnSwapTest.PerformClick()
            $t.SwapClickedAt = $now
            $t.Step = 'swapStart'
            return
        }

        if ($t.Step -eq 'swapStart') {
            $argsFile = Join-Path $script:V2UiTestCopyRoot 'out\ui\test-swaptest-args.json'
            $w = $script:UiState.Worker
            if ($null -eq $w -or -not (Test-Path -LiteralPath $argsFile)) {
                if (($now - $t.SwapClickedAt).TotalMilliseconds -gt 15000) { throw '主从切换测试 worker 未在 15 秒内启动并写出参数。' }
                return
            }
            $a = Get-Content -Raw -Encoding UTF8 -LiteralPath $argsFile | ConvertFrom-Json
            $t.Result['swapTestArgs'] = [ordered]@{ HostHwnd = [string]$a.HostHwnd; GuestHwnd = [string]$a.GuestHwnd; Confirm = [bool]$a.Confirm; LogPath = [string]$a.LogPath }
            $t.Result['workerKindDuringSwapTest'] = [string]$script:UiState.WorkerKind
            $t.Result['buttonsDuringSwapTest'] = @(Get-V2UiTestButtons)
            $t.Result['allowSwapEnabledDuringSwapTest'] = [bool]$script:UiCtl.ChkAllowSwap.Enabled
            $btns = @($t.Result['buttonsDuringSwapTest'])
            $stopBtn = @($btns | Where-Object { $_.Key -eq 'BtnStop' })[0]
            $enabledOthers = @($btns | Where-Object { $_.Key -ne 'BtnStop' -and $_.Enabled })
            Add-V2UiTestCheck '主从切换测试按钮：worker 类型=swaptest，参数 Host=111/Guest=222/Confirm=True' ($t.Result['workerKindDuringSwapTest'] -eq 'swaptest' -and [string]$a.HostHwnd -eq '111' -and [string]$a.GuestHwnd -eq '222' -and [bool]$a.Confirm) ("kind=$($t.Result['workerKindDuringSwapTest']); args=" + ($a | ConvertTo-Json -Compress))
            Add-V2UiTestCheck '主从切换测试运行中：中断仍禁用、其他动作禁用' (-not $stopBtn.Enabled -and $enabledOthers.Count -eq 0) ("stop=$($stopBtn.Enabled); enabledOther=$($enabledOthers.Key -join ',')")
            $t.Step = 'swapExit'
            return
        }

        if ($t.Step -eq 'swapExit') {
            if ($null -ne $script:UiState.Worker) {
                if (($now - $t.SwapClickedAt).TotalMilliseconds -gt 20000) { throw '主从切换测试 worker 未在 20 秒内退出。' }
                return
            }
            $t.Result['buttonsAfterSwapTest'] = @(Get-V2UiTestButtons)
            $t.Result['workerKindAfterSwapTest'] = [string]$script:UiState.WorkerKind
            $btns = @($t.Result['buttonsAfterSwapTest'])
            $stopBtn = @($btns | Where-Object { $_.Key -eq 'BtnStop' })[0]
            $disabledOthers = @($btns | Where-Object { $_.Key -ne 'BtnStop' -and -not $_.Enabled })
            Add-V2UiTestCheck '主从切换测试结束后：按钮恢复、中断仍禁用' (-not $stopBtn.Enabled -and $disabledOthers.Count -eq 0 -and -not [bool]$script:UiState.Worker) ("stop=$($stopBtn.Enabled); disabled=$($disabledOthers.Key -join ',')")
            Save-UiBindings -HostHwnd 333 -GuestHwnd 444
            $t.Result['bindingsBeforeSync'] = [ordered]@{ Host = [long]$script:UiState.Bindings.Host; Guest = [long]$script:UiState.Bindings.Guest }
            $t.Step = 'sync'
            return
        }

        if ($t.Step -eq 'sync') {
            $b = $script:UiState.Bindings
            if ([long]$b.Host -ne 333 -or [long]$b.Guest -ne 444) {
                if (((Get-Date) - $t.SwapClickedAt).TotalMilliseconds -gt 18000) { throw '外部写入 bindings.json 后 UI 未同步角色。' }
                return
            }
            $t.Result['bindingsAfterSync'] = [ordered]@{ Host = [long]$b.Host; Guest = [long]$b.Guest }
            $t.Result['logHasExternalRebind'] = ([string]$script:UiCtl.LogBox.Text -match '外部重绑')
            Save-V2UiTestScreenshot -Suffix 'final'
            Add-V2UiTestCheck '外部写入 bindings.json 后 UI 同步房主 333 / 从机 444 并记录外部重绑' ([int]$b.Host -eq 333 -and [int]$b.Guest -eq 444 -and [bool]$t.Result['logHasExternalRebind'])
            $t.Result['completed'] = $true
            $t.Result['elapsedMs'] = [int]((Get-Date) - $t.Started).TotalMilliseconds
            $t.Step = 'done'
            Invoke-V2UiTestFinish
            return
        }
    } catch {
        $t.Errors += [string]$_.Exception.Message
        Add-V2UiTestCheck 'UI 测试流程异常' $false ([string]$_.Exception.Message)
        $t.Result['completed'] = $false
        Invoke-V2UiTestFinish
    }
}

$script:V2UiTestTimer = New-Object System.Windows.Forms.Timer
$script:V2UiTestTimer.Interval = 200
$script:V2UiTestTimer.Add_Tick({ Invoke-V2UiTestTick })
$script:V2UiTestTimer.Start()
