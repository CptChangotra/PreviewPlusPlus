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
            --bg: #faf9f6;
            --surface: #f2f0ea;
            --text: #25272a;
            --muted: #666b73;
            --border: rgba(0, 0, 0, 0.09);
            --accent: #3d6b82;
            --code-bg: rgba(120, 130, 140, 0.11);
            --quote-bar: #2563eb;
            --quote-bg: rgba(37, 99, 235, 0.11);
        }
        @media (prefers-color-scheme: dark) {
            :root {
                --bg: #181a1c;
                --surface: #202326;
                --text: #e3e5e8;
                --muted: #9aa1aa;
                --border: rgba(255, 255, 255, 0.10);
                --accent: #74a9c4;
                --code-bg: rgba(255, 255, 255, 0.08);
                --quote-bar: #4f9cf9;
                --quote-bg: rgba(79, 156, 249, 0.17);
            }
        }
        * { box-sizing: border-box; }
        body {
            margin: 0;
            padding: 36px 40px 64px;
            overflow-x: clip;
            background: var(--bg);
            color: var(--text);
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
            font-size: 15px;
            line-height: 1.68;
            -webkit-font-smoothing: antialiased;
        }
        body[data-content-width="full"] {
            padding: 36px 24px 64px;
        }
        main {
            max-width: 74ch;
            margin: 0 auto;
            min-width: 0;
            overflow-wrap: break-word;
        }
        body[data-content-width="full"] main {
            max-width: none;
        }
        h1, h2, h3, h4, h5, h6 {
            font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif;
            line-height: 1.28;
            letter-spacing: -0.015em;
            margin: 1.4em 0 0.55em;
            font-weight: 650;
        }
        h1 { font-size: 1.85em; border-bottom: 1px solid var(--border); padding-bottom: 0.3em; margin-top: 0.2em; }
        h1.note-title { font-size: 2em; margin: 0 0 0.5em; border: 0; padding: 0; overflow-wrap: anywhere; }
        h2 { font-size: 1.45em; }
        h3 { font-size: 1.2em; }
        p { margin: 0.75em 0; }
        a { color: var(--accent); text-decoration: none; overflow-wrap: anywhere; }
        a:hover { text-decoration: underline; }
        code {
            font-family: "SF Mono", ui-monospace, Menlo, monospace;
            font-size: 0.88em;
            background: var(--code-bg);
            padding: 0.15em 0.38em;
            border-radius: 5px;
        }
        blockquote {
            margin: 1em 0;
            padding: 10px 16px;
            border-left: 4px solid var(--quote-bar);
            background: var(--quote-bg);
            border-radius: 0 10px 10px 0;
            color: var(--text);
        }
        blockquote > :first-child { margin-top: 0; }
        blockquote > :last-child { margin-bottom: 0; }
        ul, ol { padding-left: 1.5em; margin: 0.65em 0; }
        li { margin: 0.3em 0; }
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
            padding: 8px 12px;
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
        .wikilink {
            color: var(--accent);
            background: var(--code-bg);
            padding: 0.1em 0.35em;
            border-radius: 4px;
            font-weight: 500;
        }
        .wikilink.unresolved, a.unresolved {
            opacity: 0.68;
            background: transparent;
            border-bottom: 1px dashed var(--muted);
            border-radius: 0;
            padding: 0 0.12em;
        }
        mark {
            background: rgba(255, 224, 102, 0.45);
            color: inherit;
            padding: 0.05em 0.22em;
            border-radius: 3px;
        }
        .tag {
            color: var(--accent);
            background: rgba(61, 107, 130, 0.12);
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
        .callout {
            margin: 1em 0;
            padding: 12px 14px;
            border-radius: 8px;
            border-left: 4px solid var(--callout-color, var(--accent));
            background: var(--surface);
        }
        .callout-title {
            font-weight: 600;
            margin-bottom: 6px;
            color: var(--callout-color, var(--accent));
            display: flex;
            align-items: center;
            gap: 6px;
        }
        .callout-tip { --callout-color: #2f9e73; }
        .callout-warning, .callout-caution { --callout-color: #d97724; }
        .callout-important { --callout-color: #8b5cf6; }
        .callout-note, .callout-info { --callout-color: #3b82f6; }
        .callout-note {
            border-left: none;
            background: color-mix(in srgb, var(--callout-color) 16%, var(--surface));
        }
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
        \(CodeSyntaxHighlighter.htmlCSS)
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
