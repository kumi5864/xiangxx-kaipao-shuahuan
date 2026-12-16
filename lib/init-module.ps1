# ============================================================
# v2 / init-module.ps1
# 功能模块：初始化（F5/最大化/网页全屏/固定窗口/等加载/战斗×5/健康检查）。
# 依赖 core.ps1，入口脚本负责先 dot-source core.ps1。
# ============================================================
function Find-V2FullscreenEntry {
    param($Win, [int]$TimeoutSec = 45)
    $cfg = Get-V2InitConfig
    $poll = [int]$cfg.timing.fullscreenPollMs
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $lastLog = [datetime]::MinValue
    while ((Get-Date) -lt $deadline) {
        $w = Get-V2Window $Win.Hwnd
        try {
            $top = Get-V2TopOcr -Win $w -Tag 'findfs'
            $hit = Get-V2OcrFullscreenHit -Boxes $top.Boxes
            if ($hit.ExitFound) {
                return [pscustomobject]@{
                    Mode = 'gameFullscreen'
                    X = [int]($w.X + $top.OriginX + $hit.ExitBox.CX)
                    Y = [int]($w.Y + $top.OriginY + $hit.ExitBox.CY)
                    Box = $hit.ExitBox
                }
            }
            if ($hit.EnterFound) {
                return [pscustomobject]@{
                    Mode = 'pageMode'
                    X = [int]($w.X + $top.OriginX + $hit.EnterBox.CX)
                    Y = [int]($w.Y + $top.OriginY + $hit.EnterBox.CY)
                    Box = $hit.EnterBox
                }
            }
        } catch {
            Write-V2Log ("等待全屏按钮时 OCR 暂不可用：{0}" -f $_.Exception.Message) 'WARN'
        }
        if (((Get-Date) - $lastLog).TotalSeconds -ge 8) {
            Write-V2Log ("等待页面出现「全屏」/「退出全屏」按钮…（hwnd={0}）" -f $w.Hwnd)
            $lastLog = Get-Date
        }
        Start-Sleep -Milliseconds $poll
    }
    throw ("等待 {0} 秒仍没在页面右上角找到「全屏」/「退出全屏」按钮（hwnd={1}）。页面可能没加载完或不是游戏页面。" -f $TimeoutSec, $Win.Hwnd)
}

function Exit-V2GameWebFullscreenIfNeeded {
    # 如果窗口当前已经处于游戏网页全屏：先点「退出全屏」，再让初始化去 F5+重新全屏。
    # 避免在网页全屏状态直接按 F5（会导致页面状态异常/加载失败）。
    param([long]$Hwnd, [string]$Role = '', [int]$TimeoutSec = 3)
    try {
        $hit = Find-V2FullscreenEntry -Win (Get-V2Window $Hwnd) -TimeoutSec $TimeoutSec
        if ($hit.Mode -eq 'gameFullscreen' -and [int]$hit.X -gt 0 -and [int]$hit.Y -gt 0) {
            Write-V2Log ("{0}：检测到当前已在网页全屏，先点「退出全屏」再按 F5 重新初始化" -f $Role) 'STEP'
            Invoke-V2Click -Hwnd $Hwnd -ScreenX ([int]$hit.X) -ScreenY ([int]$hit.Y) -Label ($Role + ' 先退出网页全屏')
            Start-Sleep -Milliseconds 900
            return $true
        }
    } catch { }
    return $false
}

# ---------------- 截图 / 像素模板 ----------------
# ---------------- 显示状态 / 健康检查 ----------------
function Get-V2HealthState {
    param([long]$Hwnd, [switch]$AllowOcr)
    $layout = Get-V2LayoutModel
    $win = Get-V2Window $Hwnd
    $sizeOk = Test-V2WindowSizeOk -Win $win -Layout $layout -Tolerance 6
    $batch = Invoke-V2Grab $win
    try {
        $profile = Get-V2PixelProfile -Bitmap $batch.Bitmap
        $hint = Get-V2ButtonHint -Bitmap $batch.Bitmap
    } finally { $batch.Bitmap.Dispose() }
    $mode = $hint.Mode
    $src = 'pixels'
    if ($mode -eq 'unknown' -and $AllowOcr) {
        try {
            $top = Get-V2TopOcr -Win $win -Tag 'health'
            $hit = Get-V2OcrFullscreenHit -Boxes $top.Boxes
            if ($hit.ExitFound) { $mode = 'gameFullscreen'; $src = 'ocr' }
            elseif ($hit.EnterFound) { $mode = 'pageMode'; $src = 'ocr' }
        } catch {
            Write-V2Log ("健康检查 OCR 兜底失败: {0}" -f $_.Exception.Message) 'WARN'
        }
    }
    return [pscustomobject]@{
        Window = $win; SizeOk = $sizeOk; Mode = $mode; ModeSource = $src
        Profile = $profile; Hint = $hint; Loaded = $profile.Loaded; Ready = $profile.Ready
    }
}

function Get-V2EnterFullscreenPoint {
    param([long]$Hwnd)
    $win = Get-V2Window $Hwnd
    $batch = Invoke-V2Grab $win
    try { $hint = Get-V2ButtonHint -Bitmap $batch.Bitmap } finally { $batch.Bitmap.Dispose() }
    if ($hint.Mode -eq 'pageMode') {
        return [pscustomobject]@{ X = [int]($win.X + $hint.EnterX); Y = [int]($win.Y + $hint.EnterY); Source = 'pixels' }
    }
    $top = Get-V2TopOcr -Win $win -Tag 'healthfs'
    $hit = Get-V2OcrFullscreenHit -Boxes $top.Boxes
    if ($hit.EnterFound) {
        return [pscustomobject]@{ X = [int]($win.X + $top.OriginX + $hit.EnterBox.CX); Y = [int]($win.Y + $top.OriginY + $hit.EnterBox.CY); Source = 'ocr' }
    }
    return $null
}

function Wait-V2GameLoaded {
    param([long]$Hwnd, [string]$Role)
    $cfg = Get-V2InitConfig
    $deadline = (Get-Date).AddSeconds([int]$cfg.timing.loadTimeoutSec)
    $lastLog = [datetime]::MinValue
    $sawWindow = $false
    while ((Get-Date) -lt $deadline) {
        $win = Get-V2Window $Hwnd
        [void](Invoke-V2Focus $win)
        $batch = Invoke-V2Grab $win
        try { $profile = Get-V2PixelProfile -Bitmap $batch.Bitmap } finally { $batch.Bitmap.Dispose() }
        if ($profile.Loaded) {
            Write-V2Log ("页面加载完成（像素：金币/体力图标 + 底栏七宫格）: {0} navNcc={1}/{2}" -f $Role, $profile.NavNccHits, $profile.NavCount) 'OK'
            return $profile
        }
        if (-not $sawWindow) {
            Write-V2Log ("等待加载（像素检查）: {0} 金币/体力 ncc={1}/2，底栏 ncc={2}/{3}" -f $Role, $profile.ResNccHits, $profile.NavNccHits, $profile.NavCount)
            $sawWindow = $true
        }
        if (((Get-Date) - $lastLog).TotalSeconds -ge 10) {
            Write-V2Log ("仍在等待 {0} 加载… 金币/体力 ncc={1}/2，底栏 ncc={2}/{3}" -f $Role, $profile.ResNccHits, $profile.NavNccHits, $profile.NavCount)
            $lastLog = Get-Date
        }
        Start-Sleep -Milliseconds ([int]$cfg.timing.loadPollMs)
    }
    throw ("等待页面加载超时（{0} 秒）：{1} 的像素中看不到顶部金币/体力图标和底栏七宫格。请确认页面没有卡在加载/战斗/房间页。" -f $cfg.timing.loadTimeoutSec, $Role)
}

function Complete-V2MainReady {
    param([long]$Hwnd, [string]$Role)
    $cfg = Get-V2InitConfig
    $maxBatches = [int]$cfg.timing.readyBatches
    $perBatch = [int]$cfg.timing.clickBatchCount
    for ($batch = 1; $batch -le $maxBatches; $batch++) {
        $win = Get-V2Window $Hwnd
        $pt = Get-V2FightAnchorPoint -Win $win
        Write-V2Log ("{0}：点击底栏「战斗」×{1}（第 {2}/{3} 批，锚点 ({4},{5})）" -f $Role, $perBatch, $batch, $maxBatches, $pt.LocalX, $pt.LocalY) 'STEP'
        for ($i = 1; $i -le $perBatch; $i++) {
            Invoke-V2Click -Hwnd $Hwnd -ScreenX $pt.X -ScreenY $pt.Y -Label ("{0} 底栏战斗 {1}/{2}" -f $Role, $i, $perBatch)
            Start-Sleep -Milliseconds ([int]$cfg.timing.clickIntervalMs)
        }
        Start-Sleep -Milliseconds ([int]$cfg.timing.afterClickBatchMs)
        $deadline = (Get-Date).AddMilliseconds([int]$cfg.timing.readyWaitMs)
        do {
            $win = Get-V2Window $Hwnd
            [void](Invoke-V2Focus $win)
            $grab = Invoke-V2Grab $win
            try {
                $profile = Get-V2PixelProfile -Bitmap $grab.Bitmap
                if ($profile.Ready) {
                    $diag = Join-Path $script:V2OutDir 'last_init_ready.png'
                    try { Save-V2Bitmap -Bitmap $grab.Bitmap -Path $diag } catch { }
                }
            } finally { $grab.Bitmap.Dispose() }
            if ($profile.Ready) { break }
            Start-Sleep -Milliseconds ([int]$cfg.timing.readyPollMs)
        } while ((Get-Date) -lt $deadline)
        if ($profile.Ready) {
            Write-V2Log ("{0} 主界面就绪（像素正常，无压暗/弹窗遮罩）: 金币/体力 sad={1}/2，底栏 sad={2}/{3}，底栏亮度={4}" -f $Role, $profile.ResSadHits, $profile.NavSadHits, $profile.NavCount, $profile.NavLuma) 'OK'
            return $profile
        }
        Write-V2Log ("点击后像素仍不正常: 金币/体力 sad={0}/2，底栏 sad={1}/{2}，底栏亮度={3}（可能在压暗/弹窗中）" -f $profile.ResSadHits, $profile.NavSadHits, $profile.NavCount, $profile.NavLuma) 'WARN'
    }
    throw ("{0}：点击底栏「战斗」×{1} 后，像素检查仍不是正常主界面（有压暗/弹窗遮罩）。未继续操作。" -f $Role, ($perBatch * $maxBatches))
}

function Report-V2InitStep {
    param([string]$Role, [string]$Status, [string]$Note = '')
    try { Report-V2Step -Role $Role -StepId ('init_' + $Role) -Status $Status -Note $Note } catch { }
}

function Invoke-V2InitializeWindow {
    param([long]$Hwnd, [string]$Role = 'host')
    $cfg = Get-V2InitConfig
    # 初始化从整窗原始坐标开始：F5/最大化后先找网页内「全屏」按钮，找到/点完后再切到画布归一化模式。
    Set-V2CaptureMode -Hwnd $Hwnd -Mode 'raw'
    $win = Get-V2Window $Hwnd
    if (-not ($win.Title -like '*向僵尸开炮*' -or $win.Title -like '*向僵*开炮*')) {
        throw ("窗口标题不是《向僵尸开炮》: hwnd={0} title={1}" -f $Hwnd, $win.Title)
    }
    Write-V2Log ("========== 初始化 {0}（hwnd={1}，{2}） ==========" -f $Role, $Hwnd, $win.Browser) 'STEP'
    Report-V2InitStep -Role $Role -Status 'running' -Note '开始初始化：F5 / 最大化 / 网页全屏'
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds

    # 0) 若当前是浏览器级全屏，先退出，保证下一步是“最大化”而不是全屏。
    [void](Exit-V2BrowserFullscreenIfNeeded -Hwnd $Hwnd -Tag ($Role + ' 开始前'))
    # 0.5) 若当前已经在游戏网页全屏：先点「退出全屏」再 F5，避免在全屏状态按 F5 导致页面异常。
    #      正确顺序始终是：退出网页全屏（如有）→ F5 → 最大化 → 点网页「全屏」。
    [void](Exit-V2GameWebFullscreenIfNeeded -Hwnd $Hwnd -Role $Role -TimeoutSec 3)

    # 1) F5 + 最大化
    $win = Get-V2Window $Hwnd
    [void](Invoke-V2Focus $win)
    [V2Win32]::Key(0x74, 0x3F)
    Write-V2Log ("{0}：已发送 F5" -f $Role)
    Start-Sleep -Milliseconds ([int]$cfg.timing.afterF5Ms)
    $win = Get-V2Window $Hwnd
    [void](Invoke-V2Focus $win)
    [void][V2Win32]::ShowWindow([IntPtr]$Hwnd, 3)
    Start-Sleep -Milliseconds ([int]$cfg.timing.maximizeWaitMs)
    Write-V2Log ("{0}：浏览器已最大化，等待「全屏」按钮出现（只读右上角小区域 OCR）" -f $Role)
    Report-V2InitStep -Role $Role -Status 'running' -Note 'F5 已发送，浏览器最大化，查找/点击网页全屏'

    # 2) 找网页内「全屏」；如果已经是「退出全屏」则跳过点击。
    $hit = Find-V2FullscreenEntry -Win (Get-V2Window $Hwnd) -TimeoutSec ([int]$cfg.timing.fullscreenTimeoutSec)
    if ($hit.Mode -eq 'pageMode') {
        Write-V2Log ("{0}：点击网页内「全屏」按钮 @({1},{2})" -f $Role, $hit.X, $hit.Y)
        Invoke-V2Click -Hwnd $Hwnd -ScreenX $hit.X -ScreenY $hit.Y -Label ($Role + ' 网页全屏')
        Start-Sleep -Milliseconds ([int]$cfg.timing.afterFullscreenClickMs)
        [void](Exit-V2BrowserFullscreenIfNeeded -Hwnd $Hwnd -Tag ($Role + ' 点击全屏后'))
    } else {
        Write-V2Log ("{0}：页面右上角已是「退出全屏」，跳过网页全屏点击" -f $Role)
    }

    # 3) 缩回并固定成并排窗口
    [void](Set-V2WindowFixed -Hwnd $Hwnd -Role $Role)
    $geo = $null
    try { $geo = Get-V2WindowGeometry -Real (Get-V2WindowReal -Hwnd $Hwnd) } catch { }
    if ($null -ne $geo -and $geo.Ok) {
        Set-V2CaptureMode -Hwnd $Hwnd -Mode 'canvas' -TargetW ([int]$geo.VirtualW) -TargetH ([int]$geo.VirtualH)
        Write-V2Log ("{0}：已启用网页内容区坐标归一化（浏览器标签栏/侧边栏/底部栏不参与识别）；网页内容区 {1}x{2}，画布缩放 {3:F3}" -f $Role, $geo.Viewport.W, $geo.Viewport.H, $geo.Scale) 'OK'
    } else {
        Write-V2Log ("{0}：未识别到浏览器网页内容区，沿用整窗坐标（{1}）" -f $Role, $(if ($null -ne $geo) { $geo.Why } else { '测量失败' })) 'WARN'
    }
    Report-V2InitStep -Role $Role -Status 'running' -Note '固定窗口并排 740x1308，等待页面加载（像素）'

    # 4) 像素等加载
    $profile = Wait-V2GameLoaded -Hwnd $Hwnd -Role $Role
    if (-not $profile.Loaded) { throw ("{0} 页面未加载" -f $Role) }
    $diag = Join-Path $script:V2OutDir ('last_loaded_' + $Role + '.png')
    try { $g = Invoke-V2Grab (Get-V2Window $Hwnd); Save-V2Bitmap -Bitmap $g.Bitmap -Path $diag; $g.Bitmap.Dispose() } catch { }

    # 5) 底栏「战斗」×5（不预判弹窗）+ 像素断言
    Report-V2InitStep -Role $Role -Status 'running' -Note '页面已加载，点底栏「战斗」×5 并做像素断言'
    [void](Complete-V2MainReady -Hwnd $Hwnd -Role $Role)
    Write-V2Log ("{0} 初始化完成" -f $Role) 'OK'
}

function Save-V2InitState {
    param([long]$Hwnd, [string]$Role, $Health)
    $layout = Get-V2LayoutModel
    $win = $Health.Window
    $uiDir = Get-V2UiDir
    $path = Join-Path $uiDir ('init_' + $Hwnd + '.json')
    $data = [pscustomobject]@{
        hwnd = $Hwnd
        role = $Role
        ok = $true
        initializedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        browser = [string]$win.Browser
        title = [string]$win.Title
        x = [int]$win.X; y = [int]$win.Y; w = [int]$win.W; h = [int]$win.H
        targetW = [int]$layout.TargetW; targetH = [int]$layout.TargetH
        targetHostX = [int]$layout.HostX; targetGuestX = [int]$layout.GuestX; targetY = [int]$layout.HostY
        mode = [string]$Health.Mode
        modeSource = [string]$Health.ModeSource
    }
    Write-V2JsonAtomic -Path $path -Data $data
    Write-V2Log ("已保存窗口初始化状态: {0} -> {1}" -f $Role, $path) 'OK'
}

function Invoke-V2EnsureHealthy {
    param([long]$Hwnd, [string]$Role, [int]$MaxRepair = 2)
    $cfg = Get-V2InitConfig
    # 可能用户此前退出了网页全屏：先按当前画面同步一次识别模式（canvas/raw）。
    try { [void](Sync-V2CaptureMode -Hwnd $Hwnd) } catch { }
    for ($i = 0; $i -le $MaxRepair; $i++) {
        $h = Get-V2HealthState -Hwnd $Hwnd -AllowOcr
        $exp = Get-V2WindowExpectedSize -Win $h.Window -Layout (Get-V2LayoutModel)
        Write-V2Log ("健康检查 {0}: 尺寸={1}（{2}x{3}，目标 {4}x{5}；识别模式={6}），右上角状态={7}（来源 {8}），像素就绪={9}" -f $Role, $(if ($h.SizeOk) { '正常' } else { '不符' }), $h.Window.W, $h.Window.H, $exp.W, $exp.H, $h.Window.Mode, $h.Mode, $h.ModeSource, $h.Ready)
        if ($h.SizeOk -and $h.Mode -eq 'gameFullscreen') {
            Save-V2InitState -Hwnd $Hwnd -Role $Role -Health $h
            Report-V2InitStep -Role $Role -Status 'done' -Note '初始化/健康检查通过：分辨率与游戏全屏正常'
            return $h
        }

        if ($h.SizeOk -and $h.Mode -eq 'pageMode') {
            Write-V2Log ("{0} 还停在网页模式（右上角是「全屏」），点击它" -f $Role) 'STEP'
            $clicked = $false
            for ($try = 1; $try -le 2; $try++) {
                $pt = Get-V2EnterFullscreenPoint -Hwnd $Hwnd
                if ($null -eq $pt) { break }
                Invoke-V2Click -Hwnd $Hwnd -ScreenX $pt.X -ScreenY $pt.Y -Label ($Role + ' 网页全屏(健康检查)')
                $clicked = $true
                Start-Sleep -Milliseconds ([int]$cfg.timing.afterFullscreenClickMs)
                [void](Exit-V2BrowserFullscreenIfNeeded -Hwnd $Hwnd -Tag ($Role + ' 健康检查点全屏后'))
                Set-V2WindowFixed -Hwnd $Hwnd -Role $Role | Out-Null
                $h2 = Get-V2HealthState -Hwnd $Hwnd -AllowOcr
                if ($h2.SizeOk -and $h2.Mode -eq 'gameFullscreen') {
                    Write-V2Log ("{0} 点击网页全屏后恢复健康" -f $Role) 'OK'
                    Save-V2InitState -Hwnd $Hwnd -Role $Role -Health $h2
                    Report-V2InitStep -Role $Role -Status 'done' -Note '点击网页全屏后恢复健康'
                    return $h2
                }
            }
            if ($clicked) {
                Write-V2Log ("{0} 点击网页全屏后仍未恢复，按规则重新初始化该窗口" -f $Role) 'WARN'
            }
        }
        if ($i -lt $MaxRepair) {
            Write-V2Log ("{0} 需要重新初始化该窗口（{1}）" -f $Role, $(if (-not $h.SizeOk) { '分辨率不是固定值' } else { '右上角看不到「退出全屏」/「全屏」' })) 'WARN'
            Invoke-V2InitializeWindow -Hwnd $Hwnd -Role $Role
        }
    }
    throw ("{0}：健康检查未通过（尺寸/游戏全屏状态异常），重新初始化后仍不健康。" -f $Role)
}

function Invoke-V2InitRoleFlow {
    param([long]$Hwnd, [string]$Role, [switch]$OnlyHealth)
    if ($OnlyHealth) { Report-V2InitStep -Role $Role -Status 'running' -Note '健康检查' }
    try {
        if (-not $OnlyHealth) { Invoke-V2InitializeWindow -Hwnd $Hwnd -Role $Role }
        [void](Invoke-V2EnsureHealthy -Hwnd $Hwnd -Role $Role)
    } catch {
        Report-V2InitStep -Role $Role -Status 'failed' -Note ([string]$_.Exception.Message)
        throw
    }
}

function Initialize-V2All {
    param([long]$HostHwnd, [long]$GuestHwnd)
    $layout = Get-V2LayoutModel
    Write-V2Log ("目标布局：{0}x{1}，左右并排，间隔 {2}px；房主 @({3},{4})，从机 @({5},{6}){7}" -f $layout.TargetW, $layout.TargetH, $layout.Gap, $layout.HostX, $layout.HostY, $layout.GuestX, $layout.GuestY, $(if ($layout.Scaled) { '（屏幕放不下标准尺寸，已按比例缩小）' } else { '' }))
    Invoke-V2InitRoleFlow -Hwnd $HostHwnd -Role 'host'
    Invoke-V2InitRoleFlow -Hwnd $GuestHwnd -Role 'guest'
    Write-V2Log "两个窗口初始化完成并通过健康检查"
}

function Get-V2WindowSummary {
    param($Win)
    $layout = Get-V2LayoutModel
    $grab = $null
    $prof = $null
    try {
        $grab = Invoke-V2Grab $Win
        try { $prof = Get-V2PixelProfile -Bitmap $grab.Bitmap } finally { $grab.Bitmap.Dispose() }
    } catch { }
    return [pscustomobject]@{
        Hwnd = $Win.Hwnd; Title = $Win.Title; Browser = $Win.Browser
        X = $Win.X; Y = $Win.Y; W = $Win.W; H = $Win.H
        Mode = [string]$Win.Mode
        SizeOk = (Test-V2WindowSizeOk -Win $Win -Layout $layout -Tolerance 6)
        Loaded = $(if ($prof) { $prof.Loaded } else { $false }); Ready = $(if ($prof) { $prof.Ready } else { $false })
        Profile = $prof
    }
}
