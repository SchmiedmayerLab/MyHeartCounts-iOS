//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import Grove
import GroveFoundation
import GroveHealthKit
import GroveScheduler
import GroveStudy
import HealthKit
import MHCStudyDefinition
import SwiftUI


/// Completes the participant's open ECG tasks once they record an ECG, and decides whether the app offers ECG tasks at all.
///
/// This also covers ECGs that were recorded without opening the task in the app, and ones that only reach the phone later.
/// An ECG completes the open ECG tasks that are due on or before the day it was recorded (see ``ecg(recordedAt:completesTaskDueAt:calendar:)``).
///
/// Without a paired Apple Watch, ECG tasks are hidden (see ``hidesECGTasks``). They stay open, so they show up again once the participant
/// pairs an Apple Watch, and an ECG from elsewhere still completes them.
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
    
    /// Whether the app hides ECG tasks and doesn't offer to take an ECG, since the participant has no Apple Watch paired.
    ///
    /// `false` as long as the app doesn't know whether there is one.
    ///
    /// Hidden tasks don't send reminders either (see ``MyHeartCountsStandard/shouldScheduleNotifications(for:)``).
    var hidesECGTasks: Bool {
        watchConnection.pairingState == .notPaired
    }
    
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
            }
        }
        updateReminders()
    }
    
    /// Whether an event is an ECG task that the app currently hides. ECG tasks that were already completed aren't hidden.
    func isHidden(_ event: Event) -> Bool {
        hidesECGTasks && !event.isCompleted && event.task.category == .customActiveTask(.ecg)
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
    
    /// Rebuilds the reminders if ECG tasks became hidden or visible since the last time, and whenever they do, since hidden ECG tasks don't send any.
    ///
    /// The app already knew whether an Apple Watch is paired before it left reminders out, so the state the reminders were last rebuilt for is
    /// remembered separately: otherwise, a reminder scheduled by an earlier version would stay.
    private func updateReminders() {
        let hidesReminders = withObservationTracking {
            hidesECGTasks
        } onChange: { [weak self] in
            // called before the new value is set; the task runs after that.
            Swift::Task { @MainActor in
                self?.updateReminders()
            }
        }
        if LocalPreferencesStore.standard[.hidesECGReminders] != hidesReminders {
            scheduler.manuallyScheduleNotificationRefresh()
            LocalPreferencesStore.standard[.hidesECGReminders] = hidesReminders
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
        do {
            guard let enrollment = try studyManager?.studyEnrollments.first else {
                return []
            }
            let cal = Calendar.current
            let start = cal.startOfDay(for: enrollment.enrollmentDate)
            guard let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now)), start < end else {
                return []
            }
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


extension LocalPreferenceKeys {
    /// Whether the reminders were last rebuilt with ECG tasks hidden.
    fileprivate static let hidesECGReminders = LocalPreferenceKey<Bool>("hidesECGReminders", default: false)
}
