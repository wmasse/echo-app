import CoreSpotlight
import UniformTypeIdentifiers
import Foundation
import SFCore

/// Puts friends and picks in Spotlight so "maya" or a song name finds them system-wide.
/// Identifiers are "friend/<uuid>" and "pick/<uuid>"; RootView opens them.
@MainActor
enum SpotlightIndexer {
    private static var lastSignature: Int?

    static func index(_ library: LibraryStore) {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        // Only reindex when something Spotlight shows actually changed.
        var hasher = Hasher()
        for f in library.friends { hasher.combine(f.id); hasher.combine(f.name); hasher.combine(f.emoji) }
        for p in library.picks { hasher.combine(p.id); hasher.combine(p.friendIDs); hasher.combine(p.item.name) }
        let signature = hasher.finalize()
        guard signature != lastSignature else { return }
        lastSignature = signature

        var items: [CSSearchableItem] = []
        for f in library.friends {
            let a = CSSearchableItemAttributeSet(contentType: .contact)
            a.title = f.name
            let count = library.pickCount(from: f.id)
            a.contentDescription = [count == 1 ? "1 pick" : "\(count) picks", f.tasteTags.joined(separator: ", ")]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            a.thumbnailData = f.avatarData
            a.keywords = [f.firstName] + f.tasteTags
            items.append(CSSearchableItem(uniqueIdentifier: "friend/\(f.id.uuidString)", domainIdentifier: "friends", attributeSet: a))
        }
        for p in library.picks.prefix(5000) {
            let a = CSSearchableItemAttributeSet(contentType: .audio)
            a.title = p.item.name
            let from = ListFormatter.localizedString(byJoining: library.friends(p.friendIDs).map(\.firstName))
            a.contentDescription = [p.item.artistLine, from.isEmpty ? "" : "from \(from)"].filter { !$0.isEmpty }.joined(separator: " · ")
            a.artist = p.item.artistLine
            a.album = p.item.albumName
            a.keywords = library.friends(p.friendIDs).map(\.name)
            items.append(CSSearchableItem(uniqueIdentifier: "pick/\(p.id.uuidString)", domainIdentifier: "picks", attributeSet: a))
        }
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: ["friends", "picks"]) { _ in
            index.indexSearchableItems(items) { _ in }
        }
    }
}
