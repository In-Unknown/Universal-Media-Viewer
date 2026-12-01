# 性能证据与下一步测量

## 当前能确定什么

源码存在重复工作路径，但静态审查不能证明用户卡顿的主因。

仓库 BUILD.md 的 2026-11-25 合成场景测试记录 zoom 更新约 53.24/s（旧运行时）、53.24/s（native scene disabled）、53.25/s（enabled）；native interval median/P95 为 16.67/17.64 ms。信息面板替换 median/worst 为 68.11/86 ms，旧版 median 77.62 ms。只证明该合成基准没有明显更新率回退，不代表所有媒体、窗口或机器。

早先讨论出现 OSD CPU 更新约 12–13 ms 峰值、GPU pass 微秒级观察，但没有拆分 Lua、libass、packing 和上传，不能据此认定根因。

## 应分段采样

1. Lua 状态、布局和 ASS 生成。
2. scene flush、JSON 编解码、native merge 和内存复制。
3. ASS track 更新。
4. libass layout/rasterization 与缓存命中。
5. bitmap packing、上传次数和字节数。
6. GPU 合成、shader、fence、swapchain present。
7. 窗口消息泵、线程锁、DWM present cadence。
8. 打开媒体：探测、首个解码帧、UI ready、首次 present。

使用 monotonic clock，记录 P50/P95/P99、每帧调用数与上传字节；分别测无 OSD、静态 OSD、动画、字幕、多 producer、快速切图和视频。

CPU 热而 GPU 空闲时查脚本、事件、ASS 和图集；GPU/present 繁忙时查 shader、带宽、同步；GPU 空闲但帧间隔长时查消息泵、锁、线程、vsync 和 DWM；打开慢但播放正常时分离探测、目录扫描、首帧解码、ICC 和 UI 初始化。

换 C++ 不会自动消除全量失效、同步等待或过度绘制。“GPU 一定快”与“Lua 一定慢”都不是 profiling 结论。迁移须保存功能矩阵、合成媒体、像素/颜色断言、启动和动画性能基线。BUILD.md 的结果只适用于对应构建和环境。
