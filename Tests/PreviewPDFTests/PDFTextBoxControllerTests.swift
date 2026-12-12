import AppKit
import PDFKit
@testable import PreviewPDF
import XCTest

@MainActor
final class PDFTextBoxControllerTests: XCTestCase {
    @MainActor
    private struct Fixture {
        let document = PDFDocument()
        let controller = TextBoxController()
        let undo = UndoManager()
        let tabID = UUID()
        let page: PDFPage
        let box = CGRect(x: 55, y: 272, width: 130, height: 45)

        init() throws {
            try PDFDocumentEngine().addPage(style: .blank, in: document)
            page = try XCTUnwrap(document.page(at: 0))
            undo.groupsByEvent = false
        }

        func begin(_ annotation: PDFAnnotation? = nil, bounds: CGRect? = nil) {
            XCTAssertTrue(controller.begin(tabID: tabID, document: document, pageIndex: 0, displayBox: .cropBox,
                                           annotation: annotation, bounds: bounds ?? box))
        }

        func add(_ text: String = "Sample") throws -> PDFAnnotation {
            begin()
            controller.update(text: text)
            return try XCTUnwrap(controller.commit(document: document, undoManager: undo) {})
        }

        func reopen(_ annotation: PDFAnnotation) throws -> PDFAnnotation {
            let reopened = try XCTUnwrap(PDFDocument(data: XCTUnwrap(document.dataRepresentation())))
            return try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.contents == annotation.contents })
        }
    }

    func test_fault_1_fontFaceRoundTripsWithoutClassification() async throws {
        for name in ["Georgia", "Courier", "HelveticaNeue", "Menlo-Regular"] {
            let fixture = try Fixture()
            let face = try XCTUnwrap(NSFont(name: name, size: 19))
            let annotation = try fixture.add()
            annotation.font = face
            fixture.begin(annotation)
            fixture.controller.update(text: "Edited")
            fixture.controller.commit(document: fixture.document, undoManager: fixture.undo) {}
            let saved = try fixture.reopen(annotation)
            XCTAssertEqual(saved.font?.fontName, face.fontName)
            XCTAssertEqual(saved.font?.pointSize, face.pointSize)
        }
    }

    func test_fault_2_textOnlyEditPreservesNativeStyleDictionary() async throws {
        let fixture = try Fixture()
        let annotation = try fixture.add()
        annotation.font = NSFont(name: "Georgia-Italic", size: 18)
        annotation.fontColor = NSColor(srgbRed: 0.13, green: 0.56, blue: 0.31, alpha: 0.62)
        annotation.interiorColor = NSColor(srgbRed: 0.22, green: 0.65, blue: 0.44, alpha: 0.83)
        annotation.alignment = .center
        let before = TextBoxDraft(annotation: annotation)
        let propertiesBefore = annotation.annotationKeyValues as NSDictionary
        fixture.begin(annotation)
        fixture.controller.update(text: "Simple")
        fixture.controller.commit(document: fixture.document, undoManager: fixture.undo) {}
        let after = TextBoxDraft(annotation: annotation)
        XCTAssertEqual(before.style, after.style)
        XCTAssertEqual(before.bounds, after.bounds)
        XCTAssertEqual(after.text, "Simple")
        for key in [PDFAnnotationKey.defaultAppearance, .interiorColor, .color, .border] {
            XCTAssertEqual(String(describing: propertiesBefore[key.rawValue]),
                           String(describing: annotation.annotationKeyValues[key.rawValue]))
        }
    }

    func test_fault_3_resizeUndoRedoUpdatesTheDocumentAndSkipsDetachedBoxes() async throws {
        let fixture = try Fixture()
        let annotation = try fixture.add()
        var updates = 0
        let resized = fixture.box.insetBy(dx: -10, dy: -10)
        fixture.controller.change(annotation, bounds: resized, on: fixture.page, displayBox: .cropBox,
                                  undoManager: fixture.undo) { updates += 1 }
        XCTAssertEqual(annotation.bounds, resized)
        fixture.undo.undo()
        XCTAssertEqual(annotation.bounds, fixture.box)
        fixture.undo.redo()
        XCTAssertEqual(annotation.bounds, resized)
        XCTAssertEqual(updates, 3)
        fixture.page.removeAnnotation(annotation)
        fixture.undo.undo()
        XCTAssertNil(annotation.page)
        XCTAssertEqual(updates, 3)
    }

    func test_fault_4_emptyNewAndRestoredOriginalAreClean() async throws {
        let fixture = try Fixture()
        fixture.begin()
        var updates = 0
        XCTAssertNil(fixture.controller.commit(document: fixture.document, undoManager: fixture.undo) { updates += 1 })
        XCTAssertFalse(fixture.undo.canUndo)
        let annotation = try fixture.add()
        fixture.undo.removeAllActions()
        fixture.begin(annotation)
        fixture.controller.update(text: "Temporary")
        fixture.controller.update(text: "Sample")
        fixture.controller.commit(document: fixture.document, undoManager: fixture.undo) { updates += 1 }
        XCTAssertEqual(updates, 0)
        XCTAssertFalse(fixture.undo.canUndo)
    }

    func test_fault_5_draftDoesNotAppearInSerializedPDFBeforeCommit() async throws {
        let fixture = try Fixture()
        fixture.begin()
        fixture.controller.update(text: "Only a draft")
        XCTAssertTrue(fixture.page.annotations.isEmpty)
        let reopened = try XCTUnwrap(PDFDocument(data: XCTUnwrap(fixture.document.dataRepresentation())))
        XCTAssertEqual(reopened.page(at: 0)?.annotations.count, 0)
        fixture.controller.cancelEditing()
        XCTAssertTrue(fixture.page.annotations.isEmpty)
    }

    func test_fault_6_clampsAllCornersAndRejectsBadPageIndex() async throws {
        let fixture = try Fixture()
        XCTAssertFalse(fixture.controller.begin(tabID: fixture.tabID, document: fixture.document, pageIndex: -1,
                                               displayBox: .cropBox))
        XCTAssertFalse(fixture.controller.begin(tabID: fixture.tabID, document: fixture.document, pageIndex: 1,
                                               displayBox: .cropBox))
        for rotation in [0, 90, 180, 270] {
            fixture.page.rotation = rotation
            let page = fixture.page.bounds(for: .cropBox)
            for x in [page.minX - 10, page.maxX + 10] {
                for y in [page.minY - 10, page.maxY + 10] {
                    fixture.begin(bounds: CGRect(x: x, y: y, width: page.width + 10, height: page.height + 10))
                    fixture.controller.update(text: "Edge")
                    let annotation = try XCTUnwrap(fixture.controller.commit(document: fixture.document,
                                                                              undoManager: fixture.undo) {})
                    XCTAssertTrue(page.contains(annotation.bounds))
                }
            }
        }
    }

    func test_fault_7_existingDraftCanBeCancelledWithoutChangingAnnotation() async throws {
        let fixture = try Fixture()
        let annotation = try fixture.add()
        let initial = TextBoxDraft(annotation: annotation)
        let originalKeys = annotation.annotationKeyValues.mapValues { String(describing: $0) }
        fixture.begin(annotation)
        fixture.controller.update(text: "Different", bounds: fixture.box.offsetBy(dx: 4, dy: 8))
        fixture.controller.cancelEditing()
        XCTAssertEqual(TextBoxDraft(annotation: annotation), initial)
        XCTAssertEqual(annotation.annotationKeyValues.mapValues { String(describing: $0) }, originalKeys)
    }

    func test_fault_8_bothPathsGoThroughTheSameEditPhase() async throws {
        let fixture = try Fixture()
        XCTAssertEqual(fixture.controller.phase, .idle)
        fixture.controller.setArmed(true)
        XCTAssertEqual(fixture.controller.phase, .armed)
        fixture.begin()
        XCTAssertEqual(fixture.controller.phase, .editing)
        fixture.controller.setArmed(false)
        XCTAssertEqual(fixture.controller.phase, .editing)
        fixture.controller.update(text: "Initial")
        let annotation = try XCTUnwrap(fixture.controller.commit(document: fixture.document,
                                                                  undoManager: fixture.undo) {
            XCTAssertEqual(fixture.controller.phase, .committing)
        })
        XCTAssertEqual(fixture.controller.phase, .idle)
        fixture.begin(annotation)
        XCTAssertEqual(fixture.controller.phase, .editing)
        fixture.controller.cancelEditing()
        XCTAssertEqual(fixture.controller.phase, .idle)
    }

    func test_fault_9a_exactWeightsRemainInDraft() async throws {
        let fixture = try Fixture()
        let annotation = try fixture.add()
        for font in [NSFont.Weight.black, .heavy, .semibold, .light].map({ NSFont.systemFont(ofSize: 17, weight: $0) }) {
            annotation.font = font
            fixture.begin(annotation)
            XCTAssertEqual(fixture.controller.editing?.draft.style.font, font)
            fixture.controller.cancelEditing()
        }
    }

    func test_fault_9b_readsOnlyExplicitInteriorFill() async throws {
        let annotation = PDFAnnotation(bounds: .zero, forType: .freeText, withProperties: nil)
        XCTAssertNil(TextBoxStyle(annotation: annotation).fill)
        annotation.interiorColor = .clear
        XCTAssertEqual(TextBoxStyle(annotation: annotation).fill, .clear)
        let tint = NSColor(calibratedRed: 0.34, green: 0.17, blue: 0.77, alpha: 0.65)
        annotation.interiorColor = tint
        XCTAssertEqual(TextBoxStyle(annotation: annotation).fill, tint)
    }

    func test_fault_9c_italicAndObliqueFacesRemainUnchanged() async throws {
        let fixture = try Fixture()
        let annotation = try fixture.add()
        for name in ["Georgia-Italic", "Helvetica-Oblique"] {
            let face = try XCTUnwrap(NSFont(name: name, size: 17))
            annotation.font = face
            fixture.begin(annotation)
            XCTAssertEqual(fixture.controller.editing?.draft.style.font.fontName, face.fontName)
            fixture.controller.cancelEditing()
        }
    }

    func test_fault_9d_arbitraryColorAndAlphaRemainExactInDraft() async throws {
        let fixture = try Fixture()
        let annotation = try fixture.add()
        var style = TextBoxStyle(annotation: annotation)
        style.textColor = NSColor(srgbRed: 0.314, green: 0.072, blue: 0.61, alpha: 0.47)
        style.fill = NSColor(srgbRed: 0.34, green: 0.31, blue: 0.77, alpha: 0.5)
        fixture.begin(annotation)
        fixture.controller.update(style: style)
        XCTAssertEqual(fixture.controller.editing?.draft.style.textColor, style.textColor)
        XCTAssertEqual(fixture.controller.editing?.draft.style.fill, style.fill)
        fixture.controller.commit(document: fixture.document, undoManager: fixture.undo) {}
        XCTAssertEqual(annotation.interiorColor, style.fill)
        let saved = try fixture.reopen(annotation)
        XCTAssertEqual(saved.fontColor?.alphaComponent, 1)
        XCTAssertEqual(saved.interiorColor?.alphaComponent, 1)
    }

    func test_fault_9e_draftResizeCommitsOnlyFinalBounds() async throws {
        let fixture = try Fixture()
        let annotation = try fixture.add()
        fixture.begin(annotation)
        let first = fixture.box.insetBy(dx: -8, dy: -5)
        let final = fixture.box.offsetBy(dx: 18, dy: 9).insetBy(dx: -13, dy: -10)
        fixture.controller.update(bounds: first)
        fixture.controller.update(bounds: final)
        XCTAssertEqual(annotation.bounds, fixture.box)
        fixture.controller.commit(document: fixture.document, undoManager: fixture.undo) {}
        XCTAssertEqual(annotation.bounds, final)
    }
    func testFontSizeChangePreservesOtherSelectedFacesAndUndoesAsOneAction() async throws {
        let fixture = try Fixture()
        let first = try fixture.add("First")
        let second = try fixture.add("Second")
        first.font = NSFont(name: "Georgia-Italic", size: 15)
        second.font = NSFont(name: "Courier", size: 16)
        fixture.controller.select(first, in: fixture.tabID)
        fixture.controller.select(second, in: fixture.tabID, extending: true)
        var style = TextBoxStyle(annotation: second)
        style.font = try XCTUnwrap(NSFont(name: "Courier", size: 24))
        fixture.controller.updateSelectionStyle(style, in: fixture.document, displayBox: .cropBox,
                                                undoManager: fixture.undo) {}
        XCTAssertEqual(first.font?.fontName, "Georgia-Italic")
        XCTAssertEqual(second.font?.fontName, "Courier")
        XCTAssertEqual(first.font?.pointSize, 24)
        XCTAssertEqual(second.font?.pointSize, 24)
        fixture.undo.undo()
        XCTAssertEqual(first.font?.pointSize, 15)
        XCTAssertEqual(second.font?.pointSize, 16)
    }

    func testExplicitFontAndPresetChoicesApplyWhenThePrimarySelectionAlreadyMatches() async throws {
        let fixture = try Fixture()
        let first = try fixture.add("First")
        let second = try fixture.add("Second")
        first.font = NSFont(name: "Courier", size: 17)
        first.alignment = .right
        second.font = NSFont(name: "Georgia", size: 20)
        second.alignment = .center
        fixture.controller.select(first, in: fixture.tabID)
        fixture.controller.select(second, in: fixture.tabID, extending: true)

        fixture.controller.formatSelection(in: fixture.document, displayBox: .cropBox, undoManager: fixture.undo, apply: {
            if let font = NSFont(name: "Georgia", size: $0.font.pointSize) { $0.font = font }
        }, onChange: {})
        XCTAssertEqual(first.font?.fontName, "Georgia")
        XCTAssertEqual(first.font?.pointSize, 17)
        XCTAssertEqual(second.font?.pointSize, 20)

        let preset = TextBoxStyle(annotation: second)
        fixture.controller.formatSelection(in: fixture.document, displayBox: .cropBox, undoManager: fixture.undo,
                                           apply: { $0 = preset }, onChange: {})
        XCTAssertEqual(first.font?.pointSize, 20)
        XCTAssertEqual(first.alignment, .center)

        fixture.undo.undo()
        XCTAssertEqual(first.font?.pointSize, 17)
        XCTAssertEqual(first.alignment, .right)
    }

}
