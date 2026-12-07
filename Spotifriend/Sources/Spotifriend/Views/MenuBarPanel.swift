import AppKit
import SwiftUI

/// The menu bar panel: shows what's playing and who put you on to it,
/// or lets you credit a friend in one click.
struct MenuBarPanel: View {
    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router
    @Environment(NowPlayingMonitor.self) private var monitor
    @Environment(\.openWindow) private var openWindow
    @State private var refreshing = false
    @State private var justCredited: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Spotifriend").font(.headline)
                Spacer()
                Button {
                    Task {
                        refreshing = true
                        await monitor.refreshNow()
                        refreshing = false
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(refreshing ? 360 : 0))
                        .animation(refreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: refreshing)
                }
                .buttonStyle(.borderless)
                .disabled(!spotify.isSignedIn)
                .help("Check what's playing")
            }

            if !spotify.isSignedIn {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect Spotify to see who put you on to what you're playing.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Set Up Spotify…") {
                        openMain()
                        router.showSpotifySetup = true
                    }
                }
            } else if let now = monitor.nowPlaying {
                nowPlaying(now)
            } else {
                Label("Nothing playing right now", systemImage: "speaker.slash")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                Button("Open Spotifriend") { openMain() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 310)
        .task { await monitor.refreshNow() }
    }

    @ViewBuilder
    private func nowPlaying(_ now: NowPlaying) -> some View {
        HStack(spacing: 12) {
            ArtworkView(url: now.item.imageURL, kind: .track, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(now.item.name).font(.body.weight(.semibold)).lineLimit(2)
                Text(now.item.artistLine).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                if !now.isPlaying {
                    Text("Paused").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }

        if let rec = library.recommendation(forURI: now.item.uri) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Text(justCredited == rec.id ? "Credited to" : "Put on by")
                        .foregroundStyle(.secondary)
                    PeopleCredit(ids: rec.personIDs, avatarSize: 18)
                        .fontWeight(.semibold)
                }
                .font(.callout)
                Text("Saved \(rec.addedAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                if !rec.note.isEmpty {
                    Text("“\(rec.note)”").font(.caption).italic().foregroundStyle(.secondary).lineLimit(3)
                }
                HStack(spacing: 6) {
                    ForEach([Reaction.heard, .loved, .notForMe], id: \.self) { reaction in
                        Button {
                            library.setReaction(reaction, for: rec.id)
                        } label: {
                            Label(reaction.shortLabel, systemImage: reaction.symbol)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule().fill(rec.reaction == reaction ? reaction.color.opacity(0.25) : Color.secondary.opacity(0.12))
                                )
                                .foregroundStyle(rec.reaction == reaction ? reaction.color : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Who put you on to this?").font(.callout.weight(.semibold))
                if library.people.isEmpty {
                    Text("You haven't added any friends yet.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        FlowLayout(spacing: 5) {
                            ForEach(library.sortedPeople) { person in
                                PersonChip(person: person, isOn: false) {
                                    library.add(now.item, from: [person.id], reaction: .heard)
                                    justCredited = library.recommendation(forURI: now.item.uri)?.id
                                }
                            }
                        }
                        .padding(1)
                    }
                    .frame(maxHeight: 110)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    openMain()
                    router.personEdit = PersonEditRequest(thenCredit: [now.item])
                } label: {
                    Label("New friend…", systemImage: "person.badge.plus")
                }
                .buttonStyle(.borderless)
                .font(.callout)
            }
        }
    }

    private func openMain() {
        openWindow(id: "main")
        NSApp.activate()
    }
}

/// The menu bar icon: lights up when a friend's pick is playing.
struct MenuBarLabel: View {
    let monitor: NowPlayingMonitor

    var body: some View {
        Image(systemName: monitor.currentRecommendation != nil ? "person.2.wave.2.fill" : "person.2.wave.2")
    }
}
