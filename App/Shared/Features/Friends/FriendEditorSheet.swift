import SwiftUI
import PhotosUI
import SFCore
import SFDesign

/// Add or edit a friend: who they are (name, emoji or photo, colour), what they're into, where they listen.
struct FriendEditorSheet: View {
    let request: FriendEditRequest

    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Friend
    @State private var newTag = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showContacts = false
    @State private var confirmDelete = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case name, emoji, notes, tag }

    init(request: FriendEditRequest) {
        self.request = request
        _draft = State(initialValue: request.friend ?? Friend(name: "", colorIndex: Int.random(in: 0..<12)))
    }

    private var isNew: Bool { request.friend == nil || library.friend(draft.id) == nil }
    private var trimmedName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    identity
                    colours
                    PageSection("Notes", subtitle: "How you know them, what they’re into") {
                        TextField("Roommate. Sends R&B at 2am.", text: $draft.notes, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(Theme.Typography.quote)
                            .lineLimit(2...6)
                            .focused($focus, equals: .notes)
                            .padding(Theme.Space.s)
                            .background(Theme.hairline, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    tags
                    service
                    options
                    if !isNew { deleteRow }
                }
                .padding(.vertical, Theme.Space.l)
                .readableColumn(560)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AmbientBackground(draft.color, intensity: 0.28))
            .navigationTitle(isNew ? "New Friend" : "Edit \(draft.firstName.isEmpty ? "Friend" : draft.firstName)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save", action: save)
                        .disabled(trimmedName.isEmpty)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .onChange(of: photoItem) { _, item in loadPhoto(item) }
            .onAppear { if isNew { focus = .name } }
            .confirmationDialog("Delete \(draft.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete \(draft.firstName)", role: .destructive, action: delete)
            } message: {
                Text(deleteMessage)
            }
            #if os(iOS)
            .background(ContactPickerPresenter(isPresented: $showContacts, onPick: applyContact).frame(width: 0, height: 0))
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 620)
        #endif
    }

    // MARK: Identity

    private var identity: some View {
        VStack(spacing: Theme.Space.m) {
            FriendAvatar(previewFriend, size: 104, ring: true)
                .padding(6)
                .animation(Theme.Motion.delight, value: draft.colorIndex)
                .accessibilityLabel(draft.avatarData != nil ? "Photo" : draft.emoji.isEmpty ? "Initials" : "Emoji \(draft.emoji)")
            HStack(spacing: 0) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    ActionLabel("Photo", symbol: "photo")
                }
                .buttonStyle(.inline)
                #if os(iOS)
                Button { showContacts = true } label: { ActionLabel("From Contacts", symbol: "person.crop.circle") }
                    .buttonStyle(.inline)
                #endif
                if draft.avatarData != nil {
                    Button { withAnimation(Theme.Motion.smooth) { draft.avatarData = nil } } label: {
                        ActionLabel("Remove", symbol: "xmark")
                    }
                    .buttonStyle(.inline(Theme.inkSecondary))
                }
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 0) {
                TextField("Name", text: $draft.name)
                    .textFieldStyle(.plain)
                    .font(Theme.Typography.editorial)
                    .multilineTextAlignment(.center)
                    .focused($focus, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focus = .emoji }
                    #if os(iOS)
                    .textContentType(.name)
                    #endif
                    .frame(minHeight: 44)
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            HStack(spacing: Theme.Space.xs) {
                Text("Emoji")
                    .font(Theme.Typography.meta)
                    .foregroundStyle(Theme.inkSecondary)
                TextField("Emoji", text: emojiBinding, prompt: Text("None").font(Theme.Typography.meta).foregroundStyle(Theme.inkTertiary))
                    .textFieldStyle(.plain)
                    .font(.title2)
                    .frame(width: 64)
                    .multilineTextAlignment(.center)
                    .focused($focus, equals: .emoji)
                    .accessibilityLabel("Emoji")
                    .accessibilityHint("One emoji shown when there’s no photo")
            }
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }

    /// What the avatar will look like (initials need a name).
    private var previewFriend: Friend {
        var f = draft
        if f.name.isEmpty { f.name = "?" }
        return f
    }

    /// Keeps just the last emoji typed.
    private var emojiBinding: Binding<String> {
        Binding(get: { draft.emoji }, set: { value in
            draft.emoji = value.last.map { String($0) } ?? ""
        })
    }

    // MARK: Colour

    private var colours: some View {
        PageSection("Colour", subtitle: "Their page takes this colour") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.xs), count: 6), spacing: Theme.Space.xs) {
                ForEach(0..<Theme.friendColors.count, id: \.self) { i in
                    let on = draft.colorIndex == i
                    Button {
                        Haptics.selection()
                        withAnimation(Theme.Motion.delight) { draft.colorIndex = i }
                    } label: {
                        Circle()
                            .fill(Theme.friendColor(i).gradient)
                            .frame(width: 34, height: 34)
                            .overlay {
                                if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white) }
                            }
                            .overlay(Circle().strokeBorder(Theme.friendColor(i), lineWidth: on ? 2 : 0).padding(-5))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Colour \(i + 1)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Tags

    private var tags: some View {
        PageSection("Taste", subtitle: "A few words for what they love") {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(draft.tasteTags, id: \.self) { tag in
                    Button {
                        withAnimation(Theme.Motion.smooth) { draft.tasteTags.removeAll { $0 == tag } }
                    } label: {
                        HStack(spacing: 4) {
                            Text(tag)
                            Image(systemName: "xmark").imageScale(.small)
                        }
                    }
                    .buttonStyle(.inline(Theme.accent, prominent: true))
                    .accessibilityLabel("Remove \(tag)")
                }
                TextField("Add a word…", text: $newTag)
                    .textFieldStyle(.plain)
                    .font(Theme.Typography.meta)
                    .frame(minWidth: 120, minHeight: 44)
                    .focused($focus, equals: .tag)
                    .onSubmit(addTag)
                    .submitLabel(.done)
            }
            if draft.tasteTags.isEmpty {
                FlowLayout(spacing: 0) {
                    ForEach(["shoegaze", "90s R&B", "hip-hop", "jazz", "indie", "house"], id: \.self) { s in
                        Button("+ \(s)") { withAnimation(Theme.Motion.smooth) { draft.tasteTags.append(s) } }
                            .buttonStyle(.inline(Theme.inkSecondary))
                    }
                }
                .padding(.leading, -10)
            }
        }
    }

    private func addTag() {
        let t = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { newTag = ""; focus = .tag }
        guard !t.isEmpty, !draft.tasteTags.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
        withAnimation(Theme.Motion.smooth) { draft.tasteTags.append(t) }
    }

    // MARK: Service & options

    private var service: some View {
        PageSection("Listens on", subtitle: "Links you send open in their app") {
            FilterChips(
                options: [(value: MusicService?.none, label: "Not sure")] + MusicService.allCases.map { (value: Optional($0), label: $0.displayName) },
                selection: $draft.preferredService
            )
        }
    }

    private var options: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Pin to the top").font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                Text("Pinned friends come first everywhere").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            }
            Spacer()
            GlyphToggle(draft.isPinned ? "Unpin" : "Pin", symbol: "pin", isOn: draft.isPinned) {
                withAnimation(Theme.Motion.delight) { draft.isPinned.toggle() }
            }
        }
    }

    private var deleteRow: some View {
        Button(role: .destructive) { confirmDelete = true } label: {
            ActionLabel("Delete \(draft.firstName.isEmpty ? "Friend" : draft.firstName)", symbol: "trash")
        }
        .buttonStyle(.inline(Theme.loved))
        .padding(.leading, -10)
    }

    private var deleteMessage: String {
        let solo = library.soloPickCount(for: draft.id)
        let total = library.pickCount(from: draft.id)
        if total == 0 { return "This can’t be undone." }
        if solo == 0 { return "Their name comes off \(total) shared pick\(total == 1 ? "" : "s"); the picks stay. This can’t be undone." }
        return "\(solo) pick\(solo == 1 ? "" : "s") only they gave you will be removed too. This can’t be undone."
    }

    // MARK: Actions

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let small = AvatarImage.downscaledJPEG(data) {
                withAnimation(Theme.Motion.smooth) { draft.avatarData = small }
            } else {
                router.show("Couldn’t use that photo", symbol: "exclamationmark.triangle")
            }
            photoItem = nil
        }
    }

    #if os(iOS)
    private func applyContact(_ c: PickedContact) {
        withAnimation(Theme.Motion.smooth) {
            if trimmedName.isEmpty || isNew { draft.name = c.name }
            draft.contactIdentifier = c.identifier
            if let data = c.imageData { draft.avatarData = AvatarImage.downscaledJPEG(data) }
        }
    }
    #endif

    private func save() {
        guard !trimmedName.isEmpty else { return }
        draft.name = trimmedName
        if isNew {
            let saved = library.addFriend(draft)
            for item in request.thenCredit { library.add(item, from: [saved.id]) }
            Haptics.success()
            let credited = request.thenCredit.count
            router.show(credited > 0 ? "Added \(saved.firstName) and credited \(credited == 1 ? "“\(request.thenCredit[0].name)”" : "\(credited) songs")" : "Added \(saved.firstName)",
                        symbol: "person.crop.circle.badge.plus")
        } else {
            library.updateFriend(draft)
            Haptics.tap()
        }
        dismiss()
    }

    private func delete() {
        let id = draft.id
        let name = draft.firstName
        dismiss()
        library.deleteFriend(id)
        if router.selectedFriendID == id { router.open(.friends) }
        router.show("Deleted \(name)", symbol: "trash")
    }
}

#Preview("New friend") {
    let s = AppServices.preview()
    return FriendEditorSheet(request: FriendEditRequest())
        .previewServices(s)
}

#Preview("Edit Maya") {
    let s = AppServices.preview()
    return FriendEditorSheet(request: FriendEditRequest(friend: s.library.friends[0]))
        .previewServices(s)
}
