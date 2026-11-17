# 项目内运行数据与手动注册修复

用户澄清需要维护原有 Windows 注册文件，不需要播放器菜单按钮。
唯一用户入口沿用根目录 `mpv-register.bat`，调用 `repair-shell.ps1`。
没有新增菜单按钮；额外准备的 repair-player.cmd 已撤销。

## 已完成

- 封面缓存迁入 `portable_config/cache/covers-v2`，迁移时识别并移动 3691 个缓存文件。
- 封面临时图、背景、频谱、SVG、截图中间文件、文件对话框结果与媒体源握手
  统一使用 `portable_config/cache/runtime`。截图最终保存位置仍由用户指定。
- 关联状态与修复报告使用 `portable_config/cache/associations`。
- 清除已确认不再使用的 153 个外部临时图片，共 69,030,993 字节。
- 旧 AppData/mpv-viewer 目录的四个残留（streams、duration、icon-diagnostic）
  确认是本项目输出后已清理，旧目录已删除。
- 当前图标与缩略图共用 media-shell-v10.dll，独立的新 COM 标识避免要求
  Explorer 卸载旧 DLL。不重启 Explorer，不删除仍可能被加载的旧 DLL 文件。
- 图标、缩略图、生成器统一排除项目 cache 与旧 AppData 目录；解析 junction、
  symlink、短路径别名。内部 ICO 直接展示，缩略图仅在内存读取，不派生缓存。
- 依据旧安装日志与当前值比对，删除 11 个旧 CLSID 在 HKCU/HKLM 的共 22 处注册。
  保留最新版两个 CLSID、Icaros 与现有原生/SVG 依赖。
- 撤销旧 NoNewAppAlert 全局策略，清理/恢复本项目关联通知记录。
  第三方默认设置调用现在保存并还原通知记录，不再顺便改动它们。
- 移除 `mpv Viewer Associations` 登录启动，停止关联 watcher。修复运行一次后退出。
- 原始 NCM 文件只读，未改变；用户正在播放的 mpv 与其媒体源进程未停止。

## 实现与验证

路径集中在 `windows/viewer-paths.h` 与 `script-modules/viewer-paths.lua`。
修复入口、格式策略、注册表维护与第三方默认关联算法分离。
旧注册清理由 `shell-maintenance.psm1` 依据日志验证所有权后执行。
`migrate-runtime-data.ps1` 仅处理明确的生成文件；验证路径、拒绝 reparse point，
不递归删除任意用户目录，不清理当前 mpv PID 正在使用的临时文件。

验证报告：

- verification/portable-storage-report.json：真实 Shell 图标、直接缩略图、重复请求、
  symlink 别名与生成器拒绝；内部请求未增加缓存；普通图片仍可生成；127 格式正常。
- verification/manual-repair-report.json：故障注入后手动修复打开命令和图标；无自启动。
- verification/legacy-registry-cleanup.json：旧 COM 与通知策略清理明细。
- verification/external-audit.json：旧目录、临时文件、旧 COM 最后检查。
- NCM source/player/shell 报告已更新于 ../2026-11-17-ncm-playback/verification/。
  播放、封面、歌词、频谱、seek、任务栏分组通过；Lua 全部语法通过。

不能声称“Windows 外部零变化”：必要的当前 COM/文件关联注册仍在注册表；
Windows 图标缩略图缓存、Recent、系统执行记录和 Codex 授权记录由对应软件维护。
没有完整操作前快照，无法证明历史上所有外部文件均未改变。
本轮核实的是本项目直接管理的旧缓存/状态/已识别临时文件已迁走或清理。

构建：build-shell.ps1、build-association-guard.ps1、build-media-source.ps1。
维护：双击 mpv-register.bat；机器级 COM 注册需要 Windows 管理员授权。
不要手动调用旧的 install-association-guard.ps1 开启 watcher；正常流程不使用它。
