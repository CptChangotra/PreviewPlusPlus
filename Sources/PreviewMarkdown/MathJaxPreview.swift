import Foundation
import WebKit

@MainActor
enum MathJaxPreview {
    private static let world = WKContentWorld.world(name: "PreviewPlusPlus.MathJax")
    private static let library = MarkdownResources.script("mathjax-tex-svg")

    /// What is known here is also what the editor suggests, see `LaTeXCommandTable`.
    static let configuration = """
    globalThis.MathJax = {
        startup: { typeset: false },
        options: { enableMenu: false },
        tex: {
            packages: ['base', 'ams', 'newcommand', 'configmacros', 'mathtools', 'boldsymbol', 'cancel', 'color', 'textmacros'],
            maxBuffer: 8192, maxMacros: 1000
        },
        svg: { fontCache: 'local' }
    };
    """

    nonisolated static func hasMath(_ html: String) -> Bool {
        html.contains("data-preview-tex")
    }

    static func render(in webView: WKWebView) async throws {
        guard let library else { throw CocoaError(.fileReadNoSuchFile) }
        let loaded = (try? await webView.evaluateJavaScript(
            "typeof globalThis.MathJax?.typesetPromise === 'function'",
            in: nil,
            contentWorld: world
        ) as? Bool) ?? false
        if !loaded {
            _ = try await webView.evaluateJavaScript(configuration + "\n" + library + "\nvoid 0;", in: nil, contentWorld: world)
        }
        try Task.checkCancellation()
        _ = try await webView.callAsyncJavaScript(#"""
        await MathJax.startup.promise;
        const nodes = [...document.querySelectorAll('[data-preview-tex]')].filter(el => !el.querySelector('mjx-container'));
        if (nodes.length > 0) await MathJax.typesetPromise(nodes);
        return true;
        """#, arguments: [:], in: nil, contentWorld: world)
    }
}
