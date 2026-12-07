import SwiftUI
import UniformTypeIdentifiers
import SFCore

/// A library backup: the same human-readable JSON the app keeps in its container.
struct BackupDocument: FileDocument, Identifiable {
    static let readableContentTypes: [UTType] = [.json]
    let id = UUID()
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }

    static var defaultFilename: String {
        "Echo Backup \(Date.now.formatted(.iso8601.year().month().day()))"
    }
}

@MainActor
enum Backup {
    static func makeDocument(_ library: LibraryStore) throws -> BackupDocument {
        BackupDocument(data: try library.exportData())
    }

    /// Reads a backup file (this version or Spotifriend 1) and merges it. Shows the outcome as a toast.
    static func importFile(at url: URL, into library: LibraryStore, router: AppRouter) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let result = try library.importData(Data(contentsOf: url))
            let friends = result.friends == 1 ? "1 friend" : "\(result.friends) friends"
            let picks = result.picks == 1 ? "1 song" : "\(result.picks) songs"
            router.show("Imported \(friends) and \(picks)", symbol: "tray.and.arrow.down.fill")
        } catch {
            router.alert = AlertMessage(
                title: "Couldn't import that file",
                message: "It doesn't look like an Echo or Spotifriend backup. (\(error.localizedDescription))"
            )
        }
    }

    static func handleImport(_ result: Result<[URL], Error>, library: LibraryStore, router: AppRouter) {
        switch result {
        case .success(let urls): urls.forEach { importFile(at: $0, into: library, router: router) }
        case .failure(let error): router.show(error: error, title: "Couldn't open that file")
        }
    }
}
