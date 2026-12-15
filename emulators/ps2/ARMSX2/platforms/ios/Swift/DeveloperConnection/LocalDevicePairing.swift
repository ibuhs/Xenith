// LocalDevicePairing.swift — "Pair with ARMSX2" in Settings → Developer Mode (iOS 27)
// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Lintra (ubuntuiOS) by way of X360iOS.

#if ARMSX2_DEVELOPER_CONNECTION
import BackgroundTasks
import Foundation
import Observation
import UIKit
import UserNotifications

@MainActor
@Observable
final class LocalDevicePairing {
    static let shared = LocalDevicePairing()

    private(set) var isRunning = false
    private(set) var status = ""
    private(set) var pin: String?

    @ObservationIgnored private let taskID = "\(Bundle.main.bundleIdentifier ?? "").pairing"
    @ObservationIgnored private let notificationID = "armsx2.local-pairing"
    @ObservationIgnored private var attempt: UUID?
    @ObservationIgnored private var listener: LocalPairingListener?
    @ObservationIgnored private var service: NetService?
    @ObservationIgnored private var serviceDelegate: ServiceDelegate?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask: AnyObject?
    @ObservationIgnored private var fallbackTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var onPaired: ((Data) throws -> Void)?

    private init() {
        guard #available(iOS 26.0, *) else { return }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
            MainActor.assumeIsolated {
                LocalDevicePairing.shared.adopt(task)
            }
        }
    }

    @available(iOS 26.0, *)
    private func adopt(_ task: BGTask) {
        guard isRunning, let task = task as? BGContinuedProcessingTask else {
            task.setTaskCompleted(success: false)
            return
        }
        backgroundTask = task
        task.progress.totalUnitCount = 3
        task.progress.completedUnitCount = pin == nil ? 1 : 2
        let attempt = self.attempt
        task.expirationHandler = {
            Task { @MainActor in
                let pairing = LocalDevicePairing.shared
                guard pairing.attempt == attempt else { return }
                pairing.finish("Pairing timed out. Try again.")
            }
        }
        updateBackgroundTask()
    }

    static var isSupported: Bool {
        if #available(iOS 27.0, *) { return true }
        return false
    }

    func start(onPaired: @escaping (Data) throws -> Void) {
        guard !isRunning, Self.isSupported else { return }

        let attempt = UUID()
        let listener: LocalPairingListener
        do {
            listener = try LocalPairingListener { pin in
                Task { @MainActor in
                    let pairing = LocalDevicePairing.shared
                    guard pairing.attempt == attempt else { return }
                    pairing.showPIN(pin)
                }
            }
        } catch {
            status = error.localizedDescription
            return
        }

        self.listener = listener
        self.onPaired = onPaired
        self.attempt = attempt
        isRunning = true
        status = "Starting local pairing…"

        let service = NetService(
            domain: "local.", type: LocalPairingListener.serviceType, name: listener.serviceID,
            port: Int32(listener.port)
        )
        let delegate = ServiceDelegate()
        self.service = service
        serviceDelegate = delegate
        service.delegate = delegate
        service.setTXTRecord(listener.txtRecord)
        service.publish()

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        timeout = Task {
            try? await Task.sleep(for: .seconds(300))
            guard !Task.isCancelled else { return }
            finish("Pairing timed out. Try again.")
        }
    }

    fileprivate func didPublish(_ sender: ObjectIdentifier) {
        guard let service, sender == ObjectIdentifier(service), let listener, let attempt else { return }

        status = "In Settings → Privacy & Security → Developer Mode, tap Pair with ARMSX2."
        if #available(iOS 26.0, *) {
            let request = BGContinuedProcessingTaskRequest(
                identifier: taskID, title: "Pair ARMSX2", subtitle: "Waiting for Developer Mode"
            )
            request.strategy = .fail
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                beginFallbackTask(attempt)
            }
        } else {
            beginFallbackTask(attempt)
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try listener.receivePairing() }
            Task { @MainActor in
                let pairing = LocalDevicePairing.shared
                guard pairing.listener === listener else { return }
                do {
                    try pairing.onPaired?(result.get())
                    pairing.finish("")
                } catch {
                    pairing.finish(error.localizedDescription)
                }
            }
        }
    }

    private func beginFallbackTask(_ attempt: UUID) {
        fallbackTask = UIApplication.shared.beginBackgroundTask(withName: "Pair ARMSX2") {
            Task { @MainActor in
                let pairing = LocalDevicePairing.shared
                guard pairing.attempt == attempt else { return }
                pairing.finish("Return to ARMSX2 and try pairing again.")
            }
        }
    }

    fileprivate func didNotPublish(_ sender: ObjectIdentifier) {
        guard let service, sender == ObjectIdentifier(service) else { return }
        finish("Could not advertise pairing. Connect to Wi-Fi and allow Local Network access, then try again.")
    }

    func cancel() {
        guard isRunning else { return }
        finish("Pairing canceled.")
    }

    private func showPIN(_ pin: String) {
        guard isRunning else { return }
        self.pin = pin
        status = "Enter this code in Developer Mode."
        updateBackgroundTask()
        let content = UNMutableNotificationContent()
        content.title = "ARMSX2 pairing code"
        content.body = pin
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: notificationID, content: content, trigger: nil
        ))
    }

    private func updateBackgroundTask() {
        guard #available(iOS 26.0, *),
              let task = backgroundTask as? BGContinuedProcessingTask, let pin else { return }
        task.progress.completedUnitCount = 2
        task.updateTitle("ARMSX2 pairing code", subtitle: pin)
    }

    private func finish(_ status: String) {
        guard isRunning else { return }
        isRunning = false
        attempt = nil
        self.status = status
        pin = nil
        service?.stop()
        service = nil
        serviceDelegate = nil
        listener?.cancel()
        listener = nil
        onPaired = nil
        timeout?.cancel()
        timeout = nil
        if #available(iOS 26.0, *) {
            if let task = backgroundTask as? BGContinuedProcessingTask {
                task.progress.completedUnitCount = status.isEmpty ? 3 : 0
                task.setTaskCompleted(success: status.isEmpty)
                backgroundTask = nil
            } else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
            }
        }
        if fallbackTask != .invalid {
            UIApplication.shared.endBackgroundTask(fallbackTask)
            fallbackTask = .invalid
        }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationID])
    }
}

/// NetService calls back on the main run loop it was published from.
private final class ServiceDelegate: NSObject, NetServiceDelegate {
    func netServiceDidPublish(_ sender: NetService) {
        let id = ObjectIdentifier(sender)
        MainActor.assumeIsolated { LocalDevicePairing.shared.didPublish(id) }
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        let id = ObjectIdentifier(sender)
        MainActor.assumeIsolated { LocalDevicePairing.shared.didNotPublish(id) }
    }
}
#endif
