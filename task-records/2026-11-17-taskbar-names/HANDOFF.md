# 任务栏使用真实文件名：已完成

用户原话和“不是视频1占位文字”的补充已存 request-original.txt。

实现：
- taskbar-thumbnail.lua 读取 mpv 的 filename（磁盘文件名，含扩展名），不读取 media-title 或音乐标签。调用 viewer-taskbar-group-v2.dll，每 0.75 秒检查同类成员与标题；窗口销毁移除成员标记。
- viewer-taskbar-group.cpp 将真实文件名存在窗口 IPropertyStore 的私有属性中，通过窗口类型标记枚举同类成员，按加入本类型组的顺序排列。跨进程不交换裸指针、不写临时通信文件、不修改系统任务栏偏好。
- 完整组名是“文件甲、文件乙等视频/音频/图片”；单文件为自己的名称。空间不足时按字体测量保留前缀和“……等”（代码用单个 Unicode 省略号 U+2026）。从任务栏 MSAA 可访问性读取实际按钮宽度，预留图标、间距及尾部空间。
- Windows 会按 AppID 缓存首次组名，只修改 RelaunchDisplayNameResource 的元数据不会更新画面。因此最终 AppID 是类型前缀加完整/显示标题的稳定散列，形如 mpv.Viewer.Video.Names.<hash>。同类所有成员同步使用同一版本；音视频图片始终不同族。旧版精确固定 AppID 的说明已由此替代。
- 仅最早加入的成员负责计算/发布组标题，其余成员读取共同版本。宽度量化到 8 像素并等待 1.8 秒稳定，避免 Explorer 分组动画期间反复改名造成拆组。未变化时不重写 Shell 属性、不重抓内容封面。
- 更新了 windows/build-taskbar-group.ps1，输出版本化 v2 DLL，避免替换已被旧实例加载的 DLL。

验证：
- taskbar-groups.py --names 使用六个真实播放器，测试文件名为“山海漫游.avi”“夜色中的城市与星空.avi”“晨光.mp3”“晚风轻轻吹过长长的街道.mp3”“山川.jfif”“星空下的花园与远方群山.jfif”。这些是复制出的实际文件名，测试音乐内置标签不同，以确保没有取错来源。
- 独立读取 Windows IPropertyStore、WM_GETICON 和任务栏 IAccessible；同类当前标识一致，各类型隔离，文件封面图标保持。加入/退出/音频-only MP4 换组和关闭后恢复单文件名均通过。
- 测试通过八个无焦点原生占位窗口缩窄任务栏，使用独立测试身份，不混入媒体名称。全部由 finally 销毁。实际 taskbar-names.png 已查看，三类组显示真实名称前缀并保留“等”。稳定状态再观察 2 秒，身份不反复变化。
- 原始报告见 report.json；MSAA 诊断源在 portable_config/tests/taskbar-accessibility.cpp，测试需要时自动编译。

可见限制：任务栏完全只显示图标时，文字由 Windows 设置隐藏；这里没有改用户的合并/标签偏好。实际按像素宽度适配已经在当前 Windows 10 的“满时合并”任务栏验证。变更组名需要让 Shell 更新组身份，因此 Shell 可能重新排列变化的组；未操作任务栏其他应用或强制固定组位置。

保留所有已有改动；未提交或推送。重新打开播放器加载 v2 DLL 和脚本。
