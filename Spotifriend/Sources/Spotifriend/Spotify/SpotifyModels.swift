import Foundation

// Raw Spotify Web API shapes (only the fields Spotifriend uses).
// Fields Spotify removed for Development Mode apps in Feb 2026 (popularity, followers,
// available_markets, …) are deliberately not read.

struct SPImage: Decodable {
    let url: String
    let width: Int?
    let height: Int?
}

extension Array where Element == SPImage {
    /// The smallest image that's still at least ~250px, or the biggest one available.
    var bestURL: URL? {
        let sorted = self.sorted { ($0.width ?? 0) > ($1.width ?? 0) }
        let pick = sorted.last(where: { ($0.width ?? 0) >= 250 }) ?? sorted.first
        return pick.flatMap { URL(string: $0.url) }
    }
}

/// Decodes an element if it can, or nil if it's null or malformed, instead of failing the whole response.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

struct SPArtistRef: Decodable {
    let id: String?
    let name: String
}

struct SPAlbum: Decodable {
    let id: String?
    let name: String
    let images: [SPImage]?
    let artists: [SPArtistRef]?
    let release_date: String?
}

struct SPTrack: Decodable {
    let id: String?
    let name: String
    let type: String?
    let artists: [SPArtistRef]?
    let album: SPAlbum?
    let duration_ms: Int?
}

struct SPArtist: Decodable {
    let id: String
    let name: String
    let images: [SPImage]?
}

struct SPOwner: Decodable {
    let display_name: String?
}

struct SPPlaylist: Decodable {
    let id: String
    let name: String
    let images: [SPImage]?
    let owner: SPOwner?
}

struct SPPage<T: Decodable>: Decodable {
    let items: [Lossy<T>]?
    var values: [T] { (items ?? []).compactMap(\.value) }
}

struct SPSearchResponse: Decodable {
    let tracks: SPPage<SPTrack>?
    let albums: SPPage<SPAlbum>?
    let artists: SPPage<SPArtist>?
}

struct SPCurrentlyPlaying: Decodable {
    let is_playing: Bool?
    let progress_ms: Int?
    let currently_playing_type: String?
    let item: Lossy<SPTrack>?
}

struct SPPlayHistory: Decodable {
    let track: SPTrack
    let played_at: String
}

struct SPRecentlyPlayed: Decodable {
    let items: [Lossy<SPPlayHistory>]
}

struct SPUser: Decodable {
    let id: String
    let display_name: String?
    let images: [SPImage]?
}

struct SPDevice: Decodable {
    let id: String?
    let name: String
    let is_active: Bool?
    let is_restricted: Bool?
}

struct SPDevices: Decodable {
    let devices: [SPDevice]
}

struct SPTokenResponse: Decodable {
    let access_token: String
    let expires_in: Int
    let refresh_token: String?
    let scope: String?
}

struct SPAPIError: Decodable {
    struct Body: Decodable {
        let status: Int?
        let message: String?
        let reason: String?
    }
    let error: Body
}

struct SPAuthError: Decodable {
    let error: String
    let error_description: String?
}

// MARK: - Conversion to app models

extension SPTrack {
    var musicItem: MusicItem? {
        guard let id, type == nil || type == "track" else { return nil }
        return MusicItem(
            kind: .track, spotifyID: id, name: name,
            artistNames: (artists ?? []).map(\.name),
            albumName: album?.name,
            imageURL: album?.images?.bestURL,
            durationMs: duration_ms,
            releaseYear: album?.release_date.map { String($0.prefix(4)) }
        )
    }
}

extension SPAlbum {
    var musicItem: MusicItem? {
        guard let id else { return nil }
        return MusicItem(
            kind: .album, spotifyID: id, name: name,
            artistNames: (artists ?? []).map(\.name),
            imageURL: images?.bestURL,
            releaseYear: release_date.map { String($0.prefix(4)) }
        )
    }
}

extension SPArtist {
    var musicItem: MusicItem {
        MusicItem(kind: .artist, spotifyID: id, name: name, artistNames: [name], imageURL: images?.bestURL)
    }
}

extension SPPlaylist {
    var musicItem: MusicItem {
        MusicItem(
            kind: .playlist, spotifyID: id, name: name,
            artistNames: owner?.display_name.map { [$0] } ?? [],
            imageURL: images?.bestURL
        )
    }
}
