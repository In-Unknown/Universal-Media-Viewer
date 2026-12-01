# UI 框架候选与可回退迁移路线

## 结论

需求是完整应用 UI 的控件、布局、动画、输入、场景和资源生命周期。单换字幕/图形库不能解决职责错位。没有无代价的小型纯 C 库可直接提供完整桌面 UI。

Qt Quick 是值得优先做原型比较的候选，不是已实测的最终选择。它提供 C++、QML、控件和 retained scene graph，适合自绘界面与动画。Windows 下实际 API 随 Qt 版本/RHI 配置，D3D11、libmpv surface 接入、同步和颜色路径都要实测。

- Qt Quick/QML：完整控件/动画、C++/QML 分工、跨平台；需控制绑定和 QObject 生命周期，审查许可并验证 D3D11 互操作。
- WinUI 3/Composition：Windows 集成和 D3D11/DirectComposition 契合；部署、XAML/原生互操作与跨平台有成本。
- WPF：成熟 .NET retained-mode UI、模板/动画和硬件加速路径，也可能走软件渲染；不能简单判慢，D3D11 surface 合成需原型。
- GTK4：成熟 C API 控件与渲染，适合 GTK 生态；Windows 风格/集成需权衡。
- Nuklear/ImGui 类：适合工具和调试界面；复杂输入、无障碍、主题、虚拟列表、焦点和生命周期仍需自建。

## 迁移步骤

固定现有功能、黄金像素、启动和交互基线；定义与 mpv 属性隔离的 C++ 播放会话 API；对 Qt Quick、WinUI/WPF 做同功能的视频+UI合成原型；测首帧、输入延迟、动画间隔、CPU/GPU、DPI、最大化/全屏和切媒体；明确 libmpv render API/共享 D3D11 资源的 device、surface、线程与同步；先迁移菜单、信息页、列表，再迁移高频动画、缩放和转场；新旧路径同 fixtures 比较功能、像素、颜色和性能并保留回退；稳定后才移除 ASS transport。播放引擎替换另行决策。

框架不能承诺零 bug。以黄金基线、兼容 fixtures、性能门槛和回退路径验证每个迁移切片。
