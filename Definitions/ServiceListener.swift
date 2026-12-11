// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import os

/// Hands the service's object to the Helper that opens it. Only the Helper inside the same app can.
final class ServiceListener: NSObject, NSXPCListenerDelegate {
    private let object: NSObject
    private let interface: Protocol
    /// How many connections the Helper holds.
    private let held = OSAllocatedUnfairLock(initialState: 0)

    init(_ object: NSObject, _ interface: Protocol) {
        self.object = object
        self.interface = interface
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: interface)
        connection.exportedObject = object
        // Gone soon after the Helper lets go, so its memory goes back to the Mac. Not if it has come back in the meantime:
        // leaving then would cut off what it has just asked for.
        held.withLock { $0 += 1 }
        connection.invalidationHandler = { [held] in
            held.withLock { $0 -= 1 }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if held.withLock({ $0 == 0 }) { exit(0) }
            }
        }
        connection.resume()
        return true
    }
}
