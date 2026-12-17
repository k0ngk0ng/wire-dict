import Foundation

final class Database {
    let handle: OpaquePointer

    init(_ url: URL, writing: Bool = false) throws {
        var db: OpaquePointer?
        let flags = writing ? SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            throw Failure("无法打开索引 " + url.lastPathComponent)
        }
        handle = db
        sqlite3_busy_timeout(db, 2000)
    }

    deinit { sqlite3_close_v2(handle) }

    func run(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw issue }
    }

    var issue: Failure { Failure(String(cString: sqlite3_errmsg(handle))) }

    func prepare(_ sql: String) throws -> Statement {
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &pointer, nil) == SQLITE_OK, let pointer else { throw issue }
        return Statement(db: self, pointer: pointer)
    }
}

final class Statement {
    let db: Database
    let pointer: OpaquePointer
    init(db: Database, pointer: OpaquePointer) {
        self.db = db
        self.pointer = pointer
    }
    deinit { sqlite3_finalize(pointer) }

    func set(_ i: Int32, _ value: String) {
        sqlite3_bind_text(pointer, i, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }
    func set(_ i: Int32, _ value: Int) { sqlite3_bind_int64(pointer, i, Int64(value)) }
    func text(_ i: Int32) -> String { sqlite3_column_text(pointer, i).map { String(cString: $0) } ?? "" }
    func number(_ i: Int32) -> Int { Int(sqlite3_column_int64(pointer, i)) }
    func step() throws -> Bool {
        switch sqlite3_step(pointer) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw db.issue
        }
    }
    func insert() throws {
        _ = try step()
        sqlite3_reset(pointer)
    }
}

struct Book: Codable, Hashable, Identifiable {
    let id: String
    let origin: String
    let title: String
    let files: [String]
    let count: Int
    var enabled = true
    var group = ""
    var warning = ""
}

struct Entry: Identifiable {
    let book: Book
    let html: String
    var id: String { book.id }
}

struct Shelf {
    let root: URL
    let fm = FileManager.default
    func folder(_ book: Book) -> URL { root.appendingPathComponent(book.id) }
    func searchURL(_ book: Book) -> URL { folder(book).appendingPathComponent("Body.sqlite") }
    func index(_ book: Book) throws -> Database { try Database(folder(book).appendingPathComponent("Words.sqlite")) }
    func path(_ book: Book, _ volume: Int) -> URL {
        folder(book).appendingPathComponent("Files").appendingPathComponent(book.files[volume])
    }

    static func list(_ urls: [URL]) throws -> [URL] {
        var files = [URL]()
        for url in urls {
            if url.pathExtension.lowercased() == "mdx" {
                files.append(url)
                continue
            }
            let children = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            for entry in children {
                let keys = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if keys.isSymbolicLink == true { continue }
                if keys.isDirectory == true {
                    files += try list([entry])
                } else if entry.pathExtension.lowercased() == "mdx" {
                    files.append(entry)
                }
            }
        }
        var seen = Set<String>()
        return files.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    func install(_ url: URL, replaces old: Book?, origin: String? = nil) throws -> Book {
        let parent = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
        let children = try fm.contentsOfDirectory(
            at: parent, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles])
        let id = UUID().uuidString.lowercased()
        let dir = root.appendingPathComponent(id)
        let assets = dir.appendingPathComponent("Files")
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        var success = false
        defer { if !success { try? fm.removeItem(at: dir) } }
        var volumes = [Int: URL]()
        var extras = [URL]()
        for child in children {
            let props = try child.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
            if props.isSymbolicLink == true { continue }
            let basename = child.deletingPathExtension().lastPathComponent.lowercased()
            let ext = child.pathExtension.lowercased()
            if ext == "mdd" {
                if basename == stem {
                    volumes[0] = child
                } else if basename.hasPrefix(stem + "."), let n = Int(basename.dropFirst(stem.count + 1)), n > 0, n < 10000 {
                    volumes[n] = child
                }
            } else if props.isRegularFile == true
                && [
                    "css", "js", "ttf", "otf", "woff", "woff2", "png", "jpg", "gif", "svg", "webp", "jpeg", "ico", "mp3",
                    "wav", "spx", "ogg", "aac", "m4a",
                ].contains(ext)
            {
                extras.append(child)
            } else if props.isDirectory == true
                && [
                    stem, stem + ".files", "images", "img", "fonts", "styles", "css", "js", "audio", "sounds", "res",
                    "resources",
                ].contains(child.lastPathComponent.lowercased())
            {
                extras.append(child)
            }
        }
        let ordered = volumes.keys.sorted()
        let sources = [url] + ordered.compactMap { volumes[$0] }
        if let old, old.files.count > sources.count { throw Failure("资源卷缺失，已保留上次导入的版本") }
        for file in sources + extras {
            try Task.checkCancellation()
            let dest = assets.appendingPathComponent(file.lastPathComponent)
            try fm.copyItem(at: file, to: dest)
        }
        let db = try Database(dir.appendingPathComponent("Words.sqlite"), writing: true)
        try db.run(
            "PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; BEGIN; CREATE TABLE terms (vol INTEGER, key TEXT, word TEXT, a INTEGER, b INTEGER)"
        )
        let add = try db.prepare("INSERT INTO terms VALUES (?,?,?,?,?)")
        var title = ""
        var count = 0
        for (i, file) in sources.enumerated() {
            let reader = try Archive(assets.appendingPathComponent(file.lastPathComponent))
            if i == 0 {
                title = reader.title
                count = reader.count
            }
            try reader.enumerate { word, a, b in
                add.set(1, i)
                add.set(2, i == 0 ? word.folded : word.resourceKey)
                add.set(3, word)
                add.set(4, a)
                add.set(5, b)
                try add.insert()
            }
        }
        try db.run("CREATE INDEX keys ON terms(vol,key); COMMIT")
        var book = Book(
            id: id, origin: origin ?? url.path, title: title, files: sources.map(\.lastPathComponent), count: count,
            enabled: old?.enabled ?? true, group: old?.group ?? "")
        if let max = ordered.last, max + 1 != ordered.count {
            book.warning = "资源包不连续，请检查缺失的 MDD 分卷"
        }
        success = true
        return book
    }

    func buildBody(_ book: Book) throws {
        let url = searchURL(book)
        if fm.fileExists(atPath: url.path) { return }
        let temp = folder(book).appendingPathComponent("Building.sqlite")
        if fm.fileExists(atPath: temp.path) { try fm.removeItem(at: temp) }
        do {
            let source = try index(book).prepare("SELECT word,a,b FROM terms NOT INDEXED WHERE vol=0")
            let dest = try Database(temp, writing: true)
            try dest.run(
                "PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; CREATE VIRTUAL TABLE body USING fts5(word UNINDEXED, content, tokenize='unicode61'); BEGIN"
            )
            let insert = try dest.prepare("INSERT INTO body VALUES(?,?)")
            let archive = try Archive(path(book, 0))
            var n = 0
            while try source.step() {
                if n % 400 == 0 { try Task.checkCancellation() }
                n += 1
                try autoreleasepool {
                    let html = try archive.article(source.number(1), source.number(2))
                    if !html.hasPrefix("@@@LINK=") {
                        insert.set(1, source.text(0))
                        insert.set(2, Self.tokenize(html.plain))
                        try insert.insert()
                    }
                }
            }
            try dest.run("COMMIT")
        }
        try fm.moveItem(at: temp, to: url)
    }

    static func tokenize(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.utf8.count)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x3400...0x9fff, 0x3040...0x30ff, 0x20000...0x323af:
                result.append(" ")
                result.unicodeScalars.append(scalar)
                result.append(" ")
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    func suggest(_ query: String, in books: [Book], full: Bool, limit: Int = 80) throws -> [String] {
        let key = query.folded
        guard !key.isEmpty else { return [] }
        var list: [String] = []
        var seen = Set<String>()
        for book in books {
            try Task.checkCancellation()
            let row: Statement
            if full {
                guard fm.fileExists(atPath: searchURL(book).path) else { continue }
                row = try Database(searchURL(book)).prepare("SELECT word FROM body WHERE body MATCH ? ORDER BY rank LIMIT ?")
                row.set(1, "\"" + Self.tokenize(key).replacingOccurrences(of: "\"", with: "\"\"") + "\"")
                row.set(2, limit)
            } else if key.contains("*") || key.contains("?") {
                row = try index(book).prepare("SELECT word FROM terms WHERE vol=0 AND key GLOB ? ORDER BY key LIMIT ?")
                row.set(1, key)
                row.set(2, limit)
            } else {
                row = try index(book).prepare("SELECT word FROM terms WHERE vol=0 AND key>=? AND key<? ORDER BY key LIMIT ?")
                row.set(1, key)
                row.set(2, key + "\u{10ffff}")
                row.set(3, limit)
            }
            while try row.step() {
                let word = row.text(0)
                if seen.insert(word).inserted { list.append(word) }
            }
        }
        if full { return Array(list.prefix(limit)) }
        return Array(
            list.sorted { a, b in
                if a == query { return true }
                if b == query { return false }
                return a.localizedStandardCompare(b) == .orderedAscending
            }.prefix(limit))
    }

    func lookup(_ query: String, in books: [Book]) throws -> [Entry] {
        var entries: [Entry] = []
        var lastError: Error?
        for book in books {
            try Task.checkCancellation()
            do {
                let db = try index(book)
                var pending = [query]
                var seen = Set<String>()
                var items = [String]()
                var archive: Archive?
                while !pending.isEmpty && seen.count < 32 {
                    let word = pending.removeLast()
                    if !seen.insert(word.folded).inserted { continue }
                    let row = try db.prepare("SELECT a,b FROM terms WHERE vol=0 AND key=? ORDER BY (word=?) DESC LIMIT 64")
                    row.set(1, word.folded)
                    row.set(2, word)
                    while try row.step() {
                        if archive == nil { archive = try Archive(path(book, 0)) }
                        guard let archive else { continue }
                        let article = try archive.article(row.number(0), row.number(1))
                        if article.hasPrefix("@@@LINK=") {
                            pending.append(String(article.dropFirst(8)).clean)
                        } else if !article.isEmpty && !items.contains(article) {
                            items.append(article)
                        }
                    }
                }
                if !items.isEmpty { entries.append(Entry(book: book, html: items.joined(separator: "<hr>"))) }
            } catch { lastError = error }
        }
        if let lastError, entries.isEmpty { throw lastError }
        return entries
    }

    func resource(_ name: String, in book: Book) throws -> Data {
        let key = name.resourceKey
        guard !key.isEmpty, !key.components(separatedBy: "/").contains("..") else { throw Failure("无效资源路径") }
        let base = folder(book).appendingPathComponent("Files").resolvingSymlinksInPath()
        let file = base.appendingPathComponent(key).resolvingSymlinksInPath()
        if file.path.hasPrefix(base.path + "/"), !["mdx", "mdd"].contains(file.pathExtension.lowercased()),
            let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true,
            (info.fileSize ?? 0) < 128_000_000
        {
            return try Data(contentsOf: file)
        }
        let db = try index(book)
        for volume in 1..<book.files.count {
            let row = try db.prepare("SELECT a,b FROM terms WHERE vol=? AND key=? LIMIT 1")
            row.set(1, volume)
            row.set(2, key)
            if try row.step() { return try Archive(path(book, volume)).bytes(row.number(0), row.number(1)) }
        }
        throw Failure("找不到资源 " + name)
    }
}
