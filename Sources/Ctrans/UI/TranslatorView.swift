import SwiftUI
import UniformTypeIdentifiers

struct TranslatorView: View {
    @ObservedObject var model: TranslatorModel
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 0) {
            TitleStrip(model: model)
            switch model.page {
            case .translate:
                LanguageBar(model: model)
                GeometryReader { proxy in
                    VStack(spacing: 0) {
                        InputArea(model: model)
                            .frame(
                                height: model.compact
                                    ? max(105, min(220, proxy.size.height * 0.36))
                                    : max(119, min(350, proxy.size.height * 0.435))
                            )
                            .background(WritingSurface())
                            .padding(.horizontal, 12)
                            .padding(.top, 2)
                        ResultArea(model: model)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            case .history: HistoryView(model: model)
            case .settings: PreferencesView(model: model)
            }
        }
        .frame(minWidth: 436, minHeight: model.compact ? 371 : 433)
        .background(PanelFinish())
        .foregroundStyle(Ink.primary)
        .tint(Ink.accent)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Ink.paper).padding(.horizontal, 15).padding(.vertical, 8)
                    .background(Ink.primary, in: Capsule()).padding(.horizontal, 12).padding(.bottom, 17)
                    .shadow(color: .black.opacity(0.11), radius: 5, y: 3)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if dropping {
                ZStack {
                    RoundedRectangle(cornerRadius: 13)
                        .fill(Ink.paper.opacity(0.96))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13).strokeBorder(
                                Ink.accent, style: .init(lineWidth: 2, dash: [7, 4])))
                    Label("松开以翻译文字或图片", systemImage: "arrow.down.doc")
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(Ink.accent)
                }.padding(9).allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.14), value: model.toast)
        .onDrop(of: [.fileURL, .image, .plainText], isTargeted: $dropping) { items in
            DropReader.accept(items, model: model)
        }
        .translationHost(model.engine)
        .ignoresSafeArea()
    }
}

private struct TitleStrip: View {
    @ObservedObject var model: TranslatorModel
    var body: some View {
        ZStack {
            WindowDragArea()
            HStack(spacing: 4) {
                Spacer()
                HStack(spacing: 1) {
                    SymbolButton("clock.arrow.circlepath", "历史与收藏  ⌘Y", selected: model.page == .history, size: 14.5) {
                        model.page = model.page == .history ? .translate : .history
                    }
                    SymbolButton(
                        model.pinned ? "pin.fill" : "pin", model.pinned ? "取消置顶  ⌘P" : "窗口置顶  ⌘P",
                        selected: model.pinned
                    ) {
                        model.perform(.pin)
                    }
                    SymbolButton("gearshape", "设置  ⌘,", selected: model.page == .settings, size: 15) {
                        model.page = model.page == .settings ? .translate : .settings
                    }
                }
                .padding(.horizontal, 3).padding(.vertical, 2).floatingSurface()
            }
            .padding(.trailing, 12)
            if model.page == .translate {
                Text("Ctrans").font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.deep)
                    .allowsHitTesting(false)
            } else {
                Button {
                    model.page = .translate
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.backward").font(.system(size: 11, weight: .bold))
                        Text("返回翻译").font(.system(size: 13, weight: .medium))
                    }.padding(.horizontal, 9).frame(height: 29)
                }.buttonStyle(ToolStyle()).help("返回翻译  Esc")
            }
        }
        .frame(height: model.compact ? 42 : 48)
    }
}

private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.zoom(nil) } else { window?.performDrag(with: event) }
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

struct BrandMark: View {
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable().scaledToFit().accessibilityHidden(true)
    }
}

private struct LanguageBar: View {
    @ObservedObject var model: TranslatorModel

    var body: some View {
        HStack(spacing: 4) {
            languageMenu(source: true).frame(maxWidth: .infinity)
            SymbolButton("arrow.left.arrow.right", "交换语言  ⌘T", size: 14) { model.swap() }.floatingSurface()
            languageMenu(source: false).frame(maxWidth: .infinity)
        }.padding(.horizontal, 25).frame(height: model.compact ? 36 : 44)
    }

    private func languageMenu(source: Bool) -> some View {
        let current = source ? model.preferences.source : model.preferences.target
        let automatic = source ? "自动检测" : "智能互译"
        let title = current == .auto ? automatic : current.title
        return Menu {
            ForEach(TranslateLanguage.allCases) { language in
                if language == .zhHans { Divider() }
                let name = language == .auto ? automatic : language.title
                Button {
                    model.setLanguage(language, source: source)
                } label: {
                    if current == language { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            HStack(spacing: 7) {
                Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Ink.primary)
            }.frame(minHeight: 30).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
        .accessibilityLabel(source ? "原文语言，" + title : "目标语言，" + title)
        .help(source ? "选择原文语言" : "智能互译会将中文译为英语，其他语言译为简体中文")
    }
}

private struct InputArea: View {
    @ObservedObject var model: TranslatorModel
    var body: some View {
        VStack(spacing: 7) {
            ZStack(alignment: .topLeading) {
                SourceEditor(model: model).padding(.trailing, model.input.isEmpty ? 0 : 25)
                if model.input.isEmpty {
                    Text("输入、粘贴或拖入文字和图片")
                        .font(.system(size: model.inputSize))
                        .foregroundStyle(Ink.faint)
                        .padding(.top, 1).allowsHitTesting(false)
                } else {
                    HStack {
                        Spacer()
                        SymbolButton("xmark.circle.fill", "清空  ⌘K", size: 15) { model.clear() }
                            .offset(x: 6, y: -5)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 3) {
                Button {
                    model.perform(.quick(.screenshot))
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "viewfinder").font(.system(size: 15, weight: .medium))
                        Text("截图").font(.system(size: 13, weight: .medium))
                    }.padding(.horizontal, 6).frame(height: 30)
                }
                .buttonStyle(ToolStyle())
                .help("截图翻译  " + model.preferences[.screenshot].display)
                SymbolButton("photo", "打开图片  ⌘O", size: 15) { model.perform(.openImage) }
                SymbolButton("doc.on.clipboard", "粘贴并翻译  ⇧⌘V", size: 15) { model.perform(.paste) }
                if !model.input.isEmpty {
                    ReadButton(
                        reader: model.reader, text: model.trimmed,
                        language: model.result?.source ?? model.preferences.source, side: .original)
                    SymbolButton("doc.on.doc", "复制原文") { model.copy(model.input, message: "原文已复制") }
                }
                Spacer(minLength: 0)
                if model.input.isEmpty {
                    Button("试试查词") { model.useExample() }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Ink.accent).padding(.trailing, 9)
                        .help("查询单词 light，试用离线词典")
                } else if model.transcription {
                    Label("已识别", systemImage: "text.viewfinder")
                        .font(.system(size: 11)).foregroundStyle(Ink.muted)
                        .padding(.trailing, 8).lineLimit(1)
                } else {
                    Text("\(model.input.count) 字").font(.system(size: 11)).foregroundStyle(Ink.faint)
                        .lineLimit(1).padding(.trailing, 9)
                }
                if model.state.busy {
                    Button {
                        model.resetWork()
                    } label: {
                        Label("取消", systemImage: "stop.fill")
                    }
                    .buttonStyle(PrimaryStyle())
                } else {
                    Button {
                        model.retry()
                    } label: {
                        HStack(spacing: 11) {
                            Text("翻译")
                            Image(systemName: "return").font(.system(size: 11, weight: .medium)).opacity(0.78)
                        }
                    }.buttonStyle(PrimaryStyle())
                        .disabled(model.trimmed.isEmpty)
                        .help("回车翻译，Shift + 回车换行")
                }
            }
            .padding(.leading, -6)
        }
        .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 12)
    }
}
