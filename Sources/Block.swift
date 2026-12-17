import Foundation

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ detail: String) { errorDescription = detail }
}

struct Cursor {
    let data: Data
    var position = 0

    mutating func take(_ count: Int) throws -> Range<Int> {
        guard position >= 0, count >= 0, position <= data.count, count <= data.count - position else {
            throw Failure("文件不完整或区块长度错误")
        }
        defer { position += count }
        return position..<(position + count)
    }

    mutating func read(_ count: Int) throws -> Data {
        let range = try take(count)
        return data.subdata(in: range)
    }

    mutating func number(_ width: Int) throws -> Int {
        let start = try take(width).lowerBound
        return try data.withUnsafeBytes { raw in
            switch width {
            case 8:
                let bits = UInt64(bigEndian: raw.loadUnaligned(fromByteOffset: start, as: UInt64.self))
                guard bits < 1 << 55 else { throw Failure("超出词典大小限制") }
                return Int(bits)
            case 4: return Int(UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: start, as: UInt32.self)))
            case 2: return Int(UInt16(bigEndian: raw.loadUnaligned(fromByteOffset: start, as: UInt16.self)))
            default: return Int(raw[start])
            }
        }
    }

    mutating func headword(_ encoding: String.Encoding) throws -> String {
        let start = position
        let n = encoding == .utf16LittleEndian ? 2 : 1
        let end = try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
            var i = start
            while i <= raw.count - n {
                if raw[i] == 0 && (n == 1 || raw[i + 1] == 0) { return i }
                i += n
            }
            throw Failure("词头缺少结束符")
        }
        position = end + n
        let bytes = data[start..<end]
        if encoding == .utf8 { return String(decoding: bytes, as: UTF8.self) }
        guard let text = String(data: bytes, encoding: encoding) else { throw Failure("词头编码不正确") }
        return text
    }
}

enum Block {
    static func sum(_ data: Data) -> Int {
        data.withUnsafeBytes { Int(adler32(1, $0.bindMemory(to: UInt8.self).baseAddress, UInt32($0.count))) }
    }

    static func unpack(_ data: Data, _ length: Int, encrypted: Bool = false) throws -> Data {
        guard length > 0, length <= 512 * 1024 * 1024, data.count >= 8 else { throw Failure("区块大小无效") }
        var cursor = Cursor(data: data)
        let type = try cursor.number(4)
        let checksum = try cursor.number(4)
        var body = try cursor.read(data.count - 8)
        if encrypted {
            let key = digest(Array(data[4..<8]) + [0x95, 0x36, 0, 0])
            var last: UInt8 = 0x36
            for i in body.indices {
                let current = body[i]
                body[i] = (current >> 4 | current << 4) ^ last ^ UInt8(truncatingIfNeeded: i) ^ key[i % 16]
                last = current
            }
        }
        var output = Data()
        switch type {
        case 0: output = body
        case 0x0100_0000, 0x0200_0000:
            #if os(iOS) || PORTABLE_LZO
                if type == 0x0100_0000 {
                    output = try LZO.expand(body, size: length)
                    break
                }
            #endif
            output = Data(count: length)
            var size = UInt(length)
            let result = output.withUnsafeMutableBytes { (dest: UnsafeMutableRawBufferPointer) -> Int32 in
                body.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int32 in
                    guard let src = source.bindMemory(to: UInt8.self).baseAddress,
                        let dst = dest.bindMemory(to: UInt8.self).baseAddress
                    else { return -1 }
                    #if !os(iOS) && !PORTABLE_LZO
                        if type == 0x0100_0000 { return lzo1x_decompress_safe(src, UInt(source.count), dst, &size, nil) }
                    #endif
                    return uncompress(dst, &size, src, UInt(source.count))
                }
            }
            guard result == 0, size == length else { throw Failure("区块解压失败") }
        default: throw Failure("未支持的 MDict 压缩格式")
        }
        guard output.count == length, sum(output) == checksum else { throw Failure("词典内容校验失败") }
        return output
    }

    private static func digest(_ bytes: [UInt8]) -> [UInt8] {
        let order = [
            [
                0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 7, 4, 13, 1, 10, 6, 15, 3, 12, 0, 9, 5, 2, 14, 11, 8,
                3, 10, 14, 4, 9, 15, 8, 1, 2, 7, 0, 6, 13, 11, 5, 12, 1, 9, 11, 10, 0, 8, 12, 4, 13, 3, 7, 15, 14, 5, 6, 2,
            ],
            [
                5, 14, 7, 0, 9, 2, 11, 4, 13, 6, 15, 8, 1, 10, 3, 12, 6, 11, 3, 7, 0, 13, 5, 10, 14, 15, 8, 12, 4, 9, 1, 2,
                15, 5, 1, 3, 7, 14, 6, 9, 11, 8, 12, 2, 10, 0, 4, 13, 8, 6, 4, 1, 3, 11, 15, 0, 5, 12, 2, 13, 9, 7, 10, 14,
            ],
        ]
        let shifts = [
            [
                11, 14, 15, 12, 5, 8, 7, 9, 11, 13, 14, 15, 6, 7, 9, 8, 7, 6, 8, 13, 11, 9, 7, 15, 7, 12, 15, 9, 11, 7, 13,
                12, 11, 13, 6, 7, 14, 9, 13, 15, 14, 8, 13, 6, 5, 12, 7, 5, 11, 12, 14, 15, 14, 15, 9, 8, 9, 14, 5, 6, 8, 6,
                5, 12,
            ],
            [
                8, 9, 9, 11, 13, 15, 15, 5, 7, 7, 8, 11, 14, 14, 12, 6, 9, 13, 15, 7, 12, 8, 9, 11, 7, 7, 12, 7, 6, 15, 13,
                11, 9, 7, 15, 11, 8, 6, 6, 14, 12, 13, 5, 14, 13, 13, 7, 5, 15, 5, 8, 11, 14, 14, 6, 14, 6, 9, 12, 9, 12, 5,
                15, 8,
            ],
        ]
        let constants: [[UInt32]] = [
            [0, 0x5a82_7999, 0x6ed9_eba1, 0x8f1b_bcdc], [0x50a2_8be6, 0x5c4d_d124, 0x6d70_3ef3, 0],
        ]
        let seed: [UInt32] = [0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476]
        var words = [UInt32](repeating: 0, count: 16)
        for (i, byte) in bytes.enumerated() { words[i / 4] |= UInt32(byte) << ((i % 4) * 8) }
        words[2] = 128
        words[14] = 64
        func round(_ side: Int) -> [UInt32] {
            var (a, b, c, d) = (seed[0], seed[1], seed[2], seed[3])
            for i in 0..<64 {
                let group = i / 16
                let f: UInt32
                switch side == 0 ? group : 3 - group {
                case 0: f = b ^ c ^ d
                case 1: f = (b & c) | (~b & d)
                case 2: f = (b | ~c) ^ d
                default: f = (b & d) | (c & ~d)
                }
                let value = a &+ f &+ words[order[side][i]] &+ constants[side][group]
                let shift = shifts[side][i]
                (a, b, c, d) = (d, (value << shift) | (value >> (32 - shift)), b, c)
            }
            return [a, b, c, d]
        }
        let left = round(0)
        let right = round(1)
        var result: [UInt8] = []
        for i in 0..<4 {
            let word = seed[(i + 1) % 4] &+ left[(i + 2) % 4] &+ right[(i + 3) % 4]
            result += withUnsafeBytes(of: word.littleEndian) { Array($0) }
        }
        return result
    }
}
