# 核心源码来源

`core/` 是 mpv 完整源码及 UMV 修改的直接维护副本，不是构建缓存。
上游：https://github.com/mpv-player/mpv
基线提交：7e4cb538a3f30d25920ad8e87ba6571540fb729f
上游归档 SHA-256：308b7fa7d8e960925b1b846794d8af3ac8ee99f8957715502089cd5c20181421

2026-11-30 合并原有补丁、桥接和呈现模块。以后直接修改核心，由 Git 记录变更。
新增核心模块：misc/viewer_* 和 video/out/viewer_*；另外修改了原有窗口、播放器、命令、OSD、GPU 输出和 Meson 构建文件。
保留上游 Copyright 和全部 LICENSE 文件；发行须遵守适用许可证，不能仅以署名代替许可义务。
第三方解码和渲染库仍按锁定文件、各自许可证管理，不声称完整离线重建。
