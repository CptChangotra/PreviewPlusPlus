import Foundation
import PDFKit

/// PDFKit neither runs nor saves form actions it has no class for, such as the "Hide" switches of a calendar whose
/// holidays can be turned off. Saving would break them for every other reader too. So each action is copied to a key of
/// our own when the file opens, which PDFKit does save, and gets its proper name back in the written file.
enum PDFFormActions {
    /// Long enough never to turn up by chance, as `restoreNames` looks for it in the raw file.
    static let key = PDFAnnotationKey(rawValue: "/PreviewPlusPlusKeptAction")

    // MARK: - Opening and saving

    static func keep(in document: PDFDocument) {
        guard !document.isLocked, let file = document.documentRef, hasForm(file) else { return }
        for index in 0..<min(document.pageCount, file.numberOfPages) {
            let actions = unsupportedActions(on: file.page(at: index + 1))
            guard !actions.isEmpty, let page = document.page(at: index) else { continue }
            // PDFKit lists the same fields in the same order. If it ever doesn't, leave the page alone.
            let fields = page.annotations.filter { isUnsupported($0) }
            guard fields.count == actions.count else { continue }
            for (field, action) in zip(fields, actions) where field.value(forAnnotationKey: key) == nil {
                field.setValue(action, forAnnotationKey: key)
            }
        }
    }

    /// Renames our key to `/A` in a file PDFKit has just written. The spaces keep every byte offset as it was.
    static func restoreNames(in url: URL, of document: PDFDocument) throws {
        guard let file = document.documentRef, hasForm(file) else { return }
        let name = Data(key.rawValue.utf8)
        let replacement = Data("/A".utf8) + Data(repeating: UInt8(ascii: " "), count: name.count - 2)
        let contents = try Data(contentsOf: url, options: .mappedIfSafe)
        var offsets: [Int] = []
        var start = contents.startIndex
        while let match = contents.range(of: name, in: start..<contents.endIndex) {
            offsets.append(match.lowerBound)
            start = match.upperBound
        }
        guard !offsets.isEmpty else { return }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        for offset in offsets {
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: replacement)
        }
    }

    private static func isUnsupported(_ annotation: PDFAnnotation) -> Bool {
        guard annotation.type == "Widget", let action = annotation.action else { return false }
        return type(of: action) == PDFAction.self
    }

    private static func hasForm(_ file: CGPDFDocument) -> Bool {
        var form: CGPDFDictionaryRef?
        return file.catalog.map { CGPDFDictionaryGetDictionary($0, "AcroForm", &form) } == true
    }

    private static func unsupportedActions(on page: CGPDFPage?) -> [NSDictionary] {
        var annotations: CGPDFArrayRef?
        guard let dictionary = page?.dictionary, CGPDFDictionaryGetArray(dictionary, "Annots", &annotations),
              let annotations else { return [] }
        return (0..<CGPDFArrayGetCount(annotations)).compactMap { index in
            var field: CGPDFDictionaryRef?, action: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(annotations, index, &field), let field,
                  name("Subtype", in: field) == "Widget",
                  CGPDFDictionaryGetDictionary(field, "A", &action), let action,
                  let type = name("S", in: action),
                  !["GoTo", "GoToR", "Named", "ResetForm", "URI"].contains(type) else { return nil }
            return copy(action, depth: 0)
        }
    }

    // MARK: - Copying

    private static func name(_ key: String, in dictionary: CGPDFDictionaryRef) -> String? {
        var value: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(dictionary, key, &value) ? value.map { String(cString: $0) } : nil
    }

    private static func string(_ key: String, in dictionary: CGPDFDictionaryRef) -> String? {
        var value: CGPDFStringRef?
        return CGPDFDictionaryGetString(dictionary, key, &value) ? value.flatMap { CGPDFStringCopyTextString($0) as String? } : nil
    }

    /// An action can point at a field itself. Its full name does the same job, and doesn't drag the page along.
    private static func fieldName(_ field: CGPDFDictionaryRef) -> String? {
        var parts: [String] = []
        var current: CGPDFDictionaryRef? = field
        for _ in 0..<32 {
            guard let dictionary = current else { break }
            if let part = string("T", in: dictionary) { parts.insert(part, at: 0) }
            current = nil
            _ = CGPDFDictionaryGetDictionary(dictionary, "Parent", &current)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ".")
    }

    private static func copy(_ dictionary: CGPDFDictionaryRef, depth: Int) -> NSDictionary {
        let result = NSMutableDictionary()
        CGPDFDictionaryApplyBlock(dictionary, { key, value, _ in
            if let value = copy(value, depth: depth + 1) { result["/" + String(cString: key)] = value }
            return true
        }, nil)
        return result
    }

    /// `Next` chains one action per field, so they run deep.
    private static func copy(_ object: CGPDFObjectRef, depth: Int) -> Any? {
        guard depth < 512 else { return nil }
        switch CGPDFObjectGetType(object) {
        case .boolean:
            var value: CGPDFBoolean = 0
            return CGPDFObjectGetValue(object, .boolean, &value) ? NSNumber(value: value != 0) : nil
        case .integer:
            var value: CGPDFInteger = 0
            return CGPDFObjectGetValue(object, .integer, &value) ? NSNumber(value: value) : nil
        case .real:
            var value: CGPDFReal = 0
            return CGPDFObjectGetValue(object, .real, &value) ? NSNumber(value: Double(value)) : nil
        case .name:
            var value: UnsafePointer<CChar>?
            return CGPDFObjectGetValue(object, .name, &value) ? value.map { "/" + String(cString: $0) as NSString } : nil
        case .string:
            var value: CGPDFStringRef?
            return CGPDFObjectGetValue(object, .string, &value) ? value.flatMap { CGPDFStringCopyTextString($0) as NSString? } : nil
        case .array:
            var value: CGPDFArrayRef?
            guard CGPDFObjectGetValue(object, .array, &value), let value else { return nil }
            let result = NSMutableArray()
            for index in 0..<CGPDFArrayGetCount(value) {
                var element: CGPDFObjectRef?
                if CGPDFArrayGetObject(value, index, &element), let element, let copied = copy(element, depth: depth + 1) {
                    result.add(copied)
                }
            }
            return result
        case .dictionary:
            var value: CGPDFDictionaryRef?
            guard CGPDFObjectGetValue(object, .dictionary, &value), let value else { return nil }
            var kids: CGPDFArrayRef?
            let isField = name("Subtype", in: value) == "Widget" || name("FT", in: value) != nil
                || CGPDFDictionaryGetArray(value, "Kids", &kids)
            return isField ? fieldName(value) as NSString? : copy(value, depth: depth)
        case .stream:
            // A long script.
            var value: CGPDFStreamRef?
            var format = CGPDFDataFormat.raw
            guard CGPDFObjectGetValue(object, .stream, &value), let value,
                  let data = CGPDFStreamCopyData(value, &format) as Data?, format == .raw else { return nil }
            return (String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)) as NSString?
        default:
            return nil
        }
    }

    // MARK: - Showing and hiding

    /// What a click on this field shows and hides, first to last.
    static func hideSteps(of annotation: PDFAnnotation) -> [(names: [String], hides: Bool)] {
        guard annotation.type == "Widget" else { return [] }
        var steps: [(names: [String], hides: Bool)] = []
        var waiting = [annotation.value(forAnnotationKey: key) as? NSDictionary].compactMap(\.self)
        while let action = waiting.popLast(), steps.count < 1000 {
            if action["/S"] as? String == "/Hide" {
                let names = (action["/T"] as? [String]) ?? (action["/T"] as? String).map { [$0] } ?? []
                steps.append((names, (action["/H"] as? NSNumber)?.boolValue ?? true))
            }
            if let next = action["/Next"] as? NSDictionary { waiting.append(next) }
            if let next = action["/Next"] as? [NSDictionary] { waiting.append(contentsOf: next.reversed()) }
        }
        return steps
    }

    /// - Returns: The pages that look different now.
    static func perform(_ steps: [(names: [String], hides: Bool)], in document: PDFDocument) -> [PDFPage] {
        var hidden: [String: Bool] = [:]
        for step in steps { for name in step.names { hidden[name] = step.hides } }
        return (0..<document.pageCount).compactMap { document.page(at: $0) }.filter { page in
            var changed = false
            for field in page.annotations where field.type == "Widget" {
                guard var name = field.fieldName else { continue }
                // The name of a group stands for everything in it: "Holidays" also means "Holidays.June".
                while hidden[name] == nil, let dot = name.lastIndex(of: ".") { name = String(name[..<dot]) }
                guard let hides = hidden[name], field.shouldDisplay == hides else { continue }
                field.shouldDisplay = !hides
                changed = true
            }
            return changed
        }
    }

    // MARK: - Finding what is under the pointer

    /// The field a click at `point` is meant for, and the buttons over it that only show a picture. Nil if PDFKit
    /// finds the right one by itself.
    static func target(at point: CGPoint, on page: PDFPage) -> (field: PDFAnnotation, pictures: [PDFAnnotation])? {
        guard let top = page.annotation(at: point), top.type == "Widget" else { return nil }
        guard isPicture(top) else { return hideSteps(of: top).isEmpty ? nil : (top, []) }
        let here = page.annotations.filter { $0.shouldDisplay && $0.bounds.contains(point) }
        guard let below = here.last(where: { !isPicture($0) }), below.type == "Widget" else { return nil }
        return (below, here.filter(isPicture))
    }

    /// A field the reader types into, chooses from or ticks, as opposed to a button.
    static func canBeFilledIn(_ annotation: PDFAnnotation) -> Bool {
        guard annotation.type == "Widget", annotation.shouldDisplay, !annotation.isReadOnly else { return false }
        return switch annotation.widgetFieldType {
        case .text, .choice: true
        case .button: annotation.widgetControlType != .pushButtonControl
        default: false
        }
    }

    static func isPicture(_ annotation: PDFAnnotation) -> Bool {
        annotation.type == "Widget" && annotation.widgetFieldType == .button
            && annotation.widgetControlType == .pushButtonControl && annotation.action == nil
    }
}

public extension PDFDocumentEngine {
    /// Call this for a document that was locked when it was opened.
    static func keepFormActions(in document: PDFDocument) { PDFFormActions.keep(in: document) }
}
