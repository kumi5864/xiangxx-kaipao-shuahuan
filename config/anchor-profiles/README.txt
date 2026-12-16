刷环辅助 · 锚点配置档案（v2.2 beta）

这里的 profile 按屏幕缩放自动选择；一般不用手动点。
- default-2k：发布包默认模板/锚点，适用于 2560×1440 和 2560×1600（16:10 2K）。
- 1920x1080：在 1920×1080（工作区约 1032/1040 高，缩放约 0.758）下重新框选的模板/锚点。

切换方式
--------
1. 自动（默认）：打开界面时按屏幕工作区计算目标缩放，选择布局缩放最接近的 profile。
2. 手动（可选）：关闭刷环辅助界面后，双击程序目录里的“锚点切换.bat”，
   可以强制选 default-2k、1920x1080，或切回自动。
   selection.json 记录自动/手动选择；active.json 记录上一次实际应用的 profile。
3. 切换前会先把当前 config 的模板/锚点快照回当前 profile，避免手动重截的成果丢失。

注意
----
- 每个 profile 包含 7 个模板相关配置（init/state/room/copycode/joinroom/battle/team）
  和完整 config\templates 模板图；不包含 settings/ai/first-run-notice/ui-prefs。
- 在模板维护里重截模板后，下次启动/切换会保存到当前 active profile；不要同时删除 backups。
- 详见根目录的 锚点校准教程.md。