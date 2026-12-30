import Foundation
import SwiftData

@Model
final class DailyStepRecord {
    @Attribute(.unique) var dateKey: String
    var date: Date
    var steps: Int
    var distanceMeters: Double
    var updatedAt: Date

    init(
        date: Date,
        steps: Int,
        distanceMeters: Double,
        updatedAt: Date = .now
    ) {
        let normalizedDate = Self.startOfDay(for: date)
        self.dateKey = Self.makeDateKey(for: normalizedDate)
        self.date = normalizedDate
        self.steps = max(0, steps)
        self.distanceMeters = max(0, distanceMeters)
        self.updatedAt = updatedAt
    }

    var distanceKilometers: Double {
        distanceMeters / 1000.0
    }

    static func startOfDay(for date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    static func makeDateKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
