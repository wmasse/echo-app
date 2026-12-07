import SwiftUI
import SFCore
import SFDesign

/// The Echo studio: what the mix is for, who it's with, what it starts from, and how it sounds.
/// Every control is printed into the page; the one primary action is "Make the mix".
struct MixStudioSheet: View {
    let request: MixRequest

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(EchoCenter.self) private var echo
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var kind: MixKind
    @State private var friendIDs: [UUID]
    @State private var seeds: [MusicItem]
    /// Seeds we filled in from a friend's taste; replaced when the friend changes, until you touch them.
    @State private var seedsAreSuggested = false
    @State private var settings = MixSettings()
    @State private var title = ""
    @State private var titleEdited = false

    @State private var phase: Phase = .editing
    @State private var match: TasteMatch?
    @State private var showMatch = false
    @State private var buildTask: Task<Void, Never>?

    enum Phase: Equatable { case editing, building, landed(Mix) }

    init(request: MixRequest) {
        self.request = request
        _kind = State(initialValue: request.purpose.kind)
        _friendIDs = State(initialValue: request.purpose.friendIDs)
        _seeds = State(initialValue: Array(request.seeds.prefix(SeedPicker.maxSeeds)))
    }

    private var purpose: MixPurpose { MixPurpose(kind: kind, friendIDs: friendIDs) }
    private var friends: [Friend] { library.friends(friendIDs) }
    private var suggestedTitle: String { purpose.suggestedTitle(friends: friends, seeds: seeds) }
    private var tint: Color { friends.first?.color ?? seeds.first?.tint ?? Theme.accent }

    private var blocker: String? {
        if kind.needsFriends && friendIDs.isEmpty { return kind == .blend ? "Choose who to blend with" : "Choose a friend" }
        if seeds.isEmpty { return "Pick a song to start from" }
        return nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                switch phase {
                case .editing:
                    editor.transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.12))))
                case .building, .landed:
                    building.transition(.asymmetric(insertion: .opacity.animation(.easeIn(duration: 0.25).delay(0.1)), removal: .opacity))
                }
            }
            .background(AmbientBackground(tint, intensity: phase == .editing ? 0.22 : 0.4).animation(Theme.Motion.smooth, value: tint))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(phase == .editing ? "Cancel" : "Stop") { cancel() }
                        .disabled({ if case .landed = phase { return true } else { return false } }())
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 540, idealWidth: 580, minHeight: 680, idealHeight: 760)
        #endif
        .presentationCornerRadius(Theme.Radius.sheet)
        .interactiveDismissDisabled(phase != .editing)
        .onAppear(perform: prepare)
        .onDisappear { buildTask?.cancel() }
        .onChange(of: friendIDs) { refreshForFriends() }
        .onChange(of: kind) { old, new in kindChanged(from: old, to: new) }
        .onChange(of: seeds) { if !titleEdited { title = suggestedTitle } }
        .onChange(of: settings.libraryPercent) { settings.includeDiscovery = settings.libraryPercent < 100 }
    }

    // MARK: - Editor

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                titleBlock
                purposeBlock
                if kind.needsFriends { friendsBlock.transition(.move(edge: .top).combined(with: .opacity)) }
                if kind == .blend, let match, showMatch { matchBlock(match).transition(.scale(scale: 0.96).combined(with: .opacity)) }
                SeedPicker(seeds: $seeds) { seedsAreSuggested = false }
                knobs
            }
            .padding(.vertical, Theme.Space.l)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.smooth, value: kind)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.delight, value: showMatch)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { makeBar }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Eyebrow("New mix")
            TextField("Name your mix", text: Binding(get: { title }, set: { title = $0; titleEdited = true }), axis: .vertical)
                .font(.system(.largeTitle, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .textFieldStyle(.plain)
                .lineLimit(1...3)
                .accessibilityLabel("Mix name")
            if titleEdited && title != suggestedTitle {
                Button {
                    withAnimation(Theme.Motion.smooth) { title = suggestedTitle; titleEdited = false }
                } label: {
                    Label("Use “\(suggestedTitle)”", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.inline)
                .padding(.leading, -10)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Theme.Space.page)
    }

    private var purposeBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            TextSegments("Who it’s for", options: MixKind.allCases, selection: $kind, font: .system(.title3, weight: .semibold)) { $0.label }
            Text(kind.explainer)
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, Theme.Space.page)
                .fixedSize(horizontal: false, vertical: true)
                .id(kind)
                .transition(.opacity)
        }
    }

    // MARK: Friends

    private var friendsBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow(kind == .blend ? "Blend with" : (kind == .forFriend ? "Who it’s for" : "Whose picks"))
                Spacer()
                if kind == .blend, friendIDs.count > 1 {
                    Text("\(friendIDs.count + 1) people").font(Theme.Typography.caption).foregroundStyle(Theme.inkTertiary)
                }
            }
            .padding(.horizontal, Theme.Space.page)

            if library.friends.isEmpty {
                Button {
                    router.friendEdit = FriendEditRequest()
                } label: {
                    Label("Add a friend first", systemImage: "person.badge.plus")
                }
                .buttonStyle(.inline)
                .padding(.horizontal, Theme.Space.page - 10)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Theme.Space.m) {
                        ForEach(library.sortedFriends) { friend in
                            friendChoice(friend)
                        }
                    }
                    .padding(.horizontal, Theme.Space.page)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    private func friendChoice(_ friend: Friend) -> some View {
        let on = friendIDs.contains(friend.id)
        return Button {
            Haptics.selection()
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.delight) {
                if kind.allowsSeveralFriends {
                    if on { friendIDs.removeAll { $0 == friend.id } } else if friendIDs.count < 9 { friendIDs.append(friend.id) }
                } else {
                    friendIDs = on ? [] : [friend.id]
                }
            }
        } label: {
            VStack(spacing: 6) {
                FriendAvatar(friend, size: 54, ring: on)
                    .saturation(on || friendIDs.isEmpty ? 1 : 0.5)
                    .opacity(on || friendIDs.isEmpty ? 1 : 0.7)
                    .scaleEffect(on ? 1.04 : 1)
                Text(friend.firstName)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(on ? Theme.ink : Theme.inkSecondary)
                    .lineLimit(1)
            }
            .frame(width: 66)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressSinkStyle())
        .accessibilityLabel(friend.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func matchBlock(_ match: TasteMatch) -> some View {
        TasteMatchReadout(match: match, friends: friends, compact: false)
            .padding(.horizontal, Theme.Space.page)
    }

    // MARK: Knobs

    private var knobs: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Eyebrow("How it sounds")

            KnobRow(title: "Length", value: "\(settings.size) songs") {
                TickDial(value: $settings.size, range: 5...50, step: 1, majorEvery: 5,
                         accessibilityLabel: "Length", accessibilityValue: { "\($0) songs" })
            }

            KnobRow(title: "Familiar ↔ new", value: balanceText) {
                VStack(spacing: 2) {
                    TickDial(value: $settings.libraryPercent, range: 0...100, step: 5, majorEvery: 2,
                             accessibilityLabel: "Library and discovery balance",
                             accessibilityValue: { "\($0) percent from your library" })
                    HStack {
                        Text("All new"); Spacer(); Text("All from your library")
                    }
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkTertiary)
                    .accessibilityHidden(true)
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text("Songs per artist").font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                TextSegments("Songs per artist", options: [1, 2, 3, 4, 5, 50], selection: $settings.maxSongsPerArtist,
                             font: Theme.Typography.title.monospacedDigit(), inset: 0) { $0 == 50 ? "Any" : "\($0)" }
            }

            SentenceToggle(title: "Include friends’ picks",
                           detail: "Songs your friends put you on to, weighted by how much you loved them.",
                           isOn: $settings.includeFriendPicks) { on in
                AvatarStack(Array(library.sortedFriends.prefix(3)), size: 24)
                    .saturation(on ? 1 : 0)
                    .opacity(on ? 1 : 0.45)
            }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.l)
    }

    private var balanceText: String {
        switch settings.libraryPercent {
        case 100: "Only your library"
        case 0: "All new to you"
        default: "\(settings.libraryPercent)% library"
        }
    }

    // MARK: Make bar

    private var makeBar: some View {
        HStack(spacing: Theme.Space.s) {
            VStack(alignment: .leading, spacing: 1) {
                Text(blocker ?? "\(settings.size) songs · \(balanceText.lowercased())")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(blocker == nil ? Theme.inkSecondary : Theme.ink)
                    .lineLimit(2)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: Theme.Space.xs)
            Button(action: make) {
                Label {
                    Text("Make the mix")
                } icon: {
                    EchoRings(color: blocker == nil ? Theme.accent : Theme.inkTertiary, isAnimating: false, rings: 3)
                        .frame(width: 22, height: 22)
                }
            }
            .buttonStyle(.inline(Theme.accent, prominent: true))
            .disabled(blocker != nil)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, Theme.Space.xs)
        .background {
            LinearGradient(colors: [Theme.ground.opacity(0), Theme.ground.opacity(0.92), Theme.ground],
                           startPoint: .top, endPoint: .init(x: 0.5, y: 0.45))
                .ignoresSafeArea()
                .padding(.top, -Theme.Space.l)
        }
    }

    // MARK: - Building

    private var building: some View {
        VStack(spacing: Theme.Space.xl) {
            Spacer(minLength: Theme.Space.l)
            ZStack {
                if case .landed(let mix) = phase {
                    MixCover(mix: mix, size: 200, glow: true)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    EchoRings(color: tint, isAnimating: !reduceMotion, rings: 5)
                        .frame(width: 240, height: 240)
                        .transition(.opacity)
                }
            }
            .frame(height: 240)

            VStack(spacing: Theme.Space.xs) {
                Text(title.isEmpty ? suggestedTitle : title)
                    .font(Theme.Typography.editorial)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                Group {
                    if case .landed(let mix) = phase {
                        Text("\(mix.countText) · ready")
                    } else {
                        Text(echo.progress?.phase ?? "Listening for echoes…")
                    }
                }
                .font(Theme.Typography.meta)
                .foregroundStyle(Theme.inkSecondary)
                .contentTransition(.opacity)
                .animation(Theme.Motion.smooth, value: echo.progress?.phase)
                .accessibilityAddTraits(.updatesFrequently)

                ProgressLine(fraction: { if case .landed = phase { return 1 } else { return echo.progress?.fraction ?? 0.05 } }())
                    .frame(width: 160)
                    .padding(.top, Theme.Space.xs)
            }
            .padding(.horizontal, Theme.Space.page)

            if kind == .blend, let match, showMatch {
                TasteMatchReadout(match: match, friends: friends, compact: true)
                    .padding(.horizontal, Theme.Space.page)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Spacer(minLength: Theme.Space.l)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Logic

    private func prepare() {
        if kind.needsFriends, seeds.isEmpty {
            seeds = EchoRequestFactory.suggestedSeeds(for: purpose, library: library)
            seedsAreSuggested = !seeds.isEmpty
        }
        title = suggestedTitle
        if music.previewing == nil && music.nowPlaying == nil { Task { await music.refreshNowPlaying() } }
        refreshMatch(animated: false)
    }

    private func kindChanged(from old: MixKind, to new: MixKind) {
        if !new.allowsSeveralFriends, friendIDs.count > 1 { friendIDs = Array(friendIDs.prefix(1)) }
        if new == .seeds, seedsAreSuggested { seeds = []; seedsAreSuggested = false }
        refreshForFriends()
    }

    private func refreshForFriends() {
        if kind.needsFriends, seeds.isEmpty || seedsAreSuggested {
            let suggested = EchoRequestFactory.suggestedSeeds(for: purpose, library: library)
            withAnimation(Theme.Motion.smooth) { seeds = suggested }
            seedsAreSuggested = !suggested.isEmpty
        }
        if !titleEdited { title = suggestedTitle }
        refreshMatch(animated: true)
    }

    private func refreshMatch(animated: Bool) {
        guard kind == .blend, !friendIDs.isEmpty else { showMatch = false; match = nil; return }
        match = echo.blendMatch(friendIDs: friendIDs, library: library)
        showMatch = match != nil
    }

    private func make() {
        guard blocker == nil else { return }
        Haptics.tap()
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? suggestedTitle : title
        let purpose = purpose, seeds = seeds, settings = settings
        // Show the match landing while the mix builds, rather than up front.
        if kind == .blend { showMatch = false }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : Theme.Motion.smooth) { phase = .building }
        buildTask = Task {
            if kind == .blend {
                try? await Task.sleep(for: .milliseconds(650))
                withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : Theme.Motion.delight) { showMatch = match != nil }
            }
            let req = await EchoRequestFactory.make(title: name, purpose: purpose, seeds: seeds, settings: settings,
                                                    library: library, music: music)
            do {
                var mix = try await echo.build(req, catalog: music)
                guard !Task.isCancelled else { return }
                mix.title = name
                mix.purpose = purpose
                mix.settings = settings
                if mix.seeds.isEmpty { mix.seeds = seeds }
                if case .blend = purpose {
                    if mix.tasteMatch == nil { mix.tasteMatch = match?.score }
                    // Echo returns the bridge song as track 0 of a blend.
                    if mix.bridgeSong == nil { mix.bridgeSong = match?.bridgeSong ?? mix.tracks.first?.item }
                }
                library.upsertMix(mix)
                Haptics.success()
                withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : Theme.Motion.delight) { phase = .landed(mix) }
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 900))
                dismiss()
                router.open(.mix(mix.id))
            } catch {
                guard !Task.isCancelled else { return }
                withAnimation(Theme.Motion.smooth) { phase = .editing }
                router.show(error: error, title: "Couldn’t make that mix")
            }
        }
    }

    private func cancel() {
        if phase == .building {
            buildTask?.cancel()
            withAnimation(Theme.Motion.smooth) { phase = .editing }
            refreshMatch(animated: true)
        } else {
            dismiss()
        }
    }
}

// MARK: - Pieces used while building

/// A hairline that fills: progress without a stock bar.
struct ProgressLine: View {
    var fraction: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.hairline.opacity(1.5))
                Capsule().fill(Theme.ink.opacity(0.7))
                    .frame(width: max(4, geo.size.width * min(max(fraction, 0), 1)))
                    .animation(Theme.Motion.smooth, value: fraction)
            }
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }
}

/// "72% taste match" with the song that brings you together.
struct TasteMatchReadout: View {
    let match: TasteMatch
    let friends: [Friend]
    var compact: Bool

    @State private var shown = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: compact ? .center : .leading, spacing: Theme.Space.s) {
            HStack(alignment: .center, spacing: Theme.Space.s) {
                if !compact { AvatarStack(friends, size: 30) }
                Text("\(shown)%")
                    .font(Theme.Typography.number(compact ? 34 : 40))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: Double(shown)))
                VStack(alignment: .leading, spacing: 0) {
                    Text("taste match").font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                    Text(friends.count == 1 ? "you and \(friends[0].firstName)" : "across \(friends.count + 1) of you")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
            if !match.summary.isEmpty {
                Text(match.summary)
                    .font(Theme.Typography.quote)
                    .foregroundStyle(Theme.inkSecondary)
                    .multilineTextAlignment(compact ? .center : .leading)
            }
            if let bridge = match.bridgeSong {
                HStack(spacing: Theme.Space.s) {
                    ArtworkView(bridge, size: 48, glow: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("The song that brings you together")
                            .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                        Text(bridge.name).font(Theme.Typography.headline).foregroundStyle(Theme.ink).lineLimit(1)
                        Text(bridge.artistLine).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                    }
                }
                .padding(.top, Theme.Space.xxs)
            }
        }
        .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(match.score) percent taste match. \(match.bridgeSong.map { "The song that brings you together: \($0.name) by \($0.artistLine)" } ?? "")")
        .onAppear { countUp() }
        .onChange(of: match.score) { countUp() }
    }

    private func countUp() {
        if reduceMotion { shown = match.score; return }
        shown = 0
        withAnimation(.spring(response: 0.9, dampingFraction: 1)) { shown = match.score }
    }
}

#Preview("Studio – for me") {
    let s = AppServices.preview()
    return MixStudioSheet(request: MixRequest(seeds: [SampleData.catalog[2]]))
        .withServices(s)
}

#Preview("Studio – blend") {
    let s = AppServices.preview()
    return MixStudioSheet(request: MixRequest(purpose: .blend([s.library.friends[0].id])))
        .withServices(s)
}
