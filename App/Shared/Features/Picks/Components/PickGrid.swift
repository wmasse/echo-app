import SwiftUI
import SFCore
import SFDesign

// MARK: - Grid or list

/// How a collection of picks is shown. Grid is the default; the choice holds across the app.
enum CollectionStyle: String {
    case grid, list
    static let storageKey = "pickCollectionStyle"
}

/// "Grid · List": two words printed into the page, the current one in ink.
struct CollectionStyleToggle: View {
    @Binding var style: CollectionStyle

    var body: some View {
        HStack(spacing: 0) {
            word("Grid", .grid)
            Text("·")
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.inkTertiary)
                .accessibilityHidden(true)
            word("List", .list)
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show picks as")
    }

    private func word(_ title: String, _ value: CollectionStyle) -> some View {
        Button {
            guard style != value else { return }
            Haptics.selection()
            withAnimation(Theme.Motion.smooth) { style = value }
        } label: {
            Text(title)
        }
        .buttonStyle(InlineActionStyle(tint: style == value ? Theme.ink : Theme.inkTertiary))
        .accessibilityAddTraits(style == value ? .isSelected : [])
    }
}

// MARK: - Status

extension Pick {
    /// One word for where this pick stands with you.
    var statusWord: String {
        switch reaction {
        case .unheard: "New"
        case .loved: "Loved"
        case .heard: "Heard"
        case .notForMe: "Passed"
        }
    }

    /// The dot on the art: new picks in the accent, loved ones in the loved colour.
    var statusDotColor: Color? {
        switch reaction {
        case .unheard: Theme.accent
        case .loved: Theme.loved
        default: nil
        }
    }
}

/// A small dot with a ring of the page colour, so it reads on any artwork.
struct StatusDot: View {
    let color: Color
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .padding(2)
            .background(Theme.ground, in: Circle())
            .accessibilityHidden(true)
    }
}

// MARK: - Art tile

/// Square artwork that fills whatever width it's given, with 12pt continuous corners.
struct ArtTileImage: View {
    let item: MusicItem
    var radius: CGFloat = 12

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                AsyncImage(url: item.artworkURL, transaction: Transaction(animation: Theme.Motion.smooth)) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            item.tint.opacity(0.35)
                            Image(systemName: item.kind.symbol)
                                .font(.title3)
                                .foregroundStyle(Theme.inkTertiary)
                        }
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

// MARK: - Grid

/// Picks as a gallery: 3 columns on iPhone, ~140pt tiles on Mac and iPad. Tap opens a pick;
/// while selecting, tap toggles it.
struct PickGrid: View {
    let picks: [Pick]
    var isSelecting = false
    var selection: Binding<Set<UUID>>? = nil

    @Environment(\.horizontalSizeClass) private var sizeClass

    private var columns: [GridItem] {
        #if os(iOS)
        if sizeClass != .regular {
            return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)
        }
        #endif
        return [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 16, alignment: .top)]
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            ForEach(picks) { pick in
                let selected = selection?.wrappedValue.contains(pick.id) ?? false
                PickGridTile(pick: pick, isSelecting: isSelecting, isSelected: selected) {
                    guard let selection else { return }
                    Haptics.selection()
                    if selected { selection.wrappedValue.remove(pick.id) } else { selection.wrappedValue.insert(pick.id) }
                }
            }
        }
    }
}

struct PickGridTile: View {
    @Environment(LibraryStore.self) private var library
    let pick: Pick
    var isSelecting = false
    var isSelected = false
    var onToggle: () -> Void = {}

    var body: some View {
        Group {
            // Selecting: a tap toggles. Otherwise the tile is a link to the pick.
            if isSelecting {
                Button(action: onToggle) { tile }
            } else {
                PickLink(pickID: pick.id) { tile }
            }
        }
        .buttonStyle(TactileStyle(radius: 14, hoverFill: false))
        .contextMenu { PickMenuItems(pick: pick) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtTileImage(item: pick.item)
                .overlay(alignment: .topTrailing) {
                    if let dot = pick.statusDotColor { StatusDot(color: dot).padding(6) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, isSelected ? Theme.accent : .black.opacity(0.25))
                            .shadow(color: .black.opacity(0.3), radius: 3)
                            .padding(6)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .opacity(isSelecting && !isSelected ? 0.75 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(pick.item.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(pick.statusWord)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    private var accessibilityText: String {
        var parts = [pick.item.name, pick.item.artistLine, pick.statusWord]
        let friends = library.friends(pick.friendIDs)
        if !friends.isEmpty { parts.append("from \(joinedNames(friends))") }
        if let r = pick.rating { parts.append("rated \(r.formatted()) stars") }
        return parts.joined(separator: ", ")
    }
}
