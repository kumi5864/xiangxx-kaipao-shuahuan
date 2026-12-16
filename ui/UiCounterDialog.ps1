# ============================================================
# v2 / ui / UiCounterDialog.ps1
# 计数器设置面板：查看/修改票、体力、每局消耗；实时显示当前房主可打 / 主+从预计（各自票和各自体力）。
# 读写 out\ui\counter.json；不抓图、不 OCR、不点击游戏。
# ============================================================
$script:UiCounterDlgCtl = $null

function Update-UiCounterDialogPreview {
    $c = $script:UiCounterDlgCtl
    if ($null -eq $c) { return }
    try {
        $tmp = New-V2CounterStateObject -Initialized $true
        $tmp.hostTickets = [int]$c.Boxes.hostTickets.Value
        $tmp.hostStamina = [int]$c.Boxes.hostStamina.Value
        $tmp.guestTickets = [int]$c.Boxes.guestTickets.Value
        $tmp.guestStamina = [int]$c.Boxes.guestStamina.Value
        $tmp.ticketCost = [int]$c.Boxes.ticketCost.Value
        $tmp.staminaCost = [int]$c.Boxes.staminaCost.Value
        $cap = Get-V2CounterCapacity -State $tmp
        $last = if ($c.State.lastDecision) { ("{0}：{1}（{2}）" -f $c.State.lastDecision, $c.State.lastDecisionReason, $c.State.lastDecisionAt) } else { '无' }
    $c.Status.Text = ("已成功开打：{0} 局；换主从：{1} 次`r`n当前房主可打：{2} 局；主+从预计：{3} 局（各自票+各自体力）`r`n最近自动判断：{4}" -f $c.State.gamesStarted, $c.State.swaps, $cap.CurrentRoleGames, $cap.RemainingGames, $last)
    } catch {
        $c.Status.Text = ("计算失败：{0}" -f $_.Exception.Message)
    }
}

function Show-UiCounterDialog {
    param($Owner = $null)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $state = Get-V2CounterState
    $form = New-Object System.Windows.Forms.Form
    $form.Text = '计数器设置 · 刷环辅助 v2.2（beta）'
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MaximizeBox = $false; $form.MinimizeBox = $false
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $form.ClientSize = New-Object System.Drawing.Size(580, 380)
    $form.Font = New-UiFont 9 $false

    $tip = New-Object System.Windows.Forms.ToolTip
    $tip.AutoPopDelay = 15000; $tip.InitialDelay = 250

    $boxes = @{}
    $defs = @(
        @{ key = 'hostTickets'; label = '房主票'; x = 22; y = 22; min = 0; max = 999999999 },
        @{ key = 'hostStamina'; label = '房主体力'; x = 300; y = 22; min = 0; max = 999999999 },
        @{ key = 'guestTickets'; label = '从机票'; x = 22; y = 62; min = 0; max = 999999999 },
        @{ key = 'guestStamina'; label = '从机体力'; x = 300; y = 62; min = 0; max = 999999999 },
        @{ key = 'ticketCost'; label = '每局房主票消耗'; x = 22; y = 102; min = 1; max = 999999 },
        @{ key = 'staminaCost'; label = '每局每人消耗体力'; x = 300; y = 102; min = 1; max = 999999 }
    )
    foreach ($d in $defs) {
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = $d.label
        $lbl.Location = New-Object System.Drawing.Point($d.x, ($d.y + 2))
        $lbl.Size = New-Object System.Drawing.Size(150, 22)
        $lbl.Font = New-UiFont 9 $false
        $lbl.UseMnemonic = $false
        $form.Controls.Add($lbl)
        $num = New-Object System.Windows.Forms.NumericUpDown
        $num.Location = New-Object System.Drawing.Point(($d.x + 152), $d.y)
        $num.Size = New-Object System.Drawing.Size(110, 24)
        $num.Minimum = [decimal]$d.min
        $num.Maximum = [decimal]$d.max
        $num.DecimalPlaces = 0
        $num.Value = [decimal][int]$state.($d.key)
        $num.Add_ValueChanged({ Update-UiCounterDialogPreview })
        $form.Controls.Add($num)
        $boxes[$d.key] = $num
    }

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = '每局体力消耗两个号共用；票只由当前房主号出。票不够时切到从机号（自动继续会交换并重绑）。'
    $hint.Location = New-Object System.Drawing.Point(22, 140)
    $hint.Size = New-Object System.Drawing.Size(520, 22)
    $hint.Font = New-UiFont 8 $false
    $hint.ForeColor = [System.Drawing.Color]::DimGray
    $form.Controls.Add($hint)

    $status = New-Object System.Windows.Forms.Label
    $status.Location = New-Object System.Drawing.Point(22, 172)
    $status.Size = New-Object System.Drawing.Size(520, 92)
    $status.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $status.BackColor = [System.Drawing.Color]::WhiteSmoke
    $status.Font = New-UiFont 8.5 $false
    $status.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $form.Controls.Add($status)

    $btnSave = New-Object System.Windows.Forms.Button
    $btnSave.Text = '保存'
    $btnSave.Location = New-Object System.Drawing.Point(326, 300)
    $btnSave.Size = New-Object System.Drawing.Size(86, 32)
    $btnSave.Font = New-UiFont 9 $false
    $form.Controls.Add($btnSave)
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = '取消'
    $btnCancel.Location = New-Object System.Drawing.Point(424, 300)
    $btnCancel.Size = New-Object System.Drawing.Size(86, 32)
    $btnCancel.Font = New-UiFont 9 $false
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add($btnCancel)
    $form.AcceptButton = $btnSave
    $form.CancelButton = $btnCancel

    $tip.SetToolTip($status, '当前房主可打 = 房主票局数与房主体力局数取小；主+从预计 = 房主可打 + 从机票局数与从机体力局数取小（各自票+各自体力，余票不合并）。实际每局两个号都会消耗体力，所以这是预估，可手动改循环上限。')

    $script:UiCounterDlgCtl = @{ Form = $form; Boxes = $boxes; Status = $status; State = $state }
    $btnSave.Add_Click({
        try {
            $c = $script:UiCounterDlgCtl
            $null = Set-V2CounterValues -HostTickets ([int]$c.Boxes.hostTickets.Value) -HostStamina ([int]$c.Boxes.hostStamina.Value) -GuestTickets ([int]$c.Boxes.guestTickets.Value) -GuestStamina ([int]$c.Boxes.guestStamina.Value) -TicketCost ([int]$c.Boxes.ticketCost.Value) -StaminaCost ([int]$c.Boxes.staminaCost.Value)
            $c.Form.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $c.Form.Close()
        } catch {
            [void][System.Windows.Forms.MessageBox]::Show(('保存计数器失败: ' + $_.Exception.Message), '计数器', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        }
    })
    Update-UiCounterDialogPreview
    try {
        if ($null -ne $Owner) { return $form.ShowDialog($Owner) }
        return $form.ShowDialog()
    } finally {
        $script:UiCounterDlgCtl = $null
        try { $form.Dispose() } catch { }
    }
}
