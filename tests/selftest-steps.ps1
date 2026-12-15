#requires -Version 5.1
# 步骤上报自测：写 out\ui\steps.json（这里用临时 out 目录，不碰正在运行的 UI 状态）。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
$root = Split-Path -Parent $v2
$tmpOut = Join-Path $v2 ('out\selftest_steps_' + [guid]::NewGuid().ToString('N'))
$script:V2OutDir = $tmpOut
New-Item -ItemType Directory -Path $tmpOut -Force | Out-Null
$script:pass = 0; $script:fail = 0
function Assert-Step {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}
try {
    Write-Host ''
    Write-Host '=== steps.json 配置 ===' -ForegroundColor Cyan
    $defs = @(Get-V2StepDefinitions)
    Assert-Step ('步骤清单非空（{0} 步）' -f $defs.Count) ($defs.Count -ge 5)
    $ids = @(); $okDefs = $true
    foreach ($d in $defs) {
        $role = [string]$d.role
        if (-not $d.id -or -not $d.name -or $role -notin @('host', 'guest', 'both')) { $okDefs = $false }
        $ids += [string]$d.id
    }
    Assert-Step '每个步骤都有 id/name/role（host|guest|both）' $okDefs
    Assert-Step '步骤 id 不重复' (($ids | Select-Object -Unique).Count -eq $ids.Count)
    $required = @('init_host', 'init_guest', 'create_room', 'copy_code', 'join_room')
    $positions = @($required | ForEach-Object { [Array]::IndexOf($ids, $_) })
    $ordered = $true
    for ($i = 0; $i -lt $positions.Count; $i++) {
        if ($positions[$i] -lt 0) { $ordered = $false }
        if ($i -gt 0 -and $positions[$i] -le $positions[$i - 1]) { $ordered = $false }
    }
    Assert-Step '按流程顺序包含 初始化房主→初始化从机→建房→复制邀请码→从机进房（以后可在中间加步骤）' $ordered

    Write-Host ''
    Write-Host '=== Report-V2Step 上报/覆盖/毫秒时间 ===' -ForegroundColor Cyan
    Report-V2Step -Role 'host' -StepId 'init_host' -Status 'running' -Note '开始初始化房主'
    $path = Join-Path (Get-V2UiDir) 'steps.json'
    Assert-Step 'steps.json 已写出' (Test-Path -LiteralPath $path)
    $data = Get-Content -Raw -Encoding UTF8 -LiteralPath $path | ConvertFrom-Json
    Assert-Step '顶层 updatedAt 带毫秒' (([string]$data.updatedAt) -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}$')
    Assert-Step 'init_host=running' ([string]$data.steps.init_host.status -eq 'running') ("实际 " + [string]$data.steps.init_host.status)
    Assert-Step 'init_host note 正确' ([string]$data.steps.init_host.note -eq '开始初始化房主')
    Assert-Step 'init_host role=host' ([string]$data.steps.init_host.role -eq 'host')
    Assert-Step '步骤 at 带毫秒' (([string]$data.steps.init_host.at) -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}$')

    Report-V2Step -Role 'host' -StepId 'init_host' -Status 'done' -Note '房主初始化完成'
    Report-V2Step -Role 'guest' -StepId 'init_guest' -Status 'running' -Note '开始初始化从机'
    $data = Get-Content -Raw -Encoding UTF8 -LiteralPath $path | ConvertFrom-Json
    Assert-Step '同一步骤覆盖为 done' ([string]$data.steps.init_host.status -eq 'done')
    Assert-Step '同一步骤 note 被覆盖' ([string]$data.steps.init_host.note -eq '房主初始化完成')
    Assert-Step '另一个角色步骤并存（init_guest=running）' ([string]$data.steps.init_guest.status -eq 'running')
    Assert-Step '不同角色步骤 role 正确' ([string]$data.steps.init_guest.role -eq 'guest')

    Report-V2Step -Role 'host' -StepId 'create_room' -Status 'failed' -Note '卡在基地菜单'
    $data = Get-Content -Raw -Encoding UTF8 -LiteralPath $path | ConvertFrom-Json
    Assert-Step '失败上报为 failed 并保留 note' ([string]$data.steps.create_room.status -eq 'failed' -and [string]$data.steps.create_room.note -eq '卡在基地菜单')
    Assert-Step '已有步骤不丢（init_host done 仍在）' ([string]$data.steps.init_host.status -eq 'done')

    Report-V2Step -Role 'guest' -StepId 'join_room' -Status 'pending' -Note ''
    $data = Get-Content -Raw -Encoding UTF8 -LiteralPath $path | ConvertFrom-Json
    Assert-Step 'pending 也可写' ([string]$data.steps.join_room.status -eq 'pending')

    Write-Host ''
    if ($script:fail -eq 0) { Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green; exit 0 }
    Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
    exit 1
} finally {
    try { if (Test-Path -LiteralPath $tmpOut) { Remove-Item -LiteralPath $tmpOut -Recurse -Force } } catch { }
}
