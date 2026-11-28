# Tendedero 源码集成 · 1009v1

来源：https://github.com/alejandrobujan/tendedero
固定提交：`ed0618a67cc59e0a8621b97bb5e32ab9af3b0b69`
作者：Alejandro Buján。代码遵循本目录 LICENSE 中的 MIT 许可；保留完整许可。Tendedero 名称、图标和 docs 图片不包含在代码许可内，未复制这些品牌素材。应用继续使用 bro截图名称与既有图标。

直接引入 9 个 Swift 源文件和 3 组本地化文本。LinePanel、LineView、PeggedView、Localization 保持上游正文；Line、GrabArea、Markup、CaptureFlight、HotKey 仅进行 Bro 接入所需适配。

- Line：截图来自 Bro 成功结果，文件路径限定为 Bro 本地副本；沿用原条目、缩略图、动画和历史列表机制。
- GrabArea：沿用点击、双击、长按与拖拽；拖拽只复制。右键接入 Bro 置顶、OCR、原位翻译、另存。
- Markup：沿用系统标记扩展；校验写回、跟踪操作状态，避免和截图并发。
- CaptureFlight：新增统一隐藏清理，防止截图包含收纳动画。
- HotKey：过滤自己的快捷键事件并清理 handler，避免吞掉 Bro 的 ⌘⌃A。
- ../../TCScreenshotShelf.swift：提取上游 AppDelegate 的显示、悬停、自动收起及点击穿透控制，增加 Objective-C 桥和 Bro 本地文件边界。

未引入独立应用入口、文件夹监听、截图系统设置接管、私有 CGS 全屏 API；Bro 已有截图回调直接交付最终图片。全屏避让改用公开 AppKit 与窗口范围信息。

编译仍使用系统 AppKit、SwiftUI、Combine、ImageIO、UniformTypeIdentifiers、Carbon，无新增第三方依赖。回退方式：继续使用已安装 1003v1；本次候选独立存放，不覆盖旧安装。
