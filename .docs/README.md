# UMV 媒体引擎与 UI 架构研究

验收当前版本或迁移 UI 时，按[正常功能与回归检查表](functional-baseline.md)核对用户可见行为。

整理截至 2026-12-01 的非代码研究，用于后续决策与回归设计。文档不代表已实施或已验证框架迁移、源码删除或功能裁剪。

- [mpv 对 UMV 的价值与边界成本](01-mpv-role-and-boundaries.md)
- [Lua、ASS、OSD、libass 与 GPU 渲染链](02-rendering-pipeline.md)
- [性能证据与下一步测量](03-performance.md)
- [UI 框架候选与可回退迁移路线](04-ui-framework-migration.md)
- [源码裁剪、可恢复依赖与体积](05-source-and-dependencies.md)

当前路线是先稳定现有功能和 UI 性能，建立功能、像素和性能回归基线。之后再评估 UI 框架和构建功能裁剪。迁移应以这些基线验收。没有必要把 UI 重写与媒体引擎重写绑在一起。本文区分源码事实、仓库测试结果与待验证假设。本轮只添加研究文档，保留仓库已有变更。
- [从零设计 C++ 多媒体播放器的分层](06-from-scratch-engine.md)
