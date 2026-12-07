import SwiftUI
import SFCore
import SFDesign
import SFSocial

/// Your invite card: a QR code and a link that adds you as a friend in one tap, with a few songs you love.
/// When the online layer is available you can also claim a handle, which links you both for
/// two-way sends, live listening and reactions.
struct InviteSheet: View {
    @Environment(LibraryStore.self) private var library
    @Environment(SocialCenter.self) private var social
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var handle = ""
    @State private var claiming = false
    @State private var handleError: String?
    @State private var qr: CGImage?
    @State private var card: ShareCardImage?
    @FocusState private var focus: Field?

    enum Field { case name, handle }

    private var profile: UserProfile { library.profile }
    private var invite: FriendInvite {
        FriendInvite(name: profile.shareName, handle: profile.handle, emoji: profile.emoji.isEmpty ? nil : profile.emoji,
                     colorIndex: profile.colorIndex, preferredService: profile.preferredService,
                     favorites: library.inviteFavorites)
    }
    private var link: URL { social.backend.link(for: invite) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                SheetHeader(eyebrow: "Invite a friend") { dismiss() }
                identity
                qrBlock
                actions
                if social.isOnlineAvailable { handleBlock }
                favorites
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AmbientBackground(profile.asFriend.color, intensity: 0.32))
        .socialSheetFrame()
        .onAppear {
            name = profile.displayName
            handle = profile.handle ?? ""
        }
        .task(id: link) {
            qr = QRCode.image(for: link.absoluteString)
            card = await ShareCardRenderer.render(tasteContent, format: .story)
        }
    }

    // MARK: Sections

    private var identity: some View {
        HStack(spacing: Theme.Space.m) {
            FriendAvatar(profile.asFriend, size: 64)
            VStack(alignment: .leading, spacing: 2) {
                TextField("Your name", text: $name)
                    .font(Theme.Typography.editorial)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
                    .onSubmit(saveName)
                    .onChange(of: focus) { old, _ in if old == .name { saveName() } }
                Text(profile.handle.map { "@\($0)" } ?? "This is how you'll appear to friends")
                    .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            }
        }
    }

    private var qrBlock: some View {
        VStack(spacing: Theme.Space.s) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Color.white)
                if let qr {
                    Image(decorative: qr, scale: 1).resizable().interpolation(.none).scaledToFit().padding(Theme.Space.l)
                        .accessibilityLabel("QR code for your invite link")
                }
            }
            .frame(width: 240, height: 240)
            .shadow(color: profile.asFriend.color.opacity(0.35), radius: 24, y: 10)
            Text("Point a camera here to add \(profile.displayName.isEmpty ? "you" : profile.asFriend.firstName)")
                .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var actions: some View {
        HStack(spacing: Theme.Space.xs) {
            ShareLink(item: link, subject: Text("Add me on Spotifriend"),
                      message: Text("Add me on Spotifriend so we can swap songs:"),
                      preview: SharePreview("Add \(profile.shareName) on Spotifriend", image: card?.image ?? Image(systemName: "person.crop.circle.badge.plus"))) {
                Label("Share invite", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.inline(Theme.accent, prominent: true))
            Button {
                copyToPasteboard(link.absoluteString)
                router.show("Invite link copied", symbol: "link")
            } label: { Label("Copy link", systemImage: "link") }
            .buttonStyle(.inline)
            if let card {
                ShareLink(item: card, preview: SharePreview("Your taste card", image: card.image)) {
                    Label("Taste card", systemImage: "photo")
                }
                .buttonStyle(.inline)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var handleBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            SectionHeader("Your handle", subtitle: "Friends who add you by handle can send you songs directly, see what you're playing and react.")
            HStack(spacing: Theme.Space.xs) {
                Text("@").font(Theme.Typography.headline).foregroundStyle(Theme.inkTertiary)
                TextField("handle", text: $handle)
                    .font(Theme.Typography.headline)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .handle)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    #endif
                    .onSubmit { Task { await claim() } }
                    .onChange(of: handle) { _, _ in handleError = nil }
                Button { Task { await claim() } } label: {
                    Text(claiming ? "Saving…" : Handle.normalize(handle) == profile.handle ? "Saved" : "Save")
                }
                .buttonStyle(.inline)
                .disabled(claiming || !Handle.isValid(handle) || Handle.normalize(handle) == profile.handle)
            }
            .padding(.vertical, Theme.Space.xxs)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            if let handleError {
                Text(handleError).font(Theme.Typography.caption).foregroundStyle(Theme.loved)
            } else if !handle.isEmpty, !Handle.isValid(handle) {
                Text(SocialError.invalidHandle.localizedDescription).font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
            }
        }
    }

    @ViewBuilder private var favorites: some View {
        let favs = invite.favorites
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("On your card", subtitle: favs.isEmpty ? "Love a few songs and they'll ride along, so your page isn't empty on their phone." : "Songs you love ride along with your invite.")
            if !favs.isEmpty {
                HStack(spacing: Theme.Space.s) {
                    ForEach(favs, id: \.id) { ArtworkView($0, size: 56) }
                }
            }
        }
    }

    // MARK: Work

    private var tasteContent: ShareCardContent {
        let loved = library.loved
        let artists = Dictionary(grouping: library.picks, by: \.item.primaryArtist)
            .filter { !$0.key.isEmpty }.sorted { $0.value.count > $1.value.count }.prefix(4).map(\.key)
        let headline = artists.isEmpty ? "Always looking for the next song" : "Lately: \(artists.prefix(3).formatted(.list(type: .and)))"
        return .taste(name: profile.shareName, headline: headline, tags: Array(Set(library.friends.flatMap(\.tasteTags))).sorted().prefix(4).map { $0 },
                      items: invite.favorites.isEmpty ? Array(library.picks.prefix(4).map(\.item)) : invite.favorites,
                      stats: [("\(library.friends.count)", "friends"), ("\(library.picks.count)", "picks"), ("\(loved.count)", "loved")],
                      colorIndex: profile.colorIndex)
    }

    private func saveName() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard n != profile.displayName else { return }
        library.updateProfile { $0.displayName = n }
    }

    private func claim() async {
        let h = Handle.normalize(handle)
        guard Handle.isValid(h), h != profile.handle else { return }
        claiming = true
        defer { claiming = false }
        saveName()
        do {
            try await social.backend.claimHandle(h, profile: profile)
            library.updateProfile { $0.handle = h }
            Haptics.success()
            router.show("You're @\(h)", symbol: "at")
        } catch {
            handleError = error.localizedDescription
        }
    }
}

#Preview {
    let s = AppServices.preview()
    return InviteSheet()
        .environment(s).environment(s.library).environment(s.music).environment(s.echo).environment(s.social).environment(s.router)
}
