import Foundation
import SFCore

/// What song.link knows about one song/album: its universal page and its IDs on each service.
struct SongLinkResult: Codable, Hashable, Sendable {
    var pageURL: URL
    var kind: ItemKind
    var title: String?
    var artistName: String?
    var thumbnailURL: URL?
    var spotifyID: String?
    var appleMusicID: String?

    var musicItem: MusicItem? {
        guard let title else { return nil }
        return MusicItem(
            kind: kind, name: title, artistNames: ITunes.splitArtists(artistName),
            artworkURL: thumbnailURL, spotifyID: spotifyID, appleMusicID: appleMusicID
        )
    }
}

/// song.link / Odesli API client. Free tier allows ~10 requests a minute without a key, so calls are
/// rate-limited (a call over the limit returns nil instead of waiting), every answer is cached in memory
/// and on disk, and a 401/403 turns it off for the rest of the session.
@MainActor
final class SongLinkClient {
    private var byInput: [String: SongLinkResult] = [:]
    private var bySpotify: [String: SongLinkResult] = [:]
    private var byApple: [String: SongLinkResult] = [:]
    private var misses: Set<String> = []
    private var requestTimes: [Date] = []
    private var disabled = false
    private var saveScheduled = false
    private let session: URLSession
    private let maxPerMinute = 10
    private static let file = "songlink-cache.json"

    init(session: URLSession = HTTP.session) {
        self.session = session
        if let saved = ProviderCache.load([String: SongLinkResult].self, from: Self.file) {
            for (input, result) in saved { remember(result, input: input, persist: false) }
        }
    }

    func cached(spotifyID: String?, appleMusicID: String?) -> SongLinkResult? {
        spotifyID.flatMap { bySpotify[$0] } ?? appleMusicID.flatMap { byApple[$0] }
    }

    func resolve(_ url: URL) async -> SongLinkResult? {
        let key = url.absoluteString
        if let hit = byInput[key] { return hit }
        guard !disabled, !misses.contains(key), takeToken() else { return nil }
        guard let api = makeURL("https://api.song.link/v1-alpha.1/links", [("url", key), ("userCountry", Storefront.country.uppercased())]) else { return nil }
        do {
            let data = try await HTTP.get(api, session: session)
            guard let result = try SongLinkDecoding.decode(data) else { misses.insert(key); return nil }
            remember(result, input: key, persist: true)
            return result
        } catch let failure as HTTP.Failure {
            switch failure.status {
            case 401, 403: disabled = true            // key now required: stop asking this session
            case 404, 400: misses.insert(key)         // song.link doesn't know it
            case 429: requestTimes = Array(repeating: Date(), count: maxPerMinute)
            default: break
            }
            return nil
        } catch {
            return nil
        }
    }

    private func takeToken() -> Bool {
        let now = Date()
        requestTimes.removeAll { now.timeIntervalSince($0) > 60 }
        guard requestTimes.count < maxPerMinute else { return false }
        requestTimes.append(now)
        return true
    }

    private func remember(_ result: SongLinkResult, input: String, persist: Bool) {
        byInput[input] = result
        if let id = result.spotifyID { bySpotify[id] = result }
        if let id = result.appleMusicID { byApple[id] = result }
        guard persist, !saveScheduled else { return }
        saveScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            self.saveScheduled = false
            ProviderCache.save(self.byInput, to: Self.file)
        }
    }
}

enum SongLinkDecoding {
    struct Response: Decodable {
        struct PlatformLink: Decodable { let url: String?; let entityUniqueId: String? }
        struct Entity: Decodable {
            let id: String?
            let type: String?
            let title: String?
            let artistName: String?
            let thumbnailUrl: String?
            let apiProvider: String?
        }
        let entityUniqueId: String?
        let pageUrl: String
        let linksByPlatform: [String: PlatformLink]?
        let entitiesByUniqueId: [String: Lossy<Entity>]?
    }

    static func decode(_ data: Data) throws -> SongLinkResult? {
        let r = try JSONDecoder().decode(Response.self, from: data)
        guard let page = URL(string: r.pageUrl) else { return nil }
        let entities = (r.entitiesByUniqueId ?? [:]).compactMapValues(\.value)
        func entity(_ platform: String) -> Response.Entity? {
            r.linksByPlatform?[platform]?.entityUniqueId.flatMap { entities[$0] }
        }
        let spotify = entity("spotify")
        let apple = entity("appleMusic") ?? entity("itunes")
        let main = r.entityUniqueId.flatMap { entities[$0] } ?? spotify ?? apple
        let kind: ItemKind = main?.type == "album" ? .album : .track
        return SongLinkResult(
            pageURL: page, kind: kind,
            title: main?.title, artistName: main?.artistName,
            thumbnailURL: (apple?.thumbnailUrl).flatMap { ITunes.upsized($0) } ?? main?.thumbnailUrl.flatMap(URL.init(string:)),
            spotifyID: spotify?.id, appleMusicID: apple?.id
        )
    }
}
