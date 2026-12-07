#if os(iOS)
import SwiftUI
import SFCore
import SFDesign

/// iPhone (and iPad in compact width): the standard tab bar, in Liquid Glass, with the now-playing
/// bar as its accessory and a search tab that finds friends, their picks and the catalog.
struct PhoneTabs: View {
    enum Tab: Hashable, CaseIterable {
        case home, friends, mixes, library, search
        var root: Destination? {
            switch self {
            case .home: .home
            case .friends: .friends
            case .mixes: .mixes
            case .library: .library
            case .search: nil
            }
        }
        init?(_ d: Destination) {
            switch d {
            case .home: self = .home
            case .friends: self = .friends
            case .mixes: self = .mixes
            case .library: self = .library
            default: return nil
            }
        }
    }

    @Environment(AppRouter.self) private var router
    @Environment(ShellModel.self) private var shell
    @Environment(MusicHub.self) private var music
    @SceneStorage("phone.tab") private var restoredTab = "home"
    @State private var tab: Tab = .home
    /// Each tab keeps its own stack; the selected tab's stack *is* `router.path`.
    @State private var storedPaths: [Tab: [Destination]] = [:]
    @State private var query = ""

    var body: some View {
        TabView(selection: tabBinding) {
            SwiftUI.Tab("Home", systemImage: "house", value: Tab.home) { stack(.home) }
            SwiftUI.Tab("Friends", systemImage: "person.2", value: Tab.friends) { stack(.friends) }
            SwiftUI.Tab("Mixes", systemImage: "dot.radiowaves.left.and.right", value: Tab.mixes) { stack(.mixes) }
            SwiftUI.Tab("Library", systemImage: "music.note.list", value: Tab.library) { stack(.library) }
            SwiftUI.Tab(value: Tab.search, role: .search) {
                NavigationStack(path: pathBinding(.search)) {
                    ShellSearchView(query: query)
                        .navigationTitle("Search")
                        .navigationDestination(for: Destination.self) { destinationView($0) }
                }
                .searchable(text: $query, prompt: "Friends, songs, artists")
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(NowPlayingAccessory(isActive: music.nowPlaying != nil || music.previewing != nil))
        .onChange(of: router.destination) { _, d in follow(d) }
        .onChange(of: shell.searchRequest) { _, q in
            guard let q else { return }
            query = q
            select(.search)
            shell.searchRequest = nil
        }
        .onAppear {
            if let t = Tab.allCases.first(where: { "\($0)" == restoredTab }), t != tab { select(t) }
        }
    }

    // MARK: Stacks

    private func stack(_ t: Tab) -> some View {
        NavigationStack(path: pathBinding(t)) {
            destinationView(t.root ?? .home)
                .toolbar {
                    if t == .home {
                        ToolbarItem(placement: .topBarTrailing) { YouButton() }
                    }
                }
                .navigationDestination(for: Destination.self) { destinationView($0) }
        }
    }

    private func pathBinding(_ t: Tab) -> Binding<[Destination]> {
        Binding(
            get: { t == tab ? router.path : storedPaths[t] ?? [] },
            set: { if t == tab { router.path = $0 } else { storedPaths[t] = $0 } }
        )
    }

    private var tabBinding: Binding<Tab> {
        Binding(get: { tab }, set: { select($0) })
    }

    private func select(_ new: Tab) {
        if new == tab {
            router.path = [] // tapping the current tab goes back to its top
            return
        }
        storedPaths[tab] = router.path
        router.path = storedPaths[new] ?? []
        tab = new
        restoredTab = "\(new)"
        if let root = new.root, router.destination != root { router.destination = root }
        Haptics.selection()
    }

    /// The router asked to go somewhere (deep link, widget, intent, a feature calling `open`).
    private func follow(_ d: Destination?) {
        guard let d else { return }
        switch d {
        case .home, .friends, .mixes, .library:
            guard let t = Tab(d), t != tab else { return }
            let path = router.path // `open` already cleared it for a root
            storedPaths[t] = path
            select(t)
        case .insights:
            if router.path.last != .insights { router.path.append(.insights) }
        case .settings:
            shell.showSettings = true
        case .friend, .mix, .pick:
            break // already pushed onto router.path by `open`
        }
    }
}

/// The now-playing bar under the tab bar, hidden when nothing plays (iOS 26.1+; on 26.0 it shows
/// NowPlayingBar's own idle state). TODO(merge): pass `NowPlayingBar.isActive(music)` once mixes-ui lands.
private struct NowPlayingAccessory: ViewModifier {
    let isActive: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isActive) { NowPlayingBar() }
        } else {
            content.tabViewBottomAccessory { NowPlayingBar() }
        }
    }
}

/// Your own avatar in the Home toolbar: opens Settings (accounts, you, backups).
struct YouButton: View {
    @Environment(LibraryStore.self) private var library
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Button { shell.showSettings = true } label: {
            let p = library.profile
            let me = Friend(name: p.displayName.isEmpty ? "You" : p.displayName, emoji: p.emoji, colorIndex: p.colorIndex)
            FriendAvatar(me, size: 30)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings and accounts")
    }
}
#endif
