import Foundation
import Observation

// MARK: - Shared value types

public struct SearchResults: Sendable, Hashable {
    public var tracks: [MusicItem] = []
    public var albums: [MusicItem] = []
    public var artists: [MusicItem] = []
    public var playlists: [MusicItem] = []
    public init(tracks: [MusicItem] = [], albums: [MusicItem] = [], artists: [MusicItem] = [], playlists: [MusicItem] = []) {
        self.tracks = tracks; self.albums = albums; self.artists = artists; self.playlists = playlists
    }
    public var isEmpty: Bool { tracks.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty }
}

public struct NowPlaying: Equatable, Sendable {
    public var item: MusicItem
    public var isPlaying: Bool
    public var progressMs: Int?
    public var service: MusicService
    public init(item: MusicItem, isPlaying: Bool, progressMs: Int?, service: MusicService) {
        self.item = item; self.isPlaying = isPlaying; self.progressMs = progressMs; self.service = service
    }
}

public struct RecentPlay: Identifiable, Sendable, Hashable {
    public var item: MusicItem
    public var playedAt: Date
    public var id: String { item.id + "@\(playedAt.timeIntervalSince1970)" }
    public init(item: MusicItem, playedAt: Date) { self.item = item; self.playedAt = playedAt }
}

public enum PlayResult: Sendable, Equatable {
    case playing(device: String?)
    case openedInApp
    case playingPreview
}

public struct PlaylistRef: Sendable, Hashable, Codable {
    public var service: MusicService
    public var id: String
    public var url: URL?
    public init(service: MusicService, id: String, url: URL?) { self.service = service; self.id = id; self.url = url }
}

public struct MusicAccount: Sendable, Hashable {
    public enum State: Sendable, Hashable {
        case notConnected
        case connecting
        case connected(displayName: String, imageURL: URL?)
        /// Connected but something is limited (e.g. no subscription, dev-mode allowlist). Message says what.
        case limited(displayName: String, message: String)
        case unavailable(String)
    }
    public var service: MusicService
    public var state: State
    public init(service: MusicService, state: State) { self.service = service; self.state = state }

    public var isConnected: Bool {
        switch state {
        case .connected, .limited: true
        default: false
        }
    }
}

public enum MusicError: LocalizedError, Sendable, Equatable {
    case notConnected(MusicService)
    case notConfigured(String)
    case noActiveDevice
    case subscriptionRequired(MusicService)
    case notFound
    case rateLimited
    case cancelled
    case message(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected(let s): "Connect \(s.displayName) first."
        case .notConfigured(let why): why
        case .noActiveDevice: "Open Spotify on any device, then try again."
        case .subscriptionRequired(let s): s == .spotify ? "That needs Spotify Premium." : "That needs an Apple Music subscription."
        case .notFound: "Couldn't find that."
        case .rateLimited: "The music service asked us to slow down. Try again in a moment."
        case .cancelled: "Cancelled."
        case .message(let m): m
        }
    }
}

// MARK: - Backend contract (implemented in SFProviders)

/// Everything the app needs from music services. The live implementation routes each call to
/// Spotify, Apple Music, or the keyless public catalog depending on what's connected.
@MainActor
public protocol MusicBackend: AnyObject {
    /// Current account states for both services.
    func accounts() -> [MusicAccount]
    func connect(_ service: MusicService) async throws
    func disconnect(_ service: MusicService)

    /// Works without any account (falls back to Apple's public catalog search, which has previews).
    func search(_ query: String, preferring: MusicService?) async throws -> SearchResults
    /// Finds every Spotify / Apple Music / song.link URL in free text and resolves each to an item.
    func items(fromLinksIn text: String) async throws -> [MusicItem]
    /// Fills in missing IDs (ISRC, the other service's ID, preview, artwork) for an item.
    func enrich(_ item: MusicItem) async -> MusicItem
    /// The same item on another service, if it exists there.
    func match(_ item: MusicItem, on service: MusicService) async -> MusicItem?

    func nowPlaying() async -> NowPlaying?
    func recentlyPlayed() async throws -> [RecentPlay]
    /// Your saved songs / library songs, newest first (used as Echo's "your library").
    func librarySongs(limit: Int) async throws -> [MusicItem]

    func play(_ items: [MusicItem], on service: MusicService?) async throws -> PlayResult
    func enqueue(_ item: MusicItem) async throws
    func pause() async
    func isSaved(_ items: [MusicItem]) async -> [String: Bool]
    func setSaved(_ saved: Bool, item: MusicItem) async throws
    /// Creates or replaces a playlist's contents. Reuses `existingID` if it still works.
    func savePlaylist(existingID: String?, name: String, description: String, items: [MusicItem], on service: MusicService) async throws -> PlaylistRef

    /// Opens the item in the service's own app (or web).
    func open(_ item: MusicItem, in service: MusicService?)
    /// A link that opens anywhere (song.link style universal link when possible).
    func shareURL(for item: MusicItem) -> URL?
}

// MARK: - Facade the UI observes

/// The app's single entry point to music. UI code talks only to this.
@MainActor
@Observable
public final class MusicHub {
    public private(set) var accounts: [MusicAccount]
    public private(set) var nowPlaying: NowPlaying?
    /// Item currently previewing in-app (30s preview), if any.
    public var previewing: MusicItem?
    /// URIs/ids -> saved in your library.
    public private(set) var savedCache: [String: Bool] = [:]
    public var preferredService: MusicService? {
        didSet { UserDefaults.standard.set(preferredService?.rawValue, forKey: "preferredService") }
    }

    @ObservationIgnored public let backend: MusicBackend
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// Called with each fresh now-playing value (used to auto-mark picks as heard).
    @ObservationIgnored public var onNowPlaying: ((NowPlaying) -> Void)?

    public init(backend: MusicBackend) {
        self.backend = backend
        self.accounts = backend.accounts()
        self.preferredService = UserDefaults.standard.string(forKey: "preferredService").flatMap(MusicService.init(rawValue:))
    }

    public func account(_ service: MusicService) -> MusicAccount {
        accounts.first { $0.service == service } ?? MusicAccount(service: service, state: .notConnected)
    }

    public var connectedServices: [MusicService] { accounts.filter(\.isConnected).map(\.service) }
    public var isAnyConnected: Bool { !connectedServices.isEmpty }
    /// The service to use when the user hasn't said: their preference, else whatever is connected.
    public var activeService: MusicService? { preferredService.flatMap { connectedServices.contains($0) ? $0 : nil } ?? connectedServices.first }

    public func refreshAccounts() { accounts = backend.accounts() }

    public func connect(_ service: MusicService) async throws {
        defer { refreshAccounts() }
        try await backend.connect(service)
        if preferredService == nil { preferredService = service }
    }

    public func disconnect(_ service: MusicService) {
        backend.disconnect(service)
        refreshAccounts()
        if preferredService == service { preferredService = connectedServices.first }
    }

    public func search(_ query: String) async throws -> SearchResults { try await backend.search(query, preferring: activeService) }
    public func items(fromLinksIn text: String) async throws -> [MusicItem] { try await backend.items(fromLinksIn: text) }
    public func enrich(_ item: MusicItem) async -> MusicItem { await backend.enrich(item) }
    public func match(_ item: MusicItem, on service: MusicService) async -> MusicItem? { await backend.match(item, on: service) }
    public func recentlyPlayed() async throws -> [RecentPlay] { try await backend.recentlyPlayed() }
    public func librarySongs(limit: Int = 2000) async throws -> [MusicItem] { try await backend.librarySongs(limit: limit) }
    public func enqueue(_ item: MusicItem) async throws { try await backend.enqueue(item) }
    public func open(_ item: MusicItem) { backend.open(item, in: activeService) }
    public func shareURL(for item: MusicItem) -> URL? { backend.shareURL(for: item) }

    @discardableResult
    public func play(_ items: [MusicItem]) async throws -> PlayResult {
        let result = try await backend.play(items, on: activeService)
        previewing = result == .playingPreview ? items.first : nil
        return result
    }

    /// Pauses whatever we're playing (service playback or preview).
    public func pause() async {
        await backend.pause()
        if var np = nowPlaying { np.isPlaying = false; nowPlaying = np }
    }

    /// Resumes by replaying the current preview or now-playing item.
    public func resume() async throws {
        guard let item = previewing ?? nowPlaying?.item else { return }
        try await play([item])
    }

    public func stopPreview() async {
        previewing = nil
        await backend.pause()
    }

    public func refreshSaved(_ items: [MusicItem]) async {
        let flags = await backend.isSaved(items)
        savedCache.merge(flags) { _, new in new }
    }

    public func isSaved(_ item: MusicItem) -> Bool? { savedCache[item.id] }

    public func setSaved(_ saved: Bool, item: MusicItem) async throws {
        try await backend.setSaved(saved, item: item)
        savedCache[item.id] = saved
    }

    public func savePlaylist(existingID: String?, name: String, description: String, items: [MusicItem], on service: MusicService? = nil) async throws -> PlaylistRef {
        guard let service = service ?? activeService else { throw MusicError.notConfigured("Connect Spotify or Apple Music to save playlists.") }
        return try await backend.savePlaylist(existingID: existingID, name: name, description: description, items: items, on: service)
    }

    // MARK: Now playing polling

    public func startPolling(every interval: Duration = .seconds(15)) {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshNowPlaying()
                try? await Task.sleep(for: interval)
            }
        }
    }

    public func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    public func refreshNowPlaying() async {
        let current = await backend.nowPlaying()
        nowPlaying = current
        if let current { onNowPlaying?(current) }
    }
}
