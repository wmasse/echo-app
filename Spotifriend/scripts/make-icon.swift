// Draws the 1024×1024 Spotifriend icon: a green-to-teal squircle with two friends and a music note.
import AppKit

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size: CGFloat = 1024

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Squircle background (Apple's icon grid leaves ~100px margin).
let inset: CGFloat = 100
let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let path = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 28
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor(calibratedRed: 0.08, green: 0.62, blue: 0.36, alpha: 1).setFill()
path.fill()
NSGraphicsContext.restoreGraphicsState()

let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.13, green: 0.84, blue: 0.42, alpha: 1),
    NSColor(calibratedRed: 0.04, green: 0.55, blue: 0.55, alpha: 1),
])!
gradient.draw(in: path, angle: -60)

// Soft highlight on the top half.
let highlight = NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
highlight.draw(in: path, angle: -90)

func drawSymbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, in target: NSRect, alpha: CGFloat = 1) {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.white.withAlphaComponent(alpha)]))
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else { return }
    let s = image.size
    let scale = min(target.width / s.width, target.height / s.height)
    let drawSize = NSSize(width: s.width * scale, height: s.height * scale)
    let origin = NSPoint(x: target.midX - drawSize.width / 2, y: target.midY - drawSize.height / 2)
    image.draw(in: NSRect(origin: origin, size: drawSize))
}

// Two friends, slightly low and left.
drawSymbol("person.2.fill", pointSize: 400, weight: .semibold,
           in: NSRect(x: 165, y: 195, width: 540, height: 395))
// A music note floating above-right, like it's being passed along.
drawSymbol("music.note", pointSize: 300, weight: .bold,
           in: NSRect(x: 640, y: 610, width: 190, height: 235))

NSGraphicsContext.restoreGraphicsState()

let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: outPath))
print("Wrote \(outPath)")
