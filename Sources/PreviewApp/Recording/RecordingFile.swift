import AppKit
import AVFoundation

/// A recording that is not in its note yet, kept in Application Support until it is.
///
/// It is written as ADTS, sound in small pieces that each stand alone. An `.m4a` only becomes playable when it is
/// closed, so a crash or an empty battery would lose the whole lecture. `finished()` makes the `.m4a` at the end.
struct RecordingFile: Sendable {
    /// Where the recording goes, also after a crash.
    struct Destination: Codable, Sendable {
        var note: URL
        /// The workspace the note was open in. Nil for one in a Solo window.
        var root: URL?
        var app = ProcessInfo.processInfo.processIdentifier
    }

    static let standardFolder = URL.applicationSupportDirectory.appending(path: "PreviewPlusPlus/Recordings", directoryHint: .isDirectory)

    let sound: URL
    let destination: Destination
    private var info: URL { sound.deletingPathExtension().appendingPathExtension("json") }
    private var converted: URL { sound.deletingPathExtension().appendingPathExtension("m4a") }

    private init(sound: URL, destination: Destination) {
        self.sound = sound
        self.destination = destination
    }

    static func create(for destination: Destination, in folder: URL, date: Date = Date()) throws -> RecordingFile {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let file = RecordingFile(
            sound: folder.appendingPathComponent("Recording \(format.string(from: date)).aac"), destination: destination
        )
        try JSONEncoder().encode(destination).write(to: file.info, options: .atomic)
        return file
    }

    /// What a crash left behind. A recording that another running copy of the app is making stays untouched.
    @MainActor
    static func leftovers(in folder: URL) -> [RecordingFile] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { info in
            guard let data = try? Data(contentsOf: info),
                  let destination = try? JSONDecoder().decode(Destination.self, from: data) else { return nil }
            let owner = NSRunningApplication(processIdentifier: destination.app)
            guard owner == nil || owner?.bundleIdentifier != Bundle.main.bundleIdentifier
                    || destination.app == ProcessInfo.processInfo.processIdentifier else { return nil }
            return RecordingFile(sound: info.deletingPathExtension().appendingPathExtension("aac"), destination: destination)
        }.sorted { $0.sound.path < $1.sound.path }
    }

    /// The recording as it goes into the workspace. Nil when nothing was recorded.
    func finished() async -> URL? {
        let size = (try? FileManager.default.attributesOfItem(atPath: sound.path)[.size] as? Int) ?? 0
        guard size > 0 else { return nil }
        try? FileManager.default.removeItem(at: converted)
        let asset = AVURLAsset(url: sound)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              (try? await export.export(to: converted, as: .m4a)) != nil else { return sound }
        return converted
    }

    func remove() {
        for file in [sound, info, converted] { try? FileManager.default.removeItem(at: file) }
    }
}

/// The microphone. Tests use their own.
@MainActor
protocol SoundCapture: AnyObject {
    /// Called when it ends by itself, for example because the disk is full.
    var onEnd: (() -> Void)? { get set }
    func pause()
    func resume() -> Bool
    func stop()
}

@MainActor
final class MicrophoneCapture: NSObject, SoundCapture, AVAudioRecorderDelegate {
    var onEnd: (() -> Void)?
    private let recorder: AVAudioRecorder

    init(writingTo file: URL) throws {
        // Speech needs no more than this: a 90-minute lecture is about 45 MB.
        recorder = try AVAudioRecorder(url: file, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVAudioFileTypeKey: kAudioFileAAC_ADTSType,
            AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000
        ])
        super.init()
        recorder.delegate = self
        guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
    }

    func pause() { recorder.pause() }
    func resume() -> Bool { recorder.record() }
    func stop() { recorder.stop() }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in self.onEnd?() }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        Task { @MainActor in self.onEnd?() }
    }

    static func askPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
}
