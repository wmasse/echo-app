import SwiftUI
import SFCore

/// Shell-only UI state that isn't part of the shared `AppRouter` contract: the settings sheet on
/// iPhone/iPad, the invite sheet, the search text.
@MainActor
@Observable
final class ShellModel {
    var showSettings = false
    var showInvite = false
    /// Set to jump to the search tab (iPhone) or search field (sidebar) with this text.
    var searchRequest: String?

    /// Handles spotifriend:// URLs the router doesn't know (pick/<id>, library, search?q=, settings…).
    func handleExtraLink(_ url: URL, router: AppRouter) -> Bool {
        guard url.scheme == "spotifriend" else { return false }
        switch url.host {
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

/// Feature views open the invite sheet with `@Environment(\.presentInvite) var presentInvite` → `presentInvite()`.
/// RootView provides it (Settings on Mac presents its own).
struct InviteAction {
    let action: @MainActor () -> Void
    @MainActor func callAsFunction() { action() }
}

extension EnvironmentValues {
    @Entry var presentInvite = InviteAction {}
}
