import AppKit
import PDFKit

/// The font and color a text box shows on the page.
///
/// A box from another app has its look drawn into the file, and its `/DA` entry can say something else: Apple's
/// Preview shows 8 pt orange text and stores 15 pt black. PDFKit displays the drawn look but reports `/DA`, and has
/// no way to ask for the drawing, so this reads it with Quartz's content scanner.
struct TextBoxVisibleStyle {
    var fontName: String?
    var fontSize: CGFloat
    var color: NSColor?

    private final class Entry {
        let style: TextBoxVisibleStyle?
        init(_ style: TextBoxVisibleStyle?) { self.style = style }
    }

    nonisolated(unsafe) private static var key: UInt8 = 0

    /// The drawn look, until the box is restyled. Moving a box keeps it.
    static func of(_ annotation: PDFAnnotation) -> TextBoxVisibleStyle? {
        if annotation is PDFFreeTextBoxAnnotation { return nil }
        if let entry = objc_getAssociatedObject(annotation, &key) as? Entry { return entry.style }
        guard let page = annotation.page else { return nil }
        let style = read(annotation, on: page)
        remember(style, for: annotation)
        return style
    }

    /// Call when the box has been given its own attributes, which PDFKit draws from then on.
    static func forget(_ annotation: PDFAnnotation) { remember(nil, for: annotation) }

    private static func remember(_ style: TextBoxVisibleStyle?, for annotation: PDFAnnotation) {
        objc_setAssociatedObject(annotation, &key, Entry(style), .OBJC_ASSOCIATION_RETAIN)
    }

    private static func read(_ annotation: PDFAnnotation, on page: PDFPage) -> TextBoxVisibleStyle? {
        var list: CGPDFArrayRef?
        guard let source = page.pageRef, let dictionary = source.dictionary, CGPDFDictionaryGetArray(dictionary, "Annots", &list), let list else { return nil }
        let bounds = annotation.bounds
        var streams: [(stream: CGPDFStreamRef, text: String?)] = []
        for index in 0..<CGPDFArrayGetCount(list) {
            var item: CGPDFDictionaryRef?, subtype: UnsafePointer<CChar>?
            var looks: CGPDFDictionaryRef?, stream: CGPDFStreamRef?
            guard CGPDFArrayGetDictionary(list, index, &item), let item,
                  CGPDFDictionaryGetName(item, "Subtype", &subtype), let subtype, String(cString: subtype) == "FreeText",
                  let rect = numbers(in: item, "Rect", count: 4),
                  abs(min(rect[0], rect[2]) - bounds.minX) < 0.01, abs(min(rect[1], rect[3]) - bounds.minY) < 0.01,
                  abs(max(rect[0], rect[2]) - bounds.maxX) < 0.01, abs(max(rect[1], rect[3]) - bounds.maxY) < 0.01,
                  CGPDFDictionaryGetDictionary(item, "AP", &looks), let looks,
                  CGPDFDictionaryGetStream(looks, "N", &stream), let stream else { continue }
            var text: CGPDFStringRef?
            CGPDFDictionaryGetString(item, "Contents", &text)
            streams.append((stream, text.flatMap { CGPDFStringCopyTextString($0) as String? }))
        }
        guard let match = streams.first(where: { $0.text == annotation.contents }) ?? streams.first else { return nil }
        return Scanner.firstText(in: match.stream, on: source)
    }

    private static func numbers(in dictionary: CGPDFDictionaryRef, _ key: String, count: Int) -> [CGFloat]? {
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, key, &array), let array, CGPDFArrayGetCount(array) == count else { return nil }
        return (0..<count).map { index in
            var value: CGPDFReal = 0
            CGPDFArrayGetNumber(array, index, &value)
            return value
        }
    }

    /// Follows the drawing up to its first text. A text box has one style, so the rest looks the same.
    private final class Scanner {
        private struct State {
            var transform = CGAffineTransform.identity
            var space: CGColorSpace?
            var color: CGColor? = CGColor(gray: 0, alpha: 1)
            var fontName: String?
            var fontSize: CGFloat = 0
        }

        private var state = State()
        private var saved: [State] = []
        private var textTransform = CGAffineTransform.identity
        private var result: TextBoxVisibleStyle?

        static func firstText(in stream: CGPDFStreamRef, on page: CGPDFPage) -> TextBoxVisibleStyle? {
            guard let dictionary = CGPDFStreamGetDictionary(stream) else { return nil }
            var resources: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
                  let table = CGPDFOperatorTableCreate() else { return nil }
            addOperators(to: table)
            let parent = CGPDFContentStreamCreateWithPage(page)
            let content = CGPDFContentStreamCreateWithStream(stream, resources, parent)
            let reader = Scanner()
            let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(reader).toOpaque())
            CGPDFScannerScan(scanner)
            CGPDFScannerRelease(scanner)
            CGPDFContentStreamRelease(content)
            CGPDFContentStreamRelease(parent)
            CGPDFOperatorTableRelease(table)
            return reader.result
        }

        private static func of(_ info: UnsafeMutableRawPointer?) -> Scanner? {
            info.map { Unmanaged<Scanner>.fromOpaque($0).takeUnretainedValue() }
        }

        /// The operands, which the scanner hands out last one first.
        private static func pop(_ count: Int, from scanner: CGPDFScannerRef) -> [CGFloat]? {
            var values: [CGFloat] = []
            for _ in 0..<count {
                var value: CGPDFReal = 0
                guard CGPDFScannerPopNumber(scanner, &value) else { return nil }
                values.append(value)
            }
            return values.reversed()
        }

        private static func popTransform(from scanner: CGPDFScannerRef) -> CGAffineTransform? {
            pop(6, from: scanner).map { CGAffineTransform(a: $0[0], b: $0[1], c: $0[2], d: $0[3], tx: $0[4], ty: $0[5]) }
        }

        private func setColor(_ space: CGColorSpace?, _ values: [CGFloat]?) {
            guard let space, let values else { state.color = nil; return }
            state.color = CGColor(colorSpace: space, components: values + [1])
        }

        private func recordText() {
            guard result == nil, state.fontSize != 0 else { return }
            let full = textTransform.concatenating(state.transform)
            let size = abs(state.fontSize) * sqrt(abs(full.a * full.d - full.b * full.c))
            guard size.isFinite, size > 0 else { return }
            result = TextBoxVisibleStyle(fontName: state.fontName, fontSize: size, color: state.color.flatMap(NSColor.init(cgColor:)))
        }

        private static func colorSpace(named name: String, in content: CGPDFContentStreamRef) -> CGColorSpace? {
            switch name {
            case "DeviceGray": return CGColorSpaceCreateDeviceGray()
            case "DeviceRGB": return CGColorSpaceCreateDeviceRGB()
            case "DeviceCMYK": return CGColorSpaceCreateDeviceCMYK()
            default: break
            }
            var array: CGPDFArrayRef?, kind: UnsafePointer<CChar>?, stream: CGPDFStreamRef?, format = CGPDFDataFormat.raw
            guard let object = CGPDFContentStreamGetResource(content, "ColorSpace", name),
                  CGPDFObjectGetValue(object, .array, &array), let array,
                  CGPDFArrayGetName(array, 0, &kind), let kind, String(cString: kind) == "ICCBased",
                  CGPDFArrayGetStream(array, 1, &stream), let stream,
                  let profile = CGPDFStreamCopyData(stream, &format) else { return nil }
            return CGColorSpace(iccData: profile)
        }

        private static func addOperators(to table: CGPDFOperatorTableRef) {
            CGPDFOperatorTableSetCallback(table, "q") { _, info in
                guard let reader = Scanner.of(info) else { return }
                reader.saved.append(reader.state)
            }
            CGPDFOperatorTableSetCallback(table, "Q") { _, info in
                guard let reader = Scanner.of(info), let last = reader.saved.popLast() else { return }
                reader.state = last
            }
            CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
                guard let reader = Scanner.of(info), let transform = Scanner.popTransform(from: scanner) else { return }
                reader.state.transform = transform.concatenating(reader.state.transform)
            }
            CGPDFOperatorTableSetCallback(table, "BT") { _, info in Scanner.of(info)?.textTransform = .identity }
            CGPDFOperatorTableSetCallback(table, "Tm") { scanner, info in
                guard let transform = Scanner.popTransform(from: scanner) else { return }
                Scanner.of(info)?.textTransform = transform
            }
            CGPDFOperatorTableSetCallback(table, "Tf") { scanner, info in
                guard let reader = Scanner.of(info), let size = Scanner.pop(1, from: scanner)?.first else { return }
                reader.state.fontSize = size
                var name: UnsafePointer<CChar>?, font: CGPDFDictionaryRef?, base: UnsafePointer<CChar>?
                guard CGPDFScannerPopName(scanner, &name), let name,
                      let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "Font", name),
                      CGPDFObjectGetValue(object, .dictionary, &font), let font,
                      CGPDFDictionaryGetName(font, "BaseFont", &base), let base else { return }
                // An embedded part of a font is named like "AAAABC+HelveticaNeue".
                reader.state.fontName = String(cString: base).split(separator: "+").last.map(String.init)
            }
            CGPDFOperatorTableSetCallback(table, "g") { scanner, info in
                Scanner.of(info)?.setColor(CGColorSpaceCreateDeviceGray(), Scanner.pop(1, from: scanner))
            }
            CGPDFOperatorTableSetCallback(table, "rg") { scanner, info in
                Scanner.of(info)?.setColor(CGColorSpaceCreateDeviceRGB(), Scanner.pop(3, from: scanner))
            }
            CGPDFOperatorTableSetCallback(table, "k") { scanner, info in
                Scanner.of(info)?.setColor(CGColorSpaceCreateDeviceCMYK(), Scanner.pop(4, from: scanner))
            }
            CGPDFOperatorTableSetCallback(table, "cs") { scanner, info in
                var name: UnsafePointer<CChar>?
                guard let reader = Scanner.of(info), CGPDFScannerPopName(scanner, &name), let name else { return }
                reader.state.space = Scanner.colorSpace(named: String(cString: name), in: CGPDFScannerGetContentStream(scanner))
            }
            for name in ["sc", "scn"] {
                CGPDFOperatorTableSetCallback(table, name) { scanner, info in
                    guard let reader = Scanner.of(info) else { return }
                    let space = reader.state.space
                    reader.setColor(space, space.flatMap { Scanner.pop($0.numberOfComponents, from: scanner) })
                }
            }
            for name in ["Tj", "TJ", "'", "\""] {
                CGPDFOperatorTableSetCallback(table, name) { _, info in Scanner.of(info)?.recordText() }
            }
        }
    }
}

extension TextBoxStyle {
    /// Takes over what the page shows wherever it differs from the stored attributes.
    mutating func adopt(_ visible: TextBoxVisibleStyle) {
        let name = visible.fontName ?? font.fontName
        // PDFKit draws whole sizes only, so the panel names the size an edit will show.
        let size = max(1, visible.fontSize.rounded())
        if name != font.fontName || abs(size - font.pointSize) > 0.05 {
            font = NSFont(name: name, size: size) ?? NSFont(descriptor: font.fontDescriptor, size: size) ?? font
        }
        if let color = visible.color, !TextBoxColorMath.colorsEqual(color, textColor) { textColor = color }
    }
}
