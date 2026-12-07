import AppKit
import Foundation

/// Pulls Spotify links out of any text: share links, `spotify:` URIs, regional links, embeds.
enum SpotifyLink {
    struct Ref: Hashable {
        let kind: ItemKind
        let id: String
    }

    private static let linkPattern = try! NSRegularExpression(
        pattern: #"(?:https?://(?:open|play)\.spotify\.com/(?:intl-[a-zA-Z]{2}(?:-[a-zA-Z]{2})?/)?(?:embed/)?(track|album|artist|playlist)/|spotify:(track|album|artist|playlist):)([A-Za-z0-9]{22})"#
    )
    private static let shortPattern = try! NSRegularExpression(
        pattern: #"https?://(?:spotify\.link|spoti\.fi)/[A-Za-z0-9_-]+"#
    )

    /// Every distinct link, in the order it appears.
    static func refs(in text: String) -> [Ref] {
        let range = NSRange(text.startIndex..., in: text)
        var refs: [Ref] = []
        for match in linkPattern.matches(in: text, range: range) {
            let kindRange = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
            guard let kr = Range(kindRange, in: text), let ir = Range(match.range(at: 3), in: text),
                  let kind = ItemKind(rawValue: String(text[kr]))
            else { continue }
            let ref = Ref(kind: kind, id: String(text[ir]))
            if !refs.contains(ref) { refs.append(ref) }
        }
        return refs
    }

    static func shortLinks(in text: String) -> [URL] {
        let range = NSRange(text.startIndex..., in: text)
        return shortPattern.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).flatMap { URL(string: String(text[$0])) }
        }
    }

    static func containsLink(_ text: String) -> Bool {
        !refs(in: text).isEmpty || !shortLinks(in: text).isEmpty
    }

    /// The clipboard's text, if it has a Spotify link in it.
    static func clipboardText() -> String? {
        guard let text = NSPasteboard.general.string(forType: .string), containsLink(text) else { return nil }
        return text
    }

    /// Reads dropped text/URLs (e.g. songs dragged out of the Spotify app) as one string.
    @MainActor static func text(from providers: [NSItemProvider]) async -> String {
        var pieces: [String] = []
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                let url: URL? = await withCheckedContinuation { cont in
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in cont.resume(returning: url) }
                }
                if let url { pieces.append(url.absoluteString) }
            } else if provider.canLoadObject(ofClass: String.self) {
                let string: String? = await withCheckedContinuation { cont in
                    _ = provider.loadObject(ofClass: String.self) { string, _ in cont.resume(returning: string) }
                }
                if let string { pieces.append(string) }
            }
        }
        return pieces.joined(separator: "\n")
    }
}
