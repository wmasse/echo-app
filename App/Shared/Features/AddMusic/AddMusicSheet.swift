import SwiftUI
import SFCore
import SFDesign

// STUB owned by the friends session. Keep this type name and initializer; replace the body.
struct AddMusicSheet: View {
    let request: AddRequest
    var body: some View {
        Text("AddMusicSheet").font(Theme.Typography.title).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
    }
}
