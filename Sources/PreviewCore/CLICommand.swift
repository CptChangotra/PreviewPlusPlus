import Foundation

public enum CLINewDocumentType: String, Codable, Equatable, Sendable {
    case pdf
    case markdown
    case rtf
}

public enum CLICommand: Codable, Equatable, Sendable {
    case showHelp
    case openApp
    case openFiles(paths: [String])
    case openGroup(paths: [String], workspaceName: String?, temporary: Bool)
    case openWorkspace(directoryPath: String, temporary: Bool)
    case openWorkspaceByID(workspaceID: UUID, newWindow: Bool)
    case openGroupByID(groupID: UUID, newWindow: Bool)
    case newDocument(kind: CLINewDocumentType, directoryPath: String, fileName: String?)
}

public enum CLIParseError: Error, LocalizedError, Equatable, Sendable {
    case missingFilesForGroup
    case conflictingModes
    case missingNewDocumentType
    case unsupportedNewDocumentType(String)
    case missingIdentifierValue(String)
    case invalidUUID(String)
    case tooManyDirectoriesForWorkspace
    case unexpectedFlag(String)

    public var errorDescription: String? {
        switch self {
        case .missingFilesForGroup:
            "Expected at least one file path with -g."
        case .conflictingModes:
            "Cannot combine -w (workspace), -g (group), -n (new document), --workspace-id, or --group-id."
        case .missingNewDocumentType:
            "Expected document type after -n (use 'pdf', 'md', or 'rtf')."
        case .unsupportedNewDocumentType(let type):
            "Unsupported document type '\(type)' for -n. Use 'pdf', 'md', or 'rtf'."
        case .missingIdentifierValue(let flag):
            "Expected a UUID value after \(flag)."
        case .invalidUUID(let raw):
            "Invalid UUID '\(raw)'."
        case .tooManyDirectoriesForWorkspace:
            "Expected at most one directory path with -w."
        case .unexpectedFlag(let flag):
            "Unknown option '\(flag)'. Run 'ppp --help' for usage."
        }
    }
}

public struct CLIArgumentParser: Sendable {
    public static let usageText = """
    Preview++ CLI (ppp)

    Usage:
      ppp                                     Open Preview++
      ppp <file> [<file2> ...]                Open one or more files
      ppp list [folder]                      List supported files as JSON
      ppp search <text> [folder] [--ocr]     Find text in a folder's files as JSON (--ocr reads scans)
      ppp read <file>                        Read document text as JSON
      ppp ocr <file>                         Recognize text in a PDF or image as JSON
      ppp annotations <file>                 List PDF annotations or book highlights as JSON
      ppp <file>... -g                        Open files as a Solo group
      ppp <file>... -g -t                     Open files as a temporary Solo group
      ppp <file>... -g -<workspace>           Open files as a group in an existing workspace
      ppp <file>... -g -t -<workspace>        Open files as a temporary group in an existing workspace
      ppp -w                                  Open current directory as a persistent workspace
      ppp -w -t                               Open current directory as a temporary workspace
      ppp <dir> -w [-t]                       Open directory as a persistent or temporary workspace
      ppp --workspace-id <uuid> [--new-window] Open an existing saved workspace by ID
      ppp --group-id <uuid> [--new-window]    Open an existing saved group by ID
      ppp -n pdf [name]                       Create a new PDF here (opens background picker)
      ppp -n md [name]                        Create a new Markdown file here
      ppp -n rtf [name]                       Create a new rich text file here
      ppp --zsh-completion                    Print the Zsh completion function
      ppp -h | --help                         Show this help message
    """

    public init() {}

    public static func parse(
        arguments: [String],
        currentDirectoryPath: String = FileManager.default.currentDirectoryPath
    ) throws -> CLICommand {
        // Strip executable name if passed (caller may pass CommandLine.arguments or args[1...])
        let args = arguments

        if args.isEmpty {
            return .openApp
        }
        if args.contains("-h") || args.contains("--help") {
            return .showHelp
        }

        var hasGroupFlag = false
        var hasWorkspaceFlag = false
        var hasTempFlag = false
        var hasNewWindowFlag = false
        var newTypeString: String?
        var workspaceIDString: String?
        var groupIDString: String?
        var explicitWorkspaceName: String?
        var positionalPaths: [String] = []

        var idx = 0
        while idx < args.count {
            let arg = args[idx]

            switch arg {
            case "-g", "--group":
                hasGroupFlag = true
            case "-w", "--workspace":
                hasWorkspaceFlag = true
            case "-t", "--temp", "--temporary":
                hasTempFlag = true
            case "--new-window":
                hasNewWindowFlag = true
            case "--workspace-id":
                guard idx + 1 < args.count else {
                    throw CLIParseError.missingIdentifierValue("--workspace-id")
                }
                idx += 1
                workspaceIDString = args[idx]
            case "--group-id":
                guard idx + 1 < args.count else {
                    throw CLIParseError.missingIdentifierValue("--group-id")
                }
                idx += 1
                groupIDString = args[idx]
            case "-n", "--new":
                guard idx + 1 < args.count else {
                    throw CLIParseError.missingNewDocumentType
                }
                idx += 1
                newTypeString = args[idx]
            default:
                if arg.hasPrefix("-") && arg != "-" {
                    let stripped = String(arg.dropFirst())
                    // Support `-[workspacename]` when `-g` is used (either before or after `-g`).
                    // Any hyphen-prefixed arg not matching reserved single-letter flags is treated
                    // as a workspace selector if `-g` is also specified; otherwise we check after loop.
                    if explicitWorkspaceName == nil && !stripped.isEmpty {
                        explicitWorkspaceName = stripped
                    } else {
                        throw CLIParseError.unexpectedFlag(arg)
                    }
                } else {
                    positionalPaths.append(arg)
                }
            }
            idx += 1
        }

        let modeCount = (hasGroupFlag ? 1 : 0)
            + (hasWorkspaceFlag ? 1 : 0)
            + (newTypeString != nil ? 1 : 0)
            + (workspaceIDString != nil ? 1 : 0)
            + (groupIDString != nil ? 1 : 0)
        if modeCount > 1 {
            throw CLIParseError.conflictingModes
        }

        if let rawID = workspaceIDString {
            guard let id = UUID(uuidString: rawID) else {
                throw CLIParseError.invalidUUID(rawID)
            }
            return .openWorkspaceByID(workspaceID: id, newWindow: hasNewWindowFlag)
        }

        if let rawID = groupIDString {
            guard let id = UUID(uuidString: rawID) else {
                throw CLIParseError.invalidUUID(rawID)
            }
            return .openGroupByID(groupID: id, newWindow: hasNewWindowFlag)
        }

        if let rawType = newTypeString {
            let lower = rawType.lowercased()
            let docKind: CLINewDocumentType
            switch lower {
            case "pdf":
                docKind = .pdf
            case "rtf":
                docKind = .rtf
            case "md", "markdown":
                docKind = .markdown
            default:
                throw CLIParseError.unsupportedNewDocumentType(rawType)
            }
            if let unknown = explicitWorkspaceName {
                throw CLIParseError.unexpectedFlag("-\(unknown)")
            }
            let optionalName = positionalPaths.first
            return .newDocument(
                kind: docKind,
                directoryPath: resolvePath(".", relativeTo: currentDirectoryPath),
                fileName: optionalName
            )
        }

        if hasWorkspaceFlag {
            if let unknown = explicitWorkspaceName {
                throw CLIParseError.unexpectedFlag("-\(unknown)")
            }
            if positionalPaths.count > 1 {
                throw CLIParseError.tooManyDirectoriesForWorkspace
            }
            let dirArg = positionalPaths.first ?? "."
            return .openWorkspace(
                directoryPath: resolvePath(dirArg, relativeTo: currentDirectoryPath),
                temporary: hasTempFlag
            )
        }

        if hasGroupFlag {
            let resolved = positionalPaths.map { resolvePath($0, relativeTo: currentDirectoryPath) }
            guard !resolved.isEmpty else {
                throw CLIParseError.missingFilesForGroup
            }
            return .openGroup(
                paths: resolved,
                workspaceName: explicitWorkspaceName,
                temporary: hasTempFlag
            )
        }

        if let unknown = explicitWorkspaceName {
            throw CLIParseError.unexpectedFlag("-\(unknown)")
        }

        let resolved = positionalPaths.map { resolvePath($0, relativeTo: currentDirectoryPath) }
        return .openFiles(paths: resolved)
    }

    public static func resolvePath(_ raw: String, relativeTo currentDirectoryPath: String) -> String {
        let expanded = (raw as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL.path
        }
        let baseURL = URL(fileURLWithPath: currentDirectoryPath, isDirectory: true)
        return URL(fileURLWithPath: expanded, relativeTo: baseURL).standardizedFileURL.path
    }

    /// Resolves a workspace name from SQLite workspaces with exact, case-insensitive, and space-insensitive matching.
    public static func matchWorkspace(named query: String, in workspaces: [Workspace]) -> Workspace? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = workspaces.first(where: { $0.name == trimmed }) {
            return exact
        }
        let lower = trimmed.lowercased()
        if let caseInsensitive = workspaces.first(where: { $0.name.lowercased() == lower }) {
            return caseInsensitive
        }
        let compact = lower.replacingOccurrences(of: " ", with: "")
        return workspaces.first {
            $0.name.lowercased().replacingOccurrences(of: " ", with: "") == compact
        }
    }
}

public struct CLICommandEnvelope: Codable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let command: CLICommand

    public init(id: UUID = UUID(), createdAt: Date = Date(), command: CLICommand) {
        self.id = id
        self.createdAt = createdAt
        self.command = command
    }
}

/// File-backed IPC queue between the `ppp` CLI binary and the running `Preview++.app` process.
public struct CLICommandQueue: Sendable {
    public static let notificationName = Notification.Name("com.previewplusplus.cli.command")

    public let directoryURL: URL

    public init(directoryURL: URL = CLICommandQueue.defaultDirectoryURL()) {
        self.directoryURL = directoryURL
    }

    public static func defaultDirectoryURL() -> URL {
        WorkspaceStore.defaultDatabaseURL()
            .deletingLastPathComponent()
            .appendingPathComponent("cli-queue", isDirectory: true)
    }

    public func enqueue(_ command: CLICommand) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let envelope = CLICommandEnvelope(command: command)
        let stamp = Int64(envelope.createdAt.timeIntervalSince1970 * 1_000_000)
        let fileURL = directoryURL.appendingPathComponent("\(stamp)-\(envelope.id.uuidString).json")
        let data = try JSONEncoder().encode(envelope)
        try data.write(to: fileURL, options: .atomic)
    }

    public func dequeueAll() -> [CLICommandEnvelope] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        let sorted = urls
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var envelopes: [CLICommandEnvelope] = []
        for url in sorted {
            if let data = try? Data(contentsOf: url),
               let env = try? decoder.decode(CLICommandEnvelope.self, from: data) {
                envelopes.append(env)
            }
            try? fm.removeItem(at: url)
        }
        return envelopes
    }
}
