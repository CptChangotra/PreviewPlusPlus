import AppKit
import PreviewCore
import SwiftUI

final class PreviewAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct PreviewPlusPlusApp: App {
    @NSApplicationDelegateAdaptor(PreviewAppDelegate.self) private var appDelegate
    @State private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup(for: UUID.self) { $workspaceID in
            let session = coordinator.session(for: workspaceID)
            WorkspaceWindowView(session: session)
                .environment(coordinator)
                .frame(minWidth: 860, minHeight: 560)
                .onAppear {
                    coordinator.markWorkspaceActive(workspaceID)
                }
        } defaultValue: {
            coordinator.defaultWorkspaceID
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            PreviewCommands(coordinator: coordinator)
        }
    }
}

struct PreviewCommands: Commands {
    let coordinator: AppCoordinator
    @FocusedValue(\.activeWorkspaceSession) private var focusedSession

    private var activeSession: WorkspaceSessionController? {
        focusedSession ?? coordinator.activeSession
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Document (.md or .pdf)…") {
                activeSession?.presentNewDocumentPopup()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("Open File…") {
                activeSession?.openFilePanel()
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Select Workspace Vault…") {
                activeSession?.openFolderPanel()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                activeSession?.saveActiveDocument()
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(activeSession?.activeTab == nil)

            Button("Close Tab") {
                if let tabID = activeSession?.activeTab?.id {
                    activeSession?.closeTab(tabID)
                }
            }
            .keyboardShortcut("w", modifiers: .command)
            .disabled(activeSession?.activeTab == nil)
        }

        CommandGroup(after: .sidebar) {
            Button("Toggle Folder Pane") {
                activeSession?.toggleLeftSidebar()
            }
            .keyboardShortcut("b", modifiers: .command)

            Button("Toggle Tools Inspector") {
                activeSession?.toggleRightInspector()
            }
            .keyboardShortcut("b", modifiers: [.command, .option])

            Divider()

            Button("Split Pane") {
                activeSession?.splitFocusedPane()
            }
            .keyboardShortcut("\\", modifiers: .command)
            .disabled(activeSession?.tabs.isEmpty ?? true)

            Button("Close Split Pane") {
                if let focused = activeSession?.uiState.focusedPaneID {
                    activeSession?.closeSplitPane(focused)
                }
            }
            .keyboardShortcut("\\", modifiers: [.command, .shift])
            .disabled((activeSession?.panes.count ?? 0) <= 1)
        }

        CommandMenu("Preview++") {
            Button(coordinator.appSettings.isAIEnabled ? "Disable All AI Features" : "Enable AI Features") {
                coordinator.toggleAIEnabled()
            }
        }
    }
}
