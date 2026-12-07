import SwiftUI
import SFCore
import SFDesign
import SFSocial

/// Something arrived by link (or from the online inbox): a pick, an invite, a mix, or plain music links.
/// One clear action per kind; the page takes the colour of what it's about.
struct IncomingShareSheet: View {
    let share: IncomingShare

    @Environment(\.dismiss) private var dismiss
    @Environment(SocialCenter.self) private var social

    var body: some View {
        Group {
            switch share {
            case .pick(let pick): IncomingPickView(pick: pick, done: close)
            case .invite(let invite): IncomingInviteView(invite: invite, done: close)
            case .mix(let mix): IncomingMixView(mix: mix, done: close)
            case .musicLinks(let text): MusicLinksHandoff(text: text, done: close)
            }
        }
        .socialSheetFrame()
    }

    private func close() {
        if case .pick(let p) = share { (social.backend as? LiveSocialBackend)?.acknowledge(p) }
        social.dismiss(share)
        dismiss()
    }
}

// MARK: - Pick

private struct IncomingPickView: View {
    let pick: SharedPick
    let done: () -> Void

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @State private var item: MusicItem
    @State private var sender: SenderChoice = SenderChoice(kind: .new)
    @State private var ready = false

    init(pick: SharedPick, done: @escaping () -> Void) {
        self.pick = pick; self.done = done
        _item = State(initialValue: pick.item)
    }

    private var existing: Pick? { library.pick(matching: item) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                SheetHeader(eyebrow: "\(pick.fromName) put you on to", close: done)
                VStack(spacing: Theme.Space.l) {
                    ArtworkView(item, size: 240, glow: true)
                        .frame(maxWidth: .infinity)
                        .padding(.top, Theme.Space.s)
                    VStack(spacing: 6) {
                        Text(item.name).font(Theme.Typography.display).multilineTextAlignment(.center)
                            .foregroundStyle(Theme.ink).lineLimit(3).minimumScaleFactor(0.7)
                        Text(item.subtitle).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                    Button { Task { await play() } } label: {
                        Label(item.previewURL != nil && !music.isAnyConnected ? "Play preview" : "Play", systemImage: "play.fill")
                    }
                    .buttonStyle(.inline)
                }
                .frame(maxWidth: .infinity)

                if let note = pick.note, !note.isEmpty {
                    Text("“\(note)”").font(Theme.Typography.quote).font(.title3)
                        .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }

                SenderPicker(name: pick.fromName, handle: pick.fromHandle, emoji: pick.fromEmoji, choice: $sender)

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Button(action: accept) {
                        Label(existing == nil ? "Add to Up Next" : "Credit \(creditName) too", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.inline(Theme.accent, prominent: true))
                    .keyboardShortcut(.defaultAction)
                    if existing != nil {
                        Text("It's already in your library — we'll add \(creditName) to who put you on.")
                            .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                    }
                    Text("Sent \(pick.sentAt.formatted(.relative(presentation: .named)))")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.inkTertiary)
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.xxl)
        }
        .background(AmbientBackground(item.tint, intensity: 0.4))
        .task {
            if !ready { sender = .initial(name: pick.fromName, handle: pick.fromHandle, in: library); ready = true }
            let enriched = await music.enrich(item)
            withAnimation(Theme.Motion.smooth) { item.merge(enriched) }
        }
    }

    private var creditName: String {
        if case .existing(let id) = sender.kind, let f = library.friend(id) { return f.firstName }
        return pick.fromName.split(separator: " ").first.map(String.init) ?? pick.fromName
    }

    private func play() async {
        do { _ = try await music.play([item]) } catch { router.show(error: error, title: "Couldn't play") }
    }

    private func accept() {
        let friendID = sender.resolve(name: pick.fromName, handle: pick.fromHandle, emoji: pick.fromEmoji, in: library)
        library.add(item, from: [friendID], theirNote: pick.note, source: .sharedToYou)
        Haptics.success()
        router.show("Added “\(item.name)” from \(creditName)", symbol: "plus.circle.fill")
        done()
    }
}

// MARK: - Invite

private struct IncomingInviteView: View {
    let invite: FriendInvite
    let done: () -> Void

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @State private var sender = SenderChoice(kind: .new)
    @State private var addFavorites = true
    @State private var favorites: [MusicItem]
    @State private var ready = false

    init(invite: FriendInvite, done: @escaping () -> Void) {
        self.invite = invite; self.done = done
        _favorites = State(initialValue: invite.favorites)
    }

    private var preview: Friend {
        Friend(name: invite.name, emoji: invite.emoji ?? "", colorIndex: invite.colorIndex ?? 7,
               remoteHandle: invite.handle, preferredService: invite.preferredService)
    }
    private var alreadyLinked: Friend? {
        invite.handle.flatMap { h in library.friends.first { $0.remoteHandle.map(Handle.normalize) == Handle.normalize(h) } }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                SheetHeader(eyebrow: "Invite", close: done)
                VStack(spacing: Theme.Space.m) {
                    FriendAvatar(preview, size: 120, ring: true)
                        .padding(.top, Theme.Space.l)
                    Text(invite.name).font(Theme.Typography.display).foregroundStyle(Theme.ink)
                    Text(subtitle).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                }
                .frame(maxWidth: .infinity)

                if !favorites.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        SectionHeader("\(preview.firstName) loves")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: Theme.Space.m) {
                                ForEach(favorites, id: \.id) { item in
                                    VStack(alignment: .leading, spacing: 6) {
                                        ArtworkView(item, size: 104)
                                        Text(item.name).font(Theme.Typography.caption).foregroundStyle(Theme.ink).lineLimit(1)
                                        Text(item.primaryArtist).font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                                    }
                                    .frame(width: 104)
                                }
                            }
                        }
                        .scrollClipDisabled()
                        Toggle("Add these to Up Next, from \(preview.firstName)", isOn: $addFavorites)
                            .font(Theme.Typography.meta).tint(Theme.accent)
                    }
                }

                if alreadyLinked == nil, !library.friends.isEmpty {
                    SenderPicker(name: invite.name, handle: invite.handle, emoji: invite.emoji, choice: $sender)
                }

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    if let f = alreadyLinked {
                        Text("You and \(f.firstName) are already friends here.")
                            .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                        Button("Open \(f.firstName)'s page") { done(); router.open(.friend(f.id)) }
                            .buttonStyle(.inline(Theme.accent, prominent: true))
                    } else {
                        Button(action: accept) {
                            Label(isLinkingExisting ? "Link \(linkTargetName)" : "Add \(preview.firstName)", systemImage: "person.badge.plus")
                        }
                        .buttonStyle(.inline(Theme.accent, prominent: true))
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.xxl)
        }
        .background(AmbientBackground(preview.color, intensity: 0.4))
        .task {
            if !ready { sender = .initial(name: invite.name, handle: invite.handle, in: library); ready = true }
            var out: [MusicItem] = []
            for f in favorites { out.append(await music.enrich(f)) }
            withAnimation(Theme.Motion.smooth) { favorites = out }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let h = invite.handle { parts.append("@\(h)") }
        if let s = invite.preferredService { parts.append("listens on \(s.displayName)") }
        return parts.isEmpty ? "wants to swap songs with you" : parts.joined(separator: " · ")
    }

    private var isLinkingExisting: Bool { if case .existing = sender.kind { return true }; return false }
    private var linkTargetName: String {
        if case .existing(let id) = sender.kind, let f = library.friend(id) { return f.firstName }
        return preview.firstName
    }

    private func accept() {
        let id = sender.resolve(name: invite.name, handle: invite.handle, emoji: invite.emoji,
                                colorIndex: invite.colorIndex, service: invite.preferredService, in: library)
        if addFavorites {
            for item in favorites { library.add(item, from: [id], source: .sharedToYou) }
        }
        Haptics.success()
        router.show("\(preview.firstName) is now a friend", symbol: "person.crop.circle.badge.checkmark")
        done()
        router.open(.friend(id))
    }
}

// MARK: - Mix

private struct IncomingMixView: View {
    let mix: SharedMix
    let done: () -> Void

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @State private var items: [MusicItem]
    @State private var sender = SenderChoice(kind: .new)
    @State private var ready = false

    init(mix: SharedMix, done: @escaping () -> Void) {
        self.mix = mix; self.done = done
        _items = State(initialValue: mix.items)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                SheetHeader(eyebrow: "A mix from \(mix.fromName)", close: done)
                HStack(alignment: .bottom, spacing: Theme.Space.m) {
                    mosaic
                    VStack(alignment: .leading, spacing: 6) {
                        Text(mix.title).font(Theme.Typography.editorial).foregroundStyle(Theme.ink).lineLimit(3)
                        Text("\(items.count) songs").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                        Button { Task { await play() } } label: { Label("Play", systemImage: "play.fill") }
                            .buttonStyle(.inline)
                            .padding(.leading, -10)
                    }
                }
                if let note = mix.note, !note.isEmpty {
                    Text("“\(note)”").font(Theme.Typography.quote).foregroundStyle(Theme.ink)
                }
                SenderPicker(name: mix.fromName, handle: mix.fromHandle, emoji: nil, choice: $sender)
                Button(action: save) { Label("Save mix", systemImage: "square.and.arrow.down") }
                    .buttonStyle(.inline(Theme.accent, prominent: true))
                    .keyboardShortcut(.defaultAction)

                LazyVStack(alignment: .leading, spacing: Theme.Space.s) {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                        HStack(spacing: Theme.Space.s) {
                            Text("\(i + 1)").font(Theme.Typography.number(13)).foregroundStyle(Theme.inkTertiary)
                                .frame(width: 22, alignment: .trailing)
                            ArtworkView(item, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(Theme.Typography.body).foregroundStyle(Theme.ink).lineLimit(1)
                                Text(item.artistLine).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.xxl)
        }
        .background(AmbientBackground(items.first?.tint ?? Theme.accent, intensity: 0.35))
        .task {
            if !ready { sender = .initial(name: mix.fromName, handle: mix.fromHandle, in: library); ready = true }
            // Artwork isn't in the link; fetch the first screenful, then the rest.
            for i in items.indices where items[i].artworkURL == nil {
                let e = await music.enrich(items[i])
                guard !Task.isCancelled else { return }
                items[i].merge(e)
            }
        }
    }

    private var mosaic: some View {
        let tiles = Array(items.prefix(4))
        return Group {
            if tiles.count == 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { ArtworkView(tiles[0], size: 64, radius: 0); ArtworkView(tiles[1], size: 64, radius: 0) }
                    GridRow { ArtworkView(tiles[2], size: 64, radius: 0); ArtworkView(tiles[3], size: 64, radius: 0) }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.artLarge, style: .continuous))
            } else if let first = tiles.first {
                ArtworkView(first, size: 128, glow: true)
            }
        }
    }

    private func play() async {
        do { _ = try await music.play(items) } catch { router.show(error: error, title: "Couldn't play") }
    }

    private func save() {
        let friendID = sender.resolve(name: mix.fromName, handle: mix.fromHandle, emoji: nil, in: library)
        let tracks = items.enumerated().map { i, item in
            MixTrack(item: item, source: .friendPick, echoScore: max(1, 100 - i * 2), friendID: friendID)
        }
        let saved = Mix(title: mix.title, purpose: .fromFriend(friendID), tracks: tracks, note: mix.note ?? "")
        library.upsertMix(saved)
        Haptics.success()
        router.show("Saved “\(mix.title)”", symbol: "square.and.arrow.down.fill")
        done()
        router.open(.mix(saved.id))
    }
}

// MARK: - Plain music links → Add Music

private struct MusicLinksHandoff: View {
    let text: String
    let done: () -> Void
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            EchoRings().frame(width: 96, height: 96)
            Text("Finding the music…").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
        .task {
            let items = await IncomingShareRouting.resolve(text, music: music)
            done()
            // Let this sheet finish dismissing before Add Music presents.
            try? await Task.sleep(for: .milliseconds(450))
            IncomingShareRouting.handOff(items: items, text: text, router: router)
        }
    }
}

@MainActor
enum IncomingShareRouting {
    static func resolve(_ text: String, music: MusicHub) async -> [MusicItem] {
        if let items = try? await music.items(fromLinksIn: text), !items.isEmpty { return items }
        return await PublicMusicResolver().items(fromLinksIn: text)
    }

    static func handOff(items: [MusicItem], text: String, router: AppRouter) {
        if items.isEmpty {
            router.addRequest = AddRequest(tab: .links, linkText: text)
        } else {
            router.addMusic(items: items)
        }
    }
}

// MARK: - Presenting incoming shares

private struct PendingShare: Identifiable, Equatable {
    let share: IncomingShare
    var id: Int { share.hashValue }
}

private struct IncomingSharesModifier: ViewModifier {
    @Environment(SocialCenter.self) private var social
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var libraryStamp: Date?

    private var presented: Binding<PendingShare?> {
        Binding(
            get: { social.pending.first(where: { if case .musicLinks = $0 { false } else { true } }).map(PendingShare.init) },
            set: { newValue in
                // Swiped away: the share is dismissed (it can be opened again from its link).
                if newValue == nil, let current = social.pending.first(where: { if case .musicLinks = $0 { false } else { true } }) {
                    if case .pick(let p) = current { (social.backend as? LiveSocialBackend)?.acknowledge(p) }
                    social.dismiss(current)
                }
            })
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: presented) { IncomingShareSheet(share: $0.share).withSocialEnvironment(social, library, music, router) }
            .task(id: musicLinksKey) { await handOffMusicLinks() }
            .onChange(of: scenePhase, initial: true) { _, phase in
                guard phase == .active else { return }
                reloadIfChangedElsewhere()
                Task { await social.syncInbox() }
            }
    }

    private var musicLinksKey: String? {
        social.pending.compactMap { if case .musicLinks(let s) = $0 { s } else { nil } }.first
    }

    /// Plain music links skip the accept screen and go straight to Add Music, pre-filled.
    private func handOffMusicLinks() async {
        guard let text = musicLinksKey else { return }
        social.dismiss(.musicLinks(text))
        let items = await IncomingShareRouting.resolve(text, music: music)
        IncomingShareRouting.handOff(items: items, text: text, router: router)
    }

    /// The share extension writes to the same library file; pick up its additions when we come back.
    private func reloadIfChangedElsewhere() {
        guard let url = library.fileURL,
              let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return }
        defer { libraryStamp = stamp }
        guard let last = libraryStamp, stamp > last else { return }
        library.load()
    }
}

private extension View {
    /// Sheets get a fresh environment on macOS; pass the services through explicitly.
    func withSocialEnvironment(_ s: SocialCenter, _ l: LibraryStore, _ m: MusicHub, _ r: AppRouter) -> some View {
        environment(s).environment(l).environment(m).environment(r)
    }
}

extension View {
    /// Presents `IncomingShareSheet` for `social.pending.first`, hands plain music links to Add Music,
    /// re-reads the library after the share extension wrote to it, and syncs the online inbox on foreground.
    /// Attach once, at the root of each window.
    func incomingShares() -> some View { modifier(IncomingSharesModifier()) }
}

#Preview("Pick") {
    let s = AppServices.preview()
    return IncomingShareSheet(share: .pick(SharedPick(item: SampleData.catalog[3], fromName: "Maya Chen", fromHandle: "maya",
                                                      fromEmoji: "🌻", note: "the synth swell at 3:40 — trust me")))
        .environment(s).environment(s.library).environment(s.music).environment(s.echo).environment(s.social).environment(s.router)
}
