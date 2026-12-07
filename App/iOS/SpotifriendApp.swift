import SwiftUI
import SFCore

@main
struct SpotifriendApp: App {
    @State private var services = AppContainer.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .withServices(services)
                .task { AppContainer.startListening(services) }
        }
    }
}
