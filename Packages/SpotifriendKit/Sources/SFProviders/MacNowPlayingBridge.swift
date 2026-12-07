import Foundation
import SFCore

/// What a desktop music app reports through AppleScript. Parsing lives outside the `#if` so it's testable.
struct DesktopTrack: Equatable {
    var app: MusicService
    var name: String
    var artist: String
    var album: String
    /// `spotify:track:…` for Spotify; Music's persistent ID for Music.
    var id: String
    var durationMs: Int?
    var positionMs: Int?
    var isPlaying: Bool
    var artworkURL: URL?

    /// Fields come back joined by ASCII unit separators (0x1F) so commas in titles don't matter.
    static let separator = "\u{1F}"

    static func parse(_ raw: String, app: MusicService) -> DesktopTrack? {
        let f = raw.components(separatedBy: separator)
        guard f.count >= 7, !f[0].isEmpty else { return nil }
        func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
        let duration = number(f[4])
        let position = number(f[5])
        return DesktopTrack(
            app: app, name: f[0], artist: f[1], album: f[2], id: f[3],
            // Spotify reports duration in ms, Music in seconds; both report position in seconds.
            durationMs: duration.map { app == .spotify ? Int($0) : Int($0 * 1000) },
            positionMs: position.map { Int($0 * 1000) },
            isPlaying: f[6].lowercased().contains("playing"),
            artworkURL: f.count > 7 ? URL(string: f[7]) : nil
        )
    }

    var musicItem: MusicItem {
        var item = MusicItem(
            kind: .track, name: name, artistNames: ITunes.splitArtists(artist),
            albumName: album.isEmpty ? nil : album, artworkURL: artworkURL, durationMs: durationMs
        )
        if app == .spotify, id.hasPrefix("spotify:track:") { item.spotifyID = String(id.dropFirst("spotify:track:".count)) }
        return item
    }

    var nowPlaying: NowPlaying {
        NowPlaying(item: musicItem, isPlaying: isPlaying, progressMs: positionMs, service: app)
    }
}

#if os(macOS)
import AppKit

/// Reads and controls the Spotify and Music desktop apps with AppleScript, so now playing (and basic
/// playback) works on the Mac with no Spotify Web API access. Never launches an app that isn't running.
/// The first call shows macOS's Automation permission prompt (NSAppleEventsUsageDescription).
final class MacNowPlayingBridge: @unchecked Sendable {
    static let spotifyBundleID = "com.spotify.client"
    static let musicBundleID = "com.apple.Music"

    /// AppleScript runs on one serial queue: NSAppleScript isn't safe to use from several threads at once.
    private let queue = DispatchQueue(label: "app.spotifriend.applescript", qos: .userInitiated)

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    static var isSpotifyInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: spotifyBundleID) != nil
    }

    /// Whatever is playing in Spotify, else Music (a playing app wins over a paused one).
    func nowPlaying() async -> NowPlaying? {
        async let spotify = Self.isRunning(Self.spotifyBundleID) ? track(in: .spotify) : nil
        async let music = Self.isRunning(Self.musicBundleID) ? track(in: .appleMusic) : nil
        let (s, m) = await (spotify, music)
        if let s, s.isPlaying { return s.nowPlaying }
        if let m, m.isPlaying { return m.nowPlaying }
        return (s ?? m)?.nowPlaying
    }

    func track(in app: MusicService) async -> DesktopTrack? {
        let sep = "(ASCII character 31)"
        let script: String
        switch app {
        case .spotify:
            script = """
            tell application id "\(Self.spotifyBundleID)"
                if player state is stopped then return ""
                set t to current track
                set AppleScript's text item delimiters to \(sep)
                set out to {name of t, artist of t, album of t, id of t, (duration of t) as text, (player position) as text, (player state) as text, artwork url of t} as text
                set AppleScript's text item delimiters to ""
                return out
            end tell
            """
        case .appleMusic:
            script = """
            tell application id "\(Self.musicBundleID)"
                if player state is stopped then return ""
                set t to current track
                set AppleScript's text item delimiters to \(sep)
                set out to {name of t, artist of t, album of t, persistent ID of t, (duration of t) as text, (player position) as text, (player state) as text} as text
                set AppleScript's text item delimiters to ""
                return out
            end tell
            """
        }
        guard let raw = await run(script) else { return nil }
        return DesktopTrack.parse(raw, app: app)
    }

    /// Plays a Spotify URI in the Spotify app (launching it if needed, since the person asked to play).
    func playInSpotify(uri: String) async -> Bool {
        guard uri.hasPrefix("spotify:"), Self.isSpotifyInstalled else { return false }
        let safe = uri.filter { $0.isLetter || $0.isNumber || $0 == ":" }
        return await run("tell application id \"\(Self.spotifyBundleID)\" to play track \"\(safe)\"") != nil
    }

    func pause() async {
        if Self.isRunning(Self.spotifyBundleID) { _ = await run("tell application id \"\(Self.spotifyBundleID)\" to pause") }
        if Self.isRunning(Self.musicBundleID) { _ = await run("tell application id \"\(Self.musicBundleID)\" to pause") }
    }

    /// nil when the script failed (app gone, permission denied).
    private func run(_ source: String) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async {
                var error: NSDictionary?
                let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
                continuation.resume(returning: error == nil ? (result?.stringValue ?? "") : nil)
            }
        }
    }
}
#endif
