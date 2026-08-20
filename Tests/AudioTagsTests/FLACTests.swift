import XCTest
@testable import AudioTags

final class FLACReadTests: XCTestCase {

    private var directory: TemporaryDirectory!

    override func setUpWithError() throws {
        directory = try TemporaryDirectory()
    }

    // MARK: STREAMINFO

    func testReadsStreamInfo() throws {
        let url = try directory.write(TestFileBuilder.flacFile(comments: []), named: "a.flac")
        let info = try XCTUnwrap(FLACTagReader.read(contentsOf: url).streamInfo)

        XCTAssertEqual(info.sampleRate, 44_100)
        XCTAssertEqual(info.channelCount, 2)
        XCTAssertEqual(info.bitsPerSample, 16)
        XCTAssertEqual(info.totalSamples, 441_000)
        XCTAssertEqual(try XCTUnwrap(info.duration), 10.0, accuracy: 0.001)
    }

    /// The bit packing straddles byte boundaries; a high-resolution file
    /// exercises every field at once.
    func testReadsHighResolutionStreamInfo() throws {
        let data = TestFileBuilder.flacFile(comments: [], sampleRate: 192_000, channels: 6,
                                            bitsPerSample: 24, totalSamples: 576_000)
        let url = try directory.write(data, named: "hires.flac")
        let info = try XCTUnwrap(FLACTagReader.read(contentsOf: url).streamInfo)

        XCTAssertEqual(info.sampleRate, 192_000)
        XCTAssertEqual(info.channelCount, 6)
        XCTAssertEqual(info.bitsPerSample, 24)
        XCTAssertEqual(try XCTUnwrap(info.duration), 3.0, accuracy: 0.001)
    }

    func testEstimatesBitRateFromPayloadSize() throws {
        let data = TestFileBuilder.flacFile(comments: [], audioBytes: 1_000_000)
        let url = try directory.write(data, named: "bitrate.flac")
        let info = try XCTUnwrap(FLACTagReader.read(contentsOf: url).streamInfo)

        let expected = Int(Double(1_000_000) * 8 / 10.0)
        XCTAssertEqual(try XCTUnwrap(info.bitRate), expected, accuracy: expected / 20)
    }

    // MARK: Vorbis comments

    func testReadsStandardFields() throws {
        let data = TestFileBuilder.flacFile(comments: [
            "TITLE=Nocturne op. 9 no 2",
            "ARTIST=Frédéric Chopin",
            "ALBUMARTIST=Frédéric Chopin",
            "ALBUM=Nocturnes",
            "COMPOSER=Chopin",
            "GENRE=Classical",
            "DATE=1832",
            "TRACKNUMBER=2/21",
            "DISCNUMBER=1/2",
            "COMPILATION=0",
            "COMMENT=Recorded live"
        ])
        let url = try directory.write(data, named: "tags.flac")
        let tags = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertEqual(tags.title, "Nocturne op. 9 no 2")
        XCTAssertEqual(tags.artist, "Frédéric Chopin")
        XCTAssertEqual(tags.albumArtist, "Frédéric Chopin")
        XCTAssertEqual(tags.album, "Nocturnes")
        XCTAssertEqual(tags.composer, "Chopin")
        XCTAssertEqual(tags.genre, "Classical")
        XCTAssertEqual(tags.year, 1832)
        XCTAssertEqual(tags.trackNumber, 2)
        XCTAssertEqual(tags.trackTotal, 21)
        XCTAssertEqual(tags.discNumber, 1)
        XCTAssertEqual(tags.discTotal, 2)
        XCTAssertFalse(tags.isCompilation)
        XCTAssertEqual(tags.comment, "Recorded live")
    }

    func testAcceptsAlternateFieldSpellings() throws {
        let data = TestFileBuilder.flacFile(comments: [
            "ALBUM ARTIST=Various", "TOTALTRACKS=12", "TOTALDISCS=2", "DESCRIPTION=Note"
        ])
        let url = try directory.write(data, named: "alt.flac")
        let tags = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertEqual(tags.albumArtist, "Various")
        XCTAssertEqual(tags.trackTotal, 12)
        XCTAssertEqual(tags.discTotal, 2)
        XCTAssertEqual(tags.comment, "Note")
    }

    /// Vorbis comments are explicitly multi-valued; keeping only the last
    /// entry would silently drop a co-credited artist.
    func testJoinsRepeatedFields() throws {
        let data = TestFileBuilder.flacFile(comments: ["ARTIST=Simon", "ARTIST=Garfunkel"])
        let url = try directory.write(data, named: "duo.flac")
        XCTAssertEqual(try FLACTagReader.read(contentsOf: url).tags.artist, "Simon / Garfunkel")
    }

    func testReadsReplayGain() throws {
        let data = TestFileBuilder.flacFile(comments: [
            "REPLAYGAIN_TRACK_GAIN=-6.42 dB",
            "REPLAYGAIN_TRACK_PEAK=0.988311",
            "REPLAYGAIN_ALBUM_GAIN=-7.10 dB",
            "REPLAYGAIN_ALBUM_PEAK=0.999969"
        ])
        let url = try directory.write(data, named: "gain.flac")
        let gain = try XCTUnwrap(FLACTagReader.read(contentsOf: url).tags.replayGain)

        XCTAssertEqual(try XCTUnwrap(gain.trackGain), -6.42, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(gain.trackPeak), 0.988311, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(gain.albumGain), -7.10, accuracy: 0.001)
    }

    func testUnknownFieldsArePreserved() throws {
        let data = TestFileBuilder.flacFile(comments: ["ENCODER=flac 1.4.3", "MUSICBRAINZ_TRACKID=abc"])
        let url = try directory.write(data, named: "extra.flac")
        let tags = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertEqual(tags.additional["ENCODER"], "flac 1.4.3")
        XCTAssertEqual(tags.additional["MUSICBRAINZ_TRACKID"], "abc")
    }

    // MARK: Pictures

    func testReadsEmbeddedPicture() throws {
        let image = TestFileBuilder.jpeg()
        let picture = AttachedPicture(kind: .frontCover, description: "Cover", data: image,
                              width: 600, height: 600, colorDepth: 24)
        let url = try directory.write(TestFileBuilder.flacFile(comments: [], pictures: [picture]),
                                      named: "art.flac")
        let tags = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertEqual(tags.pictures.count, 1)
        XCTAssertEqual(tags.pictures[0].data, image)
        XCTAssertEqual(tags.pictures[0].kind, .frontCover)
        XCTAssertEqual(tags.pictures[0].mimeType, "image/jpeg")
        XCTAssertEqual(tags.pictures[0].description, "Cover")
        XCTAssertEqual(tags.pictures[0].width, 600)
    }

    func testFrontCoverIsPreferredOverOtherKinds() throws {
        let thumbnail = AttachedPicture(kind: .fileIcon, data: TestFileBuilder.jpeg(byte: 0x01, count: 32))
        let front = AttachedPicture(kind: .frontCover, data: TestFileBuilder.jpeg(byte: 0x02, count: 64))
        let url = try directory.write(
            TestFileBuilder.flacFile(comments: [], pictures: [thumbnail, front]), named: "two.flac")
        let tags = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertEqual(tags.pictures.count, 2)
        XCTAssertEqual(tags.frontCover?.data, front.data)
    }

    // MARK: Robustness

    func testSkipsPaddingSeekTableAndUnknownBlocks() throws {
        let data = TestFileBuilder.flac(blocks: [
            (0, TestFileBuilder.streamInfo()),
            (1, Data(repeating: 0, count: 2_048)),          // PADDING
            (3, Data(repeating: 0x7F, count: 180)),         // SEEKTABLE
            (42, Data(repeating: 0x5A, count: 64)),         // unknown to the spec
            (4, TestFileBuilder.vorbisComment(["TITLE=Après le silence"]))
        ])
        let url = try directory.write(data, named: "mixed.flac")
        XCTAssertEqual(try FLACTagReader.read(contentsOf: url).tags.title, "Après le silence")
    }

    func testRejectsNonFLACFile() throws {
        let url = try directory.write(Data("ID3\u{4}\u{0}".utf8), named: "fake.flac")
        XCTAssertThrowsError(try FLACTagReader.read(contentsOf: url)) { error in
            XCTAssertEqual(error as? TagError, .unsupportedFormat("missing fLaC signature"))
        }
    }

    /// A declared block length longer than the file must fail cleanly rather
    /// than reading past the buffer.
    func testTruncatedBlockThrows() throws {
        var data = FLACContainer.magic
        data.append(0x00)
        data.append(contentsOf: [0x00, 0x00, 0x22])   // announces 34 absent bytes
        let url = try directory.write(data, named: "truncated.flac")

        XCTAssertThrowsError(try FLACTagReader.read(contentsOf: url)) { error in
            guard case .truncated = error as? TagError else {
                return XCTFail("expected a truncation error, got \(error)")
            }
        }
    }

    func testCorruptCommentCountDoesNotHang() throws {
        var payload = ByteWriter()
        payload.append(uint32LittleEndian: 4)
        payload.append(ascii: "test")
        payload.append(uint32LittleEndian: 0xFFFF_FFFF)   // absurd entry count
        let data = TestFileBuilder.flac(blocks: [(4, payload.data)])
        let url = try directory.write(data, named: "hostile.flac")

        XCTAssertNoThrow(try FLACTagReader.read(contentsOf: url))
    }
}

final class FLACWriteTests: XCTestCase {

    private var directory: TemporaryDirectory!

    override func setUpWithError() throws {
        directory = try TemporaryDirectory()
    }

    private func makeFile(comments: [String] = [], pictures: [AttachedPicture] = [],
                          named name: String = "w.flac") throws -> URL {
        try directory.write(TestFileBuilder.flacFile(comments: comments, pictures: pictures),
                            named: name)
    }

    func testWritesAndReadsBackTags() throws {
        let url = try makeFile()
        var tags = AudioTags()
        tags.title = "Été"
        tags.artist = "Björk"
        tags.album = "Homogenic"
        tags.year = 1997
        tags.trackNumber = 3
        tags.trackTotal = 10

        try FLACTagWriter.write(tags, to: url)
        let read = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertEqual(read.title, "Été")
        XCTAssertEqual(read.artist, "Björk")
        XCTAssertEqual(read.album, "Homogenic")
        XCTAssertEqual(read.year, 1997)
        XCTAssertEqual(read.trackNumber, 3)
        XCTAssertEqual(read.trackTotal, 10)
    }

    /// The whole point of rewriting only the metadata section.
    func testAudioPayloadIsUnchanged() throws {
        let url = try makeFile(comments: ["TITLE=Before"])
        let originalAudio = Data(try Data(contentsOf: url).suffix(4_096))

        var tags = AudioTags()
        tags.title = "After"
        try FLACTagWriter.write(tags, to: url)

        let rewritten = try Data(contentsOf: url)
        XCTAssertEqual(Data(rewritten.suffix(4_096)), originalAudio)
    }

    /// `STREAMINFO` carries the MD5 of the decoded audio; losing it makes the
    /// file unverifiable.
    func testStreamInfoSurvivesUnchanged() throws {
        let url = try makeFile(comments: ["TITLE=Before"])
        let before = try XCTUnwrap(FLACTagReader.read(contentsOf: url).streamInfo)

        try FLACTagWriter.write(AudioTags(title: "After"), to: url)
        let after = try XCTUnwrap(FLACTagReader.read(contentsOf: url).streamInfo)

        XCTAssertEqual(before.sampleRate, after.sampleRate)
        XCTAssertEqual(before.totalSamples, after.totalSamples)
        XCTAssertEqual(before.bitsPerSample, after.bitsPerSample)
    }

    func testUnknownBlocksArePreserved() throws {
        let seekTable = Data(repeating: 0x7F, count: 180)
        let data = TestFileBuilder.flac(blocks: [
            (0, TestFileBuilder.streamInfo()),
            (3, seekTable),
            (4, TestFileBuilder.vorbisComment(["TITLE=Before"]))
        ])
        let url = try directory.write(data, named: "seek.flac")

        try FLACTagWriter.write(AudioTags(title: "After"), to: url)

        let layout = try FLACContainer.parse(try Data(contentsOf: url))
        let preserved = layout.blocks.first { $0.rawKind == 3 }
        XCTAssertEqual(preserved?.payload, seekTable)
    }

    func testAdditionalFieldsRoundTrip() throws {
        let url = try makeFile()
        var tags = AudioTags()
        tags.additional["MUSICBRAINZ_TRACKID"] = "1234-abcd"
        tags.additional["ENCODER"] = "swift-audio-tags"

        try FLACTagWriter.write(tags, to: url)
        let read = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertEqual(read.additional["MUSICBRAINZ_TRACKID"], "1234-abcd")
        XCTAssertEqual(read.additional["ENCODER"], "swift-audio-tags")
    }

    func testPicturesRoundTrip() throws {
        let url = try makeFile()
        let image = TestFileBuilder.png()
        var tags = AudioTags()
        tags.pictures = [AttachedPicture(kind: .backCover, description: "Back", data: image,
                                 width: 300, height: 300, colorDepth: 24)]

        try FLACTagWriter.write(tags, to: url)
        let read = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertEqual(read.pictures.count, 1)
        XCTAssertEqual(read.pictures[0].data, image)
        XCTAssertEqual(read.pictures[0].kind, .backCover)
        XCTAssertEqual(read.pictures[0].mimeType, "image/png")
        XCTAssertEqual(read.pictures[0].width, 300)
    }

    func testReplayGainRoundTrips() throws {
        let url = try makeFile()
        var tags = AudioTags()
        tags.replayGain = ReplayGain(trackGain: -6.42, trackPeak: 0.9883)

        try FLACTagWriter.write(tags, to: url)
        let gain = try XCTUnwrap(FLACTagReader.read(contentsOf: url).tags.replayGain)

        XCTAssertEqual(try XCTUnwrap(gain.trackGain), -6.42, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(gain.trackPeak), 0.9883, accuracy: 0.0001)
    }

    func testWritingIsIdempotent() throws {
        let url = try makeFile()
        let tags = AudioTags(title: "Stable", artist: "Test", album: "Album")

        try FLACTagWriter.write(tags, to: url)
        let first = try Data(contentsOf: url)
        try FLACTagWriter.write(tags, to: url)
        let second = try Data(contentsOf: url)

        XCTAssertEqual(first, second, "writing the same tags twice must produce identical bytes")
    }

    func testRepeatedWritesDoNotGrowTheFile() throws {
        let url = try makeFile()
        for index in 1...10 {
            try FLACTagWriter.write(AudioTags(title: "Pass \(index)"), to: url)
        }
        let layout = try FLACContainer.parse(try Data(contentsOf: url))
        let comments = layout.blocks.filter { $0.rawKind == 4 }
        XCTAssertEqual(comments.count, 1, "each write must replace the comment block, not append")
        XCTAssertLessThan(layout.audioOffset, 16_384)
    }

    func testWritingEmptyTagsClearsFields() throws {
        let url = try makeFile(comments: ["TITLE=Something", "ARTIST=Someone"])
        try FLACTagWriter.write(.empty, to: url)
        let tags = try FLACTagReader.read(contentsOf: url).tags

        XCTAssertNil(tags.title)
        XCTAssertNil(tags.artist)
    }

    func testLastBlockIsMarkedAsSuch() throws {
        let url = try makeFile()
        try FLACTagWriter.write(AudioTags(title: "T"), to: url)

        let data = try Data(contentsOf: url)
        let layout = try FLACContainer.parse(data)
        // Re-parsing succeeds only when exactly one block carries the last-block
        // flag, in final position.
        XCTAssertGreaterThan(layout.blocks.count, 1)
        XCTAssertEqual(layout.blocks.last?.rawKind, FLACMetadataBlock.Kind.padding.rawValue)
    }
}
