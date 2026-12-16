#requires -Version 5.1
# 验证“初始化状态按窗口独立保存”的文件格式。用临时 out 目录 + 假 Health 对象，不访问窗口。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\init-module.ps1')
$tmp = Join-Path $env:TEMP ('v2-initstate-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'ui') | Out-Null
$script:V2OutDir = $tmp
$script:pass = 0; $script:fail = 0
function Assert-InitState([string]$Name, [bool]$Cond, [string]$Detail = '') {
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
$fakeHealth = [pscustomobject]@{
    Mode = 'gameFullscreen'; ModeSource = 'pixels'
    Window = [pscustomobject]@{ Hwnd = 123456; Browser = 'Chrome'; Title = '向僵尸开炮 - Google Chrome'; X = 40; Y = 20; W = 740; H = 1308 }
}
Save-V2InitState -Hwnd 123456 -Role 'host' -Health $fakeHealth
$file = Join-Path $tmp 'ui\init_123456.json'
Assert-InitState '写入了 init_<hwnd>.json' (Test-Path -LiteralPath $file)
$r = Get-Content -Raw -Encoding UTF8 -LiteralPath $file | ConvertFrom-Json
$layout = Get-V2LayoutModel
Assert-InitState ("字段: hwnd={0} role={1} target={2}x{3}（当前屏幕布局目标 {4}x{5}） mode={6}" -f $r.hwnd, $r.role, $r.targetW, $r.targetH, $layout.TargetW, $layout.TargetH, $r.mode) ($r.hwnd -eq 123456 -and $r.role -eq 'host' -and $r.targetW -eq $layout.TargetW -and $r.targetH -eq $layout.TargetH -and $r.ok -eq $true -and $r.mode -eq 'gameFullscreen')
Assert-InitState '另一个窗口不受影响（没有 init_222222.json）' (-not (Test-Path -LiteralPath (Join-Path $tmp 'ui\init_222222.json')))
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
