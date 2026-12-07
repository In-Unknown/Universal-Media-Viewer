# 参与 UMV 开发

如果遇到播放异常，可以在 Issues 写下 UMV 版本、Windows 版本、触发步骤，以及预期和实际结果。反馈格式兼容问题时，文件扩展名、图像尺寸或音视频编码能帮助定位。也欢迎描述你希望改进的使用场景。[报告问题或提出建议](https://github.com/In-Unknown/Universal-Media-Viewer/issues/new/choose)

## 修改代码

1. 从 `main` 建立分支。改界面或快捷键时从 `portable_config/` 入手，改播放器核心时从 `src/core/` 入手。[源码结构与构建](README.md#源码结构与构建)
2. 对照回归表找到对应的操作入口。新增功能或调整行为时，补上预期结果；修复问题时，按原步骤复测。[正常功能与回归检查表](.docs/functional-baseline.md)
3. 提交 Pull Request 时说明用户能观察到的变化，以及实际验证过的系统、媒体类型和操作。界面改动可以附前后对比图。

UMV 自有独立代码采用 GPL-2.0-or-later。涉及 mpv 或第三方组件时，请保留对应文件的许可与署名。[项目许可证](LICENSE) · [mpv 核心版权说明](src/core/Copyright)
