import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

struct SplitTabMenuItems: View {
    let session: WorkspaceSessionController
    let tab: TabState

    var body: some View {
        if let groupID = tab.splitGroupID {
            Button("Swap Left ↔ Right") {
                session.swapOuterSplitPanes(in: groupID)
            }
            Button("Separate Tabs (Unsplit)") {
                session.breakSplitGroup(groupID)
            }
            Button("Close Pane from Split") {
                session.closeSplitPane(tab.id)
            }
        } else if let groupID = session.targetSplitGroupID {
            let members = session.splitTabs(in: groupID)
            if members.count < session.maxVisiblePaneCount {
                Button("Add New Split Pane") {
                    session.addTabToSplitGroup(tab.id, groupID: groupID)
                }
            }
            ForEach(members.indices, id: \.self) { index in
                Button(swapTitle(at: index, paneCount: members.count)) {
                    session.swapSplitPaneTab(atPaneIndex: index, withTabID: tab.id)
                }
            }
            if session.activeTab?.splitGroupID == nil, session.activeTab?.id != tab.id,
               session.maxVisiblePaneCount >= 2 {
                Button("Open in New Split Group") {
                    session.splitFocusedPane(withTabID: tab.id)
                }
            }
        } else if session.activeTab?.id != tab.id, session.maxVisiblePaneCount >= 2 {
            Button("Open in Split Pane", systemImage: "rectangle.split.2x1") {
                session.splitFocusedPane(withTabID: tab.id)
            }
        }
    }

    private func swapTitle(at index: Int, paneCount: Int) -> String {
        if index == 0 { return "Swap Left Pane" }
        if index == paneCount - 1 { return "Swap Right Pane" }
        return "Swap Pane \(index + 1)"
    }
}
