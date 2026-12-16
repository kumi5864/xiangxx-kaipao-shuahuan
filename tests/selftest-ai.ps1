#requires -Version 5.1
# AI 接入自测（离线为主）：API Key 加密保存、接口地址、诊断包导出、未配置时不联网、本地 mock OpenAI 接口。
# 用临时 config/out；不访问外网、不操作游戏窗口。
$ErrorActionPreference = 'Stop'
$v2 = Split-Path -Parent $PSScriptRoot
. (Join-Path $v2 'lib\core.ps1')
. (Join-Path $v2 'lib\state.ps1')
. (Join-Path $v2 'lib\health.ps1')
. (Join-Path $v2 'lib\template-maint.ps1')
. (Join-Path $v2 'lib\ai.ps1')

$tmp = Join-Path $v2 ('out\selftest_ai_' + [guid]::NewGuid().ToString('N'))
$tmpCfg = Join-Path $tmp 'config'
Copy-Item -LiteralPath (Join-Path $v2 'config') -Destination $tmpCfg -Recurse -Force
$script:V2ConfigDir = $tmpCfg
$script:V2OutDir = Join-Path $tmp 'out'
$script:V2Settings = $null
$script:V2InitConfig = $null
$script:V2StateCfg = $null
New-Item -ItemType Directory -Force -Path $script:V2OutDir | Out-Null
$script:V2OcrDir = Join-Path $script:V2OutDir 'ocr'
$script:V2LogDir = Join-Path $script:V2OutDir 'logs'
New-Item -ItemType Directory -Force -Path $script:V2OcrDir, $script:V2LogDir | Out-Null

$script:pass = 0; $script:fail = 0
function Assert-Ai {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:pass++; Write-Host ("  [PASS] {0}" -f $Name) -ForegroundColor Green }
    else { $script:fail++; Write-Host ("  [FAIL] {0} {1}" -f $Name, $Detail) -ForegroundColor Red }
}

$mockProc = $null
try {
    Write-Host ''
    Write-Host '=== 配置 / API Key 加密 ===' -ForegroundColor Cyan
    $c = Save-V2AiConfig -Mode 'api' -BaseUrl 'https://api.deepseek.com' -Model 'deepseek-chat' -PlainApiKey 'sk-test-secret-123'
    $rawText = [IO.File]::ReadAllText((Join-Path $tmpCfg 'ai.json'), [Text.Encoding]::UTF8)
    $c2 = Get-V2AiConfig
    Assert-Ai '保存后能解密读回 API Key' ([string]$c2.ApiKey -eq 'sk-test-secret-123')
    Assert-Ai '配置文件不包含明文 API Key' (-not $rawText.Contains('sk-test-secret-123'))
    Assert-Ai '配置文件包含加密字段' ($rawText -match 'apiKeyEncrypted')
    Assert-Ai '配置可用（非本地+有Key）' ([bool]$c2.Configured)
    Assert-Ai '保存配置前生成了备份文件' (@(Get-ChildItem -LiteralPath $tmpCfg -Filter 'ai.json.bak-*' -ErrorAction SilentlyContinue).Count -ge 1)

    $c3 = Save-V2AiConfig -Mode 'api' -ClearKey
    Assert-Ai '清除 Key 后非本地接口配置不可用' (-not [bool]$c3.Configured -and -not [string]$c3.ApiKey)
    $c4 = Save-V2AiConfig -Mode 'api' -BaseUrl 'http://127.0.0.1:11434/v1' -Model 'qwen-test'
    Assert-Ai '本地接口（127.0.0.1）无 Key 也可用' ([bool]$c4.Configured)

    Write-Host ''
    Write-Host '=== OpenAI 兼容地址 ===' -ForegroundColor Cyan
    Assert-Ai 'DeepSeek 默认地址' ((Get-V2AiChatEndpoint -BaseUrl 'https://api.deepseek.com') -eq 'https://api.deepseek.com/chat/completions')
    Assert-Ai 'OpenAI 根地址自动补 /v1' ((Get-V2AiChatEndpoint -BaseUrl 'https://api.openai.com') -eq 'https://api.openai.com/v1/chat/completions')
    Assert-Ai '/v1 地址自动补 chat/completions' ((Get-V2AiChatEndpoint -BaseUrl 'https://x.example/v1') -eq 'https://x.example/v1/chat/completions')
    Assert-Ai '完整 /chat/completions 地址不重复追加' ((Get-V2AiChatEndpoint -BaseUrl 'https://x.example/v1/chat/completions') -eq 'https://x.example/v1/chat/completions')

    Write-Host ''
    Write-Host '=== 诊断包导出（不调用 AI） ===' -ForegroundColor Cyan
    $r = Invoke-V2AiDiagnose -HostHwnd 0 -GuestHwnd 0 -NoApi
    Assert-Ai ('只导出成功（{0}）' -f $r.sceneDir) ([bool]$r.ok -and (Test-Path -LiteralPath (Join-Path $r.sceneDir 'prompt.md')) -and (Test-Path -LiteralPath (Join-Path $r.sceneDir 'scene.json')))
    Assert-Ai '只用导出模式不调用 API' (-not [bool]$r.calledApi)
    Assert-Ai '导出内容含硬规则提醒' ([IO.File]::ReadAllText((Join-Path $r.sceneDir 'prompt.md'), [Text.Encoding]::UTF8).Contains('异地登录'))
    Assert-Ai '最近一次诊断结果已写入' (Test-Path -LiteralPath (Join-Path (Get-V2AiDir) 'last_diagnosis.json'))

    # 未配置时即便不传 -NoApi 也不能联网（防止误扣费/误发数据）
    [void](Save-V2AiConfig -Mode 'api' -BaseUrl 'https://api.deepseek.com' -Model 'deepseek-chat' -ClearKey)
    $r2 = Invoke-V2AiDiagnose -HostHwnd 0 -GuestHwnd 0
    Assert-Ai '未配置 Key 时不调用 API 且导出诊断包' (-not [bool]$r2.calledApi -and -not [bool]$r2.ok -and [string]$r2.error -match '未配置|无法解密' -and (Test-Path -LiteralPath (Join-Path $r2.sceneDir 'prompt.md')))

    Write-Host ''
    Write-Host '=== 本地 mock OpenAI 接口 ===' -ForegroundColor Cyan
    $python = Join-Path $v2 'python\python.exe'
    if (-not (Test-Path -LiteralPath $python)) {
        Write-Host '  [SKIP] 没有包内 python.exe，跳过 mock 接口测试。' -ForegroundColor Yellow
    } else {
        $tcp = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
        $tcp.Start(); $port = ([System.Net.IPEndPoint]$tcp.LocalEndpoint).Port; $tcp.Stop()
        $serverScript = Join-Path $tmp 'mock_openai.py'
        $reqLog = Join-Path $tmp 'mock_requests.log'
        $code = @'
import sys, json
from http.server import BaseHTTPRequestHandler, HTTPServer
port = int(sys.argv[1]); log = sys.argv[2]
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get('Content-Length', '0'))
        raw = self.rfile.read(n)
        try: data = json.loads(raw.decode('utf-8'))
        except Exception: data = {}
        with open(log, 'a', encoding='utf-8') as f:
            f.write(json.dumps({'path': self.path, 'auth': self.headers.get('Authorization', ''), 'model': data.get('model'), 'messages': len(data.get('messages', []))}, ensure_ascii=False) + '\n')
        out = json.dumps({'choices': [{'message': {'content': 'MOCK_OK'}}], 'usage': {'prompt_tokens': 3, 'completion_tokens': 2}}).encode('utf-8')
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(out)))
        self.end_headers()
        self.wfile.write(out)
    def log_message(self, *a):
        pass
HTTPServer(('127.0.0.1', port), H).serve_forever()
'@
        [IO.File]::WriteAllText($serverScript, $code, (New-Object System.Text.UTF8Encoding($false)))
        # 用 .NET Process 启动（Start-Process -WindowStyle Hidden 在非交互环境下启动 python.exe 可能卡住）。
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $python
        $psi.Arguments = ('"' + $serverScript + '" ' + [string]$port + ' "' + $reqLog + '"')
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $mockProc = [System.Diagnostics.Process]::Start($psi)
        $ready = $false
        for ($i = 0; $i -lt 40; $i++) {
            try {
                $client = New-Object System.Net.Sockets.TcpClient
                $client.Connect('127.0.0.1', $port)
                $client.Close()
                $ready = $true
                break
            } catch { Start-Sleep -Milliseconds 150 }
        }
        Assert-Ai '本地 mock 接口启动成功' $ready
        if ($ready) {
            [void](Save-V2AiConfig -Mode 'api' -BaseUrl ("http://127.0.0.1:{0}/v1" -f $port) -Model 'mock-model' -PlainApiKey 'sk-mock')
            $cc = Get-V2AiConfig
            $chat = Invoke-V2AiChat -Config $cc -Messages @([pscustomobject]@{ role = 'user'; content = 'hello' })
            Assert-Ai '解析 OpenAI 兼容响应' ([bool]$chat.Ok -and [string]$chat.Answer -eq 'MOCK_OK')
            $logText = [IO.File]::ReadAllText($reqLog, [Text.Encoding]::UTF8)
            Assert-Ai '请求发到 /v1/chat/completions 且带 Bearer Key 和模型' ($logText.Contains('/v1/chat/completions') -and $logText.Contains('Bearer sk-mock') -and $logText.Contains('mock-model'))
            # 完整 AI 诊断流程（现场无窗口也能跑）
            $ai = Invoke-V2AiDiagnose -HostHwnd 0 -GuestHwnd 0
            Assert-Ai '完整 AI 诊断流程调用 mock 并保存回答' ([bool]$ai.ok -and [bool]$ai.calledApi -and ([string]$ai.answer -eq 'MOCK_OK') -and (Test-Path -LiteralPath (Join-Path $ai.sceneDir 'scene.json')))
            $last = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path (Get-V2AiDir) 'last_diagnosis.json') | ConvertFrom-Json
            Assert-Ai 'last_diagnosis.json 记录回答与场景' ([bool]$last.ok -and [bool]$last.calledApi -and [string]$last.answer -eq 'MOCK_OK' -and [string]$last.sceneDir -eq [string]$ai.sceneDir)
            $tc = Test-V2AiConnection -Config (Get-V2AiConfig)
            Assert-Ai '测试连接返回成功' ([bool]$tc.Ok)
        }
    }

    Write-Host ''
    Write-Host '=== 本地 AI 命令行模式 ===' -ForegroundColor Cyan
    $fake = Join-Path $tmp 'fake_local_ai.ps1'
    $fakeRecord = Join-Path $tmp 'fake_local_record.txt'
    $fakeCode = @'
param([string]$Prompt, [string]$PromptFile, [string]$SceneDir)
Add-Content -LiteralPath 'RECORD_PATH' -Value ("prompt=" + $Prompt) -Encoding UTF8
Add-Content -LiteralPath 'RECORD_PATH' -Value ("file=" + $PromptFile) -Encoding UTF8
Add-Content -LiteralPath 'RECORD_PATH' -Value ("scene=" + $SceneDir) -Encoding UTF8
Add-Content -LiteralPath 'RECORD_PATH' -Value ("cwd=" + (Get-Location).Path) -Encoding UTF8
if (Test-Path -LiteralPath $PromptFile) {
    Add-Content -LiteralPath 'RECORD_PATH' -Value ("promptLen=" + ([IO.File]::ReadAllText($PromptFile)).Length) -Encoding UTF8
}
Write-Output 'LOCAL_MOCK_OK'
'@
    [IO.File]::WriteAllText($fake, ($fakeCode.Replace('RECORD_PATH', $fakeRecord)), (New-Object System.Text.UTF8Encoding($true)))
    $locArgs = '-Prompt "{prompt}" -PromptFile "{promptFile}" -SceneDir "{sceneDir}"'
    $lc = Save-V2AiConfig -Mode 'local' -LocalFile $fake -LocalArgs $locArgs
    Assert-Ai '本地命令模式保存后可配置' ([string]$lc.Mode -eq 'local' -and [bool]$lc.Configured -and [string]$lc.LocalFile -eq $fake)
    $lr = Invoke-V2AiDiagnose -HostHwnd 0 -GuestHwnd 0
    Assert-Ai '本地模式完整流程返回命令行输出' ([bool]$lr.ok -and [bool]$lr.calledApi -and ([string]$lr.answer).Contains('LOCAL_MOCK_OK'))
    $rec = if (Test-Path -LiteralPath $fakeRecord) { [IO.File]::ReadAllText($fakeRecord, [Text.Encoding]::UTF8) } else { '' }
    Assert-Ai '本地命令收到短提示、prompt.md 绝对路径和工作目录=现场目录' ($rec.Contains('prompt=') -and $rec.Contains('file=') -and $rec.Contains('prompt.md') -and $rec.Contains('scene=' + [string]$lr.sceneDir) -and $rec.Contains('cwd=' + [string]$lr.sceneDir) -and $rec -match 'promptLen=\d+')
    $lt = Test-V2AiConnection -Config (Get-V2AiConfig)
    Assert-Ai '本地模式测试连接返回成功' ([bool]$lt.Ok -and ([string]$lt.Answer).Contains('LOCAL_MOCK_OK'))
    [void](Save-V2AiConfig -Mode 'local' -LocalFile 'definitely-not-a-real-ai-cli-xyz' -LocalArgs '"{prompt}"')
    $lm = Invoke-V2AiDiagnose -HostHwnd 0 -GuestHwnd 0
    Assert-Ai '本地命令找不到时给出明确错误并保留诊断包' (-not [bool]$lm.ok -and ([string]$lm.error) -match '找不到本地 AI 命令' -and (Test-Path -LiteralPath (Join-Path $lm.sceneDir 'prompt.md')))
} finally {
    if ($null -ne $mockProc) { try { Stop-Process -Id $mockProc.Id -Force -ErrorAction SilentlyContinue } catch { } }
    try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
}

Write-Host ''
if ($script:fail -eq 0) {
    Write-Host ("全部通过：{0} 项" -f $script:pass) -ForegroundColor Green
    exit 0
}
Write-Host ("失败 {0} 项 / 通过 {1} 项" -f $script:fail, $script:pass) -ForegroundColor Red
exit 1
