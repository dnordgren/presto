#if canImport(AppKit)
import CoreServices
import Darwin
import Foundation
import os

/// Watches the config tree. FSEvents covers nested `match/` edits; directory vnode
/// sources cover atomic saves of `config.yml` if the stream cannot be created.
/// Reloads are debounced by 250 ms and only the callback fires — parsing happens elsewhere.
final class ConfigWatcher {
    private let directory: URL
    private let queue = DispatchQueue(label: "com.dnordgren.presto.configwatch")
    private let log = Logger(subsystem: "com.dnordgren.presto", category: "config")
    private var stream: FSEventStreamRef?
    private var sources: [DispatchSourceFileSystemObject] = []
    private var descriptors: [Int32] = []
    private var pending: DispatchWorkItem?
    var onChange: @Sendable () -> Void = {}

    init(directory: URL) {
        self.directory = directory
    }

    func start() {
        startFSEvents()
        watchInode(directory)
        watchInode(directory.appendingPathComponent("match", isDirectory: true))
    }

    func stop() {
        pending?.cancel()
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        for source in sources {
            source.cancel()
        }
        sources.removeAll()
        descriptors.removeAll()
    }

    private func startFSEvents() {
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        // useCFTypes (0x1) | fileEvents (0x10). Named constants are OR'd when the SDK exposes them.
        let flagBits = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
        let paths = [directory.path] as CFArray
        guard let created = FSEventStreamCreate(
            nil,
            ConfigWatcher.callback,
            &context,
            paths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            FSEventStreamCreateFlags(flagBits)
        ) else {
            log.error("FSEventStreamCreate failed; directory vnode watches remain active")
            return
        }
        stream = created
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
    }

    private static let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
        guard let info else { return }
        let watcher = Unmanaged<ConfigWatcher>.fromOpaque(info).takeUnretainedValue()
        watcher.scheduleReload()
    }

    private func watchInode(_ url: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib, .link],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            self?.scheduleReload()
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        sources.append(source)
        descriptors.append(fd)
    }

    private func scheduleReload() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.onChange()
        }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
}
#endif
