import Foundation
import SFCore
import Testing
@testable import SFProviders

// MARK: - Link parsing

@Suite struct LinkParserTests {
    @Test func spotifyLinksOfEveryShape() {
        let text = """
        omg listen https://open.spotify.com/intl-de/track/0VjIjW4GlUZAMYd2vXMi3b?si=abc123 and
        spotify:album:4yP0hdKOZPNshxUOjY0cZj also https://open.spotify.com/embed/playlist/37i9dQZF1DXcBWIGoYBM5M
        artist: https://open.spotify.com/artist/1Xyo4u8uXC1ZmMpatF05PJ, again https://open.spotify.com/track/0VjIjW4GlUZAMYd2vXMi3b
        old https://open.spotify.com/user/spotify/playlist/37i9dQZF1DX0XUsuxWHRQd and https://open.spotify.com/intl-pt-BR/album/1DFixLWuPkv3KT3TnV35m3
        """
        #expect(LinkParser.links(in: text) == [
            .spotify(kind: .track, id: "0VjIjW4GlUZAMYd2vXMi3b"),
            .spotify(kind: .album, id: "4yP0hdKOZPNshxUOjY0cZj"),
            .spotify(kind: .playlist, id: "37i9dQZF1DXcBWIGoYBM5M"),
            .spotify(kind: .artist, id: "1Xyo4u8uXC1ZmMpatF05PJ"),
            .spotify(kind: .playlist, id: "37i9dQZF1DX0XUsuxWHRQd"),
            .spotify(kind: .album, id: "1DFixLWuPkv3KT3TnV35m3"),
        ])
    }

    @Test func spotifyShortLinks() {
        let links = LinkParser.links(in: "https://spotify.link/AbC123xyz. and https://spoti.fi/3xYz")
        #expect(links == [
            .spotifyShort(URL(string: "https://spotify.link/AbC123xyz")!),
            .spotifyShort(URL(string: "https://spoti.fi/3xYz")!),
        ])
    }

    @Test func ignoresNonMusicSpotifyLinksAndWrongLengthIDs() {
        #expect(LinkParser.links(in: "https://open.spotify.com/episode/0VjIjW4GlUZAMYd2vXMi3b spotify:track:short https://open.spotify.com/track/0VjIjW4GlUZAMYd2vXMi3bEXTRA").isEmpty)
    }

    @Test func appleMusicLinks() {
        let text = """
        https://music.apple.com/us/album/blinding-lights/1499378108?i=1499378615
        https://music.apple.com/gb/album/after-hours/1499378108
        https://music.apple.com/us/song/blinding-lights/1499378615
        https://music.apple.com/us/artist/the-weeknd/479756766
        https://music.apple.com/us/playlist/todays-hits/pl.f4d106fed2bd41149aaacabb233eb5eb
        https://itunes.apple.com/us/album/hot-fuss/id1440845775?i=1440845786&uo=4
        https://music.apple.com/us/album/1499378108
        """
        #expect(LinkParser.links(in: text) == [
            .appleMusic(kind: .track, id: "1499378615", storefront: "us"),
            .appleMusic(kind: .album, id: "1499378108", storefront: "gb"),
            .appleMusic(kind: .artist, id: "479756766", storefront: "us"),
            .appleMusic(kind: .playlist, id: "pl.f4d106fed2bd41149aaacabb233eb5eb", storefront: "us"),
            .appleMusic(kind: .track, id: "1440845786", storefront: "us"),
            .appleMusic(kind: .album, id: "1499378108", storefront: "us"),
        ])
    }

    @Test func songLinks() {
        let text = "(https://song.link/s/0VjIjW4GlUZAMYd2vXMi3b) https://album.link/i/1499378108 https://song.link/us/i/1499378615 https://odesli.co/abcdef!"
        #expect(LinkParser.links(in: text) == [
            .spotify(kind: .track, id: "0VjIjW4GlUZAMYd2vXMi3b"),
            .appleMusic(kind: .album, id: "1499378108", storefront: nil),
            .appleMusic(kind: .track, id: "1499378615", storefront: "us"),
            .songLink(URL(string: "https://odesli.co/abcdef")!),
        ])
    }

    @Test func mixedServicesKeepOrderAndDropDuplicates() {
        let text = """
        Maya: https://music.apple.com/us/album/x/1?i=1499378615
        Sam: https://open.spotify.com/track/3n3Ppam7vgaVa1iaRUc9Lp
        Maya: https://music.apple.com/us/song/x/1499378615
        """
        #expect(LinkParser.links(in: text) == [
            .appleMusic(kind: .track, id: "1499378615", storefront: "us"),
            .spotify(kind: .track, id: "3n3Ppam7vgaVa1iaRUc9Lp"),
        ])
    }

    @Test func noLinks() {
        #expect(LinkParser.links(in: "just words, https://example.com/track/123").isEmpty)
        #expect(!LinkParser.containsLink("nothing here"))
    }

    @Test func linkURLs() {
        #expect(LinkParser.Link.spotify(kind: .album, id: "abc").url?.absoluteString == "https://open.spotify.com/album/abc")
        #expect(LinkParser.Link.appleMusic(kind: .track, id: "123", storefront: "gb").url?.absoluteString == "https://music.apple.com/gb/song/123")
    }
}

// MARK: - Matching

@Suite struct MatchingTests {
    let spotifyTrack = MusicItem(kind: .track, name: "Blinding Lights", artistNames: ["The Weeknd"], durationMs: 200_040,
                                 isrc: "USUG11904206", spotifyID: "0VjIjW4GlUZAMYd2vXMi3b")

    @Test func isrcWinsOutright() {
        let wrongName = MusicItem(kind: .track, name: "Totally Different", artistNames: ["Nobody"], isrc: "usug11904206", appleMusicID: "1")
        let sameName = MusicItem(kind: .track, name: "Blinding Lights", artistNames: ["The Weeknd"], durationMs: 200_040, appleMusicID: "2")
        #expect(MatchScoring.best(for: spotifyTrack, among: [sameName, wrongName])?.appleMusicID == "1")
    }

    @Test func differentISRCsAreDifferentRecordings() {
        let other = MusicItem(kind: .track, name: "Blinding Lights", artistNames: ["The Weeknd"], durationMs: 200_040, isrc: "USUG12000001")
        #expect(MatchScoring.score(spotifyTrack, other) == nil)
    }

    @Test func remasterTagsAreIgnored() {
        let original = MusicItem(kind: .track, name: "Go Your Own Way", artistNames: ["Fleetwood Mac"], durationMs: 223_000)
        let remaster = MusicItem(kind: .track, name: "Go Your Own Way (2004 Remaster)", artistNames: ["Fleetwood Mac"], durationMs: 224_500, appleMusicID: "9")
        #expect(MatchScoring.best(for: original, among: [remaster])?.appleMusicID == "9")
    }

    @Test func prefersExactTitleOverLiveVersion() {
        let wanted = MusicItem(kind: .track, name: "Mr. Brightside", artistNames: ["The Killers"], durationMs: 222_973)
        let live = MusicItem(kind: .track, name: "Mr. Brightside - Live", artistNames: ["The Killers"], durationMs: 224_000, appleMusicID: "live")
        let studio = MusicItem(kind: .track, name: "Mr. Brightside", artistNames: ["The Killers"], durationMs: 222_200, appleMusicID: "studio")
        #expect(MatchScoring.best(for: wanted, among: [live, studio])?.appleMusicID == "studio")
    }

    @Test func durationOutsideToleranceIsRejected() {
        let wanted = MusicItem(kind: .track, name: "Song", artistNames: ["Band"], durationMs: 180_000)
        let extended = MusicItem(kind: .track, name: "Song", artistNames: ["Band"], durationMs: 420_000)
        let close = MusicItem(kind: .track, name: "Song", artistNames: ["Band"], durationMs: 185_000)
        #expect(MatchScoring.score(wanted, extended) == nil)
        #expect(MatchScoring.score(wanted, close) != nil)
        #expect(MatchScoring.best(for: wanted, among: [extended]) == nil)
    }

    @Test func artistMustOverlap() {
        let wanted = MusicItem(kind: .track, name: "Hello", artistNames: ["Adele"])
        let cover = MusicItem(kind: .track, name: "Hello", artistNames: ["Lionel Richie"])
        #expect(MatchScoring.best(for: wanted, among: [cover]) == nil)
    }

    @Test func collaborationsMatchEitherWay() throws {
        let spotify = MusicItem(kind: .track, name: "Shallow", artistNames: ["Lady Gaga", "Bradley Cooper"], durationMs: 215_733)
        let apple = try #require(try ITunes.decode(Fixtures.data(Fixtures.itunesDuet)).first)
        #expect(apple.artistNames == ["Lady Gaga", "Bradley Cooper"])
        #expect(MatchScoring.score(spotify, apple) != nil)
        #expect(MatchScoring.artistsOverlap(["Calvin Harris feat. Rihanna"], ["Rihanna"]))
        #expect(MatchScoring.artistsOverlap(["Simon & Garfunkel"], ["Simon and Garfunkel"]))
    }

    @Test func diacriticsAndCaseDoNotMatter() {
        let a = MusicItem(kind: .track, name: "Café del Mar", artistNames: ["Energy 52"])
        let b = MusicItem(kind: .track, name: "CAFE DEL MAR", artistNames: ["energy 52"])
        #expect(MatchScoring.score(a, b) != nil)
    }

    @Test func kindsMustAgree() {
        let album = MusicItem(kind: .album, name: "Blinding Lights", artistNames: ["The Weeknd"])
        #expect(MatchScoring.best(for: spotifyTrack, among: [album]) == nil)
    }

    @Test func searchTermDropsQualifiers() {
        let item = MusicItem(kind: .track, name: "Go Your Own Way (2004 Remaster)", artistNames: ["Fleetwood Mac", "Someone"])
        #expect(MatchScoring.searchTerm(for: item) == "go your own way Fleetwood Mac")
    }

    @Test @MainActor func cacheRemembersHitsAndMisses() {
        let cache = MatchCache(fileName: nil)
        let other = MusicItem(kind: .track, name: "Other", artistNames: ["X"])
        #expect(cache.lookup(spotifyTrack, on: .appleMusic) == nil)
        cache.store(nil, for: other, on: .appleMusic)
        #expect(cache.lookup(other, on: .appleMusic) == .some(nil))
        var hit = spotifyTrack
        hit.appleMusicID = "1499378615"
        cache.store(hit, for: spotifyTrack, on: .appleMusic)
        #expect(cache.lookup(spotifyTrack, on: .appleMusic)??.appleMusicID == "1499378615")
        #expect(cache.lookup(spotifyTrack, on: .spotify) == nil)
    }
}

// MARK: - Decoding saved responses

@Suite struct SpotifyDecodingTests {
    @Test func search() throws {
        let r = try JSONDecoder().decode(SPSearchResponse.self, from: Fixtures.data(Fixtures.spotifySearch)).results
        #expect(r.tracks.count == 1)  // null and local files are skipped
        let t = try #require(r.tracks.first)
        #expect(t.name == "Blinding Lights")
        #expect(t.isrc == "USUG11904206")
        #expect(t.spotifyID == "0VjIjW4GlUZAMYd2vXMi3b")
        #expect(t.albumName == "After Hours")
        #expect(t.releaseYear == "2020")
        #expect(t.durationMs == 200_040)
        #expect(t.artworkURL?.absoluteString == "https://i.scdn.co/image/640")
        #expect(t.id == "isrc:USUG11904206")
        #expect(r.albums.first?.kind == .album)
        #expect(r.artists.first?.name == "The Weeknd")
        #expect(r.playlists.map(\.name) == ["Today's Top Hits"])
        #expect(r.playlists.first?.artistNames == ["Spotify"])
    }

    @Test func currentlyPlaying() throws {
        let cp = try JSONDecoder().decode(SPCurrentlyPlaying.self, from: Fixtures.data(Fixtures.spotifyCurrentlyPlaying))
        #expect(cp.item?.value?.musicItem?.name == "Blinding Lights")
        #expect(cp.progress_ms == 45_000)
        #expect(cp.is_playing == true)
        let ep = try JSONDecoder().decode(SPCurrentlyPlaying.self, from: Fixtures.data(Fixtures.spotifyCurrentlyPlayingEpisode))
        #expect(ep.item?.value?.musicItem == nil)
    }

    @Test @MainActor func recentlyPlayedDedupesAndParsesDates() throws {
        let r = try JSONDecoder().decode(SPRecentlyPlayed.self, from: Fixtures.data(Fixtures.spotifyRecentlyPlayed))
        let plays = SpotifyProvider.recentPlays(r)
        #expect(plays.map(\.item.name) == ["Blinding Lights", "Mr. Brightside"])
        let expected = ISO8601DateFormatter().date(from: "2026-12-06T21:15:03Z")!
        #expect(abs(plays[0].playedAt.timeIntervalSince(expected) - 0.123) < 0.01)
    }

    @Test func savedTracksPage() throws {
        let page = try JSONDecoder().decode(SPPage<SPSavedTrack>.self, from: Fixtures.data(Fixtures.spotifySavedTracks))
        #expect(page.next != nil)
        #expect(page.total == 120)
        let items = page.values.compactMap { $0.track?.musicItem }
        #expect(items.map(\.name) == ["Mr. Brightside"])
        #expect(items.first?.isrc == "USIR20400274")
    }

    @Test func devicesAndErrors() throws {
        let d = try JSONDecoder().decode(SPDevices.self, from: Fixtures.data(Fixtures.spotifyDevices))
        #expect(d.devices.compactMap(\.value).first { $0.id != nil }?.name == "Kitchen")
        let e = try JSONDecoder().decode(SPAPIError.self, from: Fixtures.data(Fixtures.spotifyError))
        let mapped = SpotifyProvider.musicError(SpotifyProvider.APIError(status: 404, reason: e.error.reason ?? "", message: e.error.message ?? ""))
        #expect(mapped as? MusicError == .noActiveDevice)
        #expect(SpotifyProvider.musicError(SpotifyProvider.APIError(status: 403, reason: "PREMIUM_REQUIRED", message: "")) as? MusicError == .subscriptionRequired(.spotify))
        #expect(SpotifyProvider.musicError(SpotifyProvider.APIError(status: 429, reason: "", message: "")) as? MusicError == .rateLimited)
    }

    @Test func pkceChallengeIsBase64URLSHA256() {
        // Expected value computed independently: printf VERIFIER | openssl dgst -sha256 -binary | base64url
        #expect(PKCE.challenge(for: "dBjftJeZ4CVP-mJ92K9mH7ZqGVNWrnWm5EjfA4x8TFk") == "IiSxBs5qCMtPMZf0SjbYUINEEiF1o3ADaZjtcC_xuwM")
        let v = PKCE.makeVerifier()
        #expect(v.count == 64)
    }

    @Test func queryEncodingIsStrict() {
        #expect(encodeQuery([("uris", "spotify:track:abc,spotify:track:def"), ("q", "a b&c")])
                == "uris=spotify%3Atrack%3Aabc%2Cspotify%3Atrack%3Adef&q=a%20b%26c")
    }
}

@Suite struct PublicCatalogDecodingTests {
    @Test func itunesSearch() throws {
        let items = try ITunes.decode(Fixtures.data(Fixtures.itunesSearch))
        #expect(items.map(\.kind) == [.track, .album, .artist])  // podcast skipped
        let song = items[0]
        #expect(song.appleMusicID == "1499378615")
        #expect(song.previewURL?.absoluteString.hasSuffix("preview.m4a") == true)
        #expect(song.artworkURL?.absoluteString.hasSuffix("/600x600bb.jpg") == true)
        #expect(song.releaseYear == "2019")
        #expect(song.durationMs == 200_040)
        #expect(items[1].appleMusicID == "1499378108")
        #expect(items[2].appleMusicID == "479756766")
    }

    @Test func artworkUpsizing() {
        #expect(ITunes.upsized("https://x/thumb/a/100x100bb.jpg")?.absoluteString == "https://x/thumb/a/600x600bb.jpg")
        #expect(ITunes.upsized("https://x/thumb/a/512x512bb.png", to: 1000)?.absoluteString == "https://x/thumb/a/1000x1000bb.jpg")
        #expect(ITunes.upsized("https://x/other.jpg")?.absoluteString == "https://x/other.jpg")
        #expect(ITunes.upsized(nil) == nil)
    }

    @Test func songLinkResponse() throws {
        let r = try #require(try SongLinkDecoding.decode(Fixtures.data(Fixtures.songLink)))
        #expect(r.pageURL.absoluteString == "https://song.link/s/0VjIjW4GlUZAMYd2vXMi3b")
        #expect(r.spotifyID == "0VjIjW4GlUZAMYd2vXMi3b")
        #expect(r.appleMusicID == "1499378615")
        #expect(r.kind == .track)
        #expect(r.title == "Blinding Lights")
        #expect(r.thumbnailURL?.absoluteString.hasSuffix("600x600bb.jpg") == true)
        let item = try #require(r.musicItem)
        #expect(item.spotifyID != nil && item.appleMusicID != nil)
    }

    @Test func spotifyOEmbed() throws {
        let o = try JSONDecoder().decode(SpotifyOEmbed.self, from: Fixtures.data(Fixtures.spotifyOEmbed))
        #expect(o.title == "Blinding Lights")
        #expect(o.thumbnail_url != nil)
    }

    @Test func spotifyEmbedTrack() throws {
        let item = try #require(SpotifyEmbed.item(fromHTML: Fixtures.spotifyEmbedTrack, kind: .track, id: "0VjIjW4GlUZAMYd2vXMi3b"))
        #expect(item.name == "Blinding Lights")
        #expect(item.artistNames == ["The Weeknd"])
        #expect(item.durationMs == 200_040)
        #expect(item.releaseYear == "2020")
        #expect(item.previewURL?.host == "p.scdn.co")
        #expect(item.artworkURL?.absoluteString == "https://image-cdn-fa.spotifycdn.com/image/300")
        #expect(item.artworkColorHex == "#701010")
        #expect(item.spotifyID == "0VjIjW4GlUZAMYd2vXMi3b")
    }

    @Test func spotifyEmbedAlbumAndMissing() throws {
        let album = try #require(SpotifyEmbed.item(fromHTML: Fixtures.spotifyEmbedAlbum, kind: .album, id: "4yP0hdKOZPNshxUOjY0cZj"))
        #expect(album.kind == .album)
        #expect(album.artistNames == ["The Weeknd"])
        #expect(album.durationMs == nil)
        #expect(album.artworkURL?.absoluteString == "https://i.scdn.co/image/640")
        #expect(SpotifyEmbed.item(fromHTML: Fixtures.spotifyEmbedMissing, kind: .track, id: "x") == nil)
    }

    @Test func appleArtistSplitting() {
        #expect(ITunes.splitArtists("Lady Gaga & Bradley Cooper") == ["Lady Gaga", "Bradley Cooper"])
        #expect(ITunes.splitArtists("A, B & C") == ["A", "B", "C"])
        #expect(ITunes.splitArtists("") == [])
    }
}

// MARK: - Desktop bridge and share links

@Suite struct BridgeAndShareTests {
    @Test func parsesSpotifyDesktopTrack() throws {
        let raw = ["Blinding Lights", "The Weeknd", "After Hours", "spotify:track:0VjIjW4GlUZAMYd2vXMi3b", "200040", "45,5", "playing", "https://i.scdn.co/x"]
            .joined(separator: DesktopTrack.separator)
        let t = try #require(DesktopTrack.parse(raw, app: .spotify))
        #expect(t.durationMs == 200_040)
        #expect(t.positionMs == 45_500)
        #expect(t.isPlaying)
        #expect(t.musicItem.spotifyID == "0VjIjW4GlUZAMYd2vXMi3b")
        #expect(t.nowPlaying.service == .spotify)
    }

    @Test func parsesMusicDesktopTrack() throws {
        let raw = ["Shallow", "Lady Gaga & Bradley Cooper", "A Star Is Born", "ABCDEF0123", "215.733", "12.0", "paused"]
            .joined(separator: DesktopTrack.separator)
        let t = try #require(DesktopTrack.parse(raw, app: .appleMusic))
        #expect(t.durationMs == 215_733)
        #expect(!t.isPlaying)
        #expect(t.musicItem.artistNames == ["Lady Gaga", "Bradley Cooper"])
        #expect(t.musicItem.spotifyID == nil)
        #expect(DesktopTrack.parse("", app: .appleMusic) == nil)
    }

    @Test @MainActor func shareURLs() {
        let spotifyTrack = MusicItem(kind: .track, name: "a", artistNames: [], spotifyID: "0VjIjW4GlUZAMYd2vXMi3b")
        #expect(LiveMusicBackend.shareURL(for: spotifyTrack, cached: nil)?.absoluteString == "https://song.link/s/0VjIjW4GlUZAMYd2vXMi3b")
        let appleAlbum = MusicItem(kind: .album, name: "a", artistNames: [], appleMusicID: "1499378108")
        #expect(LiveMusicBackend.shareURL(for: appleAlbum, cached: nil)?.absoluteString == "https://album.link/i/1499378108")
        let artist = MusicItem(kind: .artist, name: "a", artistNames: [], spotifyID: "1Xyo4u8uXC1ZmMpatF05PJ")
        #expect(LiveMusicBackend.shareURL(for: artist, cached: nil)?.absoluteString == "https://open.spotify.com/artist/1Xyo4u8uXC1ZmMpatF05PJ")
        let cached = SongLinkResult(pageURL: URL(string: "https://song.link/us/i/1")!, kind: .track)
        #expect(LiveMusicBackend.shareURL(for: spotifyTrack, cached: cached)?.absoluteString == "https://song.link/us/i/1")
        #expect(LiveMusicBackend.shareURL(for: MusicItem(kind: .track, name: "a", artistNames: []), cached: nil) == nil)
    }

    @Test @MainActor func backendStartsWithNoAccountsAndShareWorks() {
        let backend = LiveMusicBackend()
        #expect(backend.accounts().map(\.service) == [.spotify, .appleMusic])
        let item = MusicItem(kind: .track, name: "x", artistNames: [], appleMusicID: "42")
        #expect(backend.shareURL(for: item)?.absoluteString == "https://song.link/i/42")
    }
}
