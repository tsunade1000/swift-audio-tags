import Foundation

/// A format-independent set of audio metadata tags.
///
/// The same value is produced when reading a FLAC file's Vorbis comments and
/// an MP3's ID3v2 frames, and can be written back to either. Fields left `nil`
/// are absent from the file; writing a `nil` field removes it, while writing an
/// empty string writes an empty value.
///
/// Container-specific fields that have no cross-format equivalent survive a
/// read/write cycle through ``additional``.
public struct AudioTags: Sendable, Equatable {

    public var title: String?
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var composer: String?
    public var genre: String?
    public var comment: String?
    /// Unsynchronised lyrics, as stored in `USLT` or the `LYRICS` comment.
    public var lyrics: String?

    public var year: Int?
    public var trackNumber: Int?
    public var trackTotal: Int?
    public var discNumber: Int?
    public var discTotal: Int?

    public var isCompilation: Bool
    public var replayGain: ReplayGain?

    /// Embedded artwork, in file order.
    public var pictures: [AttachedPicture]

    /// Fields with no cross-format equivalent, preserved verbatim.
    ///
    /// Keys are uppercased Vorbis comment names for FLAC (`ENCODER`) and
    /// four-character frame identifiers for ID3 (`TENC`).
    public var additional: [String: String]

    public init(title: String? = nil,
                artist: String? = nil,
                albumArtist: String? = nil,
                album: String? = nil,
                composer: String? = nil,
                genre: String? = nil,
                comment: String? = nil,
                lyrics: String? = nil,
                year: Int? = nil,
                trackNumber: Int? = nil,
                trackTotal: Int? = nil,
                discNumber: Int? = nil,
                discTotal: Int? = nil,
                isCompilation: Bool = false,
                replayGain: ReplayGain? = nil,
                pictures: [AttachedPicture] = [],
                additional: [String: String] = [:]) {
        self.title = title
        self.artist = artist
        self.albumArtist = albumArtist
        self.album = album
        self.composer = composer
        self.genre = genre
        self.comment = comment
        self.lyrics = lyrics
        self.year = year
        self.trackNumber = trackNumber
        self.trackTotal = trackTotal
        self.discNumber = discNumber
        self.discTotal = discTotal
        self.isCompilation = isCompilation
        self.replayGain = replayGain
        self.pictures = pictures
        self.additional = additional
    }

    /// An empty set of tags.
    public static let empty = AudioTags()

    /// `true` when no field carries a value.
    public var isEmpty: Bool { self == .empty }

    /// The front cover, or the first picture when none is marked as such.
    public var frontCover: AttachedPicture? {
        pictures.first { $0.kind == .frontCover } ?? pictures.first
    }

    /// Parses `"4/12"`-style values into a number and a total.
    ///
    /// Vorbis comments and ID3 both allow either a bare number or a pair; this
    /// keeps the two readers from duplicating the logic.
    static func splitPair(_ value: String) -> (number: Int?, total: Int?) {
        let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
        let number = parts.first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let total = parts.count > 1 ? Int(parts[1].trimmingCharacters(in: .whitespaces)) : nil
        return (number, total)
    }

    /// Renders a number and optional total back into `"4/12"` form.
    static func joinPair(_ number: Int?, _ total: Int?) -> String? {
        guard let number, number > 0 else { return nil }
        guard let total, total > 0 else { return String(number) }
        return "\(number)/\(total)"
    }
}
