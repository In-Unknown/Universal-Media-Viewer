# Windows 默认关联后端选型（2026-11-17）

结论：当前 Windows 10 22H2 build 19045.6466 保留已经实测成功的
DanysysTeam/PS-SFTA 1.2.0。新版 Windows 后端优先验证
ComoEstaisAmigos/PS-SFTA；原生 C++ 化可参考 Mozilla 的 WindowsUserChoice。
本次没有把未经本机验证的新候选直接部署成后台常驻组件。

检索包含 `UserChoice hash`、`UserChoiceLatest`、`SFTA Windows`、
`SetUserFTA`、`Windows default file association` 和 `PS-SFTA fork:true`。
以下日期取自提交记录或具体源码历史，不把仓库 updated_at 当作算法维护时间。
GitHub 元数据、README 和重点文件快照保存在同目录 `research/`。
候选 README 中的兼容声明不等于本项目已验证的 Windows 支持范围。

| 仓库 | 已核实的活动 | 许可证与适用性 | 选择 |
|---|---|---|---|
| [ComoEstaisAmigos/PS-SFTA](https://github.com/ComoEstaisAmigos/PS-SFTA) | 2026-10-11 加入 UserChoiceLatest、修正旧哈希；HEAD `7c91519` | 源码内完整 MIT 声明；单文件 PowerShell/C#，2.0.1 | 新版 Windows 首选验证候选 |
| [feiglein74/FTA-Manager](https://github.com/feiglein74/FTA-Manager) | 2026-10-10 静态检查整理；2026-01-21 实现 regini 方案、企业服务 | MIT；PowerShell 模块、可选 C# CLI、Pester 测试 | 企业批量部署备选，播放器用起来较重 |
| [mozilla-firefox/firefox](https://github.com/mozilla-firefox/firefox/blob/main/browser/components/shell/WindowsUserChoice.cpp) | 该文件 2026-10-26 更新为 std::make_unique，属于机械重构 | MPL-2.0；原生 C++ 哈希生成/校验，依赖少量 Mozilla 类型 | 原生实现参考；不是可直接调用的独立 SDK |
| [cssxn/UserChoiceLatestHash](https://github.com/cssxn/UserChoiceLatestHash) | 2026-03-12 修正 salt mapping；2026-05-15 去除旧 UserChoice 回退 | MIT；独立 C++ 计算、验证工具 | 新哈希研究参考，非完整关联管理器 |
| [computerserviceips/PS-SFTA](https://github.com/computerserviceips/PS-SFTA) | 2025-12-05 修正权限、注册表回退和脚本引号；1.3.0 | MIT；批量配置、分组等功能 | 不直接采用：包含重启 Explorer、清除拒绝 ACL、临时复制 PowerShell 等行为 |
| [FairyXH/DefaultAppLocker](https://github.com/FairyXH/DefaultAppLocker) | 2026-07-15 修复；分离 Core/UI/Tests | GPL-3.0；.NET 8，实际写入依赖外部 SetUserFTA.exe | 可参考配置/差异比较设计，不解决底层依赖问题 |
| [DanysysTeam/PS-SFTA](https://github.com/DanysysTeam/PS-SFTA) | 核心最后更新 2022-10-10；`22a3229` | 源码与 README 声明 MIT；体积小、接口简单 | 当前系统实测基线，不宣称支持新版 UserChoiceLatest |
| [naworm/PS-SFTA](https://github.com/naworm/PS-SFTA) | 2026-06-16 仅增加 VLC 示例，之前仍为 2022 原版提交 | 沿用原版来源 | 没有发现更好的核心维护，不选 |
| [DanysysTeam/SFTA](https://github.com/DanysysTeam/SFTA) | 2021-03-11 | MIT；PureBasic + Hash.a | 比 PowerShell 版更老，也不是 C++ SDK |
| [default-username-was-already-taken/set-fileassoc](https://github.com/default-username-was-already-taken/set-fileassoc) | 2020-09-26 | Unlicense；支持不同用户上下文 | 年代更早，不作为升级目标 |

## 两个重点候选

ComoEstaisAmigos 分支实际实现了新版哈希，并非只有 README 更新。
代码识别 HashVersion，读取本机盐值，对现有关联进行哈希自检；遇到未知版本
或自检不匹配会拒绝写入。源码包含原版、cssxn 和分支作者的 MIT 许可声明。
这些设计适合封装为可替换后端。

它仍有明显验证边界：维护历史短，主要依赖作者测试；包含扫描系统 DLL 内部
函数签名的路径，以及未匹配到内部函数时的托管实现；未找到可据以确认多系统
版本覆盖的完整测试矩阵。脚本还提供 Disable-Ucpd，但这不是播放器维护的调用
接口，也不应因后台修复失败而自动调用。更新前应在对应 Windows 版本验证。

FTA-Manager 确有测试文件、C# 源码和企业部署支持。不过已检查的 PowerShell
核心仍使用旧 UserChoice 哈希，未发现 UserChoiceLatest 实现。它的较新重点
是 regini 写入路径和企业部署。不能由“2026 年更新”推导“已支持所有新哈希”。

Mozilla 的当前上游是 mozilla-firefox/firefox。旧 gecko-dev 镜像文件历史较旧，
不能据此判断 Mozilla 停止维护。当前 WindowsUserChoice.cpp 明确描述 Windows 10
UserChoice，并实现哈希校验与 UCPD 检测；没有在这个文件发现 UserChoiceLatest。
最近日期是标准库类型替换，因此也不能当作新版哈希兼容证据。

## 不采用直接追踪 latest 的运行时更新

关联维护分成支持格式策略、事件监听、普通注册项修复、默认关联后端四层。
播放器和 NCM 逻辑不依赖具体第三方实现。部署固定 commit 和 SHA-256 的本地
源码，维护进程不联网下载或执行新版本。更新先下载到候选目录、审查差异与
许可证，然后验证真实 Shell 解析结果和故障恢复，再替换版本清单。

验证必须包括全部受管格式的 AssocQueryStringW 结果、一次实际 NCM Shell 打开、
错误默认的自动恢复、图标/缩略图/分类修复，以及空闲时不循环写入。
“注册表写入成功”不能作为“默认打开已生效”的替代证据。

查询时 araghon007/DefaultApps 与 ShortDevelopment/ShortDev.Windows.DefaultApps
的 GitHub API 返回 404，无法确认当前源码/许可证，不列为可用嵌入依赖。
