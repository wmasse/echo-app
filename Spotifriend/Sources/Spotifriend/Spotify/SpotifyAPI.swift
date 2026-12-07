import AppKit
import Foundation

struct SearchResults {
    var tracks: [MusicItem] = []
    var albums: [MusicItem] = []
    var artists: [MusicItem] = []
    var isEmpty: Bool { tracks.isEmpty && albums.isEmpty && artists.isEmpty }
}

struct NowPlaying: Equatable {
    var item: MusicItem
    var isPlaying: Bool
    var progressMs: Int?
}

struct RecentPlay: Identifiable {
    var item: MusicItem
    var playedAt: Date
    var id: String { item.uri }
}

enum PlayResult {
    case playing(device: String?)
    case openedInSpotify
}

/// Spotify Web API endpoints, using the post–February 2026 paths
/// (`/me/library`, `/me/playlists`, `/playlists/{id}/items`).
extension SpotifyClient {
    // MARK: Search & lookup

    func search(_ text: String) async throws -> SearchResults {
        let response: SPSearchResponse = try await get("/search", query: [
            ("q", text),
            ("type", "track,album,artist"),
            ("limit", "10"),  // Development Mode max is 10.
        ])
        return SearchResults(
            tracks: response.tracks?.values.compactMap(\.musicItem) ?? [],
            albums: response.albums?.values.compactMap(\.musicItem) ?? [],
            artists: response.artists?.values.map(\.musicItem) ?? []
        )
    }

    func lookup(_ ref: SpotifyLink.Ref) async throws -> MusicItem {
        switch ref.kind {
        case .track:
            let track: SPTrack = try await get("/tracks/\(ref.id)")
            guard let item = track.musicItem else { throw SpotifyError.invalidLink }
            return item
        case .album:
            let album: SPAlbum = try await get("/albums/\(ref.id)")
            guard let item = album.musicItem else { throw SpotifyError.invalidLink }
            return item
        case .artist:
            let artist: SPArtist = try await get("/artists/\(ref.id)")
            return artist.musicItem
        case .playlist:
            let playlist: SPPlaylist = try await get("/playlists/\(ref.id)", query: [("fields", "id,name,images,owner(display_name)")])
            return playlist.musicItem
        }
    }

    /// Finds every Spotify link in a blob of text (a pasted group chat, say) and looks each one up.
    func items(fromLinksIn text: String) async throws -> [MusicItem] {
        var refs = SpotifyLink.refs(in: text)
        for short in SpotifyLink.shortLinks(in: text) {
            if let ref = await resolveShortLink(short), !refs.contains(ref) { refs.append(ref) }
        }
        var items: [MusicItem] = []
        var lastError: Error?
        for ref in refs {
            do { items.append(try await lookup(ref)) } catch { lastError = error }
        }
        if items.isEmpty, let lastError { throw lastError }
        return items
    }

    /// spotify.link / spoti.fi short links redirect to open.spotify.com.
    private func resolveShortLink(_ url: URL) async -> SpotifyLink.Ref? {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request) else { return nil }
        if let final = response.url?.absoluteString, let ref = SpotifyLink.refs(in: final).first { return ref }
        return SpotifyLink.refs(in: String(decoding: data.prefix(300_000), as: UTF8.self)).first
    }

    // MARK: Listening history

    func currentlyPlaying() async throws -> NowPlaying? {
        let data = try await send("GET", "/me/player/currently-playing")
        guard !data.isEmpty else { return nil }  // 204: nothing playing
        let current = try JSONDecoder().decode(SPCurrentlyPlaying.self, from: data)
        guard let item = current.item?.value?.musicItem else { return nil }
        return NowPlaying(item: item, isPlaying: current.is_playing ?? false, progressMs: current.progress_ms)
    }

    func recentlyPlayed() async throws -> [RecentPlay] {
        let response: SPRecentlyPlayed = try await get("/me/player/recently-played", query: [("limit", "50")])
        var seen = Set<String>()
        var plays: [RecentPlay] = []
        for entry in response.items.compactMap(\.value) {
            guard let item = entry.track.musicItem, !seen.contains(item.uri) else { continue }
            seen.insert(item.uri)
            plays.append(RecentPlay(item: item, playedAt: SpotifyDate.parse(entry.played_at) ?? Date()))
        }
        return plays
    }

    // MARK: Playback

    /// Plays one item (or a list of songs). If no device is active, wakes an idle one,
    /// and as a last resort opens the item in the Spotify app.
    @discardableResult
    func play(_ items: [MusicItem]) async throws -> PlayResult {
        guard let first = items.first else { return .playing(device: nil) }
        let trackURIs = items.filter { $0.kind == .track }.prefix(100).map(\.uri)
        let body: [String: Any] = (items.count == 1 && first.kind != .track) || trackURIs.isEmpty
            ? ["context_uri": first.uri]
            : ["uris": Array(trackURIs)]

        do {
            try await send("PUT", "/me/player/play", json: body)
            return .playing(device: nil)
        } catch SpotifyError.noActiveDevice {
            if let devices: SPDevices = try? await get("/me/player/devices"),
               let device = devices.devices.first(where: { $0.id != nil && $0.is_restricted != true }),
               let deviceID = device.id {
                try await send("PUT", "/me/player/play", query: [("device_id", deviceID)], json: body)
                return .playing(device: device.name)
            }
            Self.openInSpotify(first)
            return .openedInSpotify
        }
    }

    func addToQueue(_ item: MusicItem) async throws {
        try await send("POST", "/me/player/queue", query: [("uri", item.uri)])
    }

    static func openInSpotify(_ item: MusicItem) {
        openInSpotify(appURI: item.uri, webURL: item.webURL)
    }

    static func openInSpotify(appURI: String, webURL: URL) {
        if let appURL = URL(string: appURI), NSWorkspace.shared.urlForApplication(toOpen: appURL) != nil {
            NSWorkspace.shared.open(appURL)
        } else {
            NSWorkspace.shared.open(webURL)
        }
    }

    // MARK: Your Spotify library (the heart button)

    static func canSave(_ item: MusicItem) -> Bool { item.kind == .track || item.kind == .album }

    /// Refreshes the "saved in your library" cache for these URIs (40 per request).
    func refreshSaved(_ uris: [String], force: Bool = false) async {
        guard isSignedIn else { return }
        let wanted = uris.filter { uri in
            (uri.hasPrefix("spotify:track:") || uri.hasPrefix("spotify:album:")) && (force || savedInLibrary[uri] == nil)
        }
        for chunk in Array(Set(wanted)).chunked(into: 40) {
            guard let data = try? await send("GET", "/me/library/contains", query: [("uris", chunk.joined(separator: ","))]),
                  let flags = try? JSONDecoder().decode([Bool].self, from: data),
                  flags.count == chunk.count
            else { continue }
            for (uri, saved) in zip(chunk, flags) { savedInLibrary[uri] = saved }
        }
    }

    func setSaved(_ saved: Bool, uri: String) async throws {
        try await send(saved ? "PUT" : "DELETE", "/me/library", query: [("uris", uri)])
        savedInLibrary[uri] = saved
    }

    // MARK: Playlists

    /// Makes a Spotify playlist hold exactly these songs. Reuses `existingID` if it still works,
    /// otherwise creates a new private playlist. Returns the playlist ID.
    func syncPlaylist(existingID: String?, name: String, description: String, uris: [String]) async throws -> String {
        if let existingID {
            do {
                try await replacePlaylistItems(existingID, uris: uris)
                return existingID
            } catch SpotifyError.http(let status, _) where status == 403 || status == 404 {
                // Deleted or no longer ours: make a fresh one below.
            }
        }
        let created: SPPlaylist = try JSONDecoder().decode(
            SPPlaylist.self,
            from: try await send("POST", "/me/playlists", json: [
                "name": name,
                "description": description,
                "public": false,
            ])
        )
        try await replacePlaylistItems(created.id, uris: uris)
        return created.id
    }

    private func replacePlaylistItems(_ playlistID: String, uris: [String]) async throws {
        let chunks = uris.chunked(into: 100)
        try await send("PUT", "/playlists/\(playlistID)/items", json: ["uris": chunks.first ?? []])
        for chunk in chunks.dropFirst() {
            try await send("POST", "/playlists/\(playlistID)/items", json: ["uris": chunk])
        }
    }

    static func openPlaylist(_ id: String) {
        openInSpotify(appURI: "spotify:playlist:\(id)", webURL: URL(string: "https://open.spotify.com/playlist/\(id)")!)
    }
}
