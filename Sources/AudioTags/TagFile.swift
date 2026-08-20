import Foundation

/// Format-agnostic entry point: detects the container and dispatches.
///
/// ```swift
/// let (tags, info) = try TagFile.read(contentsOf: url)
/// print(tags.title ?? "untitled", info?.duration ?? 0)
///
/// var edited = tags
/// edited.genre = "Ambient"
/// try TagFile.write(edited, to: url)
/// ```
public enum TagFile {

    /// A container this package can read or write.
    public enum Format: String, Sendable, CaseIterable {
        /// Native FLAC, with Vorbis comments and `PICTURE` blocks.
        case flac
        /// A file carrying an ID3v2 tag, in practice MP3 or AIFF.
        case id3v2
    }

    /// Identifies a file from its leading bytes, falling back to its extension.
    ///
    /// Sniffing comes first because an MP3 that has never been tagged has no
    /// signature to match, while a mislabelled FLAC still starts with `fLaC`.
    public static func format(of url: URL) throws -> Format? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw TagError.unreadableFile(url)
        }
        defer { try? handle.close() }

        let magic = (try? handle.read(upToCount: 4)) ?? Data()
        if magic.count >= 4, magic == FLACContainer.magic { return .flac }
        if magic.count >= 3, magic.prefix(3) == ID3v2Header.identifier { return .id3v2 }

        switch url.pathExtension.lowercased() {
        case "flac":               return .flac
        case "mp3", "aif", "aiff": return .id3v2
        default:                   return nil
        }
    }

    /// Reads the tags of a file, plus its stream properties when the container
    /// declares them.
    ///
    /// - Throws: ``TagError/unsupportedFormat(_:)`` when the container is not
    ///   FLAC and carries no ID3v2 tag.
    public static func read(contentsOf url: URL) throws -> (tags: AudioTags, streamInfo: StreamInfo?) {
        switch try format(of: url) {
        case .flac:
            return try FLACTagReader.read(contentsOf: url)
        case .id3v2:
            return (try ID3v2TagReader.read(contentsOf: url), nil)
        case nil:
            throw TagError.unsupportedFormat(url.pathExtension.isEmpty
                                             ? "unrecognised container"
                                             : url.pathExtension)
        }
    }

    /// Replaces the tags of a file in place, atomically.
    ///
    /// Audio data is never re-encoded, and container structures this package
    /// does not interpret are preserved.
    public static func write(_ tags: AudioTags, to url: URL) throws {
        switch try format(of: url) {
        case .flac:
            try FLACTagWriter.write(tags, to: url)
        case .id3v2:
            try ID3v2TagWriter.write(tags, to: url)
        case nil:
            throw TagError.unsupportedFormat(url.pathExtension.isEmpty
                                             ? "unrecognised container"
                                             : url.pathExtension)
        }
    }

    /// Applies a change to a file's existing tags.
    ///
    /// Reads, hands the tags to `edit`, and writes the result back — the shape
    /// most edits take, without the caller repeating the round trip.
    public static func update(contentsOf url: URL,
                              _ edit: (inout AudioTags) throws -> Void) throws {
        var tags = try read(contentsOf: url).tags
        try edit(&tags)
        try write(tags, to: url)
    }
}
