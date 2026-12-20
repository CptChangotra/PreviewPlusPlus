import Foundation
import XCTest

final class WebsiteTests: XCTestCase {
    private let site = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("website", isDirectory: true)

    func testSiteAssetsResolveRelativeToThePagesProject() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let css = try String(contentsOf: site.appendingPathComponent("styles.css"), encoding: .utf8)
        let references = html.matches(of: /(?:src|href)="([^"]+)"/).map { String($0.1) }
        let fonts = css.matches(of: /url\(([^)]+)\)/).map { String($0.1) }
        XCTAssertTrue(references.contains("styles.css"))
        XCTAssertTrue(references.contains("site.js"))

        for path in Set(references + fonts) where !path.hasPrefix("https://") && !path.hasPrefix("#") {
            let url = try XCTUnwrap(URL(string: path, relativeTo: site)?.standardizedFileURL)
            XCTAssertTrue(url.path.hasPrefix(site.path + "/"), "Outside Pages artifact: \(path)")
            XCTAssertTrue(FileManager.default.isReadableFile(atPath: url.path), "Missing site asset: \(path)")
        }
    }

    func testDownloadForMacLeadsToHomebrewWithoutDownloadingAnArchive() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        XCTAssertNotNil(html.firstMatch(of: /<a [^>]*href="#install"[^>]*>[^\n]*?Download for Mac<\/a>/))
        let install = try XCTUnwrap(html.firstMatch(of: /<section id="install"[^>]*>((?s:.*?))<\/section>/))
        XCTAssertTrue(install.1.contains("brew install --cask cptchangotra/tap/previewplusplus"))
        XCTAssertFalse(html.lowercased().contains(".zip"))
    }

    func testNavigationAndTourTargetsExist() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let ids = html.matches(of: /\bid="([^"]+)"/).map { String($0.1) }
        XCTAssertEqual(ids.count, Set(ids).count)
        for link in html.matches(of: /(?:href="#|aria-controls=")([^"]+)"/) {
            XCTAssertTrue(ids.contains(String(link.1)), "Missing target: \(link.1)")
        }
    }

    func testEveryFeatureAndHeroImageHasATourCaptionAndFullSizeLink() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let features = html.matches(of: /<figure id="[^"]+">/)
        let slides = html.matches(of: /<a [^>]*href="assets\/[^"]+"[^>]*>\s*<img [^>]*data-caption="[^"]+"[^>]*>/)
        XCTAssertFalse(features.isEmpty)
        XCTAssertEqual(slides.count, features.count + 1)
    }

    func testWorkspaceIsTheFirstAndOnlySelectedFeature() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let buttons = html.matches(of: /aria-pressed="(true|false)" aria-controls="([^"]+)"/)
        XCTAssertEqual(buttons.first?.2, "workspace")
        XCTAssertEqual(buttons.filter { $0.1 == "true" }.map { $0.2 }, ["workspace"])
        XCTAssertEqual(buttons.map { $0.2 }, html.matches(of: /<figure id="([^"]+)">/).map { $0.1 })
    }

    func testComparisonHasOneResultPerAppInEveryRow() throws {
        let html = try String(contentsOf: site.appendingPathComponent("index.html"), encoding: .utf8)
        let headers = html.matches(of: /<th scope="col">([^<]+)<\/th>/).map { $0.1 }
        XCTAssertEqual(headers, ["Feature", "Preview++", "Apple Preview", "Obsidian"])
        let rows = html.matches(of: /<tr>\s*<th scope="row">([^<]+)<\/th>((?s:.*?))<\/tr>/)
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let cells = row.2.matches(of: /<td>(.*?)<\/td>/)
            XCTAssertEqual(cells.count, headers.count - 1, String(row.1))
            for cell in cells {
                XCTAssertNotNil(cell.1.wholeMatch(of: /<span role="img" aria-label="(?:Yes">✅|No">❌)<\/span>/), String(row.1))
            }
        }
    }
}
