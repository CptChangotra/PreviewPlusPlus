import SwiftUI

/// The tour's card. It floats over the window so every step is tried on the real app.
/// The glass pane stays put and changes size while the steps slide through it.
struct TutorialCardView: View {
    let session: WorkspaceSessionController
    let step: TutorialStep

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        let pane = VStack(alignment: .leading, spacing: 12) {
            ProgressView(value: Double(step.rawValue), total: Double(TutorialStep.finish.rawValue))
                .controlSize(.small)
                .accessibilityLabel("Tour progress")
            TutorialStepView(session: session, step: step)
                .id(step)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)))
        }
        .padding(18)
        .frame(width: 440, alignment: .leading)
        .clipShape(shape)

        if reduceTransparency {
            pane
                .background(Color(nsColor: AppSurfaceColors.sidePanelBackground), in: shape)
                .overlay { shape.strokeBorder(AppSurfaceColors.islandBorderStroke).allowsHitTesting(false) }
        } else {
            pane.glassEffect(.regular, in: shape)
        }
    }
}

private struct TutorialStepView: View {
    let session: WorkspaceSessionController
    let step: TutorialStep

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startSignal: String?
    @State private var hasChanged = false
    @State private var isDone = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(step.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if isDone {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                        .symbolEffect(.bounce, options: .nonRepeating, value: isDone)
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                }
            }
            Text(step.instruction)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            // Solid buttons: glass on the glass pane washes out.
            HStack {
                buttons
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.35), value: isDone)
        .onAppear { startSignal = step.signal(in: session) }
        .onChange(of: step.signal(in: session)) { _, signal in
            guard let startSignal else { return }
            // Closing a tab is only half of the reopen step: it is done once the count is back.
            if signal != startSignal { hasChanged = true }
            if step == .reopen ? hasChanged && signal == startSignal : signal != startSignal { isDone = true }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch step {
        case .welcome:
            Button("Skip") { session.endTutorial() }
                .buttonStyle(.bordered)
            Spacer()
            Button("Start Tour") { session.startTutorial() }
                .buttonStyle(.borderedProminent)
        case .finish:
            Button("Remove Practice Workspace") { session.removeTutorialWorkspace() }
                .buttonStyle(.bordered)
            Spacer()
            Button("Keep It") { session.endTutorial() }
                .buttonStyle(.borderedProminent)
        default:
            Button("End Tour") { session.endTutorial() }
                .buttonStyle(.bordered)
            Spacer()
            if step != .sidebar {
                Button("Back") { session.moveTutorial(by: -1) }
                    .buttonStyle(.bordered)
            }
            Button("Next") { session.moveTutorial(by: 1) }
                .buttonStyle(.borderedProminent)
        }
    }
}
