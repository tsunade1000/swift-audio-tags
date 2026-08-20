import Foundation

/// One entry in a FLAC file's metadata block section.
///
/// `kind` is kept as a raw value so that block types this package does not
/// interpret — `SEEKTABLE`, `CUESHEET`, `APPLICATION`, or anything a future
/// revision adds — survive a rewrite untouched.
struct FLACMetadataBlock: Equatable {

    enum Kind: UInt8 {
        case streamInfo = 0
        case padding = 1
        case application = 2
        case seekTable = 3
        case vorbisComment = 4
        case cueSheet = 5
        case picture = 6
    }

    var rawKind: UInt8
    var payload: Data

    var kind: Kind? { Kind(rawValue: rawKind) }

    /// Serialises the block, including its four-byte header.
    func encoded(isLast: Bool) -> Data {
        var writer = ByteWriter()
        writer.append(isLast ? (rawKind | 0x80) : (rawKind & 0x7F))
        writer.append(uint24BigEndian: payload.count)
        writer.append(payload)
        return writer.data
    }
}

/// The metadata block section of a FLAC file, plus where the audio begins.
struct FLACLayout {
    var blocks: [FLACMetadataBlock]
    /// Offset of the first audio frame, i.e. the end of the block section.
    var audioOffset: Int
}

enum FLACContainer {

    static let magic = Data("fLaC".utf8)

    /// Largest metadata section this package will walk.
    ///
    /// A malformed or hostile file could otherwise declare block lengths that
    /// march through gigabytes of audio.
    static let maximumMetadataBytes = 64 * 1024 * 1024

    static func isFLAC(_ data: Data) -> Bool {
        data.count >= 4 && data.prefix(4) == magic
    }

    /// Walks the metadata block section.
    ///
    /// - Throws: ``TagError/unsupportedFormat(_:)`` when the magic is absent,
    ///   ``TagError/truncated(_:)`` when a block runs past the end of the file.
    static func parse(_ data: Data) throws -> FLACLayout {
        guard isFLAC(data) else {
            throw TagError.unsupportedFormat("missing fLaC signature")
        }

        var reader = ByteReader(data)
        reader.skip(4)

        var blocks: [FLACMetadataBlock] = []
        var isLast = false

        while !isLast {
            guard let header = reader.readByte(),
                  let length = reader.readUInt24BigEndian() else {
                throw TagError.truncated("FLAC metadata block header")
            }
            isLast = (header & 0x80) != 0

            guard reader.offset + length <= data.endIndex,
                  reader.offset + length <= FLACContainer.maximumMetadataBytes else {
                throw TagError.truncated("FLAC metadata block payload")
            }
            guard let payload = reader.read(length) else {
                throw TagError.truncated("FLAC metadata block payload")
            }
            blocks.append(FLACMetadataBlock(rawKind: header & 0x7F, payload: payload))
        }

        return FLACLayout(blocks: blocks, audioOffset: reader.offset)
    }

    /// Rebuilds a file from a block list and the untouched audio payload.
    static func assemble(blocks: [FLACMetadataBlock], audio: Data) -> Data {
        var output = Data()
        output.append(magic)
        for (index, block) in blocks.enumerated() {
            output.append(block.encoded(isLast: index == blocks.count - 1))
        }
        output.append(audio)
        return output
    }
}
