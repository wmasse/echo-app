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
            VStack(alignment: .leading, spacing: 36) {
                if wide {
                    HStack(alignment: .center, spacing: Theme.Space.xxl) {
                        art(pick, size: 300)
                        titleBlock(pick, alignment: .leading)
                    }
                } else {
                    VStack(spacing: Theme.Space.l) {
                        art(pick, size: 280)
                        titleBlock(pick, alignment: .center)
                    }
                    .frame(maxWidth: .infinity)
                }
                reactions(pick)
                credits(pick)
                notes(pick)
                more(pick)
                facts(pick)
            }
            .padding(.top, Theme.Space.l)
            .padding(.bottom, Theme.Space.xxxl)
            .readableColumn(wide ? 860 : 640)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AmbientBackground(pick.item.tint, intensity: 0.45))
        .navigationTitle(pick.item.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if let url = music.shareURL(for: pick.item) {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: url, subject: Text(pick.item.name), message: Text("\(pick.item.name) by \(pick.item.artistLine)")) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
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

    // MARK: Art + title

    private func art(_ pick: Pick, size: CGFloat) -> some View {
        let playing = actions.isPreviewing(pick.item)
        return Button { actions.togglePreview(pick.item) } label: {
            ArtworkView(pick.item, size: size, glow: true)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 54, height: 54)
                        .background(.black.opacity(0.35), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                        .padding(Theme.Space.m)
                }
        }
        .buttonStyle(TactileStyle(radius: Theme.Radius.artLarge, hoverFill: false))
        .accessibilityLabel(playing ? "Stop preview" : (music.isAnyConnected ? "Play \(pick.item.name)" : "Play preview of \(pick.item.name)"))
    }

    private func titleBlock(_ pick: Pick, alignment: HorizontalAlignment) -> some View {
        let textAlign: TextAlignment = alignment == .center ? .center : .leading
        let saved = music.isSaved(pick.item) ?? false
        return VStack(alignment: alignment, spacing: Theme.Space.xs) {
            Text(pick.item.kind.label.uppercased())
                .font(Theme.Typography.eyebrow)
                .foregroundStyle(Theme.inkTertiary)
            Text(pick.item.name)
                .font(.system(.largeTitle, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(textAlign)
                .fixedSize(horizontal: false, vertical: true)
            Text(pick.item.artistLine)
                .font(Theme.Typography.title)
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(textAlign)
            if let meta = metaLine(pick.item) {
                Text(meta).font(Theme.Typography.meta).foregroundStyle(Theme.inkTertiary)
            }
            HStack(spacing: 0) {
                Button {
                    if !music.isAnyConnected { actions.togglePreview(pick.item) } else { actions.play(pick.item) }
                } label: {
                    let previewing = actions.isPreviewing(pick.item)
                    ActionLabel(music.isAnyConnected ? "Play" : (previewing ? "Stop" : "Preview"),
                                symbol: previewing && !music.isAnyConnected ? "stop.fill" : "play.fill")
                }
                .buttonStyle(.inline(Theme.accent, prominent: true))
                Button { actions.open(pick.item) } label: { ActionLabel(music.activeService.map { "Open in \($0.displayName)" } ?? "Open", symbol: "arrow.up.forward.app") }
                    .buttonStyle(.inline)
                if music.isAnyConnected {
                    Button { toggleSaved(pick.item, saved: saved) } label: {
                        if savingToLibrary {
                            ProgressView().controlSize(.small)
                        } else {
                            ActionLabel(saved ? "In library" : "Save", symbol: saved ? "checkmark" : "plus")
                        }
                    }
                    .buttonStyle(.inline(saved ? Theme.inkSecondary : Theme.accent))
                    .disabled(savingToLibrary)
                    .accessibilityLabel(saved ? "Remove from your library" : "Save to your library")
                }
            }
            .padding(.top, Theme.Space.xs)
            .padding(.horizontal, alignment == .leading ? -10 : 0)
        }
        .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
    }

    private func metaLine(_ item: MusicItem) -> String? {
        let parts = [item.kind == .track ? item.albumName : nil, item.releaseYear, item.durationText].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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

    // MARK: More

    private func more(_ pick: Pick) -> some View {
        FlowLayout(spacing: 0, lineSpacing: 0) {
            Button { actions.send(pick.item) } label: { ActionLabel("Send to a friend", symbol: "paperplane") }
            Button { actions.mix(from: [pick.item]) } label: { ActionLabel("Make a mix from this", symbol: "dot.radiowaves.left.and.right") }
            if let url = music.shareURL(for: pick.item) {
                ShareLink(item: url) { ActionLabel("Share", symbol: "square.and.arrow.up") }
            }
            Button(role: .destructive) {
                dismiss()
                actions.delete([pick.id])
            } label: { ActionLabel("Remove", symbol: "trash") }
                .buttonStyle(.inline(Theme.loved))
        }
        .buttonStyle(.inline)
        .padding(.horizontal, -10)
    }

    private func facts(_ pick: Pick) -> some View {
        var parts = ["Added \(pick.addedAt.formatted(date: .abbreviated, time: .omitted))", pick.source.label]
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
