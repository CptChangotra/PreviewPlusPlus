import Foundation

/// Something said in a recording, and when, in seconds from its start.
public struct TranscriptPassage: Equatable, Sendable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// The transcript under a recording in a note: a folded callout with a time before each paragraph.
/// Plain Markdown, so a coding agent in the terminal reads it like the rest of the note.
public enum RecordingTranscript {
    static let title = "> [!quote]- Transcript"

    public static func callout(_ passages: [TranscriptPassage]) -> String {
        let blocks = paragraphs(passages).map { "> **\(time($0.start))** \(escaped($0.text))" }
        return ([title] + [blocks.joined(separator: "\n>\n")]).joined(separator: "\n")
    }

    /// A recording at the end of a note, on lines of its own.
    public static func appending(_ embed: String, to note: String) -> String {
        let text = note.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        return (text.isEmpty ? "" : text + "\n\n") + embed + "\n"
    }

    /// Puts the transcript under its recording, in place of an earlier one. At the end if the recording is gone from the note.
    public static func inserting(_ callout: String, under embed: String, in note: String) -> String {
        let text = note as NSString
        let found = text.range(of: embed)
        guard found.location != NSNotFound else { return appending(callout, to: note) }
        let line = text.lineRange(for: found)
        let old = existing(after: line.upperBound, in: text)
        let before = text.substring(to: line.upperBound)
        let after = text.substring(from: old?.upperBound ?? line.upperBound)
        let rest = String(after.drop(while: \.isNewline))
        return before + (before.hasSuffix("\n") ? "\n" : "\n\n") + callout + "\n" + (rest.isEmpty ? "" : "\n" + rest)
    }

    public static func hasTranscript(under embed: NSRange, in note: String) -> Bool {
        let text = note as NSString
        return existing(after: text.lineRange(for: embed).upperBound, in: text) != nil
    }

    private static func existing(after location: Int, in text: NSString) -> NSRange? {
        var position = location, start: Int?
        while position < text.length {
            let line = text.lineRange(for: NSRange(location: position, length: 0))
            let words = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            if start == nil {
                if words == title { start = position } else if !words.isEmpty { return nil }
            } else if !words.hasPrefix(">") {
                break
            }
            position = line.upperBound
        }
        return start.map { NSRange(location: $0, length: position - $0) }
    }

    /// A pause ends a paragraph once it has some length. One that goes on ends after a minute, at the end of a sentence.
    static func paragraphs(_ passages: [TranscriptPassage]) -> [TranscriptPassage] {
        var result: [TranscriptPassage] = []
        for passage in passages {
            let text = passage.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !text.isEmpty else { continue }
            if let last = result.last {
                let pause = passage.start - last.end, length = last.end - last.start
                let endsSentence = last.text.last.map { ".?!。？！".contains($0) } ?? false
                let breaks = pause >= 4 || (pause >= 1 && length >= 25) || (length >= 60 && endsSentence) || length >= 120
                if !breaks {
                    result[result.count - 1] = TranscriptPassage(start: last.start, end: passage.end, text: last.text + " " + text)
                    continue
                }
            }
            result.append(TranscriptPassage(start: passage.start, end: passage.end, text: text))
        }
        return result
    }

    public static func time(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let short = String(format: "%d:%02d", total / 60 % 60, total % 60)
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) : short
    }

    /// "$5 to $10" is money here, not a formula.
    private static func escaped(_ text: String) -> String {
        text.reduce(into: "") { result, character in
            if #"$*_`[<\"#.contains(character) { result.append("\\") }
            result.append(character)
        }
    }
}
