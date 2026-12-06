import AppKit
import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum FilePasteboardHelper {
    static func copyFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls.map { $0.standardizedFileURL as NSURL })
    }

    static func copyStrings(_ strings: [String]) {
        guard !strings.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(strings.joined(separator: "\n"), forType: .string)
    }

    static func pasteboardFileURLs() -> [URL] {
        let pb = NSPasteboard.general
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            return urls.map(\.standardizedFileURL)
        }
        let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        if let paths = pb.propertyList(forType: filenamesType) as? [String] {
            return paths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        }
        return []
    }

    static var hasFileURLsOnPasteboard: Bool {
        !pasteboardFileURLs().isEmpty
    }
}

struct OpenWithAppInfo: Identifiable {
    let id: String
    let name: String
    let url: URL
    let icon: NSImage
    let isDefault: Bool
}

@MainActor
enum OpenWithAppHelper {
    static func applications(toOpen url: URL) -> [OpenWithAppInfo] {
        let std = url.standardizedFileURL
        let selfBundlePath = Bundle.main.bundleURL.standardizedFileURL.path
        let defaultAppURL = NSWorkspace.shared.urlForApplication(toOpen: std)?.standardizedFileURL
        let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: std)

        var seen = Set<String>()
        var infos: [OpenWithAppInfo] = []
        for appURL in appURLs {
            let stdApp = appURL.standardizedFileURL
            guard stdApp.path != selfBundlePath, seen.insert(stdApp.path).inserted else { continue }
            let rawName = FileManager.default.displayName(atPath: stdApp.path)
            let name = rawName.hasSuffix(".app") ? String(rawName.dropLast(4)) : rawName
            let icon = NSWorkspace.shared.icon(forFile: stdApp.path)
            icon.size = NSSize(width: 16, height: 16)
            infos.append(OpenWithAppInfo(
                id: stdApp.path,
                name: name,
                url: stdApp,
                icon: icon,
                isDefault: defaultAppURL?.path == stdApp.path
            ))
        }
        return infos.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    static func open(_ urls: [URL], withApplicationAt appURL: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: config)
    }

    static func defaultTerminalApplicationURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(toOpen: .unixExecutable) {
            return url
        }
        if let commandType = UTType(filenameExtension: "command"),
           let url = NSWorkspace.shared.urlForApplication(toOpen: commandType) {
            return url
        }
        if let sshURL = URL(string: "ssh://localhost"),
           let url = NSWorkspace.shared.urlForApplication(toOpen: sshURL) {
            return url
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
    }

    static func openInTerminal(directoryURL: URL) {
        guard let terminalURL = defaultTerminalApplicationURL() else { return }
        open([directoryURL.standardizedFileURL], withApplicationAt: terminalURL)
    }
}

@MainActor
enum FinderInfoHelper {
    static func showGetInfo(for urls: [URL]) {
        let stdURLs = urls.map(\.standardizedFileURL)
        guard !stdURLs.isEmpty else { return }

        let pboard = NSPasteboard.withUniqueName()
        let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        pboard.clearContents()
        pboard.writeObjects(stdURLs.map { $0 as NSURL })
        pboard.addTypes([filenamesType], owner: nil)
        pboard.setPropertyList(stdURLs.map(\.path), forType: filenamesType)

        if NSPerformService("Finder/Show Info", pboard) {
            return
        }

        let commands = stdURLs.map { url in
            let escaped = url.path
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "open information window of (POSIX file \"\(escaped)\" as alias)"
        }.joined(separator: "\n")
        let source = """
        tell application "Finder"
            activate
            \(commands)
        end tell
        """
        if let script = NSAppleScript(source: source) {
            var error: NSDictionary?
            script.executeAndReturnError(&error)
            if error == nil {
                return
            }
        }
        NSWorkspace.shared.activateFileViewerSelecting(stdURLs)
    }
}

@MainActor
final class SharePickerHelper: NSObject, @preconcurrency NSSharingServicePickerDelegate {
    private static var activePicker: NSSharingServicePicker?
    private static var activeDelegate: SharePickerHelper?
    private weak var anchorView: NSView?

    static func show(items urls: [URL], anchorWindowRect: CGRect) {
        let stdURLs = urls.map { $0.standardizedFileURL as NSURL }
        guard !stdURLs.isEmpty else { return }

        // Capture window and mouse location synchronously before NSMenu finishes dismissing.
        let targetWindow = NSApp.keyWindow
            ?? NSApp.mainWindow
            ?? NSApp.orderedWindows.first(where: { $0.isVisible && $0.contentView != nil })
        let fallbackScreenPoint = NSEvent.mouseLocation

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            guard let window = targetWindow
                ?? NSApp.keyWindow
                ?? NSApp.mainWindow
                ?? NSApp.orderedWindows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let contentView = window.contentView else {
                return
            }

            // Clean up any previous unclosed anchor view.
            activeDelegate?.cleanupAnchorView()

            let viewRect: NSRect
            if anchorWindowRect != .zero {
                let winRect = NSRect(
                    x: anchorWindowRect.minX,
                    y: window.frame.height - anchorWindowRect.maxY,
                    width: anchorWindowRect.width,
                    height: anchorWindowRect.height
                )
                let converted = contentView.convert(winRect, from: nil)
                let clamped = converted.intersection(contentView.bounds)
                viewRect = clamped.isNull
                    ? NSRect(x: 24, y: contentView.bounds.midY, width: 1, height: 1)
                    : clamped
            } else {
                let winLoc = window.convertPoint(fromScreen: fallbackScreenPoint)
                let viewLoc = contentView.convert(winLoc, from: nil)
                viewRect = NSRect(x: viewLoc.x, y: viewLoc.y, width: 1, height: 1)
            }

            let anchor = NSView(frame: viewRect)
            contentView.addSubview(anchor)

            let helper = SharePickerHelper()
            helper.anchorView = anchor
            let picker = NSSharingServicePicker(items: stdURLs)
            picker.delegate = helper
            activeDelegate = helper
            activePicker = picker
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX)
        }
    }

    private func cleanupAnchorView() {
        anchorView?.removeFromSuperview()
        anchorView = nil
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        cleanupAnchorView()
        Self.activePicker = nil
        Self.activeDelegate = nil
    }
}

/// AppKit-backed inline text field that auto-focuses and pre-selects only the basename (excluding extension).
struct InlineRenameTextField: NSViewRepresentable {
    @Binding var text: String
    let isDirectory: Bool
    var placeholder: String = ""
    var onCommit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> FocusSelectingTextField {
        let field = FocusSelectingTextField()
        field.isBordered = true
        field.bezelStyle = .roundedBezel
        field.font = NSFont.systemFont(ofSize: 12.5)
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.stringValue = text
        field.delegate = context.coordinator
        field.isDirectory = isDirectory
        return field
    }

    func updateNSView(_ nsView: FocusSelectingTextField, context: Context) {
        context.coordinator.parent = self
        nsView.isDirectory = isDirectory
        if nsView.stringValue != text && nsView.currentEditor() == nil {
            nsView.stringValue = text
        }
        nsView.focusBasenameIfNeeded()
    }

    final class FocusSelectingTextField: NSTextField {
        var isDirectory = false
        private var didInitialFocus = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            focusBasenameIfNeeded()
        }

        func focusBasenameIfNeeded() {
            guard !didInitialFocus, let window else { return }
            didInitialFocus = true
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                window.makeFirstResponder(self)
                if let editor = self.currentEditor() {
                    let full = self.stringValue as NSString
                    if !self.isDirectory {
                        let dotRange = full.range(of: ".", options: .backwards)
                        if dotRange.location != NSNotFound && dotRange.location > 0 {
                            editor.selectedRange = NSRange(location: 0, length: dotRange.location)
                            return
                        }
                    }
                    editor.selectedRange = NSRange(location: 0, length: full.length)
                }
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineRenameTextField
        private var handledEnd = false

        init(_ parent: InlineRenameTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                handledEnd = true
                parent.onCancel()
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                handledEnd = true
                parent.onCommit()
                return true
            }
            return false
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard !handledEnd else {
                handledEnd = false
                return
            }
            let movement = notification.userInfo?["NSTextMovement"] as? Int
            if movement == NSTextMovement.cancel.rawValue {
                parent.onCancel()
            } else {
                parent.onCommit()
            }
        }
    }
}

struct TabRenameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let originalURL: URL
    var onRename: (String) -> Result<URL, Error>

    @State private var name: String = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename “\(originalURL.lastPathComponent)”")
                .font(.headline)

            InlineRenameTextField(
                text: $name,
                isDirectory: false,
                placeholder: "File name",
                onCommit: commit,
                onCancel: { dismiss() }
            )
            .frame(height: 24)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Rename") { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 360)
        .onAppear {
            name = originalURL.lastPathComponent
        }
    }

    private func commit() {
        switch onRename(name) {
        case .success:
            dismiss()
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}
