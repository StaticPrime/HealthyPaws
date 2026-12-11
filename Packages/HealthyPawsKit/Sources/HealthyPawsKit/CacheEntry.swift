import Foundation
import PawsWire

/// A browser's cache entry that wraps what it holds in a header of its own, as Chromium's do (and the many browsers and
/// chat apps built on it). Firefox's and Safari's begin with the content, so they're read as they are.
///
/// Chromium's "simple cache" keeps an entry as: a 24-byte header, the address, the content, a 24-byte record, the
/// server's headers (and perhaps the address's SHA-256), and a last 24-byte record saying how long the headers are.
public enum CacheEntry {
    private static let headerMagic: UInt64 = 0xfcfb6d1ba7725c30
    private static let recordMagic: UInt64 = 0xf4fa6f45970d41d8
    private static let length: Int64 = 24
    private static let hasSHA256: UInt32 = 2

    /// Whether a file's name and folder are a wrapped entry's: sixteen hex digits, `_`, one digit.
    public static func isWrapped(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.utf8
        guard name.count == 18, path.contains("Cache") else { return false }
        return name.enumerated().allSatisfy { index, byte in
            switch index {
            case 16: byte == UInt8(ascii: "_")
            case 17: (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte)
            default: (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte)
                || (UInt8(ascii: "a") ... UInt8(ascii: "f")).contains(byte)
            }
        }
    }

    /// Where the content is in an open entry; nil when it isn't one.
    public static func content(of descriptor: Int32, size: Int64) -> Range<Int64>? {
        guard let header = bytes(descriptor, at: 0, count: 24), word(header, 0) == headerMagic else { return nil }
        let start = length + Int64(half(header, 12))
        guard start < size else { return nil }
        // Without the records, everything after the address is read: what follows the content does no harm.
        var end = size
        if size >= length, let last = bytes(descriptor, at: size - length, count: 24), word(last, 0) == recordMagic {
            let headers = Int64(half(last, 16))
            let digest: Int64 = half(last, 8) & hasSHA256 != 0 ? 32 : 0
            let before = size - length - headers - digest - length
            if before > start, let record = bytes(descriptor, at: before, count: 24), word(record, 0) == recordMagic {
                end = before
            }
        }
        return start ..< end
    }

    private static func bytes(_ descriptor: Int32, at offset: Int64, count: Int) -> [UInt8]? {
        var buffer = [UInt8](repeating: 0, count: count)
        return pread(descriptor, &buffer, count, offset) == count ? buffer : nil
    }

    private static func word(_ bytes: [UInt8], _ at: Int) -> UInt64 {
        (0 ..< 8).reduce(0) { $0 | UInt64(bytes[at + $1]) << (8 * $1) }
    }

    private static func half(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        (0 ..< 4).reduce(0) { $0 | UInt32(bytes[at + $1]) << (8 * $1) }
    }

    /// Whether an entry's content is a program, script, installer, archive or disk image, or another kind `types`
    /// takes in.
    public static func isChecked(_ content: Range<Int64>, of descriptor: Int32, types: Set<SignatureType>,
                                 everyFileType: Bool = false) -> Bool {
        guard let head = bytes(descriptor, at: content.lowerBound, count: min(content.count, FileKind.headLength))
        else { return false }
        let tail = content.count >= 512 ? bytes(descriptor, at: content.upperBound - 512, count: 512) ?? [] : []
        return FileKind.of(name: "", head: head, tail: tail).isChecked(types: types, everyFileType: everyFileType)
    }

    /// The content on its own, as an open file for the engines. It's taken off the disk as soon as it's made, so
    /// nothing of it is left behind.
    public static func copy(_ content: Range<Int64>, of descriptor: Int32) -> FileHandle? {
        var name = Array((NSTemporaryDirectory() + "com.pugglesoft.HealthyPaws.XXXXXX").utf8CString)
        let out = name.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard out >= 0 else { return nil }
        name.withUnsafeBufferPointer { _ = unlink($0.baseAddress!) }
        let file = FileHandle(fileDescriptor: out, closeOnDealloc: true)
        var offset = content.lowerBound
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        while offset < content.upperBound {
            let wanted = Int(min(Int64(buffer.count), content.upperBound - offset))
            let read = pread(descriptor, &buffer, wanted, offset)
            guard read > 0, write(out, buffer, read) == read else { return nil }
            offset += Int64(read)
        }
        lseek(out, 0, SEEK_SET)
        return file
    }
}
