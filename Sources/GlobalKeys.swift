import AppKit
import Carbon
import SwiftUI

enum GlobalAction: UInt32, CaseIterable {
    case main = 1
    case selection = 2

    var title: String { self == .main ? "呼出或收起主窗口" : "选中取词浮窗" }
    var storage: String { self == .main ? "main" : "selection" }
}

struct GlobalKey: Codable, Equatable {
    var code: UInt32
    var modifiers: UInt32
    var twice: Bool

    static let classic = GlobalKey(code: UInt32(kVK_F11), modifiers: UInt32(cmdKey), twice: true)
    static let names: [UInt32: String] = {
        let rows = [
            (
                0,
                [
                    "A", "S", "D", "F", "H", "G", "Z", "X", "C", "V", "§", "B", "Q", "W", "E", "R", "Y", "T", "1", "2", "3",
                    "4", "6", "5", "=", "9", "7", "-", "8", "0", "]", "O", "U", "[", "I", "P", "↩", "L", "J", "'", "K", ";",
                    "\\", ",", "/", "N", "M", ".", "⇥", "空格", "\u{60}", "⌫",
                ]
            ),
            (64, ["F17", "数字键 ."]), (67, ["数字键 *"]), (69, ["数字键 +"]), (71, ["Clear"]), (75, ["数字键 /", "数字键 ↩"]),
            (
                78,
                [
                    "数字键 -", "F18", "F19", "数字键 =", "数字键 0", "数字键 1", "数字键 2", "数字键 3", "数字键 4", "数字键 5", "数字键 6", "数字键 7",
                    "F20", "数字键 8", "数字键 9",
                ]
            ),
            (96, ["F5", "F6", "F7", "F3", "F8", "F9"]), (103, ["F11"]), (105, ["F13", "F16", "F14"]), (109, ["F10"]),
            (111, ["F12"]), (113, ["F15", "Help", "↖", "⇞", "⌦", "F4", "↘", "F2", "⇟", "F1", "←", "→", "↓", "↑"]),
        ]
        var table = [UInt32: String]()
        for (start, values) in rows {
            for (delta, value) in values.enumerated() { table[UInt32(start + delta)] = value }
        }
        return table
    }()

    static func legacy(_ old: Int) -> GlobalKey? {
        let keys = [
            (kVK_Space, optionKey), (kVK_ANSI_D, controlKey | optionKey), (kVK_ANSI_D, cmdKey | shiftKey),
            (kVK_Space, controlKey | optionKey), (kVK_F11, cmdKey),
        ]
        guard old > 0 && old <= keys.count else { return nil }
        return GlobalKey(code: UInt32(keys[old - 1].0), modifiers: UInt32(keys[old - 1].1), twice: false)
    }

    static func record(_ event: NSEvent, twice: Bool) throws -> GlobalKey {
        var mask: UInt32 = 0
        for (flag, bit) in [
            (NSEvent.ModifierFlags.command, cmdKey), (.option, optionKey), (.shift, shiftKey), (.control, controlKey),
        ] where event.modifierFlags.contains(flag) {
            mask |= UInt32(bit)
        }
        let code = UInt32(event.keyCode)
        guard let label = names[code] else { throw Failure("请选择字母、数字、符号或功能键。") }
        let function = label.first == "F" && label.count > 1
        guard function || mask & UInt32(cmdKey | controlKey | optionKey) != 0 else {
            throw Failure("请加上 ⌘、⌥ 或 ⌃，也可直接使用功能键。")
        }
        return GlobalKey(code: code, modifiers: mask, twice: twice)
    }

    func matches(_ other: GlobalKey) -> Bool { code == other.code && modifiers == other.modifiers }

    var label: String {
        var result = ""
        for (bit, icon) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        where modifiers & UInt32(bit) != 0 {
            result += icon
        }
        return result + (Self.names[code] ?? "?")
    }
}

@MainActor
final class GlobalKeys: ObservableObject {
    static let signature: OSType = 0x5744_4B59
    private unowned let app: Application
    @Published private(set) var bindings: [String: GlobalKey]
    @Published private(set) var problems = [GlobalAction: String]()
    @Published private(set) var recording: GlobalAction?
    private var refs = [GlobalAction: EventHotKeyRef]()
    private var handler: EventHandlerRef?
    private var local: Any?
    private var held = Set<GlobalAction>()
    private var first: (GlobalAction, TimeInterval)?

    init(_ app: Application) {
        self.app = app
        let prefs = app.desk.prefs
        if let saved = prefs.globalBindings {
            bindings = saved
        } else {
            var values = [String: GlobalKey]()
            let old = GlobalKey.legacy(prefs.hotKey)
            values[GlobalAction.selection.storage] = old
            if old?.matches(.classic) != true { values[GlobalAction.main.storage] = .classic }
            bindings = values
        }
    }

    func binding(_ action: GlobalAction) -> GlobalKey? { bindings[action.storage] }
    func isRegistered(_ action: GlobalAction) -> Bool { refs[action] != nil }

    private func install() throws {
        guard handler == nil else { return }
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var hot = EventHotKeyID()
                let result = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &hot)
                guard result == noErr, hot.signature == GlobalKeys.signature, let action = GlobalAction(rawValue: hot.id)
                else { return OSStatus(eventNotHandledErr) }
                let target = Unmanaged<GlobalKeys>.fromOpaque(context).takeUnretainedValue()
                let down = GetEventKind(event) == kEventHotKeyPressed
                let time = GetEventTime(event)
                MainActor.assumeIsolated { target.receive(action, down: down, time: time) }
                return noErr
            }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw Failure("系统热键服务不可用，请重试。") }
    }

    private func register(_ key: GlobalKey, action: GlobalAction) throws -> EventHotKeyRef {
        try install()
        let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            key.code, key.modifiers, id, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else {
            throw Failure("\(key.label) 已被系统或其他应用占用。请释放该组合后重试，或改用其他快捷键。")
        }
        return ref
    }

    func start() {
        guard recording == nil else { return }
        for action in GlobalAction.allCases where refs[action] == nil {
            guard let key = binding(action) else { continue }
            do {
                refs[action] = try register(key, action: action)
                problems[action] = nil
            } catch { problems[action] = error.localizedDescription }
        }
        if app.desk.prefs.globalBindings == nil { save() }
    }

    private func save() {
        app.desk.prefs.globalBindings = bindings
        app.desk.save()
    }

    func assign(_ key: GlobalKey?, to action: GlobalAction) throws {
        if let key {
            for other in GlobalAction.allCases where other != action && binding(other)?.matches(key) == true {
                throw Failure("该组合已用于「\(other.title)」，请换一组。")
            }
            if refs[action] == nil || binding(action)?.matches(key) != true {
                let ref = try register(key, action: action)
                if let old = refs[action] { UnregisterEventHotKey(old) }
                refs[action] = ref
            }
        } else if let old = refs.removeValue(forKey: action) {
            UnregisterEventHotKey(old)
        }
        first = nil
        held.remove(action)
        bindings[action.storage] = key
        problems[action] = nil
        save()
    }

    func edit(_ key: GlobalKey?, for action: GlobalAction) {
        do { try assign(key, to: action) } catch { problems[action] = error.localizedDescription }
    }

    func record(_ action: GlobalAction) {
        if recording == action {
            cancel()
            return
        }
        cancel()
        problems[action] = nil
        unregister()
        recording = action
        local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let current = self.recording, self.app.preferences?.isKeyWindow == true else { return event }
            if event.isARepeat { return nil }
            if event.keyCode == kVK_Escape {
                self.cancel()
                return nil
            }
            do {
                let key = try GlobalKey.record(event, twice: self.binding(current)?.twice ?? false)
                self.cancel()
                self.edit(key, for: current)
            } catch { self.problems[current] = error.localizedDescription }
            return nil
        }
    }

    func cancel() {
        guard recording != nil else { return }
        if let local {
            NSEvent.removeMonitor(local)
            self.local = nil
        }
        problems[recording ?? .main] = nil
        recording = nil
        start()
    }

    private func unregister() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        first = nil
        held.removeAll()
    }

    func stop() {
        if let local {
            NSEvent.removeMonitor(local)
            self.local = nil
        }
        recording = nil
        unregister()
        if let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }

    private func receive(_ action: GlobalAction, down: Bool, time: TimeInterval) {
        guard let key = binding(action), isRegistered(action) else { return }
        guard down else {
            held.remove(action)
            return
        }
        guard held.insert(action).inserted else { return }
        if key.twice {
            guard let previous = first, previous.0 == action, (0...0.5).contains(time - previous.1) else {
                first = (action, time)
                return
            }
        }
        first = nil
        if action == .main {
            if app.window.isKeyWindow && NSApp.isActive && !NSApp.isHidden && app.window.isVisible
                && !app.window.isMiniaturized
            {
                NSApp.hide(nil)
            } else {
                app.desk.findVisible = false
                app.reveal()
            }
        } else {
            app.selection()
        }
    }
}

struct GlobalKeyRows: View {
    @ObservedObject var keys: GlobalKeys
    var body: some View {
        ForEach(GlobalAction.allCases, id: \.self) { action in
            let binding = keys.binding(action)
            let active = keys.recording == action
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(action.title)
                    Spacer()
                    if var value = binding {
                        Picker(
                            "触发方式",
                            selection: Binding(
                                get: { value.twice },
                                set: { flag in
                                    value.twice = flag
                                    keys.edit(value, for: action)
                                })
                        ) {
                            Text("单按").tag(false)
                            Text("连按两次").tag(true)
                        }.labelsHidden().frame(width: 105).disabled(keys.recording != nil)
                    }
                    Button {
                        keys.record(action)
                    } label: {
                        Text(active ? "请按组合键…" : binding?.label ?? "录入快捷键").frame(minWidth: 92)
                    }.accessibilityLabel(action.title + " " + (binding?.label ?? "录入快捷键"))
                    Button {
                        if active { keys.cancel() } else { keys.edit(nil, for: action) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain)
                        .help(active ? "取消录入" : "清除快捷键").disabled(!active && (binding == nil || keys.recording != nil))
                }
                if let warning = keys.problems[action] {
                    HStack {
                        Text(warning).foregroundStyle(.orange).font(.caption)
                        if !active && binding != nil {
                            Button("重试") { keys.edit(binding, for: action) }.buttonStyle(.link)
                        }
                    }
                }
            }
        }.onDisappear { keys.cancel() }
    }
}
