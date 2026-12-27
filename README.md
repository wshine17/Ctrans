<p align="center"><img src="Docs/Images/AppIcon.png" alt="银灰玻璃质感的 Ctrans 图标" width="100"></p>
<h1 align="center">Ctrans</h1>
<p align="center">在 Mac 上选中一句话，或框住图片里的一行字，就地查看译文。</p>

<p align="center">
  <img src="Docs/Images/Main.png" alt="Ctrans 主窗口和划词、截图入口" width="48%">
  <img src="Docs/Images/OCR.png" alt="通过 Vision 识别英文例句，使用 MyMemory 译成中文" width="48%">
</p>

**当前为本地验收版。** 仓库保留源码、测试、设计资源和文档。应用包仅留在本机，尚未发布。

## 快速上手

| 操作 | 默认快捷键 | 使用方式 |
| --- | --- | --- |
| 划词翻译 | ⌃⌥D | 在其他应用选中文字，再按快捷键。也可以直接点选区旁的「译」。 |
| 截图翻译 | ⌃⌥S | 拖选区域，松开后识别并翻译。按 Esc 或点右键取消。 |
| 输入翻译 | ⌃⌥A | 输入或粘贴文字，按 Return 翻译，按 Shift + Return 换行。 |
| 截图取字 | ⌃⌥C | 框选后将识别结果复制到剪贴板，跳过翻译。 |

⌃ 为 Control，⌥ 为 Option。四组按键都可在设置里更换或关闭。关闭窗口后，单击菜单栏的气泡可重新打开，右键可退出。

- 首次跨应用划词需授予「辅助功能」，屏幕框选需授予「屏幕与系统音频录制」。请从 Ctrans 的设置页进入对应的系统设置。
- 没有屏幕权限也可以把[验收图片](Packaging/OCR-Sample.png)拖进窗口，或按 ⌘O 打开。识别结果应为 `The library opens at nine.`，可以在输入框里校正。
- 默认使用 Apple 翻译。若显示「下载并翻译」，请先在系统提示中确认下载语言包。可用语种取决于 macOS 和所选语言组合。自动方向为中文译英语，其他语言译简体中文。
- 点击「试试查词」可查本机词典。词库由 macOS「词典」应用管理。可复制、朗读、收藏或搜索译文，也可将窗口置顶。

在本地打开[使用与验收指南](Docs/Ctrans-使用与验收指南.html)即可直接练习划词和截图。另见[深色模式预览](Docs/Images/Dark.png)和 [Easydict 的 REA 分析](Docs/REA.md)。

## 数据与权限

截图与导入的图片由 Vision 在本机识别。应用不会把截图写成文件。选区旁的「译」按钮只通过辅助功能读取选区，点击前不触发翻译。主动按划词快捷键时，若来源应用不提供选区接口，Ctrans 可能模拟复制，随后尝试恢复原剪贴板。安全输入状态下暂停取词。

默认引擎使用系统翻译，简繁体转换在本机完成。只有主动选择并确认 **MyMemory** 后，才会将待译文字、源语言和目标语言发给该服务，文字可能来自选区或 OCR。重启后恢复 Apple 翻译。请留意 [MyMemory 使用限额](https://mymemory.translated.net/doc/usagelimits.php)，敏感文本请使用本机翻译。

历史记录默认开启。原文、译文和收藏保存在本机用户目录的 `~/Library/Application Support/app.ctrans.mac/History.json`，没有单独加密。普通记录最多保留 100 条，收藏单独保留。可在设置中关闭记录，清空普通历史后仍可逐项删除收藏。

## 从源码运行

目标系统为 macOS 15 及以上。本次验证使用 Apple Silicon、macOS 15.8.1 和 Xcode 26.2。请选用含 macOS 26 SDK 的 Xcode，以编译新系统的玻璃控件分支。工程使用 Swift Package Manager 和系统框架，无第三方包依赖。

```sh
./Scripts/swift-local.sh test -j 6 -Xswiftc -warnings-as-errors
./Scripts/package.sh
open dist/Ctrans.app
```

打包脚本仅生成本地临时签名的应用，未使用 Developer ID 或 Apple 公证。更新前建议退出旧版，重新构建后系统可能要求重新授权。

## 开发与验证

- [App](Sources/Ctrans/App) 管理菜单栏、窗口位置、权限提示和服务入口。[UI](Sources/Ctrans/UI) 提供银灰色面板，并跟随系统深浅外观与「降低透明度」设置。
- [Selection](Sources/Ctrans/Selection) 负责选区、快捷键、剪贴板保护和系统词典。[Capture](Sources/Ctrans/Capture) 负责选框、多显示器坐标、ScreenCaptureKit 与 Vision。
- [Translation](Sources/Ctrans/Translation) 负责语言检测、翻译会话、分段与网络响应校验。[Core](Sources/Ctrans/Core) 管理任务取消、文件读取、朗读、历史和设置。
- [Tests](Tests/CtransTests) 使用合成输入和测试剪贴板。常规测试无需向第三方发送文字。在有图形会话的 Mac 上可以追加以下界面检查。

```sh
./Scripts/swift-local.sh build -j 6 -Xswiftc -warnings-as-errors
.build/debug/Ctrans --ui-audit
```

调试检查会打开窗口并将应用自身的渲染结果写入 `.work/ui/`。在命令末尾加 `--online-sample` 会把验收图片中的公开英文例句发给 MyMemory，以检查整条在线翻译路径。正式构建不包含此入口。修改指南模板或图标后，运行 `python3 Scripts/render-guide.py` 重新生成独立指南。
