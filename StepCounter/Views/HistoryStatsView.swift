import Charts
import Foundation
import SwiftData
import SwiftUI

private enum StatsRange: String, CaseIterable, Identifiable {
    case sevenDays = "近 7 天"
    case thirtyDays = "近 30 天"

    var id: String { rawValue }

    var dayCount: Int {
        switch self {
        case .sevenDays: return 7
        case .thirtyDays: return 30
        }
    }
}

private struct ChartDayItem: Identifiable {
    let dateKey: String
    let date: Date
    let steps: Int
    let distanceMeters: Double

    var id: String { dateKey }

    var distanceKilometers: Double {
        distanceMeters / 1000.0
    }
}

struct HistoryStatsView: View {
    @Environment(PedometerManager.self) private var manager
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \DailyStepRecord.date, order: .forward)
    private var dailyRecords: [DailyStepRecord]

    @Query(sort: \WalkSession.startDate, order: .reverse)
    private var walkSessions: [WalkSession]

    @State private var selectedRange: StatsRange = .sevenDays
    @State private var selectedDate: Date?

    private var chartItems: [ChartDayItem] {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: .now)
        let todayKey = DailyStepRecord.makeDateKey(for: todayStart)
        let recordByKey = Dictionary(uniqueKeysWithValues: dailyRecords.map { ($0.dateKey, $0) })

        return (0..<selectedRange.dayCount).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: todayStart) else {
                return nil
            }
            let key = DailyStepRecord.makeDateKey(for: date)
            let record = recordByKey[key]
            var steps = record?.steps ?? 0
            var distance = record?.distanceMeters ?? 0

            if key == todayKey {
                steps = max(steps, manager.todaySteps)
                distance = max(distance, manager.todayDistanceMeters)
            }

            return ChartDayItem(
                dateKey: key,
                date: date,
                steps: steps,
                distanceMeters: distance
            )
        }
    }

    private var selectedItem: ChartDayItem? {
        guard let selectedDate else { return nil }
        let key = DailyStepRecord.makeDateKey(for: selectedDate)
        return chartItems.first(where: { $0.dateKey == key })
    }

    private var averageSteps: Int {
        guard !chartItems.isEmpty else { return 0 }
        let total = chartItems.reduce(0) { $0 + $1.steps }
        return Int((Double(total) / Double(chartItems.count)).rounded())
    }

    private var bestDay: ChartDayItem? {
        chartItems.max(by: { $0.steps < $1.steps })
    }

    private var goalAchievedDays: Int {
        chartItems.filter { $0.steps >= manager.dailyGoal }.count
    }

    private var yAxisUpperBound: Int {
        let maxSteps = chartItems.map(\.steps).max() ?? 0
        let baseline = max(maxSteps, manager.dailyGoal, 2000)
        return Int(Double(baseline) * 1.15)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("统计周期", selection: $selectedRange) {
                        ForEach(StatsRange.allCases) { range in
                            Text(range.rawValue).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedRange) { _, _ in
                        selectedDate = nil
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                Section {
                    chartSectionContent
                        .padding(.vertical, 6)
                }

                Section("周期统计") {
                    summaryMetricsGrid
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                Section {
                    if walkSessions.isEmpty {
                        ContentUnavailableView(
                            "暂无散步记录",
                            systemImage: "figure.walk",
                            description: Text("在“今日散步”中点击“开始散步”，结束后会在此保存记录。")
                        )
                        .padding(.vertical, 16)
                    } else {
                        ForEach(walkSessions) { session in
                            walkSessionRow(session)
                        }
                        .onDelete(perform: deleteSessions)
                    }
                } header: {
                    HStack {
                        Text("单次散步历史")
                        Spacer()
                        if !walkSessions.isEmpty {
                            Text("共 \(walkSessions.count) 次")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #endif
            .navigationTitle("历史统计")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await manager.syncLastSevenDays(modelContext: modelContext)
                        }
                    } label: {
                        if manager.isSyncingHistory {
                            ProgressView()
                        } else {
                            Label("同步近 7 天", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(manager.isSyncingHistory)
                }
            }
        }
    }

    // MARK: - Chart Section

    private var chartSectionContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                if let item = selectedItem {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.date, format: .dateTime.month().day().weekday(.abbreviated))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(item.steps.formatted(.number)) 步")
                                .font(.title2.weight(.bold).monospacedDigit())
                            Text(String(format: "%.2f km", item.distanceKilometers))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(selectedRange.rawValue)每日步数")
                            .font(.headline)
                        Text("点击或拖动柱状图可查看单日详情")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                HStack(spacing: 10) {
                    legendDot(color: .green, label: "达标")
                    legendDot(color: .teal.opacity(0.65), label: "未达标")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Chart {
                ForEach(chartItems) { item in
                    let isAchieved = item.steps >= manager.dailyGoal
                    let isDimmed = selectedItem != nil && selectedItem?.id != item.id

                    BarMark(
                        x: .value("日期", item.date, unit: .day),
                        y: .value("步数", item.steps)
                    )
                    .foregroundStyle(isAchieved ? Color.green : Color.teal.opacity(0.65))
                    .opacity(isDimmed ? 0.35 : 1.0)
                    .cornerRadius(selectedRange == .sevenDays ? 6 : 3)
                }

                RuleMark(y: .value("每日目标", manager.dailyGoal))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .foregroundStyle(Color.orange.opacity(0.85))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("目标 \(manager.dailyGoal.formatted(.number))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
            }
            .chartYScale(domain: 0...yAxisUpperBound)
            .chartXSelection(value: $selectedDate)
            .chartXAxis {
                if selectedRange == .sevenDays {
                    AxisMarks(values: .stride(by: .day, count: 1)) { value in
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date, format: .dateTime.month(.defaultDigits).day(.defaultDigits))
                                    .font(.caption2)
                            }
                        }
                    }
                } else {
                    AxisMarks(values: .stride(by: .day, count: 6)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date, format: .dateTime.month(.defaultDigits).day(.defaultDigits))
                                    .font(.caption2)
                            }
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    AxisValueLabel {
                        if let steps = value.as(Int.self) {
                            Text(shortStepLabel(steps))
                                .font(.caption2)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .frame(height: 220)

            if let syncDate = manager.lastSyncDate {
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("最近同步：\(syncDate, format: .dateTime.month().day().hour().minute())")
                    if manager.isRunningOnSimulator {
                        Text("· 模拟历史已加载")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
        }
    }

    private func shortStepLabel(_ steps: Int) -> String {
        if steps >= 10000 {
            return String(format: "%.1fw", Double(steps) / 10000.0)
        } else if steps >= 1000 {
            return "\(steps / 1000)k"
        }
        return "\(steps)"
    }

    // MARK: - Summary Cards

    private var summaryMetricsGrid: some View {
        HStack(spacing: 10) {
            summaryCard(
                icon: "chart.bar.fill",
                tint: .teal,
                title: "日均步数",
                value: averageSteps.formatted(.number),
                subtitle: "步 / 天"
            )

            summaryCard(
                icon: "flame.fill",
                tint: .orange,
                title: "最高记录",
                value: (bestDay?.steps ?? 0).formatted(.number),
                subtitle: bestDay.map {
                    $0.steps > 0
                        ? $0.date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits))
                        : "暂无数据"
                } ?? "暂无数据"
            )

            summaryCard(
                icon: "checkmark.seal.fill",
                tint: .green,
                title: "达标天数",
                value: "\(goalAchievedDays)",
                subtitle: "共 \(selectedRange.dayCount) 天"
            )
        }
    }

    private func summaryCard(
        icon: String,
        tint: Color,
        title: String,
        value: String,
        subtitle: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(cardBackgroundColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var cardBackgroundColor: Color {
        #if os(iOS)
        Color(.secondarySystemGroupedBackground)
        #else
        Color.gray.opacity(0.14)
        #endif
    }

    // MARK: - Walk Session Row

    private func walkSessionRow(_ session: WalkSession) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.teal.opacity(0.14))
                    .frame(width: 42, height: 42)
                Image(systemName: "figure.walk")
                    .font(.headline)
                    .foregroundStyle(.teal)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(session.startDate, format: .dateTime.month().day().weekday(.abbreviated))
                    .font(.subheadline.weight(.semibold))
                Text("\(session.startDate, format: .dateTime.hour().minute()) - \(session.endDate, format: .dateTime.hour().minute()) · 时长 \(session.formattedDuration)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text("\(session.steps.formatted(.number)) 步")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                Text(String(format: "%.2f km", session.distanceKilometers))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func deleteSessions(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(walkSessions[index])
        }
        try? modelContext.save()
    }
}

#Preview {
    HistoryStatsView()
        .environment(PedometerManager())
        .modelContainer(for: [DailyStepRecord.self, WalkSession.self], inMemory: true)
}
