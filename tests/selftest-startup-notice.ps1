#requires -Version 5.1
# 首次启动注意事项自测（离线）：偏好保存/读取、注意事项文本、示例图、静态接入点。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'ui\UiStartupNotice.ps1')
$tmp = Join-Path $v2 ('out\selftest_notice_' + [guid]::NewGuid().ToString('N'))
$tmpCfg = Join-Path $tmp 'config'
New-Item -ItemType Directory -Force -Path $tmpCfg | Out-Null
$script:V2ConfigDir = $tmpCfg
$script:V2OutDir = Join-Path $tmp 'out'
New-Item -ItemType Directory -Force -Path $script:V2OutDir | Out-Null
$script:pass = 0; $script:fail = 0
function Assert-Notice {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
try {
    Write-Host ''
    Write-Host '=== 注意事项文本 / 示例图 ===' -ForegroundColor Cyan
    $noticePath = Join-Path $v2 'config\first-run-notice.txt'
    $notice = if (Test-Path -LiteralPath $noticePath) { [IO.File]::ReadAllText($noticePath, [Text.Encoding]::UTF8) } else { '' }
    $need = @('{SUPPORTED_RESOLUTIONS}', '100%', 'Ctrl+0', '侧边栏', '书签栏', '下载栏', '底部栏', '开发者工具', '支付宝 PC 端适配', '异地登录', '网络断开', '初始化两个窗口', '清空巡逻车', '中断')
    $missing = @($need | Where-Object { -not $notice.Contains($_) })
    Assert-Notice '注意事项包含分辨率/缩放/网页缩放/浏览器栏位/首次设置/硬规则' ($missing.Count -eq 0) ("missing=" + ($missing -join ','))
    Assert-Notice '默认支持分辨率包含 2560×1440，并预留插件分辨率占位符' ((@(Get-V2SupportedScreenResolutions) -contains '2560x1440') -and ($notice.Contains('{SUPPORTED_RESOLUTIONS}')))
    $imgPath = Join-Path $v2 'docs\browser-example.png'
    $imgOk = $false; $imgDetail = ''
    if (Test-Path -LiteralPath $imgPath) {
        try {
            $bmp = Get-V2BitmapFromFile -Path $imgPath
            $imgOk = ($bmp.Width -eq 732 -and $bmp.Height -eq 1288)
            $imgDetail = ("{0}x{1}" -f $bmp.Width, $bmp.Height)
            $bmp.Dispose()
        } catch { $imgDetail = $_.Exception.Message }
    } else { $imgDetail = '文件不存在' }
    Assert-Notice ("浏览器示例图存在且可无锁读取（{0}）" -f $imgDetail) $imgOk

    Write-Host ''
    Write-Host '=== 永久关闭偏好（config\ui-prefs.json） ===' -ForegroundColor Cyan
    Assert-Notice '首次没有任何偏好时默认会弹出' (-not (Test-UiStartupNoticeDismissed))
    Set-UiStartupNoticeDismissed
    $prefsPath = Join-Path $tmpCfg 'ui-prefs.json'
    $prefs = Get-Content -Raw -Encoding UTF8 -LiteralPath $prefsPath | ConvertFrom-Json
    Assert-Notice '勾选永久关闭后写入偏好文件并在下次启动生效' ((Test-Path -LiteralPath $prefsPath) -and [bool]$prefs.hideStartupNotice -and (Test-UiStartupNoticeDismissed))
    [IO.File]::WriteAllText($prefsPath, '{"hideStartupNotice":false}', (New-Object System.Text.UTF8Encoding($false)))
    Assert-Notice '偏好改为 false 后弹窗恢复' (-not (Test-UiStartupNoticeDismissed))
    Remove-Item -LiteralPath $prefsPath -Force -ErrorAction SilentlyContinue
    Assert-Notice '清除偏好文件后弹窗恢复' (-not (Test-UiStartupNoticeDismissed))

    Write-Host ''
    Write-Host '=== 接入点 / 自测钩子 ===' -ForegroundColor Cyan
    $uiText = [IO.File]::ReadAllText((Join-Path $v2 'ui.ps1'), [Text.Encoding]::UTF8)
    $noticeScript = [IO.File]::ReadAllText((Join-Path $v2 'ui\UiStartupNotice.ps1'), [Text.Encoding]::UTF8)
    Assert-Notice 'ui.ps1 在打开主界面前调用 Show-UiStartupNotice' ($uiText -match 'Show-UiStartupNotice' -and $uiText.IndexOf('Show-UiStartupNotice') -lt $uiText.IndexOf('Show-UiApp'))
    Assert-Notice '提供 UI 自测跳过开关（不阻塞现有 UI 自测）' ($noticeScript -match 'V2_UI_TEST_DRIVER' -and $noticeScript -match 'V2_UI_SKIP_STARTUP_NOTICE')
    $saved = $env:V2_UI_TEST_DRIVER
    $env:V2_UI_TEST_DRIVER = '1'
    $threw = $false
    try { Show-UiStartupNotice } catch { $threw = $true }
    if ($null -eq $saved) { Remove-Item Env:V2_UI_TEST_DRIVER -ErrorAction SilentlyContinue } else { $env:V2_UI_TEST_DRIVER = $saved }
    Assert-Notice 'UI 自测环境变量下弹窗直接跳过、不阻塞' (-not $threw)
} finally {
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
}
Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
