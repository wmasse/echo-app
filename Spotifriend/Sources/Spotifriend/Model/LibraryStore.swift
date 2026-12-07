import Foundation
import Observation

/// Everything you've saved: your friends and what they put you on to.
/// Stored as a single human-readable JSON file in ~/Library/Application Support/Spotifriend.
@MainActor
@Observable
final class LibraryStore {
    private(set) var people: [Person] = []
    private(set) var recommendations: [Recommendation] = []
    private(set) var upNextPlaylistID: String?
    private(set) var loadError: String?

    let fileURL: URL

    init(fileURL: URL = LibraryStore.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    nonisolated static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Spotifriend", isDirectory: true)
            .appendingPathComponent("library.json")
    }

    // MARK: Persistence

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let file = try Self.decoder.decode(LibraryFile.self, from: data)
            people = file.people
            recommendations = file.recommendations
            upNextPlaylistID = file.upNextPlaylistID
        } catch {
            // Never overwrite a file we couldn't read: keep a copy aside first.
            let backup = fileURL.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            loadError = "Couldn't read your library (\(error.localizedDescription)). A copy was saved to \(backup.lastPathComponent)."
        }
    }

    private func save() {
        let file = LibraryFile(people: people, recommendations: recommendations, upNextPlaylistID: upNextPlaylistID)
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try Self.encoder.encode(file)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            loadError = "Couldn't save your library: \(error.localizedDescription)"
        }
    }

    // MARK: People

    var sortedPeople: [Person] {
        people.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func person(_ id: UUID) -> Person? { people.first { $0.id == id } }

    func people(_ ids: [UUID]) -> [Person] { ids.compactMap(person) }

    @discardableResult
    func addPerson(name: String, emoji: String = "", colorIndex: Int? = nil, notes: String = "") -> Person {
        let index = colorIndex ?? (people.count * 5) % PersonPalette.colors.count
        let person = Person(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            emoji: emoji, colorIndex: index, notes: notes
        )
        people.append(person)
        save()
        return person
    }

    func updatePerson(_ person: Person) {
        guard let i = people.firstIndex(where: { $0.id == person.id }) else { return }
        people[i] = person
        save()
    }

    /// Removes a person. Their credit is removed from shared songs; songs only they recommended go too.
    func deletePerson(_ id: UUID) {
        people.removeAll { $0.id == id }
        recommendations = recommendations.compactMap { rec in
            var rec = rec
            rec.personIDs.removeAll { $0 == id }
            return rec.personIDs.isEmpty ? nil : rec
        }
        save()
    }

    func soloRecommendationCount(for id: UUID) -> Int {
        recommendations.filter { $0.personIDs == [id] }.count
    }

    func setPlaylist(_ playlistID: String?, for personID: UUID) {
        guard let i = people.firstIndex(where: { $0.id == personID }) else { return }
        people[i].playlistID = playlistID
        people[i].playlistSyncedAt = playlistID == nil ? nil : Date()
        save()
    }

    func setUpNextPlaylist(_ id: String?) {
        upNextPlaylistID = id
        save()
    }

    // MARK: Recommendations

    func recommendations(for personID: UUID) -> [Recommendation] {
        recommendations.filter { $0.personIDs.contains(personID) }
    }

    func count(for personID: UUID) -> Int {
        recommendations.reduce(0) { $0 + ($1.personIDs.contains(personID) ? 1 : 0) }
    }

    var upNext: [Recommendation] { recommendations.filter { $0.reaction == .unheard } }

    func recommendation(forURI uri: String) -> Recommendation? {
        recommendations.first { $0.item.uri == uri }
    }

    func recommendation(id: UUID) -> Recommendation? {
        recommendations.first { $0.id == id }
    }

    enum AddResult { case added, credited, alreadyCredited }

    /// Adds an item from these people. If it's already in your library, the new people are credited too.
    @discardableResult
    func add(_ item: MusicItem, from personIDs: [UUID], note: String = "", reaction: Reaction = .unheard) -> AddResult {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = recommendations.firstIndex(where: { $0.item.uri == item.uri }) {
            let newIDs = personIDs.filter { !recommendations[i].personIDs.contains($0) }
            if !note.isEmpty {
                let existing = recommendations[i].note
                recommendations[i].note = existing.isEmpty ? note : existing + "\n" + note
            }
            if reaction != .unheard && recommendations[i].reaction == .unheard {
                recommendations[i].reaction = reaction
                recommendations[i].reactedAt = Date()
            }
            recommendations[i].item = item  // refresh artwork/metadata
            guard !newIDs.isEmpty else { save(); return .alreadyCredited }
            recommendations[i].personIDs.append(contentsOf: newIDs)
            save()
            return .credited
        }
        let rec = Recommendation(
            item: item, personIDs: personIDs, note: note, addedAt: Date(),
            reaction: reaction, reactedAt: reaction == .unheard ? nil : Date()
        )
        recommendations.append(rec)
        save()
        return .added
    }

    func update(_ rec: Recommendation) {
        guard let i = recommendations.firstIndex(where: { $0.id == rec.id }) else { return }
        recommendations[i] = rec
        save()
    }

    func setReaction(_ reaction: Reaction, for id: UUID) {
        guard let i = recommendations.firstIndex(where: { $0.id == id }) else { return }
        recommendations[i].reaction = reaction
        recommendations[i].reactedAt = reaction == .unheard ? nil : Date()
        save()
    }

    func deleteRecommendation(_ id: UUID) {
        recommendations.removeAll { $0.id == id }
        save()
    }

    /// Puts back a recommendation (for Undo).
    func restore(_ rec: Recommendation) {
        guard !recommendations.contains(where: { $0.id == rec.id || $0.item.uri == rec.item.uri }) else { return }
        recommendations.append(rec)
        save()
    }

    /// Marks any not-yet-heard songs with these URIs as heard. Returns the ones that changed.
    @discardableResult
    func markHeard(uris: Set<String>) -> [Recommendation] {
        var changed: [Recommendation] = []
        for i in recommendations.indices where recommendations[i].reaction == .unheard && uris.contains(recommendations[i].item.uri) {
            recommendations[i].reaction = .heard
            recommendations[i].reactedAt = Date()
            changed.append(recommendations[i])
        }
        if !changed.isEmpty { save() }
        return changed
    }

    // MARK: Import / export

    func exportData() throws -> Data {
        try Self.encoder.encode(LibraryFile(people: people, recommendations: recommendations, upNextPlaylistID: upNextPlaylistID))
    }

    /// Merges a backup into the library. Nothing already here is removed or overwritten.
    func importData(_ data: Data) throws -> (people: Int, recommendations: Int) {
        let file = try Self.decoder.decode(LibraryFile.self, from: data)
        let knownPeople = Set(people.map(\.id))
        let newPeople = file.people.filter { !knownPeople.contains($0.id) }
        people.append(contentsOf: newPeople)

        var addedRecs = 0
        for rec in file.recommendations {
            if let i = recommendations.firstIndex(where: { $0.item.uri == rec.item.uri }) {
                for pid in rec.personIDs where !recommendations[i].personIDs.contains(pid) {
                    recommendations[i].personIDs.append(pid)
                }
            } else {
                recommendations.append(rec)
                addedRecs += 1
            }
        }
        save()
        return (newPeople.count, addedRecs)
    }

    // MARK: Stats

    struct PersonStats: Identifiable {
        let person: Person
        var total = 0
        var unheard = 0
        var heard = 0
        var loved = 0
        var notForMe = 0
        var id: UUID { person.id }
        var reacted: Int { heard + loved + notForMe }
        /// Share of songs you've reacted to that you loved.
        var hitRate: Double? { reacted == 0 ? nil : Double(loved) / Double(reacted) }
    }

    func stats(for person: Person) -> PersonStats {
        var s = PersonStats(person: person)
        for rec in recommendations where rec.personIDs.contains(person.id) {
            s.total += 1
            switch rec.reaction {
            case .unheard: s.unheard += 1
            case .heard: s.heard += 1
            case .loved: s.loved += 1
            case .notForMe: s.notForMe += 1
            }
        }
        return s
    }

    var allStats: [PersonStats] { people.map(stats(for:)) }
}
