import SwiftUI
import SFCore
import SFDesign

@main
struct SpotifriendMacApp: App {
    @State private var services = AppContainer.shared
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true

    var body: some Scene {
        // A single main window: macOS restores its frame and the SceneStorage-backed sidebar selection.
        Window("Spotifriend", id: "main") {
            RootView()
                .withServices(services)
                .frame(minWidth: 860, minHeight: 560)
                .task { AppContainer.startListening(services) }
        }
        .defaultSize(width: 1180, height: 760)
        .commands { SpotifriendCommands(services: services) }

        Settings {
            SettingsView()
                .withServices(services)
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarPanel()
                .withServices(services)
        } label: {
            MenuBarLabel(music: services.music, library: services.library)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar glyph: the Echo mark, with a dot when the song playing is one a friend put you on to.
private struct MenuBarLabel: View {
    let music: MusicHub
    let library: LibraryStore

    var body: some View {
        let isPick = music.nowPlaying.flatMap { library.pick(matching: $0.item) } != nil
        Image(systemName: isPick ? "person.wave.2.fill" : "dot.radiowaves.left.and.right")
            .accessibilityLabel(isPick ? "Spotifriend: playing a friend's pick" : "Spotifriend")
    }
}
