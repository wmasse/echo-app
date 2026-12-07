import Foundation
import ImageIO
import CoreGraphics
import SFCore

/// Loads album art for `ArtworkView`: downsampled, cached in memory and on disk, and — when an item
/// arrives without a cover (a pasted link, an old import) — looks the cover up in Apple's public
/// catalog by artist and album so every song shows its real art instead of a placeholder.
@MainActor
public final class ArtworkLoader {
    public static let shared = ArtworkLoader()

    private let images = NSCache<NSString, CGImage>()
    private var lookups: [String: Task<(URL?, Bool), Never>] = [:]
    /// Covers found by lookup, kept across launches (keyed by artist + album/title).
    private var found: [String: String]
    private let foundKey = "artwork.lookups.v1"
    private let session: URLSession

    private init() {
        images.countLimit = 400
        found = UserDefaults.standard.dictionary(forKey: foundKey) as? [String: String] ?? [:]
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
    }

    /// The cover for an item at roughly `pixels` on its long edge, or nil if there is none.
    public func image(for item: MusicItem, pixels: Int) async -> CGImage? {
        var url = item.artworkURL
        if url == nil { url = await coverURL(for: item) }
        guard let url else { return nil }
        return await image(at: url, pixels: pixels)
    }

    public func cached(_ item: MusicItem, pixels: Int) -> CGImage? {
        guard let url = item.artworkURL ?? lookupKey(item).flatMap({ found[$0] }).flatMap(URL.init(string:)) else { return nil }
        return images.object(forKey: cacheKey(url, pixels))
    }

    private func cacheKey(_ url: URL, _ pixels: Int) -> NSString { "\(url.absoluteString)|\(Self.bucket(pixels))" as NSString }

    /// Round sizes up so nearby sizes share one decoded image.
    private static func bucket(_ pixels: Int) -> Int {
        for b in [96, 192, 384, 768, 1200] where pixels <= b { return b }
        return 1200
    }

    private func image(at url: URL, pixels: Int) async -> CGImage? {
        let key = cacheKey(url, pixels)
        if let hit = images.object(forKey: key) { return hit }
        let session = session
        let size = Self.bucket(pixels)
        let decoded: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
        if let decoded { images.setObject(decoded, forKey: key) }
        return decoded
    }

    // MARK: Cover lookup

    private func lookupKey(_ item: MusicItem) -> String? {
        guard item.kind != .artist, item.kind != .playlist, let artist = item.artistNames.first, !artist.isEmpty else { return nil }
        let title = item.kind == .album ? item.name : (item.albumName ?? item.name)
        return "\(artist)|\(title)".lowercased()
    }

    private func coverURL(for item: MusicItem) async -> URL? {
        guard let key = lookupKey(item) else { return nil }
        if let hit = found[key] { return hit.isEmpty ? nil : URL(string: hit) }
        if let running = lookups[key] { return await running.value.0 }
        let artist = item.artistNames.first ?? ""
        let isAlbum = item.kind == .album || item.albumName != nil
        let term = "\(artist) \(item.kind == .album ? item.name : (item.albumName ?? item.name))"
        let session = session
        let task = Task<(URL?, Bool), Never>.detached(priority: .utility) {
            var c = URLComponents(string: "https://itunes.apple.com/search")!
            c.queryItems = [
                URLQueryItem(name: "term", value: term),
                URLQueryItem(name: "entity", value: isAlbum ? "album" : "song"),
                URLQueryItem(name: "limit", value: "1"),
            ]
            // (url, definitive): a network failure isn't remembered, so it's tried again next time.
            guard let url = c.url, let (data, _) = try? await session.data(from: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]] else { return (nil, false) }
            guard let art = results.first?["artworkUrl100"] as? String else { return (nil, true) }
            return (URL(string: art.replacingOccurrences(of: "100x100bb", with: "600x600bb")), true)
        }
        lookups[key] = task
        let (url, definitive) = await task.value
        lookups[key] = nil
        if definitive {
            found[key] = url?.absoluteString ?? ""
            UserDefaults.standard.set(found, forKey: foundKey)
        }
        return url
    }
}
