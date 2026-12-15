# ============================================================
# v2 / unblock.ps1
# 独立「解卡/解挡」模块：页面被对话框挡住时：
#   1) 先用独立巡检 OCR 判断 network / kicked；
#      network -> 按初始化流程复位两窗；kicked -> 返回停止信号（调用方整个循环停止）。
#   2) 都不是时，检查底栏七宫格：
#      能看到 -> 按初始化最后的「底栏战斗」位置连点一批（5 次）关弹窗；
#      看不到 -> 对当前被挡窗口走完整初始化流程（F5/全屏/固定窗口/等加载/战斗×5/确认主界面）。
#   3) 处理后等待弹窗消失；仍被挡则返回 still_blocked，调用方停止。
# 默认只读预览；-Confirm（或以 -Preview:$false 调用）才真正点击/初始化。
# 依赖 core.ps1 + state.ps1 + init 配置 + init-module.ps1；健康巡检依赖 health.ps1。
# ============================================================
. (Join-Path $PSScriptRoot 'init-module.ps1')
$script:V2UnblockExcludedDialogs = @('network', 'kicked', 'teamInviteHost', 'teamInviteGuest')

function Test-V2UnblockBlockedState {
    param($State)
    if ($null -eq $State) { return $false }
    if ([string]$State.code -ne 'dialog') { return $false }
    if ($script:V2UnblockExcludedDialogs -contains [string]$State.dialog) { return $false }
    return $true
}

function Get-V2UnblockPlan {
    param(
        [string]$Health = 'ok',
        [bool]$HostBlocked = $false,
        [bool]$GuestBlocked = $false,
        [bool]$HostBottomBar = $false,
        [bool]$GuestBottomBar = $false
    )
    $actions = @()
    if ($Health -eq 'kicked') { return [pscustomobject]@{ Actions = @('stop_loop'); Stop = $true; Network = $false; Kicked = $true } }
    if ($Health -eq 'network') { return [pscustomobject]@{ Actions = @('init_both'); Stop = $false; Network = $true; Kicked = $false } }
    if ($HostBlocked) {
        if ($HostBottomBar) { $actions += 'battle5_host' } else { $actions += 'init_host' }
    }
    if ($GuestBlocked) {
        if ($GuestBottomBar) { $actions += 'battle5_guest' } else { $actions += 'init_guest' }
    }
    return [pscustomobject]@{ Actions = @($actions); Stop = $false; Network = $false; Kicked = $false }
}

function Test-V2UnblockBottomBarFromBitmap {
    param($Bitmap)
    try {
        $cfg = Get-V2InitConfig
        $prof = Get-V2PixelProfile -Bitmap $Bitmap
        return ([int]$prof.NavNccHits -ge [int]$cfg.pixels.loadedNavMinHits)
    } catch { return $false }
}

function Get-V2UnblockStates {
    param([long]$HostHwnd, [long]$GuestHwnd)
    $hs = $null; $gs = $null
    try { $hs = Get-V2PageState -Hwnd $HostHwnd -AllowOcr } catch { }
    try { $gs = Get-V2PageState -Hwnd $GuestHwnd -AllowOcr } catch { }
    return [pscustomobject]@{ Host = $hs; Guest = $gs }
}

function Invoke-V2UnblockInitializeBoth {
    param([long]$HostHwnd, [long]$GuestHwnd)
    Write-V2Log '解卡：按初始化流程复位两窗（F5/最大化/网页全屏/固定窗口/等加载/连点战斗×5/像素确认主界面）…' 'STEP'
    [void](Initialize-V2All -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd)
}

function Invoke-V2UnblockInitializeOne {
    param([long]$Hwnd, [string]$Role, [string]$RoleLabel)
    Write-V2Log ("解卡：按初始化流程复位{0}窗口（hwnd={1}；F5/最大化/网页全屏/固定窗口/等加载/连点战斗×5/像素确认主界面）…" -f $RoleLabel, $Hwnd) 'STEP'
    [void](Invoke-V2InitRoleFlow -Hwnd $Hwnd -Role $Role)
}

function Invoke-V2UnblockBattleClicks {
    param([long]$Hwnd, [string]$Role)
    $cfg = Get-V2InitConfig
    $win = Get-V2Window $Hwnd
    $pt = Get-V2FightAnchorPoint -Win $win
    $count = [int]$cfg.timing.clickBatchCount
    Write-V2Log ("解卡：{0}窗口底栏可见，对底栏「战斗」位置 ({1},{2}) 连点 {3} 次（关弹窗）。" -f $Role, $pt.LocalX, $pt.LocalY, $count) 'STEP'
    for ($i = 1; $i -le $count; $i++) {
        Invoke-V2Click -Hwnd $Hwnd -ScreenX $pt.X -ScreenY $pt.Y -Label ("解卡 {0} 底栏战斗 {1}/{2}" -f $Role, $i, $count)
        Start-Sleep -Milliseconds ([int]$cfg.timing.clickIntervalMs)
    }
    Start-Sleep -Milliseconds ([int]$cfg.timing.afterClickBatchMs)
}

function Wait-V2UnblockCleared {
    param([long]$HostHwnd, [long]$GuestHwnd, [int]$TimeoutMs, [int]$PollMs)
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    $last = $null
    while ((Get-Date) -lt $deadline) {
        $last = Get-V2UnblockStates -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
        $hb = ($null -ne $last.Host -and (Test-V2UnblockBlockedState -State $last.Host))
        $gb = ($null -ne $last.Guest -and (Test-V2UnblockBlockedState -State $last.Guest))
        if (-not $hb -and -not $gb) { return [pscustomobject]@{ Cleared = $true; HostBlocked = $false; GuestBlocked = $false; States = $last } }
        Start-Sleep -Milliseconds $PollMs
    }
    $hb = ($null -ne $last -and $null -ne $last.Host -and (Test-V2UnblockBlockedState -State $last.Host))
    $gb = ($null -ne $last -and $null -ne $last.Guest -and (Test-V2UnblockBlockedState -State $last.Guest))
    return [pscustomobject]@{ Cleared = $false; HostBlocked = $hb; GuestBlocked = $gb; States = $last }
}

function Invoke-V2Unblock {
    param([long]$HostHwnd, [long]$GuestHwnd, [switch]$Preview)
    if ($null -eq (Get-Command 'Get-V2HealthPair' -ErrorAction SilentlyContinue)) { throw '缺少 lib\health.ps1，无法先做掉线/异地登录巡检。' }
    $result = [pscustomobject]@{
        hostHwnd = $HostHwnd; guestHwnd = $GuestHwnd; preview = [bool]$Preview
        success = $false; status = ''; reason = ''
        health = ''; hostHealth = ''; guestHealth = ''
        hostBlocked = $false; guestBlocked = $false
        hostDialog = ''; guestDialog = ''
        hostBottomBar = $false; guestBottomBar = $false
        actions = @(); initBothDone = $false; initHostDone = $false; initGuestDone = $false
        hostBlockedAfter = $false; guestBlockedAfter = $false
        currentHostCode = ''; currentHostLabel = ''
        currentGuestCode = ''; currentGuestLabel = ''
        updatedAt = ''
    }
    try {
        $pair = Get-V2HealthPair -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
        $result.health = [string]$pair.Health
        $result.hostHealth = [string]$pair.Host.Health
        $result.guestHealth = [string]$pair.Guest.Health

        if ($pair.Health -eq 'kicked') {
            $result.status = 'kicked_stop'
            $result.reason = '巡检发现异地登录弹窗：整个循环应立刻停止。'
            $result.actions = @('stop_loop')
            if (-not $Preview) { Write-V2Log $result.reason 'ERROR' }
            else { Write-V2Log ('只读预览：' + $result.reason) 'WARN' }
            return $result
        }

        if ($pair.Health -eq 'network') {
            $result.actions = @('init_both')
            if ($Preview) {
                $result.status = 'would_init_both'
                $result.reason = '巡检发现掉线弹窗：真实执行会按初始化流程复位两个窗口。'
                Write-V2Log ('只读预览：' + $result.reason) 'WARN'
                return $result
            }
            [void](Invoke-V2UnblockInitializeBoth -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd)
            $result.initBothDone = $true
            $result.initHostDone = $true; $result.initGuestDone = $true
            $result.success = $true
            $result.status = 'network_reset'
            $result.reason = '巡检发现掉线弹窗：两个窗口已按初始化流程复位（内部 F5/全屏/固定窗口/等加载/主界面就绪；调用方可以从建房重新开始）。'
            Write-V2Log $result.reason 'OK'
            return $result
        }

        $st = Get-V2UnblockStates -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd
        $result.hostBlocked = ($null -ne $st.Host -and (Test-V2UnblockBlockedState -State $st.Host))
        $result.guestBlocked = ($null -ne $st.Guest -and (Test-V2UnblockBlockedState -State $st.Guest))
        if ($null -ne $st.Host) { $result.currentHostCode = [string]$st.Host.code; $result.currentHostLabel = [string]$st.Host.label; $result.hostDialog = [string]$st.Host.dialog }
        if ($null -ne $st.Guest) { $result.currentGuestCode = [string]$st.Guest.code; $result.currentGuestLabel = [string]$st.Guest.label; $result.guestDialog = [string]$st.Guest.dialog }

        if ($result.hostBlocked) {
            $grab = Invoke-V2Grab (Get-V2Window $HostHwnd)
            try { $result.hostBottomBar = Test-V2UnblockBottomBarFromBitmap -Bitmap $grab.Bitmap } finally { $grab.Bitmap.Dispose() }
        }
        if ($result.guestBlocked) {
            $grab = Invoke-V2Grab (Get-V2Window $GuestHwnd)
            try { $result.guestBottomBar = Test-V2UnblockBottomBarFromBitmap -Bitmap $grab.Bitmap } finally { $grab.Bitmap.Dispose() }
        }

        $plan = Get-V2UnblockPlan -Health 'ok' -HostBlocked $result.hostBlocked -GuestBlocked $result.guestBlocked -HostBottomBar $result.hostBottomBar -GuestBottomBar $result.guestBottomBar
        $result.actions = @($plan.Actions)
        if (-not $result.hostBlocked -and -not $result.guestBlocked) {
            $result.success = $true
            $result.status = 'not_blocked'
            $result.reason = '两个窗口都没有被对话框挡住，不需要解卡。'
            if (-not $Preview) { Write-V2Log $result.reason 'OK' }
            else { Write-V2Log ('只读预览：' + $result.reason) 'OK' }
            return $result
        }

        if ($Preview) {
            $result.status = 'would_unblock'
            $result.reason = ('预览：计划动作=' + (@($result.actions) -join ','))
            Write-V2Log ("只读预览：房主被挡={0}（底栏={1}，{2}），从机被挡={3}（底栏={4}，{5}）；计划={6}；未点击、未初始化。" -f $result.hostBlocked, $result.hostBottomBar, $result.hostDialog, $result.guestBlocked, $result.guestBottomBar, $result.guestDialog, (@($result.actions) -join ',')) 'WARN'
            return $result
        }

        if ($result.hostBlocked -and $result.hostBottomBar) { Invoke-V2UnblockBattleClicks -Hwnd $HostHwnd -Role '房主' }
        if ($result.hostBlocked -and -not $result.hostBottomBar) {
            [void](Invoke-V2UnblockInitializeOne -Hwnd $HostHwnd -Role 'host' -RoleLabel '房主')
            $result.initHostDone = $true
        }
        if ($result.guestBlocked -and $result.guestBottomBar) { Invoke-V2UnblockBattleClicks -Hwnd $GuestHwnd -Role '从机' }
        if ($result.guestBlocked -and -not $result.guestBottomBar) {
            [void](Invoke-V2UnblockInitializeOne -Hwnd $GuestHwnd -Role 'guest' -RoleLabel '从机')
            $result.initGuestDone = $true
        }

        $cleared = Wait-V2UnblockCleared -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd -TimeoutMs 15000 -PollMs 500
        $result.hostBlockedAfter = [bool]$cleared.HostBlocked
        $result.guestBlockedAfter = [bool]$cleared.GuestBlocked
        if ($null -ne $cleared.States) {
            if ($null -ne $cleared.States.Host) { $result.currentHostCode = [string]$cleared.States.Host.code; $result.currentHostLabel = [string]$cleared.States.Host.label }
            if ($null -ne $cleared.States.Guest) { $result.currentGuestCode = [string]$cleared.States.Guest.code; $result.currentGuestLabel = [string]$cleared.States.Guest.label }
        }
        if (-not $cleared.Cleared) {
            $result.success = $false
            $result.status = 'still_blocked'
            $result.reason = ("解卡动作（{0}）后仍有窗口被对话框挡住：房主={1}，从机={2}。" -f (@($result.actions) -join ','), $result.hostBlockedAfter, $result.guestBlockedAfter)
            Write-V2Log $result.reason 'ERROR'
            return $result
        }
        $result.success = $true
        $result.status = 'resolved'
        $result.reason = ("解卡完成（{0}）；处理后不再被对话框挡住。" -f (@($result.actions) -join ','))
        Write-V2Log $result.reason 'OK'
        return $result
    } catch {
        $result.success = $false
        $result.status = 'error'
        $result.reason = [string]$_.Exception.Message
        try { Write-V2Log ("解卡失败：{0}" -f $result.reason) 'ERROR' } catch { }
        return $result
    } finally {
        $result.updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
}
