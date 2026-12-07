import WidgetKit
import SwiftUI

// STUB owned by the shell session: Up Next / friend widgets.
struct UpNextEntry: TimelineEntry { let date: Date }

struct UpNextProvider: TimelineProvider {
    func placeholder(in context: Context) -> UpNextEntry { UpNextEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (UpNextEntry) -> Void) { completion(UpNextEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<UpNextEntry>) -> Void) {
        completion(Timeline(entries: [UpNextEntry(date: .now)], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct UpNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpNext", provider: UpNextProvider()) { _ in Text("Up next") }
            .configurationDisplayName("Up Next")
    }
}

@main
struct SpotifriendWidgetBundle: WidgetBundle {
    var body: some Widget { UpNextWidget() }
}
