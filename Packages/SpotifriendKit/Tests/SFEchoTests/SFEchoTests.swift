import Foundation
import Testing
import SFCore
@testable import SFEcho

// MARK: - Fixtures

func track(_ name: String, _ artist: String, year: String? = nil, id: String? = nil) -> MusicItem {
    MusicItem(kind: .track, name: name, artistNames: artist.components(separatedBy: " & "), releaseYear: year,
              appleMusicID: id ?? "\(artist)-\(name)".replacingOccurrences(of: " ", with: "_"))
}

/// A catalog that answers searches by matching every query word against "name artist".
@MainActor
final class FakeCatalog: MusicBackend {
    var tracks: [MusicItem]
    var searches: [String] = []
    init(_ tracks: [MusicItem]) { self.tracks = tracks }

    func accounts() -> [MusicAccount] { [] }
    func connect(_ service: MusicService) async throws {}
    func disconnect(_ service: MusicService) {}
    func search(_ query: String, preferring: MusicService?) async throws -> SearchResults {
        searches.append(query)
        let words = TrackIdentity.normalizeText(query).split(separator: " ")
        let hits = tracks.filter { t in
            let hay = TrackIdentity.normalizeText("\(t.name) \(t.artistLine)")
            return words.allSatisfy { hay.contains($0) }
        }
        return SearchResults(tracks: Array(hits.prefix(25)))
    }
    func items(fromLinksIn text: String) async throws -> [MusicItem] { [] }
    func enrich(_ item: MusicItem) async -> MusicItem { item }
    func match(_ item: MusicItem, on service: MusicService) async -> MusicItem? { item }
    func nowPlaying() async -> NowPlaying? { nil }
    func recentlyPlayed() async throws -> [RecentPlay] { [] }
    func librarySongs(limit: Int) async throws -> [MusicItem] { [] }
    func play(_ items: [MusicItem], on service: MusicService?) async throws -> PlayResult { .playingPreview }
    func enqueue(_ item: MusicItem) async throws {}
    func pause() async {}
    func isSaved(_ items: [MusicItem]) async -> [String: Bool] { [:] }
    func setSaved(_ saved: Bool, item: MusicItem) async throws {}
    func savePlaylist(existingID: String?, name: String, description: String, items: [MusicItem], on service: MusicService) async throws -> PlaylistRef {
        PlaylistRef(service: service, id: "x", url: nil)
    }
    func open(_ item: MusicItem, in service: MusicService?) {}
    func shareURL(for item: MusicItem) -> URL? { nil }
}

/// Canned Last.fm: answers by method + artist (+ track). Anything else is "not found".
final class CannedLastFM: EchoHTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: String] = [:]
    private(set) var calls = 0

    static func key(_ method: String, _ artist: String, _ track: String? = nil) -> String {
        [method, artist.lowercased(), track?.lowercased() ?? ""].joined(separator: "|")
    }

    func similarTracks(_ artist: String, _ track: String, _ rows: [(String, String, Double)]) {
        let json = rows.map { #"{"name":"\#($0.0)","match":\#($0.2),"artist":{"name":"\#($0.1)"}}"# }.joined(separator: ",")
        responses[Self.key("track.getsimilar", artist, track)] = #"{"similartracks":{"track":[\#(json)]}}"#
    }

    func similarArtists(_ artist: String, _ rows: [(String, Double)]) {
        let json = rows.map { #"{"name":"\#($0.0)","match":"\#($0.1)"}"# }.joined(separator: ",")
        responses[Self.key("artist.getsimilar", artist)] = #"{"similarartists":{"artist":[\#(json)]}}"#
    }

    func tags(_ artist: String, _ tags: [(String, Int)]) {
        let json = tags.map { #"{"name":"\#($0.0)","count":\#($0.1)}"# }.joined(separator: ",")
        responses[Self.key("artist.gettoptags", artist)] = #"{"toptags":{"tag":[\#(json)]}}"#
    }

    func get(_ url: URL, timeout: TimeInterval) async throws -> (Data, Int) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let key = Self.key(q("method") ?? "", q("artist") ?? "", q("track"))
        lock.lock(); calls += 1; let body = responses[key]; lock.unlock()
        return (Data((body ?? #"{"error":6,"message":"Not found"}"#).utf8), 200)
    }
}

@MainActor
func makeBackend(_ lastFM: CannedLastFM?) -> LiveEchoBackend {
    LiveEchoBackend(lastFMKey: lastFM == nil ? nil : "test",
                    lastFM: lastFM.map { LastFMClient(apiKey: "test", http: $0, cache: nil, backoff: [.zero]) })
}

func settings(size: Int, library: Int = 60, perArtist: Int = 3, includeSeeds: Bool = false, friendPicks: Bool = true) -> MixSettings {
    var s = MixSettings()
    s.size = size; s.libraryPercent = library; s.maxSongsPerArtist = perArtist
    s.includeSeeds = includeSeeds; s.includeFriendPicks = friendPicks
    return s
}

// MARK: - Engine port

@MainActor @Test func scoringFollowsTheWebEngine() async throws {
    let seedA = track("Seed One", "Seed A"), seedB = track("Seed Two", "Seed B")
    let lastFM = CannedLastFM()
    lastFM.similarTracks("Seed A", "Seed One", [("X", "Art1", 1), ("Y", "Art2", 0.5), ("Z", "Art3", 0.2)])
    lastFM.similarTracks("Seed B", "Seed Two", [("Y", "Art2", 0.9), ("W", "Art4", 0.1)])
    let catalog = MusicHub(backend: FakeCatalog([seedA, seedB, track("X", "Art1"), track("Y", "Art2"), track("Z", "Art3"), track("W", "Art4")]))
    let echo = makeBackend(lastFM)

    var phases: [String] = []
    let mix = try await echo.buildMix(EchoRequest(title: "t", purpose: .seeds, seeds: [seedA, seedB], settings: settings(size: 5)),
                                      catalog: catalog) { phases.append($0.phase) }

    // X: 1·0.75 + 1·0.25 = 1.0. Y: avg(0.625, 0.975) + 0.08 = 0.88. W: 0.4. Z: 0.30.
    #expect(mix.tracks.map(\.item.name) == ["X", "Y", "W", "Z"])
    #expect(mix.tracks.map(\.echoScore) == [100, 88, 40, 30])
    #expect(mix.tracks[1].matchedSeeds == 2)
    #expect(mix.tracks.allSatisfy { $0.source == .discovery })
    #expect(echo.lastReport?.shortfall == 1)
    #expect(phases.contains(EchoCopy.listening) && phases.contains(EchoCopy.threads) && phases.contains(EchoCopy.picking))
}

@MainActor @Test func artistCapIsHonored() async throws {
    let seed = track("Seed", "Seeder")
    let lastFM = CannedLastFM()
    var rows: [(String, String, Double)] = (1...6).map { ("Hog \($0)", "Hogger", 1) }
    rows += (1...6).map { ("Song \($0)", "Artist \($0)", 0.5) }
    lastFM.similarTracks("Seeder", "Seed", rows)
    let catalog = MusicHub(backend: FakeCatalog([seed] + rows.map { track($0.0, $0.1) }))
    let mix = try await makeBackend(lastFM).buildMix(
        EchoRequest(title: "t", purpose: .seeds, seeds: [seed], settings: settings(size: 8, perArtist: 2)), catalog: catalog) { _ in }
    #expect(mix.tracks.count == 8)
    #expect(mix.tracks.filter { $0.item.primaryArtist == "Hogger" }.count == 2)
    let byArtist = Dictionary(grouping: mix.tracks, by: \.item.primaryArtist)
    #expect(byArtist.values.allSatisfy { $0.count <= 2 })
}

@MainActor @Test func includedSeedsCountTowardTheCapAndLeadTheMix() async throws {
    let seed = track("Seed", "Hogger")
    let lastFM = CannedLastFM()
    let rows: [(String, String, Double)] = (1...4).map { ("Hog \($0)", "Hogger", 1) } + (1...8).map { ("Song \($0)", "Artist \($0)", 0.5) }
    lastFM.similarTracks("Hogger", "Seed", rows)
    let catalog = MusicHub(backend: FakeCatalog([seed] + rows.map { track($0.0, $0.1) }))
    let mix = try await makeBackend(lastFM).buildMix(
        EchoRequest(title: "t", purpose: .seeds, seeds: [seed], settings: settings(size: 6, perArtist: 2, includeSeeds: true)),
        catalog: catalog) { _ in }
    #expect(mix.tracks.first?.source == .seed)
    #expect(mix.tracks.count == 6)
    #expect(mix.tracks.filter { $0.item.primaryArtist == "Hogger" }.count == 2)
}

@MainActor @Test func librarySplitFollowsLibraryPercent() async throws {
    let seed = track("Seed", "Seeder")
    let lastFM = CannedLastFM()
    let rows: [(String, String, Double)] = (1...12).map { ("New \($0)", "Artist \($0)", 1 - Double($0) / 20) }
    lastFM.similarTracks("Seeder", "Seed", rows)
    let library = (1...12).map { track("Old \($0)", "Artist \($0)") }
    let catalog = MusicHub(backend: FakeCatalog([seed] + rows.map { track($0.0, $0.1) } + library))
    let echo = makeBackend(lastFM)
    let mix = try await echo.buildMix(
        EchoRequest(title: "t", purpose: .seeds, seeds: [seed], library: library, settings: settings(size: 10, library: 60, perArtist: 2)),
        catalog: catalog) { _ in }
    #expect(mix.tracks.filter { $0.source == .library }.count == 6)
    #expect(mix.tracks.filter { $0.source == .discovery }.count == 4)
    #expect(mix.tracks.filter { $0.source == .library }.allSatisfy { $0.item.name.hasPrefix("Old") })
    #expect(echo.lastReport?.requestedLibrary == 6)

    // An empty library means all discovery, whatever the dial says.
    let all = try await echo.buildMix(
        EchoRequest(title: "t", purpose: .seeds, seeds: [seed], settings: settings(size: 10, library: 60, perArtist: 2)),
        catalog: catalog) { _ in }
    #expect(all.tracks.count == 10)
    #expect(all.tracks.allSatisfy { $0.source == .discovery })
}

@MainActor @Test func friendPicksAreBoostedAndNotForMeIsSkipped() async throws {
    let seed = track("Seed", "Seeder")
    let lastFM = CannedLastFM()
    lastFM.similarTracks("Seeder", "Seed", (1...10).map { ("New \($0)", "Artist \($0)", 0.5) })
    let maya = UUID(), sam = UUID()
    let mayaHit = Pick(item: track("Maya Song", "Artist 3"), friendIDs: [maya], reaction: .loved)
    let mayaOld = Pick(item: track("Maya Old", "Someone"), friendIDs: [maya], reaction: .loved)
    let samMiss = Pick(item: track("Sam Song", "Artist 2"), friendIDs: [sam], reaction: .notForMe)
    let catalog = MusicHub(backend: FakeCatalog([seed] + (1...10).map { track("New \($0)", "Artist \($0)") }))
    let mix = try await makeBackend(lastFM).buildMix(
        EchoRequest(title: "t", purpose: .seeds, seeds: [seed], friendPicks: [mayaHit, mayaOld, samMiss],
                    settings: settings(size: 10, library: 30)),
        catalog: catalog) { _ in }
    let picks = mix.tracks.filter { $0.source == .friendPick }
    #expect(picks.contains { $0.item.name == "Maya Song" && $0.friendID == maya })
    #expect(!mix.tracks.contains { $0.item.name == "Sam Song" })
    // Signal from the seeds beats a pick with no signal.
    let names = mix.tracks.map(\.item.name)
    if let a = names.firstIndex(of: "Maya Song"), let b = names.firstIndex(of: "Maya Old") { #expect(a < b) }
}

@MainActor @Test func worksWithNoLastFMKeyAndAnEmptyLibrary() async throws {
    let seed = track("Seed", "Solo")
    var catalogTracks = [seed] + (1...4).map { track("Solo \($0)", "Solo") }
    catalogTracks += (1...3).map { track("Collab \($0)", "Solo & Pal \($0)") }
    for pal in 1...3 { catalogTracks += (1...4).map { track("Pal \(pal) Song \($0)", "Pal \(pal)") } }
    let catalog = MusicHub(backend: FakeCatalog(catalogTracks))
    let echo = LiveEchoBackend(lastFMKey: nil)
    var phases: [String] = []
    let mix = try await echo.buildMix(
        EchoRequest(title: "t", purpose: .seeds, seeds: [seed], settings: settings(size: 10, perArtist: 3)), catalog: catalog
    ) { phases.append($0.phase) }
    #expect(echo.lastReport?.usedLastFM == false)
    #expect(phases.contains(EchoCopy.listeningNoKey))
    #expect(mix.tracks.count == 10)
    #expect(mix.tracks.contains { $0.item.primaryArtist.hasPrefix("Pal") })
    #expect(!mix.tracks.contains { $0.item.name == "Seed" })
    #expect(LiveEchoBackend(lastFMKey: "$(SF_LASTFM_KEY)").lastFMKey == nil)
}

@MainActor @Test func replaceTrackSwapsInTheNextBestUnusedCandidate() async throws {
    let seed = track("Seed", "Seeder")
    let lastFM = CannedLastFM()
    let rows: [(String, String, Double)] = (1...12).map { ("New \($0)", "Artist \($0 % 4)", 1 - Double($0) / 20) }
    lastFM.similarTracks("Seeder", "Seed", rows)
    let catalog = MusicHub(backend: FakeCatalog([seed] + rows.map { track($0.0, $0.1) }))
    let echo = makeBackend(lastFM)
    let request = EchoRequest(title: "t", purpose: .seeds, seeds: [seed], settings: settings(size: 5, perArtist: 2))
    let mix = try await echo.buildMix(request, catalog: catalog) { _ in }
    #expect(mix.tracks.count == 5)

    let victim = mix.tracks[2]
    let swapped = try await echo.replaceTrack(victim.id, in: mix, request: request, catalog: catalog)
    #expect(swapped.tracks.count == 5)
    #expect(!swapped.tracks.contains { $0.id == victim.id })
    #expect(Set(swapped.tracks.map(\.id)).count == 5)
    let counts = Dictionary(grouping: swapped.tracks, by: \.item.primaryArtist).mapValues(\.count)
    #expect(counts.values.allSatisfy { $0 <= 2 })

    // Swapping again never brings the first victim back.
    let again = try await echo.replaceTrack(swapped.tracks[2].id, in: swapped, request: request, catalog: catalog)
    #expect(!again.tracks.contains { $0.id == victim.id })
}

@MainActor @Test func forFriendMixesAreNewToThem() async throws {
    let maya = UUID()
    let theirs = (1...4).map { track("Their \($0)", "Band \($0)") }
    let lastFM = CannedLastFM()
    for (i, t) in theirs.enumerated() {
        lastFM.similarTracks(t.primaryArtist, t.name, [("Their \((i + 1) % 4 + 1)", "Band \((i + 1) % 4 + 1)", 1)]
            + (1...4).map { ("Fresh \(i)-\($0)", "New Band \(i)", 0.8) })
    }
    let catalog = MusicHub(backend: FakeCatalog(theirs + (0..<4).flatMap { i in (1...4).map { track("Fresh \(i)-\($0)", "New Band \(i)") } }))
    let profile = TasteProfile(friendID: maya, items: theirs, weights: Dictionary(uniqueKeysWithValues: theirs.map { ($0.id, 1.0) }))
    let mix = try await makeBackend(lastFM).buildMix(
        EchoRequest(title: "For Maya", purpose: .forFriend(maya), seeds: [], tasteProfiles: [profile], settings: settings(size: 8)),
        catalog: catalog) { _ in }
    #expect(!mix.seeds.isEmpty)
    #expect(mix.tracks.count == 8)
    #expect(!mix.tracks.contains { $0.item.name.hasPrefix("Their") })
}

@MainActor @Test func fromFriendSeedsFromTheirPicks() async throws {
    let maya = UUID()
    let picks = [Pick(item: track("Loved One", "Band A"), friendIDs: [maya], reaction: .loved),
                 Pick(item: track("Meh", "Band B"), friendIDs: [maya], reaction: .notForMe),
                 Pick(item: track("Waiting", "Band C"), friendIDs: [maya])]
    let catalog = MusicHub(backend: FakeCatalog((1...6).map { track("A \($0)", "Band A") } + (1...6).map { track("C \($0)", "Band C") }))
    let mix = try await makeBackend(nil).buildMix(
        EchoRequest(title: "Maya radio", purpose: .fromFriend(maya), seeds: [], friendPicks: picks, settings: settings(size: 6, includeSeeds: true)),
        catalog: catalog) { _ in }
    #expect(mix.seeds.map(\.name) == ["Loved One", "Waiting"])
    #expect(mix.tracks.prefix(2).allSatisfy { $0.source == .seed && $0.friendID == maya })
    #expect(!mix.tracks.contains { $0.item.name == "Meh" })
}

// MARK: - Blends

@MainActor @Test func blendsAreFairAndOpenWithTheBridge() async throws {
    let maya = UUID(), sam = UUID()
    let bridge = track("Everybody's Song", "Common Band")
    func profile(_ id: UUID?, _ prefix: String) -> (TasteProfile, [MusicItem]) {
        let items = (1...4).map { track("\(prefix) Fav \($0)", "\(prefix) Artist \($0)") } + [bridge]
        return (TasteProfile(friendID: id, items: items, weights: Dictionary(uniqueKeysWithValues: items.map { ($0.id, 1.0) })), items)
    }
    let (me, mine) = profile(nil, "Me"), (mp, mayas) = profile(maya, "Maya"), (sp, sams) = profile(sam, "Sam")
    var catalogTracks = mine + mayas + sams
    for p in ["Me", "Maya", "Sam"] {
        for a in 1...4 { catalogTracks += (1...5).map { track("\(p) \(a) Deep \($0)", "\(p) Artist \(a)") } }
    }
    let catalog = MusicHub(backend: FakeCatalog(catalogTracks))
    let mix = try await makeBackend(nil).buildMix(
        EchoRequest(title: "Blend", purpose: .blend([maya, sam]), seeds: [], tasteProfiles: [me, mp, sp], settings: settings(size: 13, perArtist: 2)),
        catalog: catalog) { _ in }

    #expect(mix.tracks.count == 13)
    #expect(mix.tracks.first?.item.isSameItem(as: bridge) == true)
    #expect(mix.tracks.first?.matchedSeeds == 3)
    let rest = mix.tracks.dropFirst()
    let shares = [nil, maya, sam].map { id in rest.filter { $0.friendID == id }.count }
    #expect(shares.max()! - shares.min()! <= 1)
    #expect(rest.filter { $0.friendID == nil }.allSatisfy { $0.item.primaryArtist.hasPrefix("Me") })
    #expect(rest.filter { $0.friendID == maya }.allSatisfy { $0.item.primaryArtist.hasPrefix("Maya") })
    #expect(mix.tasteMatch != nil)
    #expect(Set(mix.tracks.map(\.id)).count == mix.tracks.count)
}

// MARK: - Taste match & summaries

@MainActor @Test func tasteMatchIsBoundedAndSymmetric() {
    let echo = makeBackend(nil)
    let a = (1...6).map { track("A\($0)", "Artist \($0)") }
    let b = (4...9).map { track("B\($0)", "Artist \($0)") } + [a[4]]
    let pa = TasteProfile(friendID: nil, items: a), pb = TasteProfile(friendID: UUID(), items: b)

    #expect(echo.tasteMatch(pa, pa).score == 100)
    #expect(echo.tasteMatch(pa, TasteProfile(friendID: nil, items: [track("Q", "Nobody")])).score == 0)
    #expect(echo.tasteMatch(pa, TasteProfile(friendID: nil, items: [])).score == 0)

    let m = echo.tasteMatch(pa, pb)
    #expect((1...99).contains(m.score))
    #expect(m.score == echo.tasteMatch(pb, pa).score)
    #expect(m.bridgeSong?.isSameItem(as: a[4]) == true)
    #expect(Set(m.sharedArtists) == ["Artist 4", "Artist 5", "Artist 6"])
    #expect(m.summary.hasSuffix("."))

    // No shared song: the bridge is A's song by the artist B rates most.
    let c = TasteProfile(friendID: nil, items: [track("Other", "Artist 5"), track("Other 2", "Artist 5")])
    #expect(echo.tasteMatch(pa, c).bridgeSong?.name == "A5")
}

@MainActor @Test func tagsAreCleanedCachedAndShared() async {
    let lastFM = CannedLastFM()
    lastFM.tags("Slowdive", [("shoegaze", 100), ("seen live", 90), ("dream pop", 80), ("Slowdive", 50), ("british", 40), ("90s", 30)])
    lastFM.tags("Ride", [("shoegaze", 100), ("britpop", 60)])
    let echo = makeBackend(lastFM)
    let tags = await echo.tags(forArtists: ["Slowdive", "Ride"])
    #expect(tags["Slowdive"] == ["shoegaze", "dream pop", "90s"])
    let calls = lastFM.calls
    _ = await echo.tags(forArtists: ["slowdive"])
    #expect(lastFM.calls == calls)

    let a = TasteProfile(friendID: nil, items: [track("Alison", "Slowdive", year: "1993"), track("When the Sun Hits", "Slowdive", year: "1993"),
                                                 track("Vapour Trail", "Ride", year: "1990")])
    let b = TasteProfile(friendID: UUID(), items: [track("Leave Them All Behind", "Ride", year: "1992")])
    #expect(echo.tasteMatch(a, b).summary.contains("shoegaze"))

    let pick = Pick(item: a.items[0], friendIDs: [UUID()], reaction: .loved)
    let miss = Pick(item: a.items[1], friendIDs: [UUID()], reaction: .notForMe)
    let summary = echo.summarize(a, picks: [pick, miss, Pick(item: a.items[2], friendIDs: [])])
    #expect(summary.topArtists.first?.name == "Slowdive")
    #expect(summary.topArtists.first?.count == 2)
    #expect(summary.eras.first?.decade == "1990s")
    #expect(summary.tags.first == "shoegaze")
    #expect(summary.hitRate == 0.5)
    #expect(!summary.headline.isEmpty)
    #expect(summary.headline == echo.summarize(a, picks: []).headline)
}

@Test func headlinesAreDeterministic() {
    let h = TasteMath.headline(tags: ["shoegaze", "dream pop"], era: "’90s", topArtist: "Slowdive")
    #expect(h == TasteMath.headline(tags: ["shoegaze", "dream pop"], era: "’90s", topArtist: "Slowdive"))
    #expect(TasteMath.headline(tags: [], era: "’80s", topArtist: nil).contains("’80s"))
    #expect(TasteMath.headline(tags: [], era: nil, topArtist: "Mitski") == "Always circling back to Mitski")
    #expect(TasteMath.shortDecade(1990) == "’90s" && TasteMath.shortDecade(2010) == "2010s")
}

// MARK: - Last.fm client

@Test func lastFMParsingToleratesItsQuirks() throws {
    let single = try JSONSerialization.jsonObject(with: Data(#"{"similartracks":{"track":{"name":"Only","match":"0.5","artist":{"name":"One"}}}}"#.utf8)) as! [String: Any]
    let parsed = LastFMClient.parseSimilarTracks(single)
    #expect(parsed.tracks == [LastFMTrack(name: "Only", artist: "One", match: 0.5)])
    #expect(parsed.total == 1)
    #expect(EchoEngine.normalizeMatch(85) == 0.85)
    #expect(EchoEngine.normalizeMatch(nil) == 0)
    #expect(EchoEngine.normalizeMatch(.nan) == 0)
}

final class FlakyHTTP: EchoHTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var attempts = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return attempts }
    func get(_ url: URL, timeout: TimeInterval) async throws -> (Data, Int) {
        lock.lock(); attempts += 1; let n = attempts; lock.unlock()
        if n == 1 { throw URLError(.timedOut) }
        if n == 2 { return (Data(#"{"error":29,"message":"Rate limit"}"#.utf8), 429) }
        return (Data(#"{"similarartists":{"artist":[{"name":"B","match":"1"}]}}"#.utf8), 200)
    }
}

@Test func lastFMRetriesAndCachesOnDisk() async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sfecho-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let http = FlakyHTTP()
    let client = LastFMClient(apiKey: "k", http: http, cache: DiskCache(directory: dir), backoff: [.zero])
    #expect(await client.similarArtists(artist: "A").artists.map(\.name) == ["B"])
    #expect(http.count == 3)
    #expect(await client.similarArtists(artist: "a").artists.map(\.name) == ["B"])
    #expect(http.count == 3)
}

@Test func limiterCapsConcurrency() async {
    let limiter = AsyncLimiter(limit: 2)
    actor Peak { var now = 0, max = 0; func enter() { now += 1; max = Swift.max(max, now) }; func leave() { now -= 1 } }
    let peak = Peak()
    await withTaskGroup(of: Void.self) { group in
        for _ in 0..<8 {
            group.addTask {
                await limiter.acquire()
                await peak.enter()
                try? await Task.sleep(for: .milliseconds(5))
                await peak.leave()
                await limiter.release()
            }
        }
    }
    #expect(await peak.max <= 2)
}
