import Foundation

/// A folder outside a workspace that the user chose to trust. The workspace can search it and link into it.
/// It never widens `WorkspaceScopeGate`: files in a Pod still can't link out or reach the workspace.
public struct WorkspacePod: Identifiable, Hashable, Sendable {
    public let workspaceID: UUID
    /// The first part of every link into the Pod. It stays the same when the folder moves, so links survive.
    public let name: String
    public let folderPath: String

    public var id: String { workspaceID.uuidString + "/" + name }
    public var folderURL: URL { URL(fileURLWithPath: folderPath, isDirectory: true).standardizedFileURL }

    public init(workspaceID: UUID, name: String, folderPath: String) {
        self.workspaceID = workspaceID
        self.name = name
        self.folderPath = folderPath
    }

    /// False for a symlink in the Pod that leads out of it.
    public func contains(_ url: URL) -> Bool {
        WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: folderURL)
    }

    /// True for every file the Pod's folder shows, including a symlink that leads out of it.
    /// Only for files the user picks. Links and search use `contains`.
    public func lists(_ file: URL) -> Bool {
        contains(file) || contains(file.deletingLastPathComponent())
    }

    /// True for a PDF or EPUB in the Pod's folder that is a symlink to one elsewhere. Links may open it, because the
    /// sidebar already does. Symlinks to notes and folders stay blocked, since they would open up more than one file.
    private func hasBookSymlink(at file: URL) -> Bool {
        let kind = DocumentKind.detect(for: file)
        return (kind == .pdf || kind == .epub) && !contains(file) && lists(file)
            && DocumentKind.detect(for: WorkspaceScopeGate.resolveCanonicalURL(file)) == kind
    }

    /// `Books/Fiction/Dune.epub`, or nil for a file outside the Pod.
    public func path(for file: URL) -> String? {
        let base = WorkspaceScopeGate.resolveCanonicalURL(folderURL).pathComponents
        let full: [String]
        if contains(file) {
            full = WorkspaceScopeGate.resolveCanonicalURL(file).pathComponents
        } else if hasBookSymlink(at: file) {
            full = WorkspaceScopeGate.resolveCanonicalURL(file.deletingLastPathComponent()).pathComponents + [file.lastPathComponent]
        } else {
            return nil
        }
        return ([name] + full.dropFirst(base.count)).joined(separator: "/")
    }

    /// Finds the document that `Books/Fiction/Dune.epub` names. Never falls back to another file with the same name.
    public static func file(at path: String, in pods: [WorkspacePod]) -> URL? {
        let parts = path.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let pod = pods.first(where: { key($0.name) == key(String(parts[0])) }) else { return nil }
        let shown = pod.folderURL.appendingPathComponent(String(parts[1])).standardizedFileURL
        if pod.hasBookSymlink(at: shown), FileManager.default.fileExists(atPath: shown.path) { return shown }
        let file = WorkspaceScopeGate.resolveCanonicalURL(shown)
        let kind = DocumentKind.detect(for: file)
        guard kind != .unsupported, kind != .graph, pod.contains(file),
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    /// The folder's own name, numbered when a Pod or an item at the top of the workspace already uses it.
    public static func availableName(for folder: URL, taken: [String]) -> String {
        let taken = Set(taken.map(key))
        let base = folder.lastPathComponent
        var name = base
        var number = 2
        while taken.contains(key(name)) {
            name = "\(base) \(number)"
            number += 1
        }
        return name
    }

    /// True when the folders are the same, or one is inside the other.
    public static func overlap(_ first: URL, _ second: URL) -> Bool {
        WorkspaceScopeGate.isInsideWorkspace(fileURL: first, workspaceRootURL: second)
            || WorkspaceScopeGate.isInsideWorkspace(fileURL: second, workspaceRootURL: first)
    }

    private static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }
}
