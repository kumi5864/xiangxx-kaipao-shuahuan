# ============================================================
# v2 / ui / UiBindDialog.ps1
# 极简窗口选择对话框：只列出当前游戏窗口，不扫屏、不 OCR、不点击游戏。
# ============================================================
function Show-UiWindowPicker {
    param([string]$RoleLabel, [long]$ExcludeHwnd = 0)
    $all = @(Get-V2GameWindows)
    $wins = @($all | Where-Object { [long]$_.Hwnd -ne $ExcludeHwnd })
    if ($wins.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show(("没有可选的游戏窗口（需要标题含「向僵尸开炮」；可能被另一个槽位占用）。"), '选择窗口', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        return $null
    }
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "选择 $RoleLabel 窗口"
    $dlg.ClientSize = New-Object System.Drawing.Size(620, 330)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
    $list = New-Object System.Windows.Forms.ListBox
    $list.Location = New-Object System.Drawing.Point(14, 14)
    $list.Size = New-Object System.Drawing.Size(592, 240)
    $list.IntegralHeight = $false
    foreach ($w in $wins) {
        [void]$list.Items.Add(("hwnd={0}  [{1}]  {2}x{3}  {4}" -f $w.Hwnd, $w.Browser, $w.W, $w.H, $w.Title))
    }
    if ($list.Items.Count -gt 0) { $list.SelectedIndex = 0 }
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = '确定'; $ok.Size = New-Object System.Drawing.Size(100, 32)
    $ok.Location = New-Object System.Drawing.Point(392, 272)
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = '取消'; $cancel.Size = New-Object System.Drawing.Size(100, 32)
    $cancel.Location = New-Object System.Drawing.Point(504, 272)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.AcceptButton = $ok; $dlg.CancelButton = $cancel
    $dlg.Controls.AddRange(@($list, $ok, $cancel))
    $r = $dlg.ShowDialog()
    $sel = $list.SelectedIndex
    $dlg.Dispose()
    if ($r -ne [System.Windows.Forms.DialogResult]::OK -or $sel -lt 0 -or $sel -ge $wins.Count) { return $null }
    return (Get-V2Window ([long]$wins[$sel].Hwnd))
}
