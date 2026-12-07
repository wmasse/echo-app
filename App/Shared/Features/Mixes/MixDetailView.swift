import SwiftUI
import SFCore
import SFDesign

// STUB owned by the mixes session. Keep this type name and initializer; replace the body.
struct MixDetailView: View {
    let mixID: UUID
    var body: some View {
        Text("MixDetailView").font(Theme.Typography.title).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
    }
}
