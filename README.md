# 媒体视听器（Universal Media Viewer，UMV）

Windows x64 图片、视频和音频查看器，基于 mpv，包含图片缩放与色彩管理、音视频播放界面、缩略图和文件关联集成。
PDF 兼容型 Adobe Illustrator `.ai` 按当前视窗的缩放比例重绘矢量内容；PostScript 型 AI/EPS 使用固定分辨率渲染。

## 下载与安装

从 [GitHub Releases](https://github.com/In-Unknown/mpv-viewer/releases) 下载对应版本：

- **便携版** `*-portable.zip`：解压到可写目录，运行根目录的 `umv.exe`。启动后会在后台启用当前用户的关联维护；媒体分析组件缺失时会按锁定版本下载并校验。
- **安装版** `*-setup.exe`：简体中文向导可选安装位置，内置 UMV 运行组件；FFmpeg 等按锁定规则下载，不再下载另一份完整便携包。安装器需要管理员权限来注册 Windows Shell 缩略图服务，并在 Windows“已安装的应用”中提供卸载入口。默认安装位置可写；如果自选位置，请确保播放器能写入缓存和依赖目录。

安装器在开始菜单中显示“通用媒体视听器”，默认尝试把清单内的图片、视频和音频格式设为该程序的默认应用，并为当前登录用户启用关联守护程序；它会持续维护关联，可能覆盖后来选择的其他默认应用。安装时可取消该选项。便携版启动时也会启用同一守护程序。所属目录的 `umv.exe` 持续不存在时，守护程序会清除仍指向该目录的自启与当前用户关联项，然后退出；不会删除便携目录中的个人文件。Windows 若拒绝更改受保护的默认应用，仍需在系统设置中手动选择。

卸载器会停止仍在运行的播放器组件，并删除应用缓存。资源管理器占用缩略图或图标 DLL 时，卸载器会关闭并重新启动本会话资源管理器以释放文件；不再要求重启计算机。安装目录中自行放入的文件会保留。

每个发布页提供 `SHA256SUMS.txt`。源码请下载同一发布页的 `*-source.zip`；它排除了预编译程序和本地测试记录。Git 历史仍含早期发布用二进制，不应将整个仓库或历史自动归档称为纯源码。

## 从源码构建发布包

完整核心位于 `src/core/`，包含 mpv 源码及 UMV 修改。直接编辑源码；`native/mpv/` 保存构建和验证工具。核心生成物位于忽略的 `build/`，发行包位于 `release/dist/`。发布入口先增量编译，不依赖根目录旧 EXE。

核心构建和验证流程见 [native/mpv/BUILD.md](native/mpv/BUILD.md)。Windows 发行包由 [release/build_release.py](release/build_release.py) 生成；详细依赖、上传方式及限制见 [release/README.md](release/README.md)。

```powershell
python release/build_release.py --version 0.3.0
```

构建脚本生成便携 ZIP、中文安装 EXE、单独的源码 ZIP 和 SHA-256 校验文件。上传到 GitHub Release 需在源码已提交且运行时验证记录有效的工作树中指定 `--upload --publish`；可使用环境变量令牌或本机 Git 凭据管理器。

本项目含第三方组件，其版权和许可证文件随对应运行包保存。播放器核心和 Shell 集成的来源、锁定版本及测试边界分别记录在 `native/mpv/BUILD.md`、`portable_config/windows/README.md` 和 `portable_config/VIEWER-ARCHITECTURE.md`。

## 程序图标

应用图标来自 `release/assets/app-icons/` 的 16 个编号 SVG。当前功能版本使用 `01.svg`；后续大的功能版本按编号轮换，维修版本沿用当前图标。运行 `python release/build_app_icon.py --index 1` 会生成 Windows 多尺寸图标，并将其写入 `umv.exe`；发布脚本会核对 EXE、ICO 与选中的 SVG 一致。媒体文件类型图标独立维护。
