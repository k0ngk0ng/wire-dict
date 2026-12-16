import AVFAudio
import Foundation
import ImageIO

@main
struct LibraryCheck {
    static func main() {
        do { try run() } catch {
            print("FAIL", error.localizedDescription)
            exit(1)
        }
    }

    static func run() throws {
        let fm = FileManager.default
        let checkReal = CommandLine.arguments.contains("--existing")
        let root =
            checkReal
            ? URL.applicationSupportDirectory.appendingPathComponent("WireDict")
            : URL(fileURLWithPath: CommandLine.arguments[1])
        let shelf = Shelf(root: root.appendingPathComponent("Library"))
        var books = [Book]()
        let stamp = Date()
        if checkReal {
            let json = try Data(contentsOf: root.appendingPathComponent("Preferences.json"))
            guard let config = try JSONSerialization.jsonObject(with: json) as? [String: Any], let value = config["books"]
            else { throw Failure("尚无已配置词库") }
            books = try JSONDecoder().decode([Book].self, from: JSONSerialization.data(withJSONObject: value))
        } else {
            for file in try Shelf.list([root.appendingPathComponent("Corpus")]) {
                books.append(try shelf.install(file, replaces: nil))
            }
            print("index_s", Date().timeIntervalSince(stamp))
            fflush(stdout)
            let start = Date()
            for book in books { try shelf.buildBody(book) }
            print("fulltext_s", Date().timeIntervalSince(start))
        }
        let count = books.reduce(0) { $0 + $1.count }
        let resources = books.reduce(0) { $0 + $1.files.count - 1 }
        print("books", books.count, "entries", count, "mdd", resources)
        guard !books.isEmpty else { throw Failure("尚未导入词库") }
        for (number, book) in books.enumerated() {
            let db = try shelf.index(book)
            var checked = 0
            for volume in book.files.indices {
                let source = try Archive(shelf.path(book, volume))
                let row = try db.prepare("SELECT count(*) FROM terms WHERE vol=?")
                row.set(1, volume)
                guard try row.step(), row.number(0) == source.count else { throw Failure("索引数量不一致") }
                for n in [0, source.count / 2, source.count - 1] {
                    let sample = try db.prepare("SELECT word,a,b FROM terms NOT INDEXED WHERE vol=? LIMIT 1 OFFSET ?")
                    sample.set(1, volume)
                    sample.set(2, n)
                    guard try sample.step() else { throw Failure("索引记录缺失") }
                    if volume == 0 {
                        let word = sample.text(0)
                        if !(try shelf.lookup(word, in: [book])).isEmpty { checked += 1 }
                    } else {
                        guard try !source.bytes(sample.number(1), sample.number(2)).isEmpty else { throw Failure("资源为空") }
                        checked += 1
                    }
                }
            }
            guard checked == book.files.count * 3 else { throw Failure("抽查词条未命中") }
            guard fm.fileExists(atPath: shelf.searchURL(book).path) else { throw Failure("全文索引未完成") }
            let countBody = try Database(shelf.searchURL(book)).prepare("SELECT rowid FROM body LIMIT 1")
            guard try countBody.step() else { throw Failure("全文索引为空") }
            if checkReal {
                for (kind, ext) in [("audio", "mp3"), ("audio", "wav"), ("image", "jpg"), ("image", "png")] {
                    let find = try db.prepare("SELECT word FROM terms WHERE vol>0 AND key LIKE ? LIMIT 1")
                    find.set(1, "%." + ext)
                    if try find.step() {
                        let sample = try shelf.resource(find.text(0), in: book)
                        if kind == "audio" {
                            let player = try AVAudioPlayer(data: sample)
                            guard player.duration > 0 else { throw Failure("音频无效") }
                        } else {
                            guard let src = CGImageSourceCreateWithData(sample as CFData, nil),
                                CGImageSourceCreateImageAtIndex(src, 0, nil) != nil
                            else { throw Failure("无法解码图片") }
                        }
                        print("decoded", number + 1, ext, sample.count)
                    }
                }
            }
            print(
                "book", number + 1, "count", book.count, "checked", checked, "of", book.files.count * 3, "body",
                fm.fileExists(atPath: shelf.searchURL(book).path))
            fflush(stdout)
        }
        if checkReal {
            print("COMPLETE")
            return
        }
        guard count == 1_800_000, books.count == 9 else { throw Failure("样本规模错误") }
        for name in ["prefix", "lookup", "body"] {
            var samples = [Double]()
            for i in 0..<25 {
                let start = Date()
                let matches: Int
                switch name {
                case "prefix": matches = try shelf.suggest("term0000\(i % 10)", in: books, full: false).count
                case "lookup": matches = try shelf.lookup("harbor", in: books).count
                default: matches = try shelf.suggest(i % 2 == 0 ? "避风港" : "lighthouse", in: books, full: true).count
                }
                samples.append(Date().timeIntervalSince(start) * 1000)
                guard matches == (name == "prefix" ? 80 : name == "lookup" ? 9 : 1) else { throw Failure("查询结果数量异常") }
            }
            print(name, "p50_ms", samples.sorted()[12], "p95_ms", samples.sorted()[23])
        }
        print("COMPLETE")
    }
}
