// Xenith: the player's skin (Xenith's ios-app/pad_skins.mm) for ARMSX2's controls in a game held upright: the case and
// wells behind them, and every button's picture. ARMSX2's own layout gives way to Xenith's, which has room between the
// controls; one the player made stays as it is, and a skin the player imported into ARMSX2 comes first. stage.py adds this file and the few places that use it.

import SwiftUI
import UIKit

/// How the controls of one deck are drawn; nil in the environment without a skin.
struct XenithPadSkin: Equatable {
    /// The four arrows are a cross, which is one picture.
    var cross = false
    /// Another number after every change of the skin, so that the buttons are drawn again.
    var style = 0
}

private struct XenithPadSkinKey: EnvironmentKey {
    static let defaultValue: XenithPadSkin? = nil
}

extension EnvironmentValues {
    var xenithPadSkin: XenithPadSkin? {
        get { self[XenithPadSkinKey.self] }
        set { self[XenithPadSkinKey.self] = newValue }
    }
}

/// Which skin is drawn, for SwiftUI to follow, and the last case that was drawn.
@MainActor
@Observable
final class XenithPadSkins {
    static let shared = XenithPadSkins()
    private(set) var drawn = XenithPS2SkinDrawn()
    private(set) var style = 0
    @ObservationIgnored private var deckKey = ""
    @ObservationIgnored private var deck: UIImage?

    private init() {
        NotificationCenter.default.addObserver(forName: Notification.Name("XenithPadSkinChanged"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let skins = XenithPadSkins.shared
                skins.deckKey = ""
                skins.style += 1
                skins.drawn = XenithPS2SkinDrawn()
            }
        }
    }

    func deck(_ size: CGSize, _ controls: [[String: Any]]) -> UIImage? {
        let key = "\(size) \(controls.map { "\($0["kind"] ?? "") \($0["label"] ?? "") \($0["frame"] ?? "")" })"
        if key != deckKey {
            deckKey = key
            deck = XenithPS2SkinDeck(size, controls)
        }
        return deck
    }
}

enum XenithPadPiece {
    static func of(_ button: ARMSX2PadButton) -> (kind: String, label: String, color: Int) {
        switch button {
        case .up: return ("small", "▲", 0)
        case .down: return ("small", "▼", 0)
        case .left: return ("small", "◀", 0)
        case .right: return ("small", "▶", 0)
        case .cross: return ("round", "✕", 0)
        case .circle: return ("round", "○", 1)
        case .square: return ("round", "□", 2)
        case .triangle: return ("round", "△", 3)
        case .L1: return ("shoulder", "L1", 0)
        case .R1: return ("shoulder", "R1", 0)
        case .L2: return ("shoulder", "L2", 0)
        case .R2: return ("shoulder", "R2", 0)
        case .start: return ("pill", "START", 0)
        case .select: return ("pill", "SELECT", 0)
        case .L3: return ("small", "L3", 0)
        case .R3: return ("small", "R3", 0)
        case .pressure: return ("small", "½", 0)
        @unknown default: return ("small", "", 0)
        }
    }

    static let buttons: [String: ARMSX2PadButton] = [
        "up": .up, "down": .down, "left": .left, "right": .right, "cross": .cross, "circle": .circle, "square": .square,
        "triangle": .triangle, "l1": .L1, "r1": .R1, "l2": .L2, "r2": .R2, "start": .start, "select": .select,
        "l3": .L3, "r3": .R3, "pressure": .pressure
    ]
    static let arrows = ["up", "down", "left", "right"]
}

/// One button with the skin, over what ARMSX2 draws for it (nothing, as the deck counts as a full skin).
struct XenithPadFace: View {
    let button: ARMSX2PadButton
    let pressed: Bool
    @Environment(\.xenithPadSkin) private var skin

    var body: some View {
        if let skin {
            GeometryReader { geo in
                if skin.cross, button == .up || button == .down || button == .left || button == .right {
                    Circle()  // the cross itself is one picture below
                        .fill(.white.opacity(pressed ? 0.3 : 0))
                        .blur(radius: 5)
                } else {
                    let piece = XenithPadPiece.of(button)
                    if let image = XenithPS2SkinButton(piece.kind, piece.label, piece.color, geo.size) {
                        Image(uiImage: image)
                            .resizable()
                            .scaleEffect(pressed ? 0.93 : 1)
                            .opacity(pressed ? 0.78 : 1)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// The key that changes the skin, which is a control of Xenith's.
struct XenithPadSkinKeyView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { XenithPS2SkinKey() ?? UIView() }
    func updateUIView(_ view: UIView, context: Context) {}
}

extension PadLayoutSnapshot {
    /// ARMSX2's names for the controls, and Xenith's.
    private static let xenithNames = [
        "l1": "l1", "l2": "l2", "r1": "r1", "r2": "r2", "l3": "l3", "r3": "r3", "select": "select", "start": "start",
        "pressure": "pressure", "lstick": "lstick", "rstick": "rstick", "triangle": "north", "cross": "south",
        "square": "west", "circle": "east"
    ]
    static let xenithKey = "xenithSkin"

    /// The layout with every control where Xenith's case has it.
    func xenithPlaced(size: CGSize, bottom: CGFloat, analogStickScale: CGFloat) -> PadLayoutSnapshot? {
        var keys = Self.xenithNames.filter { isControlVisible($0.key) }.map(\.value)
        let arrows = XenithPadPiece.arrows.contains(where: isControlVisible)
        if arrows { keys.append("dpad") }
        keys.append("skin")
        guard size.width > 1, size.height > 1, let places = XenithPS2SkinPlaces(size, bottom, keys) else { return nil }
        var s = self
        func put(_ id: String, _ frame: CGRect, single: Bool) {
            let base = id == Self.xenithKey ? CGSize(width: 1, height: 1)
                : padEditorBaseSize(for: id, isLandscape: false, analogStickScale: analogStickScale)
            var p = position(for: id, landscape: false)
            p.x = frame.midX / size.width
            p.y = frame.midY / size.height
            p.scaleX = frame.width / base.width
            p.scaleY = frame.height / base.height
            // A finger may miss by a few points, but not reach the next control.
            func hit(_ length: CGFloat, _ base: CGFloat) -> CGFloat { (length + 5) / max(base, PadLayoutMetrics.minimumTouchLength) }
            p.hitScaleX = hit(frame.width, base.width)
            p.hitScaleY = hit(frame.height, base.height)
            p.opacity = 1
            if single { s.perButtonPortrait[id] = p } else { s.portrait[id] = p }
        }
        for (id, name) in Self.xenithNames {
            guard let frame = places[name]?.cgRectValue else { continue }
            put(id, frame, single: PadLayoutStore.perButtonIDs.contains(id))
        }
        if let cross = places["dpad"]?.cgRectValue {
            put("dpad", cross, single: false)
            let side = cross.width * 0.42, reach = cross.width * 0.29
            for (id, x, y) in [("up", 0, -1), ("down", 0, 1), ("left", -1, 0), ("right", 1, 0)] as [(String, CGFloat, CGFloat)] {
                put(id, CGRect(x: cross.midX + x * reach - side / 2, y: cross.midY + y * reach - side / 2, width: side, height: side), single: true)
            }
        }
        let face = ["north", "south", "west", "east"].compactMap { places[$0]?.cgRectValue }
        if !face.isEmpty { put("action", face.reduce(CGRect.null) { $0.union($1) }, single: false) }
        if let key = places["skin"]?.cgRectValue { put(Self.xenithKey, key, single: false) }
        return s
    }

    /// Where the key that changes the skin is: in Xenith's layout, or where the player's leaves room.
    func xenithKeyFrame(size: CGSize, controls: [[String: Any]]) -> CGRect? {
        if let p = portrait[Self.xenithKey] {
            return CGRect(x: p.x * size.width - p.scaleX / 2, y: p.y * size.height - p.scaleY / 2, width: p.scaleX, height: p.scaleY)
        }
        let free = XenithPS2SkinPlace(size, controls)
        return free.isNull ? nil : free
    }
}

/// The case with its wells, and the cross.
struct XenithPadDeck: View {
    let size: CGSize
    let controls: [PadEditorControlGeometry]
    let cross: CGRect?
    let layout: PadLayoutSnapshot

    /// The key that changes the skin, over the controls.
    var key: some View {
        ZStack(alignment: .topLeading) {
            if let frame = layout.xenithKeyFrame(size: size, controls: pieces) {
                XenithPadSkinKeyView().frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image = XenithPadSkins.shared.deck(size, all) {
                Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
            }
            if let cross, let image = XenithPS2SkinButton("pad", "", 0, cross.size) {
                Image(uiImage: image).resizable().frame(width: cross.width, height: cross.height)
                    .position(x: cross.midX, y: cross.midY)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var all: [[String: Any]] {
        let pieces = pieces
        guard let frame = layout.xenithKeyFrame(size: size, controls: pieces) else { return pieces }
        return pieces + [["kind": "small", "label": "skin", "color": 0, "frame": NSValue(cgRect: frame)]]
    }

    private var pieces: [[String: Any]] {
        var all: [[String: Any]] = []
        for control in controls where cross == nil || !XenithPadPiece.arrows.contains(control.id) {
            let piece = XenithPadPiece.buttons[control.id].map(XenithPadPiece.of) ?? ("stick", "", 0)
            all.append(["kind": piece.0, "label": piece.1, "color": piece.2, "frame": NSValue(cgRect: control.visibleFrame)])
        }
        if let cross {
            all.append(["kind": "pad", "label": "", "color": 0, "frame": NSValue(cgRect: cross)])
        }
        return all
    }

    /// The four arrows' area when they are where a cross has them.
    static func cross(_ controls: [PadEditorControlGeometry]) -> CGRect? {
        let frames = XenithPadPiece.arrows.compactMap { id in controls.first { $0.id == id }?.visibleFrame }
        guard frames.count == 4 else { return nil }
        let all = frames.reduce(CGRect.null) { $0.union($1) }
        let half = frames[0].width / 2
        let places = [CGPoint(x: all.midX, y: all.minY + half), CGPoint(x: all.midX, y: all.maxY - half),
                      CGPoint(x: all.minX + half, y: all.midY), CGPoint(x: all.maxX - half, y: all.midY)]
        let off = zip(frames, places).contains { hypot($0.midX - $1.x, $0.midY - $1.y) > half * 0.7 }
        return off || abs(all.width - all.height) > half ? nil : all
    }
}
