import SwiftUI
import WebKit

/// Native WebKit-based EPUB reader with chapter navigation and reading typography controls.
public struct EPUBReaderView: View {
    public let document: EPUBDocument
    @Binding public var chapterIndex: Int
    @State private var fontScalePercent: Int = 105

    public init(document: EPUBDocument, chapterIndex: Binding<Int>) {
        self.document = document
        self._chapterIndex = chapterIndex
    }

    private var safeIndex: Int {
        min(max(0, chapterIndex), max(0, document.chapters.count - 1))
    }

    private var currentChapter: EPUBChapter? {
        guard !document.chapters.isEmpty else { return nil }
        return document.chapters[safeIndex]
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(document.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if let author = document.author, !author.isEmpty {
                        Text(author)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if !document.chapters.isEmpty {
                    Picker("Chapter", selection: $chapterIndex) {
                        ForEach(Array(document.chapters.enumerated()), id: \.element.id) { idx, ch in
                            Text("\(idx + 1). \(ch.title)").tag(idx)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220)

                    HStack(spacing: 4) {
                        Button {
                            if safeIndex > 0 { chapterIndex = safeIndex - 1 }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .medium))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(safeIndex == 0)

                        Button {
                            if safeIndex + 1 < document.chapters.count { chapterIndex = safeIndex + 1 }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .medium))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(safeIndex + 1 >= document.chapters.count)
                    }
                }

                Divider().frame(height: 16)

                HStack(spacing: 4) {
                    Button {
                        fontScalePercent = max(75, fontScalePercent - 10)
                    } label: {
                        Text("A-")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        fontScalePercent = min(180, fontScalePercent + 10)
                    } label: {
                        Text("A+")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            Divider().opacity(0.45)

            if let chapter = currentChapter {
                EPUBWebView(
                    chapterURL: chapter.fileURL,
                    rootDirectoryURL: document.rootDirectoryURL,
                    fontScalePercent: fontScalePercent
                )
            } else {
                ContentUnavailableView("Empty EPUB", systemImage: "book.closed")
            }
        }
    }
}

private struct EPUBWebView: NSViewRepresentable {
    let chapterURL: URL
    let rootDirectoryURL: URL
    let fontScalePercent: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.fontScalePercent = fontScalePercent
        if context.coordinator.lastLoadedURL != chapterURL {
            context.coordinator.lastLoadedURL = chapterURL
            webView.loadFileURL(chapterURL, allowingReadAccessTo: rootDirectoryURL)
        } else {
            context.coordinator.applyTypographyCSS(to: webView)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedURL: URL?
        var fontScalePercent: Int = 105

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            applyTypographyCSS(to: webView)
        }

        func applyTypographyCSS(to webView: WKWebView) {
            let js = """
            (function() {
                var styleId = 'previewpp-epub-style';
                var style = document.getElementById(styleId);
                if (!style) {
                    style = document.createElement('style');
                    style.id = styleId;
                    document.head.appendChild(style);
                }
                style.textContent = `
                    :root { color-scheme: light dark; }
                    body {
                        max-width: 720px;
                        margin: 32px auto !important;
                        padding: 0 28px !important;
                        font-size: \(fontScalePercent)% !important;
                        line-height: 1.65 !important;
                        font-family: -apple-system, Georgia, serif !important;
                    }
                    img, svg { max-width: 100%; height: auto; }
                `;
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }
}
