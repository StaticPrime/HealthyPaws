// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import zlib

/// Reads a zip archive held in memory: as much of the format as the rule downloads use. Nothing is ever written under
/// the names inside it, and nothing of it needs to be on disk, where it would be taken for what its rules describe.
public struct ZipArchive: Sendable {
    public struct Entry: Sendable {
        public let name: String
        let method: Int
        let header: Int
        let compressed: Int
        let size: Int
    }

    public struct Damaged: LocalizedError {
        public var errorDescription: String? { "The archive is damaged or of a kind HealthyPaws doesn’t read." }
    }

    /// The most one file, and all that's read, may unpack to.
    static let largestEntry = 64 << 20
    static let largestTotal = 256 << 20

    public let entries: [Entry]
    private let data: Data

    public init(_ data: Data) throws {
        let data = Data(data)                 // from zero, whatever slice it came as
        self.data = data
        // The end record is last, after at most a 64 KB comment.
        let last = data.count - 22
        guard last >= 0, let end = stride(from: last, through: max(0, last - 0xFFFF), by: -1)
            .first(where: { Self.number(data, $0, 4) == 0x0605_4b50 }) else { throw Damaged() }
        let count = Self.number(data, end + 10, 2)
        var at = Self.number(data, end + 16, 4)
        var entries: [Entry] = []
        var total = 0
        for _ in 0 ..< count {
            guard at >= 0, at + 46 <= data.count, Self.number(data, at, 4) == 0x0201_4b50 else { throw Damaged() }
            let length = Self.number(data, at + 28, 2)
            guard at + 46 + length <= data.count else { throw Damaged() }
            let name = String(decoding: data[(at + 46) ..< (at + 46 + length)], as: UTF8.self)
            let entry = Entry(name: name, method: Self.number(data, at + 10, 2), header: Self.number(data, at + 42, 4),
                              compressed: Self.number(data, at + 20, 4), size: Self.number(data, at + 24, 4))
            total += entry.size
            guard entry.size <= Self.largestEntry, total <= Self.largestTotal else { throw Damaged() }
            if !name.hasSuffix("/") { entries.append(entry) }
            at += 46 + length + Self.number(data, at + 30, 2) + Self.number(data, at + 32, 2)
        }
        self.entries = entries
    }

    /// A little-endian number, or -1 past the end.
    private static func number(_ data: Data, _ at: Int, _ bytes: Int) -> Int {
        guard at >= 0, at + bytes <= data.count else { return -1 }
        return (0 ..< bytes).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) }
    }

    public func contents(of entry: Entry) throws -> Data {
        guard Self.number(data, entry.header, 4) == 0x0403_4b50 else { throw Damaged() }
        let start = entry.header + 30 + Self.number(data, entry.header + 26, 2) + Self.number(data, entry.header + 28, 2)
        guard start >= 0, entry.compressed >= 0, start + entry.compressed <= data.count else { throw Damaged() }
        let packed = data.subdata(in: start ..< start + entry.compressed)
        switch entry.method {
        case 0: return packed
        case 8: return try Self.inflate(packed, to: entry.size)
        default: throw Damaged()
        }
    }

    public func text(of entry: Entry) throws -> String { String(decoding: try contents(of: entry), as: UTF8.self) }

    private static func inflate(_ packed: Data, to size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var output = Data(count: size)
        var stream = z_stream()
        // Raw deflate, with no zlib header, as zip stores it.
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw Damaged() }
        defer { inflateEnd(&stream) }
        let status = packed.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { target -> Int32 in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(source.count)
                stream.next_out = target.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(target.count)
                return zlib.inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, Int(stream.total_out) == size else { throw Damaged() }
        return output
    }
}
