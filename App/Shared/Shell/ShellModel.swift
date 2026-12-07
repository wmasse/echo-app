import SwiftUI
import SFCore

/// Shell-only UI state that isn't part of the shared `AppRouter` contract: the settings sheet on
/// iPhone/iPad, a pick opened from a widget or Spotlight, the search text.
@MainActor
@Observable
final class ShellModel {
    var showSettings = false
    var showInvite = false
    var presentedPick: PickRoute?
    /// Set to jump to the search tab (iPhone) or search field (sidebar) with this text.
    var searchRequest: String?

    /// Handles spotifriend:// URLs the router doesn't know (pick/<id>, library, search?q=, settings…).
    func handleExtraLink(_ url: URL, router: AppRouter) -> Bool {
        guard url.scheme == "spotifriend" else { return false }
        let id = url.pathComponents.dropFirst().first.flatMap(UUID.init(uuidString:))
        switch url.host {
        case "pick":
            guard let id else { return false }
            presentedPick = PickRoute(id: id)
            return true
        case "upnext":
            router.open(.home)
            return true
        case "search":
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
            searchRequest = q ?? ""
            return true
        case "settings":
            #if os(macOS)
            router.open(.settings)
            #else
            showSettings = true
            #endif
            return true
        case "invite":
            showInvite = true
            return true
        case let host?:
            let token = ([host] + url.pathComponents.dropFirst()).joined(separator: "/")
            return router.open(token: token)
        default:
            return false
        }
    }
}
