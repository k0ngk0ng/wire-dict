import Foundation

@main
struct CloudExercise {
    static func check(_ value: Bool, _ label: String) throws {
        guard value else { throw Failure(label) }
        print("PASS " + label)
    }

    static func main() throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1])
        let source = base.appendingPathComponent("Provider")
        let storage = Shelf(root: base.appendingPathComponent("Library"))
        let importer = FileImport(shelf: storage)
        let fm = FileManager.default
        func selected(_ paths: [String]) -> [URL] { paths.map { source.appendingPathComponent($0) } }
        let files = ["Harbor.mdx", "Harbor.mdd", "Harbor.1.mdd", "Atlas.mdx", "Atlas.mdd"]
        let items = try importer.stage(selected(files))
        try check(items.sources.count == 2, "多选配对成两本词典")
        var books = try items.sources.map { try storage.install($0, replaces: nil) }
        items.clear()
        books.sort { $0.count > $1.count }
        try check(books.map(\.files.count) == [3, 2], "MDX 自动匹配同名 MDD 和分卷")
        let entries = try storage.lookup("drift", in: books)
        try check(entries.count == 2 && entries[0].html.contains("paper boat"), "多词典跨区块查询")
        try check(try storage.resource("boat.svg", in: books[0]) != storage.resource("boat.svg", in: books[1]), "资源按词典隔离")
        try check(try storage.resource("voice.wav", in: books[0]).starts(with: "RIFF".utf8), "云盘导入的音频可读")
        try check(try storage.lookup("drifted", in: books).first?.html.contains("paper boat") == true, "别名查词")
        for book in books { try storage.buildBody(book) }
        try check(try storage.suggest("漂移", in: books, full: true).contains("drift"), "中文全文搜索")
        try check(try storage.suggest("current", in: books, full: true).contains("drift"), "LZO 全文搜索")
        let partial = try importer.stage(selected(["Harbor.mdx", "Harbor.mdd"]))
        do {
            _ = try storage.install(partial.sources[0], replaces: books[0])
            throw Failure("缺卷时意外覆盖")
        } catch {
            try check(error.localizedDescription.contains("缺失"), "拒绝缺卷更新")
        }
        partial.clear()
        let folder = try importer.stage([source])
        try check(folder.sources.count == 3 && folder.orphans.isEmpty, "文件夹递归、忽略无关文件")
        let broken = folder.sources.first { $0.lastPathComponent == "Broken.mdx" }
        guard let broken else { throw Failure("测试数据不完整") }
        var failed = false
        do { _ = try storage.install(broken, replaces: nil) } catch { failed = true }
        try check(failed, "损坏的词典不能写入书架")
        folder.clear()
        let orphan = try importer.stage(selected(["Atlas.mdd"]))
        try check(orphan.sources.isEmpty && orphan.orphans.count == 1, "单选资源文件可识别")
        orphan.clear()
        let mdx = try importer.stage(selected(["Atlas.mdx"]))
        var standalone = try storage.install(mdx.sources[0], replaces: nil)
        standalone.group = "语言"
        standalone.enabled = false
        mdx.clear()
        let update = try importer.stage(selected(["Atlas.mdd"]))
        let path = try update.complete(standalone, from: storage)
        let updated = try storage.install(path, replaces: standalone)
        try check(updated.files.count == 2 && updated.group == "语言" && !updated.enabled, "单独补卷并保留分组与停用状态")
        update.clear()
        let deep = source.appendingPathComponent("nested")
        try fm.createDirectory(at: deep, withIntermediateDirectories: true)
        try fm.copyItem(at: source.appendingPathComponent("Atlas.mdx"), to: deep.appendingPathComponent("Atlas.mdx"))
        var duplicate = false
        do { _ = try importer.stage(selected(["Atlas.mdx", "nested/Atlas.mdx"])) } catch { duplicate = true }
        try check(duplicate, "同名多选不静默覆盖")
        try fm.removeItem(at: deep)
        try fm.moveItem(at: source, to: base.appendingPathComponent("Offline"))
        var inaccessible = false
        do { _ = try importer.stage([source]) } catch { inaccessible = true }
        try check(inaccessible && !fm.fileExists(atPath: importer.staging.path), "源不可访问时清理暂存区")
        try check(try storage.lookup("drift", in: books).count == 2, "断开源后原书可查")
        print("COMPLETE")
    }
}
