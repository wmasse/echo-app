import SwiftUI

struct PersonDetailView: View {
    let personID: UUID
    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router
    @State private var dropTargeted = false

    var body: some View {
        if let person = library.person(personID) {
            VStack(spacing: 0) {
                PersonHeader(person: person)
                Divider()
                RecommendationListView(scope: .person(personID))
            }
            .navigationTitle(person.name)
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(person.color, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                        .background(person.color.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(Label("Drop to credit \(person.firstName)", systemImage: "plus.circle.fill")
                            .font(.title3.weight(.semibold))
                            .padding(12)
                            .background(.regularMaterial, in: Capsule()))
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.url, .plainText], isTargeted: $dropTargeted) { providers in
                Task { await DropImporter.credit(providers, to: person, library: library, spotify: spotify, router: router) }
                return true
            }
        } else {
            ContentUnavailableView("Friend not found", systemImage: "person.slash")
        }
    }
}

private struct PersonHeader: View {
    let person: Person
    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router
    @State private var syncing = false
    @State private var confirmDelete = false

    private var actions: MusicActions { MusicActions(spotify: spotify, router: router) }

    private var tracks: [MusicItem] {
        library.recommendations(for: person.id)
            .sorted { $0.addedAt > $1.addedAt }
            .map(\.item)
            .filter { $0.kind == .track }
    }

    var body: some View {
        let stats = library.stats(for: person)
        HStack(alignment: .top, spacing: 18) {
            PersonAvatar(person: person, size: 72)

            VStack(alignment: .leading, spacing: 8) {
                Text(person.name).font(.largeTitle.weight(.bold))
                if !person.notes.isEmpty {
                    Text(person.notes)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                HStack(spacing: 22) {
                    StatPill(value: "\(stats.total)", label: "saved")
                    StatPill(value: "\(stats.loved)", label: "loved")
                    if let hit = stats.hitRate {
                        StatPill(value: "\(Int((hit * 100).rounded()))%", label: "hit rate")
                            .help("Of the \(stats.reacted) picks you've reacted to, you loved \(stats.loved).")
                    }
                    StatPill(value: "\(stats.unheard)", label: "to hear")
                }
                .padding(.top, 2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        actions.play(tracks)
                    } label: {
                        Label("Play All", systemImage: "play.fill")
                    }
                    .disabled(tracks.isEmpty)

                    Button {
                        router.addRequest = AddRequest(personIDs: [person.id])
                    } label: {
                        Label("Add Music", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(person.color)

                    Menu {
                        Button("Edit \(person.firstName)…", systemImage: "pencil") {
                            router.personEdit = PersonEditRequest(person: person)
                        }
                        Button(person.playlistID == nil ? "Make Spotify Playlist" : "Sync Spotify Playlist",
                               systemImage: "arrow.triangle.2.circlepath") { syncPlaylist() }
                            .disabled(!spotify.isSignedIn || tracks.isEmpty)
                        if let id = person.playlistID {
                            Button("Open Playlist in Spotify", systemImage: "arrow.up.forward.app") {
                                SpotifyClient.openPlaylist(id)
                            }
                        }
                        Divider()
                        Button("Delete \(person.firstName)…", systemImage: "trash", role: .destructive) {
                            confirmDelete = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                }

                playlistStatus
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .background(
            LinearGradient(colors: [person.color.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom)
        )
        .confirmationDialog("Delete \(person.name)?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                library.deletePerson(person.id)
                router.selection = .upNext
            }
        } message: {
            let solo = library.soloRecommendationCount(for: person.id)
            Text(solo == 0
                 ? "Their name comes off any songs other friends also recommended."
                 : "\(solo) \(solo == 1 ? "pick" : "picks") only \(person.firstName) recommended will be removed too. This can't be undone.")
        }
    }

    @ViewBuilder
    private var playlistStatus: some View {
        if syncing {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Syncing playlist…").font(.caption).foregroundStyle(.secondary)
            }
        } else if let id = person.playlistID {
            HStack(spacing: 6) {
                Image(systemName: "music.note.list").foregroundStyle(.green)
                if let synced = person.playlistSyncedAt {
                    Text("Playlist synced \(synced.formatted(.relative(presentation: .named)))")
                } else {
                    Text("Has a Spotify playlist")
                }
                Button("Open") { SpotifyClient.openPlaylist(id) }.buttonStyle(.link)
                Button("Sync") { syncPlaylist() }.buttonStyle(.link).disabled(!spotify.isSignedIn)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else if spotify.isSignedIn, !tracks.isEmpty {
            Button {
                syncPlaylist()
            } label: {
                Label("Turn into a Spotify playlist", systemImage: "music.note.list")
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }

    private func syncPlaylist() {
        let songs = tracks
        guard !songs.isEmpty else { return }
        syncing = true
        Task {
            defer { syncing = false }
            do {
                let id = try await spotify.syncPlaylist(
                    existingID: person.playlistID,
                    name: "Put on by \(person.name)",
                    description: "Songs \(person.firstName) put me on to. Kept in sync by Spotifriend.",
                    uris: songs.map(\.uri)
                )
                library.setPlaylist(id, for: person.id)
                router.toast = Toast(
                    text: "Synced \(songs.count) \(songs.count == 1 ? "song" : "songs") to “Put on by \(person.name)”",
                    symbol: "music.note.list", actionTitle: "Open", action: { SpotifyClient.openPlaylist(id) }
                )
            } catch {
                router.show(error: error, title: "Couldn't sync the playlist")
            }
        }
    }
}

/// Handles songs dragged in from the Spotify app (or links dragged from anywhere).
@MainActor
enum DropImporter {
    static func credit(_ providers: [NSItemProvider], to person: Person,
                       library: LibraryStore, spotify: SpotifyClient, router: AppRouter) async {
        let text = await SpotifyLink.text(from: providers)
        guard SpotifyLink.containsLink(text) else {
            router.show(error: SpotifyError.invalidLink, title: "Nothing to add")
            return
        }
        guard spotify.isSignedIn else {
            router.show(error: SpotifyError.notSignedIn)
            return
        }
        do {
            let items = try await spotify.items(fromLinksIn: text)
            for item in items { library.add(item, from: [person.id]) }
            let what = items.count == 1 ? "“\(items[0].name)”" : "\(items.count) picks"
            router.show("Saved \(what) from \(person.firstName)")
        } catch {
            router.show(error: error, title: "Couldn't add that")
        }
    }
}
