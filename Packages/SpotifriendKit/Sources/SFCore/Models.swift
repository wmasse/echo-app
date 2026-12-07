import Foundation

// MARK: - Services

/// A streaming service a person can connect. Every feature works with either one.
public enum MusicService: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case spotify, appleMusic
    public var id: String { rawValue }
    public var displayName: String { self == .spotify ? "Spotify" : "Apple Music" }
}

// MARK: - Music

public enum ItemKind: String, Codable, CaseIterable, Hashable, Sendable {
    case track, album, artist, playlist

    public var label: String {
        switch self {
        case .track: "Song"
        case .album: "Album"
        case .artist: "Artist"
        case .playlist: "Playlist"
        }
    }

    public var pluralLabel: String {
        switch self {
        case .track: "Songs"
        case .album: "Albums"
        case .artist: "Artists"
        case .playlist: "Playlists"
        }
    }

    public var symbol: String {
        switch self {
        case .track: "music.note"
        case .album: "square.stack"
        case .artist: "music.mic"
        case .playlist: "music.note.list"
        }
    }
}

/// A song, album, artist or playlist, independent of streaming service.
/// It carries whatever IDs we know (Spotify, Apple Music, ISRC) so it can be played,
/// shared or matched on either service. Stored as a snapshot so the library works offline.
public struct MusicItem: Codable, Hashable, Identifiable, Sendable {
    public var kind: ItemKind
    public var name: String
    public var artistNames: [String]
    public var albumName: String?
    public var artworkURL: URL?
    public var durationMs: Int?
    public var releaseYear: String?
    /// International Standard Recording Code: the most reliable cross-service key for songs.
    public var isrc: String?
    public var spotifyID: String?
    public var appleMusicID: String?
    /// A ~30 second preview anyone can hear without signing in (usually from Apple's catalog).
    public var previewURL: URL?
    /// Hex like "#3A2F5B" sampled from the artwork, if known. Drives adaptive tinting.
    public var artworkColorHex: String?

    public init(
        kind: ItemKind, name: String, artistNames: [String], albumName: String? = nil,
        artworkURL: URL? = nil, durationMs: Int? = nil, releaseYear: String? = nil,
        isrc: String? = nil, spotifyID: String? = nil, appleMusicID: String? = nil,
        previewURL: URL? = nil, artworkColorHex: String? = nil
    ) {
        self.kind = kind; self.name = name; self.artistNames = artistNames
        self.albumName = albumName; self.artworkURL = artworkURL; self.durationMs = durationMs
        self.releaseYear = releaseYear; self.isrc = isrc; self.spotifyID = spotifyID
        self.appleMusicID = appleMusicID; self.previewURL = previewURL
        self.artworkColorHex = artworkColorHex
    }

    /// Stable identity used for de-duplication across services.
    /// Prefers ISRC, then a service ID, then a normalized name+artist key.
    public var id: String {
        if kind == .track, let isrc, !isrc.isEmpty { return "isrc:\(isrc.uppercased())" }
        if let spotifyID { return "spotify:\(kind.rawValue):\(spotifyID)" }
        if let appleMusicID { return "apple:\(kind.rawValue):\(appleMusicID)" }
        return "name:\(kind.rawValue):\(TrackIdentity.key(name: name, artist: artistLine))"
    }

    /// Two snapshots describe the same thing (same ISRC, same service ID, or same name+artist).
    public func isSameItem(as other: MusicItem) -> Bool {
        guard kind == other.kind else { return false }
        if let a = isrc, let b = other.isrc, a.caseInsensitiveCompare(b) == .orderedSame { return true }
        if let a = spotifyID, a == other.spotifyID { return true }
        if let a = appleMusicID, a == other.appleMusicID { return true }
        return TrackIdentity.key(name: name, artist: artistLine)
            == TrackIdentity.key(name: other.name, artist: other.artistLine)
    }

    /// Fills in fields this snapshot is missing from another snapshot of the same item.
    public mutating func merge(_ other: MusicItem) {
        isrc = isrc ?? other.isrc
        spotifyID = spotifyID ?? other.spotifyID
        appleMusicID = appleMusicID ?? other.appleMusicID
        previewURL = previewURL ?? other.previewURL
        artworkURL = artworkURL ?? other.artworkURL
        albumName = albumName ?? other.albumName
        durationMs = durationMs ?? other.durationMs
        releaseYear = releaseYear ?? other.releaseYear
        artworkColorHex = artworkColorHex ?? other.artworkColorHex
    }

    public var artistLine: String { artistNames.joined(separator: ", ") }
    public var primaryArtist: String { artistNames.first ?? "" }

    public var subtitle: String {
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

    public var durationText: String? {
        guard let ms = durationMs else { return nil }
        let seconds = ms / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    public func serviceID(_ service: MusicService) -> String? {
        service == .spotify ? spotifyID : appleMusicID
    }

    public var spotifyURI: String? { spotifyID.map { "spotify:\(kind.rawValue):\($0)" } }
    public var spotifyWebURL: URL? { spotifyID.flatMap { URL(string: "https://open.spotify.com/\(kind.rawValue)/\($0)") } }
}

/// Normalizes song titles and artists so "Song (Remastered 2011)" by "A, B" matches "Song" by "A".
/// Swift port of Echo's lib/track-identity.ts.
public enum TrackIdentity {
    private static let qualifier = try! NSRegularExpression(
        pattern: #"\b(?:feat(?:uring)?|live|acoustic|remix|mix|edit|version|remaster(?:ed)?|instrumental|karaoke|demo|radio|extended|club|mono|stereo|session)\b"#,
        options: [.caseInsensitive])
    private static let annotation = try! NSRegularExpression(pattern: #"\(([^)]*)\)|\[([^\]]*)\]"#)
    private static let suffix = try! NSRegularExpression(
        pattern: #"\s*[-–—:]\s*(?:\d{4}\s+)?(?:live|acoustic|remix|mix|edit|version|remaster(?:ed)?|instrumental|karaoke|demo|radio|extended|club|mono|stereo|session)\b.*$"#,
        options: [.caseInsensitive])

    public static func normalizeText(_ value: String) -> String {
        let folded = value.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .init(identifier: "en_US"))
            .replacingOccurrences(of: "&", with: "and")
        let mapped = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? Character($0) : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    public static func normalizeTitle(_ value: String) -> String {
        var text = value
        let ns = text as NSString
        var pieces: [(NSRange, String)] = []
        for m in annotation.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let a = ns.substring(with: m.range)
            if qualifier.firstMatch(in: a, range: NSRange(location: 0, length: (a as NSString).length)) != nil {
                pieces.append((m.range, " "))
            }
        }
        for (range, replacement) in pieces.reversed() {
            text = (text as NSString).replacingCharacters(in: range, with: replacement)
        }
        text = suffix.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
        return normalizeText(text)
    }

    public static func key(name: String, artist: String) -> String {
        let primary = artist.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? artist
        return "\(normalizeText(primary))::\(normalizeTitle(name))"
    }
}

// MARK: - Reactions

public enum Reaction: String, Codable, CaseIterable, Hashable, Sendable {
    case unheard, heard, loved, notForMe

    public var label: String {
        switch self {
        case .unheard: "Haven't heard yet"
        case .heard: "Heard it"
        case .loved: "Loved it"
        case .notForMe: "Not for me"
        }
    }

    public var shortLabel: String {
        switch self {
        case .unheard: "New"
        case .heard: "Heard"
        case .loved: "Loved"
        case .notForMe: "Not for me"
        }
    }

    public var symbol: String {
        switch self {
        case .unheard: "circle.dashed"
        case .heard: "checkmark.circle.fill"
        case .loved: "heart.fill"
        case .notForMe: "hand.thumbsdown.fill"
        }
    }
}

// MARK: - People

/// Someone whose taste you track. May be linked to a real Spotifriend user (`remoteHandle`)
/// once they accept your invite, which unlocks their listening, shared loves and two-way sends.
public struct Friend: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var emoji: String
    public var colorIndex: Int
    public var notes: String
    public var createdAt: Date
    public var isPinned: Bool
    /// JPEG/PNG avatar (e.g. picked from Contacts). Small: resized to ≤256px before storing.
    public var avatarData: Data?
    /// CNContact identifier, if this friend was picked from Contacts.
    public var contactIdentifier: String?
    /// The friend's Spotifriend handle once linked through an invite.
    public var remoteHandle: String?
    /// Which service they listen on, if known (for sending them links that open in their app).
    public var preferredService: MusicService?
    /// Words that describe their taste ("shoegaze", "90s R&B"). Some typed, some derived.
    public var tasteTags: [String]
    /// "Put on by Maya" playlists we keep in sync, per service.
    public var playlistIDs: [MusicService: String]
    public var playlistSyncedAt: Date?

    public init(
        id: UUID = UUID(), name: String, emoji: String = "", colorIndex: Int = 0, notes: String = "",
        createdAt: Date = Date(), isPinned: Bool = false, avatarData: Data? = nil,
        contactIdentifier: String? = nil, remoteHandle: String? = nil, preferredService: MusicService? = nil,
        tasteTags: [String] = [], playlistIDs: [MusicService: String] = [:], playlistSyncedAt: Date? = nil
    ) {
        self.id = id; self.name = name; self.emoji = emoji; self.colorIndex = colorIndex
        self.notes = notes; self.createdAt = createdAt; self.isPinned = isPinned
        self.avatarData = avatarData; self.contactIdentifier = contactIdentifier
        self.remoteHandle = remoteHandle; self.preferredService = preferredService
        self.tasteTags = tasteTags; self.playlistIDs = playlistIDs; self.playlistSyncedAt = playlistSyncedAt
    }

    public var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map { String($0) }.joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    public var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
    public var isLinked: Bool { remoteHandle != nil }
}

// MARK: - Picks

/// How a pick got into your library.
public enum PickSource: String, Codable, Hashable, Sendable {
    case manual, pastedLink, nowPlaying, recentlyPlayed, sharedToYou, shareExtension, imported, dragAndDrop
}

/// One thing a friend (or a few friends) put you on to.
public struct Pick: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var item: MusicItem
    /// Everyone who recommended this. The first is who told you first.
    public var friendIDs: [UUID]
    public var note: String
    public var addedAt: Date
    public var reaction: Reaction
    public var reactedAt: Date?
    /// Optional 1–5 rating (half steps allowed: 0.5 increments). nil = not rated.
    public var rating: Double?
    public var source: PickSource
    /// The friend's own words when they sent it ("you NEED the bridge at 2:10").
    public var theirNote: String?
    /// How many times you've played it since it was added, as far as we can tell.
    public var playCount: Int

    public init(
        id: UUID = UUID(), item: MusicItem, friendIDs: [UUID], note: String = "", addedAt: Date = Date(),
        reaction: Reaction = .unheard, reactedAt: Date? = nil, rating: Double? = nil,
        source: PickSource = .manual, theirNote: String? = nil, playCount: Int = 0
    ) {
        self.id = id; self.item = item; self.friendIDs = friendIDs; self.note = note
        self.addedAt = addedAt; self.reaction = reaction; self.reactedAt = reactedAt
        self.rating = rating; self.source = source; self.theirNote = theirNote; self.playCount = playCount
    }
}

// MARK: - Things you sent

/// Something you sent a friend (so their profile shows both directions).
public struct SentPick: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var item: MusicItem
    public var friendIDs: [UUID]
    public var note: String
    public var sentAt: Date
    /// Their reaction, once a linked friend reacts.
    public var theirReaction: Reaction?

    public init(id: UUID = UUID(), item: MusicItem, friendIDs: [UUID], note: String = "", sentAt: Date = Date(), theirReaction: Reaction? = nil) {
        self.id = id; self.item = item; self.friendIDs = friendIDs; self.note = note
        self.sentAt = sentAt; self.theirReaction = theirReaction
    }
}

// MARK: - Friend activity (linked friends)

/// What a linked friend has been up to: listening, loving, adding to their own library.
public struct FriendActivity: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable { case listening, loved, topTrack, topArtist, sentYou, reacted }
    public var id: UUID
    public var friendID: UUID
    public var kind: Kind
    public var item: MusicItem
    public var date: Date
    public var detail: String?

    public init(id: UUID = UUID(), friendID: UUID, kind: Kind, item: MusicItem, date: Date = Date(), detail: String? = nil) {
        self.id = id; self.friendID = friendID; self.kind = kind; self.item = item; self.date = date; self.detail = detail
    }
}

// MARK: - Mixes (Echo)

public enum MixTrackSource: String, Codable, Hashable, Sendable {
    /// From your own library (liked songs / Apple Music library).
    case library
    /// New to you, found by the Echo engine.
    case discovery
    /// One of a friend's picks.
    case friendPick
    /// A seed you chose.
    case seed
}

public struct MixTrack: Identifiable, Codable, Hashable, Sendable {
    public var item: MusicItem
    public var source: MixTrackSource
    /// 1–100, relative to the strongest track in the mix.
    public var echoScore: Int
    /// How many seeds pointed at this track.
    public var matchedSeeds: Int
    /// Which friend this came from, for `.friendPick` (and blends).
    public var friendID: UUID?
    public var id: String { item.id }

    public init(item: MusicItem, source: MixTrackSource, echoScore: Int, matchedSeeds: Int = 1, friendID: UUID? = nil) {
        self.item = item; self.source = source; self.echoScore = echoScore; self.matchedSeeds = matchedSeeds; self.friendID = friendID
    }
}

/// How a mix is built. Mirrors the Echo web app's knobs.
public struct MixSettings: Codable, Hashable, Sendable {
    public var size: Int = 25                // 5…50
    public var libraryPercent: Int = 60      // share from your library vs discovery
    public var includeDiscovery = true
    public var includeSeeds = true
    public var maxSongsPerArtist = 3
    /// Pull in your friends' picks as candidates (weighted by how much you love their taste).
    public var includeFriendPicks = true
    public init() {}
}

/// What a mix is for.
public enum MixPurpose: Codable, Hashable, Sendable {
    /// Plain Echo: seeds you chose.
    case seeds
    /// A mix made FOR a friend, from what they like (their picks + linked listening).
    case forFriend(UUID)
    /// A mix built FROM a friend's picks to you ("Maya radio").
    case fromFriend(UUID)
    /// A blend of you and one or more friends.
    case blend([UUID])
}

public struct Mix: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var purpose: MixPurpose
    public var seeds: [MusicItem]
    public var tracks: [MixTrack]
    public var settings: MixSettings
    public var createdAt: Date
    public var updatedAt: Date
    /// Playlists this mix was saved as, per service.
    public var playlistIDs: [MusicService: String]
    /// Blend-style compatibility between the people involved, 0–100, if computed.
    public var tasteMatch: Int?
    /// For blends: "the song that brings you together".
    public var bridgeSong: MusicItem?
    public var note: String

    public init(
        id: UUID = UUID(), title: String, purpose: MixPurpose = .seeds, seeds: [MusicItem] = [],
        tracks: [MixTrack] = [], settings: MixSettings = MixSettings(), createdAt: Date = Date(),
        updatedAt: Date = Date(), playlistIDs: [MusicService: String] = [:], tasteMatch: Int? = nil,
        bridgeSong: MusicItem? = nil, note: String = ""
    ) {
        self.bridgeSong = bridgeSong
        self.id = id; self.title = title; self.purpose = purpose; self.seeds = seeds; self.tracks = tracks
        self.settings = settings; self.createdAt = createdAt; self.updatedAt = updatedAt
        self.playlistIDs = playlistIDs; self.tasteMatch = tasteMatch; self.note = note
    }
}

// MARK: - You

public struct UserProfile: Codable, Hashable, Sendable {
    public var displayName: String = ""
    /// Public handle once you've set up sharing (e.g. "winston").
    public var handle: String?
    public var preferredService: MusicService?
    public var emoji: String = ""
    public var colorIndex: Int = 7
    public var onboardingCompleted = false
    public init() {}
}

// MARK: - File format

public struct LibraryFile: Codable, Sendable {
    public static let currentVersion = 2
    public var version: Int = LibraryFile.currentVersion
    public var profile = UserProfile()
    public var friends: [Friend] = []
    public var picks: [Pick] = []
    public var sent: [SentPick] = []
    public var activity: [FriendActivity] = []
    public var mixes: [Mix] = []
    public var upNextPlaylistIDs: [MusicService: String] = [:]
    public init() {}
}
