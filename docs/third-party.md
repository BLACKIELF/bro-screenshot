# 组件和开源来源

## 本机运行依赖

- `JietuFramework.framework`：本机 QQ 提供的原生截图编辑器，使用私有接口并在启动编辑器前逐项校验完整 arm64 方法类型编码。
- `CocoaLumberjack.framework`、`AFNetworking.framework`：上述组件所需的本机运行依赖。
- Apple AppKit、Carbon、ScreenCaptureKit、Vision、ServiceManagement、SwiftUI、NaturalLanguage 与 Translation：系统/SDK 框架。

构建脚本从 `/Applications/QQ.app/Contents/Resources/app/QQ ScreenCapture plugin.app/Contents/Frameworks` 读取组件并保留原签名与严格校验。本仓库不复制、上传或分发任何腾讯框架、预编译应用包、反汇编或本机数据。

## 直接复用的 MIT 开源代码

- [alejandrobujan/tendedero](https://github.com/alejandrobujan/tendedero)（固定提交 `ed0618a67cc59e0a8621b97bb5e32ab9af3b0b69`，MIT 许可）：复用其顶部截图收纳条交互与视觉（`work/vendor/tendedero/` 保留完整 `LICENSE` 与修改说明 `UPSTREAM.md`），未复制 Tendedero 品牌名称、图标与文档图片。

## 交互研究参照（未拷贝 GPL 源码）

- [Flameshot](https://github.com/flameshot-org/flameshot)（`pinwidget.cpp`）：置顶、拖动、缩放和关闭交互参照。
- [ksnip](https://github.com/ksnip/ksnip)（`PinWindow.cpp`）：无边框贴图窗口交互参照。
- [eSearch](https://github.com/xushengfeng/eSearch)（`clip_window.ts`、`ding.ts`）：选区、长截图与贴图状态对照。
- [capcap](https://github.com/realskyrin/capcap)（`EditorToolbarPlacementTests.swift`）：屏幕安全区与工具栏避让测试思路参照。
- [QQ-capture-screen-on-mac](https://github.com/isee15/QQ-capture-screen-on-mac)：早期入口参考。
