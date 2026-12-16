// Xenith: MeloNX's settings, files and bundle inside Xenith (see Xenith's emulators/switch/stage.py, which puts these
// names in place of UserDefaults.standard, Bundle.main and the app's Documents all over MeloNX's Swift code).

import Foundation

extension UserDefaults {
    static let xenithMeloNX = UserDefaults(suiteName: "org.xenith.emulator.switch") ?? .standard
}

extension Bundle {
    static var xenithMeloNX: Bundle { Bundle(for: XenithMeloNX.self) }
}

extension URL {
    /// What was the app's Documents: Xenith's Documents/Emulators/Switch.
    static var xenithMeloNXDocuments: URL { XenithMeloNX.documents }
    /// What was the app's Caches: Xenith's Library/Emulators/Switch.
    static var xenithMeloNXLibrary: URL { XenithMeloNX.libraryFolder }
}
