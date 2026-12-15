// SPDX-License-Identifier: GPL-2.0-or-later
import ExtensionFoundation
import Foundation
import StikJIT

@main
struct JITExtension: AppExtension {
    var configuration: ConnectionHandler {
        ConnectionHandler { connection in
            connection.exportedInterface = NSXPCInterface(with: X360iOSJITService.self)
            connection.exportedObject = JITService()
            connection.remoteObjectInterface = NSXPCInterface(with: X360iOSJITClient.self)
            connection.activate()
            return true
        }
    }
}

private final class JITService: NSObject, X360iOSJITService {
    private static let queue = DispatchQueue(label: "X360iOS.JITHelper")

    func enableJIT(pairingData: Data, reply: @escaping (String?) -> Void) {
        guard let connection = NSXPCConnection.current(),
              let client = connection.remoteObjectProxy as? X360iOSJITClient,
              connection.processIdentifier > 0 else {
            reply("The helper could not identify X360iOS.")
            return
        }

        let hostPID = connection.processIdentifier
        Self.queue.async {
            do {
                try Self.enableJIT(for: hostPID, pairingData: pairingData, client: client)
                reply(nil)
            } catch {
                reply(error.localizedDescription)
            }
        }
    }

    private static func enableJIT(for pid: Int32, pairingData: Data, client: X360iOSJITClient) throws {
        let files = FileManager.default
        let cache = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let temporaryFile = files.temporaryDirectory.appendingPathComponent("device-pairing.plist")
        defer { try? files.removeItem(at: temporaryFile) }
        try pairingData.write(to: temporaryFile, options: [.atomic, .completeFileProtection])

        try StikJIT.enableJIT(
            targetPID: pid,
            pairingFile: temporaryFile,
            ddiPaths: .default(in: cache.appendingPathComponent("StikJIT", isDirectory: true)),
            script: .universal,
            forceScript: true,
            preparationProgress: { stage in
                switch stage {
                case .checkingReachability:
                    client.updateJITStatus("Connecting to this iPhone…")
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
