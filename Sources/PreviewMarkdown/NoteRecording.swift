import Foundation

/// A sound file embedded in a note.
public struct NoteRecording: Equatable, Sendable {
    public let target: String
    public let isWikilink: Bool
    public let source: String
    public let range: NSRange

    public static func all(in markdown: String) -> [NoteRecording] {
        MarkdownFileEmbed.parse(markdown).filter { $0.kind == .audio }.map {
            NoteRecording(target: $0.target, isWikilink: $0.isWikilink, source: $0.source, range: $0.range)
        }
    }
}
