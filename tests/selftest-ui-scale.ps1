#requires -Version 5.1
# 主界面缩放自测（离屏 WinForms，不访问游戏窗口）。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $v2 'ui\UiScale.ps1')

$script:pass = 0; $script:fail = 0
function Assert-Scale {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

$appText = [IO.File]::ReadAllText((Join-Path $v2 'ui\App.ps1'), [Text.Encoding]::UTF8)
$uiText = [IO.File]::ReadAllText((Join-Path $v2 'ui.ps1'), [Text.Encoding]::UTF8)
Assert-Scale '主窗口允许缩放和最大化' ($appText.Contains('FormBorderStyle]::Sizable') -and $appText.Contains('MaximizeBox = $true') -and $appText.Contains('AutoScaleMode]::None') -and $appText.Contains('MinimumSize'))
Assert-Scale '主窗口接入等比缩放并在入口加载 UiScale' ($appText.Contains('Add-UiResponsiveScaling -Form $form -DesignWidth 936 -DesignHeight 960 -MinScale 0.75') -and $uiText.Contains("ui\UiScale.ps1"))

$form = New-Object System.Windows.Forms.Form
$form.Text = 'ui-scale-selftest'
$form.ClientSize = New-Object System.Drawing.Size(936, 960)
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::Sizable
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
$form.MinimumSize = New-Object System.Drawing.Size(720, 760)
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$form.Location = New-Object System.Drawing.Point(-3200, 0)
$form.ShowInTaskbar = $false
$panel = New-Object System.Windows.Forms.Panel
$panel.Location = New-Object System.Drawing.Point(16, 12)
$panel.Size = New-Object System.Drawing.Size(444, 160)
$btn = New-Object System.Windows.Forms.Button
$btn.Location = New-Object System.Drawing.Point(10, 20)
$btn.Size = New-Object System.Drawing.Size(200, 40)
$btn.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', [single]9)
$lbl = New-Object System.Windows.Forms.Label
$lbl.Location = New-Object System.Drawing.Point(20, 80)
$lbl.Size = New-Object System.Drawing.Size(300, 24)
$lbl.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', [single]8)
$panel.Controls.AddRange(@($btn, $lbl))
$form.Controls.Add($panel)
Add-UiResponsiveScaling -Form $form -DesignWidth 936 -DesignHeight 960 -MinScale 0.75
try {
    $form.Show()
    [System.Windows.Forms.Application]::DoEvents()
    $origPanel = $panel.Bounds; $origBtn = $btn.Bounds; $origFont = $btn.Font.Size

    $form.ClientSize = New-Object System.Drawing.Size(749, 768)
    [System.Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 180
    [System.Windows.Forms.Application]::DoEvents()
    $s = [Math]::Min(749.0 / 936.0, 768.0 / 960.0)
    $expBtn = [int][Math]::Round(200 * $s)
    Assert-Scale '拖到约 80%：主面板按比例缩小' ([Math]::Abs($panel.Width - [int][Math]::Round(444 * $s)) -le 1 -and [Math]::Abs($panel.Height - [int][Math]::Round(160 * $s)) -le 1) ("panel=$($panel.Bounds)")
    Assert-Scale '拖到约 80%：嵌套按钮/标签按比例缩放' ([Math]::Abs($btn.Width - $expBtn) -le 1 -and [Math]::Abs($btn.Height - [int][Math]::Round(40 * $s)) -le 1 -and [Math]::Abs($lbl.Width - [int][Math]::Round(300 * $s)) -le 1) ("btn=$($btn.Bounds) lbl=$($lbl.Bounds)")
    Assert-Scale '拖到约 80%：字体跟着缩放' ([Math]::Abs([double]$btn.Font.Size - (9.0 * $s)) -lt 0.051) ("font=$($btn.Font.Size) expected=$([Math]::Round(9.0 * $s, 2))")

    $form.ClientSize = New-Object System.Drawing.Size(1000, 740)
    [System.Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 180
    [System.Windows.Forms.Application]::DoEvents()
    $s2 = [Math]::Min(1000.0 / 936.0, 740.0 / 960.0)
    $ox = [Math]::Max(0.0, (1000.0 - 936.0 * $s2) / 2.0)
    $expLeft = [int][Math]::Round(16 * $s2 + $ox)
    Assert-Scale '窗口比例变化：内容保持比例并水平居中' ([Math]::Abs($panel.Left - $expLeft) -le 1 -and [Math]::Abs($btn.Width - [int][Math]::Round(200 * $s2)) -le 1) ("panelLeft=$($panel.Left) expected=$expLeft scale=$([Math]::Round($s2,3))")
    Assert-Scale '缩放后所有顶层控件仍在窗口内' (($panel.Right -le $form.ClientSize.Width) -and ($panel.Bottom -le $form.ClientSize.Height) -and ($panel.Left -ge 0) -and ($panel.Top -ge 0))

    $form.ClientSize = New-Object System.Drawing.Size(936, 960)
    [System.Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 180
    [System.Windows.Forms.Application]::DoEvents()
    Assert-Scale '恢复 936x960：控件回到设计位置和大小' ($panel.Bounds -eq $origPanel -and $btn.Bounds -eq $origBtn -and [Math]::Abs([double]$btn.Font.Size - $origFont) -lt 0.01) ("panel=$($panel.Bounds) orig=$origPanel btn=$($btn.Bounds) origBtn=$origBtn")
} finally {
    try { $form.Close() } catch { }
    try { $form.Dispose() } catch { }
}

Write-Host ''
if ($script:fail -eq 0) {
    Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green
    exit 0
}
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
