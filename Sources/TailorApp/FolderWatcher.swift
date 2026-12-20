import CoreServices
import Foundation

/// Tells which files changed in some folders and below them, whichever app changed them (an editor,
/// git, Tailor itself), a moment after they change. Calls back on the main queue until stopped.
final class FolderWatcher {
    /// The real paths of the files that changed (symbolic links resolved, as in `realPath`), and whether
    /// events were lost or a watched folder itself changed, so everything should be looked at again.
    typealias Handler = (_ paths: Set<String>, _ rescan: Bool) -> Void

    private var stream: FSEventStreamRef?
    private let handler: Handler

    init(_ folders: [URL], latency: TimeInterval = 0.05, handler: @escaping Handler) {
        self.handler = handler
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray) as? [String] ?? []
            let lost = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
            let rescan = UnsafeBufferPointer(start: flags, count: count).contains { $0 & lost != 0 }
            watcher.handler(Set(paths), rescan)
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, callback, &context, folders.map(\.path) as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    deinit { stop() }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// A path with symbolic links resolved, as file system events name files: `/private/var/…` for
    /// `/var/…`. Unchanged when it doesn't exist.
    static func realPath(_ url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else { return url.standardizedFileURL.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
