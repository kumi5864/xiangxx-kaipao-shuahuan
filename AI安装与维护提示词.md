# 刷环辅助 v2 — 给 AI 的安装与维护提示词

适用：Codex、DeepSeek Harness（dsh）、Claude Code 或其它能读写文件、能运行
PowerShell 的本地 AI。把本文件和「刷环辅助」文件夹一起交给它，复制下面
代码块里的提示词即可。

先分清你手上的版本：
- **含 Python 版**：`python\python.exe` 已随包附带，OCR 开箱即用，不需要
  安装提示词（需要维护时用第二段）。
- **不含 Python 版**：没有 Python 运行时，第一次用先运行
  `安装OCR环境.bat`；脚本失败或想完全交给 AI 时用第一段，
  并保留第 5 步的验证。

---

## 一、安装 OCR 环境（不含 Python 版）——可直接复制

```text
你是我的 Windows 本地助手，正在处理「刷环辅助 v2」——一个《向僵尸开炮》
网页版的双号互刷辅助（PowerShell 脚本，只模拟点击）。当前目录是
【不含 Python 版】的「刷环辅助」文件夹。任务：把 OCR 环境装好并验证，
只改 OCR 环境相关的东西，不要改业务逻辑代码。

背景：
- 配置文件 config\settings.json 里有 ocrPython（Python 解释器）、
  ocrDaemon（OCR 服务脚本，包内是 tools\ocr_daemon.py）、
  ocrPythonFallbacks（应为空数组）。
- 依赖：rapidocr_onnxruntime==1.4.4 和 onnxruntime==1.32.0；需要 64 位
  Python 3.11 或 3.12（推荐 3.11）。rapidocr_onnxruntime 1.4.4 要求
  Python < 3.13；onnxruntime 没有 32 位包。不要用 3.13+ 或 32 位硬装。
- 包内有一键安装脚本：安装OCR环境.bat 和 install-ocr.ps1。

请按顺序做，每一步先只读确认再动手：
1. 读 使用说明.md 的第三节「Python / OCR 环境」、README.md 的相关内容、
   config\settings.json 和 tools\ocr_daemon.py，报告当前配置。
2. 优先使用包内脚本，不要自己另写一套流程：
     powershell -NoProfile -ExecutionPolicy Bypass -File .\install-ocr.ps1
   它会检测/安装 Python、用 pip 装依赖、备份并修改 settings.json、
   启动 OCR daemon 冒烟并运行 tests\selftest-health.ps1 -WithOcr。
   需要指定已有 Python 时加 -PythonPath "C:\...\python.exe"；只检查加
   -CheckOnly。不要绕过它去改与它无关的文件。
3. 如果停在“找不到合适的 Python”：确认本机有没有 64 位 3.11/3.12
   （可看 py -3.11 / py -3.12、注册表 HKCU/HKLM 的
   Software\Python\PythonCore、常见安装目录）。确实没有时再安装：
   可用 winget（Python.Python.3.11），或从 python.org 下载官方 3.11.9
   64 位安装包
   https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe
   按当前用户静默安装（InstallAllUsers=0，包含 pip）。优先当前用户安装，
   不要一开始就要求管理员权限；不要装 32 位或 3.13+。
4. 如果 pip 失败：先检查网络/代理，再重试；可换国内镜像：
     "<python.exe>" -m pip install -i https://pypi.tuna.tsinghua.edu.cn/simple rapidocr_onnxruntime==1.4.4 onnxruntime==1.32.0
   不要改用其它 OCR 库，不要升级/降级其它无关的全局包。
5. 如果要手工改 config\settings.json：必须先备份（脚本会自动备份为
   settings.json.bak-时间）。改这三个字段即可：
     ocrPython        = 所选 python.exe 的绝对路径（JSON 里反斜杠要转义）
     ocrDaemon        = "tools\\ocr_daemon.py"（以包内实际文件为准）
     ocrPythonFallbacks = []
   其它字段（rankCoreDll、window、dpi 等）原样保留，文件用 UTF-8 写回。
6. 验证（只读离线图片，不启动界面、不碰游戏）：
     powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\selftest-health.ps1 -WithOcr
   要看到 OCR 相关用例通过、最后「全部通过」；不能是靠跳过 OCR 用例
   得到的“通过”。再运行一次 -CheckOnly 确认配置可用。
7. 用中文汇报：Python 版本与路径、rapidocr/onnxruntime 版本、备份文件
   位置、自测结果；失败时给出具体报错和下一步。

硬规则（任何情况下都不能违反）：
- 不要启动 启动.bat / 打开刷环辅助界面；不要点击、拖拽、刷新、最大化或
  移动任何游戏/浏览器窗口；不要改分辨率、DPI/缩放或窗口布局；不要执行
  任何带 -Confirm 的 .ps1。
- 不要修改或删除 config 下的模板、锚点、时序、步骤清单；不要改 lib、ui、
  tests 里的业务代码。本任务只允许改 config\settings.json 的 OCR 字段
  （以及脚本产生的 settings.json.bak-* 备份）。
- 项目规则必须遵守：游戏出现「网络断开/请重新连接」→ 掉线要初始化两个
  窗口；出现「在其他地方登录/请下线确认」→ 异地登录必须立刻停止整个循环。
  本安装任务不操作游戏，遇到这些不要自行点游戏，只告诉我。
- 不要删 out 下的现场文件，不要动正在运行的任务进程；排查时只读日志。
- 需要管理员权限、重启或杀软放行时，停下来告诉我，不要绕过。
- 不要“顺手”装别的软件、升级别的包或改全局 Python 版本。

示例（路径按实际替换）：
  cd "C:\...\刷环辅助"
  powershell -NoProfile -ExecutionPolicy Bypass -File .\install-ocr.ps1
```

---

## 二、日常维护 / 排障——可直接复制

```text
这是刷环辅助 v2 的目录（《向僵尸开炮》网页版双号互刷辅助）。先读
使用说明.md 和 README.md，再开始诊断。

先只读诊断：看 out\ui 下的 state_*.json、steps.json、counter.json、
autoloop_progress.json 和 out\logs 里最近的日志，判断卡在哪一步、什么
原因、哪个窗口。需要验证时只用只读预览（不加 -Confirm）。

如果 OCR 报「找不到 OCR 用的 python.exe」「OCR daemon 未就绪」或缺少
rapidocr_onnxruntime/onnxruntime：先按「安装 OCR 环境」提示词修复
Python/pip，并只改 config\settings.json 的 ocrPython / ocrDaemon /
ocrPythonFallbacks 三个字段（改前备份）。

要改 config 里的锚点/模板/时序前先说明并备份，改完跑对应的
tests\selftest-*.ps1（如 selftest-health -WithOcr、selftest-state 等）。
只有我明确同意时才允许执行带 -Confirm 的脚本去真实点击；默认不要点。

硬规则：异地登录必须整个停止；掉线要初始化两个窗口；别把分辨率/缩放
改坏；运行中不要手动操作游戏。如果当前没有游戏窗口，就只做离线修复/
测试，不要启动真实 UI。不要删除 out 下的现场（除非我同意）。
```

---

## 三、人工使用提示

1. 先自己试 `安装OCR环境.bat`；它失败或你想让 AI 全权处理时，再把
   「刷环辅助」文件夹路径（和本文件）交给 AI，复制第一段提示词。
2. 安装 Python / pip 时最好先别运行游戏辅助界面；装完跑自测即可，
   不需要真的开游戏。
3. AI 做完后，人工复核：
   - `config\settings.json` 里 `ocrPython` 是存在的 python.exe 绝对路径，
     `ocrDaemon` 是包内实际存在的 daemon，`ocrPythonFallbacks` 为空；
   - `config\settings.json.bak-*` 备份存在；
   - 运行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\selftest-health.ps1 -WithOcr`
     看到「全部通过」；或在界面点「初始化」不再报 Python/OCR 错误。
4. 给 AI 的权限边界：默认只读诊断、不加 `-Confirm`；你信任它并希望它
   代点游戏时，才明确说“允许 -Confirm”。即使允许，也不能绕过
   「异地登录立即停」「掉线初始化两窗口」等规则。
5. 包内固定路径说明：不含 Python 版的 daemon 在 `tools\ocr_daemon.py`；
   含 Python 版的 daemon 在 `python\ocr_daemon.py`，Python 本体在
   `python\python.exe`。安装脚本只处理不含 Python 版；含 Python 版坏了
   时先备份，再按 README 的 OCR 章节检查包内 python 是否完整。
