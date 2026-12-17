import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum PickKind: Int, Identifiable {
    case folder, files
    var id: Int { rawValue }

    @MainActor
    func controller() -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: self == .folder ? [.folder] : [.data], asCopy: false)
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        return picker
    }
}

struct CloudPicker: UIViewControllerRepresentable {
    let kind: PickKind
    let completion: ([URL]) -> Void

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completion: ([URL]) -> Void
        init(_ completion: @escaping ([URL]) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completion(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion([]) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = kind.controller()
        controller.delegate = context.coordinator
        #if WIRE_IOS_TESTS && targetEnvironment(simulator)
            IOSExercise.presentedPicker = controller
        #endif
        return controller
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

@MainActor
final class MobileSession: ObservableObject {
    enum Page: Hashable { case search, saved, library }
    let desk: Desk
    @Published var page = Page.search
    @Published var reading = false
    @Published var picker: PickKind?
    @Published var pending: ImportBatch?
    @Published var pendingTitles = ""
    @Published var settings = false
    @Published var completed = 0
    @Published var total = 0
    private var progressTag: UUID?
    private var selectedURLs = [URL]()

    init() {
        let root = URL.applicationSupportDirectory.appendingPathComponent("WireDict")
        desk = Desk(root: root)
        var directory = desk.shelf.root
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try? directory.setResourceValues(attributes)
        let staging = FileImport(shelf: desk.shelf).staging
        if FileManager.default.fileExists(atPath: staging.path) { try? FileManager.default.removeItem(at: staging) }
    }

    func lookup(_ word: String) {
        guard !word.clean.isEmpty else { return }
        desk.open(word, keepSearch: true)
        reading = true
    }

    func receive(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        guard !desk.importing && !desk.sources.busy && pending == nil else {
            desk.notice = "请等待当前导入完成。"
            return
        }
        guard urls.allSatisfy(\.isFileURL) else {
            desk.notice = "请从「文件」中选择词典。"
            return
        }
        page = .library
        reading = false
        desk.importing = true
        selectedURLs = urls
        completed = 0
        total = 0
        desk.status = "正在读取文件…"
        let importer = FileImport(shelf: desk.shelf)
        let tag = UUID()
        progressTag = tag
        do {
            let batch = try await Task.detached(priority: .userInitiated) {
                try importer.stage(urls) { name in
                    Task { @MainActor in
                        if self.progressTag == tag { self.desk.status = "正在复制 " + name }
                    }
                }
            }.value
            progressTag = nil
            let incoming = batch.sources.map { $0.lastPathComponent.lowercased() }
            guard Set(incoming).count == incoming.count else {
                batch.clear()
                throw Failure("文件夹内有同名 MDX，请分别命名后再导入。")
            }
            let replacements = desk.books.filter { book in incoming.contains(book.files[0].lowercased()) }
            if !replacements.isEmpty {
                pendingTitles = replacements.map(\.title).joined(separator: "、")
                pending = batch
                desk.status = "有同名词典"
            } else {
                await install(batch)
            }
        } catch {
            progressTag = nil
            desk.status = ""
            desk.importing = false
            desk.notice = "无法导入。\(error.localizedDescription)"
        }
    }

    func resolve(replace: Bool) {
        guard let batch = pending else { return }
        pending = nil
        if replace {
            Task { await install(batch) }
        } else {
            batch.clear()
            desk.importing = false
            desk.status = ""
        }
    }

    private func install(_ batch: ImportBatch) async {
        let shelf = desk.shelf
        let prior = desk.books
        var failures = [String]()
        var files = batch.sources
        for old in prior where batch.orphans.contains(where: { FileImport.belongs($0, to: old.files[0]) }) {
            do {
                let source = try await Task.detached { try batch.complete(old, from: shelf) }.value
                files.append(source)
            } catch { failures.append(error.localizedDescription) }
        }
        for resource in batch.orphans where !prior.contains(where: { FileImport.belongs(resource, to: $0.files[0]) }) {
            failures.append("「\(resource.lastPathComponent)」没有对应的 MDX，请同时选择词典文件。")
        }
        total = files.count
        for file in files {
            let name = file.lastPathComponent
            desk.status = "建立词头索引 · " + name
            let old = prior.first { $0.files[0].lowercased() == name.lowercased() }
            do {
                let book = try await Task.detached(priority: .userInitiated) {
                    try shelf.install(file, replaces: old, origin: name)
                }.value
                var books = desk.books
                if let old, let pos = books.firstIndex(where: { $0.id == old.id }) {
                    books[pos] = book
                } else {
                    books.append(book)
                }
                do { try commit(books) } catch {
                    try? FileManager.default.removeItem(at: shelf.folder(book))
                    throw error
                }
                if batch.sources.contains(file) {
                    do { try desk.sources.link(selectedURLs, to: [book], enable: desk.sources.enabled) } catch {
                        desk.sources.error = "无法保留来源权限，请在设置中重新关联原件。"
                    }
                }
                if let old { try? FileManager.default.removeItem(at: shelf.folder(old)) }
                if !book.warning.isEmpty { failures.append(book.title + " · " + book.warning) }
            } catch { failures.append(name + " · " + error.localizedDescription) }
            completed += 1
        }
        batch.clear()
        desk.importing = false
        desk.status = ""
        desk.refresh()
        desk.startBody()
        if !failures.isEmpty { desk.notice = failures.joined(separator: "\n") }
    }

    private func commit(_ books: [Book]) throws {
        var new = desk.prefs
        new.books = books
        try JSONEncoder().encode(new).write(to: desk.config, options: .atomic)
        desk.prefs = new
        desk.cloud.changed()
    }

    func remove(_ book: Book) {
        guard !desk.importing else { return }
        do {
            try commit(desk.books.filter { $0.id != book.id })
            desk.sources.forget(book)
            desk.refresh()
            try FileManager.default.removeItem(at: desk.shelf.folder(book))
        } catch { desk.notice = error.localizedDescription }
    }

    func saveChanges() {
        desk.save()
        desk.refresh()
    }
}

struct MobileArticle: UIViewRepresentable {
    @ObservedObject var desk: Desk

    func makeCoordinator() -> ArticleHandler { ArticleHandler(desk, popup: false) }

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.setURLSchemeHandler(context.coordinator, forURLScheme: "gdres")
        settings.userContentController.add(context.coordinator, name: "reader")
        let view = WKWebView(frame: .zero, configuration: settings)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.keyboardDismissMode = .onDrag
        view.isFindInteractionEnabled = true
        desk.web = view
        return view
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: ArticleHandler) {
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "reader")
        view.navigationDelegate = nil
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let handler = context.coordinator
        guard handler.displayed != desk.generation && !desk.loading && !desk.results.isEmpty else { return }
        handler.displayed = desk.generation
        handler.entries = desk.results
        handler.expected = desk.current
        let html = Layout.page(desk.results, desk.current, desk.prefs, false, desk.generation, desk.restoreY)
        view.loadHTMLString(html, baseURL: URL(string: "gdres://reader/"))
    }
}
