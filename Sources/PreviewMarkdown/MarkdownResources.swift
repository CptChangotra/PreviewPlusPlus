import Foundation

/// The bundled offline renderers for math and diagrams.
enum MarkdownResources {
    static let bundle = packaged(in: .main) ?? Bundle.module

    static func packaged(in main: Bundle) -> Bundle? {
        let name = "PreviewPlusPlusKit_PreviewMarkdown.bundle"
        // install.sh keeps the only copy inside the Finder preview. Its sandbox can't read the app's folder, but the app can read here.
        let preview = main.builtInPlugInsURL?.appendingPathComponent("PreviewQuickLook.appex/Contents/Resources")
        let places = [main.resourceURL, preview]
        return places.lazy.compactMap { $0.flatMap { Bundle(url: $0.appendingPathComponent(name)) } }.first
    }

    static func script(_ name: String) -> String? {
        bundle.url(forResource: name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
