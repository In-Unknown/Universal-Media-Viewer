# 媒体视听器 · Universal Media Viewer（UMV）

UMV 是一款 Windows x64 看图、看视频和听音乐的软件。用滚轮放大图片，在视频进度条上定位画面，或在听歌时搜索播放列表。

## 下载与安装

| Windows x64 · v0.3.3 | 如何开始 |
| --- | --- |
| **[下载安装版（EXE）][setup]** | 运行中文向导，选择安装位置。安装完成后从开始菜单打开「通用媒体视听器」，或直接双击已关联的媒体文件。 |
| **[下载便携版（ZIP）][portable]** | 将整个压缩包解压到自己有写入权限的文件夹，再运行里面的 `umv.exe`。 |

[查看最新版本][latest] · [v0.3.3 更新说明][release] · [下载 SHA-256 校验文件][sums]

安装版需要管理员权限来注册资源管理器缩略图服务。想沿用原来的默认播放器，可以在向导中取消文件关联维护；便携版首次启动也会启用关联维护。若 Windows 提示选择默认应用，可在「设置 → 应用 → 默认应用」中选择 UMV。

安装版和便携版均关闭 Windows 的“新安装的应用也能打开这种文件”提醒，作用于本机所有用户和文件类型。便携版首次设置需要管理员授权。卸载最后一份 UMV，或删除最后一份便携版的 `umv.exe` 后，系统自动恢复先前的提醒设置。

## 看图、看视频、听音乐

### 图片：放大细节，对照前后两张

在图片上滚动鼠标滚轮缩放，按住左键拖动画面。按 `1` 切到原始像素大小，适合检查纹理和文字；按 `←`、`→` 切换上一张、下一张。底栏可以看到格式、尺寸和当前序号。

![UMV 图片窗口显示一张等高线地图，底栏列出 PNG 格式和图像尺寸](.docs/screenshots/image-view.webp)

### 视频：控制进度和播放速度

将鼠标移到窗口底部可以看到播放控件。点击时间轴跳到指定位置，按空格暂停或继续，双击画面切换全屏。鼠标停在倍率数字上时，滚动滚轮可调速，悬浮提示可查看当前倍率对应的视频帧率和音频采样率。

![UMV 播放行星演示短片，底部显示进度、播放按钮和倍率控件](.docs/screenshots/video-playback.webp)

### 音乐：在播放列表里找歌

点击底栏的播放列表按钮，抽屉会定位到正在播放的曲目。点击搜索框输入歌名可以筛选列表；点击一行切歌，空格控制暂停和继续。图中是自制演示专辑 *Tidal Studies*。

![UMV 音频界面，左侧显示专辑封面，右侧打开可搜索的四首曲目列表](.docs/screenshots/audio-playlist.webp)

## 进阶用法

### 连续浏览多个文件夹

右键打开 **展平文件列表**，选择 **从当前展平** 或 **从父目录展平**。前者从当前文件夹开始，后者还能包含同级文件夹。UMV 先列本层文件，再依次深入子文件夹。切换范围后，当前图片或播放位置会保留；关闭展平即可回到当前文件夹的列表。

### 查看文件信息和音频频谱

按 `I` 打开详细信息；点击其中的本地文件路径，可以在资源管理器中定位该文件。播放音频或带音轨的视频时，将鼠标放在频谱上滚动，可以改变中线两侧的时间范围。下图显示播放位置前后各 3 秒。放大到极限时，整幅图的横向范围是一个源音频采样周期，48 kHz 音轨约为 20.8 微秒。

![视频详情中频谱区域的局部截图，白线表示播放位置，两端标有负三秒和正三秒](.docs/screenshots/video-spectrum.webp)

### 查看大图与矢量图

检查长图时，可以先平移到目标位置，再按 `1` 查看原始像素。SVG 和带 PDF 兼容内容的 Illustrator `.ai` 文件会随缩放重新绘制可见区域。PostScript 型 AI/EPS 采用固定分辨率渲染，极端放大时可见像素。

<details>
<summary>更多操作、依赖与卸载</summary>

- `F11` 切换全屏，`Ctrl+W` 关闭窗口。按 `/` 打开命令行，输入 `help` 查看命令。
- 便携版内含 FFmpeg 和 ffprobe。v0.3.3 安装向导在安装期间下载或复用 FFmpeg 和 ffprobe，校验 SHA-256，并显示请求地址、HTTP 状态和下载进度。
- 文件关联维护可能覆盖后来为受管格式选择的默认应用。便携版删除主程序后，守护程序会清理仍归该目录所有的关联与自启项。
- 安装版可从 Windows「已安装的应用」中卸载。缩略图组件被占用时，卸载器会重启资源管理器来释放文件。

</details>

## 源码结构与构建

开发与回测请参阅[正常功能与回归检查表](.docs/functional-baseline.md)，其中列出了各入口的操作、通过条件和最近一次验证记录。

UMV 基于 mpv。播放器核心和 UMV 对核心的修改都在仓库中，窗口集成、界面脚本与发布工具分别维护。

| 位置 | 从这里可以找到 |
| --- | --- |
| [`src/core/`](src/core/) | mpv 核心源码，以及 UMV 的播放调度、界面合成和窗口适配。 |
| [`portable_config/`](portable_config/) | 图片、视频和音频界面，Lua 脚本、着色器及快捷键。[查看界面架构](portable_config/VIEWER-ARCHITECTURE.md) |
| [`portable_config/windows/`](portable_config/windows/README.md) | 缩略图、文件关联与 Windows Shell 集成。 |
| [`native/mpv/`](native/mpv/BUILD.md) | 核心构建环境、依赖版本和运行时验证流程。 |
| [`release/`](release/README.md) | 打包脚本、安装向导、程序图标和发布流程。 |

可以克隆仓库，或下载 [v0.3.3 源码包][source]。在 Windows 构建机上按[核心构建指南](native/mpv/BUILD.md)和[发布指南](release/README.md)准备依赖后，从仓库根目录运行：

```powershell
python release/build_release.py --version 0.3.3
```

构建中间产物在 `build/`。最终的便携 ZIP、安装 EXE、源码 ZIP 和 `SHA256SUMS.txt` 在 `release/dist/`。发布脚本支持将已验证的产物上传到 GitHub Releases。程序图标的 SVG 源文件及版本轮换规则见[发布指南](release/README.md)。核心与随附第三方组件的版权及许可证保存在对应源码或运行包内。

[setup]: https://github.com/In-Unknown/mpv-viewer/releases/download/v0.3.3/umv-0.3.3-windows-x64-setup.exe
[portable]: https://github.com/In-Unknown/mpv-viewer/releases/download/v0.3.3/umv-0.3.3-windows-x64-portable.zip
[latest]: https://github.com/In-Unknown/mpv-viewer/releases/latest
[release]: https://github.com/In-Unknown/mpv-viewer/releases/tag/v0.3.3
[sums]: https://github.com/In-Unknown/mpv-viewer/releases/download/v0.3.3/SHA256SUMS.txt
[source]: https://github.com/In-Unknown/mpv-viewer/releases/download/v0.3.3/umv-0.3.3-source.zip
