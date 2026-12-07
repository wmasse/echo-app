import Charts
import SwiftUI

struct InsightsView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppRouter.self) private var router

    var body: some View {
        ScrollView {
            if library.recommendations.isEmpty {
                ContentUnavailableView(
                    "No insights yet",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Save a few things your friends put you on to and this fills up: who sends the most, whose taste hits, and where your friends overlap.")
                )
                .padding(.top, 80)
            } else {
                VStack(alignment: .leading, spacing: 28) {
                    statCards
                    mostRecommendations
                    bestTaste
                    overTime
                    sharedTaste
                    stillWaiting
                }
                .padding(28)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Insights")
    }

    // MARK: Cards

    private var statCards: some View {
        let recs = library.recommendations
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
            StatCard(title: "Friends", value: library.people.count, symbol: "person.2.fill", color: .pink)
            StatCard(title: "Picks saved", value: recs.count, symbol: "music.note", color: .green)
            StatCard(title: "Loved", value: recs.filter { $0.reaction == .loved }.count, symbol: "star.fill", color: .orange)
            StatCard(title: "Up next", value: library.upNext.count, symbol: "tray.full.fill", color: .blue)
        }
    }

    // MARK: Who sends the most

    private var mostRecommendations: some View {
        let top = library.allStats.filter { $0.total > 0 }.sorted { $0.total > $1.total }.prefix(10)
        return InsightSection(title: "Who puts you on the most", subtitle: "Picks saved per friend") {
            Chart(Array(top)) { stat in
                BarMark(
                    x: .value("Picks", stat.total),
                    y: .value("Friend", stat.person.name)
                )
                .foregroundStyle(stat.person.color.gradient)
                .cornerRadius(4)
                .annotation(position: .trailing) {
                    Text("\(stat.total)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks { _ in AxisValueLabel().font(.callout) }
            }
            .frame(height: CGFloat(top.count) * 34 + 8)
        }
    }

    // MARK: Best taste

    private var bestTaste: some View {
        let ranked = library.allStats
            .filter { $0.reacted >= 3 }
            .sorted { ($0.hitRate ?? 0, $0.loved) > ($1.hitRate ?? 0, $1.loved) }
        return InsightSection(
            title: "Whose taste hits",
            subtitle: "Share of their picks you loved, once you've reacted to at least 3"
        ) {
            if ranked.isEmpty {
                Text("Mark some picks as Loved, Heard or Not for me to see whose recommendations land.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(Array(ranked.enumerated()), id: \.element.id) { index, stat in
                        HStack(spacing: 10) {
                            Text("\(index + 1)")
                                .font(.callout.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .frame(width: 18)
                            PersonAvatar(person: stat.person, size: 26)
                            Button(stat.person.name) { router.selection = .person(stat.person.id) }
                                .buttonStyle(.plain)
                                .fontWeight(.medium)
                            if index == 0 { Text("👑") }
                            Spacer()
                            Text("\(stat.loved) of \(stat.reacted)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ProgressView(value: stat.hitRate ?? 0)
                                .tint(stat.person.color)
                                .frame(width: 140)
                            Text("\(Int(((stat.hitRate ?? 0) * 100).rounded()))%")
                                .font(.callout.monospacedDigit().weight(.semibold))
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    // MARK: Over time

    private struct MonthCount: Identifiable {
        let month: Date
        let count: Int
        var id: Date { month }
    }

    private var monthly: [MonthCount] {
        let calendar = Calendar.current
        let thisMonth = calendar.dateInterval(of: .month, for: Date())!.start
        let months = (0..<12).reversed().compactMap { calendar.date(byAdding: .month, value: -$0, to: thisMonth) }
        var counts: [Date: Int] = [:]
        for rec in library.recommendations {
            if let start = calendar.dateInterval(of: .month, for: rec.addedAt)?.start { counts[start, default: 0] += 1 }
        }
        return months.map { MonthCount(month: $0, count: counts[$0] ?? 0) }
    }

    private var overTime: some View {
        InsightSection(title: "Over time", subtitle: "Picks saved per month, last 12 months") {
            Chart(monthly) { m in
                BarMark(x: .value("Month", m.month, unit: .month), y: .value("Picks", m.count))
                    .foregroundStyle(Color.green.gradient)
                    .cornerRadius(3)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { _ in
                    AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                }
            }
            .frame(height: 170)
        }
    }

    // MARK: Shared taste

    private struct SharedArtist: Identifiable {
        let name: String
        let people: [Person]
        var id: String { name }
    }

    private var shared: [SharedArtist] {
        var byArtist: [String: Set<UUID>] = [:]
        var displayName: [String: String] = [:]
        for rec in library.recommendations {
            let artists = rec.item.kind == .artist ? [rec.item.name] : rec.item.artistNames
            for artist in artists {
                let key = artist.lowercased()
                displayName[key] = artist
                byArtist[key, default: []].formUnion(rec.personIDs)
            }
        }
        return byArtist
            .filter { $0.value.count >= 2 }
            .map { SharedArtist(name: displayName[$0.key] ?? $0.key, people: library.people(Array($0.value))) }
            .sorted { ($0.people.count, $1.name) > ($1.people.count, $0.name) }
    }

    @ViewBuilder
    private var sharedTaste: some View {
        let shared = shared
        if !shared.isEmpty {
            InsightSection(title: "Shared taste", subtitle: "Artists more than one friend put you on to") {
                VStack(spacing: 8) {
                    ForEach(shared.prefix(12)) { artist in
                        HStack {
                            Image(systemName: "music.mic").foregroundStyle(.secondary)
                            Text(artist.name).fontWeight(.medium)
                            Spacer()
                            HStack(spacing: -6) {
                                ForEach(artist.people) { person in
                                    PersonAvatar(person: person, size: 22)
                                        .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                                        .help(person.name)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Still waiting

    @ViewBuilder
    private var stillWaiting: some View {
        let oldest = library.upNext.sorted { $0.addedAt < $1.addedAt }.prefix(5)
        if !oldest.isEmpty {
            InsightSection(title: "Still waiting on you", subtitle: "The oldest picks you haven't listened to yet") {
                VStack(spacing: 0) {
                    ForEach(Array(oldest)) { rec in
                        RecommendationRow(rec: rec)
                        if rec.id != oldest.last?.id { Divider() }
                    }
                }
            }
        }
    }
}

private struct StatCard: View {
    let title: String
    let value: Int
    let symbol: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(color)
            Text("\(value)")
                .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(color.opacity(0.15)))
    }
}

private struct InsightSection<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold))
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
