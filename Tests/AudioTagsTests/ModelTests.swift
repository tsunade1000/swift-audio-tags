import XCTest
@testable import AudioTags

final class AttachedPictureTests: XCTestCase {

    func testDetectsMIMETypeFromMagicBytes() {
        XCTAssertEqual(AttachedPicture.detectMIMEType(of: TestFileBuilder.jpeg()), "image/jpeg")
        XCTAssertEqual(AttachedPicture.detectMIMEType(of: TestFileBuilder.png()), "image/png")
        XCTAssertEqual(AttachedPicture.detectMIMEType(of: Data([0x47, 0x49, 0x46, 0x38])), "image/gif")

        var webp = Data("RIFF".utf8)
        webp.append(contentsOf: [0, 0, 0, 0])
        webp.append(Data("WEBP".utf8))
        XCTAssertEqual(AttachedPicture.detectMIMEType(of: webp), "image/webp")

        XCTAssertEqual(AttachedPicture.detectMIMEType(of: Data([0x00, 0x01, 0x02, 0x03])),
                       "application/octet-stream")
        XCTAssertEqual(AttachedPicture.detectMIMEType(of: Data()), "application/octet-stream")
    }

    /// Files in the wild declare `image/jpg`, an empty string, or nothing;
    /// the bytes are more trustworthy than the declaration.
    func testMIMETypeIsInferredWhenNotSupplied() {
        let picture = AttachedPicture(data: TestFileBuilder.png())
        XCTAssertEqual(picture.mimeType, "image/png")
    }

    func testExplicitMIMETypeIsKept() {
        let picture = AttachedPicture(mimeType: "image/jpg", data: TestFileBuilder.jpeg())
        XCTAssertEqual(picture.mimeType, "image/jpg")
    }

    func testEveryKindHasARawValue() {
        for kind in AttachedPicture.Kind.allCases {
            XCTAssertEqual(AttachedPicture.Kind(rawValue: kind.rawValue), kind)
        }
    }
}

final class AudioTagsModelTests: XCTestCase {

    func testSplitPairHandlesBothForms() {
        XCTAssertEqual(AudioTags.splitPair("4/12").number, 4)
        XCTAssertEqual(AudioTags.splitPair("4/12").total, 12)
        XCTAssertEqual(AudioTags.splitPair("7").number, 7)
        XCTAssertNil(AudioTags.splitPair("7").total)
        XCTAssertNil(AudioTags.splitPair("").number)
        XCTAssertNil(AudioTags.splitPair("abc").number)
    }

    func testJoinPairMatchesSplitPair() {
        XCTAssertEqual(AudioTags.joinPair(4, 12), "4/12")
        XCTAssertEqual(AudioTags.joinPair(4, nil), "4")
        XCTAssertNil(AudioTags.joinPair(nil, 12))
        XCTAssertNil(AudioTags.joinPair(0, 12))

        let rendered = try? XCTUnwrap(AudioTags.joinPair(9, 20))
        XCTAssertEqual(AudioTags.splitPair(rendered ?? "").number, 9)
        XCTAssertEqual(AudioTags.splitPair(rendered ?? "").total, 20)
    }

    func testEmptyTagsAreDetected() {
        XCTAssertTrue(AudioTags.empty.isEmpty)
        XCTAssertFalse(AudioTags(title: "x").isEmpty)
    }

    func testFrontCoverFallsBackToFirstPicture() {
        let back = AttachedPicture(kind: .backCover, data: TestFileBuilder.jpeg(byte: 1, count: 8))
        let icon = AttachedPicture(kind: .fileIcon, data: TestFileBuilder.jpeg(byte: 2, count: 8))
        let front = AttachedPicture(kind: .frontCover, data: TestFileBuilder.jpeg(byte: 3, count: 8))

        XCTAssertEqual(AudioTags(pictures: [back, front]).frontCover?.data, front.data)
        XCTAssertEqual(AudioTags(pictures: [back, icon]).frontCover?.data, back.data)
        XCTAssertNil(AudioTags().frontCover)
    }
}

final class ReplayGainTests: XCTestCase {

    func testParsesGainWithUnit() {
        XCTAssertEqual(try XCTUnwrap(ReplayGain.parseGain("-6.42 dB")), -6.42, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(ReplayGain.parseGain("+3.00 dB")), 3.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(ReplayGain.parseGain("-6.42")), -6.42, accuracy: 0.001)
        XCTAssertNil(ReplayGain.parseGain("loud"))
    }

    func testFormattedGainParsesBack() {
        for value in [Float(-12.5), -6.42, 0, 3.75] {
            let text = ReplayGain.formatGain(value)
            XCTAssertEqual(try XCTUnwrap(ReplayGain.parseGain(text)), value, accuracy: 0.01)
        }
    }

    func testEmptyDetection() {
        XCTAssertTrue(ReplayGain().isEmpty)
        XCTAssertFalse(ReplayGain(trackGain: -1).isEmpty)
    }
}

final class StreamInfoTests: XCTestCase {

    func testDurationFromSampleCount() {
        let info = StreamInfo(sampleRate: 44_100, channelCount: 2,
                              bitsPerSample: 16, totalSamples: 441_000)
        XCTAssertEqual(try XCTUnwrap(info.duration), 10.0, accuracy: 0.0001)
    }

    func testDurationIsNilWhenUnknown() {
        XCTAssertNil(StreamInfo(sampleRate: 44_100, channelCount: 2).duration)
        XCTAssertNil(StreamInfo(sampleRate: 0, channelCount: 2, totalSamples: 100).duration)
    }
}

final class ByteReaderTests: XCTestCase {

    /// Parsers walk attacker-influenced length fields; every accessor must
    /// refuse to read past the buffer instead of trapping.
    func testReadsBeyondEndReturnNil() {
        var reader = ByteReader(Data([0x01, 0x02, 0x03]))
        XCTAssertNil(reader.read(4))
        XCTAssertNil(reader.readUInt32BigEndian())
        XCTAssertEqual(reader.readByte(), 0x01)
        XCTAssertNil(reader.read(-1))
    }

    func testIntegerLayouts() {
        var big = ByteReader(Data([0x00, 0x00, 0x01, 0x00]))
        XCTAssertEqual(big.readUInt32BigEndian(), 256)

        var little = ByteReader(Data([0x00, 0x01, 0x00, 0x00]))
        XCTAssertEqual(little.readUInt32LittleEndian(), 256)

        var short = ByteReader(Data([0x01, 0x00, 0x00]))
        XCTAssertEqual(short.readUInt24BigEndian(), 65_536)
    }

    func testSkipIsClamped() {
        var reader = ByteReader(Data([0x01, 0x02]))
        reader.skip(1_000)
        XCTAssertTrue(reader.isAtEnd)
        XCTAssertEqual(reader.remaining, 0)
    }

    /// Vorbis comments are defined as UTF-8, but older taggers emit Latin-1.
    /// Refusing to decode them would lose tags other players show fine.
    func testStringFallsBackToLatin1() {
        var reader = ByteReader(Data([0xE9, 0x74, 0xE9]))   // "été" in Latin-1
        XCTAssertEqual(reader.readString(3), "été")
    }
}
