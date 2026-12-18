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
import GroveViews
import SwiftUI


/// Lists the tasks the participant can do now, followed by the ones they already completed.
///
/// - Important: This view needs to be placed within a ``SwiftUICore/View/taskPerformingAnchor()``.
struct EngagementTasksList: View {
    @Environment(StudyManager.self)
    private var studyManager
    
    @MissedEventQuery private var missedEvents: [Event]
    @CompletedEventsQuery private var completedEvents: [Event]
    @PerformTask private var performTask
    
    private let title: LocalizedStringResource
    private let category: Task.Category?
    
    var body: some View {
        Form {
            TasksList(
                mode: .upcoming(includeIndefinitePastTasks: true, showFallbackTasks: category == nil),
                timeRange: .weeks(2),
                headerConfig: .none,
                eventGroupingConfig: .byDay,
                noTasksMessageLabels: .init(title: "You're All Set", subtitle: "Nothing is due in the next 2 weeks."),
                eventFilter: { !$0.isCompleted && matchesCategory($0) }
            )
            if missedEvents.contains(where: matchesCategory) {
                TasksList(
                    mode: .missed,
                    timeRange: .weeks(2),
                    headerConfig: .custom("Missed Tasks"),
                    eventGroupingConfig: .byDay,
                    noTasksMessageLabels: .init(title: "No Missed Tasks"),
                    eventFilter: matchesCategory
                )
            }
            completedSection
        }
        .navigationTitle(String(localized: title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                DismissButton()
            }
        }
    }
    
    @ViewBuilder private var completedSection: some View {
        let events = completedEvents.filter(matchesCategory)
        if !events.isEmpty {
            Section("Completed") {
                ForEach(events, id: \.id) { event in
                    if event.task.category == .informational {
                        Button {
                            if let article = studyManager.article(for: event) {
                                performTask(.article(article))
                            }
                        } label: {
                            completedRow(for: event)
                        }
                        .foregroundStyle(.textLabel)
                    } else {
                        completedRow(for: event)
                    }
                }
            }
        }
    }
    
    /// - parameter category: The category of the tasks to list. `nil` lists all tasks.
    init(title: LocalizedStringResource, category: Task.Category?, enrollment: StudyEnrollment) {
        self.title = title
        self.category = category
        _missedEvents = .init(
            in: TasksList.effectiveTimeRange(for: .weeks(2), cal: .current),
            dateOfEnrollment: enrollment.enrollmentDate
        )
        _completedEvents = .init(enrollment: enrollment)
    }
    
    private func matchesCategory(_ event: Event) -> Bool {
        category == nil || event.task.category == category
    }
    
    private func completedRow(for event: Event) -> some View {
        LabeledContent {
            if let date = event.outcome?.completionDate {
                Text(date, format: .dateTime.year().month(.abbreviated).day())
            }
        } label: {
            Text(String(localized: event.task.title))
        }
    }
}
