import ApplicationServices
import SwiftUI

struct SettingsView: View {
    @ObservedObject var desk: Desk
    private var section: Int { desk.settingsPage }
    @State private var pending: Book?
    @State private var clear = false
    let pages = [
        ("词典库", "books.vertical"), ("外观", "textformat.size"), ("取词与发音", "speaker.wave.2"), ("快捷键", "command"),
        ("数据与隐私", "lock"), ("云盘同步", "icloud"),
    ]
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 6) {
                ForEach(pages.indices, id: \.self) { i in
                    Button {
                        desk.settingsPage = i
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: pages[i].1).frame(width: 21).foregroundStyle(.tint)
                            Text(pages[i].0)
                            Spacer()
                        }.padding(9).background(
                            section == i ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10)
                        ).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(12).frame(width: 168).background(.thinMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(pages[section].0).font(.title2.weight(.semibold))
                    Spacer()
                    if section == 0 {
                        Button("从经典版迁移") { desk.owner?.migrate() }
                        Button {
                            desk.owner?.choose()
                        } label: {
                            Label("导入", systemImage: "plus")
                        }.buttonStyle(.borderedProminent).disabled(desk.importing)
                    }
                }
                if section == 0 {
                    library
                } else {
                    Form {
                        switch section {
                        case 1: appearance
                        case 2: integration
                        case 3: shortcuts
                        case 5: SyncSettings(desk)
                        default: privacy
                        }
                    }.formStyle(.grouped).scrollContentBackground(.hidden)
                }
            }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.onChange(of: desk.prefs.style) { _, _ in
            desk.owner?.applyStyle()
            desk.save()
        }
        .onChange(of: desk.prefs.font) { _, _ in
            desk.generation = UUID()
            desk.save()
        }
        .onChange(of: desk.prefs.doubleClick) { _, _ in
            desk.generation = UUID()
            desk.save()
        }
        .onChange(of: desk.prefs.keys) { _, _ in
            desk.owner?.menu()
            desk.save()
        }
        .onChange(of: desk.prefs.wiki) { _, _ in
            desk.owner?.menu()
            desk.save()
        }
        .onChange(of: desk.prefs.menuBar) { _, _ in integrate() }
        .onChange(of: desk.settingsPage) { _, _ in desk.owner?.globalKeys.cancel() }
        .onChange(of: desk.prefs.record) { _, _ in desk.save() }
        .onChange(of: desk.prefs.voice) { _, _ in
            desk.generation = UUID()
            desk.save()
        }
    }

    func integrate() {
        desk.owner?.configureIntegration()
        desk.save()
    }

    var library: some View {
        VStack {
            if desk.books.isEmpty {
                ContentUnavailableView("尚未导入词典", systemImage: "books.vertical", description: Text("请选择 MDX 文件或包含词典的文件夹"))
            } else {
                List {
                    ForEach($desk.prefs.books) { $book in
                        HStack(spacing: 12) {
                            Image(systemName: "book.closed.fill").font(.title2).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(book.title).fontWeight(.medium).lineLimit(1)
                                Text("\(book.count.formatted()) 条 · \(book.files.count-1) 个资源包").font(.caption)
                                    .foregroundStyle(.secondary)
                                if !book.warning.isEmpty { Text(book.warning).font(.caption).foregroundStyle(.orange) }
                            }
                            Spacer()
                            TextField("未分组", text: $book.group).frame(width: 84).onChange(of: book.group) { _, _ in
                                desk.save()
                            }.onSubmit { desk.refresh() }
                            Toggle("启用", isOn: $book.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                                .onChange(of: book.enabled) { _, _ in
                                    desk.save()
                                    desk.refresh()
                                }
                            Menu {
                                Button("上移") { move(book, -1) }
                                Button("下移") { move(book, 1) }
                                Button("在访达中显示副本") {
                                    NSWorkspace.shared.activateFileViewerSelecting([desk.shelf.path(book, 0)])
                                }
                                Button("从原路径更新") { Task { await desk.add([URL(fileURLWithPath: book.origin)]) } }.disabled(
                                    desk.importing)
                                Divider()
                                Button("从词典库移除…", role: .destructive) { pending = book }
                            } label: {
                                Image(systemName: "ellipsis.circle").font(.title3)
                            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }.padding(.vertical, 8)
                    }.onMove { from, to in
                        desk.prefs.books.move(fromOffsets: from, toOffset: to)
                        changed()
                    }
                }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 13))
                    .confirmationDialog(
                        "从词典库移除这本词典？原文件不变。",
                        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                        titleVisibility: .visible
                    ) {
                        Button("移除", role: .destructive) {
                            if let book = pending {
                                desk.prefs.books.removeAll { $0.id == book.id }
                                changed()
                                desk.sources.forget(book)
                                do {
                                    try FileManager.default.trashItem(at: desk.shelf.folder(book), resultingItemURL: nil)
                                } catch { desk.notice = error.localizedDescription }
                            }
                        }
                    }
            }
            HStack {
                Text(desk.status.isEmpty ? "共 \(desk.books.count) 本" : desk.status).font(.callout).foregroundStyle(
                    .secondary)
                Spacer()
                Button("打开数据目录") { NSWorkspace.shared.open(desk.config.deletingLastPathComponent()) }
            }
        }
    }

    func move(_ book: Book, _ n: Int) {
        guard let i = desk.books.firstIndex(of: book), desk.books.indices.contains(i + n) else { return }
        desk.prefs.books.swapAt(i, i + n)
        changed()
    }

    func changed() {
        desk.prefs.order = []
        desk.save()
        desk.refresh()
    }

    @ViewBuilder var appearance: some View {
        Picker("外观", selection: $desk.prefs.style) {
            Text("跟随系统").tag(0)
            Text("浅色").tag(1)
            Text("深色").tag(2)
        }.pickerStyle(.segmented)
        Slider(value: $desk.prefs.font, in: 12...32, step: 1) { Text("字号 \(Int(desk.prefs.font))") }
        Toggle("统一阅读排版", isOn: $desk.prefs.reading)
        Toggle("双击释义中的单词继续查词", isOn: $desk.prefs.doubleClick)
    }

    @ViewBuilder var integration: some View {
        Toggle("在菜单栏显示", isOn: $desk.prefs.menuBar)
        Toggle("没有词典录音时使用系统朗读", isOn: $desk.prefs.voice)
        Section {
            Button("打开辅助功能设置…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
        } footer: {
            Text("使用全局快捷键读取其他应用的选区需要辅助功能权限。也可以在选中文字后使用「服务」菜单，无需监听剪贴板。")
        }
    }

    @ViewBuilder var shortcuts: some View {
        if let owner = desk.owner {
            Section("全局快捷键") { GlobalKeyRows(keys: owner.globalKeys) }
        }
        Section {

            ForEach(Application.commands, id: \.0) { item in
                LabeledContent(item.1) {
                    Text("⌘")
                    TextField(
                        "",
                        text: Binding(
                            get: { desk.prefs.keys[item.0] ?? item.2 },
                            set: { value in
                                if value.isEmpty || value.count == 1 && value.first?.isASCII == true {
                                    desk.prefs.keys[item.0] = value
                                }
                            })
                    ).frame(width: 50).textFieldStyle(.roundedBorder)
                }
            }
            Button("恢复默认快捷键") { desk.prefs.keys = [:] }
        } footer: {
            Text("输入大写字母表示同时按住 ⇧。按 ⌘1 至 ⌘9 可跳转到对应词典。")
        }
    }

    @ViewBuilder var privacy: some View {
        Toggle("保存查询历史", isOn: $desk.prefs.record)
        Toggle("显示维基百科查询入口", isOn: $desk.prefs.wiki)
        Button("清空历史记录…") { clear = true }.confirmationDialog("清空新版全部历史记录？", isPresented: $clear) {
            Button("清空", role: .destructive) {
                desk.prefs.history = []
                desk.save()
            }
        }
        Button("导出历史和收藏…") {
            let dialog = NSSavePanel()
            dialog.nameFieldStringValue = "WireDict.json"
            if dialog.runModal() == .OK, let url = dialog.url {
                do {
                    try JSONEncoder().encode(["history": desk.history, "favorites": desk.favorites]).write(
                        to: url, options: .atomic)
                } catch { desk.notice = error.localizedDescription }
            }
        }
        Text("查词和索引在本机完成。只有主动打开外部链接或维基百科时才会交给浏览器。").foregroundStyle(.secondary)
    }
}
