#requires -Version 5.1
# 计数器设置面板自测：离屏 owner + Windows Forms Timer 在模态对话框里改数值并点保存。
$ErrorActionPreference = 'Stop'
$root = $env:V2_UI_TEST_COPYROOT
$resultPath = $env:V2_UI_TEST_DIALOG_RESULT
$shotPath = $env:V2_UI_TEST_DIALOG_SCREENSHOT
. (Join-Path $root 'lib\core.ps1')
. (Join-Path $root 'lib\counter.ps1')
. (Join-Path $root 'ui\UiModel.ps1')
. (Join-Path $root 'ui\App.ps1')
. (Join-Path $root 'ui\UiCounterDialog.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$script:DlgTest = @{ Ticks = 0; Acted = $false; Error = ''; Initial = $null; Preview = ''; DialogSize = $null; SaveButtonFound = $false; Screenshot = '' }
$script:DlgShowResult = $null
$script:DlgTimer = New-Object System.Windows.Forms.Timer
$script:DlgTimer.Interval = 250
$script:DlgTimer.Add_Tick({
    $t = $script:DlgTest
    $t.Ticks++
    try {
        $dlg = @([System.Windows.Forms.Application]::OpenForms | Where-Object { $_.Text -like '计数器设置*' }) | Select-Object -First 1
        if ($null -eq $dlg) {
            if ($t.Ticks -gt 80) { $t.Error = '计数器设置对话框没有出现。'; $script:DlgTimer.Stop(); [System.Windows.Forms.Application]::ExitThread() }
            return
        }
        if ($t.Acted) { return }
        $ctl = $script:UiCounterDlgCtl
        if ($null -eq $ctl) { return }
        $t.Initial = [ordered]@{ hostTickets = [int]$ctl.Boxes.hostTickets.Value; hostStamina = [int]$ctl.Boxes.hostStamina.Value; guestTickets = [int]$ctl.Boxes.guestTickets.Value; guestStamina = [int]$ctl.Boxes.guestStamina.Value; ticketCost = [int]$ctl.Boxes.ticketCost.Value; staminaCost = [int]$ctl.Boxes.staminaCost.Value }
        $t.DialogSize = @([int]$dlg.ClientSize.Width, [int]$dlg.ClientSize.Height)
        $ctl.Boxes.hostTickets.Value = 7
        $ctl.Boxes.hostStamina.Value = 90
        $ctl.Boxes.guestTickets.Value = 5
        $ctl.Boxes.guestStamina.Value = 60
        $ctl.Boxes.ticketCost.Value = 2
        $ctl.Boxes.staminaCost.Value = 15
        try { Update-UiCounterDialogPreview } catch { }
        $t.Preview = [string]$ctl.Status.Text
        try {
            $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
            try {
                $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
                $bmp.Save($shotPath, [System.Drawing.Imaging.ImageFormat]::Png)
                $t.Screenshot = $shotPath
            } finally { $bmp.Dispose() }
        } catch { $t.Error = '截图失败: ' + $_.Exception.Message }
        $save = @($dlg.Controls | Where-Object { $_ -is [System.Windows.Forms.Button] -and $_.Text -eq '保存' }) | Select-Object -First 1
        if ($null -ne $save) {
            $t.SaveButtonFound = $true
            $t.Acted = $true
            $script:DlgTimer.Stop()
            $save.PerformClick()
        }
    } catch {
        $t.Error = [string]$_.Exception.Message
        try { $script:DlgTimer.Stop() } catch { }
        try { [System.Windows.Forms.Application]::ExitThread() } catch { }
    }
})
$owner = New-Object System.Windows.Forms.Form
$owner.Text = 'v2-dialog-test-owner'
$owner.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$owner.ClientSize = New-Object System.Drawing.Size(420, 320)
$owner.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$owner.Location = New-Object System.Drawing.Point(-3400, 0)
$owner.ShowInTaskbar = $false
$owner.Opacity = 0
$owner.Add_Shown({
    $script:DlgTimer.Start()
    try { $script:DlgShowResult = Show-UiCounterDialog -Owner $owner } catch { $script:DlgTest.Error = 'ShowDialog: ' + $_.Exception.Message }
    $owner.Close()
})
[System.Windows.Forms.Application]::Run($owner)
$saved = Get-V2CounterState
$payload = [ordered]@{
    source = 'dialog-driver'
    showDialogResult = $(if ($null -ne $script:DlgShowResult) { [string]$script:DlgShowResult } else { '' })
    initial = $script:DlgTest.Initial
    preview = $script:DlgTest.Preview
    dialogClientSize = $script:DlgTest.DialogSize
    saveButtonFound = [bool]$script:DlgTest.SaveButtonFound
    screenshot = [string]$script:DlgTest.Screenshot
    error = [string]$script:DlgTest.Error
    saved = [ordered]@{
        initialized = [bool]$saved.initialized
        hostTickets = [int]$saved.hostTickets; hostStamina = [int]$saved.hostStamina
        guestTickets = [int]$saved.guestTickets; guestStamina = [int]$saved.guestStamina
        ticketCost = [int]$saved.ticketCost; staminaCost = [int]$saved.staminaCost
        gamesStarted = [int]$saved.gamesStarted
    }
}
[IO.File]::WriteAllText($resultPath, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
