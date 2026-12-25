// Xenith: the PS Vita part, Hinoki (Vita3K for iOS) inside Xenith (see Xenith's emulators/vita/stage.py, which puts this
// file with Hinoki's own sources, and emulators/XenithEmulatorPart.h, what Xenith and a part know of each other).
//
// Hinoki's library, settings and JIT setup are not here. A game runs in SDL's window with Hinoki's touch controls and
// in-game menu over it; the settings pages (XenithVitaPages.swift) are in a window of the part's.

import GameController
import SwiftUI
import UIKit

@objc(XenithVita)
public final class XenithVita: NSObject, XenithEmulatorPart {
    /// What a save state is said to be made with; the pinned Hinoki (fetch.sh).
    static let version = "Xenith (Hinoki 13f420f)"
    static let bundle = Bundle(for: XenithVita.self)

    /// Documents/Emulators/PlayStation Vita: Hinoki's folder, with its settings and save states, and
    /// the console's drives (ux0, vs0…) in `vita`.
    private static var documents = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private static var library = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    private static var host: XenithEmulatorHost?
    private static var started: Bool?              // Hinoki set up, or could not be
    private static var game: String?               // the folder of the game Xenith started
    private static var covered = false             // Xenith's cover is up for it
    private static var looping = false             // XenithVitaRun is on the stack
    private static var pictures: UInt64 = 0        // the pictures shown before this game
    private static var watch: Timer?
    private static var window: UIWindow?           // for the pages
    private static weak var below: UIWindow?
    private static var pageClosed: (() -> Void)?   // an open page's
    private static var known: [Game] = []
    private static let queue = DispatchQueue(label: "org.xenith.vita.files")

    // The JIT code region. Hinoki makes a code cache per thread of a game: with less room fewer of them are large.
    private static let jitWant = 512 << 20, jitLeast = 128 << 20

    struct Game: Codable {
        var id: String       // PCSE00000
        var title: String
        var folder: String   // under the part's Documents
        var path: String { XenithVita.documents.appendingPathComponent(folder).path }
    }

    // ---- Xenith's side ---------------------------------------------------------------------------------------------

    @objc(openWithDocuments:library:host:)
    public static func open(withDocuments documents: URL, library: URL, host: XenithEmulatorHost) {
        self.documents = documents
        self.library = library
        self.host = host
        for folder in [documents, library] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        XenithVitaSetFolders(documents.path, bundle.resourcePath ?? bundle.bundlePath)
        let line: @convention(c) (UnsafePointer<CChar>?) -> Void = { text in
            if let text { XenithVita.trace(String(cString: text)) }
        }
        XenithVitaSetTrace(line)
        XenithVitaJITSetTrace(line)
        if let data = try? Data(contentsOf: knownFile), let games = try? JSONDecoder().decode([Game].self, from: data) {
            known = games
        }
    }

    @objc public static func needsJIT() -> Bool { true }

    @objc public static func games() -> [[XenithEmulatorGameKey: Any]] {
        var list = setupTile().map { [$0] } ?? []
        for info in known {
            var entry: [XenithEmulatorGameKey: Any] = [.path: info.path, .title: info.title,
                                                       XenithEmulatorGameKey(rawValue: "id"): info.id]
            if let icon = try? Data(contentsOf: URL(fileURLWithPath: info.path + "/sce_sys/icon0.png")) { entry[.icon] = icon }
            list.append(entry)
        }
        return list
    }

    /// Looks through the games' folders without setting Hinoki up, which takes 4 GB of addresses.
    @objc(refreshGames:)
    public static func refreshGames(_ done: @escaping () -> Void) {
        let top = documents
        queue.async {
            let found = scan(top)
            DispatchQueue.main.async {
                known = found
                if let data = try? JSONEncoder().encode(found) { try? data.write(to: knownFile, options: .atomic) }
                done()
            }
        }
    }

    @objc(pictureOf:wide:done:)
    public static func picture(of game: String, wide: Bool, done: @escaping (UIImage?) -> Void) {
        if game == setupPath {
            let picture = wide ? nil : setupPicture()
            DispatchQueue.main.async { done(picture) }
            return
        }
        queue.async {
            // The game's own: its icon (128 × 128), and the picture behind its page or its start picture (960 × 544)
            let names = wide ? ["pic0.png", "livearea/contents/bg0.png", "livearea/contents/bg.png"] : ["icon0.png"]
            let picture = names.lazy.compactMap { UIImage(contentsOfFile: game + "/sce_sys/" + $0) }.first
            DispatchQueue.main.async { done(picture) }
        }
    }

    @objc(takesFile:)
    public static func takesFile(_ file: URL) -> Bool {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        return XenithVitaKind(file.path) != 0
    }

    @objc(addFile:progress:done:)
    public static func addFile(_ file: URL, progress: @escaping (Double) -> Void, done: @escaping (String?) -> Void) {
        install(file, zrif: "", progress: progress) { problem, _ in done(problem) }
    }

    @objc(addFile:forSetup:progress:done:)
    public static func addFile(_ file: URL, forSetup item: String, progress: @escaping (Double) -> Void,
                               done: @escaping (String?) -> Void) {
        let scoped = file.startAccessingSecurityScopedResource()
        let kind = XenithVitaKind(file.path)
        if scoped { file.stopAccessingSecurityScopedResource() }
        guard item == setupPath, kind == 1 else {
            done("This is not PS Vita firmware. It comes as a .PUP file.")
            return
        }
        install(file, zrif: "", progress: progress) { problem, _ in done(problem) }
    }

    /// Any file Hinoki takes; `done` with what went wrong, or what was done.
    static func install(_ file: URL, zrif: String, progress: @escaping (Double) -> Void = { _ in },
                        done: @escaping (String?, String) -> Void) {
        guard game == nil else {
            done("Close the running game first.", "")
            return
        }
        guard setUp() else {
            done("Hinoki could not be set up.", "")
            return
        }
        let scoped = file.startAccessingSecurityScopedResource()
        let encrypted = "This version of Xenith cannot open encrypted PS Vita games. Use a decrypted copy (.vpk or .zip) of your game."
        if !XenithVitaTakesPackages(), [3, 5].contains(XenithVitaKind(file.path)) {
            if scoped { file.stopAccessingSecurityScopedResource() }
            done(encrypted, "")
            return
        }
        progress(0)
        queue.async {
            let told = Told(progress)
            var message: UnsafeMutablePointer<CChar>?
            let worked = v3k_install(file.path, zrif, { context, percent in
                guard let context else { return }
                Unmanaged<Told>.fromOpaque(context).takeUnretainedValue().tell(Double(percent) / 100)
            }, Unmanaged.passUnretained(told).toOpaque(), &message)
            withExtendedLifetime(told) {}
            var text = takeString(message) ?? ""
            if !worked, !XenithVitaTakesPackages(), text.contains("license") { text = encrypted }
            if scoped { file.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async {
                trace("import of \(file.lastPathComponent): \(worked ? "done" : "failed"). \(text)")
                progress(1)
                refreshGames { done(worked ? nil : (text.isEmpty ? "Hinoki could not import this file." : text), text) }
            }
        }
    }

    /// Hinoki reports far more often than a progress bar needs.
    private final class Told: @unchecked Sendable {
        private let progress: (Double) -> Void
        private var last = 0.0
        init(_ progress: @escaping (Double) -> Void) { self.progress = progress }
        func tell(_ part: Double) {
            guard abs(part - last) >= 0.01 else { return }
            last = part
            let progress = progress
            DispatchQueue.main.async { progress(min(max(part, 0), 1)) }
        }
    }

    @objc(play:)
    public static func play(_ path: String) {
        guard game == nil, pageClosed == nil else { return }
        guard let info = known.first(where: { $0.path == path }), FileManager.default.fileExists(atPath: path) else {
            host?.emulatorGame(path, needsAttention: "This game's files are not there any more.")
            return
        }
        guard firmware.main else {
            host?.emulatorGame(path, needsAttention: "Hinoki needs your PS Vita's firmware. Import its .PUP file with the Import Firmware tile in the PlayStation Vita tab.")
            return
        }
        guard activeScene() != nil, setUp() else {
            host?.emulatorGame(path, needsAttention: "Hinoki could not be started.")
            return
        }
        game = path
        covered = true
        host?.emulatorGameStarts(path)
        // At every start: the room is one emulator's at a time.
        guard XenithVitaJITBorrow(jitWant, jitLeast) > 0 else {
            fail(path, "There is no room for Hinoki's JIT. Close Xenith completely, open it again and start the game once more.")
            return
        }
        if XenithVitaJITReady() {
            prepared(path, info)
            return
        }
        guard let ask = host?.emulatorNeedsJIT else {
            fail(path, "Hinoki needs JIT, which this Xenith cannot turn on.")
            return
        }
        status("Turning on JIT…")
        trace("asks Xenith for JIT")
        ask { attached, problem in
            guard game == path else {
                if attached { XenithVitaJITLetGo() }
                return
            }
            guard attached else {
                fail(path, "Hinoki needs JIT: \(problem ?? "the debugger did not attach").")
                return
            }
            prepared(path, info, attached: true)
        }
    }

    private static func prepared(_ path: String, _ info: Game, attached: Bool = false) {
        let failed = XenithVitaJITPrepare().map { String(cString: $0) }
        if attached { XenithVitaJITLetGo() }
        if let failed {
            fail(path, "Hinoki needs JIT: \(failed).")
            return
        }
        guard XenithVitaMakeCaches() else {
            fail(path, "Hinoki could not set up its JIT code caches.")
            return
        }
        status("Starting…")
        // Not from here: this may be a block of the main queue, which would then wait for the game to end.
        shared.perform(#selector(run), with: [path, info.id, info.title], afterDelay: 0, inModes: [.common])
    }

    private static let shared = XenithVita()

    @objc private func run(_ what: [String]) {
        Self.loop(path: what[0], id: what[1], title: what[2])
    }

    private static func loop(path: String, id: String, title: String) {
        guard game == path, !looping else { return }  // quit while JIT was being turned on
        prepareLaunch(id: id, title: title, path: path)
        below = activeScene()?.windows.first { $0.isKeyWindow }
        pictures = v3k_presented_frame_count()
        let since = Date()
        let timer = Timer(timeInterval: 0.2, repeats: true) { _ in
            // The game's picture, or whatever Hinoki has to say when there is none for long.
            if v3k_presented_frame_count() > pictures || Date().timeIntervalSince(since) > 40 {
                status(nil)
                watch?.invalidate()
                watch = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
        trace("starts \(title) (\(id)), JIT \(XenithVitaJITRegion(nil, nil) >> 20) MB")
        looping = true
        XenithVitaRun(id)  // until the game has closed
        looping = false
        watch?.invalidate()
        watch = nil
        let message = takeString(v3k_take_session_message())
        if let message, !message.isEmpty { host?.emulatorGame(path, needsAttention: message) }
        endGame(path)
    }

    /// What Hinoki's library does before a launch; the choices are this game's (XenithVitaGamePage).
    private static func prepareLaunch(id: String, title: String, path: String) {
        let own = UserDefaults.vita
        func set(_ name: String, _ value: String) { setenv(name, value, 1) }
        v3k_set_fast_cpu(v3k_game_fix_flag(id, "fast-cpu") == 1)
        set("V3K_RENDERER", (own.string(forKey: "v3k.renderer.\(id)") ?? own.string(forKey: "v3k.renderer")) == "metal" ? "metal" : "vulkan")
        set("V3K_PRECISE_SHADER_MATH", own.bool(forKey: "v3k.preciseMath.\(id)") ? "1" : "0")
        set("V3K_VERTEX_REALIGN_USER_OFF", own.bool(forKey: "v3k.vertexRealignOff.\(id)") ? "1" : "0")
        set("HINOKI_VITA_PROFILE", GamePerformanceProfile.custom.rawValue)
        set("V3K_PSTV_GAME", ["", "1", "0"][min(max(own.integer(forKey: "v3k.pstv.\(id)"), 0), 2)])
        set("V3K_VITA_SKIP_MODS", "0")
        FrameGeneration.apply(for: id)
        v3k_savestate_restore_on_launch(nil)
        v3k_set_touchpad_port(-1)
        v3k_set_turbo_buttons(0)
        v3k_set_sticky_buttons(0)
        VitaSession.title = title
        VitaSession.titleId = id
        VitaSession.gamePath = path
        VitaSession.iconPath = path + "/sce_sys/icon0.png"
        VitaSession.appVersion = nil
        VitaSession.startedAt = Date()
    }

    @objc public static func quit() {
        guard let path = game else { return }
        covered = true
        status("Closing…")
        guard looping else {
            endGame(path)  // not started yet (JIT being turned on)
            return
        }
        // A paused game does not see the request.
        v3k_set_game_paused(2, false)
        v3k_set_game_paused(1, false)
        v3k_pad_request_exit()
    }

    @objc public static func isRunning() -> Bool { game != nil }

    // The gallery and TV mode (TVMode in Hinoki's TouchControls.swift, changed by stage.py).
    @MainActor @objc public static func pictureView() -> UIView? { game == nil ? nil : TVMode.xenithPicture }

    @MainActor @objc(showPictureIn:fill:)
    public static func showPicture(in place: UIView?, fill: Bool) { TVMode.xenithShow(in: place) }

    @MainActor @objc public static func openMenu() {
        if game != nil { v3kControlsShowMenu() }
    }

    @objc public static func orientations() -> UIInterfaceOrientationMask {
        if game == nil { return [] }
        return PortraitMode.allowed ? [.landscape, .portrait] : .landscape
    }

    @objc(openSettingsClosed:)
    public static func openSettingsClosed(_ closed: @escaping () -> Void) {
        openPage(closed) { AnyView(XenithVitaSettingsPage(done: $0)) }
    }

    @objc(openGame:closed:)
    public static func openGame(_ path: String, closed: @escaping () -> Void) {
        guard let info = known.first(where: { $0.path == path }) else {
            DispatchQueue.main.async(execute: closed)
            return
        }
        openPage(closed) { AnyView(XenithVitaGamePage(game: info, done: $0)) }
    }

    // ---- a game's start and end ------------------------------------------------------------------------------------

    private static func setUp() -> Bool {
        if let started { return started }
        let worked = XenithVitaStart()
        started = worked
        trace(worked ? "Hinoki set up" : "Hinoki could not be set up")
        return worked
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
        below?.makeKeyAndVisible()
        trace("ended: \((path as NSString).lastPathComponent)")
        host?.emulatorGameEnded(path)
    }

    private static func status(_ text: String?) {
        guard covered, let path = game else { return }
        if text == nil { covered = false }
        host?.emulatorGame?(path, status: text)
    }

    // ---- the pages' window -----------------------------------------------------------------------------------------

    static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private static func openPage(_ closed: @escaping () -> Void, _ page: (@escaping () -> Void) -> AnyView) {
        guard game == nil, pageClosed == nil, let scene = activeScene(), setUp() else {
            DispatchQueue.main.async(execute: closed)
            return
        }
        pageClosed = closed
        below = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: page {
            let closed = pageClosed
            pageClosed = nil
            self.window?.isHidden = true
            self.window = nil
            below?.makeKey()
            refreshGames { closed?() }
        })
        self.window = window
        window.makeKeyAndVisible()
    }

    // ---- files -----------------------------------------------------------------------------------------------------

    private static var knownFile: URL { library.appendingPathComponent("games.json") }

    /// What of the console's firmware is there: the system (PSVUPDAT.PUP), and the fonts, a package of their own.
    static var firmware: (main: Bool, fonts: Bool) {
        func has(_ drive: String) -> Bool {
            !((try? FileManager.default.contentsOfDirectory(atPath: documents.appendingPathComponent("vita/" + drive).path)) ?? []).isEmpty
        }
        return (has("vs0"), has("sa0"))
    }

    private static func scan(_ top: URL) -> [Game] {
        let apps = top.appendingPathComponent("vita/ux0/app")
        return ((try? FileManager.default.contentsOfDirectory(atPath: apps.path)) ?? []).compactMap { name -> Game? in
            guard !name.hasPrefix("."), let sfo = try? Data(contentsOf: apps.appendingPathComponent(name + "/sce_sys/param.sfo")) else { return nil }
            let about = sfoTexts(sfo)
            let title = (about["TITLE"] ?? about["STITLE"] ?? name).replacingOccurrences(of: "\n", with: " ")
            return Game(id: name, title: title, folder: "vita/ux0/app/" + name)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The texts of a param.sfo: a header, a table of 16-byte entries, the keys, the values.
    static func sfoTexts(_ data: Data) -> [String: String] {
        let bytes = [UInt8](data)
        func u16(_ at: Int) -> Int { at + 2 <= bytes.count ? Int(bytes[at]) | Int(bytes[at + 1]) << 8 : 0 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        func text(_ at: Int, _ most: Int) -> String {
            guard at < bytes.count else { return "" }
            return String(decoding: bytes[at..<min(bytes.count, at + most)].prefix { $0 != 0 }, as: UTF8.self)
        }
        guard bytes.starts(with: [0, 0x50, 0x53, 0x46]) else { return [:] }
        let keys = u32(8), values = u32(12)
        var found: [String: String] = [:]
        for entry in 0..<min(u32(16), 256) {
            let at = 20 + entry * 16
            guard u16(at + 2) == 0x0204 else { continue }
            found[text(keys + u16(at), 64)] = text(values + u32(at + 12), u32(at + 4))
        }
        return found
    }

    // ---- the import tile in the PlayStation Vita tab ---------------------------------------------------------------

    static let setupPath = "vita-setup:firmware"

    private static func setupTile() -> [XenithEmulatorGameKey: Any]? {
        let have = firmware
        // Once both are there the tile goes; later firmware is imported from the settings.
        guard !(have.main && have.fonts) else { return nil }
        var tile: [XenithEmulatorGameKey: Any] = [
            .path: setupPath, .title: have.main ? "Import Font Package" : "Import Firmware",
            XenithEmulatorGameKey(rawValue: "setup"): ["public.data"],
            XenithEmulatorGameKey(rawValue: "note"): have.main ? "Firmware installed; games also need the font package (.PUP)"
                : "Hinoki needs your PS Vita's firmware (.PUP)"]
        if let picture = setupPicture().pngData() { tile[.icon] = picture }
        return tile
    }

    /// A cover for the tile, as the Switch tab's have: the symbol on a dark card.
    private static func setupPicture() -> UIImage {
        let fonts = firmware.main
        let size = CGSize(width: 600, height: 900)
        return UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.12, green: 0.13, blue: 0.17, alpha: 1).cgColor,
                          UIColor(red: 0.05, green: 0.05, blue: 0.07, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            func symbol(_ name: String, _ points: CGFloat, _ color: UIColor, y: CGFloat) {
                guard let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: points, weight: .semibold))?
                    .withTintColor(color, renderingMode: .alwaysOriginal) else { return }
                image.draw(at: CGPoint(x: (size.width - image.size.width) / 2, y: y - image.size.height / 2))
            }
            func line(_ text: String, _ points: CGFloat, _ color: UIColor, y: CGFloat) {
                let line = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: points, weight: .bold), .foregroundColor: color])
                line.draw(at: CGPoint(x: (size.width - line.size().width) / 2, y: y))
            }
            symbol(fonts ? "textformat" : "cpu.fill", 190, .white, y: 300)
            line(fonts ? "Fonts" : "Firmware", 64, .white, y: 520)
            line("Tap to import", 40, Theme.accentUIColor, y: 610)
            symbol("plus.circle.fill", 70, Theme.accentUIColor, y: 760)
        }
    }

    static func trace(_ line: String) {
        let text = "vita: " + line
        if Thread.isMainThread {
            host?.emulatorLog(text)
        } else {
            DispatchQueue.main.async { host?.emulatorLog(text) }
        }
    }
}

/// Xenith's way back to the library during a game, as on its other parts: a tab halfway down the left edge (the first tap
/// opens it, the second leaves), and LB + RB + Menu held for 1.5 s on a controller. Hinoki's own Quit is in its menu.
@MainActor
final class XenithVitaLibraryTab: UIButton {
    private var open = false
    private var closing: Timer?
    private var poll: Timer?
    private var since: Date?

    static func put(on window: UIWindow) {
        let tab = XenithVitaLibraryTab(frame: .zero)
        tab.translatesAutoresizingMaskIntoConstraints = false
        window.addSubview(tab)
        NSLayoutConstraint.activate([tab.leadingAnchor.constraint(equalTo: window.leadingAnchor),
                                     tab.centerYAnchor.constraint(equalTo: window.centerYAnchor)])
        tab.addTarget(tab, action: #selector(tapped), for: .touchUpInside)
        tab.look()
        let poll = Timer(timeInterval: 0.1, repeats: true) { [weak tab] timer in
            guard let tab else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated { tab.controller() }
        }
        RunLoop.main.add(poll, forMode: .common)
        tab.poll = poll
    }

    private func look() {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: open ? "square.grid.2x2.fill" : "chevron.right",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: open ? 15 : 13, weight: .bold))
        config.title = open ? "Library" : nil
        config.imagePadding = 6
        config.baseForegroundColor = .white
        config.background.backgroundColor = UIColor.black.withAlphaComponent(open ? 0.75 : 0.35)
        config.background.cornerRadius = 14
        config.contentInsets = open ? .init(top: 13, leading: 14, bottom: 13, trailing: 16) : .init(top: 20, leading: 6, bottom: 20, trailing: 8)
        configuration = config
        alpha = open ? 1 : 0.6
        accessibilityLabel = open ? "Back to Library" : "Library"
    }

    @objc private func tapped() {
        if open {
            XenithVita.trace("Library tab")
            XenithVita.quit()
            return
        }
        open = true
        look()
        closing?.invalidate()
        let timer = Timer(timeInterval: 4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.open = false
                self?.look()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        closing = timer
    }

    private func controller() {
        let pressed = GCController.controllers().contains { controller in
            guard let pad = controller.extendedGamepad else { return false }
            return pad.leftShoulder.isPressed && pad.rightShoulder.isPressed && pad.buttonMenu.isPressed
        }
        if !pressed {
            since = nil
        } else if let began = since {
            if Date().timeIntervalSince(began) >= 1.5 {
                since = .distantFuture  // once per hold
                XenithVita.trace("LB + RB + Menu")
                XenithVita.quit()
            }
        } else {
            since = Date()
        }
    }
}
