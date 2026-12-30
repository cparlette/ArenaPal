import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers
import ArenaPalCore

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case matches = "Matches"
    case decks = "Decks"
    case opponents = "Opponents"
    case opposingCommanders = "Commanders"
    case settings = "Settings & Tools"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .matches: return "list.bullet.rectangle"
        case .decks: return "square.stack.3d.up"
        case .opponents: return "person.2"
        case .opposingCommanders: return "crown.fill"
        case .settings: return "gearshape"
        }
    }
}

struct DashboardView: View {
    @ObservedObject var store: TrackerStore
    var isNewerBuildAvailable: Bool = false
    var onRelaunchApp: (() -> Void)? = nil

    @State private var selectedTab: DashboardTab = .overview
    @State private var selectedMatchDays: Set<Date> = []
    @State private var matchCalendarMonth: Date = Date()

    var body: some View {
        NavigationSplitView {
            List(DashboardTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 205)
        } detail: {
            VStack(spacing: 0) {
                if isNewerBuildAvailable, let onRelaunchApp {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .foregroundStyle(.green)
                        Text("A newer version of ArenaPal is installed on disk.")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Button("Relaunch to Update") {
                            onRelaunchApp()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.green.opacity(0.14))
                    Divider()
                }

                Group {
                    switch selectedTab {
                    case .overview:
                        OverviewTabView(store: store) { day in
                            let startOfDay = Calendar.current.startOfDay(for: day)
                            selectedMatchDays = [startOfDay]
                            matchCalendarMonth = startOfDay
                            selectedTab = .matches
                        }
                    case .matches:
                        MatchesTabView(
                            store: store,
                            selectedDays: $selectedMatchDays,
                            calendarMonth: $matchCalendarMonth
                        )
                    case .decks:
                        DecksTabView(store: store)
                    case .opponents:
                        OpponentsTabView(store: store)
                    case .opposingCommanders:
                        OpposingCommandersTabView(store: store)
                    case .settings:
                        SettingsTabView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 600)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if isNewerBuildAvailable, let onRelaunchApp {
                    Button {
                        onRelaunchApp()
                    } label: {
                        Label("Relaunch to Update", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    }
                    .tint(.green)
                    .help("A newer build of ArenaPal is available. Click to relaunch.")
                }

                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh statistics from local SQLite database")
            }
        }
    }
}

// MARK: - Overview Tab

private enum DailyRangeFilter: String, CaseIterable, Identifiable {
    case sevenDays = "7D"
    case fourteenDays = "14D"
    case thirtyDays = "30D"
    case all = "All"

    var id: String { rawValue }

    var dayCount: Int? {
        switch self {
        case .sevenDays: return 7
        case .fourteenDays: return 14
        case .thirtyDays: return 30
        case .all: return nil
        }
    }
}

private struct OverviewTabView: View {
    @ObservedObject var store: TrackerStore
    var onSelectDay: ((Date) -> Void)? = nil
    @State private var dailyRange: DailyRangeFilter = .fourteenDays
    @State private var hoveredDailyDay: Date?
    @State private var hoveredWinRateDay: Date?

    private func filteredDailyStats(from stats: DashboardStats) -> [DailyMatchStats] {
        guard let days = dailyRange.dayCount else { return stats.dailyStats }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let cutoff = cal.date(byAdding: .day, value: -(days - 1), to: today) else {
            return stats.dailyStats
        }
        return stats.dailyStats.filter { $0.day >= cutoff }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    HStack(spacing: 10) {
                        if let iconURL = Bundle.module.url(forResource: "AppIcon", withExtension: "png"),
                           let nsImage = NSImage(contentsOf: iconURL) {
                            Image(nsImage: nsImage)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 36, height: 36)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Match Statistics Overview")
                                .font(.title2.bold())
                            Text(store.watcherStatus.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if store.matches.isEmpty {
                        Button("Load Sample Data") {
                            Task { await store.loadSampleHistory() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                let stats = store.dashboardStats
                LazyVGrid(columns: [
                    GridItem(.flexible()),
                    GridItem(.flexible()),
                    GridItem(.flexible())
                ], spacing: 12) {
                    kpiCard(title: "Overall Win Rate", value: stats.totalMatches > 0 ? FormatHelpers.percent(stats.winRate) : "—", subtitle: "\(stats.wins)W - \(stats.losses)L (\(stats.totalMatches) matches)")
                    kpiCard(title: "On The Play", value: FormatHelpers.optionalPercent(stats.playWinRate), subtitle: "\(stats.playWins)W - \(stats.playLosses)L")
                    kpiCard(title: "On The Draw", value: FormatHelpers.optionalPercent(stats.drawWinRate), subtitle: "\(stats.drawWins)W - \(stats.drawLosses)L")
                    kpiCard(title: "Tracked Opponents", value: "\(stats.uniqueOpponents)", subtitle: streakLabel(stats.currentStreak))
                    kpiCard(
                        title: "Longest Win Streak",
                        value: stats.longestWinStreak > 0 ? "\(stats.longestWinStreak)W" : "—",
                        subtitle: FormatHelpers.streakDateSubtitle(stats.longestWinStreakInfo, fallback: "Best consecutive wins")
                    )
                    kpiCard(
                        title: "Longest Loss Streak",
                        value: stats.longestLossStreak > 0 ? "\(stats.longestLossStreak)L" : "—",
                        subtitle: FormatHelpers.streakDateSubtitle(stats.longestLossStreakInfo, fallback: "Longest losing skid")
                    )
                }

                dailyPerformanceSection(stats: stats)

                HStack(alignment: .top, spacing: 16) {
                    // Format Breakdown
                    GroupBox("Performance by Format") {
                        if stats.formatBreakdowns.isEmpty {
                            Text("No matches recorded yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        } else {
                            VStack(spacing: 10) {
                                ForEach(stats.formatBreakdowns) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(item.format)
                                                .font(.subheadline.weight(.medium))
                                            Spacer()
                                            Text("\(item.wins)W - \(item.losses)L (\(FormatHelpers.percent(item.winRate)))")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        ProgressView(value: item.winRate)
                                            .tint(item.winRate >= 0.5 ? .green : .orange)
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Top Decks
                    GroupBox("Top Decks") {
                        if store.deckSummaries.isEmpty {
                            Text("No decks recorded yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 120)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(store.deckSummaries.prefix(5)) { deck in
                                    HStack {
                                        ManaPipsView(colors: deck.colors)
                                        VStack(alignment: .leading) {
                                            Text(deck.name)
                                                .font(.subheadline.weight(.medium))
                                            Text(deck.format.isEmpty ? "Constructed" : deck.format)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text("\(deck.wins)-\(deck.losses)")
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                        Text(FormatHelpers.percent(deck.winRate))
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(deck.winRate >= 0.5 ? .green : .secondary)
                                            .frame(width: 48, alignment: .trailing)
                                    }
                                    Divider()
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }

                GroupBox("Recent Matches") {
                    if store.matches.isEmpty {
                        Text("Play a match in MTG Arena or click \"Load Sample Data\" / \"Simulate Live Match\" to preview.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding()
                    } else {
                        VStack(spacing: 6) {
                            ForEach(store.matches.prefix(8)) { match in
                                HStack(spacing: 10) {
                                    ResultBadge(result: match.result)
                                        .frame(width: 58, alignment: .leading)
                                    Text(match.deckName)
                                        .font(.subheadline.weight(.medium))
                                        .frame(width: 170, alignment: .leading)
                                        .lineLimit(1)
                                    Text("vs \(match.opponentName)")
                                        .font(.subheadline)
                                        .frame(width: 160, alignment: .leading)
                                        .lineLimit(1)
                                    ManaPipsView(colors: match.opponentColors)
                                    Spacer()
                                    Text(match.onPlay == true ? "Play" : (match.onPlay == false ? "Draw" : "—"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(match.format)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 90, alignment: .trailing)
                                    Text(match.startedAt, style: .relative)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 75, alignment: .trailing)
                                }
                                .padding(.vertical, 3)
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func kpiCard(title: String, value: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title.bold().monospacedDigit())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func streakLabel(_ streak: Int) -> String {
        if streak > 0 { return "Current streak: \(streak)W" }
        if streak < 0 { return "Current streak: \(abs(streak))L" }
        return "No active streak"
    }

    private func dailyHoverOverlay(
        proxy: ChartProxy,
        items: [DailyMatchStats],
        hoveredDay: Binding<Date?>,
        onTapDay: ((Date) -> Void)? = nil
    ) -> some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard let plotFrame = proxy.plotFrame else {
                            hoveredDay.wrappedValue = nil
                            return
                        }
                        let origin = geometry[plotFrame].origin
                        let plotX = location.x - origin.x
                        guard plotX >= 0, plotX <= geometry[plotFrame].width,
                              let date = proxy.value(atX: plotX, as: Date.self) else {
                            hoveredDay.wrappedValue = nil
                            return
                        }
                        let cal = Calendar.current
                        if let match = items.first(where: { cal.isDate($0.day, inSameDayAs: date) }) {
                            hoveredDay.wrappedValue = match.day
                        } else {
                            hoveredDay.wrappedValue = nil
                        }
                    case .ended:
                        hoveredDay.wrappedValue = nil
                    }
                }
                .gesture(
                    SpatialTapGesture().onEnded { value in
                        guard let onTapDay, let plotFrame = proxy.plotFrame else { return }
                        let origin = geometry[plotFrame].origin
                        let plotX = value.location.x - origin.x
                        guard plotX >= 0, plotX <= geometry[plotFrame].width,
                              let date = proxy.value(atX: plotX, as: Date.self) else {
                            return
                        }
                        let cal = Calendar.current
                        if let match = items.first(where: { cal.isDate($0.day, inSameDayAs: date) }) {
                            onTapDay(match.day)
                        }
                    }
                )
        }
    }

    private func dailyHoverTooltip(for item: DailyMatchStats, hint: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(item.day.formatted(.dateTime.month(.abbreviated).day().year()))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(item.totalMatches) \(item.totalMatches == 1 ? "game" : "games")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("\(item.wins)W")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.green)
                Text("\(item.losses)L")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.red)
                if item.decidedMatches > 0 {
                    Text("(\(FormatHelpers.percent(item.winRate)))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let hint {
                Text(hint)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 1)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func dailyPerformanceSection(stats: DashboardStats) -> some View {
        let daily = filteredDailyStats(from: stats)
        let totalWins = daily.reduce(0) { $0 + $1.wins }
        let totalLosses = daily.reduce(0) { $0 + $1.losses }
        let totalMatches = daily.reduce(0) { $0 + $1.totalMatches }
        let totalDuration = daily.reduce(0.0) { $0 + $1.totalDurationSeconds }
        let avgPerDay = daily.isEmpty ? 0.0 : Double(totalMatches) / Double(daily.count)

        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Daily Activity & Win Rate")
                            .font(.headline)
                        if !daily.isEmpty {
                            Text("\(daily.count) active \(daily.count == 1 ? "day" : "days") • \(totalWins)W - \(totalLosses)L • \(String(format: "%.1f", avgPerDay)) matches/day • \(formatTotalHours(totalDuration)) played")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Picker("Range", selection: $dailyRange) {
                        ForEach(DailyRangeFilter.allCases) { range in
                            Text(range.rawValue).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }

                if daily.isEmpty {
                    Text("No matches in this date range yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140)
                } else {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            let hoveredItem = hoveredDailyDay.flatMap { day in
                                daily.first(where: { Calendar.current.isDate($0.day, inSameDayAs: day) })
                            }
                            Text("Matches per Day (Wins / Losses)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Chart {
                                ForEach(daily) { item in
                                    let isDimmed = hoveredItem != nil && hoveredItem?.id != item.id
                                    if item.wins > 0 {
                                        BarMark(
                                            x: .value("Day", item.day, unit: .day),
                                            y: .value("Matches", item.wins)
                                        )
                                        .foregroundStyle(by: .value("Outcome", "Wins"))
                                        .opacity(isDimmed ? 0.4 : 1.0)
                                    }
                                    if item.losses > 0 {
                                        BarMark(
                                            x: .value("Day", item.day, unit: .day),
                                            y: .value("Matches", item.losses)
                                        )
                                        .foregroundStyle(by: .value("Outcome", "Losses"))
                                        .opacity(isDimmed ? 0.4 : 1.0)
                                    }
                                }

                                if let hovered = hoveredItem {
                                    RuleMark(x: .value("Day", hovered.day, unit: .day))
                                        .foregroundStyle(.secondary.opacity(0.35))
                                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                        .annotation(
                                            position: .top,
                                            alignment: .center,
                                            spacing: 6,
                                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                                        ) {
                                            dailyHoverTooltip(for: hovered, hint: "Click to view matches")
                                        }
                                }
                            }
                            .chartForegroundStyleScale([
                                "Wins": Color.green.opacity(0.85),
                                "Losses": Color.red.opacity(0.80)
                            ])
                            .chartYAxis {
                                AxisMarks(position: .leading)
                            }
                            .chartOverlay { proxy in
                                dailyHoverOverlay(
                                    proxy: proxy,
                                    items: daily,
                                    hoveredDay: $hoveredDailyDay,
                                    onTapDay: onSelectDay
                                )
                            }
                            .frame(height: 180)
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 6) {
                            let decidedDaily = daily.filter { $0.decidedMatches > 0 }
                            let hoveredWinRateItem = hoveredWinRateDay.flatMap { day in
                                decidedDaily.first(where: { Calendar.current.isDate($0.day, inSameDayAs: day) })
                            }
                            Text("Daily Win Rate (%)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Chart {
                                RuleMark(y: .value("50%", 50))
                                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                    .foregroundStyle(.secondary.opacity(0.6))

                                ForEach(decidedDaily) { item in
                                    let pct = item.winRate * 100.0
                                    let isHovered = hoveredWinRateItem?.id == item.id
                                    AreaMark(
                                        x: .value("Day", item.day, unit: .day),
                                        y: .value("Win %", pct)
                                    )
                                    .foregroundStyle(
                                        LinearGradient(
                                            colors: [Color.accentColor.opacity(0.28), Color.accentColor.opacity(0.02)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )

                                    LineMark(
                                        x: .value("Day", item.day, unit: .day),
                                        y: .value("Win %", pct)
                                    )
                                    .foregroundStyle(Color.accentColor)
                                    .lineStyle(StrokeStyle(lineWidth: 2))

                                    PointMark(
                                        x: .value("Day", item.day, unit: .day),
                                        y: .value("Win %", pct)
                                    )
                                    .foregroundStyle(pct >= 50 ? Color.green : Color.orange)
                                    .symbolSize(isHovered ? 85 : 35)
                                }

                                if let hovered = hoveredWinRateItem {
                                    RuleMark(x: .value("Day", hovered.day, unit: .day))
                                        .foregroundStyle(.secondary.opacity(0.35))
                                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                        .annotation(
                                            position: .top,
                                            alignment: .center,
                                            spacing: 6,
                                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                                        ) {
                                            dailyHoverTooltip(for: hovered)
                                        }
                                }
                            }
                            .chartYScale(domain: 0...100)
                            .chartYAxis {
                                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                                    AxisGridLine()
                                    AxisValueLabel {
                                        if let v = value.as(Int.self) {
                                            Text("\(v)%")
                                        }
                                    }
                                }
                            }
                            .chartOverlay { proxy in
                                dailyHoverOverlay(proxy: proxy, items: decidedDaily, hoveredDay: $hoveredWinRateDay)
                            }
                            .frame(height: 180)
                        }
                        .frame(maxWidth: .infinity)
                    }

                    Divider()

                    // Per-day breakdown table (newest first)
                    VStack(spacing: 4) {
                        HStack {
                            Text("Date").frame(width: 110, alignment: .leading)
                            Text("Games").frame(width: 50, alignment: .trailing)
                            Text("Record").frame(width: 75, alignment: .leading)
                            Text("Win %").frame(width: 65, alignment: .trailing)
                            Text("On Play").frame(width: 96, alignment: .trailing)
                            Text("On Draw").frame(width: 96, alignment: .trailing)
                            Spacer()
                            Text("Time Played").frame(width: 90, alignment: .trailing)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                        ForEach(daily.reversed().prefix(14)) { item in
                            let playTotal = item.playWins + item.playLosses
                            let drawTotal = item.drawWins + item.drawLosses
                            HStack {
                                Text(item.day.formatted(date: .abbreviated, time: .omitted))
                                    .frame(width: 110, alignment: .leading)
                                Text("\(item.totalMatches)")
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                                    .frame(width: 50, alignment: .trailing)
                                Text("\(item.wins)W - \(item.losses)L")
                                    .monospacedDigit()
                                    .frame(width: 75, alignment: .leading)
                                Text(item.decidedMatches > 0 ? FormatHelpers.percent(item.winRate) : "—")
                                    .monospacedDigit()
                                    .foregroundStyle(item.winRate >= 0.5 ? .green : .secondary)
                                    .frame(width: 65, alignment: .trailing)
                                Text(playTotal > 0 ? "\(FormatHelpers.optionalPercent(item.playWinRate)) (\(playTotal))" : "—")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 96, alignment: .trailing)
                                Text(drawTotal > 0 ? "\(FormatHelpers.optionalPercent(item.drawWinRate)) (\(drawTotal))" : "—")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 96, alignment: .trailing)
                                Spacer()
                                Text(formatTotalHours(item.totalDurationSeconds))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 90, alignment: .trailing)
                            }
                            .font(.caption)
                            .padding(.vertical, 2)
                            Divider()
                        }
                    }
                }
            }
            .padding(6)
        }
    }

    private func formatTotalHours(_ seconds: Double) -> String {
        let totalMins = Int(max(0, seconds)) / 60
        let hrs = totalMins / 60
        let mins = totalMins % 60
        if hrs > 0 {
            return "\(hrs)h \(mins)m"
        }
        return "\(mins)m"
    }
}

// MARK: - Matches Tab

private enum MatchResultFilter: String, CaseIterable, Identifiable {
    case all = "Both"
    case wins = "Wins"
    case losses = "Losses"

    var id: String { rawValue }
}

private struct MatchesTabView: View {
    @ObservedObject var store: TrackerStore
    @Binding var selectedDays: Set<Date>
    @Binding var calendarMonth: Date
    @State private var searchText = ""
    @State private var selectedFormat = "All"
    @State private var selectedResultFilter: MatchResultFilter = .all
    @State private var showCalendarPicker = false
    @State private var selectedMatchId: String?
    @State private var commanderCardMap: [Int: CardInfo] = [:]

    private var availableFormats: [String] {
        let formats = Set(store.matches.map { $0.format }.filter { !$0.isEmpty })
        return ["All"] + formats.sorted()
    }

    private func isBrawlFormat(_ format: String) -> Bool {
        format == "Brawl" || format == "Competitive Brawl"
    }

    private func playerDeck(for match: MatchRecord) -> DeckRecord? {
        if !match.deckId.isEmpty, let deck = store.decksById[match.deckId] {
            return deck
        }
        return store.decksById.values.first { $0.name == match.deckName }
    }

    private func playerCommanderIds(for match: MatchRecord) -> [Int] {
        playerDeck(for: match)?.commandZone.map(\.grpId) ?? []
    }

    private func playerColors(for match: MatchRecord) -> [ManaColor] {
        let cmdColors = inferredColors(from: playerCommanderIds(for: match))
        if !cmdColors.isEmpty {
            return cmdColors
        }
        if let deck = playerDeck(for: match), !deck.colors.isEmpty {
            return deck.colors
        }
        if let summary = store.deckSummaries.first(where: { $0.id == match.deckId || $0.name == match.deckName }),
           !summary.colors.isEmpty {
            return summary.colors
        }
        return []
    }

    private func opponentColors(for match: MatchRecord) -> [ManaColor] {
        let cmdColors = inferredColors(from: match.opponentCommanderCardIds)
        if !cmdColors.isEmpty {
            return cmdColors
        }
        return match.opponentColors
    }

    private func inferredColors(from cardIds: [Int]) -> [ManaColor] {
        var found = Set<ManaColor>()
        for id in cardIds {
            for c in commanderCardMap[id]?.colorIdentity ?? [] {
                found.insert(c)
            }
        }
        let order: [ManaColor] = [.white, .blue, .black, .red, .green]
        return order.filter { found.contains($0) }
    }

    private func commanderName(for cardIds: [Int]) -> String {
        let names = cardIds.compactMap { id -> String? in
            if let name = commanderCardMap[id]?.name, !name.isEmpty {
                return name
            }
            return nil
        }
        return names.joined(separator: " / ")
    }

    private var allBrawlCommanderIds: [Int] {
        var ids = Set<Int>()
        for match in store.matches where isBrawlFormat(match.format) {
            ids.formUnion(match.opponentCommanderCardIds)
            ids.formUnion(playerCommanderIds(for: match))
        }
        return ids.sorted()
    }

    private var matchDaySet: Set<Date> {
        let cal = Calendar.current
        return Set(store.matches.map { cal.startOfDay(for: $0.startedAt) })
    }

    private var selectedDaysLabel: String {
        if selectedDays.isEmpty {
            return "Filter by Day"
        }
        if selectedDays.count == 1, let only = selectedDays.first {
            return only.formatted(date: .abbreviated, time: .omitted)
        }
        return "\(selectedDays.count) days selected"
    }

    private var filteredMatches: [MatchRecord] {
        let cal = Calendar.current
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.matches.filter { m in
            let formatOK = selectedFormat == "All" || m.format == selectedFormat
            let resultOK: Bool
            switch selectedResultFilter {
            case .all: resultOK = true
            case .wins: resultOK = m.result == .win
            case .losses: resultOK = m.result == .loss
            }
            let dayOK = selectedDays.isEmpty || selectedDays.contains(cal.startOfDay(for: m.startedAt))
            guard formatOK && resultOK && dayOK else { return false }
            if q.isEmpty { return true }
            let pCmd = commanderName(for: playerCommanderIds(for: m)).lowercased()
            let oCmd = commanderName(for: m.opponentCommanderCardIds).lowercased()
            return m.deckName.lowercased().contains(q)
                || m.opponentName.lowercased().contains(q)
                || m.format.lowercased().contains(q)
                || m.notes.lowercased().contains(q)
                || pCmd.contains(q)
                || oCmd.contains(q)
        }
    }

    private var selectedMatch: MatchRecord? {
        filteredMatches.first { $0.id == selectedMatchId } ?? filteredMatches.first
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack {
                        TextField("Search matches, decks, opponents...", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                        Picker("Format", selection: $selectedFormat) {
                            ForEach(availableFormats, id: \.self) { fmt in
                                Text(fmt).tag(fmt)
                            }
                        }
                        .frame(width: 150)
                    }

                    HStack(spacing: 8) {
                        Button {
                            showCalendarPicker.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "calendar")
                                Text(selectedDaysLabel)
                            }
                            .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(selectedDays.isEmpty ? nil : .accentColor)
                        .popover(isPresented: $showCalendarPicker, arrowEdge: .bottom) {
                            MultiDayCalendarView(
                                selectedDays: $selectedDays,
                                displayedMonth: $calendarMonth,
                                daysWithMatches: matchDaySet
                            )
                        }

                        if !selectedDays.isEmpty {
                            Button("Clear") {
                                selectedDays.removeAll()
                            }
                            .font(.caption)
                            .buttonStyle(.link)
                        }

                        Picker("Result", selection: $selectedResultFilter) {
                            ForEach(MatchResultFilter.allCases) { filter in
                                Text(filter.rawValue).tag(filter)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 170)

                        Spacer()

                        Text("\(filteredMatches.count) \(filteredMatches.count == 1 ? "match" : "matches")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)

                Divider()

                List(filteredMatches, selection: $selectedMatchId) { match in
                    let isBrawl = isBrawlFormat(match.format)
                    HStack(alignment: .center, spacing: 10) {
                        ResultBadge(result: match.result)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(match.deckName) vs \(match.opponentName)")
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)

                            if isBrawl {
                                let pCmdIds = playerCommanderIds(for: match)
                                let oCmdIds = match.opponentCommanderCardIds
                                let pCmdName = commanderName(for: pCmdIds)
                                let oCmdName = commanderName(for: oCmdIds)
                                let pColors = playerColors(for: match)
                                let oColors = opponentColors(for: match)

                                HStack(spacing: 6) {
                                    HStack(spacing: 4) {
                                        if !pColors.isEmpty {
                                            ManaPipsView(colors: pColors)
                                        }
                                        Image(systemName: "crown.fill")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.orange)
                                        Text(pCmdName.isEmpty ? "Unknown Commander" : pCmdName)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                    }

                                    Text("vs")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)

                                    HStack(spacing: 4) {
                                        Image(systemName: "crown.fill")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.orange)
                                        Text(oCmdName.isEmpty ? "Unknown Commander" : oCmdName)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        if !oColors.isEmpty {
                                            ManaPipsView(colors: oColors)
                                        }
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                Text(match.format)
                                if let onPlay = match.onPlay {
                                    Text(onPlay ? "On Play" : "On Draw")
                                }
                                Text("\(match.turnCount) turns")
                                Text(FormatHelpers.duration(match.durationSeconds))
                            }
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !isBrawl {
                            ManaPipsView(colors: match.opponentColors)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(match.id)
                }
            }
            .frame(minWidth: 460)
            .task(id: "\(store.matches.count)-\(store.decksById.count)-\(store.cardDBStatus)") {
                let ids = allBrawlCommanderIds.filter { commanderCardMap[$0] == nil }
                guard !ids.isEmpty else { return }
                let resolved = await store.resolveCards(forCardIds: ids)
                var updated = commanderCardMap
                for item in resolved {
                    if let info = item.cardInfo {
                        updated[item.grpId] = info
                    }
                }
                commanderCardMap = updated
            }

            // Match Inspector
            if let match = selectedMatch {
                MatchDetailInspectorView(store: store, match: match)
                    .frame(minWidth: 300)
            } else {
                Text("Select a match to inspect details.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct MultiDayCalendarView: View {
    @Binding var selectedDays: Set<Date>
    @Binding var displayedMonth: Date
    let daysWithMatches: Set<Date>

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
    private let weekdaySymbols = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

    private var monthTitle: String {
        displayedMonth.formatted(.dateTime.month(.wide).year())
    }

    private var monthGridDays: [Date?] {
        guard let monthInterval = calendar.dateInterval(of: .month, for: displayedMonth),
              let dayRange = calendar.range(of: .day, in: .month, for: displayedMonth) else {
            return []
        }
        let firstWeekday = calendar.component(.weekday, from: monthInterval.start) // 1 = Sun
        let leadingEmpty = firstWeekday - 1
        var cells: [Date?] = Array(repeating: nil, count: leadingEmpty)
        for day in dayRange {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: monthInterval.start) {
                cells.append(calendar.startOfDay(for: date))
            }
        }
        return cells
    }

    private func shiftMonth(by value: Int) {
        if let next = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
            displayedMonth = next
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    shiftMonth(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)

                Spacer()

                Text(monthTitle)
                    .font(.subheadline.weight(.semibold))

                Spacer()

                Button {
                    shiftMonth(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(height: 18)
                }

                ForEach(Array(monthGridDays.enumerated()), id: \.offset) { _, date in
                    if let date {
                        let day = calendar.startOfDay(for: date)
                        let isSelected = selectedDays.contains(day)
                        let isToday = calendar.isDateInToday(day)
                        let hasMatches = daysWithMatches.contains(day)

                        Button {
                            if isSelected {
                                selectedDays.remove(day)
                            } else {
                                selectedDays.insert(day)
                            }
                        } label: {
                            VStack(spacing: 1) {
                                Text("\(calendar.component(.day, from: day))")
                                    .font(.caption.monospacedDigit().weight(isSelected || isToday ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .white : (isToday ? .accentColor : .primary))
                                Circle()
                                    .fill(hasMatches ? (isSelected ? Color.white.opacity(0.9) : Color.accentColor) : Color.clear)
                                    .frame(width: 4, height: 4)
                            }
                            .frame(width: 30, height: 30)
                            .background(
                                Circle()
                                    .fill(isSelected ? Color.accentColor : Color.clear)
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(isToday && !isSelected ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
                            )
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear
                            .frame(width: 30, height: 30)
                    }
                }
            }

            Divider()

            HStack {
                Button("Today") {
                    let today = calendar.startOfDay(for: Date())
                    displayedMonth = today
                    selectedDays = [today]
                }
                .font(.caption)
                .buttonStyle(.link)

                Spacer()

                if !selectedDays.isEmpty {
                    Text("\(selectedDays.count) selected")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("Clear") {
                        selectedDays.removeAll()
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                }
            }
        }
        .padding(12)
        .frame(width: 256)
    }
}

private struct MatchDetailInspectorView: View {
    @ObservedObject var store: TrackerStore
    let match: MatchRecord
    var onClose: (() -> Void)? = nil

    @State private var resolvedCommanders: [ResolvedSeenCard] = []
    @State private var resolvedCards: [ResolvedSeenCard] = []
    @State private var resolvedTurnCardMap: [Int: CardInfo] = [:]
    @State private var noteDraft = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    ResultBadge(result: match.result)
                    Text("\(match.gamesWon)-\(match.gamesLost)")
                        .font(.headline.monospacedDigit())
                    Spacer()
                    Button(role: .destructive) {
                        Task {
                            await store.deleteMatch(id: match.id)
                            onClose?()
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .controlSize(.small)

                    if let onClose {
                        Button("Done") {
                            onClose()
                        }
                        .keyboardShortcut(.cancelAction)
                        .controlSize(.small)
                    }
                }

                Text("\(match.deckName) vs \(match.opponentName)")
                    .font(.title3.bold())

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        Text("Format:").foregroundStyle(.secondary)
                        Text(match.format)
                    }
                    if !match.eventId.isEmpty {
                        GridRow {
                            Text("Event ID:").foregroundStyle(.secondary)
                            Text(match.eventId)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                    GridRow {
                        Text("Play / Draw:").foregroundStyle(.secondary)
                        Text(match.onPlay == true ? "On the Play" : (match.onPlay == false ? "On the Draw" : "Unknown"))
                    }
                    GridRow {
                        Text("Duration:").foregroundStyle(.secondary)
                        Text("\(FormatHelpers.duration(match.durationSeconds)) (\(match.turnCount) turns)")
                    }
                    GridRow {
                        Text("Date:").foregroundStyle(.secondary)
                        Text(match.startedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    GridRow {
                        Text("Opp Colors:").foregroundStyle(.secondary)
                        ManaPipsView(colors: match.opponentColors)
                    }
                    if !resolvedCommanders.isEmpty {
                        GridRow {
                            Text("Opp Commander:").foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                Image(systemName: "crown.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                                Text(resolvedCommanders.map(\.displayName).joined(separator: " & "))
                                    .fontWeight(.medium)
                            }
                        }
                    }
                }
                .font(.subheadline)

                Divider()

                Text("Opponent Cards Seen (\(resolvedCards.count))")
                    .font(.headline)

                if resolvedCards.isEmpty {
                    Text("No opponent cards logged for this match.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(resolvedCards) { card in
                            HStack {
                                Text(card.displayName)
                                    .font(.subheadline)
                                Spacer()
                                if let mana = card.cardInfo?.manaCost, !mana.isEmpty {
                                    ManaCostView(manaCost: mana, size: 14)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Divider()

                turnTimelineSection

                Divider()

                Text("Match Notes")
                    .font(.headline)
                TextEditor(text: $noteDraft)
                    .font(.body)
                    .frame(minHeight: 80)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                HStack {
                    Spacer()
                    Button("Save Notes") {
                        Task { await store.updateMatchNotes(id: match.id, notes: noteDraft) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
        }
        .task(id: match.id) {
            noteDraft = match.notes
            resolvedCommanders = await store.resolveCards(forCardIds: match.opponentCommanderCardIds)
            resolvedCards = await store.resolveCardsForMatch(match)
            let turnGrpIds = Array(Set(match.turnEvents.compactMap(\.grpId)))
            let resolvedTurnCards = await store.resolveCards(forCardIds: turnGrpIds)
            var map: [Int: CardInfo] = [:]
            for item in resolvedTurnCards {
                if let info = item.cardInfo {
                    map[item.grpId] = info
                }
            }
            resolvedTurnCardMap = map
        }
    }

    @ViewBuilder
    private var turnTimelineSection: some View {
        let groupedTurns = Dictionary(grouping: match.turnEvents, by: \.turnNumber)
        let sortedTurnNumbers = groupedTurns.keys.sorted()

        Text("Turn-by-Turn Log (\(sortedTurnNumbers.count) turns)")
            .font(.headline)

        if match.turnEvents.isEmpty {
            Text("No turn-by-turn events logged for this match.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(sortedTurnNumbers, id: \.self) { turn in
                    let events = groupedTurns[turn] ?? []
                    let activeSeat = events.first?.activePlayerSeatId ?? match.playerSeatId
                    let isYourTurn = activeSeat == match.playerSeatId

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Turn \(turn)")
                                .font(.caption.monospacedDigit().bold())
                            Text(isYourTurn ? "Your Turn" : "Opponent's Turn")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(isYourTurn ? .green : .orange)
                        }

                        ForEach(events) { event in
                            let isYou = event.actorSeatId == match.playerSeatId
                            HStack(spacing: 6) {
                                Text(isYou ? "You" : "Opp")
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .foregroundStyle(isYou ? .green : .orange)
                                    .background((isYou ? Color.green : Color.orange).opacity(0.15), in: Capsule())

                                Text(event.kind.verb)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                if let grpId = event.grpId {
                                    Text(resolvedTurnCardMap[grpId]?.name ?? "Card #\(grpId)")
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    if let mana = resolvedTurnCardMap[grpId]?.manaCost, !mana.isEmpty {
                                        ManaCostView(manaCost: mana, size: 13)
                                    }
                                } else if !event.detail.isEmpty {
                                    Text(event.detail)
                                        .font(.caption.monospacedDigit().weight(.medium))
                                }
                            }
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }
}

// MARK: - Decks Tab

private enum DeckGroupingMode: String, CaseIterable, Identifiable {
    case none = "All"
    case cardType = "Type"
    case manaValue = "Mana Value"

    var id: String { rawValue }
}

private struct DeckCardGroup: Identifiable {
    let id: String
    let title: String
    let cards: [ResolvedSeenCard]
    var totalCount: Int { cards.reduce(0) { $0 + $1.quantity } }
}

private struct DecksTabView: View {
    @ObservedObject var store: TrackerStore
    @State private var searchText = ""
    @State private var showAllDecks = false
    @State private var selectedDeckId: String?
    @State private var selectedVersionId: String?
    @State private var isVersionHistoryExpanded = false
    @State private var groupingMode: DeckGroupingMode = .none
    @State private var commandZoneCards: [ResolvedSeenCard] = []
    @State private var mainDeckCards: [ResolvedSeenCard] = []
    @State private var sideboardCards: [ResolvedSeenCard] = []
    @State private var versionAddedCards: [String: [ResolvedDiffCard]] = [:]
    @State private var versionRemovedCards: [String: [ResolvedDiffCard]] = [:]
    @State private var inferredDeckColors: [ManaColor] = []
    @State private var previewedCardId: Int?
    @State private var expandedCardIds: Set<Int> = []
    @State private var enrichingCardIds: Set<Int> = []
    @State private var selectedMatchForDetail: MatchRecord?

    private var playedDecksCount: Int {
        store.deckSummaries.filter { $0.totalDecided > 0 || $0.lastPlayedAt != nil }.count
    }

    private var hiddenUnplayedCount: Int {
        max(0, store.deckSummaries.count - playedDecksCount)
    }

    private var filteredDecks: [DeckSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.deckSummaries.filter { deck in
            let playedOK = showAllDecks || deck.totalDecided > 0 || deck.lastPlayedAt != nil
            guard playedOK else { return false }
            if q.isEmpty { return true }
            return deck.name.lowercased().contains(q)
                || deck.format.lowercased().contains(q)
        }
    }

    private var selectedSummary: DeckSummary? {
        filteredDecks.first { $0.id == selectedDeckId } ?? filteredDecks.first
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Search decks, format...", text: $searchText)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        Toggle("Show all decks", isOn: $showAllDecks)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        Spacer()
                        if !showAllDecks && hiddenUnplayedCount > 0 {
                            Text("\(filteredDecks.count) decks (\(hiddenUnplayedCount) hidden)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("\(filteredDecks.count) \(filteredDecks.count == 1 ? "deck" : "decks")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(12)

                Divider()

                if filteredDecks.isEmpty {
                    VStack(spacing: 8) {
                        Text(store.deckSummaries.isEmpty ? "No decks tracked yet" : "No matching decks")
                            .font(.headline)
                        Text("Decks are automatically captured when you queue in MTG Arena with Detailed Logs enabled.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Table(filteredDecks, selection: $selectedDeckId) {
                        TableColumn("Deck") { deck in
                            HStack(spacing: 8) {
                                ManaPipsView(colors: deck.colors)
                                Text(deck.name)
                                    .fontWeight(.medium)
                            }
                        }
                        TableColumn("Format") { deck in
                            Text(deck.format.isEmpty ? "Constructed" : deck.format)
                        }
                        TableColumn("Record") { deck in
                            Text("\(deck.wins)W - \(deck.losses)L")
                                .monospacedDigit()
                        }
                        TableColumn("Win %") { deck in
                            Text(deck.totalDecided > 0 ? FormatHelpers.percent(deck.winRate) : "—")
                                .monospacedDigit()
                                .foregroundStyle(deck.winRate >= 0.5 ? .green : .secondary)
                        }
                        TableColumn("On Play") { deck in
                            Text(FormatHelpers.optionalPercent(deck.playWinRate))
                                .monospacedDigit()
                        }
                        TableColumn("On Draw") { deck in
                            Text(FormatHelpers.optionalPercent(deck.drawWinRate))
                                .monospacedDigit()
                        }
                        TableColumn("Best / Worst") { deck in
                            let w = deck.longestWinStreakInfo.length > 0 ? "\(deck.longestWinStreakInfo.length)W" : "—"
                            let l = deck.longestLossStreakInfo.length > 0 ? "\(deck.longestLossStreakInfo.length)L" : "—"
                            Text("\(w) / \(l)")
                                .monospacedDigit()
                        }
                    }
                }
            }
            .frame(minWidth: 440)

            if let summary = selectedSummary {
                let deckMatches = matches(for: summary)
                let displayColors = summary.colors.isEmpty ? inferredDeckColors : summary.colors
                let mainTotal = mainDeckCards.reduce(0) { $0 + $1.quantity }
                let sideTotal = sideboardCards.reduce(0) { $0 + $1.quantity }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(summary.name)
                                    .font(.title2.bold())
                                Text(summary.format.isEmpty ? "Constructed" : summary.format)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            ManaPipsView(colors: displayColors)
                        }

                        HStack(spacing: 10) {
                            deckStatTile("Record", value: "\(summary.wins)W - \(summary.losses)L")
                            deckStatTile("Win %", value: summary.totalDecided > 0 ? FormatHelpers.percent(summary.winRate) : "—")
                            deckStatTile("On Play", value: FormatHelpers.optionalPercent(summary.playWinRate))
                            deckStatTile("On Draw", value: FormatHelpers.optionalPercent(summary.drawWinRate))
                        }

                        HStack(spacing: 10) {
                            deckStatTile(
                                "Longest Win Streak",
                                value: summary.longestWinStreakInfo.length > 0 ? "\(summary.longestWinStreakInfo.length)W" : "—",
                                subtitle: FormatHelpers.streakDateSubtitle(summary.longestWinStreakInfo, fallback: "No wins yet")
                            )
                            deckStatTile(
                                "Longest Loss Streak",
                                value: summary.longestLossStreakInfo.length > 0 ? "\(summary.longestLossStreakInfo.length)L" : "—",
                                subtitle: FormatHelpers.streakDateSubtitle(summary.longestLossStreakInfo, fallback: "No losses yet")
                            )
                        }

                        Divider()

                        if !commandZoneCards.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "crown.fill")
                                    .foregroundStyle(.orange)
                                    .font(.subheadline)
                                Text("Commander")
                                    .font(.headline)
                            }

                            VStack(spacing: 4) {
                                ForEach(commandZoneCards) { card in
                                    deckCardRow(card, isCommander: true)
                                }
                            }

                            Divider()
                        }

                        HStack {
                            Text("Main Deck (\(mainTotal))")
                                .font(.headline)
                            Spacer()
                            Picker("Group by", selection: $groupingMode) {
                                ForEach(DeckGroupingMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 210)
                        }

                        if mainDeckCards.isEmpty {
                            Text("No card list captured for this deck yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if groupingMode == .none {
                            LazyVStack(spacing: 4) {
                                ForEach(mainDeckCards) { card in
                                    deckCardRow(card)
                                }
                            }
                        } else {
                            let groups = groupedCards(mainDeckCards, by: groupingMode)
                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(groups) { group in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(group.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                            Text("(\(group.totalCount))")
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                            Spacer()
                                        }
                                        .padding(.top, 2)

                                        ForEach(group.cards) { card in
                                            deckCardRow(card)
                                        }
                                    }
                                }
                            }
                        }

                        if !sideboardCards.isEmpty {
                            Divider()
                            Text("Sideboard (\(sideTotal))")
                                .font(.headline)
                            LazyVStack(spacing: 4) {
                                ForEach(sideboardCards) { card in
                                    deckCardRow(card)
                                }
                            }
                        }

                        let versions = store.deckVersionsByDeckId[summary.id] ?? []
                        if !versions.isEmpty {
                            Divider()
                            HStack {
                                Text("Version History (\(versions.count))")
                                    .font(.headline)
                                Spacer()
                                if selectedVersionId != nil {
                                    Button("Back to Current") {
                                        selectedVersionId = nil
                                    }
                                    .font(.caption)
                                    .buttonStyle(.link)
                                }
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                if let latestVersion = versions.first {
                                    deckVersionCard(latestVersion, isLatest: true)
                                }

                                if versions.count > 1 {
                                    let olderVersions = Array(versions.dropFirst())
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            isVersionHistoryExpanded.toggle()
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: isVersionHistoryExpanded ? "chevron.down" : "chevron.right")
                                                .font(.caption2.weight(.semibold))
                                            Text(isVersionHistoryExpanded
                                                 ? "Hide full history"
                                                 : "Show full history (\(olderVersions.count) older \(olderVersions.count == 1 ? "version" : "versions"))")
                                                .font(.caption.weight(.medium))
                                            Spacer()
                                        }
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 2)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if isVersionHistoryExpanded {
                                        ForEach(olderVersions) { version in
                                            deckVersionCard(version, isLatest: false)
                                        }
                                    }
                                }
                            }
                        }

                        Divider()

                        Text("Match History (\(deckMatches.count))")
                            .font(.headline)

                        if deckMatches.isEmpty {
                            Text("No matches played with this deck yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            LazyVStack(spacing: 6) {
                                ForEach(deckMatches) { match in
                                    Button {
                                        selectedMatchForDetail = match
                                    } label: {
                                        HStack(spacing: 8) {
                                            ResultBadge(result: match.result)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("vs \(match.opponentName)")
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                HStack(spacing: 6) {
                                                    if let onPlay = match.onPlay {
                                                        Text(onPlay ? "Play" : "Draw")
                                                    }
                                                    Text("\(match.turnCount) turns")
                                                    Text(FormatHelpers.duration(match.durationSeconds))
                                                    Text(match.startedAt.formatted(date: .abbreviated, time: .shortened))
                                                }
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            ManaPipsView(colors: match.opponentColors)
                                            Image(systemName: "chevron.right")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                        .padding(.vertical, 4)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    Divider()
                                }
                            }
                        }
                    }
                    .padding(16)
                }
                .frame(minWidth: 320)
                .onChange(of: summary.id, initial: true) { _, _ in
                    selectedVersionId = nil
                    isVersionHistoryExpanded = false
                    expandedCardIds = []
                    enrichingCardIds = []
                    versionAddedCards = [:]
                    versionRemovedCards = [:]
                }
                .onChange(of: isVersionHistoryExpanded) { _, expanded in
                    guard expanded else { return }
                    let versions = store.deckVersionsByDeckId[summary.id] ?? []
                    guard versions.count > 1 else { return }
                    Task {
                        var addedMap = versionAddedCards
                        var removedMap = versionRemovedCards
                        for v in versions.dropFirst() {
                            if Task.isCancelled { return }
                            if !v.addedCards.isEmpty && addedMap[v.id] == nil {
                                addedMap[v.id] = await store.resolveDiffCards(v.addedCards)
                            }
                            if !v.removedCards.isEmpty && removedMap[v.id] == nil {
                                removedMap[v.id] = await store.resolveDiffCards(v.removedCards)
                            }
                        }
                        if !Task.isCancelled {
                            versionAddedCards = addedMap
                            versionRemovedCards = removedMap
                        }
                    }
                }
                .sheet(item: $selectedMatchForDetail) { match in
                    MatchDetailInspectorView(store: store, match: match) {
                        selectedMatchForDetail = nil
                    }
                    .frame(minWidth: 440, minHeight: 500)
                }
                .task(id: "\(summary.id)-\(selectedVersionId ?? "latest")-\(store.decksById[summary.id]?.mainDeck.count ?? 0)-\(store.decksById[summary.id]?.commandZone.count ?? 0)-\((store.deckVersionsByDeckId[summary.id] ?? []).count)-\(store.cardDBStatus)") {
                    inferredDeckColors = []
                    let versions = store.deckVersionsByDeckId[summary.id] ?? []

                    // 1. Resolve the active deck's cards FIRST from local cache/DB so the list loads immediately
                    let activeRecord: DeckRecord?
                    if let selectedVersionId,
                       let ver = versions.first(where: { $0.id == selectedVersionId }) {
                        activeRecord = ver.asDeckRecord(colors: summary.colors)
                    } else {
                        activeRecord = store.decksById[summary.id]
                    }

                    if let record = activeRecord {
                        let initial = await store.resolveCardsForDeck(record)
                        if Task.isCancelled { return }
                        commandZoneCards = initial.commandZone
                        mainDeckCards = initial.main
                        sideboardCards = initial.sideboard
                        inferredDeckColors = collectColors(from: initial.commandZone + initial.main + initial.sideboard)
                    } else {
                        commandZoneCards = []
                        mainDeckCards = []
                        sideboardCards = []
                    }

                    // 2. Resolve diff cards for the latest version (older versions resolve lazily when expanded)
                    if let latest = versions.first {
                        var addedMap = versionAddedCards
                        var removedMap = versionRemovedCards
                        if !latest.addedCards.isEmpty && addedMap[latest.id] == nil {
                            addedMap[latest.id] = await store.resolveDiffCards(latest.addedCards)
                        }
                        if !latest.removedCards.isEmpty && removedMap[latest.id] == nil {
                            removedMap[latest.id] = await store.resolveDiffCards(latest.removedCards)
                        }
                        if !Task.isCancelled {
                            versionAddedCards = addedMap
                            versionRemovedCards = removedMap
                        }
                    }
                }
            } else {
                Text("Select a deck to view its card list and match history.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func matches(for summary: DeckSummary) -> [MatchRecord] {
        store.matches.filter { m in
            if !m.deckId.isEmpty && m.deckId == summary.id {
                return true
            }
            if summary.id == "name:\(m.deckName)" || (m.deckId.isEmpty && m.deckName == summary.name) {
                return true
            }
            return false
        }
    }

    private func deckStatTile(_ title: String, value: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.monospacedDigit().bold())
            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func deckVersionCard(_ version: DeckVersionRecord, isLatest: Bool) -> some View {
        let isSelected = selectedVersionId == version.id || (selectedVersionId == nil && isLatest)
        let added = versionAddedCards[version.id] ?? []
        let removed = versionRemovedCards[version.id] ?? []
        let addedTotal = version.addedCards.reduce(0) { $0 + $1.quantity }
        let removedTotal = version.removedCards.reduce(0) { $0 + $1.quantity }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("v\(version.versionNumber)")
                    .font(.caption.monospacedDigit().bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(isLatest ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.18), in: Capsule())

                if isLatest {
                    Text("Current")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }

                Text(version.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                if version.versionNumber == 1 && addedTotal == 0 && removedTotal == 0 {
                    Text("Initial list")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 6) {
                        if addedTotal > 0 {
                            Text("+\(addedTotal)")
                                .font(.caption2.monospacedDigit().bold())
                                .foregroundStyle(.green)
                        }
                        if removedTotal > 0 {
                            Text("-\(removedTotal)")
                                .font(.caption2.monospacedDigit().bold())
                                .foregroundStyle(.red)
                        }
                    }
                }
            }

            if !added.isEmpty || !removed.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(added) { item in
                        HStack(spacing: 6) {
                            Text("+\(item.quantity)x")
                                .font(.caption.monospacedDigit().bold())
                                .foregroundStyle(.green)
                                .frame(width: 28, alignment: .leading)
                            Text(item.displayName)
                                .font(.caption)
                            if item.section != .main {
                                Text("[\(item.section.label)]")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(removed) { item in
                        HStack(spacing: 6) {
                            Text("-\(item.quantity)x")
                                .font(.caption.monospacedDigit().bold())
                                .foregroundStyle(.red)
                                .frame(width: 28, alignment: .leading)
                            Text(item.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if item.section != .main {
                                Text("[\(item.section.label)]")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {
            selectedVersionId = isLatest ? nil : version.id
        }
    }

    private func groupedCards(_ cards: [ResolvedSeenCard], by mode: DeckGroupingMode) -> [DeckCardGroup] {
        switch mode {
        case .none:
            return [DeckCardGroup(id: "all", title: "All", cards: cards)]
        case .cardType:
            let order = ["Creatures", "Planeswalkers", "Battles", "Instants", "Sorceries", "Artifacts", "Enchantments", "Lands", "Other"]
            var buckets: [String: [ResolvedSeenCard]] = [:]
            for card in cards {
                let category = cardTypeCategory(for: card)
                buckets[category, default: []].append(card)
            }
            return order.compactMap { key in
                guard let items = buckets[key], !items.isEmpty else { return nil }
                return DeckCardGroup(id: "type-\(key)", title: key, cards: items)
            }
        case .manaValue:
            var buckets: [Int: [ResolvedSeenCard]] = [:]
            var lands: [ResolvedSeenCard] = []
            var unknown: [ResolvedSeenCard] = []

            for card in cards {
                let frontType = frontFaceType(for: card)
                if frontType.contains("land") {
                    lands.append(card)
                } else if let cmc = card.cardInfo?.cmc {
                    let bucket = min(Int(cmc), 7)
                    buckets[bucket, default: []].append(card)
                } else {
                    unknown.append(card)
                }
            }

            var groups: [DeckCardGroup] = []
            for mv in buckets.keys.sorted() {
                if let items = buckets[mv], !items.isEmpty {
                    let label = mv >= 7 ? "MV 7+" : "MV \(mv)"
                    groups.append(DeckCardGroup(id: "mv-\(mv)", title: label, cards: items))
                }
            }
            if !lands.isEmpty {
                groups.append(DeckCardGroup(id: "mv-lands", title: "Lands", cards: lands))
            }
            if !unknown.isEmpty {
                groups.append(DeckCardGroup(id: "mv-unknown", title: "Unknown", cards: unknown))
            }
            return groups
        }
    }

    private func frontFaceType(for card: ResolvedSeenCard) -> String {
        let full = card.cardInfo?.typeLine ?? ""
        return (full.components(separatedBy: " // ").first ?? full).lowercased()
    }

    private func cardTypeCategory(for card: ResolvedSeenCard) -> String {
        let t = frontFaceType(for: card)
        if t.contains("creature") { return "Creatures" }
        if t.contains("planeswalker") { return "Planeswalkers" }
        if t.contains("battle") { return "Battles" }
        if t.contains("instant") { return "Instants" }
        if t.contains("sorcery") { return "Sorceries" }
        if t.contains("artifact") { return "Artifacts" }
        if t.contains("enchantment") { return "Enchantments" }
        if t.contains("land") { return "Lands" }
        return "Other"
    }

    private func collectColors(from cards: [ResolvedSeenCard]) -> [ManaColor] {
        var colors: [ManaColor] = []
        for item in cards {
            for c in item.cardInfo?.colors ?? [] where !colors.contains(c) {
                colors.append(c)
            }
        }
        return colors
    }

    private func enrichCardIfNeeded(_ card: ResolvedSeenCard) {
        let needsDetails = (card.cardInfo == nil || card.cardInfo?.rulesText.isEmpty == true || card.cardInfo?.imageURL.isEmpty == true)
        guard needsDetails, !enrichingCardIds.contains(card.id) else { return }
        enrichingCardIds.insert(card.id)
        Task {
            let enriched = await store.enrichCard(card.grpId)
            enrichingCardIds.remove(card.id)
            guard let enriched else { return }
            let updated = ResolvedSeenCard(grpId: card.grpId, quantity: card.quantity, cardInfo: enriched)
            if let idx = commandZoneCards.firstIndex(where: { $0.id == card.id }) {
                commandZoneCards[idx] = updated
            }
            if let idx = mainDeckCards.firstIndex(where: { $0.id == card.id }) {
                mainDeckCards[idx] = updated
            }
            if let idx = sideboardCards.firstIndex(where: { $0.id == card.id }) {
                sideboardCards[idx] = updated
            }
        }
    }

    private func deckCardRow(_ card: ResolvedSeenCard, isCommander: Bool = false) -> some View {
        let isExpanded = expandedCardIds.contains(card.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if isExpanded {
                        expandedCardIds.remove(card.id)
                    } else {
                        expandedCardIds.insert(card.id)
                        enrichCardIfNeeded(card)
                    }
                }
            } label: {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    Text("\(card.quantity)x")
                        .font(.caption.monospacedDigit().bold())
                        .foregroundStyle(.secondary)
                    Text(card.displayName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer()
                    if let mana = card.cardInfo?.manaCost, !mana.isEmpty {
                        ManaCostView(manaCost: mana, size: 15)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                    .padding(.horizontal, 8)

                HStack(alignment: .top, spacing: 12) {
                    Button {
                        previewedCardId = card.id
                    } label: {
                        cardThumbnail(urlString: card.cardInfo?.imageURL ?? "", width: 112, height: 156)
                    }
                    .buttonStyle(.plain)
                    .popover(
                        isPresented: Binding(
                            get: { previewedCardId == card.id },
                            set: { if !$0 { previewedCardId = nil } }
                        ),
                        arrowEdge: .leading
                    ) {
                        cardPreviewPopover(card)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        if let typeLine = card.cardInfo?.typeLine, !typeLine.isEmpty {
                            Text(typeLine)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        if let rules = card.cardInfo?.rulesText, !rules.isEmpty {
                            Text(rules)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        } else if enrichingCardIds.contains(card.id) {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Loading card details...")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("No rules text available.")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .italic()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (isCommander ? Color.orange.opacity(0.12) : Color.secondary.opacity(0.08)),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isCommander ? Color.orange.opacity(0.35) : Color.clear, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func cardThumbnail(urlString: String, width: CGFloat, height: CGFloat) -> some View {
        if let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                case .failure:
                    cardImagePlaceholder
                case .empty:
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary.opacity(0.4))
                @unknown default:
                    cardImagePlaceholder
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            cardImagePlaceholder
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }

    private var cardImagePlaceholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(.quaternary.opacity(0.5))
            Image(systemName: "photo")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func cardPreviewPopover(_ card: ResolvedSeenCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            cardThumbnail(urlString: card.cardInfo?.imageURL ?? "", width: 240, height: 335)

            Text(card.displayName)
                .font(.headline)

            if let typeLine = card.cardInfo?.typeLine, !typeLine.isEmpty {
                Text(typeLine)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            if let rules = card.cardInfo?.rulesText, !rules.isEmpty {
                ScrollView {
                    Text(rules)
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 140)
            }
        }
        .padding(14)
        .frame(width: 268)
    }
}

// MARK: - Opponents Tab

private struct OpponentsTabView: View {
    @ObservedObject var store: TrackerStore
    @State private var searchText = ""
    @State private var onlyRepeatOpponents = false
    @State private var selectedOpponentId: String?
    @State private var selectedOppDeckId: String?
    @State private var selectedMatchForDetail: MatchRecord?
    @State private var resolvedCommanders: [String: [ResolvedSeenCard]] = [:]
    @State private var resolvedDeckCards: [String: [ResolvedSeenCard]] = [:]
    @State private var editingDeckId: String?
    @State private var deckNameDraft = ""
    @State private var deckNotesDraft = ""
    @State private var noteDraft = ""
    @State private var tagsDraft = ""

    private var repeatOpponentCount: Int {
        store.opponents.filter { $0.totalMatches > 1 }.count
    }

    private var filteredOpponents: [OpponentSummary] {
        let base = onlyRepeatOpponents
            ? store.opponents.filter { $0.totalMatches > 1 }
            : store.opponents
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return base }
        return base.filter {
            $0.opponent.displayName.lowercased().contains(q)
            || $0.opponent.notes.lowercased().contains(q)
            || $0.opponent.tags.joined(separator: " ").lowercased().contains(q)
            || $0.decks.contains(where: { $0.deck.name.lowercased().contains(q) })
        }
    }

    private var selectedOpponent: OpponentSummary? {
        filteredOpponents.first { $0.id == selectedOpponentId } ?? filteredOpponents.first
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Search opponents, decks, notes, tags...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Toggle("Played more than once (\(repeatOpponentCount))", isOn: $onlyRepeatOpponents)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        Spacer()
                        Text("\(filteredOpponents.count) shown")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                Divider()

                List(filteredOpponents, selection: $selectedOpponentId) { summary in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.opponent.displayName)
                                .font(.subheadline.weight(.semibold))
                            HStack(spacing: 6) {
                                if summary.deckCount > 0 {
                                    Text("\(summary.deckCount) \(summary.deckCount == 1 ? "deck" : "decks")")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                                if !summary.opponent.notes.isEmpty {
                                    Text("• \(summary.opponent.notes)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        Spacer()
                        ManaPipsView(colors: summary.recentColors)
                        Text("\(summary.wins)-\(summary.losses)")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .frame(width: 44, alignment: .trailing)
                    }
                    .padding(.vertical, 3)
                    .tag(summary.id)
                }
            }
            .frame(minWidth: 380)

            if let summary = selectedOpponent {
                let allOppMatches = store.matches.filter { $0.opponentId == summary.id }
                let filteredOppMatches = selectedOppDeckId == nil
                    ? allOppMatches
                    : allOppMatches.filter { $0.opponentDeckId == selectedOppDeckId }
                let deckNameById = Dictionary(uniqueKeysWithValues: summary.decks.map { ($0.id, $0.deck.name) })

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(summary.opponent.displayName)
                                    .font(.title2.bold())
                                Text("Last seen \(summary.opponent.lastSeenAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            ManaPipsView(colors: summary.recentColors)
                        }

                        HStack(spacing: 10) {
                            oppStatTile("Record", value: "\(summary.wins)W - \(summary.losses)L")
                            oppStatTile("Win %", value: (summary.wins + summary.losses) > 0 ? FormatHelpers.percent(summary.winRate) : "—")
                            oppStatTile("On Play", value: FormatHelpers.optionalPercent(summary.playWinRate))
                            oppStatTile("On Draw", value: FormatHelpers.optionalPercent(summary.drawWinRate))
                            oppStatTile("Decks", value: "\(summary.deckCount)")
                        }

                        Divider()

                        HStack {
                            Text("Opponent Decks (\(summary.decks.count))")
                                .font(.headline)
                            Spacer()
                            if selectedOppDeckId != nil {
                                Button("Show All Matches") {
                                    selectedOppDeckId = nil
                                }
                                .font(.caption)
                                .buttonStyle(.link)
                            }
                        }

                        if summary.decks.isEmpty {
                            Text("No opponent decks tracked yet.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(summary.decks) { deckSummary in
                                    opponentDeckCard(deckSummary)
                                }
                            }
                        }

                        Divider()

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Tags (comma separated)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TextField("e.g. Control, Aggro, Mythic", text: $tagsDraft)
                                .textFieldStyle(.roundedBorder)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Opponent Scouting Notes")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TextEditor(text: $noteDraft)
                                .font(.body)
                                .frame(minHeight: 75)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
                        }

                        HStack {
                            Spacer()
                            Button("Save Opponent Info") {
                                let tags = tagsDraft
                                    .split(separator: ",")
                                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                    .filter { !$0.isEmpty }
                                Task {
                                    await store.updateOpponentNotes(id: summary.id, notes: noteDraft, tags: tags)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }

                        Divider()

                        HStack {
                            if let activeDeckId = selectedOppDeckId, let name = deckNameById[activeDeckId] {
                                Text("Matches vs \(name) (\(filteredOppMatches.count))")
                                    .font(.headline)
                            } else {
                                Text("Match History vs \(summary.opponent.displayName) (\(filteredOppMatches.count))")
                                    .font(.headline)
                            }
                            Spacer()
                        }

                        ForEach(filteredOppMatches) { m in
                            Button {
                                selectedMatchForDetail = m
                            } label: {
                                HStack(spacing: 8) {
                                    ResultBadge(result: m.result)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Your \(m.deckName)")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                        HStack(spacing: 6) {
                                            if let oppDeckName = deckNameById[m.opponentDeckId] {
                                                Text("vs \(oppDeckName)")
                                            }
                                            if let onPlay = m.onPlay {
                                                Text("• \(onPlay ? "Play" : "Draw")")
                                            }
                                            Text("• \(m.format)")
                                        }
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    ManaPipsView(colors: m.opponentColors)
                                    Text(m.startedAt, style: .date)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .popover(
                                isPresented: Binding(
                                    get: { selectedMatchForDetail?.id == m.id },
                                    set: { if !$0 { selectedMatchForDetail = nil } }
                                ),
                                arrowEdge: .leading
                            ) {
                                MatchDetailInspectorView(store: store, match: m) {
                                    selectedMatchForDetail = nil
                                }
                                .frame(width: 440, height: 520)
                            }
                            .contextMenu {
                                if !summary.decks.isEmpty {
                                    Menu("Assign to Opponent Deck") {
                                        ForEach(summary.decks) { d in
                                            Button(d.deck.name) {
                                                Task { await store.assignMatch(m.id, toOpponentDeckId: d.id) }
                                            }
                                        }
                                    }
                                }
                                Button("Split into New Opponent Deck") {
                                    Task {
                                        await store.createOpponentDeck(
                                            opponentId: summary.id,
                                            name: "",
                                            format: m.format,
                                            colors: m.opponentColors,
                                            commanderCardIds: m.opponentCommanderCardIds,
                                            seenCardIds: m.opponentSeenCardIds,
                                            assignMatchId: m.id
                                        )
                                    }
                                }
                            }
                            Divider()
                        }
                    }
                    .padding(16)
                }
                .frame(minWidth: 340)
                .onChange(of: summary.id, initial: true) { _, _ in
                    noteDraft = summary.opponent.notes
                    tagsDraft = summary.opponent.tags.joined(separator: ", ")
                    selectedOppDeckId = nil
                    editingDeckId = nil
                    selectedMatchForDetail = nil
                }
                .task(id: "\(summary.id)-\(summary.decks.map { "\($0.id):\($0.deck.commanderCardIds.count):\($0.deck.seenCardIds.count)" }.joined(separator: ","))") {
                    var resolvedCmd: [String: [ResolvedSeenCard]] = [:]
                    var resolved: [String: [ResolvedSeenCard]] = [:]
                    for deckSummary in summary.decks {
                        resolvedCmd[deckSummary.id] = await store.resolveCards(forCardIds: deckSummary.deck.commanderCardIds)
                        resolved[deckSummary.id] = await store.resolveCards(forCardIds: deckSummary.deck.seenCardIds)
                    }
                    resolvedCommanders = resolvedCmd
                    resolvedDeckCards = resolved
                }
            } else {
                Text("Select an opponent to view their decks, scouting notes, and matchup history.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func opponentDeckCard(_ deckSummary: OpponentDeckSummary) -> some View {
        let isSelected = selectedOppDeckId == deckSummary.id
        let isEditing = editingDeckId == deckSummary.id
        let commanders = resolvedCommanders[deckSummary.id] ?? []
        let cards = resolvedDeckCards[deckSummary.id] ?? []

        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                ManaPipsView(colors: deckSummary.deck.colors)
                VStack(alignment: .leading, spacing: 2) {
                    Text(deckSummary.deck.name)
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 8) {
                        Text("\(deckSummary.wins)W - \(deckSummary.losses)L (\(FormatHelpers.percent(deckSummary.winRate)))")
                        if let playWR = deckSummary.playWinRate {
                            Text("Play: \(FormatHelpers.percent(playWR))")
                        }
                        if let drawWR = deckSummary.drawWinRate {
                            Text("Draw: \(FormatHelpers.percent(drawWR))")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer()

                Button {
                    if isEditing {
                        editingDeckId = nil
                    } else {
                        deckNameDraft = deckSummary.deck.name
                        deckNotesDraft = deckSummary.deck.notes
                        editingDeckId = deckSummary.id
                    }
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .help("Rename or add notes for this opponent deck")
            }

            if !commanders.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "crown.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text("Commander: \(commanders.map(\.displayName).joined(separator: " & "))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            if isEditing {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Deck name", text: $deckNameDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    TextField("Deck notes (e.g. runs 4x Sunfall, sideboards Rest in Peace)", text: $deckNotesDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    HStack {
                        Spacer()
                        Button("Cancel") {
                            editingDeckId = nil
                        }
                        .font(.caption)
                        .buttonStyle(.plain)
                        Button("Save") {
                            let id = deckSummary.id
                            let name = deckNameDraft
                            let notes = deckNotesDraft
                            editingDeckId = nil
                            Task {
                                await store.updateOpponentDeck(id: id, name: name, notes: notes)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
                .padding(.top, 4)
            } else if !deckSummary.deck.notes.isEmpty {
                Text(deckSummary.deck.notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !cards.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(cards) { card in
                            Text(card.displayName)
                                .font(.caption2)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.quaternary.opacity(0.6), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(
            isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture {
            selectedOppDeckId = isSelected ? nil : deckSummary.id
        }
    }

    private func oppStatTile(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Opposing Commanders Tab

private enum CommanderSortOption: String, CaseIterable, Identifiable {
    case mostPlayed = "Most Played"
    case winRate = "Win %"
    case recent = "Recent"
    case name = "Name"

    var id: String { rawValue }
}

private struct OpposingCommanderSummary: Identifiable {
    let id: String
    let commanderCardIds: [Int]
    let name: String
    let colors: [ManaColor]
    let matches: [MatchRecord]
    let wins: Int
    let losses: Int
    let draws: Int
    let playWins: Int
    let playLosses: Int
    let drawWins: Int
    let drawLosses: Int
    let uniqueOpponents: Int
    let longestWinStreakInfo: StreakInfo
    let longestLossStreakInfo: StreakInfo
    let lastPlayedAt: Date?

    var totalMatches: Int { matches.count }
    var totalDecided: Int { wins + losses }
    var playTotal: Int { playWins + playLosses }
    var drawTotal: Int { drawWins + drawLosses }

    var winRate: Double {
        guard totalDecided > 0 else { return 0 }
        return Double(wins) / Double(totalDecided)
    }

    var playWinRate: Double? {
        guard playTotal > 0 else { return nil }
        return Double(playWins) / Double(playTotal)
    }

    var drawWinRate: Double? {
        guard drawTotal > 0 else { return nil }
        return Double(drawWins) / Double(drawTotal)
    }
}

private struct OpposingCommandersTabView: View {
    @ObservedObject var store: TrackerStore
    @State private var searchText = ""
    @State private var sortOption: CommanderSortOption = .mostPlayed
    @State private var onlyMultipleMatches = false
    @State private var selectedCommanderId: String?
    @State private var selectedMatchForDetail: MatchRecord?
    @State private var commanderCardMap: [Int: CardInfo] = [:]
    @State private var enrichedSelectedCards: [ResolvedSeenCard] = []

    private var allCommanderIds: [Int] {
        var ids = Set<Int>()
        for match in store.matches where !match.opponentCommanderCardIds.isEmpty {
            ids.formUnion(match.opponentCommanderCardIds)
        }
        return ids.sorted()
    }

    private var summaries: [OpposingCommanderSummary] {
        var grouped: [String: (ids: [Int], matches: [MatchRecord])] = [:]
        for match in store.matches where !match.opponentCommanderCardIds.isEmpty {
            let sortedIds = match.opponentCommanderCardIds.sorted()
            let key = sortedIds.map(String.init).joined(separator: ",")
            var entry = grouped[key] ?? (ids: sortedIds, matches: [])
            entry.matches.append(match)
            grouped[key] = entry
        }

        return grouped.map { key, entry in
            let sortedNewest = entry.matches.sorted { $0.startedAt > $1.startedAt }
            let sortedOldest = sortedNewest.reversed()

            var wins = 0
            var losses = 0
            var draws = 0
            var playWins = 0
            var playLosses = 0
            var drawWins = 0
            var drawLosses = 0
            var opponentKeys = Set<String>()
            var colors: [ManaColor] = []

            var curWinLen = 0
            var curWinStart: Date?
            var bestWin = StreakInfo.empty

            var curLossLen = 0
            var curLossStart: Date?
            var bestLoss = StreakInfo.empty

            for cmdId in entry.ids {
                for c in commanderCardMap[cmdId]?.colorIdentity ?? [] where !colors.contains(c) {
                    colors.append(c)
                }
            }

            for m in sortedOldest {
                let oppKey = m.opponentId.isEmpty ? m.opponentName.lowercased() : m.opponentId
                opponentKeys.insert(oppKey)

                if colors.isEmpty {
                    for c in m.opponentColors where !colors.contains(c) {
                        colors.append(c)
                    }
                }

                switch m.result {
                case .win:
                    wins += 1
                    if m.onPlay == true { playWins += 1 }
                    else if m.onPlay == false { drawWins += 1 }

                    if curWinLen == 0 { curWinStart = m.startedAt }
                    curWinLen += 1
                    if curWinLen > bestWin.length {
                        bestWin = StreakInfo(length: curWinLen, startDate: curWinStart, endDate: m.startedAt)
                    }
                    curLossLen = 0
                    curLossStart = nil
                case .loss:
                    losses += 1
                    if m.onPlay == true { playLosses += 1 }
                    else if m.onPlay == false { drawLosses += 1 }

                    if curLossLen == 0 { curLossStart = m.startedAt }
                    curLossLen += 1
                    if curLossLen > bestLoss.length {
                        bestLoss = StreakInfo(length: curLossLen, startDate: curLossStart, endDate: m.startedAt)
                    }
                    curWinLen = 0
                    curWinStart = nil
                case .draw:
                    draws += 1
                    curWinLen = 0
                    curWinStart = nil
                    curLossLen = 0
                    curLossStart = nil
                case .incomplete:
                    break
                }
            }

            let resolvedNames = entry.ids.compactMap { id -> String? in
                guard let name = commanderCardMap[id]?.name, !name.isEmpty else { return nil }
                return name
            }
            let displayName = resolvedNames.isEmpty ? "Unknown Commander" : resolvedNames.joined(separator: " / ")

            return OpposingCommanderSummary(
                id: key,
                commanderCardIds: entry.ids,
                name: displayName,
                colors: colors,
                matches: sortedNewest,
                wins: wins,
                losses: losses,
                draws: draws,
                playWins: playWins,
                playLosses: playLosses,
                drawWins: drawWins,
                drawLosses: drawLosses,
                uniqueOpponents: opponentKeys.count,
                longestWinStreakInfo: bestWin,
                longestLossStreakInfo: bestLoss,
                lastPlayedAt: sortedNewest.first?.startedAt
            )
        }
    }

    private var filteredSummaries: [OpposingCommanderSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = summaries.filter { item in
            let repeatOK = !onlyMultipleMatches || item.totalMatches > 1
            if !repeatOK { return false }
            if q.isEmpty { return true }
            return item.name.lowercased().contains(q)
                || item.matches.contains { $0.opponentName.lowercased().contains(q) }
        }

        switch sortOption {
        case .mostPlayed:
            return filtered.sorted {
                if $0.totalMatches != $1.totalMatches { return $0.totalMatches > $1.totalMatches }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .winRate:
            return filtered.sorted {
                if $0.winRate != $1.winRate { return $0.winRate > $1.winRate }
                return $0.totalMatches > $1.totalMatches
            }
        case .recent:
            return filtered.sorted {
                ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast)
            }
        case .name:
            return filtered.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    private var selectedSummary: OpposingCommanderSummary? {
        filteredSummaries.first { $0.id == selectedCommanderId } ?? filteredSummaries.first
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 8) {
                    HStack {
                        TextField("Search commander or opponent...", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                        Picker("Sort", selection: $sortOption) {
                            ForEach(CommanderSortOption.allCases) { opt in
                                Text(opt.rawValue).tag(opt)
                            }
                        }
                        .frame(width: 130)
                    }

                    HStack {
                        Toggle("Faced more than once", isOn: $onlyMultipleMatches)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        Spacer()
                        Text("\(filteredSummaries.count) \(filteredSummaries.count == 1 ? "commander" : "commanders")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)

                Divider()

                if filteredSummaries.isEmpty {
                    VStack(spacing: 8) {
                        Text(summaries.isEmpty ? "No opposing commanders recorded yet" : "No matching commanders")
                            .font(.headline)
                        Text("Play Brawl or Competitive Brawl matches in MTG Arena to aggregate stats by opposing commander.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Table(filteredSummaries, selection: $selectedCommanderId) {
                        TableColumn("Commander") { item in
                            HStack(spacing: 8) {
                                ManaPipsView(colors: item.colors)
                                Text(item.name)
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                            }
                        }
                        .width(min: 200, ideal: 280)
                        TableColumn("Matches") { item in
                            Text("\(item.totalMatches)")
                                .monospacedDigit()
                        }
                        .width(min: 52, ideal: 58, max: 72)
                        TableColumn("Record") { item in
                            Text("\(item.wins)W - \(item.losses)L")
                                .monospacedDigit()
                        }
                        .width(min: 62, ideal: 68, max: 85)
                        TableColumn("Win %") { item in
                            Text(item.totalDecided > 0 ? FormatHelpers.percent(item.winRate) : "—")
                                .monospacedDigit()
                                .foregroundStyle(item.winRate >= 0.5 ? .green : .secondary)
                        }
                        .width(min: 54, ideal: 60, max: 76)
                        TableColumn("Opponents") { item in
                            Text("\(item.uniqueOpponents)")
                                .monospacedDigit()
                        }
                        .width(min: 62, ideal: 68, max: 84)
                    }
                }
            }
            .frame(minWidth: 460)
            .task(id: "\(store.matches.count)-\(store.cardDBStatus)") {
                let ids = allCommanderIds.filter { commanderCardMap[$0] == nil }
                guard !ids.isEmpty else { return }
                let resolved = await store.resolveCards(forCardIds: ids)
                var updated = commanderCardMap
                for item in resolved {
                    if let info = item.cardInfo {
                        updated[item.grpId] = info
                    }
                }
                commanderCardMap = updated
            }

            if let summary = selectedSummary {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Image(systemName: "crown.fill")
                                        .foregroundStyle(.orange)
                                    Text(summary.name)
                                        .font(.title2.bold())
                                }
                                HStack(spacing: 8) {
                                    Text("\(summary.totalMatches) \(summary.totalMatches == 1 ? "match" : "matches")")
                                    Text("• \(summary.uniqueOpponents) \(summary.uniqueOpponents == 1 ? "opponent" : "opponents")")
                                    if let last = summary.lastPlayedAt {
                                        Text("• Last faced \(last.formatted(date: .abbreviated, time: .omitted))")
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()
                            ManaPipsView(colors: summary.colors)
                        }

                        if !enrichedSelectedCards.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(enrichedSelectedCards) { card in
                                    HStack(alignment: .top, spacing: 12) {
                                        commanderCardImage(urlString: card.cardInfo?.imageURL ?? "")
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(spacing: 6) {
                                                Text(card.displayName)
                                                    .font(.subheadline.weight(.semibold))
                                                Spacer()
                                                if let mana = card.cardInfo?.manaCost, !mana.isEmpty {
                                                    ManaCostView(manaCost: mana, size: 14)
                                                }
                                            }
                                            if let typeLine = card.cardInfo?.typeLine, !typeLine.isEmpty {
                                                Text(typeLine)
                                                    .font(.caption.weight(.medium))
                                                    .foregroundStyle(.secondary)
                                            }
                                            if let rules = card.cardInfo?.rulesText, !rules.isEmpty {
                                                Text(rules)
                                                    .font(.caption)
                                                    .foregroundStyle(.primary)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
                                    )
                                }
                            }
                        }

                        HStack(spacing: 10) {
                            statTile("Record", value: "\(summary.wins)W - \(summary.losses)L")
                            statTile("Win %", value: summary.totalDecided > 0 ? FormatHelpers.percent(summary.winRate) : "—")
                            statTile(
                                "On Play",
                                value: FormatHelpers.optionalPercent(summary.playWinRate),
                                subtitle: summary.playTotal > 0 ? "\(summary.playWins)W - \(summary.playLosses)L (\(summary.playTotal))" : "No games"
                            )
                            statTile(
                                "On Draw",
                                value: FormatHelpers.optionalPercent(summary.drawWinRate),
                                subtitle: summary.drawTotal > 0 ? "\(summary.drawWins)W - \(summary.drawLosses)L (\(summary.drawTotal))" : "No games"
                            )
                        }

                        HStack(spacing: 10) {
                            statTile(
                                "Longest Win Streak",
                                value: summary.longestWinStreakInfo.length > 0 ? "\(summary.longestWinStreakInfo.length)W" : "—",
                                subtitle: FormatHelpers.streakDateSubtitle(summary.longestWinStreakInfo, fallback: "No wins yet")
                            )
                            statTile(
                                "Longest Loss Streak",
                                value: summary.longestLossStreakInfo.length > 0 ? "\(summary.longestLossStreakInfo.length)L" : "—",
                                subtitle: FormatHelpers.streakDateSubtitle(summary.longestLossStreakInfo, fallback: "No losses yet")
                            )
                        }

                        Divider()

                        Text("Match History vs \(summary.name) (\(summary.matches.count))")
                            .font(.headline)

                        LazyVStack(spacing: 6) {
                            ForEach(summary.matches) { match in
                                Button {
                                    selectedMatchForDetail = match
                                } label: {
                                    HStack(spacing: 8) {
                                        ResultBadge(result: match.result)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(match.deckName) vs \(match.opponentName)")
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            HStack(spacing: 6) {
                                                Text(match.format)
                                                if let onPlay = match.onPlay {
                                                    Text("• \(onPlay ? "Play" : "Draw")")
                                                }
                                                Text("• \(match.turnCount) turns")
                                                Text("• \(FormatHelpers.duration(match.durationSeconds))")
                                            }
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(match.startedAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                        Image(systemName: "chevron.right")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .popover(
                                    isPresented: Binding(
                                        get: { selectedMatchForDetail?.id == match.id },
                                        set: { if !$0 { selectedMatchForDetail = nil } }
                                    ),
                                    arrowEdge: .leading
                                ) {
                                    MatchDetailInspectorView(store: store, match: match) {
                                        selectedMatchForDetail = nil
                                    }
                                    .frame(width: 440, height: 520)
                                }
                                Divider()
                            }
                        }
                    }
                    .padding(16)
                }
                .frame(minWidth: 360)
                .onChange(of: summary.id, initial: true) { _, _ in
                    selectedMatchForDetail = nil
                }
                .task(id: summary.id) {
                    var resolved: [ResolvedSeenCard] = []
                    for cmdId in summary.commanderCardIds {
                        let initial = await store.resolveCards(forCardIds: [cmdId]).first
                        let needsEnrich = (initial?.cardInfo == nil || initial?.cardInfo?.rulesText.isEmpty == true || initial?.cardInfo?.imageURL.isEmpty == true)
                        if needsEnrich, let enriched = await store.enrichCard(cmdId) {
                            resolved.append(ResolvedSeenCard(grpId: cmdId, quantity: 1, cardInfo: enriched))
                        } else if let initial {
                            resolved.append(initial)
                        }
                    }
                    if !Task.isCancelled {
                        enrichedSelectedCards = resolved
                    }
                }
            } else {
                Text("Select a commander to view aggregate stats and match history.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func statTile(_ title: String, value: String, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
            if let subtitle {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func commanderCardImage(urlString: String) -> some View {
        if let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                case .failure, .empty:
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.quaternary.opacity(0.5))
                        .overlay(Image(systemName: "photo").foregroundStyle(.tertiary))
                @unknown default:
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.quaternary.opacity(0.5))
                }
            }
            .frame(width: 96, height: 134)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(.quaternary.opacity(0.5))
                .frame(width: 96, height: 134)
                .overlay(Image(systemName: "photo").foregroundStyle(.tertiary))
        }
    }
}

// MARK: - Settings & Tools Tab

private struct SettingsTabView: View {
    @ObservedObject var store: TrackerStore

    @State private var importMessage = ""
    @State private var backupMessage = ""

    var body: some View {
        Form {
            Section("Local Database") {
                LabeledContent("Database Size") {
                    Text(store.databaseSizeText)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Database Path") {
                    HStack(spacing: 8) {
                        Text(store.database.databasePath)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Reveal") {
                            let url = URL(fileURLWithPath: store.database.databasePath)
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        .fixedSize()
                    }
                }
                LabeledContent("Daily Backups") {
                    Text(store.backupSummaryText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)], alignment: .leading, spacing: 10) {
                    Button("Back Up Now") {
                        Task {
                            backupMessage = await store.createBackupNow()
                        }
                    }
                    .fixedSize()

                    Button("Open Backups Folder") {
                        let url = store.database.backupsDirectoryURL
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                    .fixedSize()
                }
                if !backupMessage.isEmpty {
                    Text(backupMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("MTGA Player.log & Card Database") {
                LabeledContent("Log Watcher Status") {
                    Text(store.watcherStatus.label)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Raw Log Archive") {
                    HStack(spacing: 8) {
                        Text(store.logArchiveSummaryText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Open Logs Folder") {
                            let url = store.logArchiveDirectoryURL
                            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(url)
                        }
                        .fixedSize()
                    }
                }
                LabeledContent("Log Path") {
                    HStack(spacing: 8) {
                        Text(store.overlaySettings.customLogPath.isEmpty ? ArenaPaths.defaultPlayerLogURL.path : store.overlaySettings.customLogPath)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose...") { chooseLogFile() }
                            .fixedSize()
                        if !store.overlaySettings.customLogPath.isEmpty {
                            Button("Default") { store.updateLogPath("") }
                                .fixedSize()
                        }
                    }
                }

                LabeledContent("Card Database Status") {
                    Text(store.cardDBStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Allow Scryfall API Fallback for Unknown grpIds", isOn: $store.overlaySettings.allowScryfallFallback)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), alignment: .leading)], alignment: .leading, spacing: 10) {
                    Button("Reload MTGA Card Database") {
                        Task { await store.reloadCardDatabase() }
                    }
                    .fixedSize()

                    Button("Choose Custom Raw_CardDatabase...") {
                        chooseCardDBFile()
                    }
                    .fixedSize()
                }
            }

            Section("Testing & Import Tools") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), alignment: .leading)], alignment: .leading, spacing: 10) {
                    Button("Simulate Live Match") {
                        Task { await store.simulateLiveMatch() }
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()

                    Button("Load Sample Match History") {
                        Task { await store.loadSampleHistory() }
                    }
                    .fixedSize()

                    Button("Import Player.log File...") {
                        importExistingLogFile()
                    }
                    .fixedSize()

                    Button("Re-scan Current Player.log") {
                        Task {
                            do {
                                try await store.rescanCurrentLog()
                                importMessage = "Re-scanned current Player.log."
                            } catch {
                                importMessage = "Re-scan failed: \(error.localizedDescription)"
                            }
                        }
                    }
                    .fixedSize()
                }
                if !importMessage.isEmpty {
                    Text(importMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Tip: In MTG Arena, enable Options → Account → Detailed Logs (Plugin Support) so live matches, decks, and opponents write to Player.log.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    private func chooseLogFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Select MTGA Player.log"
        if panel.runModal() == .OK, let url = panel.url {
            store.updateLogPath(url.path)
        }
    }

    private func chooseCardDBFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Select MTGA Raw_CardDatabase_*.mtga"
        if panel.runModal() == .OK, let url = panel.url {
            store.overlaySettings.customCardDBPath = url.path
            Task { await store.reloadCardDatabase() }
        }
    }

    private func importExistingLogFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Import MTGA Player.log"
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                do {
                    try await store.importLogFile(at: url)
                    importMessage = "Imported \(url.lastPathComponent)."
                } catch {
                    importMessage = "Import failed: \(error.localizedDescription)"
                }
            }
        }
    }
}
