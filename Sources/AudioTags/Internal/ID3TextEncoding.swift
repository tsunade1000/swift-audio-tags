import Foundation

/// The four text encodings an ID3v2 frame may declare in its first byte.
enum ID3TextEncoding: UInt8 {
    case latin1 = 0x00
    case utf16WithBOM = 0x01
    case utf16BigEndian = 0x02
    case utf8 = 0x03

    /// Number of bytes in this encoding's string terminator.
    var terminatorLength: Int {
        switch self {
        case .latin1, .utf8: return 1
        case .utf16WithBOM, .utf16BigEndian: return 2
        }
    }

    func decode(_ data: Data) -> String {
        switch self {
        case .latin1:
            return String(data: data, encoding: .isoLatin1) ?? ""
        case .utf8:
            return String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) ?? ""
        case .utf16BigEndian:
            return String(data: data, encoding: .utf16BigEndian) ?? ""
        case .utf16WithBOM:
            // The byte order mark decides endianness; without one, big-endian
            // is the specification's default.
            let bytes = [UInt8](data.prefix(2))
            if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
                return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? ""
            }
            if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
                return String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? ""
            }
            return String(data: data, encoding: .utf16BigEndian) ?? ""
        }
    }

    /// Splits a payload at this encoding's terminator.
    ///
    /// Used for the frames that pack a descriptor before the text, such as
    /// `COMM`, `USLT` and `APIC`.
    func splitAtTerminator(_ data: Data) -> (head: Data, tail: Data) {
        let length = terminatorLength
        let bytes = [UInt8](data)

        if length == 1 {
            guard let index = bytes.firstIndex(of: 0) else { return (data, Data()) }
            return (Data(bytes[..<index]), Data(bytes[(index + 1)...]))
        }

        var index = 0
        // UTF-16 terminators are aligned on code-unit boundaries; scanning byte
        // by byte would split a legitimate character containing a zero byte.
        while index + 1 < bytes.count {
            if bytes[index] == 0 && bytes[index + 1] == 0 {
                return (Data(bytes[..<index]), Data(bytes[(index + 2)...]))
            }
            index += 2
        }
        return (data, Data())
    }

    /// Encodes a string, choosing the narrowest encoding that represents it.
    ///
    /// Latin-1 keeps tags small and maximally compatible with old software;
    /// UTF-8 is used only when the text needs it.
    static func encode(_ string: String) -> (encoding: ID3TextEncoding, data: Data) {
        if let latin1 = string.data(using: .isoLatin1) {
            return (.latin1, latin1)
        }
        return (.utf8, Data(string.utf8))
    }
}

/// Removal of ID3v2 unsynchronisation.
///
/// When the flag is set, every `0xFF 0x00` pair in the tag stands for a single
/// `0xFF`. Readers must undo this before parsing frames, otherwise every size
/// field past the first affected byte is wrong.
enum Unsynchronisation {

    static func decode(_ data: Data) -> Data {
        guard data.contains(0xFF) else { return data }
        var output = Data()
        output.reserveCapacity(data.count)

        var previousWasFF = false
        for byte in data {
            if previousWasFF && byte == 0x00 {
                previousWasFF = false
                continue
            }
            output.append(byte)
            previousWasFF = (byte == 0xFF)
        }
        return output
    }
}
