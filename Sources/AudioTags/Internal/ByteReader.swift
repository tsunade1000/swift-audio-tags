import Foundation

/// A bounds-checked sequential reader over a `Data` slice.
///
/// Every accessor returns `nil` rather than trapping when the buffer is too
/// short. Tag parsers walk attacker-influenced length fields, so a truncated or
/// hostile file must fail cleanly instead of crashing the host application.
struct ByteReader {

    private let data: Data
    private(set) var offset: Int

    init(_ data: Data) {
        self.data = data
        self.offset = data.startIndex
    }

    /// Bytes left before the end of the buffer.
    var remaining: Int { max(0, data.endIndex - offset) }

    var isAtEnd: Bool { remaining == 0 }

    mutating func skip(_ count: Int) {
        offset = min(data.endIndex, offset + max(0, count))
    }

    mutating func read(_ count: Int) -> Data? {
        guard count >= 0, remaining >= count else { return nil }
        let slice = data[offset..<(offset + count)]
        offset += count
        return Data(slice)
    }

    /// Everything from the cursor to the end.
    mutating func readRest() -> Data {
        let slice = data[offset...]
        offset = data.endIndex
        return Data(slice)
    }

    mutating func readByte() -> UInt8? {
        guard remaining >= 1 else { return nil }
        let byte = data[offset]
        offset += 1
        return byte
    }

    mutating func readUInt32BigEndian() -> UInt32? {
        guard let bytes = read(4).map([UInt8].init) else { return nil }
        var value = UInt32(bytes[0])
        value = (value << 8) | UInt32(bytes[1])
        value = (value << 8) | UInt32(bytes[2])
        value = (value << 8) | UInt32(bytes[3])
        return value
    }

    mutating func readUInt32LittleEndian() -> UInt32? {
        guard let bytes = read(4).map([UInt8].init) else { return nil }
        var value = UInt32(bytes[3])
        value = (value << 8) | UInt32(bytes[2])
        value = (value << 8) | UInt32(bytes[1])
        value = (value << 8) | UInt32(bytes[0])
        return value
    }

    mutating func readUInt24BigEndian() -> Int? {
        guard let bytes = read(3).map([UInt8].init) else { return nil }
        return Int(bytes[0]) << 16 | Int(bytes[1]) << 8 | Int(bytes[2])
    }

    /// Reads `count` bytes as UTF-8, falling back to Latin-1.
    ///
    /// Vorbis comments are defined as UTF-8, but files produced by older
    /// taggers are not always valid; refusing to decode them would lose tags
    /// that other players display fine.
    mutating func readString(_ count: Int) -> String? {
        guard let slice = read(count) else { return nil }
        return String(data: slice, encoding: .utf8)
            ?? String(data: slice, encoding: .isoLatin1)
    }
}

extension Data {
    /// Big-endian 32-bit integer starting at the buffer's first byte.
    var uint32BigEndian: UInt32 {
        var reader = ByteReader(self)
        return reader.readUInt32BigEndian() ?? 0
    }
}
