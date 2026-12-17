import AppKit
import WebKit

@MainActor
struct Exercise {
    let app: Application
    let output: URL
    var desk: Desk { app.desk }
    var source: URL { output.appendingPathComponent("sample") }

    func check(_ condition: Bool, _ detail: String) throws {
        guard condition else { throw Failure("未通过 " + detail) }
        print("PASS " + detail)
        fflush(stdout)
    }

    func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<240 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw Failure("操作超时 " + (desk.notice ?? desk.query))
    }

    func script(_ expression: String) async throws -> String {
        guard let web = app.desk.web else { throw Failure("没有词条视图") }
        let result = try await web.evaluateJavaScript(expression)
        return result as? String ?? ""
    }

    func rendered(_ word: String) async throws {
        try await wait { desk.current == word && desk.rendered == word && desk.web != nil }
        try await Task.sleep(nanoseconds: 350_000_000)
    }

    func capture(_ window: NSWindow, _ name: String) async throws {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw Failure("不能截图")
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let picture = NSImage(size: view.bounds.size)
        let layer = NSImage(size: view.bounds.size)
        layer.addRepresentation(rep)
        var webPart: NSImage?
        var rect = NSRect.zero
        if let web = desk.web, web.window == window {
            webPart = try await web.takeSnapshot(configuration: nil)
            rect = web.convert(web.bounds, to: view)
            if view.isFlipped { rect.origin.y = view.bounds.height - rect.maxY }
        }
        picture.lockFocus()
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: picture.size).fill()
        }
        layer.draw(in: NSRect(origin: .zero, size: picture.size))
        webPart?.draw(in: rect)
        picture.unlockFocus()
        guard
            let data = picture.tiffRepresentation.flatMap({ NSBitmapImageRep(data: $0) })?.representation(
                using: .png, properties: [:])
        else { throw Failure("截图失败") }
        try data.write(to: output.appendingPathComponent(name + ".png"))
    }

    func run() async throws {
        if CommandLine.arguments.contains("--offline") {
            try check(
                app.globalKeys.binding(.main)?.label == "⌃⌥⌘J" && app.globalKeys.binding(.main)?.twice == true, "重启保留自定义全局热键"
            )
            try check(!FileManager.default.fileExists(atPath: source.path), "原文件已离线")
            try check(desk.books.count == 2 && desk.books.first?.title == "English Notes", "重启保留书序")
            try check(desk.favorites.contains("drift") && desk.history.contains("old phrase"), "重启保留个人数据")
            desk.open("drift")
            try await rendered("drift")
            try check(
                try await script("document.body.innerText").contains("drift")
                    && desk.current == "drift" && desk.results.count == 2, "离线联查")
            try check(
                try await script(
                    "Array.from(document.querySelectorAll('iframe')).flatMap(f=>Array.from(f.contentDocument.images)).map(i=>i.naturalWidth).sort().join(',')"
                ) == "31,96", "离线资源")
            return
        }
        desk.prefs.style = 1
        app.applyStyle()
        await desk.add([source.appendingPathComponent("Harbor.mdx"), source.appendingPathComponent("Atlas.mdx")])
        try await wait { !desk.indexing }
        try check(desk.books.map(\.count) == [8, 2], "分块索引、zlib、LZO、两种格式")
        await desk.add([source.appendingPathComponent("Broken.mdx")])
        try check(desk.books.count == 2 && desk.notice != nil, "拒绝截断文件")
        desk.notice = nil
        desk.open("loop")
        try await wait { desk.rendered == "loop" && !desk.loading }
        try check(desk.results.isEmpty, "循环引用正常停止")
        desk.type("dr")
        desk.type("resum")
        try await wait { desk.suggestions.first == "résumé" }
        try check(!desk.suggestions.contains("drift"), "重音折叠和快速输入")
        desk.type("drift")
        try await wait { desk.suggestions.first == "drift" }
        desk.move(1)
        try await rendered("drift")
        try check(!desk.history.contains("drift"), "预览不写入历史")
        desk.commit()
        try await rendered("drift")
        try check(desk.history.first == "drift", "确认查询写入历史")
        try check(desk.results.count == 2, "多词典联查")
        try check(
            try await script(
                "Array.from(document.querySelectorAll('iframe')).flatMap(f=>Array.from(f.contentDocument.images)).map(i=>i.naturalWidth).sort().join(',')"
            ) == "31,96", "同名图片、分卷和资源隔离")
        try check(
            try await script(
                "getComputedStyle(document.querySelector('iframe').contentDocument.querySelector('.tone')).color")
                == "rgb(18, 99, 134)", "MDD 样式加载")
        try await capture(app.window, "reading")
        desk.prefs.style = 2
        app.applyStyle()
        try await Task.sleep(nanoseconds: 700_000_000)
        let colors = try await script(
            """
            (()=>{const d=document.querySelector('iframe').contentDocument;
            const rgb=(s,k)=>getComputedStyle(d.querySelector(s))[k].match(/[0-9]+/g).slice(0,3).map(n=>Number(n));
            const lum=a=>a.reduce((v,c,i)=>v+[.2126,.7152,.0722][i]*((c/255+.055)/1.055)**2.4,0);
            const text=lum(rgb('.definition','color')),example=lum(rgb('.examples i','color')),bg=lum(rgb('.examples','backgroundColor'));
            return text>.5&&bg<.13&&(example+.05)/(bg+.05)>4.5?'ok':[text,example,bg].join(',')})()
            """)
        try check(colors == "ok", "深色模式黑字、白底和例句对比度 " + colors)
        try await capture(app.window, "dark")
        desk.prefs.style = 1
        app.applyStyle()
        try await Task.sleep(nanoseconds: 450_000_000)
        try check(
            try await script(
                "getComputedStyle(document.querySelector('iframe').contentDocument.querySelector('.definition')).color")
                == "rgb(8, 3, 0)", "切回浅色恢复原书颜色")
        _ = try await script(
            "document.querySelector('iframe').contentDocument.querySelector('a[href^=\"sound:\"]').click();'ok'")
        try await wait { desk.audioReady || desk.notice != nil }
        print(desk.notice ?? "音频准备完成")
        try check(desk.audioReady, "发音解码与准备")
        _ = try await script(
            "document.querySelector('iframe').contentDocument.querySelector('a[href^=\"entry:\"]').click();'ok'")
        try await rendered("harbor")
        desk.navigate(-1)
        try await rendered("drift")
        desk.navigate(1)
        try await rendered("harbor")
        try check(desk.current == "harbor", "词内跳转与前进后退")
        desk.open("drifted")
        try await rendered("drifted")
        try check(
            desk.results.first?.html.contains("纸") == true || desk.results.first?.html.contains("paper boat") == true, "别名跳转"
        )
        desk.open("纸船")
        try await rendered("纸船")
        try check(desk.results.first?.html.contains("paper boat") == true, "中文词条")
        desk.open("harbor", background: true)
        try check(desk.tabs.count == 2 && desk.current == "纸船", "后台查询保持焦点")
        desk.activate(1)
        try await rendered("harbor")
        desk.closeTab()
        try await rendered("纸船")
        desk.newTab()
        try check(desk.tabs.count == 2, "新建标签")
        desk.closeTab()
        try await rendered("纸船")
        desk.prefs.books[0].group = "汉语"
        desk.group = "汉语"
        desk.refresh()
        desk.open("drift")
        try await rendered("drift")
        try check(desk.results.count == 1 && desk.results[0].book.title == "英汉详解", "按分组过滤")
        desk.group = ""
        desk.prefs.books[0].enabled = false
        desk.refresh()
        try await rendered("drift")
        try check(desk.results.count == 1 && desk.results[0].book.title == "English Notes", "词典停用")
        desk.prefs.books[0].enabled = true
        desk.refresh()
        try await rendered("drift")
        desk.searchBody = true
        desk.type("bridge")
        try await wait { desk.suggestions.contains("drift") }
        desk.type("漂移")
        try await wait { desk.suggestions.contains("drift") }
        try check(desk.suggestions.contains("drift"), "中英文正文搜索")
        desk.searchBody = false
        desk.open("drift")
        try await rendered("drift")
        desk.star("drift")
        desk.migrate(source.appendingPathComponent("previous"))
        try check(desk.favorites.contains("river") && desk.history.contains("old phrase"), "只读导入历史和收藏")
        try check(desk.books.first?.title == "English Notes", "导入词典顺序")
        app.quick("drift")
        try await wait { app.panel?.isVisible == true }
        try await Task.sleep(nanoseconds: 450_000_000)
        if let panel = app.panel { try await capture(panel, "popup") }
        app.panel?.orderOut(nil)
        try check(app.panel?.isVisible == false, "取词浮窗")
        app.settings()
        try await Task.sleep(nanoseconds: 550_000_000)
        if let window = app.preferences { try await capture(window, "library") }
        try check(app.preferences?.isVisible == true, "原生设置窗口")
        app.preferences?.orderOut(nil)
        try await testHotkeys()
        try await testSync()
    }
}
