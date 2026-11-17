# 本批交接

## 图例、布局与当前补充要求

- 原始要求及补充文字见 request-original.txt；两张原图及来源校验见 images/、attachments.json。
- viewer-spectrum-labels.lua 使用 sRGB 线性亮度比较黑白文字的 WCAG 对比度。viewer-audio-art.lua 读取字形下每个实际背景像素，再混合抗锯齿字形；暗紫、暗蓝同样保留白字，亮底使用黑字。音视频共用此渲染器。
- 图例为 11 逻辑像素；图外顶部左右时间为 12 逻辑像素。viewer-spectrum-layout.lua 共用尺寸，仅保留一行时间空间，音频正文以 content_bottom 定位，避免重复预留空白。
- modernz.lua 恢复完整进度轨道淡灰半透明底，时间右对齐；左、中、右三组控制布局保持。

## 缺帧恢复

- 复现：中间 2～6.04 秒无帧，旧实现定位 3 秒跳至 6.04 秒，播放 time-pos 卡在 1.96 秒而音频继续。
- decode-scan.cpp / decode-scan-v3.exe 检查帧时间戳与帧或 packet duration 的空洞，包含首尾空洞。Lua 传入 mpv 总时长，避免扫描器只取得短视频轨时长而漏掉尾部。viewer-decode-health.lua 使用 health-v8 缓存签名，发布 gaps；flags=128 表示无视频帧区间。
- viewer-recovery.lua 采用文件局部容错解码选项，保留可解码的部分受损画面；确认无帧区显示低层黑底、损坏图标、区间和具体原因。
- 有可解码帧的缺帧文件按报告帧率补齐时间轴；头部使用 start_time，尾部使用 tpad。准确定位禁用 hr-seek-framedrop 并按缺口扩大回溯。优先参考音频时钟重新定位，避免扫描完成后回跳。
- 切换正常文件移除恢复 filter，恢复文件局部选项。全视频无输出但音轨可播放时保持音频时钟和黑底说明。
- 不替换 v1/v2 扫描器，旧窗口可能仍加载；重新打开播放器加载新脚本。

## 已完成验证

- spectrum-raster.lua：暗紫/暗蓝白字、明亮渐变黑字、字形跨边界分色、渐变精确颜色和连续灰斜纹通过。
- spectrum-refinement.py：音频、视频、静音及无音轨实际窗口通过，检查紧凑的图外时间和小字号。
- playback-recovery.py：中间缺帧、无音轨缺帧、音视频同时缺数据、开头缺帧、尾部缺帧通过；定位准确、时间连续、暂停有效、有效区画面恢复、切换正常文件清除恢复处理。
- recovery-controls.py：实际点击进度条 3.0 秒，实际媒体时间 3.0 秒。
- decode-health.py：正常样本 100 帧零错误；损坏样本 100 帧、27 条错误。
- decode-health-overlay.py：错误像素位于轨道内；video-control-layout.py：六种宽度的三组位置和隐藏优先级通过。
- health-followup.lua、health-priority.lua、decode-health-reader.lua、lua-syntax.lua 通过。
- 另验证全视频包损坏但 AAC 可用时，黑底提示可见且音频时钟继续；部分受损 MPEG2 仍显示可解码图像。
- verification/ 保留本批关键报告、截图和基线。详细构建命令与运行说明见 portable_config/windows/README.md。

## 明确限制

- 解码器没有可靠的逐像素损坏掩码，不能精准将每个坏像素涂黑；只在确认无帧区覆盖黑底，部分可解码画面保留。
- 视频与音频全部不可播放，或容器/codec 初始化失败时，不保证建立播放时钟。
- 空洞检测依赖有效时间戳与持续时间，扫描完成不等于证明任何损坏都已发现。
- 含缺帧文件使用报告帧率建立恢复时间轴，VFR 文件可能改变帧持续语义；正常无缺帧文件不安装该 filter。
- 工作区包含此前大量未提交修改，本次未回退、提交或推送这些修改。

## 后续颜色修订

用户指定严重损坏进度条颜色由黑色改为 #DF00FF；高严重度分段由红色平滑过渡至此颜色。缺帧提示底色由黑色改为 #600000，ASS 使用 BGR 编码 000060。前文及旧验证截图中的黑底描述属于修订前记录。解码、定位和图层顺序不变。
