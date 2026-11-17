# 资源管理器详细/列表/小图标封面

- [x] 核对实现及当前注册，保留已有工作区修改。
- [x] 发现旧测试仅检查直接生成的 ICO，没有断言 Shell 实际返回的图标。
- [x] 确定原因：真实 Explorer 已缓存的分类图标未被 UPDATEITEM 刷新；部分非 mpv 默认关联未注册 IconHandler。直接 Shell API 的热缓存结果正常，不能代替 Explorer 冷缓存验证。
- [x] 修复：稳定的逐文件 `.shell.ico` + 原子替换 + SHUpdateImageW，扩展名级注册；八种关联核对未改变 UserChoice。
- [x] 验证 PNG/JFIF/MP4/MP3/FLAC 实际 Shell 小图标像素及后台自动生成；真实 Explorer 冷目录无需手工刷新转为封面；详细/列表/16px 小图标截图核验。
- [x] 更新维护说明、交接及总清单；修正旧的完成依据。
