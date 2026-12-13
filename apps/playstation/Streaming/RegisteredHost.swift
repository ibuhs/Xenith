// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Host data models matching Android's RegisteredHost, ManualHost, DisplayHost

import Foundation
import os.log

private let hostLog = OSLog(subsystem: "com.pylux.stream", category: "HostStore")

// MARK: - RegisteredHost (persisted, matches Android's RegisteredHost entity)

struct RegisteredHost: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var target: Int              // ChiakiTarget value (e.g. 1000100 for PS5)
    var apSsid: String?
    var apBssid: String?
    var apKey: String?
    var apName: String?
    var serverMac: Data          // 6 bytes
    var serverNickname: String?
    var rpRegistKey: Data        // 16 bytes (CHIAKI_SESSION_AUTH_SIZE)
    var rpKeyType: Int
    var rpKey: Data              // 16 bytes

    var isPS5: Bool { target >= 1_000_000 }

    /// MAC address formatted as XX:XX:XX:XX:XX:XX
    var serverMacString: String {
        serverMac.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}
