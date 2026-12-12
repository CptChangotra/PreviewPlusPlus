import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
final class OffscreenWebViewLoadDelegate: NSObject, WKNavigationDelegate {
    var continuation: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?

    func load(html: String, baseURL: URL?, in webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            guard webView.loadHTMLString(html, baseURL: baseURL) != nil else {
                finish(.failure(URLError(.cannotLoadFromNetwork)))
                return
            }
            timeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(15)) }
                catch { return }
                self?.finish(.failure(URLError(.timedOut)))
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(WKError(.webContentProcessTerminated)))
    }

    private func finish(_ result: Result<Void, Error>) {
        timeout?.cancel()
        timeout = nil
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }
}
