import SwiftUI

private struct NearbyConsole: Identifiable, Sendable {
    let id: String
    let name: String
    let kind: ConsoleKind
    let isInRestMode: Bool
}

struct PairConsoleView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var remote: RemotePlayStore
    let accountSession: String

    @State private var address = ""
    @State private var kind = ConsoleKind.ps5
    @State private var accountID = ""
    @State private var code = ""
    @State private var isLookingUpAccount = false
    @State private var accountLookup: Task<Void, Never>?
    @State private var accountError: String?
    @State private var nearby: [NearbyConsole] = []
    @State private var discovery: Task<Void, Never>?

    private var hostname: String { address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var pairingCode: UInt32? {
        let digits = code.filter { !$0.isWhitespace }
        return digits.utf8.count == 8 && digits.utf8.allSatisfy { 48...57 ~= $0 } ? UInt32(digits) : nil
    }

    private var accountBytes: Data? {
        let input = accountID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = Data(base64Encoded: input), data.count == 8, data.contains(where: { $0 != 0 }) { return data }
        guard let numeric = RemoteAccount.parseNumericAccountID(input), numeric != 0 else { return nil }
        return RemoteAccount.accountIDBytes(numeric)
    }

    private var validHostname: Bool {
        !hostname.isEmpty && hostname.utf8.count <= 253 && hostname.utf8.allSatisfy {
            (97...122 ~= $0) || (48...57 ~= $0) || $0 == 45 || $0 == 46
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if discovery != nil && nearby.isEmpty {
                        ProgressView("Looking for consoles…")
                    } else if nearby.isEmpty {
                        Text("No consoles found. Check that Remote Play is enabled, the console is awake, and both devices are on the same network.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(nearby) { console in
                        Button {
                            kind = console.kind
                            address = console.id
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(console.name).foregroundStyle(.primary)
                                    Text(console.isInRestMode ? "\(console.kind.rawValue) · Rest Mode" : console.kind.rawValue)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if hostname == console.id {
                                    Image(systemName: "checkmark")
                                        .accessibilityLabel("Selected")
                                }
                            }
                        }
                    }
                    Button("Search Again", systemImage: "arrow.clockwise", action: findConsoles)
                        .disabled(discovery != nil)
                } header: {
                    Text("Nearby Consoles")
                }
                .disabled(remote.isPairing)

                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(ConsoleKind.allCases) { kind in Text(kind.rawValue).tag(kind) }
                    }
                    TextField("Console IP address or hostname", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("Console")
                } footer: {
                    Text("You can also enter the IP address from your console’s Network settings.")
                }
                .disabled(remote.isPairing)

                Section {
                    TextField("Account ID", text: $accountID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !accountSession.isEmpty {
                        Button("Use Signed-In Account", action: fetchAccountID)
                            .disabled(isLookingUpAccount || remote.isPairing)
                    }
                    if isLookingUpAccount { ProgressView("Looking up account…") }
                    if let accountError { Text(accountError).foregroundStyle(.secondary) }
                } header: {
                    Text("PlayStation account")
                } footer: {
                    Text("Enter your numeric or Base64 account ID. Sign in from Remote Play to look it up automatically.")
                }
                .disabled(remote.isPairing)

                Section {
                    TextField("8-digit code", text: $code)
                        .keyboardType(.numberPad)
                } header: {
                    Text("Link code")
                } footer: {
                    Text(kind == .ps5
                        ? "On PS5, open Settings → System → Remote Play → Link Device."
                        : "On PS4, open Settings → Remote Play Connection Settings → Add Device.")
                }
                .disabled(remote.isPairing)

                if remote.isPairing {
                    ProgressView("Pairing console…")
                }
                if let error = remote.pairingError {
                    Section { Text(error).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Pair a Console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Pair") {
                        guard let pairingCode, let accountBytes else { return }
                        remote.pair(hostname, kind: kind, pin: pairingCode, accountID: accountBytes) { dismiss() }
                    }
                    .disabled(!validHostname || accountBytes == nil || pairingCode == nil || remote.isPairing || isLookingUpAccount)
                }
            }
        }
        .onAppear(perform: findConsoles)
        .onDisappear {
            discovery?.cancel()
            discovery = nil
            accountLookup?.cancel()
            remote.cancelPairing()
        }
    }

    private func findConsoles() {
        guard discovery == nil else { return }
        discovery = Task {
            let results = await Task.detached(priority: .userInitiated) {
                PyluxDiscoveryService.nearbyConsoles().compactMap { host -> NearbyConsole? in
                    guard let address = host.hostAddr else { return nil }
                    let kind: ConsoleKind = host.isPS5 ? .ps5 : .ps4
                    return NearbyConsole(
                        id: address,
                        name: host.hostName.flatMap { $0.isEmpty ? nil : $0 } ?? kind.rawValue,
                        kind: kind,
                        isInRestMode: host.state == .standby
                    )
                }
            }.value
            guard !Task.isCancelled else { return }
            nearby = results.sorted {
                ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id)
            }
            discovery = nil
            if address.isEmpty, nearby.count == 1, let console = nearby.first {
                kind = console.kind
                address = console.id
            }
        }
    }

    private func fetchAccountID() {
        guard !isLookingUpAccount else { return }
        isLookingUpAccount = true
        accountError = nil
        accountLookup = Task {
            defer { isLookingUpAccount = false }
            do {
                let credentials = try await remote.account.credentials(for: accountSession)
                try Task.checkCancellation()
                accountID = credentials.accountID.base64EncodedString()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                accountError = error.localizedDescription
            }
        }
    }
}
