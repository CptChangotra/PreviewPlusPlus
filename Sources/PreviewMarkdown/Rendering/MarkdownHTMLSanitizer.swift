import Foundation
import PreviewCore

/// Native, regex-free HTML tokenizer and strict allowlist DOM sanitizer for Markdown previews and PDF export.
public enum MarkdownHTMLSanitizer {
    public final class DetailsCounter: @unchecked Sendable {
        private var current = 0
        public init() {}
        public func nextIndex() -> Int {
            defer { current += 1 }
            return current
        }
    }

    public struct HTMLAttribute: Equatable, Sendable {
        public let name: String
        public let value: String?

        public init(name: String, value: String?) {
            self.name = name
            self.value = value
        }
    }

    public enum HTMLToken: Equatable, Sendable {
        case text(String)
        case comment(String)
        case startTag(name: String, raw: String, attributes: [HTMLAttribute], selfClosing: Bool)
        case endTag(name: String, raw: String)
    }

    // MARK: - Element Allowlists & Policies

    public static let allowedTags: Set<String> = [
        // Structure
        "div", "span", "p", "br", "hr", "details", "summary", "section", "figure", "figcaption", "blockquote",
        // Text
        "b", "strong", "i", "em", "u", "s", "del", "ins", "mark", "small", "sub", "sup", "kbd", "code", "pre", "abbr", "cite",
        // Headings
        "h1", "h2", "h3", "h4", "h5", "h6",
        // Lists
        "ul", "ol", "li", "dl", "dt", "dd",
        // Tables
        "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption", "colgroup", "col",
        // Media
        "img", "picture", "source", "video", "audio",
        // Links
        "a"
    ]

    public static let voidTags: Set<String> = [
        "br", "hr", "img", "source", "col"
    ]

    public static let blockContainerTags: Set<String> = [
        "details", "div", "section", "figure", "figcaption", "blockquote"
    ]

    public static let blockHTMLTags: Set<String> = [
        "details", "summary", "div", "section", "figure", "figcaption", "blockquote",
        "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption", "colgroup", "col",
        "ul", "ol", "li", "dl", "dt", "dd",
        "p", "pre", "hr", "br", "h1", "h2", "h3", "h4", "h5", "h6",
        "picture", "source", "video", "audio", "img"
    ]

    public static let forbiddenContainerTags: Set<String> = [
        "script", "style", "iframe", "object", "embed", "applet", "frame", "frameset",
        "svg", "math", "form", "button", "textarea", "select", "option"
    ]

    public static let forbiddenVoidTags: Set<String> = [
        "input", "link", "meta", "base"
    ]

    public static let allowedAttributes: Set<String> = [
        "align", "width", "height", "colspan", "rowspan", "class", "id",
        "title", "alt", "src", "href", "style", "open", "name",
        // Safe supporting attributes on media tags
        "controls", "type", "media", "srcset"
    ]

    public static let allowedStyleProperties: Set<String> = [
        "color", "background-color", "text-align", "font-weight", "font-size",
        "margin", "padding", "width", "max-width", "height", "border", "border-radius", "display"
    ]

    public static let allowedDisplayValues: Set<String> = [
        "block", "inline", "inline-block", "flex", "none"
    ]

    // MARK: - Character State-Machine Tokenizer (No Regex)

    public static func tokenize(_ html: String) -> [HTMLToken] {
        var tokens: [HTMLToken] = []
        var index = html.startIndex
        var textStart = index

        func flushText(upTo end: String.Index) {
            if textStart < end {
                tokens.append(.text(String(html[textStart..<end])))
            }
        }

        while index < html.endIndex {
            guard html[index] == "<" else {
                index = html.index(after: index)
                continue
            }

            let remaining = html[index...]
            if remaining.hasPrefix("<!--") {
                flushText(upTo: index)
                let afterOpen = html.index(index, offsetBy: 4)
                if let closeRange = html[afterOpen...].range(of: "-->") {
                    tokens.append(.comment(String(html[afterOpen..<closeRange.lowerBound])))
                    index = closeRange.upperBound
                } else {
                    tokens.append(.comment(String(html[afterOpen...])))
                    index = html.endIndex
                }
                textStart = index
                continue
            }

            if let parsed = parseTag(in: html, startingAt: index) {
                flushText(upTo: index)
                tokens.append(parsed.token)
                index = parsed.nextIndex

                if case let .startTag(name, _, _, selfClosing) = parsed.token,
                   !selfClosing,
                   name == "script" || name == "style" {
                    let closeNeedle = "</\(name)"
                    if let closeStart = findCaseInsensitiveRawClose(closeNeedle, in: html, from: index) {
                        let rawBody = String(html[index..<closeStart.range.lowerBound])
                        if !rawBody.isEmpty {
                            tokens.append(.text(rawBody))
                        }
                        tokens.append(.endTag(name: name, raw: String(html[closeStart.range])))
                        index = closeStart.range.upperBound
                    } else {
                        let rawBody = String(html[index...])
                        if !rawBody.isEmpty {
                            tokens.append(.text(rawBody))
                        }
                        index = html.endIndex
                    }
                }
                textStart = index
            } else {
                index = html.index(after: index)
            }
        }

        flushText(upTo: html.endIndex)
        return tokens
    }

    private static func findCaseInsensitiveRawClose(
        _ prefix: String,
        in html: String,
        from start: String.Index
    ) -> (range: Range<String.Index>, Void)? {
        var cursor = start
        while cursor < html.endIndex {
            guard html[cursor] == "<" else {
                cursor = html.index(after: cursor)
                continue
            }
            if let candidateEnd = html.index(cursor, offsetBy: prefix.count, limitedBy: html.endIndex),
               html[cursor..<candidateEnd].lowercased() == prefix {
                var tail = candidateEnd
                while tail < html.endIndex && isASCIIWhitespace(html[tail]) {
                    tail = html.index(after: tail)
                }
                if tail < html.endIndex && html[tail] == ">" {
                    return (cursor..<html.index(after: tail), ())
                }
            }
            cursor = html.index(after: cursor)
        }
        return nil
    }

    private struct ParsedTag {
        let token: HTMLToken
        let nextIndex: String.Index
    }

    private static func parseTag(in html: String, startingAt ltIndex: String.Index) -> ParsedTag? {
        let afterLT = html.index(after: ltIndex)
        guard afterLT < html.endIndex else { return nil }

        var isEnd = false
        var nameStart = afterLT
        if html[afterLT] == "/" {
            isEnd = true
            nameStart = html.index(after: afterLT)
            guard nameStart < html.endIndex else { return nil }
        }

        guard isASCIIAlpha(html[nameStart]) else { return nil }
        var cursor = nameStart
        while cursor < html.endIndex && isTagNameCharacter(html[cursor]) {
            cursor = html.index(after: cursor)
        }
        let tagName = String(html[nameStart..<cursor]).lowercased()

        // Require tag boundary immediately after tag name (whitespace, '/', or '>')
        guard cursor < html.endIndex else { return nil }
        let boundary = html[cursor]
        guard isASCIIWhitespace(boundary) || boundary == ">" || boundary == "/" else {
            return nil
        }

        if isEnd {
            while cursor < html.endIndex && isASCIIWhitespace(html[cursor]) {
                cursor = html.index(after: cursor)
            }
            guard cursor < html.endIndex && html[cursor] == ">" else { return nil }
            let next = html.index(after: cursor)
            return ParsedTag(token: .endTag(name: tagName, raw: String(html[ltIndex..<next])), nextIndex: next)
        }

        var attributes: [HTMLAttribute] = []
        var selfClosing = false

        while cursor < html.endIndex {
            while cursor < html.endIndex && isASCIIWhitespace(html[cursor]) {
                cursor = html.index(after: cursor)
            }
            guard cursor < html.endIndex else { return nil }

            let ch = html[cursor]
            if ch == ">" {
                let next = html.index(after: cursor)
                return ParsedTag(
                    token: .startTag(
                        name: tagName,
                        raw: String(html[ltIndex..<next]),
                        attributes: attributes,
                        selfClosing: selfClosing
                    ),
                    nextIndex: next
                )
            }
            if ch == "/" {
                let afterSlash = html.index(after: cursor)
                if afterSlash < html.endIndex && html[afterSlash] == ">" {
                    selfClosing = true
                    let next = html.index(after: afterSlash)
                    return ParsedTag(
                        token: .startTag(
                            name: tagName,
                            raw: String(html[ltIndex..<next]),
                            attributes: attributes,
                            selfClosing: true
                        ),
                        nextIndex: next
                    )
                }
                cursor = afterSlash
                continue
            }

            let attrNameStart = cursor
            while cursor < html.endIndex && !isASCIIWhitespace(html[cursor])
                    && html[cursor] != "=" && html[cursor] != ">" && html[cursor] != "/" {
                cursor = html.index(after: cursor)
            }
            guard attrNameStart < cursor else {
                cursor = html.index(after: cursor)
                continue
            }
            let attrName = String(html[attrNameStart..<cursor]).lowercased()

            while cursor < html.endIndex && isASCIIWhitespace(html[cursor]) {
                cursor = html.index(after: cursor)
            }
            guard cursor < html.endIndex else { return nil }

            if html[cursor] == "=" {
                cursor = html.index(after: cursor)
                while cursor < html.endIndex && isASCIIWhitespace(html[cursor]) {
                    cursor = html.index(after: cursor)
                }
                guard cursor < html.endIndex else { return nil }

                let quote = html[cursor]
                if quote == "\"" || quote == "'" {
                    cursor = html.index(after: cursor)
                    let valStart = cursor
                    while cursor < html.endIndex && html[cursor] != quote {
                        cursor = html.index(after: cursor)
                    }
                    guard cursor < html.endIndex else { return nil }
                    let val = String(html[valStart..<cursor])
                    cursor = html.index(after: cursor)
                    attributes.append(HTMLAttribute(name: attrName, value: val))
                } else {
                    let valStart = cursor
                    while cursor < html.endIndex && !isASCIIWhitespace(html[cursor]) && html[cursor] != ">" {
                        cursor = html.index(after: cursor)
                    }
                    let val = String(html[valStart..<cursor])
                    attributes.append(HTMLAttribute(name: attrName, value: val))
                }
            } else {
                attributes.append(HTMLAttribute(name: attrName, value: nil))
            }
        }
        return nil
    }

    // MARK: - Sanitization

    private struct OpenElement {
        let tag: String
        let wrappedTable: Bool
        let droppedTag: Bool
    }

    /// Sanitizes an HTML fragment with stack-based auto-closing and strict tag/attribute/CSS allowlisting.
    public static func sanitizeFragment(
        _ html: String,
        context: MarkdownHTMLRenderContext,
        detailsCounter: DetailsCounter = DetailsCounter(),
        textEscaper: ((String) -> String)? = nil
    ) -> String {
        let tokens = tokenize(html)
        var output = ""
        output.reserveCapacity(html.utf8.count)
        var openStack: [OpenElement] = []
        var forbiddenStack: [(tag: String, depth: Int)] = []
        var suppressMediaDepth = 0

        func closeTop() {
            guard let top = openStack.popLast() else { return }
            if top.droppedTag { return }
            output.append("</\(top.tag)>")
            if top.wrappedTable {
                output.append("</div>")
            }
        }

        var idx = 0
        while idx < tokens.count {
            let token = tokens[idx]
            idx += 1

            switch token {
            case .comment:
                continue

            case .text(let rawText):
                if !forbiddenStack.isEmpty || suppressMediaDepth > 0 {
                    continue
                }
                if let textEscaper {
                    output.append(textEscaper(rawText))
                } else {
                    output.append(escapeTextPreservingEntities(rawText))
                }

            case let .startTag(name, raw, attributes, selfClosing):
                if !forbiddenStack.isEmpty {
                    if !selfClosing, let last = forbiddenStack.last, last.tag == name {
                        forbiddenStack[forbiddenStack.count - 1].depth += 1
                    }
                    continue
                }

                if suppressMediaDepth > 0 {
                    if !selfClosing && (name == "video" || name == "audio") {
                        suppressMediaDepth += 1
                    }
                    continue
                }

                if forbiddenVoidTags.contains(name) {
                    continue
                }
                if forbiddenContainerTags.contains(name) {
                    if !selfClosing {
                        forbiddenStack.append((name, 1))
                    }
                    continue
                }
                guard allowedTags.contains(name) else {
                    output.append(escapeHTML(raw))
                    continue
                }

                // Media remote-blocking check (including `<video><source src="https://..."></video>`)
                if (name == "video" || name == "audio") && !context.loadRemoteImages {
                    let hasDirectRemote = attributes.first(where: { $0.name == "src" })?.value.map { isRemoteURL($0) } ?? false
                    let hasRemoteSource = !hasDirectRemote && hasRemoteSourceChild(in: tokens, startingAt: idx, parentTag: name)
                    if hasDirectRemote || hasRemoteSource {
                        output.append(remoteContentPlaceholderHTML)
                        if !selfClosing {
                            suppressMediaDepth = 1
                        }
                        continue
                    }
                }

                let sanitized = sanitizeAllowedStartTag(
                    name: name,
                    attributes: attributes,
                    selfClosing: selfClosing,
                    context: context,
                    detailsCounter: detailsCounter
                )

                switch sanitized {
                case .dropTagKeepChildren:
                    if !selfClosing && !voidTags.contains(name) {
                        openStack.append(OpenElement(tag: name, wrappedTable: false, droppedTag: true))
                    }
                case .dropElement:
                    break
                case .replaceWithHTML(let replacement):
                    output.append(replacement)
                case .emit(let startHTML, let wrapTable):
                    if wrapTable {
                        output.append("<div class=\"table-scroll\">")
                    }
                    output.append(startHTML)
                    if !selfClosing && !voidTags.contains(name) {
                        openStack.append(OpenElement(tag: name, wrappedTable: wrapTable, droppedTag: false))
                    } else if wrapTable {
                        output.append("</div>")
                    }
                }

            case let .endTag(name, raw):
                if !forbiddenStack.isEmpty {
                    if let matchIdx = forbiddenStack.lastIndex(where: { $0.tag == name }) {
                        if forbiddenStack[matchIdx].depth > 1 {
                            forbiddenStack[matchIdx].depth -= 1
                        } else {
                            forbiddenStack.removeSubrange(matchIdx...)
                        }
                    }
                    continue
                }

                if suppressMediaDepth > 0 {
                    if name == "video" || name == "audio" {
                        suppressMediaDepth -= 1
                    }
                    continue
                }

                if forbiddenVoidTags.contains(name) || forbiddenContainerTags.contains(name) {
                    continue
                }
                guard allowedTags.contains(name) else {
                    output.append(escapeHTML(raw))
                    continue
                }
                if voidTags.contains(name) {
                    continue
                }
                guard let matchIdx = openStack.lastIndex(where: { $0.tag == name }) else {
                    continue
                }
                while openStack.count > matchIdx {
                    closeTop()
                }
            }
        }

        while !openStack.isEmpty {
            closeTop()
        }
        return output
    }

    /// Sanitizes an opening container tag (e.g., `<div align="center">` or `<details open>`) and returns its sanitized open/close pair.
    static func sanitizeOpeningContainerTag(
        _ rawOpenTag: String,
        context: MarkdownHTMLRenderContext,
        detailsCounter: DetailsCounter
    ) -> (openHTML: String, closeHTML: String)? {
        let tokens = tokenize(rawOpenTag)
        guard let first = tokens.first,
              case let .startTag(name, _, attributes, selfClosing) = first,
              allowedTags.contains(name) else {
            return nil
        }
        let sanitized = sanitizeAllowedStartTag(
            name: name,
            attributes: attributes,
            selfClosing: selfClosing,
            context: context,
            detailsCounter: detailsCounter
        )
        switch sanitized {
        case .emit(let startHTML, let wrapTable):
            let close = wrapTable ? "</\(name)></div>" : "</\(name)>"
            let open = wrapTable ? "<div class=\"table-scroll\">\(startHTML)" : startHTML
            return (open, close)
        case .dropTagKeepChildren:
            return ("", "")
        case .dropElement, .replaceWithHTML:
            return nil
        }
    }

    /// Sanitizes an inline sequence where plain text segments may contain Markdown inline syntax.
    static func sanitizeInlineHTML(
        _ text: String,
        context: MarkdownHTMLRenderContext,
        detailsCounter: DetailsCounter,
        protect: (String) -> String,
        transformText: (String) -> String
    ) -> String {
        let tokens = tokenize(text)
        var output = ""
        var openStack: [OpenElement] = []
        var forbiddenStack: [(tag: String, depth: Int)] = []
        var suppressMediaDepth = 0

        func closeTop() {
            guard let top = openStack.popLast() else { return }
            if top.droppedTag { return }
            let close = top.wrappedTable ? "</\(top.tag)></div>" : "</\(top.tag)>"
            output.append(protect(close))
        }

        var idx = 0
        while idx < tokens.count {
            let token = tokens[idx]
            idx += 1

            switch token {
            case .comment:
                continue

            case .text(let rawText):
                if !forbiddenStack.isEmpty || suppressMediaDepth > 0 {
                    continue
                }
                output.append(transformText(rawText))

            case let .startTag(name, raw, attributes, selfClosing):
                if !forbiddenStack.isEmpty {
                    if !selfClosing, let last = forbiddenStack.last, last.tag == name {
                        forbiddenStack[forbiddenStack.count - 1].depth += 1
                    }
                    continue
                }
                if suppressMediaDepth > 0 {
                    if !selfClosing && (name == "video" || name == "audio") {
                        suppressMediaDepth += 1
                    }
                    continue
                }
                if forbiddenVoidTags.contains(name) {
                    continue
                }
                if forbiddenContainerTags.contains(name) {
                    if !selfClosing {
                        forbiddenStack.append((name, 1))
                    }
                    continue
                }
                guard allowedTags.contains(name) else {
                    output.append(escapeHTML(raw))
                    continue
                }

                if (name == "video" || name == "audio") && !context.loadRemoteImages {
                    let hasDirectRemote = attributes.first(where: { $0.name == "src" })?.value.map { isRemoteURL($0) } ?? false
                    let hasRemoteSource = !hasDirectRemote && hasRemoteSourceChild(in: tokens, startingAt: idx, parentTag: name)
                    if hasDirectRemote || hasRemoteSource {
                        output.append(protect(remoteContentPlaceholderHTML))
                        if !selfClosing {
                            suppressMediaDepth = 1
                        }
                        continue
                    }
                }

                let sanitized = sanitizeAllowedStartTag(
                    name: name,
                    attributes: attributes,
                    selfClosing: selfClosing,
                    context: context,
                    detailsCounter: detailsCounter
                )
                switch sanitized {
                case .dropTagKeepChildren:
                    if !selfClosing && !voidTags.contains(name) {
                        openStack.append(OpenElement(tag: name, wrappedTable: false, droppedTag: true))
                    }
                case .dropElement:
                    break
                case .replaceWithHTML(let replacement):
                    output.append(protect(replacement))
                case .emit(let startHTML, let wrapTable):
                    let prefix = wrapTable ? "<div class=\"table-scroll\">" : ""
                    output.append(protect(prefix + startHTML))
                    if !selfClosing && !voidTags.contains(name) {
                        openStack.append(OpenElement(tag: name, wrappedTable: wrapTable, droppedTag: false))
                    } else if wrapTable {
                        output.append(protect("</div>"))
                    }
                }

            case let .endTag(name, raw):
                if !forbiddenStack.isEmpty {
                    if let matchIdx = forbiddenStack.lastIndex(where: { $0.tag == name }) {
                        if forbiddenStack[matchIdx].depth > 1 {
                            forbiddenStack[matchIdx].depth -= 1
                        } else {
                            forbiddenStack.removeSubrange(matchIdx...)
                        }
                    }
                    continue
                }
                if suppressMediaDepth > 0 {
                    if name == "video" || name == "audio" {
                        suppressMediaDepth -= 1
                    }
                    continue
                }
                if forbiddenVoidTags.contains(name) || forbiddenContainerTags.contains(name) {
                    continue
                }
                guard allowedTags.contains(name) else {
                    output.append(escapeHTML(raw))
                    continue
                }
                if voidTags.contains(name) {
                    continue
                }
                guard let matchIdx = openStack.lastIndex(where: { $0.tag == name }) else {
                    continue
                }
                while openStack.count > matchIdx {
                    closeTop()
                }
            }
        }

        while !openStack.isEmpty {
            closeTop()
        }
        return output
    }

    // MARK: - Tag & Attribute Rules

    private enum StartTagAction {
        case emit(String, wrapTable: Bool)
        case replaceWithHTML(String)
        case dropTagKeepChildren
        case dropElement
    }

    public static let remoteContentPlaceholderHTML =
        "<span class=\"image-placeholder remote-placeholder\" title=\"Remote images are disabled in Markdown preferences\">🖼 Remote content blocked <a class=\"remote-load-button\" href=\"previewpp-load-remote:1\">Load</a></span>"

    private static func hasRemoteSourceChild(in tokens: [HTMLToken], startingAt startIndex: Int, parentTag: String) -> Bool {
        var depth = 1
        var i = startIndex
        while i < tokens.count {
            switch tokens[i] {
            case let .startTag(name, _, attrs, selfClosing):
                if name == parentTag && !selfClosing {
                    depth += 1
                } else if name == "source" {
                    if let src = attrs.first(where: { $0.name == "src" })?.value, isRemoteURL(src) {
                        return true
                    }
                    if let srcset = attrs.first(where: { $0.name == "srcset" })?.value,
                       srcset.split(separator: ",").contains(where: { entry in
                           let first = entry.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                           return isRemoteURL(first)
                       }) {
                        return true
                    }
                }
            case let .endTag(name, _):
                if name == parentTag {
                    depth -= 1
                    if depth <= 0 { return false }
                }
            default:
                break
            }
            i += 1
        }
        return false
    }

    private static func sanitizeAllowedStartTag(
        name: String,
        attributes: [HTMLAttribute],
        selfClosing: Bool,
        context: MarkdownHTMLRenderContext,
        detailsCounter: DetailsCounter
    ) -> StartTagAction {
        var renderedAttrs: [(String, String?)] = []
        var styleDeclarations: [String] = []
        var rawWidthAttr: String?
        var rawHeightAttr: String?

        for attr in attributes {
            let attrName = attr.name.lowercased()
            if attrName.hasPrefix("on") { continue }
            guard allowedAttributes.contains(attrName) else { continue }

            switch attrName {
            case "open":
                guard name == "details" else { continue }
                renderedAttrs.append(("open", nil))

            case "controls":
                guard name == "video" || name == "audio" else { continue }

            case "colspan", "rowspan":
                guard (name == "td" || name == "th"),
                      let raw = attr.value.map(decodeHTMLEntities),
                      let value = Int(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                      (1...1000).contains(value) else { continue }
                renderedAttrs.append((attrName, String(value)))

            case "align":
                guard let raw = attr.value.map(decodeHTMLEntities) else { continue }
                let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard ["left", "center", "right", "justify"].contains(normalized) else { continue }
                renderedAttrs.append(("align", normalized))

            case "width":
                guard let raw = attr.value.map(decodeHTMLEntities) else { continue }
                if let safeDim = sanitizeDimensionAttribute(raw) {
                    rawWidthAttr = safeDim
                    renderedAttrs.append(("width", safeDim))
                }

            case "height":
                guard let raw = attr.value.map(decodeHTMLEntities) else { continue }
                if let safeDim = sanitizeDimensionAttribute(raw) {
                    rawHeightAttr = safeDim
                    renderedAttrs.append(("height", safeDim))
                }

            case "style":
                guard let raw = attr.value.map(decodeHTMLEntities) else { continue }
                let cleaned = sanitizeStyleAttribute(raw)
                if !cleaned.isEmpty {
                    styleDeclarations.append(cleaned)
                }

            case "href":
                guard name == "a" else { continue }
                let decoded = decodeHTMLEntities(attr.value ?? "")
                switch sanitizeLinkURL(decoded, context: context) {
                case .allow(let safeURL, let extraClass, let tooltip):
                    renderedAttrs.append(("href", safeURL))
                    if let extraClass {
                        mergeClass(extraClass, into: &renderedAttrs)
                    }
                    if let tooltip {
                        renderedAttrs.append(("title", tooltip))
                    }
                case .forbidden:
                    return .dropTagKeepChildren
                }

            case "src":
                guard name == "img" || name == "video" || name == "audio" || name == "source" else { continue }
                let decoded = decodeHTMLEntities(attr.value ?? "")
                switch resolveMediaSource(decoded, context: context) {
                case .forbidden:
                    return .dropElement
                case .blockedRemote:
                    if name == "source" { return .dropElement }
                    return .replaceWithHTML(remoteContentPlaceholderHTML)
                case .resolved(let safeSrc, let naturalSize):
                    renderedAttrs.append(("src", safeSrc))
                    if name == "img", let naturalSize, rawWidthAttr == nil, rawHeightAttr == nil {
                        styleDeclarations.append("max-width: min(100%, \(naturalSize.width)px); height: auto;")
                    }
                case .missingLocal:
                    if name == "img" {
                        let filename = URL(fileURLWithPath: decoded.removingPercentEncoding ?? decoded).lastPathComponent
                        if context.readsOnlyTheNote {
                            return .replaceWithHTML("<span class=\"image-placeholder\">🖼 \(escapeHTML(filename))</span>")
                        }
                        return .replaceWithHTML(
                            "<span class=\"image-placeholder\" title=\"Missing image: \(escapeHTML(decoded))\">🖼 Missing image: \(escapeHTML(filename))</span>"
                        )
                    }
                    return .dropElement
                }

            case "srcset":
                guard name == "source" else { continue }
                let decoded = decodeHTMLEntities(attr.value ?? "")
                if let safeSrcSet = sanitizeSrcSet(decoded, context: context) {
                    renderedAttrs.append(("srcset", safeSrcSet))
                } else {
                    return .dropElement
                }

            case "type":
                guard name == "source" else { continue }
                let decoded = decodeHTMLEntities(attr.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if isSafeMIMEType(decoded) {
                    renderedAttrs.append(("type", decoded))
                }

            case "media":
                guard name == "source" else { continue }
                let decoded = decodeHTMLEntities(attr.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if isSafeMediaQuery(decoded) {
                    renderedAttrs.append(("media", decoded))
                }

            case "class":
                guard let raw = attr.value.map(decodeHTMLEntities) else { continue }
                let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init).filter(isSafeClassOrIDToken)
                if !tokens.isEmpty {
                    mergeClass(tokens.joined(separator: " "), into: &renderedAttrs)
                }

            case "id", "name":
                guard let raw = attr.value.map(decodeHTMLEntities) else { continue }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if isSafeClassOrIDToken(trimmed) {
                    renderedAttrs.append((attrName, trimmed))
                }

            case "title", "alt":
                let decoded = decodeHTMLEntities(attr.value ?? "")
                renderedAttrs.append((attrName, decoded))

            default:
                break
            }
        }

        if name == "video" || name == "audio" {
            renderedAttrs.append(("controls", nil))
        }

        if name == "details" {
            let idx = detailsCounter.nextIndex()
            renderedAttrs.append(("data-details-index", String(idx)))
        }

        if name == "img" {
            let wPx = rawWidthAttr.flatMap(parsePixelDimension)
            let hPx = rawHeightAttr.flatMap(parsePixelDimension)
            if let wPx, let hPx {
                styleDeclarations.append("width: min(100%, \(wPx)px); max-width: 100%; aspect-ratio: \(wPx) / \(hPx); height: auto;")
            } else if let wPx {
                styleDeclarations.append("width: min(100%, \(wPx)px); max-width: 100%; height: auto;")
            } else if let widthPercent = rawWidthAttr, widthPercent.hasSuffix("%") {
                styleDeclarations.append("width: min(100%, \(widthPercent)); max-width: 100%; height: auto;")
            } else if let hPx {
                styleDeclarations.append("height: \(hPx)px; width: auto; max-width: 100%;")
            }
        }

        if !styleDeclarations.isEmpty {
            let merged = styleDeclarations
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "; \t\n\r")) }
                .filter { !$0.isEmpty }
                .joined(separator: "; ")
            if !merged.isEmpty {
                renderedAttrs.append(("style", merged + ";"))
            }
        }

        var tag = "<\(name)"
        for (attrName, attrValue) in renderedAttrs {
            if let attrValue {
                tag.append(" \(attrName)=\"\(escapeAttribute(attrValue))\"")
            } else {
                tag.append(" \(attrName)")
            }
        }
        tag.append(">")
        return .emit(tag, wrapTable: name == "table")
    }

    private static func mergeClass(_ classes: String, into attrs: inout [(String, String?)]) {
        if let idx = attrs.firstIndex(where: { $0.0 == "class" }), let existing = attrs[idx].1 {
            attrs[idx] = ("class", "\(existing) \(classes)")
        } else {
            attrs.append(("class", classes))
        }
    }

    // MARK: - URL, Media & Style Validation (Zero Regex)

    private enum LinkURLResult {
        case allow(String, extraClass: String?, tooltip: String?)
        case forbidden
    }

    private enum MediaSourceResult {
        case resolved(String, naturalSize: (width: Int, height: Int)?)
        case blockedRemote
        case missingLocal
        case forbidden
    }

    private static func normalizedSchemeCheckString(_ raw: String) -> String {
        String(raw.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v > 0x20 && v != 0x7F
        })
    }

    private static func extractURLScheme(_ cleaned: String) -> String? {
        for ch in cleaned {
            if ch == ":" {
                if let idx = cleaned.firstIndex(of: ":") {
                    return String(cleaned[..<idx]).lowercased()
                }
            }
            if ch == "/" || ch == "?" || ch == "#" {
                return nil
            }
        }
        return nil
    }

    private static func isRemoteURL(_ raw: String) -> Bool {
        let decoded = decodeHTMLEntities(raw)
        let cleaned = normalizedSchemeCheckString(decoded)
        guard let scheme = extractURLScheme(cleaned) else { return false }
        return scheme == "http" || scheme == "https"
    }

    private static func sanitizeLinkURL(_ raw: String, context: MarkdownHTMLRenderContext) -> LinkURLResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .forbidden }
        let cleaned = normalizedSchemeCheckString(trimmed)
        if let scheme = extractURLScheme(cleaned) {
            if scheme == "https" || scheme == "http" || scheme == "mailto" {
                return .allow(trimmed, extraClass: nil, tooltip: nil)
            }
            return .forbidden
        }
        if trimmed.hasPrefix("#") {
            return .allow(trimmed, extraClass: nil, tooltip: nil)
        }
        if let meta = context.linkMeta(for: trimmed, isWikilink: false) {
            let unresolvedClass = meta.isResolved ? "md-note-link" : "md-note-link unresolved"
            let token = trimmed.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? ""
            return .allow("previewpp-mdlink:\(token)", extraClass: unresolvedClass, tooltip: meta.tooltipPath)
        }
        return .allow(trimmed, extraClass: nil, tooltip: nil)
    }

    private static func resolveMediaSource(_ raw: String, context: MarkdownHTMLRenderContext) -> MediaSourceResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .forbidden }
        let cleaned = normalizedSchemeCheckString(trimmed)
        if let scheme = extractURLScheme(cleaned) {
            if scheme == "http" || scheme == "https" {
                return context.loadRemoteImages ? .resolved(trimmed, naturalSize: nil) : .blockedRemote
            }
            return .forbidden
        }

        context.onExternalDependency?()
        if context.resolveImageURL == nil && context.baseDirectoryURL == nil {
            return .resolved(trimmed, naturalSize: nil)
        }

        let resolvedFile: URL?
        if let customResolver = context.resolveImageURL {
            resolvedFile = customResolver(trimmed, false)
        } else if let baseDirectoryURL = context.baseDirectoryURL {
            let decoded = trimmed.removingPercentEncoding ?? trimmed
            let baseDir = baseDirectoryURL.hasDirectoryPath
                ? baseDirectoryURL
                : URL(fileURLWithPath: baseDirectoryURL.path, isDirectory: true)
            let candidate = URL(fileURLWithPath: decoded, relativeTo: baseDir).standardizedFileURL
            if let wsRoot = context.workspaceRootURL,
               !WorkspaceScopeGate.isInsideWorkspace(fileURL: candidate, workspaceRootURL: wsRoot) {
                resolvedFile = nil
            } else {
                resolvedFile = candidate
            }
        } else {
            resolvedFile = nil
        }

        guard let resolvedFile, FileManager.default.fileExists(atPath: resolvedFile.path) else {
            return .missingLocal
        }

        var components = URLComponents()
        components.scheme = MarkdownLocalImages.scheme
        components.host = "local"
        components.path = resolvedFile.standardizedFileURL.path
        var naturalSize: (Int, Int)?
        if let dims = MarkdownImageCache.readNaturalDimensions(at: resolvedFile) {
            components.queryItems = [URLQueryItem(name: "mtime", value: String(Int64(dims.mtime * 1000)))]
            naturalSize = (max(1, dims.width), max(1, dims.height))
        }
        return .resolved(components.string ?? "", naturalSize: naturalSize)
    }

    private static func sanitizeSrcSet(_ raw: String, context: MarkdownHTMLRenderContext) -> String? {
        var sanitizedEntries: [String] = []
        for entry in raw.split(separator: ",") {
            let parts = entry.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).map(String.init)
            guard let urlPart = parts.first, !urlPart.isEmpty else { continue }
            switch resolveMediaSource(urlPart, context: context) {
            case .resolved(let safeURL, _):
                if parts.count == 2 {
                    let descriptor = parts[1]
                    guard isSafeSrcSetDescriptor(descriptor) else { return nil }
                    sanitizedEntries.append("\(safeURL) \(descriptor)")
                } else if parts.count == 1 {
                    sanitizedEntries.append(safeURL)
                }
            case .blockedRemote, .missingLocal, .forbidden:
                return nil
            }
        }
        return sanitizedEntries.isEmpty ? nil : sanitizedEntries.joined(separator: ", ")
    }

    private static func isSafeSrcSetDescriptor(_ descriptor: String) -> Bool {
        guard descriptor.count >= 2, let unit = descriptor.last, unit == "w" || unit == "x" else { return false }
        let number = String(descriptor.dropLast())
        return Double(number) != nil
    }

    /// Character-by-character CSS style declaration sanitizer (zero regex).
    public static func sanitizeStyleAttribute(_ raw: String) -> String {
        let decommented = stripCSSComments(raw)
        var kept: [String] = []

        for declaration in decommented.split(separator: ";") {
            let trimmedDecl = declaration.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedDecl.isEmpty,
                  let colonIndex = trimmedDecl.firstIndex(of: ":") else { continue }

            let propRaw = trimmedDecl[..<colonIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let prop = decodeCSSBackslashes(propRaw).lowercased()
            guard allowedStyleProperties.contains(prop) else { continue }

            let valRaw = trimmedDecl[trimmedDecl.index(after: colonIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let valDecoded = decodeCSSBackslashes(valRaw)
            let lowerVal = valDecoded.lowercased()

            guard !valDecoded.isEmpty,
                  !containsDangerousCSSConstruct(lowerVal) else { continue }

            if prop == "display" {
                guard allowedDisplayValues.contains(lowerVal) else { continue }
            }
            kept.append("\(prop): \(valRaw.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        return kept.isEmpty ? "" : kept.joined(separator: "; ") + ";"
    }

    private static func stripCSSComments(_ input: String) -> String {
        var result = ""
        var i = input.startIndex
        while i < input.endIndex {
            if input[i...].hasPrefix("/*") {
                let afterOpen = input.index(i, offsetBy: 2)
                if let close = input[afterOpen...].range(of: "*/") {
                    i = close.upperBound
                } else {
                    break
                }
            } else {
                result.append(input[i])
                i = input.index(after: i)
            }
        }
        return result
    }

    private static func decodeCSSBackslashes(_ input: String) -> String {
        var result = ""
        var i = input.startIndex
        while i < input.endIndex {
            if input[i] == "\\" {
                let next = input.index(after: i)
                guard next < input.endIndex else { break }
                var hex = ""
                var scan = next
                while scan < input.endIndex && hex.count < 6 && isHexDigit(input[scan]) {
                    hex.append(input[scan])
                    scan = input.index(after: scan)
                }
                if !hex.isEmpty, let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                    result.unicodeScalars.append(scalar)
                    if scan < input.endIndex && isASCIIWhitespace(input[scan]) {
                        scan = input.index(after: scan)
                    }
                    i = scan
                } else {
                    result.append(input[next])
                    i = input.index(after: next)
                }
            } else {
                result.append(input[i])
                i = input.index(after: i)
            }
        }
        return result
    }

    private static func containsDangerousCSSConstruct(_ lowerValue: String) -> Bool {
        if lowerValue.contains("<") || lowerValue.contains(">")
            || lowerValue.contains("{") || lowerValue.contains("}")
            || lowerValue.contains("\"") {
            return true
        }
        let compact = String(lowerValue.unicodeScalars.filter { $0.value > 0x20 && $0.value != 0x7F })
        let blockedSubstrings = [
            "url(", "expression", "behavior", "-moz-binding", "javascript:", "vbscript:", "@import", "data:"
        ]
        return blockedSubstrings.contains(where: compact.contains)
    }

    private static func sanitizeDimensionAttribute(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix("%") {
            let numStr = String(trimmed.dropLast())
            guard let num = Double(numStr), num > 0, num <= 100 else { return nil }
            return num == floor(num) ? "\(Int(num))%" : "\(num)%"
        }
        let cleanNum = trimmed.hasSuffix("px") ? String(trimmed.dropLast(2)) : trimmed
        guard let num = Int(cleanNum), num > 0, num <= 10_000 else { return nil }
        return String(num)
    }

    private static func parsePixelDimension(_ sanitizedDim: String) -> Int? {
        guard !sanitizedDim.hasSuffix("%") else { return nil }
        return Int(sanitizedDim)
    }

    private static func isSafeClassOrIDToken(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        return token.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57)   // 0-9
                || (s.value >= 65 && s.value <= 90) // A-Z
                || (s.value >= 97 && s.value <= 122) // a-z
                || s == "_" || s == "-"
        }
    }

    private static func isSafeMIMEType(_ value: String) -> Bool {
        let parts = value.split(separator: ";", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let slashParts = parts.split(separator: "/", omittingEmptySubsequences: false)
        guard slashParts.count == 2 else { return false }
        let mainType = slashParts[0].lowercased()
        guard ["image", "video", "audio"].contains(mainType) else { return false }
        return slashParts[1].allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "+" || $0 == "." }
    }

    private static func isSafeMediaQuery(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 200 else { return false }
        let lower = value.lowercased()
        if lower.contains("url(") || lower.contains(";") || lower.contains("{")
            || lower.contains("}") || lower.contains("<") || lower.contains(">") {
            return false
        }
        return true
    }

    // MARK: - Entity Decoding & Escaping (Zero Regex)

    public static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var output = ""
        output.reserveCapacity(input.utf8.count)
        var i = input.startIndex

        while i < input.endIndex {
            guard input[i] == "&" else {
                output.append(input[i])
                i = input.index(after: i)
                continue
            }
            let next = input.index(after: i)
            if next < input.endIndex && input[next] == "#" {
                let afterHash = input.index(after: next)
                if afterHash < input.endIndex && (input[afterHash] == "x" || input[afterHash] == "X") {
                    let hexStart = input.index(after: afterHash)
                    var scan = hexStart
                    var count = 0
                    while scan < input.endIndex && count < 8 && isHexDigit(input[scan]) {
                        scan = input.index(after: scan)
                        count += 1
                    }
                    if hexStart < scan,
                       let code = UInt32(input[hexStart..<scan], radix: 16),
                       let scalar = safeUnicodeScalar(code) {
                        output.unicodeScalars.append(scalar)
                        i = (scan < input.endIndex && input[scan] == ";") ? input.index(after: scan) : scan
                        continue
                    }
                } else {
                    var scan = afterHash
                    var count = 0
                    while scan < input.endIndex && count < 8 && isASCIIDigit(input[scan]) {
                        scan = input.index(after: scan)
                        count += 1
                    }
                    if afterHash < scan,
                       let code = UInt32(input[afterHash..<scan], radix: 10),
                       let scalar = safeUnicodeScalar(code) {
                        output.unicodeScalars.append(scalar)
                        i = (scan < input.endIndex && input[scan] == ";") ? input.index(after: scan) : scan
                        continue
                    }
                }
            } else if let semi = input[next...].firstIndex(of: ";"),
                      input.distance(from: next, to: semi) <= 12 {
                let entity = input[next..<semi].lowercased()
                if let decoded = namedEntities[entity] {
                    output.append(decoded)
                    i = input.index(after: semi)
                    continue
                }
            }
            output.append("&")
            i = next
        }
        return output
    }

    private static func safeUnicodeScalar(_ code: UInt32) -> UnicodeScalar? {
        guard code != 0, code <= 0x10FFFF, !(0xD800...0xDFFF).contains(code) else {
            return nil
        }
        return UnicodeScalar(code)
    }

    private static let namedEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": "\u{00A0}",
        "colon": ":",
        "tab": "\t",
        "newline": "\n"
    ]

    public static func escapeHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func escapeAttribute(_ raw: String) -> String {
        escapeHTML(raw)
    }

    /// Escapes `<`, `>`, `"` in HTML text nodes while preserving valid `&...;` entities.
    static func escapeTextPreservingEntities(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.utf8.count)
        var i = raw.startIndex
        while i < raw.endIndex {
            let ch = raw[i]
            switch ch {
            case "<": result.append("&lt;")
            case ">": result.append("&gt;")
            case "\"": result.append("&quot;")
            case "&":
                if isHTMLEntityReference(in: raw, startingAt: i) {
                    result.append("&")
                } else {
                    result.append("&amp;")
                }
            default:
                result.append(ch)
            }
            i = raw.index(after: i)
        }
        return result
    }

    private static func isHTMLEntityReference(in text: String, startingAt amp: String.Index) -> Bool {
        let next = text.index(after: amp)
        guard next < text.endIndex else { return false }
        if text[next] == "#" {
            let afterHash = text.index(after: next)
            guard afterHash < text.endIndex else { return false }
            var scan = afterHash
            if text[scan] == "x" || text[scan] == "X" {
                scan = text.index(after: scan)
                let start = scan
                while scan < text.endIndex && isHexDigit(text[scan]) { scan = text.index(after: scan) }
                return start < scan && scan < text.endIndex && text[scan] == ";"
            } else {
                let start = scan
                while scan < text.endIndex && isASCIIDigit(text[scan]) { scan = text.index(after: scan) }
                return start < scan && scan < text.endIndex && text[scan] == ";"
            }
        }
        var scan = next
        var count = 0
        while scan < text.endIndex && count < 12 && (isASCIIAlpha(text[scan]) || isASCIIDigit(text[scan])) {
            scan = text.index(after: scan)
            count += 1
        }
        return count > 0 && scan < text.endIndex && text[scan] == ";"
    }

    // MARK: - ASCII Predicates

    private static func isASCIIAlpha(_ ch: Character) -> Bool {
        guard let v = ch.asciiValue else { return false }
        return (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
    }

    private static func isASCIIDigit(_ ch: Character) -> Bool {
        guard let v = ch.asciiValue else { return false }
        return v >= 48 && v <= 57
    }

    private static func isHexDigit(_ ch: Character) -> Bool {
        guard let v = ch.asciiValue else { return false }
        return (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
    }

    private static func isASCIIWhitespace(_ ch: Character) -> Bool {
        ch == " " || ch == "\t" || ch == "\n" || ch == "\r"
    }

    private static func isTagNameCharacter(_ ch: Character) -> Bool {
        guard let v = ch.asciiValue else { return false }
        return (v >= 65 && v <= 90) || (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || ch == "-" || ch == ":"
    }
}
