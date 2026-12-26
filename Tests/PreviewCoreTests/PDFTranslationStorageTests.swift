import AppKit
import CoreText
import PDFKit
@testable import PreviewCore
import XCTest

final class PDFTranslationStorageTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Translation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: - Paragraphs

    /// Lines of text at fixed places, as a PDF stores them.
    private func page(_ lines: [(text: String, x: CGFloat, y: CGFloat, size: CGFloat)], rotation: Int = 0) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        for line in lines {
            context.textPosition = CGPoint(x: line.x, y: line.y)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                string: line.text, attributes: [.font: NSFont.systemFont(ofSize: line.size)]
            )), context)
        }
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        document.page(at: 0)?.rotation = rotation
        return document
    }

    private let oneColumn: [(text: String, x: CGFloat, y: CGFloat, size: CGFloat)] = [
        ("Watering the garden", 72, 700, 22),
        ("Tomatoes like a deep watering twice a week, early in the day, before", 72, 660, 11),
        ("the sun is high enough to dry the leaves.", 72, 646, 11),
        ("Basil wilts quickly in the heat. Give it a little water every morning and", 72, 618, 11),
        ("keep it out of the wind.", 72, 604, 11)
    ]

    func testOneColumnKeepsItsHeadingAndParagraphs() async throws {
        let found = try await PDFParagraphs.find(onPage: 0, of: page(oneColumn))
        XCTAssertEqual(found.map(\.text), [
            "Watering the garden",
            "Tomatoes like a deep watering twice a week, early in the day, before the sun is high enough to dry the leaves.",
            "Basil wilts quickly in the heat. Give it a little water every morning and keep it out of the wind."
        ])
        XCTAssertEqual(found.map(\.top.y), found.map(\.top.y).sorted(by: >))
        XCTAssertEqual(found[1].top.x, 72, accuracy: 3)
        XCTAssertEqual(found[1].top.y, 670, accuracy: 6)
    }

    func testRotatedPageReadsTheSame() async throws {
        let upright = try await PDFParagraphs.find(onPage: 0, of: page(oneColumn))
        for rotation in [90, 180, 270] {
            let document = try page(oneColumn, rotation: rotation)
            let found = try await PDFParagraphs.find(onPage: 0, of: document)
            XCTAssertEqual(Set(found.map(\.text).joined(separator: " ").split(separator: " ")),
                           Set(upright.map(\.text).joined(separator: " ").split(separator: " ")), "\(rotation)")
            let bounds = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
            XCTAssertTrue(found.allSatisfy { bounds.insetBy(dx: -2, dy: -2).contains($0.top) }, "\(rotation)")
        }
    }

    func testTwoColumnsReadDownTheLeftOneFirst() async throws {
        let left = ["The left column talks about", "bread, which needs flour and", "a warm place to rise."]
        let right = ["The right column talks about", "soup, which needs a big pot", "and a slow afternoon."]
        let lines = left.enumerated().map { ($1, CGFloat(60), 700 - CGFloat($0) * 14, CGFloat(11)) }
            + right.enumerated().map { ($1, CGFloat(330), 700 - CGFloat($0) * 14, CGFloat(11)) }
        let found = try await PDFParagraphs.find(onPage: 0, of: page(lines))
        XCTAssertEqual(found.map(\.text), [left.joined(separator: " "), right.joined(separator: " ")])
    }

    func testChineseLinesJoinWithoutSpaces() async throws {
        let found = try await PDFParagraphs.find(onPage: 0, of: page([
            ("院子里的番茄每周需要浇两次水，最好在清晨太阳还不太高的时候", 72, 700, 12),
            ("进行，这样叶子不容易被晒伤。", 72, 684, 12),
            ("罗勒怕热，每天早上都要浇一点水，并且放在没有风的地方才能", 72, 652, 12),
            ("长得好。", 72, 636, 12)
        ]))
        // PDFKit itself reads a space after a wide comma.
        XCTAssertEqual(found.map { $0.text.replacing("， ", with: "，") }, [
            "院子里的番茄每周需要浇两次水，最好在清晨太阳还不太高的时候进行，这样叶子不容易被晒伤。",
            "罗勒怕热，每天早上都要浇一点水，并且放在没有风的地方才能长得好。"
        ])
    }

    // MARK: - Headings and lists

    private typealias Style = PDFParagraph.Style

    /// Blocks of lines, each with the same size and weight.
    private func styled(_ blocks: [(lines: [String], size: CGFloat, isBold: Bool)]) -> [(text: String, style: Style)] {
        PDFParagraphs.styled(blocks.map { block in
            block.lines.map { .init(text: $0, rect: .zero, size: block.size, isBold: block.isBold) }
        })
    }

    private func body(_ lines: String...) -> (lines: [String], size: CGFloat, isBold: Bool) { (lines, 11, false) }
    private let prose = ["Tomatoes like a deep watering twice a week, early in the day, before", "the sun is high enough to dry the leaves."]

    func testHeadingsComeFromTypeSizeAndWeight() async throws {
        var lines = oneColumn
        lines.append(("Feeding", 72, 570, 14))
        lines.append(("Mix a handful of compost into every pot in spring, and add a weak", 72, 540, 11))
        lines.append(("liquid feed every two weeks.", 72, 526, 11))
        let found = try await PDFParagraphs.find(onPage: 0, of: page(lines))
        XCTAssertEqual(found.map(\.style), [.heading(level: 1), .body, .body, .heading(level: 2), .body])

        XCTAssertEqual(styled([(["1. Watering"], 11, true), (prose, 11, false), (prose, 11, false)]).map(\.style),
                       [.heading(level: 2), .body, .body])
        // Most embedded fonts don't say that they are bold. A section number does the job then.
        XCTAssertEqual(styled([body("2.1 Soil and Compost"), (prose, 11, false), (["3 Feeding"], 12, false), (prose, 11, false)]).map(\.style),
                       [.heading(level: 2), .body, .heading(level: 2), .body])
    }

    func testUnclearHeadingsStayBodyText() {
        let long = (prose, CGFloat(11), false)
        for block: (lines: [String], size: CGFloat, isBold: Bool) in [
            (["T"], 40, false), // A drop cap.
            (["x = 4 + 5 * 12 / 7"], 16, false),
            (["Give the basil a little water."], 14, false),
            (["one line of large type", "and another line of it", "and a third line"], 14, false),
            (["Slightly larger words"], 12, false),
            (["• Water the roses"], 14, false),
            (["2 Tomatoes and basil"], 11, false),
            (["2.5 liters for every pot"], 11, false),
            (["2.1 Soil and Compost . . . . . . . . . . . . . 7"], 11, false)
        ] {
            let found = styled([long, block, long, long])
            if case .heading = found[1].style { XCTFail("\(block)") }
        }
        // Bold words above one short line may be a table, and on a page set in bold they mean nothing.
        XCTAssertEqual(styled([long, (["Plant"], 11, true), body("Basil"), long]).map(\.style), Array(repeating: .body, count: 4))
        XCTAssertEqual(styled([(["Plant"], 11, true), (prose, 11, true), long]).map(\.style), Array(repeating: .body, count: 3))
        // Footnotes that outweigh the text do not make it a heading.
        let small = (Array(repeating: "small print about where every seed came from", count: 6), CGFloat(8), false)
        XCTAssertEqual(styled([(["The last line of a paragraph that went on for a while and then some"], 11, false),
                               (["Another one that also went on for a while and then some more words"], 11, false), small]).map(\.style),
                       Array(repeating: .body, count: 3))
    }

    func testListItemsLoseTheirMarkerAndKeepTheirNumber() async throws {
        let found = try await PDFParagraphs.find(onPage: 0, of: page([
            ("Before you start, get these things ready and put them on the table:", 72, 700, 11),
            ("• A watering can with a long spout", 90, 680, 11),
            ("• Two bags of compost", 90, 664, 11),
            ("Then follow the steps below, one at a time and in this order, please:", 72, 636, 11),
            ("4. Fill the pots", 90, 616, 11),
            ("5. Press the soil down", 90, 600, 11)
        ]))
        XCTAssertEqual(found.map(\.text), [
            "Before you start, get these things ready and put them on the table:",
            "A watering can with a long spout", "Two bags of compost",
            "Then follow the steps below, one at a time and in this order, please:",
            "Fill the pots", "Press the soil down"
        ])
        XCTAssertEqual(found.map(\.style), [
            .body, .listItem(marker: "•"), .listItem(marker: "•"), .body, .listItem(marker: "4."), .listItem(marker: "5.")
        ])
        XCTAssertEqual(styled([body("- one"), body("- two"), body("（一）三"), body("(1) three"), body("(2) four")]).map(\.style), [
            .listItem(marker: "•"), .listItem(marker: "•"), .body, .listItem(marker: "(1)"), .listItem(marker: "(2)")
        ])
    }

    func testUnclearListItemsStayBodyText() {
        for texts in [
            ["12. March was a cold month."], ["3.5 liters are enough.", "4.5 liters are too much."], ["A. Gardener wrote this."],
            ["- he said, and left."], ["1. First", "7. Seventh"], ["1. First", "2) Second"], ["•"], ["[1] A book", "[2] Another"]
        ] {
            let found = styled(texts.map { body($0) })
            XCTAssertEqual(found.map(\.style), texts.map { _ in Style.body }, "\(texts)")
            XCTAssertEqual(found.map(\.text), texts)
        }
    }

    /// Line heights in a scan are too uneven to show a larger type, so only a section number makes a heading.
    func testAScanHasHeadingsOnlyWithASectionNumber() async throws {
        let source = try page([
            ("Watering the garden", 72, 700, 22),
            ("Tomatoes like a deep watering twice a week, early in the day, before", 72, 660, 12),
            ("the sun is high enough to dry the leaves.", 72, 645, 12),
            ("2.1 Basil and Mint", 72, 615, 12),
            ("Both wilt quickly in the heat. Give them a little water every morning", 72, 585, 12),
            ("and keep them out of the wind.", 72, 570, 12)
        ])
        let scan = PDFDocument()
        let picture = try XCTUnwrap(source.page(at: 0)).thumbnail(of: CGSize(width: 1700, height: 2200), for: .mediaBox)
        scan.insert(try XCTUnwrap(PDFPage(image: picture)), at: 0)
        let found = try await PDFParagraphs.find(onPage: 0, of: scan)
        XCTAssertEqual(found.map(\.style), [.body, .body, .heading(level: 2), .body], "\(found.map(\.text))")
    }

    func testAWordSplitAcrossLinesIsWhole() {
        XCTAssertEqual(PDFParagraphs.join(["a water-", "ing can"]), "a watering can")
        XCTAssertEqual(PDFParagraphs.join(["the North-", "South road"]), "the North- South road")
    }

    /// Vision crashes when several of its requests run at once, so these have to take turns.
    func testScansReadAtTheSameTimeAllFinish() async throws {
        let source = try page(oneColumn)
        nonisolated(unsafe) let scan = PDFDocument()
        let picture = try XCTUnwrap(source.page(at: 0)).thumbnail(of: CGSize(width: 1700, height: 2200), for: .mediaBox)
        for index in 0..<3 { scan.insert(try XCTUnwrap(PDFPage(image: picture)), at: index) }
        async let first = PDFParagraphs.find(onPage: 0, of: scan)
        async let second = PDFParagraphs.find(onPage: 1, of: scan)
        async let third = PDFParagraphs.find(onPage: 2, of: scan)
        for found in try await [first, second, third] {
            // Only the large title, since some Macs misread the small lines.
            XCTAssertEqual(found.first?.text, "Watering the garden", "\(found.map(\.text))")
        }
    }

    // MARK: - Saved translations

    func testSavedTranslationsDependOnTextLanguagesAndEngine() throws {
        let store = try WorkspaceStore(inMemory: true)
        let key = WorkspaceStore.translationKey(for: "Hello", style: .body, from: "en", to: "es", engine: "one")
        try store.saveTranslations([key: "Hola"])
        XCTAssertEqual(try store.savedTranslation(forKey: key), "Hola")
        for other in [
            WorkspaceStore.translationKey(for: "Hello.", style: .body, from: "en", to: "es", engine: "one"),
            WorkspaceStore.translationKey(for: "Hello", style: .heading(level: 1), from: "en", to: "es", engine: "one"),
            WorkspaceStore.translationKey(for: "Hello", style: .listItem(marker: "•"), from: "en", to: "es", engine: "one"),
            WorkspaceStore.translationKey(for: "Hello", style: .body, from: "en", to: "fr", engine: "one"),
            WorkspaceStore.translationKey(for: "Hello", style: .body, from: "de", to: "es", engine: "one"),
            WorkspaceStore.translationKey(for: "Hello", style: .body, from: "en", to: "es", engine: "two")
        ] {
            XCTAssertNil(try store.savedTranslation(forKey: other))
        }
        XCTAssertFalse(key.contains("Hello"))
        try store.clearSavedTranslations()
        XCTAssertNil(try store.savedTranslation(forKey: key))
    }

    /// The table takes no version number, so it appears whatever version another build left behind, and never stops
    /// a later step from running.
    func testTranslationTableAppearsWithoutTakingAVersion() throws {
        func version(_ store: WorkspaceStore) throws -> [Int] {
            try store.db.query("SELECT MAX(version) FROM schema_version;") { $0.int(at: 0) }
        }
        for newerBy in [0, 1] {
            let url = folder.appendingPathComponent("\(newerBy).sqlite")
            var expected: [Int] = []
            do {
                let store = try WorkspaceStore(databaseURL: url)
                try store.db.execute("DROP TABLE translation_cache;")
                if newerBy > 0 {
                    try store.db.execute("INSERT INTO schema_version (version) SELECT MAX(version) + 1 FROM schema_version;")
                }
                expected = try version(store)
            }
            do {
                let store = try WorkspaceStore(databaseURL: url)
                try store.saveTranslations(["key": "kept"])
                XCTAssertEqual(try version(store), expected)
            }
            XCTAssertEqual(try WorkspaceStore(databaseURL: url).savedTranslation(forKey: "key"), "kept")
        }
    }

    func testChosenLanguageIsRemembered() throws {
        let url = folder.appendingPathComponent("settings.sqlite")
        do {
            let store = try WorkspaceStore(databaseURL: url)
            XCTAssertNil(try store.fetchSettings().translationLanguageID)
            var settings = try store.fetchSettings()
            settings.translationLanguageID = "zh-Hans"
            try store.saveSettings(settings)
        }
        XCTAssertEqual(try WorkspaceStore(databaseURL: url).fetchSettings().translationLanguageID, "zh-Hans")
    }

    // MARK: - Tabs

    func testTranslationTabNamesItsPDF() {
        for path in ["/tmp/A 100% plan #2?.pdf", "/tmp/报告.pdf", "/tmp/plain.pdf"] {
            let tab = TranslationTab.path(forPDF: path)
            XCTAssertEqual(TranslationTab.pdfPath(of: tab), path)
            XCTAssertEqual(URL(string: tab).map(DocumentKind.detect), .translation, tab)
        }
        XCTAssertNil(TranslationTab.pdfPath(of: "/tmp/plain.pdf"))
    }

    func testRenamingAPDFOrItsFolderMovesSavedTranslationTabs() throws {
        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "Reading", rootPath: "/tmp/Reading")
        try store.saveWorkspace(workspace)
        try store.saveTabs([TabState(
            workspaceID: workspace.id, filePath: TranslationTab.path(forPDF: "/tmp/Reading/In Box/Old.pdf"),
            title: "Old.pdf (Translation)", kind: .translation, orderIndex: 0
        )], for: workspace.id)
        let inBox = URL(fileURLWithPath: "/tmp/Reading/In Box")
        try store.replaceFilePath(inBox.appendingPathComponent("Old.pdf"), with: inBox.appendingPathComponent("New.pdf"))
        let renamed = try store.fetchTabs(for: workspace.id)
        XCTAssertEqual(renamed.map(\.translatedPDFPath), ["/tmp/Reading/In Box/New.pdf"])
        XCTAssertEqual(renamed.map(\.title), ["New.pdf (Translation)"])
        try store.replaceFolderPathPrefix(inBox, with: URL(fileURLWithPath: "/tmp/Reading/书 100%"))
        XCTAssertEqual(try store.fetchTabs(for: workspace.id).map(\.translatedPDFPath), ["/tmp/Reading/书 100%/New.pdf"])
    }
}
