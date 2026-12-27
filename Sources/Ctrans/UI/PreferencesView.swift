import SwiftUI

struct PreferencesView: View {
    @ObservedObject var model: TranslatorModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置").font(.system(size: 19, weight: .semibold))
                Spacer()
                Button("使用说明") { model.perform(.guide) }.buttonStyle(.link)
            }.padding(.horizontal, 21).padding(.top, 6).padding(.bottom, 12)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    permissions
                    Hairline()
                    shortcuts
                    Hairline()
                    translation
                    Hairline()
                    general
                    Hairline()
                    HStack {
                        BrandMark().frame(width: 24, height: 24)
                        Text("Ctrans  1.0").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("退出 Ctrans") { model.perform(.quit) }.controlSize(.small)
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 18)
            }
        }
        .task { await model.refreshLanguages() }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("系统权限", symbol: "hand.raised")
            access(.selection, title: "划词翻译", description: "使用辅助功能获取其他应用里的选中文字。")
            access(.screen, title: "截图翻译", description: "授权屏幕录制后，框选区域并在本机识别。")
            SwitchLine("划词后显示「译」按钮", value: $model.preferences.showSelectionButton)
            Text("仅在拖动或双击选中文字后显示，点击按钮才会翻译。")
                .settingsNote()
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                heading("全局快捷键", symbol: "keyboard")
                Spacer()
                Button("恢复默认") { model.preferences.keys = [:] }.buttonStyle(.link).font(.system(size: 12))
            }
            ForEach(QuickAction.allCases) { item in
                HStack(spacing: 8) {
                    Text(item.title)
                    Spacer()
                    if model.conflicts.contains(item) {
                        Text("已被占用").foregroundStyle(Ink.alert).font(.system(size: 11))
                    }
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.preferences[item].modifiers },
                            set: { model.preferences[item].modifiers = $0 }
                        )
                    ) {
                        ForEach(KeyModifiers.allCases) { flags in Text(flags.rawValue).tag(flags) }
                    }
                    .labelsHidden().frame(width: 80).accessibilityLabel(item.title + "修饰键")
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.preferences[item].letter },
                            set: { model.preferences[item].letter = $0 }
                        )
                    ) {
                        ForEach(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map { String($0) }, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 60)
                    .disabled(model.preferences[item].modifiers == .off).accessibilityLabel(item.title + "按键")
                }
            }
            Text("⌃ Control　⌥ Option　⇧ Shift　⌘ Command").settingsNote()
        }
    }

    private var translation: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                heading("翻译服务", symbol: "globe")
                Spacer()
                ProviderMenu(model: model)
            }
            Text(model.provider.detail).settingsNote()
            if model.provider == .apple {
                HStack {
                    Text("简体中文与英语")
                    Spacer()
                    if model.state == .preparing {
                        ProgressView().controlSize(.small)
                        Button("取消") { model.resetWork() }.controlSize(.small)
                    } else if model.applePairInstalled == true {
                        Label("已下载", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.accent)
                    } else {
                        Button("下载语言包") { model.prepareLanguages() }
                            .controlSize(.small).disabled(model.state.busy)
                    }
                }
                if let status = model.appleStatusText {
                    Text(status).settingsNote()
                }
                Text("其他语言可在首次翻译时下载。智能互译将中文译为英语，其他语言译为简体中文。")
                    .settingsNote()
            } else {
                Text("在线选择仅对本次运行生效。重新启动后会使用 Apple 翻译。").settingsNote()
            }
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("使用偏好", symbol: "slider.horizontal.3")
            SwitchLine("保存翻译历史", value: $model.preferences.saveHistory)
            Text("只在本机保留最近 100 条记录。收藏会单独保留，关闭后可在历史页清空旧记录。")
                .settingsNote()
            SwitchLine("放大原文和译文字号", value: $model.preferences.largerText)
            SwitchLine("记住主窗口位置", value: $model.preferences.rememberPosition)
        }
    }

    private func heading(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Ink.accent)
    }

    private func access(_ access: PrivacyAccess, title: String, description: String) -> some View {
        let granted = access == .selection ? model.authorizedSelection : model.authorizedScreen
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(description).settingsNote()
            }
            Spacer(minLength: 0)
            if granted {
                Label("已允许", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12)).foregroundStyle(Ink.accent)
            } else {
                Button("去授权") { model.perform(.requestAccess(access)) }
                    .controlSize(.small).accessibilityLabel("授权" + access.rawValue)
            }
        }
    }
}

private struct SwitchLine: View {
    let title: String
    @Binding var value: Bool
    init(_ title: String, value: Binding<Bool>) { self.title = title; _value = value }
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: $value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

private extension Text {
    func settingsNote() -> some View {
        self.font(.system(size: 12)).foregroundStyle(Ink.muted).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}
