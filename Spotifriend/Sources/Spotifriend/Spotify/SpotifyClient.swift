import AppKit
import Foundation
import Observation

enum SpotifyConfig {
    /// Register exactly this in your Spotify app's Redirect URIs.
    static let redirectPort: UInt16 = 43821
    static let redirectURI = "http://127.0.0.1:43821/callback"
    static let dashboardURL = URL(string: "https://developer.spotify.com/dashboard")!
    static let clientIDDefaultsKey = "spotifyClientID"

    static let scopes = [
        "user-read-currently-playing",
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-recently-played",
        "user-library-read",
        "user-library-modify",
        "user-follow-read",
        "user-follow-modify",
        "playlist-read-private",
        "playlist-modify-private",
        "playlist-modify-public",
    ]
}

struct SpotifyTokens: Codable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var scope: String?
}

struct SpotifyProfile: Codable, Equatable {
    var id: String
    var displayName: String
    var imageURL: URL?
}

enum SpotifyError: LocalizedError {
    case missingClientID
    case notSignedIn
    case sessionExpired
    case noActiveDevice
    case premiumRequired
    case authorizationDenied(String)
    case stateMismatch
    case rateLimited
    case invalidLink
    case http(status: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .missingClientID:
            return "Add your Spotify Client ID in Settings first."
        case .notSignedIn:
            return "Connect your Spotify account first."
        case .sessionExpired:
            return "Your Spotify session expired. Connect again from Settings."
        case .noActiveDevice:
            return "Open Spotify on any device, then try again."
        case .premiumRequired:
            return "That needs Spotify Premium."
        case .authorizationDenied(let reason):
            return reason == "access_denied"
                ? "You didn't allow access on Spotify's page."
                : "Spotify sign-in didn't go through (\(reason))."
        case .stateMismatch:
            return "The sign-in response didn't match this request. Try connecting again."
        case .rateLimited:
            return "Spotify asked us to slow down. Try again in a moment."
        case .invalidLink:
            return "Couldn't find a Spotify song, album, artist or playlist link in that."
        case .http(let status, let message):
            if status == 403 {
                return "Spotify refused the request (\(message.isEmpty ? "403" : message)). If your Spotify app is in Development Mode, make sure your account is added under User Management in the developer dashboard, and that the app owner has Premium."
            }
            if message.localizedCaseInsensitiveContains("redirect") {
                return "Spotify says: \(message). Check that \(SpotifyConfig.redirectURI) is listed exactly under Redirect URIs in your Spotify app."
            }
            return "Spotify error \(status)\(message.isEmpty ? "" : ": \(message)")"
        }
    }
}

/// Talks to Spotify: sign-in (PKCE + loopback redirect), token refresh, and authenticated requests.
/// Endpoint wrappers live in SpotifyAPI.swift.
@MainActor
@Observable
final class SpotifyClient {
    private(set) var clientID: String
    private(set) var tokens: SpotifyTokens?
    private(set) var profile: SpotifyProfile?
    private(set) var isSigningIn = false
    /// Cache of "is this in my Spotify library?" keyed by URI.
    var savedInLibrary: [String: Bool] = [:]

    @ObservationIgnored private var server: LoopbackServer?
    @ObservationIgnored private var refreshTask: Task<SpotifyTokens, Error>?
    @ObservationIgnored let session: URLSession

    var isConfigured: Bool { !clientID.isEmpty }
    var isSignedIn: Bool { tokens != nil }

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        clientID = UserDefaults.standard.string(forKey: SpotifyConfig.clientIDDefaultsKey) ?? ""
        let savedTokens = Keychain.read("tokens").flatMap { try? JSONDecoder().decode(SpotifyTokens.self, from: $0) }
        tokens = savedTokens
        if savedTokens != nil, let data = UserDefaults.standard.data(forKey: "spotifyProfile") {
            profile = try? JSONDecoder().decode(SpotifyProfile.self, from: data)
        }
    }

    // MARK: Setup

    func setClientID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != clientID else { return }
        if isSignedIn { signOut() }
        clientID = trimmed
        UserDefaults.standard.set(trimmed, forKey: SpotifyConfig.clientIDDefaultsKey)
    }

    // MARK: Sign in / out

    /// Opens the browser to Spotify's consent page and waits for the redirect back to 127.0.0.1.
    func signIn() async throws {
        guard isConfigured else { throw SpotifyError.missingClientID }
        server?.cancel()

        let verifier = PKCE.makeVerifier()
        let state = UUID().uuidString
        let authURL = URL(string: "https://accounts.spotify.com/authorize?" + encodeQuery([
            ("client_id", clientID),
            ("response_type", "code"),
            ("redirect_uri", SpotifyConfig.redirectURI),
            ("code_challenge_method", "S256"),
            ("code_challenge", PKCE.challenge(for: verifier)),
            ("state", state),
            ("scope", SpotifyConfig.scopes.joined(separator: " ")),
        ]))!

        let server = LoopbackServer(port: SpotifyConfig.redirectPort)
        self.server = server
        isSigningIn = true
        defer {
            isSigningIn = false
            if self.server === server { self.server = nil }
        }

        let callback = try await server.waitForCallback(timeout: 300) {
            DispatchQueue.main.async { NSWorkspace.shared.open(authURL) }
        }

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") { throw SpotifyError.authorizationDenied(error) }
        guard value("state") == state else { throw SpotifyError.stateMismatch }
        guard let code = value("code") else { throw SpotifyError.authorizationDenied("no code returned") }

        let response = try await tokenRequest([
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", SpotifyConfig.redirectURI),
            ("client_id", clientID),
            ("code_verifier", verifier),
        ])
        guard let refresh = response.refresh_token else {
            throw SpotifyError.authorizationDenied("Spotify didn't return a refresh token")
        }
        store(SpotifyTokens(
            accessToken: response.access_token,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expires_in)),
            scope: response.scope
        ))
        try? await loadProfile()
    }

    func cancelSignIn() { server?.cancel() }

    func signOut() {
        tokens = nil
        profile = nil
        savedInLibrary = [:]
        Keychain.delete("tokens")
        UserDefaults.standard.removeObject(forKey: "spotifyProfile")
    }

    func loadProfile() async throws {
        let user: SPUser = try await get("/me")
        let profile = SpotifyProfile(id: user.id, displayName: user.display_name ?? user.id, imageURL: user.images?.bestURL)
        self.profile = profile
        UserDefaults.standard.set(try? JSONEncoder().encode(profile), forKey: "spotifyProfile")
    }

    // MARK: Tokens

    private func store(_ tokens: SpotifyTokens) {
        self.tokens = tokens
        if let data = try? JSONEncoder().encode(tokens) { Keychain.write(data, account: "tokens") }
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
            if refreshing, err?.error == "invalid_grant" { throw SpotifyError.sessionExpired }
            let message = err?.error_description ?? err?.error ?? String(decoding: data, as: UTF8.self)
            throw SpotifyError.http(status: status, message: message)
        }
        return try JSONDecoder().decode(SPTokenResponse.self, from: data)
    }

    private func accessToken() async throws -> String {
        guard let tokens else { throw SpotifyError.notSignedIn }
        if tokens.expiresAt.timeIntervalSinceNow > 60 { return tokens.accessToken }
        return try await refreshTokens().accessToken
    }

    /// Refreshes the access token. Concurrent callers share a single refresh.
    private func refreshTokens() async throws -> SpotifyTokens {
        if let refreshTask { return try await refreshTask.value }
        guard let current = tokens else { throw SpotifyError.notSignedIn }
        let clientID = clientID
        let task = Task { () throws -> SpotifyTokens in
            let r = try await self.tokenRequest([
                ("grant_type", "refresh_token"),
                ("refresh_token", current.refreshToken),
                ("client_id", clientID),
            ], refreshing: true)
            return SpotifyTokens(
                accessToken: r.access_token,
                refreshToken: r.refresh_token ?? current.refreshToken,
                expiresAt: Date().addingTimeInterval(TimeInterval(r.expires_in)),
                scope: r.scope ?? current.scope
            )
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let fresh = try await task.value
            store(fresh)
            return fresh
        } catch SpotifyError.sessionExpired {
            signOut()
            throw SpotifyError.sessionExpired
        }
    }

    // MARK: Requests

    /// Sends an authenticated Web API request and returns the raw body.
    /// Retries once after refreshing on 401, and once after waiting on 429.
    @discardableResult
    func send(
        _ method: String,
        _ path: String,
        query: [(String, String)] = [],
        json: Any? = nil,
        retrying: Bool = true
    ) async throws -> Data {
        let token = try await accessToken()
        var urlString = "https://api.spotify.com/v1" + path
        if !query.isEmpty { urlString += "?" + encodeQuery(query) }
        var request = URLRequest(url: URL(string: urlString)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if method != "GET" {
            request.httpBody = Data()
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300:
            return data
        case 401 where retrying:
            _ = try await refreshTokens()
            return try await send(method, path, query: query, json: json, retrying: false)
        case 429 where retrying:
            let retryAfter = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 2
            try await Task.sleep(for: .seconds(min(retryAfter, 10)))
            return try await send(method, path, query: query, json: json, retrying: false)
        default:
            throw apiError(status: status, data: data)
        }
    }

    func get<T: Decodable>(_ path: String, query: [(String, String)] = []) async throws -> T {
        let data = try await send("GET", path, query: query)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func apiError(status: Int, data: Data) -> SpotifyError {
        let body = try? JSONDecoder().decode(SPAPIError.self, from: data)
        let reason = body?.error.reason ?? ""
        let message = body?.error.message ?? String(decoding: data, as: UTF8.self)
        if reason == "NO_ACTIVE_DEVICE" || message.localizedCaseInsensitiveContains("no active device") {
            return .noActiveDevice
        }
        if reason == "PREMIUM_REQUIRED" { return .premiumRequired }
        if status == 429 { return .rateLimited }
        return .http(status: status, message: message)
    }
}
