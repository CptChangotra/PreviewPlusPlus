import AppKit
import PDFKit

/// The editable text and its temporary background live in the page overlay.
@MainActor
final class TextBoxEditorView: NSView {
    let textView = NSTextView(frame: .zero)
    let id: UUID
    let originalBounds: CGRect?
    weak var page: PDFPage?
    var displayBox: PDFDisplayBox = .cropBox
    private var style: TextBoxStyle
    private var usesDarkPages: Bool

    init(session: TextBoxController.EditingSession, delegate: NSTextViewDelegate?, usesDarkPages: Bool) {
        id = session.id
        page = session.page
        originalBounds = session.annotation?.bounds
        style = session.draft.style
        self.usesDarkPages = usesDarkPages
        super.init(frame: .zero)

        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.autoresizingMask = [.width, .height]
        textView.textContainerInset = TextBoxDraft.textInset
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineBreakMode = .byWordWrapping
        textView.setAccessibilityLabel("PDF text box")
        textView.string = session.annotation == nil ? "Text" : session.draft.text
        applyStyle(session.draft.style, usesDarkPages: usesDarkPages)
        textView.delegate = delegate
        addSubview(textView)
    }

    required init?(coder: NSCoder) { nil }

    func applyStyle(_ style: TextBoxStyle, usesDarkPages: Bool) {
        self.style = style
        self.usesDarkPages = usesDarkPages
        let textColor = PDFPageAppearance.displayColor(style.textColor, usesDarkPages: usesDarkPages)
        if textView.font != style.font { textView.font = style.font }
        if textView.textColor != textColor { textView.textColor = textColor }
        if textView.alignment != style.alignment { textView.alignment = style.alignment }
        textView.insertionPointColor = textColor
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if let page, let originalBounds, let pageRef = page.pageRef,
           let context = NSGraphicsContext.current?.cgContext {
            // Draw the underlying PDF content over the original text so the
            // annotation can keep its display flags throughout the edit.
            let pageBounds = page.bounds(for: displayBox)
            let pdfBox: CGPDFBox = displayBox == .mediaBox ? .mediaBox : .cropBox
            let backingBounds = CGRect(origin: .zero, size: bounds.size)
            let transform = pageRef.getDrawingTransform(pdfBox, rect: CGRect(origin: .zero, size: pageBounds.size),
                                                        rotate: 0, preserveAspectRatio: true)
            let origin = originalBounds.applying(transform).origin
            let pageToEditor = transform.concatenating(CGAffineTransform(translationX: -origin.x, y: -origin.y))
            context.saveGState()
            context.clip(to: backingBounds)
            func drawPage(in target: CGContext) {
                target.saveGState()
                target.concatenate(pageToEditor)
                target.drawPDFPage(pageRef)
                target.restoreGState()
            }
            if usesDarkPages {
                PDFPageRendering.drawDark(
                    backingBounds, preserving: PDFImageRegions.embeddedImages(on: page), transform: pageToEditor,
                    to: context, content: drawPage
                )
            } else {
                context.setFillColor(NSColor.white.cgColor)
                context.fill(backingBounds)
                drawPage(in: context)
            }
            context.restoreGState()
        }
        if let fill = style.fill {
            PDFPageAppearance.displayColor(fill, usesDarkPages: usesDarkPages).setFill()
            bounds.fill(using: .sourceOver)
        }
        NSColor.controlAccentColor.setStroke()
        let outline = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        outline.lineWidth = 1
        outline.stroke()
    }
}
