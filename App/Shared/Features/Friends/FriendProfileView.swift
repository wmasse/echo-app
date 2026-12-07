import SwiftUI
import SFCore
import SFDesign

// STUB owned by the friends session. Keep this type name and initializer; replace the body.
struct FriendProfileView: View {
    let friendID: UUID
    var body: some View {
        Text("FriendProfileView").font(Theme.Typography.title).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
    }
}
