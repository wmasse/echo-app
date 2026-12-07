import SwiftUI
import SFCore
import SFDesign

/// Echo's home: one big way in ("Make a mix"), a few one-tap starts, then everything you've made.
struct MixesHomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if os(iOS)
    private let columns = [GridItem(.flexible(), spacing: Theme.Space.m, alignment: .top),
                           GridItem(.flexible(), spacing: Theme.Space.m, alignment: .top)]
    #else
    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 240), spacing: Theme.Space.l, alignment: .top)]
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                hero
                quickStarts
                if library.mixes.isEmpty {
                    emptyState
                } else {
                    ForEach(MixGroup.allCases) { group in
                        let mixes = library.mixes.filter { MixGroup($0.purpose) == group }.sorted { $0.updatedAt > $1.updatedAt }
                        if !mixes.isEmpty { section(group, mixes: mixes) }
                    }
                }
            }
            .padding(.vertical, Theme.Space.m)
        }
        .pageBackground()
        .navigationTitle("Mixes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { router.mixRequest = MixRequest() } label: { Label("New Mix", systemImage: "plus") }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        }
    }

    // MARK: Hero (art-forward: a wall of your friends' picks, the Echo rings, white type on a scrim)

    private var heroArt: [MusicItem] {
        var seen = Set<URL>()
        let pool = (library.mixes.flatMap { $0.tracks.map(\.item) } + library.loved.map(\.item) + library.picks.map(\.item))
        return pool.filter { item in item.artworkURL.map { seen.insert($0).inserted } ?? false }.prefix(6).map { $0 }
    }

    private var hero: some View {
        let art = heroArt
        return Button {
            Haptics.tap()
            router.mixRequest = MixRequest()
        } label: {
            ZStack(alignment: .bottomLeading) {
                heroWall(art)
                HeroScrim()
                EchoRings(color: .white, isAnimating: !reduceMotion, rings: 4)
                    .frame(width: 120, height: 120)
                    .opacity(0.9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(Theme.Space.m)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text("Make a mix")
                        .font(.system(size: 36, weight: .heavy))
                        .tracking(-1)
                        .foregroundStyle(.white)
                    Text("From a song or two, for a friend, or a blend of you both.")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 4) {
                        Text("Open the studio")
                        Image(systemName: "arrow.right")
                    }
                    .font(Theme.Typography.meta.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, Theme.Space.s)
                    .frame(height: 36)
                    .glassEffect(.regular, in: Capsule())
                    .environment(\.colorScheme, .dark)
                    .padding(.top, Theme.Space.xs)
                }
                .padding(Theme.Space.l)
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.tactile)
        .padding(.horizontal, Theme.Space.page)
        .accessibilityLabel("Make a mix")
        .accessibilityHint("From a song or two, for a friend, or a blend of you both")
    }

    /// Up to six covers in a loose wall; with none, the Echo colour field.
    private func heroWall(_ art: [MusicItem]) -> some View {
        GeometryReader { geo in
            if art.count >= 3 {
                let cols = art.count >= 6 ? 3 : (art.count >= 4 ? 2 : art.count)
                let rows = art.count >= 4 ? 2 : 1
                let items = Array(art.prefix(cols * rows))
                let w = geo.size.width / CGFloat(cols), h = geo.size.height / CGFloat(rows)
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { r in
                        HStack(spacing: 0) {
                            ForEach(0..<cols, id: \.self) { c in
                                HeroArt(items: [items[r * cols + c]], fallback: Theme.accent).frame(width: w, height: h)
                            }
                        }
                    }
                }
            } else {
                HeroArt(items: Array(art.prefix(1)), fallback: Theme.accent)
            }
        }
    }

    // MARK: Quick starts

    private struct QuickStart: Identifiable {
        enum Art { case item(MusicItem), mosaic([MusicItem]), friend(Friend), blend(Friend) }
        let id: String
        let title: String
        let detail: String
        let art: Art
        let request: MixRequest
    }

    private var starts: [QuickStart] {
        var out: [QuickStart] = []
        if let item = music.previewing ?? music.nowPlaying?.item, item.kind == .track {
            out.append(.init(id: "now", title: "From what’s playing", detail: item.name, art: .item(item),
                             request: MixRequest(seeds: [item])))
        }
        let loved = library.loved.map(\.item).filter { $0.kind == .track }
        if !loved.isEmpty {
            out.append(.init(id: "loved", title: "Loved picks", detail: "\(loved.count) songs friends got right",
                             art: .mosaic(Array(loved.prefix(4))), request: MixRequest(seeds: Array(loved.prefix(5)))))
        }
        for f in library.sortedFriends.filter(\.isPinned).prefix(4) {
            out.append(.init(id: "for-\(f.id)", title: "For \(f.firstName)", detail: "From what they love",
                             art: .friend(f), request: MixRequest(purpose: .forFriend(f.id))))
        }
        if let top = topFriend {
            out.append(.init(id: "blend-\(top.id)", title: "Blend with \(top.firstName)", detail: "Your taste and theirs",
                             art: .blend(top), request: MixRequest(purpose: .blend([top.id]))))
        }
        return out
    }

    /// The friend whose picks land best (then most picks).
    private var topFriend: Friend? {
        library.allStats
            .filter { $0.total > 0 }
            .max { ($0.hitRate ?? 0, $0.total) < ($1.hitRate ?? 0, $1.total) }?
            .friend
    }

    @ViewBuilder private var quickStarts: some View {
        let starts = starts
        if !starts.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Quick starts").padding(.horizontal, Theme.Space.page)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Theme.Space.m) {
                        ForEach(starts) { start in
                            Button {
                                Haptics.tap()
                                router.mixRequest = start.request
                            } label: { quickTile(start) }
                            .buttonStyle(.tactile)
                            .accessibilityLabel("\(start.title). \(start.detail)")
                        }
                    }
                    .padding(.horizontal, Theme.Space.page)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    private func quickTile(_ start: QuickStart) -> some View {
        let side: CGFloat = 132
        return VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Group {
                switch start.art {
                case .item(let item):
                    ArtworkView(item, size: side, glow: true)
                case .mosaic(let items):
                    MixCover(mix: Mix(title: "", tracks: items.map { MixTrack(item: $0, source: .friendPick, echoScore: 100) }), size: side)
                case .friend(let f):
                    friendArt(f, side: side) { FriendAvatar(f, size: 64) }
                case .blend(let f):
                    friendArt(f, side: side) {
                        HStack(spacing: -14) {
                            FriendAvatar(me, size: 56).overlay(Circle().strokeBorder(Theme.ground, lineWidth: 2))
                            FriendAvatar(f, size: 56).overlay(Circle().strokeBorder(Theme.ground, lineWidth: 2))
                        }
                    }
                }
            }
            .frame(width: side, height: side)
            Text(start.title)
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(start.detail)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: side, alignment: .leading)
    }

    private func friendArt<Content: View>(_ f: Friend, side: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.artLarge, style: .continuous)
                .fill(f.color.opacity(0.2))
            EchoRings(color: f.color, isAnimating: false, rings: 4).padding(6).opacity(0.55)
            content()
        }
    }

    /// You, drawn the same way as a friend so blends read as two people.
    private var me: Friend {
        Friend(name: library.profile.displayName.isEmpty ? "You" : library.profile.displayName,
               emoji: library.profile.emoji, colorIndex: library.profile.colorIndex)
    }

    // MARK: Grid

    private func section(_ group: MixGroup, mixes: [Mix]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionHeader(group.rawValue, subtitle: mixes.count == 1 ? "1 mix" : "\(mixes.count) mixes")
            LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Space.xl) {
                ForEach(mixes) { mix in
                    NavigationLink(value: Destination.mix(mix.id)) {
                        MixTile(mix: mix)
                    }
                    .buttonStyle(.tactile)
                    .contextMenu {
                        Button { music.play(mix.tracks.map(\.item), router: router) } label: { Label("Play", systemImage: "play") }
                        Button { router.mixRequest = MixRequest(purpose: mix.purpose, seeds: mix.seeds) } label: {
                            Label("New Mix Like This…", systemImage: "dial.medium")
                        }
                        Divider()
                        Button(role: .destructive) {
                            let backup = mix
                            withAnimation(Theme.Motion.smooth) { library.deleteMix(mix.id) }
                            router.show("Deleted “\(mix.title)”", symbol: "trash", actionTitle: "Undo") { [library] in
                                library.upsertMix(backup)
                            }
                        } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.Space.page)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text("Nothing here yet")
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.ink)
            Text("Pick a song you can’t stop playing. Echo finds what sounds like it, from your library and beyond, and mixes in what your friends put you on to.")
                .font(Theme.Typography.quote)
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Space.page)
    }
}

#Preview("Mixes") {
    let s = AppServices.preview()
    return NavigationStack { MixesHomeView() }.withServices(s)
}
