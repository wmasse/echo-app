import Foundation
import SFCore

/// The real `MusicBackend`: routes each call to Spotify, Apple Music or the keyless public catalog,
/// preferring the service asked for (or the one the person prefers), and falling back so every feature
/// does something useful with no account at all:
/// search → public catalog, play → 30s preview, now playing → Spotify API, then Apple Music's player,
/// then (Mac) the Spotify/Music desktop apps.
@MainActor
public final class LiveMusicBackend: MusicBackend {
    let catalog: PublicCatalog
    let spotify: SpotifyProvider
    let apple: AppleMusicProvider
    let matcher: Matcher
    let preview = PreviewPlayer()
    #if os(macOS)
    let desktop = MacNowPlayingBridge()
    #endif

    /// Where the last `play` went, so `enqueue` and `pause` act on the same thing.
    private enum Playback { case spotify, appleMusic, systemMusic, desktopSpotify, preview }
    private var lastPlayback: Playback?

    public init() {
        catalog = PublicCatalog()
        spotify = SpotifyProvider()
        apple = AppleMusicProvider()
        matcher = Matcher(catalog: catalog, spotify: spotify, apple: apple)
    }

    // MARK: Accounts

    public func accounts() -> [MusicAccount] { [spotify.account, apple.account] }

    public func connect(_ service: MusicService) async throws {
        switch service {
        case .spotify: try await spotify.signIn()
        case .appleMusic: try await apple.connect()
        }
    }

    public func disconnect(_ service: MusicService) {
        switch service {
        case .spotify:
            spotify.signOut()
            if lastPlayback == .spotify { lastPlayback = nil }
        case .appleMusic:
            apple.disconnect()
            if lastPlayback == .appleMusic { lastPlayback = nil }
        }
    }

    private var spotifyUsable: Bool { spotify.isSignedIn && spotify.limitation != SpotifyProvider.devModeMessage }

    /// The person's preferred service if it's connected, else whatever is connected.
    /// (MusicHub persists the preference under this key.)
    private var preferred: MusicService? {
        let connected = MusicService.allCases.filter(isConnected)
        if let raw = UserDefaults.standard.string(forKey: "preferredService"),
           let service = MusicService(rawValue: raw), connected.contains(service) { return service }
        return connected.first
    }

    private func isConnected(_ service: MusicService) -> Bool {
        service == .spotify ? spotifyUsable : apple.isConnected
    }

    /// Connected services, preferred first.
    private var connectedInOrder: [MusicService] {
        let all = MusicService.allCases.filter(isConnected)
        guard let p = preferred else { return all }
        return [p] + all.filter { $0 != p }
    }

    // MARK: Search & links

    public func search(_ query: String, preferring: MusicService?) async throws -> SearchResults {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return SearchResults() }

        // A pasted link "searches" for exactly that thing.
        if LinkParser.containsLink(q), let items = try? await items(fromLinksIn: q), !items.isEmpty {
            return SearchResults(
                tracks: items.filter { $0.kind == .track }, albums: items.filter { $0.kind == .album },
                artists: items.filter { $0.kind == .artist }, playlists: items.filter { $0.kind == .playlist })
        }

        var order: [MusicService] = []
        if let preferring, isConnected(preferring) { order.append(preferring) }
        order += connectedInOrder.filter { !order.contains($0) }

        for service in order {
            switch service {
            case .spotify:
                if let r = try? await spotify.search(q), !r.isEmpty { return r }
            case .appleMusic:
                if apple.canUseCatalog, let r = try? await apple.search(q), !r.isEmpty { return r }
            }
        }
        return try await catalog.search(q)
    }

    public func items(fromLinksIn text: String) async throws -> [MusicItem] {
        let links = LinkParser.links(in: text)
        guard !links.isEmpty else { return [] }
        var items: [MusicItem] = []
        var lastError: Error?
        // Sequential on purpose: the public APIs allow ~20 calls a minute, and order matters.
        for link in links {
            do {
                if let item = try await resolve(link), !items.contains(where: { $0.isSameItem(as: item) }) {
                    items.append(item)
                }
            } catch {
                lastError = error
            }
        }
        if items.isEmpty { throw lastError ?? MusicError.notFound }
        return items
    }

    private func resolve(_ link: LinkParser.Link) async throws -> MusicItem? {
        switch link {
        case .spotify(let kind, let id):
            if spotifyUsable, let item = try? await spotify.lookup(kind: kind, id: id) { return item }
            guard let item = await catalog.spotifyItem(kind: kind, id: id) else { throw MusicError.notFound }
            // No ISRC or preview without Spotify sign-in: borrow them from Apple's catalog.
            return kind == .track || kind == .album ? await matcher.enrich(item) : item

        case .spotifyShort(let url):
            guard let real = await catalog.resolveSpotifyShortLink(url) else { throw MusicError.notFound }
            return try await resolve(real)

        case .appleMusic(let kind, let id, _):
            if apple.canUseCatalog, let item = try? await apple.lookup(kind: kind, id: id) { return item }
            if kind != .playlist, let item = try await catalog.lookup(appleID: id) { return item }
            throw MusicError.notFound

        case .songLink(let url):
            guard let result = await catalog.songLink(for: url), let item = result.musicItem else { throw MusicError.notFound }
            return await matcher.enrich(item)
        }
    }

    public func enrich(_ item: MusicItem) async -> MusicItem { await matcher.enrich(item) }

    public func match(_ item: MusicItem, on service: MusicService) async -> MusicItem? {
        await matcher.match(item, on: service)
    }

    // MARK: Listening

    public func nowPlaying() async -> NowPlaying? {
        var paused: NowPlaying?
        func consider(_ np: NowPlaying?) -> NowPlaying? {
            guard let np else { return nil }
            if np.isPlaying { return np }
            if paused == nil { paused = np }
            return nil
        }

        if spotifyUsable, let np = consider((try? await spotify.currentlyPlaying()) ?? nil) { return np }
        if let np = consider(apple.nowPlaying()) { return np }
        #if os(macOS)
        if let np = consider(await desktop.nowPlaying()) { return np }
        #endif
        return paused
    }

    public func recentlyPlayed() async throws -> [RecentPlay] {
        var firstError: Error?
        for service in connectedInOrder {
            do {
                switch service {
                case .spotify: return try await spotify.recentlyPlayed()
                case .appleMusic: return try await apple.recentlyPlayed()
                }
            } catch {
                firstError = firstError ?? error
            }
        }
        throw firstError ?? MusicError.notConfigured("Connect Spotify or Apple Music to see what you've played lately.")
    }

    public func librarySongs(limit: Int) async throws -> [MusicItem] {
        var out: [MusicItem] = []
        var firstError: Error?
        for service in connectedInOrder where out.count < limit {
            do {
                let songs = try await service == .spotify ? spotify.savedTracks(limit: limit) : apple.librarySongs(limit: limit)
                for song in songs where !out.contains(where: { $0.isSameItem(as: song) }) { out.append(song) }
            } catch {
                firstError = firstError ?? error
            }
        }
        if out.isEmpty, let firstError { throw firstError }
        if out.isEmpty, connectedInOrder.isEmpty {
            throw MusicError.notConfigured("Connect Spotify or Apple Music to use your library.")
        }
        return Array(out.prefix(limit))
    }

    // MARK: Playback

    public func play(_ items: [MusicItem], on service: MusicService?) async throws -> PlayResult {
        guard !items.isEmpty else { throw MusicError.notFound }
        preview.stop()

        if let service, isConnected(service) {
            do {
                switch service {
                case .spotify: return try await playOnSpotify(items)
                case .appleMusic: return try await playOnAppleMusic(items)
                }
            } catch MusicError.cancelled {
                throw MusicError.cancelled
            } catch {
                // Fall through to previews / the app, but keep a reason worth showing if those fail too.
                if let result = await playPreviewOrOpen(items, preferring: service) { return result }
                throw error
            }
        }
        if let result = await playPreviewOrOpen(items, preferring: service) { return result }
        throw MusicError.notFound
    }

    private func playOnSpotify(_ items: [MusicItem]) async throws -> PlayResult {
        let resolved = await withIDs(items, on: .spotify)
        guard !resolved.isEmpty else { throw MusicError.notFound }
        do {
            let result = try await spotify.play(resolved)
            lastPlayback = .spotify
            return result
        } catch MusicError.subscriptionRequired(.spotify) {
            // Free accounts can't be remote-controlled; the desktop app (Mac) or the app itself can still play.
            #if os(macOS)
            if let uri = resolved.first?.spotifyURI, await desktop.playInSpotify(uri: uri) {
                lastPlayback = .desktopSpotify
                return .playing(device: "Spotify on this Mac")
            }
            #endif
            spotify.open(resolved[0])
            return .openedInApp
        }
    }

    private func playOnAppleMusic(_ items: [MusicItem]) async throws -> PlayResult {
        let resolved = await withIDs(items, on: .appleMusic)
        guard !resolved.isEmpty else { throw MusicError.notFound }
        if apple.canPlay {
            let result = try await apple.play(resolved)
            lastPlayback = .appleMusic
            return result
        }
        #if os(iOS)
        // Unsigned build or no MusicKit token: the Music app can still play catalog songs by store ID.
        if apple.subscription?.canPlayCatalogContent != false,
           SystemPlayerBridge.play(storeIDs: resolved.filter { $0.kind == .track }.compactMap(\.appleMusicID)) {
            lastPlayback = .systemMusic
            return .playing(device: "Music")
        }
        #endif
        throw apple.catalogProblem.map { MusicError.notConfigured($0) } ?? MusicError.subscriptionRequired(.appleMusic)
    }

    /// Plays 30s previews in the app; if nothing has one, opens the first item in a music app.
    private func playPreviewOrOpen(_ items: [MusicItem], preferring service: MusicService?) async -> PlayResult? {
        var withPreviews: [MusicItem] = []
        for item in items.prefix(50) where item.kind == .track {
            let full = item.previewURL == nil ? await matcher.enrich(item) : item
            if full.previewURL != nil { withPreviews.append(full) }
            if withPreviews.count >= 25 { break }
        }
        if preview.play(withPreviews) {
            lastPlayback = .preview
            return .playingPreview
        }
        guard let first = items.first else { return nil }
        let target = service ?? (first.spotifyID != nil ? .spotify : first.appleMusicID != nil ? .appleMusic : nil)
        guard target != nil || first.spotifyID != nil || first.appleMusicID != nil else { return nil }
        open(first, in: target)
        return .openedInApp
    }

    /// The items that exist on `service`, with that service's IDs filled in.
    private func withIDs(_ items: [MusicItem], on service: MusicService) async -> [MusicItem] {
        var out: [MusicItem] = []
        for item in items.prefix(100) {
            if item.serviceID(service) != nil { out.append(item) }
            else if let m = await matcher.match(item, on: service) { out.append(m) }
        }
        return out
    }

    public func enqueue(_ item: MusicItem) async throws {
        switch lastPlayback {
        case .preview?:
            let full = item.previewURL == nil ? await matcher.enrich(item) : item
            if preview.enqueue(full) { return }
        case .appleMusic?:
            if let m = await matcher.match(item, on: .appleMusic) { return try await apple.enqueue(m) }
        default:
            break
        }
        for service in connectedInOrder {
            guard let m = await matcher.match(item, on: service) else { continue }
            switch service {
            case .spotify: return try await spotify.enqueue(m)
            case .appleMusic where apple.canPlay: return try await apple.enqueue(m)
            default: continue
            }
        }
        let full = item.previewURL == nil ? await matcher.enrich(item) : item
        if preview.current != nil, preview.enqueue(full) { return }
        throw connectedInOrder.isEmpty
            ? MusicError.notConfigured("Connect Spotify or Apple Music to queue songs.")
            : MusicError.notFound
    }

    /// Stops a preview if one is playing; otherwise pauses whatever we last started.
    public func pause() async {
        if preview.current != nil {
            preview.stop()
            if lastPlayback == .preview { lastPlayback = nil }
            return
        }
        switch lastPlayback {
        case .spotify?: await spotify.pause()
        case .appleMusic?: apple.stopIfPlaying()
        case .systemMusic?:
            #if os(iOS)
            SystemPlayerBridge.pause()
            #endif
        case .desktopSpotify?:
            #if os(macOS)
            await desktop.pause()
            #endif
        case .preview?, nil: break
        }
    }

    // MARK: Library

    public func isSaved(_ items: [MusicItem]) async -> [String: Bool] {
        guard spotifyUsable else { return [:] }  // MusicKit can't tell whether a catalog song is in your library.
        return await spotify.contains(items)
    }

    public func setSaved(_ saved: Bool, item: MusicItem) async throws {
        guard let service = preferred else {
            throw MusicError.notConfigured("Connect Spotify or Apple Music to save songs.")
        }
        guard let target = await matcher.match(item, on: service) else {
            throw MusicError.message("Couldn't find “\(item.name)” on \(service.displayName).")
        }
        switch service {
        case .spotify:
            try await spotify.setSaved(saved, item: target)
        case .appleMusic:
            guard saved else {
                throw MusicError.message("Apple Music doesn't let apps remove songs from your library. Remove it in the Music app.")
            }
            try await apple.addToLibrary(target)
        }
    }

    public func savePlaylist(existingID: String?, name: String, description: String, items: [MusicItem], on service: MusicService) async throws -> PlaylistRef {
        guard isConnected(service) else { throw MusicError.notConnected(service) }
        let resolved = await withIDs(items.filter { $0.kind == .track }, on: service)
        guard !resolved.isEmpty || items.isEmpty else {
            throw MusicError.message("None of these songs are on \(service.displayName).")
        }
        switch service {
        case .spotify: return try await spotify.savePlaylist(existingID: existingID, name: name, description: description, items: resolved)
        case .appleMusic: return try await apple.savePlaylist(existingID: existingID, name: name, description: description, items: resolved)
        }
    }

    // MARK: Links

    public func open(_ item: MusicItem, in service: MusicService?) {
        let target = service.flatMap { item.serviceID($0) != nil ? $0 : nil }
            ?? (item.spotifyID != nil ? .spotify : item.appleMusicID != nil ? .appleMusic : nil)
        switch target {
        case .spotify?:
            spotify.open(item)
        case .appleMusic?:
            apple.open(item)
        case nil:
            // No IDs at all: search for it in the service they use.
            let term = MatchScoring.searchTerm(for: item)
            if (service ?? preferred) == .spotify {
                ExternalOpener.open(appURL: URL(string: "spotify:search:\(term.urlEncoded)"),
                                    webURL: URL(string: "https://open.spotify.com/search/\(term.urlEncoded)"))
            } else {
                ExternalOpener.open(appURL: nil, webURL: makeURL("https://music.apple.com/\(Storefront.country)/search", [("term", term)]))
            }
            // Resolve it in the background so the next open is direct.
            Task { _ = await matcher.enrich(item) }
        }
    }

    public func shareURL(for item: MusicItem) -> URL? {
        Self.shareURL(for: item, cached: catalog.cachedSongLink(spotifyID: item.spotifyID, appleMusicID: item.appleMusicID))
    }

    /// song.link's page if we've seen it, else song.link's direct `/s/` (Spotify) or `/i/` (Apple) form,
    /// which opens on whichever service the person uses; artists and playlists get the service's own URL.
    static func shareURL(for item: MusicItem, cached: SongLinkResult?) -> URL? {
        if let cached, cached.kind == item.kind { return cached.pageURL }
        let host: String? = item.kind == .track ? "song.link" : item.kind == .album ? "album.link" : nil
        if let host {
            if let id = item.spotifyID { return URL(string: "https://\(host)/s/\(id)") }
            if let id = item.appleMusicID, id.allSatisfy(\.isNumber) { return URL(string: "https://\(host)/i/\(id)") }
        }
        if let url = item.spotifyWebURL { return url }
        if let id = item.appleMusicID { return LinkParser.Link.appleMusic(kind: item.kind, id: id, storefront: nil).url }
        return nil
    }
}
