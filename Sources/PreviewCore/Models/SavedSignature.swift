import Foundation

// MARK: - Saved Signature

/// Locally stored signature image data (PNG) for signing PDFs.
public struct SavedSignature: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var pngData: Data
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, pngData: Data, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.pngData = pngData
        self.createdAt = createdAt
    }
}
