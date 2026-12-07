import Foundation
import SFCore

/// Spotify Web API: PKCE sign-in through `ASWebAuthenticationSession` (iOS + macOS), tokens in the
/// Keychain, single-flight refresh, a retry after 401 (refresh) and 429 (Retry-After), and the
/// endpoints the app uses, on the post–February 2026 paths (`/me/library`, `/me/playlists`,
/// `/playlists/{id}/items`, search limit 10).
@MainActor
final class SpotifyProvider {
    static let scopes = [
        "user-read-private",
        "user-read-currently-playing",
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-recently-played",
        "user-library-read",
        "user-library-modify",
        "playlist-read-private",
        "playlist-modify-private",
        "playlist-modify-public",
    ]

    struct Tokens: Codable {
        var accessToken: String
        var refreshToken: String
        var expiresAt: Date
        var scope: String?
    }

    struct Profile: Codable, Equatable {
        var id: String
        var displayName: String
        var imageURL: URL?
        var product: String?
    }

    /// An error straight from the Web API; mapped to `MusicError` before it leaves SFProviders.
    struct APIError: Error {
        var status: Int
        var reason: String
        var message: String
    }

    private struct SessionExpired: Error {}

    private static let tokensAccount = "spotify.tokens"
    private static let profileKey = "sf.spotify.profile"

    private(set) var tokens: Tokens?
    private(set) var profile: Profile?
    private(set) var isSigningIn = false
    /// Set when Spotify refuses this account (e.g. not on a Development Mode app's user list).
    private(set) var limitation: String?

    private var refreshTask: Task<Tokens, Error>?
    private let authenticator = WebAuthenticator()
    let session: URLSession

    init(session: URLSession? = nil) {
        self.session = session ?? {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 20
            return URLSession(configuration: config)
        }()
        tokens = Keychain.read(Self.tokensAccount).flatMap { try? JSONDecoder().decode(Tokens.self, from: $0) }
        if tokens != nil, let data = UserDefaults.standard.data(forKey: Self.profileKey) {
            profile = try? JSONDecoder().decode(Profile.self, from: data)
        }
    }

    var clientID: String? { AppConfig.spotifyClientID }
    var isConfigured: Bool { clientID != nil }
    var isSignedIn: Bool { tokens != nil }

    var account: MusicAccount {
        let state: MusicAccount.State
        if isSigningIn {
            state = .connecting
        } else if tokens != nil {
            let name = profile?.displayName ?? "Spotify"
            if let limitation {
                state = .limited(displayName: name, message: limitation)
            } else if let product = profile?.product, product != "premium" {
                state = .limited(displayName: name, message: "Playback control needs Spotify Premium. Everything else works.")
            } else {
                state = .connected(displayName: name, imageURL: profile?.imageURL)
            }
        } else if !isConfigured {
            state = .unavailable("Spotify sign-in isn't set up in this build. Spotify links still work.")
        } else {
            state = .notConnected
        }
        return MusicAccount(service: .spotify, state: state)
    }

    // MARK: Sign in / out

    func signIn() async throws {
        guard let clientID else {
            throw MusicError.notConfigured("Spotify sign-in isn't set up in this build (no Spotify client ID).")
        }
        let verifier = PKCE.makeVerifier()
        let state = UUID().uuidString
        guard let authURL = makeURL("https://accounts.spotify.com/authorize", [
            ("client_id", clientID),
            ("response_type", "code"),
            ("redirect_uri", AppConfig.spotifyRedirectURI),
            ("code_challenge_method", "S256"),
            ("code_challenge", PKCE.challenge(for: verifier)),
            ("state", state),
            ("scope", Self.scopes.joined(separator: " ")),
        ]) else { throw MusicError.notConfigured("Couldn't build the Spotify sign-in link.") }

        isSigningIn = true
        defer { isSigningIn = false }

        let callback: URL
        do {
            let scheme = URL(string: AppConfig.spotifyRedirectURI)?.scheme ?? "spotifriend"
            callback = try await authenticator.authenticate(url: authURL, callbackScheme: scheme)
        } catch is CancellationError {
            throw MusicError.cancelled
        } catch {
            throw MusicError.message("Spotify sign-in couldn't start: \(error.localizedDescription)")
        }

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") {
            throw error == "access_denied" ? MusicError.cancelled : MusicError.message("Spotify sign-in didn't go through (\(error)).")
        }
        guard value("state") == state else {
            throw MusicError.message("The sign-in response didn't match this request. Try connecting again.")
        }
        guard let code = value("code") else { throw MusicError.message("Spotify didn't send a sign-in code.") }

        let response = try await tokenRequest([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", AppConfig.spotifyRedirectURI),
            ("client_id", clientID),
            ("code_verifier", verifier),
        ])
        guard let refresh = response.refresh_token else {
            throw MusicError.message("Spotify didn't return a refresh token. Try connecting again.")
        }
        store(Tokens(
            accessToken: response.access_token,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expires_in)),
            scope: response.scope
        ))
        limitation = nil
        do {
            try await loadProfile()
        } catch let error as APIError where error.status == 403 {
            limitation = Self.devModeMessage
        }
    }

    func signOut() {
        authenticator.cancel()
        refreshTask?.cancel()
        refreshTask = nil
        tokens = nil
        profile = nil
        limitation = nil
        Keychain.delete(Self.tokensAccount)
        UserDefaults.standard.removeObject(forKey: Self.profileKey)
    }

    func loadProfile() async throws {
        let user: SPUser = try await get("/me")
        let profile = Profile(id: user.id, displayName: user.display_name ?? user.id, imageURL: user.images?.bestURL, product: user.product)
        self.profile = profile
        UserDefaults.standard.set(try? JSONEncoder().encode(profile), forKey: Self.profileKey)
    }

    nonisolated static let devModeMessage = "Spotify hasn't allowed this account yet (the app is in Development Mode). Links, previews and Apple Music still work."

    // MARK: Tokens

    private func store(_ tokens: Tokens) {
        self.tokens = tokens
        if let data = try? JSONEncoder().encode(tokens) { Keychain.write(data, account: Self.tokensAccount) }
    }

    private func tokenRequest(_ form: [(String, String)], refreshing: Bool = false) async throws -> SPTokenResponse {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(encodeQuery(form).utf8)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let err = try? JSONDecoder().decode(SPAuthError.self, from: data)
            if refreshing, err?.error == "invalid_grant" { throw SessionExpired() }
            let message = err?.error_description ?? err?.error ?? String(decoding: data, as: UTF8.self)
            if message.localizedCaseInsensitiveContains("redirect") {
                throw MusicError.notConfigured("Spotify says: \(message). Add \(AppConfig.spotifyRedirectURI) under Redirect URIs in the Spotify dashboard.")
            }
            throw MusicError.message("Spotify sign-in failed (\(status)): \(message)")
        }
        return try JSONDecoder().decode(SPTokenResponse.self, from: data)
    }

    private func accessToken() async throws -> String {
        guard let tokens else { throw MusicError.notConnected(.spotify) }
        if tokens.expiresAt.timeIntervalSinceNow > 60 { return tokens.accessToken }
        return try await refreshTokens().accessToken
    }

    /// Refreshes the access token. Concurrent callers share one refresh.
    private func refreshTokens() async throws -> Tokens {
        if let refreshTask { return try await refreshTask.value }
        guard let current = tokens, let clientID else { throw MusicError.notConnected(.spotify) }
        let task = Task { @MainActor () throws -> Tokens in
            let r = try await self.tokenRequest([
                ("grant_type", "refresh_token"),
                ("refresh_token", current.refreshToken),
                ("client_id", clientID),
            ], refreshing: true)
            return Tokens(
                accessToken: r.access_token,
                refreshToken: r.refresh_token ?? current.refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(r.expires_in)),
                scope: r.scope ?? current.scope
            )
        }
        refreshTask = task
        defer { if refreshTask == task { refreshTask = nil } }
        do {
            let fresh = try await task.value
            store(fresh)
            return fresh
        } catch is SessionExpired {
            signOut()
            throw MusicError.message("Your Spotify session expired. Connect Spotify again.")
        }
    }

    // MARK: Requests

    /// Sends an authenticated Web API request and returns the raw body.
    /// Retries once after refreshing on 401, and once after waiting out a 429's Retry-After (≤ 10s).
    @discardableResult
    func send(_ method: String, _ path: String, query: [(String, String)] = [], json: Any? = nil, retrying: Bool = true) async throws -> Data {
        let token = try await accessToken()
        guard let url = makeURL("https://api.spotify.com/v1" + path, query) else { throw MusicError.notFound }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if method != "GET" {
            request.httpBody = Data()
        }

        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        switch status {
        case 200..<300:
            if limitation == Self.devModeMessage { limitation = nil }
            return data
        case 401 where retrying:
            _ = try await refreshTokens()
            return try await send(method, path, query: query, json: json, retrying: false)
        case 429 where retrying:
            let retryAfter = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 2
            guard retryAfter <= 10 else { throw MusicError.rateLimited }
            try await Task.sleep(for: .seconds(max(retryAfter, 0.5)))
            return try await send(method, path, query: query, json: json, retrying: false)
        default:
            let body = try? JSONDecoder().decode(SPAPIError.self, from: data)
            let error = APIError(status: status, reason: body?.error.reason ?? "", message: body?.error.message ?? String(decoding: data.prefix(500), as: UTF8.self))
            if status == 403, path == "/me" || error.message.localizedCaseInsensitiveContains("user may not be registered") {
                limitation = Self.devModeMessage
            }
            throw error
        }
    }

    func get<T: Decodable>(_ path: String, query: [(String, String)] = []) async throws -> T {
        let data = try await send("GET", path, query: query)
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Runs a request and turns any failure into a `MusicError` the UI can show.
    func mapped<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch { throw Self.musicError(error) }
    }

    nonisolated static func musicError(_ error: Error) -> Error {
        switch error {
        case let e as APIError:
            if e.reason == "NO_ACTIVE_DEVICE" || e.message.localizedCaseInsensitiveContains("no active device") { return MusicError.noActiveDevice }
            if e.reason == "PREMIUM_REQUIRED" || e.message.localizedCaseInsensitiveContains("premium") { return MusicError.subscriptionRequired(.spotify) }
            if e.status == 429 { return MusicError.rateLimited }
            if e.status == 404 { return MusicError.notFound }
            if e.status == 403 { return MusicError.message(devModeMessage) }
            return MusicError.message("Spotify error \(e.status)\(e.message.isEmpty ? "" : ": \(e.message)")")
        case is CancellationError:
            return MusicError.cancelled
        case let e as URLError:
            return MusicError.message(e.localizedDescription)
        default:
            return error
        }
    }
}

// MARK: - Endpoints

extension SpotifyProvider {
    func search(_ text: String, types: String = "track,album,artist,playlist") async throws -> SearchResults {
        try await mapped {
            let response: SPSearchResponse = try await get("/search", query: [
                ("q", text), ("type", types), ("limit", "10"),  // Development Mode max is 10.
            ])
            return response.results
        }
    }

    func searchTracks(_ q: String) async throws -> [MusicItem] {
        try await search(q, types: "track").tracks
    }

    func lookup(kind: ItemKind, id: String) async throws -> MusicItem {
        try await mapped {
            switch kind {
            case .track:
                let track: SPTrack = try await get("/tracks/\(id)")
                guard let item = track.musicItem else { throw MusicError.notFound }
                return item
            case .album:
                let album: SPAlbum = try await get("/albums/\(id)")
                guard let item = album.musicItem else { throw MusicError.notFound }
                return item
            case .artist:
                let artist: SPArtist = try await get("/artists/\(id)")
                return artist.musicItem
            case .playlist:
                let playlist: SPPlaylist = try await get("/playlists/\(id)", query: [("fields", "id,name,images,owner(id,display_name)")])
                return playlist.musicItem
            }
        }
    }

    func currentlyPlaying() async throws -> NowPlaying? {
        try await mapped {
            let data = try await send("GET", "/me/player/currently-playing")
            guard !data.isEmpty else { return nil }  // 204: nothing playing
            let current = try JSONDecoder().decode(SPCurrentlyPlaying.self, from: data)
            guard let item = current.item?.value?.musicItem else { return nil }
            return NowPlaying(item: item, isPlaying: current.is_playing ?? false, progressMs: current.progress_ms, service: .spotify)
        }
    }

    func recentlyPlayed() async throws -> [RecentPlay] {
        try await mapped {
            let response: SPRecentlyPlayed = try await get("/me/player/recently-played", query: [("limit", "50")])
            return Self.recentPlays(response)
        }
    }

    static func recentPlays(_ response: SPRecentlyPlayed) -> [RecentPlay] {
        var seen = Set<String>()
        var plays: [RecentPlay] = []
        for entry in response.items.compactMap(\.value) {
            guard let item = entry.track.musicItem, seen.insert(item.id).inserted else { continue }
            plays.append(RecentPlay(item: item, playedAt: ISODate.parse(entry.played_at) ?? Date()))
        }
        return plays
    }

    /// Liked Songs, newest first, paged 50 at a time.
    func savedTracks(limit: Int) async throws -> [MusicItem] {
        try await mapped {
            var items: [MusicItem] = []
            var offset = 0
            while items.count < limit {
                let page: SPPage<SPSavedTrack> = try await get("/me/tracks", query: [("limit", "50"), ("offset", "\(offset)")])
                items += page.values.compactMap { $0.track?.musicItem }
                offset += 50
                if page.next == nil || (page.items ?? []).isEmpty { break }
            }
            return Array(items.prefix(limit))
        }
    }

    /// Plays songs (or one album/playlist/artist). With no active device it wakes an idle one; with
    /// none at all it opens the item in the Spotify app.
    func play(_ items: [MusicItem]) async throws -> PlayResult {
        let playable = items.filter { $0.spotifyID != nil }
        guard let first = playable.first, let firstURI = first.spotifyURI else { throw MusicError.notFound }
        let trackURIs = playable.filter { $0.kind == .track }.prefix(100).compactMap(\.spotifyURI)
        let body: [String: Any] = first.kind != .track || trackURIs.isEmpty
            ? ["context_uri": firstURI]
            : ["uris": Array(trackURIs)]

        do {
            try await send("PUT", "/me/player/play", json: body)
            return .playing(device: nil)
        } catch let error as APIError where Self.musicError(error) as? MusicError == .noActiveDevice || error.status == 404 {
            if let devices: SPDevices = try? await get("/me/player/devices"),
               let device = devices.devices.compactMap(\.value).first(where: { $0.id != nil && $0.is_restricted != true }),
               let deviceID = device.id {
                try await mapped { try await send("PUT", "/me/player/play", query: [("device_id", deviceID)], json: body) }
                return .playing(device: device.name)
            }
            open(first)
            return .openedInApp
        } catch {
            throw Self.musicError(error)
        }
    }

    func enqueue(_ item: MusicItem) async throws {
        guard let uri = item.spotifyURI, item.kind == .track else { throw MusicError.notFound }
        try await mapped { try await send("POST", "/me/player/queue", query: [("uri", uri)]) }
    }

    func pause() async {
        _ = try? await send("PUT", "/me/player/pause")
    }

    /// "Saved in your library?" for tracks and albums, 40 URIs per request.
    func contains(_ items: [MusicItem]) async -> [String: Bool] {
        let saveable = items.filter { ($0.kind == .track || $0.kind == .album) && $0.spotifyURI != nil }
        var out: [String: Bool] = [:]
        for chunk in saveable.chunked(into: 40) {
            let uris = chunk.compactMap(\.spotifyURI)
            guard let data = try? await send("GET", "/me/library/contains", query: [("uris", uris.joined(separator: ","))]),
                  let flags = try? JSONDecoder().decode([Bool].self, from: data),
                  flags.count == chunk.count
            else { continue }
            for (item, saved) in zip(chunk, flags) { out[item.id] = saved }
        }
        return out
    }

    func setSaved(_ saved: Bool, item: MusicItem) async throws {
        guard let uri = item.spotifyURI else { throw MusicError.notFound }
        try await mapped { try await send(saved ? "PUT" : "DELETE", "/me/library", query: [("uris", uri)]) }
    }

    /// Makes a playlist hold exactly these songs. Reuses `existingID` if it still works, else creates
    /// a new private playlist.
    func savePlaylist(existingID: String?, name: String, description: String, items: [MusicItem]) async throws -> PlaylistRef {
        let uris = items.filter { $0.kind == .track }.compactMap(\.spotifyURI)
        return try await mapped {
            if let existingID {
                do {
                    try await replacePlaylistItems(existingID, uris: uris)
                    return Self.playlistRef(existingID)
                } catch let error as APIError where error.status == 403 || error.status == 404 {
                    // Deleted or no longer ours: make a fresh one below.
                }
            }
            let data = try await send("POST", "/me/playlists", json: [
                "name": name,
                "description": String(description.prefix(300)),
                "public": false,
            ])
            let created = try JSONDecoder().decode(SPPlaylist.self, from: data)
            try await replacePlaylistItems(created.id, uris: uris)
            return Self.playlistRef(created.id)
        }
    }

    private func replacePlaylistItems(_ playlistID: String, uris: [String]) async throws {
        let chunks = uris.chunked(into: 100)
        try await send("PUT", "/playlists/\(playlistID)/items", json: ["uris": chunks.first ?? []])
        for chunk in chunks.dropFirst() {
            try await send("POST", "/playlists/\(playlistID)/items", json: ["uris": chunk])
        }
    }

    static func playlistRef(_ id: String) -> PlaylistRef {
        PlaylistRef(service: .spotify, id: id, url: URL(string: "https://open.spotify.com/playlist/\(id)"))
    }

    func open(_ item: MusicItem) {
        ExternalOpener.open(appURL: item.spotifyURI.flatMap(URL.init(string:)), webURL: item.spotifyWebURL)
    }
}
