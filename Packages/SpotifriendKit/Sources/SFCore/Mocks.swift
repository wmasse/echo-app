import Foundation

// Mock backends: let every screen run in previews, tests and the simulator before (or without)
// real accounts. The live implementations live in SFProviders / SFEcho / SFSocial.

@MainActor
public final class MockMusicBackend: MusicBackend {
    public var connected: Set<MusicService> = []
    public var catalog: [MusicItem] = SampleData.catalog
    public init(connected: Set<MusicService> = []) { self.connected = connected }

    public func accounts() -> [MusicAccount] {
        MusicService.allCases.map {
            MusicAccount(service: $0, state: connected.contains($0) ? .connected(displayName: "You", imageURL: nil) : .notConnected)
        }
    }
    public func connect(_ service: MusicService) async throws { connected.insert(service) }
    public func disconnect(_ service: MusicService) { connected.remove(service) }
    public func search(_ query: String, preferring: MusicService?) async throws -> SearchResults {
        let q = query.lowercased()
        let hits = catalog.filter { $0.name.lowercased().contains(q) || $0.artistLine.lowercased().contains(q) }
        return SearchResults(tracks: hits.filter { $0.kind == .track }, albums: hits.filter { $0.kind == .album })
    }
    public func items(fromLinksIn text: String) async throws -> [MusicItem] { Array(catalog.prefix(2)) }
    public func enrich(_ item: MusicItem) async -> MusicItem { item }
    public func match(_ item: MusicItem, on service: MusicService) async -> MusicItem? { item }
    public func nowPlaying() async -> NowPlaying? {
        connected.isEmpty ? nil : NowPlaying(item: catalog[0], isPlaying: true, progressMs: 42_000, service: connected.first!)
    }
    public func recentlyPlayed() async throws -> [RecentPlay] {
        catalog.enumerated().map { RecentPlay(item: $1, playedAt: Date().addingTimeInterval(Double(-$0) * 900)) }
    }
    public func librarySongs(limit: Int) async throws -> [MusicItem] { Array(catalog.prefix(limit)) }
    public func play(_ items: [MusicItem], on service: MusicService?) async throws -> PlayResult {
        service == nil ? .playingPreview : .playing(device: "This device")
    }
    public func enqueue(_ item: MusicItem) async throws {}
    public func pause() async {}
    public func isSaved(_ items: [MusicItem]) async -> [String: Bool] { Dictionary(items.map { ($0.id, false) }, uniquingKeysWith: { a, _ in a }) }
    public func setSaved(_ saved: Bool, item: MusicItem) async throws {}
    public func savePlaylist(existingID: String?, name: String, description: String, items: [MusicItem], on service: MusicService) async throws -> PlaylistRef {
        PlaylistRef(service: service, id: existingID ?? UUID().uuidString, url: nil)
    }
    public func open(_ item: MusicItem, in service: MusicService?) {}
    public func shareURL(for item: MusicItem) -> URL? { item.spotifyWebURL }
}

@MainActor
public final class MockEchoBackend: EchoBackend {
    public init() {}
    public func buildMix(_ request: EchoRequest, catalog: MusicHub, progress: @escaping @MainActor (EchoProgress) -> Void) async throws -> Mix {
        progress(EchoProgress(phase: "Finding neighbors", fraction: 0.4))
        try? await Task.sleep(for: .milliseconds(400))
        progress(EchoProgress(phase: "Picking the best", fraction: 0.9))
        let tracks = SampleData.catalog.filter { $0.kind == .track }.prefix(request.settings.size).enumerated().map {
            MixTrack(item: $1, source: $0 % 3 == 0 ? .library : .discovery, echoScore: max(100 - $0 * 4, 10))
        }
        return Mix(title: request.title, purpose: request.purpose, seeds: request.seeds, tracks: Array(tracks), settings: request.settings)
    }
    public func replaceTrack(_ trackID: String, in mix: Mix, request: EchoRequest, catalog: MusicHub) async throws -> Mix {
        var m = mix
        m.tracks.removeAll { $0.id == trackID }
        return m
    }
    public func tasteMatch(_ a: TasteProfile, _ b: TasteProfile) -> TasteMatch {
        let shared = a.items.filter { x in b.items.contains { $0.isSameItem(as: x) } }
        return TasteMatch(score: 72, sharedArtists: Array(Set(shared.map(\.primaryArtist))).sorted(), sharedItems: shared, bridgeSong: shared.first ?? a.items.first, summary: "You overlap on dreamy guitar music.")
    }
    public func summarize(_ profile: TasteProfile, picks: [Pick]) -> TasteSummary {
        var counts: [String: Int] = [:]
        for i in profile.items { counts[i.primaryArtist, default: 0] += 1 }
        let top = counts.sorted { $0.value > $1.value }.prefix(5).map { (name: $0.key, count: $0.value) }
        return TasteSummary(topArtists: top, tags: ["indie", "shoegaze", "dream pop"], eras: [("2010s", 4), ("1990s", 2)], hitRate: 0.6, headline: "Lives somewhere between reverb and heartbreak")
    }
    public func tags(forArtists artists: [String]) async -> [String: [String]] { [:] }
}

@MainActor
public final class MockSocialBackend: SocialBackend {
    public init() {}
    public var isOnlineAvailable: Bool { false }
    public func link(for pick: SharedPick) -> URL { URL(string: "spotifriend://p/mock")! }
    public func link(for invite: FriendInvite) -> URL { URL(string: "spotifriend://i/mock")! }
    public func link(for mix: SharedMix) -> URL { URL(string: "spotifriend://m/mock")! }
    public func parse(_ url: URL) -> IncomingShare? { nil }
    public func claimHandle(_ handle: String, profile: UserProfile) async throws { throw MusicError.message("Sharing accounts aren't set up in this build.") }
    public func send(_ pick: SharedPick, toHandles handles: [String]) async throws { throw MusicError.message("Sharing accounts aren't set up in this build.") }
    public func fetchInbox() async throws -> [SharedPick] { [] }
    public func publishActivity(_ items: [FriendActivity]) async throws {}
    public func fetchActivity(forHandle handle: String) async throws -> [FriendActivity] { [] }
    public func react(_ reaction: Reaction, to pick: SharedPick, fromHandle: String) async throws {}
}

// MARK: - Sample data (previews, screenshots, first-run demo)

public enum SampleData {
    /// Real album covers (Apple's public catalog artwork), so previews and the demo look like the app.
    static let covers = [
        "Music125/v4/00/06/f3/0006f34f-a5cf-a6bf-edbe-62b826faf64c/dj.srbbhdke.jpg",
        "Music221/v4/20/4c/6e/204c6ef3-8e95-4cee-2256-202ca62aebed/60220.jpg",
        "Music115/v4/39/91/4f/39914f60-e9aa-4ae9-3962-44b0a5e5d570/656605150062.jpg",
        "Music125/v4/09/e0/d5/09e0d559-0682-f0f0-5e0c-3cd11e3114fd/beachhouse_depressioncherry_2400_300.jpg",
        "Music115/v4/bb/45/68/bb4568f3-68cd-619d-fbcb-4e179916545d/BlondCover-Final.jpg",
        "Music115/v4/bb/45/68/bb4568f3-68cd-619d-fbcb-4e179916545d/BlondCover-Final.jpg",
        "Music124/v4/1b/50/ad/1b50adc8-139b-1ad9-8500-cc2eb93faf17/888880730831.jpg",
        "Music115/v4/bb/45/68/bb4568f3-68cd-619d-fbcb-4e179916545d/BlondCover-Final.jpg",
        "Music221/v4/f2/47/06/f24706bc-a90c-f730-bd8a-586ddde8af3e/829299184631.jpg",
        "Music112/v4/b5/a6/91/b5a69171-5232-3d5b-9c15-8963802f83dd/15UMGIM15814.rgb.jpg",
        "Music221/v4/4c/e1/51/4ce15131-7ac5-daf5-bf62-0202f27d691d/887830015998.png",
        "Music122/v4/62/93/13/6293132e-20ff-67ab-3d1f-96bb6797a6ba/196589564955.jpg",
    ]
    static func art(_ n: Int) -> URL? { URL(string: "https://is1-ssl.mzstatic.com/image/thumb/\(covers[n - 1])/600x600bb.jpg") }

    public static let catalog: [MusicItem] = [
        MusicItem(kind: .track, name: "Seventeen", artistNames: ["Sharon Van Etten"], albumName: "Remind Me Tomorrow", artworkURL: art(1), durationMs: 270_000, releaseYear: "2019", artworkColorHex: "#B5523B"),
        MusicItem(kind: .track, name: "Motion Sickness", artistNames: ["Phoebe Bridgers"], albumName: "Stranger in the Alps", artworkURL: art(2), durationMs: 229_000, releaseYear: "2017", artworkColorHex: "#3D5A80"),
        MusicItem(kind: .track, name: "Kyoto", artistNames: ["Phoebe Bridgers"], albumName: "Punisher", artworkURL: art(3), durationMs: 184_000, releaseYear: "2020", artworkColorHex: "#6B4E71"),
        MusicItem(kind: .track, name: "Space Song", artistNames: ["Beach House"], albumName: "Depression Cherry", artworkURL: art(4), durationMs: 320_000, releaseYear: "2015", artworkColorHex: "#8E3B46"),
        MusicItem(kind: .track, name: "Nights", artistNames: ["Frank Ocean"], albumName: "Blonde", artworkURL: art(5), durationMs: 307_000, releaseYear: "2016", artworkColorHex: "#9C9A8E"),
        MusicItem(kind: .track, name: "Ivy", artistNames: ["Frank Ocean"], albumName: "Blonde", artworkURL: art(6), durationMs: 249_000, releaseYear: "2016", artworkColorHex: "#A39E93"),
        MusicItem(kind: .track, name: "When the Sun Hits", artistNames: ["Slowdive"], albumName: "Souvlaki", artworkURL: art(7), durationMs: 287_000, releaseYear: "1993", artworkColorHex: "#4A6670"),
        MusicItem(kind: .track, name: "Pink + White", artistNames: ["Frank Ocean"], albumName: "Blonde", artworkURL: art(8), durationMs: 184_000, releaseYear: "2016", artworkColorHex: "#C9B8A8"),
        MusicItem(kind: .track, name: "Bags", artistNames: ["Clairo"], albumName: "Immunity", artworkURL: art(9), durationMs: 260_000, releaseYear: "2019", artworkColorHex: "#7A8B6F"),
        MusicItem(kind: .track, name: "Alright", artistNames: ["Kendrick Lamar"], albumName: "To Pimp a Butterfly", artworkURL: art(10), durationMs: 219_000, releaseYear: "2015", artworkColorHex: "#2E2B28"),
        MusicItem(kind: .album, name: "Loveless", artistNames: ["My Bloody Valentine"], artworkURL: art(11), releaseYear: "1991", artworkColorHex: "#C2185B"),
        MusicItem(kind: .album, name: "SOS", artistNames: ["SZA"], artworkURL: art(12), releaseYear: "2022", artworkColorHex: "#5B7DB1"),
    ]

    public static func library() -> LibraryFile {
        let maya = Friend(name: "Maya Chen", emoji: "🌙", colorIndex: 9, notes: "Roommate. All shoegaze, all the time.", isPinned: true, preferredService: .spotify, tasteTags: ["shoegaze", "dream pop"])
        let jordan = Friend(name: "Jordan Lee", emoji: "", colorIndex: 1, notes: "Sends R&B at 2am.", preferredService: .appleMusic, tasteTags: ["r&b", "alt"])
        let sam = Friend(name: "Sam Okafor", emoji: "🎧", colorIndex: 4, notes: "Hip-hop head from work.")
        var file = LibraryFile()
        file.profile.displayName = "You"
        file.profile.onboardingCompleted = true
        file.friends = [maya, jordan, sam]
        let c = catalog
        file.picks = [
            Pick(item: c[6], friendIDs: [maya.id], addedAt: .now.addingTimeInterval(-3600), source: .sharedToYou, theirNote: "the guitars at 1:40 🫠"),
            Pick(item: c[3], friendIDs: [maya.id], addedAt: .now.addingTimeInterval(-86_400 * 3), reaction: .loved, reactedAt: .now, rating: 5),
            Pick(item: c[10], friendIDs: [maya.id, jordan.id], addedAt: .now.addingTimeInterval(-86_400 * 9), reaction: .heard),
            Pick(item: c[4], friendIDs: [jordan.id], addedAt: .now.addingTimeInterval(-7200)),
            Pick(item: c[5], friendIDs: [jordan.id], addedAt: .now.addingTimeInterval(-86_400 * 12), reaction: .loved, rating: 4.5),
            Pick(item: c[11], friendIDs: [jordan.id], addedAt: .now.addingTimeInterval(-86_400 * 20), reaction: .notForMe),
            Pick(item: c[9], friendIDs: [sam.id], addedAt: .now.addingTimeInterval(-86_400 * 2)),
            Pick(item: c[8], friendIDs: [sam.id, maya.id], addedAt: .now.addingTimeInterval(-86_400 * 30), reaction: .loved),
        ]
        file.sent = [SentPick(item: c[1], friendIDs: [maya.id], note: "this one's for you", theirReaction: .loved)]
        file.activity = [
            FriendActivity(friendID: maya.id, kind: .listening, item: c[0], date: .now.addingTimeInterval(-600)),
            FriendActivity(friendID: maya.id, kind: .loved, item: c[2], date: .now.addingTimeInterval(-86_400)),
        ]
        file.mixes = [Mix(title: "Maya radio", purpose: .fromFriend(maya.id), seeds: [c[6], c[3]],
                          tracks: c.prefix(8).enumerated().map { MixTrack(item: $1, source: .discovery, echoScore: 100 - $0 * 7) })]
        return file
    }
}
