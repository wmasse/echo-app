import SwiftUI
import UniformTypeIdentifiers
import SFCore
import SFDesign
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Add what a friend put you on to: search (works with no account), what's playing, what you played
/// recently, or paste links / a whole group chat. Credit one or several friends and keep their words.
/// On Mac (and iPad) you can drop links anywhere on the sheet.
struct AddMusicSheet: View {
    let request: AddRequest

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var tab: AddTab
    @State private var creditIDs: [UUID]
    @State private var theirNote = ""
    @State private var selected: [MusicItem]
    @State private var sources: [String: PickSource] = [:]
    @State private var search = CatalogSearch()

    @State private var linkText: String
    @State private var linkItems: [MusicItem] = []
    @State private var linkState: LoadState = .idle
    @State private var recent: [RecentPlay] = []
    @State private var recentState: LoadState = .idle
    @State private var checkingNowPlaying = false

    @State private var newFriendName = ""
    @State private var addingFriend = false
    @State private var dropTargeted = false
    @State private var keyboardUp = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case newFriend, note, links }
    private enum LoadState: Equatable { case idle, loading, loaded, failed(String) }

    /// On a Mac the cursor can wait in the search field; on a phone the keyboard would hide "Who put you on?".
    #if os(macOS)
    private static let autofocusSearch = true
    #else
    private static let autofocusSearch = false
    #endif

    init(request: AddRequest) {
        self.request = request
        _tab = State(initialValue: request.tab ?? (request.linkText != nil ? .links : .search))
        _creditIDs = State(initialValue: request.friendIDs)
        _selected = State(initialValue: request.items)
        _linkText = State(initialValue: request.linkText ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    credit
                    if !selected.isEmpty { selectedStrip }
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        FilterChips(options: AddTab.allCases.map { (value: $0, label: $0.label) }, selection: $tab)
                        tabContent
                    }
                }
                .padding(.vertical, Theme.Space.m)
                .readableColumn(640)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AmbientBackground(creditColor, intensity: 0.22))
            .overlay { if dropTargeted { dropOverlay } }
            .onDrop(of: [.url, .plainText, .text], isTargeted: $dropTargeted, perform: handleDrop)
            .safeAreaInset(edge: .bottom) {
                // While typing on a phone the keyboard owns the bottom; the bar comes back when it goes.
                if !keyboardUp { addBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation(Theme.Motion.smooth) { keyboardUp = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(Theme.Motion.smooth) { keyboardUp = false }
            }
            #endif
            .navigationTitle("Add Music")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task(id: search.query) { await search.run(using: music) }
            .task(id: tab) { await loadTab() }
            .task(id: linkText) { await parseLinksDebounced() }
        }
        #if os(macOS)
        .frame(minWidth: 540, idealWidth: 600, minHeight: 640, idealHeight: 720)
        #endif
    }

    private var creditColor: Color { creditIDs.first.flatMap { library.friend($0)?.color } ?? Theme.accent }

    // MARK: Credit

    private var credit: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text("Who put you on?")
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: 0, lineSpacing: 0) {
                ForEach(library.sortedFriends) { f in
                    let on = creditIDs.contains(f.id)
                    Button { toggleCredit(f.id) } label: {
                        HStack(spacing: 6) {
                            FriendAvatar(f, size: 22)
                            Text(f.firstName)
                            if on { Image(systemName: "checkmark").imageScale(.small) }
                        }
                    }
                    .buttonStyle(InlineActionStyle(tint: on ? Theme.accent : Theme.inkSecondary, prominent: on))
                    .accessibilityLabel(f.name)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                if addingFriend {
                    HStack(spacing: 4) {
                        TextField("Name", text: $newFriendName)
                            .textFieldStyle(.plain)
                            .font(Theme.Typography.meta)
                            .frame(minWidth: 120, maxWidth: 180, minHeight: 44)
                            .focused($focus, equals: .newFriend)
                            .onSubmit(createFriend)
                            .submitLabel(.done)
                            #if os(iOS)
                            .textContentType(.name)
                            #endif
                        Button("Add", action: createFriend)
                            .buttonStyle(.inline)
                            .disabled(newFriendName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    .padding(.leading, 10)
                } else {
                    Button {
                        addingFriend = true
                        focus = .newFriend
                    } label: { ActionLabel(library.friends.isEmpty ? "Add who sent it" : "Someone new", symbol: "plus") }
                    .buttonStyle(.inline)
                }
            }
            .padding(.leading, -10)

            TextField(noteHint, text: $theirNote, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Theme.Typography.quote)
                .lineLimit(1...4)
                .focused($focus, equals: .note)
                .padding(Theme.Space.s)
                .background(Theme.hairline, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("Their note")
        }
    }

    private var noteHint: String {
        let names = joinedNames(library.friends(creditIDs))
        return names.isEmpty ? "What they said about it (optional)" : "What \(names) said about it (optional)"
    }

    private func toggleCredit(_ id: UUID) {
        Haptics.selection()
        withAnimation(Theme.Motion.smooth) {
            if let i = creditIDs.firstIndex(of: id) { creditIDs.remove(at: i) } else { creditIDs.append(id) }
        }
    }

    private func createFriend() {
        let name = newFriendName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { addingFriend = false; return }
        let f = library.addFriend(name: name)
        Haptics.success()
        withAnimation(Theme.Motion.delight) {
            creditIDs.append(f.id)
            newFriendName = ""
            addingFriend = false
        }
    }

    // MARK: Selected

    private var selectedStrip: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack {
                Text("\(selected.count) selected")
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.ink)
                Spacer()
                Button("Clear") { withAnimation(Theme.Motion.smooth) { selected.removeAll() } }
                    .buttonStyle(.inline(Theme.inkSecondary))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.Space.s) {
                    ForEach(selected) { item in
                        Button { toggle(item, source: .manual) } label: {
                            ArtworkView(item, size: 56)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 16))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.55))
                                        .offset(x: 5, y: -5)
                                }
                        }
                        .buttonStyle(TactileStyle(radius: 10, hoverFill: false))
                        .accessibilityLabel("Remove \(item.name) from selection")
                    }
                }
                .padding(.top, 6)
            }
            .scrollClipDisabled()
        }
    }

    // MARK: Tabs

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .search: searchTab
        case .nowPlaying: nowPlayingTab
        case .recent: recentTab
        case .links: linksTab
        }
    }

    private var searchTab: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            InlineSearchField(prompt: "Songs, albums, artists", text: $search.query, isSearching: search.isSearching, autofocus: Self.autofocusSearch && request.items.isEmpty && tab == .search)
            if !music.isAnyConnected {
                Label("Searching Apple’s public catalog, with 30-second previews. Connect a service to search your own.", systemImage: "info.circle")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkSecondary)
            }
            if search.query.isEmpty {
                TeachingEmptyState(symbol: "magnifyingglass", title: "Search for what they sent",
                                   message: "Or paste their message in Paste Links: we’ll pull out every song.")
            } else if let error = search.error {
                TeachingEmptyState(symbol: "wifi.exclamationmark", title: "Search didn’t work", message: error)
            } else if search.sections.isEmpty, !search.isSearching, search.lastQuery == search.query {
                TeachingEmptyState(symbol: "magnifyingglass", title: "Nothing for “\(search.query)”",
                                   message: "Check the spelling, or try just the artist.")
            } else {
                ForEach(search.sections, id: \.title) { section in
                    resultSection(section.title, items: section.items, source: .manual)
                }
            }
        }
    }

    private var nowPlayingTab: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let np = music.nowPlaying {
                Text(np.isPlaying ? "Playing on \(np.service.displayName)" : "Paused on \(np.service.displayName)")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkSecondary)
                resultRow(np.item, source: .nowPlaying, artSize: 64)
            } else if checkingNowPlaying {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else {
                TeachingEmptyState(symbol: "waveform", title: "Nothing playing",
                                   message: nowPlayingHelp) {
                    Button { Task { await checkNowPlaying() } } label: { ActionLabel("Check again", symbol: "arrow.clockwise") }
                        .buttonStyle(.inline)
                    if !music.isAnyConnected {
                        Button { connect() } label: { ActionLabel("Connect a service", symbol: "link") }
                            .buttonStyle(.inline)
                    }
                }
            }
        }
    }

    private var nowPlayingHelp: String {
        #if os(macOS)
        "Start a song in Spotify or Music on this Mac and it shows up here."
        #else
        music.isAnyConnected ? "Start a song in Spotify or Apple Music and it shows up here." : "Connect Spotify or Apple Music to see what’s playing."
        #endif
    }

    private var recentTab: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            switch recentState {
            case .loading, .idle:
                ProgressView().frame(maxWidth: .infinity).padding()
            case .failed(let message):
                TeachingEmptyState(symbol: "clock.arrow.circlepath", title: "Recently played needs an account", message: message) {
                    Button { connect() } label: { ActionLabel("Connect a service", symbol: "link") }
                        .buttonStyle(.inline)
                }
            case .loaded:
                if recent.isEmpty {
                    TeachingEmptyState(symbol: "clock.arrow.circlepath", title: "Nothing recent", message: "Songs you play show up here.")
                } else {
                    ForEach(recent) { play in
                        resultRow(play.item, source: .recentlyPlayed, caption: "\(play.item.artistLine) · \(When.ago(play.playedAt))")
                    }
                }
            }
        }
    }

    private var linksTab: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ZStack(alignment: .topLeading) {
                if linkText.isEmpty {
                    Text("Paste a link, a few links, or a whole group chat. We’ll find every Spotify and Apple Music song in it.")
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.inkTertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $linkText)
                    .font(Theme.Typography.body)
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .links)
                    .frame(minHeight: 120, maxHeight: 200)
                    .accessibilityLabel("Links or messages")
            }
            .padding(Theme.Space.xs)
            .background(Theme.hairline, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 0) {
                Button(action: pasteFromClipboard) { ActionLabel("Paste", symbol: "doc.on.clipboard") }
                    .buttonStyle(.inline)
                if !linkText.isEmpty {
                    Button { linkText = ""; linkItems = []; linkState = .idle } label: { ActionLabel("Clear", symbol: "xmark") }
                        .buttonStyle(.inline(Theme.inkSecondary))
                }
                Spacer()
                #if os(macOS)
                Text("or drop links here")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkTertiary)
                #endif
            }
            .padding(.leading, -10)

            switch linkState {
            case .loading:
                HStack(spacing: Theme.Space.xs) { ProgressView().controlSize(.small); Text("Finding songs…") }
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.inkSecondary)
            case .failed(let message):
                TeachingEmptyState(symbol: "link.badge.plus", title: "Couldn’t read those links", message: message)
            case .loaded where linkItems.isEmpty:
                TeachingEmptyState(symbol: "link", title: "No music links found",
                                   message: "We look for open.spotify.com, music.apple.com and song.link links.")
            case .loaded:
                resultSection("Found \(linkItems.count)", items: linkItems, source: .pastedLink)
            case .idle:
                EmptyView()
            }
        }
    }

    // MARK: Results

    private func resultSection(_ title: String, items: [MusicItem], source: PickSource) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack {
                Text(title).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                Spacer()
                let allOn = items.allSatisfy(isSelected)
                if items.count > 1 {
                    Button(allOn ? "Deselect all" : "Select all") {
                        withAnimation(Theme.Motion.smooth) {
                            if allOn { selected.removeAll { s in items.contains { $0.isSameItem(as: s) } } }
                            else { for i in items where !isSelected(i) { select(i, source: source) } }
                        }
                    }
                    .buttonStyle(.inline)
                }
            }
            ForEach(items) { resultRow($0, source: source) }
        }
    }

    private func resultRow(_ item: MusicItem, source: PickSource, caption: String? = nil, artSize: CGFloat = 48) -> some View {
        let on = isSelected(item)
        let existing = library.pick(matching: item)
        let previewing = music.previewing.map { $0.isSameItem(as: item) } ?? false
        let detail = caption ?? (existing.map { "Already from \(joinedNames(library.friends($0.friendIDs)))" } ?? item.subtitle)
        return HStack(spacing: Theme.Space.xs) {
            Button { toggle(item, source: source) } label: {
                MusicItemRowContent(item: item, artSize: artSize, caption: detail) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(on ? Theme.accent : Theme.inkTertiary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .buttonStyle(TactileStyle(radius: 12))
            .accessibilityLabel("\(item.name), \(item.subtitle)")
            .accessibilityValue(on ? "Selected" : "")
            .accessibilityAddTraits(on ? .isSelected : [])

            if item.kind == .track {
                Button {
                    PickActions(library: library, music: music, router: router).togglePreview(item)
                } label: {
                    Image(systemName: previewing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.inline)
                .accessibilityLabel(previewing ? "Stop preview" : "Preview \(item.name)")
            }
        }
    }

    private func isSelected(_ item: MusicItem) -> Bool { selected.contains { $0.isSameItem(as: item) } }

    private func toggle(_ item: MusicItem, source: PickSource) {
        Haptics.selection()
        withAnimation(Theme.Motion.smooth) {
            if isSelected(item) { selected.removeAll { $0.isSameItem(as: item) } } else { select(item, source: source) }
        }
    }

    private func select(_ item: MusicItem, source: PickSource) {
        guard !isSelected(item) else { return }
        selected.append(item)
        sources[item.id] = source
    }

    // MARK: Loading

    private func loadTab() async {
        switch tab {
        case .nowPlaying: await checkNowPlaying()
        case .recent:
            guard recentState != .loaded else { return }
            recentState = .loading
            do {
                recent = try await music.recentlyPlayed()
                recentState = .loaded
            } catch {
                recentState = .failed(error.localizedDescription)
            }
        case .links: if linkText.isEmpty { focus = .links }
        case .search: break
        }
    }

    private func checkNowPlaying() async {
        checkingNowPlaying = true
        await music.refreshNowPlaying()
        checkingNowPlaying = false
        if let np = music.nowPlaying, selected.isEmpty { select(np.item, source: .nowPlaying) }
    }

    private func parseLinksDebounced() async {
        let text = linkText
        guard text.contains("http") || text.contains("spotify:") else {
            if text.isEmpty { linkState = .idle; linkItems = [] }
            return
        }
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        linkState = .loading
        do {
            let items = try await music.items(fromLinksIn: text)
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.smooth) {
                linkItems = items
                linkState = .loaded
                for i in items { select(i, source: sources[i.id] ?? .pastedLink) }
            }
            if !items.isEmpty { Haptics.success() }
        } catch {
            guard !Task.isCancelled else { return }
            linkState = .failed(error.localizedDescription)
        }
    }

    private func pasteFromClipboard() {
        #if canImport(UIKit)
        let text = UIPasteboard.general.string
        #else
        let text = NSPasteboard.general.string(forType: .string)
        #endif
        guard let text, !text.isEmpty else {
            router.show("Nothing to paste", symbol: "doc.on.clipboard")
            return
        }
        linkText = linkText.isEmpty ? text : linkText + "\n" + text
    }

    private func connect() {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            router.showConnect = true
        }
    }

    // MARK: Drag & drop

    private var dropOverlay: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .background(Theme.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay {
                Label("Drop links to add them", systemImage: "link.badge.plus")
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.accent)
            }
            .padding(Theme.Space.m)
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for p in providers {
            if p.canLoadObject(ofClass: URL.self) {
                handled = true
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in appendDropped(url.absoluteString) }
                }
            } else if p.canLoadObject(ofClass: String.self) {
                handled = true
                _ = p.loadObject(ofClass: String.self) { text, _ in
                    guard let text else { return }
                    Task { @MainActor in appendDropped(text) }
                }
            }
        }
        return handled
    }

    private func appendDropped(_ text: String) {
        withAnimation(Theme.Motion.smooth) { tab = .links }
        linkText = linkText.isEmpty ? text : linkText + "\n" + text
        // Anything found from a drop is credited as dropped in.
        Task {
            if let items = try? await music.items(fromLinksIn: text) { for i in items { sources[i.id] = .dragAndDrop } }
        }
    }

    // MARK: Add

    private var addBar: some View {
        let count = selected.count
        let names = joinedNames(library.friends(creditIDs))
        let noun = count == 1 ? (selected.first?.kind.label.lowercased() ?? "song") : "\(count) \(selected.allSatisfy { $0.kind == .track } ? "songs" : "picks")"
        let title: String = {
            if count == 0 { return "Choose something to add" }
            if creditIDs.isEmpty { return "Choose who put you on" }
            return "Add \(count == 1 ? "1 \(noun)" : noun) from \(names)"
        }()
        return Button(action: save) {
            Text(title)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 30)
        }
        .buttonStyle(.inline(Theme.accent, prominent: true))
        .disabled(count == 0 || creditIDs.isEmpty)
        .keyboardShortcut(.return, modifiers: .command)
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, Theme.Space.xs)
        .glassEffect(.regular, in: Capsule(style: .continuous))
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.xs)
    }

    private func save() {
        guard !selected.isEmpty, !creditIDs.isEmpty else { return }
        let friends = creditIDs
        let note = theirNote.trimmingCharacters(in: .whitespacesAndNewlines)
        var addedIDs: [UUID] = []
        var credited = 0, already = 0
        for item in selected {
            switch library.add(item, from: friends, theirNote: note.isEmpty ? nil : note, source: sources[item.id] ?? .manual) {
            case .added(let id): addedIDs.append(id)
            case .credited: credited += 1
            case .alreadyCredited: already += 1
            }
        }
        Haptics.success()
        let names = joinedNames(library.friends(friends))
        var text: String
        if addedIDs.count == 1, let first = addedIDs.first, let p = library.pick(first) {
            text = "Added “\(p.item.name)” from \(names)"
        } else if !addedIDs.isEmpty {
            text = "Added \(addedIDs.count) from \(names)"
        } else if credited > 0 {
            text = "Credited \(names) on \(credited == 1 ? "1 pick" : "\(credited) picks")"
        } else {
            text = already == 1 ? "Already in your library" : "All already in your library"
        }
        if !addedIDs.isEmpty, credited > 0 { text += " · \(credited) credited" }
        let library = library
        router.show(text, symbol: "plus.circle.fill", actionTitle: addedIDs.isEmpty ? nil : "Undo", action: addedIDs.isEmpty ? nil : {
            for id in addedIDs { library.deletePick(id) }
        })

        // Fill in previews, artwork and cross-service IDs in the background.
        let items = selected
        let music = music
        Task {
            for item in items {
                let enriched = await music.enrich(item)
                if enriched != item, library.pick(matching: item) != nil { library.add(enriched, from: friends) }
            }
        }
        dismiss()
    }
}

#Preview("Search") {
    let s = AppServices.preview(connected: [])
    return AddMusicSheet(request: AddRequest(friendIDs: [s.library.friends[0].id]))
        .previewServices(s)
}

#Preview("Paste links") {
    let s = AppServices.preview()
    return AddMusicSheet(request: AddRequest(tab: .links, linkText: "maya: you NEED this https://open.spotify.com/track/abc"))
        .previewServices(s)
}
