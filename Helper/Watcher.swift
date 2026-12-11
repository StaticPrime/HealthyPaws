import CoreServices
import Foundation
import HealthyPawsKit

/// Reports what changes under the watched folders, file by file, from macOS's own record of changes (FSEvents). It can
/// pick up from where an earlier run left off.
nonisolated final class Watcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "watch", qos: .utility)
    private let report: @Sendable ([FileEvent]) -> Void
    /// Where it began, to go by until something is reported.
    private let began: FSEventStreamEventId

    /// Changes under the `excluding` folders aren't reported; macOS takes up to eight of them.
    init?(roots: [String], excluding: [String] = [], since: FSEventStreamEventId?,
          report: @escaping @Sendable ([FileEvent]) -> Void) {
        self.report = report
        began = since ?? FSEventsGetCurrentEventId()
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil,
                                           release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
            guard let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] else { return }
            watcher.report((0 ..< min(count, paths.count)).compactMap { Watcher.event(paths[$0], flags[$0]) })
        }
        let options = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes
        guard let stream = FSEventStreamCreate(nil, callback, &context, roots as CFArray, began, 0.3,
                                               FSEventStreamCreateFlags(options)) else { return nil }
        self.stream = stream
        if !excluding.isEmpty { _ = FSEventStreamSetExclusionPaths(stream, Array(excluding.prefix(8)) as CFArray) }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            stop()
            return nil
        }
    }

    /// The last change reported: where a later run picks up.
    var latest: FSEventStreamEventId {
        guard let stream else { return began }
        let latest = FSEventStreamGetLatestEventId(stream)
        return latest == 0 || latest == FSEventStreamEventId(kFSEventStreamEventIdSinceNow) ? began : latest
    }

    /// What identifies a disk's record of changes: an ID from another one means nothing.
    static func record(of path: String) -> String? {
        var info = stat()
        guard stat(path, &info) == 0, let uuid = FSEventsCopyUUIDForDevice(info.st_dev) else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        // A report under way finishes before the stream goes.
        queue.sync {}
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private static func event(_ path: String, _ flags: FSEventStreamEventFlags) -> FileEvent? {
        func has(_ flag: Int) -> Bool { flags & FSEventStreamEventFlags(flag) != 0 }
        if has(kFSEventStreamEventFlagHistoryDone) { return nil }
        if has(kFSEventStreamEventFlagMustScanSubDirs) { return FileEvent(path: path, isFolder: true, needsRescan: true) }
        // A folder copied in one go (a clone) says nothing about what's in it, as a moved one doesn't.
        let renamed = has(kFSEventStreamEventFlagItemRenamed) || has(kFSEventStreamEventFlagItemCloned)
        let removed = has(kFSEventStreamEventFlagItemRemoved) && !has(kFSEventStreamEventFlagItemCreated)
            && !has(kFSEventStreamEventFlagItemModified) && !renamed
        return FileEvent(path: path, isFolder: has(kFSEventStreamEventFlagItemIsDir), isRemoved: removed,
                         isRenamed: renamed)
    }
}
