# Windows 发布包

## 发布一个版本

在 Windows 构建机的仓库根目录、`main` 分支中运行。需要 Python 3.11 或更新版本、下文所列构建工具以及有推送和 Releases 写权限的 GitHub 凭据。

~~~powershell
python release/publish.py patch -m "fix(cleanup): 避免定期清理抢占窗口焦点"
~~~

| 参数 | 从 0.3.4 开始时 | 程序图标 |
| --- | --- | --- |
| `patch` | 0.3.5 | 沿用 |
| `minor` | 0.4.0 | 沿用 |
| `major` | 1.0.0 | 轮换 |

按用户可见的变化选择级别。修复缺陷选 patch；同时调整内部发布工具仍可随这次修复一起交付。通常使用上面三种正式发布。更小的试用更新可以把类型选为 `beta`，例如 0.4.0 → 0.4.1beta。再用 `alpha`、`gamma` 依次晋级，或用 `stable` 提前转正；gamma 之后只能转为同一数字版本的正式版。GitHub 将试用版标为 Pre-release，首页和 Latest 继续指向上一正式版。试用和转正沿用同一图标。

命令把当前未忽略的改动与版本号、README 下载链接、图标一起提交。提交信息也用于 Release 说明。同一套构建先部署到本机，再推送主线和标签，验证 GitHub 上的四个附件后发表正式 Release。远端附件和本机便携包的 SHA-256 均匹配才清理本次发布目录。中断后运行 `python release/publish.py --resume`，复用原版本、提交和已验证的同名附件。进度保存在忽略跟踪的 `release/dist/`。

只发布包、不替换本机安装时使用 `--no-deploy`。需要指定版本（例如从预览版直接发布后续正式版）时使用 `--version`：

```powershell
python release/publish.py --version 0.3.7 --no-deploy -m "fix(menu): 修复右键菜单同步与窄窗口布局"
```

此模式保留当前本机安装及新版本下载包。中断后仍使用 `--resume`，继续沿用原先保存的部署选择。

发布入口先从 `src/core/` 增量编译核心，源码或产物改变时重新验证，再从 `build/runtime/` 打包。其他原生辅助组件的改动仍需运行各自构建脚本。`--existing-package` 只用于部署已构建且校验通过的包。

程序图标由 `release/assets/app-icons/current.json` 记录。首次从 0.x 升到 1.0.0 时会从 01 换到 02，之后每次 major 按编号选下一份 SVG，末尾回到 01。安装向导、快捷方式和程序 EXE 使用同一个图标。日常 UI 开发使用 `python release/run_dev.py`。确认后需要更新本机安装版时，再运行 `python release/deploy_local.py`，默认版本取自 `release/VERSION`。

`build_release.py` 从当前工作树生成三个互不混淆的文件：

- `*-portable.zip`：可直接解压运行的完整 Windows x64 目录。根目录的 `umv.exe` 是入口。启动后异步启用当前用户的关联守护程序并登记登录自启；删除该 `umv.exe` 后，守护程序会撤销仍由该目录拥有的自启和用户关联，再自行退出。随包携带经过 `media-tools.json` SHA-256 校验的 FFmpeg/ffprobe；播放器启动时仅检查工具是否可用；重新完整解压便携包可恢复缺失的文件。
- `*-setup.exe`：可选择安装目录的向导，直接内置 UMV 本身及尚无独立锁定下载包的运行组件，不从 GitHub 再下载完整便携包。安装向导在写入应用前准备 FFmpeg 和 ffprobe。已有组件校验通过即可复用；新下载让 GitHub 直链、API 和加速源并行测速 30 秒。检测到带宽竞争时，逐源独占测速 5 秒；按剩余字节与实测速率淘汰预计还需超过 5 分钟的源，由最快的合格源继续下载。向导显示请求地址、HTTP 状态、速度、下载量、校验阶段和失败原因，详情可在安装日志中查看。验证后的文件由 Inno Setup 安装和卸载。播放器打开媒体时不会下载组件。安装器提权注册 Shell COM 服务，再以原始登录用户身份设置和验证默认应用，并默认启用登录后的关联守护程序。守护程序会持续维护清单内的图片、视频和音频关联，可能覆盖后来在其他程序中作出的默认应用选择；安装时可取消勾选。若 Windows 拒绝受保护的默认应用变更，用户仍需在系统“默认应用”中选择。Windows“已安装的应用”提供卸载入口。自选路径应允许当前用户写入缓存和媒体工具目录。
- 安装和卸载向导固定使用简体中文。语言文件来自 Inno Setup 官方 `jrsoftware/issrc` 仓库的 `Files/Languages/ChineseSimplified.isl`（提交 `120f38ddd480`，SHA-256 `e0b0b350e2245f3c5e65586dfe43d574f6e7f06f2261149aba284954b3fc9a8d`），随发布源码保存，不依赖构建机另外安装语言包。
- `*-source.zip`：源码、构建脚本、配置、测试与源素材，不含 EXE、DLL、对象文件或本地测试记录。它是发布页应标注为“源码”的文件，不能把便携包误称为源码。

卸载器先停止本安装的播放器和关联守护，恢复 Shell 注册，再处理安装清单中的占用文件，以及运行期间生成的缓存、播放记录和状态文件。遇到文件锁时，它会暂时关闭当前会话的资源管理器，释放持有相关模块的缩略图宿主，重试并确认文件已删除后恢复桌面。其他程序仍持锁或权限不足时，交互卸载会显示具体失败步骤并允许重试。

安装和修复会将 `media-formats.json` 中的图片、视频和音频扩展名合并到当前用户附件管理器的 `LowRiskFileTypes`，解决 Internet 来源媒体双击时的安全警告。该 Windows 规则按扩展名生效，也影响当前用户用其他应用打开同扩展名文件，包括 `.ts`、`.img` 等有其他用途的后缀。原有列表及安装值记录在 `shell-state.json`，卸载按原值恢复。现有 Windows `UserChoice` 不为此迁移。当前电脑的合成 JPG、MP4、WAV、MPEG-TS Shell 打开测试通过，附件管理器 API 对 192 个受管格式全部返回允许，对 EXE、PS1、CMD 对照仍返回需要提示。`FTA_OpenIsSafe` 曾实测不能消除这个弹窗，相关试验设置已撤销。

资源管理器会缓存附件策略。安装、修复和卸载通过 `WM_SETTINGCHANGE("Policy")` 广播刷新，同一资源管理器进程的合成扩展名对照已验证从弹窗变为直接打开。此前本机仅更新注册表后仍有警告，重启资源管理器后用户确认原文件恢复正常。既有安装可运行 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File portable_config/windows/install-shell.ps1 -MediaOpenPolicyOnly` 完成当前用户的策略修复及缓存通知。

每个包内的 `RELEASE-MANIFEST.json` 记录基准提交、工作树是否干净、文件大小和 SHA-256。发布目录另有 `SHA256SUMS.txt`。生成目录 `release/dist/` 已被 Git 忽略。

AI/EPS 的 Ghostscript 运行时按 `document-codecs/runtime.json` 逐文件校验并完整打包，包含渲染所需的 `.ps` 程序文件；缺文件或哈希不符会使构建失败。带 PDF 兼容内容的 AI 由 MuPDF 按缩放级别重绘视窗块，PostScript AI/EPS 仍按固定 144 DPI 渲染；只含 Illustrator 私有数据的文件不能宣称兼容。
矢量瓦片缓存以连接代次隔离切换前后的 GPU 槽位；信息栏显示 AI 画板 pt 尺寸、具有明确内在尺寸的 SVG 的 CSS px 尺寸，不把虚拟瓦片宽高标作像素分辨率。

## 构建

在仓库根目录运行：

```powershell
python release/build_release.py --version 1.0.0
```

构建前需安装 Inno Setup 6，例如 `winget install --id JRSoftware.InnoSetup -e`。脚本只读取经过 Git 跟踪的项目文件、`build/runtime/` 的运行时 DLL 和经过哈希校验的媒体工具；不会打包 `portable_config/cache/`、个人播放记录、测试输出或 `task-records/`。缺少媒体工具时先运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File portable_config/windows/ensure-media-tools.ps1
```

版本、当前提交和哈希记录在包内。正式上传前按 `native/mpv/BUILD.md` 重新构建、运行验证和部署原生运行时，再提交全部源码改动（核心运行时不纳入 Git）；上传门槛会核对当前 EXE、DLL 与验证记录。发布脚本拒绝从未提交的工作树或未经验证的运行时上传。重建已有文件需加 `--force`。

## 上传 GitHub Release

上传成功后脚本记录 GitHub 返回的资产 SHA-256。本机从同一便携包完成替换、注册并启动后，自动删除本地便携 ZIP、安装 EXE、源码 ZIP 和内容仍匹配的校验文件。已部署的同一构建在上传完成后也会执行清理。仅本地修复或同版本号但哈希不同的包继续保留。

先上传时，随后运行 `python release/deploy_local.py --version <版本号> --existing-package` 部署刚上传的包。使用自定义输出目录时，两步传入相同的 `--output`。

使用具有该仓库 Releases 写入权限的 `GITHUB_TOKEN`、`GH_TOKEN`，或已经授权的本机 Git 凭据管理器，然后运行：

```powershell
python release/build_release.py --version 1.0.0 --upload
```

默认创建草稿发布并上传两个 Windows 包、源码包和校验文件。明确要公开时加 `--publish`。可用 `--tag` 和 `--repo owner/name` 指定目标；同名且哈希相同的附件会复用，哈希不同的会保留并报错。上传要求当前编译结果与完整验证记录一致；若临时构建目录已经清理，可核对 `deploy-runtime.py` 在验证通过后保存的活动部署记录及所有已安装文件哈希。

## 源码边界

Git 历史仍包含早期提交的运行时二进制。`.gitattributes` 为 Git 归档排除了已编译文件和本地需求记录；发布页应使用本脚本生成并校验的 `*-source.zip` 作为**源码包**，不要依赖托管平台自动生成的压缩包是否遵守归档属性。源码包保留构建脚本与锁定版本记录，但完整重建还依赖文档列出的上游工具链和第三方发行文件；`native/mpv/BUILD.md` 说明播放器核心的构建与验证步骤。不能把它宣称为完整离线可重建源码。

## UI 开发预览

```powershell
python release/run_dev.py
python release/run_dev.py --preview-update "合成样例.png"
```

开发入口复用 `build/runtime/umv.exe`，直接加载源码目录中的 Lua、SVG 和配置；编辑后关闭并重新启动开发窗口即可生效，不需要编译、打包或部署。更新按钮预览只显示控件和点击反馈，不下载安装新版。开发窗口不启动文件关联维护；本机已安装版本继续保持原样。

如果修改了 C/C++ 或其他原生辅助程序，先单独编译对应组件。菜单组件使用 `python native/menu/build.py`；它按源码摘要生成独立 DLL，开发入口自动选用，不覆盖其他窗口已经加载的 DLL。核心编译输出可通过 `--executable build/native/core-scene-build-runtime/mpv.exe` 运行。首次使用且没有核心二进制时才需要先构建一次。原生核心修改后的验收仍应覆盖受影响功能。

UI 调整先做开发预览和必要回归，用户确认效果并要求部署或发布后，再执行完整发布流程。

## 核心直接开发

完整核心源码纳入 `src/core/`；核心 EXE/DLL 只在忽略的 `build/` 和发布包。打包核对当前源码与编译清单一致。`deploy-runtime.py` 仅暂存到 `build/runtime/`，不再修改源码配置或安装目录。

## 客户端更新

两种发行包都携带独立的 `umv-updater.exe`。每次窗口启动异步调用 `--check <安装目录>`，复用 15 分钟内的成功结果；菜单“检查更新”使用 `--check-fresh`。返回 JSON 包含 `status`、`current_version`、`latest_version`、`package_kind`、`download_url`、`release_url`、`sha256` 和 `bytes`。公开 Release 查询无需 Git、账号或令牌。只选择正式版本中同架构、同发行类型的附件，不将较新的本机版本降级。

点击更新调用 `--update <安装目录>`，复制独立程序到唯一的 `%TEMP%\umv-update-*` 目录，保留原权限的接管进程，再按需要请求系统提权。工作进程重新检查发布信息并下载完整包、校验 SHA-256；完成后关闭本安装的进程，建立恢复副本，调用原卸载入口并清理残留。便携版解压、注册并恢复关联维护选项；安装版以静默参数和 `INSTALLATION.ini` 中的选项重装。目录名为 `umv-<版本>` 时，安装到同父目录的 `umv-<新版>` 并删除旧目录；固定或自定义目录保持原路径。已有新版目标目录时在下载和卸载前停止，避免覆盖。保存选项中的路径单独更新，勾选、语言和程序组保留。恢复记录保存新旧路径，接管进程从实际目标启动，并将原安装的桌面、开始菜单及固定快捷方式改为新路径。使用恢复副本中的媒体工具作为安装器的校验复用源。成功后由原权限的接管进程启动新版，等待更新进程退出后清理临时文件。失败时恢复副本、已下载文件和日志留在临时目录。由本仓库部署的本机安装另含不打包的 `LOCAL-DEPLOYMENT.json`，让更新器同步 `release/local-deployment.json` 的实际路径、版本及包校验值；旧组件覆盖记录随完整更新清除。

安装类型由 `INSTALLATION.json` 标识。安装器在安装完成时保存路径、语言、程序组、图标和任务选项。新增安装选项时同步扩充保存字段和更新回归测试。客户端正常更新会清空旧版设置、播放记录和缓存，仅恢复安装选择。

更新程序使用 Windows 自带 .NET Framework 编译器构建，输出在 `build/runtime/`，统一打包入口自动编译。开发验证运行 `python native/updater/test_updater.py`；测试使用合成发布数据和独立 Inno AppId，不修改实际媒体关联。
