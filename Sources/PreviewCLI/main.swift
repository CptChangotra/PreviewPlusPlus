import Foundation
import PreviewCore

private func printStderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func validateExistingFiles(_ paths: [String]) -> Bool {
    let fm = FileManager.default
    let fs = FileSystemService()
    for path in paths {
        let url = URL(fileURLWithPath: path)
        if !fs.checkFileReadAccess(at: url) {
            printStderr("Permission denied for '\(path)'. Asking Preview++ to prompt for macOS access…")
            continue
        }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else {
            printStderr("Error: File not found: \(path)")
            return false
        }
        // An unpacked book is a folder that opens as a file.
        if isDir.boolValue, DocumentKind.detect(for: url) != .epub {
            printStderr("Error: '\(path)' is a directory. Use -w to open a directory as a workspace.")
            return false
        }
    }
    return true
}

do {
    let rawArgs = Array(CommandLine.arguments.dropFirst())
    if rawArgs == ["--zsh-completion"] {
        print(zshCompletion)
        exit(0)
    }
    if rawArgs.count == 2, rawArgs[0] == "--completion-candidates",
       let kind = ZshCompletionKind(rawValue: rawArgs[1]) {
        printZshCompletionCandidates(kind)
        exit(0)
    }
    if let status = DocumentCommands.run(rawArgs) { exit(status) }
    let parsed = try CLIArgumentParser.parse(arguments: rawArgs)
    let fm = FileManager.default
    var commandToEnqueue: CLICommand? = parsed

    switch parsed {
    case .showHelp:
        print(CLIArgumentParser.usageText)
        exit(0)

    case .openApp:
        let isAlreadyRunning = PreviewApplication.runningInstance != nil
        commandToEnqueue = isAlreadyRunning ? .openApp : nil

    case .openFiles(let paths):
        guard validateExistingFiles(paths) else { exit(1) }

    case .openWorkspace(let dirPath, _):
        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
        if !FileSystemService().checkDirectoryAccess(at: dirURL) {
            printStderr("Permission denied for '\(dirPath)'. Forwarding to Preview++ to request access…")
        } else {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dirPath, isDirectory: &isDir), isDir.boolValue else {
                printStderr("Error: Directory not found: \(dirPath)")
                exit(1)
            }
        }

    case .openWorkspaceByID, .openGroupByID:
        break

    case .openGroup(let paths, let workspaceName, _):
        guard validateExistingFiles(paths) else { exit(1) }
        if let workspaceName {
            let store = try WorkspaceStore()
            let workspaces = try store.fetchWorkspaces()
            guard CLIArgumentParser.matchWorkspace(named: workspaceName, in: workspaces) != nil else {
                printStderr("Error: Workspace '\(workspaceName)' not found.")
                if workspaces.isEmpty {
                    printStderr("No workspaces exist yet. Create one with `ppp <dir> -w`.")
                } else {
                    printStderr("Available workspaces:")
                    for ws in workspaces {
                        let vault = ws.rootURL?.path ?? "(no linked folder)"
                        printStderr("  - \(ws.name) [\(ws.color.displayName)]  \(vault)")
                    }
                }
                exit(1)
            }
        }

    case .newDocument(let kind, let dirPath, let optionalName):
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dirPath, isDirectory: &isDir), isDir.boolValue else {
            printStderr("Error: Directory not found: \(dirPath)")
            exit(1)
        }
        if kind == .markdown || kind == .rtf {
            let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            let name = optionalName ?? "Untitled"
            let createdURL = kind == .rtf
                ? try FileSystemService().createRTFDocument(named: name, in: dirURL)
                : try FileSystemService().createMarkdownNote(named: name, in: dirURL)
            print("Created \(createdURL.path)")
            commandToEnqueue = .openFiles(paths: [createdURL.path])
        }
    }

    if let commandToEnqueue {
        try CLICommandQueue().enqueue(commandToEnqueue)
        DistributedNotificationCenter.default().postNotificationName(
            CLICommandQueue.notificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    try PreviewApplication.launchOrActivate()
} catch {
    printStderr("Error: \(error.localizedDescription)")
    exit(1)
}
