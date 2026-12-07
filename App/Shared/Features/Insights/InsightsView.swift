import SwiftUI
import Charts
import SFCore
import SFDesign

/// Who has your number: hit rates, picks over time, compatibility, shared obsessions, what's been waiting.
/// Friend data is drawn in each friend's own colour; your own data is drawn in ink.
struct InsightsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(EchoCenter.self) private var echo
    @Environment(AppRouter.self) private var router

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxxl) {
                if library.picks.isEmpty {
                    emptyState
                } else {
                    headline
                    hitRates
                    picksOverTime
                    compatibility
                    sharedArtists
                    waiting
                    ratings
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, Theme.Space.l)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .navigationTitle("Insights")
    }

    // MARK: Data

    private var stats: [LibraryStore.FriendStats] {
        library.allStats.filter { $0.total > 0 }.sorted {
            ($0.hitRate ?? -1, $0.loved, $0.total) > ($1.hitRate ?? -1, $1.loved, $1.total)
        }
    }

    // MARK: Headline

    @ViewBuilder private var headline: some View {
        let reacted = library.picks.filter { $0.reaction != .unheard }
        let loved = library.loved.count
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let best = stats.first, let rate = best.hitRate, best.reacted > 0 {
                HStack(alignment: .center, spacing: Theme.Space.m) {
                    FriendAvatar(best.friend, size: 56, ring: true)
                    Text("\(best.friend.firstName)’s picks land \(Int((rate * 100).rounded()))% of the time.")
                        .font(.system(.title, design: .serif).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(alignment: .top, spacing: Theme.Space.xl) {
                stat("\(library.picks.count)", "picks")
                stat("\(reacted.isEmpty ? 0 : Int((Double(loved) / Double(reacted.count) * 100).rounded()))%", "loved")
                stat("\(library.upNext.count)", "waiting")
                stat("\(library.friends.count)", library.friends.count == 1 ? "friend" : "friends")
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(Theme.Typography.number(28)).foregroundStyle(Theme.ink)
            Text(label).font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Hit rates

    private var hitRates: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionHeader("Whose taste hits", subtitle: "Share of their picks you loved, of the ones you’ve heard")
            VStack(spacing: Theme.Space.xxs) {
                ForEach(stats) { s in
                    Button { router.open(.friend(s.friend.id)) } label: { hitRow(s) }
                        .buttonStyle(TactileStyle(radius: 14))
                }
            }
        }
    }

    private func hitRow(_ s: LibraryStore.FriendStats) -> some View {
        HStack(spacing: Theme.Space.s) {
            FriendAvatar(s.friend, size: 32)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(s.friend.firstName).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                    Spacer()
                    if let rate = s.hitRate {
                        Text("\(Int((rate * 100).rounded()))%").font(Theme.Typography.number(17)).foregroundStyle(Theme.ink)
                    } else {
                        Text("—").font(Theme.Typography.headline).foregroundStyle(Theme.inkTertiary)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(s.friend.color.opacity(0.14))
                        Capsule().fill(s.friend.color.gradient)
                            .frame(width: max(6, geo.size.width * (s.hitRate ?? 0)))
                            .opacity(s.hitRate == nil ? 0 : 1)
                    }
                }
                .frame(height: 8)
                Text(s.reacted == 0 ? "\(s.total) \(s.total == 1 ? "pick" : "picks"), none heard yet" : "\(s.loved) of \(s.reacted) loved · \(s.total) \(s.total == 1 ? "pick" : "picks")")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkTertiary)
        }
        .padding(.vertical, Theme.Space.xxs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.friend.name)
        .accessibilityValue(s.hitRate.map { "\(Int(($0 * 100).rounded())) percent hit rate, \(s.loved) of \(s.reacted) loved" } ?? "No reactions yet")
        .accessibilityHint("Opens their profile")
    }

    // MARK: Picks over time

    private struct MonthCount: Identifiable {
        let month: Date
        let friend: Friend
        let count: Int
        var id: String { "\(month.timeIntervalSince1970)-\(friend.id)" }
    }

    private var monthly: [MonthCount] {
        let cal = Calendar.current
        guard let start = cal.date(byAdding: .month, value: -5, to: cal.dateInterval(of: .month, for: .now)?.start ?? .now) else { return [] }
        var counts: [Date: [UUID: Int]] = [:]
        for p in library.picks where p.addedAt >= start {
            let m = cal.dateInterval(of: .month, for: p.addedAt)?.start ?? p.addedAt
            for id in p.friendIDs.prefix(1) { counts[m, default: [:]][id, default: 0] += 1 }
        }
        return counts.flatMap { month, byFriend in
            byFriend.compactMap { id, n in library.friend(id).map { MonthCount(month: month, friend: $0, count: n) } }
        }
        .sorted { $0.month < $1.month }
    }

    @ViewBuilder private var picksOverTime: some View {
        let data = monthly
        let friends = library.sortedFriends.filter { f in data.contains { $0.friend.id == f.id } }
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionHeader("Picks over time", subtitle: "The last six months, by who told you first")
            if data.isEmpty {
                Text("Nothing in the last six months.").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            } else {
                Chart(data) { d in
                    BarMark(x: .value("Month", d.month, unit: .month), y: .value("Picks", d.count))
                        .foregroundStyle(by: .value("Friend", d.friend.firstName))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .chartForegroundStyleScale(domain: friends.map(\.firstName), range: friends.map(\.color))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                            .foregroundStyle(Theme.inkSecondary)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine().foregroundStyle(Theme.hairline)
                        AxisValueLabel().foregroundStyle(Theme.inkTertiary)
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: Theme.Space.s)
                .frame(height: 190)
            }
        }
    }

    // MARK: Compatibility

    private var compatibility: some View {
        let me = library.myTasteProfile()
        let ranked = library.friends.map { f in (friend: f, match: echo.tasteMatch(me, library.tasteProfile(for: f.id))) }
            .sorted { $0.match.score > $1.match.score }
        return VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionHeader("Compatibility", subtitle: "How your taste lines up with each friend’s") {
                if let top = ranked.first {
                    Button { router.mixRequest = MixRequest(purpose: .blend([top.friend.id])) } label: {
                        Label("Blend with \(top.friend.firstName)", systemImage: "circle.circle")
                    }
                    .buttonStyle(.inline)
                }
            }
            VStack(spacing: Theme.Space.s) {
                ForEach(Array(ranked.enumerated()), id: \.element.friend.id) { i, row in
                    HStack(alignment: .top, spacing: Theme.Space.s) {
                        Text("\(i + 1)").font(Theme.Typography.number(15)).foregroundStyle(Theme.inkTertiary)
                            .frame(width: 18, alignment: .leading)
                            .padding(.top, 6)
                        FriendAvatar(row.friend, size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(row.friend.firstName).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                                Spacer()
                                Text("\(row.match.score)%").font(Theme.Typography.number(17)).foregroundStyle(Theme.ink)
                            }
                            if !row.match.summary.isEmpty {
                                Text(row.match.summary).font(Theme.Typography.quote).foregroundStyle(Theme.inkSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !row.match.sharedArtists.isEmpty {
                                Text("Both into " + row.match.sharedArtists.prefix(3).formatted(.list(type: .and)))
                                    .font(Theme.Typography.caption).foregroundStyle(Theme.inkTertiary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Shared artists

    @ViewBuilder private var sharedArtists: some View {
        let rows = artistsSeveralFriendsRecommended
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                SectionHeader("More than one friend says", subtitle: "Artists several friends put you on to")
                VStack(spacing: Theme.Space.s) {
                    ForEach(rows, id: \.artist) { row in
                        HStack(spacing: Theme.Space.s) {
                            ArtworkView(row.item, size: 44)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.artist).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                                Text("\(row.friends.map(\.firstName).formatted(.list(type: .and))) · \(row.picks) \(row.picks == 1 ? "pick" : "picks")")
                                    .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                            }
                            Spacer()
                            AvatarStack(row.friends, size: 24)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private var artistsSeveralFriendsRecommended: [(artist: String, friends: [Friend], picks: Int, item: MusicItem)] {
        var byArtist: [String: (ids: Set<UUID>, picks: Int, item: MusicItem)] = [:]
        for p in library.picks {
            let a = p.item.primaryArtist
            guard !a.isEmpty else { continue }
            var entry = byArtist[a] ?? (ids: [], picks: 0, item: p.item)
            entry.ids.formUnion(p.friendIDs)
            entry.picks += 1
            byArtist[a] = entry
        }
        return byArtist.filter { $0.value.ids.count >= 2 }
            .map { (artist: $0.key, friends: library.friends(Array($0.value.ids)).sorted { $0.name < $1.name }, picks: $0.value.picks, item: $0.value.item) }
            .sorted { ($0.friends.count, $0.picks) > ($1.friends.count, $1.picks) }
            .prefix(6)
            .map { $0 }
    }

    // MARK: Waiting

    @ViewBuilder private var waiting: some View {
        let oldest = library.upNext.sorted { $0.addedAt < $1.addedAt }.prefix(5)
        if !oldest.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                SectionHeader("Waiting longest", subtitle: "They told you about these a while ago")
                VStack(spacing: Theme.Space.xxs) {
                    ForEach(Array(oldest)) { pick in
                        let friends = library.friends(pick.friendIDs)
                        HStack(spacing: Theme.Space.xs) {
                            Button { router.open(.pick(pick.id)) } label: {
                                HStack(spacing: Theme.Space.s) {
                                    ArtworkView(pick.item, size: 44)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(pick.item.name).font(Theme.Typography.body.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1)
                                        Text("from \(friends.first?.firstName ?? "a friend") · waiting \(pick.addedAt.waitingText)")
                                            .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileStyle(radius: 12))
                            .accessibilityLabel("\(pick.item.name), from \(friends.first?.firstName ?? "a friend"), waiting \(pick.addedAt.waitingText)")
                            .accessibilityHint("Opens the pick")
                            Button { music.play([pick.item], router: router) } label: {
                                Image(systemName: "play.circle").font(.system(size: 22)).foregroundStyle(Theme.accent)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(PressSinkStyle())
                            .accessibilityLabel("Play \(pick.item.name)")
                        }
                    }
                }
            }
        }
    }

    // MARK: Ratings

    private struct RatingBucket: Identifiable {
        let stars: Double
        let count: Int
        var id: Double { stars }
    }

    @ViewBuilder private var ratings: some View {
        let rated = library.picks.compactMap(\.rating)
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            SectionHeader("Your ratings",
                          subtitle: rated.isEmpty ? nil : "\(rated.count) rated · average \((rated.reduce(0, +) / Double(rated.count)).formatted(.number.precision(.fractionLength(1)))) stars")
            if rated.isEmpty {
                Text("Rate a pick with half stars and your spread shows up here.")
                    .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            } else {
                let buckets = stride(from: 0.5, through: 5.0, by: 0.5).map { s in
                    RatingBucket(stars: s, count: rated.filter { abs($0 - s) < 0.01 }.count)
                }
                Chart(buckets) { b in
                    BarMark(x: .value("Stars", b.stars.formatted(.number.precision(.fractionLength(0...1)))), y: .value("Picks", b.count))
                        .foregroundStyle(b.stars >= 4.5 ? Theme.loved : Theme.ink.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks { _ in AxisValueLabel().foregroundStyle(Theme.inkSecondary) }
                }
                .frame(height: 130)
                .accessibilityLabel("Ratings distribution")
            }
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            EchoRings(color: Theme.inkTertiary, isAnimating: false, rings: 3).frame(width: 64, height: 64)
            Text("Insights grow with your picks")
                .font(Theme.Typography.editorial).foregroundStyle(Theme.ink)
            Text("Add a few songs friends put you on to, react as you listen, and you’ll see whose taste has your number.")
                .font(Theme.Typography.quote).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { router.addMusic() } label: { Label("Add a pick", systemImage: "plus") }
                .buttonStyle(.inline)
                .padding(.leading, -10)
        }
        .padding(.top, Theme.Space.xxl)
    }
}

#Preview("Insights") {
    let s = AppServices.preview()
    return NavigationStack { InsightsView() }.withServices(s)
}
