import AppIntents
import Foundation
import SFCore

// App-only intents (iOS + Mac apps): they use the live services from AppContainer.

// MARK: - Who put me on to this?

struct WhoPutMeOnIntent: AppIntent {
    static let title: LocalizedStringResource = "Who Put Me On to This Song?"
    static let description = IntentDescription("Tells you which friend put you on to the song that's playing.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = AppContainer.shared
        await s.music.refreshNowPlaying()
        guard let np = s.music.nowPlaying else {
            return .result(dialog: "Nothing seems to be playing. Spotifriend reads what's playing once Spotify or Apple Music is connected.")
        }
        guard let pick = s.library.pick(matching: np.item) else {
            return .result(dialog: "“\(np.item.name)” isn't from a friend yet. Say “Add this song from” and a name to credit someone.")
        }
        let names = ListFormatter.localizedString(byJoining: s.library.friends(pick.friendIDs).map(\.firstName))
        let when = pick.addedAt.formatted(.relative(presentation: .named))
        var line = "\(names) put you on to “\(pick.item.name)”, \(when)."
        if let their = pick.theirNote, !their.isEmpty { line += " They said: \(their)" }
        return .result(dialog: "\(line)")
    }
}

// MARK: - Add this song from…

struct AddNowPlayingIntent: AppIntent {
    static let title: LocalizedStringResource = "Add This Song from a Friend"
    static let description = IntentDescription("Saves the song that's playing as a pick from a friend.")

    @Parameter(title: "Friend", requestValueDialog: "Who put you on to it?") var friend: FriendEntity

    static var parameterSummary: some ParameterSummary { Summary("Add what's playing from \(\.$friend)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let s = AppContainer.shared
        await s.music.refreshNowPlaying()
        guard let np = s.music.nowPlaying else {
            return .result(dialog: "Nothing seems to be playing right now.")
        }
        let first = friend.name.split(separator: " ").first.map(String.init) ?? friend.name
        switch s.library.add(np.item, from: [friend.id], source: .nowPlaying) {
        case .added: return .result(dialog: "Saved “\(np.item.name)” from \(first).")
        case .credited: return .result(dialog: "Added \(first) to “\(np.item.name)”.")
        case .alreadyCredited: return .result(dialog: "“\(np.item.name)” is already from \(first).")
        }
    }
}

// MARK: - Show a friend

struct ShowFriendIntent: OpenIntent {
    static let title: LocalizedStringResource = "Show Friend"
    static let description = IntentDescription("Opens a friend's page: everything they put you on to.")

    @Parameter(title: "Friend") var target: FriendEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        AppContainer.shared.router.open(.friend(target.id))
        return .result()
    }
}

// MARK: - Make a mix for…

struct MakeMixForFriendIntent: AppIntent {
    static let title: LocalizedStringResource = "Make a Mix for a Friend"
    static let description = IntentDescription("Opens Echo with a mix built from what a friend likes.")
    static let openAppWhenRun = true

    @Parameter(title: "Friend") var friend: FriendEntity

    static var parameterSummary: some ParameterSummary { Summary("Make a mix for \(\.$friend)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let router = AppContainer.shared.router
        router.open(.friend(friend.id))
        router.mixRequest = MixRequest(purpose: .forFriend(friend.id))
        return .result()
    }
}

// MARK: - What's up next?

struct WhatsUpNextIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Up Next"
    static let description = IntentDescription("The songs friends put you on to that you haven't heard yet.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[PickEntity]> & ProvidesDialog {
        let library = AppContainer.shared.library
        let next = Array(library.upNext.prefix(5))
        let entities = next.map { PickEntity($0, library: library) }
        guard let first = next.first else {
            return .result(value: [], dialog: "You're all caught up. Nothing from friends is waiting.")
        }
        let from = ListFormatter.localizedString(byJoining: library.friends(first.friendIDs).map(\.firstName))
        let total = library.upNext.count
        let more = total > 1 ? " \(total - 1) more after that." : ""
        return .result(value: entities, dialog: "Next up: “\(first.item.name)” by \(first.item.primaryArtist), from \(from).\(more)")
    }
}

/// Opens the app on Up Next.
struct OpenUpNextIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Up Next"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppContainer.shared.router.open(.home)
        return .result()
    }
}

// MARK: - Siri & Shortcuts

struct SpotifriendShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WhoPutMeOnIntent(),
            phrases: [
                "Who put me on to this song in \(.applicationName)",
                "Who put me on to this in \(.applicationName)",
                "Who recommended this song in \(.applicationName)",
                "Ask \(.applicationName) who put me on to this",
            ],
            shortTitle: "Who Put Me On?",
            systemImageName: "person.wave.2"
        )
        AppShortcut(
            intent: AddNowPlayingIntent(),
            phrases: [
                "Add this song from \(\.$friend) in \(.applicationName)",
                "\(\.$friend) put me on to this in \(.applicationName)",
                "Save this song to \(.applicationName)",
            ],
            shortTitle: "Add This Song",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: WhatsUpNextIntent(),
            phrases: [
                "What's up next in \(.applicationName)",
                "What should I listen to in \(.applicationName)",
            ],
            shortTitle: "Up Next",
            systemImageName: "music.note.list"
        )
        AppShortcut(
            intent: ShowFriendIntent(),
            phrases: [
                "Show \(\.$target) in \(.applicationName)",
                "Open \(\.$target) in \(.applicationName)",
            ],
            shortTitle: "Show Friend",
            systemImageName: "person.crop.circle"
        )
        AppShortcut(
            intent: MakeMixForFriendIntent(),
            phrases: [
                "Make a mix for \(\.$friend) in \(.applicationName)",
                "Make \(\.$friend) a mix in \(.applicationName)",
            ],
            shortTitle: "Make a Mix",
            systemImageName: "dot.radiowaves.left.and.right"
        )
    }

    static let shortcutTileColor: ShortcutTileColor = .orange
}
