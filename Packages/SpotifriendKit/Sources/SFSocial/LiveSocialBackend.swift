import Foundation
import CloudKit
import Observation
import SFCore

/// Links (always work, no server) + the CloudKit online layer (only in team-signed builds with
/// `SFCloudKitEnabled = YES` in Info.plist and an iCloud account).
@MainActor
@Observable
public final class LiveSocialBackend: SocialBackend {
    /// True once CloudKit is configured *and* the iCloud account is available. Observable, so views
    /// reading `SocialCenter.isOnlineAvailable` update when it flips.
    public private(set) var isOnlineAvailable = false
    /// Why online is off, for Settings ("Sign in to iCloud…"). nil when online.
    public private(set) var onlineIssue: SocialError? = .notConfigured
    /// The handle this device has claimed (shared with the share extension via the App Group).
    public private(set) var currentHandle: String?

    @ObservationIgnored private let cloud: SocialCloud?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var inboxRecords: [String: String] = [:]   // pick key → record name
    @ObservationIgnored private var accountObserver: NSObjectProtocol?
    @ObservationIgnored public private(set) var librarySync: LibraryCloudSync?
    /// Which style `link(for:)` returns. Universal links open the app when installed and the web page otherwise.
    @ObservationIgnored public var linkStyle: SocialLinks.Style = .universal

    public init() {
        defaults = UserDefaults(suiteName: LibraryStore.appGroupID) ?? .standard
        currentHandle = defaults.string(forKey: Keys.handle)
        if let container = CloudGate.container() {
            cloud = SocialCloud(container: container)
            onlineIssue = nil
            accountObserver = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refreshAccountStatus() }
            }
            Task { await refreshAccountStatus() }
        } else {
            cloud = nil
        }
    }

    enum Keys {
        static let handle = "social.handle"
        static let seenInbox = "social.seenInbox"
        static let sentRecords = "social.sentInboxRecords"
        static let reactionsSince = "social.reactionsSince"
    }

    public func refreshAccountStatus() async {
        guard let cloud else { isOnlineAvailable = false; onlineIssue = .notConfigured; return }
        let status = try? await cloud.container.accountStatus()
        isOnlineAvailable = status == .available
        onlineIssue = isOnlineAvailable ? nil : .notSignedIn
    }

    // MARK: Links

    public func link(for pick: SharedPick) -> URL { SocialLinks.link(for: pick, style: linkStyle) }
    public func link(for invite: FriendInvite) -> URL { SocialLinks.link(for: invite, style: linkStyle) }
    public func link(for mix: SharedMix) -> URL { SocialLinks.link(for: mix, style: linkStyle) }
    public func parse(_ url: URL) -> IncomingShare? { SocialLinks.parse(url) }

    // MARK: Online layer

    private func online() throws -> SocialCloud {
        guard let cloud else { throw SocialError.notConfigured }
        guard isOnlineAvailable else { throw SocialError.notSignedIn }
        return cloud
    }

    private func myHandle() throws -> String {
        guard let h = currentHandle, !h.isEmpty else { throw SocialError.noHandle }
        return h
    }

    public func claimHandle(_ handle: String, profile: UserProfile) async throws {
        let h = Handle.normalize(handle)
        guard Handle.isValid(h) else { throw SocialError.invalidHandle }
        let cloud = try online()
        try await Self.mapCK { try await cloud.claim(h, profile: profile, previous: self.currentHandle) }
        currentHandle = h
        defaults.set(h, forKey: Keys.handle)
        try? await cloud.subscribeToInbox(handle: h)
    }

    public func send(_ pick: SharedPick, toHandles handles: [String]) async throws {
        let cloud = try online()
        let me = try myHandle()
        let targets = Array(Set(handles.map(Handle.normalize).filter(Handle.isValid)))
        guard !targets.isEmpty else { return }
        var pick = pick
        pick.fromHandle = me
        let written = try await Self.mapCK { try await cloud.send(pick, to: targets, from: me) }
        await pruneSentRecords(adding: written, cloud: cloud)
    }

    public func fetchInbox() async throws -> [SharedPick] {
        let cloud = try online()
        let me = try myHandle()
        let items = try await Self.mapCK { try await cloud.inbox(for: me) }
        let seen = Set(defaults.stringArray(forKey: Keys.seenInbox) ?? [])
        var out: [SharedPick] = []
        for (name, pick) in items where !seen.contains(name) {
            inboxRecords[Self.key(pick)] = name
            out.append(pick)
        }
        return out
    }

    /// Call when an inbox pick was accepted or dismissed, so it doesn't come back on the next sync.
    public func acknowledge(_ pick: SharedPick) {
        guard let name = inboxRecords.removeValue(forKey: Self.key(pick)) else { return }
        var seen = defaults.stringArray(forKey: Keys.seenInbox) ?? []
        seen.append(name)
        defaults.set(Array(seen.suffix(1000)), forKey: Keys.seenInbox)
    }

    public func publishActivity(_ items: [FriendActivity]) async throws {
        let cloud = try online()
        let me = try myHandle()
        try await Self.mapCK { try await cloud.publish(items, handle: me) }
    }

    public func fetchActivity(forHandle handle: String) async throws -> [FriendActivity] {
        let cloud = try online()
        let h = Handle.normalize(handle)
        return try await Self.mapCK { try await cloud.activity(for: h, friendID: SocialCloud.stableUUID("friend|\(h)")) }
    }

    public func react(_ reaction: Reaction, to pick: SharedPick, fromHandle: String) async throws {
        let cloud = try online()
        try await Self.mapCK { try await cloud.react(reaction, to: pick, from: Handle.normalize(fromHandle)) }
    }

    // MARK: Beyond the protocol (used by the Social feature and the shell)

    /// Fetches a linked friend's activity and stores it under their local ID.
    public func refreshActivity(for friend: Friend, in store: LibraryStore) async throws {
        guard let handle = friend.remoteHandle else { return }
        let items = try await fetchActivity(forHandle: handle).map { a -> FriendActivity in
            var a = a; a.friendID = friend.id; return a
        }
        store.replaceActivity(items, for: friend.id)
    }

    /// Reactions linked friends left on things you sent them, newest first, since the last call.
    public func fetchReactions() async throws -> [ReceivedReaction] {
        let cloud = try online()
        let me = try myHandle()
        let since = (defaults.object(forKey: Keys.reactionsSince) as? Date) ?? Date().addingTimeInterval(-SocialCloud.inboxTTL)
        let found = try await Self.mapCK { try await cloud.reactions(to: me, since: since) }
        if let newest = found.map(\.date).max() { defaults.set(newest, forKey: Keys.reactionsSince) }
        return found
    }

    /// Writes friends' reactions onto your "You sent them" history.
    public func applyReactions(to store: LibraryStore) async throws {
        for r in try await fetchReactions() {
            guard let friend = store.friend(handle: r.fromHandle) else { continue }
            if var s = store.sent.last(where: { $0.friendIDs.contains(friend.id) && $0.item.isSameItem(as: r.item) }) {
                s.theirReaction = r.reaction
                store.updateSent(s)
            }
        }
    }

    /// Starts private-database sync of the library across your devices. No-op without CloudKit.
    public func startLibrarySync(store: LibraryStore) {
        guard librarySync == nil, let sync = LibraryCloudSync(store: store) else { return }
        librarySync = sync
        sync.start()
    }

    // MARK: Helpers

    static func key(_ pick: SharedPick) -> String { "\(pick.item.id)|\(Int(pick.sentAt.timeIntervalSince1970))|\(pick.fromHandle ?? pick.fromName)" }

    /// Inbox items you sent are deleted after the TTL (only their creator may delete them).
    private func pruneSentRecords(adding names: [String], cloud: SocialCloud) async {
        let now = Date().timeIntervalSince1970
        var records = (defaults.dictionary(forKey: Keys.sentRecords) as? [String: Double]) ?? [:]
        for n in names { records[n] = now }
        let expired = records.filter { now - $0.value > SocialCloud.inboxTTL }.map(\.key)
        for n in expired { records[n] = nil }
        defaults.set(records, forKey: Keys.sentRecords)
        await cloud.delete(recordNames: expired)
    }

    /// Turns raw CloudKit errors into sentences people can act on.
    static func mapCK<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch let e as SocialError { throw e } catch let e as CKError {
            switch e.code {
            case .notAuthenticated: throw SocialError.notSignedIn
            case .networkUnavailable, .networkFailure: throw SocialError.server("You're offline. Try again when you're connected.")
            case .quotaExceeded: throw SocialError.server("iCloud is full, so this couldn't be saved.")
            default: throw SocialError.server(e.localizedDescription)
            }
        }
    }
}
