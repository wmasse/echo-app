import SwiftUI
import Observation
import SFCore
import SFDesign
import SFSocial

// MARK: - Model

@MainActor
@Observable
final class ShareModel {
    struct Row: Identifiable {
        let id = UUID()
        var item: MusicItem
        /// The friend's own words, when this came from a Spotifriend pick link.
        var theirNote: String?
    }

    enum Phase: Equatable { case loading, ready, nothingFound }

    var phase: Phase = .loading
    var rows: [Row] = []
    var selected: [UUID] = []
    /// Friends typed in here that don't exist yet; created on save.
    var newFriends: [String] = []
    var note = ""
    var saving = false
    /// A Spotifriend pick link names its sender; we suggest them.
    var suggestedSender: (name: String, handle: String?, emoji: String?)?

    @ObservationIgnored var finish: ((Bool) -> Void)?
    /// The library as it is right now (re-read at save time, so nothing the app wrote meanwhile is lost).
    let library = LibraryStore()
    private let resolver = PublicMusicResolver()

    var friends: [Friend] {
        var last: [UUID: Date] = [:]
        for p in library.picks { for id in p.friendIDs { last[id] = max(last[id] ?? .distantPast, p.addedAt) } }
        for s in library.sent { for id in s.friendIDs { last[id] = max(last[id] ?? .distantPast, s.sentAt) } }
        return library.friends.sorted {
            let a = last[$0.id] ?? .distantPast, b = last[$1.id] ?? .distantPast
            if a != b { return a > b }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var canSave: Bool { !rows.isEmpty && (!selected.isEmpty || !newFriends.isEmpty) && !saving }

    func resolve(_ text: String) async {
        var rows: [Row] = []
        for share in SocialLinks.shares(in: text) {
            switch share {
            case .pick(let p):
                rows.append(Row(item: p.item, theirNote: p.note))
                if suggestedSender == nil { suggestedSender = (p.fromName, p.fromHandle, p.fromEmoji) }
            case .mix(let m):
                rows.append(contentsOf: m.items.prefix(10).map { Row(item: $0) })
                if suggestedSender == nil { suggestedSender = (m.fromName, m.fromHandle, nil) }
            case .invite, .musicLinks:
                break
            }
        }
        // Show Spotifriend-link items at once, then resolve plain music links.
        self.rows = rows
        if let s = suggestedSender { preselect(s) }
        let resolved = await resolver.items(fromLinksIn: text)
        for item in resolved where !self.rows.contains(where: { $0.item.isSameItem(as: item) }) {
            self.rows.append(Row(item: item))
        }
        phase = self.rows.isEmpty ? .nothingFound : .ready
        // Links don't carry artwork; fill it in.
        for i in self.rows.indices where self.rows[i].item.artworkURL == nil {
            let enriched = await resolver.enrich(self.rows[i].item)
            if i < self.rows.count { self.rows[i].item.merge(enriched) }
        }
    }

    private func preselect(_ s: (name: String, handle: String?, emoji: String?)) {
        let h = s.handle.map(Handle.normalize)
        if let f = library.friends.first(where: { h != nil && $0.remoteHandle.map(Handle.normalize) == h })
            ?? library.friends.first(where: { $0.name.caseInsensitiveCompare(s.name) == .orderedSame }) {
            if !selected.contains(f.id) { selected.append(f.id) }
        } else if !newFriends.contains(s.name) {
            newFriends.append(s.name)
        }
    }

    func toggle(_ id: UUID) {
        if let i = selected.firstIndex(of: id) { selected.remove(at: i) } else { selected.append(id) }
    }

    func addNewFriend(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        if let existing = library.friends.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) {
            if !selected.contains(existing.id) { selected.append(existing.id) }
        } else if !newFriends.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) {
            newFriends.append(n)
        }
    }

    func save() {
        guard canSave else { return }
        saving = true
        library.load()   // pick up anything the app saved while this sheet was open
        var ids = selected.filter { library.friend($0) != nil }
        for name in newFriends {
            let s = suggestedSender
            let isSender = s?.name == name
            let f = library.addFriend(Friend(name: name, emoji: isSender ? (s?.emoji ?? "") : "",
                                             colorIndex: (library.friends.count * 5) % 12,
                                             remoteHandle: isSender ? s?.handle.map(Handle.normalize) : nil))
            ids.append(f.id)
        }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        for row in rows {
            library.add(row.item, from: ids, note: note, theirNote: row.theirNote, source: .shareExtension)
        }
        Haptics.success()
        finish?(true)
    }

    func cancel() { finish?(false) }
}

// MARK: - View

struct ShareRootView: View {
    @Bindable var model: ShareModel
    @State private var newName = ""
    @State private var addingFriend = false
    @FocusState private var focus: Field?
    enum Field { case note, newFriend }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    items
                    friends
                    noteField
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.vertical, Theme.Space.m)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AmbientBackground(model.rows.first?.item.tint ?? Theme.accent, intensity: 0.25))
            .navigationTitle("Who put you on?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: model.cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: model.save).disabled(!model.canSave).fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
    }

    // MARK: Items

    @ViewBuilder private var items: some View {
        switch model.phase {
        case .loading where model.rows.isEmpty:
            HStack(spacing: Theme.Space.s) {
                EchoRings().frame(width: 44, height: 44)
                Text("Finding the song…").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            }
        case .nothingFound:
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("No song here").font(Theme.Typography.title).foregroundStyle(Theme.ink)
                Text("Share a song, album or playlist link from Spotify or Apple Music, or a message that has one.")
                    .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            }
        default:
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                ForEach(model.rows) { row in
                    HStack(spacing: Theme.Space.m) {
                        ArtworkView(row.item, size: model.rows.count == 1 ? 84 : 52, glow: model.rows.count == 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.item.name).font(model.rows.count == 1 ? Theme.Typography.editorial : Theme.Typography.headline)
                                .foregroundStyle(Theme.ink).lineLimit(2)
                            Text(row.item.subtitle).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                            if let n = row.theirNote, !n.isEmpty {
                                Text("“\(n)”").font(Theme.Typography.quote).foregroundStyle(Theme.ink).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                        if let existing = model.library.pick(matching: row.item) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.inkTertiary)
                                .accessibilityLabel("Already in your library from \(model.library.friends(existing.friendIDs).map(\.firstName).joined(separator: ", "))")
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if model.phase == .loading {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    // MARK: Friends

    private var friends: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text("FROM").font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkSecondary)
            FlowLayout(spacing: Theme.Space.xs) {
                ForEach(model.newFriends, id: \.self) { name in
                    chip(Friend(name: name, colorIndex: (model.library.friends.count * 5) % 12), isOn: true, isNew: true) {
                        model.newFriends.removeAll { $0 == name }
                    }
                }
                ForEach(model.friends) { f in
                    chip(f, isOn: model.selected.contains(f.id), isNew: false) {
                        Haptics.selection()
                        model.toggle(f.id)
                    }
                }
                if addingFriend {
                    TextField("Name", text: $newName)
                        .focused($focus, equals: .newFriend)
                        .submitLabel(.done)
                        .onSubmit {
                            model.addNewFriend(newName)
                            newName = ""
                            addingFriend = false
                        }
                        .frame(width: 140)
                        .padding(.vertical, 10).padding(.horizontal, 12)
                        .background(Capsule().fill(Theme.hairline))
                } else {
                    Button {
                        addingFriend = true
                        focus = .newFriend
                    } label: {
                        Label("New friend", systemImage: "plus")
                    }
                    .buttonStyle(.inline)
                }
            }
            if model.library.friends.isEmpty && model.newFriends.isEmpty {
                Text("Add who sent it — next time they'll be right here.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
            }
        }
    }

    private func chip(_ f: Friend, isOn: Bool, isNew: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                FriendAvatar(f, size: 26)
                Text(f.firstName).font(Theme.Typography.meta.weight(isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? Theme.ink : Theme.inkSecondary)
                if isOn {
                    Image(systemName: isNew ? "xmark" : "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                }
            }
            .padding(.leading, 5).padding(.trailing, 12).padding(.vertical, 5)
            .background(Capsule().fill(isOn ? f.color.opacity(0.22) : Theme.hairline))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.tactile)
        .accessibilityLabel(isNew ? "\(f.name), new friend" : f.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Note

    private var noteField: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text("NOTE").font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkSecondary)
            TextField("What they said about it", text: $model.note, axis: .vertical)
                .font(Theme.Typography.quote)
                .lineLimit(1...4)
                .focused($focus, equals: .note)
                .padding(.vertical, Theme.Space.s)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
    }
}

/// Wraps chips onto as many lines as they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].indices.append(i)
            rows[rows.count - 1].width += isFirst ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
