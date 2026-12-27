// The Switch part of Xenith: NX2Apple's host (its settings, cheats, saves, controllers and launcher) without its
// app and library, which Xenith's own take the place of.
import Foundation
import Observation
import ShellHost
import ShellUI
import SwiftUI
import UIKit

@MainActor private enum Part {
    static weak var host: (any XenithSwitchHost)?
    static var model: ShellHostModel?
    static var page: UIViewController?
    static var running: String?

    static func log(_ line: String) { host?.switchLog(line) }

    /// Tells Xenith about every later change of the games.
    static func watch() {
        guard let model else { return }
        withObservationTracking { _ = model.details } onChange: {
            Task { @MainActor in
                host?.switchGamesChanged()
                watch()
            }
        }
    }

    /// Without a page open, nothing shows what the host has to say.
    static func watchMessages() {
        guard let model else { return }
        withObservationTracking { _ = (model.notice, model.cloudConflict?.id) } onChange: {
            Task { @MainActor in
                if page == nil {
                    if let conflict = model.cloudConflict {
                        host?.switchGame(conflict.gameID, needsAttention: nil)
                    } else if let text = model.notice {
                        model.notice = nil
                        host?.switchGame(running ?? "", needsAttention: text)
                    }
                }
                watchMessages()
            }
        }
    }
}

/// Where everything of the Switch games is. Read by the launcher below.
enum SwitchFolder {
    nonisolated(unsafe) static var root = URL(fileURLWithPath: NSTemporaryDirectory())
    nonisolated(unsafe) static var resources = Bundle.main.bundleURL
}

/// Puts the game into its own window and keeps Xenith informed around NX2Apple's launcher.
private struct Launcher: GameLauncher {
    @MainActor func launch(_ game: LaunchableGame) async throws {
        Part.running = game.titleID
        Part.host?.switchGameStarts(game.titleID)
        XenithSwitchOpenWindow()
        do {
            try await EngineGameLauncher().launch(game)
        } catch {
            Part.log("switch \(game.titleID) did not start: \(error.localizedDescription)")
            ended()
            throw error
        }
    }

    @MainActor func ended() {
        XenithSwitchCloseWindow()
        guard let id = Part.running else { return }
        Part.running = nil
        Part.host?.switchGameEnded(id)
    }
}

@objc(XenithSwitch) public final class XenithSwitch: NSObject, XenithSwitchPart {
    @MainActor @objc public static func open(withRoot root: URL, host: any XenithSwitchHost) {
        Part.host = host
        SwitchFolder.root = root
        SwitchFolder.resources = Bundle(for: XenithSwitch.self).resourceURL ?? Bundle.main.bundleURL
        XenithSwitchSetRoot(root.path)
        let games = root.appendingPathComponent("games", isDirectory: true)
        let added = root.appendingPathComponent("Frameworks", isDirectory: true)
        for folder in [games, added] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        #if targetEnvironment(simulator)
        let loadsAdded: @Sendable () -> Bool = { true }
        #else
        let loadsAdded: @Sendable () -> Bool = { ProvisioningProfile.bundledAllowsHotFrameworkLoading() }
        #endif
        let config = ShellHostConfig(
            gamesRoot: Bundle.main.privateFrameworksURL ?? Bundle.main.bundleURL, appDataRoot: games, hotFrameworksRoot: added,
            updateURL: URL(string: "https://github.com/ibuhs/Xenith"),
            activeRunningGameID: { dm_shell_active_game_id().map { String(cString: $0) } },
            requestStopRunningGame: { dm_shell_request_stop_game() },
            supportsHotFrameworkLoading: loadsAdded)
        Part.log("switch host")
        let model = ShellHostModel(config: config, launcher: Launcher(), picker: DocumentFolderPicker(),
                                   certificatePicker: DocumentCertificatePicker(), cheatPicker: DocumentCheatFilePicker(),
                                   savePresenter: DocumentSaveTransferPresenter())
        Part.model = model
        XenithSwitchFollowApp()
        Part.watch()
        Part.watchMessages()
        for entry in model.entries {
            Part.log("switch game \(entry.id) \(entry.title)\(entry.problem.map { ", broken: \($0.reason), \($0.detail)" } ?? "")")
        }
    }

    @MainActor @objc public static func games() -> [[String: Any]] {
        guard let model = Part.model else { return [] }
        return model.entries.map { entry in
            var ready = false
            var state: String
            switch model.details.first(where: { $0.id == entry.id })?.game.state {
            case .playable: ready = true; state = "Ready to play"
            case .needsGameData: state = "Needs its game data"
            case .needsDataUpdate: state = "Its game data is from another build"
            case .joiningGameData(let percent, _, _): state = "Preparing its game data, \(percent)%"
            case .needsAppUpdate: state = "Needs a newer iOS or Xenith"
            case .broken(let reason, _, _): state = reason
            case nil: state = "Not available"
            }
            if let framework = entry.frameworkURL, XenithSwitchNeedsNewerChip(framework.path) { ready = false; state = "Needs an iPhone Duo or iPhone 18" }
            // Title IDs of Switch 2 games start with 04. Older builds call every game switch1.
            let second = entry.id.hasPrefix("04") || entry.manifest?.console == "switch2"
            var game: [String: Any] = ["id": entry.id, "title": entry.title, "console": second ? "switch2" : "switch",
                                       "ready": ready, "state": state]
            game["icon"] = entry.iconURL?.path
            game["banner"] = entry.bannerURL?.path
            return game
        }
    }

    @MainActor @objc public static func reload() { Part.model?.reload() }

    @MainActor @objc public static func play(_ titleID: String) { Part.model?.play(titleID) }

    @MainActor @objc public static func quit() { dm_shell_request_stop_game() }

    @MainActor @objc public static func page(for titleID: String?, menu: XenithSwitchMenu, closed: @escaping () -> Void) -> UIViewController {
        guard let model = Part.model else { return UIViewController() }
        let view = ShellHostView(model: model, initialSelection: titleID, initialDetailOpen: menu == .game,
                                 initialCheatsGameID: menu == .cheats ? titleID : nil, initialShellSettingsOpen: menu == .app,
                                 initialControllersOpen: menu == .controllers, onMenusClosed: {
            Part.page = nil
            closed()
        })
        let page = UIHostingController(rootView: view)
        page.view.backgroundColor = .clear
        page.overrideUserInterfaceStyle = .dark
        page.modalPresentationStyle = .overFullScreen
        Part.page = page
        return page
    }

    @MainActor @objc public static func orientations() -> UIInterfaceOrientationMask { XenithSwitchOrientations() }

    @objc public static func wantsMetalFigures() -> Bool {
        if UserDefaults(suiteName: ShellSettingsStore.suiteName)?.bool(forKey: ShellSettingsStore.performanceHUDKey) == true { return true }
        let frameworks = [Bundle.main.privateFrameworksURL, SwitchFolder.root.appendingPathComponent("Frameworks")]
        return frameworks.compactMap { $0 }.contains { folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.contains { name in
                guard name.hasPrefix("DmGame"), name.hasSuffix(".framework") else { return false }
                let id = String(name.dropFirst("DmGame".count).dropLast(".framework".count))
                let value = GameDefaults.suite(for: id).string(forKey: "launcher.DM_METAL_HUD")
                return value == "1" || value == "on"
            }
        }
    }
}

/// What NX2Apple's ShellMain.m calls in its app (ShellApp.swift there).
@objc(ShellLibrary) public final class ShellLibrary: NSObject {
    @MainActor @objc public static func gameWillPause() { Part.model?.pauseActiveSession() }
    @MainActor @objc public static func gameDidCheckpoint() { Part.model?.checkpointActiveSession() }
    @MainActor @objc public static func gameDidResume() { Part.model?.resumeActiveSession() }
    @MainActor @objc public static func gameDidEnd() {
        Part.model?.endActiveSession()
        // ShellMain.m is still giving the window back.
        DispatchQueue.main.async { Launcher().ended() }
    }
}

@objc(ShellRuntimeBridge) public final class ShellRuntimeBridge: NSObject {
    @MainActor static let cheatFuseSession = CheatFuseSession()
    @objc public static func controllerDisconnectTitle() -> String { ControllerDisconnectOverlayStrings.localized().title }
    @objc public static func controllerDisconnectMessage() -> String { ControllerDisconnectOverlayStrings.localized().message }
    @objc public static func controllerDisconnectResumeTitle() -> String { ControllerDisconnectOverlayStrings.localized().resumeTitle }
    @MainActor @objc public static func didReturnToLibrary() { cheatFuseSession.endSessionCleanly() }
}
