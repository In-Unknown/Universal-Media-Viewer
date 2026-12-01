# Lua、ASS、OSD、libass 与 GPU 渲染链

## 核心结论

Lua 不直接写 GPU 像素。mpv 内嵌 Lua/LuaJIT 运行脚本。脚本响应事件、读取属性、维护 UI 状态、计算布局，再通过 mpv API 提交命令或场景数据。C 层 OSD 把 ASS 交给 libass，libass 在 CPU 栅格化为 bitmap；图集打包后由 VO 上传，GPU 与媒体画面合成并呈现。

libass 是 C 写成的 ASS 字幕渲染库。它渲染 ASS track 的样式、事件、文字和绘图命令，不处理 Lua，也不是通用 UI 框架。

## 典型链路

输入/属性/定时器 → Lua 状态与布局 → ASS/场景提交 → mpv C OSD → libass 栅格化为 ASS_Image（CPU） → sub-packer 图集 → VO 上传纹理 → libplacebo/GPU 与媒体合成 → D3D11/DWM 呈现。

视频缩放、色彩变换和 shader 合成可由 GPU 承担。ASS 解析、布局和绘图栅格化主要在 CPU。上传由 CPU 发起、驱动/GPU 执行。不能说所有像素都由 CPU 算，也不能预设 GPU 不可能成为瓶颈。

## UMV 场景路径

Lua 多个 producer 保存 ASS/bitmap 状态并标记 dirty。viewer-scene.lua 汇总状态、编码 JSON 并同步发 viewer-scene-part。C 层解析，维护窗口/内容代次并合并完整场景。ASS 经 libass，位图经 OSD bitmap 路径，vo_gpu_next 渲染输出纹理，D3D11 presenter 在窗口 owner 线程提交。这解决跨代场景/媒体帧一致性，但不自动形成 retained-mode widget tree。

## 源码可确认的重复工作机会

- mpv assdraw.lua 通过字符串拼接追加绘图命令，频繁追加累计字符串会重复复制前缀。
- UMV viewer-ui.lua 每次 render 重新构建 ASS，再比较旧内容；避免重复发布但不避免构造成本。
- scene dirty 时汇总图层并编码 JSON，C 层再解析和复制。
- osd_apply_viewer_scene 更新外部 ASS 时调用 osd_set_external_locked；update_external 清空并重建 ASS events。应用层提交未见按内容版本跳过未变 track。
- OSD 对可见 ASS 调用 ass_render_frame，但 libass 有缓存，调用不表示每次都完全重栅格化。
- vo_gpu_next.c 的 update_overlays 对 overlay 调 upload_overlay_tex/pl_tex_upload，没有显式按 change_id 短路；另一 GPU OSD 后端 gpu/osd.c 有 change_id 检查。这是优化机会，实际花费仍须测量。

OSD 是播放器字幕/状态/overlay 子系统。ASS 是字幕文字和绘图格式。VO 是 mpv 视频输出模块。libplacebo 承担 GPU 色彩、视频处理与合成。swapchain 是呈现缓冲，Windows 最终由 DWM 合成。

通用 UI 会保留节点、布局、动画与资源，只使变化区域失效。ASS 更像字幕事件/绘图输入，不是控件场景模型。若延续现架构，应增加稳定 ID/版本、局部提交、未变 track/图集复用、阶段计时和批量字符串构造。
## Lua 脚本加载和 mp API

Lua 是 mpv 进程内的脚本运行时，不是外部浏览器或独立 UI 进程。mpv 按启动选项决定是否装入内置脚本，在 scripting 层装入内置脚本和配置目录中的脚本；Lua C 宿主创建 state、注册 mp API 和辅助库，再编译/执行脚本文件。产品脚本通常经脚本目录自动发现，也可由显式配置加载。

脚本调用的 mp.get_property、mp.observe_property、mp.command_native、mp.register_event 等是 Lua API 包装，底层通过 mpv 的 C 客户端/脚本接口访问属性、注册事件或提交命令。核心仍由 mpv 的事件循环和播放器线程处理命令与属性变化；Lua 回调被调度后更新业务状态和绘制描述。脚本不负责解码，也不拥有交换链。

mpv 默认的 osc、console、stats、select 等内置脚本由选项控制加载。UMV 关闭原生 OSC/console 部分入口并加载自己的脚本。删除某一脚本只删除对应脚本逻辑，不会移除 Lua 虚拟机、mp API 或 C 层 OSD。

