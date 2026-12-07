import SwiftUI
import SFCore
import SFDesign

// STUB owned by the friends session. Keep this type name and initializer; replace the body.
struct FriendEditorSheet: View {
    let request: FriendEditRequest
    var body: some View {
        Text("FriendEditorSheet").font(Theme.Typography.title).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
    }
}
