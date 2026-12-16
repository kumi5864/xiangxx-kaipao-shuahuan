# ============================================================
# v2 / copycode.ps1
# 功能模块：复制房间邀请码。
#   房间页 → 读当前邀请码（小区域 OCR）→ 点邀请码右侧复制图标中心（像素模板）
#   → 读系统剪贴板 → 校验 8 位码且与房间显示一致；失败小范围抖动重试。
#   依赖 core.ps1 + state.ps1；clipboard 需要 STA 线程。
# ============================================================
$script:V2CopyCfg = $null
$script:V2CopyCfgSig = ''
$script:V2CopyHwnd = 0
$script:V2CopyAttemptNo = 0
$script:V2CopyExpectedCode = ''

function Get-V2CopyCodeConfig {
    $p = Join-Path $script:V2ConfigDir 'copycode.json'
    if (-not (Test-Path -LiteralPath $p)) { throw "找不到复制邀请码配置: $p" }
    $sig = Get-V2FileSignature -Path $p
    if ($null -eq $script:V2CopyCfg -or $script:V2CopyCfgSig -ne $sig) {
        $script:V2CopyCfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        $script:V2CopyCfgSig = $sig
    }
    return $script:V2CopyCfg
}

function Read-V2CopyRoomCodeFromBitmap {
    param($Bitmap, [long]$Hwnd = 0)
    $cfg = Get-V2CopyCodeConfig
    $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $Bitmap -Hwnd $Hwnd -Tag 'copycode' -Region $cfg.inviteCodeRegion)
    return (Find-V2CopyCodeInBoxes -Boxes $boxes -Pattern ([string]$cfg.codePattern))
}

function Read-V2CopyRoomCode {
    param([long]$Hwnd)
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try { return (Read-V2CopyRoomCodeFromBitmap -Bitmap $grab.Bitmap -Hwnd $Hwnd) }
    finally { $grab.Bitmap.Dispose() }
}

function Get-V2CopyIconMatch {
    param($Bitmap)
    $cfg = Get-V2CopyCodeConfig
    $ic = $cfg.copyIcon
    $sx = $Bitmap.Width / [double](Get-V2StateConfig).reference.width
    $sy = $Bitmap.Height / [double](Get-V2StateConfig).reference.height
    $t = [pscustomobject]@{ file = [string]$ic.file; cx = [int]$ic.cx; cy = [int]$ic.cy; radius = [int]$ic.radius; sadMax = [double]$ic.sadMax; nccMin = [double]$ic.nccMin }
    $m = Get-V2StateMetric -Bitmap $Bitmap -TplCfg $t -ScaleX $sx -ScaleY $sy
    if ($m.Sad -le [double]$ic.sadMax -and $m.Ncc -ge [double]$ic.nccMin) {
        return [pscustomobject]@{
            LocalX = [int]$m.SadCx; LocalY = [int]$m.SadCy
            Sad = [double]$m.Sad; Ncc = [double]$m.Ncc
            AnchorName = [string]$ic.anchorName
        }
    }
    return $null
}

function Get-V2CopyIconCenter {
    param([long]$Hwnd)
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        $m = Get-V2CopyIconMatch -Bitmap $grab.Bitmap
    } finally { $grab.Bitmap.Dispose() }
    if ($null -eq $m) { return $null }
    $m | Add-Member -NotePropertyName ScreenX -NotePropertyValue ([int]($win.X + $m.LocalX)) -Force
    $m | Add-Member -NotePropertyName ScreenY -NotePropertyValue ([int]($win.Y + $m.LocalY)) -Force
    return $m
}

function Assert-V2CopyRoomEndpoint {
    param([long]$Hwnd)
    $st = Get-V2PageState -Hwnd $Hwnd -AllowOcr:$false
    if ($st.code -eq 'room') { return }
    $st2 = Get-V2PageState -Hwnd $Hwnd -AllowOcr
    throw ("复制前页面已不是房间页：{0}（{1}）" -f $st2.label, $st2.code)
}

function Invoke-V2CopyInviteCode {
    param([long]$Hwnd, [switch]$Preview)
    $cfg = Get-V2CopyCodeConfig
    $ic = $cfg.copyIcon
    $result = [pscustomobject]@{
        hwnd = $Hwnd
        preview = [bool]$Preview
        startedFrom = ''
        initialLabel = ''
        success = $false
        status = ''
        code = ''
        roomCode = ''
        attempts = 0
        reason = ''
        anchorHint = ('{0}（{1}；模板 {2}）' -f $ic.anchorName, $ic.label, $ic.file)
        iconSad = $null
        iconNcc = $null
    }
    try {
        $initial = Get-V2PageState -Hwnd $Hwnd -AllowOcr
        $result.startedFrom = $initial.code
        $result.initialLabel = $initial.label
        if ($initial.code -ne 'room') {
            $result.status = 'not_room'
            $result.reason = ("当前不是房间页：{0}（{1}）；不复制邀请码。" -f $initial.label, $initial.code)
            Write-V2Log ("复制邀请码：{0}" -f $result.reason) 'WARN'
            return $result
        }
        $code = Read-V2CopyRoomCode -Hwnd $Hwnd
        $icon = Get-V2CopyIconCenter -Hwnd $Hwnd
        if ($null -ne $icon) {
            $result.iconSad = [Math]::Round([double]$icon.Sad, 3)
            $result.iconNcc = [Math]::Round([double]$icon.Ncc, 3)
        }
        if ($Preview) {
            if (-not $code) {
                $result.status = 'failed'
                $result.reason = ("房间页没读到 8 位邀请码；请检查邀请码文字 OCR 区域（{0}）" -f $cfg.inviteCodeRegion)
                Write-V2Log ("复制邀请码预览失败：{0}" -f $result.reason) 'WARN'
                return $result
            }
            if ($null -eq $icon) {
                $result.status = 'failed'
                $result.reason = ("房间页找不到复制图标，可能锚点/模板失效：{0}" -f $result.anchorHint)
                Write-V2Log ("复制邀请码预览失败：{0}" -f $result.reason) 'WARN'
                return $result
            }
            $result.code = $code
            $result.roomCode = $code
            $result.status = 'would_copy'
            Write-V2Log ("复制邀请码预览：房间码={0}；复制图标中心=({1},{2})（图标匹配 sad={3:F3} ncc={4:F3}）；未点击/未改剪贴板。" -f $code, $icon.ScreenX, $icon.ScreenY, $icon.Sad, $icon.Ncc) 'OK'
            return $result
        }

        # 以下只在 -Confirm 时执行
        if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
            $result.status = 'failed'
            $result.reason = '复制邀请码需要 STA 线程（请用 powershell -STA 运行，或由 UI 后台进程调用）。'
            Write-V2Log ("复制邀请码失败：{0}" -f $result.reason) 'ERROR'
            return $result
        }
        if (-not $code) {
            $result.status = 'failed'
            $result.reason = ("房间页没读到 8 位邀请码；请检查邀请码文字 OCR 区域（{0}）" -f $cfg.inviteCodeRegion)
            Write-V2Log ("复制邀请码失败：{0}" -f $result.reason) 'ERROR'
            return $result
        }
        if ($null -eq $icon) {
            $result.status = 'failed'
            $result.reason = ("房间页找不到复制图标，可能锚点/模板失效：{0}" -f $result.anchorHint)
            Write-V2Log ("复制邀请码失败：{0}" -f $result.reason) 'ERROR'
            return $result
        }
        $script:V2CopyHwnd = $Hwnd
        $script:V2CopyAttemptNo = 0
        $script:V2CopyExpectedCode = $code
        $result.roomCode = $code
        Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'running' -Note ("已读到房间码 {0}；点击复制图标并校验剪贴板" -f $code)
        $locate = {
            Assert-V2CopyRoomEndpoint -Hwnd $script:V2CopyHwnd
            $iconNow = Get-V2CopyIconCenter -Hwnd $script:V2CopyHwnd
            if ($null -eq $iconNow) {
                throw ("找不到邀请码复制图标（锚点 {0}，模板 {1}）；未点击。" -f $script:V2CopyCfg.copyIcon.anchorName, $script:V2CopyCfg.copyIcon.file)
            }
            if ($script:V2CopyAttemptNo -gt 0) {
                $fresh = Read-V2CopyRoomCode -Hwnd $script:V2CopyHwnd
                if ($fresh) { $script:V2CopyExpectedCode = $fresh }
            }
            if (-not (Clear-V2Clipboard)) {
                throw '无法清空系统剪贴板（可能被其他程序占用），为避免误用旧内容，停止点击。'
            }
            $script:V2CopyAttemptNo++
            return [pscustomobject]@{ X = [int]$iconNow.ScreenX; Y = [int]$iconNow.ScreenY }
        }
        $assert = {
            try { $raw = Get-V2ClipboardRaw } catch { return $false }
            $clipCode = ConvertTo-V2InviteCode -Value $raw -Pattern ([string]$cfg.codePattern)
            if (-not $clipCode) { return $false }
            if ($clipCode -eq $script:V2CopyExpectedCode) {
                return [pscustomobject]@{ code = $clipCode; raw = $raw }
            }
            return $false
        }
        try {
            $ok = Invoke-V2ClickAssertRetry -Hwnd $Hwnd -Step '房间 - 邀请码复制图标' -AnchorName ([string]$ic.anchorName) -Locate $locate -Assert $assert -MaxTries ([int]$cfg.timing.maxTries) -AssertTimeoutMs ([int]$cfg.timing.assertTimeoutMs) -AssertPollMs ([int]$cfg.timing.assertPollMs) -PostClickMs 250 -JitterPx ([int]$ic.clickJitterPx)
            $result.success = $true
            $result.status = 'copied'
            $result.code = [string]$ok.code
            $result.roomCode = $script:V2CopyExpectedCode
            $result.attempts = [int]$script:V2CopyAttemptNo
            Write-V2Log ("复制邀请码成功：code={0}（与房间显示一致；点击 {1} 次）" -f $result.code, $result.attempts) 'OK'
        } catch {
            $result.status = 'failed'
            $result.attempts = [int]$script:V2CopyAttemptNo
            $result.reason = ("{0}；锚点提示：{1}" -f $_.Exception.Message, $result.anchorHint)
            Write-V2Log ("复制邀请码失败：{0}" -f $result.reason) 'ERROR'
        }
        return $result
    } catch {
        $result.status = 'failed'
        $result.reason = [string]$_.Exception.Message
        try { Write-V2Log ("复制邀请码异常：{0}" -f $result.reason) 'ERROR' } catch { }
        return $result
    }
}
