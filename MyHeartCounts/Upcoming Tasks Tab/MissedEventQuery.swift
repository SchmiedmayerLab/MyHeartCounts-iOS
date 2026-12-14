//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2025 Stanford University
//
// SPDX-License-Identifier: MIT
//

import Foundation
import GroveScheduler
import SwiftUI


/// Fetches past missed events.
///
/// A missed event is the most recent past occurrence of a repeating task, if it wasn't completed.
/// It stays missed until the task's next occurrence starts, or until that next occurrence gets completed early,
/// however far in the past it lies (e.g., a task that repeats every 6 months stays missed for up to 6 months).
///
/// One-off events are never missed events: Today's Tasks keeps showing them until they are completed (see ``MHCTodaysEventsQuery``).
@propertyWrapper
@MainActor
struct MissedEventQuery: DynamicProperty { // Maybe donate to GroveScheduler at some point?!
    @EventQuery private var pastEvents: [Event]
    @EventQuery private var upcomingEvents: [Event]
    
    var wrappedValue: [Event] {
        let missedEvents = pastEvents.filter { event in
            guard !event.isCompleted else {
                // filtering out past event bc it already completed, i.e. very much not missed
                return false
            }
            guard event.occurrence.schedule.recurrence != nil else {
                // filtering out one-off events; Today's Tasks shows them until they are completed
                return false
            }
            guard let nextOccurrence = event.occurrence.schedule
                .occurrences(in: event.occurrence.start.addingTimeInterval(1)..<$upcomingEvents.range.upperBound)
                .first(where: { _ in true }) else {
                // the task's next occurrence lies after the upcoming range (e.g., a task that repeats every 6 months),
                // so this is the task's most recent occurrence.
                // (if that next occurrence was completed early, we'd still show this one; the Tasks tab only lists the next 2 weeks, though.)
                return true
            }
            guard nextOccurrence.start >= $upcomingEvents.range.lowerBound else {
                // filtering out bc a more recent occurrence of the task has already started; that one is the missed one if it isn't completed
                return false
            }
            guard let upcomingEvent = upcomingEvents.first(where: { $0.task.id == event.task.id && $0.occurrence == nextOccurrence }) else {
                // filtering out bc no matching upcomingEvent
                return false
            }
            // if the next upcoming event is already completed, we don't offer the previous one anymore.
            return !upcomingEvent.isCompleted
        }
        // at most one missed event per task, the most recent one.
        // (each version of a task has its own schedule, so after a study definition update changed a task's schedule,
        // an older version's last occurrence and a newer version's occurrence can both pass the checks above.)
        return missedEvents.filter { event in
            !missedEvents.contains { $0.task.id == event.task.id && $0.occurrence.start > event.occurrence.start }
        }
    }
    
    /// - parameter timeRange: The (forward-looking) time range, starting today, in which the next occurrence of a task
    ///     can already have been completed. A missed event whose task's next occurrence was completed in this range is dropped.
    /// - parameter dateOfEnrollment: The date the participant enrolled in the study. Missed events are looked for from the start of that day on.
    init(in timeRange: Range<Date>, dateOfEnrollment: Date) {
        _pastEvents = .init(in: min(Calendar.current.startOfDay(for: dateOfEnrollment), timeRange.lowerBound)..<timeRange.lowerBound)
        _upcomingEvents = .init(in: timeRange)
    }
}
