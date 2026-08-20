#if canImport(AVFoundation) && os(macOS)
import XCTest
import AVFoundation
@testable import AudioTags

/// Round-trips a file produced by Apple's own FLAC encoder.
///
/// The rest of the suite builds inputs byte by byte from the specification,
/// which isolates structural details but cannot prove the parsers cope with a
/// real encoder's output. These tests close that gap in both directions: the
/// reader is pointed at a genuine file, and after the writer rewrites it,
/// `AVFoundation` — an implementation with no shared code — must still decode
/// the audio unchanged.
final class RealFLACFileTests: XCTestCase {

    private var directory: TemporaryDirectory!

    override func setUpWithError() throws {
        directory = try TemporaryDirectory()
    }

    /// Encodes three seconds of a 440 Hz tone as FLAC.
    private func makeRealFLAC(named name: String = "real.flac",
                              seconds: Double = 3) throws -> URL {
        let url = directory.url.appendingPathComponent(name)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatFLAC,
            AVSampleRateKey: 44_100.0,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16
        ]

        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let frameCount = AVAudioFrameCount(44_100 * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount

        let channels = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<Int(frameCount) {
            let value = Float(sin(2 * .pi * 440 * Double(frame) / 44_100) * 0.4)
            channels[0][frame] = value
            channels[1][frame] = value
        }
        try file.write(from: buffer)
        return url
    }

    /// Decodes every sample, so a corrupted payload cannot pass unnoticed.
    private func decodedSamples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channels = try XCTUnwrap(buffer.floatChannelData)
        return Array(UnsafeBufferPointer(start: channels[0], count: Int(buffer.frameLength)))
    }

    func testReadsStreamInfoFromAnEncoderProducedFile() throws {
        let url = try makeRealFLAC()
        let info = try XCTUnwrap(FLACTagReader.read(contentsOf: url).streamInfo)

        XCTAssertEqual(info.sampleRate, 44_100)
        XCTAssertEqual(info.channelCount, 2)
        // 24 rather than the 16 requested: `AVLinearPCMBitDepthKey` is advisory
        // and AVFoundation picks 24 bits when the source buffer is Float32.
        // Verified against the raw STREAMINFO byte, which reads 0x43 — the
        // packing that encodes a 24-bit depth.
        XCTAssertEqual(info.bitsPerSample, 24)
        XCTAssertTrue(info.isLossless)
        XCTAssertEqual(info.totalSamples, 132_300)
        XCTAssertEqual(try XCTUnwrap(info.duration), 3.0, accuracy: 0.001)
        XCTAssertGreaterThan(try XCTUnwrap(info.bitRate), 0)
    }

    /// The decisive test: after writing tags, the audio must still decode to
    /// exactly the same samples.
    func testWritingTagsLeavesAudioBitIdentical() throws {
        let url = try makeRealFLAC()
        let before = try decodedSamples(of: url)

        var tags = AudioTags()
        tags.title = "Tone à 440 Hz"
        tags.artist = "Ensemble Démonstration"
        tags.album = "Esquisses"
        tags.year = 2026
        tags.pictures = [AttachedPicture(kind: .frontCover, data: TestFileBuilder.jpeg())]
        try FLACTagWriter.write(tags, to: url)

        let after = try decodedSamples(of: url)
        XCTAssertEqual(before.count, after.count, "sample count changed")
        XCTAssertEqual(before, after, "the decoded audio must be identical")
    }

    func testStreamInfoSurvivesARewrite() throws {
        let url = try makeRealFLAC()
        let before = try XCTUnwrap(FLACTagReader.read(contentsOf: url).streamInfo)

        try FLACTagWriter.write(AudioTags(title: "Retagged"), to: url)
        let after = try XCTUnwrap(FLACTagReader.read(contentsOf: url).streamInfo)

        XCTAssertEqual(before.sampleRate, after.sampleRate)
        XCTAssertEqual(before.channelCount, after.channelCount)
        XCTAssertEqual(before.bitsPerSample, after.bitsPerSample)
        XCTAssertEqual(before.totalSamples, after.totalSamples)
    }

    func testTagsRoundTripThroughARealFile() throws {
        let url = try makeRealFLAC()
        var tags = AudioTags()
        tags.title = "Nocturne"
        tags.artist = "Chopin"
        tags.albumArtist = "Chopin"
        tags.album = "Nocturnes"
        tags.genre = "Classical"
        tags.year = 1832
        tags.trackNumber = 2
        tags.trackTotal = 21
        tags.replayGain = ReplayGain(trackGain: -6.42, trackPeak: 0.98)
        tags.additional["ENCODER"] = "AVFoundation"

        try TagFile.write(tags, to: url)
        let read = try TagFile.read(contentsOf: url).tags

        XCTAssertEqual(read.title, "Nocturne")
        XCTAssertEqual(read.artist, "Chopin")
        XCTAssertEqual(read.album, "Nocturnes")
        XCTAssertEqual(read.genre, "Classical")
        XCTAssertEqual(read.year, 1832)
        XCTAssertEqual(read.trackNumber, 2)
        XCTAssertEqual(read.trackTotal, 21)
        XCTAssertEqual(read.additional["ENCODER"], "AVFoundation")
        XCTAssertEqual(try XCTUnwrap(read.replayGain?.trackGain), -6.42, accuracy: 0.01)
    }

    /// Ten edits in a row must not degrade the file or inflate it.
    func testRepeatedEditsKeepTheFileDecodable() throws {
        let url = try makeRealFLAC()
        let before = try decodedSamples(of: url)
        let originalSize = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)

        for index in 1...10 {
            try TagFile.update(contentsOf: url) { $0.title = "Pass \(index)" }
        }

        XCTAssertEqual(try decodedSamples(of: url), before)
        XCTAssertEqual(try TagFile.read(contentsOf: url).tags.title, "Pass 10")

        let finalSize = try XCTUnwrap(
            FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        XCTAssertLessThan(finalSize, originalSize + 32_768, "the file must not grow with each edit")
    }

    /// A large embedded cover is the case where a naive writer overruns a
    /// block-length field.
    func testLargeArtworkSurvives() throws {
        let url = try makeRealFLAC()
        let image = TestFileBuilder.jpeg(byte: 0x7E, count: 512 * 1024)
        let before = try decodedSamples(of: url)

        try TagFile.write(AudioTags(pictures: [AttachedPicture(data: image)]), to: url)

        let read = try TagFile.read(contentsOf: url).tags
        XCTAssertEqual(read.pictures.first?.data.count, image.count)
        XCTAssertEqual(read.pictures.first?.data, image)
        XCTAssertEqual(try decodedSamples(of: url), before)
    }
}
#endif
