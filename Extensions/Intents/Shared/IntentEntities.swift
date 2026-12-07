import AppIntents
import Foundation
import SFCore

// Compiled into the iOS app, the Mac app AND the widget extension (interactive widget buttons
// run these intents). Nothing here may touch app-only types like AppContainer or AppRouter.

/// The library an intent should read and write. In the app it's the live store (so nothing is
/// overwritten); in the widget extension it's a fresh read of the shared App Group file.
@MainActor
enum IntentLibrary {
    static var live: LibraryStore?
    static var liveMusic: MusicHub?

    static func store() -> LibraryStore {
        if let live { return live }
        return LibraryStore(fileURL: LibraryStore.defaultFileURL)
    }
}

// MARK: - Friend

struct FriendEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Friend", numericFormat: "\(placeholder: .int) friends")
    static let defaultQuery = FriendQuery()

    let id: UUID
    @Property(title: "Name") var name: String
    var emoji: String
    var pickCount: Int

    init(id: UUID, name: String, emoji: String, pickCount: Int) {
        self.id = id
        self.emoji = emoji
        self.pickCount = pickCount
        self.name = name
    }

    @MainActor init(_ friend: Friend, library: LibraryStore) {
        self.init(id: friend.id, name: friend.name, emoji: friend.emoji, pickCount: library.pickCount(from: friend.id))
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: pickCount == 1 ? "1 pick" : "\(pickCount) picks",
            image: .init(systemName: "person.crop.circle")
        )
    }
}

struct FriendQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [FriendEntity] {
        let library = IntentLibrary.store()
        return identifiers.compactMap { library.friend($0) }.map { FriendEntity($0, library: library) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [FriendEntity] {
        let library = IntentLibrary.store()
        return library.sortedFriends
            .filter { $0.name.localizedCaseInsensitiveContains(string) }
            .map { FriendEntity($0, library: library) }
    }

    @MainActor
    func suggestedEntities() async throws -> [FriendEntity] {
        let library = IntentLibrary.store()
        return library.sortedFriends.map { FriendEntity($0, library: library) }
    }
}

// MARK: - Pick

struct PickEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Pick", numericFormat: "\(placeholder: .int) picks")
    static let defaultQuery = PickQuery()

    let id: UUID
    @Property(title: "Title") var title: String
    @Property(title: "Artist") var artist: String
    @Property(title: "From") var from: String
    var artworkURL: URL?

    init(id: UUID, title: String, artist: String, from: String, artworkURL: URL?) {
        self.id = id
        self.artworkURL = artworkURL
        self.title = title
        self.artist = artist
        self.from = from
    }

    @MainActor init(_ pick: Pick, library: LibraryStore) {
        let names = library.friends(pick.friendIDs).map(\.firstName)
        self.init(id: pick.id, title: pick.item.name, artist: pick.item.artistLine,
                  from: ListFormatter.localizedString(byJoining: names), artworkURL: pick.item.artworkURL)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: from.isEmpty ? "\(artist)" : "\(artist) · from \(from)",
            image: artworkURL.map { .init(url: $0) } ?? .init(systemName: "music.note")
        )
    }
}

struct PickQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [PickEntity] {
        let library = IntentLibrary.store()
        return identifiers.compactMap { library.pick($0) }.map { PickEntity($0, library: library) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [PickEntity] {
        let library = IntentLibrary.store()
        return library.picks
            .filter { $0.item.name.localizedCaseInsensitiveContains(string) || $0.item.artistLine.localizedCaseInsensitiveContains(string) }
            .sorted { $0.addedAt > $1.addedAt }
            .prefix(50)
            .map { PickEntity($0, library: library) }
    }

    @MainActor
    func suggestedEntities() async throws -> [PickEntity] {
        let library = IntentLibrary.store()
        return library.upNext.prefix(20).map { PickEntity($0, library: library) }
    }
}

// MARK: - Reacting (widget buttons, Shortcuts)

enum PickReaction: String, AppEnum {
    case heard, loved, notForMe

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Reaction")
    static let caseDisplayRepresentations: [PickReaction: DisplayRepresentation] = [
        .heard: DisplayRepresentation(title: "Heard it", image: .init(systemName: "checkmark.circle")),
        .loved: DisplayRepresentation(title: "Loved it", image: .init(systemName: "heart")),
        .notForMe: DisplayRepresentation(title: "Not for me", image: .init(systemName: "hand.thumbsdown")),
    ]

    var reaction: Reaction {
        switch self {
        case .heard: .heard
        case .loved: .loved
        case .notForMe: .notForMe
        }
    }
}

/// "Mark it heard / loved". Used by the Up Next widget's buttons and available in Shortcuts.
struct SetPickReactionIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark a Pick"
    static let description = IntentDescription("Mark a song a friend put you on to as heard, loved, or not for you.")
    static let isDiscoverable = true

    @Parameter(title: "Pick") var pick: PickEntity
    @Parameter(title: "Reaction", default: .heard) var reaction: PickReaction

    init() {}

    init(pickID: UUID, reaction: PickReaction) {
        self.pick = PickEntity(id: pickID, title: "", artist: "", from: "", artworkURL: nil)
        self.reaction = reaction
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Mark \(\.$pick) as \(\.$reaction)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let library = IntentLibrary.store()
        library.setReaction(reaction.reaction, for: pick.id)
        return .result()
    }
}
