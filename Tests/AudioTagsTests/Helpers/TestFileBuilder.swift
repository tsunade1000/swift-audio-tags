import Foundation
@testable import AudioTags

/// Builds synthetic FLAC and ID3-tagged files, byte for byte.
///
/// The parsers walk bit-packed headers and attacker-influenced length fields,
/// where an off-by-one is invisible in review but corrupts real files. Building
/// inputs from the specification — rather than checking in sample media — keeps
/// the tests readable and lets each one isolate a single structural detail.
enum TestFileBuilder {

    // MARK: - FLAC

    /// A `STREAMINFO` payload with the bit packing the specification requires:
    /// `sampleRate(20) | channels-1(3) | bitsPerSample-1(5) | totalSamples(36)`.
    static func streamInfo(sampleRate: Int = 44_100,
                           channels: Int = 2,
                           bitsPerSample: Int = 16,
                           totalSamples: Int = 441_000) -> Data {
        var bytes = [UInt8](repeating: 0, count: 34)
        bytes[10] = UInt8((sampleRate >> 12) & 0xFF)
        bytes[11] = UInt8((sampleRate >> 4) & 0xFF)
        bytes[12] = UInt8(((sampleRate & 0x0F) << 4)
                          | ((channels - 1) << 1)
                          | (((bitsPerSample - 1) >> 4) & 0x01))
        bytes[13] = UInt8(((((bitsPerSample - 1) & 0x0F) << 4)
                           | ((totalSamples >> 32) & 0x0F)) & 0xFF)
        bytes[14] = UInt8((totalSamples >> 24) & 0xFF)
        bytes[15] = UInt8((totalSamples >> 16) & 0xFF)
        bytes[16] = UInt8((totalSamples >> 8) & 0xFF)
        bytes[17] = UInt8(totalSamples & 0xFF)
        return Data(bytes)
    }

    static func vorbisComment(_ entries: [String], vendor: String = "test") -> Data {
        var writer = ByteWriter()
        let vendorData = Data(vendor.utf8)
        writer.append(uint32LittleEndian: UInt32(vendorData.count))
        writer.append(vendorData)
        writer.append(uint32LittleEndian: UInt32(entries.count))
        for entry in entries {
            let encoded = Data(entry.utf8)
            writer.append(uint32LittleEndian: UInt32(encoded.count))
            writer.append(encoded)
        }
        return writer.data
    }

    static func pictureBlock(_ picture: AttachedPicture) -> Data {
        FLACTagWriter.encodePicture(picture)
    }

    static func flacBlock(kind: UInt8, payload: Data, isLast: Bool) -> Data {
        FLACMetadataBlock(rawKind: kind, payload: payload).encoded(isLast: isLast)
    }

    /// Assembles a complete FLAC file.
    static func flac(blocks: [(kind: UInt8, payload: Data)],
                     audioBytes: Int = 4_096) -> Data {
        var data = FLACContainer.magic
        for (index, block) in blocks.enumerated() {
            data.append(flacBlock(kind: block.kind,
                                  payload: block.payload,
                                  isLast: index == blocks.count - 1))
        }
        data.append(Data(repeating: 0xAA, count: audioBytes))
        return data
    }

    /// The common case: stream info plus comments, optionally with pictures.
    static func flacFile(comments: [String],
                         pictures: [AttachedPicture] = [],
                         sampleRate: Int = 44_100,
                         channels: Int = 2,
                         bitsPerSample: Int = 16,
                         totalSamples: Int = 441_000,
                         audioBytes: Int = 4_096) -> Data {
        var blocks: [(UInt8, Data)] = [
            (0, streamInfo(sampleRate: sampleRate, channels: channels,
                           bitsPerSample: bitsPerSample, totalSamples: totalSamples)),
            (4, vorbisComment(comments))
        ]
        for picture in pictures {
            blocks.append((6, pictureBlock(picture)))
        }
        return flac(blocks: blocks, audioBytes: audioBytes)
    }

    // MARK: - ID3

    /// A text frame body: encoding byte followed by the text.
    static func textFrameBody(_ text: String, encoding: ID3TextEncoding = .utf8) -> Data {
        var writer = ByteWriter()
        writer.append(encoding.rawValue)
        switch encoding {
        case .latin1:         writer.append(text.data(using: .isoLatin1) ?? Data())
        case .utf8:           writer.append(Data(text.utf8))
        case .utf16BigEndian: writer.append(text.data(using: .utf16BigEndian) ?? Data())
        case .utf16WithBOM:   writer.append(text.data(using: .utf16) ?? Data())
        }
        return writer.data
    }

    /// A version 2.4 frame, with a synchsafe size.
    static func frame24(_ identifier: String, _ payload: Data, flags: [UInt8] = [0, 0]) -> Data {
        var writer = ByteWriter()
        writer.append(ascii: identifier)
        writer.append(Synchsafe.encode(UInt32(payload.count)))
        writer.append(flags)
        writer.append(payload)
        return writer.data
    }

    /// A version 2.3 frame, whose size is a plain big-endian integer.
    static func frame23(_ identifier: String, _ payload: Data) -> Data {
        var writer = ByteWriter()
        writer.append(ascii: identifier)
        writer.append(uint32BigEndian: UInt32(payload.count))
        writer.append([0, 0])
        writer.append(payload)
        return writer.data
    }

    /// Assembles an ID3-tagged file. `audio` stands in for the MPEG frames and
    /// must come back unchanged from any write.
    static func mp3(frames: Data?,
                    majorVersion: UInt8 = 4,
                    flags: UInt8 = 0,
                    audio: Data = Data((0..<4_096).map { UInt8($0 % 251) })) -> Data {
        var data = Data()
        if let frames {
            data.append(contentsOf: Array("ID3".utf8))
            data.append(contentsOf: [majorVersion, 0x00])
            data.append(flags)
            data.append(contentsOf: Synchsafe.encode(UInt32(frames.count)))
            data.append(frames)
        }
        data.append(audio)
        return data
    }

    static let sampleAudio = Data((0..<4_096).map { UInt8($0 % 251) })

    static func jpeg(byte: UInt8 = 0x11, count: Int = 512) -> Data {
        Data([0xFF, 0xD8, 0xFF] + Array(repeating: byte, count: count))
    }

    static func png(byte: UInt8 = 0x22, count: Int = 256) -> Data {
        Data([0x89, 0x50, 0x4E, 0x47] + Array(repeating: byte, count: count))
    }
}

/// A temporary directory that cleans itself up.
final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AudioTagsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func write(_ data: Data, named name: String) throws -> URL {
        let destination = url.appendingPathComponent(name)
        try data.write(to: destination)
        return destination
    }
}
