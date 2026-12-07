import AppIntents

// STUB owned by the shell session: App Intents / Shortcuts / Siri ("Who put me on to this song?").
struct OpenUpNextIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Up Next"
    static let openAppWhenRun = true
    func perform() async throws -> some IntentResult { .result() }
}
