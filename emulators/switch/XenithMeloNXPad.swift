// Xenith: the touch controls of a game held upright with one of Xenith's skins (ios-app/pad_skins.h; see Xenith's
// emulators/switch/stage.py, which puts this file with MeloNX's own sources).
//
// MeloNX's own controls (the Melo-Controller package) draw their keys themselves and have the left stick under the
// D-pad, the right one under A, B, X and Y. With a skin the case below the picture gets controls of its own instead,
// arranged as on Xenith's other upright games. They speak to the same virtual controller. Without a skin, lying, or
// with a layout the player made in MeloNX's editor, MeloNX's controls are there as they always were.

import Combine
import Melo_Controller
import SwiftUI
import UIKit

/// XenithPads, the app's class: the part does not link against the app.
@objc private protocol XenithPadCalls {
    @objc(dress:console:controls:) func dress(_ deck: UIView, console: String, controls: [[String: Any]]) -> Bool
    @objc(dresses:) func dresses(_ console: String) -> Bool
}

enum XenithMeloNXSkin {
    static let changed = Notification.Name("XenithPadSkinChanged")
    private static let console = "switch"
    private static let pads: XenithPadCalls? = NSClassFromString("XenithPads").map {
        unsafeBitCast($0 as AnyObject, to: XenithPadCalls.self)
    }

    static var chosen: Bool { pads?.dresses(console) ?? false }

    static func dress(_ deck: UIView, _ controls: [[String: Any]]) {
        _ = pads?.dress(deck, console: console, controls: controls)
    }

    /// Whether the player placed MeloNX's controls otherwise, for this game or for all: the file the package reads.
    static func ownLayout(_ gameId: String) -> Bool {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        for name in [gameId, "default"] where !name.isEmpty {
            if let data = try? Data(contentsOf: documents.appendingPathComponent("controller_layouts/\(name).json")) {
                return (try? JSONDecoder().decode(LayoutConfig.self, from: data)) != LayoutConfig()
            }
        }
        return false
    }
}

/// Where the game's picture is in the window, told by MeloNX's MetalViewContainer.
final class XenithMeloNXScreen: ObservableObject {
    static let shared = XenithMeloNXScreen()
    @Published var picture = CGRect.zero
    /// How far the Library tab moves to be beside the picture instead of over the drawn controls.
    @Published var tabShift: CGFloat = 0
}

extension View {
    func xenithFrame(_ told: @escaping (CGRect) -> Void) -> some View {
        background(GeometryReader { geometry in
            Color.clear
                .onAppear { told(geometry.frame(in: .global)) }
                .onChange(of: geometry.frame(in: .global)) { told($0) }
        })
    }

    func xenithReportsPicture() -> some View {
        xenithFrame { XenithMeloNXScreen.shared.picture = $0 }
    }
}

/// MeloNX's controls, or the drawn ones.
struct XenithMeloNXControls<Own: View>: View {
    let gameId: String
    let statistics: StatisticsHandler
    private let own: () -> Own
    @ObservedObject private var screen = XenithMeloNXScreen.shared
    @ObservedObject private var settings = NativeSettingsManager.shared
    @State private var whole = CGRect.zero
    @State private var chosen = XenithMeloNXSkin.chosen
    @State private var ownLayout = true
    @State private var menu = CGRect.zero

    init(gameId: String, statistics: StatisticsHandler, @ViewBuilder own: @escaping () -> Own) {
        (self.gameId, self.statistics, self.own) = (gameId, statistics, own)
    }

    /// Only with the picture at the top of an upright screen; a stretched one leaves nothing below it.
    private var drawn: Bool {
        chosen && !ownLayout && whole.height > whole.width && screen.picture.height > 0
            && screen.picture.minY < whole.height * 0.2 && whole.maxY - screen.picture.maxY >= 240
    }

    var body: some View {
        ZStack {
            Color.clear
                .xenithFrame { whole = $0 }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            if drawn {
                ZStack {
                    XenithMeloNXPad(top: screen.picture.maxY, clicks: settings.stickButton(false).bool,
                                    menu: settings.showScreenShotButton(true).value) { menu = $0 }
                    if menu.width > 0 {
                        InGameConfigView(xenithDrawn: true).position(x: menu.midX, y: menu.midY)
                    }
                    // Over the picture: its place below it is the case's.
                    if settings.performacehud(false).bool, settings.overlayBelowScreen(true).bool {
                        PerformanceOverlayView(statisticsHandler: statistics)
                            .frame(width: screen.picture.width, height: screen.picture.height,
                                   alignment: settings.performancePosition(PerformanceOverlayPosition.topRight).value.alignment)
                            .position(x: screen.picture.midX, y: screen.picture.midY)
                            .allowsHitTesting(false)
                    }
                }
                .ignoresSafeArea()
            } else {
                own()
            }
        }
        .onAppear {
            ownLayout = XenithMeloNXSkin.ownLayout(gameId)
            chosen = XenithMeloNXSkin.chosen
            moveTab(drawn)
        }
        .onDisappear { moveTab(false) }
        .onReceive(NotificationCenter.default.publisher(for: XenithMeloNXSkin.changed).receive(on: DispatchQueue.main)) { _ in
            chosen = XenithMeloNXSkin.chosen
        }
        .onChange(of: drawn) { moveTab($0) }
        .onChange(of: screen.picture) { _ in moveTab(drawn) }
    }

    private func moveTab(_ drawn: Bool) {
        let shift = drawn ? screen.picture.midY - whole.midY : 0
        if screen.tabShift != shift { screen.tabShift = shift }
    }
}

private struct XenithMeloNXPad: UIViewRepresentable {
    let top: CGFloat
    let clicks: Bool
    let menu: Bool
    let placedMenu: (CGRect) -> Void

    func makeUIView(context: Context) -> XenithMeloNXPadView { XenithMeloNXPadView() }

    func updateUIView(_ pad: XenithMeloNXPadView, context: Context) {
        pad.placedMenu = placedMenu
        if pad.top != top || pad.clicks != clicks || pad.menu != menu {
            (pad.top, pad.clicks, pad.menu) = (top, clicks, menu)
            pad.setNeedsLayout()
        }
    }
}

/// The case with its controls. All touches come to this view, so that a finger can slide from key to key and the
/// D-pad has its diagonals; the keys only show what is held (their `highlighted` is what the skin follows).
final class XenithMeloNXPadView: UIView {
    var top: CGFloat = 0
    var clicks = false
    var menu = false
    var placedMenu: ((CGRect) -> Void)?

    private final class Key: UIControl {
        let button: VirtualControllerButton
        let kind: String, label: String, color: Int

        init(_ button: VirtualControllerButton, _ kind: String, _ label: String, _ color: Int = 0) {
            (self.button, self.kind, self.label, self.color) = (button, kind, label, color)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = true
            accessibilityLabel = label
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    }

    private final class Stick: UIView {
        let right: Bool
        let knob = UIView()
        var held = false

        init(right: Bool) {
            self.right = right
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            addSubview(knob)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard !held else { return }
            knob.bounds.size = CGSize(width: bounds.width * 0.5, height: bounds.width * 0.5)
            knob.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    private enum Finger { case keys(Set<Key>), stick(Stick) }

    private let deck = UIView()
    private let menuKey = UIView()
    private let cross = [Key(.dPadUp, "pad", "Up"), Key(.dPadDown, "pad", "Down"),
                         Key(.dPadLeft, "pad", "Left"), Key(.dPadRight, "pad", "Right")]
    private let a = Key(.A, "round", "A", 0), b = Key(.B, "round", "B", 1)
    private let x = Key(.X, "round", "X", 2), y = Key(.Y, "round", "Y", 3)
    private let l = Key(.leftShoulder, "shoulder", "L"), r = Key(.rightShoulder, "shoulder", "R")
    private let zl = Key(.leftTrigger, "shoulder", "ZL"), zr = Key(.rightTrigger, "shoulder", "ZR")
    private let minus = Key(.back, "small", "−"), plus = Key(.start, "small", "+")
    private let l3 = Key(.leftStick, "small", "L3"), r3 = Key(.rightStick, "small", "R3")
    private let left = Stick(right: false), right = Stick(right: true)
    private var single: [Key] { [a, b, x, y, l, r, zl, zr, minus, plus, l3, r3] }
    private var fingers: [UITouch: Finger] = [:]
    private var held: Set<Key> = []
    private let tap = UIImpactFeedbackGenerator(style: .soft)

    init() {
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        deck.backgroundColor = UIColor(white: 0.075, alpha: 1)
        deck.clipsToBounds = true
        deck.isUserInteractionEnabled = false
        addSubview(deck)
        for view in cross + single + [left, right, menuKey] as [UIView] { deck.addSubview(view) }
        NotificationCenter.default.addObserver(self, selector: #selector(skinChanged), name: XenithMeloNXSkin.changed, object: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func skinChanged() { setNeedsLayout() }

    /// The picture above the case keeps its touches.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { deck.frame.contains(point) }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func willMove(toWindow window: UIWindow?) {
        super.willMove(toWindow: window)
        if window == nil { letGo() }
    }

    // ---- the arrangement: game-host/upright_layout.h's ---------------------------------------------------------------

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width, height = bounds.height - top
        guard width > 0, height > 0, let window else { return }
        deck.frame = CGRect(x: 0, y: top, width: width, height: height)
        let floor = height - max(window.safeAreaInsets.bottom, 10)
        let edge = min(max(width * 0.035, 12), 24)
        let tall = bounds.height >= width * 1.7  // the groups below each other instead of side by side
        let fits = min((width - 2 * edge) / (tall ? 328 : 434), (floor - 64) / (tall ? 340 : 236))
        let scale = min(max(fits, 0.8), 1.35)
        let above = tall ? min(scale, (width - 2 * edge) / 372) : scale  // of the uppermost row
        let key = 41 * scale, step = 45 * scale, stick = 106 * scale, shoulder = 56 * above, row = 42 * above

        func place(_ view: UIView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
        }
        let rowY = 12 + row / 2
        let first = edge + shoulder / 2, second = first + shoulder + 8 * above
        place(zl, first, rowY, shoulder, row)
        place(l, second, rowY, shoulder, row)
        place(r, width - second, rowY, shoulder, row)
        place(zr, width - first, rowY, shoulder, row)
        let small = (tall ? 46 : 58) * min(above, 1.15)
        place(minus, width / 2 - small / 2 - 4, rowY, row, row)
        place(plus, width / 2 + small / 2 + 4, rowY, row, row)

        let cluster = step + key / 2  // from the middle of a group of four to its outer edge
        let upperMost = rowY + row / 2 + (tall ? 56 : 10) + cluster
        let lowerMost = floor - 6 - cluster - (tall ? key * 0.7 : 0)
        let apart = min(lowerMost - upperMost, (tall ? 150 : 122) * scale)
        let upper = (upperMost + lowerMost - apart) / 2, lower = upper + apart
        let outer = edge + max(stick / 2, cluster), inner = outer + (tall ? 24 : 78) * scale
        place(left, outer, upper, stick, stick)
        place(right, width - inner, lower, stick, stick)
        func four(_ x: CGFloat, _ y: CGFloat, _ keys: [Key]) {  // up, down, left, right
            place(keys[0], x, y - step, key, key)
            place(keys[1], x, y + step, key, key)
            place(keys[2], x - step, y, key, key)
            place(keys[3], x + step, y, key, key)
        }
        four(inner, lower, cross)
        four(width - outer, upper, [self.x, b, y, a])
        let click = lower + (tall ? cluster + key * 0.2 : step)
        place(l3, edge + key / 2, click, key, key)
        place(r3, width - edge - key / 2, click, key, key)
        l3.isHidden = !clicks
        r3.isHidden = !clicks
        menuKey.isHidden = !menu
        place(menuKey, width / 2, (tall ? rowY + row / 2 + 10 : upper - step - key / 2 + 4) + 20, 40, 40)
        left.layoutIfNeeded()
        right.layoutIfNeeded()

        var controls: [[String: Any]] = single.filter { !$0.isHidden }.map {
            ["kind": $0.kind, "label": $0.label, "color": $0.color, "view": $0]
        }
        controls += [left, right].map { ["kind": "stick", "label": "", "color": 0, "view": $0, "knob": $0.knob] }
        controls.append(["kind": "pad", "label": "", "color": 0, "views": cross])
        if menu { controls.append(["kind": "menu", "label": "", "color": 0, "view": menuKey]) }
        XenithMeloNXSkin.dress(deck, controls)

        let frame = menu ? menuKey.frame.offsetBy(dx: 0, dy: top) : .zero
        DispatchQueue.main.async { [weak self] in self?.placedMenu?(frame) }  // not while SwiftUI lays out
    }

    // ---- touches -----------------------------------------------------------------------------------------------------

    /// How far a point is from a control's middle, 1 at its edge.
    private func reach(_ point: CGPoint, _ view: UIView, round: Bool) -> CGFloat {
        let dx = abs(point.x - view.center.x) / (view.bounds.width / 2), dy = abs(point.y - view.center.y) / (view.bounds.height / 2)
        return round ? hypot(dx, dy) : max(dx, dy)
    }

    private func keys(at point: CGPoint, within limit: CGFloat) -> Set<Key> {
        let middle = CGPoint(x: cross[0].center.x, y: cross[2].center.y), key = cross[0].bounds.width
        let dx = point.x - middle.x, dy = point.y - middle.y, far = hypot(dx, dy)
        if far <= middle.y - cross[0].center.y + key * 0.7 {
            guard far > key * 0.25 else { return [] }
            var on: Set<Key> = []  // eight directions of 45 degrees
            if abs(dx) > far * 0.383 { on.insert(dx < 0 ? cross[2] : cross[3]) }
            if abs(dy) > far * 0.383 { on.insert(dy < 0 ? cross[0] : cross[1]) }
            return on
        }
        let near = single.filter { !$0.isHidden }
            .map { ($0, reach(point, $0, round: $0.kind != "shoulder")) }
            .min { $0.1 < $1.1 }
        guard let near, near.1 <= limit else { return [] }
        return [near.0]
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: deck)
            let direct = keys(at: point, within: 1)
            if direct.isEmpty, let stick = [left, right].first(where: { !$0.held && reach(point, $0, round: true) <= 1.15 }) {
                stick.held = true
                fingers[touch] = .stick(stick)
                move(stick, to: point)
            } else {
                fingers[touch] = .keys(direct.isEmpty ? keys(at: point, within: 1.35) : direct)
            }
        }
        holdKeys()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: deck)
            switch fingers[touch] {
            case .stick(let stick): move(stick, to: point)
            case .keys: fingers[touch] = .keys(keys(at: point, within: 1.35))
            case nil: break
            }
        }
        holdKeys()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if case .stick(let stick) = fingers.removeValue(forKey: touch) { rest(stick) }
        }
        holdKeys()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }

    private func letGo() {
        for case .stick(let stick) in fingers.values { rest(stick) }
        fingers = [:]
        holdKeys()
    }

    private func holdKeys() {
        var now: Set<Key> = []
        for case .keys(let keys) in fingers.values { now.formUnion(keys) }
        guard now != held else { return }
        let before = held
        held = now
        for key in before.subtracting(now) {
            key.isHighlighted = false
            VirtualControllerManager.shared.buttonReleased(key.button)
        }
        for key in now.subtracting(before) {
            key.isHighlighted = true
            VirtualControllerManager.shared.buttonPressed(key.button)
            tap.impactOccurred()
        }
    }

    /// The same dead zone and gain as MeloNX's stick.
    private func move(_ stick: Stick, to point: CGPoint) {
        let reach = stick.bounds.width * 0.36
        var dx = (point.x - stick.center.x) / reach, dy = (point.y - stick.center.y) / reach
        let far = hypot(dx, dy)
        if far > 1 { (dx, dy) = (dx / far, dy / far) }
        stick.knob.center = CGPoint(x: stick.bounds.midX + dx * reach, y: stick.bounds.midY + dy * reach)
        let size = min(far, 1), gain = size > 0.08 ? (size - 0.08) / 0.92 / size * 1.2 : 0
        VirtualControllerManager.shared.joystickMoved(
            position: CGPoint(x: max(-1, min(1, dx * gain)), y: max(-1, min(1, dy * gain))), right: stick.right)
    }

    private func rest(_ stick: Stick) {
        stick.held = false
        VirtualControllerManager.shared.joystickMoved(position: .zero, right: stick.right)
        UIView.animate(withDuration: 0.12) {
            stick.knob.center = CGPoint(x: stick.bounds.midX, y: stick.bounds.midY)
        }
    }
}
