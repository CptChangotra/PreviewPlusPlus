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
}
