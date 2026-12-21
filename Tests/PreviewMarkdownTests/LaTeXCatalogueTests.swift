import AppKit
import WebKit
@testable import PreviewMarkdown
import XCTest

final class LaTeXCatalogueTests: XCTestCase {
    @MainActor
    private func mathJax() async throws -> WKWebView {
        _ = NSApplication.shared
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let loader = OffscreenWebViewLoadDelegate()
        web.navigationDelegate = loader
        try await loader.load(html: "<html><body></body></html>", baseURL: nil, in: web)
        let library = try XCTUnwrap(MarkdownResources.script("mathjax-tex-svg"))
        _ = try await web.evaluateJavaScript(MathJaxPreview.configuration + "\n" + library + "\nvoid 0;")
        return web
    }

    /// The table is this list. Run with `UPDATE_LATEX_TABLE=1` after changing MathJax or its packages.
    @MainActor
    func testTableMatchesTheBundledMathJax() async throws {
        let web = try await mathJax()
        let result = try await web.callAsyncJavaScript(#"""
            await MathJax.startup.promise;
            const handlers = MathJax.startup.getInputJax()[0].parseOptions.handlers;
            const symbols = {}, names = new Set();
            for (const [kind, pattern] of [['macro', /^([A-Za-z]+)$/], ['delimiter', /^\\([A-Za-z]+)$/]]) {
                for (const entry of handlers.get(kind)._configuration) {
                    for (const [key, value] of (entry.item ?? entry).map ?? []) {
                        const name = key.match(pattern)?.[1];
                        if (!name) continue;
                        names.add(name);
                        if (typeof value?._char === 'string') symbols[name] ??= value._char;
                    }
                }
            }
            const fails = tex => {
                try { return MathJax.tex2mml(tex, { display: true }).includes('data-mjx-error'); } catch { return true; }
            };
            return [...names].sort().map(name => {
                let count = 0;
                while (count < 5 && fails('\\' + name + '{x}'.repeat(count))) count++;
                return `${name} ${count} ${symbols[name] ?? ''}`.trimEnd();
            }).join('\n');
            """#, contentWorld: .page)
        let table = try XCTUnwrap(result as? String)
        if ProcessInfo.processInfo.environment["UPDATE_LATEX_TABLE"] != nil {
            let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "Sources/PreviewMarkdown/Math/LaTeXCommandTable.swift")
            let source = try String(contentsOf: file, encoding: .utf8)
            let start = try XCTUnwrap(source.range(of: "#\"\"\"\n")), end = try XCTUnwrap(source.range(of: "\n\"\"\"#"))
            try source.replacingCharacters(in: start.upperBound..<end.lowerBound, with: table).write(to: file, atomically: true, encoding: .utf8)
            return
        }
        XCTAssertTrue(table == LaTeXCommandTable.source, "MathJax changed: run with UPDATE_LATEX_TABLE=1")
    }

    @MainActor
    func testEverySuggestionRenders() async throws {
        let web = try await mathJax()
        let commands = LaTeXCatalogue.shared.entries.map(\.command)
        XCTAssertGreaterThan(commands.count, 600)
        let sources = commands.map { $0.template.replacingOccurrences(of: "▢", with: "x") }
        let result = try await web.callAsyncJavaScript(#"""
            await MathJax.startup.promise;
            return sources.map(tex => {
                try { return MathJax.tex2mml(tex, { display: true }).match(/data-mjx-error="([^"]*)"/)?.[1] ?? ''; }
                catch (error) { return String(error); }
            });
            """#, arguments: ["sources": sources], contentWorld: .page)
        let errors = try XCTUnwrap(result as? [String])
        for (source, error) in zip(sources, errors) { XCTAssertEqual(error, "", source) }
        // Placeholders are inserted empty, which has to be fine as well.
        XCTAssertFalse(commands.contains { $0.source.contains("▢") })
    }

    func testEveryPhraseLeadsToItsCommands() {
        let entries = LaTeXCatalogue.shared.entries
        for (words, targets) in LaTeXCatalogue.english {
            for target in targets {
                XCTAssertTrue(entries.contains { $0.command.name == target || $0.command.template == target }, "No command \(target)")
            }
            for word in words {
                let found = LaTeXMatcher.matches(for: word, isExplicit: true).map(\.command)
                for target in targets {
                    XCTAssertTrue(found.prefix(16).contains { $0.name == target || $0.template == target }, "\(word) should offer \(target)")
                }
                // A command of that very name goes first, such as `\cap` or `\dot`.
                let first = found.first { $0.name.lowercased() != word }
                if entries.first(where: { $0.command.name.lowercased() == word }) == nil {
                    XCTAssertTrue(targets.contains { $0 == first?.name || $0 == first?.template }, "\(word) gives \(first?.title ?? "nothing")")
                }
            }
        }
    }

    private func names(_ query: String, explicit: Bool = true) -> [String] {
        LaTeXMatcher.matches(for: query, isExplicit: explicit).map(\.command.name)
    }

    func testNamesPhrasesAndFuzzyLetters() {
        XCTAssertEqual(names("fr").first, "frac")
        XCTAssertEqual(names("frac").first, "frac")
        XCTAssertEqual(names("in").first, "in", "an exact name beats int and infty")
        XCTAssertTrue(Set(["int", "infty"]).isSubset(of: names("in")))
        XCTAssertEqual(names("De").first, "Delta")
        XCTAssertEqual(names("de").first, "delta")
        XCTAssertEqual(names("belongs to"), ["in"])
        XCTAssertEqual(names("Belongs").first, "in")
        XCTAssertEqual(Array(names("multiply").prefix(3)), ["times", "cdot", "ast"])
        XCTAssertEqual(names("mult").first, "times", "before the rare multimap")
        XCTAssertEqual(names("cross").first, "times")
        XCTAssertEqual(names("dotc").first, "cdot")
        XCTAssertEqual(names("frc").first, "frac", "a letter left out")
        XCTAssertTrue(names("rarrow").contains("rightarrow"))
        XCTAssertTrue(names("union").contains("biguplus") || names("union").contains("uplus"), "a later word of a Unicode name")
        XCTAssertEqual(names("").first, "frac")
        XCTAssertEqual(names("").count, LaTeXCatalogue.shared.entries.count)
        XCTAssertEqual(names("zzz"), [])
        XCTAssertEqual(LaTeXMatcher.matches(for: "belongs", isExplicit: true).first?.phrase, "belongs to")
        XCTAssertNil(LaTeXMatcher.matches(for: "in", isExplicit: true).first?.phrase)
        for hidden in ["newcommand", "def", "kern", "hskip", "label"] {
            XCTAssertFalse(names(hidden).contains(hidden))
        }
    }

    func testPlainWordsNeedAClearMatch() {
        XCTAssertEqual(names("frac", explicit: false).first, "frac")
        XCTAssertEqual(names("fr", explicit: false).first, "frac")
        XCTAssertEqual(names("belongs", explicit: false), ["in"])
        XCTAssertEqual(names("pi", explicit: false).first, "pi")
        for algebra in ["x", "a", "ab", "dx", "dy", "dt", "ax", "xy", "bc", "mn", "nk", "kx", "abc", "xyz", "frc"] {
            XCTAssertEqual(names(algebra, explicit: false), [], algebra)
        }
    }

    func testPhrasesWithSpaces() {
        for phrase in ["belongs t", "belongs ", "less than or eq", "dot pr", "dot product", "square ro", "square root", "not in", "partial de"] {
            XCTAssertFalse(names(phrase).isEmpty, phrase)
        }
        XCTAssertEqual(names("dot product").first, "cdot")
        XCTAssertEqual(names("square root").first, "sqrt")
        XCTAssertEqual(names("not in").first, "notin")
        for formula in ["alpha x", "in S", "in ", "to x", "sum x", "times a", "alpha ", "dot x", "not A"] {
            XCTAssertEqual(names(formula), [], formula)
        }
        XCTAssertEqual(names("belongs to", explicit: false), [])
    }

    func testMatchingIsFastEnoughForEveryKey() {
        _ = LaTeXCatalogue.shared
        let queries = ["", "f", "fr", "fra", "belongs to", "arrow", "xqz"]
        let clock = ContinuousClock()
        let time = clock.measure { for _ in 0..<20 { for query in queries { _ = LaTeXMatcher.matches(for: query, isExplicit: true) } } }
        print("matching:", time / (20 * queries.count))
        XCTAssertLessThan(time / (20 * queries.count), .milliseconds(20), "generous, because tests run unoptimized")
    }
}
