#requires -Version 5.1
# 巡检查模块自测：掉线/异地登录文字判定、其它弹窗不误判、OCR 让位标记、实际 bitmap OCR 冒烟。
param([switch]$WithOcr)
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path $env:TEMP ('v2-health-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'out\ui') | Out-Null
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\health.ps1')
$script:V2OutDir = Join-Path $tmp 'out'
$script:pass = 0; $script:fail = 0
function Assert-Health {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function Assert-Ok {
    param([string]$Name)
    $r = Get-V2HealthFromOcrBoxes -Boxes (New-Object object[] 0)
    Assert-Health $Name ($r.Health -eq 'ok')
}
try {
    Write-Host ''
    Write-Host '=== 只判 network / kicked，其它都 ok ===' -ForegroundColor Cyan
    Assert-Ok '空 OCR 结果 = ok'
    $r = Get-V2HealthFromOcrBoxes -Boxes @([pscustomobject]@{ Norm = '见面豪礼' }, [pscustomobject]@{ Norm = '开始游戏' })
    Assert-Health '见面豪礼/开始游戏等其它弹窗 → ok（不判异常）' ($r.Health -eq 'ok')
    $r = Get-V2HealthFromOcrBoxes -Boxes @([pscustomobject]@{ Norm = '网络断开，请重新连接' })
    Assert-Health '网络断开/请重新连接 → network' ($r.Health -eq 'network')
    $r = Get-V2HealthFromOcrBoxes -Boxes @([pscustomobject]@{ Norm = '在其他地方登录' }, [pscustomobject]@{ Norm = '请下线确认' })
    Assert-Health '在其他地方登录/请下线确认 → kicked' ($r.Health -eq 'kicked')
    $r = Get-V2HealthFromOcrBoxes -Boxes @([pscustomobject]@{ Norm = '在其它地方登录，请下线确认' })
    Assert-Health '在其它地方登录（异体字）→ kicked' ($r.Health -eq 'kicked')
    $r = Get-V2HealthFromOcrBoxes -Boxes @([pscustomobject]@{ Norm = '网络断开，请重新连接' }, [pscustomobject]@{ Norm = '在其他地方登录，请下线确认' })
    Assert-Health '同时出现时 kicked 优先（循环必须停）' ($r.Health -eq 'kicked')
    $r = Get-V2HealthFromOcrBoxes -Boxes @([pscustomobject]@{ Norm = '请重新连接' })
    Assert-Health '仅“请重新连接” → network' ($r.Health -eq 'network')

    Write-Host ''
    Write-Host '=== OCR 让位控制文件 ===' -ForegroundColor Cyan
    $null = Set-V2OcrPause -OwnerPid $PID -Reason 'selftest'
    Assert-Health '设置让位后，本进程存活 → Test-V2OcrPaused=True' (Test-V2OcrPaused)
    Clear-V2OcrPause -OwnerPid $PID
    Assert-Health '清除让位后 → False' (-not (Test-V2OcrPaused))
    $fake = 2147483
    $null = Set-V2OcrPause -OwnerPid $fake -Reason 'dead-owner'
    Assert-Health '让位文件里的 pid 不存在 → False（进程崩了自动恢复）' (-not (Test-V2OcrPaused))
    Clear-V2OcrPause -OwnerPid $fake

    if ($WithOcr) {
        Write-Host ''
        Write-Host '=== 真实 bitmap OCR 冒烟 ===' -ForegroundColor Cyan
        foreach ($name in @('_last_patrol.png', '_last_r1_host_invite_dialog.png')) {
            $p = Join-Path (Split-Path -Parent $v2) ('testbed\out\' + $name)
            if (-not (Test-Path -LiteralPath $p)) { Write-Host ("  [SKIP] 缺少 {0}" -f $p) -ForegroundColor Yellow; continue }
            $bmp = [System.Drawing.Bitmap]::FromFile($p)
            try { $r = Invoke-V2HealthInspectFromBitmap -Bitmap $bmp -Hwnd 0 -Role 'test' -Tag 'health_selftest' } finally { $bmp.Dispose() }
            Assert-Health ("bitmap {0} 可 OCR 且未误判掉线/异地登录" -f $name) ($r.Health -eq 'ok') ("actual=$($r.Health) evidence=$($r.Evidence)")
        }
        foreach ($case in @(
            @{ File = 'restart_kicked_user.png'; Expect = 'kicked'; Name = '用户截图：异地登录' },
            @{ File = 'restart_network_user.png'; Expect = 'network'; Name = '用户截图：网络断开' }
        )) {
            $p = Join-Path $v2 ('tests\refs\' + $case.File)
            if (-not (Test-Path -LiteralPath $p)) { Write-Host ("  [SKIP] 缺少 {0}" -f $p) -ForegroundColor Yellow; continue }
            $bmp = [System.Drawing.Bitmap]::FromFile($p)
            try { $r = Invoke-V2HealthInspectFromBitmap -Bitmap $bmp -Hwnd 0 -Role 'test' -Tag 'health_selftest' } finally { $bmp.Dispose() }
            Assert-Health ("{0} → {1}" -f $case.Name, $case.Expect) ($r.Health -eq $case.Expect) ("actual=$($r.Health) evidence=$($r.Evidence)")
        }
    }

    Write-Host ''
    if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
    Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
    exit 1
} finally {
    try { Stop-V2OcrDaemon } catch { }
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } } catch { }
}
