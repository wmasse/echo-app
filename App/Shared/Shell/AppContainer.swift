import SwiftUI
import Foundation
import SFCore
import SFProviders
import SFEcho
import SFSocial
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Builds the live services once per process. App Intents (which can run without a window)
/// use the same instance, so there's only ever one `LibraryStore` writing the file.
/// Owned by the shell session.
///
/// Launch arguments (development):
///   -SFDemo           everything mocked, sample data in memory
///   -SFDemoWidgets    sample data written to the shared library file so widgets show it (simulator only!)
///   -SFOnboarding     show onboarding even if it was completed
@MainActor
enum AppContainer {
    static let shared: AppServices = make()

    static func live() -> AppServices { shared }

    static var isDemo: Bool { ProcessInfo.processInfo.arguments.contains("-SFDemo") }

    private static func make() -> AppServices {
        // Album art is reused a lot; give URLSession a roomier cache.
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
        let args = ProcessInfo.processInfo.arguments
        let services: AppServices
        if args.contains("-SFDemoWidgets") {
            let library = LibraryStore(fileURL: LibraryStore.defaultFileURL)
            library.replaceAll(with: SampleData.library())
            services = AppServices(
                library: library,
                music: MusicHub(backend: MockMusicBackend(connected: [])),
                echo: EchoCenter(backend: MockEchoBackend()),
                social: SocialCenter(backend: MockSocialBackend())
            )
        } else if args.contains("-SFDemo") {
            services = AppServices.preview(connected: [])
        } else {
            services = AppServices(
                library: LibraryStore(),
                music: MusicHub(backend: LiveMusicBackend()),
                echo: EchoCenter(backend: LiveEchoBackend(lastFMKey: AppConfig.lastFMKey)),
                social: SocialCenter(backend: LiveSocialBackend())
            )
        }
        if args.contains("-SFOnboarding") {
            services.library.updateProfile { $0.onboardingCompleted = false }
        }
        wire(services)
        return services
    }

    private static func wire(_ s: AppServices) {
        IntentLibrary.live = s.library
        IntentLibrary.liveMusic = s.music
        s.library.onChange = { LibraryChanges.libraryDidChange(s.library) }
        LibraryChanges.libraryDidChange(s.library) // index once at launch
    }

    /// After launch: now-playing polling (unless turned off in Settings) and the online library sync.
    static func startListening(_ s: AppServices) {
        // TODO(merge): `(s.social.backend as? LiveSocialBackend)?.startLibrarySync(store: s.library)` once SFSocial lands.
        if UserDefaults.standard.object(forKey: SettingsKeys.nowPlayingPolling) as? Bool ?? true {
            s.music.startPolling()
        }
    }
}

/// Keeps everything outside the app in step with the library: widgets, Spotlight and the
/// friend names Siri understands. Coalesced, because a bulk import saves many times.
@MainActor
enum LibraryChanges {
    private static var pending: Task<Void, Never>?

    static func libraryDidChange(_ library: LibraryStore) {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            #if canImport(WidgetKit) && os(iOS)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
            SpotlightIndexer.index(library)
            SpotifriendShortcuts.updateAppShortcutParameters()
        }
    }
}

/// UserDefaults keys the shell reads (and Settings writes).
enum SettingsKeys {
    static let autoMarkHeard = "autoMarkHeard"
    static let nowPlayingPolling = "nowPlayingPolling"
    static let showMenuBarExtra = "showMenuBarExtra"
    static let spotifyClientIDOverride = "spotifyClientIDOverride"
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
