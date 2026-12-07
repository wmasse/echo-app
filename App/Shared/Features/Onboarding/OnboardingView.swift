import SwiftUI
import SFCore
import SFDesign

/// First run, value first: see the idea (real covers, credited to friends) → connect and see your
/// own music arrive → credit a friend for a song or two → your name, prefilled. Every step skippable.
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case welcome, connect, credit, you }

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var step: Step = .welcome
    @State private var forward = true
    @State private var name = ""
    @State private var emoji = ""
    @State private var colorIndex = 7

    var body: some View {
        VStack(spacing: 0) {
            topBar
            pages
            bottomBar
        }
        // Light: a soft wash of your colour. Dark ("Gallery"): near-black, colour only where it means something.
        .background(AmbientBackground(Theme.friendColor(colorIndex),
                                      intensity: colorScheme == .dark ? (step == .you ? 0.14 : 0) : (step == .you ? 0.28 : 0.16)))
        .animation(Theme.Motion.smooth, value: colorIndex)
        .onAppear {
            let p = library.profile
            name = p.displayName == "You" ? "" : p.displayName
            emoji = p.emoji
            colorIndex = p.colorIndex
        }
        #if os(macOS)
        .interactiveDismissDisabled()
        #endif
    }

    // MARK: Pages

    @ViewBuilder private var pages: some View {
        #if os(iOS)
        TabView(selection: $step) {
            ForEach(Step.allCases, id: \.self) { s in
                page(s).tag(s)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        #else
        ZStack {
            page(step)
                .id(step)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
        }
        .clipped()
        #endif
    }

    @ViewBuilder private func page(_ s: Step) -> some View {
        ScrollView {
            Group {
                switch s {
                case .welcome: WelcomePage()
                case .connect: ConnectPage()
                case .credit: CreditFriendsPage()
                case .you: YouPage(name: $name, emoji: $emoji, colorIndex: $colorIndex, onSubmit: primary)
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Space.page + Theme.Space.xs)
            .padding(.top, Theme.Space.l)
            .padding(.bottom, Theme.Space.xxl)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            if step != .welcome {
                Button { go(-1) } label: {
                    Label("Back", systemImage: "chevron.left").labelStyle(.iconOnly)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .accessibilityLabel("Back")
                .transition(.opacity)
            }
            Spacer()
            if step != .you {
                Button("Skip") { finish() }
                    .buttonStyle(.inline(Theme.inkSecondary))
                    .accessibilityHint("Finish setting up later")
            }
        }
        .frame(height: 44)
        .padding(.horizontal, Theme.Space.s)
        .padding(.top, Theme.Space.xs)
        .animation(Theme.Motion.smooth, value: step)
    }

    private var bottomBar: some View {
        VStack(spacing: Theme.Space.m) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule()
                        .fill(s == step ? Theme.ink : Theme.inkTertiary.opacity(0.5))
                        .frame(width: s == step ? 18 : 6, height: 6)
                }
            }
            .animation(Theme.Motion.smooth, value: step)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")

            Button(action: primary) {
                Text(primaryTitle)
                    .frame(maxWidth: 320)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.inline(Theme.accent, prominent: true))
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.l)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: "Get started"
        case .connect: music.isAnyConnected ? "Continue" : "Skip for now"
        case .credit: library.picks.isEmpty ? "Not now" : "Continue"
        case .you: "Open Echo"
        }
    }

    private func primary() {
        if step == .you { finish() } else { next() }
    }

    private func next() {
        if step == .credit { prefillName() }
        go(1)
    }

    /// The name your music service knows you by, if you haven't typed one.
    private func prefillName() {
        guard name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        for account in music.accounts {
            if case .connected(let n, _) = account.state { name = n; return }
            if case .limited(let n, _) = account.state, n != account.service.displayName { name = n; return }
        }
    }

    private func go(_ delta: Int) {
        guard let s = Step(rawValue: step.rawValue + delta) else { return }
        saveProfile()
        Haptics.selection()
        forward = delta > 0
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.smooth) { step = s }
    }

    private func saveProfile() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        library.updateProfile {
            if !trimmed.isEmpty { $0.displayName = trimmed }
            $0.emoji = emoji
            $0.colorIndex = colorIndex
        }
    }

    private func finish() {
        saveProfile()
        Haptics.success()
        withAnimation(Theme.Motion.smooth) {
            library.updateProfile { $0.onboardingCompleted = true }
        }
    }
}

// MARK: - 1. Welcome

/// Show, don't tell: real covers, each credited to the friend who sent it.
private struct WelcomePage: View {
    private let wall: [(Int, String, Int)] = [(6, "Maya", 9), (4, "Jordan", 1), (9, "Sam", 4), (2, "Maya", 9), (10, "Jordan", 1), (3, "Sam", 4)]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.s), count: 3), spacing: Theme.Space.s) {
                ForEach(Array(wall.enumerated()), id: \.offset) { i, entry in
                    let item = SampleData.catalog[entry.0]
                    let friend = Friend(name: entry.1, colorIndex: entry.2)
                    GeometryReader { geo in
                        ArtworkView(item, size: geo.size.width, radius: 12)
                            .overlay(alignment: .bottomLeading) {
                                HStack(spacing: 4) {
                                    FriendAvatar(friend, size: 18)
                                    Text(entry.1).font(.system(size: 11, weight: .semibold))
                                }
                                .padding(.leading, 3).padding(.trailing, 8).padding(.vertical, 3)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(6)
                            }
                    }
                    .aspectRatio(1, contentMode: .fit)
                    .rotationEffect(.degrees(i.isMultiple(of: 2) ? -1.5 : 1.5))
                }
            }
            .frame(maxWidth: 340)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            .padding(.top, Theme.Space.s)

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text("Remember who put you on.")
                    .font(.system(.largeTitle, design: .serif).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Every song a friend gets you into, kept with their name on it — and Echo turns the ones you love into mixes, for you and for them.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 2. Connect

private struct ConnectPage: View {
    @Environment(MusicHub.self) private var music
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            OnboardingTitle("Bring your music",
                            "Connect where you listen and your recent plays and liked songs come with you. Or skip — search and previews work without an account.")
            ConnectServicesView()
            if music.isAnyConnected { FoundYourMusic() }
        }
        .animation(Theme.Motion.smooth, value: music.isAnyConnected)
    }
}

// MARK: - 3. You

private struct YouPage: View {
    @Binding var name: String
    @Binding var emoji: String
    @Binding var colorIndex: Int
    var onSubmit: () -> Void
    @FocusState private var nameFocused: Bool

    private let emojis = ["", "🎧", "🌙", "🌊", "🔥", "🌻", "🪩", "🎸", "✨", "🐸", "🍓", "🛼"]

    private var preview: Friend {
        Friend(name: name.isEmpty ? "You" : name, emoji: emoji, colorIndex: colorIndex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            OnboardingTitle("What do friends call you?",
                            "It's how you show up when you send someone a song or an invite.")

            HStack(spacing: Theme.Space.m) {
                FriendAvatar(preview, size: 72)
                    .animation(Theme.Motion.delight, value: emoji)
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Your name", text: $name)
                        .font(.system(.title2, design: .serif).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .textFieldStyle(.plain)
                        .focused($nameFocused)
                        .submitLabel(.next)
                        .onSubmit(onSubmit)
                        #if os(iOS)
                        .textContentType(.givenName)
                        .textInputAutocapitalization(.words)
                        #endif
                    Rectangle().fill(nameFocused ? Theme.accent : Theme.inkTertiary.opacity(0.4)).frame(height: 1)
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text("EMOJI").font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkTertiary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.xs), count: 6), spacing: Theme.Space.xs) {
                    ForEach(emojis, id: \.self) { e in
                        Button {
                            Haptics.selection()
                            emoji = e
                        } label: {
                            ZStack {
                                Circle().fill(emoji == e ? Theme.friendColor(colorIndex).opacity(0.25) : Theme.hairline)
                                if e.isEmpty {
                                    Text(preview.initials).font(.system(size: 15, weight: .semibold, design: .rounded))
                                        .foregroundStyle(Theme.inkSecondary)
                                } else {
                                    Text(e).font(.system(size: 22))
                                }
                            }
                            .frame(width: 44, height: 44)
                            .overlay(Circle().strokeBorder(emoji == e ? Theme.friendColor(colorIndex) : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(e.isEmpty ? "Initials" : e)
                        .accessibilityAddTraits(emoji == e ? .isSelected : [])
                    }
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text("COLOUR").font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkTertiary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.xs), count: 6), spacing: Theme.Space.xs) {
                    ForEach(0..<Theme.friendColors.count, id: \.self) { i in
                        Button {
                            Haptics.selection()
                            colorIndex = i
                        } label: {
                            Circle().fill(Theme.friendColor(i))
                                .frame(width: 30, height: 30)
                                .padding(4)
                                .overlay(Circle().strokeBorder(colorIndex == i ? Theme.ink : .clear, lineWidth: 2))
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Colour \(i + 1)")
                        .accessibilityAddTraits(colorIndex == i ? .isSelected : [])
                    }
                }
            }
        }
    }
}
