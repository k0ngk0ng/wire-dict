import AppKit
import Carbon

extension Exercise {
    func testHotkeys() async throws {
        let keys = app.globalKeys
        try check(keys.binding(.main) == .classic, "默认主窗口组合为连续两次 ⌘F11")
        try check(keys.binding(.selection) == nil, "取词默认不注册")
        let custom = GlobalKey(code: UInt32(kVK_ANSI_J), modifiers: UInt32(controlKey | optionKey | cmdKey), twice: true)
        try keys.assign(custom, to: .main)
        defer { keys.stop() }
        try check(keys.isRegistered(.main), "系统已注册自定义热键")
        do {
            try keys.assign(custom, to: .selection)
            throw Failure("绑定冲突未被拒绝")
        } catch {
            try check(
                keys.binding(.selection) == nil && keys.binding(.main) == custom && keys.isRegistered(.main), "重复组合不影响原绑定")
        }
        func send(_ pressed: Bool, _ instant: TimeInterval) throws {
            var event: EventRef?
            let kind = pressed ? kEventHotKeyPressed : kEventHotKeyReleased
            guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), instant, 0, &event) == noErr, let event else {
                throw Failure("无法创建测试事件")
            }
            defer { ReleaseEvent(event) }
            var hot = EventHotKeyID(signature: GlobalKeys.signature, id: GlobalAction.main.rawValue)
            let status = SetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                MemoryLayout<EventHotKeyID>.size, &hot)
            guard status == noErr, SendEventToEventTarget(event, GetApplicationEventTarget()) == noErr else {
                throw Failure("系统热键事件未送达")
            }
        }
        let start = GetCurrentEventTime()
        let focus = desk.focus
        desk.collapsed = true
        app.window.orderOut(nil)
        try send(true, start)
        try send(true, start + 0.08)
        try send(false, start + 0.1)
        try send(true, start + 0.8)
        try send(false, start + 0.9)
        try await Task.sleep(nanoseconds: 100_000_000)
        try check(!app.window.isVisible && focus == desk.focus, "单按、长按和超时不触发")
        try send(true, start + 1)
        try send(false, start + 1.08)
        try await wait { app.window.isVisible && desk.focus > focus && !desk.collapsed }
        try await wait { (app.window.firstResponder as? NSTextView)?.selectedRange().length == desk.query.utf16.count }
        try check(desk.focus == focus + 1 && app.panel?.isVisible != true, "双按显示主窗口并选中查询词")
        app.window.makeKeyAndOrderFront(nil)
        try await wait { app.window.isKeyWindow && NSApp.isActive }
        try send(true, start + 2)
        try send(false, start + 2.04)
        try send(true, start + 2.25)
        try send(false, start + 2.3)
        try await wait { !app.window.isVisible || NSApp.isHidden }
        try check(!app.window.isVisible || NSApp.isHidden, "前台双按可收起")
        app.show()
        try keys.assign(nil, to: .main)
        try check(!keys.isRegistered(.main) && keys.binding(.main) == nil, "清除后注销热键")
        try keys.assign(custom, to: .main)
        app.settings()
        desk.settingsPage = 3
        try await Task.sleep(nanoseconds: 500_000_000)
        if let window = app.preferences { try await capture(window, "hotkeys") }
    }
}
