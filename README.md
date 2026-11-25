# mpv Viewer

Windows x64 图片、视频和音频查看器，基于 mpv，包含图片缩放与色彩管理、音视频播放界面、缩略图和文件关联集成。

## 下载与安装

从 [GitHub Releases](https://github.com/In-Unknown/mpv-viewer/releases) 下载对应版本：

- **便携版** `*-portable.zip`：解压到可写目录，运行根目录的 `mpv.exe`。无需安装；启动时会检查媒体分析组件，缺失时按锁定版本下载并校验。
- **安装版** `*-setup.exe`：简体中文向导可选安装位置。安装器需要管理员权限来注册 Windows Shell 缩略图服务，并在 Windows“已安装的应用”中提供卸载入口。默认安装位置可写；如果自选位置，请确保播放器能写入缓存和依赖目录。

Windows 对默认应用的用户选择有保护机制。安装器会注册可选应用及支持的格式，不会强行覆盖已有的默认应用选择；需要默认用 mpv Viewer 打开时，请在 Windows 设置中选择。

每个发布页提供 `SHA256SUMS.txt`。源码请下载同一发布页的 `*-source.zip`；它排除了预编译程序和本地测试记录。Git 历史仍含早期发布用二进制，不应将整个仓库或历史自动归档称为纯源码。

## 从源码构建发布包

核心构建和验证流程见 [native/mpv/BUILD.md](native/mpv/BUILD.md)。Windows 发行包由 [release/build_release.py](release/build_release.py) 生成；详细依赖、上传方式及限制见 [release/README.md](release/README.md)。

```powershell
python release/build_release.py --version 0.1.0
```

构建脚本生成便携 ZIP、中文安装 EXE、单独的源码 ZIP 和 SHA-256 校验文件。上传到 GitHub Release 需在源码已提交且运行时验证记录有效的工作树中指定 `--upload --publish`；可使用环境变量令牌或本机 Git 凭据管理器。

本项目含第三方组件，其版权和许可证文件随对应运行包保存。播放器核心和 Shell 集成的来源、锁定版本及测试边界分别记录在 `native/mpv/BUILD.md`、`portable_config/windows/README.md` 和 `portable_config/VIEWER-ARCHITECTURE.md`。
