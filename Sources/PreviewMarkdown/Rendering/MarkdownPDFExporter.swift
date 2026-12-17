import AppKit
import Foundation
import PDFKit
import PreviewCore
import WebKit

/// Renders Markdown into paginated vector PDFs via WebKit's native print pipeline without network calls.
public enum MarkdownPDFExporter {
    @MainActor
    private static let printWorld = WKContentWorld.world(name: "PreviewPlusPlus.PDFExport")

    public static func cleanTitleBaseName(from fileName: String) -> String {
        let lower = fileName.lowercased()
        if lower.hasSuffix(".markdown") {
            return String(fileName.dropLast(".markdown".count))
        }
        if lower.hasSuffix(".md") {
            return String(fileName.dropLast(".md".count))
        }
        return fileName
    }

    public static func extractFirstH1(from markdown: String) -> String? {
        let lines = normalizedLines(markdown)
        var index = skipLeadingFrontmatter(in: lines)
        var inFenceChar: Character?
        var inFenceCount = 0

        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if let (char, count) = fenceMarker(in: trimmed) {
                if inFenceChar == nil {
                    inFenceChar = char
                    inFenceCount = count
                } else if inFenceChar == char, count >= inFenceCount, trimmed.allSatisfy({ $0 == char }) {
                    inFenceChar = nil
                    inFenceCount = 0
                }
                index += 1
                continue
            }
            if inFenceChar != nil {
                index += 1
                continue
            }
            if let atx = parseATXH1(trimmed) {
                return atx
            }
            if !trimmed.isEmpty,
               index + 1 < lines.count,
               isSetextH1Underline(lines[index + 1]),
               !trimmed.hasPrefix("#") {
                return trimmed
            }
            index += 1
        }
        return nil
    }

    public static func resolveDocumentTitle(
        markdown: String,
        fileName: String,
        options: MarkdownPDFExportOptions
    ) -> (title: String, stripLeadingH1: Bool) {
        guard options.includeTitle else { return ("", false) }
        let baseName = cleanTitleBaseName(from: fileName)
        let candidate: String
        switch options.titleSource {
        case .fileName:
            candidate = baseName
        case .firstHeading:
            candidate = extractFirstH1(from: markdown) ?? baseName
        }
        let resolved = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolved.isEmpty else { return ("", false) }

        if let firstH1 = leadingFirstBlockH1(in: markdown),
           firstH1.text.compare(resolved, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            return (resolved, true)
        }
        return (resolved, false)
    }

    public static func renderPrintHTML(
        markdown: String,
        fileName: String,
        baseDirectoryURL: URL? = nil,
        workspaceRootURL: URL? = nil,
        isInsideWorkspace: Bool = true,
        loadRemoteImages: Bool = false,
        renderHTML: Bool = true,
        options: MarkdownPDFExportOptions = .default,
        isAppDarkMode: Bool = false,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil
    ) -> String {
        let titleInfo = resolveDocumentTitle(markdown: markdown, fileName: fileName, options: options)
        let effectiveMarkdown = titleInfo.stripLeadingH1 ? removingLeadingH1(from: markdown) : markdown
        let context = MarkdownHTMLRenderContext(
            baseDirectoryURL: baseDirectoryURL,
            workspaceRootURL: workspaceRootURL,
            isInsideWorkspace: isInsideWorkspace,
            loadRemoteImages: loadRemoteImages,
            contentWidth: .fullWidth,
            renderHTML: renderHTML,
            resolveImageURL: resolveImageURL,
            resolveLinkMeta: resolveLinkMeta
        )
        var html = MarkdownHTMLRenderer(context: context).renderDocument(
            effectiveMarkdown,
            title: titleInfo.title.isEmpty ? fileName : titleInfo.title
        )

        if options.includeTitle, !titleInfo.title.isEmpty {
            let escaped = escapeHTMLText(titleInfo.title)
            let titleHeader = "<header class=\"print-doc-title\"><h1>\(escaped)</h1></header>\n"
            html = html.replacingOccurrences(of: "<main>\n", with: "<main>\n\(titleHeader)")
        }

        if options.showURLsAsFootnotes {
            html = appendingURLFootnotes(in: html)
        }

        let printCSS = buildPrintCSS(options: options, isAppDarkMode: isAppDarkMode)
        let printStyleTag = "<style id=\"previewpp-print-style\">\n\(printCSS)\n</style>\n</head>"
        return html.replacingOccurrences(of: "</head>", with: printStyleTag)
    }

    @MainActor
    public static func generatePDFData(
        markdown: String,
        fileName: String,
        baseDirectoryURL: URL? = nil,
        workspaceRootURL: URL? = nil,
        allowedImageRoots: [URL]? = nil,
        isInsideWorkspace: Bool = true,
        loadRemoteImages: Bool = false,
        renderHTML: Bool = true,
        options: MarkdownPDFExportOptions = .default,
        resolveImageURL: (@Sendable (String, Bool) -> URL?)? = nil,
        resolveLinkMeta: (@Sendable (String, Bool) -> MarkdownResolvedLinkMeta)? = nil,
        onProgress: ((Double, String) -> Void)? = nil
    ) async throws -> Data {
        try Task.checkCancellation()
        onProgress?(0.1, "Preparing layout…")

        let appDark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let html = renderPrintHTML(
            markdown: markdown,
            fileName: fileName,
            baseDirectoryURL: baseDirectoryURL,
            workspaceRootURL: workspaceRootURL,
            isInsideWorkspace: isInsideWorkspace,
            loadRemoteImages: loadRemoteImages,
            renderHTML: renderHTML,
            options: options,
            isAppDarkMode: appDark,
            resolveImageURL: resolveImageURL,
            resolveLinkMeta: resolveLinkMeta
        )

        let paperSize = options.resolvedPaperSize
        let margins = options.resolvedMarginsPoints
        let printableWidth = max(160, paperSize.width - margins.left - margins.right)
        let printableHeight = max(200, paperSize.height - margins.top - margins.bottom)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let imageHandler = MarkdownLocalImages(originalResolution: true)
        imageHandler.setAllowedRoots(allowedImageRoots ?? workspaceRootURL.map { [$0] })
        config.setURLSchemeHandler(imageHandler, forURLScheme: MarkdownLocalImages.scheme)

        let webView = WKWebView(
            frame: NSRect(x: 0, y: 0, width: printableWidth, height: printableHeight),
            configuration: config
        )
        let useDarkAppearance = options.theme == .matchApp && appDark
        webView.appearance = NSAppearance(named: useDarkAppearance ? .darkAqua : .aqua)
        defer {
            webView.navigationDelegate = nil
        }

        let loader = OffscreenWebViewLoadDelegate()
        webView.navigationDelegate = loader
        try await loader.load(html: html, baseURL: baseDirectoryURL, in: webView)
        try Task.checkCancellation()

        onProgress?(0.35, "Rendering diagrams & math…")
        if MermaidPreview.hasDiagrams(html) {
            try? await MermaidPreview.render(in: webView)
            try Task.checkCancellation()
        }
        if MathJaxPreview.hasMath(html) {
            try? await MathJaxPreview.render(in: webView)
            try Task.checkCancellation()
        }

        onProgress?(0.6, "Adjusting tables & page breaks…")
        try await applyTableScaling(
            in: webView,
            printableWidth: printableWidth,
            scaleTablesToFit: options.scaleTablesToFit,
            tableScalePercent: options.tableScalePercent
        )
        try await Task.sleep(for: .milliseconds(40))
        try Task.checkCancellation()

        let layoutMetrics = try await computePageSlices(in: webView, printableHeight: printableHeight)
        try Task.checkCancellation()

        onProgress?(0.74, "Capturing vector document…")
        let pdfConfig = WKPDFConfiguration()
        pdfConfig.rect = CGRect(x: 0, y: 0, width: printableWidth, height: layoutMetrics.totalHeight)
        let continuousData = try await webView.pdf(configuration: pdfConfig)
        try Task.checkCancellation()

        guard let sourceDoc = PDFDocument(data: continuousData),
              let sourcePage = sourceDoc.page(at: 0),
              let cgSourcePage = sourcePage.pageRef else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let pageBackgroundColor = resolvedPageBackgroundCGColor(options: options, isAppDarkMode: appDark)
        let paginatedData = try paginateVectorPDF(
            sourcePage: sourcePage,
            cgSourcePage: cgSourcePage,
            slices: layoutMetrics.slices,
            paperSize: paperSize,
            margins: margins,
            printableWidth: printableWidth,
            printableHeight: printableHeight,
            backgroundColor: pageBackgroundColor,
            onProgress: onProgress
        )

        onProgress?(0.94, "Finalizing metadata & page numbers…")
        guard let pdfDoc = PDFDocument(data: paginatedData) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let titleInfo = resolveDocumentTitle(markdown: markdown, fileName: fileName, options: options)
        let effectiveTitle = options.metadataTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (titleInfo.title.isEmpty ? cleanTitleBaseName(from: fileName) : titleInfo.title)
            : options.metadataTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveAuthor = options.metadataAuthor.trimmingCharacters(in: .whitespacesAndNewlines)

        var attrs = pdfDoc.documentAttributes ?? [:]
        if !effectiveTitle.isEmpty {
            attrs[PDFDocumentAttribute.titleAttribute] = effectiveTitle
        }
        if !effectiveAuthor.isEmpty {
            attrs[PDFDocumentAttribute.authorAttribute] = effectiveAuthor
        }
        pdfDoc.documentAttributes = attrs

        stampHeadersAndPageNumbers(
            on: pdfDoc,
            options: options,
            headerTitle: effectiveTitle,
            margins: margins,
            isDarkBackground: useDarkAppearance
        )

        guard let stampedData = pdfDoc.dataRepresentation() else {
            throw CocoaError(.fileWriteUnknown)
        }
        onProgress?(1.0, "Ready")
        return try MarkdownPDFConversion.pdfData(stampedData, preserving: markdown)
    }

    // MARK: - Title & H1 Helpers

    private static func normalizedLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    private static func skipLeadingFrontmatter(in lines: [String]) -> Int {
        guard let first = lines.first?.trimmingCharacters(in: .whitespaces), first == "---" else { return 0 }
        var idx = 1
        while idx < lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                return idx + 1
            }
            idx += 1
        }
        return 0
    }

    private static func fenceMarker(in trimmedLine: String) -> (Character, Int)? {
        guard let first = trimmedLine.first, first == "`" || first == "~" else { return nil }
        let count = trimmedLine.prefix(while: { $0 == first }).count
        return count >= 3 ? (first, count) : nil
    }

    private static func parseATXH1(_ trimmedLine: String) -> String? {
        guard trimmedLine.hasPrefix("#") else { return nil }
        let hashes = trimmedLine.prefix(while: { $0 == "#" }).count
        guard hashes == 1 else { return nil }
        let after = trimmedLine.dropFirst(1)
        guard let firstAfter = after.first, firstAfter == " " || firstAfter == "\t" else { return nil }
        var content = after.trimmingCharacters(in: .whitespaces)
        while content.hasSuffix("#") {
            let withoutTrailing = content.dropLast()
            if withoutTrailing.last == " " || withoutTrailing.last == "\t" || withoutTrailing.isEmpty {
                content = withoutTrailing.trimmingCharacters(in: .whitespaces)
            } else {
                break
            }
        }
        return content.isEmpty ? nil : content
    }

    private static func isSetextH1Underline(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed.allSatisfy { $0 == "=" }
    }

    private static func leadingFirstBlockH1(in markdown: String) -> (text: String, lineRange: Range<Int>)? {
        let lines = normalizedLines(markdown)
        var idx = skipLeadingFrontmatter(in: lines)
        while idx < lines.count, lines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
            idx += 1
        }
        guard idx < lines.count else { return nil }
        let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
        if let atx = parseATXH1(trimmed) {
            return (atx, idx..<(idx + 1))
        }
        if idx + 1 < lines.count, isSetextH1Underline(lines[idx + 1]), !trimmed.hasPrefix("#") {
            return (trimmed, idx..<(idx + 2))
        }
        return nil
    }

    private static func removingLeadingH1(from markdown: String) -> String {
        guard let match = leadingFirstBlockH1(in: markdown) else { return markdown }
        var lines = normalizedLines(markdown)
        lines.removeSubrange(match.lineRange)
        return lines.joined(separator: "\n")
    }

    // MARK: - Print CSS & Footnotes

    private static func buildPrintCSS(options: MarkdownPDFExportOptions, isAppDarkMode: Bool) -> String {
        let themeVariables: String
        let extraThemeRules: String
        switch options.theme {
        case .light:
            themeVariables = """
            :root {
                color-scheme: light !important;
                --bg: #ffffff;
                --surface: #f4f3ef;
                --text: #1f2328;
                --muted: #59636e;
                --border: rgba(0, 0, 0, 0.14);
                --accent: #2d5f78;
                --code-bg: rgba(120, 130, 140, 0.11);
                --quote-bar: #6f8f7f;
            }
            """
            extraThemeRules = ""
        case .matchApp:
            if isAppDarkMode {
                themeVariables = """
                :root {
                    color-scheme: dark !important;
                    --bg: #181a1c;
                    --surface: #202326;
                    --text: #e3e5e8;
                    --muted: #9aa1aa;
                    --border: rgba(255, 255, 255, 0.14);
                    --accent: #74a9c4;
                    --code-bg: rgba(255, 255, 255, 0.08);
                    --quote-bar: #6e9482;
                }
                """
            } else {
                themeVariables = """
                :root {
                    color-scheme: light !important;
                    --bg: #faf9f6;
                    --surface: #f2f0ea;
                    --text: #25272a;
                    --muted: #666b73;
                    --border: rgba(0, 0, 0, 0.12);
                    --accent: #3d6b82;
                    --code-bg: rgba(120, 130, 140, 0.11);
                    --quote-bar: #88a496;
                }
                """
            }
            extraThemeRules = ""
        case .printFriendly:
            themeVariables = """
            :root {
                color-scheme: light !important;
                --bg: #ffffff;
                --surface: #ffffff;
                --text: #000000;
                --muted: #333333;
                --border: #999999;
                --accent: #000000;
                --code-bg: transparent;
                --quote-bar: #555555;
            }
            """
            extraThemeRules = """
            html, body, main, pre, code, th, td, blockquote, .callout, details, kbd, mark, .tag, .wikilink {
                background: #ffffff !important;
                background-color: #ffffff !important;
                color: #000000 !important;
            }
            pre, .callout, details {
                border: 1px solid #999999 !important;
            }
            code {
                border: 1px solid #cccccc !important;
            }
            a {
                color: #000000 !important;
                text-decoration: underline !important;
            }
            """
        }

        let codeWrapCSS = options.wrapCodeLines
            ? """
              white-space: pre-wrap !important;
              overflow-wrap: anywhere !important;
              word-break: break-word !important;
              """
            : """
              white-space: pre !important;
              overflow-x: hidden !important;
              """

        let fixedTableCSS = options.scaleTablesToFit
            ? ""
            : "table { zoom: \(String(format: "%.2f", min(max(options.tableScalePercent, 50), 100) / 100.0)); }"

        return """
        @page { margin: 0; }
        \(themeVariables)
        html, body {
            margin: 0 !important;
            padding: 0 !important;
            width: 100% !important;
            background: var(--bg) !important;
            color: var(--text) !important;
            font-size: \(String(format: "%.1f", options.fontSize.bodyPointSize))px !important;
            -webkit-print-color-adjust: exact;
            print-color-adjust: exact;
        }
        main {
            max-width: none !important;
            width: 100% !important;
            margin: 0 !important;
            padding: 0 !important;
        }
        .print-doc-title h1 {
            margin-top: 0 !important;
            margin-bottom: 0.7em !important;
            font-size: 2.0em !important;
        }
        h1, h2, h3, h4, h5, h6 {
            break-after: avoid;
            page-break-after: avoid;
        }
        tr, pre, blockquote, figure, img, .callout, details, .mermaid, .math-display {
            break-inside: avoid;
            page-break-inside: avoid;
        }
        pre, pre code {
            \(codeWrapCSS)
        }
        .table-scroll {
            overflow: visible !important;
            border: 0 !important;
            border-radius: 0 !important;
            margin: 1.1em 0 !important;
        }
        .table-scroll > table {
            border: 1px solid var(--border) !important;
            border-radius: 8px !important;
            overflow: hidden !important;
            margin: 0 !important;
            width: 100% !important;
        }
        \(fixedTableCSS)
        img, svg {
            max-width: 100% !important;
            height: auto !important;
        }
        .remote-load-button { display: none !important; }
        .url-footnote-ref {
            font-size: 0.75em;
            color: var(--muted);
            margin-left: 2px;
        }
        .url-footnotes {
            margin-top: 2em;
            font-size: 0.88em;
            color: var(--muted);
            word-break: break-all;
        }
        .url-footnotes h2 {
            font-size: 1.1em;
            margin-bottom: 0.5em;
        }
        \(extraThemeRules)
        """
    }

    private static func escapeHTMLText(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func appendingURLFootnotes(in html: String) -> String {
        guard let mainStart = html.range(of: "<main>"),
              let mainEnd = html.range(of: "</main>", range: mainStart.upperBound..<html.endIndex) else {
            return html
        }
        var mainContent = String(html[mainStart.upperBound..<mainEnd.lowerBound])
        guard let linkRegex = try? NSRegularExpression(
            pattern: "<a\\b[^>]*\\bhref=\"([^\"]+)\"[^>]*>.*?</a>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return html
        }

        // Skip <pre>...</pre> blocks so code examples never receive footnote annotations.
        let preRanges = (try? NSRegularExpression(pattern: "<pre\\b[^>]*>.*?</pre>", options: [.caseInsensitive, .dotMatchesLineSeparators]))?
            .matches(in: mainContent, range: NSRange(mainContent.startIndex..., in: mainContent))
            .map(\.range) ?? []

        var urlNumbers: [String: Int] = [:]
        var orderedURLs: [String] = []
        let matches = linkRegex.matches(in: mainContent, range: NSRange(mainContent.startIndex..., in: mainContent))
        var insertions: [(location: Int, number: Int)] = []

        for match in matches {
            let fullRange = match.range
            if preRanges.contains(where: { NSIntersectionRange($0, fullRange).length > 0 }) {
                continue
            }
            guard let hrefRange = Range(match.range(at: 1), in: mainContent) else { continue }
            let rawHref = String(mainContent[hrefRange])
                .replacingOccurrences(of: "&amp;", with: "&")
            let lower = rawHref.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:") else {
                continue
            }
            let number: Int
            if let existing = urlNumbers[rawHref] {
                number = existing
            } else {
                number = orderedURLs.count + 1
                urlNumbers[rawHref] = number
                orderedURLs.append(rawHref)
            }
            insertions.append((fullRange.upperBound, number))
        }

        guard !orderedURLs.isEmpty else { return html }

        let mutable = NSMutableString(string: mainContent)
        for item in insertions.reversed() {
            mutable.insert("<sup class=\"url-footnote-ref\">[\(item.number)]</sup>", at: item.location)
        }
        mainContent = mutable as String

        let listItems = orderedURLs.map { url in
            let escaped = escapeHTMLText(url)
            return "<li><a href=\"\(escaped)\">\(escaped)</a></li>"
        }.joined(separator: "\n")
        mainContent += "\n<section class=\"url-footnotes\">\n<hr>\n<h2>Links</h2>\n<ol>\n\(listItems)\n</ol>\n</section>\n"

        var updated = html
        updated.replaceSubrange(mainStart.upperBound..<mainEnd.lowerBound, with: mainContent)
        return updated
    }

    // MARK: - WebKit Table Scaling & PDF Stamping

    @MainActor
    private static func applyTableScaling(
        in webView: WKWebView,
        printableWidth: CGFloat,
        scaleTablesToFit: Bool,
        tableScalePercent: Double
    ) async throws {
        let userScale = min(max(tableScalePercent, 50), 100) / 100.0
        _ = try? await webView.callAsyncJavaScript(#"""
        const tables = [...document.querySelectorAll('table')];
        for (const table of tables) {
            table.style.zoom = '';
            const naturalWidth = Math.max(table.scrollWidth, table.getBoundingClientRect().width);
            if (!naturalWidth || naturalWidth <= 0) continue;
            if (scaleToFit) {
                if (naturalWidth > maxWidth) {
                    const fitRatio = Math.max(0.35, maxWidth / naturalWidth);
                    table.style.zoom = String(fitRatio);
                }
            } else {
                const maxAllowed = naturalWidth > maxWidth ? Math.max(0.35, maxWidth / naturalWidth) : 1.0;
                const applied = Math.min(fixedScale, maxAllowed);
                if (applied < 0.999) {
                    table.style.zoom = String(applied);
                }
            }
        }
        return true;
        """#, arguments: [
            "maxWidth": Double(printableWidth),
            "scaleToFit": scaleTablesToFit,
            "fixedScale": userScale
        ], in: nil, contentWorld: printWorld)
    }

    private struct PageSlice {
        let y: CGFloat
        let height: CGFloat
    }

    @MainActor
    private static func computePageSlices(
        in webView: WKWebView,
        printableHeight: CGFloat
    ) async throws -> (totalHeight: CGFloat, slices: [PageSlice]) {
        let raw = try await webView.callAsyncJavaScript(#"""
        const totalHeight = Math.ceil(Math.max(
            document.documentElement.scrollHeight,
            document.body.scrollHeight,
            printableHeight
        ));
        const avoidSelectors = 'tr, pre, blockquote, figure, img, .callout, details, .mermaid, .math-display';
        const avoidRects = [...document.querySelectorAll(avoidSelectors)].map(el => {
            const r = el.getBoundingClientRect();
            return { top: r.top + window.scrollY, bottom: r.bottom + window.scrollY };
        }).filter(r => r.bottom > r.top);

        const headingRects = [...document.querySelectorAll('h1, h2, h3, h4, h5, h6')].map(el => {
            const r = el.getBoundingClientRect();
            return { top: r.top + window.scrollY, bottom: r.bottom + window.scrollY };
        }).filter(r => r.bottom > r.top);

        const slices = [];
        let y = 0;
        const headingGuard = Math.min(96, printableHeight * 0.25);

        while (y < totalHeight - 0.5) {
            let nextY = Math.min(totalHeight, y + printableHeight);
            if (nextY < totalHeight) {
                for (const h of headingRects) {
                    if (h.top > y + 16 && h.bottom <= nextY && (nextY - h.top) < headingGuard) {
                        const cut = Math.floor(h.top);
                        if (cut > y + 16 && cut < nextY) {
                            nextY = cut;
                        }
                    }
                }
                for (const a of avoidRects) {
                    if (a.top < nextY && a.bottom > nextY && a.top > y + 16 && (a.bottom - a.top) <= printableHeight) {
                        const cut = Math.floor(a.top);
                        if (cut > y + 16 && cut < nextY) {
                            nextY = cut;
                        }
                    }
                }
                if (nextY <= y + 16) {
                    nextY = Math.min(totalHeight, y + printableHeight);
                }
            }
            slices.push([y, Math.max(1, nextY - y)]);
            y = nextY;
        }
        return { totalHeight, slices };
        """#, arguments: ["printableHeight": Double(printableHeight)], in: nil, contentWorld: printWorld)

        guard let dict = raw as? [String: Any],
              let totalNumber = dict["totalHeight"] as? NSNumber,
              let rawSlices = dict["slices"] as? [[NSNumber]] else {
            return (printableHeight, [PageSlice(y: 0, height: printableHeight)])
        }

        let totalHeight = max(CGFloat(totalNumber.doubleValue), printableHeight)
        let slices = rawSlices.compactMap { pair -> PageSlice? in
            guard pair.count == 2 else { return nil }
            let y = max(0, CGFloat(pair[0].doubleValue))
            let height = max(1, CGFloat(pair[1].doubleValue))
            return PageSlice(y: y, height: height)
        }
        return (totalHeight, slices.isEmpty ? [PageSlice(y: 0, height: printableHeight)] : slices)
    }

    private static func resolvedPageBackgroundCGColor(
        options: MarkdownPDFExportOptions,
        isAppDarkMode: Bool
    ) -> CGColor {
        switch options.theme {
        case .light, .printFriendly:
            return NSColor.white.cgColor
        case .matchApp:
            return isAppDarkMode
                ? NSColor(srgbRed: 0x18 / 255.0, green: 0x1a / 255.0, blue: 0x1c / 255.0, alpha: 1).cgColor
                : NSColor(srgbRed: 0xfa / 255.0, green: 0xf9 / 255.0, blue: 0xf6 / 255.0, alpha: 1).cgColor
        }
    }

    private static func paginateVectorPDF(
        sourcePage: PDFPage,
        cgSourcePage: CGPDFPage,
        slices: [PageSlice],
        paperSize: CGSize,
        margins: (top: CGFloat, bottom: CGFloat, left: CGFloat, right: CGFloat),
        printableWidth: CGFloat,
        printableHeight: CGFloat,
        backgroundColor: CGColor,
        onProgress: ((Double, String) -> Void)?
    ) throws -> Data {
        let sourceBounds = sourcePage.bounds(for: .mediaBox)
        let sourceLinks = sourcePage.annotations.filter {
            $0.type == "Link" || $0.url != nil || $0.action != nil
        }

        let outputData = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: paperSize)
        guard let consumer = CGDataConsumer(data: outputData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let pageCount = max(1, slices.count)
        for (idx, slice) in slices.enumerated() {
            try Task.checkCancellation()
            onProgress?(0.78 + 0.14 * Double(idx + 1) / Double(pageCount), "Paginating page \(idx + 1) of \(pageCount)…")

            ctx.beginPDFPage(nil)
            ctx.setFillColor(backgroundColor)
            ctx.fill(mediaBox)

            let sliceHeight = min(slice.height, printableHeight)
            let destTopY = paperSize.height - margins.top
            let clipRect = CGRect(
                x: margins.left,
                y: destTopY - sliceHeight,
                width: printableWidth,
                height: sliceHeight
            )
            let sourceTopY = sourceBounds.height - slice.y
            let dy = destTopY - sourceTopY

            ctx.saveGState()
            ctx.clip(to: clipRect)
            ctx.translateBy(x: margins.left, y: dy)
            ctx.drawPDFPage(cgSourcePage)
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()

        guard let paginatedDoc = PDFDocument(data: outputData as Data) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        if !sourceLinks.isEmpty {
            for (idx, slice) in slices.enumerated() {
                guard let outPage = paginatedDoc.page(at: idx) else { continue }
                let sliceHeight = min(slice.height, printableHeight)
                let destTopY = paperSize.height - margins.top
                let sourceTopY = sourceBounds.height - slice.y
                let sourceBottomY = sourceTopY - sliceHeight
                let dy = destTopY - sourceTopY

                for link in sourceLinks {
                    let midY = link.bounds.midY
                    guard midY >= sourceBottomY, midY <= sourceTopY else { continue }
                    let translated = link.bounds.offsetBy(dx: margins.left, dy: dy)
                    let cloned = PDFAnnotation(bounds: translated, forType: .link, withProperties: nil)
                    cloned.url = link.url
                    cloned.action = link.action
                    outPage.addAnnotation(cloned)
                }
            }
        }

        guard let result = paginatedDoc.dataRepresentation() else {
            throw CocoaError(.fileWriteUnknown)
        }
        return result
    }

    private static func stampHeadersAndPageNumbers(
        on document: PDFDocument,
        options: MarkdownPDFExportOptions,
        headerTitle: String,
        margins: (top: CGFloat, bottom: CGFloat, left: CGFloat, right: CGFloat),
        isDarkBackground: Bool
    ) {
        guard options.showPageNumbers || (options.showHeaderWithTitle && !headerTitle.isEmpty) else { return }
        let pageCount = document.pageCount
        guard pageCount > 0 else { return }

        let textColor: NSColor
        if options.theme == .printFriendly {
            textColor = .black
        } else if isDarkBackground {
            textColor = NSColor(white: 0.72, alpha: 1.0)
        } else {
            textColor = NSColor(white: 0.40, alpha: 1.0)
        }
        let font = NSFont.systemFont(ofSize: 9.5, weight: .regular)

        for index in 0..<pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let horizontalInset = max(margins.left, 24)
            let labelWidth = max(80, bounds.width - horizontalInset * 2)

            if options.showPageNumbers {
                let yPos = min(max(bounds.minY + 10, bounds.minY + margins.bottom * 0.42), bounds.minY + margins.bottom - 16)
                let rect = CGRect(x: bounds.minX + horizontalInset, y: yPos, width: labelWidth, height: 14)
                let annotation = makeStampAnnotation(bounds: rect, text: "\(index + 1) / \(pageCount)", font: font, color: textColor)
                page.addAnnotation(annotation)
            }

            if options.showHeaderWithTitle, !headerTitle.isEmpty {
                let yPos = max(bounds.maxY - margins.top + 4, bounds.maxY - max(18, margins.top * 0.56))
                let rect = CGRect(x: bounds.minX + horizontalInset, y: yPos, width: labelWidth, height: 14)
                let annotation = makeStampAnnotation(bounds: rect, text: headerTitle, font: font, color: textColor)
                page.addAnnotation(annotation)
            }
        }
    }

    private static func makeStampAnnotation(bounds: CGRect, text: String, font: NSFont, color: NSColor) -> PDFAnnotation {
        let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        annotation.contents = text
        annotation.font = font
        annotation.fontColor = color
        annotation.color = .clear
        annotation.alignment = .center
        annotation.isReadOnly = true
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        return annotation
    }
}
