import UIKit
import SwiftUI
import UniformTypeIdentifiers
import SFCore
import SFSocial

/// Share → Spotifriend: share a song from Spotify, Apple Music, Safari or Messages, say who put you on,
/// and it's saved straight into the shared library (App Group), no app launch needed.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        model.finish = { [weak self] saved in
            if saved {
                self?.extensionContext?.completeRequest(returningItems: nil)
            } else {
                self?.extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            }
        }
        let host = UIHostingController(rootView: ShareRootView(model: model))
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)

        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        Task { await model.load(from: items) }
    }
}

// MARK: - Reading what was shared

extension ShareModel {
    /// Collects every URL and bit of text from the share (Spotify shares a URL, Apple Music a URL +
    /// text, Messages often just text, Safari a URL) into one blob for link detection.
    func load(from items: [NSExtensionItem]) async {
        var text: [String] = []
        for item in items {
            if let s = item.attributedContentText?.string, !s.isEmpty { text.append(s) }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    text.append(url.absoluteString)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let s = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    text.append(s)
                }
            }
        }
        await resolve(text.joined(separator: "\n"))
    }
}
