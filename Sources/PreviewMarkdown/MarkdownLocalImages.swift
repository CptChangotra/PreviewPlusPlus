import Foundation
import os
import PreviewCore
import UniformTypeIdentifiers
import WebKit

/// Serves explicitly linked local images without granting the preview general file access,
/// downsampling oversized bitmaps off the main thread and respecting macOS Reduce Motion for animated GIFs.
final class MarkdownLocalImages: NSObject, WKURLSchemeHandler {
    nonisolated static let scheme = "previewpp-image"

    private let originalResolution: Bool
    private let allowedRootsLock = OSAllocatedUnfairLock<[URL]?>(initialState: nil)
    /// Accessed exclusively on the main queue (`WKURLSchemeHandler` callbacks + `DispatchQueue.main.async`).
    nonisolated(unsafe) private var activeTasks: [ObjectIdentifier: any WKURLSchemeTask] = [:]

    init(originalResolution: Bool = false) {
        self.originalResolution = originalResolution
        super.init()
    }

    func setAllowedRoots(_ roots: [URL]?) {
        let canonical = roots?.map { WorkspaceScopeGate.resolveCanonicalURL($0) }
        allowedRootsLock.withLock { $0 = canonical }
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "local", url.path.hasPrefix("/") else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let file = URL(fileURLWithPath: url.path)
        let allowedRoots = allowedRootsLock.withLock { $0 }
        if let allowedRoots {
            let isAllowed = allowedRoots.contains { root in
                WorkspaceScopeGate.isInsideWorkspace(fileURL: file, workspaceRootURL: root)
            }
            guard isAllowed else {
                task.didFailWithError(URLError(.noPermissionsToReadFile))
                return
            }
        }

        let taskID = ObjectIdentifier(task as AnyObject)
        activeTasks[taskID] = task
        let reduceMotion = UserDefaults(suiteName: "com.apple.universalaccess")?.bool(forKey: "reduceMotion") ?? false
        let originalResolution = self.originalResolution

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard values.isRegularFile == true, let size = values.fileSize, size <= 128 * 1024 * 1024,
                      let type = UTType(filenameExtension: file.pathExtension),
                      (type.conforms(to: .image) || type.conforms(to: .audiovisualContent) || file.pathExtension.lowercased() == "svg") else {
                    throw URLError(.cannotDecodeContentData)
                }
                let payloadData: Data
                let mimeType: String
                if !originalResolution,
                   type.conforms(to: .image),
                   let rendered = MarkdownImageCache.downsampledDataForWebPreview(
                    at: file,
                    maxPixelDimension: 2400,
                    reduceMotion: reduceMotion
                ) {
                    payloadData = rendered.data
                    mimeType = rendered.mimeType
                } else {
                    guard let mime = type.preferredMIMEType else { throw URLError(.cannotDecodeContentData) }
                    payloadData = try Data(contentsOf: file)
                    mimeType = mime
                }
                DispatchQueue.main.async {
                    guard let self, let liveTask = self.activeTasks.removeValue(forKey: taskID) else { return }
                    liveTask.didReceive(URLResponse(
                        url: url,
                        mimeType: mimeType,
                        expectedContentLength: payloadData.count,
                        textEncodingName: nil
                    ))
                    liveTask.didReceive(payloadData)
                    liveTask.didFinish()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, let liveTask = self.activeTasks.removeValue(forKey: taskID) else { return }
                    liveTask.didFailWithError(error)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        let taskID = ObjectIdentifier(task as AnyObject)
        activeTasks.removeValue(forKey: taskID)
    }
}
