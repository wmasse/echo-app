import SwiftUI
import SFCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Artwork

/// Album art with continuous corners, a placeholder tinted by the art's own colour, and an
/// optional soft coloured glow beneath it (the art "lights" the page).
public struct ArtworkView: View {
    let item: MusicItem
    var size: CGFloat
    var radius: CGFloat?
    var glow: Bool

    public init(_ item: MusicItem, size: CGFloat, radius: CGFloat? = nil, glow: Bool = false) {
        self.item = item; self.size = size; self.radius = radius; self.glow = glow
    }

    private var corner: CGFloat {
        if let radius { return radius }
        if item.kind == .artist { return size / 2 }
        return size >= 120 ? Theme.Radius.artLarge : Theme.Radius.art * (size / 56).clamped(0.6, 1.2)
    }

    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    @State private var missing = false

    private var pixels: Int { Int((size * displayScale).rounded(.up)) }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            // Placeholder: the art's own colour, so the page doesn't flash grey while covers arrive.
            LinearGradient(colors: [item.tint.opacity(0.55), item.tint.opacity(0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if missing {
                Image(systemName: item.kind.symbol)
                    .font(.system(size: size * 0.3, weight: .regular))
                    .foregroundStyle(.white.opacity(0.75))
            }
            if let image {
                Image(decorative: image, scale: displayScale)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
        .background {
            if glow {
                shape.fill(item.tint).blur(radius: size * 0.18).opacity(0.55).offset(y: size * 0.08).scaleEffect(0.9)
            }
        }
        .task(id: "\(item.id)|\(item.artworkURL?.absoluteString ?? "")|\(pixels)") {
            if let hit = ArtworkLoader.shared.cached(item, pixels: pixels) {
                image = hit; missing = false; return
            }
            image = nil
            let loaded = await ArtworkLoader.shared.image(for: item, pixels: pixels)
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.smooth) { image = loaded }
            missing = loaded == nil
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Friend avatar

public struct FriendAvatar: View {
    let friend: Friend
    var size: CGFloat
    var ring: Bool

    public init(_ friend: Friend, size: CGFloat = 40, ring: Bool = false) {
        self.friend = friend; self.size = size; self.ring = ring
    }

    public var body: some View {
        ZStack {
            Circle().fill(friend.color.gradient.opacity(0.9))
            if let data = friend.avatarData, let image = PlatformImage.from(data) {
                image.resizable().scaledToFill().clipShape(Circle())
            } else if !friend.emoji.isEmpty {
                Text(friend.emoji).font(.system(size: size * 0.5))
            } else {
                Text(friend.initials)
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            if ring { Circle().strokeBorder(friend.color, lineWidth: 2).padding(-4) }
        }
        .accessibilityLabel(friend.name)
    }
}

/// A row of overlapping avatars ("from Maya & Jordan").
public struct AvatarStack: View {
    let friends: [Friend]
    var size: CGFloat
    public init(_ friends: [Friend], size: CGFloat = 22) { self.friends = friends; self.size = size }
    public var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(friends.prefix(4)) { f in
                FriendAvatar(f, size: size).overlay(Circle().strokeBorder(Theme.ground, lineWidth: 1.5))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(friends.map(\.firstName).joined(separator: ", "))
    }
}

// MARK: - Ambient background

/// A soft wash of a colour at the top of a page that fades into the ground — the page takes on
/// the mood of the friend or the artwork it's about. Kept low-saturation so text stays legible.
public struct AmbientBackground: View {
    let color: Color
    var intensity: Double
    public init(_ color: Color, intensity: Double = 0.35) { self.color = color; self.intensity = intensity }
    public var body: some View {
        ZStack(alignment: .top) {
            Theme.ground
            LinearGradient(colors: [color.opacity(intensity), color.opacity(intensity * 0.35), .clear],
                           startPoint: .top, endPoint: .init(x: 0.5, y: 0.55))
                .blur(radius: 40)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Echo rings (the Echo identity motif)

/// Concentric rings that breathe outward — used while a mix is building and as the Echo mark.
public struct EchoRings: View {
    var color: Color
    var isAnimating: Bool
    var rings: Int
    public init(color: Color = Theme.accent, isAnimating: Bool = true, rings: Int = 4) {
        self.color = color; self.isAnimating = isAnimating; self.rings = rings
    }
    public var body: some View {
        TimelineView(.animation(paused: !isAnimating)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let maxR = min(size.width, size.height) / 2
                for i in 0..<rings {
                    let phase = (t * 0.35 + Double(i) / Double(rings)).truncatingRemainder(dividingBy: 1)
                    let r = maxR * (0.18 + 0.82 * phase)
                    let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                    ctx.stroke(Path(ellipseIn: rect), with: .color(color.opacity((1 - phase) * 0.7)), lineWidth: 1.5)
                }
                let dot = maxR * 0.14
                ctx.fill(Path(ellipseIn: CGRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2)), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Helpers

public struct PlatformImage {
    public static func from(_ data: Data) -> Image? {
        #if canImport(UIKit)
        UIImage(data: data).map { Image(uiImage: $0) }
        #else
        NSImage(data: data).map { Image(nsImage: $0) }
        #endif
    }
}

extension CGFloat {
    func clamped(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { Swift.min(Swift.max(self, lo), hi) }
}

public extension View {
    /// Plain page ground (no cards). Use AmbientBackground for pages about one friend / mix.
    func pageBackground() -> some View { background(Theme.ground.ignoresSafeArea()) }

    /// A quiet grouped surface for when content genuinely needs grouping.
    func surface(radius: CGFloat = Theme.Radius.card) -> some View {
        background(Theme.raised, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
