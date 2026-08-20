import Foundation

/// Technical properties of an audio stream, read from the container header.
public struct StreamInfo: Sendable, Equatable {

    public var sampleRate: Int
    public var channelCount: Int
    public var bitsPerSample: Int
    /// Total number of samples per channel; `0` when the container omits it.
    public var totalSamples: UInt64
    /// Average bit rate in bits per second, derived from the audio payload size.
    public var bitRate: Int?

    public init(sampleRate: Int,
                channelCount: Int,
                bitsPerSample: Int = 0,
                totalSamples: UInt64 = 0,
                bitRate: Int? = nil) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.bitsPerSample = bitsPerSample
        self.totalSamples = totalSamples
        self.bitRate = bitRate
    }

    /// Duration in seconds, or `nil` when the sample count is unknown.
    public var duration: TimeInterval? {
        guard sampleRate > 0, totalSamples > 0 else { return nil }
        return TimeInterval(totalSamples) / TimeInterval(sampleRate)
    }

    /// `true` for the sample formats that carry no quantisation loss.
    public var isLossless: Bool { bitsPerSample > 0 }
}
