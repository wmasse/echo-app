import SwiftUI
import Foundation
import SFCore
import SFProviders
import SFEcho
import SFSocial

/// Builds the live services once at launch. Owned by the shell session.
@MainActor
enum AppContainer {
    static func live() -> AppServices {
        // Album art is reused a lot; give URLSession a roomier cache.
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
        if ProcessInfo.processInfo.arguments.contains("-SFDemo") {
            return AppServices.preview(connected: [])
        }
        return AppServices(
            library: LibraryStore(),
            music: MusicHub(backend: LiveMusicBackend()),
            echo: EchoCenter(backend: LiveEchoBackend(lastFMKey: AppConfig.lastFMKey)),
            social: SocialCenter(backend: LiveSocialBackend())
        )
    }
}

extension View {
    /// Injects every service into the environment.
    func withServices(_ s: AppServices) -> some View {
        self.environment(s)
            .environment(s.library)
            .environment(s.music)
            .environment(s.echo)
            .environment(s.social)
            .environment(s.router)
    }
}
