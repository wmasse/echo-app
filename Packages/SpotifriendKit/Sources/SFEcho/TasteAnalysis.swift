import Foundation
import SFCore

// Taste match (Blend-style compatibility), taste summaries and their headlines, and the friend
// hit-rate math the engine uses to boost picks. All deterministic: no AI, no randomness.

enum TasteMath {
    // MARK: Identity

    /// Every key an item can be matched by: ISRC, service IDs, normalized name + artist.
    static func identityKeys(_ item: MusicItem) -> [String] {
        var keys: [String] = []
        if let isrc = item.isrc, !isrc.isEmpty { keys.append("isrc:\(isrc.uppercased())") }
        if let id = item.spotifyID { keys.append("spotify:\(item.kind.rawValue):\(id)") }
        if let id = item.appleMusicID { keys.append("apple:\(item.kind.rawValue):\(id)") }
        keys.append("name:\(item.kind.rawValue):\(TrackIdentity.key(name: item.name, artist: item.artistLine))")
        return keys
    }

    /// Profile items with their weights (default 1), de-duplicated by identity.
    static func weightedItems(_ profile: TasteProfile) -> [(item: MusicItem, weight: Double)] {
        var out: [(item: MusicItem, weight: Double)] = []
        var index: [String: Int] = [:]
        for item in profile.items {
            let w = max(profile.weights[item.id] ?? 1, 0)
            if let i = identityKeys(item).lazy.compactMap({ index[$0] }).first {
                out[i].weight += w
            } else {
                for key in identityKeys(item) { index[key] = out.count }
                out.append((item, w))
            }
        }
        return out
    }

    /// The artist an item speaks for (an artist item is its own artist).
    static func artistName(_ item: MusicItem) -> String { item.kind == .artist ? item.name : item.primaryArtist }

    /// Total weight per artist (normalized key), plus a display name for each key.
    static func artistWeights(_ items: [(item: MusicItem, weight: Double)]) -> (weights: [String: Double], names: [String: String], order: [String]) {
        var weights: [String: Double] = [:]
        var names: [String: String] = [:]
        var order: [String] = []
        for (item, w) in items {
            let name = artistName(item)
            let key = EchoKeys.artist(name)
            guard !key.isEmpty else { continue }
            if names[key] == nil { names[key] = name; order.append(key) }
            weights[key, default: 0] += w
        }
        return (weights, names, order)
    }

    /// How much two distributions overlap, 0–1 (sum of the smaller share of each key).
    static func intersection(_ a: [String: Double], _ b: [String: Double]) -> Double {
        let ta = a.values.reduce(0, +), tb = b.values.reduce(0, +)
        guard ta > 0, tb > 0 else { return 0 }
        return a.reduce(0) { sum, entry in sum + min(entry.value / ta, (b[entry.key] ?? 0) / tb) }
    }

    /// A profile's tag distribution from its strongest artists' tags.
    static func tagWeights(_ items: [(item: MusicItem, weight: Double)], tags: (String) -> [String], artists: Int = 8) -> [String: Double] {
        let aw = artistWeights(items)
        let top = stableSortedDescending(aw.order, by: { aw.weights[$0] ?? 0 }).prefix(artists)
        var out: [String: Double] = [:]
        for key in top {
            for (rank, tag) in tags(aw.names[key] ?? key).prefix(6).enumerated() {
                out[tag, default: 0] += (aw.weights[key] ?? 0) * (1 - 0.12 * Double(rank))
            }
        }
        return out
    }

    // MARK: Taste match

    static func match(_ a: TasteProfile, _ b: TasteProfile, tags: (String) -> [String]) -> TasteMatch {
        let ia = weightedItems(a), ib = weightedItems(b)
        guard !ia.isEmpty, !ib.isEmpty else {
            return TasteMatch(score: 0, sharedArtists: [], sharedItems: [], bridgeSong: nil,
                              summary: "Not enough to compare yet. A few more picks and this fills in.")
        }

        // Shared items (by ISRC / service ID / name), weighted by the smaller side.
        var bIndex: [String: Int] = [:]
        for (i, entry) in ib.enumerated() { for key in identityKeys(entry.item) where bIndex[key] == nil { bIndex[key] = i } }
        var shared: [(item: MusicItem, combined: Double, overlap: Double)] = []
        for entry in ia {
            guard let j = identityKeys(entry.item).lazy.compactMap({ bIndex[$0] }).first else { continue }
            shared.append((entry.item, entry.weight + ib[j].weight, min(entry.weight, ib[j].weight)))
        }
        let totalA = ia.reduce(0) { $0 + $1.weight }, totalB = ib.reduce(0) { $0 + $1.weight }
        let itemScore = min(1, shared.reduce(0) { $0 + $1.overlap } / max(min(totalA, totalB), 0.0001))

        // Shared artists, histogram intersection.
        let wa = artistWeights(ia), wb = artistWeights(ib)
        let artistScore = intersection(wa.weights, wb.weights)
        let ta = wa.weights.values.reduce(0, +), tb = wb.weights.values.reduce(0, +)
        let sharedArtistKeys = stableSortedDescending(wa.order.filter { wb.weights[$0] != nil }, by: { key in
            min((wa.weights[key] ?? 0) / ta, (wb.weights[key] ?? 0) / tb)
        })
        let sharedArtists = sharedArtistKeys.prefix(20).map { wa.names[$0] ?? $0 }

        // Shared tags (only when both sides have some cached).
        let tagsA = tagWeights(ia, tags: tags), tagsB = tagWeights(ib, tags: tags)
        let hasTags = !tagsA.isEmpty && !tagsB.isEmpty
        let tagScore = hasTags ? intersection(tagsA, tagsB) : 0
        let sharedTag = hasTags
            ? stableSortedDescending(tagsA.keys.sorted().filter { tagsB[$0] != nil }, by: { min(tagsA[$0]!, tagsB[$0]!) }).first
            : nil

        let raw = hasTags
            ? 0.30 * itemScore + 0.50 * artistScore + 0.20 * tagScore
            : 0.375 * itemScore + 0.625 * artistScore
        // Overlap between two real people is small in absolute terms; the square root spreads it
        // the way Blend-style percentages read (a fifth of your artists in common ≈ 45%).
        let score = max(0, min(100, Int((100 * raw.squareRoot()).rounded())))

        // Bridge: the shared song you both weight most; else A's song by the artist B rates most.
        let sharedSorted = stableSortedDescending(shared, by: { $0.combined })
        var bridge = sharedSorted.first { $0.item.kind == .track }?.item ?? sharedSorted.first?.item
        if bridge == nil {
            let candidates = ia.filter { $0.item.kind == .track && (wb.weights[EchoKeys.artist($0.item.primaryArtist)] ?? 0) > 0 }
            bridge = stableSortedDescending(candidates, by: { (wb.weights[EchoKeys.artist($0.item.primaryArtist)] ?? 0) * 10 + $0.weight }).first?.item
        }

        return TasteMatch(score: score, sharedArtists: sharedArtists, sharedItems: sharedSorted.map(\.item), bridgeSong: bridge,
                          summary: matchSummary(score: score, artists: sharedArtists, tag: sharedTag, sharedSongs: shared.count))
    }

    static func matchSummary(score: Int, artists: [String], tag: String?, sharedSongs: Int) -> String {
        let tagClause = tag.map { ", with a shared soft spot for \($0)" } ?? ""
        switch (artists.count, tag) {
        case (2..., _) where score >= 80:
            return "Practically the same ears: you both keep coming back to \(artists[0]) and \(artists[1])\(tagClause)."
        case (2..., _):
            return "You both keep coming back to \(artists[0]) and \(artists[1])\(tagClause)."
        case (1, _):
            return "You meet in the middle at \(artists[0])\(tag.map { " and a love of \($0)" } ?? "")."
        case (0, let tag?):
            return "Different artists, same pull toward \(tag)."
        default:
            return sharedSongs > 0 ? "A few songs in common, and plenty left to trade." : "Not much overlap yet, which makes swapping songs more fun."
        }
    }

    // MARK: Hit rate & friend boosts

    static func isHit(_ p: Pick) -> Bool { p.reaction == .loved || (p.rating ?? 0) >= 4 }
    static func isReacted(_ p: Pick) -> Bool { p.reaction != .unheard || p.rating != nil }

    /// Share of reacted-to picks you loved (or rated 4+). nil when nothing has been reacted to.
    static func hitRate(_ picks: [Pick]) -> Double? {
        let reacted = picks.filter(isReacted)
        guard !reacted.isEmpty else { return nil }
        return Double(reacted.filter(isHit).count) / Double(reacted.count)
    }

    /// Per friend: 0.7 (their picks never land) … 1.3 (always land); 1.0 with no history.
    static func friendMultipliers(_ picks: [Pick]) -> [UUID: Double] {
        var hits: [UUID: Int] = [:], reacted: [UUID: Int] = [:]
        for p in picks {
            for f in p.friendIDs {
                if isReacted(p) { reacted[f, default: 0] += 1 }
                if isHit(p) { hits[f, default: 0] += 1 }
            }
        }
        var out: [UUID: Double] = [:]
        for f in Set(picks.flatMap(\.friendIDs)) {
            let smoothed = (Double(hits[f] ?? 0) + 1) / (Double(reacted[f] ?? 0) + 2)
            out[f] = 0.7 + 0.6 * smoothed
        }
        return out
    }

    /// How this one pick landed with you.
    static func reactionBonus(_ p: Pick) -> Double {
        var bonus: Double
        switch p.reaction {
        case .loved: bonus = 1.1
        case .unheard: bonus = 1.05  // still waiting for you: worth surfacing
        case .heard: bonus = 1.0
        case .notForMe: bonus = 0
        }
        if let rating = p.rating { bonus *= rating >= 4 ? 1.1 : rating <= 2 ? 0.8 : 1 }
        return bonus
    }

    // MARK: Summary

    static func decade(_ releaseYear: String?) -> Int? {
        guard let s = releaseYear, s.count >= 4, let year = Int(s.prefix(4)), (1900...2100).contains(year) else { return nil }
        return year / 10 * 10
    }

    /// "’90s" for last century, "2010s" for this one.
    static func shortDecade(_ decade: Int) -> String {
        decade < 2000 ? "’\(String(format: "%02d", decade % 100))s" : "\(decade)s"
    }

    static func summarize(_ profile: TasteProfile, picks: [Pick], tags: (String) -> [String]) -> TasteSummary {
        let items = weightedItems(profile)
        let aw = artistWeights(items)
        var counts: [String: Int] = [:]
        for (item, _) in items { counts[EchoKeys.artist(artistName(item)), default: 0] += 1 }
        let topKeys = aw.order.sorted {
            let ca = counts[$0] ?? 0, cb = counts[$1] ?? 0
            if ca != cb { return ca > cb }
            let wa = aw.weights[$0] ?? 0, wb = aw.weights[$1] ?? 0
            return wa != wb ? wa > wb : $0 < $1
        }
        let topArtists = topKeys.prefix(6).map { (name: aw.names[$0] ?? $0, count: counts[$0] ?? 0) }

        var decades: [Int: Int] = [:]
        for (item, _) in items { if let d = decade(item.releaseYear) { decades[d, default: 0] += 1 } }
        let eras = decades.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key > $1.key }
            .map { (decade: "\($0.key)s", count: $0.value) }

        let tagDistribution = tagWeights(items, tags: tags)
        let topTags = tagDistribution.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5).map(\.key)

        let totalDated = decades.values.reduce(0, +)
        let dominant = decades.max { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key }
        let era = dominant.flatMap { totalDated >= 3 && Double($0.value) / Double(totalDated) >= 0.4 ? shortDecade($0.key) : nil }

        return TasteSummary(
            topArtists: topArtists, tags: topTags, eras: eras, hitRate: hitRate(picks),
            headline: headline(tags: topTags, era: era, topArtist: topArtists.first?.name)
        )
    }

    /// What a tag feels like, for headlines.
    static let imagery: [String: String] = [
        "shoegaze": "walls of reverb", "dream pop": "soft focus", "ambient": "quiet rooms", "punk": "three chords",
        "post-punk": "cold basslines", "jazz": "late-night horns", "soul": "warm vinyl", "neo-soul": "warm vinyl",
        "folk": "back porches", "indie folk": "back porches", "metal": "loud amps", "electronic": "blinking synths",
        "house": "4am dance floors", "techno": "warehouse lights", "hip-hop": "head-nod beats", "hip hop": "head-nod beats",
        "rap": "sharp bars", "rnb": "slow jams", "r&b": "slow jams", "indie": "bedroom guitars", "indie rock": "bedroom guitars",
        "pop": "big choruses", "country": "dirt roads", "classical": "concert halls", "emo": "heartbreak",
        "singer-songwriter": "confessional lyrics", "lo-fi": "tape hiss", "psychedelic": "colour", "disco": "mirror balls",
        "funk": "tight grooves", "reggae": "offbeats", "blues": "bent notes", "rock": "guitars", "alternative": "left turns",
        "synthpop": "neon", "synth-pop": "neon", "new wave": "neon", "trip-hop": "smoky rooms", "grunge": "flannel",
        "garage rock": "fuzz pedals", "bedroom pop": "fairy lights", "k-pop": "perfect choreography", "jungle": "breakbeats",
        "drum and bass": "breakbeats", "afrobeats": "sunlit grooves", "latin": "late summer", "experimental": "strange corners",
    ]

    static func headline(tags: [String], era: String?, topArtist: String?) -> String {
        let seed = stableHash([topArtist ?? "", tags.first ?? "", era ?? ""].joined(separator: "|"))
        func pick(_ options: [String]) -> String { options[Int(seed % UInt64(options.count))] }
        if tags.count >= 2 {
            let (a, b) = (tags[0], tags[1])
            var options = [
                "Lives somewhere between \(imagery[a] ?? a) and \(imagery[b] ?? b)",
                "Mostly \(a), with a soft spot for \(b)",
                "\(a.capitalizedFirst) at heart, \(b) on the weekends",
            ]
            if let era { options.append("\(era) \(a), with a \(b) streak") }
            return pick(options)
        }
        if let tag = tags.first {
            if let era { return pick(["\(era) \(tag) at heart", "Forever \(era) \(tag)"]) }
            return pick(["\(tag.capitalizedFirst) through and through", "All roads lead to \(imagery[tag] ?? tag)"])
        }
        if let era { return pick(["Stuck lovingly in the \(era)", "Mostly \(era) records"]) }
        if let topArtist, !topArtist.isEmpty { return "Always circling back to \(topArtist)" }
        return "Still getting to know this taste"
    }

    /// FNV-1a: stable across launches (Swift's Hasher is seeded per process).
    static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return h
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
