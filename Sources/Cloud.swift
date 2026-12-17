import Combine
import CryptoKit
import Foundation

struct FolderAccess: Codable, Equatable {
    private let location: Data
    #if os(macOS)
        init(_ url: URL) throws {
            location = Data(url.standardizedFileURL.path.utf8)
        }

        func resolve() throws -> URL {
            URL(fileURLWithPath: String(decoding: location, as: UTF8.self))
        }
    #else
        init(_ url: URL) throws {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            location = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        }

        func resolve() throws -> URL {
            var stale = false
            let url = try URL(resolvingBookmarkData: location, bookmarkDataIsStale: &stale)
            guard !stale else { throw Failure("文件位置已变更，请重新选择。") }
            return url
        }
    #endif

    func access<T>(_ operation: (URL) throws -> T) throws -> T {
        let url = try resolve()
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        return try operation(url)
    }
}

private func identifier(_ value: String) -> String {
    Data(SHA256.hash(data: Data(value.precomposedStringWithCanonicalMapping.utf8))).base64EncodedString()
}

extension Book {
    var sharedID: String { identifier(files.first?.lowercased() ?? title) }
}

private struct ViewState: Codable, Equatable {
    var favorites: [String]
    var history: [String]
    var groups: [String: String] = [:]
    var enabled: [String: Bool] = [:]
    var order: [String] = []

    init(_ prefs: Preferences) {
        favorites = prefs.favorites
        history = prefs.history
        for book in prefs.books {
            let id = book.sharedID
            if groups[id] == nil { order.append(id) }
            groups[id] = book.group
            enabled[id] = book.enabled
        }
    }
}

private struct Revision<T: Codable & Equatable>: Codable, Equatable {
    let time: Int64
    let author: String
    let value: T

    static func newer(_ lhs: Self, _ rhs: Self) -> Self {
        (lhs.time, lhs.author) >= (rhs.time, rhs.author) ? lhs : rhs
    }
}

private struct Changes: Codable, Equatable {
    var version = 1
    var clock: Int64 = 0
    var favorites = [String: Revision<String>]()
    var history = [String: Revision<String>]()
    var groups = [String: Revision<String>]()
    var enabled = [String: Revision<Bool>]()
    var order: Revision<[String]>?

    mutating func merge(_ other: Changes) {
        clock = max(clock, other.clock)
        favorites.merge(other.favorites, uniquingKeysWith: Revision.newer)
        history.merge(other.history, uniquingKeysWith: Revision.newer)
        groups.merge(other.groups, uniquingKeysWith: Revision.newer)
        enabled.merge(other.enabled, uniquingKeysWith: Revision.newer)
        if let incoming = other.order { order = order.map { .newer($0, incoming) } ?? incoming }
    }

    mutating func record(_ current: ViewState, from previous: ViewState?, author: String) {
        var tick = clock
        func next<T>(_ value: T) -> Revision<T> {
            tick = max(tick + 1, Int64(Date().timeIntervalSince1970 * 1_000_000))
            return Revision(time: tick, author: author, value: value)
        }
        func list(_ values: [String], _ old: [String]?, _ table: inout [String: Revision<String>]) {
            guard values != old else { return }
            let prior = Set(old ?? [])
            let now = Set(values)
            for word in prior.subtracting(now) { table[identifier(word)] = next("") }
            for word in values.reversed() where !word.isEmpty {
                let key = identifier(word)
                if old == nil {
                    if table[key] == nil { table[key] = next(word) }
                } else if !prior.contains(word)
                    || (word == values.first && old?.first != word && now.contains(old?.first ?? ""))
                {
                    table[key] = next(word)
                }
            }
        }
        list(current.favorites, previous?.favorites, &favorites)
        list(current.history, previous?.history, &history)
        for key in current.order {
            let newBook = previous?.groups[key] == nil
            if let group = current.groups[key], groups[key] == nil || (!newBook && previous?.groups[key] != group) {
                groups[key] = next(group)
            }
            if let on = current.enabled[key], enabled[key] == nil || (!newBook && previous?.enabled[key] != on) {
                enabled[key] = next(on)
            }
        }
        if !current.order.isEmpty {
            let known = order?.value ?? []
            let old = previous?.order ?? []
            let common = Set(old).intersection(current.order)
            let moved = old.filter(common.contains) != current.order.filter(common.contains)
            var combined = known
            if moved {
                let currentIDs = Set(current.order)
                var remaining = current.order.makeIterator()
                combined = known.map { currentIDs.contains($0) ? remaining.next() ?? $0 : $0 }
            }
            let registered = Set(combined)
            combined += current.order.filter { !registered.contains($0) }
            if combined != known { order = next(combined) }
        }
        clock = tick
    }

    func apply(to prefs: inout Preferences) {
        func list(_ values: [String: Revision<String>]) -> [String] {
            values.values.filter { !$0.value.isEmpty }.sorted {
                ($0.time, $0.author, $0.value) > ($1.time, $1.author, $1.value)
            }.map(\.value)
        }
        prefs.favorites = list(favorites)
        prefs.history = Array(list(history).prefix(10000))
        for i in prefs.books.indices {
            let id = prefs.books[i].sharedID
            if let value = groups[id]?.value { prefs.books[i].group = value }
            if let value = enabled[id]?.value { prefs.books[i].enabled = value }
        }
        let order = order?.value ?? []
        prefs.books.sort { (order.firstIndex(of: $0.sharedID) ?? Int.max) < (order.firstIndex(of: $1.sharedID) ?? Int.max) }
    }
}

private struct SyncState: Codable {
    var folder: FolderAccess?
    var device = UUID().uuidString.lowercased()
    var record = Changes()
    var baseline: ViewState?
    var lastSync: Date?
}

private enum CloudFiles {
    static func file(_ device: String) -> String { "wire-\(device).json" }

    static func read(_ folder: FolderAccess, _ device: String) throws -> (Changes, Changes?) {
        try folder.access { url in
            let fm = FileManager.default
            var total = Changes()
            var own: Changes?
            let files = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isSymbolicLinkKey])
            for item in files {
                var fileURL = item
                if item.lastPathComponent.hasPrefix(".wire-") && item.lastPathComponent.hasSuffix(".json.icloud") {
                    fileURL = url.appendingPathComponent(String(item.lastPathComponent.dropFirst().dropLast(7)))
                    try fm.startDownloadingUbiquitousItem(at: fileURL)
                }
                let name = fileURL.lastPathComponent
                guard name.hasPrefix("wire-") && name.hasSuffix(".json") else { continue }
                guard try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { continue }
                var issue: NSError?
                var contents: Result<Changes, Error>?
                NSFileCoordinator(filePresenter: nil).coordinate(
                    readingItemAt: fileURL, options: .withoutChanges, error: &issue
                ) { local in
                    contents = Result {
                        let data = try Data(contentsOf: local, options: .mappedIfSafe)
                        guard data.count <= 64 * 1024 * 1024 else { throw Failure("同步文件过大") }
                        let node = try JSONDecoder().decode(Changes.self, from: data)
                        guard node.version == 1 && node.clock >= 0 && node.clock < Int64.max / 2 else {
                            throw Failure("无法识别同步文件版本")
                        }
                        return node
                    }
                }
                if let issue { throw issue }
                guard let contents else { throw Failure("暂时无法读取同步文件") }
                let record = try contents.get()
                total.merge(record)
                if name == file(device) { own = record }
            }
            return (total, own)
        }
    }

    static func write(_ record: Changes, to folder: FolderAccess, device: String) throws {
        let data = try JSONEncoder().encode(record)
        try folder.access { url in
            let target = url.appendingPathComponent(file(device))
            var issue: NSError?
            var result: Result<Void, Error>?
            NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: target, options: .forReplacing, error: &issue) {
                item in
                result = Result { try data.write(to: item, options: .atomic) }
            }
            if let issue { throw issue }
            guard let result else { throw Failure("同步文件写入失败") }
            try result.get()
        }
    }
}

@MainActor
final class CloudSync: ObservableObject {
    private unowned let desk: Desk
    private let url: URL
    private var state: SyncState
    private var pending: Task<Void, Never>?
    private var repeatSync = false
    @Published private(set) var enabled: Bool
    @Published private(set) var busy = false
    @Published private(set) var lastSync: Date?
    @Published var error: String?

    init(_ desk: Desk) {
        self.desk = desk
        url = desk.config.deletingLastPathComponent().appendingPathComponent("SyncState.json")
        let saved =
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SyncState.self, from: $0) } ?? SyncState()
        state = saved
        enabled = saved.folder != nil
        lastSync = saved.lastSync
    }

    private func persist() {
        do { try JSONEncoder().encode(state).write(to: url, options: .atomic) } catch {
            self.error = error.localizedDescription
        }
    }

    func connect(_ url: URL) throws {
        guard url.lastPathComponent.lowercased() == "wiredict" else { throw Failure("请选择 iCloud 云盘中的 WireDict 文件夹。") }
        let access = try FolderAccess(url)
        try access.access { path in
            let keys = try path.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard keys.isDirectory == true && keys.isSymbolicLink != true else { throw Failure("选择的目录不可用。") }
        }
        state.folder = access
        enabled = true
        error = nil
        persist()
    }

    func disconnect() {
        pending?.cancel()
        state.folder = nil
        enabled = false
        error = nil
        persist()
    }

    func changed() {
        guard enabled, let baseline = state.baseline else { return }
        let view = ViewState(desk.prefs)
        guard view != baseline else { return }
        state.record.record(view, from: baseline, author: state.device)
        state.baseline = view
        persist()
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 1_200_000_000) } catch { return }
            await self?.exchange()
        }
    }

    func exchange() async {
        guard let folder = state.folder else { return }
        guard !busy else {
            repeatSync = true
            return
        }
        busy = true
        defer {
            busy = false
            if repeatSync {
                repeatSync = false
                Task { [weak self] in await self?.exchange() }
            }
        }
        do {
            let device = state.device
            let (peer, own) = try await Task.detached(priority: .utility) { try CloudFiles.read(folder, device) }.value
            guard state.folder == folder else { return }
            var next = state.record
            next.merge(peer)
            next.record(ViewState(desk.prefs), from: state.baseline, author: device)
            var prefs = desk.prefs
            next.apply(to: &prefs)
            let view = ViewState(prefs)
            let changedBooks = prefs.books != desk.books
            let different = view != ViewState(desk.prefs)
            state.record = next
            state.baseline = view
            if different {
                desk.prefs = prefs
                desk.save()
                if changedBooks { desk.refresh() }
            }
            persist()
            if own != next {
                try await Task.detached(priority: .utility) { try CloudFiles.write(next, to: folder, device: device) }.value
            }
            guard state.folder == folder else { return }
            error = nil
            lastSync = Date()
            state.lastSync = lastSync
            persist()
        } catch { self.error = error.localizedDescription }
    }
}
