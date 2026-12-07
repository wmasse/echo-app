import SwiftUI
import SFCore
import SFDesign
#if os(macOS)
import AppKit
#endif

/// The Mac menu bar window: what's playing and who to thank for it (one click), what's up next,
/// and a way into Echo. Compact, ~340pt wide, on the menu bar's own glass.
struct MenuBarPanel: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var justCredited: UUID?

    private var state: PlayingState? { PlayingState(music: music) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            nowPlaying
            Divider().opacity(0.5)
            upNext
            Divider().opacity(0.5)
            footer
        }
        .padding(Theme.Space.m)
        .frame(width: 340)
        .task { await music.refreshNowPlaying() }
    }

    // MARK: Now playing

    @ViewBuilder private var nowPlaying: some View {
        if let state {
            let pick = library.pick(matching: state.item)
            let friends = pick.map { library.friends($0.friendIDs) } ?? []
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(spacing: Theme.Space.s) {
                    ArtworkView(state.item, size: 56, glow: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.isPreview ? "PREVIEW" : (state.isPlaying ? "NOW PLAYING" : "PAUSED"))
                            .font(Theme.Typography.eyebrow).tracking(0.5)
                            .foregroundStyle(Theme.inkTertiary)
                        Text(state.item.name).font(Theme.Typography.headline).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(state.item.artistLine).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)

                if friends.isEmpty {
                    creditRow(state.item)
                } else {
                    creditedLine(friends, pick: pick)
                }

                Button {
                    open { router.mixRequest = MixRequest(seeds: [state.item]) }
                } label: {
                    Label("Make a mix from this song", systemImage: "dot.radiowaves.left.and.right")
                }
                .buttonStyle(.inline)
                .padding(.leading, -10)
            }
        } else {
            HStack(spacing: Theme.Space.s) {
                EchoRings(color: Theme.inkTertiary, isAnimating: false, rings: 3).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nothing playing").font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                    Text("Play something in \(music.activeService?.displayName ?? "Spotify or Music") and you can credit whoever put you on to it.")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func creditedLine(_ friends: [Friend], pick: Pick?) -> some View {
        Button {
            if let pick { open { router.open(.pick(pick.id)) } }
            else if let id = friends.first?.id { open { router.open(.friend(id)) } }
        } label: {
            HStack(spacing: Theme.Space.xs) {
                AvatarStack(friends, size: 22)
                Text("from \(friends.map(\.firstName).formatted(.list(type: .and)))")
                    .font(Theme.Typography.meta.weight(.medium))
                    .foregroundStyle(Theme.ink)
                if let note = pick?.theirNote, !note.isEmpty {
                    Text("“\(note)”").font(Theme.Typography.quote).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(TactileStyle(radius: 10))
        .accessibilityHint("Opens the pick")
    }

    /// One click credits a friend: their faces in a row, then "someone new".
    private func creditRow(_ item: MusicItem) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text("Who put you on?")
                .font(Theme.Typography.meta.weight(.semibold))
                .foregroundStyle(Theme.ink)
            HStack(spacing: Theme.Space.xxs) {
                ForEach(library.sortedFriends.prefix(6)) { f in
                    Button { credit(item, to: f) } label: {
                        FriendAvatar(f, size: 30, ring: justCredited == f.id)
                            .scaleEffect(justCredited == f.id ? 1.1 : 1)
                            .frame(width: 40, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressSinkStyle())
                    .help("Credit \(f.name)")
                    .accessibilityLabel("Credit \(f.name)")
                }
                Button {
                    open { router.friendEdit = FriendEditRequest(thenCredit: [item]) }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 30, height: 30)
                        .background(Circle().strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressSinkStyle())
                .help("Someone new")
                .accessibilityLabel("Credit someone new")
            }
        }
    }

    // MARK: Up next

    private var upNext: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            HStack(alignment: .firstTextBaseline) {
                Text("Up next").font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                Spacer()
                if library.upNext.count > 5 {
                    Button { open { router.open(.home) } } label: { Text("All \(library.upNext.count)") }
                        .buttonStyle(.inline)
                }
            }
            if library.upNext.isEmpty {
                Text("You’re all caught up. New picks from friends land here.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                    .padding(.vertical, Theme.Space.xxs)
            } else {
                ForEach(library.upNext.prefix(5)) { pick in
                    upNextRow(pick)
                        .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
                }
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.smooth, value: library.upNext.map(\.id))
    }

    private func upNextRow(_ pick: Pick) -> some View {
        let friends = library.friends(pick.friendIDs)
        return HStack(spacing: Theme.Space.xs) {
            Button { music.play([pick.item], router: router) } label: {
                HStack(spacing: Theme.Space.xs) {
                    ArtworkView(pick.item, size: 34)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(pick.item.name).font(Theme.Typography.meta.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        HStack(spacing: 3) {
                            if let f = friends.first { FriendAvatar(f, size: 12) }
                            Text("\(pick.item.primaryArtist) · \(friends.first?.firstName ?? "")")
                                .lineLimit(1)
                        }
                        .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactileStyle(radius: 10))
            .contextMenu {
                Button { music.play([pick.item], router: router) } label: { Label("Play", systemImage: "play") }
                Button { open { router.open(.pick(pick.id)) } } label: { Label("Open Pick", systemImage: "arrow.up.forward.app") }
            }
            .accessibilityAction(named: "Open pick") { open { router.open(.pick(pick.id)) } }
            .accessibilityLabel("Play \(pick.item.name) by \(pick.item.artistLine), from \(friends.map(\.firstName).joined(separator: " and "))")

            GlyphToggle("Heard it", symbol: "checkmark.circle", isOn: pick.reaction == .heard, tint: Theme.positive) {
                react(.heard, pick)
            }
            .frame(width: 32)
            GlyphToggle("Loved it", symbol: "heart", isOn: pick.reaction == .loved, tint: Theme.loved) {
                react(.loved, pick)
            }
            .frame(width: 32)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Button { open {} } label: { Label("Open Echo", systemImage: "macwindow") }
                .buttonStyle(.inline)
                .padding(.leading, -10)
                .keyboardShortcut("o")
            Spacer()
            #if os(macOS)
            Button { NSApp.terminate(nil) } label: { Text("Quit") }
                .buttonStyle(.inline(Theme.inkSecondary))
                .keyboardShortcut("q")
            #endif
        }
    }

    // MARK: Actions

    private func open(_ then: @escaping () -> Void) {
        openWindow(id: "main")
        #if os(macOS)
        NSApp.activate(ignoringOtherApps: true)
        #endif
        then()
    }

    private func credit(_ item: MusicItem, to friend: Friend) {
        library.add(item, from: [friend.id], source: .nowPlaying)
        Haptics.success()
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.delight) { justCredited = friend.id }
        router.show("Credited \(friend.firstName) for “\(item.name)”", symbol: "person.crop.circle.badge.checkmark")
    }

    private func react(_ reaction: Reaction, _ pick: Pick) {
        let previous = pick.reaction
        let next: Reaction = pick.reaction == reaction ? .unheard : reaction
        withAnimation(Theme.Motion.delight) { library.setReaction(next, for: pick.id) }
        if next != .unheard {
            router.show("\(reaction == .loved ? "Loved" : "Heard") “\(pick.item.name)”", symbol: reaction.symbol, actionTitle: "Undo") { [library] in
                library.setReaction(previous, for: pick.id)
            }
        }
    }
}

#Preview("Menu bar panel") {
    let s = AppServices.preview()
    return MenuBarPanel().withServices(s)
}
