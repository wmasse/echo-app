import Foundation
import CloudKit
import CryptoKit
import Observation
import SFCore

/// Keeps your own library (friends, picks, sent, mixes, profile) in sync across your devices through
/// your *private* iCloud database.
///
/// Design (why not "upload library.json"): one whole-file record would make every edit on one device
/// overwrite concurrent edits on another, and deletions couldn't be told apart from "not synced yet".
/// Instead every entity is its own record in a custom zone `Library`, driven by `CKSyncEngine`
/// (iOS 17 / macOS 14+), which owns change tokens, push-triggered fetches, batching, retries and
/// account switches:
///
/// - Record types `Friend`, `Pick`, `SentPick`, `Mix`, `Profile`; record name `<type>.<uuid>` (`Profile.me`);
///   one `json` bytes field holding the entity's Codable JSON. Codable keeps the schema in one place (SFCore)
///   and new optional fields sync without a CloudKit schema change.
/// - Local changes are found by observing `LibraryStore` and diffing a SHA-256 per entity against the last
///   synced digest ("shadow"), debounced 1 s. Changed → `.saveRecord`, gone → `.deleteRecord`.
/// - Remote changes are applied to a snapshot and written back with `replaceAll(with:)`; their digests go
///   into the shadow first, so applying them never echoes back up.
/// - Conflicts (`serverRecordChanged`) resolve per entity, local edit wins (it is the newer intent), on top
///   of the server record's change tag. Two devices editing *different* picks never conflict.
/// - Engine state, record system fields and the shadow persist in Application Support.
/// - First sync on a device that already has data uploads it (union). A fresh install just downloads.
public final class LibraryCloudSync: CKSyncEngineDelegate, @unchecked Sendable {
    public static let zoneID = CKRecordZone.ID(zoneName: "Library", ownerName: CKCurrentUserDefaultName)

    @MainActor let store: LibraryStore
    private let container: CKContainer
    @MainActor private var engine: CKSyncEngine?
    @MainActor private var state = Persisted()
    @MainActor private var diffTask: Task<Void, Never>?
    @MainActor private var applyingRemote = false
    private let stateURL: URL

    struct Persisted: Codable {
        var engineState: Data?
        var systemFields: [String: Data] = [:]
        var shadow: [String: String] = [:]
    }

    @MainActor
    public init?(store: LibraryStore) {
        guard let container = CloudGate.container() else { return nil }
        self.store = store
        self.container = container
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Spotifriend", isDirectory: true)
        stateURL = dir.appendingPathComponent("cloud-sync-state.json")
        if let data = try? Data(contentsOf: stateURL), let s = try? JSONDecoder().decode(Persisted.self, from: data) {
            state = s
        }
    }

    /// Starts syncing. Safe to call more than once.
    @MainActor
    public func start() {
        guard engine == nil else { return }
        let serialization = state.engineState.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
        let config = CKSyncEngine.Configuration(database: container.privateCloudDatabase, stateSerialization: serialization, delegate: self)
        let engine = CKSyncEngine(config)
        self.engine = engine
        if serialization == nil {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
        }
        observeStore()
        scheduleDiff(after: .zero)
    }

    /// Pull now (e.g. on app foreground or a remote notification).
    @MainActor
    public func syncNow() async {
        guard let engine else { return }
        try? await engine.fetchChanges()
        try? await engine.sendChanges()
    }

    // MARK: Local → engine

    @MainActor
    private func observeStore() {
        withObservationTracking {
            _ = store.friends; _ = store.picks; _ = store.sent; _ = store.mixes; _ = store.profile
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if !self.applyingRemote { self.scheduleDiff(after: .seconds(1)) }
                self.observeStore()
            }
        }
    }

    @MainActor
    private func scheduleDiff(after delay: Duration) {
        diffTask?.cancel()
        diffTask = Task { @MainActor [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            self?.diff()
        }
    }

    @MainActor
    private func diff() {
        guard let engine else { return }
        let current = Self.entities(of: store.snapshot)
        var changes: [CKSyncEngine.PendingRecordZoneChange] = []
        for (name, entity) in current where state.shadow[name] != entity.digest {
            changes.append(.saveRecord(CKRecord.ID(recordName: name, zoneID: Self.zoneID)))
        }
        for name in state.shadow.keys where current[name] == nil {
            changes.append(.deleteRecord(CKRecord.ID(recordName: name, zoneID: Self.zoneID)))
            state.systemFields[name] = nil
        }
        state.shadow = current.mapValues(\.digest)
        guard !changes.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: changes)
        persist()
    }

    // MARK: Entities

    struct Entity { var type: String; var json: Data; var digest: String }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static func entity<T: Encodable>(_ type: String, _ value: T) -> Entity? {
        guard let json = try? encoder.encode(value) else { return nil }
        return Entity(type: type, json: json, digest: SocialCloud.digest(String(decoding: json, as: UTF8.self)))
    }

    static func entities(of file: LibraryFile) -> [String: Entity] {
        var out: [String: Entity] = [:]
        for f in file.friends { out["Friend.\(f.id.uuidString)"] = entity("Friend", f) }
        for p in file.picks { out["Pick.\(p.id.uuidString)"] = entity("Pick", p) }
        for s in file.sent { out["SentPick.\(s.id.uuidString)"] = entity("SentPick", s) }
        for m in file.mixes { out["Mix.\(m.id.uuidString)"] = entity("Mix", m) }
        out["Profile.me"] = entity("Profile", file.profile)
        return out
    }

    // MARK: CKSyncEngineDelegate

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            let data = try? JSONEncoder().encode(update.stateSerialization)
            await MainActor.run { state.engineState = data; persist() }

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                await MainActor.run { state.shadow = [:]; state.systemFields = [:]; scheduleDiff(after: .zero) }
            case .signOut, .switchAccounts:
                // Keep the local library; forget what we knew about the old account's records.
                await MainActor.run { state = Persisted(); persist() }
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            if changes.deletions.contains(where: { $0.zoneID == Self.zoneID }) {
                // The zone was deleted (e.g. the user cleared iCloud data): re-upload from this device.
                await MainActor.run {
                    state.shadow = [:]; state.systemFields = [:]
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))])
                    scheduleDiff(after: .zero)
                }
            }

        case .fetchedRecordZoneChanges(let changes):
            let saved = changes.modifications.map(\.record)
            let deleted = changes.deletions.map(\.recordID.recordName)
            await MainActor.run { applyRemote(saved: saved, deleted: deleted) }

        case .sentRecordZoneChanges(let sent):
            let saved = sent.savedRecords
            let failed = sent.failedRecordSaves
            await MainActor.run { handleSent(saved: saved, failed: failed, engine: syncEngine) }

        default:
            break
        }
    }

    public func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = context.options.scope
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        let entities = await MainActor.run { Self.entities(of: store.snapshot) }
        let fields = await MainActor.run { state.systemFields }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            guard let entity = entities[recordID.recordName] else {
                // Deleted locally since it was queued.
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
                return nil
            }
            let record = fields[recordID.recordName].flatMap(Self.record(fromSystemFields:))
                ?? CKRecord(recordType: entity.type, recordID: recordID)
            record["json"] = entity.json
            return record
        }
    }

    // MARK: Engine → local

    @MainActor
    private func applyRemote(saved: [CKRecord], deleted: [String]) {
        guard !saved.isEmpty || !deleted.isEmpty else { return }
        var file = store.snapshot
        let decoder = LibraryStore.decoder
        for record in saved {
            let name = record.recordID.recordName
            state.systemFields[name] = Self.systemFields(of: record)
            guard let json = record["json"] as? Data else { continue }
            state.shadow[name] = SocialCloud.digest(String(decoding: json, as: UTF8.self))
            switch record.recordType {
            case "Friend": if let v = try? decoder.decode(Friend.self, from: json) { Self.upsert(v, into: &file.friends) }
            case "Pick": if let v = try? decoder.decode(Pick.self, from: json) { Self.upsert(v, into: &file.picks) }
            case "SentPick": if let v = try? decoder.decode(SentPick.self, from: json) { Self.upsert(v, into: &file.sent) }
            case "Mix": if let v = try? decoder.decode(Mix.self, from: json) { Self.upsert(v, into: &file.mixes) }
            case "Profile": if let v = try? decoder.decode(UserProfile.self, from: json) { file.profile = v }
            default: break
            }
        }
        for name in deleted {
            state.shadow[name] = nil
            state.systemFields[name] = nil
            let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2, let id = UUID(uuidString: parts[1]) else { continue }
            switch parts[0] {
            case "Friend": file.friends.removeAll { $0.id == id }
            case "Pick": file.picks.removeAll { $0.id == id }
            case "SentPick": file.sent.removeAll { $0.id == id }
            case "Mix": file.mixes.removeAll { $0.id == id }
            default: break
            }
        }
        applyingRemote = true
        store.replaceAll(with: file)
        // Normalise the shadow to what the store now encodes (dates round-trip through ISO-8601).
        let now = Self.entities(of: store.snapshot)
        for record in saved where now[record.recordID.recordName] != nil {
            state.shadow[record.recordID.recordName] = now[record.recordID.recordName]?.digest
        }
        persist()
        Task { @MainActor in self.applyingRemote = false }
    }

    @MainActor
    private func handleSent(saved: [CKRecord], failed: [CKSyncEngine.Event.SentRecordZoneChanges.FailedRecordSave], engine: CKSyncEngine) {
        for record in saved { state.systemFields[record.recordID.recordName] = Self.systemFields(of: record) }
        var retry: [CKSyncEngine.PendingRecordZoneChange] = []
        var needsZone = false
        for failure in failed {
            let id = failure.record.recordID
            switch failure.error.code {
            case .serverRecordChanged:
                // Keep our edit, but on top of the server's change tag.
                if let server = failure.error.serverRecord { state.systemFields[id.recordName] = Self.systemFields(of: server) }
                retry.append(.saveRecord(id))
            case .zoneNotFound:
                needsZone = true
                state.systemFields[id.recordName] = nil
                retry.append(.saveRecord(id))
            case .unknownItem:
                state.systemFields[id.recordName] = nil
                retry.append(.saveRecord(id))
            case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .notAuthenticated, .operationCancelled, .requestRateLimited:
                break // the engine retries these itself
            default:
                // Give up on this record until it next changes.
                state.shadow[id.recordName] = nil
            }
        }
        if needsZone { engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.zoneID))]) }
        if !retry.isEmpty { engine.state.add(pendingRecordZoneChanges: retry) }
        persist()
    }

    // MARK: Helpers

    static func upsert<T: Identifiable>(_ value: T, into list: inout [T]) {
        if let i = list.firstIndex(where: { $0.id == value.id }) { list[i] = value } else { list.append(value) }
    }

    static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    static func record(fromSystemFields data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    @MainActor
    private func persist() {
        do {
            try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
        } catch {}
    }
}
