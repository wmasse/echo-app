import SwiftUI
import SFCore
import SFDesign

// Where everything in the app lives, how a place is written down (for window restoration,
// Handoff and Spotlight), and how a place is drawn. Owned by the shell session.

@ViewBuilder
func destinationView(_ d: Destination) -> some View {
    switch d {
    case .home: HomeView()
    case .friends: FriendsHomeView()
    case .friend(let id): FriendProfileView(friendID: id)
    case .mixes: MixesHomeView()
    case .mix(let id): MixDetailView(mixID: id)
    case .library: LibraryView()
    case .insights: InsightsView()
    case .settings: SettingsView()
    case .pick(let id): PickDetailView(pickID: id)
    }
}

extension Destination {
    /// "home", "friend/<uuid>", "mix/<uuid>"… Same shape as the spotifriend:// deep links.
    var token: String {
        switch self {
        case .home: "home"
        case .friends: "friends"
        case .friend(let id): "friend/\(id.uuidString)"
        case .mixes: "mixes"
        case .mix(let id): "mix/\(id.uuidString)"
        case .library: "library"
        case .insights: "insights"
        case .settings: "settings"
        case .pick(let id): "pick/\(id.uuidString)"
        }
    }

    init?(token: String) {
        let parts = token.split(separator: "/", maxSplits: 1).map(String.init)
        let id = parts.count > 1 ? UUID(uuidString: parts[1]) : nil
        switch parts.first {
        case "home": self = .home
        case "friends": self = .friends
        case "friend": guard let id else { return nil }; self = .friend(id)
        case "mixes": self = .mixes
        case "mix": guard let id else { return nil }; self = .mix(id)
        case "library": self = .library
        case "insights": self = .insights
        case "settings": self = .settings
        case "pick": guard let id else { return nil }; self = .pick(id)
        default: return nil
        }
    }

    var deepLink: URL { URL(string: "spotifriend://\(token)")! }

    /// Top-level places (tabs / sidebar rows) as opposed to pages pushed on top of them.
    var isRoot: Bool {
        switch self {
        case .friend, .mix, .pick: false
        default: true
        }
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .friends: "Friends"
        case .friend: "Friend"
        case .mixes: "Mixes"
        case .mix: "Mix"
        case .library: "Library"
        case .insights: "Insights"
        case .settings: "Settings"
        case .pick: "Song"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .friends, .friend: "person.2"
        case .mixes, .mix: "dot.radiowaves.left.and.right"
        case .library: "music.note.list"
        case .insights: "chart.bar.xaxis"
        case .settings: "gearshape"
        case .pick: "music.note"
        }
    }
}

/// NSUserActivity types the app advertises (Handoff) and continues (Handoff, Spotlight).
enum ShellActivity {
    static let friend = "app.spotifriend.friend"
    static let mix = "app.spotifriend.mix"
    static let page = "app.spotifriend.page"
    static let tokenKey = "token"

    static func type(for d: Destination) -> String {
        switch d {
        case .friend: friend
        case .mix: mix
        default: page
        }
    }
}

extension AppRouter {
    /// Opens a page written as a token ("friend/<uuid>"). Returns false if it isn't one of ours.
    @discardableResult
    func open(token: String) -> Bool {
        guard let d = Destination(token: token) else { return false }
        open(d)
        return true
    }

    /// The page being looked at right now (top of the stack, else the tab / sidebar selection).
    var currentPage: Destination { path.last ?? destination ?? .home }
}
