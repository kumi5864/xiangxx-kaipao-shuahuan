# 刷环辅助 v2 · 初始化模块

默认只读预览；**加 `-Confirm` 才真实执行**。支持只初始化一个窗口（另一个完全不动）或两个一起。

```powershell
# 两个一起：真实执行；点选两个游戏窗口的标题栏/标签栏
powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -Confirm -Pick

# 只初始化房主（从机窗口不动）
powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -Confirm -SingleRole host -HostHwnd 2165726

# 只初始化从机（房主窗口不动）
powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -Confirm -SingleRole guest -GuestHwnd 264948

# 只读预览
powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -HostHwnd 2165726 -GuestHwnd 264948

# 只做健康检查（默认只读；加 -Confirm 才按规则点全屏/重新初始化）
powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -CheckOnly -HostHwnd 2165726 -GuestHwnd 264948

# 只重新校准分辨率/位置（不 F5、不点游戏）
powershell -NoProfile -STA -ExecutionPolicy Bypass -File init.ps1 -Confirm -RecalibrateOnly -HostHwnd 2165726 -GuestHwnd 264948

# 离线像素自测
powershell -NoProfile -ExecutionPolicy Bypass -File tests\selftest-pixel.ps1
```

`-Confirm` 且没给 hwnd 时会提示鼠标点选。点浏览器窗口的**标题栏/标签栏**，不要点游戏画面。
每个窗口成功初始化/健康检查通过后单独写 `out\ui\init_<hwnd>.json`；只处理指定角色时不会写另一个窗口的文件。

2026-12-16 起：初始化会按浏览器真正的网页内容区（游戏画布）归一化识别坐标和点击，能兼容侧边栏/底部栏等压缩网页内容的浏览器界面；窗口固定后会自动切换到画布归一化模式（`out\geom\capture_<hwnd>.json`）。日志提示「未识别到浏览器网页内容区」时请看 README 的对应章节；模板维护入口在主界面「模板维护」。

## 文件（模块化拆分后）

| 文件 | 作用 |
|---|---|
| `init.ps1` | 初始化独立入口（参数/选窗/预览/结果汇总） |
| `lib\core.ps1` | 公共底层：配置、毫秒日志、窗口几何、OCR daemon、像素模板/点击、点击断言重试封装 |
| `lib\init-module.ps1` | 初始化流程：F5/最大化/网页全屏/固定窗口/像素等加载/战斗×5/健康检查/初始化状态保存 |
| `config\settings.json` | OCR python 路径、窗口尺寸/位置、DPI |
| `config\init.json` | 固定分辨率下的锚点、模板位置、像素阈值、等待时间 |
| `config\templates\*.png` | 金币/体力/底栏七图标/全屏按钮模板 |
| `lib\RankCore.dll`、`python\ocr_daemon.py` | 截图/点击/聚焦 + OCR daemon（来自 ref，原文件未改） |
| `tests\selftest-pixel.ps1` | 离线像素自测 |

其余模块、UI、自测结果见同目录 `README.md`。
