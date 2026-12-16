# ============================================================
# v2 / ai.ps1
# AI 接入（只读诊断）：
#   - config\ai.json：OpenAI 兼容接口（DeepSeek / OpenAI / 本地 Ollama 等）
#     API Key 用 Windows DPAPI 加密保存（仅当前 Windows 用户可以解密）。
#   - 打包现场：两张窗口截图 + 页面状态 + OCR 文本 + 模板匹配诊断 + 最近日志/步骤/计数器。
#   - 手动兜底：不配置 API 也能导出诊断包（prompt.md + 图片），发给任意 AI。
#   - 安全边界：AI 只做只读诊断建议；不点击游戏、不改配置、不会绕过
#     「异地登录立即停止」「掉线初始化两窗口」等硬规则。
# 依赖 core.ps1 + state.ps1 + health.ps1；模板诊断可选依赖 template-maint.ps1。
# ============================================================

function Get-V2AiDir {
    $d = Join-Path $script:V2OutDir 'ai'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    return $d
}

function Get-V2AiConfigPath {
    return (Join-Path $script:V2ConfigDir 'ai.json')
}

function Get-V2AiReadProp {
    param($Obj, [string]$Name, $Default = $null)
    if ($null -eq $Obj) { return $Default }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -eq $p -or $null -eq $p.Value) { return $Default }
    return $p.Value
}

function Protect-V2AiKey {
    param([string]$Plain)
    if (-not $Plain) { return '' }
    try {
        Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
        $bytes = [Text.Encoding]::UTF8.GetBytes($Plain)
        $enc = [System.Security.Cryptography.ProtectedData]::Protect($bytes, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [Convert]::ToBase64String($enc)
    } catch {
        throw ("保存 API Key 失败（Windows 用户加密不可用）：{0}" -f $_.Exception.Message)
    }
}

function Unprotect-V2AiKey {
    param([string]$Encrypted)
    if (-not $Encrypted) { return '' }
    try {
        Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
        $bytes = [Convert]::FromBase64String($Encrypted)
        $dec = [System.Security.Cryptography.ProtectedData]::Unprotect($bytes, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        return [Text.Encoding]::UTF8.GetString($dec)
    } catch { return '' }
}

function Get-V2AiConfig {
    $p = Get-V2AiConfigPath
    $raw = $null
    if (Test-Path -LiteralPath $p) {
        try { $raw = Get-Content -Raw -Encoding UTF8 -LiteralPath $p | ConvertFrom-Json } catch { $raw = $null }
    }
    $mode = [string](Get-V2AiReadProp $raw 'mode' 'api')
    if ($mode -ne 'local') { $mode = 'api' }
    $localFile = [string](Get-V2AiReadProp $raw 'localFile' '')
    $localArgs = [string](Get-V2AiReadProp $raw 'localArgs' '')
    $localTimeout = 180
    try { $localTimeout = [int](Get-V2AiReadProp $raw 'localTimeoutSec' 180) } catch { }
    if ($localTimeout -lt 10) { $localTimeout = 10 }; if ($localTimeout -gt 3600) { $localTimeout = 3600 }
    $baseUrl = [string](Get-V2AiReadProp $raw 'baseUrl' 'https://api.deepseek.com')
    $model = [string](Get-V2AiReadProp $raw 'model' 'deepseek-chat')
    $enc = [string](Get-V2AiReadProp $raw 'apiKeyEncrypted' '')
    $plain = [string](Get-V2AiReadProp $raw 'apiKey' '')
    $key = ''; $keyError = ''
    if ($enc) {
        $key = Unprotect-V2AiKey -Encrypted $enc
        if (-not $key) { $keyError = '已保存的 API Key 无法解密（可能换了 Windows 用户/电脑），请在 AI 诊断窗口重新填写。' }
    } elseif ($plain) {
        $key = $plain
    }
    $timeout = 90; $maxTokens = 1200; $keepScenes = 10; $maxLogLines = 80; $maxLogChars = 14000; $maxPromptChars = 30000
    try { $timeout = [int](Get-V2AiReadProp $raw 'timeoutSec' 90) } catch { }
    try { $maxTokens = [int](Get-V2AiReadProp $raw 'maxTokens' 1200) } catch { }
    try { $keepScenes = [int](Get-V2AiReadProp $raw 'keepScenes' 10) } catch { }
    try { $maxLogLines = [int](Get-V2AiReadProp $raw 'maxLogLines' 80) } catch { }
    try { $maxLogChars = [int](Get-V2AiReadProp $raw 'maxLogChars' 14000) } catch { }
    try { $maxPromptChars = [int](Get-V2AiReadProp $raw 'maxPromptChars' 30000) } catch { }
    if ($timeout -lt 10) { $timeout = 10 }; if ($timeout -gt 600) { $timeout = 600 }
    if ($maxTokens -lt 64) { $maxTokens = 64 }; if ($maxTokens -gt 8000) { $maxTokens = 8000 }
    if ($keepScenes -lt 1) { $keepScenes = 1 }; if ($keepScenes -gt 50) { $keepScenes = 50 }
    if ($maxLogLines -lt 5) { $maxLogLines = 5 }; if ($maxLogLines -gt 500) { $maxLogLines = 500 }
    if ($maxLogChars -lt 1000) { $maxLogChars = 1000 }
    if ($maxPromptChars -lt 5000) { $maxPromptChars = 5000 }
    $local = $false
    try {
        $u = [Uri]$baseUrl
        if ($u.Host -in @('localhost', '127.0.0.1', '::1')) { $local = $true }
    } catch { }
    $sendShots = $false; $autoDiag = $false; $temperature = 0.2
    try { $sendShots = [bool](Get-V2AiReadProp $raw 'sendScreenshots' $false) } catch { }
    try { $autoDiag = [bool](Get-V2AiReadProp $raw 'autoDiagnoseOnFailure' $false) } catch { }
    try { $temperature = [double](Get-V2AiReadProp $raw 'temperature' 0.2) } catch { }
    if ($mode -eq 'local') { $configured = ([bool]$localFile -and [bool]$localArgs) }
    else { $configured = ([bool]$baseUrl -and [bool]$model -and ([bool]$key -or $local)) }
    return [pscustomobject]@{
        Mode = $mode; LocalFile = $localFile; LocalArgs = $localArgs; LocalTimeoutSec = $localTimeout
        BaseUrl = $baseUrl; Model = $model; ApiKey = $key; KeyError = $keyError
        ApiKeyEncrypted = $enc
        TimeoutSec = $timeout; MaxTokens = $maxTokens; Temperature = $temperature
        SendScreenshots = $sendShots; AutoDiagnoseOnFailure = $autoDiag
        KeepScenes = $keepScenes; MaxLogLines = $maxLogLines; MaxLogChars = $maxLogChars; MaxPromptChars = $maxPromptChars
        Configured = $configured; ConfigPath = $p
    }
}

function Save-V2AiConfig {
    param(
        [string]$BaseUrl = $null,
        [string]$Model = $null,
        [string]$PlainApiKey = $null,
        [switch]$ClearKey,
        [string]$Mode = $null,
        [string]$LocalFile = $null,
        [string]$LocalArgs = $null,
        [Nullable[int]]$LocalTimeoutSec = $null,
        [Nullable[bool]]$SendScreenshots = $null,
        [Nullable[bool]]$AutoDiagnoseOnFailure = $null,
        [Nullable[int]]$TimeoutSec = $null,
        [Nullable[int]]$MaxTokens = $null,
        [Nullable[int]]$KeepScenes = $null
    )
    $path = Get-V2AiConfigPath
    $raw = $null
    if (Test-Path -LiteralPath $path) {
        try { $raw = Get-Content -Raw -Encoding UTF8 -LiteralPath $path | ConvertFrom-Json } catch { $raw = $null }
        try { Copy-Item -LiteralPath $path -Destination ($path + '.bak-' + (Get-Date -Format 'yyyyMMdd_HHmmss')) -Force -ErrorAction SilentlyContinue } catch { }
    }
    $curBase = [string](Get-V2AiReadProp $raw 'baseUrl' 'https://api.deepseek.com')
    $curModel = [string](Get-V2AiReadProp $raw 'model' 'deepseek-chat')
    $curMode = [string](Get-V2AiReadProp $raw 'mode' 'api')
    if ($curMode -ne 'local') { $curMode = 'api' }
    $curLocalFile = [string](Get-V2AiReadProp $raw 'localFile' '')
    $curLocalArgs = [string](Get-V2AiReadProp $raw 'localArgs' '')
    $curLocalTimeout = [int](Get-V2AiReadProp $raw 'localTimeoutSec' 180)
    if ($null -ne $Mode -and $Mode.Trim()) {
        if ($Mode -notin @('local', 'api')) { throw 'AI 来源只能是 local 或 api。' }
        $curMode = $Mode.Trim()
    }
    if ($null -ne $LocalFile) { $curLocalFile = $LocalFile.Trim() }
    if ($null -ne $LocalArgs) { $curLocalArgs = $LocalArgs.Trim() }
    if ($null -ne $LocalTimeoutSec) { $curLocalTimeout = [int]$LocalTimeoutSec }
    if ($curLocalTimeout -lt 10 -or $curLocalTimeout -gt 3600) { throw '本地 AI 命令超时必须在 10~3600 秒之间。' }
    $curEnc = [string](Get-V2AiReadProp $raw 'apiKeyEncrypted' '')
    $curPlain = [string](Get-V2AiReadProp $raw 'apiKey' '')
    if ($null -ne $BaseUrl -and $BaseUrl.Trim()) { $curBase = $BaseUrl.Trim() }
    if ($null -ne $Model -and $Model.Trim()) { $curModel = $Model.Trim() }
    $enc = $curEnc
    if ($ClearKey) { $enc = '' }
    elseif ($null -ne $PlainApiKey -and $PlainApiKey.Trim()) { $enc = Protect-V2AiKey -Plain $PlainApiKey.Trim() }
    elseif (-not $enc -and $curPlain) { $enc = Protect-V2AiKey -Plain $curPlain }
    $shoot = [bool](Get-V2AiReadProp $raw 'sendScreenshots' $false)
    $auto = [bool](Get-V2AiReadProp $raw 'autoDiagnoseOnFailure' $false)
    $timeout = [int](Get-V2AiReadProp $raw 'timeoutSec' 90)
    $maxTokens = [int](Get-V2AiReadProp $raw 'maxTokens' 1200)
    $keep = [int](Get-V2AiReadProp $raw 'keepScenes' 10)
    if ($null -ne $SendScreenshots) { $shoot = [bool]$SendScreenshots }
    if ($null -ne $AutoDiagnoseOnFailure) { $auto = [bool]$AutoDiagnoseOnFailure }
    if ($null -ne $TimeoutSec) { $timeout = [int]$TimeoutSec }
    if ($null -ne $MaxTokens) { $maxTokens = [int]$MaxTokens }
    if ($null -ne $KeepScenes) { $keep = [int]$KeepScenes }
    if ($timeout -lt 10 -or $timeout -gt 600) { throw '超时秒数必须在 10~600 之间。' }
    if ($maxTokens -lt 64 -or $maxTokens -gt 8000) { throw 'maxTokens 必须在 64~8000 之间。' }
    if ($keep -lt 1 -or $keep -gt 50) { throw '保留现场数必须在 1~50 之间。' }
    $data = [pscustomobject]@{
        _comment = 'AI 诊断配置。mode=local 用本机 AI 命令行（Codex/DSH/Claude 等）；mode=api 用 OpenAI 兼容接口。API Key 用 Windows 当前用户 DPAPI 加密保存在 apiKeyEncrypted。'
        mode = $curMode
        localFile = $curLocalFile
        localArgs = $curLocalArgs
        localTimeoutSec = $curLocalTimeout
        baseUrl = $curBase
        model = $curModel
        apiKeyEncrypted = $enc
        timeoutSec = $timeout
        maxTokens = $maxTokens
        temperature = [double](Get-V2AiReadProp $raw 'temperature' 0.2)
        sendScreenshots = $shoot
        autoDiagnoseOnFailure = $auto
        keepScenes = $keep
        maxLogLines = [int](Get-V2AiReadProp $raw 'maxLogLines' 80)
        maxLogChars = [int](Get-V2AiReadProp $raw 'maxLogChars' 14000)
        maxPromptChars = [int](Get-V2AiReadProp $raw 'maxPromptChars' 30000)
    }
    Write-V2JsonAtomic -Path $path -Data $data
    return (Get-V2AiConfig)
}

function Get-V2AiChatEndpoint {
    param([string]$BaseUrl)
    $u = ([string]$BaseUrl).Trim()
    if (-not $u) { throw 'AI 接口地址为空。' }
    $u = $u.TrimEnd('/')
    if ($u -match '/chat/completions$') { return $u }
    try {
        $uri = [Uri]$u
        if ($uri.Host -match '(?i)api\.openai\.com' -and $uri.AbsolutePath -in @('', '/')) { return ($u + '/v1/chat/completions') }
    } catch { }
    return ($u + '/chat/completions')
}

function Limit-V2AiText {
    param([string]$Text, [int]$MaxChars)
    if ($null -eq $Text) { return '' }
    if ($MaxChars -le 0 -or $Text.Length -le $MaxChars) { return $Text }
    $head = [int][Math]::Floor($MaxChars * 0.65)
    $tail = $MaxChars - $head
    return ($Text.Substring(0, $head) + "`r`n...[中间省略 $($Text.Length - $MaxChars) 字]...`r`n" + $Text.Substring($Text.Length - $tail))
}

function Get-V2AiHttpErrorText {
    param($Err)
    $msg = ''
    try { $msg = [string]$Err.Exception.Message } catch { $msg = 'HTTP 请求失败' }
    try {
        $resp = $Err.Exception.Response
        if ($null -ne $resp) {
            $status = 0
            try { $status = [int]$resp.StatusCode } catch { }
            $body = ''
            try {
                $stream = $resp.GetResponseStream()
                if ($null -ne $stream) {
                    $reader = New-Object System.IO.StreamReader($stream)
                    try { $body = $reader.ReadToEnd() } finally { $reader.Dispose() }
                }
            } catch { }
            if ($status -gt 0) { $msg = ("HTTP {0}: {1}" -f $status, $msg) }
            if ($body) {
                $body = $body -replace '\s+', ' '
                if ($body.Length -gt 600) { $body = $body.Substring(0, 600) + '…' }
                $msg = $msg + ' | ' + $body
            }
        }
    } catch { }
    return $msg
}

function Invoke-V2AiChat {
    param(
        $Config,
        $Messages,
        [int]$MaxTokensOverride = 0,
        [int]$TemperatureOverride = -1
    )
    if ($null -eq $Config) { $Config = Get-V2AiConfig }
    if (-not $Config.Configured) {
        if ($Config.KeyError) { throw $Config.KeyError }
        throw 'AI 接口未配置：请先在「AI 诊断」窗口中填写接口地址、模型和 API Key（或使用本地免 Key 的 Ollama 接口）。'
    }
    $endpoint = Get-V2AiChatEndpoint -BaseUrl ([string]$Config.BaseUrl)
    $maxTokens = [int]$Config.MaxTokens
    if ($MaxTokensOverride -gt 0) { $maxTokens = $MaxTokensOverride }
    $temp = [double]$Config.Temperature
    if ($TemperatureOverride -ge 0) { $temp = [double]$TemperatureOverride }
    $bodyObj = [pscustomobject]@{
        model = [string]$Config.Model
        messages = @($Messages)
        temperature = $temp
        max_tokens = $maxTokens
        stream = $false
    }
    $json = $bodyObj | ConvertTo-Json -Depth 12 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    $headers = @{}
    if ($Config.ApiKey) { $headers['Authorization'] = ('Bearer ' + [string]$Config.ApiKey) }
    $lastErr = ''
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        try {
            $resp = Invoke-RestMethod -Uri $endpoint -Method Post -Headers $headers -ContentType 'application/json; charset=utf-8' -Body $bytes -TimeoutSec ([int]$Config.TimeoutSec) -ErrorAction Stop
            $choice = @($resp.choices)[0]
            $answer = ''
            if ($null -ne $choice -and $null -ne $choice.message) { $answer = [string]$choice.message.content }
            if ($answer -eq '' -and $null -ne $choice) {
                # 有些实现把 content 做成数组
                $c = $choice.message.content
                if ($c -is [array]) { $answer = (@($c | ForEach-Object { if ($_.text) { [string]$_.text } else { [string]$_ } }) -join "`n") }
            }
            if (-not $answer) { throw 'AI 接口返回了空内容。' }
            return [pscustomobject]@{ Ok = $true; Answer = $answer; Usage = $resp.usage; Raw = $resp }
        } catch {
            $lastErr = Get-V2AiHttpErrorText -Err $_
            $status = 0
            try { if ($null -ne $_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode } } catch { }
            $retryable = ($status -eq 0 -or $status -eq 429 -or $status -ge 500)
            if ($attempt -lt 2 -and $retryable) { Start-Sleep -Seconds 2; continue }
            throw $lastErr
        }
    }
    throw $lastErr
}

function Get-V2AiLocalToolPresets {
    # 返回本机检测到的 AI 命令行工具（预设，可在界面里修改）。
    $out = @()
    $dshCmd = Join-Path $env:LOCALAPPDATA 'Programs\DeepSeek Harness\resources\runtime\cli\bin\dsh.cmd'
    if (Test-Path -LiteralPath $dshCmd) {
        $out += [pscustomobject]@{ Key = 'dsh-bundled'; Label = 'DeepSeek Harness（本机安装的 dsh --profile headless）'; File = $dshCmd; Args = '--profile headless "{prompt}"' }
    }
    $dshPath = Get-Command 'dsh' -ErrorAction SilentlyContinue
    if ($null -ne $dshPath -and $dshPath.Source) {
        $out += [pscustomobject]@{ Key = 'dsh-path'; Label = 'DeepSeek Harness（PATH 中的 dsh）'; File = [string]$dshPath.Source; Args = '--profile headless "{prompt}"' }
    }
    $codex = Get-Command 'codex' -ErrorAction SilentlyContinue
    if ($null -ne $codex -and $codex.Source) {
        $out += [pscustomobject]@{ Key = 'codex'; Label = 'Codex CLI（codex exec，只读沙箱）'; File = [string]$codex.Source; Args = 'exec --skip-git-repo-check --sandbox read-only "{prompt}"' }
    }
    $claude = Get-Command 'claude' -ErrorAction SilentlyContinue
    if ($null -ne $claude -and $claude.Source) {
        $out += [pscustomobject]@{ Key = 'claude'; Label = 'Claude Code（claude -p）'; File = [string]$claude.Source; Args = '-p "{prompt}"' }
    }
    return @($out)
}

function Invoke-V2AiLocal {
    # 调用本机 AI 命令行工具。工作目录 = 诊断现场目录；prompt 通过占位符/环境变量传入。
    param(
        $Config,
        [string]$SceneDir,
        [string]$PromptFile,
        [string]$ShortPrompt = '请读取当前目录的 prompt.md，按里面的要求诊断。只输出中文排查建议，不要修改任何文件，不要操作游戏。'
    )
    if ($null -eq $Config) { $Config = Get-V2AiConfig }
    if (-not $Config.LocalFile -or -not $Config.LocalArgs) {
        return [pscustomobject]@{ Ok = $false; Answer = ''; Error = '本地 AI 命令未配置：请在「AI 诊断」窗口填写可执行文件和参数（可用「检测本机工具」自动填入）。' }
    }
    $file = [string]$Config.LocalFile
    $resolved = $file
    if (-not (Test-Path -LiteralPath $file)) {
        $cmd = Get-Command $file -ErrorAction SilentlyContinue
        if ($null -eq $cmd -or -not $cmd.Source) {
            return [pscustomobject]@{ Ok = $false; Answer = ''; Error = ("找不到本地 AI 命令：{0}。请检查命令名，或在界面里填写完整路径（如 C:\...\codex.exe / dsh.cmd / claude.cmd）。" -f $file) }
        }
        $resolved = [string]$cmd.Source
    }
    $argsText = [string]$Config.LocalArgs
    $argsText = $argsText.Replace('{prompt}', $ShortPrompt)
    if ($PromptFile) { $argsText = $argsText.Replace('{promptFile}', $PromptFile) }
    if ($SceneDir) { $argsText = $argsText.Replace('{sceneDir}', $SceneDir) }
    $ext = ''
    try { $ext = [IO.Path]::GetExtension($resolved).ToLowerInvariant() } catch { $ext = '' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    if ($ext -eq '.cmd' -or $ext -eq '.bat') {
        $comspec = $env:ComSpec
        if (-not $comspec) { $comspec = 'cmd.exe' }
        $psi.FileName = $comspec
        $psi.Arguments = ('/d /s /c ""{0}" {1}"' -f $resolved, $argsText)
    } elseif ($ext -eq '.ps1') {
        $psExe = Join-Path $PSHOME 'powershell.exe'
        if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }
        $psi.FileName = $psExe
        $psi.Arguments = ('-NoProfile -ExecutionPolicy Bypass -File "{0}" {1}' -f $resolved, $argsText)
    } else {
        $psi.FileName = $resolved
        $psi.Arguments = $argsText
    }
    $work = if ($SceneDir -and (Test-Path -LiteralPath $SceneDir)) { $SceneDir } else { $script:V2Root }
    $psi.WorkingDirectory = $work
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    try {
        $psi.EnvironmentVariables['V2_AI_PROMPT_FILE'] = [string]$PromptFile
        $psi.EnvironmentVariables['V2_AI_SCENE_DIR'] = [string]$SceneDir
        # 桌面版自带的 dsh.cmd 需要它所在安装目录的 Electron 可执行文件路径。
        if ($resolved -match 'dsh\.cmd$' -and -not $psi.EnvironmentVariables['DSH_DESKTOP_NODE_EXECUTABLE']) {
            $appExe = [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $resolved) '..\..\..\..\DeepSeek Harness.exe'))
            if (Test-Path -LiteralPath $appExe) { $psi.EnvironmentVariables['DSH_DESKTOP_NODE_EXECUTABLE'] = $appExe }
        }
    } catch { }
    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        try { $proc.StandardInput.Close() } catch { }
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $timeoutMs = [Math]::Max(10, [int]$Config.LocalTimeoutSec) * 1000
        if (-not $proc.WaitForExit($timeoutMs)) {
            try {
                $taskkill = Join-Path $env:SystemRoot 'System32\taskkill.exe'
                if (Test-Path -LiteralPath $taskkill) { & $taskkill /PID $proc.Id /T /F 2>$null | Out-Null } else { $proc.Kill() }
            } catch { try { $proc.Kill() } catch { } }
            try { [void]$proc.WaitForExit(3000) } catch { }
            return [pscustomobject]@{ Ok = $false; Answer = ''; Error = ("本地 AI 工具超时（{0} 秒），已终止进程树。请检查命令是否需要交互确认，或调大超时。" -f [int]$Config.LocalTimeoutSec) }
        }
        try { $proc.WaitForExit() } catch { }
        $stdout = ''; $stderr = ''
        try { $stdout = [string]$outTask.Result } catch { }
        try { $stderr = [string]$errTask.Result } catch { }
        $text = $stdout.Trim()
        if (-not $text) { $text = $stderr.Trim() }
        $text = $text -replace ([regex]::Escape([string][char]27) + '\[[0-9;?]*[ -/]*[@-~]'), ''
        $text = $text.Trim()
        if (-not $text) { return [pscustomobject]@{ Ok = $false; Answer = ''; Error = ("本地 AI 工具没有输出（退出码 {0}）。{1}" -f $proc.ExitCode, $(if ($stderr) { '错误输出：' + $stderr.Trim() } else { '' })) } }
        if ($text.Length -gt 20000) { $text = $text.Substring(0, 20000) + "`r`n...[输出过长已截断]..." }
        return [pscustomobject]@{ Ok = $true; Answer = $text; Error = ''; ExitCode = $proc.ExitCode }
    } catch {
        return [pscustomobject]@{ Ok = $false; Answer = ''; Error = ("启动本地 AI 工具失败：{0}" -f $_.Exception.Message) }
    } finally {
        if ($null -ne $proc) { try { $proc.Dispose() } catch { } }
    }
}

function Test-V2AiConnection {
    param($Config = $null)
    if ($null -eq $Config) { $Config = Get-V2AiConfig }
    try {
        if ([string]$Config.Mode -eq 'local') {
            if (-not $Config.Configured) { return [pscustomobject]@{ Ok = $false; Answer = ''; Error = '本地 AI 命令未配置（需要可执行文件和参数）。' } }
            $td = Join-Path (Get-V2AiDir) ('test_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff'))
            New-Item -ItemType Directory -Force -Path $td | Out-Null
            try {
                $pf = Join-Path $td 'prompt.md'
                [IO.File]::WriteAllText($pf, '请只回复 OK。', (New-Object System.Text.UTF8Encoding($false)))
                $r = Invoke-V2AiLocal -Config $Config -SceneDir $td -PromptFile $pf -ShortPrompt '请只回复 OK'
                if ($r.Ok) { return [pscustomobject]@{ Ok = $true; Answer = $r.Answer; Error = '' } }
                return [pscustomobject]@{ Ok = $false; Answer = ''; Error = [string]$r.Error }
            } finally {
                try { [void](Remove-V2ItemWithRetry -Path $td -Retries 3 -DelayMs 80) } catch { }
            }
        }
        $msgs = @(
            [pscustomobject]@{ role = 'system'; content = '你是连接测试助手，只回复 OK。' },
            [pscustomobject]@{ role = 'user'; content = '请只回复 OK' }
        )
        $r = Invoke-V2AiChat -Config $Config -Messages $msgs -MaxTokensOverride 16 -TemperatureOverride 0
        return [pscustomobject]@{ Ok = $true; Answer = $r.Answer; Error = '' }
    } catch {
        return [pscustomobject]@{ Ok = $false; Answer = ''; Error = [string]$_.Exception.Message }
    }
}

function ConvertTo-V2AiBriefLine {
    param([string]$Text, [int]$MaxLen = 6000)
    $s = [string]$Text
    if ($s.Length -gt $MaxLen) { $s = $s.Substring(0, $MaxLen) + '…' }
    return $s
}

function New-V2AiScene {
    # 打包只读现场；返回 {Dir, ScenePath, PromptPath, Brief, Windows}
    param([long]$HostHwnd = 0, [long]$GuestHwnd = 0, $Config = $null)
    if ($null -eq $Config) { $Config = Get-V2AiConfig }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
    $aiDir = Get-V2AiDir
    $dir = Join-Path $aiDir ('scene_' + $stamp)
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $uiDir = Get-V2UiDir
    $stateDir = Join-Path $dir 'state'
    New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
    $stateSnap = [ordered]@{}
    foreach ($name in @('bindings.json', 'counter.json', 'autoloop_progress.json', 'steps.json', 'health_result.json', 'team_result.json', 'battle_result.json', 'room_result.json', 'unblock_result.json', 'autoloop_settings.json')) {
        $p = Join-Path $uiDir $name
        if (-not (Test-Path -LiteralPath $p)) { continue }
        try {
            Copy-Item -LiteralPath $p -Destination (Join-Path $stateDir $name) -Force
            $stateSnap[$name] = Read-V2Json -Path $p
        } catch { }
    }

    # 最近日志（最多 4 个文件，带字符上限）
    $logText = ''
    $cand = @()
    foreach ($ld in @((Join-Path $script:V2OutDir 'logs'), $uiDir)) {
        if (-not (Test-Path -LiteralPath $ld)) { continue }
        $cand += @(Get-ChildItem -LiteralPath $ld -File -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 2)
    }
    $cand = @($cand | Sort-Object LastWriteTime -Descending | Select-Object -First 4)
    foreach ($f in $cand) {
        try {
            $lines = @(Get-Content -LiteralPath $f.FullName -Encoding UTF8 -Tail ([int]$Config.MaxLogLines) -ErrorAction Stop)
            $block = ("[日志 {0}]`r`n{1}`r`n" -f $f.Name, ($lines -join "`r`n"))
            if (($logText.Length + $block.Length) -gt [int]$Config.MaxLogChars) {
                $remain = [int]$Config.MaxLogChars - $logText.Length
                if ($remain -gt 100) { $logText += $block.Substring(0, [Math]::Min($remain, $block.Length)) }
                break
            }
            $logText += $block
        } catch { }
    }

    $winBriefs = @()
    $winFull = @()
    $pw = 0; $ph = 0
    try { $ic = Get-V2InitConfig; $pw = [double]$ic.reference.width; $ph = [double]$ic.reference.height } catch { $pw = 740; $ph = 1308 }
    foreach ($item in @(@{ Role = 'host'; Hwnd = $HostHwnd }, @{ Role = 'guest'; Hwnd = $GuestHwnd })) {
        $role = [string]$item.Role
        $hwnd = [long]$item.Hwnd
        $info = [ordered]@{
            role = $role; hwnd = $hwnd; ok = $false; error = ''; mode = ''; page = ''; pageLabel = ''
            dialog = ''; evidence = ''; health = ''; window = ''; ocrText = ''; templates = @(); screenshot = ''
        }
        $line = ("[{0} hwnd={1}] 未绑定/不可用" -f $role, $hwnd)
        if ($hwnd -gt 0) {
            $g = $null
            try {
                $win = Get-V2Window $hwnd
                $info.mode = [string]$win.Mode
                $info.window = ("{0} {1}x{2} @({3},{4}) mode={5}" -f $win.Browser, $win.W, $win.H, $win.X, $win.Y, $win.Mode)
                $g = Invoke-V2Grab $win
                $shotName = $role + '.png'
                Save-V2Bitmap -Bitmap $g.Bitmap -Path (Join-Path $dir $shotName)
                $info.screenshot = $shotName
                $st = Get-V2PageStateFromBitmap -Bitmap $g.Bitmap -Hwnd $hwnd -AllowOcr
                $info.page = [string]$st.code; $info.pageLabel = [string]$st.label; $info.dialog = [string]$st.dialog; $info.evidence = [string]$st.evidence
                $h = $null
                try { $h = Invoke-V2HealthInspectFromBitmap -Bitmap $g.Bitmap -Hwnd $hwnd -Role $role -Tag ('ai_' + $role); $info.health = [string]$h.Health } catch { }
                try {
                    $cfgState = Get-V2StateConfig
                    $boxes = @(Get-V2OcrBoxesFromRegion -Bitmap $g.Bitmap -Hwnd $hwnd -Tag ('ai_' + $role) -Region $cfgState.ocrRegion)
                    $info.ocrText = (@($boxes | ForEach-Object { [string]$_.Text }) -join ' | ')
                } catch { }
                $tplLines = @()
                if (Get-Command Get-V2TemplateCatalog -ErrorAction SilentlyContinue) {
                    try {
                        $sx = [double]$g.Bitmap.Width / $pw; $sy = [double]$g.Bitmap.Height / $ph
                        $catalog = @(Get-V2TemplateCatalog)
                        foreach ($e in $catalog) {
                            if ([int]$e.RefCount -le 0) { continue }
                            try {
                                $d = Get-V2TemplateDiagnostic -Entry $e -Bitmap $g.Bitmap -ScaleX $sx -ScaleY $sy
                                $info.templates += [pscustomobject]@{ file = [string]$e.File; label = [string]$e.Label; passed = [int]$d.Passed; total = [int]$d.Total; ok = [bool]$d.Ok; bestNcc = [Math]::Round([double]$d.BestNcc, 3); bestSad = [Math]::Round([double]$d.BestSad, 3) }
                                if (-not [bool]$d.Ok) { $tplLines += ("{0}(NCC {1:F2})" -f $e.File, $d.BestNcc) }
                            } catch { }
                        }
                    } catch { }
                }
                $info.ok = $true
                $line = ("[{0} hwnd={1}] mode={2} 画面={3}x{4} 页面={5}({6}) 对话框={7} 健康={8}；OCR：{9}" -f $role, $hwnd, $info.mode, $g.Bitmap.Width, $g.Bitmap.Height, $info.pageLabel, $info.page, $info.dialog, $info.health, (ConvertTo-V2AiBriefLine $info.ocrText 800))
                if ($info.templates.Count -gt 0) {
                    $okCount = @($info.templates | Where-Object { $_.ok }).Count
                    $line += ("`r`n    模板匹配：{0}/{1} 通过；当前画面未命中：{2}" -f $okCount, @($info.templates).Count, (ConvertTo-V2AiBriefLine ($tplLines -join '、') 1200))
                }
            } catch {
                $info.error = [string]$_.Exception.Message
                $line = ("[{0} hwnd={1}] 抓图/诊断失败：{2}" -f $role, $hwnd, $info.error)
            } finally {
                if ($null -ne $g -and $null -ne $g.Bitmap) { try { $g.Bitmap.Dispose() } catch { } }
            }
        }
        $winBriefs += $line
        $winFull += [pscustomobject]$info
    }

    $brief = @()
    $brief += ("现场时间：{0}" -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))
    $brief += ("当前目录：{0}" -f $script:V2Root)
    $brief += ("绑定：房主 hwnd={0}，从机 hwnd={1}" -f $HostHwnd, $GuestHwnd)
    $brief += ($winBriefs -join "`r`n")
    $brief += ("步骤灯（steps.json）：{0}" -f (ConvertTo-V2AiBriefLine ($stateSnap['steps.json'] | ConvertTo-Json -Depth 8 -Compress) 2500))
    $brief += ("计数器（counter.json）：{0}" -f (ConvertTo-V2AiBriefLine ($stateSnap['counter.json'] | ConvertTo-Json -Depth 8 -Compress) 1500))
    $brief += ("自动循环进度：{0}" -f (ConvertTo-V2AiBriefLine ($stateSnap['autoloop_progress.json'] | ConvertTo-Json -Depth 8 -Compress) 1500))
    $brief += ("最近日志：`r`n" + $logText)
    $briefText = Limit-V2AiText -Text ($brief -join "`r`n") -MaxChars ([int]$Config.MaxPromptChars)
    $scene = [pscustomobject]@{
        createdAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
        hostHwnd = $HostHwnd; guestHwnd = $GuestHwnd
        state = $stateSnap
        windows = $winFull
        logs = $logText
        brief = $briefText
    }
    Write-V2JsonAtomic -Path (Join-Path $dir 'scene.json') -Data $scene

    $manualPrompt = @()
    $manualPrompt += '你是「刷环辅助 v2」的排障助手。它是 PowerShell 编写的《向僵尸开炮》网页版双号互刷辅助，只模拟鼠标点击/按键，不修改游戏数据。'
    $manualPrompt += '请根据下面的现场信息（以及同目录的截图 host.png / guest.png）判断卡在哪里、最可能的原因，并给出具体、安全的处理步骤。'
    $manualPrompt += '硬规则：游戏出现「异地登录/请下线确认」必须立即停止整个循环；出现「网络断开/请重新连接」要初始化两个窗口；不要建议修改游戏数据、绕过安全机制或手动操作正在运行的自动循环。'
    $manualPrompt += '如果怀疑是游戏更新导致图标/模板变化，请指出应使用「模板维护」重新截取哪个模板文件（可在 config\templates 下找到）。'
    $manualPrompt += ''
    $manualPrompt += $briefText
    [IO.File]::WriteAllText((Join-Path $dir 'prompt.md'), ($manualPrompt -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))

    # 清理旧现场，保留最新 N 个
    try {
        $keep = [Math]::Max(1, [int]$Config.KeepScenes)
        $dirs = @(Get-ChildItem -LiteralPath $aiDir -Directory -Filter 'scene_*' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        foreach ($old in @($dirs | Select-Object -Skip $keep)) {
            try { [void](Remove-V2ItemWithRetry -Path $old.FullName -Retries 4 -DelayMs 100) } catch { }
        }
    } catch { }
    return [pscustomobject]@{
        Dir = $dir
        ScenePath = (Join-Path $dir 'scene.json')
        PromptPath = (Join-Path $dir 'prompt.md')
        Brief = $briefText
        Windows = $winFull
    }
}

function Invoke-V2AiDiagnose {
    # 主入口：打包现场；有配置且非 -NoApi 时调用 AI 生成排查建议（只读，不点击游戏）。
    param([long]$HostHwnd = 0, [long]$GuestHwnd = 0, [switch]$NoApi)
    $cfg = Get-V2AiConfig
    $scene = $null
    $result = [ordered]@{
        ok = $false; calledApi = $false; sceneDir = ''; promptPath = ''; error = ''; answer = ''
        usage = $null; model = [string]$cfg.Model; baseUrl = [string]$cfg.BaseUrl; mode = [string]$cfg.Mode
        at = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    }
    try {
        $scene = New-V2AiScene -HostHwnd $HostHwnd -GuestHwnd $GuestHwnd -Config $cfg
        $result.sceneDir = [string]$scene.Dir
        $result.promptPath = [string]$scene.PromptPath
        if ($NoApi) {
            $result.ok = $true
            $result.answer = ("已只读导出诊断包：{0}`r`n把该文件夹里的 prompt.md 与 host.png / guest.png 发给任意 AI 即可排查。" -f $scene.Dir)
        } elseif ([string]$cfg.Mode -eq 'local') {
            if (-not $cfg.Configured) {
                $result.error = ("本地 AI 命令未配置（请在「AI 诊断」窗口点「检测本机工具」，或填写可执行文件和参数）。`r`n诊断包已导出：" + $scene.Dir)
            } else {
                try {
                    $short = '请读取当前目录的 prompt.md（路径也见环境变量 V2_AI_PROMPT_FILE），按里面要求诊断。只输出中文排查建议，不要修改任何文件，不要操作游戏。'
                    $loc = Invoke-V2AiLocal -Config $cfg -SceneDir ([string]$scene.Dir) -PromptFile ([string]$scene.PromptPath) -ShortPrompt $short
                    if ([bool]$loc.Ok) {
                        $result.ok = $true
                        $result.calledApi = $true
                        $result.answer = [string]$loc.Answer
                    } else {
                        $result.error = [string]$loc.Error + "`r`n诊断包已导出：" + $scene.Dir
                    }
                } catch {
                    $result.error = [string]$_.Exception.Message + "`r`n诊断包已导出：" + $scene.Dir
                }
            }
        } elseif (-not $cfg.Configured) {
            $msg = if ($cfg.KeyError) { $cfg.KeyError } else { 'AI 接口未配置（请在「AI 诊断」窗口填写接口地址、模型和 API Key，或使用本地免 Key 的 Ollama 接口）。' }
            $result.error = $msg + "`r`n诊断包已导出：" + $scene.Dir
        } else {
            try {
                $systemPrompt = '你是「刷环辅助 v2」的排障顾问。它是 PowerShell 编写的《向僵尸开炮》网页版双号互刷辅助（模拟点击，不修改游戏数据）。' + "`r`n" +
                    '请只根据现场信息诊断问题。硬规则：出现「异地登录/请下线确认」必须立即停止整个循环；出现「网络断开/请重新连接」要初始化两个窗口。' + "`r`n" +
                    '你不要建议直接操作游戏或修改游戏数据；如果怀疑是图标/模板变化，指出应在「模板维护」里重新截取哪个模板文件（文件路径在 config\templates 下）。' + "`r`n" +
                    '回答用中文，结构为：1) 最可能原因 2) 证据 3) 建议操作（按顺序） 4) 风险/需要用户确认的地方。'
                $userPrompt = $scene.Brief
                $messages = @(
                    [pscustomobject]@{ role = 'system'; content = $systemPrompt },
                    [pscustomobject]@{ role = 'user'; content = $userPrompt }
                )
                if ([bool]$cfg.SendScreenshots) {
                    $parts = @([pscustomobject]@{ type = 'text'; text = $userPrompt })
                    foreach ($w in @($scene.Windows)) {
                        if (-not $w.ok -or -not $w.screenshot) { continue }
                        try {
                            $imgPath = Join-Path $scene.Dir ([string]$w.screenshot)
                            if (-not (Test-Path -LiteralPath $imgPath)) { continue }
                            $srcBmp = Get-V2BitmapFromFile -Path $imgPath
                            try {
                                $maxW = 720
                                $scale = [Math]::Min(1.0, $maxW / [double]$srcBmp.Width)
                                $vw = [Math]::Max(1, [int][Math]::Round($srcBmp.Width * $scale)); $vh = [Math]::Max(1, [int][Math]::Round($srcBmp.Height * $scale))
                                $small = New-Object System.Drawing.Bitmap($vw, $vh, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
                                $g = [System.Drawing.Graphics]::FromImage($small)
                                try { $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic; $g.DrawImage($srcBmp, 0, 0, $vw, $vh) } finally { $g.Dispose() }
                                $ms = New-Object System.IO.MemoryStream
                                try { $small.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $b64 = [Convert]::ToBase64String($ms.ToArray()) } finally { $ms.Dispose(); $small.Dispose() }
                                $parts += [pscustomobject]@{ type = 'image_url'; image_url = [pscustomobject]@{ url = ('data:image/png;base64,' + $b64) } }
                            } finally { $srcBmp.Dispose() }
                        } catch { }
                    }
                    $messages[1] = [pscustomobject]@{ role = 'user'; content = $parts }
                }
                $chat = Invoke-V2AiChat -Config $cfg -Messages $messages
                $result.ok = $true
                $result.calledApi = $true
                $result.answer = [string]$chat.Answer
                $result.usage = $chat.Usage
            } catch {
                $result.error = [string]$_.Exception.Message + "`r`n诊断包已导出：" + $scene.Dir
            }
        }
    } catch {
        $result.error = "打包诊断现场失败：" + [string]$_.Exception.Message
    } finally {
        try { Stop-V2OcrDaemon } catch { }
    }
    try { Write-V2JsonAtomic -Path (Join-Path (Get-V2AiDir) 'last_diagnosis.json') -Data ([pscustomobject]$result) } catch { }
    try {
        $logs = Join-Path (Get-V2AiDir) 'logs'
        if (-not (Test-Path -LiteralPath $logs)) { New-Item -ItemType Directory -Force -Path $logs | Out-Null }
        $logPath = Join-Path $logs ('ai_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '.log')
        $txt = @(
            ("时间: {0}" -f $result.at),
            ("场景: {0}" -f $result.sceneDir),
            ("是否调用API: {0}" -f $result.calledApi),
            ("错误: {0}" -f $result.error),
            ("回答:`r`n{0}" -f $result.answer)
        ) -join "`r`n"
        [IO.File]::WriteAllText($logPath, $txt, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
    return [pscustomobject]$result
}
