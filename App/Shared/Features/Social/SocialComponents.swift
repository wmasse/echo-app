import SwiftUI
import SFCore
import SFDesign
import SFSocial

// Small pieces shared by the Social sheets.

extension UserProfile {
    /// You, drawn like a friend (so FriendAvatar works for "your card").
    var asFriend: Friend {
        Friend(name: displayName.isEmpty ? "You" : displayName, emoji: emoji, colorIndex: colorIndex,
               remoteHandle: handle, preferredService: preferredService)
    }
    var shareName: String { displayName.isEmpty ? "A friend" : displayName }
}

extension LibraryStore {
    /// Friends you've traded songs with most recently first, then pinned, then A–Z.
    var friendsByRecency: [Friend] {
        var last: [UUID: Date] = [:]
        for s in sent { for id in s.friendIDs { last[id] = max(last[id] ?? .distantPast, s.sentAt) } }
        for p in picks { for id in p.friendIDs { last[id] = max(last[id] ?? .distantPast, p.addedAt) } }
        return friends.sorted {
            let a = last[$0.id] ?? .distantPast, b = last[$1.id] ?? .distantPast
            if a != b { return a > b }
            if $0.isPinned != $1.isPinned { return $0.isPinned }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// The friend a share came from: same handle, else the same name.
    func matchSender(name: String, handle: String?) -> Friend? {
        if let handle = handle.map(Handle.normalize), !handle.isEmpty,
           let f = friends.first(where: { $0.remoteHandle.map(Handle.normalize) == handle }) { return f }
        let n = name.trimmingCharacters(in: .whitespaces)
        return friends.first { $0.name.compare(n, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            ?? friends.first { $0.firstName.compare(n, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame && !n.contains(" ") }
    }

    /// A few things you love, for your invite card.
    var inviteFavorites: [MusicItem] {
        picks.filter { $0.reaction == .loved && $0.item.kind == .track }
            .sorted { ($0.rating ?? 0, $0.reactedAt ?? $0.addedAt) > ($1.rating ?? 0, $1.reactedAt ?? $1.addedAt) }
            .prefix(LinkCodec.maxInviteFavorites).map(\.item)
    }
}

/// Who sent this? Matches an existing friend or offers to create one, and lets you correct it.
struct SenderChoice: Equatable {
    enum Kind: Equatable { case existing(UUID), new }
    var kind: Kind
}

struct SenderPicker: View {
    let name: String
    let handle: String?
    let emoji: String?
    @Binding var choice: SenderChoice
    @Environment(LibraryStore.self) private var library

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                Text(subtitle).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: Theme.Space.xs)
            Menu {
                Button { choice = SenderChoice(kind: .new) } label: {
                    Label("Add \(name) as a new friend", systemImage: "person.badge.plus")
                }
                if !library.friends.isEmpty {
                    Section("It's someone you know") {
                        ForEach(library.friendsByRecency) { f in
                            Button(f.name) { choice = SenderChoice(kind: .existing(f.id)) }
                        }
                    }
                }
            } label: {
                Text("Change")
            }
            .menuStyle(.button)
            .buttonStyle(.inline)
            .fixedSize()
            .accessibilityLabel("Change who this is from")
        }
    }

    private var matched: Friend? {
        if case .existing(let id) = choice.kind { return library.friend(id) }
        return nil
    }

    @ViewBuilder private var avatar: some View {
        if let matched {
            FriendAvatar(matched, size: 44)
        } else {
            FriendAvatar(Friend(name: name, emoji: emoji ?? "", colorIndex: (library.friends.count * 5) % 12), size: 44)
        }
    }

    private var title: String { matched.map { "From \($0.name)" } ?? "From \(name)" }
    private var subtitle: String {
        if let matched {
            return matched.remoteHandle.map { "@\($0)" } ?? "One of your friends"
        }
        return handle.map { "@\($0) · new friend" } ?? "Will be added as a new friend"
    }
}

extension SenderChoice {
    @MainActor static func initial(name: String, handle: String?, in library: LibraryStore) -> SenderChoice {
        library.matchSender(name: name, handle: handle).map { SenderChoice(kind: .existing($0.id)) } ?? SenderChoice(kind: .new)
    }

    /// Resolves to a friend ID, creating (or linking) the friend as needed.
    @MainActor
    func resolve(name: String, handle: String?, emoji: String?, colorIndex: Int? = nil,
                 service: MusicService? = nil, in library: LibraryStore) -> UUID {
        switch kind {
        case .existing(let id):
            if let handle, var f = library.friend(id), f.remoteHandle == nil {
                f.remoteHandle = Handle.normalize(handle)
                if f.preferredService == nil { f.preferredService = service }
                library.updateFriend(f)
            }
            return id
        case .new:
            let f = library.addFriend(Friend(
                name: name, emoji: emoji ?? "", colorIndex: colorIndex ?? (library.friends.count * 5) % 12,
                remoteHandle: handle.map(Handle.normalize), preferredService: service))
            return f.id
        }
    }
}

/// A sheet's title bar: an eyebrow, the title and a close glyph. Content sits on the plain ground.
struct SheetHeader: View {
    let eyebrow: String
    let close: () -> Void
    var body: some View {
        HStack {
            Text(eyebrow.uppercased()).font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkSecondary)
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.inline(Theme.inkSecondary))
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close")
        }
    }
}

extension View {
    /// Standard sizing for social sheets on Mac (iOS sheets size themselves).
    func socialSheetFrame() -> some View {
        #if os(macOS)
        frame(minWidth: 440, idealWidth: 480, minHeight: 560, idealHeight: 680)
        #else
        self
        #endif
    }
}
