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
    var cornerRadius: CGFloat?

    private var radius: CGFloat { cornerRadius ?? (size >= 120 ? Theme.Radius.artLarge : Theme.Radius.art) }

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
        .accessibilityLabel("Match score \(score)")
    }
}

// MARK: - Mix tile (grids)

/// A grid tile: square cover filling the column (12pt continuous corners), title, one line under it.
struct MixTile: View {
    let mix: Mix
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let friends = library.friends(mix.purpose.friendIDs)
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        MixCover(mix: mix, size: geo.size.width, cornerRadius: 12)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if !friends.isEmpty {
                        AvatarStack(friends, size: 24).padding(Theme.Space.xs)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(mix.title)
                    .font(Theme.Typography.headline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(subtitle(friends))
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(mix.title). \(mix.purpose.line(friends: friends)). \(mix.countText)")
    }

    private func subtitle(_ friends: [Friend]) -> String {
        if let match = mix.tasteMatch, case .blend = mix.purpose { return "\(match)% match · \(mix.countText)" }
        if friends.isEmpty { return mix.countText }
        return "\(mix.purpose.line(friends: friends)) · \(mix.countText)"
    }
}

// MARK: - Full-bleed hero art

/// Artwork that fills whatever frame it's given (not square): one piece, or a 2×2 mosaic.
struct HeroArt: View {
    let items: [MusicItem]
    var fallback: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            Group {
                if items.count >= 4 {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) { fill(items[0]); fill(items[1]) }
                        HStack(spacing: 0) { fill(items[2]); fill(items[3]) }
                    }
                } else if let first = items.first {
                    fill(first)
                } else {
                    ZStack {
                        fallback.opacity(0.5)
                        EchoRings(color: .white.opacity(0.6), isAnimating: false, rings: 4).padding(h * 0.2)
                    }
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .accessibilityHidden(true)
    }

    private func fill(_ item: MusicItem) -> some View {
        AsyncImage(url: item.artworkURL, transaction: Transaction(animation: Theme.Motion.smooth)) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                item.tint.opacity(0.6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

/// The scrim that lets white type sit on any artwork.
struct HeroScrim: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.0), location: 0.15),
                               .init(color: .black.opacity(0.42), location: 0.5),
                               .init(color: .black.opacity(0.72), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .accessibilityHidden(true)
    }
}

/// One translucent glass capsule holding a hero's actions as white words, with thin dividers between them.
struct GlassActionStrip<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        HStack(spacing: 0) { content() }
            .labelStyle(.titleOnly)
            .buttonStyle(.inline(.white))
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(height: 44)
            .glassEffect(.regular, in: Capsule())
            .environment(\.colorScheme, .dark)
    }
}

/// A hairline between words on the glass strip.
struct StripDivider: View {
    var body: some View {
        Rectangle().fill(.white.opacity(0.3)).frame(width: 1, height: 16).accessibilityHidden(true)
    }
}
