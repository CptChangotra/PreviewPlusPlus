import AppKit

/// Prints a text or JSON file as black text on white paper, as wide as the page. The editor itself has the window's
/// width, margins and dark colours.
@MainActor
public enum PlainTextPrinting {
    public static func operation(for text: String, title: String, info shared: NSPrintInfo = .shared) -> NSPrintOperation {
        let info = shared.copy() as? NSPrintInfo ?? shared
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.horizontalPagination = .fit

        let size = NSSize(width: info.paperSize.width - info.leftMargin - info.rightMargin,
                          height: info.paperSize.height - info.topMargin - info.bottomMargin)
        let view = NSTextView(frame: NSRect(origin: .zero, size: size))
        view.appearance = NSAppearance(named: .aqua)
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        view.textColor = .black
        view.string = text
        if let container = view.textContainer { view.layoutManager?.ensureLayout(for: container) }
        view.sizeToFit()

        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        return operation
    }
}
