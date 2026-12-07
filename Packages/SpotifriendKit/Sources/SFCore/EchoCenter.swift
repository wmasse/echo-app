import Foundation
import Observation

// MARK: - Requests & results

/// Everything the Echo engine needs to build a mix. Built by the app from the store + MusicHub.
public struct EchoRequest: Sendable {
    public var title: String
    public var purpose: MixPurpose
    /// 1–5 seed songs.
    public var seeds: [MusicItem]
    /// Your library (liked / library songs). May be empty.
    public var library: [MusicItem]
    /// Friend picks that may be used as candidates, with the friend who gave each and how you reacted.
    public var friendPicks: [Pick]
    /// For blends / for-friend mixes: what each person is known to like.
    public var tasteProfiles: [TasteProfile]
    public var settings: MixSettings
    /// The service the mix should resolve tracks on (nil = keyless public catalog).
    public var service: MusicService?

    public init(
        title: String, purpose: MixPurpose, seeds: [MusicItem], library: [MusicItem] = [],
        friendPicks: [Pick] = [], tasteProfiles: [TasteProfile] = [], settings: MixSettings = MixSettings(),
        service: MusicService? = nil
    ) {
        self.title = title; self.purpose = purpose; self.seeds = seeds; self.library = library
        self.friendPicks = friendPicks; self.tasteProfiles = tasteProfiles; self.settings = settings; self.service = service
    }
}

/// What one person is known to like: loved picks, things they sent, their linked listening.
public struct TasteProfile: Sendable, Hashable {
    /// nil = you.
    public var friendID: UUID?
    public var items: [MusicItem]
    /// Weight per item id (e.g. loved > heard > top track).
    public var weights: [String: Double]
    public init(friendID: UUID?, items: [MusicItem], weights: [String: Double] = [:]) {
        self.friendID = friendID; self.items = items; self.weights = weights
    }
}

public struct EchoProgress: Sendable, Equatable {
    public var phase: String
    public var fraction: Double
    public init(phase: String, fraction: Double) { self.phase = phase; self.fraction = fraction }
}

/// How two (or more) people's taste lines up.
public struct TasteMatch: Sendable, Hashable {
    /// 0–100.
    public var score: Int
    public var sharedArtists: [String]
    public var sharedItems: [MusicItem]
    /// "The song that brings you together".
    public var bridgeSong: MusicItem?
    public var summary: String
    public init(score: Int, sharedArtists: [String], sharedItems: [MusicItem], bridgeSong: MusicItem?, summary: String) {
        self.score = score; self.sharedArtists = sharedArtists; self.sharedItems = sharedItems
        self.bridgeSong = bridgeSong; self.summary = summary
    }
}

/// Derived facts about a friend's taste for their profile page.
public struct TasteSummary: Sendable, Hashable {
    public var topArtists: [(name: String, count: Int)]
    public var tags: [String]
    public var eras: [(decade: String, count: Int)]
    public var hitRate: Double?
    public var headline: String
    public init(topArtists: [(name: String, count: Int)], tags: [String], eras: [(decade: String, count: Int)], hitRate: Double?, headline: String) {
        self.topArtists = topArtists; self.tags = tags; self.eras = eras; self.hitRate = hitRate; self.headline = headline
    }
    public static func == (a: TasteSummary, b: TasteSummary) -> Bool { a.headline == b.headline && a.tags == b.tags }
    public func hash(into h: inout Hasher) { h.combine(headline); h.combine(tags) }
}

// MARK: - Backend contract (implemented in SFEcho)

@MainActor
public protocol EchoBackend: AnyObject {
    /// Builds a mix. Reports progress as it goes.
    func buildMix(_ request: EchoRequest, catalog: MusicHub, progress: @escaping @MainActor (EchoProgress) -> Void) async throws -> Mix
    /// Swaps one track for the next-best candidate not already in the mix.
    func replaceTrack(_ trackID: String, in mix: Mix, request: EchoRequest, catalog: MusicHub) async throws -> Mix
    func tasteMatch(_ a: TasteProfile, _ b: TasteProfile) -> TasteMatch
    func summarize(_ profile: TasteProfile, picks: [Pick]) -> TasteSummary
    /// Genre/tag words for artists (Last.fm), cached.
    func tags(forArtists artists: [String]) async -> [String: [String]]
}

// MARK: - Facade

@MainActor
@Observable
public final class EchoCenter {
    public private(set) var isBuilding = false
    public private(set) var progress: EchoProgress?
    public private(set) var lastError: String?
    @ObservationIgnored public let backend: EchoBackend

    public init(backend: EchoBackend) { self.backend = backend }

    public func build(_ request: EchoRequest, catalog: MusicHub) async throws -> Mix {
        isBuilding = true
        lastError = nil
        progress = EchoProgress(phase: "Listening for echoes…", fraction: 0)
        defer { isBuilding = false; progress = nil }
        do {
            return try await backend.buildMix(request, catalog: catalog) { [weak self] p in self?.progress = p }
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    public func replaceTrack(_ id: String, in mix: Mix, request: EchoRequest, catalog: MusicHub) async throws -> Mix {
        try await backend.replaceTrack(id, in: mix, request: request, catalog: catalog)
    }

    public func tasteMatch(_ a: TasteProfile, _ b: TasteProfile) -> TasteMatch { backend.tasteMatch(a, b) }
    /// Warms the tag cache (call before `summarize` for richer headlines).
    public func tags(forArtists artists: [String]) async -> [String: [String]] { await backend.tags(forArtists: artists) }
    public func summarize(_ profile: TasteProfile, picks: [Pick]) -> TasteSummary { backend.summarize(profile, picks: picks) }
}

// MARK: - Taste profiles from the store

public extension LibraryStore {
    /// What a friend is known to like: everything they put you on to (weighted by how it landed),
    /// everything you sent them that they loved, and their linked activity.
    func tasteProfile(for friendID: UUID) -> TasteProfile {
        var items: [MusicItem] = []
        var weights: [String: Double] = [:]
        func add(_ item: MusicItem, _ w: Double) {
            if weights[item.id] == nil { items.append(item) }
            weights[item.id, default: 0] += w
        }
        for p in picks(from: friendID) {
            add(p.item, p.reaction == .loved ? 1.0 : p.reaction == .notForMe ? 0.6 : 0.8)
        }
        for s in sent(to: friendID) where s.theirReaction == .loved { add(s.item, 0.9) }
        for a in activity(for: friendID) {
            switch a.kind {
            case .loved, .topTrack: add(a.item, 1.0)
            case .listening, .topArtist: add(a.item, 0.5)
            case .sentYou, .reacted: add(a.item, 0.4)
            }
        }
        return TasteProfile(friendID: friendID, items: items, weights: weights)
    }

    /// What you are known to like inside the app: loved picks and highly rated ones.
    func myTasteProfile(library: [MusicItem] = []) -> TasteProfile {
        var items: [MusicItem] = []
        var weights: [String: Double] = [:]
        for p in picks where p.reaction == .loved || (p.rating ?? 0) >= 4 {
            items.append(p.item); weights[p.item.id] = 1
        }
        for item in library.prefix(500) where weights[item.id] == nil {
            items.append(item); weights[item.id] = 0.6
        }
        return TasteProfile(friendID: nil, items: items, weights: weights)
    }
}
