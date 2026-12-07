import SwiftUI
import SFCore
import SFDesign

/// The app's frame: tabs on iPhone, sidebar on Mac/iPad. Owned by the shell session.
struct RootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    @Environment(SocialCenter.self) private var social

    var body: some View {
        @Bindable var router = router
        content
            .tint(Theme.accent)
            .sheet(item: $router.addRequest) { AddMusicSheet(request: $0) }
            .sheet(item: $router.friendEdit) { FriendEditorSheet(request: $0) }
            .sheet(item: $router.sendRequest) { SendSheet(request: $0) }
            .sheet(item: $router.mixRequest) { MixStudioSheet(request: $0) }
            .alert(item: $router.alert) { Alert(title: Text($0.title), message: Text($0.message)) }
            .onOpenURL { url in
                if !router.handleDeepLink(url) { social.handle(url) }
            }
    }

    @ViewBuilder private var content: some View {
        #if os(iOS)
        PhoneTabs()
        #else
        MacSplit()
        #endif
    }
}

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

#if os(iOS)
struct PhoneTabs: View {
    @Environment(AppRouter.self) private var router
    @State private var tab: Destination = .home

    var body: some View {
        @Bindable var router = router
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house", value: Destination.home) { stack(.home) }
            Tab("Friends", systemImage: "person.2", value: Destination.friends) { stack(.friends) }
            Tab("Mixes", systemImage: "dot.radiowaves.left.and.right", value: Destination.mixes) { stack(.mixes) }
            Tab("Library", systemImage: "music.note.list", value: Destination.library) { stack(.library) }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory { NowPlayingBar() }
    }

    private func stack(_ root: Destination) -> some View {
        NavigationStack {
            destinationView(root)
                .navigationDestination(for: Destination.self) { destinationView($0) }
        }
    }
}
#else
struct MacSplit: View {
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library

    var body: some View {
        @Bindable var router = router
        NavigationSplitView {
            List(selection: $router.destination) {
                Label("Home", systemImage: "house").tag(Destination.home)
                Label("Mixes", systemImage: "dot.radiowaves.left.and.right").tag(Destination.mixes)
                Label("Library", systemImage: "music.note.list").tag(Destination.library)
                Label("Insights", systemImage: "chart.bar").tag(Destination.insights)
                Section("Friends") {
                    ForEach(library.sortedFriends) { f in
                        Label { Text(f.name) } icon: { FriendAvatar(f, size: 20) }.tag(Destination.friend(f.id))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            NavigationStack {
                destinationView(router.destination ?? .home)
                    .navigationDestination(for: Destination.self) { destinationView($0) }
            }
        }
    }
}
#endif
