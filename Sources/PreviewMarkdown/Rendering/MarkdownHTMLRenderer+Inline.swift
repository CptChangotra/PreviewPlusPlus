import Foundation
import PreviewCore

extension MarkdownHTMLRenderer {
    func renderMath(_ tex: String, display: Bool) -> String {
        guard tex.utf8.count <= 8_192 else {
            return "<span class=\"math-error\">Math expression is too large.</span>"
        }
        let safeTeX = escapeHTML(tex)
        if display {
            return #"<div class="math-display" data-preview-tex>\[\#(safeTeX)\]</div>"#
        }
        return #"<span class="math-inline" data-preview-tex>\(\#(safeTeX)\)</span>"#
    }

    public func renderInline(_ text: String) -> String {
        renderInline(text, references: [:], detailsCounter: MarkdownHTMLSanitizer.DetailsCounter())
    }

    func renderInline(
        _ text: String,
        references: [String: String],
        detailsCounter: MarkdownHTMLSanitizer.DetailsCounter = MarkdownHTMLSanitizer.DetailsCounter()
    ) -> String {
        let source = text.replacingOccurrences(of: "\u{0007}", with: "\u{fffd}")
        guard text.utf8.count <= 100_000,
              text.utf8.contains(where: Self.inlineMarkers.contains) else { return escapeHTML(source) }

        // Protect HTML fragments until all Markdown transformations have finished.
        var protected: [String] = []
        func protect(_ html: String) -> String {
            defer { protected.append(html) }
            return "\u{0007}\(protected.count)\u{0007}"
        }

        let withEmbedPlaceholders = NSMutableString(string: source)
        for embed in MarkdownPDFEmbed.parse(source).reversed() {
            let label = escapeHTML(URL(fileURLWithPath: embed.path).lastPathComponent)
            let syntax = escapeHTML(embed.source)
            let html = "<span data-preview-pdf-embed=\"\(syntax)\" style=\"height: \(embed.height)px\">\(label)</span>"
            withEmbedPlaceholders.replaceCharacters(in: embed.range, with: protect(html))
        }

        var result: String
        if context.renderHTML {
            let protectedFirst = replacingRegex(
                #"(\\[[:punct:]])|(?<!`)(`+)(?!`)(.+?)(?<!`)\2(?!`)|\$([^\s\$][^$\n]*?[^\s\$]|[^\s\$])\$"#,
                in: withEmbedPlaceholders as String
            ) { groups in
                if !groups[1].isEmpty { return protect(escapeHTML(String(groups[1].dropFirst()))) }
                if !groups[4].isEmpty {
                    return protect(renderMath(groups[4], display: false))
                }
                var code = groups[3]
                if code.hasPrefix(" "), code.hasSuffix(" "), !code.allSatisfy(\.isWhitespace) {
                    code = String(code.dropFirst().dropLast())
                }
                return protect("<code>\(escapeHTML(code))</code>")
            }
            result = MarkdownHTMLSanitizer.sanitizeInlineHTML(
                protectedFirst,
                context: context,
                detailsCounter: detailsCounter,
                protect: protect,
                transformText: MarkdownHTMLSanitizer.escapeTextPreservingEntities
            )
        } else {
            let escaped = escapeHTML(withEmbedPlaceholders as String)
            result = replacingRegex(#"(\\[[:punct:]])|(?<!`)(`+)(?!`)(.+?)(?<!`)\2(?!`)|\$([^\s\$][^$\n]*?[^\s\$]|[^\s\$])\$"#, in: escaped) { groups in
                if !groups[1].isEmpty { return protect(String(groups[1].dropFirst())) }
                if !groups[4].isEmpty {
                    let tex = unescapeHTML(groups[4])
                    return protect(renderMath(tex, display: false))
                }
                var code = groups[3]
                if code.hasPrefix(" "), code.hasSuffix(" "), !code.allSatisfy(\.isWhitespace) {
                    code = String(code.dropFirst().dropLast())
                }
                return protect("<code>\(code)</code>")
            }
        }
        result = replacingRegex(#"!\[\[([^\[\]\n]+)\]\]"#, in: result) { groups in
            let rawInner = unescapeHTML(groups[1])
            let parts = rawInner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let ext = (target as NSString).pathExtension.lowercased()
            guard !target.isEmpty, WorkspaceLinkParser.isImageExtension(ext) else { return groups[0] }
            guard context.isInsideWorkspace else {
                return protect(groups[0])
            }
            let widthPt = parts.count > 1 ? Double(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) : nil
            let alt = (parts.count > 1 && widthPt == nil)
                ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                : URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
            return protect(renderImageElement(destination: target, alt: alt, widthPt: widthPt, isWikilink: true, rawSyntax: unescapeHTML(groups[0])))
        }
        result = replacingRegex(#"(!?)\[([^\[\]]*)\]\((&lt;[^<>\n]+?&gt;|[^\s\(\)]*(?:\([^\s\(\)]*\)[^\s\(\)]*)*)\)"#, in: result) { groups in
            let isImage = !groups[1].isEmpty
            guard let url = safeDestination(groups[3], image: isImage) else {
                return isImage ? groups[2] : groups[2]
            }
            if isImage {
                guard context.isInsideWorkspace || context.resolveImageURL != nil else {
                    context.onExternalDependency?()
                    return protect(groups[0])
                }
                let rawAlt = replacingRegex("\u{0007}[0-9]+\u{0007}", in: groups[2]) { _ in "" }
                let (altText, widthPt) = splitAltWidth(unescapeHTML(rawAlt))
                return protect(renderImageElement(destination: unescapeHTML(url), alt: escapeHTML(altText), widthPt: widthPt, isWikilink: false, rawSyntax: unescapeHTML(groups[0])))
            }
            let label = renderEmphasis(groups[2])
            let unescapedDest = unescapeHTML(url)
            let lower = unescapedDest.lowercased()
            if lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:") || unescapedDest.hasPrefix("#") {
                return protect("<a href=\"\(url)\">\(label)</a>")
            }
            if let meta = context.linkMeta(for: unescapedDest, isWikilink: false) {
                let unresolvedClass = meta.isResolved ? "" : " unresolved"
                let titleAttr = meta.tooltipPath.map { " title=\"\(escapeHTML($0))\"" } ?? ""
                return protect("<a class=\"md-note-link\(unresolvedClass)\" href=\"previewpp-mdlink:\(anchorToken(unescapedDest))\"\(titleAttr)>\(label)</a>")
            }
            return protect("<a href=\"\(url)\">\(label)</a>")
        }
        result = replacingRegex(#"\[([^\[\]]+)\]\[([^\[\]]*)\]"#, in: result) { groups in
            let key = referenceKey(groups[2].isEmpty ? groups[1] : groups[2])
            guard let target = references[key], let url = safeDestination(escapeHTML(target), image: false) else { return groups[0] }
            return protect("<a href=\"\(url)\">\(renderEmphasis(groups[1]))</a>")
        }
        result = replacingRegex(#"&lt;((?:https?://|mailto:)[^\s<>]+?)&gt;"#, in: result) { groups in
            guard let url = safeDestination(groups[1], image: false) else { return groups[0] }
            return protect("<a href=\"\(url)\">\(groups[1])</a>")
        }
        result = replacingRegex(#"\[\^([^\]]+)\]"#, in: result) { groups in
            let token = escapeHTML(anchorToken(groups[1]))
            return protect("<sup id=\"fnref-\(token)\"><a href=\"#fn-\(token)\">[\(groups[1])]</a></sup>")
        }
        result = replacingRegex(#"\[\[([^\]]+)\]\]"#, in: result) { groups in
            let parts = groups[1].split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = unescapeHTML(String(parts[0]))
            let label = String(parts.last ?? parts[0])
            guard !target.contains("\u{0007}") else { return groups[0] }
            if target.contains("#^") { return groups[0] }
            if !context.isInsideWorkspace {
                return protect("<a class=\"wikilink unresolved\" href=\"previewpp-note:\(anchorToken(target))\" title=\"Open a workspace to resolve links\">\(label)</a>")
            }
            if let meta = context.linkMeta(for: target, isWikilink: true) {
                let unresolvedClass = meta.isResolved ? "" : " unresolved"
                let titleAttr = meta.tooltipPath.map { " title=\"\(escapeHTML($0))\"" } ?? ""
                return protect("<a class=\"wikilink\(unresolvedClass)\" href=\"previewpp-note:\(anchorToken(target))\"\(titleAttr)>\(label)</a>")
            }
            return protect("<a class=\"wikilink\" href=\"previewpp-note:\(anchorToken(target))\">\(label)</a>")
        }
        result = replacingRegex(#"==([^=]+)=="#, in: result) { "<mark>\($0[1])</mark>" }
        result = replacingRegex(#"(?<!\S)#([A-Za-z][A-Za-z0-9_/-]*)"#, in: result) { "<span class=\"tag\">#\($0[1])</span>" }
        result = renderEmphasis(result)
        // Fragments may contain earlier tokens, so expand references in reverse insertion order.
        for (index, fragment) in protected.enumerated().reversed() {
            result = result.replacingOccurrences(of: "\u{0007}\(index)\u{0007}", with: fragment)
        }
        return result
    }

    private func safeDestination(_ destination: String, image: Bool) -> String? {
        var url = destination
        if url.hasPrefix("&lt;"), url.hasSuffix("&gt;") {
            url = String(url.dropFirst(4).dropLast(4))
        }
        guard !url.isEmpty, !url.contains("\\"), !url.contains("\u{0007}"),
              !url.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let head = url.prefix(while: { $0 != "/" && $0 != "?" && $0 != "#" })
        if let colon = head.firstIndex(of: ":") {
            let scheme = head[..<colon].lowercased()
            let allowed = image ? ["https", "http", "file"] : ["https", "http", "mailto"]
            guard allowed.contains(scheme) else { return nil }
        }
        return url
    }

    private func splitAltWidth(_ rawAlt: String) -> (String, Double?) {
        if let pipe = rawAlt.lastIndex(of: "|") {
            let suffix = String(rawAlt[rawAlt.index(after: pipe)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let width = Double(suffix), width > 0, width <= 10_000 {
                return (String(rawAlt[..<pipe]).trimmingCharacters(in: .whitespacesAndNewlines), width)
            }
        }
        return (rawAlt, nil)
    }

    private func renderImageElement(
        destination: String,
        alt: String,
        widthPt: Double?,
        isWikilink: Bool,
        rawSyntax: String
    ) -> String {
        let lower = destination.lowercased()
        let isRemote = lower.hasPrefix("https://") || lower.hasPrefix("http://")
        if isRemote {
            guard context.loadRemoteImages else {
                return MarkdownHTMLSanitizer.remoteContentPlaceholderHTML
            }
            let widthStyle = widthPt.map { " style=\"width: min(100%, \(Int($0))px);\"" } ?? ""
            return "<img src=\"\(escapeHTML(destination))\" alt=\"\(alt)\"\(widthStyle)>"
        }

        context.onExternalDependency?()
        // Preserve raw relative fallback when used standalone in tests with nil baseDirectoryURL and nil resolver.
        if !isWikilink && context.resolveImageURL == nil && baseDirectoryURL == nil {
            let widthStyle = widthPt.map { " style=\"width: min(100%, \(Int($0))px);\"" } ?? ""
            return "<img src=\"\(escapeHTML(destination))\" alt=\"\(alt)\"\(widthStyle)>"
        }

        let resolvedFile: URL?
        if let customResolver = context.resolveImageURL {
            resolvedFile = customResolver(destination, isWikilink)
        } else if let baseDirectoryURL {
            let decoded = destination.removingPercentEncoding ?? destination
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
            let filename = URL(fileURLWithPath: destination.removingPercentEncoding ?? destination).lastPathComponent
            let encoded = anchorToken(rawSyntax)
            return "<a class=\"image-click\" href=\"previewpp-missing-image:\(encoded)\"><span class=\"image-placeholder\" title=\"Missing image: \(escapeHTML(destination))\">🖼 Missing image: \(escapeHTML(filename))</span></a>"
        }

        var components = URLComponents()
        components.scheme = MarkdownLocalImages.scheme
        components.host = "local"
        components.path = resolvedFile.standardizedFileURL.path
        var sizeAttrs = ""
        var styleParts: [String] = []
        if let dims = MarkdownImageCache.readNaturalDimensions(at: resolvedFile) {
            components.queryItems = [URLQueryItem(name: "mtime", value: String(Int64(dims.mtime * 1000)))]
            let maxNatW = max(1, dims.width)
            if let widthPt {
                let capped = Int(widthPt)
                styleParts.append("width: min(100%, \(capped)px)")
            } else {
                styleParts.append("max-width: min(100%, \(maxNatW)px)")
            }
            sizeAttrs = " width=\"\(dims.width)\" height=\"\(dims.height)\""
        } else if let widthPt {
            styleParts.append("width: min(100%, \(Int(widthPt))px)")
        }
        let styleAttr = styleParts.isEmpty ? "" : " style=\"\(styleParts.joined(separator: "; ")); height: auto;\""
        let src = escapeHTML(components.string ?? "")
        let encodedPath = anchorToken(resolvedFile.standardizedFileURL.path)
        return "<a class=\"image-click\" href=\"previewpp-image-click:\(encodedPath)\"><img src=\"\(src)\" alt=\"\(alt)\"\(sizeAttrs)\(styleAttr)></a>"
    }

    private func localImageSource(_ escaped: String) -> String? {
        guard let baseDirectoryURL,
              let file = URL(string: unescapeHTML(escaped), relativeTo: baseDirectoryURL)?.absoluteURL,
              file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost" else { return nil }
        var components = URLComponents()
        components.scheme = MarkdownLocalImages.scheme
        components.host = "local"
        components.path = file.standardizedFileURL.path
        return components.string.map(escapeHTML)
    }

    private func renderEmphasis(_ text: String) -> String {
        var result = text
        for (pattern, before, after) in Self.emphasis {
            result = replacingRegex(pattern, in: result) { "\(before)\($0[1])\(after)" }
        }
        return result
    }

    private static let emphasis: [(String, String, String)] = [
        (#"\*\*\*([^*]+)\*\*\*"#, "<em><strong>", "</strong></em>"),
        (#"\*\*([^*]+)\*\*"#, "<strong>", "</strong>"),
        (#"(?<![\p{L}\p{N}_])__([^_]+)__(?![\p{L}\p{N}_])"#, "<strong>", "</strong>"),
        (#"(?<![\p{L}\p{N}_])_([^_]+)_(?![\p{L}\p{N}_])"#, "<em>", "</em>"),
        (#"\*([^*]+)\*"#, "<em>", "</em>"),
        (#"~~([^~]+)~~"#, "<del>", "</del>")
    ]

    private static let inlineMarkers: Set<UInt8> = [33, 35, 36, 42, 60, 61, 91, 92, 95, 96, 126]

    private func unescapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
