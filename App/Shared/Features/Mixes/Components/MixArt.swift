import SwiftUI
import SFCore
import SFDesign

// MARK: - Cover

/// A mix's cover: a 2×2 mosaic of its artwork, or a single piece (a blend's bridge song, or a mix too small
/// for a mosaic). Continuous corners and an optional glow in the mix's colour, like `ArtworkView`.
struct MixCover: View {
    let mix: Mix
    var size: CGFloat
    var glow: Bool = false
    /// A single piece of art to show instead of the mosaic (e.g. a blend's bridge song).
    var feature: MusicItem?

    private var radius: CGFloat { size >= 120 ? Theme.Radius.artLarge : Theme.Radius.art }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let items = mix.coverItems
        Group {
            if let feature {
                ArtworkView(feature, size: size, radius: radius)
            } else if items.count >= 4 {
                let half = size / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) { tile(items[0], half); tile(items[1], half) }
                    HStack(spacing: 0) { tile(items[2], half); tile(items[3], half) }
                }
                .frame(width: size, height: size)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
            } else if let first = items.first {
                ArtworkView(first, size: size, radius: radius)
            } else {
                ZStack {
                    shape.fill(mix.tint.opacity(0.25))
                    EchoRings(color: Theme.inkTertiary, isAnimating: false, rings: 3).padding(size * 0.18)
                }
                .frame(width: size, height: size)
            }
        }
        .background {
            if glow {
                shape.fill(mix.tint).blur(radius: size * 0.18).opacity(0.5).offset(y: size * 0.08).scaleEffect(0.9)
            }
        }
        .accessibilityHidden(true)
    }

    private func tile(_ item: MusicItem, _ side: CGFloat) -> some View {
        ArtworkView(item, size: side, radius: 0)
    }
}

// MARK: - Seed chip

/// A seed song as a chip: its art, its name, and a quiet × to take it out.
struct SeedChip: View {
    let item: MusicItem
    var onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            ArtworkView(item, size: 30, radius: 7)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).font(Theme.Typography.meta.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(item.primaryArtist).font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
            }
            .frame(maxWidth: 150, alignment: .leading)
            if let onRemove {
                Button {
                    Haptics.tap()
                    onRemove()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressSinkStyle())
                .accessibilityLabel("Remove \(item.name)")
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, onRemove == nil ? 14 : 0)
        .frame(minHeight: 44)
        .background(item.tint.opacity(0.16), in: Capsule(style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Source marker

/// Where a track in a mix came from: your library, a new find, a friend's pick (with their face), or a seed.
struct SourceMarker: View {
    let track: MixTrack
    @Environment(LibraryStore.self) private var library

    var body: some View {
        HStack(spacing: 4) {
            switch track.source {
            case .friendPick:
                if let friend = track.friendID.flatMap(library.friend) {
                    FriendAvatar(friend, size: 14)
                    Text(friend.firstName)
                } else {
                    Image(systemName: "person.fill"); Text("Friend pick")
                }
            case .library:
                Image(systemName: "music.note.house"); Text("Library")
            case .discovery:
                Image(systemName: "sparkles"); Text("New")
            case .seed:
                Image(systemName: "smallcircle.filled.circle"); Text("Seed")
            }
        }
        .font(Theme.Typography.caption)
        .foregroundStyle(Theme.inkSecondary)
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    var accessibilityText: String {
        switch track.source {
        case .friendPick: "Picked by \(track.friendID.flatMap(library.friend)?.firstName ?? "a friend")"
        case .library: "From your library"
        case .discovery: "New to you"
        case .seed: "Seed song"
        }
    }
}

/// The Echo score as something felt rather than read: a tiny arc that fills, with the number beside it.
struct EchoScoreMark: View {
    let score: Int
    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Circle().stroke(Theme.hairline.opacity(1.6), lineWidth: 2)
                Circle().trim(from: 0, to: CGFloat(max(0, min(score, 100))) / 100)
                    .stroke(Theme.inkTertiary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 12, height: 12)
            Text("\(score)")
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(Theme.inkTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Echo score \(score)")
    }
}

// MARK: - Mix tile (grids)

struct MixTile: View {
    let mix: Mix
    var side: CGFloat = 160
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let friends = library.friends(mix.purpose.friendIDs)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            MixCover(mix: mix, size: side)
                .overlay(alignment: .bottomLeading) {
                    if !friends.isEmpty {
                        AvatarStack(friends, size: 24).padding(Theme.Space.xs)
                    }
                }
            Text(mix.title)
                .font(.system(.headline, design: .serif))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(subtitle(friends))
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
        .frame(width: side, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(mix.title). \(mix.purpose.line(friends: friends)). \(mix.countText)")
    }

    private func subtitle(_ friends: [Friend]) -> String {
        if let match = mix.tasteMatch, case .blend = mix.purpose { return "\(match)% match · \(mix.countText)" }
        return mix.countText
    }
}
