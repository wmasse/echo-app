import SwiftUI
import SFCore
import SFDesign

/// One search for everything: your friends, what they put you on to, and the whole catalog
/// (works with no account — Apple's public catalog answers when nothing is connected).
struct ShellSearchView: View {
    let query: String
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @State private var catalog: [MusicItem] = []
    @State private var searching = false
    @State private var catalogError: String?

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var friendHits: [Friend] {
        guard !trimmed.isEmpty else { return [] }
        return library.sortedFriends.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.tasteTags.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private var pickHits: [Pick] {
        guard !trimmed.isEmpty else { return [] }
        return library.picks
            .filter {
                $0.item.name.localizedCaseInsensitiveContains(trimmed)
                    || $0.item.artistLine.localizedCaseInsensitiveContains(trimmed)
                    || ($0.item.albumName ?? "").localizedCaseInsensitiveContains(trimmed)
                    || $0.note.localizedCaseInsensitiveContains(trimmed)
            }
            .sorted { $0.addedAt > $1.addedAt }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.xxl) {
                if trimmed.isEmpty {
                    emptyState
                } else {
                    if !friendHits.isEmpty { friendsSection }
                    if !pickHits.isEmpty { picksSection }
                    catalogSection
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, Theme.Space.l)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .pageBackground()
        .task(id: trimmed) { await searchCatalog() }
    }

    // MARK: Sections

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("Find anything")
                    .font(Theme.Typography.editorial)
                    .foregroundStyle(Theme.ink)
                Text("A friend, a song they sent you, or any song at all — search works even without a music account.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.inkSecondary)
            }
            if !library.friends.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text("FRIENDS").font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkTertiary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Theme.Space.m) {
                            ForEach(library.sortedFriends.prefix(12)) { f in
                                NavigationLink(value: Destination.friend(f.id)) {
                                    VStack(spacing: Theme.Space.xs) {
                                        FriendAvatar(f, size: 56)
                                        Text(f.firstName).font(Theme.Typography.caption).foregroundStyle(Theme.ink).lineLimit(1)
                                    }
                                    .frame(width: 68)
                                }
                                .buttonStyle(.tactile)
                            }
                        }
                        .padding(.vertical, Theme.Space.xs)
                    }
                    .scrollClipDisabled()
                }
            }
        }
        .padding(.top, Theme.Space.m)
    }

    private var friendsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("Friends")
            ForEach(friendHits.prefix(6)) { f in
                NavigationLink(value: Destination.friend(f.id)) {
                    HStack(spacing: Theme.Space.s) {
                        FriendAvatar(f, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                            let count = library.pickCount(from: f.id)
                            Text(count == 1 ? "1 pick" : "\(count) picks")
                                .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkTertiary)
                    }
                    .padding(.vertical, Theme.Space.xxs)
                }
                .buttonStyle(.tactile)
            }
        }
    }

    private var picksSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("From friends", subtitle: pickHits.count > 8 ? "\(pickHits.count) matches" : nil)
            ForEach(pickHits.prefix(8)) { pick in
                Button { openPick(pick) } label: {
                    SearchItemRow(item: pick.item) {
                        let names = library.friends(pick.friendIDs).map(\.firstName)
                        Text("from " + ListFormatter.localizedString(byJoining: names))
                    } trailing: {
                        AvatarStack(library.friends(pick.friendIDs), size: 22)
                    }
                }
                .buttonStyle(.tactile)
            }
        }
    }

    @ViewBuilder private var catalogSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader(catalogTitle) {
                if searching { ProgressView().controlSize(.small) }
            }
            if let catalogError {
                Text(catalogError).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            } else if catalog.isEmpty, !searching {
                Text("Nothing found for “\(trimmed)”.").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            }
            ForEach(catalog.prefix(20)) { item in
                Button {
                    if let pick = library.pick(matching: item) {
                        openPick(pick)
                    } else {
                        router.addMusic(items: [item])
                    }
                } label: {
                    SearchItemRow(item: item) {
                        Text(item.subtitle)
                    } trailing: {
                        if library.pick(matching: item) != nil {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.inkTertiary)
                                .accessibilityLabel("Already saved")
                        } else {
                            Image(systemName: "plus.circle").font(.system(size: 20, weight: .regular)).foregroundStyle(Theme.accent)
                                .accessibilityLabel("Add")
                        }
                    }
                }
                .buttonStyle(.tactile)
            }
        }
    }

    @Environment(ShellModel.self) private var shell
    private func openPick(_ pick: Pick) { shell.presentedPick = PickRoute(id: pick.id) }

    private var catalogTitle: String {
        if let s = music.activeService { return "On \(s.displayName)" }
        return "All music"
    }

    private func searchCatalog() async {
        guard !trimmed.isEmpty else { catalog = []; catalogError = nil; return }
        try? await Task.sleep(for: .milliseconds(280)) // debounce typing
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        do {
            let r = try await music.search(trimmed)
            guard !Task.isCancelled else { return }
            catalog = r.tracks + r.albums + r.artists + r.playlists
            catalogError = nil
        } catch {
            guard !Task.isCancelled else { return }
            catalog = []
            catalogError = "Couldn't search right now. Check your connection and try again."
        }
    }
}

/// Art, title, a line of context, and one trailing glyph.
private struct SearchItemRow<Subtitle: View, Trailing: View>: View {
    let item: MusicItem
    @ViewBuilder var subtitle: () -> Subtitle
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            ArtworkView(item, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(Theme.Typography.headline).foregroundStyle(Theme.ink).lineLimit(1)
                subtitle().font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            Spacer(minLength: Theme.Space.xs)
            trailing()
        }
        .padding(.vertical, Theme.Space.xxs)
        .contentShape(Rectangle())
    }
}
