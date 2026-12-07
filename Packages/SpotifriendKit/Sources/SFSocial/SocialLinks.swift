import Foundation
import SFCore

/// Builds and reads Spotifriend share links. Pure functions: no network, no state, safe anywhere
/// (app, share extension, tests).
public enum SocialLinks {
    /// Universal-link host. Pages at /s/p, /s/i, /s/m decode the fragment client-side.
    public static var host: String { AppConfig.linkHost }
    public static let scheme = "spotifriend"
    static let webHosts: Set<String> = [AppConfig.linkHost, "www." + AppConfig.linkHost]

    public enum Style: Sendable { case universal, app }

    public static func url(_ kind: LinkCodec.Kind, payload: String, style: Style = .universal) -> URL {
        var c = URLComponents()
        switch style {
        case .universal:
            c.scheme = "https"; c.host = host; c.path = "/s/\(kind.rawValue)"
        case .app:
            c.scheme = scheme; c.host = kind.rawValue
        }
        // base64url is fragment-safe, so set it verbatim (no percent-encoding pass).
        c.percentEncodedFragment = payload
        return c.url!
    }

    public static func link(for pick: SharedPick, style: Style = .universal) -> URL { url(.pick, payload: LinkCodec.encode(pick), style: style) }
    public static func link(for invite: FriendInvite, style: Style = .universal) -> URL { url(.invite, payload: LinkCodec.encode(invite), style: style) }
    public static func link(for mix: SharedMix, style: Style = .universal) -> URL { url(.mix, payload: LinkCodec.encode(mix), style: style) }

    /// Which share kind a URL points at, and its payload — without decoding it.
    public static func locate(_ url: URL) -> (kind: LinkCodec.Kind, payload: String)? {
        let scheme = url.scheme?.lowercased()
        let host = url.host?.lowercased()
        let parts = url.pathComponents.filter { $0 != "/" }
        var kindCode: String?
        if scheme == Self.scheme {
            // spotifriend://p#…  (also tolerate spotifriend://s/p#… and spotifriend:///p#…)
            if let host, LinkCodec.Kind(rawValue: host) != nil { kindCode = host }
            else if host == "s" { kindCode = parts.first }
            else if host == nil || host == "" { kindCode = parts.last }
        } else if scheme == "https" || scheme == "http", let host, webHosts.contains(host) {
            if parts.count == 2, parts[0] == "s" { kindCode = parts[1] }
        }
        guard let kindCode, let kind = LinkCodec.Kind(rawValue: kindCode.lowercased()) else { return nil }
        // Fragment first; `?d=` as a fallback for apps that strip fragments.
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let payload = comps?.percentEncodedFragment.flatMap { $0.isEmpty ? nil : $0 }
            ?? comps?.queryItems?.first(where: { $0.name == "d" })?.value
        guard let payload, !payload.isEmpty else { return nil }
        return (kind, payload)
    }

    /// Parses Spotifriend links (universal or app scheme) and raw Spotify / Apple Music links.
    public static func parse(_ url: URL) -> IncomingShare? {
        if let (kind, payload) = locate(url) {
            return try? LinkCodec.decode(kind, payload: payload)
        }
        if MusicLinks.isMusicLink(url) { return .musicLinks(url.absoluteString) }
        return nil
    }

    /// Finds Spotifriend and music links anywhere in free text (a pasted message, a shared note).
    public static func shares(in text: String) -> [IncomingShare] {
        var out: [IncomingShare] = []
        var musicURLs: [String] = []
        for url in MusicLinks.urls(in: text) {
            if let share = parse(url) {
                if case .musicLinks(let s) = share { musicURLs.append(s) }
                else if !out.contains(share) { out.append(share) }
            }
        }
        if !musicURLs.isEmpty { out.append(.musicLinks(musicURLs.joined(separator: "\n"))) }
        return out
    }
}

/// Recognises streaming-service links without touching the network.
public enum MusicLinks {
    public enum Service: Sendable, Equatable { case spotify, appleMusic, songLink }

    static let spotifyHosts: Set<String> = ["open.spotify.com", "play.spotify.com", "spotify.link", "spotify.app.link"]
    static let appleHosts: Set<String> = ["music.apple.com", "geo.music.apple.com", "itunes.apple.com", "embed.music.apple.com"]
    static let songLinkHosts: Set<String> = ["song.link", "album.link", "odesli.co", "pods.link"]
    static let spotifyKinds: Set<String> = ["track", "album", "artist", "playlist"]

    public static func service(of url: URL) -> Service? {
        if url.scheme?.lowercased() == "spotify" {
            // spotify:track:ID
            let parts = url.absoluteString.split(separator: ":")
            return parts.count >= 3 && spotifyKinds.contains(String(parts[1])) ? .spotify : nil
        }
        guard let host = url.host?.lowercased(), url.scheme?.lowercased().hasPrefix("http") == true else { return nil }
        if spotifyHosts.contains(host) {
            if host != "open.spotify.com" && host != "play.spotify.com" { return url.path.count > 1 ? .spotify : nil }
            return spotifyReference(url) != nil ? .spotify : nil
        }
        if appleHosts.contains(host) { return appleReference(url) != nil ? .appleMusic : nil }
        if songLinkHosts.contains(host) { return url.path.count > 1 ? .songLink : nil }
        return nil
    }

    public static func isMusicLink(_ url: URL) -> Bool { service(of: url) != nil }

    /// `open.spotify.com/(intl-xx/)track/ID` or `spotify:track:ID` → (kind, ID).
    public static func spotifyReference(_ url: URL) -> (kind: ItemKind, id: String)? {
        var parts: [String]
        if url.scheme?.lowercased() == "spotify" {
            parts = url.absoluteString.split(separator: ":").dropFirst().map(String.init)
        } else {
            parts = url.pathComponents.filter { $0 != "/" }
            if parts.first?.hasPrefix("intl-") == true { parts.removeFirst() }
            if parts.first == "embed" { parts.removeFirst() }
        }
        guard parts.count >= 2, spotifyKinds.contains(parts[0]), let kind = ItemKind(rawValue: parts[0]) else { return nil }
        let id = parts[1]
        guard id.count >= 10, id.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return (kind, id)
    }

    /// `music.apple.com/us/album/name/123?i=456` → (.track, "456"); `/song/name/456`; `/album/…/123`; `/artist/…/789`.
    public static func appleReference(_ url: URL) -> (kind: ItemKind, id: String, storefront: String?)? {
        let parts = url.pathComponents.filter { $0 != "/" }
        let storefront = parts.first.flatMap { $0.count == 2 ? $0 : nil }
        let rest = storefront == nil ? parts : Array(parts.dropFirst())
        guard let type = rest.first else { return nil }
        let numericID = rest.reversed().first { $0.allSatisfy(\.isNumber) && !$0.isEmpty }
            ?? rest.last.flatMap { last -> String? in
                // itunes.apple.com/us/album/name/id123456
                last.hasPrefix("id") && last.dropFirst(2).allSatisfy(\.isNumber) ? String(last.dropFirst(2)) : nil
            }
        let trackID = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "i" }?.value
        switch type {
        case "album":
            if let trackID, trackID.allSatisfy(\.isNumber) { return (.track, trackID, storefront) }
            return numericID.map { (.album, $0, storefront) }
        case "song": return numericID.map { (.track, $0, storefront) }
        case "artist": return numericID.map { (.artist, $0, storefront) }
        case "playlist":
            // Playlist IDs look like pl.u-abc…
            return rest.last.flatMap { $0.hasPrefix("pl.") ? (.playlist, $0, storefront) : nil }
        default: return nil
        }
    }

    /// Every URL in a block of text (http(s), spotify:, spotifriend:), in order, de-duplicated.
    public static func urls(in text: String) -> [URL] {
        var found: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL) {
            if seen.insert(url.absoluteString).inserted { found.append(url) }
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let ns = text as NSString
            for m in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                if let url = m.url, url.scheme?.hasPrefix("http") == true { add(url) }
            }
        }
        // Custom schemes that NSDataDetector skips.
        for token in text.split(whereSeparator: { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" }) {
            let t = String(token)
            if t.hasPrefix("spotify:") || t.hasPrefix("spotifriend://"), let url = URL(string: t) { add(url) }
        }
        return found
    }
}
