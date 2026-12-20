import Foundation

/// Rules for user-defined workspace and group names. Both share one namespace,
/// so a name in the indicator or switcher always means exactly one thing.
public enum NamePolicy {
    /// The label for windows that belong to no workspace.
    public static let soloName = "Solo"
    /// Built-in labels, including the one Solo replaced.
    public static let reservedNames = [soloName, "Independent"]

    public enum Problem: Equatable, Sendable {
        case reserved, taken

        public var message: String {
            switch self {
            case .reserved: "That name is reserved."
            case .taken: "A workspace or group already has that name."
            }
        }
    }

    /// Nil when the name can be used. An empty name is left to the caller.
    public static func problem(with name: String, existing: [String]) -> Problem? {
        let key = key(name)
        guard !key.isEmpty else { return nil }
        if reservedNames.contains(where: { self.key($0) == key }) { return .reserved }
        if existing.contains(where: { self.key($0) == key }) { return .taken }
        return nil
    }

    /// For generated names (folders, CLI groups): appends a number until the name is free.
    public static func available(_ name: String, existing: [String]) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = base
        var number = 2
        while problem(with: candidate, existing: existing) != nil {
            candidate = "\(base) \(number)"
            number += 1
        }
        return candidate
    }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
