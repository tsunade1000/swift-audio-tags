import Foundation

/// An image embedded in an audio file.
///
/// Named after the ID3 `APIC` frame — "attached picture" — which also avoids
/// colliding with the several `Picture` types Apple's frameworks define.
public struct AttachedPicture: Sendable, Equatable {

    /// The role of an embedded image, using the numbering shared by the FLAC
    /// `PICTURE` block and the ID3v2 `APIC` frame.
    public enum Kind: UInt32, Sendable, CaseIterable {
        case other = 0
        case fileIcon = 1
        case otherFileIcon = 2
        case frontCover = 3
        case backCover = 4
        case leafletPage = 5
        case media = 6
        case leadArtist = 7
        case artist = 8
        case conductor = 9
        case band = 10
        case composer = 11
        case lyricist = 12
        case recordingLocation = 13
        case duringRecording = 14
        case duringPerformance = 15
        case screenCapture = 16
        case brightColouredFish = 17
        case illustration = 18
        case bandLogo = 19
        case publisherLogo = 20
    }

    public var kind: Kind
    public var mimeType: String
    public var description: String
    public var data: Data

    /// Pixel dimensions as declared by the container.
    ///
    /// FLAC's `PICTURE` block carries these alongside the image; ID3's `APIC`
    /// does not. They are kept so a FLAC file survives a read/write cycle
    /// unchanged. `0` means "not declared" — decoders read the real dimensions
    /// from the image itself.
    public var width: Int
    public var height: Int
    public var colorDepth: Int
    /// Palette size for indexed images; `0` for everything else.
    public var colorCount: Int

    public init(kind: Kind = .frontCover,
                mimeType: String? = nil,
                description: String = "",
                data: Data,
                width: Int = 0,
                height: Int = 0,
                colorDepth: Int = 0,
                colorCount: Int = 0) {
        self.kind = kind
        self.mimeType = mimeType ?? AttachedPicture.detectMIMEType(of: data)
        self.description = description
        self.data = data
        self.width = width
        self.height = height
        self.colorDepth = colorDepth
        self.colorCount = colorCount
    }

    /// Infers a MIME type from the leading magic bytes.
    ///
    /// Files in the wild routinely declare `image/jpg`, an empty string, or
    /// nothing at all, so the bytes are more trustworthy than the declaration.
    public static func detectMIMEType(of data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        guard bytes.count >= 4 else { return "application/octet-stream" }

        if bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
            return "image/png"
        }
        if bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
            return "image/jpeg"
        }
        if bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46 {
            return "image/gif"
        }
        if bytes.count >= 12,
           bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return "image/webp"
        }
        return "application/octet-stream"
    }
}
