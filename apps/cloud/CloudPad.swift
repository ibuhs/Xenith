// A gamepad on the screen for the streamed games of Xbox Cloud Gaming, GeForce NOW and Amazon Luna. Compiled into each page
// (tools/build-apps.sh). The services read controllers through the browser's gamepad interface; a script gives their pages one
// more there, with the buttons of an Xbox controller, and this file's touch controls hold it.
// Upright (an open iPhone Duo too, with the fold between them) the page is above and the controls are on a case below it, with
// Xenith's skins (ios-app/pad_skins.h); lying they are see-through over the picture, as in Xenith's other games.
import GameController
import Observation
import UIKit
import WebKit

@Observable
final class CloudPad {
    static let shared = CloudPad()
    static let key = "XenithCloudPad"  // 0 Auto: while a game streams and no controller is connected, 1 On, 2 Off

    private(set) var shown = false

    struct State: Equatable {
        var buttons: Set<Int> = []  // of the "standard" layout
        var axes: [Double] = [0, 0, 0, 0]
    }

    @ObservationIgnored private var streams = false
    @ObservationIgnored private var ending: DispatchWorkItem?
    @ObservationIgnored private var watches: [NSObjectProtocol] = []
    @ObservationIgnored private weak var page: WKWebView?
    @ObservationIgnored private var frames: [WKFrameInfo] = []  // inside the page, some services stream in one
    @ObservationIgnored private var state = State()
    @ObservationIgnored private var waiting: [State] = []
    @ObservationIgnored private var sentAt: CFTimeInterval = 0  // 0: nothing is on its way
    @ObservationIgnored private var lying = false
    @ObservationIgnored private var lastLine = ""

    private var mode: Int { min(max(UserDefaults.standard.integer(forKey: Self.key), 0), 2) }
    private var controllers: [GCController] {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["XENITH_CLOUD_PADS"] == "none" { return [] }  // the Mac's own one, in a test
        #endif
        return GCController.controllers().filter { $0.extendedGamepad != nil }
    }
    private var controller: Bool { !controllers.isEmpty }
    /// Whether the page sees it. Also before a game runs: the services ask for a controller first.
    private var connected: Bool { mode == 1 || mode == 0 && !controller }

    @ObservationIgnored private var middle: CGFloat = -1  // of the picture above the case, in the window

    private func tellTab() {  // which goes beside the picture (ios-app/app_page.mm)
        NotificationCenter.default.post(name: Notification.Name("XenithCloudPadLayout"), object: NSNumber(value: Double(middle)))
    }

    private init() {
        watches.append(NotificationCenter.default.addObserver(forName: Notification.Name("XenithCloudPadAsk"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { CloudPad.shared.tellTab() }
        })
        for name in [UserDefaults.didChangeNotification, .GCControllerDidConnect, .GCControllerDidDisconnect] {
            watches.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { CloudPad.shared.refresh() }
            })
        }
    }

    private var told = false
    private func refresh() {
        let now = mode == 1 || connected && streams
        if shown != now { shown = now }
        if !now, state != State() { hold(State()) }
        if told != connected { told = connected; hold(state, again: true) }
    }

    /// A game's stream runs, or not any more (CloudGame). It may stop for a moment when the connection is poor.
    func stream(_ runs: Bool) {
        ending?.cancel()
        ending = nil
        guard runs != streams else { return }
        if runs {
            streams = true
            refresh()
        } else {
            let end = DispatchWorkItem { [weak self] in
                self?.streams = false
                self?.refresh()
            }
            ending = end
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: end)
        }
    }

    // MARK: To the page

    func hold(_ new: State, again: Bool = false) {
        guard new != state || again else { return }
        state = new
        // Every press is sent; of a stick's places only the last one, when the page is slower than the finger.
        if let last = waiting.last, last.buttons == new.buttons { waiting[waiting.count - 1] = new } else { waiting.append(new) }
        send()
    }

    private func send() {
        let now = CACurrentMediaTime()
        guard !waiting.isEmpty, sentAt == 0 || now - sentAt > 0.5 else { return }
        guard let page else { return waiting = [] }
        let next = waiting.removeFirst()
        sentAt = now
        let call = "window.__xenithPad && window.__xenithPad.set(\(connected), \(next.buttons.sorted()), "
            + "[\(next.axes.map { String(format: "%.4f", $0) }.joined(separator: ","))], \(lying))"
        for frame in frames {
            page.evaluateJavaScript(call, in: frame, in: .page) { [weak self] result in
                if case .failure = result { self?.frames.removeAll { $0 === frame } }  // it is gone
            }
        }
        page.evaluateJavaScript(call) { [weak self] _, _ in
            guard let self, self.sentAt == now else { return }
            self.sentAt = 0
            self.send()
        }
    }

    final class Listener: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let said = message.body as? [String: Any] else { return }
            CloudPad.shared.heard(said, in: message.frameInfo, of: message.webView)
        }
    }

    private func heard(_ said: [String: Any], in frame: WKFrameInfo, of view: WKWebView?) {
        if said["here"] != nil {
            if frame.isMainFrame {
                page = view
                frames = []
            } else {
                frames = Array((frames + [frame]).suffix(8))
            }
            sentAt = 0
            hold(state, again: true)
        }
        // Documents/cloud-pad.log: which page asks for controllers, and how they are answered. The last 100 changes.
        let line = "\(frame.isMainFrame ? "page" : "frame") \(said["host"] as? String ?? "") \(said["here"] != nil ? "opened" : "reads controllers") "
            + "connected=\(connected) mode=\(mode) own controllers=\(controllers.map { $0.vendorName ?? "?" })"
        guard line != lastLine, let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        lastLine = line
        let file = folder.appendingPathComponent("cloud-pad.log")
        var lines = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.append("\(Date()) \(line)")
        try? (lines.suffix(100).joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    static func install(in configuration: WKWebViewConfiguration) {
        shared.page = nil
        shared.frames = []
        shared.waiting = []
        shared.sentAt = 0
        shared.state = State()
        shared.streams = false
        shared.refresh()
        configuration.userContentController.addUserScript(userScript)
        configuration.userContentController.add(Listener(), name: "xenithPad")
    }

    // Before the page's own scripts, which may keep the function they find. Only in the services' pages and the frames inside them.
    private static let userScript = WKUserScript(source: """
        (() => {
          const service = /^https:\\/\\/(play\\.geforcenow\\.com|play\\.xbox\\.com|www\\.xbox\\.com|luna\\.amazon\\.[a-z.]+)$/;
          const above = location.ancestorOrigins;
          if (window.__xenithPad || !navigator.getGamepads || !service.test(above && above.length ? above[above.length - 1] : location.origin)) return;
          const post = (what) => { try { window.webkit.messageHandlers.xenithPad.postMessage({ ...what, host: location.host }); } catch (e) {} };
          const count = 17, own = navigator.getGamepads.bind(navigator);
          let on = false, lying = false, held = new Set(), axes = [0, 0, 0, 0], stamp = 0, reads = false, place = 0;
          const until = new Array(count).fill(0);  // a short tap is still there when the page looks next
          const made = (type, values) => {
            const thing = Object.create(type ? type.prototype : Object.prototype);
            for (const name in values) Object.defineProperty(thing, name, { value: values[name], enumerable: true });
            return thing;
          };
          const rumble = made(window.GamepadHapticActuator, { type: 'dual-rumble', effects: ['dual-rumble'],
            playEffect: () => Promise.resolve('complete'), reset: () => Promise.resolve('complete') });
          const pad = () => {
            const now = performance.now(), buttons = [];
            for (let i = 0; i < count; ++i) {
              const pressed = held.has(i) || now < until[i];
              buttons.push(made(window.GamepadButton, { pressed, touched: pressed, value: pressed ? 1 : 0 }));
            }
            return made(window.Gamepad, { id: 'Xbox Wireless Controller Extended Gamepad', index: place, connected: on, mapping: 'standard',
              timestamp: stamp, axes: [...axes], buttons, vibrationActuator: rumble });
          };
          const get = function getGamepads() {
            if (!reads) { reads = true; post({ reads }); }
            const all = [...own()];
            while (all.length < 4) all.push(null);
            if (on) {
              const free = all[place] ? all.findIndex((each) => !each) : place;
              place = free < 0 ? all.length : free;
              all[place] = pad();
            }
            return all;
          };
          Object.defineProperty(Navigator.prototype, 'getGamepads', { value: get, configurable: true, writable: true });
          const event = (type) => {
            const what = new Event(type);
            Object.defineProperty(what, 'gamepad', { value: pad() });
            return what;
          };
          // Who listens after it was connected hears of it too, as with a real one at its first press.
          const listen = EventTarget.prototype.addEventListener;
          EventTarget.prototype.addEventListener = function (type, listener) {
            const done = listen.apply(this, arguments);
            if (type === 'gamepadconnected' && on && listener && (!this || this === window)) {
              setTimeout(() => { if (on) (listener.handleEvent ? listener.handleEvent.bind(listener) : listener.bind(window))(event(type)); });
            }
            return done;
          };
          // An upright phone's page above the controls is wider than high: no request to turn the phone.
          const turned = (type, name, value) => {
            const was = type && Object.getOwnPropertyDescriptor(type, name);
            if (was && was.get && was.configurable) Object.defineProperty(type, name, { ...was, get() { return lying ? value : was.get.call(this); } });
          };
          turned(window.ScreenOrientation && ScreenOrientation.prototype, 'type', 'landscape-primary');
          turned(window.ScreenOrientation && ScreenOrientation.prototype, 'angle', 90);
          turned(window, 'orientation', 90);
          window.__xenithPad = { set(nowOn, buttons, nowAxes, nowLying) {
            const now = performance.now(), next = new Set(buttons);
            next.forEach((i) => { if (!held.has(i)) until[i] = now + 50; });
            held = next; axes = nowAxes; stamp = now;
            if (lying !== nowLying) {
              lying = nowLying;
              if (window.screen.orientation) window.screen.orientation.dispatchEvent(new Event('change'));
              window.dispatchEvent(new Event('orientationchange'));
            }
            if (on !== nowOn) {
              on = nowOn;
              window.dispatchEvent(event(on ? 'gamepadconnected' : 'gamepaddisconnected'));
            }
          } };
          post({ here: true });
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false)

    // MARK: Where the page and the controls are

    @ObservationIgnored private weak var view: CloudPadView?

    /// Called whenever the page's place is laid out. `alone`: no sign-in window is open over it.
    func arrange(_ container: UIView, _ webViews: [UIView], alone: Bool) {
        let bounds = container.bounds
        let visible = shown && alone && container.window != nil && bounds.width > 0
        var web = bounds, middle: CGFloat = -1, upright = false
        if visible, let window = container.window {
            let pad = view ?? CloudPadView()
            view = pad
            if pad.superview !== container { container.addSubview(pad) }
            container.bringSubviewToFront(pad)
            let above = container.convert(CGPoint.zero, to: window).y, size = window.bounds.size
            upright = size.height > size.width
            // As the native games (game-host/upright_layout.h): half and half, or on a tall phone right below the picture.
            let half = size.height < size.width * 1.7 ? (size.height / 2).rounded() : (window.safeAreaInsets.top + size.width * 9 / 16 + 24).rounded()
            pad.frame = bounds
            if upright {
                web.size.height = max(half - above, 1)
                middle = above + web.midY
            }
            let top = upright ? web.maxY : -1
            var safe = window.safeAreaInsets
            safe.top = max(safe.top - above, 0)
            if pad.top != top || pad.safe != safe || pad.tall != (size.height >= size.width * 1.7) {
                (pad.top, pad.safe, pad.tall) = (top, safe, size.height >= size.width * 1.7)
                pad.setNeedsLayout()
            }
        } else if let view {
            view.removeFromSuperview()
            self.view = nil
        }
        for each in webViews where each.frame != web { each.frame = web }
        if lying != upright {
            lying = upright
            hold(state, again: true)
        }
        self.middle = middle
        tellTab()
    }
}

/// XenithPads, the app's class: the page does not link against the app.
@objc private protocol CloudPadSkins {
    @objc(dress:console:controls:) func dress(_ deck: UIView, console: String, controls: [[String: Any]]) -> Bool
    @objc(undress:) func undress(_ deck: UIView)
}

/// The controls. All touches come to this view, so that a finger can slide from key to key and the cross has its diagonals; the
/// keys only show what is held (their `highlighted` is what the skin follows).
final class CloudPadView: UIView {
    /// Where the case begins; below 0 the phone lies and the controls are over the picture.
    var top: CGFloat = -1
    var safe = UIEdgeInsets.zero
    var tall = false  // an upright phone much taller than wide: the groups are below each other instead of side by side

    private static let skinChanged = Notification.Name("XenithPadSkinChanged")
    private static let skins: CloudPadSkins? = NSClassFromString("XenithPads").map { unsafeBitCast($0 as AnyObject, to: CloudPadSkins.self) }

    private final class Key: UIControl {
        let button: Int, kind: String, label: String, color: Int
        private let text = UILabel()

        init(_ button: Int, _ kind: String, _ label: String, _ color: Int = 0, says: String? = nil) {
            (self.button, self.kind, self.label, self.color) = (button, kind, label, color)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = true
            accessibilityLabel = says ?? label
            accessibilityTraits = .button
            text.text = label
            text.textAlignment = .center
            text.textColor = color == 0 && kind != "round" ? UIColor(white: 1, alpha: 0.85)
                : [UIColor(red: 0.55, green: 0.9, blue: 0.45, alpha: 0.95), UIColor(red: 1, green: 0.5, blue: 0.45, alpha: 0.95),
                   UIColor(red: 0.5, green: 0.75, blue: 1, alpha: 0.95), UIColor(red: 1, green: 0.85, blue: 0.35, alpha: 0.95)][color % 4]
            addSubview(text)
            layer.borderWidth = 1
            layer.borderColor = UIColor(white: 1, alpha: 0.3).cgColor
            show()
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        private func show() { backgroundColor = isHighlighted ? UIColor(white: 1, alpha: 0.4) : UIColor(white: 0.08, alpha: 0.46) }
        override var isHighlighted: Bool { didSet { show() } }

        override func layoutSubviews() {
            super.layoutSubviews()
            let side = min(bounds.width, bounds.height)
            layer.cornerRadius = side / 2
            text.frame = bounds
            text.font = .systemFont(ofSize: side * (label.count > 1 ? 0.36 : 0.42), weight: .semibold)
        }
    }

    private final class Stick: UIView {
        let axis: Int
        let knob = UIView()
        var held = false

        init(_ axis: Int, _ says: String) {
            self.axis = axis
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = true
            accessibilityLabel = says
            backgroundColor = UIColor(white: 0.08, alpha: 0.34)
            layer.borderWidth = 1
            layer.borderColor = UIColor(white: 1, alpha: 0.3).cgColor
            knob.backgroundColor = UIColor(white: 1, alpha: 0.38)
            addSubview(knob)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = bounds.width / 2
            guard !held else { return }
            knob.bounds.size = CGSize(width: bounds.width * 0.5, height: bounds.width * 0.5)
            knob.layer.cornerRadius = bounds.width / 4
            knob.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    private enum Finger { case keys(Set<Key>), stick(Stick) }

    private let deck = UIView()
    private let cross = [Key(12, "pad", "▲", says: "Up"), Key(13, "pad", "▼", says: "Down"), Key(14, "pad", "◀", says: "Left"), Key(15, "pad", "▶", says: "Right")]
    private let a = Key(0, "round", "A", 0), b = Key(1, "round", "B", 1), x = Key(2, "round", "X", 2), y = Key(3, "round", "Y", 3)
    private let lb = Key(4, "shoulder", "LB"), rb = Key(5, "shoulder", "RB"), lt = Key(6, "shoulder", "LT"), rt = Key(7, "shoulder", "RT")
    private let back = Key(8, "small", "◀", says: "View"), start = Key(9, "small", "▶", says: "Menu")
    private let l3 = Key(10, "small", "L3"), r3 = Key(11, "small", "R3")
    private let left = Stick(0, "Left stick"), right = Stick(2, "Right stick")
    private var single: [Key] { [a, b, x, y, lb, rb, lt, rt, back, start, l3, r3] }
    private var fingers: [UITouch: Finger] = [:]
    private var state = CloudPad.State()
    private let tap = UIImpactFeedbackGenerator(style: .soft)

    init() {
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        deck.isUserInteractionEnabled = false
        addSubview(deck)
        for view in cross + single + [left, right] as [UIView] { deck.addSubview(view) }
        NotificationCenter.default.addObserver(self, selector: #selector(dressAgain), name: Self.skinChanged, object: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func dressAgain() { setNeedsLayout() }

    /// The page keeps its touches: the picture above the case, or everything beside the see-through controls.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if top >= 0 { return deck.frame.contains(point) }
        return !keys(at: point, within: 1.2).isEmpty || [left, right].contains { reach(point, $0, round: true) <= 1.15 }
    }

    override func willMove(toWindow window: UIWindow?) {
        super.willMove(toWindow: window)
        if window == nil { letGo() }
    }

    // MARK: The arrangement

    private func place(_ view: UIView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        view.frame = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
    }

    private func four(_ keys: [Key], _ x: CGFloat, _ y: CGFloat, _ step: CGFloat, _ key: CGFloat) {  // up, down, left, right
        place(keys[0], x, y - step, key, key)
        place(keys[1], x, y + step, key, key)
        place(keys[2], x - step, y, key, key)
        place(keys[3], x + step, y, key, key)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if top >= 0 { upright() } else { overPicture() }
        for view in single + cross + [left, right] as [UIView] { view.layoutIfNeeded() }
        guard top >= 0 else { return }
        var controls: [[String: Any]] = single.map { ["kind": $0.kind, "label": $0.label, "color": $0.color, "view": $0] }
        controls += [left, right].map { ["kind": "stick", "label": "", "color": 0, "view": $0, "knob": $0.knob] }
        controls.append(["kind": "pad", "label": "", "color": 0, "views": cross])
        _ = Self.skins?.dress(deck, console: "cloud", controls: controls)
    }

    /// On the case: the arrangement of the native games (game-host/upright_layout.h).
    private func upright() {
        let width = bounds.width, height = bounds.height - top
        deck.backgroundColor = UIColor(white: 0.075, alpha: 1)
        deck.clipsToBounds = true
        deck.frame = CGRect(x: 0, y: top, width: width, height: height)
        let floor = height - max(safe.bottom, 10)
        let edge = min(max(width * 0.035, 12), 24)
        let fits = min((width - 2 * edge) / (tall ? 328 : 434), (floor - 64) / (tall ? 340 : 236))
        let scale = min(max(fits, 0.8), 1.35)
        let above = tall ? min(scale, (width - 2 * edge) / 372) : scale  // of the uppermost row
        let key = 41 * scale, step = 45 * scale, stick = 106 * scale, shoulder = 56 * above, row = 42 * above
        let rowY = 12 + row / 2, first = edge + shoulder / 2, second = first + shoulder + 8 * above
        place(lt, first, rowY, shoulder, row)
        place(lb, second, rowY, shoulder, row)
        place(rb, width - second, rowY, shoulder, row)
        place(rt, width - first, rowY, shoulder, row)
        let small = (tall ? 46 : 58) * min(above, 1.15)
        place(back, width / 2 - small / 2 - 4, rowY, row, row)
        place(start, width / 2 + small / 2 + 4, rowY, row, row)
        let cluster = step + key / 2  // from the middle of a group of four to its outer edge
        let highest = rowY + row / 2 + (tall ? 56 : 10) + cluster, lowest = floor - 6 - cluster - (tall ? key * 0.7 : 0)
        let apart = min(lowest - highest, (tall ? 150 : 122) * scale)
        let upper = (highest + lowest - apart) / 2, lower = upper + apart
        let outer = edge + max(stick / 2, cluster), inner = outer + (tall ? 24 : 78) * scale
        place(left, outer, upper, stick, stick)
        place(right, width - inner, lower, stick, stick)
        four(cross, inner, lower, step, key)
        four([y, a, x, b], width - outer, upper, step, key)
        let click = lower + (tall ? cluster + key * 0.2 : step)
        place(l3, edge + key / 2, click, key, key)
        place(r3, width - edge - key / 2, click, key, key)
    }

    /// Lying: at the sides, with the middle of the picture free, and the left edge for the Library tab.
    private func overPicture() {
        Self.skins?.undress(deck)
        deck.backgroundColor = .clear
        deck.clipsToBounds = false
        deck.frame = bounds
        let width = bounds.width, floor = bounds.height - max(safe.bottom, 6) - 6
        let near = max(safe.left, 12), far = width - max(safe.right, 12)  // a closed Duo has its camera on one side only
        let scale = min(max(min((far - near) / 690, floor / 380), 0.7), 1.25)
        let key = 44 * scale, step = 46 * scale, stick = 108 * scale, shoulder = 62 * scale, row = 40 * scale
        let rowY = max(safe.top, 12) + row / 2, second = shoulder * 1.5 + 8 * scale
        place(lt, near + shoulder / 2, rowY, shoulder, row)
        place(lb, near + second, rowY, shoulder, row)
        place(rb, far - second, rowY, shoulder, row)
        place(rt, far - shoulder / 2, rowY, shoulder, row)
        place(back, (near + far) / 2 - 30 * scale, rowY, row, row)
        place(start, (near + far) / 2 + 30 * scale, rowY, row, row)
        let cluster = step + key / 2
        let lower = floor - cluster, upper = max(lower - 122 * scale, rowY + row / 2 + 8 + cluster)
        let outer = 54 + stick / 2, inner = outer + 120 * scale  // 54: the tab
        place(left, near + outer, upper, stick, stick)
        place(right, far - inner, lower, stick, stick)
        four(cross, near + inner, lower, step, key)
        four([y, a, x, b], far - outer, upper, step, key)
        place(l3, near + row / 2, floor - row / 2, row, row)
        place(r3, far - row / 2, floor - row / 2, row, row)
    }

    // MARK: Touches

    /// How far a point (in the deck) is from a control's middle, 1 at its edge.
    private func reach(_ point: CGPoint, _ view: UIView, round: Bool) -> CGFloat {
        let dx = abs(point.x - view.center.x) / max(view.bounds.width / 2, 1), dy = abs(point.y - view.center.y) / max(view.bounds.height / 2, 1)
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
        let near = single.map { ($0, reach(point, $0, round: $0.kind != "shoulder")) }.min { $0.1 < $1.1 }
        guard let near, near.1 <= limit else { return [] }
        return [near.0]
    }

    private var slack: CGFloat { top >= 0 ? 1.35 : 1.2 }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: deck), direct = keys(at: point, within: 1)
            if direct.isEmpty, let stick = [left, right].first(where: { !$0.held && reach(point, $0, round: true) <= 1.15 }) {
                stick.held = true
                fingers[touch] = .stick(stick)
                move(stick, to: point)
            } else {
                fingers[touch] = .keys(direct.isEmpty ? keys(at: point, within: slack) : direct)
            }
        }
        tell()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: deck)
            switch fingers[touch] {
            case .stick(let stick): move(stick, to: point)
            case .keys: fingers[touch] = .keys(keys(at: point, within: slack))
            case nil: break
            }
        }
        tell()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if case .stick(let stick) = fingers.removeValue(forKey: touch) { rest(stick) }
        }
        tell()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }

    private func letGo() {
        for case .stick(let stick) in fingers.values { rest(stick) }
        fingers = [:]
        tell()
    }

    private func move(_ stick: Stick, to point: CGPoint) {
        let reach = stick.bounds.width * 0.36
        var dx = (point.x - stick.center.x) / reach, dy = (point.y - stick.center.y) / reach
        let far = hypot(dx, dy)
        if far > 1 { (dx, dy) = (dx / far, dy / far) }
        stick.knob.center = CGPoint(x: stick.bounds.midX + dx * reach, y: stick.bounds.midY + dy * reach)
        state.axes[stick.axis] = dx
        state.axes[stick.axis + 1] = dy
    }

    private func rest(_ stick: Stick) {
        stick.held = false
        state.axes[stick.axis] = 0
        state.axes[stick.axis + 1] = 0
        UIView.animate(withDuration: 0.12) {
            stick.knob.center = CGPoint(x: stick.bounds.midX, y: stick.bounds.midY)
        }
    }

    private func tell() {
        var now: Set<Key> = []
        for case .keys(let keys) in fingers.values { now.formUnion(keys) }
        for key in single + cross where key.isHighlighted != now.contains(key) { key.isHighlighted = now.contains(key) }
        let buttons = Set(now.map(\.button))
        if !buttons.isSubset(of: state.buttons) { tap.impactOccurred() }
        state.buttons = buttons
        CloudPad.shared.hold(state)
    }
}
