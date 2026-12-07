import SwiftUI
import SFCore
import SFDesign

/// Everyone whose taste you keep: pinned first, each with their latest picks and how often they land.
struct FriendsHomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var query = ""
    @State private var showInvite = false

    private var filtered: [Friend] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return library.sortedFriends }
        return library.sortedFriends.filter { f in
            f.name.localizedCaseInsensitiveContains(q)
                || f.tasteTags.contains { $0.localizedCaseInsensitiveContains(q) }
                || f.notes.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                topActions
                if library.friends.isEmpty {
                    emptyState
                } else if filtered.isEmpty {
                    TeachingEmptyState(symbol: "magnifyingglass", title: "No one matches “\(query)”",
                                       message: "Search looks at names, taste words and notes.") {
                        Button { router.friendEdit = FriendEditRequest(friend: Friend(name: query)) } label: {
                            ActionLabel("Add “\(query)”", symbol: "person.badge.plus")
                        }
                        .buttonStyle(.inline)
                    }
                } else {
                    let pinned = filtered.filter(\.isPinned)
                    let rest = filtered.filter { !$0.isPinned }
                    if !pinned.isEmpty {
                        PageSection("Pinned") { grid(pinned) }
                    }
                    if !rest.isEmpty {
                        PageSection(pinned.isEmpty ? "Everyone" : "Everyone else", subtitle: pinned.isEmpty ? "\(rest.count) friend\(rest.count == 1 ? "" : "s")" : nil) {
                            grid(rest)
                        }
                    }
                }
            }
            .padding(.top, Theme.Space.xs)
            .padding(.bottom, Theme.Space.xxxl)
            .readableColumn(sizeClass == .regular ? 1040 : 760)
        }
        .pageBackground()
        .navigationTitle("Friends")
        .searchable(text: $query, prompt: "Friends, taste, notes")
        #if os(macOS)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { router.friendEdit = FriendEditRequest() } label: { Label("Add Friend", systemImage: "person.badge.plus") }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        }
        #endif
        .sheet(isPresented: $showInvite) { InviteSheet() }
        .pickDetailHost()
    }

    private var topActions: some View {
        HStack(spacing: 0) {
            Button { router.friendEdit = FriendEditRequest() } label: { ActionLabel("Add a friend", symbol: "person.badge.plus") }
            Button { showInvite = true } label: { ActionLabel("Invite", symbol: "envelope") }
            Spacer(minLength: 0)
        }
        .buttonStyle(.inline)
        .padding(.leading, -10)
    }

    private func grid(_ friends: [Friend]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: Theme.Space.xl, alignment: .top)], alignment: .leading, spacing: Theme.Space.l) {
            ForEach(friends) { FriendCard(friend: $0) }
        }
    }

    private var emptyState: some View {
        TeachingEmptyState(
            symbol: "person.2",
            title: "Who puts you on to music?",
            message: "Add the people whose taste you trust. Start with whoever sent you a song this week, and every pick will remember it came from them."
        ) {
            Button { router.friendEdit = FriendEditRequest() } label: { ActionLabel("Add a friend", symbol: "person.badge.plus") }
                .buttonStyle(.inline)
            Button { showInvite = true } label: { ActionLabel("Invite one", symbol: "envelope") }
                .buttonStyle(.inline)
        }
        .padding(.top, Theme.Space.xxl)
    }
}

// MARK: - A friend at a glance

struct FriendCard: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    let friend: Friend

    var body: some View {
        let stats = library.stats(for: friend)
        let latest = library.picks(from: friend.id).sorted { $0.addedAt > $1.addedAt }
        let live = library.activity(for: friend.id).first.flatMap { $0.isLive() ? $0 : nil }

        DestinationLink(destination: .friend(friend.id), radius: 18) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(spacing: Theme.Space.s) {
                    FriendAvatar(friend, size: 56)
                        .overlay(alignment: .bottomTrailing) {
                            if live != nil {
                                LiveDot(size: 10).padding(2).background(Theme.ground, in: Circle())
                            }
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(friend.name)
                                .font(Theme.Typography.headline)
                                .foregroundStyle(Theme.ink)
                                .lineLimit(1)
                            if friend.isPinned {
                                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Theme.inkTertiary)
                            }
                        }
                        Text(line(stats, live: live))
                            .font(Theme.Typography.meta)
                            .foregroundStyle(live != nil ? Theme.positive : Theme.inkSecondary)
                            .lineLimit(1)
                        if !friend.tasteTags.isEmpty {
                            Text(friend.tasteTags.prefix(3).joined(separator: " · "))
                                .font(Theme.Typography.caption)
                                .foregroundStyle(Theme.inkTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: Theme.Space.xs)
                    HitRateGlyph(hitRate: stats.hitRate, color: friend.color)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.inkTertiary)
                }
                if !latest.isEmpty {
                    // Their latest picks as a row of art; the dot says new or loved.
                    let overflow = latest.count > 5
                    HStack(spacing: 8) {
                        ForEach(latest.prefix(overflow ? 4 : 5)) { p in
                            ArtTileImage(item: p.item)
                                .overlay(alignment: .topTrailing) {
                                    if let dot = p.statusDotColor { StatusDot(color: dot, size: 8).padding(4) }
                                }
                                .frame(maxWidth: .infinity)
                        }
                        if overflow {
                            Text("+\(latest.count - 4)")
                                .font(Theme.Typography.meta.weight(.semibold))
                                .foregroundStyle(Theme.inkSecondary)
                                .frame(maxWidth: .infinity)
                                .aspectRatio(1, contentMode: .fit)
                                .background(Theme.hairline, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else {
                            ForEach(0..<(5 - latest.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                    .frame(maxWidth: 420, alignment: .leading)
                }
            }
            .padding(.vertical, Theme.Space.xxs)
            .contentShape(Rectangle())
        }
        .contextMenu {
            Button { router.addMusic(friendIDs: [friend.id]) } label: { Label("Add a Pick From \(friend.firstName)", systemImage: "plus") }
            Button { router.mixRequest = MixRequest(purpose: .forFriend(friend.id)) } label: { Label("Make \(friend.firstName) a Mix", systemImage: "gift") }
            Button { router.mixRequest = MixRequest(purpose: .fromFriend(friend.id)) } label: { Label("\(friend.firstName) Radio", systemImage: "dot.radiowaves.left.and.right") }
            Divider()
            Button {
                var f = friend; f.isPinned.toggle()
                withAnimation(Theme.Motion.smooth) { library.updateFriend(f) }
            } label: { Label(friend.isPinned ? "Unpin" : "Pin", systemImage: friend.isPinned ? "pin.slash" : "pin") }
            Button { router.friendEdit = FriendEditRequest(friend: friend) } label: { Label("Edit", systemImage: "pencil") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(stats, live: live))
    }

    private func line(_ s: LibraryStore.FriendStats, live: FriendActivity?) -> String {
        if let live { return "Listening to \(live.item.name)" }
        guard s.total > 0 else { return "No picks yet" }
        var parts = ["\(s.total) pick\(s.total == 1 ? "" : "s")"]
        if s.unheard > 0 { parts.append("\(s.unheard) new") }
        if let last = s.lastPickAt { parts.append(When.ago(last)) }
        return parts.joined(separator: " · ")
    }

    private func accessibilityText(_ s: LibraryStore.FriendStats, live: FriendActivity?) -> String {
        var parts = [friend.name]
        if friend.isPinned { parts.append("pinned") }
        parts.append(line(s, live: live))
        if let h = s.hitRate { parts.append("hit rate \(Int((h * 100).rounded())) percent") }
        return parts.joined(separator: ", ")
    }
}

#Preview("Friends") {
    let s = AppServices.preview()
    return NavigationStack { FriendsHomeView() }
        .previewServices(s)
}

#Preview("Empty") {
    let s = AppServices.preview()
    s.library.replaceAll(with: LibraryFile())
    return NavigationStack { FriendsHomeView() }
        .previewServices(s)
}
