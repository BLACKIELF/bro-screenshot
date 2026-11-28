# bro截图 1.0（1128v1）自动验证说明

日期：2026-11-28（macOS 27.0 / Build 26A428 / Apple Silicon）。

## 自动测试与构建结果

| 阶段 | 验证内容 | 结果 |
|---|---|---|
| 1 | 严格源码编译/链接（ObjC/C `-Wall -Wextra -Werror`，Swift `-warnings-as-errors`） | PASS |
| 2 | 附加工具栏几何（49,523 项断言含 10,000 组随机无重叠对照）+ 20 项窗口更新集成 | PASS |
| 3 | 原生主工具栏 `TCNativeToolbarOrigin` 与 `FindToolbarPositionHook`（底边翻转、Dock 避让、精确 44pt 窄条、多屏满屏移至邻屏、负坐标副屏全局屏幕坐标校验）+ WeChat/WeChat2 识别与 8 态决策表 | PASS |
| 4 | 会话生命周期回归（取消、崩溃、挂起、SIGSTOP、父退出守护、FD 冲突、各处理阶段）+ 置顶缩放几何 | PASS |
| 5 | Tendedero 收纳集成（私有结果通道、父路由、67 项收纳存储/跨进程恢复/权限与防篡改测试） | PASS |
| 6 | 原位翻译几何、框外像素零篡改、深浅背景色匹配、超长报错、实时 Vision OCR 往返 | PASS |
| 7 | 二维码/敏感信息分析、像素马赛克数学校验、原生长截图 7 种完成模式（异步停流） | PASS |
| 8 | 原生 `imageEdited` / `captureDidFinish:` 1×/2× 导出、撤销/重做及完整私有 ABI（含 `findToolbarPosition`） | PASS |
| 9 | `BroOCRHelper` 异常输入与父进程退出自动清理测试 | PASS |
| 10 | 候选构建、10 槽 `AppIcon.icns`（2.2 MB）+ `Assets.car`（2.5 MB）、plist lint、`codesign --verify --deep --strict`、`--verify-engine` | PASS |

## 验证边界

- 上述自动化套件覆盖编译、几何、像素、私有 ABI、进程监管、存储与本机签名安装校验，**不替代真实桌面实操验收**（如实体按下 ⌘⌃A 框选、实机颜色面板点击、首次翻译语言包下载确认、实机滚屏长截图与登录重启恢复）。
- 单显示器 100% 满屏选区在几何上不存在零重叠显示位置：此时 4 键附加条隐藏，原生主工具栏保留于 `visibleFrame` 右下角（避开 Dock）以保持保存/标注可用；导出像素由视图树生成，仍不含任何工具栏。
- 非交互式实译测试脚本 `test-image-translation-live.swift` 未越权触发语言包下载；应用界面内首次翻译由 macOS 正常弹出下载确认。
