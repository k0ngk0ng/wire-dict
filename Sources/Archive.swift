import Foundation

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) }
    var folded: String {
        folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")
        ).clean
    }
    var resourceKey: String {
        replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }
    var plain: String {
        var value = self
        for rx in Self.removals {
            value = rx.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: " ")
        }
        return value.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").clean
    }
    static let removals = [#"(?is)<(style|script)\b[^>]*>.*?</\1>"#, "<[^>]*>", #"\s+"#].compactMap {
        try? NSRegularExpression(pattern: $0)
    }
    var escaped: String {
        replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(
            of: ">", with: "&gt;"
        ).replacingOccurrences(of: "\"", with: "&quot;")
    }
}

final class Archive {
    struct Chunk {
        let start: Int
        let length: Int
        let offset: Int
        let packed: Int
    }

    let title: String
    let data: Data
    let encoding: String.Encoding
    let width: Int
    let count: Int
    let keyStart: Int
    let keySize: Int
    let table: Data
    let keyCount: Int
    let chunks: [Chunk]
    let total: Int
    var styles: [String: (String, String)] = [:]
    private var previous: (Int, Data)?

    init(_ url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        var cursor = Cursor(data: data)
        let size = try cursor.number(4)
        guard size < 8_388_608 else { throw Failure("词典头部过大") }
        let bytes = try cursor.read(size)
        let crc = try cursor.number(4)
        guard Int(UInt32(crc).byteSwapped) == Block.sum(bytes) || crc == Block.sum(bytes),
            let header = String(data: bytes, encoding: .utf16LittleEndian)
        else { throw Failure("词典头部无效") }
        func field(_ key: String) -> String {
            guard let range = header.range(of: "(?i)\\b" + key + #"\s*=\s*"[^"]*""#, options: .regularExpression),
                let first = header[range].firstIndex(of: "\"")
            else { return "" }
            return String(header[header.index(after: first)..<range.upperBound].dropLast()).replacingOccurrences(
                of: "&quot;", with: "\""
            ).replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(
                of: "&amp;", with: "&")
        }
        let version = Double(field("GeneratedByEngineVersion")) ?? Double(field("RequiredEngineVersion")) ?? 0
        guard version >= 1 && version < 3 else { throw Failure("支持 MDict 1.x 和 2.x，当前版本 \(version)") }
        let protection = field("Encrypted").lowercased()
        guard ["", "no", "0", "2"].contains(protection) else { throw Failure("此词典需要注册授权，不能直接读取") }
        let titleText = field("Title").plain
        title =
            titleText.isEmpty || titleText.hasPrefix("Title (No HTML")
            ? url.deletingPathExtension().lastPathComponent : String(titleText.prefix(120))
        let charset = field("Encoding").lowercased().replacingOccurrences(of: "-", with: "")
        if url.pathExtension.lowercased() == "mdd" || charset.hasPrefix("utf16") {
            encoding = .utf16LittleEndian
        } else if ["gb2312", "gbk", "gb18030"].contains(charset) {
            encoding = .init(rawValue: CFStringConvertEncodingToNSStringEncoding(0x0632))
        } else if charset.hasPrefix("big5") {
            encoding = .init(rawValue: CFStringConvertEncodingToNSStringEncoding(0x0a03))
        } else {
            encoding = .utf8
        }
        let css = field("StyleSheet").replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for i in stride(from: 0, to: css.count - 2, by: 3) { styles[css[i].clean] = (css[i + 1], css[i + 2]) }
        width = version >= 2 ? 8 : 4
        let metadata = try cursor.read(width == 8 ? 40 : 16)
        var info = Cursor(data: metadata)
        keyCount = try info.number(width)
        count = try info.number(width)
        let expanded = width == 8 ? try info.number(8) : 0
        let infoLength = try info.number(width)
        keySize = try info.number(width)
        if width == 8 {
            guard try cursor.number(4) == Block.sum(metadata) else { throw Failure("词头索引校验失败") }
        }
        let packedInfo = try cursor.read(infoLength)
        table = width == 8 ? try Block.unpack(packedInfo, expanded, encrypted: protection == "2") : packedInfo
        keyStart = cursor.position
        _ = try cursor.take(keySize)
        let records = try cursor.number(width)
        _ = try cursor.number(width)
        let length = try cursor.number(width)
        let compressedSize = try cursor.number(width)
        guard length == records * width * 2, length <= data.count, records < 10_000_000 else { throw Failure("词条区块目录无效") }
        let base = cursor.position + length
        var parts: [Chunk] = []
        var fileOffset = base
        var rawOffset = 0
        for _ in 0..<records {
            let packed = try cursor.number(width)
            let raw = try cursor.number(width)
            guard packed >= 8, packed <= data.count - fileOffset, raw <= 536_870_912 else { throw Failure("词条区块被截断") }
            parts.append(Chunk(start: rawOffset, length: raw, offset: fileOffset, packed: packed))
            fileOffset += packed
            rawOffset += raw
        }
        guard fileOffset - base == compressedSize, count > 0, rawOffset > 0 else { throw Failure("词典没有完整内容") }
        chunks = parts
        total = rawOffset
    }

    func enumerate(_ emit: (String, Int, Int) throws -> Void) throws {
        var info = Cursor(data: table)
        var source = Cursor(data: data, position: keyStart)
        var last = -1
        var words = [String]()
        var found = 0
        for _ in 0..<keyCount {
            try Task.checkCancellation()
            let n = try info.number(width)
            for _ in 0..<2 {
                let size = try info.number(width == 8 ? 2 : 1)
                _ = try info.take((size + (width == 8 ? 1 : 0)) * (encoding == .utf16LittleEndian ? 2 : 1))
            }
            let packed = try info.number(width)
            let size = try info.number(width)
            let raw = try Block.unpack(source.read(packed), size)
            var part = Cursor(data: raw)
            for _ in 0..<n {
                let pos = try part.number(width)
                guard pos >= last && pos <= total else { throw Failure("词条偏移量异常") }
                if pos != last {
                    for word in words { try emit(word, last, pos) }
                    words.removeAll(keepingCapacity: true)
                    last = pos
                }
                words.append(try part.headword(encoding))
                found += 1
            }
        }
        for word in words { try emit(word, last, total) }
        guard found == count, source.position == keyStart + keySize else { throw Failure("词头数量或区块大小不匹配") }
    }

    func bytes(_ start: Int, _ end: Int) throws -> Data {
        guard start >= 0, start <= end, end <= total, end - start < 256_000_000 else { throw Failure("无法读取该条目") }
        var low = 0
        var high = chunks.count
        while low < high {
            let i = (low + high) / 2
            let item = chunks[i]
            if item.start + item.length <= start { low = i + 1 } else { high = i }
        }
        var result = Data()
        for i in low..<chunks.count {
            let item = chunks[i]
            if item.start >= end { break }
            let decoded: Data
            if let cache = previous, cache.0 == i {
                decoded = cache.1
            } else {
                decoded = try Block.unpack(data.subdata(in: item.offset..<(item.offset + item.packed)), item.length)
                previous = (i, decoded)
            }
            result.append(decoded[max(start - item.start, 0)..<min(end - item.start, item.length)])
        }
        return result
    }

    func article(_ a: Int, _ b: Int) throws -> String {
        let raw = try bytes(a, b)
        var html = (String(data: raw, encoding: encoding) ?? String(decoding: raw, as: UTF8.self)).clean
        if !styles.isEmpty {
            let parts = html.components(separatedBy: "\u{60}")
            html = parts[0]
            var i = 1
            while i < parts.count {
                if i + 1 < parts.count, let pair = styles[parts[i]] {
                    html += pair.0 + parts[i + 1] + pair.1
                    i += 2
                } else {
                    html += "\u{60}" + parts[i]
                    i += 1
                }
            }
        }
        return html
    }
}
