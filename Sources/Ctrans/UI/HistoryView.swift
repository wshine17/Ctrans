import SwiftUI

struct HistoryView: View {
    @ObservedObject var model: TranslatorModel
    @State private var query = ""
    @State private var favorites = false
    @State private var confirmClear = false
    @State private var deleting: TranslationRecord?

    private var displayed: [TranslationRecord] {
        model.history.records.filter { (!favorites || $0.favorite) && $0.matches(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("历史与收藏").font(.system(size: 19, weight: .semibold))
                Spacer()
                Picker("", selection: $favorites) {
                    Text("全部").tag(false)
                    Text("收藏").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 128)
                SymbolButton("trash", "清空未收藏的历史记录") { confirmClear = true }
                    .disabled(!model.history.records.contains { !$0.favorite })
            }
            .padding(.top, 7).padding(.bottom, 13).padding(.horizontal, 21)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                TextField("搜索原文或译文", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                    }
                    .buttonStyle(.plain).accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 10).frame(height: 33)
            .background(Ink.wash, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.rule))
            .padding(.horizontal, 21).padding(.bottom, 15)
            Hairline()
            if displayed.isEmpty {
                VStack(spacing: 11) {
                    Image(
                        systemName: query.isEmpty ? (favorites ? "star" : "clock.arrow.circlepath") : "magnifyingglass"
                    )
                    .font(.system(size: 26)).foregroundStyle(Ink.accent)
                    Text(!query.isEmpty ? "没有找到匹配的记录" : (favorites ? "还没有收藏" : "还没有翻译记录"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(
                        !query.isEmpty
                            ? "试试其他关键词"
                            : (favorites
                                ? "点击译文旁的星标即可收藏"
                                : (model.preferences.saveHistory ? "完成翻译后，可以在这里重新查看。" : "记录已关闭，仍可手动收藏译文。"))
                    )
                    .foregroundStyle(Ink.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(displayed) { item in
                            HistoryLine(model: model, item: item) {
                                if item.favorite { deleting = item } else { model.remove(item) }
                            }
                            Hairline().padding(.leading, 21)
                        }
                    }
                }
            }
            Hairline()
            HStack {
                Text("共 \(displayed.count) 条").monospacedDigit()
                Spacer()
                Label("仅保存在本机", systemImage: "lock")
            }.font(.system(size: 11.5)).foregroundStyle(Ink.muted)
                .padding(.horizontal, 21).frame(height: 35).background(Ink.paper.opacity(0.23))
        }
        .alert("清空历史记录？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { model.clearRecent() }
        } message: {
            Text("所有未收藏的翻译都会被删除，收藏会保留。")
        }
        .alert(
            "删除这条收藏？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { item in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { model.remove(item) }
        } message: { _ in
            Text("这条翻译也会从历史记录中移除。")
        }
    }
}

private struct HistoryLine: View {
    @ObservedObject var model: TranslatorModel
    let item: TranslationRecord
    let remove: () -> Void
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 3) {
            Button {
                model.load(item)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(item.source.title + " → " + item.target.title)
                        Text(item.createdAt, format: .dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
                    }.font(.system(size: 11)).foregroundStyle(Ink.muted)
                    Text(verbatim: item.original).font(.system(size: 14)).lineLimit(1)
                    Text(verbatim: item.translation).font(.system(size: 14, weight: .medium)).lineLimit(2)
                        .foregroundStyle(Ink.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("重新查看这条翻译")
            SymbolButton(
                item.favorite ? "star.fill" : "star", item.favorite ? "取消收藏" : "收藏",
                selected: item.favorite, size: 13
            ) { model.toggleFavorite(item) }
            SymbolButton("doc.on.doc", "复制译文", size: 13) { model.copy(item.translation, message: "译文已复制") }
            SymbolButton("trash", "删除记录", size: 13, action: remove)
        }
        .padding(.leading, 21).padding(.trailing, 14).padding(.vertical, 13)
        .background(hovering ? Ink.paper.opacity(0.48) : Color.clear)
        .onHover { hovering = $0 }
    }
}
