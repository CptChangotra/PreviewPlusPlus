import AppKit
import Network
import PreviewCore
@testable import PreviewEPUB
import Synchronization
import WebKit
import XCTest

/// A book is a web page from a stranger. It must not run scripts, use the network or leave its own folder.
final class EPUBContentIsolationTests: XCTestCase {
    @MainActor
    func testBookCannotRunScriptsReachTheNetworkOrReplaceItself() async throws {
        _ = NSApplication.shared
        let server = try await LocalServer.start()
        defer { server.stop() }
        let remote = "http://127.0.0.1:\(server.port)"
        let book = try makeBook(chapter: """
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Original</title>
          <link rel="preconnect" href="\(remote)"/>
          <link rel="stylesheet" href="\(remote)/remote.css"/>
          <link rel="stylesheet" href="local.css"/>
          <meta http-equiv="refresh" content="0;url=\(remote)/fake-login"/>
          <script>document.title = 'Script ran'; new Image().src = '\(remote)/script';</script></head>
          <body><p id="text">Readable</p>
          <img src="\(remote)/pixel.png"/><img id="local" src="local.svg"/>
          <video src="\(remote)/clip.mp4" autoplay="autoplay" preload="auto"></video>
          <iframe src="\(remote)/frame"></iframe></body></html>
        """)
        defer { try? FileManager.default.removeItem(at: book) }
        let chapter = book.appendingPathComponent("one.xhtml")

        let coordinator = EPUBWebView.Coordinator()
        let webView = makeReader(coordinator)
        defer { EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }
        coordinator.loadChapter(chapter, in: book, webView: webView)
        try await waitUntil("The book's own image and style load") {
            let ready = try? await webView.evaluateJavaScript("""
            document.getElementById('local')?.naturalWidth === 24
                && getComputedStyle(document.getElementById('text')).textIndent === '7px'
            """) as? Bool
            return ready == true
        }
        // Time for anything remote to start.
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(server.connectionCount, 0)
        XCTAssertEqual(webView.url?.lastPathComponent, "one.xhtml")
        let title = try await webView.evaluateJavaScript("document.title") as? String
        XCTAssertEqual(title, "Original")

        // The same book in an ordinary web view does reach the server, so the zero above means something.
        let ordinary = WKWebView(frame: webView.frame)
        ordinary.loadFileURL(chapter, allowingReadAccessTo: book)
        try await waitUntil("An unprotected view contacts the server") { server.connectionCount > 0 }
        ordinary.stopLoading()
    }

    @MainActor
    func testReaderMovesBetweenChaptersButNotOutsideTheBook() async throws {
        _ = NSApplication.shared
        let page = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>Page</title></head><body><p>Text</p></body></html>"
        let book = try makeBook(chapter: page)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("outside-\(UUID()).xhtml")
        try page.write(to: outside, atomically: true, encoding: .utf8)
        defer {
            try? FileManager.default.removeItem(at: book)
            try? FileManager.default.removeItem(at: outside)
        }
        let coordinator = EPUBWebView.Coordinator()
        let webView = makeReader(coordinator)
        defer { EPUBWebView.dismantleNSView(webView, coordinator: coordinator) }
        coordinator.loadChapter(book.appendingPathComponent("one.xhtml"), in: book, webView: webView)
        try await waitUntil("The first chapter loads") {
            coordinator.loadTask == nil && coordinator.chapterNavigation == nil && !webView.isLoading
        }

        _ = try await webView.evaluateJavaScript("location.href = 'two.xhtml'; 0")
        try await waitUntil("A link to another chapter works") {
            webView.url?.lastPathComponent == "two.xhtml" && !webView.isLoading
        }
        // Real clicks on a contents entry and on a footnote, as readers use them.
        for (link, file) in [("one.xhtml#note", "one.xhtml"), ("#note", "one.xhtml"), ("two.xhtml", "two.xhtml")] {
            _ = try await webView.evaluateJavaScript("""
            { const a = document.createElementNS('http://www.w3.org/1999/xhtml', 'a');
              addEventListener('hashchange', (event) => { window.followed = new URL(event.newURL).hash; });
              a.setAttribute('href', '\(link)'); document.body.append(a); a.click(); } 0
            """)
            try await waitUntil("Clicking \(link) works") {
                guard webView.url?.lastPathComponent == file, !webView.isLoading else { return false }
                // The reader takes the spot out of the address once the page is there.
                guard webView.url?.fragment == nil else { return false }
                guard link == "#note" else { return true }
                return (try? await webView.evaluateJavaScript("window.followed") as? String) == link
            }
        }
        for target in [outside.absoluteString, "https://127.0.0.1:9/", "data:text/html,hi"] {
            _ = try await webView.evaluateJavaScript("location.href = '\(target)'; 0")
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(webView.url?.lastPathComponent, "two.xhtml", target)
        }

        // Later chapters load directly, now that the rules are in place.
        coordinator.loadChapter(book.appendingPathComponent("one.xhtml"), in: book, webView: webView)
        XCTAssertNil(coordinator.loadTask)
        try await waitUntil("The next chapter loads") {
            coordinator.chapterNavigation == nil && webView.url?.lastPathComponent == "one.xhtml"
        }
    }

    @MainActor
    private func makeReader(_ coordinator: EPUBWebView.Coordinator) -> WKWebView {
        let config = EPUBWebView.Coordinator.makeConfiguration()
        coordinator.configure(config.userContentController)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 720, height: 480), configuration: config)
        webView.navigationDelegate = coordinator
        return webView
    }

    private func makeBook(chapter: String) throws -> URL {
        let book = FileManager.default.temporaryDirectory.appendingPathComponent("book-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
        for (name, content) in [
            "one.xhtml": chapter, "two.xhtml": chapter, "local.css": "#text { text-indent: 7px; }",
            "local.svg": "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\"><rect width=\"24\" height=\"24\"/></svg>"
        ] {
            try content.write(to: book.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return book
    }

    @MainActor
    private func waitUntil(_ what: String, _ condition: @MainActor () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Timed out: \(what)")
    }
}

/// Counts connections on this Mac only.
final class LocalServer: Sendable {
    private let listener: NWListener
    private let connections = Mutex(0)
    var connectionCount: Int { connections.withLock { $0 } }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    private init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    static func start() async throws -> LocalServer {
        let server = try LocalServer()
        server.listener.newConnectionHandler = { [weak server] connection in
            server?.connections.withLock { $0 += 1 }
            connection.cancel()
        }
        server.listener.start(queue: .global())
        for _ in 0..<100 where server.port == 0 { try await Task.sleep(for: .milliseconds(20)) }
        guard server.port != 0 else { throw URLError(.cannotConnectToHost) }
        return server
    }

    func stop() { listener.cancel() }
}
