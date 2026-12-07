import SwiftUI
import CoreSpotlight
import SFCore
import SFDesign

/// The app's frame: tabs on iPhone, sidebar on Mac/iPad, plus everything that floats over a
/// page — sheets, toasts, alerts, incoming shares, onboarding — and every way into the app
/// (URLs, Handoff, Spotlight). Owned by the shell session.
struct RootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    @Environment(SocialCenter.self) private var social
    @Environment(MusicHub.self) private var music
    @Environment(\.scenePhase) private var scenePhase
    @State private var shell = ShellModel()
    /// The incoming share whose sheet is up (so dismissing it never drops the next one).
    @State private var displayedShare: IncomingShare?

    var body: some View {
        @Bindable var router = router
        @Bindable var shell = shell
        content
            .tint(Theme.accent)
            .overlay { ToastOverlay() }
            // Feature sheets (owned by the feature sessions).
            .sheet(item: $router.addRequest) { AddMusicSheet(request: $0) }
            .sheet(item: $router.friendEdit) { FriendEditorSheet(request: $0) }
            .sheet(item: $router.sendRequest) { SendSheet(request: $0) }
            .sheet(item: $router.mixRequest) { MixStudioSheet(request: $0) }
            .sheet(isPresented: $router.showConnect) { ConnectSheet() }
            .sheet(isPresented: $shell.showInvite) { InviteSheet() }
            .sheet(item: $shell.presentedPick) { route in
                NavigationStack {
                    PickDetailView(pickID: route.id)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { shell.presentedPick = nil } } }
                        .navigationDestination(for: Destination.self) { d in destinationView(d) }
                }
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 560)
                #endif
            }
            #if os(iOS)
            .sheet(isPresented: $shell.showSettings) { SettingsSheet() }
            #endif
            // Until the social session's `.incomingShares()` lands, the shell presents the first pending share.
            .sheet(item: incomingShare, onDismiss: shareDismissed) { item in
                IncomingShareSheet(share: item.share).onAppear { displayedShare = item.share }
            }
            .alert(router.alert?.title ?? "", isPresented: alertShown, presenting: router.alert) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0.message) }
            .onboarding(isPresented: !library.profile.onboardingCompleted)
            .environment(shell)
            .onOpenURL { open($0) }
            .onContinueUserActivity(ShellActivity.friend, perform: continueActivity)
            .onContinueUserActivity(ShellActivity.mix, perform: continueActivity)
            .onContinueUserActivity(ShellActivity.page, perform: continueActivity)
            .onContinueUserActivity(CSSearchableItemActionType, perform: continueSpotlight)
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { a in if let url = a.webpageURL { open(url) } }
            .userActivity(ShellActivity.type(for: router.currentPage), isActive: handoffEligible, handoff)
            .onChange(of: scenePhase) { _, phase in
                // Widgets and Shortcuts may have changed the library file while we were away.
                if phase == .active { library.load() }
            }
            .onChange(of: library.loadError) { _, message in
                if let message { router.alert = AlertMessage(title: "Your library", message: message) }
            }
    }

    @ViewBuilder private var content: some View {
        #if os(iOS)
        AdaptiveShell()
        #else
        SplitShell()
        #endif
    }

    // MARK: Routing

    private func open(_ url: URL) {
        if url.scheme == "spotifriend", url.host == "spotify-callback" { return } // handled by the auth session
        if router.handleDeepLink(url) { return }
        if shell.handleExtraLink(url, router: router) { return }
        if social.handle(url) { return }
        if url.scheme == "spotifriend" { return }
        // A plain music link (e.g. dragged onto the Dock icon, or "Open in Spotifriend").
        Task {
            if let items = try? await music.items(fromLinksIn: url.absoluteString), !items.isEmpty {
                router.addMusic(items: items)
            }
        }
    }

    private func continueActivity(_ activity: NSUserActivity) {
        if let token = activity.userInfo?[ShellActivity.tokenKey] as? String { router.open(token: token) }
    }

    private func continueSpotlight(_ activity: NSUserActivity) {
        guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
        if id.hasPrefix("pick/"), let uuid = UUID(uuidString: String(id.dropFirst(5))) {
            shell.presentedPick = PickRoute(id: uuid)
        } else {
            router.open(token: id)
        }
    }

    // MARK: Handoff

    private var handoffEligible: Bool {
        switch router.currentPage {
        case .friend(let id): library.friend(id) != nil
        case .mix(let id): library.mix(id) != nil
        case .settings: false
        default: true
        }
    }

    private func handoff(_ activity: NSUserActivity) {
        let page = router.currentPage
        activity.userInfo = [ShellActivity.tokenKey: page.token]
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        switch page {
        case .friend(let id): activity.title = library.friend(id).map { "\($0.name) on Spotifriend" }
        case .mix(let id): activity.title = library.mix(id)?.title
        default: activity.title = page.title
        }
        activity.targetContentIdentifier = page.token
    }

    // MARK: Bindings

    private var alertShown: Binding<Bool> {
        Binding(get: { router.alert != nil }, set: { if !$0 { router.alert = nil } })
    }

    private var incomingShare: Binding<IdentifiedShare?> {
        Binding(
            get: { library.profile.onboardingCompleted ? social.pending.first.map(IdentifiedShare.init) : nil },
            set: { new in
                // Swiped away: forget the share that was showing — only that one, and only if the
                // sheet didn't already accept/dismiss it (then the next pending share comes up).
                if new == nil, let shown = displayedShare, social.pending.contains(shown) { social.dismiss(shown) }
            }
        )
    }

    private func shareDismissed() { displayedShare = nil }
}

/// `IncomingShare` isn't Identifiable; give the sheet a stable identity per share.
struct IdentifiedShare: Identifiable {
    let share: IncomingShare
    var id: Int { share.hashValue }
}

#if os(iOS)
/// Tabs in compact width (iPhone, iPad slide-over), the sidebar when there's room (iPad).
private struct AdaptiveShell: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    var body: some View {
        if sizeClass == .regular { SplitShell() } else { PhoneTabs() }
    }
}

/// Settings as a sheet on iPhone / iPad.
private struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SettingsView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
#endif

/// Connect Spotify / Apple Music on its own (from `router.showConnect`).
private struct ConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                ConnectServicesView()
                    .padding(Theme.Space.page)
            }
            .pageBackground()
            .navigationTitle("Music services")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 560, height: 520)
        #endif
        .presentationDetents([.medium, .large])
    }
}

private extension View {
    /// First run: a full-screen cover on iPhone/iPad, a sheet over the window on Mac.
    @ViewBuilder func onboarding(isPresented: Bool) -> some View {
        let binding = Binding(get: { isPresented }, set: { _ in })
        #if os(iOS)
        fullScreenCover(isPresented: binding) { OnboardingView() }
        #else
        sheet(isPresented: binding) { OnboardingView().frame(width: 640, height: 640) }
        #endif
    }
}
