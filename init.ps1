#requires -Version 5.1
<#
刷环辅助 v2 · 初始化模块入口

默认只读预览；加 -Confirm 才真实执行。
支持只初始化一个窗口（另一个窗口完全不动）或同时初始化两个：
  -SingleRole both|host|guest   （默认 both）

只读预览：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -HostHwnd 123456 -GuestHwnd 789012
只初始化房主：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -Confirm -SingleRole host -HostHwnd 123456
只初始化从机：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -Confirm -SingleRole guest -GuestHwnd 789012
两个一起：
  powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -Confirm -Pick
只做健康检查：
  ... -HostHwnd ... -GuestHwnd ... -CheckOnly
只重新校准分辨率/位置（不 F5、不点游戏）：
  ... -Confirm -RecalibrateOnly -SingleRole both -HostHwnd ... -GuestHwnd ...
每个窗口成功初始化/健康检查通过后，会单独写 out\ui\init_<hwnd>.json（按窗口独立）。
#>
param(
    [string]$HostHwnd = '',
    [string]$GuestHwnd = '',
    [ValidateSet('both', 'host', 'guest')][string]$SingleRole = 'both',
    [switch]$Confirm,
    [switch]$Pick,
    [switch]$CheckOnly,
    [switch]$NoOcr,
    [switch]$RecalibrateOnly,
    [string]$LogPath = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\core.ps1')
. (Join-Path $PSScriptRoot 'lib\init-module.ps1')

$logFile = Start-V2Log -Tag 'init' -Path $LogPath
Write-V2Log ("刷环辅助 v2 · 初始化启动；PowerShell {0}；角色={1}" -f $PSVersionTable.PSVersion.ToString(), $SingleRole)
Write-V2Log ("日志文件: {0}" -f $logFile)
if (-not $Confirm) {
    Write-V2Log '只读预览模式：不发送 F5、不点击、不移动/缩放任何窗口。加 -Confirm 才真实执行。' 'WARN'
    if ($NoOcr) { Write-V2Log '已指定 -NoOcr：预览不做「全屏」按钮 OCR 兜底。' }
} else {
    if ($RecalibrateOnly) { Write-V2Log '真实执行模式：只重新校准固定分辨率/位置（不 F5、不点击游戏）。' 'WARN' }
    elseif ($SingleRole -eq 'both') { Write-V2Log '真实执行模式：初始化房主和从机两个窗口。' 'WARN' }
    else { Write-V2Log ("真实执行模式：只初始化 {0} 窗口，另一个窗口完全不动。" -f $SingleRole) 'WARN' }
    if ($NoOcr -and -not $RecalibrateOnly) { throw '-Confirm 初始化模式必须使用 OCR 找「全屏」按钮，不能与 -NoOcr 同用。' }
}

$exitCode = 0
try {
    $dpi = Test-V2DpiGate
    if (-not $dpi.Ok) { throw $dpi.Message }
    Write-V2Log $dpi.Message 'OK'

    $needHost = ($SingleRole -eq 'both' -or $SingleRole -eq 'host')
    $needGuest = ($SingleRole -eq 'both' -or $SingleRole -eq 'guest')

    $hostId = 0; $guestId = 0
    if ($HostHwnd -ne '') {
        if ($HostHwnd -notmatch '^\d+$') { throw ("-HostHwnd 不是数字: {0}" -f $HostHwnd) }
        $hostId = [long]$HostHwnd
    }
    if ($GuestHwnd -ne '') {
        if ($GuestHwnd -notmatch '^\d+$') { throw ("-GuestHwnd 不是数字: {0}" -f $GuestHwnd) }
        $guestId = [long]$GuestHwnd
    }

    $gameWindows = @(Get-V2GameWindows)
    if ($gameWindows.Count -gt 0) {
        Write-V2Log ("当前可见游戏窗口 {0} 个：" -f $gameWindows.Count)
        foreach ($gw in $gameWindows) { Write-V2Log ("  hwnd={0}  {1}  {2}x{3}  {4}" -f $gw.Hwnd, $gw.Browser, $gw.W, $gw.H, $gw.Title) }
    } else {
        Write-V2Log '当前没有检测到标题含「向僵尸开炮」的浏览器窗口。' 'WARN'
    }

    $hostWin = $null; $guestWin = $null
    if ($hostId -gt 0) { $hostWin = Get-V2Window $hostId }
    if ($guestId -gt 0) { $guestWin = Get-V2Window $guestId }

    if (-not $Confirm -and -not $Pick) {
        # 只读预览：可自动按窗口枚举顺序填充（仅预览用，真实执行必须 -Pick 或显式 hwnd）
        if ($needHost -and $null -eq $hostWin -and $gameWindows.Count -ge 1) {
            $hostWin = if ($gameWindows.Count -eq 1) { $gameWindows[0] } else { $gameWindows[0] }
            $hostId = [long]$hostWin.Hwnd
        }
        if ($needGuest -and $null -eq $guestWin -and $gameWindows.Count -ge 2) {
            $guestWin = $gameWindows[1]; $guestId = [long]$guestWin.Hwnd
        } elseif ($needGuest -and $null -eq $guestWin -and $gameWindows.Count -eq 1 -and $SingleRole -eq 'guest') {
            $guestWin = $gameWindows[0]; $guestId = [long]$guestWin.Hwnd
        }
        if (-not $needHost -and $null -eq $hostWin -and $hostId -gt 0) { $hostWin = Get-V2Window $hostId }
        if (-not $needGuest -and $null -eq $guestWin -and $guestId -gt 0) { $guestWin = Get-V2Window $guestId }
        if ($SingleRole -eq 'both' -and ($null -eq $hostWin -or $null -eq $guestWin)) {
            throw '预览自动绑定需要两个游戏窗口；请打开两个窗口，或用 -Pick / -HostHwnd / -GuestHwnd 指定。'
        }
        if ($SingleRole -ne 'both' -and ($null -eq $hostWin -and $needHost -or $null -eq $guestWin -and $needGuest)) {
            throw '预览没找到需要的游戏窗口；请用 -HostHwnd / -GuestHwnd 指定，或加 -Pick 点选。'
        }
    } else {
        $useClickPick = $Confirm -or $Pick
        if ($needHost -and $null -eq $hostWin -and $useClickPick) {
            $hostWin = Select-V2Window -Prompt '请选择【房主】窗口' -Exclude $guestId
            $hostId = [long]$hostWin.Hwnd
        }
        if ($needGuest -and $null -eq $guestWin -and $useClickPick) {
            $guestWin = Select-V2Window -Prompt '请选择【从机】窗口' -Exclude $hostId
            $guestId = [long]$guestWin.Hwnd
        }
    }

    if ($needHost -and $null -eq $hostWin) { throw '还没有选定房主窗口。' }
    if ($needGuest -and $null -eq $guestWin) { throw '还没有选定从机窗口。' }
    if ($null -ne $hostWin -and $null -ne $guestWin -and [long]$hostWin.Hwnd -eq [long]$guestWin.Hwnd) { throw '房主和从机不能是同一个窗口。' }
    foreach ($role in @('host', 'guest')) {
        $w = if ($role -eq 'host') { $hostWin } else { $guestWin }
        $needed = if ($role -eq 'host') { $needHost } else { $needGuest }
        if (-not $needed) { continue }
        if (-not ($w.Title -like '*向僵尸开炮*' -or $w.Title -like '*向僵*开炮*')) {
            throw ("{0}窗口标题不是《向僵尸开炮》: hwnd={1} title={2}" -f $role, $w.Hwnd, $w.Title)
        }
        if ($role -eq 'host') { $hostWin = Get-V2Window ([long]$w.Hwnd) } else { $guestWin = Get-V2Window ([long]$w.Hwnd) }
    }
    $roleNames = @(); if ($needHost) { $roleNames += '房主' }; if ($needGuest) { $roleNames += '从机' }
    $bindParts = @()
    if ($needHost) { $bindParts += ("房主 hwnd={0}（{1}）" -f $hostWin.Hwnd, $hostWin.Browser) }
    if ($needGuest) { $bindParts += ("从机 hwnd={0}（{1}）" -f $guestWin.Hwnd, $guestWin.Browser) }
    Write-V2Log ("绑定：" + ($bindParts -join '，') + ("；本次只处理：" + ($roleNames -join '、'))) 'OK'

    # ---------- 只读预览 ----------
    if (-not $Confirm) {
        $layout = Get-V2LayoutModel
        Write-V2Log ("目标布局：{0}x{1}，房主 @({2},{3})，从机 @({4},{5})，间隔 {6}px{7}" -f $layout.TargetW, $layout.TargetH, $layout.HostX, $layout.HostY, $layout.GuestX, $layout.GuestY, $layout.Gap, $(if ($layout.Scaled) { '（屏幕放不下，会按比例缩小）' } else { '' }))
        foreach ($role in @('host', 'guest')) {
            $w = if ($role -eq 'host') { $hostWin } else { $guestWin }
            $needed = if ($role -eq 'host') { $needHost } else { $needGuest }
            if (-not $needed -or $null -eq $w) { continue }
            $roleLabel = if ($role -eq 'host') { '房主' } else { '从机' }
            $w = Get-V2Window ([long]$w.Hwnd)
            Write-V2Log ("预览 {0}: hwnd={1} {2} @({3},{4}) {5}x{6}，标题={7}" -f $roleLabel, $w.Hwnd, $w.Browser, $w.X, $w.Y, $w.W, $w.H, $w.Title)
            if (-not $CheckOnly -and -not $RecalibrateOnly) {
                try {
                    $grabInfo = Get-V2WindowSummary -Win $w
                    Write-V2Log ("  像素检查（当前画面）: 加载特征={0}，主界面就绪(无压暗)={1}，底栏亮度={2}" -f $grabInfo.Loaded, $grabInfo.Ready, $(if ($grabInfo.Profile) { $grabInfo.Profile.NavLuma } else { 'n/a' }))
                } catch { Write-V2Log ("  预览抓图/像素检查失败: {0}" -f $_.Exception.Message) 'WARN' }
            }
            $allowOcr = -not $NoOcr
            try {
                $h = Get-V2HealthState -Hwnd ([long]$w.Hwnd) -AllowOcr:$allowOcr
                Write-V2Log ("  健康检查预览: 分辨率是否固定={0}，右上角={1}（来源:{2}）" -f $h.SizeOk, $h.Mode, $h.ModeSource)
                if ($h.Mode -eq 'pageMode') { Write-V2Log '  → 真实执行/健康检查会点击网页内「全屏」按钮' }
                elseif ($h.Mode -eq 'gameFullscreen' -and $h.SizeOk) { Write-V2Log '  → 真实执行会跳过全屏点击；仍会按初始化流程 F5/固定窗口/点击战斗×5' }
                elseif ($h.Mode -eq 'unknown') { Write-V2Log '  → 真实执行会把该窗口当作需要重新初始化' 'WARN' }
            } catch { Write-V2Log ("  健康检查预览失败: {0}" -f $_.Exception.Message) 'WARN' }
        }
        if ($RecalibrateOnly) {
            Write-V2Log '预览（-RecalibrateOnly）：真实执行时只把这些窗口固定到 740x1308 并排位置；不 F5、不点游戏。'
        } elseif ($CheckOnly) {
            Write-V2Log '预览（-CheckOnly）：只读，未做任何修复。'
        } else {
            Write-V2Log '预览：真实执行时每个需要处理的窗口会做 F5 → 最大化 → 找/点网页「全屏」→ 固定为 740x1308 并排 → 像素等加载 → 底栏「战斗」×5 → 像素确认就绪，最后做健康检查。'
            Write-V2Log '预览未点击游戏、未发送 F5、未移动/缩放窗口；预览抓图不会把窗口置前，被其他窗口遮挡时像素结果可能不准。'
        }
        Write-V2Log '只读预览完成。' 'OK'
    } else {
        # ---------- 真实执行 ----------
        if ($RecalibrateOnly) {
            Write-V2Log '只重新校准分辨率/位置（不 F5、不点游戏）…' 'STEP'
            foreach ($role in @('host', 'guest')) {
                $w = if ($role -eq 'host') { $hostWin } else { $guestWin }
                $needed = if ($role -eq 'host') { $needHost } else { $needGuest }
                if ($needed -and $null -ne $w) {
                    [void](Set-V2WindowFixed -Hwnd ([long]$w.Hwnd) -Role $role)
                    try {
                        $mode = Sync-V2CaptureMode -Hwnd ([long]$w.Hwnd)
                        Write-V2Log ("{0} 窗口重新校准后识别模式={1}（canvas=按真实游戏画布归一化；raw=整窗）" -f $role, $mode)
                    } catch { Write-V2Log ("{0} 识别模式同步失败（不影响校准）：{1}" -f $role, $_.Exception.Message) 'WARN' }
                }
            }
            Write-V2Log '重新校准完成。' 'OK'
        } elseif ($CheckOnly) {
            Write-V2Log '只做健康检查与按规则修复（不 F5，除非健康检查发现异常需要重新初始化该窗口）。' 'STEP'
            if ($SingleRole -eq 'both') {
                [void](Invoke-V2InitRoleFlow -Hwnd ([long]$hostWin.Hwnd) -Role 'host' -OnlyHealth)
                [void](Invoke-V2InitRoleFlow -Hwnd ([long]$guestWin.Hwnd) -Role 'guest' -OnlyHealth)
            } else {
                $role = $SingleRole
                $w = if ($role -eq 'host') { $hostWin } else { $guestWin }
                [void](Invoke-V2InitRoleFlow -Hwnd ([long]$w.Hwnd) -Role $role -OnlyHealth)
            }
            Write-V2Log '健康检查完成。' 'OK'
        } else {
            if ($SingleRole -eq 'both') {
                Initialize-V2All -HostHwnd ([long]$hostWin.Hwnd) -GuestHwnd ([long]$guestWin.Hwnd)
            } else {
                $role = $SingleRole
                $w = if ($role -eq 'host') { $hostWin } else { $guestWin }
                Write-V2Log ("只初始化 {0} 窗口（hwnd={1}），另一个窗口不做任何操作。" -f $role, $w.Hwnd) 'STEP'
                Invoke-V2InitRoleFlow -Hwnd ([long]$w.Hwnd) -Role $role
            }
            Write-V2Log '全部完成：本次处理的窗口已初始化并通过健康检查。' 'OK'
        }
    }
} catch {
    $exitCode = 1
    Write-V2Log ("失败：{0}" -f $_.Exception.Message) 'ERROR'
    if ($_.ScriptStackTrace) { Write-V2Log ("调用栈: {0}" -f $_.ScriptStackTrace) 'ERROR' }
} finally {
    Stop-V2OcrDaemon
}
exit $exitCode
