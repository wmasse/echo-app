import Foundation
import SFCore

/// What the last build found, for "Found 18 of 25" style messages.
public struct EchoBuildReport: Sendable, Equatable {
    public var requested: Int
    public var requestedLibrary: Int
    public var requestedDiscovery: Int
    public var libraryCount: Int
    public var discoveryCount: Int
    public var friendPickCount: Int
    public var seedCount: Int
    public var total: Int
    /// Songs short of the requested size (0 = full mix).
    public var shortfall: Int
    public var directCandidates: Int
    public var relatedArtists: Int
    /// false when there was no Last.fm key and Echo fell back to catalog search.
    public var usedLastFM: Bool
}

/// Echo's engine, friend-aware. See EchoEngine.swift for the scoring.
@MainActor
public final class LiveEchoBackend: EchoBackend {
    public let lastFMKey: String?
    let lastFM: LastFMClient?
    /// The candidate pool of recent builds, per mix id, so swaps are instant.
    private var pools: [UUID: StoredPool] = [:]
    private var poolOrder: [UUID] = []
    private static let maxStoredPools = 24
    /// Cleaned Last.fm tags per normalized artist name.
    private var tagMemo: [String: [String]] = [:]
    private var tagFetchesInFlight = Set<String>()
    public private(set) var lastReport: EchoBuildReport?

    public convenience init(lastFMKey: String?) {
        let key = Self.usableKey(lastFMKey)
        self.init(lastFMKey: key, lastFM: key.map { LastFMClient(apiKey: $0) })
    }

    init(lastFMKey: String?, lastFM: LastFMClient?) {
        self.lastFMKey = lastFMKey
        self.lastFM = lastFM
    }

    /// Empty or unexpanded build settings ("$(SF_LASTFM_KEY)") mean no key.
    static func usableKey(_ key: String?) -> String? {
        guard let k = key?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty, !k.contains("$(") else { return nil }
        return k
    }

    // MARK: - EchoBackend

    public func buildMix(_ request: EchoRequest, catalog: MusicHub, progress: @escaping @MainActor (EchoProgress) -> Void) async throws -> Mix {
        let (mix, pool, report) = try await build(request, catalog: catalog, progress: progress)
        store(pool, for: mix.id)
        lastReport = report
        let done: String
        if report.shortfall > 0 {
            done = "Found \(report.total) of \(report.requested). The echoes ran thin."
        } else if !report.usedLastFM {
            done = "Your mix is ready (built from catalog search)."
        } else {
            done = "Your mix is ready."
        }
        progress(EchoProgress(phase: done, fraction: 1))
        return mix
    }

    public func replaceTrack(_ trackID: String, in mix: Mix, request: EchoRequest, catalog: MusicHub) async throws -> Mix {
        guard let index = mix.tracks.firstIndex(where: { $0.id == trackID }) else { return mix }
        var stored: StoredPool
        if let existing = pools[mix.id] {
            stored = existing
        } else {
            // Pools live in memory only; after a relaunch, find the candidates again.
            var rebuilt = request
            rebuilt.purpose = mix.purpose
            rebuilt.settings = mix.settings
            if rebuilt.seeds.isEmpty, case .seeds = mix.purpose { rebuilt.seeds = mix.seeds }
            stored = try await build(rebuilt, catalog: catalog, progress: { _ in }).pool
        }

        let old = mix.tracks[index]
        let currentKeys = Set(mix.tracks.map { EchoKeys.song($0.item) })
        stored.used.formUnion(currentKeys)
        var counts: [String: Int] = [:]
        for (i, t) in mix.tracks.enumerated() where i != index { counts[EchoKeys.artist(t.item.primaryArtist), default: 0] += 1 }
        let cap = Self.clamp(mix.settings.maxSongsPerArtist, 1, 50)
        let oldLibrarySide = old.source != .discovery

        let tiers: [(RankedItem) -> Bool] = [
            { $0.friendID == old.friendID && $0.isLibrarySide == oldLibrarySide },
            { $0.friendID == old.friendID },
            { $0.isLibrarySide == oldLibrarySide },
            { _ in true },
        ]
        var replacement: RankedItem?
        for tier in tiers {
            replacement = stored.candidates.first {
                tier($0) && !stored.used.contains($0.key) && (counts[$0.artistKey] ?? 0) < cap
            }
            if replacement != nil { break }
        }
        guard let replacement else {
            throw MusicError.message("That's every echo we found for this mix. Try more seeds or a different mix.")
        }

        var updated = mix
        updated.tracks[index] = MixTrack(
            item: replacement.item, source: replacement.source,
            echoScore: EchoSelector.echoScore(replacement.score, best: stored.best),
            matchedSeeds: replacement.matchedSeeds, friendID: replacement.friendID
        )
        updated.updatedAt = Date()
        stored.used.insert(replacement.key)
        store(stored, for: mix.id)
        return updated
    }

    public func tasteMatch(_ a: TasteProfile, _ b: TasteProfile) -> TasteMatch {
        TasteMath.match(a, b, tags: cachedTags)
    }

    public func summarize(_ profile: TasteProfile, picks: [Pick]) -> TasteSummary {
        let summary = TasteMath.summarize(profile, picks: picks, tags: cachedTags)
        // Tags come from cache (this call is synchronous). Fetch missing ones for next time.
        if lastFM != nil {
            let missing = summary.topArtists.map(\.name).filter { tagMemo[EchoKeys.artist($0)] == nil }
            if !missing.isEmpty { Task { _ = await self.tags(forArtists: missing) } }
        }
        return summary
    }

    public func tags(forArtists artists: [String]) async -> [String: [String]] {
        var out: [String: [String]] = [:]
        var toFetch: [String] = []
        for artist in unique(artists) {
            let key = EchoKeys.artist(artist)
            if let cached = tagMemo[key] ?? diskTags(artist) {
                out[artist] = cached
            } else if lastFM != nil, !tagFetchesInFlight.contains(key) {
                toFetch.append(artist)
            }
        }
        guard let lastFM, !toFetch.isEmpty else { return fill(out, artists) }
        toFetch.forEach { tagFetchesInFlight.insert(EchoKeys.artist($0)) }
        let fetched = await withTaskGroup(of: (String, [String]).self) { group in
            for artist in toFetch {
                group.addTask { (artist, TagFilter.clean(await lastFM.topTags(artist: artist), artist: artist)) }
            }
            var results: [(String, [String])] = []
            for await r in group { results.append(r) }
            return results
        }
        for (artist, tags) in fetched {
            let key = EchoKeys.artist(artist)
            tagMemo[key] = tags
            tagFetchesInFlight.remove(key)
            out[artist] = tags
        }
        return fill(out, artists)
    }

    /// Answers for every name asked about, including spellings that normalize to the same artist.
    private func fill(_ found: [String: [String]], _ artists: [String]) -> [String: [String]] {
        var out = found
        for artist in artists where out[artist] == nil {
            if let tags = tagMemo[EchoKeys.artist(artist)] { out[artist] = tags }
        }
        return out
    }

    private func diskTags(_ artist: String) -> [String]? {
        guard let raw = lastFM?.cachedTopTags(artist: artist) else { return nil }
        let tags = TagFilter.clean(raw, artist: artist)
        tagMemo[EchoKeys.artist(artist)] = tags
        return tags
    }

    private func cachedTags(_ artist: String) -> [String] {
        tagMemo[EchoKeys.artist(artist)] ?? diskTags(artist) ?? []
    }

    // MARK: - Pools

    struct StoredPool {
        /// Every candidate found, best first.
        var candidates: [RankedItem]
        /// The score that maps to Echo score 100.
        var best: Double
        /// Song keys already used (in the mix, or swapped out).
        var used: Set<String>
    }

    private func store(_ pool: StoredPool, for id: UUID) {
        pools[id] = pool
        poolOrder.removeAll { $0 == id }
        poolOrder.append(id)
        while poolOrder.count > Self.maxStoredPools { pools[poolOrder.removeFirst()] = nil }
    }

    // MARK: - Building

    static func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(max(v, lo), hi) }

    private func build(
        _ request: EchoRequest, catalog: MusicHub, progress: @escaping @MainActor (EchoProgress) -> Void
    ) async throws -> (mix: Mix, pool: StoredPool, report: EchoBuildReport) {
        if case .blend(let ids) = request.purpose {
            return try await buildBlend(request, friendIDs: ids, catalog: catalog, progress: progress)
        }
        return try await buildSingle(request, catalog: catalog, progress: progress)
    }

    private func makeEngine(_ catalog: MusicHub, _ progress: @escaping @MainActor (EchoProgress) -> Void) -> EchoEngine {
        EchoEngine(lastFM: lastFM, catalog: catalog) { phase, fraction in progress(EchoProgress(phase: phase, fraction: fraction)) }
    }

    /// Requested library / discovery counts for `size` recommendations, as the web app computes them.
    static func split(size: Int, settings: MixSettings, hasKnown: Bool) -> (library: Int, discovery: Int) {
        guard settings.includeDiscovery else { return (size, 0) }
        let percent = hasKnown ? clamp(settings.libraryPercent, 0, 100) : 0
        let library = Int((Double(size) * Double(percent) / 100).rounded())
        return (library, size - library)
    }

    static func spare(_ discovery: Int) -> Int { discovery > 0 ? min(8, max(3, discovery / 3)) : 0 }

    // MARK: Single-person mixes (.seeds, .forFriend, .fromFriend)

    struct SinglePlan {
        var seeds: [MusicItem]
        var includeSeeds: Bool
        var seedFriendID: UUID?
        var known: [KnownItem]
        var blockedKeys: Set<String>
        var blockedIDs: Set<String>
        var fallbackRelated: [String]
    }

    func plan(_ request: EchoRequest) throws -> SinglePlan {
        let settings = request.settings
        let libraryKnown = request.library.filter { $0.kind == .track }.map { KnownItem(item: $0, source: .library) }
        let usablePicks = request.friendPicks.filter { $0.reaction != .notForMe && $0.item.kind == .track }
        var blockedKeys = Set(request.friendPicks.filter { $0.reaction == .notForMe }.map { EchoKeys.song($0.item) })
        var blockedIDs = Set(request.friendPicks.filter { $0.reaction == .notForMe }.map(\.item.id))
        let explicitSeeds = Array(request.seeds.filter { $0.kind == .track }.prefix(5))

        switch request.purpose {
        case .seeds, .blend:
            guard !explicitSeeds.isEmpty else { throw MusicError.message("Pick at least one seed song to build from.") }
            let picks = settings.includeFriendPicks ? friendKnown(usablePicks, allPicks: request.friendPicks) : []
            return SinglePlan(seeds: explicitSeeds, includeSeeds: settings.includeSeeds, seedFriendID: nil,
                              known: libraryKnown + picks, blockedKeys: blockedKeys, blockedIDs: blockedIDs, fallbackRelated: [])

        case .forFriend(let id):
            // Built from what they like, made of things they don't already know.
            let profile = request.tasteProfiles.first { $0.friendID == id }
            let theirPicks = request.friendPicks.filter { $0.friendIDs.contains(id) }
            let weighted = profile.map(TasteMath.weightedItems) ?? []
            let sentKeys = Set(theirPicks.map { EchoKeys.song($0.item) })
            let seeds = explicitSeeds.isEmpty
                ? Self.topSeeds(weighted + theirPicks.map { (item: $0.item, weight: 0.5) }, avoiding: sentKeys, limit: 5)
                : explicitSeeds
            guard !seeds.isEmpty else {
                throw MusicError.message("Echo needs to know a little about their taste first. Add a pick from them, or link up.")
            }
            for item in weighted.map(\.item) + theirPicks.map(\.item) {
                blockedKeys.insert(EchoKeys.song(item))
                blockedIDs.insert(item.id)
            }
            let otherPicks = settings.includeFriendPicks
                ? friendKnown(usablePicks.filter { !$0.friendIDs.contains(id) }, allPicks: request.friendPicks) : []
            return SinglePlan(seeds: seeds, includeSeeds: false, seedFriendID: id, known: libraryKnown + otherPicks,
                              blockedKeys: blockedKeys, blockedIDs: blockedIDs,
                              fallbackRelated: Self.topArtists(weighted, limit: 15))

        case .fromFriend(let id):
            // "Maya radio": her picks to you, and what they echo.
            let theirPicks = usablePicks.filter { $0.friendIDs.contains(id) }
            let ordered = stableSortedDescending(theirPicks, by: { p in
                let base: Double = p.reaction == .loved ? 3 : p.reaction == .unheard ? 2 : 1
                return base + (p.rating ?? 0) / 10
            })
            var seeds = explicitSeeds.isEmpty ? Self.topSeeds(ordered.map { (item: $0.item, weight: 1.0) }, avoiding: [], limit: 5) : explicitSeeds
            if seeds.isEmpty, let profile = request.tasteProfiles.first(where: { $0.friendID == id }) {
                seeds = Self.topSeeds(TasteMath.weightedItems(profile), avoiding: [], limit: 5)
            }
            guard !seeds.isEmpty else { throw MusicError.message("They haven't put you on to anything yet. Add a pick from them first.") }
            let picks = friendKnown(theirPicks, allPicks: request.friendPicks, extraBoost: 1.15)
            return SinglePlan(seeds: seeds, includeSeeds: settings.includeSeeds, seedFriendID: id, known: libraryKnown + picks,
                              blockedKeys: blockedKeys, blockedIDs: blockedIDs,
                              fallbackRelated: Self.topArtists(theirPicks.map { (item: $0.item, weight: 1.0) }, limit: 15))
        }
    }

    /// Friend picks as candidates, boosted by how that friend's taste lands with you.
    func friendKnown(_ picks: [Pick], allPicks: [Pick], extraBoost: Double = 1) -> [KnownItem] {
        let multipliers = TasteMath.friendMultipliers(allPicks)
        return picks.compactMap { p in
            guard p.reaction != .notForMe, let friend = p.friendIDs.first else { return nil }
            let m = (p.friendIDs.compactMap { multipliers[$0] }.max() ?? 1) * TasteMath.reactionBonus(p) * extraBoost
            return KnownItem(item: p.item, source: .friendPick, friendID: friend, multiplier: m, floor: 0.18)
        }
    }

    /// Strongest tracks, one per artist first; things to avoid only if nothing else is left.
    static func topSeeds(_ weighted: [(item: MusicItem, weight: Double)], avoiding: Set<String>, limit: Int) -> [MusicItem] {
        let tracks = stableSortedDescending(weighted.filter { $0.item.kind == .track }, by: { $0.weight }).map(\.item)
        var seeds: [MusicItem] = []
        var keys = Set<String>(), artists = Set<String>()
        func take(_ allowAvoided: Bool, _ allowRepeatArtist: Bool) {
            for item in tracks where seeds.count < limit {
                let key = EchoKeys.song(item), artist = EchoKeys.artist(item.primaryArtist)
                guard !keys.contains(key), allowAvoided || !avoiding.contains(key), allowRepeatArtist || !artists.contains(artist) else { continue }
                seeds.append(item); keys.insert(key); artists.insert(artist)
            }
        }
        take(false, false)
        take(true, false)
        if seeds.count < min(2, limit) { take(true, true) }
        return seeds
    }

    static func topArtists(_ weighted: [(item: MusicItem, weight: Double)], limit: Int) -> [String] {
        let aw = TasteMath.artistWeights(weighted)
        return stableSortedDescending(aw.order, by: { aw.weights[$0] ?? 0 }).prefix(limit).compactMap { aw.names[$0] }
    }

    private func buildSingle(
        _ request: EchoRequest, catalog: MusicHub, progress: @escaping @MainActor (EchoProgress) -> Void
    ) async throws -> (mix: Mix, pool: StoredPool, report: EchoBuildReport) {
        let plan = try plan(request)
        let settings = request.settings
        let size = Self.clamp(settings.size, 5, 50)
        let cap = Self.clamp(settings.maxSongsPerArtist, 1, 50)
        let included = plan.includeSeeds ? plan.seeds : []
        // As the web app: ask for at least 5, then trim to what's left after the seeds.
        let recommendations = max(5, size - included.count)
        let finalCount = max(0, size - included.count)
        let split = Self.split(size: recommendations, settings: settings, hasKnown: !plan.known.isEmpty)

        let engine = makeEngine(catalog, progress)
        let pool = try await engine.run(EngineInput(
            seeds: plan.seeds, known: plan.known, blockedKeys: plan.blockedKeys, blockedIDs: plan.blockedIDs,
            requestedLibrary: split.library, requestedDiscovery: split.discovery, spareDiscovery: Self.spare(split.discovery), maxPerArtist: cap,
            fallbackRelatedArtists: plan.fallbackRelated, service: request.service
        ))
        progress(EchoProgress(phase: EchoCopy.picking, fraction: 0.92))

        var counts: [String: Int] = [:]
        for seed in included { counts[EchoKeys.artist(EchoKeys.primary(seed.artistLine)), default: 0] += 1 }
        let selection = EchoSelector.select(pool, requestedLibrary: split.library, requestedDiscovery: split.discovery,
                                            maxPerArtist: cap, artistCounts: counts, takenKeys: Set(included.map(EchoKeys.song)))
        let picked = Array(selection.tracks.prefix(finalCount))
        let best = picked.first?.score ?? 1

        let tracks = included.map { MixTrack(item: $0, source: .seed, echoScore: 100, matchedSeeds: 1, friendID: plan.seedFriendID) }
            + picked.map { MixTrack(item: $0.item, source: $0.source, echoScore: EchoSelector.echoScore($0.score, best: best),
                                    matchedSeeds: $0.matchedSeeds, friendID: $0.friendID) }

        var mix = Mix(title: request.title, purpose: request.purpose, seeds: plan.seeds, tracks: tracks, settings: settings)
        if case .forFriend(let id) = request.purpose,
           let mine = request.tasteProfiles.first(where: { $0.friendID == nil }),
           let theirs = request.tasteProfiles.first(where: { $0.friendID == id }) {
            mix.tasteMatch = tasteMatch(mine, theirs).score
        }

        let stored = StoredPool(candidates: stableSortedDescending(pool.library + pool.discovery, by: { $0.score }),
                                best: best, used: Set(tracks.map { EchoKeys.song($0.item) }))
        let report = EchoBuildReport(
            requested: size, requestedLibrary: split.library, requestedDiscovery: split.discovery,
            libraryCount: picked.filter { $0.source == .library }.count,
            discoveryCount: picked.filter { $0.source == .discovery }.count,
            friendPickCount: picked.filter { $0.source == .friendPick }.count,
            seedCount: included.count, total: tracks.count, shortfall: max(0, size - tracks.count),
            directCandidates: pool.directCandidates, relatedArtists: pool.relatedArtists, usedLastFM: pool.usedLastFM
        )
        return (mix, stored, report)
    }

    // MARK: Blends

    /// Each person's taste: the profile the app passed, else whatever the request tells us.
    func blendProfile(_ person: UUID?, _ request: EchoRequest) -> TasteProfile {
        if let p = request.tasteProfiles.first(where: { $0.friendID == person }) { return p }
        var items: [MusicItem] = []
        var weights: [String: Double] = [:]
        if let person {
            for p in request.friendPicks where p.friendIDs.contains(person) && p.reaction != .notForMe {
                items.append(p.item); weights[p.item.id, default: 0] += p.reaction == .loved ? 1 : 0.8
            }
        } else {
            for p in request.friendPicks where TasteMath.isHit(p) { items.append(p.item); weights[p.item.id] = 1 }
            for item in request.seeds where weights[item.id] == nil { items.append(item); weights[item.id] = 1 }
            for item in request.library.prefix(300) where weights[item.id] == nil { items.append(item); weights[item.id] = 0.6 }
        }
        return TasteProfile(friendID: person, items: items, weights: weights)
    }

    private func buildBlend(
        _ request: EchoRequest, friendIDs: [UUID], catalog: MusicHub, progress: @escaping @MainActor (EchoProgress) -> Void
    ) async throws -> (mix: Mix, pool: StoredPool, report: EchoBuildReport) {
        var people: [UUID?] = [nil]
        for id in friendIDs where !people.contains(id) { people.append(id) }
        let profiles = people.map { blendProfile($0, request) }
        let weighted = profiles.map(TasteMath.weightedItems)
        let settings = request.settings
        let size = Self.clamp(settings.size, 5, 50)
        let cap = Self.clamp(settings.maxSongsPerArtist, 1, 50)

        progress(EchoProgress(phase: EchoCopy.blendShared, fraction: 0.02))
        if lastFM != nil {
            _ = await tags(forArtists: weighted.flatMap { Self.topArtists($0, limit: 6) })
        }
        try Task.checkCancellation()

        // Bridge song and compatibility first: they shape the opening of the mix.
        var pairScores: [Int] = []
        for i in profiles.indices { for j in profiles.indices where j > i { pairScores.append(tasteMatch(profiles[i], profiles[j]).score) } }
        let matchScore = pairScores.isEmpty ? nil : Int((Double(pairScores.reduce(0, +)) / Double(pairScores.count)).rounded())
        let bridge = blendBridge(profiles, weighted)

        let notForMe = request.friendPicks.filter { $0.reaction == .notForMe }
        let perPerson = Int((Double(size) / Double(people.count)).rounded(.up)) + 2
        let seedsEach = Self.clamp(6 / people.count, 1, 3)
        var streams: [[RankedItem]] = []
        var allCandidates: [RankedItem] = []
        var allSeeds: [MusicItem] = []
        var usedLastFM = lastFM != nil, direct = 0, related = 0

        for (i, person) in people.enumerated() {
            let seeds = person == nil && !request.seeds.isEmpty
                ? Array(request.seeds.filter { $0.kind == .track }.prefix(5))
                : Self.topSeeds(weighted[i], avoiding: [], limit: seedsEach)
            guard !seeds.isEmpty else { streams.append([]); continue }
            allSeeds += seeds

            let source: MixTrackSource = person == nil ? .library : .friendPick
            var knownItems = weighted[i].map(\.item)
            if person == nil { knownItems = request.library + knownItems }
            let known = knownItems.filter { $0.kind == .track }.map { KnownItem(item: $0, source: source, friendID: person) }
            let split = Self.split(size: perPerson, settings: settings, hasKnown: !known.isEmpty)

            let engine = makeEngine(catalog, progress)
            let lo = 0.05 + 0.85 * Double(i) / Double(people.count)
            engine.progressRange = lo...(lo + 0.85 / Double(people.count))
            let pool = try await engine.run(EngineInput(
                seeds: seeds, known: known,
                blockedKeys: Set(notForMe.map { EchoKeys.song($0.item) }), blockedIDs: Set(notForMe.map(\.item.id)),
                requestedLibrary: split.library, requestedDiscovery: split.discovery, spareDiscovery: Self.spare(split.discovery), maxPerArtist: cap,
                fallbackRelatedArtists: Self.topArtists(weighted[i], limit: 15), service: request.service, discoveryFriendID: person
            ))
            usedLastFM = pool.usedLastFM; direct += pool.directCandidates; related += pool.relatedArtists

            // Their stream: their seeds, then their own split-honoring picks, then everything else they found.
            let selection = EchoSelector.select(pool, requestedLibrary: split.library, requestedDiscovery: split.discovery,
                                                maxPerArtist: cap, artistCounts: [:])
            let chosen = Set(selection.tracks.map(\.key))
            let rest = stableSortedDescending((pool.library + pool.discovery).filter { !chosen.contains($0.key) }, by: { $0.score })
            let top = max(selection.tracks.first?.score ?? 1, 1)
            let seedItems = settings.includeSeeds
                ? seeds.map { RankedItem(item: $0, score: top, matchedSeeds: 1, source: source, friendID: person) } : []
            streams.append(seedItems + selection.tracks + rest)
            allCandidates += seedItems + selection.tracks + rest
        }
        guard streams.contains(where: { !$0.isEmpty }) else {
            throw MusicError.message("Nobody in this blend has enough picks yet. Add a few songs first.")
        }
        progress(EchoProgress(phase: EchoCopy.picking, fraction: 0.92))

        // Round-robin: each round everyone gets their next best song, ordered by score.
        var taken = Set<String>()
        var counts: [String: Int] = [:]
        var tracks: [MixTrack] = []
        if let bridge {
            let item = bridge.item
            taken.insert(EchoKeys.song(item))
            counts[EchoKeys.artist(item.primaryArtist), default: 0] += 1
            let inLibrary = request.library.contains { $0.isSameItem(as: item) } || weighted[0].contains { $0.item.isSameItem(as: item) }
            tracks.append(MixTrack(item: item, source: inLibrary ? .library : .friendPick, echoScore: 100,
                                   matchedSeeds: bridge.people, friendID: people.count == 2 ? people[1] : nil))
        }
        var cursors = Array(repeating: 0, count: streams.count)
        var picked: [RankedItem] = []
        while tracks.count + picked.count < size {
            var round: [RankedItem] = []
            for s in streams.indices {
                while cursors[s] < streams[s].count {
                    let c = streams[s][cursors[s]]
                    cursors[s] += 1
                    if taken.contains(c.key) || (counts[c.artistKey] ?? 0) >= cap { continue }
                    taken.insert(c.key)
                    counts[c.artistKey, default: 0] += 1
                    round.append(c)
                    break
                }
            }
            if round.isEmpty { break }
            picked += stableSortedDescending(round, by: { $0.score }).prefix(size - tracks.count - picked.count)
        }
        let best = picked.map(\.score).max() ?? 1
        tracks += picked.map { MixTrack(item: $0.item, source: $0.source, echoScore: EchoSelector.echoScore($0.score, best: best),
                                        matchedSeeds: $0.matchedSeeds, friendID: $0.friendID) }

        var mix = Mix(title: request.title, purpose: request.purpose, seeds: allSeeds, tracks: tracks, settings: settings)
        mix.tasteMatch = matchScore
        let stored = StoredPool(candidates: stableSortedDescending(allCandidates, by: { $0.score }), best: best,
                                used: Set(tracks.map { EchoKeys.song($0.item) }))
        let report = EchoBuildReport(
            requested: size, requestedLibrary: 0, requestedDiscovery: 0,
            libraryCount: tracks.filter { $0.source == .library }.count,
            discoveryCount: tracks.filter { $0.source == .discovery }.count,
            friendPickCount: tracks.filter { $0.source == .friendPick }.count,
            seedCount: 0, total: tracks.count, shortfall: max(0, size - tracks.count),
            directCandidates: direct, relatedArtists: related, usedLastFM: usedLastFM
        )
        return (mix, stored, report)
    }

    /// The song most people in the blend share (heaviest combined weight); with two people,
    /// the taste-match bridge.
    func blendBridge(_ profiles: [TasteProfile], _ weighted: [[(item: MusicItem, weight: Double)]]) -> (item: MusicItem, people: Int)? {
        guard profiles.count >= 2 else { return nil }
        var tally: [String: (item: MusicItem, people: Int, weight: Double, order: Int)] = [:]
        var aliases: [String: String] = [:]
        for list in weighted {
            var countedHere = Set<String>()
            for (item, w) in list where item.kind == .track {
                let keys = TasteMath.identityKeys(item)
                let canonical = keys.lazy.compactMap { aliases[$0] }.first ?? keys.last!
                for k in keys { aliases[k] = canonical }
                var entry = tally[canonical] ?? (item: item, people: 0, weight: 0, order: tally.count)
                if countedHere.insert(canonical).inserted { entry.people += 1 }
                entry.weight += w
                tally[canonical] = entry
            }
        }
        let shared = tally.values.filter { $0.people >= 2 }.sorted {
            if $0.people != $1.people { return $0.people > $1.people }
            if $0.weight != $1.weight { return $0.weight > $1.weight }
            return $0.order < $1.order
        }
        if let top = shared.first { return (top.item, top.people) }
        if let bridge = tasteMatch(profiles[0], profiles[1]).bridgeSong { return (bridge, 1) }
        return nil
    }
}
