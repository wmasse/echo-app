import Foundation
import SFCore

/// Everything we can learn with no account at all:
/// - Apple's public iTunes Search API: search, lookups (by Apple ID or ISRC), 600px artwork, 30s previews.
/// - Spotify's oEmbed + public page metadata: names a Spotify link without signing in.
/// - song.link (Odesli): bridges a song between services. Rate-limited, cached, and optional.
@MainActor
final class PublicCatalog {
    private let session: URLSession
    private let songLinks = SongLinkClient()

    init(session: URLSession = HTTP.session) {
        self.session = session
    }

    // MARK: iTunes Search

    func search(_ query: String, limit: Int = 25) async throws -> SearchResults {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return SearchResults() }
        async let songs = itunes("search", [("term", term), ("media", "music"), ("entity", "song"), ("limit", "\(limit)")])
        async let albums = itunes("search", [("term", term), ("media", "music"), ("entity", "album"), ("limit", "10")])
        async let artists = itunes("search", [("term", term), ("media", "music"), ("entity", "musicArtist"), ("limit", "5")])
        let tracks = try await songs
        return SearchResults(
            tracks: tracks,
            albums: (try? await albums) ?? [],
            artists: (try? await artists) ?? []
        )
    }

    /// Songs only, for matching.
    func searchSongs(_ query: String, limit: Int = 10) async throws -> [MusicItem] {
        try await itunes("search", [("term", query), ("media", "music"), ("entity", "song"), ("limit", "\(limit)")])
    }

    /// Looks up an Apple Music catalog ID (song, album or artist).
    func lookup(appleID: String) async throws -> MusicItem? {
        try await itunes("lookup", [("id", appleID)]).first
    }

    // No ISRC lookup here on purpose: itunes.apple.com/lookup?isrc= returns 0 results (checked Dec 2026).
    // ISRC matching on Apple's side goes through MusicKit (signed builds); keyless matching uses
    // name + artist + duration instead.

    private func itunes(_ endpoint: String, _ query: [(String, String)]) async throws -> [MusicItem] {
        guard let url = makeURL("https://itunes.apple.com/\(endpoint)", query + [("country", Storefront.country)]) else { return [] }
        do {
            let data = try await HTTP.get(url, session: session)
            return try ITunes.decode(data)
        } catch let failure as HTTP.Failure where failure.status == 403 || failure.status == 429 {
            throw MusicError.rateLimited
        }
    }

    // MARK: Spotify without an account

    /// Names a Spotify link with no account: the public embed page carries the full entity (artists,
    /// duration, a 30s preview, artwork and its colour); oEmbed (title + art) is the fallback.
    func spotifyItem(kind: ItemKind, id: String) async -> MusicItem? {
        if let embedURL = URL(string: "https://open.spotify.com/embed/\(kind.rawValue)/\(id)"),
           let html = try? await HTTP.get(embedURL, session: session, headers: ["User-Agent": HTTP.browserUserAgent]),
           let item = SpotifyEmbed.item(fromHTML: String(decoding: html, as: UTF8.self), kind: kind, id: id) {
            return item
        }
        guard let url = makeURL("https://open.spotify.com/oembed", [("url", "https://open.spotify.com/\(kind.rawValue)/\(id)")]),
              let data = try? await HTTP.get(url, session: session),
              let oembed = try? JSONDecoder().decode(SpotifyOEmbed.self, from: data),
              let name = oembed.title, !name.isEmpty
        else { return nil }
        return MusicItem(
            kind: kind, name: name, artistNames: kind == .artist ? [name] : [],
            artworkURL: oembed.thumbnail_url.flatMap(URL.init(string:)), spotifyID: id
        )
    }

    /// Follows a spotify.link / spoti.fi redirect to the open.spotify.com link it stands for.
    func resolveSpotifyShortLink(_ url: URL) async -> LinkParser.Link? {
        var request = URLRequest(url: url)
        request.setValue(HTTP.browserUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: request) else { return nil }
        if let final = response.url?.absoluteString,
           let link = LinkParser.links(in: final).first(where: { if case .spotify = $0 { true } else { false } }) {
            return link
        }
        return LinkParser.links(in: String(decoding: data.prefix(300_000), as: UTF8.self))
            .first { if case .spotify = $0 { true } else { false } }
    }

    // MARK: song.link

    func songLink(for url: URL) async -> SongLinkResult? { await songLinks.resolve(url) }
    func cachedSongLink(spotifyID: String?, appleMusicID: String?) -> SongLinkResult? {
        songLinks.cached(spotifyID: spotifyID, appleMusicID: appleMusicID)
    }
}

// MARK: - iTunes decoding

enum ITunes {
    struct Response: Decodable { let results: [Lossy<Result>] }

    struct Result: Decodable {
        let wrapperType: String?
        let kind: String?
        let artistType: String?
        let collectionType: String?
        let trackId: Int?
        let collectionId: Int?
        let artistId: Int?
        let trackName: String?
        let collectionName: String?
        let artistName: String?
        let artworkUrl100: String?
        let artworkUrl60: String?
        let previewUrl: String?
        let trackTimeMillis: Int?
        let releaseDate: String?
        let trackViewUrl: String?
        let isrc: String?
    }

    static func decode(_ data: Data) throws -> [MusicItem] {
        try JSONDecoder().decode(Response.self, from: data).results.compactMap { $0.value?.musicItem }
    }

    /// iTunes artwork URLs end in `/100x100bb.jpg`; any size up to 3000 can be asked for.
    static func upsized(_ raw: String?, to size: Int = 600) -> URL? {
        guard let raw else { return nil }
        let pattern = try! NSRegularExpression(pattern: #"/\d+x\d+(bb|cc|sr)?\.(jpg|png|webp)$"#)
        let ns = raw as NSString
        let out = pattern.stringByReplacingMatches(in: raw, range: NSRange(location: 0, length: ns.length), withTemplate: "/\(size)x\(size)bb.jpg")
        return URL(string: out)
    }
}

extension ITunes.Result {
    var musicItem: MusicItem? {
        let year = releaseDate.map { String($0.prefix(4)) }
        let art = ITunes.upsized(artworkUrl100 ?? artworkUrl60)
        switch (wrapperType, kind) {
        case ("track", "song"?):
            guard let trackId, let trackName else { return nil }
            return MusicItem(
                kind: .track, name: trackName, artistNames: ITunes.splitArtists(artistName),
                albumName: collectionName, artworkURL: art, durationMs: trackTimeMillis, releaseYear: year,
                isrc: isrc, appleMusicID: String(trackId), previewURL: previewUrl.flatMap(URL.init(string:))
            )
        case ("collection", _):
            guard let collectionId, let collectionName else { return nil }
            return MusicItem(
                kind: .album, name: collectionName, artistNames: ITunes.splitArtists(artistName),
                artworkURL: art, releaseYear: year, appleMusicID: String(collectionId)
            )
        case ("artist", _):
            guard let artistId, let artistName else { return nil }
            return MusicItem(kind: .artist, name: artistName, artistNames: [artistName], appleMusicID: String(artistId))
        default:
            return nil
        }
    }
}

extension ITunes {
    /// Apple joins artists as "A, B & C"; Spotify lists them separately. Split so keys line up.
    static func splitArtists(_ line: String?) -> [String] {
        guard let line, !line.isEmpty else { return [] }
        let parts = line.replacingOccurrences(of: " & ", with: ", ")
            .components(separatedBy: ", ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? [line] : parts
    }
}

// MARK: - Spotify public metadata

struct SpotifyOEmbed: Decodable {
    let title: String?
    let thumbnail_url: String?
    let type: String?
}

/// The entity JSON in an open.spotify.com/embed page (`<script id="__NEXT_DATA__">`).
enum SpotifyEmbed {
    struct Next: Decodable {
        struct Props: Decodable { let pageProps: PageProps }
        struct PageProps: Decodable { let state: State? }
        struct State: Decodable { let data: DataBox? }
        struct DataBox: Decodable { let entity: Entity? }
        let props: Props
    }

    struct Entity: Decodable {
        struct Named: Decodable { let name: String? }
        struct ReleaseDate: Decodable { let isoString: String? }
        struct Preview: Decodable { let url: String? }
        struct Image: Decodable { let url: String; let maxWidth: Int?; let width: Int? }
        struct Sources: Decodable { let sources: [Lossy<Image>]? }
        struct RGBA: Decodable { let red: Int; let green: Int; let blue: Int }
        struct Visual: Decodable { let backgroundBase: RGBA?; let image: [Lossy<Image>]? }

        let type: String?
        let id: String?
        let name: String?
        let title: String?
        let subtitle: String?
        let artists: [Lossy<Named>]?
        let releaseDate: ReleaseDate?
        let duration: Int?
        let audioPreview: Preview?
        let visualIdentity: Visual?
        let coverArt: Sources?
    }

    private static let script = try! NSRegularExpression(
        pattern: #"<script id="__NEXT_DATA__" type="application/json">(.*?)</script>"#, options: [.dotMatchesLineSeparators])

    static func entity(fromHTML html: String) -> Entity? {
        let ns = html as NSString
        guard let m = script.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let json = Data(ns.substring(with: m.range(at: 1)).utf8)
        return (try? JSONDecoder().decode(Next.self, from: json))?.props.pageProps.state?.data?.entity
    }

    static func item(fromHTML html: String, kind: ItemKind, id: String) -> MusicItem? {
        guard let e = entity(fromHTML: html), let name = e.name ?? e.title, !name.isEmpty else { return nil }
        var artists = (e.artists ?? []).compactMap { $0.value?.name }
        switch kind {
        case .artist: artists = [name]
        case .album, .playlist: if artists.isEmpty, let s = e.subtitle, !s.isEmpty { artists = ITunes.splitArtists(s) }
        case .track: break
        }
        let images = ((e.visualIdentity?.image ?? []) + (e.coverArt?.sources ?? [])).compactMap(\.value)
        let art = images.max { ($0.maxWidth ?? $0.width ?? 0) < ($1.maxWidth ?? $1.width ?? 0) }
        let color = e.visualIdentity?.backgroundBase.map { String(format: "#%02X%02X%02X", $0.red, $0.green, $0.blue) }
        return MusicItem(
            kind: kind, name: name, artistNames: artists,
            artworkURL: art.flatMap { URL(string: $0.url) },
            durationMs: kind == .track ? e.duration.flatMap { $0 > 0 ? $0 : nil } : nil,
            releaseYear: e.releaseDate?.isoString.map { String($0.prefix(4)) },
            spotifyID: e.id ?? id,
            previewURL: e.audioPreview?.url.flatMap(URL.init(string:)),
            artworkColorHex: color
        )
    }
}
