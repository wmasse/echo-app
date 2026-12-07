import SwiftUI
import SFCore
import SFDesign

// MARK: - Reaction mark (status, not a control)

/// How a pick landed, as a small glyph. Unheard picks show a dot in the friend's colour.
struct ReactionMark: View {
    let reaction: Reaction
    var newColor: Color = Theme.accent
    var body: some View {
        Group {
            if reaction == .unheard {
                Circle().fill(newColor).frame(width: 8, height: 8)
            } else {
                Image(systemName: reaction.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(reaction.tint)
            }
        }
        .frame(width: 20)
        .accessibilityLabel(reaction.label)
    }
}

// MARK: - Row

/// The content of a pick row: art, title, who and when, how it landed. No chrome.
struct PickRowContent: View {
    @Environment(LibraryStore.self) private var library
    let pick: Pick
    var showFriends = true
    var artSize: CGFloat = 52

    var body: some View {
        let friends = library.friends(pick.friendIDs)
        HStack(spacing: Theme.Space.s) {
            ArtworkView(pick.item, size: artSize)
            VStack(alignment: .leading, spacing: 3) {
                Text(pick.item.name)
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(pick.item.subtitle)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if showFriends, !friends.isEmpty {
                        AvatarStack(friends, size: 16)
                        Text(joinedNames(friends))
                            .lineLimit(1)
                        Text("·")
                    }
                    Text(When.ago(pick.addedAt))
                    if let rating = pick.rating {
                        Text("·")
                        Text("\(Image(systemName: "star.fill")) \(rating.formatted(.number.precision(.fractionLength(0...1))))")
                            .monospacedDigit()
                    }
                }
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.inkTertiary)
            }
            Spacer(minLength: Theme.Space.xs)
            ReactionMark(reaction: pick.reaction, newColor: friends.first?.color ?? Theme.accent)
        }
        .padding(.vertical, Theme.Space.xxs)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(friends))
    }

    private func accessibilityText(_ friends: [Friend]) -> String {
        var parts = [pick.item.name, pick.item.artistLine]
        if showFriends, !friends.isEmpty { parts.append("from \(joinedNames(friends, first: false))") }
        parts.append(pick.reaction.label)
        if let r = pick.rating { parts.append("rated \(r.formatted()) stars") }
        return parts.joined(separator: ", ")
    }
}

/// A tappable pick row that opens the detail page, with the full context menu.
struct PickRow: View {
    @Environment(\.openPick) private var openPick
    let pick: Pick
    var showFriends = true

    var body: some View {
        Button { openPick?(pick.id) } label: {
            PickRowContent(pick: pick, showFriends: showFriends)
        }
        .buttonStyle(TactileStyle(radius: 14))
        .contextMenu { PickMenuItems(pick: pick) }
        .accessibilityHint("Opens the song")
    }
}

// MARK: - Tile (horizontal strips)

struct PickTile: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.openPick) private var openPick
    let pick: Pick
    var size: CGFloat = 132
    var showFriend = true

    var body: some View {
        let friends = library.friends(pick.friendIDs)
        Button { openPick?(pick.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkView(pick.item, size: size)
                    .overlay(alignment: .topTrailing) {
                        if pick.reaction == .loved {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(Theme.loved, in: Circle())
                                .padding(6)
                        }
                    }
                Text(pick.item.name)
                    .font(Theme.Typography.meta.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if showFriend, !friends.isEmpty {
                    HStack(spacing: 5) {
                        AvatarStack(friends, size: 14)
                        Text(joinedNames(friends)).lineLimit(1)
                    }
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkSecondary)
                } else {
                    Text(pick.item.primaryArtist)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: size, alignment: .leading)
        }
        .buttonStyle(TactileStyle(radius: Theme.Radius.artLarge))
        .contextMenu { PickMenuItems(pick: pick) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(pick.item.name) by \(pick.item.artistLine)\(friends.isEmpty ? "" : ", from \(joinedNames(friends))")")
    }
}

/// A horizontal strip of tiles that bleeds to the page edge.
struct PickStrip: View {
    let picks: [Pick]
    var size: CGFloat = 132
    var showFriend = true
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Theme.Space.m) {
                ForEach(picks) { PickTile(pick: $0, size: size, showFriend: showFriend) }
            }
            .scrollTargetLayout()
        }
        .scrollClipDisabled()
        .scrollTargetBehavior(.viewAligned)
    }
}

// MARK: - Context menu

struct PickMenuItems: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    let pick: Pick

    var body: some View {
        let actions = PickActions(library: library, music: music, router: router)
        Section {
            ForEach(Reaction.choices.reversed(), id: \.self) { r in
                Button { actions.react(pick.reaction == r ? .unheard : r, to: pick.id, announce: true) } label: {
                    Label(pick.reaction == r ? "Undo “\(r.shortLabel)”" : r.label, systemImage: r.symbol)
                }
            }
        }
        Section {
            Button { actions.play(pick.item) } label: {
                Label(music.isAnyConnected ? "Play" : "Play Preview", systemImage: "play.fill")
            }
            Button { actions.open(pick.item) } label: { Label(actions.openTitle, systemImage: "arrow.up.forward.app") }
            Button { actions.send(pick.item) } label: { Label("Send to a Friend…", systemImage: "paperplane") }
            Button { actions.mix(from: [pick.item]) } label: { Label("Make a Mix From This", systemImage: "dot.radiowaves.left.and.right") }
            if let url = music.shareURL(for: pick.item) {
                ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
            }
        }
        Section {
            Button(role: .destructive) { actions.delete([pick.id]) } label: { Label("Remove", systemImage: "trash") }
        }
    }
}

// MARK: - Music item row (search results, activity)

/// A row for any music item (not yet a pick): art, title, subtitle, optional trailing content.
struct MusicItemRowContent<Trailing: View>: View {
    let item: MusicItem
    var artSize: CGFloat = 44
    var caption: String?
    @ViewBuilder var trailing: () -> Trailing

    init(item: MusicItem, artSize: CGFloat = 44, caption: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.item = item; self.artSize = artSize; self.caption = caption; self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            ArtworkView(item, size: artSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(caption ?? item.subtitle)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Theme.Space.xs)
            trailing()
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

extension MusicItemRowContent where Trailing == EmptyView {
    init(item: MusicItem, artSize: CGFloat = 44, caption: String? = nil) {
        self.init(item: item, artSize: artSize, caption: caption) { EmptyView() }
    }
}
