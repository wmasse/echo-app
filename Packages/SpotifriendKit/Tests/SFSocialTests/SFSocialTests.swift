import Testing
import Foundation
import SFCore
@testable import SFSocial

// MARK: - Fixtures

let appleArt = URL(string: "https://is1-ssl.mzstatic.com/image/thumb/Music124/v4/aa/bb/cc/aabbcc-1111-2222-3333-444455556666/19UMGIM12345.rgb.jpg/600x600bb.jpg")!

func fullTrack(_ n: Int = 0) -> MusicItem {
    MusicItem(kind: .track, name: "Seventeen \(n)", artistNames: ["Sharon Van Etten"], albumName: "Remind Me Tomorrow",
              artworkURL: appleArt, durationMs: 270_000, releaseYear: "2019", isrc: "USJ5G1800\(String(format: "%03d", n))",
              spotifyID: "5c9tBmJKbTdn1vhzXHeAwW", appleMusicID: "\(1_440_000_000 + n)",
              previewURL: URL(string: "https://audio-ssl.itunes.apple.com/itunes-assets/AudioPreview/x/y/z.m4a"),
              artworkColorHex: "#B5523B")
}

let bareTrack = MusicItem(kind: .track, name: "Song With No IDs", artistNames: ["Someone"],
                          artworkURL: URL(string: "https://example.com/a.jpg"),
                          previewURL: URL(string: "https://example.com/p.m4a"))

func pick(_ item: MusicItem = fullTrack(), note: String? = "you NEED the bridge at 2:10") -> SharedPick {
    SharedPick(item: item, fromName: "Maya Chen", fromHandle: "maya", fromEmoji: "🌻", note: note,
               sentAt: Date(timeIntervalSince1970: 1_765_000_000))
}

// MARK: - Codec round trips

@Test func pickRoundTripKeepsEverythingButRederivableURLs() throws {
    let original = pick()
    let decoded = try LinkCodec.decodePick(LinkCodec.encode(original))
    #expect(decoded.fromName == original.fromName)
    #expect(decoded.fromHandle == "maya")
    #expect(decoded.fromEmoji == "🌻")
    #expect(decoded.note == original.note)
    #expect(decoded.sentAt == original.sentAt)
    let i = decoded.item
    #expect(i.isSameItem(as: original.item))
    #expect(i.name == original.item.name && i.artistNames == original.item.artistNames)
    #expect(i.albumName == "Remind Me Tomorrow" && i.durationMs == 270_000 && i.releaseYear == "2019")
    #expect(i.isrc == original.item.isrc && i.spotifyID == original.item.spotifyID && i.appleMusicID == original.item.appleMusicID)
    #expect(i.artworkColorHex == "#B5523B")
    // Re-derivable from the Apple ID → dropped to keep links short.
    #expect(i.artworkURL == nil && i.previewURL == nil)
}

@Test func pickWithoutServiceIDsKeepsArtworkAndPreview() throws {
    let decoded = try LinkCodec.decodePick(LinkCodec.encode(pick(bareTrack, note: nil)))
    #expect(decoded.item.artworkURL == bareTrack.artworkURL)
    #expect(decoded.item.previewURL == bareTrack.previewURL)
    #expect(decoded.note == nil)
    #expect(decoded.item.kind == .track)
}

@Test(arguments: ItemKind.allCases)
func everyKindRoundTrips(kind: ItemKind) throws {
    var item = fullTrack()
    item.kind = kind
    let decoded = try LinkCodec.decodePick(LinkCodec.encode(pick(item)))
    #expect(decoded.item.kind == kind)
}

@Test func inviteRoundTripCapsFavorites() throws {
    let invite = FriendInvite(name: "Winston", handle: "winston", emoji: "🎧", colorIndex: 7,
                              preferredService: .appleMusic, favorites: (0..<9).map(fullTrack))
    let decoded = try LinkCodec.decodeInvite(LinkCodec.encode(invite))
    #expect(decoded.name == "Winston" && decoded.handle == "winston" && decoded.emoji == "🎧")
    #expect(decoded.colorIndex == 7 && decoded.preferredService == .appleMusic)
    #expect(decoded.favorites.count == LinkCodec.maxInviteFavorites)
    #expect(decoded.favorites[0].isSameItem(as: fullTrack(0)))

    let spotify = FriendInvite(name: "Jo", handle: nil, emoji: nil, colorIndex: nil, preferredService: .spotify)
    let d2 = try LinkCodec.decodeInvite(LinkCodec.encode(spotify))
    #expect(d2.preferredService == .spotify && d2.handle == nil && d2.favorites.isEmpty)
}

@Test func mixRoundTripCapsAtFiftyAndStaysShort() throws {
    let mix = SharedMix(title: "Sunday Slowdive", fromName: "Maya", fromHandle: "maya",
                        items: (0..<80).map(fullTrack), note: "for the drive")
    let payload = LinkCodec.encode(mix)
    let decoded = try LinkCodec.decodeMix(payload)
    #expect(decoded.items.count == LinkCodec.maxMixItems)
    #expect(decoded.title == "Sunday Slowdive" && decoded.note == "for the drive" && decoded.fromHandle == "maya")
    #expect(zip(decoded.items, mix.items).allSatisfy { $0.isSameItem(as: $1) })
    // 50 fully-identified songs still fit comfortably in a message / QR-free link.
    #expect(payload.count < 6_000, "mix payload was \(payload.count) chars")
}

@Test func pickLinksAreShort() {
    let url = SocialLinks.link(for: pick())
    #expect(url.absoluteString.count < 400, "pick link was \(url.absoluteString.count) chars")
    let invite = SocialLinks.link(for: FriendInvite(name: "Winston", handle: "winston", emoji: "🎧", colorIndex: 3,
                                                    preferredService: .spotify, favorites: (0..<5).map(fullTrack)))
    #expect(invite.absoluteString.count < 900, "invite link was \(invite.absoluteString.count) chars")
}

@Test func longTextIsClipped() throws {
    let long = String(repeating: "a", count: 5_000)
    let decoded = try LinkCodec.decodePick(LinkCodec.encode(pick(note: long)))
    #expect(decoded.note!.count == LinkCodec.maxNoteLength)
    #expect(decoded.note!.hasSuffix("…"))
}

@Test func encoderPicksTheShorterFormat() {
    let small = LinkCodec.encode(SharedPick(item: MusicItem(kind: .track, name: "A", artistNames: []), fromName: "B", sentAt: Date(timeIntervalSince1970: 0)))
    #expect(small.hasPrefix("A"))
    let big = LinkCodec.encode(SharedMix(title: "x", fromName: "y", fromHandle: nil, items: (0..<40).map(fullTrack), note: nil))
    #expect(big.hasPrefix("B"))
}

@Test func unicodeSurvives() throws {
    let item = MusicItem(kind: .track, name: "Ça plane pour moi — 東京 🎶", artistNames: ["Plastic Bertrand", "Björk"])
    let decoded = try LinkCodec.decodePick(LinkCodec.encode(SharedPick(item: item, fromName: "Zoë", note: "😭😭")))
    #expect(decoded.item.name == item.name && decoded.item.artistNames == item.artistNames)
    #expect(decoded.fromName == "Zoë" && decoded.note == "😭😭")
}

// MARK: - Decoding failures

@Test func rejectsGarbage() {
    #expect(throws: LinkCodec.DecodeError.empty) { try LinkCodec.decodePick("") }
    #expect(throws: LinkCodec.DecodeError.unknownFormat) { try LinkCodec.decodePick("Zabc") }
    #expect(throws: LinkCodec.DecodeError.badEncoding) { try LinkCodec.decodePick("B!!!!") }
    #expect(throws: LinkCodec.DecodeError.badEncoding) { try LinkCodec.decodePick("B" + Base64URL.encode(Data("not deflate".utf8))) }
    #expect(throws: LinkCodec.DecodeError.badPayload) { try LinkCodec.decodePick("A" + Base64URL.encode(Data("{\"x\":1}".utf8))) }
    #expect(throws: LinkCodec.DecodeError.tooLarge) { try LinkCodec.decodePick("A" + String(repeating: "a", count: LinkCodec.maxPayloadLength + 1)) }
}

@Test func rejectsZipBombs() {
    // 1 MB of spaces deflates to ~1 KB but must not be inflated past the limit.
    let json = Data(("{\"f\":\"" + String(repeating: " ", count: 1_000_000) + "\"}").utf8)
    let bomb = "B" + Base64URL.encode(Deflate.compress(json)!)
    #expect(bomb.count < LinkCodec.maxPayloadLength)
    #expect(throws: LinkCodec.DecodeError.badEncoding) { try LinkCodec.decodePick(bomb) }
}

@Test func base64URLRoundTripsEveryLength() {
    for n in 0..<40 {
        let data = Data((0..<n).map { UInt8(($0 * 37 + 11) & 0xFF) })
        let s = Base64URL.encode(data)
        #expect(!s.contains("+") && !s.contains("/") && !s.contains("="))
        #expect(Base64URL.decode(s) == data)
    }
}

@Test func deflateIsRawAndRoundTrips() {
    let data = Data(String(repeating: "spotifriend ", count: 200).utf8)
    let packed = Deflate.compress(data)!
    #expect(packed.count < data.count / 5)
    // Raw DEFLATE has no zlib header (0x78 …), so the browser's "deflate-raw" can read it.
    #expect(packed.first != 0x78)
    #expect(Deflate.decompress(packed, limit: 1 << 20) == data)
}

// MARK: - URL forms

@Test func universalAndAppLinksHaveTheDocumentedShape() {
    let p = pick()
    let web = SocialLinks.link(for: p)
    #expect(web.scheme == "https" && web.host == "myechosounds.com" && web.path == "/s/p")
    #expect(web.fragment?.isEmpty == false && web.query == nil)
    let app = SocialLinks.link(for: p, style: .app)
    #expect(app.absoluteString.hasPrefix("spotifriend://p#"))
    #expect(SocialLinks.link(for: FriendInvite(name: "a", handle: nil, emoji: nil, colorIndex: nil, preferredService: nil)).path == "/s/i")
    #expect(SocialLinks.link(for: SharedMix(title: "t", fromName: "f", fromHandle: nil, items: [], note: nil), style: .app).host == "m")
}

@Test @MainActor func parsesEveryFormOfEveryKind() throws {
    let backend = LiveSocialBackend()
    let p = pick()
    let invite = FriendInvite(name: "Winston", handle: "winston", emoji: "🎧", colorIndex: 2, preferredService: .spotify)
    let mix = SharedMix(title: "Mix", fromName: "Maya", fromHandle: nil, items: [fullTrack(1), fullTrack(2)], note: nil)

    for style in [SocialLinks.Style.universal, .app] {
        guard case .pick(let dp)? = backend.parse(SocialLinks.link(for: p, style: style)) else { Issue.record("pick \(style)"); continue }
        #expect(dp.fromName == "Maya Chen" && dp.item.isSameItem(as: p.item))
        guard case .invite(let di)? = backend.parse(SocialLinks.link(for: invite, style: style)) else { Issue.record("invite \(style)"); continue }
        #expect(di.handle == "winston")
        guard case .mix(let dm)? = backend.parse(SocialLinks.link(for: mix, style: style)) else { Issue.record("mix \(style)"); continue }
        #expect(dm.items.count == 2)
    }

    let payload = LinkCodec.encode(p)
    let variants = [
        "https://www.myechosounds.com/s/p#\(payload)",
        "http://myechosounds.com/s/p#\(payload)",
        "https://myechosounds.com/s/p?d=\(payload)",           // fragment stripped by some app
        "spotifriend://s/p#\(payload)",
        "spotifriend:///p#\(payload)",
        "https://myechosounds.com/s/P#\(payload)",
    ]
    for v in variants {
        guard case .pick? = backend.parse(URL(string: v)!) else { Issue.record("didn't parse \(v)"); continue }
    }
}

@Test func ignoresForeignAndBrokenLinks() {
    let nope = [
        "https://myechosounds.com/s/p",                 // no payload
        "https://myechosounds.com/s/x#Aabc",            // unknown kind
        "https://myechosounds.com/echo#Aabc",           // other page
        "https://evil.example/s/p#\(LinkCodec.encode(pick()))",
        "spotifriend://friend/123",                     // app deep link, not a share
        "https://example.com/track/123",
        "https://open.spotify.com/user/someone",
        "https://music.apple.com/us/browse",
    ]
    for s in nope { #expect(SocialLinks.parse(URL(string: s)!) == nil, "\(s)") }
}

@Test func rawMusicLinksBecomeMusicLinks() {
    let yes = [
        "https://open.spotify.com/track/5c9tBmJKbTdn1vhzXHeAwW?si=abc",
        "https://open.spotify.com/intl-de/track/5c9tBmJKbTdn1vhzXHeAwW",
        "https://open.spotify.com/album/1A2GTWGtFfWp7KSQTwWOyo",
        "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M",
        "https://spotify.link/AbCdEf123",
        "spotify:track:5c9tBmJKbTdn1vhzXHeAwW",
        "https://music.apple.com/us/album/seventeen/1440000000?i=1440000001",
        "https://music.apple.com/gb/song/seventeen/1440000001",
        "https://music.apple.com/us/artist/sharon-van-etten/12345",
        "https://music.apple.com/us/playlist/chill/pl.u-abc123",
        "https://geo.music.apple.com/us/album/x/123",
        "https://song.link/s/5c9tBmJKbTdn1vhzXHeAwW",
    ]
    for s in yes {
        let url = URL(string: s)!
        #expect(SocialLinks.parse(url) == .musicLinks(url.absoluteString), "\(s)")
    }
}

@Test func extractsServiceReferences() {
    let s = MusicLinks.spotifyReference(URL(string: "https://open.spotify.com/intl-fr/album/1A2GTWGtFfWp7KSQTwWOyo?si=x")!)
    #expect(s?.kind == .album && s?.id == "1A2GTWGtFfWp7KSQTwWOyo")
    let u = MusicLinks.spotifyReference(URL(string: "spotify:track:5c9tBmJKbTdn1vhzXHeAwW")!)
    #expect(u?.kind == .track && u?.id == "5c9tBmJKbTdn1vhzXHeAwW")
    let a = MusicLinks.appleReference(URL(string: "https://music.apple.com/us/album/1989/1440935467?i=1440935808")!)
    #expect(a?.kind == .track && a?.id == "1440935808" && a?.storefront == "us")
    let b = MusicLinks.appleReference(URL(string: "https://music.apple.com/us/album/1989/1440935467")!)
    #expect(b?.kind == .album && b?.id == "1440935467")
    let c = MusicLinks.appleReference(URL(string: "https://itunes.apple.com/us/album/name/id123456")!)
    #expect(c?.kind == .album && c?.id == "123456")
}

@Test func findsSharesInFreeText() {
    let link = SocialLinks.link(for: pick()).absoluteString
    let text = """
    maya: ok this one \(link)
    jo: also https://open.spotify.com/track/5c9tBmJKbTdn1vhzXHeAwW?si=1 and spotify:track:4uLU6hMCjMI75M1A2tKUQC
    sam: https://music.apple.com/us/album/x/1?i=2 lol
    """
    let shares = SocialLinks.shares(in: text)
    #expect(shares.count == 2)
    guard case .pick = shares.first, case .musicLinks(let raw)? = shares.last else { Issue.record("wrong shapes"); return }
    #expect(raw.split(separator: "\n").count == 3)
}

// MARK: - Online layer is off without CloudKit

@Test @MainActor func onlineIsUnavailableWithoutEntitlement() async {
    let backend = LiveSocialBackend()
    #expect(CloudGate.isConfigured == false)
    #expect(backend.isOnlineAvailable == false)
    #expect(backend.onlineIssue == .notConfigured)
    await #expect(throws: SocialError.notConfigured) { try await backend.claimHandle("winston", profile: UserProfile()) }
    await #expect(throws: SocialError.notConfigured) { try await backend.fetchInbox() }
    #expect(LibraryCloudSync(store: LibraryStore(fileURL: nil)) == nil)
}

@Test func handleRules() {
    #expect(Handle.normalize("  @Winston ") == "winston")
    #expect(Handle.isValid("winston"))
    #expect(Handle.isValid("maya.chen_2"))
    #expect(!Handle.isValid("ab"))
    #expect(!Handle.isValid("_lead"))
    #expect(!Handle.isValid("has space"))
    #expect(!Handle.isValid("émile"))
    #expect(!Handle.isValid(String(repeating: "a", count: 25)))
}

@Test func stableUUIDsAreStable() {
    #expect(SocialCloud.stableUUID("a") == SocialCloud.stableUUID("a"))
    #expect(SocialCloud.stableUUID("a") != SocialCloud.stableUUID("b"))
}

@Test func libraryEntitiesAreKeyedByTypeAndID() {
    let file = SampleData.library()
    let entities = LibraryCloudSync.entities(of: file)
    #expect(entities.count == file.friends.count + file.picks.count + file.sent.count + file.mixes.count + 1)
    #expect(entities["Profile.me"] != nil)
    // Same content → same digest (so unchanged entities never re-upload).
    #expect(LibraryCloudSync.entities(of: file).mapValues(\.digest) == entities.mapValues(\.digest))
}

@Test func qrCodeRenders() {
    let image = QRCode.image(for: SocialLinks.link(for: pick()).absoluteString)
    #expect(image != nil)
    #expect((image?.width ?? 0) > 200)
}

// MARK: - Spotify embed parsing (offline fixture shaped like open.spotify.com/embed/…)

@Test func parsesSpotifyEmbedNextData() {
    let json = #"{"props":{"pageProps":{"state":{"data":{"entity":{"type":"track","name":"Sympathy is a knife","id":"5c9tBmJKbTdn1vhzXHeAwW","artists":[{"name":"Charli xcx","uri":"spotify:artist:x"}],"releaseDate":{"isoString":"2024-06-07T00:00:00Z"},"duration":151125,"audioPreview":{"url":"https://p.scdn.co/mp3-preview/abc"},"visualIdentity":{"backgroundBase":{"alpha":255,"blue":0,"green":93,"red":50},"image":[{"url":"https://image-cdn-fa.spotifycdn.com/image/small","maxHeight":64,"maxWidth":64},{"url":"https://image-cdn-fa.spotifycdn.com/image/big","maxHeight":640,"maxWidth":640}]}}}}}}}"#
    let html = "<html><script id=\"__NEXT_DATA__\" type=\"application/json\">\(json)</script></html>"
    let item = PublicMusicResolver.parseSpotifyEmbed(html, kind: .track, id: "5c9tBmJKbTdn1vhzXHeAwW")
    #expect(item?.name == "Sympathy is a knife")
    #expect(item?.artistNames == ["Charli xcx"])
    #expect(item?.artworkURL?.lastPathComponent == "big")
    #expect(item?.previewURL?.absoluteString == "https://p.scdn.co/mp3-preview/abc")
    #expect(item?.durationMs == 151_125 && item?.releaseYear == "2024")
    #expect(item?.artworkColorHex == "#325D00")
    #expect(item?.spotifyID == "5c9tBmJKbTdn1vhzXHeAwW")

    let album = #"{"props":{"pageProps":{"state":{"data":{"entity":{"type":"album","name":"Human After All","subtitle":"Daft Punk"}}}}}}"#
    let a = PublicMusicResolver.parseSpotifyEmbed("<script id=\"__NEXT_DATA__\" type=\"application/json\">\(album)</script>", kind: .album, id: "1A2GTWGtFfWp7KSQTwWOyo")
    #expect(a?.kind == .album && a?.artistNames == ["Daft Punk"])
    #expect(PublicMusicResolver.parseSpotifyEmbed("<html>nothing</html>", kind: .track, id: "x") == nil)
}
