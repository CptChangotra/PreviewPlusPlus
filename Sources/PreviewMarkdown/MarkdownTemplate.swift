import Foundation

/// Fills in a template the way Obsidian does: `{{title}}`, `{{date}}`, `{{time}}` and `{{date:YYYY-MM-DD}}`.
public enum MarkdownTemplate {
    private static let field = try! NSRegularExpression(pattern: #"\{\{\s*(title|date|time)\s*(?::([^{}\n]+))?\}\}"#, options: .caseInsensitive)

    public static func fill(_ template: String, title: String, date: Date = Date(), dateFormat: String = "YYYY-MM-DD") -> String {
        let source = template as NSString
        let result = NSMutableString(string: template)
        for match in field.matches(in: template, range: NSRange(location: 0, length: source.length)).reversed() {
            let format = match.range(at: 2).location == NSNotFound ? nil : source.substring(with: match.range(at: 2))
            let value = switch source.substring(with: match.range(at: 1)).lowercased() {
            case "title": title
            case "time": string(from: date, format: format ?? "HH:mm")
            default: string(from: date, format: format ?? dateFormat)
            }
            result.replaceCharacters(in: match.range, with: value)
        }
        return result as String
    }

    /// The day as `1st`, which `DateFormatter` cannot write.
    private static let ordinalDay = ""

    /// Longest first, because `MM` also begins with `M`.
    private static let units: [(name: String, pattern: String)] = [
        ("YYYY", "yyyy"), ("GGGG", "YYYY"), ("gggg", "YYYY"), ("MMMM", "LLLL"), ("dddd", "EEEE"), ("MMM", "LLL"), ("DDDD", "DDD"), ("DDD", "D"), ("ddd", "EEE"),
        ("Do", ordinalDay), ("YY", "yy"), ("MM", "MM"), ("DD", "dd"), ("WW", "ww"), ("ww", "ww"), ("HH", "HH"), ("hh", "hh"), ("mm", "mm"), ("ss", "ss"),
        ("M", "M"), ("D", "d"), ("W", "w"), ("w", "w"), ("H", "H"), ("h", "h"), ("m", "m"), ("s", "s"), ("A", "a"), ("a", "a")
    ]

    /// Formats are written as in Obsidian, where `YYYY-MM-DD` is a day and `[text]` stays as it is.
    /// `DateFormatter` reads the same letters differently: its `DD` is the day of the year.
    public static func string(from date: Date, format: String, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        formatter.calendar = calendar
        var result = "", rest = format[...]
        while let first = rest.first {
            if first == "[", let end = rest.firstIndex(of: "]") {
                result += rest[rest.index(after: rest.startIndex)..<end]
                rest = rest[rest.index(after: end)...]
            } else if let unit = units.first(where: { rest.hasPrefix($0.name) }) {
                defer { rest = rest.dropFirst(unit.name.count) }
                if unit.pattern == ordinalDay {
                    let ordinal = NumberFormatter()
                    ordinal.locale = locale
                    ordinal.numberStyle = .ordinal
                    let day = calendar.component(.day, from: date)
                    result += ordinal.string(from: day as NSNumber) ?? String(day)
                    continue
                }
                // Numbers are the same everywhere, names of days and months are in the user's language.
                formatter.locale = unit.name.count > 2 && "Md".contains(first) ? locale : Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = unit.pattern
                let value = formatter.string(from: date)
                result += unit.name == "a" ? value.lowercased() : value
            } else {
                result.append(first)
                rest = rest.dropFirst()
            }
        }
        return result
    }
}
