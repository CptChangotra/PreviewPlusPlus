import PreviewCore
import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceMenuPillView: View {
    @Environment(AppCoordinator.self) var coordinator
    @Bindable var session: WorkspaceSessionController
    var isCompact: Bool = false

    var body: some View {
        let wsNumber = session.isTemporaryWindow ? nil : coordinator.workspaceNumber(for: session.workspace.id)
        let pillColor = session.headerColor.swiftUIColor

        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                session.isWorkspaceSwitcherPresented.toggle()
            }
        } label: {
            HStack(alignment: .center, spacing: 5) {
                if let group = session.activeGroup {
                    if !group.isIndependent && !isCompact {
                        if let wsNumber {
                            Text("\(wsNumber)")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Text(session.workspace.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Text(">>")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "t.square")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 14, height: 14, alignment: .center)
                    Text(group.name)
                        .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    if session.isTemporaryWindow {
                        Text("🪟")
                            .font(.system(size: 11))
                    } else if let wsNumber {
                        Text("\(wsNumber)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(pillColor.opacity(0.28), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    } else {
                        Text("📚")
                            .font(.system(size: 11))
                    }
                    Text(session.workspace.name)
                        .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, isCompact ? 8 : 10)
            .padding(.vertical, 4)
            .background(
                pillColor.opacity(0.20),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(pillColor.opacity(0.85), lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !isCompact, vertical: true)
        .accessibilityLabel("Workspace: \(session.activeGroup?.name ?? session.workspace.name)")
        .help("Switch Workspace, Group, Folder, or Color")
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named("workspaceWindow"))
        } action: { newFrame in
            session.workspacePillFrame = newFrame
        }
    }
}
