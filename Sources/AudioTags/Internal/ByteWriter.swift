import Foundation

/// A small append-only buffer with the integer layouts the tag formats use.
struct ByteWriter {

    private(set) var data = Data()

    var count: Int { data.count }

    mutating func append(_ byte: UInt8) {
        data.append(byte)
    }

    mutating func append(_ bytes: [UInt8]) {
        data.append(contentsOf: bytes)
    }

    mutating func append(_ other: Data) {
        data.append(other)
    }

    mutating func append(ascii string: String) {
        data.append(contentsOf: Array(string.utf8))
    }

    mutating func append(uint32BigEndian value: UInt32) {
        append([UInt8((value >> 24) & 0xFF),
                UInt8((value >> 16) & 0xFF),
                UInt8((value >> 8) & 0xFF),
                UInt8(value & 0xFF)])
    }

    mutating func append(uint32LittleEndian value: UInt32) {
        append([UInt8(value & 0xFF),
                UInt8((value >> 8) & 0xFF),
                UInt8((value >> 16) & 0xFF),
                UInt8((value >> 24) & 0xFF)])
    }

    mutating func append(uint24BigEndian value: Int) {
        let clamped = UInt32(max(0, min(value, 0xFF_FFFF)))
        append([UInt8((clamped >> 16) & 0xFF),
                UInt8((clamped >> 8) & 0xFF),
                UInt8(clamped & 0xFF)])
    }

    mutating func append(zeros count: Int) {
        guard count > 0 else { return }
        data.append(Data(repeating: 0, count: count))
    }
}

/// Synchsafe integers, as used by ID3v2 sizes.
///
/// Seven significant bits per byte with the high bit always clear, so that a
/// size field can never be mistaken for an MPEG frame sync pattern.
enum Synchsafe {

    static let maximum: UInt32 = 0x0FFF_FFFF

    static func encode(_ value: UInt32) -> [UInt8] {
        let capped = min(value, maximum)
        return [UInt8((capped >> 21) & 0x7F),
                UInt8((capped >> 14) & 0x7F),
                UInt8((capped >> 7) & 0x7F),
                UInt8(capped & 0x7F)]
    }

    static func decode(_ bytes: [UInt8]) -> UInt32 {
        guard bytes.count == 4 else { return 0 }
        var value = UInt32(bytes[0] & 0x7F)
        value = (value << 7) | UInt32(bytes[1] & 0x7F)
        value = (value << 7) | UInt32(bytes[2] & 0x7F)
        value = (value << 7) | UInt32(bytes[3] & 0x7F)
        return value
    }

    /// Plain big-endian, used by ID3v2.3 frame sizes.
    static func decodePlain(_ bytes: [UInt8]) -> UInt32 {
        guard bytes.count == 4 else { return 0 }
        var value = UInt32(bytes[0])
        value = (value << 8) | UInt32(bytes[1])
        value = (value << 8) | UInt32(bytes[2])
        value = (value << 8) | UInt32(bytes[3])
        return value
    }
}
