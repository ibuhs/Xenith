// What Xenith and its widget extension share: the games to go on with, and how a copy stands.
import ActivityKit
import Foundation
import Security

struct CopyActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var line: String
        var share: Double  // less than 0: not known
        var paused: Bool
    }
    var backup: Bool
}

struct WidgetGame: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var console: String
    var when: Double
    var link: URL {
        var parts = URLComponents()
        parts.scheme = "xenith"
        parts.host = "play"
        parts.queryItems = [URLQueryItem(name: "id", value: id)]
        return parts.url ?? URL(string: "xenith://open")!
    }
}

// An app and its extension can share a part of the keychain without an app group, which a personal team would have to
// register. Signed without that, the reads find nothing and the widget only opens Xenith.
enum Shelf {
    private static let service = "org.xenith.widget"

    private static let group: String? = {
        let probe: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "probe",
                                      kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, kSecReturnAttributes: true]
        var found: CFTypeRef?
        var status = SecItemCopyMatching(probe as CFDictionary, &found)
        if status == errSecItemNotFound {
            status = SecItemAdd(probe as CFDictionary, &found)
        }
        // "<team>.<this bundle>": the first group is always the program's own.
        guard status == errSecSuccess, let own = (found as? [CFString: Any])?[kSecAttrAccessGroup] as? String,
              let bundle = Bundle.main.bundleIdentifier, own.hasSuffix(bundle) else { return nil }
        return own.dropLast(bundle.count) + "org.xenith.shared"
    }()

    private static func query(_ name: String) -> [CFString: Any]? {
        guard let group else { return nil }
        return [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecAttrAccessGroup: group]
    }

    static func read(_ name: String) -> Data? {
        guard var query = query(name) else { return nil }
        query[kSecReturnData] = true
        var found: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    @discardableResult
    static func write(_ name: String, _ data: Data?) -> OSStatus {
        guard var query = query(name) else { return errSecMissingEntitlement }
        guard let data else { return SecItemDelete(query as CFDictionary) }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        query[kSecValueData] = data
        query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil)
    }

    static var games: [WidgetGame] {
        read("games").flatMap { try? JSONDecoder().decode([WidgetGame].self, from: $0) } ?? []
    }
}
