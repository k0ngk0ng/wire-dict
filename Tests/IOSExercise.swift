#if WIRE_IOS_TESTS && targetEnvironment(simulator)
    import UIKit
    import WebKit

    @MainActor
    struct IOSExercise {
        static weak var presentedPicker: UIDocumentPickerViewController?
        let session: MobileSession
        var desk: Desk { session.desk }
        let docs = URL.documentsDirectory

        func log(_ line: String) {
            let output = docs.appendingPathComponent("exercise.log")
            let existing = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
            try? (existing + line + "\n").write(to: output, atomically: true, encoding: .utf8)
        }

        func check(_ valid: Bool, _ label: String) throws {
            guard valid else { throw Failure(label) }
            log("PASS " + label)
        }

        func wait(_ label: String, until condition: () -> Bool) async throws {
            for _ in 0..<1200 {
                if condition() { return }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            throw Failure(label + " 超时 " + (desk.notice ?? desk.status))
        }

        func rendered(_ word: String) async throws {
            try await wait(word) { desk.rendered == word && desk.web != nil && desk.web?.window != nil }
            try await Task.sleep(nanoseconds: 450_000_000)
        }

        func js(_ code: String) async throws -> String {
            guard let view = desk.web else { throw Failure("词条视图未加载") }
            return try await view.evaluateJavaScript(code) as? String ?? ""
        }

        func checkpoint(_ name: String) async throws {
            try await Task.sleep(nanoseconds: 600_000_000)
            log("SCREEN " + name)
            try await wait("保存截图") { FileManager.default.fileExists(atPath: docs.appendingPathComponent(name + ".ok").path) }
        }

        func choose(_ kind: PickKind, files: [URL]) async throws {
            Self.presentedPicker = nil
            session.picker = kind
            try await wait("显示系统文件选择器") { Self.presentedPicker?.viewIfLoaded?.window != nil }
            try await Task.sleep(nanoseconds: 800_000_000)
            guard let picker = Self.presentedPicker, let delegate = picker.delegate else { throw Failure("文件选择器未绑定") }
            log(
                "PICKER \(kind) allowsMultipleSelection=\(picker.allowsMultipleSelection) shouldShowFileExtensions=\(picker.shouldShowFileExtensions)"
            )
            if kind == .files { try check(picker.allowsMultipleSelection, "系统文件选择器已开启多选") }
            if files.isEmpty {
                delegate.documentPickerWasCancelled?(picker)
                try await wait("取消导入") { session.picker == nil }
            } else {
                let before = desk.books.count
                delegate.documentPicker?(picker, didPickDocumentsAt: files)
                try await wait("文件导入") { desk.notice != nil || (!desk.importing && desk.books.count > before) }
                if let error = desk.notice { throw Failure(error) }
            }
            try await wait("关闭系统文件选择器") { picker.viewIfLoaded?.window == nil }
        }

        func run() async {
            do {
                let folder = docs.appendingPathComponent("Provider")
                if CommandLine.arguments.contains("--offline") {
                    try check(!FileManager.default.fileExists(atPath: folder.path), "断开来源")
                    try check(desk.cloud.enabled, "重启保留同步目录授权")
                    try check(desk.favorites.contains("drift") && desk.history.contains("harbor"), "重启保留历史和收藏")
                    session.lookup("drift")
                    try await rendered("drift")
                    try check(desk.results.count == 2, "离线联查")
                    try check(
                        try await js(
                            "Array.from(document.querySelectorAll('iframe')).flatMap(f=>Array.from(f.contentDocument.images)).map(i=>i.naturalWidth).sort().join(',')"
                        ) == "31,96", "离线分卷图片")
                    try await checkpoint("offline")
                    log("OFFLINE_COMPLETE")
                    return
                }
                try await Task.sleep(nanoseconds: 700_000_000)
                try await checkpoint("welcome")
                try await choose(.folder, files: [])
                try check(desk.books.isEmpty && !desk.importing, "取消目录选择后不改变词库")
                try await choose(.files, files: ["Atlas.mdd", "Atlas.mdx"].map { folder.appendingPathComponent($0) })
                try await wait("第一本索引") { !desk.indexing }
                try check(desk.books.count == 1 && desk.books[0].count == 2, "多选导入旧版 LZO 词典")
                try await choose(.folder, files: [folder.appendingPathComponent("Oxford")])
                try await wait("第二本索引") { !desk.indexing }
                try check(desk.books.count == 2 && desk.books.last?.files.count == 3, "文件夹配对两卷资源")
                session.page = .library
                try await checkpoint("library")
                session.page = .search
                desk.type("resum")
                try await wait("联想") { desk.suggestions.contains("résumé") }
                try check(true, "折叠重音联想")
                desk.type("drift")
                try await wait("词头候选") { desk.suggestions.first == "drift" }
                try await checkpoint("search")
                session.lookup("drift")
                try await rendered("drift")
                try check(desk.results.count == 2, "词头联查")
                try check(
                    try await js("document.documentElement.scrollWidth<=window.innerWidth+1?'ok':'overflow'") == "ok",
                    "词条适配屏幕宽度")
                try check(
                    try await js(
                        "Array.from(document.querySelectorAll('iframe')).flatMap(f=>Array.from(f.contentDocument.images)).map(i=>i.naturalWidth).sort().join(',')"
                    ) == "31,96", "MDD 分卷隔离")
                try check(
                    try await js(
                        "getComputedStyle(document.querySelectorAll('iframe')[1].contentDocument.querySelector('.tone')).color"
                    ) == "rgb(18, 99, 134)", "MDD 样式")
                desk.star("drift")
                try await checkpoint("reading")
                _ = try await js(
                    "document.querySelectorAll('iframe')[1].contentDocument.querySelector('a[href^=\"sound:\"]').click();'ok'"
                )
                try await wait("音频解码") { desk.player != nil }
                try check((desk.player?.duration ?? 0) > 0, "词典录音解码")
                _ = try await js(
                    "document.querySelectorAll('iframe')[1].contentDocument.querySelector('a[href^=\"entry:\"]').click();'ok'"
                )
                try await rendered("harbor")
                try check(desk.current == "harbor", "词内链接")
                desk.navigate(-1)
                try await rendered("drift")
                try check(desk.current == "drift", "返回上个词条")
                desk.searchBody = true
                desk.type("漂移")
                try await wait("中文全文") { desk.suggestions.contains("drift") }
                try check(true, "全文检索")
                let folderURL = docs.appendingPathComponent("WireDict")
                try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                try desk.cloud.connect(folderURL)
                await desk.cloud.exchange()
                try check(desk.cloud.lastSync != nil && desk.cloud.error == nil, "同步目录写入")
                let other = Desk(root: docs.appendingPathComponent("Second"))
                try other.cloud.connect(folderURL)
                await other.cloud.exchange()
                try check(other.history.contains("harbor") && other.favorites.contains("drift"), "第二台设备获得历史和收藏")
                other.star("paper")
                await other.cloud.exchange()
                await desk.cloud.exchange()
                try check(desk.favorites.contains("paper"), "同步目录双向合并")
                log("IMPORT_COMPLETE")
            } catch { log("FAIL " + error.localizedDescription) }
        }
    }
#endif
