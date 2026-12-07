import Foundation
import Observation

/// Everything you've saved: you, your friends, what they put you on to, what you sent them, and your mixes.
/// One human-readable JSON file, in the shared App Group container when available so the
/// share extension and widgets read the same data.
@MainActor
@Observable
public final class LibraryStore {
    public nonisolated static let appGroupID = "group.app.spotifriend"

    public private(set) var profile = UserProfile()
    public private(set) var friends: [Friend] = []
    public private(set) var picks: [Pick] = []
    public private(set) var sent: [SentPick] = []
    public private(set) var activity: [FriendActivity] = []
    public private(set) var mixes: [Mix] = []
    public private(set) var upNextPlaylistIDs: [MusicService: String] = [:]
    public private(set) var loadError: String?

    public let fileURL: URL?
    /// Called after every save (e.g. to reload widgets).
    @ObservationIgnored public var onChange: (() -> Void)?

    /// `fileURL: nil` keeps everything in memory (previews, tests).
    public init(fileURL: URL? = LibraryStore.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    public nonisolated static var defaultFileURL: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Spotifriend", isDirectory: true)
        return base.appendingPathComponent("library.json")
    }

    // MARK: Persistence

    public nonisolated static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    public nonisolated static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public func load() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            apply(try Self.decodeAnyVersion(Data(contentsOf: fileURL)))
        } catch {
            let backup = fileURL.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            loadError = "Couldn't read your library (\(error.localizedDescription)). A copy was saved to \(backup.lastPathComponent)."
        }
    }

    /// Reads the current format or the original Spotifriend v1 format.
    public nonisolated static func decodeAnyVersion(_ data: Data) throws -> LibraryFile {
        if let file = try? decoder.decode(LibraryFile.self, from: data), file.version >= 2 { return file }
        return try LegacyLibrary.migrate(decoder.decode(LegacyLibrary.File.self, from: data))
    }

    private func apply(_ file: LibraryFile) {
        profile = file.profile
        friends = file.friends
        picks = file.picks
        sent = file.sent
        activity = file.activity
        mixes = file.mixes
        upNextPlaylistIDs = file.upNextPlaylistIDs
    }

    public var snapshot: LibraryFile {
        var f = LibraryFile()
        f.profile = profile; f.friends = friends; f.picks = picks; f.sent = sent
        f.activity = activity; f.mixes = mixes; f.upNextPlaylistIDs = upNextPlaylistIDs
        return f
    }

    private func save() {
        defer { onChange?() }
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(snapshot).write(to: fileURL, options: .atomic)
        } catch {
            loadError = "Couldn't save your library: \(error.localizedDescription)"
        }
    }

    // MARK: Profile

    public func updateProfile(_ change: (inout UserProfile) -> Void) {
        change(&profile)
        save()
    }

    // MARK: Friends

    public var sortedFriends: [Friend] {
        friends.sorted {
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public func friend(_ id: UUID) -> Friend? { friends.first { $0.id == id } }
    public func friends(_ ids: [UUID]) -> [Friend] { ids.compactMap(friend) }
    public func friend(handle: String) -> Friend? { friends.first { $0.remoteHandle == handle } }

    @discardableResult
    public func addFriend(_ friend: Friend) -> Friend {
        var friend = friend
        friend.name = friend.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if friend.colorIndex == 0, !friends.isEmpty { friend.colorIndex = (friends.count * 5) % 12 }
        friends.append(friend)
        save()
        return friend
    }

    @discardableResult
    public func addFriend(name: String, emoji: String = "") -> Friend {
        addFriend(Friend(name: name, emoji: emoji, colorIndex: (friends.count * 5) % 12))
    }

    public func updateFriend(_ friend: Friend) {
        guard let i = friends.firstIndex(where: { $0.id == friend.id }) else { return }
        friends[i] = friend
        save()
    }

    /// Removes a friend. Their credit is removed from shared picks; picks only they gave go too.
    public func deleteFriend(_ id: UUID) {
        friends.removeAll { $0.id == id }
        picks = picks.compactMap { pick in
            var pick = pick
            pick.friendIDs.removeAll { $0 == id }
            return pick.friendIDs.isEmpty ? nil : pick
        }
        sent = sent.compactMap { s in
            var s = s
            s.friendIDs.removeAll { $0 == id }
            return s.friendIDs.isEmpty ? nil : s
        }
        activity.removeAll { $0.friendID == id }
        save()
    }

    public func soloPickCount(for id: UUID) -> Int { picks.filter { $0.friendIDs == [id] }.count }

    public func setPlaylist(_ playlistID: String?, service: MusicService, forFriend id: UUID) {
        guard let i = friends.firstIndex(where: { $0.id == id }) else { return }
        friends[i].playlistIDs[service] = playlistID
        friends[i].playlistSyncedAt = playlistID == nil ? nil : Date()
        save()
    }

    public func setUpNextPlaylist(_ id: String?, service: MusicService) {
        upNextPlaylistIDs[service] = id
        save()
    }

    // MARK: Picks

    public func picks(from friendID: UUID) -> [Pick] { picks.filter { $0.friendIDs.contains(friendID) } }
    public func pickCount(from friendID: UUID) -> Int { picks.reduce(0) { $0 + ($1.friendIDs.contains(friendID) ? 1 : 0) } }
    public var upNext: [Pick] { picks.filter { $0.reaction == .unheard }.sorted { $0.addedAt > $1.addedAt } }
    public var loved: [Pick] { picks.filter { $0.reaction == .loved } }
    public func pick(_ id: UUID) -> Pick? { picks.first { $0.id == id } }
    public func pick(matching item: MusicItem) -> Pick? { picks.first { $0.item.isSameItem(as: item) } }

    public enum AddResult: Sendable { case added(UUID), credited(UUID), alreadyCredited(UUID) }

    /// Adds an item from these friends. If it's already here, new friends are credited and metadata merged.
    @discardableResult
    public func add(
        _ item: MusicItem, from friendIDs: [UUID], note: String = "", theirNote: String? = nil,
        reaction: Reaction = .unheard, source: PickSource = .manual
    ) -> AddResult {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = picks.firstIndex(where: { $0.item.isSameItem(as: item) }) {
            let newIDs = friendIDs.filter { !picks[i].friendIDs.contains($0) }
            if !note.isEmpty {
                picks[i].note = picks[i].note.isEmpty ? note : picks[i].note + "\n" + note
            }
            if let theirNote, !theirNote.isEmpty, picks[i].theirNote == nil { picks[i].theirNote = theirNote }
            if reaction != .unheard, picks[i].reaction == .unheard {
                picks[i].reaction = reaction
                picks[i].reactedAt = Date()
            }
            var merged = item
            merged.merge(picks[i].item)
            picks[i].item = merged
            let id = picks[i].id
            guard !newIDs.isEmpty else { save(); return .alreadyCredited(id) }
            picks[i].friendIDs.append(contentsOf: newIDs)
            save()
            return .credited(id)
        }
        let pick = Pick(
            item: item, friendIDs: friendIDs, note: note, reaction: reaction,
            reactedAt: reaction == .unheard ? nil : Date(), source: source, theirNote: theirNote
        )
        picks.append(pick)
        save()
        return .added(pick.id)
    }

    public func update(_ pick: Pick) {
        guard let i = picks.firstIndex(where: { $0.id == pick.id }) else { return }
        picks[i] = pick
        save()
    }

    public func setReaction(_ reaction: Reaction, for id: UUID) {
        guard let i = picks.firstIndex(where: { $0.id == id }) else { return }
        picks[i].reaction = reaction
        picks[i].reactedAt = reaction == .unheard ? nil : Date()
        save()
    }

    public func setRating(_ rating: Double?, for id: UUID) {
        guard let i = picks.firstIndex(where: { $0.id == id }) else { return }
        picks[i].rating = rating.map { min(max(($0 * 2).rounded() / 2, 0.5), 5) }
        if let rating, rating >= 4, picks[i].reaction == .unheard || picks[i].reaction == .heard {
            picks[i].reaction = .loved
            picks[i].reactedAt = Date()
        }
        save()
    }

    public func deletePick(_ id: UUID) {
        picks.removeAll { $0.id == id }
        save()
    }

    /// Puts back a pick (for Undo).
    public func restore(_ pick: Pick) {
        guard !picks.contains(where: { $0.id == pick.id || $0.item.isSameItem(as: pick.item) }) else { return }
        picks.append(pick)
        save()
    }

    /// Marks unheard picks that match these items as heard. Returns the ones that changed.
    @discardableResult
    public func markHeard(_ items: [MusicItem]) -> [Pick] {
        var changed: [Pick] = []
        for i in picks.indices where picks[i].reaction == .unheard && items.contains(where: { $0.isSameItem(as: picks[i].item) }) {
            picks[i].reaction = .heard
            picks[i].reactedAt = Date()
            picks[i].playCount += 1
            changed.append(picks[i])
        }
        if !changed.isEmpty { save() }
        return changed
    }

    // MARK: Sent

    public func sent(to friendID: UUID) -> [SentPick] { sent.filter { $0.friendIDs.contains(friendID) } }

    @discardableResult
    public func recordSent(_ item: MusicItem, to friendIDs: [UUID], note: String = "") -> SentPick {
        let s = SentPick(item: item, friendIDs: friendIDs, note: note)
        sent.append(s)
        save()
        return s
    }

    public func updateSent(_ s: SentPick) {
        guard let i = sent.firstIndex(where: { $0.id == s.id }) else { return }
        sent[i] = s
        save()
    }

    // MARK: Activity

    public func activity(for friendID: UUID) -> [FriendActivity] {
        activity.filter { $0.friendID == friendID }.sorted { $0.date > $1.date }
    }

    /// Replaces a linked friend's activity with a fresh batch (keeps the newest 500 overall per friend).
    public func replaceActivity(_ items: [FriendActivity], for friendID: UUID) {
        activity.removeAll { $0.friendID == friendID }
        activity.append(contentsOf: items.sorted { $0.date > $1.date }.prefix(500))
        save()
    }

    // MARK: Mixes

    public func mix(_ id: UUID) -> Mix? { mixes.first { $0.id == id } }

    public func mixes(involving friendID: UUID) -> [Mix] {
        mixes.filter {
            switch $0.purpose {
            case .forFriend(let id), .fromFriend(let id): id == friendID
            case .blend(let ids): ids.contains(friendID)
            case .seeds: false
            }
        }
    }

    public func upsertMix(_ mix: Mix) {
        var mix = mix
        mix.updatedAt = Date()
        if let i = mixes.firstIndex(where: { $0.id == mix.id }) { mixes[i] = mix } else { mixes.append(mix) }
        save()
    }

    public func deleteMix(_ id: UUID) {
        mixes.removeAll { $0.id == id }
        save()
    }

    // MARK: Import / export

    public func exportData() throws -> Data { try Self.encoder.encode(snapshot) }

    /// Merges a backup (current or v1 format). Nothing already here is removed or overwritten.
    @discardableResult
    public func importData(_ data: Data) throws -> (friends: Int, picks: Int) {
        let file = try Self.decodeAnyVersion(data)
        let known = Set(friends.map(\.id))
        let newFriends = file.friends.filter { !known.contains($0.id) }
        friends.append(contentsOf: newFriends)
        var added = 0
        for pick in file.picks {
            if let i = picks.firstIndex(where: { $0.item.isSameItem(as: pick.item) }) {
                for id in pick.friendIDs where !picks[i].friendIDs.contains(id) { picks[i].friendIDs.append(id) }
            } else {
                picks.append(pick)
                added += 1
            }
        }
        let knownMixes = Set(mixes.map(\.id))
        mixes.append(contentsOf: file.mixes.filter { !knownMixes.contains($0.id) })
        let knownSent = Set(sent.map(\.id))
        sent.append(contentsOf: file.sent.filter { !knownSent.contains($0.id) })
        save()
        return (newFriends.count, added)
    }

    /// Replaces everything (used by previews and sample data).
    public func replaceAll(with file: LibraryFile) {
        apply(file)
        save()
    }

    // MARK: Stats

    public struct FriendStats: Identifiable, Sendable {
        public let friend: Friend
        public var total = 0, unheard = 0, heard = 0, loved = 0, notForMe = 0
        public var sentToThem = 0
        public var averageRating: Double?
        public var lastPickAt: Date?
        public var id: UUID { friend.id }
        public var reacted: Int { heard + loved + notForMe }
        /// Share of picks you've reacted to that you loved.
        public var hitRate: Double? { reacted == 0 ? nil : Double(loved) / Double(reacted) }
    }

    public func stats(for friend: Friend) -> FriendStats {
        var s = FriendStats(friend: friend)
        var ratings: [Double] = []
        for p in picks where p.friendIDs.contains(friend.id) {
            s.total += 1
            switch p.reaction {
            case .unheard: s.unheard += 1
            case .heard: s.heard += 1
            case .loved: s.loved += 1
            case .notForMe: s.notForMe += 1
            }
            if let r = p.rating { ratings.append(r) }
            if s.lastPickAt.map({ p.addedAt > $0 }) ?? true { s.lastPickAt = p.addedAt }
        }
        s.averageRating = ratings.isEmpty ? nil : ratings.reduce(0, +) / Double(ratings.count)
        s.sentToThem = sent.filter { $0.friendIDs.contains(friend.id) }.count
        return s
    }

    public var allStats: [FriendStats] { friends.map(stats(for:)) }
}

// MARK: - Original Spotifriend (v1) format

/// The Mac-only Spotifriend 1.0 file: people + recommendations keyed by Spotify IDs.
public enum LegacyLibrary {
    public struct File: Codable {
        var version: Int?
        var people: [Person]
        var recommendations: [Recommendation]
        var upNextPlaylistID: String?
    }
    struct Person: Codable {
        var id: UUID; var name: String; var emoji: String?; var colorIndex: Int?
        var notes: String?; var createdAt: Date?; var playlistID: String?; var playlistSyncedAt: Date?
    }
    struct Item: Codable {
        var kind: ItemKind; var spotifyID: String; var name: String; var artistNames: [String]
        var albumName: String?; var imageURL: URL?; var durationMs: Int?; var releaseYear: String?
    }
    struct Recommendation: Codable {
        var id: UUID; var item: Item; var personIDs: [UUID]; var note: String?
        var addedAt: Date?; var reaction: Reaction?; var reactedAt: Date?
    }

    public static func migrate(_ old: File) -> LibraryFile {
        var file = LibraryFile()
        file.friends = old.people.map {
            Friend(
                id: $0.id, name: $0.name, emoji: $0.emoji ?? "", colorIndex: $0.colorIndex ?? 0,
                notes: $0.notes ?? "", createdAt: $0.createdAt ?? Date(),
                playlistIDs: $0.playlistID.map { [.spotify: $0] } ?? [:], playlistSyncedAt: $0.playlistSyncedAt
            )
        }
        file.picks = old.recommendations.map {
            let i = $0.item
            return Pick(
                id: $0.id,
                item: MusicItem(
                    kind: i.kind, name: i.name, artistNames: i.artistNames, albumName: i.albumName,
                    artworkURL: i.imageURL, durationMs: i.durationMs, releaseYear: i.releaseYear, spotifyID: i.spotifyID
                ),
                friendIDs: $0.personIDs, note: $0.note ?? "", addedAt: $0.addedAt ?? Date(),
                reaction: $0.reaction ?? .unheard, reactedAt: $0.reactedAt, source: .imported
            )
        }
        if let id = old.upNextPlaylistID { file.upNextPlaylistIDs[.spotify] = id }
        return file
    }
}
