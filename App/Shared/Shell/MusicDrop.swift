import SwiftUI
import CoreTransferable
import SFCore
import SFDesign

/// Whatever was dropped: a Spotify / Apple Music link, several links, or a chunk of chat text.
struct DroppedLinks: Transferable {
    var text: String
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in DroppedLinks(text: url.absoluteString) })
        ProxyRepresentation(importing: { (string: String) in DroppedLinks(text: string) })
    }
}

/// Accept music links dropped onto a view: resolve them, then open Add Music with the songs
/// already filled in (and credited to `friendID` when dropped onto a friend).
struct MusicDropModifier: ViewModifier {
    var friendID: UUID?
    @Binding var isTargeted: Bool
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router

    func body(content: Content) -> some View {
        content.dropDestination(for: DroppedLinks.self) { drops, _ in
            let text = drops.map(\.text).joined(separator: "\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            Task { await resolve(text) }
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private func resolve(_ text: String) async {
        do {
            let items = try await music.items(fromLinksIn: text)
            guard !items.isEmpty else {
                router.show("No Spotify or Apple Music links in that", symbol: "link.badge.plus")
                return
            }
            Haptics.success()
            router.addMusic(items: items, friendIDs: friendID.map { [$0] } ?? [])
        } catch {
            router.show(error: error, title: "Couldn't read those links")
        }
    }
}

extension View {
    func acceptsMusicDrop(friendID: UUID? = nil, isTargeted: Binding<Bool> = .constant(false)) -> some View {
        modifier(MusicDropModifier(friendID: friendID, isTargeted: isTargeted))
    }
}
