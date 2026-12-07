import SwiftUI
import SFCore
import SFDesign

// Non-visual helpers shared by the Mixes, Now Playing and Insights screens.

// MARK: - Purpose

/// The four kinds of mix, without their friend payloads. Drives the studio's purpose picker.
enum MixKind: String, CaseIterable, Identifiable, Hashable {
    case seeds, forFriend, fromFriend, blend
    var id: String { rawValue }

    var label: String {
        switch self {
        case .seeds: "For me"
        case .forFriend: "For a friend"
        case .fromFriend: "From a friend"
        case .blend: "Blend"
        }
    }

    /// One line under the picker that says what this kind of mix does.
    var explainer: String {
        switch self {
        case .seeds: "Start from a few songs. We find what sounds like them, in your library and beyond."
        case .forFriend: "Built from what they love, so it lands when you send it."
        case .fromFriend: "A radio of everything they put you on to, and what sounds like it."
        case .blend: "Where your taste and theirs overlap, with the song that brings you together."
        }
    }

    var needsFriends: Bool { self != .seeds }
    var allowsSeveralFriends: Bool { self == .blend }
}

extension MixPurpose {
    var kind: MixKind {
        switch self {
        case .seeds: .seeds
        case .forFriend: .forFriend
        case .fromFriend: .fromFriend
        case .blend: .blend
        }
    }

    var friendIDs: [UUID] {
        switch self {
        case .seeds: []
        case .forFriend(let id), .fromFriend(let id): [id]
        case .blend(let ids): ids
        }
    }

    init(kind: MixKind, friendIDs: [UUID]) {
        switch kind {
        case .seeds: self = .seeds
        case .forFriend: self = friendIDs.first.map { .forFriend($0) } ?? .seeds
        case .fromFriend: self = friendIDs.first.map { .fromFriend($0) } ?? .seeds
        case .blend: self = friendIDs.isEmpty ? .seeds : .blend(friendIDs)
        }
    }

    /// "For Maya", "Maya radio", "Maya × You", or "Echoes of Kyoto".
    func suggestedTitle(friends: [Friend], seeds: [MusicItem]) -> String {
        let names = friends.map(\.firstName)
        switch self {
        case .seeds:
            guard let first = seeds.first else { return "New mix" }
            return seeds.count == 1 ? "Echoes of \(first.name)" : "\(first.name) & more"
        case .forFriend: return names.first.map { "For \($0)" } ?? "For a friend"
        case .fromFriend: return names.first.map { "\($0) radio" } ?? "Friend radio"
        case .blend:
            let joined = names.count <= 2 ? names.joined(separator: " & ") : "\(names[0]) & \(names.count - 1) more"
            return joined.isEmpty ? "Blend" : "\(joined) × You"
        }
    }

    /// The quiet line under a mix title: "For Maya", "From Maya's picks", "You, Maya & Jordan".
    func line(friends: [Friend]) -> String {
        let names = friends.map(\.firstName)
        switch self {
        case .seeds: return "Your echo"
        case .forFriend: return "For \(names.first ?? "a friend")"
        case .fromFriend: return "From \(names.first ?? "a friend")’s picks"
        case .blend: return (["You"] + names).formatted(.list(type: .and))
        }
    }
}

/// How the mixes grid groups things.
enum MixGroup: String, CaseIterable, Identifiable {
    case forFriends = "For friends", blends = "Blends", radios = "Radios", yours = "Yours"
    var id: String { rawValue }

    init(_ purpose: MixPurpose) {
        switch purpose {
        case .seeds: self = .yours
        case .forFriend: self = .forFriends
        case .fromFriend: self = .radios
        case .blend: self = .blends
        }
    }
}

extension Mix {
    var durationText: String? {
        let ms = tracks.compactMap(\.item.durationMs).reduce(0, +)
        guard ms > 0 else { return nil }
        let minutes = ms / 60_000
        return minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
    }

    var countText: String { tracks.count == 1 ? "1 song" : "\(tracks.count) songs" }

    /// The colour the mix's page takes on: the bridge/first seed's art, else the first track's.
    var tint: Color {
        (seeds.first { $0.artworkColorHex != nil } ?? tracks.first { $0.item.artworkColorHex != nil }?.item)?.tint
            ?? Theme.accent.opacity(0.6)
    }

    /// Up to four distinct pieces of artwork for a mosaic cover.
    var coverItems: [MusicItem] {
        var seen = Set<URL>()
        var out: [MusicItem] = []
        for item in tracks.map(\.item) + seeds {
            guard let url = item.artworkURL, !seen.contains(url) else { continue }
            seen.insert(url); out.append(item)
            if out.count == 4 { break }
        }
        return out
    }

    /// A playable/sendable stand-in for the saved playlist, if it's been saved anywhere.
    var playlistItem: MusicItem? {
        guard !playlistIDs.isEmpty else { return nil }
        return MusicItem(kind: .playlist, name: title, artistNames: [],
                         artworkURL: coverItems.first?.artworkURL,
                         spotifyID: playlistIDs[.spotify], appleMusicID: playlistIDs[.appleMusic],
                         artworkColorHex: coverItems.first?.artworkColorHex)
    }
}

// MARK: - Building requests

/// Builds `EchoRequest`s from the store and the music hub, the same way everywhere
/// (the studio, regenerate, swap a track).
@MainActor
enum EchoRequestFactory {
    static func make(title: String, purpose: MixPurpose, seeds: [MusicItem], settings: MixSettings,
                     library: LibraryStore, music: MusicHub) async -> EchoRequest {
        let songs = (try? await music.librarySongs()) ?? []
        var profiles = [library.myTasteProfile(library: songs)]
        profiles += purpose.friendIDs.map { library.tasteProfile(for: $0) }
        let picks: [Pick]
        if settings.includeFriendPicks {
            picks = library.picks
        } else if case .fromFriend(let id) = purpose {
            picks = library.picks(from: id) // a friend's radio is made of their picks either way
        } else {
            picks = []
        }
        return EchoRequest(title: title, purpose: purpose, seeds: Array(seeds.prefix(5)), library: songs,
                           friendPicks: picks, tasteProfiles: profiles, settings: settings,
                           service: music.activeService)
    }

    static func make(for mix: Mix, library: LibraryStore, music: MusicHub) async -> EchoRequest {
        await make(title: mix.title, purpose: mix.purpose, seeds: mix.seeds, settings: mix.settings,
                   library: library, music: music)
    }

    /// Seeds to start a friend mix from when you haven't picked any: what they love most.
    static func suggestedSeeds(for purpose: MixPurpose, library: LibraryStore) -> [MusicItem] {
        var profiles = purpose.friendIDs.map { library.tasteProfile(for: $0) }
        if case .blend = purpose { profiles.append(library.myTasteProfile()) }
        var out: [MusicItem] = []
        for profile in profiles {
            let ranked = profile.items.filter { $0.kind == .track }
                .sorted { (profile.weights[$0.id] ?? 0) > (profile.weights[$1.id] ?? 0) }
            for item in ranked.prefix(purpose.kind == .blend ? 2 : 3) where !out.contains(where: { $0.isSameItem(as: item) }) {
                out.append(item)
            }
        }
        return Array(out.prefix(5))
    }
}

// MARK: - Blend math

extension EchoCenter {
    /// You against each friend; the overall score is the average, the bridge song comes from the closest match.
    @MainActor
    func blendMatch(friendIDs: [UUID], library: LibraryStore) -> TasteMatch? {
        guard !friendIDs.isEmpty else { return nil }
        let me = library.myTasteProfile()
        let matches = friendIDs.map { tasteMatch(me, library.tasteProfile(for: $0)) }
        guard let best = matches.max(by: { $0.score < $1.score }) else { return nil }
        let avg = matches.map(\.score).reduce(0, +) / matches.count
        return TasteMatch(score: avg, sharedArtists: Array(Set(matches.flatMap(\.sharedArtists))).sorted(),
                          sharedItems: matches.flatMap(\.sharedItems), bridgeSong: best.bridgeSong, summary: best.summary)
    }
}

// MARK: - Playing

extension MusicHub {
    /// Plays and reports problems through the router, so call sites stay one line.
    @MainActor
    func play(_ items: [MusicItem], router: AppRouter) {
        guard !items.isEmpty else { return }
        Haptics.tap()
        Task {
            do {
                let result = try await play(items)
                if case .playing(let device?) = result { router.show("Playing on \(device)", symbol: "play.circle.fill") }
                if result == .playingPreview { router.show("Playing a preview", symbol: "waveform") }
            } catch {
                router.show(error: error, title: "Couldn’t play that")
            }
        }
    }
}

extension Date {
    /// "3 days", "2 weeks", "4 months".
    var waitingText: String {
        let days = max(0, Calendar.current.dateComponents([.day], from: self, to: .now).day ?? 0)
        switch days {
        case 0: return "a few hours"
        case 1: return "1 day"
        case ..<14: return "\(days) days"
        case ..<60: return "\(days / 7) weeks"
        default: return "\(days / 30) months"
        }
    }
}
