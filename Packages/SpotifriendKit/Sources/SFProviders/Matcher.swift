import Foundation
import SFCore

/// Pure scoring for cross-service matching: same ISRC wins outright; otherwise the normalized title
/// (via `TrackIdentity`) must agree, an artist must overlap, and durations (when both are known) must
/// be within tolerance. Among survivors, closer durations and exact (un-normalized) titles win, so the
/// studio version beats "Song - Live" when both exist.
public enum MatchScoring {
    /// Durations further apart than this are different recordings.
    public static let durationToleranceMs = 7_000

    public static func best(for item: MusicItem, among candidates: [MusicItem]) -> MusicItem? {
        let sameKind = candidates.filter { $0.kind == item.kind }
        if let isrc = item.isrc,
           let hit = sameKind.first(where: { $0.isrc?.caseInsensitiveCompare(isrc) == .orderedSame }) {
            return hit
        }
        return sameKind
            .compactMap { c in score(item, c).map { (c, $0) } }
            .max { $0.1 < $1.1 }?.0
    }

    /// nil = not the same thing. Higher = better.
    public static func score(_ a: MusicItem, _ b: MusicItem) -> Int? {
        guard a.kind == b.kind else { return nil }
        if let x = a.isrc, let y = b.isrc {
            return x.caseInsensitiveCompare(y) == .orderedSame ? 1_000 : nil
        }
        switch a.kind {
        case .artist:
            return TrackIdentity.normalizeText(a.name) == TrackIdentity.normalizeText(b.name) ? 100 : nil
        case .playlist:
            return nil
        case .track, .album:
            guard TrackIdentity.normalizeTitle(a.name) == TrackIdentity.normalizeTitle(b.name),
                  artistsOverlap(a.artistNames, b.artistNames)
            else { return nil }
            var score = 100
            if let da = a.durationMs, let db = b.durationMs {
                let diff = abs(da - db)
                guard diff <= durationToleranceMs else { return nil }
                score += 50 - diff / 200   // up to +50 for identical lengths
            }
            if TrackIdentity.normalizeText(a.name) == TrackIdentity.normalizeText(b.name) { score += 30 }
            if TrackIdentity.normalizeText(a.primaryArtist) == TrackIdentity.normalizeText(b.primaryArtist) { score += 10 }
            if let x = a.albumName, let y = b.albumName, TrackIdentity.normalizeTitle(x) == TrackIdentity.normalizeTitle(y) { score += 5 }
            return score
        }
    }

    /// Any credited artist in common, after normalization (also splits "A & B", "A feat. B").
    public static func artistsOverlap(_ a: [String], _ b: [String]) -> Bool {
        if a.isEmpty || b.isEmpty { return true }  // unknown artist (e.g. a bare oEmbed title): let the title decide
        let x = Set(a.flatMap(splitArtist)), y = Set(b.flatMap(splitArtist))
        return !x.isDisjoint(with: y)
    }

    static func splitArtist(_ name: String) -> [String] {
        let normalized = TrackIdentity.normalizeText(name)
        let parts = normalized
            .replacingOccurrences(of: " featuring ", with: "|")
            .replacingOccurrences(of: " feat ", with: "|")
            .replacingOccurrences(of: " ft ", with: "|")
            .replacingOccurrences(of: " and ", with: "|")
            .replacingOccurrences(of: " x ", with: "|")
            .replacingOccurrences(of: " with ", with: "|")
            .split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return [normalized] + parts
    }

    /// The query to type into a catalog search for this item.
    public static func searchTerm(for item: MusicItem) -> String {
        let title = TrackIdentity.normalizeTitle(item.name)
        let artist = item.primaryArtist
        return [title.isEmpty ? item.name : title, artist].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Remembers cross-service matches in memory and on disk, so each song is looked up once.
/// Misses are remembered too, for a few days.
@MainActor
final class MatchCache {
    struct Entry: Codable {
        var item: MusicItem?
        var at: Date
    }

    private var entries: [String: Entry] = [:]
    private var saveScheduled = false
    private let fileName: String?
    private let missLifetime: TimeInterval = 3 * 24 * 3600
    private let maxEntries = 8_000

    init(fileName: String? = "match-cache.json") {
        self.fileName = fileName
        if let fileName, let saved = ProviderCache.load([String: Entry].self, from: fileName) { entries = saved }
    }

    static func key(_ item: MusicItem, _ service: MusicService) -> String { "\(service.rawValue)|\(item.id)" }

    /// `.some(nil)` = known miss; `nil` = never looked up.
    func lookup(_ item: MusicItem, on service: MusicService) -> MusicItem?? {
        guard let entry = entries[Self.key(item, service)] else { return nil }
        if entry.item == nil, Date().timeIntervalSince(entry.at) > missLifetime { return nil }
        return .some(entry.item)
    }

    func store(_ match: MusicItem?, for item: MusicItem, on service: MusicService) {
        entries[Self.key(item, service)] = Entry(item: match, at: Date())
        scheduleSave()
    }

    private func scheduleSave() {
        guard let fileName, !saveScheduled else { return }
        saveScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self else { return }
            self.saveScheduled = false
            if self.entries.count > self.maxEntries {
                let keep = self.entries.sorted { $0.value.at > $1.value.at }.prefix(self.maxEntries * 3 / 4)
                self.entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
            }
            ProviderCache.save(self.entries, to: fileName)
        }
    }
}

/// Finds an item on another service and fills in missing IDs.
/// Order: the ID we already have → cache → ISRC → song.link → name + artist search with duration check.
@MainActor
final class Matcher {
    private let catalog: PublicCatalog
    private let spotify: SpotifyProvider
    private let apple: AppleMusicProvider
    private let cache: MatchCache

    init(catalog: PublicCatalog, spotify: SpotifyProvider, apple: AppleMusicProvider, cache: MatchCache? = nil) {
        self.catalog = catalog; self.spotify = spotify; self.apple = apple; self.cache = cache ?? MatchCache()
    }

    func match(_ item: MusicItem, on service: MusicService) async -> MusicItem? {
        if item.serviceID(service) != nil { return item }
        guard item.kind != .playlist else { return nil }
        if let cached = cache.lookup(item, on: service) { return cached }
        let found = await find(item, on: service)
        // Don't remember a miss that only happened because Spotify isn't connected.
        if found != nil || service == .appleMusic || spotify.isSignedIn {
            cache.store(found, for: item, on: service)
        }
        return found
    }

    /// Fills ISRC, the other service's ID, preview and artwork.
    func enrich(_ item: MusicItem) async -> MusicItem {
        var out = item
        guard item.kind != .playlist else { return out }

        // Spotify gives us the ISRC, which makes everything after exact.
        if out.kind == .track, out.isrc == nil, let id = out.spotifyID, spotify.isSignedIn,
           let full = try? await spotify.lookup(kind: .track, id: id) {
            out.merge(full)
        }
        if out.appleMusicID == nil || (out.kind == .track && out.previewURL == nil) || out.artworkURL == nil {
            if out.appleMusicID == nil, let apple = await match(out, on: .appleMusic) {
                out.merge(apple)
            } else if let id = out.appleMusicID, out.previewURL == nil || out.artworkURL == nil,
                      let full = try? await catalog.lookup(appleID: id), full.kind == out.kind {
                out.merge(full)
            }
        }
        if out.spotifyID == nil, let s = await match(out, on: .spotify) {
            out.merge(s)
        }
        return out
    }

    private func find(_ item: MusicItem, on service: MusicService) async -> MusicItem? {
        func merged(_ found: MusicItem?) -> MusicItem? {
            guard var found else { return nil }
            found.merge(item)
            return found
        }

        switch service {
        case .appleMusic:
            if item.kind == .track, let isrc = item.isrc {
                if let hit = await apple.song(isrc: isrc) { return merged(hit) }
            }
            if let bridged = await songLinkBridge(item, to: .appleMusic) { return merged(bridged) }
            let term = MatchScoring.searchTerm(for: item)
            var candidates: [MusicItem] = []
            if apple.canUseCatalog, let results = try? await apple.search(term) {
                candidates = Self.pool(results, kind: item.kind)
            }
            if MatchScoring.best(for: item, among: candidates) == nil {
                if let results = try? await catalog.search(term, limit: 15) { candidates += Self.pool(results, kind: item.kind) }
            }
            return merged(MatchScoring.best(for: item, among: candidates))

        case .spotify:
            if spotify.isSignedIn, item.kind == .track, let isrc = item.isrc,
               let hits = try? await spotify.searchTracks("isrc:\(isrc)"),
               let hit = MatchScoring.best(for: item, among: hits) {
                return merged(hit)
            }
            if let bridged = await songLinkBridge(item, to: .spotify) { return merged(bridged) }
            guard spotify.isSignedIn else { return nil }
            let types = item.kind == .track ? "track" : item.kind == .album ? "album" : "artist"
            let q: String
            switch item.kind {
            case .track: q = "track:\"\(TrackIdentity.normalizeTitle(item.name))\" artist:\"\(item.primaryArtist)\""
            case .album: q = "album:\"\(item.name)\" artist:\"\(item.primaryArtist)\""
            default: q = item.name
            }
            var candidates = (try? await spotify.search(q, types: types)).map { Self.pool($0, kind: item.kind) } ?? []
            if MatchScoring.best(for: item, among: candidates) == nil,
               let loose = try? await spotify.search(MatchScoring.searchTerm(for: item), types: types) {
                candidates += Self.pool(loose, kind: item.kind)
            }
            return merged(MatchScoring.best(for: item, among: candidates))
        }
    }

    /// Asks song.link for the other service's ID (from the ID we have).
    private func songLinkBridge(_ item: MusicItem, to service: MusicService) async -> MusicItem? {
        guard item.kind == .track || item.kind == .album else { return nil }
        let source: URL?
        switch service {
        case .appleMusic: source = item.spotifyWebURL
        case .spotify: source = item.appleMusicID.flatMap { LinkParser.Link.appleMusic(kind: item.kind, id: $0, storefront: nil).url }
        }
        guard let source, let result = await catalog.songLink(for: source) else { return nil }
        switch service {
        case .appleMusic:
            guard let id = result.appleMusicID else { return nil }
            if let full = try? await catalog.lookup(appleID: id), full.kind == item.kind { return full }
            var out = item; out.appleMusicID = id; return out
        case .spotify:
            guard let id = result.spotifyID else { return nil }
            var out = item; out.spotifyID = id; return out
        }
    }

    static func pool(_ results: SearchResults, kind: ItemKind) -> [MusicItem] {
        switch kind {
        case .track: results.tracks
        case .album: results.albums
        case .artist: results.artists
        case .playlist: results.playlists
        }
    }
}
