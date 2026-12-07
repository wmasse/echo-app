import Foundation
import CloudKit
import CryptoKit
import SFCore

// MARK: - Errors

public enum SocialError: LocalizedError, Equatable, Sendable {
    case notConfigured
    case notSignedIn
    case noHandle
    case invalidHandle
    case handleTaken(String)
    case unknownHandle(String)
    case senderHasNoHandle
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "Online sharing isn't available in this build. Links still work everywhere."
        case .notSignedIn: "Sign in to iCloud in Settings to use online sharing. Links still work without it."
        case .noHandle: "Choose a handle first, so friends can find you."
        case .invalidHandle: "Handles are 3–24 letters, numbers, dots or underscores."
        case .handleTaken(let h): "@\(h) is taken. Try another."
        case .unknownHandle(let h): "There's no one called @\(h) on Spotifriend yet. Send them a link instead."
        case .senderHasNoHandle: "This pick came by link, so there's no one online to react to. Reply in your chat instead."
        case .server(let m): m
        }
    }
}

// MARK: - Gate

/// Everything CloudKit is behind this gate. `CKContainer(identifier:)` traps when the app isn't signed
/// with the iCloud entitlement, so we only ever touch it when Info.plist says `SFCloudKitEnabled = YES`
/// (set it only in team-signed builds that carry the entitlement).
public enum CloudGate {
    public static let containerIdentifier = "iCloud.app.spotifriend"
    public static let infoPlistKey = "SFCloudKitEnabled"

    public static var isConfigured: Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: infoPlistKey)
        if let b = value as? Bool { return b }
        if let s = value as? String { return ["yes", "true", "1"].contains(s.lowercased()) }
        if let n = value as? NSNumber { return n.boolValue }
        return false
    }

    /// nil unless configured. Never call `CKContainer(identifier:)` anywhere else.
    public static func container() -> CKContainer? {
        isConfigured ? CKContainer(identifier: containerIdentifier) : nil
    }
}

// MARK: - Handles

public enum Handle {
    /// Lowercases, strips a leading @ and whitespace.
    public static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while s.hasPrefix("@") { s.removeFirst() }
        return s
    }

    public static func isValid(_ handle: String) -> Bool {
        let h = normalize(handle)
        guard (3...24).contains(h.count), let first = h.first, first.isLetter || first.isNumber else { return false }
        return h.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "_" || $0 == "." }
    }
}

// MARK: - Public database (handles, inbox, activity, reactions)

/// The public-database half of the online layer.
///
/// Record types (create these indexes in the CloudKit Dashboard → Schema, see Docs/SOCIAL.md):
/// - `Handle`     recordName `h.<handle>` — fields: handle, displayName, emoji, colorIndex, service.
///                Unique because the record name *is* the handle; only its creator can overwrite it.
/// - `InboxItem`  random recordName — fields: toHandle (QUERYABLE), fromHandle, payload (link codec), sentAt (SORTABLE).
/// - `Activity`   recordName `a.<handle>` — one record per person: payload = JSON list of recent
///                listening/loved items, pruned to 14 days / 50 items on every publish.
/// - `Reaction`   recordName `r.<from>.<to>.<item hash>` — fields: toHandle (QUERYABLE), fromHandle,
///                itemKey, item (link codec), reaction, date (SORTABLE). Re-reacting overwrites.
struct SocialCloud: @unchecked Sendable {
    let container: CKContainer
    var db: CKDatabase { container.publicCloudDatabase }

    static let inboxTTL: TimeInterval = 30 * 86_400
    static let activityTTL: TimeInterval = 14 * 86_400
    static let activityCap = 50

    func requireAccount() async throws {
        let status = try await container.accountStatus()
        guard status == .available else { throw SocialError.notSignedIn }
    }

    // MARK: Handle

    func claim(_ handle: String, profile: UserProfile, previous: String?) async throws {
        try await requireAccount()
        let id = CKRecord.ID(recordName: "h.\(handle)")
        let record: CKRecord
        do {
            let existing = try await db.record(for: id)
            guard let creator = existing.creatorUserRecordID?.recordName else { throw SocialError.handleTaken(handle) }
            let me = try await container.userRecordID().recordName
            guard creator == me || creator == CKCurrentUserDefaultName else { throw SocialError.handleTaken(handle) }
            record = existing
        } catch let error as CKError where error.code == .unknownItem {
            record = CKRecord(recordType: "Handle", recordID: id)
        }
        record["handle"] = handle
        record["displayName"] = profile.displayName
        record["emoji"] = profile.emoji
        record["colorIndex"] = profile.colorIndex
        record["service"] = profile.preferredService?.rawValue
        do {
            let result = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged)
            if case .failure(let e) = result.saveResults[id] { throw e }
        } catch let error as CKError where error.code == .serverRecordChanged {
            throw SocialError.handleTaken(handle)
        }
        if let previous, previous != handle {
            _ = try? await db.modifyRecords(saving: [], deleting: [CKRecord.ID(recordName: "h.\(previous)")])
        }
    }

    func handleExists(_ handle: String) async -> Bool {
        (try? await db.record(for: CKRecord.ID(recordName: "h.\(handle)"))) != nil
    }

    // MARK: Inbox

    /// Returns the record names written, so the sender can prune them after the TTL.
    func send(_ pick: SharedPick, to handles: [String], from: String) async throws -> [String] {
        try await requireAccount()
        for h in handles where !(await handleExists(h)) { throw SocialError.unknownHandle(h) }
        let payload = LinkCodec.encode(pick)
        let records = handles.map { h -> CKRecord in
            let r = CKRecord(recordType: "InboxItem")
            r["toHandle"] = h
            r["fromHandle"] = from
            r["payload"] = payload
            r["sentAt"] = Date()
            return r
        }
        let result = try await db.modifyRecords(saving: records, deleting: [])
        for (_, r) in result.saveResults { if case .failure(let e) = r { throw e } }
        return records.map(\.recordID.recordName)
    }

    func inbox(for handle: String) async throws -> [(recordName: String, pick: SharedPick)] {
        try await requireAccount()
        let since = Date().addingTimeInterval(-Self.inboxTTL)
        let query = CKQuery(recordType: "InboxItem",
                            predicate: NSPredicate(format: "toHandle == %@ AND sentAt > %@", handle, since as NSDate))
        query.sortDescriptors = [NSSortDescriptor(key: "sentAt", ascending: false)]
        let (matches, _) = try await db.records(matching: query, resultsLimit: 200)
        return matches.compactMap { id, result in
            guard case .success(let r) = result, let payload = r["payload"] as? String,
                  var pick = try? LinkCodec.decodePick(payload) else { return nil }
            // The record says who sent it; trust that over the payload.
            pick.fromHandle = (r["fromHandle"] as? String) ?? pick.fromHandle
            return (id.recordName, pick)
        }
    }

    func delete(recordNames: [String]) async {
        guard !recordNames.isEmpty else { return }
        _ = try? await db.modifyRecords(saving: [], deleting: recordNames.map { CKRecord.ID(recordName: $0) })
    }

    func subscribeToInbox(handle: String) async throws {
        let inbox = CKQuerySubscription(
            recordType: "InboxItem", predicate: NSPredicate(format: "toHandle == %@", handle),
            subscriptionID: "inbox.\(handle)", options: [.firesOnRecordCreation])
        let info = CKSubscription.NotificationInfo()
        info.title = "New from a friend"
        info.alertBody = "Someone put you on to something. Open Spotifriend to see it."
        info.soundName = "default"
        info.shouldSendContentAvailable = true
        inbox.notificationInfo = info

        let reactions = CKQuerySubscription(
            recordType: "Reaction", predicate: NSPredicate(format: "toHandle == %@", handle),
            subscriptionID: "reactions.\(handle)", options: [.firesOnRecordCreation, .firesOnRecordUpdate])
        let silent = CKSubscription.NotificationInfo()
        silent.shouldSendContentAvailable = true
        reactions.notificationInfo = silent

        _ = try await db.modifySubscriptions(saving: [inbox, reactions], deleting: [])
    }

    // MARK: Activity

    struct WireActivity: Codable {
        var k: String
        var i: WireItem
        var t: Int
        var d: String?
    }

    func publish(_ items: [FriendActivity], handle: String) async throws {
        try await requireAccount()
        let cutoff = Date().addingTimeInterval(-Self.activityTTL)
        let fresh = items.filter { $0.date >= cutoff }.sorted { $0.date > $1.date }.prefix(Self.activityCap)
        let wire = fresh.map { WireActivity(k: $0.kind.rawValue, i: WireItem($0.item), t: Int($0.date.timeIntervalSince1970), d: $0.detail) }
        let id = CKRecord.ID(recordName: "a.\(handle)")
        let record = (try? await db.record(for: id)) ?? CKRecord(recordType: "Activity", recordID: id)
        record["handle"] = handle
        record["payload"] = try JSONEncoder().encode(wire)
        record["updatedAt"] = Date()
        let result = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys)
        if case .failure(let e) = result.saveResults[id] { throw e }
    }

    func activity(for handle: String, friendID: UUID) async throws -> [FriendActivity] {
        try await requireAccount()
        let record: CKRecord
        do { record = try await db.record(for: CKRecord.ID(recordName: "a.\(handle)")) }
        catch let error as CKError where error.code == .unknownItem { return [] }
        guard let data = record["payload"] as? Data,
              let wire = try? JSONDecoder().decode([WireActivity].self, from: data) else { return [] }
        let cutoff = Date().addingTimeInterval(-Self.activityTTL)
        return wire.compactMap { w in
            guard let kind = FriendActivity.Kind(rawValue: w.k) else { return nil }
            let date = Date(timeIntervalSince1970: TimeInterval(w.t))
            guard date >= cutoff else { return nil }
            return FriendActivity(id: Self.stableUUID("\(handle)|\(w.k)|\(w.i.n)|\(w.t)"), friendID: friendID,
                                  kind: kind, item: w.i.model, date: date, detail: w.d)
        }
    }

    // MARK: Reactions

    func react(_ reaction: Reaction, to pick: SharedPick, from: String) async throws {
        try await requireAccount()
        guard let to = pick.fromHandle.map(Handle.normalize), !to.isEmpty else { throw SocialError.senderHasNoHandle }
        let key = pick.item.id
        let id = CKRecord.ID(recordName: "r.\(from).\(to).\(Self.digest(key).prefix(16))")
        let record = (try? await db.record(for: id)) ?? CKRecord(recordType: "Reaction", recordID: id)
        record["toHandle"] = to
        record["fromHandle"] = from
        record["itemKey"] = key
        record["item"] = LinkCodec.encode(SharedPick(item: pick.item, fromName: from, sentAt: pick.sentAt))
        record["reaction"] = reaction.rawValue
        record["date"] = Date()
        let result = try await db.modifyRecords(saving: [record], deleting: [], savePolicy: .changedKeys)
        if case .failure(let e) = result.saveResults[id] { throw e }
    }

    func reactions(to handle: String, since: Date) async throws -> [ReceivedReaction] {
        try await requireAccount()
        let query = CKQuery(recordType: "Reaction",
                            predicate: NSPredicate(format: "toHandle == %@ AND date > %@", handle, since as NSDate))
        query.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        let (matches, _) = try await db.records(matching: query, resultsLimit: 200)
        return matches.compactMap { _, result in
            guard case .success(let r) = result,
                  let from = r["fromHandle"] as? String,
                  let raw = r["reaction"] as? String, let reaction = Reaction(rawValue: raw),
                  let payload = r["item"] as? String, let pick = try? LinkCodec.decodePick(payload) else { return nil }
            return ReceivedReaction(fromHandle: from, item: pick.item, reaction: reaction, date: (r["date"] as? Date) ?? Date())
        }
    }

    // MARK: Helpers

    static func digest(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// A UUID derived from a string, so re-fetching the same activity doesn't churn IDs.
    static func stableUUID(_ s: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(s.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// A linked friend reacted to something you sent them.
public struct ReceivedReaction: Hashable, Sendable {
    public var fromHandle: String
    public var item: MusicItem
    public var reaction: Reaction
    public var date: Date
}
