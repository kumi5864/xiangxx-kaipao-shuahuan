# ============================================================
# v2 / state.ps1
# 功能模块：单窗口页面状态检测。
#   像素模板先判页面；被遮挡/未知时才对窗口中心小区域做 OCR。
#   依赖 core.ps1。入口/后台状态监视器/建房模块都复用这里的函数。
# 结果对象的 code: home / base / hall / room / battle / battleLoading /
#                  settle / loading / dialog / unknown
# ============================================================
$script:V2StateCfg = $null
$script:V2StateCfgSig = ''
$script:V2StateTplCache = @{}

function Get-V2StateConfig {
    $p = Join-Path $script:V2ConfigDir 'state.json'
    if (-not (Test-Path -LiteralPath $p)) { throw "找不到状态配置: $p" }
    $sig = Get-V2FileSignature -Path $p
    if ($null -eq $script:V2StateCfg -or $script:V2StateCfgSig -ne $sig) {
        $script:V2StateCfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        $script:V2StateCfgSig = $sig
    }
    return $script:V2StateCfg
}

function Get-V2StateTemplateBitmap {
    param([string]$RelFile, [double]$Scale = 1.0)
    $cfg = Get-V2StateConfig
    $base = Join-Path $script:V2ConfigDir ([string]$cfg.templateDir)
    $file = Join-Path $base $RelFile
    if (-not (Test-Path -LiteralPath $file)) { throw "找不到状态模板: $file" }
    $key = ('{0}|{1:F3}' -f $RelFile, $Scale)
    $sig = Get-V2FileSignature -Path $file
    if ($script:V2StateTplCache.ContainsKey($key)) {
        $cached = $script:V2StateTplCache[$key]
        if ($null -ne $cached -and $cached.Sig -eq $sig -and $null -ne $cached.Bitmap) { return $cached.Bitmap }
        try { if ($null -ne $cached -and $null -ne $cached.Bitmap) { $cached.Bitmap.Dispose() } } catch { }
        $script:V2StateTplCache.Remove($key)
    }
    $bmp = Get-V2BitmapFromFile -Path $file
    if ([Math]::Abs($Scale - 1.0) -gt 0.006) {
        Initialize-V2RankCore
        try {
            $scaled = [RankCore]::Scale($bmp, $Scale)
            $bmp.Dispose()
            $bmp = $scaled
        } catch { }
    }
    $script:V2StateTplCache[$key] = [pscustomobject]@{ Sig = $sig; Bitmap = $bmp }
    return $bmp
}

function Get-V2StateMetric {
    param($Bitmap, $TplCfg, [double]$ScaleX, [double]$ScaleY)
    $scale = [Math]::Min($ScaleX, $ScaleY)
    $tpl = Get-V2StateTemplateBitmap -RelFile ([string]$TplCfg.file) -Scale $scale
    $cx = [int][Math]::Round([double]$TplCfg.cx * $ScaleX)
    $cy = [int][Math]::Round([double]$TplCfg.cy * $ScaleY)
    $radius = [int][Math]::Round([double]$TplCfg.radius * [Math]::Min($ScaleX, $ScaleY))
    if ($radius -lt 4) { $radius = 4 }
    $arr = [V2Pix]::FindBest($Bitmap, $tpl, $cx, $cy, $radius)
    return [pscustomobject]@{
        Sad = [double]$arr[0]; SadX = [int]$arr[1]; SadY = [int]$arr[2]
        Ncc = [double]$arr[4]; NccX = [int]$arr[5]; NccY = [int]$arr[6]
        Tpl = $TplCfg
        TplW = [int]$tpl.Width; TplH = [int]$tpl.Height
        SadCx = [int]($arr[1] + $tpl.Width / 2.0); SadCy = [int]($arr[2] + $tpl.Height / 2.0)
        NccCx = [int]($arr[5] + $tpl.Width / 2.0); NccCy = [int]($arr[6] + $tpl.Height / 2.0)
    }
}

function Get-V2PixelPageHints {
    param($Bitmap)
    $cfg = Get-V2StateConfig
    $sx = $Bitmap.Width / [double]$cfg.reference.width
    $sy = $Bitmap.Height / [double]$cfg.reference.height
    $results = @()
    foreach ($code in @($cfg.pageOrder)) {
        $page = $cfg.pages.$code
        $solidHits = 0; $nccHits = 0; $metrics = @()
        foreach ($t in @($page.templates)) {
            $m = Get-V2StateMetric -Bitmap $Bitmap -TplCfg $t -ScaleX $sx -ScaleY $sy
            if (($m.Sad -le [double]$t.sadMax) -and ($m.Ncc -ge [double]$t.nccMin)) { $solidHits++ }
            if ($m.Ncc -ge [double]$t.nccMin) { $nccHits++ }
            $metrics += $m
        }
        $results += [pscustomobject]@{
            Code = [string]$code; Label = [string]$page.label
            SolidHits = $solidHits; SadHits = $solidHits; NccHits = $nccHits
            MinSad = [int]$page.minSad; MinNcc = [int]$page.minNcc
            Metrics = $metrics
        }
    }
    $solid = @(); $underlay = @()
    foreach ($r in $results) {
        if ($r.SolidHits -ge $r.MinSad) { $solid += $r }
        if ($r.NccHits -ge $r.MinNcc) { $underlay += $r }
    }
    return [pscustomobject]@{ Pages = $results; Solid = $solid; Underlay = $underlay }
}

function Find-V2DialogTemplateHint {
    param($Bitmap)
    $cfg = Get-V2StateConfig
    $sx = $Bitmap.Width / [double]$cfg.reference.width
    $sy = $Bitmap.Height / [double]$cfg.reference.height
    foreach ($d in @($cfg.dialogTemplates)) {
        $m = Get-V2StateMetric -Bitmap $Bitmap -TplCfg $d -ScaleX $sx -ScaleY $sy
        if ($m.Sad -le [double]$d.sadMax -and $m.Ncc -ge [double]$d.nccMin) {
            return [pscustomobject]@{
                Dialog = [string]$d.dialog; Label = [string]$d.label
                Sad = [double]$m.Sad; Ncc = [double]$m.Ncc
            }
        }
    }
    return $null
}

function Get-V2OcrBoxesFromRegion {
    param($Bitmap, [long]$Hwnd, [string]$Tag, $Region)
    $cfg = Get-V2StateConfig
    $rx = [int][Math]::Round([double]$Region.x * $Bitmap.Width / [double]$cfg.reference.width)
    $ry = [int][Math]::Round([double]$Region.y * $Bitmap.Height / [double]$cfg.reference.height)
    $rw = [int][Math]::Round([double]$Region.w * $Bitmap.Width / [double]$cfg.reference.width)
    $rh = [int][Math]::Round([double]$Region.h * $Bitmap.Height / [double]$cfg.reference.height)
    if ($rx -lt 0) { $rx = 0 }; if ($ry -lt 0) { $ry = 0 }
    if ($rx + $rw -gt $Bitmap.Width) { $rw = $Bitmap.Width - $rx }
    if ($ry + $rh -gt $Bitmap.Height) { $rh = $Bitmap.Height - $ry }
    if ($rw -lt 10 -or $rh -lt 10) { return @() }
    $crop = $Bitmap.Clone((New-Object System.Drawing.Rectangle($rx, $ry, $rw, $rh)), $Bitmap.PixelFormat)
    if (-not (Test-Path -LiteralPath $script:V2OcrDir)) { New-Item -ItemType Directory -Force -Path $script:V2OcrDir | Out-Null }
    $png = Join-Path $script:V2OcrDir ('state_{0}_{1}_{2}_{3}.png' -f $Hwnd, $Tag, $PID, [guid]::NewGuid().ToString('N'))
    try {
        try { $crop.Save($png, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $crop.Dispose() }
        return @(Invoke-V2Ocr -PngPath $png)
    } finally {
        try { Remove-Item -LiteralPath $png -Force -ErrorAction SilentlyContinue } catch { }
    }
}

function Get-V2OcrTextClassification {
    param($Boxes)
    $all = (@($Boxes) | ForEach-Object { [string]$_.Norm }) -join '|'
    $mk = {
        param($Kind, $Code, $Dialog, $Label, $Evidence)
        [pscustomobject]@{ Kind = $Kind; Code = $Code; Dialog = $Dialog; Label = $Label; Evidence = $Evidence }
    }
    if ($all -match '在其他地方登录|在其它地方登录|请下线确认|请下线确') {
        return & $mk 'dialog' 'dialog' 'kicked' '对话框：异地登录' '在其他地方登录'
    }
    if ($all -match '网络断开|请重新连接|重新连接') {
        return & $mk 'dialog' 'dialog' 'network' '对话框：网络断开' '网络断开/重新连接'
    }
    if ($all -match '用户协议|隐私政策|同意并进入') {
        return & $mk 'dialog' 'dialog' 'consent' '对话框：用户协议' '用户协议'
    }
    if ($all -match '是否邀请上局队友|邀请上局队友') {
        return & $mk 'dialog' 'dialog' 'teamInviteHost' '对话框：邀请上局队友' '是否邀请上局队友'
    }
    if ($all -match '来自上局队友的邀请|是否加入队伍|是否加人队伍') {
        return & $mk 'dialog' 'dialog' 'teamInviteGuest' '对话框：收到上局队友邀请' '来自上局队友的邀请'
    }
    if ($all -match '通过玩家分享的邀请码|请输入邀请码|请输人邀请码') {
        return & $mk 'dialog' 'dialog' 'inviteInput' '对话框：输入邀请码' '请输入邀请码'
    }
    if (($all -match '请输入') -and ($all -match '确定|取消') -and ($all -notmatch '通过玩家分享') -and ($all -notmatch '请输入邀请码')) {
        return & $mk 'dialog' 'dialog' 'browserPrompt' '对话框：浏览器输入框' '请输入/确定'
    }
    if ($all -match '世界频道|跨服频道|招募频道|点击输入聊天内容') {
        return & $mk 'dialog' 'dialog' 'chat' '对话框：聊天面板' '频道/聊天'
    }
    if ($all -match '快速巡逻|最长巡逻') {
        return & $mk 'dialog' 'dialog' 'patrol' '对话框：巡逻弹窗' '快速巡逻/最长巡逻'
    }
    if ($all -match '见面豪礼') {
        return & $mk 'dialog' 'dialog' 'gift' '对话框：见面豪礼' '见面豪礼'
    }
    if ($all -match '奖励总览|伤害统计|问题上报') {
        return & $mk 'page' 'settle' '' '结算' '奖励总览/伤害统计'
    }
    if ($all -match '选择技能|已激活技能|倒计时结束后|佣兵列队') {
        return & $mk 'page' 'battle' '' '战斗' '选择技能/已激活技能'
    }
    if ($all -match '等待进攻指令|雇佣兵正在等待|点击任意位置切换') {
        return & $mk 'page' 'battleLoading' '' '战斗（加载中）' '等待进攻指令'
    }
    if ($all -match '正在重新链接基地|正在重新连接基地|游戏下载中|请稍后') {
        return & $mk 'page' 'loading' '' '加载中' '正在重新链接基地/游戏下载中'
    }
    if (($all -match '邀请码') -and ($all -match '开始游戏|踢出|离开|等待开始|输入邀请码')) {
        return & $mk 'page' 'room' '' '房间' '邀请码/开始游戏等'
    }
    if ($all -match '研究所|历练大厅|食堂|防线|排行榜|酒馆') {
        return & $mk 'page' 'base' '' '基地' '研究所/历练大厅等'
    }
    if ($all -match '深渊挑战|深渊同行|寰球救援|寰球远征') {
        return & $mk 'page' 'hall' '' '历练大厅' '深渊挑战/寰球救援等'
    }
    if ($all -match '开始游戏|巡逻车|副本邀请') {
        return & $mk 'page' 'home' '' '主页' '开始游戏/巡逻车'
    }
    return & $mk 'unknown' 'unknown' '' '未知' ''
}

function New-V2StateResult {
    param([string]$Code, [string]$Label, [string]$Dialog = '', [string]$Source = 'pixels', [string]$Evidence = '', [bool]$OverlaySuspected = $false, [string]$RoomOccupancy = '')
    return [pscustomobject]@{
        code = $Code; label = $Label; dialog = $Dialog
        source = $Source; evidence = $Evidence
        overlaySuspected = $OverlaySuspected
        roomOccupancy = $RoomOccupancy
        detectedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
}

function Get-V2RoomOccupancy {
    param([long]$Hwnd)
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try { return (Get-V2RoomOccupancyFromBitmap -Bitmap $grab.Bitmap -Hwnd $Hwnd) }
    finally { $grab.Bitmap.Dispose() }
}

function Get-V2RoomOccupancyFromBitmap {
    param($Bitmap, [long]$Hwnd = 0)
    $cfg = Get-V2StateConfig
    $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $Bitmap -Hwnd $Hwnd -Tag 'roominvite' -Region $cfg.roomInviteRegion)
    $all = (@($boxes) | ForEach-Object { [string]$_.Norm }) -join '|'
    $occ = 'unknown'
    if ($all -match '踢出') { $occ = 'multi' }
    elseif ($all -match '离开') { $occ = 'multi' }
    elseif ($all -match '邀请') { $occ = 'single' }
    return [pscustomobject]@{ Occupancy = $occ; Evidence = $all }
}

function Get-V2PageState {
    param([long]$Hwnd, [switch]$AllowOcr, [switch]$IncludeRoomOccupancy)
    $win = Get-V2Window $Hwnd
    $grab = Invoke-V2Grab $win
    try {
        return (Get-V2PageStateFromBitmap -Bitmap $grab.Bitmap -Hwnd $Hwnd -AllowOcr:$AllowOcr -IncludeRoomOccupancy:$IncludeRoomOccupancy)
    } finally {
        $grab.Bitmap.Dispose()
    }
}

function Get-V2PageStateFromBitmap {
    param($Bitmap, [long]$Hwnd = 0, [switch]$AllowOcr, [switch]$IncludeRoomOccupancy)
    $cfg = Get-V2StateConfig
    $bmp = $Bitmap
        # 1) 固定对话框像素模板（例如房间内的上局队友邀请——它不压暗整页）
        $dh = Find-V2DialogTemplateHint -Bitmap $bmp
        if ($null -ne $dh) {
            return (New-V2StateResult -Code 'dialog' -Label $dh.Label -Dialog $dh.Dialog -Source 'pixels' -Evidence ('模板 sad={0:F2} ncc={1:F2}' -f $dh.Sad, $dh.Ncc))
        }
        # 2) 页面像素模板
        $hints = Get-V2PixelPageHints -Bitmap $bmp
        if ($hints.Solid.Count -gt 0) {
            $p = $hints.Solid[0]
            $occ = ''
            if ($p.Code -eq 'room' -and $IncludeRoomOccupancy -and $AllowOcr) {
                try { $occ = (Get-V2RoomOccupancyFromBitmap -Bitmap $bmp -Hwnd $Hwnd).Occupancy } catch { $occ = '' }
            }
            return (New-V2StateResult -Code $p.Code -Label $p.Label -Source 'pixels' -Evidence ('模板 {0}/{1} 命中' -f $p.SadHits, @($p.Metrics).Count) -RoomOccupancy $occ)
        }
        # 3) 页面被遮挡或未知：必要时小区域 OCR
        $ocrClass = $null
        if ($AllowOcr) {
            try {
                $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $bmp -Hwnd $Hwnd -Tag 'page' -Region $cfg.ocrRegion)
                $ocrClass = Get-V2OcrTextClassification -Boxes $boxes
            } catch {
                Write-V2Log ("状态检测 OCR 失败（hwnd={0}）: {1}" -f $Hwnd, $_.Exception.Message) 'WARN'
                $ocrClass = $null
            }
        }
        if ($null -ne $ocrClass -and $ocrClass.Kind -eq 'dialog') {
            return (New-V2StateResult -Code 'dialog' -Label $ocrClass.Label -Dialog $ocrClass.Dialog -Source 'ocr' -Evidence $ocrClass.Evidence -OverlaySuspected ($hints.Underlay.Count -gt 0))
        }
        if ($null -ne $ocrClass -and $ocrClass.Kind -eq 'page') {
            $occ = ''
            if ($ocrClass.Code -eq 'room' -and $IncludeRoomOccupancy) {
                try { $occ = (Get-V2RoomOccupancyFromBitmap -Bitmap $bmp -Hwnd $Hwnd).Occupancy } catch { $occ = '' }
            }
            return (New-V2StateResult -Code $ocrClass.Code -Label $ocrClass.Label -Source 'ocr' -Evidence $ocrClass.Evidence -OverlaySuspected ($hints.Underlay.Count -gt 0) -RoomOccupancy $occ)
        }
        if ($hints.Underlay.Count -gt 0) {
            return (New-V2StateResult -Code 'dialog' -Label '对话框/遮挡（未识别）' -Dialog 'overlay' -Source 'pixels+ocr' -Evidence ('页面被遮挡: ' + $hints.Underlay[0].Code) -OverlaySuspected $true)
        }
        return (New-V2StateResult -Code 'unknown' -Label ([string]$cfg.labels.unknown) -Source 'pixels+ocr' -Evidence '没有匹配的页面/对话框')
}

function Test-V2StateIsHardStop {
    param($State)
    if ($null -eq $State) { return $false }
    return ($State.code -eq 'dialog' -and ($State.dialog -eq 'kicked' -or $State.dialog -eq 'network'))
}
