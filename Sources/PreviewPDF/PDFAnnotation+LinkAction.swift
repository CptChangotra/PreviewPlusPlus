import PDFKit

extension PDFAnnotation {
    /// What a click on this annotation does. Use this instead of `action`, which breaks some links.
    ///
    /// A link can name its target without an action. Asking PDFKit for the `action` of such a link writes a
    /// damaged one into the document, and the link leads nowhere once the file is saved and opened again.
    public var linkAction: PDFAction? {
        value(forAnnotationKey: .action) as? PDFAction ?? destination.map(PDFActionGoTo.init(destination:))
    }
}
