import AppIntents
import Foundation

struct X360Game: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Xbox 360 Game"
    static let defaultQuery = X360GameQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "gamecontroller.fill"))
    }
}

struct X360GameQuery: EntityStringQuery {
    private func library() -> [X360Game] {
        let games = UserDefaults.standard.array(forKey: "X360ShortcutGames") as? [[String: String]] ?? []
        return games.compactMap {
            guard let id = $0["id"], let name = $0["name"] else { return nil }
            return X360Game(id: id, name: name)
        }
    }

    func entities(for identifiers: [String]) async throws -> [X360Game] {
        let byID = Dictionary(uniqueKeysWithValues: library().map { ($0.id, $0) })
        return identifiers.compactMap { byID[$0] }
    }

    func entities(matching string: String) async throws -> [X360Game] {
        let search = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return library().filter { search.isEmpty || $0.name.localizedStandardContains(search) }
    }

    func suggestedEntities() async throws -> [X360Game] { library() }

    func results() async throws -> [X360Game] { library() }
}

struct X360LaunchGame: AppIntent {
    static let title: LocalizedStringResource = "Launch Game"
    static let description = IntentDescription("Opens a game from your X360iOS library.")
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Game", optionsProvider: X360GameQuery())
    var game: X360Game

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let titleID = UInt32(game.id, radix: 16), X360RunShortcut(titleID) else {
            throw ShortcutLaunchError.gameUnavailable
        }
        return .result()
    }
}

struct X360AppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: X360LaunchGame(),
            phrases: ["Launch \(\.$game) in \(.applicationName)"],
            shortTitle: "Launch Game",
            systemImageName: "gamecontroller.fill"
        )
    }
}

@_cdecl("X360UpdateShortcutParameters")
func updateShortcutParameters() {
    X360AppShortcuts.updateAppShortcutParameters()
}

enum ShortcutLaunchError: LocalizedError {
    case gameUnavailable
    var errorDescription: String? { "Open X360iOS and check that the game is still in your library." }
}
