#requires -Version 5.1
# 主界面窗口缩放：窗口可拖动缩放/最大化时，按设计尺寸 936x960 等比缩放全部控件并居中。
# 只在 Form 和 Panel/GroupBox 内递归，避免触碰 NumericUpDown/ComboBox 等内部子控件。

function Get-UiScaleControlTree {
    param($Control)
    $list = New-Object System.Collections.ArrayList
    if ($null -eq $Control) { return @() }
    [void]$list.Add($Control)
    $typeName = ''
    try { $typeName = $Control.GetType().FullName } catch { }
    if ($typeName -eq 'System.Windows.Forms.Form' -or $typeName -eq 'System.Windows.Forms.Panel' -or $typeName -eq 'System.Windows.Forms.GroupBox') {
        foreach ($child in @($Control.Controls)) {
            foreach ($x in @(Get-UiScaleControlTree -Control $child)) { [void]$list.Add($x) }
        }
    }
    return @($list)
}

function Update-UiResponsiveScale {
    param($Form)
    if ($null -eq $Form) { return }
    try { if ($Form.IsDisposed) { return } } catch { return }
    $state = $null
    try { $state = $Form.UiScaleState } catch { $state = $null }
    if ($null -eq $state) { return }
    if ([bool]$state.Applying) { return }
    $state.Applying = $true
    try {
        $cw = [double]$Form.ClientSize.Width; $ch = [double]$Form.ClientSize.Height
        if ($cw -le 0 -or $ch -le 0) { return }
        $s = [Math]::Min($cw / [double]$state.DesignWidth, $ch / [double]$state.DesignHeight)
        if ($s -lt [double]$state.MinScale) { $s = [double]$state.MinScale }
        $ox = [Math]::Max(0.0, ($cw - [double]$state.DesignWidth * $s) / 2.0)
        $oy = [Math]::Max(0.0, ($ch - [double]$state.DesignHeight * $s) / 2.0)
        if ([Math]::Abs($s - [double]$state.LastScale) -lt 0.0005 -and
            [Math]::Abs($ox - [double]$state.LastOffsetX) -lt 0.5 -and
            [Math]::Abs($oy - [double]$state.LastOffsetY) -lt 0.5) {
            return
        }
        foreach ($it in @($state.Items)) {
            $c = $it.Control
            if ($null -eq $c) { continue }
            try { if ($c.IsDisposed) { continue } } catch { continue }
            $x = [int][Math]::Round([double]$it.Left * $s + $(if ($it.TopLevel) { $ox } else { 0.0 }))
            $y = [int][Math]::Round([double]$it.Top * $s + $(if ($it.TopLevel) { $oy } else { 0.0 }))
            $w = [int][Math]::Max(1, [Math]::Round([double]$it.Width * $s))
            $h = [int][Math]::Max(1, [Math]::Round([double]$it.Height * $s))
            $c.Bounds = New-Object System.Drawing.Rectangle($x, $y, $w, $h)
            if ($it.FontFamily) {
                $fs = [single]([double]$it.FontSize * $s)
                if ($fs -lt 1.0) { $fs = 1.0 }
                if ($null -eq $it.LastFontSize -or [Math]::Abs([double]$it.LastFontSize - [double]$fs) -gt 0.005) {
                    try {
                        $newFont = New-Object System.Drawing.Font([string]$it.FontFamily, $fs, $it.FontStyle, $it.FontUnit)
                        $oldScaled = $it.ScaledFont
                        $c.Font = $newFont
                        $it.ScaledFont = $newFont
                        $it.LastFontSize = $fs
                        if ($null -ne $oldScaled -and $oldScaled -ne $newFont) {
                            try { $oldScaled.Dispose() } catch { }
                        }
                    } catch { }
                }
            }
        }
        $state.LastScale = $s
        $state.LastOffsetX = $ox
        $state.LastOffsetY = $oy
    } finally {
        $state.Applying = $false
    }
}

function Add-UiResponsiveScaling {
    param(
        $Form,
        [double]$DesignWidth = 936,
        [double]$DesignHeight = 960,
        [double]$MinScale = 0.75
    )
    if ($null -eq $Form) { return }
    $items = New-Object System.Collections.ArrayList
    foreach ($c in @(Get-UiScaleControlTree -Control $Form)) {
        if ($null -eq $c -or $c -eq $Form) { continue }
        $font = $null
        try { $font = $c.Font } catch { }
        $fontFamily = ''; $fontSize = 0.0; $fontStyle = [System.Drawing.FontStyle]::Regular; $fontUnit = [System.Drawing.GraphicsUnit]::Point
        if ($null -ne $font) {
            try {
                $fontFamily = [string]$font.FontFamily.Name
                $fontSize = [double]$font.Size
                $fontStyle = $font.Style
                $fontUnit = $font.Unit
            } catch { $fontFamily = '' }
        }
        [void]$items.Add([pscustomobject]@{
            Control = $c; Left = [double]$c.Left; Top = [double]$c.Top
            Width = [double]$c.Width; Height = [double]$c.Height
            TopLevel = ($c.Parent -eq $Form)
            FontFamily = $fontFamily; FontSize = $fontSize; FontStyle = $fontStyle; FontUnit = $fontUnit
            LastFontSize = $null; ScaledFont = $null
        })
    }
    $state = [pscustomobject]@{
        DesignWidth = [double]$DesignWidth; DesignHeight = [double]$DesignHeight
        MinScale = [double]$MinScale; Items = @($items)
        LastScale = 1.0; LastOffsetX = 0.0; LastOffsetY = 0.0
        Applying = $false; Timer = $null
    }
    $Form | Add-Member -NotePropertyName UiScaleState -NotePropertyValue $state -Force
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 60
    $timer.Tag = $Form
    $timer.Add_Tick({
        param($sender, $e)
        try { $sender.Stop() } catch { }
        $f = $null
        try { $f = $sender.Tag } catch { }
        Update-UiResponsiveScale -Form $f
    })
    $state.Timer = $timer
    $Form.Add_Resize({
        param($sender, $e)
        try {
            $st = $sender.UiScaleState
            if ($null -ne $st -and $null -ne $st.Timer) {
                $st.Timer.Stop()
                $st.Timer.Start()
            }
        } catch { }
    })
    $Form.Add_FormClosed({
        param($sender, $e)
        try {
            $st = $sender.UiScaleState
            if ($null -ne $st -and $null -ne $st.Timer) { $st.Timer.Stop(); $st.Timer.Dispose() }
        } catch { }
    })
}
