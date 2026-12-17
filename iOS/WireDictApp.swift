import SwiftUI

@main
struct WireDictApp: App {
    @StateObject private var session = MobileSession()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            MobileHome(session: session, desk: session.desk)
                .task {
                    session.desk.startBody()
                    session.desk.startSync()
                    #if WIRE_IOS_TESTS && targetEnvironment(simulator)
                        if CommandLine.arguments.contains("--wire-exercise") {
                            await IOSExercise(session: session).run()
                        }
                    #endif
                }
                .onChange(of: phase) { _, value in
                    if value == .active { Task { await session.desk.syncNow() } }
                    if value == .background { Task { await session.desk.cloud.exchange() } }
                }
                .onOpenURL { url in Task { await session.receive([url]) } }
        }
    }
}

struct MobileHome: View {
    @ObservedObject var session: MobileSession
    @ObservedObject var desk: Desk
    @Environment(\.horizontalSizeClass) private var width
    @State private var display = NavigationSplitViewVisibility.all

    var body: some View {
        Group {
            if width == .regular {
                NavigationSplitView(columnVisibility: $display) {
                    pages.navigationSplitViewColumnWidth(min: 300, ideal: 350, max: 450)
                } detail: {
                    NavigationStack {
                        if desk.current.isEmpty {
                            if desk.books.isEmpty {
                                Welcome(session: session, desk: desk)
                            } else {
                                ContentUnavailableView("选择一个词", systemImage: "text.book.closed")
                            }
                        } else {
                            Reader(desk: desk)
                        }
                    }
                }.navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack {
                    pages.navigationDestination(isPresented: $session.reading) { Reader(desk: desk) }
                }
            }
        }
        .tint(Color("AccentColor"))
        .preferredColorScheme(desk.prefs.style == 0 ? nil : desk.prefs.style == 1 ? .light : .dark)
        .sheet(item: $session.picker) { kind in
            CloudPicker(kind: kind) { urls in
                session.picker = nil
                Task { await session.receive(urls) }
            }.ignoresSafeArea()
        }
        .sheet(isPresented: $session.settings) { ReadingSettings(desk: desk) }
        .alert("WireDict", isPresented: Binding(get: { desk.notice != nil }, set: { if !$0 { desk.notice = nil } })) {
            Button("好") { desk.notice = nil }
        } message: {
            Text(desk.notice ?? "")
        }
        .alert("更新同名词典？", isPresented: Binding(get: { session.pending != nil }, set: { _ in })) {
            Button("更新") { session.resolve(replace: true) }
            Button("取消", role: .cancel) { session.resolve(replace: false) }
        } message: {
            Text(session.pendingTitles)
        }
    }

    var pages: some View {
        TabView(selection: $session.page) {
            LookupPane(session: session, desk: desk)
                .tabItem { Label("查词", systemImage: "magnifyingglass") }.tag(MobileSession.Page.search)
            SavedPane(session: session, desk: desk)
                .tabItem { Label("收藏", systemImage: "bookmark") }.tag(MobileSession.Page.saved)
            LibraryPane(session: session, desk: desk)
                .tabItem { Label("词典库", systemImage: "books.vertical") }.tag(MobileSession.Page.library)
        }
        .navigationTitle(session.page == .library ? "词典库" : session.page == .saved ? "收藏" : "WireDict")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if session.page == .library {
                    if !desk.books.isEmpty { EditButton().disabled(desk.importing) }
                    ImportMenu(session: session, desk: desk)
                } else {
                    if !desk.groups.isEmpty {
                        Menu {
                            Picker("词典分组", selection: $desk.group) {
                                Text("全部词典").tag("")
                                ForEach(desk.groups, id: \.self) { g in Text(g).tag(g) }
                            }
                        } label: {
                            Image(
                                systemName: desk.group.isEmpty
                                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        }
                        .accessibilityLabel("切换分组").onChange(of: desk.group) { _, _ in desk.refresh() }
                    }
                    Button {
                        session.settings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }.accessibilityLabel("设置")
                }
            }
        }
    }
}

struct Welcome: View {
    @ObservedObject var session: MobileSession
    @ObservedObject var desk: Desk

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image("BookMark").resizable().scaledToFit().frame(width: 106, height: 106)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 13, y: 7).accessibilityHidden(true)
                VStack(spacing: 10) {
                    Text("导入第一本词典").font(.title2.bold())
                    Text("从「文件」选择本机或云盘中的词典。\n导入后可离线查词。")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                VStack(spacing: 12) {
                    Button {
                        session.picker = .folder
                    } label: {
                        Label("选择词典文件夹", systemImage: "folder").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                    Button {
                        session.picker = .files
                    } label: {
                        Label("选择 MDX 和 MDD", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered)
                }.buttonBorderShape(.capsule).controlSize(.large).disabled(desk.importing)
                CloudHelp()
            }.frame(maxWidth: 350).padding(.horizontal, 24).padding(.top, 54).padding(.bottom, 30)
                .frame(maxWidth: .infinity)
        }.scrollBounceBehavior(.basedOnSize)
    }
}

struct CloudHelp: View {
    @State private var guide = false
    var body: some View {
        Button("找不到云盘？") { guide = true }
            .font(.footnote).buttonStyle(.borderless)
            .sheet(isPresented: $guide) {
                NavigationStack {
                    List {
                        Section("在「文件」中启用云盘") {
                            Text("iCloud 云盘可在系统设置的 Apple 账户中开启。使用 OneDrive、Google 云端硬盘或 Dropbox 时，请先安装对应 App 并登录。")
                            Text("打开「文件」→「浏览」→ 右上角「…」→「编辑」，在「位置」中启用云盘。")
                        }
                        Section("选择词典") {
                            Text("优先选择整个词典文件夹。部分云盘只支持选择文件，可在同一目录中多选 MDX、同名 MDD、编号分卷和 CSS。")
                            Text("若云端文件暂时不可用，请先在「文件」中下载，再重新选择。更新云端词典后可重新导入。")
                        }
                    }.navigationTitle("从云盘导入").navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { guide = false } }
                }.presentationDetents([.medium, .large])
            }
    }
}

struct ImportMenu: View {
    @ObservedObject var session: MobileSession
    @ObservedObject var desk: Desk
    var body: some View {
        Menu {
            Button("选择词典文件夹", systemImage: "folder") { session.picker = .folder }
            Button("选择 MDX 和 MDD", systemImage: "doc.on.doc") { session.picker = .files }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel("导入词典").disabled(desk.importing)
    }
}

struct LookupPane: View {
    @ObservedObject var session: MobileSession
    @ObservedObject var desk: Desk
    @FocusState private var focus: Bool
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        if desk.books.isEmpty && !desk.importing && width != .regular {
            Welcome(session: session, desk: desk)
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(desk.searchBody ? "搜索释义和例句" : "查词", text: Binding(get: { desk.query }, set: { desk.type($0) }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                        .focused($focus).onSubmit {
                            let useCandidate = desk.searchBody || desk.query.contains("*") || desk.query.contains("?")
                            if useCandidate {
                                if let first = desk.suggestions.first { select(first) }
                            } else {
                                select(desk.query)
                            }
                        }
                    if desk.typing { ProgressView().controlSize(.small) }
                    if !desk.query.isEmpty {
                        Button {
                            desk.type("")
                            focus = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("清空")
                    }
                    Divider().frame(height: 19)
                    Menu {
                        Picker("查找范围", selection: $desk.searchBody) {
                            Text("词头").tag(false)
                            Text("全文").tag(true)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(desk.searchBody ? "全文" : "词头").font(.subheadline.weight(.medium))
                            Image(systemName: "chevron.down").font(.caption2)
                        }.fixedSize()
                    }.onChange(of: desk.searchBody) { _, _ in desk.type(desk.query) }
                }.padding(.horizontal, 15).frame(minHeight: 46)
                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 15))
                    .padding(.horizontal, 16).padding(.bottom, 8)
                if desk.active.isEmpty {
                    ContentUnavailableView {
                        Label(desk.books.isEmpty ? "还没有词典" : "没有启用的词典", systemImage: "books.vertical")
                    } actions: {
                        Button("打开词典库") { session.page = .library }
                    }
                } else if desk.options.isEmpty && !desk.typing {
                    if desk.query.isEmpty {
                        ContentUnavailableView(
                            "输入一个词", systemImage: "text.magnifyingglass",
                            description: Text(
                                "\(desk.active.count) 本词典 · \(desk.active.reduce(0){$0+$1.count}.formatted()) 条词目"))
                    } else if desk.searchBody && desk.indexing {
                        ContentUnavailableView("正在建立全文索引", systemImage: "text.book.closed", description: Text(desk.status))
                    } else {
                        ContentUnavailableView.search(text: desk.query)
                    }
                } else {
                    List {
                        Section {
                            ForEach(desk.options, id: \.self) { word in
                                Button {
                                    select(word)
                                } label: {
                                    HStack {
                                        if desk.query.isEmpty { Image(systemName: "clock").foregroundStyle(.secondary) }
                                        Text(word).foregroundStyle(.primary).lineLimit(2)
                                        Spacer()
                                        if desk.favorites.contains(word) {
                                            Image(systemName: "bookmark.fill").font(.footnote).foregroundStyle(.tint)
                                        }
                                        if width != .regular {
                                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }.padding(.vertical, 4).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .listRowBackground(
                                        width == .regular && desk.current == word
                                            ? Color.accentColor.opacity(0.13) : Color.clear
                                    )
                                    .swipeActions {
                                        if desk.query.isEmpty {
                                            Button("移除", role: .destructive) {
                                                desk.prefs.history.removeAll { $0 == word }
                                                desk.save()
                                            }
                                        }
                                        Button(desk.favorites.contains(word) ? "取消收藏" : "收藏") { desk.star(word) }.tint(
                                            .orange)
                                    }
                            }
                        } header: {
                            Text(desk.query.isEmpty ? "最近查询" : desk.searchBody ? "全文匹配" : "候选词")
                        }
                    }.listStyle(.plain).scrollDismissesKeyboard(.immediately)
                }
            }
        }
    }

    func select(_ word: String) {
        focus = false
        session.lookup(word)
    }
}

struct SavedPane: View {
    @ObservedObject var session: MobileSession
    @ObservedObject var desk: Desk
    var body: some View {
        if desk.favorites.isEmpty {
            ContentUnavailableView("还没有收藏", systemImage: "bookmark", description: Text("在词条右上角轻点书签即可收藏。"))
        } else {
            List {
                ForEach(desk.favorites, id: \.self) { word in
                    Button {
                        session.lookup(word)
                    } label: {
                        HStack {
                            Image(systemName: "bookmark.fill").foregroundStyle(.tint)
                            Text(word).foregroundStyle(.primary)
                            Spacer()
                        }.padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.onDelete { indices in
                    desk.prefs.favorites.remove(atOffsets: indices)
                    desk.save()
                }
            }.listStyle(.plain)
        }
    }
}
