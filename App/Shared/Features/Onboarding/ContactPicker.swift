#if os(iOS)
import SwiftUI
import UIKit
import Contacts
import ContactsUI
import SFCore

/// Presents the system contact picker (no Contacts permission needed: the person chooses who to share).
/// Attach with `.background(ContactPicker(isPresented:onPick:))`.
struct ContactPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    var onPick: ([Friend]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        context.coordinator.parent = self
        guard isPresented, host.presentedViewController == nil else { return }
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        DispatchQueue.main.async { host.present(picker, animated: true) }
    }

    final class Coordinator: NSObject, CNContactPickerDelegate {
        var parent: ContactPicker
        init(_ parent: ContactPicker) { self.parent = parent }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            let friends = contacts.compactMap(Self.friend(from:))
            parent.isPresented = false
            parent.onPick(friends)
        }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
            parent.isPresented = false
        }

        static func friend(from contact: CNContact) -> Friend? {
            let name = CNContactFormatter.string(from: contact, style: .fullName)
                ?? [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            var avatar: Data?
            if contact.isKeyAvailable(CNContactThumbnailImageDataKey) { avatar = contact.thumbnailImageData }
            return Friend(name: name, avatarData: avatar.flatMap(downsized), contactIdentifier: contact.identifier)
        }

        /// Keep stored avatars small (≤256px JPEG).
        static func downsized(_ data: Data) -> Data? {
            guard let image = UIImage(data: data) else { return nil }
            let side: CGFloat = 256
            let scale = min(1, side / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format)
                .image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
                .jpegData(compressionQuality: 0.8)
        }
    }
}
#endif
