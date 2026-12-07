import SwiftUI

struct ContentView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        NavigationSplitView {
            SidebarView()
        } detail: {
            detail
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !spotify.isSignedIn { ConnectBanner() }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            router.addMusic()
                        } label: {
                            Label("Add Music", systemImage: "plus")
                        }
                        .help("Add something a friend put you on to (⌘N)")
                    }
                }
        }
        .sheet(item: $router.addRequest) { AddMusicSheet(request: $0) }
        .sheet(item: $router.personEdit) { PersonEditorSheet(request: $0) }
        .sheet(item: $router.recommendationEdit) { EditRecommendationSheet(rec: $0.rec) }
        .sheet(isPresented: $router.showSpotifySetup) { SpotifySetupSheet() }
        .overlay(alignment: .bottom) { ToastOverlay() }
        .alert(
            router.alert?.title ?? "",
            isPresented: Binding(get: { router.alert != nil }, set: { if !$0 { router.alert = nil } }),
            presenting: router.alert
        ) { _ in
            Button("OK") {}
        } message: { alert in
            Text(alert.message)
        }
        .frame(minWidth: 860, minHeight: 540)
        .onAppear {
            if let error = library.loadError { router.alert = AlertMessage(title: "Library problem", message: error) }
            if !spotify.isConfigured && library.recommendations.isEmpty { router.showSpotifySetup = true }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch router.selection ?? .upNext {
        case .upNext:
            RecommendationListView(scope: .upNext)
                .navigationTitle("Up Next")
                .navigationSubtitle("Picks you haven't heard yet")
        case .all:
            RecommendationListView(scope: .all)
                .navigationTitle("All Music")
                .navigationSubtitle("\(library.recommendations.count) picks from \(library.people.count) friends")
        case .insights:
            InsightsView()
        case .person(let id):
            PersonDetailView(personID: id)
                .id(id)
        }
    }
}

private struct ConnectBanner: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "link.badge.plus").foregroundStyle(.green)
            Text("Connect Spotify to search, play, and see who put you on to what's playing.")
                .font(.callout)
            Spacer()
            Button("Set Up Spotify") { router.showSpotifySetup = true }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.green.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
    }
}
