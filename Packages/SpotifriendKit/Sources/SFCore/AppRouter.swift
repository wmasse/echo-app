import Foundation
import Observation

/// Top-level places in the app. iOS shows the first four as tabs; macOS shows them in the sidebar
/// with friends listed underneath.
public enum Destination: Hashable, Sendable {
    case home            // Up next + what friends are sharing + now playing
    case friends         // Everyone, with taste at a glance
    case friend(UUID)    // One friend's profile
    case mixes           // Echo: your mixes, blends, mixes for friends
    case mix(UUID)
    case library         // Every pick, filterable
    case insights        // Who has the best taste, trends
    case settings
    case pick(UUID)      // One pick's detail
}

public enum AddTab: String, CaseIterable, Identifiable, Sendable {
    case search, nowPlaying, recent, links
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .search: "Search"
        case .nowPlaying: "Now Playing"
        case .recent: "Recently Played"
        case .links: "Paste Links"
        }
    }
    public var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .nowPlaying: "waveform"
        case .recent: "clock.arrow.circlepath"
        case .links: "link"
        }
    }
}

public struct AddRequest: Identifiable, Sendable {
    public let id = UUID()
    public var friendIDs: [UUID] = []
    public var items: [MusicItem] = []
    public var tab: AddTab?
    public var linkText: String?
    public init(friendIDs: [UUID] = [], items: [MusicItem] = [], tab: AddTab? = nil, linkText: String? = nil) {
        self.friendIDs = friendIDs; self.items = items; self.tab = tab; self.linkText = linkText
    }
}

public struct FriendEditRequest: Identifiable, Sendable {
    public let id = UUID()
    public var friend: Friend?
    /// Items to credit to the new friend once saved (e.g. from the menu bar).
    public var thenCredit: [MusicItem] = []
    public init(friend: Friend? = nil, thenCredit: [MusicItem] = []) { self.friend = friend; self.thenCredit = thenCredit }
}

public struct SendRequest: Identifiable, Sendable {
    public let id = UUID()
    public var item: MusicItem
    public var friendIDs: [UUID]
    public init(item: MusicItem, friendIDs: [UUID] = []) { self.item = item; self.friendIDs = friendIDs }
}

public struct MixRequest: Identifiable, Sendable {
    public let id = UUID()
    public var purpose: MixPurpose
    public var seeds: [MusicItem]
    public init(purpose: MixPurpose = .seeds, seeds: [MusicItem] = []) { self.purpose = purpose; self.seeds = seeds }
}

public struct Toast: Identifiable {
    public let id = UUID()
    public var text: String
    public var symbol: String
    public var actionTitle: String?
    public var action: (() -> Void)?
    public init(text: String, symbol: String = "checkmark.circle.fill", actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.text = text; self.symbol = symbol; self.actionTitle = actionTitle; self.action = action
    }
}

public struct AlertMessage: Identifiable, Sendable {
    public let id = UUID()
    public var title: String
    public var message: String
    public init(title: String, message: String) { self.title = title; self.message = message }
}

/// What's showing and which sheet is up. Shared by windows, menu bar, widgets' deep links and intents.
@MainActor
@Observable
public final class AppRouter {
    public var destination: Destination? = .home
    /// iOS navigation stack within the current tab.
    public var path: [Destination] = []
    public var addRequest: AddRequest?
    public var friendEdit: FriendEditRequest?
    public var sendRequest: SendRequest?
    public var mixRequest: MixRequest?
    public var showConnect = false
    public var toast: Toast?
    public var alert: AlertMessage?

    public init() {}

    public var selectedFriendID: UUID? {
        if case .friend(let id) = destination { return id }
        if case .friend(let id) = path.last { return id }
        return nil
    }

    public func open(_ destination: Destination) {
        switch destination {
        case .friend, .mix, .pick:
            path.append(destination)
            self.destination = destination
        default:
            path = []
            self.destination = destination
        }
    }

    public func addMusic(tab: AddTab? = nil, items: [MusicItem] = [], friendIDs: [UUID]? = nil) {
        addRequest = AddRequest(friendIDs: friendIDs ?? selectedFriendID.map { [$0] } ?? [], items: items, tab: tab)
    }

    public func show(_ text: String, symbol: String = "checkmark.circle.fill", actionTitle: String? = nil, action: (() -> Void)? = nil) {
        toast = Toast(text: text, symbol: symbol, actionTitle: actionTitle, action: action)
    }

    public func show(error: Error, title: String = "Something went wrong") {
        if error is CancellationError { return }
        if let e = error as? MusicError, e == .cancelled { return }
        alert = AlertMessage(title: title, message: error.localizedDescription)
    }

    /// Deep links: spotifriend://friend/<uuid>, spotifriend://mix/<uuid>, spotifriend://add, spotifriend://home
    @discardableResult
    public func handleDeepLink(_ url: URL) -> Bool {
        guard url.scheme == "spotifriend" else { return false }
        let id = url.pathComponents.dropFirst().first.flatMap(UUID.init(uuidString:))
        switch url.host {
        case "friend": if let id { open(.friend(id)); return true }
        case "mix": if let id { open(.mix(id)); return true }
        case "pick": if let id { open(.pick(id)); return true }
        case "add": addMusic(); return true
        case "home": open(.home); return true
        case "mixes": open(.mixes); return true
        default: break
        }
        return false
    }
}
