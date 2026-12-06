import UniformTypeIdentifiers
import WebKit

/// Serves explicitly linked local images without granting the preview general file access.
final class MarkdownLocalImages: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "previewpp-image"

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "local", url.path.hasPrefix("/") else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let file = URL(fileURLWithPath: url.path)
        do {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize, size <= 32 * 1024 * 1024,
                  let type = UTType(filenameExtension: file.pathExtension), type.conforms(to: .image),
                  let mime = type.preferredMIMEType else {
                throw URLError(.cannotDecodeContentData)
            }
            let data = try Data(contentsOf: file)
            task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil))
            task.didReceive(data)
            task.didFinish()
        } catch {
            task.didFailWithError(error)
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
