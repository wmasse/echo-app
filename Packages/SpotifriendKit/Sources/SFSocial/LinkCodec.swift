import Foundation
import Compression
import SFCore

// MARK: - Wire format
//
// Every share link carries its whole payload in the URL *fragment*, so it never reaches a server log
// (browsers and apps don't send the part after `#`):
//
//     https://myechosounds.com/s/p#<payload>     a pick        spotifriend://p#<payload>
//     https://myechosounds.com/s/i#<payload>     an invite     spotifriend://i#<payload>
//     https://myechosounds.com/s/m#<payload>     a mix         spotifriend://m#<payload>
//
// payload = <format char> + base64url(body), with no padding.
//   'A'  format 1, body is UTF-8 JSON
//   'B'  format 1, body is raw DEFLATE (RFC 1951, no zlib header) of that JSON
// The encoder picks whichever is shorter. Unknown format chars are rejected, so the wire format can grow
// (new letters) without old apps misreading new links. The JSON uses one- or two-letter keys
// (see `Wire*` below); the web landing page (vibebox `lib/share-codec.ts`) decodes the same thing with
// `DecompressionStream("deflate-raw")`.
//
// Size discipline: artwork and preview URLs are dropped whenever they can be re-derived from a service ID
// (iTunes lookup / Spotify oEmbed), notes and names are capped, invites carry ≤ 5 favourites and mixes
// ≤ 50 songs with only the fields needed to find them again.

public enum LinkCodec {
    public enum Kind: String, CaseIterable, Sendable {
        case pick = "p", invite = "i", mix = "m"
    }

    public enum DecodeError: Error, Equatable {
        case empty, tooLarge, unknownFormat, badEncoding, badPayload
    }

    // Limits. Links up to a few KB survive iMessage, WhatsApp, Mail and QR codes comfortably.
    public static let maxMixItems = 50
    public static let maxInviteFavorites = 5
    public static let maxNoteLength = 500
    public static let maxNameLength = 80
    public static let maxTitleLength = 120
    /// Fragments longer than this are refused before decoding.
    public static let maxPayloadLength = 24_000
    /// Decompressed JSON larger than this is refused (zip-bomb guard).
    static let maxJSONBytes = 256 * 1024

    // MARK: Public API

    public static func encode(_ pick: SharedPick) -> String { pack(WirePick(pick)) }
    public static func encode(_ invite: FriendInvite) -> String { pack(WireInvite(invite)) }
    public static func encode(_ mix: SharedMix) -> String { pack(WireMix(mix)) }

    public static func decodePick(_ payload: String) throws -> SharedPick { try unpack(WirePick.self, payload).model }
    public static func decodeInvite(_ payload: String) throws -> FriendInvite { try unpack(WireInvite.self, payload).model }
    public static func decodeMix(_ payload: String) throws -> SharedMix { try unpack(WireMix.self, payload).model }

    public static func decode(_ kind: Kind, payload: String) throws -> IncomingShare {
        switch kind {
        case .pick: .pick(try decodePick(payload))
        case .invite: .invite(try decodeInvite(payload))
        case .mix: .mix(try decodeMix(payload))
        }
    }

    // MARK: Packing

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }()

    static func pack<T: Encodable>(_ value: T) -> String {
        guard let json = try? encoder.encode(value) else { return "A" }
        let plain = "A" + Base64URL.encode(json)
        guard let deflated = Deflate.compress(json) else { return plain }
        let packed = "B" + Base64URL.encode(deflated)
        return packed.count < plain.count ? packed : plain
    }

    static func unpack<T: Decodable>(_ type: T.Type, _ payload: String) throws -> T {
        var payload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if payload.hasPrefix("#") { payload.removeFirst() }
        payload = payload.removingPercentEncoding ?? payload
        guard let format = payload.first else { throw DecodeError.empty }
        guard payload.count <= maxPayloadLength else { throw DecodeError.tooLarge }
        guard let body = Base64URL.decode(String(payload.dropFirst())) else { throw DecodeError.badEncoding }
        let json: Data
        switch format {
        case "A": json = body
        case "B":
            guard let inflated = Deflate.decompress(body, limit: maxJSONBytes) else { throw DecodeError.badEncoding }
            json = inflated
        default: throw DecodeError.unknownFormat
        }
        guard json.count <= maxJSONBytes else { throw DecodeError.tooLarge }
        do { return try JSONDecoder().decode(T.self, from: json) } catch { throw DecodeError.badPayload }
    }
}

// MARK: - Compact wire models

/// A `MusicItem` with short keys. `lite` drops the fields a mix doesn't need to find a song again.
struct WireItem: Codable, Equatable {
    var k: String?          // kind; omitted for tracks: a = album, r = artist, p = playlist
    var n: String           // name
    var a: [String]?        // artists
    var al: String?         // album
    var d: Int?             // duration, seconds
    var y: String?          // release year
    var i: String?          // ISRC
    var s: String?          // Spotify ID
    var m: String?          // Apple Music ID
    var c: String?          // artwork colour, hex without '#'
    var art: String?        // artwork URL, only when it can't be re-derived
    var pv: String?         // preview URL, only when it can't be re-derived

    init(_ item: MusicItem, lite: Bool = false) {
        k = Self.kindCode(item.kind)
        n = LinkCodec.clip(item.name, LinkCodec.maxTitleLength)
        a = item.artistNames.isEmpty ? nil : item.artistNames.prefix(4).map { LinkCodec.clip($0, LinkCodec.maxNameLength) }
        i = item.isrc
        s = item.spotifyID
        m = item.appleMusicID
        if !lite {
            al = item.albumName.map { LinkCodec.clip($0, LinkCodec.maxTitleLength) }
            d = item.durationMs.map { $0 / 1000 }
            y = item.releaseYear
            c = item.artworkColorHex.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
        }
        // Artwork comes back from the iTunes lookup (Apple ID) or Spotify oEmbed (Spotify ID).
        let canRederive = item.appleMusicID != nil || item.spotifyID != nil
        if !canRederive, !lite { art = item.artworkURL?.absoluteString }
        // Previews come from Apple's catalog: re-derivable from the Apple ID, or by ISRC / name search.
        if item.appleMusicID == nil, item.isrc == nil, !lite { pv = item.previewURL?.absoluteString }
    }

    var model: MusicItem {
        MusicItem(
            kind: Self.kind(k), name: n, artistNames: a ?? [], albumName: al,
            artworkURL: art.flatMap(URL.init(string:)), durationMs: d.map { $0 * 1000 }, releaseYear: y,
            isrc: i, spotifyID: s, appleMusicID: m, previewURL: pv.flatMap(URL.init(string:)),
            artworkColorHex: c.map { "#" + $0 }
        )
    }

    static func kindCode(_ kind: ItemKind) -> String? {
        switch kind {
        case .track: nil
        case .album: "a"
        case .artist: "r"
        case .playlist: "p"
        }
    }

    static func kind(_ code: String?) -> ItemKind {
        switch code {
        case "a": .album
        case "r": .artist
        case "p": .playlist
        default: .track
        }
    }
}

struct WirePick: Codable {
    var i: WireItem
    var f: String           // from name
    var h: String?          // from handle
    var e: String?          // from emoji
    var o: String?          // note
    var t: Int              // sent at, unix seconds

    init(_ p: SharedPick) {
        i = WireItem(p.item)
        f = LinkCodec.clip(p.fromName, LinkCodec.maxNameLength)
        h = p.fromHandle
        e = p.fromEmoji?.isEmpty == true ? nil : p.fromEmoji
        o = p.note.flatMap { $0.isEmpty ? nil : LinkCodec.clip($0, LinkCodec.maxNoteLength) }
        t = Int(p.sentAt.timeIntervalSince1970)
    }

    var model: SharedPick {
        SharedPick(item: i.model, fromName: f, fromHandle: h, fromEmoji: e, note: o,
                   sentAt: Date(timeIntervalSince1970: TimeInterval(t)))
    }
}

struct WireInvite: Codable {
    var n: String
    var h: String?
    var e: String?
    var c: Int?
    var s: String?          // "s" Spotify, "a" Apple Music
    var f: [WireItem]?

    init(_ v: FriendInvite) {
        n = LinkCodec.clip(v.name, LinkCodec.maxNameLength)
        h = v.handle
        e = v.emoji?.isEmpty == true ? nil : v.emoji
        c = v.colorIndex
        s = v.preferredService.map { $0 == .spotify ? "s" : "a" }
        let favs = v.favorites.prefix(LinkCodec.maxInviteFavorites).map { WireItem($0, lite: true) }
        f = favs.isEmpty ? nil : favs
    }

    var model: FriendInvite {
        FriendInvite(
            name: n, handle: h, emoji: e, colorIndex: c,
            preferredService: s == "s" ? .spotify : s == "a" ? .appleMusic : nil,
            favorites: (f ?? []).map(\.model)
        )
    }
}

struct WireMix: Codable {
    var t: String
    var f: String
    var h: String?
    var o: String?
    var i: [WireItem]

    init(_ v: SharedMix) {
        t = LinkCodec.clip(v.title, LinkCodec.maxTitleLength)
        f = LinkCodec.clip(v.fromName, LinkCodec.maxNameLength)
        h = v.fromHandle
        o = v.note.flatMap { $0.isEmpty ? nil : LinkCodec.clip($0, LinkCodec.maxNoteLength) }
        i = v.items.prefix(LinkCodec.maxMixItems).map { WireItem($0, lite: true) }
    }

    var model: SharedMix {
        SharedMix(title: t, fromName: f, fromHandle: h, items: i.map(\.model), note: o)
    }
}

extension LinkCodec {
    static func clip(_ s: String, _ max: Int) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count <= max ? t : String(t.prefix(max - 1)) + "…"
    }
}

// MARK: - base64url

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ string: String) -> Data? {
        var s = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        // Tolerate standard base64 too (some apps "fix" links).
        s = s.replacingOccurrences(of: "=", with: "")
        guard s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "/") }) else { return nil }
        let rem = s.count % 4
        if rem == 1 { return nil }
        if rem > 0 { s += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: s)
    }
}

// MARK: - Raw DEFLATE (Compression's ZLIB algorithm is RFC 1951 without the zlib header)

enum Deflate {
    static func compress(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        let capacity = data.count + 512
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_encode_buffer(
                    dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return nil }
        return out.prefix(written)
    }

    /// Returns nil if the output would exceed `limit` (or the input isn't valid DEFLATE).
    static func decompress(_ data: Data, limit: Int) -> Data? {
        guard !data.isEmpty else { return nil }
        // One spare byte: filling the whole buffer means "truncated", which we refuse.
        let capacity = limit + 1
        var out = Data(count: capacity)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(
                    dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                    src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0, written < capacity else { return nil }
        return out.prefix(written)
    }
}
