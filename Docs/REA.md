# Easydict 的划词与截图翻译是怎样工作的

本次参考对象为 [tisfeng/Easydict 2.20.0](https://github.com/tisfeng/Easydict/releases/tag/2.20.0)。它是一个开源 macOS 客户端，负责把选区、截图、文字识别和多种翻译服务连接起来。开发 Ctrans 的关键是可靠地取得输入、保护剪贴板、按需获取权限，并让连续查询只显示最新一次结果。

## 分析范围

使用 Reverse Engineer Anything（REA 6.8.0）检查本地 Easydict 2.20.0（构建 62）的应用包，再对照 [GitHub 上对应版本的源码](https://github.com/tisfeng/Easydict/tree/404fce2f9d8e164e1594ecdee77537fd51891944)。本地分析限于静态信息，未启动参考应用跟踪用户操作，未读取其个人词典、历史或凭据。相同版本号不足以证明发布二进制和公开提交逐字节对应。

| 静态检查 | 直接观察到的事实 | 能证明的范围 |
| --- | --- | --- |
| 应用清单 | 标识为 `com.izual.Easydict`，最低系统版本 13.0，`LSUIElement` 为真 | 可作为后台常驻的界面应用启动。具体窗口行为需结合源码判断。 |
| Mach-O | 含 arm64 和 x86_64。本次查看的 arm64 链接项包括 AppKit、Carbon、CoreGraphics、NaturalLanguage、SwiftUI、Translation、Vision | 二进制具备相应依赖。仅据链接项无法推断实际调用顺序。 |
| 资源目录 | 检查到 176 条目录记录，包括 AppleDictionary、Google、MDict、DeepL 等名称 | 只能确认资源条目存在，无法据此断言服务已启用或可用。未提取这些图片作为项目素材。 |
| 桌面应用扫描 | 枚举 422 个条目，探测 15 个文件，跳过 27 个符号链接 | 文件元数据和有限读取范围的快照，未覆盖所有文件内容或运行时行为。 |

## 从用户动作追到源码

| 动作 | 参考项目的实现证据 | Ctrans 的实现取舍 |
| --- | --- | --- |
| 唤起窗口 | [默认按键](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/Easydict/Swift/Feature/Shortcut/Model/ShortcutManager%2BDefault.swift#L21-L29)与[查询窗口](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/Easydict/objc/ViewController/Window/WindowManager/EZWindowManager.m#L267-L348)将输入、取词和截图引向查询界面。 | 使用 ⌃⌥ 组合降低与原应用同时运行时的冲突。主动输入保留窗口位置，快速查询贴近鼠标，置顶后保持位置。 |
| 取得选区 | [选区工作流](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/Easydict/Swift/Utility/EventMonitor/Workflow/SelectionWorkflow.swift#L26-L218)会检查辅助功能选区，并根据条件尝试浏览器脚本或复制等渠道。[浮动按钮](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/Easydict/Swift/Utility/EventMonitor/UI/PopButtonVisibilityController.swift#L24-L53)会响应滚动和指针移动。 | [SelectionService](../Sources/Ctrans/Selection/SelectionService.swift) 将被动手势和主动快捷键分开。前者只读 AX 选区，后者可在接口不支持时尝试复制。焦点切换、安全输入或剪贴板发生额外变化时中断。 |
| 框选区域 | [截图生命周期](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/Easydict/Swift/Feature/Screenshot/Screenshot/Screenshot.swift#L25-L209)涵盖权限、并发保护、分屏覆盖层和隐藏选框后的取图。 | [CaptureService](../Sources/Ctrans/Capture/CaptureService.swift) 在松开鼠标后才向 ScreenCaptureKit 请求选区像素，排除自己的窗口。按显示器缩放比例处理各块区域，在内存中合并。 |
| 图片转文字 | [AppleOCREngine](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/Easydict/Swift/Service/Apple/AppleOCREngine/AppleOCREngine.swift#L44-L130)基于 Vision 选择识别语言、处理候选与后续识别。 | [ScreenTextRecognizer](../Sources/Ctrans/Capture/ScreenTextRecognizer.swift) 在后台运行 Vision，结果可编辑。截图、拖入图片和打开图片共用同一流程。单独取字时只复制文字。 |
| 调用翻译 | [TranslationView](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/Easydict/Swift/Service/Apple/AppleTranslation/TranslationView.swift#L14-L28)承载系统会话，[TranslationManager](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/Easydict/Swift/Service/Apple/AppleTranslation/TranslationManager.swift#L23-L58)协调请求与响应。 | [TranslationEngine](../Sources/Ctrans/Translation/TranslationEngine.swift) 为请求分配独立标识，取消旧任务，限制会话生命周期。默认使用 Apple，第三方在线服务由用户主动确认。 |

## 复核与边界

- **已验证**　在 macOS 15.8.1 的 Apple Silicon 机器上，50 项 XCTest 通过。另用合成文本检查系统服务入口、键盘操作、窗口恢复与浅深色界面。将[示例图](../Packaging/OCR-Sample.png)交给 Vision，再把识别出的英文发给 MyMemory，实际返回「图书馆九点开门。」。
- **待人工验收**　系统辅助功能授权后的真实跨应用选区、授予屏幕录制权限后的取图，以及 Apple 中英语包下载后的离线翻译。已独立测试选框事件与图片识别。macOS 26 的玻璃控件已编译，实机观察范围为 macOS 15。
- **范围差异**　Ctrans 的最低版本为 macOS 15，聚焦划词、截图和常用翻译。浏览器脚本、MDict 导入与完整多引擎聚合未纳入本版。界面、图标和源代码均为独立实现。参考项目的许可见 [GNU GPL v3](https://github.com/tisfeng/Easydict/blob/404fce2f9d8e164e1594ecdee77537fd51891944/LICENSE)。

## 静态证据索引

主可执行文件的 SHA-256 为 `1865a35b65fee557641931b72fb67286e5188a32dfbcc1630a7ba38e39d424e1`。该值仅标识主程序。资源与目录检查各有独立证据，以下编号用于和本地 REA 记录对照。原始记录、参考应用及其代码副本均未纳入本仓库。

| REA 操作 | 记录标识 |
| --- | --- |
| `inspect-plist` | `ev_ac3d39dd3efec479becf9a66b888cdbc48d661cd43ddf1964cd3e86936afc498` |
| `inspect-macho` | `ev_bf089bcaaad7f661ef5b037540abc77fee8d47eee31133323f9e93280e2873c4` |
| `inspect-asset-catalog` | `ev_4a76ec4cdc86352c6f9ade04c9b80cf4498d1eb184d51a3cb4ae9a2828275502` |
| `inspect-desktop-application` 目录证据 | `ev_efa4d49d8055a2329c92dc4fd9c19c21cafbeabffa49f5a748f78eaf4beca81d` |
