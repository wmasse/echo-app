import SwiftUI
import SFCore
import SFDesign

/// One pick: the art lighting the page, who put you on, their words and yours, how it landed.
struct PickDetailView: View {
    let pickID: UUID

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dismiss) private var dismiss

    @State private var myNote = ""
    @State private var noteLoaded = false
    @State private var savingToLibrary = false
    @State private var heroVisible = true
    @FocusState private var editingNote: Bool

    private var actions: PickActions { PickActions(library: library, music: music, router: router) }

    var body: some View {
        Group {
            if let pick = library.pick(pickID) {
                page(pick)
            } else {
                ContentUnavailableView("This pick was removed", systemImage: "music.note", description: Text("Undo brings it back."))
                    .pageBackground()
            }
        }
    }

    private func page(_ pick: Pick) -> some View {
        let wide = sizeClass == .regular
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero(pick, column: wide ? 860 : 640)
                VStack(alignment: .leading, spacing: 36) {
                    reactions(pick)
                    credits(pick)
                    notes(pick)
                    facts(pick)
                }
                .padding(.top, Theme.Space.l)
                .padding(.bottom, Theme.Space.xxxl)
                .readableColumn(wide ? 860 : 640)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .pageBackground()
        .heroChrome(title: pick.item.name, heroVisible: $heroVisible)
        .toolbar {
            if !heroVisible {
                ToolbarItem(placement: .primaryAction) {
                    Menu { moreItems(pick) } label: { Label("More", systemImage: "ellipsis") }
                }
            }
        }
        .onAppear {
            guard !noteLoaded else { return }
            myNote = pick.note
            noteLoaded = true
        }
        .task(id: pick.item.id) { await music.refreshSaved([pick.item]) }
        .onDisappear { commitNote() }
    }

    // MARK: Hero

    private func hero(_ pick: Pick, column: CGFloat) -> some View {
        let friends = library.friends(pick.friendIDs)
        let previewing = actions.isPreviewing(pick.item)
        var eyebrow = [friends.isEmpty ? pick.item.kind.label : "From \(joinedNames(friends))", When.ago(pick.addedAt)]
        if friends.isEmpty, let year = pick.item.releaseYear { eyebrow.append(year) }
        let line = [pick.item.artistLine, pick.item.kind == .track ? pick.item.albumName : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")

        return ArtHero(item: pick.item, fallback: pick.item.tint, eyebrow: eyebrow.joined(separator: " · "),
                       title: pick.item.name, line: line, column: column,
                       artLabel: previewing ? "Stop preview" : "Play preview of \(pick.item.name)",
                       onArtTap: { actions.togglePreview(pick.item) }) {
            if !friends.isEmpty {
                HStack(spacing: -8) {
                    ForEach(friends.prefix(3)) { HeroAvatar(friend: $0) }
                }
            }
        } strip: {
            ViewThatFits(in: .horizontal) {
                strip(pick, compact: false)
                strip(pick, compact: true)
            }
        }
    }

    private func strip(_ pick: Pick, compact: Bool) -> some View {
        let previewing = actions.isPreviewing(pick.item)
        let connected = music.isAnyConnected
        return HeroStrip {
            Button {
                if connected { actions.play(pick.item) } else { actions.togglePreview(pick.item) }
            } label: {
                Label(connected ? "Play" : (previewing ? "Stop" : "Preview"),
                      systemImage: connected ? "play.fill" : (previewing ? "stop.fill" : "play.fill"))
                    .labelStyle(.titleAndIcon)
                    .contentTransition(.symbolEffect(.replace))
            }
            HeroStripDot()
            Button(compact ? "Open" : (music.activeService.map { "Open in \($0.displayName)" } ?? "Open")) { actions.open(pick.item) }
            HeroStripDot()
            Button("Send") { actions.send(pick.item) }
                .accessibilityLabel("Send to a friend")
            HeroStripDot()
            HeroMoreMenu { moreItems(pick) }
        }
    }

    /// The less frequent things to do with a pick: the hero's ••• and, once it's scrolled away, the toolbar.
    @ViewBuilder
    private func moreItems(_ pick: Pick) -> some View {
        Button { actions.mix(from: [pick.item]) } label: { Label("Make a Mix From This", systemImage: "dot.radiowaves.left.and.right") }
        if music.isAnyConnected {
            let saved = music.isSaved(pick.item) ?? false
            Button { toggleSaved(pick.item, saved: saved) } label: {
                Label(saved ? "Remove From Your Library" : "Save to Your Library", systemImage: saved ? "minus.circle" : "plus.circle")
            }
            .disabled(savingToLibrary)
        }
        if let url = music.shareURL(for: pick.item) {
            ShareLink(item: url, subject: Text(pick.item.name), message: Text("\(pick.item.name) by \(pick.item.artistLine)")) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        Button { router.addRequest = AddRequest(items: [pick.item]) } label: { Label("Credit Someone", systemImage: "person.badge.plus") }
        Divider()
        Button(role: .destructive) {
            dismiss()
            actions.delete([pick.id])
        } label: { Label("Remove", systemImage: "trash") }
    }

    // MARK: Reactions + rating

    private func reactions(_ pick: Pick) -> some View {
        // Side by side when there's room; stacked on a narrow phone or at large text sizes.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Theme.Space.l) {
                reactionToggles(pick)
                Spacer(minLength: Theme.Space.s)
                rating(pick, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                reactionToggles(pick)
                rating(pick, alignment: .leading)
            }
        }
        .padding(.vertical, Theme.Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func reactionToggles(_ pick: Pick) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.l) {
            ForEach([Reaction.loved, .heard, .notForMe], id: \.self) { r in
                VStack(spacing: 0) {
                    GlyphToggle(r.label, symbol: outline(r), isOn: pick.reaction == r, tint: r == .notForMe ? Theme.ink : r.tint) {
                        withAnimation(Theme.Motion.delight) {
                            actions.react(pick.reaction == r ? .unheard : r, to: pick.id)
                        }
                    }
                    Text(r.shortLabel)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(pick.reaction == r ? Theme.ink : Theme.inkTertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    private func rating(_ pick: Pick, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            RatingStars(rating: pick.rating, size: 24) { value in
                withAnimation(Theme.Motion.delight) { library.setRating(value, for: pick.id) }
                if (value ?? 0) >= 4 { Haptics.success() }
            }
            Text(pick.rating.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) stars" } ?? "Tap or drag to rate")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.inkTertiary)
                .fixedSize()
        }
    }

    /// GlyphToggle fills the symbol when on; give it the outline form.
    private func outline(_ r: Reaction) -> String {
        switch r {
        case .loved: "heart"
        case .heard: "checkmark.circle"
        case .notForMe: "hand.thumbsdown"
        case .unheard: "circle.dashed"
        }
    }

    // MARK: Credits

    @ViewBuilder
    private func credits(_ pick: Pick) -> some View {
        let friends = library.friends(pick.friendIDs)
        PageSection(friends.count > 1 ? "Put on by" : "Put on by", subtitle: friends.count > 1 ? "\(friends[0].firstName) told you first" : nil) {
            Button { router.addRequest = AddRequest(items: [pick.item]) } label: { ActionLabel("Credit someone", symbol: "person.badge.plus") }
                .buttonStyle(.inline)
        } content: {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                ForEach(friends) { f in
                    DestinationLink(destination: .friend(f.id), radius: 14) {
                        HStack(spacing: Theme.Space.s) {
                            FriendAvatar(f, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.name).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                                let s = library.stats(for: f)
                                Text("\(s.total) pick\(s.total == 1 ? "" : "s")\(s.hitRate.map { " · \(Int(($0 * 100).rounded()))% hit rate" } ?? "")")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(Theme.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkTertiary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(f.name), open profile")
                }
                if let their = pick.theirNote, !their.isEmpty {
                    Text("“\(their)”")
                        .font(.system(.title3, design: .serif).italic())
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, Theme.Space.m)
                        .overlay(alignment: .leading) {
                            Capsule().fill(friends.first?.color ?? Theme.hairline).frame(width: 3)
                        }
                        .padding(.top, Theme.Space.xs)
                        .accessibilityLabel("\(friends.first?.firstName ?? "Their") note: \(their)")
                }
            }
        }
    }

    // MARK: Your note

    private func notes(_ pick: Pick) -> some View {
        PageSection("Your note") {
            if editingNote {
                Button("Done") { editingNote = false }
                    .buttonStyle(.inline)
            }
        } content: {
            TextField("What you thought, where you were, the bit that got you…", text: $myNote, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Theme.Typography.quote)
                .foregroundStyle(Theme.ink)
                .lineLimit(2...10)
                .focused($editingNote)
                .padding(Theme.Space.s)
                .background(Theme.hairline.opacity(editingNote ? 1.4 : 0.8), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onChange(of: editingNote) { _, focused in if !focused { commitNote() } }
                .onSubmit(commitNote)
        }
    }

    private func commitNote() {
        guard noteLoaded, var pick = library.pick(pickID) else { return }
        let trimmed = myNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != pick.note else { return }
        pick.note = trimmed
        library.update(pick)
    }

    private func facts(_ pick: Pick) -> some View {
        var parts = [pick.item.releaseYear, pick.item.durationText].compactMap { $0 }.filter { !$0.isEmpty }
        parts += ["Added \(pick.addedAt.formatted(date: .abbreviated, time: .omitted))", pick.source.label]
        if pick.playCount > 0 { parts.append("Played \(pick.playCount)×") }
        if let r = pick.reactedAt, pick.reaction != .unheard { parts.append("\(pick.reaction.shortLabel) \(When.ago(r))") }
        return Text(parts.joined(separator: " · "))
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.inkTertiary)
    }

    // MARK: Actions

    private func toggleSaved(_ item: MusicItem, saved: Bool) {
        savingToLibrary = true
        Task {
            defer { savingToLibrary = false }
            do {
                try await music.setSaved(!saved, item: item)
                Haptics.success()
                router.show(saved ? "Removed from your library" : "Saved to your library", symbol: saved ? "minus.circle" : "checkmark.circle.fill")
            } catch {
                router.show(error: error, title: "Couldn’t update your library")
            }
        }
    }
}

#Preview("Pick") {
    let s = AppServices.preview()
    return NavigationStack { PickDetailView(pickID: s.library.picks[0].id) }
        .previewServices(s)
}

#Preview("Loved, dark") {
    let s = AppServices.preview(connected: [])
    return NavigationStack { PickDetailView(pickID: s.library.picks[1].id) }
        .previewServices(s)
        .preferredColorScheme(.dark)
}
