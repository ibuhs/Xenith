import Combine
import Foundation

enum ConsoleKind: String, Codable, CaseIterable, Identifiable {
    case ps5 = "PS5"
    case ps4 = "PS4"

    var id: Self { self }
    var registrationTarget: PyluxRegistTarget { self == .ps5 ? .PS5 : .PS4_GE8 }
}

struct PairedConsole: Identifiable, Codable {
    let id: UUID
    let address: String
    let kind: ConsoleKind
    let accountID: Data
    let registration: RegisteredHost

    var name: String { registration.serverNickname ?? kind.rawValue }
}

struct OnlineConsole: Identifiable, Sendable {
    let id: String
    let name: String
}

struct OnlineSelection: Identifiable {
    let id = UUID()
    let console: PairedConsole
    let devices: [OnlineConsole]
    let credentials: RemoteAccount.Credentials
}

@MainActor
final class RemotePlayStore: ObservableObject {
    @Published private(set) var consoles: [PairedConsole]
    @Published private(set) var isPairing = false
    @Published private(set) var pairingError: String?
    @Published private(set) var isLookingUpConsole = false
    @Published var connection: StreamConnectInfo?
    @Published var onlineSelection: OnlineSelection?
    @Published var message: String?

    let account = RemoteAccount()
    private var pairingID: UUID?
    private var pairingService: PyluxRegistService?
    private var lookup: Task<Void, Never>?
    private var lookupID: UUID?

    init() {
        consoles = SecureStore.shared.remoteConsolesData
            .flatMap { try? JSONDecoder().decode([PairedConsole].self, from: $0) } ?? []
    }

    func pair(_ address: String, kind: ConsoleKind, pin: UInt32, accountID: Data, onSuccess: @escaping () -> Void) {
        guard !isPairing else { return }
        let attempt = UUID()
        pairingID = attempt
        isPairing = true
        pairingError = nil

        let info = PyluxRegistInfo()
        info.host = address
        info.target = kind.registrationTarget
        info.broadcast = false
        info.psnAccountId = accountID
        info.pin = pin

        pairingService = PyluxRegistService(info: info) { [weak self] result, response, log in
            guard let self, pairingID == attempt else { return }
            pairingID = nil
            isPairing = false
            pairingService = nil

            guard result == .success, let response, response.rpRegistKey.count == 16, response.rpKey.count == 16 else {
                if log?.localizedCaseInsensitiveContains("invalid pin") == true {
                    pairingError = "The console rejected the link code. Generate a new code on the console and try again."
                } else if log?.localizedCaseInsensitiveContains("invalid psn id") == true {
                    pairingError = "The console rejected the PlayStation account ID. Use the account that opened the Link Device screen."
                } else {
                    pairingError = "The console couldn’t pair. Check Local Network access for this app, make sure the console is awake, and generate a fresh link code."
                }
                return
            }

            let registration = RegisteredHost(
                target: response.target,
                serverMac: response.serverMac,
                serverNickname: response.serverNickname,
                rpRegistKey: response.rpRegistKey,
                rpKeyType: Int(response.rpKeyType),
                rpKey: response.rpKey
            )
            var updated = consoles
            let index = updated.firstIndex { $0.registration.serverMac == registration.serverMac && $0.accountID == accountID }
            let id = index.map { updated[$0].id } ?? UUID()
            let paired = PairedConsole(id: id, address: address, kind: kind, accountID: accountID, registration: registration)
            if let index { updated[index] = paired } else { updated.append(paired) }
            guard save(updated) else {
                pairingError = "The console paired, but its keys couldn’t be saved. Try pairing again with a fresh link code."
                return
            }
            onSuccess()
        }
    }

    func cancelPairing() {
        pairingID = nil
        pairingService?.cancel()
        pairingService = nil
        isPairing = false
        pairingError = nil
    }

    func playLocally(_ console: PairedConsole) {
        connection = connectInfo(for: console, address: console.address)
    }

    func playOnline(_ console: PairedConsole, accountSession: String) {
        guard lookup == nil else { return }
        let attempt = UUID()
        lookupID = attempt
        isLookingUpConsole = true

        lookup = Task { [weak self] in
            guard let self else { return }
            defer {
                if lookupID == attempt {
                    lookup = nil
                    lookupID = nil
                    isLookingUpConsole = false
                }
            }

            do {
                let credentials = try await account.credentials(for: accountSession)
                try Task.checkCancellation()
                guard credentials.accountID == console.accountID else {
                    message = "Sign in with the PlayStation account you used to pair this console."
                    return
                }

                if console.kind == .ps4 {
                    // Chiaki selects the primary PS4 on the signed-in account. PSN does not supply
                    // a PS4 device ID ahead of the wakeup request, so it expects a placeholder.
                    connectOnline(console, deviceID: String(repeating: "41", count: 32), credentials: credentials)
                    return
                }

                let devices = await Task.detached(priority: .userInitiated) {
                    PyluxHolepunchSession.listDevices(withToken: credentials.accessToken, consoleType: .PS5)?
                        .filter { $0.remoteplayEnabled && $0.deviceUid.count == 32 }
                        .map { OnlineConsole(id: $0.duidHex, name: $0.deviceName) }
                }.value
                try Task.checkCancellation()

                guard let devices else {
                    message = "PlayStation Network couldn’t list your consoles. Sign in again or try another network."
                    return
                }
                guard !devices.isEmpty else {
                    message = "No PS5 with Remote Play enabled is linked to this PlayStation account."
                    return
                }
                let matches = devices.filter { $0.name == console.registration.serverNickname }
                if matches.count == 1 {
                    connectOnline(console, deviceID: matches[0].id, credentials: credentials)
                } else {
                    onlineSelection = OnlineSelection(console: console, devices: devices, credentials: credentials)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                message = error is RemoteAccount.SignInError ? error.localizedDescription : "Couldn’t connect to PlayStation Network. Try signing in again."
            }
        }
    }

    func select(_ device: OnlineConsole, for selection: OnlineSelection) {
        onlineSelection = nil
        connectOnline(selection.console, deviceID: device.id, credentials: selection.credentials)
    }

    func accountChanged() {
        cancelLookup()
        onlineSelection = nil
        Task { await account.clear() }
    }

    func cancelLookup() {
        lookup?.cancel()
        lookup = nil
        lookupID = nil
        isLookingUpConsole = false
    }

    func wake(_ console: PairedConsole) {
        let data = console.registration.rpRegistKey.prefix(while: { $0 != 0 })
        guard let key = String(data: data, encoding: .ascii), let credential = UInt64(key, radix: 16) else {
            message = "Couldn’t send a wake request. Pair this console again."
            return
        }
        Task.detached(priority: .userInitiated) {
            PyluxDiscoveryService.wakeupHost(console.address, credential: credential, ps5: console.kind == .ps5)
        }
        message = "Wake requested for \(console.name). Give the console a moment, then connect."
    }

    func forget(_ console: PairedConsole) {
        if !save(consoles.filter { $0.id != console.id }) {
            message = "Couldn’t remove this console. Try again."
        }
    }

    private func save(_ updated: [PairedConsole]) -> Bool {
        guard let data = try? JSONEncoder().encode(updated), SecureStore.shared.saveRemoteConsoles(data) else {
            return false
        }
        consoles = updated
        return true
    }

    private func connectOnline(_ console: PairedConsole, deviceID: String, credentials: RemoteAccount.Credentials) {
        var play = connectInfo(for: console, address: "")
        play.duid = deviceID
        play.psnToken = credentials.accessToken
        play.psnAccountId = credentials.accountID.base64EncodedString()
        connection = play
    }

    private func connectInfo(for console: PairedConsole, address: String) -> StreamConnectInfo {
        let prefs = StreamPreferences.load()
        let resolution = prefs.resolution
        return StreamConnectInfo(
            host: address,
            ps5: console.kind == .ps5,
            registKey: console.registration.rpRegistKey,
            morning: console.registration.rpKey,
            videoWidth: UInt32(resolution.width),
            videoHeight: UInt32(resolution.height),
            videoMaxFps: UInt32(prefs.fps),
            videoBitrate: UInt32(prefs.effectiveBitrate),
            videoCodec: console.kind == .ps5 ? prefs.codec : 0
        )
    }
}
