import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(PedometerManager.self) private var manager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @State private var hasActivated = false

    var body: some View {
        TabView {
            Tab("今日散步", systemImage: "figure.walk") {
                TodayWalkView()
            }

            Tab("历史统计", systemImage: "chart.bar.xaxis") {
                HistoryStatsView()
            }
        }
        .tint(.teal)
        .task {
            guard !hasActivated else { return }
            hasActivated = true
            await manager.activate(modelContext: modelContext)
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard hasActivated, newPhase == .active else { return }
            Task {
                await manager.handleReturnToForeground(modelContext: modelContext)
            }
        }
    }
}

#Preview {
    ContentView()
        .environment(PedometerManager())
        .modelContainer(for: [DailyStepRecord.self, WalkSession.self], inMemory: true)
}
