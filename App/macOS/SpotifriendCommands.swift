import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SFCore

/// The menu bar menus: File (add, new friend, mix, send, import/export) and Go (⌘1–⌘5).
struct SpotifriendCommands: Commands {
    let services: AppServices
    @Environment(\.openWindow) private var openWindow

    private var router: AppRouter { services.router }
    private var library: LibraryStore { services.library }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Music…") { inMainWindow { router.addMusic() } }
                .keyboardShortcut("n")
            Button("Add What’s Playing…") { inMainWindow { router.addMusic(tab: .nowPlaying) } }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("New Friend…") { inMainWindow { router.friendEdit = FriendEditRequest() } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            // ⌘M stays Minimize (a system shortcut people rely on); Make a Mix gets ⇧⌘M.
            Button("Make a Mix…") { inMainWindow { router.mixRequest = MixRequest(purpose: mixPurpose) } }
                .keyboardShortcut("m", modifiers: [.command, .shift])
            Button("Send What’s Playing…") {
                guard let item = services.music.nowPlaying?.item else { return }
                inMainWindow { router.sendRequest = SendRequest(item: item, friendIDs: router.selectedFriendID.map { [$0] } ?? []) }
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(services.music.nowPlaying == nil)
        }

        CommandGroup(replacing: .importExport) {
            Button("Import Backup…") { importBackup() }
            Button("Export Backup…") { exportBackup() }
        }

        CommandMenu("Go") {
            go("Home", .home, "1")
            go("Friends", .friends, "2")
            go("Mixes", .mixes, "3")
            go("Library", .library, "4")
            go("Insights", .insights, "5")
            Divider()
            Button("Search") { inMainWindow { ShellCommandBridge.focusSearch() } }
                .keyboardShortcut("f")
        }
    }

    private func go(_ title: String, _ d: Destination, _ key: KeyEquivalent) -> some View {
        Button(title) { inMainWindow { router.open(d) } }
            .keyboardShortcut(key)
    }

    private var mixPurpose: MixPurpose {
        router.selectedFriendID.map { .forFriend($0) } ?? .seeds
    }

    /// Commands can be used from the menu bar panel with the window closed: bring it back first.
    private func inMainWindow(_ action: @escaping () -> Void) {
        if !NSApp.windows.contains(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }) {
            openWindow(id: "main")
        }
        NSApp.activate()
        DispatchQueue.main.async(execute: action)
    }

    // MARK: Backups

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = BackupDocument.defaultFilename + ".json"
        panel.title = "Export Backup"
        panel.message = "Your friends, their picks and your mixes, as one JSON file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try library.exportData().write(to: url, options: .atomic)
            router.show("Backup saved", symbol: "externaldrive.fill.badge.checkmark")
        } catch {
            router.show(error: error, title: "Couldn't save the backup")
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.title = "Import Backup"
        panel.message = "Choose a Spotifriend backup (from this version or Spotifriend 1). Nothing you have is replaced."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Backup.importFile(at: url, into: library, router: router)
    }
}

/// Small AppKit helpers for commands that have no SwiftUI hook.
enum ShellCommandBridge {
    /// Puts the cursor in the sidebar search field.
    @MainActor static func focusSearch() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        func find(_ view: NSView) -> NSSearchField? {
            if let f = view as? NSSearchField { return f }
            for sub in view.subviews { if let f = find(sub) { return f } }
            return nil
        }
        if let content = window.contentView?.superview, let field = find(content) {
            window.makeFirstResponder(field)
        }
    }
}
