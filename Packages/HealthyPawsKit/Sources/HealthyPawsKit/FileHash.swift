import CryptoKit
import Foundation

public enum FileHash {
    /// The SHA-256 of what an open file holds, in hexadecimal. It reads from the start without moving the file's
    /// position.
    public static func of(descriptor: Int32) -> String? {
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var offset: off_t = 0
        while true {
            let read = buffer.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, offset) }
            if read == 0 { break }
            if read < 0 { return nil }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<read])) }
            offset += off_t(read)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func of(path: String) -> String? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return of(descriptor: descriptor)
    }
}
