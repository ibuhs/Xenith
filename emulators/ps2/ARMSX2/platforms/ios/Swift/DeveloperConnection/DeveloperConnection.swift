// DeveloperConnection.swift — in-app JIT: pairing record, LocalDevVPN tunnel and the StikJIT helper
// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Lintra (ubuntuiOS) by way of X360iOS.
//
// Enabling JIT goes: local VPN up → JIT helper attaches StikJIT to ARMSX2 →
// CS_DEBUGGED appears → ARMSX2 prepares its JIT region (brk #0xf00d / #0x69)
// while the debugger is still attached → the script detaches. On devices
// without TXM StikJIT attaches and detaches without a script.

import Foundation
import Observation
import UIKit
#if ARMSX2_DEVELOPER_CONNECTION
import idevice
#endif

extension Notification.Name {
    /// Asks the scene to set up the idle VM worker, which allocates the JIT region.
    static let ARMSX2iOSPrepareJITRegion = Notification.Name("ARMSX2iOSPrepareJITRegion")
}

@MainActor
@Observable
final class DeveloperConnection {
    static let shared = DeveloperConnection()

    var status = ""
    private(set) var hasPairing = false
    private(set) var isEnabling = false
    private(set) var vpnConnected = false
    private(set) var connectingVPN = false
    private(set) var jitReady = false

    private static let autoEnableJITKey = "ARMSX2AutoEnableJIT"
    var autoEnableJIT: Bool = UserDefaults.standard.object(forKey: autoEnableJITKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoEnableJIT, forKey: Self.autoEnableJITKey) }
    }

    /// Whether this build carries the helper and the tunnel, and iOS can run them.
    static var isSupported: Bool {
        #if ARMSX2_DEVELOPER_CONNECTION
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    @ObservationIgnored private var session: AnyObject?
    @ObservationIgnored private var triedAutomatic = false
    @ObservationIgnored private var waiters: [(Bool) -> Void] = []

    private var recordURL: URL {
        URL.applicationSupportDirectory.appending(path: "device-pairing.plist")
    }

    private init() {
        hasPairing = FileManager.default.fileExists(atPath: recordURL.path)
    }

    private static func log(_ message: String) {
        print("[ARMSX2 iOS] DeveloperConnection \(message)")
    }

    // MARK: Pairing record

    func saveRecord(_ data: Data) throws {
        #if ARMSX2_DEVELOPER_CONNECTION
        guard !data.isEmpty, data.count <= 1_048_576 else {
            throw DeveloperConnectionError.message("Choose a valid pairing record for this device.")
        }
        var record: OpaquePointer?
        let error = data.withUnsafeBytes { bytes in
            rp_pairing_file_from_bytes(bytes.bindMemory(to: UInt8.self).baseAddress, UInt(bytes.count), &record)
        }
        defer { rp_pairing_file_free(record) }
        if let error {
            idevice_error_free(error)
            throw DeveloperConnectionError.message("Choose a valid remote pairing record for this device.")
        }
        try FileManager.default.createDirectory(at: recordURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: recordURL, options: [.atomic, .completeFileProtection])
        var protectedURL = recordURL
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try protectedURL.setResourceValues(resources)
        hasPairing = true
        triedAutomatic = false
        #else
        throw DeveloperConnectionError.message("In-app JIT is not available in this build.")
        #endif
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

    // MARK: Local VPN

    func connectVPN() async {
        #if ARMSX2_DEVELOPER_CONNECTION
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
        #endif
    }

    func refresh() async {
        jitReady = ARMSX2Bridge.isJITAvailable()
        #if ARMSX2_DEVELOPER_CONNECTION
        if !connectingVPN { vpnConnected = await LocalTunnel.isConnected() }
        #endif
    }

    // MARK: JIT

    /// Starts in-app JIT once per launch when it is set up. Returns true when it started
    /// or is already running, so the caller does not also open StikDebug.
    @discardableResult
    func startAutomaticJIT(reason: String) -> Bool {
        guard Self.isSupported, autoEnableJIT, hasPairing, !ARMSX2Bridge.isJITAvailable() else { return false }
        if isEnabling { return true }
        guard !triedAutomatic, !LocalDevicePairing.isRunningNow else { return false }
        guard UIApplication.shared.applicationState == .active else { return false }
        triedAutomatic = true
        Self.log("automatic start reason=\(reason)")
        enableJIT()
        return true
    }

    /// For a game boot without JIT. Returns false when in-app JIT is not set up, so the
    /// caller can show its usual prompt; otherwise `completion` reports the outcome.
    func enableJITForGameBoot(completion: @escaping (Bool) -> Void) -> Bool {
        guard Self.isSupported, autoEnableJIT, hasPairing, !LocalDevicePairing.isRunningNow else { return false }
        enableJIT(completion: completion)
        return true
    }

    func enableJIT(completion: ((Bool) -> Void)? = nil) {
        if ARMSX2Bridge.isJITAvailable() {
            jitReady = true
            completion?(true)
            return
        }
        if let completion { waiters.append(completion) }
        guard !isEnabling else { return }
        guard Self.isSupported else {
            status = "In-app JIT needs iOS 26 or later. Use StikDebug instead."
            finish(false)
            return
        }
        guard hasPairing else {
            status = "Pair this device or import a pairing record first."
            finish(false)
            return
        }
        guard !connectingVPN, !LocalDevicePairing.isRunningNow else {
            finish(false)
            return
        }
        isEnabling = true
        Task {
            let enabled = await run()
            isEnabling = false
            finish(enabled)
        }
    }

    private func finish(_ enabled: Bool) {
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0(enabled) }
    }

    private func run() async -> Bool {
        #if ARMSX2_DEVELOPER_CONNECTION
        guard #available(iOS 26.0, *) else { return false }
        do {
            await connectVPN()
            guard vpnConnected else { return false }
            status = "Starting the developer session…"
            (session as? JITHelperSession)?.close()
            session = nil
            let script = SettingsStore.shared.jitScriptProtocol.rawValue
            let helper = try await JITHelperSession(pairingData: Data(contentsOf: recordURL), script: script) {
                [weak self] message in
                guard let self, self.isEnabling else { return }
                self.status = message
            }
            session = helper
            Self.log("helper started script=\(script)")

            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(480)
            while clock.now < deadline {
                if ARMSX2Bridge.isJITAvailable() {
                    // On TXM devices the debugger stays attached until ARMSX2 asks it to
                    // prepare the JIT region, so set the region up now.
                    NotificationCenter.default.post(name: .ARMSX2iOSPrepareJITRegion, object: nil)
                    jitReady = true
                    status = "JIT is enabled for this session."
                    Self.log("JIT available")
                    watch(helper)
                    return true
                }
                if let result = helper.result {
                    if case .failed(let message) = result { throw DeveloperConnectionError.message(message) }
                    throw DeveloperConnectionError.message("The debugger closed before JIT became available.")
                }
                try await Task.sleep(for: .milliseconds(250))
            }
            throw DeveloperConnectionError.message("JIT setup timed out. Check Developer Mode and try again.")
        } catch {
            (session as? JITHelperSession)?.close()
            session = nil
            status = error.localizedDescription
            Self.log("failed: \(error.localizedDescription)")
            return false
        }
        #else
        return false
        #endif
    }

    #if ARMSX2_DEVELOPER_CONNECTION
    /// Keeps the helper alive until its script detaches; closing it earlier would drop
    /// the debugger before the JIT region is prepared.
    @available(iOS 26.0, *)
    private func watch(_ helper: JITHelperSession) {
        Task {
            while helper.result == nil {
                try? await Task.sleep(for: .milliseconds(500))
            }
            if case .failed(let message) = helper.result {
                Self.log("helper ended: \(message)")
            } else {
                Self.log("helper finished")
            }
            if session === helper {
                helper.close()
                session = nil
            }
        }
    }
    #endif
}

#if ARMSX2_DEVELOPER_CONNECTION
extension LocalDevicePairing {
    static var isRunningNow: Bool { shared.isRunning }
}
#else
enum LocalDevicePairing {
    static var isRunningNow: Bool { false }
    static var isSupported: Bool { false }
}
#endif

/// Called from AppDelegate before launch finishes: iOS requires background task
/// handlers to be registered by then.
@objc(ARMSX2DeveloperConnectionLaunch)
@MainActor
final class DeveloperConnectionLaunch: NSObject {
    @objc static func registerBackgroundTasks() {
        #if ARMSX2_DEVELOPER_CONNECTION
        _ = LocalDevicePairing.shared
        #endif
    }
}
