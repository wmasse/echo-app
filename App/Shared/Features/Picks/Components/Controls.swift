import SwiftUI
import SFCore
import SFDesign

// Small embedded controls and marks shared by the friends / picks / add-music screens.

// MARK: - Half-star rating

/// Five stars you tap or drag across; half steps. Tapping the current value clears it.
/// VoiceOver: adjustable in half-star steps.
struct RatingStars: View {
    let rating: Double?
    var size: CGFloat = 22
    var onChange: ((Double?) -> Void)?

    @State private var dragValue: Double?
    private var spacing: CGFloat { size * 0.3 }
    private var shown: Double { dragValue ?? rating ?? 0 }
    private var isInteractive: Bool { onChange != nil }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: symbol(for: i))
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(Double(i) - 0.5 <= shown ? (isInteractive ? Theme.accent : Theme.ink) : Theme.inkTertiary)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(minHeight: isInteractive ? 44 : size)
        .contentShape(Rectangle())
        .gesture(drag, including: isInteractive ? .all : .none)
        .animation(Theme.Motion.press, value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rating")
        .accessibilityValue(rating.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) of 5 stars" } ?? "Not rated")
        .accessibilityAdjustableAction { direction in
            guard let onChange else { return }
            let current = rating ?? 0
            switch direction {
            case .increment: onChange(min(current + 0.5, 5))
            case .decrement: onChange(current <= 0.5 ? nil : current - 0.5)
            @unknown default: break
            }
        }
    }

    private func symbol(for i: Int) -> String {
        let v = shown
        if Double(i) <= v { return "star.fill" }
        if Double(i) - 0.5 <= v { return "star.leadinghalf.filled" }
        return "star"
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let next = step(at: value.location.x)
                if next != dragValue { Haptics.selection() }
                dragValue = next
            }
            .onEnded { value in
                let next = step(at: value.location.x)
                dragValue = nil
                // A plain tap on the current value clears it.
                if abs(value.translation.width) < 4, next == rating { onChange?(nil) } else { onChange?(next) }
            }
    }

    private func step(at x: CGFloat) -> Double {
        let total = size * 5 + spacing * 4
        let fraction = Double(max(0, min(x, total)) / total) * 5
        return min(max((fraction * 2).rounded(.up) / 2, 0.5), 5)
    }
}

// MARK: - Filter chips

/// A row of mutually exclusive options that reads as words in the page; the chosen one gets a soft fill.
struct FilterChips<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(options, id: \.value) { option in
                    let isOn = option.value == selection
                    Button(option.label) {
                        Haptics.selection()
                        withAnimation(Theme.Motion.smooth) { selection = option.value }
                    }
                    .buttonStyle(InlineActionStyle(tint: isOn ? Theme.accent : Theme.inkSecondary, prominent: isOn))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, -10) // align the first word's text with the page edge
        }
        .scrollClipDisabled()
    }
}

// MARK: - Hit rate

/// A small ring: how often this friend's picks land. Empty dashed ring when nothing's been reacted to yet.
struct HitRateGlyph: View {
    let hitRate: Double?
    var color: Color = Theme.ink
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle().stroke(Theme.hairline, lineWidth: 3)
            if let hitRate {
                Circle()
                    .trim(from: 0, to: max(0.02, hitRate))
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int((hitRate * 100).rounded()))")
                    .font(.system(size: size * 0.32, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.ink)
            } else {
                Circle().stroke(Theme.inkTertiary, style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
                    .padding(5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hitRate.map { "Hit rate \(Int(($0 * 100).rounded())) percent" } ?? "No hit rate yet")
    }
}

// MARK: - Tags, stats, live dot

/// A quiet, non-interactive word (taste tag). No accent: it's not a control.
struct TagChip: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.inkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.hairline, in: Capsule(style: .continuous))
    }
}

struct StatItem: View {
    let value: String
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(Theme.Typography.number(22))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A gently pulsing green dot: "listening right now".
struct LiveDot: View {
    var size: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(Theme.positive)
            .frame(width: size, height: size)
            .background {
                Circle().fill(Theme.positive.opacity(0.35))
                    .scaleEffect(pulse && !reduceMotion ? 2.4 : 1)
                    .opacity(pulse && !reduceMotion ? 0 : 1)
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { pulse = true }
            }
            .accessibilityLabel("Listening now")
    }
}

// MARK: - Sections

/// One idea per section: a header with its trailing inline action, then the content.
struct PageSection<Content: View, Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.subtitle = subtitle; self.trailing = trailing; self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader(title, subtitle: subtitle, trailing: trailing)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

extension PageSection where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, subtitle: subtitle, trailing: { EmptyView() }, content: content)
    }
}

/// "See all 12" / "Show less" — the navigation word under a long list.
struct SeeAllToggle: View {
    let total: Int
    @Binding var expanded: Bool
    var body: some View {
        Button {
            withAnimation(Theme.Motion.smooth) { expanded.toggle() }
        } label: {
            Label(expanded ? "Show less" : "See all \(total)", systemImage: expanded ? "chevron.up" : "chevron.down")
                .labelStyle(TrailingIconLabelStyle())
        }
        .buttonStyle(.inline)
        .padding(.leading, -10)
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}

/// An empty state that teaches what to do next, with the action right there.
struct TeachingEmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    init(symbol: String, title: String, message: String, @ViewBuilder actions: @escaping () -> Actions) {
        self.symbol = symbol; self.title = title; self.message = message; self.actions = actions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Theme.inkTertiary)
                .padding(.bottom, Theme.Space.xxs)
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.Typography.headline)
                .foregroundStyle(Theme.ink)
            Text(message)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) { actions() }
                .padding(.leading, -10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Space.xs)
    }
}

extension TeachingEmptyState where Actions == EmptyView {
    init(symbol: String, title: String, message: String) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

/// A verb with its glyph, for inline actions.
struct ActionLabel: View {
    let title: String
    let symbol: String
    init(_ title: String, symbol: String) { self.title = title; self.symbol = symbol }
    var body: some View {
        Label(title, systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
    }
}
