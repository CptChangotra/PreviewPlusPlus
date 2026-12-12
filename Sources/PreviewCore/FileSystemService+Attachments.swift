import Foundation

public extension FileSystemService {
    /// Validate the workspace destination and admit outside files only for explicit imports.
    func workspaceMoveDestination(
        for source: URL, into folder: URL, root: URL, allowExternalSource: Bool = false
    ) throws -> URL {
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let actualSource = source.resolvingSymlinksInPath().standardizedFileURL
        let actualFolder = folder.resolvingSymlinksInPath().standardizedFileURL
        guard source.isFileURL,
              allowExternalSource || (actualSource.pathComponents.count > rootPath.count
                  && actualSource.pathComponents.starts(with: rootPath)),
              actualFolder.pathComponents.starts(with: rootPath),
              try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              try actualSource.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              try actualFolder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return folder.standardizedFileURL.appendingPathComponent(source.lastPathComponent)
    }

    func copyMarkdownAttachment(from source: URL, to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if source.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path {
            return source.standardizedFileURL
        }
        let destination = uniqueDocumentURL(
            named: source.deletingPathExtension().lastPathComponent,
            extension: source.pathExtension,
            in: folder
        )
        try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: destination)
        return destination
    }

    func markdownImageLink(to image: URL, relativeTo directory: URL?) -> String {
        let base = directory?.standardizedFileURL.pathComponents ?? []
        let target = image.standardizedFileURL.pathComponents
        let shared = zip(base, target).prefix { $0 == $1 }.count
        let components = Array(repeating: "..", count: base.count - shared) + target.dropFirst(shared)
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "%#?()<>[]\\"))
        let path = components.compactMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) }.joined(separator: "/")
        let alt = image.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "]", with: "\\]")
        let reference = directory == nil ? "file:///\(path.drop(while: { $0 == "/" }))" : path
        return "![\(alt)](\(reference))"
    }
}
