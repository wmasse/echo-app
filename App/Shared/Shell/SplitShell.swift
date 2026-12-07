import SwiftUI
import SFCore
import SFDesign

/// Mac and iPad (regular width): a sidebar of places, then your friends — each friend row is a
/// drop target for music links — and the page on the right with its own navigation stack.
struct SplitShell: View {
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    @Environment(ShellModel.self) private var shell
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    /// What the sidebar has selected: the root of the detail stack.
    @State private var root: Destination = .home
    @State private var query = ""
    @State private var columns: NavigationSplitViewVisibility = .all
    @SceneStorage("split.root") private var restoredRoot = "home"

    private let places: [Destination] = [.home, .friends, .mixes, .library, .insights]

    var body: some View {
        @Bindable var router = router
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
        } detail: {
            NavigationStack(path: $router.path) {
                Group {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        destinationView(root)
                    } else {
                        ShellSearchView(query: query).navigationTitle("Search")
                    }
                }
                .navigationDestination(for: Destination.self) { destinationView($0) }
            }
            .acceptsMusicDrop()
            .toolbar { detailToolbar }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Friends, songs, artists")
        .onChange(of: router.destination) { _, d in follow(d) }
        .onChange(of: shell.searchRequest) { _, q in
            guard let q else { return }
            query = q
            shell.searchRequest = nil
        }
        .onAppear {
            if let d = Destination(token: restoredRoot), d != .settings {
                root = d
                if router.destination == .home || router.destination == nil { router.destination = d }
            }
        }
    }

    // MARK: Sidebar

    private var selection: Binding<Destination?> {
        Binding(
            get: { root },
            set: { new in
                guard let new else { return }
                query = ""
                root = new
                router.path = []
                router.destination = new
                restoredRoot = new.token
            }
        )
    }

    private var sidebar: some View {
        List(selection: selection) {
            Section {
                ForEach(places, id: \.self) { d in
                    Label(d.title, systemImage: d.symbol).tag(d)
                }
            }
            Section {
                ForEach(library.sortedFriends) { f in
                    FriendSidebarRow(friend: f).tag(Destination.friend(f.id))
                }
                Button { router.friendEdit = FriendEditRequest() } label: {
                    Label("New Friend", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
            } header: {
                Text("Friends")
            }
        }
        .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        #if os(macOS)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NowPlayingBar()
                .padding(.horizontal, Theme.Space.xs)
                .padding(.bottom, Theme.Space.xs)
        }
        #endif
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { YouButton() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // NowPlayingBar draws its own surface, and nothing at all when nothing plays.
            NowPlayingBar()
                .padding(.horizontal, Theme.Space.xs)
                .padding(.bottom, Theme.Space.xs)
        }
        #endif
    }

    // MARK: Toolbar: a few verbs, drawn as glyphs in the glass bar

    @ToolbarContentBuilder private var detailToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { router.mixRequest = MixRequest(purpose: mixPurpose) } label: {
                Label("Make a Mix", systemImage: "dot.radiowaves.left.and.right")
            }
            .help("Make a mix from a few songs, or for a friend")
            Button { router.addMusic() } label: {
                Label("Add Music", systemImage: "plus")
            }
            .help("Add something a friend put you on to")
        }
    }

    private var mixPurpose: MixPurpose {
        if let id = router.selectedFriendID { return .forFriend(id) }
        if case .friend(let id) = root { return .forFriend(id) }
        return .seeds
    }

    /// The router asked to go somewhere (menu command, deep link, widget, intent, a feature).
    private func follow(_ d: Destination?) {
        guard let d else { return }
        if d == .settings {
            #if os(macOS)
            openSettings()
            router.destination = root
            #else
            shell.showSettings = true
            router.destination = root
            #endif
            return
        }
        if d.isRoot || router.path.isEmpty {
            // A root place, or a page opened with nothing pushed: make it the sidebar selection.
            guard d != root else { return }
            query = ""
            root = d
            restoredRoot = d.token
        }
    }
}

/// A friend in the sidebar. Drop Spotify / Apple Music links on it to credit them to this friend.
private struct FriendSidebarRow: View {
    let friend: Friend
    @Environment(LibraryStore.self) private var library
    @State private var targeted = false

    var body: some View {
        let unheard = library.picks(from: friend.id).filter { $0.reaction == .unheard }.count
        Label {
            HStack {
                Text(friend.name).lineLimit(1)
                Spacer(minLength: 4)
                if unheard > 0 {
                    Text("\(unheard)")
                        .font(Theme.Typography.caption.monospacedDigit())
                        .foregroundStyle(Theme.inkTertiary)
                        .accessibilityLabel("\(unheard) unheard")
                }
            }
        } icon: {
            FriendAvatar(friend, size: 22)
        }
        .padding(.vertical, 1)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.accent, lineWidth: 2)
                .padding(-4)
                .opacity(targeted ? 1 : 0)
        }
        .animation(Theme.Motion.press, value: targeted)
        .acceptsMusicDrop(friendID: friend.id, isTargeted: $targeted)
        .contextMenu {
            FriendRowMenu(friend: friend)
        }
        .accessibilityHint("Drop music links here to credit them to \(friend.firstName)")
    }
}

private struct FriendRowMenu: View {
    let friend: Friend
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library

    var body: some View {
        Button("Add Music from \(friend.firstName)…", systemImage: "plus") { router.addMusic(friendIDs: [friend.id]) }
        Button("Make a Mix for \(friend.firstName)…", systemImage: "dot.radiowaves.left.and.right") {
            router.mixRequest = MixRequest(purpose: .forFriend(friend.id))
        }
        Divider()
        Button(friend.isPinned ? "Unpin" : "Pin", systemImage: friend.isPinned ? "pin.slash" : "pin") {
            var f = friend
            f.isPinned.toggle()
            library.updateFriend(f)
        }
        Button("Edit…", systemImage: "pencil") { router.friendEdit = FriendEditRequest(friend: friend) }
    }
}
