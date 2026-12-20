import Foundation

/// A chat site the Ask button can open. The app only opens its page and never reads from or types into it.
public enum AskProvider: String, CaseIterable, Sendable, Identifiable {
    case chatGPT = "chatgpt"
    case claude
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        case .gemini: "Gemini"
        }
    }

    /// Never carries document text: a URL reaches the site before the student chooses to send anything.
    public var url: URL {
        switch self {
        case .chatGPT: URL(string: "https://chatgpt.com/")!
        case .claude: URL(string: "https://claude.ai/new")!
        case .gemini: URL(string: "https://gemini.google.com/app")!
        }
    }
}

/// What lands on the clipboard: the document's text, where it came from, the part in question, and room to ask.
public struct AskPrompt: Equatable, Sendable {
    /// About 10,000 tokens of English. The smallest free chat window is around 16,000, which also has to hold the answer.
    public static let characterLimit = 40_000

    public let text: String
    /// What was kept, such as "the first 40,000 characters", when the source was too long.
    public let cutDescription: String?
    /// The selection came with its surrounding text.
    public let hasSelection: Bool

    /// How much surrounding text fits beside a selection. `nil` when the selection is long enough to stand alone.
    public static func contextLimit(beside selection: String?, limit: Int = characterLimit) -> Int? {
        let count = selection?.count ?? 0
        return count > limit / 2 ? nil : limit - count
    }

    /// - Parameters:
    ///   - position: where the student is, such as "page 12". Used when nothing is selected.
    ///   - selection: the part the question is about. `excerpt` is then its context.
    /// Returns `nil` when there is nothing to ask about.
    public init?(
        excerpt: String, fileName: String, location: String? = nil, position: String? = nil,
        selection: String? = nil, selectionLocation: String? = nil, limit: Int = characterLimit
    ) {
        var context = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        var location = location
        var selected = selection?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let contextLimit = Self.contextLimit(beside: selected, limit: limit)
        if !selected.isEmpty, contextLimit == nil || context.isEmpty || context == selected {
            context = selected
            location = selectionLocation
            selected = ""
        }
        guard !context.isEmpty else { return nil }
        hasSelection = !selected.isEmpty

        let room = hasSelection ? (contextLimit ?? limit) : limit
        var notice = ""
        if context.index(context.startIndex, offsetBy: room, limitedBy: context.endIndex).map({ $0 < context.endIndex }) ?? false {
            if hasSelection, let match = context.range(of: selected) {
                // Keep the text on both sides of the selection, and all the room when it sits near an end.
                let before = context.distance(from: context.startIndex, to: match.lowerBound)
                let total = context.count
                let start = min(max(0, before - (room - selected.count) / 2), total - room)
                context = String(context.dropFirst(start).prefix(room))
                cutDescription = "the text around it"
                notice = "\n(This is only part of the file.)"
            } else {
                context = String(context.prefix(room))
                let kept = "the first \(room.formatted(.number.locale(Locale(identifier: "en_US")))) characters"
                cutDescription = kept
                notice = "\n(This is only \(kept).)"
            }
        } else {
            cutDescription = nil
        }

        let name = fileName.components(separatedBy: .newlines).joined(separator: " ")
        let source = "From \"\(name)\"" + (location.map { ", \($0)" } ?? "")
        var parts = ["\(source):", "\"\"\"\n\(context)\n\"\"\"\(notice)"]
        if hasSelection {
            let place = selectionLocation.map { ", from \($0)" } ?? ""
            parts.append("I am asking about this part\(place):")
            parts.append("\"\"\"\n\(selected)\n\"\"\"")
        } else if selection?.isEmpty ?? true, let position {
            parts.append("I am on \(position).")
        }
        parts.append("My question: ")
        text = parts.joined(separator: "\n\n")
    }
}
