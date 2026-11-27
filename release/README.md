# Windows 发布包

程序图标按 `release/assets/app-icons/` 的编号 SVG 轮换：当前功能版本使用 `01.svg`，维修版本沿用。`build_app_icon.py` 生成多尺寸 ICO 并更新 `umv.exe` 图标资源；安装向导和开始菜单快捷方式使用同一 ICO。发布前会核对这三者与选中 SVG 的一致性。

`build_release.py` 从当前工作树生成三个互不混淆的文件：

- `*-portable.zip`：可直接解压运行的完整 Windows x64 目录。根目录的 `umv.exe` 是入口。启动后异步启用当前用户的关联守护程序并登记登录自启；删除该 `umv.exe` 后，守护程序会撤销仍由该目录拥有的自启和用户关联，再自行退出。随包携带经过 `media-tools.json` SHA-256 校验的 FFmpeg/ffprobe；启动脚本仍会检查它们，缺失时按锁定版本下载、校验并安装。
- `*-setup.exe`：小型联网安装向导，可选择安装目录。安装时从同版本 GitHub Release 下载便携运行包，并按构建时固定的 SHA-256 校验后解压；因此安装需要网络，下载量接近便携包大小。安装器只内嵌安装逻辑和图标，不内嵌 FFmpeg 等大型运行时。安装器提权注册 Shell COM 服务，再以原始登录用户身份设置和验证默认应用，并默认启用登录后的关联守护程序。守护程序会持续维护清单内的图片、视频和音频关联，可能覆盖后来在其他程序中作出的默认应用选择；安装时可取消勾选。若 Windows 拒绝受保护的默认应用变更，用户仍需在系统“默认应用”中选择。Windows“已安装的应用”提供卸载入口。自选路径应允许当前用户写入缓存和媒体工具目录。
- 安装和卸载向导固定使用简体中文。语言文件来自 Inno Setup 官方 `jrsoftware/issrc` 仓库的 `Files/Languages/ChineseSimplified.isl`（提交 `120f38ddd480`，SHA-256 `e0b0b350e2245f3c5e65586dfe43d574f6e7f06f2261149aba284954b3fc9a8d`），随发布源码保存，不依赖构建机另外安装语言包。
- `*-source.zip`：源码、构建脚本、配置、测试与源素材，不含 EXE、DLL、对象文件或本地测试记录。它是发布页应标注为“源码”的文件，不能把便携包误称为源码。

卸载时先停用关联守护程序并停止安装目录内的播放器进程，再恢复本安装拥有的 Shell 注册值；之后关闭本会话资源管理器以释放被映射的图标或缩略图 DLL，卸载结束时重新启动资源管理器。安装器不再安排“重启计算机后删除”。安装器删除应用缓存与播放续看数据，不删除安装目录中用户自行放入的其他文件。

Windows 集成注册错误会写入安装目录 `portable_config/cache/installer/registration-error.log`；旧图标缓存的个别修复失败只记录警告，不使文件关联安装失败。

每个包内的 `RELEASE-MANIFEST.json` 记录基准提交、工作树是否干净、文件大小和 SHA-256。发布目录另有 `SHA256SUMS.txt`。生成目录 `release/dist/` 已被 Git 忽略。

AI/EPS 的 Ghostscript 运行时按 `document-codecs/runtime.json` 逐文件校验并完整打包，包含渲染所需的 `.ps` 程序文件；缺文件或哈希不符会使构建失败。带 PDF 兼容内容的 AI 由 MuPDF 按缩放级别重绘视窗块，PostScript AI/EPS 仍按固定 144 DPI 渲染；只含 Illustrator 私有数据的文件不能宣称兼容。
矢量瓦片缓存以连接代次隔离切换前后的 GPU 槽位；信息栏显示 AI 画板 pt 尺寸、具有明确内在尺寸的 SVG 的 CSS px 尺寸，不把虚拟瓦片宽高标作像素分辨率。

## 构建

在仓库根目录运行：

```powershell
python release/build_release.py --version 1.0.0
```

构建前需安装 Inno Setup 6，例如 `winget install --id JRSoftware.InnoSetup -e`。脚本只读取经过 Git 跟踪的项目文件、根目录的运行时 DLL 和经过哈希校验的媒体工具；不会打包 `portable_config/cache/`、个人播放记录、测试输出或 `task-records/`。缺少媒体工具时先运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File portable_config/windows/ensure-media-tools.ps1
```

版本、当前提交和哈希记录在包内。正式上传前按 `native/mpv/BUILD.md` 重新构建、运行验证和部署原生运行时，再提交全部源码及运行时改动；上传门槛会核对当前 EXE、DLL 与验证记录。发布脚本拒绝从未提交的工作树或未经验证的运行时上传。重建已有文件需加 `--force`。

## 上传 GitHub Release

使用具有该仓库 Releases 写入权限的 `GITHUB_TOKEN`、`GH_TOKEN`，或已经授权的本机 Git 凭据管理器，然后运行：

```powershell
python release/build_release.py --version 1.0.0 --upload
```

默认创建草稿发布并上传两个 Windows 包、源码包和校验文件。明确要公开时加 `--publish`。可用 `--tag` 和 `--repo owner/name` 指定目标；已存在同名资产时脚本会拒绝覆盖。上传要求当前编译结果与完整验证记录一致；若临时构建目录已经清理，可核对 `deploy-runtime.py` 在验证通过后保存的活动部署记录及所有已安装文件哈希。

## 源码边界

Git 历史仍包含早期提交的运行时二进制。`.gitattributes` 为 Git 归档排除了已编译文件和本地需求记录；发布页应使用本脚本生成并校验的 `*-source.zip` 作为**源码包**，不要依赖托管平台自动生成的压缩包是否遵守归档属性。源码包保留构建脚本与锁定版本记录，但完整重建还依赖文档列出的上游工具链和第三方发行文件；`native/mpv/BUILD.md` 说明播放器核心的构建与验证步骤。不能把它宣称为完整离线可重建源码。
