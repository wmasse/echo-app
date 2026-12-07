import SwiftUI
import SFCore
import SFDesign

/// One mix: the cover lights the page, the title is in serif, and every track says where it came from.
struct MixDetailView: View {
    let mixID: UUID

    @Environment(LibraryStore.self) private var library
    @Environment(MusicHub.self) private var music
    @Environment(EchoCenter.self) private var echo
    @Environment(SocialCenter.self) private var social
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var swapping: Set<String> = []
    @State private var regenerating = false
    @State private var saving: MusicService?
    @State private var confirmDelete = false
    #if os(iOS)
    @State private var editMode: EditMode = .inactive
    private var isEditing: Bool { editMode.isEditing }
    #else
    private var isEditing: Bool { false }
    #endif

    var body: some View {
        if let mix = library.mix(mixID) {
            content(mix)
        } else {
            VStack(spacing: Theme.Space.s) {
                EchoRings(color: Theme.inkTertiary, isAnimating: false, rings: 3).frame(width: 80, height: 80)
                Text("This mix is gone").font(Theme.Typography.editorial).foregroundStyle(Theme.ink)
                Text("It may have been deleted on another device.").font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .pageBackground()
        }
    }

    // MARK: - Page

    private func content(_ mix: Mix) -> some View {
        let friends = library.friends(mix.purpose.friendIDs)
        return List {
            hero(mix, friends: friends)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .moveDisabled(true)
                .deleteDisabled(true)

            if let bridge = bridgeSong(mix) {
                bridgeLine(bridge)
                    .listRowInsets(EdgeInsets(top: Theme.Space.m, leading: Theme.Space.page - 4, bottom: Theme.Space.xs, trailing: Theme.Space.page - 4))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .moveDisabled(true)
                    .deleteDisabled(true)
            }

            if mix.tracks.isEmpty {
                Text("No songs yet. Regenerate to try again with the same seeds.")
                    .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            ForEach(Array(mix.tracks.enumerated()), id: \.element.id) { index, track in
                trackRow(track, index: index, mix: mix)
                    .listRowInsets(EdgeInsets(top: 4, leading: Theme.Space.page - 4, bottom: 4, trailing: Theme.Space.page - 8))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    #if os(iOS)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { remove([track.id], from: mix) } label: { Label("Remove", systemImage: "minus.circle") }
                        Button { swap(track, in: mix) } label: { Label("Swap", systemImage: "arrow.triangle.2.circlepath") }
                            .tint(Theme.inkSecondary)
                    }
                    #endif
            }
            .onMove { from, to in move(from: from, to: to, in: mix) }
            .onDelete { offsets in remove(offsets.map { mix.tracks[$0].id }, from: mix) }

            seedsFooter(mix)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .moveDisabled(true)
                .deleteDisabled(true)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.ground.ignoresSafeArea())
        .ignoresSafeArea(edges: .top)
        #if os(iOS)
        .environment(\.editMode, $editMode)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
        .navigationTitle(mix.title)
        .toolbar(removing: .title)
        #if os(iOS)
        .toolbar { toolbar(mix) }
        #endif
        .confirmationDialog("Delete “\(mix.title)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Mix", role: .destructive) { delete(mix) }
        } message: {
            Text(mix.playlistIDs.isEmpty ? "This can’t be undone." : "Playlists you saved stay in your music app.")
        }
        .sensoryFeedback(.selection, trigger: mix.tracks.map(\.id))
    }

    // MARK: Hero (full-bleed art, white type on a scrim, actions on one glass strip)

    private func bridgeSong(_ mix: Mix) -> MusicItem? {
        if case .blend(let ids) = mix.purpose { return mix.bridgeSong ?? echo.blendMatch(friendIDs: ids, library: library)?.bridgeSong }
        return nil
    }

    private func hero(_ mix: Mix, friends: [Friend]) -> some View {
        let bridge = bridgeSong(mix)
        return ZStack(alignment: .bottomLeading) {
            HeroArt(items: bridge.map { [$0] } ?? Array(mix.tracks.prefix(4).map(\.item)), fallback: mix.tint)
                .blur(radius: regenerating ? 10 : 0)
            HeroScrim()
            if regenerating {
                EchoRings(color: .white, isAnimating: !reduceMotion, rings: 5)
                    .frame(width: 200, height: 200)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(eyebrow(mix, friends: friends))
                    .font(Theme.Typography.eyebrow)
                    .tracking(0.6)
                    .foregroundStyle(.white.opacity(0.85))
                Text(mix.title)
                    .font(.system(size: 40, weight: .heavy))
                    .tracking(-1)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                heroLine(mix, friends: friends)
                actions(mix, friends: friends)
                    .padding(.top, Theme.Space.xs)
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, Theme.Space.l)
        }
        .frame(maxWidth: .infinity)
        .containerRelativeFrame(.vertical) { h, _ in max(340, h * 0.45) }
        .clipped()
        .animation(Theme.Motion.smooth, value: regenerating)
    }

    /// "FOR MAYA", "MAYA × YOU · 72% MATCH", "MAYA RADIO", "YOUR MIX".
    private func eyebrow(_ mix: Mix, friends: [Friend]) -> String {
        let names = friends.map(\.firstName)
        let text: String
        switch mix.purpose {
        case .seeds: text = mix.seeds.first.map { "Mix · from \($0.name)" } ?? "Mix"
        case .forFriend: text = "For \(names.first ?? "a friend")"
        case .fromFriend: text = "Radio · from \(names.first ?? "a friend")’s picks"
        case .blend:
            let who = names.count <= 2 ? names.joined(separator: " & ") : "\(names[0]) & \(names.count - 1) more"
            text = "\(who) × You" + (mix.tasteMatch.map { " · \($0)% match" } ?? "")
        }
        return text.uppercased()
    }

    private func heroLine(_ mix: Mix, friends: [Friend]) -> some View {
        HStack(spacing: Theme.Space.xs) {
            if !friends.isEmpty { AvatarStack(friends, size: 22) }
            Text(regenerating ? (echo.progress?.phase ?? "Listening again…")
                 : [friends.isEmpty ? nil : friends.map(\.firstName).formatted(.list(type: .and)), mix.countText, mix.durationText]
                    .compactMap { $0 }.joined(separator: " · "))
                .font(Theme.Typography.meta.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
    }

    private func bridgeLine(_ bridge: MusicItem) -> some View {
        Button { music.play([bridge], router: router) } label: {
            HStack(spacing: Theme.Space.s) {
                ArtworkView(bridge, size: 44)
                VStack(alignment: .leading, spacing: 0) {
                    Text("The song that brings you together").font(Theme.Typography.caption).foregroundStyle(Theme.inkSecondary)
                    Text("\(bridge.name) · \(bridge.primaryArtist)").font(Theme.Typography.meta.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle").font(.system(size: 22)).foregroundStyle(Theme.accent)
            }
            .padding(.vertical, Theme.Space.xxs)
        }
        .buttonStyle(TactileStyle(radius: 14))
        .accessibilityLabel("Play the song that brings you together, \(bridge.name)")
    }

    // MARK: Actions (one glass strip of white words)

    private func actions(_ mix: Mix, friends: [Friend]) -> some View {
        GlassActionStrip {
            Button { music.play(mix.tracks.map(\.item), router: router) } label: {
                Text("Play").fontWeight(.semibold)
            }
            .disabled(mix.tracks.isEmpty)
            .accessibilityLabel("Play all")
            StripDivider()
            saveButton(mix)
            StripDivider()
            shareButton(mix, friends: friends)
            StripDivider()
            moreMenu(mix)
        }
        .fixedSize()
    }

    @ViewBuilder private func saveButton(_ mix: Mix) -> some View {
        let services = music.connectedServices
        if services.isEmpty {
            Button { router.showConnect = true } label: { Text("Save") }
                .accessibilityHint("Connect Spotify or Apple Music to save this as a playlist")
        } else if services.count == 1, let service = services.first {
            Button { save(mix, to: service) } label: { saveLabel(mix, service: service) }
                .disabled(saving != nil)
        } else {
            Menu {
                ForEach(services) { service in
                    Button { save(mix, to: service) } label: {
                        Label(mix.playlistIDs[service] == nil ? "Save to \(service.displayName)" : "Update on \(service.displayName)",
                              systemImage: mix.playlistIDs[service] == nil ? "plus" : "arrow.triangle.2.circlepath")
                    }
                }
            } label: {
                Text(mix.playlistIDs.isEmpty ? "Save" : "Saved ✓")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func saveLabel(_ mix: Mix, service: MusicService) -> some View {
        Group {
            if saving == service {
                Text("Saving…")
            } else if mix.playlistIDs[service] != nil {
                Text("Saved ✓")
            } else {
                ViewThatFits {
                    Text("Save to \(service.displayName)")
                    Text("Save")
                }
            }
        }
        .accessibilityLabel(mix.playlistIDs[service] != nil ? "Update the \(service.displayName) playlist" : "Save to \(service.displayName)")
    }

    @ViewBuilder private func shareButton(_ mix: Mix, friends: [Friend]) -> some View {
        if case .forFriend(let id) = mix.purpose, let friend = library.friend(id), let item = mix.playlistItem {
            Button { router.sendRequest = SendRequest(item: item, friendIDs: [id]) } label: {
                Text("Send to \(friend.firstName)")
            }
        } else {
            ShareLink(item: shareURL(mix), subject: Text(mix.title), message: Text(shareMessage(mix))) {
                Text("Share")
            }
        }
    }

    private func moreMenu(_ mix: Mix) -> some View {
        Menu {
            Button { regenerate(mix) } label: { Label("Regenerate", systemImage: "arrow.clockwise") }
                .disabled(regenerating)
            #if os(iOS)
            Button {
                Haptics.tap()
                withAnimation(Theme.Motion.smooth) { editMode = .active }
            } label: { Label("Reorder & Remove", systemImage: "arrow.up.arrow.down") }
            #endif
            Button {
                router.mixRequest = MixRequest(purpose: mix.purpose, seeds: mix.seeds)
            } label: { Label("New Mix Like This…", systemImage: "dial.medium") }
            if case .forFriend(let id) = mix.purpose, mix.playlistItem == nil, let f = library.friend(id) {
                Text("Save it to send it to \(f.firstName)")
            }
            Divider()
            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Mix", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .frame(width: 28, height: 28)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
    }

    #if os(iOS)
    @ToolbarContentBuilder
    private func toolbar(_ mix: Mix) -> some ToolbarContent {
        if isEditing {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    Haptics.tap()
                    withAnimation(Theme.Motion.smooth) { editMode = .inactive }
                }
                .fontWeight(.semibold)
            }
        }
    }
    #endif

    // MARK: Track rows

    private func trackRow(_ track: MixTrack, index: Int, mix: Mix) -> some View {
        let isSwapping = swapping.contains(track.id)
        return Button {
            music.play(mix.tracks.dropFirst(index).map(\.item), router: router)
        } label: {
            HStack(spacing: Theme.Space.s) {
                ZStack {
                    ArtworkView(track.item, size: 48)
                        .opacity(isSwapping ? 0.3 : 1)
                    if isSwapping { ProgressView().controlSize(.small) }
                    if music.previewing?.isSameItem(as: track.item) == true || music.nowPlaying?.item.isSameItem(as: track.item) == true {
                        Image(systemName: "waveform").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
                            .shadow(radius: 3)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.item.name)
                        .font(Theme.Typography.body.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    HStack(spacing: Theme.Space.xs) {
                        Text(track.item.artistLine).lineLimit(1)
                            .font(Theme.Typography.meta).foregroundStyle(Theme.inkSecondary)
                        SourceMarker(track: track)
                            .layoutPriority(1)
                    }
                }
                Spacer(minLength: Theme.Space.xs)
                if !isEditing {
                    EchoScoreMark(score: track.echoScore)
                    trackMenu(track, mix: mix)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileStyle(radius: 14))
        .disabled(isEditing)
        .contextMenu { trackMenuItems(track, mix: mix) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(track.item.name), \(track.item.artistLine)")
        .accessibilityHint("Plays from here")
        .accessibilityActions {
            Button("Swap for another song") { swap(track, in: mix) }
            Button("Remove from mix") { remove([track.id], from: mix) }
        }
    }

    private func trackMenu(_ track: MixTrack, mix: Mix) -> some View {
        Menu { trackMenuItems(track, mix: mix) } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.inkTertiary)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More for \(track.item.name)")
    }

    @ViewBuilder private func trackMenuItems(_ track: MixTrack, mix: Mix) -> some View {
        Button { music.play(mix.tracks.drop { $0.id != track.id }.map(\.item), router: router) } label: {
            Label("Play From Here", systemImage: "play")
        }
        Button { swap(track, in: mix) } label: { Label("Swap for Another", systemImage: "arrow.triangle.2.circlepath") }
        Button { router.mixRequest = MixRequest(seeds: [track.item]) } label: { Label("Make a Mix From This", systemImage: "dot.radiowaves.left.and.right") }
        if let pick = library.pick(matching: track.item) {
            Button { router.open(.pick(pick.id)) } label: { Label("Open Pick", systemImage: "quote.bubble") }
        } else {
            Button { router.addMusic(items: [track.item]) } label: { Label("Who Put You On?", systemImage: "person.crop.circle.badge.plus") }
        }
        Button { music.open(track.item) } label: { Label("Open in \(music.activeService?.displayName ?? "Music")", systemImage: "arrow.up.forward.app") }
        Divider()
        Button(role: .destructive) { remove([track.id], from: mix) } label: { Label("Remove From Mix", systemImage: "minus.circle") }
    }

    private func seedsFooter(_ mix: Mix) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            if !mix.seeds.isEmpty {
                Eyebrow("Started from")
                ScrollView(.horizontal) {
                    HStack(spacing: Theme.Space.xs) {
                        ForEach(mix.seeds) { SeedChip(item: $0) }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
            Text("Made \(mix.createdAt.formatted(.relative(presentation: .named))) · \(mix.settings.libraryPercent)% from your library · up to \(mix.settings.maxSongsPerArtist >= 50 ? "any number of" : "\(mix.settings.maxSongsPerArtist)") songs per artist")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.inkTertiary)
                .padding(.top, Theme.Space.xs)
        }
        .padding(.vertical, Theme.Space.l)
    }

    // MARK: - Actions

    private func move(from: IndexSet, to: Int, in mix: Mix) {
        var m = mix
        m.tracks.move(fromOffsets: from, toOffset: to)
        m.updatedAt = .now
        library.upsertMix(m)
    }

    private func remove(_ ids: [String], from mix: Mix) {
        guard let current = library.mix(mix.id) else { return }
        var m = current
        let removed = m.tracks.filter { ids.contains($0.id) }
        withAnimation(Theme.Motion.smooth) {
            m.tracks.removeAll { ids.contains($0.id) }
            m.updatedAt = .now
            library.upsertMix(m)
        }
        if removed.count == 1, let gone = removed.first {
            router.show("Removed “\(gone.item.name)”", symbol: "minus.circle", actionTitle: "Undo") { [library] in
                guard var again = library.mix(mix.id), let idx = current.tracks.firstIndex(where: { $0.id == gone.id }) else { return }
                again.tracks.insert(gone, at: min(idx, again.tracks.count))
                library.upsertMix(again)
            }
        }
    }

    private func swap(_ track: MixTrack, in mix: Mix) {
        guard !swapping.contains(track.id) else { return }
        Haptics.tap()
        swapping.insert(track.id)
        Task {
            defer { swapping.remove(track.id) }
            let request = await EchoRequestFactory.make(for: mix, library: library, music: music)
            do {
                guard let latest = library.mix(mix.id) else { return }
                var updated = try await echo.replaceTrack(track.id, in: latest, request: request, catalog: music)
                updated.updatedAt = .now
                withAnimation(Theme.Motion.smooth) { library.upsertMix(updated) }
                if let new = updated.tracks.first(where: { t in !latest.tracks.contains { $0.id == t.id } }) {
                    router.show("Swapped in “\(new.item.name)”", symbol: "arrow.triangle.2.circlepath")
                } else {
                    router.show("No more like it. Took it out instead.", symbol: "minus.circle")
                }
            } catch {
                router.show(error: error, title: "Couldn’t swap that song")
            }
        }
    }

    private func regenerate(_ mix: Mix) {
        guard !regenerating else { return }
        Haptics.tap()
        withAnimation(Theme.Motion.smooth) { regenerating = true }
        Task {
            defer { withAnimation(Theme.Motion.smooth) { regenerating = false } }
            let request = await EchoRequestFactory.make(for: mix, library: library, music: music)
            do {
                let fresh = try await echo.build(request, catalog: music)
                guard var m = library.mix(mix.id) else { return }
                m.tracks = fresh.tracks
                m.tasteMatch = fresh.tasteMatch ?? m.tasteMatch
                if case .blend = m.purpose { m.bridgeSong = fresh.bridgeSong ?? m.bridgeSong ?? fresh.tracks.first?.item }
                m.updatedAt = .now
                withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : Theme.Motion.delight) { library.upsertMix(m) }
                Haptics.success()
                router.show(m.playlistIDs.isEmpty ? "Fresh mix, same settings" : "Fresh mix. Save again to update your playlist.",
                            symbol: "dot.radiowaves.left.and.right")
            } catch {
                router.show(error: error, title: "Couldn’t regenerate")
            }
        }
    }

    private func save(_ mix: Mix, to service: MusicService) {
        saving = service
        Task {
            defer { saving = nil }
            do {
                let friends = library.friends(mix.purpose.friendIDs)
                let ref = try await music.savePlaylist(
                    existingID: mix.playlistIDs[service], name: mix.title,
                    description: "\(mix.purpose.line(friends: friends)). Made with Echo.",
                    items: mix.tracks.map(\.item), on: service)
                guard var m = library.mix(mix.id) else { return }
                let wasSaved = m.playlistIDs[service] != nil
                m.playlistIDs[service] = ref.id
                library.upsertMix(m)
                Haptics.success()
                if let url = ref.url {
                    router.show(wasSaved ? "Updated on \(service.displayName)" : "Saved to \(service.displayName)",
                                actionTitle: "Open") { openURL(url) }
                } else {
                    router.show(wasSaved ? "Updated on \(service.displayName)" : "Saved to \(service.displayName)")
                }
            } catch {
                router.show(error: error, title: "Couldn’t save the playlist")
            }
        }
    }

    @Environment(\.openURL) private var openURL

    private func delete(_ mix: Mix) {
        library.deleteMix(mix.id)
        if !router.path.isEmpty { router.path.removeLast() }
        if router.destination == .mix(mix.id) { router.destination = .mixes }
        dismiss()
    }

    private func shareURL(_ mix: Mix) -> URL {
        social.backend.link(for: SharedMix(title: mix.title, fromName: library.profile.displayName,
                                          fromHandle: library.profile.handle, items: mix.tracks.map(\.item), note: nil))
    }

    private func shareMessage(_ mix: Mix) -> String {
        let top = mix.tracks.prefix(3).map { "\($0.item.name) – \($0.item.primaryArtist)" }.joined(separator: "\n")
        return "\(mix.title)\n\(top)"
    }
}

#Preview("Mix") {
    let s = AppServices.preview()
    return NavigationStack { MixDetailView(mixID: s.library.mixes[0].id) }.withServices(s)
}
