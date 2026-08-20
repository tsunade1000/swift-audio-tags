import Foundation

/// Writes an ID3v2.4 tag at the head of a file.
///
/// The audio frames after the tag are copied byte for byte. Frames this package
/// does not map onto ``AudioTags`` — play counters, chapters, private frames —
/// are read from the existing tag and written back unchanged, so editing a
/// title never silently discards another application's data.
///
/// Tags are always emitted as version 2.4 without unsynchronisation, even when
/// the input was 2.3 or unsynchronised: the frames are decoded on the way in
/// and re-encoded cleanly.
public enum ID3v2TagWriter {

    /// Padding written after the frames, so a later edit can reuse the space.
    public static let paddingSize = 1024

    public static func write(_ tags: AudioTags, to url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw TagError.unreadableFile(url)
        }

        let header = ID3v2Header.parse(data)
        guard header.totalSize <= data.count else {
            throw TagError.truncated("ID3 tag declares \(header.totalSize) bytes")
        }

        let preserved = ID3v2TagReader.frames(in: data, header: header)
            .filter { frame in
                !ID3v2TagReader.managedFrames.contains(frame.identifier)
                    && tags.additional[frame.identifier] == nil
            }

        var body = Data()
        for frame in preserved { body.append(frame.encoded()) }
        for frame in encodeFrames(tags) { body.append(frame.encoded()) }
        body.append(Data(repeating: 0, count: paddingSize))

        var output = ID3v2Header.encode(tagSize: body.count)
        output.append(body)
        output.append(data[(data.startIndex + header.totalSize)...])

        try FLACTagWriter.atomicallyReplace(url: url, with: output)
    }

    /// Builds the frames that correspond to ``AudioTags`` fields.
    public static func encodeFrames(_ tags: AudioTags) -> [ID3v2Frame] {
        var frames: [ID3v2Frame] = []

        func text(_ identifier: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            let (encoding, encoded) = ID3TextEncoding.encode(value)
            var writer = ByteWriter()
            writer.append(encoding.rawValue)
            writer.append(encoded)
            frames.append(ID3v2Frame(identifier: identifier, payload: writer.data))
        }

        text("TIT2", tags.title)
        text("TPE1", tags.artist)
        text("TPE2", tags.albumArtist)
        text("TALB", tags.album)
        text("TCOM", tags.composer)
        text("TCON", tags.genre)
        if let year = tags.year, year > 0 { text("TDRC", String(year)) }
        text("TRCK", AudioTags.joinPair(tags.trackNumber, tags.trackTotal))
        text("TPOS", AudioTags.joinPair(tags.discNumber, tags.discTotal))
        if tags.isCompilation { text("TCMP", "1") }

        if let comment = tags.comment, !comment.isEmpty {
            frames.append(ID3v2Frame(identifier: "COMM",
                                     payload: encodeLocalisedText(comment)))
        }
        if let lyrics = tags.lyrics, !lyrics.isEmpty {
            frames.append(ID3v2Frame(identifier: "USLT",
                                     payload: encodeLocalisedText(lyrics)))
        }

        if let gain = tags.replayGain, !gain.isEmpty {
            if let value = gain.trackGain {
                frames.append(userText("REPLAYGAIN_TRACK_GAIN", ReplayGain.formatGain(value)))
            }
            if let value = gain.trackPeak {
                frames.append(userText("REPLAYGAIN_TRACK_PEAK", ReplayGain.formatPeak(value)))
            }
            if let value = gain.albumGain {
                frames.append(userText("REPLAYGAIN_ALBUM_GAIN", ReplayGain.formatGain(value)))
            }
            if let value = gain.albumPeak {
                frames.append(userText("REPLAYGAIN_ALBUM_PEAK", ReplayGain.formatPeak(value)))
            }
        }

        for picture in tags.pictures {
            frames.append(ID3v2Frame(identifier: "APIC", payload: encodeAttachedPicture(picture)))
        }

        // Sorted for reproducible output.
        for key in tags.additional.keys.sorted() {
            guard let value = tags.additional[key], !value.isEmpty else { continue }
            if key.count == 4, key.hasPrefix("T"), key != "TXXX" {
                text(key, value)
            } else {
                frames.append(userText(key, value))
            }
        }

        return frames
    }

    // MARK: - Frame bodies

    static func encodeLocalisedText(_ value: String, language: String = "und") -> Data {
        let (encoding, encoded) = ID3TextEncoding.encode(value)
        var writer = ByteWriter()
        writer.append(encoding.rawValue)
        writer.append(ascii: String(language.prefix(3)))
        writer.append(zeros: encoding.terminatorLength)   // empty descriptor
        writer.append(encoded)
        return writer.data
    }

    static func userText(_ description: String, _ value: String) -> ID3v2Frame {
        // Both halves share one encoding byte, so pick one that fits both.
        let combined = ID3TextEncoding.encode(description + value).encoding
        var writer = ByteWriter()
        writer.append(combined.rawValue)
        writer.append(encode(description, using: combined))
        writer.append(zeros: combined.terminatorLength)
        writer.append(encode(value, using: combined))
        return ID3v2Frame(identifier: "TXXX", payload: writer.data)
    }

    static func encodeAttachedPicture(_ picture: AttachedPicture) -> Data {
        let (encoding, description) = ID3TextEncoding.encode(picture.description)
        var writer = ByteWriter()
        writer.append(encoding.rawValue)
        // The MIME type is Latin-1 and null-terminated regardless of encoding.
        writer.append(ascii: picture.mimeType)
        writer.append(0x00)
        writer.append(UInt8(min(picture.kind.rawValue, 20)))
        writer.append(description)
        writer.append(zeros: encoding.terminatorLength)
        writer.append(picture.data)
        return writer.data
    }

    private static func encode(_ value: String, using encoding: ID3TextEncoding) -> Data {
        switch encoding {
        case .latin1:         return value.data(using: .isoLatin1) ?? Data()
        case .utf8:           return Data(value.utf8)
        case .utf16BigEndian: return value.data(using: .utf16BigEndian) ?? Data()
        case .utf16WithBOM:   return value.data(using: .utf16) ?? Data()
        }
    }
}
