# ============================================================
# v2 / template-maint.ps1
# 模板自助维护：扫描 config 中所有模板引用 → 在当前窗口画面上诊断匹配 →
# 用户框选新图标重新截取 → 自动备份并更新 PNG 与配置里的 cx/cy/fx/fy。
# 依赖 core.ps1（无锁读图、原子写）。
# 设计原则：
#   - 不改业务流程，只改模板 PNG 和引用它的中心坐标/比例锚点；
#   - 每次保存/恢复前先备份；旧图片没被删，旧配置也没有被重写；
#   - 模板缓存带文件签名（mtime+size），其他后台进程会自动读到新模板，不必重启 UI。
# ============================================================
$script:V2TplCatalogCache = $null
$script:V2TplMaintBitmapCache = @{}

# 每个配置里模板对象的结构不同，这里用统一的“引用描述”来定位。
function Get-V2TemplateRelativePath {
    param([string]$File)
    $s = ([string]$File).Trim() -replace '/', '\'
    while ($s.StartsWith('.\')) { $s = $s.Substring(2) }
    if ($s -match '^(?i)templates\\') { $s = $s.Substring(10) }
    return $s
}

function Get-V2TemplateLabels {
    $map = @{}
    $p = Join-Path $script:V2ConfigDir 'template-labels.json'
    if (Test-Path -LiteralPath $p) {
        try {
            $data = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
            if ($null -ne $data -and $null -ne $data.PSObject.Properties['labels']) {
                foreach ($prop in $data.labels.PSObject.Properties) {
                    $key = ([string]$prop.Name).ToLowerInvariant()
                    $map[$key] = [pscustomobject]@{
                        Label = [string]$prop.Value.label
                        Hint = [string]$prop.Value.hint
                    }
                }
            }
        } catch { }
    }
    return $map
}

function Get-V2PropValue {
    param($Obj, [string]$Name, $Default = $null)
    if ($null -eq $Obj) { return $Default }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -eq $p) { return $Default }
    return $p.Value
}

function New-V2TemplateRef {
    param(
        [string]$Config, [string]$Kind, [string]$Name = '', [string]$Page = '',
        [int]$Index = -1, $Node, [string]$Use = ''
    )
    $cx = Get-V2PropValue $Node 'cx' $null
    $cy = Get-V2PropValue $Node 'cy' $null
    $radius = Get-V2PropValue $Node 'radius' $null
    $sadMax = Get-V2PropValue $Node 'sadMax' $null
    $nccMin = Get-V2PropValue $Node 'nccMin' $null
    $role = [string](Get-V2PropValue $Node 'role' '')
    return [pscustomobject]@{
        Config = $Config; Kind = $Kind; Name = $Name; Page = $Page; Index = $Index
        Cx = $(if ($null -ne $cx) { [double]$cx } else { $null })
        Cy = $(if ($null -ne $cy) { [double]$cy } else { $null })
        Radius = $(if ($null -ne $radius) { [double]$radius } else { 12.0 })
        SadMax = $(if ($null -ne $sadMax) { [double]$sadMax } else { $null })
        NccMin = $(if ($null -ne $nccMin) { [double]$nccMin } else { $null })
        Role = $role
        Use = $Use
        File = [string](Get-V2PropValue $Node 'file' '')
    }
}

function Get-V2TemplateCatalog {
    if ($null -ne $script:V2TplCatalogCache) { return $script:V2TplCatalogCache }
    $refsByFile = @{}
    $add = {
        param([string]$RelFile, $Ref)
        if (-not $RelFile) { return }
        if (-not $refsByFile.ContainsKey($RelFile)) { $refsByFile[$RelFile] = New-Object System.Collections.ArrayList }
        [void]$refsByFile[$RelFile].Add($Ref)
    }
    $loadCfg = {
        param([string]$Name)
        $p = Join-Path $script:V2ConfigDir $Name
        if (-not (Test-Path -LiteralPath $p)) { return $null }
        try { return (Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json) } catch { return $null }
    }
    $initCfg = & $loadCfg 'init.json'
    if ($null -ne $initCfg -and $null -ne $initCfg.templates) {
        foreach ($p in $initCfg.templates.PSObject.Properties) {
            $node = $p.Value
            $ref = New-V2TemplateRef -Config 'init.json' -Kind 'init' -Name ([string]$p.Name) -Node $node -Use ("初始化/加载：{0}" -f [string]$p.Name)
            $ref.File = [string]$node.file
            & $add (Get-V2TemplateRelativePath $node.file) $ref
        }
    }
    $stateCfg = & $loadCfg 'state.json'
    if ($null -ne $stateCfg) {
        foreach ($code in @($stateCfg.pageOrder)) {
            $page = $stateCfg.pages.$code
            if ($null -eq $page) { continue }
            $i = 0
            foreach ($node in @($page.templates)) {
                $ref = New-V2TemplateRef -Config 'state.json' -Kind 'state.page' -Name ([string]$code) -Page ([string]$code) -Index $i -Node $node -Use ("页面识别：{0}" -f [string]$page.label)
                $ref.File = [string]$node.file
                & $add (Get-V2TemplateRelativePath $node.file) $ref
                $i++
            }
        }
        $i = 0
        foreach ($node in @($stateCfg.dialogTemplates)) {
            $ref = New-V2TemplateRef -Config 'state.json' -Kind 'state.dialog' -Name ([string]$node.dialog) -Index $i -Node $node -Use ("弹窗识别：{0}" -f [string]$node.label)
            $ref.File = [string]$node.file
            & $add (Get-V2TemplateRelativePath $node.file) $ref
            $i++
        }
    }
    $roomCfg = & $loadCfg 'room.json'
    if ($null -ne $roomCfg -and $null -ne $roomCfg.hallIcons) {
        $i = 0
        foreach ($node in @($roomCfg.hallIcons)) {
            $ref = New-V2TemplateRef -Config 'room.json' -Kind 'room.hallIcons' -Name ([string]$node.name) -Index $i -Node $node -Use '房主建房：大厅寰球救援图标'
            $ref.File = [string]$node.file
            & $add (Get-V2TemplateRelativePath $node.file) $ref
            $i++
        }
    }
    $ccCfg = & $loadCfg 'copycode.json'
    if ($null -ne $ccCfg -and $null -ne $ccCfg.copyIcon) {
        $node = $ccCfg.copyIcon
        $ref = New-V2TemplateRef -Config 'copycode.json' -Kind 'copycode.copyIcon' -Name 'inviteCopyIcon' -Node $node -Use '复制邀请码：房间页复制图标'
        $ref.File = [string]$node.file
        & $add (Get-V2TemplateRelativePath $node.file) $ref
    }
    $joinCfg = & $loadCfg 'joinroom.json'
    if ($null -ne $joinCfg -and $null -ne $joinCfg.templates) {
        foreach ($p in $joinCfg.templates.PSObject.Properties) {
            $node = $p.Value
            $ref = New-V2TemplateRef -Config 'joinroom.json' -Kind 'joinroom.template' -Name ([string]$p.Name) -Node $node -Use ("从机进房：{0}" -f [string]$p.Name)
            $ref.File = [string]$node.file
            & $add (Get-V2TemplateRelativePath $node.file) $ref
        }
    }
    $battleCfg = & $loadCfg 'battle.json'
    if ($null -ne $battleCfg -and $null -ne $battleCfg.startGame) {
        $node = $battleCfg.startGame
        $ref = New-V2TemplateRef -Config 'battle.json' -Kind 'battle.startGame' -Name 'startGame' -Node $node -Use '开战：房间页「开始游戏」按钮'
        $ref.File = [string]$node.file
        & $add (Get-V2TemplateRelativePath $node.file) $ref
    }
    $teamCfg = & $loadCfg 'team.json'
    if ($null -ne $teamCfg -and $null -ne $teamCfg.buttons) {
        foreach ($p in $teamCfg.buttons.PSObject.Properties) {
            $node = $p.Value
            $roleName = if ([string]$p.Name -eq 'host') { '房主' } elseif ([string]$p.Name -eq 'guest') { '从机' } else { [string]$p.Name }
            $ref = New-V2TemplateRef -Config 'team.json' -Kind 'team.button' -Name ([string]$p.Name) -Node $node -Use ("上局队友确认：{0}黄色确认按钮" -f $roleName)
            $ref.File = [string]$node.file
            & $add (Get-V2TemplateRelativePath $node.file) $ref
        }
    }

    # 把模板文件夹里存在但配置未引用的 PNG 也列出来，便于检查。
    $tplDir = Join-Path $script:V2ConfigDir 'templates'
    if (Test-Path -LiteralPath $tplDir) {
        $prefix = [IO.Path]::GetFullPath($tplDir).TrimEnd('\') + '\'
        foreach ($f in @(Get-ChildItem -LiteralPath $tplDir -Recurse -File -Filter '*.png' -ErrorAction SilentlyContinue)) {
            $rel = $f.FullName.Substring($prefix.Length)
            if (-not $refsByFile.ContainsKey($rel)) {
                $refsByFile[$rel] = New-Object System.Collections.ArrayList
            }
        }
    }

    $labels = Get-V2TemplateLabels
    $entries = @()
    foreach ($rel in @($refsByFile.Keys)) {
        $refs = @($refsByFile[$rel])
        $lbl = $null
        $key = $rel.ToLowerInvariant()
        if ($labels.ContainsKey($key)) { $lbl = $labels[$key] }
        $label = $rel
        $hint = ''
        if ($null -ne $lbl) { $label = $lbl.Label; $hint = $lbl.Hint }
        if (-not $label) { $label = [IO.Path]::GetFileNameWithoutExtension($rel) }
        if (-not $hint -and $refs.Count -gt 0) { $hint = [string]$refs[0].Use }
        $full = Join-Path (Join-Path $script:V2ConfigDir 'templates') $rel
        $entries += [pscustomobject]@{
            File = $rel
            Label = $label
            Hint = $hint
            Exists = (Test-Path -LiteralPath $full)
            RefCount = $refs.Count
            Refs = $refs
        }
    }
    $entries = @($entries | Sort-Object Label, File)
    $script:V2TplCatalogCache = $entries
    return $entries
}

function Clear-V2TemplateMaintCaches {
    $script:V2TplCatalogCache = $null
    $script:V2TplMaintBitmapCache = @{}
    # 配置可能刚被更新；让本进程随后重新读取。
    if (Get-Variable -Name V2InitConfig -Scope Script -ErrorAction SilentlyContinue) { $script:V2InitConfig = $null }
    if (Get-Variable -Name V2StateCfg -Scope Script -ErrorAction SilentlyContinue) { $script:V2StateCfg = $null }
}

function Get-V2CatalogTemplateBitmap {
    param([string]$RelFile, [double]$Scale = 1.0)
    $tplDir = Join-Path $script:V2ConfigDir 'templates'
    $file = Join-Path $tplDir $RelFile
    if (-not (Test-Path -LiteralPath $file)) { throw "找不到模板图: $file" }
    $sig = Get-V2FileSignature -Path $file
    $key = ('{0}|{1:F3}' -f $RelFile, $Scale)
    if ($script:V2TplMaintBitmapCache.ContainsKey($key)) {
        $c = $script:V2TplMaintBitmapCache[$key]
        if ($c.Sig -eq $sig) { return $c.Bitmap }
        try { $c.Bitmap.Dispose() } catch { }
        [void]$script:V2TplMaintBitmapCache.Remove($key)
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
    $script:V2TplMaintBitmapCache[$key] = [pscustomobject]@{ Sig = $sig; Bitmap = $bmp }
    return $bmp
}

function Get-V2TemplateDiagnostic {
    # 在当前截图上按每个配置引用各自的位置/阈值跑一次匹配；用于告诉用户“哪个模板认不出来了”。
    param($Entry, $Bitmap, [double]$ScaleX, [double]$ScaleY)
    $results = @()
    $passed = 0
    $bestSad = 1.0
    $bestNcc = -1.0
    $initCfg = Get-V2InitConfig
    $loadedNccMin = [double](Get-V2PropValue $initCfg.pixels 'loadedNccMin' 0.72)
    $tplScale = [Math]::Min($ScaleX, $ScaleY)
    $tpl = Get-V2CatalogTemplateBitmap -RelFile ([string]$Entry.File) -Scale $tplScale
    foreach ($ref in @($Entry.Refs)) {
        if ($null -eq $ref.Cx -or $null -eq $ref.Cy) { continue }
        $cx = [int][Math]::Round([double]$ref.Cx * $ScaleX)
        $cy = [int][Math]::Round([double]$ref.Cy * $ScaleY)
        $rad = [int][Math]::Round([double]$ref.Radius * [Math]::Min($ScaleX, $ScaleY))
        if ($rad -lt 4) { $rad = 4 }
        $arr = [V2Pix]::FindBest($Bitmap, $tpl, $cx, $cy, $rad)
        $sad = [double]$arr[0]
        $ncc = [double]$arr[4]
        $sadOk = if ($null -ne $ref.SadMax) { $sad -le [double]$ref.SadMax } else { $true }
        $nccOk = if ($null -ne $ref.NccMin) { $ncc -ge [double]$ref.NccMin } else { $true }
        $pass = $sadOk -and $nccOk
        # init 的 nav/top 图标加载检测实际按 NCC 判定，这里也接受 NCC 达到加载阈值的情况。
        if ($ref.Kind -eq 'init' -and ($ref.Role -eq 'nav' -or $ref.Role -eq 'top')) {
            $pass = ($ncc -ge $loadedNccMin) -or ($sad -le [double]$ref.SadMax)
        }
        if ($pass) { $passed++ }
        if ($sad -lt $bestSad) { $bestSad = $sad }
        if ($ncc -gt $bestNcc) { $bestNcc = $ncc }
        $results += [pscustomobject]@{
            Config = $ref.Config; Kind = $ref.Kind; Use = $ref.Use
            Cx = $ref.Cx; Cy = $ref.Cy; Radius = $ref.Radius
            Sad = $sad; Ncc = $ncc; Pass = $pass
            SadMax = $ref.SadMax; NccMin = $ref.NccMin
        }
    }
    return [pscustomobject]@{
        Passed = $passed; Total = $results.Count; Ok = ($passed -gt 0)
        BestSad = $bestSad; BestNcc = $bestNcc; Results = $results
    }
}

function Get-V2ConfigRefNode {
    param($Config, $Ref)
    switch ([string]$Ref.Kind) {
        'init' { $p = $Config.templates.PSObject.Properties[[string]$Ref.Name]; if ($null -ne $p) { return $p.Value } }
        'state.page' {
            $page = $Config.pages.PSObject.Properties[[string]$Ref.Page]; if ($null -eq $page) { return $null }
            $arr = @($page.Value.templates); if ([int]$Ref.Index -ge 0 -and [int]$Ref.Index -lt $arr.Count) { return $arr[[int]$Ref.Index] }
        }
        'state.dialog' { $arr = @($Config.dialogTemplates); if ([int]$Ref.Index -ge 0 -and [int]$Ref.Index -lt $arr.Count) { return $arr[[int]$Ref.Index] } }
        'room.hallIcons' { $arr = @($Config.hallIcons); if ([int]$Ref.Index -ge 0 -and [int]$Ref.Index -lt $arr.Count) { return $arr[[int]$Ref.Index] } }
        'copycode.copyIcon' { return $Config.copyIcon }
        'joinroom.template' { $p = $Config.templates.PSObject.Properties[[string]$Ref.Name]; if ($null -ne $p) { return $p.Value } }
        'battle.startGame' { return $Config.startGame }
        'team.button' { $p = $Config.buttons.PSObject.Properties[[string]$Ref.Name]; if ($null -ne $p) { return $p.Value } }
    }
    return $null
}

function Set-V2ConfigRefCenter {
    param([string]$ConfigName, $Ref, [double]$Cx, [double]$Cy)
    $cfgPath = Join-Path $script:V2ConfigDir $ConfigName
    if (-not (Test-Path -LiteralPath $cfgPath)) { throw "找不到配置: $cfgPath" }
    $cfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $cfgPath | ConvertFrom-Json
    $node = Get-V2ConfigRefNode -Config $cfg -Ref $Ref
    if ($null -eq $node) { throw ("找不到模板配置项: {0} / {1}" -f $ConfigName, $Ref.Kind) }
    $node | Add-Member -NotePropertyName cx -NotePropertyValue ([int][Math]::Round($Cx)) -Force
    $node | Add-Member -NotePropertyName cy -NotePropertyValue ([int][Math]::Round($Cy)) -Force
    if ($null -ne $node.PSObject.Properties['fx'] -or $null -ne $node.PSObject.Properties['fy']) {
        $rc = Get-V2ReferenceCanvas
        if ($null -ne $node.PSObject.Properties['fx']) {
            $node | Add-Member -NotePropertyName fx -NotePropertyValue ([Math]::Round((($Cx - $rc.Left) / $rc.Width), 6)) -Force
        }
        if ($null -ne $node.PSObject.Properties['fy']) {
            $node | Add-Member -NotePropertyName fy -NotePropertyValue ([Math]::Round((($Cy - $rc.Top) / $rc.Height), 6)) -Force
        }
    }
    Write-V2JsonAtomic -Path $cfgPath -Data $cfg
    return [pscustomobject]@{ cx = [int][Math]::Round($Cx); cy = [int][Math]::Round($Cy) }
}

function Save-V2TemplateReplacement {
    # 保存新模板 PNG 并更新所有引用它的配置；保存前备份旧 PNG 与旧中心坐标。
    param($Entry, [byte[]]$PngBytes, [int]$Cx, [int]$Cy)
    if ($null -eq $Entry -or -not $Entry.File) { throw '没有选择模板。' }
    if ($null -eq $PngBytes -or $PngBytes.Length -lt 10) { throw '新模板图片为空。' }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    $backupRoot = Join-Path $script:V2ConfigDir 'template-backups'
    $backupDir = Join-Path $backupRoot $stamp
    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
    $tplDir = Join-Path $script:V2ConfigDir 'templates'
    $tplPath = Join-Path $tplDir ([string]$Entry.File)
    $pngExisted = Test-Path -LiteralPath $tplPath
    $pngBackupRel = ''
    if ($pngExisted) {
        $pngBackupRel = Join-Path 'template' ([string]$Entry.File)
        $pngBackupAbs = Join-Path $backupDir $pngBackupRel
        $bdir = Split-Path -Parent $pngBackupAbs
        if (-not (Test-Path -LiteralPath $bdir)) { New-Item -ItemType Directory -Force -Path $bdir | Out-Null }
        [IO.File]::WriteAllBytes($pngBackupAbs, [IO.File]::ReadAllBytes($tplPath))
    }
    # 备份本次会改的配置文件（调试/手工恢复用；程序恢复按 manifest 里的旧坐标恢复）
    $cfgBackupDir = Join-Path $backupDir 'config'
    New-Item -ItemType Directory -Force -Path $cfgBackupDir | Out-Null
    $doneCfg = @{}
    $manifestRefs = @()
    foreach ($ref in @($Entry.Refs)) {
        $cfgName = [string]$ref.Config
        if (-not $doneCfg.ContainsKey($cfgName)) {
            $cp = Join-Path $script:V2ConfigDir $cfgName
            if (Test-Path -LiteralPath $cp) { Copy-Item -LiteralPath $cp -Destination (Join-Path $cfgBackupDir $cfgName) -Force }
            $doneCfg[$cfgName] = $true
        }
        $oldFx = $null; $oldFy = $null
        try {
            $cfgObj = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $script:V2ConfigDir $cfgName) | ConvertFrom-Json
            $node = Get-V2ConfigRefNode -Config $cfgObj -Ref $ref
            if ($null -ne $node) {
                $v = Get-V2PropValue $node 'fx' $null; if ($null -ne $v) { $oldFx = [double]$v }
                $v = Get-V2PropValue $node 'fy' $null; if ($null -ne $v) { $oldFy = [double]$v }
            }
        } catch { }
        $manifestRefs += [pscustomobject]@{
            Config = $cfgName; Kind = [string]$ref.Kind; Name = [string]$ref.Name; Page = [string]$ref.Page; Index = [int]$ref.Index
            OldCx = $ref.Cx; OldCy = $ref.Cy; OldFx = $oldFx; OldFy = $oldFy
        }
    }
    Write-V2BytesAtomic -Path $tplPath -Bytes $PngBytes
    foreach ($ref in @($Entry.Refs)) {
        [void](Set-V2ConfigRefCenter -ConfigName ([string]$ref.Config) -Ref $ref -Cx $Cx -Cy $Cy)
    }
    $manifest = [pscustomobject]@{
        template = [string]$Entry.File
        time = $stamp
        pngBackup = $pngBackupRel
        pngExisted = $pngExisted
        updatedCx = [int]$Cx
        updatedCy = [int]$Cy
        refs = $manifestRefs
    }
    Write-V2JsonAtomic -Path (Join-Path $backupDir 'manifest.json') -Data $manifest
    Clear-V2TemplateMaintCaches
    return [pscustomobject]@{
        Template = [string]$Entry.File
        Cx = [int]$Cx; Cy = [int]$Cy
        BackupDir = $backupDir
        UpdatedRefs = $manifestRefs.Count
    }
}

function Restore-V2TemplateBackup {
    param($Entry)
    if ($null -eq $Entry -or -not $Entry.File) { throw '没有选择模板。' }
    $backupRoot = Join-Path $script:V2ConfigDir 'template-backups'
    if (-not (Test-Path -LiteralPath $backupRoot)) { throw '还没有模板备份。' }
    $dirs = @(Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    $chosen = $null; $manifest = $null
    foreach ($d in $dirs) {
        $mp = Join-Path $d.FullName 'manifest.json'
        if (-not (Test-Path -LiteralPath $mp)) { continue }
        try {
            $m = Get-Content -Raw -Encoding UTF8 -LiteralPath $mp | ConvertFrom-Json
            if ($null -ne $m -and [string]$m.template -eq [string]$Entry.File) { $chosen = $d.FullName; $manifest = $m; break }
        } catch { }
    }
    if ($null -eq $chosen -or $null -eq $manifest) { throw ("没有找到该模板的备份: {0}" -f $Entry.File) }
    $tplDir = Join-Path $script:V2ConfigDir 'templates'
    $tplPath = Join-Path $tplDir ([string]$Entry.File)
    if ([bool]$manifest.pngExisted -and $manifest.pngBackup) {
        $src = Join-Path $chosen ([string]$manifest.pngBackup)
        if (-not (Test-Path -LiteralPath $src)) { throw ("备份文件缺失: {0}" -f $src) }
        Write-V2BytesAtomic -Path $tplPath -Bytes ([IO.File]::ReadAllBytes($src))
    }
    $restored = 0
    foreach ($r in @($manifest.refs)) {
        $ref = [pscustomobject]@{ Config = $r.Config; Kind = $r.Kind; Name = $r.Name; Page = $r.Page; Index = $r.Index }
        if ($null -eq $r.OldCx -or $null -eq $r.OldCy) { continue }
        $cfgPath = Join-Path $script:V2ConfigDir ([string]$r.Config)
        if (-not (Test-Path -LiteralPath $cfgPath)) { continue }
        $cfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $cfgPath | ConvertFrom-Json
        $node = Get-V2ConfigRefNode -Config $cfg -Ref $ref
        if ($null -eq $node) { continue }
        $node | Add-Member -NotePropertyName cx -NotePropertyValue ([int]$r.OldCx) -Force
        $node | Add-Member -NotePropertyName cy -NotePropertyValue ([int]$r.OldCy) -Force
        if ($null -ne $node.PSObject.Properties['fx'] -and $null -ne $r.OldFx) { $node | Add-Member -NotePropertyName fx -NotePropertyValue ([double]$r.OldFx) -Force }
        if ($null -ne $node.PSObject.Properties['fy'] -and $null -ne $r.OldFy) { $node | Add-Member -NotePropertyName fy -NotePropertyValue ([double]$r.OldFy) -Force }
        Write-V2JsonAtomic -Path $cfgPath -Data $cfg
        $restored++
    }
    Clear-V2TemplateMaintCaches
    return [pscustomobject]@{ Template = [string]$Entry.File; BackupDir = $chosen; RestoredRefs = $restored; Time = [string]$manifest.time }
}
