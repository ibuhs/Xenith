// Xenith's side of its widgets and Live Activities, for ios-app/widget_feed.mm.
import ActivityKit
import Foundation
import WidgetKit

@objc(XenithWidgets) public final class XenithWidgets: NSObject {
    // `games`: id, title, console and when; `pictures` by id. Returns 0 or the keychain's error. Any thread.
    @objc public static func offer(_ games: [[String: Any]], pictures: [String: Data]) -> Int32 {
        let list = games.compactMap { one -> WidgetGame? in
            guard let id = one["id"] as? String, let title = one["title"] as? String else { return nil }
            return WidgetGame(id: id, title: title, console: one["console"] as? String ?? "", when: one["when"] as? Double ?? 0)
        }
        guard let data = try? JSONEncoder().encode(list) else { return -1 }
        for old in Shelf.games where !list.contains(where: { $0.id == old.id }) {
            Shelf.write("picture." + old.id, nil)
        }
        for (id, picture) in pictures {
            Shelf.write("picture." + id, picture)
        }
        let status = Shelf.write("games", data)
        if status == errSecSuccess {
            WidgetCenter.shared.reloadAllTimelines()
        }
        return status
    }

    private static var shown: Activity<CopyActivity>?

    // Main thread, like the rest. False when iOS or the player does not allow it.
    @objc public static func show(_ title: String, line: String, share: Double, paused: Bool, backup: Bool) -> Bool {
        let state = CopyActivity.ContentState(title: title, line: line, share: share, paused: paused)
        // An app that was ended cannot say so: after this long without news the activity shows that it stands still.
        let content = ActivityContent(state: state, staleDate: paused ? nil : Date(timeIntervalSinceNow: 150))
        if let shown, shown.activityState == .active || shown.activityState == .stale, shown.attributes.backup == backup {
            Task { await shown.update(content) }
            return true
        }
        clear()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        shown = try? Activity.request(attributes: CopyActivity(backup: backup), content: content, pushType: nil)
        return shown != nil
    }

    // With a last word it stays on the Lock Screen for a while, without it goes at once.
    @objc public static func end(_ title: String?, line: String?) {
        guard let shown else { return }
        self.shown = nil
        Task {
            if let title {
                let last = CopyActivity.ContentState(title: title, line: line ?? "", share: 1, paused: false)
                await shown.end(ActivityContent(state: last, staleDate: nil), dismissalPolicy: .after(Date(timeIntervalSinceNow: 900)))
            } else {
                await shown.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    // Also those an earlier run of Xenith left behind.
    @objc public static func clear() {
        shown = nil
        for old in Activity<CopyActivity>.activities {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
