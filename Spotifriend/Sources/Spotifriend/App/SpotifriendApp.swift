import SwiftUI

@main
struct SpotifriendApp: App {
    @State private var library: LibraryStore
    @State private var spotify: SpotifyClient
    @State private var router: AppRouter
    @State private var monitor: NowPlayingMonitor
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    init() {
        // Album art gets reused a lot; give AsyncImage a roomier cache.
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 256 << 20)

        let library = LibraryStore()
        let spotify = SpotifyClient()
        let router = AppRouter()
        let monitor = NowPlayingMonitor(spotify: spotify, library: library)
        monitor.onNotice = { [weak router] text in router?.show(text, symbol: "checkmark.circle.fill") }

        _library = State(initialValue: library)
        _spotify = State(initialValue: spotify)
        _router = State(initialValue: router)
        _monitor = State(initialValue: monitor)

        monitor.start()
    }

    var body: some Scene {
        Window("Spotifriend", id: "main") {
            ContentView()
                .environment(library)
                .environment(spotify)
                .environment(router)
                .environment(monitor)
        }
        .defaultSize(width: 1100, height: 720)
        .commands {
            SpotifriendCommands(library: library, router: router)
        }

        Settings {
            SettingsView()
                .environment(library)
                .environment(spotify)
                .environment(router)
                .environment(monitor)
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarPanel()
                .environment(library)
                .environment(spotify)
                .environment(router)
                .environment(monitor)
        } label: {
            MenuBarLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)
    }
}

struct SpotifriendCommands: Commands {
    let library: LibraryStore
    let router: AppRouter

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Music…") { router.addMusic() }
                .keyboardShortcut("n")
            Button("Add What's Playing…") { router.addMusic(tab: .nowPlaying) }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("New Friend…") { router.personEdit = PersonEditRequest() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .importExport) {
            Button("Export Backup…") { router.exportBackup(library) }
            Button("Import Backup…") { router.importBackup(library) }
        }
        CommandMenu("Go") {
            Button("Up Next") { router.selection = .upNext }
                .keyboardShortcut("1")
            Button("All Music") { router.selection = .all }
                .keyboardShortcut("2")
            Button("Insights") { router.selection = .insights }
                .keyboardShortcut("3")
        }
    }
}
