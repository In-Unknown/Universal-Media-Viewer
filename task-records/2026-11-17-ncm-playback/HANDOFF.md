# NCM 与格式关联交付记录

2026-11-17，当前系统 Windows 10 Pro 22H2 / 19045.6466。

- NCM 通过统一媒体源接口按需解密为可随机读取的 MP3/FLAC 资源；实际音频不落盘。
- 原路径保留用于列表、旁置歌词、信息页和文件操作；解码器使用解析后的 input。
- 播放、拖动进度、封面、歌词、频谱、文件信息、Shell 小图标与大缩略图、音频任务栏合组均验证。
- 默认格式维护覆盖 127 项：39 图片、54 视频、34 音频。
- 维护器当前已运行且已登记当前用户登录启动。使用本地固定版 PS-SFTA 后端；无 UI 自动操作。
- 后端校验源码 SHA-256，并验证 AssocQueryStringW 的实际 Shell 打开程序。
- 原网易云 NCM UserChoice 备份已删除；新的默认选择修复不创建 UserChoice 备份。
- 新版后端候选及取舍见 ASSOCIATION-RESEARCH.md；候选未直接部署。

## 最后验证

`verification/source-report.json`：独立解密参考、MP3/FLAC 元数据、随机/并发范围
读取、PCM seek 相等、损坏输入、源文件 SHA-256 不变。

`verification/player-report.json`：全部通过。最后一次本机测量中，NCM 冷启动
音频参数就绪约 255 ms，热加载约 154 ms；参考 MP3 约 156 ms。
冷启动信息页频谱约 329 ms。这不是声卡实际出声延迟，也不保证所有机器同值。

`verification/shell-integration-report.json`：实际图标和缩略图通过；NCM 的
Shell 命令为本工作区 mpv；NCM 与 MP3 的 Audio AppUserModelID 相同。

`verification/association-report.json` 与 `association-effective.json`：127 项
实际 Shell 默认全部指向 mpv；NCM 默认被注入错误后恢复（包含注入脚本开销约
3.73 秒）；图片图标、视频缩略图、音频分类均自动恢复；真实 ShellExecute 打开
工作区 mpv。空闲检查未出现忙循环，最终 status.ok=true。

## 本轮修复的接入问题

原生进程启动 Windows PowerShell 时可继承 PowerShell 7 的模块搜索路径，导致
Get-FileHash 无法加载。包装脚本现在显式从所用解释器的 PSHOME 导入系统模块。
后端运行后刷新本进程关联缓存再验证。测试不再要求 UserChoice 必须存在：
Windows 可以移除该项后正确解析到 Classes 注册，最终以实际打开程序为准。

## 维护入口

- 设计与扩展：portable_config/MEDIA-SOURCES.md。
- 支持格式：portable_config/windows/media-formats.json（sync-formats.py 生成）。
- 策略：portable_config/windows/shell-policy.json。
- 禁用：install-association-guard.ps1 -Disable。
- 第三方升级：third-party/ps-sfta/INTEGRATION.md 与 stage-association-backend.ps1。
- 状态：%LOCALAPPDATA%/mpv-viewer/association-status.json。
- 后端结果：同目录 association-backend-status.json。

持续失败或十秒内重复出现相同默认覆盖时会暂停该修复，避免与其他软件争写。
不会禁用 Windows 驱动或声称可阻止管理员/系统的一切更改。

测试用完整 MP3 和 MP3/FLAC/NCM 合成样本已从 verification 清理；再次运行测试
时先执行 media-source.py 重新生成参考样本，再执行播放器与 Shell 集成测试。
用户提供的原始 NCM 及同目录歌词未修改。

工作区含大量本任务之前的未提交修改，未做整体提交、回退或清理。
