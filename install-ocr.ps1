#requires -Version 5.1
<#
刷环辅助 v2 — 不含 Python 版：一键安装 / 修复 OCR 环境
====================================================================
功能：
  1. 查找本机 64 位 Python 3.11 / 3.12（推荐 3.11）；没有时尝试用
     winget 或 python.org 官方安装包按当前用户安装 Python 3.11。
  2. 用 pip 安装 rapidocr_onnxruntime==1.4.4 和 onnxruntime==1.32.0。
  3. 备份 config\settings.json，把 ocrPython 指向找到的 python.exe，
     把 ocrDaemon 指向包内 OCR daemon，并清空 ocrPythonFallbacks。
  4. 启动一次 OCR daemon 做冒烟测试，再运行项目自测
     tests\selftest-health.ps1 -WithOcr。
  5. 输出成功/失败和下一步。

只读/只改 OCR 环境相关文件，不会启动界面，不会点击/操作游戏窗口。
可重复运行。

参数：
  -PythonPath <path>    指定 python.exe（优先于自动查找）
  -CheckOnly            只检查，不安装、不改配置、不跑自测
  -SkipPythonInstall    本机没有可用 Python 时不自动安装，只提示
  -SkipPackageInstall   跳过 pip 安装
  -SkipSelfTest         跳过 OCR 自测
  -Reinstall            强制重新安装 pip 依赖
#>
[CmdletBinding()]
param(
    [string]$PythonPath = '',
    [switch]$CheckOnly,
    [switch]$SkipPythonInstall,
    [switch]$SkipPackageInstall,
    [switch]$SkipSelfTest,
    [switch]$Reinstall
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$script:Root = $PSScriptRoot
if (-not $script:Root) { $script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:SettingsPath = Join-Path $script:Root 'config\settings.json'
$script:OcrPipSpecs = @('rapidocr_onnxruntime==1.4.4', 'onnxruntime==1.32.0')
$script:RapidOcrWanted = '1.4.4'
$script:OnnxRuntimeWanted = '1.32.0'
$script:RejectedPythons = New-Object System.Collections.Generic.List[string]
$script:SawStoreStub = $false
$script:StepNo = 0
$script:DaemonRel = $null
$script:PythonExe = $null
$script:BackupPath = $null

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
try { $Host.UI.RawUI.WindowTitle = '刷环辅助 v2 - OCR 环境安装' } catch { }

# ---------------- 输出小工具 ----------------
function Write-Head([string]$Text, [string]$Color = 'Cyan') { Write-Host $Text -ForegroundColor $Color }
function Write-Step([string]$Text) {
    $script:StepNo++
    Write-Host ''
    Write-Host ("[{0}] {1}" -f $script:StepNo, $Text) -ForegroundColor Cyan
}
function Write-Ok([string]$Text) { Write-Host ("  [OK] " + $Text) -ForegroundColor Green }
function Write-Note([string]$Text) { Write-Host ("  [注意] " + $Text) -ForegroundColor Yellow }
function Write-Bad([string]$Text) { Write-Host ("  [失败] " + $Text) -ForegroundColor Red }

# ---------------- 原生命令（避免 PS 5.1 把 stderr 当终止错误） ----------------
function Invoke-NativeCapture {
    param(
        [string]$FilePath,
        [string[]]$ArgumentList,
        [switch]$NoStderr
    )
    $ErrorActionPreference = 'Continue'
    try {
        if ($NoStderr) {
            $out = & $FilePath @ArgumentList 2>$null
        } else {
            $out = & $FilePath @ArgumentList 2>&1
        }
        $code = $LASTEXITCODE
    } catch {
        return [pscustomobject]@{ Code = -1; Output = @([string]$_.Exception.Message) }
    }
    return [pscustomobject]@{ Code = [int]$code; Output = @($out) }
}

function Invoke-Streamed {
    param([string]$FilePath, [string[]]$ArgumentList)
    $ErrorActionPreference = 'Continue'
    & $FilePath @ArgumentList 2>&1 | ForEach-Object { Write-Host ("    " + [string]$_) -ForegroundColor DarkGray }
    return $LASTEXITCODE
}

# ---------------- 配置 ----------------
function Read-Settings {
    if (-not (Test-Path -LiteralPath $script:SettingsPath -PathType Leaf)) {
        throw ("找不到配置文件：{0}（请确认在解压后的「刷环辅助」目录里运行）" -f $script:SettingsPath)
    }
    $raw = Get-Content -Raw -Encoding UTF8 -LiteralPath $script:SettingsPath
    try { $obj = $raw | ConvertFrom-Json } catch {
        throw ("config\settings.json 不是有效的 JSON：{0}" -f $_.Exception.Message)
    }
    if ($null -eq $obj) { throw 'config\settings.json 内容为空' }
    return $obj
}

function Resolve-PackagePath {
    param([string]$PathText)
    if ([string]::IsNullOrWhiteSpace($PathText)) { return '' }
    if ([IO.Path]::IsPathRooted($PathText)) { return $PathText }
    return (Join-Path $script:Root $PathText)
}

# ---------------- Python 探测 ----------------
function Get-PythonInfo {
    param([string]$Exe)
    if ([string]::IsNullOrWhiteSpace($Exe)) { return $null }
    $Exe = $Exe.Trim().Trim('"')
    $resolved = $null
    if (Test-Path -LiteralPath $Exe -PathType Leaf) {
        try { $resolved = (Resolve-Path -LiteralPath $Exe -ErrorAction Stop).Path } catch { return $null }
    } else {
        try {
            $cmd = Get-Command -Name $Exe -ErrorAction Stop
            if ($cmd.CommandType -eq 'Application' -and $cmd.Source) { $resolved = $cmd.Source }
        } catch { return $null }
    }
    if (-not $resolved -or -not (Test-Path -LiteralPath $resolved -PathType Leaf)) { return $null }
    # Microsoft Store 的 python.exe 是 0 字节的重解析点/占位符，直接执行可能弹出商店
    try {
        $item = Get-Item -LiteralPath $resolved -Force -ErrorAction Stop
        if ($item.Length -eq 0) { $script:SawStoreStub = $true; return $null }
    } catch { return $null }

    # 注意：Windows PowerShell 5.1 向原生程序传参时不会转义内层双引号，Python 代码里只用单引号
    $probe = "import sys, struct; print('%d|%d|%d|%d|%s' % (sys.version_info[0], sys.version_info[1], sys.version_info[2], struct.calcsize('P') * 8, sys.executable))"
    $r = Invoke-NativeCapture -FilePath $resolved -ArgumentList @('-c', $probe) -NoStderr
    if ($r.Code -ne 0) { return $null }
    $line = [string](@($r.Output) | Where-Object { ([string]$_).Trim() } | Select-Object -First 1)
    if (-not $line) { return $null }
    $parts = $line.Trim().Split('|')
    if ($parts.Count -lt 5) { return $null }
    try {
        $info = [pscustomobject]@{
            Version = ('{0}.{1}.{2}' -f [int]$parts[0], [int]$parts[1], [int]$parts[2])
            Major   = [int]$parts[0]
            Minor   = [int]$parts[1]
            Patch   = [int]$parts[2]
            Bits    = [int]$parts[3]
            Exe     = [string]$parts[4]
            FoundAs = $resolved
        }
    } catch { return $null }
    if ([string]::IsNullOrWhiteSpace($info.Exe) -or -not (Test-Path -LiteralPath $info.Exe -PathType Leaf)) { $info.Exe = $resolved }
    return $info
}

function Test-PythonUsable {
    param($Info)
    if ($null -eq $Info) { return $false }
    return ($Info.Major -eq 3 -and $Info.Minor -ge 11 -and $Info.Minor -le 12 -and $Info.Bits -eq 64)
}

function Get-PythonCandidates {
    $list = New-Object System.Collections.Generic.List[string]
    $add = {
        param([string]$p)
        if (-not [string]::IsNullOrWhiteSpace($p)) { [void]$list.Add(([string]$p).Trim().Trim('"')) }
    }

    # 1) 当前 settings.json 里已经配置的 Python（重复运行时可以直接沿用）
    try {
        $cfg = Read-Settings
        if ($cfg.ocrPython) { & $add (Resolve-PackagePath ([string]$cfg.ocrPython)) }
    } catch { }

    # 2) py 启动器（python.org 安装器自带）
    $pyCmd = Get-Command -Name 'py.exe' -ErrorAction SilentlyContinue
    if ($pyCmd) {
        foreach ($ver in @('-3.11', '-3.12', '-3')) {
            $r = Invoke-NativeCapture -FilePath $pyCmd.Source -ArgumentList @($ver, '-c', 'import sys; print(sys.executable)') -NoStderr
            if ($r.Code -eq 0) {
                $p = [string](@($r.Output) | Where-Object { ([string]$_).Trim() } | Select-Object -First 1)
                if ($p) { & $add $p.Trim() }
            }
        }
    }

    # 3) PATH 里的 python / python3
    foreach ($name in @('python.exe', 'python3.exe')) {
        $cmds = @(Get-Command -Name $name -All -ErrorAction SilentlyContinue)
        foreach ($cmd in $cmds) {
            if ($cmd.CommandType -eq 'Application' -and $cmd.Source) { & $add $cmd.Source }
        }
    }

    # 4) 注册表（python.org / 微软商店安装的 Python 一般会登记）
    foreach ($hivePath in @('HKCU:\Software\Python\PythonCore', 'HKLM:\Software\Python\PythonCore')) {
        if (-not (Test-Path -LiteralPath $hivePath)) { continue }
        $versionKeys = @(Get-ChildItem -LiteralPath $hivePath -ErrorAction SilentlyContinue)
        foreach ($vk in $versionKeys) {
            try {
                $ipPath = Join-Path $vk.PSPath 'InstallPath'
                $props = Get-ItemProperty -LiteralPath $ipPath -ErrorAction SilentlyContinue
                if ($null -eq $props) { continue }
                $exe = [string]$props.ExecutablePath
                if (-not $exe) {
                    $def = [string]$props.'(default)'
                    if ($def) { $exe = Join-Path $def 'python.exe' }
                }
                if ($exe) { & $add $exe }
            } catch { }
        }
    }

    # 5) 常见安装目录
    $dirs = New-Object System.Collections.Generic.List[string]
    if ($env:LOCALAPPDATA) { [void]$dirs.Add((Join-Path $env:LOCALAPPDATA 'Programs\Python')) }
    if ($env:ProgramFiles) { [void]$dirs.Add((Join-Path $env:ProgramFiles 'Python')) }
    [void]$dirs.Add('C:\')
    foreach ($d in $dirs) {
        foreach ($name in @('Python311', 'Python312')) {
            & $add (Join-Path (Join-Path $d $name) 'python.exe')
        }
    }
    return $list
}

function Find-UsablePython {
    $script:RejectedPythons.Clear()
    $seen = @{}
    foreach ($c in (Get-PythonCandidates)) {
        $key = ([string]$c).ToLowerInvariant()
        if (-not $key -or $seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $info = Get-PythonInfo -Exe $c
        if ($null -eq $info) { continue }
        $key2 = ([string]$info.Exe).ToLowerInvariant()
        if ($key2 -ne $key -and $seen.ContainsKey($key2)) { continue }
        $seen[$key2] = $true
        if (Test-PythonUsable -Info $info) { return $info }
        [void]$script:RejectedPythons.Add(("{0}（Python {1}，{2} 位）" -f $info.Exe, $info.Version, $info.Bits))
    }
    return $null
}

function Install-PythonAutomatically {
    param([string]$Reason)
    Write-Note $Reason
    $winget = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Host '  尝试用 winget 安装 Python 3.11（当前用户；如弹出权限提示请按提示允许）...'
        $code = Invoke-Streamed -FilePath $winget.Source -ArgumentList @(
            'install', '--id', 'Python.Python.3.11', '--exact', '--scope', 'user',
            '--accept-source-agreements', '--accept-package-agreements', '--silent'
        )
        Write-Note ("winget 退出码: {0}" -f $code)
        $info = Find-UsablePython
        if ($info) { return $info }
        Write-Note 'winget 没有装出可用的 Python 3.11，改用 python.org 官方安装包。'
    } else {
        Write-Note '本机没有 winget，改用 python.org 官方安装包。'
    }

    $url = 'https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe'
    $installer = Join-Path $env:TEMP 'python-3.11.9-amd64.exe'
    try {
        $haveInstaller = $false
        if (Test-Path -LiteralPath $installer -PathType Leaf) {
            if ((Get-Item -LiteralPath $installer -Force).Length -gt 20MB) { $haveInstaller = $true }
        }
        if (-not $haveInstaller) {
            Write-Host '  从 python.org 下载 Python 3.11.9（64 位）安装包（约 25MB）...'
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
            Invoke-WebRequest -Uri $url -OutFile $installer -UseBasicParsing -TimeoutSec 600
        }
        if (-not (Test-Path -LiteralPath $installer -PathType Leaf)) { throw '安装包下载后不存在' }
        Write-Host '  静默安装到当前用户目录（一般不需要管理员权限，可能需要 1~2 分钟）...'
        $p = Start-Process -FilePath $installer -ArgumentList @(
            '/quiet', 'InstallAllUsers=0', 'PrependPath=1', 'Include_pip=1',
            'Include_test=0', 'Include_launcher=0', 'AssociateFiles=0', 'Shortcuts=0'
        ) -Wait -PassThru
        if ($p.ExitCode -ne 0) { throw ("安装程序退出码 {0}" -f $p.ExitCode) }
    } catch {
        Write-Note ("自动安装 Python 失败：{0}" -f $_.Exception.Message)
        return $null
    }
    return (Find-UsablePython)
}

# ---------------- OCR 依赖 ----------------
function Get-OcrPackageStatus {
    param([string]$PyExe)
    $probe = "import importlib.metadata as m; import rapidocr_onnxruntime, onnxruntime; print(m.version('rapidocr_onnxruntime') + '|' + m.version('onnxruntime'))"
    $r = Invoke-NativeCapture -FilePath $PyExe -ArgumentList @('-c', $probe)
    $text = (@($r.Output) | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
    if ($r.Code -ne 0) {
        return [pscustomobject]@{ Ok = $false; RapidOcr = ''; OnnxRuntime = ''; Output = $text }
    }
    $line = [string](@($r.Output) | Where-Object { ([string]$_).Trim() } | Select-Object -Last 1)
    $parts = $line.Trim().Split('|')
    if ($parts.Count -lt 2) {
        return [pscustomobject]@{ Ok = $false; RapidOcr = ''; OnnxRuntime = ''; Output = $text }
    }
    return [pscustomobject]@{ Ok = $true; RapidOcr = [string]$parts[0]; OnnxRuntime = [string]$parts[1]; Output = $text }
}

function Ensure-Pip {
    param([string]$PyExe)
    $r = Invoke-NativeCapture -FilePath $PyExe -ArgumentList @('-m', 'pip', '--version')
    if ($r.Code -eq 0) { return $true }
    Write-Note '该 Python 没有可用的 pip，尝试 ensurepip 修复...'
    $code = Invoke-Streamed -FilePath $PyExe -ArgumentList @('-m', 'ensurepip', '--upgrade')
    $r2 = Invoke-NativeCapture -FilePath $PyExe -ArgumentList @('-m', 'pip', '--version')
    if ($r2.Code -ne 0) {
        Write-Note 'ensurepip 也没能装出 pip。请重新安装 Python 3.11/3.12，安装时勾选 pip。'
        return $false
    }
    return $true
}

function Install-OcrPackages {
    param([string]$PyExe)
    $baseArgs = @('-m', 'pip', 'install', '--disable-pip-version-check', '--no-warn-script-location', '--timeout', '60', '--retries', '2') + $script:OcrPipSpecs
    if ($Reinstall) { $baseArgs = $baseArgs + @('--force-reinstall') }
    $attempts = @(
        @{ Name = 'PyPI 官方源'; Args = $baseArgs },
        @{ Name = '清华镜像'; Args = $baseArgs + @('-i', 'https://pypi.tuna.tsinghua.edu.cn/simple') },
        @{ Name = '阿里镜像'; Args = $baseArgs + @('-i', 'https://mirrors.aliyun.com/pypi/simple/') },
        @{ Name = '当前用户目录（--user）'; Args = $baseArgs + @('--user') }
    )
    foreach ($a in $attempts) {
        Write-Host ("  尝试 pip 安装：{0}" -f $a.Name) -ForegroundColor Gray
        $code = Invoke-Streamed -FilePath $PyExe -ArgumentList $a.Args
        if ($code -eq 0) {
            Write-Ok ("pip 安装完成（{0}）" -f $a.Name)
            return $true
        }
        Write-Note ("pip 安装未成功（退出码 {0}）" -f $code)
    }
    return $false
}

# ---------------- OCR 冒烟测试 ----------------
function Find-SmokeImage {
    $refs = Join-Path $script:Root 'tests\refs'
    if (-not (Test-Path -LiteralPath $refs -PathType Container)) { return $null }
    foreach ($name in @('restart_kicked_user.png', 'restart_network_user.png')) {
        $p = Join-Path $refs $name
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    $first = Get-ChildItem -LiteralPath $refs -Filter '*.png' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($first) { return $first.FullName }
    return $null
}

function Invoke-OcrDaemonSmoke {
    param(
        [string]$PyExe,
        [string]$DaemonRelPath,
        [string]$ImagePath
    )
    $daemonPath = Join-Path $script:Root $DaemonRelPath
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $PyExe
    $psi.Arguments = '"' + $daemonPath + '"'
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    try {
        $readyTask = $proc.StandardOutput.ReadLineAsync()
        if (-not $readyTask.Wait(180000)) { throw 'OCR daemon 启动超时（180 秒内没有输出 READY）' }
        $ready = $readyTask.Result
        if ($ready -ne 'READY') { throw ("OCR daemon 未就绪（收到: [{0}]）" -f $ready) }

        $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($ImagePath))
        $bytes = [System.Text.Encoding]::ASCII.GetBytes($b64 + "`n")
        $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
        $proc.StandardInput.BaseStream.Flush()

        $lineTask = $proc.StandardOutput.ReadLineAsync()
        if (-not $lineTask.Wait(180000)) { throw 'OCR 识别超时（180 秒）' }
        $line = $lineTask.Result
        if (-not $line) { throw 'OCR daemon 已退出或没有输出结果' }
        $raw = $line | ConvertFrom-Json
        $rawItems = @($raw)
        $errItems = @($rawItems | Where-Object { $null -ne $_ -and $null -ne $_.error })
        if ($errItems.Count -ge 1) { throw ('OCR 返回错误: ' + [string]$errItems[0].error) }
        $items = @($rawItems | Where-Object { $null -ne $_ -and $null -ne $_.t })
        if ($items.Count -lt 1) { throw 'OCR 没有识别出任何文字' }
        return $items
    } finally {
        try { if ($proc -and -not $proc.HasExited) { $proc.Kill() } } catch { }
        try { $proc.Dispose() } catch { }
    }
}

function Invoke-OcrModuleSmoke {
    param([string]$PyExe)
    $probe = "from rapidocr_onnxruntime import RapidOCR; RapidOCR(); print('OCR_SMOKE_OK')"
    $r = Invoke-NativeCapture -FilePath $PyExe -ArgumentList @('-c', $probe)
    foreach ($line in @($r.Output)) { Write-Host ("    " + [string]$line) -ForegroundColor DarkGray }
    if ($r.Code -ne 0) { throw 'OCR 模块初始化失败（rapidocr_onnxruntime 无法加载模型）' }
    $okLine = @($r.Output | Where-Object { ([string]$_).Trim() -eq 'OCR_SMOKE_OK' })
    if ($okLine.Count -lt 1) { throw 'OCR 模块测试没有返回预期结果' }
}

# ---------------- 主流程 ----------------
function Invoke-Main {
    Write-Head '============================================================'
    Write-Head ' 刷环辅助 v2 — Python / OCR 环境一键安装（不含 Python 版）'
    Write-Head '============================================================'
    Write-Host ("包目录 : {0}" -f $script:Root)
    if ($CheckOnly) { Write-Note '当前为 -CheckOnly：只检查，不安装、不改配置、不跑自测。' }

    Write-Step '检查安装包文件'
    if (-not (Test-Path -LiteralPath (Join-Path $script:Root 'lib\core.ps1') -PathType Leaf)) {
        throw '这里不像是解压后的「刷环辅助」目录（缺少 lib\core.ps1）。请先完整解压，再进入 刷环辅助 文件夹运行。'
    }
    foreach ($cand in @('python\ocr_daemon.py', 'tools\ocr_daemon.py')) {
        if (Test-Path -LiteralPath (Join-Path $script:Root $cand) -PathType Leaf) { $script:DaemonRel = $cand; break }
    }
    if (-not $script:DaemonRel) { throw '找不到 OCR daemon（python\ocr_daemon.py 或 tools\ocr_daemon.py），安装包不完整。' }
    Write-Ok ("OCR daemon: {0}" -f $script:DaemonRel)
    $null = Read-Settings
    Write-Ok 'config\settings.json 可读取'
    if (-not (Test-Path -LiteralPath (Join-Path $script:Root 'tests\selftest-health.ps1') -PathType Leaf)) {
        Write-Note '未找到 tests\selftest-health.ps1；自测时只能做 Python 模块冒烟。'
    }

    Write-Step '查找可用的 Python（64 位 3.11 / 3.12）'
    $py = $null
    if ($PythonPath) {
        Write-Host ("  指定路径: {0}" -f $PythonPath)
        $py = Get-PythonInfo -Exe $PythonPath
        if ($null -eq $py) {
            Write-Bad ("指定的路径不是可用的 python.exe：{0}" -f $PythonPath)
            Write-Host '  请检查路径，或去掉 -PythonPath 让脚本自动查找。'
            exit 1
        }
        if (-not (Test-PythonUsable -Info $py)) {
            Write-Bad ("指定的 Python 不适用：{0}（Python {1}，{2} 位）。" -f $py.Exe, $py.Version, $py.Bits)
            Write-Host '  需要 64 位 Python 3.11 或 3.12（推荐 3.11）。rapidocr_onnxruntime 1.4.4 不支持 3.13+，onnxruntime 没有 32 位包。'
            exit 1
        }
    } else {
        $py = Find-UsablePython
        if ($null -eq $py) {
            if ($script:RejectedPythons.Count -gt 0) {
                Write-Note '本机发现了这些 Python，但版本/位数不适用：'
                foreach ($r in $script:RejectedPythons) { Write-Host ("    - {0}" -f $r) }
            }
            if ($script:SawStoreStub) {
                Write-Note '检测到 Microsoft Store 的 python 占位符（没有真正可用），已忽略；若你用商店版 Python，可用 -PythonPath 指向它的 python.exe。'
            }
            Write-Bad '没有找到可用的 64 位 Python 3.11/3.12。'
            if ($CheckOnly) {
                Write-Host '  请先安装 64 位 Python 3.11/3.12，再运行 安装OCR环境.bat。'
                exit 1
            }
            if ($SkipPythonInstall) {
                Write-Host '  当前用了 -SkipPythonInstall：不自动安装。请手动装好后重跑，或用 -PythonPath 指定。'
                exit 1
            }
            Write-Step '自动安装 Python 3.11（当前用户）'
            $py = Install-PythonAutomatically -Reason '需要联网下载；不需要管理员权限的当前用户安装会优先尝试。'
            if ($null -eq $py) {
                Write-Bad '自动安装 Python 没有成功（或安装后仍找不到可用的 python.exe）。'
                Write-Host '  请手动安装 64 位 Python 3.11（推荐）或 3.12：'
                Write-Host '    https://www.python.org/downloads/windows/'
                Write-Host '    （下载 Python 3.11.9 64-bit installer；安装时勾选 Add python.exe to PATH 和 pip，'
                Write-Host '      选 Install Now / 当前用户即可，一般不需要管理员权限）'
                Write-Host '  装好后重新运行 安装OCR环境.bat；如果装在自定义位置，用 -PythonPath 指定 python.exe。'
                exit 1
            }
        }
    }
    if ($null -eq $py) { exit 1 }
    $script:PythonExe = [string]$py.Exe
    Write-Ok ("使用 Python: {0}（Python {1}，{2} 位）" -f $py.Exe, $py.Version, $py.Bits)

    Write-Step '检查 OCR Python 依赖'
    $status = Get-OcrPackageStatus -PyExe $script:PythonExe
    $needInstall = $false
    if ($status.Ok) {
        Write-Host ("  已安装: rapidocr_onnxruntime {0}, onnxruntime {1}" -f $status.RapidOcr, $status.OnnxRuntime)
        if ($status.RapidOcr -ne $script:RapidOcrWanted -or $status.OnnxRuntime -ne $script:OnnxRuntimeWanted -or $Reinstall) {
            $needInstall = $true
            if ($status.RapidOcr -ne $script:RapidOcrWanted -or $status.OnnxRuntime -ne $script:OnnxRuntimeWanted) {
                Write-Note ("版本与目标不一致（目标: rapidocr_onnxruntime {0} / onnxruntime {1}）" -f $script:RapidOcrWanted, $script:OnnxRuntimeWanted)
            }
            if ($Reinstall) { Write-Note '-Reinstall：强制重新安装依赖。' }
        }
    } else {
        Write-Note '当前环境缺少依赖（或导入失败）：'
        $tail = @($status.Output -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 6)
        foreach ($line in $tail) { Write-Host ("    " + $line) -ForegroundColor DarkGray }
        $needInstall = $true
    }

    if ($CheckOnly) {
        Write-Step '检查 config\settings.json'
        $cfg = Read-Settings
        $cfgPyPath = Resolve-PackagePath ([string]$cfg.ocrPython)
        $cfgDaemonPath = Resolve-PackagePath ([string]$cfg.ocrDaemon)
        $resolvedPyPath = ''
        if ($cfgPyPath -and (Test-Path -LiteralPath $cfgPyPath -PathType Leaf)) {
            try { $resolvedPyPath = (Resolve-Path -LiteralPath $cfgPyPath).Path } catch { }
        }
        $cfgOk = ($resolvedPyPath -ne '') -and ($resolvedPyPath -ieq $py.Exe) -and (Test-Path -LiteralPath $cfgDaemonPath -PathType Leaf)
        $fbs = @($cfg.ocrPythonFallbacks | Where-Object { $_ })
        Write-Host ("  ocrPython = {0}" -f [string]$cfg.ocrPython)
        Write-Host ("  ocrDaemon = {0}" -f [string]$cfg.ocrDaemon)
        Write-Host ("  ocrPythonFallbacks = [{0}]" -f (($fbs | ForEach-Object { [string]$_ }) -join ', '))
        if ($resolvedPyPath -eq '') { Write-Note 'ocrPython 指向的文件不存在。' }
        elseif ($resolvedPyPath -ine $py.Exe) { Write-Note 'ocrPython 指向的 Python 与本次检测到的不一致（可能仍可用）。' }
        if (-not (Test-Path -LiteralPath $cfgDaemonPath -PathType Leaf)) { Write-Note 'ocrDaemon 指向的文件不存在。' }
        if ($fbs.Count -gt 0) { Write-Note 'ocrPythonFallbacks 不为空（安装脚本会清空它）。'; $cfgOk = $false }
        if ($needInstall) { Write-Bad '依赖不满足（见上）。运行 install-ocr.ps1（不加 -CheckOnly）可安装/修复。' }
        if (-not $cfgOk) { Write-Bad 'settings.json 未指向可用的 Python/daemon，或仍有回退路径。' }
        if ($needInstall -or -not $cfgOk) { exit 1 }
        Write-Ok '检查通过：Python、依赖、配置均可用。'
        exit 0
    }

    if ($needInstall) {
        if ($SkipPackageInstall) {
            Write-Note '当前用了 -SkipPackageInstall：跳过 pip 安装。'
        } else {
            if (-not (Ensure-Pip -PyExe $script:PythonExe)) {
                Write-Bad 'pip 不可用，无法安装依赖。'
                Write-Host '  请重新安装 Python 3.11/3.12（安装时勾选 pip），或手动修复 pip 后重跑。'
                exit 1
            }
            $ok = Install-OcrPackages -PyExe $script:PythonExe
            if (-not $ok) {
                Write-Bad 'pip 安装失败。'
                Write-Host '  可能原因：网络/代理/SSL 被拦、杀毒软件拦截、磁盘空间不足、Python 安装目录不可写。'
                Write-Host '  处理建议：检查网络后重跑；把 刷环辅助 和 Python 目录加入杀软白名单；或手动运行：'
                Write-Host ('    "{0}" -m pip install rapidocr_onnxruntime==1.4.4 onnxruntime==1.32.0' -f $script:PythonExe)
                Write-Host '  仍失败可加：-i https://pypi.tuna.tsinghua.edu.cn/simple'
                exit 1
            }
            $status = Get-OcrPackageStatus -PyExe $script:PythonExe
            if (-not $status.Ok) {
                Write-Bad 'pip 安装完成但依赖仍然无法导入。'
                $tail = @($status.Output -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 8)
                foreach ($line in $tail) { Write-Host ("    " + $line) -ForegroundColor DarkGray }
                Write-Host '  请把上面的报错发给 AI 或检查杀软拦截/磁盘空间后重跑。'
                exit 1
            }
            if ($status.RapidOcr -ne $script:RapidOcrWanted -or $status.OnnxRuntime -ne $script:OnnxRuntimeWanted) {
                Write-Note ("已安装版本与目标略有不同（rapidocr_onnxruntime {0}, onnxruntime {1}），继续用自测确认。" -f $status.RapidOcr, $status.OnnxRuntime)
            }
            Write-Ok ("依赖就绪: rapidocr_onnxruntime {0}, onnxruntime {1}" -f $status.RapidOcr, $status.OnnxRuntime)
        }
    } else {
        Write-Ok '依赖版本符合要求，无需安装。'
    }

    Write-Step '写入 config\settings.json（先备份）'
    $desiredPy = $script:PythonExe
    $desiredDaemon = [string]$script:DaemonRel
    $cfgChanged = $false
    $cfg = Read-Settings
    $curPy = [string]$cfg.ocrPython
    $curDaemon = [string]$cfg.ocrDaemon
    $curFb = @($cfg.ocrPythonFallbacks | Where-Object { $_ })
    $same = ($curPy -ieq $desiredPy) -and ($curDaemon -ieq $desiredDaemon) -and ($curFb.Count -eq 0)
    if ($same) {
        Write-Ok '配置已经是目标值，无需修改。'
    } else {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $backup = Join-Path (Split-Path -Parent $script:SettingsPath) ('settings.json.bak-' + $stamp)
        $n = 1
        while (Test-Path -LiteralPath $backup) { $backup = $backup + '-' + $n; $n++ }
        Copy-Item -LiteralPath $script:SettingsPath -Destination $backup -Force -ErrorAction Stop
        $script:BackupPath = $backup
        Write-Ok ("已备份原配置: {0}" -f (Split-Path -Leaf $backup))
        $cfg | Add-Member -MemberType NoteProperty -Name 'ocrPython' -Value $desiredPy -Force
        $cfg | Add-Member -MemberType NoteProperty -Name 'ocrDaemon' -Value $desiredDaemon -Force
        $cfg | Add-Member -MemberType NoteProperty -Name 'ocrPythonFallbacks' -Value @() -Force
        $json = $cfg | ConvertTo-Json -Depth 20
        [IO.File]::WriteAllText($script:SettingsPath, $json + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
        $cfgChanged = $true
        Write-Ok '已写入 ocrPython / ocrDaemon，并清空 ocrPythonFallbacks。'
    }
    $chk = Read-Settings
    $fbChk = @($chk.ocrPythonFallbacks | Where-Object { $_ })
    if (([string]$chk.ocrPython) -ine $desiredPy -or ([string]$chk.ocrDaemon) -ine $desiredDaemon -or $fbChk.Count -ne 0) {
        throw '写入后校验失败：settings.json 内容与预期不一致，请从备份恢复后重试。'
    }
    Write-Host ("  ocrPython = {0}" -f [string]$chk.ocrPython)
    Write-Host ("  ocrDaemon = {0}" -f [string]$chk.ocrDaemon)
    Write-Host '  ocrPythonFallbacks = []'

    if (-not $SkipSelfTest) {
        Write-Step '启动 OCR daemon 做冒烟测试'
        $img = Find-SmokeImage
        if ($img) {
            $items = @(Invoke-OcrDaemonSmoke -PyExe $script:PythonExe -DaemonRelPath $script:DaemonRel -ImagePath $img)
            $preview = @($items | Select-Object -First 5 | ForEach-Object { [string]$_.t }) -join ' / '
            Write-Ok ("OCR daemon 正常：{0} 识别到 {1} 段文字（{2}）" -f (Split-Path -Leaf $img), $items.Count, $preview)
        } else {
            Write-Note '包内没有 tests\refs 参考图，改用 Python 模块加载测试。'
            Invoke-OcrModuleSmoke -PyExe $script:PythonExe
            Write-Ok 'rapidocr_onnxruntime 可以加载并初始化模型。'
        }

        $selftest = Join-Path $script:Root 'tests\selftest-health.ps1'
        if (Test-Path -LiteralPath $selftest -PathType Leaf) {
            Write-Step '运行项目 OCR 自测（只读图片，不点游戏）'
            $outDir = Join-Path $script:Root 'out'
            $outExisted = Test-Path -LiteralPath $outDir
            $psExe = Get-Command -Name 'powershell.exe' -ErrorAction SilentlyContinue
            if (-not $psExe) { $psExe = Get-Command -Name 'pwsh.exe' -ErrorAction SilentlyContinue }
            if (-not $psExe) {
                Write-Note '找不到 powershell.exe，跳过项目集成自测（daemon 冒烟已通过）。'
            } else {
                & $psExe.Source -NoProfile -ExecutionPolicy Bypass -File $selftest -WithOcr
                $testCode = $LASTEXITCODE
                if ($testCode -ne 0) {
                    Write-Bad ("tests\selftest-health.ps1 -WithOcr 失败（退出码 {0}）。" -f $testCode)
                    Write-Host '  OCR 自测没有通过；请看上面的输出。常见原因：依赖缺文件、杀软拦截、参考图缺失、磁盘空间不足。'
                    Write-Host '  可重跑: powershell -NoProfile -ExecutionPolicy Bypass -File .\install-ocr.ps1 -Reinstall'
                    exit 1
                }
                if (-not $outExisted) {
                    try { Remove-Item -LiteralPath $outDir -Recurse -Force -ErrorAction SilentlyContinue } catch { }
                }
                Write-Ok '项目 OCR 自测通过。'
            }
        } else {
            Write-Note '未找到 tests\selftest-health.ps1，跳过项目集成自测（daemon 冒烟已通过）。'
        }
    } else {
        Write-Note '-SkipSelfTest：已跳过 OCR 自测（配置和依赖已就绪，建议有空重跑一次）。'
    }

    Write-Head ''
    Write-Head '============================================================' Green
    Write-Head ' 安装完成：OCR 环境可用' Green
    Write-Head '============================================================' Green
    Write-Host ("  Python     : {0}（Python {1}，{2} 位）" -f $py.Exe, $py.Version, $py.Bits)
    Write-Host ("  OCR 依赖   : rapidocr_onnxruntime {0} + onnxruntime {1}" -f $status.RapidOcr, $status.OnnxRuntime)
    Write-Host ("  OCR daemon : {0}" -f $script:DaemonRel)
    Write-Host ("  配置文件   : {0}" -f $script:SettingsPath)
    if ($cfgChanged -and $script:BackupPath) { Write-Host ("  配置备份   : {0}" -f $script:BackupPath) }
    Write-Host ''
    Write-Host '  下一步：双击 刷环辅助\启动.bat 打开界面使用。' -ForegroundColor Green
    Write-Host '  以后如果 OCR 报错，先重跑本脚本看提示；只检查可加 -CheckOnly。'
    exit 0
}

try {
    Invoke-Main
} catch {
    Write-Bad ("安装过程中出错：{0}" -f $_.Exception.Message)
    $lineNo = $_.InvocationInfo.ScriptLineNumber
    if ($lineNo) { Write-Host ("  （脚本第 {0} 行）" -f $lineNo) -ForegroundColor DarkGray }
    Write-Host '  常见处理：确认在解压后的 刷环辅助 文件夹里运行、确认 config\settings.json 没被改坏、'
    Write-Host '  检查网络/权限/杀软拦截后重跑。也可以把完整输出发给 AI 或管理员排查。'
    exit 1
}
