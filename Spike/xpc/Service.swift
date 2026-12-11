// GNU GPL version 2 or later, with the OpenSSL permission in LICENSING.md.
// SPDX-License-Identifier: GPL-2.0-or-later
// Shared by the three services: listening, measuring, showing what the sandbox allows, and leaving when idle.
import Foundation
import Network

final class Listener: NSObject, NSXPCListenerDelegate {
    let object: NSObject
    let protocolType: Protocol
    init(_ object: NSObject, _ protocolType: Protocol) { self.object = object; self.protocolType = protocolType }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: protocolType)
        connection.exportedObject = object
        // Gone a few seconds after the last caller leaves, so its memory goes back to the Mac.
        connection.invalidationHandler = { DispatchQueue.global().asyncAfter(deadline: .now() + 3) { exit(0) } }
        connection.resume()
        return true
    }
}

func serve(_ object: NSObject, _ protocolType: Protocol) -> Never {
    let delegate = Listener(object, protocolType)
    let listener = NSXPCListener.service()
    listener.delegate = delegate
    listener.resume()
    fatalError("listener returned")
}

func footprintMB() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return Int(info.phys_footprint / 1_048_576)
}

/// What this process can do on its own: open a file in the home folder, and connect to the network.
func sandboxProbe(_ path: String) -> String {
    let descriptor = open(path, O_RDONLY)
    let file = descriptor >= 0 ? "CAN open the file" : "can't open the file (\(String(cString: strerror(errno))))"
    if descriptor >= 0 { close(descriptor) }
    let socketDescriptor = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(443).bigEndian
    address.sin_addr.s_addr = inet_addr("104.18.203.90")
    var timeout = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(socketDescriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(socketDescriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    let network = result == 0 ? "CAN connect" : "can't connect (\(String(cString: strerror(errno))))"
    close(socketDescriptor)
    return "\(file); \(network); env MallocLargeCache=\(ProcessInfo.processInfo.environment["MallocLargeCache"] ?? "unset")"
}
