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
        lineBreak: String = "\n",
        detailsCounter: MarkdownHTMLSanitizer.DetailsCounter = MarkdownHTMLSanitizer.DetailsCounter()
    ) -> String {
        let source = text.replacingOccurrences(of: "\u{0007}", with: "\u{fffd}").replacingOccurrences(of: "\u{0006}", with: "\u{fffd}")
        guard text.utf8.count <= 100_000,
              text.utf8.contains(where: Self.inlineMarkers.contains) || text.contains("://") else {
            return (context.renderHTML ? MarkdownHTMLSanitizer.escapeTextPreservingEntities(source) : escapeHTML(source))
                .replacingOccurrences(of: "\n", with: lineBreak)
        }

        // Protect HTML fragments until all Markdown transformations have finished.
        // A token ends in another mark than it starts with, or the 2 of `H<sub>2</sub>O` would look like one.
        var protected: [String] = []
        // What the names of reference links are made of: `[`code`]` leads to where "[`code`]: address" says.
        var written: [Int: String] = [:]
        func referenceName(_ text: String) -> String {
            referenceKey(unescapeHTML(replacingRegex("\u{0007}([0-9]+)\u{0006}", in: text) { token in Int(token[1]).flatMap { written[$0] } ?? "" }))
        }
        func protect(_ html: String) -> String {
            defer { protected.append(html) }
            return "\u{0007}\(protected.count)\u{0006}"
        }

        let withEmbedPlaceholders = NSMutableString(string: source)
        for embed in MarkdownPDFEmbed.parse(source).reversed() {
            let label = escapeHTML(URL(fileURLWithPath: embed.path).lastPathComponent)
            // Only the PDFs of the note itself get a viewer laid over them.
            if !context.embedPath.isEmpty {
                withEmbedPlaceholders.replaceCharacters(in: embed.range, with: protect("<span>\(label)</span>"))
                continue
            }
            let syntax = escapeHTML(embed.source)
            let html = "<span data-preview-pdf-embed=\"\(syntax)\" style=\"height: \(embed.height)px\">\(label)</span>"
            withEmbedPlaceholders.replaceCharacters(in: embed.range, with: protect(html))
        }

        var result: String
        if context.renderHTML {
            let protectedFirst = replacingRegex(Self.literalPattern, in: withEmbedPlaceholders as String) { groups in
                if !groups[1].isEmpty { return protect(escapeHTML(String(groups[1].dropFirst()))) }
                if !groups[4].isEmpty {
                    return protect(renderInlineMath(groups[4]))
                }
                var code = groups[3]
                if code.hasPrefix(" "), code.hasSuffix(" "), !code.allSatisfy(\.isWhitespace) {
                    code = String(code.dropFirst().dropLast())
                }
                written[protected.count] = escapeHTML(groups[0])
                return protect("<code>\(escapeHTML(code))</code>")
            }
            result = MarkdownHTMLSanitizer.sanitizeInlineHTML(
                // `[Text](<My file.md>)` holds an address, not a tag.
                replacingRegex(#"\]\(<([^<>\n]+)>"#, in: protectedFirst) { "](&lt;\($0[1])&gt;" },
                context: context,
                detailsCounter: detailsCounter,
                protect: protect,
                transformText: MarkdownHTMLSanitizer.escapeTextPreservingEntities
            )
        } else {
            let escaped = escapeHTML(withEmbedPlaceholders as String)
            result = replacingRegex(Self.literalPattern, in: escaped) { groups in
                if !groups[1].isEmpty { return protect(String(groups[1].dropFirst())) }
                if !groups[4].isEmpty {
                    return protect(renderInlineMath(unescapeHTML(groups[4])))
                }
                var code = groups[3]
                if code.hasPrefix(" "), code.hasSuffix(" "), !code.allSatisfy(\.isWhitespace) {
                    code = String(code.dropFirst().dropLast())
                }
                written[protected.count] = groups[0]
                return protect("<code>\(code)</code>")
            }
        }
        result = replacingRegex(#"!\[\[([^\[\]\n]+)\]\]"#, in: result) { groups in
            let rawInner = unescapeHTML(groups[1])
            let parts = rawInner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            let ext = (target as NSString).pathExtension.lowercased()
            guard !target.isEmpty else { return groups[0] }
            // Another file that has no place inside a line is a link there.
            guard WorkspaceLinkParser.isImageExtension(ext) else { return String(groups[0].dropFirst()) }
            guard context.isInsideWorkspace else {
                return protect(groups[0])
            }
            let widthPt = parts.count > 1 ? Double(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)) : nil
            let alt = (parts.count > 1 && widthPt == nil)
                ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                : URL(fileURLWithPath: target).deletingPathExtension().lastPathComponent
            return protect(renderImageElement(destination: target, alt: alt, widthPt: widthPt, isWikilink: true, rawSyntax: unescapeHTML(groups[0])))
        }
        result = replacingRegex(#"(!?)\[([^\[\]]*)\]\((&lt;[^<>\n]+?&gt;|[^\s\(\)]*(?:\([^\s\(\)]*\)[^\s\(\)]*)*)(?:\s+(?:&quot;(?:(?!&quot;).)*&quot;|&#39;(?:(?!&#39;).)*&#39;|["'][^"']*["']))?\)"#, in: result) { groups in
            let isImage = !groups[1].isEmpty
            guard let url = safeDestination(groups[3], image: isImage) else {
                return isImage ? groups[2] : groups[2]
            }
            if isImage {
                guard context.isInsideWorkspace || context.resolveImageURL != nil else {
                    context.onExternalDependency?()
                    return protect(groups[0])
                }
                // An escaped character belongs to the description. Code, math and other markup can't be shown there.
                let rawAlt = replacingRegex("\u{0007}([0-9]+)\u{0006}", in: groups[2]) { token in
                    Int(token[1]).map { protected[$0] }.flatMap { $0.hasPrefix("<") ? nil : $0 } ?? ""
                }
                let (altText, widthPt) = splitAltWidth(unescapeHTML(rawAlt))
                return protect(renderImageElement(destination: unescapeHTML(url), alt: escapeHTML(altText), widthPt: widthPt, isWikilink: false, rawSyntax: unescapeHTML(groups[0])))
            }
            let label = MarkdownStructure.renderEmphasis(groups[2])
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
            let key = referenceName(groups[2].isEmpty ? groups[1] : groups[2])
            guard let target = references[key], let url = safeDestination(escapeHTML(target), image: false) else { return groups[0] }
            return protect("<a href=\"\(url)\">\(MarkdownStructure.renderEmphasis(groups[1]))</a>")
        }
        result = replacingRegex(#"(?<![!\[\]])\[([^\[\]^][^\[\]]*)\](?![\[(:\]])"#, in: result) { groups in
            guard let target = references[referenceName(groups[1])], let url = safeDestination(escapeHTML(target), image: false) else { return groups[0] }
            return protect("<a href=\"\(url)\">\(MarkdownStructure.renderEmphasis(groups[1]))</a>")
        }
        result = replacingRegex(#"&lt;((?:https?://|mailto:)[^\s<>]+?)&gt;"#, in: result) { groups in
            guard let url = safeDestination(groups[1], image: false) else { return groups[0] }
            return protect("<a href=\"\(url)\">\(groups[1])</a>")
        }
        result = replacingRegex(#"\[\^([^\]\n]+)\]"#, in: result) { groups in
            let token = escapeHTML(anchorToken(groups[1]))
            return protect("<sup id=\"fnref-\(token)\"><a href=\"#fn-\(token)\">[\(groups[1])]</a></sup>")
        }
        result = replacingRegex(#"\[\[([^\]\n]+)\]\]"#, in: result) { groups in
            let parts = groups[1].split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let target = unescapeHTML(String(parts[0]))
            var label = String(parts.last ?? parts[0])
            // `Note#^id` names a block nobody has to read about.
            if parts.count == 1, let id = label.range(of: "#^") { label = id.lowerBound == label.startIndex ? "^" + label[id.upperBound...] : String(label[..<id.lowerBound]) }
            guard !target.contains("\u{0007}") else { return groups[0] }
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
        // The text of a link written in HTML is not a link of its own.
        if result.contains("://"), !protected.contains(where: { $0.hasPrefix("<a ") && !$0.contains("</a>") }) {
            result = replacingRegex(Self.addressPattern, in: result) { groups in
                var address = Substring(groups[0])
                while let last = address.last, ".,:;!?'*_~]|".contains(last) && !address.hasSuffix("&amp;")
                        || last == ")" && address.filter({ $0 == ")" }).count > address.filter({ $0 == "(" }).count { address.removeLast() }
                guard !address.hasSuffix("/") || address.count > 8, let url = safeDestination(String(address), image: false) else { return groups[0] }
                return protect("<a href=\"\(url)\">\(address)</a>") + groups[0].dropFirst(address.count)
            }
        }
        result = replacingRegex(MarkdownInlinePattern.highlight, in: result) { "<mark>\($0[1])</mark>" }
        result = replacingRegex(WorkspaceLinkParser.tagPattern, in: result) { "<span class=\"tag\">#\($0[1])</span>" }
        result = MarkdownStructure.renderEmphasis(result)
        result = result.replacingOccurrences(of: "\n", with: lineBreak)
        // Fragments may contain earlier tokens, so expand references in reverse insertion order.
        for (index, fragment) in protected.enumerated().reversed() {
            result = result.replacingOccurrences(of: "\u{0007}\(index)\u{0006}", with: fragment)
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

        let resolvedFile = context.localImageFile(destination, isWikilink: isWikilink, relativeTo: baseDirectoryURL)

        guard let resolvedFile, FileManager.default.fileExists(atPath: resolvedFile.path) else {
            let filename = URL(fileURLWithPath: destination.removingPercentEncoding ?? destination).lastPathComponent
            if context.readsOnlyTheNote { return "<span class=\"image-placeholder\">🖼 \(escapeHTML(filename))</span>" }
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

    /// What Markdown must leave alone: an escaped character (1), code (2 and 3) or math (4).
    private static let literalPattern =
        #"(\#(MarkdownInlinePattern.escape))|(?<!`)(`+)(?!`)((?s:.)+?)(?<!`)\2(?!`)|(\$\$[^$\n]+\$\$|\#(MarkdownInlinePattern.math))"#

    /// An address written without brackets, up to a space, a mark of HTML or an earlier token.
    private static let addressPattern = #"(?<![\p{L}\p{N}])https?://(?:(?!&(?:lt|gt|quot|#39);)[^\s<>\u0007])+"#

    /// `$…$`, or `$$…$$` among other text, which is as large as on a line of its own.
    private func renderInlineMath(_ source: String) -> String {
        guard source.hasPrefix("$$") else { return renderMath(String(source.dropFirst().dropLast()), display: false) }
        return renderMath("\\displaystyle " + source.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespaces), display: false)
    }

    private static let inlineMarkers: Set<UInt8> = [33, 35, 36, 42, 60, 61, 91, 92, 95, 96, 126]

    private func unescapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
