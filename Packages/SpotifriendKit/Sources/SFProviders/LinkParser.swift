import Foundation
import SFCore

/// Finds every music link in free text (a pasted group chat, a share sheet payload, a dropped URL):
/// Spotify (share links, regional `intl-xx`, embeds, `spotify:` URIs, spotify.link / spoti.fi short links),
/// Apple Music (song/album/artist/playlist pages, `album/...?i=` song links, old itunes.apple.com links)
/// and song.link / Odesli universal links. Results are de-duplicated, in the order they appear.
public enum LinkParser {
    public enum Link: Hashable, Sendable {
        case spotify(kind: ItemKind, id: String)
        /// spotify.link / spoti.fi: has to be followed (a redirect) to learn what it points to.
        case spotifyShort(URL)
        case appleMusic(kind: ItemKind, id: String, storefront: String?)
        /// song.link / album.link / odesli.co page that isn't one of the direct `/s/` or `/i/` forms.
        case songLink(URL)

        /// The link as something you could open.
        public var url: URL? {
            switch self {
            case .spotify(let kind, let id): URL(string: "https://open.spotify.com/\(kind.rawValue)/\(id)")
            case .spotifyShort(let url), .songLink(let url): url
            case .appleMusic(let kind, let id, let storefront):
                URL(string: "https://music.apple.com/\(storefront ?? Storefront.country)/\(kind == .track ? "song" : kind.rawValue)/\(id)")
            }
        }
    }

    // spotify:track:ID, open.spotify.com/(intl-xx/)(embed/)(user/x/)track/ID
    private static let spotifyPattern = try! NSRegularExpression(
        pattern: #"(?:https?://(?:open|play)\.spotify\.com/(?:intl-[a-zA-Z]{2}(?:-[a-zA-Z]{2,4})?/)?(?:embed/)?(?:user/[^/\s]+/)?(track|album|artist|playlist)/|spotify:(?:user:[^:\s]+:)?(track|album|artist|playlist):)([A-Za-z0-9]{22})(?![A-Za-z0-9])"#
    )
    private static let spotifyShortPattern = try! NSRegularExpression(
        pattern: #"https?://(?:spotify\.link|spoti\.fi|spotify\.app\.link)/[A-Za-z0-9_\-]+"#
    )
    // music.apple.com/us/album/name/123?i=456, music.apple.com/us/song/name/456, itunes.apple.com/us/album/id123
    private static let applePattern = try! NSRegularExpression(
        pattern: #"(?:https?|music|itms|itmss)://(?:(?:geo|embed|beta|classical)\.)?(?:music|itunes)\.apple\.com/(?:([a-zA-Z]{2})/)?(album|song|artist|playlist)/(?:[^/\s?#]+/)?((?:pl\.(?:u-)?)?(?:id)?[A-Za-z0-9\-_]+)(\?[^\s#]*)?"#
    )
    private static let songLinkPattern = try! NSRegularExpression(
        pattern: #"https?://(?:www\.)?(?:song\.link|album\.link|artist\.link|playlist\.link|odesli\.co)/[^\s<>"']+"#
    )
    private static let songIDQuery = try! NSRegularExpression(pattern: #"[?&]i=(\d+)"#)

    /// Every distinct link in the text, in the order it appears.
    public static func links(in text: String) -> [Link] {
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)
        var found: [(Int, Link)] = []

        for m in spotifyPattern.matches(in: text, range: whole) {
            let kindRange = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            guard let kind = ItemKind(rawValue: ns.substring(with: kindRange)) else { continue }
            found.append((m.range.location, .spotify(kind: kind, id: ns.substring(with: m.range(at: 3)))))
        }
        for m in spotifyShortPattern.matches(in: text, range: whole) {
            if let url = URL(string: ns.substring(with: m.range)) { found.append((m.range.location, .spotifyShort(url))) }
        }
        for m in applePattern.matches(in: text, range: whole) {
            if let link = appleLink(m, in: ns) { found.append((m.range.location, link)) }
        }
        for m in songLinkPattern.matches(in: text, range: whole) {
            let raw = trimTrailingPunctuation(ns.substring(with: m.range))
            if let link = songLink(raw) { found.append((m.range.location, link)) }
        }

        return found.sorted { $0.0 < $1.0 }.map(\.1).uniqued()
    }

    /// True if the text has at least one link we understand.
    public static func containsLink(_ text: String) -> Bool { !links(in: text).isEmpty }

    // MARK: Pieces

    private static func appleLink(_ m: NSTextCheckingResult, in ns: NSString) -> Link? {
        let storefront = m.range(at: 1).location != NSNotFound ? ns.substring(with: m.range(at: 1)).lowercased() : nil
        let type = ns.substring(with: m.range(at: 2))
        var id = ns.substring(with: m.range(at: 3))
        let query = m.range(at: 4).location != NSNotFound ? ns.substring(with: m.range(at: 4)) : ""
        if id.hasPrefix("id"), id.dropFirst(2).allSatisfy(\.isNumber), id.count > 2 { id = String(id.dropFirst(2)) }

        switch type {
        case "album":
            let q = query as NSString
            if let songMatch = songIDQuery.firstMatch(in: query, range: NSRange(location: 0, length: q.length)) {
                return .appleMusic(kind: .track, id: q.substring(with: songMatch.range(at: 1)), storefront: storefront)
            }
            guard id.allSatisfy(\.isNumber) else { return nil }
            return .appleMusic(kind: .album, id: id, storefront: storefront)
        case "song":
            guard id.allSatisfy(\.isNumber) else { return nil }
            return .appleMusic(kind: .track, id: id, storefront: storefront)
        case "artist":
            guard id.allSatisfy(\.isNumber) else { return nil }
            return .appleMusic(kind: .artist, id: id, storefront: storefront)
        case "playlist":
            guard id.hasPrefix("pl.") else { return nil }
            return .appleMusic(kind: .playlist, id: id, storefront: storefront)
        default:
            return nil
        }
    }

    /// `song.link/s/<spotify id>` and `song.link/i/<itunes id>` name the song directly; anything else
    /// (`song.link/us/i/…`, `odesli.co/abc`) is kept as a link to resolve through the song.link API.
    private static func songLink(_ raw: String) -> Link? {
        guard let url = URL(string: raw) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        let host = url.host?.lowercased() ?? ""
        let kind: ItemKind = host.hasPrefix("album.") ? .album : host.hasPrefix("artist.") ? .artist : .track
        if parts.count >= 2 {
            let (service, id) = (parts[parts.count - 2], parts[parts.count - 1])
            if service == "s", id.count == 22, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) {
                return .spotify(kind: kind, id: id)
            }
            if service == "i", !id.isEmpty, id.allSatisfy(\.isNumber) {
                return .appleMusic(kind: kind, id: id, storefront: parts.count >= 3 ? parts[parts.count - 3] : nil)
            }
        }
        return parts.isEmpty ? nil : .songLink(url)
    }

    private static func trimTrailingPunctuation(_ s: String) -> String {
        var s = s
        while let last = s.last, ".,;:!?)]}".contains(last) { s.removeLast() }
        return s
    }
}
