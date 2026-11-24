# 音频间歇性断音 — 2026-11-23

## 证据与修复范围

用户反馈各种音频都会出现短暂停顿，系统繁忙/游戏时更明显，其他播放器正常。
没有把问题归因于文件、设备或假定的硬件故障。本次发现并修复三处播放器路径：

1. 音频背景是静态的 2112×1504 BMP，但 `viewer-audio.lua` 每个计时周期调用
   视频对比度采样器；音频未暂停时，采样器每 0.6 秒执行 `screenshot-raw video`。
   每次只取 192 个亮度样本，却读取约 12 MiB 的整幅图像。该命令可能等待 GPU，
   “异步 Lua 调用”不意味着 mpv 主线程/VO 不会被截图占用。
2. mpv 默认解码音频缓冲为 0.2 秒。播放核心短暂失去调度时，音频输出线程可以
   正常运行却耗尽可播放 PCM，产生“一停一下又继续”的静音。
3. 新的源字节缓存曾在全局 LRU 锁内执行文件读取/解密；一个慢读会阻塞其他文件
   已经缓存的读取。源索引锁也覆盖了适配器构造/头部读取。后台分析、相邻预读、
   NCM 播放共享服务，这种锁范围会把非播放请求的延迟传递给播放。

普通两核竞争测试未观测到自然断音，因此不能声称捕获了用户实际游戏中的根因
事件。以下受控试验证明这些路径的阻塞和缓冲不足；修复不依赖设备补偿。

## 修改

- `viewer-audio-theme.lua`：从已生成 BMP 提取一次 16×12 亮度表，处理上下行方向。
- `viewer-contrast.lua`：静态亮度表直接复用，保留文字阴影过渡；视频采样不变。
- `viewer-audio.lua`：音频只使用主题亮度表；`on_preloaded` 设置文件级
  `audio-buffer=max(1,配置值)`，切换到视频自动恢复原值。无静态主题时也不退回
  周期性截图。没有改变采样率、编码、EQ、音量、输出设备或提高全进程优先级。
- `media-source.cpp/.exe`：块读取与源构造移出共享锁；返回后重新查找，处理并发
  填充而不重复计费。48 MiB/源、144 MiB/全局限制保持不变。

已构建新服务。用户原有播放器保持运行，使用中的旧服务映像保留为
`media-source-retired-*.exe`，没有强制结束它。重新打开播放器才能应用全部修改。

## 验证

`tests/audio-process-capture.cpp` 使用 Windows 进程级 WASAPI loopback，只捕获
测试播放器的音频，不录制用户其他程序或麦克风。48 kHz 双声道 float PCM，
997 Hz 连续测试音；丢弃起止各 1 秒，按 5 ms RMS 窗口测量低于中位振幅 2% 的
静音区段，并检查回采本身没有数据中断。

`tests/audio-continuity.py` 的 `--stall-core` 仅暂停测试播放器最早创建的主线程，
4 次各 400 ms，模拟核心短时无法供给 PCM。它不暂停 WASAPI 音频线程、用户播放器
或整个系统。`--stress` 只把测试播放器限制到两个逻辑 CPU，并在同一对 CPU 上
运行两个竞争进程；结束后清理这些测试进程。

- 修改前 WAV/0.2 秒缓冲：4 段静音，190 / 190 / 145 / 190 ms，合计 **715 ms**。
- 修改后 WAV/1 秒缓冲：相同 4 次停顿，**0 ms 静音**。
- NCM（封装 MP3），开启频谱并叠加两核竞争与 4 次核心停顿，12 秒回采：
  **0 ms 静音、0 次回采中断、0 次背景截图**。
- FLAC、普通 MP3，叠加两核竞争与同样 4 次停顿，各 8 秒回采：均 **0 ms 静音**。
- 独立负对照：保留修复后的其他代码，仅用测试钩子恢复 MP3 的 0.2 秒缓冲，
  同样 4 次停顿仍产生 **660 ms** 静音，证明缓冲修正本身有效。
- 原路径在约 9 秒运行期间记录 15 次背景截图；修改后同窗口为 0。

`tests/media-cache-contention.py` 使用生产缓存实现和延迟 450 ms 的替代磁盘源。
恢复原锁范围时，另一文件及同文件的缓存命中等待 **463.544 ms**；修改后
**0.0013 ms**。数据一致；相同键并发未命中后缓存仅计入一份，3 块/786432 字节。

`tests/media-byte-cache.py`：原字节精确、复访命中、替换失效、144 MiB 全局上限通过。
`tests/audio-buffer-policy.py`：0.2 秒配置在音频中变为 1 秒、回到视频恢复 0.2；
1.5 秒自定义配置在两种模式保持 1.5；暂停、精确跳转和继续播放通过。
`tests/contrast.lua`：原视频阴影行为、静态音频不截图、换主题更新均通过。

复现命令示例（使用本地 Python、NumPy、psutil、MinGW 和 bundled FFmpeg）：

```powershell
python -X utf8 portable_config/tests/audio-continuity.py --output portable_config/cache/runtime/audio-negative --format mp3 --buffer 0.2 --expect-gaps --stall-core --seconds 8
python -X utf8 portable_config/tests/audio-continuity.py --output portable_config/cache/runtime/audio-ncm --format ncm --spectrum --stress --stall-core --seconds 12
python -X utf8 portable_config/tests/audio-buffer-policy.py
python -X utf8 portable_config/tests/media-cache-contention.py
python -X utf8 portable_config/tests/media-byte-cache.py
```

回采结果保存在忽略目录 `portable_config/cache/runtime/audio-*`。测试不代表任意
长度的系统停顿都能被缓冲吸收，也没有复现具体游戏、GPU 驱动挂起或网络盘问题。
这里报告的是实际 PCM 测量，不是仅依据播放进度条或“未见错误日志”作判断。
