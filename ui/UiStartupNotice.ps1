# ============================================================
# v2 / ui / UiStartupNotice.ps1
# 首次启动注意事项弹窗：分辨率/缩放/网页缩放/浏览器栏位/游戏首次设置/硬规则。
# 勾选「以后启动不再弹出」会保存到 config\ui-prefs.json（永久关闭）。
# 在 ui.ps1 里、打开主界面前调用。UI 自测可通过 V2_UI_TEST_DRIVER / V2_UI_SKIP_STARTUP_NOTICE 跳过。
# ============================================================
$script:NoticeDlg = @{}

function Get-UiPrefsPath {
    return (Join-Path $script:V2ConfigDir 'ui-prefs.json')
}

function Get-UiPrefs {
    $p = Get-UiPrefsPath
    $d = $null
    try { if (Test-Path -LiteralPath $p) { $d = Read-V2Json -Path $p } } catch { $d = $null }
    if ($null -eq $d) { $d = [pscustomobject]@{} }
    return $d
}

function Test-UiStartupNoticeDismissed {
    try {
        $d = Get-UiPrefs
        $p = $d.PSObject.Properties['hideStartupNotice']
        if ($null -eq $p) { return $false }
        return [bool]$p.Value
    } catch { return $false }
}

function Set-UiStartupNoticeDismissed {
    $p = Get-UiPrefsPath
    $d = Get-UiPrefs
    $d | Add-Member -NotePropertyName hideStartupNotice -NotePropertyValue $true -Force
    $d | Add-Member -NotePropertyName updatedAt -NotePropertyValue (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') -Force
    Write-V2JsonAtomic -Path $p -Data $d
}

function New-NoticeFont {
    param([double]$Size = 9, [bool]$Bold = $false)
    $style = if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    try { return (New-Object System.Drawing.Font('Microsoft YaHei UI', [single]$Size, $style)) }
    catch { return (New-Object System.Drawing.Font([System.Drawing.SystemFonts]::DefaultFont.FontFamily, [single]$Size, $style)) }
}

function Show-UiStartupNotice {
    param([switch]$Force)
    if (-not $Force) {
        if ($env:V2_UI_TEST_DRIVER) { return }
        if ($env:V2_UI_SKIP_STARTUP_NOTICE -eq '1') { return }
        if (Test-UiStartupNoticeDismissed) { return }
    }
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $supported = @(Get-V2SupportedScreenResolutions)
    $supportedText = Format-V2ResolutionList -Resolutions $supported
    $plugins = @(Get-V2ResolutionPlugins)
    $pluginText = ''
    if ($plugins.Count -gt 0) {
        $pluginText = '；已启用插件：' + (($plugins | ForEach-Object { if ([string]$_.Name) { [string]$_.Name } else { [string]$_.Folder } }) -join '、')
    }
    $noticePath = Join-Path $script:V2ConfigDir 'first-run-notice.txt'
    $noticeText = ''
    if (Test-Path -LiteralPath $noticePath) {
        try { $noticeText = [IO.File]::ReadAllText($noticePath, [Text.Encoding]::UTF8) } catch { $noticeText = '' }
    }
    if (-not $noticeText) {
        $noticeText = "刷环辅助 v2.2（beta）首次使用前请确认：`r`n电脑分辨率必须为 {SUPPORTED_RESOLUTIONS}；Windows 显示缩放必须是 100%；浏览器网页缩放按 Ctrl+0 重置为 100%；浏览器只保留正常标签栏/地址栏，不要有侧边栏、书签栏、下载栏、底部栏、开发者工具等；游戏内不要勾选「支付宝 PC 端适配」。`r`n运行中不要手动操作游戏；掉线要初始化两个窗口；异地登录必须立刻停止。"
    }
    $noticeText = $noticeText.Replace('{SUPPORTED_RESOLUTIONS}', $supportedText)
    if ($pluginText) { $noticeText = $noticeText.TrimEnd() + "`r`n`r`n" + $pluginText.TrimStart('；') }

    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $dpi = Test-V2DpiGate
    $resKey = ("{0}x{1}" -f [int]$screen.Width, [int]$screen.Height).ToLowerInvariant()
    $resOk = ($supported -contains $resKey)
    $dpiOk = [bool]$dpi.Ok
    $envLine = ("当前检测：屏幕 {0}×{1}（{2}，要求 {3}） ｜ Windows 缩放 {4}%（{5}，要求 100%；网页缩放还要在游戏页面按 Ctrl+0 确认 100%）" -f $screen.Width, $screen.Height, $(if ($resOk) { '符合' } else { '不符合' }), $supportedText, $dpi.Percent, $(if ($dpiOk) { '符合' } else { '不符合' }))

    $form = New-Object System.Windows.Forms.Form
    $form.Text = '刷环辅助 v2.2（beta） · 首次启动注意事项'
    $form.ClientSize = New-Object System.Drawing.Size(1120, 900)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.ShowInTaskbar = $true
    $form.Font = New-NoticeFont 9 $false

    $envLabel = New-Object System.Windows.Forms.Label
    $envLabel.Location = New-Object System.Drawing.Point(12, 10)
    $envLabel.Size = New-Object System.Drawing.Size(690, 36)
    $envLabel.Font = New-NoticeFont 9 $true
    $envLabel.ForeColor = if ($resOk -and $dpiOk) { [System.Drawing.Color]::DarkGreen } else { [System.Drawing.Color]::Firebrick }
    $envLabel.Text = $envLine
    $form.Controls.Add($envLabel)

    $textBox = New-Object System.Windows.Forms.RichTextBox
    $textBox.Location = New-Object System.Drawing.Point(12, 52)
    $textBox.Size = New-Object System.Drawing.Size(690, 790)
    $textBox.ReadOnly = $true
    $textBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $textBox.BackColor = [System.Drawing.Color]::White
    $textBox.Font = New-NoticeFont 9 $false
    $textBox.ScrollBars = [System.Windows.Forms.RichTextBoxScrollBars]::Vertical
    $textBox.WordWrap = $true
    $textBox.DetectUrls = $false
    $textBox.Text = $noticeText.Trim()
    $form.Controls.Add($textBox)

    $imgLabel = New-Object System.Windows.Forms.Label
    $imgLabel.Text = '正确示例：浏览器只保留正常标签栏/地址栏，游戏铺满网页内容区；不要有侧边栏、书签栏、下载栏、底部栏、开发者工具等。'
    $imgLabel.Location = New-Object System.Drawing.Point(714, 10)
    $imgLabel.Size = New-Object System.Drawing.Size(394, 38)
    $imgLabel.Font = New-NoticeFont 8.5 $false
    $imgLabel.ForeColor = [System.Drawing.Color]::DimGray
    $form.Controls.Add($imgLabel)

    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.Location = New-Object System.Drawing.Point(714, 52)
    $pic.Size = New-Object System.Drawing.Size(394, 780)
    $pic.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pic.BackColor = [System.Drawing.Color]::Black
    $pic.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $imgPath = Join-Path $script:V2Root 'docs\browser-example.png'
    if (Test-Path -LiteralPath $imgPath) {
        try { $pic.Image = Get-V2BitmapFromFile -Path $imgPath } catch { }
    }
    $form.Controls.Add($pic)

    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Text = '我已了解以上注意事项，以后启动不再弹出（永久关闭本提示）'
    $chk.Location = New-Object System.Drawing.Point(12, 856)
    $chk.Size = New-Object System.Drawing.Size(620, 26)
    $chk.Font = New-NoticeFont 9 $false
    $chk.UseMnemonic = $false
    $form.Controls.Add($chk)

    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = '我已了解，开始使用'
    $btn.Location = New-Object System.Drawing.Point(884, 850)
    $btn.Size = New-Object System.Drawing.Size(224, 34)
    $btn.Font = New-NoticeFont 9.5 $true
    $form.AcceptButton = $btn
    $form.Controls.Add($btn)

    $script:NoticeDlg = @{ Form = $form; Chk = $chk; Pic = $pic; Text = $textBox }
    $btn.Add_Click({ try { $script:NoticeDlg.Form.Close() } catch { } })
    $form.Add_FormClosing({
        param($sender, $e)
        try {
            if ($null -ne $script:NoticeDlg -and $null -ne $script:NoticeDlg.Chk -and $script:NoticeDlg.Chk.Checked) {
                Set-UiStartupNoticeDismissed
            }
        } catch { }
    })
    $form.Add_FormClosed({
        try {
            if ($null -ne $script:NoticeDlg -and $null -ne $script:NoticeDlg.Pic -and $null -ne $script:NoticeDlg.Pic.Image) {
                $script:NoticeDlg.Pic.Image.Dispose()
            }
        } catch { }
    })
    [void]$form.ShowDialog()
}
