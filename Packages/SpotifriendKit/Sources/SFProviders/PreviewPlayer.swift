import AVFoundation
import Foundation
import SFCore

/// Plays 30-second previews in the app when no service can play the real thing.
@MainActor
final class PreviewPlayer {
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private(set) var current: MusicItem?
    private(set) var queue: [MusicItem] = []

    var isPlaying: Bool { player?.timeControlStatus == .playing }

    /// Starts the first item that has a preview; the rest play after it.
    func play(_ items: [MusicItem]) -> Bool {
        let playable = items.filter { $0.previewURL != nil }
        guard let first = playable.first else { return false }
        queue = Array(playable.dropFirst())
        start(first)
        return true
    }

    func enqueue(_ item: MusicItem) -> Bool {
        guard item.previewURL != nil else { return false }
        if current == nil { start(item) } else { queue.append(item) }
        return true
    }

    func stop() {
        player?.pause()
        player = nil
        current = nil
        queue = []
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }

    var progressMs: Int? {
        guard let t = player?.currentTime(), t.isValid, t.isNumeric else { return nil }
        return Int(t.seconds * 1000)
    }

    private func start(_ item: MusicItem) {
        guard let url = item.previewURL else { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        let playerItem = AVPlayerItem(url: url)
        let player = self.player ?? AVPlayer()
        player.replaceCurrentItem(with: playerItem)
        self.player = player
        current = item
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: playerItem, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.advance() }
        }
        player.play()
    }

    private func advance() {
        guard !queue.isEmpty else { stop(); return }
        start(queue.removeFirst())
    }
}
