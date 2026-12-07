import SwiftUI
import SFCore
import SFDesign

/// Home: what's waiting for you (the listening deck), who put you on to what's playing,
/// what's new from friends, and how the week went.
struct HomeView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var listening = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 44) {
                greeting
                if let np = music.nowPlaying { WhoPutYouOn(nowPlaying: np) }
                if library.friends.isEmpty {
                    YourMusicSection()
                    firstRun
                } else {
                    upNext
                    YourMusicSection()
                    newFromFriends
                    WeeklyRecap()
                }
            }
            .padding(.top, Theme.Space.xs)
            .padding(.bottom, Theme.Space.xxxl)
            .readableColumn(sizeClass == .regular ? 860 : 760)
        }
        .pageBackground()
        .navigationTitle("Home")
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .primaryAction) {
                Button { router.addMusic() } label: { Label("Add Music", systemImage: "plus") }
            }
            #endif
        }
        .refreshable { await music.refreshNowPlaying() }
        .task { await music.refreshNowPlaying() }
        .pickDetailHost()
        #if os(iOS)
        .fullScreenCover(isPresented: $listening) { ListeningSession() }
        #else
        .sheet(isPresented: $listening) { ListeningSession() }
        #endif
    }

    // MARK: Greeting

    private var greeting: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(salutation)
                    .font(Theme.Typography.display)
                    .foregroundStyle(Theme.ink)
                Text(waitingLine)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.inkSecondary)
            }
            Spacer()
            #if os(iOS)
            Button { router.addMusic() } label: {
                Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
            }
            .buttonStyle(.inline)
            .accessibilityLabel("Add music")
            #endif
        }
        .padding(.top, Theme.Space.m)
    }

    private var salutation: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = switch hour {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Up late"
        }
        let name = library.profile.displayName
        return name.isEmpty || name == "You" ? part : "\(part), \(name.split(separator: " ").first.map(String.init) ?? name)"
    }

    private var waitingLine: String {
        let up = library.upNext
        guard !up.isEmpty else { return library.picks.isEmpty ? "Your friends’ picks will gather here." : "You’re all caught up." }
        let from = library.friends(Array(NSOrderedSet(array: up.flatMap(\.friendIDs)).compactMap { $0 as? UUID }.prefix(3)))
        return "\(up.count) waiting from \(joinedNames(from))\(Set(up.flatMap(\.friendIDs)).count > 3 ? " and more" : "")"
    }

    // MARK: Up next

    @ViewBuilder
    private var upNext: some View {
        let up = library.upNext
        PageSection("Up next", subtitle: up.isEmpty ? nil : "Swipe right to love, left to pass") {
            if !up.isEmpty {
                Button { listening = true } label: { ActionLabel("Listen", symbol: "rectangle.stack") }
                    .buttonStyle(.inline)
                    .help("Go through Up Next one by one")
            }
        } content: {
            if up.isEmpty {
                TeachingEmptyState(
                    symbol: "checkmark.seal",
                    title: library.picks.isEmpty ? "Nothing waiting yet" : "All caught up",
                    message: library.picks.isEmpty
                        ? "Paste a group chat and we’ll find every song in it, credited to whoever sent it."
                        : "Everything your friends sent has been heard. Send something back?"
                ) {
                    Button { router.addRequest = AddRequest(tab: .links) } label: { ActionLabel("Paste links", symbol: "link") }
                        .buttonStyle(.inline)
                    Button { router.addMusic(tab: .search) } label: { ActionLabel("Search", symbol: "magnifyingglass") }
                        .buttonStyle(.inline)
                }
            } else {
                ListeningDeck(picks: up, allowsVerticalSwipe: false)
                    .padding(.top, Theme.Space.xl)
                    .animation(Theme.Motion.smooth, value: up.map(\.id))
            }
        }
    }

    // MARK: New from friends

    @ViewBuilder
    private var newFromFriends: some View {
        let cutoff = Date().addingTimeInterval(-86_400 * 21)
        let recent = library.picks.filter { $0.addedAt > cutoff }.sorted { $0.addedAt > $1.addedAt }
        if !recent.isEmpty {
            PageSection("New from friends", subtitle: "The last three weeks") {
                PickStrip(picks: Array(recent.prefix(20)))
            }
        }
    }

    // MARK: First run

    private var firstRun: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text("Remember who put you on.")
                .font(Theme.Typography.editorial)
                .foregroundStyle(Theme.ink)
            Text("Every song a friend sends you, kept with their name on it. Find out whose taste really hits, and make mixes for, from and with them.")
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                step(1, "Add a friend", "Start with whoever sent you something this week.", symbol: "person.badge.plus") {
                    router.friendEdit = FriendEditRequest()
                }
                step(2, "Paste the group chat", "We find every Spotify and Apple Music link in it.", symbol: "link") {
                    router.addRequest = AddRequest(tab: .links)
                }
                step(3, "Listen and react", "Love it, pass, or mark it heard. Hit rates follow.", symbol: "heart") {
                    router.addMusic(tab: .search)
                }
            }
        }
    }

    private func step(_ n: Int, _ title: String, _ detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                Text("\(n)")
                    .font(Theme.Typography.number(17))
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(width: 32, height: 32)
                    .background(Theme.hairline, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Label(title, systemImage: symbol)
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.accent)
                    Text(detail)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileStyle(radius: 14))
    }
}

// MARK: - Who put you on

/// What's playing right now, and who you have to thank for it — or a one-tap way to credit someone.
struct WhoPutYouOn: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    let nowPlaying: NowPlaying

    var body: some View {
        let pick = library.pick(matching: nowPlaying.item)
        let friends = pick.map { library.friends($0.friendIDs) } ?? []
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: 6) {
                if nowPlaying.isPlaying { LiveDot(size: 7) }
                Text(nowPlaying.isPlaying ? "PLAYING ON \(nowPlaying.service.displayName.uppercased())" : "PAUSED")
                    .font(Theme.Typography.eyebrow)
                    .foregroundStyle(Theme.inkTertiary)
            }
            HStack(spacing: Theme.Space.m) {
                ArtworkView(nowPlaying.item, size: 64, glow: true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(nowPlaying.item.name)
                        .font(Theme.Typography.headline)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Text(nowPlaying.item.artistLine)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                    if let pick, !friends.isEmpty {
                        PickLink(pickID: pick.id) {
                            HStack(spacing: 6) {
                                AvatarStack(friends, size: 18)
                                Text("\(joinedNames(friends)) put you on to this")
                                    .font(Theme.Typography.meta.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .lineLimit(1)
                            }
                            .frame(minHeight: 32)
                        }
                        .buttonStyle(TactileStyle(radius: 10))
                    }
                }
                Spacer(minLength: 0)
            }
            if pick == nil {
                HStack(spacing: 0) {
                    Text("Who put you on?")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.inkSecondary)
                        .padding(.trailing, 4)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(library.sortedFriends.prefix(6)) { f in
                                Button { credit(f) } label: {
                                    HStack(spacing: 5) { FriendAvatar(f, size: 20); Text(f.firstName) }
                                }
                                .buttonStyle(.inline)
                                .accessibilityLabel("Credit \(f.name)")
                            }
                            Button { router.friendEdit = FriendEditRequest(thenCredit: [nowPlaying.item]) } label: {
                                ActionLabel("Someone new", symbol: "plus")
                            }
                            .buttonStyle(.inline(Theme.inkSecondary))
                        }
                    }
                    .scrollClipDisabled()
                }
            }
        }
        .padding(Theme.Space.m)
        .background {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .fill(nowPlaying.item.tint.opacity(0.12))
        }
    }

    private func credit(_ friend: Friend) {
        library.add(nowPlaying.item, from: [friend.id], reaction: .heard, source: .nowPlaying)
        Haptics.success()
        router.show("Credited \(friend.firstName) for “\(nowPlaying.item.name)”", symbol: "person.crop.circle.badge.checkmark")
    }
}

// MARK: - Weekly recap

/// The week in one card: what came in, what landed, who had the best ear.
struct WeeklyRecap: View {
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let weekAgo = Date().addingTimeInterval(-86_400 * 7)
        let received = library.picks.filter { $0.addedAt > weekAgo }
        let lovedThisWeek = library.picks.filter { $0.reaction == .loved && ($0.reactedAt ?? $0.addedAt) > weekAgo }
        let top = topFriend(received: received, loved: lovedThisWeek)

        PageSection("Your week", subtitle: weekRange(from: weekAgo)) {
            if received.isEmpty && lovedThisWeek.isEmpty {
                TeachingEmptyState(symbol: "calendar", title: "A quiet week",
                                   message: "When friends send you things, your week in music shows up here every Sunday-ish.")
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    HStack(alignment: .top, spacing: Theme.Space.m) {
                        StatItem(value: "\(received.count)", label: "picks in")
                        StatItem(value: "\(lovedThisWeek.count)", label: "loved")
                        StatItem(value: "\(Set(received.flatMap(\.friendIDs)).count)", label: "friends")
                    }
                    if let top {
                        let friend = top.0, detail = top.1
                        HStack(spacing: Theme.Space.s) {
                            FriendAvatar(friend, size: 40, ring: true).padding(4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Best ear this week")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(Theme.inkSecondary)
                                Text(friend.name)
                                    .font(.system(.title3, design: .serif).weight(.semibold))
                                    .foregroundStyle(Theme.ink)
                                Text(detail)
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(Theme.inkSecondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(Theme.Space.l)
                .surface()
            }
        }
    }

    private func topFriend(received: [Pick], loved: [Pick]) -> (Friend, String)? {
        var score: [UUID: (loved: Int, sent: Int)] = [:]
        for p in received { for id in p.friendIDs { score[id, default: (0, 0)].sent += 1 } }
        for p in loved { for id in p.friendIDs { score[id, default: (0, 0)].loved += 1 } }
        guard let best = score.max(by: { ($0.value.loved, $0.value.sent) < ($1.value.loved, $1.value.sent) }),
              let friend = library.friend(best.key) else { return nil }
        let l = best.value.loved, s = best.value.sent
        let detail = l > 0 ? "\(l) you loved\(s > 0 ? " · \(s) sent" : "")" : "\(s) sent your way"
        return (friend, detail)
    }

    private func weekRange(from start: Date) -> String {
        "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(Date().formatted(.dateTime.month(.abbreviated).day()))"
    }
}

#Preview("Home") {
    let s = AppServices.preview()
    return NavigationStack { HomeView() }
        .previewServices(s)
}

#Preview("First run, dark") {
    let s = AppServices.preview(connected: [])
    s.library.replaceAll(with: LibraryFile())
    return NavigationStack { HomeView() }
        .previewServices(s)
        .preferredColorScheme(.dark)
}
