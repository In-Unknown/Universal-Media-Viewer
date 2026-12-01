# mpv 源码、构建裁剪与可恢复依赖

## 分类

mpv 上游源码可按固定 commit/hash 下载恢复；UMV 修改要以可审查 patch 或受控 fork commit 版本化；编译器、Meson、Ninja、Python、Rust、头文件与第三方源码缓存锁版本后可重建；运行时 DLL 闭包必须随便携版提供，或由安装器按版本/hash 下载。项目忽略 build/ 和 portable_config/cache/，删缓存节省磁盘但下次要重拉/重编。

## 源码与二进制快照

核心源码约 965 个普通文件、14.92 MiB。候选源码约 0.41 MiB：OpenGL 目录 0.29、Vulkan 输出目录 0.06、JavaScript 0.03、CACA 输出文件 0.01、AMF filter 文件 0.02 MiB。粗略值未计共享接口、Meson 注册、hwdec interop 等。共享 video/out/gpu 约 0.46 MiB，不能整体删除。源码裁剪的空间收益很小，先关闭构建功能更稳妥。

运行时清单有 124 文件、约 196.94 MiB，mpv.exe 约 20.15 MiB。直接 DLL 候选：Vulkan loader 0.66、CACA 0.82、MuJS 0.39、libavdevice 0.17 MiB。如果功能关闭且依赖闭包不再需要它们，约节省 2.04 MiB 原始 DLL，尚未由对照构建验证，ZIP 和 exe 减少量待测。

Blu-ray 0.36、VAAPI DLL 0.29、zimg 0.61 MiB 是条件候选，合计 1.26 MiB；libcurl 1.25 MiB，关闭会失去网络流路径。shaderc/SPIRV-Cross 合计约 13.2 MiB，D3D11/libplacebo shader 路径可能仍需。运行时同时有 libplacebo-360/371，需先追踪导入来源。

## 构建功能审查

当前配置固定 gpu-next/D3D11，但生成 FULLCONFIG 仍含 OpenGL、Vulkan、CACA、JavaScript、C plugins、AMF、libavdevice。可在产品需求核实后于 release profile 关闭。需审查再决定：FFmpeg codec、硬解、libass/subrandr 字幕、图片解码、ICC、网络、Blu-ray 和软件缩放。

配置不一致：source-lock.json 写 subrandr disabled，build-core.ps1 会删除并追加 enabled，实际 FULLCONFIG 和构建文档都显示 subrandr。应统一配置来源并将 libass/subrandr 纳入 required features。

## 可恢复裁剪顺序

记录功能矩阵和 FULLCONFIG；建立 release Meson profile，开发构建保留 tests；每次关闭一组后比较 FULLCONFIG、exe imports、DLL closure、exe/ZIP；运行图像、音视频、字幕、ICC、硬解、网络 fixtures；保留上游树，直到裁剪 patch 可从固定源码稳定再生成。源码能下载恢复，UMV 修改必须可靠版本化。

以上为 2026-12-01 工作树/构建快照。没有执行裁剪对照构建，体积数字是候选估值而不是最终发布包差额。
