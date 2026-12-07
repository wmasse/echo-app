import SwiftUI
import SFCore
import SFDesign

/// Every pick, filterable by friend, reaction, kind, rating and source; sortable and searchable;
/// swipe (iOS) or right-click to act; select many to react or remove at once, with undo.
struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router

    @State private var query = ""
    @State private var filter = PickFilter()
    @State private var sort: PickSort = .newest
    @State private var selection: Set<UUID> = []
    /// The list view's primary action (tap / double-click / Return) has no link to tap, so it pushes from here.
    @State private var openPickID: UUID?
    @AppStorage(CollectionStyle.storageKey) private var collectionStyle: CollectionStyle = .grid
    /// From friends (your picks) or yours (what you played and liked on your service).
    @AppStorage("library.scope") private var scope: LibraryScope = .friends
    #if os(iOS)
    @State private var editMode: EditMode = .inactive
    private var isSelecting: Bool { editMode.isEditing }
    #else
    private var isSelecting: Bool { !selection.isEmpty }
    #endif

    private var actions: PickActions { PickActions(library: library, music: music, router: router) }

    private var results: [Pick] {
        sort.apply(library.picks.filter { filter.matches($0) && matchesQuery($0) }, library: library)
    }

    var body: some View {
        let results = results
        Group {
            if scope == .yours {
                YourMusicLibrary(query: query)
            } else if collectionStyle == .grid { grid(results) } else { list(results) }
        }
        .pageBackground()
        .navigationTitle("Library")
        .searchable(text: $query, prompt: "Songs, artists, notes, friends")
        .toolbar { toolbar }
        #if os(iOS)
        .environment(\.editMode, $editMode)
        .onChange(of: editMode.isEditing) { _, editing in if !editing { selection = [] } }
        #endif
        .safeAreaInset(edge: .bottom) {
            if isSelecting { bulkBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(Theme.Motion.smooth, value: isSelecting)
        .navigationDestination(item: $openPickID) { PickDetailView(pickID: $0) }
        .onKeyPress(.delete) {
            guard !selection.isEmpty else { return .ignored }
            actions.delete(selection); selection = []
            return .handled
        }
    }

    // MARK: Grid / list

    /// Filters, then the count with the Grid · List toggle beside it.
    private func header(_ results: [Pick]) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            filterBar
            if !library.picks.isEmpty {
                HStack {
                    if !results.isEmpty {
                        Text(countLine(results.count))
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.inkSecondary)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: Theme.Space.s)
                    CollectionStyleToggle(style: $collectionStyle)
                        .padding(.trailing, -10)
                }
            }
        }
    }

    private func grid(_ results: [Pick]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                header(results)
                if library.picks.isEmpty {
                    emptyLibrary
                } else if results.isEmpty {
                    noMatches
                } else {
                    PickGrid(picks: results, isSelecting: isSelecting, selection: $selection)
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.xxxl)
        }
    }

    private func list(_ results: [Pick]) -> some View {
        List(selection: $selection) {
            header(results)
                .listRowInsets(EdgeInsets(top: 0, leading: Theme.Space.page, bottom: Theme.Space.xs, trailing: Theme.Space.page))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .selectionDisabled()

            if library.picks.isEmpty {
                emptyLibrary.plainRow().selectionDisabled()
            } else if results.isEmpty {
                noMatches.plainRow().selectionDisabled()
            } else {
                ForEach(results) { pick in
                    PickRowContent(pick: pick)
                        .tag(pick.id)
                        .listRowInsets(EdgeInsets(top: 4, leading: Theme.Space.page, bottom: 4, trailing: Theme.Space.page))
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(Theme.hairline)
                        #if os(iOS)
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button { actions.react(pick.reaction == .loved ? .unheard : .loved, to: pick.id, announce: true) } label: {
                                Label(pick.reaction == .loved ? "Unlove" : "Love", systemImage: "heart.fill")
                            }
                            .tint(Theme.loved)
                            Button { actions.react(pick.reaction == .heard ? .unheard : .heard, to: pick.id, announce: true) } label: {
                                Label("Heard", systemImage: "checkmark")
                            }
                            .tint(Theme.positive)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { actions.delete([pick.id]) } label: { Label("Remove", systemImage: "trash") }
                            Button { actions.react(.notForMe, to: pick.id, announce: true) } label: {
                                Label("Not for me", systemImage: "hand.thumbsdown")
                            }
                            .tint(.gray)
                        }
                        #endif
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: UUID.self) { ids in
            selectionMenu(ids)
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { openPickID = id }
        }
    }

    private func countLine(_ n: Int) -> String {
        let total = library.picks.count
        return n == total ? "\(total) pick\(total == 1 ? "" : "s")" : "\(n) of \(total)"
    }

    private func matchesQuery(_ p: Pick) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        if p.item.name.localizedCaseInsensitiveContains(q) || p.item.artistLine.localizedCaseInsensitiveContains(q) { return true }
        if p.item.albumName?.localizedCaseInsensitiveContains(q) == true { return true }
        if p.note.localizedCaseInsensitiveContains(q) || p.theirNote?.localizedCaseInsensitiveContains(q) == true { return true }
        return library.friends(p.friendIDs).contains { $0.name.localizedCaseInsensitiveContains(q) }
    }

    // MARK: Filters

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                filterMenu(title: filter.friendID.flatMap { library.friend($0)?.firstName } ?? "Friend", active: filter.friendID != nil) {
                    Picker("Friend", selection: $filter.friendID) {
                        Text("Anyone").tag(UUID?.none)
                        ForEach(library.sortedFriends) { f in Text(f.name).tag(Optional(f.id)) }
                    }
                }
                filterMenu(title: filter.reaction?.shortLabel ?? "Reaction", active: filter.reaction != nil) {
                    Picker("Reaction", selection: $filter.reaction) {
                        Text("Any").tag(Reaction?.none)
                        ForEach([Reaction.unheard, .loved, .heard, .notForMe], id: \.self) { r in
                            Label(r.label, systemImage: r.symbol).tag(Optional(r))
                        }
                    }
                }
                filterMenu(title: filter.kind?.pluralLabel ?? "Kind", active: filter.kind != nil) {
                    Picker("Kind", selection: $filter.kind) {
                        Text("Everything").tag(ItemKind?.none)
                        ForEach(ItemKind.allCases, id: \.self) { k in Label(k.pluralLabel, systemImage: k.symbol).tag(Optional(k)) }
                    }
                }
                filterMenu(title: filter.minRating.map { "\($0.formatted())★ +" } ?? "Rating", active: filter.minRating != nil) {
                    Picker("Rating", selection: $filter.minRating) {
                        Text("Any").tag(Double?.none)
                        ForEach([5.0, 4.5, 4, 3, 2], id: \.self) { r in Text(r == 5 ? "5 stars" : "\(r.formatted()) stars and up").tag(Optional(r)) }
                        Text("Not rated").tag(Optional(0.0))
                    }
                }
                filterMenu(title: filter.source?.label ?? "Source", active: filter.source != nil) {
                    Picker("Source", selection: $filter.source) {
                        Text("Anywhere").tag(PickSource?.none)
                        ForEach(PickSource.filterable, id: \.self) { s in Text(s.label).tag(Optional(s)) }
                    }
                }
                if filter.isActive {
                    Button { withAnimation(Theme.Motion.smooth) { filter = PickFilter() } } label: { ActionLabel("Clear", symbol: "xmark") }
                        .buttonStyle(.inline(Theme.inkSecondary))
                }
            }
            .padding(.leading, -10)
        }
        .scrollClipDisabled()
    }

    private func filterMenu<Content: View>(title: String, active: Bool, @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 3) {
                Text(title).lineLimit(1)
                Image(systemName: "chevron.down").imageScale(.small)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(InlineActionStyle(tint: active ? Theme.accent : Theme.inkSecondary, prominent: active))
        .fixedSize()
        .accessibilityValue(active ? title : "Any")
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Show", selection: $scope) {
                ForEach(LibraryScope.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(PickSort.allCases) { s in Label(s.label, systemImage: s.symbol).tag(s) }
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
        }
        #if os(iOS)
        ToolbarItem(placement: .primaryAction) {
            Button(isSelecting ? "Done" : "Select") {
                withAnimation(Theme.Motion.smooth) { editMode = isSelecting ? .inactive : .active }
            }
            .disabled(library.picks.isEmpty)
        }
        #endif
        ToolbarItem(placement: .primaryAction) {
            Button { router.addMusic() } label: { Label("Add Music", systemImage: "plus") }
        }
    }

    // MARK: Bulk actions

    private var bulkBar: some View {
        let ids = selection
        let none = ids.isEmpty
        return VStack(spacing: 0) {
            Text(none ? "Select picks" : "\(ids.count) selected")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.inkSecondary)
            HStack(spacing: 0) {
                bulkButton("Love", "heart", Theme.loved) { actions.react(.loved, to: ids); finishBulk() }
                bulkButton("Heard", "checkmark", Theme.positive) { actions.react(.heard, to: ids); finishBulk() }
                bulkButton("Pass", "hand.thumbsdown", Theme.inkSecondary) { actions.react(.notForMe, to: ids); finishBulk() }
                bulkButton("Mix", "dot.radiowaves.left.and.right", Theme.accent) {
                    actions.mix(from: library.picks.filter { ids.contains($0.id) }.map(\.item)); finishBulk()
                }
                bulkButton("Remove", "trash", Theme.loved) { actions.delete(ids); finishBulk() }
            }
            .disabled(none)
        }
        .padding(.vertical, Theme.Space.xs)
        .padding(.horizontal, Theme.Space.s)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.xs)
    }

    private func bulkButton(_ title: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                Text(title).font(Theme.Typography.caption)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.inline(tint))
    }

    private func finishBulk() {
        selection = []
        #if os(iOS)
        editMode = .inactive
        #endif
    }

    @ViewBuilder
    private func selectionMenu(_ ids: Set<UUID>) -> some View {
        if ids.count == 1, let id = ids.first, let pick = library.pick(id) {
            PickMenuItems(pick: pick)
        } else if !ids.isEmpty {
            Button { actions.react(.loved, to: ids) } label: { Label("Love \(ids.count)", systemImage: "heart") }
            Button { actions.react(.heard, to: ids) } label: { Label("Mark \(ids.count) Heard", systemImage: "checkmark") }
            Button { actions.react(.notForMe, to: ids) } label: { Label("Not for Me", systemImage: "hand.thumbsdown") }
            Button { actions.mix(from: library.picks.filter { ids.contains($0.id) }.map(\.item)) } label: {
                Label("Make a Mix From These", systemImage: "dot.radiowaves.left.and.right")
            }
            Divider()
            Button(role: .destructive) { actions.delete(ids); selection = [] } label: { Label("Remove \(ids.count)", systemImage: "trash") }
        }
    }

    // MARK: Empty states

    private var emptyLibrary: some View {
        TeachingEmptyState(symbol: "music.note.list", title: "Your library starts with a friend",
                           message: "Paste a group chat and we’ll find every song in it, or search for the last thing someone told you to hear.") {
            Button { router.addRequest = AddRequest(tab: .links) } label: { ActionLabel("Paste links", symbol: "link") }
                .buttonStyle(.inline)
            Button { router.addMusic(tab: .search) } label: { ActionLabel("Search", symbol: "magnifyingglass") }
                .buttonStyle(.inline)
        }
        .padding(.top, Theme.Space.xl)
    }

    private var noMatches: some View {
        TeachingEmptyState(symbol: "line.3.horizontal.decrease.circle", title: "No picks match",
                           message: query.isEmpty ? "Try loosening a filter." : "Nothing for “\(query)” with these filters.") {
            Button { withAnimation(Theme.Motion.smooth) { filter = PickFilter(); query = "" } } label: {
                ActionLabel("Clear filters", symbol: "xmark")
            }
            .buttonStyle(.inline)
        }
        .padding(.top, Theme.Space.l)
    }
}

private extension View {
    func plainRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: Theme.Space.page, bottom: 0, trailing: Theme.Space.page))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

// MARK: - Filter & sort

struct PickFilter: Equatable {
    var friendID: UUID?
    var reaction: Reaction?
    var kind: ItemKind?
    /// nil = any; 0 = not rated; otherwise at least this many stars.
    var minRating: Double?
    var source: PickSource?

    var isActive: Bool { self != PickFilter() }

    func matches(_ p: Pick) -> Bool {
        if let friendID, !p.friendIDs.contains(friendID) { return false }
        if let reaction, p.reaction != reaction { return false }
        if let kind, p.item.kind != kind { return false }
        if let minRating {
            if minRating == 0 { if p.rating != nil { return false } }
            else if (p.rating ?? 0) < minRating { return false }
        }
        if let source, p.source != source { return false }
        return true
    }
}

enum PickSort: String, CaseIterable, Identifiable {
    case newest, oldest, rating, title, artist, friend
    var id: String { rawValue }
    var label: String {
        switch self {
        case .newest: "Newest"
        case .oldest: "Oldest"
        case .rating: "Highest Rated"
        case .title: "Title"
        case .artist: "Artist"
        case .friend: "Friend"
        }
    }
    var symbol: String {
        switch self {
        case .newest: "arrow.down"
        case .oldest: "arrow.up"
        case .rating: "star"
        case .title: "textformat"
        case .artist: "music.mic"
        case .friend: "person"
        }
    }

    @MainActor
    func apply(_ picks: [Pick], library: LibraryStore) -> [Pick] {
        switch self {
        case .newest: return picks.sorted { $0.addedAt > $1.addedAt }
        case .oldest: return picks.sorted { $0.addedAt < $1.addedAt }
        case .rating: return picks.sorted { ($0.rating ?? -1, $0.addedAt) > ($1.rating ?? -1, $1.addedAt) }
        case .title: return picks.sorted { $0.item.name.localizedCaseInsensitiveCompare($1.item.name) == .orderedAscending }
        case .artist: return picks.sorted { $0.item.artistLine.localizedCaseInsensitiveCompare($1.item.artistLine) == .orderedAscending }
        case .friend:
            let names = Dictionary(uniqueKeysWithValues: library.friends.map { ($0.id, $0.name) })
            func key(_ p: Pick) -> String { p.friendIDs.first.flatMap { names[$0] } ?? "~" }
            return picks.sorted {
                let a = key($0), b = key($1)
                return a == b ? $0.addedAt > $1.addedAt : a.localizedCaseInsensitiveCompare(b) == .orderedAscending
            }
        }
    }
}

#Preview("Library") {
    let s = AppServices.preview()
    return NavigationStack { LibraryView() }
        .previewServices(s)
}

/// Library's two halves: what friends put you on to, and your own listening.
enum LibraryScope: String, CaseIterable, Identifiable {
    case friends, yours
    var id: String { rawValue }
    var label: String { self == .friends ? "From friends" : "Yours" }
}
