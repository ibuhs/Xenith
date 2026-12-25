// Xenith's widgets: Continue on the Home and Lock Screen, and the copy or backup under way as a Live Activity.
import ActivityKit
import SwiftUI
import UIKit
import WidgetKit

private let green = Color(red: 0.55, green: 0.98, blue: 0.10)
private let night = LinearGradient(colors: [Color(red: 0.08, green: 0.11, blue: 0.10), Color(red: 0.02, green: 0.03, blue: 0.04)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)

struct Entry: TimelineEntry {
    let date: Date
    var games: [WidgetGame] = []
    var pictures: [String: UIImage] = [:]
}

struct Provider: TimelineProvider {
    private func now(_ limit: Int) -> Entry {
        let games = Array(Shelf.games.prefix(limit))
        var pictures: [String: UIImage] = [:]
        for game in games {
            pictures[game.id] = Shelf.read("picture." + game.id).flatMap(UIImage.init(data:))
        }
        return Entry(date: .now, games: games, pictures: pictures)
    }
    private func count(_ family: WidgetFamily) -> Int { family == .systemLarge ? 5 : family == .systemMedium ? 3 : 1 }
    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(now(count(context.family))) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [now(count(context.family))], policy: .never))  // Xenith says when there is news
    }
}

struct GamePicture: View {
    let game: WidgetGame
    let picture: UIImage?
    var body: some View {
        if let picture {
            Image(uiImage: picture).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
        } else {
            ZStack {
                night
                Image(systemName: "gamecontroller.fill").font(.title2).foregroundStyle(green.opacity(0.7))
            }
        }
    }
}

// The picture with the title over its darkened foot.
struct GameCard: View {
    let game: WidgetGame
    let picture: UIImage?
    var large = false
    var body: some View {
        Color.clear
            .overlay { GamePicture(game: game, picture: picture) }
            .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    if large {
                        Text(game.console).font(.caption2.weight(.semibold)).foregroundStyle(green).lineLimit(1)
                    }
                    Text(game.title).font(large ? .subheadline.weight(.bold) : .caption2.weight(.semibold)).foregroundStyle(.white)
                        .lineLimit(large ? 2 : 1).minimumScaleFactor(0.85)
                }
                .padding(large ? 12 : 7)
            }
            .overlay(alignment: .topTrailing) {
                if large {
                    Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(.black)
                        .padding(8).background(green, in: Circle()).padding(10)
                }
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Continue \(game.title)")
    }
}

struct Nothing: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "gamecontroller.fill").font(.title).foregroundStyle(green)
            Text("Open Xenith").font(.footnote.weight(.semibold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ContinueView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "gamecontroller.fill").font(.title2)
            }
            .widgetURL(entry.games.first?.link)
            .containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label("Continue", systemImage: "play.fill").font(.headline)
                Text(entry.games.first?.title ?? "Open Xenith").lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(entry.games.first?.link)
            .containerBackground(.clear, for: .widget)
        default:
            home.containerBackground(night, for: .widget)
        }
    }

    private func card(_ game: WidgetGame, large: Bool = false) -> some View {
        GameCard(game: game, picture: entry.pictures[game.id], large: large)
    }

    @ViewBuilder private var home: some View {
        if let first = entry.games.first {
            let others = Array(entry.games.dropFirst())
            if family == .systemSmall {
                card(first, large: true).widgetURL(first.link)
            } else if family == .systemMedium {
                HStack(spacing: 3) {
                    Link(destination: first.link) { card(first, large: true) }
                    if !others.isEmpty {
                        VStack(spacing: 3) {
                            ForEach(others) { game in Link(destination: game.link) { card(game) } }
                        }
                        .containerRelativeFrame(.horizontal) { width, _ in width * 0.36 }
                    }
                }
            } else {
                VStack(spacing: 3) {
                    Link(destination: first.link) { card(first, large: true) }
                    ForEach(Array(stride(from: 0, to: others.count, by: 2)), id: \.self) { row in
                        HStack(spacing: 3) {
                            ForEach(others[row..<min(row + 2, others.count)]) { game in Link(destination: game.link) { card(game) } }
                        }
                        .containerRelativeFrame(.vertical) { height, _ in height * 0.25 }
                    }
                }
            }
        } else {
            Nothing()
        }
    }
}

struct ContinueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "org.xenith.continue", provider: Provider()) { ContinueView(entry: $0) }
            .configurationDisplayName("Continue")
            .description("Back into the games you played last.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
            .contentMarginsDisabled()
    }
}

struct Ring: View {
    let share: Double
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.2), lineWidth: 3)
            Circle().trim(from: 0, to: max(0.02, min(1, share))).stroke(green, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: 20, height: 20)
    }
}

struct CopyWidget: Widget {
    private func symbol(_ context: ActivityViewContext<CopyActivity>) -> String {
        context.state.share >= 1 ? "checkmark.circle.fill" : still(context) ? "pause.circle.fill"
            : context.attributes.backup ? "externaldrive.fill.badge.timemachine" : "arrow.down.circle.fill"
    }
    private func still(_ context: ActivityViewContext<CopyActivity>) -> Bool { context.state.paused || context.isStale }
    private func line(_ context: ActivityViewContext<CopyActivity>) -> String {
        still(context) && context.state.share < 1 ? "Open Xenith to go on" : context.state.line
    }
    @ViewBuilder private func bar(_ context: ActivityViewContext<CopyActivity>) -> some View {
        if context.state.share >= 0 {
            ProgressView(value: min(1, context.state.share)).tint(green)
        }
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CopyActivity.self) { context in
            HStack(spacing: 14) {
                Image(systemName: symbol(context)).font(.title).foregroundStyle(green).frame(width: 40)
                VStack(alignment: .leading, spacing: 5) {
                    Text(context.state.title).font(.headline).foregroundStyle(.white).lineLimit(1)
                    bar(context)
                    Text(line(context)).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
            .padding(16)
            .activityBackgroundTint(Color(red: 0.04, green: 0.06, blue: 0.06))
            .activitySystemActionForegroundColor(green)
            .widgetURL(URL(string: "xenith://downloads"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: symbol(context)).font(.title2).foregroundStyle(green) }
                DynamicIslandExpandedRegion(.center) { Text(context.state.title).font(.headline).lineLimit(1) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        bar(context)
                        Text(line(context)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: symbol(context)).foregroundStyle(green)
            } compactTrailing: {
                if context.state.share >= 0 { Ring(share: context.state.share) } else { Image(systemName: "ellipsis").foregroundStyle(green) }
            } minimal: {
                if context.state.share >= 0 { Ring(share: context.state.share) } else { Image(systemName: symbol(context)).foregroundStyle(green) }
            }
            .widgetURL(URL(string: "xenith://downloads"))
        }
    }
}

@main struct XenithWidgetBundle: WidgetBundle {
    var body: some Widget {
        ContinueWidget()
        CopyWidget()
    }
}
