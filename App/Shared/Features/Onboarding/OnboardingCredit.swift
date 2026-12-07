import SwiftUI
import UniformTypeIdentifiers
import SFCore
import SFDesign

// MARK: - Found your music (connect step)

/// Right after connecting: your own covers, fanned out, and what we found — the moment the app
/// stops being empty. Nothing to do here; it sets up the next step.
struct FoundYourMusic: View {
    @Environment(MusicHub.self) private var music
    private var mine: MyMusic { .shared }

    var body: some View {
        Group {
            switch mine.state {
            case .loading where mine.isEmpty, .idle:
                HStack(spacing: Theme.Space.s) {
                    ProgressView().controlSize(.small)
                    Text("Bringing in your music…").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                }
            case .failed(let message) where mine.isEmpty:
                LoadProblem(message: message) { Task { await mine.load(music, force: true) } }
            default:
                if !mine.isEmpty {
                    HStack(spacing: Theme.Space.l) {
                        CoverFan(items: Array(mine.all.prefix(5)), size: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Found your music")
                                .font(.system(.title3, design: .serif).weight(.semibold))
                                .foregroundStyle(Theme.ink)
                            Text(summary)
                                .font(Theme.Typography.meta)
                                .foregroundStyle(Theme.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
            }
        }
        .animation(Theme.Motion.smooth, value: mine.state)
        .task(id: music.connectedServices) { await mine.load(music) }
    }

    private var summary: String {
        var parts: [String] = []
        if !mine.liked.isEmpty { parts.append("\(mine.liked.count == 300 ? "300+" : "\(mine.liked.count)") liked songs") }
        if !mine.recent.isEmpty { parts.append("\(mine.recent.count) played lately") }
        let artists = Array(NSOrderedSet(array: mine.all.map(\.primaryArtist)).compactMap { $0 as? String }.filter { !$0.isEmpty }.prefix(3))
        let line = parts.joined(separator: " · ")
        return artists.isEmpty ? line : "\(line)\nLately: \(artists.joined(separator: ", "))"
    }
}

/// A few covers fanned like records pulled from a shelf.
struct CoverFan: View {
    let items: [MusicItem]
    var size: CGFloat = 72

    var body: some View {
        ZStack {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                let mid = Double(items.count - 1) / 2
                ArtworkView(item, size: size, radius: 10)
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                    .rotationEffect(.degrees((Double(i) - mid) * 7))
                    .offset(x: CGFloat(Double(i) - mid) * size * 0.28, y: abs(CGFloat(Double(i) - mid)) * 3)
                    .zIndex(Double(i))
            }
        }
        .frame(width: size * (1 + 0.28 * CGFloat(max(items.count - 1, 0))) + 12, height: size + 16)
        .accessibilityHidden(true)
    }
}

// MARK: - Who put you on? (credit step)

/// The core idea, done once: pick a song you love, say who got you into it. Each credit makes the
/// friend (if they're new) and their first pick, so Home has something real on it from minute one.
struct CreditFriendsPage: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @State private var selected: MusicItem?
    @State private var name = ""
    @State private var query = ""
    @State private var searchResults: [MusicItem] = []
    @State private var searching = false
    @State private var showContacts = false
    @State private var showImporter = false
    @State private var importNote: (text: String, ok: Bool)?
    @FocusState private var nameFocused: Bool
    private var mine: MyMusic { .shared }

    private var songs: [MusicItem] {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { return searchResults }
        if !mine.isEmpty { return Array(mine.all.prefix(12)) }
        return []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            OnboardingTitle("Who put you on?",
                            mine.isEmpty
                                ? "Search for a song a friend got you into, then say who. Do a few — or skip."
                                : "Tap a song a friend got you into, then say who. Do a few — or skip.")

            searchField

            if songs.isEmpty {
                if searching {
                    ProgressView().frame(maxWidth: .infinity)
                } else if mine.state == .loading {
                    LoadingStrip()
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 124), spacing: Theme.Space.s, alignment: .top)],
                          alignment: .leading, spacing: Theme.Space.m) {
                    ForEach(songs, id: \.id) { item in songCell(item) }
                }
                .animation(Theme.Motion.smooth, value: songs.map(\.id))
            }

            if let selected { creditPanel(selected).transition(.move(edge: .bottom).combined(with: .opacity)) }

            if !library.picks.isEmpty {
                Label(progressLine, systemImage: "checkmark.circle.fill")
                    .font(Theme.Typography.meta.weight(.semibold))
                    .foregroundStyle(Theme.positive)
                    .contentTransition(.numericText())
            }

            Rectangle().fill(Theme.hairline).frame(height: 1)
            otherWays
        }
        .animation(Theme.Motion.smooth, value: selected?.id)
        .task(id: music.connectedServices) { await mine.load(music) }
        .task(id: query) { await runSearch() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let r = try library.importData(Data(contentsOf: url))
                importNote = ("Imported \(r.friends) friends and \(r.picks) songs", true)
                Haptics.success()
            } catch {
                importNote = ("That file doesn't look like an Echo or Spotifriend backup.", false)
            }
        }
    }

    // MARK: Pieces

    private var searchField: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.inkTertiary)
            TextField(mine.isEmpty ? "Search any song" : "Or search for another song", text: $query)
                .textFieldStyle(.plain)
                .font(Theme.Typography.body)
                #if os(iOS)
                .submitLabel(.search)
                #endif
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkTertiary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .frame(minHeight: 44)
        .background(Theme.hairline.opacity(0.6), in: Capsule())
    }

    private func songCell(_ item: MusicItem) -> some View {
        let pick = library.pick(matching: item)
        let friends = pick.map { library.friends($0.friendIDs) } ?? []
        let isSelected = selected?.isSameItem(as: item) ?? false
        return Button {
            Haptics.selection()
            selected = isSelected ? nil : item
            if !isSelected { nameFocused = true }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                ArtworkView(item, size: 104, radius: 10)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 3)
                    }
                    .overlay(alignment: .bottomLeading) {
                        if !friends.isEmpty { AvatarStack(friends, size: 22).padding(5) }
                    }
                    .scaleEffect(isSelected ? 1.04 : 1)
                Text(item.name).font(Theme.Typography.caption.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(friends.isEmpty ? item.primaryArtist : "via \(joinedNames(friends))")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(friends.isEmpty ? Theme.inkSecondary : Theme.accent)
                    .lineLimit(1)
            }
            .frame(width: 104, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name) by \(item.artistLine)\(friends.isEmpty ? "" : ", via \(joinedNames(friends))")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func creditPanel(_ item: MusicItem) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                ArtworkView(item, size: 44, radius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Who put you on to").font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                    Text("“\(item.name)”?").font(Theme.Typography.headline).foregroundStyle(Theme.ink).lineLimit(1)
                }
            }
            if !library.friends.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.xs) {
                        ForEach(library.sortedFriends) { f in
                            Button { credit(item, to: f) } label: {
                                HStack(spacing: 6) { FriendAvatar(f, size: 24); Text(f.firstName) }
                                    .padding(.horizontal, 10).frame(minHeight: 36)
                                    .background(f.color.opacity(0.16), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Theme.ink)
                            .accessibilityLabel("Credit \(f.name)")
                        }
                    }
                }
                .scrollClipDisabled()
            }
            HStack(spacing: Theme.Space.s) {
                TextField(library.friends.isEmpty ? "Their name" : "Someone new", text: $name)
                    .textFieldStyle(.plain)
                    .font(Theme.Typography.body)
                    .focused($nameFocused)
                    .onSubmit { creditNew(item) }
                    #if os(iOS)
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    #endif
                Button("Credit") { creditNew(item) }
                    .buttonStyle(.inline(Theme.accent, prominent: true))
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .frame(minHeight: 44)
            .padding(.leading, Theme.Space.m)
            .background(Theme.hairline.opacity(0.6), in: Capsule())
        }
        .padding(Theme.Space.m)
        .background(item.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private var otherWays: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            #if os(iOS)
            Button { showContacts = true } label: { Label("Add friends from Contacts", systemImage: "person.crop.circle.badge.plus") }
                .buttonStyle(.inline)
                .padding(.leading, -10)
                .background(ContactPicker(isPresented: $showContacts) { picked in
                    for f in picked where !library.friends.contains(where: { $0.contactIdentifier == f.contactIdentifier }) {
                        library.addFriend(f)
                    }
                    if !picked.isEmpty { Haptics.success() }
                })
            #endif
            Button { showImporter = true } label: { Label("Coming from Spotifriend 1? Import a backup", systemImage: "tray.and.arrow.down") }
                .buttonStyle(.inline(Theme.inkSecondary))
                .padding(.leading, -10)
            if let importNote {
                Label(importNote.text, systemImage: importNote.ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(importNote.ok ? Theme.positive : Theme.inkSecondary)
            }
        }
    }

    private var progressLine: String {
        let p = library.picks.count, f = library.friends.count
        return "\(p) song\(p == 1 ? "" : "s") credited to \(f) friend\(f == 1 ? "" : "s")"
    }

    // MARK: Actions

    private func credit(_ item: MusicItem, to friend: Friend) {
        let loved = mine.liked.contains { $0.isSameItem(as: item) }
        library.add(item, from: [friend.id], reaction: loved ? .loved : .heard, source: mine.isEmpty ? .manual : .recentlyPlayed)
        Haptics.success()
        withAnimation(Theme.Motion.smooth) { selected = nil }
        name = ""
    }

    private func creditNew(_ item: MusicItem) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let friend = library.friends.first { $0.name.caseInsensitiveCompare(n) == .orderedSame } ?? library.addFriend(name: n)
        credit(item, to: friend)
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { searchResults = []; searching = false; return }
        searching = true
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let results = (try? await music.search(q))?.tracks ?? []
        guard !Task.isCancelled else { return }
        searchResults = Array(results.prefix(12))
        searching = false
    }
}

// MARK: - Shared title

struct OnboardingTitle: View {
    let title: String
    let subtitle: String
    init(_ title: String, _ subtitle: String) { self.title = title; self.subtitle = subtitle }
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title)
                .font(.system(.largeTitle, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
