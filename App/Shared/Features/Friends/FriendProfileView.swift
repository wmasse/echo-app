import SwiftUI
import SFCore
import SFDesign

/// One friend, at the heart of the app: who they are, what they put you on to, what landed,
/// what they're playing, what you sent back, where your taste meets, and the mixes you share.
struct FriendProfileView: View {
    let friendID: UUID

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(EchoCenter.self) private var echo
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss

    @State private var reactionFilter: Reaction? = nil
    @State private var expanded: Set<String> = []
    @State private var syncing = false
    @State private var showSongPicker = false
    @State private var showInvite = false

    var body: some View {
        Group {
            if let friend = library.friend(friendID) {
                profile(friend)
            } else {
                ContentUnavailableView("Friend not found", systemImage: "person.crop.circle.badge.questionmark",
                                       description: Text("They may have been deleted."))
                    .pageBackground()
            }
        }
        .onChange(of: library.friend(friendID) == nil) { _, gone in
            if gone { dismiss() }
        }
    }

    // MARK: Page

    private func profile(_ friend: Friend) -> some View {
        let stats = library.stats(for: friend)
        let theirPicks = library.picks(from: friend.id).sorted { $0.addedAt > $1.addedAt }
        let summary = echo.summarize(library.tasteProfile(for: friend.id), picks: theirPicks)

        return ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                hero(friend, summary: summary)
                statsRow(stats)
                putYouOn(friend, picks: theirPicks)
                youLoved(friend, picks: theirPicks)
                listening(friend)
                sentThem(friend)
                inCommon(friend)
                mixes(friend)
                notes(friend)
            }
            .padding(.top, Theme.Space.m)
            .padding(.bottom, Theme.Space.xxxl)
            .readableColumn()
        }
        .background(AmbientBackground(friend.color, intensity: 0.42))
        .navigationTitle(friend.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { router.addMusic(friendIDs: [friend.id]) } label: { Label("Add a Pick From \(friend.firstName)", systemImage: "plus") }
                    Button { togglePin(friend) } label: { Label(friend.isPinned ? "Unpin" : "Pin", systemImage: friend.isPinned ? "pin.slash" : "pin") }
                    Button { router.friendEdit = FriendEditRequest(friend: friend) } label: { Label("Edit", systemImage: "pencil") }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .sheet(isPresented: $showSongPicker) {
            SongPickerSheet(title: "Send \(friend.firstName) a Song") { item in
                // Let the picker finish dismissing before the shell presents the send sheet.
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    router.sendRequest = SendRequest(item: item, friendIDs: [friend.id])
                }
            }
        }
        .sheet(isPresented: $showInvite) { InviteSheet() }
        .pickDetailHost()
    }

    // MARK: Hero

    @ViewBuilder
    private func hero(_ friend: Friend, summary: TasteSummary) -> some View {
        let wide = sizeClass == .regular
        let tags = Array(NSOrderedSet(array: friend.tasteTags + summary.tags).compactMap { $0 as? String }.prefix(6))
        let layout = wide ? AnyLayout(HStackLayout(alignment: .center, spacing: Theme.Space.xl)) : AnyLayout(VStackLayout(alignment: .center, spacing: Theme.Space.m))

        VStack(alignment: wide ? .leading : .center, spacing: Theme.Space.l) {
            layout {
                FriendAvatar(friend, size: wide ? 132 : 112, ring: true)
                    .padding(6)
                    .overlay(alignment: .bottomTrailing) {
                        if library.activity(for: friend.id).first?.isLive() == true {
                            LiveDot(size: 14)
                                .padding(3)
                                .background(Theme.ground, in: Circle())
                                .offset(x: -8, y: -8)
                        }
                    }
                VStack(alignment: wide ? .leading : .center, spacing: Theme.Space.xs) {
                    HStack(spacing: 6) {
                        Text(friend.name)
                            .font(Theme.Typography.display)
                            .foregroundStyle(Theme.ink)
                        if friend.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.inkTertiary)
                                .accessibilityLabel("Pinned")
                        }
                    }
                    .multilineTextAlignment(wide ? .leading : .center)
                    Text(subline(friend))
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.inkSecondary)
                    if !summary.headline.isEmpty {
                        Text(summary.headline)
                            .font(Theme.Typography.editorial)
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(wide ? .leading : .center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Theme.Space.xxs)
                    }
                    if !tags.isEmpty {
                        FlowLayout(spacing: 6, lineSpacing: 6) {
                            ForEach(tags, id: \.self) { TagChip(text: $0) }
                        }
                        .fixedSize(horizontal: !wide, vertical: false)
                        .frame(maxWidth: wide ? .infinity : nil, alignment: wide ? .leading : .center)
                        .padding(.top, Theme.Space.xxs)
                    }
                }
                .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            headerActions(friend)
        }
    }

    private func subline(_ friend: Friend) -> String {
        var parts: [String] = []
        if let handle = friend.remoteHandle { parts.append("@\(handle)") }
        if let s = friend.preferredService { parts.append("Listens on \(s.displayName)") }
        parts.append("Friend since \(When.monthYear(friend.createdAt))")
        return parts.joined(separator: " · ")
    }

    private func headerActions(_ friend: Friend) -> some View {
        let wide = sizeClass == .regular
        return FlowLayout(spacing: 0, lineSpacing: 0) {
            Button { showSongPicker = true } label: { ActionLabel("Send a song", symbol: "paperplane") }
            Button { router.mixRequest = MixRequest(purpose: .forFriend(friend.id)) } label: { ActionLabel("Mix for \(friend.firstName)", symbol: "gift") }
            Button { router.mixRequest = MixRequest(purpose: .blend([friend.id])) } label: { ActionLabel("Blend", symbol: "circle.lefthalf.filled.righthalf.striped.horizontal") }
            Button { router.mixRequest = MixRequest(purpose: .fromFriend(friend.id)) } label: { ActionLabel("\(friend.firstName) radio", symbol: "dot.radiowaves.left.and.right") }
            Button { Task { await syncPlaylist(friend) } } label: {
                if syncing {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Syncing…") }
                } else {
                    ActionLabel(friend.playlistIDs.isEmpty ? "Playlist" : "Sync playlist", symbol: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(syncing)
            .help(friend.playlistSyncedAt.map { "Last synced \(When.ago($0))" } ?? "Keep a “Put on by \(friend.firstName)” playlist")
            Button { router.friendEdit = FriendEditRequest(friend: friend) } label: { ActionLabel("Edit", symbol: "pencil") }
        }
        .buttonStyle(.inline)
        .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
        .padding(.horizontal, wide ? -10 : 0)
    }

    // MARK: Stats

    private func statsRow(_ s: LibraryStore.FriendStats) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            StatItem(value: "\(s.total)", label: s.total == 1 ? "pick" : "picks")
            StatItem(value: s.hitRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", label: "hit rate")
            StatItem(value: s.averageRating.map { "\($0.formatted(.number.precision(.fractionLength(1))))★" } ?? "—", label: "avg rating")
            StatItem(value: s.lastPickAt.map { When.ago($0) } ?? "—", label: "last pick")
        }
        .padding(.vertical, Theme.Space.s)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    // MARK: Put you on

    @ViewBuilder
    private func putYouOn(_ friend: Friend, picks: [Pick]) -> some View {
        let filtered = picks.filter { reactionFilter == nil || $0.reaction == reactionFilter }
        let isOpen = expanded.contains("picks")
        PageSection("Put you on", subtitle: picks.isEmpty ? nil : "\(picks.count) pick\(picks.count == 1 ? "" : "s"), newest first") {
            Button { router.addMusic(friendIDs: [friend.id]) } label: { ActionLabel("Add", symbol: "plus") }
                .buttonStyle(.inline)
        } content: {
            if picks.isEmpty {
                TeachingEmptyState(
                    symbol: "music.note",
                    title: "Nothing from \(friend.firstName) yet",
                    message: "Next time they send you a song, add it here, or paste the whole group chat and we’ll find every link."
                ) {
                    Button { router.addMusic(friendIDs: [friend.id]) } label: { ActionLabel("Add a song", symbol: "plus") }
                        .buttonStyle(.inline)
                    Button { router.addRequest = AddRequest(friendIDs: [friend.id], tab: .links) } label: { ActionLabel("Paste links", symbol: "link") }
                        .buttonStyle(.inline)
                }
            } else {
                FilterChips(options: reactionOptions(picks), selection: $reactionFilter)
                if filtered.isEmpty {
                    Text("None \(reactionFilter.map { $0 == .unheard ? "waiting" : "marked “\($0.shortLabel.lowercased())”" } ?? "") yet.")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.inkSecondary)
                        .padding(.vertical, Theme.Space.xs)
                } else {
                    LazyVStack(spacing: Theme.Space.xs) {
                        ForEach(isOpen ? filtered : Array(filtered.prefix(5))) { pick in
                            PickRow(pick: pick, showFriends: pick.friendIDs.count > 1)
                        }
                    }
                    if filtered.count > 5 { SeeAllToggle(total: filtered.count, expanded: binding("picks")) }
                }
            }
        }
    }

    private func reactionOptions(_ picks: [Pick]) -> [(value: Reaction?, label: String)] {
        var options: [(value: Reaction?, label: String)] = [(value: nil, label: "All")]
        for r in [Reaction.unheard, .loved, .heard, .notForMe] {
            let n = picks.filter { $0.reaction == r }.count
            if n > 0 { options.append((value: r, label: "\(r.shortLabel) \(n)")) }
        }
        return options
    }

    // MARK: You loved

    @ViewBuilder
    private func youLoved(_ friend: Friend, picks: [Pick]) -> some View {
        let loved = picks.filter { $0.reaction == .loved }
            .sorted { ($0.rating ?? 0, $0.reactedAt ?? $0.addedAt) > ($1.rating ?? 0, $1.reactedAt ?? $1.addedAt) }
        if !picks.isEmpty {
            PageSection("You loved", subtitle: loved.isEmpty ? nil : "\(loved.count) of their picks landed") {
                if !loved.isEmpty {
                    Button { router.mixRequest = MixRequest(purpose: .seeds, seeds: Array(loved.prefix(5).map(\.item))) } label: {
                        ActionLabel("Mix these", symbol: "dot.radiowaves.left.and.right")
                    }
                    .buttonStyle(.inline)
                }
            } content: {
                if loved.isEmpty {
                    TeachingEmptyState(symbol: "heart", title: "No hits yet",
                                       message: "Heart the ones from \(friend.firstName) that land and they’ll live here, and shape the mixes you make together.")
                } else {
                    PickStrip(picks: loved, size: 120, showFriend: false)
                }
            }
        }
    }

    // MARK: Listening

    @ViewBuilder
    private func listening(_ friend: Friend) -> some View {
        let activity = library.activity(for: friend.id)
        let isOpen = expanded.contains("activity")
        PageSection("Listening", subtitle: friend.isLinked || !activity.isEmpty ? "What \(friend.firstName) has been playing" : nil) {
            if !friend.isLinked && activity.isEmpty {
                TeachingEmptyState(symbol: "waveform", title: "See what \(friend.firstName) is playing",
                                   message: "Invite them to Spotifriend. Once they accept, their listening shows up here and songs you send land right in their app.") {
                    Button { showInvite = true } label: { ActionLabel("Invite \(friend.firstName)", symbol: "envelope") }
                        .buttonStyle(.inline)
                }
            } else if activity.isEmpty {
                Text("Nothing lately.").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            } else {
                VStack(spacing: Theme.Space.xs) {
                    ForEach(isOpen ? activity : Array(activity.prefix(4))) { a in activityRow(a, friend: friend) }
                }
                if activity.count > 4 { SeeAllToggle(total: activity.count, expanded: binding("activity")) }
            }
        }
    }

    private func activityRow(_ a: FriendActivity, friend: Friend) -> some View {
        let actions = PickActions(library: library, music: music, router: router)
        let live = a.isLive()
        let existing = library.pick(matching: a.item)
        return Button { actions.togglePreview(a.item) } label: {
            MusicItemRowContent(item: a.item) {
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 6) {
                        if live { LiveDot() }
                        Text(live ? "Now" : a.kindLabel)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(live ? Theme.positive : Theme.inkSecondary)
                    }
                    if !live {
                        Text(When.ago(a.date)).font(Theme.Typography.caption).foregroundStyle(Theme.inkTertiary)
                    }
                }
                Image(systemName: actions.isPreviewing(a.item) ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(TactileStyle(radius: 12))
        .accessibilityLabel("\(a.item.name) by \(a.item.artistLine), \(live ? "listening now" : "\(a.kindLabel) \(When.ago(a.date))")")
        .accessibilityHint("Plays a preview")
        .contextMenu {
            if existing == nil {
                Button { library.add(a.item, from: [friend.id], source: .sharedToYou); Haptics.success(); router.show("Saved “\(a.item.name)” from \(friend.firstName)", symbol: "plus.circle.fill") } label: {
                    Label("Save as a Pick From \(friend.firstName)", systemImage: "plus")
                }
            }
            Button { actions.play(a.item) } label: { Label("Play", systemImage: "play.fill") }
            Button { actions.open(a.item) } label: { Label(actions.openTitle, systemImage: "arrow.up.forward.app") }
            Button { actions.mix(from: [a.item]) } label: { Label("Make a Mix From This", systemImage: "dot.radiowaves.left.and.right") }
        }
    }

    // MARK: You sent them

    @ViewBuilder
    private func sentThem(_ friend: Friend) -> some View {
        let sent = library.sent(to: friend.id).sorted { $0.sentAt > $1.sentAt }
        let isOpen = expanded.contains("sent")
        let landed = sent.filter { $0.theirReaction == .loved }.count
        PageSection("You sent them", subtitle: sent.isEmpty ? nil : "\(sent.count) sent\(landed > 0 ? " · \(landed) loved" : "")") {
            Button { showSongPicker = true } label: { ActionLabel("Send", symbol: "paperplane") }
                .buttonStyle(.inline)
        } content: {
            if sent.isEmpty {
                TeachingEmptyState(symbol: "paperplane", title: "Return the favour",
                                   message: "Send \(friend.firstName) something. It opens on \(friend.preferredService?.displayName ?? "Spotify or Apple Music"), and you’ll see how it landed.")
            } else {
                VStack(spacing: Theme.Space.xs) {
                    ForEach(isOpen ? sent : Array(sent.prefix(4))) { s in sentRow(s) }
                }
                if sent.count > 4 { SeeAllToggle(total: sent.count, expanded: binding("sent")) }
            }
        }
    }

    private func sentRow(_ s: SentPick) -> some View {
        let actions = PickActions(library: library, music: music, router: router)
        let caption = s.note.isEmpty ? "\(s.item.primaryArtist) · \(When.ago(s.sentAt))" : "“\(s.note)” · \(When.ago(s.sentAt))"
        return Button { actions.togglePreview(s.item) } label: {
            MusicItemRowContent(item: s.item, caption: caption) {
                if let r = s.theirReaction {
                    HStack(spacing: 4) {
                        Image(systemName: r.symbol).foregroundStyle(r.tint)
                        Text(r.shortLabel).foregroundStyle(Theme.inkSecondary)
                    }
                    .font(Theme.Typography.caption)
                } else {
                    Text("Sent").font(Theme.Typography.caption).foregroundStyle(Theme.inkTertiary)
                }
            }
        }
        .buttonStyle(TactileStyle(radius: 12))
        .accessibilityLabel("\(s.item.name) by \(s.item.artistLine), \(s.theirReaction.map { "they \($0.label.lowercased())" } ?? "no reaction yet")")
        .contextMenu {
            Button { actions.play(s.item) } label: { Label("Play", systemImage: "play.fill") }
            Button { actions.send(s.item) } label: { Label("Send to Someone Else…", systemImage: "paperplane") }
        }
    }

    // MARK: In common

    @ViewBuilder
    private func inCommon(_ friend: Friend) -> some View {
        let theirs = library.tasteProfile(for: friend.id)
        let mine = library.myTasteProfile()
        if theirs.items.isEmpty || mine.items.isEmpty {
            PageSection("In common") {
                TeachingEmptyState(symbol: "circle.circle", title: "Not enough to compare yet",
                                   message: "Love a few songs (from anyone) and add what \(friend.firstName) sends. We’ll show where your taste meets.")
            }
        } else {
            let match = echo.tasteMatch(mine, theirs)
            PageSection("In common") {
                Button { router.mixRequest = MixRequest(purpose: .blend([friend.id])) } label: { ActionLabel("Blend", symbol: "circle.lefthalf.filled") }
                    .buttonStyle(.inline)
            } content: {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    HStack(alignment: .center, spacing: Theme.Space.m) {
                        ZStack {
                            Circle().stroke(Theme.hairline, lineWidth: 6)
                            Circle().trim(from: 0, to: CGFloat(match.score) / 100)
                                .stroke(friend.color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(match.score)%").font(Theme.Typography.number(20)).foregroundStyle(Theme.ink)
                        }
                        .frame(width: 76, height: 76)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Taste match \(match.score) percent")
                        Text(match.summary)
                            .font(Theme.Typography.quote)
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !match.sharedArtists.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text("YOU BOTH PLAY").font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkTertiary)
                            FlowLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(match.sharedArtists.prefix(10), id: \.self) { TagChip(text: $0) }
                            }
                        }
                    }
                    if let bridge = match.bridgeSong {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text("THE SONG THAT BRINGS YOU TOGETHER").font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkTertiary)
                            bridgeRow(bridge)
                        }
                    }
                }
            }
        }
    }

    private func bridgeRow(_ item: MusicItem) -> some View {
        let actions = PickActions(library: library, music: music, router: router)
        return Button { actions.togglePreview(item) } label: {
            MusicItemRowContent(item: item, artSize: 56) {
                Image(systemName: actions.isPreviewing(item) ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 28)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(TactileStyle(radius: 12))
        .accessibilityLabel("Bridge song: \(item.name) by \(item.artistLine)")
        .accessibilityHint("Plays a preview")
    }

    // MARK: Mixes

    @ViewBuilder
    private func mixes(_ friend: Friend) -> some View {
        let list = library.mixes(involving: friend.id).sorted { $0.updatedAt > $1.updatedAt }
        PageSection("Mixes with \(friend.firstName)") {
            Button { router.mixRequest = MixRequest(purpose: .forFriend(friend.id)) } label: { ActionLabel("Make one", symbol: "plus") }
                .buttonStyle(.inline)
        } content: {
            if list.isEmpty {
                TeachingEmptyState(symbol: "dot.radiowaves.left.and.right", title: "No mixes yet",
                                   message: "Make \(friend.firstName) a mix from what they love, or blend your taste with theirs.")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Theme.Space.m) {
                        ForEach(list) { mix in MixTile(mix: mix) }
                    }
                }
                .scrollClipDisabled()
            }
        }
    }

    // MARK: Notes

    @ViewBuilder
    private func notes(_ friend: Friend) -> some View {
        PageSection("Notes") {
            Button { router.friendEdit = FriendEditRequest(friend: friend) } label: { ActionLabel(friend.notes.isEmpty ? "Add" : "Edit", symbol: "pencil") }
                .buttonStyle(.inline)
        } content: {
            if friend.notes.isEmpty {
                Text("How you know \(friend.firstName), what they’re into, the song that started it.")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.inkSecondary)
            } else {
                Text(friend.notes)
                    .font(Theme.Typography.quote)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    // MARK: Actions

    private func binding(_ key: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(key) }, set: { if $0 { expanded.insert(key) } else { expanded.remove(key) } })
    }

    private func togglePin(_ friend: Friend) {
        var f = friend
        f.isPinned.toggle()
        withAnimation(Theme.Motion.delight) { library.updateFriend(f) }
        Haptics.tap()
    }

    /// Keeps a "Put on by Maya" playlist on your service in step with their picks (minus the misses).
    private func syncPlaylist(_ friend: Friend) async {
        guard let service = music.activeService else {
            router.showConnect = true
            router.show("Connect Spotify or Apple Music to keep playlists", symbol: "music.note.list")
            return
        }
        let items = library.picks(from: friend.id)
            .filter { $0.reaction != .notForMe && $0.item.kind == .track }
            .sorted { $0.addedAt > $1.addedAt }
            .map(\.item)
        guard !items.isEmpty else {
            router.show("Add some songs from \(friend.firstName) first", symbol: "music.note")
            return
        }
        syncing = true
        defer { syncing = false }
        do {
            let ref = try await music.savePlaylist(
                existingID: friend.playlistIDs[service],
                name: "Put on by \(friend.firstName)",
                description: "Everything \(friend.name) put me on to. Kept in sync by Spotifriend.",
                items: items, on: service)
            library.setPlaylist(ref.id, service: ref.service, forFriend: friend.id)
            Haptics.success()
            router.show("“Put on by \(friend.firstName)” is up to date · \(items.count) songs", symbol: "music.note.list")
        } catch {
            router.show(error: error, title: "Couldn’t sync the playlist")
        }
    }
}

// MARK: - Mix tile

/// A mix as a 2×2 art mosaic with its title in serif. Opens the mix.
struct MixTile: View {
    let mix: Mix
    var size: CGFloat = 140

    var body: some View {
        DestinationLink(destination: .mix(mix.id), radius: Theme.Radius.artLarge) {
            VStack(alignment: .leading, spacing: 6) {
                mosaic
                Text(mix.title)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text("\(mix.tracks.count) songs · \(kind)")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            .frame(width: size, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(mix.title), \(kind), \(mix.tracks.count) songs")
    }

    private var kind: String {
        switch mix.purpose {
        case .seeds: "Mix"
        case .forFriend: "For them"
        case .fromFriend: "Radio"
        case .blend: "Blend"
        }
    }

    private var mosaic: some View {
        let items = Array((mix.tracks.map(\.item) + mix.seeds).prefix(4))
        let half = size / 2
        return Group {
            if items.count >= 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { ArtworkView(items[0], size: half, radius: 0); ArtworkView(items[1], size: half, radius: 0) }
                    GridRow { ArtworkView(items[2], size: half, radius: 0); ArtworkView(items[3], size: half, radius: 0) }
                }
            } else if let first = items.first {
                ArtworkView(first, size: size, radius: 0)
            } else {
                Theme.hairline.overlay { EchoRings(isAnimating: false).padding(30) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.artLarge, style: .continuous))
    }
}

#Preview("Maya") {
    let s = AppServices.preview()
    return NavigationStack { FriendProfileView(friendID: s.library.friends[0].id) }
        .previewServices(s)
}

#Preview("Sam, dark") {
    let s = AppServices.preview()
    return NavigationStack { FriendProfileView(friendID: s.library.friends[2].id) }
        .previewServices(s)
        .preferredColorScheme(.dark)
}
