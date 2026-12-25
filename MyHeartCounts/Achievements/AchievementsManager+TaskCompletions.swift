//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
@_spi(APISupport)
import GroveScheduler
import GroveStudy


/// Records completed study tasks as trigger events.
///
/// The scheduler stores completions only on the device. The trigger events are synced to Firestore, so the number of completed tasks
/// survives the app being reinstalled.
extension AchievementsManager {
    /// Starts recording tasks as they are completed.
    @MainActor
    func observeTaskCompletions() {
        taskCompletionsObserver = scheduler.observeNewOutcomes { [weak self] outcome in
            // a completion that isn't recorded here is recorded later, by `recordPastTaskCompletions()`.
            guard let self, let studyId = try? studyManager?.studyEnrollments.first?.studyId else {
                return
            }
            recordCompletion(outcome, studyId: studyId)
        }
    }
    
    /// Records the tasks that have already been completed on this device.
    ///
    /// Recording a completion again has no effect, since it has the same timestamp.
    @MainActor
    func recordPastTaskCompletions() {
        do {
            guard let enrollment = try studyManager?.studyEnrollments.first else {
                return
            }
            for event in try scheduler.queryEvents(for: CompletedEventsQuery.timeRange(for: enrollment)) {
                if let outcome = event.outcome {
                    recordCompletion(outcome, studyId: enrollment.studyId)
                }
            }
        } catch {
            logger.error("Unable to record past task completions: \(error)")
        }
    }
    
    @MainActor
    private func recordCompletion(_ outcome: Outcome, studyId: UUID) {
        // skipped tasks don't count as completed.
        guard outcome.task.studyContext?.studyId == studyId, outcome.skipReason == nil else {
            return
        }
        record(.completeTask, timestamp: outcome.completionDate)
        if outcome.task.category == .informational {
            record(.readArticle, timestamp: outcome.completionDate)
        }
    }
}
