import Foundation
import WebKit

/// Runs the bundled Mermaid 12.4.1 distribution in a content world separate from the note.
/// The page's content JavaScript remains disabled. Mermaid source is read as text.
@MainActor
enum MermaidPreview {
    private static let world = WKContentWorld.world(name: "PreviewPlusPlus.Mermaid")

    private static let library = MarkdownResources.script("mermaid.min")

    nonisolated static func hasDiagrams(_ html: String) -> Bool {
        html.contains("<pre class=\"mermaid\">")
    }

    static func render(in webView: WKWebView) async throws {
        guard let library else { throw CocoaError(.fileReadNoSuchFile) }
        let loaded = (try? await webView.evaluateJavaScript(
            "typeof globalThis.mermaid?.render === 'function'",
            in: nil,
            contentWorld: world
        ) as? Bool) ?? false
        if !loaded {
            _ = try await webView.evaluateJavaScript(library + "\nvoid 0;", in: nil, contentWorld: world)
        }
        try Task.checkCancellation()
        _ = try await webView.callAsyncJavaScript(#"""
        if (!globalThis.__pppMermaidInitialized) {
            mermaid.initialize({
                startOnLoad: false,
                securityLevel: 'strict',
                htmlLabels: false,
                suppressErrorRendering: true,
                maxTextSize: 20000,
                maxEdges: 300
            });
            globalThis.__pppMermaidInitialized = true;
            globalThis.__pppMermaidSeq = 0;
        }
        const nodes = [...document.querySelectorAll('pre.mermaid')];
        for (const [index, node] of nodes.entries()) {
            const source = node.textContent.trim();
            try {
                if (!source || index >= 24 || source.length > 20000) {
                    throw new Error('Empty diagram or preview limit exceeded.');
                }
                // Prevent a note from supplying its own Mermaid configuration or CSS.
                if (/^---(?:\r?\n|$)/.test(source) || /%%\s*\{/.test(source)) {
                    throw new Error('Diagram configuration directives are disabled.');
                }
                const { svg } = await mermaid.render('preview-mermaid-' + (globalThis.__pppMermaidSeq++), source);
                const graph = new DOMParser().parseFromString(svg, 'image/svg+xml').documentElement;
                if (graph.localName !== 'svg') throw new Error('Invalid diagram output.');
                graph.querySelectorAll('script, foreignObject, iframe, image, animate, set').forEach(element => element.remove());
                for (const element of [graph, ...graph.querySelectorAll('*')]) {
                    for (const attribute of [...element.attributes]) {
                        if (/^on/i.test(attribute.name) ||
                            (attribute.localName === 'href' && !attribute.value.startsWith('#'))) {
                            element.removeAttributeNode(attribute);
                        }
                    }
                }
                const figure = document.createElement('figure');
                figure.className = 'mermaid';
                figure.append(document.importNode(graph, true));
                node.replaceWith(figure);
                // With SVG labels, Mermaid leaves a state's name at the left of its box.
                for (const label of figure.querySelectorAll('.statediagram-state > g.label')) {
                    const box = label.querySelector('text')?.getBBox();
                    const y = label.transform.baseVal.consolidate()?.matrix.f ?? 0;
                    if (box?.width) label.setAttribute('transform', `translate(${-(box.x + box.width / 2)}, ${y})`);
                }
            } catch (error) {
                const status = document.createElement('p');
                status.className = 'mermaid-error';
                status.textContent = 'Could not render Mermaid diagram. Check its syntax and size.';
                node.before(status);
            }
        }
        return true;
        """#, arguments: [:], in: nil, contentWorld: world)
    }

    static func showUnavailable(in webView: WKWebView) async {
        _ = try? await webView.evaluateJavaScript("""
        for (const node of document.querySelectorAll('pre.mermaid')) {
            const status = document.createElement('p');
            status.className = 'mermaid-error';
            status.textContent = 'The Mermaid renderer could not be loaded.';
            node.before(status);
        }
        void 0;
        """, in: nil, contentWorld: world)
    }
}
