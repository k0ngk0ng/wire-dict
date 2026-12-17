import AVFoundation
import Combine
import WebKit

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

struct Preferences: Codable {
    var books = [Book]()
    var favorites = [String]()
    var history = [String]()
    var style = 0
    var font = 17.0
    var reading = false
    var sidebar = 246.0
    var doubleClick = true
    var menuBar = true
    var voice = true
    var record = true
    #if os(macOS)
        var hotKey = 0
        var globalBindings: [String: GlobalKey]?
        var keys = [String: String]()
    #endif
    var order = [String]()
    var wiki = false
}

struct Visit {
    let word: String
    var scroll = 0.0
}

struct Page: Identifiable {
    let id = UUID()
    var visits = [Visit]()
    var position = -1
    var word: String { position >= 0 ? visits[position].word : "" }
}

enum Sidebar: String, CaseIterable {
    case search = "查词"
    case history = "历史记录"
    case favorite = "收藏"
}

@MainActor
final class Desk: ObservableObject {
    @Published var settingsPage = 0
    let shelf: Shelf
    let config: URL
    lazy var cloud = CloudSync(self)
    lazy var sources = SourceWatch(self)
    var syncClock: Task<Void, Never>?
    #if os(macOS)
        weak var owner: Application?
    #endif
    weak var web: WKWebView?
    @Published var prefs: Preferences
    @Published var query = ""
    @Published var current = ""
    @Published var rendered = ""
    @Published var results = [Entry]()
    @Published var suggestions = [String]()
    @Published var tabs = [Page()]
    @Published var tab = 0
    @Published var section: Sidebar = .search
    @Published var selection = -1
    @Published var searchBody = false
    @Published var collapsed = false
    @Published var group = ""
    @Published var notice: String?
    @Published var status = ""
    @Published var importing = false
    @Published var indexing = false
    @Published var loading = false
    @Published var typing = false
    @Published var chosen = ""
    @Published var focus = 0
    @Published var findVisible = false
    @Published var findText = ""
    @Published var generation = UUID()
    @Published var activeAudio = false
    @Published var collapsedBooks = Set<String>()
    var restoreY = 0.0
    var preview = false
    var audioReady = false
    var player: AVAudioPlayer?
    var voice = AVSpeechSynthesizer()
    var searchJob: Task<Void, Never>?
    var loadJob: Task<Void, Never>?
    var bodyJob: Task<Void, Never>?
    var books: [Book] { prefs.books }
    var favorites: [String] { prefs.favorites }
    var history: [String] { prefs.history }
    var groups: [String] { Set(books.map(\.group).filter { !$0.isEmpty }).sorted() }
    var active: [Book] { books.filter { $0.enabled && (group.isEmpty || $0.group == group) } }
    var options: [String] {
        if section == .search && !query.isEmpty { return suggestions }
        let values = section == .favorite ? favorites : history
        return query.isEmpty ? values : values.filter { $0.folded.contains(query.folded) }
    }

    init(root: URL) {
        shelf = Shelf(root: root.appendingPathComponent("Library"))
        config = root.appendingPathComponent("Preferences.json")
        let fm = FileManager.default
        try? fm.createDirectory(at: shelf.root, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: config), let decoded = try? JSONDecoder().decode(Preferences.self, from: data) {
            prefs = decoded
        } else {
            prefs = Preferences()
            if fm.fileExists(atPath: config.path) {
                let backup = root.appendingPathComponent("Previous-\(UUID().uuidString).json")
                try? fm.copyItem(at: config, to: backup)
                notice = "设置读取失败，已尝试保留原文件。"
            }
        }
    }

    func save() {
        do {
            try JSONEncoder().encode(prefs).write(to: config, options: .atomic)
            cloud.changed()
        } catch {
            notice = "设置未保存，" + error.localizedDescription
        }
    }

    #if os(macOS)
        func add(_ urls: [URL]) async {
            guard !importing && !sources.busy else { return }
            importing = true
            status = "正在查找词典…"
            var failures = [String]()
            let storage = shelf
            do {
                let files = try await Task.detached(priority: .userInitiated) { try Shelf.list(urls) }.value
                if files.isEmpty { throw Failure("所选位置没有 MDX 文件。请选择词典或含有词典的文件夹。") }
                for (i, file) in files.enumerated() {
                    status = "导入 \(i+1)/\(files.count)  " + file.lastPathComponent
                    let old = books.first { $0.origin == file.path }
                    do {
                        let book = try await Task.detached(priority: .userInitiated) {
                            try storage.install(file, replaces: old)
                        }
                        .value
                        if let old, let n = books.firstIndex(of: old) {
                            prefs.books[n] = book
                        } else {
                            prefs.books.append(book)
                        }
                        reorder()
                        save()
                        if !book.warning.isEmpty { failures.append(book.title + " · " + book.warning) }
                        if !query.isEmpty { type(query) }
                    } catch { failures.append(file.lastPathComponent + " · " + error.localizedDescription) }
                }
            } catch { failures.append(error.localizedDescription) }
            importing = false
            status = ""
            if !failures.isEmpty { notice = failures.joined(separator: "\n") }
            refresh()
            startBody()
        }

    #endif
    func startBody() {
        guard !indexing else { return }
        indexing = true
        let storage = shelf
        bodyJob = Task {
            var failed = Set<String>()
            while let book = books.first(where: {
                !failed.contains($0.id) && !FileManager.default.fileExists(atPath: storage.searchURL($0).path)
            }) {
                if !importing { status = "建立全文索引 · " + book.title }
                do { try await Task.detached(priority: .utility) { try storage.buildBody(book) }.value } catch {
                    failed.insert(book.id)
                    notice = book.title + " · 全文索引未完成，" + error.localizedDescription
                }
                if searchBody { type(query) }
            }
            if !importing { status = "" }
            indexing = false
        }
    }

    #if os(macOS)
        static func legacyPaths(_ source: URL) -> [URL] {
            guard
                let xml = try? XMLDocument(
                    contentsOf: source.appendingPathComponent("config"), options: .nodeLoadExternalEntitiesNever)
            else { return [] }
            return ((try? xml.nodes(forXPath: "/config/paths/path")) ?? []).compactMap {
                $0.stringValue.map { URL(fileURLWithPath: $0) }
            }
        }

        func migrate(_ source: URL) {
            func merge(_ first: [String], _ second: [String]) -> [String] {
                var seen = Set<String>()
                return (first + second).filter { !$0.isEmpty && seen.insert($0).inserted }
            }
            if let text = try? String(contentsOf: source.appendingPathComponent("history"), encoding: .utf8) {
                let entries: [String] = text.components(separatedBy: .newlines).compactMap { line in
                    let parts = line.split(separator: " ", maxSplits: 1)
                    guard parts.count == 2, Int(parts[0]) != nil else { return nil }
                    return String(parts[1]).clean
                }
                prefs.history = merge(history, entries)
            }
            if let xml = try? XMLDocument(
                contentsOf: source.appendingPathComponent("favorites"), options: .nodeLoadExternalEntitiesNever)
            {
                prefs.favorites = merge(
                    favorites, ((try? xml.nodes(forXPath: "//headword")) ?? []).compactMap(\.stringValue))
            }
            if let xml = try? XMLDocument(
                contentsOf: source.appendingPathComponent("config"), options: .nodeLoadExternalEntitiesNever)
            {
                prefs.order = ((try? xml.nodes(forXPath: "/config/dictionaryOrder/dictionary/@name")) ?? []).compactMap(
                    \.stringValue)
                reorder()
            }
            save()
        }

        func reorder() {
            let order = prefs.order
            if !order.isEmpty {
                prefs.books.sort {
                    (order.firstIndex(of: $0.title) ?? Int.max) < (order.firstIndex(of: $1.title) ?? Int.max)
                }
            }
        }

    #endif
    func refresh() {
        if !groups.contains(group) { group = "" }
        if !current.isEmpty { load(current) }
        if !query.isEmpty { type(query) }
    }

    func type(_ input: String) {
        query = input
        selection = -1
        searchJob?.cancel()
        suggestions = []
        typing = false
        guard !input.clean.isEmpty, section == .search else { return }
        let (pool, storage, body) = (active, shelf, searchBody)
        typing = true
        searchJob = Task {
            do {
                try await Task.sleep(nanoseconds: body ? 180_000_000 : 38_000_000)
                let list = try await Task.detached(priority: .userInitiated) {
                    try storage.suggest(input, in: pool, full: body, limit: body ? 250 : 80)
                }.value
                guard !Task.isCancelled else { return }
                suggestions = list
                if list.first?.folded == input.folded && !body && current != list.first && selection == -1,
                    let exact = list.first
                {
                    peek(exact)
                }
            } catch {
                guard !Task.isCancelled else { return }
                notice = error.localizedDescription
            }
            typing = false
        }
    }

    func move(_ amount: Int) {
        guard !options.isEmpty else { return }
        selection = max(0, min(options.count - 1, selection + amount))
        peek(options[selection])
    }

    func commit() {
        if options.indices.contains(selection) {
            open(options[selection])
        } else if searchBody || query.contains("*") || query.contains("?") || section != .search {
            if let word = options.first { open(word) }
        } else if !query.clean.isEmpty {
            open(query.clean)
        }
    }

    func peek(_ word: String) {
        preview = true
        load(word)
    }

    func open(_ word: String, background: Bool = false, keepSearch: Bool = false) {
        let word = word.clean
        guard !word.isEmpty else { return }
        if background {
            tabs.append(Page(visits: [Visit(word: word)], position: 0))
            return
        }
        if tabs[tab].word != word {
            var page = tabs[tab]
            page.visits = Array(page.visits.prefix(page.position + 1).suffix(149))
            page.visits.append(Visit(word: word))
            page.position = page.visits.count - 1
            tabs[tab] = page
        }
        if !keepSearch && section == .search && !searchBody && query != word { type(word) }
        if prefs.record {
            prefs.history.removeAll { $0 == word }
            prefs.history.insert(word, at: 0)
            prefs.history = Array(history.prefix(10000))
            save()
        }
        preview = false
        load(word)
    }

    func load(_ word: String, scroll: Double = 0) {
        loadJob?.cancel()
        current = word
        rendered = ""
        restoreY = scroll
        collapsedBooks = []
        let pool = active
        let storage = shelf
        loading = !word.isEmpty
        if word.isEmpty {
            results = []
            generation = UUID()
            return
        }
        loadJob = Task {
            do {
                let entries = try await Task.detached(priority: .userInitiated) { try storage.lookup(word, in: pool) }.value
                guard !Task.isCancelled else { return }
                results = entries
            } catch {
                guard !Task.isCancelled else { return }
                notice = error.localizedDescription
                results = []
            }
            loading = false
            chosen = results.first?.id ?? ""
            generation = UUID()
            if results.isEmpty { rendered = word }
        }
    }

    func remember(_ y: Double) {
        guard !preview, tabs[tab].word == current, tabs[tab].position >= 0 else { return }
        let pos = tabs[tab].position
        tabs[tab].visits[pos].scroll = y
    }

    func navigate(_ amount: Int) {
        let next = tabs[tab].position + amount
        if tabs[tab].visits.indices.contains(next) {
            tabs[tab].position = next
            activate(tab)
        }
    }

    #if os(macOS)
        func newTab() {
            tabs.append(Page())
            activate(tabs.count - 1)
            focusSearch()
        }

        func closeTab() {
            guard tabs.count > 1 else {
                owner?.window.performClose(nil)
                return
            }
            tabs.remove(at: tab)
            activate(min(tab, tabs.count - 1))
        }

    #endif
    func activate(_ i: Int) {
        tab = i
        preview = false
        section = .search
        searchBody = false
        let page = tabs[i]
        type(page.word)
        load(page.word, scroll: page.position >= 0 ? page.visits[page.position].scroll : 0)
    }

    func focusSearch(_ body: Bool = false) {
        section = .search
        searchBody = body
        collapsed = false
        type(query)
        focus += 1
    }

    func star(_ word: String) {
        if let n = favorites.firstIndex(of: word) {
            prefs.favorites.remove(at: n)
        } else if !word.isEmpty {
            prefs.favorites.insert(word, at: 0)
        }
        save()
    }

    func jump(_ i: Int) {
        guard results.indices.contains(i) else { return }
        chosen = results[i].id
        web?.evaluateJavaScript("go(\(i))")
    }

    func find(_ backwards: Bool = false) {
        let settings = WKFindConfiguration()
        settings.backwards = backwards
        web?.find(findText, configuration: settings) { _ in }
    }

    func pronounce(_ word: String, entries: [Entry]) {
        if player?.isPlaying == true || voice.isSpeaking {
            player?.stop()
            voice.stopSpeaking(at: .immediate)
            return
        }
        for entry in entries {
            if let range = entry.html.range(of: #"(?i)sound://[^"'<>\s]+"#, options: .regularExpression) {
                play(String(entry.html[range].dropFirst(8)), entry.book)
                return
            }
        }
        guard prefs.voice else { return }
        let line = AVSpeechUtterance(string: word)
        line.voice = AVSpeechSynthesisVoice(
            language: word.range(of: #"[\p{Han}]"#, options: .regularExpression) == nil ? "en-US" : "zh-CN")
        voice.speak(line)
    }

    func play(_ path: String, _ book: Book) {
        audioReady = false
        let storage = shelf
        Task {
            do {
                let bytes = try await Task.detached { try storage.resource(path.removingPercentEncoding ?? path, in: book) }
                    .value
                #if os(iOS)
                    try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers])
                #endif
                player?.stop()
                player = try AVAudioPlayer(data: Self.audioData(bytes))
                audioReady = player?.prepareToPlay() == true
                if player?.play() != true { throw Failure("音频设备不可用") }
            } catch { notice = "发音失败，" + error.localizedDescription }
        }
    }

    static func audioData(_ bytes: Data) throws -> Data {
        #if os(macOS)
            guard bytes.starts(with: "OggS".utf8) else { return bytes }
            var rate: Int32 = 0
            var frames = 0
            let pcm = bytes.withUnsafeBytes {
                gd_decode_ogg($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &rate, &frames)
            }
            guard let pcm else { throw Failure("不支持此音频编码") }
            defer { free(pcm) }
            guard frames > 0, (4000...192000).contains(rate) else { throw Failure("音频数据无效") }
            var wav = Data("RIFF".utf8)
            func add<T: FixedWidthInteger>(_ n: T) { withUnsafeBytes(of: n.littleEndian) { wav.append(contentsOf: $0) } }
            add(UInt32(36 + frames * 2))
            wav.append(Data("WAVEfmt ".utf8))
            add(UInt32(16))
            add(UInt16(1))
            add(UInt16(1))
            add(rate)
            add(rate * 2)
            add(UInt16(2))
            add(UInt16(16))
            wav.append(Data("data".utf8))
            add(UInt32(frames * 2))
            wav.append(Data(bytes: pcm, count: frames * 2))
            return wav
        #else
            return bytes
        #endif
    }
}
