// JITExtension.swift — ExtensionKit helper that attaches StikJIT to ARMSX2
// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Lintra (ubuntuiOS) by way of X360iOS.

import ExtensionFoundation
import Foundation
import StikJIT

@main
struct JITExtension: AppExtension {
    var configuration: ConnectionHandler {
        ConnectionHandler { connection in
            connection.exportedInterface = NSXPCInterface(with: ARMSX2JITService.self)
            connection.exportedObject = JITService()
            connection.remoteObjectInterface = NSXPCInterface(with: ARMSX2JITClient.self)
            connection.activate()
            return true
        }
    }
}

private final class JITService: NSObject, ARMSX2JITService {
    private static let queue = DispatchQueue(label: "ARMSX2.JITHelper")

    func enableJIT(pairingData: Data, script: String, reply: @escaping @Sendable (String?) -> Void) {
        guard let connection = NSXPCConnection.current(),
              let client = connection.remoteObjectProxy as? ARMSX2JITClient,
              connection.processIdentifier > 0 else {
            reply("The helper could not identify ARMSX2.")
            return
        }

        let hostPID = connection.processIdentifier
        Self.queue.async {
            do {
                try Self.enableJIT(for: hostPID, pairingData: pairingData, script: script, client: client)
                reply(nil)
            } catch {
                reply(error.localizedDescription)
            }
        }
    }

    private static func enableJIT(for pid: Int32, pairingData: Data, script: String,
                                  client: ARMSX2JITClient) throws {
        let files = FileManager.default
        let cache = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let temporaryFile = files.temporaryDirectory.appendingPathComponent("device-pairing.plist")
        defer { try? files.removeItem(at: temporaryFile) }
        try pairingData.write(to: temporaryFile, options: [.atomic, .completeFileProtection])

        // Universal answers ARMSX2's brk #0xf00d prepare/detach calls, legacy its brk #0x69.
        // Without TXM StikJIT needs no script and only attaches and detaches.
        let legacy = script == "legacy"
        try StikJIT.enableJIT(
            targetPID: pid,
            pairingFile: temporaryFile,
            ddiPaths: .default(in: cache.appendingPathComponent("StikJIT", isDirectory: true)),
            script: legacy ? .legacy : .universal,
            forceScript: false,
            preparationProgress: { stage in
                switch stage {
                case .checkingReachability:
                    client.updateJITStatus("Connecting to this device…")
                case .checkingDDI, .verifyingDDI:
                    client.updateJITStatus("Checking the Developer Disk Image…")
                case .downloadingDDI(_, let status):
                    client.updateJITStatus(status)
                case .mountingDDI:
                    client.updateJITStatus("Mounting the Developer Disk Image…")
                case .ready:
                    client.updateJITStatus("Attaching the debugger…")
                @unknown default:
                    break
                }
            }
        )
    }
}
