import Foundation
import XCTest

final class WebsiteTests: XCTestCase {
    private let site = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("site", isDirectory: true)

    func testSiteAssetsResolveRelativeToThePagesProject() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let css = try String(contentsOf: site.appendingPathComponent("style.css"), encoding: .utf8)
        let references = html.matches(of: /(?:src|href|poster)="([^"]+)"/).map { String($0.1) }
        let srcsetRefs = html.matches(of: /(?:srcset|imagesrcset)="([^"]+)"/).flatMap { match in
            match.1.split(separator: ",").compactMap { entry in
                entry.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init)
            }
        }
        let fonts = css.matches(of: /url\(([^)]+)\)/).map { String($0.1).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
        XCTAssertTrue(references.contains("style.css"))
        XCTAssertTrue(references.contains("main.js"))

        for path in Set(references + srcsetRefs + fonts) where !path.hasPrefix("https://") && !path.hasPrefix("#") && !path.hasPrefix("data:") {
            let url = try XCTUnwrap(URL(string: path, relativeTo: site)?.standardizedFileURL)
            XCTAssertTrue(url.path.hasPrefix(site.path + "/"), "Outside Pages artifact: \(path)")
            XCTAssertTrue(FileManager.default.isReadableFile(atPath: url.path), "Missing site asset: \(path)")
        }
    }

    func testInstallSectionIncludesHomebrewCommand() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let install = try XCTUnwrap(html.firstMatch(of: /<section id="install"[^>]*>((?s:.*?))<\/section>/))
        XCTAssertTrue(install.1.contains("brew install --cask cptchangotra/tap/previewplusplus"))
    }

    func testNavigationAndAnchorTargetsExist() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let ids = html.matches(of: /\bid="([^"]+)"/).map { String($0.1) }
        XCTAssertEqual(ids.count, Set(ids).count)
        for link in html.matches(of: /(?:href="#|aria-controls=")([^"]+)"/) {
            XCTAssertTrue(ids.contains(String(link.1)), "Missing target: \(link.1)")
        }
    }

    func testTourStepsMatchScreenshotsInOrder() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let steps = html.matches(of: /data-step="([^"]+)"/).map { String($0.1) }
        let shots = html.matches(of: /data-shot="([^"]+)"/).map { String($0.1) }
        XCTAssertFalse(steps.isEmpty)
        XCTAssertEqual(steps, shots)
    }

    func testFeatureCardsShowDarkModeAndLayoutShortcuts() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let cards = html.matches(of: /<article class="card">((?s:.*?))<\/article>/).map { String($0.1) }
        let darkPages = try XCTUnwrap(cards.first { $0.contains("<h3>Dark pages, per PDF.</h3>") })
        let layouts = try XCTUnwrap(cards.first { $0.contains("<h3>Switch layouts fast.</h3>") })

        XCTAssertEqual(darkPages.matches(of: /<kbd>([^<]+)<\/kbd>/).map { String($0.1) }.joined(), "⌃⌘⇧D")
        let shortcuts = layouts.matches(of: /<dd>((?s:.*?))<\/dd>/).map { row in
            row.1.matches(of: /<kbd>([^<]+)<\/kbd>/).map { String($0.1) }.joined()
        }
        // Fit height and fit width share one row: ⌘⌥H / W.
        XCTAssertEqual(shortcuts, ["⌘⌥←→", "⌘⌥HW"])
        XCTAssertTrue(layouts.contains("Command Option Left Arrow"))
        XCTAssertTrue(layouts.contains("Command Option Right Arrow"))
        XCTAssertTrue(layouts.contains("Command Option H"))
        XCTAssertTrue(layouts.contains("Command Option W"))
    }

    func testComparisonHasOneResultPerAppInEveryRow() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let headers = html.matches(of: /<th scope="col">([^<]+)<\/th>/).map { $0.1 }
        XCTAssertEqual(headers, ["Preview++", "Apple Preview", "Obsidian"])
        let rows = html.matches(of: /<tr[^>]*>\s*<th scope="row">([^<]+)<\/th>((?s:.*?))<\/tr>/)
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let cells = row.2.matches(of: /<td>(.*?)<\/td>/)
            XCTAssertEqual(cells.count, headers.count, String(row.1))
            for cell in cells {
                XCTAssertNotNil(cell.1.wholeMatch(of: /<span class="(?:yes|no)" role="img" aria-label="(?:yes|no)">(?:✓|—)<\/span>/), String(row.1))
            }
        }
    }
}
