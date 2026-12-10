import AppKit
import WebKit
@testable import PreviewMarkdown
import XCTest

final class MathJaxPreviewTests: XCTestCase {
    @MainActor
    func testObsidianCompatibleMath() async throws {
        _ = NSApplication.shared
        let examples = [
            #"$\mathbb{R}^{n}$"#,
            #"$\text{for all } x\in\mathbb{R}$"#,
            #"$$\begin{align} a &= b + c \\ d &= e - f \end{align}$$"#,
            #"$$\begin{align*} x+y&=1 \\ x-y&=2 \end{align*}$$"#,
            #"$$f(x)=\begin{cases} x^2 & x>0 \\ 0 & x\leq0 \end{cases}$$"#,
            #"$$\begin{matrix} a & b \\ c & d \end{matrix}$$"#,
            #"$$\begin{pmatrix} 1 & 0 \\ 0 & 1 \end{pmatrix}$$"#,
            #"$$\begin{bmatrix} 2 & 1 \\ 0 & 3 \end{bmatrix}$$"#,
            #"$$\begin{vmatrix} a & b \\ c & d \end{vmatrix}$$"#,
            #"$$\begin{gather} x=1 \\ y=2 \end{gather}$$"#,
            #"$$\begin{aligned} f(x)&=x^2 \\ f'(x)&=2x \end{aligned}$$"#,
            #"$$\begin{array}{c|c} x & y \\ 1 & 2 \end{array}$$"#,
            #"$\newcommand{\norm}[1]{\left\lVert#1\right\rVert} \norm{x}$"#,
            #"$\norm{y}$"#,
            #"$\overset{!}{=} \underset{x\to 0}{\lim} f(x)$"#,
            #"$\xrightarrow{n\to\infty} 0$"#,
            #"$\underbrace{a+b+c}_{3\text{ terms}}$"#,
            #"$\operatorname{rank}(A)$"#,
            #"$\binom{n}{k} = \dfrac{n!}{k!(n-k)!}$"#,
            #"$\boldsymbol{\nabla} \cdot \vec{F}$"#
        ]
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 1000), configuration: configuration)
        let loader = OffscreenWebViewLoadDelegate()
        webView.navigationDelegate = loader
        let html = MarkdownHTMLRenderer().renderDocument(examples.joined(separator: "\n\n"))
        try await loader.load(html: html, baseURL: nil, in: webView)
        try await MathJaxPreview.render(in: webView)
        let count = try await webView.evaluateJavaScript("document.querySelectorAll('mjx-container > svg').length") as? Int
        let errors = try await webView.evaluateJavaScript("[...document.querySelectorAll('[data-mjx-error]')].map(e => e.getAttribute('data-mjx-error')).join('\\n')") as? String
        XCTAssertEqual(count, examples.count)
        XCTAssertEqual(errors, "")
    }
}
