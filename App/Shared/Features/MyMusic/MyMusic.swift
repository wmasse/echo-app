import SwiftUI
import SFCore
import SFDesign

/// Your own listening from the connected service(s): what you played lately and your liked songs.
/// Shown on Home and in Library, and used by onboarding for "who put you on to these?".
@MainActor
@Observable
final class MyMusic {
    static let shared = MyMusic()

    enum State: Equatable { case idle, loading, loaded, failed(String) }

    private(set) var recent: [MusicItem] = []
    private(set) var liked: [MusicItem] = []
    private(set) var state: State = .idle
    @ObservationIgnored private var loadedFor: [MusicService] = []
    @ObservationIgnored private var loadedAt: Date?

    /// Everything, recent first, without repeats.
    var all: [MusicItem] {
        var out = recent
        for item in liked where !out.contains(where: { $0.isSameItem(as: item) }) { out.append(item) }
        return out
    }

    var isEmpty: Bool { recent.isEmpty && liked.isEmpty }

    /// Loads (or reloads when the connected services changed, or `force`). Safe to call often.
    func load(_ music: MusicHub, force: Bool = false) async {
        let services = music.connectedServices
        guard !services.isEmpty else {
            recent = []; liked = []; state = .idle; loadedFor = []
            return
        }
        if !force, state == .loading { return }
        if !force, loadedFor == services, let loadedAt, Date().timeIntervalSince(loadedAt) < 300, state == .loaded { return }
        state = .loading
        var firstError: Error?
        async let r = music.recentlyPlayed()
        async let l = music.librarySongs(limit: 300)
        do { recent = try await r.map(\.item) } catch { recent = []; firstError = error }
        do { liked = try await l } catch { liked = []; firstError = firstError ?? error }
        loadedFor = services
        loadedAt = Date()
        if isEmpty, let firstError {
            state = .failed(Self.describe(firstError))
        } else {
            state = .loaded
        }
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    /// "Spotify", "Apple Music", or "your music" when both are connected.
    static func sourceName(_ music: MusicHub) -> String {
        let s = music.connectedServices
        return s.count == 1 ? s[0].displayName : "your music"
    }
}

// MARK: - Tile

/// One of your songs: the cover, its name, and — if a friend gets the credit — who. Clicking opens
/// a menu to credit a friend, send it to one, play it, or start a mix from it.
struct YourMusicTile: View {
    @Environment(LibraryStore.self) private var library
    let item: MusicItem
    var size: CGFloat = 132
    var lovedByDefault = false

    var body: some View {
        let pick = library.pick(matching: item)
        let friends = pick.map { library.friends($0.friendIDs) } ?? []
        Menu {
            YourMusicMenuItems(item: item, loved: lovedByDefault)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkView(item, size: size, radius: 12)
                    .overlay(alignment: .bottomLeading) {
                        if !friends.isEmpty { AvatarStack(friends, size: 22).padding(6) }
                    }
                Text(item.name)
                    .font(Theme.Typography.meta.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(friends.isEmpty ? item.primaryArtist : "via \(joinedNames(friends))")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(friends.isEmpty ? Theme.inkSecondary : Theme.accent)
                    .lineLimit(1)
            }
            .frame(width: size, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(TactileStyle(radius: Theme.Radius.artLarge))
        .accessibilityLabel("\(item.name) by \(item.artistLine)\(friends.isEmpty ? "" : ", via \(joinedNames(friends))")")
        .accessibilityHint("Credit a friend, send, play or mix")
    }
}

/// Credit a friend · send · play · mix — for a song of yours that isn't a pick yet.
struct YourMusicMenuItems: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    let item: MusicItem
    var loved = false

    var body: some View {
        let pick = library.pick(matching: item)
        Section(pick == nil ? "Who put you on?" : "Credited to \(joinedNames(library.friends(pick!.friendIDs)))") {
            ForEach(library.sortedFriends.prefix(8)) { f in
                if !(pick?.friendIDs.contains(f.id) ?? false) {
                    Button(f.name) { credit(f) }
                }
            }
            Button { router.friendEdit = FriendEditRequest(thenCredit: [item]) } label: {
                Label("Someone new…", systemImage: "person.badge.plus")
            }
        }
        Section {
            Button { router.sendRequest = SendRequest(item: item) } label: { Label("Send to a friend", systemImage: "paperplane") }
            Button { play() } label: { Label("Play", systemImage: "play") }
            Button { router.mixRequest = MixRequest(purpose: .seeds, seeds: [item]) } label: {
                Label("Start a mix from this", systemImage: "dot.radiowaves.left.and.right")
            }
        }
    }

    private func credit(_ friend: Friend) {
        library.add(item, from: [friend.id], reaction: loved ? .loved : .heard, source: .recentlyPlayed)
        Haptics.success()
        router.show("\(friend.firstName) put you on to “\(item.name)”", symbol: "person.crop.circle.badge.checkmark")
    }

    private func play() {
        Task {
            do { try await music.play([item]) } catch { router.show(error: error, title: "Couldn't play that") }
        }
    }
}

// MARK: - Home section

/// "From Spotify": recently played and liked songs, each one tap from crediting a friend.
struct YourMusicSection: View {
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    private var mine: MyMusic { .shared }

    var body: some View {
        if music.isAnyConnected {
            PageSection("From \(MyMusic.sourceName(music))", subtitle: "Who put you on to these?") {
                Button {
                    UserDefaults.standard.set(LibraryScope.yours.rawValue, forKey: "library.scope")
                    router.open(.library)
                } label: { ActionLabel("See all", symbol: "square.grid.2x2") }
                    .buttonStyle(.inline)
            } content: {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    switch mine.state {
                    case .failed(let message) where mine.isEmpty:
                        LoadProblem(message: message) { Task { await mine.load(music, force: true) } }
                    case .loading where mine.isEmpty, .idle:
                        LoadingStrip()
                    default:
                        if !mine.recent.isEmpty { strip("Played lately", mine.recent, loved: false) }
                        if !mine.liked.isEmpty { strip("Liked", Array(mine.liked.prefix(40)), loved: true) }
                    }
                }
            }
            .task(id: music.connectedServices) { await mine.load(music) }
        }
    }

    private func strip(_ title: String, _ items: [MusicItem], loved: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(title.uppercased()).font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkTertiary)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Theme.Space.m) {
                    ForEach(items, id: \.id) { YourMusicTile(item: $0, lovedByDefault: loved) }
                }
                .scrollTargetLayout()
            }
            .scrollClipDisabled()
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

/// Shimmering cover placeholders while your music loads.
struct LoadingStrip: View {
    @State private var on = false
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            ForEach(0..<5, id: \.self) { i in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.hairline)
                    .frame(width: 132, height: 132)
                    .opacity(on ? 0.45 : 1)
                    .animation(.easeInOut(duration: 0.9).repeatForever().delay(Double(i) * 0.12), value: on)
            }
        }
        .onAppear { on = true }
        .accessibilityLabel("Loading your music")
    }
}

/// Says plainly why your music didn't load, with a retry.
struct LoadProblem: View {
    let message: String
    var retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Label("Your music didn't load", systemImage: "exclamationmark.circle")
                .font(Theme.Typography.headline).foregroundStyle(Theme.ink)
            Text(message).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retry) { ActionLabel("Try again", symbol: "arrow.clockwise") }
                .buttonStyle(.inline)
                .padding(.leading, -10)
        }
    }
}

// MARK: - Library view

/// Library's "Yours" scope: every song you played lately or liked, as an art grid.
struct YourMusicLibrary: View {
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    var query: String
    private var mine: MyMusic { .shared }

    private var items: [MusicItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return mine.all }
        return mine.all.filter { "\($0.name) \($0.artistLine) \($0.albumName ?? "")".lowercased().contains(q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                if !music.isAnyConnected {
                    TeachingEmptyState(symbol: "music.note.house", title: "Connect your music",
                                       message: "Connect Spotify or Apple Music to see what you've played and liked, and credit the friends who put you on.") {
                        Button { router.showConnect = true } label: { ActionLabel("Connect", symbol: "link") }
                            .buttonStyle(.inline)
                    }
                } else if case .failed(let message) = mine.state, mine.isEmpty {
                    LoadProblem(message: message) { Task { await mine.load(music, force: true) } }
                } else if mine.isEmpty {
                    LoadingStrip()
                } else {
                    Text("\(items.count) songs · tap one to credit the friend who put you on")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 170), spacing: Theme.Space.m, alignment: .top)],
                              alignment: .leading, spacing: Theme.Space.l) {
                        ForEach(items, id: \.id) { item in
                            YourMusicTile(item: item, size: 140, lovedByDefault: mine.liked.contains { $0.isSameItem(as: item) })
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, Theme.Space.m)
        }
        .refreshable { await mine.load(music, force: true) }
        .task(id: music.connectedServices) { await mine.load(music) }
    }
}
