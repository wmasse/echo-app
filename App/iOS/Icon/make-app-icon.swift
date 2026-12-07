#!/usr/bin/env swift
// Draws the Echo app icon: the Echo rings on warm ember, with a friend's dot on a ring
// ("someone's signal reaching you"). Run from the repo root:
//   swift App/iOS/Icon/make-app-icon.swift
// Writes the iOS icon (full-bleed 1024, the system masks it) and every macOS size (rounded
// "squircle" with margin and shadow, per the macOS icon grid).
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

enum Variant { case light, dark, tinted }

/// Draws the artwork into `rect` of `ctx` (the art is resolution-independent).
/// light: rings in paper on ember. dark ("Gallery"): ember rings on near-black.
/// tinted: greyscale on black, for the system to tint (iOS tinted home screens).
func drawArt(_ ctx: CGContext, in rect: CGRect, variant: Variant = .light) {
    let s = rect.width / 1024
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let center = CGPoint(x: rect.midX - 14 * s, y: rect.midY - 14 * s)
    switch variant {
    case .light:
        // Ember ground: lighter, warmer top-left to deeper bottom-right, with a soft bloom behind the rings.
        let ground = CGGradient(colorsSpace: space, colors: [rgb(0xF08A4B), rgb(0xE0602A), rgb(0xB83E18)] as CFArray, locations: [0, 0.55, 1])!
        ctx.drawLinearGradient(ground, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
        let bloom = CGGradient(colorsSpace: space, colors: [rgb(0xFFE3C8, 0.45), rgb(0xFFE3C8, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(bloom, startCenter: center, startRadius: 0, endCenter: center, endRadius: 520 * s, options: [])
    case .dark:
        ctx.setFillColor(rgb(0x0C0C0E))
        ctx.fill(rect)
        let glow = CGGradient(colorsSpace: space, colors: [rgb(0xFF7A45, 0.22), rgb(0xFF7A45, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: 540 * s, options: [])
    case .tinted:
        ctx.setFillColor(rgb(0x000000))
        ctx.fill(rect)
    }

    let ringColor: Int = switch variant { case .light: 0xFBF3EA; case .dark: 0xFF7A45; case .tinted: 0xFFFFFF }
    let rings: [(r: CGFloat, w: CGFloat, a: CGFloat)] = [(150, 44, 0.95), (262, 38, 0.62), (374, 32, 0.34)]
    for ring in rings {
        ctx.setStrokeColor(rgb(ringColor, ring.a))
        ctx.setLineWidth(ring.w * s)
        let r = ring.r * s
        ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }
    // The source: a solid dot.
    let dot: CGFloat = 70 * s
    ctx.setFillColor(rgb(ringColor))
    ctx.fillEllipse(in: CGRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2))

    // A friend: a dot riding the middle ring, up and to the right.
    let angle: CGFloat = .pi / 4.2
    let fr: CGFloat = 262 * s
    let fc = CGPoint(x: center.x + cos(angle) * fr, y: center.y + sin(angle) * fr)
    let fd: CGFloat = 58 * s
    let (fill, rim): (Int, Int) = switch variant {
    case .light: (0x2A1710, 0xFBF3EA)
    case .dark: (0xF4F2EE, 0x0C0C0E)
    case .tinted: (0xFFFFFF, 0x000000)
    }
    ctx.setFillColor(rgb(fill))
    ctx.fillEllipse(in: CGRect(x: fc.x - fd, y: fc.y - fd, width: fd * 2, height: fd * 2))
    ctx.setStrokeColor(rgb(rim))
    ctx.setLineWidth(14 * s)
    ctx.strokeEllipse(in: CGRect(x: fc.x - fd, y: fc.y - fd, width: fd * 2, height: fd * 2))
}

func image(size: Int, opaque: Bool = false, draw: (CGContext, CGRect) -> Void) -> CGImage {
    // The App Store rejects iOS icons with an alpha channel; macOS icons need one (rounded corners + shadow).
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue)!
    ctx.interpolationQuality = .high
    draw(ctx, CGRect(x: 0, y: 0, width: size, height: size))
    return ctx.makeImage()!
}

func write(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(path)")
}

/// iOS: opaque, full bleed.
func iosIcon(_ size: Int, _ variant: Variant = .light) -> CGImage {
    image(size: size, opaque: true) { ctx, rect in drawArt(ctx, in: rect, variant: variant) }
}

/// macOS: 824/1024 rounded square, centred, with a soft drop shadow (Big Sur+ icon grid).
func macIcon(_ size: Int) -> CGImage {
    image(size: size) { ctx, rect in
        let s = CGFloat(size) / 1024
        let body = CGRect(x: 100 * s, y: 100 * s + 10 * s, width: 824 * s, height: 824 * s)
        let path = CGPath(roundedRect: body, cornerWidth: 185 * s, cornerHeight: 185 * s, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 28 * s, color: rgb(0x000000, 0.32))
        ctx.addPath(path)
        ctx.setFillColor(rgb(0xE0602A))
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        drawArt(ctx, in: body)
        ctx.restoreGState()
    }
}

let root = FileManager.default.currentDirectoryPath
write(iosIcon(1024), to: "\(root)/App/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")
write(iosIcon(1024, .dark), to: "\(root)/App/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024-dark.png")
write(iosIcon(1024, .tinted), to: "\(root)/App/iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-1024-tinted.png")
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = pt * scale
    write(macIcon(px), to: "\(root)/App/macOS/Assets.xcassets/AppIcon.appiconset/icon_\(pt)x\(pt)@\(scale)x.png")
}
