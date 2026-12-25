// Xenith: the Switch part, MeloNX inside Xenith (see Xenith's emulators/switch/stage.py, which puts this file with
// MeloNX's own sources, and emulators/XenithEmulatorPart.h, what Xenith and a part know of each other).
//
// MeloNX's app delegate and scene delegate are not used: this class does what they did. MeloNX's game screen (its
// EmulationView with the touch controls and its in-game menu) is shown in a window of the part's over Xenith's while
// a game runs; its settings and a game's settings in the same window, one page at a time.

import AVFoundation
import Combine
import Compression
import GameController
import SDL3
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@objc(XenithMeloNX)
public final class XenithMeloNX: NSObject, XenithEmulatorPart {
    /// Documents/Emulators/Switch: what was MeloNX's Documents (games in roms, keys and firmware in system, saves in bis).
    static var documents = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private static var library = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    static var libraryFolder: URL { library }
    private static var host: XenithEmulatorHost?
    private static var started = false            // MeloNX set up
    private static var window: UIWindow?
    private static weak var below: UIWindow?
    private static var shown = false
    private static var game: String?               // the file of the game Xenith started
    private static var covered = false             // Xenith's cover is up for it
    private static var reachedGame = false         // MeloNX has been in that game since it started it
    private static var pageClosed: (() -> Void)?   // an open settings page's
    private static var known: [GameInfo] = []
    private static var watching: AnyCancellable?
    private static let queue = DispatchQueue(label: "org.xenith.switch.games")

    // The JIT code region: Xenith's room is shared out, and MeloNX's translated-code cache is the size of its share.
    private static let jitWant = 512 << 20, jitLeast = 128 << 20

    // ---- Xenith's side ---------------------------------------------------------------------------------------------

    @objc(openWithDocuments:library:host:)
    public static func open(withDocuments documents: URL, library: URL, host: XenithEmulatorHost) {
        self.documents = documents
        self.library = library
        self.host = host
        for folder in [documents.appendingPathComponent("roms"), documents.appendingPathComponent("system"), library] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        XenithMeloNXJITSetTrace { line in
            guard let line else { return }
            XenithMeloNX.trace(String(cString: line))
        }
        known = readKnown()
        takeBackStrayFolders()
    }

    /// Xenith 17 to 21 let MeloNX's core make its folders in Xenith's own Documents (a profile, empty folders):
    /// moved into the part's, where the core looks now. Only when its system folder is there, which shows they are
    /// MeloNX's; nothing that is already in the part's is replaced.
    private static func takeBackStrayFolders() {
        let files = FileManager.default
        let top = documents.deletingLastPathComponent().deletingLastPathComponent()
        guard top.lastPathComponent == "Documents",
              files.fileExists(atPath: top.appendingPathComponent("bis/system/Contents").path) else { return }
        func merge(_ from: URL, into to: URL) {
            var folder: ObjCBool = false
            guard files.fileExists(atPath: from.path, isDirectory: &folder) else { return }
            if !files.fileExists(atPath: to.path) {
                try? files.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? files.moveItem(at: from, to: to)
                return
            }
            guard folder.boolValue else { return }  // the part has its own: kept
            for name in (try? files.contentsOfDirectory(atPath: from.path)) ?? [] {
                merge(from.appendingPathComponent(name), into: to.appendingPathComponent(name))
            }
            if ((try? files.contentsOfDirectory(atPath: from.path)) ?? ["?"]).isEmpty {
                try? files.removeItem(at: from)
            }
        }
        for name in ["bis", "sdcard", "profiles", "games", "system", "Logs"] {
            let stray = top.appendingPathComponent(name)
            guard files.fileExists(atPath: stray.path) else { continue }
            if name == "Logs" || name == "games" {  // the core's only if empty or its own log files
                let inside = (try? files.contentsOfDirectory(atPath: stray.path)) ?? ["?"]
                guard inside.allSatisfy({ $0.hasPrefix("Ryujinx") || $0.hasSuffix(".log") }) else { continue }
            }
            merge(stray, into: documents.appendingPathComponent(name))
        }
        trace("moved MeloNX's folders out of Xenith's Documents")
    }

    @objc public static func needsJIT() -> Bool { true }

    @objc public static func games() -> [[XenithEmulatorGameKey: Any]] {
        setupTiles() + known.map { info in
            // Without the keys MeloNX reads no title ("Unknown", ID all zeros): the file's name until they are there.
            let unread = info.titleName.isEmpty || info.titleName == "Unknown"
            var game: [XenithEmulatorGameKey: Any] = [.path: info.fileURL.path,
                                                      .title: unread ? fileTitle(info.fileURL) : info.titleName]
            if !info.titleId.isEmpty, info.titleId.contains(where: { $0 != "0" }) { game[XenithEmulatorGameKey(rawValue: "id")] = info.titleId.uppercased() }
            if let icon = info.iconData, !icon.isEmpty { game[.icon] = icon }
            return game
        }
    }

    @objc(refreshGames:)
    public static func refreshGames(_ done: @escaping () -> Void) {
        setUp()
        queue.async {
            let found = RyujinxController.shared.loadGamesArray()
                .sorted { $0.titleName.localizedStandardCompare($1.titleName) == .orderedAscending }
            DispatchQueue.main.async {
                known = found
                saveKnown()
                done()
            }
        }
    }

    @objc(pictureOf:wide:done:)
    public static func picture(of game: String, wide: Bool, done: @escaping (UIImage?) -> Void) {
        if let item = SetupItem(rawValue: game) {
            let picture = wide ? nil : setupPicture(item)
            DispatchQueue.main.async { done(picture) }
            return
        }
        let icon = wide ? nil : known.first { $0.fileURL.path == game }?.icon
        DispatchQueue.main.async { done(icon) }
    }

    @objc(takesFile:)
    public static func takesFile(_ file: URL) -> Bool {
        kind(of: file) != nil
    }

    @objc(addFile:progress:done:)
    public static func addFile(_ file: URL, progress: @escaping (Double) -> Void, done: @escaping (String?) -> Void) {
        guard let kind = kind(of: file) else {
            done("MeloNX does not take this file.")
            return
        }
        add(file, as: kind, progress: progress, done: done)
    }

    @objc(addFile:forSetup:progress:done:)
    public static func addFile(_ file: URL, forSetup item: String, progress: @escaping (Double) -> Void,
                               done: @escaping (String?) -> Void) {
        switch SetupItem(rawValue: item) {
        case .keys:
            guard !file.hasDirectoryPath else {
                done("Pick prod.keys and title.keys, or the .zip they came in.")
                return
            }
            add(file, as: .keys, progress: progress, done: done)
        case .firmware:
            let ext = file.pathExtension.lowercased()
            guard file.hasDirectoryPath || ext == "zip" || ext == "xci" else {
                done("Firmware comes as a .zip (or an .xci, or a folder of .nca files).")
                return
            }
            add(file, as: .firmware, progress: progress, done: done)
        case nil:
            done("MeloNX does not take this file.")
        }
    }

    private static func add(_ file: URL, as kind: Kind, progress: @escaping (Double) -> Void, done: @escaping (String?) -> Void) {
        setUp()
        let scoped = file.startAccessingSecurityScopedResource()
        progress(0)
        queue.async {
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            var problem: String?
            do {
                switch kind {
                case .keys:
                    try importKeys(from: file)
                case .firmware:
                    try Ryujinx.installFirmware(at: file.path)
                case .game:
                    try place(file, in: URL.romsURL, move: file.path.hasPrefix(documents.deletingLastPathComponent().deletingLastPathComponent().path))
                }
            } catch {
                problem = kind == .firmware ? RyujinxController.firmwareErrorMessage(for: error) : error.localizedDescription
            }
            DispatchQueue.main.async {
                if kind == .keys {
                    Ryujinx.reloadKeySet()
                }
                trace("imported \(file.lastPathComponent) as \(kind)\(problem.map { ": \($0)" } ?? "")")
                progress(1)
                if problem == nil {  // a game is new, or the keys or firmware let MeloNX read the games it has
                    refreshGames { done(problem) }
                } else {
                    done(problem)
                }
            }
        }
    }

    @objc(play:)
    public static func play(_ path: String) {
        guard game == nil, pageClosed == nil else { return }
        guard FileManager.default.fileExists(atPath: path) else {
            host?.emulatorGame(path, needsAttention: "This game's file is not there any more.")
            return
        }
        setUp()
        if let missing = missingSystemFiles() {
            host?.emulatorGame(path, needsAttention: missing)
            return
        }
        guard activeScene() != nil else {
            host?.emulatorGame(path, needsAttention: "MeloNX could not be started.")
            return
        }
        game = path
        covered = true
        reachedGame = false
        host?.emulatorGameStarts(path)
        if XenithMeloNXJITReady() {
            boot(path)
            return
        }
        // MeloNX has no interpreter: without the code region a game does not start.
        guard XenithMeloNXJITBorrow(jitWant, jitLeast) > 0 else {
            fail(path, "There is no room for MeloNX's JIT. Close Xenith completely, open it again and start the game once more.")
            return
        }
        guard let ask = host?.emulatorNeedsJIT else {
            fail(path, "MeloNX needs JIT, which this Xenith cannot turn on.")
            return
        }
        status("Turning on JIT…")
        trace("asks Xenith for JIT")
        ask { attached, problem in
            guard game == path else {
                if attached { XenithMeloNXJITLetGo() }
                return
            }
            guard attached else {
                fail(path, "MeloNX needs JIT: \(problem ?? "the debugger did not attach").")
                return
            }
            let failed = XenithMeloNXJITPrepare().map { String(cString: $0) }
            XenithMeloNXJITLetGo()
            if let failed {
                fail(path, "MeloNX needs JIT: \(failed).")
                return
            }
            boot(path)
        }
    }

    @objc public static func quit() {
        guard let path = game else { return }
        covered = true
        status("Closing…")
        guard shown, RyujinxController.shared.isRunning.hasStarted() else {
            endGame(path)  // not started yet (JIT being turned on)
            return
        }
        // MeloNX's own Exit, from its in-game menu.
        Ryujinx.stopEmulation()
        Ryujinx.emulationView = nil
        RyujinxController.shared.isRunning = .stopped
    }

    @objc public static func isRunning() -> Bool { game != nil }

    // The gallery and TV mode: MeloNX's one Metal view, which its renderer follows wherever it is.
    @objc public static func pictureView() -> UIView? {
        guard game != nil, shown, let view = Ryujinx.emulationView, view.window != nil else { return nil }
        return view
    }

    @objc public static func pictureViewChanged() {
        if let view = Ryujinx.emulationView { Ryujinx.setViewSize(view.bounds) }
    }

    @objc public static func pictureShape() -> CGFloat {
        let size = targetSize(in: CGSize(width: 10_000, height: 1_000), aspectRatio: RyujinxController.shared.currentSettings.aspectRatio)
        return size.width == 10_000 ? 0 : size.width / size.height
    }

    @objc public static func orientations() -> UIInterfaceOrientationMask {
        game == nil ? [] : AppDelegate.orientationLock
    }

    @objc(openSettingsClosed:)
    public static func openSettingsClosed(_ closed: @escaping () -> Void) {
        openPage(AnyView(SettingsView()), setup: true, closed: closed)
    }

    @objc(openGame:closed:)
    public static func openGame(_ path: String, closed: @escaping () -> Void) {
        guard let info = known.first(where: { $0.fileURL.path == path }), !info.titleId.isEmpty else {
            DispatchQueue.main.async(execute: closed)
            return
        }
        openPage(AnyView(PerGameSettingsView(info.titleId)), closed: closed)
    }

    // ---- MeloNX ----------------------------------------------------------------------------------------------------

    /// What MeloNX's app delegate and its first screen did, once.
    private static func setUp() {
        guard !started else { return }
        started = true
        setenv("XENITH_MELONX_HOME", documents.path, 1)
        SDL_SetMainReady()
        SDL_SetiOSEventPump(true)
        SDL_Init(SDL_INIT_EVENTS)
        initEnvironmentVariables()
        Ryujinx.initialize()
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NativeSettingsManager.setShared()
        RyujinxController.shared.loadConfig()
        ControllerManager.shared.initAll()
        _ = MetalViewRepresentable.createView()
        AlertHandlers.register()
        watching = RyujinxController.shared.$isRunning
            .receive(on: DispatchQueue.main)
            .sink { state in stateChanged(state) }
        for (name, active) in [(UIScene.willDeactivateNotification, false), (UIScene.didActivateNotification, true)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                guard shown, game != nil, (note.object as? UIScene) === window?.windowScene else { return }
                let controller = RyujinxController.shared
                guard controller.isRunning.isRunning() else { return }
                if active {
                    if !controller.wasManuallyPaused { controller.isPaused = false }
                } else if !controller.wasManuallyPaused {
                    controller.flushPendingSettingsSaves()
                    controller.isPaused = true
                }
            }
        }
        trace("MeloNX set up, firmware \(Ryujinx.installedFirmwareVersion.isEmpty ? "none" : Ryujinx.installedFirmwareVersion)")
    }

    private static func boot(_ path: String) {
        guard game == path else { return }  // quit while JIT was being turned on
        guard let info = known.first(where: { $0.fileURL.path == path }) ?? info(of: path) else {
            fail(path, "MeloNX could not read this game. Its keys may not match it.")
            return
        }
        // MeloNX's code cache and its crash handler, in Xenith's code region; once, and again after a failure.
        guard RyujinxController.attemptToMapDualMapping() else {
            fail(path, "MeloNX could not set up its JIT code cache.")
            return
        }
        status("Starting…")
        trace("starts \(info.titleName) (\(info.titleId)), JIT \(XenithMeloNXJITRegionSize() >> 20) MB")
        show(UIHostingController(rootView: AnyView(XenithMeloNXGameScreen().environmentObject(RyujinxController.shared)
            .environmentObject(ThemeManager.shared).withAppTheme())), game: true)
        configureAudioSession()
        start(info, path: path, tries: 40)
    }

    /// A game just quit may still be closing on MeloNX's emulation thread, which takes no new game until it has.
    private static func start(_ info: GameInfo, path: String, tries: Int) {
        guard game == path else { return }
        let controller = RyujinxController.shared
        if !controller.emulationThreadActive {
            controller.startGame(info)
            return
        }
        guard tries > 0 else {
            fail(path, "MeloNX was still closing the game before.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { start(info, path: path, tries: tries - 1) }
    }

    private static func stateChanged(_ state: RunningState) {
        guard let path = game else { return }
        switch state {
        case .started(_, let started):
            switch started {
            case .none:
                reachedGame = true
                status(nil)  // MeloNX's own loading screen from here
            case .noJIT:
                fail(path, "MeloNX needs JIT, and it is not on.")
            case .entitlement, .extendedEntitlement:
                fail(path, "MeloNX needs more memory than this iPhone gives Xenith.")
            case .usersList:
                break
            }
        case .stopped:
            if reachedGame { endGame(path) }
        case .crashed(let result):
            if reachedGame {
                host?.emulatorGame(path, needsAttention: "MeloNX stopped: \(result).")
                endGame(path)
            }
        }
    }

    private static func fail(_ path: String, _ text: String) {
        trace("did not start: \(text)")
        host?.emulatorGame(path, needsAttention: text)
        endGame(path)
    }

    private static func endGame(_ path: String) {
        guard game == path else { return }
        game = nil
        covered = false
        reachedGame = false
        hide()
        trace("ended: \((path as NSString).lastPathComponent)")
        host?.emulatorGameEnded(path)
    }

    private static func status(_ text: String?) {
        guard covered, let path = game else { return }
        if text == nil { covered = false }
        host?.emulatorGame?(path, status: text)
    }

    // ---- the part's window -----------------------------------------------------------------------------------------

    private static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private static func show(_ controller: UIViewController, game playing: Bool) {
        if window == nil, let scene = activeScene() {
            window = UIWindow(windowScene: scene)
            window?.backgroundColor = .black
        }
        guard let window else { return }
        if !shown {
            below = window.windowScene?.windows.first { $0.isKeyWindow && $0 !== window }
        }
        let root = XenithMeloNXViewController(content: controller, forGame: playing)
        window.rootViewController = root
        window.isHidden = false
        window.makeKeyAndVisible()
        shown = true
    }

    private static func hide() {
        guard shown, let window else { return }
        shown = false
        window.isHidden = true
        window.rootViewController = nil
        below?.makeKey()
    }

    private static func openPage(_ page: AnyView, setup: Bool = false, closed: @escaping () -> Void) {
        guard game == nil, pageClosed == nil else {
            DispatchQueue.main.async(execute: closed)
            return
        }
        setUp()
        pageClosed = closed
        let content = XenithMeloNXPage(page: page, setup: setup) {
            let closed = pageClosed
            pageClosed = nil
            hide()
            RyujinxController.shared.flushPendingSettingsSaves()
            closed?()
        }
        show(UIHostingController(rootView: AnyView(content.environmentObject(RyujinxController.shared)
            .environmentObject(ThemeManager.shared).withAppTheme())), game: false)
    }

    // ---- files -----------------------------------------------------------------------------------------------------

    private enum Kind { case game, keys, firmware }

    // ---- the import tiles in the Switch tab ------------------------------------------------------------------------

    enum SetupItem: String { case keys = "melonx-setup:keys", firmware = "melonx-setup:firmware" }

    /// A prod.keys MeloNX can use: Xenith 19 and 20 saved a keys .zip under that name.
    private static var hasKeys: Bool {
        guard let data = try? Data(contentsOf: URL.keysFolderURL.appendingPathComponent("prod.keys")) else { return false }
        return keysKind(of: data) == "prod.keys"
    }

    /// "prod.keys" for the console's keys (they have header_key), "title.keys" for a list of rights IDs and title
    /// keys (32 hex digits = 32 hex digits), nil for anything else.
    private static func keysKind(of data: Data) -> String? {
        guard data.count < 4 << 20, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && !$0.hasPrefix(";") && !$0.hasPrefix("#") }
        guard !lines.isEmpty, lines.allSatisfy({ $0.contains("=") }) else { return nil }
        if lines.contains(where: { $0.hasPrefix("header_key") }) { return "prod.keys" }
        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        let isTitleKey = { (line: String) -> Bool in
            let sides = line.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
            return sides.count == 2 && sides.allSatisfy { $0.count == 32 && $0.unicodeScalars.allSatisfy(hex.contains) }
        }
        return lines.allSatisfy(isTitleKey) ? "title.keys" : nil
    }

    /// prod.keys and title.keys from the files themselves or from a .zip they came in, saved by those names.
    private static func importKeys(from file: URL) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        var found: [(String, Data)] = []
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            for (name, contents) in XenithZip.files(in: data, where: { $0.lowercased().hasSuffix(".keys") }) {
                if let kind = keysKind(of: contents) {
                    found.append((kind, contents))
                } else {
                    trace("keys: \(name) in \(file.lastPathComponent) is not keys")
                }
            }
            guard !found.isEmpty else {
                throw XenithKeysError("There is no prod.keys or title.keys in this .zip.")
            }
        } else if let kind = keysKind(of: data) {
            found.append((kind, data))
        } else {
            throw XenithKeysError("This is not a prod.keys or title.keys file.")
        }
        try FileManager.default.createDirectory(at: URL.keysFolderURL, withIntermediateDirectories: true)
        for (name, contents) in found {
            try contents.write(to: URL.keysFolderURL.appendingPathComponent(name), options: .atomic)
            trace("keys: \(name) saved")
        }
    }

    private static var firmwareVersion: String {
        started ? Ryujinx.installedFirmwareVersion : ""
    }

    /// From MeloNX's settings: the files one after the other, then Xenith's library again (a tile may have gone, or
    /// come back for firmware that did not install).
    static func importFromSettings(_ files: [URL], as item: SetupItem, done: @escaping (String) -> Void) {
        var lines: [String] = []
        func next(_ left: ArraySlice<URL>) {
            guard let file = left.first else {
                host?.emulatorGamesChanged?()
                done(lines.joined(separator: "\n\n"))
                return
            }
            addFile(file, forSetup: item.rawValue, progress: { _ in }) { problem in
                lines.append(problem.map { "\(file.lastPathComponent): \($0)" } ?? "\(file.lastPathComponent) was imported.")
                next(left.dropFirst())
            }
        }
        next(files[...])
    }

    private static func setupTiles() -> [[XenithEmulatorGameKey: Any]] {
        let firmware = firmwareVersion
        let titleKeys = FileManager.default.fileExists(atPath: URL.keysFolderURL.appendingPathComponent("title.keys").path)
        let tiles: [(SetupItem, String, String, [String])] = [
            (.keys, "Import Keys",
             hasKeys ? (titleKeys ? "prod.keys and title.keys imported" : "prod.keys imported") : "MeloNX needs your Switch's prod.keys and title.keys",
             ["public.data"]),
            (.firmware, "Import Firmware",
             firmware.isEmpty ? "MeloNX needs your Switch's firmware (.zip)" : "Firmware \(firmware) installed",
             ["public.zip-archive", "public.folder", "public.data"]),
        ]
        // Once done, a tile goes: new keys or firmware are imported from MeloNX's settings (Keys & Firmware).
        let wanted = tiles.filter { item, _, _, _ in item == .keys ? !hasKeys : firmware.isEmpty }
        return wanted.map { item, title, note, types in
            var tile: [XenithEmulatorGameKey: Any] = [.path: item.rawValue, .title: title,
                                                      XenithEmulatorGameKey(rawValue: "setup"): types,
                                                      XenithEmulatorGameKey(rawValue: "note"): note]
            if let picture = setupPicture(item).pngData() { tile[.icon] = picture }
            return tile
        }
    }

    /// A cover for a tile: the symbol on a dark card, with a check once it is done.
    private static func setupPicture(_ item: SetupItem) -> UIImage {
        let done = item == .keys ? hasKeys : !firmwareVersion.isEmpty
        let size = CGSize(width: 600, height: 900)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.12, green: 0.13, blue: 0.17, alpha: 1).cgColor,
                          UIColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            let tint = done ? UIColor.systemGreen : UIColor(red: 0.9, green: 0.2, blue: 0.25, alpha: 1)
            let symbol = UIImage(systemName: item == .keys ? "key.horizontal.fill" : "cpu.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 190, weight: .semibold))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            if let symbol {
                let box = symbol.size
                symbol.draw(in: CGRect(x: (size.width - box.width) / 2, y: 300 - box.height / 2, width: box.width, height: box.height))
            }
            let title = item == .keys ? "Keys" : "Firmware"
            let text = NSAttributedString(string: title, attributes: [
                .font: UIFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: UIColor.white])
            let width = text.size().width
            text.draw(at: CGPoint(x: (size.width - width) / 2, y: 520))
            let line = NSAttributedString(string: done ? "Imported" : "Tap to import", attributes: [
                .font: UIFont.systemFont(ofSize: 40, weight: .semibold), .foregroundColor: tint])
            line.draw(at: CGPoint(x: (size.width - line.size().width) / 2, y: 610))
            if let check = UIImage(systemName: done ? "checkmark.circle.fill" : "plus.circle.fill",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 70, weight: .bold))?
                .withTintColor(tint, renderingMode: .alwaysOriginal) {
                check.draw(at: CGPoint(x: (size.width - check.size.width) / 2, y: 720))
            }
        }
    }

    /// "Stray [010075101EF84000][v0].nsp" → "Stray"; "Super Mario Bros. Wonder (World) (En,Ja,…).xci" → "Super Mario Bros. Wonder".
    private static func fileTitle(_ file: URL) -> String {
        let name = file.deletingPathExtension().lastPathComponent
        let cut = name.firstIndex { $0 == "[" || $0 == "(" } ?? name.endIndex
        let title = name[..<cut].trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? name : title
    }

    private static func kind(of file: URL) -> Kind? {
        let name = file.lastPathComponent.lowercased(), ext = file.pathExtension.lowercased()
        if ext == "keys" { return .keys }
        if ext == "zip" && name.contains("key") { return .keys }
        if ext == "zip" && (name.contains("firmware") || name.hasPrefix("fw")) { return .firmware }
        if ["nsp", "xci", "nro", "nca", "pfs0"].contains(ext) { return .game }
        return nil
    }

    private static func place(_ file: URL, in folder: URL, move: Bool, as name: String? = nil) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(name ?? file.lastPathComponent)
        guard target.standardizedFileURL != file.standardizedFileURL else { return }
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        if move {
            try FileManager.default.moveItem(at: file, to: target)
        } else {
            try FileManager.default.copyItem(at: file, to: target)
        }
    }

    /// Why a game cannot start yet: MeloNX needs the keys and the firmware of the player's own Switch.
    private static func missingSystemFiles() -> String? {
        if !FileManager.default.fileExists(atPath: URL.keysFolderURL.appendingPathComponent("prod.keys").path) {
            return "MeloNX needs your Switch's keys. Import prod.keys and title.keys with the Import Keys tile in the Switch tab."
        }
        if Ryujinx.installedFirmwareVersion.isEmpty {
            return "MeloNX needs your Switch's firmware. Import its .zip with the Import Firmware tile in the Switch tab."
        }
        return nil
    }

    private static func info(of path: String) -> GameInfo? {
        let url = URL(fileURLWithPath: path)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let info = Ryujinx.getGameInfo(arg0: handle.fileDescriptor, arg1: url.pathExtension as NSString, path: url)
        return info.titleId.isEmpty && info.titleName.isEmpty ? nil : info
    }

    private static var knownFile: URL { library.appendingPathComponent("games.json") }

    private static func readKnown() -> [GameInfo] {
        guard let data = try? Data(contentsOf: knownFile),
              let games = try? JSONDecoder().decode([GameInfo].self, from: data) else { return [] }
        // A new install gives the app's folders a new name: the games are where Documents is now.
        let documentsNow = documents.path
        return games.compactMap { game in
            guard let range = game.fileURL.path.range(of: "/Documents/Emulators/Switch/") else { return game }
            var moved = game
            moved.fileURL = URL(fileURLWithPath: documentsNow + "/" + game.fileURL.path[range.upperBound...])
            return FileManager.default.fileExists(atPath: moved.fileURL.path) ? moved : nil
        }
    }

    private static func saveKnown() {
        if let data = try? JSONEncoder().encode(known) {
            try? data.write(to: knownFile, options: .atomic)
        }
    }

    static func trace(_ line: String) {
        let text = "switch: " + line
        if Thread.isMainThread {
            host?.emulatorLog(text)
        } else {
            DispatchQueue.main.async { host?.emulatorLog(text) }
        }
    }
}

/// MeloNX's game screen, as its ContentView shows it while a game runs.
struct XenithMeloNXGameScreen: View {
    @EnvironmentObject var ryujinxController: RyujinxController
    @ObservedObject private var screen = XenithMeloNXScreen.shared

    var body: some View {
        switch ryujinxController.isRunning {
        case .started(let game, .none):
            EmulationView(game: game)
                .overlay(alignment: .leading) { XenithMeloNXLibraryTab().offset(y: screen.tabShift) }
        default:
            Color.black.ignoresSafeArea()
        }
    }
}

/// Xenith's way back to the library during a game, as on its streaming apps' pages: a tab halfway down the left edge
/// (the first tap opens it, the second leaves), and LB + RB + Menu held for 1.5 s on a controller. MeloNX's own Exit is
/// in a menu that shows only for 5 s after a tap on the picture, in a corner the Duo's camera can cover.
struct XenithMeloNXLibraryTab: View {
    @State private var open = false
    @State private var closing: Task<Void, Never>?
    @State private var held: Date?
    private let poll = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        Button {
            if open {
                XenithMeloNX.trace("Library tab")
                XenithMeloNX.quit()
            } else {
                open = true
                closing?.cancel()
                closing = Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if !Task.isCancelled { open = false }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: open ? "square.grid.2x2.fill" : "chevron.right")
                    .font(.system(size: open ? 15 : 13, weight: .bold))
                if open {
                    Text("Library").font(.system(size: 15, weight: .semibold))
                }
            }
            .foregroundStyle(.white)
            .padding(.leading, open ? 14 : 6).padding(.trailing, open ? 16 : 8)
            .frame(height: open ? 44 : 56)
            .background(Color.black.opacity(open ? 0.75 : 0.35))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .opacity(open ? 1 : 0.6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(open ? "Back to Library" : "Library")
        .animation(.easeOut(duration: 0.2), value: open)
        .onReceive(poll) { _ in
            let pressed = GCController.controllers().contains { controller in
                guard let pad = controller.extendedGamepad else { return false }
                return pad.leftShoulder.isPressed && pad.rightShoulder.isPressed && pad.buttonMenu.isPressed
            }
            if !pressed {
                held = nil
            } else if let since = held {
                if Date().timeIntervalSince(since) >= 1.5 {
                    held = .distantFuture  // once per hold
                    XenithMeloNX.trace("LB + RB + Menu")
                    XenithMeloNX.quit()
                }
            } else {
                held = Date()
            }
        }
    }
}

/// One of MeloNX's pages over Xenith, with a way back.
struct XenithMeloNXPage: View {
    let page: AnyView
    let setup: Bool  // MeloNX's settings: with Keys and Firmware, for new ones once the library's tiles have gone
    let done: () -> Void
    @State private var picking: XenithMeloNX.SetupItem?
    @State private var result: String?

    var body: some View {
        page.overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                if setup {
                    Menu {
                        Button("Import Keys…", systemImage: "key.horizontal") { picking = .keys }
                        Button("Import Firmware…", systemImage: "cpu") { picking = .firmware }
                    } label: {
                        Label("Keys & Firmware", systemImage: "key.horizontal.fill")
                    }
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                }
                Button("Done", action: done)
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
            }
            .padding(.trailing, 16).padding(.top, 6)
        }
        .fileImporter(isPresented: Binding(get: { picking != nil }, set: { if !$0 { picking = nil } }),
                      allowedContentTypes: picking == .firmware ? [.zip, .folder, .data] : [.data],
                      allowsMultipleSelection: picking == .keys) { outcome in
            guard let item = picking else { return }
            picking = nil
            switch outcome {
            case .success(let files):
                XenithMeloNX.importFromSettings(files, as: item) { result = $0 }
            case .failure(let error):
                result = error.localizedDescription
            }
        }
        .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}

/// The part window's root: MeloNX's main view controller is a GCEventViewController that leaves the controller's
/// buttons to the game while a game runs.
final class XenithMeloNXViewController: GCEventViewController {
    private let content: UIViewController
    private let forGame: Bool

    init(content: UIViewController, forGame: Bool) {
        self.content = content
        self.forGame = forGame
        super.init(nibName: nil, bundle: nil)
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(content:forGame:)") }

    override var childForStatusBarStyle: UIViewController? { content }
    override var childForStatusBarHidden: UIViewController? { content }
    override var childForHomeIndicatorAutoHidden: UIViewController? { content }
    override var childViewControllerForPointerLock: UIViewController? { content }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        forGame ? AppDelegate.orientationLock : .all
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        controllerUserInteractionEnabled = !forGame
        addChild(content)
        content.view.frame = view.bounds
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(content.view)
        content.didMove(toParent: self)
    }
}

struct XenithKeysError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// Just enough of the .zip format to take small files out of one (keys): stored or deflated, no ZIP64.
enum XenithZip {
    static func files(in zip: Data, where wanted: (String) -> Bool) -> [(String, Data)] {
        let bytes = [UInt8](zip)
        func u16(_ at: Int) -> Int { at + 2 <= bytes.count ? Int(bytes[at]) | Int(bytes[at + 1]) << 8 : 0 }
        func u32(_ at: Int) -> Int { at + 4 <= bytes.count ? u16(at) | u16(at + 2) << 16 : 0 }
        // The end of the central directory, within the last 64 KB (its comment).
        var end = -1
        var at = bytes.count - 22
        while at >= max(0, bytes.count - 22 - 65_535) {
            if u32(at) == 0x0605_4B50 { end = at; break }
            at -= 1
        }
        guard end >= 0 else { return [] }
        let count = u16(end + 10)
        var entry = u32(end + 16)
        var found: [(String, Data)] = []
        for _ in 0..<count {
            guard u32(entry) == 0x0201_4B50 else { break }
            let method = u16(entry + 10), packed = u32(entry + 20), size = u32(entry + 24)
            let nameLength = u16(entry + 28), extra = u16(entry + 30), comment = u16(entry + 32), local = u32(entry + 42)
            let nameEnd = min(bytes.count, entry + 46 + nameLength)
            let name = String(decoding: bytes[(entry + 46)..<nameEnd], as: UTF8.self)
            entry += 46 + nameLength + extra + comment
            let base = (name as NSString).lastPathComponent
            guard !name.hasSuffix("/"), !base.hasPrefix("._"), wanted(base), size < 4 << 20,
                  u32(local) == 0x0403_4B50 else { continue }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + packed <= bytes.count else { continue }
            let source = Array(bytes[start..<(start + packed)])
            if method == 0 {
                found.append((base, Data(source)))
            } else if method == 8 {
                var out = [UInt8](repeating: 0, count: max(size, 1))
                let written = compression_decode_buffer(&out, out.count, source, source.count, nil, COMPRESSION_ZLIB)
                if written == size { found.append((base, Data(out[0..<written]))) }
            }
        }
        return found
    }
}
