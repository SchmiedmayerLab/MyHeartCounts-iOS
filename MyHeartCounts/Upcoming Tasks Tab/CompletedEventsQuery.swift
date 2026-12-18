//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveScheduler
import GroveStudy
import SwiftUI


/// Fetches all events the participant completed as part of a study enrollment, most recently completed first.
///
/// Skipped events (see ``GroveScheduler/Outcome/skipReason``) aren't included.
@propertyWrapper
@MainActor
struct CompletedEventsQuery: DynamicProperty {
    private let studyId: UUID
    @EventQuery private var events: [Event]
    
    var wrappedValue: [Event] {
        events
            .filter { event in
                guard let outcome = event.outcome else {
                    return false
                }
                return outcome.skipReason == nil && event.task.studyContext?.studyId == studyId
            }
            .sorted { ($0.outcome?.completionDate ?? .distantPast) > ($1.outcome?.completionDate ?? .distantPast) }
    }
    
    init(enrollment: StudyEnrollment) {
        studyId = enrollment.studyId
        _events = .init(in: Self.timeRange(for: enrollment))
    }
    
    /// The time range containing all events of an enrollment that the participant could have completed by now.
    static func timeRange(for enrollment: StudyEnrollment) -> Range<Date> {
        // includes the next 2 weeks, since the app also offers the tasks of that time range, i.e. they can be completed ahead of time.
        let upcoming = TasksList.effectiveTimeRange(for: .weeks(2), cal: .current)
        let start = min(Calendar.current.startOfDay(for: enrollment.enrollmentDate), upcoming.lowerBound)
        return start..<upcoming.upperBound
    }
}
