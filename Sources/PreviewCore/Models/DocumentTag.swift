import Foundation

// MARK: - Document Tag

/// Study workflow tag for documents inside a workspace.
public enum DocumentTag: String, CaseIterable, Codable, Sendable, Identifiable {
    case none
    case todo
    case doing
    case done

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: "No Tag"
        case .todo: "Todo"
        case .doing: "Doing"
        case .done: "Done"
        }
    }

    public var symbolName: String {
        switch self {
        case .none: "tag"
        case .todo: "circle"
        case .doing: "circle.lefthalf.filled"
        case .done: "checkmark.circle.fill"
        }
    }

    /// Tagging a file adds ` #todo` to its name. Returns the name without it.
    static func removingSuffix(fromFileName name: String) -> String {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        for tag in allCases where tag != .none {
            let suffix = " #" + tag.rawValue
            guard stem.hasSuffix(suffix), stem.count > suffix.count else { continue }
            return stem.dropLast(suffix.count) + (ext.isEmpty ? "" : "." + ext)
        }
        return name
    }
}
