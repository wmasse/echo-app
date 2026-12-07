import SwiftUI
import SFCore
import SFDesign

// MARK: - Art hero

/// The top of an "about one thing" page (a friend, a pick): full-bleed artwork about 45% of the
/// screen, a scrim darkening into it, and white type over the bottom — eyebrow, a big heavy name,
/// a serif line — with the page's actions on one glass strip. Below it the page returns to the ground.
struct ArtHero<Badge: View, Strip: View>: View {
    var item: MusicItem?
    /// Fills the hero when there's no artwork (a friend with no picks yet).
    var fallback: Color
    var eyebrow: String
    var title: String
    var line: String?
    /// Width of the page column below, so the hero's type lines up with it.
    var column: CGFloat = 760
    var artLabel: String?
    var onArtTap: (() -> Void)?
    @ViewBuilder var badge: Badge
    @ViewBuilder var strip: Strip

    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 40

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Holds the hero at ~45% of the visible height; the type can push it taller at big text sizes.
            Color.clear
                .frame(maxWidth: .infinity)
                .containerRelativeFrame(.vertical) { height, _ in max(320, height * 0.45) }
            type
        }
        .background { art }
        .environment(\.colorScheme, .dark)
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
            if let line, !line.isEmpty {
                Text(line)
                    .font(Theme.Typography.editorial)
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            strip
                .padding(.top, Theme.Space.s)
        }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .padding(.top, 140)
        .padding(.bottom, Theme.Space.l)
        .readableColumn(column)
    }

    private var art: some View {
        ZStack {
            LinearGradient(colors: [fallback, fallback.opacity(0.55), .black], startPoint: .top, endPoint: .bottom)
            if let url = item?.artworkURL {
                Color.clear.overlay {
                    AsyncImage(url: url, transaction: Transaction(animation: Theme.Motion.smooth)) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            (item?.tint ?? fallback).opacity(0.6)
                        }
                    }
                }
                .clipped()
            }
            // Top: keeps the back button legible. Bottom: the scrim the type sits on.
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.28)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.7), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .contentShape(Rectangle())
        .onTapGesture { onArtTap?() }
        .accessibilityElement()
        .accessibilityLabel(artLabel ?? "")
        .accessibilityHidden(onArtTap == nil)
        .accessibilityAddTraits(onArtTap == nil ? [] : .isButton)
        .accessibilityAction { onArtTap?() }
        // Pulling down past the top stretches the art instead of showing a gap.
        .visualEffect { content, proxy in
            let pull = max(0, proxy.frame(in: .scrollView(axis: .vertical)).minY)
            return content.scaleEffect(pull > 0 ? 1 + pull / max(proxy.size.height, 1) : 1, anchor: .bottom)
        }
    }
}

// MARK: - Glass strip

/// The hero's actions, together on one translucent capsule as white words, never separate pills.
struct HeroStrip<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .buttonStyle(HeroWordStyle())
            .padding(.horizontal, 3)
            .frame(height: 44)
            .glassEffect(.clear.interactive(), in: Capsule())
            .fixedSize()
    }
}

/// A faint dot between words on the strip.
struct HeroStripDot: View {
    var body: some View {
        Text("·")
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.white.opacity(0.45))
            .accessibilityHidden(true)
    }
}

/// White words printed on the glass strip.
struct HeroWordStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .heroWord()
            .opacity(configuration.isPressed ? 0.5 : 1)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

extension View {
    /// The type and target size of a word on the glass strip (also used for a Menu's label).
    func heroWord() -> some View {
        font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule())
    }
}

/// The "•••" at the end of a strip: a menu of the less frequent actions.
struct HeroMoreMenu<Items: View>: View {
    @ViewBuilder var items: Items

    var body: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .heroWord()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("More")
    }
}

// MARK: - Page chrome around a hero

extension View {
    /// Lets the hero run under the navigation bar: white back button over the art, the title
    /// fading in once the hero has scrolled away.
    func heroChrome(title: String, heroVisible: Binding<Bool>) -> some View {
        self
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.contentInsets.top < g.containerSize.height * 0.45 - 110
            } action: { _, visible in
                withAnimation(Theme.Motion.smooth) { heroVisible.wrappedValue = visible }
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .opacity(heroVisible.wrappedValue ? 0 : 1)
                        .accessibilityHidden(heroVisible.wrappedValue)
                }
            }
            .toolbarColorScheme(heroVisible.wrappedValue ? .dark : nil, for: .navigationBar)
            .scrollEdgeEffectHidden(heroVisible.wrappedValue, for: .top)
            #endif
    }
}

/// A friend's avatar with a white ring, for the hero's eyebrow row.
struct HeroAvatar: View {
    let friend: Friend
    var body: some View {
        FriendAvatar(friend, size: 28)
            .padding(2)
            .background(.white, in: Circle())
    }
}
