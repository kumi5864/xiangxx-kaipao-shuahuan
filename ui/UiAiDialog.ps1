# ============================================================
# v2 / ui / UiAiDialog.ps1
# AI 诊断窗口：优先接本机 AI 命令行（Codex / DeepSeek Harness / Claude 等），
# 也支持 HTTP 接口（DeepSeek / OpenAI / 本地 Ollama），或只导出诊断包。
# 依赖 core.ps1、lib\ai.ps1、lib\template-maint.ps1、lib\state.ps1、lib\health.ps1，
# 以及 App.ps1 里的 New-UiFont（运行时存在）。
# ============================================================
$script:AiDlg = @{}

function Set-AiDialogStatus {
    param([string]$Text, [string]$Level = 'info')
    $st = $script:AiDlg
    if ($null -eq $st -or $null -eq $st.Controls) { return }
    $lbl = $st.Controls.Status
    if ($null -eq $lbl) { return }
    $lbl.Text = [string]$Text
    switch ([string]$Level) {
        'ok' { $lbl.ForeColor = [System.Drawing.Color]::DarkGreen }
        'warn' { $lbl.ForeColor = [System.Drawing.Color]::DarkOrange }
        'error' { $lbl.ForeColor = [System.Drawing.Color]::Firebrick }
        default { $lbl.ForeColor = [System.Drawing.Color]::DimGray }
    }
    try { $lbl.Refresh() } catch { }
}

function Set-AiDialogConfigSummary {
    $st = $script:AiDlg
    if ($null -eq $st -or $null -eq $st.Controls) { return }
    $c = $st.Config
    if ([string]$c.Mode -eq 'local') {
        $txt = ("当前配置：本地 AI 命令行（{0} {1}）；可用={2}；超时 {3} 秒" -f $c.LocalFile, $c.LocalArgs, $c.Configured, $c.LocalTimeoutSec)
    } else {
        $hasKey = [bool]($c.ApiKey -or $c.ApiKeyEncrypted)
        $txt = ("当前配置：HTTP 接口 {0}；模型 {1}；API Key {2}{3}；可用={4}" -f $c.BaseUrl, $c.Model, $(if ($hasKey) { '已保存' } else { '未填写' }), $(if ($c.KeyError) { '（无法解密，请重填）' } else { '' }), $c.Configured)
    }
    if ($null -ne $st.Controls.ConfigInfo) { $st.Controls.ConfigInfo.Text = $txt }
}

function Set-AiDialogSourceMode {
    $st = $script:AiDlg
    if ($null -eq $st -or $null -eq $st.Controls) { return }
    $c = $st.Controls
    $isLocal = ([int]$c.SourceCombo.SelectedIndex -eq 0)
    $c.LocalPanel.Visible = $isLocal
    $c.ApiPanel.Visible = -not $isLocal
    $c.ChkSendScreenshots.Enabled = -not $isLocal
    if ($isLocal) { $c.ChkSendScreenshots.Checked = $false }
    if ($null -ne $c.PresetCombo) { $c.PresetCombo.Enabled = $isLocal }
}

function Save-AiDialogFromControls {
    $st = $script:AiDlg
    if ($null -eq $st -or $null -eq $st.Controls) { throw 'AI 诊断窗口未就绪。' }
    $c = $st.Controls
    $isLocal = ([int]$c.SourceCombo.SelectedIndex -eq 0)
    $mode = if ($isLocal) { 'local' } else { 'api' }
    if ($isLocal) {
        if (-not ([string]$c.LocalFileBox.Text).Trim() -or -not ([string]$c.LocalArgsBox.Text).Trim()) {
            throw '本地 AI 模式需要填写「执行文件」和「参数」。可先点「检测本机工具」自动填入。'
        }
    }
    $newKey = [string]$c.KeyBox.Text
    $plain = $null
    if ($newKey.Trim()) { $plain = $newKey.Trim() }
    $cfg = Save-V2AiConfig -Mode $mode -LocalFile ([string]$c.LocalFileBox.Text) -LocalArgs ([string]$c.LocalArgsBox.Text) -BaseUrl ([string]$c.BaseUrlBox.Text) -Model ([string]$c.ModelBox.Text) -PlainApiKey $plain -SendScreenshots ([bool]$c.ChkSendScreenshots.Checked) -AutoDiagnoseOnFailure ([bool]$c.ChkAutoDiag.Checked)
    $st.Config = $cfg
    $c.KeyBox.Text = ''
    Set-AiDialogConfigSummary
    Set-AiDialogStatus '已保存 AI 配置。' 'ok'
    return $cfg
}

function Initialize-AiDialogLocalPresets {
    $st = $script:AiDlg
    if ($null -eq $st -or $null -eq $st.Controls) { return @() }
    $c = $st.Controls
    $presets = @(Get-V2AiLocalToolPresets)
    $st.Presets = $presets
    $c.PresetCombo.BeginUpdate()
    try {
        $c.PresetCombo.Items.Clear()
        [void]$c.PresetCombo.Items.Add('自定义（不自动填）')
        foreach ($p in $presets) { [void]$c.PresetCombo.Items.Add([string]$p.Label) }
        $c.PresetCombo.SelectedIndex = 0
    } finally { $c.PresetCombo.EndUpdate() }
    return $presets
}

function Show-UiAiDialog {
    param($Owner, [long]$HostHwnd = 0, [long]$GuestHwnd = 0)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $cfg = Get-V2AiConfig
    $script:AiDlg = @{ HostHwnd = $HostHwnd; GuestHwnd = $GuestHwnd; Config = $cfg; Controls = @{}; Presets = @() }
    $st = $script:AiDlg
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'AI 诊断 · 本机 AI / HTTP 接口（只读，不点击游戏）'
    $form.ClientSize = New-Object System.Drawing.Size(960, 760)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.Font = New-UiFont 9 $false
    $st.OwnerForm = $form

    $help = New-Object System.Windows.Forms.Label
    $help.Text = '推荐「本地 AI 命令行」：程序会把只读诊断现场（截图/OCR/状态/模板诊断/日志）存到一个文件夹，然后在本机调用 Codex / DeepSeek Harness / Claude 等工具读取 prompt.md 并输出排查建议。可用占位符：{prompt}=短提示、{promptFile}=prompt.md 绝对路径、{sceneDir}=现场目录。AI 只给建议，不会点击游戏，也不能绕过「异地登录立刻停」「掉线初始化两窗」等规则。没有本地工具时可只导出诊断包，或切到 HTTP 接口（Key 会用当前 Windows 用户加密保存）。'
    $help.Location = New-Object System.Drawing.Point(12, 8)
    $help.Size = New-Object System.Drawing.Size(936, 44)
    $help.Font = New-UiFont 8 $false
    $help.ForeColor = [System.Drawing.Color]::DimGray
    $form.Controls.Add($help)

    $lblSource = New-Object System.Windows.Forms.Label
    $lblSource.Text = 'AI 来源'
    $lblSource.Location = New-Object System.Drawing.Point(12, 58); $lblSource.Size = New-Object System.Drawing.Size(60, 24)
    $lblSource.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $sourceCombo = New-Object System.Windows.Forms.ComboBox
    $sourceCombo.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $sourceCombo.Location = New-Object System.Drawing.Point(74, 56); $sourceCombo.Size = New-Object System.Drawing.Size(236, 26)
    [void]$sourceCombo.Items.Add('本地 AI 命令行（推荐）')
    [void]$sourceCombo.Items.Add('HTTP 接口（DeepSeek / OpenAI / Ollama）')
    $lblPreset = New-Object System.Windows.Forms.Label
    $lblPreset.Text = '预设'
    $lblPreset.Location = New-Object System.Drawing.Point(322, 58); $lblPreset.Size = New-Object System.Drawing.Size(40, 24)
    $lblPreset.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $presetCombo = New-Object System.Windows.Forms.ComboBox
    $presetCombo.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $presetCombo.Location = New-Object System.Drawing.Point(364, 56); $presetCombo.Size = New-Object System.Drawing.Size(360, 26)
    $btnDetect = New-Object System.Windows.Forms.Button
    $btnDetect.Text = '检测本机工具'
    $btnDetect.Location = New-Object System.Drawing.Point(732, 54); $btnDetect.Size = New-Object System.Drawing.Size(120, 28)
    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = '关闭'
    $btnClose.Location = New-Object System.Drawing.Point(858, 54); $btnClose.Size = New-Object System.Drawing.Size(90, 28)
    $form.Controls.AddRange(@($lblSource, $sourceCombo, $lblPreset, $presetCombo, $btnDetect, $btnClose))

    # ---- HTTP 接口面板 ----
    $apiPanel = New-Object System.Windows.Forms.Panel
    $apiPanel.Location = New-Object System.Drawing.Point(12, 90); $apiPanel.Size = New-Object System.Drawing.Size(936, 68)
    $lblBase = New-Object System.Windows.Forms.Label
    $lblBase.Text = '接口地址'; $lblBase.Location = New-Object System.Drawing.Point(0, 2); $lblBase.Size = New-Object System.Drawing.Size(60, 24)
    $lblBase.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $baseBox = New-Object System.Windows.Forms.TextBox
    $baseBox.Location = New-Object System.Drawing.Point(64, 0); $baseBox.Size = New-Object System.Drawing.Size(460, 26)
    $baseBox.Text = [string]$cfg.BaseUrl
    $lblModel = New-Object System.Windows.Forms.Label
    $lblModel.Text = '模型'; $lblModel.Location = New-Object System.Drawing.Point(536, 2); $lblModel.Size = New-Object System.Drawing.Size(40, 24)
    $lblModel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $modelBox = New-Object System.Windows.Forms.TextBox
    $modelBox.Location = New-Object System.Drawing.Point(580, 0); $modelBox.Size = New-Object System.Drawing.Size(340, 26)
    $modelBox.Text = [string]$cfg.Model
    $lblKey = New-Object System.Windows.Forms.Label
    $lblKey.Text = 'API Key'; $lblKey.Location = New-Object System.Drawing.Point(0, 36); $lblKey.Size = New-Object System.Drawing.Size(60, 24)
    $lblKey.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $keyBox = New-Object System.Windows.Forms.TextBox
    $keyBox.Location = New-Object System.Drawing.Point(64, 34); $keyBox.Size = New-Object System.Drawing.Size(440, 26)
    $keyBox.UseSystemPasswordChar = $true
    $chkShowKey = New-Object System.Windows.Forms.CheckBox
    $chkShowKey.Text = '显示 Key'; $chkShowKey.Location = New-Object System.Drawing.Point(512, 36); $chkShowKey.Size = New-Object System.Drawing.Size(86, 24)
    $btnClearKey = New-Object System.Windows.Forms.Button
    $btnClearKey.Text = '清除已保存 Key'; $btnClearKey.Location = New-Object System.Drawing.Point(602, 32); $btnClearKey.Size = New-Object System.Drawing.Size(140, 28)
    $apiPanel.Controls.AddRange(@($lblBase, $baseBox, $lblModel, $modelBox, $lblKey, $keyBox, $chkShowKey, $btnClearKey))

    # ---- 本地 AI 命令行面板 ----
    $localPanel = New-Object System.Windows.Forms.Panel
    $localPanel.Location = New-Object System.Drawing.Point(12, 90); $localPanel.Size = New-Object System.Drawing.Size(936, 68)
    $lblFile = New-Object System.Windows.Forms.Label
    $lblFile.Text = '执行文件'; $lblFile.Location = New-Object System.Drawing.Point(0, 2); $lblFile.Size = New-Object System.Drawing.Size(60, 24)
    $lblFile.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $fileBox = New-Object System.Windows.Forms.TextBox
    $fileBox.Location = New-Object System.Drawing.Point(64, 0); $fileBox.Size = New-Object System.Drawing.Size(560, 26)
    $fileBox.Text = [string]$cfg.LocalFile
    $fileHint = New-Object System.Windows.Forms.Label
    $fileHint.Text = '可填 codex / claude / 完整路径（.cmd/.bat/.ps1 也支持）'
    $fileHint.Location = New-Object System.Drawing.Point(632, 0); $fileHint.Size = New-Object System.Drawing.Size(304, 26)
    $fileHint.Font = New-UiFont 8 $false; $fileHint.ForeColor = [System.Drawing.Color]::DimGray
    $fileHint.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $lblArgs = New-Object System.Windows.Forms.Label
    $lblArgs.Text = '参数'; $lblArgs.Location = New-Object System.Drawing.Point(0, 36); $lblArgs.Size = New-Object System.Drawing.Size(60, 24)
    $lblArgs.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $argsBox = New-Object System.Windows.Forms.TextBox
    $argsBox.Location = New-Object System.Drawing.Point(64, 34); $argsBox.Size = New-Object System.Drawing.Size(872, 26)
    $argsBox.Text = [string]$cfg.LocalArgs
    $localPanel.Controls.AddRange(@($lblFile, $fileBox, $fileHint, $lblArgs, $argsBox))

    $chkSend = New-Object System.Windows.Forms.CheckBox
    $chkSend.Text = 'HTTP 接口发送截图给视觉模型'
    $chkSend.Location = New-Object System.Drawing.Point(12, 164); $chkSend.Size = New-Object System.Drawing.Size(240, 24)
    $chkSend.Checked = [bool]$cfg.SendScreenshots
    $chkAuto = New-Object System.Windows.Forms.CheckBox
    $chkAuto.Text = '自动循环失败时自动调用 AI（本地命令或 HTTP 接口；默认关闭）'
    $chkAuto.Location = New-Object System.Drawing.Point(260, 164); $chkAuto.Size = New-Object System.Drawing.Size(520, 24)
    $chkAuto.Checked = [bool]$cfg.AutoDiagnoseOnFailure

    $btnSave = New-Object System.Windows.Forms.Button
    $btnSave.Text = '保存设置'; $btnSave.Location = New-Object System.Drawing.Point(12, 194); $btnSave.Size = New-Object System.Drawing.Size(100, 30)
    $btnTest = New-Object System.Windows.Forms.Button
    $btnTest.Text = '测试连接'; $btnTest.Location = New-Object System.Drawing.Point(120, 194); $btnTest.Size = New-Object System.Drawing.Size(100, 30)
    $btnExport = New-Object System.Windows.Forms.Button
    $btnExport.Text = '只导出诊断包（不调用AI）'; $btnExport.Location = New-Object System.Drawing.Point(12, 234); $btnExport.Size = New-Object System.Drawing.Size(200, 32)
    $btnRun = New-Object System.Windows.Forms.Button
    $btnRun.Text = '导出并调用 AI 诊断'; $btnRun.Location = New-Object System.Drawing.Point(220, 234); $btnRun.Size = New-Object System.Drawing.Size(180, 32)
    $openHint = New-Object System.Windows.Forms.Label
    $openHint.Text = '没有 Key/没有本地工具也能先点「只导出诊断包」；把 prompt.md 与截图发给任意 AI。'
    $openHint.Location = New-Object System.Drawing.Point(410, 238); $openHint.Size = New-Object System.Drawing.Size(538, 26)
    $openHint.Font = New-UiFont 8 $false; $openHint.ForeColor = [System.Drawing.Color]::DimGray
    $openHint.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft

    $configInfo = New-Object System.Windows.Forms.Label
    $configInfo.Location = New-Object System.Drawing.Point(232, 198); $configInfo.Size = New-Object System.Drawing.Size(700, 22)
    $configInfo.Font = New-UiFont 8 $false; $configInfo.ForeColor = [System.Drawing.Color]::DimGray
    $configInfo.AutoEllipsis = $true

    $resultLabel = New-Object System.Windows.Forms.Label
    $resultLabel.Text = '诊断结果 / 诊断包位置'; $resultLabel.Location = New-Object System.Drawing.Point(12, 276); $resultLabel.Size = New-Object System.Drawing.Size(300, 20)
    $resultLabel.Font = New-UiFont 8.5 $false
    $resultBox = New-Object System.Windows.Forms.TextBox
    $resultBox.Location = New-Object System.Drawing.Point(12, 298); $resultBox.Size = New-Object System.Drawing.Size(936, 410)
    $resultBox.Multiline = $true; $resultBox.ReadOnly = $true
    $resultBox.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $resultBox.WordWrap = $true
    $resultBox.Font = New-UiFont 9 $false
    $resultBox.BackColor = [System.Drawing.Color]::White

    $status = New-Object System.Windows.Forms.Label
    $status.Location = New-Object System.Drawing.Point(12, 722); $status.Size = New-Object System.Drawing.Size(936, 26)
    $status.Font = New-UiFont 8.5 $false; $status.ForeColor = [System.Drawing.Color]::DimGray
    $status.Text = '就绪'

    $form.Controls.AddRange(@($apiPanel, $localPanel, $chkSend, $chkAuto, $btnSave, $btnTest, $btnExport, $btnRun, $openHint, $configInfo, $resultLabel, $resultBox, $status))
    $st.Controls = @{
        SourceCombo = $sourceCombo; PresetCombo = $presetCombo; ApiPanel = $apiPanel; LocalPanel = $localPanel
        BaseUrlBox = $baseBox; ModelBox = $modelBox; KeyBox = $keyBox; ChkShowKey = $chkShowKey; BtnClearKey = $btnClearKey
        LocalFileBox = $fileBox; LocalArgsBox = $argsBox
        ChkSendScreenshots = $chkSend; ChkAutoDiag = $chkAuto; ConfigInfo = $configInfo
        Result = $resultBox; Status = $status; BtnRun = $btnRun; BtnExport = $btnExport; BtnTest = $btnTest; BtnSave = $btnSave
    }

    # 初始来源选择：配置是 local → 本地，否则 HTTP。local 且未填命令时自动检测本机工具并预填（不自动保存）。
    if ([string]$cfg.Mode -eq 'local') { $sourceCombo.SelectedIndex = 0 } else { $sourceCombo.SelectedIndex = 1 }
    $presets = @(Initialize-AiDialogLocalPresets)
    if ([string]$cfg.Mode -eq 'local' -and -not ([string]$cfg.LocalFile).Trim() -and $presets.Count -gt 0) {
        $presetCombo.SelectedIndex = 1
        $p0 = $presets[0]
        $fileBox.Text = [string]$p0.File
        $argsBox.Text = [string]$p0.Args
        $st.Config = [pscustomobject]@{
            Mode = 'local'; LocalFile = [string]$p0.File; LocalArgs = [string]$p0.Args; LocalTimeoutSec = [int]$cfg.LocalTimeoutSec
            BaseUrl = [string]$cfg.BaseUrl; Model = [string]$cfg.Model; ApiKey = [string]$cfg.ApiKey; ApiKeyEncrypted = [string]$cfg.ApiKeyEncrypted; KeyError = [string]$cfg.KeyError
            SendScreenshots = [bool]$cfg.SendScreenshots; AutoDiagnoseOnFailure = [bool]$cfg.AutoDiagnoseOnFailure
            KeepScenes = [int]$cfg.KeepScenes; MaxLogLines = [int]$cfg.MaxLogLines; MaxLogChars = [int]$cfg.MaxLogChars; MaxPromptChars = [int]$cfg.MaxPromptChars
            Configured = $true; ConfigPath = [string]$cfg.ConfigPath
        }
    }
    Set-AiDialogSourceMode
    Set-AiDialogConfigSummary
    if ([string]$cfg.Mode -eq 'local' -and $presets.Count -gt 0 -and -not ([string]$cfg.LocalFile).Trim()) {
        Set-AiDialogStatus ("已检测到本机工具：{0}，已预填。点「保存设置」后生效。" -f $presets[0].Label) 'warn'
    } elseif ([string]$cfg.Mode -eq 'local' -and $presets.Count -eq 0) {
        Set-AiDialogStatus '本机未检测到 codex/claude/dsh 命令。请安装本地 AI 工具并填写完整路径，或切到 HTTP 接口/只导出诊断包。' 'warn'
    }

    # ---- 事件 ----
    $sourceCombo.Add_SelectedIndexChanged({
        try { Set-AiDialogSourceMode } catch { }
    })
    $presetCombo.Add_SelectedIndexChanged({
        try {
            $st = $script:AiDlg
            $idx = [int]$st.Controls.PresetCombo.SelectedIndex
            if ($idx -ge 1 -and ($idx - 1) -lt @($st.Presets).Count) {
                $p = @($st.Presets)[$idx - 1]
                $st.Controls.LocalFileBox.Text = [string]$p.File
                $st.Controls.LocalArgsBox.Text = [string]$p.Args
                Set-AiDialogStatus ("已填入预设：{0}" -f $p.Label) 'info'
            }
        } catch { }
    })
    $btnDetect.Add_Click({
        try {
            $st = $script:AiDlg
            $presets = @(Initialize-AiDialogLocalPresets)
            if ($presets.Count -eq 0) {
                Set-AiDialogStatus '未检测到 codex / claude / dsh 命令。请手动填写执行文件，或安装对应的 AI 命令行工具后再试。' 'warn'
            } else {
                if ([int]$st.Controls.SourceCombo.SelectedIndex -ne 0) { $st.Controls.SourceCombo.SelectedIndex = 0 }
                if (-not ([string]$st.Controls.LocalFileBox.Text).Trim() -or -not ([string]$st.Controls.LocalArgsBox.Text).Trim()) {
                    $st.Controls.PresetCombo.SelectedIndex = 1
                }
                Set-AiDialogStatus ("检测到 {0} 个本机 AI 工具：{1}。选择预设填好后点「保存设置」。" -f $presets.Count, (@($presets | ForEach-Object { $_.Label }) -join '；')) 'ok'
            }
        } catch { Set-AiDialogStatus ("检测失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $chkShowKey.Add_CheckedChanged({ try { $script:AiDlg.Controls.KeyBox.UseSystemPasswordChar = -not [bool]$script:AiDlg.Controls.ChkShowKey.Checked } catch { } })
    $btnSave.Add_Click({
        try { [void](Save-AiDialogFromControls) } catch { Set-AiDialogStatus ("保存失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnClearKey.Add_Click({
        try {
            $st = $script:AiDlg
            $st.Config = Save-V2AiConfig -ClearKey
            $st.Controls.KeyBox.Text = ''
            Set-AiDialogConfigSummary
            Set-AiDialogStatus '已清除保存的 API Key。' 'warn'
        } catch { Set-AiDialogStatus ("清除失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnTest.Add_Click({
        try {
            $st = $script:AiDlg
            $cfg2 = Save-AiDialogFromControls
            Set-AiDialogStatus '正在测试连接（本地工具可能启动一个 AI 会话，需要几十秒）…' 'info'
            $st.OwnerForm.Refresh(); [System.Windows.Forms.Application]::DoEvents()
            $r = Test-V2AiConnection -Config $cfg2
            if ($r.Ok) { Set-AiDialogStatus ("连接成功，模型回复：{0}" -f ([string]$r.Answer).Trim()) 'ok' }
            else { Set-AiDialogStatus ("连接失败：{0}" -f $r.Error) 'error' }
        } catch { Set-AiDialogStatus ("测试失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnExport.Add_Click({
        try {
            $st = $script:AiDlg
            Set-AiDialogStatus '正在只读导出诊断包（截图/OCR/状态/日志/模板诊断），不调用 AI…' 'info'
            $st.OwnerForm.Refresh(); [System.Windows.Forms.Application]::DoEvents()
            $r = Invoke-V2AiDiagnose -HostHwnd ([long]$st.HostHwnd) -GuestHwnd ([long]$st.GuestHwnd) -NoApi
            if ($r.ok) {
                $st.Controls.Result.Text = ("诊断包已导出。`r`n`r`n把下面文件夹里的 prompt.md 和 host.png / guest.png 发给任意 AI：`r`n{0}`r`n`r`n（也可以直接复制 prompt.md 的内容）" -f $r.sceneDir)
                Set-AiDialogStatus ("诊断包已导出：{0}" -f $r.promptPath) 'ok'
            } else {
                $st.Controls.Result.Text = [string]$r.error
                Set-AiDialogStatus ("导出失败：{0}" -f $r.error) 'error'
            }
        } catch { Set-AiDialogStatus ("导出失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnRun.Add_Click({
        try {
            $st = $script:AiDlg
            $c = $st.Controls
            $cfg2 = Save-AiDialogFromControls
            if ($cfg2.Mode -eq 'local') {
                Set-AiDialogStatus '正在导出诊断现场并调用本地 AI 命令（只读，不点击游戏；可能启动一个新的 AI 会话）…' 'info'
            } else {
                Set-AiDialogStatus '正在导出诊断现场并调用 HTTP 接口（只读，不点击游戏）…' 'info'
            }
            $st.OwnerForm.Refresh(); [System.Windows.Forms.Application]::DoEvents()
            $c.BtnRun.Enabled = $false; $c.BtnExport.Enabled = $false
            try {
                $r = Invoke-V2AiDiagnose -HostHwnd ([long]$st.HostHwnd) -GuestHwnd ([long]$st.GuestHwnd)
            } finally {
                $c.BtnRun.Enabled = $true; $c.BtnExport.Enabled = $true
            }
            if ($r.ok -and $r.answer) {
                $text = ("AI 诊断（只读，仅建议，未执行任何点击）：`r`n`r`n{0}`r`n`r`n诊断包：{1}" -f $r.answer, $r.sceneDir)
                $c.Result.Text = $text
                Set-AiDialogStatus ("AI 诊断完成；诊断包：{0}" -f $r.sceneDir) 'ok'
            } else {
                $c.Result.Text = ("{0}`r`n`r`n诊断包：{1}`r`n可点「只导出诊断包」后把 prompt.md 与截图发给任意 AI。" -f $r.error, $r.sceneDir)
                Set-AiDialogStatus ("AI 未给出结果：{0}" -f $r.error) 'warn'
            }
        } catch { Set-AiDialogStatus ("AI 诊断失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnClose.Add_Click({ try { $script:AiDlg.OwnerForm.Close() } catch { } })
    [void]$form.ShowDialog($Owner)
}
