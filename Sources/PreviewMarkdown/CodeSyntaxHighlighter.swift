import AppKit
import Foundation

public enum CodeTokenKind: String, Sendable, CaseIterable {
    case comment
    case string
    case keyword
    case function
    case type
    case number
    case property
    case operatorToken
    case punctuation
}

public struct CodeToken: Sendable, Equatable {
    public let kind: CodeTokenKind
    public let range: NSRange

    public init(kind: CodeTokenKind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

/// Shared code tokenizer and Ayu Mirage styling.
public enum CodeSyntaxHighlighter {
    public static let htmlCSS: String = """
        pre {
            background: color-mix(in srgb, CanvasText 6%, transparent);
            color: \(MarkdownPalette.code(nil).css);
            border-radius: 8px;
            padding: 16px 18px;
            font-size: 0.875em;
            overflow-x: auto;
            margin: 1.25em 0;
        }
        pre code {
            background: transparent;
            color: inherit;
            padding: 0;
            font-size: 1em;
            line-height: 1.5;
        }
        .code-comment { font-style: italic; }
        .code-keyword { font-weight: 600; }
        \(CodeTokenKind.allCases.map { ".\(cssClass(for: $0)) { color: \(MarkdownPalette.code($0).css); }" }.joined(separator: "\n"))
        .code-block {
            position: relative;
            margin: 1.25em 0;
        }
        .code-block > pre {
            margin: 0;
        }
        .code-language {
            position: absolute;
            top: 11px;
            right: 42px;
            height: 28px;
            display: flex;
            align-items: center;
            font: 500 11.5px/1 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
            letter-spacing: 0.03em;
            color: var(--muted);
            user-select: none;
            pointer-events: none;
        }
        .copy-code {
            appearance: none;
            position: absolute;
            top: 11px;
            right: 8px;
            display: grid;
            place-items: center;
            width: 28px;
            height: 28px;
            padding: 0;
            border: none;
            border-radius: 6px;
            background: transparent;
            color: var(--muted);
            cursor: pointer;
        }
        .copy-code-icon {
            width: 16px;
            height: 18px;
            fill: none;
            stroke: currentColor;
            stroke-linecap: round;
            stroke-linejoin: round;
            stroke-width: 1.1;
            pointer-events: none;
        }
        .copy-code-label {
            position: absolute;
            width: 1px;
            height: 1px;
            overflow: hidden;
            clip-path: inset(50%);
            white-space: nowrap;
        }
        .copy-code:hover, .copy-code:focus-visible {
            color: var(--text);
            background: var(--code-bg);
        }
        .copy-code:active { background: var(--border); }
        .copy-code:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
        @media (prefers-contrast: more) {
            .copy-code, .code-language { color: CanvasText; }
        }
        @media print {
            .copy-code, .code-language { display: none; }
        }
        """

    /// Adapts to the drawing appearance.
    public static func markdownColor(for kind: CodeTokenKind?) -> NSColor {
        MarkdownPalette.code(kind).color
    }

    public static func nsColor(for kind: CodeTokenKind?, isDarkAppearance: Bool) -> NSColor {
        MarkdownPalette.code(kind).resolved(isDark: isDarkAppearance)
    }

    public static func codeBlockBackgroundNSColor(isDarkAppearance: Bool) -> NSColor {
        isDarkAppearance
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.045)
            : hexColor(0x1F2430).withAlphaComponent(0.06)
    }

    private static func hexColor(_ hex: UInt32) -> NSColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    // MARK: - Tokenization

    private static let strings = #""""[\s\S]*?"""|'''[\s\S]*?'''|"(?:\\.|[^"\\])*"|`(?:\\.|[^`\\])*`"#

    /// An apostrophe often isn't a quotation mark: `don't`, `1'000`, and `&'a str` in Rust.
    private static func quotePattern(for language: String, isMarkup: Bool) -> String {
        // In markup only the value of an attribute is quoted.
        if isMarkup { return #"(?<==\s{0,3})(?:"[^"]*"|'[^']*')"# }
        switch language {
        case "rust": return strings + #"|'(?:\\[^'\n]+|[^'\\\n])'"#
        case "shell", "sql": return strings + #"|(?<![A-Za-z0-9_])'[^']*'"#
        case "python": return strings + #"|(?<![0-9])'(?:\\.|[^'\\\n])*'"#
        default: return strings + #"|(?<![A-Za-z0-9_])'(?:\\.|[^'\\\n])*'"#
        }
    }

    public static func tokenize(_ code: String, language: String) -> [CodeToken] {
        let ns = code as NSString
        let length = ns.length
        guard length > 0, length <= 120_000 else { return [] }

        let normalizedLang = normalizeLanguage(language)
        let profile = LanguageProfile.profile(for: normalizedLang)

        let lineCommentPart: String = switch profile.commentStyle {
        case .hashOnly where normalizedLang == "shell" || normalizedLang == "yaml":
            #"(?<![^\s;&|()])#[^\n]*"# // Not in `${#list}` or `page#top`.
        case .hashOnly:
            #"#[^\n]*"#
        case .slashAndHash:
            #"(?:(?<!:)//|#)[^\n]*"#
        case .doubleDash:
            #"(?:--|//)[^\n]*"#
        case .slashOnly:
            #"(?<!:)//[^\n]*"# // Not in `url(http://…)`.
        case .htmlTag:
            #"<!--[\s\S]*?-->"#
        }

        let tagPart = profile.isMarkup
            ? #"</?[A-Za-z][A-Za-z0-9:-]*|\s[A-Za-z_:][A-Za-z0-9_.:-]*(?=\s*=)"#
            : profile.commentStyle == .hashOnly ? "@[A-Za-z_][A-Za-z0-9_]*" : #"(?:@[A-Za-z_][A-Za-z0-9_]*|#[A-Za-z_][A-Za-z0-9_]*)"#

        let numberPart = #"\b(?:0[xXbBoO][0-9A-Fa-f_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)\b"#
        let identPart = #"\b[A-Za-z_][A-Za-z0-9_]*\b"#
        // One at a time in markup, so that `><!--` still starts a comment.
        let operatorPart = profile.isMarkup ? "/?>|[=<!?]" : #"->|=>|===|!==|==|!=|<=|>=|&&|\|\||\.\.\.|\.\.<|[=+\-*/<>!&|^~%?:]+"#
        let punctPart = #"[\{\}\[\]\(\),;.]"#

        let fullPattern = [
            lineCommentPart,
            profile.commentStyle == .hashOnly || profile.isMarkup ? nil : #"\/\*[\s\S]*?\*\/"#,
            quotePattern(for: normalizedLang, isMarkup: profile.isMarkup),
            tagPart,
            numberPart,
            identPart,
            operatorPart,
            punctPart
        ].compactMap { $0 }.joined(separator: "|")

        guard let regex = try? NSRegularExpression(pattern: fullPattern, options: []) else {
            return []
        }

        var tokens: [CodeToken] = []
        let matches = regex.matches(in: code, range: NSRange(location: 0, length: length))

        for match in matches {
            let range = match.range
            let token = ns.substring(with: range)
            if token.isEmpty { continue }

            // 1. Comments
            let isComment = switch profile.commentStyle {
            case .htmlTag: token.hasPrefix("<!--")
            case .hashOnly: false
            case .doubleDash: token.hasPrefix("--") || token.hasPrefix("//") || token.hasPrefix("/*")
            case .slashOnly, .slashAndHash: token.hasPrefix("//") || token.hasPrefix("/*")
            }
            if isComment {
                tokens.append(CodeToken(kind: .comment, range: range))
                continue
            }
            if token.hasPrefix("#") {
                if profile.commentStyle == .hashOnly || profile.commentStyle == .slashAndHash {
                    tokens.append(CodeToken(kind: .comment, range: range))
                } else {
                    tokens.append(CodeToken(kind: .keyword, range: range))
                }
                continue
            }

            // 2. Strings (and JSON property keys)
            if token.hasPrefix("\"") || token.hasPrefix("'") || token.hasPrefix("`") {
                if normalizedLang == "json", followedByColon(in: ns, after: NSMaxRange(range)) {
                    tokens.append(CodeToken(kind: .property, range: range))
                } else {
                    tokens.append(CodeToken(kind: .string, range: range))
                }
                continue
            }

            // 3. Decorators / Markup tags
            if token.hasPrefix("@") {
                tokens.append(CodeToken(kind: .property, range: range))
                continue
            }
            if profile.isMarkup && (token.hasPrefix("<") || token.first?.isWhitespace == true) {
                let leadingSpaces = token.prefix { $0.isWhitespace }.count
                let adjusted = NSRange(location: range.location + leadingSpaces, length: range.length - leadingSpaces)
                if adjusted.length > 0 {
                    tokens.append(CodeToken(kind: token.hasPrefix("<") ? .property : .function, range: adjusted))
                }
                continue
            }

            // 4. Numbers
            if let firstScalar = token.unicodeScalars.first, CharacterSet.decimalDigits.contains(firstScalar) {
                tokens.append(CodeToken(kind: .number, range: range))
                continue
            }

            // 5. Operators & Punctuation
            if let firstChar = token.first, "{}[](),;.".contains(firstChar), token.count == 1 {
                tokens.append(CodeToken(kind: .punctuation, range: range))
                continue
            }
            if !isIdentifierStart(token.first) {
                tokens.append(CodeToken(kind: .operatorToken, range: range))
                continue
            }

            // 6. Identifiers, Keywords, Literals, Functions, Types, Properties
            if profile.booleanOrNullLiterals.contains(token) {
                tokens.append(CodeToken(kind: .number, range: range))
            } else if profile.keywords.contains(token) {
                tokens.append(CodeToken(kind: .keyword, range: range))
            } else if profile.builtinTypes.contains(token) {
                tokens.append(CodeToken(kind: .type, range: range))
            } else if (normalizedLang == "yaml" || normalizedLang == "toml") && followedByColonOrEquals(in: ns, after: NSMaxRange(range)) {
                tokens.append(CodeToken(kind: .property, range: range))
            } else if followedByOpenParen(in: ns, after: NSMaxRange(range)) {
                tokens.append(CodeToken(kind: .function, range: range))
            } else if precededByDot(in: ns, before: range.location) {
                tokens.append(CodeToken(kind: .property, range: range))
            } else if let first = token.first, first.isUppercase, token.contains(where: \.isLowercase) {
                tokens.append(CodeToken(kind: .type, range: range))
            }
        }

        return tokens
    }

    public static func renderHTML(_ code: String, language: String) -> String {
        let tokens = tokenize(code, language: language)
        guard !tokens.isEmpty else { return escapeHTML(code) }

        let ns = code as NSString
        var output = ""
        output.reserveCapacity(code.utf8.count * 2)
        var cursor = 0

        for token in tokens {
            guard token.range.location >= cursor, NSMaxRange(token.range) <= ns.length else { continue }
            if token.range.location > cursor {
                output.append(escapeHTML(ns.substring(with: NSRange(location: cursor, length: token.range.location - cursor))))
            }
            let lexeme = escapeHTML(ns.substring(with: token.range))
            output.append("<span class=\"\(cssClass(for: token.kind))\">\(lexeme)</span>")
            cursor = NSMaxRange(token.range)
        }
        if cursor < ns.length {
            output.append(escapeHTML(ns.substring(from: cursor)))
        }
        return output
    }

    private static func cssClass(for kind: CodeTokenKind) -> String {
        switch kind {
        case .comment: "code-comment"
        case .string: "code-string"
        case .keyword: "code-keyword"
        case .function: "code-function"
        case .type: "code-type"
        case .number: "code-number"
        case .property: "code-property"
        case .operatorToken: "code-operator"
        case .punctuation: "code-punctuation"
        }
    }

    private static func escapeHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Context Lookarounds

    private static func isIdentifierStart(_ ch: Character?) -> Bool {
        guard let ch else { return false }
        return ch.isLetter || ch == "_"
    }

    private static func followedByOpenParen(in ns: NSString, after index: Int) -> Bool {
        var i = index
        while i < ns.length {
            let c = ns.character(at: i)
            if c == 32 || c == 9 { // space or tab
                i += 1
                continue
            }
            return c == 40 // '('
        }
        return false
    }

    private static func followedByColon(in ns: NSString, after index: Int) -> Bool {
        var i = index
        while i < ns.length {
            let c = ns.character(at: i)
            if c == 32 || c == 9 {
                i += 1
                continue
            }
            return c == 58 // ':'
        }
        return false
    }

    private static func followedByColonOrEquals(in ns: NSString, after index: Int) -> Bool {
        var i = index
        while i < ns.length {
            let c = ns.character(at: i)
            if c == 32 || c == 9 {
                i += 1
                continue
            }
            return c == 58 || c == 61 // ':' or '='
        }
        return false
    }

    private static func precededByDot(in ns: NSString, before index: Int) -> Bool {
        guard index > 0 else { return false }
        return ns.character(at: index - 1) == 46 // '.'
    }

    // MARK: - Language Profiles

    private enum CommentStyle {
        case slashOnly
        case hashOnly
        case slashAndHash
        case doubleDash
        case htmlTag
    }

    private struct LanguageProfile {
        let commentStyle: CommentStyle
        let isMarkup: Bool
        let keywords: Set<String>
        let builtinTypes: Set<String>
        let booleanOrNullLiterals: Set<String>

        static func profile(for lang: String) -> LanguageProfile {
            switch lang {
            case "swift":
                return LanguageProfile(
                    commentStyle: .slashOnly,
                    isMarkup: false,
                    keywords: [
                        "actor", "as", "async", "await", "break", "case", "catch", "class", "continue",
                        "default", "defer", "deinit", "do", "else", "enum", "extension", "fallthrough",
                        "fileprivate", "final", "for", "func", "guard", "if", "import", "in", "init",
                        "inout", "internal", "is", "lazy", "let", "mutating", "nonisolated", "open",
                        "override", "private", "protocol", "public", "repeat", "required", "rethrows",
                        "return", "self", "Self", "sending", "some", "any", "static", "struct",
                        "subscript", "super", "switch", "throw", "throws", "try", "typealias", "unowned",
                        "var", "weak", "where", "while", "yield"
                    ],
                    builtinTypes: ["Int", "Double", "Float", "Bool", "String", "Character", "Array", "Dictionary", "Set", "URL", "Data", "Date", "UUID", "Void", "Never", "Error", "Task", "Result", "Optional"],
                    booleanOrNullLiterals: ["true", "false", "nil"]
                )
            case "python":
                return LanguageProfile(
                    commentStyle: .hashOnly,
                    isMarkup: false,
                    keywords: [
                        "and", "as", "assert", "async", "await", "break", "class", "continue", "def",
                        "del", "elif", "else", "except", "finally", "for", "from", "global", "if",
                        "import", "in", "is", "lambda", "match", "case", "nonlocal", "not", "or",
                        "pass", "raise", "return", "self", "try", "while", "with", "yield"
                    ],
                    builtinTypes: ["int", "float", "str", "bool", "list", "dict", "set", "tuple", "bytes", "object", "Exception"],
                    booleanOrNullLiterals: ["True", "False", "None"]
                )
            case "javascript", "typescript":
                return LanguageProfile(
                    commentStyle: .slashOnly,
                    isMarkup: false,
                    keywords: [
                        "as", "async", "await", "break", "case", "catch", "class", "const", "continue",
                        "debugger", "default", "delete", "do", "else", "enum", "export", "extends",
                        "finally", "for", "from", "function", "if", "implements", "import", "in",
                        "instanceof", "interface", "keyof", "let", "new", "of", "package", "private",
                        "protected", "public", "readonly", "return", "static", "super", "switch",
                        "this", "throw", "try", "type", "typeof", "var", "void", "while", "with", "yield"
                    ],
                    builtinTypes: ["string", "number", "boolean", "object", "unknown", "never", "any", "Promise", "Array", "Record", "Map", "Set", "Date", "Error"],
                    booleanOrNullLiterals: ["true", "false", "null", "undefined", "NaN", "Infinity"]
                )
            case "rust":
                return LanguageProfile(
                    commentStyle: .slashOnly,
                    isMarkup: false,
                    keywords: [
                        "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else",
                        "enum", "extern", "fn", "for", "if", "impl", "in", "let", "loop", "match",
                        "mod", "move", "mut", "pub", "ref", "return", "self", "Self", "static",
                        "struct", "super", "trait", "type", "unsafe", "use", "where", "while"
                    ],
                    builtinTypes: ["bool", "char", "str", "String", "Vec", "Option", "Result", "Box", "Rc", "Arc", "i8", "i16", "i32", "i64", "isize", "u8", "u16", "u32", "u64", "usize", "f32", "f64"],
                    booleanOrNullLiterals: ["true", "false", "Some", "None", "Ok", "Err"]
                )
            case "go":
                return LanguageProfile(
                    commentStyle: .slashOnly,
                    isMarkup: false,
                    keywords: [
                        "break", "case", "chan", "const", "continue", "default", "defer", "else",
                        "fallthrough", "for", "func", "go", "goto", "if", "import", "interface",
                        "map", "package", "range", "return", "select", "struct", "switch", "type", "var"
                    ],
                    builtinTypes: ["bool", "byte", "rune", "string", "int", "int8", "int16", "int32", "int64", "uint", "uint8", "uint16", "uint32", "uint64", "uintptr", "float32", "float64", "error", "any"],
                    booleanOrNullLiterals: ["true", "false", "nil", "iota"]
                )
            case "c", "java", "kotlin":
                return LanguageProfile(
                    commentStyle: .slashOnly,
                    isMarkup: false,
                    keywords: [
                        "abstract", "as", "auto", "break", "case", "catch", "class", "companion", "const",
                        "continue", "data", "default", "do", "else", "enum", "explicit", "extends",
                        "extern", "final", "finally", "for", "fun", "goto", "if", "implements",
                        "import", "in", "inline", "interface", "is", "namespace", "new", "noexcept",
                        "object", "operator", "override", "package", "private", "protected", "public",
                        "return", "sealed", "sizeof", "static", "struct", "super", "suspend", "switch",
                        "template", "this", "throw", "throws", "try", "typedef", "typename", "using",
                        "val", "var", "virtual", "void", "volatile", "when", "while"
                    ],
                    builtinTypes: ["bool", "boolean", "byte", "char", "double", "float", "int", "long", "short", "unsigned", "size_t", "String", "List", "Map", "Set", "Int", "Boolean"],
                    booleanOrNullLiterals: ["true", "false", "null", "nullptr", "NULL"]
                )
            case "shell":
                return LanguageProfile(
                    commentStyle: .hashOnly,
                    isMarkup: false,
                    keywords: [
                        "alias", "case", "declare", "do", "done", "elif", "else", "esac", "export",
                        "fi", "for", "function", "if", "in", "local", "readonly", "return", "select",
                        "set", "source", "then", "time", "unset", "until", "while"
                    ],
                    builtinTypes: ["echo", "printf", "cd", "pwd", "ls", "grep", "rg", "sed", "awk", "find", "curl", "git", "swift", "xcodebuild"],
                    booleanOrNullLiterals: ["true", "false"]
                )
            case "sql":
                return LanguageProfile(
                    commentStyle: .doubleDash,
                    isMarkup: false,
                    keywords: [
                        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE",
                        "CREATE", "TABLE", "INDEX", "DROP", "ALTER", "JOIN", "INNER", "LEFT", "RIGHT",
                        "ON", "AS", "AND", "OR", "NOT", "IN", "IS", "ORDER", "BY", "GROUP", "HAVING",
                        "LIMIT", "OFFSET", "DISTINCT", "COUNT", "PRIMARY", "KEY", "FOREIGN", "REFERENCES",
                        "select", "from", "where", "insert", "into", "values", "update", "set", "delete",
                        "create", "table", "index", "drop", "alter", "join", "inner", "left", "right",
                        "on", "as", "and", "or", "not", "in", "is", "order", "by", "group", "having",
                        "limit", "offset", "distinct", "count", "primary", "key"
                    ],
                    builtinTypes: ["INT", "INTEGER", "TEXT", "REAL", "BLOB", "VARCHAR", "BOOLEAN", "TIMESTAMP"],
                    booleanOrNullLiterals: ["TRUE", "FALSE", "NULL", "true", "false", "null"]
                )
            case "json":
                return LanguageProfile(
                    commentStyle: .slashOnly,
                    isMarkup: false,
                    keywords: [],
                    builtinTypes: [],
                    booleanOrNullLiterals: ["true", "false", "null"]
                )
            case "yaml", "toml":
                return LanguageProfile(
                    commentStyle: .hashOnly,
                    isMarkup: false,
                    keywords: [],
                    builtinTypes: [],
                    booleanOrNullLiterals: ["true", "false", "null", "yes", "no"]
                )
            case "html", "xml":
                return LanguageProfile(
                    commentStyle: .htmlTag,
                    isMarkup: true,
                    keywords: [],
                    builtinTypes: [],
                    booleanOrNullLiterals: []
                )
            case "css":
                return LanguageProfile(commentStyle: .slashOnly, isMarkup: false, keywords: [], builtinTypes: [], booleanOrNullLiterals: [])
            default:
                return LanguageProfile(
                    commentStyle: ["lua", "haskell", "hs"].contains(lang) ? .doubleDash : .slashAndHash,
                    isMarkup: false,
                    keywords: [
                        "as", "async", "await", "break", "case", "catch", "class", "const", "continue",
                        "def", "default", "do", "else", "enum", "export", "extends", "finally", "fn",
                        "for", "from", "func", "function", "if", "impl", "import", "in", "interface",
                        "let", "match", "new", "not", "or", "private", "public", "return", "self",
                        "static", "struct", "super", "switch", "this", "throw", "try", "type", "use",
                        "var", "void", "where", "while", "with", "yield"
                    ],
                    builtinTypes: ["String", "Int", "Float", "Double", "Bool", "Array", "Map", "Set", "Object"],
                    booleanOrNullLiterals: ["true", "false", "True", "False", "nil", "null", "None", "undefined"]
                )
            }
        }
    }

    private static func normalizeLanguage(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "py", "python": "python"
        case "js", "javascript", "jsx", "mjs", "cjs": "javascript"
        case "ts", "typescript", "tsx": "typescript"
        case "rs", "rust": "rust"
        case "go", "golang": "go"
        case "c", "h", "cpp", "cc", "cxx", "hpp", "m", "mm", "objc": "c"
        case "java": "java"
        case "kt", "kts", "kotlin": "kotlin"
        case "sh", "bash", "zsh", "shell", "fish": "shell"
        case "yml", "yaml": "yaml"
        case "toml": "toml"
        case "json", "jsonc": "json"
        case "html", "htm": "html"
        case "xml", "svg": "xml"
        case "css", "scss", "less": "css"
        case "sql", "sqlite", "postgres", "postgresql": "sql"
        case "swift": "swift"
        default: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }
}
