import SwiftUI
import SFCore
import SFDesign

// STUB owned by the mixes session. Keep this type name and initializer; replace the body.
struct MixStudioSheet: View {
    let request: MixRequest
    var body: some View {
        Text("MixStudioSheet").font(Theme.Typography.title).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
    }
}
