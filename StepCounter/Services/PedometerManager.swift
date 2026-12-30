import Foundation
import Observation
import SwiftData
#if canImport(CoreMotion)
import CoreMotion
#endif

enum MotionAuthorizationState: Equatable {
    case authorized
    case notDetermined
    case denied
    case restricted
    case unavailable
    case simulated

    var needsSettingsPrompt: Bool {
        self == .denied || self == .restricted
    }
}

nonisolated struct PedometerSample: Sendable {
    let steps: Int
    let distanceMeters: Double

    static let estimatedStrideMeters: Double = 0.72

    static func estimatedDistance(for steps: Int) -> Double {
        Double(max(0, steps)) * estimatedStrideMeters
    }
}

#if canImport(CoreMotion) && !targetEnvironment(simulator)
nonisolated enum CoreMotionBridge {
    static func query(
        pedometer: CMPedometer,
        from startDate: Date,
        to endDate: Date
    ) async throws -> PedometerSample {
        try await withCheckedThrowingContinuation { continuation in
            pedometer.queryPedometerData(from: startDate, to: endDate) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                let steps = data?.numberOfSteps.intValue ?? 0
                let distance = data?.distance?.doubleValue ?? PedometerSample.estimatedDistance(for: steps)
                continuation.resume(returning: PedometerSample(steps: max(0, steps), distanceMeters: max(0, distance)))
            }
        }
    }

    static func startUpdates(
        pedometer: CMPedometer,
        from startDate: Date,
        onUpdate: @escaping @Sendable (Result<PedometerSample, Error>) -> Void
    ) {
        pedometer.startUpdates(from: startDate) { data, error in
            if let error {
                onUpdate(.failure(error))
                return
            }
            guard let data else { return }
            let steps = data.numberOfSteps.intValue
            let distance = data.distance?.doubleValue ?? PedometerSample.estimatedDistance(for: steps)
            onUpdate(.success(PedometerSample(steps: max(0, steps), distanceMeters: max(0, distance))))
        }
    }
}
#endif

@MainActor
@Observable
final class PedometerManager {
    static let defaultDailyGoal = 8000
    static let minDailyGoal = 1000
    static let maxDailyGoal = 50000

    private static let dailyGoalKey = "com.stepcounter.dailyStepGoal"
    private static let simulatorSeededSessionsKey = "com.stepcounter.simulatorSeededWalkSessions"

    var todaySteps: Int = 0
    var todayDistanceMeters: Double = 0

    var dailyGoal: Int {
        didSet {
            let clamped = min(max(dailyGoal, Self.minDailyGoal), Self.maxDailyGoal)
            if dailyGoal != clamped {
                dailyGoal = clamped
                return
            }
            UserDefaults.standard.set(dailyGoal, forKey: Self.dailyGoalKey)
        }
    }

    var isWalking: Bool = false
    var activeWalkStartDate: Date?
    var activeWalkElapsed: TimeInterval = 0
    var activeWalkSteps: Int = 0
    var activeWalkDistanceMeters: Double = 0
    var lastSavedSession: WalkSession?

    var authorizationState: MotionAuthorizationState = .notDetermined
    var isSyncingHistory: Bool = false
    var lastSyncDate: Date?
    var errorMessage: String?

    var isRunningOnSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    var todayDistanceKilometers: Double {
        todayDistanceMeters / 1000.0
    }

    var activeWalkDistanceKilometers: Double {
        activeWalkDistanceMeters / 1000.0
    }

    var todayProgress: Double {
        guard dailyGoal > 0 else { return 0 }
        return Double(todaySteps) / Double(dailyGoal)
    }

    var remainingSteps: Int {
        max(0, dailyGoal - todaySteps)
    }

    #if canImport(CoreMotion) && !targetEnvironment(simulator)
    private let todayPedometer = CMPedometer()
    private let walkPedometer = CMPedometer()
    #endif

    private var monitoredDayStart: Date?
    private var walkTimerTask: Task<Void, Never>?
    private var simulatorAmbientTask: Task<Void, Never>?
    private weak var attachedModelContext: ModelContext?

    init() {
        let savedGoal = UserDefaults.standard.integer(forKey: Self.dailyGoalKey)
        if savedGoal >= Self.minDailyGoal && savedGoal <= Self.maxDailyGoal {
            self.dailyGoal = savedGoal
        } else {
            self.dailyGoal = Self.defaultDailyGoal
        }

        #if targetEnvironment(simulator)
        self.authorizationState = .simulated
        #else
        refreshAuthorizationState()
        #endif
    }

    func activate(modelContext: ModelContext) async {
        attachedModelContext = modelContext

        #if targetEnvironment(simulator)
        authorizationState = .simulated
        seedSimulatorDataIfNeeded(modelContext: modelContext)
        loadTodayFromStore(modelContext: modelContext)
        startSimulatorAmbientUpdates()
        lastSyncDate = .now
        #else
        refreshAuthorizationState()
        startTodayLiveUpdatesIfNeeded()
        await syncLastSevenDays(modelContext: modelContext)
        #endif
    }

    func handleReturnToForeground(modelContext: ModelContext) async {
        attachedModelContext = modelContext

        #if targetEnvironment(simulator)
        seedSimulatorDataIfNeeded(modelContext: modelContext)
        upsertDailyRecord(
            date: .now,
            steps: todaySteps,
            distanceMeters: todayDistanceMeters,
            modelContext: modelContext
        )
        try? modelContext.save()
        lastSyncDate = .now
        #else
        refreshAuthorizationState()
        startTodayLiveUpdatesIfNeeded(forceRestartOnDayChange: true)
        await syncLastSevenDays(modelContext: modelContext)
        #endif
    }

    func syncLastSevenDays(modelContext: ModelContext) async {
        attachedModelContext = modelContext
        guard !isSyncingHistory else { return }

        #if targetEnvironment(simulator)
        isSyncingHistory = true
        seedSimulatorDataIfNeeded(modelContext: modelContext)
        upsertDailyRecord(
            date: .now,
            steps: todaySteps,
            distanceMeters: todayDistanceMeters,
            modelContext: modelContext
        )
        try? modelContext.save()
        lastSyncDate = .now
        isSyncingHistory = false
        #elseif canImport(CoreMotion)
        guard CMPedometer.isStepCountingAvailable() else {
            authorizationState = .unavailable
            errorMessage = "当前设备不支持步数统计功能。"
            return
        }

        isSyncingHistory = true
        errorMessage = nil
        defer { isSyncingHistory = false }

        let calendar = Calendar.current
        let now = Date.now
        let todayStart = calendar.startOfDay(for: now)

        for dayOffset in 0..<7 {
            guard let dayStart = calendar.date(byAdding: .day, value: -dayOffset, to: todayStart) else {
                continue
            }
            let dayEnd: Date
            if dayOffset == 0 {
                dayEnd = now
            } else {
                dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? now
            }

            do {
                let sample = try await CoreMotionBridge.query(
                    pedometer: todayPedometer,
                    from: dayStart,
                    to: dayEnd
                )
                upsertDailyRecord(
                    date: dayStart,
                    steps: sample.steps,
                    distanceMeters: sample.distanceMeters,
                    modelContext: modelContext
                )
                if dayOffset == 0 {
                    todaySteps = max(todaySteps, sample.steps)
                    todayDistanceMeters = max(todayDistanceMeters, sample.distanceMeters)
                }
                authorizationState = .authorized
            } catch {
                handleCoreMotionError(error)
                if authorizationState.needsSettingsPrompt {
                    break
                }
            }
        }

        do {
            try modelContext.save()
            lastSyncDate = .now
        } catch {
            errorMessage = "保存历史步数失败：\(error.localizedDescription)"
        }
        #else
        authorizationState = .unavailable
        errorMessage = "当前平台不支持 CoreMotion 步数统计。"
        #endif
    }

    func startWalk() {
        guard !isWalking else { return }

        let startDate = Date.now
        isWalking = true
        activeWalkStartDate = startDate
        activeWalkElapsed = 0
        activeWalkSteps = 0
        activeWalkDistanceMeters = 0
        lastSavedSession = nil
        errorMessage = nil

        #if !targetEnvironment(simulator) && canImport(CoreMotion)
        if CMPedometer.isStepCountingAvailable() {
            walkPedometer.stopUpdates()
            CoreMotionBridge.startUpdates(pedometer: walkPedometer, from: startDate) { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self, self.isWalking else { return }
                    switch result {
                    case .success(let sample):
                        self.activeWalkSteps = sample.steps
                        self.activeWalkDistanceMeters = sample.distanceMeters
                    case .failure(let error):
                        self.handleCoreMotionError(error)
                    }
                }
            }
        }
        #endif

        walkTimerTask?.cancel()
        walkTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, self.isWalking, let start = self.activeWalkStartDate else {
                    break
                }
                self.activeWalkElapsed = Date.now.timeIntervalSince(start)

                #if targetEnvironment(simulator)
                let deltaSteps = Int.random(in: 1...3)
                let deltaDistance = PedometerSample.estimatedDistance(for: deltaSteps)
                self.activeWalkSteps += deltaSteps
                self.activeWalkDistanceMeters += deltaDistance
                self.todaySteps += deltaSteps
                self.todayDistanceMeters += deltaDistance
                if let context = self.attachedModelContext {
                    self.upsertDailyRecord(
                        date: .now,
                        steps: self.todaySteps,
                        distanceMeters: self.todayDistanceMeters,
                        modelContext: context
                    )
                }
                #endif
            }
        }
    }

    @discardableResult
    func endWalk(modelContext: ModelContext) async -> WalkSession? {
        guard isWalking, let startDate = activeWalkStartDate else { return nil }
        attachedModelContext = modelContext

        let endDate = Date.now
        let elapsed = max(1, endDate.timeIntervalSince(startDate))

        walkTimerTask?.cancel()
        walkTimerTask = nil

        var finalSteps = activeWalkSteps
        var finalDistance = activeWalkDistanceMeters

        #if !targetEnvironment(simulator) && canImport(CoreMotion)
        walkPedometer.stopUpdates()
        if CMPedometer.isStepCountingAvailable() {
            if let sample = try? await CoreMotionBridge.query(
                pedometer: walkPedometer,
                from: startDate,
                to: endDate
            ) {
                finalSteps = max(finalSteps, sample.steps)
                finalDistance = max(finalDistance, sample.distanceMeters)
            }
        }
        #endif

        let session = WalkSession(
            startDate: startDate,
            endDate: endDate,
            durationSeconds: elapsed,
            steps: finalSteps,
            distanceMeters: finalDistance
        )

        modelContext.insert(session)
        upsertDailyRecord(
            date: .now,
            steps: todaySteps,
            distanceMeters: todayDistanceMeters,
            modelContext: modelContext
        )

        do {
            try modelContext.save()
        } catch {
            errorMessage = "保存散步记录失败：\(error.localizedDescription)"
        }

        isWalking = false
        activeWalkStartDate = nil
        activeWalkElapsed = 0
        activeWalkSteps = 0
        activeWalkDistanceMeters = 0
        lastSavedSession = session

        return session
    }

    // MARK: - Real Device Helpers

    #if !targetEnvironment(simulator) && canImport(CoreMotion)
    private func refreshAuthorizationState() {
        guard CMPedometer.isStepCountingAvailable() else {
            authorizationState = .unavailable
            return
        }
        switch CMPedometer.authorizationStatus() {
        case .authorized:
            authorizationState = .authorized
        case .notDetermined:
            authorizationState = .notDetermined
        case .denied:
            authorizationState = .denied
        case .restricted:
            authorizationState = .restricted
        @unknown default:
            authorizationState = .notDetermined
        }
    }

    private func startTodayLiveUpdatesIfNeeded(forceRestartOnDayChange: Bool = false) {
        guard CMPedometer.isStepCountingAvailable() else {
            authorizationState = .unavailable
            return
        }

        let currentDayStart = Calendar.current.startOfDay(for: .now)
        if monitoredDayStart == currentDayStart && !forceRestartOnDayChange {
            return
        }

        if monitoredDayStart != currentDayStart {
            todaySteps = 0
            todayDistanceMeters = 0
        }

        monitoredDayStart = currentDayStart
        todayPedometer.stopUpdates()

        CoreMotionBridge.startUpdates(pedometer: todayPedometer, from: currentDayStart) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch result {
                case .success(let sample):
                    self.authorizationState = .authorized
                    self.errorMessage = nil
                    self.todaySteps = sample.steps
                    self.todayDistanceMeters = sample.distanceMeters
                    if let context = self.attachedModelContext {
                        self.upsertDailyRecord(
                            date: currentDayStart,
                            steps: sample.steps,
                            distanceMeters: sample.distanceMeters,
                            modelContext: context
                        )
                        try? context.save()
                    }
                case .failure(let error):
                    self.handleCoreMotionError(error)
                }
            }
        }
    }

    private func handleCoreMotionError(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == CMErrorDomain,
           nsError.code == Int(CMErrorMotionActivityNotAuthorized.rawValue) {
            authorizationState = .denied
            errorMessage = "未获得运动与健身权限，请在系统设置中开启。"
            return
        }
        refreshAuthorizationState()
        if authorizationState.needsSettingsPrompt {
            errorMessage = "未获得运动与健身权限，请在系统设置中开启。"
        }
    }
    #endif

    // MARK: - SwiftData Upsert

    private func upsertDailyRecord(
        date: Date,
        steps: Int,
        distanceMeters: Double,
        modelContext: ModelContext
    ) {
        let normalizedDate = DailyStepRecord.startOfDay(for: date)
        let key = DailyStepRecord.makeDateKey(for: normalizedDate)

        let descriptor = FetchDescriptor<DailyStepRecord>(
            predicate: #Predicate<DailyStepRecord> { $0.dateKey == key }
        )

        if let existing = try? modelContext.fetch(descriptor).first {
            existing.steps = max(0, steps)
            existing.distanceMeters = max(0, distanceMeters)
            existing.updatedAt = .now
        } else {
            let record = DailyStepRecord(
                date: normalizedDate,
                steps: steps,
                distanceMeters: distanceMeters,
                updatedAt: .now
            )
            modelContext.insert(record)
        }
    }

    // MARK: - Simulator Mock Data

    #if targetEnvironment(simulator)
    private func seedSimulatorDataIfNeeded(modelContext: ModelContext) {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: .now)

        // Realistic 30-day step curve so both 7-day and 30-day charts preview nicely.
        let mockPattern: [Int] = [
            5860,  // Today (in progress)
            9420, 7150, 10840, 8320, 6290, 11480,
            8750, 5410, 9630, 8190, 7820, 12150, 6840,
            9050, 8470, 4920, 10310, 7640, 8980, 11020,
            6350, 8610, 9740, 7280, 5890, 10450, 8120,
            9360, 7510
        ]

        for (offset, steps) in mockPattern.enumerated() {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: todayStart) else {
                continue
            }
            let key = DailyStepRecord.makeDateKey(for: date)
            let descriptor = FetchDescriptor<DailyStepRecord>(
                predicate: #Predicate<DailyStepRecord> { $0.dateKey == key }
            )
            let exists = ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
            if !exists {
                let record = DailyStepRecord(
                    date: date,
                    steps: steps,
                    distanceMeters: PedometerSample.estimatedDistance(for: steps),
                    updatedAt: .now
                )
                modelContext.insert(record)
            }
        }

        let hasSeededSessions = UserDefaults.standard.bool(forKey: Self.simulatorSeededSessionsKey)
        if !hasSeededSessions {
            let existingSessions = (try? modelContext.fetchCount(FetchDescriptor<WalkSession>())) ?? 0
            if existingSessions == 0 {
                let sampleOffsets: [(daysAgo: Int, hour: Int, minute: Int, durationMin: Int, steps: Int)] = [
                    (0, 8, 15, 24, 2480),
                    (1, 18, 30, 38, 4120),
                    (2, 7, 50, 29, 3150),
                    (3, 19, 10, 45, 5040),
                    (5, 16, 40, 32, 3560)
                ]
                for item in sampleOffsets {
                    guard let baseDay = calendar.date(byAdding: .day, value: -item.daysAgo, to: todayStart),
                          let start = calendar.date(bySettingHour: item.hour, minute: item.minute, second: 0, of: baseDay) else {
                        continue
                    }
                    let duration = TimeInterval(item.durationMin * 60)
                    let end = start.addingTimeInterval(duration)
                    let session = WalkSession(
                        startDate: start,
                        endDate: end,
                        durationSeconds: duration,
                        steps: item.steps,
                        distanceMeters: PedometerSample.estimatedDistance(for: item.steps)
                    )
                    modelContext.insert(session)
                }
            }
            UserDefaults.standard.set(true, forKey: Self.simulatorSeededSessionsKey)
        }

        try? modelContext.save()
    }

    private func loadTodayFromStore(modelContext: ModelContext) {
        let key = DailyStepRecord.makeDateKey(for: .now)
        let descriptor = FetchDescriptor<DailyStepRecord>(
            predicate: #Predicate<DailyStepRecord> { $0.dateKey == key }
        )
        if let todayRecord = try? modelContext.fetch(descriptor).first {
            todaySteps = todayRecord.steps
            todayDistanceMeters = todayRecord.distanceMeters
        }
    }

    private func startSimulatorAmbientUpdates() {
        guard simulatorAmbientTask == nil else { return }
        simulatorAmbientTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, let self else { break }
                if !self.isWalking {
                    let deltaSteps = Int.random(in: 2...7)
                    self.todaySteps += deltaSteps
                    self.todayDistanceMeters += PedometerSample.estimatedDistance(for: deltaSteps)
                    if let context = self.attachedModelContext {
                        self.upsertDailyRecord(
                            date: .now,
                            steps: self.todaySteps,
                            distanceMeters: self.todayDistanceMeters,
                            modelContext: context
                        )
                        try? context.save()
                    }
                }
            }
        }
    }
    #endif
}
