import Foundation

/// What macOS noted about a downloaded file: which app saved it, and from where.
public enum Downloads {
    public static func record(of descriptor: Int32) -> (app: String?, from: String?) {
        let app = attribute("com.apple.quarantine", of: descriptor).flatMap { data -> String? in
            // "flags;time;app name;identifier"
            let parts = String(decoding: data, as: UTF8.self).split(separator: ";", omittingEmptySubsequences: false)
            guard parts.count > 2, !parts[2].isEmpty else { return nil }
            return String(parts[2]).replacingOccurrences(of: "\\x20", with: " ")
        }
        let from = attribute("com.apple.metadata:kMDItemWhereFroms", of: descriptor).flatMap { data -> String? in
            let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String]
            // The site only: a whole address can hold a password or a token.
            return list?.lazy.compactMap { URL(string: $0)?.host }.first
        }
        return (app, from)
    }

    private static func attribute(_ name: String, of descriptor: Int32) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 8192)
        let length = fgetxattr(descriptor, name, &buffer, buffer.count, 0, 0)
        return length > 0 ? Data(buffer.prefix(length)) : nil
    }
}
