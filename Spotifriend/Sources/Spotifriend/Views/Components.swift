import AppKit
import SwiftUI

// MARK: - Avatars & artwork

struct PersonAvatar: View {
    let person: Person
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            Circle().fill(person.color.gradient)
            if !person.emoji.isEmpty {
                Text(person.emoji).font(.system(size: size * 0.55))
            } else {
                Text(person.initials)
                    .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(person.name)
    }
}

struct ArtworkView: View {
    let url: URL?
    let kind: ItemKind
    var size: CGFloat = 44

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: kind.symbol)
                        .font(.system(size: size * 0.38))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(kind == .artist
            ? AnyShape(Circle())
            : AnyShape(RoundedRectangle(cornerRadius: max(4, size * 0.12), style: .continuous)))
        .shadow(color: .black.opacity(size > 60 ? 0.2 : 0), radius: 8, y: 3)
    }
}

struct KindBadge: View {
    let kind: ItemKind

    var body: some View {
        Text(kind.label.uppercased())
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
            .foregroundStyle(.secondary)
    }
}

/// "Maya & Jake" with their avatars stacked.
struct PeopleCredit: View {
    let ids: [UUID]
    var avatarSize: CGFloat = 16
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let people = library.people(ids)
        HStack(spacing: 5) {
            HStack(spacing: -avatarSize * 0.35) {
                ForEach(people.prefix(3)) { person in
                    PersonAvatar(person: person, size: avatarSize)
                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                }
            }
            Text(Self.names(people))
                .lineLimit(1)
        }
    }

    static func names(_ people: [Person]) -> String {
        switch people.count {
        case 0: return "Unknown"
        case 1: return people[0].name
        case 2: return "\(people[0].firstName) & \(people[1].firstName)"
        default: return "\(people[0].firstName), \(people[1].firstName) +\(people.count - 2)"
        }
    }
}

// MARK: - Person chips

struct PersonChip: View {
    let person: Person
    var isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                PersonAvatar(person: person, size: 18)
                Text(person.name).lineLimit(1)
                if isOn { Image(systemName: "checkmark").font(.caption2.weight(.bold)) }
            }
            .padding(.leading, 3)
            .padding(.trailing, 9)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(isOn ? AnyShapeStyle(person.color.opacity(0.28)) : AnyShapeStyle(.quaternary.opacity(0.6)))
            )
            .overlay(Capsule().strokeBorder(isOn ? person.color : .clear, lineWidth: 1.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Flow layout

/// Lays views out left-to-right, wrapping onto new lines (like tags).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > maxWidth, !row.indices.isEmpty {
                let nextY = row.y + row.height + lineSpacing
                rows.append(Row(indices: [index], y: nextY, width: size.width, height: size.height))
                continue
            }
            row.indices.append(index)
            row.width = needed
            row.height = max(row.height, size.height)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

// MARK: - Reaction & library controls

struct ReactionMenu: View {
    let rec: Recommendation
    @Environment(LibraryStore.self) private var library

    var body: some View {
        Menu {
            ForEach(Reaction.allCases, id: \.self) { reaction in
                Button {
                    library.setReaction(reaction, for: rec.id)
                } label: {
                    Label(reaction.label, systemImage: reaction.symbol)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: rec.reaction.symbol)
                Text(rec.reaction.shortLabel)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(rec.reaction == .unheard ? AnyShapeStyle(.secondary) : AnyShapeStyle(rec.reaction.color))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(rec.reaction == .unheard ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(rec.reaction.color.opacity(0.15)))
            )
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("How did it land? (\(rec.reaction.label))")
    }
}

/// The heart: whether this is saved in your Spotify library.
struct SpotifySaveButton: View {
    let item: MusicItem
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router

    var body: some View {
        let saved = spotify.savedInLibrary[item.uri] ?? false
        Button {
            Task {
                do {
                    try await spotify.setSaved(!saved, uri: item.uri)
                    router.show(saved ? "Removed from your Spotify library" : "Saved to your Spotify library",
                                symbol: saved ? "heart.slash" : "heart.fill")
                } catch {
                    router.show(error: error)
                }
            }
        } label: {
            Image(systemName: saved ? "heart.fill" : "heart")
                .foregroundStyle(saved ? Color.green : Color.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(saved ? "In your Spotify library. Click to remove." : "Save to your Spotify library")
        .opacity(spotify.isSignedIn && SpotifyClient.canSave(item) ? 1 : 0)
        .disabled(!spotify.isSignedIn || !SpotifyClient.canSave(item))
    }
}

// MARK: - Actions

/// Play / queue / open / copy, with friendly feedback. Used by rows, menus and headers.
@MainActor
struct MusicActions {
    let spotify: SpotifyClient
    let router: AppRouter

    func play(_ items: [MusicItem]) {
        guard let first = items.first else { return }
        guard spotify.isSignedIn else {
            SpotifyClient.openInSpotify(first)
            return
        }
        Task {
            do {
                switch try await spotify.play(items) {
                case .playing(let device):
                    if let device { router.show("Playing on \(device)", symbol: "play.circle.fill") }
                case .openedInSpotify:
                    router.show("Opened in Spotify. Press play there to start.", symbol: "arrow.up.forward.app")
                }
            } catch {
                router.show(error: error, title: "Couldn't play that")
            }
        }
    }

    func queue(_ item: MusicItem) {
        Task {
            do {
                try await spotify.addToQueue(item)
                router.show("Added “\(item.name)” to your queue", symbol: "text.line.last.and.arrowtriangle.forward")
            } catch {
                router.show(error: error, title: "Couldn't queue that")
            }
        }
    }

    func open(_ item: MusicItem) { SpotifyClient.openInSpotify(item) }

    func copyLink(_ item: MusicItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.webURL.absoluteString, forType: .string)
        router.show("Link copied", symbol: "link")
    }
}

// MARK: - Toast

struct ToastOverlay: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        ZStack {
            if let toast = router.toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.symbol).foregroundStyle(.green)
                    Text(toast.text).lineLimit(2)
                    if let title = toast.actionTitle {
                        Button(title) {
                            toast.action?()
                            router.toast = nil
                        }
                        .buttonStyle(.borderless)
                        .fontWeight(.semibold)
                    }
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
                .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
                .padding(.bottom, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
            }
        }
        .animation(.spring(duration: 0.35), value: router.toast?.id)
        .task(id: router.toast?.id) {
            guard let id = router.toast?.id else { return }
            try? await Task.sleep(for: .seconds(4))
            if router.toast?.id == id { router.toast = nil }
        }
    }
}

// MARK: - Small pieces

struct StatPill: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

extension Date {
    var shortDay: String { formatted(.dateTime.month(.abbreviated).day()) }
}
