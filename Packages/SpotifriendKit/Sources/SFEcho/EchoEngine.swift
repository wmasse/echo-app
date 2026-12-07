import Foundation
import SFCore

// Swift port of Echo's four-level engine (vibebox app/api/echo/route.ts).
//
//   Level 1  Last.fm track.getSimilar per seed: rank·0.75 + match·0.25, averaged across seeds
//            that agree, +0.08 per extra agreeing seed. Exact library hits keep that score;
//            other library songs by those artists get ×0.68. The rest are resolved on the catalog.
//   Level 2  Only if something is short: Last.fm artist.getSimilar per seed artist
//            (0.35 + rank·0.25 + match·0.25, summed across seeds). Library songs by them ×0.55.
//   Level 3  Catalog tracks by the strongest related artists: artist score × (0.58 − i·0.02).
//   Level 4  Last resort: other tracks by the seed artists (0.24 − i·0.01); library 0.22.
//
// Then the strongest library songs and discoveries are chosen separately (so the requested split
// holds), honoring the songs-per-artist cap, and scored 1–100 relative to the best track.
//
// Spotifriend additions: "known" items can be friend picks (scored like library songs, times a
// boost for how that friend's taste lands with you), blocked keys (things a friend already knows),
// fallback related artists when Last.fm has nothing (taste-profile artists, catalog collaborators).

/// A ranked track Echo could use.
struct RankedItem: Sendable {
    var item: MusicItem
    var score: Double
    var matchedSeeds: Int
    var source: MixTrackSource
    var friendID: UUID?

    var key: String { EchoKeys.song(item) }
    var artistKey: String { EchoKeys.artist(item.primaryArtist) }
    var isLibrarySide: Bool { source != .discovery }
}

/// Something you already have that could go in the mix: a library song, or a friend's pick.
struct KnownItem: Sendable {
    var item: MusicItem
    var source: MixTrackSource
    var friendID: UUID?
    /// Multiplies every score this item gets (friend hit-rate boost; 1 for your library).
    var multiplier: Double = 1
    /// A score it gets even with no signal at all (friend picks only; 0 = none).
    var floor: Double = 0
}

enum EchoKeys {
    static func song(_ item: MusicItem) -> String { TrackIdentity.key(name: item.name, artist: item.artistLine) }
    static func song(name: String, artist: String) -> String { TrackIdentity.key(name: name, artist: artist) }
    static func artist(_ name: String) -> String { TrackIdentity.normalizeText(name) }
    /// The web engine's `primaryArtist`: the part before the first comma.
    static func primary(_ artistLine: String) -> String {
        artistLine.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? artistLine
    }
}

/// What one engine run is asked to do.
struct EngineInput: Sendable {
    var seeds: [MusicItem]
    var known: [KnownItem]
    /// Song keys / item ids that must never appear (seeds are blocked automatically).
    var blockedKeys: Set<String> = []
    var blockedIDs: Set<String> = []
    var requestedLibrary: Int
    var requestedDiscovery: Int
    /// Extra discoveries to resolve beyond the request, kept as swap candidates.
    var spareDiscovery: Int = 0
    /// The songs-per-artist cap: "do we have enough yet?" only counts tracks that can survive it.
    var maxPerArtist: Int = 50
    /// Artists to treat as "related" if Last.fm returns none (no key, offline, obscure seeds).
    var fallbackRelatedArtists: [String] = []
    /// Prefer catalog results that carry this service's ID.
    var service: MusicService?
    /// Who the discoveries are "for" (blends tag each person's stream).
    var discoveryFriendID: UUID?
}

/// Everything a run found, best first. Selection happens afterwards so swaps can draw from it.
struct EchoPool: Sendable {
    var library: [RankedItem]
    var discovery: [RankedItem]
    var directCandidates = 0
    var relatedArtists = 0
    var usedLastFM = false
}

/// Progress copy, shared by all builds.
enum EchoCopy {
    static let listening = "Listening for echoes…"
    static let listeningNoKey = "Listening for echoes (catalog only, no Last.fm here)…"
    static let threads = "Following the threads…"
    static let threadsNoKey = "Following your seeds' artists through the catalog…"
    static let picking = "Picking the best…"
    static let blendShared = "Finding what you share…"
    static func blendPerson(_ name: String) -> String { "Listening to \(name)…" }
}

@MainActor
final class EchoEngine {
    private let lastFM: LastFMClient?
    private let catalog: MusicHub
    private let report: (String, Double) -> Void
    /// Search results for this build (level 4 and the collaborator fallback ask the same things).
    private var searchCache: [String: [MusicItem]] = [:]
    /// Fraction range this run reports within (blends run the engine once per person).
    var progressRange: ClosedRange<Double> = 0...0.9

    init(lastFM: LastFMClient?, catalog: MusicHub, report: @escaping (String, Double) -> Void) {
        self.lastFM = lastFM; self.catalog = catalog; self.report = report
    }

    private func progress(_ phase: String, _ local: Double) {
        let f = progressRange.lowerBound + (progressRange.upperBound - progressRange.lowerBound) * min(max(local, 0), 1)
        report(phase, f)
    }

    // MARK: - Run

    func run(_ input: EngineInput) async throws -> EchoPool {
        let seeds = input.seeds
        let hasKey = lastFM != nil
        let seedIDs = Set(seeds.map(\.id))
        let seedKeys = Set(seeds.map(EchoKeys.song))
        let blockedKeys = input.blockedKeys.union(seedKeys)
        let blockedIDs = input.blockedIDs.union(seedIDs)
        let discoveryTarget = input.requestedDiscovery > 0 ? input.requestedDiscovery + input.spareDiscovery : 0

        // Library index (friend picks count as "known": never offered as discoveries).
        var knownIndex: [String: [Int]] = [:]
        var knownIDs = Set<String>()
        var knownKeys = Set<String>()
        for (i, k) in input.known.enumerated() {
            let key = EchoKeys.song(k.item)
            knownIndex[key, default: []].append(i)
            knownIDs.insert(k.item.id)
            knownKeys.insert(key)
        }

        // LEVEL 1: direct similar tracks.
        progress(hasKey ? EchoCopy.listening : EchoCopy.listeningNoKey, 0.05)
        var neighborhoods: [[(name: String, artist: String, score: Double)]] = []
        if let lastFM {
            neighborhoods = await withTaskGroup(of: (Int, [(name: String, artist: String, score: Double)]).self) { group in
                for (i, seed) in seeds.enumerated() {
                    let artist = seed.primaryArtist, name = seed.name
                    group.addTask {
                        let (tracks, total) = await lastFM.similarTracks(artist: artist, track: name)
                        let scored = tracks.enumerated().map { index, t in
                            let rank = 1 - Double(index) / Double(max(total, 1))
                            return (name: t.name, artist: t.artist, score: rank * 0.75 + Self.normalizeMatch(t.match) * 0.25)
                        }
                        return (i, scored)
                    }
                }
                var out = Array(repeating: [(name: String, artist: String, score: Double)](), count: seeds.count)
                for await (i, list) in group { out[i] = list }
                return out
            }
        }
        try Task.checkCancellation()

        var candidateOrder: [String] = []
        var candidateMap: [String: (name: String, artist: String, score: Double, matchedSeeds: Int)] = [:]
        for neighborhood in neighborhoods {
            var seenForSeed = Set<String>()
            for c in neighborhood {
                let key = EchoKeys.song(name: c.name, artist: c.artist)
                guard seenForSeed.insert(key).inserted else { continue }
                if var existing = candidateMap[key] {
                    // Average rather than sum: agreement helps, but shouldn't swamp each seed's own ranking.
                    let previous = existing.matchedSeeds
                    existing.score = (existing.score * Double(previous) + c.score) / Double(previous + 1)
                    existing.matchedSeeds = previous + 1
                    candidateMap[key] = existing
                } else {
                    candidateMap[key] = (name: c.name, artist: c.artist, score: c.score, matchedSeeds: 1)
                    candidateOrder.append(key)
                }
            }
        }
        let directCandidates: [(key: String, name: String, artist: String, score: Double, matchedSeeds: Int)] =
            stableSortedDescending(candidateOrder.map { key in
                let c = candidateMap[key]!
                return (key: key, name: c.name, artist: c.artist, score: c.score + Double(max(c.matchedSeeds - 1, 0)) * 0.08, matchedSeeds: c.matchedSeeds)
            }, by: { $0.score })

        // Artist signals from the direct results (strongest track per artist).
        var directArtistSignals: [String: ArtistSignal] = [:]
        for c in directCandidates {
            let key = EchoKeys.artist(EchoKeys.primary(c.artist))
            if let current = directArtistSignals[key], current.score >= c.score { continue }
            directArtistSignals[key] = ArtistSignal(name: c.artist, score: c.score, matchedSeeds: c.matchedSeeds)
        }

        // Known (library + friend pick) candidates, best score per song.
        var libraryMap: [String: RankedItem] = [:]
        var libraryOrder: [String] = []
        func addKnown(_ k: KnownItem, score: Double, matchedSeeds: Int) {
            let key = EchoKeys.song(k.item)
            if blockedIDs.contains(k.item.id) || blockedKeys.contains(key) { return }
            let ranked = RankedItem(item: k.item, score: score * k.multiplier, matchedSeeds: matchedSeeds, source: k.source, friendID: k.friendID)
            if let current = libraryMap[key] {
                if ranked.score > current.score { libraryMap[key] = ranked }
            } else {
                libraryMap[key] = ranked
                libraryOrder.append(key)
            }
        }
        func addKnownByArtist(_ signals: [String: ArtistSignal], factor: Double) {
            for k in input.known where !seedIDs.contains(k.item.id) {
                guard let signal = signals[EchoKeys.artist(k.item.primaryArtist)] else { continue }
                addKnown(k, score: signal.score * factor, matchedSeeds: signal.matchedSeeds)
            }
        }

        for c in directCandidates {
            for i in knownIndex[c.key] ?? [] { addKnown(input.known[i], score: c.score, matchedSeeds: c.matchedSeeds) }
        }
        addKnownByArtist(directArtistSignals, factor: 0.68)

        // Initial discoveries: resolve the direct candidates on the catalog.
        let discoveryCandidates = directCandidates.filter { !knownKeys.contains($0.key) && !blockedKeys.contains($0.key) }
        progress(hasKey ? EchoCopy.threads : EchoCopy.threadsNoKey, 0.25)
        var discoveryOrder: [String] = []
        var discoveryMap: [String: RankedItem] = [:]
        let resolved = try await resolveDirect(
            discoveryCandidates.map { (name: $0.name, artist: $0.artist, score: $0.score, matchedSeeds: $0.matchedSeeds) },
            maxNeeded: discoveryTarget, maxPerArtist: input.maxPerArtist, service: input.service
        ) { item in
            let key = EchoKeys.song(item)
            return !(blockedIDs.contains(item.id) || blockedKeys.contains(key) || knownIDs.contains(item.id) || knownKeys.contains(key))
        }
        for r in resolved {
            var ranked = r
            ranked.friendID = input.discoveryFriendID
            discoveryMap[r.key] = ranked
            discoveryOrder.append(r.key)
        }
        progress(hasKey ? EchoCopy.threads : EchoCopy.threadsNoKey, 0.6)

        // LEVEL 2: similar artists, only if we're short of something.
        var relatedSignals: [String: ArtistSignal] = [:]
        var relatedOrder: [String] = []
        let seedArtists = unique(seeds.map { EchoKeys.primary($0.artistLine) })
        let needBroader = libraryMap.count < input.requestedLibrary || Self.usable(resolved, cap: input.maxPerArtist) < input.requestedDiscovery
        if needBroader {
            var artistNeighborhoods: [[ArtistSignal]] = []
            if let lastFM {
                artistNeighborhoods = await withTaskGroup(of: (Int, [ArtistSignal]).self) { group in
                    for (i, artist) in seedArtists.enumerated() {
                        group.addTask {
                            let (artists, total) = await lastFM.similarArtists(artist: artist)
                            let signals = artists.enumerated().map { index, a in
                                let rank = 1 - Double(index) / Double(max(total, 1))
                                // Deliberately weaker than exact track similarity.
                                return ArtistSignal(name: a.name, score: 0.35 + rank * 0.25 + Self.normalizeMatch(a.match) * 0.25, matchedSeeds: 1)
                            }
                            return (i, signals)
                        }
                    }
                    var out = Array(repeating: [ArtistSignal](), count: seedArtists.count)
                    for await (i, list) in group { out[i] = list }
                    return out
                }
            }
            // Spotifriend fallback: no Last.fm (or nothing from it) → taste-profile artists, then
            // artists who show up alongside the seed artists in the catalog.
            if artistNeighborhoods.allSatisfy(\.isEmpty) {
                let fallback = input.fallbackRelatedArtists + (await collaborators(of: seedArtists))
                let seedArtistKeys = Set(seedArtists.map(EchoKeys.artist))
                let names = unique(fallback).filter { !seedArtistKeys.contains(EchoKeys.artist($0)) }.prefix(20)
                artistNeighborhoods = [names.enumerated().map { index, name in
                    ArtistSignal(name: name, score: 0.35 + (1 - Double(index) / Double(max(names.count, 1))) * 0.25, matchedSeeds: 1)
                }]
            }
            for neighborhood in artistNeighborhoods {
                for a in neighborhood {
                    let key = EchoKeys.artist(a.name)
                    if var current = relatedSignals[key] {
                        current.score += a.score
                        current.matchedSeeds += 1
                        relatedSignals[key] = current
                    } else {
                        relatedSignals[key] = a
                        relatedOrder.append(key)
                    }
                }
            }
            addKnownByArtist(relatedSignals, factor: 0.55)
        }
        try Task.checkCancellation()

        func canUseAsDiscovery(_ item: MusicItem) -> Bool {
            let key = EchoKeys.song(item)
            return !(blockedIDs.contains(item.id) || blockedKeys.contains(key) || knownIDs.contains(item.id)
                || knownKeys.contains(key) || discoveryMap[key] != nil)
        }

        // LEVEL 3: catalog tracks by the strongest related artists.
        if Self.usable(Array(discoveryMap.values), cap: input.maxPerArtist) < discoveryTarget, !relatedSignals.isEmpty {
            let related = stableSortedDescending(relatedOrder.map { relatedSignals[$0]! }, by: { $0.score }).prefix(15)
            var processed = 0
            for batch in Array(related).chunked(3) {
                if Self.usable(Array(discoveryMap.values), cap: input.maxPerArtist) >= discoveryTarget { break }
                let results = await artistTracks(batch.map(\.name), service: input.service)
                for (signal, tracks) in zip(batch, results) {
                    if Self.usable(Array(discoveryMap.values), cap: input.maxPerArtist) >= discoveryTarget { break }
                    for (index, item) in tracks.enumerated() where canUseAsDiscovery(item) {
                        // Clearly lower than an exact track recommendation.
                        let ranked = RankedItem(item: item, score: signal.score * (0.58 - Double(index) * 0.02),
                                                matchedSeeds: signal.matchedSeeds, source: .discovery, friendID: input.discoveryFriendID)
                        discoveryMap[ranked.key] = ranked
                        discoveryOrder.append(ranked.key)
                    }
                }
                processed += batch.count
                progress(hasKey ? EchoCopy.threads : EchoCopy.threadsNoKey, 0.6 + 0.25 * Double(processed) / Double(max(related.count, 1)))
            }
        }

        // LEVEL 4: other tracks by the seed artists. The last resort.
        if Self.usable(Array(discoveryMap.values), cap: input.maxPerArtist) < discoveryTarget {
            for artist in seedArtists {
                if Self.usable(Array(discoveryMap.values), cap: input.maxPerArtist) >= discoveryTarget { break }
                let tracks = await artistTracks([artist], service: input.service)[0]
                for (index, item) in tracks.enumerated() where canUseAsDiscovery(item) {
                    let ranked = RankedItem(item: item, score: 0.24 - Double(index) * 0.01, matchedSeeds: 1,
                                            source: .discovery, friendID: input.discoveryFriendID)
                    discoveryMap[ranked.key] = ranked
                    discoveryOrder.append(ranked.key)
                }
            }
            // Seed artists can also fill sparse library requests.
            let seedArtistKeys = Set(seedArtists.map(EchoKeys.artist))
            for k in input.known where !seedIDs.contains(k.item.id) && seedArtistKeys.contains(EchoKeys.artist(k.item.primaryArtist)) {
                addKnown(k, score: 0.22, matchedSeeds: 1)
            }
        }

        // Friend picks with no signal still deserve a (low) chance.
        for k in input.known where k.floor > 0 {
            addKnown(k, score: k.floor, matchedSeeds: 0)
        }
        try Task.checkCancellation()

        return EchoPool(
            library: stableSortedDescending(libraryOrder.map { libraryMap[$0]! }, by: { $0.score }),
            discovery: stableSortedDescending(discoveryOrder.compactMap { discoveryMap[$0] }, by: { $0.score }),
            directCandidates: directCandidates.count,
            relatedArtists: relatedSignals.count,
            usedLastFM: hasKey
        )
    }

    // MARK: - Catalog

    /// Resolves Last.fm candidates on the catalog in concurrent batches of five, best first,
    /// stopping once `maxNeeded` usable tracks are found.
    private func resolveDirect(
        _ candidates: [(name: String, artist: String, score: Double, matchedSeeds: Int)], maxNeeded: Int, maxPerArtist: Int,
        service: MusicService?, usable: (MusicItem) -> Bool
    ) async throws -> [RankedItem] {
        guard maxNeeded > 0 else { return [] }
        let limit = min(candidates.count, max(maxNeeded * 4, 25), 80)
        let toTry = Array(candidates.prefix(limit))
        var resolved: [RankedItem] = []
        var seen = Set<String>()
        for (batchIndex, batch) in toTry.chunked(5).enumerated() {
            try Task.checkCancellation()
            let matches = await withTaskGroup(of: (Int, MusicItem?).self) { group in
                for (i, c) in batch.enumerated() {
                    group.addTask { @MainActor in (i, await self.findTrack(name: c.name, artist: c.artist, service: service)) }
                }
                var out = [MusicItem?](repeating: nil, count: batch.count)
                for await (i, item) in group { out[i] = item }
                return out
            }
            for (c, item) in zip(batch, matches) {
                guard let item, usable(item) else { continue }
                let key = EchoKeys.song(item)
                guard seen.insert(key).inserted else { continue }
                resolved.append(RankedItem(item: item, score: c.score, matchedSeeds: c.matchedSeeds, source: .discovery))
                if Self.usable(resolved, cap: maxPerArtist) >= maxNeeded { return resolved }
            }
            progress(lastFM == nil ? EchoCopy.threadsNoKey : EchoCopy.threads,
                     0.25 + 0.35 * Double((batchIndex + 1) * 5) / Double(max(toTry.count, 1)))
        }
        return resolved
    }

    private func search(_ query: String) async -> [MusicItem] {
        if let cached = searchCache[query] { return cached }
        let tracks = ((try? await catalog.search(query))?.tracks ?? []).filter { $0.kind == .track }
        searchCache[query] = tracks
        return tracks
    }

    /// Finds a named track. Exact title + artist first, then title + artist contained; otherwise
    /// any result by that artist. Unlike the web engine, never a stranger's song.
    func findTrack(name: String, artist: String, service: MusicService?) async -> MusicItem? {
        let results = await search("\(name) \(artist)")
        guard !results.isEmpty else { return nil }
        let wantedTitle = TrackIdentity.normalizeTitle(name)
        let wantedArtist = EchoKeys.artist(artist)
        func prefer(_ items: [MusicItem]) -> MusicItem? {
            if let service, let withID = items.first(where: { $0.serviceID(service) != nil }) { return withID }
            return items.first
        }
        let titleMatches = results.filter { TrackIdentity.normalizeTitle($0.name) == wantedTitle }
        if let exact = prefer(titleMatches.filter { $0.artistNames.contains { EchoKeys.artist($0) == wantedArtist } }) { return exact }
        if let close = prefer(titleMatches.filter { EchoKeys.artist($0.artistLine).contains(wantedArtist) }) { return close }
        return results.first { EchoKeys.artist($0.primaryArtist) == wantedArtist }
    }

    /// Tracks by each artist, preferring results that really list that artist. Three at a time.
    private func artistTracks(_ artists: [String], service: MusicService?) async -> [[MusicItem]] {
        await withTaskGroup(of: (Int, [MusicItem]).self) { group in
            for (i, artist) in artists.enumerated() {
                group.addTask { @MainActor in
                    let results = await self.search(artist)
                    let wanted = EchoKeys.artist(artist)
                    let exact = results.filter { $0.artistNames.contains { EchoKeys.artist($0) == wanted } }
                    return (i, exact.isEmpty ? results : exact)
                }
            }
            var out = [[MusicItem]](repeating: [], count: artists.count)
            for await (i, list) in group { out[i] = list }
            return out
        }
    }

    /// Artists the catalog shows next to the seed artists (features, splits, compilations).
    private func collaborators(of artists: [String]) async -> [String] {
        let wanted = Set(artists.map(EchoKeys.artist))
        var counts: [String: (name: String, count: Int, order: Int)] = [:]
        for list in await artistTracks(artists, service: nil) {
            for item in list {
                for name in item.artistNames where !wanted.contains(EchoKeys.artist(name)) {
                    let key = EchoKeys.artist(name)
                    let current = counts[key] ?? (name: name, count: 0, order: counts.count)
                    counts[key] = (name: current.name, count: current.count + 1, order: current.order)
                }
            }
        }
        return counts.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.order < $1.order }.map(\.name)
    }

    // MARK: - Helpers

    /// How many of these tracks the artist cap would let through. (Spotifriend change: the web engine
    /// counts raw tracks, so one prolific artist can end resolution early and leave the mix short.)
    nonisolated static func usable(_ items: [RankedItem], cap: Int) -> Int {
        var perArtist: [String: Int] = [:]
        for item in items { perArtist[item.artistKey, default: 0] += 1 }
        return perArtist.values.reduce(0) { $0 + min($1, cap) }
    }

    /// Last.fm match values are usually 0–1 but sometimes percentages.
    nonisolated static func normalizeMatch(_ value: Double?) -> Double {
        guard let n = value, n.isFinite else { return 0 }
        return n <= 1 ? min(max(n, 0), 1) : min(max(n / 100, 0), 1)
    }
}

struct ArtistSignal: Sendable {
    var name: String
    var score: Double
    var matchedSeeds: Int
}

// MARK: - Selection

struct Selection {
    var tracks: [RankedItem]
    var libraryCount: Int
    var discoveryCount: Int
}

enum EchoSelector {
    /// The web engine's final step: strongest library songs (up to the request), then strongest
    /// discoveries, both honoring the artist cap (which already counts included seeds), merged by score.
    static func select(
        _ pool: EchoPool, requestedLibrary: Int, requestedDiscovery: Int, maxPerArtist: Int,
        artistCounts initialCounts: [String: Int], takenKeys: Set<String> = [], backfill: Bool = true
    ) -> Selection {
        var artistCounts = initialCounts
        var taken = takenKeys
        var library: [RankedItem] = []
        for item in pool.library {
            if library.count >= requestedLibrary { break }
            let count = artistCounts[item.artistKey] ?? 0
            guard !taken.contains(item.key), count < maxPerArtist else { continue }
            library.append(item)
            taken.insert(item.key)
            artistCounts[item.artistKey] = count + 1
        }
        var discovery: [RankedItem] = []
        for item in pool.discovery {
            if discovery.count >= requestedDiscovery { break }
            let count = artistCounts[item.artistKey] ?? 0
            guard !taken.contains(item.key), count < maxPerArtist else { continue }
            discovery.append(item)
            taken.insert(item.key)
            artistCounts[item.artistKey] = count + 1
        }
        // Spotifriend addition: if one side ran dry, let the other side's next best fill the gap
        // (the web engine reports a shortfall instead, even when it has spare candidates).
        if backfill, library.count + discovery.count < requestedLibrary + requestedDiscovery {
            for item in stableSortedDescending(pool.library + pool.discovery, by: { $0.score }) {
                if library.count + discovery.count >= requestedLibrary + requestedDiscovery { break }
                let count = artistCounts[item.artistKey] ?? 0
                guard !taken.contains(item.key), count < maxPerArtist else { continue }
                if item.isLibrarySide { library.append(item) } else { discovery.append(item) }
                taken.insert(item.key)
                artistCounts[item.artistKey] = count + 1
            }
        }
        return Selection(tracks: stableSortedDescending(library + discovery, by: { $0.score }),
                         libraryCount: library.count, discoveryCount: discovery.count)
    }

    /// 1–100 relative to the strongest track.
    static func echoScore(_ score: Double, best: Double) -> Int {
        guard best > 0, score.isFinite else { return 1 }
        return max(1, min(100, Int((score / best * 100).rounded())))
    }
}

// MARK: - Small utilities

/// Sort that keeps the original order for ties (JavaScript's sort is stable; Swift's isn't promised to be).
func stableSortedDescending<T>(_ items: [T], by score: (T) -> Double) -> [T] {
    items.enumerated().sorted { a, b in
        let sa = score(a.element), sb = score(b.element)
        return sa != sb ? sa > sb : a.offset < b.offset
    }.map(\.element)
}

func unique(_ names: [String]) -> [String] {
    var seen = Set<String>()
    return names.filter { !$0.isEmpty && seen.insert(EchoKeys.artist($0)).inserted }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}
