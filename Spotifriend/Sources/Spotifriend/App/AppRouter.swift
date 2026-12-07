import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case upNext, all, insights
    case person(UUID)
}

enum AddTab: String, CaseIterable, Identifiable {
    case search, nowPlaying, recent, links
    var id: String { rawValue }

    var label: String {
        switch self {
        case .search: "Search"
        case .nowPlaying: "Now Playing"
        case .recent: "Recently Played"
        case .links: "Paste Links"
        }
    }

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .nowPlaying: "waveform"
        case .recent: "clock.arrow.circlepath"
        case .links: "link"
        }
    }
}

struct AddRequest: Identifiable {
    let id = UUID()
    var personIDs: [UUID] = []
    var items: [MusicItem] = []
    var tab: AddTab?
    var linkText: String?
}

struct PersonEditRequest: Identifiable {
    let id = UUID()
    var person: Person?
    /// Songs to credit to the new person once they're saved (e.g. from the menu bar).
    var thenCredit: [MusicItem] = []
}

struct RecommendationEditRequest: Identifiable {
    let rec: Recommendation
    var id: UUID { rec.id }
}

struct Toast: Identifiable {
    let id = UUID()
    let text: String
    var symbol = "checkmark.circle.fill"
    var actionTitle: String?
    var action: (() -> Void)?
}

struct AlertMessage: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// What's selected and which sheet is up. Shared by the main window, commands and the menu bar.
@MainActor
@Observable
final class AppRouter {
    var selection: SidebarItem? = .upNext
    var addRequest: AddRequest?
    var personEdit: PersonEditRequest?
    var recommendationEdit: RecommendationEditRequest?
    var showSpotifySetup = false
    var toast: Toast?
    var alert: AlertMessage?

    var selectedPersonID: UUID? {
        if case .person(let id) = selection { return id }
        return nil
    }

    func addMusic(tab: AddTab? = nil, items: [MusicItem] = []) {
        addRequest = AddRequest(personIDs: selectedPersonID.map { [$0] } ?? [], items: items, tab: tab)
    }

    func show(_ text: String, symbol: String = "checkmark.circle.fill") {
        toast = Toast(text: text, symbol: symbol)
    }

    func show(error: Error, title: String = "Something went wrong") {
        if let error = error as? LoopbackServer.ServerError, case .cancelled = error { return }
        if error is CancellationError { return }
        alert = AlertMessage(title: title, message: error.localizedDescription)
    }

    // MARK: Backups

    func exportBackup(_ library: LibraryStore) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Spotifriend Backup \(Date().formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try library.exportData().write(to: url, options: .atomic)
            show("Backup saved")
        } catch {
            show(error: error, title: "Couldn't save the backup")
        }
    }

    func importBackup(_ library: LibraryStore) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let result = try library.importData(Data(contentsOf: url))
            show("Imported \(result.people) friends and \(result.recommendations) picks")
        } catch {
            show(error: error, title: "Couldn't read that backup")
        }
    }
}
