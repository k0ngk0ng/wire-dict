import SwiftUI
import WebKit

struct LibraryPane: View {
    @ObservedObject var session: MobileSession
    @ObservedObject var desk: Desk
    @State private var removing: Book?
    @State private var editing: Book?
    @State private var group = ""

    var body: some View {
        if desk.books.isEmpty && !desk.importing {
            Welcome(session: session, desk: desk)
        } else {
            List {
                if !desk.status.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            if desk.importing && session.total > 0 {
                                ProgressView(value: Double(session.completed), total: Double(session.total))
                            }
                            HStack {
                                ProgressView().controlSize(.small)
                                Text(desk.status).font(.subheadline).lineLimit(2)
                            }
                        }
                    }
                }
                Section {
                    ForEach(desk.books) { book in
                        HStack(spacing: 12) {
                            Image(systemName: "book.closed.fill").font(.title2).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(book.title).font(.headline).lineLimit(2)
                                Text("\(book.count.formatted()) 条 · \(book.files.count - 1) 个资源包").font(.caption)
                                    .foregroundStyle(.secondary)
                                if !book.group.isEmpty { Text(book.group).font(.caption).foregroundStyle(.tint) }
                                if !book.warning.isEmpty { Text(book.warning).font(.caption).foregroundStyle(.orange) }
                            }
                            Spacer()
                            Toggle(
                                "启用" + book.title,
                                isOn: Binding(
                                    get: { book.enabled },
                                    set: { on in
                                        guard let i = desk.books.firstIndex(where: { $0.id == book.id }) else { return }
                                        desk.prefs.books[i].enabled = on
                                        session.saveChanges()
                                    })
                            ).labelsHidden()
                            Menu {
                                Button("设置分组", systemImage: "folder") {
                                    group = book.group
                                    editing = book
                                }
                                Button("移除本地副本", systemImage: "trash", role: .destructive) { removing = book }
                            } label: {
                                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 30, height: 40)
                            }.accessibilityLabel("管理" + book.title)
                        }.padding(.vertical, 4).disabled(desk.importing)
                            .swipeActions { Button("移除", role: .destructive) { removing = book }.disabled(desk.importing) }
                    }.onMove { from, to in
                        desk.prefs.books.move(fromOffsets: from, toOffset: to)
                        session.saveChanges()
                    }
                } header: {
                    Text("本机 · \(desk.books.count) 本")
                } footer: {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("编辑可调整显示顺序。重新导入同名词典可更新本机副本。")
                        CloudHelp()
                    }
                }
            }
            .alert(
                "移除本地副本？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing
            ) { book in
                Button("移除", role: .destructive) { session.remove(book) }
                Button("取消", role: .cancel) {}
            } message: { book in
                Text("「\(book.title)」的本机副本和索引将移除。云盘原件不受影响。")
            }
            .alert(
                "设置分组", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing
            ) { book in
                TextField("分组名，留空取消分组", text: $group)
                Button("保存") {
                    if let i = desk.books.firstIndex(where: { $0.id == book.id }) {
                        desk.prefs.books[i].group = group.clean
                        session.saveChanges()
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }
}

struct Reader: View {
    @ObservedObject var desk: Desk
    @State private var showSettings = false

    var body: some View {
        VStack(spacing: 0) {
            if desk.results.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 19) {
                            ForEach(Array(desk.results.enumerated()), id: \.element.id) { i, entry in
                                let selected = desk.chosen == entry.id
                                Button {
                                    desk.jump(i)
                                } label: {
                                    Text(entry.book.title).font(.subheadline.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                                        .frame(minHeight: 42).lineLimit(1)
                                        .overlay(alignment: .bottom) {
                                            if selected { Capsule().fill(.tint).frame(height: 2.5) }
                                        }
                                }.id(entry.id)
                            }
                        }.padding(.horizontal, 20)
                    }.onChange(of: desk.chosen) { _, id in withAnimation { proxy.scrollTo(id) } }
                }
                Divider()
            }
            if desk.results.isEmpty {
                if desk.loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        "没有找到「\(desk.current)」", systemImage: "book.closed", description: Text("检查拼写或启用其他词典。"))
                }
            } else {
                MobileArticle(desk: desk)
                    .overlay { if desk.loading { ProgressView().padding().background(.thinMaterial, in: Circle()) } }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    desk.navigate(-1)
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }.disabled(desk.tabs[desk.tab].position <= 0).accessibilityLabel("上一个词")
                Button {
                    desk.navigate(1)
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }.disabled(desk.tabs[desk.tab].position + 1 >= desk.tabs[desk.tab].visits.count).accessibilityLabel("下一个词")
                Button {
                    desk.star(desk.current)
                } label: {
                    Image(systemName: desk.favorites.contains(desk.current) ? "bookmark.fill" : "bookmark")
                }.accessibilityLabel(desk.favorites.contains(desk.current) ? "取消收藏" : "收藏词条")
                Menu {
                    Button("页内查找", systemImage: "magnifyingglass") {
                        desk.web?.findInteraction?.presentFindNavigator(showingReplace: false)
                    }
                    Button("阅读设置", systemImage: "textformat.size") { showSettings = true }
                    ShareLink(item: desk.current)
                } label: {
                    Image(systemName: "ellipsis")
                }.accessibilityLabel("更多")
            }
        }.sheet(isPresented: $showSettings) { ReadingSettings(desk: desk) }
    }
}

struct ReadingSettings: View {
    @ObservedObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @State private var clear = false

    var body: some View {
        NavigationStack {
            Form {
                Section("阅读") {
                    Picker("外观", selection: $desk.prefs.style) {
                        Text("系统").tag(0)
                        Text("浅色").tag(1)
                        Text("深色").tag(2)
                    }.pickerStyle(.segmented)
                    Stepper("字号 \(Int(desk.prefs.font))", value: $desk.prefs.font, in: 12...32, step: 1)
                    Toggle("统一阅读排版", isOn: $desk.prefs.reading)
                    Toggle("双击释义继续查词", isOn: $desk.prefs.doubleClick)
                    Toggle("缺少录音时用系统朗读", isOn: $desk.prefs.voice)
                }
                Section("历史记录") {
                    Toggle("保存历史记录", isOn: $desk.prefs.record)
                    Button("清空历史记录", role: .destructive) { clear = true }
                        .confirmationDialog("清空本机历史记录？", isPresented: $clear, titleVisibility: .visible) {
                            Button("清空", role: .destructive) {
                                desk.prefs.history = []
                                desk.save()
                            }
                        }
                }
                SyncSettings(desk)
                Section("词典") { CloudHelp() }
            }.navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.onDisappear {
            desk.save()
            desk.generation = UUID()
        }.preferredColorScheme(desk.prefs.style == 0 ? nil : desk.prefs.style == 1 ? .light : .dark)
    }
}
