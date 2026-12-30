import PreviewCore
import SwiftUI

/// The running recording, or the transcript being written. Shown in every window, so Stop is always at hand.
struct RecordingBar: View {
    let coordinator: AppCoordinator

    private var recorder: NoteRecorder { coordinator.recorder }

    var body: some View {
        if let recording = recorder.recording {
            HStack(spacing: 10) {
                Circle()
                    .fill(recording.isPaused ? Color.secondary : .red)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(RecordingTranscript.time(recording.duration(at: context.date)))
                        .monospacedDigit()
                        .accessibilityLabel(recording.isPaused ? "Recording paused" : "Recording")
                }
                languageMenu
                Button(recording.isPaused ? "Resume" : "Pause", systemImage: recording.isPaused ? "play.fill" : "pause.fill") {
                    recorder.togglePause()
                }
                .labelStyle(.iconOnly)
                .help(recording.isPaused ? "Resume" : "Pause")
                Button("Stop", systemImage: "stop.fill") { recorder.stop() }
                    .foregroundStyle(.red)
                    .help("Stop and add to the note (⌃⌘R)")
            }
            .modifier(BarStyle())
        }
        if let stage = recorder.transcription {
            HStack(spacing: 8) {
                switch stage {
                case .preparingLanguage:
                    ProgressView().controlSize(.small)
                    Text("Preparing \(NoteRecorder.name(of: recorder.language))…")
                case .transcribing(let done):
                    ProgressView(value: done).progressViewStyle(.linear).frame(width: 96)
                    Text("Writing transcript…")
                }
                Button("Cancel Transcript", systemImage: "xmark") { recorder.cancelTranscription() }
                    .labelStyle(.iconOnly)
                    .help("Cancel the transcript. The recording stays.")
            }
            .modifier(BarStyle())
        }
    }

    private var languageMenu: some View {
        let settings = coordinator.appSettings
        let isOn = settings.isAIEnabled && settings.transcriptLanguage != AppSettings.noTranscript
        return Menu {
            TranscriptLanguagePicker(coordinator: coordinator).pickerStyle(.inline)
        } label: {
            Text(isOn ? NoteRecorder.name(of: recorder.language) : "No transcript")
        }
        .menuStyle(.button)
        .controlSize(.small)
        .fixedSize()
        .help("The language being spoken. The transcript is made on this Mac.")
    }

    private struct BarStyle: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(.caption.weight(.medium))
                .buttonStyle(.borderless)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .glassEffect(.regular, in: Capsule())
                .overlay(Capsule().strokeBorder(AppSurfaceColors.islandBorderStroke, lineWidth: 1))
                .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
        }
    }
}

/// Choosing a language also turns AI features on, which transcripts need.
struct TranscriptLanguagePicker: View {
    let coordinator: AppCoordinator

    var body: some View {
        Picker("Transcript of recordings", selection: Binding(
            get: { coordinator.appSettings.isAIEnabled ? coordinator.appSettings.transcriptLanguage : AppSettings.noTranscript },
            set: { language in
                coordinator.updateAppSettings {
                    $0.transcriptLanguage = language
                    if language != AppSettings.noTranscript { $0.isAIEnabled = true }
                }
            }
        )) {
            Text("No Transcript").tag(AppSettings.noTranscript)
            Text("Language of This Mac").tag("")
            ForEach(coordinator.recorder.languages, id: \.identifier) { language in
                Text(NoteRecorder.name(of: language)).tag(language.identifier)
            }
        }
        .task { await coordinator.recorder.loadLanguages() }
    }
}
