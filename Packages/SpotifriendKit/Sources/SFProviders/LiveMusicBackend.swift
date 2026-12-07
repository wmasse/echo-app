import Foundation
import SFCore

/// PLACEHOLDER — the providers session replaces this with the real router over
/// SpotifyProvider, AppleMusicProvider and PublicCatalog. Keep the type name and init signature.
@MainActor
public final class LiveMusicBackend: MusicBackend {
    private let mock = MockMusicBackend()
    public init() {}
    public func accounts() -> [MusicAccount] { mock.accounts() }
    public func connect(_ service: MusicService) async throws { try await mock.connect(service) }
    public func disconnect(_ service: MusicService) { mock.disconnect(service) }
    public func search(_ query: String, preferring: MusicService?) async throws -> SearchResults { try await mock.search(query, preferring: preferring) }
    public func items(fromLinksIn text: String) async throws -> [MusicItem] { try await mock.items(fromLinksIn: text) }
    public func enrich(_ item: MusicItem) async -> MusicItem { item }
    public func match(_ item: MusicItem, on service: MusicService) async -> MusicItem? { nil }
    public func nowPlaying() async -> NowPlaying? { nil }
    public func recentlyPlayed() async throws -> [RecentPlay] { [] }
    public func librarySongs(limit: Int) async throws -> [MusicItem] { [] }
    public func play(_ items: [MusicItem], on service: MusicService?) async throws -> PlayResult { .playingPreview }
    public func enqueue(_ item: MusicItem) async throws {}
    public func pause() async {}
    public func isSaved(_ items: [MusicItem]) async -> [String: Bool] { [:] }
    public func setSaved(_ saved: Bool, item: MusicItem) async throws {}
    public func savePlaylist(existingID: String?, name: String, description: String, items: [MusicItem], on service: MusicService) async throws -> PlaylistRef {
        throw MusicError.notConnected(service)
    }
    public func open(_ item: MusicItem, in service: MusicService?) {}
    public func shareURL(for item: MusicItem) -> URL? { item.spotifyWebURL }
}
