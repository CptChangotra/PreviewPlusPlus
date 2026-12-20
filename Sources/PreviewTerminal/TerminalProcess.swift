import Darwin
import Foundation
import Synchronization

/// A login shell running on a pseudo-terminal of its own.
///
/// `Foundation.Process` cannot give a child a controlling terminal, and without one there is no job
/// control: ⌃C, ⌃Z and full-screen programs would not work. So this spawns the shell directly.
final class TerminalProcess: Sendable {
    let pid: pid_t
    private let master: Int32
    private let readQueue = DispatchQueue(label: "preview.terminal.read", qos: .userInitiated)
    private let writeQueue = DispatchQueue(label: "preview.terminal.write", qos: .userInitiated)
    private let isClosed = Mutex(false)
    private let sources = Mutex<(read: DispatchSourceRead, exit: DispatchSourceProcess)?>(nil)

    struct LaunchError: LocalizedError {
        let code: Int32
        var errorDescription: String? { "The shell could not be started: \(String(cString: strerror(code)))." }
    }

    init(
        shell: String, environment: [String: String], directory: String, columns: Int, rows: Int,
        onOutput: @escaping @Sendable (UnsafeRawBufferPointer) -> Void, onExit: @escaping @Sendable () -> Void
    ) throws {
        let master = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC)
        guard master >= 0 else { throw LaunchError(code: errno) }
        guard grantpt(master) == 0, unlockpt(master) == 0, let name = ptsname(master) else {
            let code = errno
            close(master)
            throw LaunchError(code: code)
        }
        let slavePath = String(cString: name)
        // The size only sticks once the other end is open.
        let slave = open(slavePath, O_RDWR | O_NOCTTY | O_CLOEXEC)
        Self.setSize(slave, columns: columns, rows: rows)
        defer { if slave >= 0 { close(slave) } }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, slavePath, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        posix_spawn_file_actions_addchdir(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var signals = sigset_t()
        sigfillset(&signals)
        posix_spawnattr_setsigdefault(&attributes, &signals)
        sigemptyset(&signals)
        posix_spawnattr_setsigmask(&attributes, &signals)
        posix_spawnattr_setflags(&attributes, Int16(
            POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        ))

        // A terminal controls the session whose leader opens it, but the spawn opens it before starting the
        // session. So bash opens it once more and then becomes the user's shell: same process, as a login shell.
        let opener = #"exec <>"$0" >&0 2>&0; exec -a "-${1##*/}" "$1""#
        let arguments = ["/bin/bash", "--noprofile", "--norc", "-c", opener, slavePath, shell]
        var argv = arguments.map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var child: pid_t = 0
        let result = posix_spawn(&child, "/bin/bash", &actions, &attributes, &argv, &envp)
        guard result == 0 else {
            close(master)
            throw LaunchError(code: result)
        }
        pid = child
        self.master = master
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)

        let read = DispatchSource.makeReadSource(fileDescriptor: master, queue: readQueue)
        read.setEventHandler { [master] in
            withUnsafeTemporaryAllocation(byteCount: 65_536, alignment: 1) { buffer in
                let count = Darwin.read(master, buffer.baseAddress, buffer.count)
                if count > 0 {
                    onOutput(UnsafeRawBufferPointer(rebasing: buffer[..<count]))
                } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                    read.cancel()
                }
            }
        }
        // The descriptor may be reused as soon as it is closed, so writes finish first.
        read.setCancelHandler { [writeQueue, master] in writeQueue.async { close(master) } }
        let exit = DispatchSource.makeProcessSource(identifier: child, eventMask: .exit, queue: readQueue)
        exit.setEventHandler {
            var status: Int32 = 0
            waitpid(child, &status, 0)
            exit.cancel()
            onExit()
        }
        sources.withLock { $0 = (read, exit) }
        read.activate()
        exit.activate()
    }

    func write(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        writeQueue.async { [self] in
            var offset = 0
            while offset < bytes.count, !isClosed.withLock({ $0 }) {
                let count = bytes[offset...].withUnsafeBytes { Darwin.write(master, $0.baseAddress, $0.count) }
                if count > 0 {
                    offset += count
                } else if count < 0, errno == EAGAIN || errno == EINTR {
                    var descriptor = pollfd(fd: master, events: Int16(POLLOUT), revents: 0)
                    poll(&descriptor, 1, 200)
                } else {
                    return
                }
            }
        }
    }

    func resize(columns: Int, rows: Int) {
        writeQueue.async { [self] in
            if !isClosed.withLock({ $0 }) { Self.setSize(master, columns: columns, rows: rows) }
        }
    }

    /// The program in front, when it is not the shell itself.
    var foregroundProcess: String? {
        guard !isClosed.withLock({ $0 }) else { return nil }
        let group = tcgetpgrp(master)
        guard group > 0, group != pid else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        guard proc_name(group, &name, UInt32(name.count)) > 0 else { return nil }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Hangs up, as closing a terminal window does: the shell passes it on to whatever it is running.
    func terminate() {
        let wasClosed = isClosed.withLock { closed in
            defer { closed = true }
            return closed
        }
        guard !wasClosed else { return }
        kill(-pid, SIGHUP)
        sources.withLock { $0?.read.cancel() }
    }

    private static func setSize(_ descriptor: Int32, columns: Int, rows: Int) {
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(descriptor, TIOCSWINSZ, &size)
    }
}
