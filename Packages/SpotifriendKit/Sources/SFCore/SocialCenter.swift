import Foundation
import Observation

// MARK: - Payloads that travel between people

/// A song (or album…) sent from one person to another. Travels inside a link, so it works
/// with no server at all: iMessage, WhatsApp, AirDrop, anything.
public struct SharedPick: Codable, Hashable, Sendable {
    public var item: MusicItem
    public var fromName: String
    public var fromHandle: String?
    public var fromEmoji: String?
    public var note: String?
    public var sentAt: Date
    public init(item: MusicItem, fromName: String, fromHandle: String? = nil, fromEmoji: String? = nil, note: String? = nil, sentAt: Date = Date()) {
        self.item = item; self.fromName = fromName; self.fromHandle = fromHandle
        self.fromEmoji = fromEmoji; self.note = note; self.sentAt = sentAt
    }
}

/// "Add me on Spotifriend": your card, so a friend can add you with one tap.
public struct FriendInvite: Codable, Hashable, Sendable {
    public var name: String
    public var handle: String?
    public var emoji: String?
    public var colorIndex: Int?
    public var preferredService: MusicService?
    /// A few things you love, so their new "you" page isn't empty.
    public var favorites: [MusicItem]
    public init(name: String, handle: String?, emoji: String?, colorIndex: Int?, preferredService: MusicService?, favorites: [MusicItem] = []) {
        self.name = name; self.handle = handle; self.emoji = emoji; self.colorIndex = colorIndex
        self.preferredService = preferredService; self.favorites = favorites
    }
}

/// A mix shared as a link (Echo's shared mixes).
public struct SharedMix: Codable, Hashable, Sendable {
    public var title: String
    public var fromName: String
    public var fromHandle: String?
    public var items: [MusicItem]
    public var note: String?
    public init(title: String, fromName: String, fromHandle: String?, items: [MusicItem], note: String?) {
        self.title = title; self.fromName = fromName; self.fromHandle = fromHandle; self.items = items; self.note = note
    }
}

/// Anything that can arrive by link.
public enum IncomingShare: Hashable, Sendable {
    case pick(SharedPick)
    case invite(FriendInvite)
    case mix(SharedMix)
    /// A plain Spotify / Apple Music link (e.g. from the share sheet) with optional surrounding text.
    case musicLinks(String)
}

// MARK: - Backend contract (implemented in SFSocial)

@MainActor
public protocol SocialBackend: AnyObject {
    /// Whether the online layer (accounts, live activity, inbox sync) is available — e.g. iCloud signed in.
    var isOnlineAvailable: Bool { get }

    // Links (always work, no server)
    func link(for pick: SharedPick) -> URL
    func link(for invite: FriendInvite) -> URL
    func link(for mix: SharedMix) -> URL
    /// Parses spotifriend:// links, universal links, and raw music links.
    func parse(_ url: URL) -> IncomingShare?

    // Online layer (best effort; throws when unavailable)
    func claimHandle(_ handle: String, profile: UserProfile) async throws
    func send(_ pick: SharedPick, toHandles handles: [String]) async throws
    func fetchInbox() async throws -> [SharedPick]
    /// Publishes what you're listening to / loved, for linked friends' profiles.
    func publishActivity(_ items: [FriendActivity]) async throws
    func fetchActivity(forHandle handle: String) async throws -> [FriendActivity]
    func react(_ reaction: Reaction, to pick: SharedPick, fromHandle: String) async throws
}

// MARK: - Facade

@MainActor
@Observable
public final class SocialCenter {
    /// Shares waiting for you to accept (from links you opened or the online inbox).
    public var pending: [IncomingShare] = []
    public private(set) var isSyncing = false
    public private(set) var lastSyncError: String?
    @ObservationIgnored public let backend: SocialBackend

    public init(backend: SocialBackend) { self.backend = backend }

    public var isOnlineAvailable: Bool { backend.isOnlineAvailable }

    /// Call from onOpenURL / share extension handoff. Returns true if it was ours.
    @discardableResult
    public func handle(_ url: URL) -> Bool {
        guard let share = backend.parse(url) else { return false }
        if !pending.contains(share) { pending.append(share) }
        return true
    }

    public func dismiss(_ share: IncomingShare) { pending.removeAll { $0 == share } }

    public func syncInbox() async {
        guard backend.isOnlineAvailable else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            for pick in try await backend.fetchInbox() where !pending.contains(.pick(pick)) {
                pending.append(.pick(pick))
            }
            lastSyncError = nil
        } catch {
            lastSyncError = error.localizedDescription
        }
    }
}
