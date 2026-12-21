import Foundation

struct LaTeXMatch: Equatable, Sendable {
    let command: LaTeXCommand
    /// The English words that led here, when it wasn't the command's own name.
    let phrase: String?
}

/// Finds commands by name, by what people call them, and by a few letters of the name.
enum LaTeXMatcher {
    /// `isExplicit`: the query began with `\` or `/`. Without that it is a plain word among other algebra, so only
    /// clear matches count.
    static func matches(for query: String, isExplicit: Bool, in catalogue: LaTeXCatalogue = .shared) -> [LaTeXMatch] {
        if query.isEmpty { return isExplicit ? everything(in: catalogue) : [] }
        guard isExplicit || query.utf8.count >= 2 else { return [] }
        let isPhrase = query.contains(" ")
        if isPhrase && (!isExplicit || !startsPhrase(query, in: catalogue)) { return [] }

        let lowercased = query.lowercased(), typed = Array(lowercased.utf8)
        var found: [(rank: Rank, match: LaTeXMatch)] = []
        for entry in catalogue.entries {
            var best: (rank: Rank, phrase: String?)?
            func offer(_ bucket: Int, order: Int = 0, phrase: String? = nil) {
                let name = entry.command.name
                let rank = Rank(bucket: bucket, order: order, wrongCase: phrase == nil && !name.hasPrefix(query),
                                commonness: entry.commonness ?? .max, length: name.utf8.count, name: name, variant: entry.variant)
                if best.map({ rank < $0.rank }) ?? true { best = (rank, phrase) }
            }
            let isCommon = entry.commonness != nil
            if !isPhrase {
                if entry.lowercasedName == typed {
                    offer(0)
                } else if entry.lowercasedName.starts(with: typed), isExplicit || typed.count > 2 || isCommon {
                    offer(isCommon ? 3 : 5)
                }
            }
            // Two bare letters are too often just two variables to look them up in the dictionary.
            if isExplicit || typed.count > 2 {
                for phrase in entry.phrases {
                    if phrase.text == lowercased {
                        offer(phrase.isHandWritten ? 1 : 2, order: phrase.order, phrase: phrase.text)
                    } else if phrase.text.hasPrefix(lowercased) {
                        offer(phrase.isHandWritten ? 4 : 6, order: phrase.order, phrase: phrase.text)
                    } else if isExplicit, phrase.text.contains(" " + lowercased) {
                        offer(phrase.isHandWritten ? 7 : 8, order: phrase.order, phrase: phrase.text)
                    }
                }
            }
            if best == nil, isExplicit, !isPhrase, typed.count > 1, let span = span(of: typed, in: entry.lowercasedName) {
                offer(9, order: span)
            }
            if let best { found.append((best.rank, LaTeXMatch(command: entry.command, phrase: best.phrase))) }
        }
        return found.sorted { $0.rank < $1.rank }.map(\.match)
    }

    /// Whether a query with a space can still become something in the dictionary, such as `belongs t`.
    /// After a real command and a space people normally go on with their formula, so `\in S` must not count as English
    /// while `\dot pr` does.
    static func startsPhrase(_ query: String, in catalogue: LaTeXCatalogue = .shared) -> Bool {
        let lowercased = query.lowercased()
        guard let space = query.firstIndex(of: " ") else { return true }
        let isCommand = catalogue.argumentCounts[String(query[..<space])] != nil
        if isCommand, query[space...].dropFirst().count < 2 { return false }
        return catalogue.entries.contains { $0.phrases.contains { ($0.isHandWritten || !isCommand) && $0.text.hasPrefix(lowercased) } }
    }

    private static func everything(in catalogue: LaTeXCatalogue) -> [LaTeXMatch] {
        catalogue.entries.sorted {
            ($0.commonness ?? .max, $0.lowercasedName.lexicographicallyPrecedes($1.lowercasedName) ? 0 : 1, $0.variant)
                < ($1.commonness ?? .max, $1.lowercasedName.lexicographicallyPrecedes($0.lowercasedName) ? 0 : 1, $1.variant)
        }.map { LaTeXMatch(command: $0.command, phrase: nil) }
    }

    /// How many letters of the name it takes to find the typed ones in order, starting at its first letter.
    private static func span(of typed: [UInt8], in name: [UInt8]) -> Int? {
        guard typed.first == name.first else { return nil }
        var index = 0
        for (position, letter) in name.enumerated() where letter == typed[index] {
            index += 1
            if index == typed.count { return position }
        }
        return nil
    }

    private struct Rank: Comparable {
        let bucket: Int, order: Int, wrongCase: Bool, commonness: Int, length: Int, name: String, variant: Int
        static func < (a: Rank, b: Rank) -> Bool {
            if a.bucket != b.bucket { return a.bucket < b.bucket }
            if a.order != b.order { return a.order < b.order }
            if a.wrongCase != b.wrongCase { return b.wrongCase }
            if a.commonness != b.commonness { return a.commonness < b.commonness }
            if a.length != b.length { return a.length < b.length }
            if a.name != b.name { return a.name < b.name }
            return a.variant < b.variant
        }
    }
}
