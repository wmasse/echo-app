import CryptoKit
import Foundation
import Security

// MARK: - PKCE

/// Proof Key for Code Exchange: lets an app sign in with only a Client ID (no secret).
enum PKCE {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func makeVerifier(length: Int = 64) -> String {
        var rng = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet.randomElement(using: &rng)! })
    }

    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - URL encoding

private let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

extension String {
    /// Strict RFC 3986 encoding (so `spotify:track:…` becomes `spotify%3Atrack%3A…`).
    var urlEncoded: String { addingPercentEncoding(withAllowedCharacters: unreserved) ?? self }
}

func encodeQuery(_ items: [(String, String)]) -> String {
    items.map { "\($0.0.urlEncoded)=\($0.1.urlEncoded)" }.joined(separator: "&")
}

func makeURL(_ base: String, _ query: [(String, String)]) -> URL? {
    URL(string: query.isEmpty ? base : base + "?" + encodeQuery(query))
}

// MARK: - Keychain

/// Generic-password Keychain items under the app's service name.
enum Keychain {
    static let service = "app.spotifriend"

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    static func read(_ account: String) -> Data? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecMissingEntitlement {
            // Unsigned Mac builds can't use the data-protection keychain: fall back to the login keychain.
            query[kSecUseDataProtectionKeychain as String] = nil
            status = SecItemCopyMatching(query as CFDictionary, &out)
        }
        guard status == errSecSuccess else { return nil }
        return out as? Data
    }

    @discardableResult
    static func write(_ data: Data, account: String) -> Bool {
        if write(data, query: baseQuery(account)) { return true }
        var legacy = baseQuery(account)
        legacy[kSecUseDataProtectionKeychain as String] = nil
        return write(data, query: legacy)
    }

    private static func write(_ data: Data, query: [String: Any]) -> Bool {
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
        var legacy = baseQuery(account)
        legacy[kSecUseDataProtectionKeychain as String] = nil
        SecItemDelete(legacy as CFDictionary)
    }
}

// MARK: - Decoding helpers

/// Decodes an element if it can, or nil if it's null or malformed, instead of failing the whole response.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

extension Array where Element: Hashable {
    /// Removes later duplicates, keeping the first occurrence's order.
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

enum ISODate {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let plain = ISO8601DateFormatter()

    static func parse(_ s: String) -> Date? {
        withFraction.date(from: s) ?? plain.date(from: s)
    }
}

// MARK: - HTTP

enum HTTP {
    /// Shared session for keyless public APIs.
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.requestCachePolicy = .useProtocolCachePolicy
        config.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 32 << 20)
        return URLSession(configuration: config)
    }()

    static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    struct Failure: Error { let status: Int; let body: Data; let retryAfter: Double? }

    static func get(_ url: URL, session: URLSession = HTTP.session, headers: [String: String] = [:]) async throws -> Data {
        var request = URLRequest(url: url)
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Failure(status: status, body: data, retryAfter: http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
        }
        return data
    }
}

/// Where SFProviders keeps its small caches (match results, song.link answers).
enum ProviderCache {
    static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("app.spotifriend.providers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}

/// The storefront/country code for keyless catalog lookups.
enum Storefront {
    static var country: String {
        let code = (Locale.current.region?.identifier ?? "US").lowercased()
        return code.count == 2 && code.allSatisfy(\.isLetter) ? code : "us"
    }
}
