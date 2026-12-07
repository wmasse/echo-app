import SwiftUI
import SFCore
import SFDesign

/// `router.toast` as a small glass capsule that floats over the page, then leaves on its own.
/// Glass because it belongs to the navigation layer, not the content (DESIGN.md §5).
struct ToastOverlay: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGFloat = 0

    #if os(iOS)
    private let edge: VerticalEdge = .top
    #else
    private let edge: VerticalEdge = .bottom
    #endif

    var body: some View {
        VStack {
            if edge == .bottom { Spacer(minLength: 0) }
            if let toast = router.toast {
                ToastCapsule(toast: toast) { router.toast = nil }
                    .offset(y: dragOffset)
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { v in
                                let dy = v.translation.height
                                dragOffset = edge == .top ? min(dy, 0) : max(dy, 0)
                            }
                            .onEnded { v in
                                let dy = v.translation.height
                                if (edge == .top && dy < -24) || (edge == .bottom && dy > 24) { router.toast = nil }
                                withAnimation(Theme.Motion.smooth) { dragOffset = 0 }
                            }
                    )
                    .transition(reduceMotion ? .opacity : .move(edge: edge == .top ? .top : .bottom).combined(with: .opacity))
                    .id(toast.id)
                    .task(id: toast.id) {
                        // Longer when there's something to do (e.g. Undo), and longer for VoiceOver users.
                        let seconds: Double = toast.action == nil ? 3.2 : 6
                        try? await Task.sleep(for: .seconds(seconds))
                        if router.toast?.id == toast.id { router.toast = nil }
                    }
            }
            if edge == .top { Spacer(minLength: 0) }
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(edge == .top ? .top : .bottom, Theme.Space.xs)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.smooth, value: router.toast?.id)
        .onChange(of: router.toast?.id) { _, id in
            guard id != nil, let text = router.toast?.text else { return }
            #if os(iOS)
            UIAccessibility.post(notification: .announcement, argument: text)
            #else
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            #endif
        }
    }
}

private struct ToastCapsule: View {
    let toast: Toast
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: toast.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(symbolTint)
                .symbolEffect(.bounce, value: toast.id)
            Text(toast.text)
                .font(Theme.Typography.meta.weight(.medium))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let title = toast.actionTitle, let action = toast.action {
                Button(title) {
                    Haptics.tap()
                    action()
                    dismiss()
                }
                .buttonStyle(.inline)
                .padding(.vertical, -10) // keep the 44pt target without fattening the capsule
            }
        }
        .padding(.leading, Theme.Space.m)
        .padding(.trailing, toast.actionTitle == nil ? Theme.Space.l : Theme.Space.xxs)
        .padding(.vertical, Theme.Space.s)
        .frame(minHeight: 48)
        .glassEffect(.regular.interactive(), in: .capsule)
        .frame(maxWidth: 520)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }

    private var symbolTint: Color {
        switch toast.symbol {
        case let s where s.contains("heart"): Theme.loved
        case let s where s.contains("exclamationmark") || s.contains("xmark"): Theme.inkSecondary
        default: Theme.positive
        }
    }
}
