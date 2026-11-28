# bro截图

macOS **微信截图**习惯替代工具：退出微信后，不登录微信也能继续用熟悉的 **⌘⌃A（Command + Control + A）** 截图。支持原生截图标注、可选颜色、复制、保存、选区置顶、二维码识别、AI 一键马赛克、Apple Vision 本机 OCR、截图原位翻译、顶部截图收纳条（集成 MIT 开源 Tendedero），并与微信（含双开 WeChat2）启动/退出联动。

![bro截图图标](work/assets/app-icon-1001v1.png)

公开版本：**1.0**（当前源码 `1128v1` / build `20261128.1`）。仓库仅提供源码、构建脚本、MIT 收纳组件与合成测试，不包含预编译 `.app` 或腾讯二进制组件。`v1.0` 标签保留首次发布快照，持续优化更新在 `main`。

## 为什么做这个程序

微信退出以后，手还是习惯按同一个 **⌘⌃A** 快捷键截图。为了不登录微信也能直接用上和微信几乎一致的截图功能，我写了 **bro截图**。

- 微信（含双开 WeChat2）启动时，bro截图自动释放 ⌘⌃A 并退出，把快捷键交回微信。
- 微信全部退出后，后台代理自动拉起 bro截图，无缝接管 ⌘⌃A。

**关键词：微信截图、微信退出后截图、不登录微信截图、macOS 截图、⌘⌃A、OCR、文字提取、本机翻译、截图原位翻译、截图收纳。**

## 1128v1 核心优化

1. **主工具栏防遮挡（全局屏幕坐标避让）**：Hook 原生 `findToolbarPosition`，按全局 AppKit 屏幕坐标与 `visibleFrame` 避开选区、Dock 与菜单栏；在屏幕最下方或紧贴 Dock 框选时自动翻转到选区上方，多屏满屏选区自动移至邻屏（零遮挡）。单屏 100% 满屏选区在几何上无空闲区域时保留原生主工具栏于可见区右下角并隐藏 4 键附加条，导出像素仍只渲染选区视图树、不含任何工具栏。
2. **完整应用图标（含系统设置）**：`make-app-icon.sh` 同时生成 10 槽全分辨率 `AppIcon.icns`（16px–1024px）与 `actool` 编译的 `Assets.car`，配置 `CFBundleIconName` + `CFBundleIconFile`，解决 macOS 系统设置（录屏权限 / 登录项）中显示空白图标的问题。
3. **微信联动加固（支持双开 WeChat2 + 零竞态热键释放）**：识别 `com.tencent.xinWeChat` 及 `com.tencent.xinWeChat2` 等编号副本；主程序监听系统启动通知，微信启动瞬间立即释放 ⌘⌃A 再退出；增加单实例 `flock` 锁防重复实例抢占热键；非联动状态下其他占用应用退出后自动重试注册 ⌘⌃A。
4. **截图原位翻译体验提升**：
   - 修复原位翻译与 AI 马赛克期间按 `Esc` 误结束整个截图会话的冲突——现在原位翻译界面按 `Esc` 返回截图编辑器，AI 马赛克按 `Esc` 仅取消识别。
   - 首次打开原位翻译若所有文字已匹配默认目标语言，自动在中英之间切换目标语言；手动选择同语种时明确提示而非静默无变化。
   - 译文回填增加邻域桶均色采样、CoreText 垂直居中与紧凑行高/字符换行回退，保留原文字框外全部像素与图案；紧凑工具栏高度缩至 88pt。
5. **顶部截图收纳条（Tendedero MIT 源码集成 + 低功耗轮询）**：复制、保存或置顶的截图通过 PID 私有通道归入顶部收纳条（`⌃⌥T` 或悬停菜单栏展开，支持单击复制、双击预览、长按系统标注、拷贝拖拽及右键置顶/OCR/原位翻译/另存）；未展开时鼠标检测自动降频至 10Hz 并延迟全屏窗口检查，降低空闲能耗。

## 功能和验收状态

| 功能 | 当前实现与自动验收 | 仍待实机桌面目视验收 |
|---|---|---|
| 微信（含 WeChat2）启动→退出、退出→恢复 | 纯 C 决策表 + WeChat/WeChat2/负样本单测通过；本机安装版 `SMAppService` 注册启用并观测后台代理运行 | 完整登录会话重启恢复 |
| 原生主工具栏 + 附加 4 键条防遮挡 | 49,523 项附加条几何 + 20 项更新测试 + 原生主工具栏主屏/Dock/底边翻转/多屏负坐标 Hook 测试全过 | 真实拖选四边、颜色弹窗与多屏实操 |
| 截图标注、可选颜色、AI 马赛克与原生导出 | 完整私有 ABI（含 `findToolbarPosition`）、原生 `imageEdited`/`captureDidFinish:` 1×/2× 导出及撤销/重做通过 | 真实 GUI 颜色选板点击与全部标注工具 |
| 截图原位翻译与本机 OCR | 实时 Vision OCR、框外零篡改、深浅底色匹配、换行缩字、超长明确报错及 Helper 父退出守护通过 | 真实桌面原位翻译弹窗、语言包首次下载提示 |
| 选区置顶、二维码识别、原生长截图 | 缩放几何、二维码编解码、长截图 7 种完成模式（异步停流）均通过自动回归 | 真实桌面滚屏拼接、置顶与二维码实测 |
| 顶部截图收纳条（Tendedero MIT） | 私有结果通道、父进程路由、67 项收纳存储/权限/恢复/防篡改回归通过 | 真实悬停展开、拖拽与系统 Markup 实操 |
| 完整图标（`AppIcon.icns` + `Assets.car`） | 全 10 槽 `.icns`（2.2 MB）+ 编译 `Assets.car`（2.5 MB）+ plist 校验 + 严格深度签名通过 | 实机系统设置录屏/登录项列表目视复核 |

## 环境要求

- Apple Silicon Mac，macOS 14.4 及以上（本机原位翻译需 macOS 15 及以上）。
- Xcode 命令行工具（含 `clang`、`swiftc`、`iconutil`、`actool` 及包含 `Translation` 框架的 macOS SDK）。
- 本机已安装提供所需截图组件的 QQ（脚本仅从本机读取并保留原签名，不分发任何腾讯二进制）。

## 构建与自测

在仓库根目录执行（输出目录必须不存在）：

```sh
# 1. 纯源码严格编译/链接（不复制腾讯组件、不签名、不启动界面）
bash work/compile-source.sh qa/source-check-1128v1

# 2. 构建独立 .app（默认 ad-hoc 签名；本机固定证书可传 TC_SIGN_IDENTITY）
bash work/build.sh candidates/local-1128v1
```

安装包只读检查（不启动 GUI）：

```sh
'/Applications/bro截图.app/Contents/MacOS/TencentCapture' --verify-engine
'/Applications/bro截图.app/Contents/MacOS/TencentCapture' --lifecycle-status
```

## 测试与来源

详见 [1128v1 验证报告](docs/validation-1128v1.md)、[源码校验清单](docs/source-manifest-1128v1.json) 和 [组件与开源来源](docs/third-party.md)。
