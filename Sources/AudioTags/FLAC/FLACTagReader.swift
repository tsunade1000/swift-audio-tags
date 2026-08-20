import Foundation

/// Reads metadata from a FLAC file.
///
/// `AVFoundation` decodes FLAC audio but exposes neither its Vorbis comments
/// nor its embedded pictures, which is the gap this reader fills. Only the
/// metadata section at the head of the file is examined; the audio payload is
/// never loaded.
public enum FLACTagReader {

    /// Reads the tags and stream properties of a FLAC file.
    public static func read(contentsOf url: URL) throws -> (tags: AudioTags, streamInfo: StreamInfo?) {
        let data = try loadHeader(of: url)
        let layout = try FLACContainer.parse(data)

        var tags = AudioTags()
        var streamInfo: StreamInfo?

        for block in layout.blocks {
            switch block.kind {
            case .streamInfo:
                streamInfo = parseStreamInfo(block.payload)
            case .vorbisComment:
                applyVorbisComment(block.payload, to: &tags)
            case .picture:
                if let picture = parsePicture(block.payload) {
                    tags.pictures.append(picture)
                }
            default:
                continue
            }
        }

        // The average bit rate follows from the audio payload size, which the
        // container does not record.
        if var info = streamInfo, let duration = info.duration, duration > 0 {
            let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let audioBytes = max(0, fileSize - layout.audioOffset)
            if audioBytes > 0 {
                info.bitRate = Int(Double(audioBytes) * 8 / duration)
            }
            streamInfo = info
        }

        return (tags, streamInfo)
    }

    /// Reads only what is needed to cover the metadata section.
    ///
    /// Memory-mapping keeps a multi-hundred-megabyte lossless file from being
    /// paged in just to read a few kilobytes of tags.
    private static func loadHeader(of url: URL) throws -> Data {
        do {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw TagError.unreadableFile(url)
        }
    }

    // MARK: - STREAMINFO

    /// Fields are bit-packed from byte 10 onwards:
    /// `sampleRate(20) | channels-1(3) | bitsPerSample-1(5) | totalSamples(36)`.
    static func parseStreamInfo(_ payload: Data) -> StreamInfo? {
        guard payload.count >= 34 else { return nil }
        let bytes = [UInt8](payload)

        let sampleRate = (Int(bytes[10]) << 12) | (Int(bytes[11]) << 4) | (Int(bytes[12]) >> 4)
        let channels = ((Int(bytes[12]) >> 1) & 0x07) + 1
        let bitsPerSample = (((Int(bytes[12]) & 0x01) << 4) | (Int(bytes[13]) >> 4)) + 1

        var totalSamples = UInt64(bytes[13] & 0x0F) << 32
        totalSamples |= UInt64(bytes[14]) << 24
        totalSamples |= UInt64(bytes[15]) << 16
        totalSamples |= UInt64(bytes[16]) << 8
        totalSamples |= UInt64(bytes[17])

        return StreamInfo(sampleRate: sampleRate,
                          channelCount: channels,
                          bitsPerSample: bitsPerSample,
                          totalSamples: totalSamples)
    }

    // MARK: - VORBIS_COMMENT

    /// Layout: `vendorLength(4 LE) | vendor | count(4 LE) | (length(4 LE) | "KEY=value")*`
    static func parseComments(_ payload: Data) -> [(key: String, value: String)] {
        var reader = ByteReader(payload)
        guard let vendorLength = reader.readUInt32LittleEndian() else { return [] }
        reader.skip(Int(vendorLength))
        guard let count = reader.readUInt32LittleEndian() else { return [] }

        var comments: [(String, String)] = []
        // A corrupt count must not drive an unbounded loop.
        for _ in 0..<min(count, 8192) {
            guard let length = reader.readUInt32LittleEndian(),
                  let entry = reader.readString(Int(length)) else { break }
            guard let separator = entry.firstIndex(of: "=") else { continue }
            let key = String(entry[entry.startIndex..<separator]).uppercased()
            let value = String(entry[entry.index(after: separator)...])
            comments.append((key, value))
        }
        return comments
    }

    static func applyVorbisComment(_ payload: Data, to tags: inout AudioTags) {
        var replayGain = tags.replayGain ?? ReplayGain()
        var sawReplayGain = false

        for (key, value) in parseComments(payload) {
            guard !value.isEmpty else { continue }

            switch key {
            case "TITLE":        tags.title = append(tags.title, value)
            case "ARTIST":       tags.artist = append(tags.artist, value)
            case "ALBUMARTIST", "ALBUM ARTIST":
                tags.albumArtist = append(tags.albumArtist, value)
            case "ALBUM":        tags.album = append(tags.album, value)
            case "COMPOSER":     tags.composer = append(tags.composer, value)
            case "GENRE":        tags.genre = append(tags.genre, value)
            case "COMMENT", "DESCRIPTION":
                tags.comment = append(tags.comment, value)
            case "LYRICS", "UNSYNCEDLYRICS":
                tags.lyrics = tags.lyrics ?? value

            case "DATE", "YEAR":
                tags.year = tags.year ?? Int(value.prefix(4))

            case "TRACKNUMBER":
                let pair = AudioTags.splitPair(value)
                tags.trackNumber = tags.trackNumber ?? pair.number
                tags.trackTotal = tags.trackTotal ?? pair.total
            case "TRACKTOTAL", "TOTALTRACKS":
                tags.trackTotal = tags.trackTotal ?? Int(value)

            case "DISCNUMBER":
                let pair = AudioTags.splitPair(value)
                tags.discNumber = tags.discNumber ?? pair.number
                tags.discTotal = tags.discTotal ?? pair.total
            case "DISCTOTAL", "TOTALDISCS":
                tags.discTotal = tags.discTotal ?? Int(value)

            case "COMPILATION":
                tags.isCompilation = (value == "1" || value.lowercased() == "true")

            case "REPLAYGAIN_TRACK_GAIN":
                replayGain.trackGain = ReplayGain.parseGain(value); sawReplayGain = true
            case "REPLAYGAIN_TRACK_PEAK":
                replayGain.trackPeak = Float(value); sawReplayGain = true
            case "REPLAYGAIN_ALBUM_GAIN":
                replayGain.albumGain = ReplayGain.parseGain(value); sawReplayGain = true
            case "REPLAYGAIN_ALBUM_PEAK":
                replayGain.albumPeak = Float(value); sawReplayGain = true

            default:
                tags.additional[key] = append(tags.additional[key], value)
            }
        }

        if sawReplayGain { tags.replayGain = replayGain }
    }

    /// Joins repeated fields rather than letting the last one win.
    ///
    /// Vorbis comments are explicitly multi-valued: a track credited to two
    /// artists stores two `ARTIST` entries, and dropping one loses information.
    private static func append(_ existing: String?, _ value: String) -> String {
        guard let existing, !existing.isEmpty else { return value }
        return existing + " / " + value
    }

    // MARK: - PICTURE

    /// Layout, all lengths big-endian: `type(4) | mimeLength(4) | mime |
    /// descriptionLength(4) | description | width(4) | height(4) | depth(4) |
    /// colours(4) | dataLength(4) | data`
    static func parsePicture(_ payload: Data) -> AttachedPicture? {
        var reader = ByteReader(payload)
        guard let rawKind = reader.readUInt32BigEndian(),
              let mimeLength = reader.readUInt32BigEndian(),
              let mimeType = reader.readString(Int(mimeLength)),
              let descriptionLength = reader.readUInt32BigEndian(),
              let description = reader.readString(Int(descriptionLength)),
              let width = reader.readUInt32BigEndian(),
              let height = reader.readUInt32BigEndian(),
              let depth = reader.readUInt32BigEndian(),
              let colors = reader.readUInt32BigEndian(),
              let dataLength = reader.readUInt32BigEndian(),
              let imageData = reader.read(Int(dataLength)) else { return nil }

        return AttachedPicture(kind: AttachedPicture.Kind(rawValue: rawKind) ?? .other,
                       mimeType: mimeType.isEmpty ? nil : mimeType,
                       description: description,
                       data: imageData,
                       width: Int(width),
                       height: Int(height),
                       colorDepth: Int(depth),
                       colorCount: Int(colors))
    }
}
