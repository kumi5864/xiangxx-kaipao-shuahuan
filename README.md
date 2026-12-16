# 《向僵尸开炮》双开互环脚本

刷环辅助 v2 —— Windows 双账号自动互刷小工具（PowerShell + WinForms + 截图/OCR/点击）。双击 `启动.bat` 打开界面；使用前先读 [使用说明.md](使用说明.md)。

当前发布版本：**v2.2（beta）**（2026-12-16 更新；基于 v2 重构版，beta 表示还没有大量真机测试）。

## 下载
- 到 Releases 下载发布包：**含 Python** 版解压即用；**不含 Python** 版双击 `安装OCR环境.bat` 安装 OCR 环境（或把文件夹交给 AI，用 AI安装与维护提示词.md 里的提示词）。
- 本仓库是源码（不含 Python 运行时和 `out/` 运行产物）。

当前包含：初始化（可单窗可双窗）、状态检测、房主建房、复制邀请码、从机进房、复制邀请码→从机进房一条龙、开战/等待结算/返回、上局队友确认、计数器 + 自动循环（开始/中断、按当前两窗状态接续、允许主从切换、循环上限显示+手动改+预估）、单次战斗最长时间（默认 20 分钟；超时→初始化两窗→自动循环从建房重开）、掉线/异地登录巡检（健康 OCR）、被对话框挡住时的解卡/解挡（初始化复位、底栏「战斗」×5）、主从切换测试、可折叠「测试」区、通用步骤上报与 UI 步骤灯、最小 WinForms UI。**用户口径：F5 就是调用初始化；代码里所有“F5 复位/刷新窗口”都已改成完整初始化流程（F5/最大化/网页全屏/固定窗口位置/像素等加载/连点战斗×5/像素确认主界面），只有初始化模块内部还保留原始 F5 按键。**
流程/像素模板只基于 v2 自己维护的参考和截图；仍不做抢招募等。

2026-12-16 新增：浏览器网页内容区/游戏画布归一化（初始化自动把浏览器窗口调到内容区恢复 0.6 比例，侧边栏、标签栏、底部栏等不再影响识别和点击坐标）；「模板维护」窗口（匹配诊断 + 框选重新截取 + 自动备份/恢复）；「AI 诊断」（优先调用本机 Codex / DeepSeek Harness / Claude 等 AI 命令行 + 可选 HTTP 接口 + 手动诊断包导出）；首次启动注意事项弹窗（分辨率/缩放/网页缩放/浏览器栏位/硬规则 + 示例图 + 永久关闭）；单实例 UI、启动清理残留后台进程、无锁读图与原子写图（解决多实例/缓存残留导致图片被锁住、识别或删除失败）。

v2.2（beta）新增：**锚点配置档案**（`default-2k` 与 `1920x1080`，按屏幕布局缩放自动切换，也可用 `锚点切换.bat` 手动切换；切换前会把当前 config 快照回旧档案，详见 [锚点校准教程.md](锚点校准教程.md)）；1920x1080 分辨率支持插件；主界面窗口可拖动缩放/最大化；默认支持分辨率加上 2560×1600（16:10 2K）；修复「主从切换测试」按钮缺少 counter 模块导致 `Switch-V2CounterRoles` 找不到的问题。1920x1080 已有用户实机跑通循环（手动重截的模板），beta 仍在收集更多测试结果。

## 打开 UI

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File ui.ps1
# 或双击（会新开一个 PowerShell 窗口，但不会隐藏 WinForms 窗口）
启动.bat
```

可选临时指定绑定：`powershell -NoProfile -STA -ExecutionPolicy Bypass -File ui.ps1 -HostHwnd 2165726 -GuestHwnd 264948`。

UI 结构（主窗口默认 ClientSize **936x960**；可拖动边缘缩放或双击标题栏最大化，内容会等比缩放并居中，最小约 720x760；内部卡片 444+444、测试/步骤/日志 panel 904，左右内容边界 16..920）：

- 两个窗口槽位（房主 / 从机）：勾选「参与初始化/校准」、悬停状态灯/原因、选择窗口（会列出游戏窗口；选另一个槽位已绑定的窗口会自动交换房主/从机）。
- 主界面**只有两行按钮**：
  - 第一行：**初始化**、**重新校准分辨率**、**计数器**、**测试**（折叠开关）。
  - 第二行：**开始**、**中断**、**允许主从切换**（勾选）、**循环上限**（NumericUpDown，可手动改）以及旁边的**预估值**；右侧显示 `循环进度：当前 X / 上限 Y 局` 和状态。
  - 红框里的其它动作全部收进「测试」折叠区：**开始/建房**、**复制邀请码→从机进房**、**检测是否开始**、**上局确认**、**上局确认→检测是否开始**、**主从切换测试**。**默认收起**，点「测试」才展开；本次打开期间会记住展开/收起，**下次启动清理后恢复默认收起**。
  - 空余的提示行右侧新增「**单次战斗最长时间**」输入（分钟，默认 20，范围 1~600），持久化到 `out\ui\autoloop_settings.json` 的 `battleMaxMinutes`；它同时决定 `battle` 的结算等待上限（`settleMaxWaitMs = 分钟×60000`）。
  - 初始化/重新校准使用勾选的角色；「开始/建房」只用房主；「复制邀请码→从机进房」「检测是否开始」「上局确认」「上局确认→检测是否开始」「开始」「主从切换测试」使用已绑定的房主+从机窗口，不依赖勾选。任一后台任务运行中所有动作按钮、计数器、测试折叠区、循环上限输入、单次战斗最长时间输入和「允许主从切换」勾选禁用；**只有自动循环运行中「中断」可用**。
- **循环上限**：默认按计数器/勾选自动更新——不勾主从切换 = 房主可打局数（房主票局数和房主体力局数取小）；勾选 = 房主可打 + 换主从后从机可打（主票/主体力与从机票/从机体力各自算，再相加）。手动改则允许超过预估；旁边仍显示「预估 N 局」；手动值本次界面会话有效，改回预估值恢复自动。实际每局两个号都消耗体力，所以仍可能按资源提前停止；到输入的上限则按上限停止。
- **开始**先读两窗状态决定接续步骤，然后一直刷到上限/资源/中断；**中断**立即终止正在运行的自动循环 worker 及全部子进程，不再继续刷新/点击。
- 计数器摘要（第一行右侧，两行）：`主剩余票 a 体力 b 主可打A次` / `从剩余票 c 体力 d 从可打B次      合计可打C 次`（C=A+B，均按票和各自体力取小）；悬停仍有完整票池/体力/最近判断说明。点「计数器」打开设置面板，可改房主票、房主体力、从机票、从机体力、每局房主票消耗、每局每人消耗体力；面板里实时显示当前房主可打、主+从预计。
- 流程步骤灯：位于按钮下方、日志上方，按 `config\steps.json` 顺序显示（现有 7 步：初始化房主、初始化从机、房主建房、复制邀请码、从机进房、开战/等待结算、上局队友确认）；灰=未开始、黄=进行中、绿=完成、红=失败；悬停看 note/时间。
- 日志区：实时显示后台模块回传的带毫秒时间戳日志。
- 状态灯：**红=未初始化**（没有该窗口的初始化记录）、**黄=后台任务运行中，或窗口被改动/状态过期/不可用**、**绿=初始化成功且分辨率、位置正常**。悬停灯或原因文字会显示原因。

UI 自己**不抓图、不 OCR**：它启动一个只读的后台 `state-monitor.ps1`（状态检测模块）和后台任务进程（`init.ps1` / `create-room.ps1` 等）。自动循环运行期间会通过 `out\ui\ocr_pause.json` 让 state-monitor 暂时只做像素检查、不做常驻 OCR（见「巡检」节）。定时器只读取：

- `out\ui\init_<hwnd>.json`（按窗口独立保存的初始化成功记录）
- `out\ui\state_<hwnd>.json`（页面/分辨率/位置状态）
- `out\ui\steps.json`（各流程步骤的上报状态，毫秒时间）
- 后台任务写出的日志

**启动清理**：每次打开 UI 时（`ui.ps1` 调 `Show-UiApp` 之前，只做一次，不在运行中的定时器里做）会先读取上一份设置里的 `battleMaxMinutes`，然后清掉 `out\ui` 全部运行状态（含绑定、计数器、`init_*`/`state_*`、步骤灯、进度、结果、worker/监视器日志、OCR 让位）、`out\logs`、`out\ocr`、`out\last_loaded_*.png` 和 `out\last_init_ready.png`，最后只把 `battleMaxMinutes` 写回设置文件。`allowSwap`/`showTest` 每次启动恢复默认（勾选 / 收起），`config` 目录不动。清理后 UI 仍按原有“首次运行”逻辑自动发现当前可见游戏窗口并写新的绑定；如果不想自动绑定，启动后点对应槽位「选择窗口…」改选即可。

窗口只在启动/用户点「选择窗口」时枚举（`Get-V2GameWindows`），定时器不做窗口枚举。

初始化记录是新版新增的；旧版实跑过但没留下 `init_<hwnd>.json` 的窗口，第一次打开 UI 会显示红灯，点一次对应窗口的「初始化」（只勾该窗口即可）后就会保存并变绿。

## 入口和模块

| 文件 | 作用 |
|---|---|
| `init.ps1` | 初始化入口。默认只读；`-Confirm` 真实执行；`-SingleRole host/guest/both`；`-RecalibrateOnly` 只重设分辨率/位置；`-CheckOnly` 只健康检查 |
| `create-room.ps1` | 房主建房入口。默认只读预览；`-Confirm` 真实执行（可用 `-Pick` 点选房主窗口） |
| `copy-code.ps1` | 复制房间邀请码入口。默认只读预览；`-Confirm` 才点击复制图标并校验剪贴板 |
| `join-room.ps1` | 从机进房入口。默认只读预览；`-Confirm` 才点击气泡/招募/邀请码/输入框/确认并 Ctrl+V |
| `copy-join.ps1` | UI 一条龙内部编排：`copy-code -Confirm` 成功后，用同一剪贴板执行 `join-room -Confirm`；任一步失败停止 |
| `battle-round.ps1` | 开战/等待结算/返回入口。默认只读预览；`-Confirm` 才等从机、点开始、确认两窗画面变化、等 6 分钟、OCR 结算、两窗点返回；结算最长按设置 `battleMaxMinutes`（默认 20 分钟），超时结果 `settle_timeout`；`-Resume` 从当前战斗/结算状态接续（不重新点开始、不重复计数） |
| `team-confirm.ps1` | 上局队友确认入口：等房主/从机上局邀请弹窗，只点黄色确认，等房主人数变成 multi。默认预览，`-Confirm` 才点 |
| `team-battle.ps1` | 「上局确认→检测是否开始」编排：先 `team-confirm -Confirm`，成功后才 `battle-round -Confirm`；共用日志，失败即停 |
| `counter.ps1` | 计数器独立入口：查看/设置票、体力、每局消耗；可 `-Set` / `-ResetGames` / `-SwapRoles`；不绑定游戏窗口 |
| `auto-loop.ps1` | 自动循环入口（UI「开始」）：先读两窗状态决定建房/复制进房/已双人检测/战斗结算接续/上局确认，再按上限循环；`-Limit` 可传手动上限（UI 手动改时传，默认按计数器算）；默认预览，`-Confirm` 才执行 |
| `swap-test.ps1` | 主从切换测试入口（仅验证）：交换窗口绑定 + 计数器票/体力 → 按新角色初始化两窗（内部 F5/全屏/固定窗口/等加载）→ 报告新角色；默认预览，`-Confirm` 才执行 |
| `health.ps1` | 独立巡检入口（只读）：给定窗口或 bitmap 跑一次 OCR，只返回 ok/network/kicked，写 `out\ui\health_result.json` |
| `unblock.ps1` | 独立解卡/解挡入口：先巡检，network→两窗按初始化流程复位、kicked→停止；否则底栏可见→战斗×5、不可见→该窗按初始化流程复位（能单窗就单窗）；默认预览，`-Confirm` 才动 |
| `ui.ps1` / `启动.bat` | 最小 UI 入口；调用 `Show-UiApp` 前执行一次启动清理（见上） |
| `state-monitor.ps1` | UI 后台状态监视器（只读，写 `state_<hwnd>.json`）；自动循环持有 OCR 让位标记时跳过 OCR、只做像素检测 |
| `lib\core.ps1` | 公共底层：配置、毫秒日志、窗口几何、OCR daemon、像素模板、点击、`Invoke-V2ClickAssertRetry`、通用步骤上报 `Report-V2Step` |
| `lib\init-module.ps1` | 初始化流程与健康检查；成功后写 `init_<hwnd>.json` |
| `lib\state.ps1` | 页面/对话框状态检测：像素模板优先，必要时中心小区域 OCR；房间人数 OCR |
| `lib\team.ps1` | 上局邀请弹窗/确认按钮识别、计划、只读预览和执行流程 |
| `lib\counter.ps1` | 计数器状态、容量计算、成功开打计数/扣减、结算后继续/换主从/停止判断，原子写 `out\ui\counter.json` |
| `lib\autoloop.ps1` | 自动循环共享逻辑：设置（allowSwap/showTest/battleMaxMinutes）/进度、启动清理、开始点判定、当前/上限与停止门、主从切换（绑定+计数器）、调用初始化流程让两窗就绪、settle_timeout→双窗初始化再重建 |
| `lib\health.ps1` | 独立巡检与 OCR 让位控制：只判 network/kicked，支持窗口/bitmap/双窗 |
| `lib\unblock.ps1` | 解卡/解挡计划与执行：健康优先、底栏模板可见性、底栏战斗×5或单窗初始化、单窗/两窗初始化调用、处理后仍挡判定 |
| `lib\room.ps1` | 建房流程：固定锚点 + 点击断言重试；寰球救援行图标相对定位挑战；OCR 锚点发现缓存 |
| `lib\copycode.ps1` | 复制邀请码：房间页检查、邀请码 OCR、复制图标模板定位、剪贴板校验、重试 |
| `lib\joinroom.ps1` | 从机进房：各步像素模板断言、固定锚点、点击断言重试、Ctrl+V、跳过逻辑 |
| `lib\battle.ps1` | 开战流程：等从机到齐、开始按钮模板/OCR 定位、点击断言重试、两窗截图变化、6 分钟等待、每 3~4 分钟巡检掉线/异地登录、结算关键词 OCR、返回按钮定位与点击断言；结算最长等待读取 `battleMaxMinutes`；超时状态 `settle_timeout`；成功进入战斗时计数扣资源；支持从当前战斗/结算接续 |
| `ui\UiModel.ps1` | UI 只读模型：读状态文件，计算窗口灯色/原因/页面文字、步骤灯视图、计数器摘要、循环进度/上限/状态与悬停说明 |
| `ui\UiWorker.ps1` | 启动/停止后台任务（含 swaptest）、状态监视器、读日志尾；`Stop-UiProcessTree` 整棵进程树中断 |
| `ui\UiBindDialog.ps1` | 窗口选择对话框 |
| `ui\UiCounterDialog.ps1` | 计数器设置面板（6 个数值槽 + 实时容量预览；保存写计数器文件） |
| `ui\App.ps1` | WinForms 外观（ClientSize 936x960，内部宽 904）、事件、定时器；主界面两行按钮 + 测试折叠区（默认收起）+ 循环上限输入/预估/进度 + 单次战斗最长时间输入 + 窗口卡片 + 流程步骤灯 + 日志 |
| `lib\template-maint.ps1` | 模板自助维护：扫描所有配置里的模板引用 → 当前画面匹配诊断 → 保存新 PNG 并更新 cx/cy/fx/fy → 备份/恢复 |
| `ui\UiTemplateDialog.ps1` | 模板维护窗口（截取房主/从机画面、列表诊断、框选新图标、恢复备份） |
| `lib\ai.ps1` | AI 只读诊断：现场打包（截图/状态/OCR/模板诊断/日志）、本机 AI 命令行调用（codex/dsh/claude 等，占位符 + 超时 + 进程树终止）、OpenAI 兼容 `/chat/completions` 调用、API Key 的 DPAPI 加密保存、手动诊断包 |
| `ui\UiAiDialog.ps1` | AI 诊断窗口（本地 AI 命令行/预设检测、HTTP 接口设置、测试连接、导出诊断包、调用 AI 诊断） |
| `ai-diagnose.ps1` | AI 只读诊断命令行入口（`-NoApi` 只导出、`-TestConnection` 测试接口） |
| `config\template-labels.json` | 模板维护窗口的中文名称与适用画面说明（仅显示用，不影响识别） |
| `config\ai.json` | AI 来源配置（`mode=local` 本机命令默认；HTTP 接口的 API Key 以 DPAPI 加密保存） |
| `ui\UiStartupNotice.ps1` | 首次启动注意事项弹窗；`config\ui-prefs.json` 的 `hideStartupNotice` 永久关闭偏好；UI 自测用 `V2_UI_TEST_DRIVER` / `V2_UI_SKIP_STARTUP_NOTICE` 跳过 |
| `ui\UiScale.ps1` | 主界面窗口缩放：`FormBorderStyle=Sizable`、可最大化，`Add-UiResponsiveScaling` 按 936x960 设计尺寸等比缩放全部控件/字体并居中（最小缩放 0.75） |
| `plugins\1920x1080\plugin.json` | 可选 1920x1080 分辨率支持插件（声明 `supportedResolutions`；删除插件目录即停用） |
| `plugins\1920x1080\README.txt` | 1920x1080 插件说明与验证范围 |
| `config\first-run-notice.txt` | 首次启动弹窗正文（可直接改文字） |
| `config\ui-prefs.json` | 界面偏好（运行时生成；目前保存 `hideStartupNotice`） |
| `docs\browser-example.png` | 首次启动弹窗右侧的正确浏览器示例图（用户提供） |
| `config\state.json` + `config\templates\state\` | 状态页面/对话框模板配置 |
| `config\room.json` | 建房锚点、寰球救援行图标→挑战偏移、OCR 发现区域 |
| `config\copycode.json` + `config\templates\copycode\` | 复制图标锚点/模板（34x41）、邀请码 OCR 区域、重试参数 |
| `config\joinroom.json` + `config\templates\joinroom\` | 气泡/聊天面板/招募标签/邀请码按钮/输入框/蓝确定/黄确认模板与锚点；Edge 浏览器输入框专用模板 |
| `config\battle.json` + `config\templates\battle\start_game.png` | 开始按钮模板、开始按钮 OCR 兜底区域、两窗变化阈值、6 分钟/轮询/上限时序、结算关键词、巡检间隔 `healthInspectIntervalMs` |
| `config\team.json` + `config\templates\team\` | 上局邀请弹窗形状、确认按钮模板（房主/从机）、确认坐标兜底、恢复提示 |
| `config\steps.json` | 流程步骤清单（id / 中文名 / role host|guest|both），UI 步骤灯按这里顺序显示 |
| `config\init.json`、`config\settings.json`、`config\templates\` | 初始化设置 |

## 状态检测

`lib\state.ps1` 的 `Get-V2PageState` / `Get-V2PageStateFromBitmap` 返回：

`code` ∈ `home / base / hall / room / battle / battleLoading / settle / loading / dialog / unknown`
（`battleLoading`、`loading`、多数对话框靠小区域 OCR；页面先用像素模板，模板失败/被遮挡时才 OCR。）

对话框识别（`code=dialog`，`dialog=`）：

- 像素模板：`teamInviteHost`（是否邀请上局队友）、`teamInviteGuest`（收到上局队友邀请）——这两个对话框不压暗房间页，所以必须靠像素模板先判。
- OCR：`inviteInput`（输入邀请码）、`browserPrompt`（浏览器输入框）、`consent`（用户协议）、`network`（网络断开）、`kicked`（异地登录）、`chat`（聊天面板）、`patrol`（巡逻弹窗）、`gift`（见面豪礼）；无法识别但页面被压暗时为 `overlay`。
- `Get-V2RoomOccupancy` 用「邀请」区域小 OCR 区分 `single`（邀请）/`multi`（踢出/离开）。
- `Test-V2StateIsHardStop` 把 `kicked`/`network` 标为硬停。

浏览器或浏览器窗口太大/不是 740x1308 时模板位置会按窗口比例缩放；标准 740x1308 已验证。network/kicked 已用用户提供的真实裁剪弹窗截图验证（见 `tests\refs\restart_kicked_user.png`、`restart_network_user.png`，OCR 分别判为 kicked/network）；loading 页、battleLoading 仍只验证了 OCR 分类与合成文本。

## 房主建房

流程：入口状态 →（主界面）点底栏「基地」→ 像素断言基地页（基地按钮橙色高亮 + 研究所模板）→ 点「历练大厅」锚点 → 像素断言大厅页（寰球救援行 3 个图标至少 2 个命中）→ 用宝箱/钻石/钥匙三个固定图标的坐标 + 固定偏移算「挑战」中心 → 像素断言房间页（方案/成就/排行至少 2 个命中）→ 成功后区域 OCR 读单人/多人。

- 已经在房间：跳过建房，直接返回房间状态和人数 OCR 结果。
- 主界面、基地页：可以建房。
- 其他页面（历练大厅、战斗、加载、结算、对话框）：报错，不盲点。
- 每一步点击都走 `Invoke-V2ClickAssertRetry`：点击 → 等待目标像素断言 → 失败重新定位+抖动重试 4 次 → 仍失败报错。重试前会做状态守卫；发现对话框/硬停/加载中会中止而不是继续盲点。
- 锚点坐标在 `config\room.json`；`历练大厅`/`挑战` 锚点由参考截图 OCR 结果换算成画布比例缓存。若配置缺失且当前在对应页面，会小区域 OCR 查出并写 `out\anchors_cache.json`。
- 每次预览/执行结束会在 `out\ui\room_result.json` 写出结果摘要（入口状态、是否新建、最终页面、单人/多人、步骤），供后续流程或界面读取。

只读预览：

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File create-room.ps1 -HostHwnd 2165726
```

真实执行：

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File create-room.ps1 -Confirm -HostHwnd 2165726
# 或 -Confirm -Pick
```

## 复制邀请码

入口（房主房间页）：

```powershell
# 只读预览：不点击、不清空/不读/不写剪贴板
powershell -NoProfile -STA -ExecutionPolicy Bypass -File copy-code.ps1 -HostHwnd 2165726

# 真实复制：需要 STA（读写剪贴板）
powershell -NoProfile -STA -ExecutionPolicy Bypass -File copy-code.ps1 -Confirm -HostHwnd 2165726
# 或 -Confirm -Pick 点选窗口
```

- 只处理房间页：预览时若不是房间页会明确提示并跳过；`-Confirm` 时明确失败、不点击。
- 邀请码用房间邀请码区域的本地 OCR 读取（`config\copycode.json` 的 `inviteCodeRegion`，只读那一小块）。
- 复制图标是 34x41 的固定图标模板（`config\templates\copycode\invite_copy_icon.png`），中心锚点 `inviteCopyIcon` 约 (676,794)；点击中心黄色区域。
- `-Confirm` 每次点击前清空系统剪贴板，点击后读取剪贴板：必须是 8 位 `[0-9A-Z]` 且等于当前房间 OCR 码；不一致就在图标中心附近 ±3px 抖动重试，最多 4 次；仍失败报错并提示 `inviteCopyIcon` 锚点/模板与邀请码 OCR 区域。
- 结果写 `out\ui\copycode_result.json`：`success`、`status`（`would_copy`/`copied`/`not_room`/`failed`）、`code`、`roomCode`、`attempts`、`reason`、`anchorHint`。
- 复制结果已写文件供 UI/协调者读取；本版没有在 UI 加「复制邀请码」按钮，也没有在「开始/建房」后自动接这一步。

## 从机进房

入口（从机窗口；先让系统剪贴板里有 8 位邀请码——可用 `copy-code.ps1` 或手动复制）：

```powershell
# 只读预览：不点击、不发 Ctrl+V；只读剪贴板和当前页面
powershell -NoProfile -STA -ExecutionPolicy Bypass -File join-room.ps1 -GuestHwnd 2165726

# 真实进房（必须 STA）
powershell -NoProfile -STA -ExecutionPolicy Bypass -File join-room.ps1 -Confirm -GuestHwnd 2165726
# 或 -Confirm -Pick 点选从机窗口
```

流程：主界面右下奶油色聊天气泡 → 聊天面板（世界频道）→ 左栏「招募」标签（选中橙色高亮）→ 招募频道右侧圆形「邀请码」按钮 → 游戏提示窗「请输入邀请码」→ 浏览器原生输入框 → Ctrl+V → 蓝色「确定」→ 游戏黄色「确认」→ 房间页。若入口是基地等仍显示底栏的页面，先点底栏「战斗」回主界面再走这条链路。

- 跳过：已在房间 → `already_in_room` 直接成功；已在聊天面板 → 跳过聊天气泡；已在招募频道（橙色招募标签 + 邀请码按钮都在）→ 跳过招募。也能从半途继续：若当前已经是游戏「输入邀请码」提示窗，计划从 `input` 开始；若已经是浏览器输入框，计划从 `paste` 开始。当前页面是基地或其它仍显示底部导航栏的页面（用底栏 7 个图标命中数判定，基地实测 5/7）→ 计划先从 `return_home` 开始：点 `config\init.json` 的 `fight` 锚点（底栏「战斗」中心，740x1308 下约 (361,1190)）并用像素确认进入 `home`，点击和断言走统一点击重试；回不到主界面才报错。大厅/房间/战斗/结算/加载页没有底栏、或屏幕被遮罩 → `not_ready`，不点击。
- 每次点击走同一个 `Invoke-V2ClickAssertRetry`：点击 → 像素模板断言 → 重试（气泡/招募/邀请码/输入框/蓝确定/黄确认各有独立断言与下一步前守卫）。模板匹配不到点击元素时用同中心锚点；仍失败会报出对应锚点名。
- 具体模板：`chatBubble`、`chatHeader`（聊天面板打开）、`recruitSelected`（招募橙色高亮）、`recruitInvite`（信封/叠卡邀请码按钮）、`gameInput`（灰色输入条）、`gameConfirm`（黄色确认）、`browserOk`（旧 Chrome 蓝色确定）、`browserOkEdge`（Edge 蓝色确定）、`browserPrompt`（Edge 白色输入框/「请输入」区域）。点输入框后，任一浏览器输入框模板命中就断言成功；模板都没命中时，用与状态检测同一块 OCR 区域识别「请输入」+「确定/取消」，并用 OCR 的「确定」坐标兜底点击。这里不再要求游戏内黄色提示窗出现在断言里。
- 发送 Ctrl+A、Ctrl+V 前会再次校验剪贴板仍是 8 位码，并把浏览器窗口置前（先全选再粘贴，避免旧内容叠加）；粘贴后点蓝色「确定」，断言浏览器输入框的三种模板都消失且游戏提示窗回来；最后点黄色「确认」，用状态检测确认进入房间页。输入框步骤等待 12 秒，浏览器输入框半途起点直接按 `paste → browserOk → gameConfirm` 计划走。
- 结果写 `out\ui\joinroom_result.json`：`success`、`status`（`would_join`/`joined`/`already_in_room`/`not_ready`/`failed`）、`clipboardCode`、`roomCode`、`steps`、`currentCode/currentLabel`、`reason`。
- 本轮没有单独的「从机进房」按钮；它通过下一节的「复制邀请码→从机进房」一条龙按钮接入 UI（`join-room.ps1` 仍可单独运行）；结果文件保留给协调/排查读取。

## 复制邀请码→从机进房（UI 一条龙）

- UI 按钮「复制邀请码→从机进房」使用当前绑定的房主+从机两个窗口（不看勾选框），点击后启动 `copyjoin` 后台编排 `copy-join.ps1 -Confirm`；运行中按钮禁用，结束后恢复。
- 编排逻辑：先把步骤灯里的 `copy_code`、`join_room` 置为 `pending`，再以子进程运行 `copy-code.ps1 -Confirm -HostHwnd <房主> -LogPath <同一日志>`；只有 copy-code 退出码为 0 才用同一系统剪贴板启动 `join-room.ps1 -Confirm -GuestHwnd <从机> -LogPath <同一日志>`。任一步退出码非 0 立即停止并返回非 0。
- 两个子入口照旧走现有模块和步骤上报（`copy_code`、`join_room` 各自 running/done/failed），日志都追加到同一个 `out\ui\worker_copyjoin_*.log`，UI 日志区照常实时显示；失败时步骤灯停在对应红/灰状态。
- 只读演示/验证：
  - 临时 UI 副本里用 Win32 实际点击过按钮（`copy-join.ps1` 换成 dummy，不碰游戏）：按钮存在、初始可用、点击后 worker 参数为 `Confirm=true` 且 Host/Guest 正确、运行中按钮禁用、worker 结束后恢复；记录在 `out\ui-copyjoin-click-test.json`。
  - 按钮实装后的全新 UI 截图：`out\ui-steps-screenshot.png`（含按钮和当前步骤灯）。
- 注意：当前正在运行的 UI 如果是加按钮前启动的，需要关闭再打开 UI 才会加载新按钮；两条真实 `-Confirm` 链（真实复制邀请码→真实从机进房）尚未由本版本整链实机执行。

## 开战 → 等结算 → 返回（UI 的「检测是否开始」）

入口：`battle-round.ps1`（默认只读预览，`-Confirm` 才操作；UI 按钮使用已绑定的房主+从机两个窗口，不看勾选框）。

```powershell
powershell -NoProfile -STA -ExecutionPolicy Bypass -File battle-round.ps1 -HostHwnd 264948 -GuestHwnd 2165726
powershell -NoProfile -STA -ExecutionPolicy Bypass -File battle-round.ps1 -Confirm -HostHwnd 264948 -GuestHwnd 2165726
```

`-Confirm` 的流程：

1. 等房主房间人数变成 `multi`（从机到齐）、两个窗口都是 `room`、房主「开始游戏」可定位；最多等 3 分钟。使用 `Get-V2RoomOccupancy` 的小区域 OCR 和开始按钮模板定位。
2. 点房主「开始游戏」：优先 `config\templates\battle\start_game.png`（当前 Chrome 房主房间实测中心≈(364,1170)）；旧 Edge/不同布局模板不匹配时，用 `startGameOcrRegion` 的区域 OCR 找「开始游戏」兜底。点击走 `Invoke-V2ClickAssertRetry`，断言“房主画面相对点击前发生变化”。
3. 确认房主、从机两个窗口的画面都变化：用 `V2Pix.MeanAbsDiff`（采样步长 4）分别对比点击前基线，平均像素差 ≥20 且连续两次轮询都满足，才算“进入战斗”。这里只认两窗画面变化，不依赖 OCR 识别战斗页。
4. 进入战斗后停掉**本模块进程**的 OCR daemon，等待 6 分钟；等待期间每 3~4 分钟（当前 210 秒）用独立巡检 OCR 检查两窗是否出现掉线/异地登录弹窗，每分钟更新一次步骤 note。自动循环运行时还会通过 `ocr_pause.json` 让 UI 的 `state-monitor` 停止常驻 OCR；单独运行 `battle-round` 时 state-monitor 保持原节奏。
5. 6 分钟后重新启动 OCR，两个窗口每 20 秒用状态检测同一块 OCR 区域检查「奖励总览 / 伤害统计 / 问题上报」，三个关键词至少命中两个才判定结算页；从进入战斗起最多等「单次战斗最长时间」——默认 20 分钟，UI 可调并持久化到 `battleMaxMinutes`，`Get-V2BattleConfig` 用该分钟数覆盖 `battle.timing.settleMaxWaitMs`。超时结果 `status=settle_timeout`；自动循环收到后走初始化两窗 → 从建房重开下一轮，不再把超时只当普通失败。结算轮询期间巡检仍按 210 秒节奏继续，命中结算后在点返回前再巡检一次。
6. 两个窗口依次点结算页「返回」：优先 `config\state.json` 的 `settle_return` 像素模板（740x1308 参考中心≈(362,1148)），OCR 找「返回」兜底；每次点击后用 OCR 确认结算关键词消失。本版不强制等待回房间（返回后可能弹上局队友邀请等，不在本流程处理）。

- 结果写入 `out\ui\battle_result.json`；日志运行进程 `worker_battle_*.log`；步骤灯新增 `battle_round`（「开战/等待结算」，角色 `both`），开始、从机到齐、点击开始、两窗变化、6 分钟等待、OCR 轮询、结算、返回都会改 note。成功进入战斗时在 `battle_round` 流程内调用计数器 `Register-V2CounterBattleStarted`。巡检发现 network/kicked 时结果状态为 `network`/`kicked` 并使步骤失败，由调用方（自动循环/解卡）处理。
- `Invoke-V2BattleRound` 返回对象包含 `battleAt`（初始为空字符串）；失败 catch 先写原始 `reason`，再在保护性 try/catch 里写 `battleAt`，写该字段失败不会覆盖真正的失败原因（避免之前的 `battleAt` 不存在导致二次抛错、把原始错误吞掉）。
- `-Resume`（自动循环「开始」在两窗都在战斗/战斗加载/结算时使用）：跳过“等从机/点开始/计数 hook”；两窗都在结算页时跳过 6 分钟等待；否则按计数器 `lastBattleAt` 计算剩余等待（没有可用时间则按完整 6 分钟）；之后照常巡检、OCR 结算、点两窗返回。结果写同一个 `battle_result.json`，状态仍是 `returned`，`resumed=true`。预览 `-Resume` 只读报告 `would_resume` / `not_resumable`。
- 只读实测（当前两个窗口在房间、从机已到齐、都 742x1309）：`battle-round.ps1 -HostHwnd 264948 -GuestHwnd 2165726` 预览返回 `status=would_start`，`guestArrived=true`、`startButtonFound=true`、来源 `template:startGame`，没有点开始游戏，结果在 `out\ui\battle_result.json`。
- 当前正在运行的 UI 如果是本轮改动前启动的（旧控件/旧宽度），需要关闭再打开 UI 才会加载窄窗口 936x960、单次战斗最长时间输入、启动清理、新按钮、开始/中断/允许主从切换勾选/循环进度/测试折叠/主从切换测试、7 步步骤灯、新两行计数器摘要/面板和 OCR 让位支持；**真实 `-Confirm` 整链**（真实点开始、真实等 6 分钟/20 分钟超时、真实巡检、真实 OCR 结算并点两窗返回）尚未由本版本执行，保留给用户侧实机验证。

## 上局队友确认

- 入口：`team-confirm.ps1`（默认只读预览，`-Confirm` 才点击；UI 按钮「上局确认」），编排入口：`team-battle.ps1`（UI 按钮「上局确认→检测是否开始」；先确认、成功后才启动 `battle-round -Confirm`）。
- 流程：房主等待 `teamInviteHost` 弹窗最多 10 秒 → 只点黄色「确认」 → 从机等待 `teamInviteGuest` 弹窗最多 20 秒 → 点从机黄色「确认」 → 等房主房间人数 `multi`（每次等 10 秒，最多 3 次）。没有看到对应弹窗不点；只认这两种邀请弹窗，不点取消。
- 弹窗先像素模板判；不命中再用状态区域 OCR。确认按钮优先 `config\templates\team\host_confirm.png` / `guest_confirm.png`；模板不中时在状态 OCR 的「确认」框里取距预期按钮中心最近者（排除太远和取消）。模板/OCR 坐标参考：房主约 (623,957)，从机约 (596,975)，以 `config\team.json` 的 `confirmReferenceCenter` 为准。
- 结果写 `out\ui\team_result.json`；UI 步骤灯新增 `team_confirm`（「上局队友确认」，角色 both）。失败状态 `host_dialog_missing` 会提示恢复动作 `refresh_guest_to_home_then_rejoin`（刷新从机回主界面再从机重走进房），但自动循环流程没有自动执行这条恢复链。
- 测试参考：`tests\refs\team_host_user.png`（用户给的房主弹窗截图，像素模板不中、OCR 兜底找到确认≈(609,868)）、`team_guest_user.png`（从机，确认≈(605,975)）；另有整窗参考图 `testbed\out\_last_r1_host_invite_dialog.png` / `_last_r1_guest_invite_dialog.png`。自测 29 项通过（`-WithOcr`）。真实游戏窗口上的 `team-confirm -Confirm` 尚未由本版本执行。

## 计数器与自动循环

- 计数器状态：`out\ui\counter.json`。字段包括 `hostTickets`、`hostStamina`、`guestTickets`、`guestStamina`、`ticketCost`、`staminaCost`、`gamesStarted`、`swaps`、`lastDecision/lastDecisionReason/lastDecisionAt`、`lastBattleAt`、`initialized`。手动入口：`counter.ps1 -Set -HostTickets 12 -HostStamina 80 -GuestTickets 8 -GuestStamina 70 -TicketCost 1 -StaminaCost 10`（可组合 `-ResetGames`、`-SwapRoles`；负资源/每局消耗 0 会拒绝）。
- 资源语义：房主票只由当前房主号出；每局两个号各自消耗 `staminaCost` 体力。成功进入战斗时（`battle-round` 两窗确认已进入战斗后）`gamesStarted +1`，并扣房主票和两个号体力；某项不够扣时不扣成负数并记 `Shortfall`，但计数仍 +1。
- 决策顺序：未初始化 → 停止；任一号体力 < 每局体力消耗 → `stop_stamina`；两个号都不够票 → `stop_no_tickets`；房主票不够但从机票够 → `swap`；否则 `continue`。
- 容量（循环上限口径）：`hostTicketGames=floor(hostTickets/ticketCost)`、`guestTicketGames=floor(guestTickets/ticketCost)`、`hostStaminaGames=floor(hostStamina/staminaCost)`、`guestStaminaGames=floor(guestStamina/staminaCost)`；**房主可打 = min(hostTicketGames, hostStaminaGames)**；**主+从预计 = 房主可打 + min(guestTicketGames, guestStaminaGames)**（“主多少 + 从多少，体力各自算”）。**票池按两个号各自能独立开局的次数相加，余票不合并**（例如票 3/7、每局 5 → 只能 1 局，而不是 2 局）。实际开打仍要求每局两个号体力都够，所以预计上限可能因另一号体力提前停。
- **开始按钮**（`auto-loop.ps1 -Confirm`）先读当前两窗状态，再确定接续步骤：
  - 两窗都在主页/基地 → `create-room → copy-code → join-room → battle-round`；
  - 房主在房间：两窗都在房间且房主房间人数 `multi` → 直接 `battle-round`；否则 → `copy-code → join-room → battle-round`；
  - 两窗都在战斗/战斗加载/结算 → `battle-round -Resume` 接续（不重新点开始、不重复计一次开打；两窗都在结算时跳过 6 分钟等待；否则按计数器 `lastBattleAt` 计算剩余等待，没有可用时间则按完整 6 分钟）；
  - 上局队友邀请弹窗 → 交给正常循环（`team-battle`/可能的主从切换）；
  - 其它两窗状态（例如一个窗口在战斗、一个在主页，或房主被聊天弹窗挡住）→ 明确报错，不猜、不盲点。
- **本次循环上限/进度**：默认按当前「允许主从切换」设置和计数器算：勾选时用 `RemainingGames`（房主可打+从机可打，各自票/体力），未勾选时用 `CurrentRoleGames`（当前房主可打）。UI 的「循环上限」输入框默认就是该值，可手动改；改后 Start-UiWorker 通过 `auto-loop.ps1 -Limit` 传入，进度上下文和停止门都用手动值；旁边一直显示按计数器算的「预估 N 局」，允许手动超过预估。未手动时随勾选/计数器/重新打开 UI 重新按计数算；手动值本次界面会话有效，改回预估值恢复自动。进度上下文 `startGames` = 开始时 `gamesStarted`，当前 = `gamesStarted - startGames`（只算本次开始后成功进入战斗的局数）；UI 始终显示 `循环进度：当前 X / 上限 Y 局`；每成功进入战斗 +1；到上限在下一轮开始前停止并写明原因。若开始点是正在战斗/结算，该局在开始前已经计过，本循环不重复计数，因此初始当前从 0 开始、上限是之后还能新开的局数。
- **允许主从切换**：本次打开期间保存在 `out\ui\autoloop_settings.json`（`allowSwap`，无文件时默认 `True`）；**下次启动清理会恢复默认勾选**（只有 `battleMaxMinutes` 跨启动保留）。结算后房主票不够但从机有票时：勾选 → 交换主从资源+窗口绑定，记录「允许主从切换=已勾选；房主票不足、从机有票 → 已切换主从并重开」，再按新角色走初始化流程（初始化内部 F5/最大化/网页全屏/固定窗口/等加载/主界面就绪）后从建房重开；未勾选 → 记录「房主票不足且未启用主从切换，循环停止」并直接停止，不换主从。两种情况的日志、进度状态均不同。
- **循环停止**：除资源/上限/未启用主从切换外，每次子流程失败会按「巡检→解卡」处理（network→两窗按初始化流程复位、kicked→停止、普通阻挡且底栏可见→底栏战斗×5、底栏不可见→该窗按初始化流程复位）；连续解卡/恢复最多 2 次。停止时 `out\ui\autoloop_progress.json` 写 `running=false`、`status`、`reason`、当前/上限；UI 日志和进度区都可见。
- **中断按钮**：运行自动循环时可用。点击后 UI 用 `taskkill /PID /T /F` 终止自动循环 worker 整棵进程树（含建房子进程、战斗子进程等），不再继续任何刷新/点击；在 UI 日志和 worker 日志追加「已中断」，进度上下文标为 `interrupted`。UI 的 FormClosed 也改为整树终止 worker，避免留下子进程。
- **主从切换测试按钮**（仅验证，位于测试折叠区）：`swap-test.ps1 -Confirm` 交换窗口绑定与计数器里的房主/从机票、体力 → 按新角色初始化两窗（**内部 F5/全屏/固定窗口/等加载/主界面就绪，而不是裸 F5**）→ 报告新房主/新从机；结果写 `out\ui\swap_test_result.json`，包含 `counterSwapped`/`counterAfter`/`initUsed`。测试按钮默认收起；展开「测试」后可见。
- **UI 摘要与面板**：`ui\UiModel.ps1` 的 `Get-UiCounterViewData` 生成第一行右侧两行摘要（`主剩余票/体力/主可打`；`从剩余票/体力/从可打 + 合计可打`）；`ui\UiCounterDialog.ps1` 是模态设置面板，6 个数值槽（保存写计数器文件），状态区实时显示「已成功开打 / 换主从 / 当前房主可打 / 主+从预计 / 最近自动判断」；`Get-UiLoopProgressViewData` 生成循环进度/上限/状态（含工具提示）并接受 UI 的上限输入值。临时 UI 副本自测已实际点开、改数、保存并重读，也测过两行布局、936x960 窄窗口/按钮不截断、测试折叠区默认收起/展开、勾选上限 6↔10、手动上限 5、单次战斗最长时间 20→25 持久化、开始/中断、计数器/进度。
- 运行日志写 UI 的 worker 日志；计数器状态由 `battle-round` 的 hook 持续更新；自动循环换主从和主从切换测试都通过 `Switch-V2AutoLoopRoles -SwapCounter` 同时换计数器资源与绑定；换角色后的 F5 现在经由初始化流程（含网页全屏/固定窗口/加载/主界面就绪），不再单独发裸 F5。

## 掉线/异地登录巡检（OCR 兜底）

- 独立入口：`health.ps1`。用法：`health.ps1 -HostHwnd 111 -GuestHwnd 222`（双窗）、`-Hwnd 111`（单窗）或 `-BitmapPath out\some.png`（bitmap）。只读 OCR，不点击、不初始化；结果写 `out\ui\health_result.json`。库函数：`Invoke-V2HealthInspect`、`Invoke-V2HealthInspectFromBitmap`、`Get-V2HealthPair`。
- 只判两类弹窗：`network`（网络断开/请重新连接/重新连接）与 `kicked`（在其他地方登录/在其它地方登录/请下线确认）。其它弹窗（见面豪礼、巡逻、聊天、队友邀请等）一律返回 `ok`；同时出现时 `kicked` 优先。
- 调用方规则：`network` → 调用方按初始化流程复位两个窗口（不再裸 F5；`unblock.ps1`/`auto-loop.ps1` 会执行）；`kicked` → 整个循环立刻停止。
- 等待战斗/结算期间：`battle-round` 在进入战斗后的 6 分钟等待和结算轮询中，每 **210 秒（3.5 分钟）**巡检一次两个窗口（等待按 60 秒分块，因此第一次巡检落在约第 4 分钟）；结算已命中、点返回之前再做一次巡检。巡检只做 OCR 检查，不是每 0.3 秒刷；发现 network/kicked 时中止当前战斗等待并通过结果状态/自动循环的解卡流程处理。
- OCR 让位：自动循环启动后写 `out\ui\ocr_pause.json`（owner pid），`state-monitor.ps1` 看到该文件且 owner 进程存活时只做像素状态检查、跳过自己的常驻 OCR；自动循环退出/进程消失后自动恢复。独立的 `battle-round` 不对 state-monitor 设置该文件。当前运行中的旧 UI/state-monitor 需要重启后才会支持这条让位逻辑。

## 解卡/解挡

- 独立入口：`unblock.ps1`（默认只读预览，`-Confirm` 才动；没有单独的 UI 按钮，自动循环在子流程失败时调用同一库）。输入房主+从机两个窗口。
- 顺序：
  1. 先 OCR 巡检。`network` → 按初始化流程复位两个窗口（确认模式下；内部 F5/最大化/全屏/固定窗口/等加载/连点战斗×5/确认主界面）；`kicked` → 返回 `kicked_stop`，让整个循环停止（确认模式也不做其它点击）。
  2. 都不是：检查被挡窗口（`state.code=dialog`，排除 network/kicked 和上局队友邀请 `teamInviteHost/teamInviteGuest`）。若底栏七宫格可见（`init.json` 的 7 个图标 NCC 达到 `loadedNavMinHits`），按初始化最后一步同样的底栏「战斗」位置连点一批 `clickBatchCount`（5）次关弹窗；底栏不可见则只对该窗口走完整初始化流程（单窗初始化，另一窗不动）。
  3. 处理后在限定时间（15 秒）重新检查；仍被任何窗口挡住 → `still_blocked`，不继续循环。
- 预览模式会显示健康结果、房主/从机是否被挡、底栏是否可见和计划动作，但不点击、不初始化。结果写 `out\ui\unblock_result.json`（`status`：`not_blocked` / `would_unblock` / `would_init_both` / `kicked_stop` / `resolved` / `network_reset` / `still_blocked` / `error`；actions 使用 `init_both`/`init_host`/`init_guest` 或 `battle5_*`，前后状态等；不再有 `f5_*`）。
- 自动循环集成：任何子流程失败时调用 `Invoke-V2Unblock`（Confirm）。`kicked_stop` → 抛错结束；`network_reset` → 两窗已由解卡按初始化流程复位，直接从建房重开（不再等 home）；`resolved` → 解卡动作已完成（底栏战斗×5 或单窗初始化），按当前页面从建房重开；`not_blocked` / `still_blocked` / 失败 → 停止并报告原始错误。连续解卡/恢复最多 2 次。
- 设计边界：上局队友邀请弹窗不当作普通阻挡（由上局确认流程处理）；自动循环对普通阻挡的恢复是「从建房重开」，不是重试失败的同一子步骤；独立确认模式处理 network 时负责两窗初始化，重开由调用方做。

## 步骤上报与 UI 步骤灯

- 步骤清单在 `config\steps.json`（当前 7 步：初始化房主、初始化从机、房主建房、复制邀请码、从机进房、开战/等待结算、上局队友确认；每项含 `id`/`name`/`role`）。以后加步骤只改这个配置，并让新模块调用 `Report-V2Step` 上报即可，不需要改 UI 代码；UI 启动时读取清单，改清单后重启 UI 生效。
- 上报接口在 `lib\core.ps1`：

```powershell
Report-V2Step -Role host -StepId create_room -Status running -Note '已到基地页'
Report-V2Step -Role guest -StepId join_room -Status failed -Note '原因...'
```

  `-Status` 取 `pending` / `running` / `done` / `failed`。结果原子写入 `out\ui\steps.json`（带互斥锁，顶层 `updatedAt` 与每步 `at` 均有毫秒；格式 `{updatedAt, steps:{id:{status,note,at,role}}}`）。状态按步骤保留最后一次上报，不做自动清空；要全新一轮可删掉 `out\ui\steps.json`。
- 已接上报的模块：`init`（分别上报 `init_host`/`init_guest`，含 F5/全屏/固定窗口/加载/战斗×5/健康检查的 running note；失败上报 failed）、`create-room.ps1`（`create_room`）、`copy-code.ps1`（`copy_code`）、`join-room.ps1`（`join_room`）、`battle-round.ps1`（`battle_round`，从机到齐/点开始/两窗变化/6 分钟等待/结算/返回的 running note，失败上报 failed）、`team-confirm.ps1`（`team_confirm`，房主/从机确认与等多人 running note，失败上报 failed）。自动循环从建房重开时会把 `team_confirm` 置为 pending，并把 `create_room`/`copy_code`/`join_room`/`battle_round` 置为 pending。各入口的只读预览模式不上报，避免预览改灯。
- UI 定时器每 500ms 只读 `out\ui\steps.json`，在按钮下方、日志上方渲染步骤灯：灰=未开始、黄=进行中、绿=完成、红=失败；每行有角色标签（房主/从机/双窗），鼠标悬停灯/名称/备注可看 note 和毫秒时间，备注也直接显示在右侧。当前 UI（主界面两行按钮 + 测试折叠区 + 循环上限/预估/进度 + 计数摘要 + 7 步步骤灯）截图：`out\ui-v2-new-buttons-screenshot.png`（默认收起）、`out\ui-v2-test-panel-screenshot.png`（展开测试区）；自动循环运行中的截图：`out\ui-v2-autoloop-running-screenshot.png`。

![按钮与步骤灯截图](docs/ui-v2-new-buttons-screenshot.png)

点「测试」展开后的折叠区（6 个辅助动作；默认收起）：

![测试折叠区截图](docs/ui-v2-test-panel-screenshot.png)

自动循环运行中的状态（开始/中断、勾选框、进度、测试折叠/主从切换测试按钮）：

![自动循环运行中截图](docs/ui-v2-autoloop-running-screenshot.png)

## 浏览器网页内容区/游戏画布归一化（2026-12-16）

用户反馈：部分浏览器有侧边栏、底部状态栏、标签栏等，会压缩网页内容区，原来按整个 740x1308 浏览器窗口截图/换算坐标会错位。现在的处理：

- `Get-V2WindowReal` 保留真实窗口几何；`Measure-V2WindowViewport` 通过 `FindRenderViewport` 找浏览器真正的网页内容区（Chromium 渲染子窗口 class 匹配，默认 `Chrome_RenderWidgetHostHWND|Intermediate D3D Window|RenderWidgetHost`；可在 `config\settings.json` 的 `window.viewportClassRegex` 覆盖）。标签栏/地址栏/侧边栏/下载栏/底部栏等浏览器 UI 不含在内容区内。
- 关键：游戏在网页全屏时铺满整个网页内容区（不是等比居中留黑边）。所以 `Get-V2FixedCanvasPlan` 按浏览器 UI 额外占用（外框 - 网页内容区）计算外框尺寸，`Set-V2WindowFixed` 迭代调整窗口，让网页内容区恢复 `canvas.aspect=0.6` 的目标宽高比（2K 下目标内容区 722x1203；侧边栏把内容区压成 495x1224 时，外框会从 740x1308 自动变为约 967x1288）。这样游戏画面保持等比、旧模板/坐标继续适用，用户通常不需要自己关侧边栏。窗口位置恢复最早的排法：房主贴左（默认 40,20），从机紧挨房主右侧（默认 796,20）；房主被浏览器 UI 撑宽时，从机会自动右移避免重叠（`out\geom\latest_host.json` 记录房主外框，`Get-V2HostRightEdge` 校验后使用）。窗口仍按屏幕可用空间缩放；浏览器占用太大导致缩放低于 0.35 时抛出明确原因（关闭/缩窄侧边栏、开发者工具、下载栏）。
- 初始化顺序：`Invoke-V2InitializeWindow` 先调用 `Exit-V2GameWebFullscreenIfNeeded`：如果窗口当前已经在游戏网页全屏，会先点「退出全屏」再执行 F5 → 最大化 → 查找/点击网页「全屏」。`Find-V2FullscreenEntry` 在检测到已全屏时现在返回退出按钮的实际屏幕坐标（由 OCR 框换算），不再返回 0,0。这样不会在全屏状态直接按 F5 导致页面加载异常/卡住。
- `Get-V2CanvasFitRect` / `New-V2GeometryFromViewport` 按 `config\init.json` 的 `canvas.aspect=0.6` 计算网页内容区里居中的游戏画布，并生成与旧配置一致的虚拟参考帧（740x1308、canvas 在 9,90 起）；窗口已被调到 0.6 比例时画布=内容区。
- `out\geom\capture_<hwnd>.json` 记录每个窗口的识别模式（`canvas`/`raw`）、初始化时目标虚拟尺寸和浏览器进程号；`Set-V2CaptureMode` 写入，`Sync-V2CaptureMode` 供健康检查/重新校准自动判断，hwnd 被新浏览器进程复用时自动失效为 raw。初始化流程开始仍用 raw 找/点网页「全屏」，固定窗口后切到 canvas。
- `Get-V2Window` 在 canvas 模式返回虚拟参考坐标；`Invoke-V2Grab` 只抓真实游戏画布并合成到虚拟参考帧（其余为黑边）；`Invoke-V2Click`、OCR、锚点、模板代码继续用原参考坐标，所以浏览器 UI 不再参与识别也不影响点击换算。`Test-V2WindowSizeOk` 在 canvas 模式按记录的目标虚拟尺寸判断窗口是否被改动。
- 识别不到 Chromium 渲染子窗口时退回旧整窗坐标并写 WARN，不影响旧环境；仅支持 Edge/Chrome。只支持 100% 系统缩放。
- 自测 `tests\selftest-robustness.ps1`（29 项）覆盖标准/压缩/宽屏内容区适配、用户现场（495x1224 内容区+245x85 浏览器 UI）的窗口自适应计划与房主/从机原始位置/避让、小屏缩放、浏览器 UI 过大时明确失败、虚拟坐标→点击映射、画布截图归一化合成、模式文件目标尺寸、无锁读取/原子保存/删除重试/残留进程匹配、初始化「先退出网页全屏再 F5」的源码顺序与退出按钮坐标；真实浏览器窗口（含侧边栏/底部栏）仍需实机验证。

## 图片无锁与多实例清理（2026-12-16）

- `Get-V2BitmapFromFile` / `Read-V2FileBytesShared` 把图片读入内存副本并立即关闭文件句柄；模板和状态模板不再用 `Bitmap::FromFile` 长期占住 PNG。模板缓存按（文件 mtime+size）签名自动刷新，模板维护保存新图后其他后台进程无需重启即可读到。
- `Save-V2Bitmap` / `Write-V2BytesAtomic` 使用唯一临时文件 + 原子替换 + 多次重试；OCR 裁图（`Get-V2TopOcr`、`Get-V2OcrBoxesFromRegion`、`Get-V2RoomOcrRegion`）用唯一临时文件名，OCR 完成后立即删除，多个进程并发不会争用同一张临时图。
- UI 单实例：`ui.ps1` 用基于本目录路径的互斥量（`Enter-V2UiSingleInstance`），重复打开会提示已有一个界面在运行并退出。启动时 `Stop-V2LeftoverProcesses` 清理本目录残留的 state-monitor/worker/ocr_daemon.py 进程（按命令行里的目录路径精确匹配，不清理当前进程和不相关目录）；UI 关闭或重启状态监视器改用 `Stop-UiProcessTree` 整树终止，避免留下 python OCR 子进程。
- 启动清理仍清空 `out\ui`、`out\logs`、`out\ocr`、`last_*`；不清理 `out\geom`（识别模式）和 `config\template-backups`（模板备份）。旧版遗留的孤儿进程会在新版 UI 启动时被清掉，释放对图片的占用。

## 模板自助维护（2026-12-16）

- 主界面提示行右侧「模板维护」打开模板窗口；只读截取当前窗口画面，不点击游戏。
- `Get-V2TemplateCatalog` 扫描 `init/state/room/copycode/joinroom/battle/team` 配置里的全部模板引用（合并同一 PNG 的多处引用），中文名称/适用画面来自 `config\template-labels.json`。`Get-V2TemplateDiagnostic` 在当前截图按每处引用的位置/阈值跑 `V2Pix::FindBest` 并给出得分。
- 用户在列表选中模板 →「重新截取所选模板」→ 在右侧图中框选新图标 → 确认保存。`Save-V2TemplateReplacement` 写入新 PNG（无锁原子写），并更新所有引用它的 `cx/cy`；有 `fx/fy` 比例锚点的引用（如 `copycode.json` 的复制图标）按参考画布同步重算。保存前会备份旧 PNG、旧配置文件和旧中心/fx/fy 到 `config\template-backups\<时间>\manifest.json`；「恢复该模板上次备份」按 manifest 恢复 PNG 与该模板的坐标，不整体覆盖其他模板的修改。
- 框选截图按当前窗口/画布缩放换算回参考尺寸保存（标准 740x1308 缩放下 1:1）；保存后的 PNG 会被后台流程按新签名自动加载。
- 手动保存的模板中心/锚点直接写入 `config`，每次优先使用；运行时所有配置读取函数（`Get-V2Settings`/`Get-V2InitConfig`/`Get-V2StateConfig`/`Get-V2RoomConfig`/`Get-V2JoinConfig`/`Get-V2TeamConfig`/`Get-V2CopyCodeConfig`/`Get-V2BattleConfig`）按文件修改时间+大小自动重读，所以模板维护保存或手改 `config\*.json` 后，已有的状态监视器/自动循环进程也会用新值，不需要重启界面。只有配置里缺对应锚点时才会用 `out\anchors_cache.json` 的自动 OCR 缓存或重新 OCR 发现（自动缓存不会覆盖配置里已有的手动值）。
- 自测 `tests\selftest-templates.ps1`（18 项）：目录扫描、合成截图匹配诊断、单引用/多引用保存、fx/fy 更新、PNG/配置恢复、同一进程内手改 init.json/state.json 后自动重读（使用临时 config 副本，不碰真实配置）。UI 窗口的拖框交互和真实游戏截图仍需实机验证。

## AI 只读诊断（2026-12-16）

- `config\ai.json` 默认 `mode=local`（优先本机 AI 命令行，不联网）：`localFile` 可执行文件、`localArgs` 参数模板、`localTimeoutSec`（默认 180 秒）。参数占位符：`{prompt}`=短提示（让 AI 读取当前目录 prompt.md）、`{promptFile}`=prompt.md 绝对路径、`{sceneDir}`=现场目录。也支持环境变量 `V2_AI_PROMPT_FILE` / `V2_AI_SCENE_DIR`。命令工作目录 = 诊断现场目录。`.cmd/.bat` 用 cmd.exe 包装，`.ps1` 用 powershell.exe 执行；`dsh.cmd` 会自动补 `DSH_DESKTOP_NODE_EXECUTABLE`。
- 界面「检测本机工具」检测：本机安装的 DeepSeek Harness（`%LOCALAPPDATA%\Programs\DeepSeek Harness\resources\runtime\cli\bin\dsh.cmd`，参数预设 `--profile headless "{prompt}"`）、PATH 里的 `dsh`、`codex`（预设 `exec --skip-git-repo-check --sandbox read-only "{prompt}"`）、`claude`（预设 `-p "{prompt}"`）；都可手动修改。本地命令只读诊断；超时用 taskkill /T /F 终止整棵进程树；输出移除 ANSI 颜色并截断到 2 万字。
- 可选 `mode=api`：`baseUrl`（默认 DeepSeek）、`model`、API Key（`apiKeyEncrypted`，Windows 当前用户 DPAPI 加密；保存时由 `Save-V2AiConfig` 写入，配置文件不存明文）、`timeoutSec`、`maxTokens`、`sendScreenshots`（默认关闭；视觉模型才开）、`autoDiagnoseOnFailure`（默认关闭）、`keepScenes` 等。支持任意 OpenAI 兼容 `/chat/completions`；本地 Ollama 无需 Key。
- `New-V2AiScene` 打包只读现场到 `out\ai\scene_<时间>\`：`host.png`/`guest.png`（如窗口可抓）、`scene.json`（两窗页面状态/OCR 文本/模板诊断结果/健康检查/步骤/计数器/进度/最近日志）和 `prompt.md`（可直接发给任意 AI 的提示词 + 硬规则说明）。旧现场按 `keepScenes` 清理。
- `Invoke-V2AiLocal` 用 .NET Process 启动本机 AI 命令（工作目录=现场；异步读 stdout/stderr；超时杀进程树）；`Invoke-V2AiChat` 用 `Invoke-RestMethod` 发送 Chat Completions 请求（带 Bearer Key、超时、429/5xx 重试一次）；`Invoke-V2AiDiagnose` 按 `mode` 生成排查建议并写 `out\ai\last_diagnosis.json` + 日志；`-NoApi` 只导出诊断包；`Test-V2AiConnection` 按来源做小请求/短命令测试。
- 主界面「AI 诊断」窗口可选择本地 AI 命令行（推荐）或 HTTP 接口；本地面板有预设下拉和「检测本机工具」，默认若已安装 DeepSeek Harness 会自动预填 `dsh.cmd --profile headless "{prompt}"`；保存后测试连接/导出诊断包/导出并调用 AI 诊断。HTTP 面板可填接口/模型/Key（Key 密码框，只写加密值；可清除）。没有 Key 且本地命令未配置时不会发起任何调用。
- 自动循环最终失败时，如果 `autoDiagnoseOnFailure=true`：已配置本地命令或 HTTP 接口则调用 AI 并把建议追加到自动循环日志；未配置则只导出诊断包（不联网）。AI 只给建议，不点击游戏、不改配置、不改变原有解卡/停止逻辑，也不绕过硬规则。
- 命令行 `ai-diagnose.ps1 -HostHwnd ... -GuestHwnd ...`（`-NoApi` 只导出、`-TestConnection` 测试连接）。
- 自测 `tests\selftest-ai.ps1`（27 项）：DPAPI 加密读回/文件无明文、接口地址拼接、只导出、未配置不联网、本地 mock OpenAI 接口（请求路径/Authorization/model/响应解析/完整诊断流程/测试连接）、本地命令模式（假 .ps1 工具验证短提示/prompt.md 路径/工作目录=现场/输出解析/配置不可用时的错误），全部离线。真实 Codex/DSH/Claude 命令和带窗口截图的视觉请求未在真机验证。

## 首次启动注意事项弹窗（2026-12-16）

- `ui.ps1` 在打开主界面前调用 `Show-UiStartupNotice`（`ui\UiStartupNotice.ps1`）；每次启动都会弹出，除非 `config\ui-prefs.json` 的 `hideStartupNotice=true`。窗口正文来自 `config\first-run-notice.txt`（UTF-8 纯文本，可直接改）；右侧显示用户提供的正确浏览器示例图 `docs\browser-example.png`，下方有「我已了解，开始使用」按钮和「以后启动不再弹出」复选框；勾选后任何方式关闭窗口都会原子写入 `config\ui-prefs.json`（删除该文件或改 false 可恢复弹出）。
- 弹窗顶部实时检测并着色显示：当前屏幕分辨率（默认要求 2560×1440 或 2560×1600，安装 1920x1080 插件后也支持 1920×1080）和 Windows 缩放（要求 100%，`Test-V2DpiGate`）；网页缩放无法自动检测，正文里写明 Ctrl+0 / 浏览器菜单 → 缩放 → 100% 的操作方法。
- 正文包含：分辨率 2560×1440、Windows 100%、网页缩放 100%、浏览器不能有底部/顶部额外工具栏/侧边栏/书签栏/下载栏/开发者工具/扩展弹窗（只保留正常标签栏和地址栏）、只支持 Edge/Chrome、游戏网页全屏、不要勾选「支付宝 PC 端适配」、首次新账号要手动做的 6 件事、运行中不要手动操作、掉线初始化两窗、异地登录立刻停、只模拟点击风险自负、启动清理与不要删 config、模板维护/AI 诊断入口。
- 自测 `tests\selftest-startup-notice.ps1`（10 项）：正文关键词完整、示例图可无锁读取且尺寸 732x1288、默认支持分辨率含 2560×1440 并保留插件占位符、偏好保存/读取/改 false/删除恢复、`ui.ps1` 调用顺序、UI 自测环境变量跳过不阻塞；离屏冒烟确认弹窗可打开、勾选关闭后正确写入偏好。

## 1920x1080 分辨率支持插件（实验性，2026-12-16）

- 新增可选插件目录 `plugins\1920x1080\`（`plugin.json` 声明 `supportedResolutions:["1920x1080"]`，`README.txt` 说明启用/停用/验证范围）。存在插件目录时 `Get-V2ResolutionPlugins` 会扫描到它，`Get-V2SupportedScreenResolutions` 返回默认支持列表（2560x1440、2560x1600）+ 1920x1080；删除插件目录即恢复默认列表。核心代码不写死分辨率插件，只读取 `plugins\*\plugin.json`。
- `ui\UiStartupNotice.ps1` 的屏幕检测改为按支持列表判断并显示（`Format-V2ResolutionList` 把 `x` 显示为 `×`）；`config\first-run-notice.txt` 第 1 条改为 `{SUPPORTED_RESOLUTIONS}` 占位符并动态替换；加载插件时正文追加「已启用插件：1920x1080 分辨率支持」。
- 1920x1080（工作区 1920x1032/1040）下不需要新模板：`Get-V2LayoutModel` 的既有等比缩小 + `Get-V2FixedCanvasPlan`/`Set-V2WindowFixed` 会自动把目标外框调到约 561x992，游戏画布约 544x907（缩放约 0.75），左右窗口仍按房主左/从机右排列。游戏本身仍要求 Windows 缩放 100%、网页缩放 Ctrl+0 100%、无侧边栏等浏览器 UI、Edge/Chrome。
- 离线验证：1920x1032 布局与窗口计划（含带侧边栏的浏览器 UI 预算）、缩放约 0.75 倍的 `tests\refs` 截图：房间/上局邀请页面状态、房间「开始游戏」模板 NCC≈0.983、邀请码 OCR 读到房间码、上局确认按钮模板（从机）和 OCR 兜底（房主/从机）均可识别；真实 1920x1080 游戏窗口的完整自动循环尚未实机验证，先作为实验性支持。
- 自测 `tests\selftest-1080p-plugin.ps1`（11 项）：无插件默认、插件发现/启停、支持列表、显示格式、注意事项占位符动态替换、1080p 布局/窗口计划、缩放截图模板识别；`tests\selftest-startup-notice.ps1` 更新为检查占位符和默认 2560x1440（现 10 项）。

## 主界面窗口可缩放（2026-12-16）

- `ui\App.ps1` 主窗体改为 `FormBorderStyle=Sizable`、`MaximizeBox=$true`、`AutoScaleMode=None`、`MinimumSize=720x760`；加载后调用 `Add-UiResponsiveScaling -DesignWidth 936 -DesignHeight 960 -MinScale 0.75`，新增 `ui\UiScale.ps1`，`ui.ps1` 在加载 `App.ps1` 前先加载它。
- `ui\UiScale.ps1` 递归记录 Form/Panel/GroupBox 内控件的原始位置、大小和字体（不进入 NumericUpDown/ComboBox 的内部控件）；窗口 Resize 后用 60ms 定时器去抖，按 `min(ClientWidth/936, ClientHeight/960)` 等比缩放每个控件的 Bounds 和字体，保持比例，多出来的空间用于水平/垂直居中；恢复到 936x960 时回到原始设计布局。最小缩放 0.75，避免缩到无法阅读。
- 实际使用：拖动主窗口边缘缩放，或双击标题栏最大化/还原；主界面日志新增提示。独立弹窗（模板维护/AI 诊断/计数器）仍保持自己的布局。
- 自测 `tests\selftest-ui-scale.ps1`（8 项）：主窗体可缩放/最大化接入、UiScale 加载、80% 缩放时面板/嵌套控件/字体比例、窗口比例变化时水平居中且不越界、恢复 936x960 回到原始布局；`tests\ui-selftest` 52 项通过（936x960 初始布局不变）。

## 锚点配置档案与自动切换（v2.2 beta）

- 新增 `config\anchor-profiles\`：`default-2k`（默认 2K；2560x1440 / 16:10 2K 2560x1600 实测可用）和 `1920x1080`（用户在 1920x1080、约 0.758 缩放下手动重截的模板/锚点）。每个档案含 `profile.json`、7 个模板相关配置（`init/state/room/copycode/joinroom/battle/team`）和完整 `templates\`。
- 自动选择：`ui.ps1` 启动时调用 `Sync-V2AnchorProfile`，根据屏幕工作区算目标布局缩放，选 `layoutScale` 最接近的档案（`lib\anchor-profiles.ps1`）。切换前先把当前 `config` 的模板/锚点快照回当前 `active` 档案，再应用目标档案；`selection.json` 记录自动/手动选择，`active.json` 记录上次应用的档案。主界面日志会打印当前档案。
- 手动切换：`锚点切换.bat` / `switch-anchors.ps1`（支持 `-Profile auto|default-2k|1920x1080`）；运行时如果界面/后台进程还在会拒绝切换。默认保持「自动」，一般不需要点 bat。
- 详情和逐页校准步骤见 [锚点校准教程.md](锚点校准教程.md)。模板维护保存后仍写当前 `config`；下次启动/手动切换时快照回当前 active 档案，所以不会丢手动重截的模板。
- 修复：`swap-test.ps1` 之前漏了 `. lib\counter.ps1`，导致「测试」里的主从切换测试在真实路径上报 `Switch-V2CounterRoles` 找不到；现已补上并加入自测。自动循环的主从切换路径原本就加载了 counter。
- 自测 `tests\selftest-anchor-profiles.ps1`（16 项）：档案完整性、2K/16:10 2K/1080p 自动选择、手动强制、切换快照、改回 1080p 恢复手动锚点、不碰 settings、入口检查。

## 已跑过的自测

全部在 Windows PowerShell 5.1 + 100% DPI 下运行：

- 2026-12-16 v2.2（beta）回归：`tests\selftest-*.ps1` 共 25 个脚本全部退出 0（新增 `selftest-robustness` 29 项、`selftest-templates` 18 项、`selftest-ai` 27 项、`selftest-startup-notice` 10 项、`selftest-1080p-plugin` 11 项、`selftest-ui-scale` 8 项、`selftest-anchor-profiles` 16 项；`selftest-autoloop` 51 项；其余既有测试通过，部分旧测试因当前包缺少 `testbed\` 参考截图而跳过若干项，计数与下面历史记录不同），另 `tests\ui-selftest\run.ps1` 52 项通过；`selftest-state/health/battle/team/joinroom/copycode -WithOcr` 复跑通过（同样受缺少 testbed 参考图影响，项目数少于历史全量）。`selftest-battle`/`selftest-joinroom` 的默认 2K 参考图断言改为在临时 config 里加载 `default-2k` 档案，避免活动档案是 1080p 手动模板时误报。
- 2026-12-15 最新全量回归（加单次战斗最长时间/超时重建、启动清理、新摘要、UI 936x960 窄窗口、battleAt 修复后）：18 个 `tests\selftest-*.ps1` 全部退出 0（autoloop 50、battle 31、copycode 20（默认参数；另有 `-WithOcr -WithClipboard` 历史 25 项）、copyjoin 10、init-state 3、joinroom 82、pixel 34、room 5、state 51、steps 17、ui-model 16、ui-worker 22、team 29、teambattle 10、counter 22、health 14、unblock 26、ui-settings 10）；另 `tests\ui-selftest\run.ps1` 52 项通过。
- 重点复跑同样通过：`selftest-autoloop` 50、`selftest-battle` 31（WithOcr）、`selftest-ui-worker` 22、`selftest-counter` 22、`selftest-unblock` 26、`selftest-ui-settings` 10、`ui-selftest` 52；`swap-test.ps1` 只读预览 `would_swap`，`unblock.ps1` 当前窗口只读预览 `not_blocked`（见下）。
- 用户侧实机运行证据（**旧 UI / 旧「自动继续」**，不是本轮新「开始/中断/允许主从切换/上限/测试按钮」代码）：`out\ui\worker_autoloop_20261215_134720_798.log` 记录真实跑完 2 局（13:47–14:04）：真实点开始→6 分钟等待→每约 210 秒健康巡检→OCR 命中结算→两窗点返回→上局确认→下一轮；第 3 轮因两号票都为 0 以 `stop_no_tickets` 停止。`out\ui\counter.json` 随后为 `gamesStarted=2`、房主票/从机票 0、`lastDecision=stop_no_tickets`。该证据支持旧战斗/上局确认/旧自动继续链路已实机工作，但不覆盖本轮新增控件和启动逻辑。**该日志位于 `out\ui`，按本轮启动清理规则，下一次打开 UI 会被删除，仅作历史记录引用。**
- `tests\selftest-pixel.ps1`：34 项通过（初始化的像素/布局/锚点）。
- `tests\selftest-state.ps1 -WithOcr`：51 项通过。25 张截图覆盖主界面、基地、历练大厅、房间、战斗、结算、两种队友邀请、输入邀请码、浏览器输入框、协议、巡逻、聊天；房间人数 4 例；合成 OCR 文本 13 例 + 硬停判定。
- `tests\selftest-room.ps1`：5 项通过（三个锚点换算；大厅 3 个图标模板全命中；挑战相对定位误差 ≤3px）。
- `tests\selftest-copycode.ps1 -WithOcr -WithClipboard`：25 项通过（Chrome/Edge 房间图标模板命中且中心≈(676,794)；非房间页不命中；邀请码 OCR 读到 9CT7BEFM / 9BEVF8M9 / 9BG7QV3F；8 位码规范化；STA 与只读剪贴板接口）。
- `tests\selftest-copyjoin.ps1`：10 项通过（临时目录放真实 `copy-join.ps1`/`core.ps1` + dummy `copy-code.ps1`/`join-room.ps1`；验证无 `-Confirm` 不执行、成功先 copy 后 join 且共用 LogPath、copy 失败不启动 join、join 失败返回非 0；不碰游戏/剪贴板）。
- `tests\selftest-joinroom.ps1 -WithOcr`：82 项通过（9 张参考截图上模板正/反例；新增 Edge 白框/蓝按钮模板在用户给的 Edge 输入框截图上命中，且不误命中旧 Chrome 提示图/游戏内邀请码提示窗；基地/主界面底栏命中、大厅/房间/战斗/结算不命中；回主界面 page-code 判定；6 个点击锚点换算；含 `return_home` 的 6 种步骤计划；OCR 兜底识别「请输入/确定」并定位「确定」≈(544,787)）。
- `tests\selftest-init-state.ps1`：3 项通过（按窗口独立写 `init_<hwnd>.json`，字段/目标尺寸正确，另一个窗口无文件）。
- `tests\selftest-ui-model.ps1`：16 项通过（窗口灯规则 8 项；步骤灯模型：running 黄 / done 绿 / failed 红 / 未上报灰，角色标签、悬停 note+毫秒时间等 7 项；绑定文件读写）。
- `tests\selftest-ui-worker.ps1`：22 项通过（用 dummy 脚本验证后台参数拼装：双窗/单窗/重新校准/建房/一条龙/检测是否开始/上局确认/上局确认→检测是否开始/自动循环（带 `-Limit 5`）/主从切换测试；缺失从机拒绝；日志尾读；监视器启动；真实子进程验证 `Stop-UiProcessTree` 整树终止）。
- `tests\selftest-autoloop.ps1`：50 项通过（设置默认值/持久化：单次战斗最长时间默认 20、保存 25 后读回；测试折叠默认收起；允许/不允许主从切换的上限差异；新口径“主6+从4=10”与手动上限；当前进度；上下文写入/停止；swap_disabled / limit_reached（含手动 0）/ resources 停止门；开始点判定；换主从时绑定与计数器票/体力同时交换；换角色后调用初始化流程而非裸 F5；新增 settle_timeout 识别→用一个 mock 验证传入房主+从机两个 hwnd 调初始化；过期/battle 子流程以外/普通 failed 不误触发）。
- `tests\selftest-steps.ps1`：17 项通过（`config\steps.json` 结构/顺序；`Report-V2Step` 写入、更新覆盖、不同步骤并存、失败/pending 上报、顶层与每步毫秒时间；测试使用临时 out 目录，不碰真实 `out\ui\steps.json`）。
- `tests\selftest-battle.ps1`：27 项通过（不带 OCR）/ 31 项通过（`-WithOcr`）：配置时序与阈值；默认 20 分钟、设置 25 分钟→`settleMaxWaitMs=1500000`；`settle_timeout`/`network`/`kicked`/普通 `failed` 状态判定；当前 Chrome 房主图命中「开始游戏」模板且中心≈(364,1170)，从机房间/主界面不误命中；`V2Pix.MeanAbsDiff` 同图/大变化/尺寸不同分支；模拟 OCR 框解析「奖励总览/伤害统计/问题上报」与返回坐标；结算页状态和返回模板中心≈(362,1148)；`battle_round` 步骤配置；OCR 兜底旧 Edge 房主图「开始游戏」和两张整窗结算图的三关键词（至少 2 个）；新增 resume 后 settle OCR 抛错的失败路径自测：经 mock 让 battleAt 已赋值再失败，验证不二次抛错、原始 reason 保留、状态为 failed、battleAt 写入时间字符串。使用临时 out，不抓屏、不点击游戏。
- 2026-12-15 对全部脚本做了 AST 属性审计：生产脚本 47 个局部 `[pscustomobject]` 初始化、603 处成员属性赋值、36 处 catch 成员赋值（全库含测试 68 / 677）也一并检查；修复后未发现其它向不存在的属性赋值（此前只有 `battle` 的 `result.battleAt`；测试里的 `[ordered]` 字典/动态键不计入该问题）。
- `tests\selftest-team.ps1 -WithOcr`：29 项通过（上局邀请弹窗参考图/用户截图识别、确认按钮模板与 OCR 坐标兜底、取消/过远框不点、恢复提示等）；不点击游戏。
- `tests\selftest-teambattle.ps1`：10 项通过（dummy 子入口验证无 Confirm 不执行、成功先 team 后 battle、共用日志、任一步失败即停）。
- `tests\selftest-counter.ps1`：22 项通过（未初始化/手动数值/只改一个字段；新容量公式 12/80/8/70 → 房主8、从机7、主+从15；体力不足、两号没票、换主从判断；成功开打计数与扣减、永不为负、Shortfall；交换主从和 ResetGames；持久化与非法输入拒绝）；使用临时 out。
- `tests\selftest-health.ps1`：10 项通过（不带 OCR）/ 14 项通过（`-WithOcr`）：只判 network/kicked、其它弹窗不误判、kicked 优先；OCR 让位标记与进程失效自动恢复；巡逻/上局邀请参考 bitmap 真实 OCR 冒烟；新增用户两张真实截图 `tests\refs\restart_kicked_user.png` / `restart_network_user.png`，OCR 分别判为 kicked / network。
- `tests\selftest-unblock.ps1`：26 项通过（阻挡判定、健康优先、动作计划改为 `init_both/init_host/init_guest`、mock 验证 network 调两窗初始化、单窗被挡只初始化该窗、真实参考图底栏可见性；静态扫描源码中只有 `lib\init-module.ps1` 还保留原始 F5 按键，无旧 F5 helper/动作名）。不碰真实窗口。
- 入口冒烟：`health.ps1 -BitmapPath testbed\out\_last_patrol.png` 只读跑通（退出码 0，`out\ui\health_result.json` 中 mode=bitmap、health=ok）；`unblock.ps1 -HostHwnd 131138 -GuestHwnd 197348`（未加 `-Confirm`）只读预览当前窗口：health=ok，房主/从机都未被挡，actions 为空，未点击、未初始化；结果写 `out\ui\unblock_result.json`（新字段 initBothDone/initHostDone/initGuestDone）。更早的一次 `unblock.ps1 -HostHwnd 197348 -GuestHwnd 131138` 预览曾看到房主被 `chat` 挡、计划 `battle5_host`。`swap-test.ps1 -HostHwnd 197348 -GuestHwnd 131138`（未加 `-Confirm`）只读预览返回 `would_swap`、显示新房主/新从机 hwnd、没有点击/初始化；结果在 `out\ui\swap_test_result.json`。
- `tests\ui-selftest\run.ps1`：52 项通过（临时隔离副本、离屏 UI + dummy auto-loop，不碰游戏）：主窗口 936x960、卡片各 444、测试/步骤/日志 panel 904、右边界 920；所有主按钮/测试区按钮都在边界内且文字不截断；主界面只有两行，红框 6 个动作全部在测试折叠区且默认收起；单次战斗最长时间默认 20 分钟、改成 25 后落盘、自动循环中禁用；计数器摘要为指定的两行（主剩余票/体力/主可打；从剩余票/体力/从可打+合计可打），计数后同步；展开/收起与设置写入；7 步步骤灯；上限默认 10→未勾选 6→恢复 10；预估值显示；手动改成 5 时输入/进度用 5、预估仍 10；开始后 worker 参数带 Limit=5、进度 `当前 0 / 上限 5`，模拟进战斗后变 `当前 1 / 上限 5`；中断终止 root+child、日志/上下文 interrupted、按钮恢复；主从切换测试按钮启动 swaptest worker 并传 Host/Guest/Confirm；外部 `bindings.json` 同步重绑；计数器面板读值/改值/保存/预览（3 和 5 局）。截图 `out\ui-v2-new-buttons-screenshot.png`、`out\ui-v2-test-panel-screenshot.png`、`out\ui-v2-autoloop-running-screenshot.png`、`out\ui-v2-counter-dialog-screenshot.png`，记录 `out\ui-v2-new-buttons-test.json`。
- `tests\selftest-ui-settings.ps1`（新增）：10 项通过，用临时 out 验证启动清理：保留 battleMaxMinutes=33、清掉绑定/计数器/初始化/步骤/结果/进度/worker+monitor 日志/OCR 目录/last_* 诊断图、`out\ui` 只留设置文件且只写 battleMaxMinutes/updatedAt、config 与 out 根目录证据不删、无设置时默认写入 20；还检查 `ui.ps1` 调用清理点、测试跳过开关。
- 只读实测：`battle-round.ps1 -HostHwnd 264948 -GuestHwnd 2165726` 预览当前房间返回 `would_start`（从机已到齐、开始按钮模板命中、没有点击），结果写 `out\ui\battle_result.json`。
- 只读实测：
  - `init.ps1 -SingleRole host -CheckOnly -NoOcr` 预览只处理房主，正常输出；
  - `create-room.ps1 -HostHwnd 2165726` 预览识别主界面并给出建房计划，无点击；
  - `copy-code.ps1 -HostHwnd 264948` 预览在当时不是房间页的窗口上明确提示跳过、不点击，并写出 `out\ui\copycode_result.json`；
  - `join-room.ps1 -GuestHwnd 264948` 预览时窗口已在房间：不点击，直接返回 `already_in_room` 并读到房间码 9BZP3JHH，结果写 `out\ui\joinroom_result.json`；
  - `join-room.ps1 -GuestHwnd 2165726` 预览时窗口停在“输入邀请码”提示窗：不点击、不发 Ctrl+V，返回 `would_join`，计划为 input→paste→browserOk→gameConfirm；
  - 在临时 WinForms 窗口铺基地/大厅参考截图并调用 `Invoke-V2JoinRoom -Preview`：基地返回 `would_join`，计划以 `return_home` 开头；大厅返回 `not_ready`；未点击游戏；
  - `state-monitor.ps1` 在实机窗口 2165726/264948 上只读运行，两个 `state_<hwnd>.json` 正常写出（主界面/基地），UI 定时器显示到对应页面；
  - `ui.ps1` 能打开 WinForms 窗口，脚本控制关闭（WM_CLOSE）后进程退出、监视器被清理；UI 截图见 `out\ui-screenshot.png`；带步骤灯和新版「复制邀请码→从机进房」按钮的截图见 `out\ui-steps-screenshot.png`（当时真实 steps 里 init_host/init_guest/create_room 为 done，join_room 为旧 failed）。
  - 新按钮在**临时 UI 副本**里用 Win32 实际点击过（`copy-join.ps1` 换成 dummy，不碰游戏）：按钮存在、初始可用、点击后 worker 参数 Host=264948/Guest=2165726/Confirm=true/LogPath 正确、运行中按钮禁用、worker 结束后恢复；记录在 `out\ui-copyjoin-click-test.json`。
  - 本轮的新版 UI 在**临时隔离副本**里用离屏 UI + dummy auto-loop / dummy swap-test 实际点过「测试」展开/收起、「开始」「中断」「主从切换测试」、手动上限、单次战斗最长时间 20→25、开始/停止、整棵进程树中断，并验证计数器设置面板读值/改值/保存、外部 `bindings.json` 重绑同步；加上窄窗口布局/按钮不裁切和两行摘要检查，全部 52 项通过，见 `tests\ui-selftest\run.ps1`，记录 `out\ui-v2-new-buttons-test.json`，截图 `out\ui-v2-new-buttons-screenshot.png`、`out\ui-v2-test-panel-screenshot.png`、`out\ui-v2-autoloop-running-screenshot.png` 和 `out\ui-v2-counter-dialog-screenshot.png`。
  - 双击入口 `启动.bat` 也实测能拉起同一个 UI 窗口并正常关闭（脚本 `out\ui-bat-test.txt`）。

## 未实测

- v2.2（beta）实机反馈（用户，2026-12-16）：1920×1080 下程序能运行/能跑通循环，但发布包默认模板在约 0.758 缩放下会变糊、锚点失效；用户手动在 1920×1080 用模板维护重截后跑通，因此新增 default-2k / 1920x1080 锚点档案自动切换。默认锚点有朋友在 16:10 2K（2560×1600）实测可用。实际主从切换功能用户实测能跑；「测试」里的主从切换测试按钮因 `swap-test.ps1` 漏加载 counter 报 `Switch-V2CounterRoles` 找不到，v2.2 beta 已修复并加静态自测，用户尚未复测该按钮。仍有未复现的偶发 bug；beta 尚无大量测试。
- 除用户侧实际跑过的 `join-room -Confirm`（见下）以及实机留下的 `init_host`/`init_guest`/`create_room` done 上报外，初始化、建房等 `-Confirm` 全流程没有由本版本在真实游戏窗口上从头到尾执行（遵守“不碰用户桌面窗口除非用户自己 -Confirm”）。
- 本版本没有在真实游戏窗口上自行点真实 UI 按钮；只在临时 UI 副本里用 dummy worker 做过按钮、计数面板和重绑自测。实机用户操作留下了 `worker_recalibrate_*.log`、`worker_room_*.log`、`worker_init_*.log` 以及 `out\ui\steps.json` 的 init_host/init_guest/create_room done；步骤灯完整 红→黄→绿 链、窗口被移动后黄灯、重新校准后回绿，仍未有本版本实机证据（规则、上报写入与参数拼装有单测）。
- `-Pick` 鼠标点选窗口交互未实测。
- 开战/等待结算/返回的**真实 `-Confirm` 整链**：本轮新代码没有在游戏窗口上重新执行；但用户侧旧「自动继续」在 13:47–14:04 已真实跑完 2 局（证据 `out\ui\worker_autoloop_20261215_134720_798.log`），覆盖真实点开始、房主/从机画面差、6 分钟等待、真实巡检、OCR 结算、两窗返回和上局确认。仍未实测的是本轮 `battle-round -Resume` 在真实战斗/结算页直接接续，以及自动循环的换主从（绑定+计数器）→初始化两窗→重建链。
- 上局队友确认的**真实 `team-confirm -Confirm`**：用户侧旧「自动继续」的两局实机日志显示真实执行并成功（13:47–14:04，证据同上）；本轮新「开始/中断」代码本身没有重新在游戏窗口上执行确认。
- 「自动循环」的**真实「开始」/中断**未执行过：没有在游戏窗口上真实跑本轮「开始」的「主页/基地→建房」「房间→复制/进房或已双人→检测」「战斗/结算→接续」，也没有真实跑上一次循环上限（自动/手动）、允许/不允许主从切换的真实分支、真实中断正在点击/等待中的 worker，以及 20 分钟超时→初始化→重建链。用户侧旧「自动继续」的真实两局只覆盖旧的结算后循环。已验证的是开始点判定/上限/停止门/设置持久化的 50 项单测、`auto-loop` 参数与 UI 按钮/中断树终止/进度显示/勾选切换/测试折叠/上限输入/窄窗口的离屏 UI 自测；UI 自测用的是 dummy auto-loop，不是实际自动循环。
- **主从切换测试按钮**：用户侧在 14:24 实机点过一次 `-Confirm`；当时旧代码只换绑定、裸发 F5 后等待 120 秒，最终超时并暴露了 `$home` 局部变量与 PowerShell 只读 `$HOME` 冲突的报错。随后确认：F5 会重新加载整个游戏中心页面并触发初始化，不能只发 F5+等 home；现已改为交换绑定**和计数器票/体力**，并调用初始化流程（F5/全屏/固定窗口/加载/主界面就绪）。**修复后的真实 `-Confirm` 尚未重测**；已验证入口预览、切换 helper（绑定+计数器）和初始化 helper 的单元测试、UI 按钮/参数。
- 「解卡/解挡」的**真实 `-Confirm`** 未执行过：没有在实机被挡页面上真正点底栏战斗×5或走初始化，也没有验证“处理后仍被挡”的真实场景；只有纯逻辑、参考图底栏可见性、mock 初始化调用和预览模式逻辑测试。
- 自动循环期间让 UI `state-monitor` 跳过 OCR、以及「开始/中断/允许主从切换/循环进度/测试折叠/主从切换测试」这些新控件，都需要关闭重开 UI 后才会加载；旧的、本轮之前启动的 UI 进程既不显示这些控件，也不会识别 `ocr_pause.json`。注意：worker 脚本（`auto-loop.ps1`/`swap-test.ps1`）是每次点按钮时新进程加载，换主从改为初始化流程、`$HOME` 变量冲突修复会在下一次点击就生效，不必重开 UI；UI 自身的控件和提示文案（如测试按钮 tooltip）被加载进进程，需要重开才更新。
- 复制邀请码的 `-Confirm` 真实点击、清空剪贴板、读取剪贴板、失败重试/报错路径未在实机跑过（只验证了图标/OCR/规范化/只读剪贴板接口和预览跳过路径）。
- 从机进房 `-Confirm` 曾在实机跑到「点击输入框」后失败：用户日志显示浏览器输入框已经弹出，但当时只认旧 Chrome 的蓝按钮模板，重试守卫又要求游戏内提示窗仍在，于是误报。现已按用户给的 Edge 实机截图增加 `browserPrompt`/`browserOkEdge` 模板，并把输入框断言改成三模板或 OCR 兜底；修复后尚未再次实机跑完整链，Ctrl+A/Ctrl+V、蓝/黄确认、最终进房间仍未实机验证；从聊天/招募频道起点也未实机确认（只离线验证计划和模板）。
- 从基地/底栏页先回主界面的 `return_home` 已经离线验证了底栏检测、页型判定、计划和点击锚点，并用临时 WinForms 窗口铺基地截图验证了入口预览（would_join，计划从 return_home 开始）；还没有在实机 `-Confirm` 里实际点过底栏「战斗」再走完进房。
- 新按钮「复制邀请码→从机进房」的真实两步链（真实 `copy-code -Confirm` → 真实 `join-room -Confirm`）还没有整链在实机游戏窗口上跑过；已验证的是按钮存在/可点击/运行中禁用/结束恢复（临时 UI 副本 + dummy worker）、参数拼装（selftest-ui-worker）和编排顺序/失败停止（selftest-copyjoin，dummy 子入口）。
- 非 740x1308 屏幕的等比缩小分支只测了布局计算（1920x1040 → 565x1000），模板/点击未实测。
- 网络断开/异地登录现在有用户提供的真实裁剪弹窗截图（424x415、400x346），巡检 OCR 已分别判为 kicked/network；仍没有 740x1308 整窗真实截图。加载页/战斗加载页仍没有真实截图，只验证了 OCR 文本分类和合成用例。
- 2026-12-16 新增功能的真机验证：浏览器带侧边栏/底部状态栏/标签栏时的**自动调窗恢复 0.6 内容区比例**与画布归一化（用户现场 495x1224 内容区已用几何单测覆盖，真实 Edge 侧边栏窗口尚未重新实机确认）、模板维护窗口的框选操作、首次启动注意事项弹窗的真实显示/永久关闭（已做离屏冒烟）、真实 Codex/DeepSeek Harness/Claude 本地命令调用、真实 DeepSeek/OpenAI HTTP 接口与视觉截图请求、单实例提示与旧版本残留进程清理尚未在真实用户环境完整实测；已用离线自测覆盖几何/点击映射/调窗计划、无锁读写、模板保存/恢复、DPAPI 加密、未配置不联网、本地 mock OpenAI 接口和本地假命令调用。

## 已知注意事项

- 2026-12-16 起：同一目录只允许一个 UI；图片改为无锁读取，模板替换后自动生效；`out\geom\capture_*.json` 记录每个窗口的识别模式（canvas/raw），删除 `out` 后需要重新初始化才会重新写入；侧边栏/底部栏适配依赖 Edge/Chrome 的渲染子窗口结构，识别不到会退回整窗并在日志写 WARN。
- 仍只支持 Windows 显示缩放 100%；初始化/建房入口会拒绝非 100%。
- 用户协议、聊天面板、见面豪礼、巡逻车等挡路弹窗的状态能被检测并显示；`unblock.ps1` 可在自动循环子流程失败时按「先巡检、底栏可见→战斗×5、不可见→按初始化流程复位该窗」处理，上局队友邀请不归它处理；仍需重启 UI 才能拿到本轮新布局/上限输入/初始化修复，解卡 Confirm 尚未实机验证。单独运行 `create-room` 遇到对话框仍会报错，不会自己解卡。
- 「检测是否开始」是长任务（至少等待 6 分钟）；「开始」自动循环没有固定 6 分钟最短时长，但通常也是长任务。自动循环运行中只有「中断」可用，其它动作按钮/计数器/测试折叠/勾选禁用；「中断」可用时在 UI 日志和后台日志写明并终止整棵进程树。关闭 UI 会中止后台 worker（UI 会先弹确认），FormClosed 会整树终止 worker。
- 开始按钮优先用当前 Chrome 房主房间模板（`config\templates\battle\start_game.png`）；旧 Edge/字号不同布局用区域 OCR 兜底，因此“开始按钮定位成功”不等于模板命中，日志里会写来源。
- 结算页判定是 OCR 三关键词至少命中两个；返回点击优先用 `state.json` 的返回模板，OCR 兜底。`battle-round` 在 6 分钟等待期间关掉自己进程的常驻 OCR，只按 210 秒节奏巡检健康；自动循环运行期间还会通过 `out\ui\ocr_pause.json` 让 UI 的 `state-monitor` 跳过 OCR（单独运行 `battle-round` 时 state-monitor 仍按原节奏）。自动循环的 OCR 让位以 owner pid 判断，worker 进程消失后监视器自动恢复 OCR。
- 自动循环一次解卡/恢复后会从建房重开，不保证重试失败前的同一子步骤；连续解卡/恢复最多 2 次，仍失败就退出并报原始错误。普通阻挡判定排除上局队友邀请弹窗（`teamInviteHost`/`teamInviteGuest`）。
- 自动循环的「上限」默认按当前允许主从切换设置和计数器算（勾选=房主可打+从机可打，各自票/各自体力；未勾选=房主可打），可在 UI「循环上限」手动改（允许超过预估，预估仍显示）；当前进度只计本次开始后成功进入战斗的局数；如果从正在战斗/结算接续，该局已由计时器计过，不重复计数，初始当前从 0 开始、上限是之后还能新开的局数。实际每局两个号都消耗体力，预计上限可能因资源提前停止。
- 结算等待的 **单次战斗最长时间超时→自动循环初始化两窗→从建房重开** 链路由单测覆盖（`battle` 返回 `settle_timeout` 的判定、auto-loop 的状态识别与初始化调用），但尚未真实等满 20 分钟在游戏窗口上走一遍。直接点 UI「检测是否开始」时的超时会记录失败，不会自动重建（只有自动循环负责下一轮重建）。
- 修正：`init.ps1 -Confirm -CheckOnly` 之前会错误落入全量初始化分支；现在走健康检查/按规则修复（`Invoke-V2InitRoleFlow -OnlyHealth`）并按步骤上报。
- OCR Python：发布包有「含 Python 版」和「不含 Python 版」，两份脚本/界面/配置逻辑相同，区别只在 Python 运行时：
  - 含 Python 版：目录里有 `python\python.exe`、`python\ocr_daemon.py`，OCR 依赖已随包，`config\settings.json` 的 `ocrPython`/`ocrDaemon` 指向包内文件，不需要运行安装脚本。
  - 不含 Python 版：没有 `python\` 目录和安装脚本以外的运行时；第一次用先双击 `安装OCR环境.bat`（或 `install-ocr.ps1`），它会把 `ocrPython` 指向本机 64 位 Python 3.11/3.12、`ocrDaemon` 指向 `tools\ocr_daemon.py`、`ocrPythonFallbacks` 清空。
  以实际目录里有没有 `python\` 和安装脚本为准；详见 使用说明.md 第三节和 AI安装与维护提示词.md。
- 后台任务和状态监视器都用独立隐藏 PowerShell 进程；UI 退出会停止它们（异常强杀 UI 时监视器可能残留，可在任务管理器结束）。

## 开源协议

本项目采用 MIT 许可证，任何人可自由使用、修改、分发。详见 [LICENSE](LICENSE)。
