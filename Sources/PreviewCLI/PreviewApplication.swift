import AppKit
import Foundation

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

enum PreviewApplication {
    static let bundleID = "com.previewplusplus.app"

    static var runningInstance: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    static func launchOrActivate() throws {
        if let running = runningInstance {
            running.activate()
            return
        }

        let arguments = findPreviewAppURL().map { [$0.path] } ?? ["-a", "Preview++"]
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
    }
}
