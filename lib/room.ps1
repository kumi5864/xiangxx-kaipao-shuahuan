# ============================================================
# v2 / room.ps1
# 功能模块：房主创建房间（主界面 → 基地 → 历练大厅 → 寰球救援挑战 → 房间）。
#   所有点击走 core 的 Invoke-V2ClickAssertRetry + 像素状态断言；
#   尽量只用固定锚点/模板；仅锚点缺失或读房间人数时做小区域 OCR。
#   依赖 core.ps1 + state.ps1。
# ============================================================
$script:V2RoomCfg = $null
$script:V2RoomCfgSig = ''
$script:V2RoomGuardHwnd = 0
$script:V2RoomGuardFrom = @()
$script:V2RoomAssertWant = ''
$script:V2RoomLocateMode = 'anchor'
$script:V2RoomAnchorName = ''

function Get-V2RoomConfig {
    $p = Join-Path $script:V2ConfigDir 'room.json'
    if (-not (Test-Path -LiteralPath $p)) { throw "找不到建房配置: $p" }
    $sig = Get-V2FileSignature -Path $p
    if ($null -eq $script:V2RoomCfg -or $script:V2RoomCfgSig -ne $sig) {
        $script:V2RoomCfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        $script:V2RoomCfgSig = $sig
    }
    return $script:V2RoomCfg
}

function Get-V2AnchorCachePath {
    return (Join-Path $script:V2OutDir 'anchors_cache.json')
}

function Get-V2RoomOcrRegion {
    param($Bitmap, [long]$Hwnd, [string]$Tag, $Region)
    $cfg = Get-V2StateConfig
    $rx = [int][Math]::Round([double]$Region.x * $Bitmap.Width / [double]$cfg.reference.width)
    $ry = [int][Math]::Round([double]$Region.y * $Bitmap.Height / [double]$cfg.reference.height)
    $rw = [int][Math]::Round([double]$Region.w * $Bitmap.Width / [double]$cfg.reference.width)
    $rh = [int][Math]::Round([double]$Region.h * $Bitmap.Height / [double]$cfg.reference.height)
    if ($rx -lt 0) { $rx = 0 }; if ($ry -lt 0) { $ry = 0 }
    if ($rx + $rw -gt $Bitmap.Width) { $rw = $Bitmap.Width - $rx }
    if ($ry + $rh -gt $Bitmap.Height) { $rh = $Bitmap.Height - $ry }
    $crop = $Bitmap.Clone((New-Object System.Drawing.Rectangle($rx, $ry, $rw, $rh)), $Bitmap.PixelFormat)
    if (-not (Test-Path -LiteralPath $script:V2OcrDir)) { New-Item -ItemType Directory -Force -Path $script:V2OcrDir | Out-Null }
    $png = Join-Path $script:V2OcrDir ('roomfind_{0}_{1}_{2}_{3}.png' -f $Hwnd, $Tag, $PID, [guid]::NewGuid().ToString('N'))
    try {
        try { $crop.Save($png, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $crop.Dispose() }
        $boxes = @(Invoke-V2Ocr -PngPath $png)
    } finally {
        try { Remove-Item -LiteralPath $png -Force -ErrorAction SilentlyContinue } catch { }
    }
    return [pscustomobject]@{ OriginX = $rx; OriginY = $ry; Boxes = $boxes; Path = $png }
}

function Save-V2AnchorCache {
    param([string]$Name, [double]$Fx, [double]$Fy, [string]$Source)
    $path = Get-V2AnchorCachePath
    $data = Read-V2Json -Path $path
    if ($null -eq $data) { $data = [pscustomobject]@{} }
    $entry = [pscustomobject]@{ fx = $Fx; fy = $Fy; source = $Source; savedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff') }
    $data | Add-Member -NotePropertyName $Name -NotePropertyValue $entry -Force
    Write-V2JsonAtomic -Path $path -Data $data
}

function Resolve-V2RoomAnchor {
    param([string]$Name, [long]$Hwnd = 0)
    $cfg = Get-V2RoomConfig
    $prop = $cfg.anchors.PSObject.Properties[$Name]
    if ($null -ne $prop) {
        return [pscustomobject]@{ Name = $Name; Fx = [double]$prop.Value.fx; Fy = [double]$prop.Value.fy; Source = 'config' }
    }
    $cache = Read-V2Json -Path (Get-V2AnchorCachePath)
    if ($null -ne $cache) {
        $cp = $cache.PSObject.Properties[$Name]
        if ($null -ne $cp) { return [pscustomobject]@{ Name = $Name; Fx = [double]$cp.Value.fx; Fy = [double]$cp.Value.fy; Source = 'cache' } }
    }
    if ($Hwnd -gt 0 -and ($Name -eq 'trainingHall' -or $Name -eq 'hallChallengeFallback')) {
        $found = Find-V2RoomAnchorByOcr -Name $Name -Hwnd $Hwnd
        if ($null -ne $found) {
            Save-V2AnchorCache -Name $Name -Fx $found.Fx -Fy $found.Fy -Source 'ocr'
            return [pscustomobject]@{ Name = $Name; Fx = $found.Fx; Fy = $found.Fy; Source = 'ocr' }
        }
    }
    throw ("缺建房锚点: {0}（可在 config\room.json 配置，或让程序在对应页面首次 OCR 识别）" -f $Name)
}

function Find-V2RoomAnchorByOcr {
    param([string]$Name, [long]$Hwnd)
    $cfg = Get-V2RoomConfig
    $disc = $cfg.discovery.$Name
    if ($null -eq $disc) { return $null }
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        $ocr = Get-V2RoomOcrRegion -Bitmap $grab.Bitmap -Hwnd $Hwnd -Tag ('find_' + $Name) -Region $disc.region
    } finally { $grab.Bitmap.Dispose() }
    $boxes = @($ocr.Boxes)
    $hit = $null
    if ($Name -eq 'hallChallengeFallback') {
        $title = @($boxes | Where-Object { $_.Norm -match [string]$disc.titleKeyword } | Select-Object -First 1)
        if ($title.Count -lt 1) { return $null }
        $cands = @($boxes | Where-Object { $_.Norm -match [string]$disc.buttonKeyword -and $_.CY -gt ($title[0].CY + 60) -and $_.CY -lt ($title[0].CY + 320) -and [Math]::Abs($_.CX - $title[0].CX) -lt 220 })
        if ($cands.Count -lt 1) { return $null }
        $hit = $cands | Sort-Object { [Math]::Abs($_.CY - ($title[0].CY + 200)) } | Select-Object -First 1
    } else {
        $h = @($boxes | Where-Object { $_.Norm -match [string]$disc.keyword } | Select-Object -First 1)
        if ($h.Count -lt 1) { return $null }
        $hit = $h[0]
    }
    $lx = [double]($ocr.OriginX + $hit.CX); $ly = [double]($ocr.OriginY + $hit.CY)
    $a = Convert-V2WindowLocalToCanvas -Win $win -LocalX $lx -LocalY $ly
    return [pscustomobject]@{ Fx = $a.Fx; Fy = $a.Fy; Text = [string]$hit.Text }
}

function Get-V2RoomAnchorScreenPoint {
    param([long]$Hwnd, [string]$Name)
    $win = Get-V2Window $Hwnd
    $a = Resolve-V2RoomAnchor -Name $Name -Hwnd $Hwnd
    $p = Convert-V2CanvasToWindowLocal -Win $win -Fx $a.Fx -Fy $a.Fy
    return [pscustomobject]@{
        X = [int][Math]::Round($win.X + $p.LocalX)
        Y = [int][Math]::Round($win.Y + $p.LocalY)
        LocalX = [int][Math]::Round($p.LocalX); LocalY = [int][Math]::Round($p.LocalY)
        Source = $a.Source; AnchorName = $Name
    }
}

function Get-V2HallChallengePoint {
    param([long]$Hwnd)
    $stateCfg = Get-V2StateConfig
    $roomCfg = Get-V2RoomConfig
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        $bmp = $grab.Bitmap
        $sx = $bmp.Width / [double]$stateCfg.reference.width
        $sy = $bmp.Height / [double]$stateCfg.reference.height
        $pts = @()
        foreach ($ic in @($roomCfg.hallIcons)) {
            $t = [pscustomobject]@{ file = $ic.file; cx = $ic.cx; cy = $ic.cy; radius = $ic.radius; sadMax = $ic.sadMax; nccMin = $ic.nccMin }
            $m = Get-V2StateMetric -Bitmap $bmp -TplCfg $t -ScaleX $sx -ScaleY $sy
            if ($m.Sad -le [double]$ic.sadMax -and $m.Ncc -ge [double]$ic.nccMin) {
                $px = [double]$m.SadCx + [double]$ic.dx * $sx
                $py = [double]$m.SadCy + [double]$ic.dy * $sy
                $pts += [pscustomobject]@{ LocalX = $px; LocalY = $py; Icon = [string]$ic.name }
            }
        }
    } finally { $grab.Bitmap.Dispose() }
    if ($pts.Count -gt 0) {
        $lx = ($pts | Measure-Object -Property LocalX -Average).Average
        $ly = ($pts | Measure-Object -Property LocalY -Average).Average
        Write-V2Log ("寰球救援挑战：用 {0} 个固定图标锚点推算 → 窗口内 ({1:F0},{2:F0})" -f $pts.Count, $lx, $ly)
        return [pscustomobject]@{ X = [int][Math]::Round($win.X + $lx); Y = [int][Math]::Round($win.Y + $ly); LocalX = [int][Math]::Round($lx); LocalY = [int][Math]::Round($ly); Source = ('icons:' + (($pts | ForEach-Object { $_.Icon }) -join ',')) }
    }
    $fallback = Get-V2RoomAnchorScreenPoint -Hwnd $Hwnd -Name 'hallChallengeFallback'
    Write-V2Log ("寰球救援挑战：图标模板都没匹配上，使用缓存的挑战锚点 {0}" -f $fallback.Source) 'WARN'
    return $fallback
}

function Assert-V2RoomGuard {
    param([long]$Hwnd, [string[]]$ExpectedFrom)
    $st = Get-V2PageState -Hwnd $Hwnd -AllowOcr:$false
    if ($st.code -eq 'dialog' -or $st.code -eq 'loading' -or $st.code -eq 'unknown') {
        # 只有像素看不清时才做一次小区域 OCR，用来识别硬停/挡路对话框或加载中
        $st2 = Get-V2PageState -Hwnd $Hwnd -AllowOcr
        if ($st2.code -eq 'dialog') {
            throw ("页面被对话框挡住：{0}（{1}）" -f $st2.label, $st2.dialog)
        }
        if ($st2.code -eq 'loading' -or $st2.code -eq 'battle' -or $st2.code -eq 'battleLoading' -or $st2.code -eq 'settle' -or $st2.code -eq 'unknown') {
            throw ("页面当前不是可点击状态：{0}（{1}）" -f $st2.label, $st2.code)
        }
        $st = $st2
    }
    if ($ExpectedFrom -notcontains $st.code) {
        throw ("开始点击前页面已意外变化：当前={0}（{1}），期望 {2}" -f $st.label, $st.code, ($ExpectedFrom -join '/'))
    }
}

function Invoke-V2RoomClickStep {
    param([long]$Hwnd, [string]$Step, [string]$AnchorName, [string[]]$From, [string]$Want, [int]$MaxTries = 4)
    Write-V2Log ("建房步骤：{0}（当前应为 {1} → 目标 {2}）" -f $Step, ($From -join '/'), $Want) 'STEP'
    $script:V2RoomGuardHwnd = $Hwnd
    $script:V2RoomGuardFrom = $From
    $script:V2RoomAssertWant = $Want
    $script:V2RoomAnchorName = $AnchorName
    $locate = {
        Assert-V2RoomGuard -Hwnd $script:V2RoomGuardHwnd -ExpectedFrom $script:V2RoomGuardFrom
        if ($script:V2RoomAnchorName -eq 'hallChallenge') {
            return (Get-V2HallChallengePoint -Hwnd $script:V2RoomGuardHwnd)
        }
        return (Get-V2RoomAnchorScreenPoint -Hwnd $script:V2RoomGuardHwnd -Name $script:V2RoomAnchorName)
    }
    $assert = {
        $st = Get-V2PageState -Hwnd $script:V2RoomGuardHwnd -AllowOcr:$false
        if ($st.code -eq $script:V2RoomAssertWant) { return $true }
        return $false
    }
    [void](Invoke-V2ClickAssertRetry -Hwnd $Hwnd -Step $Step -AnchorName $AnchorName -Locate $locate -Assert $assert -MaxTries $MaxTries -AssertTimeoutMs 7000 -AssertPollMs 350 -PostClickMs 500 -JitterPx 3)
}

function Invoke-V2CreateRoom {
    param([long]$HostHwnd, [switch]$Preview)
    $result = [pscustomobject]@{ StartedFrom = ''; Created = $false; FinalState = $null; RoomOccupancy = ''; Preview = [bool]$Preview; Steps = @() }
    $steps = @()
    $initial = Get-V2PageState -Hwnd $HostHwnd -AllowOcr
    $result.StartedFrom = $initial.code
    Write-V2Log ("建房入口状态：{0}（{1}，来源 {2}；{3}）" -f $initial.label, $initial.code, $initial.source, $initial.evidence)
    if ($initial.code -eq 'dialog') {
        if (Test-V2StateIsHardStop $initial) { throw ("[HARD_STOP] 页面是硬停对话框：{0}" -f $initial.label) }
        throw ("当前页面被对话框挡住，不能建房：{0}" -f $initial.label)
    }
    if ($initial.code -eq 'room') {
        if ($Preview) {
            Write-V2Log '只读预览：已经在房间里 → 真实执行会跳过建房，直接返回房间状态。'
            $result.FinalState = $initial
            Write-V2Log '只读预览完成（未点击游戏）。'
            return $result
        }
        $occ = Get-V2RoomOccupancy -Hwnd $HostHwnd
        $result.RoomOccupancy = $occ.Occupancy
        $result.FinalState = $initial
        Write-V2Log ("已经在房间里 → 跳过建房。房间人数：{0}（{1}）" -f $occ.Occupancy, $occ.Evidence) 'OK'
        return $result
    }
    if ($initial.code -ne 'home' -and $initial.code -ne 'base') {
        throw ("当前页面是 {0}（{1}），既不是主界面也不是基地页，不能建房。请先回到主界面。" -f $initial.label, $initial.code)
    }
    if ($Preview) {
        $plan = @()
        if ($initial.code -eq 'home') { $plan += '点底栏「基地」→ 像素确认基地页(基地按钮橙色高亮+研究所模板)' }
        $plan += '点「历练大厅」锚点 → 像素确认历练大厅页(寰球救援行图标)'
        $plan += '用寰球救援行宝箱/钻石/钥匙图标锚点 + 相对偏移点「挑战」→ 像素确认房间页(方案/成就/排行等)'
        Write-V2Log ('只读预览：真实执行会按以下顺序：' + ($plan -join ' → '))
        Write-V2Log '只读预览完成（未点击游戏）。'
        return $result
    }

    $enteredBase = ($initial.code -eq 'base')
    if (-not $enteredBase) {
        Invoke-V2RoomClickStep -Hwnd $HostHwnd -Step '主界面底栏「基地」' -AnchorName 'navBase' -From @('home') -Want 'base'
        $steps += 'base'
        Report-V2Step -Role 'host' -StepId 'create_room' -Status 'running' -Note '已到基地页：准备点「历练大厅」'
        Write-V2Log '像素确认：基地按钮已橙色高亮，基地页就绪。' 'OK'
    } else {
        Write-V2Log '已经在基地页，跳过点底栏「基地」。'
    }
    Invoke-V2RoomClickStep -Hwnd $HostHwnd -Step '基地页「历练大厅」' -AnchorName 'trainingHall' -From @('base') -Want 'hall'
    $steps += 'hall'
    Report-V2Step -Role 'host' -StepId 'create_room' -Status 'running' -Note '已到历练大厅：准备点寰球救援「挑战」'
    Write-V2Log '像素确认：已进入历练大厅页。' 'OK'
    Invoke-V2RoomClickStep -Hwnd $HostHwnd -Step '寰球救援「挑战」' -AnchorName 'hallChallenge' -From @('hall') -Want 'room'
    $steps += 'room'
    Report-V2Step -Role 'host' -StepId 'create_room' -Status 'running' -Note '挑战已点击，已进入房间页'
    $final = Get-V2PageState -Hwnd $HostHwnd -AllowOcr
    if ($final.code -ne 'room') { throw ("点完挑战后最后确认不是房间页：{0}（{1}）" -f $final.label, $final.code) }
    $occ = Get-V2RoomOccupancy -Hwnd $HostHwnd
    $result.Created = $true
    $result.FinalState = $final
    $result.RoomOccupancy = $occ.Occupancy
    $result.Steps = $steps
    Write-V2Log ("建房完成：已在房间（人数={0}；{1}）" -f $occ.Occupancy, $occ.Evidence) 'OK'
    return $result
}
