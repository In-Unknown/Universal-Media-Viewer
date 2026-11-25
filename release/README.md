# Windows 发布包

`build_release.py` 从当前工作树生成三个互不混淆的文件：

- `*-portable.zip`：可直接解压运行的完整 Windows x64 目录。根目录的 `mpv.exe` 是入口。随包携带经过 `media-tools.json` SHA-256 校验的 FFmpeg/ffprobe；启动脚本仍会检查它们，缺失时按锁定版本下载、校验并安装。
- `*-setup.exe`：Inno Setup 安装向导，可选择安装目录；默认使用当前用户可写的 LocalAppData 路径，因为播放器会写入缓存和在依赖缺失时下载。安装器需要管理员权限注册 Shell COM 服务。安装后运行现有的 `install-shell.ps1` 注册应用、文件类型、缩略图，Windows“已安装的应用”提供卸载入口。卸载前调用现有的 `-Restore` 脚本恢复仍由此安装拥有的注册表值。修改受 Windows 保护的默认应用选择仍需通过系统界面。自选路径也应允许当前用户写入缓存和媒体工具目录。
- 安装和卸载向导固定使用简体中文。语言文件来自 Inno Setup 官方 `jrsoftware/issrc` 仓库的 `Files/Languages/ChineseSimplified.isl`（提交 `120f38ddd480`，SHA-256 `e0b0b350e2245f3c5e65586dfe43d574f6e7f06f2261149aba284954b3fc9a8d`），随发布源码保存，不依赖构建机另外安装语言包。
- `*-source.zip`：源码、构建脚本、配置、测试与源素材，不含 EXE、DLL、对象文件或本地测试记录。它是发布页应标注为“源码”的文件，不能把便携包误称为源码。

每个包内的 `RELEASE-MANIFEST.json` 记录基准提交、工作树是否干净、文件大小和 SHA-256。发布目录另有 `SHA256SUMS.txt`。生成目录 `release/dist/` 已被 Git 忽略。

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
