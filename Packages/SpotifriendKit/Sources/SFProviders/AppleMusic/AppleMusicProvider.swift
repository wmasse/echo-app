import Foundation
import MusicKit
import SFCore
#if os(iOS)
import MediaPlayer
#endif

/// Apple Music through MusicKit. Every call fails soft: an unsigned build (no MusicKit developer token),
/// a missing subscription or a denied permission becomes an account state with a human message, and
/// the router falls back to the public catalog, previews or the Music app.
@MainActor
final class AppleMusicProvider {
    private static let disconnectedKey = "sf.appleMusic.disconnected"

    /// Set after a catalog call fails for a reason that won't fix itself (e.g. no developer token).
    private(set) var catalogProblem: String?
    private(set) var subscription: MusicSubscription?
    private(set) var isConnecting = false
    /// Songs we already resolved to MusicKit objects, by catalog ID (needed for the player).
    private var songCache: [String: Song] = [:]

    init() {
        if isAuthorized { Task { await refreshSubscription() } }
    }

    // MARK: Account

    /// The person said "disconnect" in our app. iOS keeps the permission, so we remember their choice.
    private var userDisconnected: Bool {
        get { UserDefaults.standard.bool(forKey: Self.disconnectedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.disconnectedKey) }
    }

    var isAuthorized: Bool { MusicAuthorization.currentStatus == .authorized }
    var isConnected: Bool { isAuthorized && !userDisconnected }
    /// Catalog requests (search, lookups, playback queue) need MusicKit's developer token (signed build).
    var canUseCatalog: Bool { isConnected && catalogProblem == nil }
    var canPlay: Bool { canUseCatalog && subscription?.canPlayCatalogContent != false }

    var account: MusicAccount {
        let state: MusicAccount.State
        if isConnecting { return MusicAccount(service: .appleMusic, state: .connecting) }
        switch MusicAuthorization.currentStatus {
        case .authorized where !userDisconnected:
            if let catalogProblem {
                state = .limited(displayName: "Apple Music", message: catalogProblem)
            } else if let subscription, !subscription.canPlayCatalogContent {
                state = .limited(displayName: "Apple Music", message: subscription.canBecomeSubscriber
                    ? "No Apple Music subscription, so songs play as 30-second previews."
                    : "Apple Music playback isn't available on this account. Songs play as previews.")
            } else {
                state = .connected(displayName: "Apple Music", imageURL: nil)
            }
        case .authorized, .notDetermined:
            state = .notConnected
        case .denied:
            state = .unavailable("Apple Music access is turned off. Turn it on in Settings › Privacy & Security › Media & Apple Music.")
        case .restricted:
            state = .unavailable("Apple Music is restricted on this device (Screen Time or a device profile).")
        @unknown default:
            state = .notConnected
        }
        return MusicAccount(service: .appleMusic, state: state)
    }

    func connect() async throws {
        isConnecting = true
        defer { isConnecting = false }
        let status = await MusicAuthorization.request()
        switch status {
        case .authorized:
            userDisconnected = false
            catalogProblem = nil
            await refreshSubscription()
            await probeCatalog()
        case .denied:
            throw MusicError.notConfigured("Apple Music access is turned off. Turn it on in Settings › Privacy & Security › Media & Apple Music.")
        case .restricted:
            throw MusicError.notConfigured("Apple Music is restricted on this device.")
        case .notDetermined:
            throw MusicError.cancelled
        @unknown default:
            throw MusicError.notConfigured("Apple Music isn't available.")
        }
    }

    func disconnect() {
        userDisconnected = true
        songCache = [:]
        stopIfPlaying()
    }

    func refreshSubscription() async {
        do {
            subscription = try await MusicSubscription.current
        } catch {
            note(error)
        }
    }

    /// One cheap catalog request so the account row can say up front if this build can't use the catalog.
    private func probeCatalog() async {
        var request = MusicCatalogSearchRequest(term: "a", types: [Song.self])
        request.limit = 1
        do { _ = try await request.response() } catch { note(error) }
    }

    /// Remembers errors that mean "this won't work in this build / on this account".
    private func note(_ error: Error) {
        if let message = Self.permanentProblem(error) { catalogProblem = message }
    }

    static func permanentProblem(_ error: Error) -> String? {
        if let token = error as? MusicTokenRequestError {
            switch token {
            case .developerTokenRequestFailed:
                return "This build of Spotifriend isn't signed for Apple Music yet, so it uses Apple's public catalog and previews."
            case .permissionDenied:
                return "Apple Music access is turned off in Settings."
            case .userNotSignedIn:
                return "Sign in to Apple Music in the Music app (or Settings) first."
            case .privacyAcknowledgementRequired:
                return "Open the Music app once and accept Apple's privacy notice."
            case .userTokenRevoked, .userTokenRequestFailed, .unknown:
                return nil
            @unknown default:
                return nil
            }
        }
        return nil
    }

    private func guardCatalog() throws {
        guard isConnected else { throw MusicError.notConnected(.appleMusic) }
        if let catalogProblem { throw MusicError.notConfigured(catalogProblem) }
    }

    private func run<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as MusicError {
            throw error
        } catch {
            note(error)
            if let catalogProblem { throw MusicError.notConfigured(catalogProblem) }
            throw MusicError.message(error.localizedDescription)
        }
    }

    // MARK: Catalog

    func search(_ term: String) async throws -> SearchResults {
        try guardCatalog()
        return try await run {
            var request = MusicCatalogSearchRequest(term: term, types: [Song.self, Album.self, Artist.self, Playlist.self])
            request.limit = 25
            let r = try await request.response()
            r.songs.forEach { songCache[$0.id.rawValue] = $0 }
            return SearchResults(
                tracks: r.songs.map(\.musicItem),
                albums: r.albums.map(\.musicItem),
                artists: r.artists.map(\.musicItem),
                playlists: r.playlists.map(\.musicItem)
            )
        }
    }

    /// Song with this ISRC, or nil (never throws: used by the matcher).
    func song(isrc: String) async -> SFCore.MusicItem? {
        guard canUseCatalog else { return nil }
        do {
            let request = MusicCatalogResourceRequest<Song>(matching: \.isrc, equalTo: isrc.uppercased())
            let songs = try await request.response().items
            guard let song = songs.first else { return nil }
            songCache[song.id.rawValue] = song
            var item = song.musicItem
            item.isrc = item.isrc ?? isrc.uppercased()
            return item
        } catch {
            note(error)
            return nil
        }
    }

    func lookup(kind: ItemKind, id: String) async throws -> SFCore.MusicItem? {
        try guardCatalog()
        return try await run {
            let itemID = MusicItemID(id)
            switch kind {
            case .track:
                return try await catalogSong(id).map(\.musicItem)
            case .album:
                return try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: itemID).response().items.first?.musicItem
            case .artist:
                return try await MusicCatalogResourceRequest<Artist>(matching: \.id, equalTo: itemID).response().items.first?.musicItem
            case .playlist:
                return try await MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: itemID).response().items.first?.musicItem
            }
        }
    }

    private func catalogSong(_ id: String) async throws -> Song? {
        if let cached = songCache[id] { return cached }
        let song = try await MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(id)).response().items.first
        if let song { songCache[id] = song }
        return song
    }

    // MARK: Library

    /// Library songs, most recently added first.
    func librarySongs(limit: Int) async throws -> [SFCore.MusicItem] {
        guard isConnected else { throw MusicError.notConnected(.appleMusic) }
        return try await run {
            var request = MusicLibraryRequest<Song>()
            request.sort(by: \.libraryAddedDate, ascending: false)
            request.limit = min(limit, 10_000)
            let response = try await request.response()
            return response.items.map(\.libraryItem)
        }
    }

    func recentlyPlayed() async throws -> [RecentPlay] {
        try guardCatalog()
        return try await run {
            var request = MusicRecentlyPlayedRequest<Song>()
            request.limit = 30
            let songs = try await request.response().items
            // Apple doesn't say when each was played; keep the order with nominal, decreasing times.
            let now = Date()
            return songs.enumerated().map { RecentPlay(item: $1.musicItem, playedAt: now.addingTimeInterval(Double(-$0) * 210)) }
        }
    }

    func addToLibrary(_ item: SFCore.MusicItem) async throws {
        try guardCatalog()
        #if os(iOS)
        try await run {
            guard let id = item.appleMusicID else { throw MusicError.notFound }
            switch item.kind {
            case .track:
                guard let song = try await catalogSong(id) else { throw MusicError.notFound }
                try await MusicLibrary.shared.add(song)
            case .album:
                guard let album = try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: MusicItemID(id)).response().items.first
                else { throw MusicError.notFound }
                try await MusicLibrary.shared.add(album)
            case .playlist:
                guard let playlist = try await MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: MusicItemID(id)).response().items.first
                else { throw MusicError.notFound }
                try await MusicLibrary.shared.add(playlist)
            case .artist:
                throw MusicError.message("Artists can't be added to an Apple Music library.")
            }
        }
        #else
        throw MusicError.notConfigured("Apple doesn't let Mac apps add to your Apple Music library yet. Add it from your iPhone or in the Music app.")
        #endif
    }

    /// Creates a library playlist, or replaces the songs of `existingID` if it's still there.
    func savePlaylist(existingID: String?, name: String, description: String, items: [SFCore.MusicItem]) async throws -> PlaylistRef {
        try guardCatalog()
        #if os(iOS)
        return try await run {
            var songs: [Song] = []
            for id in items.filter({ $0.kind == .track }).compactMap(\.appleMusicID) {
                if let song = try? await catalogSong(id) { songs.append(song) }
            }
            if let existingID {
                var request = MusicLibraryRequest<Playlist>()
                request.filter(matching: \.id, equalTo: MusicItemID(existingID))
                if let existing = try? await request.response().items.first {
                    let edited = try await MusicLibrary.shared.edit(existing, name: name, description: description, items: songs)
                    return PlaylistRef(service: .appleMusic, id: edited.id.rawValue, url: edited.url)
                }
            }
            let created = try await MusicLibrary.shared.createPlaylist(name: name, description: description, authorDisplayName: nil, items: songs)
            return PlaylistRef(service: .appleMusic, id: created.id.rawValue, url: created.url)
        }
        #else
        throw MusicError.notConfigured("Apple doesn't let Mac apps create Apple Music playlists yet. Save it from your iPhone, or save it to Spotify.")
        #endif
    }

    // MARK: Playback

    /// Plays catalog items in the app's own player. Needs a signed build and a subscription.
    func play(_ items: [SFCore.MusicItem]) async throws -> PlayResult {
        try guardCatalog()
        if subscription == nil { await refreshSubscription() }
        if subscription?.canPlayCatalogContent == false { throw MusicError.subscriptionRequired(.appleMusic) }
        return try await run {
            let player = ApplicationMusicPlayer.shared
            let ids = items.compactMap(\.appleMusicID)
            guard let first = items.first(where: { $0.appleMusicID != nil }), let firstID = first.appleMusicID else { throw MusicError.notFound }
            switch first.kind {
            case .track:
                var songs: [Song] = []
                for id in ids.prefix(100) { if let s = try? await catalogSong(id) { songs.append(s) } }
                guard !songs.isEmpty else { throw MusicError.notFound }
                player.queue = ApplicationMusicPlayer.Queue(for: songs)
            case .album:
                guard let album = try await MusicCatalogResourceRequest<Album>(matching: \.id, equalTo: MusicItemID(firstID)).response().items.first
                else { throw MusicError.notFound }
                player.queue = [album]
            case .playlist:
                guard let playlist = try await MusicCatalogResourceRequest<Playlist>(matching: \.id, equalTo: MusicItemID(firstID)).response().items.first
                else { throw MusicError.notFound }
                player.queue = [playlist]
            case .artist:
                guard let artist = try await MusicCatalogResourceRequest<Artist>(matching: \.id, equalTo: MusicItemID(firstID)).response().items.first?
                    .with([.topSongs]), let top = artist.topSongs, !top.isEmpty
                else { throw MusicError.notFound }
                player.queue = ApplicationMusicPlayer.Queue(for: top)
            }
            try await player.play()
            return .playing(device: nil)
        }
    }

    func enqueue(_ item: SFCore.MusicItem) async throws {
        try guardCatalog()
        try await run {
            guard item.kind == .track, let id = item.appleMusicID, let song = try await catalogSong(id) else { throw MusicError.notFound }
            let player = ApplicationMusicPlayer.shared
            if player.queue.entries.isEmpty {
                player.queue = [song]
                try await player.play()
            } else {
                try await player.queue.insert(song, position: .tail)
            }
        }
    }

    func stopIfPlaying() {
        guard isAuthorized else { return }
        let player = ApplicationMusicPlayer.shared
        if player.state.playbackStatus == .playing { player.pause() }
    }

    /// What our own player (or, on iPhone, the Music app) is playing.
    func nowPlaying() -> NowPlaying? {
        guard isConnected else { return nil }
        let player = ApplicationMusicPlayer.shared
        if player.state.playbackStatus == .playing || player.state.playbackStatus == .paused,
           let entry = player.queue.currentEntry, let item = entry.item {
            let musicItem: SFCore.MusicItem?
            switch item {
            case .song(let song): musicItem = song.musicItem
            default: musicItem = nil
            }
            if let musicItem {
                return NowPlaying(item: musicItem, isPlaying: player.state.playbackStatus == .playing,
                                  progressMs: Int(player.playbackTime * 1000), service: .appleMusic)
            }
        }
        #if os(iOS)
        return SystemPlayerBridge.nowPlaying()
        #else
        return nil
        #endif
    }

    func open(_ item: SFCore.MusicItem) {
        guard let id = item.appleMusicID else { return }
        let web = LinkParser.Link.appleMusic(kind: item.kind, id: id, storefront: nil).url
        let app = web.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "https://", with: "music://")) }
        ExternalOpener.open(appURL: app, webURL: web)
    }
}

#if os(iOS)
/// The system Music app's player via MediaPlayer. Works without a MusicKit developer token, so unsigned
/// iPhone builds can still read now playing and start catalog songs by store ID in the Music app.
@MainActor
enum SystemPlayerBridge {
    static var isAuthorized: Bool { MPMediaLibrary.authorizationStatus() == .authorized }

    static func nowPlaying() -> NowPlaying? {
        guard isAuthorized else { return nil }
        let player = MPMusicPlayerController.systemMusicPlayer
        guard let media = player.nowPlayingItem, let title = media.title else { return nil }
        let state = player.playbackState
        guard state == .playing || state == .paused || state == .interrupted else { return nil }
        let storeID = media.playbackStoreID
        let item = SFCore.MusicItem(
            kind: .track, name: title,
            artistNames: ITunes.splitArtists(media.artist),
            albumName: media.albumTitle,
            durationMs: media.playbackDuration > 0 ? Int(media.playbackDuration * 1000) : nil,
            appleMusicID: storeID.isEmpty || storeID == "0" ? nil : storeID
        )
        let time = player.currentPlaybackTime
        return NowPlaying(item: item, isPlaying: state == .playing,
                          progressMs: time.isFinite ? Int(time * 1000) : nil, service: .appleMusic)
    }

    /// Plays catalog songs in the Music app by store ID.
    static func play(storeIDs: [String]) -> Bool {
        guard isAuthorized, !storeIDs.isEmpty else { return false }
        let player = MPMusicPlayerController.systemMusicPlayer
        player.setQueue(with: storeIDs)
        player.play()
        return true
    }

    static func pause() {
        guard isAuthorized else { return }
        MPMusicPlayerController.systemMusicPlayer.pause()
    }
}
#endif

// MARK: - MusicKit → SFCore.MusicItem

extension Song {
    var musicItem: SFCore.MusicItem {
        SFCore.MusicItem(
            kind: .track, name: title, artistNames: ITunes.splitArtists(artistName),
            albumName: albumTitle,
            artworkURL: artwork?.url(width: 600, height: 600),
            durationMs: duration.map { Int($0 * 1000) },
            releaseYear: releaseDate.map { String(Calendar(identifier: .gregorian).component(.year, from: $0)) },
            isrc: isrc?.uppercased(),
            appleMusicID: id.rawValue,
            previewURL: previewAssets?.first?.url
        )
    }

    /// A library song: its ID is a library ID ("i.…"), not a catalog ID, so only keep catalog-looking IDs.
    var libraryItem: SFCore.MusicItem {
        var item = musicItem
        if !id.rawValue.allSatisfy(\.isNumber) { item.appleMusicID = nil }
        return item
    }
}

extension Album {
    var musicItem: SFCore.MusicItem {
        SFCore.MusicItem(
            kind: .album, name: title, artistNames: ITunes.splitArtists(artistName),
            artworkURL: artwork?.url(width: 600, height: 600),
            releaseYear: releaseDate.map { String(Calendar(identifier: .gregorian).component(.year, from: $0)) },
            appleMusicID: id.rawValue
        )
    }
}

extension Artist {
    var musicItem: SFCore.MusicItem {
        SFCore.MusicItem(kind: .artist, name: name, artistNames: [name], artworkURL: artwork?.url(width: 600, height: 600), appleMusicID: id.rawValue)
    }
}

extension Playlist {
    var musicItem: SFCore.MusicItem {
        SFCore.MusicItem(
            kind: .playlist, name: name, artistNames: curatorName.map { [$0] } ?? [],
            artworkURL: artwork?.url(width: 600, height: 600), appleMusicID: id.rawValue
        )
    }
}
