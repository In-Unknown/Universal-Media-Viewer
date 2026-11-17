# 滚动阴影两端渐变

仅修改 portable_config/script-modules/viewer-style.lua 的 M.scroll。之前纵向渐变条直接覆盖完整宽度，左右端有竖直截边。现在使用 24 个逐层内缩的半透明圆角轮廓，横向端部及纵向深度同时衰减；外层也内缩，端点为完全透明。透明度按叠加后的目标不透明度计算；保持约 18% 最大深度、原有滚动状态条件及 viewport 裁切。窄区域渐变宽度限制为可用宽度一半。

所有现有调用自动生效：音频信息、播放列表、歌词、均衡器、视频/图片信息、可滚动右键菜单。未改窗口阴影、文字阴影或底部控制布局。

verification/gradient.png 为播放器实际 ASS 渲染，gradient-crop.png 为局部；report.json 记录浅/深背景上下沿的端点完全透明及向中心渐变结果。audio-info.png、video-info.png 为真实信息面板。首轮检查曾在启动窗口尺寸尚未稳定时取错坐标；等待尺寸稳定后重新渲染与采样，四组均通过。audio-performance.json 记录既有性能回归结果；Lua syntax failures 为 0。

重新打开播放器加载新版共享模块。未操作用户已有播放器进程，未回退或提交工作区其他改动。
