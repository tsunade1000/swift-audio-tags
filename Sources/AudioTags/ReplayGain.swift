import Foundation

/// ReplayGain loudness normalisation values.
///
/// Gains are in decibels relative to the reference level; peaks are linear
/// sample values where `1.0` is full scale. Both FLAC and ID3 store them as
/// text, FLAC in dedicated comments and ID3 in `TXXX` frames.
public struct ReplayGain: Sendable, Equatable {

    public var trackGain: Float?
    public var trackPeak: Float?
    public var albumGain: Float?
    public var albumPeak: Float?

    public init(trackGain: Float? = nil,
                trackPeak: Float? = nil,
                albumGain: Float? = nil,
                albumPeak: Float? = nil) {
        self.trackGain = trackGain
        self.trackPeak = trackPeak
        self.albumGain = albumGain
        self.albumPeak = albumPeak
    }

    public var isEmpty: Bool {
        trackGain == nil && trackPeak == nil && albumGain == nil && albumPeak == nil
    }

    /// Parses a gain written as `"-6.42 dB"`.
    static func parseGain(_ raw: String) -> Float? {
        let cleaned = raw.replacingOccurrences(of: "dB", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespaces)
        return Float(cleaned)
    }

    static func formatGain(_ value: Float) -> String {
        String(format: "%+.2f dB", value)
    }

    static func formatPeak(_ value: Float) -> String {
        String(format: "%.6f", value)
    }
}
