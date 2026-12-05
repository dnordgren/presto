import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public struct ShellResult: Equatable {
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
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-c", command]
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return ShellResult(stdout: "", timedOut: false, terminationStatus: -1)
        }

        let box = LockedData()
        let stdoutHandle = stdoutPipe.fileHandleForReading
        let stderrHandle = stderrPipe.fileHandleForReading
        let stdoutDone = DispatchSemaphore(value: 0)

        DispatchQueue.global(qos: .userInitiated).async {
            while box.count < ProcessShellRunner.maxStdoutBytes {
                let chunk = stdoutHandle.readData(ofLength: 8192)
                if chunk.isEmpty {
                    break
                }
                box.append(chunk, limit: ProcessShellRunner.maxStdoutBytes)
            }
            stdoutDone.signal()
        }
        DispatchQueue.global(qos: .utility).async {
            _ = stderrHandle.readDataToEndOfFile()
        }

        // `Process.isRunning` is unreliable across Foundation builds, and `sh -c`
        // leaves grandchildren holding the stdout pipe. Track the pid, and on
        // timeout signal its process group so the whole command tree exits.
        let pid = pid_t(process.processIdentifier)
        let timeout = Double(max(0, timeoutMs)) / 1000.0
        let deadline = Date().addingTimeInterval(timeout)
        while Self.isAlive(pid) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }

        var timedOut = false
        if Self.isAlive(pid) {
            timedOut = true
            Self.signalTree(pid, SIGTERM)
            let killDeadline = Date().addingTimeInterval(0.3)
            while Self.isAlive(pid) && Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if Self.isAlive(pid) {
                Self.signalTree(pid, SIGKILL)
            }
        }
        process.waitUntilExit()
        _ = stdoutDone.wait(timeout: .now() + 1.0)

        let text = String(data: box.data, encoding: .utf8) ?? ""
        return ShellResult(
            stdout: text,
            timedOut: timedOut,
            terminationStatus: process.terminationStatus
        )
    }

    private static func isAlive(_ pid: pid_t) -> Bool {
        if pid <= 0 { return false }
        return kill(pid, 0) == 0
    }

    /// Signals the child's process group when it is the leader, so `sh -c` grandchildren
    /// die with the shell. Never signals the caller's own group.
    private static func signalTree(_ pid: pid_t, _ signal: Int32) {
        let group = getpgid(pid)
        if group > 0 && group == pid && group != getpgrp() {
            kill(-group, signal)
        } else if pid > 0 {
            kill(pid, signal)
        }
    }
}

private final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ chunk: Data, limit: Int) {
        lock.lock()
        let room = limit - storage.count
        if room > 0 {
            if chunk.count <= room {
                storage.append(chunk)
            } else {
                storage.append(chunk.prefix(room))
            }
        }
        lock.unlock()
    }
}

public func trimTrailingNewlines(_ text: String) -> String {
    var end = text.endIndex
    while end > text.startIndex {
        let previous = text.index(before: end)
        let character = text[previous]
        if character == "\n" || character == "\r" {
            end = previous
        } else {
            break
        }
    }
    return String(text[..<end])
}
