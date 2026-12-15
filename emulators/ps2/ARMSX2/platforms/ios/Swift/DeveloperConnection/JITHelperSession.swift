// JITHelperSession.swift — runs StikJIT in the JIT helper extension against this process
// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Lintra (ubuntuiOS) by way of X360iOS.
//
// A debugger cannot attach to the process it runs in, so StikJIT lives in an
// ExtensionKit helper. The helper attaches to ARMSX2, runs the JIT script and
// answers the brk #0xf00d (universal) or brk #0x69 (legacy) requests that
// DarwinMisc::MmapCodeDualMap makes when it prepares the JIT region.

#if ARMSX2_DEVELOPER_CONNECTION
import ExtensionFoundation
import Foundation

@available(iOS 26.0, *)
extension AppExtensionPoint {
    @Definition
    static var armsx2JIT: AppExtensionPoint {
        Name("ARMSX2JIT")
        UserInterface(false)
        Scope(restriction: .application)
    }
}

@available(iOS 26.0, *)
@MainActor
final class JITHelperSession {
    enum Result {
        case finished
        case failed(String)
    }

    private let process: AppExtensionProcess
    private let connection: NSXPCConnection
    private(set) var result: Result?

    private static var helperBundleIdentifier: String? {
        Bundle(url: Bundle.main.bundleURL.appendingPathComponent("Extensions/ARMSX2JITHelper.appex"))?
            .bundleIdentifier
    }

    init(pairingData: Data, script: String, update: @escaping @MainActor @Sendable (String) -> Void) async throws {
        guard let helperID = Self.helperBundleIdentifier else {
            throw DeveloperConnectionError.message("The JIT helper is missing from this build. Use StikDebug instead.")
        }
        let monitor = try await AppExtensionPoint.Monitor(appExtensionPoint: .armsx2JIT)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while !monitor.identities.contains(where: { $0.bundleIdentifier == helperID }), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let helper = monitor.identities.first(where: { $0.bundleIdentifier == helperID }) else {
            throw DeveloperConnectionError.message(
                "iOS could not find the JIT helper. Install ARMSX2 and its extensions with matching bundle identifiers.")
        }
        let process = try await AppExtensionProcess(configuration: .init(appExtensionIdentity: helper))
        let connection: NSXPCConnection
        do {
            connection = try process.makeXPCConnection()
        } catch {
            process.invalidate()
            throw error
        }
        self.process = process
        self.connection = connection

        connection.exportedInterface = NSXPCInterface(with: ARMSX2JITClient.self)
        connection.exportedObject = Callbacks(update: update)
        connection.remoteObjectInterface = NSXPCInterface(with: ARMSX2JITService.self)
        connection.invalidationHandler = { @Sendable [weak self] in
            Task { @MainActor in
                guard let self, self.result == nil else { return }
                self.result = .failed("The JIT helper disconnected. Try again.")
            }
        }
        connection.activate()

        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ @Sendable [weak self] error in
            let message = error.localizedDescription
            Task { @MainActor in self?.result = .failed(message) }
        }) as? ARMSX2JITService else {
            close()
            throw DeveloperConnectionError.message("The JIT helper is unavailable. Try again.")
        }
        proxy.enableJIT(pairingData: pairingData, script: script) { @Sendable [weak self] error in
            Task { @MainActor in
                self?.result = error.map(Result.failed) ?? .finished
            }
        }
    }

    func close() {
        connection.invalidate()
        process.invalidate()
    }

    private final class Callbacks: NSObject, ARMSX2JITClient, @unchecked Sendable {
        private let update: @MainActor @Sendable (String) -> Void

        init(update: @escaping @MainActor @Sendable (String) -> Void) {
            self.update = update
        }

        func updateJITStatus(_ status: String) {
            let update = self.update
            Task { @MainActor in update(status) }
        }
    }
}
#endif
