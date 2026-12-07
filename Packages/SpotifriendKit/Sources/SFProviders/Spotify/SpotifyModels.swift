import Foundation
import SFCore

// Raw Spotify Web API shapes (only the fields we use). Fields Spotify removed for Development Mode apps
// in Feb 2026 (popularity, followers, available_markets, …) are deliberately not read, and every list
// element decodes lossily so one odd item never fails a whole response.

struct SPImage: Decodable {
    let url: String
    let width: Int?
    let height: Int?
}

extension Array where Element == SPImage {
    /// The largest image up to ~640px (Spotify serves 640/300/64), else the biggest available.
    var bestURL: URL? {
        let sorted = self.sorted { ($0.width ?? 0) > ($1.width ?? 0) }
        let pick = sorted.first(where: { ($0.width ?? 0) <= 700 }) ?? sorted.first
        return pick.flatMap { URL(string: $0.url) }
    }
}

struct SPArtistRef: Decodable {
    let id: String?
    let name: String
}

struct SPExternalIDs: Decodable {
    let isrc: String?
    let upc: String?
}

struct SPAlbum: Decodable {
    let id: String?
    let name: String
    let images: [SPImage]?
    let artists: [SPArtistRef]?
    let release_date: String?
    let album_type: String?
    let external_ids: SPExternalIDs?
}

struct SPTrack: Decodable {
    let id: String?
    let name: String
    let type: String?
    let artists: [SPArtistRef]?
    let album: SPAlbum?
    let duration_ms: Int?
    let external_ids: SPExternalIDs?
    let preview_url: String?
    let is_local: Bool?
}

struct SPArtist: Decodable {
    let id: String
    let name: String
    let images: [SPImage]?
}

struct SPOwner: Decodable {
    let id: String?
    let display_name: String?
}

struct SPPlaylist: Decodable {
    let id: String
    let name: String
    let images: [SPImage]?
    let owner: SPOwner?
    let external_urls: [String: String]?
}

struct SPPage<T: Decodable>: Decodable {
    let items: [Lossy<T>]?
    let next: String?
    let total: Int?
    var values: [T] { (items ?? []).compactMap(\.value) }
}

struct SPSearchResponse: Decodable {
    let tracks: SPPage<SPTrack>?
    let albums: SPPage<SPAlbum>?
    let artists: SPPage<SPArtist>?
    let playlists: SPPage<SPPlaylist>?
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

struct SPSavedTrack: Decodable {
    let added_at: String?
    let track: SPTrack?
}

struct SPUser: Decodable {
    let id: String
    let display_name: String?
    let images: [SPImage]?
    let product: String?
}

struct SPDevice: Decodable {
    let id: String?
    let name: String
    let type: String?
    let is_active: Bool?
    let is_restricted: Bool?
}

struct SPDevices: Decodable {
    let devices: [Lossy<SPDevice>]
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
        guard let id, type == nil || type == "track", is_local != true else { return nil }
        return MusicItem(
            kind: .track, name: name,
            artistNames: (artists ?? []).map(\.name),
            albumName: album?.name,
            artworkURL: album?.images?.bestURL,
            durationMs: duration_ms,
            releaseYear: album?.release_date.map { String($0.prefix(4)) },
            isrc: external_ids?.isrc?.uppercased(),
            spotifyID: id,
            previewURL: preview_url.flatMap(URL.init(string:))
        )
    }
}

extension SPAlbum {
    var musicItem: MusicItem? {
        guard let id else { return nil }
        return MusicItem(
            kind: .album, name: name,
            artistNames: (artists ?? []).map(\.name),
            artworkURL: images?.bestURL,
            releaseYear: release_date.map { String($0.prefix(4)) },
            spotifyID: id
        )
    }
}

extension SPArtist {
    var musicItem: MusicItem {
        MusicItem(kind: .artist, name: name, artistNames: [name], artworkURL: images?.bestURL, spotifyID: id)
    }
}

extension SPPlaylist {
    var musicItem: MusicItem {
        MusicItem(
            kind: .playlist, name: name,
            artistNames: owner?.display_name.map { [$0] } ?? [],
            artworkURL: images?.bestURL,
            spotifyID: id
        )
    }
}

extension SPSearchResponse {
    var results: SearchResults {
        SearchResults(
            tracks: tracks?.values.compactMap(\.musicItem) ?? [],
            albums: albums?.values.compactMap(\.musicItem) ?? [],
            artists: artists?.values.map(\.musicItem) ?? [],
            playlists: playlists?.values.map(\.musicItem) ?? []
        )
    }
}
