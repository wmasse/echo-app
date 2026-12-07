import SwiftUI
import SFCore
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The design language: "Liner Notes". See Docs/DESIGN.md for the why.
//
// 1. Content is the control. Artwork, names and rows are what you touch; there are almost no boxed buttons.
// 2. Tint means "you can act on this". The accent colour is used ONLY for interactive text and glyphs,
//    so it works as a signifier even without borders (NN/g: weak signifiers cost attention).
// 3. Glass is for the navigation layer only (tab bar, toolbars, mini player). Content sits on plain ground.
// 4. Curves, air, one accent. Moderate visual complexity, familiar layouts (tab bar / sidebar).
// 5. Everything responds: press = slight sink, hover = soft fill, success = gentle spring + haptic.

public enum Theme {
    // MARK: Colour

    /// The page. Warm paper in light mode, near-black ink in dark mode.
    public static let ground = Color(light: 0xF6F4F0, dark: 0x0C0C0E)
    /// Slightly raised areas (grouped content, hover fills).
    public static let raised = Color(light: 0xFFFFFF, dark: 0x17171A)
    /// Hairlines and quiet fills.
    public static let hairline = Color(light: 0x1C1A17, dark: 0xFFFFFF).opacity(0.08)
    public static let ink = Color(light: 0x1C1A17, dark: 0xF4F2EE)
    public static let inkSecondary = Color(light: 0x1C1A17, dark: 0xF4F2EE).opacity(0.62)
    public static let inkTertiary = Color(light: 0x1C1A17, dark: 0xF4F2EE).opacity(0.42)
    /// The one accent: interactive text and glyphs only.
    public static let accent = Color(light: 0xD9541E, dark: 0xFF7A45)
    public static let loved = Color(light: 0xE0335A, dark: 0xFF5C7F)
    public static let positive = Color(light: 0x2F8F5B, dark: 0x4CC38A)

    /// Friend identity colours: 12 hues at similar perceived lightness, so no friend "shouts".
    public static let friendColors: [Color] = [
        0xE8607A, 0xEE8A4A, 0xD9A928, 0x6DAE5A, 0x3FB39A, 0x2FA7B8,
        0x4C9BE0, 0x5B7BE3, 0x7A68D8, 0xA05CC9, 0xD45B9E, 0xA67C58,
    ].map { Color(hex: $0) }

    public static func friendColor(_ index: Int) -> Color {
        friendColors[((index % friendColors.count) + friendColors.count) % friendColors.count]
    }

    // MARK: Space (4pt grid)

    public enum Space {
        public static let xxs: CGFloat = 4, xs: CGFloat = 8, s: CGFloat = 12, m: CGFloat = 16
        public static let l: CGFloat = 20, xl: CGFloat = 24, xxl: CGFloat = 32, xxxl: CGFloat = 48
        /// Page margin.
        #if os(iOS)
        public static let page: CGFloat = 20
        #else
        public static let page: CGFloat = 28
        #endif
    }

    // MARK: Shape (always continuous corners)

    public enum Radius {
        public static let art: CGFloat = 10, artLarge: CGFloat = 18, card: CGFloat = 22, sheet: CGFloat = 30
    }

    // MARK: Type

    public enum Typography {
        /// Page titles: big, tight, confident.
        public static let display = Font.system(size: 34, weight: .bold, design: .default)
        /// Editorial moments: a friend's note, a mix title. New York serif.
        public static let editorial = Font.system(.title2, design: .serif).weight(.semibold)
        public static let quote = Font.system(.body, design: .serif).italic()
        public static let title = Font.system(.title3, weight: .semibold)
        public static let headline = Font.headline
        public static let body = Font.body
        public static let meta = Font.subheadline
        public static let caption = Font.caption.weight(.medium)
        /// Small caps-like section labels.
        public static let eyebrow = Font.caption.weight(.semibold).width(.expanded)
        /// Numbers in stats: rounded, monospaced digits.
        public static func number(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded).monospacedDigit() }
    }

    // MARK: Motion (springs, tuned by response + damping)

    public enum Motion {
        /// Navigation and layout: no bounce.
        public static let smooth = Animation.spring(response: 0.42, dampingFraction: 1)
        /// Press feedback: fast, firm.
        public static let press = Animation.spring(response: 0.22, dampingFraction: 0.9)
        /// Reactions, success moments: a little life.
        public static let delight = Animation.spring(response: 0.38, dampingFraction: 0.62)
    }
}

// MARK: - Colour helpers

public extension Color {
    init(hex: Int, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }

    /// "#RRGGBB" or "RRGGBB".
    init?(hexString: String?) {
        guard var s = hexString?.trimmingCharacters(in: .whitespaces) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = Int(s, radix: 16) else { return nil }
        self.init(hex: v)
    }

    /// A colour that adapts to light / dark mode.
    init(light: Int, dark: Int) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(Color(hex: dark)) : NSColor(Color(hex: light))
        })
        #endif
    }
}

public extension Friend {
    var color: Color { Theme.friendColor(colorIndex) }
}

public extension MusicItem {
    /// Artwork colour, or a calm neutral.
    var tint: Color { Color(hexString: artworkColorHex) ?? Theme.inkTertiary }
}
