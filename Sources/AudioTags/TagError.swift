import Foundation

/// Errors raised while reading or writing tags.
public enum TagError: Error, Equatable, CustomStringConvertible {

    /// The file could not be opened or read.
    case unreadableFile(URL)
    /// The file is shorter than the structure it declares.
    case truncated(String)
    /// The container is not one this package understands.
    case unsupportedFormat(String)
    /// A structure was present but malformed.
    case malformed(String)
    /// The file could not be replaced on disk.
    case writeFailed(URL, String)

    public var description: String {
        switch self {
        case .unreadableFile(let url):
            return "Cannot read \(url.lastPathComponent)"
        case .truncated(let detail):
            return "Truncated data: \(detail)"
        case .unsupportedFormat(let detail):
            return "Unsupported format: \(detail)"
        case .malformed(let detail):
            return "Malformed data: \(detail)"
        case .writeFailed(let url, let detail):
            return "Cannot write \(url.lastPathComponent): \(detail)"
        }
    }
}

extension TagError: LocalizedError {
    public var errorDescription: String? { description }
}
