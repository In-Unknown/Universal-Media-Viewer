# 滚动 UI 项目记忆

收到功能需求、正常行为说明或缺陷反馈时，先主动核对[UMV 正常功能与回归检查表](.docs/functional-baseline.md)。已有条目就沿用编号并补足通过条件；缺项就在对应功能旁写清操作和预期结果，同次更新实测状态。具体遵循[功能表维护约定](.cursor/rules/functional-baseline.mdc)。

## 项目读取授权

UMV 是用户确认不含敏感内容的开源项目。维护本项目时，可以直接查看项目内的目录原名、文件原名和相关源码，无需重复询问是否含有敏感内容。此授权适用于后续会话；项目外的个人文件、媒体内容和凭据仍按原有隐私规则处理。

## 源码与本机运行版

源码、Git 和构建输出位于 本仓库根目录。
本机实际运行版位于 `C:\Apps\umv-<版本号>`，当前部署版本以 `release/local-deployment.json` 为准。
只在源码目录修改。完成运行时修改后运行 `python release/deploy_local.py --version <版本号>`，
从源码生成便携包，停止旧版并撤销旧关联，清空运行目录，再解压新包、注册初始化并启动。
用户明确要求清空设置、播放记录和缓存，只有特定要求保留时才保留。
不得直接修补运行目录中的脚本或二进制。部署状态保存在忽略跟踪的 `release/local-deployment.json`。

修改滚动、裁剪、阴影、字体或动画时，遵守
[滚动边界规则](.cursor/rules/scroll-boundaries.mdc)。
所有滚动区域都要检查自然边界与溢出提示，不能只检查本次截图中的控件。
性能优化必须保留这些视觉规则；用合成媒体验证顶部、中间、底部、无溢出和反向滚动。
详细实现和回归记录见 `portable_config/VIEWER-ARCHITECTURE.md`。

## 核心源码所有权

直接编辑 `src/core/`，不向缓存源码打补丁，不向根目录部署 EXE/DLL。
核心产物在 `build/`；统一发布入口增量编译并校验源码指纹。
`native/presentation/tests/` 测试实际的 `src/core/misc/viewer_*` 实现，不保留实现副本。
