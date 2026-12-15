#requires -Version 5.1
<#
刷环辅助 v2 · 复制邀请码入口（房主房间页）

默认只读预览：不点击、不清空/不写剪贴板。
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File copy-code.ps1 -HostHwnd 123456
真实复制（需要 STA 才能读写剪贴板）：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File copy-code.ps1 -Confirm -HostHwnd 123456
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File copy-code.ps1 -Confirm -Pick

结果写入 out\ui\copycode_result.json（code / success / status / attempts / reason / anchorHint）。
不在房间页：预览跳过；-Confirm 明确失败，不点击。
#>
param(
    [Alias('Hwnd')]
    [string]$HostHwnd = '',
    [switch]$Confirm,
    [switch]$Pick,
    [string]$LogPath = ''
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\state.ps1')
. (Join-Path $PSScriptRoot 'lib\copycode.ps1')

$logFile = Start-V2Log -Tag 'copycode' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 复制邀请码启动；PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
Write-V2Log ("日志文件: {0}" -f $logFile)
if (-not $Confirm) { Write-V2Log '只读预览模式：不点击、不读/清/写剪贴板。加 -Confirm 才真实复制。' 'WARN' }
else { Write-V2Log '真实执行模式：会点击房间邀请码右侧复制图标并校验系统剪贴板。' 'WARN' }

$exitCode = 0
$result = $null
try {
    $dpi = Test-V2DpiGate
    if (-not $dpi.Ok) { throw $dpi.Message }
    Write-V2Log $dpi.Message 'OK'
    $hostId = 0
    if ($HostHwnd -ne '') {
        if ($HostHwnd -notmatch '^\d+$') { throw ("-HostHwnd 不是数字: {0}" -f $HostHwnd) }
        $hostId = [long]$HostHwnd
    }
    $win = $null
    if ($hostId -gt 0) {
        $win = Get-V2Window $hostId
    } else {
        $wins = @(Get-V2GameWindows)
        Write-V2Log ("当前可见游戏窗口 {0} 个：" -f $wins.Count)
        foreach ($w in $wins) { Write-V2Log ("  hwnd={0}  {1}  {2}x{3}  {4}" -f $w.Hwnd, $w.Browser, $w.W, $w.H, $w.Title) }
        if ($wins.Count -eq 1) {
            $win = $wins[0]; $hostId = [long]$win.Hwnd
            Write-V2Log ("只发现一个游戏窗口，按房主使用：hwnd={0}" -f $hostId) 'WARN'
        } elseif ($Confirm -or $Pick) {
            $win = Select-V2Window -Prompt '请选择【房主】窗口'
            $hostId = [long]$win.Hwnd
        } else {
            throw '请用 -HostHwnd 指定房主窗口 hwnd（或加 -Pick 点选）。'
        }
    }
    if ($null -eq $win) { $win = Get-V2Window $hostId }
    if (-not ($win.Title -like '*向僵尸开炮*' -or $win.Title -like '*向僵*开炮*')) {
        throw ("窗口标题不是《向僵尸开炮》: hwnd={0} title={1}" -f $hostId, $win.Title)
    }
    $win = Get-V2Window $hostId
    Write-V2Log ("房主窗口：hwnd={0} {1} @({2},{3}) {4}x{5}，标题={6}" -f $win.Hwnd, $win.Browser, $win.X, $win.Y, $win.W, $win.H, $win.Title) 'OK'
    if ($Confirm) { Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'running' -Note '开始复制邀请码：检查房间页并读取邀请码' }
    try {
        $result = Invoke-V2CopyInviteCode -Hwnd $hostId -Preview:(-not $Confirm)
    } catch {
        if ($Confirm) { Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'failed' -Note ([string]$_.Exception.Message) }
        throw
    }
    if ($null -eq $result) { throw '复制邀请码模块没有返回结果。' }
    if ($result.status -eq 'not_room') {
        if ($Confirm) { Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'failed' -Note ([string]$result.reason); $exitCode = 1; Write-V2Log ("失败：{0}" -f $result.reason) 'ERROR' }
        else { Write-V2Log ("只读预览：{0}；跳过，不点击。" -f $result.reason) 'WARN' }
    } elseif ($result.status -eq 'would_copy') {
        Write-V2Log ("只读预览：房间码={0}，复制图标和 OCR 都正常；真实执行会点击图标中间后校验剪贴板。" -f $result.code) 'OK'
    } elseif ($result.status -eq 'copied') {
        Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'done' -Note ("已复制邀请码 {0} 并校验剪贴板" -f $result.code)
        Write-V2Log ("真实复制成功：{0}" -f $result.code) 'OK'
    } else {
        if ($Confirm) { Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'failed' -Note ([string]$result.reason) }
        $exitCode = 1
        Write-V2Log ("失败：{0}" -f $result.reason) 'ERROR'
        if ($result.status -eq 'failed' -and $result.preview) { Write-V2Log '只读预览已经发现问题；请检查上面的锚点/OCR 提示。' 'WARN' }
    }
} catch {
    $exitCode = 1
    if ($Confirm) { try { Report-V2Step -Role 'host' -StepId 'copy_code' -Status 'failed' -Note ([string]$_.Exception.Message) } catch { } }
    if ($null -eq $result) {
        $result = [pscustomobject]@{
            hwnd = 0; preview = [bool](-not $Confirm); startedFrom = ''; initialLabel = ''
            success = $false; status = 'error'; code = ''; roomCode = ''; attempts = 0
            reason = [string]$_.Exception.Message; anchorHint = 'inviteCopyIcon（config\copycode.json / templates\copycode\invite_copy_icon.png）'
            iconSad = $null; iconNcc = $null
        }
    }
    Write-V2Log ("失败：{0}" -f $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
} finally {
    if ($null -ne $result) {
        try {
            $payload = [pscustomobject]@{
                updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
                module = 'copycode'
                hwnd = [long]$result.hwnd
                preview = [bool]$result.preview
                startedFrom = [string]$result.startedFrom
                initialLabel = [string]$result.initialLabel
                success = [bool]$result.success
                status = [string]$result.status
                code = [string]$result.code
                roomCode = [string]$result.roomCode
                attempts = [int]$result.attempts
                reason = [string]$result.reason
                anchorHint = [string]$result.anchorHint
                iconSad = $result.iconSad
                iconNcc = $result.iconNcc
            }
            Write-V2JsonAtomic -Path (Join-Path (Get-V2UiDir) 'copycode_result.json') -Data $payload
            Write-V2Log ("结果已写入 out\ui\copycode_result.json（status={0}，success={1}）" -f $payload.status, $payload.success)
        } catch { Write-V2Log ("写 copycode_result.json 失败（不影响结果）: {0}" -f $_.Exception.Message) 'WARN' }
    }
    Stop-V2OcrDaemon
}
exit $exitCode
