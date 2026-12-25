// Xenith: what Xenith's side of the part (emulators/wiiu/XenithWiiU.mm) asks of EspressU's Swift code. stage.py
// copies this file into EspressU's app sources (App/Xenith). Xenith's library takes the place of EspressU's: a
// game starts in XenithWiiURoot, EspressU's own in-game screen, and its settings and game pages open over Xenith.

import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class XenithWiiUState: ObservableObject {
    static let shared = XenithWiiUState()

    /// The game running or starting.
    @Published var game: GameMetadata?

    /// EspressU's in-game screen sets this (its "back to the library") when the player quits, cancels a start or
    /// closes an error.
    @Published var libraryShown = true {
        didSet {
            guard libraryShown, !oldValue, let game else { return }
            self.game = nil
            XenithWiiUPages.ended?(game.romPath)
        }
    }
}

struct XenithWiiURoot: View {
    @ObservedObject var manager: GameManager
    @ObservedObject private var state = XenithWiiUState.shared
    @AppStorage(EspressUAppearance.storageKey, store: .xenithWiiU) private var appearanceMode = "system"

    var body: some View {
        ZStack {
            Color.black
            if let game = state.game {
                switch manager.emulationState {
                case .loading, .running, .paused:
                    EmulatorViewOptimized(game: game, gameManager: manager, isRunning: $state.libraryShown)
                        .overlay(alignment: .top) {
                            if let notice = manager.launchNotice {
                                LaunchNoticeBanner(text: notice)
                                    .padding(.top, 24)
                                    .padding(.horizontal, 16)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                                    .allowsHitTesting(false)
                            }
                        }
                case .error:
                    BootFailureView(
                        game: game,
                        message: manager.lastStatusMessage,
                        needsCleanRestart: manager.needsCleanRestart,
                        endedWhileRunning: manager.titleEndedByEngine,
                        driveWasLost: manager.driveWasLost,
                        onDismiss: {
                            manager.stopEmulation()
                            state.libraryShown = true
                        }
                    )
                case .idle:
                    Color.black.onAppear { state.libraryShown = true }
                }
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(appearanceMode == "light" ? .light : (appearanceMode == "dark" ? .dark : nil))
    }
}

/// EspressU's page of one game, as its library opens it, with what that page asks the library to do.
struct XenithWiiUGamePage: View {
    let game: GameMetadata
    @ObservedObject var manager: GameManager
    @State private var decrypting: GameMetadata?
    @State private var removing: DlcUpdateImport.ContentKind?
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        EspressUGamePage(
            game: game,
            store: PerGameSettingsStore.shared,
            gameManager: manager,
            onPlay: { XenithWiiUPlay(game.romPath) },  // the page has closed itself
            onDecrypt: { decrypting = game },
            onImportDLC: { importContent(.dlc) },
            onImportUpdate: { importContent(.update) },
            onRemoveDLC: { removing = .dlc },
            onRemoveUpdate: { removing = .update },
            onRemoveGame: {
                Task {
                    do {
                        try await manager.removeGame(game)
                        XenithWiiUPages.libraryChanged?()
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
        )
        .sheet(item: $decrypting) { game in DecryptROMView(game: game) }
        .confirmationDialog(loc("Remove content?"), isPresented: .constant(removing != nil), titleVisibility: .visible,
                            presenting: removing) { kind in
            Button("Remove", role: .destructive) {
                removing = nil
                Task {
                    do {
                        _ = try await Task.detached { try DlcUpdateImport.remove(kind: kind, for: game) }.value
                    } catch {
                        message = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { kind in
            Text(locf("Remove the %@ installed for \"%@\"? This can't be undone - you'll need to import it again.",
                      kind.displayName, game.title))
        }
        .alert(loc("EspressU"), isPresented: .constant(message != nil)) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }

    private func importContent(_ kind: DlcUpdateImport.ContentKind) {
        DocumentImport.present(contentTypes: [.folder, .directory, .item], asCopy: true) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task {
                    do {
                        let result = try await DlcUpdateImport.import(from: url, kind: kind, library: manager.games,
                                                                      manualMatch: game)
                        if let matched = result.matchedGame {
                            message = locf("Added %@ for \"%@\".", kind.displayName, matched.title)
                        }
                    } catch {
                        message = error.localizedDescription
                    }
                    DocumentImport.discardPickerCopy(url)
                }
            case .failure(let error):
                message = error.localizedDescription
            }
        }
    }
}

@objc(XenithWiiUPages)
@MainActor
final class XenithWiiUPages: NSObject {
    /// Called with the game's path when it has ended (quit, a start given up, or an error closed).
    @objc static var ended: ((String) -> Void)?
    /// Called when a page changed the library (a game removed).
    @objc static var libraryChanged: (() -> Void)?

    private static var setUpDone = false
    private static var _manager: GameManager?
    static var manager: GameManager {
        if let manager = _manager { return manager }
        let manager = GameManager()
        _manager = manager
        return manager
    }

    /// What EspressU's app does as it starts (CemuApp.init), in the part's own folders and settings.
    @objc static func setUp() {
        guard !setUpDone else { return }
        setUpDone = true
        DeviceCapabilities.bootstrap()
        DeviceConnection.shared.start()
        SettingsMode.chooseInitialModeIfNeeded()
        JITSettings.migrate()
        RemovedSettingsCleanup.run()
        LegacyLogCleanup.run()
        MotionSettings.startObservingControllers()
        PadMapping.pushToBridge()
        cemu_bridge_log_checkpoint("EspressU in Xenith: set up")
        for folder in ["keys", "Roms"] {
            try? FileManager.default.createDirectory(at: URL.xenithWiiUDocuments.appendingPathComponent(folder),
                                                     withIntermediateDirectories: true)
        }
        cemu_bridge_set_vsync_enabled(UserDefaults.xenithWiiU.object(forKey: "espressu.render.vsync") as? Bool ?? true)
        _ = manager
        GraphicPackStore.shared.runLaunchUpdate()
    }

    /// The screen a game runs in: EspressU's own, in the part's window.
    @objc static func makeRoot() -> UIViewController {
        setUp()
        let controller = UIHostingController(rootView: XenithWiiURoot(manager: manager))
        controller.view.backgroundColor = .black
        return controller
    }

    // MARK: Library

    /// The games of EspressU's library: path (what play takes), title, title ID, cover, whether linked.
    @objc static func games() -> [[String: Any]] {
        manager.games.filter { !$0.isUnavailable }.map { game in
            var entry: [String: Any] = ["path": game.romPath, "title": title(of: game), "external": game.isExternal]
            if let titleId = game.titleId { entry["id"] = String(format: "%016llX", titleId) }
            if let cover = game.coverPath { entry["cover"] = cover }
            return entry
        }
    }

    /// EspressU's name for the game; until it has read the game's own name, the file's without the groups in brackets
    /// at its end ("(USA) (En,Fr,Es) (Rev 2)").
    private static func title(of game: GameMetadata) -> String {
        let name = game.cardName.name
        guard game.displayTitle == nil else { return name }
        var plain = name
        while let groups = plain.range(of: #"\s*[(\[][^()\[\]]*[)\]]\s*$"#, options: .regularExpression) {
            plain.removeSubrange(groups)
        }
        return plain.isEmpty ? name : plain
    }

    @objc static func refresh(_ done: @escaping () -> Void) {
        setUp()
        Task {
            await manager.loadGames(showSpinner: false)
            done()
        }
    }

    /// The game's cover: EspressU's own, which it fetches after looking at its library. `done` gets its file.
    @objc static func cover(_ path: String, done: @escaping (String?) -> Void) {
        setUp()
        Task {
            for _ in 0..<40 {
                guard let game = manager.games.first(where: { $0.romPath == path }) else { break }
                if let cover = game.coverPath, FileManager.default.fileExists(atPath: cover) {
                    done(cover)
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            done(nil)
        }
    }

    /// The game's own TV picture (meta/bootTvTex.tga, 1280 x 720), which the Wii U shows as the game starts, as a PNG
    /// in the part's Application Support. `done` gets its file, or nil for a game without one.
    @objc nonisolated static func wide(_ path: String, done: @escaping (String?) -> Void) {
        wideQueue.async {
            let folder = URL.xenithWiiUApplicationSupport.appendingPathComponent("Wide", isDirectory: true)
            let file = folder.appendingPathComponent((path as NSString).lastPathComponent + ".png")
            if FileManager.default.fileExists(atPath: file.path) {
                done(file.path)
                return
            }
            var size = 0
            guard let bytes = XenithWiiUMetaFile(path, "bootTvTex.tga", &size) else {
                done(nil)
                return
            }
            let data = Data(bytes: bytes, count: size)
            free(bytes)
            guard let picture = WiiUIcon.decodeTGA(data), let png = picture.pngData() else {
                done(nil)
                return
            }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            done((try? png.write(to: file, options: .atomic)) != nil ? file.path : nil)
        }
    }

    /// One game at a time: the core mounts the game's files to read them.
    nonisolated private static let wideQueue = DispatchQueue(label: "Xenith.WiiU.wide", qos: .userInitiated)

    /// Whether a file or folder is a Wii U game EspressU plays: its own checks of the formats it reads, and for
    /// names other consoles use too (.iso, .elf), the Wii U's own marks.
    nonisolated static func takes(_ url: URL) -> Bool {
        if url.lastPathComponent.hasPrefix("._") { return false }  // macOS's sidecar files on other disks
        var folder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &folder), folder.boolValue {
            return GameManager.looksLikeWiiUDump(url) || GameManager.looksLikeNUSDump(url)
        }
        let kind = url.pathExtension.lowercased()
        guard GameManager.isValidROMFile(at: url) else { return false }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let start = (try? handle.read(upToCount: 16)) ?? Data()
        switch kind {
        case "iso", "wud":  // a disc image starts with its product code
            return start.starts(with: Array("WUP-".utf8))
        case "elf", "rpx":  // the Wii U's ELF: OS/ABI 0xCA, ABI version 0xFE
            return start.count >= 9 && start[7] == 0xCA && start[8] == 0xFE
        default:
            return true
        }
    }

    @objc nonisolated static func takesFile(_ url: URL) -> Bool {
        takes(url)
    }

    /// Into EspressU's library, as its own import does (copied into its Roms folder). `done` gets what went wrong.
    @objc static func add(_ url: URL, done: @escaping (String?) -> Void) {
        setUp()
        Task {
            do {
                try await manager.importROM(from: url)
                done(nil)
            } catch {
                done(error.localizedDescription)
            }
        }
    }

    // MARK: Playing

    /// Whether the game needs Xenith to turn JIT on first: EspressU's JIT is on and its code region is not there.
    @objc static var wantsJIT: Bool {
        JITSettings.enabled && !XenithWiiUJITReady()
    }

    /// Starts a game of the library by its path; false when it is not in it.
    @objc static func play(_ path: String) -> Bool {
        guard let game = manager.games.first(where: { $0.romPath == path }) else { return false }
        manager.whenQuitDone {
            guard manager.emulationState == .idle else { return }
            if game.isExternal {
                Task {
                    guard await manager.externalGameIsReady(game), manager.emulationState == .idle else {
                        XenithWiiUState.shared.game = game
                        XenithWiiUState.shared.libraryShown = false
                        XenithWiiUState.shared.libraryShown = true
                        return
                    }
                    start(game)
                }
            } else {
                start(game)
            }
        }
        return true
    }

    private static func start(_ game: GameMetadata) {
        let state = XenithWiiUState.shared
        state.game = game
        state.libraryShown = false
        manager.launchGame(game)
    }

    /// 0 nothing, 1 starting, 2 running, 3 paused, 4 an error shown.
    /// The gallery and TV mode (DisplayRouter, changed by stage.py).
    @objc static var picture: UIView? { DisplayRouter.shared.xenithPicture }

    @objc static func showPicture(in place: UIView?) { DisplayRouter.shared.xenithShow(in: place) }

    @objc static func openMenu() { HomeMenuRouter.shared.post(.homeButton) }

    @objc static var phase: Int {
        guard XenithWiiUState.shared.game != nil else { return 0 }
        switch manager.emulationState {
        case .idle: return 1
        case .loading: return 1
        case .running: return 2
        case .paused: return 3
        case .error: return 4
        }
    }

    @objc static func quit() {
        let state = XenithWiiUState.shared
        switch manager.emulationState {
        case .running, .paused:
            manager.quitEmulationAsync()
        default:
            manager.stopEmulation()
        }
        if state.game != nil {
            state.libraryShown = true
        }
    }

    @objc static var orientations: UInt {
        OrientationPolicy.mask.rawValue
    }

    // MARK: Pages

    /// A clear screen that shows a page of EspressU's as EspressU's library does (full screen, closed by the page
    /// itself), and calls `closed` once it has gone.
    private struct Presenter: View {
        let page: AnyView
        let closed: () -> Void
        @State private var shown = false

        var body: some View {
            Color.clear
                .onAppear { shown = true }
                .fullScreenCover(isPresented: $shown, onDismiss: closed) { page }
        }
    }

    private static func presenter(_ page: AnyView, closed: @escaping () -> Void) -> UIViewController {
        let controller = UIHostingController(rootView: Presenter(page: page, closed: closed))
        controller.view.backgroundColor = .clear
        controller.modalPresentationStyle = .overFullScreen
        return controller
    }

    /// EspressU's settings, for all games. The glue presents the controller (not animated) and takes it away when
    /// `closed` runs.
    @objc static func settings(_ closed: @escaping () -> Void) -> UIViewController {
        setUp()
        return presenter(AnyView(EspressUSettingsView(gameManager: manager)), closed: closed)
    }

    /// EspressU's page of one game, or nil when it is not in the library.
    @objc static func gamePage(_ path: String, closed: @escaping () -> Void) -> UIViewController? {
        setUp()
        guard let game = manager.games.first(where: { $0.romPath == path }) else { return nil }
        return presenter(AnyView(XenithWiiUGamePage(game: game, manager: manager)), closed: closed)
    }
}
