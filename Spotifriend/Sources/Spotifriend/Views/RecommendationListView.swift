import SwiftUI

enum ListScope: Hashable {
    case upNext, all
    case person(UUID)
}

enum SortOrder: String, CaseIterable, Identifiable {
    case newest, oldest, title, artist
    var id: String { rawValue }
    var label: String {
        switch self {
        case .newest: "Newest First"
        case .oldest: "Oldest First"
        case .title: "Title"
        case .artist: "Artist"
        }
    }
}

struct RecommendationListView: View {
    let scope: ListScope

    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router
    @AppStorage("sortOrder") private var sort: SortOrder = .newest
    @State private var searchText = ""
    @State private var reactionFilter: Reaction?
    @State private var kindFilter: ItemKind?

    private var isPersonScope: Bool {
        if case .person = scope { return true }
        return false
    }

    private var base: [Recommendation] {
        switch scope {
        case .upNext: library.upNext
        case .all: library.recommendations
        case .person(let id): library.recommendations(for: id)
        }
    }

    private var visible: [Recommendation] {
        var recs = base
        if let reactionFilter, scope != .upNext { recs = recs.filter { $0.reaction == reactionFilter } }
        if let kindFilter { recs = recs.filter { $0.item.kind == kindFilter } }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            recs = recs.filter { rec in
                let names = library.people(rec.personIDs).map(\.name).joined(separator: " ")
                let haystack = [rec.item.name, rec.item.artistLine, rec.item.albumName ?? "", rec.note, names]
                return haystack.contains { $0.localizedCaseInsensitiveContains(query) }
            }
        }
        switch sort {
        case .newest: recs.sort { $0.addedAt > $1.addedAt }
        case .oldest: recs.sort { $0.addedAt < $1.addedAt }
        case .title: recs.sort { $0.item.name.localizedCaseInsensitiveCompare($1.item.name) == .orderedAscending }
        case .artist: recs.sort { $0.item.artistLine.localizedCaseInsensitiveCompare($1.item.artistLine) == .orderedAscending }
        }
        return recs
    }

    var body: some View {
        let recs = visible
        List {
            ForEach(recs) { rec in
                RecommendationRow(rec: rec, showPeople: !isPersonScope)
            }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds()
        .overlay { if recs.isEmpty { emptyState } }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search songs, artists, notes, friends")
        .toolbar {
            ToolbarItemGroup {
                filterMenu
                Picker("Sort", selection: $sort) {
                    ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .help("Sort order")
            }
        }
        .task(id: recs.map(\.item.uri)) {
            await spotify.refreshSaved(recs.map(\.item.uri))
        }
    }

    private var filterMenu: some View {
        Menu {
            if scope != .upNext {
                Picker("Reaction", selection: $reactionFilter) {
                    Text("Any Reaction").tag(Reaction?.none)
                    ForEach(Reaction.allCases, id: \.self) { r in
                        Label(r.label, systemImage: r.symbol).tag(Reaction?.some(r))
                    }
                }
                .pickerStyle(.inline)
            }
            Picker("Type", selection: $kindFilter) {
                Text("Everything").tag(ItemKind?.none)
                ForEach(ItemKind.allCases, id: \.self) { k in
                    Label(k.pluralLabel, systemImage: k.symbol).tag(ItemKind?.some(k))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Filter", systemImage: reactionFilter == nil && kindFilter == nil
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
        }
        .help("Filter")
    }

    @ViewBuilder
    private var emptyState: some View {
        if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else if reactionFilter != nil || kindFilter != nil {
            ContentUnavailableView("Nothing matches that filter", systemImage: "line.3.horizontal.decrease.circle")
        } else {
            switch scope {
            case .upNext where !library.recommendations.isEmpty:
                ContentUnavailableView(
                    "You're all caught up",
                    systemImage: "checkmark.circle",
                    description: Text("Everything your friends put you on to has been heard. Go ask them for more.")
                )
            case .person(let id):
                let name = library.person(id)?.firstName ?? "them"
                ContentUnavailableView {
                    Label("Nothing from \(name) yet", systemImage: "music.note")
                } description: {
                    Text("Add a song \(name) sent you, or drag one in from the Spotify app.")
                } actions: {
                    Button("Add Music from \(name)") { router.addRequest = AddRequest(personIDs: [id]) }
                        .buttonStyle(.borderedProminent)
                }
            default:
                ContentUnavailableView {
                    Label("Nobody's put you on yet", systemImage: "person.2.wave.2")
                } description: {
                    Text("When a friend sends you a song, save it here under their name so you never forget who showed you.")
                } actions: {
                    HStack {
                        Button("Add a Friend") { router.personEdit = PersonEditRequest() }
                        Button("Add Music") { router.addMusic() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }
}
