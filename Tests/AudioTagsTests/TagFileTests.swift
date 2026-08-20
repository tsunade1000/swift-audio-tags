import XCTest
@testable import AudioTags

final class TagFileTests: XCTestCase {

    private var directory: TemporaryDirectory!

    override func setUpWithError() throws {
        directory = try TemporaryDirectory()
    }

    // MARK: Format detection

    func testDetectsFLACFromSignature() throws {
        // Deliberately mislabelled: the bytes must win over the extension.
        let url = try directory.write(TestFileBuilder.flacFile(comments: []), named: "song.mp3")
        XCTAssertEqual(try TagFile.format(of: url), .flac)
    }

    func testDetectsID3FromSignature() throws {
        let frames = TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("T"))
        let url = try directory.write(TestFileBuilder.mp3(frames: frames), named: "song.bin")
        XCTAssertEqual(try TagFile.format(of: url), .id3v2)
    }

    /// An MP3 that has never been tagged has no signature to match, so the
    /// extension is the only clue.
    func testFallsBackToExtensionForUntaggedFiles() throws {
        let url = try directory.write(TestFileBuilder.sampleAudio, named: "fresh.mp3")
        XCTAssertEqual(try TagFile.format(of: url), .id3v2)
    }

    func testUnknownContainerIsReported() throws {
        let url = try directory.write(Data("not audio".utf8), named: "notes.txt")
        XCTAssertNil(try TagFile.format(of: url))
        XCTAssertThrowsError(try TagFile.read(contentsOf: url)) { error in
            guard case .unsupportedFormat = error as? TagError else {
                return XCTFail("expected unsupportedFormat, got \(error)")
            }
        }
    }

    func testMissingFileThrows() {
        let url = directory.url.appendingPathComponent("absent.flac")
        XCTAssertThrowsError(try TagFile.format(of: url)) { error in
            XCTAssertEqual(error as? TagError, .unreadableFile(url))
        }
    }

    // MARK: Dispatch

    func testReadsFLACThroughTheFacade() throws {
        let url = try directory.write(
            TestFileBuilder.flacFile(comments: ["TITLE=Facade", "ARTIST=Test"]), named: "a.flac")
        let result = try TagFile.read(contentsOf: url)

        XCTAssertEqual(result.tags.title, "Facade")
        XCTAssertNotNil(result.streamInfo, "FLAC declares its stream properties")
    }

    func testReadsMP3ThroughTheFacade() throws {
        let frames = TestFileBuilder.frame24("TIT2", TestFileBuilder.textFrameBody("Facade"))
        let url = try directory.write(TestFileBuilder.mp3(frames: frames), named: "a.mp3")
        let result = try TagFile.read(contentsOf: url)

        XCTAssertEqual(result.tags.title, "Facade")
        XCTAssertNil(result.streamInfo, "an ID3 tag carries no stream properties")
    }

    // MARK: The cross-format promise

    /// The same value written to either container must read back the same.
    /// This is what makes the model format-independent rather than a union of
    /// two format-specific shapes.
    func testSameTagsRoundTripThroughBothContainers() throws {
        var tags = AudioTags()
        tags.title = "Nocturne en mi"
        tags.artist = "Ensemble Démonstration"
        tags.albumArtist = "Ensemble Démonstration"
        tags.album = "Esquisses"
        tags.composer = "Chopin"
        tags.genre = "Classical"
        tags.comment = "Live"
        tags.year = 1832
        tags.trackNumber = 3
        tags.trackTotal = 21
        tags.discNumber = 1
        tags.discTotal = 2
        tags.isCompilation = true
        tags.pictures = [AttachedPicture(kind: .frontCover, data: TestFileBuilder.jpeg())]

        let flac = try directory.write(TestFileBuilder.flacFile(comments: []), named: "x.flac")
        let mp3 = try directory.write(TestFileBuilder.mp3(frames: nil), named: "x.mp3")

        try TagFile.write(tags, to: flac)
        try TagFile.write(tags, to: mp3)

        let fromFLAC = try TagFile.read(contentsOf: flac).tags
        let fromMP3 = try TagFile.read(contentsOf: mp3).tags

        for (label, read) in [("FLAC", fromFLAC), ("MP3", fromMP3)] {
            XCTAssertEqual(read.title, tags.title, label)
            XCTAssertEqual(read.artist, tags.artist, label)
            XCTAssertEqual(read.albumArtist, tags.albumArtist, label)
            XCTAssertEqual(read.album, tags.album, label)
            XCTAssertEqual(read.composer, tags.composer, label)
            XCTAssertEqual(read.genre, tags.genre, label)
            XCTAssertEqual(read.comment, tags.comment, label)
            XCTAssertEqual(read.year, tags.year, label)
            XCTAssertEqual(read.trackNumber, tags.trackNumber, label)
            XCTAssertEqual(read.trackTotal, tags.trackTotal, label)
            XCTAssertEqual(read.discNumber, tags.discNumber, label)
            XCTAssertEqual(read.discTotal, tags.discTotal, label)
            XCTAssertEqual(read.isCompilation, tags.isCompilation, label)
            XCTAssertEqual(read.pictures.first?.data, tags.pictures.first?.data, label)
        }
    }

    func testCopiesTagsBetweenContainers() throws {
        let source = try directory.write(
            TestFileBuilder.flacFile(comments: ["TITLE=Source", "ARTIST=Origin", "DATE=1999"]),
            named: "source.flac")
        let destination = try directory.write(TestFileBuilder.mp3(frames: nil), named: "dest.mp3")

        try TagFile.write(try TagFile.read(contentsOf: source).tags, to: destination)
        let copied = try TagFile.read(contentsOf: destination).tags

        XCTAssertEqual(copied.title, "Source")
        XCTAssertEqual(copied.artist, "Origin")
        XCTAssertEqual(copied.year, 1999)
    }

    // MARK: update

    func testUpdateEditsInPlace() throws {
        let url = try directory.write(
            TestFileBuilder.flacFile(comments: ["TITLE=Original", "ARTIST=Keep"]), named: "u.flac")

        try TagFile.update(contentsOf: url) { tags in
            tags.title = "Renamed"
            tags.genre = "Ambient"
        }

        let tags = try TagFile.read(contentsOf: url).tags
        XCTAssertEqual(tags.title, "Renamed")
        XCTAssertEqual(tags.genre, "Ambient")
        XCTAssertEqual(tags.artist, "Keep", "untouched fields must survive")
    }

    func testUpdatePropagatesEditorErrors() throws {
        struct Stop: Error {}
        let url = try directory.write(TestFileBuilder.flacFile(comments: ["TITLE=A"]), named: "e.flac")

        XCTAssertThrowsError(try TagFile.update(contentsOf: url) { _ in throw Stop() })
        // The file must be untouched when the edit aborts.
        XCTAssertEqual(try TagFile.read(contentsOf: url).tags.title, "A")
    }
}
