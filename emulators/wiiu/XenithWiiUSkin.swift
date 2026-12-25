// Xenith: its drawn skin below the pictures of a game held upright (ios-app/pad_skins.mm): a case behind Crema's
// controls and a look for each of them. stage.py copies this file into EspressU's app sources (App/Xenith) and has
// CremaSurfaceView, CremaLayout and the in-game screen (ContentView.swift) ask here. On its side, without a skin and
// while the player moves the controls, Crema draws them as it does in EspressU.
// The controls are Crema's: "Crema touch controls by EspressU (https://espressu.dev)", Crema Licence.

import SwiftUI
import UIKit

@MainActor
final class XenithWiiUSkin: ObservableObject {
    static let shared = XenithWiiUSkin()

    /// 0 without a skin; another number for each one chosen, so that what is on screen is drawn again.
    @Published private(set) var revision = 0
    var on: Bool { revision > 0 }
    private var last = 0

    private init() {
        update()
        NotificationCenter.default.addObserver(forName: Notification.Name("XenithPadSkinChanged"), object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    private func update() {
        last += 1
        revision = XenithWiiUPadDresses() ? last : 0
    }

    /// How high a picture is on an upright screen: as large as the controls below leave room for, with the GamePad's
    /// picture smaller than the TV's.
    static func pictureHeight(main: Bool, both: Bool, in size: CGSize) -> CGFloat {
        let full = size.width * 9 / 16
        let unit = min(max(size.width * 0.092, 34), (size.width - 20) / 11.4, 48)
        let controls = min(CremaLayout.xenithDeckUnits * unit + 20, max(size.height * 0.5, 290))
        let room = max(size.height - controls, 120)
        guard both else { return min(full, room).rounded(.down) }
        let tv = min(full, room / 1.55).rounded(.down)
        return main ? tv : min(full, room - tv).rounded(.down)
    }
}

/// Xenith's arrangement of the controls on its case, with room between them. What the player moved or resized counts from
/// there; with other sizes and distances from the layout panel Crema's own arrangement is used.
extension CremaLayout {
    static func xenithMake(size: CGSize, safe: UIEdgeInsets, topInset: CGFloat, settings: CremaSettings) -> CremaLayout? {
        let usual = CremaSettings()
        guard settings.xenithDeck, settings.scale == usual.scale, settings.stickSpacing == usual.stickSpacing,
              settings.shoulderOffset == usual.shoulderOffset, size.height - topInset > 100, size.width > 100 else { return nil }
        let keys = ["l2", "l1", "r1", "r2", "minus", "home", "plus", "skin", "dpad", "lstick", "rstick", "north", "south", "west", "east"]
        guard let found = XenithWiiUPadPlaces(CGSize(width: size.width, height: size.height - topInset), safe.bottom, keys),
              found.count == keys.count else { return nil }
        let at = found.mapValues { $0.cgRectValue.offsetBy(dx: 0, dy: topInset) }

        var layout = CremaLayout()
        let key = at["south"]!.width
        layout.unit = key / 1.44  // 1.24 and 1.16: a drawn button is wider than Crema's own
        let u = layout.unit
        func place(_ element: CremaElement, _ frame: CGRect) -> (frame: CGRect, scale: CGFloat) {
            let tweak = settings.elements[element]
            var moved = frame
            let factor = tweak.isDefault ? 1 : CGFloat(tweak.scale)
            if !tweak.isDefault {
                let w = frame.width * factor, h = frame.height * factor
                let x = min(max(frame.midX + CGFloat(tweak.x) * u, w / 2), max(size.width - w / 2, w / 2))
                let y = min(max(frame.midY + CGFloat(tweak.y) * u, topInset + h / 2), max(size.height - max(safe.bottom, 0) - h / 2, topInset + h / 2))
                moved = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
            }
            layout.frames[element] = moved
            return (moved, factor)
        }
        func centre(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

        for (side, element, name) in [(CremaSide.left, CremaElement.leftStick, "lstick"), (.right, .rightStick, "rstick")] {
            let frame = place(element, at[name]!).frame
            layout.rings.append(Ring(side: side, centre: centre(frame), radius: frame.width / 2,
                                     claimRadius: frame.width / 2 + 7, knobRadius: frame.width * 0.226))
        }
        let cross = place(.dpad, at["dpad"]!)
        layout.dpad = Cluster(
            centre: centre(cross.frame), reach: cross.frame.width / 2 + 5, dead: cross.frame.width * 0.11,
            arms: [Arm(key: .up, angle: -.pi / 2), Arm(key: .right, angle: 0),
                   Arm(key: .down, angle: .pi / 2), Arm(key: .left, angle: .pi)],
            scale: cross.frame.width / (3.5 * u))
        let all = ["north", "south", "west", "east"].reduce(CGRect.null) { $0.union(at[$1]!) }
        let face = place(.faceButtons, all)
        layout.face = Cluster(
            centre: centre(face.frame), reach: face.frame.width / 2 + 5, dead: face.frame.width * 0.1,
            arms: [Arm(key: .x, angle: -.pi / 2), Arm(key: .a, angle: 0),
                   Arm(key: .b, angle: .pi / 2), Arm(key: .y, angle: .pi)],
            scale: face.scale)
        for arm in layout.face.arms {
            let distance = (all.width - key) / 2 * face.scale
            layout.faceButtons.append(FaceButton(
                key: arm.key, centre: CGPoint(x: face.frame.midX + cos(arm.angle) * distance, y: face.frame.midY + sin(arm.angle) * distance),
                radius: key / 2 / 1.24 * face.scale))
        }
        for (name, key, element) in [("l2", CremaKey.zl, CremaElement.zl), ("l1", .l, .l), ("r1", .r, .r), ("r2", .zr, .zr)] {
            layout.pills.append(Pill(key: key, frame: place(element, at[name]!).frame, isRound: false))
        }
        for (name, key, element) in [("minus", CremaKey.minus, CremaElement.minus), ("home", .home, .home), ("plus", .plus, .plus)] {
            let frame = at[name]!  // drawn a fifth larger than it is
            layout.pills.append(Pill(key: key, frame: place(element, frame.insetBy(dx: frame.width / 12, dy: frame.width / 12)).frame, isRound: true))
        }
        if settings.elements.isEmpty { layout.xenithKey = at["skin"] }
        return layout
    }
}

/// Where the lowest picture of an upright game ends, in the window.
struct XenithPicturesBottom: PreferenceKey {
    static var defaultValue: CGFloat?
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() { value = max(value ?? next, next) }
    }
}

extension View {
    func xenithPicture(_ skinned: Bool) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: XenithPicturesBottom.self,
                                       value: skinned ? proxy.frame(in: .global).maxY.rounded(.up) : nil)
            }
        )
    }
}

/// The case alone, while the touch controls are hidden.
struct XenithBareDeck: View {
    let top: CGFloat
    let revision: Int

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: proxy.size.width, height: proxy.size.height - top)
            if size.height > 1, let deck = XenithWiiUPadDeck(size, []) {
                Image(uiImage: deck)
                    .frame(width: size.width, height: size.height)
                    .offset(y: top)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The skin of one arrangement of Crema's controls, as layers.
@MainActor
struct XenithPadLook {
    private(set) var layers: [CALayer] = []
    private(set) var knobs: [CremaSide: CALayer] = [:]
    /// Where the key that changes the skin goes.
    private(set) var change: CGRect?
    private var keys: [CremaKey: CALayer] = [:]
    private var cross: CALayer?

    init?(_ layout: CremaLayout, top: CGFloat, size: CGSize) {
        struct Control {
            var kind: String
            var label = ""
            var color = 0
            var frame: CGRect
            var key: CremaKey?
            var side: CremaSide?
        }
        func circle(_ centre: CGPoint, _ radius: CGFloat) -> CGRect {
            CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
        }
        var controls: [Control] = layout.rings.map {
            Control(kind: "stick", frame: circle($0.centre, $0.radius), side: $0.side)
        }
        if let frame = layout.frames[.dpad] { controls.append(Control(kind: "pad", frame: frame)) }
        // Larger than Crema draws them; a finger reaches each from the whole quarter around it anyway.
        let colors: [CremaKey: Int] = [.a: 0, .b: 1, .x: 2, .y: 3]
        controls += layout.faceButtons.map {
            Control(kind: "round", label: $0.key.label, color: colors[$0.key] ?? 0, frame: circle($0.centre, $0.radius * 1.24), key: $0.key)
        }
        let marks: [CremaKey: String] = [.minus: "\u{2212}", .plus: "+", .home: "\u{2302}"]
        controls += layout.pills.map {
            Control(kind: $0.isRound ? "small" : "shoulder", label: marks[$0.key] ?? $0.key.label,
                    frame: $0.isRound ? $0.frame.insetBy(dx: $0.frame.width * -0.1, dy: $0.frame.width * -0.1) : $0.frame, key: $0.key)
        }

        let deckSize = CGSize(width: size.width, height: size.height - top)
        guard deckSize.width > 1, deckSize.height > 1 else { return nil }
        var pieces: [[String: Any]] = controls.map {
            ["kind": $0.kind, "label": $0.label, "color": $0.color, "frame": NSValue(cgRect: $0.frame.offsetBy(dx: 0, dy: -top))]
        }
        let free = layout.xenithKey?.offsetBy(dx: 0, dy: -top) ?? XenithWiiUPadSkinPlace(deckSize, pieces)
        if !free.isNull {
            pieces.append(["kind": "small", "label": "skin", "color": 0, "frame": NSValue(cgRect: free)])
            change = free.offsetBy(dx: 0, dy: top)
        }
        guard let deck = XenithWiiUPadDeck(deckSize, pieces) else { return nil }
        add(deck, in: CGRect(origin: CGPoint(x: 0, y: top), size: deckSize))
        for control in controls {
            // A stick's hollow is part of the case; its cap is smaller.
            let inset = control.side == nil ? 0 : control.frame.width * 0.17
            let frame = control.frame.insetBy(dx: inset, dy: inset)
            guard let picture = XenithWiiUPadButton(control.kind, control.label, control.color, frame.size) else { continue }
            let layer = add(picture, in: frame)
            if let side = control.side { knobs[side] = layer }
            if let key = control.key { keys[key] = layer }
            if control.kind == "pad" {
                // Leaning, a layer is sorted by depth among its siblings and would sink into the case: only the
                // picture inside a flat layer leans.
                let picture = CALayer()
                picture.contents = layer.contents
                picture.contentsScale = layer.contentsScale
                picture.frame = layer.bounds
                layer.contents = nil
                layer.addSublayer(picture)
                cross = picture
            }
        }
    }

    @discardableResult
    private mutating func add(_ image: UIImage, in frame: CGRect) -> CALayer {
        let layer = CALayer()
        layer.contents = image.cgImage
        layer.contentsScale = image.scale
        layer.frame = frame
        layers.append(layer)
        return layer
    }

    /// A held button gives way, the cross leans to the side that is held.
    func show(_ held: Set<CremaKey>) {
        for (key, layer) in keys {
            let down = held.contains(key)
            layer.transform = down ? CATransform3DMakeScale(0.93, 0.93, 1) : CATransform3DIdentity
            layer.opacity = down ? 0.78 : 1
        }
        func on(_ key: CremaKey) -> CGFloat { held.contains(key) ? 1 : 0 }
        let x = on(.right) - on(.left), y = on(.down) - on(.up)
        var lean = CATransform3DIdentity
        if x != 0 || y != 0 {
            lean.m34 = -1 / 260
            lean = CATransform3DRotate(lean, 0.3, -y, x, 0)
        }
        cross?.transform = lean
    }
}
