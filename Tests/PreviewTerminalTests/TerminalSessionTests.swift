import AppKit
import XCTest
@testable import PreviewTerminal

/// Runs the real login shell.
@MainActor
final class TerminalSessionTests: XCTestCase {
    private func wait(_ seconds: Double = 10, until done: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline { try? await Task.sleep(for: .milliseconds(30)) }
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("term \(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testShellStartsInTheFolderAtTheRightSizeWithTheToolOnItsPath() async throws {
        let folder = try makeFolder(), tools = try makeFolder()
        let tool = tools.appendingPathComponent("ppp-test-tool")
        try "#!/bin/sh\necho tool-works\n".write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let session = TerminalSession(directory: folder, toolDirectory: tools, columns: 91, rows: 27)
        defer { session.terminate() }
        XCTAssertNil(session.failure)
        session.send("stty size > out; pwd >> out; tty >> out; ppp-test-tool >> out; echo $TERM $COLORTERM >> out; touch done\n")
        let done = folder.appendingPathComponent("done")
        await wait { FileManager.default.fileExists(atPath: done.path) }
        let output = try String(contentsOf: folder.appendingPathComponent("out"), encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(output.first, "27 91")
        XCTAssertEqual(output.dropFirst().first.map { URL(fileURLWithPath: $0).lastPathComponent }, folder.lastPathComponent)
        XCTAssertTrue(output.contains { $0.hasPrefix("/dev/tty") })
        XCTAssertTrue(output.contains("tool-works"))
        XCTAssertTrue(output.contains("xterm-256color truecolor"))
    }

    func testControlCStopsACommandAndExitEndsTheSession() async throws {
        let session = TerminalSession(directory: try makeFolder())
        defer { session.terminate() }
        var exited = false
        session.onExit = { exited = true }
        session.send("sleep 60\n")
        await wait { session.runningCommand == "sleep" }
        XCTAssertEqual(session.runningCommand, "sleep", session.visibleText)
        session.send([3])
        await wait { session.runningCommand == nil }
        XCTAssertNil(session.runningCommand)
        session.send("exit\n")
        await wait { exited }
        XCTAssertTrue(exited, session.visibleText)
        XCTAssertFalse(session.isRunning)
    }

    func testClosingStopsWhatIsRunning() async throws {
        let folder = try makeFolder()
        let session = TerminalSession(directory: folder)
        session.send("sh -c 'echo $$ > pid; exec sleep 300'\n")
        let file = folder.appendingPathComponent("pid")
        await wait { (try? String(contentsOf: file, encoding: .utf8))?.isEmpty == false && session.runningCommand == "sleep" }
        let pid = try XCTUnwrap(pid_t(String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        session.terminate()
        await wait { kill(pid, 0) != 0 }
        XCTAssertNotEqual(kill(pid, 0), 0)
    }

    func testMissingFolderIsReported() {
        let session = TerminalSession(directory: URL(fileURLWithPath: "/no/such/folder"))
        XCTAssertNotNil(session.failure)
        XCTAssertFalse(session.isRunning)
    }

    func testLotsOfOutputArrivesWhole() async throws {
        let session = TerminalSession(directory: try makeFolder())
        defer { session.terminate() }
        let start = Date()
        session.send("seq 1 200000; echo fin''ished\n")
        await wait(30) { session.visibleText.contains("finished") }
        XCTAssertTrue(session.visibleText.contains("200000\nfinished"))
        print("OUTPUT seconds", Date().timeIntervalSince(start))
    }

    func testViewSizesTheGridAndTypes() async throws {
        let folder = try makeFolder()
        let session = TerminalSession(directory: folder)
        defer { session.terminate() }
        let view = TerminalView(session: session)
        view.setFrameSize(NSSize(width: 700, height: 300))
        let size = session.read { ($0.columns, $0.rows) }
        XCTAssertGreaterThan(size.0, 80)
        XCTAssertGreaterThan(size.1, 12)
        view.insertText("touch typed\r", replacementRange: NSRange(location: NSNotFound, length: 0))
        let typed = folder.appendingPathComponent("typed")
        await wait { FileManager.default.fileExists(atPath: typed.path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: typed.path))
    }
}
