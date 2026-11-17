# 详细/列表/小图标封面修复

用户原文见 request-original.txt，所有本轮 TODO 已完成。未提交、未覆盖前轮改动。

## 原因和修复

- 功能代码早已存在，但原测试直接检查缓存 ICO；没有检查真实 Explorer 冷缓存到封面的转换。旧完成记录过早。
- 真实 Explorer 详细视图复现：后台封面已生成，分类图标仍保留，Refresh 无效。直接新进程 SHGetFileInfo 得到正确封面，因此不能把此 API 的热缓存结果当作实屏证据。
- 原 IconHandler 仅关联 mpv ProgID，JFIF/FLAC 等其他默认应用漏接；扩展名级 IconHandler 实测可用，未修改其他应用 ProgID 或 UserChoice。
- 最终采用稳定且每文件独立的 `<hash>.shell.ico`，首次为分类图标；worker 原子替换为封面后调用 SHUpdateImageW 更新旧系统图像列表索引，再发送 UPDATEITEM。单独换成真实文件路径仍不足以自动刷新，本轮冷目录验证抓到了这一点并补齐。
- 前台仅复制已有小 ICO，不解码媒体；解码仍在受超时限制的后台 worker。缓存预算现在计入额外 Shell ICO 和无封面文件的占位 ICO。

## 部署

- 小图标：media-shell-v9.dll，CLSID `{4B7D7498-6034-44AC-A25B-2611E953BC73}`。
- 缩略图仍使用 media-shell-v6.dll，原 thumbnail CLSID 不变。
- 新 cover-worker.exe 已编译。install-shell.ps1 -SmallIconsOnly 已运行，只修图标注册；原 shell-state.json 持续记录可恢复的注册变化。
- 当前 Explorer 可能仍加载 v7/v8 诊断过程 DLL，不能强关用户 Explorer 或删除已加载 DLL。后续重启后可清理这两份非活动构建。生产 v9 无诊断日志。
- 未重启/关闭用户原 Explorer、未删除系统缓存、未更改媒体默认打开应用。

## 验证

- shell-covers.py：实际 MP3 小图标像素比对、audio-only.mp4 真实类型、封面大缩略图、嵌套父目录缩略图通过。生成 MP4 fixture 改为临时文件原子发布，避免 Explorer 抢先读取未完成文件。
- shell-small-covers.py：新路径冷缓存、仅通过真实 Shell 触发队列、不调用 --ensure；PNG/JFIF/MP4/MP3/FLAC 五类全部自动生成，Shell 小图标与封面像素平均差 < 0.012/255。
- 真实 Explorer 新目录从分类图标自动转成五个封面，未手工刷新。详细、列表和 IFolderView2 设置的 16px 小图标模式均截图核验。
- 8 种 UserChoice 与修改前一致，包括 JFIF 的 Photos、FLAC 的 QyClient。
- 没有内嵌封面的音频仍显示音频分类图标；无法解码的文件仍使用分类图标，不承诺损坏到无数据的文件存在封面。

API 依据：https://learn.microsoft.com/en-us/windows/win32/api/shlobj_core/nf-shlobj_core-shupdateimagew
