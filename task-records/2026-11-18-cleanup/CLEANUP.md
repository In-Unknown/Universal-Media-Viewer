# 提交前清理记录

清理范围：上次提交 f8a53f9 后产生的未跟踪/已忽略工作产物。
删除 6763 个文件，释放 1238.65 MiB。

| 类别 | 文件数 | MiB |
| --- | ---: | ---: |
| obsolete recovery copies and one-shot work files | 1869 | 82.51 |
| regenerable application/test cache | 4656 | 984.59 |
| compiled test helper | 3 | 2.70 |
| Python bytecode | 3 | 0.02 |
| superseded untracked helper binary | 6 | 3.41 |
| generated visual/log test evidence | 202 | 164.90 |
| downloaded upstream research copy | 24 | 0.53 |

保留：当前源码、配置、测试与构建脚本、生产 EXE/DLL、依赖、许可证、任务说明和 JSON 验证摘要。
shell-state.json 等注册表恢复记录及关联维护状态保留；未修改注册表、未结束用户进程。
所有清理前已跟踪文件均经过 SHA256 前后比较，内容未变。随后仅有意更新 .gitignore，排除两个被占用的旧 DLL。

未删除：portable_config/windows/media-shell-v6.dll 和 media-shell-v9.dll。提升权限后仍拒绝删除，保留并忽略，不强制解除系统占用。
这些旧 DLL 不是当前 shell-policy.json 指定的 v10 提供程序。

截图/日志等已删除，旧任务文档中的截图路径仅作为历史记录，不保证仍存在。
本次未暂存、提交或执行无关功能测试。
