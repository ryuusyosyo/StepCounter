import SwiftData
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct TodayWalkView: View {
    @Environment(PedometerManager.self) private var manager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL

    @State private var isShowingGoalSheet = false
    @State private var isEndingWalk = false

    private var groupedBackgroundColor: Color {
        #if os(iOS)
        Color(.systemGroupedBackground)
        #else
        Color.gray.opacity(0.08)
        #endif
    }

    private var cardBackgroundColor: Color {
        #if os(iOS)
        Color(.secondarySystemGroupedBackground)
        #else
        Color.gray.opacity(0.14)
        #endif
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    headerStatusRow

                    if manager.authorizationState.needsSettingsPrompt || manager.authorizationState == .unavailable {
                        permissionBanner
                    }

                    todayProgressCard

                    walkSessionCard

                    if !manager.isWalking, let recent = manager.lastSavedSession {
                        recentSavedSessionCard(recent)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(groupedBackgroundColor)
            .navigationTitle("今日散步")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingGoalSheet = true
                    } label: {
                        Label("每日目标", systemImage: "target")
                    }
                }
            }
            .sheet(isPresented: $isShowingGoalSheet) {
                DailyGoalEditorSheet(
                    initialGoal: manager.dailyGoal,
                    onSave: { newGoal in
                        manager.dailyGoal = newGoal
                    }
                )
            }
        }
    }

    // MARK: - Subviews

    private var headerStatusRow: some View {
        HStack {
            Text(Date.now, format: .dateTime.month().day().weekday(.wide))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            Spacer()

            if manager.isRunningOnSimulator {
                Label("模拟器模拟数据", systemImage: "laptopcomputer")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.14), in: Capsule())
            }
        }
        .padding(.horizontal, 4)
    }

    private var permissionBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 6) {
                Text(manager.authorizationState == .unavailable ? "设备不支持计步" : "需要运动与健身权限")
                    .font(.subheadline.weight(.semibold))
                Text(manager.errorMessage ?? "请在系统设置中允许“步迹”访问运动与健身数据，以便实时记录步数。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                #if os(iOS)
                if manager.authorizationState.needsSettingsPrompt {
                    Button("前往系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .padding(.top, 2)
                }
                #endif
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var todayProgressCard: some View {
        VStack(spacing: 22) {
            StepProgressRingView(
                steps: manager.todaySteps,
                goal: manager.dailyGoal
            )
            .padding(.top, 8)

            HStack(spacing: 0) {
                metricColumn(
                    icon: "map.fill",
                    iconColor: .blue,
                    title: "估算距离",
                    value: String(format: "%.2f km", manager.todayDistanceKilometers)
                )

                Divider()
                    .frame(height: 36)

                metricColumn(
                    icon: manager.remainingSteps == 0 ? "star.fill" : "flag.fill",
                    iconColor: manager.remainingSteps == 0 ? .green : .orange,
                    title: manager.remainingSteps == 0 ? "目标状态" : "距离目标",
                    value: manager.remainingSteps == 0
                        ? "已达标"
                        : "还差 \(manager.remainingSteps.formatted(.number)) 步"
                )

                Divider()
                    .frame(height: 36)

                Button {
                    isShowingGoalSheet = true
                } label: {
                    metricColumn(
                        icon: "target",
                        iconColor: .teal,
                        title: "每日目标",
                        value: "\(manager.dailyGoal.formatted(.number)) 步"
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .background(cardBackgroundColor, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func metricColumn(icon: String, iconColor: Color, title: String, value: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(iconColor)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var walkSessionCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(manager.isWalking ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 10, height: 10)
                    Text(manager.isWalking ? "散步记录中" : "单次散步记录")
                        .font(.headline)
                }

                Spacer()

                if let start = manager.activeWalkStartDate, manager.isWalking {
                    Text("\(start, format: .dateTime.hour().minute()) 开始")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if manager.isWalking {
                HStack(spacing: 12) {
                    walkStatTile(
                        title: "时长",
                        value: WalkSession.formatDuration(manager.activeWalkElapsed),
                        tint: .teal
                    )
                    walkStatTile(
                        title: "本次步数",
                        value: "\(manager.activeWalkSteps.formatted(.number))",
                        tint: .green
                    )
                    walkStatTile(
                        title: "估算距离",
                        value: String(format: "%.2f km", manager.activeWalkDistanceKilometers),
                        tint: .blue
                    )
                }
            } else {
                Text("点击下方按钮开始记录本次散步的起止时间、时长、步数与距离，结束后将自动归档至历史统计。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                if manager.isWalking {
                    guard !isEndingWalk else { return }
                    isEndingWalk = true
                    Task {
                        await manager.endWalk(modelContext: modelContext)
                        isEndingWalk = false
                    }
                } else {
                    manager.startWalk()
                }
            } label: {
                HStack(spacing: 8) {
                    if isEndingWalk {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: manager.isWalking ? "stop.fill" : "figure.walk.motion")
                            .font(.headline)
                    }
                    Text(manager.isWalking ? "结束散步" : "开始散步")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(manager.isWalking ? .red : .teal)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(isEndingWalk || manager.authorizationState == .unavailable)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackgroundColor, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func walkStatTile(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func recentSavedSessionCard(_ session: WalkSession) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)

            VStack(alignment: .leading, spacing: 3) {
                Text("刚刚完成一次散步")
                    .font(.subheadline.weight(.semibold))
                Text("时长 \(session.formattedDuration) · \(session.steps.formatted(.number)) 步 · \(String(format: "%.2f km", session.distanceKilometers))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()
        }
        .padding(14)
        .background(Color.green.opacity(0.11), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Daily Goal Editor Sheet

private struct DailyGoalEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var draftGoal: Int
    let onSave: (Int) -> Void

    private let presets = [5000, 8000, 10000, 12000, 15000]

    init(initialGoal: Int, onSave: @escaping (Int) -> Void) {
        self._draftGoal = State(initialValue: initialGoal)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                VStack(spacing: 6) {
                    Text("\(draftGoal.formatted(.number))")
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.teal)
                    Text("每日步数目标（约 \(String(format: "%.1f", PedometerSample.estimatedDistance(for: draftGoal) / 1000.0)) km）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 16)

                VStack(spacing: 12) {
                    Slider(
                        value: Binding(
                            get: { Double(draftGoal) },
                            set: { draftGoal = Int(($0 / 500.0).rounded()) * 500 }
                        ),
                        in: 1000...30000,
                        step: 500
                    )
                    .tint(.teal)

                    Stepper(
                        "微调目标（±500 步）",
                        value: $draftGoal,
                        in: PedometerManager.minDailyGoal...PedometerManager.maxDailyGoal,
                        step: 500
                    )
                    .font(.subheadline)
                }
                .padding(.horizontal, 4)

                VStack(alignment: .leading, spacing: 10) {
                    Text("快捷预设")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        ForEach(presets, id: \.self) { preset in
                            Button {
                                draftGoal = preset
                            } label: {
                                Text("\(preset / 1000)k")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(draftGoal == preset ? .teal : .gray.opacity(0.25))
                            .foregroundStyle(draftGoal == preset ? .white : .primary)
                        }
                    }
                }

                Spacer()
            }
            .padding(20)
            .navigationTitle("设置每日目标")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(draftGoal)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

#Preview {
    TodayWalkView()
        .environment(PedometerManager())
        .modelContainer(for: [DailyStepRecord.self, WalkSession.self], inMemory: true)
}
