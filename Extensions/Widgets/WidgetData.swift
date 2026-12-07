import Foundation
import ImageIO
import CryptoKit
import UIKit
import SFCore

/// What a widget shows about one pick: words plus pre-fetched artwork (widgets can't load images lazily).
struct WidgetPick: Identifiable, Hashable {
    let id: UUID
    let title: String
    let artist: String
    let from: String
    let friends: [Friend]
    let tintHex: String?
    var art: Data?

    var url: URL { URL(string: "spotifriend://pick/\(id.uuidString)")! }
    var image: UIImage? { art.flatMap(UIImage.init(data:)) }
}

/// Reads the shared library file the app writes in the App Group container.
enum WidgetData {
    static func loadLibrary() -> LibraryFile? {
        let url = LibraryStore.defaultFileURL
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? LibraryStore.decodeAnyVersion(data)
    }

    static func upNext(_ file: LibraryFile) -> [Pick] {
        file.picks.filter { $0.reaction == .unheard }.sorted { $0.addedAt > $1.addedAt }
    }

    static func widgetPick(_ pick: Pick, in file: LibraryFile) -> WidgetPick {
        let friends = pick.friendIDs.compactMap { id in file.friends.first { $0.id == id } }
        return WidgetPick(
            id: pick.id, title: pick.item.name, artist: pick.item.artistLine,
            from: ListFormatter.localizedString(byJoining: friends.map(\.firstName)),
            friends: friends, tintHex: pick.item.artworkColorHex, art: nil
        )
    }

    /// Adds artwork to the picks (cached on disk; small thumbnails only).
    static func withArtwork(_ picks: [WidgetPick], items: [UUID: URL], side: CGFloat = 300) async -> [WidgetPick] {
        await withTaskGroup(of: (UUID, Data?).self) { group in
            for p in picks {
                guard let url = items[p.id] else { continue }
                group.addTask { (p.id, await thumbnail(url, side: side)) }
            }
            var art: [UUID: Data] = [:]
            for await (id, data) in group { if let data { art[id] = data } }
            return picks.map { var p = $0; p.art = art[p.id]; return p }
        }
    }

    private static var cacheDir: URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: LibraryStore.appGroupID)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Library/Caches/WidgetArt", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func thumbnail(_ url: URL, side: CGFloat) async -> Data? {
        let key = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = cacheDir.appendingPathComponent("\(key)-\(Int(side)).jpg")
        if let cached = try? Data(contentsOf: file) { return cached }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: side,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary)
        else { return nil }
        let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85)
        if let jpeg { try? jpeg.write(to: file, options: .atomic) }
        return jpeg
    }
}
