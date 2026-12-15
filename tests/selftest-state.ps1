#requires -Version 5.1
# 离线状态检测自测：用已有截图/合成 OCR 文本验证页面/对话框分类，不抓屏不点击。
# 运行: powershell -NoProfile -ExecutionPolicy Bypass -File tests\selftest-state.ps1 -WithOcr
param([switch]$WithOcr)
$ErrorActionPreference = 'Stop'
$lib = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib'
. (Join-Path $lib 'core.ps1')
. (Join-Path $lib 'state.ps1')
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

$script:pass = 0; $script:fail = 0
function Assert-V2State {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

$cases = @(
    @{ f = 'testbed\out\start_20261214_212916\H_03_home.png'; code = 'home' },
    @{ f = 'testbed\out\start_20261214_212916\H_02_fullscreen.png'; code = 'home' },
    @{ f = 'testbed\out\start_20261214_212916\H_01_unified.png'; code = 'home' },
    @{ f = 'testbed\out\now2_chrome_guest.png'; code = 'home' },
    @{ f = 'testbed\out\_last_02_host_base.png'; code = 'base' },
    @{ f = 'testbed\out\_last_03_host_hall.png'; code = 'hall' },
    @{ f = 'testbed\out\_last_04_host_room.png'; code = 'room' },
    @{ f = 'testbed\out\now2_edge_host.png'; code = 'room' },
    @{ f = 'testbed\out\_last_12_host_join_wait.png'; code = 'room' },
    @{ f = 'testbed\out\_last_r1_host_wait_join.png'; code = 'room' },
    @{ f = 'testbed\out\_last_r1_guest_after_return.png'; code = 'room' },
    @{ f = 'testbed\out\invite_20261214_214316\H_99_final_battle.png'; code = 'battle' },
    @{ f = 'testbed\out\invite_20261214_214316\G_99_final_battle.png'; code = 'battle' },
    @{ f = 'testbed\out\_last_14_host_start_wait.png'; code = 'battle'; ocr = $true },
    @{ f = 'testbed\out\_last_14_guest_start_wait.png'; code = 'battle' },
    @{ f = 'testbed\out\_last_settle_poll.png'; code = 'settle' },
    @{ f = 'testbed\out\round_20261214_205905\H_r1_settle.png'; code = 'settle' },
    @{ f = 'testbed\out\_last_r1_host_invite_dialog.png'; code = 'dialog'; dialog = 'teamInviteHost'; ocr = $false },
    @{ f = 'testbed\out\_last_r1_host_after_return.png'; code = 'dialog'; dialog = 'teamInviteHost'; ocr = $false },
    @{ f = 'testbed\out\_last_r1_guest_invite_dialog.png'; code = 'dialog'; dialog = 'teamInviteGuest'; ocr = $false },
    @{ f = 'testbed\out\_last_09_guest_invite_dialog.png'; code = 'dialog'; dialog = 'inviteInput'; ocr = $true },
    @{ f = 'testbed\out\_last_10_guest_pasted.png'; code = 'dialog'; dialog = 'browserPrompt'; ocr = $true },
    @{ f = 'testbed\config\refshots\consent.png'; code = 'dialog'; dialog = 'consent'; ocr = $true },
    @{ f = 'testbed\out\guest_patrol_now.png'; code = 'dialog'; dialog = 'patrol'; ocr = $true },
    @{ f = 'testbed\out\_last_ensure_fs.png'; code = 'dialog'; dialog = 'chat'; ocr = $true }
)

Write-Host ''
Write-Host '=== 页面/对话框状态（截图） ===' -ForegroundColor Cyan
foreach ($c in $cases) {
    $useOcr = ($c.ContainsKey('ocr') -and $c.ocr)
    if ($useOcr -and -not $WithOcr) {
        Write-Host ("  [SKIP] {0}（需要 -WithOcr）" -f (Split-Path -Leaf $c.f)) -ForegroundColor Yellow
        continue
    }
    $full = Join-Path $root $c.f
    if (-not (Test-Path -LiteralPath $full)) {
        Write-Host ("  [SKIP] 缺少截图: {0}" -f $c.f) -ForegroundColor Yellow
        continue
    }
    $bmp = [System.Drawing.Bitmap]::FromFile($full)
    try {
        $st = Get-V2PageStateFromBitmap -Bitmap $bmp -Hwnd 0 -AllowOcr:$useOcr
        $name = Split-Path -Leaf $c.f
        Assert-V2State ("{0}: code={1}" -f $name, $c.code) ($st.code -eq $c.code) ("实际 code=$($st.code) dialog=$($st.dialog) label=$($st.label) evidence=$($st.evidence)")
        if ($c.ContainsKey('dialog')) {
            Assert-V2State ("{0}: dialog={1}" -f $name, $c.dialog) ($st.dialog -eq $c.dialog) ("实际 dialog=$($st.dialog) source=$($st.source) evidence=$($st.evidence)")
        }
    } finally { $bmp.Dispose() }
}

if ($WithOcr) {
    Write-Host ''
    Write-Host '=== 房间 单人/多人（邀请区域 OCR） ===' -ForegroundColor Cyan
    $occCases = @(
        @{ f = 'testbed\out\_last_04_host_room.png'; expect = 'single' },
        @{ f = 'testbed\out\_last_r1_guest_after_return.png'; expect = 'single' },
        @{ f = 'testbed\out\_last_12_host_join_wait.png'; expect = 'multi' },
        @{ f = 'testbed\out\_last_r1_host_wait_join.png'; expect = 'multi' }
    )
    foreach ($c in $occCases) {
        $full = Join-Path $root $c.f
        if (-not (Test-Path -LiteralPath $full)) { continue }
        $bmp = [System.Drawing.Bitmap]::FromFile($full)
        try {
            $o = Get-V2RoomOccupancyFromBitmap -Bitmap $bmp -Hwnd 0
            Assert-V2State ("{0}: 房间人数={1}" -f (Split-Path -Leaf $c.f), $c.expect) ($o.Occupancy -eq $c.expect) ("实际 $($o.Occupancy) evidence=$($o.Evidence)")
        } finally { $bmp.Dispose() }
    }
}

Write-Host ''
Write-Host '=== OCR 文本分类（合成，不依赖截图） ===' -ForegroundColor Cyan
$textCases = @(
    @{ texts = @('该账号在其他地方登录', '请下线确认'); code = 'dialog'; dialog = 'kicked' },
    @{ texts = @('继续战斗', '网络断开，请重新连接'); code = 'dialog'; dialog = 'network' },
    @{ texts = @('用户协议和隐私政策', '同意并进入'); code = 'dialog'; dialog = 'consent' },
    @{ texts = @('是否邀请上局队友？'); code = 'dialog'; dialog = 'teamInviteHost' },
    @{ texts = @('来自上局队友的邀请，是否加入队伍？'); code = 'dialog'; dialog = 'teamInviteGuest' },
    @{ texts = @('通过玩家分享的邀请码', '请输入邀请码'); code = 'dialog'; dialog = 'inviteInput' },
    @{ texts = @('请输入', '取消', '确定'); code = 'dialog'; dialog = 'browserPrompt' },
    @{ texts = @('快速巡逻', '最长巡逻'); code = 'dialog'; dialog = 'patrol' },
    @{ texts = @('奖励总览', '伤害统计', '问题上报'); code = 'settle'; dialog = '' },
    @{ texts = @('选择技能', '倒计时结束后将随机选择词条'); code = 'battle'; dialog = '' },
    @{ texts = @('雇佣兵正在等待进攻指令'); code = 'battleLoading'; dialog = '' },
    @{ texts = @('正在重新链接基地'); code = 'loading'; dialog = '' },
    @{ texts = @('邀请码', '开始游戏'); code = 'room'; dialog = '' }
)
foreach ($c in $textCases) {
    $boxes = @($c.texts | ForEach-Object { [pscustomobject]@{ Norm = ($_ -replace '\s+', '') } })
    $r = Get-V2OcrTextClassification -Boxes $boxes
    $ok = ($r.Code -eq $c.code -and $r.Dialog -eq $c.dialog)
    Assert-V2State ("文本 [{0}] -> {1}/{2}" -f ($c.texts -join '|'), $c.code, $c.dialog) $ok ("实际 $($r.Code)/$($r.Dialog)")
}

$hs = Test-V2StateIsHardStop ([pscustomobject]@{ code = 'dialog'; dialog = 'kicked' })
$hk = Test-V2StateIsHardStop ([pscustomobject]@{ code = 'dialog'; dialog = 'teamInviteHost' })
Assert-V2State '硬停判定：异地登录=True，普通邀请=False' ($hs -and -not $hk)

Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
