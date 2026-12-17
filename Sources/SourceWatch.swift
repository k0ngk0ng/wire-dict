import Combine
import Foundation

private struct Fingerprint: Codable, Equatable {
    let name: String
    let size: Int
    let modified: Int64

    init(_ url: URL) throws {
        let data = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey])
        guard data.isSymbolicLink != true, let size = data.fileSize, let time = data.contentModificationDate else {
            throw Failure("获取文件信息失败。")
        }
        self.size = size
        name = url.lastPathComponent.lowercased()
        modified = Int64(time.timeIntervalSince1970)
    }
}

private struct LinkedSource: Codable, Equatable {
    var locations: [FolderAccess]
    var stamps: [Fingerprint]?

    func update(_ book: Book, shelf: Shelf) throws -> (Book?, [Fingerprint]) {
        let fm = FileManager.default
        let roots = try locations.map { try $0.resolve() }
        let active = roots.filter { $0.startAccessingSecurityScopedResource() }
        defer { for url in active { url.stopAccessingSecurityScopedResource() } }
        var candidates = [URL]()
        var loose = [URL]()
        var folders = Set<String>()
        for root in roots {
            if try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                let mdx = try Shelf.list([root])
                candidates += mdx
                folders.formUnion(mdx.map { $0.deletingLastPathComponent().path })
            } else {
                loose.append(root)
                if root.pathExtension.lowercased() == "mdx" { candidates.append(root) }
            }
        }
        let matches = candidates.filter { $0.lastPathComponent.lowercased() == book.files[0].lowercased() }
        guard matches.count == 1, let mdx = matches.first else { throw Failure("原件缺失或重名，请重新关联来源。") }
        let parent = mdx.deletingLastPathComponent()
        let children =
            folders.contains(parent.path)
            ? try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) : loose
        var sources = [mdx]
        var foldersToCopy = [URL]()
        for file in children where file.path != mdx.path {
            let props = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if props.isSymbolicLink == true { continue }
            if props.isDirectory == true {
                let name = mdx.deletingPathExtension().lastPathComponent.lowercased()
                if [
                    name, name + ".files", "images", "img", "fonts", "styles", "css", "js", "audio", "sounds", "res",
                    "resources",
                ].contains(file.lastPathComponent.lowercased()) {
                    foldersToCopy.append(file)
                }
                continue
            }
            let ext = file.pathExtension.lowercased()
            if ext == "mdd" {
                if FileImport.belongs(file, to: book.files[0]) { sources.append(file) }
            } else if ext != "mdx" && FileImport.extensions.contains(ext) {
                sources.append(file)
            }
        }
        let incoming = try sources.map(Fingerprint.init).sorted { $0.name < $1.name }
        let names = Set(incoming.map(\.name))
        guard book.files.allSatisfy({ names.contains($0.lowercased()) }) else { throw Failure("资源卷缺失，继续使用离线版本。") }
        let before: [Fingerprint]
        if let stamps {
            before = stamps
        } else {
            let stored = shelf.path(book, 0).deletingLastPathComponent()
            before = try fm.contentsOfDirectory(at: stored, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                .filter { FileImport.extensions.contains($0.pathExtension.lowercased()) }.map(Fingerprint.init).sorted {
                    $0.name < $1.name
                }
        }
        guard before != incoming else { return (nil, incoming) }
        let selection = try FileImport(shelf: shelf).stage(sources + foldersToCopy)
        defer { selection.clear() }
        guard let target = selection.sources.first(where: { $0.lastPathComponent == mdx.lastPathComponent }) else {
            throw Failure("未能取得原词典。")
        }
        let revised = try shelf.install(target, replaces: book, origin: book.origin)
        do {
            for i in revised.files.indices {
                let reader = try Archive(shelf.path(revised, i))
                _ = try reader.bytes(0, min(1, reader.total))
                _ = try reader.bytes(max(0, reader.total - 1), reader.total)
            }
            try shelf.buildBody(revised)
            guard try sources.map(Fingerprint.init).sorted(by: { $0.name < $1.name }) == incoming else {
                throw Failure("下载期间词典发生变更，将在下次重试。")
            }
            return (revised, incoming)
        } catch {
            try? fm.removeItem(at: shelf.folder(revised))
            throw error
        }
    }
}

private struct SourceState: Codable {
    var links = [String: LinkedSource]()
    var enabled = false
    var checked: Date?
}

@MainActor
final class SourceWatch: ObservableObject {
    private unowned let desk: Desk
    private let settings: URL
    private var config: SourceState
    @Published private(set) var busy = false
    @Published private(set) var enabled: Bool
    @Published private(set) var count: Int
    @Published private(set) var lastCheck: Date?
    @Published var error: String?
    @Published var progress = ""

    init(_ desk: Desk) {
        self.desk = desk
        settings = desk.config.deletingLastPathComponent().appendingPathComponent("Sources.json")
        let saved =
            (try? Data(contentsOf: settings)).flatMap { try? JSONDecoder().decode(SourceState.self, from: $0) }
            ?? SourceState()
        config = saved
        enabled = saved.enabled
        lastCheck = saved.checked
        count = saved.links.count
    }

    private func save() {
        enabled = config.enabled
        lastCheck = config.checked
        count = config.links.count
        do { try JSONEncoder().encode(config).write(to: settings, options: .atomic) } catch {
            self.error = error.localizedDescription
        }
    }

    func link(_ urls: [URL], to books: [Book]? = nil, enable: Bool = true) throws {
        guard !urls.isEmpty else { return }
        let locations = try urls.map(FolderAccess.init)
        for book in books ?? desk.books {
            config.links[book.sharedID] = LinkedSource(locations: locations)
        }
        if enable { config.enabled = true }
        error = nil
        save()
    }

    func forget(_ book: Book) {
        config.links[book.sharedID] = nil
        save()
    }

    func setEnabled(_ on: Bool) {
        config.enabled = on
        save()
    }

    #if os(macOS)
        func useImportedFolders() throws {
            for book in desk.books where book.origin.hasPrefix("/") {
                let folder = URL(fileURLWithPath: book.origin).deletingLastPathComponent()
                config.links[book.sharedID] = LinkedSource(locations: [try FolderAccess(folder)])
            }
            config.enabled = true
            save()
        }
    #endif

    func refresh(force: Bool = true) async {
        guard enabled && !busy && !desk.importing && !desk.indexing else { return }
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 600 { return }
        busy = true
        defer {
            busy = false
            progress = ""
        }
        let storage = desk.shelf
        var failures = [String]()
        for old in desk.books {
            guard enabled else { break }
            guard let source = config.links[old.sharedID] else { continue }
            progress = old.title
            do {
                let (replacement, stamp) = try await Task.detached(priority: .utility) {
                    try source.update(old, shelf: storage)
                }.value
                if let replacement {
                    guard config.links[old.sharedID] == source, enabled,
                        let i = desk.books.firstIndex(where: { $0.id == old.id })
                    else {
                        try? FileManager.default.removeItem(at: storage.folder(replacement))
                        continue
                    }
                    var new = desk.prefs
                    var updated = replacement
                    updated.enabled = new.books[i].enabled
                    updated.group = new.books[i].group
                    new.books[i] = updated
                    do { try JSONEncoder().encode(new).write(to: desk.config, options: .atomic) } catch {
                        try? FileManager.default.removeItem(at: storage.folder(replacement))
                        throw error
                    }
                    desk.prefs = new
                    desk.refresh()
                    try? FileManager.default.removeItem(at: storage.folder(old))
                }
                config.links[old.sharedID]?.stamps = stamp
            } catch { failures.append(old.title + " · " + error.localizedDescription) }
        }
        error = failures.isEmpty ? nil : failures.joined(separator: "\n")
        if failures.isEmpty { config.checked = Date() }
        save()
    }
}
