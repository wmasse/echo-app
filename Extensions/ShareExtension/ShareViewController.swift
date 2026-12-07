import UIKit
import SwiftUI

// STUB owned by the social session: the iOS share extension ("Share → Spotifriend → pick a friend").
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: Text("Spotifriend").padding())
        addChild(host); view.addSubview(host.view); host.view.frame = view.bounds; host.didMove(toParent: self)
    }
}
