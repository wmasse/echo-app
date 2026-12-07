import SwiftUI
import SFCore
import SFDesign

// STUB owned by the picks session. Keep this type name and initializer; replace the body.
struct PickDetailView: View {
    let pickID: UUID
    var body: some View {
        Text("PickDetailView").font(Theme.Typography.title).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
    }
}
