import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public struct ShellResult: Equatable, Sendable {
    public var stdout: String
    public var timedOut: Bool
    public var terminationStatus: Int32

    public init(stdout: String, timedOut: Bool, terminationStatus: Int32) {
        self.stdout = stdout
        self.timedOut = timedOut
        self.terminationStatus = terminationStatus
    }
}

public protocol ShellRunning: AnyObject {
    func run(command: String, shell: String, timeoutMs: Int) -> ShellResult
}

/// Runs `shell -c command`, kills the process when `timeoutMs` elapses, and caps captured
/// stdout so a noisy command cannot grow memory without bound.
public final class ProcessShellRunner: ShellRunning {
    public static let maxStdoutBytes = 1_048_576

    public init() {}

    public func run(command: String, shell: String, timeoutMs: Int) -> ShellResult {
        guard let executable = Self.resolveShell(shell) else {
            return ShellResult(stdout: "", timedOut: false, terminationStatus: -1)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-c", command]
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = Self.augmentedPath(environment["PATH"])
        process.environment = environment

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let status = StatusBox()
        let exited = DispatchSemaphore(value: 0)
        // Installed before `run` so a command that exits immediately is still observed.
        // `kill(pid, 0)` stays true for a zombie, which used to burn the whole timeout
        // after `sh` had already exited and left a background grandchild.
        process.terminationHandler = { finished in
            status.set(finished.terminationStatus)
            exited.signal()
        }

        do {
            try process.run()
        } catch {
            return ShellResult(stdout: "", timedOut: false, terminationStatus: -1)
        }

        let pid = pid_t(process.processIdentifier)
        // Best effort. POSIX forbids setpgid from the parent after the child has
        // exec'd, which `Process` already has. When it fails, `signalTree` kills
        // the recorded children instead of the caller's process group.
        _ = setpgid(pid, pid)

        let stdoutFD = stdoutPipe.fileHandleForReading.fileDescriptor
        let stderrFD = stderrPipe.fileHandleForReading.fileDescriptor
        Self.setNonBlocking(stdoutFD)
        Self.setNonBlocking(stderrFD)

        let seconds = Double(max(0, timeoutMs)) / 1000.0
        let deadline = Date().addingTimeInterval(seconds)
        var timedOut = false
        var didExit = false
        var stdoutEOF = false
        var stderrEOF = false
        var stdoutData = Data()

        while !didExit {
            let stdoutBusy = Self.drain(stdoutFD, into: &stdoutData, limit: Self.maxStdoutBytes, eof: &stdoutEOF)
            let stderrBusy = Self.drainDiscard(stderrFD, eof: &stderrEOF)
            if stdoutBusy || stderrBusy {
                continue
            }
            let slice: DispatchTime = timeoutMs <= 0 ? .now() : .now() + 0.01
            if exited.wait(timeout: slice) == .success {
                didExit = true
                break
            }
            // Foundation notices exit via a socket the child inherits. A background
            // grandchild keeps that socket open, so `terminationHandler` does not run
            // and `isRunning` stays true even after `sh` is a zombie. `waitpid` sees it.
            if let code = Self.reapIfExited(pid) {
                status.set(code)
                didExit = true
                break
            }
            if Date() >= deadline {
                timedOut = true
                Self.signalTree(pid, SIGTERM)
                if exited.wait(timeout: .now() + 0.2) == .timedOut, Self.reapIfExited(pid) == nil {
                    Self.signalTree(pid, SIGKILL)
                    _ = exited.wait(timeout: .now() + 0.3)
                    if let code = Self.reapIfExited(pid) {
                        status.set(code)
                    }
                }
                didExit = true
                break
            }
        }

        // The CFSocket callback holds an unretained pointer at `process`. Keep the
        // object alive until Foundation observes the inherited socket close, which
        // can be after a background grandchild exits.
        if process.isRunning {
            DispatchQueue.global(qos: .utility).async { [process] in
                while process.isRunning {
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
        }

        // A background grandchild can hold the pipe open after `sh` exits.
        // Drain what is already buffered, then close our read ends so we return
        // instead of waiting for that grandchild.
        let grace = Date().addingTimeInterval(0.05)
        while Date() < grace && !stdoutEOF {
            _ = Self.drain(stdoutFD, into: &stdoutData, limit: Self.maxStdoutBytes, eof: &stdoutEOF)
            _ = Self.drainDiscard(stderrFD, eof: &stderrEOF)
            if stdoutEOF {
                break
            }
            usleep(2_000)
        }
        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()

        let text = String(data: stdoutData, encoding: .utf8) ?? ""
        return ShellResult(
            stdout: text,
            timedOut: timedOut,
            terminationStatus: didExit ? status.get() : -1
        )
    }

    /// `sh` and `bash` in Espanso configs are names, not paths. A relative value
    /// is resolved against the usual locations and then `PATH`.
    static func resolveShell(_ shell: String) -> String? {
        let trimmed = shell.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("/") {
            return FileManager.default.isExecutableFile(atPath: trimmed) ? trimmed : nil
        }
        let candidates = [
            "/bin/\(trimmed)",
            "/usr/bin/\(trimmed)",
            "/usr/local/bin/\(trimmed)",
            "/opt/homebrew/bin/\(trimmed)",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for directory in pathEnv.split(separator: ":") where !directory.isEmpty {
            let path = "\(directory)/\(trimmed)"
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    /// Finder-launched apps see a minimal PATH. Prepend the Homebrew locations
    /// so a shell variable can call tools installed there.
    static func augmentedPath(_ existing: String?) -> String {
        let prefixes = ["/opt/homebrew/bin", "/usr/local/bin"]
        var parts = (existing ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            .split(separator: ":")
            .map(String.init)
            .filter { !$0.isEmpty }
        for prefix in prefixes.reversed() where !parts.contains(prefix) {
            parts.insert(prefix, at: 0)
        }
        return parts.joined(separator: ":")
    }

    /// `nil` while the process is still running. `-1` if it was already reaped.
    private static func reapIfExited(_ pid: pid_t) -> Int32? {
        var raw: Int32 = 0
        let result = waitpid(pid, &raw, WNOHANG)
        if result == pid {
            return decodedExit(raw)
        }
        if result < 0 && errno == ECHILD {
            return -1
        }
        return nil
    }

    private static func decodedExit(_ status: Int32) -> Int32 {
        if status & 0x7f == 0 {
            return (status >> 8) & 0xff
        }
        return status & 0x7f
    }

    private static func setNonBlocking(_ fd: Int32) {
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | Int32(O_NONBLOCK))
        }
    }

    @discardableResult
    private static func drain(_ fd: Int32, into storage: inout Data, limit: Int, eof: inout Bool) -> Bool {
        if eof { return false }
        var buffer = [UInt8](repeating: 0, count: 8192)
        var readAny = false
        while true {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return read(fd, base, raw.count)
            }
            if count > 0 {
                readAny = true
                let room = limit - storage.count
                if room > 0 {
                    let take = min(room, count)
                    storage.append(contentsOf: buffer.prefix(take))
                }
                continue
            }
            if count == 0 {
                eof = true
                return readAny
            }
            if errno == EINTR {
                continue
            }
            return readAny
        }
    }

    @discardableResult
    private static func drainDiscard(_ fd: Int32, eof: inout Bool) -> Bool {
        if eof { return false }
        var ignored = Data()
        return drain(fd, into: &ignored, limit: 0, eof: &eof)
    }

    /// Signals the child's process group when it is the leader, so `sh -c` grandchildren
    /// die with the shell. Never signals the caller's own group. Both swift-corelibs
    /// `Process` and Apple's `Foundation.Process` spawn children in their own process
    /// group (`pgid == pid`). On Linux, also walk `/proc/<pid>/task/<pid>/children`.
    private static func signalTree(_ pid: pid_t, _ signal: Int32) {
        guard pid > 0 else { return }
        #if os(Linux)
        signalLinuxChildren(pid, signal)
        #endif
        let group = getpgid(pid)
        let mine = getpgrp()
        if group > 0 && group == pid && group != mine {
            kill(-group, signal)
        } else if pid != mine {
            kill(pid, signal)
        }
    }

    #if os(Linux)
    private static func signalLinuxChildren(_ pid: pid_t, _ signal: Int32) {
        let path = "/proc/\(pid)/task/\(pid)/children"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
        for piece in text.split(whereSeparator: { $0.isWhitespace }) {
            guard let child = pid_t(String(piece)), child > 0, child != pid else { continue }
            signalLinuxChildren(child, signal)
            kill(child, signal)
        }
    }
    #endif
}

private final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int32 = -1

    func set(_ status: Int32) {
        lock.lock()
        value = status
        lock.unlock()
    }

    func get() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

public func trimTrailingNewlines(_ text: String) -> String {
    var end = text.endIndex
    while end > text.startIndex {
        let previous = text.index(before: end)
        // `\r\n` is one Character, so compare with `isNewline` rather than `"\n"`.
        if text[previous].isNewline {
            end = previous
        } else {
            break
        }
    }
    return String(text[..<end])
}
