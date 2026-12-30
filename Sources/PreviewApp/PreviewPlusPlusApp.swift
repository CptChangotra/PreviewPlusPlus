import AppKit
import Foundation
import PDFKit
import PreviewCore
import PreviewMarkdown
import PreviewPDF
import SwiftUI

@MainActor
final class PreviewAppDelegate: NSObject, NSApplicationDelegate {
    static weak var coordinator: AppCoordinator?
    private var memoryPressure: DispatchSourceMemoryPressure?
    private static var pendingServiceURLs: [URL] = []
    private static var pendingFinderOpenURLs: [URL] = []
    private static var pendingDeepLinkURLs: [URL] = []
    private static var didHandleExternalOpen = false
    private static var suppressUntitledUntil: Date?

    static func markExternalOpenHandled() {
        didHandleExternalOpen = true
        suppressUntitledUntil = Date().addingTimeInterval(1.5)
    }

    private static func readUTF8Prefix(at url: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes) else { return nil }
        if data.isEmpty { return "" }
        for trim in 0..<min(4, data.count) {
            let slice = trim == 0 ? data : data.dropLast(trim)
            if let text = String(data: slice, encoding: .utf8) {
                return text
            }
        }
        return nil
    }

    static func attachCoordinator(_ coordinator: AppCoordinator) {
        self.coordinator = coordinator
        FileHoverPreview.registerRenderer(for: .markdown) { [weak coordinator] url, frame in
            guard let excerpt = Self.readUTF8Prefix(at: url, maxBytes: 128_000) else { return nil }
            let matchedRoot = coordinator?.workspaces.compactMap(\.rootURL).first { root in
                WorkspaceScopeGate.isInsideWorkspace(fileURL: url, workspaceRootURL: root)
            }
            let loadRemote = coordinator?.appSettings.loadRemoteMarkdownImages ?? false
            let renderHTML = coordinator?.appSettings.renderHTMLInMarkdown ?? true
            let hosting = NSHostingView(
                rootView: MarkdownWebPreviewView(
                    markdown: excerpt,
                    title: url.lastPathComponent,
                    baseDirectoryURL: url.deletingLastPathComponent(),
                    workspaceRootURL: matchedRoot,
                    isInsideWorkspace: matchedRoot != nil,
                    loadRemoteImages: loadRemote,
                    renderHTML: renderHTML
                )
            )
            hosting.frame = frame
            return hosting
        }
        coordinator.onCLICommandHandled = {
            Self.markExternalOpenHandled()
        }
        let queuedFiles = pendingFinderOpenURLs
        pendingFinderOpenURLs.removeAll()
        if !queuedFiles.isEmpty {
            didHandleExternalOpen = true
            coordinator.openFilesFromFinder(queuedFiles)
        }
        let queuedLinks = pendingDeepLinkURLs
        pendingDeepLinkURLs.removeAll()
        if !queuedLinks.isEmpty {
            didHandleExternalOpen = true
            for url in queuedLinks {
                coordinator.handleDeepLinkURL(url)
            }
        }
        let queuedServices = pendingServiceURLs
        pendingServiceURLs.removeAll()
        if !queuedServices.isEmpty {
            didHandleExternalOpen = true
            coordinator.openFilesFromFinder(queuedServices)
        }
    }

    static func consumePendingFinderOpenURLs() -> [URL] {
        let queued = pendingFinderOpenURLs
        pendingFinderOpenURLs.removeAll()
        return queued
    }

    static func consumePendingDeepLinkURLs() -> [URL] {
        let queued = pendingDeepLinkURLs
        pendingDeepLinkURLs.removeAll()
        return queued
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ThinScroller.installEverywhere()
        Self.coordinator?.loadRecentDocuments()
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler {
            MainActor.assumeIsolated {
                if let coordinator = Self.coordinator { Self.trimRebuildableCaches(coordinator) }
            }
        }
        memoryPressure = pressure
        pressure.activate()
        NSApp.setActivationPolicy(.regular)
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        if let coordinator = Self.coordinator, !coordinator.confirmContinuingWithoutLibrary() {
            NSApp.terminate(nil)
            return
        }
        HomebrewUpdateService.checkForUpdates()
        Task { await Self.coordinator?.recorder.recoverRecordings() }

        if let coordinator = Self.coordinator {
            coordinator.processPendingCLICommands()
        }

        // Keep cold launch lightweight; the startup countdown restores one workspace if it expires.
        DispatchQueue.main.async {
            guard let coordinator = Self.coordinator else { return }
            coordinator.processPendingCLICommands()
            if !coordinator.hasOpenWorkspaceWindows && !Self.didHandleExternalOpen {
                let id = coordinator.startupDefaultWindowID()
                coordinator.presentWindow(for: id)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let updates = Self.coordinator?.linkUpdateTask, recorder = Self.coordinator?.recorder
        guard updates != nil || recorder?.isBusyBeforeQuit == true else { return Self.canQuit() ? .terminateNow : .terminateCancel }
        // Quitting right after a rename would leave some links on the old name. A running recording still goes into its note.
        Self.coordinator?.finishComposingText()
        Task {
            await updates?.value
            await recorder?.finishBeforeQuit()
            sender.reply(toApplicationShouldTerminate: Self.canQuit())
        }
        return .terminateLater
    }

    private static func canQuit() -> Bool {
        guard coordinator?.confirmQuit() != false else { return false }
        coordinator?.recordOpenTemporarySessionsBeforeQuit()
        return true
    }

    static func trimRebuildableCaches(_ coordinator: AppCoordinator) {
        coordinator.pdfEngine.clearThumbnailCache()
        MarkdownImageCache.shared.invalidateAll()
        DocumentTextRecognition.clearScanCache()
    }

    func applicationWillTerminate(_ notification: Notification) {
        memoryPressure?.cancel()
        HomebrewUpdateService.installPendingUpdateOnQuit()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let deepLinks = urls.filter { $0.scheme?.lowercased() == "previewplusplus" }
        let fileURLs = urls.filter(\.isFileURL)
        guard !deepLinks.isEmpty || !fileURLs.isEmpty else { return }
        Self.didHandleExternalOpen = true
        Self.suppressUntitledUntil = Date().addingTimeInterval(1.5)

        if let coordinator = Self.coordinator {
            for url in deepLinks {
                coordinator.handleDeepLinkURL(url)
            }
            if !fileURLs.isEmpty {
                coordinator.openFilesFromFinder(fileURLs)
            }
        } else {
            Self.pendingDeepLinkURLs.append(contentsOf: deepLinks)
            Self.pendingFinderOpenURLs.append(contentsOf: fileURLs)
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Self.coordinator?.processPendingCLICommands()
            if let until = Self.suppressUntitledUntil, Date() < until {
                return false
            }
            if let coordinator = Self.coordinator, !coordinator.hasOpenWorkspaceWindows {
                let id = coordinator.startupDefaultWindowID()
                coordinator.presentWindow(for: id)
            }
            return false
        }
        return true
    }

    /// macOS asks for this menu each time the Dock icon is right-clicked, so it always matches the current choice.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard let workspaces = Self.coordinator?.dockWorkspaces, !workspaces.isEmpty else { return nil }
        let menu = NSMenu()
        for workspace in workspaces {
            let item = NSMenuItem(title: workspace.name, action: #selector(openDockWorkspace), keyEquivalent: "")
            item.target = self
            item.representedObject = workspace.id
            menu.addItem(item)
        }
        return menu
    }

    @objc private func openDockWorkspace(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        Self.coordinator?.openWorkspaceByID(id)
    }

    /// macOS Services handler invoked when the user right-clicks PDF, Markdown, or RTF files in Finder -> Services -> Open in Preview++.
    @objc func openFilesService(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error errorString: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = Self.extractSupportedServiceURLs(from: pasteboard)
        guard !urls.isEmpty else {
            errorString.pointee = "No supported PDF, Markdown, or RTF files were provided."
            return
        }
        Self.didHandleExternalOpen = true
        if let coordinator = Self.coordinator {
            coordinator.openFilesFromFinder(urls)
        } else {
            Self.pendingServiceURLs.append(contentsOf: urls)
        }
    }

    private static func extractSupportedServiceURLs(from pasteboard: NSPasteboard) -> [URL] {
        var collected: [URL] = []
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true
        ]) as? [URL] {
            collected.append(contentsOf: urls)
        }
        let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        if let paths = pasteboard.propertyList(forType: filenamesType) as? [String] {
            for path in paths {
                collected.append(URL(fileURLWithPath: path))
            }
        }
        var seen = Set<String>()
        return collected.compactMap { url in
            let std = url.standardizedFileURL
            let kind = DocumentKind.detect(for: std)
            guard kind == .pdf || kind == .markdown || kind == .rtf else { return nil }
            guard seen.insert(std.path).inserted else { return nil }
            return std
        }
    }
}

@main
struct PreviewPlusPlusApp: App {
    @NSApplicationDelegateAdaptor(PreviewAppDelegate.self) private var appDelegate
    private let coordinator: AppCoordinator

    init() {
        // Tooltips, such as a tab's full name, show after one second of hovering. AppKit reads this only once,
        // when the first tooltip is made, so it has to be set before any window exists.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 1000])
        let coord = AppCoordinator()
        self.coordinator = coord
        PreviewAppDelegate.attachCoordinator(coord)
    }

    var body: some Scene {
        Settings {
            PreferencesSettingsView().environment(coordinator)
        }
        .windowResizability(.contentMinSize)
        .commands {
            PreviewCommands(coordinator: coordinator)
        }
    }
}

enum HomebrewUpdateService {
    static let automaticUpdatesEnabledKey = "automaticHomebrewUpdatesEnabled"
    static let pendingUpdateKey = "homebrewUpdatePending"

    private static let lastCheckKey = "homebrewUpdateLastCheck"
    private static let checkInterval: TimeInterval = 24 * 60 * 60
    private static let caskToken = "cptchangotra/tap/previewplusplus"

    private struct OutdatedResponse: Decodable {
        let casks: [OutdatedCask]
    }

    private struct OutdatedCask: Decodable {
        let name: String
    }

    private struct BrewCommandResult {
        let status: Int32
        let output: Data
    }

    static func checkForUpdates(force: Bool = false) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: automaticUpdatesEnabledKey) as? Bool ?? true else { return }

        let now = Date()
        let hasPendingUpdate = defaults.bool(forKey: pendingUpdateKey)
        let lastCheck = defaults.object(forKey: lastCheckKey) as? Date ?? .distantPast
        guard force || hasPendingUpdate || now.timeIntervalSince(lastCheck) >= checkInterval else { return }
        guard let brewURL = brewExecutableURL() else { return }

        Task.detached(priority: .utility) {
            do {
                UserDefaults.standard.set(try findUpdate(with: brewURL), forKey: pendingUpdateKey)
                // A check that failed, or was cut short by quitting, is repeated at the next launch.
                UserDefaults.standard.set(Date(), forKey: lastCheckKey)
            } catch {
                NSLog("Preview++ automatic update check failed: %@", String(describing: error))
            }
        }
    }

    static func findUpdate(with brewURL: URL) throws -> Bool {
        let installed = try runBrew(brewURL, arguments: ["list", "--cask", "--versions", "previewplusplus"])
        guard installed.status == 0 else {
            let details = String(data: installed.output, encoding: .utf8) ?? ""
            if details.localizedCaseInsensitiveContains("not installed")
                || details.localizedCaseInsensitiveContains("no such keg") {
                return false
            }
            throw HomebrewUpdateError.commandFailed(installed.status, details)
        }

        // Homebrew refreshes the tap first and reports that on stderr, which must stay out of the JSON.
        let outdated = try runBrew(brewURL, arguments: ["outdated", "--json", "--cask", caskToken], capturesErrors: false)
        // Asked about one cask, it ends with 1 when there is an update, as it does after an error.
        guard outdated.status == 0 || (try? hasOutdatedCask(in: outdated.output)) == true else {
            throw HomebrewUpdateError.commandFailed(outdated.status, String(data: outdated.output, encoding: .utf8) ?? "")
        }
        return try hasOutdatedCask(in: outdated.output)
    }

    static func installPendingUpdateOnQuit() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: automaticUpdatesEnabledKey) as? Bool ?? true,
              defaults.bool(forKey: pendingUpdateKey) else {
            return
        }
        guard let brewURL = brewExecutableURL() else {
            NSLog("Preview++ has a pending Homebrew update, but Homebrew could not be found.")
            return
        }

        let process = Process()
        process.executableURL = brewURL
        process.arguments = ["upgrade", "--cask", caskToken]
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
            NSLog("Preview++ is installing its pending Homebrew cask update.")
        } catch {
            NSLog("Preview++ could not start its Homebrew update: %@", String(describing: error))
        }
    }

    static func hasOutdatedCask(in data: Data) throws -> Bool {
        let response = try JSONDecoder().decode(OutdatedResponse.self, from: data)
        return !response.casks.isEmpty
    }

    private static func runBrew(_ brewURL: URL, arguments: [String], capturesErrors: Bool = true) throws -> BrewCommandResult {
        let process = Process()
        let output = Pipe()
        process.executableURL = brewURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        if capturesErrors { process.standardError = output }
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return BrewCommandResult(status: process.terminationStatus, output: data)
    }

    private static func brewExecutableURL() -> URL? {
        [
            "/opt/homebrew/bin/brew",
            "/usr/local/bin/brew"
        ]
        .map { URL(fileURLWithPath: $0) }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private enum HomebrewUpdateError: LocalizedError {
        case commandFailed(Int32, String)

        var errorDescription: String? {
            switch self {
            case let .commandFailed(status, details):
                "brew exited with status \(status): \(details)"
            }
        }
    }
}
