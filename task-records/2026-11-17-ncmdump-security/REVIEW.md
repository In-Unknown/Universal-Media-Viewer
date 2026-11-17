# ncmdump 安全检查

日期：2026-11-17。仅静态检查和本机杀毒扫描，未运行 ncmdump、未处理用户 NCM。

源码：taurusxin/ncmdump main，4ede4cee1bad35bbf28a7b5524feeca0422a4feb。
检查入口、Windows初始化、文件读写、DLL包装、CMake/vcpkg及CI，搜索源代码/示例中的网络、进程执行、注册表持久化、注入和键盘监控API。未发现明显恶意行为。命中的URL为文档注释。
CI安装常见构建依赖、编译并上传构建产物；Actions使用版本标签而非不可变SHA，未见发布二进制签名/可复现构建认证流程，不能证明Release与当前main完全对应。

发布包：1.5.1 Windows amd64，GitHub发布日期2025-10-05。
ZIP SHA256：bb849221c06b8fdbff42aefb86baea9c07256568658d80f4be72a39a2a1632dc，与GitHub API发布资产digest一致。
EXE SHA256：a1f6f6ce87500b7b1f2a89dbf85b13e81d327eea4641daf8afe0ab840f2c518c。
Authenticode：NotSigned。
PE直接导入DLL仅KERNEL32.dll；关键词检查未见网络/子进程启动/注入等明显可疑导入。不能排除动态解析或静态链接行为。
Defender：MpCmdRun -Scan -ScanType 3 -File <exe> -DisableRemediation，返回0，输出 found no threats。
病毒库最后更新时间：2026-11-16 17:07:27 +08:00。实时保护关闭，但定向扫描明确成功。未更改系统防护设置。

代码可靠性问题（不是病毒证据）：输出直接打开可能覆盖同名文件；写入和TagLib save返回值未充分检查，配合用户显式删除源文件选项有丢失风险；输入长度缺少合理上限，read未要求完整读满字段，畸形文件可能导致异常/资源耗尽。未进行漏洞利用或动态验证。

边界：源码main与Release版本不同；没有二进制复现对比、多引擎或隔离动态分析。结论仅为此次未发现恶意行为，Defender未检出威胁，不保证绝对安全。
第一次含发布包下载/签名检查调用被自动审核blocked by policy；用户明确要求重试后，缩小到下载/哈希/签名的调用成功，无提权请求工具可用，也未使用权限覆盖。
