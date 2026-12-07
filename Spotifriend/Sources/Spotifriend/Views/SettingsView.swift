import AppKit
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            SpotifySetupView()
                .tabItem { Label("Spotify", systemImage: "music.note") }
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 560, height: 600)
    }
}

/// Step-by-step Spotify connection. Shown in Settings and as a sheet from the main window.
struct SpotifySetupView: View {
    @Environment(SpotifyClient.self) private var spotify
    @Environment(NowPlayingMonitor.self) private var monitor
    @State private var clientIDDraft = ""
    @State private var errorText: String?
    @State private var copied = false
    @State private var loaded = false

    var body: some View {
        Form {
            if spotify.isSignedIn {
                connectedSection
            }

            Section {
                step(1, "Create a Spotify app") {
                    Text("Open the Spotify Developer Dashboard, sign in, and click **Create app**. Any name and description work.")
                    Link(destination: SpotifyConfig.dashboardURL) {
                        Label("Open Developer Dashboard", systemImage: "arrow.up.forward.square")
                    }
                }
                step(2, "Add this Redirect URI") {
                    HStack {
                        Text(SpotifyConfig.redirectURI)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                        Spacer()
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(SpotifyConfig.redirectURI, forType: .string)
                            copied = true
                        }
                    }
                    .padding(8)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    Text("Paste it exactly. Spotify requires 127.0.0.1 and rejects “localhost”. Under APIs, tick **Web API**, then save.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                step(3, "Paste your Client ID") {
                    TextField("Client ID", text: $clientIDDraft, prompt: Text("e.g. 4f2a…"))
                        .font(.body.monospaced())
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { spotify.setClientID(clientIDDraft) }
                    Text("It's on your app's Settings page in the dashboard. No client secret needed: Spotifriend signs in with PKCE.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                step(4, "Connect") {
                    HStack {
                        if spotify.isSigningIn {
                            ProgressView().controlSize(.small)
                            Text("Waiting for you to approve in the browser…").foregroundStyle(.secondary)
                            Spacer()
                            Button("Cancel") { spotify.cancelSignIn() }
                        } else {
                            Button(spotify.isSignedIn ? "Reconnect Spotify" : "Connect Spotify") { connect() }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                                .disabled(clientIDDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                }
            } header: {
                Text(spotify.isSignedIn ? "Setup" : "Connect your Spotify")
            }

            Section {
                Text("Spotify's Development Mode needs the app owner to have **Spotify Premium**, and lets up to 5 people use the app. If Spotify says your account isn't registered, add your Spotify email under **User Management** in the dashboard.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            clientIDDraft = spotify.clientID
        }
    }

    private var connectedSection: some View {
        Section {
            HStack(spacing: 12) {
                AsyncImage(url: spotify.profile?.imageURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.green)
                }
                .frame(width: 40, height: 40)
                .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(spotify.profile?.displayName ?? "Connected").font(.headline)
                    Label("Connected to Spotify", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                Spacer()
                Button("Disconnect", role: .destructive) { spotify.signOut() }
            }
        }
    }

    private func step<Content: View>(_ number: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.green))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                content()
            }
        }
        .padding(.vertical, 4)
    }

    private func connect() {
        spotify.setClientID(clientIDDraft)
        errorText = nil
        Task {
            do {
                try await spotify.signIn()
                NSApp.activate()
                await monitor.refreshNow()
            } catch let error as LoopbackServer.ServerError {
                if case .cancelled = error { return }
                errorText = error.localizedDescription
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

struct SpotifySetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SpotifyClient.self) private var spotify

    var body: some View {
        VStack(spacing: 0) {
            SpotifySetupView()
            HStack {
                Spacer()
                Button(spotify.isSignedIn ? "Done" : "Later") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 640)
        .onChange(of: spotify.isSignedIn) { _, signedIn in
            if signedIn { dismiss() }
        }
    }
}

struct GeneralSettingsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    @AppStorage(NowPlayingMonitor.autoMarkHeardKey) private var autoMarkHeard = true
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    var body: some View {
        Form {
            Section("Listening") {
                Toggle(isOn: $autoMarkHeard) {
                    Text("Mark picks as heard when I play them")
                    Text("When you've played 30 seconds of a friend's pick in Spotify, it moves out of Up Next.")
                }
                Toggle(isOn: $showMenuBarExtra) {
                    Text("Show in the menu bar")
                    Text("See who put you on to what's playing, and credit a friend in one click.")
                }
            }

            Section("Your data") {
                LabeledContent("Library file") {
                    Text(library.fileURL.path(percentEncoded: false))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                HStack {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([library.fileURL])
                    }
                    Spacer()
                    Button("Export Backup…") { router.exportBackup(library) }
                    Button("Import Backup…") { router.importBackup(library) }
                }
                Text("Everything stays on this Mac in a plain JSON file. Your Spotify sign-in is kept in the Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
