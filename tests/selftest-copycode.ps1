#requires -Version 5.1
# 复制邀请码离线自测：图标模板、邀请码 OCR 区域、规范化/校验；不点击、不改剪贴板。
# 运行: powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\selftest-copycode.ps1 -WithOcr -WithClipboard
param([switch]$WithOcr, [switch]$WithClipboard)
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\copycode.ps1')
$root = Split-Path -Parent $v2
$script:pass = 0; $script:fail = 0
function Assert-CopyCode {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

Write-Host ''
Write-Host '=== 复制图标模板（34x41，房间页邀请码右侧） ===' -ForegroundColor Cyan
$roomCases = @(
    @{ f = 'testbed\out\_last_04_host_room.png'; expect = $true; label = 'Chrome 房间' },
    @{ f = 'testbed\out\now2_edge_host.png'; expect = $true; label = 'Edge 房间' },
    @{ f = 'testbed\out\_last_r1_guest_after_return.png'; expect = $true; label = 'Chrome 房间2' },
    @{ f = 'testbed\out\_last_09_guest_invite_dialog.png'; expect = $false; label = '输入邀请码弹窗' },
    @{ f = 'testbed\out\_last_02_host_base.png'; expect = $false; label = '基地页' },
    @{ f = 'testbed\out\start_20261214_212916\H_03_home.png'; expect = $false; label = '主页' },
    @{ f = 'testbed\out\_last_03_host_hall.png'; expect = $false; label = '历练大厅' }
)
foreach ($c in $roomCases) {
    $full = Join-Path $root $c.f
    if (-not (Test-Path -LiteralPath $full)) { Write-Host ("  [SKIP] 缺少截图: {0}" -f $c.f) -ForegroundColor Yellow; continue }
    $bmp = [System.Drawing.Bitmap]::FromFile($full)
    try {
        $m = Get-V2CopyIconMatch -Bitmap $bmp
        $found = ($null -ne $m)
        Assert-CopyCode ("{0}: 复制图标匹配={1}" -f $c.label, $c.expect) ($found -eq $c.expect) ("实际 found=$found sad=$($m.Sad) ncc=$($m.Ncc)")
        if ($found) {
            Assert-CopyCode ("{0}: 图标中心≈(676,794)，实际=({1},{2})" -f $c.label, $m.LocalX, $m.LocalY) ([Math]::Abs($m.LocalX - 676) -le 2 -and [Math]::Abs($m.LocalY - 794) -le 2)
        }
    } finally { $bmp.Dispose() }
}

$cfg = Get-V2CopyCodeConfig
Assert-CopyCode ("配置锚点 inviteCopyIcon=({0:F5},{1:F5})，模板 {2}" -f $cfg.copyIcon.fx, $cfg.copyIcon.fy, $cfg.copyIcon.file) ($cfg.copyIcon.anchorName -eq 'inviteCopyIcon' -and $cfg.copyIcon.file -like '*invite_copy_icon.png')

Write-Host ''
Write-Host '=== 邀请码规范化/校验 ===' -ForegroundColor Cyan
$normCases = @(
    @{ v = ' 9ct7befm '; e = '9CT7BEFM' },
    @{ v = '9BEV F8M9'; e = '9BEVF8M9' },
    @{ v = 'ABC'; e = '' },
    @{ v = '9CT7BEFM1'; e = '' },
    @{ v = '9CT7BEF-'; e = '' },
    @{ v = ''; e = '' },
    @{ v = '0O1I2Z3Q'; e = '0O1I2Z3Q' }
)
foreach ($c in $normCases) {
    $got = ConvertTo-V2InviteCode -Value $c.v
    Assert-CopyCode ("规范化 [{0}] -> [{1}]" -f $c.v, $c.e) ($got -eq $c.e) ("实际 [$got]")
}
$boxes = @(
    [pscustomobject]@{ Norm = '邀请码' },
    [pscustomobject]@{ Norm = '9ct7befm' }
)
Assert-CopyCode '从 OCR 框里挑出 8 位邀请码' ((Find-V2CopyCodeInBoxes -Boxes $boxes) -eq '9CT7BEFM')
$boxes2 = @([pscustomobject]@{ Norm = '请输入邀请码' }, [pscustomobject]@{ Norm = '确认' })
Assert-CopyCode '非邀请码文字不会误当邀请码' ((Find-V2CopyCodeInBoxes -Boxes $boxes2) -eq '')

if ($WithOcr) {
    Write-Host ''
    Write-Host '=== 邀请码区域 OCR ===' -ForegroundColor Cyan
    $codeCases = @(
        @{ f = 'testbed\out\_last_04_host_room.png'; expect = '9CT7BEFM' },
        @{ f = 'testbed\out\now2_edge_host.png'; expect = '9BEVF8M9' },
        @{ f = 'testbed\out\_last_r1_guest_after_return.png'; expect = '9BG7QV3F' }
    )
    foreach ($c in $codeCases) {
        $full = Join-Path $root $c.f
        if (-not (Test-Path -LiteralPath $full)) { continue }
        $bmp = [System.Drawing.Bitmap]::FromFile($full)
        try {
            $code = Read-V2CopyRoomCodeFromBitmap -Bitmap $bmp -Hwnd 0
            Assert-CopyCode ("{0}: OCR 邀请码={1}" -f (Split-Path -Leaf $c.f), $c.expect) ($code -eq $c.expect) ("实际 [$code]")
        } finally { $bmp.Dispose() }
    }
}

if ($WithClipboard) {
    Write-Host ''
    Write-Host '=== 剪贴板接口（只读） ===' -ForegroundColor Cyan
    $apartment = [System.Threading.Thread]::CurrentThread.GetApartmentState().ToString()
    Assert-CopyCode ("测试进程线程模型 = STA（实际 {0}）" -f $apartment) ($apartment -eq 'STA')
    $ok = $true; $txt = ''
    try { $txt = Get-V2ClipboardRaw } catch { $ok = $false }
    Assert-CopyCode ("读取系统剪贴板接口可用（内容长度 {0}，未修改内容）" -f ([string]$txt).Length) $ok
}

Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
