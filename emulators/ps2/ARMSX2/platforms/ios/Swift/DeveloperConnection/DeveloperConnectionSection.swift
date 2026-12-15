// DeveloperConnectionSection.swift — the In-App JIT card on the JIT Status page
// SPDX-License-Identifier: GPL-2.0-or-later

import SwiftUI
import UniformTypeIdentifiers

struct DeveloperConnectionSection: View {
    @State private var connection = DeveloperConnection.shared
    #if ARMSX2_DEVELOPER_CONNECTION
    @State private var pairing = LocalDevicePairing.shared
    #endif
    @State private var importing = false
    @Environment(\.scenePhase) private var scenePhase

    static let order = [
        "settings.jit.dev.pair",
        "settings.jit.dev.cancel-pairing",
        "settings.jit.dev.import",
        "settings.jit.dev.forget",
        "settings.jit.dev.vpn",
        "settings.jit.dev.enable",
        "settings.jit.dev.auto",
    ]

    var body: some View {
        SettingsGroup("In-App JIT") {
            if DeveloperConnection.isSupported {
                rows
            } else {
                SettingsNote("In-app JIT needs iOS 26 or later on an iPhone or iPad. Use StikDebug/StosDebug instead.")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): connection.importRecord(url)
            case .failure(let error): connection.status = error.localizedDescription
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await connection.refresh() }
        }
    }

    @ViewBuilder
    private var rows: some View {
        #if ARMSX2_DEVELOPER_CONNECTION
        let busy = pairing.isRunning || connection.isEnabling || connection.connectingVPN
        SettingsLabel(statusTitle, line: statusLine)

        if LocalDevicePairing.isSupported {
            SettingsButton(connection.hasPairing ? "Pair Again" : "Pair This Device",
                           id: "settings.jit.dev.pair", icon: "iphone.gen3",
                           line: "Approve in Settings → Privacy & Security → Developer Mode.",
                           info: "Advertises ARMSX2 on the local network. In Developer Mode, tap Pair with ARMSX2 and enter the code shown here. Needs Wi-Fi and Local Network access.") {
                connection.status = ""
                pairing.start { data in
                    try connection.saveRecord(data)
                    connection.status = "Device paired."
                }
            }
            .disabled(busy)
        }
        if pairing.isRunning {
            if let pin = pairing.pin {
                Text(pin)
                    .font(.title.monospacedDigit().weight(.semibold))
                    .privacySensitive()
                    .accessibilityLabel("Pairing code \(pin)")
            }
            SettingsButton("Cancel Pairing", id: "settings.jit.dev.cancel-pairing", icon: "xmark.circle",
                           role: .cancel, action: pairing.cancel)
        }

        SettingsButton("Import Pairing Record", id: "settings.jit.dev.import", icon: "doc",
                       line: connection.hasPairing ? "Saved. Tap to replace it." : "Choose this device's pairing file in Files.",
                       info: "A remote pairing record for this iPhone or iPad, such as the one StikDebug uses.") {
            importing = true
        }
        .disabled(busy)
        if connection.hasPairing {
            SettingsButton("Forget Pairing Record", id: "settings.jit.dev.forget", icon: "trash",
                           role: .destructive, action: connection.forgetRecord)
                .disabled(busy)
        }

        SettingsButton(connection.vpnConnected ? "Local VPN Connected" : "Connect Local VPN",
                       id: "settings.jit.dev.vpn", icon: "network",
                       line: "Reaches this device's developer services.",
                       info: "Starts the embedded LocalDevVPN tunnel. Approve the VPN prompt the first time.") {
            Task { await connection.connectVPN() }
        }
        .disabled(busy)

        SettingsButton(connection.jitReady ? "JIT Enabled" : "Enable JIT",
                       id: "settings.jit.dev.enable",
                       icon: connection.jitReady ? "checkmark.circle" : "bolt",
                       line: connection.jitReady ? "Ready for this session." : "Needs Developer Mode and a pairing record.",
                       info: "Connects the local VPN and attaches the debugger from inside ARMSX2. The first run may download a Developer Disk Image.") {
            connection.enableJIT()
        }
        .disabled(busy || connection.jitReady || !connection.hasPairing)

        SettingsToggle("Enable JIT on Launch", id: "settings.jit.dev.auto", isOn: $connection.autoEnableJIT,
                       line: "Uses the saved pairing record each time ARMSX2 starts and before a game boots.",
                       default: true)

        if !connection.status.isEmpty || (!pairing.isRunning && !pairing.status.isEmpty) {
            SettingsNote(connection.status.isEmpty ? pairing.status : connection.status)
        } else if pairing.isRunning {
            SettingsNote(pairing.status)
        }
        #endif
    }

    private var statusTitle: String {
        if connection.isEnabling { return "Enabling JIT…" }
        if connection.jitReady { return "JIT Enabled" }
        return connection.hasPairing ? "Paired" : "Not Paired"
    }

    private var statusLine: String {
        if connection.isEnabling { return "Keep ARMSX2 open." }
        if connection.jitReady { return "ARMSX2 enabled JIT without StikDebug." }
        if connection.hasPairing { return "Tap Enable JIT, or turn on Enable JIT on Launch." }
        if LocalDevicePairing.isSupported { return "Pair this device or import a pairing record." }
        return "Import this device's pairing record."
    }
}
