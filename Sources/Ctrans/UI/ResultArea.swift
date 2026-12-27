import SwiftUI

struct ResultArea: View {
    @ObservedObject var model: TranslatorModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 3) {
                ProviderMenu(model: model)
                Spacer(minLength: 4)
                if let record = model.result {
                    Text(record.source.title + " → " + record.target.title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Ink.muted)
                        .lineLimit(1)
                        .padding(.trailing, 6)
                    ReadButton(
                        reader: model.reader, text: record.translation, language: record.target, side: .translated)
                    SymbolButton(
                        model.currentIsFavorite ? "star.fill" : "star",
                        model.currentIsFavorite ? "取消收藏" : "收藏译文", selected: model.currentIsFavorite
                    ) {
                        model.toggleFavorite(record)
                    }
                    SymbolButton("doc.on.doc", "复制译文  ⇧⌘C") { model.copy(record.translation, message: "译文已复制") }
                } else if model.provider == .online {
                    Label("在线翻译", systemImage: "network")
                        .foregroundStyle(Ink.alert).font(.system(size: 12))
                } else if model.state == .ready {
                    Label("本机处理", systemImage: "lock")
                        .foregroundStyle(Ink.muted).font(.system(size: 11.5))
                        .help("截图识别、系统词典和 Apple 翻译在这台 Mac 上运行")
                }
            }
            .frame(height: 31)
            .padding(.horizontal, 19)
            .padding(.top, 12)

            if model.state == .ready && model.result == nil && model.dictionary == nil {
                WelcomeActions(model: model)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        if let meaning = model.dictionary, case .needsLanguages = model.state {
                            DictionarySection(model: model, text: meaning, showRule: false)
                            Hairline()
                            content
                        } else {
                            content
                            if let meaning = model.dictionary {
                                DictionarySection(model: model, text: meaning)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 27).padding(.top, 8).padding(.bottom, 21)
                }
                .id(model.result?.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .ready:
            if let item = model.result {
                if item.provider != model.provider {
                    Text("已保存的译文 · " + item.provider.title)
                        .font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
                Text(verbatim: item.translation)
                    .font(.system(size: model.outputSize, weight: .regular))
                    .foregroundStyle(Ink.primary)
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: item.target == .ar ? .trailing : .leading)
            }
        case .translating, .preparing, .readingImage:
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(model.state == .readingImage ? "正在识别图片中的文字…" : (model.state == .preparing ? "正在准备语言包…" : "正在翻译…"))
                    .font(.system(size: 14)).foregroundStyle(Ink.muted)
            }
            .padding(.vertical, 6)
        case let .needsLanguages(source, target):
            VStack(alignment: .leading, spacing: 11) {
                Text("首次使用" + source.title + " → " + target.title + "，需下载系统语言包。")
                    .font(.system(size: 13)).foregroundStyle(Ink.muted)
                HStack(spacing: 15) {
                    Button("下载并翻译") { model.translate(allowDownload: true) }.buttonStyle(PrimaryStyle(compact: true))
                    Button("改用在线翻译") { model.selectProvider(.online) }.buttonStyle(.link)
                }
            }
        case let .failed(message):
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(Ink.alert).padding(.top, 1)
                    Text(message).font(.system(size: 14)).lineSpacing(3)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 15) {
                    if let permission = model.permissionHint {
                        Button("打开" + permission.rawValue + "设置") { model.perform(.openPrivacy(permission)) }
                            .buttonStyle(PrimaryStyle(compact: true))
                        if permission == .screen {
                            Button("从图片翻译") { model.perform(.openImage) }.buttonStyle(.link)
                        } else {
                            Button("粘贴并翻译") { model.perform(.paste) }.buttonStyle(.link)
                        }
                    } else {
                        if model.canRetryTranslation {
                            Button("再试一次") { model.translate() }.buttonStyle(PrimaryStyle(compact: true))
                            Button(model.provider == .apple ? "改用在线翻译" : "改用 Apple 翻译") {
                                model.selectProvider(model.provider == .apple ? .online : .apple)
                            }.buttonStyle(.link)
                        }
                        Button("使用说明") { model.perform(.guide) }.buttonStyle(.link)
                    }
                }
            }
        }
    }
}

struct ProviderMenu: View {
    @ObservedObject var model: TranslatorModel
    var body: some View {
        Menu {
            ForEach(TranslationProvider.allCases) { service in
                Button {
                    model.selectProvider(service)
                } label: {
                    let name = service == .apple ? "Apple 翻译 · 本机" : "MyMemory · 在线"
                    if service == model.provider { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.provider == .apple ? "apple.logo" : "globe")
                    .font(.system(size: 14, weight: .medium))
                    .offset(y: -0.5)
                Text(model.provider.title).font(.system(size: 13, weight: .semibold))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.muted)
            }
            .foregroundStyle(Ink.deep)
            .padding(.vertical, 4)
        }
        .fixedSize()
        .menuStyle(.borderlessButton).menuIndicator(.visible)
        .padding(.leading, 4)
        .help(model.provider.detail)
        .accessibilityLabel("翻译服务，" + model.provider.title)
    }
}

private struct DictionarySection: View {
    @ObservedObject var model: TranslatorModel
    let text: String
    var showRule = true
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if showRule { Hairline() }
            HStack {
                Label("系统词典", systemImage: "book.closed")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.deep)
                Spacer()
                if text.count > 130 || text.filter({ $0 == "\n" }).count > 2 {
                    Button(expanded ? "收起" : "展开") { expanded.toggle() }
                        .buttonStyle(.link).font(.system(size: 12))
                }
                SymbolButton("doc.on.doc", "复制词典释义", size: 12) {
                    model.copy(text, message: "释义已复制")
                }.padding(.trailing, -5)
            }
            Text(verbatim: text)
                .font(.system(size: model.preferences.largerText ? 17 : 14))
                .lineSpacing(4)
                .lineLimit(expanded ? nil : 3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WelcomeActions: View {
    @ObservedObject var model: TranslatorModel
    var body: some View {
        HStack(spacing: 0) {
            WelcomeLink(model: model, action: .selection)
            Rectangle().fill(Ink.rule).frame(width: 1, height: 79)
            WelcomeLink(model: model, action: .screenshot)
        }
        .padding(.horizontal, 19)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct WelcomeLink: View {
    @ObservedObject var model: TranslatorModel
    let action: QuickAction
    @State private var hovered = false
    var body: some View {
        Button {
            if model.conflicts.contains(action) {
                model.page = .settings
            } else if action == .selection {
                if model.authorizedSelection {
                    let binding = model.preferences[.selection]
                    if binding.modifiers != .off {
                        model.notify("在其他应用选中文字，再按 " + binding.display)
                    } else if model.preferences.showSelectionButton {
                        model.notify("在其他应用选中文字，再点击旁边的「译」。")
                    } else {
                        model.page = .settings
                    }
                } else {
                    model.perform(.requestAccess(.selection))
                }
            } else {
                model.perform(.quick(.screenshot))
            }
        } label: {
            VStack(spacing: 9) {
                Illustration(selection: action == .selection)
                    .frame(width: 96, height: 54)
                    .scaleEffect(hovered ? 1.045 : 1)
                    .accessibilityHidden(true)
                Text(action.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(hovered ? Ink.accent : Ink.primary)
                if model.conflicts.contains(action) {
                    Text("快捷键冲突，点此修改").font(.system(size: 11)).foregroundStyle(Ink.alert)
                } else {
                    KeyCap(combo: model.preferences[action].display)
                }
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.14), value: hovered)
        .help(action == .selection ? "在其他应用选中文字，点击浮动的「译」或按快捷键" : "拖动框选屏幕内容，识别后翻译")
    }
}

/// The two drawings double as instructions. They are vector artwork, so they stay sharp at any scale.
private struct Illustration: View {
    let selection: Bool
    var body: some View {
        ZStack {
            if selection {
                RoundedRectangle(cornerRadius: 4).fill(Ink.selection).frame(width: 62, height: 25)
                Text("Hello").font(.system(size: 18, weight: .medium, design: .serif)).foregroundStyle(Ink.deep)
                ForEach([-1.0, 1.0], id: \.self) { edge in
                    Rectangle().fill(Ink.accent).frame(width: 1.4, height: 28).offset(x: 31 * edge)
                    Circle().fill(Ink.accent).frame(width: 6, height: 6).offset(x: 31 * edge, y: 15 * edge)
                }
                Image(systemName: "cursorarrow").font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Ink.deep).shadow(color: Ink.paper, radius: 1)
                    .offset(x: 20, y: 15)
            } else {
                RoundedRectangle(cornerRadius: 5).fill(Ink.paper)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.illustration, lineWidth: 1.2))
                    .frame(width: 56, height: 37)
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(Ink.illustration).frame(width: 36, height: 3)
                    Capsule().fill(Ink.accent).frame(width: 40, height: 3)
                    Capsule().fill(Ink.illustration).frame(width: 26, height: 3)
                }
                ForEach(0..<4, id: \.self) { corner in
                    Path { path in
                        path.move(to: .init(x: 12, y: 0))
                        path.addLine(to: .init(x: 5, y: 0))
                        path.addQuadCurve(to: .init(x: 0, y: 5), control: .zero)
                        path.addLine(to: .init(x: 0, y: 12))
                    }.stroke(Ink.accent, style: .init(lineWidth: 2.3, lineCap: .round))
                        .frame(width: 68, height: 46)
                        .scaleEffect(x: corner % 2 == 0 ? 1 : -1, y: corner < 2 ? 1 : -1)
                }
            }
        }
    }
}
