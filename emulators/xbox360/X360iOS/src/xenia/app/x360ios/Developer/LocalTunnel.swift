// SPDX-License-Identifier: GPL-2.0-or-later
#if !targetEnvironment(simulator)
import Foundation
import NetworkExtension

@MainActor
enum LocalTunnel {
    private static var providerID: String? {
        guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("X360iOSTunnel.appex") else {
            return nil
        }
        return Bundle(url: url)?.bundleIdentifier
    }

    private static func manager(for providerID: String) async throws -> NETunnelProviderManager? {
        try await NETunnelProviderManager.loadAllFromPreferences().first {
            ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerID
        }
    }

    static func isConnected() async -> Bool {
        guard let providerID else { return false }
        return (try? await manager(for: providerID))?.connection.status == .connected
    }

    static func connect() async throws {
        guard let providerID else {
            throw SetupError.message("The embedded VPN extension is missing.")
        }
        let savedManager = try await manager(for: providerID)
        let manager = savedManager ?? NETunnelProviderManager()
        if savedManager == nil {
            let configuration = NETunnelProviderProtocol()
            configuration.providerBundleIdentifier = providerID
            configuration.serverAddress = "10.7.0.1"
            manager.localizedDescription = "X360iOS"
            manager.protocolConfiguration = configuration
        }

        if savedManager == nil || !manager.isEnabled {
            manager.isEnabled = true
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
        }
        let connection = manager.connection
        if connection.status == .connected { return }
        if connection.status != .connecting && connection.status != .reasserting {
            try connection.startVPNTunnel()
        }

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(15)
        while clock.now < deadline {
            if connection.status == .connected { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        if connection.status == .connected { return }
        throw SetupError.message("The local VPN did not connect. Check Settings → VPN and try again.")
    }
}
#endif
