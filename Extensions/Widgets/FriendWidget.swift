import WidgetKit
import SwiftUI
import AppIntents
import SFCore
import SFDesign

/// Pick which friend the widget follows.
struct SelectFriendIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a Friend"
    static let description = IntentDescription("Shows the latest songs this friend put you on to.")

    @Parameter(title: "Friend") var friend: FriendEntity?

    init() {}
    init(friend: FriendEntity?) { self.friend = friend }
}

struct FriendEntry: TimelineEntry {
    let date: Date
    var friend: Friend?
    var picks: [WidgetPick]
    var total: Int
    var loved: Int
    var waiting: Int
}

struct FriendProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FriendEntry { .sample }

    func snapshot(for configuration: SelectFriendIntent, in context: Context) async -> FriendEntry {
        let entry = await load(configuration, family: context.family)
        return entry.friend == nil && context.isPreview ? .sample : entry
    }

    func timeline(for configuration: SelectFriendIntent, in context: Context) async -> Timeline<FriendEntry> {
        Timeline(entries: [await load(configuration, family: context.family)], policy: .after(.now.addingTimeInterval(3600)))
    }

    private func load(_ configuration: SelectFriendIntent, family: WidgetFamily) async -> FriendEntry {
        guard let file = WidgetData.loadLibrary() else { return FriendEntry(date: .now, friend: nil, picks: [], total: 0, loved: 0, waiting: 0) }
        // No friend chosen yet: follow whoever is pinned, else the one with the most picks.
        let friend = configuration.friend.flatMap { e in file.friends.first { $0.id == e.id } }
            ?? file.friends.first(where: \.isPinned)
            ?? file.friends.max { a, b in
                file.picks.filter { $0.friendIDs.contains(a.id) }.count < file.picks.filter { $0.friendIDs.contains(b.id) }.count
            }
        guard let friend else { return FriendEntry(date: .now, friend: nil, picks: [], total: 0, loved: 0, waiting: 0) }
        let theirs = file.picks.filter { $0.friendIDs.contains(friend.id) }.sorted { $0.addedAt > $1.addedAt }
        let limit = family == .systemSmall ? 1 : (family == .systemLarge ? 6 : 3)
        let shown = Array(theirs.prefix(limit))
        let urls = Dictionary(uniqueKeysWithValues: shown.compactMap { p in p.item.artworkURL.map { (p.id, $0) } })
        let picks = await WidgetData.withArtwork(shown.map { WidgetData.widgetPick($0, in: file) }, items: urls, side: 240)
        return FriendEntry(
            date: .now, friend: friend, picks: picks, total: theirs.count,
            loved: theirs.filter { $0.reaction == .loved }.count,
            waiting: theirs.filter { $0.reaction == .unheard }.count
        )
    }
}

extension FriendEntry {
    static var sample: FriendEntry {
        let file = SampleData.library()
        let maya = file.friends[0]
        let theirs = file.picks.filter { $0.friendIDs.contains(maya.id) }
        return FriendEntry(date: .now, friend: maya, picks: theirs.prefix(3).map { WidgetData.widgetPick($0, in: file) },
                           total: theirs.count, loved: theirs.filter { $0.reaction == .loved }.count,
                           waiting: theirs.filter { $0.reaction == .unheard }.count)
    }
}

struct FriendWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKinds.friend, intent: SelectFriendIntent.self, provider: FriendProvider()) { entry in
            FriendWidgetView(entry: entry)
        }
        .configurationDisplayName("Friend")
        .description("The latest songs one friend put you on to.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct FriendWidgetView: View {
    let entry: FriendEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let friend = entry.friend {
                content(friend)
                    .widgetURL(URL(string: "spotifriend://friend/\(friend.id.uuidString)"))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "person.crop.circle.badge.plus").font(.title2).foregroundStyle(Theme.accent)
                    Spacer(minLength: 0)
                    Text("Add a friend").font(.system(.headline, design: .serif)).foregroundStyle(Theme.ink)
                    Text("Their latest picks will show up here.").font(.caption).foregroundStyle(Theme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .widgetURL(URL(string: "spotifriend://friends"))
            }
        }
        .containerBackground(for: .widget) {
            WidgetWash(color: entry.friend?.color ?? Theme.accent)
        }
    }

    @ViewBuilder private func content(_ f: Friend) -> some View {
        switch family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    FriendAvatar(f, size: 40)
                    Spacer(minLength: 0)
                    if let p = entry.picks.first { WidgetArt(pick: p, size: 40) }
                }
                Spacer(minLength: 0)
                Text(f.firstName).font(.system(.headline, design: .serif)).foregroundStyle(Theme.ink).lineLimit(1)
                if let p = entry.picks.first {
                    Text(p.title).font(.caption.weight(.medium)).foregroundStyle(Theme.inkSecondary).lineLimit(2)
                } else {
                    Text("No picks yet").font(.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
        default:
            VStack(alignment: .leading, spacing: family == .systemLarge ? 12 : 8) {
                HStack(spacing: 10) {
                    FriendAvatar(f, size: 36)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(f.name).font(.system(.headline, design: .serif)).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(statLine).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if family == .systemMedium {
                    HStack(spacing: 10) {
                        ForEach(entry.picks.prefix(3)) { p in
                            Link(destination: p.url) {
                                VStack(alignment: .leading, spacing: 3) {
                                    WidgetArt(pick: p, size: 58)
                                    Text(p.title).font(.caption2.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                }
                                .frame(width: 58)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    ForEach(entry.picks.prefix(6)) { p in
                        Link(destination: p.url) {
                            HStack(spacing: 10) {
                                WidgetArt(pick: p, size: 40)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(p.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                    Text(p.artist).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var statLine: String {
        var parts = ["\(entry.total) \(entry.total == 1 ? "pick" : "picks")"]
        if entry.loved > 0 { parts.append("\(entry.loved) loved") }
        if entry.waiting > 0 { parts.append("\(entry.waiting) waiting") }
        return parts.joined(separator: " · ")
    }
}
