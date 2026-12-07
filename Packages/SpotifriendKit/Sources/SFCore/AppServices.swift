import Foundation
import Observation

/// Configuration read from the app's Info.plist (values come from Config/Secrets.xcconfig at build time).
public enum AppConfig {
    public static func string(_ key: String) -> String? {
        let v = Bundle.main.object(forInfoDictionaryKey: key) as? String
        guard let v, !v.isEmpty, !v.hasPrefix("$(") else { return nil }
        return v
    }
    public static var spotifyClientID: String? {
        UserDefaults.standard.string(forKey: "spotifyClientIDOverride").flatMap { $0.isEmpty ? nil : $0 } ?? string("SFSpotifyClientID")
    }
    public static var lastFMKey: String? { string("SFLastFMKey") }
    /// The redirect URI registered in the Spotify dashboard for this app.
    public static let spotifyRedirectURI = "spotifriend://spotify-callback"
    /// Host for universal links (falls back to the spotifriend:// scheme).
    public static let linkHost = "myechosounds.com"
}

/// Every service the UI needs, created once at launch and injected with `.environment(...)`.
@MainActor
@Observable
public final class AppServices {
    public let library: LibraryStore
    public let music: MusicHub
    public let echo: EchoCenter
    public let social: SocialCenter
    public let router: AppRouter

    public init(library: LibraryStore, music: MusicHub, echo: EchoCenter, social: SocialCenter, router: AppRouter? = nil) {
        self.library = library; self.music = music; self.echo = echo; self.social = social; self.router = router ?? AppRouter()
        let router = self.router
        music.onNowPlaying = { [weak library, weak router] np in
            guard UserDefaults.standard.object(forKey: "autoMarkHeard") as? Bool ?? true,
                  (np.progressMs ?? 0) >= 30_000,
                  let changed = library?.markHeard([np.item]), let pick = changed.first,
                  let names = library?.friends(pick.friendIDs).map(\.firstName).joined(separator: " & ")
            else { return }
            router?.show("Marked “\(pick.item.name)” from \(names) as heard", symbol: "checkmark.circle.fill")
        }
    }

    /// Everything mocked, in memory, with sample data. For previews.
    public static func preview(connected: Set<MusicService> = [.spotify]) -> AppServices {
        let library = LibraryStore(fileURL: nil)
        library.replaceAll(with: SampleData.library())
        return AppServices(
            library: library,
            music: MusicHub(backend: MockMusicBackend(connected: connected)),
            echo: EchoCenter(backend: MockEchoBackend()),
            social: SocialCenter(backend: MockSocialBackend())
        )
    }
}
