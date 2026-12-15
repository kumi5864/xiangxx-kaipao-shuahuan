#requires -Version 5.1
# UI 只读模型自测：在临时目录造 init_/state_ JSON，验证灯色/文案规则，不访问游戏窗口。
$ErrorActionPreference = 'Stop'
$lib = Join-Path (Split-Path -Parent $PSScriptRoot) 'lib'
. (Join-Path $lib 'core.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'ui\UiModel.ps1')
$tmp = Join-Path $env:TEMP ('v2-ui-selftest-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$script:V2OutDir = $tmp
$uiDir = Join-Path $tmp 'ui'
New-Item -ItemType Directory -Force -Path $uiDir | Out-Null

$script:pass = 0; $script:fail = 0
function Assert-Ui {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
function Write-UiTestFile([string]$Name, $Obj) {
    Write-V2JsonAtomic -Path (Join-Path $uiDir $Name) -Data $Obj
}
function New-UiTestState([bool]$SizeOk = $true, [bool]$Exists = $true, [int]$AgeSec = 0) {
    $w = if ($SizeOk) { 740 } else { 800 }
    $h = if ($SizeOk) { 1308 } else { 1000 }
    [pscustomobject]@{
        hwnd = 111; role = 'host'; updatedAt = (Get-Date).AddSeconds(-$AgeSec).ToString('yyyy-MM-dd HH:mm:ss.fff'); exists = $Exists
        window = [pscustomobject]@{ title = '向僵尸开炮 - Google Chrome'; browser = 'Chrome'; x = 40; y = 20; w = $w; h = $h }
        target = [pscustomobject]@{ w = 740; h = 1308; hostX = 40; guestX = 796; y = 20 }
        sizeOk = $SizeOk
        page = [pscustomobject]@{ code = 'home'; label = '主页'; dialog = ''; source = 'pixels'; evidence = ''; overlaySuspected = $false; roomOccupancy = '' }
    }
}
function New-UiTestInit {
    [pscustomobject]@{ hwnd = 111; role = 'host'; ok = $true; initializedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff'); title = '向僵尸开炮 - Google Chrome'; browser = 'Chrome'; targetW = 740; targetH = 1308 }
}

Write-Host ''
Write-Host '=== 状态灯规则 ===' -ForegroundColor Cyan
$v = Get-UiSlotViewData -Role 'host' -Hwnd 0
Assert-Ui '未绑定: 红' ($v.Light -eq 'red' -and -not $v.HasBinding)

# 1) 未初始化
Write-UiTestFile 'state_111.json' (New-UiTestState)
$v = Get-UiSlotViewData -Role 'host' -Hwnd 111
Assert-Ui ('未初始化: 红 / 仍显示页面（实际 {0}/{1}）' -f $v.Light, $v.PageText) ($v.Light -eq 'red' -and $v.PageText -eq '主页')

# 2) 已初始化 + 状态正常
Write-UiTestFile 'init_111.json' (New-UiTestInit)
Write-UiTestFile 'state_111.json' (New-UiTestState)
$v = Get-UiSlotViewData -Role 'host' -Hwnd 111
Assert-Ui ('初始化成功且分辨率正常: 绿（实际 {0}；{1}）' -f $v.Light, $v.Reason) ($v.Light -eq 'green')

# 3) 窗口被改动
Write-UiTestFile 'state_111.json' (New-UiTestState -SizeOk $false)
$v = Get-UiSlotViewData -Role 'host' -Hwnd 111
Assert-Ui ('窗口被改动(分辨率/位置): 黄（实际 {0}；{1}）' -f $v.Light, $v.Reason) ($v.Light -eq 'yellow' -and $v.Reason -like '*窗口被改动*')

# 4) 运行中
$v = Get-UiSlotViewData -Role 'host' -Hwnd 111 -Running $true
Assert-Ui ('后台任务运行中: 黄（实际 {0}）' -f $v.Light) ($v.Light -eq 'yellow' -and $v.Reason -like '*运行中*')

# 5) 窗口不存在
Write-UiTestFile 'state_111.json' (New-UiTestState -Exists $false)
$v = Get-UiSlotViewData -Role 'host' -Hwnd 111
Assert-Ui ('窗口被关闭/不可用: 黄（实际 {0}）' -f $v.Light) ($v.Light -eq 'yellow')

# 6) 状态文件过期
Write-UiTestFile 'state_111.json' (New-UiTestState -AgeSec 60)
$v = Get-UiSlotViewData -Role 'host' -Hwnd 111
Assert-Ui ('状态文件过期: 黄（实际 {0}；{1}）' -f $v.Light, $v.Reason) ($v.Light -eq 'yellow' -and $v.Reason -like '*状态监视超时*')

# 7) 没有状态文件
Remove-Item -LiteralPath (Join-Path $uiDir 'state_111.json') -Force
$v = Get-UiSlotViewData -Role 'host' -Hwnd 111
Assert-Ui ('已初始化但暂无状态文件: 黄（实际 {0}）' -f $v.Light) ($v.Light -eq 'yellow')

Write-Host ''
Write-Host '=== 绑定文件 ===' -ForegroundColor Cyan
Save-UiBindings -HostHwnd 111 -GuestHwnd 222
$b = Read-UiBindings
Assert-Ui ('bindings 保存/读取: host={0} guest={1}' -f $b.Host, $b.Guest) ($b.Host -eq 111 -and $b.Guest -eq 222)

Write-Host ''
Write-Host '=== 步骤灯模型（steps.json 状态 + config 定义） ===' -ForegroundColor Cyan
$stepDefs = @(
    [pscustomobject]@{ id = 's1'; name = '初始化房主'; role = 'host' },
    [pscustomobject]@{ id = 's2'; name = '从机进房'; role = 'guest' },
    [pscustomobject]@{ id = 's3'; name = '开战'; role = 'both' },
    [pscustomobject]@{ id = 's4'; name = '复制邀请码'; role = 'host' }
)
$stepStatus = [pscustomobject]@{
    updatedAt = '2026-12-15 03:00:00.000'
    steps = [pscustomobject]@{
        s1 = [pscustomobject]@{ status = 'running'; note = '点底栏战斗×5'; at = '2026-12-15 03:00:00.100'; role = 'host' }
        s2 = [pscustomobject]@{ status = 'done'; note = '已进房间'; at = '2026-12-15 03:00:01.200'; role = 'guest' }
        s3 = [pscustomobject]@{ status = 'failed'; note = '被弹窗挡住'; at = '2026-12-15 03:00:02.300'; role = 'both' }
    }
}
$views = @(Get-UiStepsViewData -Definitions $stepDefs -StatusData $stepStatus)
Assert-Ui ("步骤模型按配置顺序返回 4 步（实际 {0}）" -f $views.Count) ($views.Count -eq 4)
Assert-Ui ("进行中: 黄 / running / 显示 note（实际 {0}/{1}）" -f $views[0].Color, $views[0].Note) ($views[0].Color -eq 'yellow' -and $views[0].Status -eq 'running' -and $views[0].Note -eq '点底栏战斗×5')
Assert-Ui ("完成: 绿（实际 {0}）" -f $views[1].Color) ($views[1].Color -eq 'green' -and $views[1].StatusLabel -eq '完成')
Assert-Ui ("失败: 红（实际 {0}）" -f $views[2].Color) ($views[2].Color -eq 'red' -and $views[2].StatusLabel -eq '失败')
Assert-Ui ("未上报: 灰/未开始（实际 {0}/{1}）" -f $views[3].Color, $views[3].StatusLabel) ($views[3].Color -eq 'gray' -and $views[3].Status -eq 'pending' -and -not $views[3].Hit)
Assert-Ui ("角色标签: 房主/从机/双窗（实际 {0}/{1}/{2}）" -f $views[0].RoleLabel, $views[1].RoleLabel, $views[2].RoleLabel) ($views[0].RoleLabel -eq '房主' -and $views[1].RoleLabel -eq '从机' -and $views[2].RoleLabel -eq '双窗')
Assert-Ui "悬停文本包含备注与毫秒时间" ($views[0].Tooltip -like '*备注：点底栏战斗×5*' -and $views[0].Tooltip -like '*2026-12-15 03:00:00.100*')

Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
