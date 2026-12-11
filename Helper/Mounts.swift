import DiskArbitration
import Foundation
import HealthyPawsKit

/// Tells when a disk or disk image is mounted, wherever it's mounted, and hidden ones too: macOS says when its list of
/// file systems changes.
nonisolated final class Mounts: @unchecked Sendable {
    private let queue = DispatchQueue(label: "mounts", qos: .utility)
    private var known: Set<String>
    private var source: DispatchSourceRead?

    /// Calls `mounted` with each disk that appears from now on.
    init?(mounted: @escaping @Sendable (Volumes.Volume) -> Void) {
        let list = kqueue()
        guard list >= 0 else { return nil }
        var change = Darwin.kevent(ident: 0, filter: Int16(EVFILT_FS), flags: UInt16(EV_ADD | EV_CLEAR), fflags: 0, data: 0,
                                   udata: nil)
        guard kevent(list, &change, 1, nil, 0, nil) == 0 else {
            close(list)
            return nil
        }
        known = Set(Volumes.attached().map(\.path))
        let source = DispatchSource.makeReadSource(fileDescriptor: list, queue: queue)
        source.setEventHandler { [weak self] in
            var event = Darwin.kevent()
            var now = timespec()
            while kevent(list, nil, 0, &event, 1, &now) > 0 {}
            guard let self else { return }
            let attached = Volumes.attached()
            for volume in attached where !known.contains(volume.path) { mounted(volume) }
            known = Set(attached.map(\.path))
        }
        source.setCancelHandler { close(list) }
        source.resume()
        self.source = source
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    deinit { source?.cancel() }

    /// A disk image rather than a drive someone plugged in.
    static func isDiskImage(_ path: String) -> Bool {
        guard let session = DASessionCreate(nil),
              let disk = DADiskCreateFromVolumePath(nil, session, URL(fileURLWithPath: path) as CFURL),
              let description = DADiskCopyDescription(disk) as? [String: Any] else { return false }
        return description[kDADiskDescriptionDeviceModelKey as String] as? String == "Disk Image"
            || description[kDADiskDescriptionDeviceProtocolKey as String] as? String == "Virtual Interface"
    }
}
