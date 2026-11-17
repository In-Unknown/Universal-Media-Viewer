# 完成接续记录

本批30项实现与逐项检查已完成，权威清单见TODO.md；关键报告与截图在verification/。完整需求原件/附件保存于本目录和restated/；网易云Win10圆角补充在supplement-rounded/。

基线提交f8a53f9包含整个mpv发行包和此前工作，未push。本次新增功能改动保留在工作区，未另行commit。

用户纠正必须保持：
1. 每个功能实际实现、检查后再继续下一项。
2. 视频底部保持左/中/右分组，不得全部居中。viewer-control-layout.lua保持播放正中、音量靠左、倍速/模式等靠右，窄屏只按优先级隐藏。六宽度检查通过。

当前运行组件：
- Shell media-shell-v6.dll已安装；Icon CLSID 9E060AF6-2F10-4D86-A34B-9A600AFAAB51，Thumbnail CLSID ADC48BB8-4AC5-40A2-B84D-132DC3E4B456。
- Windows10窗口圆角/阴影使用viewer-window-style-v2.dll。旧DLL保留，因为用户现有窗口可能仍加载；新窗口用v2。不要强关用户mpv或Explorer。
- decode-scan.exe使用官方FFmpeg8头及Icaros DLL，记录真实异常JSONL，health-v3缓存；大日志读尾、零帧状态、缓存重载及实屏色条位置均通过。
- 音频Tooltip排除原生进度位图覆盖，已实屏确认无文字切片。
- 字号16/20/26/36，绘制、文字截断和信息列测宽一致。共享循环SVG/ASS，单曲1加粗，stop镂空。
- 原有图片GPU缩放核心保留，真实窗口滚轮测试通过；不依赖截图触发重绘。

最终验证：
- lua-syntax.lua、menu-glass.lua、contrast.lua、decode-health-reader.lua全部正常退出且通过。
- player-controls.py最终集成通过：速度+1/>4/右键复位，四模式，Esc，视频频谱，响应式控制，音频任务栏封面，末项提示。
- 独立通过：audio-spectrum.py、audio-performance.py、window-corners.py、window-shadow.py、menu-relocation.py、video-control-layout.py、control-tooltips.py audio/video、resize-edges.py、image-zoom-window.py、decode-health-overlay.py。
- 之前media-compatibility.py：38文件全部解码，35有画面文件有缩略图；cover-recovery/taskbar-icons/shell-covers已通过，未无故重跑。
- 额外现场验证：四模式真实EOF停住、图像/视频末项、LRC当前歌词、词斜杠两状态、滚动上下阴影、SVG生成。

已修正测试注意事项：
- 用户正在动鼠标可能覆盖IPC注入坐标；专项测试检测该干扰并重试，不能误判为播放器故障。
- 快速无界面测试在媒体控制内置脚本启动尚未结束时quit可能挂起；menu/contrast测试延迟0.5秒退出后均已通过。测试只终止自己PID。
- 原扩展player-controls中的重复大测试已拆成专项脚本；现在集成脚本通过。不要再引用旧失败为当前状态。
- typography旧运行日志不含ASS数据，空font_sizes不构成证据；字号已按源代码统一和实屏检查。

文档与整理：
Windows README已更新v6、新CLSID、构建命令、Win10fallback、解码分级限制、缓存与恢复说明。旧缓存/下载/备份在.local-recovery/2026-11-16。未用v5中间构建移至其overhaul-intermediates子目录；已加载DLL不删除。git diff --check无错误。

验证边界：Win10已实测，Win11 DWM分支未换机测试；性能样本中位9.12ms/峰值21.03ms不是全媒体零掉帧保证；损坏度不是精确损坏百分比；对比度是邻域估计；Windows父文件夹封面不无限递归后代媒体。详细见TODO及README。

环境：PowerShell，approval never，不传sandbox_permissions，禁止子代理。Python为C:/Users/LiuXinYu/.cache/codex-runtimes/codex-primary-runtime/dependencies/python/python.exe，加-X utf8；编译器C:/msys64/mingw64/bin。后续保留用户改动，不重跑.local-recovery中的一次性迁移脚本。

后续6项增补已完成，最新状态请看 ../2026-11-16-follow-up/HANDOFF.md 与 TODO.md。新实例使用窗口v3 DLL和decode-scan-v2；歌词斜杠已被ON/OFF矢量徽标替换。本文前面的记录是上一批验证，不覆盖新批结果。
