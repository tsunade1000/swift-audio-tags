import Foundation

/// The ten-byte header that opens an ID3v2 tag.
public struct ID3v2Header: Equatable, Sendable {

    public static let identifier = Data("ID3".utf8)
    public static let length = 10

    public var majorVersion: UInt8
    public var revision: UInt8
    /// Size of the frame area, excluding this header.
    public var tagSize: Int
    /// Bytes to skip from the start of the file to reach the audio.
    public var totalSize: Int

    public var usesUnsynchronisation: Bool
    public var hasExtendedHeader: Bool
    public var isExperimental: Bool
    public var hasFooter: Bool

    /// `true` when the file carries no ID3v2 tag at all.
    public var isAbsent: Bool { majorVersion == 0 && tagSize == 0 }

    static let absent = ID3v2Header(majorVersion: 0, revision: 0, tagSize: 0, totalSize: 0,
                                    usesUnsynchronisation: false, hasExtendedHeader: false,
                                    isExperimental: false, hasFooter: false)

    /// Reads the header at the start of `data`.
    ///
    /// Returns ``absent`` rather than throwing when there is no tag: a bare MP3
    /// is perfectly valid and simply has no metadata yet.
    public static func parse(_ data: Data) -> ID3v2Header {
        guard data.count >= length, data.prefix(3) == identifier else { return .absent }
        let bytes = [UInt8](data.prefix(length))

        let flags = bytes[5]
        let size = Int(Synchsafe.decode(Array(bytes[6...9])))
        let hasFooter = (flags & 0x10) != 0

        return ID3v2Header(majorVersion: bytes[3],
                           revision: bytes[4],
                           tagSize: size,
                           totalSize: length + size + (hasFooter ? length : 0),
                           usesUnsynchronisation: (flags & 0x80) != 0,
                           hasExtendedHeader: (flags & 0x40) != 0,
                           isExperimental: (flags & 0x20) != 0,
                           hasFooter: hasFooter)
    }

    /// Serialises a version 2.4.0 header with no flags set.
    static func encode(tagSize: Int) -> Data {
        var writer = ByteWriter()
        writer.append(ascii: "ID3")
        writer.append([0x04, 0x00])
        writer.append(0x00)
        writer.append(Synchsafe.encode(UInt32(tagSize)))
        return writer.data
    }
}
