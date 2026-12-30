import Foundation
import SwiftData

@Model
final class WalkSession {
    var id: UUID
    var startDate: Date
    var endDate: Date
    var durationSeconds: TimeInterval
    var steps: Int
    var distanceMeters: Double

    init(
        id: UUID = UUID(),
        startDate: Date,
        endDate: Date,
        durationSeconds: TimeInterval? = nil,
        steps: Int,
        distanceMeters: Double
    ) {
        self.id = id
        self.startDate = startDate
        self.endDate = max(startDate, endDate)
        self.durationSeconds = max(0, durationSeconds ?? endDate.timeIntervalSince(startDate))
        self.steps = max(0, steps)
        self.distanceMeters = max(0, distanceMeters)
    }

    var distanceKilometers: Double {
        distanceMeters / 1000.0
    }

    var formattedDuration: String {
        Self.formatDuration(durationSeconds)
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        } else {
            return String(format: "%02d:%02d", minutes, secs)
        }
    }
}
