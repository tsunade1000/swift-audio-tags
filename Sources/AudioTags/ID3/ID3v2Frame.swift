import Foundation

/// A single ID3v2 frame, kept in its raw encoded form.
public struct ID3v2Frame: Equatable, Sendable {

    /// Four-character frame identifier, such as `TIT2`.
    public var identifier: String
    /// Frame body, after the ten-byte frame header.
    public var payload: Data

    public init(identifier: String, payload: Data) {
        self.identifier = identifier
        self.payload = payload
    }

    /// Serialises the frame in version 2.4 form, with synchsafe size and no flags.
    func encoded() -> Data {
        var writer = ByteWriter()
        writer.append(ascii: String(identifier.prefix(4)))
        writer.append(Synchsafe.encode(UInt32(payload.count)))
        writer.append([0x00, 0x00])
        writer.append(payload)
        return writer.data
    }
}

enum ID3v2FrameParser {

    /// Walks the frame area of a tag.
    ///
    /// - Parameter frameData: the frame area with unsynchronisation already
    ///   undone and the extended header skipped.
    /// - Parameter majorVersion: 3 or 4. Version 2.3 stores frame sizes as
    ///   plain big-endian integers while 2.4 uses synchsafe ones; reading a
    ///   2.3 tag with the 2.4 rule desynchronises every frame after the first.
    static func parse(_ frameData: Data, majorVersion: UInt8) -> [ID3v2Frame] {
        var frames: [ID3v2Frame] = []
        var reader = ByteReader(frameData)

        while reader.remaining >= 10 {
            guard let identifierBytes = reader.read(4).map([UInt8].init) else { break }
            // A run of zero bytes marks the start of the padding area.
            guard identifierBytes[0] != 0 else { break }
            guard let identifier = String(bytes: identifierBytes, encoding: .isoLatin1),
                  identifier.allSatisfy({ $0.isUppercase || $0.isNumber }) else { break }

            guard let sizeBytes = reader.read(4).map([UInt8].init),
                  let flagBytes = reader.read(2).map([UInt8].init) else { break }

            let size = majorVersion >= 4
                ? Int(Synchsafe.decode(sizeBytes))
                : Int(Synchsafe.decodePlain(sizeBytes))
            guard size > 0, size <= reader.remaining else { break }

            guard var payload = reader.read(size) else { break }

            // Per-frame unsynchronisation and the optional data-length
            // indicator, both introduced in 2.4.
            if majorVersion >= 4 {
                if flagBytes[1] & 0x01 != 0, payload.count > 4 {
                    payload = Data(payload.dropFirst(4))
                }
                if flagBytes[1] & 0x02 != 0 {
                    payload = Unsynchronisation.decode(payload)
                }
            }

            frames.append(ID3v2Frame(identifier: identifier, payload: payload))
        }
        return frames
    }

    /// Decodes a text frame body: one encoding byte followed by the text.
    ///
    /// Version 2.4 allows several values separated by null bytes; they are
    /// joined so that a multi-artist track keeps both names.
    static func decodeText(_ payload: Data) -> String? {
        guard let first = payload.first,
              let encoding = ID3TextEncoding(rawValue: first) else { return nil }
        let body = payload.dropFirst()
        guard !body.isEmpty else { return "" }

        var values: [String] = []
        var remainder = Data(body)
        while !remainder.isEmpty {
            let (head, tail) = encoding.splitAtTerminator(remainder)
            let text = encoding.decode(head).trimmingCharacters(in: .controlCharacters)
            if !text.isEmpty { values.append(text) }
            if tail.isEmpty { break }
            remainder = tail
        }
        return values.isEmpty ? "" : values.joined(separator: " / ")
    }

    /// Decodes the `descriptor` + `text` shape used by `TXXX`.
    static func decodeUserText(_ payload: Data) -> (description: String, value: String)? {
        guard let first = payload.first,
              let encoding = ID3TextEncoding(rawValue: first) else { return nil }
        let (descriptionData, valueData) = encoding.splitAtTerminator(Data(payload.dropFirst()))
        return (encoding.decode(descriptionData),
                encoding.decode(valueData).trimmingCharacters(in: .controlCharacters))
    }

    /// Decodes `COMM` and `USLT`: encoding, three-letter language, descriptor, text.
    static func decodeLocalisedText(_ payload: Data) -> (language: String, description: String, text: String)? {
        guard payload.count > 4, let first = payload.first,
              let encoding = ID3TextEncoding(rawValue: first) else { return nil }

        let language = String(data: payload.subdata(in: 1..<4), encoding: .isoLatin1) ?? "und"
        let (descriptionData, textData) = encoding.splitAtTerminator(Data(payload.dropFirst(4)))
        return (language, encoding.decode(descriptionData), encoding.decode(textData))
    }

    /// Decodes `APIC`: encoding, MIME type, picture kind, description, image bytes.
    static func decodePicture(_ payload: Data) -> AttachedPicture? {
        guard let first = payload.first,
              let encoding = ID3TextEncoding(rawValue: first) else { return nil }

        // The MIME type is always Latin-1 and null-terminated, whatever the
        // encoding byte says about the description.
        let afterEncoding = Data(payload.dropFirst())
        let (mimeData, afterMIME) = ID3TextEncoding.latin1.splitAtTerminator(afterEncoding)
        guard let kindByte = afterMIME.first else { return nil }

        let (descriptionData, imageData) = encoding.splitAtTerminator(Data(afterMIME.dropFirst()))
        guard !imageData.isEmpty else { return nil }

        let mimeType = ID3TextEncoding.latin1.decode(mimeData)
        return AttachedPicture(kind: AttachedPicture.Kind(rawValue: UInt32(kindByte)) ?? .other,
                       mimeType: mimeType.isEmpty ? nil : mimeType,
                       description: encoding.decode(descriptionData),
                       data: imageData)
    }
}
