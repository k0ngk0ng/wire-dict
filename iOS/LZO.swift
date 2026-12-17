import Foundation

enum LZO {
    static func expand(_ input: Data, size: Int) throws -> Data {
        let invalid = Failure("LZO 词典区块无效")
        guard input.count >= 3, size > 0, size <= 128 * 1024 * 1024 else { throw invalid }
        var result = Data(count: size)
        try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            try result.withUnsafeMutableBytes { (dest: UnsafeMutableRawBufferPointer) in
                var i = 0
                var j = 0
                func byte() throws -> Int {
                    guard i < src.count else { throw invalid }
                    defer { i += 1 }
                    return Int(src[i])
                }
                func extended(_ n: Int, _ base: Int) throws -> Int {
                    if n > 0 { return n }
                    var count = base
                    var b = try byte()
                    while b == 0 {
                        count += 255
                        guard count <= size else { throw invalid }
                        b = try byte()
                    }
                    return count + b
                }
                func copy(_ count: Int) throws {
                    guard count <= src.count - i, count <= size - j else { throw invalid }
                    for _ in 0..<count {
                        dest[j] = src[i]
                        i += 1
                        j += 1
                    }
                }
                var previous = 0
                if src[0] > 17 {
                    previous = try byte() - 17
                    try copy(previous)
                }
                while i < src.count {
                    let op = try byte()
                    var length: Int
                    var distance: Int
                    var trailing = op & 3
                    if op < 16 && previous == 0 {
                        previous = try extended(op, 15) + 3
                        try copy(previous)
                        continue
                    }
                    if op >= 64 {
                        length = (op >> 5) + 1
                        distance = 1 + ((op >> 2) & 7) + ((try byte()) << 3)
                    } else if op >= 16 {
                        let wide = op < 32
                        let mask = wide ? 7 : 31
                        length = try extended(op & mask, mask) + 2
                        let low = try byte()
                        let high = try byte()
                        trailing = low & 3
                        distance = (low >> 2) + (high << 6)
                        if wide {
                            distance += (op & 8) << 11
                            if distance == 0 {
                                guard i == src.count && j == size && length == 3 else { throw invalid }
                                return
                            }
                            distance += 16384
                        } else {
                            distance += 1
                        }
                    } else {
                        length = previous >= 4 ? 3 : 2
                        distance = (previous >= 4 ? 2049 : 1) + (op >> 2) + ((try byte()) << 2)
                    }
                    guard distance > 0, distance <= j, length <= size - j else { throw invalid }
                    for _ in 0..<length {
                        dest[j] = dest[j - distance]
                        j += 1
                    }
                    try copy(trailing)
                    previous = trailing
                }
                throw invalid
            }
        }
        return result
    }
}
