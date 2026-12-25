// Xenith: one of its drawn skins (ios-app/pad_skins.mm) on Hinoki's touch controls while a game is held upright: a case
// below the picture and a look for each control, as layers beneath the controls. Hinoki's own views stay where they are
// and take the touches, too faint to see. Lying, Hinoki draws them as it does itself. See the text stage.py puts into
// TouchControls.swift.

import UIKit

@objc private protocol XenithPadCalls {
    @objc(deck:console:controls:) func deck(_ size: CGSize, console: String, controls: [[String: Any]]) -> UIImage?
    @objc(button:label:color:size:console:) func button(_ kind: String, label: String, color: Int, size: CGSize, console: String) -> UIImage?
    @objc(dresses:) func dresses(_ console: String) -> Bool
    @objc(places:bottom:console:keys:) func places(_ size: CGSize, bottom: CGFloat, console: String, keys: [String]) -> [String: NSValue]?
    @objc(skinKey:) func skinKey(_ console: String) -> UIControl?
}

@MainActor
final class XenithVitaSkin {
    struct Part {
        var kind: String
        var label = ""
        var color = 0
        var frame: CGRect
        var button: PadButtonView?
        var stick: StickView?
        var cross: [PadButtonView] = []  // up, down, left, right
    }

    private(set) var on = false
    private var key: UIControl?  // changes the skin
    private weak var view: UIView?
    private let root = CALayer()
    private var drawn = ""       // what the layers show, to draw again only when that changes
    private var parts: [Part] = []
    private var watching: NSObjectProtocol?
    private let console = "vita"

    private static let pads: XenithPadCalls? = NSClassFromString("XenithPads").map { unsafeBitCast($0 as AnyObject, to: XenithPadCalls.self) }

    init(in view: UIView) {
        self.view = view
        watching = NotificationCenter.default.addObserver(forName: Notification.Name("XenithPadSkinChanged"), object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.drawn = ""
                self?.view?.setNeedsLayout()
            }
        }
    }

    deinit {
        if let watching { NotificationCenter.default.removeObserver(watching) }
    }

    /// Where Xenith's case has the controls of these names, in the view; nil without a skin.
    func places(on area: CGRect, bottom: CGFloat, keys: [String]) -> [String: CGRect]? {
        guard let pads = Self.pads, pads.dresses(console), area.width > 1, area.height > 1 else { return nil }
        return pads.places(area.size, bottom: bottom, console: console, keys: keys)?
            .mapValues { $0.cgRectValue.offsetBy(dx: area.minX, dy: area.minY) }
    }

    /// The key that changes the skin, over the controls; `put` draws its hollow when it is among the parts.
    func putKey(_ frame: CGRect?) {
        guard on, let view, let frame else {
            key?.removeFromSuperview()
            return
        }
        if key == nil { key = Self.pads?.skinKey(console) }
        guard let key else { return }
        key.frame = frame
        if key.superview !== view || view.subviews.last !== key { view.addSubview(key) }
    }

    func takeOff() {
        unmask { _ in true }
        key?.removeFromSuperview()
        guard on else { return }
        on = false
        drawn = ""
        root.removeFromSuperlayer()
        root.sublayers = nil
        release()
    }

    private func release() {
        for part in parts {
            part.button?.xenithHeld = nil
            part.stick?.xenithMoved = nil
            part.cross.forEach { $0.xenithHeld = nil }
        }
        parts = []
    }

    private var masked: [UIView] = []
    private func unmask(_ which: (UIView) -> Bool) {
        masked.filter(which).forEach { $0.layer.mask = nil }
        masked.removeAll(where: which)
    }

    /// Draws `parts` (their frames in the view) on a case that covers `area`; false without a skin.
    func put(on area: CGRect, parts wanted: [Part]) -> Bool {
        guard let view, let pads = Self.pads, pads.dresses(console), area.width > 1, area.height > 1 else {
            takeOff()
            return false
        }
        let views = wanted.flatMap { [$0.button as UIView?, $0.stick as UIView?].compactMap { $0 } + $0.cross }
        // Touches still land: UIKit leaves out views at 0.01 and below.
        views.forEach { $0.alpha = 0.02 }
        // Hinoki sets their alpha again (opacity, a controller coming or going): an empty mask leaves nothing of them to see.
        unmask { masked in !views.contains { $0 === masked } }
        for hidden in views where hidden.layer.mask == nil {
            hidden.layer.mask = CALayer()
            masked.append(hidden)
        }
        let now = "\(area)|" + wanted.map { "\($0.kind) \($0.label) \($0.color) \($0.frame)" }.joined(separator: "|")
        if on, now == drawn { return true }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        release()
        root.sublayers = nil
        guard let deck = pads.deck(area.size, console: console, controls: wanted.map {
            ["kind": $0.kind, "label": $0.label, "color": $0.color,
             "frame": NSValue(cgRect: $0.frame.offsetBy(dx: -area.minX, dy: -area.minY))]
        }) else {
            on = true
            takeOff()
            return false
        }
        on = true
        drawn = now
        parts = wanted
        root.frame = view.bounds
        if root.superlayer == nil { view.layer.insertSublayer(root, at: 0) }
        add(deck, in: area, to: root)
        for part in wanted where part.label != "skin" {  // the key draws itself
            // A stick's hollow is part of the case; its cap is smaller.
            let frame = part.kind == "stick" ? part.frame.insetBy(dx: part.frame.width * 0.17, dy: part.frame.width * 0.17) : part.frame
            guard let picture = pads.button(part.kind, label: part.label, color: part.color, size: frame.size, console: console) else { continue }
            let layer = add(picture, in: frame, to: root)
            if let stick = part.stick {
                stick.xenithMoved = { [weak layer] by in
                    Self.now { layer?.transform = CATransform3DMakeTranslation(by.x, by.y, 0) }
                }
            } else if !part.cross.isEmpty {
                lean(layer, part.cross)
            } else {
                part.button?.xenithHeld = { [weak layer] held in
                    Self.now {
                        layer?.transform = held ? CATransform3DMakeScale(0.93, 0.93, 1) : CATransform3DIdentity
                        layer?.opacity = held ? 0.78 : 1
                    }
                }
            }
        }
        return true
    }

    /// The cross leans to the side that is held. Leaning, a layer is sorted by depth among its siblings and would sink
    /// into the case: only the picture inside a flat layer leans.
    private func lean(_ layer: CALayer, _ cross: [PadButtonView]) {
        let picture = CALayer()
        picture.contents = layer.contents
        picture.contentsScale = layer.contentsScale
        picture.frame = layer.bounds
        layer.contents = nil
        layer.addSublayer(picture)
        var held = [Bool](repeating: false, count: cross.count)
        let show = { [weak picture] in
            let x: CGFloat = (held[3] ? 1 : 0) - (held[2] ? 1 : 0), y: CGFloat = (held[1] ? 1 : 0) - (held[0] ? 1 : 0)
            var lean = CATransform3DIdentity
            if x != 0 || y != 0 {
                lean.m34 = -1 / 260
                lean = CATransform3DRotate(lean, 0.3, -y, x, 0)
            }
            Self.now { picture?.transform = lean }
        }
        for (index, button) in cross.enumerated() {
            button.xenithHeld = { down in
                held[index] = down
                show()
            }
        }
    }

    @discardableResult
    private func add(_ image: UIImage, in frame: CGRect, to parent: CALayer) -> CALayer {
        let layer = CALayer()
        layer.contents = image.cgImage
        layer.contentsScale = image.scale
        layer.frame = frame
        parent.addSublayer(layer)
        return layer
    }

    private static func now(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
