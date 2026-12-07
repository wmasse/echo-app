import Foundation
import SFCore

/// PLACEHOLDER — the social session replaces this with link codecs + the online layer.
/// Keep the type name and init signature.
@MainActor
public final class LiveSocialBackend: SocialBackend {
    private let mock = MockSocialBackend()
    public init() {}
    public var isOnlineAvailable: Bool { false }
    public func link(for pick: SharedPick) -> URL { mock.link(for: pick) }
    public func link(for invite: FriendInvite) -> URL { mock.link(for: invite) }
    public func link(for mix: SharedMix) -> URL { mock.link(for: mix) }
    public func parse(_ url: URL) -> IncomingShare? { nil }
    public func claimHandle(_ handle: String, profile: UserProfile) async throws { try await mock.claimHandle(handle, profile: profile) }
    public func send(_ pick: SharedPick, toHandles handles: [String]) async throws { try await mock.send(pick, toHandles: handles) }
    public func fetchInbox() async throws -> [SharedPick] { [] }
    public func publishActivity(_ items: [FriendActivity]) async throws {}
    public func fetchActivity(forHandle handle: String) async throws -> [FriendActivity] { [] }
    public func react(_ reaction: Reaction, to pick: SharedPick, fromHandle: String) async throws {}
}
