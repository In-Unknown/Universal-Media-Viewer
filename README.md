# 媒体视听器 · Universal Media Viewer (UMV)

通用媒体视听器（UMV）是一款免费开源、无广告的 Windows 看图软件，也能播放视频和音乐。在资源管理器里双击一份 Photoshop 合成稿、一张 EXR 渲染图、一段录屏或一首歌，都可以用它打开。文件关联覆盖 **192 个扩展名**。

**Windows x64 · v0.3.5**　[English guide](README.en.md) · [更新说明][release] · [SHA-256 校验][sums] · [反馈问题](https://github.com/In-Unknown/Universal-Media-Viewer/issues/new/choose) · [GPL-2.0-or-later](LICENSE)

| **[下载安装版 · EXE][setup]** | **[下载便携版 · ZIP][portable]** |
| --- | --- |
| **日常安装。** 中文向导会复用校验通过的 FFmpeg 和 ffprobe，缺少时联网下载。 | **离线使用。** ZIP 已内置这两个组件，完整解压到可写目录，运行 `umv.exe`。 |
| 默认启用文件关联维护，可在向导里取消。 | 首次运行会登记当前用户的文件关联维护，之后也能从资源管理器双击打开媒体。 |

![UMV 的三个实际窗口：矢量罗盘、行星视频和带专辑封面的音乐播放列表](.docs/screenshots/umv-overview.webp)

[查文件格式](#支持的格式) · [看分层稿与矢量细节](#看图与对稿) · [从任务栏找图](#从任务栏按图找窗口) · [检查录屏声音](#听不清时先看这一段有没有信号) · [调整慢放倍率](#快放与慢放) · [跨文件夹浏览](#在文件夹之间浏览)

<details>
<summary>安装细节、Windows 默认应用与卸载</summary>

安装向导会复用版本匹配的 FFmpeg 和 ffprobe。需要下载时，会对 GitHub 和加速源测速，显示来源、进度和错误原因，并校验 SHA-256。

本次在 Windows 10 22H2（内部版本 19045，x64）验证了实际播放和图片显示。项目尚未确定可运行的最低 Windows 构建号。

安装版需要管理员权限注册资源管理器缩略图服务。默认启用的文件关联维护会定期检查受管格式，也可能恢复后来在别处更改的默认程序。想沿用已有的默认程序，可在安装向导取消勾选。便携版首次启动也会登记当前用户的关联维护。Windows 要求确认默认程序时，可到「设置 → 应用 → 默认应用」中选择 UMV。

两种版本都会关闭 Windows 的「新安装的应用也能打开这种文件」提醒。这一设置影响本机所有用户和文件类型，便携版首次设置时需要管理员授权。卸载最后一份 UMV，或删除最后一份便携版的 `umv.exe` 后，会恢复此前的提醒设置。

安装版从 Windows「已安装的应用」卸载。若资源管理器占用缩略图组件，卸载器会重启资源管理器以释放文件。删除便携版主程序后，守护程序会清理仍归该目录所有的关联和自启项。

</details>

## 支持的格式

**图片 104 种扩展名 · 视频 54 种 · 音频 34 种**。扩展名用来发现文件，打开时还会探测实际内容。例如，PNG 改名为 `.psd` 后仍按 PNG 解码，只有音轨的 MP4 会进入音频界面。

| 想打开的文件 | 常见例子 |
| --- | --- |
| 照片、截图与动图 | JPG、PNG、WebP、HEIC、AVIF、GIF、APNG、JXL |
| 设计稿、插画与渲染输出 | PSD、PSB、TIF、TIFF、SVG、AI、EPS、EXR、HDR、DPX、DDS |
| 相机原片 | DNG、CR2、CR3、NEF、ARW、RAF、ORF、RW2 |
| 视频、录屏与相机素材 | MP4、MKV、MOV、AVI、WebM、TS、M2TS、MXF |
| 音乐、录音与有声书 | MP3、FLAC、WAV、AAC、M4A、M4B、Opus、APE、NCM、DSF |

<details>
<summary>展开全部 192 个扩展名</summary>

JPG 与 JPEG、TIF 与 TIFF 等别名分别计数。

**图像 · 104 个扩展名**

3FR、AI、APNG、ARW、AVIF、BMP、BW、CR2、CR3、CRW、CUT、DCR、DDS、DIB、DNG、DPX、EPS、ERF、EXR、FIT、FITS、FTS、G3、GEM、GIF、HDP、HDR、HEIC、HEIF、ICO、IFF、IIQ、IMG、J2C、J2K、JFI、JFIF、JIF、JLS、JNG、JP2、JPC、JPE、JPEG、JPG、JPX、JXL、JXR、KDC、KOA、LBM、MEF、MNG、MOS、MRW、NEF、NRW、ORF、PAM、PBM、PCD、PCT、PCX、PEF、PFM、PGM、PGX、PIC、PICT、PIX、PNG、PNM、PPM、PSB、PSD、QOI、RAF、RAS、RAW、RGB、RGBA、RW2、RWL、SGI、SKA、SR2、SRF、SRW、SVG、TARGA、TBI、TGA、TIF、TIFF、WAP、WBM、WBMP、WDP、WEBP、WMF、X3F、XBM、XPM、XWD

**视频 · 54 个扩展名**

3G2、3GP、3GP2、3GPP、AMV、ASF、AVI、BIK、DIVX、DV、DVR-MS、F4V、FLC、FLI、FLV、H264、H265、HEVC、IVF、M1V、M2P、M2T、M2TS、M2V、M4V、MJ2、MK3D、MKV、MOD、MOV、MP2V、MP4、MPE、MPEG、MPEG1、MPEG2、MPG、MPV、MTS、MXF、OGM、OGV、QT、RM、RMVB、RV、TS、VOB、WEBM、WM、WMV、WTV、XVID、Y4M

**音频 · 34 个扩展名**

AAC、AC3、AIF、AIFC、AIFF、ALAC、AMR、APE、AU、DFF、DSF、DTS、EAC3、FLAC、M4A、M4B、M4R、MKA、MP1、MP2、MP3、MPC、NCM、OGA、OGG、OPUS、RA、SPX、TAK、THD、TTA、WAV、WMA、WV

音视频容器能否播放还取决于其中的具体编码。相机 RAW 需要可识别的相机数据，`.ts` 需要实际的媒体内容。MNG 当前显示首幅图像。完整清单与特殊格式的读取方式可在源码中核对。[文件关联清单](portable_config/windows/media-formats.json) · [特殊格式读取规则](portable_config/windows/media-source-formats.conf)

</details>

## 看图与对稿

在图片上滚动滚轮，指针下的细节会就地放大。按住左键可以向任意方向拖动，把原本贴着边角的细节移到窗口中心，也可以把图拖出窗口边缘。按 `1` 查看原始像素，用 `←`、`→` 对照前后两张。底栏同时给出文件格式、尺寸和当前序号。

![UMV 打开等高线地图，底栏显示 PNG、图片尺寸和 1 / 3，可用左右方向键切换另外两张图](.docs/screenshots/image-view.webp)

| 手里的素材 | 可以怎样查看 |
| --- | --- |
| **PSD、PSB、分层 TIFF** | 直接双击查看整幅合成效果，交稿前可核对透明边缘和图层遮挡。优先读取文件自带的合成图，缺失时尝试从图层合成。 |
| **OpenEXR** | 直接打开渲染图看全图，按 `1` 检查局部。超过单张 GPU 纹理上限的大图可按视窗查看细节。本机打开 **3.48 GB** 的 EXR，首次看到画面用时 **3.55 秒**，同机 Photoshop 为 **17.00 秒**。 |
| **SVG、Illustrator AI** | 放大 SVG 或保存时包含 PDF 兼容内容的 AI，UMV 会重新绘制当前视窗的矢量路径。PostScript 型 AI 和 EPS 使用固定分辨率渲染。 |
| **长图、全景图** | 长图从顶部看，极宽的全景图从左边看。若原图长边在当前屏幕对应方向的 90% 以内，就直接居中显示全图。自动从边缘开始浏览的宽高比阈值是竖图低于 9∶20、横图高于 20∶9。 |
| **动画 GIF** | 在图片界面里单击暂停或继续。将鼠标移到顶栏底部，可拖动进度条定位到某个瞬间。双击切换全屏，全屏时进度条贴在最上方。 |

<details>
<summary>3.48 GB 的 EXR 是怎样测的？</summary>

作者最初用一张数 GB 的 NASA 大图对照过，观察到 UMV 更快。原图已删除。下面的计时来自另一张可重新生成的测试图。

| 从打开文件到窗口首次显示可辨认画面 | UMV 本机 0.3.3 开发构建 | Photoshop 22.0.0 |
| --- | ---: | ---: |
| 首次打开该样本 | 3.55 秒 | 17.00 秒 |
| 关闭图片后重新打开（三次中位数） | 0.118 秒 | 15.032 秒 |

样本为 24,576 × 12,288 像素的 OpenEXR，RGB 每通道 32 位浮点、ZIP 压缩，共 3,483,354,043 字节。图中三条色带用于自动识别首个可辨认画面，每个通道加入固定种子的随机噪声。测试机使用 Windows 10 22H2、Core i7-14700KF 和 GeForce RTX 5070 Ti。

两个应用均已启动，计时从发出打开指令开始，到窗口中首次检测到完整的红、绿、蓝三条色带为止。首次依次测试 UMV、Photoshop，随后交替测试，每次关闭文档，保留应用与系统缓存。这个指标衡量阅读者要等多久才能看到全图；放大到原始像素后的细节就绪时间需单独测量。

</details>

![同一张 Meridian.svg 在 UMV 中的两次实际截图，左为完整罗盘，右为连续放大后的罗盘指针与细密花纹](.docs/screenshots/vector-detail.webp)

### 从任务栏按图找窗口

在资源管理器中选中多张图片按回车，每张都会在独立窗口打开。把鼠标停在 Windows 任务栏的 UMV 图片组上，就能凭预览认出刚才看的那张图，点击即可切换。视频和音频窗口按各自类型分组。

## 看视频与听细节

### 暂停看一帧，或者只看画面的一角

按空格暂停，双击画面切换全屏。鼠标移到底部就能拖动时间轴。想检查某一帧的纹理或小字，可在右键菜单中逐帧前进、后退。按住 `Alt` 再按 `+` 或 `−` 缩放，主键区和小键盘都可用。美式布局的主键区用 `Shift + =` 输入 `+`。按 `Alt + Backspace` 恢复默认视图。

按住 `Alt` 滚动滚轮，可以围绕鼠标指针缩放视频。按住鼠标中键拖动可平移画面，松手即停。单独滚动滚轮可调节音量。

![UMV 的行星演示视频，底部可直接操作进度条、播放按钮和倍率控件](.docs/screenshots/video-playback.webp)

### 听不清时，先看这一段有没有信号

播放录屏时如果旁白太轻，把鼠标放在视频画面上向上滚动，音量超过 **100%** 后还可以继续增加，默认上限为 **130%**。如果连是否录进了声音都拿不准，按 `I` 打开详细信息，先看有没有音轨，再播放可疑的那几秒。频谱出现起伏，说明这一段检测到了音频信号。在频谱上滚动滚轮，缩短画面显示的时间范围，就能定位很短的声音。

![UMV 中一段先静音后说话的录屏样片。白线左侧是静音，右侧的亮色频带与粉色电平显示两段人声，中间是停顿。](.docs/screenshots/video-spectrum.webp)

这段样片在第 4 秒开始播放合成人声。白线停在开口处，左侧 3 秒都是静音。右侧先出现一组亮色频带，停顿后又出现一组，对应两段话。下半部的粉色电平从上往下增长，越接近底部的 0 dBFS，声音信号越强。

### 快放与慢放

把鼠标放在**倍率数字**上滚动，视频和音频都能调速，最高可设 **100×**。悬浮提示会按当前倍率换算出视频帧率和音频采样率。需要准确看某一帧时可以暂停逐帧，需要观察很慢的变化时则可以继续降低倍率。

- **无声的 24 fps 视频**最低可调到约 **0.04167×**，也就是每秒前进一个源视频帧。
- **48 kHz 音频**最低可调到 **1/48000×**，每秒前进一个源采样帧。视频同时有画面与音轨时，取两者允许的更慢倍率，因此画面可以慢到几秒甚至更久才前进一帧。
- 从 **0.25×** 到对应文件的最低倍率之间还有 **120 个滚轮档位**。音频和视频的频谱也能放大到单个源采样周期，48 kHz 时约为 **20.8 微秒**。

### 在播放列表里找歌

展开音乐播放列表，当前曲目会自动滚进视野。点击搜索框可以输入中文筛选曲目，点选结果切歌，按空格暂停或继续。播放界面保留专辑封面，查找下一首时也能看到当前正在播放哪一张唱片。

![UMV 播放演示专辑 Tidal Studies，专辑封面旁展开了可搜索的四首曲目列表](.docs/screenshots/audio-playlist.webp)

## 在文件夹之间浏览

**沿用资源管理器的顺序。** 从目录中间双击一个文件，UMV 尽量沿用该资源管理器窗口的排序。无法取得当前视图顺序时，按 Windows 自然文件名排序，例如 `2.png` 排在 `10.png` 前面。

**把多级目录当作一个列表。** 右键打开「展平文件列表」。选择「从当前展平」可连续浏览当前目录及其子目录，选择「从父目录展平」还能纳入同级目录。每层先列文件，再按顺序深入子目录。切换范围时保留正在看的文件和播放位置，音视频的顺序与随机播放都会使用新列表。

**从窗口返回原文件。** 按 `I` 查看详细信息，点击蓝色文件路径就能在资源管理器中定位。按 `S` 截图、`F11` 切换全屏、`Ctrl + W` 关闭窗口。按 `/` 打开命令行，输入 `help` 查看中文命令说明。

## 源码结构与构建

准备提交改动时，可以从[贡献指南](CONTRIBUTING.md)开始。各入口的操作、通过条件和最近一次验证记录见[正常功能与回归检查表](.docs/functional-baseline.md)。

UMV 基于 mpv。播放器核心和 UMV 对核心的修改都在仓库中，窗口集成、界面脚本与发布工具分别维护。

| 位置 | 从这里可以找到 |
| --- | --- |
| [`src/core/`](src/core/) | mpv 核心源码，以及 UMV 的播放调度、界面合成和窗口适配。 |
| [`portable_config/`](portable_config/) | 图片、视频和音频界面，Lua 脚本、着色器及快捷键。[查看界面架构](portable_config/VIEWER-ARCHITECTURE.md) |
| [`portable_config/windows/`](portable_config/windows/README.md) | 缩略图、文件关联与 Windows Shell 集成。 |
| [`native/mpv/`](native/mpv/BUILD.md) | 核心构建环境、依赖版本和运行时验证流程。 |
| [`release/`](release/README.md) | 打包脚本、安装向导、程序图标和发布流程。 |

可以克隆仓库，或下载 [v0.3.5 源码包][source]。在 Windows 构建机上按[核心构建指南](native/mpv/BUILD.md)和[发布指南](release/README.md)准备依赖后，从仓库根目录运行：

```powershell
python release/build_release.py --version 0.3.5
```

构建中间产物在 `build/`。最终的便携 ZIP、安装 EXE、源码 ZIP 和 `SHA256SUMS.txt` 在 `release/dist/`。维护者可用 `python release/publish.py patch -m "fix(cleanup): 避免定期清理抢占窗口焦点"` 完成提交、构建、本机部署和 GitHub 发布。程序图标的 SVG 源文件及版本轮换规则见[发布指南](release/README.md)。

UMV 自有的独立代码采用 **GNU 通用公共许可证第 2 版或任一更新版本**（GPL-2.0-or-later）。再分发时须遵守相应版本的 GPL，包括分发二进制时对完整对应源码的要求。[GPL 正文](LICENSE) · [UMV 授权范围与第三方声明](NOTICE.md)

mpv 核心、基于第三方代码的修改和单独标注许可的文件适用各自的版权与许可声明。随附组件的许可证保存在对应源码或运行包内。[mpv 核心版权说明](src/core/Copyright)

## 贡献者

**项目主导与规划**　[@In-Unknown](https://github.com/In-Unknown) 主导 UMV 的设计与开发，决定产品方向、规划功能和开发优先级，并通过实际使用确定验收标准。

**AI 助手**　OpenAI GPT-6.2 Astra、OpenAI GPT-6 Astra 和 Anthropic Claude Opus 5.5。

[setup]: https://github.com/In-Unknown/Universal-Media-Viewer/releases/download/v0.3.5/umv-0.3.5-windows-x64-setup.exe
[portable]: https://github.com/In-Unknown/Universal-Media-Viewer/releases/download/v0.3.5/umv-0.3.5-windows-x64-portable.zip
[latest]: https://github.com/In-Unknown/Universal-Media-Viewer/releases/latest
[release]: https://github.com/In-Unknown/Universal-Media-Viewer/releases/tag/v0.3.5
[sums]: https://github.com/In-Unknown/Universal-Media-Viewer/releases/download/v0.3.5/SHA256SUMS.txt
[source]: https://github.com/In-Unknown/Universal-Media-Viewer/releases/download/v0.3.5/umv-0.3.5-source.zip
