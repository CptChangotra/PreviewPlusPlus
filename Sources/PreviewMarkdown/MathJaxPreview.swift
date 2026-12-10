import Foundation
import WebKit

@MainActor
enum MathJaxPreview {
    private static let world = WKContentWorld.world(name: "PreviewPlusPlus.MathJax")
    private static let library: String? = {
        let packaged = Bundle.main.url(forResource: "PreviewPlusPlusKit_PreviewMarkdown", withExtension: "bundle")
            .flatMap { Bundle(url: $0) }
        guard let url = (packaged ?? Bundle.module).url(forResource: "mathjax-tex-svg", withExtension: "js") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    nonisolated static func hasMath(_ html: String) -> Bool {
        html.contains("data-preview-tex")
    }

    static func render(in webView: WKWebView) async throws {
        guard let library else { throw CocoaError(.fileReadNoSuchFile) }
        let configuration = """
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
        _ = try await webView.evaluateJavaScript(configuration + "\n" + library + "\nvoid 0;", in: nil, contentWorld: world)
        try Task.checkCancellation()
        _ = try await webView.callAsyncJavaScript(#"""
        await MathJax.startup.promise;
        const nodes = [...document.querySelectorAll('[data-preview-tex]')];
        await MathJax.typesetPromise(nodes);
        return true;
        """#, arguments: [:], in: nil, contentWorld: world)
    }
}
