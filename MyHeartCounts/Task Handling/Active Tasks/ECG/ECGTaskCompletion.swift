//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import Grove
import GroveHealthKit
import GroveScheduler
import GroveStudy
import HealthKit
import MHCStudyDefinition
import SwiftUI


/// Completes the participant's open ECG tasks once they record an ECG, and skips them for participants who can't record one.
///
/// This also covers ECGs that were recorded without opening the task in the app, and ones that only reach the phone later.
/// An ECG completes the open ECG tasks that are due on or before the day it was recorded (see ``ecg(recordedAt:completesTaskDueAt:calendar:)``).
///
/// Without a paired Apple Watch, due ECG tasks are skipped: they are completed, which stops their reminders, but with a
/// ``Outcome/skipReason``, so that they don't count as done. Only due tasks are skipped, since skipping one schedules the next one.
/// Once the participant pairs an Apple Watch, the next ECG task is no longer skipped.
@Observable
@MainActor
final class ECGTaskCompletion: Module, EnvironmentAccessible {
    // swiftlint:disable attributes
    @ObservationIgnored @Application(\.logger) private var logger
    @ObservationIgnored @Dependency(HealthKit.self) private var healthKit
    @ObservationIgnored @Dependency(Scheduler.self) private var scheduler
    @ObservationIgnored @Dependency(StudyManager.self) private var studyManager: StudyManager?
    @ObservationIgnored @Dependency(Lifecycle.self) private var lifecycle
    @ObservationIgnored @Dependency(WatchConnection.self) private var watchConnection
    // swiftlint:enable attributes
    
    /// When the most recent ECG the app has seen was recorded.
    private(set) var latestECGDate: Date?
    
    nonisolated init() {}
    
    /// Whether an ECG completes an ECG task: it does if it was recorded on the day the task is due, or later.
    ///
    /// An ECG recorded on the due day but before the task's time also counts, since the participant did what the task asks for.
    nonisolated static func ecg(recordedAt ecgDate: Date, completesTaskDueAt dueDate: Date, calendar: Calendar) -> Bool {
        calendar.startOfDay(for: dueDate) <= ecgDate
    }
    
    func configure() {
        lifecycle.onChange(of: \.scenePhase) { [weak self] oldValue, newValue in
            guard oldValue != .active, newValue == .active else {
                return
            }
            Swift::Task { @MainActor in
                await self?.checkForMissedECGs()
                self?.skipTasksIfThereIsNoWatch()
            }
        }
        observePairingState()
    }
    
    /// Handles new ECGs, which HealthKit delivered to the app.
    func handleNewECGs(recordedAt dates: some Sequence<Date>) {
        guard let latest = dates.max() else {
            return
        }
        if latest > latestECGDate ?? .distantPast {
            latestECGDate = latest
        }
        completeOpenTasks(forECGRecordedAt: latest)
    }
    
    /// Skips the due ECG tasks, e.g. because the participant says they can't record an ECG.
    func skipDueTasks(because reason: TaskSkipReason) {
        for event in openTasks() {
            do {
                try event.complete { outcome in
                    outcome.skipReason = reason
                }
            } catch {
                logger.error("Unable to skip ECG task: \(error)")
            }
        }
    }
    
    /// Looks for ECGs the app might have missed, e.g. because HealthKit didn't deliver them in the background.
    func checkForMissedECGs() async {
        let cal = Calendar.current
        guard let earliestDueDay = openTasks().map({ cal.startOfDay(for: $0.occurrence.start) }).min() else {
            return
        }
        do {
            let latest = try await healthKit.query(
                .electrocardiogram,
                timeRange: HealthKitQueryTimeRange(earliestDueDay..<max(.now, earliestDueDay.addingTimeInterval(1))),
                limit: 1,
                sortedBy: [SortDescriptor(\.startDate, order: .reverse)]
            )
            handleNewECGs(recordedAt: latest.map(\.startDate))
        } catch {
            logger.error("Unable to look for missed ECGs: \(error)")
        }
    }
    
    /// Skips the due ECG tasks whenever the pairing state changes to "no Apple Watch".
    ///
    /// The pairing state becomes known shortly after launch, also on launches into the background.
    /// Skipping a task then also cancels its reminder, if the task is already due.
    private func observePairingState() {
        withObservationTracking {
            _ = watchConnection.pairingState
        } onChange: { [weak self] in
            // called before the new value is set; the task runs after that.
            Swift::Task { @MainActor in
                self?.skipTasksIfThereIsNoWatch()
                self?.observePairingState()
            }
        }
    }
    
    private func skipTasksIfThereIsNoWatch() {
        if watchConnection.pairingState == .notPaired {
            skipDueTasks(because: .noPairedAppleWatch)
        }
    }
    
    private func completeOpenTasks(forECGRecordedAt date: Date) {
        for event in openTasks() where Self.ecg(recordedAt: date, completesTaskDueAt: event.occurrence.start, calendar: .current) {
            do {
                try event.complete()
            } catch {
                logger.error("Unable to complete ECG task: \(error)")
            }
        }
    }
    
    /// The enrollment's ECG tasks that are due today or earlier, and haven't been completed yet.
    private func openTasks() -> [Event] {
        guard let enrollment = studyManager?.studyEnrollments.first else {
            return []
        }
        let cal = Calendar.current
        let start = cal.startOfDay(for: enrollment.enrollmentDate)
        guard let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now)), start < end else {
            return []
        }
        do {
            return try scheduler.queryEvents(for: start..<end).filter { event in
                !event.isCompleted
                    && event.task.category == .customActiveTask(.ecg)
                    && event.task.studyContext?.studyId == enrollment.studyId
            }
        } catch {
            logger.error("Unable to fetch ECG tasks: \(error)")
            return []
        }
    }
}
