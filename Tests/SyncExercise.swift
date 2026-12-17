import Foundation

extension Exercise {
    func testSync() async throws {
        let root = output.appendingPathComponent("SyncCheck")
        let shared = root.appendingPathComponent("WireDict")
        let origin = root.appendingPathComponent("Provider")
        let fm = FileManager.default
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        try fm.copyItem(at: source, to: origin)
        let a = Desk(root: root.appendingPathComponent("Desktop"))
        let b = Desk(root: root.appendingPathComponent("Phone"))
        let items = ["Harbor.mdx", "Atlas.mdx"].map { origin.appendingPathComponent($0) }
        await a.add(items)
        await b.add(items.reversed())
        try await wait { !a.indexing && !b.indexing }
        a.prefs.books[0].group = "Daily"
        a.prefs.books[1].enabled = false
        a.star("harbor")
        a.open("drift")
        b.star("river")
        b.open("driftwood")
        try a.cloud.connect(shared)
        await a.cloud.exchange()
        try b.cloud.connect(shared)
        await b.cloud.exchange()
        await a.cloud.exchange()
        try check(
            a.books[0].id != b.books[0].id && b.books[0].title == "英汉详解" && b.books[0].group == "Daily"
                && !b.books[1].enabled, "跨设备词典顺序、分组和启停")
        try check(Set(a.favorites) == ["river", "harbor"] && Set(b.history) == ["drift", "driftwood"], "首次合并双方历史和收藏")
        b.prefs.books.swapAt(0, 1)
        b.prefs.books[0].enabled = true
        b.save()
        a.prefs.books[0].group = "Travel"
        a.save()
        a.star("harbor")
        b.star("boat")
        b.open("paper")
        await b.cloud.exchange()
        await a.cloud.exchange()
        await b.cloud.exchange()
        try check(
            a.favorites == b.favorites && Set(a.favorites) == ["river", "boat"] && a.history.first == "paper",
            "离线交叉添加和取消收藏同步")
        try check(
            a.books.first?.title == "English Notes" && a.books[0].enabled && b.books[1].group == "Travel", "独立修改字段无相互覆盖")
        let nodes = try fm.contentsOfDirectory(at: shared, includingPropertiesForKeys: nil).filter {
            $0.pathExtension == "json"
        }
        try check(nodes.count == 2, "每台设备独立原子写入")
        for node in nodes {
            let text = try String(contentsOf: node, encoding: .utf8)
            try check(
                !text.contains(origin.path) && !text.contains("paper boat") && !text.contains("globalBindings")
                    && !text.contains("bookmark"), "同步内容不含路径、正文、授权与本机设置")
        }
        let damaged = shared.appendingPathComponent("wire-00000000-0000-0000-0000-000000000001.json")
        try Data("broken".utf8).write(to: damaged)
        a.prefs.history = []
        a.save()
        await a.cloud.exchange()
        try check(a.cloud.error != nil && a.favorites.count == 2, "损坏的云文件不清空本机")
        try fm.removeItem(at: damaged)
        await a.cloud.exchange()
        await b.cloud.exchange()
        try check(b.history.isEmpty, "清空历史同步")
        let again = Desk(root: root.appendingPathComponent("Phone"))
        await again.cloud.exchange()
        try check(again.cloud.enabled && again.history.isEmpty && again.favorites == a.favorites, "重启后保持合并状态")
        again.cloud.disconnect()
        a.star("only here")
        await a.cloud.exchange()
        await again.cloud.exchange()
        try check(!again.favorites.contains("only here"), "关闭同步后不再读取")
        let initial = a.books
        try a.sources.link([origin])
        await a.sources.refresh()
        try check(a.books == initial, "未变更的云盘原件不重复复制")
        let original = origin.appendingPathComponent("Harbor.mdx")
        let date = Date().addingTimeInterval(90)
        try fm.setAttributes([.modificationDate: date], ofItemAtPath: original.path)
        await a.sources.refresh()
        try await wait { !a.indexing }
        try check(
            a.books[1].id != initial[1].id && a.books[0].id == initial[0].id && a.books[1].group == "Travel", "只更新变化的词典并保留设置"
        )
        let updated = a.books
        try fm.removeItem(at: origin.appendingPathComponent("Harbor.1.mdd"))
        await a.sources.refresh()
        try check(a.books == updated && a.sources.error != nil, "缺卷保留离线副本")
        try Data("broken".utf8).write(to: origin.appendingPathComponent("Atlas.mdx"))
        await a.sources.refresh()
        try check(a.books == updated && a.sources.error != nil, "损坏的更新不覆盖旧索引")
        try fm.moveItem(at: origin, to: root.appendingPathComponent("Offline"))
        await a.sources.refresh()
        try check(
            a.books == updated && a.sources.error != nil && (try a.shelf.lookup("drift", in: a.books)).count == 2,
            "云盘不可用时仍能离线查词")
    }
}
