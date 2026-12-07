import SwiftUI
import UniformTypeIdentifiers
import SFCore
import SFDesign
#if os(macOS)
import AppKit
#endif

/// Settings: a page in a sheet on iPhone/iPad (the shell adds the Done button), and the
/// standard Settings window with tabs on Mac.
struct SettingsView: View {
    var body: some View {
        #if os(macOS)
        TabView {
            Tab("Accounts", systemImage: "person.crop.circle") {
                SettingsPane { AccountsSection() }
            }
            Tab("General", systemImage: "gearshape") {
                SettingsPane {
                    ListeningSection()
                    MenuBarSection()
                }
            }
            Tab("Sharing", systemImage: "person.2") {
                SettingsPane { SharingSection() }
            }
            Tab("Data", systemImage: "externaldrive") {
                SettingsPane {
                    DataSection()
                    PrivacySection()
                }
            }
            Tab("About", systemImage: "info.circle") {
                SettingsPane { AboutSection() }
            }
        }
        .frame(width: 600)
        .frame(minHeight: 460, idealHeight: 540)
        #else
        SettingsPane {
            AccountsSection()
            ListeningSection()
            SharingSection()
            DataSection()
            PrivacySection()
            AboutSection()
        }
        .navigationTitle("Settings")
        #endif
    }
}

/// A grouped form on the app's own paper ground.
private struct SettingsPane<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.ground.ignoresSafeArea())
    }
}

/// Row helper: a title and a quiet explanation underneath.
private struct Explained: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(Theme.ink)
            Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Accounts

private struct AccountsSection: View {
    @Environment(MusicHub.self) private var music
    @Environment(LibraryStore.self) private var library
    @AppStorage(SettingsKeys.spotifyClientIDOverride) private var clientID = ""
    @State private var showDeveloper = false
    @State private var copied = false

    var body: some View {
        Section {
            ServiceConnectRow(service: .appleMusic, allowsDisconnect: true)
            ServiceConnectRow(service: .spotify, allowsDisconnect: true)
            if !music.connectedServices.isEmpty {
                Picker(selection: preferred) {
                    ForEach(music.connectedServices) { s in Text(s.displayName).tag(Optional(s)) }
                } label: {
                    Explained(title: "Play and save on",
                              detail: "Where songs play and mixes are saved. Links you send open on your friend's service either way.")
                }
            }
        } header: {
            Text("Music services")
        } footer: {
            Text("Without an account, search, artwork and 30-second previews still work.")
        }

        Section {
            DisclosureGroup("Spotify developer settings", isExpanded: $showDeveloper) {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    TextField("Client ID", text: $clientID, prompt: Text("Use the built-in app"))
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    Text("Spotify only lets a new app sign in a handful of accounts. If yours is turned away, create your own app in Spotify's developer dashboard, add this redirect URI, and paste its Client ID here.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text(AppConfig.spotifyRedirectURI)
                            .font(.caption.monospaced())
                            .foregroundStyle(Theme.ink)
                            .textSelection(.enabled)
                        Spacer()
                        Button(copied ? "Copied" : "Copy") {
                            copy(AppConfig.spotifyRedirectURI)
                            copied = true
                        }
                        .buttonStyle(.inline)
                    }
                    Link(destination: URL(string: "https://developer.spotify.com/dashboard")!) {
                        Label("Open Spotify's dashboard", systemImage: "arrow.up.forward")
                    }
                    .buttonStyle(.inline)
                    .padding(.leading, -10)
                }
                .padding(.vertical, Theme.Space.xs)
            }
            .tint(Theme.ink)
        }
    }

    private var preferred: Binding<MusicService?> {
        Binding(
            get: { music.activeService },
            set: { s in
                music.preferredService = s
                library.updateProfile { $0.preferredService = s }
            }
        )
    }
}

// MARK: - Listening

private struct ListeningSection: View {
    @Environment(MusicHub.self) private var music
    @AppStorage(SettingsKeys.autoMarkHeard) private var autoMarkHeard = true
    @AppStorage(SettingsKeys.nowPlayingPolling) private var polling = true

    var body: some View {
        Section("Listening") {
            Toggle(isOn: $polling) {
                Explained(title: "Notice what's playing",
                          detail: "Checks Spotify or Apple Music every few seconds so the app can tell you who put you on to the song.")
            }
            .onChange(of: polling) { _, on in
                if on { music.startPolling() } else { music.stopPolling() }
            }
            Toggle(isOn: $autoMarkHeard) {
                Explained(title: "Mark picks heard after 30 seconds",
                          detail: "When you've listened to a friend's pick for 30 seconds, it leaves Up Next.")
            }
            .disabled(!polling)
        }
    }
}

// MARK: - Menu bar (Mac)

private struct MenuBarSection: View {
    @AppStorage(SettingsKeys.showMenuBarExtra) private var showMenuBarExtra = true
    var body: some View {
        #if os(macOS)
        Section("Menu bar") {
            Toggle(isOn: $showMenuBarExtra) {
                Explained(title: "Show Spotifriend in the menu bar",
                          detail: "See who put you on to what's playing, and credit a friend in one click.")
            }
        }
        #endif
    }
}

// MARK: - Sharing

private struct SharingSection: View {
    @Environment(LibraryStore.self) private var library
    @Environment(SocialCenter.self) private var social
    @State private var name = ""
    @State private var emoji = ""
    @State private var handle = ""
    @State private var claiming = false
    @State private var handleNote: String?
    @State private var showInvite = false

    var body: some View {
        Section {
            HStack(spacing: Theme.Space.s) {
                FriendAvatar(me, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Your name", text: $name)
                        .font(Theme.Typography.headline)
                        .onSubmit(saveName)
                    Text("How you appear on songs you send").font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
            TextField("Emoji", text: $emoji, prompt: Text("Optional"))
                .onChange(of: emoji) { _, e in
                    let one = e.last.map(String.init) ?? ""
                    if one != e { emoji = one }
                    library.updateProfile { $0.emoji = one }
                }
            HStack {
                TextField("Handle", text: $handle, prompt: Text("yourname"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit(claim)
                if claiming {
                    ProgressView().controlSize(.small)
                } else if social.isOnlineAvailable, normalizedHandle != (library.profile.handle ?? ""), !normalizedHandle.isEmpty {
                    Button("Claim", action: claim).buttonStyle(.inline)
                }
            }
            Button { showInvite = true } label: {
                Label("Invite a friend", systemImage: "person.crop.circle.badge.plus")
            }
            .buttonStyle(.inline)
            .padding(.leading, -10)
        } header: {
            Text("You")
        } footer: {
            Text(handleNote ?? (social.isOnlineAvailable
                ? "A handle lets friends send you songs straight to your inbox."
                : "Handles need iCloud. Links you send work without one."))
        }
        .onAppear {
            name = library.profile.displayName
            emoji = library.profile.emoji
            handle = library.profile.handle ?? ""
        }
        .onChange(of: name) { _, _ in saveName() }
        .sheet(isPresented: $showInvite) { InviteSheet() }
    }

    private var me: Friend {
        Friend(name: name.isEmpty ? "You" : name, emoji: emoji, colorIndex: library.profile.colorIndex)
    }

    private var normalizedHandle: String {
        handle.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "@", with: "")
    }

    private func saveName() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != library.profile.displayName else { return }
        library.updateProfile { $0.displayName = n }
    }

    private func claim() {
        let h = normalizedHandle
        guard !h.isEmpty, social.isOnlineAvailable else { return }
        claiming = true
        Task {
            defer { claiming = false }
            do {
                var profile = library.profile
                profile.handle = h
                try await social.backend.claimHandle(h, profile: profile)
                library.updateProfile { $0.handle = h }
                handleNote = "You're @\(h)."
                Haptics.success()
            } catch {
                handleNote = error.localizedDescription
            }
        }
    }
}

// MARK: - Data

private struct DataSection: View {
    @Environment(LibraryStore.self) private var library
    @State private var exportDoc: BackupDocument?
    @State private var showImporter = false
    @State private var confirmReset = false
    @State private var note: String?

    var body: some View {
        Section {
            LabeledContent("In your library") {
                Text(summary).foregroundStyle(Theme.inkSecondary)
            }
            Button {
                do { exportDoc = try Backup.makeDocument(library) } catch { note = error.localizedDescription }
            } label: {
                Label("Export a backup…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.inline)
            .padding(.leading, -10)
            Button { showImporter = true } label: {
                Label("Import a backup…", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.inline)
            .padding(.leading, -10)
            #if os(macOS)
            if let url = library.fileURL {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Label("Show library file in Finder", systemImage: "folder")
                }
                .buttonStyle(.inline)
                .padding(.leading, -10)
            }
            #endif
            Button(role: .destructive) { confirmReset = true } label: {
                Label("Erase friends and picks…", systemImage: "trash")
            }
            .buttonStyle(.inline(Theme.loved))
            .padding(.leading, -10)
        } header: {
            Text("Your data")
        } footer: {
            Text(note ?? "Backups are one readable JSON file. Imports from this version or Spotifriend 1 are merged — nothing you have is replaced.")
        }
        .fileExporter(isPresented: Binding(get: { exportDoc != nil }, set: { if !$0 { exportDoc = nil } }),
                      document: exportDoc, contentType: .json, defaultFilename: BackupDocument.defaultFilename) { result in
            switch result {
            case .success: note = "Backup saved."
            case .failure(let e): note = e.localizedDescription
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let r = try library.importData(Data(contentsOf: url))
                note = "Imported \(r.friends) new friends and \(r.picks) new songs."
            } catch {
                note = "That file doesn't look like a Spotifriend backup."
            }
        }
        .confirmationDialog("Erase all friends, picks and mixes?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Erase Everything", role: .destructive) { reset() }
            Button("Export a Backup First") {
                exportDoc = try? Backup.makeDocument(library)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone. Your name and music accounts stay.")
        }
    }

    private var summary: String {
        let f = library.friends.count, p = library.picks.count, m = library.mixes.count
        return "\(f) \(f == 1 ? "friend" : "friends") · \(p) \(p == 1 ? "pick" : "picks") · \(m) \(m == 1 ? "mix" : "mixes")"
    }

    private func reset() {
        var fresh = LibraryFile()
        fresh.profile = library.profile
        library.replaceAll(with: fresh)
        note = "Erased. A clean slate."
        Haptics.success()
    }
}

// MARK: - Privacy

private struct PrivacySection: View {
    var body: some View {
        Section("Privacy") {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text("Your friends and picks live on this device, in a file only Spotifriend and its widgets read.")
                Text("Nothing leaves it unless you send a song, share an invite or mix, or connect a music service — and then only what that needs.")
                Text("No ads. No tracking. No selling anything to anyone.")
            }
            .font(Theme.Typography.meta)
            .foregroundStyle(Theme.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, Theme.Space.xxs)
        }
    }
}

// MARK: - About

private struct AboutSection: View {
    var body: some View {
        Section {
            HStack(spacing: Theme.Space.m) {
                EchoRings(color: Theme.accent, isAnimating: false, rings: 4)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Spotifriend").font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                    Text("Version \(version)").font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                }
            }
            .padding(.vertical, Theme.Space.xxs)
            Text("Remember who put you on, and make mixes from what you love.")
                .font(Theme.Typography.quote)
                .foregroundStyle(Theme.inkSecondary)
        } header: {
            Text("About")
        }

        Section {
            Credit(name: "Apple Music", detail: "Song search, artwork and 30-second previews, with or without an account. Apple Music is a trademark of Apple Inc.",
                   url: "https://www.apple.com/apple-music/")
            Credit(name: "Spotify", detail: "Song details and playback when you connect. Spotify is a trademark of Spotify AB. Spotifriend isn't made by or affiliated with Spotify.",
                   url: "https://www.spotify.com")
            Credit(name: "Last.fm", detail: "Similar artists and tags that help Echo build mixes. Powered by AudioScrobbler.",
                   url: "https://www.last.fm")
            Credit(name: "Odesli (song.link)", detail: "Finds the same song on the other service so links open for everyone.",
                   url: "https://odesli.co")
            Credit(name: "Echo", detail: "The mix engine, from myechosounds.com.",
                   url: "https://myechosounds.com")
        } header: {
            Text("Made with")
        }
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(v) (\(b))"
    }

    private struct Credit: View {
        let name: String, detail: String, url: String
        var body: some View {
            Link(destination: URL(string: url)!) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(Theme.Typography.body.weight(.medium)).foregroundStyle(Theme.ink)
                        Text(detail).font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Theme.Space.xs)
                    Image(systemName: "arrow.up.forward").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Helpers

private func copy(_ string: String) {
    #if os(iOS)
    UIPasteboard.general.string = string
    #else
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(string, forType: .string)
    #endif
}
