import SwiftUI
import UniformTypeIdentifiers
import SFCore
import SFDesign

/// First run: four calm pages, each skippable. What it is → connect music → you → first friends.
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case welcome, connect, you, friends }

    @Environment(LibraryStore.self) private var library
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
                case .you: YouPage(name: $name, emoji: $emoji, colorIndex: $colorIndex, onSubmit: next)
                case .friends: FirstFriendsPage()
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
            if step != .friends {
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
        case .connect: "Continue"
        case .you: name.trimmingCharacters(in: .whitespaces).isEmpty ? "Not now" : "Continue"
        case .friends: library.friends.isEmpty ? "Start listening" : "Done"
        }
    }

    private func primary() {
        if step == .friends { finish() } else { next() }
    }

    private func next() { go(1) }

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

private struct WelcomePage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            EchoRings(color: Theme.accent, isAnimating: true, rings: 4)
                .frame(width: 132, height: 132)
                .frame(maxWidth: .infinity)
                .padding(.top, Theme.Space.l)

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text("Remember who put you on.")
                    .font(.system(.largeTitle, design: .serif).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Echo keeps the songs your friends send you, credited to them — and turns the ones you love into mixes.")
                    .font(Theme.Typography.body)
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Theme.Space.l) {
                Point(symbol: "person.2", title: "Picks from friends",
                      text: "Paste a link, a whole group chat, or what's playing. It's saved with who sent it.")
                Point(symbol: "dot.radiowaves.left.and.right", title: "Mixes from a few songs",
                      text: "Start from a few songs, or a friend, and Echo builds the rest.")
                Point(symbol: "heart", title: "Whose taste hits",
                      text: "See which friends you love most — and send the favour back.")
            }
        }
    }

    private struct Point: View {
        let symbol: String, title: String, text: String
        var body: some View {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                    Text(text).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - 2. Connect

private struct ConnectPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            PageTitle("Bring your music",
                      "Connect where you listen — one, both, or neither. You can change this any time in Settings.")
            ConnectServicesView()
        }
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
            PageTitle("What do friends call you?",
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

// MARK: - 4. First friends

private struct FirstFriendsPage: View {
    @Environment(LibraryStore.self) private var library
    @State private var newName = ""
    @State private var showContacts = false
    @State private var showImporter = false
    @State private var importNote: (text: String, ok: Bool)?
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            PageTitle("Who puts you on?",
                      "Add a few people whose taste you trust. You can always add more later.")

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                #if os(iOS)
                Button { showContacts = true } label: {
                    Label("Choose from Contacts", systemImage: "person.crop.circle.badge.plus")
                }
                .buttonStyle(.inline)
                .padding(.leading, -10)
                .background(ContactPicker(isPresented: $showContacts) { picked in
                    for f in picked where !library.friends.contains(where: { $0.contactIdentifier == f.contactIdentifier }) {
                        library.addFriend(f)
                    }
                    if !picked.isEmpty { Haptics.success() }
                })
                #endif

                HStack(spacing: Theme.Space.s) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(newName.isEmpty ? Theme.inkTertiary : Theme.accent)
                        .onTapGesture(perform: add)
                        .accessibilityHidden(true)
                    TextField("Add by name", text: $newName)
                        .font(Theme.Typography.body)
                        .textFieldStyle(.plain)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit(add)
                        #if os(iOS)
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        #endif
                    if !newName.isEmpty {
                        Button("Add", action: add).buttonStyle(.inline)
                    }
                }
                .frame(minHeight: 44)
            }

            if !library.friends.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    ForEach(library.sortedFriends) { f in
                        HStack(spacing: Theme.Space.s) {
                            FriendAvatar(f, size: 36)
                            Text(f.name).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                            Spacer()
                            Button {
                                Haptics.tap()
                                withAnimation(Theme.Motion.smooth) { library.deleteFriend(f.id) }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(Theme.inkTertiary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(f.firstName)")
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(Theme.Motion.smooth, value: library.friends.map(\.id))
            }

            Rectangle().fill(Theme.hairline).frame(height: 1)

            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text("Coming from Spotifriend 1?").font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                Text("Bring your friends and every pick with you. Nothing here is replaced.")
                    .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                Button { showImporter = true } label: {
                    Label("Import a backup", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(.inline)
                .padding(.leading, -10)
                if let importNote {
                    Label(importNote.text, systemImage: importNote.ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(importNote.ok ? Theme.positive : Theme.inkSecondary)
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let r = try library.importData(Data(contentsOf: url))
                importNote = ("Imported \(r.friends) friends and \(r.picks) songs", true)
                Haptics.success()
            } catch {
                importNote = ("That file doesn't look like an Echo or Spotifriend backup.", false)
            }
        }
    }

    private func add() {
        let n = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        Haptics.success()
        withAnimation(Theme.Motion.smooth) { _ = library.addFriend(name: n) }
        newName = ""
        nameFocused = true
    }
}

// MARK: - Shared

private struct PageTitle: View {
    let title: String
    let subtitle: String
    init(_ title: String, _ subtitle: String) { self.title = title; self.subtitle = subtitle }
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title)
                .font(.system(.largeTitle, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle)
                .font(Theme.Typography.body)
                .foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
