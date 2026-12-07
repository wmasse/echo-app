import SwiftUI
import SFCore
import SFDesign

// STUB owned by the social session. Keep this type name and initializer; replace the body.
struct SendSheet: View {
    let request: SendRequest
    var body: some View {
        Text("SendSheet").font(Theme.Typography.title).foregroundStyle(Theme.inkSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity).pageBackground()
    }
}
