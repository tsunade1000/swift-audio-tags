import Foundation

/// Reads an ID3v2 tag from the head of a file.
///
/// Versions 2.3 and 2.4 are both understood, including tag-level
/// unsynchronisation, which is undone before the frames are walked.
public enum ID3v2TagReader {

    /// Frame identifiers this reader maps onto ``AudioTags`` fields.
    ///
    /// Anything else is preserved: text frames land in
    /// ``AudioTags/additional``, binary frames are carried over by the writer.
    public static let managedFrames: Set<String> = [
        "TIT2", "TPE1", "TPE2", "TALB", "TCOM", "TCON", "TRCK", "TPOS",
        "TDRC", "TYER", "TDAT", "TIME", "COMM", "USLT", "APIC", "TCMP", "TXXX"
    ]

    public static func read(contentsOf url: URL) throws -> AudioTags {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw TagError.unreadableFile(url)
        }
        return read(data)
    }

    /// Reads a tag from an in-memory buffer.
    public static func read(_ data: Data) -> AudioTags {
        let header = ID3v2Header.parse(data)
        guard !header.isAbsent else { return .empty }
        return decode(frames: frames(in: data, header: header), majorVersion: header.majorVersion)
    }

    /// Extracts the frame list, undoing unsynchronisation and skipping any
    /// extended header.
    public static func frames(in data: Data, header: ID3v2Header) -> [ID3v2Frame] {
        guard !header.isAbsent, header.tagSize > 0 else { return [] }

        let start = data.startIndex + ID3v2Header.length
        let end = min(data.endIndex, start + header.tagSize)
        guard start < end else { return [] }

        var frameArea = Data(data[start..<end])
        if header.usesUnsynchronisation {
            frameArea = Unsynchronisation.decode(frameArea)
        }
        if header.hasExtendedHeader, frameArea.count > 4 {
            let declared = header.majorVersion >= 4
                ? Int(Synchsafe.decode([UInt8](frameArea.prefix(4))))
                : Int(Synchsafe.decodePlain([UInt8](frameArea.prefix(4))))
            let skip = max(4, min(declared, frameArea.count))
            frameArea = Data(frameArea.dropFirst(skip))
        }
        return ID3v2FrameParser.parse(frameArea, majorVersion: header.majorVersion)
    }

    // MARK: - Mapping

    static func decode(frames: [ID3v2Frame], majorVersion: UInt8) -> AudioTags {
        var tags = AudioTags()
        var replayGain = ReplayGain()
        var sawReplayGain = false
        var legacyYear: Int?

        for frame in frames {
            switch frame.identifier {
            case "TIT2": tags.title = text(frame)
            case "TPE1": tags.artist = text(frame)
            case "TPE2": tags.albumArtist = text(frame)
            case "TALB": tags.album = text(frame)
            case "TCOM": tags.composer = text(frame)
            case "TCON": tags.genre = normalizeGenre(text(frame))

            case "TRCK":
                let pair = AudioTags.splitPair(text(frame) ?? "")
                tags.trackNumber = pair.number
                tags.trackTotal = pair.total
            case "TPOS":
                let pair = AudioTags.splitPair(text(frame) ?? "")
                tags.discNumber = pair.number
                tags.discTotal = pair.total

            case "TDRC":
                tags.year = text(frame).flatMap { Int($0.prefix(4)) }
            case "TYER":
                legacyYear = text(frame).flatMap { Int($0.prefix(4)) }

            case "TCMP":
                tags.isCompilation = (text(frame) == "1")

            case "COMM":
                if let decoded = ID3v2FrameParser.decodeLocalisedText(frame.payload),
                   !decoded.text.isEmpty,
                   // iTunes stores its own bookkeeping in a described COMM frame.
                   !decoded.description.hasPrefix("iTun") {
                    tags.comment = decoded.text
                }
            case "USLT":
                if let decoded = ID3v2FrameParser.decodeLocalisedText(frame.payload),
                   !decoded.text.isEmpty {
                    tags.lyrics = decoded.text
                }

            case "APIC":
                if let picture = ID3v2FrameParser.decodePicture(frame.payload) {
                    tags.pictures.append(picture)
                }

            case "TXXX":
                guard let entry = ID3v2FrameParser.decodeUserText(frame.payload) else { continue }
                switch entry.description.uppercased() {
                case "REPLAYGAIN_TRACK_GAIN":
                    replayGain.trackGain = ReplayGain.parseGain(entry.value); sawReplayGain = true
                case "REPLAYGAIN_TRACK_PEAK":
                    replayGain.trackPeak = Float(entry.value); sawReplayGain = true
                case "REPLAYGAIN_ALBUM_GAIN":
                    replayGain.albumGain = ReplayGain.parseGain(entry.value); sawReplayGain = true
                case "REPLAYGAIN_ALBUM_PEAK":
                    replayGain.albumPeak = Float(entry.value); sawReplayGain = true
                default:
                    tags.additional[entry.description] = entry.value
                }

            default:
                // Other text frames stay reachable rather than being dropped.
                if frame.identifier.hasPrefix("T"), let value = text(frame), !value.isEmpty {
                    tags.additional[frame.identifier] = value
                }
            }
        }

        if tags.year == nil { tags.year = legacyYear }
        if sawReplayGain { tags.replayGain = replayGain }
        return tags
    }

    private static func text(_ frame: ID3v2Frame) -> String? {
        guard let value = ID3v2FrameParser.decodeText(frame.payload), !value.isEmpty else { return nil }
        return value
    }

    /// Expands the ID3v1 numeric genre references that still appear in the wild.
    ///
    /// A `TCON` frame may read `"(17)"`, `"(17)Rock"`, or plain `"Rock"`.
    static func normalizeGenre(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        guard value.hasPrefix("("), let close = value.firstIndex(of: ")") else { return value }

        let numeric = String(value[value.index(after: value.startIndex)..<close])
        let remainder = String(value[value.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        if !remainder.isEmpty { return remainder }
        if let index = Int(numeric), index >= 0, index < id3v1Genres.count { return id3v1Genres[index] }
        value = numeric
        return value.isEmpty ? nil : value
    }

    /// The ID3v1 genre table, as extended by Winamp.
    static let id3v1Genres: [String] = [
        "Blues", "Classic Rock", "Country", "Dance", "Disco", "Funk", "Grunge", "Hip-Hop",
        "Jazz", "Metal", "New Age", "Oldies", "Other", "Pop", "R&B", "Rap", "Reggae", "Rock",
        "Techno", "Industrial", "Alternative", "Ska", "Death Metal", "Pranks", "Soundtrack",
        "Euro-Techno", "Ambient", "Trip-Hop", "Vocal", "Jazz+Funk", "Fusion", "Trance",
        "Classical", "Instrumental", "Acid", "House", "Game", "Sound Clip", "Gospel", "Noise",
        "Alternative Rock", "Bass", "Soul", "Punk", "Space", "Meditative", "Instrumental Pop",
        "Instrumental Rock", "Ethnic", "Gothic", "Darkwave", "Techno-Industrial", "Electronic",
        "Pop-Folk", "Eurodance", "Dream", "Southern Rock", "Comedy", "Cult", "Gangsta",
        "Top 40", "Christian Rap", "Pop/Funk", "Jungle", "Native American", "Cabaret",
        "New Wave", "Psychedelic", "Rave", "Showtunes", "Trailer", "Lo-Fi", "Tribal",
        "Acid Punk", "Acid Jazz", "Polka", "Retro", "Musical", "Rock & Roll", "Hard Rock"
    ]
}
