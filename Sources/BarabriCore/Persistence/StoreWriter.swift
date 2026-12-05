import Foundation

/// Writes the encoded store document to disk. Injected into `JSONFileStore` so a failing disk can be simulated.
public protocol StoreWriter: Sendable {
    func write(_ data: Data, to url: URL) throws
}

/// The production writer: creates the parent directory if needed, then writes the file atomically.
public struct AtomicFileWriter: StoreWriter {
    public init() {}

    public func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }
}
