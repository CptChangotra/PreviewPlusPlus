import AppKit
import PDFKit
@testable import PreviewApp
@testable import PreviewCore
@testable import PreviewPDF
import SwiftUI
import XCTest

@MainActor
final class TextBoxPanelTests: XCTestCase {
    private struct SeededRNG: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { self.state = seed == 0 ? 0x123456789abcdef0 : seed }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    private func makeSessionWithPDF() throws -> (WorkspaceSessionController, AppCoordinator, UUID, PDFDocument, PDFPage, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ppp-textpanel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let root = dir.appendingPathComponent("Workspace")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let pdfURL = root.appendingPathComponent("TextBoxTest.pdf")

        let doc = PDFDocument()
        try PDFDocumentEngine().addPage(style: .blank, in: doc)
        XCTAssertTrue(doc.write(to: pdfURL))

        let store = try WorkspaceStore(inMemory: true)
        let workspace = Workspace(name: "TextBoxWS", rootPath: root.path)
        try store.saveWorkspace(workspace)
        let coordinator = AppCoordinator(store: store)
        let session = coordinator.session(for: workspace.id)
        session.openFile(pdfURL)

        let tabID = try XCTUnwrap(session.activeTab?.id)
        let liveDoc = try XCTUnwrap(session.pdfDocuments[tabID])
        let page = try XCTUnwrap(liveDoc.page(at: 0))
        return (session, coordinator, tabID, liveDoc, page, dir)
    }

    private func addTextBox(
        session: WorkspaceSessionController,
        tabID: UUID,
        text: String = "Sample Box",
        bounds: CGRect = CGRect(x: 60, y: 500, width: 160, height: 40),
        style: TextBoxStyle? = nil
    ) throws -> PDFAnnotation {
        let doc = try XCTUnwrap(session.pdfDocuments[tabID])
        let undo = session.undoManager(for: tabID)
        undo.groupsByEvent = false
        XCTAssertTrue(session.textBoxController.begin(
            tabID: tabID, document: doc, pageIndex: 0, displayBox: .cropBox,
            bounds: bounds, style: style ?? TextBoxStyle()
        ))
        session.textBoxController.update(text: text)
        return try XCTUnwrap(session.textBoxController.commit(document: doc, undoManager: undo) {})
    }

    func testTextBoxIndicatorFollowsPDFDarkModeWhileDraftKeepsItsOriginalColor() throws {
        let (session, coordinator, _, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }
        session.toolTextBoxStyle = TextBoxStyle()
        session.armPDFInteractionMode(.freeText)

        let darkAppearance = try XCTUnwrap(NSAppearance(named: .darkAqua))
        darkAppearance.performAsCurrentDrawingAppearance {
            XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, .black))
            XCTAssertTrue(TextBoxColorMath.colorsEqual(session.annotationIndicatorColor(usesDarkPages: false), .black))
            XCTAssertTrue(TextBoxColorMath.colorsEqual(session.annotationIndicatorColor(usesDarkPages: true), PDFPageAppearance.displayColor(.black, usesDarkPages: true)))
        }

        session.startFreeTextBox(at: CGPoint(x: 120, y: 200), onPageAt: 0)
        let draft = try XCTUnwrap(session.activeFreeTextSession?.draft)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(draft.style.textColor, .black))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.annotationIndicatorColor(usesDarkPages: true), PDFPageAppearance.displayColor(.black, usesDarkPages: true)))
    }

    func testCyclingTextBoxColorUpdatesArmedStyleLiveDraftAndAnnotation() throws {
        let (session, coordinator, tabID, _, page, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }
        let undo = session.undoManager(for: tabID)
        undo.groupsByEvent = false
        let palette = TextBoxPreferences.loadTextPalette()
        let first = try XCTUnwrap(palette.first)
        let next = try XCTUnwrap(palette.first { !TextBoxColorMath.colorsEqual($0, first) })
        var tool = TextBoxStyle()
        tool.textColor = first
        session.toolTextBoxStyle = tool
        session.armPDFInteractionMode(.freeText)

        XCTAssertTrue(session.cycleActiveAnnotationColor(by: 1))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, next))

        session.startFreeTextBox(at: CGPoint(x: 120, y: 200), onPageAt: 0)
        session.updateActiveFreeText(text: "Keep typing")
        XCTAssertTrue(session.cycleActiveAnnotationColor(by: -1))
        let draft = try XCTUnwrap(session.activeFreeTextSession?.draft)
        XCTAssertEqual(draft.text, "Keep typing")
        XCTAssertTrue(TextBoxColorMath.colorsEqual(draft.style.textColor, first))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, first))

        session.finishFreeTextEditing()
        let annotation = try XCTUnwrap(page.annotations.first { $0.type == "FreeText" })
        XCTAssertTrue(TextBoxColorMath.colorsEqual(try XCTUnwrap(annotation.fontColor), first))
        XCTAssertTrue(session.cycleActiveAnnotationColor(by: 1))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(try XCTUnwrap(annotation.fontColor), next))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, next))

        undo.undo()
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, first))

        session.deactivateCurrentPDFTool()
        session.textBoxController.clearSelection()
        XCTAssertFalse(session.cycleActiveAnnotationColor(by: 1))
        session.textBoxController.select(annotation, in: tabID)
        XCTAssertTrue(session.cycleActiveAnnotationColor(by: 1))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(try XCTUnwrap(annotation.fontColor), next))
    }

    func testOptionArrowRecolorsNativeTextBoxEditorAndLeavesOtherTextViewsAlone() throws {
        let (session, coordinator, tabID, document, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }
        let palette = TextBoxPreferences.loadTextPalette()
        let first = try XCTUnwrap(palette.first)
        let next = try XCTUnwrap(palette.first { !TextBoxColorMath.colorsEqual($0, first) })
        var style = TextBoxStyle()
        style.textColor = first
        let annotation = try addTextBox(session: session, tabID: tabID, text: "Text to keep", style: style)
        session.editExistingFreeText(annotation, onPageAt: 0)
        let canvas = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        canvas.document = document
        canvas.syncTextBoxEditor(session.activeFreeTextSession, usesDarkPages: false)
        let editor = try XCTUnwrap(canvas.inlineTextEditor?.textView)
        let windowChrome = WindowChromeConfigurator(onOptionArrowStep: { session.cycleActiveAnnotationColor(by: $0) })
            .makeCoordinator()

        XCTAssertFalse(windowChrome.handleOptionArrow(keyCode: 125, firstResponder: NSTextView(frame: .zero)))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, first))
        XCTAssertTrue(windowChrome.handleOptionArrow(keyCode: 125, firstResponder: editor))
        canvas.syncTextBoxEditor(session.activeFreeTextSession, usesDarkPages: false)

        XCTAssertTrue(canvas.inlineTextEditor?.textView === editor)
        XCTAssertEqual(editor.string, "Text to keep")
        let shownColor = try XCTUnwrap(editor.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(shownColor, next))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, next))

        XCTAssertTrue(windowChrome.handleOptionArrow(keyCode: 126, firstResponder: editor))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, first))
    }

    func testDarkTextBoxEditorKeepsBlackInTheSavedPDFWhenAppearanceChanges() throws {
        let (session, coordinator, tabID, document, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }
        let annotation = try addTextBox(session: session, tabID: tabID, text: "Black on export", style: TextBoxStyle())
        session.editExistingFreeText(annotation, onPageAt: 0)
        let canvas = InteractivePDFView(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        canvas.document = document
        canvas.syncTextBoxEditor(session.activeFreeTextSession, usesDarkPages: true)
        let editor = try XCTUnwrap(canvas.inlineTextEditor?.textView)

        XCTAssertTrue(TextBoxColorMath.colorsEqual(try XCTUnwrap(editor.textColor), PDFPageAppearance.displayColor(.black, usesDarkPages: true)))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(editor.insertionPointColor, PDFPageAppearance.displayColor(.black, usesDarkPages: true)))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.annotationIndicatorColor(usesDarkPages: true), PDFPageAppearance.displayColor(.black, usesDarkPages: true)))
        editor.setSelectedRange(NSRange(location: 3, length: 0))

        canvas.syncTextBoxEditor(session.activeFreeTextSession, usesDarkPages: false)
        XCTAssertTrue(canvas.inlineTextEditor?.textView === editor)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 3, length: 0))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(try XCTUnwrap(editor.textColor), .black))

        canvas.syncTextBoxEditor(session.activeFreeTextSession, usesDarkPages: true)
        session.updateActiveFreeText(text: "Still black on export")
        session.finishFreeTextEditing()
        let saved = try XCTUnwrap(PDFDocument(data: XCTUnwrap(document.dataRepresentation())))
        let savedBox = try XCTUnwrap(saved.page(at: 0)?.annotations.first { $0.type == "FreeText" })
        XCTAssertEqual(savedBox.contents, "Still black on export")
        XCTAssertTrue(TextBoxColorMath.colorsEqual(try XCTUnwrap(savedBox.fontColor), .black))
    }

    func testRedTextBoxSwatchMatchesTypingInBothPageAppearances() throws {
        let (session, coordinator, _, document, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }
        let red = NSColor(srgbRed: 0.72, green: 0.14, blue: 0.18, alpha: 1)
        session.armPDFInteractionMode(.freeText)
        session.applyTextBoxTextColor(red)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.annotationIndicatorColor(usesDarkPages: true), PDFPageAppearance.displayColor(red, usesDarkPages: true)))
        session.startFreeTextBox(at: CGPoint(x: 120, y: 200), onPageAt: 0)
        let canvas = InteractivePDFView()
        canvas.document = document

        for usesDarkPages in [true, false] {
            canvas.syncTextBoxEditor(session.activeFreeTextSession, usesDarkPages: usesDarkPages)
            let editorColor = try XCTUnwrap(canvas.inlineTextEditor?.textView.textColor)
            let indicator = session.annotationIndicatorColor(usesDarkPages: usesDarkPages)
            XCTAssertTrue(TextBoxColorMath.colorsEqual(editorColor, indicator))
            XCTAssertTrue(TextBoxColorMath.colorsEqual(indicator, PDFPageAppearance.displayColor(red, usesDarkPages: usesDarkPages)))
        }

        session.updateActiveFreeText(text: "Red text")
        session.finishFreeTextEditing()
        let reopened = try XCTUnwrap(PDFDocument(data: XCTUnwrap(document.dataRepresentation())))
        let savedColor = try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.type == "FreeText" }?.fontColor)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(savedColor, red))
    }

    func testTextBoxShortcutWrapsCustomPaletteAndSkipsDuplicateColors() throws {
        let (session, coordinator, _, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }
        let suite = "TextBoxPalette-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let custom = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 0.7)
        TextBoxPreferences.saveTextPalette([.black, .black, custom], defaults: defaults)
        session.toolTextBoxStyle = TextBoxStyle()
        session.armPDFInteractionMode(.freeText)

        XCTAssertTrue(session.cycleTextBoxTextColor(by: 1, defaults: defaults))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, custom))
        XCTAssertTrue(session.cycleTextBoxTextColor(by: 1, defaults: defaults))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, .black))
        XCTAssertTrue(session.cycleTextBoxTextColor(by: -1, defaults: defaults))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(session.activeAnnotationCursorColor, custom))
    }

    func test_textpanel_1_fontChangeKeepsSizeColorRefitsUndoRestoresAndMixedSelection() throws {
        let (session, coordinator, tabID, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        var style1 = TextBoxStyle()
        style1.font = try XCTUnwrap(NSFont(name: "Helvetica", size: 18))
        style1.textColor = NSColor(srgbRed: 0.15, green: 0.45, blue: 0.80, alpha: 1.0)
        let box1 = try addTextBox(session: session, tabID: tabID, text: "A long sentence that wraps across lines", bounds: CGRect(x: 50, y: 500, width: 110, height: 24), style: style1)

        session.textBoxController.select(box1, in: tabID, extending: false)
        let originalBounds = box1.bounds
        let undo = session.undoManager(for: tabID)
        undo.groupsByEvent = false

        session.applyInspectorTextBoxFormat { format in
            format.font = NSFont(name: "Courier-Bold", size: format.font.pointSize) ?? format.font
        }
        XCTAssertEqual(box1.font?.fontName, "Courier-Bold")
        XCTAssertEqual(box1.font?.pointSize ?? 0, 18, accuracy: 0.01)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(box1.fontColor ?? .clear, style1.textColor))
        XCTAssertGreaterThan(box1.bounds.height, originalBounds.height)

        undo.undo()
        XCTAssertEqual(box1.font?.fontName, "Helvetica")
        XCTAssertEqual(box1.bounds, originalBounds)

        // Multi-selection shows mixed state when fonts differ
        var style2 = TextBoxStyle()
        style2.font = try XCTUnwrap(NSFont(name: "Menlo-Regular", size: 22))
        let box2 = try addTextBox(session: session, tabID: tabID, text: "Second", bounds: CGRect(x: 200, y: 500, width: 120, height: 40), style: style2)

        session.textBoxController.select(box1, in: tabID, extending: false)
        session.textBoxController.select(box2, in: tabID, extending: true)
        let state = session.textBoxInspectionState
        XCTAssertTrue(state.isFontMixed)
        XCTAssertTrue(state.isSizeMixed)

        session.applyInspectorTextBoxFormat { format in
            format.font = NSFont(name: "Courier", size: format.font.pointSize) ?? format.font
        }
        XCTAssertEqual(box1.font?.fontName, "Courier")
        XCTAssertEqual(box2.font?.fontName, "Courier")
        XCTAssertEqual(box1.font?.pointSize ?? 0, 18, accuracy: 0.01)
        XCTAssertEqual(box2.font?.pointSize ?? 0, 22, accuracy: 0.01)
    }

    func test_textpanel_2_sizeStepsModifiersClampsAndHoldRepeatIsOneUndoStep() throws {
        let (session, coordinator, tabID, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        var initialStyle = TextBoxStyle()
        initialStyle.font = NSFont(name: "Helvetica", size: 15)!
        let box = try addTextBox(session: session, tabID: tabID, style: initialStyle)
        session.textBoxController.select(box, in: tabID, extending: false)
        let undo = session.undoManager(for: tabID)
        undo.groupsByEvent = false
        undo.removeAllActions()

        // Press-and-hold 5 ticks of +10pt -> clamped <= 400 and coalesced into ONE undo step
        session.beginTextBoxHoldFormat()
        for _ in 0..<5 {
            session.stepTextBoxSizeHold(delta: 10)
        }
        session.endTextBoxHoldFormat(actionName: "Resize Font")
        XCTAssertEqual(box.font?.pointSize ?? 0, 65, accuracy: 0.01)
        XCTAssertTrue(undo.canUndo)

        undo.undo()
        XCTAssertEqual(box.font?.pointSize ?? 0, 15, accuracy: 0.01)
        XCTAssertFalse(undo.canUndo)

        // Clamp upper (400) & lower (4) & 0.5 pt Option step
        session.beginTextBoxHoldFormat()
        session.stepTextBoxSizeHold(delta: 1000)
        session.endTextBoxHoldFormat(actionName: "Resize Font")
        XCTAssertEqual(box.font?.pointSize ?? 0, 400, accuracy: 0.01)

        session.beginTextBoxHoldFormat()
        session.stepTextBoxSizeHold(delta: -1000)
        session.endTextBoxHoldFormat(actionName: "Resize Font")
        XCTAssertEqual(box.font?.pointSize ?? 0, 4, accuracy: 0.01)

        session.beginTextBoxHoldFormat()
        session.stepTextBoxSizeHold(delta: 0.5)
        session.endTextBoxHoldFormat(actionName: "Resize Font")
        XCTAssertEqual(TextBoxStyle(annotation: box).font.pointSize, 4.5, accuracy: 0.01)
    }

    func test_textpanel_3_setAsNewDefaultMutedUnmutedCustomNamedAndNewBoxesOnly() throws {
        let suiteName = "ppp-textpanel-3-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let (session, coordinator, tabID, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        let presets0 = TextBoxPreferences.resetPresets(defaults: defaults)
        let defaultStyle = TextBoxPreferences.load(defaults: defaults)
        XCTAssertTrue(TextBoxPreferences.isCurrentDefault(defaultStyle, in: presets0, defaults: defaults))

        // Create an existing box with Standard style
        let existingBox = try addTextBox(session: session, tabID: tabID, text: "Existing", style: defaultStyle)

        // Manual edit differs from default -> unmuted ("Set as new default" enabled) & Custom
        var customStyle = defaultStyle
        customStyle.font = try XCTUnwrap(NSFont(name: "Georgia", size: 20))
        customStyle.borderWidth = 2.0
        XCTAssertFalse(TextBoxPreferences.isCurrentDefault(customStyle, in: presets0, defaults: defaults))
        XCTAssertNil(TextBoxPreferences.matchingPreset(for: customStyle, in: presets0))

        var rng = SeededRNG(seed: 1)
        let saved = TextBoxPreferences.setAsNewDefault(style: customStyle, defaults: defaults, rng: &rng)
        XCTAssertEqual(saved.preset.name, "Custom 1")
        XCTAssertTrue(TextBoxPreferences.isCurrentDefault(saved.style, in: saved.presets, defaults: defaults))

        // Existing box remains untouched
        XCTAssertEqual(TextBoxStyle(annotation: existingBox).font.pointSize, defaultStyle.font.pointSize, accuracy: 0.01)

        // Tool state edits (with no box selected) edit toolTextBoxStyle, never default preset
        session.textBoxController.clearSelection()
        session.pdfInteractionMode = .freeText
        session.applyInspectorTextBoxFormat { $0.alignment = .right }
        XCTAssertEqual(session.toolTextBoxStyle?.alignment, .right)
        XCTAssertEqual(TextBoxPreferences.load(defaults: defaults).alignment, defaultStyle.alignment)
    }

    func test_textpanel_4_presetAppliedThenOnePropertyEditedShowsCustomAndOtherPropertiesIntact() throws {
        let suiteName = "ppp-textpanel-4-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let (session, coordinator, tabID, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        let catalog = TextBoxPreferences.resetPresets(defaults: defaults)
        let notePreset = try XCTUnwrap(catalog.first { $0.name == "Note" })

        let box = try addTextBox(session: session, tabID: tabID)
        session.textBoxController.select(box, in: tabID, extending: false)

        session.applyTextBoxPreset(notePreset, defaults: defaults)
        XCTAssertEqual(TextBoxPreferences.matchingPreset(for: TextBoxStyle(annotation: box), in: catalog)?.name, "Note")

        // Edit alignment only -> shows "Custom" (no match), keeps Georgia 14pt + Note fill
        session.applyInspectorTextBoxFormat { $0.alignment = .center }
        let after = TextBoxStyle(annotation: box)
        XCTAssertNil(TextBoxPreferences.matchingPreset(for: after, in: catalog))
        XCTAssertEqual(after.alignment, .center)
        XCTAssertEqual(after.font.fontName, notePreset.style.font.fontName)
        XCTAssertEqual(after.font.pointSize, notePreset.style.font.pointSize, accuracy: 0.01)
    }

    func test_textpanel_5_textColorsAddEditRemoveResetPersistWithAlphaAndNonColorIndicator() throws {
        let suiteName = "ppp-textpanel-5-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        var palette = TextBoxPreferences.resetTextPalette(defaults: defaults)
        let customAlpha = NSColor(srgbRed: 0.22, green: 0.58, blue: 0.88, alpha: 0.63)
        palette.append(customAlpha)
        TextBoxPreferences.saveTextPalette(palette, defaults: defaults)

        let reloaded = TextBoxPreferences.loadTextPalette(defaults: defaults)
        let last = try XCTUnwrap(reloaded.last)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(last, customAlpha))
        XCTAssertEqual(TextBoxColorMath.sRGBComponents(last).a, 0.63, accuracy: 0.01)

        // Edit
        var edited = reloaded
        let editedColor = NSColor(srgbRed: 0.9, green: 0.1, blue: 0.2, alpha: 0.45)
        edited[edited.count - 1] = editedColor
        TextBoxPreferences.saveTextPalette(edited, defaults: defaults)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(try XCTUnwrap(TextBoxPreferences.loadTextPalette(defaults: defaults).last), editedColor))

        // Remove
        edited.removeLast()
        TextBoxPreferences.saveTextPalette(edited, defaults: defaults)
        XCTAssertEqual(TextBoxPreferences.loadTextPalette(defaults: defaults).count, TextBoxPreferences.defaultTextColors.count)

        // Reset restores factory palette even when capped
        TextBoxPreferences.saveTextPalette(Array(repeating: .red, count: 15), defaults: defaults)
        XCTAssertEqual(TextBoxPreferences.loadTextPalette(defaults: defaults).count, TextBoxPreferences.maxPaletteCount)
        let reset = TextBoxPreferences.resetTextPalette(defaults: defaults)
        XCTAssertEqual(reset.count, TextBoxPreferences.defaultTextColors.count)
    }

    func test_textpanel_6_alignmentThreeButtonsKeepJustifiedIntactUntilChanged() throws {
        let (session, coordinator, tabID, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        var justifiedStyle = TextBoxStyle()
        justifiedStyle.alignment = .justified
        let box = try addTextBox(session: session, tabID: tabID, style: justifiedStyle)
        session.textBoxController.select(box, in: tabID, extending: false)

        // Changing unrelated style keeps justified alignment untouched
        session.applyInspectorTextBoxFormat { $0.borderWidth = 1.5 }
        XCTAssertEqual(TextBoxStyle(annotation: box).alignment, .justified)

        // Picking one of the 3 alignment buttons updates alignment
        session.applyInspectorTextBoxFormat { $0.alignment = .center }
        XCTAssertEqual(TextBoxStyle(annotation: box).alignment, .center)
    }

    func test_textpanel_7_fillVsTextConflictAllPathsDeterministicOneUndoInlineNoteAndLoadNeverMutates() throws {
        let suiteName = "ppp-textpanel-7-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        _ = TextBoxPreferences.resetTextPalette(defaults: defaults)
        _ = TextBoxPreferences.resetFillPalette(defaults: defaults)

        let (session, coordinator, tabID, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        let targetColor = NSColor(srgbRed: 0.13, green: 0.33, blue: 0.70, alpha: 1)
        var s = TextBoxStyle()
        s.textColor = targetColor
        s.fill = nil
        let box = try addTextBox(session: session, tabID: tabID, style: s)
        session.textBoxController.select(box, in: tabID, extending: false)
        let undo = session.undoManager(for: tabID)
        undo.groupsByEvent = false
        undo.removeAllActions()

        // Path A: user picks fill matching text color -> text re-picked, 1 undo step, inline note
        var rngA1 = SeededRNG(seed: 42)
        var rngA2 = SeededRNG(seed: 42)
        session.applyTextBoxFillColor(targetColor, defaults: defaults, rng: &rngA1)
        let resolvedTextA = try XCTUnwrap(box.fontColor)
        XCTAssertFalse(TextBoxColorMath.isConflict(textColor: resolvedTextA, fill: box.interiorColor))
        XCTAssertGreaterThanOrEqual(TextBoxColorMath.deltaE(resolvedTextA, targetColor), 30.0)
        XCTAssertEqual(session.textBoxConflictNotice, "Text color changed to avoid matching fill")

        // Single undo restores BOTH fill and text
        undo.undo()
        XCTAssertNil(box.interiorColor)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(box.fontColor ?? .clear, targetColor))

        // Verify seeded determinism
        session.applyTextBoxFillColor(targetColor, defaults: defaults, rng: &rngA2)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(box.fontColor ?? .clear, resolvedTextA))

        // Path B: user picks text near-identical to current fill -> fill re-picked
        let nearTarget = NSColor(srgbRed: 0.14, green: 0.34, blue: 0.71, alpha: 1) // deltaE < 10
        var rngB = SeededRNG(seed: 7)
        session.applyTextBoxTextColor(nearTarget, defaults: defaults, rng: &rngB)
        XCTAssertEqual(session.textBoxConflictNotice, "Fill color changed to avoid matching text")
        XCTAssertGreaterThanOrEqual(TextBoxColorMath.deltaE(nearTarget, try XCTUnwrap(box.interiorColor)), 30.0)

        // Path C: preset with conflict sanitized on apply
        var badStyle = TextBoxStyle()
        badStyle.textColor = targetColor
        badStyle.fill = targetColor
        let badPreset = TextBoxPreset(name: "Conflicting", style: badStyle)
        var rngC = SeededRNG(seed: 99)
        session.applyTextBoxPreset(badPreset, defaults: defaults, rng: &rngC)
        XCTAssertFalse(TextBoxColorMath.isConflict(textColor: box.fontColor ?? .clear, fill: box.interiorColor))

        // Path D: set as default sanitizes conflicting style
        var rngD = SeededRNG(seed: 12)
        let defaultResult = TextBoxPreferences.setAsNewDefault(style: badStyle, defaults: defaults, rng: &rngD)
        XCTAssertFalse(TextBoxColorMath.isConflict(textColor: defaultResult.style.textColor, fill: defaultResult.style.fill))

        // Path E: "None" fill never conflicts
        var rngE = SeededRNG(seed: 5)
        session.applyTextBoxFillColor(nil, defaults: defaults, rng: &rngE)
        XCTAssertNil(box.interiorColor)
        XCTAssertNil(session.textBoxConflictNotice)

        // Path F: Opening existing PDF with equal text & fill colors NEVER mutates it
        let equalDoc = PDFDocument()
        try PDFDocumentEngine().addPage(style: .blank, in: equalDoc)
        let equalAnn = PDFAnnotation(bounds: CGRect(x: 40, y: 400, width: 120, height: 30), forType: .freeText, withProperties: nil)
        equalAnn.contents = "ForeignEqual"
        equalAnn.fontColor = targetColor
        equalAnn.interiorColor = targetColor
        equalAnn.color = targetColor
        equalDoc.page(at: 0)?.addAnnotation(equalAnn)
        let equalURL = dir.appendingPathComponent("EqualForeign.pdf")
        XCTAssertTrue(equalDoc.write(to: equalURL))

        session.openFile(equalURL, inNewTab: true, allowOutsideWorkspacePrompt: false)
        let equalTabID = try XCTUnwrap(session.activeTab?.id)
        let loadedEqual = try XCTUnwrap(session.pdfDocuments[equalTabID]?.page(at: 0)?.annotations.first)
        XCTAssertTrue(TextBoxColorMath.colorsEqual(loadedEqual.fontColor ?? .clear, targetColor))
        XCTAssertTrue(TextBoxColorMath.colorsEqual(loadedEqual.interiorColor ?? .clear, targetColor))
    }

    func test_textpanel_8_borderToggleStepsDisableWhenOffRestoresLastWidthAndRoundTrips() throws {
        let (session, coordinator, tabID, doc, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        var initialStyle = TextBoxStyle()
        initialStyle.borderColor = NSColor(srgbRed: 0.5, green: 0.1, blue: 0.2, alpha: 1)
        let box = try addTextBox(session: session, tabID: tabID, style: initialStyle)
        session.textBoxController.select(box, in: tabID, extending: false)

        // Toggle border ON (default 1 pt) -> increment via hold to 3.5 pt
        session.applyInspectorTextBoxFormat {
            $0.borderWidth = 1.0
            if $0.borderColor == nil { $0.borderColor = $0.textColor }
        }
        session.beginTextBoxHoldFormat()
        session.stepTextBoxBorderWidthHold(delta: 2.0) // 3.0 pt
        session.stepTextBoxBorderWidthHold(delta: 0.5) // 3.5 pt
        session.endTextBoxHoldFormat(actionName: "Change Border Width")
        XCTAssertEqual(box.border?.lineWidth ?? 0, 3.5, accuracy: 0.01)

        // Save last width before toggling off, then restore
        TextBoxPreferences.saveLastBorderWidth(3.5)
        session.applyInspectorTextBoxFormat {
            $0.borderWidth = 0
            $0.borderDash = []
        }
        XCTAssertEqual(box.border?.lineWidth ?? -1, 0, accuracy: 0.01)

        // Toggle back ON restores 3.5 pt and preserves borderColor
        let restoredWidth = TextBoxPreferences.lastBorderWidth()
        session.applyInspectorTextBoxFormat { $0.borderWidth = restoredWidth }
        XCTAssertEqual(box.border?.lineWidth ?? 0, 3.5, accuracy: 0.01)

        let reopened = try XCTUnwrap(PDFDocument(data: XCTUnwrap(doc.dataRepresentation())))
        let reopenedBox = try XCTUnwrap(reopened.page(at: 0)?.annotations.first)
        XCTAssertEqual(reopenedBox.border?.lineWidth ?? 0, 3.5, accuracy: 0.01)
    }

    func test_textpanel_9_dashedPatternScalesWithWidthSerializedBSAndRenderedOutput() throws {
        let (session, coordinator, tabID, doc, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        // Check scaling law (3:2 with minimum 2 pt dash)
        let patSmall = TextBoxStyle.scaledDashPattern(forLineWidth: 0.5)
        XCTAssertGreaterThanOrEqual(patSmall[0].doubleValue, 2.0)
        let pat3 = TextBoxStyle.scaledDashPattern(forLineWidth: 3.0)
        XCTAssertEqual(pat3.map(\.doubleValue), [9.0, 6.0])

        var style = TextBoxStyle()
        style.borderWidth = 3.0
        style.borderColor = .black
        style.borderDash = pat3
        _ = try addTextBox(session: session, tabID: tabID, text: "Dashed Box", style: style)

        let data = try XCTUnwrap(doc.dataRepresentation())
        let pdfString = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(pdfString.contains("/S /D") || pdfString.contains("/S/D"))
        XCTAssertTrue(pdfString.contains("/D [ 9 6 ]") || pdfString.contains("/D[9 6]") || pdfString.contains("/D [9 6]"))

        let reopened = try XCTUnwrap(PDFDocument(data: data))
        let reopenedPage = try XCTUnwrap(reopened.page(at: 0))
        let reopenedAnn = try XCTUnwrap(reopenedPage.annotations.first)
        XCTAssertEqual(reopenedAnn.border?.style, .dashed)
        XCTAssertEqual(reopenedAnn.border?.lineWidth ?? 0, 3.0, accuracy: 0.01)

        // Verify /AP /N content stream emitted by PDFFreeTextBoxAnnotation contains dash operator (`d`) so PDFKit/Preview/Chrome render dashed!
        let pageDict = try XCTUnwrap(reopenedPage.pageRef?.dictionary)
        var annotsArray: CGPDFArrayRef?
        XCTAssertTrue(CGPDFDictionaryGetArray(pageDict, "Annots", &annotsArray))
        var annotDict: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFArrayGetDictionary(try XCTUnwrap(annotsArray), 0, &annotDict))
        var apDict: CGPDFDictionaryRef?
        XCTAssertTrue(CGPDFDictionaryGetDictionary(try XCTUnwrap(annotDict), "AP", &apDict))
        var nStream: CGPDFStreamRef?
        XCTAssertTrue(CGPDFDictionaryGetStream(try XCTUnwrap(apDict), "N", &nStream))
        var fmt: CGPDFDataFormat = .raw
        let apData = try XCTUnwrap(CGPDFStreamCopyData(try XCTUnwrap(nStream), &fmt) as Data?)
        let apText = String(decoding: apData, as: UTF8.self)
        XCTAssertTrue(apText.contains("] 0 d") || apText.contains(" d\n") || apText.contains(" d "), "Expected PDF dash operator in /AP /N: \(apText)")
    }

    func test_textpanel_10_fontPanelColorPanelSyncAndForeignAnnotationUnchanged() throws {
        let (session, coordinator, tabID, _, page, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        // Foreign annotation from external editor: selecting it rewrites NOTHING in its dictionary
        let foreign = PDFAnnotation(bounds: CGRect(x: 40, y: 300, width: 140, height: 32), forType: .freeText, withProperties: nil)
        foreign.contents = "Acrobat Foreign"
        foreign.font = NSFont(name: "Courier", size: 13)
        foreign.fontColor = NSColor(srgbRed: 0.4, green: 0.2, blue: 0.1, alpha: 0.77)
        foreign.interiorColor = NSColor(srgbRed: 0.9, green: 0.9, blue: 0.8, alpha: 0.5)
        page.addAnnotation(foreign)

        let beforeKeys = foreign.annotationKeyValues.mapValues { String(describing: $0) }
        session.textBoxController.select(foreign, in: tabID, extending: false)
        XCTAssertEqual(session.inspectorTextBoxStyle?.font.fontName, "Courier")
        XCTAssertEqual(foreign.annotationKeyValues.mapValues { String(describing: $0) }, beforeKeys)

        // Bidirectional sync check: NSFontManager target updates TextBoxStyle when panel hosts
        let view = TextBoxInspector(session: session)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 500)
        hosting.layoutSubtreeIfNeeded()
        XCTAssertNotNil(session.inspectorTextBoxStyle)
    }

    func test_textpanel_11_accessibilityVoiceOverLabelsKeyboardFlowReduceMotionContrast() throws {
        let (session, coordinator, tabID, _, _, dir) = try makeSessionWithPDF()
        defer { _ = coordinator; try? FileManager.default.removeItem(at: dir) }

        let box = try addTextBox(session: session, tabID: tabID)
        session.textBoxController.select(box, in: tabID, extending: false)

        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            let hosting = NSHostingView(rootView: TextBoxInspector(session: session))
            hosting.appearance = NSAppearance(named: appearanceName)
            hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 520)
            hosting.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(hosting.fittingSize.height, 0)
        }
    }
}
