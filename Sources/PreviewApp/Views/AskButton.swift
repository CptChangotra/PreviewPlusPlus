import PreviewAI
import SwiftUI

/// Copies the document or chapter, with the selection, and opens the chosen chat site. The first click asks which one.
struct AskButton: View {
    @Environment(AppCoordinator.self) private var coordinator
    let session: WorkspaceSessionController

    @State private var isChoosing = false

    var body: some View {
        let blocked = session.askBlockedReason
        let provider = coordinator.askProvider
        let label = provider.map { "Ask \($0.displayName)" } ?? "Ask"
        Button {
            if session.isReadingForAsk {
                session.cancelAsk()
            } else if let provider {
                session.ask(provider)
            } else {
                isChoosing = true
            }
        } label: {
            Group {
                if session.isReadingForAsk {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "questionmark.bubble")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.8))
                }
            }
            .frame(width: 28, height: 24)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(blocked != nil)
        .opacity(blocked == nil ? 1 : 0.4)
        .accessibilityLabel(session.isReadingForAsk ? "Cancel Reading This Document" : label)
        .hoverLabel(
            session.isReadingForAsk ? "Reading the text…" : label,
            detail: blocked ?? (session.isReadingForAsk
                ? "Click to cancel"
                : "Copies \(partName) and your selection, then opens the site")
        )
        .popover(isPresented: $isChoosing, arrowEdge: .bottom) { chooser }
        // Focus Mode's strip holds this button, so it stays while the chooser is open.
        .onChange(of: isChoosing) { session.focusBar.setHovering(isChoosing, over: "ask") }
        .onDisappear { session.focusBar.setHovering(false, over: "ask") }
        .onChange(of: session.askTarget) { session.cancelAsk() }
    }

    private var partName: String {
        switch session.activeTab?.kind {
        case .pdf: "this PDF (or chapter, if it is long)"
        case .epub: "this chapter"
        case .image: "the text in this image"
        default: "this file"
        }
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Where do you want to ask?").font(.headline)
            HStack {
                ForEach(AskProvider.allCases) { provider in
                    Button {
                        isChoosing = false
                        coordinator.chooseAskProvider(provider)
                        session.ask(provider)
                    } label: {
                        Text(provider.displayName).frame(maxWidth: .infinity)
                    }
                }
            }
            .controlSize(.large)
            Text("Preview++ copies the text. Nothing is sent until you paste it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 320)
    }
}
