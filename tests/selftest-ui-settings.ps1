#requires -Version 5.1
# UI 启动清理 / 单次战斗最长时间设置自测：只在临时 out 上操作，不碰真实游戏和真实 out。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
$tmp = Join-Path $env:TEMP ('v2-ui-settings-selftest-' + [guid]::NewGuid().ToString('N'))
$out = Join-Path $tmp 'out'
$config = Join-Path $tmp 'config'
New-Item -ItemType Directory -Force -Path (Join-Path $out 'ui'), (Join-Path $out 'logs'), (Join-Path $out 'ocr'), $config | Out-Null
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\autoloop.ps1')
$script:V2OutDir = $out
$script:V2OcrDir = Join-Path $out 'ocr'
$script:V2LogDir = Join-Path $out 'logs'
$script:pass = 0; $script:fail = 0
function Assert-Settings {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
try {
    Remove-Item Env:V2_UI_SKIP_STARTUP_CLEANUP -ErrorAction SilentlyContinue
    Write-Host ''
    Write-Host '=== 启动清理：只保留单次战斗最长时间 ===' -ForegroundColor Cyan
    [IO.File]::WriteAllText((Join-Path $out 'ui\autoloop_settings.json'), (@{ allowSwap = $false; showTest = $true; battleMaxMinutes = 33 } | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))
    $runtimeFiles = @(
        'ui\bindings.json', 'ui\counter.json', 'ui\init_111.json', 'ui\state_111.json', 'ui\steps.json',
        'ui\battle_result.json', 'ui\autoloop_progress.json', 'ui\ocr_pause.json', 'ui\ui_errors.log',
        'ui\worker_autoloop_old.log', 'ui\state-monitor.log', 'logs\init_old.log', 'ocr\state_111_page.png'
    )
    foreach ($rel in $runtimeFiles) {
        $p = Join-Path $out $rel
        $dir = Split-Path -Parent $p
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        [IO.File]::WriteAllText($p, 'old runtime state', (New-Object System.Text.UTF8Encoding($false)))
    }
    foreach ($f in @('last_loaded_host.png', 'last_loaded_guest.png', 'last_init_ready.png')) {
        [IO.File]::WriteAllText((Join-Path $out $f), 'old runtime diag', (New-Object System.Text.UTF8Encoding($false)))
    }
    $evidence = Join-Path $out 'ui-v2-evidence.json'
    [IO.File]::WriteAllText($evidence, '{"keep":true}', (New-Object System.Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText((Join-Path $config 'marker.txt'), 'config keep', (New-Object System.Text.UTF8Encoding($false)))

    $clean = Invoke-V2UiStartupCleanup
    $leftUi = @(Get-ChildItem -LiteralPath (Join-Path $out 'ui') -Force -ErrorAction SilentlyContinue)
    $rightAfter = Get-V2AutoLoopSettings
    $remaining = @($runtimeFiles | Where-Object { Test-Path -LiteralPath (Join-Path $out $_) })
    $settingsObj = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $out 'ui\autoloop_settings.json') | ConvertFrom-Json
    $propNames = @($settingsObj.PSObject.Properties.Name)
    Assert-Settings '清理时保留单次战斗最长时间=33 分钟' ([int]$rightAfter.BattleMaxMinutes -eq 33) ("actual=$($rightAfter.BattleMaxMinutes)")
    Assert-Settings '清理后 allowSwap/showTest 回到默认（不再持久化）' ($rightAfter.AllowSwap -and -not $rightAfter.ShowTest)
    Assert-Settings 'ui 目录只留下设置文件，设置文件只写 battleMaxMinutes/updatedAt' ($leftUi.Count -eq 1 -and $leftUi[0].Name -eq 'autoloop_settings.json' -and $propNames -contains 'battleMaxMinutes' -and -not ($propNames -contains 'allowSwap') -and -not ($propNames -contains 'showTest')) ("left=" + (@($leftUi | ForEach-Object { $_.Name }) -join ',') + '; props=' + ($propNames -join ','))
    Assert-Settings '绑定/计数器/初始化/步骤灯/结果/进度/日志等运行状态已清空' ($remaining.Count -eq 0) ("remaining=" + ($remaining -join ','))
    Assert-Settings 'logs、ocr 目录清空，last_loaded/last_init 诊断图清除' (@(Get-ChildItem -LiteralPath (Join-Path $out 'logs') -Force -ErrorAction SilentlyContinue).Count -eq 0 -and @(Get-ChildItem -LiteralPath (Join-Path $out 'ocr') -Force -ErrorAction SilentlyContinue).Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $out 'last_loaded_host.png')) -and -not (Test-Path -LiteralPath (Join-Path $out 'last_init_ready.png')))
    Assert-Settings 'config 与 out 根目录测试证据不被清理' ((Test-Path -LiteralPath (Join-Path $config 'marker.txt')) -and (Test-Path -LiteralPath $evidence))
    Assert-Settings '清理函数返回移除计数且无失败' ([int]$clean.RemovedCount -ge 15 -and @($clean.Failed).Count -eq 0) ("removed=$($clean.RemovedCount); failed=" + (@($clean.Failed) -join ';'))

    Write-Host ''
    Write-Host '=== 缺失设置时默认 20 分钟 ===' -ForegroundColor Cyan
    Remove-Item -LiteralPath (Join-Path $out 'ui\autoloop_settings.json') -Force
    $clean2 = Invoke-V2UiStartupCleanup
    $after2 = Get-V2AutoLoopSettings
    Assert-Settings '没有设置文件时启动清理写入默认 20 分钟' ([int]$after2.BattleMaxMinutes -eq 20 -and [int]$clean2.PreservedBattleMaxMinutes -eq 20) ("actual=$($after2.BattleMaxMinutes)")

    Write-Host ''
    Write-Host '=== 调用点与测试钩子 ===' -ForegroundColor Cyan
    $uiEntry = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $v2 'ui.ps1')
    $autoLibText = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $v2 'lib\autoloop.ps1')
    Assert-Settings 'ui.ps1 调用启动清理，清理函数支持 V2_UI_SKIP_STARTUP_CLEANUP 自测开关' ($uiEntry -match 'Invoke-V2UiStartupCleanup' -and $autoLibText -match 'V2_UI_SKIP_STARTUP_CLEANUP')
    $env:V2_UI_SKIP_STARTUP_CLEANUP = '1'
    [IO.File]::WriteAllText((Join-Path $out 'ui\bindings.json'), '{"host":1}', (New-Object System.Text.UTF8Encoding($false)))
    $skip = Invoke-V2UiStartupCleanup
    $skipKept = Test-Path -LiteralPath (Join-Path $out 'ui\bindings.json')
    Remove-Item Env:V2_UI_SKIP_STARTUP_CLEANUP
    Assert-Settings 'V2_UI_SKIP_STARTUP_CLEANUP=1（UI 自测）时不清理' ($skip.Skipped -and $skipKept)
} catch {
    $script:fail++
    Write-Host ("  [FAIL] 自测异常: {0}" -f $_.Exception.Message) -ForegroundColor Red
} finally {
    Remove-Item Env:V2_UI_SKIP_STARTUP_CLEANUP -ErrorAction SilentlyContinue
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } } catch { }
}
Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
