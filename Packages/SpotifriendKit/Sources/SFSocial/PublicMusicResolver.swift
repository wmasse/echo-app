import Foundation
import SFCore

/// Turns Spotify / Apple Music links into `MusicItem`s using only public, keyless endpoints:
/// Apple's iTunes lookup/search and Spotify's oEmbed + page metadata. Used where `MusicHub` isn't
/// available (the share extension) and to re-derive artwork that links leave out.
public struct PublicMusicResolver: Sendable {
    public var session: URLSession
    public var country: String

    public init(session: URLSession = .shared, country: String = Locale.current.region?.identifier.lowercased() ?? "us") {
        self.session = session; self.country = country
    }

    /// Resolves every music link in `text`, in order, de-duplicated. Links that fail are skipped.
    public func items(fromLinksIn text: String) async -> [MusicItem] {
        let urls = MusicLinks.urls(in: text).filter(MusicLinks.isMusicLink)
        let resolved = await withTaskGroup(of: (Int, MusicItem?).self) { group in
            for (i, url) in urls.prefix(25).enumerated() {
                group.addTask { (i, await self.item(for: url)) }
            }
            var out: [(Int, MusicItem)] = []
            for await (i, item) in group { if let item { out.append((i, item)) } }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        var unique: [MusicItem] = []
        for item in resolved where !unique.contains(where: { $0.isSameItem(as: item) }) { unique.append(item) }
        return unique
    }

    public func item(for url: URL) async -> MusicItem? {
        switch MusicLinks.service(of: url) {
        case .spotify:
            var url = url
            if MusicLinks.spotifyReference(url) == nil, let expanded = await expand(url) { url = expanded }
            guard let ref = MusicLinks.spotifyReference(url) else { return nil }
            return await spotifyItem(kind: ref.kind, id: ref.id)
        case .appleMusic:
            guard let ref = MusicLinks.appleReference(url) else { return nil }
            return await lookupApple(id: ref.id, kind: ref.kind, storefront: ref.storefront)
        case .songLink:
            // song.link pages redirect nowhere useful without JS; follow once in case it's a short link.
            if let expanded = await expand(url), expanded != url, MusicLinks.service(of: expanded) != .songLink {
                return await item(for: expanded)
            }
            return nil
        case nil:
            return nil
        }
    }

    /// Fills in artwork / preview / Apple ID that links leave out. Never throws; returns the input on failure.
    public func enrich(_ item: MusicItem) async -> MusicItem {
        var item = item
        if let id = item.appleMusicID, let found = await lookupApple(id: id, kind: item.kind, storefront: nil) {
            item.merge(found)
        } else if item.kind == .track || item.kind == .album, let found = await searchApple(item) {
            item.merge(found)
        }
        if item.artworkURL == nil, let id = item.spotifyID,
           let o = await oEmbed(URL(string: "https://open.spotify.com/\(item.kind.rawValue)/\(id)")!) {
            item.artworkURL = o.thumbnail_url.flatMap(URL.init(string:))
        }
        return item
    }

    // MARK: Spotify (no auth)

    struct OEmbed: Decodable { var title: String?; var thumbnail_url: String? }

    func spotifyItem(kind: ItemKind, id: String) async -> MusicItem? {
        // Best source: the embed page's __NEXT_DATA__ (name, artists, art, duration, 30 s preview, colour).
        if let html = await get(URL(string: "https://open.spotify.com/embed/\(kind.rawValue)/\(id)")!, accept: "text/html")
            .flatMap({ String(data: $0, encoding: .utf8) }),
           var item = Self.parseSpotifyEmbed(html, kind: kind, id: id) {
            if kind == .track || kind == .album, !item.artistNames.isEmpty, let apple = await searchApple(item) {
                let keep = (item.artworkURL, item.previewURL, item.artworkColorHex)
                item.merge(apple)
                item.artworkURL = keep.0 ?? apple.artworkURL
                item.previewURL = keep.1 ?? apple.previewURL
                item.artworkColorHex = keep.2
            }
            return item
        }
        return await spotifyItemFromPage(kind: kind, id: id)
    }

    /// Reads `open.spotify.com/embed/<kind>/<id>`'s `__NEXT_DATA__` JSON. Tolerant: any missing field is nil.
    static func parseSpotifyEmbed(_ html: String, kind: ItemKind, id: String) -> MusicItem? {
        guard let start = html.range(of: #"<script id="__NEXT_DATA__" type="application/json">"#),
              let end = html.range(of: "</script>", range: start.upperBound..<html.endIndex),
              let root = try? JSONSerialization.jsonObject(with: Data(html[start.upperBound..<end.lowerBound].utf8)) as? [String: Any],
              let props = root["props"] as? [String: Any], let pageProps = props["pageProps"] as? [String: Any],
              let state = pageProps["state"] as? [String: Any], let data = state["data"] as? [String: Any],
              let entity = data["entity"] as? [String: Any],
              let name = (entity["name"] as? String) ?? (entity["title"] as? String), !name.isEmpty else { return nil }
        var artists = ((entity["artists"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
        if artists.isEmpty, kind != .artist, let subtitle = entity["subtitle"] as? String, !subtitle.isEmpty {
            artists = subtitle.components(separatedBy: ", ")
        }
        let visual = entity["visualIdentity"] as? [String: Any]
        let images = (visual?["image"] as? [[String: Any]]) ?? []
        let biggest = images.max { (($0["maxWidth"] as? Int) ?? 0) < (($1["maxWidth"] as? Int) ?? 0) }?["url"] as? String
        let cover = ((entity["coverArt"] as? [String: Any])?["sources"] as? [[String: Any]])?.first?["url"] as? String
        let preview = (entity["audioPreview"] as? [String: Any])?["url"] as? String
        let year = ((entity["releaseDate"] as? [String: Any])?["isoString"] as? String).map { String($0.prefix(4)) }
        var color: String?
        if let bg = visual?["backgroundBase"] as? [String: Any],
           let r = bg["red"] as? Int, let g = bg["green"] as? Int, let b = bg["blue"] as? Int {
            color = String(format: "#%02X%02X%02X", r, g, b)
        }
        return MusicItem(
            kind: kind, name: name, artistNames: artists,
            artworkURL: (biggest ?? cover).flatMap(URL.init(string:)),
            durationMs: entity["duration"] as? Int, releaseYear: year, spotifyID: id,
            previewURL: preview.flatMap(URL.init(string:)), artworkColorHex: color)
    }

    /// Fallback when the embed page changes: oEmbed for title + art, the public page's og: tags for artists.
    func spotifyItemFromPage(kind: ItemKind, id: String) async -> MusicItem? {
        let page = URL(string: "https://open.spotify.com/\(kind.rawValue)/\(id)")!
        async let embed = oEmbed(page)
        async let meta = pageMeta(page)
        let (o, m) = await (embed, meta)
        guard let name = o?.title ?? m?.title else { return nil }
        // og:description looks like "Sharon Van Etten · Remind Me Tomorrow · Song · 2019"
        let fields = (m?.description ?? "").components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
        var artists: [String] = []
        var album: String?
        var year: String?
        switch kind {
        case .track:
            if fields.count >= 1, !fields[0].isEmpty { artists = fields[0].components(separatedBy: ", ") }
            if fields.count >= 2 { album = fields[1] }
            year = fields.last.flatMap { $0.count == 4 && $0.allSatisfy(\.isNumber) ? $0 : nil }
        case .album:
            if fields.count >= 1, !fields[0].isEmpty { artists = fields[0].components(separatedBy: ", ") }
            year = fields.last.flatMap { $0.count == 4 && $0.allSatisfy(\.isNumber) ? $0 : nil }
        case .playlist:
            if fields.count >= 2 { artists = [fields[1]] }
        case .artist:
            break
        }
        var item = MusicItem(kind: kind, name: name, artistNames: artists, albumName: album,
                             artworkURL: o?.thumbnail_url.flatMap(URL.init(string:)), releaseYear: year, spotifyID: id)
        // Cross-match to Apple's catalog for a preview anyone can hear.
        if kind == .track || kind == .album, !artists.isEmpty, let apple = await searchApple(item) {
            let artwork = item.artworkURL
            item.merge(apple)
            item.artworkURL = artwork ?? apple.artworkURL
        }
        return item
    }

    func oEmbed(_ page: URL) async -> OEmbed? {
        var c = URLComponents(string: "https://open.spotify.com/oembed")!
        c.queryItems = [URLQueryItem(name: "url", value: page.absoluteString)]
        guard let data = await get(c.url!) else { return nil }
        return try? JSONDecoder().decode(OEmbed.self, from: data)
    }

    func pageMeta(_ page: URL) async -> (title: String?, description: String?)? {
        guard let data = await get(page, accept: "text/html"), let html = String(data: data.prefix(200_000), encoding: .utf8) else { return nil }
        return (Self.meta("og:title", in: html), Self.meta("og:description", in: html))
    }

    static func meta(_ property: String, in html: String) -> String? {
        let pattern = #"<meta[^>]+property=["']\#(property)["'][^>]+content=["']([^"']*)["']"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let r = Range(m.range(at: 1), in: html) else { return nil }
        return decodeEntities(String(html[r]))
    }

    static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
    }

    // MARK: Apple (iTunes Search API, no auth)

    struct ITunesResponse: Decodable { var results: [ITunesItem] }
    struct ITunesItem: Decodable {
        var wrapperType: String?
        var kind: String?
        var trackId: Int?
        var collectionId: Int?
        var artistId: Int?
        var trackName: String?
        var collectionName: String?
        var artistName: String?
        var artworkUrl100: String?
        var previewUrl: String?
        var trackTimeMillis: Int?
        var releaseDate: String?

        func item(as kind: ItemKind) -> MusicItem? {
            let name: String?
            let id: Int?
            switch kind {
            case .track: name = trackName; id = trackId
            case .album: name = collectionName; id = collectionId
            case .artist: name = artistName; id = artistId
            case .playlist: return nil
            }
            guard let name, let id else { return nil }
            let art = artworkUrl100.map { $0.replacingOccurrences(of: "100x100bb", with: "600x600bb") }
            return MusicItem(
                kind: kind, name: name, artistNames: kind == .artist ? [] : [artistName].compactMap { $0 },
                albumName: kind == .track ? collectionName : nil, artworkURL: art.flatMap(URL.init(string:)),
                durationMs: trackTimeMillis, releaseYear: releaseDate.map { String($0.prefix(4)) },
                appleMusicID: String(id), previewURL: previewUrl.flatMap(URL.init(string:))
            )
        }
    }

    func lookupApple(id: String, kind: ItemKind, storefront: String?) async -> MusicItem? {
        guard kind != .playlist else { return nil }
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "country", value: storefront ?? country)]
        guard let data = await get(c.url!), let r = try? JSONDecoder().decode(ITunesResponse.self, from: data) else { return nil }
        return r.results.lazy.compactMap { $0.item(as: kind) }.first
    }

    func searchApple(_ item: MusicItem) async -> MusicItem? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [
            URLQueryItem(name: "term", value: "\(item.primaryArtist) \(item.name)"),
            URLQueryItem(name: "entity", value: item.kind == .album ? "album" : "song"),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "country", value: country),
        ]
        guard let data = await get(c.url!), let r = try? JSONDecoder().decode(ITunesResponse.self, from: data) else { return nil }
        let target = TrackIdentity.key(name: item.name, artist: item.artistLine)
        return r.results.lazy.compactMap { $0.item(as: item.kind) }
            .first { TrackIdentity.key(name: $0.name, artist: $0.artistLine) == target }
    }

    // MARK: HTTP

    func get(_ url: URL, accept: String = "application/json") async -> Data? {
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue(accept, forHTTPHeaderField: "Accept")
        // Spotify serves og: tags to link-preview bots; identify as one.
        req.setValue("Mozilla/5.0 (compatible; Echo/2.0; +https://myechosounds.com)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    /// Follows redirects of short links (spotify.link/…) to the canonical URL.
    func expand(_ url: URL) async -> URL? {
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (compatible; Echo/2.0)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req) else { return nil }
        if let final = resp.url, MusicLinks.spotifyReference(final) != nil { return final }
        // spotify.link answers with an HTML page that links the canonical URL.
        if let html = String(data: data.prefix(100_000), encoding: .utf8) {
            for found in MusicLinks.urls(in: html) where MusicLinks.spotifyReference(found) != nil { return found }
        }
        return resp.url
    }
}
