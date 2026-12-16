import ApplicationServices
import SwiftUI

extension Application {
    func configureIntegration() {
        if desk.prefs.menuBar, tray == nil {
            tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            tray?.button?.image = NSImage(systemSymbolName: "character.book.closed", accessibilityDescription: "WireDict")
            let options = NSMenu()
            for (title, selector) in [
                ("打开主窗口", #selector(reveal)), ("快速查词", #selector(selection)), ("设置…", #selector(optionsWindow)),
                ("退出", #selector(end)),
            ] {
                let item = options.addItem(withTitle: title, action: selector, keyEquivalent: "")
                item.target = self
            }
            tray?.menu = options
        } else if !desk.prefs.menuBar, let tray {
            NSStatusBar.system.removeStatusItem(tray)
            self.tray = nil
        }
    }

    @objc func reveal() {
        show()
        desk.focusSearch()
    }
    @objc func optionsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        settings()
    }
    @objc func end() { NSApp.terminate(nil) }

    @objc func selection() {
        if panel?.isVisible == true && !pinned {
            panel?.orderOut(nil)
            return
        }
        var text = ""
        if AXIsProcessTrusted() {
            let system = AXUIElementCreateSystemWide()
            var focused: CFTypeRef?
            if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
                let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
            {
                let element = unsafeDowncast(focused, to: AXUIElement.self)
                var selected: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected) == .success {
                    text = selected as? String ?? ""
                }
            }
        }
        quick(text)
    }

    @objc func lookupSelection(
        _ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        quick(pasteboard.string(forType: .string) ?? "")
    }

    func promote() {
        show()
        if !currentPopup.isEmpty { desk.open(currentPopup) } else { desk.focusSearch() }
        panel?.orderOut(nil)
    }

    func quick(_ text: String) {
        popupJob?.cancel()
        let word = String(text.clean.prefix(200))
        currentPopup = word
        if panel == nil {
            let win = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 448, height: 300),
                styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView, .resizable], backing: .buffered, defer: false
            )
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.isFloatingPanel = true
            win.level = .floating
            win.isMovableByWindowBackground = true
            win.isReleasedWhenClosed = false
            win.hidesOnDeactivate = false
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            win.minSize = NSSize(width: 350, height: 194)
            panel = win
        }
        let point = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let store = desk.shelf
        let books = desk.active
        popupJob = Task {
            let list = word.isEmpty ? [] : (try? await Task.detached { try store.lookup(word, in: books) }.value) ?? []
            guard !Task.isCancelled, let panel else { return }
            let content = PopupView(desk: desk, word: word, entries: list, pinned: pinned)
            panel.contentView = NSHostingView(rootView: content)
            if !pinned, let frame = screen?.visibleFrame {
                let height: CGFloat =
                    word.isEmpty
                    ? 194 : min(455, max(230, CGFloat(list.first?.html.plain.prefix(700).count ?? 0) * 0.53 + 192))
                let x = max(frame.minX + 12, min(frame.maxX - 462, point.x - 180))
                let y =
                    point.y - height - 24 > frame.minY ? point.y - height - 24 : min(frame.maxY - height - 10, point.y + 24)
                panel.setFrame(NSRect(x: x, y: y, width: 448, height: height), display: true)
            }
            panel.makeKeyAndOrderFront(nil)
        }
    }
}

struct PopupView: View {
    @ObservedObject var desk: Desk
    let word: String
    let entries: [Entry]
    @State var pinned: Bool
    @State private var index = 0
    @State private var input = ""
    @State private var token = UUID()
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                if word.isEmpty {
                    TextField("输入要查的词", text: $input).textFieldStyle(.roundedBorder).focused($editing).onSubmit {
                        desk.owner?.quick(input)
                    }
                } else {
                    Text(word).font(.system(size: 28, weight: .semibold, design: .serif)).lineLimit(1).textSelection(
                        .enabled)
                    SymbolButton("speaker.wave.2", "发音") {
                        desk.pronounce(word, entries: Array(entries.dropFirst(index).prefix(1)))
                    }
                    Spacer()
                    SymbolButton(desk.favorites.contains(word) ? "bookmark.fill" : "bookmark", "收藏") { desk.star(word) }
                }
                SymbolButton(pinned ? "pin.fill" : "pin", "固定窗口") {
                    pinned.toggle()
                    desk.owner?.pinned = pinned
                }
                SymbolButton("xmark", "关闭") { desk.owner?.panel?.orderOut(nil) }
            }
            if entries.indices.contains(index) {
                ArticleView(desk: desk, popup: true, popupEntries: [entries[index]], popupWord: word, popupID: token)
            } else {
                Spacer()
                Text(word.isEmpty ? "也可以选中文字后使用系统「服务」查词" : "当前词典没有这个词条").foregroundStyle(.secondary)
                Spacer()
            }
            Divider()
            HStack {
                if !entries.isEmpty {
                    Picker("词典", selection: $index) {
                        ForEach(entries.indices, id: \.self) { i in Text(entries[i].book.title).tag(i) }
                    }.labelsHidden().pickerStyle(.menu).frame(maxWidth: 215)
                        .onChange(of: index) { _, _ in token = UUID() }
                }
                Spacer()
                Button {
                    desk.owner?.promote()
                } label: {
                    Label("在主窗口打开", systemImage: "arrow.up.right")
                }.buttonStyle(.link)
            }
        }.padding(20).background(.regularMaterial).ignoresSafeArea().onAppear { editing = word.isEmpty }
    }
}
