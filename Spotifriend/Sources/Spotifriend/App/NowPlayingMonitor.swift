import Foundation
import Observation

/// Keeps an eye on what you're playing in Spotify (every 15s) so the app can tell you
/// who put you on to the current song, and tick songs off as "heard" once you've played them.
@MainActor
@Observable
final class NowPlayingMonitor {
    static let autoMarkHeardKey = "autoMarkHeard"
    static let pollInterval: Duration = .seconds(15)
    /// How far into a song counts as having heard it.
    static let heardAfterMs = 30_000

    private(set) var nowPlaying: NowPlaying?
    private(set) var lastChecked: Date?

    @ObservationIgnored private let spotify: SpotifyClient
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var caughtUp = false
    /// Called with short messages worth showing the user ("Marked 3 songs as heard").
    @ObservationIgnored var onNotice: ((String) -> Void)?

    init(spotify: SpotifyClient, library: LibraryStore) {
        self.spotify = spotify
        self.library = library
    }

    var autoMarkHeard: Bool {
        UserDefaults.standard.object(forKey: Self.autoMarkHeardKey) as? Bool ?? true
    }

    /// The saved recommendation for whatever's playing, if a friend put you on to it.
    var currentRecommendation: Recommendation? {
        nowPlaying.flatMap { library.recommendation(forURI: $0.item.uri) }
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshNow()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    func refreshNow() async {
        guard spotify.isSignedIn else {
            nowPlaying = nil
            caughtUp = false
            return
        }
        if !caughtUp {
            caughtUp = true
            if spotify.profile == nil { try? await spotify.loadProfile() }
            await catchUpOnRecentListening()
        }
        do {
            let current = try await spotify.currentlyPlaying()
            nowPlaying = current
            lastChecked = Date()
            if autoMarkHeard, let current, (current.progressMs ?? 0) >= Self.heardAfterMs {
                let changed = library.markHeard(uris: [current.item.uri])
                if let rec = changed.first {
                    let names = library.people(rec.personIDs).map(\.firstName).joined(separator: " & ")
                    onNotice?("Marked “\(rec.item.name)” from \(names) as heard")
                }
            }
        } catch {
            // Offline, Spotify hiccup, etc. Just try again next tick.
        }
    }

    /// On launch (and after connecting), tick off anything you've played recently.
    private func catchUpOnRecentListening() async {
        guard autoMarkHeard, !library.upNext.isEmpty,
              let recent = try? await spotify.recentlyPlayed()
        else { return }
        let changed = library.markHeard(uris: Set(recent.map(\.item.uri)))
        if !changed.isEmpty {
            onNotice?("Marked \(changed.count) \(changed.count == 1 ? "song" : "songs") as heard from your recent listening")
        }
    }
}
