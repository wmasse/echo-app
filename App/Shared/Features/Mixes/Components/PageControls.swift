import SwiftUI
import SFCore
import SFDesign

// Controls printed into the page: words you can pick, a dial of tick marks, a sentence that toggles.
// No boxes, no stock switches. Tint marks what you can act on; the selection is ink with an ember rule.

// MARK: - Text segments

/// A segmented control that reads like a line of text. The chosen word is ink with an ember rule under it;
/// the others are quieter but still tinted, so they read as choices.
struct TextSegments<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    var font: Font = Theme.Typography.headline
    var inset: CGFloat = Theme.Space.page
    var accessibilityTitle: String
    let label: (Value) -> String

    @Namespace private var rule
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ accessibilityTitle: String, options: [Value], selection: Binding<Value>, font: Font = Theme.Typography.headline,
         inset: CGFloat = Theme.Space.page, label: @escaping (Value) -> String) {
        self.accessibilityTitle = accessibilityTitle; self.options = options; self._selection = selection
        self.font = font; self.inset = inset; self.label = label
    }

    var body: some View {
        // Sit on one line when it fits (every choice visible); scroll only at large Dynamic Type sizes.
        ViewThatFits(in: .horizontal) {
            row.padding(.horizontal, inset).frame(maxWidth: .infinity, alignment: .leading)
            ScrollView(.horizontal) { row.padding(.horizontal, inset) }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityTitle)
    }

    private var row: some View {
        HStack(spacing: Theme.Space.m) {
            ForEach(options, id: \.self) { option in
                segment(option)
            }
        }
        .fixedSize()
    }

    private func segment(_ option: Value) -> some View {
        let isOn = option == selection
        return Button {
            guard !isOn else { return }
            Haptics.selection()
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.smooth) { selection = option }
        } label: {
            VStack(spacing: 6) {
                Text(label(option))
                    .font(font)
                    .foregroundStyle(isOn ? Theme.ink : Theme.accent.opacity(0.85))
                    .fixedSize()
                ZStack {
                    Capsule().fill(.clear).frame(height: 2.5)
                    if isOn {
                        Capsule().fill(Theme.accent).frame(height: 2.5)
                            .matchedGeometryEffect(id: "rule", in: rule)
                    }
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressSinkStyle())
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// Just the press feedback (sink + dim) with no hover fill, for controls that draw their own state.
struct PressSinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

// MARK: - Dial

/// A slider drawn like a radio dial: a row of tick marks, ember up to the needle, quiet after it.
/// Drag or tap anywhere along it; VoiceOver adjusts it like a stepper.
struct TickDial: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    /// Every n-th tick is taller.
    var majorEvery: Int = 5
    var tint: Color = Theme.accent
    var accessibilityLabel: String
    var accessibilityValue: (Int) -> String = { "\($0)" }

    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var steps: [Int] { Array(stride(from: range.lowerBound, through: range.upperBound, by: step)) }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let count = steps.count
            let spacing = count > 1 ? width / CGFloat(count - 1) : 0
            let index = CGFloat((value - range.lowerBound) / step)
            let needleX = index * spacing

            ZStack(alignment: .leading) {
                Canvas { ctx, size in
                    for (i, v) in steps.enumerated() {
                        let x = CGFloat(i) * spacing
                        let major = ((v - range.lowerBound) / step) % majorEvery == 0
                        let h: CGFloat = major ? 16 : 9
                        let rect = CGRect(x: x - 0.75, y: size.height / 2 - h / 2, width: 1.5, height: h)
                        let lit = x <= needleX + 0.5
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 0.75),
                                 with: .color(lit ? tint.opacity(major ? 0.9 : 0.55) : Theme.inkTertiary.opacity(major ? 0.6 : 0.35)))
                    }
                }
                Capsule()
                    .fill(tint)
                    .frame(width: 3, height: dragging ? 34 : 28)
                    .shadow(color: tint.opacity(0.35), radius: dragging ? 6 : 0)
                    .offset(x: needleX - 1.5)
                    .animation(reduceMotion ? nil : Theme.Motion.press, value: dragging)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        set(fromX: g.location.x, width: width)
                    }
                    .onEnded { _ in dragging = false }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }

    private func set(fromX x: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        let fraction = min(max(x / width, 0), 1)
        let raw = Double(range.lowerBound) + fraction * Double(range.upperBound - range.lowerBound)
        let snapped = Int((raw / Double(step)).rounded()) * step
        let clamped = min(max(snapped, range.lowerBound), range.upperBound)
        if clamped != value {
            value = clamped
            Haptics.selection()
        }
    }
}

// MARK: - Knob row

/// A labelled knob: the name on the left, its current value in the number face on the right,
/// and the control below.
struct KnobRow<Control: View>: View {
    let title: String
    let value: String
    var detail: String?
    @ViewBuilder let control: () -> Control

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                Spacer()
                Text(value)
                    .font(Theme.Typography.headline.monospacedDigit())
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
            }
            .accessibilityHidden(true)
            if let detail {
                Text(detail).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                    .accessibilityHidden(true)
            }
            control()
        }
    }
}

// MARK: - Sentence toggle

/// A whole row that toggles: title + explanation on the left, and on the right a glyph that is its own state
/// (here: friends' avatars that come into colour when on).
struct SentenceToggle<Trailing: View>: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    @ViewBuilder let trailing: (Bool) -> Trailing

    var body: some View {
        Button {
            if !isOn { Haptics.success() } else { Haptics.tap() }
            withAnimation(Theme.Motion.delight) { isOn.toggle() }
        } label: {
            HStack(alignment: .center, spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                    Text(detail).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Theme.Space.s)
                trailing(isOn)
                Text(isOn ? "On" : "Off")
                    .font(Theme.Typography.meta.weight(.semibold))
                    .foregroundStyle(isOn ? Theme.accent : Theme.inkTertiary)
                    .contentTransition(.interpolate)
                    .frame(minWidth: 28, alignment: .trailing)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.tactile)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

// MARK: - Eyebrow

/// The small expanded-caps label above a group ("SEEDS", "HOW IT SOUNDS").
struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(Theme.Typography.eyebrow)
            .tracking(0.6)
            .foregroundStyle(Theme.inkSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Inline "underline" text field

/// A text field that is just text on the page with a hairline rule beneath it.
struct RuledField: View {
    let prompt: String
    @Binding var text: String
    var symbol: String?
    var font: Font = Theme.Typography.body
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: Theme.Space.xs) {
                if let symbol {
                    Image(systemName: symbol).foregroundStyle(Theme.inkTertiary).accessibilityHidden(true)
                }
                TextField(prompt, text: $text)
                    .font(font)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit(onSubmit)
                    .autocorrectionDisabled()
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.inkTertiary)
                            .frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
            }
            .frame(minHeight: 36)
            Rectangle()
                .fill(focused ? Theme.accent.opacity(0.7) : Theme.hairline.opacity(1.6))
                .frame(height: focused ? 1.5 : 1)
                .animation(Theme.Motion.smooth, value: focused)
        }
    }
}
