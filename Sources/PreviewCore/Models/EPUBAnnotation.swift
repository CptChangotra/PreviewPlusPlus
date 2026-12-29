import AppKit
import Foundation

public enum EPUBAnnotationKind: String, Codable, CaseIterable, Sendable {
    case highlight
    case underline
    case strikeOut
    case note
    /// Marks the start of a paragraph to come back to. Nothing is drawn on the page.
    case bookmark

    public var displayName: String {
        switch self {
        case .highlight: "Highlight"
        case .underline: "Underline"
        case .strikeOut: "Strikethrough"
        case .note: "Note"
        case .bookmark: "Bookmark"
        }
    }

    public var symbolName: String {
        switch self {
        case .highlight: "highlighter"
        case .underline: "underline"
        case .strikeOut: "strikethrough"
        case .note: "note.text"
        case .bookmark: "bookmark.fill"
        }
    }

    public var usesFixedInkColor: Bool {
        self == .underline || self == .strikeOut || self == .bookmark
    }
}

public enum EPUBAnnotationColor: String, Codable, CaseIterable, Sendable, Identifiable {
    case yellow
    case green
    case blue
    case pink

    public var id: String { rawValue }
    public var displayName: String { rawValue.capitalized }

    public var highlightBackgroundRGBA: String {
        switch self {
        case .yellow: "rgba(255, 224, 66, 0.44)"
        case .green: "rgba(104, 214, 125, 0.36)"
        case .blue: "rgba(96, 178, 250, 0.36)"
        case .pink: "rgba(244, 130, 170, 0.38)"
        }
    }

    public var solidHex: String {
        switch self {
        case .yellow: "#E5B800"
        case .green: "#2EA84A"
        case .blue: "#2B7DE9"
        case .pink: "#E04882"
        }
    }

    public var solidNSColor: NSColor {
        switch self {
        case .yellow: NSColor(calibratedRed: 0.96, green: 0.82, blue: 0.16, alpha: 0.96)
        case .green: NSColor(calibratedRed: 0.25, green: 0.76, blue: 0.40, alpha: 0.96)
        case .blue: NSColor(calibratedRed: 0.22, green: 0.58, blue: 0.96, alpha: 0.96)
        case .pink: NSColor(calibratedRed: 0.92, green: 0.34, blue: 0.56, alpha: 0.96)
        }
    }
}

/// Anchored text markup or note stored per EPUB file in SQLite (reflow-safe CFI range + quote fallback).
public struct EPUBAnnotation: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var filePath: String
    public let chapterIndex: Int
    public let startCFI: String
    public let endCFI: String
    public let quotedText: String
    public let kind: EPUBAnnotationKind
    public var color: EPUBAnnotationColor
    public var noteText: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        filePath: String,
        chapterIndex: Int,
        startCFI: String,
        endCFI: String,
        quotedText: String,
        kind: EPUBAnnotationKind,
        color: EPUBAnnotationColor = .yellow,
        noteText: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.filePath = filePath
        self.chapterIndex = chapterIndex
        self.startCFI = startCFI
        self.endCFI = endCFI
        self.quotedText = quotedText
        self.kind = kind
        self.color = color
        self.noteText = noteText
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var displayExcerpt: String {
        if let note = noteText?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            let cleanQuote = quotedText.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleanQuote.isEmpty ? note : "\(note)\n“\(cleanQuote)”"
        }
        let cleanQuote = quotedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanQuote.isEmpty ? kind.displayName : cleanQuote
    }
}
