import SwiftUI
import SFCore
import SFDesign

/// Up Next as a preview-first deck. One pick at a time: big art, who sent it, their words.
/// Swipe right = loved, left = not for me, up = heard. Mac / keyboard: → ← ↑ and space to preview.
/// Every gesture also exists as a visible inline action and a VoiceOver action.
struct ListeningDeck: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.openPick) private var openPick
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let picks: [Pick]
    /// Up = heard needs the page not to scroll; inline on a scrolling page, only sideways swipes react.
    var allowsVerticalSwipe = true

    @State private var drag: CGSize = .zero
    @State private var axis: Axis?
    @State private var leaving: (id: UUID, offset: CGSize)?
    @FocusState private var focused: Bool

    private let threshold: CGFloat = 110
    /// How far a card has to actually travel before a fast flick can send it.
    private let minFlick: CGFloat = 32

    private var actions: PickActions { PickActions(library: library, music: music, router: router) }

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            ZStack {
                ForEach(Array(picks.prefix(3).enumerated()).reversed(), id: \.element.id) { index, pick in
                    card(pick, depth: index)
                }
            }
            .frame(maxWidth: .infinity)
            controls
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.rightArrow) { commit(.loved); return .handled }
        .onKeyPress(.leftArrow) { commit(.notForMe); return .handled }
        .onKeyPress(.upArrow) { commit(.heard); return .handled }
        .onKeyPress(.space) { if let p = picks.first { actions.togglePreview(p.item) }; return .handled }
        .onKeyPress(.return) { if let p = picks.first { openPick?(p.id) }; return .handled }
    }

    // MARK: Card

    @ViewBuilder
    private func card(_ pick: Pick, depth: Int) -> some View {
        let isTop = depth == 0
        let offset = isTop ? (leaving?.id == pick.id ? leaving!.offset : drag) : .zero
        let intent = isTop ? intent(for: offset) : nil
        let progress = isTop ? min(1, max(abs(offset.width), -offset.height) / threshold) : 0

        DeckCard(pick: pick, peek: !isTop, isPreviewing: actions.isPreviewing(pick.item), onPreview: { actions.togglePreview(pick.item) })
            .overlay(alignment: .top) {
                if let intent {
                    IntentStamp(reaction: intent)
                        .opacity(progress)
                        .padding(.top, Theme.Space.l)
                }
            }
            .scaleEffect(1 - CGFloat(depth) * 0.05, anchor: .top)
            .offset(y: CGFloat(depth) * -14)
            .opacity(depth == 0 ? 1 : depth == 1 ? 0.55 : 0.25)
            .blur(radius: CGFloat(depth) * 1.5)
            .offset(offset)
            .rotationEffect(.degrees(reduceMotion ? 0 : Double(offset.width / 22)), anchor: .bottom)
            .allowsHitTesting(isTop)
            .accessibilityHidden(!isTop)
            .zIndex(Double(10 - depth))
            .modifier(DeckGesture(gesture: dragGesture, enabled: isTop, exclusive: allowsVerticalSwipe))
            .onTapGesture { if isTop { openPick?(pick.id) } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the song. Use actions to react.")
            .accessibilityAction(named: "Loved it") { commit(.loved) }
            .accessibilityAction(named: "Heard it") { commit(.heard) }
            .accessibilityAction(named: "Not for me") { commit(.notForMe) }
            .accessibilityAction(named: actions.isPreviewing(pick.item) ? "Stop preview" : "Play preview") { actions.togglePreview(pick.item) }
            .transition(.opacity)
    }

    private func intent(for offset: CGSize) -> Reaction? {
        if -offset.height > abs(offset.width), -offset.height > 24 { return .heard }
        if offset.width > 24 { return .loved }
        if offset.width < -24 { return .notForMe }
        return nil
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let t = value.translation
                if axis == nil { axis = abs(t.width) >= abs(t.height) ? .horizontal : .vertical }
                if !allowsVerticalSwipe, axis == .vertical { return }
                let before = intent(for: drag).map { _ in abs(drag.width) > threshold || -drag.height > threshold } ?? false
                drag = allowsVerticalSwipe ? t : CGSize(width: t.width, height: 0)
                let after = abs(drag.width) > threshold || -drag.height > threshold
                if after != before { Haptics.selection() }
            }
            .onEnded { value in
                defer { axis = nil }
                if !allowsVerticalSwipe, axis == .vertical { return }
                // A flick counts by where it was headed, but only once the card has really moved:
                // a quick, jittery tap can predict a long way from a few points.
                let moved = value.translation
                let p = value.predictedEndTranslation
                let flickX = abs(moved.width) > minFlick ? p.width : 0
                let flickY = allowsVerticalSwipe && -moved.height > minFlick ? p.height : 0
                if flickX > threshold * 1.4 || moved.width > threshold { commit(.loved) }
                else if flickX < -threshold * 1.4 || moved.width < -threshold { commit(.notForMe) }
                else if allowsVerticalSwipe, flickY < -threshold * 1.4 || moved.height < -threshold { commit(.heard) }
                else { withAnimation(Theme.Motion.smooth) { drag = .zero } }
            }
    }

    /// Sends the top card off in the reaction's direction, then records the reaction (with undo).
    private func commit(_ reaction: Reaction) {
        guard let pick = picks.first, leaving == nil else { return }
        if actions.isPreviewing(pick.item) { Task { await music.stopPreview() } }
        guard !reduceMotion else {
            drag = .zero
            withAnimation(.easeInOut(duration: 0.2)) { actions.react(reaction, to: pick.id, announce: true) }
            return
        }
        let exit: CGSize = switch reaction {
        case .loved: CGSize(width: 700, height: drag.height + 40)
        case .notForMe: CGSize(width: -700, height: drag.height + 40)
        default: CGSize(width: drag.width, height: -900)
        }
        leaving = (pick.id, drag)
        drag = .zero
        withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { leaving = (pick.id, exit) }
        Task {
            try? await Task.sleep(for: .milliseconds(240))
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { leaving = nil }
            withAnimation(Theme.Motion.delight) { actions.react(reaction, to: pick.id, announce: true) }
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: Theme.Space.xs) {
            deckButton("Not for me", symbol: "hand.thumbsdown", tint: Theme.inkSecondary, key: "←") { commit(.notForMe) }
            deckButton("Heard", symbol: "checkmark", tint: Theme.positive, key: "↑") { commit(.heard) }
            if let top = picks.first {
                let on = actions.isPreviewing(top.item)
                deckButton(on ? "Stop" : (music.isAnyConnected ? "Play" : "Preview"), symbol: on ? "pause.fill" : "play.fill", tint: Theme.accent, key: "space") {
                    actions.togglePreview(top.item)
                }
            }
            deckButton("Loved", symbol: "heart", tint: Theme.loved, key: "→") { commit(.loved) }
        }
        .frame(maxWidth: .infinity)
        .disabled(picks.isEmpty)
    }

    private func deckButton(_ title: String, symbol: String, tint: Color, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(title).font(Theme.Typography.caption)
            }
            .frame(minWidth: 64, minHeight: 50)
        }
        .buttonStyle(.inline(tint))
        .help("\(title) (\(key))")
    }
}

// MARK: - The card

private struct DeckGesture<G: Gesture>: ViewModifier {
    let gesture: G
    let enabled: Bool
    let exclusive: Bool
    func body(content: Content) -> some View {
        if exclusive {
            content.gesture(gesture, including: enabled ? .all : .none)
        } else {
            content.simultaneousGesture(gesture, including: enabled ? .all : .none)
        }
    }
}

private struct DeckCard: View {
    @Environment(LibraryStore.self) private var library
    let pick: Pick
    /// Cards behind the top one only show their art.
    var peek = false
    let isPreviewing: Bool
    let onPreview: () -> Void

    var body: some View {
        let friends = library.friends(pick.friendIDs)
        VStack(spacing: Theme.Space.m) {
            GeometryReader { geo in
                let side = min(geo.size.width, 300)
                ArtworkView(pick.item, size: side, glow: true)
                    .overlay(alignment: .bottomTrailing) {
                        Button(action: onPreview) {
                            Image(systemName: isPreviewing ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 48, height: 48)
                                .background(.black.opacity(0.35), in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                        }
                        .buttonStyle(.tactile)
                        .padding(Theme.Space.s)
                        .accessibilityLabel(isPreviewing ? "Stop preview" : "Play preview")
                    }
                    .frame(maxWidth: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 300)

            VStack(spacing: Theme.Space.m) {

            VStack(spacing: 4) {
                Text(pick.item.name)
                    .font(Theme.Typography.editorial)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(pick.item.subtitle)
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            if !friends.isEmpty {
                HStack(spacing: 6) {
                    AvatarStack(friends, size: 20)
                    Text("from \(joinedNames(friends)) · \(When.ago(pick.addedAt))")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
            if let note = pick.theirNote, !note.isEmpty {
                Text("“\(note)”")
                    .font(Theme.Typography.quote)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, Theme.Space.m)
            }
            }
            .opacity(peek ? 0 : 1)
        }
        .padding(.vertical, Theme.Space.s)
        .frame(maxWidth: .infinity)
        .background(Theme.ground.opacity(0.001)) // whole card is draggable
        .contentShape(Rectangle())
    }
}

private struct IntentStamp: View {
    let reaction: Reaction
    var body: some View {
        Label(reaction == .loved ? "Loved" : reaction == .heard ? "Heard" : "Not for me", systemImage: reaction.symbol)
            .font(Theme.Typography.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(reaction.tint, in: Capsule(style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Full-screen listening session

/// Up Next with nothing else on the page, so every swipe direction is free: right = loved,
/// left = not for me, up = heard. Opened from Home's "Listen".
struct ListeningSession: View {
    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(\.dismiss) private var dismiss
    @State private var startCount = 0

    var body: some View {
        let up = library.upNext
        NavigationStack {
            VStack(spacing: Theme.Space.l) {
                if up.isEmpty {
                    Spacer()
                    TeachingEmptyState(symbol: "checkmark.seal", title: "All caught up",
                                       message: "Everything your friends sent has a reaction. Nice ears.") {
                        Button("Done") { dismiss() }.buttonStyle(.inline)
                    }
                    .readableColumn(420)
                    Spacer()
                } else {
                    Text("Swipe right to love, left to pass, up if you’ve heard it")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Space.page)
                    Spacer(minLength: 0)
                    ListeningDeck(picks: up, allowsVerticalSwipe: true)
                        .padding(.horizontal, Theme.Space.page)
                        .animation(Theme.Motion.smooth, value: up.map(\.id))
                    Spacer(minLength: 0)
                }
            }
            .padding(.vertical, Theme.Space.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AmbientBackground(up.first?.item.tint ?? Theme.accent, intensity: 0.4).animation(Theme.Motion.smooth, value: up.first?.id))
            .navigationTitle(up.isEmpty ? "Up Next" : "\(up.count) to go")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        Task { await music.stopPreview() }
                        dismiss()
                    }
                }
            }
            .pickDetailHost()
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 720)
        #endif
    }
}
