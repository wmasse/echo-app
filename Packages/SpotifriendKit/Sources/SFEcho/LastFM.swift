import CryptoKit
import Foundation

// A small, polite Last.fm client: timeouts, retries with backoff, a concurrency cap,
// and a disk cache in Caches so repeated mixes from the same seeds cost nothing.

// MARK: - HTTP

/// The one network call the client makes. Swapped for canned JSON in tests.
protocol EchoHTTPClient: Sendable {
    func get(_ url: URL, timeout: TimeInterval) async throws -> (Data, Int)
}

struct URLSessionHTTPClient: EchoHTTPClient {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["User-Agent": "Echo/2.0 (iOS/macOS)"]
        session = URLSession(configuration: config)
    }

    func get(_ url: URL, timeout: TimeInterval) async throws -> (Data, Int) {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

// MARK: - Concurrency cap

/// At most `limit` requests in flight; the rest wait their turn in order.
actor AsyncLimiter {
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = max(1, limit) }

    func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            active = max(0, active - 1)
        } else {
            // Hand the slot straight to the next waiter.
            waiters.removeFirst().resume()
        }
    }
}

// MARK: - Disk cache

/// Opaque blobs on disk, keyed by a string, expiring by file age.
final class DiskCache: Sendable {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// `~/Library/Caches/SFEcho/<name>` (inside the app's container on iOS).
    static func inCaches(_ name: String) -> DiskCache? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return DiskCache(directory: caches.appendingPathComponent("SFEcho", isDirectory: true).appendingPathComponent(name, isDirectory: true))
    }

    private func url(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest).appendingPathExtension("json")
    }

    func read(_ key: String, maxAge: TimeInterval) -> Data? {
        let file = url(for: key)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let modified = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) <= maxAge
        else { return nil }
        return try? Data(contentsOf: file)
    }

    func write(_ key: String, _ data: Data) {
        try? data.write(to: url(for: key), options: .atomic)
    }
}

// MARK: - Client

struct LastFMTrack: Sendable, Equatable {
    var name: String
    var artist: String
    var match: Double?
}

struct LastFMArtist: Sendable, Equatable {
    var name: String
    var match: Double?
}

struct LastFMTag: Sendable, Equatable {
    var name: String
    var count: Int
}

final class LastFMClient: Sendable {
    static let endpoint = URL(string: "https://ws.audioscrobbler.com/2.0/")!
    static let similarityTTL: TimeInterval = 7 * 24 * 3600
    static let tagsTTL: TimeInterval = 30 * 24 * 3600

    let apiKey: String
    private let http: EchoHTTPClient
    private let cache: DiskCache?
    private let limiter: AsyncLimiter
    private let retries: Int
    private let timeout: TimeInterval
    private let backoff: [Duration]

    init(
        apiKey: String, http: EchoHTTPClient = URLSessionHTTPClient(), cache: DiskCache? = DiskCache.inCaches("lastfm"),
        maxConcurrent: Int = 4, retries: Int = 2, timeout: TimeInterval = 8,
        backoff: [Duration] = [.milliseconds(400), .milliseconds(1200)]
    ) {
        self.apiKey = apiKey; self.http = http; self.cache = cache
        self.limiter = AsyncLimiter(limit: maxConcurrent)
        self.retries = retries; self.timeout = timeout; self.backoff = backoff
    }

    // MARK: Typed calls

    /// `track.getSimilar`. `total` is the length of Last.fm's list before dropping incomplete
    /// rows (the web engine ranks against it).
    func similarTracks(artist: String, track: String, limit: Int = 100) async -> (tracks: [LastFMTrack], total: Int) {
        guard let json = await call("track.getsimilar", ["artist": artist, "track": track, "limit": String(limit)], ttl: Self.similarityTTL)
        else { return ([], 0) }
        return Self.parseSimilarTracks(json)
    }

    /// `artist.getSimilar`.
    func similarArtists(artist: String, limit: Int = 20) async -> (artists: [LastFMArtist], total: Int) {
        guard let json = await call("artist.getsimilar", ["artist": artist, "limit": String(limit)], ttl: Self.similarityTTL)
        else { return ([], 0) }
        return Self.parseSimilarArtists(json)
    }

    /// `artist.getTopTags`, raw (unfiltered).
    func topTags(artist: String) async -> [LastFMTag] {
        guard let json = await call("artist.gettoptags", ["artist": artist], ttl: Self.tagsTTL) else { return [] }
        return Self.parseTopTags(json)
    }

    /// Top tags straight from the disk cache, without touching the network. Used by synchronous APIs.
    func cachedTopTags(artist: String) -> [LastFMTag]? {
        guard let data = cache?.read(Self.cacheKey("artist.gettoptags", ["artist": artist]), maxAge: Self.tagsTTL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return Self.parseTopTags(json)
    }

    // MARK: Transport

    static func cacheKey(_ method: String, _ params: [String: String]) -> String {
        let query = params.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.lowercased())" }.joined(separator: "&")
        return "\(method)?\(query)"
    }

    /// Error codes worth retrying: operation failed, service offline, temporarily unavailable, rate limited.
    private static let retryableErrors: Set<Int> = [8, 11, 16, 29]
    /// Valid "no such thing" answers we can cache so we don't keep asking.
    private static let cacheableErrors: Set<Int> = [6]

    private func call(_ method: String, _ params: [String: String], ttl: TimeInterval) async -> [String: Any]? {
        let key = Self.cacheKey(method, params)
        if let data = cache?.read(key, maxAge: ttl) { return Self.decode(data) }

        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "method", value: method)]
            + params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            + [URLQueryItem(name: "api_key", value: apiKey), URLQueryItem(name: "autocorrect", value: "1"),
               URLQueryItem(name: "format", value: "json")]
        guard let url = components.url else { return nil }

        for attempt in 0...retries {
            if attempt > 0 {
                try? await Task.sleep(for: backoff[min(attempt - 1, backoff.count - 1)])
            }
            if Task.isCancelled { return nil }
            await limiter.acquire()
            let result = try? await http.get(url, timeout: timeout)
            await limiter.release()

            guard let result else { continue }  // timeout / offline: retry
            let (data, status) = result
            let json = Self.decode(data)
            if let code = json?["error"] as? Int {
                if Self.retryableErrors.contains(code) { continue }
                if Self.cacheableErrors.contains(code) { cache?.write(key, data) }
                return nil  // bad key, not found, etc.
            }
            if status == 429 || status >= 500 { continue }
            guard (200..<300).contains(status), let json else { return nil }
            cache?.write(key, data)
            return json
        }
        return nil
    }

    private static func decode(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // MARK: Parsing (Last.fm's JSON is XML wearing a costume: one result comes back as an object, numbers as strings)

    static func list(_ value: Any?) -> [[String: Any]] {
        if let array = value as? [[String: Any]] { return array }
        if let object = value as? [String: Any] { return [object] }
        return []
    }

    static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    static func parseSimilarTracks(_ json: [String: Any]) -> (tracks: [LastFMTrack], total: Int) {
        let raw = list((json["similartracks"] as? [String: Any])?["track"])
        let tracks = raw.compactMap { row -> LastFMTrack? in
            guard let name = row["name"] as? String, !name.isEmpty else { return nil }
            let artist = (row["artist"] as? [String: Any])?["name"] as? String ?? (row["artist"] as? String)
            guard let artist, !artist.isEmpty else { return nil }
            return LastFMTrack(name: name, artist: artist, match: number(row["match"]))
        }
        return (tracks, raw.count)
    }

    static func parseSimilarArtists(_ json: [String: Any]) -> (artists: [LastFMArtist], total: Int) {
        let raw = list((json["similarartists"] as? [String: Any])?["artist"])
        let artists = raw.compactMap { row -> LastFMArtist? in
            guard let name = row["name"] as? String, !name.isEmpty else { return nil }
            return LastFMArtist(name: name, match: number(row["match"]))
        }
        return (artists, raw.count)
    }

    static func parseTopTags(_ json: [String: Any]) -> [LastFMTag] {
        list((json["toptags"] as? [String: Any])?["tag"]).compactMap { row in
            guard let name = row["name"] as? String, !name.isEmpty else { return nil }
            return LastFMTag(name: name, count: Int(number(row["count"]) ?? 0))
        }
    }
}

// MARK: - Tag hygiene

enum TagFilter {
    /// Tags that say how someone feels about an artist, not what it sounds like.
    static let junk: Set<String> = [
        "seen live", "seen in concert", "favorites", "favourites", "favorite", "favourite", "my favorite",
        "my favorites", "my favourite", "favorite artists", "favourite artists", "favorite bands", "albums i own",
        "love", "loved", "awesome", "beautiful", "amazing", "cool", "good", "great", "best", "genius", "legend",
        "spotify", "under 2000 listeners", "all", "music", "check out", "my music", "artist", "artists", "band",
        "male vocalists", "female vocalists", "male vocalist", "female vocalist", "vocalists", "singer",
        "usa", "american", "british", "uk", "english", "canadian", "australian", "german", "french", "swedish",
        "fip", "heard on pandora", "favorite songs", "sexy", "epic", "random", "other", "unknown", "j", "x",
    ]

    /// Lower-cased, de-junked, most popular first. `artist` drops tags that are just the artist's name.
    static func clean(_ tags: [LastFMTag], artist: String, limit: Int = 6) -> [String] {
        let artistKey = artist.lowercased()
        var seen = Set<String>()
        var out: [String] = []
        let top = tags.first?.count ?? 0
        for (index, tag) in tags.enumerated() {
            let name = tag.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "  ", with: " ")
            guard !name.isEmpty, name.count <= 24, !junk.contains(name), name != artistKey,
                  !name.contains("seen"), !name.hasPrefix("favo"), !name.hasPrefix("my "),
                  name.rangeOfCharacter(from: .letters) != nil
            else { continue }
            // Last.fm counts are relative (top = 100). Keep the meaningful ones, but always the first few.
            if index >= 3, top > 0, tag.count * 10 < top { continue }
            if seen.insert(name).inserted { out.append(name) }
            if out.count >= limit { break }
        }
        return out
    }
}
