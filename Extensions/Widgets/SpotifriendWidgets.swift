import WidgetKit
import SwiftUI

@main
struct SpotifriendWidgetBundle: WidgetBundle {
    var body: some Widget {
        UpNextWidget()
        FriendWidget()
        UpNextAccessoryWidget()
    }
}
