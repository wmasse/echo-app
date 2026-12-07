import SwiftUI
import SFCore

@main
struct SpotifriendApp: App {
    @State private var services = AppContainer.live()

    var body: some Scene {
        WindowGroup {
            RootView()
                .withServices(services)
                .task { services.music.startPolling() }
        }
    }
}
