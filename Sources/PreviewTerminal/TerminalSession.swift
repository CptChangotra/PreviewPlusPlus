import AppKit
import Darwin
import Observation
import Synchronization

/// One shell and its screen. It keeps running while the panel is hidden.
@MainActor
@Observable
public final class TerminalSession: Identifiable {
    public nonisolated let id = UUID()
    /// What the running program calls its window, or the shell's name.
    public private(set) var title: String
    public private(set) var isRunning = true
    public private(set) var failure: String?

    @ObservationIgnored public var onExit: (() -> Void)?
    @ObservationIgnored var onUpdate: (() -> Void)?
    @ObservationIgnored private var process: TerminalProcess?
    @ObservationIgnored private var syncDeadline: Task<Void, Never>?
    /// Where the view was scrolled to, kept while another tab is in front.
    @ObservationIgnored var scrollOffset = 0

    private let shellName: String
    private let screen: TerminalScreen

    /// - Parameter directory: where the shell starts: the workspace folder.
    /// - Parameter toolDirectory: added to the end of `PATH`, so `ppp` can be used here even when it is not installed.
    public init(directory: URL, toolDirectory: URL? = nil, columns: Int = 80, rows: Int = 24) {
        let shell = TerminalEnvironment.loginShell
        shellName = (shell as NSString).lastPathComponent
        title = shellName
        let screen = TerminalScreen(columns: columns, rows: rows)
        self.screen = screen
        let notifier = TerminalNotifier()
        do {
            let holder = ProcessHolder()
            process = try TerminalProcess(
                shell: shell,
                environment: TerminalEnvironment.variables(toolDirectory: toolDirectory),
                directory: directory.path, columns: columns, rows: rows,
                onOutput: { bytes in
                    let effects = screen.feed(bytes)
                    if !effects.replies.isEmpty { holder.process.withLock { $0 }?.write(effects.replies) }
                    notifier.outputArrived(bell: effects.bell)
                },
                onExit: { notifier.exited() }
            )
            holder.process.withLock { $0 = process }
        } catch {
            failure = error.localizedDescription
            isRunning = false
        }
        notifier.attach(self)
    }

    private final class ProcessHolder: Sendable {
        let process = Mutex<TerminalProcess?>(nil)
    }

    func read<T>(_ body: (borrowing TerminalEmulator) -> T) -> T { screen.read(body) }

    var modes: TerminalEmulator.Modes { read { $0.modes } }

    public func send(_ text: String) { send(Array(text.utf8)) }
    func send(_ bytes: [UInt8]) { process?.write(bytes) }

    func resize(columns: Int, rows: Int) {
        guard screen.resize(columns: columns, rows: rows) else { return }
        process?.resize(columns: columns, rows: rows)
    }

    func clear() {
        screen.clear()
        onUpdate?()
    }

    func reportColors(foreground: (r: Int, g: Int, b: Int), background: (r: Int, g: Int, b: Int)) {
        screen.reportColors(foreground: foreground, background: background)
    }

    /// The command that closing this terminal would stop, if one is running.
    public var runningCommand: String? { isRunning ? process?.foregroundProcess : nil }

    public var workingDirectory: String? { read { $0.workingDirectory } }

    /// The text on screen now.
    public var visibleText: String { read { $0.screenText } }

    public func terminate() {
        process?.terminate()
        isRunning = false
    }

    isolated deinit { process?.terminate() }

    fileprivate func outputArrived(bell: Bool) {
        let state = read { (title: $0.title, isSynchronizing: $0.isSynchronizing) }
        let name = state.title.isEmpty ? shellName : state.title
        if title != name { title = name }
        if bell { NSSound.beep() }
        if state.isSynchronizing {
            // Wait for the whole frame, but not for long.
            guard syncDeadline == nil else { return }
            syncDeadline = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard let self else { return }
                syncDeadline = nil
                onUpdate?()
            }
        } else {
            onUpdate?()
        }
    }

    fileprivate func exited() {
        guard isRunning else { return }
        isRunning = false
        onExit?()
    }
}

/// The emulator, shared by the thread that reads the shell's output and the main thread that draws it.
final class TerminalScreen: Sendable {
    private let emulator: Mutex<TerminalEmulator>

    init(columns: Int, rows: Int) { emulator = Mutex(TerminalEmulator(columns: columns, rows: rows)) }

    func feed(_ bytes: UnsafeRawBufferPointer) -> (replies: [UInt8], bell: Bool) {
        let copy = Array(bytes)
        return emulator.withLock { state in
            state.feed(copy)
            defer {
                state.replies.removeAll()
                state.bell = false
            }
            return (state.replies, state.bell)
        }
    }

    func read<T>(_ body: (borrowing TerminalEmulator) -> T) -> T {
        var result: T?
        emulator.withLock { result = body($0) }
        return result!
    }

    func resize(columns: Int, rows: Int) -> Bool {
        emulator.withLock {
            guard $0.columns != columns || $0.rows != rows else { return false }
            $0.resize(columns: columns, rows: rows)
            return true
        }
    }

    func clear() { emulator.withLock { $0.clearAll() } }

    func reportColors(foreground: (r: Int, g: Int, b: Int), background: (r: Int, g: Int, b: Int)) {
        emulator.withLock {
            $0.reportedForeground = foreground
            $0.reportedBackground = background
        }
    }
}

/// Carries news from the reading thread to the main actor. Output that arrives faster than the screen
/// refreshes is folded into one update.
private final class TerminalNotifier: Sendable {
    private struct State {
        var isScheduled = false
        var bell = false
        var didExit = false
    }
    private let state = Mutex(State())
    @MainActor private weak var session: TerminalSession?

    @MainActor func attach(_ session: TerminalSession) {
        self.session = session
        deliver()
    }

    func outputArrived(bell: Bool) {
        let schedule = state.withLock { state in
            state.bell = state.bell || bell
            defer { state.isScheduled = true }
            return !state.isScheduled
        }
        guard schedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(8)) { [self] in deliver() }
    }

    func exited() {
        state.withLock { $0.didExit = true }
        DispatchQueue.main.async { [self] in deliver() }
    }

    @MainActor private func deliver() {
        guard let session else { return }
        let news = state.withLock { state in
            defer { state.isScheduled = false; state.bell = false }
            return state
        }
        session.outputArrived(bell: news.bell)
        if news.didExit { session.exited() }
    }
}

enum TerminalEnvironment {
    static var loginShell: String {
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            let path = String(cString: shell)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return "/bin/zsh"
    }

    static func variables(
        toolDirectory: URL?, base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var variables = base.filter { !$0.key.hasPrefix("XPC_") && !$0.key.hasPrefix("__CF") && !$0.key.hasPrefix("DYLD_") }
        for name in ["TERM_SESSION_ID", "SHLVL", "PWD", "OLDPWD", "COLUMNS", "LINES", "NO_COLOR"] { variables[name] = nil }
        variables["TERM"] = "xterm-256color"
        variables["COLORTERM"] = "truecolor"
        variables["TERM_PROGRAM"] = "PreviewPlusPlus"
        variables["TERM_PROGRAM_VERSION"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        variables["SHELL"] = loginShell
        if variables["LANG"] == nil, variables["LC_ALL"] == nil {
            // Apps opened from the Finder have no locale, which would break every accented letter.
            let name = "\(Locale.current.language.languageCode?.identifier ?? "en")_\(Locale.current.region?.identifier ?? "US").UTF-8"
            variables["LANG"] = FileManager.default.fileExists(atPath: "/usr/share/locale/\(name)") ? name : "en_US.UTF-8"
        }
        var path = variables["PATH"] ?? "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        // Last, so a version the user installed wins. macOS's login files keep entries they do not know.
        if let toolDirectory, !path.split(separator: ":").contains(Substring(toolDirectory.path)) { path += ":" + toolDirectory.path }
        variables["PATH"] = path
        return variables
    }
}
