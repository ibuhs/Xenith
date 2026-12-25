// Xenith: the PS Vita part's own pages, in place of Hinoki's settings: what concerns every game with the imports, and one
// game's settings, saves and licences. The settings are Vita3K's, read and written through Hinoki's bridge.

import SwiftUI
import UniformTypeIdentifiers

/// The JSON objects the bridge answers with.
private func settings(_ text: String?) -> [String: Any] {
    guard let data = text?.data(using: .utf8) else { return [:] }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

private let filters = ["Bilinear", "Nearest", "Bicubic", "FXAA", "SMAA", "FSR", "MetalFX"]
private let sizes: [(Double, String)] = [(0.5, "0.5×"), (0.75, "0.75×"), (1, "1× (960×544)"), (1.5, "1.5×"), (2, "2× (1920×1088)"), (3, "3×"), (4, "4×")]
private let mappings = [("disabled", "Off"), ("double-buffer", "Double buffer"), ("page-table", "Native buffer")]
private let languages: [(Int, String)] = [
    (1, "English (US)"), (18, "English (UK)"), (0, "Japanese"), (2, "French"), (3, "Spanish"), (4, "German"),
    (5, "Italian"), (6, "Dutch"), (7, "Portuguese (Portugal)"), (17, "Portuguese (Brazil)"), (8, "Russian"),
    (9, "Korean"), (10, "Chinese (Traditional)"), (11, "Chinese (Simplified)"), (12, "Finnish"), (13, "Swedish"),
    (14, "Danish"), (15, "Norwegian"), (16, "Polish"), (19, "Turkish"),
]

/// A switch or choice of one of the two pages: where it is read from, and how it is written.
@MainActor
private final class Values: ObservableObject {
    @Published var all: [String: Any] = [:]
    private let game: String?

    init(game: String?) {
        self.game = game
        read()
    }

    func read() {
        all = settings(takeString(game.map { v3k_game_settings_json($0) } ?? v3k_settings_json()))
    }

    func toggle(_ field: String, _ key: String) -> Binding<Bool> {
        Binding(get: { self.all[field] as? Bool ?? false }, set: { value in
            if let game = self.game { v3k_set_game_setting(game, key, value ? "true" : "false") } else { v3k_set_setting_bool(key, value) }
            self.read()
        })
    }

    func number(_ field: String, _ key: String) -> Binding<Double> {
        Binding(get: { (self.all[field] as? NSNumber)?.doubleValue ?? 0 }, set: { value in
            if let game = self.game {
                v3k_set_game_setting(game, key, value == value.rounded() ? String(Int(value)) : String(value))
            } else {
                v3k_set_setting_number(key, value)
            }
            self.read()
        })
    }

    func text(_ field: String, _ key: String) -> Binding<String> {
        Binding(get: { self.all[field] as? String ?? "" }, set: { value in
            if let game = self.game { v3k_set_game_setting(game, key, value) } else { v3k_set_setting_string(key, value) }
            self.read()
        })
    }
}

/// What both pages have; a game's replace those of every game once one is changed.
private struct GraphicsSettings: View {
    @ObservedObject var values: Values

    var body: some View {
        Section("Picture") {
            Picker("Resolution", selection: values.number("resolutionMultiplier", "resolution-multiplier")) {
                ForEach(sizes, id: \.0) { Text($0.1).tag($0.0) }
            }
            Picker("Screen filter", selection: values.text("screenFilter", "screen-filter")) {
                ForEach(filters, id: \.self) { Text($0).tag($0) }
            }
            Picker("Anisotropic filtering", selection: values.number("anisotropicFiltering", "anisotropic-filtering")) {
                ForEach([1.0, 2, 4, 8, 16], id: \.self) { Text("\(Int($0))×").tag($0) }
            }
            Toggle("Stretch to the whole screen", isOn: values.toggle("stretchDisplay", "stretch-display"))
            Toggle("V-Sync", isOn: values.toggle("vSync", "v-sync"))
        }
        Section("Speed and accuracy") {
            Toggle("High accuracy", isOn: values.toggle("highAccuracy", "high-accuracy"))
            Toggle("CPU optimisations", isOn: values.toggle("cpuOpt", "cpu-opt"))
            Toggle("Shaders in the background", isOn: values.toggle("asyncShaders", "async-shaders"))
            Toggle("Keep shaders for the next start", isOn: values.toggle("shaderCache", "shader-cache"))
            Toggle("Texture cache", isOn: values.toggle("textureCache", "texture-cache"))
            Picker("Memory mapping", selection: values.text("mappingMode", "memory-mapping-mode")) {
                ForEach(mappings, id: \.0) { Text($0.1).tag($0.0) }
            }
        }
    }
}

/// The renderer's choice is Hinoki's own setting, not Vita3K's.
private struct RendererPicker: View {
    let key: String
    let inherits: Bool
    @State private var choice: String

    init(key: String, inherits: Bool) {
        self.key = key
        self.inherits = inherits
        _choice = State(initialValue: UserDefaults.vita.string(forKey: key) ?? (inherits ? "" : "vulkan"))
    }

    var body: some View {
        Picker("Renderer", selection: $choice) {
            if inherits { Text("As in the settings").tag("") }
            Text("Vulkan (MoltenVK)").tag("vulkan")
            Text("Metal (experimental)").tag("metal")
        }
        .onChange(of: choice) { _, now in
            if now.isEmpty { UserDefaults.vita.removeObject(forKey: key) } else { UserDefaults.vita.set(now, forKey: key) }
        }
    }
}

struct XenithVitaSettingsPage: View {
    let done: () -> Void
    @StateObject private var values = Values(game: nil)
    @State private var picking = false
    @State private var asking = false
    @State private var licence = ""
    @State private var part: Double?
    @State private var result: String?
    @State private var firmware = XenithVita.firmware

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Firmware", value: firmware.main ? "Installed" : "Not imported")
                    LabeledContent("Font package", value: firmware.fonts ? "Installed" : "Not imported")
                    Button("Import a File…") { picking = true }.disabled(part != nil)
                    if XenithVitaTakesPackages() {
                        Button("Add a Licence (zRIF)…") { asking = true }.disabled(part != nil)
                    }
                    if let part { ProgressView(value: part) }
                } header: {
                    Text("Files")
                } footer: {
                    Text(XenithVitaTakesPackages()
                        ? "Firmware (.PUP), games (.vpk, .zip, .pkg) and licences (work.bin, .rif, .zrif), from your own PS Vita. A .pkg needs its licence first, or a .zrif file next to it."
                        : "Firmware (.PUP) and decrypted games (.vpk, .zip), from your own PS Vita.")
                }
                GraphicsSettings(values: values)
                Section("Renderer") { RendererPicker(key: "v3k.renderer", inherits: false) }
                Section("Console") {
                    Picker("System language", selection: values.number("sysLang", "sys-lang")) {
                        ForEach(languages, id: \.0) { Text($0.1).tag(Double($0.0)) }
                    }
                    Picker("Confirm button", selection: values.number("sysButton", "sys-button")) {
                        Text("✕ (Western games)").tag(1.0)
                        Text("○ (Japanese games)").tag(0.0)
                    }
                    Toggle("PS TV mode", isOn: values.toggle("pstvMode", "pstv-mode"))
                    Toggle("Motion sensors", isOn: values.toggle("motion", "motion"))
                }
                Section("Sound") {
                    Slider(value: values.number("audioVolume", "audio-volume"), in: 0...100, step: 5) { Text("Volume") }
                    Toggle("Sound mixer (NGS)", isOn: values.toggle("ngsEnable", "ngs-enable"))
                }
            }
            .navigationTitle("Hinoki")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done).disabled(part != nil) } }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .item]) { outcome in
            switch outcome {
            case .success(let file):
                part = 0
                XenithVita.install(file, zrif: "", progress: { part = min($0, 0.99) }) { problem, text in
                    part = nil
                    firmware = XenithVita.firmware
                    result = problem ?? (text.isEmpty ? "Imported." : text)
                }
            case .failure(let error):
                result = error.localizedDescription
            }
        }
        .alert("Licence", isPresented: $asking) {
            TextField("zRIF", text: $licence).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Add") {
                var message: UnsafeMutablePointer<CChar>?
                let worked = v3k_install_zrif(licence, &message)
                result = takeString(message) ?? (worked ? "The licence was added." : "This is not a zRIF licence.")
                licence = ""
            }
            Button("Cancel", role: .cancel) { licence = "" }
        } message: {
            Text("The licence of a game you own, as text.")
        }
        .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}

struct XenithVitaGamePage: View {
    let game: XenithVita.Game
    let done: () -> Void
    @StateObject private var values: Values
    @State private var question: Question?
    @State private var tv: Int

    enum Question: String, Identifiable {
        case settings = "Go back to the settings for every game?"
        case saves = "Delete this game's saves? They cannot be brought back."
        case shaders = "Delete this game's stored shaders? They are made again as you play."
        var id: String { rawValue }
    }

    init(game: XenithVita.Game, done: @escaping () -> Void) {
        self.game = game
        self.done = done
        _values = StateObject(wrappedValue: Values(game: game.id))
        _tv = State(initialValue: UserDefaults.vita.integer(forKey: "v3k.pstv.\(game.id)"))
    }

    private func own(_ key: String) -> Binding<Bool> {
        let key = "v3k.\(key).\(game.id)"
        return Binding(get: { UserDefaults.vita.bool(forKey: key) }, set: {
            UserDefaults.vita.set($0, forKey: key)
            values.read()
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Title ID", value: game.id)
                    if values.all["custom"] as? Bool == true {
                        Button("Use the Settings for Every Game") { question = .settings }
                    }
                } footer: {
                    Text("What you change here is for this game only, from its next start.")
                }
                GraphicsSettings(values: values)
                Section("For this game") {
                    RendererPicker(key: "v3k.renderer.\(game.id)", inherits: true)
                    Toggle("Precise shader maths", isOn: own("preciseMath"))
                    Toggle("Leave vertices unaligned", isOn: own("vertexRealignOff"))
                    Toggle("Skip surface syncing", isOn: values.toggle("disableSurfaceSync", "disable-surface-sync"))
                    Toggle("60 FPS hack", isOn: values.toggle("fpsHack", "fps-hack"))
                    Picker("PS TV mode", selection: $tv) {
                        Text("As in the settings").tag(0)
                        Text("On").tag(1)
                        Text("Off").tag(2)
                    }
                    .onChange(of: tv) { _, now in UserDefaults.vita.set(now, forKey: "v3k.pstv.\(game.id)") }
                }
                Section {
                    Button("Delete Stored Shaders", role: .destructive) { question = .shaders }
                    Button("Delete Saves", role: .destructive) { question = .saves }
                }
            }
            .navigationTitle(game.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        }
        .alert(question?.rawValue ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { asked in
            Button(asked == .settings ? "Go Back" : "Delete", role: .destructive) {
                switch asked {
                case .settings: _ = v3k_reset_game_settings(game.id)
                case .saves: _ = v3k_delete_save_data(game.id)
                case .shaders: _ = v3k_delete_shader_cache(game.id)
                }
                values.read()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
