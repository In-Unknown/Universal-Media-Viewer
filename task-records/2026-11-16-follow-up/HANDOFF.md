# 本批接续记录

本批6项已按顺序实现和验证。原始要求在 request-original.txt；8张附件在 images/，原路径和 SHA256 在 attachments.json。TODO.md 已完成。

## 实现

1. 解码扫描：decode-scan-v2.exe 支持起点/长度，最多2线程；主扫描之外最多1个附近扫描（当前位置前5秒至后15秒），覆盖区间合并且避免重复检查。health-v4缓存；错误run携带类型mask。正常Tooltip只显示时间，异常展示具体类型。已缓存未检测区画斜线，未缓存区取消灰底；已播放进度和已知异常仍可见。
2. 音频频谱：同一FFmpeg解码通过asplit输出频谱和astats整体RMS。每列保留真实dBFS值及采样间隔，频谱下方向下绘制响度，时间位置及滚轮缩放共用。静音−∞在顶部、0 dBFS在底部；显示下限−90 dBFS。缓存及2任务上限不变。测量为播放器音量/EQ之前的解码信号，不是LUFS或扬声器声压。视频仍只显示原有频谱。
3. 对比阴影：按编码RGB合成近似反解透明度，最高.64；blur从字号*.17增至*.42；信息文字clip左右扩出.9字号阴影空间，垂直滚动裁切保留。暗背景/相同画面复用及缓动保留。对比度仍是邻域估算，不是每个字形逐像素保证。
4. 原生窗口：viewer-window-style-v3.dll 在WM_WINDOWPOSCHANGED等消息同步更新阴影，去除16ms延迟；重入保护；仅尺寸/DPI变化重建位图。阴影内区按同一个圆角距离场裁切，避免矩形镂空。旧v1/v2 DLL保留供已运行实例使用。Win10已实测；Win11 DWM分支未在另一台机器测试。
5. 词ON/OFF：icons/build-lyrics-icons.py生成共源SVG和viewer-lyrics-icons.lua，全部使用几何路径，包括汉字与字母，无斜杠。右侧歌词槽适配徽标宽度，保持底部三组分布。
6. 中文Tooltip：modernz-locale.json提供35个完整语言键，modernz.conf设置language=zh。移除视频vol_ctrl和音频volume的独立Tooltip，保留音量弹层。

## 本批验证

- decode-health.py：正常100帧0异常；损坏样本100帧27条错误；片段扫描from=1且until<=2.01。
- health-priority.lua：主扫描仍到1秒时，seek触发65～85秒附近任务；合并覆盖与错误类型，已覆盖seek不重复启动。
- health-followup.lua：正常各状态为空附加文本；参考帧与错误掩蔽详细信息；未检测区间计算通过。
- decode-health-reader.lua：大于256KiB证据完整读取及零帧不可用通过。
- decode-health-overlay.py：真实异常像素位于seekbar内，切换文件后缓存复现通过。
- spectrum-level.lua：真实FFmpeg静音−∞、440Hz正弦RMS约−21.074 dBFS、6秒采样时间对齐通过。
- audio-spectrum.py：交替滚轮、1秒最小跨度、时长相关最大跨度、信息滚动不移动图表通过。
- contrast.lua：阴影深度上限、弥散半径、淡入淡出、相同/暂停采样复用通过；信息抽屉截图已检查。
- window-shadow.py：80次不等待连续位移，调用返回即对齐；24次缩放GDI37→37；全屏、最小化恢复通过。
- window-corners.py：音频/图片四角裁切、窗口尺寸变化、全屏恢复通过。
- 词图标实屏：OFF→ON→OFF状态变化及三个截图通过。
- Tooltip实屏：进入全屏、播放列表/菜单、窗口置顶中文显示；音量只有原调节弹层。35语言键无缺失。
- video-control-layout.py：6种宽度保持左/中/右三组，暂停居中、优先级隐藏、按钮无重叠。
- audio-performance.py：暂停1.2秒额外完整重绘0次；信息抽屉64个样本中位9.907ms，最大16.136ms。仅为当前样本，不是全媒体零掉帧保证。
- Lua全部语法0错误；git diff --check无错误（仅已有换行规范提示）。

持久截图与JSON摘要见 verification/。测试媒体及完整日志在 portable_config/cache/，属于忽略的可重建缓存，不应混入发布文件。

## 工作区与使用

已有大批改动未被回退或覆盖；基线提交仍为f8a53f9。没有新提交或push。没有关闭用户mpv或Explorer，仅退出自己启动的测试进程。新脚本和新DLL需要重新启动播放器实例才能全部生效。

后续保留左/中/右按钮分布和已有图片缩放、Esc、Shell封面逻辑。不要把早期未更新的截图/测试失败当成当前状态。

最新5项细化见 ../2026-11-16-spectrum-refinement/HANDOFF.md。该批已将视频与音频完整共用频谱+响度轨，所有刻度内置，并过滤服务元数据歌词；本文较早的“视频仅频谱”说明已过时。
