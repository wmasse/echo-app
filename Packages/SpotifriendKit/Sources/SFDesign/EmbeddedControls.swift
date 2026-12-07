import SwiftUI
import SFCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Controls that live inside the page instead of sitting on top of it.

// MARK: - Inline action: tinted words, no box

/// The default button style in the app. Looks like a tinted word/glyph in the flow of the page.
/// Press: sinks slightly and dims. Hover (Mac/iPad pointer): a soft capsule fill appears, so the
/// affordance is revealed exactly when the pointer could use it.
public struct InlineActionStyle: ButtonStyle {
    public var tint: Color
    public var prominent: Bool
    public init(tint: Color = Theme.accent, prominent: Bool = false) { self.tint = tint; self.prominent = prominent }

    public func makeBody(configuration: Configuration) -> some View {
        InlineActionBody(configuration: configuration, tint: tint, prominent: prominent)
    }

    private struct InlineActionBody: View {
        let configuration: Configuration
        let tint: Color
        let prominent: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(prominent ? Theme.Typography.headline : Theme.Typography.meta.weight(.semibold))
                .foregroundStyle(isEnabled ? tint : Theme.inkTertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    Capsule(style: .continuous)
                        .fill(tint.opacity(configuration.isPressed ? 0.16 : (hovering || prominent ? 0.10 : 0)))
                }
                .contentShape(Capsule(style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(Theme.Motion.press, value: configuration.isPressed)
                .animation(Theme.Motion.smooth, value: hovering)
                .onHover { hovering = $0 }
                .frame(minHeight: 44) // HIG touch target, without a visible box
        }
    }
}

public extension ButtonStyle where Self == InlineActionStyle {
    /// `.buttonStyle(.inline)` — tinted text, no box.
    static var inline: InlineActionStyle { InlineActionStyle() }
    static func inline(_ tint: Color, prominent: Bool = false) -> InlineActionStyle { InlineActionStyle(tint: tint, prominent: prominent) }
}

// MARK: - Tactile: content itself is the button (rows, artwork, cards)

/// For rows, artwork tiles and cards that are tappable as a whole. No chrome at all:
/// press sinks + dims; hover brings up a soft raised fill behind the content.
public struct TactileStyle: ButtonStyle {
    public var radius: CGFloat
    public var hoverFill: Bool
    public init(radius: CGFloat = Theme.Radius.card, hoverFill: Bool = true) { self.radius = radius; self.hoverFill = hoverFill }

    public func makeBody(configuration: Configuration) -> some View {
        TactileBody(configuration: configuration, radius: radius, hoverFill: hoverFill)
    }

    private struct TactileBody: View {
        let configuration: Configuration
        let radius: CGFloat
        let hoverFill: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .background {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Theme.hairline.opacity(configuration.isPressed ? 1.4 : (hovering && hoverFill ? 0.8 : 0)))
                        .padding(-8)
                }
                .scaleEffect(configuration.isPressed ? 0.975 : 1)
                .opacity(configuration.isPressed ? 0.85 : 1)
                .animation(Theme.Motion.press, value: configuration.isPressed)
                .animation(Theme.Motion.smooth, value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

public extension ButtonStyle where Self == TactileStyle {
    /// `.buttonStyle(.tactile)` — the content is the button.
    static var tactile: TactileStyle { TactileStyle() }
}

// MARK: - Glyph toggle (reactions, save, pin)

/// An icon that is its own state: outlined when off, filled + tinted when on.
/// Turning on plays a small spring and a haptic.
public struct GlyphToggle: View {
    let symbol: String
    let isOn: Bool
    let tint: Color
    let label: String
    let action: () -> Void

    public init(_ label: String, symbol: String, isOn: Bool, tint: Color = Theme.accent, action: @escaping () -> Void) {
        self.label = label; self.symbol = symbol; self.isOn = isOn; self.tint = tint; self.action = action
    }

    public var body: some View {
        Button(action: {
            if !isOn { Haptics.success() } else { Haptics.tap() }
            action()
        }) {
            Image(systemName: isOn ? filled(symbol) : symbol)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(isOn ? tint : Theme.inkTertiary)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: isOn)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func filled(_ s: String) -> String { s.hasSuffix(".fill") ? s : s + ".fill" }
}

// MARK: - Section header with an inline action

public struct SectionHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let trailing: () -> Trailing

    public init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title; self.subtitle = subtitle; self.trailing = trailing
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typography.title).foregroundStyle(Theme.ink)
                if let subtitle { Text(subtitle).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary) }
            }
            Spacer(minLength: Theme.Space.s)
            trailing()
        }
        .accessibilityElement(children: .contain)
    }
}

public extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) { self.init(title, subtitle: subtitle) { EmptyView() } }
}

// MARK: - Haptics

public enum Haptics {
    @MainActor public static func tap() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
    @MainActor public static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        #endif
    }
    @MainActor public static func selection() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }
}
