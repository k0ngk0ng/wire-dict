import ApplicationServices
import Carbon
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) { globalKeys.cancel() }
    func windowWillClose(_ notification: Notification) { globalKeys.cancel() }
    let desk: Desk
    var window: NSWindow!
    var preferences: NSWindow?
    var panel: NSPanel?
    var tray: NSStatusItem?
    lazy var globalKeys = GlobalKeys(self)
    var popupJob: Task<Void, Never>?
    var observer: Any?
    var currentPopup = ""
    var pinned = false
    static let commands = [
        ("lookup", "聚焦搜索框", "l"), ("body", "全文搜索", "F"), ("find", "页内查找", "f"), ("star", "切换收藏", "d"),
        ("side", "显示或收起侧栏", "S"), ("back", "后退", "["), ("forward", "前进", "]"), ("new", "新建标签页", "t"),
        ("close", "关闭标签页或窗口", "w"), ("speak", "发音", "P"),
    ]

    static func main() {
        let app = NSApplication.shared
        let delegate = Application()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    override init() {
        #if EXERCISE
            let root = URL(
                fileURLWithPath: ProcessInfo.processInfo.environment["WIREDICT_EXERCISE"]
                    ?? FileManager.default.currentDirectoryPath
            ).appendingPathComponent("Profile")
        #else
            let root = URL.applicationSupportDirectory.appendingPathComponent("WireDict")
        #endif
        desk = Desk(root: root)
        super.init()
        desk.owner = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu()
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
            styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.title = "WireDict"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.contentView = NSHostingView(rootView: MainView(desk: desk))
        window.minSize = NSSize(width: 770, height: 465)
        window.center()
        #if !EXERCISE
            window.setFrameAutosaveName("WireDictWindow")
            NSApp.servicesProvider = self
            configureIntegration()
            globalKeys.start()
            if !globalKeys.problems.isEmpty {
                desk.settingsPage = 3
                DispatchQueue.main.async { self.settings() }
            }
        #endif
        applyStyle()
        show()
        desk.startBody()
        #if !EXERCISE
            desk.startSync()
            if CommandLine.arguments.contains("--enable-icloud") {
                Task {
                    do { try desk.sources.useImportedFolders() } catch { desk.sources.error = error.localizedDescription }
                    await desk.enableDrive()
                    await desk.sources.refresh()
                    if desk.cloud.error != nil || desk.sources.error != nil {
                        desk.settingsPage = 5
                        settings()
                    }
                }
            }
            if CommandLine.arguments.contains("--select-legacy") {
                DispatchQueue.main.async {
                    let source = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".goldendict")
                    self.choose(Desk.legacyPaths(source).first, legacy: source)
                }
            }
        #endif
        observer = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                if self.panel?.isKeyWindow == true {
                    self.panel?.orderOut(nil)
                    return nil
                }
                if self.desk.findVisible {
                    self.desk.findVisible = false
                    self.desk.web?.find("") { _ in }
                    return nil
                }
            }
            if event.keyCode == 36 && self.panel?.isKeyWindow == true && !(self.panel?.firstResponder is NSTextView) {
                self.promote()
                return nil
            }
            return event
        }
        #if EXERCISE
            Task {
                do {
                    let exercise = Exercise(
                        app: self, output: desk.config.deletingLastPathComponent().deletingLastPathComponent())
                    try await exercise.run()
                    print("COMPLETE")
                    fflush(stdout)
                    exit(0)
                } catch {
                    print("FAIL " + error.localizedDescription)
                    fflush(stdout)
                    exit(2)
                }
            }
        #endif
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        #if !EXERCISE
            Task { await desk.syncNow() }
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        Task {
            show()
            await desk.add(urls)
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        desk.save()
        globalKeys.stop()
        if let observer { NSEvent.removeMonitor(observer) }
    }

    func show() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func applyStyle() {
        NSApp.appearance = desk.prefs.style == 0 ? nil : NSAppearance(named: desk.prefs.style == 1 ? .aqua : .darkAqua)
    }

    func zoom(_ delta: Double) {
        desk.prefs.font = delta == 0 ? 17 : min(32, max(12, desk.prefs.font + delta))
        desk.generation = UUID()
        desk.save()
    }

    func settings() {
        if preferences == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.titled, .closable, .resizable],
                backing: .buffered, defer: false)
            win.title = "设置"
            win.delegate = self
            win.isReleasedWhenClosed = false
            win.contentView = NSHostingView(rootView: SettingsView(desk: desk))
            win.minSize = NSSize(width: 680, height: 465)
            win.center()
            preferences = win
        }
        preferences?.makeKeyAndOrderFront(nil)
    }

    func choose(_ start: URL? = nil, legacy: URL? = nil) {
        let dialog = NSOpenPanel()
        dialog.canChooseFiles = legacy == nil
        dialog.canChooseDirectories = true
        dialog.allowsMultipleSelection = true
        dialog.prompt = "导入"
        dialog.message = "选择 MDX 或词典文件夹。新版会保存本地副本，自动关联同名 MDD 分卷。"
        dialog.allowedContentTypes = [UTType(filenameExtension: "mdx") ?? .data]
        if legacy != nil { dialog.message = "选择经典版词典文件夹。导入历史、收藏和词典本地副本，原文件保持不变。" }
        if let start { dialog.directoryURL = start }
        if dialog.runModal() == .OK {
            if let legacy { desk.migrate(legacy) }
            show()
            Task { await desk.add(dialog.urls) }
        }
    }

    func migrate() {
        let source = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".goldendict")
        let paths = Desk.legacyPaths(source)
        let alert = NSAlert()
        alert.messageText = "从经典版导入"
        alert.informativeText = "复制旧版的词典顺序、历史与收藏。词典和资源会在新版单独保存，首次导入需要本地磁盘空间。原文件保持不变。"
        alert.addButton(withTitle: "导入词典和记录")
        alert.addButton(withTitle: "只导入记录")
        alert.addButton(withTitle: "取消")
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else { return }
        desk.migrate(source)
        show()
        if response == .alertFirstButtonReturn {
            desk.status = "检查原词典目录…"
            Task {
                let readable = await Task.detached {
                    !paths.isEmpty
                        && paths.allSatisfy { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) != nil }
                }.value
                desk.status = ""
                if readable { await desk.add(paths) } else { choose(paths.first) }
            }
        }
    }

    func wiki() {
        var url = URLComponents(string: "https://zh.wikipedia.org/wiki/Special:Search")
        url?.queryItems = [URLQueryItem(name: "search", value: desk.current)]
        if let target = url?.url { NSWorkspace.shared.open(target) }
    }

    func menu() {
        let bar = NSMenu()
        func submenu(_ name: String) -> NSMenu {
            let m = NSMenu(title: name)
            bar.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = m
            return m
        }
        func item(_ m: NSMenu, _ name: String, _ id: String, _ key: String = "") {
            let button = m.addItem(withTitle: name, action: #selector(action(_:)), keyEquivalent: key.lowercased())
            button.keyEquivalentModifierMask = key != key.lowercased() ? [.command, .shift] : [.command]
            button.representedObject = id
            button.target = self
        }
        let main = submenu("WireDict")
        main.addItem(
            withTitle: "关于 WireDict", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        item(main, "设置…", "settings", ",")
        let services = NSMenu()
        main.addItem(withTitle: "服务", action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        main.addItem(.separator())
        main.addItem(withTitle: "隐藏 WireDict", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        main.addItem(withTitle: "退出 WireDict", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = submenu("文件")
        item(file, "导入词典…", "add", "o")
        item(file, "从经典版迁移…", "migrate")
        let edit = submenu("编辑")
        for (title, action, key) in [
            ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"),
            ("全选", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        let lookup = submenu("查词")
        for (id, name, key) in Self.commands { item(lookup, name, id, desk.prefs.keys[id] ?? key) }
        if desk.prefs.wiki { item(lookup, "在维基百科中查询", "wiki") }
        let display = submenu("显示")
        for i in 1...9 { item(display, "第 \(i) 本词典", "book\(i)", String(i)) }
        display.addItem(.separator())
        item(display, "增大字号", "larger", "=")
        item(display, "减小字号", "smaller", "-")
        item(display, "实际大小", "normal", "0")
        let win = submenu("窗口")
        item(win, "主窗口", "show")
        win.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = win
        NSApp.mainMenu = bar
    }

    @objc func action(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        switch key {
        case "settings": settings()
        case "show": show()
        case "lookup":
            show()
            desk.focusSearch()
        case "body":
            show()
            desk.focusSearch(true)
        case "find": desk.findVisible.toggle()
        case "star": desk.star(desk.current)
        case "side": desk.collapsed.toggle()
        case "back": desk.navigate(-1)
        case "forward": desk.navigate(1)
        case "new": desk.newTab()
        case "close": if NSApp.keyWindow === window { desk.closeTab() } else { NSApp.keyWindow?.performClose(nil) }
        case "speak": if !desk.current.isEmpty { desk.pronounce(desk.current, entries: desk.results) }
        case "add": choose()
        case "migrate": migrate()
        case "larger": zoom(1)
        case "smaller": zoom(-1)
        case "normal": zoom(0)
        case "wiki": wiki()
        default: if key.hasPrefix("book"), let i = Int(key.suffix(1)) { desk.jump(i - 1) }
        }
    }
}
