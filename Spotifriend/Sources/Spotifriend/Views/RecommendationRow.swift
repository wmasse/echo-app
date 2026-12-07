import SwiftUI

struct RecommendationRow: View {
    let rec: Recommendation
    var showPeople = true

    @Environment(LibraryStore.self) private var library
    @Environment(SpotifyClient.self) private var spotify
    @Environment(AppRouter.self) private var router
    @State private var hovering = false

    private var actions: MusicActions { MusicActions(spotify: spotify, router: router) }

    var body: some View {
        HStack(spacing: 12) {
            artwork

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(rec.item.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    if rec.item.kind != .track { KindBadge(kind: rec.item.kind) }
                }
                if !rec.item.subtitle.isEmpty, rec.item.kind != .artist {
                    Text(rec.item.subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if showPeople || !rec.note.isEmpty {
                    HStack(spacing: 10) {
                        if showPeople { PeopleCredit(ids: rec.personIDs) }
                        if !rec.note.isEmpty {
                            Text("“\(rec.note.components(separatedBy: .newlines).first ?? "")”")
                                .italic()
                                .lineLimit(1)
                                .help(rec.note)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            Text(rec.addedAt.shortDay)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .help("Saved \(rec.addedAt.formatted(date: .long, time: .shortened))")

            SpotifySaveButton(item: rec.item)
            ReactionMenu(rec: rec)

            Menu {
                actionItems
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { actions.play([rec.item]) }
        .contextMenu { actionItems }
    }

    private var artwork: some View {
        ZStack {
            ArtworkView(url: rec.item.imageURL, kind: rec.item.kind, size: 46)
            if hovering {
                Button {
                    actions.play([rec.item])
                } label: {
                    ZStack {
                        Circle().fill(.black.opacity(0.45))
                        Image(systemName: "play.fill").foregroundStyle(.white).font(.system(size: 15))
                    }
                    .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .help("Play")
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    @ViewBuilder
    private var actionItems: some View {
        Button("Play", systemImage: "play.fill") { actions.play([rec.item]) }
        if rec.item.kind == .track {
            Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { actions.queue(rec.item) }
                .disabled(!spotify.isSignedIn)
        }
        Button("Open in Spotify", systemImage: "arrow.up.forward.app") { actions.open(rec.item) }
        Button("Copy Link", systemImage: "link") { actions.copyLink(rec.item) }
        Divider()
        Menu("Mark As") {
            ForEach(Reaction.allCases, id: \.self) { reaction in
                Button(reaction.label, systemImage: reaction.symbol) { library.setReaction(reaction, for: rec.id) }
            }
        }
        Button("Edit…", systemImage: "pencil") { router.recommendationEdit = RecommendationEditRequest(rec: rec) }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive) {
            let removed = rec
            library.deleteRecommendation(rec.id)
            router.toast = Toast(
                text: "Removed “\(removed.item.name)”", symbol: "trash",
                actionTitle: "Undo", action: { [library] in library.restore(removed) }
            )
        }
    }
}
