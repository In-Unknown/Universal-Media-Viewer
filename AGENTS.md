# 滚动 UI 项目记忆

修改滚动、裁剪、阴影、字体或动画时，遵守
[滚动边界规则](.cursor/rules/scroll-boundaries.mdc)。
所有滚动区域都要检查自然边界与溢出提示，不能只检查本次截图中的控件。
性能优化必须保留这些视觉规则；用合成媒体验证顶部、中间、底部、无溢出和反向滚动。
详细实现和回归记录见 `portable_config/VIEWER-ARCHITECTURE.md`。
