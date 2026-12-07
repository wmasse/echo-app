import SwiftUI

struct SidebarView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router
    @State private var personToDelete: Person?

    var body: some View {
        @Bindable var router = router
        List(selection: $router.selection) {
            Section {
                Label("Up Next", systemImage: "tray.full")
                    .badge(library.upNext.count)
                    .tag(SidebarItem.upNext)
                Label("All Music", systemImage: "music.note.list")
                    .badge(library.recommendations.count)
                    .tag(SidebarItem.all)
                Label("Insights", systemImage: "chart.bar.xaxis")
                    .tag(SidebarItem.insights)
            }

            Section {
                ForEach(library.sortedPeople) { person in
                    FriendRow(person: person)
                        .tag(SidebarItem.person(person.id))
                        .contextMenu {
                            Button("Add Music from \(person.firstName)…", systemImage: "plus") {
                                router.addRequest = AddRequest(personIDs: [person.id])
                            }
                            Button("Edit…", systemImage: "pencil") {
                                router.personEdit = PersonEditRequest(person: person)
                            }
                            Divider()
                            Button("Delete…", systemImage: "trash", role: .destructive) {
                                personToDelete = person
                            }
                        }
                }
                if library.people.isEmpty {
                    Button {
                        router.personEdit = PersonEditRequest()
                    } label: {
                        Label("Add your first friend", systemImage: "person.badge.plus")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                HStack {
                    Text("Friends")
                    Spacer()
                    Button {
                        router.personEdit = PersonEditRequest()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Add a friend (⇧⌘N)")
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarFooter()
        }
        .confirmationDialog(
            "Delete \(personToDelete?.name ?? "")?",
            isPresented: Binding(get: { personToDelete != nil }, set: { if !$0 { personToDelete = nil } }),
            presenting: personToDelete
        ) { person in
            Button("Delete", role: .destructive) {
                if router.selection == .person(person.id) { router.selection = .upNext }
                library.deletePerson(person.id)
            }
        } message: { person in
            let solo = library.soloRecommendationCount(for: person.id)
            Text(solo == 0
                 ? "Their name comes off any songs other friends also recommended."
                 : "\(solo) \(solo == 1 ? "pick" : "picks") only \(person.firstName) recommended will be removed too. This can't be undone.")
        }
    }
}

/// A friend in the sidebar. Drop songs from the Spotify app onto it to credit them.
private struct FriendRow: View {
    let person: Person
    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router
    @State private var dropTargeted = false

    var body: some View {
        HStack(spacing: 8) {
            PersonAvatar(person: person, size: 22)
            Text(person.name).lineLimit(1)
        }
        .badge(library.count(for: person.id))
        .padding(.vertical, 1)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(dropTargeted ? person.color.opacity(0.3) : .clear)
                .padding(-4)
        )
        .onDrop(of: [.url, .plainText], isTargeted: $dropTargeted) { providers in
            Task { await DropImporter.credit(providers, to: person, library: library, spotify: spotify, router: router) }
            return true
        }
    }
}

/// What's playing right now and who put you on to it, plus your Spotify account.
private struct SidebarFooter: View {
    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router
    @Environment(NowPlayingMonitor.self) private var monitor

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            if spotify.isSignedIn, let now = monitor.nowPlaying {
                nowPlayingCard(now)
                Divider()
            }
            accountRow
        }
        .background(.bar)
    }

    private func nowPlayingCard(_ now: NowPlaying) -> some View {
        HStack(spacing: 8) {
            ArtworkView(url: now.item.imageURL, kind: .track, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(now.item.name).font(.caption.weight(.semibold)).lineLimit(1)
                if let rec = monitor.currentRecommendation {
                    HStack(spacing: 3) {
                        Text("from")
                        PeopleCredit(ids: rec.personIDs, avatarSize: 12)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                } else {
                    Text(now.item.artistLine).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if monitor.currentRecommendation == nil {
                Button {
                    router.addMusic(tab: .nowPlaying, items: [now.item])
                } label: {
                    Image(systemName: "person.crop.circle.badge.plus")
                }
                .buttonStyle(.borderless)
                .help("Who put you on to this? Credit a friend.")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var accountRow: some View {
        HStack(spacing: 8) {
            if spotify.isSignedIn {
                Circle().fill(.green).frame(width: 7, height: 7)
                Text(spotify.profile?.displayName ?? "Spotify connected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Circle().fill(.orange).frame(width: 7, height: 7)
                Button("Connect Spotify") { router.showSpotifySetup = true }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            Spacer()
            SettingsLink {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
