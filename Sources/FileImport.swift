import Foundation

struct ImportBatch {
    let root: URL
    let sources: [URL]
    let orphans: [URL]

    func clear() { try? FileManager.default.removeItem(at: root) }

    func complete(_ book: Book, from shelf: Shelf) throws -> URL {
        let fm = FileManager.default
        let matching = orphans.filter { FileImport.belongs($0, to: book.files[0]) }
        guard let first = matching.first else { throw Failure("找不到对应的资源包") }
        let parent = first.deletingLastPathComponent()
        let existing = shelf.path(book, 0).deletingLastPathComponent()
        let incoming = try fm.contentsOfDirectory(atPath: parent.path)
        let names = Set(incoming.map { $0.lowercased() })
        for source in try fm.contentsOfDirectory(at: existing, includingPropertiesForKeys: nil) {
            if !names.contains(source.lastPathComponent.lowercased()) {
                try fm.copyItem(at: source, to: parent.appendingPathComponent(source.lastPathComponent))
            }
        }
        return parent.appendingPathComponent(book.files[0])
    }
}

struct FileImport {
    let shelf: Shelf
    private let fm = FileManager.default
    var staging: URL { shelf.root.deletingLastPathComponent().appendingPathComponent("Import", isDirectory: true) }
    static let extensions: Set<String> = [
        "mdx", "mdd", "css", "ttf", "otf", "woff", "woff2", "png", "jpg", "gif", "jpeg", "webp", "svg", "ico", "mp3", "wav",
        "ogg", "spx", "m4a", "aac",
    ]

    static func belongs(_ resource: URL, to mdx: String) -> Bool {
        let stem = (mdx as NSString).deletingPathExtension.lowercased()
        let name = resource.deletingPathExtension().lastPathComponent.lowercased()
        if name == stem { return true }
        guard name.hasPrefix(stem + ".") else { return false }
        return (1...9999).contains(Int(name.dropFirst(stem.count + 1)) ?? 0)
    }

    private func coordinated<T>(_ url: URL, read: (URL) throws -> T) throws -> T {
        var issue: NSError?
        var result: Result<T, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &issue) { local in
            result = Result { try read(local) }
        }
        if let issue { throw issue }
        guard let result else { throw Failure("无法访问文件，请检查网盘登录状态。") }
        return try result.get()
    }

    private func gather(_ source: URL, into parent: URL, depth: Int, progress: (String) -> Void) throws {
        try Task.checkCancellation()
        guard depth < 40 else { throw Failure("文件目录层级过深") }
        let values = try source.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isUbiquitousItemKey])
        if values.isSymbolicLink == true { return }
        let name = source.lastPathComponent
        guard !name.isEmpty, name != ".", name != ".." else { throw Failure("无法识别文件名") }
        if values.isDirectory == true {
            let target = parent.appendingPathComponent(name, isDirectory: true)
            let children = try coordinated(source) { url in
                try fm.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            }
            for child in children {
                try gather(child, into: target, depth: depth + 1, progress: progress)
            }
            return
        }
        guard Self.extensions.contains(source.pathExtension.lowercased()) else { return }
        progress(name)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let dest = parent.appendingPathComponent(name)
        guard !fm.fileExists(atPath: dest.path) else { throw Failure("选择了多个同名文件「\(name)」，请按词典分批导入。") }
        if values.isUbiquitousItem == true { try fm.startDownloadingUbiquitousItem(at: source) }
        try coordinated(source) { local in
            let info = try local.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard info.isSymbolicLink != true && info.isRegularFile == true else { throw Failure("无法读取「\(name)」") }
            try fm.copyItem(at: local, to: dest)
        }
    }

    func stage(_ urls: [URL], progress: (String) -> Void = { _ in }) throws -> ImportBatch {
        guard !urls.isEmpty else { throw Failure("没有选择文件") }
        let root = staging
        if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var success = false
        defer { if !success { try? fm.removeItem(at: root) } }
        for source in urls {
            let grant = source.startAccessingSecurityScopedResource()
            defer { if grant { source.stopAccessingSecurityScopedResource() } }
            try gather(source, into: root, depth: 0, progress: progress)
        }
        let files = try Shelf.list([root]).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let orphans = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { resource in
            resource.pathExtension.lowercased() == "mdd"
                && !files.contains {
                    Self.belongs(resource, to: $0.lastPathComponent)
                        && $0.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
                }
        }
        guard !files.isEmpty || !orphans.isEmpty else { throw Failure("没有找到 MDX 词典，请选择词典文件夹或同时选中 MDX 和 MDD。") }
        success = true
        return ImportBatch(root: root, sources: files, orphans: orphans)
    }
}
