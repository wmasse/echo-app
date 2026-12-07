import SwiftUI
import SFCore
import SFDesign

// STUB owned by the social session. Keep this type name and initializer; replace the body.
struct IncomingShareSheet: View {
    let share: IncomingShare
    var body: some View {
        Text("IncomingShareSheet").font(Theme.Typography.title).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
    }
}
