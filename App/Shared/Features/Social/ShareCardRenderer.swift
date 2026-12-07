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
            .suggestedFileName("Spotifriend.png")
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
            LinearGradient(colors: [wash.opacity(0.75), wash.opacity(0.25), .clear],
                           startPoint: .top, endPoint: .bottom)
                .blur(radius: 6 * u)
            Group {
                switch content {
                case let .pick(item, eyebrow, note, name, color): pick(item, eyebrow, note, name, color)
                case let .mix(title, by, items, note): mix(title, by, items, note)
                case let .taste(name, headline, tags, items, stats, color): taste(name, headline, tags, items, stats, color)
                }
            }
            .padding(isStory ? 8 * u : 6 * u)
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
                    Circle().strokeBorder(Theme.friendColor(1).opacity(1 - Double(i) * 0.3), lineWidth: 0.35 * u)
                        .frame(width: CGFloat(2 + i * 2) * u, height: CGFloat(2 + i * 2) * u)
                }
            }
            .frame(width: 6 * u, height: 6 * u)
            Text("Spotifriend").font(.system(size: 3.4 * u, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.85))
    }

    // MARK: Pick

    @ViewBuilder
    private func pick(_ item: MusicItem, _ eyebrowText: String, _ note: String?, _ name: String, _ color: Int) -> some View {
        if isStory {
            VStack(alignment: .leading, spacing: 0) {
                eyebrow(eyebrowText)
                Spacer(minLength: 6 * u)
                artwork(item, size: 84 * u).frame(maxWidth: .infinity)
                Spacer(minLength: 7 * u)
                Text(item.name).font(.system(size: 8 * u, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                Text(item.subtitle).font(.system(size: 4.2 * u)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).padding(.top, 1.5 * u)
                if let note, !note.isEmpty {
                    Text("“\(note)”").font(.system(size: 5 * u, design: .serif).italic())
                        .lineLimit(4).padding(.top, 5 * u)
                    personLine(name, color).padding(.top, 2.5 * u)
                }
                Spacer(minLength: 6 * u)
                mark
            }
        } else {
            HStack(spacing: 7 * u) {
                artwork(item, size: 82 * u)
                VStack(alignment: .leading, spacing: 2 * u) {
                    eyebrow(eyebrowText)
                    Text(item.name).font(.system(size: 9 * u, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                    Text(item.subtitle).font(.system(size: 4.6 * u)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    if let note, !note.isEmpty {
                        Text("“\(note)”").font(.system(size: 5 * u, design: .serif).italic()).lineLimit(2).padding(.top, 2 * u)
                    }
                    Spacer(minLength: 0)
                    mark
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func personLine(_ name: String, _ color: Int) -> some View {
        HStack(spacing: 2 * u) {
            Circle().fill(Theme.friendColor(color)).frame(width: 3 * u, height: 3 * u)
            Text(name).font(.system(size: 3.8 * u, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
        }
    }

    // MARK: Mix

    private func mosaic(_ items: [MusicItem], size: CGFloat) -> some View {
        let tiles = Array(items.prefix(4))
        let half = size / 2
        return Group {
            if tiles.count >= 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { tile(tiles[0], half); tile(tiles[1], half) }
                    HStack(spacing: 0) { tile(tiles[2], half); tile(tiles[3], half) }
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.06, style: .continuous))
                .background(RoundedRectangle(cornerRadius: size * 0.06, style: .continuous).fill(tiles[0].tint).blur(radius: size * 0.12).opacity(0.6))
            } else if let first = tiles.first {
                artwork(first, size: size)
            } else {
                RoundedRectangle(cornerRadius: size * 0.06, style: .continuous).fill(Theme.accent.opacity(0.4)).frame(width: size, height: size)
            }
        }
    }

    private func tile(_ item: MusicItem, _ size: CGFloat) -> some View {
        ZStack {
            item.tint.opacity(0.5)
            if let url = item.artworkURL, let cg = art[url] { Image(decorative: cg, scale: 1).resizable().scaledToFill() }
        }
        .frame(width: size, height: size).clipped()
    }

    @ViewBuilder
    private func mix(_ title: String, _ by: String, _ items: [MusicItem], _ note: String?) -> some View {
        let caption = "\(items.count) songs · a mix by \(by)"
        if isStory {
            VStack(alignment: .leading, spacing: 0) {
                eyebrow("A mix for you")
                Spacer(minLength: 6 * u)
                mosaic(items, size: 84 * u).frame(maxWidth: .infinity)
                Spacer(minLength: 7 * u)
                Text(title).font(.system(size: 8.5 * u, weight: .semibold, design: .serif)).lineLimit(2).minimumScaleFactor(0.6)
                Text(caption).font(.system(size: 4 * u)).foregroundStyle(.white.opacity(0.7)).padding(.top, 1.5 * u)
                VStack(alignment: .leading, spacing: 1.2 * u) {
                    ForEach(Array(items.prefix(5).enumerated()), id: \.offset) { i, item in
                        Text("\(i + 1)  \(item.name) — \(item.primaryArtist)").font(.system(size: 3.6 * u)).lineLimit(1)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .padding(.top, 5 * u)
                Spacer(minLength: 6 * u)
                mark
            }
        } else {
            HStack(spacing: 7 * u) {
                mosaic(items, size: 82 * u)
                VStack(alignment: .leading, spacing: 2 * u) {
                    eyebrow("A mix for you")
                    Text(title).font(.system(size: 9 * u, weight: .semibold, design: .serif)).lineLimit(2).minimumScaleFactor(0.6)
                    Text(caption).font(.system(size: 4.6 * u)).foregroundStyle(.white.opacity(0.7))
                    if let note, !note.isEmpty {
                        Text("“\(note)”").font(.system(size: 5 * u, design: .serif).italic()).lineLimit(2).padding(.top, 2 * u)
                    }
                    Spacer(minLength: 0)
                    mark
                }
                Spacer(minLength: 0)
            }
        }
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
