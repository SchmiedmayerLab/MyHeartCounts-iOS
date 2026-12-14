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
/// Since a study definition update can change a task's schedule, this considers the events of all versions of a task.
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
        pastEvents.filter { event in
            guard !event.isCompleted else {
                // filtering out past event bc it already completed, i.e. very much not missed
                return false
            }
            guard event.occurrence.schedule.recurrence != nil else {
                // filtering out one-off events; Today's Tasks shows them until they are completed
                return false
            }
            guard !pastEvents.contains(where: { $0.task.id == event.task.id && $0.occurrence.start > event.occurrence.start }) else {
                // filtering out bc a more recent occurrence of the task has already started, completed or not.
                // (this compares the events of all versions of the task, since a study definition update can change a task's schedule.)
                return false
            }
            // the task's next occurrence, if it lies in the upcoming range.
            // if it lies after the upcoming range (e.g., a task that repeats every 6 months), we keep the missed event.
            // (if that next occurrence was completed early, we'd still show this one; the Tasks tab only lists the next 2 weeks, though.)
            let nextEvent = upcomingEvents
                .filter { $0.task.id == event.task.id }
                .min { $0.occurrence.start < $1.occurrence.start }
            if let nextEvent, nextEvent.isCompleted {
                // if the next upcoming event is already completed, we don't offer the previous one anymore.
                return false
            }
            return true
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
