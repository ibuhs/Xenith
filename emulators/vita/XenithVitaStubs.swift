// Xenith: what Hinoki's in-game interface asks of the parts of its app that are not here (its library, themes, updater):
// the least that answers it. Names and keys are Hinoki's. See Xenith's emulators/vita/stage.py.

import SwiftUI
import UIKit

extension UserDefaults {
    /// The part's own settings, apart from Xenith's and the other emulators'.
    static let vita = UserDefaults(suiteName: "org.xenith.emulator.vita") ?? .standard
}

enum Theme {
    static let accentUIColor = UIColor(red: 0.16, green: 0.47, blue: 0.95, alpha: 1)
    static let accent = Color(uiColor: accentUIColor)
}

/// Hinoki's performance profiles override a game's settings; here every game runs with its own.
enum GamePerformanceProfile: String {
    case custom, smooth, sharp, battery
    static var travelMode: Bool { false }
}

enum TrophyGrade {
    static func color(_ grade: Int) -> Color {
        switch grade {
        case 1: Color(red: 0.72, green: 0.78, blue: 0.88)
        case 2: Color(red: 0.95, green: 0.75, blue: 0.25)
        case 3: Color(red: 0.78, green: 0.80, blue: 0.83)
        default: Color(red: 0.80, green: 0.52, blue: 0.30)
        }
    }
}

/// A text from Hinoki's bridge, freed.
func takeString(_ text: UnsafeMutablePointer<CChar>?) -> String? {
    guard let text else { return nil }
    defer { v3k_free_string(text) }
    return String(cString: text)
}

final class SessionRecap {
    static let shared = SessionRecap()
    func sample(fps: Double, outputFPS: Double, peakGapMs: Double) {}
}

enum VitaFont {
    static func font(_ size: CGFloat, bold: Bool = false) -> Font { .system(size: size, weight: bold ? .bold : .regular) }
}

/// Pictures between the game's own, made by the renderer; per game, changed in the game menu.
enum FrameGeneration {
    static func isOn(for id: String) -> Bool { UserDefaults.vita.bool(forKey: "v3k.frameGen.\(id)") }
    static func isContinuous(for id: String) -> Bool { UserDefaults.vita.bool(forKey: "v3k.frameGenContinuous.\(id)") }
    static func set(_ on: Bool, for id: String) {
        UserDefaults.vita.set(on, forKey: "v3k.frameGen.\(id)")
        apply(for: id)
    }
    static func setContinuous(_ on: Bool, for id: String) {
        UserDefaults.vita.set(on, forKey: "v3k.frameGenContinuous.\(id)")
        apply(for: id)
    }
    static func apply(for id: String) {
        v3k_set_frame_generation_high_refresh(UserDefaults.vita.bool(forKey: "v3k.frameGen120.\(id)"))
        v3k_set_metal_frame_generation_target(0)
        v3k_set_frame_generation_continuous(isContinuous(for: id))
        v3k_set_frame_generation(isOn(for: id))
    }
}

/// Called by the core when the screen reader of texts in games (left out) has something.
@_cdecl("v3k_translate_frame_ready")
public func v3kTranslateFrameReady(_ path: UnsafePointer<CChar>?) {}

/// Behind the save states' list.
struct VitaDefaultBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.36, green: 0.62, blue: 0.86), Color(red: 0.10, green: 0.30, blue: 0.62),
                                Color(red: 0.03, green: 0.10, blue: 0.30)], startPoint: .top, endPoint: .bottom)
    }
}
