import SwiftUI
import SFCore

@main
struct SpotifriendMacApp: App {
    @State private var services = AppContainer.live()
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    var body: some Scene {
        Window("Spotifriend", id: "main") {
            RootView()
                .withServices(services)
                .frame(minWidth: 860, minHeight: 560)
                .task { services.music.startPolling() }
        }
        .defaultSize(width: 1180, height: 760)

        Settings {
            SettingsView().withServices(services)
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarPanel().withServices(services)
        } label: {
            Image(systemName: "dot.radiowaves.left.and.right")
        }
        .menuBarExtraStyle(.window)
    }
}
