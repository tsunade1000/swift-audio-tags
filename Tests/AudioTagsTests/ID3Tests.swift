import XCTest
@testable import AudioTags

final class ID3ReadTests: XCTestCase {

    private var directory: TemporaryDirectory!

    override func setUpWithError() throws {
        directory = try TemporaryDirectory()
    }

    private func read(_ frames: Data, majorVersion: UInt8 = 4, flags: UInt8 = 0) -> AudioTags {
        ID3v2TagReader.read(TestFileBuilder.mp3(frames: frames,
                                                majorVersion: majorVersion,
                                                flags: flags))
    }

    // MARK: Header

    func testAbsentTagYieldsEmptyTags() {
        let data = TestFileBuilder.mp3(frames: nil)
        XCTAssertTrue(ID3v2TagReader.read(data).isEmpty)
        XCTAssertTrue(ID3v2Header.parse(data).isAbsent)
    }

    func testSynchsafeSizeRoundTrip() {
        for size in [0, 1, 127, 128, 1_000, 65_535, 1_000_000, 0x0FFF_FFFF] {
            let encoded = Synchsafe.encode(UInt32(size))
            XCTAssertEqual(Int(Synchsafe.decode(encoded)), size, "size \(size)")
            XCTAssertTrue(encoded.allSatisfy { $0 & 0x80 == 0 },
                          "synchsafe bytes must never set the high bit")
        }
    }

    func testFooterCountsTowardTotalSize() {
        var data = Data("ID3".utf8)
        data.append(contentsOf: [0x04, 0x00, 0x10])       // footer flag
        data.append(contentsOf: Synchsafe.encode(100))
        data.append(Data(repeating: 0, count: 120))

        XCTAssertEqual(ID3v2Header.parse(data).totalSize, 10 + 100 + 10)
    }

    // MARK: Text frames

    func testReadsStandardFrames() {
        var frames = Data()
        frames.append(TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("So What")))
        frames.append(TestFileBuilder.frame24("TPE1", TestFileBuilder.textFrameBody("Miles Davis")))
        frames.append(TestFileBuilder.frame24("TPE2", TestFileBuilder.textFrameBody("Miles Davis")))
        frames.append(TestFileBuilder.frame24("TALB", TestFileBuilder.textFrameBody("Kind of Blue")))
        frames.append(TestFileBuilder.frame24("TCON", TestFileBuilder.textFrameBody("Jazz")))
        frames.append(TestFileBuilder.frame24("TDRC", TestFileBuilder.textFrameBody("1959")))
        frames.append(TestFileBuilder.frame24("TRCK", TestFileBuilder.textFrameBody("1/5")))
        frames.append(TestFileBuilder.frame24("TPOS", TestFileBuilder.textFrameBody("1/2")))

        let tags = read(frames)
        XCTAssertEqual(tags.title, "So What")
        XCTAssertEqual(tags.artist, "Miles Davis")
        XCTAssertEqual(tags.albumArtist, "Miles Davis")
        XCTAssertEqual(tags.album, "Kind of Blue")
        XCTAssertEqual(tags.genre, "Jazz")
        XCTAssertEqual(tags.year, 1959)
        XCTAssertEqual(tags.trackNumber, 1)
        XCTAssertEqual(tags.trackTotal, 5)
        XCTAssertEqual(tags.discNumber, 1)
        XCTAssertEqual(tags.discTotal, 2)
    }

    /// Version 2.3 sizes are plain big-endian integers. Applying the 2.4
    /// synchsafe rule to them desynchronises every frame after the first.
    func testReadsVersion23Frames() {
        var frames = Data()
        frames.append(TestFileBuilder.frame23("TIT2", TestFileBuilder.textFrameBody("Legacy", encoding: .latin1)))
        frames.append(TestFileBuilder.frame23("TPE1", TestFileBuilder.textFrameBody("Artist", encoding: .latin1)))
        frames.append(TestFileBuilder.frame23("TENC", TestFileBuilder.textFrameBody("LAME", encoding: .latin1)))

        let tags = read(frames, majorVersion: 3)
        XCTAssertEqual(tags.title, "Legacy")
        XCTAssertEqual(tags.artist, "Artist")
        XCTAssertEqual(tags.additional["TENC"], "LAME")
    }

    func testFallsBackToLegacyYearFrame() {
        let frames = TestFileBuilder.frame23("TYER", TestFileBuilder.textFrameBody("1975", encoding: .latin1))
        XCTAssertEqual(read(frames, majorVersion: 3).year, 1975)
    }

    // MARK: Text encodings

    func testDecodesEveryTextEncoding() {
        let value = "Étude n°3"
        for encoding in [ID3TextEncoding.utf8, .utf16WithBOM, .utf16BigEndian] {
            let frames = TestFileBuilder.frame24("TIT2",
                                                 TestFileBuilder.textFrameBody(value, encoding: encoding))
            XCTAssertEqual(read(frames).title, value, "encoding \(encoding)")
        }
    }

    func testDecodesLatin1() {
        let frames = TestFileBuilder.frame24("TIT2",
                                             TestFileBuilder.textFrameBody("Cafe", encoding: .latin1))
        XCTAssertEqual(read(frames).title, "Cafe")
    }

    /// A UTF-16 payload can contain zero bytes inside a character; scanning for
    /// a terminator byte by byte would cut a string in half.
    func testUTF16TerminatorIsCodeUnitAligned() {
        let encoding = ID3TextEncoding.utf16BigEndian
        var payload = Data("AB".data(using: .utf16BigEndian)!)
        payload.append(contentsOf: [0x00, 0x00])
        payload.append("CD".data(using: .utf16BigEndian)!)

        let (head, tail) = encoding.splitAtTerminator(payload)
        XCTAssertEqual(encoding.decode(head), "AB")
        XCTAssertEqual(encoding.decode(tail), "CD")
    }

    // MARK: Unsynchronisation

    func testUndoesUnsynchronisation() {
        let body = TestFileBuilder.textFrameBody("Title", encoding: .latin1)
        var frames = TestFileBuilder.frame24("TIT2", body)
        // Encode the frame area the way an unsynchronised tag stores it.
        var encoded = Data()
        var previousWasFF = false
        for byte in frames {
            encoded.append(byte)
            if byte == 0xFF { encoded.append(0x00); previousWasFF = true } else { previousWasFF = false }
        }
        _ = previousWasFF
        frames = encoded

        let tags = read(frames, flags: 0x80)
        XCTAssertEqual(tags.title, "Title")
    }

    func testUnsynchronisationDecodeIsExact() {
        let input = Data([0xFF, 0x00, 0x41, 0xFF, 0x00, 0xFF, 0x00, 0x42])
        XCTAssertEqual(Unsynchronisation.decode(input), Data([0xFF, 0x41, 0xFF, 0xFF, 0x42]))
        // Data without the escape pattern must come through untouched.
        let clean = Data([0x01, 0x02, 0x03])
        XCTAssertEqual(Unsynchronisation.decode(clean), clean)
    }

    // MARK: Composite frames

    func testReadsCommentAndLyrics() {
        var frames = Data()
        frames.append(TestFileBuilder.frame24("COMM", ID3v2TagWriter.encodeLocalisedText("Live recording")))
        frames.append(TestFileBuilder.frame24("USLT", ID3v2TagWriter.encodeLocalisedText("[00:10.00]First line")))

        let tags = read(frames)
        XCTAssertEqual(tags.comment, "Live recording")
        XCTAssertEqual(tags.lyrics, "[00:10.00]First line")
    }

    /// iTunes writes its normalisation data into a described `COMM` frame;
    /// surfacing it as the user's comment is wrong.
    func testIgnoresITunesBookkeepingComment() {
        var writer = ByteWriter()
        writer.append(ID3TextEncoding.latin1.rawValue)
        writer.append(ascii: "eng")
        writer.append(ascii: "iTunNORM")
        writer.append(0x00)
        writer.append(ascii: " 00000A2B 00000A2B")
        let frames = TestFileBuilder.frame24("COMM", writer.data)

        XCTAssertNil(read(frames).comment)
    }

    func testReadsAttachedPicture() {
        let image = TestFileBuilder.jpeg()
        let picture = AttachedPicture(kind: .frontCover, description: "Cover", data: image)
        let frames = TestFileBuilder.frame24("APIC", ID3v2TagWriter.encodeAttachedPicture(picture))

        let tags = read(frames)
        XCTAssertEqual(tags.pictures.count, 1)
        XCTAssertEqual(tags.pictures[0].data, image)
        XCTAssertEqual(tags.pictures[0].mimeType, "image/jpeg")
        XCTAssertEqual(tags.pictures[0].kind, .frontCover)
        XCTAssertEqual(tags.pictures[0].description, "Cover")
    }

    func testReadsReplayGainFromUserTextFrames() {
        var frames = Data()
        frames.append(TestFileBuilder.frame24("TXXX",
            ID3v2TagWriter.userText("REPLAYGAIN_TRACK_GAIN", "-6.42 dB").payload))
        frames.append(TestFileBuilder.frame24("TXXX",
            ID3v2TagWriter.userText("REPLAYGAIN_TRACK_PEAK", "0.988311").payload))

        let gain = read(frames).replayGain
        XCTAssertEqual(try XCTUnwrap(gain?.trackGain), -6.42, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(gain?.trackPeak), 0.988311, accuracy: 0.000001)
    }

    func testUnknownUserTextBecomesAdditional() {
        let frames = TestFileBuilder.frame24("TXXX",
            ID3v2TagWriter.userText("MusicBrainz Track Id", "abcd-1234").payload)
        XCTAssertEqual(read(frames).additional["MusicBrainz Track Id"], "abcd-1234")
    }

    // MARK: Genre

    func testExpandsNumericGenreReferences() {
        XCTAssertEqual(ID3v2TagReader.normalizeGenre("(17)"), "Rock")
        XCTAssertEqual(ID3v2TagReader.normalizeGenre("(17)Hard Rock"), "Hard Rock")
        XCTAssertEqual(ID3v2TagReader.normalizeGenre("Jazz"), "Jazz")
        XCTAssertEqual(ID3v2TagReader.normalizeGenre("(255)"), "255")
        XCTAssertNil(ID3v2TagReader.normalizeGenre(""))
    }

    // MARK: Robustness

    func testStopsAtPadding() {
        var frames = TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("Only"))
        frames.append(Data(repeating: 0, count: 512))
        XCTAssertEqual(read(frames).title, "Only")
    }

    func testFrameLongerThanTagIsRejected() {
        var writer = ByteWriter()
        writer.append(ascii: "TIT2")
        writer.append(Synchsafe.encode(100_000))     // far beyond the buffer
        writer.append([0, 0])
        writer.append(ascii: "short")

        XCTAssertTrue(ID3v2TagReader.read(TestFileBuilder.mp3(frames: writer.data)).isEmpty)
    }

    func testSkipsExtendedHeader() {
        var frames = Data()
        frames.append(contentsOf: Synchsafe.encode(6))   // extended header size
        frames.append(contentsOf: [0x00, 0x00])
        frames.append(TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("After header")))

        let data = TestFileBuilder.mp3(frames: frames, flags: 0x40)
        XCTAssertEqual(ID3v2TagReader.read(data).title, "After header")
    }

    func testGarbageFrameIdentifierStopsParsing() {
        var frames = Data()
        frames.append(TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("Good")))
        frames.append(contentsOf: [0x01, 0x02, 0x03, 0x04])   // not a frame id
        frames.append(Data(repeating: 0x55, count: 40))

        XCTAssertEqual(read(frames).title, "Good")
    }
}

final class ID3WriteTests: XCTestCase {

    private var directory: TemporaryDirectory!
    private let audio = TestFileBuilder.sampleAudio

    override func setUpWithError() throws {
        directory = try TemporaryDirectory()
    }

    private func makeFile(_ frames: Data? = nil,
                          majorVersion: UInt8 = 4,
                          flags: UInt8 = 0,
                          named name: String = "a.mp3") throws -> URL {
        try directory.write(TestFileBuilder.mp3(frames: frames,
                                                majorVersion: majorVersion,
                                                flags: flags,
                                                audio: audio), named: name)
    }

    func testWritesToUntaggedFile() throws {
        let url = try makeFile()
        try ID3v2TagWriter.write(AudioTags(title: "New", artist: "Someone"), to: url)

        let tags = try ID3v2TagReader.read(contentsOf: url)
        XCTAssertEqual(tags.title, "New")
        XCTAssertEqual(tags.artist, "Someone")
    }

    func testAudioPayloadIsPreservedByteForByte() throws {
        let url = try makeFile(TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("Old")))
        try ID3v2TagWriter.write(AudioTags(title: "New"), to: url)

        let data = try Data(contentsOf: url)
        let header = ID3v2Header.parse(data)
        XCTAssertEqual(Data(data.dropFirst(header.totalSize)), audio)
    }

    func testManagedFrameIsReplacedNotDuplicated() throws {
        let url = try makeFile(TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("Old")))
        try ID3v2TagWriter.write(AudioTags(title: "New"), to: url)

        let data = try Data(contentsOf: url)
        let frames = ID3v2TagReader.frames(in: data, header: ID3v2Header.parse(data))
        XCTAssertEqual(frames.filter { $0.identifier == "TIT2" }.count, 1)
    }

    /// Editing a title must not throw away another application's data.
    func testUnmanagedFramesArePreserved() throws {
        var existing = Data()
        existing.append(TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("Old")))
        existing.append(TestFileBuilder.frame24("TENC", TestFileBuilder.textFrameBody("LAME 3.100")))
        existing.append(TestFileBuilder.frame24("PRIV", Data([0x01, 0x02, 0x03, 0x04, 0x05])))

        let url = try makeFile(existing)
        try ID3v2TagWriter.write(AudioTags(title: "New"), to: url)

        let data = try Data(contentsOf: url)
        let frames = ID3v2TagReader.frames(in: data, header: ID3v2Header.parse(data))
        let priv = frames.first { $0.identifier == "PRIV" }
        XCTAssertEqual(priv?.payload, Data([0x01, 0x02, 0x03, 0x04, 0x05]))
        XCTAssertNotNil(frames.first { $0.identifier == "TENC" })
        XCTAssertEqual(try ID3v2TagReader.read(contentsOf: url).title, "New")
    }

    func testUpgradesVersion23TagToVersion24() throws {
        var existing = Data()
        existing.append(TestFileBuilder.frame23("TIT2", TestFileBuilder.textFrameBody("Old", encoding: .latin1)))
        existing.append(TestFileBuilder.frame23("TENC", TestFileBuilder.textFrameBody("Keep", encoding: .latin1)))

        let url = try makeFile(existing, majorVersion: 3)
        try ID3v2TagWriter.write(AudioTags(title: "Modern"), to: url)

        let data = try Data(contentsOf: url)
        XCTAssertEqual(ID3v2Header.parse(data).majorVersion, 4)
        let tags = try ID3v2TagReader.read(contentsOf: url)
        XCTAssertEqual(tags.title, "Modern")
        XCTAssertEqual(tags.additional["TENC"], "Keep")
    }

    /// Harmonia refused to touch unsynchronised tags. Decoding on the way in
    /// and re-encoding cleanly removes that limitation.
    func testRewritesUnsynchronisedTag() throws {
        let body = TestFileBuilder.textFrameBody("Old", encoding: .latin1)
        let frame = TestFileBuilder.frame24("TIT2", body)
        var escaped = Data()
        for byte in frame {
            escaped.append(byte)
            if byte == 0xFF { escaped.append(0x00) }
        }

        let url = try makeFile(escaped, flags: 0x80)
        XCTAssertNoThrow(try ID3v2TagWriter.write(AudioTags(title: "Clean"), to: url))

        let data = try Data(contentsOf: url)
        XCTAssertFalse(ID3v2Header.parse(data).usesUnsynchronisation)
        XCTAssertEqual(try ID3v2TagReader.read(contentsOf: url).title, "Clean")
        XCTAssertEqual(Data(data.dropFirst(ID3v2Header.parse(data).totalSize)), audio)
    }

    func testUnicodeRoundTrips() throws {
        let url = try makeFile()
        let value = "Été — 夏 — Καλοκαίρι"
        try ID3v2TagWriter.write(AudioTags(title: value, artist: "Björk"), to: url)

        let tags = try ID3v2TagReader.read(contentsOf: url)
        XCTAssertEqual(tags.title, value)
        XCTAssertEqual(tags.artist, "Björk")
    }

    func testPicturesRoundTrip() throws {
        let url = try makeFile()
        let image = TestFileBuilder.png()
        var tags = AudioTags()
        tags.pictures = [AttachedPicture(kind: .frontCover, description: "Front", data: image)]

        try ID3v2TagWriter.write(tags, to: url)
        let read = try ID3v2TagReader.read(contentsOf: url)

        XCTAssertEqual(read.pictures.count, 1)
        XCTAssertEqual(read.pictures[0].data, image)
        XCTAssertEqual(read.pictures[0].mimeType, "image/png")
        XCTAssertEqual(read.pictures[0].description, "Front")
    }

    func testTrackAndDiscPairsRoundTrip() throws {
        let url = try makeFile()
        try ID3v2TagWriter.write(AudioTags(trackNumber: 4, trackTotal: 15,
                                           discNumber: 2, discTotal: 3), to: url)

        let tags = try ID3v2TagReader.read(contentsOf: url)
        XCTAssertEqual(tags.trackNumber, 4)
        XCTAssertEqual(tags.trackTotal, 15)
        XCTAssertEqual(tags.discNumber, 2)
        XCTAssertEqual(tags.discTotal, 3)
    }

    func testWritingIsIdempotent() throws {
        let url = try makeFile()
        let tags = AudioTags(title: "Stable", artist: "Test", album: "Album", year: 2000)

        try ID3v2TagWriter.write(tags, to: url)
        let first = try Data(contentsOf: url)
        try ID3v2TagWriter.write(tags, to: url)
        XCTAssertEqual(first, try Data(contentsOf: url))
    }

    func testRepeatedWritesDoNotGrowTheTag() throws {
        let url = try makeFile()
        for index in 1...10 {
            try ID3v2TagWriter.write(AudioTags(title: "Pass \(index)"), to: url)
        }

        let data = try Data(contentsOf: url)
        let header = ID3v2Header.parse(data)
        XCTAssertEqual(try ID3v2TagReader.read(contentsOf: url).title, "Pass 10")
        XCTAssertLessThan(header.tagSize, 8_192)
        XCTAssertEqual(Data(data.dropFirst(header.totalSize)), audio)
    }

    func testAdditionalTextFrameRoundTrips() throws {
        let url = try makeFile()
        var tags = AudioTags()
        tags.additional["TENC"] = "swift-audio-tags"
        tags.additional["MusicBrainz Track Id"] = "abcd"

        try ID3v2TagWriter.write(tags, to: url)
        let read = try ID3v2TagReader.read(contentsOf: url)

        XCTAssertEqual(read.additional["TENC"], "swift-audio-tags")
        XCTAssertEqual(read.additional["MusicBrainz Track Id"], "abcd")
    }
}
