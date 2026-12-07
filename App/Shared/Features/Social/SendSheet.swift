import SwiftUI
import SFCore
import SFDesign
import SFSocial
#if os(iOS)
import MessageUI
import Contacts
#endif

/// Send a song to friends: choose who (recents first), add a note, then send — straight to their
/// Spotifriend inbox when they're linked and online is on, otherwise as a link (Messages / share sheet)
/// with an image card. Every send is recorded in `library.sent`.
struct SendSheet: View {
    let request: SendRequest

    @Environment(LibraryStore.self) private var library
    @Environment(SocialCenter.self) private var social
    @Environment(MusicHub.self) private var music
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var selected: [UUID] = []
    @State private var note = ""
    @State private var item: MusicItem
    @State private var card: ShareCardImage?
    @State private var storyCard: ShareCardImage?
    @State private var recorded = false
    @State private var sendingOnline = false
    #if os(iOS)
    @State private var composer: MessageDraft?
    #endif
    @FocusState private var noteFocused: Bool

    init(request: SendRequest) {
        self.request = request
        _item = State(initialValue: request.item)
        _selected = State(initialValue: request.friendIDs)
    }

    private var friends: [Friend] { library.friendsByRecency }
    private var chosen: [Friend] { library.friends(selected) }
    private var linkedChosen: [Friend] { chosen.filter(\.isLinked) }
    private var canSendOnline: Bool { social.isOnlineAvailable && library.profile.handle != nil && !linkedChosen.isEmpty }

    private var pick: SharedPick {
        let p = library.profile
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return SharedPick(item: item, fromName: p.shareName, fromHandle: p.handle,
                          fromEmoji: p.emoji.isEmpty ? nil : p.emoji, note: n.isEmpty ? nil : n)
    }
    private var link: URL { social.backend.link(for: pick) }

    private var messageText: String {
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let lead = n.isEmpty ? "You need to hear “\(item.name)” by \(item.primaryArtist)." : n
        return "\(lead)\n\(link.absoluteString)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                SheetHeader(eyebrow: "Send") { dismiss() }
                hero
                recipients
                noteField
                actions
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AmbientBackground(item.tint, intensity: 0.28))
        .socialSheetFrame()
        .task { await prepare() }
        .task(id: note) { await renderCard() }
        #if os(iOS)
        .sheet(item: $composer) { draft in
            MessageComposer(draft: draft) { sent in
                composer = nil
                if sent { finish(sentBy: "Messages") }
            }
            .ignoresSafeArea()
        }
        #endif
    }

    // MARK: Sections

    private var hero: some View {
        HStack(spacing: Theme.Space.m) {
            ArtworkView(item, size: 88, glow: true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).font(Theme.Typography.editorial).foregroundStyle(Theme.ink).lineLimit(2)
                Text(item.subtitle).font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var recipients: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("To", subtitle: chosen.isEmpty ? "Choose friends, or just share the link" : chosen.map(\.firstName).formatted(.list(type: .and)))
            if friends.isEmpty {
                Text("Add friends to keep track of what you send them. You can still share the link.")
                    .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Theme.Space.m) {
                        ForEach(friends) { f in friendToggle(f) }
                    }
                    .padding(.vertical, Theme.Space.xs)
                    .padding(.horizontal, 2)
                }
                .scrollClipDisabled()
            }
        }
    }

    private func friendToggle(_ f: Friend) -> some View {
        let isOn = selected.contains(f.id)
        return Button {
            Haptics.selection()
            withAnimation(Theme.Motion.delight) {
                if isOn { selected.removeAll { $0 == f.id } } else { selected.append(f.id) }
            }
        } label: {
            VStack(spacing: 6) {
                FriendAvatar(f, size: 56, ring: isOn)
                    .overlay(alignment: .bottomTrailing) {
                        if isOn {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white, Theme.accent)
                                .background(Circle().fill(Theme.ground).padding(1))
                                .offset(x: 4, y: 4)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                Text(f.firstName).font(Theme.Typography.caption)
                    .foregroundStyle(isOn ? Theme.ink : Theme.inkSecondary).lineLimit(1)
                if f.isLinked {
                    Image(systemName: "dot.radiowaves.up.forward").font(.system(size: 9)).foregroundStyle(Theme.inkTertiary)
                        .accessibilityLabel("On Spotifriend")
                }
            }
            .frame(width: 68)
        }
        .buttonStyle(.tactile)
        .accessibilityLabel(f.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var noteField: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text("NOTE").font(Theme.Typography.eyebrow).foregroundStyle(Theme.inkSecondary)
            TextField("Why they need this (“the bridge at 2:10”)", text: $note, axis: .vertical)
                .font(Theme.Typography.quote)
                .foregroundStyle(Theme.ink)
                .lineLimit(1...5)
                .focused($noteFocused)
                .textFieldStyle(.plain)
                .padding(.vertical, Theme.Space.s)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                .onChange(of: note) { _, v in
                    if v.count > LinkCodec.maxNoteLength { note = String(v.prefix(LinkCodec.maxNoteLength)) }
                }
        }
    }

    @ViewBuilder private var actions: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            if canSendOnline {
                Button { Task { await sendOnline() } } label: {
                    Label(sendingOnline ? "Sending…" : "Send to \(linkedChosen.map(\.firstName).formatted(.list(type: .and)))",
                          systemImage: "paperplane.fill")
                }
                .buttonStyle(.inline(Theme.accent, prominent: true))
                .disabled(sendingOnline)
                if linkedChosen.count < chosen.count {
                    Text("\(chosen.filter { !$0.isLinked }.map(\.firstName).formatted(.list(type: .and))) aren't on Spotifriend yet — share the link with them too.")
                        .font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                }
            }

            HStack(spacing: Theme.Space.xs) {
                #if os(iOS)
                if MFMessageComposeViewController.canSendText() {
                    Button { Task { await openMessages() } } label: { Label("Messages", systemImage: "message.fill") }
                        .buttonStyle(.inline(Theme.accent, prominent: !canSendOnline))
                }
                #endif
                ShareLink(item: link, subject: Text(item.name), message: Text(messageText),
                          preview: SharePreview("\(item.name) — \(item.primaryArtist)", image: card?.image ?? Image(systemName: "music.note"))) {
                    Label(canMessage || canSendOnline ? "Share link" : "Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.inline(Theme.accent, prominent: !canMessage && !canSendOnline))
                .simultaneousGesture(TapGesture().onEnded { record() })
                Spacer(minLength: 0)
            }

            HStack(spacing: Theme.Space.xs) {
                if let storyCard {
                    ShareLink(item: storyCard, preview: SharePreview("\(item.name) story card", image: storyCard.image)) {
                        Label("Story card", systemImage: "photo")
                    }
                    .buttonStyle(.inline)
                    .simultaneousGesture(TapGesture().onEnded { record() })
                }
                Button {
                    copyToPasteboard(link.absoluteString)
                    record()
                    router.show("Link copied", symbol: "link")
                } label: { Label("Copy link", systemImage: "link") }
                .buttonStyle(.inline)
            }
        }
    }

    private var canMessage: Bool {
        #if os(iOS)
        MFMessageComposeViewController.canSendText()
        #else
        false
        #endif
    }

    // MARK: Work

    private func prepare() async {
        if item.artworkURL == nil || item.previewURL == nil {
            let enriched = await music.enrich(item)
            item.merge(enriched)
        }
        await renderCard()
        let p = library.profile
        storyCard = await ShareCardRenderer.render(
            .pick(item: item, eyebrow: "\(p.shareName) thinks you'll love", note: nil,
                  personName: p.shareName, personColor: p.colorIndex), format: .story)
    }

    private func renderCard() async {
        try? await Task.sleep(for: .milliseconds(card == nil ? 0 : 400)) // debounce typing
        guard !Task.isCancelled else { return }
        let p = library.profile
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        card = await ShareCardRenderer.render(
            .pick(item: item, eyebrow: "\(p.shareName) thinks you'll love", note: n.isEmpty ? nil : n,
                  personName: p.shareName, personColor: p.colorIndex), format: .landscape)
    }

    /// Records the send once per sheet (sharing a link and a card is still one send).
    private func record() {
        guard !recorded else { return }
        recorded = true
        library.recordSent(item, to: selected, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func sendOnline() async {
        sendingOnline = true
        defer { sendingOnline = false }
        do {
            try await social.backend.send(pick, toHandles: linkedChosen.compactMap(\.remoteHandle))
            record()
            Haptics.success()
            finish(sentBy: nil)
        } catch {
            router.show(error: error, title: "Couldn't send")
        }
    }

    private func finish(sentBy channel: String?) {
        record()
        let names = chosen.map(\.firstName).formatted(.list(type: .and))
        router.show(names.isEmpty ? "Sent" : "Sent to \(names)", symbol: "paperplane.fill")
        dismiss()
    }

    #if os(iOS)
    private func openMessages() async {
        let phones = await phoneNumbers(for: chosen)
        composer = MessageDraft(recipients: phones, body: messageText, image: card?.png)
    }

    /// Phone numbers for friends picked from Contacts (only if Contacts access was already granted).
    private func phoneNumbers(for friends: [Friend]) async -> [String] {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return [] }
        let ids = friends.compactMap(\.contactIdentifier)
        guard !ids.isEmpty else { return [] }
        return await Task.detached {
            let store = CNContactStore()
            let keys = [CNContactPhoneNumbersKey as CNKeyDescriptor]
            return ids.compactMap { id in
                (try? store.unifiedContact(withIdentifier: id, keysToFetch: keys))?.phoneNumbers.first?.value.stringValue
            }
        }.value
    }
    #endif
}

func copyToPasteboard(_ string: String) {
    #if os(iOS)
    UIPasteboard.general.string = string
    #else
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(string, forType: .string)
    #endif
}

#if os(iOS)
struct MessageDraft: Identifiable {
    let id = UUID()
    var recipients: [String]
    var body: String
    var image: Data?
}

/// Messages with the link and the card attached.
struct MessageComposer: UIViewControllerRepresentable {
    let draft: MessageDraft
    let done: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.messageComposeDelegate = context.coordinator
        vc.recipients = draft.recipients
        vc.body = draft.body
        if let image = draft.image, MFMessageComposeViewController.canSendAttachments() {
            vc.addAttachmentData(image, typeIdentifier: "public.png", filename: "Spotifriend.png")
        }
        return vc
    }

    func updateUIViewController(_ vc: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let done: (Bool) -> Void
        init(done: @escaping (Bool) -> Void) { self.done = done }
        func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            done(result == .sent)
        }
    }
}
#endif

#Preview {
    let s = AppServices.preview()
    return SendSheet(request: SendRequest(item: SampleData.catalog[1], friendIDs: []))
        .environment(s).environment(s.library).environment(s.music).environment(s.echo).environment(s.social).environment(s.router)
}
