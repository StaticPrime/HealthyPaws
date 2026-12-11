import Foundation
import Testing
@testable import HealthyPawsKit

@Suite("The Dog House")
struct DogHouseTests {
    private func dogHouse(_ folder: TemporaryFolder) throws -> (DogHouse, PawsStore) {
        let store = try PawsStore(file: nil)
        return (DogHouse(folder: folder.url.appendingPathComponent("Dog House.noindex"), store: store,
                         administrator: nil), store)
    }

    private func attribute(_ path: String, _ name: String) -> String? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = getxattr(path, name, &buffer, buffer.count, 0, XATTR_NOFOLLOW)
        return length < 0 ? nil : String(decoding: buffer.prefix(length), as: UTF8.self)
    }

    private func mode(_ path: String) -> mode_t {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & 0o7777 : 0
    }

    @Test("A file goes in unable to run, and comes out as it was")
    func roundTrip() throws {
        let folder = try TemporaryFolder()
        let (house, _) = try dogHouse(folder)
        let path = try folder.write("Downloads/thing", "#!/bin/sh\necho thing\n", mode: 0o755)
        #expect(setxattr(path, "com.apple.quarantine", "0083;0;Browser;", 15, 0, 0) == 0)

        let item = try house.take(path, name: "Osx.Test-1", source: .definitions)
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(try house.items() == [item])
        let stored = house.folder.appendingPathComponent(item.id.uuidString).path
        #expect(mode(stored) == 0o400)
        #expect(mode(house.folder.path) == 0o700)

        let restored = try house.restore(item.id)
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "#!/bin/sh\necho thing\n")
        #expect(mode(path) == 0o755)
        #expect(attribute(path, "com.apple.quarantine") == "0083;0;Browser;")
        #expect(restored.hash == FileHash.of(path: path))
        #expect(try house.items().isEmpty)
    }

    @Test("An app goes in whole, and a locked file can still be moved")
    func folders() throws {
        let folder = try TemporaryFolder()
        let (house, _) = try dogHouse(folder)
        try folder.write("Thing.app/Contents/MacOS/Thing", "program", mode: 0o755)
        let locked = try folder.write("locked", "x")
        #expect(chflags(locked, UInt32(UF_IMMUTABLE)) == 0)

        let app = try house.take(folder.path("Thing.app"), name: "n", source: .appleRules)
        #expect(app.isFolder && app.size == 7)
        #expect(mode(house.folder.appendingPathComponent(app.id.uuidString).path) == 0)
        let file = try house.take(locked, name: "n", source: .definitions)

        try house.restore(app.id)
        #expect(mode(folder.path("Thing.app/Contents/MacOS/Thing")) == 0o755)
        try house.delete(file.id)
        #expect(try house.items().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: house.folder.path).isEmpty)
    }

    @Test("Nothing is put over what's there now")
    func occupied() throws {
        let folder = try TemporaryFolder()
        let (house, _) = try dogHouse(folder)
        let path = try folder.write("thing", "old")
        let item = try house.take(path, name: "n", source: .definitions)
        try folder.write("thing", "new")
        #expect(throws: DogHouse.Problem.self) { try house.restore(item.id) }
        #expect(try String(contentsOfFile: path, encoding: .utf8) == "new")
        #expect(try house.items().count == 1)
    }

    @Test("Links, macOS and folders the Mac needs stay where they are")
    func refused() throws {
        let folder = try TemporaryFolder()
        let target = try folder.write("target", "x")
        try FileManager.default.createSymbolicLink(atPath: folder.path("link"), withDestinationPath: target)
        #expect(DogHouse.reasonToRefuse(folder.path("link")) != nil)
        for path in ["/", "/Applications", "/System/Library/CoreServices", "/usr/bin/true", NSHomeDirectory(),
                     NSHomeDirectory() + "/Library", "/Volumes/USB", "/Users/x/../y"] {
            #expect(DogHouse.reasonToRefuse(path) != nil, "\(path)")
        }
        #expect(DogHouse.reasonToRefuse("/Applications/Safari.app") != nil)
        #expect(DogHouse.reasonToRefuse(target) == nil)
        // An administrator's move is only for what nobody else could swap.
        #expect(!DogHouse.administratorMayMove(target))
        #expect(DogHouse.administratorMayMove("/Library/LaunchDaemons/anything.plist"))
    }

    @Test("Old items are emptied only when that's chosen")
    func emptying() throws {
        let folder = try TemporaryFolder()
        let (house, _) = try dogHouse(folder)
        let old = try folder.write("old", "x")
        try house.take(old, name: "n", source: .definitions, date: Date().addingTimeInterval(-40 * 86_400))
        house.empty(olderThan: 0)
        #expect(try house.items().count == 1)
        house.empty(olderThan: 90)
        #expect(try house.items().count == 1)
        house.empty(olderThan: 30)
        #expect(try house.items().isEmpty)
    }

    @Test("Between volumes, the copy is whole before anything is removed, and is kept if the removal stops part way")
    func copyThenRemove() throws {
        let folder = try TemporaryFolder()
        try folder.write("App/sealed/inner", "inner")
        let locked = try folder.write("App/locked", "locked")
        #expect(chflags(locked, UInt32(UF_IMMUTABLE)) == 0)
        #expect(chmod(folder.path("App/sealed"), 0o500) == 0)
        #expect(try DogHouse.copyThenRemove(folder.path("App"), to: folder.path("Moved")))
        #expect(!FileManager.default.fileExists(atPath: folder.path("App")))
        #expect(try String(contentsOfFile: folder.path("Moved/sealed/inner"), encoding: .utf8) == "inner")
        chflags(folder.path("Moved/locked"), 0)
        chmod(folder.path("Moved/sealed"), 0o700)

        // Something in it that can't be removed.
        try folder.write("Held/a", "a")
        let held = try folder.write("Held/held", "held")
        let chmodTool = URL(fileURLWithPath: "/bin/chmod")
        try Process.run(chmodTool, arguments: ["+a", "everyone deny delete", held]).waitUntilExit()
        defer {
            for path in [held, folder.path("Kept/held")] {
                try? Process.run(chmodTool, arguments: ["-N", path]).waitUntilExit()
            }
        }
        #expect(try DogHouse.copyThenRemove(folder.path("Held"), to: folder.path("Kept")) == false)
        #expect(try String(contentsOfFile: folder.path("Kept/a"), encoding: .utf8) == "a")
        #expect(try String(contentsOfFile: folder.path("Kept/held"), encoding: .utf8) == "held")
        #expect(FileManager.default.fileExists(atPath: held))
    }

    @Test("Disk images attached under the temporary folders are looked at, and macOS's own volumes aren't")
    func temporaryMounts() {
        #expect(Volumes.isScannable(path: "/private/var/folders/xx/yy/T/image", type: "hfs", flags: MNT_LOCAL))
        #expect(!Volumes.isScannable(path: "/private/var/vm", type: "apfs", flags: MNT_LOCAL))
    }
}
