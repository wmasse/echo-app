import WidgetKit
import SwiftUI
import AppIntents
import SFCore
import SFDesign

// MARK: - Timeline

struct UpNextEntry: TimelineEntry {
    let date: Date
    var picks: [WidgetPick]
    var unheard: Int
    var hasLibrary: Bool
}

struct UpNextProvider: TimelineProvider {
    func placeholder(in context: Context) -> UpNextEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (UpNextEntry) -> Void) {
        if context.isPreview, WidgetData.loadLibrary().map({ WidgetData.upNext($0).isEmpty }) ?? true {
            completion(.sample)
            return
        }
        Task { completion(await load(family: context.family)) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UpNextEntry>) -> Void) {
        Task {
            let entry = await load(family: context.family)
            // The app reloads us whenever the library changes; refresh hourly for relative dates.
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
        }
    }

    private func load(family: WidgetFamily) async -> UpNextEntry {
        guard let file = WidgetData.loadLibrary() else {
            return UpNextEntry(date: .now, picks: [], unheard: 0, hasLibrary: false)
        }
        let next = WidgetData.upNext(file)
        let limit: Int = switch family {
        case .systemLarge: 4
        case .systemMedium, .systemSmall: 1
        default: 1
        }
        let shown = Array(next.prefix(limit))
        var picks = shown.map { WidgetData.widgetPick($0, in: file) }
        if family != .accessoryInline, family != .accessoryCircular {
            let urls = Dictionary(uniqueKeysWithValues: shown.compactMap { p in p.item.artworkURL.map { (p.id, $0) } })
            picks = await WidgetData.withArtwork(picks, items: urls, side: family == .systemLarge ? 160 : 360)
        }
        return UpNextEntry(date: .now, picks: picks, unheard: next.count, hasLibrary: true)
    }
}

extension UpNextEntry {
    static var sample: UpNextEntry {
        let file = SampleData.library()
        let picks = WidgetData.upNext(file).prefix(4).map { WidgetData.widgetPick($0, in: file) }
        return UpNextEntry(date: .now, picks: Array(picks), unheard: WidgetData.upNext(file).count, hasLibrary: true)
    }
}

// MARK: - Widgets

struct UpNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.upNext, provider: UpNextProvider()) { entry in
            UpNextView(entry: entry)
        }
        .configurationDisplayName("Up Next")
        .description("The next song a friend put you on to. Mark it heard or loved right from here.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Lock Screen and StandBy: how many songs from friends are waiting.
struct UpNextAccessoryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKinds.upNextAccessory, provider: UpNextProvider()) { entry in
            UpNextAccessoryView(entry: entry)
        }
        .configurationDisplayName("Waiting for You")
        .description("How many songs from friends you haven't heard yet.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

enum WidgetKinds {
    static let upNext = "UpNext"
    static let upNextAccessory = "UpNextAccessory"
    static let friend = "Friend"
}

// MARK: - Views

struct UpNextView: View {
    let entry: UpNextEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if let first = entry.picks.first {
                switch family {
                case .systemSmall: small(first)
                case .systemMedium: medium(first)
                default: large
                }
            } else {
                CaughtUpView(hasLibrary: entry.hasLibrary)
            }
        }
        .containerBackground(for: .widget) {
            if family != .systemLarge, let first = entry.picks.first {
                WidgetWash(color: Color(hexString: first.tintHex) ?? Theme.accent)
            } else {
                Theme.ground
            }
        }
    }

    private func small(_ p: WidgetPick) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                WidgetArt(pick: p, size: 64)
                Spacer(minLength: 0)
                CountBadge(count: entry.unheard)
            }
            Spacer(minLength: 0)
            Text(p.title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
            FromLine(pick: p, avatar: 16)
        }
        .widgetURL(p.url)
    }

    private func medium(_ p: WidgetPick) -> some View {
        HStack(spacing: 14) {
            Link(destination: p.url) { WidgetArt(pick: p, size: 118) }
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.unheard > 1 ? "UP NEXT · \(entry.unheard)" : "UP NEXT")
                    .font(Theme.Typography.eyebrow)
                    .foregroundStyle(Theme.inkTertiary)
                Text(p.title)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                Text(p.artist).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                Spacer(minLength: 4)
                FromLine(pick: p, avatar: 18)
                HStack(spacing: 2) {
                    ReactionButton(pickID: p.id, reaction: .loved)
                    ReactionButton(pickID: p.id, reaction: .heard)
                    Spacer(minLength: 0)
                }
                .padding(.leading, -8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .widgetURL(p.url)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Up Next").font(.system(.title3, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(entry.unheard == 1 ? "1 waiting" : "\(entry.unheard) waiting")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.inkSecondary)
            }
            ForEach(entry.picks) { p in
                HStack(spacing: 10) {
                    Link(destination: p.url) {
                        HStack(spacing: 10) {
                            WidgetArt(pick: p, size: 50)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                Text(p.artist).font(.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                                FromLine(pick: p, avatar: 13)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    ReactionButton(pickID: p.id, reaction: .loved)
                    ReactionButton(pickID: p.id, reaction: .heard)
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(URL(string: "spotifriend://home"))
    }
}

struct UpNextAccessoryView: View {
    let entry: UpNextEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: "person.wave.2.fill").font(.system(size: 12, weight: .semibold))
                        Text("\(entry.unheard)").font(.system(size: 22, weight: .bold, design: .rounded)).minimumScaleFactor(0.5)
                    }
                }
                .accessibilityLabel("\(entry.unheard) songs from friends waiting")
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Label(entry.unheard == 0 ? "All caught up" : "\(entry.unheard) waiting", systemImage: "person.wave.2.fill")
                        .font(.caption.weight(.semibold))
                        .widgetAccentable()
                    if let p = entry.picks.first {
                        Text(p.title).font(.headline).lineLimit(1)
                        Text("from \(p.from)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Text("Nothing new from friends").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            default:
                if let p = entry.picks.first {
                    Text("\(Image(systemName: "person.wave.2")) \(p.title) · \(p.from)")
                } else {
                    Text("\(Image(systemName: "person.wave.2")) All caught up")
                }
            }
        }
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(entry.picks.first?.url ?? URL(string: "spotifriend://home"))
    }
}

// MARK: - Pieces

/// A glyph button that runs `SetPickReactionIntent` without opening the app.
struct ReactionButton: View {
    let pickID: UUID
    let reaction: PickReaction

    var body: some View {
        Button(intent: SetPickReactionIntent(pickID: pickID, reaction: reaction)) {
            Image(systemName: reaction == .loved ? "heart" : "checkmark.circle")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(reaction == .loved ? Theme.loved : Theme.accent)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(reaction == .loved ? "Loved it" : "Heard it")
    }
}

struct WidgetArt: View {
    let pick: WidgetPick
    let size: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size >= 100 ? Theme.Radius.artLarge * 0.8 : Theme.Radius.art * (size / 56), style: .continuous)
        ZStack {
            (Color(hexString: pick.tintHex) ?? Theme.inkTertiary).opacity(0.35)
            if let image = pick.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: size * 0.32)).foregroundStyle(Theme.inkTertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}

struct FromLine: View {
    let pick: WidgetPick
    let avatar: CGFloat
    var body: some View {
        HStack(spacing: 5) {
            if let f = pick.friends.first { FriendAvatar(f, size: avatar) }
            Text("from \(pick.from)")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
    }
}

struct CountBadge: View {
    let count: Int
    var body: some View {
        if count > 1 {
            Text("\(count)")
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Theme.hairline, in: Capsule())
                .accessibilityLabel("\(count) waiting")
        }
    }
}

/// The page takes the colour of what it's about — softly, in light mode. In dark mode ("Gallery")
/// the ground stays near-black and the artwork carries the colour.
struct WidgetWash: View {
    let color: Color
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Theme.ground
            if scheme == .light {
                LinearGradient(colors: [color.opacity(0.32), color.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
    }
}

struct CaughtUpView: View {
    let hasLibrary: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.positive)
            Spacer(minLength: 0)
            Text(hasLibrary ? "All caught up" : "Nothing yet")
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Theme.ink)
            Text(hasLibrary ? "When a friend sends you something, it'll wait here." : "Open Echo to add a song a friend put you on to.")
                .font(.caption)
                .foregroundStyle(Theme.inkSecondary)
            Link(destination: URL(string: "spotifriend://add")!) {
                Label("Add a song", systemImage: "plus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
