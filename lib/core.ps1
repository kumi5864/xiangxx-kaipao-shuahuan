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
$script:V2OcrProc    = $null
$script:V2TplCache   = @{}
$script:V2RankLoaded = $false

foreach ($d in @($script:V2OutDir, $script:V2OcrDir, $script:V2LogDir)) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
}

# ---------------- 配置 ----------------
function Get-V2Settings {
    if ($null -eq $script:V2Settings) {
        $p = Join-Path $script:V2ConfigDir 'settings.json'
        if (-not (Test-Path -LiteralPath $p)) { throw "找不到配置: $p" }
        $script:V2Settings = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
    }
    return $script:V2Settings
}

function Get-V2InitConfig {
    if ($null -eq $script:V2InitConfig) {
        $p = Join-Path $script:V2ConfigDir 'init.json'
        if (-not (Test-Path -LiteralPath $p)) { throw "找不到配置: $p" }
        $script:V2InitConfig = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json
    }
    return $script:V2InitConfig
}

function Resolve-V2Path([string]$p) {
    if ([IO.Path]::IsPathRooted($p)) { return $p }
    return (Join-Path $script:V2Root $p)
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

function Get-V2Window {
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
        try { $script:V2OcrProc.StandardInput.Close() } catch { }
        try { if (-not $script:V2OcrProc.HasExited) { $script:V2OcrProc.Kill() } } catch { }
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
    try {
        $fracW = 0.5; $fracH = 0.45
        if ($null -ne $cfg.fullscreen.ocrCropW) { $fracW = [double]$cfg.fullscreen.ocrCropW }
        if ($null -ne $cfg.fullscreen.ocrCropH) { $fracH = [double]$cfg.fullscreen.ocrCropH }
        $cw = [int]($batch.Bitmap.Width * $fracW)
        $ch = [int]($batch.Bitmap.Height * $fracH)
        $ox = [int]($batch.Bitmap.Width - $cw)
        $crop = $batch.Bitmap.Clone((New-Object System.Drawing.Rectangle($ox, 0, $cw, $ch)), $batch.Bitmap.PixelFormat)
        $png = Join-Path $script:V2OcrDir ('{0}_{1}.png' -f $Win.Hwnd, $Tag)
        try { $crop.Save($png, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $crop.Dispose() }
    } finally {
        $batch.Bitmap.Dispose()
    }
    $boxes = @(Invoke-V2Ocr -PngPath $png)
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
    $bmp = [RankCore]::Grab([int]$Win.X, [int]$Win.Y, [int]$Win.W, [int]$Win.H)
    if ($null -eq $bmp) { throw ("抓图失败（hwnd={0}）" -f $Win.Hwnd) }
    return [pscustomobject]@{ Bitmap = $bmp; W = [int]$bmp.Width; H = [int]$bmp.Height }
}

function Save-V2Bitmap {
    param($Bitmap, [string]$Path)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $Bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
}

function Get-V2TemplateBitmap {
    param([string]$Name, [double]$Scale = 1.0)
    $key = ('{0}|{1:F3}' -f $Name, $Scale)
    if ($script:V2TplCache.ContainsKey($key)) { return $script:V2TplCache[$key] }
    $cfg = Get-V2InitConfig
    $entry = $cfg.templates.$Name
    if ($null -eq $entry) { throw "模板配置缺失: $Name" }
    $file = Join-Path $script:V2TplDir ([string]$entry.file)
    if (-not (Test-Path -LiteralPath $file)) { throw "找不到模板图: $file" }
    $bmp = [System.Drawing.Bitmap]::FromFile($file)
    if ([Math]::Abs($Scale - 1.0) -gt 0.01) {
        Initialize-V2RankCore
        try {
            $scaled = [RankCore]::Scale($bmp, $Scale)
            $bmp.Dispose()
            $bmp = $scaled
        } catch { }
    }
    $script:V2TplCache[$key] = $bmp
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

function Set-V2WindowFixed {
    param([long]$Hwnd, [string]$Role)
    $layout = Get-V2LayoutModel
    $pos = Get-V2WindowRolePosition -Layout $layout -Role $Role
    $win = Get-V2Window $Hwnd
    [void](Invoke-V2Focus $win)
    # 先取消最大化/全屏状态，再用“可见区域 = 目标尺寸”的经验边框修正设置。
    [void][V2Win32]::ShowWindow([IntPtr]$Hwnd, 9)
    Start-Sleep -Milliseconds 250
    $flags = 0x0004 -bor 0x0010
    [void][V2Win32]::SetWindowPos([IntPtr]$Hwnd, [IntPtr]::Zero, ($pos.X - 8), $pos.Y, ($layout.TargetW + 16), ($layout.TargetH + 8), $flags)
    Start-Sleep -Milliseconds 700
    $w2 = Get-V2Window $Hwnd
    if ([Math]::Abs($w2.W - $layout.TargetW) -gt 6 -or [Math]::Abs($w2.H - $layout.TargetH) -gt 6) {
        Write-V2Log ("窗口尺寸偏差，重试设置: 期望 {0}x{1}，实际 {2}x{3}" -f $layout.TargetW, $layout.TargetH, $w2.W, $w2.H) 'WARN'
        [void][V2Win32]::SetWindowPos([IntPtr]$Hwnd, [IntPtr]::Zero, ($pos.X - 8), $pos.Y, ($layout.TargetW + 16), ($layout.TargetH + 8), $flags)
        Start-Sleep -Milliseconds 600
        $w2 = Get-V2Window $Hwnd
    }
    if ([Math]::Abs($w2.W - $layout.TargetW) -gt 8 -or [Math]::Abs($w2.H - $layout.TargetH) -gt 8) {
        throw ("无法把窗口设成固定尺寸：期望 {0}x{1}，实际 {2}x{3}（浏览器可能限制了最小宽度）" -f $layout.TargetW, $layout.TargetH, $w2.W, $w2.H)
    }
    Write-V2Log ("窗口已固定: {0} @({1},{2}) {3}x{4}" -f $Role, $w2.X, $w2.Y, $w2.W, $w2.H) 'OK'
    return $w2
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
            if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, $null) }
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
