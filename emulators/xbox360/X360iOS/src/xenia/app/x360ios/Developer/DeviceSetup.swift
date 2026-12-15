import SwiftUI
import UniformTypeIdentifiers
#if !targetEnvironment(simulator)
import idevice
#endif

@objc(X360DeviceSetup)
@MainActor
final class DeviceSetup: NSObject {
    @objc(makeControllerWithCompletion:)
    static func makeController(completion: (() -> Void)?) -> UIViewController {
        let controller = UIHostingController(rootView: DeviceSetupView(completion: completion))
        controller.title = "Developer Connection"
        return controller
    }

    @objc static func registerPairing() {
        #if !targetEnvironment(simulator)
        _ = LocalDevicePairing.shared
        #endif
    }

    @objc static var isEnablingJIT: Bool { DeviceConnection.shared.isEnabling }

    @objc(startAutomaticJITForGameLaunch:completion:)
    static func startAutomaticJIT(gameLaunch: Bool, completion: @escaping (Bool) -> Void) -> Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return DeviceConnection.shared.startAutomaticJIT(gameLaunch: gameLaunch, completion: completion)
        #endif
    }
}

@MainActor
private final class DeviceConnection: ObservableObject {
    static let shared = DeviceConnection()

    @Published var status = ""
    @Published private(set) var hasPairing = false
    @Published private(set) var isEnabling = false
    @Published private(set) var jitReady = false
    @Published private(set) var vpnConnected = false
    @Published private(set) var connectingVPN = false

    #if !targetEnvironment(simulator)
    private static let autoEnableJITKey = "X360AutoEnableJIT"
    @Published var autoEnableJIT = UserDefaults.standard.object(forKey: autoEnableJITKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoEnableJIT, forKey: Self.autoEnableJITKey)
            if autoEnableJIT {
                triedSavedPairing = false
                X360EvaluateStartupJIT()
            }
        }
    }

    private var triedSavedPairing = false
    private var deferredGameLaunch = false
    private var session: JITHelperSession?

    private var recordURL: URL {
        URL.applicationSupportDirectory.appending(path: "device-pairing.plist")
    }

    private init() { hasPairing = FileManager.default.fileExists(atPath: recordURL.path) }

    func saveRecord(_ data: Data) throws {
        guard !data.isEmpty, data.count <= 1_048_576 else {
            throw SetupError.message("Choose a valid pairing record for this device.")
        }
        var record: OpaquePointer?
        let error = data.withUnsafeBytes { bytes in
            rp_pairing_file_from_bytes(bytes.bindMemory(to: UInt8.self).baseAddress, UInt(bytes.count), &record)
        }
        defer { rp_pairing_file_free(record) }
        if let error {
            idevice_error_free(error)
            throw SetupError.message("Choose a valid remote pairing record for this device.")
        }
        try FileManager.default.createDirectory(at: recordURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: recordURL, options: [.atomic, .completeFileProtection])
        var protectedURL = recordURL
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try protectedURL.setResourceValues(resources)
        hasPairing = true
        triedSavedPairing = false
        // The pairing controller publishes its final state after saving the record.
        Task { X360EvaluateStartupJIT() }
    }

    func importRecord(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            var coordinationError: NSError?
            var readResult: Result<Data, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges,
                                           error: &coordinationError) { source in
                readResult = Result {
                    let input = try FileHandle(forReadingFrom: source)
                    defer { try? input.close() }
                    return try input.read(upToCount: 1_048_577) ?? Data()
                }
            }
            if let coordinationError { throw coordinationError }
            guard let readResult else { throw CocoaError(.fileReadUnknown) }
            try saveRecord(readResult.get())
            status = "Pairing record saved."
        } catch {
            status = error.localizedDescription
        }
    }

    func forgetRecord() {
        do {
            if hasPairing { try FileManager.default.removeItem(at: recordURL) }
            hasPairing = false
            status = "Pairing record removed."
        } catch {
            status = error.localizedDescription
        }
    }

    func connectVPN() async {
        guard !connectingVPN else { return }
        connectingVPN = true
        defer { connectingVPN = false }
        do {
            status = "Connecting the local VPN…"
            try await LocalTunnel.connect()
            vpnConnected = true
            status = "Local VPN connected."
        } catch {
            vpnConnected = false
            status = error.localizedDescription
        }
    }

    func startAutomaticJIT(gameLaunch: Bool, completion: @escaping (Bool) -> Void) -> Bool {
        if isEnabling { return true }
        guard autoEnableJIT, hasPairing, !connectingVPN,
              !LocalDevicePairing.shared.isRunning, !X360JITIsUsable() else { return false }
        // Startup is tried once. A new game request can retry a failed startup
        // or replace a debugger that detached while the app was open.
        guard gameLaunch || deferredGameLaunch || !triedSavedPairing else { return false }
        // A cold shortcut may arrive before sceneDidBecomeActive. Keep its launch
        // queued and let the scene callback start JIT when the app is active.
        guard UIApplication.shared.applicationState == .active else {
            deferredGameLaunch = deferredGameLaunch || gameLaunch
            return true
        }
        startJIT(completion: completion)
        return true
    }

    func startJIT(completion: @escaping (Bool) -> Void) {
        guard !isEnabling, !connectingVPN, !LocalDevicePairing.shared.isRunning else { return }
        if X360JITIsUsable() {
            jitReady = true
            completion(true)
            return
        }
        guard hasPairing else {
            status = "Pair this device or import a pairing record first."
            return
        }
        triedSavedPairing = true
        deferredGameLaunch = false
        isEnabling = true
        Task {
            let enabled = await enableJIT()
            isEnabling = false
            completion(enabled)
        }
    }

    private func enableJIT() async -> Bool {
        do {
            await connectVPN()
            guard vpnConnected else { return false }
            status = "Starting the developer session…"
            session?.close()
            let helper = try await JITHelperSession(pairingData: Data(contentsOf: recordURL)) {
                if self.isEnabling { self.status = $0 }
            }
            session = helper
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(480)
            while clock.now < deadline {
                if X360JITIsUsable() {
                    // The helper stays alive until the emulator prepares its JIT region.
                    jitReady = true
                    status = "JIT is ready for this app session."
                    return true
                }
                if let result = helper.result {
                    if case .failed(let message) = result { throw SetupError.message(message) }
                    throw SetupError.message("The debugger closed before JIT became available.")
                }
                try await Task.sleep(for: .milliseconds(150))
            }
            throw SetupError.message("JIT setup timed out. Check Developer Mode and try again.")
        } catch {
            session?.close()
            session = nil
            status = error.localizedDescription
            return false
        }
    }

    func refresh() async {
        jitReady = X360JITIsUsable()
        if !connectingVPN { vpnConnected = await LocalTunnel.isConnected() }
    }
    #endif
}

private struct DeviceSetupView: View {
    @ObservedObject private var connection = DeviceConnection.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var importing = false
    #if !targetEnvironment(simulator)
    @ObservedObject private var pairing = LocalDevicePairing.shared
    #endif
    var completion: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("Developer Connection", systemImage: "iphone.gen3")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                #if targetEnvironment(simulator)
                Text("Device pairing, VPN, and JIT require an iPhone or iPad.")
                    .foregroundStyle(.secondary)
                #else
                connectionCard
                Toggle("Enable JIT on Launch", isOn: $connection.autoEnableJIT)
                    .padding(16)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
                if pairing.isRunning {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(pairing.status)
                        if let pin = pairing.pin {
                            Text(pin).font(.title.monospacedDigit().weight(.semibold))
                                .privacySensitive().accessibilityLabel("Pairing code \(pin)")
                        }
                        Button("Cancel Pairing", role: .cancel, action: pairing.cancel)
                            .buttonStyle(.glass)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
                }
                if !connection.status.isEmpty || (!pairing.isRunning && !pairing.status.isEmpty) {
                    Label(connection.status.isEmpty ? pairing.status : connection.status,
                          systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Button("Open StikDebug", systemImage: "arrow.up.right.square") {
                    var request = URLComponents()
                    request.scheme = "stikjit"
                    request.host = "enable-jit"
                    request.queryItems = [.init(name: "bundle-id", value: Bundle.main.bundleIdentifier)]
                    if let url = request.url {
                        openURL(url) { accepted in
                            if !accepted { connection.status = "StikDebug is unavailable." }
                        }
                    }
                }
                .disabled(connection.isEnabling || pairing.isRunning)
                #endif
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        #if !targetEnvironment(simulator)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): connection.importRecord(url)
            case .failure(let error): connection.status = error.localizedDescription
            }
        }
        .task(id: scenePhase) { if scenePhase == .active { await connection.refresh() } }
        #endif
    }

    #if !targetEnvironment(simulator)
    private var connectionCard: some View {
        VStack(spacing: 0) {
            if #available(iOS 27.0, *) {
                row(connection.hasPairing ? "Pair Again" : "Pair This Device",
                    detail: "Approve in iOS Developer Mode", icon: "iphone.gen3") {
                    connection.status = ""
                    pairing.start {
                        try connection.saveRecord($0)
                        connection.status = "Device paired."
                    }
                }
                Divider().padding(.leading, 56)
            }
            row("Pairing Record", detail: connection.hasPairing ? "Saved · Tap to replace" : "Import from Files",
                icon: "doc") { importing = true }
                .contextMenu {
                    if connection.hasPairing {
                        Button("Forget Pairing Record", role: .destructive, action: connection.forgetRecord)
                    }
                }
            Divider().padding(.leading, 56)
            row(connection.vpnConnected ? "Local VPN Connected" : "Connect Local VPN",
                detail: "Local developer services", icon: "network") {
                Task { await connection.connectVPN() }
            }
            Divider().padding(.leading, 56)
            row(connection.jitReady ? "JIT Enabled" : "Enable JIT",
                detail: connection.jitReady ? "Ready for this app session" : "Requires Developer Mode and pairing",
                icon: connection.jitReady ? "checkmark.circle" : "bolt") {
                connection.startJIT { enabled in
                    if enabled { completion?() }
                }
            }
            .disabled(connection.jitReady && completion == nil)
        }
        .disabled(pairing.isRunning || connection.isEnabling || connection.connectingVPN)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22))
    }
    #endif

    private func row(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundStyle(.tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
