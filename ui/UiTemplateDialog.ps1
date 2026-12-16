# ============================================================
# v2 / ui / UiTemplateDialog.ps1
# 模板维护窗口：游戏更新后图标变了，用户自己截图 + 框选新图标即可更新模板。
# 只读抓图 + 修改 config 的模板 PNG 与 cx/cy/fx/fy；会先备份；不点击游戏。
# 依赖 core.ps1、lib\template-maint.ps1，以及 App.ps1 里的 New-UiFont（运行时存在）。
# ============================================================
$script:TplDlg = @{}

function Set-TplDialogStatus {
    param([string]$Text, [string]$Level = 'info')
    $st = $script:TplDlg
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
}

function Update-TplDialogInfo {
    $st = $script:TplDlg
    if ($null -eq $st -or $null -eq $st.Controls) { return }
    $lbl = $st.Controls.Info
    if ($null -eq $lbl) { return }
    $e = $st.Entry
    if ($null -eq $e) {
        $lbl.Text = if ($st.Bitmap) { '在左侧列表选择一个要维护的模板，然后点「重新截取所选模板」。' } else { '还没有截图：点上方「截取房主画面」或「截取从机画面」。' }
        return
    }
    $uses = @($e.Refs | ForEach-Object { $_.Use } | Select-Object -Unique) -join '；'
    if (-not $uses) { $uses = '（配置里未引用）' }
    $lbl.Text = ("模板：{0}    文件：{1}`r`n适用画面：{2}`r`n引用位置：{3}" -f $e.Label, $e.File, $e.Hint, $uses)
}

function Update-TplDialogDiagnostics {
    $st = $script:TplDlg
    if ($null -eq $st -or $null -eq $st.Bitmap -or $null -eq $st.Controls) { return }
    $list = $st.Controls.List
    if ($null -eq $list) { return }
    foreach ($item in @($list.Items)) {
        $e = $item.Tag
        if ($null -eq $e) { continue }
        try {
            $d = Get-V2TemplateDiagnostic -Entry $e -Bitmap $st.Bitmap -ScaleX ([double]$st.ScaleX) -ScaleY ([double]$st.ScaleY)
            $st.Diag[[string]$e.File] = $d
            if ([int]$d.Total -eq 0) {
                $item.SubItems[1].Text = '无引用'
                $item.ForeColor = [System.Drawing.Color]::DimGray
            } elseif ([bool]$d.Ok) {
                $item.SubItems[1].Text = ("✓ 命中 {0}/{1}  NCC {2:F2}" -f $d.Passed, $d.Total, $d.BestNcc)
                $item.ForeColor = [System.Drawing.Color]::DarkGreen
            } else {
                $item.SubItems[1].Text = ("✗ 未命中  NCC {0:F2}" -f $d.BestNcc)
                $item.ForeColor = [System.Drawing.Color]::Firebrick
            }
        } catch {
            $item.SubItems[1].Text = '诊断失败'
            $item.ForeColor = [System.Drawing.Color]::Firebrick
        }
    }
    $list.Invalidate()
}

function Reset-TplDialogList {
    param([string]$SelectFile = '')
    $st = $script:TplDlg
    if ($null -eq $st -or $null -eq $st.Controls) { return }
    $list = $st.Controls.List
    if ($null -eq $list) { return }
    if (-not $SelectFile -and $null -ne $st.Entry) { $SelectFile = [string]$st.Entry.File }
    $list.BeginUpdate()
    try {
        $list.Items.Clear()
        $catalog = @(Get-V2TemplateCatalog)
        $sel = $null
        foreach ($e in $catalog) {
            $it = New-Object System.Windows.Forms.ListViewItem([string]$e.Label)
            [void]$it.SubItems.Add('未诊断')
            [void]$it.SubItems.Add([string]$e.File)
            $it.Tag = $e
            [void]$list.Items.Add($it)
            if ($SelectFile -and [string]$e.File -eq $SelectFile) { $sel = $it }
        }
        if ($null -ne $sel) { $sel.Selected = $true; $sel.EnsureVisible(); $list.FocusedItem = $sel }
    } finally { $list.EndUpdate() }
    Update-TplDialogDiagnostics
}

function Set-TplDialogCapture {
    param([long]$Hwnd, [string]$RoleLabel = '')
    $st = $script:TplDlg
    if ($null -eq $st -or $null -eq $st.Controls) { return }
    if ($Hwnd -le 0) { throw '尚未绑定该窗口。' }
    $win = Get-V2Window $Hwnd
    if (-not ($win.Title -like '*向僵尸开炮*' -or $win.Title -like '*向僵*开炮*')) { throw ("窗口不是《向僵尸开炮》: {0}" -f $win.Title) }
    $g = Invoke-V2Grab $win
    try {
        $initCfg = Get-V2InitConfig
        $refW = [double]$initCfg.reference.width
        $refH = [double]$initCfg.reference.height
        if ($g.Bitmap.Width -lt 20 -or $g.Bitmap.Height -lt 20) { throw '窗口截图太小。' }
        $sx = [double]$g.Bitmap.Width / $refW
        $sy = [double]$g.Bitmap.Height / $refH
        $panel = $st.Controls.PicPanel
        $pb = $st.Controls.Picture
        $availW = [Math]::Max(100, [int]$panel.Width - 12)
        $availH = [Math]::Max(100, [int]$panel.Height - 12)
        $scale = [Math]::Min($availW / [double]$g.Bitmap.Width, $availH / [double]$g.Bitmap.Height)
        if ($scale -gt 1.0) { $scale = 1.0 }
        $dw = [Math]::Max(1, [int][Math]::Round($g.Bitmap.Width * $scale))
        $dh = [Math]::Max(1, [int][Math]::Round($g.Bitmap.Height * $scale))
        $disp = New-Object System.Drawing.Bitmap($dw, $dh, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
        $dg = [System.Drawing.Graphics]::FromImage($disp)
        try {
            $dg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $dg.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $dg.DrawImage($g.Bitmap, 0, 0, $dw, $dh)
        } finally { $dg.Dispose() }
        # 替换显示资源
        try { if ($null -ne $pb.Image) { $pb.Image.Dispose() } } catch { }
        try { if ($null -ne $st.Bitmap) { $st.Bitmap.Dispose() } } catch { }
        $st.Bitmap = $g.Bitmap
        $g = $null
        $st.DispBmp = $disp
        $st.Win = $win
        $st.ScaleX = $sx; $st.ScaleY = $sy
        $st.DispScale = [double]$dw / [double]$st.Bitmap.Width
        $st.SourceLabel = $RoleLabel
        $st.Down = $null; $st.Move = $null; $st.Selecting = $false
        $pb.Image = $disp
        $pb.Size = New-Object System.Drawing.Size($dw, $dh)
        $pb.Location = New-Object System.Drawing.Point(([int](($panel.Width - $dw) / 2)), ([int](($panel.Height - $dh) / 2)))
        $pb.Cursor = [System.Windows.Forms.Cursors]::Cross
        $pb.Invalidate()
        Set-TplDialogStatus ("已截取{0}画面（{1}x{2}，模式={3}）。请在左侧选择模板，或直接看诊断结果。" -f $RoleLabel, $st.Bitmap.Width, $st.Bitmap.Height, $win.Mode) 'ok'
        Update-TplDialogInfo
        Update-TplDialogDiagnostics
    } finally {
        if ($null -ne $g -and $null -ne $g.Bitmap) { $g.Bitmap.Dispose() }
    }
}

function Invoke-TplDialogSaveSelection {
    param([int]$X, [int]$Y, [int]$W, [int]$H)
    $st = $script:TplDlg
    if ($null -eq $st.Bitmap -or $null -eq $st.Entry) { return }
    $e = $st.Entry
    if ($W -lt 4 -or $H -lt 4) { Set-TplDialogStatus '选区太小：请重新拖一个框，只框住图标本体。' 'warn'; return }
    $sx = [double]$st.ScaleX; $sy = [double]$st.ScaleY
    $refW = [int][Math]::Round($W / $sx); $refH = [int][Math]::Round($H / $sy)
    if ($refW -lt 6 -or $refH -lt 6) { Set-TplDialogStatus '选区换算到参考尺寸后太小。请框住完整的图标。' 'warn'; return }
    if ($refW -gt 500 -or $refH -gt 500) { Set-TplDialogStatus '选区太大：只框图标本身，不要框整个按钮或整片背景。' 'warn'; return }
    $crop = $null; $tpl = $null; $scaled = $null
    try {
        $crop = $st.Bitmap.Clone((New-Object System.Drawing.Rectangle($X, $Y, $W, $H)), $st.Bitmap.PixelFormat)
        $tpl = New-Object System.Drawing.Bitmap($refW, $refH, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g = [System.Drawing.Graphics]::FromImage($tpl)
        try {
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
            $g.DrawImage($crop, (New-Object System.Drawing.Rectangle(0, 0, $refW, $refH)), 0, 0, $crop.Width, $crop.Height, [System.Drawing.GraphicsUnit]::Pixel)
        } finally { $g.Dispose() }
        # 用当前画面自检：刚框出来的模板在当前缩放下应该能命中自己。
        $scale = [Math]::Min($sx, $sy)
        $matchTpl = $tpl
        if ([Math]::Abs($scale - 1.0) -gt 0.006) {
            Initialize-V2RankCore
            try { $scaled = [RankCore]::Scale($tpl, $scale); $matchTpl = $scaled } catch { $matchTpl = $tpl }
        }
        $arr = [V2Pix]::FindBest($st.Bitmap, $matchTpl, [int][Math]::Round($X + $W / 2.0), [int][Math]::Round($Y + $H / 2.0), 6)
        $ncc = [double]$arr[4]; $sad = [double]$arr[0]
        $cx = [int][Math]::Round(($X + $W / 2.0) / $sx)
        $cy = [int][Math]::Round(($Y + $H / 2.0) / $sy)
        $ms = New-Object System.IO.MemoryStream
        try { $tpl.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $bytes = $ms.ToArray() } finally { $ms.Dispose() }
        $msg = ("将替换模板：{0}`r`n文件：{1}`r`n新中心(cx,cy)=({2},{3})；模板尺寸={4}x{5}`r`n当前画面自检：NCC {6:F3} / SAD {7:F3}`r`n`r`n会自动备份旧模板和配置，然后写入。继续吗？" -f $e.Label, $e.File, $cx, $cy, $refW, $refH, $ncc, $sad)
        $answer = [System.Windows.Forms.MessageBox]::Show($msg, '确认替换模板', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) {
            Set-TplDialogStatus '已取消，没有修改模板。' 'info'
            return
        }
        $res = Save-V2TemplateReplacement -Entry $e -PngBytes $bytes -Cx $cx -Cy $cy
        $st.Selecting = $false; $st.Down = $null; $st.Move = $null
        $st.Entry = $null
        $st.Controls.Picture.Invalidate()
        Reset-TplDialogList -SelectFile ([string]$e.File)
        Set-TplDialogStatus ("已保存模板「{0}」到 ({1},{2})；已更新 {3} 处配置；备份：{4}" -f $e.Label, $res.Cx, $res.Cy, $res.UpdatedRefs, $res.BackupDir) 'ok'
    } finally {
        if ($null -ne $crop) { $crop.Dispose() }
        if ($null -ne $tpl) { $tpl.Dispose() }
        if ($null -ne $scaled -and -not [object]::ReferenceEquals($scaled, $tpl)) { $scaled.Dispose() }
    }
}

function Show-UiTemplateDialog {
    param($Owner, [long]$HostHwnd = 0, [long]$GuestHwnd = 0)
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $script:TplDlg = @{
        Owner = $Owner; HostHwnd = $HostHwnd; GuestHwnd = $GuestHwnd
        Bitmap = $null; Win = $null; ScaleX = 1.0; ScaleY = 1.0
        DispBmp = $null; DispScale = 1.0; Entry = $null; Diag = @{}
        Selecting = $false; Down = $null; Move = $null; SourceLabel = ''; Controls = @{}
    }
    $st = $script:TplDlg
    $form = New-Object System.Windows.Forms.Form
    $form.Text = '模板维护 · 游戏更新后自己重新截取图标'
    $form.ClientSize = New-Object System.Drawing.Size(1040, 780)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.Font = New-UiFont 9 $false
    $form.KeyPreview = $true

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = '游戏更新后图标变了：①在游戏里打开对应页面 ②点下面「截取房主画面/从机画面」 ③左侧选一个未命中的模板 ④点「重新截取所选模板」，在右图拖框选新图标（尽量只框图标本体）→ 自动备份并保存。备份在 config\template-backups，点「恢复该模板上次备份」可还原。'
    $hint.Location = New-Object System.Drawing.Point(12, 8)
    $hint.Size = New-Object System.Drawing.Size(1016, 38)
    $hint.Font = New-UiFont 8.5 $false
    $hint.ForeColor = [System.Drawing.Color]::DimGray
    $form.Controls.Add($hint)

    $btnHost = New-Object System.Windows.Forms.Button
    $btnHost.Text = '截取房主画面'; $btnHost.Location = New-Object System.Drawing.Point(12, 52); $btnHost.Size = New-Object System.Drawing.Size(120, 30)
    $btnGuest = New-Object System.Windows.Forms.Button
    $btnGuest.Text = '截取从机画面'; $btnGuest.Location = New-Object System.Drawing.Point(138, 52); $btnGuest.Size = New-Object System.Drawing.Size(120, 30)
    $btnDiag = New-Object System.Windows.Forms.Button
    $btnDiag.Text = '重新诊断'; $btnDiag.Location = New-Object System.Drawing.Point(264, 52); $btnDiag.Size = New-Object System.Drawing.Size(96, 30)
    $btnRecap = New-Object System.Windows.Forms.Button
    $btnRecap.Text = '重新截取所选模板'; $btnRecap.Location = New-Object System.Drawing.Point(366, 52); $btnRecap.Size = New-Object System.Drawing.Size(160, 30)
    $btnRestore = New-Object System.Windows.Forms.Button
    $btnRestore.Text = '恢复该模板上次备份'; $btnRestore.Location = New-Object System.Drawing.Point(532, 52); $btnRestore.Size = New-Object System.Drawing.Size(170, 30)
    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = '关闭'; $btnClose.Location = New-Object System.Drawing.Point(924, 52); $btnClose.Size = New-Object System.Drawing.Size(104, 30)
    $form.Controls.AddRange(@($btnHost, $btnGuest, $btnDiag, $btnRecap, $btnRestore, $btnClose))

    $list = New-Object System.Windows.Forms.ListView
    $list.Location = New-Object System.Drawing.Point(12, 90)
    $list.Size = New-Object System.Drawing.Size(470, 600)
    $list.View = [System.Windows.Forms.View]::Details
    $list.FullRowSelect = $true
    $list.HideSelection = $false
    $list.MultiSelect = $false
    $list.HeaderStyle = [System.Windows.Forms.ColumnHeaderStyle]::Nonclickable
    [void]$list.Columns.Add('模板名称', 240)
    [void]$list.Columns.Add('当前画面诊断', 130)
    [void]$list.Columns.Add('文件', 96)
    $form.Controls.Add($list)

    $picPanel = New-Object System.Windows.Forms.Panel
    $picPanel.Location = New-Object System.Drawing.Point(492, 90)
    $picPanel.Size = New-Object System.Drawing.Size(536, 600)
    $picPanel.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $picPanel.BackColor = [System.Drawing.Color]::Black
    $form.Controls.Add($picPanel)
    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.Location = New-Object System.Drawing.Point(2, 2)
    $pic.Size = New-Object System.Drawing.Size(520, 580)
    $pic.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::StretchImage
    $pic.BackColor = [System.Drawing.Color]::Black
    $picPanel.Controls.Add($pic)

    $info = New-Object System.Windows.Forms.Label
    $info.Location = New-Object System.Drawing.Point(12, 698)
    $info.Size = New-Object System.Drawing.Size(1016, 44)
    $info.Font = New-UiFont 8.5 $false
    $info.ForeColor = [System.Drawing.Color]::DimGray
    $form.Controls.Add($info)
    $status = New-Object System.Windows.Forms.Label
    $status.Location = New-Object System.Drawing.Point(12, 746)
    $status.Size = New-Object System.Drawing.Size(1016, 24)
    $status.Font = New-UiFont 8.5 $false
    $status.ForeColor = [System.Drawing.Color]::DimGray
    $status.Text = '就绪'
    $form.Controls.Add($status)

    $st.Controls = @{ List = $list; PicPanel = $picPanel; Picture = $pic; Info = $info; Status = $status }

    # ---- 事件 ----
    $list.Add_SelectedIndexChanged({
        try {
            $st = $script:TplDlg
            if ($null -eq $st -or $null -eq $st.Controls) { return }
            $l = $st.Controls.List
            if ($null -ne $l.SelectedItems -and $l.SelectedItems.Count -gt 0) {
                $st.Entry = $l.SelectedItems[0].Tag
            }
            Update-TplDialogInfo
            $st.Controls.Picture.Invalidate()
        } catch { }
    })
    $pic.Add_MouseDown({
        param($sender, $e)
        $st = $script:TplDlg
        if ($null -eq $st -or -not [bool]$st.Selecting) { return }
        if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Left) { return }
        $st.Down = New-Object System.Drawing.Point($e.X, $e.Y)
        $st.Move = New-Object System.Drawing.Point($e.X, $e.Y)
        $sender.Invalidate()
    })
    $pic.Add_MouseMove({
        param($sender, $e)
        $st = $script:TplDlg
        if ($null -eq $st -or -not [bool]$st.Selecting -or $null -eq $st.Down) { return }
        $st.Move = New-Object System.Drawing.Point($e.X, $e.Y)
        $sender.Invalidate()
    })
    $pic.Add_MouseUp({
        param($sender, $e)
        $st = $script:TplDlg
        if ($null -eq $st -or -not [bool]$st.Selecting -or $null -eq $st.Down) { return }
        $st.Selecting = $false
        $x1 = [Math]::Min([int]$st.Down.X, [int]$e.X); $y1 = [Math]::Min([int]$st.Down.Y, [int]$e.Y)
        $x2 = [Math]::Max([int]$st.Down.X, [int]$e.X); $y2 = [Math]::Max([int]$st.Down.Y, [int]$e.Y)
        $st.Down = $null; $st.Move = $null
        $sender.Invalidate()
        $dst = [double]$st.DispScale
        if ($dst -le 0 -or $null -eq $st.Bitmap) { return }
        $bx1 = [Math]::Max(0, [int][Math]::Floor($x1 / $dst)); $by1 = [Math]::Max(0, [int][Math]::Floor($y1 / $dst))
        $bx2 = [Math]::Min([int]$st.Bitmap.Width, [int][Math]::Ceiling($x2 / $dst)); $by2 = [Math]::Min([int]$st.Bitmap.Height, [int][Math]::Ceiling($y2 / $dst))
        $bw = $bx2 - $bx1; $bh = $by2 - $by1
        try { Invoke-TplDialogSaveSelection -X $bx1 -Y $by1 -W $bw -H $bh } catch {
            Set-TplDialogStatus ("保存失败：{0}" -f $_.Exception.Message) 'error'
            try { [void][System.Windows.Forms.MessageBox]::Show(("保存失败：{0}" -f $_.Exception.Message), '模板维护', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) } catch { }
        }
    })
    $pic.Add_Paint({
        param($sender, $e)
        $st = $script:TplDlg
        if ($null -eq $st) { return }
        $g = $e.Graphics
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(235, 30, 30), 2)
        try {
            $dst = [double]$st.DispScale
            if ($null -ne $st.Entry -and $null -ne $st.Bitmap) {
                foreach ($ref in @($st.Entry.Refs)) {
                    if ($null -eq $ref.Cx -or $null -eq $ref.Cy) { continue }
                    $px = [single](([double]$ref.Cx * [double]$st.ScaleX) * $dst)
                    $py = [single](([double]$ref.Cy * [double]$st.ScaleY) * $dst)
                    $rr = [single][Math]::Max(8.0, ([double]$ref.Radius * [Math]::Min([double]$st.ScaleX, [double]$st.ScaleY) * $dst))
                    $g.DrawEllipse($pen, ($px - $rr), ($py - $rr), ($rr * 2), ($rr * 2))
                    $g.DrawLine($pen, ($px - 6), $py, ($px + 6), $py)
                    $g.DrawLine($pen, $px, ($py - 6), $px, ($py + 6))
                }
            }
            if ([bool]$st.Selecting -and $null -ne $st.Down -and $null -ne $st.Move) {
                $rx = [Math]::Min([int]$st.Down.X, [int]$st.Move.X); $ry = [Math]::Min([int]$st.Down.Y, [int]$st.Move.Y)
                $rw = [Math]::Abs([int]$st.Move.X - [int]$st.Down.X); $rh = [Math]::Abs([int]$st.Move.Y - [int]$st.Down.Y)
                $g.DrawRectangle($pen, $rx, $ry, $rw, $rh)
            }
        } finally { $pen.Dispose() }
    })
    $btnHost.Add_Click({
        try {
            $st = $script:TplDlg
            if ([long]$st.HostHwnd -le 0) { Set-TplDialogStatus '还没有绑定房主窗口。请先回到主界面绑定窗口。' 'warn'; return }
            Set-TplDialogCapture -Hwnd ([long]$st.HostHwnd) -RoleLabel '房主'
        } catch { Set-TplDialogStatus ("截取房主画面失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnGuest.Add_Click({
        try {
            $st = $script:TplDlg
            if ([long]$st.GuestHwnd -le 0) { Set-TplDialogStatus '还没有绑定从机窗口。请先回到主界面绑定窗口。' 'warn'; return }
            Set-TplDialogCapture -Hwnd ([long]$st.GuestHwnd) -RoleLabel '从机'
        } catch { Set-TplDialogStatus ("截取从机画面失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnDiag.Add_Click({
        try {
            $st = $script:TplDlg
            if ($null -eq $st.Bitmap) { Set-TplDialogStatus '还没有截图，请先点「截取房主画面/从机画面」。' 'warn'; return }
            Update-TplDialogDiagnostics
            Set-TplDialogStatus '已重新诊断当前画面。绿色=当前画面能认出；红色=认不出（若该图标确实在当前页面，就重新截取它）。' 'info'
        } catch { Set-TplDialogStatus ("诊断失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnRecap.Add_Click({
        try {
            $st = $script:TplDlg
            if ($null -eq $st.Bitmap) { Set-TplDialogStatus '还没有截图，请先点「截取房主画面/从机画面」。' 'warn'; return }
            if ($null -eq $st.Entry) { Set-TplDialogStatus '请先在左侧列表选中要重新截取的模板。' 'warn'; return }
            $st.Selecting = $true; $st.Down = $null; $st.Move = $null
            $st.Controls.Picture.Focus()
            Set-TplDialogStatus ("请在右侧图中拖动框选「{0}」的新图标（尽量只框图标本体，框好后会自动备份并确认保存）。" -f $st.Entry.Label) 'warn'
        } catch { Set-TplDialogStatus ("准备截取失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnRestore.Add_Click({
        try {
            $st = $script:TplDlg
            if ($null -eq $st.Entry) { Set-TplDialogStatus '请先在左侧列表选中要恢复的模板。' 'warn'; return }
            $e = $st.Entry
            $r = Restore-V2TemplateBackup -Entry $e
            Reset-TplDialogList -SelectFile ([string]$e.File)
            Set-TplDialogStatus ("已恢复模板「{0}」到 {1} 的备份（恢复 {2} 处配置）。" -f $e.Label, $r.BackupDir, $r.RestoredRefs) 'ok'
        } catch { Set-TplDialogStatus ("恢复失败：{0}" -f $_.Exception.Message) 'error' }
    })
    $btnClose.Add_Click({ $script:TplDlg.OwnerForm.Close() })
    $form.Add_FormClosed({
        try {
            $st = $script:TplDlg
            if ($null -ne $st) {
                try { if ($null -ne $st.Controls -and $null -ne $st.Controls.Picture -and $null -ne $st.Controls.Picture.Image) { $st.Controls.Picture.Image.Dispose() } } catch { }
                try { if ($null -ne $st.Bitmap) { $st.Bitmap.Dispose() } } catch { }
                try { if ($null -ne $st.DispBmp) { $st.DispBmp.Dispose() } } catch { }
            }
        } catch { }
    })
    $st.OwnerForm = $form
    $form.Add_Shown({
        try {
            $st = $script:TplDlg
            Reset-TplDialogList
            if ([long]$st.HostHwnd -gt 0) {
                try { Set-TplDialogCapture -Hwnd ([long]$st.HostHwnd) -RoleLabel '房主'; return } catch { }
            }
            if ([long]$st.GuestHwnd -gt 0) {
                try { Set-TplDialogCapture -Hwnd ([long]$st.GuestHwnd) -RoleLabel '从机'; return } catch { }
            }
            Set-TplDialogStatus '还没有可截图的已绑定窗口：回到主界面绑定房主/从机窗口后，再点「截取房主画面/从机画面」。' 'warn'
        } catch { Set-TplDialogStatus ("初始化模板维护窗口失败：{0}" -f $_.Exception.Message) 'error' }
    })
    [void]$form.ShowDialog($Owner)
}
