import AppKit
import Foundation
import PreviewCore

private func printStderr(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

private func findPreviewAppURL() -> URL? {
    let fm = FileManager.default
    var candidates: [URL] = []

    if let execURL = Bundle.main.executableURL?.resolvingSymlinksInPath() {
        // When bundled inside Preview++.app/Contents/MacOS/ppp
        let macosDir = execURL.deletingLastPathComponent()
        let appFromBundle = macosDir.deletingLastPathComponent().deletingLastPathComponent()
        if appFromBundle.pathExtension == "app" {
            candidates.append(appFromBundle)
        }
    }

    candidates.append(URL(fileURLWithPath: "/Applications/Preview++.app"))
    candidates.append(
        fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("Preview++.app")
    )

    for candidate in candidates where fm.fileExists(atPath: candidate.path) {
        return candidate
    }
    return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.previewplusplus.app")
}

private func launchOrActivatePreviewApp() throws {
    if let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.previewplusplus.app").first {
        running.activate()
        return
    }

    if let appURL = findPreviewAppURL() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = [appURL.path]
        try proc.run()
        proc.waitUntilExit()
        return
    }

    let fallback = Process()
    fallback.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    fallback.arguments = ["-a", "Preview++"]
    try fallback.run()
    fallback.waitUntilExit()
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
        if isDir.boolValue {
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
        let isAlreadyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.previewplusplus.app").isEmpty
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
        if kind == .markdown {
            let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true)
            let createdURL = try FileSystemService().createMarkdownNote(
                named: optionalName ?? "Untitled",
                in: dirURL
            )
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

    try launchOrActivatePreviewApp()
} catch {
    printStderr("Error: \(error.localizedDescription)")
    exit(1)
}
