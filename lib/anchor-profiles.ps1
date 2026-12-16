#requires -Version 5.1
# 锚点配置档案：按屏幕布局缩放自动切换 2K 默认 / 1920x1080 手动校准，也支持手动指定。
# 档案目录：config\anchor-profiles\<id>\profile.json + 7 个模板相关 config + templates\
# 依赖 core.ps1（Get-V2LayoutModel/Write-V2JsonAtomic 等）。

$script:V2AnchorProfileConfigFiles = @('init.json', 'state.json', 'room.json', 'copycode.json', 'joinroom.json', 'battle.json', 'team.json')

function Get-V2AnchorProfilesDir {
    param([string]$ConfigDir = $script:V2ConfigDir)
    return (Join-Path $ConfigDir 'anchor-profiles')
}

function Get-V2AnchorProfileList {
    param([string]$ConfigDir = $script:V2ConfigDir)
    $dir = Get-V2AnchorProfilesDir -ConfigDir $ConfigDir
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    $out = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $mf = Join-Path $d.FullName 'profile.json'
        if (-not (Test-Path -LiteralPath $mf)) { continue }
        try {
            $j = Get-Content -Raw -Encoding UTF8 -LiteralPath $mf | ConvertFrom-Json
            $id = [string]$j.id
            if (-not $id) { continue }
            $ls = 0.0
            try { if ($null -ne $j.layoutScale) { $ls = [double]$j.layoutScale } } catch { $ls = 0.0 }
            $name = [string]$j.name
            if (-not $name) { $name = $id }
            $out += [pscustomobject]@{
                Id = $id; Name = $name; LayoutScale = $ls; Dir = $d.FullName
                Notes = [string]$j.notes
            }
        } catch { }
    }
    return @($out)
}

function Get-V2AnchorProfileById {
    param([string]$Id, [string]$ConfigDir = $script:V2ConfigDir)
    return (@(Get-V2AnchorProfileList -ConfigDir $ConfigDir | Where-Object { $_.Id -eq $Id })[0])
}

function Get-V2AnchorProfileSelection {
    param([string]$ConfigDir = $script:V2ConfigDir)
    $p = Join-Path (Get-V2AnchorProfilesDir -ConfigDir $ConfigDir) 'selection.json'
    $mode = 'auto'; $manual = ''
    if (Test-Path -LiteralPath $p) {
        try {
            $j = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
            if ($null -ne $j.PSObject.Properties['mode']) { $mode = ([string]$j.mode).ToLowerInvariant() }
            if ($null -ne $j.PSObject.Properties['manualProfile']) { $manual = [string]$j.manualProfile }
        } catch { }
    }
    if ($mode -notin @('auto', 'manual')) { $mode = 'auto' }
    if ($mode -eq 'manual' -and -not $manual) { $mode = 'auto' }
    return [pscustomobject]@{ Mode = $mode; ManualProfile = $manual; Path = $p }
}

function Set-V2AnchorProfileSelection {
    param(
        [ValidateSet('auto', 'manual')][string]$Mode = 'auto',
        [string]$ManualProfile = '',
        [string]$ConfigDir = $script:V2ConfigDir
    )
    $dir = Get-V2AnchorProfilesDir -ConfigDir $ConfigDir
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    if ($Mode -eq 'manual') {
        $prof = Get-V2AnchorProfileById -Id $ManualProfile -ConfigDir $ConfigDir
        if ($null -eq $prof) { throw ("找不到锚点档案: " + $ManualProfile) }
    } else {
        $ManualProfile = ''
    }
    Write-V2JsonAtomic -Path (Join-Path $dir 'selection.json') -Data ([pscustomobject]@{
        mode = $Mode; manualProfile = $ManualProfile
        updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    })
}

function Get-V2ActiveAnchorProfile {
    param([string]$ConfigDir = $script:V2ConfigDir)
    $p = Join-Path (Get-V2AnchorProfilesDir -ConfigDir $ConfigDir) 'active.json'
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try {
        $j = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        if (-not [string]$j.id) { return $null }
        return [pscustomobject]@{
            Id = [string]$j.id; AppliedAt = [string]$j.appliedAt
            LayoutScale = $(if ($null -ne $j.layoutScale) { [double]$j.layoutScale } else { 0.0 })
        }
    } catch { return $null }
}

function Set-V2ActiveAnchorProfile {
    param([string]$Id, [double]$LayoutScale = 0.0, [string]$ConfigDir = $script:V2ConfigDir)
    $dir = Get-V2AnchorProfilesDir -ConfigDir $ConfigDir
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    Write-V2JsonAtomic -Path (Join-Path $dir 'active.json') -Data ([pscustomobject]@{
        id = $Id; layoutScale = $LayoutScale
        appliedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    })
}

function Get-V2AnchorLayoutScaleForWorkingArea {
    param($WorkingArea)
    if ($null -eq $WorkingArea) { throw '缺少 WorkingArea。' }
    $l = Get-V2LayoutModel -WorkingArea $WorkingArea
    return [double][Math]::Min($l.TargetW / [double]$l.RefW, $l.TargetH / [double]$l.RefH)
}

function Get-V2AnchorCurrentLayoutScale {
    param($WorkingArea = $null)
    if ($null -eq $WorkingArea) {
        Add-Type -AssemblyName System.Windows.Forms
        $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $WorkingArea = [pscustomobject]@{ X = [int]$wa.X; Y = [int]$wa.Y; Width = [int]$wa.Width; Height = [int]$wa.Height }
    }
    return (Get-V2AnchorLayoutScaleForWorkingArea -WorkingArea $WorkingArea)
}

function Get-V2AnchorSelectedProfile {
    param([string]$ConfigDir = $script:V2ConfigDir, $WorkingArea = $null, [double]$LayoutScale = -1.0)
    $profiles = @(Get-V2AnchorProfileList -ConfigDir $ConfigDir)
    if ($profiles.Count -eq 0) { return $null }
    $selection = Get-V2AnchorProfileSelection -ConfigDir $ConfigDir
    if ($selection.Mode -eq 'manual') {
        $manual = @($profiles | Where-Object { $_.Id -eq $selection.ManualProfile })[0]
        if ($null -ne $manual) {
            return [pscustomobject]@{ Profile = $manual; Mode = 'manual'; LayoutScale = [double]$manual.LayoutScale }
        }
    }
    $scale = $LayoutScale
    if ($scale -lt 0) { $scale = Get-V2AnchorCurrentLayoutScale -WorkingArea $WorkingArea }
    $best = @($profiles | Sort-Object @{ Expression = { [Math]::Abs([double]$_.LayoutScale - $scale) } }, @{ Expression = { $_.Id } })[0]
    return [pscustomobject]@{ Profile = $best; Mode = 'auto'; LayoutScale = $scale }
}

function Copy-V2AnchorProfileContent {
    param([string]$SourceRoot, [string]$TargetRoot)
    if (-not (Test-Path -LiteralPath $SourceRoot)) { throw ("锚点档案内容不存在: " + $SourceRoot) }
    if (-not (Test-Path -LiteralPath $TargetRoot)) { New-Item -ItemType Directory -Force -Path $TargetRoot | Out-Null }
    foreach ($name in $script:V2AnchorProfileConfigFiles) {
        $sp = Join-Path $SourceRoot $name
        if (-not (Test-Path -LiteralPath $sp)) { throw ("锚点档案缺少配置文件: " + $name) }
        Copy-Item -LiteralPath $sp -Destination (Join-Path $TargetRoot $name) -Force
    }
    $st = Join-Path $SourceRoot 'templates'
    if (-not (Test-Path -LiteralPath $st)) { throw "锚点档案缺少 templates 目录。" }
    $tt = Join-Path $TargetRoot 'templates'
    if (-not (Test-Path -LiteralPath $tt)) { New-Item -ItemType Directory -Force -Path $tt | Out-Null }
    foreach ($d in @(Get-ChildItem -LiteralPath $st -Directory -Recurse -Force -ErrorAction SilentlyContinue)) {
        $rel = $d.FullName.Substring($st.Length).TrimStart('\')
        $targetDir = Join-Path $tt $rel
        if (-not (Test-Path -LiteralPath $targetDir)) { New-Item -ItemType Directory -Force -Path $targetDir | Out-Null }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $st -File -Recurse -Force -ErrorAction SilentlyContinue)) {
        $rel = $f.FullName.Substring($st.Length).TrimStart('\')
        $dest = Join-Path $tt $rel
        $dir = Split-Path -Parent $dest
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
    }
}

function Clear-V2AnchorConfigCaches {
    foreach ($n in @('V2InitConfig', 'V2StateCfg', 'V2RoomCfg', 'V2JoinCfg', 'V2TeamCfg', 'V2CopyCfg', 'V2BattleCfg')) {
        if (Get-Variable -Name $n -Scope Script -ErrorAction SilentlyContinue) {
            Set-Variable -Name $n -Scope Script -Value $null
        }
    }
    foreach ($n in @('V2TplCache', 'V2StateTplCache')) {
        if (Get-Variable -Name $n -Scope Script -ErrorAction SilentlyContinue) {
            $ht = Get-Variable -Name $n -Scope Script -ValueOnly
            if ($ht -is [hashtable]) { $ht.Clear() }
        }
    }
    if (Get-Command Clear-V2TemplateMaintCaches -ErrorAction SilentlyContinue) {
        try { Clear-V2TemplateMaintCaches } catch { }
    }
}

function Sync-V2AnchorProfile {
    # 自动/手动选择档案；切换前先把当前 config 的模板和 7 个相关配置快照回当前 active 档案。
    param([string]$ConfigDir = $script:V2ConfigDir, $WorkingArea = $null, [double]$LayoutScale = -1.0, [switch]$NoSnapshot)
    $profiles = @(Get-V2AnchorProfileList -ConfigDir $ConfigDir)
    $res = [pscustomobject]@{
        Changed = $false; Active = ''; Selected = ''; SelectedName = ''
        Mode = ''; LayoutScale = 0.0; Snapshot = ''; Reason = ''; Error = ''
    }
    if ($profiles.Count -eq 0) { $res.Reason = 'no_profiles'; return $res }
    try {
        $sel = Get-V2AnchorSelectedProfile -ConfigDir $ConfigDir -WorkingArea $WorkingArea -LayoutScale $LayoutScale
        if ($null -eq $sel) { $res.Reason = 'no_selection'; return $res }
        $selected = $sel.Profile
        $res.Selected = [string]$selected.Id
        $res.SelectedName = [string]$selected.Name
        $res.Mode = [string]$sel.Mode
        $res.LayoutScale = [double]$sel.LayoutScale
        $active = Get-V2ActiveAnchorProfile -ConfigDir $ConfigDir
        $activeId = ''
        if ($null -ne $active) { $activeId = [string]$active.Id }
        if ($activeId -and -not $NoSnapshot) {
            $activeProfile = @($profiles | Where-Object { $_.Id -eq $activeId })[0]
            if ($null -ne $activeProfile) {
                Copy-V2AnchorProfileContent -SourceRoot $ConfigDir -TargetRoot $activeProfile.Dir
                $res.Snapshot = $activeId
            }
        }
        if (-not $activeId -or $activeId -ne [string]$selected.Id) {
            Copy-V2AnchorProfileContent -SourceRoot $selected.Dir -TargetRoot $ConfigDir
            Clear-V2AnchorConfigCaches
            Set-V2ActiveAnchorProfile -Id ([string]$selected.Id) -LayoutScale ([double]$selected.LayoutScale) -ConfigDir $ConfigDir
            $res.Active = [string]$selected.Id
            $res.Changed = $true
        } else {
            $res.Active = $activeId
        }
    } catch {
        $res.Error = [string]$_.Exception.Message
    }
    return $res
}
