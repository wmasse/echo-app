import Foundation
import SwiftUI

// MARK: - Music

/// The kinds of Spotify things a friend can put you on to.
enum ItemKind: String, Codable, CaseIterable, Hashable {
    case track, album, artist, playlist

    var label: String {
        switch self {
        case .track: "Song"
        case .album: "Album"
        case .artist: "Artist"
        case .playlist: "Playlist"
        }
    }

    var pluralLabel: String {
        switch self {
        case .track: "Songs"
        case .album: "Albums"
        case .artist: "Artists"
        case .playlist: "Playlists"
        }
    }

    var symbol: String {
        switch self {
        case .track: "music.note"
        case .album: "square.stack"
        case .artist: "music.mic"
        case .playlist: "music.note.list"
        }
    }
}

/// A snapshot of a Spotify item, stored locally so the library works offline.
struct MusicItem: Codable, Hashable, Identifiable {
    var kind: ItemKind
    var spotifyID: String
    var name: String
    var artistNames: [String]
    var albumName: String?
    var imageURL: URL?
    var durationMs: Int?
    var releaseYear: String?

    var id: String { uri }
    var uri: String { "spotify:\(kind.rawValue):\(spotifyID)" }
    var webURL: URL { URL(string: "https://open.spotify.com/\(kind.rawValue)/\(spotifyID)")! }

    var artistLine: String { artistNames.joined(separator: ", ") }

    var subtitle: String {
        switch kind {
        case .track:
            return [artistLine, albumName].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        case .album:
            return [artistLine, releaseYear].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
        case .artist:
            return "Artist"
        case .playlist:
            return artistNames.isEmpty ? "Playlist" : "Playlist · \(artistLine)"
        }
    }

    var durationText: String? {
        guard let ms = durationMs else { return nil }
        let seconds = ms / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Reactions

/// How a recommendation landed with you.
enum Reaction: String, Codable, CaseIterable, Hashable {
    case unheard, heard, loved, notForMe

    var label: String {
        switch self {
        case .unheard: "Haven't heard yet"
        case .heard: "Heard it"
        case .loved: "Loved it"
        case .notForMe: "Not for me"
        }
    }

    var shortLabel: String {
        switch self {
        case .unheard: "New"
        case .heard: "Heard"
        case .loved: "Loved"
        case .notForMe: "Not for me"
        }
    }

    var symbol: String {
        switch self {
        case .unheard: "circle.dashed"
        case .heard: "checkmark.circle.fill"
        case .loved: "star.circle.fill"
        case .notForMe: "hand.thumbsdown.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .unheard: .secondary
        case .heard: .blue
        case .loved: .orange
        case .notForMe: .gray
        }
    }
}

// MARK: - People

struct Person: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var emoji: String = ""
    var colorIndex: Int = 0
    var notes: String = ""
    var createdAt: Date = Date()
    /// The Spotify playlist Spotifriend keeps in sync with this person's songs.
    var playlistID: String?
    var playlistSyncedAt: Date?

    var color: Color { PersonPalette.color(colorIndex) }

    var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map { String($0) }.joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
}

enum PersonPalette {
    static let colors: [Color] = [
        .pink, .orange, .yellow, .green, .mint, .teal,
        .cyan, .blue, .indigo, .purple, .red, .brown,
    ]

    static func color(_ index: Int) -> Color {
        colors[((index % colors.count) + colors.count) % colors.count]
    }
}

// MARK: - Recommendations

/// One thing someone (or a few people) put you on to.
struct Recommendation: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var item: MusicItem
    /// Everyone who recommended this. The first person is who told you first.
    var personIDs: [UUID]
    var note: String = ""
    var addedAt: Date = Date()
    var reaction: Reaction = .unheard
    var reactedAt: Date?
}

// MARK: - File format

struct LibraryFile: Codable {
    var version: Int = 1
    var people: [Person] = []
    var recommendations: [Recommendation] = []
    var upNextPlaylistID: String?
}
