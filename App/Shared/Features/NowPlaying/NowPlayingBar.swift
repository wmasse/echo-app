import SwiftUI
import SFCore
import SFDesign

/// The iPhone tab bar accessory (Liquid Glass): what's playing and who put you on to it.
/// If nobody's credited yet, it asks — "Who put you on?" — and one tap opens Add Music with the song.
struct NowPlayingBar: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    private var isInline: Bool { placement == .inline }
    /// In the tab bar accessory (vs. a sidebar inset on iPad/Mac, where an idle bar just disappears).
    private var inAccessory: Bool { placement != nil }
    #else
    private var isInline: Bool { false }
    private var inAccessory: Bool { false }
    #endif

    /// Whether there's anything to show. The shell can pass this to `tabViewBottomAccessory(isEnabled:)`.
    @MainActor static func isActive(_ music: MusicHub) -> Bool { music.previewing != nil || music.nowPlaying != nil }

    private var state: PlayingState? { PlayingState(music: music) }

    var body: some View {
        Group {
            if let state {
                bar(state)
                    .id(state.item.id)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            } else if inAccessory {
                idle.transition(.opacity)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.smooth, value: state?.item.id)
    }

    // MARK: Playing

    private func bar(_ state: PlayingState) -> some View {
        let pick = library.pick(matching: state.item)
        let friends = pick.map { library.friends($0.friendIDs) } ?? []
        return HStack(spacing: isInline ? Theme.Space.xs : Theme.Space.s) {
            Button { openCredit(pick: pick, item: state.item) } label: {
                HStack(spacing: isInline ? Theme.Space.xs : Theme.Space.s) {
                    ArtworkView(state.item, size: isInline ? 26 : 34, radius: isInline ? 6 : 8)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(state.item.name)
                            .font(isInline ? Theme.Typography.meta.weight(.semibold) : Theme.Typography.meta.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        if !isInline {
                            creditLine(friends: friends, item: state.item, isPreview: state.isPreview)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressSinkStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText(state, friends: friends))
            .accessibilityHint(friends.isEmpty ? "Credits a friend for this song" : "Opens \(friends[0].firstName)’s profile")

            if isInline, friends.isEmpty {
                // The ask still fits when the bar is squeezed beside the tab bar.
                Button { credit(state.item) } label: {
                    Image(systemName: "person.crop.circle.badge.plus")
                }
                .buttonStyle(.inline)
                .accessibilityLabel("Who put you on?")
            } else if isInline, let f = friends.first {
                FriendAvatar(f, size: 20).accessibilityHidden(true)
            }

            transport(state)
        }
        .padding(.leading, isInline ? Theme.Space.xs : Theme.Space.s)
        .padding(.trailing, Theme.Space.xxs)
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private func creditLine(friends: [Friend], item: MusicItem, isPreview: Bool) -> some View {
        if let first = friends.first {
            HStack(spacing: 4) {
                FriendAvatar(first, size: 14)
                Text("from \(friends.map(\.firstName).formatted(.list(type: .and)))")
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            .font(Theme.Typography.caption)
        } else {
            HStack(spacing: 4) {
                if isPreview {
                    Text("Preview ·").foregroundStyle(Theme.inkSecondary)
                }
                Text("Who put you on?")
                    .foregroundStyle(Theme.accent)
            }
            .font(Theme.Typography.caption.weight(.semibold))
            .lineLimit(1)
        }
    }

    private func transport(_ state: PlayingState) -> some View {
        Button {
            Haptics.tap()
            Task { await toggle(state) }
        } label: {
            Image(systemName: state.isPreview ? "stop.fill" : (state.isPlaying ? "pause.fill" : "play.fill"))
                .font(.system(size: isInline ? 15 : 17, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressSinkStyle())
        .accessibilityLabel(state.isPreview ? "Stop preview" : (state.isPlaying ? "Pause" : "Play"))
    }

    // MARK: Idle

    /// Shown only if the shell keeps the accessory up with nothing playing: a quiet way into Echo.
    private var idle: some View {
        Button {
            router.mixRequest = MixRequest()
        } label: {
            HStack(spacing: Theme.Space.xs) {
                EchoRings(color: Theme.inkTertiary, isAnimating: false, rings: 3).frame(width: 24, height: 24)
                Text("Nothing playing")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.inkSecondary)
                if !isInline {
                    Spacer(minLength: Theme.Space.xs)
                    Text("Make a mix").font(Theme.Typography.meta.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, Theme.Space.s)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressSinkStyle())
        .accessibilityLabel("Nothing playing. Make a mix")
    }

    // MARK: Actions

    private func openCredit(pick: Pick?, item: MusicItem) {
        Haptics.tap()
        if let id = pick?.friendIDs.first {
            router.open(.friend(id))
        } else {
            credit(item)
        }
    }

    private func credit(_ item: MusicItem) {
        Haptics.tap()
        router.addMusic(tab: .nowPlaying, items: [item])
    }

    private func toggle(_ state: PlayingState) async {
        if state.isPreview {
            await music.stopPreview()
        } else if state.isPlaying {
            await music.backend.pause()
            await music.refreshNowPlaying()
        } else {
            do { try await music.play([state.item]) } catch { router.show(error: error, title: "Couldn’t play that") }
            await music.refreshNowPlaying()
        }
    }

    private func accessibilityText(_ state: PlayingState, friends: [Friend]) -> String {
        let base = "\(state.isPreview ? "Previewing" : (state.isPlaying ? "Now playing" : "Paused")): \(state.item.name) by \(state.item.artistLine)"
        return friends.isEmpty ? base : base + ", from \(friends.map(\.firstName).formatted(.list(type: .and)))"
    }
}

/// What the bar and the menu bar panel show: an in-app preview wins over the service's now playing.
struct PlayingState: Equatable {
    var item: MusicItem
    var isPlaying: Bool
    var isPreview: Bool
    var progressMs: Int?

    @MainActor init?(music: MusicHub) {
        if let p = music.previewing {
            self.init(item: p, isPlaying: true, isPreview: true, progressMs: nil)
        } else if let np = music.nowPlaying {
            self.init(item: np.item, isPlaying: np.isPlaying, isPreview: false, progressMs: np.progressMs)
        } else {
            return nil
        }
    }

    init(item: MusicItem, isPlaying: Bool, isPreview: Bool, progressMs: Int?) {
        self.item = item; self.isPlaying = isPlaying; self.isPreview = isPreview; self.progressMs = progressMs
    }
}

#if os(iOS)
#Preview("Now playing bar") {
    let s = AppServices.preview()
    return TabView {
        Tab("Home", systemImage: "house") { Text("Home") }
        Tab("Mixes", systemImage: "dot.radiowaves.left.and.right") { Text("Mixes") }
    }
    .tabViewBottomAccessory { NowPlayingBar() }
    .task { await s.music.refreshNowPlaying() }
    .withServices(s)
}
#endif
