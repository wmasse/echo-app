import SwiftUI
import SFCore
import SFDesign

/// Echo's home: one big way in ("Make a mix"), a few one-tap starts, then everything you've made.
struct MixesHomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = [GridItem(.adaptive(minimum: 156, maximum: 220), spacing: Theme.Space.m, alignment: .top)]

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

    // MARK: Hero

    private var hero: some View {
        Button {
            Haptics.tap()
            router.mixRequest = MixRequest()
        } label: {
            HStack(spacing: Theme.Space.l) {
                EchoRings(color: Theme.accent, isAnimating: !reduceMotion, rings: 4)
                    .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text("Make a mix")
                        .font(.system(.title, design: .serif).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    Text("Start from a song or two, a friend, or both of you.")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 4) {
                        Text("Open the studio")
                        Image(systemName: "arrow.right")
                    }
                    .font(Theme.Typography.meta.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, Theme.Space.xs)
        }
        .buttonStyle(.tactile)
        .padding(.horizontal, Theme.Space.page)
        .accessibilityLabel("Make a mix")
        .accessibilityHint("Start from a song or two, a friend, or both of you")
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
            out.append(.init(id: "loved", title: "From your loved picks", detail: "\(loved.count) songs friends got right",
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
                .lineLimit(1)
            Text(start.detail)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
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
                        MixTile(mix: mix, side: 156)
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
