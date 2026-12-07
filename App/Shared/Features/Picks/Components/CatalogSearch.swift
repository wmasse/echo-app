import SwiftUI
import SFCore
import SFDesign

/// Debounced catalog search shared by Add Music and the song picker. Works with no service
/// connected: MusicHub falls back to Apple's public catalog.
@MainActor
@Observable
final class CatalogSearch {
    var query = ""
    private(set) var results = SearchResults()
    private(set) var isSearching = false
    private(set) var error: String?
    private(set) var lastQuery = ""

    /// Call from `.task(id: query)`.
    func run(using music: MusicHub) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            results = SearchResults(); error = nil; lastQuery = ""; isSearching = false
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            let r = try await music.search(q)
            guard !Task.isCancelled else { return }
            results = r; error = nil; lastQuery = q
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    /// Results in display order with section titles.
    var sections: [(title: String, items: [MusicItem])] {
        [("Songs", results.tracks), ("Albums", results.albums), ("Artists", results.artists), ("Playlists", results.playlists)]
            .filter { !$0.1.isEmpty }
            .map { (title: $0.0, items: $0.1) }
    }
}

/// A search field that sits in the page: a magnifier, the text, a clear glyph.
struct InlineSearchField: View {
    let prompt: String
    @Binding var text: String
    var isSearching = false
    @FocusState private var focused: Bool
    var autofocus = false

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.inkTertiary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.Typography.body)
                .focused($focused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                #endif
            if isSearching {
                ProgressView().controlSize(.small)
            } else if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkTertiary)
                }
                .buttonStyle(.plain)
                .frame(width: 32, height: 32)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Theme.Space.s)
        .frame(minHeight: 44)
        .background(Theme.hairline, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onAppear { if autofocus { focused = true } }
    }
}

/// Pick one song (to send a friend): what's playing, what you loved, or search.
struct SongPickerSheet: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(\.dismiss) private var dismiss
    let title: String
    let onPick: (MusicItem) -> Void
    @State private var search = CatalogSearch()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    InlineSearchField(prompt: "Search songs, albums, artists", text: $search.query, isSearching: search.isSearching, autofocus: false)
                    if search.query.isEmpty {
                        if let np = music.nowPlaying {
                            PageSection("Playing now") { row(np.item) }
                        }
                        let loved = library.loved.sorted { ($0.reactedAt ?? $0.addedAt) > ($1.reactedAt ?? $1.addedAt) }
                        if !loved.isEmpty {
                            PageSection("You loved") {
                                VStack(spacing: Theme.Space.xs) { ForEach(loved.prefix(12)) { row($0.item) } }
                            }
                        }
                    } else if let error = search.error {
                        TeachingEmptyState(symbol: "wifi.exclamationmark", title: "Search didn’t work", message: error)
                    } else {
                        ForEach(search.sections, id: \.title) { section in
                            PageSection(section.title) {
                                VStack(spacing: Theme.Space.xs) { ForEach(section.items) { row($0) } }
                            }
                        }
                        if search.sections.isEmpty, !search.isSearching, search.lastQuery == search.query {
                            TeachingEmptyState(symbol: "magnifyingglass", title: "Nothing for “\(search.query)”", message: "Try the artist’s name, or paste a link instead.")
                        }
                    }
                }
                .padding(.vertical, Theme.Space.m)
                .readableColumn(620)
            }
            .pageBackground()
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: search.query) { await search.run(using: music) }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }

    private func row(_ item: MusicItem) -> some View {
        Button {
            Haptics.tap()
            onPick(item)
            dismiss()
        } label: {
            MusicItemRowContent(item: item) {
                Image(systemName: "paperplane").foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
        }
        .buttonStyle(TactileStyle(radius: 12))
        .accessibilityLabel("\(item.name) by \(item.artistLine)")
    }
}
