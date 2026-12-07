import SwiftUI
import UniformTypeIdentifiers
import SFCore
import SFDesign

// Share images for stories and link previews, drawn with SwiftUI's ImageRenderer from SFDesign tokens.
//
//   .story     1080 × 1920  Instagram / Snapchat / WhatsApp status
//   .landscape 1200 × 630   link previews, X, iMessage wide
//
// Artwork is downloaded first (ImageRenderer can't wait on AsyncImage), so `render` is async.
// Lives in the app (not SFSocial) because it draws with SFDesign.

enum ShareCardFormat: CaseIterable, Sendable {
    case story, landscape
    var size: CGSize { self == .story ? CGSize(width: 1080, height: 1920) : CGSize(width: 1200, height: 630) }
}

enum ShareCardContent: Sendable {
    /// "Maya put me on to…" (or "Winston thinks you'll love…" when sending).
    case pick(item: MusicItem, eyebrow: String, note: String?, personName: String, personColor: Int)
    case mix(title: String, byName: String, items: [MusicItem], note: String?)
    /// Your taste in one card.
    case taste(name: String, headline: String, tags: [String], items: [MusicItem], stats: [(value: String, label: String)], colorIndex: Int)
}

/// A rendered card, shareable through `ShareLink`.
struct ShareCardImage: Transferable {
    let png: Data
    let cgImage: CGImage
    var image: Image { Image(decorative: cgImage, scale: 1) }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }
            .suggestedFileName("Echo.png")
    }
}

@MainActor
enum ShareCardRenderer {
    static func render(_ content: ShareCardContent, format: ShareCardFormat) async -> ShareCardImage? {
        let urls: [URL] = switch content {
        case .pick(let item, _, _, _, _): [item.artworkURL].compactMap { $0 }
        case .mix(_, _, let items, _): items.prefix(4).compactMap(\.artworkURL)
        case .taste(_, _, _, let items, _, _): items.prefix(5).compactMap(\.artworkURL)
        }
        let art = await loadImages(urls)
        let view = ShareCardView(content: content, format: format, art: art)
            .frame(width: format.size.width, height: format.size.height)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(format.size)
        renderer.scale = 1
        guard let cg = renderer.cgImage, let png = pngData(cg) else { return nil }
        return ShareCardImage(png: png, cgImage: cg)
    }

    static func loadImages(_ urls: [URL]) async -> [URL: CGImage] {
        await withTaskGroup(of: (URL, CGImage?).self) { group in
            for url in Set(urls) {
                group.addTask {
                    guard let (data, _) = try? await URLSession.shared.data(from: url),
                          let source = CGImageSourceCreateWithData(data as CFData, nil),
                          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return (url, nil) }
                    return (url, image)
                }
            }
            var out: [URL: CGImage] = [:]
            for await (url, image) in group { if let image { out[url] = image } }
            return out
        }
    }

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

// MARK: - The card

private struct ShareCardView: View {
    let content: ShareCardContent
    let format: ShareCardFormat
    let art: [URL: CGImage]

    private var isStory: Bool { format == .story }
    /// Everything scales from the card's short side, so both formats share one layout vocabulary.
    private var u: CGFloat { (isStory ? format.size.width : format.size.height) / 100 }

    var body: some View {
        ZStack {
            Color(hex: 0x0C0C0E)
            switch content {
            case let .pick(item, eyebrow, note, name, color):
                pick(item, eyebrow, note, name, color)
            case let .mix(title, by, items, note):
                mix(title, by, items, note)
            case let .taste(name, headline, tags, items, stats, color):
                LinearGradient(colors: [wash.opacity(0.75), wash.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom)
                    .blur(radius: 6 * u)
                taste(name, headline, tags, items, stats, color)
                    .padding(isStory ? 8 * u : 6 * u)
            }
        }
        .foregroundStyle(Color(hex: 0xF4F2EE))
    }

    private var wash: Color {
        switch content {
        case .pick(let item, _, _, _, _): item.tint
        case .mix(_, _, let items, _): items.first?.tint ?? Theme.accent
        case .taste(_, _, _, _, _, let c): Theme.friendColor(c)
        }
    }

    // MARK: Pieces

    private func artwork(_ item: MusicItem, size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.06, style: .continuous)
        return ZStack {
            item.tint.opacity(0.5)
            if let url = item.artworkURL, let cg = art[url] {
                Image(decorative: cg, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: item.kind.symbol).font(.system(size: size * 0.3)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .background(shape.fill(item.tint).blur(radius: size * 0.12).opacity(0.7).offset(y: size * 0.05))
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 3.2 * u, weight: .semibold).width(.expanded))
            .tracking(0.3 * u)
            .foregroundStyle(.white.opacity(0.7))
    }

    private var mark: some View {
        HStack(spacing: 1.6 * u) {
            ZStack {
                ForEach(0..<3) { i in
                    Circle().strokeBorder(.white.opacity(1 - Double(i) * 0.3), lineWidth: 0.35 * u)
                        .frame(width: CGFloat(2 + i * 2) * u, height: CGFloat(2 + i * 2) * u)
                }
            }
            .frame(width: 6 * u, height: 6 * u)
            Text("via Echo").font(.system(size: 3.4 * u, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.85))
    }

    /// Full-bleed art for the art-forward cards: the sharp cover (or a 2×2 mosaic), plus a blurred copy
    /// filling whatever the cover doesn't, so the whole card takes the art's colour.
    private func bleed(_ items: [MusicItem], side: CGFloat) -> some View {
        ZStack {
            if let first = items.first { fill(first).blur(radius: 18 * u).opacity(0.85) }
            Group {
                if items.count >= 4 {
                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow { fill(items[0]).frame(width: side / 2, height: side / 2); fill(items[1]).frame(width: side / 2, height: side / 2) }
                        GridRow { fill(items[2]).frame(width: side / 2, height: side / 2); fill(items[3]).frame(width: side / 2, height: side / 2) }
                    }
                } else if let first = items.first {
                    fill(first)
                }
            }
            .frame(width: side, height: side)
            // Melt the cover's far edge into the blurred backdrop, so there's no seam where it ends.
            .mask(LinearGradient(stops: [.init(color: .white, location: 0.72), .init(color: .clear, location: 1)],
                                 startPoint: isStory ? .top : .leading, endPoint: isStory ? .bottom : .trailing))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isStory ? .top : .leading)
        }
        .clipped()
    }

    private func fill(_ item: MusicItem) -> some View {
        Color.clear.overlay {
            ZStack {
                item.tint
                if let url = item.artworkURL, let cg = art[url] {
                    Image(decorative: cg, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: item.kind.symbol).font(.system(size: 14 * u)).foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .clipped()
    }

    /// The scrim the white type sits on.
    private var scrim: some View {
        Group {
            if isStory {
                LinearGradient(stops: [.init(color: .clear, location: 0.22), .init(color: .black.opacity(0.55), location: 0.42),
                                       .init(color: .black.opacity(0.88), location: 0.6), .init(color: .black.opacity(0.95), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(stops: [.init(color: .clear, location: 0.2), .init(color: .black.opacity(0.7), location: 0.47),
                                       .init(color: .black.opacity(0.9), location: 0.58), .init(color: .black.opacity(0.95), location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
        }
    }

    /// Art-forward card: art bleeds, a scrim, white heavy title and serif note over it.
    private func artCard(_ items: [MusicItem], eyebrow eyebrowText: String, title: String, subtitle: String,
                         note: String?, serifTitle: Bool) -> some View {
        let side = isStory ? format.size.width : format.size.height
        return ZStack(alignment: isStory ? .bottomLeading : .trailing) {
            bleed(items, side: side)
            scrim
            VStack(alignment: .leading, spacing: 0) {
                eyebrow(eyebrowText)
                Text(title)
                    .font(.system(size: (isStory ? 11 : 8.5) * u, weight: serifTitle ? .bold : .heavy, design: serifTitle ? .serif : .default))
                    .tracking(serifTitle ? 0 : -0.25 * u)
                    .lineLimit(isStory ? 3 : 2).minimumScaleFactor(0.5)
                    .padding(.top, 2 * u)
                Text(subtitle).font(.system(size: (isStory ? 4.4 : 4.2) * u)).foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).padding(.top, 1.5 * u)
                if let note, !note.isEmpty {
                    Text("“\(note)”").font(.system(size: (isStory ? 5.6 : 4.6) * u, design: .serif).italic())
                        .lineLimit(isStory ? 4 : 2).padding(.top, (isStory ? 5 : 3) * u)
                }
                mark.padding(.top, (isStory ? 9 : 5) * u)
            }
            .shadow(color: .black.opacity(0.3), radius: 2 * u, y: 0.5 * u)
            .frame(width: isStory ? nil : format.size.width - side * 0.9, alignment: .leading)
            .padding(isStory ? 8 * u : 6 * u)
        }
    }

    // MARK: Pick

    private func pick(_ item: MusicItem, _ eyebrowText: String, _ note: String?, _ name: String, _ color: Int) -> some View {
        artCard([item], eyebrow: eyebrowText, title: item.name, subtitle: item.subtitle, note: note, serifTitle: false)
    }

    // MARK: Mix

    private func mix(_ title: String, _ by: String, _ items: [MusicItem], _ note: String?) -> some View {
        artCard(Array(items.prefix(4)), eyebrow: "A mix from \(by)", title: title,
                subtitle: "\(items.count) songs · \(items.prefix(3).map(\.primaryArtist).formatted(.list(type: .and)))",
                note: note, serifTitle: true)
    }

    // MARK: Taste

    @ViewBuilder
    private func taste(_ name: String, _ headline: String, _ tags: [String], _ items: [MusicItem],
                       _ stats: [(value: String, label: String)], _ color: Int) -> some View {
        let row = HStack(spacing: 2.4 * u) {
            ForEach(Array(items.prefix(isStory ? 4 : 5).enumerated()), id: \.offset) { _, item in
                artwork(item, size: (isStory ? 19 : 14) * u)
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            eyebrow("\(name)'s taste")
            Spacer(minLength: (isStory ? 10 : 3) * u)
            Text(headline).font(.system(size: (isStory ? 9 : 7.5) * u, weight: .semibold, design: .serif))
                .lineLimit(3).minimumScaleFactor(0.6)
            if !tags.isEmpty {
                Text(tags.prefix(5).joined(separator: " · ")).font(.system(size: (isStory ? 4.2 : 3.8) * u))
                    .foregroundStyle(Theme.friendColor(color)).brightness(0.25).padding(.top, 2.5 * u)
            }
            Spacer(minLength: (isStory ? 8 : 3) * u)
            row
            if !stats.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8 * u) {
                    ForEach(Array(stats.prefix(3).enumerated()), id: \.offset) { _, s in
                        VStack(alignment: .leading, spacing: 0.6 * u) {
                            Text(s.value).font(.system(size: (isStory ? 8 : 6) * u, weight: .bold, design: .rounded).monospacedDigit())
                            Text(s.label).font(.system(size: 3.2 * u)).foregroundStyle(.white.opacity(0.65))
                        }
                    }
                }
                .padding(.top, (isStory ? 8 : 3) * u)
            }
            Spacer(minLength: (isStory ? 8 : 2) * u)
            mark
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("Pick story") {
    let item = SampleData.catalog[0]
    return ShareCardView(content: .pick(item: item, eyebrow: "Maya put me on to", note: "the bridge at 2:10", personName: "Maya", personColor: 0),
                         format: .story, art: [:])
        .frame(width: 1080, height: 1920).scaleEffect(0.3).frame(width: 324, height: 576)
}
