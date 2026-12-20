import XCTest
import PDFKit
import PreviewCore
@testable import PreviewApp

@MainActor
final class OnboardingTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var folder: URL!

    override func setUp() async throws {
        suiteName = "OnboardingTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        folder = FileManager.default.temporaryDirectory.appending(path: suiteName, directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeCoordinator() throws -> AppCoordinator {
        let coordinator = AppCoordinator(store: try WorkspaceStore(inMemory: true))
        coordinator.isOnboardingPending = true
        return coordinator
    }

    func testStaysPendingOnANewLibraryUntilFinished() {
        let state = OnboardingState(defaults: defaults)
        state.noteLaunch(isNewLibrary: false)
        XCTAssertFalse(state.isPending)
        state.noteLaunch(isNewLibrary: true)
        state.noteLaunch(isNewLibrary: false)
        XCTAssertTrue(state.isPending)
        state.finish()
        XCTAssertFalse(state.isPending)
    }

    func testFirstRunOffersTheTourInsteadOfTheWorkspaceCountdown() throws {
        let coordinator = try makeCoordinator()
        let session = coordinator.session(for: coordinator.createStartupWindowID())
        XCTAssertEqual(session.tutorialStep, .welcome)
        XCTAssertFalse(session.isWorkspaceAutoOpenActive)

        session.endTutorial()
        let next = coordinator.session(for: coordinator.createStartupWindowID())
        XCTAssertNil(next.tutorialStep)
        XCTAssertTrue(next.isWorkspaceAutoOpenActive)
        next.cancelWorkspaceAutoOpen()
    }

    func testWindowOpenedForAFileIsNotInterrupted() throws {
        let coordinator = try makeCoordinator()
        let session = coordinator.session(for: coordinator.createTemporaryWindowID())
        XCTAssertNil(session.tutorialStep)
        XCTAssertTrue(coordinator.isOnboardingPending)
    }

    func testStartingTheTourMakesOnePracticeWorkspaceWithTheSampleFiles() throws {
        let coordinator = try makeCoordinator()
        let session = coordinator.session(for: coordinator.createStartupWindowID())
        session.startTutorial(in: folder)

        XCTAssertEqual(session.tutorialStep, .sidebar)
        XCTAssertEqual(session.workspace.name, "Practice")
        XCTAssertEqual(session.tabs.map(\.fileURL.lastPathComponent), [TutorialFiles.pdfName, TutorialFiles.notesName])
        XCTAssertEqual(session.activeTab?.fileURL.lastPathComponent, TutorialFiles.pdfName)
        let pdf = try XCTUnwrap(PDFDocument(url: folder.appending(path: TutorialFiles.pdfName)))
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertTrue(try XCTUnwrap(pdf.string).contains("Retrieval practice"))

        let notes = folder.appending(path: TutorialFiles.notesName)
        try "kept".write(to: notes, atomically: true, encoding: .utf8)
        session.startTutorial(in: folder)
        XCTAssertEqual(try String(contentsOf: notes, encoding: .utf8), "kept")
        XCTAssertEqual(coordinator.workspaces.filter { $0.name == "Practice" }.count, 1)
        XCTAssertEqual(session.tabs.count, 2)

        session.removeTutorialWorkspace()
        XCTAssertFalse(coordinator.workspaces.contains { $0.name == "Practice" })
        XCTAssertNil(session.tutorialStep)
    }

    func testStepSignalsChangeWithTheirShortcuts() throws {
        let coordinator = try makeCoordinator()
        let session = coordinator.session(for: coordinator.createStartupWindowID())
        session.startTutorial(in: folder)

        for (step, action) in [
            (TutorialStep.sidebar, { session.toggleLeftSidebar() }),
            (.tools, { session.toggleRightInspector() }),
            (.split, { session.splitFocusedPane() })
        ] {
            let before = step.signal(in: session)
            action()
            XCTAssertNotEqual(step.signal(in: session), before, "\(step)")
        }
    }
}
