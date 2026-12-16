# ============================================================
# v2 / core.ps1
# 公共底层：配置、毫秒日志、窗口几何、OCR daemon、像素模板/点击等。
# 不包含任何业务流程；流程在 init-module.ps1 / state.ps1 / room.ps1。
# ============================================================
$ErrorActionPreference = 'Stop'

$script:V2Root       = Split-Path -Parent $PSScriptRoot
$script:V2ConfigDir  = Join-Path $script:V2Root 'config'
$script:V2OutDir     = Join-Path $script:V2Root 'out'
$script:V2TplDir     = Join-Path $script:V2ConfigDir 'templates'
$script:V2OcrDir     = Join-Path $script:V2OutDir 'ocr'
$script:V2LogDir     = Join-Path $script:V2OutDir 'logs'
$script:V2LogFile    = $null
$script:V2Settings   = $null
$script:V2InitConfig = $null
$script:V2SettingsSig = ''
$script:V2InitConfigSig = ''
$script:V2OcrProc    = $null
$script:V2TplCache   = @{}
$script:V2RankLoaded = $false
$script:V2CaptureModeCache = @{}

foreach ($d in @($script:V2OutDir, $script:V2OcrDir, $script:V2LogDir)) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
}

# ---------------- 配置 ----------------
function Get-V2Settings {
    $p = Join-Path $script:V2ConfigDir 'settings.json'
    if (-not (Test-Path -LiteralPath $p)) { throw "找不到配置: $p" }
    $sig = Get-V2FileSignature -Path $p
    if ($null -eq $script:V2Settings -or $script:V2SettingsSig -ne $sig) {
        $script:V2Settings = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        $script:V2SettingsSig = $sig
    }
    return $script:V2Settings
}

function Get-V2InitConfig {
    $p = Join-Path $script:V2ConfigDir 'init.json'
    if (-not (Test-Path -LiteralPath $p)) { throw "找不到配置: $p" }
    $sig = Get-V2FileSignature -Path $p
    if ($null -eq $script:V2InitConfig -or $script:V2InitConfigSig -ne $sig) {
        $script:V2InitConfig = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        $script:V2InitConfigSig = $sig
    }
    return $script:V2InitConfig
}

# ---------------- 可选插件（分辨率支持等） ----------------
function Get-V2ResolutionPlugins {
    # 扫描 <root>\plugins\<名称>\plugin.json；插件提供 supportedResolutions 即生效，删除插件目录即停用。
    param([string]$Root = $script:V2Root)
    $out = @()
    $pdir = Join-Path $Root 'plugins'
    if (-not (Test-Path -LiteralPath $pdir)) { return @() }
    foreach ($d in @(Get-ChildItem -LiteralPath $pdir -Directory -Force -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $mf = Join-Path $d.FullName 'plugin.json'
        if (-not (Test-Path -LiteralPath $mf)) { continue }
        try {
            $j = Get-Content -Raw -Encoding UTF8 -LiteralPath $mf | ConvertFrom-Json
            $res = @()
            if ($null -ne $j -and $null -ne $j.PSObject.Properties['supportedResolutions']) {
                foreach ($r in @($j.supportedResolutions)) {
                    $s = ([string]$r).Trim().ToLowerInvariant()
                    if ($s -match '^\d+x\d+$' -and $res -notcontains $s) { $res += $s }
                }
            }
            if ($res.Count -gt 0) {
                $out += [pscustomobject]@{
                    Id = [string]$j.id; Name = [string]$j.name; Folder = [string]$d.Name
                    Path = [string]$d.FullName; SupportedResolutions = @($res)
                }
            }
        } catch { }
    }
    return @($out)
}

function Get-V2SupportedScreenResolutions {
    param([string]$Root = $script:V2Root)
    $list = New-Object System.Collections.ArrayList
    [void]$list.Add('2560x1440')
    [void]$list.Add('2560x1600')
    foreach ($p in @(Get-V2ResolutionPlugins -Root $Root)) {
        foreach ($r in @($p.SupportedResolutions)) {
            if (-not $list.Contains($r)) { [void]$list.Add($r) }
        }
    }
    return @($list)
}

function Format-V2ResolutionList {
    param([string[]]$Resolutions)
    return ((@($Resolutions) | ForEach-Object { ([string]$_).ToLowerInvariant() -replace 'x', '×' }) -join '、')
}

function Resolve-V2Path([string]$p) {
    if ([IO.Path]::IsPathRooted($p)) { return $p }
    return (Join-Path $script:V2Root $p)
}

# ---------------- 文件/进程安全（无锁读图、原子写图、单实例、残留清理） ----------------
function Read-V2FileBytesShared {
    # 以共享方式读取整个文件后立即关闭句柄，不长期占用图片。
    param([Parameter(Mandatory = $true)][string]$Path)
    $fs = $null
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        $len = [int]$fs.Length
        $bytes = New-Object byte[] $len
        $off = 0
        while ($off -lt $len) {
            $n = $fs.Read($bytes, $off, $len - $off)
            if ($n -le 0) { break }
            $off += $n
        }
        if ($off -lt $len) {
            $trim = New-Object byte[] $off
            [Array]::Copy($bytes, $trim, $off)
            $bytes = $trim
        }
        return ,$bytes
    } finally {
        if ($null -ne $fs) { $fs.Dispose() }
    }
}

function Get-V2BitmapFromFile {
    # 读成内存位图（脱离文件/流），调用方用完 Dispose 即可；本进程不会锁住源文件。
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "找不到图片: $Path" }
    $bytes = Read-V2FileBytesShared -Path $Path
    $ms = New-Object System.IO.MemoryStream(, $bytes)
    try {
        $src = [System.Drawing.Bitmap]::FromStream($ms)
        try {
            $copy = New-Object System.Drawing.Bitmap($src.Width, $src.Height, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
            $g = [System.Drawing.Graphics]::FromImage($copy)
            try {
                $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
                $g.DrawImageUnscaled($src, 0, 0)
            } finally { $g.Dispose() }
            return $copy
        } finally {
            $src.Dispose()
        }
    } finally {
        $ms.Dispose()
    }
}

function Get-V2FileSignature {
    param([string]$Path)
    try {
        $fi = Get-Item -LiteralPath $Path -ErrorAction Stop
        return ('{0}|{1}|{2}' -f $fi.FullName, $fi.LastWriteTimeUtc.Ticks, $fi.Length)
    } catch {
        return ''
    }
}

function Remove-V2ItemWithRetry {
    # 删除文件/目录；被短暂占用时重试，避免残留旧 UI/子进程造成“删不掉”。
    param([Parameter(Mandatory = $true)][string]$Path, [int]$Retries = 8, [int]$DelayMs = 150)
    if (-not (Test-Path -LiteralPath $Path)) { return $true }
    for ($i = 0; $i -le $Retries; $i++) {
        try {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
            if (-not (Test-Path -LiteralPath $Path)) { return $true }
        } catch {
            if ($i -ge $Retries) { throw }
        }
        Start-Sleep -Milliseconds $DelayMs
    }
    return (-not (Test-Path -LiteralPath $Path))
}

function Get-V2ProcessCommandLine {
    param([int]$ProcessId)
    try {
        $p = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId={0}" -f $ProcessId) -ErrorAction Stop
        if ($null -ne $p) { return [string]$p.CommandLine }
    } catch { }
    return ''
}

$script:V2LeftoverScriptRegex = 'state-monitor\.ps1|auto-loop\.ps1|create-room\.ps1|copy-code\.ps1|join-room\.ps1|copy-join\.ps1|battle-round\.ps1|team-confirm\.ps1|team-battle\.ps1|swap-test\.ps1|init\.ps1|health\.ps1|unblock\.ps1|counter\.ps1'

function Get-V2ProcessesForRoot {
    # 找出属于本目录的 PowerShell 工作脚本进程 + OCR python 进程；不会返回本进程/已运行的 UI。
    param([string]$Root = $script:V2Root, [switch]$IncludeUi)
    $out = @()
    $fullRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $rootPattern = [regex]::Escape($fullRoot)
    $self = [int]$PID
    $all = @()
    try { $all = @(Get-CimInstance -ClassName Win32_Process -ErrorAction Stop) } catch { return @() }
    foreach ($p in $all) {
        $procId = [int]$p.ProcessId
        if ($procId -eq $self) { continue }
        $cl = [string]$p.CommandLine
        if (-not $cl) { continue }
        if ($cl -notmatch $rootPattern) { continue }
        $name = ([string]$p.Name).ToLowerInvariant()
        $isOcr = ($name -like 'python*') -and ($cl -match 'ocr_daemon\.py')
        $isWorker = (($name -like 'powershell*') -or ($name -like 'pwsh*')) -and ($cl -match '-File') -and ($cl -match $script:V2LeftoverScriptRegex)
        $isUi = $false
        if ($IncludeUi) {
            $isUi = (($name -like 'powershell*') -or ($name -like 'pwsh*')) -and ($cl -match '-File') -and ($cl -match 'ui\.ps1')
        }
        if (-not ($isOcr -or $isWorker -or $isUi)) { continue }
        $out += [pscustomobject]@{ ProcessId = $procId; Name = [string]$p.Name; CommandLine = $cl; IsOcr = $isOcr; IsUi = $isUi }
    }
    return @($out)
}

function Stop-V2ProcessTreeById {
    param([int]$ProcessId)
    if ($ProcessId -le 0 -or $ProcessId -eq [int]$PID) { return $false }
    try {
        $taskkill = Join-Path $env:SystemRoot 'System32\taskkill.exe'
        if (-not (Test-Path -LiteralPath $taskkill)) { $taskkill = 'taskkill.exe' }
        & $taskkill /PID $ProcessId /T /F 2>$null | Out-Null
        return $true
    } catch { return $false }
}

function Stop-V2LeftoverProcesses {
    # UI 启动时清理上次异常退出留下的监视器/任务 worker/OCR daemon，避免占住截图/模板文件。
    param([string]$Root = $script:V2Root)
    $killed = @()
    foreach ($p in @(Get-V2ProcessesForRoot -Root $Root)) {
        if (Stop-V2ProcessTreeById -ProcessId ([int]$p.ProcessId)) {
            $killed += [int]$p.ProcessId
        }
    }
    return @($killed)
}

function Enter-V2UiSingleInstance {
    # 返回 Mutex 对象表示已获得单实例锁；返回 $null 表示已有 UI 在运行。
    param([string]$Root = $script:V2Root)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = ''
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($Root).TrimEnd('\', '/').ToLowerInvariant())
        $hash = -join ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') })
    } finally { $sha.Dispose() }
    $name = 'Local\ShuahuanV2Ui_' + $hash.Substring(0, 16)
    $m = New-Object System.Threading.Mutex($false, $name)
    $got = $false
    try {
        $got = $m.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        $got = $true
    } catch {
        $got = $false
    }
    if (-not $got) { try { $m.Dispose() } catch { }; return $null }
    return $m
}

# ---------------- 日志（每行带毫秒时间戳） ----------------
function Start-V2Log {
    param([string]$Tag = 'init', [string]$Path = '')
    if (-not (Test-Path -LiteralPath $script:V2LogDir)) { New-Item -ItemType Directory -Force -Path $script:V2LogDir | Out-Null }
    if ($Path) {
        $dir = Split-Path -Parent $Path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        $script:V2LogFile = $Path
    } else {
        $script:V2LogFile = Join-Path $script:V2LogDir ($Tag + '_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.log')
    }
    return $script:V2LogFile
}

function Write-V2Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '[' + (Get-Date).ToString('HH:mm:ss.fff') + '] ' + $Message
    if ($null -ne $script:V2LogFile) {
        try { Add-Content -LiteralPath $script:V2LogFile -Value $line -Encoding UTF8 } catch { }
    }
    $color = 'Gray'
    if ($Level -eq 'OK') { $color = 'Green' }
    elseif ($Level -eq 'WARN') { $color = 'Yellow' }
    elseif ($Level -eq 'ERROR') { $color = 'Red' }
    elseif ($Level -eq 'STEP') { $color = 'Cyan' }
    Write-Host $line -ForegroundColor $color
}

# ---------------- 原生 Win32 + 像素比较（C#，一次编译） ----------------
function Initialize-V2Types {
    Add-Type -AssemblyName System.Drawing
    Add-Type -AssemblyName System.Windows.Forms
    $typeOk = $null -ne ([System.Management.Automation.PSTypeName]'V2Pix').Type
    if ($typeOk) { return }

    $src = @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

public static class V2Win32 {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }

    [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
    [DllImport("shcore.dll")] public static extern int GetProcessDpiAwareness(IntPtr hProcess, out int awareness);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT pt);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
    [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT pt);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hWnd, uint flags);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr hWnd, bool altTab);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hwnd, int attr, out RECT rect, int size);
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr hWnd, ref POINT pt);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);

    public static string Title(IntPtr h) {
        StringBuilder sb = new StringBuilder(512);
        GetWindowText(h, sb, sb.Capacity);
        return sb.ToString();
    }
    public static void Key(byte vk, byte scan) {
        keybd_event(vk, scan, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(45);
        keybd_event(vk, scan, 2, UIntPtr.Zero);
    }
    public static void CtrlV() {
        // VK_CONTROL=0x11, VK_V=0x56
        keybd_event(0x11, 0x1D, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        keybd_event(0x56, 0x2F, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        keybd_event(0x56, 0x2F, 2, UIntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        keybd_event(0x11, 0x1D, 2, UIntPtr.Zero);
    }
    public static void CtrlA() {
        // VK_CONTROL=0x11, VK_A=0x41
        keybd_event(0x11, 0x1D, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        keybd_event(0x41, 0x1E, 0, UIntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        keybd_event(0x41, 0x1E, 2, UIntPtr.Zero);
        System.Threading.Thread.Sleep(30);
        keybd_event(0x11, 0x1D, 2, UIntPtr.Zero);
    }
    public static RECT GetRect(IntPtr h) {
        RECT r;
        GetWindowRect(h, out r);
        return r;
    }
    public static bool FrameAvailable(IntPtr h, out RECT rect) {
        // DWMWA_EXTENDED_FRAME_BOUNDS = 9，返回不含透明边框/阴影的可见窗口范围。
        return DwmGetWindowAttribute(h, 9, out rect, Marshal.SizeOf(typeof(RECT))) == 0;
    }
    public static bool CoversMonitor(IntPtr h, int screenW, int screenH) {
        RECT r;
        if (!FrameAvailable(h, out r)) { r = GetRect(h); }
        int w = r.Right - r.Left; int hh = r.Bottom - r.Top;
        return (w >= screenW - 4 && hh >= screenH - 4);
    }
    // 找到浏览器真正的网页内容区域（排除标签栏/地址栏/侧边栏/下载栏等浏览器 UI）。
    // 以最大的可见渲染子窗口为准；返回屏幕坐标。
    public static bool FindRenderViewport(IntPtr root, string classRegex, out RECT rect) {
        RECT best = new RECT();
        long bestArea = 0;
        int bestRank = 0;
        RECT rootRect = GetRect(root);
        EnumWindowsProc cb = delegate(IntPtr h, IntPtr l) {
            try {
                if (!IsWindowVisible(h)) { return true; }
                StringBuilder sb = new StringBuilder(256);
                GetClassName(h, sb, sb.Capacity);
                string cn = sb.ToString();
                if (!System.Text.RegularExpressions.Regex.IsMatch(cn, classRegex, System.Text.RegularExpressions.RegexOptions.IgnoreCase)) { return true; }
                RECT r;
                if (!GetWindowRect(h, out r)) { return true; }
                long w = r.Right - r.Left; long hh = r.Bottom - r.Top;
                if (w < 50 || hh < 50) { return true; }
                if (r.Left < rootRect.Left - 2 || r.Top < rootRect.Top - 2 || r.Right > rootRect.Right + 2 || r.Bottom > rootRect.Bottom + 2) { return true; }
                long area = w * hh;
                // 优先真正的 RenderWidgetHost（网页内容），D3D 包装窗口只在没有时使用。
                int rank = System.Text.RegularExpressions.Regex.IsMatch(cn, "RenderWidgetHost", System.Text.RegularExpressions.RegexOptions.IgnoreCase) ? 2 : 1;
                if (rank > bestRank || (rank == bestRank && area > bestArea)) { bestRank = rank; bestArea = area; best = r; }
            } catch { }
            return true;
        };
        EnumChildWindows(root, cb, IntPtr.Zero);
        if (bestArea > 0) { rect = best; return true; }
        rect = new RECT();
        return false;
    }
    public static bool GetClientViewport(IntPtr root, out RECT rect) {
        RECT cr;
        if (!GetClientRect(root, out cr)) { rect = new RECT(); return false; }
        POINT p = new POINT();
        p.X = 0; p.Y = 0;
        if (!ClientToScreen(root, ref p)) { rect = new RECT(); return false; }
        rect = new RECT();
        rect.Left = p.X; rect.Top = p.Y;
        rect.Right = p.X + (cr.Right - cr.Left);
        rect.Bottom = p.Y + (cr.Bottom - cr.Top);
        return true;
    }
}

public static class V2Pix {
    private sealed class Img {
        public int W; public int H; public int Stride; public int Bpp; public byte[] Data;
    }

    private static Img Load(Bitmap b) {
        Bitmap src = b;
        Bitmap tmp = null;
        PixelFormat pf = b.PixelFormat;
        if (pf != PixelFormat.Format24bppRgb && pf != PixelFormat.Format32bppArgb &&
            pf != PixelFormat.Format32bppPArgb && pf != PixelFormat.Format32bppRgb) {
            tmp = new Bitmap(b.Width, b.Height, PixelFormat.Format24bppRgb);
            using (Graphics g = Graphics.FromImage(tmp)) { g.DrawImageUnscaled(b, 0, 0); }
            src = tmp;
            pf = tmp.PixelFormat;
        }
        int bpp = Image.GetPixelFormatSize(pf) / 8;
        BitmapData bd = src.LockBits(new Rectangle(0, 0, src.Width, src.Height), ImageLockMode.ReadOnly, pf);
        try {
            Img im = new Img();
            im.W = src.Width; im.H = src.Height; im.Bpp = bpp; im.Stride = src.Width * bpp;
            im.Data = new byte[im.Stride * im.H];
            int absStride = Math.Abs(bd.Stride);
            bool bottomUp = bd.Stride < 0;
            for (int y = 0; y < im.H; y++) {
                int srcRow = bottomUp ? (im.H - 1 - y) : y;
                IntPtr row = new IntPtr(bd.Scan0.ToInt64() + (long)srcRow * absStride);
                Marshal.Copy(row, im.Data, y * im.Stride, im.Stride);
            }
            return im;
        } finally {
            src.UnlockBits(bd);
            if (tmp != null) tmp.Dispose();
        }
    }

    // 返回: [bestSad, bestSadX, bestSadY, nccAtBestSad, bestNcc, bestNccX, bestNccY, sadAtBestNcc]
    // X/Y 为模板左上角（图像坐标）。SAD 归一化到 0..1；NCC 范围 -1..1。
    public static double[] FindBest(Bitmap target, Bitmap tpl, int cx, int cy, int radius) {
        Img a = Load(target);
        Img t = Load(tpl);
        if (t.W > a.W || t.H > a.H) return new double[] { 1, 0, 0, 0, -1, 0, 0, 1 };
        int x0 = Math.Max(0, cx - t.W / 2 - radius);
        int x1 = Math.Min(a.W - t.W, cx - t.W / 2 + radius);
        int y0 = Math.Max(0, cy - t.H / 2 - radius);
        int y1 = Math.Min(a.H - t.H, cy - t.H / 2 + radius);
        if (x1 < x0 || y1 < y0) return new double[] { 1, 0, 0, 0, -1, 0, 0, 1 };

        int n = t.W * t.H;
        double[] tg = new double[n];
        double tsum = 0; double tsum2 = 0;
        for (int ty = 0; ty < t.H; ty++) {
            for (int tx = 0; tx < t.W; tx++) {
                int ti = ty * t.Stride + tx * t.Bpp;
                double g = 0.299 * t.Data[ti + 2] + 0.587 * t.Data[ti + 1] + 0.114 * t.Data[ti];
                tg[ty * t.W + tx] = g; tsum += g; tsum2 += g * g;
            }
        }
        double tvar = tsum2 - tsum * tsum / n;

        double bestSad = 1e9, bestNcc = -2;
        double nccAtBestSad = -2, sadAtBestNcc = 1e9;
        int bsx = x0, bsy = y0, bnx = x0, bny = y0;
        for (int y = y0; y <= y1; y++) {
            for (int x = x0; x <= x1; x++) {
                long sad = 0; double cross = 0, psum = 0, psum2 = 0;
                int idx = 0;
                for (int ty = 0; ty < t.H; ty++) {
                    int ai = (y + ty) * a.Stride + x * a.Bpp;
                    for (int tx = 0; tx < t.W; tx++) {
                        int b = a.Data[ai]; int g = a.Data[ai + 1]; int r = a.Data[ai + 2];
                        int tb = t.Data[ty * t.Stride + tx * t.Bpp];
                        int tgc = t.Data[ty * t.Stride + tx * t.Bpp + 1];
                        int tr = t.Data[ty * t.Stride + tx * t.Bpp + 2];
                        sad += Math.Abs(r - tr) + Math.Abs(g - tgc) + Math.Abs(b - tb);
                        double p = 0.299 * r + 0.587 * g + 0.114 * b;
                        cross += p * tg[idx]; psum += p; psum2 += p * p;
                        ai += a.Bpp; idx++;
                    }
                }
                double sadN = (double)sad / (3.0 * n) / 255.0;
                double cov = cross - psum * tsum / n;
                double pvar = psum2 - psum * psum / n;
                double ncc = cov / Math.Sqrt(pvar * tvar + 1e-9);
                if (sadN < bestSad) { bestSad = sadN; bsx = x; bsy = y; nccAtBestSad = ncc; }
                if (ncc > bestNcc) { bestNcc = ncc; bnx = x; bny = y; sadAtBestNcc = sadN; }
            }
        }
        return new double[] { bestSad, bsx, bsy, nccAtBestSad, bestNcc, bnx, bny, sadAtBestNcc };
    }

    public static double MeanLuma(Bitmap b, int x, int y, int w, int h) {
        Img a = Load(b);
        int x0 = Math.Max(0, x); int y0 = Math.Max(0, y);
        int x1 = Math.Min(a.W, x + w); int y1 = Math.Min(a.H, y + h);
        if (x1 <= x0 || y1 <= y0) return 0;
        double sum = 0; long cnt = 0;
        for (int yy = y0; yy < y1; yy++) {
            int ai = yy * a.Stride + x0 * a.Bpp;
            for (int xx = x0; xx < x1; xx++) {
                sum += 0.299 * a.Data[ai + 2] + 0.587 * a.Data[ai + 1] + 0.114 * a.Data[ai];
                ai += a.Bpp; cnt++;
            }
        }
        return sum / Math.Max(1, cnt);
    }

    // 两张同尺寸截图的平均绝对像素差（0..255），采样间隔 step，用于“两个窗口都变了”的判定。
    public static double MeanAbsDiff(Bitmap a0, Bitmap b0, int step) {
        if (a0.Width != b0.Width || a0.Height != b0.Height) return 255.0;
        Img a = Load(a0);
        Img b = Load(b0);
        if (a.W != b.W || a.H != b.H) return 255.0;
        if (step < 1) step = 1;
        long sum = 0; long cnt = 0;
        for (int y = 0; y < a.H; y += step) {
            for (int x = 0; x < a.W; x += step) {
                int ai = y * a.Stride + x * a.Bpp;
                int bi = y * b.Stride + x * b.Bpp;
                sum += Math.Abs((int)a.Data[ai + 2] - (int)b.Data[bi + 2]);
                sum += Math.Abs((int)a.Data[ai + 1] - (int)b.Data[bi + 1]);
                sum += Math.Abs((int)a.Data[ai] - (int)b.Data[bi]);
                cnt += 3;
            }
        }
        return sum / (double)Math.Max(1, cnt);
    }
}
'@
    try {
        Add-Type -TypeDefinition $src -ReferencedAssemblies 'System.Drawing' -ErrorAction Stop
    } catch {
        Add-Type -TypeDefinition $src -ErrorAction Stop
    }
}

Initialize-V2Types

function Initialize-V2RankCore {
    if ($script:V2RankLoaded -and $null -ne ([System.Management.Automation.PSTypeName]'RankCore').Type) { return }
    $dll = Resolve-V2Path (Get-V2Settings).rankCoreDll
    if (-not (Test-Path -LiteralPath $dll)) { throw "找不到 RankCore.dll: $dll" }
    [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($dll))
    $script:V2RankLoaded = $true
}

# ---------------- 屏幕 / 布局 ----------------
function Get-V2LayoutModel {
    param($WorkingArea = $null)
    if ($null -eq $WorkingArea) { $WorkingArea = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea }
    $s = Get-V2Settings
    $tw = [int]$s.window.width
    $th = [int]$s.window.height
    $gap = [int]$s.window.gap
    $mx = [int]$s.window.marginX
    $my = [int]$s.window.marginY
    $maxH = [int]$WorkingArea.Height - $my * 2
    if ($maxH -lt 300) { throw ("可用屏幕高度太小（{0}）" -f $WorkingArea.Height) }
    $scaled = $false
    if ($th -gt $maxH) {
        $sc = $maxH / [double]$th
        $th = $maxH
        $tw = [int][Math]::Floor($tw * $sc)
        $scaled = $true
    }
    $maxW = [int][Math]::Floor(($WorkingArea.Width - $gap - $mx * 2) / 2)
    if ($tw -gt $maxW) {
        $sc = $maxW / [double]$tw
        $tw = $maxW
        $th = [int][Math]::Floor($th * $sc)
        $scaled = $true
    }
    $x0 = [int]$WorkingArea.X + $mx
    $y0 = [int]$WorkingArea.Y + $my
    return [pscustomobject]@{
        TargetW = $tw; TargetH = $th; Gap = $gap
        HostX = $x0; HostY = $y0
        GuestX = ($x0 + $tw + $gap); GuestY = $y0
        Scaled = $scaled
        RefW = [int]$s.window.width; RefH = [int]$s.window.height
    }
}

function Get-V2WindowReal {
    param([long]$Hwnd)
    Initialize-V2RankCore
    $h = [IntPtr]$Hwnd
    if (-not [V2Win32]::IsWindow($h)) { throw ("窗口不存在（hwnd={0}）" -f $Hwnd) }
    $raw = [V2Win32]::GetRect($h)
    $title = [V2Win32]::Title($h)
    $browser = '其他'
    if ($title -match 'Edge') { $browser = 'Edge' }
    elseif ($title -match 'Chrome') { $browser = 'Chrome' }
    elseif ($title -match 'Firefox') { $browser = 'Firefox' }
    $x = $raw.Left + 8; $y = $raw.Top
    $w = $raw.Right - $raw.Left - 16; $hh = $raw.Bottom - $raw.Top - 8
    # 优先用 DWM 的可见边框范围（最大化 / F11 / 正常窗口都准），避免透明边框偏移。
    try {
        $fr = New-Object V2Win32+RECT
        if ([V2Win32]::FrameAvailable($h, [ref]$fr)) {
            $fw = [int]($fr.Right - $fr.Left); $fh = [int]($fr.Bottom - $fr.Top)
            if ($fw -gt 50 -and $fh -gt 50) {
                $x = [int]$fr.Left; $y = [int]$fr.Top; $w = $fw; $hh = $fh
            }
        }
    } catch { }
    return [pscustomobject]@{
        Hwnd = $Hwnd; Title = $title; Browser = $browser
        X = [int]$x; Y = [int]$y; W = [int]$w; H = [int]$hh
        RawX = [int]$raw.Left; RawY = [int]$raw.Top
        RawW = [int]($raw.Right - $raw.Left); RawH = [int]($raw.Bottom - $raw.Top)
        IsZoomed = [bool][V2Win32]::IsZoomed($h)
    }
}

# ---------------- 浏览器网页内容区（真实游戏画布）几何 ----------------
function Get-V2ReferenceCanvas {
    $cfg = Get-V2InitConfig
    $left = [double]$cfg.canvas.left
    $top = [double]$cfg.canvas.top
    $width = [double]$cfg.canvas.width
    $aspect = [double]$cfg.canvas.aspect
    if ($width -le 0 -or $aspect -le 0) { throw 'config\init.json 的 canvas.width / canvas.aspect 无效。' }
    return [pscustomobject]@{
        Left = $left; Top = $top; Width = $width; Height = ($width / $aspect); Aspect = $aspect
        RefW = [double]$cfg.reference.width; RefH = [double]$cfg.reference.height
    }
}

function Get-V2ViewportClassRegex {
    $default = 'Chrome_RenderWidgetHostHWND|Intermediate D3D Window|RenderWidgetHost'
    try {
        $s = Get-V2Settings
        if ($s.window.PSObject.Properties['viewportClassRegex'] -and $s.window.viewportClassRegex) {
            return [string]$s.window.viewportClassRegex
        }
    } catch { }
    return $default
}

function Get-V2CanvasFitRect {
    # 游戏画布在网页内容区内保持固定宽高比、居中显示（类似 object-fit: contain）。
    param([double]$ViewportX, [double]$ViewportY, [double]$ViewportW, [double]$ViewportH, [double]$Aspect = 0.6)
    if ($ViewportW -le 0 -or $ViewportH -le 0 -or $Aspect -le 0) {
        return [pscustomobject]@{ X = 0; Y = 0; W = 0; H = 0 }
    }
    $w = $ViewportW; $h = $ViewportW / $Aspect
    if ($h -gt $ViewportH) { $h = $ViewportH; $w = $ViewportH * $Aspect }
    if ($w -gt $ViewportW) { $w = $ViewportW; $h = $w / $Aspect }
    $w = [Math]::Max(1.0, $w); $h = [Math]::Max(1.0, $h)
    $x = $ViewportX + ($ViewportW - $w) / 2.0
    $y = $ViewportY + ($ViewportH - $h) / 2.0
    return [pscustomobject]@{
        X = [int][Math]::Round($x); Y = [int][Math]::Round($y)
        W = [int][Math]::Round($w); H = [int][Math]::Round($h)
    }
}

function Measure-V2WindowViewport {
    # 返回浏览器真正的网页内容区域（屏幕坐标，排除标签栏/地址栏/侧边栏/底部栏等浏览器 UI）。
    param($Real)
    $vr = New-Object V2Win32+RECT
    $ok = $false
    try { $ok = [V2Win32]::FindRenderViewport([IntPtr]$Real.Hwnd, (Get-V2ViewportClassRegex), [ref]$vr) } catch { $ok = $false }
    if (-not $ok) { return $null }
    $w = [int]($vr.Right - $vr.Left); $h = [int]($vr.Bottom - $vr.Top)
    if ($w -lt 50 -or $h -lt 50) { return $null }
    return [pscustomobject]@{ X = [int]$vr.Left; Y = [int]$vr.Top; W = $w; H = $h; Source = 'child' }
}

function Get-V2WindowGeometry {
    # 由真实窗口算出：网页内容区 + 实际游戏画布 + 虚拟参考坐标（仍按 740x1308 参考帧）。
    param($Real)
    $vp = Measure-V2WindowViewport -Real $Real
    if ($null -eq $vp) {
        return [pscustomobject]@{ Ok = $false; Why = '未找到浏览器网页内容区域（仅支持 Edge/Chrome 的渲染子窗口）'; Viewport = $null; Canvas = $null; Capture = $null; Virtual = $null }
    }
    return (New-V2GeometryFromViewport -Viewport $vp -Reference (Get-V2ReferenceCanvas))
}

function New-V2GeometryFromViewport {
    # 纯计算（不访问窗口）：由网页内容区矩形 + 参考画布算出实际游戏画布和虚拟参考帧。
    param($Viewport, $Reference = $null)
    if ($null -eq $Reference) { $Reference = Get-V2ReferenceCanvas }
    $ref = $Reference
    $vp = $Viewport
    if ($null -eq $vp -or [int]$vp.W -lt 50 -or [int]$vp.H -lt 50) {
        return [pscustomobject]@{ Ok = $false; Why = '网页内容区域太小'; Viewport = $vp; Canvas = $null; Capture = $null; Virtual = $null }
    }
    $canvas = Get-V2CanvasFitRect -ViewportX $vp.X -ViewportY $vp.Y -ViewportW $vp.W -ViewportH $vp.H -Aspect $ref.Aspect
    if ($canvas.W -le 0 -or $canvas.H -le 0) {
        return [pscustomobject]@{ Ok = $false; Why = '网页内容区域太小'; Viewport = $vp; Canvas = $null; Capture = $null; Virtual = $null }
    }
    $scale = [double]$canvas.W / $ref.Width
    $virtW = [int][Math]::Round($ref.RefW * $scale)
    $virtH = [int][Math]::Round($ref.RefH * $scale)
    $destX = [int][Math]::Round($ref.Left * $scale)
    $destY = [int][Math]::Round($ref.Top * $scale)
    $capture = [pscustomobject]@{
        X = [int]$canvas.X; Y = [int]$canvas.Y; W = [int]$canvas.W; H = [int]$canvas.H
        DestX = $destX; DestY = $destY; DestW = [int]$canvas.W; DestH = [int]$canvas.H
        VirtualW = $virtW; VirtualH = $virtH
    }
    $virtual = [pscustomobject]@{ X = [int]($canvas.X - $destX); Y = [int]($canvas.Y - $destY); W = $virtW; H = $virtH }
    return [pscustomobject]@{
        Ok = $true; Why = ''; Viewport = $vp; Canvas = $canvas; Capture = $capture; Virtual = $virtual
        Scale = $scale; VirtualW = $virtW; VirtualH = $virtH; Reference = $ref
    }
}

function Get-V2GeomDir {
    $d = Join-Path $script:V2OutDir 'geom'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    return $d
}

function Get-V2CaptureModePath {
    param([long]$Hwnd)
    return (Join-Path (Get-V2GeomDir) ('capture_' + $Hwnd + '.json'))
}

function Get-V2WindowProcessId {
    param([long]$Hwnd)
    try {
        $p = [uint32]0
        [void][V2Win32]::GetWindowThreadProcessId([IntPtr]$Hwnd, [ref]$p)
        return [int]$p
    } catch { return 0 }
}

function Get-V2CaptureModeInfo {
    param([long]$Hwnd)
    $key = [string]$Hwnd
    $p = Get-V2CaptureModePath -Hwnd $Hwnd
    $sig = 'none'
    if (Test-Path -LiteralPath $p) {
        try { $sig = [string](Get-Item -LiteralPath $p -ErrorAction Stop).LastWriteTimeUtc.Ticks } catch { $sig = 'none' }
    }
    if ($script:V2CaptureModeCache.ContainsKey($key) -and $script:V2CaptureModeCache[$key].Sig -eq $sig) {
        return $script:V2CaptureModeCache[$key].Info
    }
    $info = [pscustomobject]@{ Mode = 'raw'; TargetW = 0; TargetH = 0 }
    if ($sig -ne 'none') {
        try {
            $d = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
            if ($null -ne $d -and [string]$d.mode -eq 'canvas') {
                # 同一个 hwnd 可能被新浏览器窗口复用：进程号变了就视为旧记录，按 raw 处理。
                $savedPid = 0
                if ($d.PSObject.Properties['pid']) { try { $savedPid = [int]$d.pid } catch { $savedPid = 0 } }
                $curPid = Get-V2WindowProcessId -Hwnd $Hwnd
                if ($savedPid -le 0 -or $curPid -eq 0 -or $savedPid -eq $curPid) {
                    $info = [pscustomobject]@{ Mode = 'canvas'; TargetW = [int]$d.targetW; TargetH = [int]$d.targetH }
                }
            }
        } catch { $info = [pscustomobject]@{ Mode = 'raw'; TargetW = 0; TargetH = 0 } }
    }
    $script:V2CaptureModeCache[$key] = [pscustomobject]@{ Sig = $sig; Info = $info }
    return $info
}

function Get-V2CaptureMode {
    param([long]$Hwnd)
    return [string](Get-V2CaptureModeInfo -Hwnd $Hwnd).Mode
}

function Set-V2CaptureMode {
    param([long]$Hwnd, [ValidateSet('canvas', 'raw')][string]$Mode, [int]$TargetW = 0, [int]$TargetH = 0)
    $p = Get-V2CaptureModePath -Hwnd $Hwnd
    $data = [pscustomobject]@{
        hwnd = [long]$Hwnd; pid = (Get-V2WindowProcessId -Hwnd $Hwnd); mode = $Mode; canvasAspect = (Get-V2ReferenceCanvas).Aspect
        targetW = [int]$TargetW; targetH = [int]$TargetH
        updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
    Write-V2JsonAtomic -Path $p -Data $data
    $sig = [string](Get-Item -LiteralPath $p).LastWriteTimeUtc.Ticks
    $info = [pscustomobject]@{ Mode = $Mode; TargetW = [int]$TargetW; TargetH = [int]$TargetH }
    $script:V2CaptureModeCache[[string]$Hwnd] = [pscustomobject]@{ Sig = $sig; Info = $info }
}

function New-V2CanvasWindowObject {
    param($Real, $Geo)
    $v = $Geo.Virtual
    return [pscustomobject]@{
        Hwnd = $Real.Hwnd; Title = $Real.Title; Browser = $Real.Browser
        X = [int]$v.X; Y = [int]$v.Y; W = [int]$v.W; H = [int]$v.H
        RawX = $Real.RawX; RawY = $Real.RawY; RawW = $Real.RawW; RawH = $Real.RawH
        IsZoomed = $Real.IsZoomed
        Mode = 'canvas'; RealX = $Real.X; RealY = $Real.Y; RealW = $Real.W; RealH = $Real.H
        Capture = $Geo.Capture; Viewport = $Geo.Viewport; Scale = $Geo.Scale; Geometry = $Geo
    }
}

function Get-V2Window {
    param([long]$Hwnd)
    $real = Get-V2WindowReal -Hwnd $Hwnd
    if ((Get-V2CaptureMode -Hwnd $Hwnd) -eq 'canvas') {
        try {
            $geo = Get-V2WindowGeometry -Real $real
            if ($geo.Ok) { return (New-V2CanvasWindowObject -Real $real -Geo $geo) }
        } catch { }
        # 画布模式测不到网页内容区域时退回整窗坐标，调用方会按原始行为处理。
    }
    return [pscustomobject]@{
        Hwnd = $real.Hwnd; Title = $real.Title; Browser = $real.Browser
        X = $real.X; Y = $real.Y; W = $real.W; H = $real.H
        RawX = $real.RawX; RawY = $real.RawY; RawW = $real.RawW; RawH = $real.RawH
        IsZoomed = $real.IsZoomed
        Mode = 'raw'; RealX = $real.X; RealY = $real.Y; RealW = $real.W; RealH = $real.H
        Capture = $null; Viewport = $null; Scale = 1.0; Geometry = $null
    }
}

function Get-V2WindowExpectedSize {
    # 画布模式下以初始化时记录的目标虚拟尺寸为准；整窗模式沿用固定 740x1308 布局。
    param($Win, $Layout = $null)
    if ($null -eq $Layout) { $Layout = Get-V2LayoutModel }
    if ([string]$Win.Mode -eq 'canvas' -and $null -ne $Win.PSObject.Properties['Hwnd']) {
        $info = Get-V2CaptureModeInfo -Hwnd ([long]$Win.Hwnd)
        if ([int]$info.TargetW -gt 0 -and [int]$info.TargetH -gt 0) {
            return [pscustomobject]@{ W = [int]$info.TargetW; H = [int]$info.TargetH; Source = 'capture-mode' }
        }
    }
    return [pscustomobject]@{ W = [int]$Layout.TargetW; H = [int]$Layout.TargetH; Source = 'layout' }
}

function Test-V2WindowSizeOk {
    param($Win, $Layout = $null, [int]$Tolerance = 6)
    if ($null -eq $Win) { return $false }
    $exp = Get-V2WindowExpectedSize -Win $Win -Layout $Layout
    return ([Math]::Abs([int]$Win.W - [int]$exp.W) -le $Tolerance -and [Math]::Abs([int]$Win.H - [int]$exp.H) -le $Tolerance)
}

function Get-V2GameWindows {
    Initialize-V2RankCore
    $out = @()
    foreach ($line in @([RankCore]::ListWindows())) {
        if ($line -match '^hwnd=(\d+)\s+\d+x\d+\s+(.*)$') {
            $hw = [long]$Matches[1]
            $title = [string]$Matches[2]
            if ($title -like '*向僵尸开炮*' -or $title -like '*向僵*开炮*') {
                try { $out += Get-V2Window $hw } catch { }
            }
        }
    }
    return @($out)
}

function Invoke-V2Focus {
    param($Win)
    if ([long]([V2Win32]::GetForegroundWindow()) -eq [long]$Win.Hwnd) { return $true }
    for ($i = 0; $i -lt 4; $i++) {
        try { [void][RankCore]::Focus([IntPtr]$Win.Hwnd) } catch { }
        Start-Sleep -Milliseconds 220
        if ([long]([V2Win32]::GetForegroundWindow()) -eq [long]$Win.Hwnd) { return $true }
        try {
            [void][V2Win32]::ShowWindow([IntPtr]$Win.Hwnd, 9)
            [void][V2Win32]::BringWindowToTop([IntPtr]$Win.Hwnd)
            [void][V2Win32]::SetForegroundWindow([IntPtr]$Win.Hwnd)
            [V2Win32]::SwitchToThisWindow([IntPtr]$Win.Hwnd, $true)
        } catch { }
        Start-Sleep -Milliseconds 180
        if ([long]([V2Win32]::GetForegroundWindow()) -eq [long]$Win.Hwnd) { return $true }
    }
    return ([long]([V2Win32]::GetForegroundWindow()) -eq [long]$Win.Hwnd)
}

function Select-V2Window {
    param([string]$Prompt, [long]$Exclude = 0, [int]$TimeoutSec = 180)
    Write-Host ''
    Write-Host ('  ' + $Prompt + '（请点击该浏览器窗口的标题栏/标签栏，不要点游戏画面；ESC 取消）') -ForegroundColor Yellow
    # 等当前按键松开，避免上一次点击被当成这次选择
    $releaseWait = (Get-Date).AddSeconds(3)
    while ((Get-Date) -lt $releaseWait) {
        if (([V2Win32]::GetAsyncKeyState(0x01) -band 0x8000) -eq 0) { break }
        Start-Sleep -Milliseconds 40
    }
    $wasDown = $false
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if (([V2Win32]::GetAsyncKeyState(0x1B) -band 0x8000) -ne 0) { throw '已取消选窗' }
        $down = (([V2Win32]::GetAsyncKeyState(0x01) -band 0x8000) -ne 0)
        if ($down -and -not $wasDown) {
            $pt = New-Object V2Win32+POINT
            [void][V2Win32]::GetCursorPos([ref]$pt)
            $hw = [V2Win32]::WindowFromPoint($pt)
            $root = [V2Win32]::GetAncestor($hw, 2)
            $rootHwnd = [long]$root
            if ($rootHwnd -ne 0 -and $rootHwnd -ne $Exclude) {
                $title = [V2Win32]::Title($root)
                if ($title -like '*向僵尸开炮*' -or $title -like '*向僵*开炮*') {
                    return (Get-V2Window $rootHwnd)
                }
            }
        }
        $wasDown = $down
        Start-Sleep -Milliseconds 50
    }
    throw ('选窗超时（{0} 秒内没有点中游戏窗口标题栏）' -f $TimeoutSec)
}

# ---------------- OCR（仅用于找「全屏」按钮 / 健康检查兜底） ----------------
function Resolve-V2OcrPython {
    $s = Get-V2Settings
    $p = Resolve-V2Path ([string]$s.ocrPython)
    if (Test-Path -LiteralPath $p) { return $p }
    foreach ($fb in @($s.ocrPythonFallbacks)) {
        if ($fb -and (Test-Path -LiteralPath ([string]$fb))) { return [string]$fb }
    }
    throw "找不到 OCR 用的 python.exe（配置: $($s.ocrPython)）。开发时可把 ocrPythonFallbacks 指向本机 Python。"
}

function Start-V2OcrDaemon {
    if ($null -ne $script:V2OcrProc -and -not $script:V2OcrProc.HasExited) { return }
    $s = Get-V2Settings
    $pyExe = Resolve-V2OcrPython
    $daemon = Resolve-V2Path ([string]$s.ocrDaemon)
    if (-not (Test-Path -LiteralPath $daemon)) { throw "找不到 OCR daemon: $daemon" }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $pyExe
    $psi.Arguments = '"' + $daemon + '"'
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $script:V2OcrProc = $proc
    $ready = $proc.StandardOutput.ReadLine()
    if ($ready -ne 'READY') { throw "OCR daemon 未就绪（收到: [$ready]）" }
    # 消耗 .NET StreamWriter 可能写在首行的 UTF-8 BOM
    try {
        $sink = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes((Join-Path $script:V2OcrDir '__bom_sink__.png')))
        $bytes = [System.Text.Encoding]::ASCII.GetBytes($sink + "`n")
        $sin = $proc.StandardInput.BaseStream
        $sin.Write($bytes, 0, $bytes.Length); $sin.Flush()
        [void]$proc.StandardOutput.ReadLine()
    } catch { }
}

function Stop-V2OcrDaemon {
    if ($null -ne $script:V2OcrProc) {
        $proc = $script:V2OcrProc
        try { $script:V2OcrProc.StandardInput.Close() } catch { }
        try { if (-not $proc.HasExited) { $proc.Kill(); [void]$proc.WaitForExit(1500) } } catch { }
        try { $proc.Dispose() } catch { }
        $script:V2OcrProc = $null
    }
}

function Invoke-V2Ocr {
    param([string]$PngPath)
    Start-V2OcrDaemon
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($PngPath))
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($b64 + "`n")
    $stream = $script:V2OcrProc.StandardInput.BaseStream
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Flush()
    $line = $script:V2OcrProc.StandardOutput.ReadLine()
    if (-not $line) { throw 'OCR 无输出（daemon 可能已退出）' }
    $raw = $line | ConvertFrom-Json
    if ($null -eq $raw) { return @() }
    if (@($raw).Count -eq 1 -and $null -ne $raw.error) { throw ('OCR 失败: ' + $raw.error) }
    $items = @()
    foreach ($it in @($raw)) {
        if ($null -eq $it.t) { continue }
        $x = [int]$it.x; $y = [int]$it.y; $w = [int]$it.w; $h = [int]$it.h
        $items += [pscustomobject]@{
            Text = [string]$it.t; Norm = (([string]$it.t) -replace '\s+', '')
            X = $x; Y = $y; W = $w; H = $h
            CX = [int]($x + $w / 2); CY = [int]($y + $h / 2)
            Score = [double]$it.s
        }
    }
    return @($items)
}

function Get-V2TopOcr {
    param($Win, [string]$Tag = 'top')
    $cfg = Get-V2InitConfig
    $batch = Invoke-V2Grab $Win
    $png = ''
    try {
        $fracW = 0.5; $fracH = 0.45
        if ($null -ne $cfg.fullscreen.ocrCropW) { $fracW = [double]$cfg.fullscreen.ocrCropW }
        if ($null -ne $cfg.fullscreen.ocrCropH) { $fracH = [double]$cfg.fullscreen.ocrCropH }
        $cw = [int]($batch.Bitmap.Width * $fracW)
        $ch = [int]($batch.Bitmap.Height * $fracH)
        $ox = [int]($batch.Bitmap.Width - $cw)
        $crop = $batch.Bitmap.Clone((New-Object System.Drawing.Rectangle($ox, 0, $cw, $ch)), $batch.Bitmap.PixelFormat)
        if (-not (Test-Path -LiteralPath $script:V2OcrDir)) { New-Item -ItemType Directory -Force -Path $script:V2OcrDir | Out-Null }
        # 唯一临时文件名：多进程/并发 OCR 不会争用同一个 PNG，也不会互相锁住。
        $png = Join-Path $script:V2OcrDir ('ocr_{0}_{1}_{2}_{3}.png' -f $Win.Hwnd, $Tag, $PID, [guid]::NewGuid().ToString('N'))
        try { $crop.Save($png, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $crop.Dispose() }
        $boxes = @(Invoke-V2Ocr -PngPath $png)
    } finally {
        $batch.Bitmap.Dispose()
        if ($png) { try { Remove-Item -LiteralPath $png -Force -ErrorAction SilentlyContinue } catch { } }
    }
    return [pscustomobject]@{ Boxes = $boxes; OriginX = $ox; OriginY = 0; Path = $png }
}

function Get-V2OcrFullscreenHit {
    param($Boxes)
    $exitBoxes = @()
    $enterBoxes = @()
    foreach ($b in @($Boxes)) {
        if ($b.Norm -match '退出全屏' -or $b.Norm -match '退.{0,2}全屏') {
            $exitBoxes += $b
        }
    }
    # 若 OCR 把「退出」和「全屏」拆成两个框，同一行且相邻也按“退出全屏”处理
    if ($exitBoxes.Count -eq 0) {
        foreach ($b in @($Boxes)) {
            if ($b.Norm -match '退出') {
                foreach ($b2 in @($Boxes)) {
                    if ($b2.Norm -eq '全屏' -and [Math]::Abs($b2.CY - $b.CY) -le 30) { $exitBoxes += $b; break }
                }
            }
        }
    }
    $exitFound = $exitBoxes.Count -gt 0
    if (-not $exitFound) {
        foreach ($b in @($Boxes)) {
            if ($b.Norm -match '^全屏$' -or ($b.Norm -match '全屏' -and $b.Norm -notmatch '退出')) {
                # 排除伴随“退出”文字的框（同一行）
                $nearExit = $false
                foreach ($b2 in @($Boxes)) {
                    if ($b2.Norm -match '退出' -and [Math]::Abs($b2.CY - $b.CY) -le 30) { $nearExit = $true; break }
                }
                if (-not $nearExit) { $enterBoxes += $b }
            }
        }
    }
    return [pscustomobject]@{
        ExitFound = $exitFound
        EnterFound = ($enterBoxes.Count -gt 0)
        ExitBox = $(if ($exitFound) { $exitBoxes[0] } else { $null })
        EnterBox = $(if ($enterBoxes.Count -gt 0) { $enterBoxes[0] } else { $null })
    }
}

function Invoke-V2Grab {
    param($Win)
    Initialize-V2RankCore
    if ([string]$Win.Mode -eq 'canvas' -and $null -ne $Win.Capture) {
        $c = $Win.Capture
        # 只抓真正的游戏画布（网页内容区里的等比画布），再放回虚拟参考坐标帧。
        # 浏览器侧边栏/标签栏/地址栏/底部栏都不参与识别，也不影响点击坐标换算。
        $raw = [RankCore]::Grab([int]$c.X, [int]$c.Y, [int]$c.W, [int]$c.H)
        if ($null -eq $raw) { throw ("抓图失败（hwnd={0}，游戏画布区域）" -f $Win.Hwnd) }
        try { $bmp = New-V2CanvasCompositeBitmap -Bitmap $raw -Capture $c } finally { $raw.Dispose() }
        return [pscustomobject]@{ Bitmap = $bmp; W = [int]$bmp.Width; H = [int]$bmp.Height }
    }
    $bmp = [RankCore]::Grab([int]$Win.X, [int]$Win.Y, [int]$Win.W, [int]$Win.H)
    if ($null -eq $bmp) { throw ("抓图失败（hwnd={0}）" -f $Win.Hwnd) }
    return [pscustomobject]@{ Bitmap = $bmp; W = [int]$bmp.Width; H = [int]$bmp.Height }
}

function New-V2CanvasCompositeBitmap {
    # 把实际游戏画布截图放回虚拟参考帧（用于测试与 Invoke-V2Grab）。
    param($Bitmap, $Capture)
    $c = $Capture
    $bmp = New-Object System.Drawing.Bitmap([int]$c.VirtualW, [int]$c.VirtualH, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.Clear([System.Drawing.Color]::Black)
            if ($Bitmap.Width -eq $c.DestW -and $Bitmap.Height -eq $c.DestH) {
                $g.DrawImageUnscaled($Bitmap, [int]$c.DestX, [int]$c.DestY)
            } else {
                $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                $g.DrawImage($Bitmap, (New-Object System.Drawing.Rectangle([int]$c.DestX, [int]$c.DestY, [int]$c.DestW, [int]$c.DestH)), 0, 0, $Bitmap.Width, $Bitmap.Height, [System.Drawing.GraphicsUnit]::Pixel)
            }
        } finally { $g.Dispose() }
        return $bmp
    } catch {
        $bmp.Dispose()
        throw
    }
}

function Save-V2Bitmap {
    param($Bitmap, [string]$Path)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    # 先写唯一临时文件，再原子替换目标；目标短暂被其他进程读取时重试，避免 GDI+ 直接覆盖失败。
    $tmp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp.png'
    try {
        $Bitmap.Save($tmp, [System.Drawing.Imaging.ImageFormat]::Png)
        for ($i = 0; $i -lt 8; $i++) {
            try {
                if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, [System.Management.Automation.Language.NullString]::Value) }
                else { [IO.File]::Move($tmp, $Path) }
                return
            } catch {
                Start-Sleep -Milliseconds 80
            }
        }
        throw ("保存图片失败（目标被占用？）: {0}" -f $Path)
    } finally {
        if (Test-Path -LiteralPath $tmp) { try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { } }
    }
}

function Write-V2BytesAtomic {
    # 原子写二进制文件（图片/配置备份）：唯一临时文件 + 替换重试。
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][byte[]]$Bytes)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $tmp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllBytes($tmp, $Bytes)
        for ($i = 0; $i -lt 8; $i++) {
            try {
                if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, [System.Management.Automation.Language.NullString]::Value) }
                else { [IO.File]::Move($tmp, $Path) }
                return
            } catch { Start-Sleep -Milliseconds 80 }
        }
        throw ("写入文件失败（目标被占用？）: {0}" -f $Path)
    } finally {
        if (Test-Path -LiteralPath $tmp) { try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { } }
    }
}

function Get-V2TemplateBitmap {
    param([string]$Name, [double]$Scale = 1.0)
    $cfg = Get-V2InitConfig
    $entry = $cfg.templates.$Name
    if ($null -eq $entry) { throw "模板配置缺失: $Name" }
    $file = Join-Path $script:V2TplDir ([string]$entry.file)
    if (-not (Test-Path -LiteralPath $file)) { throw "找不到模板图: $file" }
    $key = ('{0}|{1:F3}' -f $Name, $Scale)
    $sig = Get-V2FileSignature -Path $file
    if ($script:V2TplCache.ContainsKey($key)) {
        $cached = $script:V2TplCache[$key]
        if ($null -ne $cached -and $cached.Sig -eq $sig -and $null -ne $cached.Bitmap) { return $cached.Bitmap }
        try { if ($null -ne $cached -and $null -ne $cached.Bitmap) { $cached.Bitmap.Dispose() } } catch { }
        $script:V2TplCache.Remove($key)
    }
    $bmp = Get-V2BitmapFromFile -Path $file
    if ([Math]::Abs($Scale - 1.0) -gt 0.01) {
        Initialize-V2RankCore
        try {
            $scaled = [RankCore]::Scale($bmp, $Scale)
            $bmp.Dispose()
            $bmp = $scaled
        } catch { }
    }
    $script:V2TplCache[$key] = [pscustomobject]@{ Sig = $sig; Bitmap = $bmp }
    return $bmp
}

function Get-V2TemplateMetrics {
    param($Bitmap, [string]$Name, [double]$ScaleX, [double]$ScaleY)
    $cfg = Get-V2InitConfig
    $entry = $cfg.templates.$Name
    $tplScale = [Math]::Min($ScaleX, $ScaleY)
    # DWM 可见范围通常比目标多 1~2px；0.5% 以内不缩放模板，避免无意义的重采样。
    if ([Math]::Abs($tplScale - 1.0) -le 0.006) { $tplScale = 1.0 }
    $tpl = Get-V2TemplateBitmap -Name $Name -Scale $tplScale
    $cx = [int][Math]::Round([double]$entry.cx * $ScaleX)
    $cy = [int][Math]::Round([double]$entry.cy * $ScaleY)
    $rad = [int][Math]::Round([double]$entry.radius * [Math]::Min($ScaleX, $ScaleY))
    $arr = [V2Pix]::FindBest($Bitmap, $tpl, $cx, $cy, $rad)
    return [pscustomobject]@{
        Name = $Name
        Sad = [double]$arr[0]; SadX = [int]$arr[1]; SadY = [int]$arr[2]; SadNcc = [double]$arr[3]
        Ncc = [double]$arr[4]; NccX = [int]$arr[5]; NccY = [int]$arr[6]; NccSad = [double]$arr[7]
        SadCx = [int]($arr[1] + $tpl.Width / 2.0); SadCy = [int]($arr[2] + $tpl.Height / 2.0)
        NccCx = [int]($arr[5] + $tpl.Width / 2.0); NccCy = [int]($arr[6] + $tpl.Height / 2.0)
        TplW = [int]$tpl.Width; TplH = [int]$tpl.Height
    }
}

function Get-V2PixelProfile {
    param($Bitmap)
    $cfg = Get-V2InitConfig
    $refW = [double]$cfg.reference.width; $refH = [double]$cfg.reference.height
    $sx = $Bitmap.Width / $refW; $sy = $Bitmap.Height / $refH
    $metrics = [ordered]@{}
    $navNames = @()
    foreach ($p in $cfg.templates.PSObject.Properties) {
        $name = [string]$p.Name
        $role = [string]$p.Value.role
        if ($role -eq 'button') { continue }
        $m = Get-V2TemplateMetrics -Bitmap $Bitmap -Name $name -ScaleX $sx -ScaleY $sy
        $metrics[$name] = $m
        if ($role -eq 'nav') { $navNames += $name }
    }
    $px = $cfg.pixels
    $resNames = @('res_gold', 'res_stamina')
    $loadedNcc = [double]$px.loadedNccMin
    $resNccHits = 0
    foreach ($n in $resNames) { if ($metrics[$n].Ncc -ge $loadedNcc) { $resNccHits++ } }
    $navNccHits = 0
    foreach ($n in $navNames) { if ($metrics[$n].Ncc -ge $loadedNcc) { $navNccHits++ } }
    $loaded = ($resNccHits -ge $resNames.Count -and $navNccHits -ge [int]$px.loadedNavMinHits)

    $readySad = [double]$px.readySadMax
    $resSadHits = 0
    foreach ($n in $resNames) {
        $maxSad = [double]$cfg.templates.$n.sadMax
        if ($metrics[$n].Sad -le $maxSad) { $resSadHits++ }
    }
    $navSadHits = 0
    foreach ($n in $navNames) {
        $maxSad = [double]$cfg.templates.$n.sadMax
        if ($metrics[$n].Sad -le $maxSad) { $navSadHits++ }
    }
    $reg = $px.navBrightness
    $rx = [int][Math]::Round([double]$reg.x * $sx)
    $ry = [int][Math]::Round([double]$reg.y * $sy)
    $rw = [int][Math]::Round([double]$reg.w * $sx)
    $rh = [int][Math]::Round([double]$reg.h * $sy)
    $luma = [V2Pix]::MeanLuma($Bitmap, $rx, $ry, $rw, $rh)
    $ready = ($resSadHits -ge $resNames.Count -and $navSadHits -ge [int]$px.readyNavMinHits -and $luma -ge [double]$reg.min)
    return [pscustomobject]@{
        Loaded = $loaded; Ready = $ready
        ResNccHits = $resNccHits; NavNccHits = $navNccHits; NavCount = $navNames.Count
        ResSadHits = $resSadHits; NavSadHits = $navSadHits; NavLuma = [Math]::Round($luma, 1)
        Metrics = $metrics
    }
}

function Get-V2ButtonHint {
    param($Bitmap)
    $cfg = Get-V2InitConfig
    $refW = [double]$cfg.reference.width; $refH = [double]$cfg.reference.height
    $sx = $Bitmap.Width / $refW; $sy = $Bitmap.Height / $refH
    $exitCfg = $cfg.templates.btn_exit_fullscreen
    $enterCfg = $cfg.templates.btn_enter_fullscreen
    $exit = Get-V2TemplateMetrics -Bitmap $Bitmap -Name 'btn_exit_fullscreen' -ScaleX $sx -ScaleY $sy
    $enter = Get-V2TemplateMetrics -Bitmap $Bitmap -Name 'btn_enter_fullscreen' -ScaleX $sx -ScaleY $sy
    $mode = 'unknown'
    if ($exit.Ncc -ge [double]$exitCfg.nccMin -and $exit.NccSad -le [double]$exitCfg.sadMax) { $mode = 'gameFullscreen' }
    elseif ($enter.Ncc -ge [double]$enterCfg.nccMin -and $enter.NccSad -le [double]$enterCfg.sadMax) { $mode = 'pageMode' }
    return [pscustomobject]@{
        Mode = $mode
        Exit = $exit; Enter = $enter
        EnterX = $enter.NccCx; EnterY = $enter.NccCy
        ExitX = $exit.NccCx; ExitY = $exit.NccCy
    }
}

# ---------------- 显示状态 / 健康检查 ----------------
function Invoke-V2Click {
    param([long]$Hwnd, [int]$ScreenX, [int]$ScreenY, [string]$Label = '')
    $win = Get-V2Window $Hwnd
    if ($ScreenX -lt $win.X -or $ScreenY -lt $win.Y -or $ScreenX -ge ($win.X + $win.W) -or $ScreenY -ge ($win.Y + $win.H)) {
        throw ("点击点超出窗口范围：($ScreenX,$ScreenY) 窗口=($($win.X),$($win.Y),$($win.W),$($win.H)) {0}" -f $Label)
    }
    $focused = Invoke-V2Focus $win
    if (-not $focused) { Write-V2Log ("焦点未确认在目标窗口（仍尝试点击）: hwnd={0}" -f $Hwnd) 'WARN' }
    [RankCore]::Move($ScreenX, $ScreenY)
    Start-Sleep -Milliseconds 130
    [RankCore]::ClickAt($ScreenX, $ScreenY, 0)
    if ($Label) { Write-V2Log ("点击 {0} @({1},{2})" -f $Label, $ScreenX, $ScreenY) }
}

function Get-V2WindowRolePosition {
    param($Layout, [string]$Role)
    if ($Role -eq 'host') { return [pscustomobject]@{ X = $Layout.HostX; Y = $Layout.HostY } }
    return [pscustomobject]@{ X = $Layout.GuestX; Y = $Layout.GuestY }
}

function Get-V2FixedCanvasPlan {
    # 计算：为了让浏览器网页内容区正好等于目标画布（保持 0.6 宽高比、等比缩放），
    # 浏览器外框应该多大、放在哪里。浏览器侧边栏/工具栏等额外占用只影响外框尺寸。
    param(
        $Layout, [double]$ChromeW, [double]$ChromeH,
        $WorkingArea = $null, [string]$Role = 'host',
        [double]$MinScale = 0.35, [double]$MinFrameX = 0
    )
    if ($null -eq $WorkingArea) { $WorkingArea = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea }
    $settings = Get-V2Settings
    $mx = [int]$settings.window.marginX
    $my = [int]$settings.window.marginY
    $ref = Get-V2ReferenceCanvas
    $slotW = [int][Math]::Floor(([double]$WorkingArea.Width - [double]$Layout.Gap - $mx * 2) / 2.0)
    $maxOuterH = [int][Math]::Floor([double]$WorkingArea.Height - $my * 2)
    $sLayout = [double]$Layout.TargetW / [double]$settings.window.width
    $cw = [Math]::Max(0.0, [double]$ChromeW)
    $ch = [Math]::Max(0.0, [double]$ChromeH)
    $sW = ([double]$slotW - $cw) / $ref.Width
    $sH = ([double]$maxOuterH - $ch) / $ref.Height
    $scale = [Math]::Min($sLayout, [Math]::Min($sW, $sH))
    if ($slotW -le 120 -or $maxOuterH -le 120 -or $scale -lt $MinScale) {
        $reason = ("浏览器界面/工具栏占用太大，无法给游戏留出可识别的画布：浏览器额外占用 {0:F0}x{1:F0}，单个窗口可用 {2}x{3}，算出缩放 {4:F2}。请关闭或缩窄浏览器侧边栏、开发者工具、下载栏/底部栏后重试。" -f $cw, $ch, $slotW, $maxOuterH, $scale)
        return [pscustomobject]@{ Ok = $false; Reason = $reason; Scale = $scale; CanvasW = 0.0; CanvasH = 0.0; OuterW = 0.0; OuterH = 0.0; FrameX = 0.0; FrameY = 0.0 }
    }
    $canvasW = $ref.Width * $scale
    $canvasH = $ref.Height * $scale
    $outerW = $canvasW + $cw
    $outerH = $canvasH + $ch
    # 位置保持最开始的排法：房主贴左留边距；从机紧挨房主右侧（至少保持原 GuestX）。
    $frameX = [double]$WorkingArea.X + $mx
    if ($Role -ne 'host') {
        $origGuestX = [double]$WorkingArea.X + $mx + [double]$Layout.TargetW + [double]$Layout.Gap
        $frameX = $origGuestX
        if ($MinFrameX -gt $frameX) { $frameX = $MinFrameX }
        $limitX = [double]$WorkingArea.X + [double]$WorkingArea.Width - $mx - $outerW
        if ($frameX -gt $limitX) { $frameX = $limitX }
        if ($frameX -lt ([double]$WorkingArea.X + $mx)) { $frameX = [double]$WorkingArea.X + $mx }
    }
    $frameY = [double]$WorkingArea.Y + $my
    return [pscustomobject]@{
        Ok = $true; Reason = ''; Scale = $scale
        CanvasW = $canvasW; CanvasH = $canvasH; OuterW = $outerW; OuterH = $outerH
        FrameX = $frameX; FrameY = $frameY
        ChromeW = $cw; ChromeH = $ch; SlotW = $slotW; MaxOuterH = $maxOuterH
    }
}

function Get-V2HostLayoutHintPath {
    return (Join-Path (Get-V2GeomDir) 'latest_host.json')
}

function Save-V2HostLayoutHint {
    # 记录当前房主窗口的外框位置，供从机初始化时紧挨房主右侧摆放（不重叠）。
    param([long]$Hwnd, $Win)
    $data = [pscustomobject]@{
        hwnd = [long]$Hwnd; x = [int]$Win.X; y = [int]$Win.Y; w = [int]$Win.W; h = [int]$Win.H
        updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
    Write-V2JsonAtomic -Path (Get-V2HostLayoutHintPath) -Data $data
}

function Get-V2HostRightEdge {
    # 返回房主窗口当前右边界（屏幕坐标）；记录失效/窗口不存在时返回 0。
    $d = Read-V2Json -Path (Get-V2HostLayoutHintPath)
    if ($null -eq $d) { return 0 }
    $hw = 0
    try { $hw = [long]$d.hwnd } catch { $hw = 0 }
    if ($hw -le 0) { return 0 }
    try {
        $real = Get-V2WindowReal -Hwnd $hw
        if (-not ($real.Title -like '*向僵尸开炮*' -or $real.Title -like '*向僵*开炮*')) { return 0 }
        return [double]($real.X + $real.W)
    } catch { return 0 }
}

function Set-V2WindowFixed {
    param([long]$Hwnd, [string]$Role)
    $layout = Get-V2LayoutModel
    $pos = Get-V2WindowRolePosition -Layout $layout -Role $Role
    $win = Get-V2Window $Hwnd
    [void](Invoke-V2Focus $win)
    # 先取消最大化/全屏状态。
    [void][V2Win32]::ShowWindow([IntPtr]$Hwnd, 9)
    Start-Sleep -Milliseconds 250
    $flags = 0x0004 -bor 0x0010

    # 新方式：量出浏览器真正的网页内容区；若它被侧边栏/工具栏等压窄导致宽高比不对，
    # 自动把浏览器外框调大，让内容区回到目标画布宽高比（0.6）。这样游戏画面不拉伸，
    # 旧模板/坐标也继续适用；用户不需要自己关侧边栏。
    $maxIters = 6
    $converged = $false
    $noViewport = $false
    $lastPlan = $null
    $lastSeen = ''
    $minFrameX = 0.0
    if ($Role -ne 'host') {
        try {
            $hostRight = Get-V2HostRightEdge
            if ($hostRight -gt 0) { $minFrameX = $hostRight + [double]$layout.Gap }
        } catch { $minFrameX = 0.0 }
    }
    for ($iter = 0; $iter -lt $maxIters; $iter++) {
        $real = Get-V2WindowReal -Hwnd $Hwnd
        $vp = Measure-V2WindowViewport -Real $real
        if ($null -eq $vp) { $noViewport = $true; break }
        $chromeW = [Math]::Max(0.0, [double]$real.W - [double]$vp.W)
        $chromeH = [Math]::Max(0.0, [double]$real.H - [double]$vp.H)
        $plan = Get-V2FixedCanvasPlan -Layout $layout -ChromeW $chromeW -ChromeH $chromeH -Role $Role -MinFrameX $minFrameX
        if (-not $plan.Ok) { throw $plan.Reason }
        $lastPlan = $plan
        $lastSeen = ("外框 {0}x{1} @({2},{3})，网页内容区 {4}x{5}，浏览器 UI 额外 {6:F0}x{7:F0}" -f $real.W, $real.H, $real.X, $real.Y, $vp.W, $vp.H, $chromeW, $chromeH)
        $posOk = ([Math]::Abs($real.X - $plan.FrameX) -le 6 -and [Math]::Abs($real.Y - $plan.FrameY) -le 6)
        $sizeOk = ([Math]::Abs($vp.W - $plan.CanvasW) -le 6 -and [Math]::Abs($vp.H - $plan.CanvasH) -le 6)
        if ($posOk -and $sizeOk) { $converged = $true; break }
        # SetWindowPos 用的是窗口原始矩形（含不可见边框）；按当前 raw/frame 差值换算。
        $dx = [double]($real.RawX - $real.X); $dy = [double]($real.RawY - $real.Y)
        $dw = [double]($real.RawW - $real.W); $dh = [double]($real.RawH - $real.H)
        $cmdX = [int][Math]::Round($plan.FrameX + $dx)
        $cmdY = [int][Math]::Round($plan.FrameY + $dy)
        $cmdW = [int][Math]::Round($plan.OuterW + $dw)
        $cmdH = [int][Math]::Round($plan.OuterH + $dh)
        if ($iter -eq 0) {
            Write-V2Log ("{0}：按网页内容区调整浏览器窗口（目标画布 {1:F0}x{2:F0}，缩放 {3:F3}；浏览器 UI 额外占用 {4:F0}x{5:F0}）" -f $Role, $plan.CanvasW, $plan.CanvasH, $plan.Scale, $chromeW, $chromeH)
        }
        [void][V2Win32]::SetWindowPos([IntPtr]$Hwnd, [IntPtr]::Zero, $cmdX, $cmdY, $cmdW, $cmdH, $flags)
        Start-Sleep -Milliseconds 500
    }
    if ($converged) {
        $w2 = Get-V2WindowReal -Hwnd $Hwnd
        $vp2 = Measure-V2WindowViewport -Real $w2
        Write-V2Log ("窗口已固定（按网页内容区）: {0} 外框 @({1},{2}) {3}x{4}；网页内容区 @({5},{6}) {7}x{8}；画布 {9:F0}x{10:F0}，缩放 {11:F3}" -f $Role, $w2.X, $w2.Y, $w2.W, $w2.H, $vp2.X, $vp2.Y, $vp2.W, $vp2.H, $lastPlan.CanvasW, $lastPlan.CanvasH, $lastPlan.Scale) 'OK'
        if ($Role -eq 'host') { try { Save-V2HostLayoutHint -Hwnd $Hwnd -Win $w2 } catch { } }
        return $w2
    }
    if (-not $noViewport) {
        $cwTxt = if ($null -ne $lastPlan) { [string][int]$lastPlan.CanvasW } else { '?' }
        $chTxt = if ($null -ne $lastPlan) { [string][int]$lastPlan.CanvasH } else { '?' }
        throw ("无法把浏览器窗口调整到可识别的画布尺寸（尝试 {0} 次仍未到位）：{1}。目标画布约 {2}x{3}。浏览器可能限制了最小/最大窗口，或侧边栏/开发者工具/下载栏占用过多；请关闭或缩窄后重试。" -f $maxIters, $lastSeen, $cwTxt, $chTxt)
    }

    # 找不到 Chromium 渲染子窗口：沿用旧的整窗固定方式。
    Write-V2Log ("{0}：未识别到浏览器网页内容区，退回整窗固定尺寸（浏览器 UI 会影响识别）" -f $Role) 'WARN'
    [void][V2Win32]::SetWindowPos([IntPtr]$Hwnd, [IntPtr]::Zero, ($pos.X - 8), $pos.Y, ($layout.TargetW + 16), ($layout.TargetH + 8), $flags)
    Start-Sleep -Milliseconds 700
    $w2 = Get-V2WindowReal -Hwnd $Hwnd
    if ([Math]::Abs($w2.W - $layout.TargetW) -gt 6 -or [Math]::Abs($w2.H - $layout.TargetH) -gt 6) {
        Write-V2Log ("窗口尺寸偏差，重试设置: 期望 {0}x{1}，实际 {2}x{3}" -f $layout.TargetW, $layout.TargetH, $w2.W, $w2.H) 'WARN'
        [void][V2Win32]::SetWindowPos([IntPtr]$Hwnd, [IntPtr]::Zero, ($pos.X - 8), $pos.Y, ($layout.TargetW + 16), ($layout.TargetH + 8), $flags)
        Start-Sleep -Milliseconds 600
        $w2 = Get-V2WindowReal -Hwnd $Hwnd
    }
    if ([Math]::Abs($w2.W - $layout.TargetW) -gt 8 -or [Math]::Abs($w2.H - $layout.TargetH) -gt 8) {
        throw ("无法把窗口设成固定尺寸：期望 {0}x{1}，实际 {2}x{3}（浏览器可能限制了最小宽度）" -f $layout.TargetW, $layout.TargetH, $w2.W, $w2.H)
    }
    Write-V2Log ("窗口已固定: {0} @({1},{2}) {3}x{4}" -f $Role, $w2.X, $w2.Y, $w2.W, $w2.H) 'OK'
    if ($Role -eq 'host') { try { Save-V2HostLayoutHint -Hwnd $Hwnd -Win $w2 } catch { } }
    return $w2
}

function Test-V2CanvasGameFullscreen {
    # 用“按画布归一化”的截图判断当前是否处于游戏网页全屏；只读抓图，不点击。
    param([long]$Hwnd)
    try {
        $real = Get-V2WindowReal -Hwnd $Hwnd
        $geo = Get-V2WindowGeometry -Real $real
        if (-not $geo.Ok) { return $false }
        $w = New-V2CanvasWindowObject -Real $real -Geo $geo
        $g = Invoke-V2Grab $w
        try {
            $hint = Get-V2ButtonHint -Bitmap $g.Bitmap
            return ([string]$hint.Mode -eq 'gameFullscreen')
        } finally { $g.Bitmap.Dispose() }
    } catch { return $false }
}

function Sync-V2CaptureMode {
    # 校准后/健康检查前调用：有网页全屏特征 → canvas，否则 raw。
    param([long]$Hwnd)
    try {
        $real = Get-V2WindowReal -Hwnd $Hwnd
        $geo = Get-V2WindowGeometry -Real $real
        if ($geo.Ok) {
            $w = New-V2CanvasWindowObject -Real $real -Geo $geo
            $g = Invoke-V2Grab $w
            try { $hint = Get-V2ButtonHint -Bitmap $g.Bitmap } finally { $g.Bitmap.Dispose() }
            if ([string]$hint.Mode -eq 'gameFullscreen') {
                Set-V2CaptureMode -Hwnd $Hwnd -Mode 'canvas' -TargetW ([int]$geo.VirtualW) -TargetH ([int]$geo.VirtualH)
                return 'canvas'
            }
        }
    } catch {
        Write-V2Log ("同步识别模式失败（按 raw 处理）: {0}" -f $_.Exception.Message) 'WARN'
    }
    Set-V2CaptureMode -Hwnd $Hwnd -Mode 'raw'
    return 'raw'
}

function Exit-V2BrowserFullscreenIfNeeded {
    param([long]$Hwnd, [string]$Tag = '')
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $win = Get-V2Window $Hwnd
    if (-not ([V2Win32]::CoversMonitor([IntPtr]$Hwnd, $screen.Width, $screen.Height))) { return $false }
    Write-V2Log ("检测到浏览器级全屏，F11 退出后缩回窗口（{0}）" -f $Tag)
    [void](Invoke-V2Focus $win)
    [V2Win32]::Key(0x7A, 0x57)
    Start-Sleep -Milliseconds 1200
    if ([V2Win32]::CoversMonitor([IntPtr]$Hwnd, $screen.Width, $screen.Height)) {
        [void][V2Win32]::ShowWindow([IntPtr]$Hwnd, 9)
        Start-Sleep -Milliseconds 500
    }
    return $true
}

function Convert-V2CanvasToWindowLocal {
    param($Win, [double]$Fx, [double]$Fy)
    $cfg = Get-V2InitConfig
    $refW = [double]$cfg.reference.width; $refH = [double]$cfg.reference.height
    $sx = $Win.W / $refW; $sy = $Win.H / $refH
    $canvasH = [double]$cfg.canvas.width / [double]$cfg.canvas.aspect
    $lx = ([double]$cfg.canvas.left + $Fx * [double]$cfg.canvas.width) * $sx
    $ly = ([double]$cfg.canvas.top + $Fy * $canvasH) * $sy
    return [pscustomobject]@{ LocalX = $lx; LocalY = $ly }
}

function Convert-V2WindowLocalToCanvas {
    param($Win, [double]$LocalX, [double]$LocalY)
    $cfg = Get-V2InitConfig
    $refW = [double]$cfg.reference.width; $refH = [double]$cfg.reference.height
    $sx = $Win.W / $refW; $sy = $Win.H / $refH
    $rx = $LocalX / $sx; $ry = $LocalY / $sy
    $canvasH = [double]$cfg.canvas.width / [double]$cfg.canvas.aspect
    return [pscustomobject]@{
        Fx = ($rx - [double]$cfg.canvas.left) / [double]$cfg.canvas.width
        Fy = ($ry - [double]$cfg.canvas.top) / $canvasH
    }
}

function Get-V2FightAnchorPoint {
    param($Win)
    $cfg = Get-V2InitConfig
    $refW = [double]$cfg.reference.width; $refH = [double]$cfg.reference.height
    $sx = $Win.W / $refW; $sy = $Win.H / $refH
    $a = $cfg.anchors.fight
    $cx = ([double]$cfg.canvas.left + [double]$a.fx * [double]$cfg.canvas.width) * $sx
    $ch = ([double]$cfg.canvas.width / [double]$cfg.canvas.aspect)
    $cy = ([double]$cfg.canvas.top + [double]$a.fy * $ch) * $sy
    return [pscustomobject]@{
        X = [int][Math]::Round($Win.X + $cx)
        Y = [int][Math]::Round($Win.Y + $cy)
        LocalX = [int][Math]::Round($cx); LocalY = [int][Math]::Round($cy)
    }
}

function Test-V2DpiGate {
    $s = Get-V2Settings
    $dpi = [V2Win32]::GetDpiForSystem()
    $aware = 0
    try { [void][V2Win32]::GetProcessDpiAwareness([IntPtr]::Zero, [ref]$aware) } catch { }
    $pct = [int][Math]::Round($dpi / 96.0 * 100)
    $require = 100
    if ($s.dpi -and $null -ne $s.dpi.requirePercent) { $require = [int]$s.dpi.requirePercent }
    $ok = ($pct -eq $require)
    $msg = "Windows 显示缩放 = $pct%（DPI $dpi，进程 DPI-awareness = $aware）"
    if (-not $ok) { $msg += "；当前只验证过 $require%，拒绝运行。" }
    return [pscustomobject]@{ Ok = $ok; Percent = $pct; Dpi = $dpi; Awareness = $aware; Message = $msg }
}

# ---------------- 状态文件（JSON，原子写） ----------------
function Get-V2UiDir {
    $d = Join-Path $script:V2OutDir 'ui'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    return $d
}

function Write-V2JsonAtomic {
    param([string]$Path, $Data)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $json = $Data | ConvertTo-Json -Depth 12
    $tmp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    [IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
    for ($i = 0; $i -lt 5; $i++) {
        try {
            if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, [System.Management.Automation.Language.NullString]::Value) }
            else { [IO.File]::Move($tmp, $Path) }
            return
        } catch { Start-Sleep -Milliseconds 30 }
    }
    try { [IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    try { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } catch { }
}

function Read-V2Json {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -Raw -Encoding UTF8 -LiteralPath $Path | ConvertFrom-Json) } catch { return $null }
}

# ---------------- 邀请码 / 系统剪贴板（需要 STA） ----------------
function ConvertTo-V2InviteCode {
    param([string]$Value, [string]$Pattern = '^[0-9A-Z]{8}$')
    if ($null -eq $Value) { return '' }
    $s = ([string]$Value).Trim()
    $s = ($s -replace '\s+', '').ToUpperInvariant()
    if ($s -match $Pattern) { return $s }
    return ''
}

function Get-V2ClipboardRaw {
    $lastErr = $null
    for ($i = 0; $i -lt 4; $i++) {
        try { return [System.Windows.Forms.Clipboard]::GetText() } catch { $lastErr = $_; Start-Sleep -Milliseconds 80 }
    }
    throw ("读取系统剪贴板失败: {0}" -f $lastErr.Exception.Message)
}

function Clear-V2Clipboard {
    for ($i = 0; $i -lt 4; $i++) {
        try { [System.Windows.Forms.Clipboard]::Clear(); return $true } catch { Start-Sleep -Milliseconds 80 }
    }
    return $false
}

function Find-V2CopyCodeInBoxes {
    param($Boxes, [string]$Pattern = '^[0-9A-Z]{8}$')
    foreach ($b in @($Boxes)) {
        $n = ([string]$b.Norm).ToUpperInvariant()
        if ($n -match $Pattern) { return $n }
        $m = [regex]::Match($n, '[0-9A-Z]{8}')
        if ($m.Success) { return $m.Value }
    }
    return ''
}

# ---------------- 统一点击→断言→重试 ----------------
function Invoke-V2ClickAssertRetry {
    param(
        [long]$Hwnd,
        [string]$Step,
        [scriptblock]$Locate,
        [scriptblock]$Assert,
        [int]$MaxTries = 4,
        [int]$AssertTimeoutMs = 5000,
        [int]$AssertPollMs = 350,
        [int]$PostClickMs = 450,
        [int]$JitterPx = 3,
        [string]$AnchorName = ''
    )
    for ($try = 1; $try -le $MaxTries; $try++) {
        $loc = & $Locate
        if ($null -eq $loc) {
            Write-V2Log ("步骤「{0}」第 {1}/{2} 次：定位失败" -f $Step, $try, $MaxTries) 'WARN'
            Start-Sleep -Milliseconds 400
            continue
        }
        $x = [int]$loc.X; $y = [int]$loc.Y
        if ($try -gt 1 -and $JitterPx -gt 0) {
            $x += Get-Random -Minimum (-$JitterPx) -Maximum ($JitterPx + 1)
            $y += Get-Random -Minimum (-$JitterPx) -Maximum ($JitterPx + 1)
        }
        try {
            Invoke-V2Click -Hwnd $Hwnd -ScreenX $x -ScreenY $y -Label ("{0} 第 {1}/{2} 次" -f $Step, $try, $MaxTries)
        } catch {
            Write-V2Log ("步骤「{0}」点击异常: {1}" -f $Step, $_.Exception.Message) 'WARN'
            Start-Sleep -Milliseconds 400
            continue
        }
        Start-Sleep -Milliseconds $PostClickMs
        $deadline = (Get-Date).AddMilliseconds($AssertTimeoutMs)
        while ((Get-Date) -lt $deadline) {
            $ok = & $Assert
            if ($ok) { return $ok }
            Start-Sleep -Milliseconds $AssertPollMs
        }
        Write-V2Log ("步骤「{0}」第 {1}/{2} 次：点击后断言未通过，重新定位/抖动重试" -f $Step, $try, $MaxTries) 'WARN'
    }
    $hint = ''
    if ($AnchorName) { $hint = "；请检查锚点/模板是否还适用：$AnchorName" }
    throw ("点击并断言失败：步骤「{0}」重试 {1} 次仍未到达目标状态{2}" -f $Step, $MaxTries, $hint)
}

# ---------------- 通用步骤上报（UI 步骤灯） ----------------
function Get-V2StepDefinitions {
    $p = Join-Path $script:V2ConfigDir 'steps.json'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    try {
        $cfg = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
        return @($cfg.steps)
    } catch { return @() }
}

function Report-V2Step {
    param(
        [Parameter(Mandatory = $true)][ValidateSet('host', 'guest', 'both')][string]$Role,
        [Parameter(Mandatory = $true)][string]$StepId,
        [Parameter(Mandatory = $true)][ValidateSet('pending', 'running', 'done', 'failed')][string]$Status,
        [string]$Note = ''
    )
    if (-not $StepId -or $StepId -notmatch '^[A-Za-z0-9_\-]+$') {
        try { Write-V2Log ("步骤上报忽略：非法 StepId [{0}]" -f $StepId) 'WARN' } catch { }
        return
    }
    # 配置里找得到就校验角色；找不到也照样写（以后加进配置即可显示），只提示。
    try {
        foreach ($def in @(Get-V2StepDefinitions)) {
            if ([string]$def.id -eq $StepId) {
                $defRole = [string]$def.role
                if ($defRole -ne 'both' -and $Role -ne 'both' -and $defRole -ne $Role) {
                    Write-V2Log ("步骤上报角色不一致：{0} 配置角色={1}，本次 Role={2}" -f $StepId, $defRole, $Role) 'WARN'
                }
                break
            }
        }
    } catch { }
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    $mutex = $null; $hasLock = $false
    try {
        $mutex = New-Object System.Threading.Mutex($false, 'V2StepsFileMutex')
        $hasLock = $mutex.WaitOne(3000)
        if (-not $hasLock) {
            try { Write-V2Log ("步骤上报超时（别的进程占用 steps.json）：{0}" -f $StepId) 'WARN' } catch { }
            return
        }
        $path = Join-Path (Get-V2UiDir) 'steps.json'
        $data = Read-V2Json -Path $path
        if ($null -eq $data) { $data = [pscustomobject]@{} }
        if ($null -eq $data.PSObject.Properties['steps']) {
            $data | Add-Member -NotePropertyName steps -NotePropertyValue ([pscustomobject]@{}) -Force
        }
        $entry = [pscustomobject]@{ status = $Status; note = [string]$Note; at = $ts; role = $Role }
        $data.steps | Add-Member -NotePropertyName $StepId -NotePropertyValue $entry -Force
        $data | Add-Member -NotePropertyName updatedAt -NotePropertyValue $ts -Force
        Write-V2JsonAtomic -Path $path -Data $data
    } catch {
        try { Write-V2Log ("步骤上报失败（{0} {1}）: {2}" -f $StepId, $Status, $_.Exception.Message) 'WARN' } catch { }
    } finally {
        if ($hasLock -and $null -ne $mutex) { try { $mutex.ReleaseMutex() } catch { } }
        if ($null -ne $mutex) { try { $mutex.Dispose() } catch { } }
    }
}
