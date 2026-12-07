import SwiftUI
import SFCore
import SFDesign

/// Apple Music and Spotify side by side, each an embedded row you tap to connect.
/// Honest about what each gives you, and clear that neither is required.
struct ConnectServicesView: View {
    @Environment(MusicHub.self) private var music

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Theme.Space.l) {
                    ServiceConnectRow(service: .appleMusic, layout: .column)
                    ServiceConnectRow(service: .spotify, layout: .column)
                }
                .frame(minWidth: 520)
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    ServiceConnectRow(service: .appleMusic)
                    ServiceConnectRow(service: .spotify)
                }
            }
            Label {
                Text(music.isAnyConnected
                     ? "You can connect the other one later in Settings."
                     : "No account? You can still search every song, see artwork and hear 30-second previews.")
            } icon: {
                Image(systemName: music.isAnyConnected ? "checkmark.circle" : "music.note")
            }
            .font(Theme.Typography.meta)
            .foregroundStyle(Theme.inkSecondary)
        }
    }
}

/// One service: its mark, what it gives you, and its state. The whole row is the button.
struct ServiceConnectRow: View {
    enum Layout { case row, column }
    let service: MusicService
    var layout: Layout = .row
    /// Settings shows a Disconnect action once connected; onboarding doesn't.
    var allowsDisconnect = false

    @Environment(MusicHub.self) private var music
    @State private var busy = false
    @State private var error: String?

    private var account: MusicAccount { music.account(service) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Button(action: connect) {
                content
            }
            .buttonStyle(.tactile)
            .disabled(account.isConnected || busy || isUnavailable)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
            .accessibilityHint(account.isConnected ? "" : "Connects \(service.displayName)")

            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if allowsDisconnect, account.isConnected {
                Button("Disconnect \(service.displayName)", role: .destructive) {
                    Haptics.tap()
                    music.disconnect(service)
                }
                .buttonStyle(.inline(Theme.inkSecondary))
                .padding(.leading, -10)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch layout {
        case .row:
            HStack(alignment: .top, spacing: Theme.Space.s) {
                ServiceMark(service: service, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(service.displayName).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                        Spacer(minLength: Theme.Space.xs)
                        stateView
                    }
                    detail
                }
            }
            .padding(.vertical, Theme.Space.xxs)
            .contentShape(Rectangle())
        case .column:
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack {
                    ServiceMark(service: service, size: 48)
                    Spacer()
                    stateView
                }
                Text(service.displayName).font(Theme.Typography.headline).foregroundStyle(Theme.ink)
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
    }

    private var detail: some View {
        Text(statusText)
            .font(Theme.Typography.meta)
            .foregroundStyle(Theme.inkSecondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var stateView: some View {
        if busy || account.state == .connecting {
            ProgressView().controlSize(.small)
        } else {
            switch account.state {
            case .connected:
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.positive)
            case .limited:
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.inkTertiary)
            case .unavailable:
                EmptyView()
            default:
                Text("Connect").font(Theme.Typography.meta.weight(.semibold)).foregroundStyle(Theme.accent)
            }
        }
    }

    private var isUnavailable: Bool {
        if case .unavailable = account.state { return true }
        return false
    }

    private var statusText: String {
        switch account.state {
        case .connected(let name, _):
            return "Connected as \(name). " + connectedBenefit
        case .limited(let name, let message):
            return "Connected as \(name). \(message)"
        case .unavailable(let message):
            return message
        case .connecting:
            return "Finish signing in to \(service.displayName)…"
        case .notConnected:
            return pitch
        }
    }

    private var pitch: String {
        switch service {
        case .appleMusic:
            "Play full songs here and save mixes to your library. Needs an Apple Music subscription to play in full."
        case .spotify:
            "Play on any of your devices and save playlists. Spotify limits which accounts new apps can use, so it may not work for everyone yet."
        }
    }

    private var connectedBenefit: String {
        switch service {
        case .appleMusic: "Songs play in full, and mixes save to your library."
        case .spotify: "Songs play on your devices, and mixes save as playlists."
        }
    }

    private var accessibilityText: String {
        "\(service.displayName). \(statusText)"
    }

    private func connect() {
        guard !account.isConnected else { return }
        Haptics.tap()
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await music.connect(service)
                Haptics.success()
            } catch let e as MusicError where e == .cancelled {
                // They backed out of the sign-in sheet; nothing to say.
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// A recognisable mark for each service, without using their logos.
struct ServiceMark: View {
    let service: MusicService
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            switch service {
            case .appleMusic:
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0xFB5C74), Color(hex: 0xFA233B)], startPoint: .top, endPoint: .bottom))
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            case .spotify:
                Circle().fill(Color(hex: 0x1ED760))
                Image(systemName: "waveform")
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(Color(hex: 0x121212))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
