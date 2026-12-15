import Foundation
import HealthyPawsKit

/// Moves what only an administrator may, through macOS's own password dialog. HealthyPaws has no program that runs as
/// root: each change is one command, with every name handed to it as a quoted argument.
nonisolated struct AdminFiles: AdministratorFiles {
    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    func take(_ source: String, to destination: String, stopping service: String?) throws {
        try run("""
            set -e
            if [ -n "$3" ]; then /bin/launchctl bootout "$3" 2>/dev/null || true; fi
            folder=$(/usr/bin/dirname "$2")
            /bin/mkdir -p "$folder"
            /usr/sbin/chown root:wheel "$folder" "$(/usr/bin/dirname "$folder")"
            /bin/chmod 700 "$folder"
            /bin/chmod 755 "$(/usr/bin/dirname "$folder")"
            [ ! -e "$2" ]
            /bin/mv -n "$1" "$2"
            if [ -d "$2" ] && [ ! -L "$2" ]; then /bin/chmod 000 "$2"; else /bin/chmod -h 400 "$2"; fi
            """, [source, destination, service ?? ""],
            prompt: service == nil ? "HealthyPaws wants to move a flagged file to the Dog House."
                : "HealthyPaws wants to stop something that starts with your Mac, and move it to the Dog House.")
    }

    /// Switches a launch daemon off or on for everyone. macOS remembers which, and it stops or starts now.
    func switchDaemon(_ label: String, plist: String, on: Bool) throws {
        try run(on ? """
            set -e
            /bin/launchctl enable "system/$1"
            /bin/launchctl bootstrap system "$2" 2>/dev/null || true
            """ : """
            set -e
            /bin/launchctl disable "system/$1"
            /bin/launchctl bootout "system/$1" 2>/dev/null || true
            """, [label, plist],
            prompt: "HealthyPaws wants to switch \(on ? "on" : "off") something that starts with your Mac.")
    }

    func giveBack(_ stored: String, to original: String, user: uid_t, group: gid_t, mode: mode_t) throws {
        try check(stored)
        try run("""
            set -e
            [ ! -e "$2" ]
            /bin/chmod -h "$5" "$1"
            /bin/mv -n "$1" "$2"
            /usr/sbin/chown -h "$3:$4" "$2"
            """, [stored, original, String(user), String(group), String(mode, radix: 8)],
            prompt: "HealthyPaws wants to put a file back from the Dog House.")
    }

    func delete(_ stored: String) throws {
        try check(stored)
        try run("/bin/rm -rf -- \"$1\"", [stored], prompt: "HealthyPaws wants to delete a file in the Dog House.")
    }

    /// Only ever what's in the administrator's own folder.
    private func check(_ stored: String) throws {
        guard (stored as NSString).deletingLastPathComponent == DogHouse.administratorFolder,
              UUID(uuidString: (stored as NSString).lastPathComponent) != nil else {
            throw Failure(errorDescription: "The Dog House’s records don’t match its folder, so nothing was changed.")
        }
    }

    private func run(_ script: String, _ arguments: [String], prompt: String) throws {
        let apple = """
            on run argv
                set command to "/bin/sh -c " & quoted form of (item 1 of argv) & " healthypaws"
                repeat with i from 3 to count of argv
                    set command to command & " " & quoted form of (item i of argv)
                end repeat
                do shell script command with prompt (item 2 of argv) with administrator privileges
            end run
            """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", apple, script, prompt] + arguments
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = Pipe()
        try process.run()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            if message.contains("-128") { throw Failure(errorDescription: "Nothing was changed.") }
            throw Failure(errorDescription: "It couldn’t be done with an administrator’s permission.")
        }
    }
}
