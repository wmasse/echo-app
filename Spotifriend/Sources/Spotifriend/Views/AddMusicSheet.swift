import SwiftUI

/// Pick music (search, what's playing, recent plays, or pasted links) and credit the friend who sent it.
struct AddMusicSheet: View {
    let request: AddRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router

    @State private var tab: AddTab = .search
    @State private var picked: [MusicItem] = []
    @State private var selectedPeople: [UUID] = []
    @State private var newFriendName = ""
    @State private var note = ""
    @State private var reaction: Reaction = .unheard

    // Search
    @State private var query = ""
    @State private var results = SearchResults()
    @State private var searching = false
    @FocusState private var searchFocused: Bool

    // Now playing / recent
    @State private var nowPlaying: NowPlaying?
    @State private var loadedNowPlaying = false
    @State private var recent: [RecentPlay] = []
    @State private var loadingRecent = false

    // Links
    @State private var linkText = ""
    @State private var linkItems: [MusicItem] = []
    @State private var resolvingLinks = false

    @State private var errorText: String?
    @State private var didSetUp = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                if spotify.isSignedIn {
                    switch tab {
                    case .search: searchTab
                    case .nowPlaying: nowPlayingTab
                    case .recent: recentTab
                    case .links: linksTab
                    }
                } else {
                    notConnected
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            creditPane
        }
        .frame(width: 660, height: 700)
        .onAppear(perform: setUp)
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 12) {
            HStack {
                Text(title).font(.title2.weight(.bold))
                Spacer()
            }
            Picker("Source", selection: $tab) {
                ForEach(AddTab.allCases) { tab in
                    Label(tab.label, systemImage: tab.symbol).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding([.horizontal, .top], 20)
        .padding(.bottom, 14)
    }

    private var title: String {
        if request.personIDs.count == 1, let person = library.person(request.personIDs[0]) {
            return "What did \(person.firstName) put you on to?"
        }
        return "Add music a friend put you on to"
    }

    private var notConnected: some View {
        ContentUnavailableView {
            Label("Connect Spotify first", systemImage: "link.badge.plus")
        } description: {
            Text("Spotifriend uses your Spotify account to search, see what you're playing, and read links.")
        } actions: {
            Button("Set Up Spotify") {
                dismiss()
                router.showSpotifySetup = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: Search

    private var searchTab: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Spotify for a song, album or artist", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                if searching { ProgressView().controlSize(.small) }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            if let errorText {
                errorBanner(errorText)
            }

            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView(
                    "Search for what they sent you",
                    systemImage: "music.magnifyingglass",
                    description: Text("Tip: you can also drag songs from the Spotify app onto a friend in the sidebar.")
                )
            } else if results.isEmpty && !searching {
                ContentUnavailableView.search(text: query)
            } else {
                List {
                    resultSection("Songs", results.tracks)
                    resultSection("Albums", results.albums)
                    resultSection("Artists", results.artists)
                }
                .listStyle(.inset)
            }
        }
        .onAppear { searchFocused = true }
        .task(id: query) { await runSearch() }
    }

    @ViewBuilder
    private func resultSection(_ title: String, _ items: [MusicItem]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { PickRow(item: $0, isPicked: isPicked($0)) { toggle($0) } }
            }
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            results = SearchResults()
            return
        }
        // If they pasted a link into search, treat it as a link.
        if SpotifyLink.containsLink(q) {
            linkText = q
            query = ""
            tab = .links
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        do {
            let found = try await spotify.search(q)
            guard !Task.isCancelled else { return }
            results = found
            errorText = nil
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: Now playing

    private var nowPlayingTab: some View {
        VStack(spacing: 16) {
            if let now = nowPlaying {
                Spacer()
                ArtworkView(url: now.item.imageURL, kind: .track, size: 180)
                VStack(spacing: 4) {
                    Text(now.item.name).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                    Text(now.item.subtitle).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if let rec = library.recommendation(forURI: now.item.uri) {
                        HStack(spacing: 4) {
                            Text("Already saved from")
                            PeopleCredit(ids: rec.personIDs)
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 40)
                Button {
                    toggle(now.item)
                } label: {
                    Label(isPicked(now.item) ? "Selected" : "Select this song",
                          systemImage: isPicked(now.item) ? "checkmark.circle.fill" : "plus.circle")
                }
                .controlSize(.large)
                Spacer()
            } else if !loadedNowPlaying {
                ProgressView()
            } else {
                ContentUnavailableView(
                    "Nothing's playing",
                    systemImage: "speaker.slash",
                    description: Text("Play the song in Spotify on any device, then refresh.")
                )
            }
            Button {
                Task { await loadNowPlaying() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity)
        .task { await loadNowPlaying() }
    }

    private func loadNowPlaying() async {
        do {
            nowPlaying = try await spotify.currentlyPlaying()
            if let now = nowPlaying, picked.isEmpty { picked = [now.item] }
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
        loadedNowPlaying = true
    }

    // MARK: Recently played

    private var recentTab: some View {
        VStack(spacing: 0) {
            if let errorText { errorBanner(errorText) }
            if loadingRecent && recent.isEmpty {
                ProgressView().frame(maxHeight: .infinity)
            } else if recent.isEmpty {
                ContentUnavailableView("No recent plays", systemImage: "clock",
                                       description: Text("Songs you play in Spotify show up here."))
            } else {
                List(recent) { play in
                    PickRow(item: play.item, isPicked: isPicked(play.item),
                            trailing: play.playedAt.formatted(.relative(presentation: .named))) { toggle($0) }
                }
                .listStyle(.inset)
            }
        }
        .task {
            guard recent.isEmpty else { return }
            loadingRecent = true
            defer { loadingRecent = false }
            do { recent = try await spotify.recentlyPlayed() } catch { errorText = error.localizedDescription }
        }
    }

    // MARK: Links

    private var linksTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Paste a message, a group chat, or a list of links. Spotifriend finds every Spotify link in it.")
                .font(.callout)
                .foregroundStyle(.secondary)
            TextEditor(text: $linkText)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                .frame(height: 96)
            HStack {
                Button {
                    linkText = NSPasteboard.general.string(forType: .string) ?? ""
                } label: {
                    Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                }
                if resolvingLinks { ProgressView().controlSize(.small) }
                Spacer()
                if !linkItems.isEmpty {
                    Text("Found \(linkItems.count)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let errorText { errorBanner(errorText).padding(.horizontal, -20) }
            List(linkItems) { item in
                PickRow(item: item, isPicked: isPicked(item)) { toggle($0) }
            }
            .listStyle(.inset)
        }
        .padding(.horizontal, 20)
        .task(id: linkText) { await resolveLinks() }
    }

    private func resolveLinks() async {
        let text = linkText
        guard SpotifyLink.containsLink(text) else {
            linkItems = []
            errorText = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : SpotifyError.invalidLink.localizedDescription
            return
        }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        resolvingLinks = true
        defer { resolvingLinks = false }
        do {
            let items = try await spotify.items(fromLinksIn: text)
            guard !Task.isCancelled else { return }
            linkItems = items
            for item in items where !isPicked(item) { picked.append(item) }
            errorText = nil
        } catch is CancellationError {
        } catch {
            errorText = error.localizedDescription
        }
    }

    // MARK: Credit pane

    private var creditPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            pickedStrip

            VStack(alignment: .leading, spacing: 6) {
                Text("Who put you on?").font(.headline)
                ScrollView {
                    FlowLayout(spacing: 6) {
                        ForEach(library.sortedPeople) { person in
                            PersonChip(person: person, isOn: selectedPeople.contains(person.id)) {
                                if let i = selectedPeople.firstIndex(of: person.id) {
                                    selectedPeople.remove(at: i)
                                } else {
                                    selectedPeople.append(person.id)
                                }
                            }
                        }
                        HStack(spacing: 4) {
                            Image(systemName: "person.badge.plus").foregroundStyle(.secondary)
                            TextField("New friend", text: $newFriendName)
                                .textFieldStyle(.plain)
                                .frame(width: 120)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    }
                    .padding(1)
                }
                .frame(maxHeight: 86)
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                TextField("Note (optional): where, when, why they sent it", text: $note)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $reaction) {
                    ForEach(Reaction.allCases, id: \.self) { r in
                        Label(r.label, systemImage: r.symbol).tag(r)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
                .help("Already heard it?")
            }

            HStack {
                if let hint = duplicateHint {
                    Label(hint, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle) { save() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
                    .help("Save (⌘↩)")
            }
        }
        .padding(20)
        .background(.background.secondary)
    }

    @ViewBuilder
    private var pickedStrip: some View {
        if picked.isEmpty {
            Text("Pick one or more things above.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(height: 30)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(picked) { item in
                        HStack(spacing: 6) {
                            ArtworkView(url: item.imageURL, kind: item.kind, size: 22)
                            Text(item.name).lineLimit(1).frame(maxWidth: 180, alignment: .leading)
                            Button { toggle(item) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .padding(.leading, 4)
                        .padding(.trailing, 9)
                        .padding(.vertical, 4)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                    }
                }
            }
            .frame(height: 30)
        }
    }

    private var trimmedNewFriend: String { newFriendName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSave: Bool { !picked.isEmpty && (!selectedPeople.isEmpty || !trimmedNewFriend.isEmpty) }

    private var saveTitle: String {
        picked.count > 1 ? "Save \(picked.count) Picks" : "Save"
    }

    private var duplicateHint: String? {
        let existing = picked.compactMap { library.recommendation(forURI: $0.uri) }
        guard !existing.isEmpty else { return nil }
        if existing.count == 1, picked.count == 1 {
            let names = PeopleCredit.names(library.people(existing[0].personIDs))
            return "Already saved from \(names). Saving adds the people you pick as well."
        }
        return "\(existing.count) of these are already saved. The people you pick will be credited too."
    }

    // MARK: Actions

    private func isPicked(_ item: MusicItem) -> Bool { picked.contains { $0.uri == item.uri } }

    private func toggle(_ item: MusicItem) {
        if let i = picked.firstIndex(where: { $0.uri == item.uri }) {
            picked.remove(at: i)
        } else {
            picked.append(item)
        }
    }

    private func setUp() {
        guard !didSetUp else { return }
        didSetUp = true
        selectedPeople = request.personIDs
        picked = request.items
        if let text = request.linkText {
            linkText = text
            tab = .links
        } else if let requested = request.tab {
            tab = requested
        } else if let clip = SpotifyLink.clipboardText() {
            // A Spotify link is on the clipboard: they probably just copied it from a chat.
            linkText = clip
            tab = .links
        }
    }

    private func save() {
        var ids = selectedPeople
        if !trimmedNewFriend.isEmpty {
            if let existing = library.people.first(where: { $0.name.caseInsensitiveCompare(trimmedNewFriend) == .orderedSame }) {
                if !ids.contains(existing.id) { ids.append(existing.id) }
            } else {
                ids.append(library.addPerson(name: trimmedNewFriend).id)
            }
        }
        guard !ids.isEmpty else { return }
        for item in picked {
            library.add(item, from: ids, note: note, reaction: reaction)
        }
        let names = library.people(ids).map(\.firstName).joined(separator: " & ")
        let what = picked.count == 1 ? "“\(picked[0].name)”" : "\(picked.count) picks"
        router.show("Saved \(what) from \(names)")
        dismiss()
    }

    private func errorBanner(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
    }
}

/// A selectable search/recent/link result.
private struct PickRow: View {
    let item: MusicItem
    let isPicked: Bool
    var trailing: String?
    let onToggle: (MusicItem) -> Void
    @Environment(LibraryStore.self) private var library

    var body: some View {
        HStack(spacing: 10) {
            ArtworkView(url: item.imageURL, kind: item.kind, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1)
                Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let rec = library.recommendation(forURI: item.uri) {
                HStack(spacing: 3) {
                    Text("from")
                    PeopleCredit(ids: rec.personIDs, avatarSize: 14)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(.tertiary)
            }
            if let duration = item.durationText {
                Text(duration).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
            }
            Image(systemName: isPicked ? "checkmark.circle.fill" : "plus.circle")
                .font(.title3)
                .foregroundStyle(isPicked ? Color.green : Color.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { onToggle(item) }
    }
}
