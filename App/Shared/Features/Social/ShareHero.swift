import SwiftUI
import SFCore
import SFDesign

// The art-forward hero for incoming shares (DESIGN.md "Liner Notes × Gallery"): full-bleed artwork,
// a scrim darkening into it, white type over the bottom — eyebrow, a big heavy title, the friend's note
// in serif — and the actions on one translucent glass strip as white words.
//
// Deliberately named Share* so it can live beside the friends session's ArtHero in the same target;
// once both are merged they can be unified.

struct ShareHero<Badge: View, Strip: View>: View {
    enum Art { case item(MusicItem), mosaic([MusicItem]) }

    var art: Art
    var eyebrow: String
    var title: String
    var subtitle: String?
    var note: String?
    var close: () -> Void
    @ViewBuilder var badge: Badge
    @ViewBuilder var strip: Strip

    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 40

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(minHeight: heroHeight)
            type
        }
        .background { artwork }
        .overlay(alignment: .topTrailing) { closeButton }
        .environment(\.colorScheme, .dark)
    }

    private var heroHeight: CGFloat {
        #if os(iOS)
        440
        #else
        400
        #endif
    }

    private var type: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(spacing: 10) {
                badge
                Text(eyebrow.uppercased())
                    .font(.caption.weight(.semibold))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Text(title)
                .font(.system(size: titleSize, weight: .heavy))
                .tracking(-1)
                .foregroundStyle(.white)
                .lineLimit(3)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(Theme.Typography.meta).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
            }
            if let note, !note.isEmpty {
                Text("“\(note)”")
                    .font(Theme.Typography.editorial.italic())
                    .foregroundStyle(.white.opacity(0.95))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.Space.xxs)
            }
            strip.padding(.top, Theme.Space.s)
        }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .padding(.top, 150)
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.l)
    }

    @ViewBuilder private var artwork: some View {
        ZStack {
            LinearGradient(colors: [fallback, fallback.opacity(0.55), .black], startPoint: .top, endPoint: .bottom)
            switch art {
            case .item(let item):
                image(item)
            case .mosaic(let items):
                if items.count >= 4 {
                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow { image(items[0]); image(items[1]) }
                        GridRow { image(items[2]); image(items[3]) }
                    }
                } else if let first = items.first {
                    image(first)
                }
            }
            // Top keeps the close glyph legible; bottom is the scrim the type sits on.
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.25)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: .clear, location: 0.25), .init(color: .black.opacity(0.78), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .accessibilityHidden(true)
    }

    private func image(_ item: MusicItem) -> some View {
        Color.clear.overlay {
            AsyncImage(url: item.artworkURL, transaction: Transaction(animation: Theme.Motion.smooth)) { phase in
                if case .success(let image) = phase { image.resizable().scaledToFill() } else { item.tint.opacity(0.6) }
            }
        }
        .clipped()
    }

    private var fallback: Color {
        switch art {
        case .item(let item): item.tint
        case .mosaic(let items): items.first?.tint ?? Theme.accent
        }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .glassEffect(.clear.interactive(), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Close")
        .padding(.top, Theme.Space.s)
        .padding(.trailing, Theme.Space.s)
    }
}

extension ShareHero where Badge == EmptyView {
    init(art: Art, eyebrow: String, title: String, subtitle: String? = nil, note: String? = nil,
         close: @escaping () -> Void, @ViewBuilder strip: () -> Strip) {
        self.init(art: art, eyebrow: eyebrow, title: title, subtitle: subtitle, note: note, close: close,
                  badge: { EmptyView() }, strip: strip)
    }
}

/// The hero's actions on one glass capsule, as white words separated by faint dots.
struct ShareHeroStrip<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 0) { content }
            .buttonStyle(ShareHeroWordStyle())
            .padding(.horizontal, 3)
            .frame(height: 44)
            .glassEffect(.clear.interactive(), in: Capsule())
            .fixedSize()
    }
}

struct ShareHeroDot: View {
    var body: some View {
        Text("·").font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.45)).accessibilityHidden(true)
    }
}

struct ShareHeroWordStyle: ButtonStyle {
    var emphasized = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.5 : 1)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

/// A friend's avatar with a white ring, for the hero's eyebrow row.
struct ShareHeroAvatar: View {
    let friend: Friend
    var body: some View {
        FriendAvatar(friend, size: 28).padding(2).background(.white, in: Circle())
    }
}
