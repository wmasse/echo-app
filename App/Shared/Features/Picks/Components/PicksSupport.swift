import SwiftUI
import SFCore
import SFDesign

// Shared plumbing for the Friends, Picks and Add Music features: navigation helpers, the actions
// every pick supports (react, play, send, mix, delete with undo), and small formatting helpers.

// MARK: - Formatting

enum When {
    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    /// "2 hr. ago", "just now".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        return relative.localizedString(for: date, relativeTo: now)
    }

    static func monthYear(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).year()) }
}

/// "Maya", "Maya & Jordan", "Maya, Jordan & Sam".
func joinedNames(_ friends: [Friend], first: Bool = true) -> String {
    let names = friends.map { first ? $0.firstName : $0.name }
    switch names.count {
    case 0: return ""
    case 1: return names[0]
    default: return names.dropLast().joined(separator: ", ") + " & " + names.last!
    }
}

extension PickSource {
    var label: String {
        switch self {
        case .manual: "Added by hand"
        case .pastedLink: "Pasted link"
        case .nowPlaying: "Now playing"
        case .recentlyPlayed: "Recently played"
        case .sharedToYou: "Sent to you"
        case .shareExtension: "Share sheet"
        case .imported: "Imported"
        case .dragAndDrop: "Dropped in"
        }
    }

    static let filterable: [PickSource] = [.sharedToYou, .pastedLink, .nowPlaying, .recentlyPlayed, .shareExtension, .manual, .dragAndDrop, .imported]
}

extension Reaction {
    var tint: Color {
        switch self {
        case .loved: Theme.loved
        case .heard: Theme.positive
        case .notForMe: Theme.inkSecondary
        case .unheard: Theme.inkTertiary
        }
    }
    /// The three reactions you can give, in the order they appear on screen.
    static let choices: [Reaction] = [.notForMe, .heard, .loved]
}

extension FriendActivity {
    /// Live for ten minutes after a "listening" ping.
    func isLive(now: Date = Date()) -> Bool { kind == .listening && now.timeIntervalSince(date) < 600 }

    var kindLabel: String {
        switch kind {
        case .listening: "Listened"
        case .loved: "Loved"
        case .topTrack: "On repeat"
        case .topArtist: "Top artist"
        case .sentYou: "Sent you"
        case .reacted: "Reacted"
        }
    }
}

// MARK: - Navigation

/// Opens one of the app's destinations from inside a page. iOS pushes onto the current tab's stack;
/// on Mac a friend becomes the selected sidebar item, anything else pushes in the detail column.
struct DestinationLink<Label: View>: View {
    @Environment(AppRouter.self) private var router
    let destination: Destination
    var radius: CGFloat = Theme.Radius.card
    @ViewBuilder var label: () -> Label

    var body: some View {
        #if os(macOS)
        if case .friend = destination {
            Button { router.open(destination) } label: { label() }
                .buttonStyle(TactileStyle(radius: radius))
        } else {
            NavigationLink(value: destination) { label() }
                .buttonStyle(TactileStyle(radius: radius))
        }
        #else
        NavigationLink(value: destination) { label() }
            .buttonStyle(TactileStyle(radius: radius))
        #endif
    }
}

/// A tap that opens a pick's detail page: a `Destination.pick` push onto whichever stack it's in
/// (the tab's stack on iPhone, the detail column on Mac), so it lands in `router.path`.
struct PickLink<Label: View>: View {
    let pickID: UUID
    @ViewBuilder var label: () -> Label

    var body: some View {
        NavigationLink(value: Destination.pick(pickID)) { label() }
    }
}

/// Opens a pick's detail page from code (a swipe deck, a tap gesture, a list's primary action).
/// Taps on rows and tiles use `PickLink` instead; this is only for opens with no link to tap.
struct OpenPickAction {
    let open: (UUID) -> Void
    func callAsFunction(_ id: UUID) { open(id) }
}

extension EnvironmentValues {
    @Entry var openPick: OpenPickAction? = nil
}

private struct PickDetailHost: ViewModifier {
    @State private var pickID: UUID?
    func body(content: Content) -> some View {
        content
            .environment(\.openPick, OpenPickAction { pickID = $0 })
            .navigationDestination(item: $pickID) { PickDetailView(pickID: $0) }
    }
}

extension View {
    /// Lets code inside this screen push a pick's detail page (see `OpenPickAction`).
    func pickDetailHost() -> some View { modifier(PickDetailHost()) }

    /// Injects all five services (and the container) for previews.
    func previewServices(_ s: AppServices) -> some View {
        self.environment(s)
            .environment(s.library)
            .environment(s.music)
            .environment(s.echo)
            .environment(s.social)
            .environment(s.router)
    }

    /// The readable column most pages use: centred, capped width on Mac and iPad.
    func readableColumn(_ maxWidth: CGFloat = 760) -> some View {
        frame(maxWidth: maxWidth, alignment: .leading)
            .padding(.horizontal, Theme.Space.page)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Actions every pick supports

/// The verbs a pick supports, with feedback, haptics and undo. Build it from the environment.
@MainActor
struct PickActions {
    let library: LibraryStore
    let music: MusicHub
    let router: AppRouter

    func react(_ reaction: Reaction, to id: UUID, announce: Bool = false) {
        guard let before = library.pick(id) else { return }
        guard before.reaction != reaction else { return }
        library.setReaction(reaction, for: id)
        reaction == .loved ? Haptics.success() : Haptics.tap()
        if announce {
            let text = switch reaction {
            case .loved: "Loved “\(before.item.name)”"
            case .heard: "Marked “\(before.item.name)” as heard"
            case .notForMe: "“\(before.item.name)” wasn’t for you"
            case .unheard: "“\(before.item.name)” is back in Up Next"
            }
            router.show(text, symbol: reaction.symbol, actionTitle: "Undo") { library.update(before) }
        }
    }

    func react(_ reaction: Reaction, to ids: Set<UUID>) {
        let before = ids.compactMap(library.pick)
        guard !before.isEmpty else { return }
        for id in ids { library.setReaction(reaction, for: id) }
        reaction == .loved ? Haptics.success() : Haptics.tap()
        let noun = before.count == 1 ? "1 pick" : "\(before.count) picks"
        router.show("\(reaction.shortLabel): \(noun)", symbol: reaction.symbol, actionTitle: "Undo") {
            for p in before { library.update(p) }
        }
    }

    func delete(_ ids: some Sequence<UUID>) {
        let removed = ids.compactMap(library.pick)
        guard !removed.isEmpty else { return }
        for p in removed { library.deletePick(p.id) }
        Haptics.tap()
        let text = removed.count == 1 ? "Removed “\(removed[0].item.name)”" : "Removed \(removed.count) picks"
        router.show(text, symbol: "trash", actionTitle: "Undo") {
            for p in removed { library.restore(p) }
        }
    }

    func isPreviewing(_ item: MusicItem) -> Bool { music.previewing.map { $0.isSameItem(as: item) } ?? false }

    /// Plays on the connected service, or the 30-second preview when nothing is connected.
    func play(_ item: MusicItem) {
        Haptics.tap()
        Task {
            do {
                let result = try await music.play([item])
                if case .playing(let device?) = result { router.show("Playing on \(device)", symbol: "play.fill") }
            } catch {
                router.show(error: error, title: "Couldn’t play that")
            }
        }
    }

    func togglePreview(_ item: MusicItem) {
        if isPreviewing(item) {
            Haptics.tap()
            Task { await music.stopPreview() }
        } else {
            play(item)
        }
    }

    var openTitle: String {
        if let s = music.activeService { return "Open in \(s.displayName)" }
        return "Open in Music App"
    }

    func open(_ item: MusicItem) { music.open(item) }
    func send(_ item: MusicItem, to friendIDs: [UUID] = []) { router.sendRequest = SendRequest(item: item, friendIDs: friendIDs) }
    func mix(from items: [MusicItem]) { router.mixRequest = MixRequest(purpose: .seeds, seeds: Array(items.prefix(5))) }
}

extension View {
    /// Reads the services and hands `PickActions` to the content.
    func withPickActions<V: View>(@ViewBuilder _ content: @escaping (PickActions) -> V) -> some View {
        PickActionsReader(content: content)
    }
}

struct PickActionsReader<V: View>: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    let content: (PickActions) -> V
    var body: some View { content(PickActions(library: library, music: music, router: router)) }
}

// MARK: - Flow layout (tags, actions that wrap)

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = proposal.width ?? rows.map(\.width).max() ?? 0
        return CGSize(width: width == .infinity ? (rows.map(\.width).max() ?? 0) : width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews: subviews)
        for row in rows {
            for (index, x, size) in row.items {
                subviews[index].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
            }
        }
    }

    private struct Row { var y: CGFloat; var height: CGFloat; var width: CGFloat; var items: [(Int, CGFloat, CGSize)] }

    private func arrange(width maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row(y: 0, height: 0, width: 0, items: [])
        for (i, sub) in subviews.enumerated() {
            var size = sub.sizeThatFits(.unspecified)
            size.width = min(size.width, maxWidth)
            let x = current.items.isEmpty ? 0 : current.width + spacing
            if !current.items.isEmpty, x + size.width > maxWidth {
                rows.append(current)
                current = Row(y: current.y + current.height + lineSpacing, height: 0, width: 0, items: [])
                current.items.append((i, 0, size))
                current.width = size.width
            } else {
                current.items.append((i, x, size))
                current.width = x + size.width
            }
            current.height = max(current.height, size.height)
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
