# 播放模式图标对齐及交互修复

问题：modernz 的 file_loop 按钮嵌入共享 ASS 矢量内容，内容自带 fscx/fscy 覆盖 OSC 统一 hover/held 缩放；字体行高影响绘图对齐。

修复：在 build-playback-icons.py 生成器中添加 button_content(size)。24×24 固定绘图画布、fs0 排除字体行高、尺寸预乘路径坐标并缓存，保留父级颜色/缩放/模糊标签。modernz 只替换 file_loop 的内容调用。音频使用的 content/draw 接口及 SVG 路径保持原样，未改变底栏布局和命令绑定。

验证：playback-icon-states.py 使用私有 IPC 测试进程获取四种模式的 12 张实际截图，已查看 states.png；点击完整循环通过，日志无 Lua error。normal 状态在控件间空隙取样，避免离开 OSC 输入区域时离屏测试的鼠标事件未送达。video-control-layout.py 六种宽度均通过（左中右锚点、居中播放、优先级隐藏、无碰撞）。git diff --check modernz.lua 通过。

本轮请求与截图、状态合成图和两份验证报告保存在本目录。大量历史改动予以保留，未提交或推送。现有播放器实例不会热重载 Lua，重新打开窗口加载修复。
