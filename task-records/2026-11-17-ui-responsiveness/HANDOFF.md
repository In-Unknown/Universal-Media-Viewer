# 本轮修复与验证

## 右下角
原始 WM_NCHITTEST 测到 offset=2 返回 HTBOTTOMRIGHT，5/8/12/16/20px 返回 HTCLIENT；最外2px又被圆角裁掉。新增 DPI 缩放的16逻辑像素四角区，最大化/全屏不启用。viewer-window-style.lua 改为 v4 DLL，保留已加载 v3。
实际鼠标拖动图片/视频均 +60px 宽、+40px 高。window-corners.py 验证圆角/resize/全屏往返通过。

## 音频性能
- 测量 render 阶段，原单条目播放12.1ms/暂停9.9ms中位；观察到46ms更新间隔。
- art.draw 之前把全局位置作为像素缓存键，纯平移也重新缩放；现在使用局部裁剪并以千分之一像素规范化键，位置单独提交。
- 同一 tick dirty render 与旋转路径重复画封面；现只走一次。
- 唱片预先高质量缩放到显示尺寸，旋转源按图片缓存一个尺寸，释放路径一并释放，避免每帧768px缩放。
- 12条目仍明显卡：单张位图每次提交需要等待核心，逐张移动造成串行成本。合并可见封面到 id49 的窄列图层；已有每张封面像素缓存保留，图层带选中/悬浮标记和原裁剪。begin_frame/end_frame 内提交命令批处理，保持同步保证原生内存生命周期安全。
- 文本截断缓存的宽度规范到像素，避免平移浮点误差产生重复缓存。
- 最终12首30秒封面音频：暂停绘制中位7.64ms，播放12.09ms；更新间隔中位16ms。峰值仍约46–47ms，未声称恒定60fps。数据是脚本绘制耗时/IPC观察更新间隔，不是GPU实际呈现帧率。
- 早期多条目样本是一秒音频，播放阶段会换歌，因此不能把其全部差异归因于动画优化；最终改为30秒样本排除此干扰。
- Screenshot 核验封面图层对齐、选中播放标记及抽屉内容，原UI分组不改变。

## 视频模式切换
modernz 观察 playback-mode 原来 request_init 重建所有控件，现使用 request_tick；图标和Tooltip本来就是动态函数。20次真实 mouse down/up全部响应，15.8–19.1ms含测试主动保持按下15ms。四模式样式/图标回归通过。未宣称所有UI阻塞都已消失。

## 测试
ui-input-regression.py、ui-responsiveness.py（单项/12条目）、player-controls.py、audio-performance.py、window-corners.py、playback-icon-states.py、Lua全量语法检查通过。audio-performance暂停1.2s零重绘，信息抽屉中位7.68ms。相关报告见 verification/。
只关闭本轮自建测试播放器，未关闭用户窗口。修改需新开播放器生效；未创建commit，保留前轮所有未提交修改。
