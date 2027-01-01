import Foundation

extension MarkdownHTMLRenderer {
    public func renderDocument(_ markdown: String, title: String = "Preview") -> String {
        renderDocument(bodyHTML: renderBodyHTML(markdown), title: title)
    }

    func renderPreviewBodyHTML(_ bodyHTML: String, inlineTitle: String?) -> String {
        guard let inlineTitle, !inlineTitle.isEmpty else { return bodyHTML }
        return "<h1 class=\"note-title\">\(escapeHTML(inlineTitle))</h1>\n\(bodyHTML)"
    }

    func renderDocument(bodyHTML: String, title: String) -> String {
        let imgSrcPolicy = context.loadRemoteImages
            ? "file: http: https: previewpp-image:"
            : "previewpp-image:"
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; img-src \(imgSrcPolicy); media-src \(imgSrcPolicy)">
        <title>\(escapeHTML(title))</title>
        <style>
        :root {
            color-scheme: light dark;
            --bg: Canvas;
            --surface: color-mix(in srgb, CanvasText 6%, Canvas);
            --text: color-mix(in srgb, CanvasText 87%, Canvas);
            --muted: color-mix(in srgb, CanvasText 60%, Canvas);
            --border: color-mix(in srgb, CanvasText 12%, transparent);
            --accent: \(context.accent);
            --code-bg: color-mix(in srgb, CanvasText 8%, transparent);
            --quote-bar: color-mix(in srgb, CanvasText 26%, transparent);
        }
        @media (prefers-contrast: more) {
            :root {
                --border: color-mix(in srgb, CanvasText 40%, transparent);
                --quote-bar: color-mix(in srgb, CanvasText 60%, transparent);
            }
        }
        * { box-sizing: border-box; }
        body {
            margin: 0;
            padding: 24px 24px 64px;
            overflow-x: clip;
            background: transparent;
            color: var(--text);
            font-family: \(context.style.cssFamily);
            font-size: \(context.style.size)px;
            line-height: 1.5;
            -webkit-font-smoothing: antialiased;
        }
        body[data-content-width="full"] {
            padding: 24px 24px 64px;
        }
        main {
            max-width: \(context.style.readableWidth)px;
            margin: 0 auto;
            min-width: 0;
            overflow-wrap: break-word;
        }
        body[data-content-width="full"] main {
            max-width: none;
        }
        h1, h2, h3, h4, h5, h6 {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif;
            line-height: 1.25;
            margin: 1.4em 0 0.5em;
            font-weight: 700;
        }
        \(MarkdownStyle.headingScale.enumerated().map { "h\($0.offset + 1) { font-size: \($0.element)em; }" }.joined(separator: "\n"))
        h6 { color: var(--muted); }
        main > :first-child { margin-top: 0; }
        h1.note-title { overflow-wrap: anywhere; }
        p { margin: 1em 0; }
        a {
            color: var(--accent);
            text-decoration: underline;
            text-decoration-color: color-mix(in srgb, currentColor 40%, transparent);
            text-underline-offset: 2px;
            overflow-wrap: anywhere;
        }
        a:hover { text-decoration-color: currentColor; }
        code {
            font-family: "SF Mono", ui-monospace, Menlo, monospace;
            font-size: 0.875em;
            background: var(--code-bg);
            padding: 1px 4px;
            -webkit-box-decoration-break: clone;
            border-radius: 4px;
        }
        blockquote {
            margin: 1em 0;
            padding: 0 0 0 17px;
            border-left: 3px solid var(--quote-bar);
            color: var(--text);
        }
        blockquote > :first-child { margin-top: 0; }
        blockquote > :last-child { margin-bottom: 0; }
        ul, ol { padding-left: 1.5em; margin: 0.65em 0; }
        li { margin: 0.25em 0; }
        li.task-item { list-style: none; margin-left: -1.35em; }
        li.task-item input { margin-right: 0.5em; accent-color: var(--accent); }
        hr { border: none; border-top: 1px solid var(--border); margin: 1.8em 0; }
        table {
            width: 100%;
            border-collapse: separate;
            border-spacing: 0;
            border: 1px solid var(--border);
            border-radius: 8px;
            overflow: hidden;
            margin: 1.1em 0;
            font-size: 0.94em;
        }
        .table-scroll > table {
            border: 0;
            border-radius: 0;
            overflow: visible;
            margin: 0;
        }
        th, td {
            border: 0;
            border-right: 1px solid var(--border);
            border-bottom: 1px solid var(--border);
            padding: 6px 12px;
            text-align: left;
        }
        th:last-child, td:last-child {
            border-right: 0;
        }
        table > :is(thead, tbody, tfoot):last-child > tr:last-child > :is(th, td),
        table > tr:last-child > :is(th, td),
        table > thead:has(+ tbody:empty:last-child) > tr:last-child > :is(th, td) {
            border-bottom: 0;
        }
        th { background: var(--surface); font-weight: 600; }
        th:empty::before, td:empty::before { content: "\\200b"; }
        img { max-width: 100%; height: auto; display: block; margin: 0.45em 0; border-radius: 8px; background: transparent; cursor: pointer; }
        .image-click { display: inline-block; max-width: 100%; }
        .image-placeholder {
            display: inline-flex;
            align-items: center;
            gap: 8px;
            padding: 10px 14px;
            border-radius: 8px;
            border: 1px dashed var(--border);
            background: var(--surface);
            color: var(--muted);
            font-size: 0.88em;
            margin: 0.45em 0;
        }
        .wikilink { color: var(--accent); }
        .wikilink.unresolved, a.unresolved {
            opacity: 0.68;
            background: transparent;
            border-bottom: 1px dashed var(--muted);
            border-radius: 0;
            padding: 0 0.12em;
        }
        mark {
            background: color-mix(in srgb, var(--accent) 20%, transparent);
            color: inherit;
            padding: 0.05em 0.22em;
            border-radius: 3px;
        }
        .note-embed {
            margin: 1.1em 0;
            padding: 1px 0 1px 16px;
            border-left: 2px solid var(--accent);
        }
        .note-embed-title {
            display: block;
            margin: 2px 0 6px;
            color: var(--muted);
            font-size: 0.85em;
            font-weight: 600;
            text-decoration: none;
        }
        .note-embed > :last-child { margin-bottom: 0; }
        .tag {
            color: var(--accent);
            background: color-mix(in srgb, var(--accent) 10%, transparent);
            padding: 0.08em 0.45em;
            border-radius: 999px;
            font-size: 0.85em;
            font-weight: 500;
        }
        .math-display {
            display: block;
            text-align: center;
            margin: 1.1em 0;
            padding: 10px 14px;
            overflow-x: auto;
            font-size: 1.14em;
        }
        .math-inline {
            font-size: 1.04em;
            padding: 0 2px;
        }
        .callout, details.callout {
            --callout-color: \(MarkdownCallout.note.tone.css);
            margin: 1.1em 0;
            padding: 14px 16px;
            border: 0;
            border-radius: 8px;
            background: color-mix(in srgb, var(--callout-color) 18%, transparent);
        }
        @media (prefers-contrast: more) { .callout, details.callout { border: 1px solid var(--callout-color); } }
        \(MarkdownCallout.allCases.map { ".callout.tone-\($0) { --callout-color: \($0.tone.css); }" }.joined(separator: "\n"))
        .callout-title, details[open] > summary.callout-title {
            display: flex;
            align-items: center;
            gap: 8px;
            margin: 0;
            font-weight: 600;
            color: var(--callout-color);
            list-style: none;
        }
        .callout-title::-webkit-details-marker { display: none; }
        .callout-icon, .callout-fold {
            flex: none;
            width: 1em;
            height: 1em;
            fill: none;
            stroke: currentColor;
            stroke-width: 1.5;
            stroke-linecap: round;
            stroke-linejoin: round;
        }
        .callout-fold { width: 0.8em; height: 0.8em; opacity: 0.7; }
        details[open] > summary > .callout-fold { transform: rotate(90deg); }
        .callout-body:empty { display: none; }
        .callout-body { margin-top: 8px; }
        .callout-body > :first-child { margin-top: 0; }
        .callout-body > :last-child { margin-bottom: 0; }
        .footnotes {
            margin-top: 2em;
            padding-top: 1em;
            border-top: 1px solid var(--border);
            font-size: 0.9em;
            color: var(--muted);
        }
        [data-preview-pdf-embed] {
            display: flex;
            align-items: center;
            justify-content: center;
            margin: 0.6em 0;
            width: 100%;
            background: var(--surface);
            border-radius: 6px;
            color: var(--muted);
        }
        .table-scroll {
            overflow-x: auto;
            overflow-y: hidden;
            border: 1px solid var(--border);
            border-radius: 8px;
            margin: 1.1em 0;
            background: transparent;
        }
        @media print {
            .table-scroll { overflow: hidden; }
            .remote-load-button { display: none; }
        }
        details {
            margin: 1em 0;
            padding: 10px 14px;
            border: 1px solid var(--border);
            border-radius: 8px;
            background: var(--surface);
        }
        details > summary {
            cursor: pointer;
            font-weight: 600;
            outline: none;
        }
        details[open] > summary {
            margin-bottom: 10px;
        }
        kbd {
            font-family: "SF Mono", ui-monospace, Menlo, monospace;
            font-size: 0.84em;
            padding: 0.14em 0.42em;
            border: 1px solid var(--border);
            border-bottom-width: 2px;
            border-radius: 5px;
            background: var(--surface);
            color: var(--text);
        }
        abbr[title] {
            text-decoration: underline dotted;
            cursor: help;
        }
        figure {
            margin: 1.1em 0;
        }
        figcaption {
            font-size: 0.88em;
            color: var(--muted);
            margin-top: 6px;
        }
        dl { margin: 0.9em 0; }
        dt { font-weight: 600; margin-top: 0.6em; }
        dd { margin-left: 1.5em; margin-top: 0.25em; }
        video, audio {
            max-width: 100%;
            display: block;
            margin: 0.6em 0;
            border-radius: 8px;
        }
        [align="center"] { text-align: center; }
        [align="center"] img { margin-left: auto; margin-right: auto; }
        [align="center"] > img,
        [align="center"] > a > img,
        [align="center"] > p > img,
        [align="center"] > p > a > img {
            display: inline-block;
            vertical-align: middle;
            margin: 0.45em 4px;
        }
        [align="right"] { text-align: right; }
        [align="right"] img { margin-left: auto; margin-right: 0; }
        [align="left"] { text-align: left; }
        .remote-load-button {
            display: inline-block;
            padding: 2px 8px;
            margin-left: 4px;
            border-radius: 999px;
            border: 1px solid var(--border);
            background: var(--bg);
            color: var(--accent);
            font-weight: 600;
            font-size: 0.92em;
            text-decoration: none;
        }
        .remote-load-button:hover {
            text-decoration: none;
            background: var(--code-bg);
        }
        .mermaid { overflow-x: auto; }
        figure.mermaid { margin: 1em 0; padding: 1em; background: white; border-radius: 6px; }
        .mermaid svg { display: block; margin: auto; max-width: 100%; height: auto; }
        /* Mermaid's half-clear box lets the arrow strike through its own label. */
        .mermaid .edgeLabel rect { fill: white !important; opacity: 1 !important; }
        \(CodeSyntaxHighlighter.htmlCSS)
        \(context.readsOnlyTheNote ? ".remote-load-button { display: none; }" : "")
        </style>
        </head>
        <body data-content-width="\(context.contentWidth == .fullWidth ? "full" : "readable")">
        <main>
        \(bodyHTML)
        </main>
        </body>
        </html>
        """
    }
}
