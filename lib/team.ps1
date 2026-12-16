# ============================================================
# v2 / team.ps1
# 功能模块：结算返回后的「上局队友确认」。
#   房主弹窗「是否邀请上局队友?」→ 黄色确认；
#   从机弹窗「来自上局队友的邀请,是否加入队伍?」→ 黄色确认；
#   两个确认都成功后等房主房间人数变 multi（10 秒 × 最多 3 次）。
#   弹窗识别用状态检测像素模板，必要时对状态检测 OCR 分类做兜底；
#   点击按钮优先用用户截图裁出的固定像素模板，模板不中才用 OCR「确认」坐标兜底。
#   依赖 core.ps1 + state.ps1。
# ============================================================
$script:V2TeamCfg = $null
$script:V2TeamCfgSig = ''
$script:V2TeamClickHwnd = 0
$script:V2TeamClickRole = ''
$script:V2TeamLastConfirmSource = ''

function Get-V2TeamConfig {
    $p = Join-Path $script:V2ConfigDir 'team.json'
    if (-not (Test-Path -LiteralPath $p)) { throw "找不到上局队友确认配置: $p" }
    $sig = Get-V2FileSignature -Path $p
    if ($null -eq $script:V2TeamCfg -or $script:V2TeamCfgSig -ne $sig) {
        $script:V2TeamCfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        $script:V2TeamCfgSig = $sig
    }
    return $script:V2TeamCfg
}

function Get-V2TeamDialogId {
    param([ValidateSet('host', 'guest')][string]$Role)
    $cfg = Get-V2TeamConfig
    return [string]$cfg.dialogs.$Role
}

function Get-V2TeamDialogInfoFromBitmap {
    param($Bitmap, [long]$Hwnd = 0, [switch]$AllowOcrFallback)
    $cfg = Get-V2TeamConfig
    $pixel = Get-V2PageStateFromBitmap -Bitmap $Bitmap -Hwnd $Hwnd -AllowOcr:$false
    $hostId = [string]$cfg.dialogs.host
    $guestId = [string]$cfg.dialogs.guest
    $hostDialog = ($pixel.code -eq 'dialog' -and [string]$pixel.dialog -eq $hostId)
    $guestDialog = ($pixel.code -eq 'dialog' -and [string]$pixel.dialog -eq $guestId)
    $source = ''
    if ($hostDialog -or $guestDialog) { $source = 'pixels' }
    if ($AllowOcrFallback -and -not $hostDialog -and -not $guestDialog) {
        $cls = $null
        try {
            $stateCfg = Get-V2StateConfig
            $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $Bitmap -Hwnd $Hwnd -Tag 'teamdialog' -Region $stateCfg.ocrRegion)
            $cls = Get-V2OcrTextClassification -Boxes $boxes
        } catch { $cls = $null }
        if ($null -ne $cls -and $cls.Kind -eq 'dialog') {
            if ($cls.Dialog -eq $hostId) { $hostDialog = $true; $source = 'ocr' }
            elseif ($cls.Dialog -eq $guestId) { $guestDialog = $true; $source = 'ocr' }
            if ($hostDialog -or $guestDialog) {
                $pixel = New-V2StateResult -Code 'dialog' -Label ([string]$cls.Label) -Dialog ([string]$cls.Dialog) -Source 'ocr' -Evidence ([string]$cls.Evidence)
            }
        }
    }
    return [pscustomobject]@{
        HostDialog = $hostDialog; GuestDialog = $guestDialog
        DialogSource = $source; State = $pixel
    }
}

function Get-V2TeamDialogInfo {
    param([long]$Hwnd, [switch]$AllowOcrFallback)
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        return (Get-V2TeamDialogInfoFromBitmap -Bitmap $grab.Bitmap -Hwnd $Hwnd -AllowOcrFallback:$AllowOcrFallback)
    } finally { $grab.Bitmap.Dispose() }
}

function Get-V2TeamConfirmTemplateMatch {
    param($Bitmap, [ValidateSet('host', 'guest')][string]$Role)
    $cfg = Get-V2TeamConfig
    $stateCfg = Get-V2StateConfig
    $tpl = $cfg.buttons.$Role
    $sx = $Bitmap.Width / [double]$stateCfg.reference.width
    $sy = $Bitmap.Height / [double]$stateCfg.reference.height
    $m = Get-V2StateMetric -Bitmap $Bitmap -TplCfg $tpl -ScaleX $sx -ScaleY $sy
    if ($m.Sad -le [double]$tpl.sadMax -and $m.Ncc -ge [double]$tpl.nccMin) {
        return [pscustomobject]@{
            LocalX = [int]$m.SadCx; LocalY = [int]$m.SadCy
            Sad = [double]$m.Sad; Ncc = [double]$m.Ncc; Source = 'template'
        }
    }
    return $null
}

function Get-V2TeamConfirmPointFromBoxes {
    param($Boxes, [ValidateSet('host', 'guest')][string]$Role, [int]$BitmapWidth, [int]$BitmapHeight)
    $cfg = Get-V2TeamConfig
    $stateCfg = Get-V2StateConfig
    $tpl = $cfg.buttons.$Role
    $sx = $BitmapWidth / [double]$stateCfg.reference.width
    $sy = $BitmapHeight / [double]$stateCfg.reference.height
    $scale = [Math]::Min($sx, $sy)
    $expectedX = [int][Math]::Round([double]$tpl.cx * $sx)
    $expectedY = [int][Math]::Round([double]$tpl.cy * $sy)
    $region = $stateCfg.ocrRegion
    $rx = [int][Math]::Round([double]$region.x * $sx)
    $ry = [int][Math]::Round([double]$region.y * $sy)
    $maxOffset = [double]$cfg.ocrFallbackMaxOffset * $scale
    $best = $null
    foreach ($b in @($Boxes)) {
        if ($null -eq $b) { continue }
        if ([string]$b.Norm -notmatch '确认') { continue }
        $lx = $rx + [int]$b.CX
        $ly = $ry + [int]$b.CY
        $dx = $lx - $expectedX; $dy = $ly - $expectedY
        $dist = [Math]::Sqrt($dx * $dx + $dy * $dy)
        if ($dist -gt $maxOffset) { continue }
        if ($null -eq $best -or $dist -lt $best.Distance) {
            $best = [pscustomobject]@{
                LocalX = $lx; LocalY = $ly; Distance = $dist
                Source = 'ocr'; ExpectedX = $expectedX; ExpectedY = $expectedY
            }
        }
    }
    return $best
}

function Get-V2TeamConfirmPoint {
    param([long]$Hwnd, [ValidateSet('host', 'guest')][string]$Role)
    $cfg = Get-V2TeamConfig
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        $m = Get-V2TeamConfirmTemplateMatch -Bitmap $grab.Bitmap -Role $Role
        if ($null -ne $m) {
            return [pscustomobject]@{
                X = [int]($win.X + $m.LocalX); Y = [int]($win.Y + $m.LocalY)
                LocalX = [int]$m.LocalX; LocalY = [int]$m.LocalY; Source = 'template'
            }
        }
        $stateCfg = Get-V2StateConfig
        $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $grab.Bitmap -Hwnd $Hwnd -Tag ('teamconfirm_' + $Role) -Region $stateCfg.ocrRegion)
        $p = Get-V2TeamConfirmPointFromBoxes -Boxes $boxes -Role $Role -BitmapWidth $grab.Bitmap.Width -BitmapHeight $grab.Bitmap.Height
        if ($null -ne $p) {
            return [pscustomobject]@{
                X = [int]($win.X + $p.LocalX); Y = [int]($win.Y + $p.LocalY)
                LocalX = [int]$p.LocalX; LocalY = [int]$p.LocalY; Source = 'ocr'
            }
        }
        return $null
    } finally { $grab.Bitmap.Dispose() }
}

function Wait-V2TeamDialog {
    param([long]$Hwnd, [ValidateSet('host', 'guest')][string]$Role, [int]$TimeoutMs, [int]$PollMs)
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    $last = $null
    while ((Get-Date) -lt $deadline) {
        $last = Get-V2TeamDialogInfo -Hwnd $Hwnd -AllowOcrFallback
        $found = if ($Role -eq 'host') { $last.HostDialog } else { $last.GuestDialog }
        if ($found) {
            return [pscustomobject]@{
                Found = $true; Role = $Role
                Source = [string]$last.DialogSource; Info = $last
            }
        }
        Start-Sleep -Milliseconds $PollMs
    }
    return [pscustomobject]@{
        Found = $false; Role = $Role
        Source = $(if ($null -ne $last) { [string]$last.DialogSource } else { '' }); Info = $last
    }
}

function Invoke-V2TeamClickConfirm {
    param([long]$Hwnd, [ValidateSet('host', 'guest')][string]$Role)
    $cfg = Get-V2TeamConfig
    $script:V2TeamClickHwnd = $Hwnd
    $script:V2TeamClickRole = $Role
    $script:V2TeamLastConfirmSource = ''
    $locate = {
        $info = Get-V2TeamDialogInfo -Hwnd $script:V2TeamClickHwnd -AllowOcrFallback
        $isTarget = if ($script:V2TeamClickRole -eq 'host') { $info.HostDialog } else { $info.GuestDialog }
        if (-not $isTarget) { return $null }
        $p = Get-V2TeamConfirmPoint -Hwnd $script:V2TeamClickHwnd -Role $script:V2TeamClickRole
        if ($null -ne $p) { $script:V2TeamLastConfirmSource = [string]$p.Source }
        return $p
    }
    $assert = {
        $info = Get-V2TeamDialogInfo -Hwnd $script:V2TeamClickHwnd -AllowOcrFallback
        $still = if ($script:V2TeamClickRole -eq 'host') { $info.HostDialog } else { $info.GuestDialog }
        return (-not $still)
    }
    [void](Invoke-V2ClickAssertRetry -Hwnd $Hwnd -Step ("上局队友确认({0})" -f $Role) -AnchorName ("team.{0}Confirm" -f $Role) -Locate $locate -Assert $assert -MaxTries ([int]$cfg.timing.clickMaxTries) -AssertTimeoutMs ([int]$cfg.timing.clickAssertTimeoutMs) -AssertPollMs ([int]$cfg.timing.clickAssertPollMs) -PostClickMs ([int]$cfg.timing.clickPostMs) -JitterPx 3)
    return $script:V2TeamLastConfirmSource
}

function Wait-V2TeamRoomMulti {
    param([long]$HostHwnd, [int]$TimeoutMs, [int]$Attempts, [int]$PollMs)
    $last = 'unknown'
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
        while ((Get-Date) -lt $deadline) {
            try {
                $r = Get-V2RoomOccupancy -Hwnd $HostHwnd
                if ($null -ne $r) { $last = [string]$r.Occupancy }
            } catch { $last = 'unknown' }
            if ($last -eq 'multi') {
                return [pscustomobject]@{
                    Success = $true; Occupancy = 'multi'; Attempts = $attempt
                    LastOccupancy = $last; HostHwnd = $HostHwnd
                }
            }
            Start-Sleep -Milliseconds $PollMs
        }
        Write-V2Log ("房主房间人数检测第 {0}/{1} 次仍为 {2}（{3}）；等待后重试。" -f $attempt, $Attempts, $last, $HostHwnd) 'WARN'
    }
    return [pscustomobject]@{
        Success = $false; Occupancy = $last; Attempts = $Attempts
        LastOccupancy = $last; HostHwnd = $HostHwnd
    }
}

function Get-V2TeamPlan {
    param([bool]$HostDialog)
    if ($HostDialog) {
        return @('host_confirm', 'wait_guest_dialog', 'guest_confirm', 'wait_host_multi')
    }
    return @()
}

function Get-V2TeamRecoveryAdvice {
    param([string]$Status)
    $cfg = Get-V2TeamConfig
    if ($Status -eq 'host_dialog_missing') { $r = $cfg.recovery.hostDialogMissing }
    else { $r = $cfg.recovery.generic }
    return [pscustomobject]@{
        Action = [string]$r.action
        Hint = [string]$r.hint
    }
}

function Invoke-V2TeamConfirm {
    param([long]$HostHwnd, [long]$GuestHwnd, [switch]$Preview)
    $cfg = Get-V2TeamConfig
    $result = [pscustomobject]@{
        hostHwnd = $HostHwnd; guestHwnd = $GuestHwnd; preview = [bool]$Preview
        success = $false; status = ''; reason = ''
        hostDialogFound = $false; hostDialogSource = ''
        hostButtonFound = $false; hostConfirmClicked = $false; hostDialogCleared = $false; hostConfirmSource = ''
        guestDialogFound = $false; guestDialogSource = ''
        guestConfirmClicked = $false; guestDialogCleared = $false; guestConfirmSource = ''
        occupancy = ''; occupancyAttempts = 0
        recoveryAction = ''; recoveryHint = ''
        currentHostCode = ''; currentHostLabel = ''
        currentGuestCode = ''; currentGuestLabel = ''
        updatedAt = ''
    }
    $currentStatus = 'error'
    try {
        if ($Preview) {
            $hi = Get-V2TeamDialogInfo -Hwnd $HostHwnd -AllowOcrFallback
            $gi = Get-V2TeamDialogInfo -Hwnd $GuestHwnd -AllowOcrFallback
            $result.hostDialogFound = [bool]$hi.HostDialog
            $result.hostDialogSource = [string]$hi.DialogSource
            $result.guestDialogFound = [bool]$gi.GuestDialog
            $result.guestDialogSource = [string]$gi.DialogSource
            $result.currentHostCode = [string]$hi.State.code; $result.currentHostLabel = [string]$hi.State.label
            $result.currentGuestCode = [string]$gi.State.code; $result.currentGuestLabel = [string]$gi.State.label
            if ($hi.HostDialog) {
                $hp = Get-V2TeamConfirmPoint -Hwnd $HostHwnd -Role 'host'
                $result.hostButtonFound = ($null -ne $hp)
                if ($null -ne $hp) {
                    $result.hostConfirmSource = [string]$hp.Source
                    $result.status = 'would_confirm'
                    Write-V2Log ("只读预览：房主弹窗已就绪（识别来源={0}，确认按钮={1}）；计划={2}。真实执行会依次确认房主、等待从机弹窗并确认、最后等房主 multi。" -f $hi.DialogSource, $hp.Source, ("→" + ((@(Get-V2TeamPlan -HostDialog $true)) -join '→'))) 'OK'
                } else {
                    $result.status = 'not_ready'
                    $result.reason = '房主上局队友弹窗存在，但固定模板和 OCR 兜底都没定位到黄色「确认」按钮。'
                    Write-V2Log ("只读预览：{0}" -f $result.reason) 'WARN'
                }
            } else {
                $result.status = 'not_ready'
                $result.reason = ("房主窗口当前没有上局队友邀请弹窗（当前 {0}/{1}，识别来源={2}）；从机弹窗={3}。" -f $hi.State.code, $hi.State.label, $hi.State.source, $gi.GuestDialog)
                Write-V2Log ("只读预览：{0}" -f $result.reason) 'WARN'
            }
            return $result
        }

        Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'running' -Note '等待房主上局队友弹窗'
        Write-V2Log '等待房主「是否邀请上局队友?」弹窗…' 'STEP'
        $hw = Wait-V2TeamDialog -Hwnd $HostHwnd -Role 'host' -TimeoutMs ([int]$cfg.timing.hostDialogTimeoutMs) -PollMs ([int]$cfg.timing.dialogPollMs)
        if (-not $hw.Found) {
            $currentStatus = 'host_dialog_missing'
            throw ("房主窗口超过 {0} 秒未检测到「是否邀请上局队友?」弹窗。" -f ([int]$cfg.timing.hostDialogTimeoutMs / 1000))
        }
        $result.hostDialogFound = $true
        $result.hostDialogSource = [string]$hw.Source
        Write-V2Log ("房主弹窗已出现（识别来源={0}）；点击黄色「确认」。" -f $hw.Source) 'STEP'
        Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'running' -Note '房主弹窗已出现：点击黄色确认'
        $currentStatus = 'host_confirm_failed'
        $result.hostConfirmSource = [string](Invoke-V2TeamClickConfirm -Hwnd $HostHwnd -Role 'host')
        $result.hostConfirmClicked = $true
        $result.hostButtonFound = $true
        $result.hostDialogCleared = $true
        Write-V2Log ("房主已点确认（按钮来源={0}）；等待从机弹窗。" -f $result.hostConfirmSource) 'OK'

        Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'running' -Note '房主已确认：等待从机上局队友弹窗'
        $gw = Wait-V2TeamDialog -Hwnd $GuestHwnd -Role 'guest' -TimeoutMs ([int]$cfg.timing.guestDialogTimeoutMs) -PollMs ([int]$cfg.timing.dialogPollMs)
        if (-not $gw.Found) {
            $currentStatus = 'guest_dialog_missing'
            throw ("从机窗口超过 {0} 秒未检测到「来自上局队友的邀请」弹窗。" -f ([int]$cfg.timing.guestDialogTimeoutMs / 1000))
        }
        $result.guestDialogFound = $true
        $result.guestDialogSource = [string]$gw.Source
        Write-V2Log ("从机弹窗已出现（识别来源={0}）；点击黄色「确认」。" -f $gw.Source) 'STEP'
        Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'running' -Note '从机弹窗已出现：点击黄色确认'
        $currentStatus = 'guest_confirm_failed'
        $result.guestConfirmSource = [string](Invoke-V2TeamClickConfirm -Hwnd $GuestHwnd -Role 'guest')
        $result.guestConfirmClicked = $true
        $result.guestDialogCleared = $true
        Write-V2Log ("从机已点确认（按钮来源={0}）；等待房主房间人数变 multi。" -f $result.guestConfirmSource) 'OK'

        Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'running' -Note '两个确认完成：等待房主房间人数变 multi'
        $multi = Wait-V2TeamRoomMulti -HostHwnd $HostHwnd -TimeoutMs ([int]$cfg.timing.multiCheckTimeoutMs) -Attempts ([int]$cfg.timing.multiCheckAttempts) -PollMs ([int]$cfg.timing.multiPollMs)
        $result.occupancy = [string]$multi.Occupancy
        $result.occupancyAttempts = [int]$multi.Attempts
        if (-not $multi.Success) {
            $currentStatus = 'host_multi_timeout'
            throw ("两个确认都完成，但房主房间人数在 {0} 次 × {1} 秒检测后仍不是 multi（最后={2}）。" -f ([int]$cfg.timing.multiCheckAttempts), ([int]$cfg.timing.multiCheckTimeoutMs / 1000), $multi.Occupancy)
        }
        $result.success = $true
        $result.status = 'team_confirmed'
        try {
            $fh = Get-V2PageState -Hwnd $HostHwnd -AllowOcr:$false
            $fg = Get-V2PageState -Hwnd $GuestHwnd -AllowOcr:$false
            $result.currentHostCode = [string]$fh.code; $result.currentHostLabel = [string]$fh.label
            $result.currentGuestCode = [string]$fg.code; $result.currentGuestLabel = [string]$fg.label
        } catch { }
        Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'done' -Note '房主、从机都已确认上局队友，房主房间人数 multi'
        Write-V2Log ("上局队友确认成功：房主房间人数 multi（第 {0} 次尝试）。" -f $multi.Attempts) 'OK'
        return $result
    } catch {
        $result.success = $false
        if (-not $result.status) { $result.status = $currentStatus }
        if ($result.status -eq 'team_confirmed') { $result.status = $currentStatus }
        $result.reason = [string]$_.Exception.Message
        $advice = Get-V2TeamRecoveryAdvice -Status ([string]$result.status)
        $result.recoveryAction = [string]$advice.Action
        $result.recoveryHint = [string]$advice.Hint
        try {
            $fh = Get-V2PageState -Hwnd $HostHwnd -AllowOcr
            $fg = Get-V2PageState -Hwnd $GuestHwnd -AllowOcr
            $result.currentHostCode = [string]$fh.code; $result.currentHostLabel = [string]$fh.label
            $result.currentGuestCode = [string]$fg.code; $result.currentGuestLabel = [string]$fg.label
        } catch { }
        if (-not $Preview) { try { Report-V2Step -Role 'both' -StepId 'team_confirm' -Status 'failed' -Note ([string]$result.reason) } catch { } }
        try { Write-V2Log ("上局队友确认失败({0})：{1} {2}" -f $result.status, $result.reason, $result.recoveryHint) 'ERROR' } catch { }
        return $result
    } finally {
        $result.updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
}
