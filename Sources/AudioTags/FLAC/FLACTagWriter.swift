import Foundation

/// Writes metadata into a FLAC file.
///
/// The audio frames are never touched: the file is rebuilt as signature +
/// metadata blocks + the original payload, byte for byte. Blocks this package
/// does not interpret (`SEEKTABLE`, `CUESHEET`, `APPLICATION`, and any future
/// type) are carried over unchanged, and `STREAMINFO` — which holds the MD5 of
/// the decoded audio — is preserved exactly.
public enum FLACTagWriter {

    /// Bytes of padding appended after the tags.
    ///
    /// Gives a later edit room to grow without rewriting the whole file.
    public static let paddingSize = 4096

    /// Replaces the tags of a FLAC file.
    ///
    /// - Parameters:
    ///   - tags: the complete replacement set. Comments and pictures currently
    ///     in the file are discarded; anything in ``AudioTags/additional`` is
    ///     written back.
    ///   - url: the file to rewrite, in place and atomically.
    public static func write(_ tags: AudioTags, to url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw TagError.unreadableFile(url)
        }

        let layout = try FLACContainer.parse(data)
        let audio = Data(data[layout.audioOffset...])

        var blocks: [FLACMetadataBlock] = []
        for block in layout.blocks {
            switch block.kind {
            case .vorbisComment, .picture, .padding:
                continue          // regenerated below
            default:
                blocks.append(block)
            }
        }

        blocks.append(FLACMetadataBlock(rawKind: FLACMetadataBlock.Kind.vorbisComment.rawValue,
                                        payload: encodeVorbisComment(tags)))
        for picture in tags.pictures {
            blocks.append(FLACMetadataBlock(rawKind: FLACMetadataBlock.Kind.picture.rawValue,
                                            payload: encodePicture(picture)))
        }
        blocks.append(FLACMetadataBlock(rawKind: FLACMetadataBlock.Kind.padding.rawValue,
                                        payload: Data(repeating: 0, count: paddingSize)))

        let output = FLACContainer.assemble(blocks: blocks, audio: audio)
        try atomicallyReplace(url: url, with: output)
    }

    // MARK: - Encoding

    static let vendorString = "swift-audio-tags"

    static func encodeVorbisComment(_ tags: AudioTags) -> Data {
        var entries: [String] = []

        func add(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            entries.append("\(key)=\(value)")
        }

        add("TITLE", tags.title)
        add("ARTIST", tags.artist)
        add("ALBUMARTIST", tags.albumArtist)
        add("ALBUM", tags.album)
        add("COMPOSER", tags.composer)
        add("GENRE", tags.genre)
        add("COMMENT", tags.comment)
        add("LYRICS", tags.lyrics)
        if let year = tags.year, year > 0 { add("DATE", String(year)) }

        if let number = tags.trackNumber, number > 0 { add("TRACKNUMBER", String(number)) }
        if let total = tags.trackTotal, total > 0 { add("TRACKTOTAL", String(total)) }
        if let number = tags.discNumber, number > 0 { add("DISCNUMBER", String(number)) }
        if let total = tags.discTotal, total > 0 { add("DISCTOTAL", String(total)) }
        if tags.isCompilation { add("COMPILATION", "1") }

        if let gain = tags.replayGain, !gain.isEmpty {
            if let value = gain.trackGain { add("REPLAYGAIN_TRACK_GAIN", ReplayGain.formatGain(value)) }
            if let value = gain.trackPeak { add("REPLAYGAIN_TRACK_PEAK", ReplayGain.formatPeak(value)) }
            if let value = gain.albumGain { add("REPLAYGAIN_ALBUM_GAIN", ReplayGain.formatGain(value)) }
            if let value = gain.albumPeak { add("REPLAYGAIN_ALBUM_PEAK", ReplayGain.formatPeak(value)) }
        }

        // Sorted so that writing the same tags twice yields identical bytes.
        for key in tags.additional.keys.sorted() {
            add(key, tags.additional[key])
        }

        var writer = ByteWriter()
        let vendor = Data(vendorString.utf8)
        writer.append(uint32LittleEndian: UInt32(vendor.count))
        writer.append(vendor)
        writer.append(uint32LittleEndian: UInt32(entries.count))
        for entry in entries {
            let encoded = Data(entry.utf8)
            writer.append(uint32LittleEndian: UInt32(encoded.count))
            writer.append(encoded)
        }
        return writer.data
    }

    static func encodePicture(_ picture: AttachedPicture) -> Data {
        var writer = ByteWriter()
        writer.append(uint32BigEndian: picture.kind.rawValue)

        let mime = Data(picture.mimeType.utf8)
        writer.append(uint32BigEndian: UInt32(mime.count))
        writer.append(mime)

        let description = Data(picture.description.utf8)
        writer.append(uint32BigEndian: UInt32(description.count))
        writer.append(description)

        writer.append(uint32BigEndian: UInt32(max(0, picture.width)))
        writer.append(uint32BigEndian: UInt32(max(0, picture.height)))
        writer.append(uint32BigEndian: UInt32(max(0, picture.colorDepth)))
        writer.append(uint32BigEndian: UInt32(max(0, picture.colorCount)))

        writer.append(uint32BigEndian: UInt32(picture.data.count))
        writer.append(picture.data)
        return writer.data
    }

    /// Writes through a temporary file so an interrupted write leaves the
    /// original intact — these are irreplaceable personal media files.
    static func atomicallyReplace(url: URL, with data: Data) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".audiotags-\(UUID().uuidString).tmp")
        do {
            try data.write(to: temporary, options: .atomic)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw TagError.writeFailed(url, String(describing: error))
        }
    }
}
