import AppKit
import PreviewCore

extension AppCoordinator {
    /// Saves something the user made, and says so in the window when that fails.
    /// View state such as scroll positions can keep using `try?`: losing it costs nothing.
    @discardableResult
    func saveOrWarn(
        _ failure: String,
        in session: WorkspaceSessionController? = nil,
        _ save: () throws -> Void
    ) -> Bool {
        do {
            try save()
            return true
        } catch {
            (session ?? activeSession)?.showStatus("\(failure) \(error.localizedDescription)", duration: 6)
            return false
        }
    }

    /// Returns `false` when the user would rather quit than work without their saved library.
    func confirmContinuingWithoutLibrary() -> Bool {
        guard let alert = libraryUnavailableAlert() else { return true }
        return alert.runModal() != .alertFirstButtonReturn
    }

    func libraryUnavailableAlert() -> NSAlert? {
        guard let libraryError else { return nil }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Preview++ could not open your library"
        alert.informativeText = """
        Your files are safe. But your workspaces, groups, signatures and book highlights are unavailable, \
        and changes to them will be gone when you quit.

        Quit and open Preview++ again. If this keeps happening, check that your disk is not full.

        \(libraryError.localizedDescription)
        """
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Continue Without Library")
        return alert
    }
}
