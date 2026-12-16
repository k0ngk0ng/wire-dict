import SwiftUI
import WebKit

struct SymbolButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hover = false
    init(_ symbol: String, _ label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 32, height: 30)
                .background(hover ? Color.primary.opacity(0.08) : Color.clear, in: Capsule())
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).help(label).onHover { hover = $0 }
    }
}

struct SearchBox: NSViewRepresentable {
    @ObservedObject var desk: Desk
    final class Delegate: NSObject, NSSearchFieldDelegate {
        let desk: Desk
        var focus = -1
        init(_ desk: Desk) { self.desk = desk }
        @MainActor func controlTextDidChange(_ event: Notification) {
            if let field = event.object as? NSSearchField, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
                desk.type(field.stringValue)
            }
        }
        @MainActor func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.moveUp(_:)): desk.move(-1)
            case #selector(NSResponder.moveDown(_:)): desk.move(1)
            case #selector(NSResponder.insertNewline(_:)): desk.commit()
            case #selector(NSResponder.cancelOperation(_:)): desk.type("")
            default: return false
            }
            return true
        }
    }
    func makeCoordinator() -> Delegate { Delegate(desk) }
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.controlSize = .large
        field.font = .systemFont(ofSize: 15)
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.focusRingType = .none
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != desk.query && (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = desk.query
        }
        field.placeholderString = desk.section != .search ? "筛选" + desk.section.rawValue : desk.searchBody ? "搜索释义和例句" : "查词"
        if context.coordinator.focus != desk.focus {
            context.coordinator.focus = desk.focus
            DispatchQueue.main.async {
                field.window?.makeFirstResponder(field)
                field.selectText(nil)
            }
        }
    }
}

struct SidePane: View {
    @ObservedObject var desk: Desk
    @State private var hovered: Int?
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                SymbolButton("sidebar.left", "收起侧栏") { desk.collapsed = true }
            }.frame(height: 44)
            SearchBox(desk: desk).frame(height: 36).padding(.vertical, 6)
            let words = desk.options
            HStack {
                Text(
                    desk.section != .search
                        ? desk.section.rawValue : desk.query.isEmpty ? "最近查询" : desk.searchBody ? "全文搜索" : "候选词"
                )
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if desk.typing { ProgressView().controlSize(.small) }
                if desk.section != .search {
                    Button("返回查词") {
                        desk.type("")
                        desk.focusSearch()
                    }.buttonStyle(.link)
                }
            }.padding(.horizontal, 10).frame(height: 38)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(words.indices, id: \.self) { i in
                            let word = words[i]
                            let selected = i == desk.selection || (desk.selection == -1 && word == desk.current)
                            Button {
                                desk.selection = i
                                desk.open(word, keepSearch: true)
                            } label: {
                                HStack {
                                    Text(word).font(.system(size: 15, weight: selected ? .medium : .regular)).lineLimit(1)
                                    Spacer()
                                    if selected && desk.results.count > 1 {
                                        Text(String(desk.results.count)).foregroundStyle(.secondary)
                                    }
                                }.padding(.horizontal, 12).frame(height: 32).contentShape(Rectangle())
                                    .background(
                                        selected
                                            ? Color.accentColor.opacity(0.17)
                                            : Color.primary.opacity(hovered == i ? 0.06 : 0),
                                        in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).id(i).onHover { hovered = $0 ? i : nil }
                                .contextMenu {
                                    Button("在新标签页打开") { desk.open(word, background: true) }
                                    Button(desk.favorites.contains(word) ? "取消收藏" : "加入收藏") { desk.star(word) }
                                    if desk.section != .favorite {
                                        Button("从历史记录移除") {
                                            desk.prefs.history.removeAll { $0 == word }
                                            desk.save()
                                        }
                                    }
                                }
                        }
                        if words.isEmpty && !desk.typing && !desk.query.isEmpty {
                            Text("没有匹配结果").foregroundStyle(.secondary).padding(.top, 8)
                        }
                    }
                }.onChange(of: desk.selection) { _, i in reader.scrollTo(max(0, i)) }
                    .onChange(of: words.first) { _, _ in reader.scrollTo(0, anchor: .top) }
            }
            Divider().padding(.vertical, 8)
            if !desk.status.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(desk.status).font(.caption).lineLimit(2)
                    Spacer()
                }.padding(8)
            }
            row(
                desk.searchBody ? "character.book.closed" : "text.magnifyingglass", desk.searchBody ? "返回词头查询" : "全文搜索",
                false
            ) { desk.focusSearch(!desk.searchBody) }
            row("clock.arrow.circlepath", "历史记录", desk.section == .history) { show(.history) }
            row("bookmark", "收藏", desk.section == .favorite) { show(.favorite) }
            row("books.vertical", "词典库", false) {
                desk.settingsPage = 0
                desk.owner?.settings()
            }
        }.padding(.horizontal, 11).padding(.bottom, 13)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.06)))
    }

    func show(_ section: Sidebar) {
        desk.section = section
        desk.searchBody = false
        desk.type("")
        desk.focus += 1
    }

    func row(_ icon: String, _ title: String, _ selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 20)
                Text(title)
                Spacer()
            }.font(.system(size: 14)).padding(.horizontal, 10).frame(height: 34)
                .background(selected ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct ReaderBar: View {
    @ObservedObject var desk: Desk
    var body: some View {
        HStack(spacing: 10) {
            if desk.collapsed { SymbolButton("sidebar.left", "显示侧栏") { desk.collapsed = false }.padding(.leading, 75) }
            HStack(spacing: 0) {
                SymbolButton("chevron.left", "后退") { desk.navigate(-1) }.disabled(desk.tabs[desk.tab].position <= 0)
                SymbolButton("chevron.right", "前进") { desk.navigate(1) }.disabled(
                    desk.tabs[desk.tab].position + 1 >= desk.tabs[desk.tab].visits.count)
            }.padding(3).glassEffect()
            Menu {
                Button("全部词典") {
                    desk.group = ""
                    desk.refresh()
                }
                ForEach(desk.groups, id: \.self) { group in
                    Button(group) {
                        desk.group = group
                        desk.refresh()
                    }
                }
                Divider()
                Button("管理词典和分组…") {
                    desk.settingsPage = 0
                    desk.owner?.settings()
                }
            } label: {
                HStack {
                    Image(systemName: "book")
                    Text(desk.group.isEmpty ? "全部词典" : desk.group).fontWeight(.medium)
                    Image(systemName: "chevron.down").font(.caption)
                }
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Spacer()
            if desk.collapsed { SymbolButton("magnifyingglass", "查词") { desk.focusSearch() } }
            HStack(spacing: 1) {
                Menu {
                    Button("增大字号") { desk.owner?.zoom(1) }
                    Button("减小字号") { desk.owner?.zoom(-1) }
                    Button("还原字号") { desk.owner?.zoom(0) }
                    Divider()
                    Toggle("统一阅读排版", isOn: $desk.prefs.reading)
                } label: {
                    Text("Aa").font(.system(size: 16)).frame(width: 32, height: 30)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Divider().frame(height: 16)
                SymbolButton(desk.favorites.contains(desk.current) ? "bookmark.fill" : "bookmark", "收藏") {
                    desk.star(desk.current)
                }.disabled(desk.current.isEmpty)
            }.padding(3).glassEffect()
            Menu {
                Button("新建标签页") { desk.newTab() }
                Button("页内查找") { desk.findVisible = true }
                Button("快速查词") { desk.owner?.quick(desk.current) }
                Divider()
                Button("导入词典…") { desk.owner?.choose() }
                Button("从经典版迁移…") { desk.owner?.migrate() }
                Button("设置…") {
                    desk.settingsPage = 0
                    desk.owner?.settings()
                }
            } label: {
                Image(systemName: "ellipsis").font(.headline).frame(width: 34, height: 34)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().glassEffect()
        }.frame(height: 52).padding(.horizontal, 14)
    }
}

struct MainView: View {
    @ObservedObject var desk: Desk
    @State private var base: CGFloat?
    @State private var dropping = false
    @FocusState private var finding: Bool

    var body: some View {
        HStack(spacing: 0) {
            if !desk.collapsed {
                SidePane(desk: desk).frame(width: desk.prefs.sidebar).padding(.vertical, 8).padding(.leading, 8)
                Color.clear.frame(width: 7).contentShape(Rectangle()).onHover { inside in
                    if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                }.gesture(
                    DragGesture().onChanged { drag in
                        let start = base ?? desk.prefs.sidebar
                        base = start
                        desk.prefs.sidebar = min(360, max(192, start + drag.translation.width))
                    }.onEnded { _ in
                        base = nil
                        desk.save()
                    })
            }
            VStack(spacing: 0) {
                ReaderBar(desk: desk)
                if desk.tabs.count > 1 { tabBar }
                if desk.findVisible {
                    HStack {
                        Spacer()
                        TextField("在本页查找", text: $desk.findText).frame(width: 215).textFieldStyle(.roundedBorder).focused(
                            $finding
                        ).onSubmit { desk.find() }
                        SymbolButton("chevron.up", "上一个") { desk.find(true) }
                        SymbolButton("chevron.down", "下一个") { desk.find() }
                        Button("完成") {
                            desk.findVisible = false
                            desk.web?.find("") { _ in }
                        }
                    }.padding(.horizontal).onAppear { finding = true }
                }
                if !desk.results.isEmpty { bookBar }
                ZStack {
                    if !desk.results.isEmpty { ArticleView(desk: desk) } else if !desk.loading { empty }
                    if desk.loading { ProgressView().controlSize(.small) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.padding(.top, 6)
        }.background(Color(nsColor: .textBackgroundColor)).ignoresSafeArea()
            .overlay { if dropping { RoundedRectangle(cornerRadius: 24).strokeBorder(.tint, lineWidth: 3).padding(7) } }
            .dropDestination(for: URL.self) { urls, _ in
                Task { await desk.add(urls) }
                return true
            } isTargeted: {
                dropping = $0
            }
            .alert("WireDict", isPresented: Binding(get: { desk.notice != nil }, set: { if !$0 { desk.notice = nil } })) {
                Button("好") { desk.notice = nil }
            } message: {
                Text(desk.notice ?? "")
            }
            .onChange(of: desk.prefs.reading) { _, _ in
                desk.save()
                desk.generation = UUID()
            }
    }

    var empty: some View {
        VStack(spacing: 15) {
            if desk.books.isEmpty {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 105, height: 105)
                Text("WireDict").font(.system(size: 27, weight: .semibold))
                Text("拖入 MDX 词典或词典文件夹").foregroundStyle(.secondary).font(.system(size: 15))
                HStack(spacing: 10) {
                    Button("从经典版迁移") { desk.owner?.migrate() }
                    Button("选择词典…") { desk.owner?.choose() }.buttonStyle(.borderedProminent)
                }.controlSize(.large).padding(.top, 10)
            } else if desk.active.isEmpty {
                Text("没有启用的词典").font(.title2)
                Button("打开词典库") {
                    desk.settingsPage = 0
                    desk.owner?.settings()
                }
            } else if desk.current.isEmpty {
                Image(systemName: "book.pages").font(.system(size: 46, weight: .light)).foregroundStyle(.secondary)
                Text("查一个词").font(.title2.weight(.medium))
                Text("\(desk.active.count) 本词典 · \(desk.active.reduce(0) { $0 + $1.count }.formatted()) 条词目")
                    .foregroundStyle(.secondary)
                Button("开始查词") { desk.focusSearch() }.buttonStyle(.link)
            } else {
                Text(desk.current).font(.system(size: 36, weight: .medium, design: .serif)).lineLimit(3)
                Text("当前词典没有这个词条").foregroundStyle(.secondary)
                Button("在释义中搜索") {
                    desk.focusSearch(true)
                    desk.type(desk.current)
                }
                if desk.prefs.wiki { Button("在维基百科查找") { desk.owner?.wiki() } }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var bookBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(Array(desk.results.enumerated()), id: \.element.id) { i, item in
                        let selected = desk.chosen == item.id
                        Button {
                            desk.jump(i)
                        } label: {
                            Text(item.book.title).font(.system(size: 14, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                                .frame(height: 38).overlay(alignment: .bottom) {
                                    if selected { Capsule().fill(.tint).frame(height: 2.5) }
                                }
                        }.buttonStyle(.plain).id(item.id)
                    }
                }.padding(.horizontal, 28)
            }.onChange(of: desk.chosen) { _, id in proxy.scrollTo(id) }
        }.frame(height: 39).overlay(alignment: .bottom) { Divider() }
    }

    var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(Array(desk.tabs.enumerated()), id: \.element.id) { i, page in
                    HStack(spacing: 8) {
                        Button(page.word.isEmpty ? "新查询" : page.word) { desk.activate(i) }.lineLimit(1)
                        Button {
                            desk.activate(i)
                            desk.closeTab()
                        } label: {
                            Image(systemName: "xmark").font(.caption2)
                        }
                    }.padding(.horizontal, 12).padding(.vertical, 6).background(
                        Color.primary.opacity(i == desk.tab ? 0.09 : 0.025), in: Capsule())
                }
                Button {
                    desk.newTab()
                } label: {
                    Image(systemName: "plus")
                }
            }.buttonStyle(.plain).padding(.horizontal, 24)
        }.frame(height: 36)
    }
}
