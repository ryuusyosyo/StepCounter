import SwiftData
import SwiftUI

@main
struct MyApp: App {
    @State private var pedometerManager = PedometerManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(pedometerManager)
        }
        .modelContainer(for: [DailyStepRecord.self, WalkSession.self])
    }
}
