import SwiftUI
import SFCore
import SFDesign

/// Where seed songs can come from.
enum SeedSource: String, CaseIterable, Identifiable, Hashable {
    case search, nowPlaying, recent, loved, friend
    var id: String { rawValue }
    var label: String {
        switch self {
        case .search: "Search"
        case .nowPlaying: "Now playing"
        case .recent: "Recent"
        case .loved: "Loved picks"
        case .friend: "A friend’s picks"
        }
    }
}

/// Up to five seed songs, chosen from search, what's playing, recent plays, your loved picks or a friend's picks.
/// Chosen seeds sit on top as art chips; candidates below are whole-row toggles.
struct SeedPicker: View {
    @Binding var seeds: [MusicItem]
    var onUserChange: () -> Void = {}

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var source: SeedSource = .search
    @State private var query = ""
    @State private var results: [MusicItem] = []
    @State private var searching = false
    @State private var recent: [MusicItem] = []
    @State private var friendID: UUID?

    static let maxSeeds = 5

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow("Start from")
                Spacer()
                Text("\(seeds.count) of \(Self.maxSeeds)")
                    .font(Theme.Typography.caption.monospacedDigit())
                    .foregroundStyle(Theme.inkTertiary)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, Theme.Space.page)

            chips

            TextSegments("Find seeds in", options: SeedSource.allCases, selection: $source, font: Theme.Typography.meta.weight(.semibold)) { $0.label }

            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                switch source {
                case .search:
                    RuledField(prompt: "Songs or artists", text: $query, symbol: "magnifyingglass")
                        .padding(.bottom, Theme.Space.xxs)
                    if query.isEmpty {
                        hint("Search works without an account.")
                    } else if searching && results.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, Theme.Space.m)
                    } else if results.isEmpty {
                        hint("Nothing for “\(query)”. Try an artist’s name.")
                    }
                    candidates(results)
                case .nowPlaying:
                    if let item = music.previewing ?? music.nowPlaying?.item {
                        candidates([item])
                    } else {
                        hint("Nothing’s playing. Start a song in \(music.activeService?.displayName ?? "your music app") and it’ll show up here.")
                    }
                case .recent:
                    if recent.isEmpty { hint("Songs you’ve played recently show up here.") }
                    candidates(recent)
                case .loved:
                    let loved = library.loved.map(\.item).filter { $0.kind == .track }
                    if loved.isEmpty { hint("Love a friend’s pick and it becomes a seed you can start from.") }
                    candidates(loved)
                case .friend:
                    friendRow
                    if let friendID {
                        let items = library.picks(from: friendID).map(\.item).filter { $0.kind == .track }
                        if items.isEmpty { hint("No songs from them yet.") }
                        candidates(items)
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .animation(reduceMotion ? nil : Theme.Motion.smooth, value: source)
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { results = []; return }
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            searching = true
            defer { searching = false }
            results = ((try? await music.search(q))?.tracks ?? [])
        }
        .task(id: source) {
            if source == .recent, recent.isEmpty {
                var seen = Set<String>()
                recent = ((try? await music.recentlyPlayed()) ?? []).map(\.item)
                    .filter { $0.kind == .track && seen.insert($0.id).inserted }
            }
            if source == .friend, friendID == nil { friendID = library.sortedFriends.first?.id }
        }
    }

    // MARK: Pieces

    @ViewBuilder private var chips: some View {
        if seeds.isEmpty {
            Text("Pick one to five songs. Echo listens for what sounds like them.")
                .font(Theme.Typography.quote)
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, Theme.Space.page)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Space.xs) {
                    ForEach(seeds) { item in
                        SeedChip(item: item) { remove(item) }
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, Theme.Space.page)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private var friendRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Space.s) {
                ForEach(library.sortedFriends) { f in
                    let on = f.id == friendID
                    Button {
                        Haptics.selection()
                        withAnimation(Theme.Motion.smooth) { friendID = f.id }
                    } label: {
                        HStack(spacing: 6) {
                            FriendAvatar(f, size: 26)
                            Text(f.firstName)
                                .font(Theme.Typography.meta.weight(on ? .semibold : .regular))
                                .foregroundStyle(on ? Theme.ink : Theme.accent.opacity(0.85))
                        }
                        .padding(.trailing, Theme.Space.xs)
                        .padding(4)
                        .background(on ? f.color.opacity(0.18) : .clear, in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressSinkStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func candidates(_ items: [MusicItem]) -> some View {
        VStack(spacing: 2) {
            ForEach(items.prefix(8)) { item in
                let chosen = seeds.contains { $0.isSameItem(as: item) }
                let full = seeds.count >= Self.maxSeeds && !chosen
                Button { toggle(item) } label: {
                    HStack(spacing: Theme.Space.s) {
                        ArtworkView(item, size: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(Theme.Typography.body).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(item.artistLine).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                        }
                        Spacer(minLength: Theme.Space.xs)
                        Image(systemName: chosen ? "checkmark.circle.fill" : "plus.circle")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(chosen ? Theme.accent : (full ? Theme.inkTertiary : Theme.accent.opacity(0.85)))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileStyle(radius: 12))
                .disabled(full)
                .accessibilityLabel("\(item.name), \(item.artistLine)")
                .accessibilityValue(chosen ? "Seed" : "")
                .accessibilityHint(chosen ? "Removes it from the seeds" : (full ? "Five seeds is the most" : "Adds it as a seed"))
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.meta)
            .foregroundStyle(Theme.inkSecondary)
            .padding(.vertical, Theme.Space.xs)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Actions

    private func toggle(_ item: MusicItem) {
        if seeds.contains(where: { $0.isSameItem(as: item) }) {
            remove(item)
        } else if seeds.count < Self.maxSeeds {
            Haptics.selection()
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.delight) { seeds.append(item) }
            onUserChange()
        }
    }

    private func remove(_ item: MusicItem) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.smooth) {
            seeds.removeAll { $0.isSameItem(as: item) }
        }
        onUserChange()
    }
}
